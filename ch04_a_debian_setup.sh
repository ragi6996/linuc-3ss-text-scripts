#!/usr/bin/env bash
# 第 4 章の冒頭: lab-net（dns・web・ca）を起動し、TLS 証明書を発行する。   使い方: ./ch04_a_debian_setup.sh [--clean]
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
source "$(dirname "$0")/lib/check_env.sh"
source "$(dirname "$0")/lib/lab_net.sh"

parse_clean_option "$@"
env_check_auto debian

cd "${LAB_NET_DIR}"
# 実習中に手で実行する docker compose も、この入口と同じ公開設定になるよう、compose の .env に書く
# （書かないと、手で実行したときの既定の公開設定になる）
echo "LAB_WEB_BIND=127.0.0.1" > .env
if ((CLEAN)); then lab_net_clean ch04; fi

docker_verify_profile ch04
docker compose --profile ch04 up -d dns ca
wait_with_heartbeat "step-ca" 90 docker compose exec -T ca step ca health
lab_net_issue_certs
# --wait: ヘルスチェックのあるコンテナが healthy になるまで待つ（進捗は compose が表示する）
docker compose --profile ch04 up -d --wait --wait-timeout 240
echo "OK: ch04 setup — lab-net ready"
