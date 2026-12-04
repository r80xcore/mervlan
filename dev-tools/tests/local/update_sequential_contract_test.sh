#!/bin/sh
# Real sequential manager, Repair, Update and cached Recovery on relocated
# roots. Device-facing commands use fixture hooks and a configured NODE model.
set -eu
repo=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd)
root=$(mktemp -d /tmp/mervlan_sequential_fixture.XXXXXX)
cleanup() {
  result=$?
  if [ "$result" -eq 0 ]; then rm -rf "$root"; else printf 'Fixture evidence: %s\n' "$root" >&2; fi
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
fail() { cat "$root/output" "$root/tmp/logs/cli_output.log" >&2; printf 'FAIL: %s\n' "$*" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$*"; }

case "$1" in dash) engine=/bin/dash ;; busybox) engine=$(type -p busybox 2>/dev/null || which busybox) ;; *) exit 2 ;; esac
mkdir -p "$root/bin" "$root/scan-proc" "$root/download/mervlan-candidate" "$root/addons" "$root/tmp/logs" "$root/www" "$root/scripts" "$root/state-tmp"
base=$root/addons/mervlan
state=$root/addons/mervlan_state
backups=$root/addons/mervlan_backups
stage=$root/download/mervlan-candidate
archive=$root/source.tar.gz
sha=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa

# A test shell wraps the private launch boundary for deterministic faults.
case "$1" in
  dash) printf 'exec %s "$@"\n' "$engine" >"$root/exec-body" ;;
  busybox) printf 'exec %s ash "$@"\n' "$engine" >"$root/exec-body" ;;
esac
cat >"$root/bin/sh" <<SH
#!/bin/sh
if [ "\${2:-}" = --start-repaired-update ]; then
  case "\$(cat '$root/fault' 2>/dev/null)" in
    interrupted) kill -TERM "\$PPID"; exit 143 ;;
    changed-updater) printf '# concurrent updater edit\n' >>'$base/functions/update_mervlan.sh' ;;
    changed-owner) printf '# concurrent owner edit\n' >>'$base/settings/lib_owner_lock.sh' ;;
    busy) "$root/hold-owner" '$root' & ;;
  esac
  if [ "\$(cat '$root/fault' 2>/dev/null)" = busy ]; then
    until [ -f '$root/owner-ready' ]; do sleep 0.1; done
  fi
fi
SH
cat "$root/exec-body" >>"$root/bin/sh"
chmod 755 "$root/bin/sh"
cat >"$root/hold-owner" <<'HOLD'
#!/bin/sh
root=$1
MERV_BASE=$root/addons/mervlan
. "$MERV_BASE/settings/lib_owner_lock.sh"
lock=$root/tmp/locks/${3:-mervlan_maintenance}.lock
merv_owner_lock_acquire "$lock" 0 0 fixture || exit 1
: >"$root/owner-ready"
if [ "${2:-}" = wait-log ]; then
  for delay in $(seq 1 100); do
    grep -Eq 'reason=live_owner|Waiting for a verified action owner' "$root/output" 2>/dev/null && break
    sleep 0.05
  done
else
  sleep 6
fi
merv_owner_lock_release "$lock" "$MERV_LOCK_NONCE"
HOLD
chmod 755 "$root/hold-owner"
cat >"$root/bin/curl" <<CURL
#!/bin/sh
out= url=
while [ "\$#" -gt 0 ]; do
  case "\$1" in -o) out=\$2; shift 2 ;; https://*) url=\$1; shift ;; *) shift ;; esac
done
printf '%s\n' "\$url" >>'$root/network'
if [ "\$out" = - ]; then out=/dev/stdout; fi
case "\$url" in
  https://api.github.com/*/commits/heads%2Fexample|https://api.github.com/*/commits/heads%2Fdev|\
  https://api.github.com/*/commits/heads%2Fmain|https://api.github.com/*/commits/tags%2Fv0.53.29)
    printf '%s' '$sha' >"\$out" ;;
  https://codeload.github.com/r80xcore/mervlan/tar.gz/$sha|\
  https://codeload.github.com/r80xcore/mervlan/tar.gz/refs/heads/example|\
  https://codeload.github.com/r80xcore/mervlan/tar.gz/refs/heads/dev|\
  https://codeload.github.com/r80xcore/mervlan/tar.gz/refs/heads/main|\
  https://codeload.github.com/r80xcore/mervlan/tar.gz/refs/tags/v0.53.29)
    cp '$archive' "\$out" ;;
  *) exit 22 ;;
