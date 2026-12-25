#!/usr/bin/env bash
# FreeIPA container lab (chapter 5.2, AlmaLinux, podman only).
#   freeipa_start_container [--clean]   FreeIPA サーバのコンテナを起動する（5-4）
#   freeipa_down                        コンテナとデータを消す（第 5 章の末尾）。イメージは消さない
# root 前提。OS・メモリ・ディスク・CPU・swap・/etc/hosts は、呼び出し元の入口が
# 先に env_check_auto で確認する。ここで調べるのは FreeIPA 固有のことだけ。
# 失敗は FAIL を出して exit 1 する（途中から続行する分岐は持たない。やり直しは --clean だけ）。
set -euo pipefail

freeipa_data_dir() { echo "/var/lib/linuc3ss-freeipa"; }
freeipa_container_name() { echo "linuc3ss-freeipa"; }

freeipa_cmd() { podman "$@"; }

freeipa_fail() {
  echo "FAIL: $*" >&2
  exit 1
}

# Debian 側の自動検証からも呼ばれる（FAIL の出し方は呼び出し側に任せるので exit しない）
freeipa_ensure_hosts() {
  grep -q 'ipa\.lab\.3ss\.local' /etc/hosts 2>/dev/null && return 0
  echo "FAIL: /etc/hosts has no ipa.lab.3ss.local. Add the host-only address guests use, for example: 192.168.56.11 ipa.lab.3ss.local" >&2
  return 1
}

# podman 6 には netavark 2 が必要（組み合わせが合わないとコンテナのネットワークが作れない）
freeipa_check_stack() {
  local pver nver
  pver="$(podman version -f '{{.Client.Version}}' 2>/dev/null || true)"
  nver=""
  if [[ -x /usr/libexec/podman/netavark ]]; then
    nver="$(/usr/libexec/podman/netavark --version 2>/dev/null | awk '{print $NF}')"
  fi
  echo "podman ${pver:-missing} / netavark ${nver:-missing}"
  [[ -n "${pver}" && -n "${nver}" ]] || freeipa_fail "podman and netavark are both required"
  if { [[ "${pver%%.*}" -ge 6 && "${nver%%.*}" -lt 2 ]]; } || { [[ "${pver%%.*}" -lt 6 && "${nver%%.*}" -ge 2 ]]; }; then
    freeipa_fail "podman ${pver} and netavark ${nver} do not match (podman 6 needs netavark 2). Run: dnf -y install netavark aardvark-dns"
  fi
}

# FreeIPA が使う標準ポートを、ほかのサービスが握っていないこと
freeipa_check_ports() {
  echo "==> listeners"
  ss -lntup | awk 'NR==1 || $5 ~ /:(80|88|389|443|464|636)$/' || true
  if ss -lntu | awk 'NR>1 {print $5}' | grep -Eq ':(80|88|389|443|464|636)$'; then
    freeipa_fail "a FreeIPA port is already in use (80, 88, 389, 443, 464, or 636). If httpd is running (chapter 1), stop it: systemctl stop httpd"
  fi
}

freeipa_dump() {
  local name
  name="$(freeipa_container_name)"
  freeipa_cmd ps -a --filter "name=^${name}$" >&2 || true
  freeipa_cmd inspect -f 'Status={{.State.Status}} Exit={{.State.ExitCode}} OOM={{.State.OOMKilled}} Error={{.State.Error}}' "${name}" >&2 || true
  echo "==> last logs" >&2
  freeipa_cmd logs --tail 20 "${name}" >&2 || true
  tail -20 "$(freeipa_data_dir)/var/log/ipa-server-configure-first.log" >&2 || true
  free -m >&2 || true
}

# 待つのをやめただけで、コンテナは止めていない。遅いだけなら構築は続くので、--clean の前に確認してもらう
freeipa_fail_still_running() {
  local name
  name="$(freeipa_container_name)"
  freeipa_fail "$*
  コンテナは動いたままなので、構築がまだ続いている場合があります。--clean の前に、数分おいて次のコマンドで確認してください。
    podman logs --tail 5 ${name}
  「FreeIPA server configured.」が出ていれば構築は完了しています。再実行せずに、そのまま実習を続けてください。
  ログが進まないままなら、--clean を付けて再実行してください（コンテナ・データ・イメージを消して、最初からやり直します）。"
}

