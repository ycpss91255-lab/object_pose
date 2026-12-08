//! Integration tests for `object_pose_core::compute_pose_array` (issue #1):
//! failing items are skipped and listed; the step fails only when there are
//! no items or every item fails.

use object_pose_core::{
    compute_pose, compute_pose_array, ArrayError, Geometry, GeometryItem, NormalFacing,
    OrientationMethod, Plane, PoseArrayOutput, PoseConfig, PoseError, SkippedItem, Vec3,
};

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

fn item(prompt_name: &str, instance_id: u32, geometry: Geometry) -> GeometryItem {
    GeometryItem {
        prompt_name: prompt_name.to_string(),
        instance_id,
        geometry,
    }
}

fn cfg() -> PoseConfig {
    PoseConfig {
        method: OrientationMethod::NormalReferenceX,
        normal_facing: NormalFacing::TowardCamera,
        min_points: 3,
    }
}

fn good_a() -> Geometry {
    geom(v(0.1, -0.2, 1.5), v(0.0, 0.0, 1.0), 100)
}

fn good_b() -> Geometry {
    geom(v(0.0, 0.0, 2.0), v(1.0, 1.0, -1.0), 50)
}

fn good_c() -> Geometry {
    geom(v(-0.3, 0.4, 0.8), v(1.0, 0.0, 0.0), 10)
}

fn too_few_points(count: usize) -> Geometry {
    geom(v(0.0, 0.0, 1.0), v(0.0, 0.0, -1.0), count)
}

fn nan_centroid() -> Geometry {
    geom(v(f64::NAN, 0.0, 1.0), v(0.0, 0.0, -1.0), 100)
}

fn skipped(index: usize, prompt_name: &str, instance_id: u32, error: PoseError) -> SkippedItem {
    SkippedItem {
        index,
        prompt_name: prompt_name.to_string(),
        instance_id,
        error,
    }
}

fn nan_plane() -> Geometry {
    Geometry {
        centroid: v(0.0, 0.0, 1.0),
        plane: Plane {
            normal: v(f64::NAN, f64::NAN, f64::NAN),
            distance: f64::NAN,
        },
        point_count: 100,
    }
}

#[test]
fn empty_input_is_no_items_error() {
    let err = compute_pose_array(&[], &cfg()).expect_err("empty input must fail");
    assert_eq!(err, ArrayError::NoItems);
}

#[test]
fn single_item_matches_compute_pose() {
    let items = [item("cup", 7, good_a())];
    let out = compute_pose_array(&items, &cfg()).expect("should succeed");
    assert_eq!(out.poses.len(), 1);
    assert_eq!(out.poses[0].prompt_name, "cup");
    assert_eq!(out.poses[0].instance_id, 7);
    assert_eq!(out.poses[0].pose, compute_pose(&good_a(), &cfg()).unwrap());
    assert!(out.skipped.is_empty());
}

#[test]
fn all_success_keeps_input_order_and_skips_nothing() {
    let items = [
        item("box", 3, good_b()),
        item("cup", 0, good_a()),
        item("box", 1, good_c()),
    ];
    let out: PoseArrayOutput = compute_pose_array(&items, &cfg()).expect("should succeed");
    assert!(out.skipped.is_empty());
    assert_eq!(out.poses.len(), 3);
    for (o, i) in out.poses.iter().zip(items.iter()) {
        assert_eq!(o.prompt_name, i.prompt_name);
        assert_eq!(o.instance_id, i.instance_id);
        assert_eq!(o.pose, compute_pose(&i.geometry, &cfg()).unwrap());
    }
}

#[test]
fn each_pose_uses_the_given_config() {
    let c = PoseConfig {
        method: OrientationMethod::ShortestArc,
        normal_facing: NormalFacing::AwayFromCamera,
        min_points: 3,
    };
    let items = [item("a", 1, good_a()), item("b", 2, good_b())];
    let out = compute_pose_array(&items, &c).expect("should succeed");
    assert_eq!(out.poses[0].pose, compute_pose(&good_a(), &c).unwrap());
    assert_eq!(out.poses[1].pose, compute_pose(&good_b(), &c).unwrap());
}

