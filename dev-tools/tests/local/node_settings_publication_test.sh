#!/bin/sh
# GROUP=NODES SETTINGS
# COLLISION=0
# R2C local transfer fixtures. Remote commands execute in a scratch directory.
set -e

REPO=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd)
ROOT=$(mktemp -d /tmp/mervlan-r2c.XXXXXX)
trap 'rm -rf "$ROOT"' 0
trap 'exit 1' 1 2 15
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }

mkdir -p "$ROOT/bin" "$ROOT/local/settings" "$ROOT/public"
shell_bin=$(readlink "/proc/$$/exe")
ln -s "$shell_bin" "$ROOT/bin/sh"
case "${shell_bin##*/}" in
    busybox*) for applet in awk sed cat wc; do ln -s "$shell_bin" "$ROOT/bin/$applet"; done ;;
esac
cat > "$ROOT/bin/nvram" <<'EOF'
#!/bin/sh
case "${1:-}:${2:-}" in
    get:jffs2_on|get:jffs2_scripts) printf '1\n'; exit 0 ;;
esac
exit 0
EOF
chmod 700 "$ROOT/bin/nvram"
export PATH="$ROOT/bin:$PATH"

MERV_BASE="$ROOT/local"
TMPDIR="$ROOT/tmp"
SETTINGS_FILE="$MERV_BASE/settings/settings.json"
VAR_SETTINGS_LOADED=1
LIB_OWNER_LOCK_LOADED=1
LIB_RADIO_LOADED=1
MERV_MAX_NODES=10
SSH_KEY="$ROOT/dummy"
MERV_SSH_PRECHECK_MAC=fixture MERV_SSH_PRECHECK_PORT=22 MERV_SSH_PRECHECK_USER=fixture
. "$REPO/settings/lib_identity.sh"
. "$REPO/settings/lib_mervqt.sh"
. "$REPO/settings/lib_json.sh"
. "$REPO/settings/lib_node_jobs.sh"
. "$REPO/settings/lib_ssh.sh"

load_function() { sed -n "/^$2()/,/^}/p" "$REPO/functions/$1.sh"; }
for fn in execute_stream_settings sync_settings_conf_for_node execute_prepare_job; do
    eval "$(load_function execute_nodes "$fn")"
done
for fn in sync_job_tmp_path sync_expected_path copy_file_to_node sync_exact_file_contract \
          set_node_flag_remote activate_staged_node_settings_only; do
    eval "$(load_function sync_nodes "$fn" | sed "s@/www/user/mervlan/settings@$ROOT/public@g")"
done
eval "$(sed -n '/^sync_verify_batch_manifest()/,/^verify_batch_on_node()/p' "$REPO/functions/sync_nodes.sh" | sed '$d')"

merv_is_valid_node_id() { case "$1" in [1-9]|10) return 0 ;; *) return 1 ;; esac; }

write_main() {
    cat <<'JSON'
{
  "General": {
    "IS_NODE": "0",
    "NODE_ID": "none",
    "HEAL_CRON_MINUTES": "45"
  },
  "Nodes": {
    "NODE1": "192.0.2.1",
    "NODE2": "192.0.2.2",
    "NODE2_ROLE": "aimesh",
    "NODE2_WAN_NATIVE_IP": "198.51.100.2"
  },
  "VLAN": {
    "VLAN_01": "10",
    "WAN_NATIVE_NODE2": "20",
    "NODE2_ETH1_VLAN": "30",
    "Trunks": {
      "TRUNK1": "1",
      "TAGGED_TRUNK1": "10"
    }
  },
  "Hardware": {
    "MODEL": "MAIN",
    "MAX_SSIDS": "4"
  },
  "Hardware_Override": {
    "NODE2": {
      "MAP_OVERRIDE": "1",
      "OVERRIDE_WAN": "eth3"
    }
  }
}
JSON
}

for slot in 1 2; do
    mkdir -p "$ROOT/node$slot/settings"
    ln -s "$REPO/settings/lib_json.sh" "$ROOT/node$slot/settings/lib_json.sh"
    cat > "$ROOT/node$slot/settings/settings.json" <<JSON
{
  "Hardware": {
    "MODEL": "NODE$slot",
    "MAX_SSIDS": "2"
  }
}
JSON
done
write_main > "$SETTINGS_FILE"

