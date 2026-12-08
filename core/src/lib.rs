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

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Vec3 {
    pub x: f64,
    pub y: f64,
    pub z: f64,
}

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Quaternion {
    pub x: f64,
    pub y: f64,
    pub z: f64,
    pub w: f64,
}

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Plane {
    pub normal: Vec3,
    /// Not used in v1.
    pub distance: f64,
}

/// Object geometry in the camera frame.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Geometry {
    pub centroid: Vec3,
    pub plane: Plane,
    pub point_count: usize,
}

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Pose {
    pub position: Vec3,
    pub orientation: Quaternion,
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
    TowardCamera,
    AwayFromCamera,
    AsGiven,
}

/// No `Default`: defaults live only in the parameter file (D50).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct PoseConfig {
    pub method: OrientationMethod,
    pub normal_facing: NormalFacing,
    pub min_points: usize,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PoseError {
    TooFewPoints { count: usize, min: usize },
    DegenerateNormal,
    NonFiniteCentroid,
}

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
pub fn compute_pose(g: &Geometry, cfg: &PoseConfig) -> Result<Pose, PoseError> {
    if g.point_count < cfg.min_points {
        return Err(PoseError::TooFewPoints {
            count: g.point_count,
            min: cfg.min_points,
        });
    }
    let n = g.plane.normal;
    if !is_finite(n) {
        return Err(PoseError::DegenerateNormal);
    }
    let len = norm(n);
    if len < MIN_NORMAL_LENGTH {
        return Err(PoseError::DegenerateNormal);
    }
    let c = g.centroid;
    if !is_finite(c) {
        return Err(PoseError::NonFiniteCentroid);
    }

    let n = scale(n, 1.0 / len);
    let d = dot(n, c);
    let flip = match cfg.normal_facing {
        NormalFacing::TowardCamera => d > 0.0,
        NormalFacing::AwayFromCamera => d < 0.0,
        NormalFacing::AsGiven => false,
    };
    let n = if flip { scale(n, -1.0) } else { n };

    let q = match cfg.method {
        OrientationMethod::ShortestArc => shortest_arc_from_z(n),
        OrientationMethod::NormalReferenceX => normal_reference_x(n),
    };

    Ok(Pose {
        position: c,
        orientation: canonical(q),
    })
}

/// Minimal rotation taking +Z onto unit `n`; n = -Z gives 180° about +X.
fn shortest_arc_from_z(n: Vec3) -> Quaternion {
    if n.z <= -1.0 {
        return Quaternion {
            x: 1.0,
            y: 0.0,
            z: 0.0,
            w: 0.0,
        };
    }
    // (+Z × n, 1 + +Z·n)
    Quaternion {
        x: -n.y,
        y: n.x,
        z: 0.0,
        w: 1.0 + n.z,
    }
}

/// Rotation whose columns are [x y z] with z = n and x from camera +X (fallback +Y).
fn normal_reference_x(z: Vec3) -> Quaternion {
    let project = |r: Vec3| sub(r, scale(z, dot(r, z)));
    let mut x = project(Vec3 {
        x: 1.0,
        y: 0.0,
        z: 0.0,
    });
    if norm(x) < REFERENCE_FALLBACK_LENGTH {
        x = project(Vec3 {
            x: 0.0,
            y: 1.0,
            z: 0.0,
        });
    }
    let x = scale(x, 1.0 / norm(x));
    let y = cross(z, x);
    matrix_to_quaternion([[x.x, y.x, z.x], [x.y, y.y, z.y], [x.z, y.z, z.z]])
}

/// Rotation matrix (row-major) to quaternion, branching on the largest diagonal term.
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

/// Unit length, w >= 0.
fn canonical(q: Quaternion) -> Quaternion {
    let len = (q.x * q.x + q.y * q.y + q.z * q.z + q.w * q.w).sqrt();
    let k = if q.w < 0.0 { -1.0 / len } else { 1.0 / len };
    Quaternion {
        x: q.x * k,
        y: q.y * k,
        z: q.z * k,
        w: q.w * k,
    }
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
