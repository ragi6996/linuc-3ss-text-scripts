#!/usr/bin/env bash
# 第 4 章の末尾: lab-net（dns・web・ca）を止めて消す。   使い方: ./ch04_b_debian_down.sh
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
source "$(dirname "$0")/lib/lab_net.sh"

lab_net_down ch04
echo "OK: ch04 down — lab-net stopped"
