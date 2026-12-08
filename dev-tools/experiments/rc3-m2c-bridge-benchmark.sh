#!/bin/sh
# 3-repetition original-vs-candidate benchmark for R3-M2c-R1.
# Compares pinned published HEAD (8abb4352792fe18f426b32174754154e68d4aae9)
# against the working-tree settings/lib_br0_guard.sh and
# functions/mervlan_manager.sh using identical supporting libraries.
#
# Usage: sh dev-tools/experiments/rc3-m2c-bridge-benchmark.sh [orig_ref]

set -u

REPO=$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd) || exit 1
ORIG_REF="${1:-8abb4352792fe18f426b32174754154e68d4aae9}"
WORK="${TMPDIR:-/tmp}/merv-m2c-r1-bench.$$"
umask 077
mkdir -p "$WORK/bin_real" "$WORK/bin_cnt" "$WORK/orig" "$WORK/cand" "$WORK/ssh" || exit 1
trap 'rm -rf "$WORK"' 0 1 2 3 15

REAL_AWK=$(command -v awk)
REAL_SED=$(command -v sed)
REAL_PY=$(command -v python3 2>/dev/null || printf '')
COUNTS_FILE="$WORK/counts.log"
export COUNTS_FILE

now_ms() {
  if [ -n "$REAL_PY" ]; then
    "$REAL_PY" -c 'import time; print(int(time.monotonic()*1000))'
  else
    "$REAL_AWK" '{ printf "%d\n", $1 * 1000 }' /proc/uptime
  fi
}

git -C "$REPO" show "${ORIG_REF}:settings/lib_br0_guard.sh" > "$WORK/orig/lib_br0_guard.sh" || exit 1
git -C "$REPO" show "${ORIG_REF}:functions/mervlan_manager.sh" > "$WORK/orig/mervlan_manager.sh" || exit 1

extract_fn() {
  "$REAL_AWK" -v n="$2" '
    { sub(/\r$/, "") }
    $0 ~ ("^" n "\\(\\)[[:space:]]*\\{") { on=1 }
    on { print }
    on && (/^}$/ || ($0 ~ ("^" n "\\(\\)") && /; }$/)) { exit }
  ' "$1" > "$3" || exit 1
}

build_mgr_bundle() {
  _src="$1"; _dst="$2"
  : > "$_dst"
  for _fn in normalize_basic normalize_iface normalize_ssid to_lower \
    merv_manager_inventory_file_is_current merv_manager_inventory_prepare \
    validate_configuration wait_for_interface iface_exists is_number \
    ssid_configured_for_iface is_internal_vap is_wl_iface is_native_radio \
    validate_vlan_id remove_from_all_bridges member_of_bridge_brctl_fallback \
    member_of_bridge_sysfs member_of_bridge verify_interface_binding \
    attach_to_bridge note_bound_iface queue_watch iface_bound find_if_by_ssid \
    find_if_by_ssid_any bind_configured_ssids merv_manager_final_security_check \
    merv_manager_settle_observe merv_manager_corrective_pass; do
    extract_fn "$_src" "$_fn" "$WORK/tmp_fn.sh"
    "$REAL_SED" 's#/sys/class/net#${MERV_SYS_CLASS_NET_ROOT}#g' "$WORK/tmp_fn.sh" >> "$_dst"
  done
}

build_mgr_bundle "$WORK/orig/mervlan_manager.sh" "$WORK/orig/mgr.sh"
build_mgr_bundle "$REPO/functions/mervlan_manager.sh" "$WORK/cand/mgr.sh"

make_dev_bins() {
  _dir="$1"; _count="$2"
  _log=""
  [ "$_count" = 1 ] && _log='printf "PROC:%s\n" "$_tag" >> "$COUNTS_FILE"'

  cat > "$_dir/brctl" <<EOF
#!/bin/sh
_tag="brctl:\${1:-}"
$_log
case "\${1:-}" in
  show) printf '%s\n' "\$FAKE_BRCTL_SHOW" ;;
  addif) [ -d "\$MERV_SYS_CLASS_NET_ROOT/\$2/brif" ] && : > "\$MERV_SYS_CLASS_NET_ROOT/\$2/brif/\$3" ;;
  delif) rm -f "\$MERV_SYS_CLASS_NET_ROOT/\$2/brif/\$3" ;;
esac
exit 0
EOF
  cat > "$_dir/ebtables" <<EOF
#!/bin/sh
_tag="ebtables"
$_log
case "\$*" in
  *"-L --Lx"*|*"-t filter -L"*) printf '%s\n' "\$FAKE_EBTABLES_DUMP" ;;
