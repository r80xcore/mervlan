#!/bin/sh
# Synthetic addon roots, real parent libraries; no Update or router actions.
set -e
if [ "${1:-}" != --private-fixture ]; then
  repo=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd)
  root=/tmp/mervlan-m3-parent-test.$$
  private=/tmp/mervlan-update-controller.$$.123456789
  (umask 077; mkdir "$root" && mkdir "$private") || exit 1
  cp "$0" "$root/entry.sh"
  cp "$root/entry.sh" "$private/controller.sh"
  case "$(readlink "/proc/$$/exe")" in
    *busybox*) exec busybox sh "$private/controller.sh" --private-fixture "$root" "$repo" "$private" ;;
    *) exec dash "$private/controller.sh" --private-fixture "$root" "$repo" "$private" ;;
  esac
fi
root=$2 repo=$3 _update_private_dir=$4
_update_private_source=$root/entry.sh
_update_private_handoff=1
trap 'rm -rf "$root" "$_update_private_dir"' EXIT HUP INT TERM
# Reconstruct the exact original used by the private controller.
frozen=$root/frozen-b0
b0=$repo/dev-tools/tests/local/fixtures/b0
mkdir "$frozen"
git -C "$repo" archive f84b598929aa7fd5ce96b3500dfeb5113e576e05 | tar -xf - -C "$frozen"
(cd "$frozen" && /usr/bin/patch -s -p1 <"$b0/source.patch" &&
  /usr/bin/sha256sum -c "$b0/SHA256SUMS" >/dev/null)
mkdir "$root/addon" "$root/addon/settings" "$root/tmp"
for file in var_settings.sh lib_identity.sh lib_owner_lock.sh lib_action_lock.sh log_settings.sh lib_json.sh lib_ssh_trust.sh lib_ssh.sh lib_backup_state.sh lib_radio.sh lib_mervqt.sh lib_update_state.sh lib_maintenance_recovery.sh lib_node_jobs.sh mac_shield_snapshot.sh; do
  cp "$frozen/settings/$file" "$root/addon/settings/$file"
done
sed -n '/^# BEGIN M3 PARENT INITIALIZATION$/,/^# END M3 PARENT INITIALIZATION$/p' "$repo/functions/update_mervlan.sh" > "$root/helpers"
sed -n '/^# BEGIN M3 PARENT LATE LIBRARIES$/,/^# END M3 PARENT LATE LIBRARIES$/p' "$repo/functions/update_mervlan.sh" >> "$root/helpers"
sed -n '/^merge_settings_json() {/,/^}$/p' "$repo/functions/update_mervlan.sh" >> "$root/helpers"
MERV_BASE=$root/addon
TMP_DIR=$root/tmp
TMP_BASE=$TMP_DIR/updates.$$
MERV_STATE_ROOT=$root/state
SETTINGS_FILE=$root/live-settings.json
cp "$repo/settings/settings.json" "$SETTINGS_FILE"
(umask 077; mkdir "$TMP_BASE")
export MERV_BASE
. "$root/helpers"
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
expect_init_refusal() {
  if update_m3_parent_initialize; then return 1; fi
  [ "${UPDATE_M3_PARENT_INITIALIZED:-0}" = 0 ] && [ -z "${VAR_SETTINGS_LOADED:-}" ]
}
if type openssl >/dev/null 2>&1; then
  ( type() { case "$1" in sha256sum) return 1 ;; *) command type "$@" ;; esac; }
    update_m3_sha256_init && [ "$UPDATE_M3_SHA256_PROVIDER" = openssl ] &&
    [ "$(update_m3_sha256 "$MERV_BASE/settings/var_settings.sh")" = 8a7adf72df52f7233efb4c4f2955dd1d6f5fae84db05393430ca708c698f14e5 ]
  ) || fail 'OpenSSL hash fallback'
else
  printf '%s\n' 'SKIP: OpenSSL fallback unavailable on host'
