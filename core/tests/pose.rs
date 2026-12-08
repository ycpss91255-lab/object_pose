//! Integration tests for `object_pose_core::compute_pose` (issue #1).
//!
//! Conventions used throughout:
//! - Camera frame, camera at the origin, camera optical axis = +Z.
//! - Quaternions are (x, y, z, w), unit length, normalised to w >= 0.
//! - Rotation matrix -> quaternion (trace > -1 branch):
//!   w = sqrt(1 + tr R) / 2
//!   x = (R21 - R12) / 4w,  y = (R02 - R20) / 4w,  z = (R10 - R01) / 4w
//! - shortest_arc from a = +Z to unit n (n != -Z):
//!   q = normalise( a × n , 1 + a·n ),  with +Z × (nx,ny,nz) = (-ny, nx, 0)

use object_pose_core::{
    compute_pose, Geometry, NormalFacing, OrientationMethod, Plane, Pose, PoseConfig, PoseError,
    Quaternion, Vec3,
};

const TOL: f64 = 1e-9;

// ---------------------------------------------------------------- helpers

fn v(x: f64, y: f64, z: f64) -> Vec3 {
    Vec3 { x, y, z }
}

fn geom(centroid: Vec3, normal: Vec3, point_count: usize) -> Geometry {
    Geometry {
        centroid,
        plane: Plane {
            normal,
            distance: 0.0, // unused in v1
        },
        point_count,
    }
}

fn cfg(method: OrientationMethod, normal_facing: NormalFacing) -> PoseConfig {
    PoseConfig {
        method,
        normal_facing,
        min_points: 3,
    }
}

fn pose_of(g: &Geometry, c: &PoseConfig) -> Pose {
    compute_pose(g, c).expect("compute_pose should succeed for this input")
}

/// Asserts `q` equals expected (x, y, z, w) within TOL, plus unit length and w >= 0.
/// When the expected w is 0 (180° rotations) q and -q both satisfy w >= 0, so
/// either sign is accepted in that case only.
fn assert_quat(q: &Quaternion, e: (f64, f64, f64, f64)) {
    let norm = (q.x * q.x + q.y * q.y + q.z * q.z + q.w * q.w).sqrt();
    assert!((norm - 1.0).abs() < TOL, "quaternion not unit: {norm}");
    assert!(q.w >= -TOL, "quaternion w must be >= 0, got {}", q.w);
    let same = (q.x - e.0).abs() < TOL
        && (q.y - e.1).abs() < TOL
        && (q.z - e.2).abs() < TOL
        && (q.w - e.3).abs() < TOL;
    let neg = e.3.abs() < TOL
        && (q.x + e.0).abs() < TOL
        && (q.y + e.1).abs() < TOL
        && (q.z + e.2).abs() < TOL
        && (q.w + e.3).abs() < TOL;
    assert!(
        same || neg,
        "quaternion mismatch: got ({}, {}, {}, {}), expected {:?}",
        q.x,
        q.y,
        q.z,
        q.w,
        e
    );
}

/// Rotates vector `p` by unit quaternion `q`: p' = p + 2w(u×p) + 2u×(u×p).
fn rotate(q: &Quaternion, p: (f64, f64, f64)) -> (f64, f64, f64) {
    let u = (q.x, q.y, q.z);
    let cross = |a: (f64, f64, f64), b: (f64, f64, f64)| {
        (
            a.1 * b.2 - a.2 * b.1,
            a.2 * b.0 - a.0 * b.2,
            a.0 * b.1 - a.1 * b.0,
        )
    };
    let t = cross(u, p);
    let t = (2.0 * t.0, 2.0 * t.1, 2.0 * t.2);
    let ut = cross(u, t);
    (
        p.0 + q.w * t.0 + ut.0,
        p.1 + q.w * t.1 + ut.1,
        p.2 + q.w * t.2 + ut.2,
    )
}

fn assert_vec(got: (f64, f64, f64), e: (f64, f64, f64)) {
    assert!(
        (got.0 - e.0).abs() < TOL && (got.1 - e.1).abs() < TOL && (got.2 - e.2).abs() < TOL,
        "vector mismatch: got {got:?}, expected {e:?}"
    );
}

const Z: (f64, f64, f64) = (0.0, 0.0, 1.0);
const X: (f64, f64, f64) = (1.0, 0.0, 0.0);
const IDENTITY: (f64, f64, f64, f64) = (0.0, 0.0, 0.0, 1.0);
const ROT_X_180: (f64, f64, f64, f64) = (1.0, 0.0, 0.0, 0.0);

// ---------------------------------------------------------------- position