esac
exit 0
EOF
  cat > "$_dir/wl" <<EOF
#!/bin/sh
_tag="wl:\${3:-}"
$_log
exit 0
EOF
  cat > "$_dir/ip" <<EOF
#!/bin/sh
_tag="ip"
$_log
exit 0
EOF
  cat > "$_dir/nvram" <<EOF
#!/bin/sh
_tag="nvram:\${1:-}"
$_log
[ "\${1:-}" = show ] && /bin/cat "\$FAKE_NVRAM_FILE"
exit 0
EOF
  chmod 700 "$_dir/brctl" "$_dir/ebtables" "$_dir/wl" "$_dir/ip" "$_dir/nvram"
}

make_dev_bins "$WORK/bin_real" 0
make_dev_bins "$WORK/bin_cnt" 1

for _cmd in awk sed tr head sort wc grep expr cat readlink; do
  _real=$(command -v "$_cmd") || continue
  cat > "$WORK/bin_cnt/$_cmd" <<EOF
#!/bin/sh
printf 'PROC:%s\n' '$_cmd' >> "\$COUNTS_FILE"
exec '$_real' "\$@"
EOF
  chmod 700 "$WORK/bin_cnt/$_cmd"
done

make_fixture() {
  _mode="$1"
  _sfile="$WORK/settings_${_mode}.json"
  _nfile="$WORK/nvram_${_mode}.raw"
  cp "$REPO/settings/settings.json" "$_sfile"
  case "$_mode" in
    xt8_main)
      "$REAL_SED" -i \
        -e 's/"SSID_01": "unused-placeholder"/"SSID_01": "IoT_Net"/' \
        -e 's/"SSID_02": "unused-placeholder"/"SSID_02": "Guest_Net"/' \
        -e 's/"SSID_03": "unused-placeholder"/"SSID_03": "Dormant_Net"/' \
        -e 's/"VLAN_01": "none"/"VLAN_01": "10"/' \
        -e 's/"VLAN_02": "none"/"VLAN_02": "20"/' \
        -e 's/"VLAN_03": "none"/"VLAN_03": "30"/' \
        -e 's/"ETH1_VLAN": "none"/"ETH1_VLAN": "10"/' \
        -e 's/"ETH2_VLAN": "none"/"ETH2_VLAN": "trunk"/' \
        "$_sfile"
      cat > "$_nfile" <<'NVRAM'
wl0_ssid=HomeMain
wl0_ifname=wl0
wl1_ssid=HomeMain
wl1_ifname=wl1
wl2_ssid=HomeMain5G2
wl2_ifname=wl2
wl0.1_ssid=IoT_Net
wl0.1_ifname=wl0.1
wl0.1_bss_enabled=1
wl1.1_ssid=IoT_Net
wl1.1_ifname=wl1.1
wl1.1_bss_enabled=1
wl0.2_ssid=Guest_Net
wl0.2_ifname=wl0.2
wl0.2_bss_enabled=1
wl1.2_ssid=Dormant_Net
wl1.2_ifname=wl1.2
wl1.2_bss_enabled=0
wl0.3_ssid=
wl0.3_ifname=wl0.3
wl1.3_ssid=
wl1.3_ifname=wl1.3
wl2.1_ssid=Backhaul
wl2.1_ifname=wl2.1
wl2.2_ssid=
wl2.2_ifname=wl2.2
wl2.3_ssid=
wl2.3_ifname=wl2.3
NVRAM
      ;;
    xt8_node)
      "$REAL_SED" -i \
        -e 's/"SSID_01": "unused-placeholder"/"SSID_01": "IoT_Net"/' \
        -e 's/"SSID_02": "unused-placeholder"/"SSID_02": "Guest_Net"/' \
        -e 's/"SSIDassign_01": "MAIN,none,none,none,none,none,none,none,none,none,none"/"SSIDassign_01": "MAIN,NODE1,none,none,none,none,none,none,none,none,none"/' \
        -e 's/"SSIDassign_02": "MAIN,none,none,none,none,none,none,none,none,none,none"/"SSIDassign_02": "MAIN,NODE1,none,none,none,none,none,none,none,none,none"/' \
        -e 's/"VLAN_01": "none"/"VLAN_01": "10"/' \
        -e 's/"VLAN_02": "none"/"VLAN_02": "20"/' \
        -e 's/"NODE1_ETH1_VLAN": "none"/"NODE1_ETH1_VLAN": "10"/' \
        "$_sfile"
      cat > "$_nfile" <<'NVRAM'
