#!/usr/bin/env bash
# 第 6 章の冒頭: lab-net（dns・web・ca・waf）を起動し、TLS 証明書を発行する。   使い方: ./ch06_a_debian_setup.sh [--clean]
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
source "$(dirname "$0")/lib/check_env.sh"
source "$(dirname "$0")/lib/lab_net.sh"

parse_clean_option "$@"
env_check_auto debian --require-peer

cd "${LAB_NET_DIR}"
# 実習6-3 で AlmaLinux から Debian の Web（:18080）へ届く必要があるため、web を全インターフェースで公開する。
# 実習中に手で実行する docker compose（例: 6-4 の up -d waf）も同じ設定になるよう、compose の .env に書く
# （書かないと、手で実行したときに web が 127.0.0.1 公開で作り直され、Alma から届かなくなる）。
echo "LAB_WEB_BIND=0.0.0.0" > .env
if ((CLEAN)); then lab_net_clean ch06; fi

docker_verify_profile ch06
docker compose --profile ch06 up -d dns ca
wait_with_heartbeat "step-ca" 90 docker compose exec -T ca step ca health
lab_net_issue_certs
# --wait: ヘルスチェックのあるコンテナが healthy になるまで待つ（進捗は compose が表示する）
docker compose --profile ch06 up -d --wait --wait-timeout 240
echo "OK: ch06 setup — lab-net ready (web :18080, waf/CRS :18082)"