#[test]
fn position_equals_centroid() {
    let g = geom(v(0.1, -0.2, 1.5), v(0.0, 0.0, -1.0), 100);
    for method in [
        OrientationMethod::ShortestArc,
        OrientationMethod::NormalReferenceX,
    ] {
        let p = pose_of(&g, &cfg(method, NormalFacing::AsGiven));
        assert_eq!(p.position.x, 0.1);
        assert_eq!(p.position.y, -0.2);
        assert_eq!(p.position.z, 1.5);
    }
}

// ------------------------------------- plane facing the camera: n=(0,0,-1), c=(0,0,1)
// n·c = -1 < 0, so:
//   toward_camera    -> keep n = (0,0,-1)
//   away_from_camera -> flip  n = (0,0, 1)
//   as_given         -> keep n = (0,0,-1)

fn facing_plane() -> Geometry {
    geom(v(0.0, 0.0, 1.0), v(0.0, 0.0, -1.0), 100)
}

// shortest_arc, n = -Z: spec special case -> 180° about +X = (1,0,0,0).
#[test]
fn shortest_arc_facing_plane_toward_camera() {
    let p = pose_of(
        &facing_plane(),
        &cfg(OrientationMethod::ShortestArc, NormalFacing::TowardCamera),
    );
    assert_quat(&p.orientation, ROT_X_180);
    assert_vec(rotate(&p.orientation, Z), (0.0, 0.0, -1.0));
}

// shortest_arc, flipped n = +Z: no rotation -> identity.
#[test]
fn shortest_arc_facing_plane_away_from_camera() {
    let p = pose_of(
        &facing_plane(),
        &cfg(OrientationMethod::ShortestArc, NormalFacing::AwayFromCamera),
    );
    assert_quat(&p.orientation, IDENTITY);
    assert_vec(rotate(&p.orientation, Z), (0.0, 0.0, 1.0));
}

#[test]
fn shortest_arc_facing_plane_as_given() {
    let p = pose_of(
        &facing_plane(),
        &cfg(OrientationMethod::ShortestArc, NormalFacing::AsGiven),
    );
    assert_quat(&p.orientation, ROT_X_180);
}

// normal_reference_x, n = -Z: x = +X (already ⟂ n), y = z × x = (0,0,-1)×(1,0,0) = (0,-1,0).
// R = diag(1,-1,-1) = 180° about +X -> (1,0,0,0) (w = 0: sign of xyz is not fixed by w>=0).
#[test]
fn normal_reference_x_facing_plane_toward_camera() {
    let p = pose_of(
        &facing_plane(),
        &cfg(
            OrientationMethod::NormalReferenceX,
            NormalFacing::TowardCamera,
        ),
    );
    assert_quat(&p.orientation, ROT_X_180);
    assert_vec(rotate(&p.orientation, Z), (0.0, 0.0, -1.0));
    assert_vec(rotate(&p.orientation, X), (1.0, 0.0, 0.0));
}

// normal_reference_x, flipped n = +Z: x = +X, y = Z × X = +Y -> R = I -> identity.
#[test]
fn normal_reference_x_facing_plane_away_from_camera() {
    let p = pose_of(
        &facing_plane(),
        &cfg(
            OrientationMethod::NormalReferenceX,
            NormalFacing::AwayFromCamera,
        ),
    );
    assert_quat(&p.orientation, IDENTITY);
}

#[test]
fn normal_reference_x_facing_plane_as_given() {
    let p = pose_of(
        &facing_plane(),
        &cfg(OrientationMethod::NormalReferenceX, NormalFacing::AsGiven),
    );
    assert_quat(&p.orientation, ROT_X_180);
}

// ---------------------------------------------------------------- facing rules

// n = (0,0,1), c = (0,0,1): n·c = 1 > 0 -> toward_camera flips to (0,0,-1)
//   -> shortest_arc (1,0,0,0).
#[test]
fn toward_camera_flips_normal_pointing_away() {
    let g = geom(v(0.0, 0.0, 1.0), v(0.0, 0.0, 1.0), 100);
    let p = pose_of(
        &g,
        &cfg(OrientationMethod::ShortestArc, NormalFacing::TowardCamera),
    );
    assert_quat(&p.orientation, ROT_X_180);
    assert_vec(rotate(&p.orientation, Z), (0.0, 0.0, -1.0));
}

// Same input, away_from_camera: n·c > 0 -> no flip -> n = +Z -> identity.
#[test]
fn away_from_camera_keeps_normal_pointing_away() {
    let g = geom(v(0.0, 0.0, 1.0), v(0.0, 0.0, 1.0), 100);
    let p = pose_of(
        &g,
        &cfg(OrientationMethod::ShortestArc, NormalFacing::AwayFromCamera),
    );
    assert_quat(&p.orientation, IDENTITY);
}

