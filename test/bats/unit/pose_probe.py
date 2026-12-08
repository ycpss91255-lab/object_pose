#!/usr/bin/env python3
"""Drive the object_pose node over its topics (object_pose#1 specs).

Usage: pose_probe.py <in topic> <out topic> <case> <count> <listen s>

Waits (up to 30 s) until the node's subscription matches, then publishes
the ObjectGeometryArray of <case> <count> times at 10 Hz (count 0: repeat
every 0.5 s until the first output arrives). Listens on <out topic> for
<listen s> seconds after the last publish (count 0: until the first output
or the timeout) and prints each received ObjectPoseArray as one JSON line.
Exit 0 after listening; 2 if the subscription never matched.

Cases (camera frame, metres; request header req-1 / 12 s 34 ns / camera):
  mixed    cup#7: centroid (0.1, 0.2, 1.0), 10x2 points, plane (0, 0, -1, 1)
           box#8: centroid (0, 0, 1), 10x1 points, plane NaN (not computed)
  good     cup#7 only
  tilted   tilt#1: centroid (0, 0, 1), 10x1 points, plane (0.6, 0, -0.8, 1)
  all_bad  box#8 and bag#9, both with a NaN plane
  empty    no geometries
"""

import json
import math
import sys
import time

import rclpy
from rclpy.qos import QoSProfile, ReliabilityPolicy, DurabilityPolicy, HistoryPolicy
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


def request(case):
    m = ObjectGeometryArray()
    m.header.request_id = "req-1"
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


def main():
    in_topic, out_topic, case, count, listen = sys.argv[1:6]
    count, listen = int(count), float(listen)
    rclpy.init()
    node = rclpy.create_node("pose_probe")
    # Between processing stages (repo param file): reliable, volatile.
    qos = QoSProfile(
        reliability=ReliabilityPolicy.RELIABLE,
        durability=DurabilityPolicy.VOLATILE,
        history=HistoryPolicy.KEEP_LAST,
        depth=10,
    )
    got = []
    node.create_subscription(ObjectPoseArray, out_topic, got.append, qos)
    pub = node.create_publisher(ObjectGeometryArray, in_topic, qos)

    deadline = time.monotonic() + 30
    while pub.get_subscription_count() == 0 or node.count_publishers(out_topic) == 0:
        if time.monotonic() > deadline:
            print("pose_probe: node not matched on %s / %s" % (in_topic, out_topic), file=sys.stderr)
            return 2
        rclpy.spin_once(node, timeout_sec=0.1)
    time.sleep(0.5)  # let the output subscription match too

    msg = request(case)
    if count == 0:
        end = time.monotonic() + listen
        next_pub = 0.0
        while not got and time.monotonic() < end:
            if time.monotonic() >= next_pub:
                pub.publish(msg)
                next_pub = time.monotonic() + 0.5
            rclpy.spin_once(node, timeout_sec=0.05)
    else:
        for _ in range(count):
            pub.publish(msg)
            end = time.monotonic() + 0.1
            while time.monotonic() < end:
                rclpy.spin_once(node, timeout_sec=0.02)
        end = time.monotonic() + listen
        while time.monotonic() < end:
            rclpy.spin_once(node, timeout_sec=0.05)

    for m in got:
        print(json.dumps(as_dict(m)))
    node.destroy_node()
    rclpy.shutdown()
    return 0


if __name__ == "__main__":
    sys.exit(main())
