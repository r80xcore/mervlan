#!/bin/sh
# ---- merv: portable `command -v` replacement ----
if ! type merv_has >/dev/null 2>&1; then
  merv_has() { type "$1" >/dev/null 2>&1; }
  merv_cmd() {
    _merv_c="$1"
    case "$_merv_c" in
      */*) [ -x "$_merv_c" ] && { printf '%s\n' "$_merv_c"; return 0; } ;;
    esac
    _merv_oldIFS="$IFS"; IFS=:
    for _merv_d in $PATH; do
      [ -z "$_merv_d" ] && _merv_d="."
      [ -x "$_merv_d/$_merv_c" ] && { IFS="$_merv_oldIFS"; printf '%s\n' "$_merv_d/$_merv_c"; return 0; }
    done
    IFS="$_merv_oldIFS"
    return 1
  }
fi
# ---- end shim ----
#
# MerVLAN Full Cleanup
# Cleaner protocol: phase6-v1
#
# Standalone, local-only cleanup for MerVLAN installations. This script does
# not source any MerVLAN code and can thus be used to clean up broken or
# problematic installations caused by updates or other kind of scenarios.
# Run it locally on MAIN and separately on each node that must be cleaned.
#
# It removes MerVLAN files, durable state, locks, hooks, known CRU jobs, web
# publication, runtime ebtables chains, and known transient workspaces.
# Retained backup archives are optional. External administrator files such as
# /root/.ssh/authorized_keys are deliberately outside the ownership boundary.
#
# Reboot before reinstalling MerVLAN. Firmware-managed bridge/VLAN state is
# intentionally cleared by reboot rather than deleting unrelated live network
# configuration blindly.

PATH="/usr/sbin:/usr/bin:/sbin:/bin:${PATH:-}"
export PATH
umask 077

LOGTAG="MerVLAN-Cleanup"
BACKUP_ROOT="/jffs/addons/mervlan_backups"
CUSTOM_SETTINGS="/jffs/addons/custom_settings.txt"
SERVICES_START="/jffs/scripts/services-start"
SERVICE_EVENT="/jffs/scripts/service-event"
MENU_TREE_TMP="/tmp/menuTree.js"
MENU_TREE_TARGET="/www/require/modules/menuTree.js"

# Fixed MerVLAN-owned roots/files.
MERVLAN_OWNED_PATHS="
/jffs/addons/mervlan
/jffs/addons/mervlan_state
/jffs/addons/mervlan.asp
/jffs/addons/mervlan-test-run
/www/user/mervlan
/www/user/merlin_vlan_manager
/www/user/mervlan-test-run
/tmp/var/wwwext/mervlan
/tmp/var/wwwext/merlin_vlan_manager
/tmp/var/wwwext/mervlan-test-run
/tmp/mervlan_tmp
/tmp/mervlan_staging
/tmp/mervlan_recovery
/tmp/mervlan_tpls
/tmp/mervlan-installer-last.log
"

# Explicit transient patterns. Only these patterns are ever expanded.
MERVLAN_OWNED_GLOBS="
/jffs/addons/.mervlan-install-rollback.*
/jffs/addons/.mervlan-install-incomplete.*
/tmp/mervlan_autonodes.*
/tmp/mervlan_selected_nodes.*
/tmp/mervlan-uninstall-hooks.*
/tmp/menuTree.mervlan-test.*
/tmp/merv_tpl.*
"

# The persistent/volatile split is used by the shared-hook safety gate below.
# The combined lists above remain the authoritative residue-verification and
# allowlist inventory. Runtime web publication under /tmp may be removed even
# when persistent destruction must be held back.
MERVLAN_PERSISTENT_PATHS="
/jffs/addons/mervlan
/jffs/addons/mervlan_state
/jffs/addons/mervlan.asp
/jffs/addons/mervlan-test-run
/www/user/mervlan
/www/user/merlin_vlan_manager
/www/user/mervlan-test-run
"

MERVLAN_VOLATILE_PATHS="
/tmp/var/wwwext/mervlan
/tmp/var/wwwext/merlin_vlan_manager
/tmp/var/wwwext/mervlan-test-run
/tmp/mervlan_tmp
/tmp/mervlan_staging
/tmp/mervlan_recovery
/tmp/mervlan_tpls
/tmp/mervlan-installer-last.log
"

MERVLAN_PERSISTENT_GLOBS="
/jffs/addons/.mervlan-install-rollback.*
/jffs/addons/.mervlan-install-incomplete.*
"

MERVLAN_VOLATILE_GLOBS="
/tmp/mervlan_autonodes.*
/tmp/mervlan_selected_nodes.*
/tmp/mervlan-uninstall-hooks.*
/tmp/menuTree.mervlan-test.*
/tmp/merv_tpl.*
"

# No backup/recovery partial is deleted by name or glob. Transaction evidence
# is inventoried before admission; exact completed archives are considered for
# DELETE only after independent integrity and reference checks.
MERVLAN_BACKUP_STALE_GLOBS=""

MERVLAN_CRON_NAMES="
mervlan_health
MerVLANLiveTestGuard
"

MERVLAN_EBTABLES_CHAINS="
MERV_QT
MERV_MAC
MERV_DHCP_HOLD
"

FAILURES=0
WARNINGS=0
KEEP_BACKUPS=1
BACKUPS_DELETION_SKIPPED=0
BACKUP_ROOT_RETAINED_BY_POLICY=0
BACKUP_INVENTORY_VALID=0
BACKUP_ROOT_WAS_PRESENT=0
BACKUP_REPORT_EMITTED=0
BACKUP_DELETION_STARTED=0
BACKUP_ROOT_DELETE_SAFE=0
BACKUP_DELETE_IDS=
BACKUP_RETAINED_REPORT=
BACKUP_DELETED_REPORT=
BACKUP_UNCLASSIFIED_COUNT=0
CLEANUP_RETAINED_TMP_REPORT=
CLEANUP_FINAL_EVIDENCE_VALID=1
HOOKS_CLEAN=1
RELOCATED_SELF=""
WORK_DIR=""
SHARED_TMP_FILES=""
DISCOVERED_WEB_PAGE=""
LEGACY_WEB_PAGE=""
EBTABLES_BIN=""
CRU_BIN=""

log() {
    printf '%s\n' "$*"
    if merv_has logger >/dev/null 2>&1; then
        logger -t "$LOGTAG" "$*" 2>/dev/null || :
    fi
}

warn() {
    WARNINGS=$((WARNINGS + 1))
    log "[cleanup] WARNING: $*"
}

fail() {
    FAILURES=$((FAILURES + 1))
    log "[cleanup] ERROR: $*"
}

path_exists() {
    [ -e "$1" ] || [ -L "$1" ]
}

owned_path_allowed() {
    case "$1" in
        /jffs/addons/mervlan|/jffs/addons/mervlan/*|\
        /jffs/addons/mervlan_state|/jffs/addons/mervlan_state/*|\
        /jffs/addons/mervlan.asp|\
        /jffs/addons/mervlan-test-run|/jffs/addons/mervlan-test-run/*|\
        /jffs/addons/.mervlan-install-rollback.*|\
        /jffs/addons/.mervlan-install-incomplete.*|\
        /www/user/mervlan|/www/user/mervlan/*|\
        /www/user/merlin_vlan_manager|/www/user/merlin_vlan_manager/*|\
        /www/user/mervlan-test-run|/www/user/mervlan-test-run/*|\
        /tmp/var/wwwext/mervlan|/tmp/var/wwwext/mervlan/*|\
        /tmp/var/wwwext/merlin_vlan_manager|/tmp/var/wwwext/merlin_vlan_manager/*|\
        /tmp/var/wwwext/mervlan-test-run|/tmp/var/wwwext/mervlan-test-run/*|\
        /tmp/mervlan_tmp|/tmp/mervlan_tmp/*|\
        /tmp/mervlan_staging|/tmp/mervlan_staging/*|\
        /tmp/mervlan_recovery|/tmp/mervlan_recovery/*|\
        /tmp/mervlan_tpls|/tmp/mervlan_tpls/*|\
        /tmp/mervlan-installer-last.log|\
        /tmp/mervlan_autonodes.*|/tmp/mervlan_selected_nodes.*|\
        /tmp/mervlan-uninstall-hooks.*|/tmp/menuTree.mervlan-test.*|\
        /tmp/merv_tpl.*)
            return 0 ;;
        *)  return 1 ;;
    esac
}

safe_rm_owned_path() {
    _srp_path="$1"
    [ -n "$_srp_path" ] || return 0
    owned_path_allowed "$_srp_path" || {
        fail "Refusing unrecognized cleanup path: $_srp_path"
        return 1
    }
    path_exists "$_srp_path" || return 0

    # /jffs/addons/mervlan.asp is a legacy nominal-file target, not an owned
    # directory root. Never let an unexpected directory (or another unusual
    # object) turn this exact path into a recursive deletion target.
    case "$_srp_path" in
        /jffs/addons/mervlan.asp)
            if [ -L "$_srp_path" ]; then
                if rm -f "$_srp_path" 2>/dev/null; then
                    log "[cleanup] Removed legacy MerVLAN web file link: $_srp_path"
                    return 0
                fi
                fail "Could not remove legacy MerVLAN web file link: $_srp_path"
                return 1
            fi
            if [ -f "$_srp_path" ]; then
                if rm -f "$_srp_path" 2>/dev/null; then
                    log "[cleanup] Removed legacy MerVLAN web file: $_srp_path"
                    return 0
                fi
                fail "Could not remove legacy MerVLAN web file: $_srp_path"
                return 1
            fi
            if [ -d "$_srp_path" ]; then
                fail "Refusing to recursively remove directory obstruction: $_srp_path"
            else
                fail "Refusing to remove non-file legacy target obstruction: $_srp_path"
            fi
            return 1
            ;;
    esac

    if rm -rf "$_srp_path" 2>/dev/null; then
        log "[cleanup] Removed: $_srp_path"
    else
        fail "Could not remove: $_srp_path"
        return 1
    fi
}

cleanup_work() {
    _cw_rc=0
    for _cwt_file in $SHARED_TMP_FILES; do
        case "$_cwt_file" in
            /jffs/scripts/.mervlan-cleanup.*|/jffs/addons/.mervlan-cleanup.*)
                if ! rm -f "$_cwt_file" 2>/dev/null || path_exists "$_cwt_file"; then
                    fail "Could not remove cleanup temporary: $_cwt_file"
                    _cw_rc=1
                fi
                ;;
        esac
    done
    if [ "$_cw_rc" -eq 0 ]; then SHARED_TMP_FILES=""; fi
    case "$WORK_DIR" in
        /tmp/.mervlan-full-cleanup.*)
            if ! rm -rf "$WORK_DIR" 2>/dev/null || path_exists "$WORK_DIR"; then
                fail "Could not remove cleanup work directory: $WORK_DIR"
                _cw_rc=1
            else
                WORK_DIR=""
            fi
            ;;
    esac
    case "$RELOCATED_SELF" in
        /tmp/.mervlan-full-cleanup.*.sh)
            if ! rm -f "$RELOCATED_SELF" 2>/dev/null || path_exists "$RELOCATED_SELF"; then
                fail "Could not remove relocated cleaner: $RELOCATED_SELF"
                _cw_rc=1
            else
                RELOCATED_SELF=""
            fi
            ;;
        "") ;;
        *) fail "Refusing unrecognized relocated cleaner path"; _cw_rc=1 ;;
    esac
    return "$_cw_rc"
}

# Replace a validated shared file atomically. The temporary is created beside
# the destination so BusyBox mv can perform a same-filesystem rename. cp -p
# first copies the original mode/owner, then cat writes only the temporary; a
# failed write therefore cannot truncate the live shared file. Callers must
# validate the complete source before entering this helper.
atomic_replace_shared_file() {
    _ars_source="$1"
    _ars_dest="$2"
    [ -f "$_ars_source" ] || {
        fail "Atomic replacement source is not a regular file: $_ars_source"
        return 1
    }
    [ -f "$_ars_dest" ] || {
        fail "Atomic replacement destination is not a regular file: $_ars_dest"
        return 1
    }
    [ ! -L "$_ars_dest" ] || {
        fail "Refusing to atomically replace symlinked shared file: $_ars_dest"
        return 1
    }

    _ars_dir="$(dirname "$_ars_dest" 2>/dev/null)"
    _ars_base="$(basename "$_ars_dest" 2>/dev/null)"
    _ars_stamp="$(date +%s 2>/dev/null || printf '0')"
    case "$_ars_stamp" in ''|*[!0-9]*) _ars_stamp=0 ;; esac
    _ars_try=0
    while [ "$_ars_try" -le 9 ]; do
        _ars_tmp="$_ars_dir/.mervlan-cleanup.$_ars_base.$_ars_stamp.$$.$_ars_try"
        if [ ! -e "$_ars_tmp" ] && [ ! -L "$_ars_tmp" ]; then
            break
        fi
        _ars_try=$((_ars_try + 1))
    done
    if [ "$_ars_try" -gt 9 ]; then
        fail "Could not allocate an atomic replacement temporary for $_ars_dest"
        return 1
    fi
    SHARED_TMP_FILES="$SHARED_TMP_FILES $_ars_tmp"

    if ! cp -p "$_ars_dest" "$_ars_tmp" 2>/dev/null; then
        rm -f "$_ars_tmp" 2>/dev/null || :
        fail "Could not preserve mode/ownership for shared replacement: $_ars_dest"
        return 1
    fi
    if ! cat "$_ars_source" >"$_ars_tmp" 2>/dev/null; then
        rm -f "$_ars_tmp" 2>/dev/null || :
        fail "Could not write atomic shared replacement: $_ars_dest"
        return 1
    fi
    [ ! -L "$_ars_dest" ] || {
        rm -f "$_ars_tmp" 2>/dev/null || :
        fail "Shared file became a symlink before replacement: $_ars_dest"
        return 1
    }
    if ! mv -f "$_ars_tmp" "$_ars_dest" 2>/dev/null; then
        rm -f "$_ars_tmp" 2>/dev/null || :
        fail "Could not atomically replace shared file: $_ars_dest"
        return 1
    fi
    [ -f "$_ars_dest" ] || {
        fail "Shared file disappeared after atomic replacement: $_ars_dest"
        return 1
    }
    return 0
}

# Relocate before removing an addon tree that may contain the original script.
#
# A file-based invocation has a real cleanup script at $0, so it must be
# copied before its source tree is removed. A piped/stdin invocation commonly
# has the interpreter (for example /bin/sh) at $0; that is not the cleanup
# source and must never be copied to /tmp. The bounded header check below
# distinguishes the two cases. If $0 is an unreadable path inside the
# MerVLAN tree, fail closed because deleting that tree could truncate the
# script that is still being read.
cleanup_script_candidate() {
    _csc_candidate="$1"
    [ -n "$_csc_candidate" ] || return 1
    [ -f "$_csc_candidate" ] || return 1
    [ -r "$_csc_candidate" ] || return 1
    [ ! -L "$_csc_candidate" ] || return 1

    # Read only the first 40 lines. The shebang plus the stable MerVLAN
    # header identify this utility without trusting an arbitrary interpreter
    # or another shell script named by $0.
    sed -n '1,40p;41q' "$_csc_candidate" 2>/dev/null |
        grep -q '^#!/bin/sh' 2>/dev/null || return 1
    sed -n '1,40p;41q' "$_csc_candidate" 2>/dev/null |
        grep -q 'MerVLAN Full Cleanup' 2>/dev/null || return 1
    return 0
}
metadata_get() {
    _mg_key="$1"
    [ ! -L "$CUSTOM_SETTINGS" ] || return 0
    [ -f "$CUSTOM_SETTINGS" ] || return 0
    awk -v wanted="$_mg_key" '
        {
            line=$0
            sub(/^[[:space:]]*/, "", line)
            if (line ~ ("^" wanted "([[:space:]]|=)")) {
                sub("^" wanted "[[:space:]]*=?[[:space:]]*", "", line)
                print line
                exit
            }
        }
    ' "$CUSTOM_SETTINGS" 2>/dev/null
}

metadata_remove_all() {
    if [ -L "$CUSTOM_SETTINGS" ]; then
        fail "Refusing to edit symlinked shared metadata file: $CUSTOM_SETTINGS"
        return 1
    fi
    [ -e "$CUSTOM_SETTINGS" ] || return 0
    [ -f "$CUSTOM_SETTINGS" ] || {
        fail "Refusing to edit non-regular shared metadata file: $CUSTOM_SETTINGS"
        return 1
    }
    _mra_tmp="$WORK_DIR/custom_settings.cleaned"
    if ! awk '
        function owned(k) {
            return (k ~ /^vlanmgr_/) ||
                   (k ~ /^mervlan_/) ||
                   (k ~ /^merlin_vlan_manager_/)
        }
        {
            line=$0
            key=line
            sub(/^[[:space:]]*/, "", key)
            sub(/[=[:space:]].*$/, "", key)
            if (!owned(key)) print line
        }
    ' "$CUSTOM_SETTINGS" >"$_mra_tmp" 2>/dev/null; then
        rm -f "$_mra_tmp" 2>/dev/null || :
        fail "Could not prepare MerVLAN metadata cleanup"
        return 1
    fi
    if ! atomic_replace_shared_file "$_mra_tmp" "$CUSTOM_SETTINGS"; then
        rm -f "$_mra_tmp" 2>/dev/null || :
        fail "Could not update $CUSTOM_SETTINGS"
        return 1
    fi
    rm -f "$_mra_tmp" 2>/dev/null || :
    if grep -Eq '^[[:space:]]*(vlanmgr_|mervlan_|merlin_vlan_manager_)' \
       "$CUSTOM_SETTINGS" 2>/dev/null; then
        fail "MerVLAN metadata remains in $CUSTOM_SETTINGS"
        return 1
    fi
    log "[cleanup] Removed MerVLAN addon metadata from custom_settings.txt"
}

# Remove complete marker blocks and only unambiguous legacy direct lines.
clean_shared_hook_file() {
    _csh_file="$1"
    if [ -L "$_csh_file" ]; then
        fail "Refusing to edit symlinked shared hook: $_csh_file"
        return 1
    fi
    [ -e "$_csh_file" ] || return 0
    [ -f "$_csh_file" ] || {
        fail "Refusing to edit non-regular shared hook: $_csh_file"
        return 1
    }
    _csh_base="$(basename "$_csh_file" 2>/dev/null)"
    _csh_tmp="$WORK_DIR/"$_csh_base.markers
    _csh_tmp2="$WORK_DIR/"$_csh_base.legacy
    if ! awk '
        BEGIN { skip=0; malformed=0 }
        /^### >>> MERVLAN START:/ { if (skip) malformed=1; skip=1; next }
        /^### <<< MERVLAN END:/ { if (!skip) malformed=1; skip=0; next }
        !skip { print }
        END { if (skip || malformed) exit 42 }
    ' "$_csh_file" >"$_csh_tmp" 2>/dev/null; then
        rm -f "$_csh_tmp" "$_csh_tmp2" 2>/dev/null || :
        fail "Malformed MerVLAN marker block in $_csh_file; shared file left untouched"
        return 1
    fi
    if ! awk '
        index($0, "/jffs/addons/mervlan") { next }
        index($0, "/www/user/mervlan") { next }
        index($0, "merlin_vlan_manager") { next }
        index($0, "mervlan_boot_wrap.sh") { next }
        { print }
    ' "$_csh_tmp" >"$_csh_tmp2" 2>/dev/null; then
        rm -f "$_csh_tmp" "$_csh_tmp2" 2>/dev/null || :
        fail "Could not prepare legacy MerVLAN hook cleanup for $_csh_file"
        return 1
    fi
    if ! /bin/sh -n "$_csh_tmp2" >/dev/null 2>&1; then
        rm -f "$_csh_tmp" "$_csh_tmp2" 2>/dev/null || :
        fail "Cleanup would leave invalid shell syntax in $_csh_file; shared file left untouched"
        return 1
    fi
    if ! atomic_replace_shared_file "$_csh_tmp2" "$_csh_file"; then
        rm -f "$_csh_tmp" "$_csh_tmp2" 2>/dev/null || :
        fail "Could not write cleaned hook: $_csh_file"
        return 1
    fi
    rm -f "$_csh_tmp" "$_csh_tmp2" 2>/dev/null || :
    if grep -q '^### >>> MERVLAN START:' "$_csh_file" 2>/dev/null ||
       grep -q '^### <<< MERVLAN END:' "$_csh_file" 2>/dev/null ||
       grep -q '/jffs/addons/mervlan' "$_csh_file" 2>/dev/null ||
       grep -q '/www/user/mervlan' "$_csh_file" 2>/dev/null ||
       grep -q 'merlin_vlan_manager' "$_csh_file" 2>/dev/null ||
       grep -q 'mervlan_boot_wrap.sh' "$_csh_file" 2>/dev/null; then
        fail "MerVLAN hook content remains in $_csh_file"
        return 1
    fi
    log "[cleanup] Removed MerVLAN hook content from $_csh_file"
}

menu_tree_target_is_mounted() {
    if [ -r /proc/mounts ] &&
       awk -v target="$MENU_TREE_TARGET" '$2 == target { found=1 }
           END { exit found ? 0 : 1 }' /proc/mounts 2>/dev/null; then
        return 0
    fi
    if merv_has mount >/dev/null 2>&1 &&
       mount 2>/dev/null |
       awk -v target="$MENU_TREE_TARGET" \
           '($2 == "on" && $3 == target) || $3 == target { found=1 }
            END { exit found ? 0 : 1 }'; then
        return 0
    fi
    return 1
}

cleanup_menu_tree() {
    if [ -L "$MENU_TREE_TARGET" ]; then
        warn "Menu tree target is a symlink; leaving it untouched: $MENU_TREE_TARGET"
        return 0
    fi
    [ -f "$MENU_TREE_TARGET" ] || return 0
    if [ -L "$MENU_TREE_TMP" ]; then
        warn "Runtime menu copy is a symlink; leaving menu publication untouched: $MENU_TREE_TMP"
        return 0
    fi
    if [ -e "$MENU_TREE_TMP" ] || [ -L "$MENU_TREE_TMP" ]; then
        if [ ! -f "$MENU_TREE_TMP" ] || [ ! -r "$MENU_TREE_TMP" ]; then
            warn "Runtime menu copy is not a usable regular file: $MENU_TREE_TMP"
            return 0
        fi
    else
        # In the normal Merlin bind-mount lifecycle the target already reads
        # from this file. Only make a copy when that runtime file is absent.
        if ! cp "$MENU_TREE_TARGET" "$MENU_TREE_TMP" 2>/dev/null; then
            warn "Could not create writable menuTree.js copy; reboot will clear the runtime menu"
            return 0
        fi
    fi
    if ! sed -i '/tabName: "MerVLAN"/d; /tabName: "MerVLAN Test"/d' \
        "$MENU_TREE_TMP" 2>/dev/null; then
        warn "Could not remove MerVLAN menu entries from $MENU_TREE_TMP"
        return 0
    fi

    # Do not overlay an unrelated, unmounted firmware file. The target is
    # rebound only when the normal runtime mount is actually present.
    if ! menu_tree_target_is_mounted; then
        warn "Menu tree target is not currently bind-mounted; reboot will clear the runtime menu"
        return 0
    fi
    umount "$MENU_TREE_TARGET" 2>/dev/null || :
    if ! mount -o bind "$MENU_TREE_TMP" "$MENU_TREE_TARGET" 2>/dev/null; then
        warn "Could not re-establish cleaned menuTree.js bind mount; reboot will clear the runtime menu"
        return 0
    fi
    if grep -q 'tabName: "MerVLAN"' "$MENU_TREE_TARGET" 2>/dev/null ||
       grep -q 'tabName: "MerVLAN Test"' "$MENU_TREE_TARGET" 2>/dev/null; then
        fail "MerVLAN menu entries remain in the active menu tree"
        return 1
    fi
    log "[cleanup] Removed MerVLAN runtime menu entries"
}

remove_web_pages() {
    _rwp_removed=0
    for _rwp_page in "$DISCOVERED_WEB_PAGE" "$LEGACY_WEB_PAGE"; do
        [ -n "$_rwp_page" ] || continue
        if printf '%s\n' "$_rwp_page" |
           grep -Eq '^user[0-9][0-9]*[.]asp$' 2>/dev/null; then
            _rwp_path="/www/user/$_rwp_page"
            if path_exists "$_rwp_path"; then
                if rm -f "$_rwp_path" 2>/dev/null; then
                    log "[cleanup] Removed MerVLAN web UI page: $_rwp_path"
                    _rwp_removed=1
                else
                    fail "Could not remove MerVLAN web UI page: $_rwp_path"
                fi
            fi
        else
            warn "Ignoring unsafe stored MerVLAN page name: $_rwp_page"
        fi
    done
    for _rwp_candidate in /www/user/user*.asp; do
        [ -f "$_rwp_candidate" ] || continue
        [ ! -L "$_rwp_candidate" ] || continue
        if grep -Eqi 'MerVLAN|merlin_vlan_manager|Merlin_VLAN_Manager|mervlan[.]asp|/jffs/addons/mervlan|/www/user/mervlan' \
           "$_rwp_candidate" 2>/dev/null; then
            if rm -f "$_rwp_candidate" 2>/dev/null; then
                log "[cleanup] Removed detected MerVLAN web UI page: $_rwp_candidate"
                _rwp_removed=1
            else
                fail "Could not remove detected MerVLAN web UI page: $_rwp_candidate"
            fi
        fi
    done
    [ "$_rwp_removed" -eq 1 ] ||
        log "[cleanup] No MerVLAN user*.asp page was present"
}

resolve_cru() {
    if merv_has cru; then
        CRU_BIN="$(merv_cmd cru)"
    elif [ -x /usr/sbin/cru ]; then
        CRU_BIN="/usr/sbin/cru"
    else
        CRU_BIN=""
    fi
}

cru_owned_job_names() {
    printf '%s\n' "$1" |
        awk '
            {
                line=$0
                hit=(line ~ /\/jffs\/addons\/mervlan([\/[:space:]]|$)/ ||
                     line ~ /\/www\/user\/mervlan([\/[:space:]]|$)/ ||
                     line ~ /\/tmp\/mervlan_tmp([\/[:space:]]|$)/)
                # Asuswrt-Merlin stores the CRU identifier in a trailing
                # #job_name# comment. The cron schedule is never an ID.
                if (hit && line ~ /#[A-Za-z0-9_.-]+#[[:space:]]*$/) {
                    count=split(line, parts, "#")
                    name=parts[count-1]
                    lower=tolower(name)
                    if (name ~ /^[A-Za-z0-9_.-]+$/ &&
                        (lower ~ /(^|_)mervlan([_.-]|$)/ ||
                         lower ~ /^merlin_vlan_manager([_.-]|$)/ ||
                         lower ~ /^vlanmgr_mervlan([_.-]|$)/ ||
                         lower == "mervlanlivetestguard")) print name
                }
            }
        '
}

cru_id_owned() {
    case "$1" in
        mervlan|mervlan_*|mervlan-*|mervlan.*|\
        MerVLAN|MerVLAN_*|MerVLAN-*|MerVLAN.*|\
        merlin_vlan_manager|merlin_vlan_manager_*|merlin_vlan_manager-*|merlin_vlan_manager.*|\
        vlanmgr_mervlan|vlanmgr_mervlan_*|vlanmgr_mervlan-*|vlanmgr_mervlan.*|\
        *_mervlan|*_mervlan_*|*_mervlan-*|*_mervlan.*)
            return 0
            ;;
        *)
            return 1
            ;;
    esac
}

remove_cru_jobs() {
    resolve_cru
    if [ -z "$CRU_BIN" ]; then
        warn "cru is unavailable; scheduled MerVLAN jobs could not be checked"
        return 0
    fi
    for _rcj_name in $MERVLAN_CRON_NAMES; do
        "$CRU_BIN" d "$_rcj_name" >/dev/null 2>&1 || :
    done
    _rcj_list="$("$CRU_BIN" l 2>/dev/null)"
    _rcj_list_rc=$?
    if [ "$_rcj_list_rc" -ne 0 ]; then
        fail "Could not list CRU jobs after known MerVLAN job removal"
        return 1
    fi
    _rcj_extra="$(cru_owned_job_names "$_rcj_list")"
    for _rcj_name in $_rcj_extra; do
        cru_id_owned "$_rcj_name" || continue
        "$CRU_BIN" d "$_rcj_name" >/dev/null 2>&1 || :
    done
    _rcj_list="$("$CRU_BIN" l 2>/dev/null)"
    _rcj_list_rc=$?
    if [ "$_rcj_list_rc" -ne 0 ]; then
        fail "Could not verify CRU jobs after MerVLAN cleanup"
        return 1
    fi
    if printf '%s\n' "$_rcj_list" |
       grep -Eqi 'mervlan_health|MerVLANLiveTestGuard|/jffs/addons/mervlan|/www/user/mervlan' \
       2>/dev/null; then
        fail "A MerVLAN-related CRU entry still appears to be present"
        return 1
    fi
    log "[cleanup] Removed known and discoverable MerVLAN CRU jobs"
}

resolve_ebtables() {
    if merv_has ebtables; then
        EBTABLES_BIN="$(merv_cmd ebtables)"
    elif [ -x /usr/sbin/ebtables ]; then
        EBTABLES_BIN="/usr/sbin/ebtables"
    else
        EBTABLES_BIN=""
    fi
}

ebtables_chain_exists() {
    "$EBTABLES_BIN" -t filter -L "$1" >/dev/null 2>&1
}

ebtables_chain_names() {
    "$EBTABLES_BIN" -t filter -L 2>/dev/null |
        awk '/^Bridge chain: / { n=$3; sub(/,$/, "", n); if (n != "") print n }'
}

mervlan_discovered_ebtables_chain_name() {
    printf '%s\n' "$1" |
        grep -Eq '^(MERV_TRUNK_eth[0-9]+|_merv_test_[0-9]+)$' 2>/dev/null
}

teardown_ebtables_chain() {
    _tec_chain="$1"
    [ -n "$EBTABLES_BIN" ] || return 0
    case "$_tec_chain" in
        MERV_QT|MERV_MAC|MERV_DHCP_HOLD)
            ;;
        *)
            mervlan_discovered_ebtables_chain_name "$_tec_chain" || return 0
            ;;
    esac
    while "$EBTABLES_BIN" -t filter -D FORWARD -j "$_tec_chain" \
        >/dev/null 2>&1; do :; done
    while "$EBTABLES_BIN" -t filter -D INPUT -j "$_tec_chain" \
        >/dev/null 2>&1; do :; done
    case "$_tec_chain" in
        MERV_TRUNK_eth*)
            _tec_port="$(printf '%s\n' "$_tec_chain" | sed 's/^MERV_TRUNK_//')"
            while "$EBTABLES_BIN" -t filter -D FORWARD -p 802_1Q \
                -i "$_tec_port" -j "$_tec_chain" >/dev/null 2>&1; do :; done
            while "$EBTABLES_BIN" -t filter -D FORWARD -p 802_1Q \
                -o "$_tec_port" -j "$_tec_chain" >/dev/null 2>&1; do :; done
            ;;
    esac
    # A malformed/interrupted state can leave a parent reference after its
    # user chain disappeared. The reference cleanup above is still useful in
    # that case; there is simply no chain left to flush or delete.
    ebtables_chain_exists "$_tec_chain" || return 0
    "$EBTABLES_BIN" -t filter -F "$_tec_chain" >/dev/null 2>&1 || :
    "$EBTABLES_BIN" -t filter -X "$_tec_chain" >/dev/null 2>&1 || :
    if ebtables_chain_exists "$_tec_chain"; then
        fail "Could not fully remove ebtables chain $_tec_chain"
        return 1
    fi
    log "[cleanup] Removed ebtables chain: $_tec_chain"
}

teardown_ebtables() {
    resolve_ebtables
    if [ -z "$EBTABLES_BIN" ]; then
        warn "ebtables is unavailable; runtime chain cleanup could not be checked"
        return 0
    fi
    for _te_chain in $MERVLAN_EBTABLES_CHAINS; do
        teardown_ebtables_chain "$_te_chain" || :
    done
    _te_discovered="$(ebtables_chain_names)"
    for _te_chain in $_te_discovered; do
        mervlan_discovered_ebtables_chain_name "$_te_chain" ||
            continue
        teardown_ebtables_chain "$_te_chain" || :
    done
}

verify_ebtables() {
    [ -n "$EBTABLES_BIN" ] || return 0
    _ve_residue=0
    for _ve_chain in $MERVLAN_EBTABLES_CHAINS; do
        if ebtables_chain_exists "$_ve_chain"; then
            fail "MerVLAN ebtables residue remains: $_ve_chain"
            _ve_residue=1
        fi
    done
    _ve_discovered="$(ebtables_chain_names)"
    for _ve_chain in $_ve_discovered; do
        mervlan_discovered_ebtables_chain_name "$_ve_chain" ||
            continue
        fail "MerVLAN ebtables residue remains: $_ve_chain"
        _ve_residue=1
    done
    return "$_ve_residue"
}

sanitize_retained_backup_root() {
    [ "$KEEP_BACKUPS" = "1" ] || return 0
    cleanup_backup_report_inventory
    return 0
}

remove_path_list() {
    for _rpl_path in $1; do
        safe_rm_owned_path "$_rpl_path" || :
    done
}

remove_glob_list() {
    for _rgl_pattern in $1; do
        for _rgl_match in $_rgl_pattern; do
            [ "$_rgl_match" != "$_rgl_pattern" ] ||
                path_exists "$_rgl_match" || continue
            safe_rm_owned_path "$_rgl_match" || :
        done
    done
}

remove_volatile_owned_paths() {
    remove_path_list "$MERVLAN_VOLATILE_PATHS"
    remove_glob_list "$MERVLAN_VOLATILE_GLOBS"
}

remove_persistent_owned_paths() {
    remove_path_list "$MERVLAN_PERSISTENT_PATHS"
    remove_glob_list "$MERVLAN_PERSISTENT_GLOBS"
    if [ "$KEEP_BACKUPS" = "1" ]; then
        sanitize_retained_backup_root || :
        if path_exists "$BACKUP_ROOT"; then
            log "[cleanup] Preserved MerVLAN backups: $BACKUP_ROOT"
        else
            log "[cleanup] No retained MerVLAN backup directory was present"
        fi
    else
        cleanup_delete_disposable_backups || :
    fi
}

remove_owned_paths() {
    remove_persistent_owned_paths
    remove_volatile_owned_paths
}

hook_has_residue() {
    [ -f "$1" ] || return 1
    grep -q '^### >>> MERVLAN START:' "$1" 2>/dev/null ||
    grep -q '^### <<< MERVLAN END:' "$1" 2>/dev/null ||
    grep -q '/jffs/addons/mervlan' "$1" 2>/dev/null ||
    grep -q '/www/user/mervlan' "$1" 2>/dev/null ||
    grep -q 'merlin_vlan_manager' "$1" 2>/dev/null ||
    grep -q 'mervlan_boot_wrap.sh' "$1" 2>/dev/null
}

verify_cru_jobs() {
    [ -n "$CRU_BIN" ] || return 0
    if ! _vcj_list="$("$CRU_BIN" l 2>/dev/null)"; then
        fail "Could not verify CRU jobs"
        return 1
    fi
    if printf '%s\n' "$_vcj_list" |
       grep -Eqi 'mervlan_health|MerVLANLiveTestGuard|/jffs/addons/mervlan|/www/user/mervlan' \
       2>/dev/null; then
        fail "MerVLAN CRU residue remains"
        return 1
    fi
}

verify_cleanup() {
    _vc_residue=0
    for _vc_path in $MERVLAN_OWNED_PATHS; do
        if path_exists "$_vc_path"; then
            fail "Cleanup residue remains: $_vc_path"
            _vc_residue=1
        fi
    done
    for _vc_pattern in $MERVLAN_OWNED_GLOBS; do
        for _vc_match in $_vc_pattern; do
            [ "$_vc_match" != "$_vc_pattern" ] ||
                path_exists "$_vc_match" || continue
            if path_exists "$_vc_match"; then
                fail "Cleanup residue remains: $_vc_match"
                _vc_residue=1
            fi
        done
    done
    cleanup_verify_backup_inventory || _vc_residue=1
    for _vc_hook in "$SERVICES_START" "$SERVICE_EVENT"; do
        if hook_has_residue "$_vc_hook"; then
            fail "MerVLAN hook residue remains in $_vc_hook"
            _vc_residue=1
        fi
    done
    if [ -f "$CUSTOM_SETTINGS" ] &&
       grep -Eq '^[[:space:]]*(vlanmgr_|mervlan_|merlin_vlan_manager_)' \
       "$CUSTOM_SETTINGS" 2>/dev/null; then
        fail "MerVLAN metadata residue remains in $CUSTOM_SETTINGS"
        _vc_residue=1
    fi
    if [ -L "$CUSTOM_SETTINGS" ]; then
        fail "Shared metadata file is still a symlink: $CUSTOM_SETTINGS"
        _vc_residue=1
    fi
    verify_cru_jobs || _vc_residue=1
    verify_ebtables || _vc_residue=1
    if [ "${CLEANUP_DESTRUCTIVE_ADMITTED:-0}" = 1 ]; then
        cleanup_discovery_census_terminal_verify post-runtime-removed || {
            fail "Authenticated process and continuation terminality could not be proven"
            CLEANUP_TERMINALITY_PROVEN=0
            _vc_residue=1
        }
    else
        fail "Cleanup terminality verification has no final-admission proof"
        CLEANUP_TERMINALITY_PROVEN=0
        _vc_residue=1
    fi
    if [ -f "$MENU_TREE_TARGET" ] &&
       { grep -q 'tabName: "MerVLAN"' "$MENU_TREE_TARGET" 2>/dev/null ||
         grep -q 'tabName: "MerVLAN Test"' "$MENU_TREE_TARGET" 2>/dev/null; }; then
        fail "MerVLAN menu entries remain in the active menu tree"
        _vc_residue=1
    fi
    return "$_vc_residue"
}

# Phase-6 cleaner protocol v1. Exit codes: 0 success, 2 pre-destruction
# refusal, 3 known terminal cleanup failure, 4 ambiguous (retain F).
# No installed libraries or environment variables confer cleanup authority.
FENCE=/tmp/.mervlan-full-uninstall.lock
MAINTENANCE=/tmp/mervlan_tmp/locks/mervlan_maintenance.lock
OWNER_PID= OWNER_START= OWNER_NONCE= MAINTENANCE_NONCE= RUN= CONTEXT= PRIVATE_DIR=
WORKER_PID= WORKER_START= WORKER_PARENT= SIGNALLED=0
CANCEL_ERROR=0 WORKER_IDENTITY_PROVEN=0 WORKER_WAIT_VALID=0
# Inherited environment values cannot stand in for phase6/census authority.
unset CLEANUP_CENSUS_PUBLICATION_PROOF CLEANUP_CENSUS_CONTEXT_ALLOW_TERMINAL \
    CLEANUP_CENSUS_EXPECTED_WORKER_PID CLEANUP_CENSUS_EXPECTED_WORKER_START \
    CLEANUP_DESTRUCTIVE_ADMITTED CLEANUP_TERMINALITY_PROVEN \
    CLEANUP_ADMISSION_OUTCOME CLEANUP_ADMISSION_REASON || exit 2

cleanup_uint() {
    case "${1:-}" in ''|*[!0-9]*) return 1 ;; esac
    case "$1" in *[1-9]*) return 0 ;; *) return 1 ;; esac
}
cleanup_token() {
    case "${1:-}" in ''|*[!A-Za-z0-9._:-]*) return 1 ;; esac
    [ "${#1}" -le 160 ]
}
cleanup_start() {
    cleanup_uint "$1" || return 1
    _cs_stat=$(cat "/proc/$1/stat" 2>/dev/null) || return 1
    case "$_cs_stat" in *') '*) _cs_tail=${_cs_stat##*) } ;; *) return 1 ;; esac
    _cs_start=$(printf '%s\n' "$_cs_tail" | awk '{print $20}')
    cleanup_uint "$_cs_start" || return 1
    printf '%s\n' "$_cs_start"
}
cleanup_mode() {
    [ ! -L "$1" ] || return 1
    LC_ALL=C ls -ldn "$1" 2>/dev/null | awk 'NR==1 {print $1}'
}
cleanup_current_uid() {
    # ASUSWRT BusyBox 1.25.1 may omit an external UID lookup utility.
    # The cleaner already requires procfs for PID/start ownership checks, so
    # read this shell's effective UID from its kernel-owned status record.
    _ccu_status="/proc/$$/status"
    [ -r "$_ccu_status" ] || return 1
    _ccu_uid=$(LC_ALL=C awk '$1 == "Uid:" && NF == 5 {print $3; exit}' "$_ccu_status" 2>/dev/null) || return 1
    case "$_ccu_uid" in ''|*[!0-9]*) return 1 ;; esac
    printf '%s\n' "$_ccu_uid"
}
cleanup_current_gid() {
    _ccg_status="/proc/$$/status"
    [ -r "$_ccg_status" ] || return 1
    _ccg_gid=$(LC_ALL=C awk '$1 == "Gid:" && NF == 5 {print $3; exit}' "$_ccg_status" 2>/dev/null) || return 1
    case "$_ccg_gid" in ''|*[!0-9]*) return 1 ;; esac
    printf '%s\n' "$_ccg_gid"
}
cleanup_chain() {
    _cc_path=$1
    while [ "$_cc_path" != / ]; do
        [ ! -L "$_cc_path" ] || return 1
        if ls -ld "$_cc_path" >/dev/null 2>&1; then
            [ -d "$_cc_path" ] && [ -r "$_cc_path" ] && [ -x "$_cc_path" ] || return 1
        else
            [ ! -e "$_cc_path" ] || return 1
        fi
        _cc_path=${_cc_path%/*}; [ -n "$_cc_path" ] || _cc_path=/
    done
}
# Strict owner-v2 DATA reader. Reject unknown/duplicate/missing keys and
# nonprintable bytes; preserve the canonical 512-byte and nonce bounds.
cleanup_owner_read() {
    [ ! -L "$1" ] && [ -f "$1" ] && [ -r "$1" ] || return 1
    _cor_size=$(wc -c < "$1") || return 1
    [ "$_cor_size" -gt 0 ] && [ "$_cor_size" -le 512 ] || return 1
    LC_ALL=C grep -q '[^ -~]' "$1" && return 1
    _cor_values=$(LC_ALL=C awk -F= '
      NF!=2 || seen[$1]++ {exit 1}
      $1=="pid" || $1=="proc_start_time" || $1=="created" || $1=="heartbeat" {
        if ($2 !~ /^[0-9]+$/ || $2 !~ /[1-9]/) exit 1; v[$1]=$2; count++; next
      }
      $1=="owner_nonce" {
        if ($2 !~ /^[A-Za-z0-9._:-]+$/ || length($2)>160) exit 1; v[$1]=$2; count++; next
      }
      {exit 1}
      END {if (NR!=5 || count!=5) exit 1;
        print v["pid"],v["proc_start_time"],v["owner_nonce"],v["created"],v["heartbeat"]}
    ' "$1") || return 1
    read -r RECORD_PID RECORD_START RECORD_NONCE RECORD_CREATED RECORD_HEARTBEAT <<EOF_OWNER
$_cor_values
EOF_OWNER
}
cleanup_classify() {
    cleanup_chain "${1%/*}" || { printf unknown; return; }
    if ! ls -ld "$1" >/dev/null 2>&1; then
        # Canonical owner absence requires an observable immediate parent.
        # Missing runtime/lock parents do not establish safe M absence.
        [ -d "${1%/*}" ] && [ -r "${1%/*}" ] && [ -x "${1%/*}" ] &&
        [ ! -L "$1" ] && [ ! -e "$1" ] && { printf absent; return; }
        printf unknown; return
    fi
    [ -d "$1" ] && [ ! -L "$1" ] && [ -r "$1" ] && [ -x "$1" ] || { printf unknown; return; }
    cleanup_owner_read "$1/owner" || { printf unknown; return; }
    _cl_actual=$(cleanup_start "$RECORD_PID")
    if cleanup_uint "$_cl_actual"; then
        if [ "$_cl_actual" != "$RECORD_START" ]; then printf reused
        elif kill -0 "$RECORD_PID" 2>/dev/null; then printf live
        else printf unknown; fi
    elif [ -d /proc ] && [ -r /proc ] && [ -x /proc ] &&
         ! ls -ld "/proc/$RECORD_PID" >/dev/null 2>&1 && [ ! -e "/proc/$RECORD_PID" ]; then
        printf dead
    else printf unknown; fi
}
# P2-B read-only discovery. The final admission consumes a complete published
# census plus a fresh detector-only recheck; these records remain bounded data.
cleanup_discovery_note() {
    _cdn_kind=$1
    _cdn_reason=$2
    case "$_cdn_kind" in
        BUSY)
            [ "$CLEANUP_DISCOVERY_STATUS" = IDLE ] && CLEANUP_DISCOVERY_STATUS=BUSY
            ;;
        BLOCKING) CLEANUP_DISCOVERY_STATUS=BLOCKING ;;
        *) CLEANUP_DISCOVERY_STATUS=BLOCKING; _cdn_reason=classifier-internal-error ;;
    esac
    if [ "${CLEANUP_CENSUS_CAPTURE:-0}" = 1 ]; then
        case "${CLEANUP_CENSUS_CURRENT_FAMILY:-}:$_cdn_kind" in
            :*) CLEANUP_CENSUS_ERROR=1 ;;
            *:BUSY)
                [ "$CLEANUP_CENSUS_FAMILY_STATE" = BLOCKING ] ||
                    CLEANUP_CENSUS_FAMILY_STATE=BUSY
                cleanup_discovery_census_finding_add "$CLEANUP_CENSUS_CURRENT_FAMILY" "$_cdn_reason" BUSY ||
                    CLEANUP_CENSUS_ERROR=1
                ;;
            *:BLOCKING)
                CLEANUP_CENSUS_FAMILY_STATE=BLOCKING
                cleanup_discovery_census_finding_add "$CLEANUP_CENSUS_CURRENT_FAMILY" "$_cdn_reason" BLOCKING ||
                    CLEANUP_CENSUS_ERROR=1
                ;;
            *) CLEANUP_CENSUS_ERROR=1 ;;
        esac
    fi
    case ",$CLEANUP_DISCOVERY_REASONS," in *",$_cdn_reason,"*) return 0 ;; esac
    if [ "$CLEANUP_DISCOVERY_REASON_COUNT" -ge 32 ]; then
        case ",$CLEANUP_DISCOVERY_REASONS," in *",too-many-findings,"*) : ;; *)
            CLEANUP_DISCOVERY_REASONS="${CLEANUP_DISCOVERY_REASONS:+$CLEANUP_DISCOVERY_REASONS,}too-many-findings"
            CLEANUP_DISCOVERY_REASON_COUNT=$((CLEANUP_DISCOVERY_REASON_COUNT + 1))
            ;;
        esac
        return 0
    fi
    CLEANUP_DISCOVERY_REASONS="${CLEANUP_DISCOVERY_REASONS:+$CLEANUP_DISCOVERY_REASONS,}$_cdn_reason"
    CLEANUP_DISCOVERY_REASON_COUNT=$((CLEANUP_DISCOVERY_REASON_COUNT + 1))
}

cleanup_discovery_finish() {
    [ -n "$CLEANUP_DISCOVERY_REASONS" ] || CLEANUP_DISCOVERY_REASONS=idle
    [ "${CLEANUP_CENSUS_CAPTURE:-0}" = 1 ] ||
        printf '%s:%s\n' "$CLEANUP_DISCOVERY_STATUS" "$CLEANUP_DISCOVERY_REASONS"
    return 0
}

# Absence is trustworthy only when every existing directory from the nearest
# anchor through / is owned by this cleaner or root, and no untrusted group or
# other user can change its entries. Root-owned sticky directories such as
# /tmp are the sole writable-by-others exception. A sticky bit on a foreign
# owner, or ownership by this UID on a group/world-writable directory, is not
# sufficient evidence.
cleanup_discovery_path_anchor_trusted() {
    _cdpat_path=${1:-}
    _cdpat_uid=$(cleanup_current_uid) || return 1
    while :; do
        [ -d "$_cdpat_path" ] && [ ! -L "$_cdpat_path" ] &&
            [ -r "$_cdpat_path" ] && [ -x "$_cdpat_path" ] || return 1
        _cdpat_meta=$(LC_ALL=C ls -ldn "$_cdpat_path" 2>/dev/null | awk \
            'NR==1 {print substr($1,1,10) "|" $3 "|" substr($1,6,1) "|" substr($1,9,1) "|" substr($1,10,1)}') || return 1
        IFS='|' read -r _cdpat_mode _cdpat_owner _cdpat_group_write \
            _cdpat_other_write _cdpat_sticky <<EOF_PATH_ANCHOR
$_cdpat_meta
EOF_PATH_ANCHOR
        case "$_cdpat_mode" in d?????????) ;; *) return 1 ;; esac
        case "$_cdpat_owner" in ''|*[!0-9]*) return 1 ;; esac
        case "$_cdpat_owner" in
            0)
                if [ "$_cdpat_group_write" = w ] ||
                   [ "$_cdpat_other_write" = w ]; then
                    case "$_cdpat_sticky" in t|T) ;; *) return 1 ;; esac
                fi
                ;;
            "$_cdpat_uid")
                [ "$_cdpat_group_write" != w ] &&
                    [ "$_cdpat_other_write" != w ] || return 1
                ;;
            *) return 1 ;;
        esac
        [ "$_cdpat_path" != / ] || return 0
        _cdpat_path=${_cdpat_path%/*}
        [ -n "$_cdpat_path" ] || _cdpat_path=/
    done
}

# Directory observation does not follow symlinks. A missing descendant is
# absent only when every existing component and the nearest existing ancestor
# are positively observable and trusted.
cleanup_discovery_path_state() {
    _cdps_path=${1:-}
    CLEANUP_DISCOVERY_PATH_STATE=unknown
    [ -n "$_cdps_path" ] && [ "${_cdps_path#/}" != "$_cdps_path" ] || {
        CLEANUP_DISCOVERY_PATH_STATE=obstructed
        return 1
    }
    _cdps_parent=${_cdps_path%/*}
    [ -n "$_cdps_parent" ] || _cdps_parent=/
    cleanup_chain "$_cdps_parent" || {
        CLEANUP_DISCOVERY_PATH_STATE=obstructed
        return 1
    }
    if ls -ld "$_cdps_path" >/dev/null 2>&1; then
        if [ -L "$_cdps_path" ] ||
           { [ -d "$_cdps_path" ] && { [ ! -r "$_cdps_path" ] || [ ! -x "$_cdps_path" ]; }; } ||
           { [ ! -d "$_cdps_path" ] && { [ ! -f "$_cdps_path" ] || [ ! -r "$_cdps_path" ]; }; }; then
            CLEANUP_DISCOVERY_PATH_STATE=obstructed
            return 1
        fi
        CLEANUP_DISCOVERY_PATH_STATE=present
        return 0
    fi
    if [ -e "$_cdps_path" ] || [ -L "$_cdps_path" ]; then
        CLEANUP_DISCOVERY_PATH_STATE=obstructed
        return 1
    fi
    _cdps_nearest=$_cdps_parent
    while [ ! -d "$_cdps_nearest" ]; do
        if [ -e "$_cdps_nearest" ] || [ -L "$_cdps_nearest" ] ||
           [ "$_cdps_nearest" = / ]; then
            CLEANUP_DISCOVERY_PATH_STATE=unknown
            return 1
        fi
        _cdps_nearest=${_cdps_nearest%/*}
        [ -n "$_cdps_nearest" ] || _cdps_nearest=/
    done
    cleanup_discovery_path_anchor_trusted "$_cdps_nearest" || {
        CLEANUP_DISCOVERY_PATH_STATE=unknown
        return 1
    }
    CLEANUP_DISCOVERY_PATH_STATE=absent
    return 0
}

cleanup_discovery_printable_file() {
    _cdpf_file=${1:-}
    LC_ALL=C grep -q '[^ -~]' "$_cdpf_file" 2>/dev/null
    _cdpf_status=$?
    case "$_cdpf_status" in
        0) return 1 ;; # nonprintable content observed
        1) return 0 ;; # inspection completed; no nonprintable content
        *) return 2 ;; # grep unavailable or inspection failed
    esac
}

cleanup_discovery_printable_text() {
    _cdpt_text=${1:-}
    printf '%s\n' "$_cdpt_text" | LC_ALL=C grep -q '[^ -~]' 2>/dev/null
    _cdpt_status=$?
    case "$_cdpt_status" in
        0) return 1 ;; # nonprintable content observed
        1) return 0 ;; # inspection completed; no nonprintable content
        *) return 2 ;; # grep unavailable or inspection failed
    esac
}

# A bounded AWK fingerprint detects a record changing while its printable
# inspection runs. Failure to obtain a complete fingerprint is never validation.
cleanup_discovery_checksum() {
    _cdcs_file=${1:-}
    _cdcs_hash=$(LC_ALL=C awk '
      BEGIN {
        for (j=32;j<=126;j++) printable=printable sprintf("%c",j)
        hash=0
      }
      {
        for (i=1;i<=length($0);i++) {
          value=index(printable,substr($0,i,1))
          if(value==0) bad=1
          hash=(hash*131+value)%2147483629
        }
        hash=(hash*131+10)%2147483629
      }
      END {
        if(bad) exit 2
        printf "%d\n",hash
      }
    ' "$_cdcs_file" 2>/dev/null) || return 1
    case "$_cdcs_hash" in ''|*[!0-9]*) return 1 ;; esac
    CLEANUP_DISCOVERY_CHECKSUM=$_cdcs_hash
    return 0
}

cleanup_discovery_record() {
    _cdr_file=${1:-}
    _cdr_max=${2:-2048}
    _cdr_mode=${3:-}
    [ -n "$_cdr_file" ] && [ ! -L "$_cdr_file" ] &&
        [ -f "$_cdr_file" ] && [ -r "$_cdr_file" ] || return 1
    cleanup_chain "${_cdr_file%/*}" || return 1
    if [ -n "$_cdr_mode" ]; then
        [ "$(cleanup_mode "$_cdr_file")" = "$_cdr_mode" ] || return 1
    fi
    _cdr_size=$(wc -c < "$_cdr_file" 2>/dev/null | awk '{print $1}') || return 1
    case "$_cdr_size" in ''|*[!0-9]*) return 1 ;; esac
    [ "$_cdr_size" -le "$_cdr_max" ] 2>/dev/null || return 1
    cleanup_discovery_checksum "$_cdr_file" || return 1
    _cdr_checksum_before=$CLEANUP_DISCOVERY_CHECKSUM
    cleanup_discovery_printable_file "$_cdr_file"
    _cdr_printable_status=$?
    [ "$_cdr_printable_status" -eq 0 ] || return 1
    [ ! -L "$_cdr_file" ] && [ -f "$_cdr_file" ] && [ -r "$_cdr_file" ] || return 1
    cleanup_chain "${_cdr_file%/*}" || return 1
    if [ -n "$_cdr_mode" ]; then
        [ "$(cleanup_mode "$_cdr_file")" = "$_cdr_mode" ] || return 1
    fi
    _cdr_size_after=$(wc -c < "$_cdr_file" 2>/dev/null | awk '{print $1}') || return 1
    [ "$_cdr_size_after" = "$_cdr_size" ] || return 1
    cleanup_discovery_checksum "$_cdr_file" || return 1
    [ "$CLEANUP_DISCOVERY_CHECKSUM" = "$_cdr_checksum_before" ]
}

cleanup_discovery_uint() {
    case "${1:-}" in ''|*[!0-9]*) return 1 ;; esac
    case "$1" in *[1-9]*) return 0 ;; *) return 1 ;; esac
}

# Process state uses PID plus field-22 start time. kill -0 is only a
# permission/liveness query; this detector never sends a process signal.
cleanup_discovery_process_state() {
    _cdproc_pid=${1:-}
    _cdproc_start=${2:-}
    _cdproc_root=${3:-/proc}
    _cdproc_role=${4:-observed_process}
    _cdproc_provenance=${5:-source_identity}
    _cdproc_nonce=${6:-none}
    CLEANUP_DISCOVERY_PROCESS_STATE=unknown
    cleanup_discovery_uint "$_cdproc_pid" && cleanup_discovery_uint "$_cdproc_start" || {
        [ "${CLEANUP_CENSUS_CAPTURE:-0}" != 1 ] || CLEANUP_CENSUS_ERROR=1
        return 1
    }
    cleanup_chain "$_cdproc_root" && [ -d "$_cdproc_root" ] &&
        [ -r "$_cdproc_root" ] && [ -x "$_cdproc_root" ] || {
            cleanup_discovery_census_process_add "$_cdproc_pid" "$_cdproc_start" "$_cdproc_nonce" unknown "$_cdproc_role" "$_cdproc_provenance" || CLEANUP_CENSUS_ERROR=1
            return 1
        }
    _cdproc_stat="$_cdproc_root/$_cdproc_pid/stat"
    cleanup_chain "$_cdproc_root/$_cdproc_pid" || {
        cleanup_discovery_census_process_add "$_cdproc_pid" "$_cdproc_start" "$_cdproc_nonce" unknown "$_cdproc_role" "$_cdproc_provenance" || CLEANUP_CENSUS_ERROR=1
        return 1
    }
    if ls -ld "$_cdproc_stat" >/dev/null 2>&1; then
        [ ! -L "$_cdproc_stat" ] && [ -f "$_cdproc_stat" ] &&
            [ -r "$_cdproc_stat" ] || {
                cleanup_discovery_census_process_add "$_cdproc_pid" "$_cdproc_start" "$_cdproc_nonce" unknown "$_cdproc_role" "$_cdproc_provenance" || CLEANUP_CENSUS_ERROR=1
                return 1
            }
        _cdproc_size=$(wc -c < "$_cdproc_stat" 2>/dev/null | awk '{print $1}') || {
            cleanup_discovery_census_process_add "$_cdproc_pid" "$_cdproc_start" "$_cdproc_nonce" unknown "$_cdproc_role" "$_cdproc_provenance" || CLEANUP_CENSUS_ERROR=1
            return 1
        }
        case "$_cdproc_size" in ''|*[!0-9]*)
            cleanup_discovery_census_process_add "$_cdproc_pid" "$_cdproc_start" "$_cdproc_nonce" unknown "$_cdproc_role" "$_cdproc_provenance" || CLEANUP_CENSUS_ERROR=1
            return 1 ;;
        esac
        [ "$_cdproc_size" -le 4096 ] || {
            cleanup_discovery_census_process_add "$_cdproc_pid" "$_cdproc_start" "$_cdproc_nonce" unknown "$_cdproc_role" "$_cdproc_provenance" || CLEANUP_CENSUS_ERROR=1
            return 1
        }
        _cdproc_line=$(cat "$_cdproc_stat" 2>/dev/null) || {
            cleanup_discovery_census_process_add "$_cdproc_pid" "$_cdproc_start" "$_cdproc_nonce" unknown "$_cdproc_role" "$_cdproc_provenance" || CLEANUP_CENSUS_ERROR=1
            return 1
        }
        case "$_cdproc_line" in
            *') '*) _cdproc_tail=${_cdproc_line##*) } ;;
            *)
                cleanup_discovery_census_process_add "$_cdproc_pid" "$_cdproc_start" "$_cdproc_nonce" unknown "$_cdproc_role" "$_cdproc_provenance" || CLEANUP_CENSUS_ERROR=1
                return 1
                ;;
        esac
        _cdproc_actual=$(printf '%s\n' "$_cdproc_tail" | awk '{print $20}')
        cleanup_discovery_uint "$_cdproc_actual" || {
            cleanup_discovery_census_process_add "$_cdproc_pid" "$_cdproc_start" "$_cdproc_nonce" unknown "$_cdproc_role" "$_cdproc_provenance" || CLEANUP_CENSUS_ERROR=1
            return 1
        }
        if [ "$_cdproc_actual" != "$_cdproc_start" ]; then
            CLEANUP_DISCOVERY_PROCESS_STATE=reused
        elif [ "$_cdproc_root" != /proc ] || kill -0 "$_cdproc_pid" 2>/dev/null; then
            CLEANUP_DISCOVERY_PROCESS_STATE=live
        else
            CLEANUP_DISCOVERY_PROCESS_STATE=unknown
        fi
        cleanup_discovery_census_process_add "$_cdproc_pid" "$_cdproc_start" "$_cdproc_nonce" "$CLEANUP_DISCOVERY_PROCESS_STATE" "$_cdproc_role" "$_cdproc_provenance" || {
            [ "${CLEANUP_CENSUS_CAPTURE:-0}" != 1 ] || CLEANUP_CENSUS_ERROR=1
            return 1
        }
        return 0
    fi
    if [ -e "$_cdproc_stat" ] || [ -L "$_cdproc_stat" ] ||
       ls -ld "$_cdproc_root/$_cdproc_pid" >/dev/null 2>&1 ||
       [ -e "$_cdproc_root/$_cdproc_pid" ] || [ -L "$_cdproc_root/$_cdproc_pid" ]; then
        cleanup_discovery_census_process_add "$_cdproc_pid" "$_cdproc_start" "$_cdproc_nonce" unknown "$_cdproc_role" "$_cdproc_provenance" || CLEANUP_CENSUS_ERROR=1
        return 1
    fi
    CLEANUP_DISCOVERY_PROCESS_STATE=dead
    cleanup_discovery_census_process_add "$_cdproc_pid" "$_cdproc_start" "$_cdproc_nonce" "$CLEANUP_DISCOVERY_PROCESS_STATE" "$_cdproc_role" "$_cdproc_provenance" || {
        [ "${CLEANUP_CENSUS_CAPTURE:-0}" != 1 ] || CLEANUP_CENSUS_ERROR=1
        return 1
    }
    return 0
}

cleanup_discovery_owner_state() {
    _cdos_dir=${1:-}
    _cdos_proc=${2:-/proc}
    _cdos_role=${3:-runtime_owner}
    _cdos_source=${4:-owner_record}
    CLEANUP_DISCOVERY_OWNER_STATE=unknown
    cleanup_discovery_path_state "$_cdos_dir" || return 1
    case "$CLEANUP_DISCOVERY_PATH_STATE" in
        absent)
            CLEANUP_DISCOVERY_OWNER_STATE=absent
            cleanup_discovery_census_state_add "${CLEANUP_CENSUS_CURRENT_FAMILY:-runtime_locks}" "$_cdos_source" absent || {
                [ "${CLEANUP_CENSUS_CAPTURE:-0}" != 1 ] || CLEANUP_CENSUS_ERROR=1
            }
            return 0
            ;;
        present) ;;
        *) return 1 ;;
    esac
    [ -d "$_cdos_dir" ] && [ ! -L "$_cdos_dir" ] || return 1
    _cdos_owner="$_cdos_dir/owner"
    [ -e "$_cdos_owner" ] || [ -L "$_cdos_owner" ] || {
        CLEANUP_DISCOVERY_OWNER_STATE=incomplete
        cleanup_discovery_census_state_add "${CLEANUP_CENSUS_CURRENT_FAMILY:-runtime_locks}" "$_cdos_source" incomplete || :
        return 1
    }
    cleanup_discovery_record "$_cdos_owner" 512 || {
        CLEANUP_DISCOVERY_OWNER_STATE=malformed
        cleanup_discovery_census_state_add "${CLEANUP_CENSUS_CURRENT_FAMILY:-runtime_locks}" "$_cdos_source" malformed || :
        return 1
    }
    cleanup_owner_read "$_cdos_owner" || {
        CLEANUP_DISCOVERY_OWNER_STATE=malformed
        cleanup_discovery_census_state_add "${CLEANUP_CENSUS_CURRENT_FAMILY:-runtime_locks}" "$_cdos_source" malformed || :
        return 1
    }
    CLEANUP_DISCOVERY_OWNER_PID=$RECORD_PID
    CLEANUP_DISCOVERY_OWNER_START=$RECORD_START
    CLEANUP_DISCOVERY_OWNER_NONCE=$RECORD_NONCE
    if [ "${CLEANUP_CENSUS_CAPTURE:-0}" = 1 ] &&
       [ "$_cdos_dir" = "${CLEANUP_DISCOVERY_MAINTENANCE:-}" ] &&
       [ "${CLEANUP_CENSUS_CURRENT_FAMILY:-}" = maintenance ]; then
        _cdos_bytes=$(wc -c < "$_cdos_owner" 2>/dev/null | awk '{print $1}') || return 1
        cleanup_discovery_checksum "$_cdos_owner" || return 1
        CLEANUP_CENSUS_PRE_ENTRY_OWNER_BYTES=$_cdos_bytes
        CLEANUP_CENSUS_PRE_ENTRY_OWNER_CHECKSUM=$CLEANUP_DISCOVERY_CHECKSUM
        cleanup_discovery_census_state_add maintenance pre_entry_owner_record_bytes "$_cdos_bytes" || return 1
        cleanup_discovery_census_state_add maintenance pre_entry_owner_record_checksum "$CLEANUP_DISCOVERY_CHECKSUM" || return 1
    fi
    if [ "$_cdos_dir" = "${CLEANUP_DISCOVERY_MAINTENANCE:-}" ] &&
       [ "${CLEANUP_DISCOVERY_BORROWED:-no}" = yes ] &&
       [ "$RECORD_PID" = "${OWNER_PID:-}" ] &&
       [ "$RECORD_START" = "${OWNER_START:-}" ] &&
       [ "$RECORD_NONCE" = "${MAINTENANCE_NONCE:-}" ]; then
        _cdos_role=borrowed_m_owner
    fi
    cleanup_discovery_process_state "$RECORD_PID" "$RECORD_START" "$_cdos_proc" "$_cdos_role" "$_cdos_source" "$RECORD_NONCE" || {
        CLEANUP_DISCOVERY_OWNER_STATE=unknown
        cleanup_discovery_census_state_add "${CLEANUP_CENSUS_CURRENT_FAMILY:-runtime_locks}" "$_cdos_source" unknown || :
        return 1
    }
    CLEANUP_DISCOVERY_OWNER_STATE=$CLEANUP_DISCOVERY_PROCESS_STATE
    cleanup_discovery_census_state_add "${CLEANUP_CENSUS_CURRENT_FAMILY:-runtime_locks}" "$_cdos_source" "$CLEANUP_DISCOVERY_OWNER_STATE" || return 1
}

cleanup_discovery_note_owner() {
    _cdno_dir=${1:-}
    _cdno_label=${2:-owner}
    _cdno_proc=${3:-/proc}
    _cdno_role=${4:-runtime_owner}
    _cdno_source=${5:-$_cdno_label}
    cleanup_discovery_owner_state "$_cdno_dir" "$_cdno_proc" "$_cdno_role" "$_cdno_source" || {
        cleanup_discovery_note BLOCKING "$_cdno_label-unverifiable"
        return 1
    }
    case "$CLEANUP_DISCOVERY_OWNER_STATE" in
        absent|dead|reused) return 0 ;;
        live) cleanup_discovery_note BUSY "$_cdno_label-active" ;;
        *) cleanup_discovery_note BLOCKING "$_cdno_label-$CLEANUP_DISCOVERY_OWNER_STATE" ;;
    esac
}

cleanup_discovery_one_line() {
    _cdol_file=${1:-}
    _cdol_max=${2:-256}
    cleanup_discovery_record "$_cdol_file" "$_cdol_max" || return 1
    _cdol_value=$(cat "$_cdol_file" 2>/dev/null) || return 1
    case "$_cdol_value" in *'
'*) return 1 ;; esac
    _cdol_size=$(wc -c < "$_cdol_file" 2>/dev/null | awk '{print $1}') || return 1
    [ "$_cdol_size" = "$((${#_cdol_value} + 1))" ] 2>/dev/null || return 1
    CLEANUP_DISCOVERY_LINE=$_cdol_value
}

cleanup_discovery_epoch() {
    case "${1:-}" in 0|[1-9]*) ;; *) return 1 ;; esac
    case "$1" in *[!0-9]*) return 1 ;; esac
    [ "${#1}" -le 10 ] && [ "$1" -le 2147483647 ] 2>/dev/null
}

cleanup_discovery_info_epoch() {
    case "${1:-}" in 0|[1-9]*) ;; *) return 1 ;; esac
    case "$1" in *[!0-9]*) return 1 ;; esac
    [ "${#1}" -le 20 ] && { [ "$1" = 0 ] || [ "${1#0}" = "$1" ]; }
}

cleanup_discovery_lock_root() {
    _cdlr_root="$CLEANUP_DISCOVERY_RUNTIME_ROOT/locks"
    cleanup_discovery_path_state "$_cdlr_root" || {
        CLEANUP_DISCOVERY_LOCK_ROOT_STATE=unknown
        cleanup_discovery_census_state_add runtime_locks lock_root unknown || CLEANUP_CENSUS_ERROR=1
        cleanup_discovery_note BLOCKING lock-root-unobservable
        return 1
    }
    CLEANUP_DISCOVERY_LOCK_ROOT_STATE=$CLEANUP_DISCOVERY_PATH_STATE
    cleanup_discovery_census_state_add runtime_locks lock_root "$CLEANUP_DISCOVERY_LOCK_ROOT_STATE" || CLEANUP_CENSUS_ERROR=1
    case "$CLEANUP_DISCOVERY_LOCK_ROOT_STATE" in
        absent)
            if [ "${CLEANUP_DISCOVERY_BORROWED:-no}" = yes ]; then
                cleanup_discovery_note BLOCKING maintenance-parent-missing
                return 1
            fi
            return 0
            ;;
        present)
            [ -d "$_cdlr_root" ] && [ ! -L "$_cdlr_root" ] || {
                cleanup_discovery_note BLOCKING lock-root-obstructed
                return 1
            }
            ;;
        *)
            cleanup_discovery_note BLOCKING lock-root-unobservable
            return 1
            ;;
    esac
    _cdlr_count=0
    for _cdlr_entry in "$_cdlr_root"/* "$_cdlr_root"/.[!.]* "$_cdlr_root"/..?*; do
        [ -e "$_cdlr_entry" ] || [ -L "$_cdlr_entry" ] || continue
        _cdlr_count=$((_cdlr_count + 1))
        [ "$_cdlr_count" -le 256 ] || {
            cleanup_discovery_note BLOCKING lock-root-entry-limit
            return 1
        }
        _cdlr_name=${_cdlr_entry##*/}
        case "$_cdlr_name" in
            dhcp_hold|observation)
                [ -d "$_cdlr_entry" ] && [ ! -L "$_cdlr_entry" ] &&
                    [ -r "$_cdlr_entry" ] && [ -x "$_cdlr_entry" ] ||
                    cleanup_discovery_note BLOCKING runtime-subroot-obstructed
                ;;
            native_auth.snapshot.*)
                cleanup_discovery_note BLOCKING native-auth-transaction-present
                ;;
            heal_event.last|vlan_event.last|vlan_heal.last|vlan_health_ok.last|vlan_last_mismatch.last|mac_precondition_heal.last|self_restart.marker)
                cleanup_discovery_record "$_cdlr_entry" 21 || {
                    cleanup_discovery_note BLOCKING informational-state-unreadable
                    continue
                }
                _cdlr_epoch=$(cat "$_cdlr_entry" 2>/dev/null) || _cdlr_epoch=
                cleanup_discovery_info_epoch "$_cdlr_epoch" &&
                    [ "$(wc -c < "$_cdlr_entry" 2>/dev/null)" = "$(printf '%s\n' "$_cdlr_epoch" | wc -c)" ] ||
                    cleanup_discovery_note BLOCKING informational-state-malformed
                ;;
            merv_boot_shield.active|merv_boot_shield.ready|merv_boot_shield.handoff|merv_boot_shield.pid|merv_boot_shield.pid.start|merv_dhcp_hold.active)
                cleanup_discovery_note BLOCKING safety-marker-present
                ;;
            .*.lock.dead.*|.*.lock.reused.*|.state.lock.dead.*|.state.lock.reused.*)
                cleanup_discovery_owner_state "$_cdlr_entry" "$CLEANUP_DISCOVERY_PROC_ROOT" quarantined_owner "quarantine_$_cdlr_name" || {
                    cleanup_discovery_note BLOCKING quarantined-owner-unverifiable
                    continue
                }
                case "$CLEANUP_DISCOVERY_OWNER_STATE" in
                    dead|reused) ;;
                    *) cleanup_discovery_note BLOCKING quarantined-owner-contradictory ;;
                esac
                ;;
            mervlan_maintenance.lock|mervlan_action.lock|mervlan_manager.lock|vlan_event.lock|execute_nodes.lock|client_collect.lock|sync_nodes.lock|mac_client_meta.lock|mac_snapshot.lock|merv_boot_shield.transient.lock|*.lock)
                _cdlr_role=runtime_lock_owner
                [ "$_cdlr_entry" != "$CLEANUP_DISCOVERY_MAINTENANCE" ] || _cdlr_role=maintenance_owner
                cleanup_discovery_owner_state "$_cdlr_entry" "$CLEANUP_DISCOVERY_PROC_ROOT" "$_cdlr_role" "runtime_lock_$_cdlr_name" || {
                    cleanup_discovery_note BLOCKING runtime-owner-unverifiable
                    continue
                }
                if [ "$_cdlr_entry" = "$CLEANUP_DISCOVERY_MAINTENANCE" ] &&
                   [ "$CLEANUP_DISCOVERY_BORROWED" = yes ] &&
                   [ "$CLEANUP_DISCOVERY_OWNER_STATE" = live ]; then
                    if [ "$CLEANUP_DISCOVERY_OWNER_PID" = "$OWNER_PID" ] &&
                       [ "$CLEANUP_DISCOVERY_OWNER_START" = "$OWNER_START" ] &&
                       [ "$CLEANUP_DISCOVERY_OWNER_NONCE" = "$MAINTENANCE_NONCE" ]; then
                        :
                    else
                        cleanup_discovery_note BLOCKING borrowed-maintenance-owner-conflict
                    fi
                else
                    case "$CLEANUP_DISCOVERY_OWNER_STATE" in
                        absent|dead|reused) ;;
                        live) cleanup_discovery_note BUSY runtime-owner-active ;;
                        *) cleanup_discovery_note BLOCKING runtime-owner-unknown ;;
                    esac
                fi
                ;;
            *) cleanup_discovery_note BLOCKING unknown-lock-entry ;;
        esac
    done
}

cleanup_discovery_continuation_one() {
    _cdco_dir=${1:-}
    _cdco_token=${2:-}
    _cdco_file="$_cdco_dir/lease"
    case "$_cdco_token" in ''|*[!A-Za-z0-9._-]*)
        cleanup_discovery_note BLOCKING continuation-name-malformed
        return 1 ;;
    esac
    [ "${#_cdco_token}" -le 160 ] || {
        cleanup_discovery_note BLOCKING continuation-name-malformed
        return 1
    }
    [ -d "$_cdco_dir" ] && [ ! -L "$_cdco_dir" ] || {
        cleanup_discovery_note BLOCKING continuation-dir-obstructed
        return 1
    }
    cleanup_discovery_record "$_cdco_file" 2048 -rw------- || {
        cleanup_discovery_note BLOCKING continuation-lease-unreadable
        return 1
    }
    _cdco_values=$(awk -F= '
      BEGIN {
        split("format lease_token operation run_token parent_type parent_path parent_pid parent_start_time parent_nonce child_pid child_start_time state", k, " ")
        for (i in k) required[k[i]]=1
      }
      NF!=2 || !($1 in required) || seen[$1]++ { bad=1; next }
      {
        v[$1]=$2; count++
        if ($1=="format" && $2!="1") bad=1
        if (($1=="lease_token" || $1=="run_token" || $1=="parent_nonce") && $2!~/^[A-Za-z0-9._:-]+$/) bad=1
        if ($1=="operation" && $2!~/^[A-Za-z0-9_.-]+$/) bad=1
        if ($1=="parent_type" && $2!~/^(action|maintenance|runtime)$/) bad=1
        if ($1=="parent_path" && $2!~/^\/[A-Za-z0-9_.\/-]+$/) bad=1
        if (($1=="parent_pid" || $1=="parent_start_time") && $2!~/^[1-9][0-9]*$/) bad=1
        if (($1=="child_pid" || $1=="child_start_time") && $2!="none" && $2!~/^[1-9][0-9]*$/) bad=1
        if ($1=="state" && $2!~/^(pending|active|terminal)$/) bad=1
      }
      END {
        if (NR!=12 || count!=12 || bad) exit 2
        for (x in required) if (seen[x]!=1) exit 2
        print v["lease_token"],v["operation"],v["run_token"],v["parent_type"],v["parent_path"],v["parent_pid"],v["parent_start_time"],v["parent_nonce"],v["child_pid"],v["child_start_time"],v["state"]
      }
    ' "$_cdco_file" 2>/dev/null) || {
        cleanup_discovery_note BLOCKING continuation-lease-malformed
        return 1
    }
    read -r _cdco_actual_token _cdco_operation _cdco_run _cdco_parent_type _cdco_parent_path \
        _cdco_parent_pid _cdco_parent_start _cdco_parent_nonce _cdco_child_pid \
        _cdco_child_start _cdco_state <<EOF_DISCOVERY_CONTINUATION
$_cdco_values
EOF_DISCOVERY_CONTINUATION
    [ "$_cdco_actual_token" = "$_cdco_token" ] || {
        cleanup_discovery_note BLOCKING continuation-token-mismatch
        return 1
    }
    case "$_cdco_parent_type:$_cdco_parent_path" in
        maintenance:/tmp/mervlan_tmp/locks/mervlan_maintenance.lock|\
        action:/tmp/mervlan_tmp/locks/mervlan_action.lock|\
        runtime:/tmp/mervlan_tmp/locks/*) ;;
        *) cleanup_discovery_note BLOCKING continuation-parent-path-invalid; return 1 ;;
    esac
    case "$_cdco_parent_path" in
        *..*|*//*|*[!A-Za-z0-9_./-]*)
            cleanup_discovery_note BLOCKING continuation-parent-path-invalid
            return 1 ;;
    esac
    case "$_cdco_state:$_cdco_child_pid:$_cdco_child_start" in
        pending:none:none|pending:[1-9]*:[1-9]*|active:[1-9]*:[1-9]*)
            cleanup_discovery_note BUSY continuation-pending-or-active
            if [ "$_cdco_child_pid:$_cdco_child_start" != none:none ] &&
               [ "${CLEANUP_CENSUS_CAPTURE:-0}" = 1 ]; then
                cleanup_discovery_process_state "$_cdco_child_pid" "$_cdco_child_start" "$CLEANUP_DISCOVERY_PROC_ROOT" continuation_child "lease_$_cdco_token" none ||
                    cleanup_discovery_note BLOCKING continuation-child-unobservable
            fi
            ;;
        terminal:[1-9]*:[1-9]*)
            cleanup_discovery_process_state "$_cdco_child_pid" "$_cdco_child_start" "$CLEANUP_DISCOVERY_PROC_ROOT" continuation_child "lease_$_cdco_token" none || {
                cleanup_discovery_note BLOCKING continuation-child-unobservable
                return 1
            }
            case "$CLEANUP_DISCOVERY_PROCESS_STATE" in
                dead|reused) ;;
                live) cleanup_discovery_note BUSY continuation-terminal-child-live ;;
                *) cleanup_discovery_note BLOCKING continuation-child-unobservable ;;
            esac
            ;;
        *) cleanup_discovery_note BLOCKING continuation-state-malformed ;;
    esac
    cleanup_discovery_census_relation_add \
        "relation|continuations|lease_$_cdco_token|$_cdco_operation|$_cdco_run|$_cdco_parent_type|$_cdco_parent_path|$_cdco_parent_pid|$_cdco_parent_start|$_cdco_parent_nonce|$_cdco_child_pid|$_cdco_child_start|$_cdco_state" || {
        cleanup_discovery_note BLOCKING continuation-provenance-unrecordable
        return 1
    }
    [ "$(LC_ALL=C ls -A "$_cdco_dir" 2>/dev/null)" = lease ] || {
        cleanup_discovery_note BLOCKING continuation-extra-entry
        return 1
    }
}

cleanup_discovery_continuations() {
    _cdcr_root="$CLEANUP_DISCOVERY_RUNTIME_ROOT/continuations"
    cleanup_discovery_path_state "$_cdcr_root" || {
        cleanup_discovery_note BLOCKING continuation-root-unobservable
        return 1
    }
    [ "$CLEANUP_DISCOVERY_PATH_STATE" = present ] || return 0
    [ "$(cleanup_mode "$_cdcr_root")" = drwx------ ] || {
        cleanup_discovery_note BLOCKING continuation-root-permissions-invalid
        return 1
    }
    _cdcr_count=0
    for _cdcr_dir in "$_cdcr_root"/* "$_cdcr_root"/.[!.]* "$_cdcr_root"/..?*; do
        [ -e "$_cdcr_dir" ] || [ -L "$_cdcr_dir" ] || continue
        _cdcr_count=$((_cdcr_count + 1))
        [ "$_cdcr_count" -le 512 ] || {
            cleanup_discovery_note BLOCKING continuation-entry-limit
            return 1
        }
        cleanup_discovery_continuation_one "$_cdcr_dir" "${_cdcr_dir##*/}" || :
    done
}

cleanup_discovery_observation_fault() {
    _cdof_file=${1:-}
    _cdof_name=${_cdof_file##*/}
    cleanup_discovery_record "$_cdof_file" 128 || return 1
    awk -F= -v name="$_cdof_name" '
      BEGIN { n=split(name,a,"-"); if(n!=4 || a[1]!~/^(snapshot|collection)$/) bad=1
        for(i=2;i<=4;i++) if(a[i]!~/^(0|[1-9][0-9]*)$/ || length(a[i])>10 || a[i]+0>2147483647) bad=1
        if(a[4]=="0") bad=1 }
      NF!=2 || seen[$1]++ { bad=1 }
      $1=="operation" { if($2!=a[1]) bad=1; next }
      $1=="generation" { if($2!=a[2]) bad=1; next }
      $1=="epoch" { if($2!~/^(0|[1-9][0-9]*)$/ || length($2)>10 || $2+0>2147483647) bad=1; next }
      { bad=1 }
      END { exit (bad || NR!=3 || !seen["operation"] || !seen["generation"] || !seen["epoch"]) }
    ' "$_cdof_file" >/dev/null 2>&1
}

cleanup_discovery_observation() {
    _cdo_root="$CLEANUP_DISCOVERY_RUNTIME_ROOT/locks/observation"
    cleanup_discovery_path_state "$_cdo_root" || {
        cleanup_discovery_note BLOCKING observation-root-unobservable
        return 1
    }
    [ "$CLEANUP_DISCOVERY_PATH_STATE" = present ] || return 0
    _cdo_count=0
    for _cdo_entry in "$_cdo_root"/* "$_cdo_root"/.[!.]* "$_cdo_root"/..?*; do
        [ -e "$_cdo_entry" ] || [ -L "$_cdo_entry" ] || continue
        _cdo_count=$((_cdo_count + 1))
        [ "$_cdo_count" -le 128 ] || {
            cleanup_discovery_note BLOCKING observation-entry-limit
            return 1
        }
        _cdo_name=${_cdo_entry##*/}
        case "$_cdo_name" in
            request.lock|worker.lock)
                cleanup_discovery_note_owner "$_cdo_entry" "observation-owner" "$CLEANUP_DISCOVERY_PROC_ROOT" observation_lock_owner "observation_$_cdo_name"
                ;;
            .request.lock.dead.*|.request.lock.reused.*|.worker.lock.dead.*|.worker.lock.reused.*)
                cleanup_discovery_owner_state "$_cdo_entry" "$CLEANUP_DISCOVERY_PROC_ROOT" quarantined_observation_owner "observation_quarantine_$_cdo_name" || {
                    cleanup_discovery_note BLOCKING observation-quarantined-owner-unverifiable
                    continue
                }
                case "$CLEANUP_DISCOVERY_OWNER_STATE" in
                    dead|reused) ;;
                    *) cleanup_discovery_note BLOCKING observation-quarantined-owner-contradictory ;;
                esac
                ;;
            request.state)
                cleanup_discovery_record "$_cdo_entry" 256 || {
                    cleanup_discovery_note BLOCKING observation-state-unreadable
                    continue
                }
                _cdo_values=$(awk -F= '
                  BEGIN { a["snapshot_requested_generation"]=1; a["snapshot_completed_generation"]=1; a["collection_requested_generation"]=1; a["collection_completed_generation"]=1 }
                  NF!=2 || !($1 in a) || seen[$1]++ { bad=1; next }
                  $2!~/^(0|[1-9][0-9]*)$/ || length($2)>10 || $2+0>2147483647 { bad=1 }
                  { v[$1]=$2; count++ }
                  END { if(bad || count!=4) exit 2; for(k in a) if(seen[k]!=1) exit 2
                    print v["snapshot_requested_generation"],v["snapshot_completed_generation"],v["collection_requested_generation"],v["collection_completed_generation"] }
                ' "$_cdo_entry" 2>/dev/null) || {
                    cleanup_discovery_note BLOCKING observation-generation-malformed
                    continue
                }
                read -r _cdo_sr _cdo_sc _cdo_cr _cdo_cc <<EOF_DISCOVERY_OBSERVATION
$_cdo_values
EOF_DISCOVERY_OBSERVATION
                if [ "$_cdo_sr" -gt "$_cdo_sc" ] || [ "$_cdo_cr" -gt "$_cdo_cc" ]; then
                    cleanup_discovery_note BUSY observation-generation-pending
                fi
                ;;
            faults)
                [ -d "$_cdo_entry" ] && [ ! -L "$_cdo_entry" ] || {
                    cleanup_discovery_note BLOCKING observation-faults-obstructed
                    continue
                }
                for _cdo_fault in "$_cdo_entry"/* "$_cdo_entry"/.[!.]* "$_cdo_entry"/..?*; do
                    [ -e "$_cdo_fault" ] || [ -L "$_cdo_fault" ] || continue
                    cleanup_discovery_observation_fault "$_cdo_fault" ||
                        cleanup_discovery_note BLOCKING observation-fault-invalid
                done
                ;;
            snapshot.reset.generation)
                cleanup_discovery_record "$_cdo_entry" 64 || {
                    cleanup_discovery_note BLOCKING observation-reset-unreadable
                    continue
                }
                _cdo_reset=$(cat "$_cdo_entry" 2>/dev/null) || _cdo_reset=
                case "$_cdo_reset" in ''|*[!0-9]*|0[0-9]*)
                    cleanup_discovery_note BLOCKING observation-reset-malformed ;;
                    *)
                        [ "${#_cdo_reset}" -le 10 ] && [ "$_cdo_reset" -le 2147483647 ] 2>/dev/null ||
                            cleanup_discovery_note BLOCKING observation-reset-malformed
                        [ "$_cdo_reset" = 0 ] || cleanup_discovery_note BUSY observation-reset-pending
                        ;;
                esac
                ;;
            .request.state.tmp.*)
                cleanup_discovery_note BLOCKING observation-partial-publication
                ;;
            *) cleanup_discovery_note BLOCKING unknown-observation-entry ;;
        esac
    done
}

cleanup_discovery_reconciliation() {
    _cdrs_file="$CLEANUP_DISCOVERY_STATE_ROOT/settings_reconcile.state"
    cleanup_discovery_path_state "$_cdrs_file" || {
        cleanup_discovery_note BLOCKING settings-reconcile-unobservable
        return 1
    }
    case "$CLEANUP_DISCOVERY_PATH_STATE" in
        absent) ;;
        present)
            cleanup_discovery_record "$_cdrs_file" 2048 || {
                cleanup_discovery_note BLOCKING settings-reconcile-unreadable
                return 1
            }
            _cdrs_status=$(awk -F= '
              BEGIN { split("format generation settings_digest node_list_digest status attempt next_epoch updated_epoch",k," "); for(i in k)a[k[i]]=1 }
              NF!=2 || !($1 in a) || seen[$1]++ { bad=1; next }
              { v[$1]=$2; count++ }
              END {
                if(bad || count!=8) exit 2
                for(x in a) if(seen[x]!=1) exit 2
                if(v["format"]!="1" || v["generation"]!~/^[1-9][0-9]*$/ || length(v["generation"])>10 || v["generation"]+0>2147483647) exit 2
                if(v["settings_digest"]!~/^[A-Za-z0-9._:\/-]+$/ || length(v["settings_digest"])>256) exit 2
                if(v["node_list_digest"]!~/^[A-Za-z0-9._:\/-]+$/ || length(v["node_list_digest"])>256) exit 2
                if(v["status"]!~/^(pending|queued|running|blocked|retry|paused|verified)$/) exit 2
                if(v["attempt"]!~/^(0|[1-9][0-9]*)$/ || length(v["attempt"])>10 || v["attempt"]+0>100000) exit 2
                if(v["next_epoch"]!~/^(0|[1-9][0-9]*)$/ || length(v["next_epoch"])>10 || v["next_epoch"]+0>2147483647) exit 2
                if(v["updated_epoch"]!~/^(0|[1-9][0-9]*)$/ || length(v["updated_epoch"])>10 || v["updated_epoch"]+0>2147483647) exit 2
                print v["status"]
              }
            ' "$_cdrs_file" 2>/dev/null) || {
                cleanup_discovery_note BLOCKING settings-reconcile-malformed
                return 1
            }
            case "$_cdrs_status" in
                pending|queued|running|retry) cleanup_discovery_note BUSY settings-reconcile-active ;;
                blocked|paused|verified) ;;
                *) cleanup_discovery_note BLOCKING settings-reconcile-status-unknown ;;
            esac
            ;;
        *) cleanup_discovery_note BLOCKING settings-reconcile-obstructed ;;
    esac
    _cdrs_node="$CLEANUP_DISCOVERY_STATE_ROOT/node_reconcile.pending"
    cleanup_discovery_path_state "$_cdrs_node" || {
        cleanup_discovery_note BLOCKING node-reconcile-unobservable
        return 1
    }
    case "$CLEANUP_DISCOVERY_PATH_STATE" in
        absent) ;;
        present)
            cleanup_discovery_record "$_cdrs_node" 1024 || {
                cleanup_discovery_note BLOCKING node-reconcile-unreadable
                return 1
            }
            cleanup_discovery_note BLOCKING node-reconcile-pending
            ;;
        *) cleanup_discovery_note BLOCKING node-reconcile-obstructed ;;
    esac
}

cleanup_discovery_dhcp_handoff() {
    _cdh_dir=${1:-}
    _cdh_name=${_cdh_dir##*/}
    [ -d "$_cdh_dir" ] && [ ! -L "$_cdh_dir" ] || return 1
    case "$_cdh_name" in ''|.|..|*[!A-Za-z0-9._-]*) return 1 ;; esac
    [ "${#_cdh_name}" -le 255 ] || return 1
    _cdh_count=0
    for _cdh_entry in "$_cdh_dir"/* "$_cdh_dir"/.[!.]* "$_cdh_dir"/..?*; do
        [ -e "$_cdh_entry" ] || [ -L "$_cdh_entry" ] || continue
        _cdh_count=$((_cdh_count + 1))
        case "${_cdh_entry##*/}" in
            handoff_id|parent_owner_type|parent_run_id|parent_token_reference|child_owner_type|requested_epoch|handoff_state|ready|ack_child_run_id|ack_child_token_reference|ack_epoch|verification_id|completed_epoch|parent_retired_epoch) ;;
            *) return 1 ;;
        esac
    done
    [ "$_cdh_count" -eq 14 ] || return 1
    for _cdh_field in handoff_id parent_owner_type parent_run_id parent_token_reference child_owner_type requested_epoch handoff_state ready ack_child_run_id ack_child_token_reference ack_epoch verification_id completed_epoch parent_retired_epoch; do
        cleanup_discovery_one_line "$_cdh_dir/$_cdh_field" 256 || return 1
        case "$_cdh_field" in
            handoff_id) _cdh_id=$CLEANUP_DISCOVERY_LINE ;;
            parent_owner_type) _cdh_parent_type=$CLEANUP_DISCOVERY_LINE ;;
            parent_run_id) _cdh_parent_run=$CLEANUP_DISCOVERY_LINE ;;
            parent_token_reference) _cdh_parent_ref=$CLEANUP_DISCOVERY_LINE ;;
            child_owner_type) _cdh_child_type=$CLEANUP_DISCOVERY_LINE ;;
            requested_epoch) _cdh_requested=$CLEANUP_DISCOVERY_LINE ;;
            handoff_state) _cdh_state=$CLEANUP_DISCOVERY_LINE ;;
            ready) _cdh_ready=$CLEANUP_DISCOVERY_LINE ;;
            ack_child_run_id) _cdh_ack_run=$CLEANUP_DISCOVERY_LINE ;;
            ack_child_token_reference) _cdh_ack_ref=$CLEANUP_DISCOVERY_LINE ;;
            ack_epoch) _cdh_ack_epoch=$CLEANUP_DISCOVERY_LINE ;;
            verification_id) _cdh_verify=$CLEANUP_DISCOVERY_LINE ;;
            completed_epoch) _cdh_completed=$CLEANUP_DISCOVERY_LINE ;;
            parent_retired_epoch) _cdh_retired=$CLEANUP_DISCOVERY_LINE ;;
        esac
    done
    [ "$_cdh_id" = "$_cdh_name" ] || return 1
    case "$_cdh_parent_type:$_cdh_child_type" in
        boot-watchdog:*|manager:*|heal:*|recovery:*) ;;
        *) return 1 ;;
    esac
    case "$_cdh_child_type" in boot-watchdog|manager|heal|recovery) ;; *) return 1 ;; esac
    for _cdh_id_value in "$_cdh_parent_run" "$_cdh_parent_ref" "$_cdh_ack_run" "$_cdh_ack_ref" "$_cdh_verify"; do
        case "$_cdh_id_value" in ''|.|..|*[!A-Za-z0-9._-]*) return 1 ;; esac
        [ "${#_cdh_id_value}" -le 255 ] || return 1
    done
    cleanup_discovery_epoch "$_cdh_requested" && [ "$_cdh_requested" != 0 ] || return 1
    cleanup_discovery_epoch "$_cdh_ack_epoch" && [ "$_cdh_ack_epoch" != 0 ] || return 1
    cleanup_discovery_epoch "$_cdh_completed" && [ "$_cdh_completed" != 0 ] || return 1
    cleanup_discovery_epoch "$_cdh_retired" && [ "$_cdh_retired" != 0 ] || return 1
    [ "$_cdh_state" = completed ] && [ "$_cdh_ready" = 1 ] || return 1
    for _cdh_ref in "$_cdh_parent_ref" "$_cdh_ack_ref"; do
        cleanup_discovery_path_state "$CLEANUP_DISCOVERY_RUNTIME_ROOT/locks/dhcp_hold/owners/$_cdh_ref" || return 1
        [ "$CLEANUP_DISCOVERY_PATH_STATE" = absent ] || return 1
    done
}

cleanup_discovery_dhcp_heal_pending() {
    _cdhp_file=${1:-}
    cleanup_discovery_record "$_cdhp_file" 1024 || return 1
    _cdhp_values=$(awk -F= '
      NR==1 && $1=="reason" && $2~/^[A-Za-z0-9._-]+$/ { reason=$2; next }
      NR==2 && $1=="requested_epoch" && $2~/^(0|[1-9][0-9]*)$/ { epoch=$2; next }
      NR==3 && $1=="attached_handoff" && $2~/^[A-Za-z0-9._-]+$/ { attached=$2; next }
      { bad=1 }
      END { if(bad || NR!=3 || !reason || !epoch || !attached) exit 1; print reason,epoch,attached }
    ' "$_cdhp_file" 2>/dev/null) || return 1
    read -r _cdhp_reason _cdhp_epoch _cdhp_attached <<EOF_DISCOVERY_DHCP_HEAL
$_cdhp_values
EOF_DISCOVERY_DHCP_HEAL
    cleanup_discovery_epoch "$_cdhp_epoch" || return 1
    cleanup_discovery_dhcp_handoff "$CLEANUP_DISCOVERY_RUNTIME_ROOT/locks/dhcp_hold/handoffs/$_cdhp_attached" || return 1
    [ "$_cdhp_attached" = "${_cdhp_attached##*/}" ] &&
        [ "$_cdh_parent_type" = heal ] && [ "$_cdh_child_type" = manager ]
}

cleanup_discovery_dhcp_state_lock() {
    _cdsl_dir=${1:-}
    [ -d "$_cdsl_dir" ] && [ ! -L "$_cdsl_dir" ] || return 1
    _cdsl_count=0
    for _cdsl_entry in "$_cdsl_dir"/* "$_cdsl_dir"/.[!.]* "$_cdsl_dir"/..?*; do
        [ -e "$_cdsl_entry" ] || [ -L "$_cdsl_entry" ] || continue
        _cdsl_count=$((_cdsl_count + 1))
        case "${_cdsl_entry##*/}" in pid|proc_start_time|created_epoch|owner_nonce) ;; *) return 1 ;; esac
    done
    [ "$_cdsl_count" -eq 4 ] || return 1
    for _cdsl_field in pid proc_start_time created_epoch owner_nonce; do
        cleanup_discovery_one_line "$_cdsl_dir/$_cdsl_field" 256 || return 1
        case "$_cdsl_field" in
            pid) _cdsl_pid=$CLEANUP_DISCOVERY_LINE ;;
            proc_start_time) _cdsl_start=$CLEANUP_DISCOVERY_LINE ;;
            created_epoch) _cdsl_created=$CLEANUP_DISCOVERY_LINE ;;
            owner_nonce) _cdsl_nonce=$CLEANUP_DISCOVERY_LINE ;;
        esac
    done
    cleanup_discovery_epoch "$_cdsl_pid" && [ "$_cdsl_pid" != 0 ] || return 1
    cleanup_discovery_epoch "$_cdsl_start" && [ "$_cdsl_start" != 0 ] || return 1
    cleanup_discovery_epoch "$_cdsl_created" && [ "$_cdsl_created" != 0 ] || return 1
    case "$_cdsl_nonce" in ''|*[!A-Za-z0-9._:-]*) return 1 ;; esac
    [ "${#_cdsl_nonce}" -le 160 ] || return 1
    cleanup_discovery_process_state "$_cdsl_pid" "$_cdsl_start" "$CLEANUP_DISCOVERY_PROC_ROOT" dhcp_state_lock_owner dhcp_state_lock "$_cdsl_nonce" || return 1
    case "$CLEANUP_DISCOVERY_PROCESS_STATE" in
        live) cleanup_discovery_note BUSY dhcp-state-lock-active ;;
        dead|reused) cleanup_discovery_note BLOCKING dhcp-state-lock-stale ;;
        *) cleanup_discovery_note BLOCKING dhcp-state-lock-unobservable ;;
    esac
}

cleanup_discovery_dhcp_rules() {
    _cddr_ebtables=
    for _cddr_candidate in /usr/sbin/ebtables /usr/bin/ebtables /sbin/ebtables /bin/ebtables; do
        if [ -f "$_cddr_candidate" ] && [ -x "$_cddr_candidate" ]; then
            _cddr_ebtables=$_cddr_candidate
            break
        fi
    done
    [ -n "$_cddr_ebtables" ] || {
        cleanup_discovery_note BLOCKING dhcp-rules-unobservable
        return 1
    }

    # A visible hold chain is active. If it is absent, both parent chains must
    # be readable and have no jump, matching the existing Q rule query.
    "$_cddr_ebtables" -t filter -L MERV_DHCP_HOLD --Lx >/dev/null 2>&1 && {
        cleanup_discovery_note BUSY dhcp-hold-chain-present
        return 0
    }
    "$_cddr_ebtables" -t filter -L MERV_DHCP_HOLD >/dev/null 2>&1 && {
        cleanup_discovery_note BUSY dhcp-hold-chain-present
        return 0
    }
    for _cddr_parent in FORWARD INPUT; do
        _cddr_dump=$("$_cddr_ebtables" -t filter -L "$_cddr_parent" --Lx 2>/dev/null)
        _cddr_rc=$?
        if [ "$_cddr_rc" -ne 0 ]; then
            _cddr_dump=$("$_cddr_ebtables" -t filter -L "$_cddr_parent" 2>/dev/null) || {
                cleanup_discovery_note BLOCKING dhcp-parent-rules-unobservable
                continue
            }
        fi
        if [ -n "$_cddr_dump" ]; then
            cleanup_discovery_printable_text "$_cddr_dump"
            _cddr_printable_status=$?
            case "$_cddr_printable_status" in
                0) ;;
                1)
                    cleanup_discovery_note BLOCKING dhcp-parent-rules-malformed
                    continue
                    ;;
                *)
                    cleanup_discovery_note BLOCKING dhcp-parent-rules-unobservable
                    continue
                    ;;
            esac
        fi
        _cddr_targets=$(printf '%s\n' "$_cddr_dump" | awk -v chain="$_cddr_parent" '
          function normalize(s,p) {
            gsub(/[[:space:]]+/," ",s)
            sub(/^ /,"",s); sub(/ $/,"",s)
            p="-A " chain " "
            if(index(s,p)>0) s=substr(s,index(s,p)+length(p))
            return s
          }
          NR>1024 || length($0)>4096 { bad=1; next }
          {
            line=normalize($0)
            if(line !~ /^-/) next
            n=split(line,word," ")
            for(i=1;i<n;i++) if(word[i]=="-j" && word[i+1]=="MERV_DHCP_HOLD") { count++; break }
          }
          END { if(bad) exit 2; print count+0 }
        ' 2>/dev/null) || {
            cleanup_discovery_note BLOCKING dhcp-parent-rules-malformed
            continue
        }
        case "$_cddr_targets" in
            0) ;;
            *[!0-9]*|'') cleanup_discovery_note BLOCKING dhcp-parent-rules-malformed ;;
            *) cleanup_discovery_note BUSY dhcp-parent-jump-present ;;
        esac
    done
}

cleanup_discovery_dhcp() {
    _cdd_root="$CLEANUP_DISCOVERY_RUNTIME_ROOT/locks/dhcp_hold"
    cleanup_discovery_path_state "$_cdd_root" || {
        cleanup_discovery_note BLOCKING dhcp-state-root-unobservable
        return 1
    }
    if [ "$CLEANUP_DISCOVERY_PATH_STATE" != present ]; then
        cleanup_discovery_dhcp_rules
        return 0
    fi
    _cdd_count=0
    for _cdd_entry in "$_cdd_root"/* "$_cdd_root"/.[!.]* "$_cdd_root"/..?*; do
        [ -e "$_cdd_entry" ] || [ -L "$_cdd_entry" ] || continue
        _cdd_count=$((_cdd_count + 1))
        [ "$_cdd_count" -le 256 ] || {
            cleanup_discovery_note BLOCKING dhcp-state-entry-limit
            return 1
        }
        _cdd_name=${_cdd_entry##*/}
        case "$_cdd_name" in
            state.lock)
                cleanup_discovery_dhcp_state_lock "$_cdd_entry" ||
                    cleanup_discovery_note BLOCKING dhcp-state-lock-malformed
                ;;
            state.lock.stale.*|state.lock.incomplete-stale.*|state.lock.incomplete.*)
                # These are owner-lock quarantine records. Until the full
                # publication/age proof is available, preserve as blocking.
                cleanup_discovery_note BLOCKING dhcp-state-lock-tombstone-present
                ;;
            handoffs)
                [ -d "$_cdd_entry" ] && [ ! -L "$_cdd_entry" ] || {
                    cleanup_discovery_note BLOCKING dhcp-handoff-root-obstructed
                    continue
                }
                for _cdd_hand in "$_cdd_entry"/* "$_cdd_entry"/.[!.]* "$_cdd_entry"/..?*; do
                    [ -e "$_cdd_hand" ] || [ -L "$_cdd_hand" ] || continue
                    cleanup_discovery_dhcp_handoff "$_cdd_hand" ||
                        cleanup_discovery_note BLOCKING dhcp-handoff-active-or-invalid
                done
                ;;
            heal.pending)
                cleanup_discovery_dhcp_heal_pending "$_cdd_entry" ||
                    cleanup_discovery_note BLOCKING dhcp-heal-pending-unresolved
                ;;
            faults|intents|owners|failsafe)
                [ -d "$_cdd_entry" ] && [ ! -L "$_cdd_entry" ] &&
                    [ -r "$_cdd_entry" ] && [ -x "$_cdd_entry" ] || {
                    cleanup_discovery_note BLOCKING dhcp-state-dir-obstructed
                    continue
                }
                for _cdd_child in "$_cdd_entry"/* "$_cdd_entry"/.[!.]* "$_cdd_entry"/..?*; do
                    [ -e "$_cdd_child" ] || [ -L "$_cdd_child" ] || continue
                    cleanup_discovery_note BLOCKING dhcp-safety-state-present
                done
                ;;
            recovery.pending)
                cleanup_discovery_note BLOCKING dhcp-recovery-pending
                ;;
            *) cleanup_discovery_note BLOCKING unknown-dhcp-state ;;
        esac
    done
    cleanup_discovery_dhcp_rules
}

cleanup_discovery_node_job_result() {
    _cdnjr_dir=${1:-}
    _cdnjr_node=${_cdnjr_dir##*/node_}
    _cdnjr_relative=${_cdnjr_dir#"$CLEANUP_DISCOVERY_RUNTIME_ROOT/node_jobs/"}
    _cdnjr_identity=$(printf '%s\n' "$_cdnjr_relative" | sed 's|/|_|g') || return 1
    case "$_cdnjr_identity" in ''|*[!A-Za-z0-9._-]*)
        cleanup_discovery_note BLOCKING node-job-path-provenance-invalid
        return 1 ;;
    esac
    _cdnjr_result_source="node_job_${_cdnjr_identity}_result"
    _cdnjr_file="$_cdnjr_dir/result"
    case "$_cdnjr_node" in 1|2|3|4|5|6|7|8|9|10) ;; *)
        cleanup_discovery_note BLOCKING node-job-node-id-invalid
        return 1 ;;
    esac
    cleanup_discovery_record "$_cdnjr_file" 2048 -rw------- || {
        cleanup_discovery_note BLOCKING node-job-result-missing-or-unreadable
        return 1
    }
    _cdnjr_values=$(awk -F= -v expected_node="$_cdnjr_node" '
      BEGIN { split("format_version state node_id phase started_epoch completed_epoch reason owner_pid owner_start owner_nonce",k," "); for(i in k)a[k[i]]=1 }
      NF!=2 || !($1 in a) || seen[$1]++ { bad=1; next }
      {
        v[$1]=$2; count++
        if (($1=="started_epoch" || $1=="completed_epoch" || $1=="owner_pid" || $1=="owner_start") && ($2!~/^[1-9][0-9]*$/ || length($2)>10 || $2+0>2147483647)) bad=1
        if (($1=="phase" || $1=="reason" || $1=="owner_nonce") && $2!~/^[A-Za-z0-9._-]+$/) bad=1
      }
      END {
        if(bad || count!=10) exit 2
        for(x in a) if(seen[x]!=1) exit 2
        if(v["format_version"]!="2" || v["state"]!~/^(ok|failed|timeout)$/ || v["node_id"]!=expected_node || v["node_id"]!~/^(10|[1-9])$/) exit 2
        if(length(v["phase"])>64 || length(v["reason"])>160 || length(v["owner_nonce"])>160) exit 2
        if(v["completed_epoch"]+0 < v["started_epoch"]+0) exit 2
        print v["state"],v["owner_pid"],v["owner_start"],v["owner_nonce"]
      }
    ' "$_cdnjr_file" 2>/dev/null) || {
        cleanup_discovery_note BLOCKING node-job-result-malformed
        return 1
    }
    read -r _cdnjr_state _cdnjr_owner _cdnjr_owner_start _cdnjr_owner_nonce <<EOF_DISCOVERY_NODE_JOB
$_cdnjr_values
EOF_DISCOVERY_NODE_JOB
    cleanup_discovery_process_state "$_cdnjr_owner" "$_cdnjr_owner_start" "$CLEANUP_DISCOVERY_PROC_ROOT" node_job_owner "$_cdnjr_result_source" "$_cdnjr_owner_nonce" || {
        cleanup_discovery_note BLOCKING node-job-owner-unobservable
        return 1
    }
    case "$CLEANUP_DISCOVERY_PROCESS_STATE" in
        live) cleanup_discovery_note BUSY node-job-owner-active ;;
        dead|reused) ;;
        *) cleanup_discovery_note BLOCKING node-job-owner-unobservable ;;
    esac
    _cdnjr_wrapper=none; _cdnjr_wrapper_start=none
    _cdnjr_child=none; _cdnjr_child_start=none
    for _cdnjr_pair in wrapper.pid:wrapper.proc_start_time child.pid:child.proc_start_time; do
        _cdnjr_pid_file=${_cdnjr_pair%%:*}
        _cdnjr_start_file=${_cdnjr_pair#*:}
        if [ "$_cdnjr_pid_file" = child.pid ]; then
            _cdnjr_has_pid=0; _cdnjr_has_start=0
            [ -e "$_cdnjr_dir/$_cdnjr_pid_file" ] || [ -L "$_cdnjr_dir/$_cdnjr_pid_file" ] && _cdnjr_has_pid=1
            [ -e "$_cdnjr_dir/$_cdnjr_start_file" ] || [ -L "$_cdnjr_dir/$_cdnjr_start_file" ] && _cdnjr_has_start=1
            [ "$_cdnjr_has_pid" = "$_cdnjr_has_start" ] || {
                cleanup_discovery_note BLOCKING node-job-child-identity-incomplete
                continue
            }
            [ "$_cdnjr_has_pid" = 1 ] || continue
        fi
        cleanup_discovery_one_line "$_cdnjr_dir/$_cdnjr_pid_file" 64 || {
            cleanup_discovery_note BLOCKING node-job-process-identity-missing
            continue
        }
        _cdnjr_pid=$CLEANUP_DISCOVERY_LINE
        cleanup_discovery_uint "$_cdnjr_pid" || {
            cleanup_discovery_note BLOCKING node-job-process-identity-malformed
            continue
        }
        cleanup_discovery_one_line "$_cdnjr_dir/$_cdnjr_start_file" 64 || {
            cleanup_discovery_note BLOCKING node-job-process-identity-missing
            continue
        }
        _cdnjr_start=$CLEANUP_DISCOVERY_LINE
        cleanup_discovery_uint "$_cdnjr_start" || {
            cleanup_discovery_note BLOCKING node-job-process-identity-malformed
            continue
        }
        _cdnjr_role=node_job_child
        [ "$_cdnjr_pid_file" != wrapper.pid ] || _cdnjr_role=node_job_wrapper
        _cdnjr_source="node_job_${_cdnjr_identity}_${_cdnjr_pid_file%.*}"
        if [ "$_cdnjr_role" = node_job_wrapper ]; then
            _cdnjr_wrapper=$_cdnjr_pid
            _cdnjr_wrapper_start=$_cdnjr_start
        else
            _cdnjr_child=$_cdnjr_pid
            _cdnjr_child_start=$_cdnjr_start
        fi
        cleanup_discovery_process_state "$_cdnjr_pid" "$_cdnjr_start" "$CLEANUP_DISCOVERY_PROC_ROOT" "$_cdnjr_role" "$_cdnjr_source" none || {
            cleanup_discovery_note BLOCKING node-job-process-unobservable
            continue
        }
        case "$CLEANUP_DISCOVERY_PROCESS_STATE" in
            live) cleanup_discovery_note BUSY node-job-process-active ;;
            dead|reused) ;;
            *) cleanup_discovery_note BLOCKING node-job-process-unobservable ;;
        esac
    done
    cleanup_discovery_census_relation_add \
        "relation|node_jobs|$_cdnjr_result_source|$_cdnjr_state|$_cdnjr_owner|$_cdnjr_owner_start|$_cdnjr_owner_nonce|$_cdnjr_wrapper|$_cdnjr_wrapper_start|$_cdnjr_child|$_cdnjr_child_start" || {
        cleanup_discovery_note BLOCKING node-job-provenance-unrecordable
        return 1
    }
    for _cdnjr_entry in "$_cdnjr_dir"/* "$_cdnjr_dir"/.[!.]* "$_cdnjr_dir"/..?*; do
        [ -e "$_cdnjr_entry" ] || [ -L "$_cdnjr_entry" ] || continue
        _cdnjr_name=${_cdnjr_entry##*/}
        case "$_cdnjr_name" in
            result|wrapper.pid|wrapper.proc_start_time|child.pid|child.proc_start_time|stdout.log|cli.log|vlan.log|client.json|snapshot.json|settings.expected)
                [ ! -L "$_cdnjr_entry" ] && [ -f "$_cdnjr_entry" ] && [ -r "$_cdnjr_entry" ] ||
                    cleanup_discovery_note BLOCKING node-job-entry-obstructed
                ;;
            ssh)
                [ -d "$_cdnjr_entry" ] && [ ! -L "$_cdnjr_entry" ] ||
                    cleanup_discovery_note BLOCKING node-job-ssh-obstructed
                ;;
            ssh_forensics)
                [ -d "$_cdnjr_entry" ] && [ ! -L "$_cdnjr_entry" ] ||
                    cleanup_discovery_note BLOCKING node-job-forensics-obstructed
                [ "$(cleanup_mode "$_cdnjr_entry")" = drwx------ ] ||
                    cleanup_discovery_note BLOCKING node-job-forensics-obstructed
                for _cdnjr_forensic in "$_cdnjr_entry"/* "$_cdnjr_entry"/.[!.]* "$_cdnjr_entry"/..?*; do
                    [ -e "$_cdnjr_forensic" ] || [ -L "$_cdnjr_forensic" ] || continue
                    _cdnjr_fname=${_cdnjr_forensic##*/}
                    case "$_cdnjr_fname" in
                        attempt.*)
                            _cdnjr_pair=$(printf '%s\n' "$_cdnjr_fname" | LC_ALL=C awk -F. '
                              NF==4 && $1=="attempt" && $2~/^[1-9][0-9]*$/ &&
                                $3~/^[1-9][0-9]*$/ && $4=="log" { print $2 ":" $3; good=1 }
                              END { if(NR!=1 || !good) exit 1 }
                            ' 2>/dev/null) || {
                                cleanup_discovery_note BLOCKING node-job-forensics-name-malformed
                                continue
                            }
                            _cdnjr_forensic_pid=${_cdnjr_pair%%:*}
                            _cdnjr_forensic_seq=${_cdnjr_pair#*:}
                            [ "${#_cdnjr_forensic_pid}" -le 10 ] &&
                                [ "$_cdnjr_forensic_pid" -le 2147483647 ] 2>/dev/null &&
                                [ "${#_cdnjr_forensic_seq}" -le 10 ] &&
                                [ "$_cdnjr_forensic_seq" -le 2147483647 ] 2>/dev/null || {
                                cleanup_discovery_note BLOCKING node-job-forensics-name-malformed
                                continue
                            }
                            cleanup_discovery_record "$_cdnjr_forensic" 14811 -rw------- ||
                                cleanup_discovery_note BLOCKING node-job-forensics-record-invalid
                            ;;
                        *) cleanup_discovery_note BLOCKING node-job-forensics-entry-unknown ;;
                    esac
                done
                ;;
            .*) cleanup_discovery_note BLOCKING node-job-partial-publication ;;
            *) cleanup_discovery_note BLOCKING node-job-entry-unknown ;;
        esac
    done
}

cleanup_discovery_node_job_walk() {
    _cdnjw_dir=${1:-}
    _cdnjw_depth=${2:-0}
    _cdnjw_prior_count=${_cdnjw_count:-0}
    [ "$_cdnjw_depth" -le 4 ] 2>/dev/null || {
        cleanup_discovery_note BLOCKING node-job-depth-limit
        return 1
    }
    _cdnjw_count=0
    case "$_cdnjw_depth" in
        0) _cdnjw_saved_count_0=$_cdnjw_prior_count; _cdnjw_saved_dir_0=$_cdnjw_dir ;;
        1) _cdnjw_saved_count_1=$_cdnjw_prior_count; _cdnjw_saved_dir_1=$_cdnjw_dir ;;
        2) _cdnjw_saved_count_2=$_cdnjw_prior_count; _cdnjw_saved_dir_2=$_cdnjw_dir ;;
        3) _cdnjw_saved_count_3=$_cdnjw_prior_count; _cdnjw_saved_dir_3=$_cdnjw_dir ;;
        4) _cdnjw_saved_count_4=$_cdnjw_prior_count; _cdnjw_saved_dir_4=$_cdnjw_dir ;;
    esac
    for _cdnjw_entry in "$_cdnjw_dir"/* "$_cdnjw_dir"/.[!.]* "$_cdnjw_dir"/..?*; do
        [ -e "$_cdnjw_entry" ] || [ -L "$_cdnjw_entry" ] || continue
        _cdnjw_count=$((_cdnjw_count + 1))
        [ "$_cdnjw_count" -le 512 ] || {
            cleanup_discovery_note BLOCKING node-job-entry-limit
            return 1
        }
        _cdnjw_name=${_cdnjw_entry##*/}
        case "$_cdnjw_name" in
            node_[1-9]|node_10|node_[1-9][0-9])
                [ -d "$_cdnjw_entry" ] && [ ! -L "$_cdnjw_entry" ] || {
                    cleanup_discovery_note BLOCKING node-job-dir-obstructed
                    continue
                }
                cleanup_discovery_node_job_result "$_cdnjw_entry" || :
                ;;
            ready)
                if [ ! -L "$_cdnjw_entry" ] && [ -f "$_cdnjw_entry" ] &&
                   cleanup_discovery_node_list "$_cdnjw_entry"; then
                    CLEANUP_DISCOVERY_NODE_READY_COUNT=$((CLEANUP_DISCOVERY_NODE_READY_COUNT + 1))
                else
                    cleanup_discovery_note BLOCKING node-job-ready-malformed
                fi
                ;;
            launched)
                _cdnjw_ready="$_cdnjw_dir/ready"
                [ ! -L "$_cdnjw_entry" ] && [ -f "$_cdnjw_entry" ] &&
                    cleanup_discovery_node_list "$_cdnjw_entry" &&
                    [ ! -L "$_cdnjw_ready" ] && [ -f "$_cdnjw_ready" ] &&
                    cleanup_discovery_node_list "$_cdnjw_ready" || {
                    cleanup_discovery_note BLOCKING node-job-launched-malformed
                    continue
                }
                [ -s "$_cdnjw_entry" ] || {
                    cleanup_discovery_note BLOCKING node-job-launched-empty
                    continue
                }
                CLEANUP_DISCOVERY_NODE_LAUNCHED_COUNT=$((CLEANUP_DISCOVERY_NODE_LAUNCHED_COUNT + 1))
                while IFS=' ' read -r _cdnjw_node _cdnjw_ip _cdnjw_extra || [ -n "$_cdnjw_node" ]; do
                    [ -n "$_cdnjw_node" ] || continue
                    [ -z "$_cdnjw_extra" ] || {
                        cleanup_discovery_note BLOCKING node-job-launched-row-malformed
                        continue
                    }
                    awk -v n="$_cdnjw_node" -v ip="$_cdnjw_ip" \
                        '$1 == n && $2 == ip { found=1 } END { exit !found }' \
                        "$_cdnjw_ready" >/dev/null 2>&1 || {
                        cleanup_discovery_note BLOCKING node-job-launched-not-ready
                        continue
                    }
                    _cdnjw_status="$_cdnjw_dir/status/node_$_cdnjw_node"
                    cleanup_discovery_node_job_result "$_cdnjw_status" || :
                done < "$_cdnjw_entry"
                ;;
            .nodes.*)
                _cdnjw_pid=${_cdnjw_name#.nodes.}
                cleanup_discovery_uint "$_cdnjw_pid" &&
                    [ "${#_cdnjw_pid}" -le 10 ] &&
                    [ "$_cdnjw_pid" -le 2147483647 ] 2>/dev/null &&
                    cleanup_discovery_node_list "$_cdnjw_entry" ||
                    cleanup_discovery_note BLOCKING node-job-input-unreadable
                ;;
            status)
                [ -d "$_cdnjw_entry" ] && [ ! -L "$_cdnjw_entry" ] || {
                    cleanup_discovery_note BLOCKING node-job-status-root-obstructed
                    continue
                }
                cleanup_discovery_node_job_recurse "$_cdnjw_entry" "$_cdnjw_depth"
                ;;
            .*) cleanup_discovery_note BLOCKING node-job-partial-publication ;;
            *)
                if [ -d "$_cdnjw_entry" ] && [ ! -L "$_cdnjw_entry" ]; then
                    case "$_cdnjw_name" in *[!A-Za-z0-9._-]*) cleanup_discovery_note BLOCKING node-job-dir-name-unknown ;; *)
                        cleanup_discovery_node_job_recurse "$_cdnjw_entry" "$_cdnjw_depth"
                        ;;
                    esac
                else
                    cleanup_discovery_note BLOCKING node-job-entry-unknown
                fi
                ;;
        esac
    done
    case "$_cdnjw_depth" in
        0) _cdnjw_count=$_cdnjw_saved_count_0 ;;
        1) _cdnjw_count=$_cdnjw_saved_count_1 ;;
        2) _cdnjw_count=$_cdnjw_saved_count_2 ;;
        3) _cdnjw_count=$_cdnjw_saved_count_3 ;;
        4) _cdnjw_count=$_cdnjw_saved_count_4 ;;
    esac
}

cleanup_discovery_node_job_recurse() {
    _cdnjrr_child=${1:-}
    _cdnjrr_parent_depth=${2:-}
    case "$_cdnjrr_parent_depth" in
        0)
            cleanup_discovery_node_job_walk "$_cdnjrr_child" 1 || :
            _cdnjw_dir=$_cdnjw_saved_dir_0
            _cdnjw_depth=0
            ;;
        1)
            cleanup_discovery_node_job_walk "$_cdnjrr_child" 2 || :
            _cdnjw_dir=$_cdnjw_saved_dir_1
            _cdnjw_depth=1
            ;;
        2)
            cleanup_discovery_node_job_walk "$_cdnjrr_child" 3 || :
            _cdnjw_dir=$_cdnjw_saved_dir_2
            _cdnjw_depth=2
            ;;
        3)
            cleanup_discovery_node_job_walk "$_cdnjrr_child" 4 || :
            _cdnjw_dir=$_cdnjw_saved_dir_3
            _cdnjw_depth=3
            ;;
        *)
            cleanup_discovery_note BLOCKING node-job-depth-limit
            ;;
    esac
}

cleanup_discovery_node_list() {
    _cdnl_file=${1:-}
    cleanup_discovery_record "$_cdnl_file" 4096 || return 1
    awk '
      function ipv4(s,a,n,i,p) {
        n=split(s,a,"."); if(n!=4)return 0
        for(i=1;i<=4;i++){p=a[i]; if(p!~/^[0-9]+$/ || length(p)>3 || (length(p)>1 && substr(p,1,1)=="0") || p+0>255)return 0}
        return 1
      }
      NF==0 {next}
      NF!=2 || $1!~/^(10|[1-9])$/ || !ipv4($2) || seen[$1]++ || seen_ip[$2]++ {bad=1}
      {count++; if(count>10)bad=1}
      END {exit bad}
    ' "$_cdnl_file" >/dev/null 2>&1
}

cleanup_discovery_node_jobs() {
    _cdnjs_root="$CLEANUP_DISCOVERY_RUNTIME_ROOT/node_jobs"
    CLEANUP_DISCOVERY_NODE_READY_COUNT=0
    CLEANUP_DISCOVERY_NODE_LAUNCHED_COUNT=0
    cleanup_discovery_path_state "$_cdnjs_root" || {
        cleanup_discovery_note BLOCKING node-job-root-unobservable
        return 1
    }
    [ "$CLEANUP_DISCOVERY_PATH_STATE" = present ] || return 0
    cleanup_discovery_node_job_walk "$_cdnjs_root" 0 || return 1
    [ "$CLEANUP_DISCOVERY_NODE_READY_COUNT" -le "$CLEANUP_DISCOVERY_NODE_LAUNCHED_COUNT" ] ||
        cleanup_discovery_note BLOCKING node-job-ready-without-terminal-launch-inventory
}

cleanup_discovery_node_run_pending() {
    _cdnrp_file=${1:-}
    _cdnrp_run=${2:-}
    _cdnrp_node=${3:-}
    cleanup_discovery_record "$_cdnrp_file" 1024 -rw------- || return 1
    _cdnrp_values=$(awk -F= -v er="$_cdnrp_run" -v en="$_cdnrp_node" '
      BEGIN { split("format_version run_id node_id state parent_pid parent_proc_start_time parent_nonce runner_pid runner_proc_start_time",k," "); for(i in k)a[k[i]]=1 }
      NF!=2 || !($1 in a) || seen[$1]++ { bad=1; next }
      { v[$1]=$2; count++ }
      END {
        if(bad || count!=9) exit 2
        for(x in a) if(seen[x]!=1) exit 2
        if(v["format_version"]!="1" || v["run_id"]!=er || v["node_id"]!=en || v["state"]!="pending") exit 2
        if(v["node_id"]!~/^(10|[1-9])$/ || v["parent_pid"]!~/^[1-9][0-9]*$/ || v["parent_proc_start_time"]!~/^[1-9][0-9]*$/ || v["parent_nonce"]!~/^[A-Za-z0-9._:-]+$/) exit 2
        if((v["runner_pid"]=="none") != (v["runner_proc_start_time"]=="none")) exit 2
        if(v["runner_pid"]!="none" && (v["runner_pid"]!~/^[1-9][0-9]*$/ || v["runner_proc_start_time"]!~/^[1-9][0-9]*$/)) exit 2
        print v["parent_pid"],v["parent_proc_start_time"],v["parent_nonce"],v["runner_pid"],v["runner_proc_start_time"]
      }
    ' "$_cdnrp_file" 2>/dev/null) || return 1
    read -r _cdnrp_parent _cdnrp_parent_start _cdnrp_parent_nonce _cdnrp_runner _cdnrp_runner_start <<EOF_DISCOVERY_NODE_RUN_PENDING
$_cdnrp_values
EOF_DISCOVERY_NODE_RUN_PENDING
    cleanup_discovery_census_relation_add \
        "relation|node_runs|node_run_${_cdnrp_run}_node_${_cdnrp_node}_pending|pending|$_cdnrp_parent|$_cdnrp_parent_start|$_cdnrp_parent_nonce|$_cdnrp_runner|$_cdnrp_runner_start" || {
        cleanup_discovery_note BLOCKING node-run-pending-provenance-unrecordable
        return 1
    }
}

cleanup_discovery_node_run_status() {
    _cdnrs_file=${1:-}
    _cdnrs_run=${2:-}
    _cdnrs_node=${3:-}
    cleanup_discovery_record "$_cdnrs_file" 2048 -rw------- || {
        cleanup_discovery_note BLOCKING node-run-status-unreadable
        return 1
    }
    _cdnrs_format=$(sed -n 's/^format_version=//p' "$_cdnrs_file" 2>/dev/null)
    case "$_cdnrs_format" in
        1)
            _cdnrs_values=$(awk -F= -v er="$_cdnrs_run" -v en="$_cdnrs_node" '
              BEGIN { split("format_version run_id node_id state pid proc_start_time started_epoch completed_epoch exit_code reason",k," "); for(i in k)a[k[i]]=1 }
              NF!=2 || !($1 in a) || seen[$1]++ { bad=1; next }
              { v[$1]=$2; count++ }
              END {
                if(bad || count!=10) exit 2
                for(x in a) if(seen[x]!=1) exit 2
                if(v["format_version"]!="1" || v["run_id"]!=er || v["node_id"]!=en || v["node_id"]!~/^(10|[1-9])$/) exit 2
                if(v["pid"]!~/^[1-9][0-9]*$/ || v["proc_start_time"]!~/^[1-9][0-9]*$/ || v["started_epoch"]!~/^[1-9][0-9]*$/ || v["completed_epoch"]!~/^(0|[1-9][0-9]*)$/) exit 2
                if(v["reason"]!~/^[A-Za-z0-9._-]+$/) exit 2
                if(v["state"]=="started") { if(v["completed_epoch"]!="0" || v["exit_code"]!="") exit 2 }
                else if(v["state"]=="complete") { if(v["exit_code"]!="0" || v["completed_epoch"]+0<v["started_epoch"]+0) exit 2 }
                else if(v["state"]=="failed") { if(v["exit_code"]!~/^[1-9][0-9]*$/ || v["completed_epoch"]+0<v["started_epoch"]+0) exit 2 }
                else exit 2
                print v["state"],v["pid"],v["proc_start_time"],"none","none","none","none"
              }
            ' "$_cdnrs_file" 2>/dev/null) || {
                cleanup_discovery_note BLOCKING node-run-status-malformed
                return 1
            }
            ;;
        2)
            _cdnrs_values=$(awk -F= -v er="$_cdnrs_run" -v en="$_cdnrs_node" '
              BEGIN { split("format_version run_id node_id state pid proc_start_time parent_pid parent_proc_start_time manager_pid manager_proc_start_time started_epoch completed_epoch exit_code reason",k," "); for(i in k)a[k[i]]=1 }
              NF!=2 || !($1 in a) || seen[$1]++ { bad=1; next }
              {
                v[$1]=$2; count++
                if (($1=="pid" || $1=="proc_start_time" || $1=="parent_pid" || $1=="parent_proc_start_time" || $1=="started_epoch") && $2!="none" && ($2!~/^[1-9][0-9]*$/ || length($2)>10 || $2+0>2147483647)) bad=1
                if (($1=="manager_pid" || $1=="manager_proc_start_time") && $2!="none" && ($2!~/^[1-9][0-9]*$/ || length($2)>10 || $2+0>2147483647)) bad=1
                if ($1=="completed_epoch" && ($2!~/^(0|[1-9][0-9]*)$/ || length($2)>10 || $2+0>2147483647)) bad=1
                if ($1=="exit_code" && $2!="" && ($2!~/^(0|[1-9][0-9]*)$/ || length($2)>3 || $2+0>255)) bad=1
                if ($1=="reason" && $2!~/^[A-Za-z0-9._-]+$/) bad=1
              }
              END {
                if(bad || count!=14) exit 2
                for(x in a) if(seen[x]!=1) exit 2
                if(v["format_version"]!="2" || v["run_id"]!=er || v["node_id"]!=en || v["node_id"]!~/^(10|[1-9])$/ || length(v["reason"])>160) exit 2
                if(v["parent_pid"]!~/^[1-9][0-9]*$/ || v["parent_proc_start_time"]!~/^[1-9][0-9]*$/) exit 2
                if((v["manager_pid"]=="none") != (v["manager_proc_start_time"]=="none")) exit 2
                if(v["state"]=="pending") {
                  if(v["pid"]!="none" || v["proc_start_time"]!="none" || v["manager_pid"]!="none" || v["started_epoch"]!="0" || v["completed_epoch"]!="0" || v["exit_code"]!="" || v["reason"]!="pending") exit 2
                } else if(v["state"]=="started") {
                  if(v["pid"]!~/^[1-9][0-9]*$/ || v["proc_start_time"]!~/^[1-9][0-9]*$/ || v["started_epoch"]!~/^[1-9][0-9]*$/ || v["completed_epoch"]!="0" || v["exit_code"]!="") exit 2
                } else if(v["state"]=="complete") {
                  if(v["pid"]!~/^[1-9][0-9]*$/ || v["proc_start_time"]!~/^[1-9][0-9]*$/ || v["started_epoch"]!~/^[1-9][0-9]*$/ || v["exit_code"]!="0" || v["completed_epoch"]+0<v["started_epoch"]+0) exit 2
                } else if(v["state"]=="failed") {
                  if(v["pid"]!~/^[1-9][0-9]*$/ || v["proc_start_time"]!~/^[1-9][0-9]*$/ || v["started_epoch"]!~/^[1-9][0-9]*$/ || v["exit_code"]=="" || v["exit_code"]=="0" || v["completed_epoch"]+0<v["started_epoch"]+0) exit 2
                } else exit 2
                print v["state"],v["pid"],v["proc_start_time"],v["parent_pid"],v["parent_proc_start_time"],v["manager_pid"],v["manager_proc_start_time"]
              }
            ' "$_cdnrs_file" 2>/dev/null) || {
                cleanup_discovery_note BLOCKING node-run-status-malformed
                return 1
            }
            ;;
        *) cleanup_discovery_note BLOCKING node-run-format-unknown; return 1 ;;
    esac
    read -r _cdnrs_state _cdnrs_pid _cdnrs_start _cdnrs_parent _cdnrs_parent_start _cdnrs_manager _cdnrs_manager_start <<EOF_DISCOVERY_NODE_RUN
$_cdnrs_values
EOF_DISCOVERY_NODE_RUN
    case "$_cdnrs_state" in
        pending) cleanup_discovery_note BUSY node-run-pending ;;
        started)
            cleanup_discovery_process_state "$_cdnrs_pid" "$_cdnrs_start" "$CLEANUP_DISCOVERY_PROC_ROOT" node_run_worker "node_run_${_cdnrs_run}_node_${_cdnrs_node}" none || {
                cleanup_discovery_note BLOCKING node-run-child-unobservable
                return 1
            }
            case "$CLEANUP_DISCOVERY_PROCESS_STATE" in
                live) cleanup_discovery_note BUSY node-run-active ;;
                dead|reused)
                    if [ "$_cdnrs_manager" != none ]; then
                        cleanup_discovery_process_state "$_cdnrs_manager" "$_cdnrs_manager_start" "$CLEANUP_DISCOVERY_PROC_ROOT" node_run_manager "node_run_${_cdnrs_run}_node_${_cdnrs_node}" none || {
                            cleanup_discovery_note BLOCKING node-run-manager-unobservable
                            return 1
                        }
                        case "$CLEANUP_DISCOVERY_PROCESS_STATE" in
                            live) cleanup_discovery_note BUSY node-run-manager-active ;;
                            *) cleanup_discovery_note BLOCKING node-run-nonterminal-runner-dead ;;
                        esac
                    else
                        cleanup_discovery_note BLOCKING node-run-nonterminal-runner-dead
                    fi
                    ;;
                *) cleanup_discovery_note BLOCKING node-run-child-unobservable ;;
            esac
            ;;
        complete|failed)
            for _cdnrs_pair in "$_cdnrs_pid:$_cdnrs_start" "$_cdnrs_manager:$_cdnrs_manager_start"; do
                _cdnrs_check_pid=${_cdnrs_pair%%:*}
                _cdnrs_check_start=${_cdnrs_pair#*:}
                [ "$_cdnrs_check_pid:$_cdnrs_check_start" = none:none ] && continue
                _cdnrs_role=node_run_worker
                [ "$_cdnrs_check_pid" != "$_cdnrs_manager" ] || _cdnrs_role=node_run_manager
                cleanup_discovery_process_state "$_cdnrs_check_pid" "$_cdnrs_check_start" "$CLEANUP_DISCOVERY_PROC_ROOT" "$_cdnrs_role" "node_run_${_cdnrs_run}_node_${_cdnrs_node}" none || {
                    cleanup_discovery_note BLOCKING node-run-terminal-identity-unobservable
                    continue
                }
                case "$CLEANUP_DISCOVERY_PROCESS_STATE" in
                    dead|reused) ;;
                    live) cleanup_discovery_note BUSY node-run-terminal-process-live ;;
                    *) cleanup_discovery_note BLOCKING node-run-terminal-identity-unobservable ;;
                esac
            done
            ;;
        *) cleanup_discovery_note BLOCKING node-run-state-unknown ;;
    esac
    cleanup_discovery_census_relation_add \
        "relation|node_runs|node_run_${_cdnrs_run}_node_${_cdnrs_node}_status|$_cdnrs_state|$_cdnrs_parent|$_cdnrs_parent_start|$_cdnrs_pid|$_cdnrs_start|$_cdnrs_manager|$_cdnrs_manager_start" || {
        cleanup_discovery_note BLOCKING node-run-status-provenance-unrecordable
        return 1
    }
}

cleanup_discovery_node_runs() {
    _cdnrr_root="$CLEANUP_DISCOVERY_RUNTIME_ROOT/results/node_runs"
    cleanup_discovery_path_state "$_cdnrr_root" || {
        cleanup_discovery_note BLOCKING node-run-root-unobservable
        return 1
    }
    [ "$CLEANUP_DISCOVERY_PATH_STATE" = present ] || return 0
    _cdnrr_count=0
    for _cdnrr_run in "$_cdnrr_root"/*; do
        [ -e "$_cdnrr_run" ] || [ -L "$_cdnrr_run" ] || continue
        _cdnrr_count=$((_cdnrr_count + 1))
        [ "$_cdnrr_count" -le 256 ] || {
            cleanup_discovery_note BLOCKING node-run-entry-limit
            return 1
        }
        [ -d "$_cdnrr_run" ] && [ ! -L "$_cdnrr_run" ] || {
            cleanup_discovery_note BLOCKING node-run-dir-obstructed
            continue
        }
        _cdnrr_run_id=${_cdnrr_run##*/}
        case "$_cdnrr_run_id" in *-*) ;;
            *) cleanup_discovery_note BLOCKING node-run-id-malformed; continue ;;
        esac
        _cdnrr_left=${_cdnrr_run_id%%-*}
        _cdnrr_right=${_cdnrr_run_id#*-}
        case "$_cdnrr_left:$_cdnrr_right" in ''|*[!0-9:]*|:*|*::|*:|*:) cleanup_discovery_note BLOCKING node-run-id-malformed; continue ;; esac
        _cdnrr_entries=0
        for _cdnrr_entry in "$_cdnrr_run"/* "$_cdnrr_run"/.[!.]* "$_cdnrr_run"/..?*; do
            [ -e "$_cdnrr_entry" ] || [ -L "$_cdnrr_entry" ] || continue
            _cdnrr_entries=$((_cdnrr_entries + 1))
            _cdnrr_name=${_cdnrr_entry##*/}
            case "$_cdnrr_name" in
                node_[1-9].pending|node_10.pending|node_[1-9][0-9].pending)
                    _cdnrr_node=${_cdnrr_name#node_}; _cdnrr_node=${_cdnrr_node%.pending}
                    cleanup_discovery_node_run_pending "$_cdnrr_entry" "$_cdnrr_run_id" "$_cdnrr_node" &&
                        cleanup_discovery_note BUSY node-run-pending ||
                        cleanup_discovery_note BLOCKING node-run-pending-malformed
                    ;;
                node_[1-9].status|node_10.status|node_[1-9][0-9].status)
                    _cdnrr_node=${_cdnrr_name#node_}; _cdnrr_node=${_cdnrr_node%.status}
                    cleanup_discovery_node_run_status "$_cdnrr_entry" "$_cdnrr_run_id" "$_cdnrr_node" || :
                    ;;
                *.log)
                    [ ! -L "$_cdnrr_entry" ] && [ -f "$_cdnrr_entry" ] ||
                        cleanup_discovery_note BLOCKING node-run-log-obstructed
                    ;;
                .*) cleanup_discovery_note BLOCKING node-run-partial-publication ;;
                *) cleanup_discovery_note BLOCKING node-run-entry-unknown ;;
            esac
        done
        [ "$_cdnrr_entries" -le 512 ] || cleanup_discovery_note BLOCKING node-run-entry-limit
    done
}

cleanup_discovery_update_quiesce() {
    _cduq_file=${1:-}
    cleanup_discovery_record "$_cduq_file" 512 -rw------- || return 1
    awk -F= '
      BEGIN { split("format run_id created_epoch",k," "); for(i in k)a[k[i]]=1 }
      NF!=2 || !($1 in a) || seen[$1]++ { bad=1; next }
      { v[$1]=$2; count++ }
      END {
        if(bad || count!=3 || NR!=3) exit 2
        for(x in a) if(seen[x]!=1) exit 2
        if(v["format"]!="1" || v["run_id"]!~/^[A-Za-z0-9._:-]+$/ || length(v["run_id"])>160) exit 2
        if(v["created_epoch"]!~/^(0|[1-9][0-9]*)$/ || length(v["created_epoch"])>20) exit 2
      }
    ' "$_cduq_file" >/dev/null 2>&1
}

cleanup_discovery_update_journal() {
    _cduj_file=${1:-}
    cleanup_discovery_record "$_cduj_file" 4096 -rw------- || return 1
    CLEANUP_DISCOVERY_UPDATE_VALUES=$(awk -F= '
      function valid_value(s, i, c) {
        if (s=="") return 0
        for(i=1;i<=length(s);i++) {
          c=substr(s,i,1)
          if(index("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._:/-",c)==0) return 0
        }
        return 1
      }
      BEGIN {
        split("format run_id phase ref boot_enabled backup_ready quiesced activation_started nodes_touched detail tmp_base archive_path stage_path original_path jffs_stage_path jffs_old_path old_version new_version updated_epoch",k," ")
        for(i in k)a[k[i]]=1
      }
      NF!=2 || !($1 in a) || seen[$1]++ { bad=1; next }
      {
        if(!valid_value($2)) bad=1
        v[$1]=$2; count++
      }
      END {
        if(bad || count!=19 || NR!=19) exit 2
        for(x in a) if(seen[x]!=1) exit 2
        if(v["format"]!="1") exit 2
        if(v["phase"]!~/^(completed|workspace|quiescing|quiesced|preflight|downloading|extracting|staged|durable-backup|backup|quiesced-guards-released|activation-started|activated|public-refresh|main-verified|node-sync|finalization-failed|failed-.*)$/) exit 2
        if(v["quiesced"]!~/^(0|1)$/ || v["activation_started"]!~/^(0|1)$/) exit 2
        if(v["run_id"]!~/^update-(0|[1-9][0-9]*)-[1-9][0-9]*$/ || length(v["run_id"])>160) exit 2
        print v["phase"],v["run_id"],v["tmp_base"],v["archive_path"],v["stage_path"],v["original_path"],v["jffs_stage_path"],v["jffs_old_path"]
      }
    ' "$_cduj_file" 2>/dev/null) || return 1
    return 0
}

cleanup_discovery_update_path_absent() {
    _cdupa_path=${1:-}
    case "$_cdupa_path" in
        none|'') return 0 ;;
        /*) ;;
        *) return 1 ;;
    esac
    case "$_cdupa_path" in *..*|*//*|*[!A-Za-z0-9_./-]*) return 1 ;; esac
    cleanup_discovery_path_state "$_cdupa_path" || return 1
    [ "$CLEANUP_DISCOVERY_PATH_STATE" = absent ]
}

cleanup_discovery_update() {
    _cdu_state=${1:-$CLEANUP_DISCOVERY_STATE_ROOT}
    _cdu_runtime=${2:-$CLEANUP_DISCOVERY_RUNTIME_ROOT}
    _cdu_backup=${3:-/jffs/addons/mervlan_backups}
    _cdu_quiesce="$_cdu_state/update.quiesce"
    _cdu_journal="$_cdu_state/update.journal"
    _cdu_quiesce_state=absent
    _cdu_journal_state=absent

    cleanup_discovery_path_state "$_cdu_quiesce" || {
        cleanup_discovery_note BLOCKING update-quiesce-unobservable
        _cdu_quiesce_state=unknown
    }
    if [ "$CLEANUP_DISCOVERY_PATH_STATE" = present ]; then
        if cleanup_discovery_update_quiesce "$_cdu_quiesce"; then
            _cdu_quiesce_state=active
        else
            cleanup_discovery_note BLOCKING update-quiesce-malformed
            _cdu_quiesce_state=unknown
        fi
    elif [ "$CLEANUP_DISCOVERY_PATH_STATE" != absent ]; then
        _cdu_quiesce_state=unknown
    fi

    cleanup_discovery_path_state "$_cdu_journal" || {
        cleanup_discovery_note BLOCKING update-journal-unobservable
        _cdu_journal_state=unknown
    }
    if [ "$CLEANUP_DISCOVERY_PATH_STATE" = present ]; then
        if cleanup_discovery_update_journal "$_cdu_journal"; then
            set -- $CLEANUP_DISCOVERY_UPDATE_VALUES
            _cdu_phase=${1:-}
            _cdu_run=${2:-}
            _cdu_tmp=${3:-}
            _cdu_archive=${4:-}
            _cdu_stage=${5:-}
            _cdu_original=${6:-}
            _cdu_jffs_stage=${7:-}
            _cdu_jffs_old=${8:-}
            _cdu_pid=${_cdu_run##*-}
            case "$_cdu_run" in "update-"*"-$_cdu_pid") ;; *) _cdu_pid= ;; esac
            if ! cleanup_discovery_uint "$_cdu_pid" ||
               [ "$_cdu_tmp" != "$_cdu_runtime/updates.$_cdu_pid" ] ||
               [ "$_cdu_archive" != "$_cdu_tmp/mervlan.tar.gz" ] ||
               [ "$_cdu_stage" != "$_cdu_tmp/stage" ] ||
               [ "$_cdu_original" != "$_cdu_tmp/original" ] ||
               { [ "$_cdu_jffs_stage" != none ] && [ "$_cdu_jffs_stage" != "$_cdu_backup/.mervlan.new.$_cdu_pid" ]; } ||
               { [ "$_cdu_jffs_old" != none ] && [ "$_cdu_jffs_old" != "$_cdu_backup/.mervlan.old.$_cdu_pid" ]; }; then
                cleanup_discovery_note BLOCKING update-journal-identity-invalid
                _cdu_journal_state=unknown
            elif [ "$_cdu_phase" = completed ]; then
                _cdu_journal_state=completed
                if [ "$_cdu_quiesce_state" != absent ]; then
                    cleanup_discovery_note BLOCKING update-terminal-proof-conflicts-with-quiesce
                fi
                for _cdu_path in "$_cdu_stage" "$_cdu_original" "$_cdu_jffs_stage" "$_cdu_jffs_old"; do
                    cleanup_discovery_update_path_absent "$_cdu_path" || {
                        cleanup_discovery_note BLOCKING update-terminal-path-not-proven-absent
                    }
                done
            else
                _cdu_journal_state=active
            fi
        else
            cleanup_discovery_note BLOCKING update-journal-malformed
            _cdu_journal_state=unknown
        fi
    elif [ "$CLEANUP_DISCOVERY_PATH_STATE" != absent ]; then
        _cdu_journal_state=unknown
    fi

    for _cdu_tmp_record in "$_cdu_state"/update.journal.tmp.* "$_cdu_state"/update.quiesce.tmp.*; do
        [ -e "$_cdu_tmp_record" ] || [ -L "$_cdu_tmp_record" ] || continue
        cleanup_discovery_note BLOCKING update-partial-publication
    done

    case "$_cdu_quiesce_state:$_cdu_journal_state" in
        active:completed)
            cleanup_discovery_note BLOCKING update-state-conflict
            ;;
        active:*) cleanup_discovery_note BUSY update-quiesce-active ;;
        *:active) cleanup_discovery_note BUSY update-journal-active ;;
        *:unknown) : ;;
        unknown:*) : ;;
        *) : ;;
    esac
}

cleanup_discovery_workspaces() {
    _cdw_runtime=${1:-$CLEANUP_DISCOVERY_RUNTIME_ROOT}
    _cdw_count=0
    for _cdw_path in "$_cdw_runtime"/updates.* "$_cdw_runtime"/backup_manager.*; do
        [ -e "$_cdw_path" ] || [ -L "$_cdw_path" ] || continue
        _cdw_count=$((_cdw_count + 1))
        [ "$_cdw_count" -le 128 ] || {
            cleanup_discovery_note BLOCKING maintenance-workspace-entry-limit
            return 1
        }
        case "${_cdw_path##*/}" in
            updates.*) cleanup_discovery_note BLOCKING update-workspace-retained ;;
            backup_manager.*) cleanup_discovery_note BLOCKING backup-workspace-retained ;;
        esac
    done
}

cleanup_backup_reportable_path() {
    case "$1" in
        *'
'*|*'|'*) return 1 ;;
        *) return 0 ;;
    esac
}

cleanup_backup_retain() {
    _cbr_path=$1 _cbr_kind=$2
    cleanup_backup_reportable_path "$_cbr_path" || {
        cleanup_discovery_note BLOCKING backup-inventory-path-unrepresentable
        return 1
    }
    _cbr_record="$_cbr_path|$_cbr_kind"
    printf '%s\n' "$BACKUP_RETAINED_REPORT" | grep -Fqx "$_cbr_record" && return 0
    BACKUP_RETAINED_REPORT="${BACKUP_RETAINED_REPORT}${_cbr_record}
"
    BACKUP_ROOT_RETAINED_BY_POLICY=1
    if [ "${BACKUP_REPORT_EMITTED:-0}" = 1 ]; then
        log "[cleanup] Retained $_cbr_kind: $_cbr_path"
    fi
}

cleanup_backup_unclassified() {
    _cbu_path=$1
    BACKUP_UNCLASSIFIED_COUNT=$((BACKUP_UNCLASSIFIED_COUNT + 1))
    cleanup_backup_retain "$_cbu_path" unclassified || :
    if [ "$KEEP_BACKUPS" = "0" ]; then
        cleanup_discovery_note BLOCKING backup-delete-inventory-unclassified
    fi
}

cleanup_backup_id_valid() {
    case "$1" in
        mervlan.backup.*.tar.gz)
            printf '%s\n' "$1" | LC_ALL=C grep -Eq '^mervlan\.backup\.[A-Za-z0-9_-]+\.tar\.gz$'
            ;;
        mervlan.manual.backup.*.tar.gz)
            printf '%s\n' "$1" | LC_ALL=C grep -Eq '^mervlan\.manual\.backup\.[0-9]{8}-[0-9]{6}\.[A-Za-z0-9][A-Za-z0-9_-]{0,23}\.tar\.gz$'
            ;;
        *) return 1 ;;
    esac
}

cleanup_backup_info() {
    [ ! -L "$1" ] || return 1
    _cbi_line=$(LC_ALL=C ls -ldn "$1" 2>/dev/null) || return 1
    printf '%s\n' "$_cbi_line" | awk 'NR == 1 && NF >= 4 { print $1 "|" $2 "|" $3 "|" $4; ok=1 } END { if (!ok) exit 1 }'
}

cleanup_backup_identity() {
    CLEANUP_BACKUP_UID=$(cleanup_current_uid) || return 1
    CLEANUP_BACKUP_GID=$(cleanup_current_gid) || return 1
    case "$CLEANUP_BACKUP_UID:$CLEANUP_BACKUP_GID" in ''|*[!0-9:]*) return 1 ;; esac
}

cleanup_backup_root_delete_safe() {
    _cbrds_root=${1:-$BACKUP_ROOT}
    cleanup_backup_identity || return 1
    _cbrds_info=$(cleanup_backup_info "$_cbrds_root") || return 1
    IFS='|' read -r _cbrds_mode _cbrds_links _cbrds_uid _cbrds_gid <<EOF_BACKUP_ROOT_ID
$_cbrds_info
EOF_BACKUP_ROOT_ID
    [ "$_cbrds_uid" = "$CLEANUP_BACKUP_UID" ] &&
        [ "$_cbrds_gid" = "$CLEANUP_BACKUP_GID" ] || return 1
    printf '%s\n' "$_cbrds_mode" | LC_ALL=C grep -Eq '^drwx[r-]-[x-][r-]-[x-]$'
}

cleanup_backup_sha256() {
    [ ! -L "$1" ] && [ -f "$1" ] || return 1
    _cbs_line=$(openssl dgst -sha256 "$1" 2>/dev/null) || return 1
    _cbs_hash=${_cbs_line##* }
    case "$_cbs_hash" in *[!0-9a-f]*) return 1 ;; esac
    [ "${#_cbs_hash}" -eq 64 ] || return 1
    printf '%s\n' "$_cbs_hash"
}

cleanup_backup_legacy_integrity() {
    _cbli_root=$1
    _cbli_file="$_cbli_root/recover.legacy.sh"
    _cbli_sum="$_cbli_root/recover.legacy.sha256"
    _cbli_file_info=$(cleanup_backup_info "$_cbli_file") || return 1
    _cbli_sum_info=$(cleanup_backup_info "$_cbli_sum") || return 1
    [ "$_cbli_file_info" = "-rwx------|1|$CLEANUP_BACKUP_UID|$CLEANUP_BACKUP_GID" ] || return 1
    [ "$_cbli_sum_info" = "-r--------|1|$CLEANUP_BACKUP_UID|$CLEANUP_BACKUP_GID" ] || return 1
    [ "$(wc -c < "$_cbli_sum" 2>/dev/null | awk '{print $1}')" = 65 ] || return 1
    [ "$(wc -l < "$_cbli_sum" 2>/dev/null | awk '{print $1}')" = 1 ] || return 1
    IFS= read -r _cbli_expected < "$_cbli_sum" || return 1
    case "$_cbli_expected" in *[!0-9a-f]*) return 1 ;; esac
    [ "${#_cbli_expected}" -eq 64 ] || return 1
    [ "$(cleanup_backup_sha256 "$_cbli_file")" = "$_cbli_expected" ]
}

cleanup_backup_generation_verify() {
    _cbgv_root=$1 _cbgv_generation=$2 _cbgv_id=$3
    case "$_cbgv_id" in ''|*[!0-9a-f]*) return 1 ;; esac
    [ "${#_cbgv_id}" -eq 64 ] || return 1
    _cbgv_dir="$_cbgv_generation/$_cbgv_id"
    [ ! -L "$_cbgv_dir" ] && [ -d "$_cbgv_dir" ] || return 1
    _cbgv_dir_info=$(cleanup_backup_info "$_cbgv_dir") || return 1
    case "$_cbgv_dir_info" in "drwx------|"*"|$CLEANUP_BACKUP_UID|$CLEANUP_BACKUP_GID") : ;; *) return 1 ;; esac
    _cbgv_manifest="$_cbgv_dir/manifest.v1"
    [ ! -L "$_cbgv_manifest" ] && [ -f "$_cbgv_manifest" ] || return 1
    [ "$(cleanup_backup_info "$_cbgv_manifest")" = "-r--------|1|$CLEANUP_BACKUP_UID|$CLEANUP_BACKUP_GID" ] || return 1
    _cbgv_size=$(wc -c < "$_cbgv_manifest" 2>/dev/null | awk '{print $1}') || return 1
    _cbgv_lines=$(wc -l < "$_cbgv_manifest" 2>/dev/null | awk '{print $1}') || return 1
    case "$_cbgv_size:$_cbgv_lines" in *[!0-9:]*) return 1 ;; esac
    [ "$_cbgv_size" -le 4096 ] 2>/dev/null && [ "$_cbgv_lines" -eq 10 ] 2>/dev/null || return 1
    [ "$(sed -n '1p' "$_cbgv_manifest" 2>/dev/null)" = MERV_RECOVERY_GENERATION_V1 ] || return 1
    [ "$(sed -n '2p' "$_cbgv_manifest" 2>/dev/null)" = "generation_id=$_cbgv_id" ] || return 1

    _cbgv_row=0
    _cbgv_tab=$(printf '\t')
    exec 3< "$_cbgv_manifest" || return 1
    IFS= read -r _cbgv_discard <&3 || { exec 3<&-; return 1; }
    IFS= read -r _cbgv_discard <&3 || { exec 3<&-; return 1; }
    while IFS= read -r _cbgv_line <&3; do
        _cbgv_row=$((_cbgv_row + 1))
        [ "$_cbgv_row" -le 8 ] || { exec 3<&-; return 1; }
        printf '%s\n' "$_cbgv_line" | awk -F '\t' 'NF == 5 && $1 != "" && $2 != "" && $3 != "" && $4 != "" && $5 != "" && $0 !~ /\r/ { ok=1 } END { if (!ok) exit 1 }' || { exec 3<&-; return 1; }
        _cbgv_oldifs=$IFS
        IFS="$_cbgv_tab"
        read -r _cbgv_name _cbgv_uid _cbgv_gid _cbgv_mode _cbgv_digest _cbgv_extra <<EOF_BACKUP_GEN_ROW
$_cbgv_line
EOF_BACKUP_GEN_ROW
        IFS=$_cbgv_oldifs
        [ -z "$_cbgv_extra" ] && [ "$_cbgv_uid" = "$CLEANUP_BACKUP_UID" ] &&
            [ "$_cbgv_gid" = "$CLEANUP_BACKUP_GID" ] && [ "$_cbgv_mode" = 0400 ] || { exec 3<&-; return 1; }
        case "$_cbgv_row" in
            1) _cbgv_expected=dispatch.sh ;;
            2) _cbgv_expected=lib_backup_state.sh ;;
            3) _cbgv_expected=lib_boot_integrity.sh ;;
            4) _cbgv_expected=lib_json.sh ;;
            5) _cbgv_expected=lib_ssh_trust.sh ;;
            6) _cbgv_expected=recovery.engine.sh ;;
            7) _cbgv_expected=recovery_state.sh ;;
            8) _cbgv_expected=update_state.sh ;;
        esac
        [ "$_cbgv_name" = "$_cbgv_expected" ] || { exec 3<&-; return 1; }
        case "$_cbgv_digest" in *[!0-9a-f]*) exec 3<&-; return 1 ;; esac
        [ "${#_cbgv_digest}" -eq 64 ] || { exec 3<&-; return 1; }
        _cbgv_member="$_cbgv_dir/$_cbgv_name"
        [ ! -L "$_cbgv_member" ] && [ -f "$_cbgv_member" ] || { exec 3<&-; return 1; }
        [ "$(cleanup_backup_info "$_cbgv_member")" = "-r--------|1|$CLEANUP_BACKUP_UID|$CLEANUP_BACKUP_GID" ] || { exec 3<&-; return 1; }
        [ "$(cleanup_backup_sha256 "$_cbgv_member")" = "$_cbgv_digest" ] || { exec 3<&-; return 1; }
    done
    exec 3<&-
    [ "$_cbgv_row" -eq 8 ] || return 1

    _cbgv_seen=0
    for _cbgv_entry in "$_cbgv_dir"/* "$_cbgv_dir"/.[!.]* "$_cbgv_dir"/..?*; do
        [ -e "$_cbgv_entry" ] || [ -L "$_cbgv_entry" ] || continue
        _cbgv_seen=$((_cbgv_seen + 1))
        case "${_cbgv_entry##*/}" in
            dispatch.sh|lib_backup_state.sh|lib_boot_integrity.sh|lib_json.sh|lib_ssh_trust.sh|recovery.engine.sh|recovery_state.sh|update_state.sh|manifest.v1) : ;;
            *) return 1 ;;
        esac
    done
    [ "$_cbgv_seen" -eq 9 ] || return 1
    _cbgv_id_line=$({ printf 'MERV_RECOVERY_GENERATION_ID_V1\n'; sed -n '3,10p' "$_cbgv_manifest"; } | openssl dgst -sha256 2>/dev/null) || return 1
    [ "${_cbgv_id_line##* }" = "$_cbgv_id" ]
}

cleanup_backup_recovery_audit() {
    _cbra_root=$1
    CLEANUP_BACKUP_RECOVERY_STATE=none
    cleanup_backup_identity || return 1
    _cbra_current="$_cbra_root/recovery.current"
    _cbra_generations="$_cbra_root/recovery.generations"
    _cbra_bootstrap="$_cbra_root/recover.sh"
    _cbra_legacy="$_cbra_root/recover.legacy.sh"
    _cbra_legacy_sum="$_cbra_root/recover.legacy.sha256"
    _cbra_modern=0

    if [ -e "$_cbra_current" ] || [ -L "$_cbra_current" ] ||
       [ -e "$_cbra_generations" ] || [ -L "$_cbra_generations" ] ||
       [ -e "$_cbra_legacy" ] || [ -L "$_cbra_legacy" ] ||
       [ -e "$_cbra_legacy_sum" ] || [ -L "$_cbra_legacy_sum" ]; then
        _cbra_modern=1
    fi
    if [ -e "$_cbra_bootstrap" ] || [ -L "$_cbra_bootstrap" ]; then
        if [ ! -L "$_cbra_bootstrap" ] && [ -f "$_cbra_bootstrap" ] &&
           grep -Fqx 'RB_BOOTSTRAP_ABI=2' "$_cbra_bootstrap" 2>/dev/null; then
            _cbra_modern=1
        fi
    fi

    if [ "$_cbra_modern" = 0 ]; then
        if [ -e "$_cbra_bootstrap" ] || [ -L "$_cbra_bootstrap" ]; then
            _cbra_bootstrap_info=$(cleanup_backup_info "$_cbra_bootstrap") || return 1
            [ "$_cbra_bootstrap_info" = "-rwx------|1|$CLEANUP_BACKUP_UID|$CLEANUP_BACKUP_GID" ] || return 1
        fi
        CLEANUP_BACKUP_RECOVERY_STATE=legacy
        return 0
    fi

    CLEANUP_BACKUP_RECOVERY_STATE=modern
    _cbra_root_info=$(cleanup_backup_info "$_cbra_root") || return 1
    case "$_cbra_root_info" in "drwx------|"*"|$CLEANUP_BACKUP_UID|$CLEANUP_BACKUP_GID") : ;; *) return 1 ;; esac
    _cbra_gen_info=$(cleanup_backup_info "$_cbra_generations") || return 1
    case "$_cbra_gen_info" in "drwx------|"*"|$CLEANUP_BACKUP_UID|$CLEANUP_BACKUP_GID") : ;; *) return 1 ;; esac
    _cbra_boot_info=$(cleanup_backup_info "$_cbra_bootstrap") || return 1
    [ "$_cbra_boot_info" = "-rwx------|1|$CLEANUP_BACKUP_UID|$CLEANUP_BACKUP_GID" ] || return 1
    grep -Fqx 'RB_BOOTSTRAP_ABI=2' "$_cbra_bootstrap" 2>/dev/null || return 1
    grep -Fqx "RB_ROOT='$_cbra_root'" "$_cbra_bootstrap" 2>/dev/null || return 1
    _cbra_current_info=$(cleanup_backup_info "$_cbra_current") || return 1
    [ "$_cbra_current_info" = "-rw-------|1|$CLEANUP_BACKUP_UID|$CLEANUP_BACKUP_GID" ] || return 1
    [ "$(wc -c < "$_cbra_current" 2>/dev/null | awk '{print $1}')" = 65 ] || return 1
    [ "$(wc -l < "$_cbra_current" 2>/dev/null | awk '{print $1}')" = 1 ] || return 1
    IFS= read -r _cbra_selected < "$_cbra_current" || return 1
    case "$_cbra_selected" in ''|*[!0-9a-f]*) return 1 ;; esac
    [ "${#_cbra_selected}" -eq 64 ] || return 1

    _cbra_seen=0 _cbra_selected_seen=0
    for _cbra_entry in "$_cbra_generations"/* "$_cbra_generations"/.[!.]* "$_cbra_generations"/..?*; do
        [ -e "$_cbra_entry" ] || [ -L "$_cbra_entry" ] || continue
        _cbra_seen=$((_cbra_seen + 1))
        [ "$_cbra_seen" -le 256 ] || return 1
        _cbra_id=${_cbra_entry##*/}
        case "$_cbra_id" in ''|*[!0-9a-f]*) return 1 ;; esac
        [ "${#_cbra_id}" -eq 64 ] || return 1
        cleanup_backup_generation_verify "$_cbra_root" "$_cbra_generations" "$_cbra_id" || return 1
        [ "$_cbra_id" != "$_cbra_selected" ] || _cbra_selected_seen=1
    done
    [ "$_cbra_seen" -gt 0 ] && [ "$_cbra_selected_seen" = 1 ] || return 1

    if [ -e "$_cbra_legacy" ] || [ -L "$_cbra_legacy" ] ||
       [ -e "$_cbra_legacy_sum" ] || [ -L "$_cbra_legacy_sum" ]; then
        cleanup_backup_legacy_integrity "$_cbra_root" || return 1
    fi
    return 0
}

cleanup_backup_recovery_transactions() {
    _cbrt_root=$1
    _cbrt_found=0
    for _cbrt_path in \
        "$_cbrt_root/.mervlan.recovery" \
        "$_cbrt_root"/.mervlan.recovery.tmp.* \
        "$_cbrt_root"/.mervlan.old.* \
        "$_cbrt_root"/.mervlan.new.* \
        "$_cbrt_root"/.recovery.current.tmp.* \
        "$_cbrt_root"/.recover.bootstrap.tmp.* \
        "$_cbrt_root"/.recover.legacy.tmp.* \
        "$_cbrt_root"/.recover.legacy.sha256.tmp.* \
        "$_cbrt_root"/.recover.sh.partial.* \
        "$_cbrt_root"/.recovery_state.sh.partial.* \
        "$_cbrt_root"/.update_state.sh.partial.*; do
        [ -e "$_cbrt_path" ] || [ -L "$_cbrt_path" ] || continue
        _cbrt_found=1
        cleanup_backup_retain "$_cbrt_path" unresolved-recovery-evidence || :
    done
    _cbrt_generations="$_cbrt_root/recovery.generations"
    if [ -d "$_cbrt_generations" ] && [ ! -L "$_cbrt_generations" ]; then
        for _cbrt_path in "$_cbrt_generations"/.staging.*; do
            [ -e "$_cbrt_path" ] || [ -L "$_cbrt_path" ] || continue
            _cbrt_found=1
            cleanup_backup_retain "$_cbrt_path" unresolved-recovery-evidence || :
        done
    fi
    if [ "$_cbrt_found" = 1 ]; then
        cleanup_discovery_note BLOCKING recovery-transaction-or-partial-present
    fi
    return 0
}

cleanup_backup_metadata_valid() {
    _cbmv_meta=$1 _cbmv_id=$2
    [ ! -L "$_cbmv_meta" ] && [ -f "$_cbmv_meta" ] || return 1
    [ "$(cleanup_backup_info "$_cbmv_meta")" = "-rw-------|1|$CLEANUP_BACKUP_UID|$CLEANUP_BACKUP_GID" ] || return 1
    awk -F= -v expected_archive="$_cbmv_id" '
      NF != 2 || seen[$1]++ { bad=1; next }
      $1 == "format" { format=$2; count++; next }
      $1 == "archive" { archive=$2; count++; next }
      $1 == "algorithm" { algorithm=$2; count++; next }
      $1 == "checksum" { checksum=$2; count++; next }
      $1 == "created" { created=$2; count++; next }
      { bad=1 }
      END {
        if (bad || NR != 5 || count != 5 || format != "1" ||
            archive != expected_archive || algorithm != "md5" ||
            length(checksum) != 32 || checksum !~ /^[0123456789abcdefABCDEF]+$/ ||
            !(created == "unknown" || created ~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9] [0-9][0-9]:[0-9][0-9]:[0-9][0-9]$/)) exit 1
      }
    ' "$_cbmv_meta" 2>/dev/null
}

cleanup_backup_tar_valid() {
    _cbtv_archive=$1
    [ -n "${WORK_DIR:-}" ] && [ -d "$WORK_DIR" ] && [ ! -L "$WORK_DIR" ] || return 1
    _cbtv_list="$WORK_DIR/backup-list.${RUN:-standalone}.$$"
    case "$_cbtv_list" in "$WORK_DIR"/backup-list.*) ;; *) return 1 ;; esac
    [ ! -L "$_cbtv_list" ] || return 1
    if ! tar -tzf "$_cbtv_archive" > "$_cbtv_list" 2>/dev/null || [ ! -s "$_cbtv_list" ]; then
        return 1
    fi
    # The listing is private scratch in WORK_DIR. Reuse it during read-only
    # discovery and let cleanup_work remove the private tree after verification.
    return 0
}

cleanup_backup_archive_pair_verify() {
    _cbpv_archive=$1
    _cbpv_id=${_cbpv_archive##*/}
    cleanup_backup_id_valid "$_cbpv_id" || return 1
    [ "$_cbpv_archive" = "$BACKUP_ROOT/$_cbpv_id" ] || return 1
    [ ! -L "$_cbpv_archive" ] && [ -f "$_cbpv_archive" ] && [ -s "$_cbpv_archive" ] || return 1
    _cbpv_archive_info=$(cleanup_backup_info "$_cbpv_archive") || return 1
    case "$_cbpv_archive_info" in -*) : ;; *) return 1 ;; esac
    [ "${_cbpv_archive_info#*|}" = "1|$CLEANUP_BACKUP_UID|$CLEANUP_BACKUP_GID" ] || return 1
    _cbpv_meta="$_cbpv_archive.meta"
    cleanup_backup_metadata_valid "$_cbpv_meta" "$_cbpv_id" || return 1
    _cbpv_expected=$(awk -F= '$1 == "checksum" { print $2; count++ } END { if (count != 1) exit 1 }' "$_cbpv_meta") || return 1
    _cbpv_actual_line=$(md5sum "$_cbpv_archive" 2>/dev/null) || return 1
    _cbpv_actual=${_cbpv_actual_line%% *}
    [ "$_cbpv_actual" = "$_cbpv_expected" ] || return 1
    cleanup_backup_tar_valid "$_cbpv_archive"
}

cleanup_backup_archive_reference() {
    _cbar_id=$1
    CLEANUP_BACKUP_REFERENCE_STATE=unreferenced
    _cbar_marker="${CLEANUP_DISCOVERY_RUNTIME_ROOT:-/tmp/mervlan_tmp}/undo/update.meta"
    _cbar_marker_parent=${_cbar_marker%/*}
    if [ "${CLEANUP_DISCOVERY_RUNTIME_ROOT_STATE:-}" = absent ]; then
        CLEANUP_DISCOVERY_PATH_STATE=absent
    else
        cleanup_discovery_path_state "$_cbar_marker_parent" || {
            CLEANUP_BACKUP_REFERENCE_STATE=unknown
            [ "$KEEP_BACKUPS" = "1" ] || cleanup_discovery_note BLOCKING backup-reference-unobservable
            return 2
        }
    fi
    case "$CLEANUP_DISCOVERY_PATH_STATE" in
        absent) : ;; # A missing undo directory is observable below the trusted runtime root.
        present)
            [ -d "$_cbar_marker_parent" ] && [ ! -L "$_cbar_marker_parent" ] || {
                CLEANUP_BACKUP_REFERENCE_STATE=unknown
                [ "$KEEP_BACKUPS" = "1" ] || cleanup_discovery_note BLOCKING backup-reference-unobservable
                return 2
            }
            cleanup_discovery_path_state "$_cbar_marker" || {
                CLEANUP_BACKUP_REFERENCE_STATE=unknown
                [ "$KEEP_BACKUPS" = "1" ] || cleanup_discovery_note BLOCKING backup-reference-unobservable
                return 2
            }
            ;;
        *)
            CLEANUP_BACKUP_REFERENCE_STATE=unknown
            [ "$KEEP_BACKUPS" = "1" ] || cleanup_discovery_note BLOCKING backup-reference-unobservable
            return 2
            ;;
    esac
    if [ "$CLEANUP_DISCOVERY_PATH_STATE" = present ]; then
        _cbar_info=$(cleanup_backup_info "$_cbar_marker") || {
            CLEANUP_BACKUP_REFERENCE_STATE=unknown
            [ "$KEEP_BACKUPS" = "1" ] || cleanup_discovery_note BLOCKING backup-reference-malformed
            return 2
        }
        [ "$_cbar_info" = "-rw-------|1|$CLEANUP_BACKUP_UID|$CLEANUP_BACKUP_GID" ] || {
            CLEANUP_BACKUP_REFERENCE_STATE=unknown
            [ "$KEEP_BACKUPS" = "1" ] || cleanup_discovery_note BLOCKING backup-reference-malformed
            return 2
        }
        [ "$(wc -c < "$_cbar_marker" 2>/dev/null | awk '{print $1}')" -le 512 ] 2>/dev/null || {
            CLEANUP_BACKUP_REFERENCE_STATE=unknown
            [ "$KEEP_BACKUPS" = "1" ] || cleanup_discovery_note BLOCKING backup-reference-malformed
            return 2
        }
        [ "$(wc -l < "$_cbar_marker" 2>/dev/null | awk '{print $1}')" = 4 ] || {
            CLEANUP_BACKUP_REFERENCE_STATE=unknown
            [ "$KEEP_BACKUPS" = "1" ] || cleanup_discovery_note BLOCKING backup-reference-malformed
            return 2
        }
        exec 3< "$_cbar_marker" || {
            CLEANUP_BACKUP_REFERENCE_STATE=unknown
            [ "$KEEP_BACKUPS" = "1" ] || cleanup_discovery_note BLOCKING backup-reference-malformed
            return 2
        }
        IFS= read -r _cbar_ref_id <&3 || { exec 3<&-; CLEANUP_BACKUP_REFERENCE_STATE=unknown; return 2; }
        IFS= read -r _cbar_date <&3 || { exec 3<&-; CLEANUP_BACKUP_REFERENCE_STATE=unknown; return 2; }
        IFS= read -r _cbar_from <&3 || { exec 3<&-; CLEANUP_BACKUP_REFERENCE_STATE=unknown; return 2; }
        IFS= read -r _cbar_to <&3 || { exec 3<&-; CLEANUP_BACKUP_REFERENCE_STATE=unknown; return 2; }
        if IFS= read -r _cbar_extra <&3; then
            exec 3<&-
            CLEANUP_BACKUP_REFERENCE_STATE=unknown
            [ "$KEEP_BACKUPS" = "1" ] || cleanup_discovery_note BLOCKING backup-reference-malformed
            return 2
        fi
        exec 3<&-
        cleanup_backup_id_valid "$_cbar_ref_id" || {
            CLEANUP_BACKUP_REFERENCE_STATE=unknown
            [ "$KEEP_BACKUPS" = "1" ] || cleanup_discovery_note BLOCKING backup-reference-malformed
            return 2
        }
        if printf '%s\n' "$_cbar_date$_cbar_from$_cbar_to" | LC_ALL=C grep -q '[^ -~]'; then
            CLEANUP_BACKUP_REFERENCE_STATE=unknown
            [ "$KEEP_BACKUPS" = "1" ] || cleanup_discovery_note BLOCKING backup-reference-malformed
            return 2
        fi
        [ "$_cbar_ref_id" != "$_cbar_id" ] || CLEANUP_BACKUP_REFERENCE_STATE=referenced
    elif [ "$CLEANUP_DISCOVERY_PATH_STATE" != absent ]; then
        CLEANUP_BACKUP_REFERENCE_STATE=unknown
        [ "$KEEP_BACKUPS" = "1" ] || cleanup_discovery_note BLOCKING backup-reference-unobservable
        return 2
    fi

    _cbar_state=${CLEANUP_DISCOVERY_STATE_ROOT:-/jffs/addons/mervlan_state}
    _cbar_journal="$_cbar_state/update.journal"
    cleanup_discovery_path_state "$_cbar_journal" || {
        CLEANUP_BACKUP_REFERENCE_STATE=unknown
        [ "$KEEP_BACKUPS" = "1" ] || cleanup_discovery_note BLOCKING backup-reference-unobservable
        return 2
    }
    if [ "$CLEANUP_DISCOVERY_PATH_STATE" = present ]; then
        if ! cleanup_discovery_update_journal "$_cbar_journal"; then
            CLEANUP_BACKUP_REFERENCE_STATE=unknown
            [ "$KEEP_BACKUPS" = "1" ] || cleanup_discovery_note BLOCKING backup-reference-malformed
            return 2
        fi
        set -- $CLEANUP_DISCOVERY_UPDATE_VALUES
        _cbar_phase=${1:-} _cbar_archive=${4:-}
        if [ "$_cbar_phase" = completed ]; then
            case "$_cbar_archive" in
                "$BACKUP_ROOT"/*)
                    _cbar_archive_id=${_cbar_archive#"$BACKUP_ROOT"/}
                    cleanup_backup_id_valid "$_cbar_archive_id" || {
                        CLEANUP_BACKUP_REFERENCE_STATE=unknown
                        [ "$KEEP_BACKUPS" = "1" ] || cleanup_discovery_note BLOCKING backup-reference-malformed
                        return 2
                    }
                    [ "$_cbar_archive" = "$BACKUP_ROOT/$_cbar_archive_id" ] || {
                        CLEANUP_BACKUP_REFERENCE_STATE=unknown
                        [ "$KEEP_BACKUPS" = "1" ] || cleanup_discovery_note BLOCKING backup-reference-malformed
                        return 2
                    }
                    [ "$_cbar_archive_id" != "$_cbar_id" ] || CLEANUP_BACKUP_REFERENCE_STATE=referenced
                    ;;
                *) : ;;
            esac
        elif [ "$_cbar_phase" != completed ]; then
            CLEANUP_BACKUP_REFERENCE_STATE=unknown
            [ "$KEEP_BACKUPS" = "1" ] || cleanup_discovery_note BLOCKING backup-reference-unresolved
            return 2
        fi
    elif [ "$CLEANUP_DISCOVERY_PATH_STATE" != absent ]; then
        CLEANUP_BACKUP_REFERENCE_STATE=unknown
        [ "$KEEP_BACKUPS" = "1" ] || cleanup_discovery_note BLOCKING backup-reference-unobservable
        return 2
    fi
    [ "$CLEANUP_BACKUP_REFERENCE_STATE" != referenced ] || return 0
    return 1
}

cleanup_backup_inventory() {
    _cbi_root=${1:-$BACKUP_ROOT}
    BACKUP_INVENTORY_VALID=0
    if [ "${BACKUP_DELETION_STARTED:-0}" != 1 ]; then
        BACKUP_ROOT_WAS_PRESENT=0
        BACKUP_REPORT_EMITTED=0
        BACKUP_DELETE_IDS=
        BACKUP_RETAINED_REPORT=
        BACKUP_DELETED_REPORT=
        BACKUP_UNCLASSIFIED_COUNT=0
        BACKUP_ROOT_RETAINED_BY_POLICY=0
        BACKUP_ROOT_DELETE_SAFE=0
        CLEANUP_RETAINED_TMP_REPORT=
    fi
    _cbi_scratch=${2:-/tmp}
    _cbi_proc=${3:-${CLEANUP_DISCOVERY_PROC_ROOT:-/proc}}
    cleanup_discovery_producers "$_cbi_proc" || :
    for _cbi_path in "$_cbi_scratch"/mervlan_repair.*; do
        [ -e "$_cbi_path" ] || [ -L "$_cbi_path" ] || continue
        cleanup_backup_retain "$_cbi_path" retained-repair-evidence || :
        cleanup_discovery_note BLOCKING repair-workspace-retained
    done
    for _cbi_path in "$_cbi_scratch"/mervlan_carrier_snap.*; do
        [ -e "$_cbi_path" ] || [ -L "$_cbi_path" ] || continue
        cleanup_backup_retain "$_cbi_path" retained-carrier-snapshot || :
        CLEANUP_RETAINED_TMP_REPORT="${CLEANUP_RETAINED_TMP_REPORT}${_cbi_path}
"
        if [ -L "$_cbi_path" ] || [ ! -f "$_cbi_path" ]; then
            cleanup_discovery_note BLOCKING carrier-snapshot-obstructed
        fi
    done
    cleanup_discovery_path_state "$_cbi_root" || {
        cleanup_discovery_note BLOCKING backup-root-unobservable
        return 1
    }
    case "$CLEANUP_DISCOVERY_PATH_STATE" in
        absent) BACKUP_INVENTORY_VALID=1; return 0 ;;
        present) [ -d "$_cbi_root" ] && [ ! -L "$_cbi_root" ] || {
            cleanup_discovery_note BLOCKING backup-root-obstructed
            return 1
        }
            BACKUP_ROOT_WAS_PRESENT=1
            ;;
        *) cleanup_discovery_note BLOCKING backup-root-unobservable; return 1 ;;
    esac
    if [ "$KEEP_BACKUPS" = "0" ]; then
        if cleanup_backup_root_delete_safe "$_cbi_root"; then
            BACKUP_ROOT_DELETE_SAFE=1
        else
            cleanup_discovery_note BLOCKING backup-root-identity-unverifiable
        fi
    fi
    cleanup_backup_recovery_transactions "$_cbi_root"
    cleanup_backup_recovery_audit "$_cbi_root" ||
        cleanup_discovery_note BLOCKING recovery-generation-or-bootstrap-unverifiable
    _cbi_entries=0
    for _cbi_path in "$_cbi_root"/* "$_cbi_root"/.[!.]* "$_cbi_root"/..?*; do
        [ -e "$_cbi_path" ] || [ -L "$_cbi_path" ] || continue
        _cbi_entries=$((_cbi_entries + 1))
        [ "$_cbi_entries" -le 1024 ] || {
            cleanup_discovery_note BLOCKING backup-root-entry-limit
            return 1
        }
        _cbi_name=${_cbi_path##*/}
        cleanup_backup_reportable_path "$_cbi_path" || {
            cleanup_discovery_note BLOCKING backup-inventory-path-unrepresentable
            continue
        }
        case "$_cbi_name" in
            .mervlan.recovery|.mervlan.recovery.tmp.*|.mervlan.old.*|.mervlan.new.*|\
            .recovery.current.tmp.*|.recover.bootstrap.tmp.*|.recover.legacy.tmp.*|.recover.legacy.sha256.tmp.*|\
            .staging.*)
                cleanup_backup_retain "$_cbi_path" unresolved-recovery-evidence || :
                ;;
            recovery.generations)
                cleanup_backup_retain "$_cbi_path" verified-recovery-generations || :
                if [ -L "$_cbi_path" ] || [ ! -d "$_cbi_path" ]; then
                    cleanup_discovery_note BLOCKING recovery-generations-root-obstructed
                    continue
                fi
                for _cbi_gen in "$_cbi_path"/* "$_cbi_path"/.[!.]* "$_cbi_path"/..?*; do
                    [ -e "$_cbi_gen" ] || [ -L "$_cbi_gen" ] || continue
                    cleanup_backup_retain "$_cbi_gen" verified-recovery-generation || :
                    if [ -L "$_cbi_gen" ] || [ ! -d "$_cbi_gen" ]; then
                        cleanup_discovery_note BLOCKING recovery-generation-obstructed
                        continue
                    fi
                    for _cbi_member in "$_cbi_gen"/* "$_cbi_gen"/.[!.]* "$_cbi_gen"/..?*; do
                        [ -e "$_cbi_member" ] || [ -L "$_cbi_member" ] || continue
                        cleanup_backup_retain "$_cbi_member" verified-recovery-generation-member || :
                    done
                done
                ;;
            mervlan.backup.*.tar.gz|mervlan.manual.backup.*.tar.gz)
                if [ "$KEEP_BACKUPS" = 1 ]; then
                    cleanup_backup_retain "$_cbi_path" keep-policy-backup-archive-candidate || :
                    if [ -e "$_cbi_path.meta" ] || [ -L "$_cbi_path.meta" ]; then
                        cleanup_backup_retain "$_cbi_path.meta" keep-policy-backup-metadata-candidate || :
                    else
                        cleanup_backup_unclassified "$_cbi_path"
                    fi
                elif cleanup_backup_archive_pair_verify "$_cbi_path"; then
                    cleanup_backup_archive_reference "$_cbi_name"
                    _cbi_ref_rc=$?
                    case "$_cbi_ref_rc:$CLEANUP_BACKUP_REFERENCE_STATE" in
                        1:unreferenced)
                            if [ "${BACKUP_ROOT_DELETE_SAFE:-0}" = 1 ]; then
                                BACKUP_DELETE_IDS="${BACKUP_DELETE_IDS}${_cbi_name} "
                            else
                                cleanup_backup_unclassified "$_cbi_path"
                                cleanup_backup_unclassified "$_cbi_path.meta"
                            fi
                            ;;
                        0:referenced)
                            cleanup_backup_retain "$_cbi_path" explicit-backup-reference || :
                            cleanup_backup_retain "$_cbi_path.meta" explicit-backup-reference-metadata || :
                            ;;
                        *)
                            cleanup_backup_retain "$_cbi_path" unclassified-backup-archive || :
                            cleanup_backup_retain "$_cbi_path.meta" unclassified-backup-metadata || :
                            if [ "$KEEP_BACKUPS" = "0" ]; then
                                cleanup_discovery_note BLOCKING backup-reference-unresolved
                            fi
                            ;;
                    esac
                else
                    cleanup_backup_unclassified "$_cbi_path"
                    if [ -e "$_cbi_path.meta" ] || [ -L "$_cbi_path.meta" ]; then
                        cleanup_backup_unclassified "$_cbi_path.meta"
                    fi
                fi
                ;;
            *.tar.gz.meta)
                _cbi_archive=${_cbi_path%.meta}
                if [ -e "$_cbi_archive" ] || [ -L "$_cbi_archive" ]; then
                    : # The paired archive branch already classified this object.
                else
                    cleanup_backup_unclassified "$_cbi_path"
                fi
                ;;
            recover.sh)
                cleanup_backup_retain "$_cbi_path" recovery-bootstrap-or-legacy-entrypoint || :
                ;;
            recovery.current|recover.legacy.sh|recover.legacy.sha256|recovery_state.sh|update_state.sh|\
            lib_backup_state.sh|lib_boot_integrity.sh|lib_json.sh|lib_ssh_trust.sh)
                cleanup_backup_retain "$_cbi_path" recovery-fallback-or-integrity-dependency || :
                ;;
            .mervlan.backup.*.partial.*|mervlan.backup.*.tar.gz.meta.partial.*|\
            .mervlan.manual.backup.*.partial.*|mervlan.manual.backup.*.tar.gz.meta.partial.*|\
            .recovery_state.sh.partial.*|.update_state.sh.partial.*|.recover.sh.partial.*)
                cleanup_backup_unclassified "$_cbi_path"
                ;;
            *) cleanup_backup_unclassified "$_cbi_path" ;;
        esac
    done

    BACKUP_INVENTORY_VALID=1
    return 0
}

cleanup_backup_report_inventory() {
    [ "${BACKUP_REPORT_EMITTED:-0}" = 0 ] || return 0
    [ "${BACKUP_INVENTORY_VALID:-0}" = 1 ] || {
        log "[cleanup] Backup inventory is unavailable; no backup deletion is authorized."
        return 1
    }
    if [ "$KEEP_BACKUPS" = 1 ]; then
        log "[cleanup] KEEP policy selected; every backup, Recovery dependency, partial and unclassified entry is retained."
    else
        log "[cleanup] DELETE policy selected; only integrity-verified, unreferenced archive pairs are eligible."
    fi
    while IFS='|' read -r _cbri_path _cbri_kind || [ -n "$_cbri_path$_cbri_kind" ]; do
        [ -n "$_cbri_path" ] || continue
        log "[cleanup] Retained $_cbri_kind: $_cbri_path"
    done <<EOF_BACKUP_RETAINED
$BACKUP_RETAINED_REPORT
EOF_BACKUP_RETAINED
    for _cbri_id in $BACKUP_DELETE_IDS; do
        log "[cleanup] Verified for selective deletion: $BACKUP_ROOT/$_cbri_id and $BACKUP_ROOT/$_cbri_id.meta"
    done
    BACKUP_REPORT_EMITTED=1
    return 0
}

cleanup_delete_disposable_backups() {
    [ "${BACKUP_INVENTORY_VALID:-0}" = 1 ] || {
        fail "Backup deletion has no complete protected-asset inventory"
        BACKUPS_DELETION_SKIPPED=1
        return 1
    }
    if path_exists "$BACKUP_ROOT" && ! cleanup_backup_root_delete_safe "$BACKUP_ROOT"; then
        fail "Backup root identity or write restrictions changed before selective deletion"
        BACKUPS_DELETION_SKIPPED=1
        return 1
    fi
    _cddb_ids=$BACKUP_DELETE_IDS
    for _cddb_id in $_cddb_ids; do
        cleanup_backup_id_valid "$_cddb_id" || {
            fail "Refusing noncanonical backup deletion candidate"
            BACKUPS_DELETION_SKIPPED=1
            return 1
        }
        cleanup_backup_recovery_transactions "$BACKUP_ROOT"
        [ "${CLEANUP_DISCOVERY_STATUS:-IDLE}" != BLOCKING ] || {
            fail "Recovery transaction evidence appeared before selective backup deletion"
            BACKUPS_DELETION_SKIPPED=1
            return 1
        }
        cleanup_backup_recovery_audit "$BACKUP_ROOT" || {
            fail "Recovery generation or bootstrap changed before selective backup deletion"
            BACKUPS_DELETION_SKIPPED=1
            return 1
        }
        _cddb_archive="$BACKUP_ROOT/$_cddb_id"
        cleanup_backup_root_delete_safe "$BACKUP_ROOT" || {
            fail "Backup root identity or write restrictions changed before selective deletion"
            BACKUPS_DELETION_SKIPPED=1
            return 1
        }
        cleanup_backup_archive_pair_verify "$_cddb_archive" || {
            fail "Backup archive or metadata changed before selective deletion: $_cddb_id"
            BACKUPS_DELETION_SKIPPED=1
            return 1
        }
        cleanup_backup_archive_reference "$_cddb_id"
        _cddb_ref_rc=$?
        [ "$_cddb_ref_rc" -eq 1 ] && [ "$CLEANUP_BACKUP_REFERENCE_STATE" = unreferenced ] || {
            fail "Backup reference state changed before selective deletion: $_cddb_id"
            BACKUPS_DELETION_SKIPPED=1
            return 1
        }
        BACKUP_DELETION_STARTED=1
        if ! rm -f "$_cddb_archive" 2>/dev/null || path_exists "$_cddb_archive"; then
            fail "Could not remove verified backup archive: $_cddb_archive"
            BACKUPS_DELETION_SKIPPED=1
            return 1
        fi
        BACKUP_DELETED_REPORT="${BACKUP_DELETED_REPORT}${_cddb_archive}|completed-backup-archive
"
        if ! rm -f "$_cddb_archive.meta" 2>/dev/null || path_exists "$_cddb_archive.meta"; then
            fail "Could not remove verified backup metadata: $_cddb_archive.meta"
            BACKUPS_DELETION_SKIPPED=1
            return 1
        fi
        BACKUP_DELETED_REPORT="${BACKUP_DELETED_REPORT}${_cddb_archive}.meta|completed-backup-metadata
"
        log "[cleanup] Deleted completed backup archive: $_cddb_archive"
        log "[cleanup] Deleted completed backup metadata: $_cddb_archive.meta"
    done

    if [ -d "$BACKUP_ROOT" ] && [ ! -L "$BACKUP_ROOT" ]; then
        if rmdir "$BACKUP_ROOT" 2>/dev/null; then
            log "[cleanup] Removed empty backup root after selective deletion: $BACKUP_ROOT"
        else
            _cddb_entries=0
            for _cddb_entry in "$BACKUP_ROOT"/* "$BACKUP_ROOT"/.[!.]* "$BACKUP_ROOT"/..?*; do
                [ -e "$_cddb_entry" ] || [ -L "$_cddb_entry" ] || continue
                _cddb_entries=1
                break
            done
            if [ "$_cddb_entries" = 1 ]; then
                BACKUPS_DELETION_SKIPPED=1
                BACKUP_ROOT_RETAINED_BY_POLICY=1
                log "[cleanup] Backup root retained because protected or unclassified material remains: $BACKUP_ROOT"
            else
                fail "Could not remove the verified empty backup root: $BACKUP_ROOT"
                BACKUPS_DELETION_SKIPPED=1
                return 1
            fi
        fi
    fi
    return 0
}

cleanup_verify_backup_inventory() {
    [ "${BACKUP_INVENTORY_VALID:-0}" = 1 ] || {
        fail "Backup preservation/deletion inventory was not authenticated"
        return 1
    }
    _cvbi_failed=0
    while IFS='|' read -r _cvbi_path _cvbi_kind || [ -n "$_cvbi_path$_cvbi_kind" ]; do
        [ -n "$_cvbi_path" ] || continue
        if ! path_exists "$_cvbi_path"; then
            fail "Retained backup evidence is missing: $_cvbi_path"
            _cvbi_failed=1
        fi
    done <<EOF_BACKUP_VERIFY_RETAINED
$BACKUP_RETAINED_REPORT
EOF_BACKUP_VERIFY_RETAINED
    while IFS='|' read -r _cvbi_path _cvbi_kind || [ -n "$_cvbi_path$_cvbi_kind" ]; do
        [ -n "$_cvbi_path" ] || continue
        if path_exists "$_cvbi_path"; then
            fail "Selected backup material remains after deletion: $_cvbi_path"
            _cvbi_failed=1
        fi
    done <<EOF_BACKUP_VERIFY_DELETED
$BACKUP_DELETED_REPORT
EOF_BACKUP_VERIFY_DELETED
    while IFS= read -r _cvbi_path || [ -n "$_cvbi_path" ]; do
        [ -n "$_cvbi_path" ] || continue
        if ! path_exists "$_cvbi_path"; then
            fail "Retained carrier snapshot is missing: $_cvbi_path"
            _cvbi_failed=1
        fi
    done <<EOF_CARRIER_VERIFY
$CLEANUP_RETAINED_TMP_REPORT
EOF_CARRIER_VERIFY
    [ "$_cvbi_failed" -eq 0 ]
}

cleanup_backup_report_has_path() {
    _cbrhp_path=$1 _cbrhp_report=${2-}
    printf '%s\n' "$_cbrhp_report" |
        awk -F '|' -v expected="$_cbrhp_path" '$1 == expected { found=1 } END { if (!found) exit 1 }'
}

cleanup_backup_id_was_selected() {
    case " $2 " in *" $1 "*) return 0 ;; *) return 1 ;; esac
}

cleanup_backup_final_inventory() {
    CLEANUP_FINAL_EVIDENCE_VALID=0
    CLEANUP_DISCOVERY_STATUS=IDLE
    CLEANUP_DISCOVERY_REASONS=
    CLEANUP_DISCOVERY_REASON_COUNT=0
    _cbfi_keep=$KEEP_BACKUPS
    _cbfi_delete_started=$BACKUP_DELETION_STARTED
    _cbfi_report_emitted=$BACKUP_REPORT_EMITTED
    _cbfi_initial_report=$BACKUP_RETAINED_REPORT
    _cbfi_initial_deleted=$BACKUP_DELETED_REPORT
    _cbfi_initial_delete_ids=$BACKUP_DELETE_IDS
    _cbfi_initial_unknown=$BACKUP_UNCLASSIFIED_COUNT

    # Re-inventory in retention mode after cleanup. This checks late
    # Recovery/Repair/Carrier evidence without reevaluating archive references
    # whose original update journal may have just been removed. The original
    # disposition remains authoritative for paths seen before destructive entry.
    KEEP_BACKUPS=1
    BACKUP_DELETION_STARTED=1
    BACKUP_REPORT_EMITTED=0
    cleanup_backup_inventory "$BACKUP_ROOT" "${CLEANUP_DISCOVERY_SCRATCH_ROOT:-/tmp}" \
        "${CLEANUP_DISCOVERY_PROC_ROOT:-/proc}" || {
        KEEP_BACKUPS=$_cbfi_keep
        BACKUP_DELETION_STARTED=$_cbfi_delete_started
        BACKUP_REPORT_EMITTED=$_cbfi_report_emitted
        fail "Final protected-asset inventory could not be verified"
        return 1
    }
    _cbfi_scan_report=$BACKUP_RETAINED_REPORT
    _cbfi_scan_unknown=$BACKUP_UNCLASSIFIED_COUNT
    KEEP_BACKUPS=$_cbfi_keep
    BACKUP_DELETION_STARTED=$_cbfi_delete_started
    BACKUP_DELETED_REPORT=$_cbfi_initial_deleted
    BACKUP_DELETE_IDS=
    BACKUP_RETAINED_REPORT=$_cbfi_initial_report

    while IFS='|' read -r _cbfi_path _cbfi_kind || [ -n "$_cbfi_path$_cbfi_kind" ]; do
        [ -n "$_cbfi_path" ] || continue
        cleanup_backup_report_has_path "$_cbfi_path" "$_cbfi_initial_report" && continue
        case "$_cbfi_path" in
            "$BACKUP_ROOT"/*)
                if cleanup_backup_report_has_path "$_cbfi_path" "$_cbfi_initial_deleted"; then
                    _cbfi_kind=reappeared-deleted-backup-material
                    cleanup_discovery_note BLOCKING backup-material-reappeared-after-deletion
                else
                    _cbfi_archive_id=${_cbfi_path#"$BACKUP_ROOT"/}
                    case "$_cbfi_archive_id" in *.meta) _cbfi_archive_id=${_cbfi_archive_id%.meta} ;; esac
                    _cbfi_archive_id_valid=0
                    cleanup_backup_id_valid "$_cbfi_archive_id" && _cbfi_archive_id_valid=1
                    if [ "$_cbfi_archive_id_valid" = 1 ] &&
                       cleanup_backup_id_was_selected "$_cbfi_archive_id" "$_cbfi_initial_delete_ids"; then
                        _cbfi_kind=selected-backup-material-retained
                        if [ "${BACKUPS_DELETION_SKIPPED:-0}" != 1 ] && [ "${HOOKS_CLEAN:-1}" = 1 ]; then
                            cleanup_discovery_note BLOCKING backup-material-remained-after-selection
                        fi
                    else
                        _cbfi_kind=post-admission-backup-material
                        if [ "$_cbfi_keep" = 0 ]; then
                            cleanup_discovery_note BLOCKING backup-material-appeared-after-inventory
                        fi
                    fi
                fi
                ;;
        esac
        BACKUP_RETAINED_REPORT="${BACKUP_RETAINED_REPORT}${_cbfi_path}|${_cbfi_kind}
"
        BACKUP_ROOT_RETAINED_BY_POLICY=1
        log "[cleanup] Retained $_cbfi_kind: $_cbfi_path"
    done <<EOF_FINAL_BACKUP_REPORT
$_cbfi_scan_report
EOF_FINAL_BACKUP_REPORT

    if [ "$_cbfi_keep" = 0 ] && [ "$_cbfi_scan_unknown" -gt "$_cbfi_initial_unknown" ]; then
        cleanup_discovery_note BLOCKING backup-inventory-unclassified
    fi
    # No backup deletion is authorized after this final inventory. The initial
    # selective-deletion report was emitted before the first mutation.
    BACKUP_REPORT_EMITTED=1
    if [ "${CLEANUP_DISCOVERY_STATUS:-BLOCKING}" != IDLE ]; then
        fail "Final protected-asset inventory found unresolved transaction evidence: ${CLEANUP_DISCOVERY_REASONS:-unknown}"
        return 1
    fi
    CLEANUP_FINAL_EVIDENCE_VALID=1
    return 0
}

cleanup_discovery_producers() {
    _cdp_proc=${1:-${CLEANUP_DISCOVERY_PROC_ROOT:-/proc}}
    _cdp_mapper="${MERV_BASE:-/jffs/addons/mervlan}/functions/device_support_mapper.sh"
    _cdp_repair="${MERV_BASE:-/jffs/addons/mervlan}/functions/update_mervlan_repair.sh"
    CLEANUP_CARRIER_PRODUCER_STATE=unknown
    CLEANUP_REPAIR_PRODUCER_STATE=unknown
    [ -d "$_cdp_proc" ] && [ ! -L "$_cdp_proc" ] &&
        [ -r "$_cdp_proc" ] && [ -x "$_cdp_proc" ] || {
        cleanup_discovery_note BLOCKING carrier-producer-unobservable
        cleanup_discovery_note BLOCKING repair-producer-unobservable
        return 1
    }
    for _cdp_dir in "$_cdp_proc"/[0-9]*; do
        [ -d "$_cdp_dir" ] || continue
        [ ! -L "$_cdp_dir" ] || {
            cleanup_discovery_note BLOCKING carrier-producer-unobservable
            cleanup_discovery_note BLOCKING repair-producer-unobservable
            return 1
        }
        _cdp_pid=${_cdp_dir##*/}
        case "$_cdp_pid" in ''|*[!0-9]*) continue ;; esac
        _cdp_comm_file="$_cdp_dir/comm"
        if [ -r "$_cdp_comm_file" ] && [ ! -L "$_cdp_comm_file" ]; then
            IFS= read -r _cdp_comm < "$_cdp_comm_file" || {
                [ -e "$_cdp_dir" ] && [ -d "$_cdp_dir" ] || continue
                cleanup_discovery_note BLOCKING carrier-producer-unobservable
                cleanup_discovery_note BLOCKING repair-producer-unobservable
                return 1
            }
            case "$_cdp_comm" in
                sh|ash|busybox|dash|bash) ;;
                *) continue ;;
            esac
        fi
        _cdp_cmdline="$_cdp_dir/cmdline"
        if [ ! -r "$_cdp_cmdline" ] || [ -L "$_cdp_cmdline" ]; then
            if [ -e "$_cdp_dir" ] && [ -d "$_cdp_dir" ]; then
                cleanup_discovery_note BLOCKING carrier-producer-unobservable
                cleanup_discovery_note BLOCKING repair-producer-unobservable
                return 1
            fi
            continue
        fi
        _cdp_args=$(LC_ALL=C tr '\000' '\n' < "$_cdp_cmdline" 2>/dev/null) || {
            cleanup_discovery_note BLOCKING carrier-producer-unobservable
            cleanup_discovery_note BLOCKING repair-producer-unobservable
            return 1
        }
        while IFS= read -r _cdp_arg || [ -n "$_cdp_arg" ]; do
            if [ "$_cdp_arg" = "$_cdp_mapper" ]; then
                CLEANUP_CARRIER_PRODUCER_STATE=active
                cleanup_discovery_note BLOCKING carrier-producer-active
            fi
            if [ "$_cdp_arg" = "$_cdp_repair" ]; then
                CLEANUP_REPAIR_PRODUCER_STATE=active
                cleanup_discovery_note BLOCKING repair-producer-active
            fi
        done <<EOF_CARRIER_ARGS
$_cdp_args
EOF_CARRIER_ARGS
    done
    [ "$CLEANUP_CARRIER_PRODUCER_STATE" = active ] || CLEANUP_CARRIER_PRODUCER_STATE=absent
    [ "$CLEANUP_REPAIR_PRODUCER_STATE" = active ] || CLEANUP_REPAIR_PRODUCER_STATE=absent
    [ "$CLEANUP_CARRIER_PRODUCER_STATE" = absent ] &&
        [ "$CLEANUP_REPAIR_PRODUCER_STATE" = absent ]
}

cleanup_discovery_carrier_producer() {
    cleanup_discovery_producers "${1:-${CLEANUP_DISCOVERY_PROC_ROOT:-/proc}}"
    [ "${CLEANUP_CARRIER_PRODUCER_STATE:-unknown}" = absent ]
}

cleanup_discovery_repair_producer() {
    cleanup_discovery_producers "${1:-${CLEANUP_DISCOVERY_PROC_ROOT:-/proc}}"
    [ "${CLEANUP_REPAIR_PRODUCER_STATE:-unknown}" = absent ]
}

cleanup_discovery_transaction_evidence() {
    _cdte_scratch=${1:-/tmp}
    _cdte_backup=${2:-/jffs/addons/mervlan_backups}
    _cdte_proc=${3:-${CLEANUP_DISCOVERY_PROC_ROOT:-/proc}}
    cleanup_discovery_path_state "$_cdte_scratch" || {
        cleanup_discovery_note BLOCKING scratch-root-unobservable
        return 1
    }
    [ "$CLEANUP_DISCOVERY_PATH_STATE" = present ] && [ -d "$_cdte_scratch" ] || {
        cleanup_discovery_note BLOCKING scratch-root-unavailable
        return 1
    }
    for _cdte_path in "$_cdte_scratch/mervlan_staging" "$_cdte_scratch/mervlan_recovery"; do
        if [ -e "$_cdte_path" ] || [ -L "$_cdte_path" ]; then
            cleanup_discovery_note BLOCKING transaction-workspace-present
        fi
    done
    cleanup_backup_inventory "$_cdte_backup" "$_cdte_scratch" "$_cdte_proc" ||
        cleanup_discovery_note BLOCKING protected-asset-inventory-incomplete
    return 0
}

# P2-C1 private census instrumentation. Final admission and terminal
# verification consume this publication. It is private to the phase6 context,
# adjacent to (never inside) its strict claim directory.
CLEANUP_CENSUS_REQUIRED_FAMILIES="authority runtime_root maintenance runtime_locks ssh_trust observation continuations node_jobs node_runs dhcp reconciliation update workspaces transaction_evidence"

cleanup_discovery_census_token() {
    case "${1:-}" in ''|*[!A-Za-z0-9._-]*) return 1 ;; esac
    [ "${#1}" -le 160 ]
}

cleanup_discovery_census_family_begin() {
    [ "${CLEANUP_CENSUS_CAPTURE:-0}" = 1 ] || return 0
    _ccfb_family=${1:-}
    case " $CLEANUP_CENSUS_REQUIRED_FAMILIES " in *" $_ccfb_family "*) ;; *) return 1 ;; esac
    CLEANUP_CENSUS_CURRENT_FAMILY=$_ccfb_family
    CLEANUP_CENSUS_FAMILY_STATE=IDLE
}

cleanup_discovery_census_family_end() {
    [ "${CLEANUP_CENSUS_CAPTURE:-0}" = 1 ] || return 0
    _ccfe_family=${1:-}
    [ "$CLEANUP_CENSUS_CURRENT_FAMILY" = "$_ccfe_family" ] || return 1
    cleanup_discovery_census_family_add "$_ccfe_family" "$CLEANUP_CENSUS_FAMILY_STATE" || return 1
    CLEANUP_CENSUS_CURRENT_FAMILY=
    CLEANUP_CENSUS_FAMILY_STATE=
}

cleanup_discovery_family_call() {
    _ccfc_family=${1:-}
    shift
    if [ "${CLEANUP_CENSUS_CAPTURE:-0}" != 1 ]; then
        "$@"
        return $?
    fi
    cleanup_discovery_census_family_begin "$_ccfc_family" || return 1
    "$@"
    _ccfc_rc=$?
    [ "$_ccfc_rc" -eq 0 ] || CLEANUP_CENSUS_FAMILY_STATE=BLOCKING
    cleanup_discovery_census_family_end "$_ccfc_family" || return 1
    return "$_ccfc_rc"
}

cleanup_discovery_census_row_add() {
    [ "${CLEANUP_CENSUS_CAPTURE:-0}" = 1 ] || return 0
    _ccra_row=${1:-}
    [ -n "$_ccra_row" ] && [ "${#_ccra_row}" -le 2048 ] || return 1
    case "$_ccra_row" in *[!A-Za-z0-9._:/|=-]*) return 1 ;; esac
    case "$_ccra_row" in process\|*|relation\|*)
        case "
$CLEANUP_CENSUS_ROWS
" in *"
$_ccra_row
"*) return 0 ;; esac
        ;;
    esac
    [ "$CLEANUP_CENSUS_ROW_COUNT" -lt 4096 ] || return 1
    _ccra_next=$((CLEANUP_CENSUS_ROW_BYTES + ${#_ccra_row} + 1))
    [ "$_ccra_next" -le 1040000 ] || return 1
    if [ -n "$CLEANUP_CENSUS_ROWS" ]; then
        CLEANUP_CENSUS_ROWS=$(printf '%s\n%s' "$CLEANUP_CENSUS_ROWS" "$_ccra_row") || return 1
    else
        CLEANUP_CENSUS_ROWS=$_ccra_row
    fi
    CLEANUP_CENSUS_ROW_COUNT=$((CLEANUP_CENSUS_ROW_COUNT + 1))
    CLEANUP_CENSUS_ROW_BYTES=$_ccra_next
    return 0
}

# Relationship rows keep parent/child and owner/wrapper identities together
# in the same worker-held publication proof as their individual process rows.
cleanup_discovery_census_relation_add() {
    [ "${CLEANUP_CENSUS_CAPTURE:-0}" = 1 ] || return 0
    _ccrela_row=${1:-}
    case "$_ccrela_row" in relation\|*) ;; *) CLEANUP_CENSUS_ERROR=1; return 1 ;; esac
    cleanup_discovery_census_row_add "$_ccrela_row" || {
        CLEANUP_CENSUS_ERROR=1
        return 1
    }
    return 0
}

cleanup_discovery_census_family_add() {
    [ "${CLEANUP_CENSUS_CAPTURE:-0}" = 1 ] || return 0
    _ccfa_family=${1:-}
    _ccfa_state=${2:-}
    case " $CLEANUP_CENSUS_REQUIRED_FAMILIES " in *" $_ccfa_family "*) ;; *) return 1 ;; esac
    case "$_ccfa_state" in IDLE|BUSY|BLOCKING) ;; *) return 1 ;; esac
    cleanup_discovery_census_row_add "family|$_ccfa_family|$_ccfa_state"
}

cleanup_discovery_census_state_add() {
    [ "${CLEANUP_CENSUS_CAPTURE:-0}" = 1 ] || return 0
    _ccsa_family=${1:-${CLEANUP_CENSUS_CURRENT_FAMILY:-}}
    _ccsa_source=${2:-}
    _ccsa_state=${3:-}
    case " $CLEANUP_CENSUS_REQUIRED_FAMILIES " in *" $_ccsa_family "*) ;; *) return 1 ;; esac
    cleanup_discovery_census_token "$_ccsa_source" || return 1
    case "$_ccsa_state" in
        absent|dead|reused|live|unknown|malformed|incomplete|active|completed|pending|terminal|present|none|unavailable) ;;
        *) case "$_ccsa_state" in ''|*[!0-9]*) return 1 ;; esac ;;
    esac
    cleanup_discovery_census_row_add "state|$_ccsa_family|$_ccsa_source|$_ccsa_state"
}

cleanup_discovery_census_finding_add() {
    [ "${CLEANUP_CENSUS_CAPTURE:-0}" = 1 ] || return 0
    _ccfia_family=${1:-${CLEANUP_CENSUS_CURRENT_FAMILY:-}}
    _ccfia_reason=${2:-}
    _ccfia_state=${3:-}
    case " $CLEANUP_CENSUS_REQUIRED_FAMILIES " in *" $_ccfia_family "*) ;; *) return 1 ;; esac
    cleanup_discovery_census_token "$_ccfia_reason" || return 1
    case "$_ccfia_state" in BUSY|BLOCKING) ;; *) return 1 ;; esac
    cleanup_discovery_census_row_add "finding|$_ccfia_family|$_ccfia_reason|$_ccfia_state"
}

cleanup_discovery_census_process_add() {
    [ "${CLEANUP_CENSUS_CAPTURE:-0}" = 1 ] || return 0
    _ccpa_pid=${1:-}
    _ccpa_start=${2:-}
    _ccpa_nonce=${3:-none}
    _ccpa_state=${4:-}
    _ccpa_role=${5:-}
    _ccpa_source=${6:-}
    _ccpa_family=${CLEANUP_CENSUS_CURRENT_FAMILY:-}
    case "$_ccpa_pid" in ''|0|0*|*[!0-9]*) return 1 ;; esac
    case "$_ccpa_start" in ''|0|0*|*[!0-9]*) return 1 ;; esac
    [ "${#_ccpa_pid}" -le 10 ] && [ "${#_ccpa_start}" -le 20 ] || return 1
    case "$_ccpa_nonce" in none) ;; *) cleanup_token "$_ccpa_nonce" || return 1 ;; esac
    case "$_ccpa_state" in live|dead|reused|unknown) ;; *) return 1 ;; esac
    case "$_ccpa_role" in
        cleaner_worker|fence_owner|standalone_supervisor|coordinated_wrapper|borrowed_m_owner|maintenance_owner|runtime_lock_owner|quarantined_owner|ssh_trust_lock_owner|observation_lock_owner|quarantined_observation_owner|continuation_child|dhcp_state_lock_owner|node_job_owner|node_job_wrapper|node_job_child|node_run_worker|node_run_manager) ;;
        *) return 1 ;;
    esac
    cleanup_discovery_census_token "$_ccpa_source" || return 1
    case " $CLEANUP_CENSUS_REQUIRED_FAMILIES " in *" $_ccpa_family "*) ;; *) return 1 ;; esac
    case "$_ccpa_state" in
        live)
            case "$_ccpa_role" in
                cleaner_worker|fence_owner|standalone_supervisor|coordinated_wrapper|borrowed_m_owner) _ccpa_terminality=expected-live ;;
                *) _ccpa_terminality=active ;;
            esac
            ;;
        dead|reused) _ccpa_terminality=proven-terminal ;;
        *) _ccpa_terminality=unknown ;;
    esac
    cleanup_discovery_census_row_add "process|$_ccpa_family|$_ccpa_role|$_ccpa_source|$_ccpa_pid|$_ccpa_start|$_ccpa_nonce|$_ccpa_state|$_ccpa_terminality"
}

cleanup_discovery_census_private_record() {
    _ccpr_file=${1:-}
    _ccpr_max=${2:-1024}
    _ccpr_mode=${3:--rw-------}
    cleanup_discovery_record "$_ccpr_file" "$_ccpr_max" "$_ccpr_mode" || return 1
    _ccpr_uid=$(cleanup_current_uid) || return 1
    [ "$(ls -ldn "$_ccpr_file" 2>/dev/null | awk 'NR==1 {print $3}')" = "$_ccpr_uid" ]
}

cleanup_discovery_census_supervisor_read() {
    _ccsr_file="${CONTEXT%/*}/supervisor"
    cleanup_discovery_census_private_record "$_ccsr_file" 256 -rw------- || return 1
    _ccsr_line=$(cat "$_ccsr_file" 2>/dev/null) || return 1
    _ccsr_size=$(wc -c < "$_ccsr_file" 2>/dev/null | awk '{print $1}') || return 1
    [ "$_ccsr_size" = "$((${#_ccsr_line} + 1))" ] 2>/dev/null || return 1
    IFS=: read -r CLEANUP_CENSUS_SUPERVISOR_PID CLEANUP_CENSUS_SUPERVISOR_START CLEANUP_CENSUS_SUPERVISOR_RUN <<EOF_CENSUS_SUPERVISOR
$_ccsr_line
EOF_CENSUS_SUPERVISOR
    cleanup_discovery_uint "$CLEANUP_CENSUS_SUPERVISOR_PID" &&
        cleanup_discovery_uint "$CLEANUP_CENSUS_SUPERVISOR_START" &&
        cleanup_token "$CLEANUP_CENSUS_SUPERVISOR_RUN" || return 1
    case "$CLEANUP_CENSUS_SUPERVISOR_PID:$CLEANUP_CENSUS_SUPERVISOR_START" in
        *[!0-9:]*|0:*|*:0|0*:*) return 1 ;;
    esac
    [ "$CLEANUP_CENSUS_SUPERVISOR_RUN" = "$RUN" ] &&
        [ "$_ccsr_line" = "$CLEANUP_CENSUS_SUPERVISOR_PID:$CLEANUP_CENSUS_SUPERVISOR_START:$RUN" ]
}

cleanup_discovery_census_authority_roles() {
    _ccar_worker_start=$(cleanup_start "$$") || return 1
    cleanup_discovery_process_state "$$" "$_ccar_worker_start" /proc cleaner_worker cleaner_worker_current none || return 1
    [ "$CLEANUP_DISCOVERY_PROCESS_STATE" = live ] || return 1
    cleanup_discovery_process_state "$OWNER_PID" "$OWNER_START" "$CLEANUP_DISCOVERY_PROC_ROOT" fence_owner authenticated_fence_owner "$OWNER_NONCE" || return 1
    [ "$CLEANUP_DISCOVERY_PROCESS_STATE" = live ] || return 1
    case "$CONTEXT_MODE" in
        standalone)
            cleanup_discovery_census_supervisor_read || return 1
            [ "$CLEANUP_CENSUS_SUPERVISOR_PID" = "$OWNER_PID" ] &&
                [ "$CLEANUP_CENSUS_SUPERVISOR_START" = "$OWNER_START" ] || return 1
            cleanup_discovery_process_state "$CLEANUP_CENSUS_SUPERVISOR_PID" "$CLEANUP_CENSUS_SUPERVISOR_START" "$CLEANUP_DISCOVERY_PROC_ROOT" standalone_supervisor private_supervisor_record "$OWNER_NONCE" || return 1
            [ "$CLEANUP_DISCOVERY_PROCESS_STATE" = live ] || return 1
            ;;
        coordinated)
            cleanup_discovery_process_state "$OWNER_PID" "$OWNER_START" "$CLEANUP_DISCOVERY_PROC_ROOT" coordinated_wrapper authenticated_coordinated_wrapper "$OWNER_NONCE" || return 1
            [ "$CLEANUP_DISCOVERY_PROCESS_STATE" = live ] || return 1
            ;;
        *) return 1 ;;
    esac
}

cleanup_discovery_census_binding_snapshot() {
    _ccbs_context=${1:-}
    _ccbs_run=${2:-}
    _ccbs_fence=${3:-}
    _ccbs_runtime=${4:-}
    [ -n "$_ccbs_context" ] && [ -n "$_ccbs_run" ] && [ -n "$_ccbs_fence" ] && [ -n "$_ccbs_runtime" ] || return 1
    [ "$_ccbs_fence" = "${FENCE:-}" ] || return 1
    case "$_ccbs_runtime" in /*) ;; *) return 1 ;; esac
    case "$_ccbs_runtime" in *..*|*//*|*[!A-Za-z0-9_./-]*) return 1 ;; esac
    [ "$_ccbs_runtime" = / ] || [ "${_ccbs_runtime%/}" = "$_ccbs_runtime" ] || return 1
    CONTEXT=$_ccbs_context
    cleanup_discovery_record "$CONTEXT" 1024 -rw------- || return 1
    cleanup_context_read "$CONTEXT" "$_ccbs_run" "${CLEANUP_CENSUS_CONTEXT_ALLOW_TERMINAL:-}" || return 1
    [ "$CONTEXT" = "${CONTEXT%/*}/context" ] || return 1
    _ccbs_census="${CONTEXT%/*}/census"
    case "$_ccbs_census" in "$_ccbs_runtime"|"$_ccbs_runtime"/*) return 1 ;; esac
    cleanup_discovery_census_private_dir "$FENCE" || return 1
    [ "$(LC_ALL=C ls -A "$FENCE" 2>/dev/null)" = owner ] || return 1
    cleanup_fence_matches || return 1
    _ccbs_context_bytes=$(wc -c < "$CONTEXT" 2>/dev/null | awk '{print $1}') || return 1
    cleanup_discovery_checksum "$CONTEXT" || return 1
    _ccbs_context_checksum=$CLEANUP_DISCOVERY_CHECKSUM
    cleanup_discovery_census_private_record "$FENCE/owner" 512 -rw------- || return 1
    _ccbs_fence_bytes=$(wc -c < "$FENCE/owner" 2>/dev/null | awk '{print $1}') || return 1
    cleanup_discovery_checksum "$FENCE/owner" || return 1
    _ccbs_fence_checksum=$CLEANUP_DISCOVERY_CHECKSUM
    _ccbs_claim_state=none
    _ccbs_claim_bytes=0
    _ccbs_claim_checksum=0
    _ccbs_claim="${CONTEXT%/*}/claim"
    if [ "$CONTEXT_MODE" = coordinated ]; then
        cleanup_claim_matches || return 1
        cleanup_discovery_census_private_record "$_ccbs_claim/consumer" 1024 -rw------- || return 1
        _ccbs_claim_state=present
        _ccbs_claim_bytes=$(wc -c < "$_ccbs_claim/consumer" 2>/dev/null | awk '{print $1}') || return 1
        cleanup_discovery_checksum "$_ccbs_claim/consumer" || return 1
        _ccbs_claim_checksum=$CLEANUP_DISCOVERY_CHECKSUM
    else
        [ ! -e "$_ccbs_claim" ] && [ ! -L "$_ccbs_claim" ] || return 1
    fi
    _ccbs_worker_pid=${CLEANUP_CENSUS_EXPECTED_WORKER_PID:-$$}
    _ccbs_worker_start=${CLEANUP_CENSUS_EXPECTED_WORKER_START:-}
    if [ -z "$_ccbs_worker_start" ]; then
        _ccbs_worker_start=$(cleanup_start "$_ccbs_worker_pid") || return 1
    fi
    cleanup_discovery_uint "$_ccbs_worker_pid" &&
        cleanup_discovery_uint "$_ccbs_worker_start" || return 1
    CLEANUP_CENSUS_CONTEXT_BYTES=$_ccbs_context_bytes
    CLEANUP_CENSUS_CONTEXT_CHECKSUM=$_ccbs_context_checksum
    CLEANUP_CENSUS_FENCE=$_ccbs_fence
    CLEANUP_CENSUS_RUNTIME_ROOT=$_ccbs_runtime
    CLEANUP_CENSUS_FENCE_PID=$OWNER_PID
    CLEANUP_CENSUS_FENCE_START=$OWNER_START
    CLEANUP_CENSUS_FENCE_NONCE=$OWNER_NONCE
    CLEANUP_CENSUS_FENCE_BYTES=$_ccbs_fence_bytes
    CLEANUP_CENSUS_FENCE_CHECKSUM=$_ccbs_fence_checksum
    CLEANUP_CENSUS_MODE=$CONTEXT_MODE
    CLEANUP_CENSUS_CLAIM_STATE=$_ccbs_claim_state
    CLEANUP_CENSUS_CLAIM_BYTES=$_ccbs_claim_bytes
    CLEANUP_CENSUS_CLAIM_CHECKSUM=$_ccbs_claim_checksum
    CLEANUP_CENSUS_WORKER_PID=$_ccbs_worker_pid
    CLEANUP_CENSUS_WORKER_START=$_ccbs_worker_start
    CLEANUP_CENSUS_BINDING="$_ccbs_context|$_ccbs_run|$_ccbs_fence|$_ccbs_runtime|$_ccbs_context_bytes|$_ccbs_context_checksum|$OWNER_PID|$OWNER_START|$OWNER_NONCE|$_ccbs_fence_bytes|$_ccbs_fence_checksum|$CONTEXT_MODE|$MAINTENANCE_NONCE|$_ccbs_claim_state|$_ccbs_claim_bytes|$_ccbs_claim_checksum|$_ccbs_worker_pid|$_ccbs_worker_start"
    return 0
}

cleanup_discovery_census_private_file() {
    _ccpf_file=${1:-}
    _ccpf_mode=${2:--rw-------}
    [ ! -L "$_ccpf_file" ] && [ -f "$_ccpf_file" ] && [ -r "$_ccpf_file" ] || return 1
    cleanup_private_valid "${_ccpf_file%/*}" || return 1
    [ "$(cleanup_mode "$_ccpf_file")" = "$_ccpf_mode" ] || return 1
    _ccpf_uid=$(cleanup_current_uid) || return 1
    [ "$(ls -ldn "$_ccpf_file" 2>/dev/null | awk 'NR==1 {print $3}')" = "$_ccpf_uid" ]
}

cleanup_discovery_census_readback() {
    _ccrb_file=${1:-}
    _ccrb_expected=${2:-}
    cleanup_discovery_census_private_file "$_ccrb_file" -rw------- || return 1
    _ccrb_size=$(wc -c < "$_ccrb_file" 2>/dev/null | awk '{print $1}') || return 1
    case "$_ccrb_size" in ''|*[!0-9]*) return 1 ;; esac
    [ "$_ccrb_size" -gt 0 ] && [ "$_ccrb_size" -le 1048576 ] || return 1
    cleanup_discovery_printable_file "$_ccrb_file" || return 1
    CLEANUP_CENSUS_READBACK=$(cat "$_ccrb_file" 2>/dev/null) || return 1
    [ "$(printf '%s\n' "$CLEANUP_CENSUS_READBACK" | wc -c | awk '{print $1}')" = "$_ccrb_size" ] || return 1
    [ -z "$_ccrb_expected" ] || [ "$CLEANUP_CENSUS_READBACK" = "$_ccrb_expected" ] || return 1
    return 0
}

cleanup_discovery_census_parse() {
    _ccp_file=${1:-}
    _ccp_result=$(LC_ALL=C awk -F'[|]' \
      -v er="$RUN" -v ec="$CLEANUP_CENSUS_CONTEXT_BYTES" -v eh="$CLEANUP_CENSUS_CONTEXT_CHECKSUM" \
      -v ef="$FENCE" -v ep="$CLEANUP_CENSUS_FENCE_PID" -v es="$CLEANUP_CENSUS_FENCE_START" \
      -v en="$CLEANUP_CENSUS_FENCE_NONCE" -v efb="$CLEANUP_CENSUS_FENCE_BYTES" -v efh="$CLEANUP_CENSUS_FENCE_CHECKSUM" \
      -v em="$CLEANUP_CENSUS_MODE" -v emn="$MAINTENANCE_NONCE" -v ecs="$CLEANUP_CENSUS_CLAIM_STATE" \
      -v ecb="$CLEANUP_CENSUS_CLAIM_BYTES" -v ech="$CLEANUP_CENSUS_CLAIM_CHECKSUM" \
      -v ew="$CLEANUP_CENSUS_WORKER_PID" -v ews="$CLEANUP_CENSUS_WORKER_START" \
      -v ert="$CLEANUP_CENSUS_RUNTIME_ROOT" '
      function raise(level) { if(level=="BLOCKING") overall=2; else if(level=="BUSY" && overall<1) overall=1 }
      function positive(s) { return s ~ /^[1-9][0-9]*$/ }
      function token(s) { return s ~ /^[A-Za-z0-9._-]+$/ && length(s)<=160 }
      function nonce(s) { return s ~ /^[A-Za-z0-9._:-]+$/ && length(s)<=160 }
      function process_binding(family, role, source) {
        if(family=="authority")
          return (role=="cleaner_worker" && source=="cleaner_worker_current") ||
                 (role=="fence_owner" && source=="authenticated_fence_owner") ||
                 (role=="standalone_supervisor" && source=="private_supervisor_record") ||
                 (role=="coordinated_wrapper" && source=="authenticated_coordinated_wrapper")
        if(family=="maintenance")
          return (role=="maintenance_owner" || role=="borrowed_m_owner") && source=="pre_entry_maintenance_owner"
        if(family=="runtime_locks")
          return ((role=="runtime_lock_owner" && source~/^runtime_lock_/) ||
                  ((role=="maintenance_owner" || role=="borrowed_m_owner") && source=="runtime_lock_mervlan_maintenance.lock") ||
                  (role=="quarantined_owner" && source~/^quarantine_/))
        if(family=="ssh_trust") return role=="ssh_trust_lock_owner" && source=="ssh_trust_state_lock"
        if(family=="observation")
          return (role=="observation_lock_owner" && source~/^observation_(request|worker).lock$/) ||
                 (role=="quarantined_observation_owner" && source~/^observation_quarantine_/)
        if(family=="continuations") return role=="continuation_child" && source~/^lease_/
        if(family=="dhcp") return role=="dhcp_state_lock_owner" && source=="dhcp_state_lock"
        if(family=="node_jobs")
          return (role=="node_job_owner" && source~/^node_job_[A-Za-z0-9._-]+_result$/) ||
                 (role=="node_job_wrapper" && source~/^node_job_[A-Za-z0-9._-]+_wrapper$/) ||
                 (role=="node_job_child" && source~/^node_job_[A-Za-z0-9._-]+_child$/)
        if(family=="node_runs") return (role=="node_run_worker" || role=="node_run_manager") && source~/^node_run_/
        return 0
      }
      function header(n,key,values, p) {
        p=index($0,"=")
        if(p<2 || substr($0,1,p-1)!=key[n] || substr($0,p+1)=="") { bad=1; return }
        values[n]=substr($0,p+1)
      }
      function hash_line(s, i, value) {
        for(i=1;i<=length(s);i++) {
          value=index(printable,substr(s,i,1))
          if(value==0) bad=1
          hash=(hash*131+value)%2147483629
        }
        hash=(hash*131+10)%2147483629
      }
      BEGIN {
        for(j=32;j<=126;j++) printable=printable sprintf("%c",j)
        split("census run context_bytes context_checksum fence runtime_root fence_pid fence_start fence_nonce fence_owner_bytes fence_owner_checksum mode claim_state claim_bytes claim_checksum worker_pid worker_start result",hkey," ")
        split("authority runtime_root maintenance runtime_locks ssh_trust observation continuations node_jobs node_runs dhcp reconciliation update workspaces transaction_evidence",families," ")
        for(i in families) required_family[families[i]]=1
        overall=0; hash=0; runtime_path_count=0; lock_path_count=0
      }
      {
        total=NR
        if(NR==1) previous=$0
        else if(NR==2) { before=previous; previous=$0 }
        else { hash_line(before); before=previous; previous=$0 }
        if(NR<=18) { header(NR,hkey,head); next }
        if(substr($0,1,10)=="row_count=") {
          footer_at=NR
          count_text=substr($0,11)
          if(count_text!="0" && !positive(count_text)) bad=1
          declared=count_text+0
          next
        }
        if(substr($0,1,9)=="checksum=") {
          if(NR!=footer_at+1 || footer_at==0) bad=1
          check_text=substr($0,10)
          if(check_text!~/^[0-9]+$/) bad=1
          expected_checksum=check_text
          next
        }
        if($0=="complete=phase6-private-census-v2") {
          if(NR!=footer_at+2 || footer_at==0) bad=1
          complete=1
          next
        }
        if(footer_at>0) { bad=1; next }
        rows++
        if($1=="family") {
          if(NF!=3 || !($2 in required_family) || seen_family[$2]++ || $3!~/^(IDLE|BUSY|BLOCKING)$/) { bad=1; next }
          family_state[$2]=$3
          raise($3)
          next
        }
        if($1=="state") {
          if(NF!=4 || !($2 in required_family) || !token($3) || $4=="") { bad=1; next }
          if($2=="runtime_root" && $3=="runtime_root") {
            runtime_path_count++
            runtime_path_state=$4
            if($4!~/^(present|absent|unknown)$/) bad=1
          }
          if($2=="runtime_locks" && $3=="lock_root") {
            lock_path_count++
            lock_path_state=$4
            if($4!~/^(present|absent|unknown)$/) bad=1
          }
          if($2=="maintenance" && $3=="pre_entry_maintenance_owner") {
            if(head[12]=="coordinated") {
              borrowed_state_count++
              if($4!="live") bad=1
            }
          }
          if($2=="maintenance" && $3=="pre_entry_owner_record_bytes") {
            borrowed_bytes_count++
            if(!positive($4) || $4+0>512) bad=1
          }
          if($2=="maintenance" && $3=="pre_entry_owner_record_checksum") {
            borrowed_checksum_count++
            if($4!~/^[0-9]+$/) bad=1
          }
          if($4=="unknown" || $4=="malformed" || $4=="incomplete" || $4=="unavailable") raise("BLOCKING")
          else if($4=="active" || $4=="pending") raise("BUSY")
          else if($4=="live") {
            if(!((head[12]=="coordinated" && $2=="maintenance" && $3=="pre_entry_maintenance_owner") ||
                 (head[12]=="coordinated" && $2=="runtime_locks" && $3=="runtime_lock_mervlan_maintenance.lock"))) raise("BUSY")
          } else if($4!~/^(absent|dead|reused|completed|terminal|present|none|[0-9]+)$/) bad=1
          next
        }
        if($1=="finding") {
          if(NF!=4 || !($2 in required_family) || !token($3) || $4!~/^(BUSY|BLOCKING)$/) { bad=1; next }
          raise($4)
          next
        }
        if($1=="relation") {
          if(!($2 in required_family) || !token($3) || seen_relation[$2 SUBSEP $3]++) { bad=1; next }
          if($2=="continuations") {
            if(NF!=13 || $3!~/^lease_[A-Za-z0-9._-]+$/ || !token($4) || !token($5) ||
               $6!~/^(action|maintenance|runtime)$/ || $7!~/^\/[A-Za-z0-9_.\/-]+$/ ||
               !positive($8) || !positive($9) || !nonce($10) ||
               !(($11=="none" && $12=="none") || (positive($11) && positive($12))) ||
               $13!~/^(pending|active|terminal)$/) bad=1
          } else if($2=="node_jobs") {
            if(NF!=11 || $3!~/^node_job_[A-Za-z0-9._-]+_result$/ || $4!~/^(ok|failed|timeout)$/ ||
               !positive($5) || !positive($6) || !nonce($7) || !positive($8) || !positive($9) ||
               !(($10=="none" && $11=="none") || (positive($10) && positive($11)))) bad=1
          } else if($2=="node_runs") {
            if($3~/^node_run_[0-9]+-[0-9]+_node_[1-9][0-9]*_pending$/) {
              if(NF!=9 || $4!="pending" || !positive($5) || !positive($6) || !nonce($7) ||
                 !(($8=="none" && $9=="none") || (positive($8) && positive($9)))) bad=1
            } else if($3~/^node_run_[0-9]+-[0-9]+_node_[1-9][0-9]*_status$/) {
              if(NF!=10 || $4!~/^(pending|started|complete|failed)$/ ||
                 !(($5=="none" && $6=="none") || (positive($5) && positive($6))) ||
                 !(($7=="none" && $8=="none") || (positive($7) && positive($8))) ||
                 !(($9=="none" && $10=="none") || (positive($9) && positive($10)))) bad=1
            } else bad=1
          } else bad=1
          next
        }
        if($1=="process") {
          if(NF!=9 || !($2 in required_family) || !token($3) || !token($4) || !positive($5) || !positive($6) ||
             !($7=="none" || nonce($7)) || $8!~/^(live|dead|reused|unknown)$/) { bad=1; next }
          if($3!~/^(cleaner_worker|fence_owner|standalone_supervisor|coordinated_wrapper|borrowed_m_owner|maintenance_owner|runtime_lock_owner|quarantined_owner|ssh_trust_lock_owner|observation_lock_owner|quarantined_observation_owner|continuation_child|dhcp_state_lock_owner|node_job_owner|node_job_wrapper|node_job_child|node_run_worker|node_run_manager)$/) { bad=1; next }
          if(!process_binding($2,$3,$4)) { bad=1; next }
          proc_key=$2 SUBSEP $3 SUBSEP $4 SUBSEP $5 SUBSEP $6 SUBSEP $7
          if(seen_process[proc_key]++) bad=1
          is_expected=($3=="cleaner_worker" || $3=="fence_owner" || $3=="standalone_supervisor" || $3=="coordinated_wrapper" || $3=="borrowed_m_owner")
          if($8=="live") {
            want_terminality=is_expected ? "expected-live" : "active"
            if(!is_expected) raise("BUSY")
          } else if($8=="dead" || $8=="reused") want_terminality="proven-terminal"
          else { want_terminality="unknown"; raise("BLOCKING") }
          if($9!=want_terminality) bad=1
          if($3=="cleaner_worker") {
            cleaner_count++
            if($2!="authority" || $4!="cleaner_worker_current" || $5!=head[16] || $6!=head[17] || $7!="none" || $8!="live" || $9!="expected-live") bad=1
          }
          if($3=="fence_owner") {
            fence_count++
            if($2!="authority" || $4!="authenticated_fence_owner" || $5!=head[7] || $6!=head[8] || $7!=head[9] || $8!="live" || $9!="expected-live") bad=1
          }
          if($3=="standalone_supervisor") {
            supervisor_count++
            if(head[12]!="standalone" || $2!="authority" || $4!="private_supervisor_record" || $5!=head[7] || $6!=head[8] || $7!=head[9] || $8!="live" || $9!="expected-live") bad=1
          }
          if($3=="coordinated_wrapper") {
            wrapper_count++
            if(head[12]!="coordinated" || $2!="authority" || $4!="authenticated_coordinated_wrapper" || $5!=head[7] || $6!=head[8] || $7!=head[9] || $8!="live" || $9!="expected-live") bad=1
          }
          if($3=="borrowed_m_owner") {
            borrowed_count++
            if(head[12]!="coordinated" || $5!=head[7] || $6!=head[8] || !nonce(emn) || $7!=emn || $8!="live" || $9!="expected-live") bad=1
            if($2=="maintenance" && $4=="pre_entry_maintenance_owner") borrowed_pre_count++
          }
          next
        }
        bad=1
      }
      END {
        if(total<21 || footer_at==0 || NR!=footer_at+2 || !complete) bad=1
        if(head[1]!="phase6-private-census-v2" || head[2]!=er || head[3]!=ec || head[4]!=eh || head[5]!=ef || head[6]!=ert ||
           head[7]!=ep || head[8]!=es || head[9]!=en || head[10]!=efb || head[11]!=efh || head[12]!=em ||
           head[13]!=ecs || head[14]!=ecb || head[15]!=ech || head[16]!=ew || head[17]!=ews) bad=1
        if(!positive(head[3]) || head[3]+0>1048576 || head[4]!~/^[0-9]+$/ || !positive(head[7]) || !positive(head[8]) ||
           !positive(head[10]) || head[11]!~/^[0-9]+$/ || !positive(head[16]) || !positive(head[17])) bad=1
        if(head[12]!~/^(standalone|coordinated)$/ || head[13]!~/^(none|present)$/ ||
           head[14]!~/^[0-9]+$/ || head[15]!~/^[0-9]+$/) bad=1
        if(head[13]=="none" && (head[14]!="0" || head[15]!="0")) bad=1
        if(head[13]=="present" && (!positive(head[14]) || head[15]!~/^[0-9]+$/)) bad=1
        if(head[18]!~/^(IDLE|BUSY|BLOCKING)$/) bad=1
        for(f in required_family) if(seen_family[f]!=1) bad=1
        if(rows!=declared || declared>4096) bad=1
        if(cleaner_count!=1 || fence_count!=1 || runtime_path_count!=1 || lock_path_count!=1) bad=1
        if(head[12]=="standalone" && (supervisor_count!=1 || wrapper_count!=0 || borrowed_count!=0)) bad=1
        if(head[12]=="coordinated" && (wrapper_count!=1 || supervisor_count!=0 || borrowed_count<1 || borrowed_pre_count!=1 || head[13]!="present" || borrowed_state_count!=1 || borrowed_bytes_count!=1 || borrowed_checksum_count!=1)) bad=1
        actual=overall==2 ? "BLOCKING" : overall==1 ? "BUSY" : "IDLE"
        if(head[18]!=actual) bad=1
        if(expected_checksum!=hash) bad=1
        if(bad) exit 2
        print actual
      }
    ' "$_ccp_file" 2>/dev/null) || return 1
    case "$_ccp_result" in IDLE|BUSY|BLOCKING) CLEANUP_CENSUS_PARSED_RESULT=$_ccp_result ;; *) return 1 ;; esac
}

cleanup_discovery_census_path_state_read() {
    _ccpsr_file=${1:-}
    _ccpsr_family=${2:-}
    _ccpsr_source=${3:-}
    _ccpsr_value=$(LC_ALL=C awk -F'|' -v family="$_ccpsr_family" -v source="$_ccpsr_source" '
      $1=="state" && $2==family && $3==source { value=$4; count++ }
      END { if(count!=1) exit 1; print value }
    ' "$_ccpsr_file" 2>/dev/null) || return 1
    case "$_ccpsr_value" in present|absent) ;; *) return 1 ;; esac
    CLEANUP_CENSUS_PATH_STATE_EXPECTED=$_ccpsr_value
    return 0
}

# Keep the runtime and locks ancestors at the state authenticated in the
# original census. A missing M row cannot authorize a newly materialized
# runtime or locks directory during the admission window.
cleanup_discovery_census_paths_recheck() {
    _ccpr_file=${1:-${CLEANUP_CENSUS_PATH:-}}
    _ccpr_runtime=${CLEANUP_CENSUS_RUNTIME_ROOT:-${CLEANUP_DISCOVERY_RUNTIME_ROOT:-/tmp/mervlan_tmp}}
    cleanup_discovery_census_path_state_read "$_ccpr_file" runtime_root runtime_root || return 1
    _ccpr_runtime_expected=$CLEANUP_CENSUS_PATH_STATE_EXPECTED
    cleanup_discovery_path_state "$_ccpr_runtime" || return 1
    [ "$CLEANUP_DISCOVERY_PATH_STATE" = "$_ccpr_runtime_expected" ] || return 1
    [ "$_ccpr_runtime_expected" != present ] || [ -d "$_ccpr_runtime" ] || return 1

    cleanup_discovery_census_path_state_read "$_ccpr_file" runtime_locks lock_root || return 1
    _ccpr_locks_expected=$CLEANUP_CENSUS_PATH_STATE_EXPECTED
    cleanup_discovery_path_state "$_ccpr_runtime/locks" || return 1
    [ "$CLEANUP_DISCOVERY_PATH_STATE" = "$_ccpr_locks_expected" ] || return 1
    [ "$_ccpr_locks_expected" != present ] || [ -d "$_ccpr_runtime/locks" ] || return 1
    if [ "${CLEANUP_CENSUS_MODE:-standalone}" = coordinated ]; then
        [ "$_ccpr_runtime_expected" = present ] && [ "$_ccpr_locks_expected" = present ] || return 1
    fi
    return 0
}

cleanup_discovery_census_m_proof() {
    _ccmp_file=${1:-}
    _ccmp_values=$(LC_ALL=C awk -F'[|]' '
      $1=="state" && $2=="maintenance" && $3=="pre_entry_maintenance_owner" { mstate=$4; mcount++ }
      $1=="state" && $2=="maintenance" && $3=="pre_entry_owner_record_bytes" { bytes=$4; bytes_count++ }
      $1=="state" && $2=="maintenance" && $3=="pre_entry_owner_record_checksum" { checksum=$4; checksum_count++ }
      $1=="process" && $2=="maintenance" && $4=="pre_entry_maintenance_owner" {
        role=$3; pid=$5; start=$6; nonce=$7; pstate=$8; terminality=$9; process_count++
      }
      END {
        if(mcount!=1) exit 2
        if(mstate=="absent") {
          if(process_count || bytes_count || checksum_count) exit 2
          print "absent|0|0|none|none|none|none|none"
        } else if(mstate=="dead" || mstate=="reused") {
          if(process_count!=1 || bytes_count!=1 || checksum_count!=1 ||
             role!="maintenance_owner" || pstate!=mstate || terminality!="proven-terminal" ||
             pid!~/^[1-9][0-9]*$/ || start!~/^[1-9][0-9]*$/ || nonce!~/^(none|[A-Za-z0-9._:-]+)$/ ||
             bytes!~/^[1-9][0-9]*$/ || checksum!~/^[0-9]+$/) exit 2
          print mstate "|" bytes "|" checksum "|" pid "|" start "|" nonce "|" pstate "|" role
        } else if(mstate=="live") {
          if(process_count!=1 || bytes_count!=1 || checksum_count!=1 ||
             role!="borrowed_m_owner" || pstate!="live" || terminality!="expected-live" ||
             pid!~/^[1-9][0-9]*$/ || start!~/^[1-9][0-9]*$/ || nonce!~/^[A-Za-z0-9._:-]+$/ ||
             bytes!~/^[1-9][0-9]*$/ || checksum!~/^[0-9]+$/) exit 2
          print mstate "|" bytes "|" checksum "|" pid "|" start "|" nonce "|" pstate "|" role
        } else exit 2
      }
    ' "$_ccmp_file" 2>/dev/null) || return 1
    IFS='|' read -r CLEANUP_CENSUS_M_STATE CLEANUP_CENSUS_M_BYTES \
        CLEANUP_CENSUS_M_CHECKSUM CLEANUP_CENSUS_M_PID CLEANUP_CENSUS_M_START \
        CLEANUP_CENSUS_M_NONCE CLEANUP_CENSUS_M_PROCESS_STATE CLEANUP_CENSUS_M_ROLE <<EOF_CENSUS_M
$_ccmp_values
EOF_CENSUS_M
    [ -n "$CLEANUP_CENSUS_M_STATE" ] || return 1
    if [ "${CLEANUP_CENSUS_MODE:-}" = coordinated ] &&
       [ "$CLEANUP_CENSUS_M_STATE" = live ]; then
        [ "$CLEANUP_CENSUS_M_NONCE" = "${MAINTENANCE_NONCE:-}" ] || return 1
    fi
    return 0
}

cleanup_discovery_census_recheck_admission_m() {
    _ccram_file=${1:-${CLEANUP_CENSUS_PATH:-}}
    cleanup_discovery_census_m_proof "$_ccram_file" || return 1
    cleanup_discovery_census_paths_recheck "$_ccram_file" || return 1
    _ccram_runtime=${CLEANUP_CENSUS_RUNTIME_ROOT:-${CLEANUP_DISCOVERY_RUNTIME_ROOT:-/tmp/mervlan_tmp}}
    _ccram_dir="$_ccram_runtime/locks/mervlan_maintenance.lock"
    _ccram_owner="$_ccram_dir/owner"
    CLEANUP_CENSUS_CAPTURE=0
    cleanup_discovery_owner_state "$_ccram_dir" "${CLEANUP_DISCOVERY_PROC_ROOT:-/proc}" \
        maintenance_owner pre_entry_maintenance_owner || {
            return 1
        }
    _ccram_state=$CLEANUP_DISCOVERY_OWNER_STATE
    _ccram_pid=${CLEANUP_DISCOVERY_OWNER_PID:-none}
    _ccram_start=${CLEANUP_DISCOVERY_OWNER_START:-none}
    _ccram_nonce=${CLEANUP_DISCOVERY_OWNER_NONCE:-none}
    if [ "$CLEANUP_CENSUS_MODE" = coordinated ]; then
        [ "$_ccram_state" = live ] && [ "$_ccram_pid" = "$OWNER_PID" ] &&
            [ "$_ccram_start" = "$OWNER_START" ] &&
            [ "$_ccram_nonce" = "$MAINTENANCE_NONCE" ] &&
            [ "$_ccram_nonce" = "$CLEANUP_CENSUS_M_NONCE" ] || {
                return 1
            }
    else
        case "$CLEANUP_CENSUS_M_STATE:$_ccram_state" in
            absent:absent|dead:dead|dead:reused|reused:dead|reused:reused) ;;
            *) return 1 ;;
        esac
        if [ "$CLEANUP_CENSUS_M_STATE" != absent ]; then
                [ "$_ccram_pid" = "$CLEANUP_CENSUS_M_PID" ] &&
                [ "$_ccram_start" = "$CLEANUP_CENSUS_M_START" ] &&
                [ "$_ccram_nonce" = "$CLEANUP_CENSUS_M_NONCE" ] || {
                    return 1
                }
        else
            cleanup_discovery_path_state "$_ccram_dir" || return 1
            [ "$CLEANUP_DISCOVERY_PATH_STATE" = absent ] || return 1
            cleanup_discovery_census_paths_recheck "$_ccram_file" || return 1
        fi
    fi
    if [ "$CLEANUP_CENSUS_M_STATE" != absent ]; then
        cleanup_discovery_record "$_ccram_owner" 512 || {
            return 1
        }
        _ccram_bytes=$(wc -c < "$_ccram_owner" 2>/dev/null | awk '{print $1}') || {
            return 1
        }
        cleanup_discovery_checksum "$_ccram_owner" || {
            return 1
        }
        [ "$_ccram_bytes" = "$CLEANUP_CENSUS_M_BYTES" ] &&
            [ "$CLEANUP_DISCOVERY_CHECKSUM" = "$CLEANUP_CENSUS_M_CHECKSUM" ] || {
                return 1
            }
    fi
    return 0
}

# P2-C1 private census validation and publication helpers.
cleanup_discovery_census_private_dir() {
    _ccpd_dir=${1:-}
    [ -d "$_ccpd_dir" ] && [ ! -L "$_ccpd_dir" ] || return 1
    cleanup_chain "$_ccpd_dir" || return 1
    [ "$(cleanup_mode "$_ccpd_dir")" = drwx------ ] || return 1
    _ccpd_uid=$(cleanup_current_uid) || return 1
    [ "$(ls -ldn "$_ccpd_dir" 2>/dev/null | awk 'NR==1 {print $3}')" = "$_ccpd_uid" ]
}

cleanup_discovery_census_validate_content() {
    _ccv_file=${1:-}
    _ccv_context=${2:-${CONTEXT:-}}
    _ccv_run=${3:-${RUN:-}}
    _ccv_fence=${4:-${FENCE:-}}
    _ccv_runtime=${5:-/tmp/mervlan_tmp}
    _ccv_stage=${6:-pre}
    CLEANUP_CENSUS_CONTENT_VALID=0
    CLEANUP_CENSUS_AUTHORITY_VALID=0
    CLEANUP_CENSUS_ORIGINAL_INVENTORY_VALID=0
    CLEANUP_CENSUS_RESULT=BLOCKING
    case "$_ccv_stage" in pre|post-runtime-removed) ;; *) return 1 ;; esac
    cleanup_discovery_census_binding_snapshot "$_ccv_context" "$_ccv_run" "$_ccv_fence" "$_ccv_runtime" || return 1
    _ccv_binding=$CLEANUP_CENSUS_BINDING
    [ "${_ccv_file%/*}" = "${CONTEXT%/*}" ] || return 1
    case "${_ccv_file##*/}" in census|.census.tmp."$RUN".*) ;; *) return 1 ;; esac
    cleanup_discovery_census_private_file "$_ccv_file" -rw------- || return 1
    _ccv_size=$(wc -c < "$_ccv_file" 2>/dev/null | awk '{print $1}') || return 1
    case "$_ccv_size" in ''|*[!0-9]*) return 1 ;; esac
    [ "$_ccv_size" -gt 0 ] && [ "$_ccv_size" -le 1048576 ] || return 1
    cleanup_discovery_record "$_ccv_file" 1048576 -rw------- || return 1
    cleanup_discovery_census_readback "$_ccv_file" || return 1
    cleanup_discovery_census_parse "$_ccv_file" || return 1
    [ "$CLEANUP_CENSUS_BINDING" = "$_ccv_binding" ] || return 1
    CLEANUP_CENSUS_AUTHORITY_VALID=1
    if [ "$_ccv_stage" = post-runtime-removed ]; then
        [ "$CLEANUP_CENSUS_PARSED_RESULT" = IDLE ] || return 1
        cleanup_discovery_path_state "$_ccv_runtime" || return 1
        [ "$CLEANUP_DISCOVERY_PATH_STATE" = absent ] || return 1
        cleanup_discovery_census_m_proof "$_ccv_file" || return 1
        case "$CLEANUP_CENSUS_MODE:$CLEANUP_CENSUS_M_STATE" in
            coordinated:live)
                [ "$CLEANUP_CENSUS_M_ROLE" = borrowed_m_owner ] || return 1
                CLEANUP_CENSUS_M_TRANSITION=authenticated-pre-entry-owner-to-runtime-absent
                ;;
            standalone:absent|standalone:dead|standalone:reused)
                [ "$CLEANUP_CENSUS_M_ROLE" = none ] || [ "$CLEANUP_CENSUS_M_ROLE" = maintenance_owner ] || return 1
                CLEANUP_CENSUS_M_TRANSITION=authenticated-standalone-nonlive-m-to-runtime-absent
                ;;
            *) return 1 ;;
        esac
    else
        case "$CLEANUP_CENSUS_MODE" in
            coordinated) CLEANUP_CENSUS_M_TRANSITION=authenticated-pre-entry-owner-live-at-pre-entry ;;
            standalone) CLEANUP_CENSUS_M_TRANSITION=not-applicable ;;
        esac
    fi
    CLEANUP_CENSUS_CONTENT_VALID=1
    CLEANUP_CENSUS_RESULT=$CLEANUP_CENSUS_PARSED_RESULT
    return 0
}

# Internal grammar/checksum validity and current authority do not authenticate
# a later replacement inventory. This validator additionally compares the
# full canonical readback with the worker's immutable post-publication proof.
cleanup_discovery_census_validate_original() {
    _ccvo_file=${1:-}
    _ccvo_context=${2:-${CONTEXT:-}}
    _ccvo_run=${3:-${RUN:-}}
    _ccvo_fence=${4:-${FENCE:-}}
    _ccvo_runtime=${5:-/tmp/mervlan_tmp}
    _ccvo_stage=${6:-pre}
    CLEANUP_CENSUS_ORIGINAL_INVENTORY_VALID=0
    cleanup_discovery_census_validate_content "$_ccvo_file" "$_ccvo_context" \
        "$_ccvo_run" "$_ccvo_fence" "$_ccvo_runtime" "$_ccvo_stage" || {
        CLEANUP_CENSUS_RESULT=BLOCKING
        return 1
    }
    [ "${CLEANUP_CENSUS_PUBLICATION_PROOF+x}" = x ] &&
        [ -n "$CLEANUP_CENSUS_PUBLICATION_PROOF" ] || {
            CLEANUP_CENSUS_RESULT=BLOCKING
            return 1
        }
    cleanup_discovery_census_readback "$_ccvo_file" || {
        CLEANUP_CENSUS_RESULT=BLOCKING
        return 1
    }
    [ "$CLEANUP_CENSUS_READBACK" = "$CLEANUP_CENSUS_PUBLICATION_PROOF" ] || {
        CLEANUP_CENSUS_RESULT=BLOCKING
        return 1
    }
    CLEANUP_CENSUS_ORIGINAL_INVENTORY_VALID=1
    CLEANUP_CENSUS_RESULT=$CLEANUP_CENSUS_PARSED_RESULT
    return 0
}

cleanup_discovery_census_validate() {
    cleanup_discovery_census_validate_original "$@"
}

cleanup_discovery_census_temp_create() {
    _cctc_file=${1:-}
    (umask 077; set -C; : > "$_cctc_file") 2>/dev/null
}

cleanup_discovery_census_write() {
    _ccw_file=${1:-}
    _ccw_content=${2:-}
    printf '%s\n' "$_ccw_content" > "$_ccw_file"
}

cleanup_discovery_census_append_footer() {
    _ccaf_file=${1:-}
    _ccaf_checksum=${2:-}
    case "$_ccaf_checksum" in ''|*[!0-9]*) return 1 ;; esac
    printf 'checksum=%s\ncomplete=phase6-private-census-v2\n' "$_ccaf_checksum" >> "$_ccaf_file"
}

cleanup_discovery_census_chmod() {
    chmod 600 "${1:-}"
}

cleanup_discovery_census_rename() {
    _ccrn_source=${1:-}
    _ccrn_target=${2:-}
    [ ! -e "$_ccrn_target" ] && [ ! -L "$_ccrn_target" ] || return 1
    mv "$_ccrn_source" "$_ccrn_target"
}

cleanup_discovery_census_publish_lock() {
    _ccpl_target=${1:-}
    _ccpl_dir=${_ccpl_target%/*}
    _ccpl_lock="$_ccpl_dir/.census.publish.lock"
    cleanup_private_valid "$_ccpl_dir" || return 1
    [ ! -e "$_ccpl_lock" ] && [ ! -L "$_ccpl_lock" ] || return 1
    (umask 077; mkdir "$_ccpl_lock") 2>/dev/null || return 1
    cleanup_discovery_census_private_dir "$_ccpl_lock" || {
        rmdir "$_ccpl_lock" 2>/dev/null || :
        return 1
    }
    CLEANUP_CENSUS_PUBLISH_LOCK=$_ccpl_lock
}

cleanup_discovery_census_publish_unlock() {
    _ccpu_lock=${1:-}
    case "${_ccpu_lock##*/}" in .census.publish.lock) ;; *) return 1 ;; esac
    cleanup_discovery_census_private_dir "$_ccpu_lock" || return 1
    [ -z "$(LC_ALL=C ls -A "$_ccpu_lock" 2>/dev/null)" ] || return 1
    rmdir "$_ccpu_lock"
}

cleanup_discovery_census_publish() {
    _ccpub_tmp=${1:-}
    _ccpub_final=${2:-}
    _ccpub_context=${3:-}
    _ccpub_run=${4:-}
    _ccpub_fence=${5:-}
    _ccpub_runtime=${6:-}
    _ccpub_expected=${7:-}
    _ccpub_binding=${8:-}
    cleanup_discovery_census_publish_lock "$_ccpub_final" || {
        cleanup_discovery_census_temp_discard "$_ccpub_tmp" || :
        return 1
    }
    _ccpub_lock=$CLEANUP_CENSUS_PUBLISH_LOCK
    _ccpub_rc=0
    cleanup_discovery_census_rename "$_ccpub_tmp" "$_ccpub_final" || _ccpub_rc=1
    if [ "$_ccpub_rc" = 0 ]; then
        [ ! -e "$_ccpub_tmp" ] && [ ! -L "$_ccpub_tmp" ] || _ccpub_rc=1
        cleanup_discovery_census_readback "$_ccpub_final" "$_ccpub_expected" || _ccpub_rc=1
        cleanup_discovery_census_validate_content "$_ccpub_final" "$_ccpub_context" "$_ccpub_run" \
            "$_ccpub_fence" "$_ccpub_runtime" pre || _ccpub_rc=1
        [ "$CLEANUP_CENSUS_BINDING" = "$_ccpub_binding" ] || _ccpub_rc=1
    else
        cleanup_discovery_census_temp_discard "$_ccpub_tmp" || _ccpub_rc=1
    fi
    cleanup_discovery_census_publish_unlock "$_ccpub_lock" || _ccpub_rc=1
    [ "$_ccpub_rc" = 0 ] || return 1
    [ "${CLEANUP_CENSUS_PUBLICATION_PROOF+x}" != x ] || return 1
    CLEANUP_CENSUS_PUBLICATION_PROOF=$_ccpub_expected
    readonly CLEANUP_CENSUS_PUBLICATION_PROOF || return 1
    cleanup_discovery_census_validate "$_ccpub_final" "$_ccpub_context" "$_ccpub_run" \
        "$_ccpub_fence" "$_ccpub_runtime" pre || return 1
    [ "$CLEANUP_CENSUS_BINDING" = "$_ccpub_binding" ] || return 1
    CLEANUP_CENSUS_PATH=$_ccpub_final
    CLEANUP_CENSUS_RESULT=$CLEANUP_CENSUS_PARSED_RESULT
    return 0
}

cleanup_discovery_census_recheck_borrowed_m() {
    [ "${CONTEXT_MODE:-}" = coordinated ] || return 0
    cleanup_token "${MAINTENANCE_NONCE:-}" || return 1
    _ccrbm_dir="${CLEANUP_DISCOVERY_RUNTIME_ROOT:-}/locks/mervlan_maintenance.lock"
    _ccrbm_owner="$_ccrbm_dir/owner"
    CLEANUP_CENSUS_CAPTURE=0
    cleanup_discovery_owner_state "$_ccrbm_dir" "${CLEANUP_DISCOVERY_PROC_ROOT:-/proc}" \
        maintenance_owner pre_entry_maintenance_owner || {
            CLEANUP_CENSUS_CAPTURE=1
            return 1
        }
    _ccrbm_state=$CLEANUP_DISCOVERY_OWNER_STATE
    _ccrbm_pid=$CLEANUP_DISCOVERY_OWNER_PID
    _ccrbm_start=$CLEANUP_DISCOVERY_OWNER_START
    _ccrbm_nonce=$CLEANUP_DISCOVERY_OWNER_NONCE
    CLEANUP_CENSUS_CAPTURE=1
    [ "$_ccrbm_state" = live ] && [ "$_ccrbm_pid" = "$OWNER_PID" ] &&
        [ "$_ccrbm_start" = "$OWNER_START" ] && [ "$_ccrbm_nonce" = "$MAINTENANCE_NONCE" ] || return 1
    cleanup_discovery_record "$_ccrbm_owner" 512 -rw------- || return 1
    _ccrbm_bytes=$(wc -c < "$_ccrbm_owner" 2>/dev/null | awk '{print $1}') || return 1
    cleanup_discovery_checksum "$_ccrbm_owner" || return 1
    [ "$_ccrbm_bytes" = "${CLEANUP_CENSUS_PRE_ENTRY_OWNER_BYTES:-}" ] &&
        [ "$CLEANUP_DISCOVERY_CHECKSUM" = "${CLEANUP_CENSUS_PRE_ENTRY_OWNER_CHECKSUM:-}" ]
}

cleanup_discovery_census_temp_discard() {
    _cctd_file=${1:-}
    case "${_cctd_file##*/}" in .census.tmp."${RUN:-}".*) ;; *) return 1 ;; esac
    [ "${_cctd_file%/*}" = "${CONTEXT%/*}" ] || return 1
    [ ! -L "$_cctd_file" ] || return 1
    [ ! -e "$_cctd_file" ] || rm -f "$_cctd_file"
}

cleanup_discovery_census_generate() {
    _ccg_context=${1:-${CONTEXT:-}}
    _ccg_run=${2:-${RUN:-}}
    _ccg_runtime=${3:-/tmp/mervlan_tmp}
    _ccg_state=${4:-/jffs/addons/mervlan_state}
    _ccg_fence=${5:-${FENCE:-}}
    _ccg_proc=${6:-/proc}
    _ccg_backup=${7:-/jffs/addons/mervlan_backups}
    _ccg_scratch=${8:-/tmp}
    [ -n "$_ccg_context" ] && [ -n "$_ccg_run" ] && [ -n "$_ccg_fence" ] || return 1
    [ "$_ccg_fence" = "${FENCE:-}" ] || return 1
    cleanup_discovery_census_binding_snapshot "$_ccg_context" "$_ccg_run" "$_ccg_fence" "$_ccg_runtime" || return 1
    _ccg_initial_binding=$CLEANUP_CENSUS_BINDING
    CLEANUP_CENSUS_ROWS=
    CLEANUP_CENSUS_ROW_COUNT=0
    CLEANUP_CENSUS_ROW_BYTES=0
    CLEANUP_CENSUS_ERROR=0
    CLEANUP_CENSUS_CAPTURE=1
    cleanup_discover_active_work "$_ccg_runtime" "$_ccg_state" "$_ccg_fence" "$_ccg_proc" "$_ccg_backup" "$_ccg_scratch"
    _ccg_discovery_rc=$?
    CLEANUP_CENSUS_CAPTURE=0
    [ "$_ccg_discovery_rc" -eq 0 ] && [ "$CLEANUP_CENSUS_ERROR" = 0 ] || return 1
    CLEANUP_CENSUS_RESULT=$CLEANUP_DISCOVERY_STATUS
    cleanup_discovery_census_recheck_borrowed_m || return 1
    cleanup_discovery_census_binding_snapshot "$_ccg_context" "$_ccg_run" "$_ccg_fence" "$_ccg_runtime" || return 1
    [ "$CLEANUP_CENSUS_BINDING" = "$_ccg_initial_binding" ] || return 1
    [ "$CLEANUP_CENSUS_ROW_COUNT" -gt 0 ] && [ "$CLEANUP_CENSUS_ROW_COUNT" -le 4096 ] || return 1
    CLEANUP_CENSUS_BODY=$( {
        printf 'census=phase6-private-census-v2\nrun=%s\ncontext_bytes=%s\ncontext_checksum=%s\nfence=%s\nruntime_root=%s\nfence_pid=%s\nfence_start=%s\nfence_nonce=%s\nfence_owner_bytes=%s\nfence_owner_checksum=%s\nmode=%s\nclaim_state=%s\nclaim_bytes=%s\nclaim_checksum=%s\nworker_pid=%s\nworker_start=%s\nresult=%s\n' \
            "$_ccg_run" "$CLEANUP_CENSUS_CONTEXT_BYTES" "$CLEANUP_CENSUS_CONTEXT_CHECKSUM" \
            "$CLEANUP_CENSUS_FENCE" "$CLEANUP_CENSUS_RUNTIME_ROOT" "$CLEANUP_CENSUS_FENCE_PID" \
            "$CLEANUP_CENSUS_FENCE_START" "$CLEANUP_CENSUS_FENCE_NONCE" "$CLEANUP_CENSUS_FENCE_BYTES" \
            "$CLEANUP_CENSUS_FENCE_CHECKSUM" "$CLEANUP_CENSUS_MODE" "$CLEANUP_CENSUS_CLAIM_STATE" \
            "$CLEANUP_CENSUS_CLAIM_BYTES" "$CLEANUP_CENSUS_CLAIM_CHECKSUM" \
            "$CLEANUP_CENSUS_WORKER_PID" "$CLEANUP_CENSUS_WORKER_START" "$CLEANUP_CENSUS_RESULT"
        printf '%s\n' "$CLEANUP_CENSUS_ROWS"
        printf 'row_count=%s\n' "$CLEANUP_CENSUS_ROW_COUNT"
    } ) || return 1
    [ "${#CLEANUP_CENSUS_BODY}" -le 1040000 ] || return 1
    _ccg_dir=${_ccg_context%/*}
    _ccg_final="$_ccg_dir/census"
    _ccg_tmp="$_ccg_dir/.census.tmp.$_ccg_run.$$"
    cleanup_private_valid "$_ccg_dir" || return 1
    [ ! -e "$_ccg_final" ] && [ ! -L "$_ccg_final" ] || return 1
    [ ! -e "$_ccg_tmp" ] && [ ! -L "$_ccg_tmp" ] || return 1
    cleanup_discovery_census_temp_create "$_ccg_tmp" || return 1
    cleanup_discovery_census_write "$_ccg_tmp" "$CLEANUP_CENSUS_BODY" || {
        cleanup_discovery_census_temp_discard "$_ccg_tmp" || :
        return 1
    }
    cleanup_discovery_census_chmod "$_ccg_tmp" || {
        cleanup_discovery_census_temp_discard "$_ccg_tmp" || :
        return 1
    }
    cleanup_discovery_census_private_file "$_ccg_tmp" -rw------- || {
        cleanup_discovery_census_temp_discard "$_ccg_tmp" || :
        return 1
    }
    cleanup_discovery_checksum "$_ccg_tmp" || {
        cleanup_discovery_census_temp_discard "$_ccg_tmp" || :
        return 1
    }
    _ccg_checksum=$CLEANUP_DISCOVERY_CHECKSUM
    cleanup_discovery_census_append_footer "$_ccg_tmp" "$_ccg_checksum" || {
        cleanup_discovery_census_temp_discard "$_ccg_tmp" || :
        return 1
    }
    cleanup_discovery_census_chmod "$_ccg_tmp" || {
        cleanup_discovery_census_temp_discard "$_ccg_tmp" || :
        return 1
    }
    _ccg_expected=$(printf '%s\nchecksum=%s\ncomplete=phase6-private-census-v2' "$CLEANUP_CENSUS_BODY" "$_ccg_checksum") || return 1
    cleanup_discovery_census_readback "$_ccg_tmp" "$_ccg_expected" || {
        cleanup_discovery_census_temp_discard "$_ccg_tmp" || :
        return 1
    }
    cleanup_discovery_census_validate_content "$_ccg_tmp" "$_ccg_context" "$_ccg_run" "$_ccg_fence" "$_ccg_runtime" pre || {
        cleanup_discovery_census_temp_discard "$_ccg_tmp" || :
        return 1
    }
    [ "$CLEANUP_CENSUS_BINDING" = "$_ccg_initial_binding" ] || {
        cleanup_discovery_census_temp_discard "$_ccg_tmp" || :
        return 1
    }
    cleanup_discovery_census_publish "$_ccg_tmp" "$_ccg_final" "$_ccg_context" \
        "$_ccg_run" "$_ccg_fence" "$_ccg_runtime" "$_ccg_expected" \
        "$_ccg_initial_binding"
}

# Interface: cleanup_discover_active_work [runtime-root state-root fence-path
# proc-root backup-root scratch-root]. Output is one stable tri-state line and
# status 0 for every completed classification. No destructive path consumes it.
cleanup_discover_active_work() {
    CLEANUP_DISCOVERY_STATUS=IDLE
    CLEANUP_DISCOVERY_REASONS=
    CLEANUP_DISCOVERY_REASON_COUNT=0
    CLEANUP_DISCOVERY_RUNTIME_ROOT=${1:-/tmp/mervlan_tmp}
    CLEANUP_DISCOVERY_STATE_ROOT=${2:-/jffs/addons/mervlan_state}
    _cdaw_fence=${3:-/tmp/.mervlan-full-uninstall.lock}
    CLEANUP_DISCOVERY_PROC_ROOT=${4:-/proc}
    _cdaw_backup=${5:-/jffs/addons/mervlan_backups}
    _cdaw_scratch=${6:-/tmp}
    CLEANUP_DISCOVERY_BACKUP_ROOT=$_cdaw_backup
    CLEANUP_DISCOVERY_SCRATCH_ROOT=$_cdaw_scratch
    CLEANUP_DISCOVERY_MAINTENANCE="$CLEANUP_DISCOVERY_RUNTIME_ROOT/locks/mervlan_maintenance.lock"
    CLEANUP_DISCOVERY_BORROWED=no
    cleanup_discovery_census_family_begin authority || :

    if [ "$_cdaw_fence" != "${FENCE:-}" ]; then
        cleanup_discovery_note BLOCKING fence-path-not-canonical
        cleanup_discovery_finish
        return 0
    fi
    if ! cleanup_discovery_record "${CONTEXT:-}" 1024 -rw-------; then
        cleanup_discovery_note BLOCKING fence-context-record-unverifiable
        cleanup_discovery_finish
        return 0
    fi
    if ! cleanup_context_read "${CONTEXT:-}" "${RUN:-}"; then
        cleanup_discovery_note BLOCKING fence-context-authentication-failed
        cleanup_discovery_finish
        return 0
    fi
    case "$CONTEXT_MODE" in
        standalone)
            if [ "$$" = "$OWNER_PID" ]; then
                :
            elif [ "$PPID" = "$OWNER_PID" ]; then
                :
            else
                cleanup_discovery_note BLOCKING standalone-fence-owner-not-parent
                cleanup_discovery_finish
                return 0
            fi
            ;;
        coordinated)
            if [ "$PPID" != "$OWNER_PID" ] || ! cleanup_claim_matches; then
                cleanup_discovery_note BLOCKING borrowed-claim-unverifiable
                cleanup_discovery_finish
                return 0
            fi
            CLEANUP_DISCOVERY_BORROWED=yes
            ;;
        *)
            cleanup_discovery_note BLOCKING cleanup-context-mode-unknown
            cleanup_discovery_finish
            return 0
            ;;
    esac

    if [ "${CLEANUP_CENSUS_CAPTURE:-0}" = 1 ]; then
        cleanup_discovery_census_authority_roles ||
            cleanup_discovery_note BLOCKING census-authority-roles-unverifiable
    fi
    cleanup_discovery_census_family_end authority || CLEANUP_CENSUS_ERROR=1

    cleanup_discovery_census_family_begin runtime_root || :
    if cleanup_discovery_path_state "$CLEANUP_DISCOVERY_RUNTIME_ROOT"; then
        CLEANUP_DISCOVERY_RUNTIME_ROOT_STATE=$CLEANUP_DISCOVERY_PATH_STATE
        case "$CLEANUP_DISCOVERY_RUNTIME_ROOT_STATE" in
            present)
                [ -d "$CLEANUP_DISCOVERY_RUNTIME_ROOT" ] &&
                    [ ! -L "$CLEANUP_DISCOVERY_RUNTIME_ROOT" ] || {
                        CLEANUP_DISCOVERY_RUNTIME_ROOT_STATE=unknown
                        cleanup_discovery_note BLOCKING runtime-root-obstructed
                    }
                ;;
            absent)
                if [ "$CLEANUP_DISCOVERY_BORROWED" = yes ]; then
                    cleanup_discovery_note BLOCKING runtime-root-missing
                fi
                ;;
            *)
                CLEANUP_DISCOVERY_RUNTIME_ROOT_STATE=unknown
                cleanup_discovery_note BLOCKING runtime-root-unobservable
                ;;
        esac
    else
        CLEANUP_DISCOVERY_RUNTIME_ROOT_STATE=unknown
        cleanup_discovery_note BLOCKING runtime-root-unobservable
    fi
    cleanup_discovery_census_state_add runtime_root runtime_root \
        "$CLEANUP_DISCOVERY_RUNTIME_ROOT_STATE" || CLEANUP_CENSUS_ERROR=1
    cleanup_discovery_census_family_end runtime_root || CLEANUP_CENSUS_ERROR=1

    cleanup_discovery_census_family_begin maintenance || :
    if [ "$CLEANUP_DISCOVERY_BORROWED" = yes ]; then
        cleanup_discovery_owner_state "$CLEANUP_DISCOVERY_MAINTENANCE" "$CLEANUP_DISCOVERY_PROC_ROOT" maintenance_owner pre_entry_maintenance_owner || {
            cleanup_discovery_note BLOCKING borrowed-maintenance-owner-unverifiable
        }
        if [ "$CLEANUP_DISCOVERY_OWNER_STATE" = live ] &&
           [ "$CLEANUP_DISCOVERY_OWNER_PID" = "$OWNER_PID" ] &&
           [ "$CLEANUP_DISCOVERY_OWNER_START" = "$OWNER_START" ] &&
           [ "$CLEANUP_DISCOVERY_OWNER_NONCE" = "$MAINTENANCE_NONCE" ]; then
            :
        else
            cleanup_discovery_note BLOCKING borrowed-maintenance-owner-conflict
        fi
    else
        cleanup_discovery_owner_state "$CLEANUP_DISCOVERY_MAINTENANCE" \
            "$CLEANUP_DISCOVERY_PROC_ROOT" maintenance_owner pre_entry_maintenance_owner || {
                cleanup_discovery_note BLOCKING maintenance-owner-unverifiable
            }
        case "$CLEANUP_DISCOVERY_OWNER_STATE" in
            absent|dead|reused) ;;
            live) cleanup_discovery_note BUSY maintenance-owner-active ;;
            *) cleanup_discovery_note BLOCKING maintenance-owner-unknown ;;
        esac
    fi
    cleanup_discovery_census_family_end maintenance || CLEANUP_CENSUS_ERROR=1

    cleanup_discovery_family_call runtime_locks cleanup_discovery_lock_root || :
    cleanup_discovery_family_call ssh_trust cleanup_discovery_note_owner \
        "$CLEANUP_DISCOVERY_STATE_ROOT/ssh_trust/state.lock" ssh-trust-state-lock \
        "$CLEANUP_DISCOVERY_PROC_ROOT" ssh_trust_lock_owner ssh_trust_state_lock || :
    cleanup_discovery_family_call observation cleanup_discovery_observation || :
    cleanup_discovery_family_call continuations cleanup_discovery_continuations || :
    cleanup_discovery_family_call node_jobs cleanup_discovery_node_jobs || :
    cleanup_discovery_family_call node_runs cleanup_discovery_node_runs || :
    cleanup_discovery_family_call dhcp cleanup_discovery_dhcp || :
    cleanup_discovery_family_call reconciliation cleanup_discovery_reconciliation || :
    cleanup_discovery_family_call update cleanup_discovery_update \
        "$CLEANUP_DISCOVERY_STATE_ROOT" "$CLEANUP_DISCOVERY_RUNTIME_ROOT" "$_cdaw_backup" || :
    cleanup_discovery_family_call workspaces cleanup_discovery_workspaces \
        "$CLEANUP_DISCOVERY_RUNTIME_ROOT" || :
    cleanup_discovery_family_call transaction_evidence cleanup_discovery_transaction_evidence \
        "$_cdaw_scratch" "$_cdaw_backup" "$CLEANUP_DISCOVERY_PROC_ROOT" || :
    cleanup_discovery_finish
    return 0
}

cleanup_discovery_census_revalidate_actors() {
    _ccra_file=${1:-${CLEANUP_CENSUS_PATH:-}}
    _ccra_proc=${2:-/proc}
    _ccra_mode=${CLEANUP_CENSUS_MODE:-}
    _ccra_rows=$(LC_ALL=C awk -F'|' '$1=="process" { print $2 "|" $3 "|" $4 "|" $5 "|" $6 "|" $7 "|" $8 "|" $9 }' "$_ccra_file") || return 1
    [ -n "$_ccra_rows" ] || return 1
    while IFS='|' read -r _ccra_family _ccra_role _ccra_source _ccra_pid _ccra_start _ccra_nonce _ccra_scan_state _ccra_terminality; do
        [ -n "$_ccra_role" ] || continue
        case "$_ccra_role" in
            cleaner_worker)
                [ "$_ccra_family:$_ccra_source:$_ccra_pid:$_ccra_nonce:$_ccra_scan_state:$_ccra_terminality" = \
                  "authority:cleaner_worker_current:$$:none:live:expected-live" ] || return 1
                _ccra_expected_start=$(cleanup_start "$$") || return 1
                [ "$_ccra_expected_start" = "$_ccra_start" ] || return 1
                _ccra_proc_for_actor=/proc
                ;;
            fence_owner)
                [ "$_ccra_family:$_ccra_source:$_ccra_pid:$_ccra_start:$_ccra_nonce:$_ccra_scan_state:$_ccra_terminality" = \
                  "authority:authenticated_fence_owner:$OWNER_PID:$OWNER_START:$OWNER_NONCE:live:expected-live" ] || return 1
                _ccra_proc_for_actor="$_ccra_proc"
                ;;
            standalone_supervisor)
                [ "$_ccra_mode" = standalone ] &&
                    [ "$_ccra_family:$_ccra_source:$_ccra_pid:$_ccra_start:$_ccra_nonce:$_ccra_scan_state:$_ccra_terminality" = \
                      "authority:private_supervisor_record:$OWNER_PID:$OWNER_START:$OWNER_NONCE:live:expected-live" ] || return 1
                _ccra_proc_for_actor="$_ccra_proc"
                ;;
            coordinated_wrapper)
                [ "$_ccra_mode" = coordinated ] &&
                    [ "$_ccra_family:$_ccra_source:$_ccra_pid:$_ccra_start:$_ccra_nonce:$_ccra_scan_state:$_ccra_terminality" = \
                      "authority:authenticated_coordinated_wrapper:$OWNER_PID:$OWNER_START:$OWNER_NONCE:live:expected-live" ] || return 1
                _ccra_proc_for_actor="$_ccra_proc"
                ;;
            borrowed_m_owner)
                [ "$_ccra_mode" = coordinated ] &&
                    [ "$_ccra_pid:$_ccra_start:$_ccra_nonce:$_ccra_scan_state:$_ccra_terminality" = \
                      "$OWNER_PID:$OWNER_START:$MAINTENANCE_NONCE:live:expected-live" ] || return 1
                _ccra_proc_for_actor="$_ccra_proc"
                ;;
            *)
                case "$_ccra_scan_state:$_ccra_terminality" in
                    dead:proven-terminal|reused:proven-terminal) ;;
                    *) return 1 ;;
                esac
                _ccra_proc_for_actor="$_ccra_proc"
                ;;
        esac
        cleanup_discovery_process_state "$_ccra_pid" "$_ccra_start" "$_ccra_proc_for_actor" \
            "$_ccra_role" "$_ccra_source" "$_ccra_nonce" || return 1
        case "$_ccra_role" in
            cleaner_worker|fence_owner|standalone_supervisor|coordinated_wrapper|borrowed_m_owner)
                [ "$CLEANUP_DISCOVERY_PROCESS_STATE" = live ] || return 1
                ;;
            *)
                case "$CLEANUP_DISCOVERY_PROCESS_STATE" in dead|reused) ;; *) return 1 ;; esac
                ;;
        esac
    done <<EOF_CENSUS_ACTORS
$_ccra_rows
EOF_CENSUS_ACTORS
    return 0
}

cleanup_discovery_census_fresh_recheck() {
    _ccfr_runtime=${1:-/tmp/mervlan_tmp}
    _ccfr_state=${2:-/jffs/addons/mervlan_state}
    _ccfr_fence=${3:-${FENCE:-}}
    _ccfr_proc=${4:-/proc}
    _ccfr_backup=${5:-/jffs/addons/mervlan_backups}
    _ccfr_scratch=${6:-/tmp}
    CLEANUP_CENSUS_ROWS=
    CLEANUP_CENSUS_ROW_COUNT=0
    CLEANUP_CENSUS_ROW_BYTES=0
    CLEANUP_CENSUS_ERROR=0
    CLEANUP_CENSUS_CAPTURE=1
    cleanup_discover_active_work "$_ccfr_runtime" "$_ccfr_state" "$_ccfr_fence" \
        "$_ccfr_proc" "$_ccfr_backup" "$_ccfr_scratch"
    _ccfr_rc=$?
    CLEANUP_CENSUS_CAPTURE=0
    [ "$_ccfr_rc" -eq 0 ] && [ "$CLEANUP_CENSUS_ERROR" = 0 ] &&
        [ "$CLEANUP_DISCOVERY_STATUS" = IDLE ] || return 1
    cleanup_discovery_census_paths_recheck "${CLEANUP_CENSUS_PATH:-${CONTEXT%/*}/census}"
}

cleanup_discovery_census_final_admission() {
    _c2fa_runtime=${1:-/tmp/mervlan_tmp}
    _c2fa_state_root=${2:-/jffs/addons/mervlan_state}
    _c2fa_fence=${3:-${FENCE:-}}
    _c2fa_proc=${4:-/proc}
    _c2fa_backup=${5:-/jffs/addons/mervlan_backups}
    _c2fa_scratch=${6:-/tmp}
    CLEANUP_DESTRUCTIVE_ADMITTED=0
    CLEANUP_ADMISSION_OUTCOME=ambiguous
    CLEANUP_ADMISSION_REASON=missing-original-census
    [ -n "${CONTEXT:-}" ] && [ -n "${RUN:-}" ] && [ "$_c2fa_fence" = "$FENCE" ] || return 1
    cleanup_discovery_census_generate "$CONTEXT" "$RUN" "$_c2fa_runtime" "$_c2fa_state_root" \
        "$_c2fa_fence" "$_c2fa_proc" "$_c2fa_backup" "$_c2fa_scratch" || return 1
    CLEANUP_CENSUS_PATH="${CONTEXT%/*}/census"
    cleanup_discovery_census_validate_original "$CLEANUP_CENSUS_PATH" "$CONTEXT" "$RUN" \
        "$_c2fa_fence" "$_c2fa_runtime" pre || return 1
    _ccfa_initial_result=$CLEANUP_CENSUS_RESULT
    if ! cleanup_discovery_census_recheck_admission_m "$CLEANUP_CENSUS_PATH" ||
        ! cleanup_discovery_census_revalidate_actors "$CLEANUP_CENSUS_PATH" "$_c2fa_proc" ||
        [ "$_ccfa_initial_result" != IDLE ]; then
            cleanup_discovery_census_validate_original "$CLEANUP_CENSUS_PATH" "$CONTEXT" "$RUN" \
            "$_c2fa_fence" "$_c2fa_runtime" pre || return 1
        CLEANUP_ADMISSION_OUTCOME=refusal
        CLEANUP_ADMISSION_REASON="census-$_ccfa_initial_result-or-identity-recheck"
        return 2
    fi
    if ! cleanup_discovery_census_recheck_admission_m "$CLEANUP_CENSUS_PATH" ||
       ! cleanup_discovery_census_revalidate_actors "$CLEANUP_CENSUS_PATH" "$_c2fa_proc"; then
        cleanup_discovery_census_validate_original "$CLEANUP_CENSUS_PATH" "$CONTEXT" "$RUN" \
            "$_c2fa_fence" "$_c2fa_runtime" pre || return 1
        CLEANUP_ADMISSION_OUTCOME=refusal
        CLEANUP_ADMISSION_REASON=post-publication-identity-recheck
        return 2
    fi
    if ! cleanup_discovery_census_fresh_recheck "$_c2fa_runtime" "$_c2fa_state_root" \
        "$_c2fa_fence" "$_c2fa_proc" "$_c2fa_backup" "$_c2fa_scratch"; then
        cleanup_discovery_census_validate_original "$CLEANUP_CENSUS_PATH" "$CONTEXT" "$RUN" \
            "$_c2fa_fence" "$_c2fa_runtime" pre || return 1
        CLEANUP_ADMISSION_OUTCOME=refusal
        CLEANUP_ADMISSION_REASON="post-census-${CLEANUP_DISCOVERY_STATUS:-unknown}-${CLEANUP_DISCOVERY_REASONS:-unavailable}"
        return 2
    fi
    cleanup_discovery_census_validate_original "$CLEANUP_CENSUS_PATH" "$CONTEXT" "$RUN" \
        "$_c2fa_fence" "$_c2fa_runtime" pre || return 1
    [ "$CLEANUP_CENSUS_RESULT" = IDLE ] || {
        CLEANUP_ADMISSION_OUTCOME=refusal
        CLEANUP_ADMISSION_REASON=original-census-no-longer-idle
        return 2
    }
    if ! cleanup_discovery_census_recheck_admission_m "$CLEANUP_CENSUS_PATH" ||
       ! cleanup_discovery_census_revalidate_actors "$CLEANUP_CENSUS_PATH" "$_c2fa_proc"; then
        cleanup_discovery_census_validate_original "$CLEANUP_CENSUS_PATH" "$CONTEXT" "$RUN" \
            "$_c2fa_fence" "$_c2fa_runtime" pre || return 1
        CLEANUP_ADMISSION_OUTCOME=refusal
        CLEANUP_ADMISSION_REASON=final-identity-recheck
        return 2
    fi
    CLEANUP_DESTRUCTIVE_ADMITTED=1
    CLEANUP_ADMISSION_OUTCOME=admitted
    CLEANUP_ADMISSION_REASON=authenticated-idle
    return 0
}

cleanup_discovery_census_terminal_verify() {
    _cctv_stage=${1:-post-runtime-removed}
    _cctv_runtime=${CLEANUP_CENSUS_RUNTIME_ROOT:-/tmp/mervlan_tmp}
    [ "${CLEANUP_DESTRUCTIVE_ADMITTED:-0}" = 1 ] || return 1
    [ "${CLEANUP_CENSUS_PATH:-}" = "${CONTEXT%/*}/census" ] || return 1
    cleanup_discovery_census_validate_original "$CLEANUP_CENSUS_PATH" "$CONTEXT" "$RUN" \
        "$FENCE" "$_cctv_runtime" "$_cctv_stage" || return 1
    [ "$CLEANUP_CENSUS_RESULT" = IDLE ] || return 1
    cleanup_discovery_census_revalidate_actors "$CLEANUP_CENSUS_PATH" /proc || return 1
    CLEANUP_TERMINALITY_PROVEN=1
    return 0
}

cleanup_fence_matches() {
    cleanup_chain "${FENCE%/*}" || return 1
    [ "$(cleanup_mode "$FENCE")" = drwx------ ] &&
    [ "$(cleanup_mode "$FENCE/owner")" = -rw------- ] || return 1
    cleanup_owner_read "$FENCE/owner" || return 1
    [ "$RECORD_PID" = "$OWNER_PID" ] && [ "$RECORD_START" = "$OWNER_START" ] &&
    [ "$RECORD_NONCE" = "$OWNER_NONCE" ] || return 1
    [ "$(cleanup_start "$OWNER_PID")" = "$OWNER_START" ] && kill -0 "$OWNER_PID" 2>/dev/null
}
cleanup_fence_claim() {
    [ "$(cleanup_classify "$FENCE")" = absent ] || return 1
    mkdir "$FENCE" 2>/dev/null || return 1
    OWNER_PID=$$
    OWNER_START=$(cleanup_start "$$") || return 1
    _cfc_now=$(date +%s) || return 1
    cleanup_uint "$_cfc_now" || return 1
    OWNER_NONCE="$_cfc_now.$$.$OWNER_START.$RUN"
    cleanup_token "$OWNER_NONCE" || return 1
    printf 'pid=%s\nproc_start_time=%s\nowner_nonce=%s\ncreated=%s\nheartbeat=%s\n' \
      "$OWNER_PID" "$OWNER_START" "$OWNER_NONCE" "$_cfc_now" "$_cfc_now" > "$FENCE/.owner.tmp" || return 1
    chmod 600 "$FENCE/.owner.tmp" && mv "$FENCE/.owner.tmp" "$FENCE/owner" || return 1
    cleanup_fence_matches
}
cleanup_fence_release() {
    [ "$OWNER_PID" = "$$" ] && cleanup_fence_matches || return 1
    [ "$(LC_ALL=C ls -A "$FENCE")" = owner ] || return 1
    cleanup_fence_matches || return 1
    rm -f "$FENCE/owner" && rmdir "$FENCE"
}
cleanup_process_parent() {
    _cpp_pid=${1:-}
    cleanup_uint "$_cpp_pid" || return 1
    _cpp_stat=$(cat "/proc/$_cpp_pid/stat" 2>/dev/null) || return 1
    case "$_cpp_stat" in *') '*) _cpp_tail=${_cpp_stat##*) } ;; *) return 1 ;; esac
    _cpp_parent=$(printf '%s\n' "$_cpp_tail" | awk '{print $2}')
    cleanup_uint "$_cpp_parent" || return 1
    printf '%s\n' "$_cpp_parent"
}
cleanup_supervisor_child_state() {
    _csc_pid=${1:-}
    _csc_start=${2:-}
    CLEANUP_SUPERVISOR_CHILD_STATE=unknown
    cleanup_uint "$_csc_pid" && cleanup_uint "$_csc_start" || return 1
    if ! ls -ld "/proc/$_csc_pid/stat" >/dev/null 2>&1; then
        if [ -e "/proc/$_csc_pid" ] || [ -L "/proc/$_csc_pid" ]; then
            CLEANUP_SUPERVISOR_CHILD_STATE=unknown
        else
            CLEANUP_SUPERVISOR_CHILD_STATE=dead
        fi
        return 0
    fi
    [ ! -L "/proc/$_csc_pid/stat" ] && [ -f "/proc/$_csc_pid/stat" ] &&
        [ -r "/proc/$_csc_pid/stat" ] || return 1
    _csc_stat=$(cat "/proc/$_csc_pid/stat" 2>/dev/null) || return 1
    case "$_csc_stat" in *') '*) _csc_tail=${_csc_stat##*) } ;; *) return 1 ;; esac
    _csc_state=$(printf '%s\n' "$_csc_tail" | awk '{print $1}')
    _csc_parent=$(printf '%s\n' "$_csc_tail" | awk '{print $2}')
    _csc_actual=$(printf '%s\n' "$_csc_tail" | awk '{print $20}')
    cleanup_uint "$_csc_actual" && cleanup_uint "$_csc_parent" || return 1
    if [ "$_csc_actual" != "$_csc_start" ]; then
        CLEANUP_SUPERVISOR_CHILD_STATE=reused
    elif [ "$_csc_state" = Z ]; then
        [ "$_csc_parent" = "$$" ] || return 1
        CLEANUP_SUPERVISOR_CHILD_STATE=exited
    elif [ "$_csc_parent" = "$$" ] && kill -0 "$_csc_pid" 2>/dev/null; then
        CLEANUP_SUPERVISOR_CHILD_STATE=live
    else
        CLEANUP_SUPERVISOR_CHILD_STATE=unknown
    fi
    return 0
}
cleanup_supervisor_context_matches() {
    cleanup_discovery_census_private_record "$CONTEXT" 1024 -rw------- || return 1
    [ "$(cat "$CONTEXT" 2>/dev/null)" = "${CLEANUP_SUPERVISOR_CONTEXT_PROOF:-}" ] || return 1
    cleanup_context_read "$CONTEXT" "$RUN" terminal
}
cleanup_supervisor_census_verify() {
    _cscv_status=${1:-}
    _cscv_runtime=/tmp/mervlan_tmp
    [ "${WORKER_IDENTITY_PROVEN:-0}" = 1 ] && [ "${WORKER_WAIT_VALID:-0}" = 1 ] || return 1
    [ "${WORKER_PARENT:-}" = "$$" ] && cleanup_uint "$WORKER_PID" && cleanup_uint "$WORKER_START" || return 1
    cleanup_supervisor_child_state "$WORKER_PID" "$WORKER_START" || return 1
    case "$CLEANUP_SUPERVISOR_CHILD_STATE" in dead|reused) ;; *) return 1 ;; esac
    cleanup_supervisor_context_matches || return 1
    _cscv_terminal="${CONTEXT%/*}/terminal"
    cleanup_discovery_census_private_record "$_cscv_terminal" 256 -rw------- || return 1
    [ "$(cat "$_cscv_terminal" 2>/dev/null)" = "$RUN:$WORKER_PID:$_cscv_status" ] || return 1
    [ "$(wc -c < "$_cscv_terminal" 2>/dev/null)" = "$(printf '%s\n' "$RUN:$WORKER_PID:$_cscv_status" | wc -c)" ] || return 1
    CLEANUP_CENSUS_EXPECTED_WORKER_PID=$WORKER_PID
    CLEANUP_CENSUS_EXPECTED_WORKER_START=$WORKER_START
    CLEANUP_CENSUS_CONTEXT_ALLOW_TERMINAL=terminal
    CLEANUP_DISCOVERY_PROC_ROOT=/proc
    CLEANUP_DISCOVERY_RUNTIME_ROOT=$_cscv_runtime
    if [ "$_cscv_status" = 2 ]; then
        cleanup_discovery_census_validate_content "${CONTEXT%/*}/census" "$CONTEXT" \
            "$RUN" "$FENCE" "$_cscv_runtime" pre || return 1
    else
        case "$_cscv_status" in 0|3) ;; *) return 1 ;; esac
        cleanup_discovery_census_validate_content "${CONTEXT%/*}/census" "$CONTEXT" \
            "$RUN" "$FENCE" "$_cscv_runtime" post-runtime-removed || return 1
        [ "$CLEANUP_CENSUS_RESULT" = IDLE ] || return 1
    fi
    [ "$CLEANUP_CENSUS_MODE" = standalone ] || return 1
    # The worker alone holds CLEANUP_CENSUS_PUBLICATION_PROOF. The supervisor
    # authenticates its exact direct-child wait and phase6 terminal, then
    # checks the context-bound census and current actor identities. The exact
    # original-publication continuity claim is the worker's terminal contract.
    cleanup_discovery_census_m_proof "${CONTEXT%/*}/census" || return 1
    case "$CLEANUP_CENSUS_M_STATE" in absent|dead|reused) ;; *) return 1 ;; esac
    [ "$_cscv_status" != 2 ] ||
        cleanup_discovery_census_recheck_admission_m "${CONTEXT%/*}/census" || return 1
    _cscv_rows=$(LC_ALL=C awk -F'|' '$1=="process" { print $2 "|" $3 "|" $4 "|" $5 "|" $6 "|" $7 "|" $8 "|" $9 }' "${CONTEXT%/*}/census") || return 1
    _cscv_worker_count=0; _cscv_fence_count=0; _cscv_supervisor_count=0
    while IFS='|' read -r _cscv_family _cscv_role _cscv_source _cscv_pid _cscv_start \
        _cscv_nonce _cscv_scan_state _cscv_terminality; do
        [ -n "$_cscv_role" ] || continue
        case "$_cscv_role" in
            cleaner_worker)
                _cscv_worker_count=$((_cscv_worker_count + 1))
                [ "$_cscv_family:$_cscv_source:$_cscv_pid:$_cscv_start:$_cscv_nonce:$_cscv_scan_state:$_cscv_terminality" = \
                  "authority:cleaner_worker_current:$WORKER_PID:$WORKER_START:none:live:expected-live" ] || return 1
                cleanup_discovery_process_state "$_cscv_pid" "$_cscv_start" /proc \
                    cleaner_worker cleaner_worker_current none || return 1
                case "$CLEANUP_DISCOVERY_PROCESS_STATE" in dead|reused) ;; *) return 1 ;; esac
                ;;
            fence_owner)
                _cscv_fence_count=$((_cscv_fence_count + 1))
                [ "$_cscv_family:$_cscv_source:$_cscv_pid:$_cscv_start:$_cscv_nonce:$_cscv_scan_state:$_cscv_terminality" = \
                  "authority:authenticated_fence_owner:$OWNER_PID:$OWNER_START:$OWNER_NONCE:live:expected-live" ] || return 1
                cleanup_discovery_process_state "$_cscv_pid" "$_cscv_start" /proc \
                    fence_owner authenticated_fence_owner "$OWNER_NONCE" || return 1
                [ "$CLEANUP_DISCOVERY_PROCESS_STATE" = live ] || return 1
                ;;
            standalone_supervisor)
                _cscv_supervisor_count=$((_cscv_supervisor_count + 1))
                [ "$_cscv_family:$_cscv_source:$_cscv_pid:$_cscv_start:$_cscv_nonce:$_cscv_scan_state:$_cscv_terminality" = \
                  "authority:private_supervisor_record:$OWNER_PID:$OWNER_START:$OWNER_NONCE:live:expected-live" ] || return 1
                cleanup_discovery_process_state "$_cscv_pid" "$_cscv_start" /proc \
                    standalone_supervisor private_supervisor_record "$OWNER_NONCE" || return 1
                [ "$CLEANUP_DISCOVERY_PROCESS_STATE" = live ] || return 1
                ;;
            *)
                [ "$_cscv_status" = 2 ] && continue
                case "$_cscv_scan_state:$_cscv_terminality" in
                    dead:proven-terminal|reused:proven-terminal) ;;
                    *) return 1 ;;
                esac
                cleanup_discovery_process_state "$_cscv_pid" "$_cscv_start" /proc \
                    "$_cscv_role" "$_cscv_source" "$_cscv_nonce" || return 1
                case "$CLEANUP_DISCOVERY_PROCESS_STATE" in dead|reused) ;; *) return 1 ;; esac
                ;;
        esac
    done <<EOF_SUPERVISOR_ACTORS
$_cscv_rows
EOF_SUPERVISOR_ACTORS
    [ "$_cscv_worker_count" = 1 ] && [ "$_cscv_fence_count" = 1 ] &&
        [ "$_cscv_supervisor_count" = 1 ]
}
cleanup_private_valid() {
    case "$1" in /tmp/.mervlan-full-cleanup.*) ;; *) return 1 ;; esac
    case "${1#/tmp/.mervlan-full-cleanup.}" in ''|*[!A-Za-z0-9.-]*) return 1 ;; esac
    cleanup_chain "$1" || return 1
    [ "$(cleanup_mode "$1")" = drwx------ ] || return 1
    _cpv_uid=$(cleanup_current_uid) || return 1
    [ "$(ls -ldn "$1" | awk '{print $3}')" = "$_cpv_uid" ]
}
cleanup_prepare() {
    cleanup_script_candidate "$0" &&
        grep -q '^# Cleaner protocol: phase6-v1$' "$0" || return 1
    _cp_now=$(date +%s) || return 1
    cleanup_uint "$_cp_now" || return 1
    _cp_start=$(cleanup_start "$$") || return 1
    _cp_try=0
    while [ "$_cp_try" -lt 10 ]; do
        RUN="$_cp_now.$$.$_cp_start.$_cp_try"
        PRIVATE_DIR="/tmp/.mervlan-full-cleanup.$RUN"
        if mkdir "$PRIVATE_DIR" 2>/dev/null; then break; fi
        _cp_try=$((_cp_try + 1))
    done
    [ "$_cp_try" -lt 10 ] && cleanup_private_valid "$PRIVATE_DIR" || return 1
    cp "$0" "$PRIVATE_DIR/cleaner.sh" && chmod 700 "$PRIVATE_DIR/cleaner.sh" &&
    cleanup_script_candidate "$PRIVATE_DIR/cleaner.sh" &&
    grep -q '^# Cleaner protocol: phase6-v1$' "$PRIVATE_DIR/cleaner.sh" &&
    cmp "$0" "$PRIVATE_DIR/cleaner.sh" >/dev/null 2>&1 &&
    /bin/sh -n "$PRIVATE_DIR/cleaner.sh"
}
cleanup_context_write() {
    CONTEXT="$PRIVATE_DIR/context"
    printf 'fence=%s\npid=%s\nstart=%s\nnonce=%s\nrun=%s\nmode=standalone\nkeep=%s\nno_reboot=%s\n' \
      "$FENCE" "$OWNER_PID" "$OWNER_START" "$OWNER_NONCE" "$RUN" "$KEEP_BACKUPS" "$NO_REBOOT" > "$CONTEXT.tmp" &&
    chmod 600 "$CONTEXT.tmp" && mv "$CONTEXT.tmp" "$CONTEXT"
}
cleanup_context_read() {
    _ccr_context=${1:-}
    _ccr_expected_run=${2:-}
    OWNER_PID= OWNER_START= OWNER_NONCE= MAINTENANCE_NONCE= RUN=
    CONTEXT_MODE= KEEP_BACKUPS= NO_REBOOT=
    CONTEXT=$_ccr_context
    _ccr_dir=${_ccr_context%/*}
    cleanup_private_valid "$_ccr_dir" || return 1
    [ "$CONTEXT" = "$_ccr_dir/context" ] &&
    [ "$(cleanup_mode "$CONTEXT")" = -rw------- ] && [ -r "$CONTEXT" ] || return 1
    _ccr_uid=$(cleanup_current_uid) || return 1
    [ "$(ls -ldn "$CONTEXT" | awk '{print $3}')" = "$_ccr_uid" ] || return 1
    # Before worker entry, any terminal object blocks replay. The standalone
    # supervisor may opt into reading the same immutable context after the
    # direct child has published its one exact terminal.
    if [ "${3:-}" = terminal ]; then
        [ "$(cleanup_mode "$_ccr_dir/terminal")" = -rw------- ] &&
        [ ! -e "$_ccr_dir/terminal.tmp" ] && [ ! -L "$_ccr_dir/terminal.tmp" ] || return 1
    else
        [ ! -e "$_ccr_dir/terminal" ] && [ ! -L "$_ccr_dir/terminal" ] &&
        [ ! -e "$_ccr_dir/terminal.tmp" ] && [ ! -L "$_ccr_dir/terminal.tmp" ] || return 1
    fi
    _ccr_size=$(wc -c < "$CONTEXT") || return 1
    [ "$_ccr_size" -gt 0 ] && [ "$_ccr_size" -le 1024 ] || return 1
    LC_ALL=C grep -q '[^ -~]' "$CONTEXT" && return 1
    _ccr_values=$(LC_ALL=C awk -F= '
      NF!=2 || seen[$1]++ {exit 1}
      $1=="fence" || $1=="pid" || $1=="start" || $1=="nonce" ||
      $1=="maintenance_nonce" || $1=="run" || $1=="mode" || $1=="keep" || $1=="no_reboot" {
        if ($2 == "" || $2 ~ /[[:space:]]/) exit 1; v[$1]=$2; count++; next}
      {exit 1}
      END {
        if (v["mode"]=="standalone") {
          if(NR!=8 || count!=8 || seen["maintenance_nonce"]) exit 1
          v["maintenance_nonce"]="none"
        } else if (v["mode"]=="coordinated") {
          if(NR!=9 || count!=9 || !seen["maintenance_nonce"]) exit 1
        } else exit 1
        print v["fence"],v["pid"],v["start"],v["nonce"],v["maintenance_nonce"],v["run"],v["mode"],v["keep"],v["no_reboot"]
      }
    ' "$CONTEXT") || return 1
    read -r _ccr_fence _ccr_owner_pid _ccr_owner_start _ccr_owner_nonce \
        _ccr_maintenance_nonce _ccr_run _ccr_mode _ccr_keep _ccr_no_reboot <<EOF_CONTEXT
$_ccr_values
EOF_CONTEXT
    [ "$_ccr_fence" = "$FENCE" ] && [ "$_ccr_run" = "$_ccr_expected_run" ] || return 1
    cleanup_uint "$_ccr_owner_pid" && cleanup_uint "$_ccr_owner_start" &&
    cleanup_token "$_ccr_owner_nonce" && cleanup_token "$_ccr_run" || return 1
    [ "$_ccr_dir" = "/tmp/.mervlan-full-cleanup.$_ccr_run" ] || return 1
    case "$_ccr_keep:$_ccr_no_reboot:$_ccr_mode" in
        0:0:standalone|0:1:standalone|1:0:standalone|1:1:standalone|0:1:coordinated|1:1:coordinated) ;;
        *) return 1 ;;
    esac
    case "$_ccr_mode" in
        standalone) [ "$_ccr_maintenance_nonce" = none ] || return 1 ;;
        coordinated) cleanup_token "$_ccr_maintenance_nonce" || return 1 ;;
        *) return 1 ;;
    esac
    OWNER_PID=$_ccr_owner_pid OWNER_START=$_ccr_owner_start OWNER_NONCE=$_ccr_owner_nonce
    MAINTENANCE_NONCE=
    [ "$_ccr_mode" != coordinated ] || MAINTENANCE_NONCE=$_ccr_maintenance_nonce
    CONTEXT_MODE=$_ccr_mode KEEP_BACKUPS=$_ccr_keep NO_REBOOT=$_ccr_no_reboot
    if ! cleanup_fence_matches; then
        OWNER_PID= OWNER_START= OWNER_NONCE= MAINTENANCE_NONCE= CONTEXT_MODE=
        KEEP_BACKUPS= NO_REBOOT=
        return 1
    fi
    RUN=$_ccr_run
    return 0
}
cleanup_claim_record() {
    _ccp_start=$(cleanup_start "$$") || return 1
    printf 'protocol=phase6-v1\nrun=%s\npid=%s\nstart=%s\nowner_pid=%s\nowner_start=%s\nowner_nonce=%s\nkeep=%s\nno_reboot=%s\n' \
      "$RUN" "$$" "$_ccp_start" "$OWNER_PID" "$OWNER_START" "$OWNER_NONCE" "$KEEP_BACKUPS" "$NO_REBOOT"
}
cleanup_claim_matches() {
    cleanup_private_valid "${CONTEXT%/*}" || return 1
    _ccm_claim="${CONTEXT%/*}/claim"
    [ "$(cleanup_mode "$_ccm_claim")" = drwx------ ] &&
    [ "$(cleanup_mode "$_ccm_claim/consumer")" = -rw------- ] || return 1
    _ccm_uid=$(cleanup_current_uid) || return 1
    [ "$(ls -ldn "$_ccm_claim" | awk '{print $3}')" = "$_ccm_uid" ] &&
    [ "$(ls -ldn "$_ccm_claim/consumer" | awk '{print $3}')" = "$_ccm_uid" ] || return 1
    [ "$(LC_ALL=C ls -A "$_ccm_claim")" = consumer ] || return 1
    _ccm_size=$(wc -c < "$_ccm_claim/consumer") || return 1
    [ "$_ccm_size" -gt 0 ] && [ "$_ccm_size" -le 1024 ] || return 1
    _ccm_expected=$(cleanup_claim_record) || return 1
    # Fixed serialization is strict DATA: exact known keys, order, identity,
    # values and byte count. Extra/duplicate keys or trailing bytes fail.
    [ "$(cat "$_ccm_claim/consumer" 2>/dev/null)" = "$_ccm_expected" ] &&
    [ "$(wc -c < "$_ccm_claim/consumer")" = "$(printf '%s\n' "$_ccm_expected" | wc -c)" ]
}
cleanup_context_claim() {
    # Wrapper-owned lifecycle: UNCLAIMED -> CLAIMED -> CLAIMED + TERMINAL.
    # Any existing object blocks mkdir, even an incomplete/crashed claim.
    # Never reclaim/delete a claim; CLAIMED + NO TERMINAL stays ambiguous.
    [ "$CONTEXT_MODE" = coordinated ] && cleanup_private_valid "${CONTEXT%/*}" || return 1
    mkdir "${CONTEXT%/*}/claim" 2>/dev/null || return 1
    cleanup_claim_record > "${CONTEXT%/*}/claim/consumer.tmp" &&
    chmod 600 "${CONTEXT%/*}/claim/consumer.tmp" &&
    mv "${CONTEXT%/*}/claim/consumer.tmp" "${CONTEXT%/*}/claim/consumer" || return 1
    # Re-read context/F after consuming it; metadata binds the same policy
    # and owner to this PID/start, preserved by exec into the frozen worker.
    cleanup_context_read "$CONTEXT" "$RUN" && [ "$PPID" = "$OWNER_PID" ] && cleanup_claim_matches
}
cleanup_terminal_publish() {
    _ctp_status=${1:-}
    case "$_ctp_status" in 0|2|3|4) ;; *) return 1 ;; esac
    cleanup_context_read "$CONTEXT" "$RUN" || return 1
    if [ "$CONTEXT_MODE" = coordinated ]; then
        [ "$PPID" = "$OWNER_PID" ] && cleanup_claim_matches || return 1
    else
        [ "$PPID" = "$OWNER_PID" ] || return 1
    fi
    case "$_ctp_status" in
        0|3)
            [ "${CLEANUP_TERMINALITY_PROVEN:-0}" = 1 ] || return 1
            cleanup_discovery_census_terminal_verify post-runtime-removed || return 1
            ;;
        2)
            [ "${CLEANUP_ADMISSION_OUTCOME:-}" = refusal ] || return 1
            cleanup_discovery_census_validate_original "${CLEANUP_CENSUS_PATH:-}" \
                "$CONTEXT" "$RUN" "$FENCE" "${CLEANUP_DISCOVERY_RUNTIME_ROOT:-/tmp/mervlan_tmp}" pre || return 1
            ;;
        4)
            [ -n "${CLEANUP_CENSUS_PATH:-}" ] &&
                cleanup_discovery_census_validate_content "$CLEANUP_CENSUS_PATH" "$CONTEXT" \
                    "$RUN" "$FENCE" "${CLEANUP_DISCOVERY_RUNTIME_ROOT:-/tmp/mervlan_tmp}" pre || :
            ;;
    esac
    _ctp_dir=${CONTEXT%/*}
    _ctp_terminal="$_ctp_dir/terminal"
    _ctp_tmp="$_ctp_dir/terminal.tmp"
    [ ! -e "$_ctp_terminal" ] && [ ! -L "$_ctp_terminal" ] &&
        [ ! -e "$_ctp_tmp" ] && [ ! -L "$_ctp_tmp" ] || return 1
    printf '%s:%s:%s\n' "$RUN" "$$" "$_ctp_status" > "$_ctp_tmp" || return 1
    chmod 600 "$_ctp_tmp" || return 1
    cleanup_discovery_census_private_record "$_ctp_tmp" 256 -rw------- || return 1
    [ "$(cat "$_ctp_tmp" 2>/dev/null)" = "$RUN:$$:$_ctp_status" ] || return 1
    [ "$(wc -c < "$_ctp_tmp" 2>/dev/null)" = "$(printf '%s\n' "$RUN:$$:$_ctp_status" | wc -c)" ] || return 1
    mv "$_ctp_tmp" "$_ctp_terminal" || return 1
    cleanup_discovery_census_private_record "$_ctp_terminal" 256 -rw------- || return 1
    [ "$(cat "$_ctp_terminal" 2>/dev/null)" = "$RUN:$$:$_ctp_status" ]
}

cleanup_worker_refuse_before_entry() {
    _cwr_reason=${1:-pre-destructive-admission-refused}
    log "[cleanup] Refused before destructive entry: $_cwr_reason"
    cleanup_work || {
        log "[cleanup] Could not finish private scratch cleanup; retaining Full fence as ambiguous."
        exit 4
    }
    cleanup_discovery_census_validate_original "${CLEANUP_CENSUS_PATH:-}" \
        "$CONTEXT" "$RUN" "$FENCE" "${CLEANUP_DISCOVERY_RUNTIME_ROOT:-/tmp/mervlan_tmp}" pre || {
        log "[cleanup] Original admission census changed; retaining Full fence as ambiguous."
        exit 4
    }
    if [ "$CONTEXT_MODE" = coordinated ]; then
        if ! rm -f "$PRIVATE_DIR/cleaner.sh" || ! rmdir "$PRIVATE_DIR"; then
            log "[cleanup] Could not retire private worker copy; retaining Full fence as ambiguous."
            exit 4
        fi
    fi
    cleanup_terminal_publish 2 || {
        log "[cleanup] Could not publish verified pre-entry refusal; retaining Full fence."
        exit 4
    }
    exit 2
}

cleanup_terminal_outcome() {
    _cto_proven=${1:-0}
    [ "$_cto_proven" = 1 ] || { printf '4\n'; return 0; }
    case "${FAILURES:-0}:${SIGNALLED:-0}" in
        0:0) printf '0\n' ;;
        *) printf '3\n' ;;
    esac
}

cleanup_reboot_prompt() {
    log "[cleanup] IMPORTANT: Reboot this device before reinstalling MerVLAN."
    [ "$NO_REBOOT" = 0 ] || return 0
    printf 'Reboot this device now? [y/N]: '
    IFS= read -r _crp_answer || _crp_answer=
    case "$_crp_answer" in
        y|Y|yes|YES|Yes) sync; reboot ;;
        *) log "[cleanup] Reboot not requested." ;;
    esac
}
cleanup_supervisor_private_discard() {
    cleanup_private_valid "$PRIVATE_DIR" || return 1
    rm -rf "$PRIVATE_DIR" || return 1
    [ ! -e "$PRIVATE_DIR" ] && [ ! -L "$PRIVATE_DIR" ]
}
cleanup_supervisor_refuse_before_worker() {
    _csrb_reason=${1:-pre-worker-refusal}
    log "[cleanup] Refused before worker launch: $_csrb_reason"
    # The no-worker refusal is already proven by this supervisor's own
    # control flow. Keep its private context available until exact owner-only
    # F release commits; removing it first would make a failed release
    # unrecoverable. Private scratch deletion is post-commit housekeeping and
    # cannot change the independently proven rc=2.
    cleanup_fence_release || {
        log "[cleanup] Exact F release failed; fence and private evidence retained as ambiguous."
        exit 4
    }
    cleanup_supervisor_private_discard ||
        log "[cleanup] Refusal is committed; private scratch cleanup was incomplete."
    exit 2
}
cleanup_supervisor_signal() {
    SIGNALLED=1
    [ "${WORKER_IDENTITY_PROVEN:-0}" = 1 ] &&
        [ "$WORKER_PARENT" = "$$" ] || { CANCEL_ERROR=1; return 1; }
    cleanup_supervisor_child_state "$WORKER_PID" "$WORKER_START" || {
        CANCEL_ERROR=1
        return 1
    }
    case "$CLEANUP_SUPERVISOR_CHILD_STATE" in
        live)
            kill -TERM "$WORKER_PID" 2>/dev/null || {
                CANCEL_ERROR=1
                return 1
            }
            ;;
        exited|dead|reused) ;;
        *) CANCEL_ERROR=1; return 1 ;;
    esac
    return 0
}
cleanup_supervise() {
    _csp_signal_count=0
    trap '_csp_signal_count=$((_csp_signal_count + 1)); cleanup_supervisor_signal' HUP INT TERM
    # F first, then nonblocking M classification. Never acquire or recreate M.
    if ! cleanup_fence_claim; then
        log "[cleanup] Full fence exists or cannot be authenticated; refusing. Reboot resets a stale/ambiguous fence."
        cleanup_supervisor_private_discard || exit 4
        exit 2
    fi
    case "$(cleanup_classify "$MAINTENANCE")" in
        absent|dead|reused) ;;
        unknown)
            # Standalone may proceed to full census discovery when the older
            # owner classifier cannot observe a missing parent. This grants
            # no idle authority: the worker still requires independent
            # active-work exclusion and fresh M/path rechecks before entry.
            if cleanup_discovery_path_state "$MAINTENANCE" &&
               [ "$CLEANUP_DISCOVERY_PATH_STATE" = absent ]; then
                :
            else
                cleanup_supervisor_refuse_before_worker "maintenance is active or unverifiable"
            fi
            ;;
        *) cleanup_supervisor_refuse_before_worker "maintenance is active or unverifiable" ;;
    esac
    if [ "$SIGNALLED" = 1 ]; then
        cleanup_supervisor_refuse_before_worker "supervisor was interrupted before worker launch"
    fi
    cleanup_context_write || cleanup_supervisor_refuse_before_worker "private context publication failed"
    cleanup_discovery_census_private_record "$CONTEXT" 1024 -rw------- ||
        cleanup_supervisor_refuse_before_worker "private context readback failed"
    CLEANUP_SUPERVISOR_CONTEXT_PROOF=$(cat "$CONTEXT" 2>/dev/null) ||
        cleanup_supervisor_refuse_before_worker "private context is unreadable"
    readonly CLEANUP_SUPERVISOR_CONTEXT_PROOF || exit 4
    if [ "$SIGNALLED" = 1 ]; then
        cleanup_supervisor_refuse_before_worker "supervisor was interrupted before worker launch"
    fi
    /bin/sh "$PRIVATE_DIR/cleaner.sh" --mervlan-cleanup-worker "$CONTEXT" "$RUN" &
    WORKER_PID=$!
    WORKER_START=$(cleanup_start "$WORKER_PID") || WORKER_START=
    if cleanup_uint "$WORKER_PID" && cleanup_uint "$WORKER_START"; then
        WORKER_PARENT=$(cleanup_process_parent "$WORKER_PID") || WORKER_PARENT=
        if [ "$WORKER_PARENT" = "$$" ] &&
           [ "$(cleanup_start "$WORKER_PID")" = "$WORKER_START" ] &&
           kill -0 "$WORKER_PID" 2>/dev/null; then
            WORKER_IDENTITY_PROVEN=1
        fi
    fi
    [ "$SIGNALLED" = 0 ] || cleanup_supervisor_signal || :
    # The saved asynchronous PID belongs to this shell, so wait here in the
    # same execution environment even when /proc cannot classify the child.
    # A trapped signal interrupts wait with a status above 128; that status is
    # not the worker result, so retry only after recording the signal event.
    # Wait establishes direct-child completion only. Identity, terminal receipt
    # and census verification below remain mandatory for every known outcome.
    while :; do
        _csp_wait_signal_count=$_csp_signal_count
        wait "$WORKER_PID"
        _csp_rc=$?
        if [ "$_csp_signal_count" -gt "$_csp_wait_signal_count" ] &&
           [ "$_csp_rc" -gt 128 ]; then
            log "[cleanup] Trapped signal interrupted direct-child wait; waiting again for the same child."
            continue
        fi
        break
    done
    [ "${WORKER_IDENTITY_PROVEN:-0}" = 1 ] &&
        [ "$WORKER_PARENT" = "$$" ] || {
        log "[cleanup] Direct child PID/start or parent identity was not proven; F and evidence retained."
        exit 4
    }
    WORKER_WAIT_VALID=1
    trap '' HUP INT TERM
    if ! cleanup_discovery_census_private_record "$PRIVATE_DIR/terminal" 256 -rw------- ||
       [ "$(cat "$PRIVATE_DIR/terminal" 2>/dev/null)" != "$RUN:$WORKER_PID:$_csp_rc" ] ||
       [ "$(wc -c < "$PRIVATE_DIR/terminal" 2>/dev/null)" != "$(printf '%s\n' "$RUN:$WORKER_PID:$_csp_rc" | wc -c)" ]; then
        log "[cleanup] Missing or inconsistent exact phase6 terminal; F and evidence retained."
        exit 4
    fi
    case "$_csp_rc" in
        4) log "[cleanup] Worker reported ambiguity; F and evidence retained."; exit 4 ;;
        0|2|3) ;;
        *) log "[cleanup] Unsupported worker result; F and evidence retained."; exit 4 ;;
    esac
    [ "$CANCEL_ERROR" = 0 ] || {
        log "[cleanup] Direct-child TERM or identity verification failed; F and evidence retained."
        exit 4
    }
    cleanup_supervisor_census_verify "$_csp_rc" || {
        log "[cleanup] Census, refusal, or terminality proof failed; F and evidence retained."
        exit 4
    }
    # Revalidate at finalization. Only the exact child wait plus its exact
    # phase6 receipt can authorize a known outcome; rc=4 and unsupported exits
    # never reach cleanup or release.
    cleanup_supervisor_census_verify "$_csp_rc" || {
        log "[cleanup] Final proof revalidation failed; F and evidence retained."
        exit 4
    }
    # Freeze the authenticated worker outcome before the commit point. The
    # worker's required teardown and terminal publication are complete, and
    # both supervisor proof checks have passed. Nothing after F release may
    # upgrade or downgrade this result.
    _csp_final_rc=$_csp_rc
    cleanup_fence_release || {
        log "[cleanup] Exact F release refused; fence and verified evidence retained as ambiguous."
        exit 4
    }
    # Exact F release is the final outcome-changing operation. On failure,
    # the context, census and terminal are untouched above and remain available
    # with F. On success, the run is committed; deleting this unique private
    # supervisor directory is nonessential housekeeping and cannot change the
    # already-authenticated worker result. Preserve known-failure evidence.
    if [ "$_csp_final_rc" = 3 ]; then
        log "[cleanup] Known terminal failure evidence retained in $PRIVATE_DIR."
    elif ! cleanup_supervisor_private_discard; then
        log "[cleanup] Final result is committed; private scratch cleanup was incomplete."
    fi
    [ "$_csp_final_rc" = 2 ] || cleanup_reboot_prompt
    exit "$_csp_final_rc"
}

# Read-only historical parser seam remains harmless and needs no authority.
if [ "${1:-}" = --mervlan-cleanup-test-cru-parser ]; then
    cru_owned_job_names "$(cat)"
    exit $?
fi

case "${1:-}" in
    --mervlan-cleanup-supervisor)
        [ "$#" = 4 ] || exit 2
        PRIVATE_DIR=$2; RUN=$3; CONTEXT=$4
        cleanup_private_valid "$PRIVATE_DIR" && cleanup_token "$RUN" || exit 2
        [ "$0" = "$PRIVATE_DIR/cleaner.sh" ] &&
        [ "$PRIVATE_DIR" = "/tmp/.mervlan-full-cleanup.$RUN" ] &&
        [ "$(cleanup_mode "$PRIVATE_DIR/supervisor")" = -rw------- ] &&
        [ "$(cat "$PRIVATE_DIR/supervisor" 2>/dev/null)" = "$$:$(cleanup_start "$$"):$RUN" ] || exit 2
        # Preferences are strict data, not shell source.
        [ "$(cleanup_mode "$CONTEXT")" = -rw------- ] || exit 2
        _prefs=$(cat "$CONTEXT")
        case "$_prefs" in 0:0|0:1|1:0|1:1) ;; *) exit 2 ;; esac
        KEEP_BACKUPS=${_prefs%:*}; NO_REBOOT=${_prefs#*:}
        cleanup_supervise ;;
    --mervlan-cleanup-borrowed|--mervlan-cleanup-worker)
        [ "$#" -ge 3 ] || exit 2
        _entry=$1; _context=$2; _run=$3
        cleanup_context_read "$_context" "$_run" && [ "$PPID" = "$OWNER_PID" ] || exit 2
        if [ "$_entry" = --mervlan-cleanup-borrowed ]; then
            [ "$CONTEXT_MODE" = coordinated ] || exit 2
            shift 3
            # Future wrappers may pass the mapped public options. Context
            # policy remains authoritative; options cannot override it.
            _borrow_yes=0; _borrow_choice=
            for _borrow_arg in "$@"; do
                case "$_borrow_arg" in
                    --yes) _borrow_yes=1 ;;
                    --keep-backups)
                        [ "$_borrow_choice" != delete ] && [ "$KEEP_BACKUPS" = 1 ] || exit 2
                        _borrow_choice=keep ;;
                    --delete-backups)
                        [ "$_borrow_choice" != keep ] && [ "$KEEP_BACKUPS" = 0 ] || exit 2
                        _borrow_choice=delete ;;
                    --no-reboot) [ "$NO_REBOOT" = 1 ] || exit 2 ;;
                    *) exit 2 ;;
                esac
            done
            [ "$_borrow_choice:$_borrow_yes" != delete:0 ] || exit 2
            cleanup_context_claim || exit 2
            cleanup_prepare || exit 2
            exec /bin/sh "$PRIVATE_DIR/cleaner.sh" --mervlan-cleanup-worker "$_context" "$_run"
            exit 2
        fi
        [ "$#" = 3 ] || exit 2
        if [ "$CONTEXT_MODE" = coordinated ]; then
            cleanup_claim_matches || exit 2
        fi
        PRIVATE_DIR=${0%/*}
        cleanup_private_valid "$PRIVATE_DIR" && [ "$0" = "$PRIVATE_DIR/cleaner.sh" ] || exit 2
        WORK_DIR="$PRIVATE_DIR/work"
        mkdir "$WORK_DIR" || exit 2
        # Defer catchable termination until synchronous commands have returned.
        # No child is intentionally detached by the destructive engine.
        trap 'SIGNALLED=1' HUP INT TERM
        ;;
    *)
        YES=0; BACKUP_CHOICE=; NO_REBOOT=0
        for _arg in "$@"; do
            case "$_arg" in
                --yes) YES=1 ;;
                --no-reboot) NO_REBOOT=1 ;;
                --keep-backups) [ "$BACKUP_CHOICE" != delete ] || exit 2; BACKUP_CHOICE=keep ;;
                --delete-backups) [ "$BACKUP_CHOICE" != keep ] || exit 2; BACKUP_CHOICE=delete ;;
                *) printf '[cleanup] Unknown option: %s\n' "$_arg" >&2; exit 2 ;;
            esac
        done
        [ "$BACKUP_CHOICE:$YES" != delete:0 ] || { log "[cleanup] --delete-backups requires --yes"; exit 2; }
        log "MerVLAN FULL CLEANUP - LOCAL DEVICE ONLY. Configured nodes are NOT contacted."
        if [ "$YES" = 0 ]; then
            printf 'Continue with destructive MerVLAN cleanup on THIS device? [y/N]: '
            IFS= read -r _answer || _answer=
            case "$_answer" in y|Y|yes|YES|Yes) ;; *) log "[cleanup] Cleanup cancelled."; exit 0 ;; esac
        fi
        if [ -z "$BACKUP_CHOICE" ]; then
            printf 'Keep retained MerVLAN backups in %s? [Y/n]: ' "$BACKUP_ROOT"
            IFS= read -r _answer || _answer=
            case "$_answer" in n|N|no|NO|No) BACKUP_CHOICE=delete ;; *) BACKUP_CHOICE=keep ;; esac
        fi
        [ "$BACKUP_CHOICE" != delete ] || KEEP_BACKUPS=0
        cleanup_prepare || { log "[cleanup] Cannot freeze a validated file-based cleaner in private /tmp storage."; exit 2; }
        printf '%s:%s:%s\n' "$$" "$(cleanup_start "$$")" "$RUN" > "$PRIVATE_DIR/supervisor" || exit 2
        printf '%s:%s\n' "$KEEP_BACKUPS" "$NO_REBOOT" > "$PRIVATE_DIR/preferences" || exit 2
        exec /bin/sh "$PRIVATE_DIR/cleaner.sh" --mervlan-cleanup-supervisor "$PRIVATE_DIR" "$RUN" "$PRIVATE_DIR/preferences"
        exit 2 ;;
esac

DISCOVERED_WEB_PAGE="$(metadata_get mervlan_page)"
LEGACY_WEB_PAGE="$(metadata_get merlin_vlan_manager_page)"
log ""
log "[cleanup] Starting destructive local cleanup"

if cleanup_discovery_census_final_admission; then
    _admission_rc=0
else
    _admission_rc=$?
fi
cleanup_backup_report_inventory || :
if [ "$_admission_rc" -eq 2 ] && [ "${CLEANUP_ADMISSION_OUTCOME:-}" = refusal ]; then
    cleanup_worker_refuse_before_entry "${CLEANUP_ADMISSION_REASON:-active-or-unobservable-work}"
fi
    if [ "$_admission_rc" -ne 0 ] || [ "${CLEANUP_DESTRUCTIVE_ADMITTED:-0}" != 1 ]; then
    log "[cleanup] Final admission proof is missing or unverifiable; no destructive cleanup entered and F is retained."
    exit 4
fi
if [ "${SIGNALLED:-0}" = 1 ]; then
    CLEANUP_DESTRUCTIVE_ADMITTED=0
    CLEANUP_ADMISSION_OUTCOME=refusal
    CLEANUP_ADMISSION_REASON=supervisor-interrupted-before-destructive-entry
    cleanup_worker_refuse_before_entry "$CLEANUP_ADMISSION_REASON"
fi

remove_cru_jobs || :

# Persistent destruction is gated on both shared hooks. A missing hook is
# safe; an existing hook must be rewritten and revalidated successfully before
# any persistent MerVLAN tree, recovery artifact, web publication, or metadata
# is removed. This prevents a dangling boot/service reference to deleted code.
HOOKS_CLEAN=1
if ! clean_shared_hook_file "$SERVICE_EVENT"; then
    HOOKS_CLEAN=0
fi
if ! clean_shared_hook_file "$SERVICES_START"; then
    HOOKS_CLEAN=0
fi

teardown_ebtables
cleanup_menu_tree || :
if [ "$HOOKS_CLEAN" -eq 1 ]; then
    remove_web_pages || :
    metadata_remove_all || :
    remove_owned_paths
else
    fail "Persistent MerVLAN removal skipped because shared hook cleanup was not proven safe"
    remove_volatile_owned_paths
    if [ "$KEEP_BACKUPS" = "0" ]; then
        BACKUPS_DELETION_SKIPPED=1
        warn "Retained backup deletion was skipped because persistent cleanup is safety-gated"
    else
        warn "Persistent MerVLAN paths and retained backup sanitation were skipped because a shared hook is unsafe"
    fi
fi

log ""
log "[cleanup] Verifying cleanup"
cleanup_backup_final_inventory || :
verify_cleanup || :

# Fix the result only after all synchronous mutation and scratch cleanup.
cleanup_work || :
if [ "$CONTEXT_MODE" = coordinated ]; then
    # This is the execution-local relocation, not the wrapper-owned context,
    # claim and result directory. Finish all rc-changing cleanup first.
    if ! rm -f "$PRIVATE_DIR/cleaner.sh" || ! rmdir "$PRIVATE_DIR"; then
        fail "Could not remove coordinated worker's private cleaner copy"
    fi
fi
if ! cleanup_discovery_census_terminal_verify post-runtime-removed; then
    fail "Final census and actor terminality recheck failed"
    CLEANUP_TERMINALITY_PROVEN=0
fi
if [ "${CLEANUP_FINAL_EVIDENCE_VALID:-1}" != 1 ]; then
    CLEANUP_TERMINALITY_PROVEN=0
fi
_terminal_rc=$(cleanup_terminal_outcome "${CLEANUP_TERMINALITY_PROVEN:-0}")
log ""
log "======================================================================"
case "$_terminal_rc" in
    0) log " MerVLAN persistent cleanup completed successfully." ;;
    3)
        log " MerVLAN cleanup reached a proven terminal state with $FAILURES error(s)."
        log " Review the messages above before reinstalling MerVLAN."
        ;;
    *)
        log " MerVLAN cleanup outcome could not be proven; the Full fence must remain held."
        ;;
esac
[ "$WARNINGS" -gt 0 ] && log " Additional warnings: $WARNINGS"
if [ "$KEEP_BACKUPS" = "1" ]; then
    if [ "${BACKUP_ROOT_WAS_PRESENT:-0}" = 1 ]; then
        log " Backup material retained by KEEP policy: $BACKUP_ROOT"
    else
        log " No backup material was present to retain."
    fi
elif [ "${BACKUPS_DELETION_SKIPPED:-0}" = 1 ] || path_exists "$BACKUP_ROOT"; then
    log " Backup material retained by policy or safety gate: $BACKUP_ROOT"
elif [ "${BACKUP_ROOT_WAS_PRESENT:-0}" = 1 ]; then
    log " Verified unreferenced backup archives and metadata deleted; the backup root is absent."
else
    log " No backup material was present to delete."
fi
log "======================================================================"
log ""
log "A reboot is required before a clean MerVLAN reinstall and is strongly"
log "recommended to clear remaining firmware-managed VLAN/bridge/runtime state."
log ""
# Catchable signals at the publication boundary cannot alter final rc.
trap '' HUP INT TERM
cleanup_terminal_publish "$_terminal_rc" || {
    log "[cleanup] Required terminal publication failed; outcome is ambiguous and F must remain held."
    exit 4
}
exit "$_terminal_rc"
