#!/usr/bin/env bash
# lab-net（Debian 上の Docker Compose）の、章に依らない共通の部品。第 4〜6 章の入口が使う。
#   docker_verify_profile PROFILE     profile のイメージが壊れていないことを確かめる（無ければ pull する）
#   lab_net_issue_certs               内部 CA（step-ca）から nginx 用の TLS 証明書を発行し、HTTPS が通るまで待つ
#   lab_net_clean PROFILE             --clean: 全 profile を止めて消し、PROFILE のイメージも消す
#   lab_net_down PROFILE...           指定した profile のコンテナ・ネットワーク・ボリュームを止めて消す（イメージは残す）
# どの順で起動するかは、各章の入口に書く（章ごとに、起動する profile と公開設定が違うため）。
# 前提: common.sh を source 済み、root。呼び出し元が先に env_check_auto で環境を確かめておく。
# ホスト側の変更（信頼ストアへの登録など）は戻さない。それらは、本文の後片付けの手順で戻す。

: "${LAB_NET_DIR:?common.sh を先に source してください}"

DOCKER_MIN_FREE_MB="${DOCKER_MIN_FREE_MB:-3000}"

# ---- Docker イメージの確認 -----------------------------------------------------------------------
# 取り込んだイメージが壊れていないことを、compose up の前に確かめる。
# 中断した pull やディスク逼迫でレイヤが壊れると、manifest の digest は正常に見えるのに
# exec format error などで起動に失敗する。ここで早く・分かる形で止める。
#   1. 保存されている層の中身が、取得時に記録されたチェックサムと一致すること
#      （docker save が全ファイルを読み直して照合する。期待値をスクリプトに持たない）
#   2. 汎用の起動確認（/bin/sh が動く）

docker_hint_corrupt() {
  local img="$1"
  cat >&2 <<MSG
FAIL: イメージ ${img} が壊れているか、実行できません（上のエラーを参照）。
  想定される原因: ローカルのイメージレイヤの破損（ディスク逼迫・中断した pull の後に起こりがち）。
  次に試すこと:  今実行したスクリプトに --clean を付けて再実行（イメージを消して取り直します）。
  --clean でも直らないとき: df -h /var/lib/docker で空き容量を確認してください。
MSG
}

docker_check_daemon() {
  docker info >/dev/null 2>&1 && return 0
  cat >&2 <<'MSG'
FAIL: docker デーモンに接続できません。
  確認すること: systemctl status docker が active か。root 以外なら docker グループに入っているか（入れた直後は再ログインが必要）。
MSG
  return 1
}

docker_check_disk() {
  local root avail_mb
  root="$(docker info --format '{{.DockerRootDir}}')" || { echo "FAIL: docker の保存先（DockerRootDir）を取得できません。" >&2; return 1; }
  avail_mb="$(df -Pm "$root" | awk 'NR==2{print $4}')"
  [[ -n "$avail_mb" ]] || { echo "FAIL: ${root} の空き容量を取得できません。" >&2; return 1; }
  if ((avail_mb < DOCKER_MIN_FREE_MB)); then
    echo "FAIL: ${root} の空きが ${avail_mb}MB です（${DOCKER_MIN_FREE_MB}MB 以上が必要）。pull が途中で失敗します。SETUP のとおり、ディスクを 25GB 以上にしてください。" >&2
    return 1
  fi
}

docker_images_for_profile() {
  docker compose --profile "$1" config --images | sort -u
}

# イメージを（無ければ pull して）確かめる。失敗時は固定の次アクションを出す。
docker_verify_image() {
  local img="$1" out
  if ! docker image inspect "$img" >/dev/null 2>&1; then
    log_phase "pulling ${img}"
    docker pull "$img" || { echo "FAIL: pull に失敗しました: ${img}（ネットワークとディスク空きを確認してください）" >&2; return 1; }
  fi
  # 保存されている層を読み直し、取得時のチェックサムと照合する（壊れていると docker save が失敗する）
  if ! out="$(docker save "$img" 2>&1 >/dev/null)"; then
    printf '%s\n' "$out" | tail -n 5 >&2
    docker_hint_corrupt "$img"
    return 1
  fi
  if ! out="$(docker run --rm --entrypoint /bin/sh "$img" -c 'echo OK' 2>&1)" || [[ "$out" != *OK* ]]; then
    printf '%s\n' "$out" >&2
    docker_hint_corrupt "$img"
    return 1
  fi
}