// Same input, as_given: n = +Z untouched -> identity.
#[test]
fn as_given_never_flips() {
    let g = geom(v(0.0, 0.0, 1.0), v(0.0, 0.0, 1.0), 100);
    let p = pose_of(
        &g,
        &cfg(OrientationMethod::ShortestArc, NormalFacing::AsGiven),
    );
    assert_quat(&p.orientation, IDENTITY);
}

// Centroid at the origin: n·c = 0 -> no flip for either facing rule.
#[test]
fn centroid_at_origin_does_not_flip() {
    let g = geom(v(0.0, 0.0, 0.0), v(0.0, 0.0, 1.0), 100);
    for facing in [NormalFacing::TowardCamera, NormalFacing::AwayFromCamera] {
        let p = pose_of(&g, &cfg(OrientationMethod::ShortestArc, facing));
        assert_quat(&p.orientation, IDENTITY);
    }
    let g = geom(v(0.0, 0.0, 0.0), v(0.0, 0.0, -1.0), 100);
    for facing in [NormalFacing::TowardCamera, NormalFacing::AwayFromCamera] {
        let p = pose_of(&g, &cfg(OrientationMethod::ShortestArc, facing));
        assert_quat(&p.orientation, ROT_X_180);
    }
}

// Non-unit normal is normalised first: (0,0,-5) behaves like (0,0,-1).
#[test]
fn normal_is_normalised_before_use() {
    let g = geom(v(0.0, 0.0, 1.0), v(0.0, 0.0, -5.0), 100);
    let p = pose_of(
        &g,
        &cfg(OrientationMethod::ShortestArc, NormalFacing::AsGiven),
    );
    assert_quat(&p.orientation, ROT_X_180);
    let p = pose_of(
        &g,
        &cfg(OrientationMethod::NormalReferenceX, NormalFacing::AsGiven),
    );
    assert_quat(&p.orientation, ROT_X_180);
}

// ---------------------------------------------------------------- oblique normal
// Input n = (1,1,-1) (unnormalised, length √3), c = (0,0,2): n·c = -2 < 0.
//   toward_camera    -> n = (1,1,-1)/√3   (s = 1/√3)
//   away_from_camera -> n = (-1,-1,1)/√3

fn oblique() -> Geometry {
    geom(v(0.0, 0.0, 2.0), v(1.0, 1.0, -1.0), 100)
}

const S: f64 = 0.577_350_269_189_625_8; // 1/√3

// shortest_arc to n = (s,s,-s): Z×n = (-s, s, 0), 1+Z·n = 1-s, |·|² = 2s²+(1-s)² = 2-2s
//   q = (-s, s, 0, 1-s)/√(2-2s) = (-0.62796303.., 0.62796303.., 0, 0.45970084..)
#[test]
fn shortest_arc_oblique_toward_camera() {
    let p = pose_of(
        &oblique(),
        &cfg(OrientationMethod::ShortestArc, NormalFacing::TowardCamera),
    );
    assert_quat(
        &p.orientation,
        (
            -0.627_963_030_199_554_6,
            0.627_963_030_199_554_6,
            0.0,
            0.459_700_843_380_983_05,
        ),
    );
    assert_vec(rotate(&p.orientation, Z), (S, S, -S));
}

// shortest_arc to n = (-s,-s,s): Z×n = (s, -s, 0), 1+Z·n = 1+s, |·|² = 2+2s
//   q = (s, -s, 0, 1+s)/√(2+2s) = (0.32505758.., -0.32505758.., 0, 0.88807383..)
#[test]
fn shortest_arc_oblique_away_from_camera() {
    let p = pose_of(
        &oblique(),
        &cfg(OrientationMethod::ShortestArc, NormalFacing::AwayFromCamera),
    );
    assert_quat(
        &p.orientation,
        (
            0.325_057_583_671_868_2,
            -0.325_057_583_671_868_2,
            0.0,
            0.888_073_833_977_115_3,
        ),
    );
    assert_vec(rotate(&p.orientation, Z), (-S, -S, S));
}

