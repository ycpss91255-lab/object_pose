//! The outcome of one request as a [`StepReport`], and how it ends the
//! request's StepCommand ONCE ([`StepOutcome`], pipeline_scheduler v0.1.1
//! contract 5.1 / 5.2).

use node_core::{ArrayError, PoseArrayOutput, SkippedItem};

/// Outcome of one request.
#[derive(Debug, Clone, PartialEq)]
pub enum StepReport {
    /// Poses were published; `skipped` lists the items that failed, in order.
    Succeeded { skipped: Vec<SkippedItem> },
    /// Nothing was published; `skipped` lists the failed items, in order
    /// (none when the request had no items).
    Failed {
        reason: String,
        skipped: Vec<SkippedItem>,
    },
}

/// The report of a `compute_pose_array` result.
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

/// How a ONCE request ends (`StepRequest::done` / `done_with` / `failed`).
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum StepOutcome {
    /// DONE, empty detail: every item gave a pose.
    Done,
    /// DONE whose detail lists the skipped items.
    DoneWith(String),
    /// FAILED: the reason and every failed item.
    Failed(String),
}

/// The outcome of a report.
pub fn step_outcome(report: &StepReport) -> StepOutcome {
    match report {
        StepReport::Succeeded { skipped } if skipped.is_empty() => StepOutcome::Done,
        StepReport::Succeeded { skipped } => {
            StepOutcome::DoneWith(format!("skipped: {}", describe(skipped)))
        }
        StepReport::Failed { reason, skipped } if skipped.is_empty() => {
            StepOutcome::Failed(reason.clone())
        }
        StepReport::Failed { reason, skipped } => {
            StepOutcome::Failed(format!("{reason}: {}", describe(skipped)))
        }
    }
}

/// The items of a report, one per entry: prompt_name, instance_id, error.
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
