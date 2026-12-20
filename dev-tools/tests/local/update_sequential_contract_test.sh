#!/bin/sh
# GROUP=UPDATE REPAIR RECOVERY CORE NODES
# COLLISION=0
# PRIORITY=1
# Real sequential manager, Repair, Update and cached Recovery on relocated
# roots. Device-facing commands use fixture hooks and a configured NODE model.
set -eu
repo=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd)
# Keep the evidence tree outside disposable queue scratch on failure.
if [ -n "${MERVLAN_TEST_TMPDIR:-}" ]; then export TMPDIR="$MERVLAN_TEST_TMPDIR"; fi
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
    dispatch-term) kill -TERM "\$MERV_ACTION_LOCK_PARENT_PID"; exit 143 ;;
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
# Faults instrument the relocated fixture only. Count calls into the real Clear.
sed -i -e 's/^log_clear_all() {/fixture_log_clear_all() {/' -e 's/^info() /fixture_info() /' "$stage/settings/log_settings.sh"
cat >>"$stage/settings/log_settings.sh" <<LOG
log_clear_all() {
  printf '%s\n' clear >>'$root/clears'
  if [ "\$(cat '$root/fault' 2>/dev/null)" = log-clear ]; then
    : >'$root/tmp/logs/cli_output.log'
    return 1
  fi
  fixture_log_clear_all
}
info() {
  fixture_info "\$@"
  case "\$(cat '$root/fault' 2>/dev/null):\$*" in
    capture-interrupt:*'Update node preflight passed'*) kill -TERM "\$\$" ;;
  esac
}
LOG
cat >"$root/rotate-hook" <<HOOK
  if [ "\$(cat '$root/fault' 2>/dev/null)" = log-rotate ]; then
    ln "\$REPAIR_CLI_LOG" '$root/cli.old' &&
      printf '%s\n' sample1 sample2 sample3 >>"\$REPAIR_CLI_LOG" &&
      (
        LOG_MAX_LINES=2
        . "\$STAGE/settings/log_settings.sh" &&
        _log_trim_file "\$REPAIR_CLI_LOG"
      ) || return 1
  fi
HOOK
cat >"$root/overflow-hook" <<HOOK
  if [ "\$(cat '$root/fault' 2>/dev/null)" = repair-log-overflow ] && [ -n "\$REPAIR_LOG_PREFIX" ]; then
    status TEST "\$(printf '%65536s' '')"
  fi
HOOK
awk -v rotate="$root/rotate-hook" -v overflow="$root/overflow-hook" -v fault="$root/fault" '
  function insert(path, line) {
    while ((getline line < path) > 0) print line
    close(path)
  }
  /^  status SELECT / { insert(rotate) }
  /^  status PREFLIGHT / { insert(overflow) }
  /^  status SUCCESS "files=[^ ]+ backup=/ {
    print "  if [ \"$(cat " fault " 2>/dev/null)\" = repair-late-sink ]; then"
    print "    mv \"$REPAIR_VLAN_LOG\" \"$REPAIR_VLAN_LOG.saved\" && mkdir \"$REPAIR_VLAN_LOG\" || return 1"
    print "  fi"
    print
    print "  if [ -f \"$REPAIR_VLAN_LOG.saved\" ]; then"
    print "    rmdir \"$REPAIR_VLAN_LOG\" && mv \"$REPAIR_VLAN_LOG.saved\" \"$REPAIR_VLAN_LOG\" || return 1"
    print "  fi"
    next
  }
  { print }
' "$stage/functions/update_mervlan_repair.sh" >"$root/repair-with-hooks"
cat "$root/repair-with-hooks" >"$stage/functions/update_mervlan_repair.sh"
# Faults enter only at the ordinary Update overlay, after the backup and
# target payload are staged. Keep both production assembly functions intact.
cat >"$root/overlay-hook" <<HOOK
case "\$(cat '$root/fault' 2>/dev/null)" in
  settings-merge) merv_settings_merge_preserved() { return 1; } ;;
  unsafe-path) BACKUP_LIST=../escape ;;
  unsafe-link)
    rm "\$MERVLAN_UPDATED_TREE_DIR/.ssh/vlan_manager" &&
      ln -s '$root/preservation-sentinel' "\$MERVLAN_UPDATED_TREE_DIR/.ssh/vlan_manager" &&
      : >'$root/unsafe-link-injected'
    ;;
  user-copy)
    cp() {
      case "\${1:-}:\${2:-}:\${3:-}" in
        -p:"\$BACKUP_DIR/.ssh/vlan_manager":"\$MERVLAN_UPDATED_TREE_DIR/.ssh/vlan_manager")
          : >'$root/user-copy-injected'
          return 1 ;;
      esac
      command cp "\$@"
    }
    ;;
esac
HOOK
sed -i "/^info -c cli,vlan \"Restoring preserved files and merging settings\"$/r $root/overlay-hook" \
  "$stage/functions/update_mervlan.sh"
