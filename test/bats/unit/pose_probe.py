#!/usr/bin/env python3
"""Drive the object_pose node over its topics (object_pose#1 specs).

Usage: pose_probe.py <in topic> <out topic> <case> <count> <listen s>
                     --sched <scheduler node> --step <step>
                     [--id-prefix <p>] [--status-out <file>]
                     [--command-step <step>] [--no-command]

The node runs under the scheduler integration (pipeline_scheduler v0.1.1,
contract 1.2 / 1.3 / 5): it computes only when a StepCommand ONCE for its
step (parameter scheduler.step) arrives on <scheduler node>/step_command,
with the ObjectGeometryArray of the same request_id, and reports on
<scheduler node>/step_status.

Waits (up to 30 s) until the node's data subscription and step_command
subscription match, then sends request <count> times at 10 Hz: a
StepCommand ONCE (step <step>, or --command-step; none with --no-command,
timeout_ms 5000), then the ObjectGeometryArray of <case> with the same
request_id (<id prefix>-<n>, n from 1; default prefix "req"). count 0: one
request <id prefix>-1, its ObjectGeometryArray repeated every 0.5 s until
the first output arrives. Listens on <out topic> for <listen s> seconds after
the last publish (count 0: until the first output and a DONE / FAILED for
the request, or the timeout) and prints each received ObjectPoseArray as
one JSON line. Every StepStatus received on <scheduler node>/step_status
goes to --status-out as one JSON line (request_id, step, state, detail,
duration_ms). Exit 0 after listening; 2 if a subscription never matched.

Cases (camera frame, metres; header <request_id> / 12 s 34 ns / camera):
  mixed    cup#7: centroid (0.1, 0.2, 1.0), 10x2 points, plane (0, 0, -1, 1)
           box#8: centroid (0, 0, 1), 10x1 points, plane NaN (not computed)
  good     cup#7 only
  tilted   tilt#1: centroid (0, 0, 1), 10x1 points, plane (0.6, 0, -0.8, 1)
  all_bad  box#8 and bag#9, both with a NaN plane
  empty    no geometries
"""

import argparse
import json
import math
import sys
import time

import rclpy
from rclpy.qos import QoSProfile, ReliabilityPolicy, DurabilityPolicy, HistoryPolicy
from pipeline_scheduler_msgs.msg import StepCommand, StepStatus
from vision_interfaces.msg import ObjectGeometry, ObjectGeometryArray, ObjectPoseArray

NAN = math.nan


def geometry(prompt, iid, centroid, wh, coef):
    g = ObjectGeometry()
    g.prompt_name = prompt
    g.instance_id = iid
    g.centroid.x, g.centroid.y, g.centroid.z = centroid
    g.points.width, g.points.height = wh
    g.plane.coef = [float(c) for c in coef]
    g.plane_inlier_ratio = NAN if math.isnan(coef[0]) else 1.0
    g.plane_rmse = NAN if math.isnan(coef[0]) else 0.0
    return g


CUP = ("cup", 7, (0.1, 0.2, 1.0), (10, 2), (0.0, 0.0, -1.0, 1.0))
BOX = ("box", 8, (0.0, 0.0, 1.0), (10, 1), (NAN, NAN, NAN, NAN))
BAG = ("bag", 9, (0.0, 0.0, 2.0), (10, 1), (NAN, NAN, NAN, NAN))
TILT = ("tilt", 1, (0.0, 0.0, 1.0), (10, 1), (0.6, 0.0, -0.8, 1.0))

CASES = {
    "mixed": [CUP, BOX],
    "good": [CUP],
    "tilted": [TILT],
    "all_bad": [BOX, BAG],
    "empty": [],
}


def request(case, request_id):
    m = ObjectGeometryArray()
    m.header.request_id = request_id
    m.header.stamp.sec = 12
    m.header.stamp.nanosec = 34
    m.header.frame_id = "camera"
    m.geometries = [geometry(*g) for g in CASES[case]]
    return m


def as_dict(m):
    return {
        "header": {
            "request_id": m.header.request_id,
            "sec": m.header.stamp.sec,
            "nanosec": m.header.stamp.nanosec,
            "frame_id": m.header.frame_id,
        },
        "poses": [
            {
                "prompt_name": p.prompt_name,
                "instance_id": p.instance_id,
                "position": [p.pose.position.x, p.pose.position.y, p.pose.position.z],
                "orientation": [
                    p.pose.orientation.x,
                    p.pose.orientation.y,
                    p.pose.orientation.z,
                    p.pose.orientation.w,
                ],
                "normal": [p.normal.x, p.normal.y, p.normal.z],
            }
            for p in m.poses
        ],
    }


