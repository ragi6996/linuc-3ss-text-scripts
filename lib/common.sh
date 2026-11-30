#!/usr/bin/env bash
# 読者が実行するスクリプト（chNN_*.sh）の共通部品: パス、ログ、ホストの実測。
# 各入口が、最初に source する。

_COMMON_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPTS_DIR="$(cd "${_COMMON_LIB_DIR}/.." && pwd)"   # /opt/linuc-3ss-text-scripts など、置いた場所に依らない
LAB_NET_DIR="${SCRIPTS_DIR}/lab-net"

# ---- ログ -------------------------------------------------------------------------------------

log_phase() { echo "==> $*"; }
log_warn() { echo "WARN: $*" >&2; }

# wait_with_heartbeat LABEL TIMEOUT_SEC CMD [ARGS...]
# CMD が成功するまで 2 秒おきに再試行する。10 秒ごとに経過を 1 行出し、無音で待たせない。
wait_with_heartbeat() {
  local label="$1" timeout="$2"
  shift 2
  local start=$SECONDS elapsed last_report=0
  log_phase "waiting for ${label} (max ${timeout}s)"
  while ! "$@" >/dev/null 2>&1; do
    elapsed=$((SECONDS - start))
    if ((elapsed >= timeout)); then
      echo "FAIL: ${label} did not become ready within ${timeout}s" >&2
      return 1
    fi
    if ((elapsed - last_report >= 10)); then
      echo "    ... still waiting for ${label} (${elapsed}s)"
      last_report=$elapsed
    fi
    sleep 2
  done
  echo "    ${label} ready ($((SECONDS - start))s)"
}

# ---- ホストのリソースの実測（判定のしきい値と失敗時の文言は、使う側が持つ）-----------------------------

host_mem_mb() { awk '/MemTotal/ {printf "%d", $2/1024}' /proc/meminfo; }

# host_free_gb PATH — PATH のあるファイルシステムの空き（GB）
host_free_gb() { df -BG --output=avail "$1" | tail -1 | tr -dc '0-9'; }

# x86-64-v3（FreeIPA の AlmaLinux 10 コンテナに必要）に対応した CPU か
host_cpu_has_v3() {
  local ldso=/lib64/ld-linux-x86-64.so.2
  if [[ -x "$ldso" ]]; then
    "$ldso" --help 2>&1 | grep -q 'x86-64-v3 (supported'
  else
    grep -qw avx2 /proc/cpuinfo
  fi
}

# ---- 入口の引数 ----------------------------------------------------------------------------------

# 起動用の入口が受け付ける引数は --clean だけ（ネットワークの断絶やイメージの破損から、最初からやり直す）。
parse_clean_option() {
  CLEAN=0
  case "${1:-}" in
    "") ;;
    --clean) CLEAN=1 ;;
    *) echo "Usage: $0 [--clean]" >&2; exit 2 ;;
  esac
}
