#!/usr/bin/env bash
# 第 5 章の末尾: AlmaLinux の FreeIPA サーバのコンテナとデータを消す。   使い方: ./ch05_e_alma_down.sh
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
source "$(dirname "$0")/lib/freeipa.sh"

freeipa_down
echo "OK: ch05 down — FreeIPA server stopped"
