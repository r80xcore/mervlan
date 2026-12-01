#!/bin/sh
# Read-only contract test for the production Update and Recovery DHCP Hold
# admission predicates. Only the firmware ebtables inventory is simulated.
set -eu
repo=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd)
mkdir -p /tmp/mervlan_tmp
root=$(mktemp -d /tmp/mervlan_tmp/selftest.mervlan-r2c-hold.XXXXXX)
trap 'rm -rf "$root"' EXIT
trap 'exit 1' HUP INT TERM
mkdir -p "$root/state" "$root/firewall" "$root/bin"
mkdir -p /tmp/mervlan_tmp/locks

cat >"$root/bin/ebtables" <<'EBTABLES'
#!/bin/sh
[ "$1:$2" = -t:filter ] || exit 71
shift 2
op=$1
shift
dir=$SIM_FIREWALL
case "$op:${1:-}" in
  -L:) view=standard ;;
  -L:--Lx) view=executable ;;
  *) view= ;;
esac
if [ -n "$view" ] && [ -f "$dir/$view" ]; then
  cat "$dir/$view" || exit 1
  [ ! -f "$dir/$view.failed" ]
  exit $?
fi
case "$op" in
  -L)
    chain=${1:-}
    case "$SIM_FIREWALL_MODE:$chain" in
      failed:*) exit 1 ;;
      incomplete:--Lx|'incomplete:')
        printf '%s\n' 'ebtables -t filter -P FORWARD ACCEPT'
        exit 0 ;;
    esac
    if [ -n "$chain" ] && [ "$chain" != --Lx ]; then
      [ -f "$dir/$chain" ] || exit 1
      printf 'Bridge chain: %s, entries: 0, policy: ACCEPT\n' "$chain"
      cat "$dir/$chain"
      exit $?
    fi
    for chain in INPUT FORWARD OUTPUT MERV_DHCP_HOLD; do
      [ -f "$dir/$chain" ] || continue
      printf 'Bridge chain: %s, entries: 0, policy: ACCEPT\n' "$chain"
      cat "$dir/$chain" || exit 1
    done ;;
  *) exit 71 ;;
esac
EBTABLES
chmod 700 "$root/bin/ebtables"

MERV_BASE=$repo
MERV_DHCP_HOLD_TEST_MODE=1
MERV_DHCP_HOLD_TEST_ROOT=$root
MERV_DHCP_HOLD_STATE_ROOT=$root/state/dhcp_hold
MERV_DHCP_HOLD_LEGACY_MARKER=$root/state/merv_dhcp_hold.active
MERV_DHCP_HOLD_EBTABLES=$root/bin/ebtables
SIM_FIREWALL=$root/firewall
SIM_FIREWALL_MODE=clear
# This fixture exercises the pre-runtime Recovery predicate.
RUNTIME_FENCE_BOOT=
export MERV_BASE MERV_DHCP_HOLD_TEST_MODE MERV_DHCP_HOLD_TEST_ROOT
export MERV_DHCP_HOLD_STATE_ROOT MERV_DHCP_HOLD_LEGACY_MARKER MERV_DHCP_HOLD_EBTABLES
export SIM_FIREWALL SIM_FIREWALL_MODE

. "$repo/settings/var_settings.sh"
. "$repo/settings/lib_identity.sh"
. "$repo/settings/lib_owner_lock.sh"
. "$repo/settings/lib_radio.sh"
. "$repo/settings/lib_mervqt.sh"
sed -n '/^update_m3_hold_clear() {$/,/^}/p' "$repo/functions/update_mervlan.sh" >"$root/update-predicate.sh"
sed -n '/^_rr_hold_clear() {$/,/^}/p' "$repo/functions/mervlan_recover.sh" >"$root/recovery-predicate.sh"
[ -s "$root/update-predicate.sh" ] && [ -s "$root/recovery-predicate.sh" ]
. "$root/update-predicate.sh"
. "$root/recovery-predicate.sh"

error() { shift 2; printf '%s\n' "$*" >&2; }
printf '%s\n' 'ebtables -t filter -A FORWARD -p IPv4 --ip-proto udp --ip-dport 68 -j ACCEPT' \
  >"$root/firewall/FORWARD"

