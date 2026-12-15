use std::str::FromStr;

pub const MIN_NORMAL_LENGTH: f64 = 1e-9;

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
    pub distance: f64,
}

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
    pub normal: Vec3,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum OrientationMethod {
    NormalReferenceX,
    ShortestArc,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum NormalFacing {
    TowardCamera,
    AwayFromCamera,
    AsGiven,
}

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct PoseConfig {
    pub method: OrientationMethod,
    pub normal_facing: NormalFacing,
    pub min_points: usize,
    pub min_singular_angle_deg: f64,
}

#[derive(Debug, Clone, Copy, PartialEq)]
pub enum PoseError {
    TooFewPoints { count: usize, min: usize },
    DegenerateNormal,
    NonFiniteCentroid,
    NearSingular { angle_deg: f64 },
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

    let angle_deg = singular_angle_deg(n, cfg.method);
    if angle_deg < cfg.min_singular_angle_deg {
        return Err(PoseError::NearSingular { angle_deg });
    }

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

#[derive(Debug, Clone, PartialEq)]
pub struct GeometryItem {
    pub prompt_name: String,
    pub instance_id: u32,
    pub geometry: Geometry,
}

#[derive(Debug, Clone, PartialEq)]
pub struct PoseItem {
    pub prompt_name: String,
    pub instance_id: u32,
    pub pose: Pose,
}

#[derive(Debug, Clone, PartialEq)]
pub struct SkippedItem {
    pub index: usize,
    pub prompt_name: String,
    pub instance_id: u32,
    pub error: PoseError,
}

#[derive(Debug)]
pub struct PoseArrayOutput {
    pub poses: Vec<PoseItem>,
    pub skipped: Vec<SkippedItem>,
}

#[derive(Debug, PartialEq)]
pub enum ArrayError {
    NoItems,
    AllFailed { skipped: Vec<SkippedItem> },
}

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

fn unit_normal(n: Vec3) -> Option<Vec3> {
    if !is_finite(n) {
        return None;
    }
    let m = max_abs(&[n.x, n.y, n.z]);
    if m == 0.0 {
        return None;
    }
    let s = Vec3 {
        x: n.x / m,
        y: n.y / m,
        z: n.z / m,
    };
    let s_len = norm(s);
    let len = m * s_len;
    if len.is_nan() || len < MIN_NORMAL_LENGTH {
        return None;
    }
    Some(scale(s, 1.0 / s_len))
}

fn orient(n: Vec3, c: Vec3, facing: NormalFacing) -> Vec3 {
    let m = max_abs(&[c.x, c.y, c.z]);
    if m == 0.0 {
        return n;
    }
    let d = dot(
        n,
        Vec3 {
            x: c.x / m,
            y: c.y / m,
            z: c.z / m,
        },
    );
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

fn singular_angle_deg(n: Vec3, method: OrientationMethod) -> f64 {
    match method {
        OrientationMethod::NormalReferenceX => n.y.hypot(n.z).atan2(n.x.abs()),
        OrientationMethod::ShortestArc => n.x.hypot(n.y).atan2(-n.z),
    }
    .to_degrees()
}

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
    Quaternion {
        x: -n.y,
        y: n.x,
        z: 0.0,
        w: (n.x * n.x + n.y * n.y) / (1.0 - n.z),
    }
}

fn normal_reference_x(z: Vec3) -> Quaternion {
    let project = |r: Vec3| sub(r, scale(z, dot(r, z)));
    let mut x = project(UNIT_X);
    if norm(x) < REFERENCE_FALLBACK_LENGTH {
        x = project(UNIT_Y);
    }
    let x = normalise(x);
    let y = cross(z, x);
    matrix_to_quaternion([[x.x, y.x, z.x], [x.y, y.y, z.y], [x.z, y.z, z.z]])
}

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