info() { :; }; error() { :; }; dbg_log() { :; }; dbg_var() { :; }
test_ssh_connection() { :; }
merv_node_resolve_endpoint() { printf '%s\n' "$2"; }
merv_ssh_precheck() { :; }
merv_ssh_precheck_cache_matches() { :; }
merv_ssh_prepare_known_host() { :; }
merv_ssh_release_known_host() { :; }
merv_ssh_exec() {
    local cmd
    printf 'exec %s\n' "$1" >> "$ROOT/sessions"
    cmd=$(printf '%s\n' "$3" | sed "s@$MERV_BASE@$ROOT/node$1@g")
    MERV_BASE="$ROOT/node$1" sh -c "$cmd"
}
merv_ssh_client_run() {
    local slot="${5##*.}" cmd
    printf 'stream %s\n' "$slot" >> "$ROOT/sessions"
    cmd=$(printf '%s\n' "$6" | sed "s@$MERV_BASE@$ROOT/node$slot@g")
    if [ -n "${HIDE_HASH_UTILS:-}" ]; then
        cmd="type() { case \",$HIDE_HASH_UTILS,\" in *\",\$1,\"*) return 1 ;; esac; command -v \"\$1\" >/dev/null 2>&1; }; $cmd"
    fi
    if [ -n "${MANIFEST_REMOTE_PREFIX:-}" ]; then
        cmd="$MANIFEST_REMOTE_PREFIX
$cmd"
    fi
    case "${TRANSFER:-}" in
        source-error) { head -c 20; return 1; } | sh -c "$cmd" ;;
        short) head -c 30 | sh -c "$cmd" ;;
        corrupt) sed 's/"MODEL"/"MODXL"/' | sh -c "$cmd" ;;
        offline) return 1 ;;
        no-receipt) return 0 ;;
        wrong-count) sh -c "$cmd" | sed 's/^SYNC_BATCH_EXACT_OK|.*/SYNC_BATCH_EXACT_OK|99/' ;;
        invalid-manifest) sed '1s/|[0-9][0-9]*|/|x|/' | sh -c "$cmd" ;;
        *) sh -c "$cmd" ;;
    esac
}

# One real bounded pool with one successful and one incomplete node transfer.
merv_node_list "$SETTINGS_FILE" > "$ROOT/nodes"
cp "$ROOT/node2/settings/settings.json" "$ROOT/node2.before"
prepare_fixture() {
    case "$1" in 2) TRANSFER=short ;; esac
    execute_prepare_job "$@"
}
pool="$TMPDIR/node_jobs/prepare"
if mnj_pool_run "$pool" prepare 2 15 "$ROOT/nodes" prepare_fixture; then fail 'pool accepted short stream'; fi
mnj_result_validate "$pool/node_1/result" 1 prepare && [ "$MNJ_RESULT_STATE" = ok ] || fail 'NODE1 result'
mnj_result_validate "$pool/node_2/result" 2 prepare && [ "$MNJ_RESULT_STATE" = failed ] || fail 'NODE2 result'
cmp -s "$ROOT/node2.before" "$ROOT/node2/settings/settings.json" || fail 'short stream replaced NODE2'
[ "$(wc -l < "$ROOT/sessions")" -eq 6 ] || fail 'Execute used extra settings sessions'

MERV_NODE_JOB_DIR="$TMPDIR/node_jobs/direct"
mkdir -p "$MERV_NODE_JOB_DIR"
node2="$ROOT/node2/settings/settings.json"
for fault in source-error corrupt offline no-receipt; do
    if TRANSFER="$fault" execute_prepare_job 2 192.0.2.2; then fail "Execute accepted $fault"; fi
    cmp -s "$ROOT/node2.before" "$node2" || fail "$fault changed NODE2"