freeipa_wait_ready() {
  local timeout_sec="${1:-1200}"
  local name elapsed status line prev unchanged
  name="$(freeipa_container_name)"
  elapsed=0
  prev=""
  unchanged=0
  echo "==> waiting for FreeIPA container (${timeout_sec}s max)"
  while [[ "${elapsed}" -lt "${timeout_sec}" ]]; do
    status="$(freeipa_cmd inspect -f '{{.State.Status}}' "${name}" 2>/dev/null || echo missing)"
    case "${status}" in
      created|exited|stopped|dead|missing)
        freeipa_dump
        freeipa_fail "container status is ${status} after ${elapsed}s. Run again with --clean."
        ;;
    esac
    if [[ "${status}" == running ]]; then
      # kinit can succeed while ipa.service is still restarting at the end of the
      # install, so also require the final log line and a container that stays up.
      if freeipa_cmd logs "${name}" 2>&1 | grep -qE 'FreeIPA server (configured|started)\.' \
        && freeipa_cmd exec "${name}" bash -c \
          'echo lab-freeipa-password | kinit admin >/dev/null 2>&1 && ipa config-show >/dev/null' 2>/dev/null; then
        # 成功判定の直後に ipa サービスが再起動して、コンテナが落ちる回があった。落ちないことを確かめる。
        sleep 5
        if [[ "$(freeipa_cmd inspect -f '{{.State.Status}}' "${name}" 2>/dev/null)" == running ]]; then
          echo "    OK: FreeIPA ready (${elapsed}s)"
          return 0
        fi
      fi
    fi
    line="$(freeipa_cmd logs --tail 1 "${name}" 2>/dev/null | tail -1 | tr '\t' ' ')"
    echo "    ${elapsed}s status=${status} log=${line:-<none>}"
    if [[ "${line}" == "${prev}" ]]; then
      unchanged=$((unchanged + 10))
    else
      unchanged=0
      prev="${line}"
    fi
    # 正常系の実測は、KVM（2 vCPU・RAM 4GB）で 180〜210 秒（最長の無更新 124〜129 秒）、
    # 遅い環境（8 vCPU・RAM 8GB の VM）で約 9 分（最長の無更新は認証局の [1/33] の 311 秒）。
    # 上限は、遅いほうの約 2 倍にする（全体 1200 秒、ログ無更新 600 秒）。10 秒おきに確認する。
    if [[ "${unchanged}" -ge 600 ]]; then
      freeipa_dump
      freeipa_fail_still_running "no new container log for ${unchanged}s (status=${status})."
    fi
    sleep 10
    elapsed=$((elapsed + 10))
  done
  freeipa_dump
  freeipa_fail_still_running "FreeIPA not ready within ${timeout_sec}s (status=${status:-unknown})."
}

# freeipa_start_container [--clean]
#   --clean: 既存のコンテナ・データ・イメージを消して、最初からやり直す（イメージも消すのは、壊れた層を取り直すため）。
#   付けずに、コンテナまたはデータが既にあれば、エラー終了する（途中からの再開・再利用はしない）。
freeipa_start_container() {
  local clean=0 data name image save_err
  case "${1:-}" in
    "") ;;
    --clean) clean=1 ;;
    *) echo "Usage: $0 [--clean]" >&2; exit 2 ;;
  esac
  data="$(freeipa_data_dir)"
  name="$(freeipa_container_name)"
  image=docker.io/freeipa/freeipa-server:almalinux-10-4.13.4

  freeipa_check_stack
  if ((clean)); then
    echo "==> clean: removing ${name}, ${data} and the image"
    if freeipa_cmd ps -a --format '{{.Names}}' | grep -qx "${name}"; then
      freeipa_cmd rm -f "${name}" >/dev/null || freeipa_fail "コンテナ ${name} を削除できません。"
    fi
    rm -rf -- "${data}"
    if freeipa_cmd image exists "${image}"; then
      freeipa_cmd rmi -f "${image}" >/dev/null || freeipa_fail "イメージ ${image} を削除できません。"
    fi
  elif freeipa_cmd ps -a --format '{{.Names}}' | grep -qx "${name}" || [[ -n "$(ls -A "${data}" 2>/dev/null)" ]]; then
    freeipa_fail "FreeIPA container or ${data} already exists. To start over, run again with --clean."
  fi
  freeipa_check_ports

  mkdir -p "${data}"
  echo "==> pulling ${image}"
  freeipa_cmd pull "${image}" || freeipa_fail "podman pull ${image} failed. Check the network, then run again."
  # 保存されている層を読み直し、取得時のチェックサムと照合する（壊れていると podman save が失敗する）。
  # pull は「最新」と判断すると再取得しないので、壊れた層が残っていても気づけない。
  if ! save_err="$(freeipa_cmd save "${image}" 2>&1 >/dev/null)"; then
    printf '%s\n' "${save_err}" | tail -n 5 >&2
    freeipa_fail "イメージ ${image} が壊れています（上のエラーを参照。ディスク逼迫・中断した pull の後に起こりがちです）。--clean を付けて、イメージを取り直してください。"
  fi
  echo "    image OK"

  # --hosts-file=none: do not copy the host /etc/hosts line
  # "<this-host-ip> ipa.lab.3ss.local" into the container.
  echo "==> podman run"
  freeipa_cmd run -d --name "${name}" \
    --systemd=always \
    -h ipa.lab.3ss.local \
    --hosts-file=none \
    --read-only \
    --tmpfs /run --tmpfs /tmp \
    --sysctl net.ipv6.conf.lo.disable_ipv6=0 \
    --sysctl net.ipv6.conf.all.disable_ipv6=0 \
    -v "${data}:/data:Z" \
    -p 443:443 -p 80:80 \
    -p 389:389 -p 636:636 \
    -p 88:88 -p 464:464 \
    -p 88:88/udp -p 464:464/udp \
    -e PASSWORD=lab-freeipa-password \
    -e IPA_SERVER_IP=no-update \
    "${image}" \
    ipa-server-install -U \
    --realm=LAB.3SS.LOCAL \
    --domain=lab.3ss.local \
    --ds-password=lab-freeipa-password \
    --admin-password=lab-freeipa-password \
    --hostname=ipa.lab.3ss.local \
    --no-ntp \
    --no-host-dns \
    || { freeipa_dump; freeipa_fail "podman run exited non-zero. Run again with --clean."; }

  freeipa_wait_ready 1200
  echo "OK: FreeIPA container started"
}

# コンテナとデータを消す。イメージは残す（再取得に時間がかかるため。イメージまで消すのは --clean）。
freeipa_down() {
  local data name
  data="$(freeipa_data_dir)"
  name="$(freeipa_container_name)"
  if freeipa_cmd ps -a --format '{{.Names}}' | grep -qx "${name}"; then
    freeipa_cmd rm -f "${name}" >/dev/null || freeipa_fail "コンテナ ${name} を削除できません。"
  fi
  rm -rf -- "${data}"
}
