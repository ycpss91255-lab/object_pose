import sys
import time

import rclpy
import yaml
from pipeline_scheduler_msgs.msg import StepCommand, StepStatus
from rosidl_runtime_py.set_message import set_message_fields
from vision_interfaces.msg import ObjectGeometryArray, ObjectPoseArray


def load(path):
    with open(path, encoding="utf-8") as stream:
        return yaml.safe_load(stream)


def exchange(node, request):
    scheduler = load("config/object_pose.param.yaml")["/**"]["ros__parameters"]["scheduler"]
    base = scheduler["node"]
    poses, statuses = [], []
    geometry = node.create_publisher(ObjectGeometryArray, "/object_pose/input/geometry", 10)
    command = node.create_publisher(StepCommand, base + "/step_command", 10)
    output = node.create_subscription(ObjectPoseArray, "/object_pose/output/pose", poses.append, 10)
    status = node.create_subscription(StepStatus, base + "/step_status", statuses.append, 100)

    deadline = time.monotonic() + 30
    while not (geometry.get_subscription_count() and command.get_subscription_count()
               and node.count_publishers(output.topic_name) and node.count_publishers(status.topic_name)):
        if time.monotonic() >= deadline:
            raise TimeoutError("ROS endpoints")
        rclpy.spin_once(node, timeout_sec=0.1)

    time.sleep(0.5)
    rid = request.header.request_id
    command.publish(StepCommand(request_id=rid, step=scheduler["step"],
                                mode=StepCommand.ONCE, timeout_ms=5000))
    geometry.publish(request)
    deadline = time.monotonic() + 10
    while time.monotonic() < deadline:
        rclpy.spin_once(node, timeout_sec=0.1)
        for result in statuses:
            if result.request_id != rid or result.step != scheduler["step"]:
                continue
            if result.state == StepStatus.FAILED:
                return [], result
            if result.state == StepStatus.DONE:
                for msg in poses:
                    if msg.header.request_id == rid:
                        return msg.poses, result
    raise TimeoutError(f"ObjectPoseArray or StepStatus for {rid}")


def compare(poses, status, expected):
    checks = []

    def check(field, actual, wanted, tolerance=None):
        if tolerance is None:
            ok = actual == wanted
        else:
            ok = len(actual) == len(wanted) and all(
                abs(a - b) <= tolerance for a, b in zip(actual, wanted)
            )
        print(f"{field} actual={actual} expected={wanted} "
              f"tolerance={tolerance if tolerance is not None else 'exact'} {'OK' if ok else 'NG'}")
        checks.append(ok)

    objects = expected["objects"]
    check("objects.count", len(poses), len(objects))
    for index, (pose, obj) in enumerate(zip(poses, objects)):
        prefix = f"objects[{index}]."
        check(prefix + "prompt_name", pose.prompt_name, obj["prompt_name"])
        check(prefix + "instance_id", pose.instance_id, obj["instance_id"])
        for field, vector in (("position", pose.pose.position), ("normal", pose.normal),
                              ("orientation_xyzw", pose.pose.orientation)):
            axes = "xyzw" if field == "orientation_xyzw" else "xyz"
            check(prefix + field, [getattr(vector, axis) for axis in axes],
                  obj[field], expected["tolerance"])
    state = "DONE" if status.state == StepStatus.DONE else "FAILED"
    check("StepStatus.status", state, expected["StepStatus"]["status"])
    check("StepStatus.detail", status.detail, expected["StepStatus"]["detail"])
    return all(checks)


def main():
    request = ObjectGeometryArray()
    set_message_fields(request, load("example/input.yaml"))
    expected = load("/tmp/expected.yaml")
    rclpy.init()
    node = rclpy.create_node("object_pose_e2e")
    try:
        poses, status = exchange(node, request)
        return 0 if compare(poses, status, expected) else 1
    finally:
        node.destroy_node()
        rclpy.shutdown()


if __name__ == "__main__":
    sys.exit(main())