esac
CURL
chmod 755 "$root/bin/curl"
for part in functions settings templates www docs install.sh uninstall.sh mervlan.asp changelog.txt; do
  cp -pR "$repo/$part" "$stage/"
done
# Relocate system paths even in nested shells. No fixture has access to a
# live JFFS path, router command, or network endpoint.
find "$stage" -name '*.sh' -type f -print | while IFS= read -r script; do
  sed -i "s|/jffs/addons|$root/addons|g; s|/jffs/scripts|$root/scripts|g;
    s|/tmp/mervlan_tmp|$root/tmp|g; s|/tmp/mervlan_recovery|$root/state-tmp|g;
    s|/tmp/mervlan-sequential-update|$root/tmp/mervlan-sequential-update|g;
    s|/www/user|$root/www|g; s|/bin/sh|$root/bin/sh|g;
    s|PATH=/sbin:/bin:/usr/sbin:/usr/bin|PATH=$root/bin:/sbin:/bin:/usr/sbin:/usr/bin|g;
    s|MERV_REPAIR_PROC_ROOT:=/proc|MERV_REPAIR_PROC_ROOT:=$root/scan-proc|g;
    s|MERV_REPAIR_TMP_ROOT:=/tmp}|MERV_REPAIR_TMP_ROOT:=$root/tmp}|g" "$script"
done
ln -s /proc/uptime "$root/manager-uptime"
sed -i "s|</proc/uptime|<'$root/manager-uptime'|; /^enter_update_action() {/i\
sleep() { \\
  if [ -L '$root/manager-uptime' ]; then /bin/sleep \"\$@\"; else \\
    IFS='. ' read -r tick rest <'$root/manager-uptime' && \\
      printf '%s.00 0.00\\\\n' \"\$((tick + 30))\" >'$root/manager-uptime'; fi; \\
}" "$stage/functions/update_mervlan_manager.sh"
sed -i "/^    PUBLISHED=/i\    [ \"\$(cat '$root/fault' 2>/dev/null)\" != repair-write ] || return 1" "$stage/functions/update_mervlan_repair.sh"
cat >>"$stage/settings/lib_ssh.sh" <<SSH
merv_node_list() { printf '%s\n' '1 192.0.2.1'; }
ssh_keys_effectively_installed() { return 0; }
merv_ssh_preflight_settings_file() { return 0; }
merv_ssh_preflight_configured_nodes() { return 0; }
merv_ssh_preflight_node_lines() { return 0; }
merv_ssh_exec() {
  case "\$3" in
    *'mervlan_boot.sh report') printf '%s\n' 'REPORT boot=0 event=active cron=absent addon=node-on is_node=yes' ;;
    *) return 1 ;;
  esac
}
SSH
cat >>"$stage/settings/lib_mervqt.sh" <<DHCP
merv_dhcp_hold_status() { printf '%s\n' 'desired=clear' 'observed=clear' 'pending_recovery=no'; }
merv_dhcp_hold_release() { return 0; }
merv_dhcp_hold_rules_absent() { return 0; }
DHCP
cat >"$stage/functions/mervlan_boot.sh" <<BOOT
#!/bin/sh
case "\$1:\${MERV_SKIP_NODE_SYNC:-0}" in
  disable:1) printf '%s\n' disable-main >>'$root/trace' ;;
  setupdisable:1) grep -qx disable-main '$root/trace' || exit 1; printf '%s\n' teardown-previous >>'$root/trace' ;;
  setupenable:1) printf '%s\n' setup-main >>'$root/trace' ;;
  report:*)
    if grep -qx setup-main '$root/trace'; then
      printf '%s\n' main-verified >>'$root/trace'
      printf '%s\n' 'REPORT boot=0 event=active cron=absent addon=active is_node=no'
    else
      printf '%s\n' 'REPORT boot=0 event=custom cron=absent addon=missing is_node=no'
    fi ;;
  disable:0) printf '%s\n' boot-node >>'$root/trace' ;;
  *) exit 1 ;;