docker_verify_profile() {
  local profile="$1" img
  log_phase "verifying images for profile ${profile}"
  docker_check_daemon || return 1
  docker_check_disk || return 1
  while IFS= read -r img; do
    [[ -n "$img" ]] || continue
    echo "    checking ${img}"
    docker_verify_image "$img" || return 1
  done < <(docker_images_for_profile "$profile")
  echo "    images OK"
}

# --clean 用: profile のイメージを消す（次の verify で取り直される）
docker_remove_profile_images() {
  local img
  log_phase "removing images for profile $1"
  while IFS= read -r img; do
    [[ -n "$img" ]] || continue
    # 無いイメージを消そうとして失敗するのは構わない。あるのに消せないときは止める。
    if docker image inspect "$img" >/dev/null 2>&1; then
      docker image rm -f "$img" >/dev/null || { echo "FAIL: イメージ ${img} を削除できません（使用中のコンテナが残っていないか確認してください）。" >&2; return 1; }
    fi
  done < <(docker_images_for_profile "$1")
  docker image prune -f >/dev/null || log_warn "docker image prune に失敗しました（不要なレイヤが残ります。続行します）。"
}

# ---- 内部 CA（step-ca）が発行する TLS 証明書 --------------------------------------------------------

# nginx 用の証明書を step-ca から発行し、nginx を起動して HTTPS が検証できるまで待つ（ch04 profile が起動済みであること）。
lab_net_issue_certs() {
  local step_ca_password=lab-ca-password
  local cert_dir="${LAB_NET_DIR}/certs"
  local cn=www.lab.3ss.local

  mkdir -p "${cert_dir}"
  echo "==> Issuing certificate for ${cn}"
  docker compose exec -T ca sh -c "echo '${step_ca_password}' > /tmp/ca-pass && step ca certificate '${cn}' /tmp/cert.pem /tmp/key.pem --provisioner admin --password-file /tmp/ca-pass --san '${cn}' --san lab.3ss.local --force && rm -f /tmp/ca-pass"

  docker compose cp ca:/tmp/cert.pem "${cert_dir}/cert.pem"
  docker compose cp ca:/tmp/key.pem "${cert_dir}/key.pem"
  docker compose cp ca:/home/step/certs/root_ca.crt "${cert_dir}/root_ca.crt"
  docker compose cp ca:/home/step/certs/intermediate_ca.crt "${cert_dir}/intermediate_ca.crt"
  cat "${cert_dir}/cert.pem" "${cert_dir}/intermediate_ca.crt" > "${cert_dir}/fullchain.pem"

  chmod 644 "${cert_dir}/cert.pem" "${cert_dir}/root_ca.crt" "${cert_dir}/intermediate_ca.crt" "${cert_dir}/fullchain.pem"
  # 実習 4-5b（DoT）で、bind ユーザーで動く named がこの秘密鍵を読めるように、bind グループにだけ読み取りを許可する
  chgrp "$(docker compose exec -T dns id -g bind)" "${cert_dir}/key.pem"
  chmod 640 "${cert_dir}/key.pem"

  log_phase "starting nginx (web) with the issued certificate"
  docker compose up -d web
  wait_with_heartbeat "nginx (HTTP)" 60 curl -sf --max-time 5 "http://127.0.0.1:18080/" \
    || { docker compose logs --tail 20 web >&2; echo "FAIL: nginx が応答しません。上のログを確認し、今実行したスクリプトに --clean を付けて、最初からやり直してください。" >&2; return 1; }
  wait_with_heartbeat "nginx (HTTPS, verified by the lab CA)" 60 curl -sf --max-time 5 --cacert "${cert_dir}/root_ca.crt" \
    --resolve "www.lab.3ss.local:18443:127.0.0.1" "https://www.lab.3ss.local:18443/" \
    || { echo "FAIL: 発行した証明書で HTTPS が検証できません。今実行したスクリプトに --clean を付けて、最初からやり直してください。" >&2; return 1; }

  echo "OK: certificates provisioned in ${cert_dir}"
}

# ---- 停止 ---------------------------------------------------------------------------------------------

# 指定した profile のコンテナ・ネットワーク・ボリューム（内部 CA のデータなど）を止めて消す。イメージは消さない。
lab_net_down() {
  local profiles=() p
  for p in "$@"; do profiles+=(--profile "$p"); done
  cd "${LAB_NET_DIR}"
  log_phase "Stopping lab-net (${profiles[*]})"
  docker compose "${profiles[@]}" down -v --remove-orphans
}

# --clean 用: 全 profile を止めて消し、PROFILE のイメージも消す（次の verify で取り直される）。
lab_net_clean() {
  log_phase "clean: stop lab and remove images"
  lab_net_down smoke ch04 ch05 ch06
  docker_remove_profile_images "$1"
}
