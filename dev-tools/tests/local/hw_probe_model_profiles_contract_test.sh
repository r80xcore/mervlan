#!/bin/sh
# GROUP=HARDWARE
# COLLISION=8
# Keep supported hardware profiles authoritative and separate from candidates.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd)
PROBE="$ROOT/functions/hw_probe.sh"

fail() { printf 'FAIL: %s\n' "$1" >&2; exit 1; }

grep -Fq 'DSL-AX82U) MODEL="DSL-AX82U"; ETH_PORTS="eth2 eth1 eth0"; LAN_PORT_LABELS="LAN1 LAN2 LAN3"; MAX_ETH_PORTS=3; WAN_IF="eth3" ;;' "$PROBE" \
  || fail 'DSL-AX82U verified hardware mapping is missing'

grep -Fq 'RT-AX68U) MODEL="RT-AX68U"; ETH_PORTS="eth4 eth3 eth2 eth1"; LAN_PORT_LABELS="LAN1 LAN2 LAN3 LAN4"; MAX_ETH_PORTS=4; WAN_IF="eth0" ;;' "$PROBE" \
  || fail 'RT-AX68U verified hardware mapping is missing'

grep -Fq 'RT-BE86U) MODEL="RT-BE86U"; ETH_PORTS="eth1 eth2 eth3 eth4"; LAN_PORT_LABELS="LAN1 LAN2 LAN3 LAN4"; LAN_PORT_LABEL_OVERRIDES="1=LAN1_2.5G"; MAX_ETH_PORTS=4; WAN_IF="eth0" ;;' "$PROBE" \
  || fail 'RT-BE86U verified hardware mapping is missing'

grep -Fq 'GT-BE98) MODEL="GT-BE98"; ETH_PORTS="eth1 eth2 eth3"; LAN_PORT_LABELS="LAN1 LAN5 LAN6"; LAN_PORT_LABEL_OVERRIDES="1=2.5G_LAN1-4_(shared);2=LAN5;3=LAN6"; MAX_ETH_PORTS=3; WAN_IF="eth0" ;;' "$PROBE" \
  || fail 'GT-BE98 verified hardware mapping or label overrides are missing'

awk '
  /# === Supported Models ===/ { section = "supported"; next }
  /# === Models that needs port layout testing\/verification ===/ { section = "verification"; next }
  /# === Custom Support Mapper ===/ { section = "" }
  section != "" && $0 !~ /^[[:space:]]*#/ && match($0, /MODEL="[^"]+"/) {
    model = substr($0, RSTART + 7, RLENGTH - 8)
    if (section == "supported") supported[model] = 1
    else if (supported[model]) { print model; duplicate = 1 }
  }
  END { exit duplicate ? 1 : 0 }
' "$PROBE" >/dev/null || fail 'verification candidates duplicate a supported hardware profile'

work=$(mktemp -d)
trap 'rm -rf "$work"' 0
mapper="$ROOT/functions/device_support_mapper.sh"
sed -n '/^HEADER_LINE=/p; /^PLACEHOLDER_LINE=/p; /^patch_hw_probe() (/,/^)/p' "$mapper" > "$work/mapper.sh"
. "$work/mapper.sh"
say() { :; }
patched="$work/hw_probe.sh"
for mode in 755 750; do
    cp "$PROBE" "$patched"
    chmod "$mode" "$patched"
    patch_hw_probe "$patched" FIXTURE 'FIXTURE) MODEL="fixture" ;;' || fail 'mapper patch failed'
    [ "$(stat -c %a "$patched")" = "$mode" ] || fail 'mapper changed hw_probe.sh permissions'
    patch_hw_probe "$patched" FIXTURE 'FIXTURE) MODEL="replacement" ;;' || fail 'mapper replacement failed'
    grep -Fq 'FIXTURE) MODEL="replacement" ;;' "$patched" || fail 'mapper lost the replacement'
    [ "$(grep -c '^FIXTURE)' "$patched")" -eq 1 ] || fail 'mapper duplicated the mapping'
    [ "$(stat -c %a "$patched")" = "$mode" ] || fail 'mapper replacement changed permissions'
