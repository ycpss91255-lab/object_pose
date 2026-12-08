//! object_pose#1, scheduler seam: a `StepReport` built from the result of
//! `compute_pose_array` (node_ros::step). The scheduler integration
//! (pipeline_scheduler#2) will turn it into a StepStatus later.
//!
//! - `Ok` -> `StepReport::Succeeded { skipped }`: the skipped items, in
//!   order (empty when none failed).
//! - `Err(NoItems)` / `Err(AllFailed)` -> `StepReport::Failed { reason,
//!   skipped }`: a reason text (for AllFailed it gives the number of failed
//!   items) and the failed items, in order, each with prompt_name,
//!   instance_id and error (StepStatus.detail lists them when every item
//!   fails too). NoItems has none.

use node_core::{
    compute_pose_array, ArrayError, Geometry, GeometryItem, NormalFacing, OrientationMethod, Plane,
    PoseConfig, PoseError, SkippedItem, Vec3,
};
use node_ros::step::{step_report, StepReport};

fn cfg() -> PoseConfig {
    PoseConfig {
        method: OrientationMethod::NormalReferenceX,
        normal_facing: NormalFacing::TowardCamera,
        min_points: 3,
    }
}

fn item(prompt: &str, id: u32, normal: Vec3) -> GeometryItem {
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
            point_count: 10,
        },
    }
}

fn good(prompt: &str, id: u32) -> GeometryItem {
    item(
        prompt,
        id,
        Vec3 {
            x: 0.0,
            y: 0.0,
            z: -1.0,
        },
    )
}

fn bad(prompt: &str, id: u32) -> GeometryItem {
    item(
        prompt,
        id,
        Vec3 {
            x: f64::NAN,
            y: f64::NAN,
            z: f64::NAN,
        },
    )
}

#[test]
fn all_good_is_succeeded_with_no_skipped() {
    let r = compute_pose_array(&[good("a", 1), good("b", 2)], &cfg());
    assert_eq!(step_report(&r), StepReport::Succeeded { skipped: vec![] });
}

#[test]
fn some_failed_is_succeeded_listing_the_skipped_items() {
    let r = compute_pose_array(&[bad("a", 1), good("b", 2), bad("c", 3)], &cfg());
    assert_eq!(
        step_report(&r),
        StepReport::Succeeded {
            skipped: vec![
                SkippedItem {
                    index: 0,
                    prompt_name: "a".into(),
                    instance_id: 1,
                    error: PoseError::DegenerateNormal,
                },
                SkippedItem {
                    index: 2,
                    prompt_name: "c".into(),
                    instance_id: 3,
                    error: PoseError::DegenerateNormal,
                },
            ],
        }
    );
}

#[test]
fn no_items_is_failed_with_a_reason() {
    let r = compute_pose_array(&[], &cfg());
    assert_eq!(r.as_ref().err(), Some(&ArrayError::NoItems));
    match step_report(&r) {
        StepReport::Failed { reason, .. } => {
            assert!(reason.contains("no items"), "reason: {reason}")
        }
        other => panic!("want Failed, got {other:?}"),
    }
}

#[test]
fn all_failed_is_failed_with_a_reason_giving_the_count() {
    let r = compute_pose_array(&[bad("a", 1), bad("b", 2), bad("c", 3)], &cfg());
    match step_report(&r) {
        StepReport::Failed { reason, .. } => {
            assert!(reason.contains("all 3 items failed"), "reason: {reason}")
        }
        other => panic!("want Failed, got {other:?}"),
    }
}

#[test]
fn the_two_failure_reasons_differ() {
    let none = step_report(&compute_pose_array(&[], &cfg()));
    let all = step_report(&compute_pose_array(&[bad("a", 1)], &cfg()));
    assert_ne!(none, all);
}

#[test]
fn all_failed_lists_every_failed_item_with_its_error() {
    let mut few = good("c", 3);
    few.geometry.point_count = 1;
    let r = compute_pose_array(&[bad("a", 1), bad("b", 2), few], &cfg());
    match step_report(&r) {
        StepReport::Failed { skipped, .. } => assert_eq!(
            skipped,
            vec![
                SkippedItem {
                    index: 0,
                    prompt_name: "a".into(),
                    instance_id: 1,
                    error: PoseError::DegenerateNormal,
                },
                SkippedItem {
                    index: 1,
                    prompt_name: "b".into(),
                    instance_id: 2,
                    error: PoseError::DegenerateNormal,
                },
                SkippedItem {
                    index: 2,
                    prompt_name: "c".into(),
                    instance_id: 3,
                    error: PoseError::TooFewPoints { count: 1, min: 3 },
                },
            ]
        ),
        other => panic!("want Failed, got {other:?}"),
    }
}

#[test]
fn no_items_is_failed_with_no_skipped_items() {
    match step_report(&compute_pose_array(&[], &cfg())) {
        StepReport::Failed { skipped, .. } => assert!(skipped.is_empty(), "{skipped:?}"),
        other => panic!("want Failed, got {other:?}"),
    }
}
