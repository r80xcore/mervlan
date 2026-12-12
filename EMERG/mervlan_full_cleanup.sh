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
# Cleaner: standalone-v1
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
# After confirmation, stop identified MerVLAN operations before removing
# their files. The local cleanup fence excludes simultaneous cleaners.

PATH="/usr/sbin:/usr/bin:/sbin:/bin:${PATH:-}"
export PATH
umask 077

LOGTAG="MerVLAN-Cleanup"
BACKUP_ROOT="/jffs/addons/mervlan_backups"
CUSTOM_SETTINGS="/jffs/addons/custom_settings.txt"
SERVICES_START="/jffs/scripts/services-start"
SERVICE_EVENT="/jffs/scripts/service-event"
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

# Incomplete backup/recovery publications are safe to discard when the user
# keeps completed backups. These patterns intentionally do not match completed
# .tar.gz archives or completed metadata files.
MERVLAN_BACKUP_STALE_GLOBS="
/jffs/addons/mervlan_backups/.mervlan.recovery
/jffs/addons/mervlan_backups/.mervlan.recovery.tmp.*
/jffs/addons/mervlan_backups/.mervlan.old.*
/jffs/addons/mervlan_backups/.mervlan.new.*
/jffs/addons/mervlan_backups/.mervlan.backup.*.partial.*
/jffs/addons/mervlan_backups/mervlan.backup.*.tar.gz.meta.partial.*
/jffs/addons/mervlan_backups/.mervlan.manual.backup.*.partial.*
/jffs/addons/mervlan_backups/mervlan.manual.backup.*.tar.gz.meta.partial.*
/jffs/addons/mervlan_backups/.recovery_state.sh.partial.*
/jffs/addons/mervlan_backups/.update_state.sh.partial.*
/jffs/addons/mervlan_backups/.recover.sh.partial.*
"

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
HOOKS_CLEAN=1
WORK_DIR=""
SHARED_TMP_FILES=""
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
        /jffs/addons/mervlan_backups|/jffs/addons/mervlan_backups/*|\
        /www/user/mervlan|/www/user/mervlan/*|\
        /www/user/merlin_vlan_manager|/www/user/merlin_vlan_manager/*|\
        /www/user/mervlan-test-run|/www/user/mervlan-test-run/*|\
        /tmp/var/wwwext/mervlan|/tmp/var/wwwext/mervlan/*|\
        /tmp/var/wwwext/merlin_vlan_manager|/tmp/var/wwwext/merlin_vlan_manager/*|\
        /tmp/var/wwwext/mervlan-test-run|/tmp/var/wwwext/mervlan-test-run/*|\
        /tmp/mervlan_tmp|/tmp/mervlan_tmp/*|\
        /tmp/mervlan_staging|/tmp/mervlan_staging/*|\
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
    for _cw_file in $SHARED_TMP_FILES; do
        case "$_cw_file" in
            /jffs/scripts/.mervlan-cleanup.*|/jffs/addons/.mervlan-cleanup.*)
                rm -f "$_cw_file" 2>/dev/null || _cw_rc=1 ;;
        esac
    done
    SHARED_TMP_FILES=""
    if [ -n "$WORK_DIR" ]; then
        case "$WORK_DIR" in
            /tmp/.mervlan-full-cleanup.*."$$".*/work)
                rm -rf "${WORK_DIR%/work}" 2>/dev/null || _cw_rc=1 ;;
            *) _cw_rc=1 ;;
        esac
        WORK_DIR=""
    fi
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
    grep -Eq '^[[:space:]]*(vlanmgr_|mervlan_|merlin_vlan_manager_)' "$CUSTOM_SETTINGS" 2>/dev/null
    case "$?" in
        0) ;;
        1) return 0 ;;
        *) fail "Could not inspect shared metadata: $CUSTOM_SETTINGS"; return 1 ;;
    esac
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
    grep -Eq '^[[:space:]]*(vlanmgr_|mervlan_|merlin_vlan_manager_)' "$CUSTOM_SETTINGS" 2>/dev/null
    case "$?" in
        1) ;;
        *) fail "MerVLAN metadata remains or could not be verified in $CUSTOM_SETTINGS"; return 1 ;;
    esac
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
    hook_has_residue "$_csh_file"
    case "$?" in
        0) ;;
        1) return 0 ;;
        *) fail "Could not inspect shared hook: $_csh_file"; return 1 ;;
    esac
    _csh_base="$(basename "$_csh_file" 2>/dev/null)"
    _csh_tmp="$WORK_DIR/"$_csh_base.markers
    _csh_tmp2="$WORK_DIR/"$_csh_base.legacy
    if ! awk '
        BEGIN { skip=0; malformed=0 }
        /^### >>> MERVLAN START:/ {
            if (skip) malformed=1
            marker=substr($0,length("### >>> MERVLAN START:")+1)
            skip=1; next
        }
        /^### <<< MERVLAN END:/ {
            if (!skip || marker != substr($0,length("### <<< MERVLAN END:")+1)) malformed=1
            skip=0; next
        }
        !skip { print }
        END { if (skip || malformed) exit 42 }
    ' "$_csh_file" >"$_csh_tmp" 2>/dev/null; then
        rm -f "$_csh_tmp" "$_csh_tmp2" 2>/dev/null || :
        fail "Malformed MerVLAN marker block in $_csh_file; shared file left untouched"
        return 1
    fi
    if ! awk '
        # Only a single direct, known legacy command is removable. Do not
        # discard compound commands, quoted prose, or unrelated script lines.
        {
            line=$0
            sub(/^[[:space:]]*/, "", line)
            sub(/[[:space:]]*$/, "", line)
            sub(/^(\/bin\/sh|sh)[[:space:]]+/, "", line)
            if (line ~ /^\/jffs\/addons\/mervlan\/(install[.]sh|functions\/(mervlan_boot_wrap|mervlan_boot|mervlan_manager|service-event-handler)[.]sh)([[:space:]]|$)/) {
                sub(/^[^[:space:]]+/, "", line)
                sub(/^[[:space:]]*/, "", line)
                sub(/[[:space:]]*&$/, "", line)
                sub(/[[:space:]]*2>&1$/, "", line)
                sub(/[[:space:]]*>\/dev\/null$/, "", line)
                sub(/[[:space:]]*<\/dev\/null$/, "", line)
                sub(/[[:space:]]*$/, "", line)
                if (line == "" || line ~ /^(install|shield|manager|cron|boot|enable|apply)$/ || line == "\"$@\"") next
            }
            print
        }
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
    hook_has_residue "$_csh_tmp2"
    if [ "$?" -ne 1 ]; then
        rm -f "$_csh_tmp" "$_csh_tmp2" 2>/dev/null || :
        fail "Ambiguous MerVLAN reference in $_csh_file; shared hook left untouched"
        return 1
    fi
    if ! atomic_replace_shared_file "$_csh_tmp2" "$_csh_file"; then
        rm -f "$_csh_tmp" "$_csh_tmp2" 2>/dev/null || :
        fail "Could not write cleaned hook: $_csh_file"
        return 1
    fi
    rm -f "$_csh_tmp" "$_csh_tmp2" 2>/dev/null || :
    hook_has_residue "$_csh_file"
    if [ "$?" -ne 1 ]; then
        fail "MerVLAN hook content remains or could not be verified in $_csh_file"
        return 1
    fi
    log "[cleanup] Removed MerVLAN hook content from $_csh_file"
}