esac
BOOT
cat >"$stage/functions/sync_nodes.sh" <<NODE
#!/bin/sh
grep -qx main-verified '$root/trace' || exit 1
printf '%s\n' sync-node >>'$root/trace'
NODE
cat >"$stage/install.sh" <<INSTALL
#!/bin/sh
if [ -f '$root/fail-install-once' ]; then rm '$root/fail-install-once'; exit 1; fi
exit 0
INSTALL
for script in uninstall.sh functions/hw_probe.sh; do printf '#!/bin/sh\nexit 0\n' >"$stage/$script"; done
# Witness the actual Update entry including the clean environment and
# staged source selection. A distinct old updater cannot print this record.
sed -i "/^# MerVLAN sequential Update contract: 1$/a printf '%s\\\\n' target-updater >>'$root/trace'" "$stage/functions/update_mervlan.sh"
while read -r mode path; do
  case "$mode" in 0644|0755) chmod "$mode" "$stage/$path" ;; esac
done <"$stage/functions/update_mervlan_repair.manifest"
chmod 755 "$stage/functions/update_mervlan_manager.sh"
mkdir -p "$stage/dev-tools/tests/router" "$stage/dev-tools/safety" "$stage/dev-tools/tests/local"
for tool in tests/router/mervlan_selftest.sh safety/mervlan_live_test_guard.sh tests/router/unapproved.sh; do
  printf '#!/bin/sh\nexit 0\n' >"$stage/dev-tools/$tool"
  chmod 755 "$stage/dev-tools/$tool"
done
printf '%s\n' host-only >"$stage/dev-tools/tests/local/unapproved.txt"
printf '%s\n' target-only >"$stage/www/fixture-generation"
tar -czf "$archive" -C "$root/download" mervlan-candidate
prepare() {
  rm -rf "$base" "$backups" "$state" "$root/tmp/locks"
  mkdir -p "$base" "$backups" "$state" "$root/tmp/locks"
  mkdir -m 700 "$state/ssh_trust"
  (umask 077; printf '%s\n' MERV_SSH_TRUST_V1 >"$state/ssh_trust/known_hosts.v1"
    printf 'version\tnode_id\tslot\tmac\thost\tport\talgorithm\tpublic_key_b64\tfingerprint_sha256\tcreated_epoch\tupdated_epoch\n' >>"$state/ssh_trust/known_hosts.v1")
  cp -pR "$stage"/. "$base/"
  rm -rf "$base/dev-tools"
  rm "$base/www/fixture-generation"
  : >"$root/trace"; : >"$root/network"; : >"$root/output"
  rm -f "$root/fault" "$root/owner-ready"
  printf '%s\n' preexisting-log >"$root/tmp/logs/cli_output.log"
}
run_update() {
  PATH="$root/bin:/usr/bin:/bin" "$root/bin/sh" "$base/functions/update_mervlan.sh" "$@" >"$root/output" 2>&1
}
run_manager() {
  PATH="$root/bin:/usr/bin:/bin" "$root/bin/sh" "$base/functions/update_mervlan_manager.sh" "$@" >"$root/output" 2>&1
}
start_action_holder() {
  "$root/hold-owner" "$root" wait-log mervlan_action &
  holder=$!
  for delay in $(seq 1 100); do
    [ ! -f "$root/owner-ready" ] || return 0
    sleep 0.05
  done
  fail 'fixture action owner did not publish'
}
assert_locks_clear() {
  for lock in mervlan_action mervlan_maintenance mervlan_manager; do
    [ ! -e "$root/tmp/locks/$lock.lock" ] || fail "stale $lock"
  done
}
prepare
run_update local "$archive" --repair=off || fail OFF
grep -qx target-updater "$root/trace" && [ -f "$base/www/fixture-generation" ] ||
  fail 'OFF did not run ordinary Update'
! grep -q 'standalone Repair admitted' "$root/output" || fail 'OFF invoked Repair'
assert_locks_clear
pass 'OFF ordinary local Update and configured NODE settlement'
set -- "$backups"/mervlan.backup.*.tar.gz
[ "$#" -eq 1 ] || fail 'ordinary backup missing'
PATH="$root/bin:/usr/bin:/bin" "$root/bin/sh" "$backups/recover.sh" restore "${1##*/}" yes >"$root/output" 2>&1 ||
  fail 'cached ordinary Recovery could not restore the automatic backup'
