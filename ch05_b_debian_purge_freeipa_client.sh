#!/usr/bin/env bash
# 実習5-7・5-8 の後片付け: FreeIPA クライアント（ipa-client-install）で Debian に入ったものを取り除く。   使い方: ./ch05_b_debian_purge_freeipa_client.sh
#
# 事前の検証で、通常の apt 削除（ipa-client-install --uninstall、apt purge、autoremove）では取り切れないことが
# 分かったパッケージを、明示的に purge する。PAM の pam_sss と nsswitch.conf の sss は、これらのパッケージの purge で元に戻る。
# 状態は持たず、既知のパッケージと設定だけを対象にする（網羅を目指さない）。
set -euo pipefail
source "$(dirname "$0")/lib/common.sh"

[[ "$(id -u)" -eq 0 ]] || { echo "FAIL: root で実行してください（su - または、root で ssh ログインしてから、もう一度）。" >&2; exit 1; }
export DEBIAN_FRONTEND=noninteractive

log_phase "ipa-client-install --uninstall"
# Debian では終了コード 4 で終わり、元の状態までは戻らない。後始末は、次の purge で行う
ipa-client-install --uninstall -U || echo "NOTE: --uninstall は終了コード $? で終了（Debian では想定内）"

log_phase "freeipa-client を purge し、不要になった依存パッケージを削除する"
apt-get purge -y freeipa-client
apt-get autoremove --purge -y

log_phase "取り切れずに残るパッケージを purge する"
apt-get purge -y \
  chrony krb5-config krb5-user \
  libbasicobjects0t64 libcollection4t64 libdhash1t64 libgssrpc4t64 libini-config5t64 libipa-hbac0t64 \
  libkadm5clnt-mit12 libkadm5srv-mit12 libkdb5-10t64 libnss-sss libnss-sudo libpam-sss \
  libpath-utils1t64 libref-array1t64 libsasl2-modules-gssapi-mit \
  libsss-certmap0 libsss-idmap0 libsss-nss-idmap0 libsss-sudo \
  python3-sss python3-typing-extensions \
  sssd sssd-ad sssd-ad-common sssd-common sssd-ipa sssd-krb5 sssd-krb5-common sssd-ldap sssd-proxy

log_phase "パッケージの削除では消えないものを削除する"
# ipa-client-install --uninstall が sssd.conf を sssd.conf.deleted に改名して残す（SETUP の状態には /etc/sssd は無い）
rm -rf /etc/sssd
# 5-7・5-8 の実習で作られた labstudent のホームディレクトリ
rm -rf /home/labstudent

if grep -l pam_sss /etc/pam.d/common-* 2>/dev/null || grep -qw sss /etc/nsswitch.conf; then
  echo "FAIL: PAM の pam_sss または nsswitch.conf の sss が残っています。" >&2
  exit 1
fi
echo "OK: ch05 purge — FreeIPA クライアントの導入物を取り除いた"
