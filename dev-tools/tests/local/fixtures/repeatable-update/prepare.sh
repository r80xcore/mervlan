#!/bin/sh
set -eu
repo=$1 root=$2
cd "$repo"
mkdir -p "$root/jffs/addons" "$root/jffs/scripts" "$root/tmp" "$root/www/user" "$root/www/require/modules" "$root/pkg/mervlan-corrected" "$root/pkg/mervlan-changed" "$root/bin"
live=$root/jffs/addons/mervlan
mkdir "$live"
mkdir -m 700 "$root/jffs/addons/mervlan_backups" "$root/jffs/addons/mervlan_state"
git archive f84b598929aa7fd5ce96b3500dfeb5113e576e05 functions settings templates www docs install.sh uninstall.sh mervlan.asp changelog.txt | tar -xf - -C "$live"
(cd "$live" && patch -s -p1 <"$repo/dev-tools/tests/local/fixtures/b0/source.patch" && sha256sum -c "$repo/dev-tools/tests/local/fixtures/b0/SHA256SUMS" >/dev/null)
while IFS=' ' read -r mode rel; do
  case "$mode" in 0644|0755) chmod "$mode" "$live/$rel" ;; esac
done <"$live/functions/update_mervlan_repair.manifest"
target=$root/pkg/mervlan-corrected
git archive HEAD functions settings templates www docs install.sh uninstall.sh mervlan.asp changelog.txt | tar -xf - -C "$target"
for path in install.sh uninstall.sh functions/update_mervlan.sh functions/update_mervlan_repair.sh \
  functions/mervlan_recover.sh functions/mervlan_boot.sh functions/hw_probe.sh \
  functions/sync_nodes.sh settings/mac_shield_snapshot.sh settings/lib_owner_lock.sh; do
  cp -p "$path" "$target/$path"
done
while IFS=' ' read -r mode rel; do
  case "$mode" in 0644|0755) chmod "$mode" "$target/$rel" ;; esac
done <"$target/functions/update_mervlan_repair.manifest"
cp -a "$target"/. "$root/pkg/mervlan-changed/"
changed=$root/pkg/mervlan-changed
# Exercise compatible code edits that run on the actual combined runtime path.
for path in install.sh uninstall.sh functions/mervlan_boot.sh functions/hw_probe.sh functions/sync_nodes.sh; do
  sed '2a if [ -n "${MERV_M3_RT_DIR:-}${MERV_COMBINED_SYNC_MANAGER_NONCE:-}" ]; then printf "%s\\n" "Compatible target runtime: ${0##*/}" >&2; fi' \
    "$changed/$path" >"$changed/$path.fixture"
  cat "$changed/$path.fixture" >"$changed/$path"
  rm "$changed/$path.fixture"
done
printf '\n# Compatible target owner library with a distinct byte identity.\n' >>"$changed/settings/lib_owner_lock.sh"
printf '\n_merv_fixture_snapshot_revision() { printf "%s\\n" compatible; }\n' >>"$changed/settings/mac_shield_snapshot.sh"
tar --owner=0 --group=0 -czf "$root/first.tgz" -C "$root/pkg" mervlan-corrected
tar --owner=0 --group=0 -czf "$root/changed.tgz" -C "$root/pkg" mervlan-changed
cp -a "$root/pkg/mervlan-corrected" "$root/pkg/mervlan-incompatible"
sed -i 's/install-reinstall-v2/install-reinstall-v3/' "$root/pkg/mervlan-incompatible/install.sh"
tar --owner=0 --group=0 -czf "$root/incompatible.tgz" -C "$root/pkg" mervlan-incompatible
# Bootstrap the historical B0 fixture with the last pre-guard controller.
# The remaining transitions run the corrected, installed controllers.
git show 2399992eb8240107f1d2894f5d643aba6a4456a6:functions/update_mervlan.sh >"$root/controller.sh"
cat >"$root/bin/nvram" <<'NVRAM'
#!/bin/sh
case "$1:$2" in
  get:productid|get:odmpid) printf "%s\n" RT-AX86U ;;
  show:) printf "%s\n" wl0_ifname=eth5 ;;
  get:rc_support) printf "%s\n" am_addons ;;
  get:re_mode) printf "%s\n" 0 ;;
  get:sw_mode) printf '%s\n' 3 ;;
  get:lan_ifname) printf '%s\n' br0 ;;
  get:lan_ifnames) printf '%s\n' 'eth1 eth2 eth3 eth4' ;;
esac
NVRAM
cat >"$root/bin/ebtables" <<'EB'
#!/bin/sh
case "$*" in
  *'-L MERV_'*) exit 1 ;;
  '-t nat -L --Lx') printf '%s\n' 'ebtables -t nat -P PREROUTING ACCEPT' 'ebtables -t nat -P POSTROUTING ACCEPT' 'ebtables -t nat -P OUTPUT ACCEPT' ;;
  '-t filter -L')
    printf '%s\n' 'Bridge table: filter' 'Bridge chain: INPUT, entries: 0, policy: ACCEPT' \
      'Bridge chain: FORWARD, entries: 0, policy: ACCEPT' 'Bridge chain: OUTPUT, entries: 0, policy: ACCEPT' ;;
  '-t filter -L --Lx') exit 0 ;;
  *) printf '%s\n' 'ebtables -t filter -P INPUT ACCEPT' 'ebtables -t filter -P FORWARD ACCEPT' 'ebtables -t filter -P OUTPUT ACCEPT' ;;
esac
EB
cat >"$root/bin/cru" <<'CRU'
#!/bin/sh
case "$1" in
l) [ ! -f /tmp/cron.fixture ] || cat /tmp/cron.fixture ;;
d) [ ! -f /tmp/cron.fixture ] || sed -i "/#$2#/d" /tmp/cron.fixture ;;
a) printf '%s #%s#\n' "$3" "$2" >> /tmp/cron.fixture ;;
*) exit 1 ;;
esac
CRU
chmod +x "$root/bin/"*
printf 'var menuList = [\nindex: "menu_LAN",\n{url: "NULL", tabName: "__INHERIT__"},\n];\n' >"$root/www/require/modules/menuTree.js"
: >"$root/jffs/addons/custom_settings.txt"
cat >"$root/bin/helper.sh" <<'HELPER'
am_get_webui_page() { am_webui_page=user1.asp; }
am_settings_get() { awk -v key="$1" '$1==key { print $2; exit }' /jffs/addons/custom_settings.txt; }
am_settings_set() {
  awk -v key="$1" -v value="$2" '
    $1==key { if (!done++) print key, value; next }
    { print }
    END { if (!done) print key, value }
  ' /jffs/addons/custom_settings.txt >/jffs/addons/custom_settings.fixture &&
  mv /jffs/addons/custom_settings.fixture /jffs/addons/custom_settings.txt
}
HELPER
mkdir -p "$root/www/user/mervlan/settings"
ln -s /jffs/addons/mervlan/settings/settings.json "$root/www/user/mervlan/settings/settings.json"
sed -i 's/"PRODUCTID": ""/"PRODUCTID": "RT-AX86U"/; s/"MODEL": ""/"MODEL": "RT-AX86U"/' "$live/settings/settings.json"
