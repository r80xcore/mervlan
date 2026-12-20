#!/bin/sh
# GROUP=BOOT
# COLLISION=8
# Non-mutating test-only child bootstrap and actual boot initialization block.
set -eu
repo=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd)
root=/tmp/mervlan-boot-import-test.$$
(umask 077; mkdir "$root") || exit 1
trap 'rm -rf "$root"' EXIT HUP INT TERM
mkdir -p "$root/live/settings" "$root/live/templates" "$root/private/settings" "$root/private/templates" "$root/render" "$root/logs"
files='settings/var_settings.sh settings/log_settings.sh settings/lib_identity.sh settings/lib_owner_lock.sh settings/lib_action_lock.sh settings/lib_json.sh settings/lib_ssh_trust.sh settings/lib_ssh.sh settings/lib_radio.sh settings/lib_mervqt.sh settings/lib_update_state.sh settings/lib_node_reconcile.sh settings/lib_action_ack.sh templates/mervlan_templates.sh'
: > "$root/manifest"
for file in $files; do
  cp "$repo/$file" "$root/private/$file"
  cp "$repo/$file" "$root/live/$file"
  printf '%s %s\n' "$(sha256sum "$repo/$file" | awk '{print $1}')" "$file" >> "$root/manifest"
done
sed -n '/^# ================================================== MerVLAN environment setup #$/,/^# =========================================== End of MerVLAN environment setup #$/p' "$repo/functions/mervlan_boot.sh" > "$root/preamble"
[ "$(sha256sum "$root/preamble" | awk '{print $1}')" = 654fbaeb115a0fc355022f904ea08150f51bfaa7160b94b2fa0d2cf5beffe8a8 ] || { echo 'FAIL: boot initialization boundary changed' >&2; exit 1; }
cat > "$root/live/templates/mervlan_templates.sh" <<'REPLACEMENT'
printf 'replacement\n' > "$FIX_ROOT/replacement-template"
MERV_TEMPLATE_LIB_LOADED=1
tpl_path() { :; }
REPLACEMENT
cat > "$root/child" <<'CHILD'
#!/bin/sh
set -eu
# The real template renderer normally creates a router /tmp directory. This
# fixture blocks that hardware-facing location and renders only under FIX_ROOT.
mkdir() { case "${1:-}" in /tmp/mervlan_tmp/mervlan_tpls) return 0 ;; *) /bin/mkdir "$@" ;; esac; }
mktemp() { : > "$FIX_ROOT/render/template.$$"; printf '%s\n' "$FIX_ROOT/render/template.$$"; }
MERV_BASE=$FIX_ROOT/live
MERV_STATE_ROOT=$FIX_ROOT/live-state
export MERV_BASE MERV_STATE_ROOT
if [ "$BOOT_CASE" = ordinary ] || [ "$BOOT_CASE" = no-update-state ]; then
  . "$FIX_ROOT/preamble"
  [ -f "$FIX_ROOT/replacement-template" ] || exit 10
  if [ "$BOOT_CASE" = no-update-state ] && type merv_update_mutation_blocked >/dev/null 2>&1; then exit 18; fi
  exit 0
fi
if [ "$BOOT_CASE" = marker-only ]; then
  MERV_TEMPLATE_LIB_LOADED=1
  export MERV_TEMPLATE_LIB_LOADED
  . "$FIX_ROOT/preamble"
  exit 11
fi
if [ "$BOOT_CASE" = preexisting ]; then
  merv_identity_matches() { :; }