# User page slots may have been reused. Metadata alone is not ownership.
# Require a recognizable MerVLAN page signature before deleting a shared slot.
mer_vlan_web_page() {
    [ -f "$1" ] && [ ! -L "$1" ] || return 1
    grep -Eq '<title>[[:space:]]*(Merlin VLAN Manager|MerVLAN|MerVLAN Test)[[:space:]]*</title>' "$1" 2>/dev/null || return 1
    grep -Eq 'mervlan[.]asp version=|/((www/)?user)/(mervlan|merlin_vlan_manager|mervlan-test-run)/index[.]html' "$1" 2>/dev/null
}

remove_web_pages() {
    for _rwp_candidate in /www/user/user*.asp; do
        mer_vlan_web_page "$_rwp_candidate" || continue
        if rm -f "$_rwp_candidate" 2>/dev/null; then
            log "[cleanup] Removed MerVLAN web UI page: $_rwp_candidate"
        else
            fail "Could not remove MerVLAN web UI page: $_rwp_candidate"
        fi
    done
    # Do not rewrite or rebind the shared firmware menuTree.js. The reboot
    # reconstructs it and avoids modifying the menu of an unrelated addon.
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

cru_has_owned_jobs() {
    # Known IDs are reserved by MerVLAN; discovered IDs additionally require
    # the existing path-and-ID ownership test.
    if printf '%s\n' "$1" | grep -Eq '#(mervlan_health|MerVLANLiveTestGuard)#[[:space:]]*$'; then
        return 0
    fi
    _chj_extra=$(cru_owned_job_names "$1") || return 2
    for _chj_id in $_chj_extra; do
        cru_id_owned "$_chj_id" && return 0
    done
    return 1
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
    cru_has_owned_jobs "$_rcj_list"
    if [ "$?" -ne 1 ]; then
        fail "A MerVLAN-related CRU entry still appears to be present"
        return 1
    fi
    log "[cleanup] Removed known and discoverable MerVLAN CRU jobs"
}

cleanup_start() {
    case "$1" in ''|*[!0-9]*) return 1 ;; esac
    _cs_stat=$(cat "/proc/$1/stat" 2>/dev/null) || return 1
    case "$_cs_stat" in *') '*) _cs_tail=${_cs_stat##*) } ;; *) return 1 ;; esac
    _cs_start=$(printf '%s\n' "$_cs_tail" | awk '{print $20}')
    case "$_cs_start" in ''|*[!0-9]*) return 1 ;; esac
    printf '%s\n' "$_cs_start"
}