def status_dict(s):
    return {
        "request_id": s.request_id,
        "step": s.step,
        "state": s.state,
        "detail": s.detail,
        "duration_ms": s.duration_ms,
    }


def qos(depth):
    return QoSProfile(
        reliability=ReliabilityPolicy.RELIABLE,
        durability=DurabilityPolicy.VOLATILE,
        history=HistoryPolicy.KEEP_LAST,
        depth=depth,
    )


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("in_topic")
    ap.add_argument("out_topic")
    ap.add_argument("case", choices=sorted(CASES))
    ap.add_argument("count", type=int)
    ap.add_argument("listen", type=float)
    ap.add_argument("--sched", required=True)
    ap.add_argument("--step", required=True)
    ap.add_argument("--id-prefix", default="req")
    ap.add_argument("--status-out")
    ap.add_argument("--command-step")
    ap.add_argument("--no-command", action="store_true")
    a = ap.parse_args()
    if not a.sched.startswith("/") or a.sched.endswith("/"):
        print("pose_probe: --sched must be an absolute node name, got %r" % a.sched, file=sys.stderr)
        return 2
    command_topic = a.sched + "/step_command"
    status_topic = a.sched + "/step_status"

    rclpy.init()
    node = rclpy.create_node("pose_probe")
    got = []
    statuses = []
    node.create_subscription(ObjectPoseArray, a.out_topic, got.append, qos(10))
    # contract 1.5: step_command keep last 10, step_status keep last 100.
    node.create_subscription(StepStatus, status_topic, statuses.append, qos(100))
    pub = node.create_publisher(ObjectGeometryArray, a.in_topic, qos(10))
    cmd = node.create_publisher(StepCommand, command_topic, qos(10))

    def matched():
        return (
            pub.get_subscription_count() > 0
            and node.count_publishers(a.out_topic) > 0
            and (a.no_command or cmd.get_subscription_count() > 0)
            and (a.no_command or node.count_publishers(status_topic) > 0)
        )

    deadline = time.monotonic() + 30
    while not matched():
        if time.monotonic() > deadline:
            print(
                "pose_probe: node not matched: %s subs=%d, %s pubs=%d, %s subs=%d, %s pubs=%d"
                % (
                    a.in_topic, pub.get_subscription_count(),
                    a.out_topic, node.count_publishers(a.out_topic),
                    command_topic, cmd.get_subscription_count(),
                    status_topic, node.count_publishers(status_topic),
                ),
                file=sys.stderr,
            )
            return 2
        rclpy.spin_once(node, timeout_sec=0.1)
    time.sleep(0.5)  # let the output / status subscriptions match too

    def command(request_id):
        if a.no_command:
            return
        c = StepCommand()
        c.request_id = request_id
        c.step = a.command_step if a.command_step is not None else a.step
        c.mode = StepCommand.ONCE
        c.timeout_ms = 5000
        cmd.publish(c)

    def ended(request_id):
        return any(
            s.request_id == request_id and s.state in (StepStatus.DONE, StepStatus.FAILED)
            for s in statuses
        )

    if a.count == 0:
        rid = "%s-1" % a.id_prefix
        msg = request(a.case, rid)
        command(rid)
        end = time.monotonic() + a.listen
        next_pub = 0.0
        while not got and time.monotonic() < end:
            if time.monotonic() >= next_pub:
                pub.publish(msg)
                next_pub = time.monotonic() + 0.5
            rclpy.spin_once(node, timeout_sec=0.05)
        end = min(end, time.monotonic() + 3)
        while not (a.no_command or ended(rid)) and time.monotonic() < end:
            rclpy.spin_once(node, timeout_sec=0.05)
    else:
        for n in range(1, a.count + 1):
            rid = "%s-%d" % (a.id_prefix, n)
            command(rid)
            pub.publish(request(a.case, rid))
            end = time.monotonic() + 0.1
            while time.monotonic() < end:
                rclpy.spin_once(node, timeout_sec=0.02)
        end = time.monotonic() + a.listen
        while time.monotonic() < end:
            rclpy.spin_once(node, timeout_sec=0.05)

    for m in got:
        print(json.dumps(as_dict(m)))
    if a.status_out:
        with open(a.status_out, "a", encoding="utf-8") as f:
            for s in statuses:
                f.write(json.dumps(status_dict(s)) + "\n")
    node.destroy_node()
    rclpy.shutdown()
    return 0


if __name__ == "__main__":
    sys.exit(main())