fi
# Verify the exact approved current file before attempting negative cases.
( update_m3_parent_initialize && [ "$UPDATE_M3_PARENT_INITIALIZED" = 1 ] ) || fail 'approved var settings refused'
rm -rf "$_update_private_dir/parent"
printf 'echo escaped > "%s/escaped-var"\n' "$root" > "$MERV_BASE/settings/unexpected-var.sh"
printf '\n. "$MERV_BASE/settings/unexpected-var.sh"\n' >> "$MERV_BASE/settings/var_settings.sh"
( expect_init_refusal ) || fail 'modified var settings accepted or readiness changed'
[ ! -e "$root/escaped-var" ] || fail 'unapproved var settings executed import'
cp "$repo/settings/var_settings.sh" "$MERV_BASE/settings/var_settings.sh"
rm -rf "$_update_private_dir/parent"
sed '1s/#/X/' "$repo/settings/var_settings.sh" > "$MERV_BASE/settings/var_settings.sh"
[ "$(wc -c < "$repo/settings/var_settings.sh")" = "$(wc -c < "$MERV_BASE/settings/var_settings.sh")" ] || fail 'same-size test setup'
( expect_init_refusal ) || fail 'same-size modified var settings accepted'
cp "$repo/settings/var_settings.sh" "$MERV_BASE/settings/var_settings.sh"
rm -rf "$_update_private_dir/parent"
printf '\n# unknown original\n' >> "$MERV_BASE/settings/var_settings.sh"
( expect_init_refusal ) || fail 'unknown var settings identity accepted'
cp "$repo/settings/var_settings.sh" "$MERV_BASE/settings/var_settings.sh"
rm -rf "$_update_private_dir/parent"
( sha256sum() { return 1; }; expect_init_refusal ) || fail 'failed hash provider accepted'
rm -rf "$_update_private_dir/parent"
( type() { case "$1" in sha256sum|openssl) return 1 ;; *) command type "$@" ;; esac; }; expect_init_refusal ) || fail 'unavailable hash provider accepted'
rm -rf "$_update_private_dir/parent"
for kind in missing symlink directory mismatch; do
  ( cp() {
      /bin/cp "$@" || return 1
      case "$2:$kind" in
        */var_settings.sh:missing) /bin/rm "$2" ;;
        */var_settings.sh:symlink) /bin/rm "$2" && /bin/ln -s "$1" "$2" ;;
        */var_settings.sh:directory) /bin/rm "$2" && /bin/mkdir "$2" ;;
        */var_settings.sh:mismatch) printf '\n# mismatch\n' >> "$2" ;;
      esac
    }
    expect_init_refusal
  ) || fail "private var settings $kind accepted"
  rm -rf "$_update_private_dir/parent"