done
(
    # Lose the source after metadata was captured, before SSH opens stdin.
    sha256sum() {
        command sha256sum "$@" || return 1
        rm "$MERV_NODE_JOB_DIR/settings.prepared"
    }
    before=$(grep -c '^stream ' "$ROOT/sessions")
    if execute_prepare_job 2 192.0.2.2; then fail 'Execute accepted unreadable source'; fi
    [ "$(grep -c '^stream ' "$ROOT/sessions")" -eq "$before" ] || fail 'unreadable source opened a session'
    cmp -s "$ROOT/node2.before" "$node2" || fail 'unreadable source changed NODE2'
)
cp "$SETTINGS_FILE" "$ROOT/main.before"
printf 'trailing invalid JSON\n' >> "$SETTINGS_FILE"
before=$(grep -c '^stream ' "$ROOT/sessions")
if execute_prepare_job 2 192.0.2.2; then fail 'invalid MAIN candidate accepted'; fi
[ "$(grep -c '^stream ' "$ROOT/sessions")" -eq "$before" ] || fail 'invalid settings were sent'
cmp -s "$ROOT/node2.before" "$node2" || fail 'invalid MAIN settings changed NODE2'
cp "$ROOT/main.before" "$SETTINGS_FILE"

# Probe malformed settings introduced by the final Hardware merge, after the
# shared setters have already accepted the MAIN document.
sed 's/"MAX_SSIDS": "2"/"MAX_SSIDS": invalid/' "$node2" > "$ROOT/node2.invalid"
sed 's/"TRUNK1": "1"/"TRUNK1": "0"/' "$SETTINGS_FILE" > "$ROOT/no-trunks"
if mnj_prepare_node_settings "$ROOT/no-trunks" 2 "$ROOT/invalid-result" "$ROOT/node2.invalid"; then
    fail 'invalid final Hardware merge accepted'
fi
[ ! -e "$ROOT/invalid-result" ] || fail 'invalid projection published'

execute_prepare_job 2 192.0.2.2 || fail 'complete Execute stream'
cmp -s "$ROOT/main.before" "$SETTINGS_FILE" || fail 'Execute changed MAIN settings'
[ "$(json_get_flag IS_NODE unknown "$SETTINGS_FILE")" = 0 ] || fail 'MAIN role'
[ "$(json_get_flag NODE_ID unknown "$node2")" = 2 ] || fail 'NODE2 identity'
[ "$(json_get_hw_value MODEL unknown "$node2")" = NODE2 ] || fail 'NODE2 hardware'
[ "$(json_get_section_value General HEAL_CRON_MINUTES "$node2")" = 45 ] || fail 'Execute projection lost Heal interval'
for pair in NODE2_ROLE:aimesh NODE2_WAN_NATIVE_IP:198.51.100.2 WAN_NATIVE_NODE2:20 NODE2_ETH1_VLAN:30 OVERRIDE_WAN:eth3; do
    [ "$(json_get_flag "${pair%:*}" unknown "$node2")" = "${pair#*:}" ] || fail "projection lost $pair"
done
[ "$(json_get_section2_value VLAN Trunks TRUNK1 "$node2")" = 0 ] || fail 'Execute projection enabled a NODE LAN trunk'
[ "$(json_get_section2_value VLAN Trunks TAGGED_TRUNK1 "$node2")" = none ] || fail 'Execute projection retained MAIN trunk VLANs'
if find "$ROOT/node1" "$ROOT/node2" "$pool" "$MERV_NODE_JOB_DIR" \
    \( -name 'settings.json.tmp.*' -o -name 'settings.prepared*' -o -name 'settings.hardware' -o -name 'settings.jffs' \) | grep -q .; then
    fail 'Execute left a settings temporary file'
fi
printf 'PASS: Execute, invalid candidates, failed reads/streams, per-node results and cleanup\n'

# Exercise fallback providers without exposing host SHA-256 utilities.
mkdir "$ROOT/hash-bin"
for applet in wc cat sed sh rm mv; do
    ln -s "$(command -v "$applet")" "$ROOT/hash-bin/$applet"
