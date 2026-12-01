#!/usr/bin/env bash
# 第 5 章の末尾: lab-net（dns・web・ca・keycloak・grafana）を止めて消す。   使い方: ./ch05_d_debian_down.sh
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
source "$(dirname "$0")/lib/lab_net.sh"

lab_net_down ch05
echo "OK: ch05 down — lab-net stopped"
