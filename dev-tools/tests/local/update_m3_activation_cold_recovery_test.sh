#!/bin/sh
# Cold Recovery for one already activated host fixture; it consumes that fixture.
set -eu
repo=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd)
engine=${1:-} root=${2:-} controller_locks=${3:-}
interruption=${4:-between}
case "$engine:$interruption" in dash:between|dash:installed|busybox:between|busybox:installed) ;; *) exit 2 ;; esac
[ -d "$root" ] && [ -d "$controller_locks" ] || exit 2
backup=$root/jffs/addons/mervlan_backups
state=$root/state
active=$root/jffs/addons/mervlan
journal=$state/update.journal
quiesce=$state/update.quiesce
original_pid=$(sed -n 's/^owner_pid=//p' "$journal")
tmp_base=$(sed -n 's/^tmp_base=//p' "$journal")
backup_id=$(sed -n 's/^backup_id=//p' "$journal")
forward_stage=$backup/.mervlan.new.$original_pid
forward_old=$backup/.mervlan.old.$original_pid
[ "$(sed -n 's/^state=//p' "$journal")" = activation-started ] &&
  [ "$(sed -n 's/^activation_started=//p' "$journal")" = 1 ] || exit 1
mkdir -p "$root/archive-expected"
if [ -d "$active" ] && [ -d "$forward_old" ] && [ ! -e "$forward_stage" ]; then
  tar -xzf "$backup/$backup_id" -C "$root/archive-expected" original || exit 1
  rm -rf "$root/archive-expected/original/.backup_state"
  if [ -d "$tmp_base/original" ]; then
    diff -r "$tmp_base/original" "$root/archive-expected/original" >/dev/null || exit 1
  fi
  cp -a "$root/archive-expected/original" "$root/expected-original" || exit 1
  find "$active" -type f -exec sha256sum {} \; | LC_ALL=C sort >"$root/r3b-target-inventory"
  find "$root/expected-original" -type f -exec sha256sum {} \; | LC_ALL=C sort >"$root/r3b-archive-inventory"
  cmp -s "$root/r3b-target-inventory" "$root/r3b-archive-inventory" && {
    printf 'fixture target unexpectedly equals the original archive\n' >&2; exit 1;
  }
  sha256sum "$controller_locks/mervlan_maintenance.lock/owner" \
    "$controller_locks/mervlan_action.lock/owner" "$controller_locks/mervlan_manager.lock/owner" \
    >"$root/r3b-controller-owners-before"
  sha256sum "$backup/$backup_id" "$backup/$backup_id.meta" "$backup/recover.sh" \
    "$backup/update_state.sh" "$backup/recovery_state.sh" >"$root/r3b-retained-before"
  find "$backup/mervlan.repair.retained" -type f -exec sha256sum {} \; | LC_ALL=C sort >"$root/r3b-unrelated-before"
  cp -p "$root/trust.before" "$root/r3b-trust-before"
  if [ "$interruption" = between ]; then
    # Model interruption after the first forward rename.
    /bin/mv "$active" "$forward_stage"
  fi
  rm -rf "$tmp_base"
  rm -f "$root/target.tar.gz"
elif [ -e "$active" ] || [ ! -d "$forward_stage" ] || [ ! -d "$forward_old" ] ||
  [ -e "$tmp_base" ] || [ -e "$root/target.tar.gz" ] || [ ! -d "$root/expected-original" ]; then
  exit 1
fi
[ -d "$forward_old" ] &&
  { [ "$interruption" = between ] && [ ! -e "$active" ] && [ -d "$forward_stage" ] ||
    { [ "$interruption" = installed ] && [ -d "$active" ] && [ ! -e "$forward_stage" ]; }; } &&
  [ ! -e "$tmp_base" ] && [ ! -e "$root/target.tar.gz" ] || exit 1

if [ "$engine" = dash ]; then
  recovery_shell=dash
else
  recovery_shell=$root/ash
  ln -sf "$(command -v busybox)" "$recovery_shell"
fi
export R3B_TEST_RECOVERY_SHELL=$recovery_shell

