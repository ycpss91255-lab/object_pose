//! vision_interfaces messages <-> node_core types, as pure functions
//! (doc/node-spec.md, "核心與外層"): testable without a ROS graph.

use node_core::{Geometry, GeometryItem, Plane, PoseItem, Vec3};
use ros_env::geometry_msgs::msg::{Point, Pose, Quaternion, Vector3};
use ros_env::vision_interfaces::msg::{
    ObjectGeometry, ObjectGeometryArray, ObjectPose, ObjectPoseArray, RequestHeader,
};

/// One input item: point_count = points.width * points.height (in usize),
/// plane normal = coef[0..3], distance = coef[3]; centroid and ids as given.
pub fn geometry_item(g: &ObjectGeometry) -> GeometryItem {
    let c = &g.centroid;
    let k = &g.plane.coef;
    GeometryItem {
        prompt_name: g.prompt_name.clone(),
        instance_id: g.instance_id,
        geometry: Geometry {
            centroid: Vec3 {
                x: c.x,
                y: c.y,
                z: c.z,
            },
            plane: Plane {
                normal: Vec3 {
                    x: k[0],
                    y: k[1],
                    z: k[2],
                },
                distance: k[3],
            },
            point_count: g.points.width as usize * g.points.height as usize,
        },
    }
}

/// Every item of a request, in input order.
pub fn geometry_items(msg: &ObjectGeometryArray) -> Vec<GeometryItem> {
    msg.geometries.iter().map(geometry_item).collect()
}

/// One output item: ids, pose (position, orientation) and normal.
pub fn object_pose(item: &PoseItem) -> ObjectPose {
    let p = &item.pose;
    ObjectPose {
        prompt_name: item.prompt_name.clone(),
        instance_id: item.instance_id,
        pose: Pose {
            position: Point {
                x: p.position.x,
                y: p.position.y,
                z: p.position.z,
            },
            orientation: Quaternion {
                x: p.orientation.x,
                y: p.orientation.y,
                z: p.orientation.z,
                w: p.orientation.w,
            },
        },
        normal: Vector3 {
            x: p.normal.x,
            y: p.normal.y,
            z: p.normal.z,
        },
    }
}

/// The output message: the request's header unchanged, one pose per item.
pub fn pose_array(header: &RequestHeader, items: &[PoseItem]) -> ObjectPoseArray {
    ObjectPoseArray {
        header: header.clone(),
        poses: items.iter().map(object_pose).collect(),
    }
}