done
REAL_OPENSSL=$(command -v openssl)
cat > "$ROOT/hash-bin/openssl" <<EOF
#!/bin/sh
printf 'openssl\n' >> "$ROOT/hash-hits"
exec '$REAL_OPENSSL' "\$@"
EOF
chmod 700 "$ROOT/hash-bin/openssl"
cp "$node2" "$ROOT/prepared"
if (PATH="$ROOT/hash-bin"; type sha256sum >/dev/null 2>&1); then
    # BusyBox standalone builds resolve built-in applets even when excluded from
    # PATH; use a subshell type-shim to exercise both fallback providers.
    (
        : > "$ROOT/hash-hits"
        PATH="$ROOT/hash-bin"
        type() {
            case ",${HIDE_HASH_UTILS:-}," in *",$1,"*) return 1 ;; esac
            command -v "$1" >/dev/null 2>&1
        }
        HIDE_HASH_UTILS=sha256sum,md5sum mnj_settings_file_contract "$ROOT/prepared" || fail 'BusyBox openssl fallback contract'
        [ "$MNJ_SETTINGS_ALGO" = sha256 ] || fail 'BusyBox openssl provider selection'
        HIDE_HASH_UTILS=sha256sum,md5sum execute_stream_settings 2 192.0.2.2 "$ROOT/prepared" "$MERV_BASE/settings/settings.json" ||
            fail 'BusyBox openssl fallback receiver'
        [ "$(grep -c '^openssl$' "$ROOT/hash-hits")" -ge 2 ] || fail 'BusyBox openssl fallback was not reached on both sender and receiver'

        _openssl_before=$(grep -c '^openssl$' "$ROOT/hash-hits")
        HIDE_HASH_UTILS=sha256sum mnj_settings_file_contract "$ROOT/prepared" || fail 'BusyBox md5 fallback contract'
        [ "$MNJ_SETTINGS_ALGO" = md5 ] || fail 'BusyBox md5 provider selection'
        [ "${#MNJ_SETTINGS_DIGEST}" -eq 32 ] || fail 'BusyBox md5 digest length'
        HIDE_HASH_UTILS=sha256sum execute_stream_settings 2 192.0.2.2 "$ROOT/prepared" "$MERV_BASE/settings/settings.json" ||
            fail 'BusyBox md5 fallback receiver'
        [ "$(grep -c '^openssl$' "$ROOT/hash-hits")" -eq "$_openssl_before" ] || fail 'BusyBox md5 path fell back to openssl'
    )
    printf 'PASS: OpenSSL SHA-256 and md5sum fallback providers (BusyBox exercised)\n'
else
    : > "$ROOT/hash-hits"
    for algo in sha256 md5; do
        if [ "$algo" = md5 ]; then
            REAL_MD5=$(command -v md5sum)
            cat > "$ROOT/hash-bin/md5sum" <<EOF
#!/bin/sh
printf 'md5sum\n' >> "$ROOT/hash-hits"
exec '$REAL_MD5' "\$@"
EOF
            chmod 700 "$ROOT/hash-bin/md5sum"
        fi
        PATH="$ROOT/hash-bin" mnj_settings_file_contract "$ROOT/prepared" || fail "$algo fallback contract"
        [ "$MNJ_SETTINGS_ALGO" = "$algo" ] || fail "$algo provider selection"
        PATH="$ROOT/hash-bin" execute_stream_settings 2 192.0.2.2 "$ROOT/prepared" "$MERV_BASE/settings/settings.json" ||
            fail "$algo fallback receiver"
    done
    [ "$(grep -c '^openssl$' "$ROOT/hash-hits")" -ge 2 ] || fail 'openssl fallback was not reached'
    [ "$(grep -c '^md5sum$' "$ROOT/hash-hits")" -ge 2 ] || fail 'md5sum fallback was not reached'
    printf 'PASS: OpenSSL SHA-256 and md5sum fallback providers\n'
fi

