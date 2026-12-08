//! object_pose#1: the vision_interfaces message <-> node_core mapping is a
//! set of pure functions (node_ros::mapping), testable without a ROS graph.
//!
//! - `geometry_item(&ObjectGeometry) -> GeometryItem`:
//!   point_count = points.width * points.height,
//!   plane.normal = coef[0..3], plane.distance = coef[3],
//!   centroid, prompt_name, instance_id passed through.
//! - `geometry_items(&ObjectGeometryArray) -> Vec<GeometryItem>`, in order.
//! - `object_pose(&PoseItem) -> ObjectPose`: prompt_name, instance_id,
//!   pose (position, orientation x/y/z/w) and normal.
//! - `pose_array(&RequestHeader, &[PoseItem]) -> ObjectPoseArray`: the
//!   header unchanged, one ObjectPose per item, in order.

use node_core::{Geometry, GeometryItem, Plane, Pose, PoseItem, Quaternion, Vec3};
use node_ros::mapping::{geometry_item, geometry_items, object_pose, pose_array};
use ros_env::builtin_interfaces::msg::Time;
use ros_env::vision_interfaces::msg::{
    ObjectGeometry, ObjectGeometryArray, ObjectPose, RequestHeader,
};

fn geometry(prompt: &str, id: u32, c: [f64; 3], wh: (u32, u32), coef: [f64; 4]) -> ObjectGeometry {
    let mut g = ObjectGeometry {
        prompt_name: prompt.to_string(),
        instance_id: id,
        ..Default::default()
    };
    g.centroid.x = c[0];
    g.centroid.y = c[1];
    g.centroid.z = c[2];
    g.points.width = wh.0;
    g.points.height = wh.1;
    g.plane.coef = coef;
    g
}

fn header() -> RequestHeader {
    RequestHeader {
        request_id: "req-42".to_string(),
        stamp: Time {
            sec: 12,
            nanosec: 34,
        },
        frame_id: "camera".to_string(),
    }
}

fn pose_item(prompt: &str, id: u32, p: [f64; 3], q: [f64; 4], n: [f64; 3]) -> PoseItem {
    PoseItem {
        prompt_name: prompt.to_string(),
        instance_id: id,
        pose: Pose {
            position: Vec3 {
                x: p[0],
                y: p[1],
                z: p[2],
            },
            orientation: Quaternion {
                x: q[0],
                y: q[1],
                z: q[2],
                w: q[3],
            },
            normal: Vec3 {
                x: n[0],
                y: n[1],
                z: n[2],
            },
        },
    }
}

#[test]
fn geometry_item_maps_every_field() {
    let g = geometry("cup", 7, [0.1, -0.2, 1.5], (4, 3), [0.0, 0.6, -0.8, 1.25]);
    assert_eq!(
        geometry_item(&g),
        GeometryItem {
            prompt_name: "cup".to_string(),
            instance_id: 7,
            geometry: Geometry {
                centroid: Vec3 {
                    x: 0.1,
                    y: -0.2,
                    z: 1.5
                },
                plane: Plane {
                    normal: Vec3 {
                        x: 0.0,
                        y: 0.6,
                        z: -0.8
                    },
                    distance: 1.25,
                },
                point_count: 12,
            },
        }
    );
}

#[test]
fn point_count_is_width_times_height() {
    for (w, h, want) in [
        (0, 0, 0),
        (5, 0, 0),
        (640, 1, 640),
        (1, 480, 480),
        (640, 480, 307_200),
    ] {
        let g = geometry("a", 1, [0.0, 0.0, 1.0], (w, h), [0.0, 0.0, -1.0, 1.0]);
        assert_eq!(
            geometry_item(&g).geometry.point_count,
            want,
            "width {w} height {h}"
        );
    }
}

#[test]
fn point_count_does_not_overflow_u32() {
    // 70000 * 70000 > u32::MAX: the product is taken in usize.
    let g = geometry(
        "a",
        1,
        [0.0, 0.0, 1.0],
        (70_000, 70_000),
        [0.0, 0.0, -1.0, 1.0],
    );
    assert_eq!(geometry_item(&g).geometry.point_count, 4_900_000_000usize);
}

