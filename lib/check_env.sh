#!/usr/bin/env bash
# 実習環境が、本書が想定する状態になっているかを確認する（読み取り専用。何も変更しない）。
#   check_env debian|alma [--no-net] [--require-peer]
#     --no-net        インターネット・相手ゲストへの疎通確認を省く
#     --require-peer  相手ゲストへ届かないときも FAIL にする（既定は WARN。Debian と Alma を連携させる章の入口が使う）
# 終了コード: FAIL が 1 つでもあれば 1、そうでなければ 0（WARN は 0）。
# 前提: common.sh を source 済み。全体を ( ) のサブシェルにしているので、中の変数・関数は呼び出し側に漏れない。

check_env() (
  set -u
  EXPECT_ROLE="${1:?usage: check_env debian|alma [--no-net] [--require-peer]}"
  shift
  CHECK_NET=1
  REQUIRE_PEER=0
  for arg in "$@"; do
    case "$arg" in
      --no-net) CHECK_NET=0 ;;
      --require-peer) REQUIRE_PEER=1 ;;
      *) echo "Usage: check_env debian|alma [--no-net] [--require-peer]" >&2; exit 2 ;;
    esac
  done

  EXPECT_DEBIAN_IP="192.168.56.21"
  EXPECT_ALMA_IP="192.168.56.11"

  n_fail=0
  n_warn=0
  ok()   { echo "OK:   $*"; }
  warn() { echo "WARN: $*"; n_warn=$((n_warn + 1)); }
  fail() { echo "FAIL: $*"; n_fail=$((n_fail + 1)); }
  note() { echo "      $*"; }

  # コマンドが見つからないときの案内。/usr/sbin にあるのに見つからないなら、PATH の問題（root のなり方）である。
  missing_cmd_msg() {
    if [ -x "/usr/sbin/$1" ] || [ -x "/sbin/$1" ]; then
      echo "コマンド ${1} は /usr/sbin にありますが、PATH に含まれていません。root には su -（ログインシェル）でなってください"
    else
      echo "コマンドがありません: ${1}（${2:-SETUP のパッケージ導入を確認してください}）"
    fi
  }

  [ "$(id -u)" -eq 0 ] || { echo "FAIL: root で実行してください（sshd -T などの確認に必要）" >&2; exit 1; }
  [ -r /etc/os-release ] || { echo "FAIL: /etc/os-release がありません" >&2; exit 1; }
  # shellcheck disable=SC1091
  . /etc/os-release

  case "${ID:-}" in
    debian) ROLE=debian; PEER=alma;   MY_IP="$EXPECT_DEBIAN_IP"; PEER_IP="$EXPECT_ALMA_IP" ;;
    almalinux|rocky|rhel|centos) ROLE=alma; PEER=debian; MY_IP="$EXPECT_ALMA_IP"; PEER_IP="$EXPECT_DEBIAN_IP" ;;
    *) echo "FAIL: 想定外の OS です: ${PRETTY_NAME:-unknown}（Debian 13 または AlmaLinux のゲストで実行してください）" >&2; exit 1 ;;
  esac

  [ "$ROLE" = "$EXPECT_ROLE" ] || { echo "FAIL: このスクリプトは ${EXPECT_ROLE} のマシン用です。ここは ${ROLE} のマシンです（${PRETTY_NAME:-}）。${ROLE} のマシン用のスクリプトを実行してください" >&2; exit 1; }

  echo "== 実習環境チェック（${ROLE}: ${PRETTY_NAME:-}） =="

  echo "-- OS・リソース"
  case "$ROLE:${VERSION_ID%%.*}" in
    debian:13) ok "OS: ${PRETTY_NAME}" ;;
    alma:10)   ok "OS: ${PRETTY_NAME}" ;;
    *)         fail "OS が ${PRETTY_NAME} です。本書は Debian 13 / AlmaLinux 10 が前提です（SETUP の「ゲストVMの作成/OSのインストール」で作り直してください）" ;;
  esac

  cpus="$(nproc)"
  [ "$cpus" -ge 2 ] && ok "vCPU: ${cpus}" || fail "vCPU が ${cpus} です。2 以上を割り当ててください"

  mem_mb="$(host_mem_mb)"
  if [ "$mem_mb" -ge 3500 ]; then
    ok "メモリ: ${mem_mb}MB"
  else
    fail "メモリが ${mem_mb}MB です。4GB 以上を割り当ててください（第 4 章以降のコンテナ、FreeIPA の構築に必要）"
  fi

  root_free_gb="$(host_free_gb /)"
  # 実測（全章を通した VM）: SETUP のあと、Debian は約 8GB（コンテナイメージの取得など）、Alma は約 3GB を使う。
  # ここでは、それに 5GB の余裕を加えた空きを下限にする。案内するディスク容量は、全体の使用量に 10GB を加えた値（SETUP の「ストレージ」）。
  if [ "$ROLE" = debian ]; then need_free_gb=13; want_disk_gb=25; else need_free_gb=8; want_disk_gb=15; fi
  if [ "${root_free_gb:-0}" -ge "$need_free_gb" ]; then
    ok "/ の空き: ${root_free_gb}GB"
  else
    fail "/ の空きが ${root_free_gb}GB です（${need_free_gb}GB 以上が必要）。ディスクは ${want_disk_gb}GB 以上にしてください（SETUP の「ストレージ」）"
  fi

  if [ "$ROLE" = alma ]; then
    if host_cpu_has_v3; then
      ok "CPU: x86-64-v3 相当（FreeIPA の AlmaLinux 10 コンテナに必要）"
    else
      fail "CPU が x86-64-v3 に対応していません。AlmaLinux 10 の FreeIPA コンテナが起動できません"
      note "VirtualBox: 設定 → システム → プロセッサー で、可能なら「ネストされた VT-x/AMD-V」や、KVM なら CPU を host-passthrough にしてください"
    fi
    if swapon --show | grep -q .; then
      ok "swap: あり"
    else
      fail "swap がありません（FreeIPA の構築に必要）。SETUP §1 のとおり、ディスク全体を使用してインストールすると swap が自動で作られます（作り直すか、swap を追加してください）"
    fi
    if [ "$(getsebool container_manage_cgroup 2>/dev/null | awk '{print $NF}')" = on ]; then
      ok "SELinux: container_manage_cgroup が on"
    else
      fail "SELinux の container_manage_cgroup が on ではありません。SETUP の「Podman と FreeIPA 用準備」の setsebool を実施してください"
    fi
  fi

  echo "-- ホスト名・ネットワーク"
  want_host="$([ "$ROLE" = debian ] && echo debian || echo alma)"
  cur_host="$(hostname -s)"
  [ "$cur_host" = "$want_host" ] && ok "ホスト名: ${cur_host}" || warn "ホスト名が ${cur_host} です（本書は ${want_host}。プロンプト表示が本文と異なります）"

  peer_line="$(grep -E "(^|[[:space:]])${PEER}([[:space:]]|\$)" /etc/hosts | head -1 || true)"
  if [ -n "$peer_line" ]; then
    ok "/etc/hosts に ${PEER} があります: ${peer_line}"
  else
    fail "/etc/hosts に ${PEER} がありません（SETUP の「ゲスト間の名前解決」を実施してください）"
  fi
  if [ "$ROLE" = alma ]; then
    ipa_line="$(grep -E '(^|[[:space:]])ipa\.lab\.3ss\.local' /etc/hosts | head -1 || true)"
    if [ -n "$ipa_line" ]; then
      ipa_ip="${ipa_line%%[[:space:]]*}"
      nat_ip="$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{for (i=1;i<=NF;i++) if ($i=="src") {print $(i+1); exit}}')"
      n_addrs="$(ip -4 -o addr show scope global | wc -l)"
      if ! ip -4 -o addr show | awk '{print $4}' | cut -d/ -f1 | grep -qx "$ipa_ip"; then
        fail "/etc/hosts の ipa.lab.3ss.local は ${ipa_ip} ですが、このゲストのアドレスではありません（ホストオンリー側のアドレスを書いてください）"
      elif [ "$n_addrs" -ge 2 ] && [ "$ipa_ip" = "$nat_ip" ]; then
        fail "/etc/hosts の ipa.lab.3ss.local が NAT 側のアドレス(${ipa_ip})です。Debian から届かないので、ホストオンリー側のアドレスにしてください"
      else
        ok "/etc/hosts の ipa.lab.3ss.local はこのゲスト自身のアドレス(${ipa_ip})です"
      fi
    else
      fail "/etc/hosts に ipa.lab.3ss.local がありません（SETUP の「ゲスト間の名前解決」を実施してください）"
    fi
  else
    grep -qE '(^|[[:space:]])ipa\.lab\.3ss\.local' /etc/hosts \
      && ok "/etc/hosts に ipa.lab.3ss.local があります" \
      || fail "/etc/hosts に ipa.lab.3ss.local がありません（SETUP の「ゲスト間の名前解決」を実施してください）"
  fi

  if [ "$CHECK_NET" -eq 1 ]; then
    # 確かめたいのは NIC の枚数ではなく、「外へ出られる」「隣のマシンへ届く」こと。
    peer_ip_now="$(awk -v p="$PEER" '$0 !~ /^#/ { for (i=2;i<=NF;i++) if ($i==p) { print $1; exit } }' /etc/hosts)"
    peer_ip_now="${peer_ip_now:-$PEER_IP}"
    if ping -c1 -W2 "$peer_ip_now" >/dev/null 2>&1; then
      ok "相手ゲスト(${PEER}, ${peer_ip_now})へ届きます（ping）"
    else
      peer_msg="相手ゲスト(${PEER}, ${peer_ip_now})へ ping が届きません。相手が起動していること、2 台を繋ぐ NIC（ホストオンリー）が有効で、/etc/hosts の ${PEER} のアドレスが正しいことを確認してください"
      if [ "$REQUIRE_PEER" -eq 1 ]; then fail "$peer_msg"; else warn "$peer_msg"; fi
    fi
    # 外向きの通信。HTTP の応答が返れば届いている（ステータスは問わない。レジストリは認証なしだと 401 を返す）。
    # プロキシが必要な環境では、https_proxy などの環境変数を設定すれば、curl はそれを使う。
    https_reach() { curl -sS -o /dev/null --max-time 10 "$1" >/dev/null 2>&1; }
    # 443 の外向きは必須（パッケージ・スクリプト・コンテナイメージの取得に使う）。届かなければ FAIL にする。
    if [ "$ROLE" = debian ]; then
      need_urls=(
        "https://deb.debian.org/|パッケージの取得（apt）"
        "https://github.com/|動作確認用スクリプトの取得（git clone）"
        "https://registry-1.docker.io/v2/|コンテナイメージの取得（Docker Hub）"
        "https://quay.io/v2/|Keycloak のイメージの取得（quay.io、第 5 章）"
        "https://ghcr.io/v2/|ZAP のイメージの取得（ghcr.io、実習6-9）"
      )
    else
      need_urls=(
        "https://repo.almalinux.org/|パッケージの取得（dnf）"
        "https://github.com/|動作確認用スクリプトの取得（git clone）"
        "https://registry-1.docker.io/v2/|FreeIPA サーバのイメージの取得（Docker Hub、第 5 章）"
      )
    fi
    for entry in "${need_urls[@]}"; do
      url="${entry%%|*}"; purpose="${entry#*|}"
      if https_reach "$url"; then
        ok "外へ出られます: ${purpose}(${url})"
      else
        fail "外へ出られません: ${purpose}(${url})。NAT 側の NIC（1 枚目）が有効で、ホストの外の 443 番ポートへ出られるかを確認してください（プロキシが必要な環境では、https_proxy を設定してください）"
      fi
    done
    # 443 以外の外向き通信は、特定の実習だけが使う。届かなくても環境は成り立つので、WARN にとどめる。
    if [ "$ROLE" = debian ]; then
      if timeout 5 bash -c 'exec 3<>/dev/tcp/8.8.8.8/853' 2>/dev/null; then
        ok "外へ出られます: 8.8.8.8 の 853/TCP（DoT）"
      else
        warn "8.8.8.8 の 853/TCP（DoT）へ接続できません。実習4-5 の DoT（dig @8.8.8.8 +tls）が通りません。回線で 853 番ポートが制限されていないか確認してください"
      fi
      if command -v dig >/dev/null 2>&1; then
        if [ -n "$(dig +time=3 +tries=1 +short @8.8.8.8 example.com 2>/dev/null)" ]; then
          ok "外へ出られます: 8.8.8.8 の 53（DNS）"
        else
          warn "8.8.8.8 の 53（DNS）へ問い合わせできません。実習4-5・4-6 の dig @8.8.8.8 が通りません。回線で外部 DNS への通信が制限されていないか確認してください"
        fi
      fi
      if https_reach "https://dns.google/"; then
        ok "外へ出られます: DoH のサーバ（dns.google）"
      else
        warn "dns.google の 443 へ接続できません。実習4-5 の DoH（curl https://dns.google/resolve）が通りません"
      fi
      if https_reach "https://database.clamav.net/"; then
        ok "外へ出られます: ClamAV の定義ファイルの配布元"
      else
        warn "ClamAV の定義ファイルの配布元（database.clamav.net）へ接続できません。実習6-7 の定義ファイルの更新（freshclam）が通りません"
      fi
      if https_reach "https://acme-staging-v02.api.letsencrypt.org/directory"; then
        ok "外へ出られます: ACME サーバ（Let's Encrypt）"
      else
        warn "Let's Encrypt の ACME サーバへ接続できません。実習4-2 の certbot（--dry-run）が通りません"
      fi
    fi
  fi

  echo "-- ログイン・SSH"
  if [ -d /etc/cloud ] || command -v cloud-init >/dev/null 2>&1; then
    warn "cloud-init が入っています（クラウドイメージ由来の VM）。本書はインストーラ（ISO）で作成した VM が前提です"
  fi

  if command -v sshd >/dev/null 2>&1; then
    pw="$(sshd -T 2>/dev/null | awk '$1=="passwordauthentication" {print $2}')"
    if [ "$pw" = yes ]; then
      ok "sshd: PasswordAuthentication yes"
    else
      fail "sshd の PasswordAuthentication が ${pw:-不明} です。パスワードで ssh ログインする実習（5.1 PAM の faillock など）が再現できません"
      note "/etc/ssh/sshd_config と /etc/ssh/sshd_config.d/ 内の PasswordAuthentication no を yes にして、sshd を再読み込みしてください"
    fi
  else
    fail "$(missing_cmd_msg sshd 'OS インストール時に「SSH server」を選択、または openssh-server を導入してください')"
  fi

  [ -n "$(getent passwd testuser)" ] && ok "一般ユーザー testuser があります" \
    || fail "一般ユーザー testuser がありません（本書の実習で使います）。SETUP の「ゲストVMの作成」のとおり、testuser を作成してください"

  echo "-- SETUP で導入するパッケージ"
  need_cmds=(ip awk ping curl)   # このチェック自身が使うもの
  if [ "$ROLE" = debian ]; then
    need_cmds+=(docker named dig ldapsearch auditctl nft tcpdump git setfacl aa-status apache2 jq)
    if command -v getcap >/dev/null 2>&1 && getcap /usr/bin/dumpcap 2>/dev/null | grep -q 'cap_net_admin,cap_net_raw=eip'; then
      ok "wireshark: dumpcap にケーパビリティがある"
    else
      fail "dumpcap にケーパビリティが付いていません（実習1-16 で確認します）。SETUP の wireshark の質問に <Yes> で答えるか、dpkg-reconfigure wireshark-common で「Yes」を選んでください"
    fi
    docker compose version >/dev/null 2>&1 || fail "docker compose（プラグイン）が使えません。SETUP の docker-compose の導入を確認してください"
    if dpkg -s libpam-pwquality >/dev/null 2>&1; then ok "libpam-pwquality"; else fail "libpam-pwquality が入っていません"; fi
    if [ -d /etc/apt/sources.list.d ] && ls /etc/apt/sources.list.d/*.sources >/dev/null 2>&1 && [ ! -s /etc/apt/sources.list ]; then
      ok "apt: deb822 形式（debian.sources）"
    elif [ -s /etc/apt/sources.list ]; then
      ok "apt: sources.list"
    fi
  else
    need_cmds+=(podman ldapsearch git getenforce getsebool swapon ss sealert)
    command -v nfs4_getfacl >/dev/null 2>&1 && ok "nfs4-acl-tools" || fail "nfs4-acl-tools が入っていません"
    if [ "$(getenforce 2>/dev/null)" = Enforcing ]; then
      ok "SELinux: Enforcing"
    else
      fail "SELinux が $(getenforce 2>/dev/null || echo 不明) です。第 1.2 章は Enforcing が前提です（setenforce 1。恒久的には /etc/selinux/config の SELINUX=enforcing）"
    fi
    if systemctl is-active --quiet firewalld; then ok "firewalld: active"; else fail "firewalld が動いていません（第 1 章の firewall-cmd の実習が成り立ちません）。systemctl enable --now firewalld で起動してください"; fi
  fi
  for c in "${need_cmds[@]}"; do
    command -v "$c" >/dev/null 2>&1 && ok "コマンド: ${c}" || fail "$(missing_cmd_msg "$c")"
  done

  echo "-- 動作確認用スクリプト"
  if [ -d "${SCRIPTS_DIR}/lib" ] && [ -d "${SCRIPTS_DIR}/lab-net" ]; then
    ok "スクリプトの場所: ${SCRIPTS_DIR}"
  else
    fail "スクリプトの構成が想定と異なります: ${SCRIPTS_DIR}"
  fi
  n_nonexec="$(find "$SCRIPTS_DIR" -name '*.sh' ! -perm -u+x -not -path '*/.git/*' | wc -l)"
  if [ "$n_nonexec" -eq 0 ]; then
    ok "*.sh に実行権があります"
  else
    fail "実行権のない *.sh が ${n_nonexec} 本あります（入口のスクリプトが実行できません）。スクリプトは実行権つきで公開されているので、${SCRIPTS_DIR} を削除して、SETUP のとおり git clone し直してください"
  fi

  echo
  echo "== 結果: FAIL ${n_fail} / WARN ${n_warn} =="
  [ "$n_fail" -eq 0 ]
)

# 各章の入口が、最初に呼ぶ。OK 行は出さず、WARN と FAIL だけ見せる。
# 想定外の環境なら、是正方法を示してエラー終了する（環境差を吸収して続行はしない）。
#   env_check_auto debian|alma [--require-peer]
env_check_auto() {
  local out rc=0
  if [[ "$(id -u)" -ne 0 ]]; then
    echo "FAIL: root で実行してください（su - または、root で ssh ログインしてから、もう一度）。" >&2
    return 1
  fi
  log_phase "checking environment"
  out="$(check_env "$@" 2>&1)" || rc=$?
  printf '%s\n' "$out" | grep -E '^(WARN|FAIL|      )' || true
  if ((rc != 0)); then
    echo "FAIL: 環境が想定と異なります。上の FAIL を直してから、もう一度実行してください。" >&2
    return 1
  fi
  echo "    environment OK"
}