done
# No marker or pre-existing function may substitute for controlled loading.
( merv_identity_matches() { :; }; update_m3_parent_initialize ) && fail 'preexisting function accepted'
( mv "$MERV_BASE/settings/lib_radio.sh" "$root/radio.saved"; update_m3_parent_initialize ) && fail 'missing initial library accepted'
mv "$root/radio.saved" "$MERV_BASE/settings/lib_radio.sh"
rm -rf "$_update_private_dir/parent"
( mv "$MERV_BASE/settings/lib_radio.sh" "$root/radio.saved"; ln -s "$root/radio.saved" "$MERV_BASE/settings/lib_radio.sh"; update_m3_parent_initialize ) && fail 'initial symlink accepted'
rm "$MERV_BASE/settings/lib_radio.sh"
mv "$root/radio.saved" "$MERV_BASE/settings/lib_radio.sh"
rm -rf "$_update_private_dir/parent"
( mv "$MERV_BASE/settings/lib_radio.sh" "$root/radio.saved"; mkdir "$MERV_BASE/settings/lib_radio.sh"; update_m3_parent_initialize ) && fail 'initial directory accepted'
rmdir "$MERV_BASE/settings/lib_radio.sh"
mv "$root/radio.saved" "$MERV_BASE/settings/lib_radio.sh"
rm -rf "$_update_private_dir/parent"
( cp() { return 1; }; update_m3_parent_initialize ) && fail 'initial copy failure accepted'
rm -rf "$_update_private_dir/parent"
( cmp() { case "$*" in *settings*) return 1 ;; *) /usr/bin/cmp "$@" ;; esac; }; update_m3_parent_initialize ) && fail 'initial verification failure accepted'
rm -rf "$_update_private_dir/parent"
( cp() { /bin/cp "$@" || return 1; printf '\n# changed\n' >> "$1"; }; update_m3_parent_initialize ) && fail 'changed initial source accepted'
cp "$repo/settings/var_settings.sh" "$MERV_BASE/settings/var_settings.sh"
rm -rf "$_update_private_dir/parent"
# An unlisted transitive import cannot fall back to the installed settings.
printf '\n. "$MERV_BASE/settings/unexpected.sh"\n' >> "$MERV_BASE/settings/lib_identity.sh"
printf 'echo escaped > "%s/escaped"\n' "$root" > "$MERV_BASE/settings/unexpected.sh"
( update_m3_parent_initialize ) 2>/dev/null && fail 'unexpected transitive import accepted'
[ ! -e "$root/escaped" ] || fail 'transitive import escaped private closure'
cp "$repo/settings/lib_identity.sh" "$MERV_BASE/settings/lib_identity.sh"
rm -rf "$_update_private_dir/parent"
VAR_SETTINGS_LOADED=1 LIB_JSON_LOADED=1 LIB_IDENTITY_LOADED=1
update_m3_parent_initialize || fail 'controlled initialization failed'
[ "$UPDATE_M3_PARENT_INITIALIZED" = 1 ] || fail 'initialization readiness absent'
[ "$SETTINGS_FILE" = "$MERV_BASE/settings/settings.json" ] || fail 'settings path frozen into private tree'
[ "$FUNCDIR" = "$MERV_BASE/functions" ] || fail 'function path frozen into private tree'
[ "$SETTINGSDIR" = "$MERV_BASE/settings" ] || fail 'settings directory frozen into private tree'
[ "$BOOT_SCRIPT" = "$MERV_BASE/functions/mervlan_boot.sh" ] || fail 'boot path frozen into private tree'
[ "$MERV_SSH_HOSTKEY_PROBE_CMD" = "$MERV_BASE/functions/ssh_hostkey_probe.sh" ] || fail 'probe path frozen into private tree'
[ "$MERV_SSH_TRUST_FILE" = "$root/state/ssh_trust/known_hosts.v1" ] || fail 'trust path frozen into private tree'
type merv_settings_merge_preserved >/dev/null 2>&1 || fail 'inherited marker skipped JSON'
# A marker without its expected function must not be accepted.
( unset -f merv_settings_merge_preserved; update_m3_parent_late_prepare ) && fail 'missing original merge function accepted'
# A preexisting late-loaded marker is not proof of the intended code.
( LIB_NODE_JOBS_LOADED=1; update_m3_parent_late_prepare ) && fail 'unverified node-job marker accepted'
# Copies are exact regular files; missing, symlink and failed-copy cases refuse.
( mv "$MERV_BASE/settings/lib_node_jobs.sh" "$root/node.saved"; update_m3_parent_late_prepare; ) && fail 'missing library accepted'
mv "$root/node.saved" "$MERV_BASE/settings/lib_node_jobs.sh"
rm -f "$TMP_BASE/m3-parent-libs/lib_node_jobs.sh" "$TMP_BASE/m3-parent-libs/mac_shield_snapshot.sh"
rmdir "$TMP_BASE/m3-parent-libs" 2>/dev/null || :
( mv "$MERV_BASE/settings/mac_shield_snapshot.sh" "$root/mac.saved"; ln -s "$root/mac.saved" "$MERV_BASE/settings/mac_shield_snapshot.sh"; update_m3_parent_late_prepare ) && fail 'symlink accepted'
rm "$MERV_BASE/settings/mac_shield_snapshot.sh"
mv "$root/mac.saved" "$MERV_BASE/settings/mac_shield_snapshot.sh"
rm -f "$TMP_BASE/m3-parent-libs/lib_node_jobs.sh" "$TMP_BASE/m3-parent-libs/mac_shield_snapshot.sh"
rmdir "$TMP_BASE/m3-parent-libs" 2>/dev/null || :
( mv "$MERV_BASE/settings/lib_node_jobs.sh" "$root/node.saved"; mkdir "$MERV_BASE/settings/lib_node_jobs.sh"; update_m3_parent_late_prepare ) && fail 'directory accepted'
rmdir "$MERV_BASE/settings/lib_node_jobs.sh"
mv "$root/node.saved" "$MERV_BASE/settings/lib_node_jobs.sh"
rmdir "$TMP_BASE/m3-parent-libs" 2>/dev/null || :
( cp() { return 1; }; update_m3_parent_late_prepare ) && fail 'copy failure accepted'
rmdir "$TMP_BASE/m3-parent-libs" 2>/dev/null || :
( cmp() { return 1; }; update_m3_parent_late_prepare ) && fail 'verification failure accepted'
rm -f "$TMP_BASE/m3-parent-libs/lib_node_jobs.sh" "$TMP_BASE/m3-parent-libs/mac_shield_snapshot.sh"
rmdir "$TMP_BASE/m3-parent-libs" 2>/dev/null || :
( cp() { /bin/cp "$@" || return 1; printf '\n# changed\n' >> "$1"; }; update_m3_parent_late_prepare ) && fail 'changed source accepted'
cp "$repo/settings/lib_node_jobs.sh" "$MERV_BASE/settings/lib_node_jobs.sh"
rm -f "$TMP_BASE/m3-parent-libs/lib_node_jobs.sh" "$TMP_BASE/m3-parent-libs/mac_shield_snapshot.sh"
rmdir "$TMP_BASE/m3-parent-libs" 2>/dev/null || :
MERV_MAC_SNAPSHOT_VERBOSE=7
update_m3_parent_late_prepare || fail 'preparation failed'
[ "$MERV_MAC_SNAPSHOT_VERBOSE" = 7 ] || fail 'snapshot reset existing setting'
[ "$(mnj_parallelism 4)" = 4 ] || fail 'original node implementation'
update_m3_parent_late_prepare && fail 'repeated preparation accepted'
[ "$UPDATE_M3_PARENT_LATE_READY" = 1 ] || fail 'repeat changed readiness'
# Guarded re-sourcing on controller paths must return before assigning readonly markers.
( for file in var_settings.sh lib_identity.sh lib_owner_lock.sh lib_action_lock.sh log_settings.sh lib_json.sh lib_ssh_trust.sh lib_ssh.sh lib_backup_state.sh lib_radio.sh lib_mervqt.sh lib_update_state.sh lib_maintenance_recovery.sh; do
    . "$_update_private_dir/parent/settings/$file" || exit 1
  done
  . "$TMP_BASE/m3-parent-libs/lib_node_jobs.sh"
  . "$TMP_BASE/m3-parent-libs/mac_shield_snapshot.sh"
  merv_identity_matches 0 0 && exit 1
  exit 0
) || fail 'guarded re-source or failure path terminated'
mv "$MERV_BASE" "$root/original"
mkdir -p "$MERV_BASE/settings"
cp "$repo/settings/settings.json" "$MERV_BASE/settings/settings.json"
printf '%s\n' 'mnj_parallelism() { echo replacement; }' > "$MERV_BASE/settings/lib_node_jobs.sh"
printf '%s\n' 'merv_mac_push_db_to_nodes() { echo replacement; }' > "$MERV_BASE/settings/mac_shield_snapshot.sh"
printf '%s\n' 'echo replacement > "$TMP_BASE/replacement-loaded"' > "$MERV_BASE/settings/lib_json.sh"
[ "$(mnj_parallelism 4)" = 4 ] || fail 'replacement node implementation'
type merv_mac_push_db_to_nodes >/dev/null 2>&1 || fail 'snapshot function unavailable'
mnj_effective_parallelism 3 >/dev/null
[ ! -e "$TMP_BASE/replacement-loaded" ] || fail 'replacement JSON loaded'
( unset LIB_JSON_LOADED ) 2>/dev/null && fail 'JSON load guard was mutable'
# Merge real settings data using the already loaded original JSON library.
cp "$repo/settings/settings.json" "$root/old.json"
cp "$repo/settings/settings.json" "$root/new.json"
MERV_NODE_PARALLELISM=''
json_set_section_value General NODE_PARALLELISM 4 "$SETTINGS_FILE" >/dev/null
[ "$(mnj_effective_parallelism)" = 4 ] || fail 'live replacement settings not read'
[ ! -e "$TMP_BASE/replacement-loaded" ] || fail 'node jobs loaded replacement JSON'
json_set_flag AUTO_SYNC_SETTINGS old-state "$root/old.json" >/dev/null
json_set_flag AUTO_SYNC_SETTINGS new-default "$root/new.json" >/dev/null
info() { :; }
warn() { :; }
merge_settings_json "$root/old.json" "$root/new.json" || fail 'original JSON merge failed'
[ "$(json_get_flag AUTO_SYNC_SETTINGS '' "$root/new.json")" = old-state ] || fail 'original JSON merge data'
# Missing original merge must refuse rather than source target code.
unset -f merv_settings_merge_preserved
printf '{}\n' > "$root/old.json"
printf '{}\n' > "$root/new.json"
MERVLAN_UPDATED_TREE_DIR=$MERV_BASE
merge_settings_json "$root/old.json" "$root/new.json" && fail 'target merge import accepted'
[ ! -e "$TMP_BASE/replacement-loaded" ] || fail 'target JSON imported'
printf '%s\n' 'PASS: M3 parent late libraries (partial boundary)'