# Recognize direct script invocations only. A command string mentioning an
# addon path is not a process identity. Relative scripts are resolved against
# their process cwd, without executing or sourcing any installed code.
process_record() {
    _pr_pid=$1
    [ "$_pr_pid" != "$$" ] || return 1
    _pr_start=$(cleanup_start "$_pr_pid") || return 1
    _pr_script=$(tr '\000' '\n' 2>/dev/null <"/proc/$_pr_pid/cmdline" | awk '
        NR==1 {
            first=$0; sub(/^.*\//,"",first)
            if (first=="sh" || first=="ash" || first=="dash" || first=="bash") next
            if (first=="busybox") { bb=1; next }
            print $0; exit
        }
        bb && NR==2 { if ($0!="sh" && $0!="ash") exit; next }
        { if ($0 ~ /^-/) exit; print $0; exit }
    ') || return 1
    case "$_pr_script" in
        ''|*[!A-Za-z0-9_./-]*) return 1 ;;
        /*) ;;
        *) _pr_cwd=$(cd "/proc/$_pr_pid/cwd" 2>/dev/null && pwd -P) || return 1
           _pr_script="$_pr_cwd/${_pr_script#./}" ;;
    esac
    case "$_pr_script" in */../*|*/./*|*//*) return 1 ;; esac
    # A second cleaner must reach the fence and report exclusion.
    case "${_pr_script##*/}" in mervlan_full_cleanup.sh) return 1 ;; esac
    case "$_pr_script" in
        /jffs/addons/mervlan/*.sh|/jffs/addons/.mervlan-install-incomplete.*/*.sh|\
        /jffs/addons/.mervlan-install-rollback.*/*.sh|/www/user/mervlan/*.sh|\
        /tmp/var/wwwext/mervlan/*.sh|/tmp/mervlan_tmp/*.sh|\
        /jffs/addons/mervlan_backups/recover.sh|/tmp/mervlan-bootstrap.*/repair.sh|\
        /tmp/mervlan_repair.*/*.sh|/tmp/mervlan_recovery/*.sh) ;;
        /tmp/mervlan_lean.*)
            printf '%s\n' "$_pr_script" | grep -Eq \
                '^/tmp/mervlan_lean\.[0-9]+\.[0-9]+\.[0-9]+/extract/mervlan-[A-Za-z0-9_.-]+/functions/update_mervlan_repair\.sh$' || return 1 ;;
        /tmp/mervlan-sequential-update.*)
            printf '%s\n' "$_pr_script" | grep -Eq \
                '^/tmp/mervlan-sequential-update\.[0-9]+\.[0-9]+/(repair|launch)\.sh$' || return 1 ;;
        /jffs/addons/mervlan_backups/mervlan.repair.*)
            printf '%s\n' "$_pr_script" | grep -Eq \
                '^/jffs/addons/mervlan_backups/mervlan\.repair\.[0-9]+\.[0-9]+\.[0-9]+/recover\.sh$' || return 1 ;;
        /tmp/repair.sh)
            # The documented offline path can also hold unrelated scripts.
            [ -f "$_pr_script" ] && [ ! -L "$_pr_script" ] &&
                sed -n '2p;3q' "$_pr_script" 2>/dev/null |
                grep -Fxq '# Standalone MerVLAN Emergency Repair.' || return 1 ;;
        *) return 1 ;;
    esac
    [ "$(cleanup_start "$_pr_pid")" = "$_pr_start" ] || return 1
    printf '%s:%s:%s\n' "$_pr_pid" "$_pr_start" "$_pr_script"
}

find_mervlan_processes() {
    [ -d /proc ] && [ -r /proc ] && [ -x /proc ] || return 1
    for _fmp_proc in /proc/[0-9]*; do
        [ -r "$_fmp_proc/cmdline" ] || continue
        process_record "${_fmp_proc##*/}" || :
    done
    return 0
}