[ ! -e "$base/www/fixture-generation" ] || fail 'cached Recovery restored the wrong generation'
pass 'cached ordinary Recovery restores the actual automatic backup'

prepare
printf '\n# older owner code\n' >>"$base/settings/lib_owner_lock.sh"
sed -i 's/target-updater/old-updater/' "$base/functions/update_mervlan.sh"
printf '%s\n' old-cache >"$backups/update_state.sh"
start_action_holder
run_update update refs/heads/example --logs=clear --repair=adaptive || fail Adaptive
wait "$holder"
grep -q 'Waiting for a verified action owner' "$root/output" || fail 'Adaptive did not exercise Manager entry contention'
grep -q 'replaced=2 ' "$root/output" || fail 'Adaptive did not repair the updater and owner'
grep -qx old-updater "$root/trace" && grep -qx target-updater "$root/trace" || fail 'fresh target updater did not run'
grep -qx teardown-previous "$root/trace" && grep -qx sync-node "$root/trace" || fail 'runtime settlement'
[ "$(wc -l <"$root/network")" -eq 3 ] &&
  [ "$(grep -c "/tar.gz/$sha$" "$root/network")" -eq 2 ] || fail 'remote source was not pinned'
grep -q 'standalone Repair admitted' "$root/tmp/logs/cli_output.log" &&
  ! grep -q preexisting-log "$root/tmp/logs/cli_output.log" || fail 'clear policy did not preserve Repair output'
cmp -s "$backups/update_state.sh" "$base/settings/lib_update_state.sh" || fail 'cache not refreshed'
for file in changelog.txt mervlan.asp www/index.html functions/update_mervlan_repair.manifest; do
  [ "$(stat -c %a "$base/$file")" = 644 ] || fail "bad mode $file"
done
assert_locks_clear
pass 'pinned Adaptive waits at Manager entry and runs the repaired updater, preserving logs and modes'

for repair_mode in off adaptive; do
  for selector in dev example main refs/tags/v0.53.29 "$sha" local; do
    prepare
    case "$selector" in
      local)
        run_update local "$archive" "--repair=$repair_mode" || fail "$repair_mode $selector"
        [ ! -s "$root/network" ] || fail 'local archive used the network' ;;
      *)
        MERV_UPDATE_PAYLOAD_REF=refs/heads/env-injected \
          run_update update "$selector" "--repair=$repair_mode" || fail "$repair_mode $selector"
        case "$repair_mode:$selector" in
          off:refs/*|off:"$sha") printf '%s\n' "https://codeload.github.com/r80xcore/mervlan/tar.gz/$selector" ;;
          off:*) printf '%s\n' "https://codeload.github.com/r80xcore/mervlan/tar.gz/refs/heads/$selector" ;;
          adaptive:*)
            case "$selector" in
              "$sha") ;;
              refs/tags/*) printf '%s\n' "https://api.github.com/repos/r80xcore/mervlan/commits/tags%2F${selector##*/}" ;;
              *) printf '%s\n' "https://api.github.com/repos/r80xcore/mervlan/commits/heads%2F$selector" ;;
            esac
            printf '%s\n' "https://codeload.github.com/r80xcore/mervlan/tar.gz/$sha" \
              "https://codeload.github.com/r80xcore/mervlan/tar.gz/$sha" ;;
        esac >"$root/expected-network"
        cmp -s "$root/expected-network" "$root/network" || fail "$repair_mode $selector fetched the wrong source" ;;
    esac
    case "$selector" in
      dev|example|local)
        for tool in tests/router/mervlan_selftest.sh safety/mervlan_live_test_guard.sh; do
          [ -x "$base/dev-tools/$tool" ] &&
            cmp -s "$base/dev-tools/$tool" "$stage/dev-tools/$tool" || fail "$repair_mode $selector lost $tool"
        done
        [ "$(find "$base/dev-tools" -type f | wc -l)" -eq 2 ] || fail "$repair_mode $selector installed unapproved tools" ;;
      *) [ ! -e "$base/dev-tools" ] || fail "$repair_mode $selector installed development tools" ;;
    esac
    assert_locks_clear
    pass "$repair_mode $selector source and payload"
  done