DRY_RUN=no
(
    REMOTE_MERV_BASE="$ROOT/manifest-stage"
    mkdir -p "$REMOTE_MERV_BASE/settings"
    manifest_files='settings/first.sh settings/second.sh'
    local_first="$MERV_BASE/settings/first.sh"
    staged_first="$REMOTE_MERV_BASE/settings/first.sh"
    printf 'first\n' > "$local_first"
    printf 'second\n' > "$MERV_BASE/settings/second.sh"
    cp "$local_first" "$MERV_BASE/settings/second.sh" "$REMOTE_MERV_BASE/settings/"
    error() { printf '%s\n' "$*" > "$ROOT/manifest-error"; }
    verify_manifest() { sync_verify_batch_manifest 192.0.2.2 2 "$manifest_files"; }
    accept_manifest() {
        verify_manifest || fail "manifest rejected $1"
        printf 'PASS: manifest %s\n' "$1"
    }
    reject_manifest() {
        : > "$ROOT/manifest-error"
        if verify_manifest; then fail "manifest accepted $1"; fi
        grep -Fq "$2" "$ROOT/manifest-error" || fail "unexpected failure for $1"
        printf 'PASS: manifest rejects %s\n' "$1"
    }

    accept_manifest 'two exact SHA-256 files'
    printf 'larger\n' > "$staged_first"
    reject_manifest 'size mismatch' '(size)'
    printf 'other\n' > "$staged_first"
    reject_manifest 'same-size digest mismatch' '(digest)'
    rm "$staged_first"
    reject_manifest 'missing file' '(missing)'
    : > "$staged_first"
    reject_manifest 'empty file' '(missing)'
    cp "$local_first" "$staged_first"

    MANIFEST_REMOTE_PREFIX='wc() { command wc "$@"; return 1; }' \
        reject_manifest 'failed NODE wc with correct output' '(size)'
    MANIFEST_REMOTE_PREFIX='wc() { printf "noise "; command wc "$@"; }' \
        reject_manifest 'malformed NODE wc output' '(size)'
    MANIFEST_REMOTE_PREFIX='sha256sum() { command sha256sum "$@"; return 1; }' \
        reject_manifest 'failed NODE hash with correct output' '(digest)'
    MANIFEST_REMOTE_PREFIX='sha256sum() { command sha256sum "$@"; printf "junk\n"; }' \
        reject_manifest 'extra NODE hash output' '(digest)'
    MANIFEST_REMOTE_PREFIX='sha256sum() { printf "abcd  -\n"; }' \
        reject_manifest 'incomplete NODE digest' '(digest)'
    MANIFEST_REMOTE_PREFIX='wc() { printf "   "; command wc "$@"; }
sha256sum() { command sha256sum "$@" | sed "s/  -$/ *-/"; }' \
        accept_manifest 'padded byte count and binary digest marker'

    HIDE_HASH_UTILS=sha256sum,openssl reject_manifest 'missing NODE digest tool' '(digest-tool)'
    HIDE_HASH_UTILS=sha256sum accept_manifest 'NODE OpenSSL SHA-256'
    HIDE_HASH_UTILS=sha256sum \
        MANIFEST_REMOTE_PREFIX='openssl() { command openssl "$@" | sed "s/^SHA2-256(stdin)=/SHA256(stdin)=/"; }' \
        accept_manifest 'NODE OpenSSL legacy SHA256 label'
    HIDE_HASH_UTILS=sha256sum MANIFEST_REMOTE_PREFIX='openssl() { command openssl "$@"; return 1; }' \
        reject_manifest 'failed NODE OpenSSL with correct output' '(digest)'
    (
        merv_has() { [ "$1" != sha256sum ] && type "$1" >/dev/null 2>&1; }
        HIDE_HASH_UTILS=openssl accept_manifest 'MAIN and NODE md5sum'
        [ "$SYNC_VERIFY_ALGO" = md5 ] || fail 'MAIN md5sum selection was not reached'
        HIDE_HASH_UTILS=md5sum accept_manifest 'NODE OpenSSL MD5'
    )
    (
        sha256sum() { command sha256sum "$@"; return 1; }
        reject_manifest 'failed MAIN hash with correct output' 'Could not create an exact local digest contract'
    )
    TRANSFER=invalid-manifest reject_manifest 'invalid manifest field' '(invalid-contract)'
    TRANSFER=wrong-count reject_manifest 'wrong receipt count' 'returned no valid result'
    TRANSFER=no-receipt reject_manifest 'missing receipt' 'returned no valid result'
)

