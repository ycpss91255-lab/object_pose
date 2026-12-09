//! object_pose#1, scheduler integration (pipeline_scheduler v0.1.1,
//! contract 5.1 / 5.2): how a `StepReport` ends a ONCE request
//! (node_ros::step::step_outcome).
//!
//! - `Succeeded` with no skipped item -> `StepOutcome::Done`
//!   (`StepRequest::done()`, StepStatus DONE with an empty detail).
//! - `Succeeded` with skipped items -> `StepOutcome::DoneWith(detail)`
//!   (`StepRequest::done_with(detail)`, StepStatus DONE): the detail lists
//!   every skipped item, in order, with its prompt_name, instance_id and
//!   error.
//! - `Failed` (NoItems, AllFailed) -> `StepOutcome::Failed(reason)`
//!   (`StepRequest::failed(reason)`, StepStatus FAILED): the reason gives
//!   the report's reason and lists every failed item, in order, with its
//!   prompt_name, instance_id and error. Never empty (an empty reason would
//!   turn into the package's generic "failed").

use node_core::{
    compute_pose_array, Geometry, GeometryItem, NormalFacing, OrientationMethod, Plane, PoseConfig,
    PoseError, Vec3,
};
use node_ros::step::{step_outcome, step_report, StepOutcome};

fn cfg() -> PoseConfig {
    PoseConfig {
        method: OrientationMethod::NormalReferenceX,
        normal_facing: NormalFacing::TowardCamera,
        min_points: 3,
    }
}

fn item(prompt: &str, id: u32, normal: Vec3, points: usize) -> GeometryItem {
    GeometryItem {
        prompt_name: prompt.to_string(),
        instance_id: id,
        geometry: Geometry {
            centroid: Vec3 {
                x: 0.0,
                y: 0.0,
                z: 1.0,
            },
            plane: Plane {
                normal,
                distance: 1.0,
            },
            point_count: points,
        },
    }
}

const DOWN: Vec3 = Vec3 {
    x: 0.0,
    y: 0.0,
    z: -1.0,
};
const NAN3: Vec3 = Vec3 {
    x: f64::NAN,
    y: f64::NAN,
    z: f64::NAN,
};

fn good(prompt: &str, id: u32) -> GeometryItem {
    item(prompt, id, DOWN, 10)
}

fn bad(prompt: &str, id: u32) -> GeometryItem {
    item(prompt, id, NAN3, 10)
}

fn few(prompt: &str, id: u32) -> GeometryItem {
    item(prompt, id, DOWN, 1)
}

fn outcome(items: &[GeometryItem]) -> StepOutcome {
    step_outcome(&step_report(&compute_pose_array(items, &cfg())))
}

/// Position of `needle` in `text`, failing with both when it is missing.
fn at(text: &str, needle: &str) -> usize {
    text.find(needle)
        .unwrap_or_else(|| panic!("{needle:?} not in {text:?}"))
}

/// Asserts `text` names each (prompt_name, instance_id, error), in order:
/// each prompt_name after the previous one, followed by its id and error.
fn lists_in_order(text: &str, items: &[(&str, u32, PoseError)]) {
    let mut last = 0;
    for (prompt, id, err) in items {
        let p = at(&text[last..], prompt) + last;
        let rest = &text[p..];
        at(rest, &id.to_string());
        at(rest, &format!("{err:?}"));
        last = p + prompt.len();
    }
}

#[test]
fn every_item_good_is_done() {
    assert_eq!(outcome(&[good("a", 1), good("b", 2)]), StepOutcome::Done);
}

#[test]
fn a_skipped_item_is_done_with_a_detail() {
    match outcome(&[good("cup", 7), bad("box", 8)]) {
        StepOutcome::DoneWith(detail) => {
            assert!(!detail.is_empty());
            lists_in_order(&detail, &[("box", 8, PoseError::DegenerateNormal)]);
            assert!(
                !detail.contains("cup"),
                "detail names the good item: {detail:?}"
            );
        }
        other => panic!("want DoneWith, got {other:?}"),
    }
}

#[test]
fn done_with_lists_every_skipped_item_in_order_with_its_error() {
    match outcome(&[bad("box", 8), good("cup", 7), few("bag", 9)]) {
        StepOutcome::DoneWith(detail) => lists_in_order(
            &detail,
            &[
                ("box", 8, PoseError::DegenerateNormal),
                ("bag", 9, PoseError::TooFewPoints { count: 1, min: 3 }),
            ],
        ),
        other => panic!("want DoneWith, got {other:?}"),
    }
}

#[test]
fn no_items_is_failed_with_the_reason() {
    match outcome(&[]) {
        StepOutcome::Failed(reason) => at(&reason, "no items"),
        other => panic!("want Failed, got {other:?}"),
    };
}

#[test]
fn all_failed_is_failed_with_the_count() {
    match outcome(&[bad("box", 8), bad("bag", 9), few("cap", 3)]) {
        StepOutcome::Failed(reason) => at(&reason, "all 3 items failed"),
        other => panic!("want Failed, got {other:?}"),
    };
}

#[test]
fn all_failed_reason_lists_every_failed_item_in_order_with_its_error() {
    match outcome(&[bad("box", 8), few("bag", 9)]) {
        StepOutcome::Failed(reason) => lists_in_order(
            &reason,
            &[
                ("box", 8, PoseError::DegenerateNormal),
                ("bag", 9, PoseError::TooFewPoints { count: 1, min: 3 }),
            ],
        ),
        other => panic!("want Failed, got {other:?}"),
    }
}

#[test]
fn a_failed_reason_is_never_empty() {
    for items in [vec![], vec![bad("box", 8)]] {
        match outcome(&items) {
            StepOutcome::Failed(reason) => assert!(!reason.trim().is_empty()),
            other => panic!("want Failed, got {other:?}"),
        }
    }
}