// normal_reference_x, n = z = (1,1,-1)/√3:
//   x = X - (X·n)n = (1,0,0) - (1/3)(1,1,-1) = (2,-1,1)/3 -> normalised (2,-1,1)/√6
//   y = z × x = (1,1,-1)×(2,-1,1)/√18 = (0,-3,-3)/√18 = (0,-1,-1)/√2
//   R = [x y z] (columns):
//     [ 2/√6    0     1/√3 ]
//     [-1/√6  -1/√2   1/√3 ]
//     [ 1/√6  -1/√2  -1/√3 ]
//   tr = 2/√6 - 1/√2 - 1/√3 ≈ -0.46796, w = √(1+tr)/2 ≈ 0.36470520
//   x = (R21-R12)/4w = (-1/√2-1/√3)/4w ≈ -0.88047624
//   y = (R02-R20)/4w = ( 1/√3-1/√6)/4w ≈  0.11591690
//   z = (R10-R01)/4w = (-1/√6-0   )/4w ≈ -0.27984814
#[test]
fn normal_reference_x_oblique_toward_camera() {
    let p = pose_of(
        &oblique(),
        &cfg(
            OrientationMethod::NormalReferenceX,
            NormalFacing::TowardCamera,
        ),
    );
    assert_quat(
        &p.orientation,
        (
            -0.880_476_239_217_149_2,
            0.115_916_895_959_295_14,
            -0.279_848_142_333_121_33,
            0.364_705_199_631_000_9,
        ),
    );
    let r6 = 6f64.sqrt();
    assert_vec(rotate(&p.orientation, Z), (S, S, -S));
    assert_vec(rotate(&p.orientation, X), (2.0 / r6, -1.0 / r6, 1.0 / r6));
}

// normal_reference_x, n = z = (-1,-1,1)/√3:
//   x = X - (X·n)n = (1,0,0) - (1/3)(1,1,-1) = (2,-1,1)/√6  (same as above)
//   y = z × x = (-1,-1,1)×(2,-1,1)/√18 = (0,3,3)/√18 = (0,1,1)/√2
//   R = [ 2/√6  0     -1/√3 ]
//       [-1/√6  1/√2  -1/√3 ]
//       [ 1/√6  1/√2   1/√3 ]
//   tr = 2/√6 + 1/√2 + 1/√3 ≈ 2.10096, w = √(1+tr)/2 ≈ 0.88047624
//   x = (R21-R12)/4w = ( 1/√2+1/√3)/4w ≈  0.36470520
//   y = (R02-R20)/4w = (-1/√3-1/√6)/4w ≈ -0.27984814
//   z = (R10-R01)/4w = (-1/√6-0   )/4w ≈ -0.11591690
#[test]
fn normal_reference_x_oblique_away_from_camera() {
    let p = pose_of(
        &oblique(),
        &cfg(
            OrientationMethod::NormalReferenceX,
            NormalFacing::AwayFromCamera,
        ),
    );
    assert_quat(
        &p.orientation,
        (
            0.364_705_199_631_000_84,
            -0.279_848_142_333_121_33,
            -0.115_916_895_959_295_15,
            0.880_476_239_217_149_3,
        ),
    );
    let r6 = 6f64.sqrt();
    assert_vec(rotate(&p.orientation, Z), (-S, -S, S));
    assert_vec(rotate(&p.orientation, X), (2.0 / r6, -1.0 / r6, 1.0 / r6));
}

// ---------------------------------------------------------------- shortest_arc 90°

// n = +X (c on +Z so n·c = 0, no flip): Z×X = (0,1,0), 1+Z·X = 1
//   -> q = (0,1,0,1)/√2 (90° about +Y).
#[test]
fn shortest_arc_normal_along_x() {
    let g = geom(v(0.0, 0.0, 1.0), v(1.0, 0.0, 0.0), 100);
    let p = pose_of(
        &g,
        &cfg(OrientationMethod::ShortestArc, NormalFacing::AsGiven),
    );
    let h = std::f64::consts::FRAC_1_SQRT_2;
    assert_quat(&p.orientation, (0.0, h, 0.0, h));
    assert_vec(rotate(&p.orientation, Z), (1.0, 0.0, 0.0));
}

// ---------------------------------------------------------------- normal_reference_x fallback

// n = +X: projection of +X onto plane ⟂ n is 0 -> fallback to +Y.
//   x = (0,1,0), y = z × x = (1,0,0)×(0,1,0) = (0,0,1)
//   R = [[0,0,1],[1,0,0],[0,1,0]], tr = 0 -> w = 1/2
//   x = (R21-R12)/2 = (1-0)/2, y = (R02-R20)/2 = (1-0)/2, z = (R10-R01)/2 = (1-0)/2
//   q = (0.5, 0.5, 0.5, 0.5)  (120° about (1,1,1))
#[test]
fn normal_reference_x_falls_back_to_y_when_normal_is_plus_x() {
    let g = geom(v(0.0, 0.0, 1.0), v(1.0, 0.0, 0.0), 100);
    let p = pose_of(
        &g,
        &cfg(OrientationMethod::NormalReferenceX, NormalFacing::AsGiven),
    );
    assert_quat(&p.orientation, (0.5, 0.5, 0.5, 0.5));
    assert_vec(rotate(&p.orientation, Z), (1.0, 0.0, 0.0));
    assert_vec(rotate(&p.orientation, X), (0.0, 1.0, 0.0));
}