printf '#!/bin/sh\nexit 0\n' >"$root/bin/logger"
chmod 755 "$root/bin/logger"
cat >>"$stage/settings/lib_ssh.sh" <<SSH
merv_node_list() { printf '%s\n' '1 192.0.2.1'; }
ssh_keys_effectively_installed() { return 0; }
merv_ssh_preflight_settings_file() {
  if [ "\$(cat '$root/fault' 2>/dev/null)" = target-trust ]; then
    case "\$1" in
      '$root/tmp'/updates.*/updated_tree/settings/settings.json)
        [ -f "\$1" ] && : >'$root/target-trust-checked'
        return 1 ;;
    esac
  fi
  return 0
}
merv_ssh_preflight_configured_nodes() {
  case "\$(cat '$root/fault' 2>/dev/null)" in
    trust)
      MERV_SSH_LAST_REASON=host-key-mismatch
      MERV_SSH_LAST_DETAIL='fixture NODE1 trust mismatch'
      return 1 ;;
    retry)
      if [ ! -f '$root/node-retry' ]; then
        : >'$root/node-retry'
        MERV_SSH_LAST_REASON=unreachable
        return 1
      fi ;;
    update-log-overflow)
      MERV_SSH_LAST_REASON=host-key-mismatch
      MERV_SSH_LAST_DETAIL=\$(printf '%65536s' '')
      return 1 ;;
  esac
  return 0
}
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
if [ -f '$root/check-update-progress' ]; then
  grep -Fq '"phase":"SUCCESS"' '$root/tmp/progress/123456abcdef-repair.json' &&
    grep -Fq '"state":"starting"' '$root/tmp/progress/123456abcdef.json' || exit 1
  printf '%s\n' update-progress-visible >>'$root/trace'
fi
printf '%s\n' sync-node >>'$root/trace'
NODE
{
  printf '#!/bin/sh\n'
  sed -n '/^create_logs() {/,/^}/p' "$repo/install.sh"
} >"$stage/install.sh"
cat >>"$stage/install.sh" <<INSTALL
MODE=\$1 TMP_DIR='$root/tmp'
INSTALL
sed -n '/^INSTALL_LOG_POLICY="reset"$/,+1p' "$repo/install.sh" >>"$stage/install.sh"
cat >>"$stage/install.sh" <<INSTALL
create_logs "\$INSTALL_LOG_POLICY" || exit 1
printf '%s\n' '[hw_probe] -c cli,vlan Fixture hardware milestone' \
  '[hw_probe] -c vlan Fixture VLAN-only hardware detail' \
  '[hw_probe] WARNING: -c vlan Fixture hardware warning' \
  '[hw_probe] ERROR: -c vlan Fixture hardware error'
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
if [ "${2:-}" = replay ]; then
  cat >"$root/replay-faults" <<HOOK
cat() {
  local source=\${1:-}
  if [ "\${source##*/}" = repair-publishing.log ] &&
     [ "\$(command cat '$root/fault' 2>/dev/null)" = repair-replay ]; then
    head -n 1 "\$1"
    return 1
  fi
  command cat "\$@"
}
mv() {
  local target=\${2:-}
  case "\${target##*/}" in
    repair-publishing.log|manager-publishing.log) ;;
    *) command mv "\$@"; return ;;
  esac
  case "\${target##*/}:\$(command cat '$root/fault' 2>/dev/null)" in
    repair-publishing.log:repair-claim) return 1 ;;
    manager-publishing.log:manager-claim)
      printf '%s\n' claim >>'$root/claim-attempts'
      return 1 ;;
    repair-publishing.log:repair-syslog)
      command mv "\$@" &&
        command mv '$root/tmp/logs/vlan_manager.log' '$root/vlan-before-fault' &&
        mkdir '$root/tmp/logs/vlan_manager.log'
      return \$? ;;
  esac
  command mv "\$@"
}
rm() {
  local target=\${2:-}
  if [ "\${target##*/}" = repair-publishing.log ] &&
     [ "\$(command cat '$root/fault' 2>/dev/null)" = repair-cleanup ]; then return 1; fi
  command rm "\$@"
}
logger() { printf '%s\n' "\$*" >>'$root/syslog'; }
HOOK
  for script in "$stage"/functions/update_mervlan_repair.sh "$stage"/functions/update_mervlan_manager.sh; do
    { head -n 1 "$script"; cat "$root/replay-faults"; tail -n +2 "$script"; } >"$root/with-replay-faults"
    cat "$root/with-replay-faults" >"$script"
  done
fi
if [ "${2:-}" = web ]; then
  progress_writer=$stage/settings/lib_progress.sh
  sed -i 's/^merv_progress_phase() {/fixture_progress_phase() {/; s/^merv_progress_remove() {/fixture_progress_remove() {/' "$progress_writer"
  cat >>"$progress_writer" <<PROGRESS