reset_state() {
  rm -rf "$root/state/dhcp_hold" "$root/state/merv_dhcp_hold.active"
  rm -f "$root/firewall/MERV_DHCP_HOLD" "$root/firewall/standard" "$root/firewall/executable" \
    "$root/firewall/standard.failed" "$root/firewall/executable.failed"
  : >"$root/firewall/INPUT"
  printf '%s\n' 'ebtables -t filter -A FORWARD -p IPv4 --ip-proto udp --ip-dport 68 -j ACCEPT' \
    >"$root/firewall/FORWARD"
  : >"$root/firewall/OUTPUT"
  SIM_FIREWALL_MODE=clear
  mkdir -p "$MERV_DHCP_HOLD_STATE_ROOT"
}

snapshot() {
  (
    cd "$root" || exit 1
    find state firewall -print | LC_ALL=C sort | while IFS= read -r path; do
      if [ -L "$path" ]; then printf 'L %s -> %s\n' "$path" "$(readlink "$path")"
      elif [ -f "$path" ]; then printf 'F %s ' "$path"; sha256sum "$path"
      elif [ -d "$path" ]; then printf 'D %s\n' "$path"
      else printf 'O %s\n' "$path"
      fi
    done
  )
}

expect_both_clear() {
  label=$1
  before=$(snapshot)
  update_m3_hold_clear || { printf 'FAIL Update refused clear state: %s\n' "$label" >&2; exit 1; }
  _rr_hold_clear || { printf 'FAIL Recovery refused clear state: %s\n' "$label" >&2; exit 1; }
  after=$(snapshot)
  [ "$before" = "$after" ] || { printf 'FAIL predicate mutated state: %s\n' "$label" >&2; exit 1; }
  printf 'PASS both predicates accepted read-only clear state: %s\n' "$label"
}

expect_both_refuse() {
  label=$1
  before=$(snapshot)
  update_rc=0; update_m3_hold_clear >"$root/update.log" 2>&1 || update_rc=$?
  recovery_rc=0; _rr_hold_clear >"$root/recovery.log" 2>&1 || recovery_rc=$?
  [ "$update_rc" -ne 0 ] && [ "$recovery_rc" -ne 0 ] || {
    printf 'FAIL predicate disagreement/admitted unsafe state: %s update=%s recovery=%s\n' \
      "$label" "$update_rc" "$recovery_rc" >&2; exit 1;
  }
  for log in update recovery; do
    grep -Fq 'DHCP Hold verification rejected' "$root/$log.log"
  done
  after=$(snapshot)
  [ "$before" = "$after" ] || { printf 'FAIL predicate mutated state: %s\n' "$label" >&2; exit 1; }
  printf 'PASS both predicates refused without mutation: %s\n' "$label"
}

reset_state
rm -rf "$MERV_DHCP_HOLD_STATE_ROOT"
expect_both_clear authoritative-volatile-absence

reset_state
mkdir -p "$MERV_DHCP_HOLD_STATE_ROOT/owners" "$MERV_DHCP_HOLD_STATE_ROOT/failsafe" \
  "$MERV_DHCP_HOLD_STATE_ROOT/handoffs" "$MERV_DHCP_HOLD_STATE_ROOT/intents"
expect_both_clear initialized-clear-state-with-unrelated-firewall-rule

reset_state
handoff=$MERV_DHCP_HOLD_STATE_ROOT/handoffs/handoff-complete
mkdir -p "$handoff"
for field in \
  'handoff_id handoff-complete' \
  'parent_owner_type heal' \
  'parent_run_id parent-run' \
  'parent_token_reference heal.parent.1.2.3.4' \
  'child_owner_type recovery' \
  'requested_epoch 1' \
  'handoff_state completed' \
  'ack_child_run_id child-run' \
  'ack_child_token_reference recovery.child.1.2.3.4' \
  'ack_epoch 2' \
  'completed_epoch 2' \
  'parent_retired_epoch 3' \
  'verification_id verified'; do
  set -- $field
  printf '%s\n' "$2" >"$handoff/$1"
done
: >"$handoff/ready"
expect_both_clear valid-completed-handoff-without-owner