done

prepare
printf '#!/bin/sh\nexit 91\n' >"$base/functions/update_mervlan.sh"
start_action_holder
run_manager local "$archive" --repair=full || fail Full
wait "$holder"
grep -q 'Waiting for a verified action owner' "$root/output" || fail 'Full did not exercise Manager entry contention'
grep -q 'replaced=58 ' "$root/output" && [ ! -s "$root/network" ] &&
  grep -qx target-updater "$root/trace" || fail 'Full did not repair the broken updater from the offline archive'
assert_locks_clear
pass 'Full waits at Manager entry and uses the frozen offline archive'

action="$root/tmp/locks/mervlan_action.lock"
assert_manager_refusal() {
  if [ -f "$root/original-action" ]; then
    cmp -s "$root/original-action" "$action/owner" || fail 'Manager changed the existing owner'
  else
    [ -d "$action" ] && [ -z "$(ls -A "$action")" ] || fail 'Manager altered the incomplete claim'
  fi
  [ -z "$(find "$root/tmp/locks" -mindepth 1 -maxdepth 1 ! -name mervlan_action.lock -print)" ] &&
    [ -z "$(find "$root/tmp" -maxdepth 1 -name 'mervlan-sequential-update.*' -print)" ] &&
    [ -z "$(ls -A "$backups")" ] && [ ! -e "$state/update.journal" ] &&
    [ ! -s "$root/trace" ] && [ ! -s "$root/network" ] &&
    diff -qr "$root/before-manager-entry" "$base" || fail 'Manager refusal changed owner or installed state, or started a worker'
}
prepare
cp -pR "$base" "$root/before-manager-entry"
(
  export MERV_BASE="$base"
  . "$base/settings/lib_action_lock.sh"
  merv_action_lock_enter "$action" || fail 'could not claim fixture action owner'
  cp "$action/owner" "$root/original-action"
  # Accelerate only the Manager's fixture clock and keep the live owner in
  # this shell until the timed-out child has returned.
  rm "$root/manager-uptime"
  printf '100.00 0.00\n' >"$root/manager-uptime"
  if run_manager local "$archive" --repair=adaptive; then fail 'persistent Manager owner admitted'; fi
  grep -q 'Timed out waiting for the action owner after 120 seconds' "$root/output" || fail 'Manager missed the bounded timeout'
  assert_manager_refusal
  rm "$root/manager-uptime"
  ln -s /proc/uptime "$root/manager-uptime"
  merv_action_lock_export_child_context || fail 'could not export fixture action parent'
  if MERV_ACTION_LOCK_PARENT_NONCE=wrong run_manager local "$archive" --repair=adaptive; then fail 'invalid Manager parent admitted'; fi
  ! grep -q 'Waiting for a verified action owner' "$root/output" || fail 'Manager waited with an invalid parent'
  assert_manager_refusal
  run_manager local "$archive" --repair=adaptive || fail 'authenticated Manager parent could not run Repair and Update'
  cmp -s "$root/original-action" "$action/owner" &&
    grep -qx target-updater "$root/trace" && [ -f "$base/www/fixture-generation" ] ||
    fail 'Manager altered the authenticated parent or skipped Update'
  merv_action_lock_leave "$action" || fail 'fixture action parent cleanup'
)
assert_locks_clear
pass 'Manager times out without taking a persistent owner and preserves an authenticated parent'

prepare
mkdir "$action"
rm "$root/original-action"
for owner in incomplete malformed; do
  if [ "$owner" = malformed ]; then
    printf 'pid=bad\n' >"$action/owner"
    cp "$action/owner" "$root/original-action"
  fi
  if run_manager local "$archive" --repair=full; then fail "$owner Manager owner admitted"; fi
  ! grep -q 'Waiting for a verified action owner' "$root/output" || fail "Manager waited on $owner ownership"
  assert_manager_refusal
done
pass 'Manager refuses incomplete and malformed ownership without waiting'