fi
bootstrap() {
  [ "${TEST_BOOT_INITIALIZED:-0}" = 0 ] || return 1
  for name in merv_identity_matches merv_owner_lock_acquire json_get_flag merv_ssh_exec merv_qt_teardown tpl_path; do
    if type "$name" >/dev/null 2>&1; then return 1; fi
  done
  unset VAR_SETTINGS_LOADED LOG_SETTINGS_LOADED LIB_IDENTITY_LOADED LIB_OWNER_LOCK_LOADED LIB_ACTION_LOCK_LOADED \
    LIB_JSON_LOADED LIB_SSH_TRUST_LOADED LIB_SSH_LOADED LIB_RADIO_LOADED LIB_MERVQT_LOADED \
    LIB_UPDATE_STATE_LOADED LIB_NODE_RECONCILE_LOADED LIB_ACTION_ACK_LOADED MERV_TEMPLATE_LIB_LOADED
  verify_private || return 1
  if [ "$BOOT_CASE" = change-after-check ]; then printf '\n# changed\n' >> "$FIX_ROOT/private/templates/mervlan_templates.sh"; fi
  verify_private || return 1
  . "$FIX_ROOT/private/settings/var_settings.sh" || return 1
  live=$MERV_BASE
  MERV_BASE=$FIX_ROOT/private
  for file in lib_identity.sh lib_owner_lock.sh lib_action_lock.sh log_settings.sh lib_json.sh lib_ssh_trust.sh lib_ssh.sh lib_radio.sh lib_mervqt.sh lib_update_state.sh lib_node_reconcile.sh lib_action_ack.sh; do
    . "$FIX_ROOT/private/settings/$file" || return 1
  done
  . "$FIX_ROOT/private/templates/mervlan_templates.sh" || return 1
  MERV_BASE=$live
  [ "${VAR_SETTINGS_LOADED:-}" = 1 ] && [ "${LOG_SETTINGS_LOADED:-}" = 1 ] &&
    [ "${MERV_TEMPLATE_LIB_LOADED:-}" = 1 ] && [ "${LIB_IDENTITY_LOADED:-}" = 1 ] &&
    [ "${LIB_OWNER_LOCK_LOADED:-}" = 1 ] && [ "${LIB_ACTION_LOCK_LOADED:-}" = 1 ] &&
    [ "${LIB_JSON_LOADED:-}" = 1 ] && [ "${LIB_SSH_TRUST_LOADED:-}" = 1 ] &&
    [ "${LIB_SSH_LOADED:-}" = 1 ] && [ "${LIB_RADIO_LOADED:-}" = 1 ] &&
    [ "${LIB_MERVQT_LOADED:-}" = 1 ] && [ "${LIB_UPDATE_STATE_LOADED:-}" = 1 ] &&
    [ "${LIB_NODE_RECONCILE_LOADED:-}" = 1 ] && [ "${LIB_ACTION_ACK_LOADED:-}" = 1 ] || return 1
  for name in tpl_path merv_identity_matches merv_owner_lock_acquire json_get_flag merv_ssh_exec merv_qt_teardown; do
    type "$name" >/dev/null 2>&1 || return 1
  done
  TEST_BOOT_INITIALIZED=1
}
verify_private() {
  [ ! -L "$FIX_ROOT" ] && [ -d "$FIX_ROOT" ] &&
    [ "$(LC_ALL=C ls -ld "$FIX_ROOT" | cut -c1-10)" = drwx------ ] &&
    [ ! -L "$FIX_ROOT/private" ] && [ -d "$FIX_ROOT/private" ] &&
    [ ! -L "$FIX_ROOT/private/settings" ] && [ -d "$FIX_ROOT/private/settings" ] &&
    [ ! -L "$FIX_ROOT/private/templates" ] && [ -d "$FIX_ROOT/private/templates" ] || return 1
  while IFS=' ' read -r hash rel; do
    [ ! -L "$FIX_ROOT/private/$rel" ] && [ -f "$FIX_ROOT/private/$rel" ] || return 1
    actual=$(sha256sum "$FIX_ROOT/private/$rel" 2>/dev/null) || return 1
    [ "${actual%% *}" = "$hash" ] || return 1
  done < "$FIX_ROOT/manifest"
}
bootstrap || exit 12
if bootstrap; then exit 13; fi
# Source the exact extracted production block, not a replacement of its guard.
. "$FIX_ROOT/preamble"
[ ! -e "$FIX_ROOT/replacement-template" ] && [ ! -e "$FIX_ROOT/replacement-library" ] || exit 14
[ "$MERV_BASE" = "$FIX_ROOT/live" ] && [ "$SETTINGS_FILE" = "$FIX_ROOT/live/settings/settings.json" ] &&
  [ "$BOOT_SCRIPT" = "$FIX_ROOT/live/functions/mervlan_boot.sh" ] && [ "$TEMPLATE_LIB" = "$FIX_ROOT/live/templates/mervlan_templates.sh" ] &&
  [ "$SSH_KEY" = "$FIX_ROOT/live/.ssh/vlan_manager" ] && [ "$MERV_SSH_TRUST_FILE" = "$FIX_ROOT/live-state/ssh_trust/known_hosts.v1" ] &&
  [ "$MERV_MAC_DB_JFFS" = "$FIX_ROOT/live/tmp/mac_shield.db" ] && [ "$MERV_MAC_DB_ACTIVE" = /tmp/mervlan_tmp/mac_shield.db ] || exit 15
_tpl_registry_dir=$FIX_ROOT/render
rendered=$(tpl_path services-start 1 '') || exit 16
grep -Fq "$FIX_ROOT/live/functions/mervlan_boot_wrap.sh" "$rendered" || exit 17
exit 0
CHILD
fail() { echo "FAIL: $*" >&2; exit 1; }
case "$(readlink "/proc/$$/exe")" in *busybox*) shell=busybox ;; *) shell=dash ;; esac
run_child() {
  if [ "$shell" = busybox ]; then
    env -i PATH="$PATH" FIX_ROOT="$root" LOGROOT="$root/logs" LOG_SYSLOG=0 BOOT_CASE="$1" VAR_SETTINGS_LOADED=1 LOG_SETTINGS_LOADED=1 LIB_JSON_LOADED=1 LIB_SSH_LOADED=1 MERV_TEMPLATE_LIB_LOADED=1 busybox sh "$root/child"
  else
    env -i PATH="$PATH" FIX_ROOT="$root" LOGROOT="$root/logs" LOG_SYSLOG=0 BOOT_CASE="$1" VAR_SETTINGS_LOADED=1 LOG_SETTINGS_LOADED=1 LIB_JSON_LOADED=1 LIB_SSH_LOADED=1 MERV_TEMPLATE_LIB_LOADED=1 dash "$root/child"
  fi
}
# Ordinary mode is a fresh shell without inherited markers.
if [ "$shell" = busybox ]; then
  env -i PATH="$PATH" FIX_ROOT="$root" LOGROOT="$root/logs" LOG_SYSLOG=0 BOOT_CASE=ordinary busybox sh "$root/child" || fail 'ordinary import'
