#!/usr/bin/env bash
# SETUP（Debian マシン）の最後に実行する。環境が想定どおりかを確認する（読み取り専用。何も変更しない）。
#   使い方: ./ch00_a_debian_verify.sh [--no-net]    --no-net: インターネット・相手ゲストへの疎通確認を省く
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
source "$(dirname "$0")/lib/check_env.sh"

check_env debian "$@"
