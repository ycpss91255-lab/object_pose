//! Node `object_pose`: subscribes `~/input/geometry`, publishes
//! `~/output/pose`. Topic names, each port's QoS and the pose parameters
//! (`orientation.method`, `orientation.normal_facing`, `min_points`) are
//! mandatory parameters: their values come from
//! config/object_pose.param.yaml (or a later layer), never from code.
//!
//! TODO(object_pose#1, round 2): the endpoints use the placeholder type
//! std_msgs/Empty and do no processing; they become
//! vision_interfaces/msg/ObjectGeometryArray -> ObjectPoseArray.

use std::process::ExitCode;
use std::sync::Arc;

use node_ros::rclrs::*;
use ros_env::std_msgs::msg::Empty as Placeholder;

const NODE_NAME: &str = "object_pose";
const METHOD_PARAM: &str = "orientation.method";
const FACING_PARAM: &str = "orientation.normal_facing";
const MIN_POINTS_PARAM: &str = "min_points";

fn main() -> ExitCode {
    match run() {
        Ok(()) => ExitCode::SUCCESS,
        Err(e) => {
            eprintln!("{NODE_NAME}: {e}");
            ExitCode::FAILURE
        }
    }
}

fn run() -> Result<(), Box<dyn std::error::Error>> {
    let context = Context::default_from_env()?;
    let mut executor = context.create_basic_executor();
    // `-p` beats both param files (repo < deployment < -p).
    let node = executor
        .create_node(NODE_NAME.arguments(node_ros::params::cli_param_args(std::env::args())))?;
    // The core's `log` records go to this node's ROS logger (rosout).
    node_ros::logging::install(&node)?;
    // An old ready file goes now; a new one only once initialisation is done.
    let mut readiness = node_ros::ready::Readiness::begin(&node)?;

    // Every handle stays alive until spin returns: rclrs undeclares a
    // parameter when its handle is dropped.
    let input = node_ros::topics::input(&node, "geometry")?;
    let output = node_ros::topics::output(&node, "pose")?;
    let input_qos = node_ros::qos::input(&node, "geometry")?;
    let output_qos = node_ros::qos::output(&node, "pose")?;
    let _method = mandatory::<Arc<str>>(&node, METHOD_PARAM)?;
    let _facing = mandatory::<Arc<str>>(&node, FACING_PARAM)?;
    let _min_points = mandatory::<i64>(&node, MIN_POINTS_PARAM)?;

    let _publisher =
        node.create_publisher::<Placeholder>(output.as_str().qos(output_qos.profile()))?;
    let _subscription = node.create_subscription(
        input.as_str().qos(input_qos.profile()),
        move |_msg: Placeholder| {},
    )?;

    // SIGINT / SIGTERM halt the spin, so the ready file is deleted below.
    node_ros::shutdown::halt_on_signals(executor.commands().clone())?;
    readiness.ready()?;

    executor.spin(SpinOptions::default()).first_error()?;
    readiness.finish()?;
    Ok(())
}

/// Declares the mandatory parameter `name`; the error names it.
fn mandatory<T: ParameterVariant + 'static>(
    node: &Node,
    name: &str,
) -> Result<MandatoryParameter<T>, String> {
    node.declare_parameter::<T>(name)
        .mandatory()
        .map_err(|e| format!("parameter '{name}': {e}"))
}