stop_mervlan_processes() {
    _smp_round=0
    while [ "$_smp_round" -lt 3 ]; do
        _smp_records=$(find_mervlan_processes) || {
            fail "Could not inspect local processes"; return 1;
        }
        [ -n "$_smp_records" ] || return 0
        for _smp_record in $_smp_records; do
            _smp_pid=${_smp_record%%:*}
            # Recheck both the direct script identity and PID start time.
            if [ "$(process_record "$_smp_pid")" = "$_smp_record" ]; then
                kill -TERM "$_smp_pid" 2>/dev/null || :
            fi
        done
        sleep 1
        _smp_round=$((_smp_round + 1))
    done
    _smp_records=$(find_mervlan_processes) || {
        fail "Could not recheck local processes"; return 1;
    }
    [ -z "$_smp_records" ] || {
        fail "MerVLAN processes remain; no forced PID-only termination attempted"
        return 1
    }
    return 0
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

mervlan_discovered_ebtables_chain_name() {
    printf '%s\n' "$1" |
        grep -Eq '^(MERV_TRUNK_eth[0-9]+|_merv_test_[0-9]+)$' 2>/dev/null
}

remove_ebtables_jump() {
    _rej_count=0
    while [ "$_rej_count" -lt 64 ]; do
        "$EBTABLES_BIN" -t filter -D "$@" >/dev/null 2>&1 || return 0
        _rej_count=$((_rej_count + 1))
    done
    fail "Bounded ebtables jump cleanup limit reached"
    return 1
}

teardown_ebtables_chain() {
    _tec_chain="$1"
    [ -n "$EBTABLES_BIN" ] || return 0
    case "$_tec_chain" in
        MERV_QT|MERV_MAC|MERV_DHCP_HOLD) ;;
        *) mervlan_discovered_ebtables_chain_name "$_tec_chain" || return 0 ;;
    esac
    remove_ebtables_jump FORWARD -j "$_tec_chain" || :
    remove_ebtables_jump INPUT -j "$_tec_chain" || :
    case "$_tec_chain" in
        MERV_TRUNK_eth*)
            _tec_port=${_tec_chain#MERV_TRUNK_}
            remove_ebtables_jump FORWARD -p 802_1Q -i "$_tec_port" -j "$_tec_chain" || :
            remove_ebtables_jump FORWARD -p 802_1Q -o "$_tec_port" -j "$_tec_chain" || : ;;
    esac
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
        warn "ebtables unavailable; remaining runtime rules will need reboot"
        return 0
    fi
    _te_list=$("$EBTABLES_BIN" -t filter -L 2>/dev/null) || {
        fail "Could not inspect ebtables rules"; return 1;
    }
    _te_discovered=$(printf '%s\n' "$_te_list" | awk '/^Bridge chain: / { n=$3; sub(/,$/, "", n); if (n != "") print n }')
    for _te_chain in $MERVLAN_EBTABLES_CHAINS; do
        teardown_ebtables_chain "$_te_chain" || :
    done
    for _te_chain in $_te_discovered; do
        mervlan_discovered_ebtables_chain_name "$_te_chain" || continue
        teardown_ebtables_chain "$_te_chain" || :
    done
}

