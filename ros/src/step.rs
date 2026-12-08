//! Seam for the scheduler integration: the outcome of one request as a
//! [`StepReport`].
//!
//! TODO(pipeline_scheduler#2): the integration crate turns a StepReport
//! into a StepStatus (skipped items in its detail); until then the node
//! only logs it.

use node_core::{ArrayError, PoseArrayOutput, SkippedItem};

/// Outcome of one request.
#[derive(Debug, Clone, PartialEq)]
pub enum StepReport {
    /// Poses were published; `skipped` lists the items that failed, in order.
    Succeeded { skipped: Vec<SkippedItem> },
    /// Nothing was published.
    Failed { reason: String },
}

/// The report of a `compute_pose_array` result.
pub fn step_report(result: &Result<PoseArrayOutput, ArrayError>) -> StepReport {
    match result {
        Ok(out) => StepReport::Succeeded {
            skipped: out.skipped.clone(),
        },
        Err(ArrayError::NoItems) => StepReport::Failed {
            reason: "no items".to_string(),
        },
        Err(ArrayError::AllFailed { skipped }) => StepReport::Failed {
            reason: format!("all {} items failed", skipped.len()),
        },
    }
}