else
  env -i PATH="$PATH" FIX_ROOT="$root" LOGROOT="$root/logs" LOG_SYSLOG=0 BOOT_CASE=ordinary dash "$root/child" || fail 'ordinary import'
fi
rm "$root/replacement-template"
mv "$root/live/settings/lib_update_state.sh" "$root/update-state.saved"
if [ "$shell" = busybox ]; then
  env -i PATH="$PATH" FIX_ROOT="$root" LOGROOT="$root/logs" LOG_SYSLOG=0 BOOT_CASE=no-update-state busybox sh "$root/child" || fail 'missing Update-state import'
else
  env -i PATH="$PATH" FIX_ROOT="$root" LOGROOT="$root/logs" LOG_SYSLOG=0 BOOT_CASE=no-update-state dash "$root/child" || fail 'missing Update-state import'
fi
mv "$root/update-state.saved" "$root/live/settings/lib_update_state.sh"
rm "$root/replacement-template"
mv "$root/live/templates/mervlan_templates.sh" "$root/template-live.saved"
if [ "$shell" = busybox ]; then
  if env -i PATH="$PATH" FIX_ROOT="$root" LOGROOT="$root/logs" LOG_SYSLOG=0 BOOT_CASE=ordinary busybox sh "$root/child" >/dev/null 2>&1; then fail 'missing ordinary template accepted'; fi
else
  if env -i PATH="$PATH" FIX_ROOT="$root" LOGROOT="$root/logs" LOG_SYSLOG=0 BOOT_CASE=ordinary dash "$root/child" >/dev/null 2>&1; then fail 'missing ordinary template accepted'; fi
fi
mv "$root/template-live.saved" "$root/live/templates/mervlan_templates.sh"
if [ "$shell" = busybox ]; then
  if env -i PATH="$PATH" FIX_ROOT="$root" LOGROOT="$root/logs" LOG_SYSLOG=0 BOOT_CASE=marker-only busybox sh "$root/child" >/dev/null 2>&1; then fail 'marker alone accepted'; fi
else
  if env -i PATH="$PATH" FIX_ROOT="$root" LOGROOT="$root/logs" LOG_SYSLOG=0 BOOT_CASE=marker-only dash "$root/child" >/dev/null 2>&1; then fail 'marker alone accepted'; fi
fi
[ ! -e "$root/replacement-template" ] || fail 'marker-only loaded replacement'
for file in $files; do
  case "$file" in settings/*) printf 'printf replacement > "$FIX_ROOT/replacement-library"\n' > "$root/live/$file" ;; esac
done
run_child private || fail 'verified private import'
[ ! -e "$root/replacement-template" ] && [ ! -e "$root/replacement-library" ] || fail 'replacement executed'
if run_child preexisting >/dev/null 2>&1; then fail 'preexisting function accepted'; fi
mv "$root/private/settings/lib_identity.sh" "$root/identity.saved"
if run_child private >/dev/null 2>&1; then fail 'missing library accepted'; fi
mv "$root/identity.saved" "$root/private/settings/lib_identity.sh"
mv "$root/private/templates/mervlan_templates.sh" "$root/template.saved"
if run_child private >/dev/null 2>&1; then fail 'missing template accepted'; fi
ln -s "$root/template.saved" "$root/private/templates/mervlan_templates.sh"
if run_child private >/dev/null 2>&1; then fail 'symlink template accepted'; fi
rm "$root/private/templates/mervlan_templates.sh"
mv "$root/template.saved" "$root/private/templates/mervlan_templates.sh"
if run_child change-after-check >/dev/null 2>&1; then fail 'changed verified template accepted'; fi
cp "$repo/templates/mervlan_templates.sh" "$root/private/templates/mervlan_templates.sh"
printf 'printf escaped > "$FIX_ROOT/unexpected-ran"\n' > "$root/live/settings/unexpected.sh"
printf '\n. "$MERV_BASE/settings/unexpected.sh"\n' >> "$root/private/settings/lib_identity.sh"
if run_child private >/dev/null 2>&1; then fail 'unverified transitive import accepted'; fi
[ ! -e "$root/replacement-template" ] && [ ! -e "$root/replacement-library" ] && [ ! -e "$root/unexpected-ran" ] || fail 'failure loaded replacement'
echo 'PASS: boot preamble and test-only private import boundary'
