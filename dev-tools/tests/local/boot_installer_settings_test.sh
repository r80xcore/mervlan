#!/bin/sh
# GROUP=BOOT SETTINGS
# COLLISION=8
# Exercise the production settings seams using only disposable files.
set -eu

repo=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd)
main_template="${1:-$repo/settings/settings.json}"
[ -f "$main_template" ] || exit 1
root=$(mktemp -d /tmp/merv-r2b-test.XXXXXX)
trap 'rm -rf "$root"' 0
trap 'exit 1' HUP INT TERM
. "$repo/settings/lib_json.sh"

fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
info() { :; }
warn() { :; }
installer_record() { :; }
metadata() { stat -c '%a:%u:%g' "$1"; }
extract() {
    awk -v name="$2" '
        $0 ~ "^" name "\\(\\) [({]" { emit=1 }
        emit { print }
        emit && /^[})]$/ { exit }
    ' "$1"
}

for fn in boot_settings_flag_count persist_boot_enabled_state; do
    extract "$repo/functions/mervlan_boot.sh" "$fn"
done > "$root/boot.sh"
awk '
    /  if type json_set_flag / { print "clear_pause() {"; emit=1 }
    emit && /  if ! _flag_exists/ { print "}"; exit }
    emit { print }
' "$repo/functions/mervlan_boot_wrap.sh" >> "$root/boot.sh"
. "$root/boot.sh"

SETTINGS_FILE="$root/canonical.json"
PUBLIC_SETTINGS_FILE="$root/public.json"
for role in 0 1; do
    printf '{\n "IS_NODE": "%s",\n "BOOT_ENABLED": "1",\n "PAUSE": "on"\n}\n' "$role" > "$SETTINGS_FILE"
    chmod 600 "$SETTINGS_FILE"
    if [ ! -L "$PUBLIC_SETTINGS_FILE" ]; then ln -s "$SETTINGS_FILE" "$PUBLIC_SETTINGS_FILE"; fi
    public_inode=$(stat -c %i "$PUBLIC_SETTINGS_FILE")
    orig_meta=$(metadata "$SETTINGS_FILE")
    # Intercept mv to count actual canonical publications and refuse a public edit.
    (
        mv() {
            case "$*" in *"$PUBLIC_SETTINGS_FILE") fail 'public symlink write' ;; esac
            printf '.\n' >> "$root/writes"
            command mv "$@"
        }
        : > "$root/writes"
        clear_pause
        clear_pause
        persist_boot_enabled_state 1
        [ "$(cat "$root/writes")" = . ] || fail 'PAUSE or unchanged BOOT_ENABLED wrote more than once'
    )
    [ "$(stat -c %i "$PUBLIC_SETTINGS_FILE")" = "$public_inode" ] || fail 'public link replaced'
    [ "$(metadata "$SETTINGS_FILE")" = "$orig_meta" ] || fail 'canonical metadata changed'
    [ "$(json_get_flag PAUSE "" "$PUBLIC_SETTINGS_FILE")" = off ] || fail 'link does not expose cleared PAUSE'
done

rm "$PUBLIC_SETTINGS_FILE"
printf '{\n "PAUSE": "yes",\n "legacy": "keep"\n}\n' > "$PUBLIC_SETTINGS_FILE"
chmod 640 "$PUBLIC_SETTINGS_FILE"
public_meta=$(metadata "$PUBLIC_SETTINGS_FILE")
json_set_flag PAUSE yes "$SETTINGS_FILE"
clear_pause
[ "$(json_get_flag PAUSE "" "$PUBLIC_SETTINGS_FILE")" = off ] || fail 'legacy public PAUSE stale'
[ "$(json_get_flag legacy "" "$PUBLIC_SETTINGS_FILE")" = keep ] || fail 'legacy PAUSE changed unrelated data'
persist_boot_enabled_state 0
cmp -s "$SETTINGS_FILE" "$PUBLIC_SETTINGS_FILE" || fail 'legacy BOOT_ENABLED copy stale'
[ "$(metadata "$PUBLIC_SETTINGS_FILE")" = "$public_meta" ] || fail 'legacy metadata changed'
printf '%s\n' '{"bad":1,}' > "$SETTINGS_FILE"
if persist_boot_enabled_state 1; then fail 'invalid canonical BOOT_ENABLED accepted'; fi

