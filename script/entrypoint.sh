#!/usr/bin/env bash

set +u
# shellcheck disable=SC1090,SC1091
source "/opt/ros/${ROS_DISTRO}/setup.bash" --
if [[ -f /opt/interfaces/install/setup.bash ]]; then
  # shellcheck disable=SC1091
  source /opt/interfaces/install/setup.bash --
fi
if [[ -f /opt/app/install/setup.bash ]]; then
  # shellcheck disable=SC1091
  source /opt/app/install/setup.bash --
fi
set -u