merv_progress_phase() {
  fixture_progress_phase "\$@" || return 1
  if [ "\$2" = updateref_repair ]; then
    boundary=cleared
    ! grep -Fxq preexisting-vlan '$root/tmp/logs/vlan_manager.log' || boundary=history
    parent_state=invalid
    ! grep -Fq '"state":"starting"' '$root/tmp/progress/'"\${1%-repair}.json" || parent_state=starting
    printf '%s|%s|%s|%s\n' "\$4" "\$boundary" "\$parent_state" "\$5" >>'$root/milestones'
  fi
}
merv_progress_remove() {
  if [ "\$(cat '$root/fault' 2>/dev/null)" = retire-failure ]; then
    printf '%s\n' "\$1" >>'$root/retire-attempt'
    return 1
  fi
  fixture_progress_remove "\$@"
}
PROGRESS
fi
# Deliberately bundle files which must not leak into an installation whose
# original files were absent.
mkdir -p "$stage/tmp" "$stage/.ssh"
for file in tmp/mac_shield.db .ssh/vlan_manager .ssh/vlan_manager.pub; do
  printf '%s\n' bundled-fixture >"$stage/$file"
done
sed -i '/^  "General": {/a\    "FIXTURE_TARGET_DEFAULT": "kept",' "$stage/settings/settings.json"
tar -czf "$archive" -C "$root/download" mervlan-candidate
prepare() {
  rm -rf "$base" "$backups" "$state" "$root/tmp/locks"
  mkdir -p "$base" "$backups" "$state" "$root/tmp/locks" "$root/tmp/logs/node_workers"
  mkdir -m 700 "$state/ssh_trust"
  (umask 077; printf '%s\n' MERV_SSH_TRUST_V1 >"$state/ssh_trust/known_hosts.v1"
    printf 'version\tnode_id\tslot\tmac\thost\tport\talgorithm\tpublic_key_b64\tfingerprint_sha256\tcreated_epoch\tupdated_epoch\n' >>"$state/ssh_trust/known_hosts.v1")
  cp -pR "$stage"/. "$base/"
  rm -rf "$base/dev-tools"
  rm "$base/www/fixture-generation" "$base/tmp/mac_shield.db" \
    "$base/.ssh/vlan_manager" "$base/.ssh/vlan_manager.pub"
  : >"$root/trace"; : >"$root/network"; : >"$root/output"
  rm -f "$root/fault" "$root/owner-ready" "$root/node-retry" "$root/cli.old"
  : >"$root/clears"
  rm -f "$root/tmp/logs/cli_output.log" "$root/tmp/logs/vlan_manager.log"
  printf '%s\n' preexisting-vlan >"$root/tmp/logs/vlan_manager.log"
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
if [ "${2:-}" = web ]; then
  run_dispatch() {
    TMPDIR="$root/tmp" MERV_BASE="$base" PATH="$root/bin:/usr/bin:/bin" \
      "$root/bin/sh" "$base/functions/service-event-handler.sh" "$1" >>"$root/output" 2>&1
  }
  prepare
  : >"$root/check-update-progress"
  "$root/hold-owner" "$root" wait-log &
  holder=$!
  for delay in $(seq 1 100); do
    [ ! -f "$root/owner-ready" ] || break
    sleep 0.05
  done
  [ -f "$root/owner-ready" ] || fail 'maintenance owner did not publish'
  run_dispatch updateref_vlanmgr_fc_123456abcdef_h_6578616d706c65 || fail 'dispatched Full Clear'
  rm "$root/check-update-progress"
  wait "$holder" || fail 'maintenance holder did not settle'
  parent=$root/tmp/progress/123456abcdef.json
  repair_status=$root/tmp/progress/123456abcdef-repair.json
  grep -Fq '"state":"complete"' "$parent" && grep -Fq '"action":"updateref_vlanmgr"' "$parent" ||
    fail 'dispatcher did not publish terminal completion'
  grep -qx update-progress-visible "$root/trace" && [ ! -e "$repair_status" ] ||
    fail 'Repair progress must survive into ordinary Update and retire at settlement'
  for phase in RESOLVE PREFLIGHT DOWNLOAD ARCHIVE STAGING WAIT; do
    grep -q "^$phase|history|starting|" "$root/milestones" || fail "missing pre-clear progress: $phase"
  done
  for phase in ADMISSION BACKUP PUBLISH VERIFY SUCCESS; do
    grep -q "^$phase|cleared|starting|" "$root/milestones" || fail "missing post-clear progress: $phase"
  done
  ! grep -q '|invalid|' "$root/milestones" || fail 'Repair changed the parent record'
  [ "$(wc -l <"$root/clears")" -eq 1 ] || fail 'Clear ran more than once'
  grep -q 'standalone Repair admitted' "$root/tmp/logs/cli_output.log" &&
    grep -q 'Update log policy: preserving existing history' "$root/tmp/logs/vlan_manager.log" || fail 'Update handoff'
  for phase in RESOLVE PREFLIGHT DOWNLOAD ARCHIVE STAGING WAIT BACKUP PUBLISH VERIFY SUCCESS; do
    grep -m1 "^$phase|" "$root/milestones"
  done
  assert_locks_clear
  pass 'Full Repair milestones span Clear, survive into Update, and retire at settlement'

  prepare
  : >"$root/milestones"
  printf '%s\n' retire-failure >"$root/fault"
  run_dispatch updateref_vlanmgr_ak_abcdef123456_h_6578616d706c65 || fail 'dispatched Adaptive Keep'
  grep -Fq '"state":"complete"' "$root/tmp/progress/abcdef123456.json" &&
    grep -Eq '^SELECT\|history\|starting\|Checked [0-9]+ files and selected 0 replacements' "$root/milestones" &&
    grep -Eq '^SUCCESS\|history\|starting\|.*No replacements were needed' "$root/milestones" ||
    fail 'Adaptive no-op milestones or dispatcher completion'
  ! grep -Eq '^(BACKUP|PUBLISH)\|' "$root/milestones" || fail 'Adaptive no-op reported nonexistent replacements'
  [ ! -s "$root/clears" ] || fail 'Keep cleared history'
  unrelated=$root/tmp/progress/abcdef123456-repair.json
  grep -qx abcdef123456-repair "$root/retire-attempt" && grep -Fq '"state":"running"' "$unrelated" ||
    fail 'injected retirement failure was not exercised'
  unrelated_sum=$(cksum <"$unrelated")
  grep -E '^(SELECT|SUCCESS)\|' "$root/milestones"
  assert_locks_clear
  pass 'Adaptive no-op preserves Keep history and succeeds when retirement fails'

  for fault in refusal repair-write dispatch-term; do
    prepare
    : >"$root/milestones"
    printf '%s\n' "$fault" >"$root/fault"
    ref=6578616d706c65 # example
    [ "$fault" != refusal ] || ref=6d697373696e67 # missing
    rc=0
    run_dispatch "updateref_vlanmgr_fk_123456abcdef_h_$ref" || rc=$?
    grep -Fq '"state":"failed"' "$parent" &&
      grep -Fq 'Review the VLAN Manager log and Recovery status.' "$parent" &&
      [ ! -e "$repair_status" ] && [ -s "$root/milestones" ] || fail "$fault did not retire Repair progress"
    case "$fault" in
      refusal) grep -q '^RESOLVE|' "$root/milestones" || fail 'resolver refusal was not exercised' ;;
      repair-write) grep -q '^ROLLBACK|' "$root/milestones" || fail 'Repair failure was not exercised' ;;
      dispatch-term) [ "$rc" -eq 143 ] && grep -Fq 'Update was interrupted.' "$parent" || fail 'dispatcher TERM was not handled' ;;
    esac
    assert_locks_clear
    [ "$(cksum <"$unrelated")" = "$unrelated_sum" ] || fail 'another request lost its advisory record'
    pass "$fault retires only its derived progress"
  done

  prepare
  run_dispatch updateref_vlanmgr_ok_abcdef123456_h_6578616d706c65 || fail 'dispatched OFF'
  grep -Fq '"state":"complete"' "$root/tmp/progress/abcdef123456.json" &&
    [ "$(cksum <"$unrelated")" = "$unrelated_sum" ] || fail 'OFF changed a Repair advisory record'
  pass 'OFF preserves Repair progress even when the token prefix matches'

  inventory=$root/www/mervlan/tmp/results/maintenance_result.json
  previous=$(cksum <"$inventory")
  rm -f "$root/owner-ready"
  "$root/hold-owner" "$root" inventory mervlan_action &
  holder=$!
  for delay in $(seq 1 100); do
    [ ! -f "$root/owner-ready" ] || break
    sleep 0.05
  done
  [ -f "$root/owner-ready" ] || fail 'action owner did not publish'
  run_dispatch backupinventory_vlanmgr_696e762d31 || :
  ack=$root/www/mervlan/tmp/results/actions/inv-1.json
  grep -Fq '"request_token":"inv-1","action":"backupinventory_vlanmgr","status":"busy"' "$ack" ||
    fail 'confirmed inventory refusal acknowledgement was missing'
  [ "$(cksum <"$inventory")" = "$previous" ] || fail 'refusal replaced the shared worker result'
  wait "$holder" || fail 'action holder did not settle'
  run_dispatch backupinventory_vlanmgr_696e762d32 || fail 'inventory retry dispatch'
  grep -Fq '"request_token":"inv-2"' "$inventory" &&
    grep -Fq '"state":"success"' "$inventory" || fail 'retry worker result missing'
  assert_locks_clear
  pass 'dispatcher reports inventory lock refusal and a fresh request can retry'
  exit 0
