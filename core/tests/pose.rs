use node_core::{
    compute_pose, Geometry, NormalFacing, OrientationMethod, Plane, Pose, PoseConfig, PoseError,
    Quaternion, Vec3,
};

const TOL: f64 = 1e-9;

fn v(x: f64, y: f64, z: f64) -> Vec3 {
    Vec3 { x, y, z }
}

fn geom(centroid: Vec3, normal: Vec3, point_count: usize) -> Geometry {
    Geometry {
        centroid,
        plane: Plane {
            normal,
            distance: 0.0,
        },
        point_count,
    }
}

fn cfg(method: OrientationMethod, normal_facing: NormalFacing) -> PoseConfig {
    PoseConfig {
        method,
        normal_facing,
        min_points: 3,
        min_singular_angle_deg: 0.0,
    }
}

fn pose_of(g: &Geometry, c: &PoseConfig) -> Pose {
    compute_pose(g, c).expect("compute_pose should succeed for this input")
}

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

fn facing_plane() -> Geometry {
    geom(v(0.0, 0.0, 1.0), v(0.0, 0.0, -1.0), 100)
}

#[test]
fn shortest_arc_facing_plane_toward_camera() {
    let p = pose_of(
        &facing_plane(),
        &cfg(OrientationMethod::ShortestArc, NormalFacing::TowardCamera),
    );
    assert_quat(&p.orientation, ROT_X_180);
    assert_vec(rotate(&p.orientation, Z), (0.0, 0.0, -1.0));
}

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

#[test]
fn away_from_camera_keeps_normal_pointing_away() {
    let g = geom(v(0.0, 0.0, 1.0), v(0.0, 0.0, 1.0), 100);
    let p = pose_of(
        &g,
        &cfg(OrientationMethod::ShortestArc, NormalFacing::AwayFromCamera),
    );
    assert_quat(&p.orientation, IDENTITY);
}

#[test]
fn as_given_never_flips() {
    let g = geom(v(0.0, 0.0, 1.0), v(0.0, 0.0, 1.0), 100);
    let p = pose_of(
        &g,
        &cfg(OrientationMethod::ShortestArc, NormalFacing::AsGiven),
    );
    assert_quat(&p.orientation, IDENTITY);
}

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

fn oblique() -> Geometry {
    geom(v(0.0, 0.0, 2.0), v(1.0, 1.0, -1.0), 100)
}

const S: f64 = 0.577_350_269_189_625_8;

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
        min_singular_angle_deg: 0.0,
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

#[test]
fn normal_reference_x_near_minus_z_after_normalisation() {
    let g = geom(v(0.0, 0.0, 1.0), v(0.0, 0.0, -49.0), 100);
    let p = pose_of(
        &g,
        &cfg(OrientationMethod::NormalReferenceX, NormalFacing::AsGiven),
    );
    assert_vec(rotate(&p.orientation, Z), (0.0, 0.0, -1.0));
}

fn huge_normal() -> Geometry {
    geom(v(0.0, 0.0, -1.0), v(1e200, 1e200, 1e200), 100)
}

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

#[test]
fn huge_finite_normal_toward_camera_is_not_flipped() {
    let p = pose_of(
        &huge_normal(),
        &cfg(OrientationMethod::ShortestArc, NormalFacing::TowardCamera),
    );
    assert_vec(rotate(&p.orientation, Z), (S, S, S));
}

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

fn assert_normal(p: &Pose, e: (f64, f64, f64)) {
    assert_vec((p.normal.x, p.normal.y, p.normal.z), e);
    let r = rotate(&p.orientation, Z);
    assert_vec(r, (p.normal.x, p.normal.y, p.normal.z));
}

const BOTH_METHODS: [OrientationMethod; 2] = [
    OrientationMethod::ShortestArc,
    OrientationMethod::NormalReferenceX,
];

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

#[test]
fn pose_normal_is_unit_length() {
    let g = geom(v(0.0, 0.0, 1.0), v(0.0, 0.0, -5.0), 100);
    for method in BOTH_METHODS {
        let p = pose_of(&g, &cfg(method, NormalFacing::AsGiven));
        assert_normal(&p, (0.0, 0.0, -1.0));
    }
}

#[test]
fn pose_normal_oblique() {
    for method in BOTH_METHODS {
        let p = pose_of(&oblique(), &cfg(method, NormalFacing::TowardCamera));
        assert_normal(&p, (S, S, -S));
        let p = pose_of(&oblique(), &cfg(method, NormalFacing::AwayFromCamera));
        assert_normal(&p, (-S, -S, S));
    }
}