#[test]
fn nan_plane_is_passed_through_as_nan() {
    // Plane not computed upstream: coef all NaN; the core decides it fails.
    let g = geometry("box", 8, [0.0, 0.0, 1.0], (10, 1), [f64::NAN; 4]);
    let p = geometry_item(&g).geometry.plane;
    assert!(p.normal.x.is_nan() && p.normal.y.is_nan() && p.normal.z.is_nan());
    assert!(p.distance.is_nan());
}

#[test]
fn geometry_items_keeps_the_input_order() {
    let msg = ObjectGeometryArray {
        header: header(),
        geometries: vec![
            geometry("b", 2, [0.0, 0.0, 1.0], (1, 1), [0.0, 0.0, -1.0, 0.0]),
            geometry("a", 1, [0.0, 0.0, 2.0], (2, 1), [0.0, 0.0, -1.0, 0.0]),
            geometry("c", 3, [0.0, 0.0, 3.0], (3, 1), [0.0, 0.0, -1.0, 0.0]),
        ],
    };
    let items = geometry_items(&msg);
    let got: Vec<(String, u32, usize)> = items
        .iter()
        .map(|i| (i.prompt_name.clone(), i.instance_id, i.geometry.point_count))
        .collect();
    assert_eq!(
        got,
        vec![("b".into(), 2, 1), ("a".into(), 1, 2), ("c".into(), 3, 3)]
    );
}

#[test]
fn geometry_items_of_an_empty_array_is_empty() {
    assert!(geometry_items(&ObjectGeometryArray::default()).is_empty());
}

#[test]
fn object_pose_maps_every_field() {
    let item = pose_item(
        "cup",
        7,
        [0.1, 0.2, 1.0],
        [1.0, 0.0, 0.0, 0.0],
        [0.0, 0.0, -1.0],
    );
    let m: ObjectPose = object_pose(&item);
    assert_eq!(m.prompt_name, "cup");
    assert_eq!(m.instance_id, 7);
    assert_eq!(
        (m.pose.position.x, m.pose.position.y, m.pose.position.z),
        (0.1, 0.2, 1.0)
    );
    assert_eq!(
        (
            m.pose.orientation.x,
            m.pose.orientation.y,
            m.pose.orientation.z,
            m.pose.orientation.w
        ),
        (1.0, 0.0, 0.0, 0.0)
    );
    assert_eq!((m.normal.x, m.normal.y, m.normal.z), (0.0, 0.0, -1.0));
}

#[test]
fn object_pose_keeps_quaternion_component_order() {
    // Distinct values catch a swapped x/y/z/w.
    let item = pose_item("q", 1, [0.0; 3], [0.1, 0.2, 0.3, 0.9], [0.0, 0.0, 1.0]);
    let o = object_pose(&item).pose.orientation;
    assert_eq!((o.x, o.y, o.z, o.w), (0.1, 0.2, 0.3, 0.9));
}

#[test]
fn pose_array_keeps_the_header_and_the_item_order() {
    let items = vec![
        pose_item(
            "b",
            2,
            [0.0, 0.0, 2.0],
            [1.0, 0.0, 0.0, 0.0],
            [0.0, 0.0, -1.0],
        ),
        pose_item(
            "a",
            1,
            [0.0, 0.0, 1.0],
            [1.0, 0.0, 0.0, 0.0],
            [0.0, 0.0, -1.0],
        ),
    ];
    let m = pose_array(&header(), &items);
    assert_eq!(m.header.request_id, "req-42");
    assert_eq!((m.header.stamp.sec, m.header.stamp.nanosec), (12, 34));
    assert_eq!(m.header.frame_id, "camera");
    let got: Vec<(String, u32, f64)> = m
        .poses
        .iter()
        .map(|p| (p.prompt_name.clone(), p.instance_id, p.pose.position.z))
        .collect();
    assert_eq!(got, vec![("b".into(), 2, 2.0), ("a".into(), 1, 1.0)]);
}

#[test]
fn pose_array_with_no_items_has_no_poses() {
    let m = pose_array(&header(), &[]);
    assert!(m.poses.is_empty());
    assert_eq!(m.header.request_id, "req-42");
}