fi
if [ "${2:-}" = logs ] || [ "${2:-}" = replay ]; then
  cli=$root/tmp/logs/cli_output.log
  vlan=$root/tmp/logs/vlan_manager.log
  history() {
    expected=$1
    [ "$(wc -l <"$root/clears")" -eq "$expected" ] || fail "expected $expected Clear calls"
    if [ "$expected" -eq 0 ]; then
      grep -qx preexisting-log "$cli" && grep -qx preexisting-vlan "$vlan" || fail 'historical sentinels erased'
    else
      if grep -q '^preexisting-' "$cli" "$vlan"; then fail 'historical sentinel survived Clear'; fi
    fi
  }
  ordered() {
    log=$1; shift
    previous=0
    for record do
      current=$(grep -nm1 -F "$record" "$log" | cut -d: -f1)
      [ "$current" -gt "$previous" ] 2>/dev/null || fail "missing or out of order: $record in $log"
      previous=$current
    done
  }
  for mode in off noop adaptive full; do
    for policy in keep clear; do
      if [ "${2:-}" = replay ]; then
        case "$mode:$policy" in noop:clear|adaptive:keep|full:clear) ;; *) continue ;; esac
      fi
      prepare
      repair_mode=$mode
      case "$mode" in
        noop) repair_mode=adaptive ;;
        adaptive) printf '# repair selection\n' >>"$base/changelog.txt" ;;
      esac
      if [ "$mode:$policy" = off:clear ]; then printf '%s\n' retry >"$root/fault"; fi
      MERV_UPDATE_NODE_RETRY_INTERVAL_SEC=1 run_update local "$archive" "--repair=$repair_mode" "--logs=$policy" ||
        fail "$mode $policy"
      if [ "$policy" = clear ]; then history 1; else history 0; fi
      if [ "$mode" = off ]; then
        if [ "$policy" = clear ]; then
          head -n 1 "$vlan" | grep -q 'Existing MerVLAN log history cleared by update policy;' || fail 'ordinary VLAN cutover marker'
          ordered "$vlan" 'Existing MerVLAN log history cleared' 'Update node preflight transient failure' 'Update node preflight passed on attempt 2' 'Using local update archive source' 'MerVLAN update completed successfully'
          ordered "$cli" 'Update node preflight transient failure' 'Update node preflight passed on attempt 2'
        fi
      else
        ordered "$vlan" "Starting $repair_mode Repair and Update" '] PREFLIGHT ' '] DOWNLOAD ' '] ARCHIVE ' '] STAGING ' 'standalone Repair admitted' '] SUCCESS ' 'Update log policy: preserving existing history for the Update phase (including Repair diagnostics)' 'MerVLAN is preparing the Update.' 'MerVLAN update completed successfully'
        grep -Eq '^[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2} \[MerVLAN Update\] Starting ' "$vlan" ||
          fail 'Manager starting record was not timestamped'
        first_status=$(grep -m1 '] PREFLIGHT ' "$root/output")
        printf '%s\n' "$first_status" | grep -Eq '^[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2} \[mervlan-lean\] PREFLIGHT elapsed=' &&
          grep -Fxq "$first_status" "$vlan" || fail 'Repair replay lost its emission timestamp'
        ordered "$cli" 'standalone Repair admitted' '] SUCCESS ' 'Update log policy: preserving existing history'
        if grep -Fq '] PREFLIGHT ' "$cli"; then fail 'Repair resource diagnostics leaked into CLI'; fi
        if [ "$mode" != noop ]; then
          grep -Fq 'persistent manifest backup ready' "$cli" || fail 'Repair backup milestone missing from CLI'
          grep -Fq 'originalBytes=' "$vlan" || fail 'Repair backup details missing from VLAN log'
          if grep -Fq 'originalBytes=' "$cli"; then fail 'Repair backup details leaked into CLI'; fi
        fi
        [ "$(grep -c '] STAGING ' "$vlan")" -eq 1 ] || fail 'Repair prefix was replayed twice'
        if [ "$policy" = clear ]; then
          head -n 1 "$cli" | grep -Eq '^[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2} \[mervlan-lean\] ADMISSION .* standalone Repair admitted' ||
            fail 'timestamped sequential CLI cutover marker'
        fi
        case "$mode" in
          noop) grep -q 'replaced=0 verified no-op' "$vlan" || fail 'wrong Adaptive no-op result' ;;
          adaptive) grep -Eq 'SUCCESS .*replaced=1$' "$vlan" || fail 'wrong Adaptive replacement result' ;;
          full) grep -Eq 'SUCCESS .*replaced=58$' "$vlan" || fail 'wrong Full result' ;;
        esac
      fi
      grep -Fq '[hw_probe] Fixture VLAN-only hardware detail' "$vlan" &&
        ! grep -Fq 'Fixture VLAN-only hardware detail' "$cli" &&
        ! grep -Fq '[hw_probe] -c' "$vlan" &&
        ! grep -Fq '[hw_probe] -c' "$cli" ||
        fail 'installer hardware detail routing'
      for log in "$cli" "$vlan"; do
        grep -Fq '[hw_probe] Fixture hardware milestone' "$log" &&
          grep -Fq '[WARN] Update step [public install]: [hw_probe] Fixture hardware warning' "$log" &&
          grep -Fq '[ERROR] Update step [public install]: [hw_probe] Fixture hardware error' "$log" ||
          fail 'installer hardware milestone or severity lost'
      done
      assert_locks_clear
      pass "log lifecycle $mode $policy through reinstall"
    done
  done

  if [ "${2:-}" = replay ]; then
    for fault in repair-claim repair-replay repair-cleanup repair-syslog manager-claim; do
      prepare
      : >"$root/syslog"
      : >"$root/claim-attempts"
      printf '%s\n' "$fault" >"$root/fault"
      clears=1 copies=1 retained=repair-publishing.log sink=$vlan
      case "$fault" in
        repair-claim)
          reason='Repair log capture failed: could not claim private transcript'
          retained= ;;
        repair-replay) reason='Repair log sink failed while replaying early diagnostics' ;;
        repair-cleanup) reason='Repair log capture failed: could not remove published transcript' ;;
        repair-syslog)
          reason='Repair log sink failed while replaying early diagnostics'
          sink=$root/syslog copies=0 ;;
        manager-claim)
          reason='Update log capture failed: could not claim private diagnostics.'
          clears=0 copies=0 retained=diagnostics ;;
      esac
      if [ "$fault" = manager-claim ]; then
        if run_update update refs/heads/nonexistent --repair=adaptive --logs=clear; then fail "$fault admitted"; fi
        [ "$(wc -l <"$root/claim-attempts")" -eq 1 ] || fail 'Manager retried transcript claim'
      else
        if run_update local "$archive" --repair=adaptive --logs=clear; then fail "$fault admitted"; fi
      fi
      if [ "$fault" = repair-syslog ]; then
        rmdir "$vlan"
        mv "$root/vlan-before-fault" "$vlan"
      fi
      [ "$(grep -Fc "$reason" "$sink")" -eq 1 ] || fail "$fault lost or duplicated the specific reason"
      [ "$(wc -l <"$root/clears")" -eq "$clears" ] || fail "$fault retried Clear"
      [ "$(grep -Fc 'Starting adaptive Repair and Update' "$vlan" || :)" -eq "$copies" ] ||
        fail "$fault lost or duplicated public transcript records"
      evidence=$(sed -n 's/^.*Update diagnostic evidence retained in \(.*\)\.$/\1/p' "$root/output")
      if [ -n "$retained" ]; then
        [ -n "$evidence" ] && grep -Fq 'Starting adaptive Repair and Update' "$evidence/$retained" ||
          fail "$fault lost retained transcript"
      else
        [ -z "$evidence" ] || fail "$fault retained successfully published evidence"
      fi
      if [ "$clears" -eq 0 ]; then history 0; else history 1; fi
      [ ! -e "$state/update.journal" ] || fail "$fault started ordinary Update"
      assert_locks_clear
      pass "diagnostic replay $fault"
    done
    exit 0
  fi

  for fault in trust action capture-interrupt update-log-overflow log-sink log-clear log-helper repair-admission repair-compat repair-resolver repair-launch repair-log-overflow repair-log-sink repair-log-clear log-rotate repair-late-sink standalone; do
    prepare
    runtime_mode=off
    target=local
    argument=$archive
    history_count=0
    expect_rc=1
    printf '%s\n' "$fault" >"$root/fault"
    case "$fault" in
      trust) reason='fixture NODE1 trust mismatch' ;;
      action) start_action_holder; reason='Update quiesce timed out' ;;
      capture-interrupt) expect_rc=143; reason='Update interrupted; stopping safely' ;;
      update-log-overflow) reason='Update log capture failed: early diagnostics exceeded 64 KiB' ;;
      log-helper)
        sed -i 's/^log_clear_all() {/fixture_unavailable_clear() {/' "$base/settings/log_settings.sh"
        reason='shared helper unavailable' ;;
      log-sink|repair-log-sink)
        printf '%s\n' protected >"$root/log-symlink-target"
        ln -s "$root/log-symlink-target" "$root/tmp/logs/foreign.log"
        reason='log sink failed: unsafe managed log symlink'
        [ "$fault" = log-sink ] || runtime_mode=adaptive ;;
      log-clear|repair-log-clear)
        printf '%s\n' log-clear >"$root/fault"
        reason='log clearing failed: log history may be partially cleared'
        history_count=partial
        [ "$fault" = log-clear ] || runtime_mode=adaptive ;;
      repair-admission)
        runtime_mode=adaptive
        mkdir "$root/tmp/locks/mervlan_maintenance.lock"
        printf '%s\n' invalid >"$root/tmp/locks/mervlan_maintenance.lock/owner"
        reason='reason=owner_record_invalid' ;;
      repair-compat)
        runtime_mode=adaptive
        printf '# runtime mismatch\n' >>"$base/functions/mervlan_boot.sh"
        reason='runtime contract differs: functions/mervlan_boot.sh' ;;
      repair-resolver)
        runtime_mode=adaptive target=update argument=refs/heads/nonexistent
        reason='Repair resolver failed: source lookup did not return a valid commit' ;;
      repair-launch)
        runtime_mode=adaptive history_count=1
        printf '%s\n' changed-updater >"$root/fault"
        reason='Repair completed, but the verified inputs or maintenance state changed before Update' ;;
      repair-log-overflow)
        runtime_mode=adaptive
        reason='Repair log capture failed before bootstrap handoff' ;;
      log-rotate)
        run_update local "$archive" --repair=adaptive --logs=clear || fail 'rotation run'
        grep -q 'standalone Repair admitted' "$root/cli.old" || fail 'rotation missed active Repair'
        ! grep -q '] SUCCESS ' "$root/cli.old" || fail 'Repair wrote to the replaced inode'
        ordered "$cli" 'sample3' '] SUCCESS ' 'Update log policy: preserving existing history'
        history 1
        pass 'Repair appends to the new inode after log replacement'
        continue ;;
      repair-late-sink)
        printf '# requires Repair\n' >>"$base/changelog.txt"
        run_update local "$archive" --repair=adaptive --logs=keep || fail 'late sink failure changed committed Repair outcome'
        grep -q 'Repair log sink failed; status recorded on stderr' "$root/output" &&
          grep -q 'state=committed' "$backups"/mervlan.repair.*/journal || fail 'late sink failure obscured commitment'
        ordered "$cli" '] SUCCESS ' 'Update log policy: preserving existing history'
        history 0
        assert_locks_clear
        pass 'late log sink failure preserves Repair commitment and Update handoff'
        continue ;;
      standalone)
        rm "$base/settings/log_settings.sh"
        PATH="$root/bin:/usr/bin:/bin" "$root/bin/sh" "$base/functions/update_mervlan_repair.sh" local "$archive" >"$root/output" 2>&1 ||
          fail 'standalone with unavailable installed logging library'
        grep -q '] SUCCESS ' "$root/output" || fail 'standalone status missing from stderr'
        history 0
        pass 'standalone Repair with unavailable installed logging library'
        continue ;;
    esac
    rc=0
    MERV_UPDATE_QUIESCE_WAIT_SEC=0 run_update "$target" "$argument" "--repair=$runtime_mode" --logs=clear || rc=$?
    [ "$rc" -eq "$expect_rc" ] || fail "$fault exit $rc (expected $expect_rc)"
    case "$fault" in
      action) wait "$holder" ;;
      capture-interrupt)
        ordered "$cli" 'Update node preflight passed' "$reason"
        ordered "$vlan" 'Update node preflight passed' "$reason" ;;
      log-sink|repair-log-sink)
        grep -qx protected "$root/log-symlink-target" || fail 'unsafe log target was modified'
        rm "$root/tmp/logs/foreign.log" ;;
      repair-admission) grep -qx invalid "$root/tmp/locks/mervlan_maintenance.lock/owner" || fail 'owner modified' ;;
    esac
    if [ "$history_count" = partial ]; then
      [ "$(wc -l <"$root/clears")" -eq 1 ] && grep -qx preexisting-vlan "$vlan" ||
        fail 'partial clear retried or erased unaffected history'
    else
      history "$history_count"
    fi
    grep -Fq "$reason" "$vlan" || fail "missing deep diagnostic: $reason"
    [ ! -e "$state/update.journal" ] || fail "$fault left active Update journal"
    pass "log lifecycle fault $fault"
  done
  exit 0