done
cp "$patched" "$work/before"
if (mv() { return 1; }; patch_hw_probe "$patched" FIXTURE 'FIXTURE) MODEL="failed" ;;'); then
    fail 'mapper reported success after failed publish'
fi
cmp -s "$work/before" "$patched" || fail 'failed mapper publish changed the original'
if find "$work" -name '.hw-probe-patch.*' | grep -q .; then fail 'mapper leaked its staging directory'; fi

# N5: Verify GT-BE98 probe updates persisted JSON from the old slot-1-only
# override for MAIN and NODE projection, and verify displayed slot labels.
n5_dir="$work/n5_gt_be98"
mkdir -p "$n5_dir/settings" "$n5_dir/functions" "$n5_dir/bin" "$n5_dir/tmp" "$n5_dir/locks" "$n5_dir/results" "$n5_dir/public/settings"
cp "$PROBE" "$n5_dir/functions/hw_probe.sh"
chmod 755 "$n5_dir/functions/hw_probe.sh"
cp "$ROOT/settings/lib_json.sh" "$n5_dir/settings/lib_json.sh"
cp "$ROOT/settings/lib_identity.sh" "$n5_dir/settings/lib_identity.sh"
cp "$ROOT/settings/lib_radio.sh" "$n5_dir/settings/lib_radio.sh"
printf 'LIB_ACTION_ACK_LOADED=1\n' > "$n5_dir/settings/lib_action_ack.sh"
printf 'LIB_MERVQT_LOADED=1\n' > "$n5_dir/settings/lib_mervqt.sh"
printf 'LIB_SETTINGS_RECONCILE_LOADED=1\n' > "$n5_dir/settings/lib_settings_reconcile.sh"
cat > "$n5_dir/settings/var_settings.sh" <<EOF
VAR_SETTINGS_LOADED=1
TMPDIR="$n5_dir/tmp"
LOCKDIR="$n5_dir/locks"
RESULTDIR="$n5_dir/results"
SETTINGSDIR="$n5_dir/settings"
SETTINGS_FILE="$n5_dir/settings/settings.json"
HW_SETTINGS_FILE="$n5_dir/settings/settings.json"
PUBLIC_MERV_BASE="$n5_dir/public"
PUBLIC_SETTINGS_DIR="$n5_dir/public/settings"
PUBLIC_SETTINGS_FILE="$n5_dir/public/settings/settings.json"
export TMPDIR LOCKDIR RESULTDIR SETTINGSDIR SETTINGS_FILE HW_SETTINGS_FILE PUBLIC_MERV_BASE PUBLIC_SETTINGS_DIR PUBLIC_SETTINGS_FILE
EOF
cat > "$n5_dir/settings/log_settings.sh" <<'EOF'
LOG_SETTINGS_LOADED=1
info() { :; }; warn() { :; }; error() { :; }
EOF
cat > "$n5_dir/settings/lib_update_state.sh" <<'EOF'
LIB_UPDATE_STATE_LOADED=1
merv_update_mutation_blocked() { return 1; }
EOF
cat > "$n5_dir/settings/lib_action_lock.sh" <<'EOF'
LIB_ACTION_LOCK_LOADED=1
merv_action_lock_enter() { MERV_ACTION_LOCK_MODE=self; MERV_ACTION_LOCK_NONCE=n5; MERV_ACTION_LOCK_START=1; return 0; }
merv_action_lock_enter_mutation() { merv_action_lock_enter "$@"; }
merv_action_lock_export_child_context() { return 0; }
merv_action_lock_leave() { return 0; }
EOF
cat > "$n5_dir/bin/nvram" <<'EOF'
#!/bin/sh
case "${1:-}:${2:-}" in
  get:productid) printf 'GT-BE98\n' ;;
  get:odmpid) printf '\n' ;;
  get:wl_ifnames) printf 'eth6 eth7\n' ;;
  get:lan_ifnames) printf 'eth1 eth2 eth3\n' ;;
  *) printf '\n' ;;
