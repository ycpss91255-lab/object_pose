//! Pure-Rust core of object_pose (no ROS, D9).
//!
//! Computes an object pose in the camera frame from a centroid and a plane
//! normal. The camera sits at the origin looking along +Z.

use std::str::FromStr;

/// A normal shorter than this (before normalisation) is degenerate.
pub const MIN_NORMAL_LENGTH: f64 = 1e-9;

/// `normal_reference_x`: if camera +X projected onto the plane ⟂ n is shorter
/// than this, camera +Y is used as the reference axis instead.
pub const REFERENCE_FALLBACK_LENGTH: f64 = 1e-6;

/// 3D vector in the camera frame (metres for points, unitless for directions).
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Vec3 {
    pub x: f64,
    pub y: f64,
    pub z: f64,
}

/// Rotation as a unit quaternion (x, y, z, w); outputs are normalised to `w >= 0`.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Quaternion {
    pub x: f64,
    pub y: f64,
    pub z: f64,
    pub w: f64,
}

/// Fitted plane in the camera frame.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Plane {
    /// Plane normal; need not be unit length (it is normalised before use).
    pub normal: Vec3,
    /// Not used in v1.
    pub distance: f64,
}

/// Object geometry in the camera frame.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Geometry {
    pub centroid: Vec3,
    pub plane: Plane,
    /// Number of points the plane was fitted from.
    pub point_count: usize,
}

/// Object pose in the camera frame (no robot-frame transform, D28).
///
/// Only the normal direction (2 DOF) of `orientation` is physical; the rotation
/// about the normal is a convention of the chosen [`OrientationMethod`].
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Pose {
    /// Equal to the input centroid.
    pub position: Vec3,
    pub orientation: Quaternion,
    /// Unit normal actually used (normalised, then oriented per [`NormalFacing`]);
    /// rotating +Z by `orientation` gives it.
    pub normal: Vec3,
}

/// How the orientation is derived from the plane normal (D38).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum OrientationMethod {
    /// Object z = n, object x = camera +X projected onto the plane (fallback +Y).
    NormalReferenceX,
    /// Minimal rotation taking camera +Z onto n.
    ShortestArc,
}

/// Which way the normal is made to point before computing the orientation.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum NormalFacing {
    /// Flip n if `n · centroid > 0`, so it points toward the camera (origin).
    TowardCamera,
    /// Flip n if `n · centroid < 0`.
    AwayFromCamera,
    /// Use n as given.
    AsGiven,
}

/// Pose parameters. No `Default`: defaults live only in the parameter file (D50).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct PoseConfig {
    pub method: OrientationMethod,
    pub normal_facing: NormalFacing,
    /// Minimum `point_count` accepted (inclusive).
    pub min_points: usize,
}

/// Why no pose could be computed for one item. In [`compute_pose_array`] the
/// item is skipped; the request fails only per [`ArrayError`].
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PoseError {
    /// `point_count < min_points`.
    TooFewPoints { count: usize, min: usize },
    /// Normal has a non-finite component or length < [`MIN_NORMAL_LENGTH`].
    DegenerateNormal,
    /// Centroid has a non-finite component.
    NonFiniteCentroid,
}

const UNIT_X: Vec3 = Vec3 {
    x: 1.0,
    y: 0.0,
    z: 0.0,
};
const UNIT_Y: Vec3 = Vec3 {
    x: 0.0,
    y: 1.0,
    z: 0.0,
};
/// 180° about +X.
const ROT_X_180: Quaternion = Quaternion {
    x: 1.0,
    y: 0.0,
    z: 0.0,
    w: 0.0,
};

impl FromStr for OrientationMethod {
    type Err = String;

    fn from_str(s: &str) -> Result<Self, Self::Err> {
        match s {
            "normal_reference_x" => Ok(Self::NormalReferenceX),
            "shortest_arc" => Ok(Self::ShortestArc),
            other => Err(format!("unknown orientation method: {other:?}")),
        }
    }
}

impl FromStr for NormalFacing {
    type Err = String;

    fn from_str(s: &str) -> Result<Self, Self::Err> {
        match s {
            "toward_camera" => Ok(Self::TowardCamera),
            "away_from_camera" => Ok(Self::AwayFromCamera),
            "as_given" => Ok(Self::AsGiven),
            other => Err(format!("unknown normal facing: {other:?}")),
        }
    }
}

/// Computes the object pose: position = centroid, orientation from the plane normal.
///
/// Checks, in order: point count, normal, centroid. Then the normal is
/// normalised, oriented per [`NormalFacing`], and turned into a quaternion per
/// [`OrientationMethod`].
pub fn compute_pose(g: &Geometry, cfg: &PoseConfig) -> Result<Pose, PoseError> {
    if g.point_count < cfg.min_points {
        return Err(PoseError::TooFewPoints {
            count: g.point_count,
            min: cfg.min_points,
        });
    }
    let n = unit_normal(g.plane.normal).ok_or(PoseError::DegenerateNormal)?;
    let c = g.centroid;
    if !is_finite(c) {
        return Err(PoseError::NonFiniteCentroid);
    }

    let n = orient(n, c, cfg.normal_facing);

    let q = match cfg.method {
        OrientationMethod::ShortestArc => shortest_arc_from_z(n),
        OrientationMethod::NormalReferenceX => normal_reference_x(n),
    };

    Ok(Pose {
        position: c,
        orientation: canonical(q),
        normal: n,
    })
}