prepare
"$root/hold-owner" "$root" wait-log &
holder=$!
until [ -f "$root/owner-ready" ]; do sleep 0.1; done
PATH="$root/bin:/usr/bin:/bin" "$root/bin/sh" "$base/functions/update_mervlan_repair.sh" local "$archive" >"$root/output" 2>&1 ||
  fail 'standalone Repair did not wait for a recognized transient maintenance owner'
wait "$holder"
grep -q 'reason=live_owner' "$root/output" || fail 'contention did not exercise the bounded wait'
assert_locks_clear
pass 'standalone Repair waits for a verified live owner and then acquires normally'

prepare
mkdir "$root/tmp/locks/mervlan_maintenance.lock"
printf 'invalid\n' >"$root/tmp/locks/mervlan_maintenance.lock/owner"
if PATH="$root/bin:/usr/bin:/bin" "$root/bin/sh" "$base/functions/update_mervlan_repair.sh" \
  local "$archive" >"$root/output" 2>&1; then fail 'malformed owner admitted'; fi
[ "$(grep -c 'reason=owner_record_invalid' "$root/output")" -eq 1 ] &&
  grep -qx invalid "$root/tmp/locks/mervlan_maintenance.lock/owner" || fail 'malformed owner was retried or replaced'
pass 'standalone Repair refuses malformed ownership without retry'

prepare
printf '# prior contents\n' >>"$base/changelog.txt"
cp "$base/changelog.txt" "$root/before-repair"
printf 'repair-write\n' >"$root/fault"
if run_update local "$archive" --repair=adaptive; then fail 'injected Repair failure succeeded'; fi
cmp -s "$root/before-repair" "$base/changelog.txt" &&
  grep -q 'all manifest targets match original' "$root/output" || fail 'Repair did not restore its own checkpoint'
[ ! -e "$state/update.journal" ] || fail 'Update started after failed Repair'
assert_locks_clear
pass 'Repair publication failure restores its own checkpoint and prevents Update'

set -- "$backups"/mervlan.repair.*
[ "$#" -eq 1 ] && grep -qx state=rolled-back "$1/journal" || fail 'missing rolled-back Repair backup'
previous=$1
rm "$root/fault"
run_update local "$archive" --repair=adaptive || fail 'sequential retention after rollback'
[ ! -e "$previous" ] || fail 'sequential retention kept a verified rollback'
set -- "$backups"/mervlan.repair.*
[ "$#" -eq 1 ] && grep -qx state=committed "$1/journal" || fail 'missing first sequential commit'
previous=$1
set -- "$backups"/mervlan.backup.*.tar.gz
[ "$#" -eq 1 ] && [ -f "$1" ] || fail 'missing ordinary Update archive after Repair'
ordinary=$1
printf '# second sequential repair\n' >>"$base/changelog.txt"
: >"$root/trace"
run_update local "$archive" --repair=adaptive || fail 'sequential retention after commit'
[ ! -e "$previous" ] && [ -f "$ordinary" ] || fail 'sequential retention deleted the wrong backup'
set -- "$backups"/mervlan.repair.*
[ "$#" -eq 1 ] && grep -qx state=committed "$1/journal" || fail 'missing latest sequential commit'
previous=$1
: >"$root/trace"
run_update local "$archive" --repair=adaptive || fail 'sequential no-op with a committed backup'
grep -q 'replaced=0 verified no-op' "$root/output" || fail 'sequential no-op unexpectedly published'
set -- "$backups"/mervlan.repair.*
[ "$#" -eq 1 ] && [ "$1" = "$previous" ] && [ -f "$ordinary" ] || fail 'sequential no-op changed retained backups'
assert_locks_clear
pass 'sequential retention prunes verified rollback and prior commit and preserves the latest commit, ordinary archive, and no-op'

