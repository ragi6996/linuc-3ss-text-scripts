#!/usr/bin/env bash
# 第 6 章の末尾: lab-net（dns・web・ca・waf）を止めて消す。   使い方: ./ch06_b_debian_down.sh
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
source "$(dirname "$0")/lib/lab_net.sh"

lab_net_down ch06
echo "OK: ch06 down — lab-net stopped"
