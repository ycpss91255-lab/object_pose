use node_core::{ArrayError, PoseArrayOutput, PoseItem, SkippedItem};

#[derive(Debug, Clone, PartialEq)]
pub enum StepReport {
    Succeeded {
        skipped: Vec<SkippedItem>,
    },
    Failed {
        reason: String,
        skipped: Vec<SkippedItem>,
    },
}

pub fn step_report(result: &Result<PoseArrayOutput, ArrayError>) -> StepReport {
    match result {
        Ok(out) => StepReport::Succeeded {
            skipped: out.skipped.clone(),
        },
        Err(ArrayError::NoItems) => StepReport::Failed {
            reason: "no items".to_string(),
            skipped: Vec::new(),
        },
        Err(ArrayError::AllFailed { skipped }) => StepReport::Failed {
            reason: format!("all {} items failed", skipped.len()),
            skipped: skipped.clone(),
        },
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum StepOutcome {
    Done,
    DoneWith(String),
    Failed(String),
}

pub fn singular_markers(poses: &[PoseItem], min_singular_angle_deg: f64) -> String {
    poses
        .iter()
        .filter_map(|item| {
            let angle_deg = item.pose.near_singular_angle_deg?;
            Some(format!(
                "NearSingular prompt_name={} instance_id={} angle_deg={angle_deg} min_singular_angle_deg={min_singular_angle_deg}",
                item.prompt_name, item.instance_id
            ))
        })
        .collect::<Vec<_>>()
        .join(", ")
}

pub fn step_outcome(report: &StepReport, markers: String) -> StepOutcome {
    match report {
        StepReport::Succeeded { skipped } => match (skipped.is_empty(), markers.is_empty()) {
            (true, true) => StepOutcome::Done,
            (true, false) => StepOutcome::DoneWith(markers),
            (false, true) => StepOutcome::DoneWith(format!("skipped: {}", describe(skipped))),
            (false, false) => {
                StepOutcome::DoneWith(format!("skipped: {}; {markers}", describe(skipped)))
            }
        },
        StepReport::Failed { reason, skipped } if skipped.is_empty() => {
            StepOutcome::Failed(reason.clone())
        }
        StepReport::Failed { reason, skipped } => {
            StepOutcome::Failed(format!("{reason}: {}", describe(skipped)))
        }
    }
}

pub fn describe(items: &[SkippedItem]) -> String {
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
