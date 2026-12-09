//! Node `object_pose`, a step of the pipeline scheduler
//! (pipeline_scheduler_step, pipeline_scheduler v0.1.1 contract 5). Port
//! `geometry` (`~/input/geometry`, vision_interfaces/msg/ObjectGeometryArray)
//! is paired by `header.request_id`; on a StepCommand ONCE for its step,
//! once that request's input is there, it computes one pose per item with
//! node_core::compute_pose_array and publishes port `pose`
//! (`~/output/pose`, vision_interfaces/msg/ObjectPoseArray, same header).
//! Items that fail are skipped and logged, and the request ends DONE with
//! the skipped items in its detail; when no item gives a pose (or there is
//! none), nothing is published, a warning is logged and the request ends
//! FAILED with the reason and every failed item.
//!
//! Topic names, each port's QoS and the pose parameters
//! (`orientation.method`, `orientation.normal_facing`, `min_points`) are
//! mandatory parameters, as are `scheduler.step`, `scheduler.node`,
//! `scheduler.wiring.enabled` and `scheduler.input_buffer`: their values
//! come from config/object_pose.param.yaml (or a later layer), never from
//! code.

use std::process::ExitCode;
use std::sync::Arc;
use std::time::Duration;

use node_core::{compute_pose_array, NormalFacing, OrientationMethod, PoseConfig};
use node_ros::mapping::{geometry_items, pose_array};
use node_ros::rclrs::*;
use node_ros::step::{describe, step_outcome, step_report, StepOutcome, StepReport};
use pipeline_scheduler_step::ros::{StepNode, StepRequest};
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

    // Reads scheduler.step / .node / .wiring.enabled / .input_buffer and
    // talks to the scheduler; keep it alive while the node spins.
    let step = StepNode::new(&node)?;
    let logger = node.logger().clone();
    let publisher =
        step.output::<ObjectPoseArray>("pose", output.as_str(), output_qos.profile())?;
    // Paired by request_id: a ONCE runs with the input of its request.
    step.paired_input::<ObjectGeometryArray, _, _>(
        "geometry",
        input.as_str(),
        input_qos.profile(),
        |msg: &ObjectGeometryArray| msg.header.request_id.clone(),
        |_msg: ObjectGeometryArray| {},
    )?;
    step.on_command(move |req: StepRequest| {
        let Some(msg) = req.input::<ObjectGeometryArray>("geometry") else {
            req.failed("input 'geometry' missing although paired");
            return;
        };
        let result = compute_pose_array(&geometry_items(&msg), &config);
        let report = step_report(&result);
        match &report {
            StepReport::Failed { reason, skipped } if skipped.is_empty() => log::warn!(
                "input/geometry: request '{}': {reason}; nothing published",
                msg.header.request_id
            ),
            StepReport::Failed { reason, skipped } => log::warn!(
                "input/geometry: request '{}': {reason}; nothing published: {}",
                msg.header.request_id,
                describe(skipped)
            ),
            StepReport::Succeeded { skipped } if !skipped.is_empty() => log::info!(
                "input/geometry: request '{}': skipped {} item(s): {}",
                msg.header.request_id,
                skipped.len(),
                describe(skipped)
            ),
            StepReport::Succeeded { .. } => {}
        }
        if let Ok(out) = &result {
            if let Err(e) = publisher.publish(pose_array(&msg.header, &out.poses)) {
                // A failed message must not stop the node; repeats are throttled.
                log_error!(
                    logger.throttle(Duration::from_secs(1)),
                    "output/pose: publish failed: {e}"
                );
                req.failed(&format!("output 'pose': publish failed: {e}"));
                return;
            }
        }
        match step_outcome(&report) {
            StepOutcome::Done => req.done(),
            StepOutcome::DoneWith(detail) => req.done_with(&detail),
            StepOutcome::Failed(reason) => req.failed(&reason),
        }
    });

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