// n = -X: x = (0,1,0), y = z × x = (-1,0,0)×(0,1,0) = (0,0,-1)
//   R = [[0,0,-1],[1,0,0],[0,-1,0]], tr = 0 -> w = 1/2
//   x = (R21-R12)/2 = (-1-0)/2, y = (R02-R20)/2 = (-1-0)/2, z = (R10-R01)/2 = (1-0)/2
//   q = (-0.5, -0.5, 0.5, 0.5)
#[test]
fn normal_reference_x_falls_back_to_y_when_normal_is_minus_x() {
    let g = geom(v(0.0, 0.0, 1.0), v(-1.0, 0.0, 0.0), 100);
    let p = pose_of(
        &g,
        &cfg(OrientationMethod::NormalReferenceX, NormalFacing::AsGiven),
    );
    assert_quat(&p.orientation, (-0.5, -0.5, 0.5, 0.5));
    assert_vec(rotate(&p.orientation, Z), (-1.0, 0.0, 0.0));
    assert_vec(rotate(&p.orientation, X), (0.0, 1.0, 0.0));
}

// ---------------------------------------------------------------- degenerate input

#[test]
fn too_few_points_is_error() {
    let g = geom(v(0.0, 0.0, 1.0), v(0.0, 0.0, -1.0), 2);
    let r = compute_pose(
        &g,
        &cfg(OrientationMethod::ShortestArc, NormalFacing::AsGiven),
    );
    assert_eq!(r.err(), Some(PoseError::TooFewPoints { count: 2, min: 3 }));
}

#[test]
fn min_points_boundary_is_inclusive() {
    let c = PoseConfig {
        method: OrientationMethod::ShortestArc,
        normal_facing: NormalFacing::AsGiven,
        min_points: 10,
    };
    let ok = geom(v(0.0, 0.0, 1.0), v(0.0, 0.0, -1.0), 10);
    assert!(compute_pose(&ok, &c).is_ok(), "count == min must succeed");
    let bad = geom(v(0.0, 0.0, 1.0), v(0.0, 0.0, -1.0), 9);
    assert_eq!(
        compute_pose(&bad, &c).err(),
        Some(PoseError::TooFewPoints { count: 9, min: 10 })
    );
}

#[test]
fn zero_normal_is_degenerate() {
    let g = geom(v(0.0, 0.0, 1.0), v(0.0, 0.0, 0.0), 100);
    let r = compute_pose(
        &g,
        &cfg(OrientationMethod::ShortestArc, NormalFacing::AsGiven),
    );
    assert_eq!(r.err(), Some(PoseError::DegenerateNormal));
}

#[test]
fn tiny_normal_is_degenerate() {
    // length 1e-10 < 1e-9
    let g = geom(v(0.0, 0.0, 1.0), v(0.0, 0.0, 1e-10), 100);
    let r = compute_pose(
        &g,
        &cfg(OrientationMethod::NormalReferenceX, NormalFacing::AsGiven),
    );
    assert_eq!(r.err(), Some(PoseError::DegenerateNormal));
}

#[test]
fn nan_normal_is_degenerate() {
    let g = geom(v(0.0, 0.0, 1.0), v(f64::NAN, 0.0, -1.0), 100);
    let r = compute_pose(
        &g,
        &cfg(OrientationMethod::ShortestArc, NormalFacing::AsGiven),
    );
    assert_eq!(r.err(), Some(PoseError::DegenerateNormal));
}

#[test]
fn infinite_normal_is_degenerate() {
    let g = geom(v(0.0, 0.0, 1.0), v(0.0, f64::INFINITY, -1.0), 100);
    let r = compute_pose(
        &g,
        &cfg(OrientationMethod::ShortestArc, NormalFacing::AsGiven),
    );
    assert_eq!(r.err(), Some(PoseError::DegenerateNormal));
}

#[test]
fn nan_centroid_is_error() {
    let g = geom(v(0.0, f64::NAN, 1.0), v(0.0, 0.0, -1.0), 100);
    let r = compute_pose(
        &g,
        &cfg(OrientationMethod::ShortestArc, NormalFacing::AsGiven),
    );
    assert_eq!(r.err(), Some(PoseError::NonFiniteCentroid));
}

#[test]
fn infinite_centroid_is_error() {
    let g = geom(v(f64::NEG_INFINITY, 0.0, 1.0), v(0.0, 0.0, -1.0), 100);
    let r = compute_pose(
        &g,
        &cfg(OrientationMethod::ShortestArc, NormalFacing::AsGiven),
    );
    assert_eq!(r.err(), Some(PoseError::NonFiniteCentroid));
}

// ---------------------------------------------------------------- FromStr