fi

# Each parallel Dash invocation starts from the same pristine archive.
# Direct runs retain the original ordering and all cases.
batch=${2:-all}
case "$batch" in
  all) ;;
  test_dash_ordinary|test_dash_adaptive|test_dash_admission|test_dash_recovery)
    [ "$1" = dash ] || exit 2 ;;
  *) exit 2 ;;
esac
selected() { [ "$batch" = all ] || [ "$batch" = "test_dash_$1" ]; }

if selected ordinary; then
prepare
run_update local "$archive" --repair=off || fail OFF
grep -qx target-updater "$root/trace" && [ -f "$base/www/fixture-generation" ] ||
  fail 'OFF did not run ordinary Update'
! grep -q 'standalone Repair admitted' "$root/output" || fail 'OFF invoked Repair'
assert_locks_clear
pass 'OFF ordinary local Update and configured NODE settlement'
for file in tmp/mac_shield.db .ssh/vlan_manager .ssh/vlan_manager.pub; do
  [ -f "$stage/$file" ] && [ ! -e "$base/$file" ] && [ ! -L "$base/$file" ] ||
    fail "absent original inherited bundled $file"
done
pass 'ordinary Update removes bundled MAC and SSH files when originals are absent'
set -- "$backups"/mervlan.backup.*.tar.gz
[ "$#" -eq 1 ] || fail 'ordinary backup missing'
PATH="$root/bin:/usr/bin:/bin" "$root/bin/sh" "$backups/recover.sh" restore "${1##*/}" yes >"$root/output" 2>&1 ||
  fail 'cached ordinary Recovery could not restore the automatic backup'