#[test]
fn pose_normal_huge_finite_normal() {
    for method in BOTH_METHODS {
        let p = pose_of(&huge_normal(), &cfg(method, NormalFacing::AsGiven));
        assert_normal(&p, (S, S, S));
    }
}

#[test]
fn pose_normal_plus_x() {
    let g = geom(v(0.0, 0.0, 1.0), v(1.0, 0.0, 0.0), 100);
    for method in BOTH_METHODS {
        let p = pose_of(&g, &cfg(method, NormalFacing::AsGiven));
        assert_normal(&p, X);
    }
}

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

#[test]
fn extreme_finite_distances_preserve_position_normal_and_rotation() {
    for z in [1e-200, 1e-3, 1e6, 1e200] {
        let g = geom(v(0.0, 0.0, z), v(0.0, 3e200, 4e200), 3);
        for method in [
            OrientationMethod::NormalReferenceX,
            OrientationMethod::ShortestArc,
        ] {
            let p = pose_of(&g, &cfg(method, NormalFacing::TowardCamera));
            assert_eq!(p.position, g.centroid);
            assert_vec((p.normal.x, p.normal.y, p.normal.z), (0.0, -0.6, -0.8));
            assert_vec(rotate(&p.orientation, Z), (0.0, -0.6, -0.8));
            assert_quat(&p.orientation, (0.9_f64.sqrt(), 0.0, 0.0, 0.1_f64.sqrt()));
        }
    }
}

#[test]
fn extreme_finite_distance_keeps_sign_of_toward_camera_dot_product() {
    let g = geom(v(0.0, 0.0, 1e-200), v(0.0, 1.0, 1e-200), 3);
    let p = pose_of(
        &g,
        &cfg(
            OrientationMethod::NormalReferenceX,
            NormalFacing::TowardCamera,
        ),
    );
    assert_eq!(p.normal, v(0.0, -1.0, -1e-200));
}

#[test]
fn near_singular_uses_the_method_and_the_oriented_normal() {
    let (s, c) = 1.0_f64.to_radians().sin_cos();
    for (method, normal) in [
        (OrientationMethod::NormalReferenceX, v(c, 0.0, -s)),
        (OrientationMethod::NormalReferenceX, v(-c, 0.0, -s)),
        (OrientationMethod::ShortestArc, v(s, 0.0, c)),
    ] {
        let g = geom(v(0.0, 0.0, 1.0), normal, 3);
        let mut config = cfg(method, NormalFacing::TowardCamera);
        config.min_singular_angle_deg = 2.0;
        let marked = pose_of(&g, &config);
        config.min_singular_angle_deg = 0.5;
        let safe = pose_of(&g, &config);
        let angle = marked.near_singular_angle_deg.expect("missing angle");
        assert!((angle - 1.0).abs() < TOL, "{angle}");
        assert_eq!(safe.near_singular_angle_deg, None);
        assert_eq!(marked.position, g.centroid);
        assert_eq!(marked.normal, safe.normal);
        assert_eq!(marked.orientation, safe.orientation);
    }
}

#[test]
fn singular_angle_keeps_exact_axes_and_zero_disables_marking() {
    for (method, safe, singular) in [
        (
            OrientationMethod::NormalReferenceX,
            v(0.0, 0.0, -1.0),
            v(1.0, 0.0, 0.0),
        ),
        (
            OrientationMethod::ShortestArc,
            v(0.0, 0.0, 1.0),
            v(0.0, 0.0, -1.0),
        ),
    ] {
        let center = v(0.0, 0.0, 1.0);
        let mut config = cfg(method, NormalFacing::AsGiven);
        config.min_singular_angle_deg = 90.0;
        let unmarked = pose_of(&geom(center, safe, 3), &config);
        assert_eq!(unmarked.near_singular_angle_deg, None);
        let g = geom(center, singular, 3);
        let marked = pose_of(&g, &config);
        config.min_singular_angle_deg = 0.0;
        let disabled = pose_of(&g, &config);
        assert_eq!(marked.near_singular_angle_deg, Some(0.0));
        assert_eq!(disabled.near_singular_angle_deg, None);
        assert_eq!(marked.position, disabled.position);
        assert_eq!(marked.normal, disabled.normal);
        assert_eq!(marked.orientation, disabled.orientation);
    }
}
