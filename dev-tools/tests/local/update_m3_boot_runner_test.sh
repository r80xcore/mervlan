#!/bin/sh
# Qualify the production preparation, generated launcher, and real ownership
# checks. An isolated boot variant stops at the first line of each hardware
# action. Only that variant's hash is substituted in the test controller.
set -eu
repo=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd)
work=$(mktemp -d /tmp/mervlan-boot-runner-test.XXXXXX)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
case "$(readlink "/proc/$$/exe")" in
  *busybox*) printf '%s\n' '#!/bin/sh' 'exec busybox ash "$@"' ;;
  *) printf '%s\n' '#!/bin/sh' 'exec dash "$@"' ;;
esac >"$work/shell"
chmod +x "$work/shell"
mkdir "$work/bin"
cat >"$work/bin/mkdir" <<'STUB'
#!/bin/sh
case "$*" in '-p /tmp/mervlan_tmp/mervlan_tpls') exit 0 ;; esac
exec /bin/mkdir "$@"
STUB
cat >"$work/bin/mktemp" <<'STUB'
#!/bin/sh
case "$1" in /tmp/mervlan_tmp/merv_tpl.*) exec /usr/bin/mktemp "${MERV_BASE%/*}/render/temporary.XXXXXX" ;; esac
exit 1
STUB
chmod +x "$work/bin/mkdir" "$work/bin/mktemp"

# Reconstruct the exact original used by the private controller.
frozen=$work/frozen-b0
b0=$repo/dev-tools/tests/local/fixtures/b0
mkdir "$frozen"
git -C "$repo" archive f84b598929aa7fd5ce96b3500dfeb5113e576e05 | tar -xf - -C "$frozen"
(cd "$frozen" && /usr/bin/patch -s -p1 <"$b0/source.patch" &&
  /usr/bin/sha256sum -c "$b0/SHA256SUMS" >/dev/null)