verify_ebtables() {
    [ -n "$EBTABLES_BIN" ] || return 0
    _ve_list=$("$EBTABLES_BIN" -t filter -L 2>/dev/null) || {
        fail "Could not verify ebtables rules"; return 1;
    }
    _ve_residue=0
    _ve_names=$(printf '%s\n' "$_ve_list" | awk '/^Bridge chain: / { n=$3; sub(/,$/, "", n); if (n != "") print n }')
    for _ve_chain in $_ve_names; do
        case "$_ve_chain" in
            MERV_QT|MERV_MAC|MERV_DHCP_HOLD) ;;
            *) mervlan_discovered_ebtables_chain_name "$_ve_chain" || continue ;;
        esac
        fail "MerVLAN ebtables residue remains: $_ve_chain"
        _ve_residue=1
    done
    return "$_ve_residue"
}

sanitize_retained_backup_root() {
    [ "$KEEP_BACKUPS" = "1" ] || return 0
    path_exists "$BACKUP_ROOT" || return 0
    if [ -L "$BACKUP_ROOT" ] || [ ! -d "$BACKUP_ROOT" ]; then
        fail "Backup root is not a normal directory; refusing to follow it: $BACKUP_ROOT"
        return 1
    fi
    for _sbr_pattern in $MERVLAN_BACKUP_STALE_GLOBS
    do
        for _sbr_match in $_sbr_pattern; do
            [ "$_sbr_match" != "$_sbr_pattern" ] ||
                path_exists "$_sbr_match" || continue
            safe_rm_owned_path "$_sbr_match" || :
        done
    done
    log "[cleanup] Retained backup archives/data while removing stale recovery bookkeeping"
}

# DELETE is explicit, but only recognized direct children of the dedicated
# backup root are removed. A foreign file or unusual object is left alone.
delete_retained_backups() {
    path_exists "$BACKUP_ROOT" || return 0
    if [ -L "$BACKUP_ROOT" ] || [ ! -d "$BACKUP_ROOT" ]; then
        fail "Backup root is obstructed; not following or removing it"
        return 1
    fi
    for _drb_item in "$BACKUP_ROOT"/* "$BACKUP_ROOT"/.[!.]* "$BACKUP_ROOT"/..?*; do
        path_exists "$_drb_item" || continue
        case "${_drb_item##*/}" in
            .mervlan.old.*|.mervlan.new.*|.mervlan.repair-retired.*)
                safe_rm_owned_path "$_drb_item" || : ;;
            mervlan.backup.*.tar.gz|mervlan.manual.backup.*.tar.gz|\
            mervlan.backup.*.tar.gz.meta|mervlan.manual.backup.*.tar.gz.meta|\
            .mervlan.backup.*.partial.*|.mervlan.manual.backup.*.partial.*|\
            mervlan.backup.*.tar.gz.meta.partial.*|mervlan.manual.backup.*.tar.gz.meta.partial.*|\
            recover.sh|recovery_state.sh|update_state.sh|\
            .recover.sh.partial.*|.recovery_state.sh.partial.*|.update_state.sh.partial.*|\
            .mervlan.recovery|.mervlan.recovery.tmp.*)
                if [ -f "$_drb_item" ] || [ -L "$_drb_item" ]; then
                    rm -f "$_drb_item" || fail "Could not delete backup item: $_drb_item"
                else
                    fail "Unexpected backup object retained: $_drb_item"
                fi ;;
            *) fail "Unrecognized backup item retained: $_drb_item" ;;
        esac
    done
    rmdir "$BACKUP_ROOT" 2>/dev/null || {
        fail "Backup root not empty or could not be removed"; return 1;
    }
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
        delete_retained_backups || :
    fi
}

