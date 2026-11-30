#!/usr/bin/env bash
# 5.2 の冒頭（実習5-6）: AlmaLinux で FreeIPA サーバのコンテナを起動する。   使い方: ./ch05_a_alma_start_freeipa_server.sh [--clean]
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
source "$(dirname "$0")/lib/check_env.sh"
source "$(dirname "$0")/lib/freeipa.sh"

env_check_auto alma --require-peer
freeipa_start_container "$@"