boot=$frozen/functions/mervlan_boot.sh
approved=dd40bf68a7d4780437cd4f08589eb38510734713b3ea58c898d048f63c5a3856
[ "$(sha256sum "$boot" | cut -d ' ' -f1)" = "$approved" ]
cat >"$work/action-fence" <<'FENCE'
    # Test boundary: no handler body may run.
    _fixture=${MERV_BASE%/*}
    [ "$MERV_SKIP_NODE_SYNC" = 1 ] && [ -z "$ACTION_REQUEST_TOKEN" ] || exit 91
    [ "$SETTINGS_FILE" = "$MERV_BASE/settings/settings.json" ] &&
      [ "$FUNCDIR" = "$MERV_BASE/functions" ] && [ "$SETTINGSDIR" = "$MERV_BASE/settings" ] &&
      [ "$BOOT_SCRIPT" = "$MERV_BASE/functions/mervlan_boot.sh" ] &&
      [ "$TEMPLATE_LIB" = "$MERV_BASE/templates/mervlan_templates.sh" ] &&
      [ "$SSH_KEY" = "$MERV_BASE/.ssh/vlan_manager" ] &&
      [ "$MERV_SSH_TRUST_FILE" = "$_fixture/state/ssh_trust/known_hosts.v1" ] &&
      [ "$MERV_MAC_DB_JFFS" = "$MERV_BASE/tmp/mac_shield.db" ] &&
      [ "$MERV_MAC_DB_ACTIVE" = /tmp/mervlan_tmp/mac_shield.db ] &&
      [ "$SERVICES_START" = /jffs/scripts/services-start ] &&
      [ "$SERVICE_EVENT_WRAPPER" = /jffs/scripts/service-event ] &&
      [ "$LOCKDIR" = /tmp/mervlan_tmp/locks ] || exit 92
    if [ ! -f "$_fixture/ordinary" ]; then
      merv_maintenance_delegation_valid || exit 93
      merv_update_mutation_blocked && exit 94
      [ -f "${0%/*}/functions/mervlan_boot.sh" ] && [ -f "${0%/*}/templates/mervlan_templates.sh" ] &&
        [ -f "${0%/*}/../parent/settings/lib_mervqt.sh" ] || exit 95
    fi
    for _fixture_optional in action_ack_write merv_node_reconcile_active; do
      if type "$_fixture_optional" >/dev/null 2>&1; then
        [ -f "$_fixture/expect-$_fixture_optional" ] || exit 96
      else
        [ ! -f "$_fixture/expect-$_fixture_optional" ] || exit 97
      fi
    done
    _tpl_registry_dir=$_fixture/render
    _fixture_rendered=$(tpl_path services-start 1 '') || exit 98
    grep -Fq "$MERV_BASE/functions/mervlan_boot_wrap.sh" "$_fixture_rendered" || exit 99
    [ ! -f "$_fixture/poison-ran" ] || exit 100
    printf '%s\n' "$ACTION" >>"$_fixture/actions"
    if [ -f "$_fixture/action-fails" ]; then exit 42; fi
    exit 0
FENCE
# Anchor after the actual main dispatch. Both arms retain their exact selector,
# and both stop above the first destructive statement in the reviewed source.
awk -v fence="$work/action-fence" '
  /^# MAIN ACTION DISPATCH / { dispatch=1 }
  dispatch && !guard && /^case "\$ACTION" in$/ {
    print "case \"$ACTION\" in disable|setupdisable) ;; *) exit 89 ;; esac"
    guard=1
  }
  { print }
  dispatch && /^  (disable|setupdisable)\)/ {
    while ((getline line < fence) > 0) print line
    close(fence)
    count++
  }
  END { if (!guard || count != 2) exit 1 }
' "$boot" >"$work/boot-fenced"
fenced_hash=$(sha256sum "$work/boot-fenced" | cut -d ' ' -f1)
update=$repo/functions/update_mervlan.sh
{
  printf '%s\n' '#!/bin/sh'
  sed -n '/^# BEGIN M3 PARENT INITIALIZATION$/,/^# END M3 PARENT INITIALIZATION$/p' "$update"
  sed -n '/^update_m3_context_valid() {/,/^}$/p' "$update"
  sed -n '/^# BEGIN M3 PRIVATE BOOT RUNNER$/,/^# END M3 PRIVATE BOOT RUNNER$/p' "$update"
} >"$work/production"

cat >"$work/driver" <<'DRIVER'
set -e
repo=$1 work=$2 scenario=$3
case_dir=$work/$scenario
export PATH="$work/bin:$PATH"
MERV_BASE=$case_dir/live
MERV_STATE_ROOT=$case_dir/state
LOGROOT=$case_dir/logs LOG_SYSLOG=0
TMP_DIR=$case_dir/tmp
TMP_BASE=$TMP_DIR/updates.$$
UPDATE_ORIGINAL_DIR=$TMP_BASE/original
ARCHIVE=$TMP_BASE/mervlan.tar.gz
UPDATE_MAINTENANCE_LOCK=$case_dir/locks/mervlan_maintenance.lock
MERVLAN_MAINTENANCE_LOCK_OVERRIDE=$UPDATE_MAINTENANCE_LOCK
_update_private_handoff=1
_update_private_dir=${0%/*}
_update_private_source=$case_dir/trusted-controller.sh
trap 'rm -rf "$_update_private_dir"' EXIT
fail() { printf 'FAIL [%s]: %s\n' "$scenario" "$*" >&2; exit 1; }
reject() { if "$@" >"$case_dir/refusal" 2>&1; then fail "accepted: $*"; fi; }
refused() { reject "$@"; grep -Fq "Private original boot refused: $reason" "$case_dir/refusal" || {
  cat "$case_dir/refusal" >&2; fail "expected child refusal: $reason"; }; }

(umask 077; mkdir -p "$MERV_BASE/functions" "$MERV_BASE/settings" "$MERV_BASE/templates" \
  "$TMP_BASE" "$LOGROOT" "$case_dir/render" "$case_dir/locks")
for f in var_settings lib_identity lib_owner_lock lib_action_lock log_settings lib_json lib_ssh_trust lib_ssh \
  lib_backup_state lib_radio lib_mervqt lib_maintenance_recovery; do
  cp "$work/frozen-b0/settings/$f.sh" "$MERV_BASE/settings/"
done
if [ "$scenario" = legacy-reader ]; then
  git -C "$repo" show f84b598929aa7fd5ce96b3500dfeb5113e576e05:settings/lib_update_state.sh >"$MERV_BASE/settings/lib_update_state.sh"
else
  cp "$work/frozen-b0/settings/lib_update_state.sh" "$MERV_BASE/settings/"
fi
case "$scenario" in
  absent|mixed) ;;
  *) cp "$repo/settings/lib_action_ack.sh" "$MERV_BASE/settings/"
     : >"$case_dir/expect-action_ack_write" ;;
esac
if [ "$scenario" != absent ]; then
  cp "$repo/settings/lib_node_reconcile.sh" "$MERV_BASE/settings/"
  : >"$case_dir/expect-merv_node_reconcile_active"
fi
cp "$repo/settings/settings.json" "$MERV_BASE/settings/"
cp "$work/frozen-b0/templates/mervlan_templates.sh" "$MERV_BASE/templates/"
case "$scenario" in
  present|absent|mixed) cp "$work/boot-fenced" "$MERV_BASE/functions/mervlan_boot.sh" ;;
  *) cp "$work/frozen-b0/functions/mervlan_boot.sh" "$MERV_BASE/functions/" ;;
esac
cp "$0" "$_update_private_source"
cp "$work/frozen-b0/functions/update_mervlan.sh" "$MERV_BASE/functions/"
cp -R "$MERV_BASE" "$UPDATE_ORIGINAL_DIR"
if [ "$scenario" = present ]; then
  : >"$case_dir/ordinary"
  /usr/bin/env -i PATH="$PATH" MERV_BASE="$MERV_BASE" MERV_STATE_ROOT="$MERV_STATE_ROOT" \
    MERVLAN_MAINTENANCE_LOCK_OVERRIDE="$UPDATE_MAINTENANCE_LOCK" LOGROOT="$LOGROOT" LOG_SYSLOG=0 \
    MERV_SKIP_NODE_SYNC=1 "$work/shell" "$MERV_BASE/functions/mervlan_boot.sh" disable
  [ "$(cat "$case_dir/actions")" = disable ] || fail 'ordinary boot'
  rm "$case_dir/ordinary" "$case_dir/actions"
fi

if [ "$scenario" = legacy-reader ]; then
  reject update_m3_parent_initialize
  [ -z "${LIB_UPDATE_STATE_LOADED:-}" ] && [ -z "${VAR_SETTINGS_LOADED:-}" ] || fail 'legacy code imported'
  printf '%s\n' 'PASS original dependency profile rejects legacy reader before imports'
  exit 0
fi
update_m3_parent_initialize || fail 'original parent initialization'
merv_owner_lock_acquire "$UPDATE_MAINTENANCE_LOCK" 1800 2 mervlan_maintenance || fail 'real owner acquisition'
MERV_UPDATE_OWNER=1 MERV_UPDATE_OWNER_PID=$$
MERV_UPDATE_OWNER_START=$MERV_LOCK_START MERV_UPDATE_OWNER_NONCE=$MERV_LOCK_NONCE
UPDATE_MAINTENANCE_LOCK_OWNED=1 UPDATE_QUIESCE_ACTIVE=1
UPDATE_RUN_ID=fixture-$$
merv_update_quiesce_begin "$UPDATE_RUN_ID"
merv_update_journal_write "$UPDATE_RUN_ID" backup ref 1 1 1 0 0 detail "$TMP_BASE" "$ARCHIVE" none "$UPDATE_ORIGINAL_DIR"
UPDATE_M3_ORIGINAL_READY=1
# Keep the production clean-env invocation and direct PPID. Select the host
# interpreter and, in explicit negative cases only, inject contamination
# inside the fresh child before the real production bootstrap is read.
env() {
  for arg do
    shift
    if [ "$arg" = /bin/sh ]; then arg=$work/child-shell; fi
    set -- "$@" "$arg"
  done
  /usr/bin/env "$@"
}
case "$scenario" in
  boot-missing) rm "$UPDATE_ORIGINAL_DIR/functions/mervlan_boot.sh" ;;
  boot-unknown) printf '\n# alien boot\n' >>"$UPDATE_ORIGINAL_DIR/functions/mervlan_boot.sh"
    cp "$UPDATE_ORIGINAL_DIR/functions/mervlan_boot.sh" "$MERV_BASE/functions/" ;;
  mandatory-missing) rm "$UPDATE_ORIGINAL_DIR/settings/lib_json.sh" ;;
  mandatory-changed) printf '\n# changed\n' >>"$_update_private_dir/parent/settings/lib_json.sh" ;;
  symlink) rm "$UPDATE_ORIGINAL_DIR/templates/mervlan_templates.sh"
    ln -s "$repo/templates/mervlan_templates.sh" "$UPDATE_ORIGINAL_DIR/templates/mervlan_templates.sh" ;;
  nonregular) rm "$UPDATE_ORIGINAL_DIR/settings/lib_action_ack.sh"
    mkfifo "$UPDATE_ORIGINAL_DIR/settings/lib_action_ack.sh" ;;
  optional-changed) printf '\n# different optional library\n' >>"$UPDATE_ORIGINAL_DIR/settings/lib_action_ack.sh"
    cp "$UPDATE_ORIGINAL_DIR/settings/lib_action_ack.sh" "$MERV_BASE/settings/" ;;
  mixed-generation) rm "$UPDATE_ORIGINAL_DIR/settings/lib_action_ack.sh" ;;
  bad-controller)
    chmod 755 "$_update_private_dir"
    reject update_m3_boot_prepare
    exit 0 ;;
  *) ;;
esac
case "$scenario" in
  present|absent|mixed|approved) update_m3_boot_prepare || fail preparation ;;
  *) reject update_m3_boot_prepare
     [ ! -e "$_update_private_dir/boot/launcher.sh" ] || fail 'published failed preparation'
     reject update_m3_boot_prepare
     exit 0 ;;
esac
reject update_m3_boot_prepare
runner=$_update_private_dir/boot
private_parent=$_update_private_dir/parent
printf '%s\n' "$case_dir" >"$work/active-case"

if [ "$scenario" = approved ]; then
  cmp -s "$work/frozen-b0/functions/mervlan_boot.sh" "$runner/functions/mervlan_boot.sh" || fail 'approved boot bytes'
  # Keep the exact reviewed script out of host execution even if an owner
  # guard regresses. The separate fenced scenario exercises the launcher.
  exit 0
fi

# Poison every live script in the closure, including newly introduced optional
# files and a would-be late import. Leave settings.json and state in place.
for poison in "$MERV_BASE"/settings/*.sh "$MERV_BASE"/settings/lib_action_ack.sh \
  "$MERV_BASE"/settings/lib_node_reconcile.sh "$MERV_BASE"/settings/unexpected.sh \
  "$MERV_BASE"/templates/mervlan_templates.sh "$MERV_BASE"/functions/mervlan_boot.sh; do
  printf '%s\n' 'printf "poison\n" >"${MERV_BASE%/*}/poison-ran"; exit 101' >"$poison"
done
update_m3_boot_run disable || fail 'private disable'
update_m3_boot_run setupdisable || fail 'private setupdisable'
[ "$(cat "$case_dir/actions")" = "$(printf 'disable\nsetupdisable')" ] || fail 'action dispatch'
reject update_m3_boot_run enable
reject update_m3_boot_run reconcile-pending
reject update_m3_boot_run disable extra
: >"$case_dir/action-fails"
rc=0
update_m3_boot_run disable || rc=$?
[ "$rc" = 42 ] || fail "action status: $rc"
rm "$case_dir/action-fails"

if [ "$scenario" = present ]; then
  for pair in 'functions/mervlan_boot.sh' 'templates/mervlan_templates.sh' 'settings/lib_action_ack.sh' 'manifest'; do
    cp "$runner/$pair" "$case_dir/save"
    printf '\n' >>"$runner/$pair"
    reason=$pair
    case "$reason" in manifest) ;; *) reason=boot/$reason ;; esac
    refused update_m3_boot_run disable
    mv "$case_dir/save" "$runner/$pair"
  done
  mv "$private_parent/settings/lib_mervqt.sh" "$case_dir/save"
  reason=parent/settings/lib_mervqt.sh
  refused update_m3_boot_run disable
  mv "$case_dir/save" "$private_parent/settings/lib_mervqt.sh"
  cp "$private_parent/settings/lib_identity.sh" "$case_dir/save"
  printf '\n. "$MERV_BASE/settings/unexpected.sh"\n' >>"$private_parent/settings/lib_identity.sh"
  reason=parent/settings/lib_identity.sh
  refused update_m3_boot_run disable
  mv "$case_dir/save" "$private_parent/settings/lib_identity.sh"
  for mode in marker function parent owner run action; do
    printf '%s\n' "$mode" >"$case_dir/child-mode"
    case "$mode" in
      marker) reason='inherited library marker' ;;
      function) reason='preexisting function tpl_path' ;;
      parent) reason=parent ;;
      owner|run) reason='Update owner or run' ;;
      action) reason=action ;;
    esac
    refused update_m3_boot_run disable
    if [ "$mode" = run ]; then
      merv_update_journal_write "$UPDATE_RUN_ID" backup ref 1 1 1 0 0 detail "$TMP_BASE" "$ARCHIVE" none "$UPDATE_ORIGINAL_DIR"
    fi
  done
  rm "$case_dir/child-mode"
  chmod 755 "$_update_private_dir"
  reject update_m3_boot_run disable
  chmod 700 "$_update_private_dir"
  printf '\n# changed launcher\n' >>"$runner/launcher.sh"
  reject update_m3_boot_run disable
fi
if [ "$scenario" = absent ]; then
  cp "$MERV_BASE/settings/lib_action_ack.sh" "$runner/settings/"
  reason=boot/settings/lib_action_ack.sh
  refused update_m3_boot_run disable
fi
[ ! -e "$case_dir/poison-ran" ] || fail 'replacement code executed'
[ "$(wc -l <"$case_dir/actions" | tr -d ' ')" = 3 ] || fail 'refusal dispatched a handler'
DRIVER

# The shim retains the live process identity and checks that production used
# env -i. It only instruments explicit negative tests and shell selection.
cat >"$work/child-shell" <<'CHILD'
#!/bin/sh
work=${0%/*}
case_dir=$(cat "$work/active-case")
[ -z "${FIXTURE_PARENT_ENV+x}" ] || exit 90
[ "$PATH" = /sbin:/bin:/usr/sbin:/usr/bin ] || exit 90
export PATH="$work/bin:$PATH"
case $(cat "$case_dir/child-mode" 2>/dev/null) in
  marker) VAR_SETTINGS_LOADED=; export VAR_SETTINGS_LOADED ;;
  function) exec "$work/shell" -c 'tpl_path() { :; }; . "$0"' "$@" ;;
  parent) MERV_UPDATE_OWNER_PID=0; export MERV_UPDATE_OWNER_PID ;;
  owner) MERV_UPDATE_OWNER_NONCE=wrong; export MERV_UPDATE_OWNER_NONCE ;;
  run) sed -i 's/^run_id=.*/run_id=other-run/' "$MERV_UPDATE_JOURNAL" ;;
  action) set -- "$1" reconcile-pending ;;
esac
exec "$work/shell" "$@"
CHILD
chmod +x "$work/child-shell"
export FIXTURE_PARENT_ENV=must-not-reach-child

for scenario in approved legacy-reader present absent mixed boot-missing boot-unknown mandatory-missing mandatory-changed \
  symlink nonregular optional-changed mixed-generation bad-controller; do
  launch='
    set -eu
    work=$1 repo=$2 scenario=$3
    private=/tmp/mervlan-update-controller.$$.$(/bin/date +%s%N)
    (umask 077; mkdir "$private") || exit 1
    case "$scenario" in
      present|absent|mixed)
        sed "s/$4/$5/" "$work/production" >"$private/controller.sh" ;;
      *) cp "$work/production" "$private/controller.sh" ;;
    esac
    cat "$work/driver" >>"$private/controller.sh"
    exec "$work/shell" "$private/controller.sh" "$repo" "$work" "$scenario"
  '
  "$work/shell" -c "$launch" fixture "$work" "$repo" "$scenario" "$approved" "$fenced_hash"
done
printf '%s\n' 'PASS: production original boot preparation, private launcher, and fenced dispatch'