esac
EOF
chmod 755 "$n5_dir/bin/nvram"
cat > "$n5_dir/settings/settings.json" <<'EOF'
{
  "General": {
    "IS_NODE": "0"
  },
  "Hardware": {
    "MODEL": "GT-BE98",
    "PRODUCTID": "GT-BE98",
    "LAN_PORT_LABEL_OVERRIDES": "1=2.5G_LAN1-4_(shared)",
    "LAN_PORT_LABEL_OVERRIDES_NODE1": "1=2.5G_LAN1-4_(shared)"
  }
}
EOF

PATH="$n5_dir/bin:$PATH" MERV_BASE="$n5_dir" sh "$n5_dir/functions/hw_probe.sh" >/dev/null 2>&1 || fail 'GT-BE98 hw_probe.sh run failed'
. "$ROOT/settings/lib_json.sh"
_main_ovr=$(json_get_section_value Hardware LAN_PORT_LABEL_OVERRIDES "$n5_dir/settings/settings.json")
[ "$_main_ovr" = '1=2.5G_LAN1-4_(shared);2=LAN5;3=LAN6' ] || fail "GT-BE98 MAIN persisted overrides=$_main_ovr"
grep -Eq '"MAX_ETH_PORTS"[[:space:]]*:[[:space:]]*"?3"?' "$n5_dir/settings/settings.json" || fail 'GT-BE98 MAX_ETH_PORTS mismatch'
grep -Fq '"eth1"' "$n5_dir/settings/settings.json" && grep -Fq '"eth2"' "$n5_dir/settings/settings.json" && grep -Fq '"eth3"' "$n5_dir/settings/settings.json" || fail 'GT-BE98 ETH_PORTS mismatch'

# Verify node projection updates Hardware.LAN_PORT_LABEL_OVERRIDES_NODE1 from old slot-1-only value.
json_set_section_value Hardware LAN_PORT_LABEL_OVERRIDES_NODE1 "$_main_ovr" "$n5_dir/settings/settings.json" || fail 'NODE1 override projection failed'
_node1_ovr=$(json_get_section_value Hardware LAN_PORT_LABEL_OVERRIDES_NODE1 "$n5_dir/settings/settings.json")
[ "$_node1_ovr" = '1=2.5G_LAN1-4_(shared);2=LAN5;3=LAN6' ] || fail "GT-BE98 NODE1 persisted overrides=$_node1_ovr"

# Verify WebUI label parsing produces expected displayed text for MAIN and NODE1.
if command -v node >/dev/null 2>&1; then
  node -e '
    const fs = require("fs");
    const html = fs.readFileSync(process.argv[1], "utf8");
    const start = html.indexOf("function parseLanPortLabelOverrides");
    if (start < 0) { console.error("parseLanPortLabelOverrides not found"); process.exit(1); }
    let depth = 0, end = -1, inBody = false;
    for (let i = start; i < html.length; i++) {
      if (html[i] === "{") { depth++; inBody = true; }
      else if (html[i] === "}") { depth--; if (inBody && depth === 0) { end = i + 1; break; } }
    }
    if (end < 0) { console.error("unterminated parseLanPortLabelOverrides"); process.exit(1); }
    const fn = new Function(html.slice(start, end) + "; return parseLanPortLabelOverrides;")();
    const s = JSON.parse(fs.readFileSync(process.argv[2], "utf8"));
    for (const raw of [s.Hardware.LAN_PORT_LABEL_OVERRIDES, s.Hardware.LAN_PORT_LABEL_OVERRIDES_NODE1]) {
      const map = fn(raw, 3);
      if (map[1] !== "2.5G LAN1-4 (shared)" || map[2] !== "LAN5" || map[3] !== "LAN6") {
        console.error("Unexpected GT-BE98 displayed labels:", map);
        process.exit(1);
      }
    }
  ' "$ROOT/www/index.html" "$n5_dir/settings/settings.json" || fail 'GT-BE98 UI label parsing failed'
fi

printf 'HW_PROBE_MODEL_PROFILES_CONTRACT_OK\n'