#[test]
fn orientation_method_from_str() {
    assert!(matches!(
        "normal_reference_x".parse::<OrientationMethod>(),
        Ok(OrientationMethod::NormalReferenceX)
    ));
    assert!(matches!(
        "shortest_arc".parse::<OrientationMethod>(),
        Ok(OrientationMethod::ShortestArc)
    ));
    assert!("unknown".parse::<OrientationMethod>().is_err());
    assert!("".parse::<OrientationMethod>().is_err());
}

#[test]
fn normal_facing_from_str() {
    assert!(matches!(
        "toward_camera".parse::<NormalFacing>(),
        Ok(NormalFacing::TowardCamera)
    ));
    assert!(matches!(
        "away_from_camera".parse::<NormalFacing>(),
        Ok(NormalFacing::AwayFromCamera)
    ));
    assert!(matches!(
        "as_given".parse::<NormalFacing>(),
        Ok(NormalFacing::AsGiven)
    ));
    assert!("unknown".parse::<NormalFacing>().is_err());
    assert!("".parse::<NormalFacing>().is_err());
}

// ---------------------------------------------------------------- round 2: near -Z normals
// Regression for the review finding: an exact `n.z == -1` special case is missed when
// normalisation leaves z a hair above -1.

// n = (0,0,-49): normalising via n * (1/49) gives z = -0.9999999999999999 (not exactly -1).
// Mathematically n = -Z, so shortest_arc must still be 180° about +X = (1,0,0,0)
// (w = 0, either sign accepted by the helper), and rotating +Z must give -Z.
#[test]
fn shortest_arc_near_minus_z_after_normalisation() {
    let g = geom(v(0.0, 0.0, 1.0), v(0.0, 0.0, -49.0), 100);
    let p = pose_of(
        &g,
        &cfg(OrientationMethod::ShortestArc, NormalFacing::AsGiven),
    );
    assert_quat(&p.orientation, ROT_X_180);
    assert_vec(rotate(&p.orientation, Z), (0.0, 0.0, -1.0));
}

// n = (1e-20,0,-1): |n| = 1 in f64, so n stays (1e-20,0,-1) — z is exactly -1 but n != -Z.
// The true shortest arc is ~180° about Z×n = (0,1e-20,0) ∝ +Y:
//   q = (0, 1e-20, 0, 1 + z) / |…|  ->  (0, 1, 0, ~5e-21) ≈ (0,1,0,0) within 1e-9.
// Rotating +Z by 180° about +Y gives (0,0,-1).
#[test]
fn shortest_arc_almost_minus_z_tilted_toward_x() {
    let g = geom(v(0.0, 0.0, 1.0), v(1e-20, 0.0, -1.0), 100);
    let p = pose_of(
        &g,
        &cfg(OrientationMethod::ShortestArc, NormalFacing::AsGiven),
    );
    assert_quat(&p.orientation, (0.0, 1.0, 0.0, 0.0));
    assert_vec(rotate(&p.orientation, Z), (0.0, 0.0, -1.0));
}

// normal_reference_x with n = (0,0,-49) -> n = -Z (up to rounding); z axis must map to -Z.
// (Regression guard; may already pass.)
#[test]
fn normal_reference_x_near_minus_z_after_normalisation() {
    let g = geom(v(0.0, 0.0, 1.0), v(0.0, 0.0, -49.0), 100);
    let p = pose_of(
        &g,
        &cfg(OrientationMethod::NormalReferenceX, NormalFacing::AsGiven),
    );
    assert_vec(rotate(&p.orientation, Z), (0.0, 0.0, -1.0));
}

// ---------------------------------------------------------------- round 2: huge finite normals
// n = (1e200,1e200,1e200) is finite and non-zero; naive |n| = sqrt(3e400) overflows to inf.
// It must not be DegenerateNormal and must give the same result as n = (1,1,1)/√3.
// c = (0,0,-1): n·c < 0, and as_given is used anyway, so no flip.

fn huge_normal() -> Geometry {
    geom(v(0.0, 0.0, -1.0), v(1e200, 1e200, 1e200), 100)
}

// shortest_arc to n = (s,s,s), s = 1/√3: Z×n = (-s, s, 0), 1+Z·n = 1+s, |·|² = 2+2s
//   q = (-s, s, 0, 1+s)/√(2+2s) = (-0.32505758.., 0.32505758.., 0, 0.88807383..)
#[test]
fn shortest_arc_huge_finite_normal() {
    let p = pose_of(
        &huge_normal(),
        &cfg(OrientationMethod::ShortestArc, NormalFacing::AsGiven),
    );
    assert_quat(
        &p.orientation,
        (
            -0.325_057_583_671_868_2,
            0.325_057_583_671_868_2,
            0.0,
            0.888_073_833_977_115_3,
        ),
    );
    assert_vec(rotate(&p.orientation, Z), (S, S, S));
}