for fault in changed-updater changed-owner interrupted busy; do
  prepare
  if [ "$fault" = interrupted ]; then printf '# to be repaired\n' >>"$base/changelog.txt"; fi
  printf '%s\n' "$fault" >"$root/fault"
  if run_update local "$archive" --repair=adaptive; then fail "unexpected success $fault"; fi
  grep -q '] SUCCESS ' "$root/output" || fail "Repair did not settle before $fault"
  [ "$(grep -c '^target-updater$' "$root/trace")" -eq 1 ] && [ ! -e "$state/update.journal" ] ||
    fail "Update started after $fault"
  if [ "$fault" = busy ]; then
    timeout 10 sh -c 'while [ -d "$1" ]; do sleep 1; done' fixture "$root/tmp/locks/mervlan_maintenance.lock" || fail 'competing owner was not released'
  fi
  if [ "$fault" = interrupted ]; then
    cmp -s "$base/changelog.txt" "$stage/changelog.txt" || fail 'interruption lost committed Repair'
    set -- "$backups"/mervlan.repair.*
    grep -qx 'state=committed' "$1/journal" || fail 'Repair did not durably commit before interruption'
    sed '/^mkdir -p .*logs/,$d' "$base/functions/mervlan_boot_wrap.sh" >"$root/boot-fence"
    "$root/bin/sh" "$root/boot-fence" || fail 'committed Repair blocked normal boot'
    if "$root/bin/sh" "$1/recover.sh" recover "${1##*/}" >"$root/output" 2>&1; then
      fail 'committed Repair unexpectedly offered a restore operation'
    fi
    grep -q 'committed repair is not eligible for rollback' "$root/output" || fail 'wrong committed Repair diagnosis'
  fi
  assert_locks_clear
  pass "handoff refused after $fault"
done

prepare
printf '\n# different previous runtime\n' >>"$base/functions/mervlan_boot.sh"
if run_update local "$archive" --repair=adaptive; then fail 'incompatible previous runtime admitted'; fi
grep -q 'runtime contract differs: functions/mervlan_boot.sh' "$root/output" || fail 'runtime refusal diagnostic'
[ ! -e "$state/update.journal" ] || fail 'Update started on incompatible runtime'
pass 'incompatible previous runtime stopped before publication'

prepare
mkdir "$backups/mervlan.repair.unresolved"
if run_update local "$archive" --repair=adaptive; then fail 'unresolved Repair admitted'; fi
[ ! -e "$state/update.journal" ] || fail 'Update started with unresolved Repair'
pass 'unresolved Repair blocks the combined request'

prepare
mkdir "$state/target-runtime.started"
printf 'format=2\n' >"$state/update.journal"
printf 'transaction-bound-reader\n' >"$backups/update_state.sh"
if run_update local "$archive" --repair=off; then fail 'M3 migration admitted'; fi
grep -qx transaction-bound-reader "$backups/update_state.sh" && [ -d "$state/target-runtime.started" ] ||
  fail 'M3 recovery evidence changed'
pass 'unresolved M3 state refuses migration and keeps its bound cache'

prepare
ln -s "$root/state-tmp" "$backups/update_state.sh"
if run_update local "$archive" --repair=adaptive; then fail 'unsafe cache destination admitted'; fi
[ -L "$backups/update_state.sh" ] && [ ! -e "$state/update.journal" ] || fail 'unsafe cache changed'
pass 'unsafe cache destination stops Update after settled Repair'

prepare
: >"$root/fail-install-once"
if run_update local "$archive" --repair=adaptive; then fail 'injected Update failure succeeded'; fi
grep -q 'backup restored' "$root/tmp/logs/cli_output.log" || fail 'ordinary rollback did not complete'
[ ! -e "$base/www/fixture-generation" ] && [ ! -e "$state/update.journal" ] || fail 'wrong rollback generation'
assert_locks_clear
pass 'failed ordinary activation restores its own starting tree'

prepare
git -C "$repo" show 32241db8231dba9ab25eeb4b97225ba21112d7c0:functions/update_mervlan.sh |
  sed "s|/jffs/addons|$root/addons|g; s|/tmp/mervlan_tmp|$root/tmp|g;
    s|/bin/sh|$root/bin/sh|g; s|/www/user|$root/www|g" >"$base/functions/update_mervlan.sh"
rm "$base/functions/update_mervlan_manager.sh"
run_update local "$archive" || fail 'native RC3 ordinary migration'
cmp -s "$base/functions/update_mervlan_manager.sh" "$stage/functions/update_mervlan_manager.sh" &&
  cmp -s "$backups/update_state.sh" "$base/settings/lib_update_state.sh" || fail 'migration missed the manager or cached reader'
assert_locks_clear
pass 'native 0.113 ordinary migration installs the manager and refreshes the settled cache'