SYNC_STAGE_DIRS_PREPARED=1
REMOTE_MERV_BASE="$ROOT/stage"
REMOTE_ACTIVE_MERV_BASE="$MERV_BASE"
FILES_TO_COPY_CHMOD_644=settings/settings.json
FILES_TO_COPY_CHMOD=''
pub="$ROOT/public/settings.json"
ln -s ../node2/settings/settings.json "$pub"
link_inode=$(stat -c %i "$pub")
export MERV_BASE
breadcrumb=$(sync_expected_path 2)
for projection in truncated invalid-staged wrong-identity symlink regular; do
    mkdir -p "$REMOTE_MERV_BASE/settings"
    ln -sf "$REPO/settings/lib_json.sh" "$REMOTE_MERV_BASE/settings/lib_json.sh"
    if [ "$projection" = truncated ]; then
        TRANSFER=short copy_file_to_node 192.0.2.2 settings/settings.json 2 || fail 'short fixture did not stage'
        if sync_verify_batch_manifest 192.0.2.2 2 settings/settings.json; then fail 'Sync accepted short stage'; fi
        [ -s "$breadcrumb" ] || fail 'failed verification consumed the settings breadcrumb'
        continue
    fi
    copy_file_to_node 192.0.2.2 settings/settings.json 2 || fail 'Sync staged transfer'
    if [ "$projection" = invalid-staged ]; then
        cp "$breadcrumb" "$ROOT/breadcrumb.good"
        for fault in malformed-size extra-line empty; do
            case "$fault" in
                malformed-size) sed '2s/^/x/' "$ROOT/breadcrumb.good" > "$breadcrumb" ;;
                extra-line) printf '\n' >> "$breadcrumb" ;;
                empty) : > "$breadcrumb" ;;
            esac
            if sync_verify_batch_manifest 192.0.2.2 2 settings/settings.json; then fail "Sync accepted $fault breadcrumb"; fi
            [ -f "$breadcrumb" ] || fail "$fault rejection removed the breadcrumb"
            cp "$ROOT/breadcrumb.good" "$breadcrumb"
            printf 'PASS: manifest rejects %s breadcrumb\n' "$fault"
        done
    fi
    sync_verify_batch_manifest 192.0.2.2 2 settings/settings.json || fail 'Sync staged verification'
    [ ! -e "$breadcrumb" ] || fail 'verified settings breadcrumb was not consumed'
    if [ "$projection" = invalid-staged ]; then
        printf 'invalid JSON after transfer verification\n' >> "$REMOTE_MERV_BASE/settings/settings.json"
        if set_node_flag_remote 192.0.2.2 2; then fail 'Full Sync accepted invalid staged settings'; fi
        continue
    fi
    if [ "$projection" = wrong-identity ]; then
        write_main > "$REMOTE_MERV_BASE/settings/settings.json"
        rm "$REMOTE_MERV_BASE/settings/lib_json.sh"
        cp "$REPO/settings/lib_json.sh" "$REMOTE_MERV_BASE/settings/lib_json.sh"
        printf '\njson_set_section_value() { return 0; }\n' >> "$REMOTE_MERV_BASE/settings/lib_json.sh"
        if set_node_flag_remote 192.0.2.2 2; then fail 'Full Sync accepted incorrect staged identity'; fi
        continue
    fi
    set_node_flag_remote 192.0.2.2 2 || fail 'Full Sync final staged validation'
    [ "$(stat -c %a "$REMOTE_MERV_BASE/settings/settings.json")" = 644 ] || fail 'Full Sync staged mode'
    if [ "$projection" = regular ]; then
        rm "$pub"
        printf 'legacy settings\n' > "$pub"
    fi
    activate_staged_node_settings_only 192.0.2.2 2 "$REMOTE_MERV_BASE" || fail 'settings-only activation'
    [ ! -e "$REMOTE_MERV_BASE" ] || fail 'settings-only stage left behind'
    [ "$(stat -c %a "$node2")" = 600 ] || fail 'settings-only canonical mode'
    [ "$(json_get_section_value General HEAL_CRON_MINUTES "$node2")" = 45 ] || fail 'settings-only Sync lost Heal interval'
    [ "$(json_get_section2_value VLAN Trunks TRUNK1 "$node2")" = 0 ] || fail 'settings-only Sync enabled a NODE LAN trunk'
    [ "$(json_get_section2_value VLAN Trunks TAGGED_TRUNK1 "$node2")" = none ] || fail 'settings-only Sync retained MAIN trunk VLANs'
    cmp -s "$node2" "$pub" || fail 'public settings differ from canonical'
    case "$projection" in
        symlink) [ -L "$pub" ] && [ "$(stat -c %i "$pub")" = "$link_inode" ] || fail 'public symlink replaced' ;;
        regular) [ ! -L "$pub" ] && [ "$(stat -c %a "$pub")" = 644 ] || fail 'legacy public copy mode' ;;
    esac
done
[ ! -e "$(sync_expected_path 2)" ] || fail 'expected-settings breadcrumb left behind'
printf 'PASS: staged Sync verification, final syntax and identity gates, 0644 and 0600 modes, public link and legacy copy\n'
printf 'NODE_SETTINGS_PUBLICATION_TEST_PASS shell=%s\n' "${shell_bin##*/}"