// normal_reference_x, n = z = (1,1,1)/√3:
//   x = X - (X·n)n = (1,0,0) - (1/3)(1,1,1) = (2,-1,-1)/3 -> (2,-1,-1)/√6
//   y = z × x = (1,1,1)×(2,-1,-1)/√18 = (0,3,-3)/√18 = (0,1,-1)/√2
//   R = [ 2/√6   0     1/√3 ]
//       [-1/√6   1/√2  1/√3 ]
//       [-1/√6  -1/√2  1/√3 ]
//   tr = 2/√6 + 1/√2 + 1/√3 ≈ 2.10096, w = √(1+tr)/2 ≈ 0.88047624
//   x = (R21-R12)/4w = (-1/√2-1/√3)/4w ≈ -0.36470520
//   y = (R02-R20)/4w = ( 1/√3+1/√6)/4w ≈  0.27984814
//   z = (R10-R01)/4w = (-1/√6-0   )/4w ≈ -0.11591690
#[test]
fn normal_reference_x_huge_finite_normal() {
    let p = pose_of(
        &huge_normal(),
        &cfg(OrientationMethod::NormalReferenceX, NormalFacing::AsGiven),
    );
    assert_quat(
        &p.orientation,
        (
            -0.364_705_199_631_000_84,
            0.279_848_142_333_121_33,
            -0.115_916_895_959_295_15,
            0.880_476_239_217_149_3,
        ),
    );
    let r6 = 6f64.sqrt();
    assert_vec(rotate(&p.orientation, Z), (S, S, S));
    assert_vec(rotate(&p.orientation, X), (2.0 / r6, -1.0 / r6, -1.0 / r6));
}

// Same huge normal with toward_camera: n·c = -1e200 < 0 -> no flip -> same as as_given.
#[test]
fn huge_finite_normal_toward_camera_is_not_flipped() {
    let p = pose_of(
        &huge_normal(),
        &cfg(OrientationMethod::ShortestArc, NormalFacing::TowardCamera),
    );
    assert_vec(rotate(&p.orientation, Z), (S, S, S));
}

// ---------------------------------------------------------------- round 3: underflow in quaternion normalisation
// n = (1e-170,0,-1): |n|² = 1 + 1e-340 = 1 in f64, so n is unchanged and z = -1 exactly, n != -Z.
// Shortest arc +Z -> n: Z×n = (-ny, nx, 0) = (0, 1e-170, 0), w = 1 + Z·n = 1 - 1 = 0,
//   so the unnormalised quaternion is (0, 1e-170, 0, 0).
// Its squared length is (1e-170)² = 1e-340, below the smallest f64 subnormal (~4.9e-324),
// so a naive sqrt(x²+y²+z²+w²) underflows to 0 and dividing by it gives NaN.
// Correct result (scale-invariant direction): (0, 1, 0, 0) = 180° about +Y
// (w = 0, either sign accepted). Rotating +Z gives (0,0,-1) up to ~1e-170.
#[test]
fn shortest_arc_tiny_tilt_from_minus_z_does_not_underflow_to_nan() {
    let g = geom(v(0.0, 0.0, 1.0), v(1e-170, 0.0, -1.0), 100);
    let p = pose_of(
        &g,
        &cfg(OrientationMethod::ShortestArc, NormalFacing::AsGiven),
    );
    let q = &p.orientation;
    assert!(
        q.x.is_finite() && q.y.is_finite() && q.z.is_finite() && q.w.is_finite(),
        "quaternion has non-finite component: ({}, {}, {}, {})",
        q.x,
        q.y,
        q.z,
        q.w
    );
    assert_quat(q, (0.0, 1.0, 0.0, 0.0));
    assert_vec(rotate(q, Z), (0.0, 0.0, -1.0));
}

// ---------------------------------------------------------------- round 4: subnormal normal
// n = (1e-310,0,0): finite and non-zero, but a subnormal f64 (< ~2.2e-308).
// Its length is 1e-310, far below MIN_NORMAL_LENGTH = 1e-9, so it must be DegenerateNormal for
// both methods. If the length check is skipped or the normal is rescaled first, the code instead
// returns Ok with a +X normal or NaN: the length test must use the true length.
#[test]
fn subnormal_normal_is_degenerate() {
    let g = geom(v(0.0, 0.0, 1.0), v(1e-310, 0.0, 0.0), 100);
    for method in [
        OrientationMethod::ShortestArc,
        OrientationMethod::NormalReferenceX,
    ] {
        let r = compute_pose(&g, &cfg(method, NormalFacing::AsGiven));
        assert_eq!(r.err(), Some(PoseError::DegenerateNormal));
    }
}