wl0_ssid=HomeMain
wl0_ifname=wl0
wl1_ssid=HomeMain
wl1_ifname=wl1
wl0.1_ssid=IoT_Net
wl0.1_ifname=wl0.1
wl0.1_bss_enabled=1
wl0.2_ssid=Guest_Net
wl0.2_ifname=wl0.2
wl0.2_bss_enabled=1
wl1.1_ssid=
wl1.1_ifname=wl1.1
wl1.2_ssid=
wl1.2_ifname=wl1.2
wl2.1_ssid=
wl2.1_ifname=wl2.1
NVRAM
      ;;
  esac
}

make_fixture xt8_main
make_fixture xt8_node

run_suite() {
  _which="$1"
  _mode="$2"
  _inst="$3"
  (
    if [ "$_inst" = 1 ]; then
      PATH="$WORK/bin_cnt:$PATH"
    else
      PATH="$WORK/bin_real:$PATH"
    fi
    export PATH
    MERV_BASE="$REPO"
    MERV_SYS_CLASS_NET_ROOT="$WORK/sys_${_which}_${_mode}_${_inst}"
    MERV_NVRAM_INVENTORY_ROOT="$WORK/inv_${_which}_${_mode}_${_inst}"
    MERV_NVRAM_INVENTORY_SCOPE="b_${_which}_${_mode}"
    MERV_SSH_TMPDIR="$WORK/ssh"
    MERV_MAC_CHAIN=MERV_MAC MERV_QT_CHAIN=MERV_QT MERV_DHCP_HOLD_CHAIN=MERV_DHCP_HOLD
    MERV_MAC_DB_ACTIVE="$WORK/mac.db" MERV_MAC_DB_JFFS="$WORK/mac.jffs.db"
    MERV_MAC_OVERRIDE_DB="$WORK/ovr.db" MERV_MAC_SHIELD_DEBUG_FLAG="$WORK/off"
    : > "$MERV_MAC_DB_ACTIVE"; : > "$MERV_MAC_OVERRIDE_DB"
    SETTINGS_FILE="$WORK/settings_${_mode}.json"
    HW_SETTINGS_FILE="$SETTINGS_FILE"
    FAKE_NVRAM_FILE="$WORK/nvram_${_mode}.raw"
    DRY_RUN=no DEFAULT_BRIDGE=br0 UPLINK_PORT=eth0 ENABLE_NATIVE_SSID=0
    MODEL=XT8 PRODUCTID=XT8 MAX_SSIDS=12 ETH_PORTS="eth1 eth2 eth3"
    case "$_mode" in
      xt8_main) NODE_ID=none MERV_NODE_ID=none ;;
      xt8_node) NODE_ID=1 MERV_NODE_ID=1 ;;
    esac
    export MERV_BASE MERV_SYS_CLASS_NET_ROOT MERV_NVRAM_INVENTORY_ROOT MERV_NVRAM_INVENTORY_SCOPE \
      MERV_SSH_TMPDIR SETTINGS_FILE HW_SETTINGS_FILE FAKE_NVRAM_FILE NODE_ID MERV_NODE_ID \
      MAX_SSIDS ETH_PORTS DRY_RUN DEFAULT_BRIDGE UPLINK_PORT ENABLE_NATIVE_SSID

    rm -rf "$MERV_SYS_CLASS_NET_ROOT" "$MERV_NVRAM_INVENTORY_ROOT"
    mkdir -p "$MERV_SYS_CLASS_NET_ROOT/br0/brif" "$MERV_NVRAM_INVENTORY_ROOT"
    for _e in $ETH_PORTS eth0; do mkdir -p "$MERV_SYS_CLASS_NET_ROOT/$_e"; done
    for _v in 10 20 30; do mkdir -p "$MERV_SYS_CLASS_NET_ROOT/br$_v/brif"; done
    for _w in wl0 wl1 wl2 wl0.1 wl0.2 wl0.3 wl1.1 wl1.2 wl1.3 wl2.1 wl2.2 wl2.3; do
      mkdir -p "$MERV_SYS_CLASS_NET_ROOT/$_w"
    done
    setup_healthy_sysfs() {
      rm -f "$MERV_SYS_CLASS_NET_ROOT"/br*/brif/*
      case "$_mode" in
        xt8_main)
          rmdir "$MERV_SYS_CLASS_NET_ROOT/wl1.2" 2>/dev/null || :
          : > "$MERV_SYS_CLASS_NET_ROOT/br10/brif/wl0.1"
          : > "$MERV_SYS_CLASS_NET_ROOT/br10/brif/wl1.1"
          : > "$MERV_SYS_CLASS_NET_ROOT/br20/brif/wl0.2"
          : > "$MERV_SYS_CLASS_NET_ROOT/br10/brif/eth1"
          : > "$MERV_SYS_CLASS_NET_ROOT/br0/brif/wl0"
          : > "$MERV_SYS_CLASS_NET_ROOT/br0/brif/wl1"
          : > "$MERV_SYS_CLASS_NET_ROOT/br0/brif/wl2"
          : > "$MERV_SYS_CLASS_NET_ROOT/br0/brif/eth3"
          WATCH_IFACES="wl0.1,10 wl1.1,10 wl0.2,20 eth1,10"
          ;;
        xt8_node)
          : > "$MERV_SYS_CLASS_NET_ROOT/br10/brif/wl0.1"
          : > "$MERV_SYS_CLASS_NET_ROOT/br20/brif/wl0.2"
          : > "$MERV_SYS_CLASS_NET_ROOT/br10/brif/eth1"
          : > "$MERV_SYS_CLASS_NET_ROOT/br0/brif/wl0"
          : > "$MERV_SYS_CLASS_NET_ROOT/br0/brif/wl1"
          : > "$MERV_SYS_CLASS_NET_ROOT/br0/brif/eth2"
          : > "$MERV_SYS_CLASS_NET_ROOT/br0/brif/eth3"
          WATCH_IFACES="wl0.1,10 wl0.2,20 eth1,10"
          ;;
      esac
    }
    setup_healthy_sysfs

    LIB_NODE_JOBS_LOADED=1
    . "$REPO/settings/lib_identity.sh"
    . "$REPO/settings/lib_json.sh"
    . "$REPO/settings/lib_radio.sh"
    . "$REPO/settings/lib_ssid_filter.sh"
    . "$REPO/settings/lib_mervqt.sh"
    . "$REPO/settings/mac_shield_snapshot.sh"
    if [ "$_which" = orig ]; then
      . "$WORK/orig/lib_br0_guard.sh"
      . "$WORK/orig/mgr.sh"
    else
      . "$REPO/settings/lib_br0_guard.sh"
      . "$WORK/cand/mgr.sh"
    fi

    info() { :; }; warn() { :; }; error() { :; }
    track_change() { :; }; ebt_quarantine_release() { :; }
    ensure_vlan_bridge() { mkdir -p "$MERV_SYS_CLASS_NET_ROOT/br$1/brif"; }
    rc_queue_has() { return 1; }; rc_proc_busy() { return 1; }
    merv_guard_tick() { return 0; }
    ebt_quarantine_ensure_expected_rules() { merv_qt_verify_exact; }
    merv_dhcp_hold_enforce() { merv_dhcp_hold_rules_present; }
    ssid_filter_init "$NODE_ID"

    _exp_qt=$(merv_qt_expected_iface_vid_list 2>/dev/null)
    FAKE_EBTABLES_DUMP=$(
      printf '%s\n' \
        'ebtables -t filter -N MERV_DHCP_HOLD' \
        'ebtables -t filter -A FORWARD -j MERV_DHCP_HOLD' \
        'ebtables -t filter -A INPUT -j MERV_DHCP_HOLD' \
        'ebtables -t filter -A MERV_DHCP_HOLD -p IPv4 --ip-proto udp --ip-dport 67 -j DROP' \
        'ebtables -t filter -N MERV_MAC' \
        'ebtables -t filter -A FORWARD -j MERV_MAC' \
        'ebtables -t filter -A INPUT -j MERV_MAC' \
        'ebtables -t filter -N MERV_QT' \
        'ebtables -t filter -A FORWARD -j MERV_QT' \
        'ebtables -t filter -A INPUT -j MERV_QT'
      printf '%s\n' "$_exp_qt" | "$REAL_AWK" 'NF==2 { print "ebtables -t filter -A MERV_QT -i " $1 " --logical-in br0 -j DROP" }'
    )
    FAKE_BRCTL_SHOW=$(printf '%s\n' \
      'bridge name     bridge id               STP enabled     interfaces' \
      'br0             8000.000000000001       no              wl0' \
      '                                                        wl1' \
      'br10            8000.000000000010       no              eth0.10' \
      '                                                        wl0.1' \
      '                                                        eth1' \
      'br20            8000.000000000020       no              eth0.20' \
      '                                                        wl0.2')
    export FAKE_EBTABLES_DUMP FAKE_BRCTL_SHOW

    if [ "$_inst" = 1 ]; then
      eval "$( "$REAL_AWK" '/^json_get_section2_value\(\)/{on=1} on{sub(/^json_get_section2_value/,"_orig_jg2"); print} on&&/^}$/{exit}' "$REPO/settings/lib_json.sh" )"
      json_get_section2_value() { printf 'FN:getter\n' >> "$COUNTS_FILE"; _orig_jg2 "$@"; }
      eval "$( "$REAL_AWK" '/^json_get_scalar\(\)/{on=1} on{sub(/^json_get_scalar/,"_orig_jgs"); print} on&&/^}$/{exit}' "$REPO/settings/lib_json.sh" )"
      json_get_scalar() { printf 'FN:getter\n' >> "$COUNTS_FILE"; _orig_jgs "$@"; }
      eval "$( "$REAL_AWK" '/^merv_effective_eth_vlan\(\)/{on=1} on{sub(/^merv_effective_eth_vlan/,"_orig_meev"); print} on&&/^}$/{exit}' "$REPO/settings/lib_json.sh" )"
      merv_effective_eth_vlan() { printf 'FN:eth_eff\n' >> "$COUNTS_FILE"; _orig_meev "$@"; }
    fi

    merv_iface_vid_cache_disable >/dev/null 2>&1
    merv_nvram_inventory_read >/dev/null 2>&1

    bench_case() {
      _cname="$1"; _code="$2"
      if [ "$_inst" = 0 ]; then
        _t_list=""
        for _rep in 1 2 3; do
          _t0=$(now_ms)
          eval "$_code" >/dev/null 2>&1 || :
          _t1=$(now_ms)
          _dt=$((_t1 - _t0))
          _t_list="${_t_list}${_t_list:+,}${_dt}"
        done
        _med=$(printf '%s\n' "$_t_list" | tr ',' '\n' | sort -n | sed -n '2p')
        printf 'TIME|%s|%s|%s|%s|%s\n' "$_mode" "$_which" "$_cname" "$_med" "$_t_list"
      else
        : > "$COUNTS_FILE"
        eval "$_code" >/dev/null 2>&1 || :
        "$REAL_AWK" -v m="$_mode" -v w="$_which" -v c="$_cname" '
          /^PROC:/ {
            tot++
            split($0, a, ":")
            p[a[2]]++
            if (a[2] == "brctl" && a[3] == "show") bshow++
            if (a[2] == "brctl" && a[3] == "delif") bdel++
          }
          /^FN:getter$/ { get++ }
          /^FN:eth_eff$/ { eeff++ }
          END {
            printf "CNT|%s|%s|%s|procs=%d|awk=%d|sed=%d|tr=%d|head=%d|brctl=%d(show=%d,del=%d)|getters=%d|eth_eff=%d\n",
              m, w, c, tot+0, p["awk"]+0, p["sed"]+0, p["tr"]+0, p["head"]+0, p["brctl"]+0, bshow+0, bdel+0, get+0, eeff+0
          }
        ' "$COUNTS_FILE"
      fi
    }

    bench_case "final_healthy_1x" 'setup_healthy_sysfs; merv_manager_final_security_check'
    bench_case "final_failed_1x" 'setup_healthy_sysfs; rm -f "$MERV_SYS_CLASS_NET_ROOT/br10/brif/eth1"; : > "$MERV_SYS_CLASS_NET_ROOT/br0/brif/eth1"; merv_manager_final_security_check; setup_healthy_sysfs'
    bench_case "settle_3x_healthy" 'setup_healthy_sysfs; merv_manager_settle_observe; merv_manager_settle_observe; merv_manager_settle_observe'
    bench_case "corrective_healthy" 'setup_healthy_sysfs; merv_manager_corrective_pass'
    bench_case "pass2_bind_ssids" 'setup_healthy_sysfs; BOUND_IFACES=""; WATCH_IFACES=""; WATCHDOG_QUEUE_LOG=1; bind_configured_ssids'
    bench_case "bridge_brctl_fallback" 'rm -f "$MERV_SYS_CLASS_NET_ROOT/br10/brif/eth1"; merv_exact_bridge_membership eth1 10; : > "$MERV_SYS_CLASS_NET_ROOT/br10/brif/eth1"'
  )
}

for _m in xt8_main xt8_node; do
  run_suite orig "$_m" 0
  run_suite cand "$_m" 0
  run_suite orig "$_m" 1
  run_suite cand "$_m" 1
done