/// One object of a request: its geometry plus the ids carried to the output.
#[derive(Debug, Clone, PartialEq)]
pub struct GeometryItem {
    pub prompt_name: String,
    pub instance_id: u32,
    pub geometry: Geometry,
}

/// Pose of one object, with the ids of its [`GeometryItem`].
#[derive(Debug, Clone, PartialEq)]
pub struct PoseItem {
    pub prompt_name: String,
    pub instance_id: u32,
    pub pose: Pose,
}

/// An item whose pose could not be computed, with its input position and ids.
#[derive(Debug, Clone, PartialEq)]
pub struct SkippedItem {
    pub index: usize,
    pub prompt_name: String,
    pub instance_id: u32,
    pub error: PoseError,
}

/// Poses of the successful items and the skipped items, both in input order.
#[derive(Debug)]
pub struct PoseArrayOutput {
    pub poses: Vec<PoseItem>,
    pub skipped: Vec<SkippedItem>,
}

/// Why the whole request failed (reported as FAILED by the outer layer).
#[derive(Debug, PartialEq)]
pub enum ArrayError {
    /// The request had no items.
    NoItems,
    /// Every item failed; all of them are listed.
    AllFailed { skipped: Vec<SkippedItem> },
}

/// Computes one pose per item, skipping items that fail (D38: output what we can).
///
/// Each pose equals [`compute_pose`] on its item. On `Ok`, `skipped` may be
/// empty; the outer layer lists the skipped items (prompt_name, instance_id)
/// in StepStatus.detail. Fails only when there are no items
/// ([`ArrayError::NoItems`]) or every item fails ([`ArrayError::AllFailed`],
/// listing all of them).
pub fn compute_pose_array(
    items: &[GeometryItem],
    cfg: &PoseConfig,
) -> Result<PoseArrayOutput, ArrayError> {
    if items.is_empty() {
        return Err(ArrayError::NoItems);
    }
    let mut poses = Vec::new();
    let mut skipped = Vec::new();
    for (index, it) in items.iter().enumerate() {
        match compute_pose(&it.geometry, cfg) {
            Ok(pose) => poses.push(PoseItem {
                prompt_name: it.prompt_name.clone(),
                instance_id: it.instance_id,
                pose,
            }),
            Err(error) => skipped.push(SkippedItem {
                index,
                prompt_name: it.prompt_name.clone(),
                instance_id: it.instance_id,
                error,
            }),
        }
    }
    if poses.is_empty() {
        return Err(ArrayError::AllFailed { skipped });
    }
    Ok(PoseArrayOutput { poses, skipped })
}

/// Unit normal of `n`, or `None` if `n` has a non-finite component or its
/// length is below [`MIN_NORMAL_LENGTH`]. Scales by the largest component
/// first so huge finite normals do not overflow to inf when squared.
fn unit_normal(n: Vec3) -> Option<Vec3> {
    if !is_finite(n) {
        return None;
    }
    let m = max_abs(&[n.x, n.y, n.z]);
    if m == 0.0 {
        return None;
    }
    // Divide (not multiply by 1/m): 1/m is inf for subnormal m.
    let s = Vec3 {
        x: n.x / m,
        y: n.y / m,
        z: n.z / m,
    };
    let s_len = norm(s);
    // m · |s| may be inf for huge finite normals: that is long enough.
    // A NaN length is rejected too.
    let len = m * s_len;
    if len.is_nan() || len < MIN_NORMAL_LENGTH {
        return None;
    }
    Some(scale(s, 1.0 / s_len))
}

/// Flips unit `n` according to `facing`; the camera is at the origin, so
/// `n · c` tells whether n points away from (> 0) or toward (< 0) the camera.
fn orient(n: Vec3, c: Vec3, facing: NormalFacing) -> Vec3 {
    let d = dot(n, c);
    let flip = match facing {
        NormalFacing::TowardCamera => d > 0.0,
        NormalFacing::AwayFromCamera => d < 0.0,
        NormalFacing::AsGiven => false,
    };
    if flip {
        scale(n, -1.0)
    } else {
        n
    }
}

/// Minimal rotation taking +Z onto unit `n`: (+Z × n, 1 + +Z·n); n = -Z
/// gives 180° about +X. Not normalised (see [`canonical`]).
fn shortest_arc_from_z(n: Vec3) -> Quaternion {
    if n.z >= 0.0 {
        return Quaternion {
            x: -n.y,
            y: n.x,
            z: 0.0,
            w: 1.0 + n.z,
        };
    }
    if n.x == 0.0 && n.y == 0.0 {
        return ROT_X_180;
    }
    // Near -Z, 1 + nz cancels; for unit n, 1 + nz = (nx² + ny²) / (1 - nz).
    Quaternion {
        x: -n.y,
        y: n.x,
        z: 0.0,
        w: (n.x * n.x + n.y * n.y) / (1.0 - n.z),
    }
}