// ---------------------------------------------------------------- round 5: Pose.normal (issue #1 array round)
// `Pose.normal` is the unit normal actually used: the input normal normalised,
// then flipped by the facing rule. Rotating +Z by `orientation` gives `normal`.

fn assert_normal(p: &Pose, e: (f64, f64, f64)) {
    assert_vec((p.normal.x, p.normal.y, p.normal.z), e);
    let r = rotate(&p.orientation, Z);
    assert_vec(r, (p.normal.x, p.normal.y, p.normal.z));
}

const BOTH_METHODS: [OrientationMethod; 2] = [
    OrientationMethod::ShortestArc,
    OrientationMethod::NormalReferenceX,
];

// Facing plane n=(0,0,-1), c=(0,0,1): toward/as_given keep -Z, away flips to +Z.
#[test]
fn pose_normal_facing_plane_per_facing_rule() {
    for method in BOTH_METHODS {
        let p = pose_of(&facing_plane(), &cfg(method, NormalFacing::TowardCamera));
        assert_normal(&p, (0.0, 0.0, -1.0));
        let p = pose_of(&facing_plane(), &cfg(method, NormalFacing::AwayFromCamera));
        assert_normal(&p, (0.0, 0.0, 1.0));
        let p = pose_of(&facing_plane(), &cfg(method, NormalFacing::AsGiven));
        assert_normal(&p, (0.0, 0.0, -1.0));
    }
}

// n=(0,0,1), c=(0,0,1): toward_camera flips to -Z; away and as_given keep +Z.
#[test]
fn pose_normal_flipped_toward_camera() {
    let g = geom(v(0.0, 0.0, 1.0), v(0.0, 0.0, 1.0), 100);
    for method in BOTH_METHODS {
        let p = pose_of(&g, &cfg(method, NormalFacing::TowardCamera));
        assert_normal(&p, (0.0, 0.0, -1.0));
        let p = pose_of(&g, &cfg(method, NormalFacing::AwayFromCamera));
        assert_normal(&p, (0.0, 0.0, 1.0));
        let p = pose_of(&g, &cfg(method, NormalFacing::AsGiven));
        assert_normal(&p, (0.0, 0.0, 1.0));
    }
}

// (0,0,-5) is normalised to (0,0,-1).
#[test]
fn pose_normal_is_unit_length() {
    let g = geom(v(0.0, 0.0, 1.0), v(0.0, 0.0, -5.0), 100);
    for method in BOTH_METHODS {
        let p = pose_of(&g, &cfg(method, NormalFacing::AsGiven));
        assert_normal(&p, (0.0, 0.0, -1.0));
    }
}

// Oblique (1,1,-1), c=(0,0,2): toward -> (s,s,-s), away -> (-s,-s,s).
#[test]
fn pose_normal_oblique() {
    for method in BOTH_METHODS {
        let p = pose_of(&oblique(), &cfg(method, NormalFacing::TowardCamera));
        assert_normal(&p, (S, S, -S));
        let p = pose_of(&oblique(), &cfg(method, NormalFacing::AwayFromCamera));
        assert_normal(&p, (-S, -S, S));
    }
}

// Huge finite normal (1e200,...) -> (s,s,s) without overflow.
#[test]
fn pose_normal_huge_finite_normal() {
    for method in BOTH_METHODS {
        let p = pose_of(&huge_normal(), &cfg(method, NormalFacing::AsGiven));
        assert_normal(&p, (S, S, S));
    }
}

// normal_reference_x fallback case n = +X: normal stays +X.
#[test]
fn pose_normal_plus_x() {
    let g = geom(v(0.0, 0.0, 1.0), v(1.0, 0.0, 0.0), 100);
    for method in BOTH_METHODS {
        let p = pose_of(&g, &cfg(method, NormalFacing::AsGiven));
        assert_normal(&p, X);
    }
}

// ---------------------------------------------------------------- round 5: plane not computed
// Upstream sends all plane fields NaN when the plane was not computed.
#[test]
fn all_nan_plane_is_degenerate_normal() {
    let g = Geometry {
        centroid: v(0.0, 0.0, 1.0),
        plane: Plane {
            normal: v(f64::NAN, f64::NAN, f64::NAN),
            distance: f64::NAN,
        },
        point_count: 100,
    };
    for method in BOTH_METHODS {
        for facing in [
            NormalFacing::TowardCamera,
            NormalFacing::AwayFromCamera,
            NormalFacing::AsGiven,
        ] {
            let r = compute_pose(&g, &cfg(method, facing));
            assert_eq!(r.err(), Some(PoseError::DegenerateNormal));
        }
    }
}
