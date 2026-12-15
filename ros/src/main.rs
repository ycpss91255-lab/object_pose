use std::process::ExitCode;
use std::sync::Arc;
use std::time::Duration;

use node_core::{compute_pose_array, NormalFacing, OrientationMethod, PoseConfig};
use node_ros::mapping::{geometry_items, pose_array};
use node_ros::rclrs::*;
use node_ros::step::{
    describe, singular_markers, step_outcome, step_report, StepOutcome, StepReport,
};
use pipeline_scheduler_step::ros::{StepNode, StepRequest};
use ros_env::vision_interfaces::msg::{ObjectGeometryArray, ObjectPoseArray};

const NODE_NAME: &str = "object_pose";
const METHOD_PARAM: &str = "orientation.method";
const FACING_PARAM: &str = "orientation.normal_facing";
const ANGLE_PARAM: &str = "orientation.min_singular_angle_deg";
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
    let node = executor
        .create_node(NODE_NAME.arguments(node_ros::params::cli_param_args(std::env::args())))?;
    node_ros::logging::install(&node)?;
    let mut readiness = node_ros::ready::Readiness::begin(&node)?;

    let input = node_ros::topics::input(&node, "geometry")?;
    let output = node_ros::topics::output(&node, "pose")?;
    let input_qos = node_ros::qos::input(&node, "geometry")?;
    let output_qos = node_ros::qos::output(&node, "pose")?;
    let method = mandatory::<Arc<str>>(&node, METHOD_PARAM)?;
    let facing = mandatory::<Arc<str>>(&node, FACING_PARAM)?;
    let min_points = mandatory::<i64>(&node, MIN_POINTS_PARAM)?;

    let angle = mandatory::<f64>(&node, ANGLE_PARAM)?;
    let min_singular_angle_deg = angle.get();
    if !(0.0..=90.0).contains(&min_singular_angle_deg) {
        return Err(
            format!("parameter '{ANGLE_PARAM}': expected finite degrees in [0, 90]").into(),
        );
    }

    let config = PoseConfig {
        min_singular_angle_deg,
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

    let step = StepNode::new(&node)?;
    let logger = node.logger().clone();
    let publisher =
        step.output::<ObjectPoseArray>("pose", output.as_str(), output_qos.profile())?;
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
        let mut markers = String::new();
        if let Ok(out) = &result {
            if let Err(e) = publisher.publish(pose_array(&msg.header, &out.poses)) {
                log_error!(
                    logger.throttle(Duration::from_secs(1)),
                    "output/pose: publish failed: {e}"
                );
                req.failed(&format!("output 'pose': publish failed: {e}"));
                return;
            }
            markers = singular_markers(&out.poses, config.min_singular_angle_deg);
            if !markers.is_empty() {
                log::warn!(
                    "input/geometry: request '{}': {markers}",
                    msg.header.request_id
                );
            }
        }
        match step_outcome(&report, markers) {
            StepOutcome::Done => req.done(),
            StepOutcome::DoneWith(detail) => req.done_with(&detail),
            StepOutcome::Failed(reason) => req.failed(&reason),
        }
    });

    node_ros::shutdown::halt_on_signals(executor.commands().clone())?;
    readiness.ready()?;

    executor.spin(SpinOptions::default()).first_error()?;
    readiness.finish()?;
    Ok(())
}

fn mandatory<T: ParameterVariant + 'static>(
    node: &Node,
    name: &str,
) -> Result<MandatoryParameter<T>, String> {
    node.declare_parameter::<T>(name)
        .mandatory()
        .map_err(|e| format!("parameter '{name}': {e}"))
}