remove_owned_paths() {
    remove_persistent_owned_paths
    remove_volatile_owned_paths
}

hook_has_residue() {
    [ -f "$1" ] || return 1
    # 0 = residue, 1 = clean, 2 = inspection error. Comments are preserved.
    _hhr_result=$(awk '
        /^### (>>> MERVLAN START:|<<< MERVLAN END:)/ { found=1; next }
        /^[[:space:]]*#/ { next }
        /\/jffs\/addons\/mervlan([\/[:space:]";]|$)|\/www\/user\/mervlan([\/[:space:]";]|$)|merlin_vlan_manager|mervlan_boot_wrap[.]sh/ { found=1 }
        END { print found ? "yes" : "no" }
    ' "$1" 2>/dev/null) || return 2
    case "$_hhr_result" in yes) return 0 ;; no) return 1 ;; *) return 2 ;; esac
}

verify_cru_jobs() {
    [ -n "$CRU_BIN" ] || return 0
    if ! _vcj_list="$("$CRU_BIN" l 2>/dev/null)"; then
        fail "Could not verify CRU jobs"
        return 1
    fi
    cru_has_owned_jobs "$_vcj_list"
    if [ "$?" -ne 1 ]; then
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
    if [ "$KEEP_BACKUPS" = "0" ] && path_exists "$BACKUP_ROOT"; then
        fail "Backup directory remains after deletion was requested: $BACKUP_ROOT"
        _vc_residue=1
    elif [ "$KEEP_BACKUPS" = "1" ] &&
         [ -d "$BACKUP_ROOT" ] && [ ! -L "$BACKUP_ROOT" ]; then
        for _vc_pattern in $MERVLAN_BACKUP_STALE_GLOBS
        do
            for _vc_match in $_vc_pattern; do
                [ "$_vc_match" != "$_vc_pattern" ] ||
                    path_exists "$_vc_match" || continue
                if path_exists "$_vc_match"; then
                    fail "Stale backup/recovery residue remains: $_vc_match"
                    _vc_residue=1
                fi
            done
        done
    fi
    for _vc_hook in "$SERVICES_START" "$SERVICE_EVENT"; do
        hook_has_residue "$_vc_hook"
        if [ "$?" -ne 1 ]; then
            fail "MerVLAN hook residue remains or cannot be checked in $_vc_hook"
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
    _vc_pids="$(find_mervlan_processes)" || {
        fail "Could not verify local processes"; _vc_residue=1;
    }
    if [ -n "$_vc_pids" ]; then
        fail "MerVLAN processes remain: $_vc_pids"
        _vc_residue=1
    fi
    for _vc_page in /www/user/user*.asp; do
        if mer_vlan_web_page "$_vc_page"; then
            fail "MerVLAN web UI page remains: $_vc_page"
            _vc_residue=1
        fi
    done
    if [ -f "$MENU_TREE_TARGET" ] &&
       grep -Eq 'tabName: "MerVLAN( Test)?"' "$MENU_TREE_TARGET" 2>/dev/null; then
        warn "Remaining firmware menu entry will be cleared by reboot"
    fi
    return "$_vc_residue"
}

# Standalone execution: one foreground shell, one local exclusion fence.
# Exit 0: cleanup succeeded or user cancelled; 2: pre-cleanup refusal;
# 3: incomplete cleanup / interruption / reboot request failed.
FENCE=/tmp/.mervlan-full-uninstall.lock
FENCE_OWNER=""
FENCE_START=""

release_fence() {
    [ -n "$FENCE_OWNER" ] || return 0
    [ "$(cleanup_start "$$")" = "$FENCE_START" ] &&
        [ -d "$FENCE" ] && [ ! -L "$FENCE" ] &&
        [ -f "$FENCE/owner" ] && [ ! -L "$FENCE/owner" ] &&
        [ "$(cat "$FENCE/owner" 2>/dev/null)" = "$FENCE_OWNER" ] &&
        [ "$(LC_ALL=C ls -A "$FENCE" 2>/dev/null)" = owner ] || return 1
    rm -f "$FENCE/owner" || return 1
    if ! rmdir "$FENCE"; then
        # Keep the owner record if an unexpected entry prevents release.
        if [ -d "$FENCE" ] && [ ! -L "$FENCE" ] && ! path_exists "$FENCE/owner"; then
            (set -C; printf '%s\n' "$FENCE_OWNER" >"$FENCE/owner") 2>/dev/null || :
        fi
        return 1
    fi
    FENCE_OWNER=""
    FENCE_START=""
}