reset_state
owner=$MERV_DHCP_HOLD_STATE_ROOT/owners/recovery.active-run.fixture
mkdir -p "$MERV_DHCP_HOLD_STATE_ROOT/owners" "$owner"
printf '%s\n' recovery >"$owner/owner_type"
printf '%s\n' active-run >"$owner/run_id"
printf '%s\n' "$$" >"$owner/pid"
printf '%s\n' "$(merv_identity_proc_start "$$")" >"$owner/proc_start_time"
printf '%s\n' protected >"$owner/phase"
: >"$owner/ready"
: >"$root/firewall/MERV_DHCP_HOLD"
printf '%s\n' 'ebtables -t filter -A MERV_DHCP_HOLD -p IPv4 --ip-proto udp --ip-dport 67 -j DROP' \
  >"$root/firewall/MERV_DHCP_HOLD"
printf '%s\n' 'ebtables -t filter -A FORWARD -j MERV_DHCP_HOLD' \
  'ebtables -t filter -A FORWARD -p IPv4 --ip-proto udp --ip-dport 68 -j ACCEPT' >"$root/firewall/FORWARD"
printf '%s\n' 'ebtables -t filter -A INPUT -j MERV_DHCP_HOLD' >"$root/firewall/INPUT"
expect_both_refuse active-owner-with-verified-hold-rules

reset_state
: >"$MERV_DHCP_HOLD_STATE_ROOT/recovery.pending"
expect_both_refuse pending-recovery

reset_state
mkdir -p "$MERV_DHCP_HOLD_STATE_ROOT/intents/acquire-in-progress"
printf '%s\n' intent >"$MERV_DHCP_HOLD_STATE_ROOT/intents/acquire-in-progress/phase"
expect_both_refuse acquisition-intent

reset_state
mkdir -p "$MERV_DHCP_HOLD_STATE_ROOT/failsafe/recovery-failsafe"
printf '%s\n' 1 >"$MERV_DHCP_HOLD_STATE_ROOT/failsafe/recovery-failsafe/ready"
printf '%s\n' recovery >"$MERV_DHCP_HOLD_STATE_ROOT/failsafe/recovery-failsafe/owner_type"
printf '%s\n' recovery-run >"$MERV_DHCP_HOLD_STATE_ROOT/failsafe/recovery-failsafe/run_id"
: >"$root/firewall/MERV_DHCP_HOLD"
printf '%s\n' 'ebtables -t filter -A MERV_DHCP_HOLD -p IPv4 --ip-proto udp --ip-dport 67 -j DROP' >"$root/firewall/MERV_DHCP_HOLD"
printf '%s\n' 'ebtables -t filter -A FORWARD -j MERV_DHCP_HOLD' 'ebtables -t filter -A FORWARD -p IPv4 --ip-proto udp --ip-dport 68 -j ACCEPT' >"$root/firewall/FORWARD"
printf '%s\n' 'ebtables -t filter -A INPUT -j MERV_DHCP_HOLD' >"$root/firewall/INPUT"
expect_both_refuse retained-failsafe

reset_state
handoff=$MERV_DHCP_HOLD_STATE_ROOT/handoffs/handoff-unresolved
mkdir -p "$handoff"
printf '%s\n' handoff-unresolved >"$handoff/handoff_id"
printf '%s\n' heal >"$handoff/parent_owner_type"
printf '%s\n' parent-run >"$handoff/parent_run_id"
printf '%s\n' heal.parent.1.2.3.4 >"$handoff/parent_token_reference"
printf '%s\n' recovery >"$handoff/child_owner_type"
printf '%s\n' requested >"$handoff/handoff_state"
: >"$handoff/ready"
expect_both_refuse unresolved-handoff

reset_state
: >"$root/firewall/MERV_DHCP_HOLD"
expect_both_refuse residual-chain-without-rules

reset_state
printf '%s\n' 'ebtables -t filter -A FORWARD -j MERV_DHCP_HOLD' >"$root/firewall/FORWARD"
expect_both_refuse residual-jump-without-chain

reset_state
SIM_FIREWALL_MODE=failed
expect_both_refuse failed-firewall-inventory

reset_state
SIM_FIREWALL_MODE=incomplete
expect_both_refuse incomplete-global-firewall-inventory

