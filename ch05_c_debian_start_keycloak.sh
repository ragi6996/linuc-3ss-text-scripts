#!/usr/bin/env bash
# 5.3 の冒頭（実習5-10）: Debian で lab-net（ch05: dns・web・ca・keycloak・grafana）を起動し、
# Keycloak に realm・client・ユーザーを設定する。   使い方: ./ch05_c_debian_start_keycloak.sh [--clean]
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"
source "$(dirname "$0")/lib/check_env.sh"
source "$(dirname "$0")/lib/lab_net.sh"

parse_clean_option "$@"
env_check_auto debian --require-peer

cd "${LAB_NET_DIR}"
echo "LAB_WEB_BIND=127.0.0.1" > .env   # compose の公開設定（手で実行する docker compose も、同じ設定になる）
if ((CLEAN)); then lab_net_clean ch05; fi

docker_verify_profile ch05
docker compose --profile ch05 up -d dns ca
wait_with_heartbeat "step-ca" 90 docker compose exec -T ca step ca health
lab_net_issue_certs
# --wait: ヘルスチェックのあるコンテナが healthy になるまで待つ（進捗は compose が表示する）
docker compose --profile ch05 up -d --wait --wait-timeout 240

KC_ADMIN=admin
KC_PASS=lab-keycloak-password
REALM=lab
CLIENT_ID=grafana
CLIENT_SECRET=lab-grafana-secret
LAB_USER=labuser
LAB_USER_PASS=lab-user-password
KC_URL_HOST=http://127.0.0.1:18081
KC_URL_CONTAINER=http://localhost:8080

kcadm() {
  docker compose exec -T keycloak /opt/keycloak/bin/kcadm.sh "$@"
}

wait_with_heartbeat "Keycloak" 180 curl -sf "${KC_URL_HOST}/health/ready" \
  || { docker compose logs --tail 30 keycloak >&2; echo "FAIL: Keycloak が起動しません（上のログを参照）。./ch05_c_debian_start_keycloak.sh --clean で最初からやり直してください。" >&2; exit 1; }

log_phase "Keycloak admin login"
kcadm config credentials \
  --server "${KC_URL_CONTAINER}" \
  --realm master \
  --user "${KC_ADMIN}" \
  --password "${KC_PASS}"

log_phase "Realm ${REALM}"
if ! kcadm get "realms/${REALM}" >/dev/null 2>&1; then
  kcadm create realms -s "realm=${REALM}" -s enabled=true
fi

log_phase "OIDC client ${CLIENT_ID}"
existing_id="$(kcadm get clients -r "${REALM}" -q "clientId=${CLIENT_ID}" --fields id --format csv --noquotes 2>/dev/null | tail -n1 || true)"
if [[ -z "${existing_id}" || "${existing_id}" == "id" ]]; then
  kcadm create clients -r "${REALM}" \
    -s "clientId=${CLIENT_ID}" \
    -s enabled=true \
    -s publicClient=false \
    -s secret="${CLIENT_SECRET}" \
    -s directAccessGrantsEnabled=true \
    -s 'redirectUris=["http://127.0.0.1:13000/login/generic_oauth"]' \
    -s 'webOrigins=["http://127.0.0.1:13000"]'
else
  kcadm update "clients/${existing_id}" -r "${REALM}" \
    -s secret="${CLIENT_SECRET}" \
    -s directAccessGrantsEnabled=true \
    -s 'redirectUris=["http://127.0.0.1:13000/login/generic_oauth"]' \
    -s 'webOrigins=["http://127.0.0.1:13000"]'
fi

log_phase "Lab user ${LAB_USER}"
user_id="$(kcadm get users -r "${REALM}" -q "username=${LAB_USER}" --fields id --format csv --noquotes 2>/dev/null | tail -n1 || true)"
if [[ -z "${user_id}" || "${user_id}" == "id" ]]; then
  kcadm create users -r "${REALM}" \
    -s "username=${LAB_USER}" \
    -s "email=${LAB_USER}@lab.3ss.local" \
    -s firstName=Lab \
    -s lastName=User \
    -s emailVerified=true \
    -s enabled=true
  user_id="$(kcadm get users -r "${REALM}" -q "username=${LAB_USER}" --fields id --format csv --noquotes | tail -n1)"
fi
kcadm set-password -r "${REALM}" --username "${LAB_USER}" --new-password "${LAB_USER_PASS}" --temporary=false
kcadm update "users/${user_id}" -r "${REALM}" \
  -s firstName=Lab \
  -s lastName=User \
  -s "email=${LAB_USER}@lab.3ss.local" \
  -s emailVerified=true \
  -s 'requiredActions=[]'

echo "OK: Keycloak provisioned (realm=${REALM}, client=${CLIENT_ID}, user=${LAB_USER})"
echo "OK: ch05 setup — lab-net ready"