/// Rotation whose columns are [x y z] with z = unit `n` and x = camera +X
/// projected onto the plane ⟂ n (camera +Y when n is parallel to +X).
fn normal_reference_x(z: Vec3) -> Quaternion {
    // Remove the component along z.
    let project = |r: Vec3| sub(r, scale(z, dot(r, z)));
    let mut x = project(UNIT_X);
    if norm(x) < REFERENCE_FALLBACK_LENGTH {
        x = project(UNIT_Y);
    }
    let x = normalise(x);
    let y = cross(z, x);
    matrix_to_quaternion([[x.x, y.x, z.x], [x.y, y.y, z.y], [x.z, y.z, z.z]])
}

/// Rotation matrix (row-major, `r[row][col]`) to quaternion (Shepperd's method:
/// branch on the trace or the largest diagonal term to avoid dividing by ~0).
fn matrix_to_quaternion(r: [[f64; 3]; 3]) -> Quaternion {
    let tr = r[0][0] + r[1][1] + r[2][2];
    if tr > 0.0 {
        let s = (1.0 + tr).sqrt() * 2.0;
        Quaternion {
            x: (r[2][1] - r[1][2]) / s,
            y: (r[0][2] - r[2][0]) / s,
            z: (r[1][0] - r[0][1]) / s,
            w: 0.25 * s,
        }
    } else if r[0][0] > r[1][1] && r[0][0] > r[2][2] {
        let s = (1.0 + r[0][0] - r[1][1] - r[2][2]).sqrt() * 2.0;
        Quaternion {
            x: 0.25 * s,
            y: (r[0][1] + r[1][0]) / s,
            z: (r[0][2] + r[2][0]) / s,
            w: (r[2][1] - r[1][2]) / s,
        }
    } else if r[1][1] > r[2][2] {
        let s = (1.0 + r[1][1] - r[0][0] - r[2][2]).sqrt() * 2.0;
        Quaternion {
            x: (r[0][1] + r[1][0]) / s,
            y: 0.25 * s,
            z: (r[1][2] + r[2][1]) / s,
            w: (r[0][2] - r[2][0]) / s,
        }
    } else {
        let s = (1.0 + r[2][2] - r[0][0] - r[1][1]).sqrt() * 2.0;
        Quaternion {
            x: (r[0][2] + r[2][0]) / s,
            y: (r[1][2] + r[2][1]) / s,
            z: 0.25 * s,
            w: (r[1][0] - r[0][1]) / s,
        }
    }
}

/// Scales `q` to unit length with `w >= 0` (q and -q are the same rotation).
/// Divides by the largest absolute component first so squaring cannot
/// underflow to 0 or overflow to inf. Caller guarantees `q` is not all zero.
fn canonical(q: Quaternion) -> Quaternion {
    let m = max_abs(&[q.x, q.y, q.z, q.w]);
    let (x, y, z, w) = (q.x / m, q.y / m, q.z / m, q.w / m);
    let len = (x * x + y * y + z * z + w * w).sqrt();
    let k = if w < 0.0 { -1.0 / len } else { 1.0 / len };
    Quaternion {
        x: x * k,
        y: y * k,
        z: z * k,
        w: w * k,
    }
}

/// Largest absolute component; dividing by it before squaring keeps sums of
/// squares away from underflow (to 0) and overflow (to inf).
fn max_abs(c: &[f64]) -> f64 {
    c.iter().fold(0.0, |m: f64, v| m.max(v.abs()))
}

fn is_finite(v: Vec3) -> bool {
    v.x.is_finite() && v.y.is_finite() && v.z.is_finite()
}

fn dot(a: Vec3, b: Vec3) -> f64 {
    a.x * b.x + a.y * b.y + a.z * b.z
}

fn norm(v: Vec3) -> f64 {
    dot(v, v).sqrt()
}

/// Caller guarantees `norm(v)` is not ~0.
fn normalise(v: Vec3) -> Vec3 {
    scale(v, 1.0 / norm(v))
}

fn scale(v: Vec3, k: f64) -> Vec3 {
    Vec3 {
        x: v.x * k,
        y: v.y * k,
        z: v.z * k,
    }
}

fn sub(a: Vec3, b: Vec3) -> Vec3 {
    Vec3 {
        x: a.x - b.x,
        y: a.y - b.y,
        z: a.z - b.z,
    }
}

fn cross(a: Vec3, b: Vec3) -> Vec3 {
    Vec3 {
        x: a.y * b.z - a.z * b.y,
        y: a.z * b.x - a.x * b.z,
        z: a.x * b.y - a.y * b.x,
    }
}