reset_state
cat >"$SIM_FIREWALL/standard" <<'XT8'
Bridge table: filter
Bridge chain: INPUT, entries: 2, policy: ACCEPT
-j MERV_QT
-j MERV_MAC
Bridge chain: FORWARD, entries: 2, policy: ACCEPT
-j MERV_QT
-j MERV_MAC
Bridge chain: OUTPUT, entries: 0, policy: ACCEPT
XT8
cat >"$SIM_FIREWALL/executable" <<'XT8'
ebtables -t filter -N MERV_MAC
ebtables -t filter -N MERV_QT
ebtables -t filter -A INPUT -j MERV_QT
ebtables -t filter -A INPUT -j MERV_MAC
ebtables -t filter -A FORWARD -j MERV_QT
ebtables -t filter -A FORWARD -j MERV_MAC
XT8
expect_both_clear xt8-paired-listings
: >"$SIM_FIREWALL/standard.failed"
expect_both_refuse xt8-executable-without-policy-evidence
rm "$SIM_FIREWALL/standard.failed"
: >"$SIM_FIREWALL/executable.failed"
expect_both_clear standard-with-unavailable-executable
printf '%s\n' 'ebtables -t filter -N MERV_DHCP_HOLD' >>"$SIM_FIREWALL/executable"
expect_both_refuse failed-executable-with-positive-evidence
rm "$SIM_FIREWALL/executable.failed"
expect_both_refuse executable-with-hidden-hold-chain

printf '%s\n' 'ebtables -t filter -P INPUT ACCEPT' 'ebtables -t filter -P FORWARD DROP' \
  >"$SIM_FIREWALL/executable"
expect_both_refuse contradictory-builtin-policy
printf '%s\n' 'ebtables -t filter -P INPUT ACCEPT' 'ebtables -t filter -P FORWARD ACCEPT' \
  >"$SIM_FIREWALL/executable"
expect_both_clear matching-builtin-policy
printf '%s\n' 'ebtables -P INPUT DROP' >>"$SIM_FIREWALL/executable"
expect_both_refuse malformed-secondary-policy
sed '$d' "$SIM_FIREWALL/executable" >"$root/executable.tmp"
mv "$root/executable.tmp" "$SIM_FIREWALL/executable"
printf '%s\n' 'Bridge chain: MERV_AUX, entries: 1, policy: ACCEPT' '-j MERV_DHCP_HOLD' \
  >>"$SIM_FIREWALL/standard"
expect_both_refuse standard-with-hidden-hold-jump
printf '%s\n' 'Bridge chain: INPUT, entries: unknown, policy: ACCEPT' \
  'Bridge chain: FORWARD, entries: 0, policy: ACCEPT' >"$SIM_FIREWALL/standard"
expect_both_refuse malformed-standard-with-complete-executable
printf '%s\n' 'Bridge chain: INPUT, entries: 0, policy: ACCEPT' >"$SIM_FIREWALL/standard"
expect_both_refuse incomplete-standard-with-complete-executable
: >"$SIM_FIREWALL/standard"
: >"$SIM_FIREWALL/standard.failed"
expect_both_clear existing-executable-policy-fallback
printf '%s\n' 'ebtables -t filter -P INPUT ACCEPT' >>"$SIM_FIREWALL/executable"
expect_both_refuse duplicate-executable-policy

reset_state
mkdir -p "$MERV_DHCP_HOLD_STATE_ROOT"
rm -rf "$MERV_DHCP_HOLD_STATE_ROOT/owners"
ln -s "$root/outside" "$MERV_DHCP_HOLD_STATE_ROOT/owners"
mkdir -p "$root/outside"
expect_both_refuse obstructed-state-directory

reset_state
handoff=$MERV_DHCP_HOLD_STATE_ROOT/handoffs/handoff-malformed
mkdir -p "$handoff"
printf '%s\n' 1 >"$handoff/ready"
printf '%s\n' handoff-malformed >"$handoff/handoff_id"
printf '%s\n' heal >"$handoff/parent_owner_type"
printf '%s\n' parent-run >"$handoff/parent_run_id"
printf '%s\n' heal.parent.1.2.3.4 >"$handoff/parent_token_reference"
printf '%s\n' recovery >"$handoff/child_owner_type"
printf '%s\n' completed >"$handoff/handoff_state"
expect_both_refuse malformed-completed-handoff

printf '%s\n' 'PASS paired production DHCP Hold admission contract'