finish_local() {
    _fl_rc=0
    cleanup_work || _fl_rc=1
    release_fence || _fl_rc=1
    [ "$_fl_rc" -eq 0 ] || log "[cleanup] Could not fully release private cleanup state; reboot before retrying."
    return "$_fl_rc"
}

on_exit() {
    _oe_rc=$?
    trap - 0
    if ! finish_local; then _oe_rc=3; fi
    exit "$_oe_rc"
}

on_interrupt() {
    trap '' HUP INT TERM
    log "[cleanup] Interrupted; cleanup is incomplete. Reboot before retrying."
    # Do not start another cleaner while interrupted child work may settle.
    # The fence is volatile and will disappear on reboot.
    FENCE_OWNER=""
    exit 3
}

prepare_local() {
    # Re-exec once from a private file, so an installed source can be removed.
    # The PID is unchanged by exec. No environment flag grants execution.
    case "$0" in
        /tmp/.mervlan-full-cleanup.*."$$".*/cleaner.sh)
            _pl_dir=${0%/*}
            [ "${_pl_dir#/tmp/}" = "${_pl_dir##*/}" ] &&
            [ -d "$_pl_dir" ] && [ ! -L "$_pl_dir" ] &&
            [ -f "$0" ] && [ ! -L "$0" ] || return 1
            WORK_DIR="$_pl_dir/work"
            mkdir "$WORK_DIR" || { WORK_DIR=""; return 1; }
            return 0 ;;
    esac
    cleanup_script_candidate "$0" || return 1
    _pl_stamp=$(date +%s) || return 1
    case "$_pl_stamp" in ''|*[!0-9]*) return 1 ;; esac
    _pl_try=0
    while [ "$_pl_try" -lt 10 ]; do
        _pl_dir="/tmp/.mervlan-full-cleanup.$_pl_stamp.$$.$_pl_try"
        if mkdir "$_pl_dir" 2>/dev/null; then
            if cp "$0" "$_pl_dir/cleaner.sh" && chmod 700 "$_pl_dir/cleaner.sh" &&
               cmp "$0" "$_pl_dir/cleaner.sh" >/dev/null 2>&1 &&
               /bin/sh -n "$_pl_dir/cleaner.sh"; then
                exec /bin/sh "$_pl_dir/cleaner.sh" "$@"
            fi
            rm -f "$_pl_dir/cleaner.sh"
            rmdir "$_pl_dir" 2>/dev/null || :
            return 1
        fi
        _pl_try=$((_pl_try + 1))
    done
    return 1
}

claim_fence() {
    _cf_start=$(cleanup_start "$$") || return 1
    _cf_now=$(date +%s) || return 1
    case "$_cf_now" in ''|*[!0-9]*) return 1 ;; esac
    if ! mkdir "$FENCE" 2>/dev/null; then
        log "[cleanup] Another cleaner is running, or a stale cleanup fence remains. Reboot before retrying a stale fence."
        return 1
    fi
    _cf_nonce=${WORK_DIR%/work}
    _cf_nonce=${_cf_nonce##*.mervlan-full-cleanup.}
    _cf_owner=$(printf 'pid=%s\nproc_start_time=%s\nowner_nonce=%s\ncreated=%s\nheartbeat=%s\n' \
        "$$" "$_cf_start" "$_cf_nonce" "$_cf_now" "$_cf_now")
    if ! printf '%s\n' "$_cf_owner" >"$FENCE/owner"; then
        rm -f "$FENCE/owner" 2>/dev/null || :
        rmdir "$FENCE" 2>/dev/null || :
        return 1
    fi
    FENCE_OWNER=$_cf_owner
    FENCE_START=$_cf_start
}

# Historical read-only test seam (never enters destructive execution).
if [ "${1:-}" = --mervlan-cleanup-test-cru-parser ]; then
    cru_owned_job_names "$(cat)"
    exit $?