#[test]
fn partial_failure_outputs_successes_and_lists_skipped_in_order() {
    let items = [
        item("cup", 0, good_a()),
        item("box", 5, nan_centroid()),
        item("cup", 1, good_b()),
        item("plate", 6, nan_plane()),
        item("box", 7, too_few_points(0)),
        item("box", 2, good_c()),
    ];
    let out = compute_pose_array(&items, &cfg()).expect("partial failure must succeed");

    let ids: Vec<(&str, u32)> = out
        .poses
        .iter()
        .map(|p| (p.prompt_name.as_str(), p.instance_id))
        .collect();
    assert_eq!(ids, vec![("cup", 0), ("cup", 1), ("box", 2)]);
    assert_eq!(out.poses[0].pose, compute_pose(&good_a(), &cfg()).unwrap());
    assert_eq!(out.poses[1].pose, compute_pose(&good_b(), &cfg()).unwrap());
    assert_eq!(out.poses[2].pose, compute_pose(&good_c(), &cfg()).unwrap());

    assert_eq!(
        out.skipped,
        vec![
            skipped(1, "box", 5, PoseError::NonFiniteCentroid),
            skipped(3, "plate", 6, PoseError::DegenerateNormal),
            skipped(4, "box", 7, PoseError::TooFewPoints { count: 0, min: 3 }),
        ]
    );
}

#[test]
fn nan_plane_item_is_skipped() {
    let items = [item("plate", 9, nan_plane()), item("cup", 0, good_a())];
    let out = compute_pose_array(&items, &cfg()).expect("should succeed");
    assert_eq!(out.poses.len(), 1);
    assert_eq!(out.poses[0].prompt_name, "cup");
    assert_eq!(out.poses[0].instance_id, 0);
    assert_eq!(
        out.skipped,
        vec![skipped(0, "plate", 9, PoseError::DegenerateNormal)]
    );
}

#[test]
fn last_item_failing_is_skipped_others_kept() {
    let items = [
        item("cup", 0, good_a()),
        item("cup", 1, good_b()),
        item("plate", 2, nan_plane()),
    ];
    let out = compute_pose_array(&items, &cfg()).expect("should succeed");
    assert_eq!(out.poses.len(), 2);
    assert_eq!(out.poses[0].instance_id, 0);
    assert_eq!(out.poses[1].instance_id, 1);
    assert_eq!(
        out.skipped,
        vec![skipped(2, "plate", 2, PoseError::DegenerateNormal)]
    );
}

#[test]
fn single_failing_item_is_all_failed() {
    let items = [item("plate", 9, nan_plane())];
    let err = compute_pose_array(&items, &cfg()).expect_err("must fail");
    assert_eq!(
        err,
        ArrayError::AllFailed {
            skipped: vec![skipped(0, "plate", 9, PoseError::DegenerateNormal)],
        }
    );
}

#[test]
fn every_item_failing_is_all_failed_with_all_listed_in_order() {
    let items = [
        item("box", 4, too_few_points(2)),
        item("plate", 6, nan_plane()),
        item("box", 5, nan_centroid()),
    ];
    let err = compute_pose_array(&items, &cfg()).expect_err("must fail");
    assert_eq!(
        err,
        ArrayError::AllFailed {
            skipped: vec![
                skipped(0, "box", 4, PoseError::TooFewPoints { count: 2, min: 3 }),
                skipped(1, "plate", 6, PoseError::DegenerateNormal),
                skipped(2, "box", 5, PoseError::NonFiniteCentroid),
            ],
        }
    );
}

#[test]
fn output_pose_carries_used_unit_normal() {
    let items = [item("box", 0, good_b())];
    let out = compute_pose_array(&items, &cfg()).expect("should succeed");
    let n = out.poses[0].pose.normal;
    let s = 1.0 / 3f64.sqrt();
    assert!((n.x - s).abs() < 1e-9 && (n.y - s).abs() < 1e-9 && (n.z + s).abs() < 1e-9);
}