[ ! -e "$base/www/fixture-generation" ] || fail 'cached Recovery restored the wrong generation'
pass 'cached ordinary Recovery restores the actual automatic backup'

prepare_overlay() {
  prepare
  sed -i '/FIXTURE_TARGET_DEFAULT/d; s/"NODE_PARALLELISM": "2"/"NODE_PARALLELISM": "3"/' \
    "$base/settings/settings.json"
  printf '%s\n' fixture-private >"$base/.ssh/vlan_manager"
  printf '%s\n' fixture-public >"$base/.ssh/vlan_manager.pub"
  chmod 640 "$base/.ssh/vlan_manager"
  chmod 600 "$base/.ssh/vlan_manager.pub"
}

prepare_overlay
run_update local "$archive" --repair=off || fail 'ordinary Update with preserved user data'
(
  . "$base/settings/lib_json.sh"
  settings=$base/settings/settings.json
  [ "$(json_get_section_value General NODE_PARALLELISM "$settings")" = 3 ] &&
    [ "$(json_get_section_value General FIXTURE_TARGET_DEFAULT "$settings")" = kept ]
) || fail 'settings merge lost an original value or a new target default'
grep -qx fixture-private "$base/.ssh/vlan_manager" &&
  grep -qx fixture-public "$base/.ssh/vlan_manager.pub" &&
  [ "$(stat -c %a "$base/.ssh/vlan_manager")" = 600 ] &&
  [ "$(stat -c %a "$base/.ssh/vlan_manager.pub")" = 644 ] ||
  fail 'SSH key overlay lost contents or required modes'
