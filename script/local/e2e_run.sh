#!/usr/bin/env bash
set -eo pipefail
cat >/tmp/expected.yaml
mkdir -p /tmp/ws/src
cp -a Cargo.toml Cargo.lock core ros config schema launch /tmp/ws/src/
cd /tmp/ws
colcon build --base-paths src --packages-up-to node_ros >&2
source install/setup.bash
cd /src/ros_node-rs

timeout --signal=INT --kill-after=5 60 ros2 launch node_ros object_pose.launch.xml >&2 &
launch=$!
stop_launch() {
  kill -INT "${launch}" 2>/dev/null || true
  wait "${launch}" || true
}
trap stop_launch EXIT
timeout --kill-after=5 50 python3 script/local/e2e.py
