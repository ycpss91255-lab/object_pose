//! Node `object_pose`: subscribes `~/input/geometry`
//! (vision_interfaces/msg/ObjectGeometryArray), computes one pose per item
//! with node_core::compute_pose_array and publishes `~/output/pose`
//! (vision_interfaces/msg/ObjectPoseArray, same header). Items that fail
//! are skipped and logged; when no item gives a pose (or there is none),
//! nothing is published and a warning is logged.
//!
//! Topic names, each port's QoS and the pose parameters
//! (`orientation.method`, `orientation.normal_facing`, `min_points`) are
//! mandatory parameters: their values come from
//! config/object_pose.param.yaml (or a later layer), never from code.

use std::process::ExitCode;
use std::sync::Arc;
use std::time::Duration;

use node_core::{compute_pose_array, NormalFacing, OrientationMethod, PoseConfig, SkippedItem};
use node_ros::mapping::{geometry_items, pose_array};
use node_ros::rclrs::*;
use node_ros::step::{step_report, StepReport};
use ros_env::vision_interfaces::msg::{ObjectGeometryArray, ObjectPoseArray};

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
    let method = mandatory::<Arc<str>>(&node, METHOD_PARAM)?;
    let facing = mandatory::<Arc<str>>(&node, FACING_PARAM)?;
    let min_points = mandatory::<i64>(&node, MIN_POINTS_PARAM)?;

    let config = PoseConfig {
        method: method
            .get()
            .parse::<OrientationMethod>()
            .map_err(|e| format!("parameter '{METHOD_PARAM}': {e}"))?,
        normal_facing: facing
            .get()
            .parse::<NormalFacing>()
            .map_err(|e| format!("parameter '{FACING_PARAM}': {e}"))?,
        min_points: usize::try_from(min_points.get())
            .ok()
            .filter(|n| *n >= 1)
            .ok_or_else(|| {
                format!(
                    "parameter '{MIN_POINTS_PARAM}': invalid value {} (expected an integer >= 1)",
                    min_points.get()
                )
            })?,
    };

    let logger = node.logger().clone();
    let publisher =
        node.create_publisher::<ObjectPoseArray>(output.as_str().qos(output_qos.profile()))?;
    let _subscription = node.create_subscription(
        input.as_str().qos(input_qos.profile()),
        move |msg: ObjectGeometryArray| {
            let result = compute_pose_array(&geometry_items(&msg), &config);
            // TODO(pipeline_scheduler#2): hand the report to the scheduler
            // integration as a StepStatus; for now it is only logged.
            match step_report(&result) {
                StepReport::Failed { reason, skipped } if skipped.is_empty() => log::warn!(
                    "input/geometry: request '{}': {reason}; nothing published",
                    msg.header.request_id
                ),
                StepReport::Failed { reason, skipped } => log::warn!(
                    "input/geometry: request '{}': {reason}; nothing published: {}",
                    msg.header.request_id,
                    describe(&skipped)
                ),
                StepReport::Succeeded { skipped } if !skipped.is_empty() => log::info!(
                    "input/geometry: request '{}': skipped {} item(s): {}",
                    msg.header.request_id,
                    skipped.len(),
                    describe(&skipped)
                ),
                StepReport::Succeeded { .. } => {}
            }
            let Ok(out) = result else { return };
            if let Err(e) = publisher.publish(pose_array(&msg.header, &out.poses)) {
                // A failed message must not stop the node; repeats are throttled.
                log_error!(
                    logger.throttle(Duration::from_secs(1)),
                    "output/pose: publish failed: {e}"
                );
            }
        },
    )?;

    // SIGINT / SIGTERM halt the spin, so the ready file is deleted below.
    node_ros::shutdown::halt_on_signals(executor.commands().clone())?;
    readiness.ready()?;

    executor.spin(SpinOptions::default()).first_error()?;
    readiness.finish()?;
    Ok(())
}

/// The items of a report, one per entry: prompt_name, instance_id, error.
fn describe(items: &[SkippedItem]) -> String {
    items
        .iter()
        .map(|s| {
            format!(
                "prompt_name={} instance_id={} ({:?})",
                s.prompt_name, s.instance_id, s.error
            )
        })
        .collect::<Vec<_>>()
        .join(", ")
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