pass 'ordinary Update preserves user settings and SSH key contents and normalizes key modes'

for fault in settings-merge target-trust unsafe-path unsafe-link user-copy; do
  prepare_overlay
  printf '%s\n' untouched >"$root/preservation-sentinel"
  printf '%s\n' "$fault" >"$root/fault"
  cp -pR "$base" "$root/before-overlay"
  if run_update local "$archive" --repair=off; then fail "unexpected success $fault"; fi
  case "$fault" in
    target-trust)
      [ -f "$root/target-trust-checked" ] || fail 'target settings trust gate was not reached'
      reason='target settings failed complete SSH trust preflight' ;;
    *) reason='Could not safely restore preserved files or merge settings' ;;
  esac
  case "$fault" in
    unsafe-link|user-copy) [ -f "$root/$fault-injected" ] || fail "$fault was not injected" ;;
  esac
  grep -Fq "$reason" "$root/tmp/logs/cli_output.log" &&
    ! grep -Fq 'Preparing validated JFFS activation stage' "$root/tmp/logs/cli_output.log" &&
    [ ! -e "$state/update.journal" ] && diff -qr "$root/before-overlay" "$base" &&
    grep -qx untouched "$root/preservation-sentinel" || fail "wrong pre-activation refusal for $fault"
  assert_locks_clear
  rm -rf "$root/before-overlay"
  pass "ordinary Update refuses before activation on $fault"