fi

cleanup_main() {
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
    prepare_local "$@" || { log "[cleanup] Cannot prepare a private file-based cleaner."; exit 2; }
    trap 'on_exit' 0
    trap 'on_interrupt' HUP INT TERM

    log "MerVLAN FULL CLEANUP - LOCAL DEVICE ONLY. Configured nodes are NOT contacted."
    log "Cleanup stops identified MerVLAN operations, including Install, Update, Repair, Recovery and Uninstall."
    log "Keeping backups preserves completed archives; abandoned transaction staging is removed."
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
    claim_fence || { log "[cleanup] Could not acquire local cleanup fence."; exit 2; }

    log ""
    log "[cleanup] Starting destructive local cleanup"
    # Disable relaunch sources before stopping MerVLAN processes. Ambiguous shared
    # hooks are never rewritten, and persistent code is retained in that case.
    HOOKS_CLEAN=1
    clean_shared_hook_file "$SERVICE_EVENT" || HOOKS_CLEAN=0
    clean_shared_hook_file "$SERVICES_START" || HOOKS_CLEAN=0
    remove_cru_jobs || HOOKS_CLEAN=0
    if ! stop_mervlan_processes; then
        fail "Cleanup stopped before removing code or runtime rules; live work may remain"
    elif [ "$HOOKS_CLEAN" -ne 1 ]; then
        fail "MerVLAN code and runtime removal skipped because shared hook or cron cleanup was not safe"
    else
        teardown_ebtables || :
        remove_web_pages || :
        metadata_remove_all || :
        remove_owned_paths
    fi

    # Repair/Recovery may have left useful evidence in /tmp. Do not require
    # parsing those historical formats or discard them before a user can inspect.
    # Reboot clears these volatile workspaces.
    for _evidence in /tmp/mervlan_recovery /tmp/mervlan_repair.* /tmp/mervlan_carrier_snap.*; do
        path_exists "$_evidence" || continue
        log "[cleanup] Volatile recovery/repair material left for reboot: $_evidence"
    done

    log ""
    log "[cleanup] Verifying cleanup"
    verify_cleanup || :
    finish_local || FAILURES=$((FAILURES + 1))
    # Housekeeping completed synchronously. Do not run it twice on exit.
    trap - 0 HUP INT TERM

    log ""
    log "======================================================================"
    if [ "$FAILURES" -eq 0 ]; then
        log " MerVLAN persistent cleanup completed successfully."
        _result=0
    else
        log " MerVLAN cleanup completed with $FAILURES error(s)."
        log " Review the messages above before reinstalling MerVLAN."
        _result=3
    fi
    [ "$WARNINGS" -gt 0 ] && log " Additional warnings: $WARNINGS"
    if [ "$KEEP_BACKUPS" = 1 ]; then
        if path_exists "$BACKUP_ROOT"; then
            log " Retained backup material preserved in: $BACKUP_ROOT"
        else
            log " No retained backup directory is present."
        fi
    elif path_exists "$BACKUP_ROOT"; then
        log " Backup removal incomplete; remaining material: $BACKUP_ROOT"
    else
        log " Backup directory is absent."
    fi
    log "======================================================================"
    log ""
    log "IMPORTANT: A reboot is required to complete the full uninstallation of MerVLAN."
    log "Reboot clears remaining firmware-managed VLAN, bridge, menu and temporary state."
    if [ "$_result" -ne 0 ]; then
        log "Cleanup reported errors. Reboot does not resolve persistent cleanup failures; inspect before reinstalling."
    fi
    if [ "$NO_REBOOT" = 0 ]; then
        printf 'Do you want to reboot now? [y/N]: '
        IFS= read -r _answer || _answer=
        case "$_answer" in
            y|Y|yes|YES|Yes)
                log "[cleanup] Reboot requested."
                sync && reboot || { log "[cleanup] Reboot command failed."; _result=3; } ;;
            *) log "[cleanup] Reboot not requested. Please reboot manually before reinstalling MerVLAN." ;;
        esac
    fi
    exit "$_result"
}

cleanup_main "$@"