for fn in install_set_flag install_path_present settings_file_looks_valid     install_apply_ssh_settings install_prepare_staged_settings install_configure_credentials     prepare_preserved_files restore_preserved_files install_capture_original_contract     prepare_install_target install_tree_valid_against_contract install_activation_failure     install_activate_staged_package cleanup_install_download_work create_link run_install_hardware_probe; do
    extract "$repo/install.sh" "$fn"
done > "$root/install.sh"
# Substitute just the fixed router target in the rollback guard with this fixture.
extract "$repo/install.sh" rollback_active_installation |
    sed 's|= "/jffs/addons/mervlan"|= "$fixture_active"|' >> "$root/install.sh"
# Exercise the reinstall link projection without its router-only WebUI steps.
awk '
    /^if \[ "\$\(readlink "\$PUBLIC_DIR\/settings\/settings.json"/ { print "project_settings() {"; emit=1 }
    emit { print }
    emit && /^fi$/ { print "}"; exit }
' "$repo/install.sh" >> "$root/install.sh"
. "$root/install.sh"

install_path_chain_safe() { [ -d "$1" ] && [ ! -L "$1" ]; }
install_support_cohort_valid() { [ -f "$1/settings/settings.json" ]; }
install_tree_valid() { json_validate_file "$1/settings/settings.json"; }
normalize_install_script_permissions() { :; }
prompt_ssh_user_override() {
    if [ "$MODE" = tarball ]; then
        [ "$1" = "$INSTALL_PRESERVE_DIR/settings/settings.json" ] || fail 'tarball prompt did not use saved settings'
    fi
    INSTALL_SSH_USER="$fixture_user"
}
prompt_ssh_port_override() { INSTALL_SSH_PORT="$fixture_port"; }

init_install() {
    TMP_DIR="$root/$1/runtime"
    ADDON_DIR="$root/$1/addons"
    MERV_BASE="$ADDON_DIR/mervlan"
    ACTIVE_MERV_BASE="$MERV_BASE"
    fixture_active="$MERV_BASE"
    SETTINGS_FILE="$MERV_BASE/settings/settings.json"
    INSTALL_STAGED_WORK="$TMP_DIR/install.100"
    INSTALL_STAGED_ROOT="$INSTALL_STAGED_WORK/package"
    INSTALL_DOWNLOAD_WORK="$INSTALL_STAGED_WORK"
    INSTALL_STAGED_READY=1
    INSTALL_PRESERVE_DIR=""
    INSTALL_ROLLBACK_DIR=""
    INSTALL_ROLLBACK_NEEDED=0
    INSTALL_FAILED_TREE=""
    TEST_RUN=0
    MODE=full
    INSTALL_POLICY=fresh
    INSTALL_STATE=absent
    INSTALL_SSH_USER=admin
    INSTALL_SSH_PORT=22
    mkdir -p "$ADDON_DIR" "$INSTALL_STAGED_ROOT/settings"
    cp "$repo/settings/settings.json" "$INSTALL_STAGED_ROOT/settings/settings.json"
    chmod 644 "$INSTALL_STAGED_ROOT/settings/settings.json"
}

init_install fresh
(
    # With default credentials this stage needs only one complete validation.
    json_set_flag() { fail 'unchanged installer setting invoked writer'; }
    install_prepare_staged_settings
)
prepare_install_target
mkdir "$MERV_BASE"
(
    cp() {
        [ ! -e "$INSTALL_STAGED_ROOT/settings/settings.json" ] || fail 'defaults reached bulk copy'
        command cp "$@"
    }
    install_activate_staged_package
)
[ "$(metadata "$SETTINGS_FILE")" = "644:$(id -u):$(id -g)" ] || fail 'fresh metadata'
cmp -s "$repo/settings/settings.json" "$SETTINGS_FILE" || fail 'fresh settings differ from defaults'

PUBLIC_DIR="$root/fresh/public"
mkdir -p "$PUBLIC_DIR/settings"
project_settings
public="$PUBLIC_DIR/settings/settings.json"
[ -L "$public" ] && [ "$(readlink "$public")" = "$SETTINGS_FILE" ] || fail 'fresh public projection'
old_inode=$(stat -c %i "$public")
MODE=reinstall
project_settings
[ "$(stat -c %i "$public")" = "$old_inode" ] || fail 'reinstall recreated a correct public link'

for role in 0 1; do
    init_install "preserve-$role"
    INSTALL_POLICY=preserve
    INSTALL_STATE=valid
    if [ "$role" = 1 ]; then
        MODE=tarball
        fixture_user=localadmin
        fixture_port=2222
        node_id=4
    else
        INSTALL_SSH_USER=localadmin
        INSTALL_SSH_PORT=2222
        node_id=none
    fi
    mkdir -p "$MERV_BASE/settings" "$MERV_BASE/tmp"
    jq --arg role "$role" --arg node "$node_id" '
        .General.IS_NODE = $role | .General.NODE_ID = $node |
        .General.BOOT_ENABLED = "1" | .General.CLIENT_NOTE = "removed schema key" |
        .Nodes.NODE1 = "192.0.2.1" |
        .VLAN.Node_overrides.NODE4.NODE4_Ethernet_ports.NODE4_ETH1_VLAN = "27" |
        .Hardware_Override.NODE4.MAP_OVERRIDE = "1" |
        .Hardware_Override.NODE4.OVERRIDE_MAX_ETH_PORTS = "4" |
        .ClientMeta.CLIENT_NAME_OVERRIDES = "02:00:00:00:00:01=office & lab" |
        .Hardware.MODEL = "previous detected device" | .Hardware.ETH_PORTS = ["eth9"]
    ' "$main_template" > "$SETTINGS_FILE"
    chmod 600 "$SETTINGS_FILE"
    printf '%s\n' retained > "$MERV_BASE/tmp/client_name_override.db"
    orig_meta=$(metadata "$SETTINGS_FILE")
    cp "$SETTINGS_FILE" "$root/retained.json"
    prepare_preserved_files
    install_prepare_staged_settings
    cmp -s "$SETTINGS_FILE" "$root/retained.json" || fail 'preparation touched canonical'
    prepare_install_target
    mkdir "$MERV_BASE"
    # Force the existing tar path and verify it never receives package defaults.
    (
        cp() { return 1; }
        tar() {
            [ ! -e "$INSTALL_STAGED_ROOT/settings/settings.json" ] || fail 'defaults reached tar'
            command tar "$@"
        }
        install_activate_staged_package
    )
    restore_preserved_files
    [ -f "$MERV_BASE/tmp/client_name_override.db" ] || fail 'recovery data absent'
    [ "$(metadata "$SETTINGS_FILE")" = "$orig_meta" ] || fail 'preserved metadata changed'
    jq -e --arg role "$role" --arg node "$node_id" --slurpfile pkg "$repo/settings/settings.json" '
        . == ($pkg[0] |
            .General.IS_NODE = $role | .General.NODE_ID = $node | .General.BOOT_ENABLED = "1" |
            .Nodes.NODE1 = "192.0.2.1" |
            .VLAN.Node_overrides.NODE4.NODE4_Ethernet_ports.NODE4_ETH1_VLAN = "27" |
            .Hardware_Override.NODE4.MAP_OVERRIDE = "1" |
            .Hardware_Override.NODE4.OVERRIDE_MAX_ETH_PORTS = "4" |
            .ClientMeta.CLIENT_NAME_OVERRIDES = "02:00:00:00:00:01=office & lab" |
            .SSH.NODE_SSH_USER = "localadmin" | .SSH.SSH_USER = "localadmin" |
            .SSH.NODE_SSH_PORT = "2222" | .SSH.SSH_PORT = "2222")
    ' "$SETTINGS_FILE" >/dev/null || fail "migration mismatch for IS_NODE=$role"

    # Exercise the existing installer probe wrapper against a synthetic probe.
    mkdir "$MERV_BASE/functions"
    cat > "$MERV_BASE/functions/hw_probe.sh" <<'PROBE'
[ "$HW_SETTINGS_FILE" = "$SETTINGS_FILE" ] &&
    [ "$(json_get_flag IS_NODE "" "$HW_SETTINGS_FILE")" = "$role" ] &&
    json_set_flag PRODUCTID "fixture-probed" "$HW_SETTINGS_FILE"
PROBE
    chmod 755 "$MERV_BASE/functions/hw_probe.sh"
    run_install_hardware_probe
    [ "$RESULT_HARDWARE" = "PASS - fixture-probed" ] || fail 'probe did not publish hardware'
    [ "$(metadata "$SETTINGS_FILE")" = "$orig_meta" ] || fail 'probe changed settings metadata'
    cmp -s "$INSTALL_ROLLBACK_DIR/settings/settings.json" "$root/retained.json" || fail 'rollback input changed'
    rollback_active_installation
    cmp -s "$SETTINGS_FILE" "$root/retained.json" || fail 'rollback failed to restore settings'
done

if [ "$main_template" != "$repo/settings/settings.json" ]; then
    jq -ne --slurpfile old "$main_template" --slurpfile pkg "$repo/settings/settings.json" '
        $old[0] as $main | [$pkg[0] | paths(scalars) as $p |
            select(($main | getpath($p)) == null) | $p] | length | select(. > 0)
    '
fi

init_install invalid
INSTALL_POLICY=preserve
INSTALL_STATE=valid
mkdir -p "$MERV_BASE/settings"
sed 's/"BOOT_ENABLED": "0",/"BOOT_ENABLED": "0",,/' "$repo/settings/settings.json" > "$SETTINGS_FILE"
cp "$SETTINGS_FILE" "$root/invalid.before"
prepare_preserved_files
if install_prepare_staged_settings; then fail 'malformed candidate prepared'; fi
cmp -s "$SETTINGS_FILE" "$root/invalid.before" || fail 'invalid preparation touched canonical'

# Fault at the shared merge boundary with a syntax error that keeps all
# expected section names. The completed candidate gate must still reject it.
init_install invalid_merge
INSTALL_POLICY=preserve
INSTALL_STATE=valid
mkdir -p "$MERV_BASE/settings"
cp "$main_template" "$SETTINGS_FILE"
prepare_preserved_files
(
    merv_settings_merge_preserved() {
        printf '%s\n' '{' '  "General":{},' '  "SSH":{' \
            '    "SSH_USER":"admin",' '    "NODE_SSH_USER":"admin",' \
            '    "SSH_PORT":"22",' '    "NODE_SSH_PORT":"22"' \
            '  },' '  "Nodes":{},' '}' > "$2"
    }
    if install_prepare_staged_settings; then fail 'invalid merge candidate prepared'; fi
)
cmp -s "$SETTINGS_FILE" "$main_template" || fail 'invalid merge touched canonical'

init_install short_copy
install_prepare_staged_settings
prepare_install_target
mkdir "$MERV_BASE"
(
    cp() {
        command cp "$@" || return 1
        printf '%s' '{"truncated":' > "$MERV_BASE/settings/.install-candidate"
    }
    if install_activate_staged_package; then fail 'truncated copy activated'; fi
)
[ ! -e "$SETTINGS_FILE" ] || fail 'invalid copied settings reached canonical path'

init_install credentials
mkdir -p "$MERV_BASE/settings"
cp "$repo/settings/settings.json" "$SETTINGS_FILE"
chmod 600 "$SETTINGS_FILE"
old_inode=$(stat -c %i "$SETTINGS_FILE")
fixture_user=admin
fixture_port=22
install_configure_credentials
[ "$(stat -c %i "$SETTINGS_FILE")" = "$old_inode" ] || fail 'unmodified credentials replaced canonical'
fixture_user=another
fixture_port=2223
install_configure_credentials
[ "$(json_get_flag SSH_PORT "" "$SETTINGS_FILE")" = 2223 ] || fail 'credentials were not published'
[ "$(stat -c %a "$SETTINGS_FILE")" = 600 ] || fail 'credentials settings mode changed'
[ -z "$(find "$MERV_BASE" -name '.install-credentials.*')" ] || fail 'credentials scratch remains'

printf '%s\n' 'BOOT_INSTALLER_SETTINGS_CONTRACT_OK'
