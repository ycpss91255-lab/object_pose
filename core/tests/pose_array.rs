//! Integration tests for `object_pose_core::compute_pose_array` (issue #1):
//! one result per request, input order kept, all-or-nothing on failure.

use object_pose_core::{
    compute_pose, compute_pose_array, Geometry, GeometryItem, ItemError, NormalFacing,
    OrientationMethod, Plane, PoseConfig, PoseError, PoseItem, Vec3,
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
fn empty_input_gives_empty_array() {
    let r = compute_pose_array(&[], &cfg());
    assert_eq!(r.expect("empty input must succeed").len(), 0);
}

#[test]
fn single_item_matches_compute_pose() {
    let items = [item("cup", 7, good_a())];
    let out = compute_pose_array(&items, &cfg()).expect("should succeed");
    assert_eq!(out.len(), 1);
    assert_eq!(out[0].prompt_name, "cup");
    assert_eq!(out[0].instance_id, 7);
    assert_eq!(out[0].pose, compute_pose(&good_a(), &cfg()).unwrap());
}

#[test]
fn keeps_input_order_and_carries_ids() {
    let items = [
        item("box", 3, good_b()),
        item("cup", 0, good_a()),
        item("box", 1, good_c()),
    ];
    let out: Vec<PoseItem> = compute_pose_array(&items, &cfg()).expect("should succeed");
    assert_eq!(out.len(), 3);
    for (o, i) in out.iter().zip(items.iter()) {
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
    assert_eq!(out[0].pose, compute_pose(&good_a(), &c).unwrap());
    assert_eq!(out[1].pose, compute_pose(&good_b(), &c).unwrap());
}

#[test]
fn single_failing_item_is_reported() {
    let items = [item("plate", 9, nan_plane())];
    let err = compute_pose_array(&items, &cfg()).err().expect("must fail");
    assert_eq!(
        err,
        ItemError {
            index: 0,
            prompt_name: "plate".to_string(),
            instance_id: 9,
            error: PoseError::DegenerateNormal,
        }
    );
}

#[test]
fn any_failure_fails_whole_array_with_no_partial_result() {
    let items = [
        item("cup", 0, good_a()),
        item("box", 4, geom(v(0.0, 0.0, 1.0), v(0.0, 0.0, -1.0), 2)),
        item("cup", 1, good_b()),
    ];
    let r: Result<Vec<PoseItem>, ItemError> = compute_pose_array(&items, &cfg());
    let err = r.err().expect("must fail, no partial result");
    assert_eq!(
        err,
        ItemError {
            index: 1,
            prompt_name: "box".to_string(),
            instance_id: 4,
            error: PoseError::TooFewPoints { count: 2, min: 3 },
        }
    );
}

#[test]
fn first_failing_item_is_reported_when_several_fail() {
    let items = [
        item("cup", 0, good_a()),
        item(
            "box",
            5,
            geom(v(f64::NAN, 0.0, 1.0), v(0.0, 0.0, -1.0), 100),
        ),
        item("plate", 6, nan_plane()),
        item("box", 7, geom(v(0.0, 0.0, 1.0), v(0.0, 0.0, -1.0), 0)),
    ];
    let err = compute_pose_array(&items, &cfg()).err().expect("must fail");
    assert_eq!(err.index, 1);
    assert_eq!(err.prompt_name, "box");
    assert_eq!(err.instance_id, 5);
    assert_eq!(err.error, PoseError::NonFiniteCentroid);
}

#[test]
fn last_item_failing_still_fails_whole_array() {
    let items = [
        item("cup", 0, good_a()),
        item("cup", 1, good_b()),
        item("plate", 2, nan_plane()),
    ];
    let err = compute_pose_array(&items, &cfg()).err().expect("must fail");
    assert_eq!(err.index, 2);
    assert_eq!(err.prompt_name, "plate");
    assert_eq!(err.instance_id, 2);
    assert_eq!(err.error, PoseError::DegenerateNormal);
}

#[test]
fn output_pose_carries_used_unit_normal() {
    let items = [item("box", 0, good_b())];
    let out = compute_pose_array(&items, &cfg()).expect("should succeed");
    let n = out[0].pose.normal;
    let s = 1.0 / 3f64.sqrt();
    assert!((n.x - s).abs() < 1e-9 && (n.y - s).abs() < 1e-9 && (n.z + s).abs() < 1e-9);
}