done

fi

if selected admission; then
prepare
printf '\n# older owner code\n' >>"$base/settings/lib_owner_lock.sh"
sed -i 's/target-updater/old-updater/' "$base/functions/update_mervlan.sh"
printf '%s\n' old-cache >"$backups/update_state.sh"
start_action_holder
run_update update refs/heads/example --logs=clear --repair=adaptive || fail Adaptive
wait "$holder"
grep -q 'Waiting for a verified action owner' "$root/output" || fail 'Adaptive did not exercise Manager entry contention'
grep -q '] SUCCESS .*replaced=2$' "$root/output" || fail 'Adaptive did not repair the updater and owner'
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

fi
for repair_mode in off adaptive; do
  case "$repair_mode" in
    off) selected ordinary || continue ;;
    adaptive) selected adaptive || continue ;;
  esac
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
    _expect_dev_tools=0
    case "$selector" in
      dev|example) _expect_dev_tools=1 ;;
      local)
        case "$(sed -n '1{s/^[[:space:]]*mervlan[[:space:]]*\(v[^[:space:]]*\).*/\1/p;q;}' "$stage/changelog.txt" | tr -d '\r\n')" in
          v*-dev|v*-dev.*|v*-dev-*) _expect_dev_tools=1 ;;
        esac
        ;;
    esac
    if [ "$_expect_dev_tools" -eq 1 ]; then
      for tool in tests/router/mervlan_selftest.sh safety/mervlan_live_test_guard.sh; do
        [ -x "$base/dev-tools/$tool" ] &&
          cmp -s "$base/dev-tools/$tool" "$stage/dev-tools/$tool" || fail "$repair_mode $selector lost $tool"
      done
      [ "$(find "$base/dev-tools" -type f | wc -l)" -eq 2 ] || fail "$repair_mode $selector installed unapproved tools"
    else
      [ ! -e "$base/dev-tools" ] || fail "$repair_mode $selector installed development tools"
    fi
    assert_locks_clear
    pass "$repair_mode $selector source and payload"
  done
done

if selected admission; then
prepare
printf '#!/bin/sh\nexit 91\n' >"$base/functions/update_mervlan.sh"
start_action_holder
run_manager local "$archive" --repair=full || fail Full
wait "$holder"
grep -q 'Waiting for a verified action owner' "$root/output" || fail 'Full did not exercise Manager entry contention'
grep -q '] SUCCESS .*replaced=58$' "$root/output" && [ ! -s "$root/network" ] &&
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

fi

if selected recovery; then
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
fi

if [ "$batch" != all ]; then printf 'PASS %s\n' "$batch"; fi