cat >"$root/r3b-cold-runner.sh" <<'COLD_RUNNER'
#!/bin/sh
set -eu
  root=$1 controller_locks=$2 interruption=$3 backup=$root/jffs/addons/mervlan_backups
  state=$root/state active=$root/jffs/addons/mervlan
  forward_stage=$backup/.mervlan.new.$(sed -n "s/^owner_pid=//p" "$state/update.journal")
  forward_old=$backup/.mervlan.old.$(sed -n "s/^owner_pid=//p" "$state/update.journal")
  MERV_STATE_ROOT=$state MERV_UPDATE_JOURNAL=$state/update.journal MERV_UPDATE_QUIESCE_FILE=$state/update.quiesce
  MERVLAN_RECOVERY_BACKUP_ROOT=$backup MERVLAN_RECOVERY_ACTIVE_ROOT=$active
  MERVLAN_RECOVERY_STATE_ROOT=$state MERVLAN_RECOVERY_TMP_ROOT=$root/independent-tmp
  MERVLAN_RECOVERY_LOCK_OVERRIDE=$controller_locks/r3b-independent/mervlan_maintenance.lock
  MERVLAN_MAINTENANCE_LOCK_OVERRIDE=$controller_locks/mervlan_maintenance.lock
  export MERVLAN_RECOVERY_BACKUP_ROOT MERVLAN_RECOVERY_ACTIVE_ROOT MERVLAN_RECOVERY_STATE_ROOT
  export MERVLAN_RECOVERY_TMP_ROOT MERVLAN_RECOVERY_LOCK_OVERRIDE MERVLAN_MAINTENANCE_LOCK_OVERRIDE
  FIXTURE_LOCKDIR=$controller_locks FIXTURE_SHELL=$R3B_TEST_RECOVERY_SHELL
  mkdir -p "$MERVLAN_RECOVERY_TMP_ROOT" "${MERVLAN_RECOVERY_LOCK_OVERRIDE%/*}"
  . "$root/runtime-fixture.sh"
  runtime_fixture_projection_reset "$root" "$root/expected-original" correct user1.asp || exit 1
  printf 'pass\n' >"$root/runtime-fault"
  cp "$state/update.journal" "$root/r3b-interrupted-journal"
  run=$(sed -n 's/^combined_run=//p' "$MERV_UPDATE_JOURNAL")
  workspace=$(sed -n 's/^tmp_base=//p' "$MERV_UPDATE_JOURNAL")
  archive_hash=$(sed -n 's/^archive_sha256=//p' "$MERV_UPDATE_JOURNAL")
  backup_id=$(sed -n 's/^backup_id=//p' "$MERV_UPDATE_JOURNAL")
  backup_hash=$(sed -n 's/^backup_sha256=//p' "$MERV_UPDATE_JOURNAL")
  meta_hash=$(sed -n 's/^backup_meta_sha256=//p' "$MERV_UPDATE_JOURNAL")
  owner_pid=$(sed -n 's/^owner_pid=//p' "$MERV_UPDATE_JOURNAL")
  owner_start=$(sed -n 's/^owner_start=//p' "$MERV_UPDATE_JOURNAL")
  owner_nonce=$(sed -n 's/^owner_nonce=//p' "$MERV_UPDATE_JOURNAL")
  original_binding=$run\|$workspace\|$archive_hash\|$backup_id\|$backup_hash\|$meta_hash\|$owner_pid\|$owner_start\|$owner_nonce
  forward_stage_state=$forward_stage forward_old_state=$forward_old
  order=$root/r3b-retirement-order
  : >"$order"
  mv() {
    /bin/mv "$@" || return $?
    if [ "${3:-}" = "$MERV_UPDATE_JOURNAL" ] && grep -qx "state=reconciled" "$MERV_UPDATE_JOURNAL"; then
      cp -p "$MERV_UPDATE_JOURNAL" "$root/r3b-terminal-journal" || return 1
    fi
    return 0
  }
  rm() {
    case "$1:$2" in
      -rf:"$forward_stage"|-rf:"$forward_old")
        merv_update_combined_read "$MERV_UPDATE_JOURNAL" || return 1
        [ "$MERV_UPDATE_COMBINED_STATE:$MERV_UPDATE_JOURNAL_ACTIVATION:$MERV_UPDATE_COMBINED_BINDING" = \
          "reconciled:1:$original_binding" ] && [ -f "$root/r3b-terminal-journal" ] || return 1
        case "$2" in "$forward_stage") printf "forward-stage\n" >>"$order" ;; "$forward_old") printf "forward-old\n" >>"$order" ;; esac
        ;;
      -f:"$MERVLAN_RECOVERY_BACKUP_ROOT/.mervlan.recovery") printf "marker\n" >>"$order" ;;
      -f:"$MERV_UPDATE_QUIESCE_FILE") printf "quiesce\n" >>"$order" ;;
      -f:"$MERV_UPDATE_JOURNAL") printf "journal\n" >>"$order" ;;
    esac
    /bin/rm "$@"
  }
  backup_id=$(sed -n 's/^backup_id=//p' "$root/r3b-interrupted-journal")
  tar -xzOf "$backup/$backup_id" original/.backup_state/mac/active.db >"$root/r3b-archive-active.db" || exit 1
  expected_active_mac=$(sha256sum "$root/r3b-archive-active.db" | cut -d ' ' -f1) || exit 1
  reject() {
    local wanted=$1 rc=0
    shift
    "$@" >"$root/cli-refusal.log" 2>&1 || rc=$?
    [ "$rc" = "$wanted" ] && [ ! -e "$MERVLAN_RECOVERY_LOCK_OVERRIDE" ] || exit 1
  }
  reject 2 "$FIXTURE_SHELL" "$0" restore-combined
  reject 2 "$FIXTURE_SHELL" "$0" restore-combined yes "$backup_id"
  reject 2 "$FIXTURE_SHELL" "$0" restore-combined no
  reject 1 command env LIB_UPDATE_STATE_LOADED=1 "$FIXTURE_SHELL" "$0" restore-combined yes
  reject 1 "$FIXTURE_SHELL" "$0" restore "$backup_id" yes
  reject 1 "$FIXTURE_SHELL" "$0" retire-target
  cp "$0" "$root/foreign-recover.sh"
  printf '\n# different running executable\n' >>"$root/foreign-recover.sh"
  reject 1 "$FIXTURE_SHELL" "$root/foreign-recover.sh" restore-combined yes
  cp "$backup/update_state.sh" "$root/foreign-reader.sh"
  printf '\n# different cached reader\n' >>"$root/foreign-reader.sh"
  reject 1 command env MERVLAN_RECOVERY_UPDATE_STATE_HELPER="$root/foreign-reader.sh" \
    "$FIXTURE_SHELL" "$0" restore-combined yes
  cmp -s "$root/r3b-interrupted-journal" "$MERV_UPDATE_JOURNAL" || exit 1
  sha256sum -c "$root/r3b-retained-before" >/dev/null || exit 1
  fence="$state/target-runtime.started"
  IFS= read -r boot </proc/sys/kernel/random/boot_id
  mkdir "$fence"
  printf '%s|%s\n' "$boot" "$original_binding" >"$fence/boot"
  reject 1 "$FIXTURE_SHELL" "$0" restore-combined yes
  grep -Fq 'Reboot manually' "$root/cli-refusal.log" || exit 1
  cmp -s "$root/r3b-interrupted-journal" "$MERV_UPDATE_JOURNAL" || exit 1
  [ "$boot" != 00000000-0000-0000-0000-000000000000 ] || exit 1
  printf '%s|%s\n' 00000000-0000-0000-0000-000000000000 "$original_binding" >"$fence/boot"
  set -- restore-combined yes
  . "$0" || exit 1
  merv_update_combined_read "$root/r3b-terminal-journal" || exit 1
  [ "$MERV_UPDATE_COMBINED_STATE:$MERV_UPDATE_JOURNAL_ACTIVATION:$MERV_UPDATE_COMBINED_BINDING" = "reconciled:1:$original_binding" ] || exit 1
  [ ! -e "$forward_stage_state" ] && [ ! -e "$forward_old_state" ] &&
    [ ! -e "$MERVLAN_RECOVERY_BACKUP_ROOT/.mervlan.recovery" ] &&
    [ ! -e "$MERV_UPDATE_QUIESCE_FILE" ] && [ ! -e "$MERV_UPDATE_JOURNAL" ] && [ ! -e "$fence" ] || exit 1
  [ "$(sha256sum "$root/runtime/mac_shield.db" | cut -d ' ' -f1)" = "$expected_active_mac" ] || exit 1
  cmp -s "$root/r3b-trust-before" "$state/ssh_trust/known_hosts.v1" || exit 1
  diff -r "$root/expected-original" "$active" >/dev/null || exit 1
  runtime_fixture_projection_assert "$root" "$root/expected-original" || exit 1
  [ ! -e "$MERVLAN_RECOVERY_LOCK_OVERRIDE" ] && [ -d "$controller_locks/mervlan_maintenance.lock" ] || exit 1
  sha256sum -c "$root/r3b-controller-owners-before" >/dev/null || exit 1
  sha256sum -c "$root/r3b-retained-before" >/dev/null || exit 1
  sha256sum -c "$root/r3b-unrelated-before" >/dev/null || exit 1
  if [ "$interruption" = between ]; then
    expected_order=$(printf 'forward-stage\nforward-old\nmarker\nquiesce\njournal')
  else
    expected_order=$(printf 'forward-old\nmarker\nquiesce\njournal')
  fi
  [ "$(cat "$order")" = "$expected_order" ] || exit 1
  printf '%s\n' 'PASS public cold Recovery enforced CLI, identity and reboot gates, restored the original and retired the transaction in order'
COLD_RUNNER
chmod 700 "$root/r3b-cold-runner.sh"
case "$engine" in
  dash) dash -c "$(cat "$root/r3b-cold-runner.sh")" "$backup/recover.sh" "$root" "$controller_locks" "$interruption" ;;
  busybox) busybox ash -c "$(cat "$root/r3b-cold-runner.sh")" "$backup/recover.sh" "$root" "$controller_locks" "$interruption" ;;
esac

