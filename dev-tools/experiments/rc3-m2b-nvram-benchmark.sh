#!/bin/sh
# Lightweight 3-repetition W3-W7 benchmark for R3-M2b / R3-M2b-R1.
# Usage: sh dev-tools/experiments/rc3-m2b-nvram-benchmark.sh <orig_snapshot> [cand_snapshot]

set -u

REPO=$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd) || exit 1
ORIG="${1:-}"
CAND="${2:-$REPO/settings/mac_shield_snapshot.sh}"
if [ -z "$ORIG" ] || [ ! -f "$ORIG" ] || [ ! -f "$CAND" ]; then
  printf 'Usage: %s <orig_snapshot> [cand_snapshot]\n' "$0" >&2
  exit 2
fi

WORK="${TMPDIR:-/tmp}/merv-m2b-r1-bench.$$"
mkdir -p "$WORK/bbin" "$WORK/cbin" "$WORK/inv_orig" "$WORK/inv_cand" "$WORK/ssh" || exit 1
trap 'rm -rf "$WORK"' 0 1 2 3 15

BB=$(which busybox 2>/dev/null || printf '/bin/busybox')
for app in awk sed tr wc head cat mv chmod rm mkdir grep sort cut date; do
  ln -s "$BB" "$WORK/bbin/$app"
done

cat > "$WORK/bbin/nvram" <<'EOF'
#!/bin/sh
[ "${1:-}" = show ] || exit 2
cat "$NVRAM_FIXTURE"
EOF
chmod +x "$WORK/bbin/nvram"

cat > "$WORK/cbin/nvram" <<'EOF'
#!/bin/sh
[ "${1:-}" = show ] || exit 2
printf 'nvram_show\n' >> "$COUNT_FILE"
cat "$NVRAM_FIXTURE"
EOF
chmod +x "$WORK/cbin/nvram"

for cmd in awk sed tr wc head cat mv; do
  cat > "$WORK/cbin/$cmd" <<EOF
#!/bin/sh
printf '%s\n' "$cmd" >> "\$COUNT_FILE"
exec "$WORK/bbin/$cmd" "\$@"
EOF
  chmod +x "$WORK/cbin/$cmd"
done

build_nvram() {
  _out="$1"; _extra_wl="$2"; _extra_unrel="$3"
  {
    printf 'wl0_ssid=Main24\nwl0_ifname=eth4\n'
    printf 'wl1_ssid=Main5G1\nwl1_ifname=eth5\n'
    printf 'wl2_ssid=Main5G2\nwl2_ifname=eth6\n'
    printf 'wl0.1_ssid=IoT\nwl0.1_ifname=wl0.1\nwl0.1_bss_enabled=1\n'
    printf 'wl0.2_ssid=Guest Net\nwl0.2_ifname=wl0.2\nwl0.2_bss_enabled=1\n'
    printf 'wl0.3_ssid=Work=VLAN\nwl0.3_ifname=wl0.3\nwl0.3_bss_enabled=1\n'
    printf 'wl1.1_ssid=IoT\nwl1.1_ifname=wl1.1\nwl1.1_bss_enabled=1\n'
    printf 'wl1.2_ssid=Guest Net\nwl1.2_ifname=wl1.2\nwl1.2_bss_enabled=1\n'
    printf 'wl1.3_ssid=Kids\\Net\nwl1.3_ifname=wl1.3\nwl1.3_bss_enabled=1\n'
    printf 'wl2.1_ssid=IoT\nwl2.1_ifname=wl2.1\nwl2.1_bss_enabled=0\n'
    printf 'wl2.2_ssid=Cam "Front"\nwl2.2_ifname=wl2.2\nwl2.2_bss_enabled=1\n'
    printf 'wl2.3_ssid=CaseOnlyGuest\nwl2.3_ifname=wl2.3\nwl2.3_bss_enabled=1\n'
    _k=4
    while [ "$_k" -le "$_extra_wl" ]; do
      printf 'wl0.%d_ssid=ExtraSSID_%02d\nwl0.%d_ifname=wl0.%d\nwl0.%d_bss_enabled=1\n' "$_k" "$_k" "$_k" "$_k" "$_k"
      printf 'wl1.%d_ssid=ExtraSSID_%02d\nwl1.%d_ifname=wl1.%d\nwl1.%d_bss_enabled=1\n' "$_k" "$_k" "$_k" "$_k" "$_k"
      _k=$((_k + 1))
    done
    printf 'size: 65432\n'
    _u=1
    while [ "$_u" -le "$_extra_unrel" ]; do
      printf 'unrelated_key_%04d=value_%04d\n' "$_u" "$_u"
      _u=$((_u + 1))
    done
  } > "$_out"
}

build_nvram "$WORK/nvram_xt8.raw" 3 4500
build_nvram "$WORK/nvram_large.raw" 16 4500

cat > "$WORK/settings_xt8_main.json" <<'EOF'
{
  "Hardware": {
    "MAX_SSIDS": "12"
  },
  "Limits": {
    "MAX_SSID_CAP": "16"
  },
  "WiFi": {
    "SSIDs": {
      "SSID_01": "IoT",
      "SSID_02": "Guest Net",
      "SSID_03": "Work=VLAN",
      "SSID_04": "Kids\\Net",
      "SSID_05": "unused-placeholder",
      "SSID_06": "unused-placeholder",
      "SSID_07": "unused-placeholder",
      "SSID_08": "unused-placeholder",
      "SSID_09": "unused-placeholder",
      "SSID_10": "unused-placeholder",
      "SSID_11": "unused-placeholder",
      "SSID_12": "unused-placeholder"
    },
    "SSIDassign": {
      "SSIDassign_01": "MAIN,NODE1,none,none",
      "SSIDassign_02": "MAIN,NODE1,none,none",
      "SSIDassign_03": "MAIN,none,none,none",
      "SSIDassign_04": "none,NODE1,none,none",
      "SSIDassign_05": "MAIN,none,none,none",
      "SSIDassign_06": "MAIN,none,none,none",
      "SSIDassign_07": "MAIN,none,none,none",
      "SSIDassign_08": "MAIN,none,none,none",
      "SSIDassign_09": "MAIN,none,none,none",
      "SSIDassign_10": "MAIN,none,none,none",
      "SSIDassign_11": "MAIN,none,none,none",
      "SSIDassign_12": "MAIN,none,none,none"
    }
  },
  "VLAN": {
    "Pool": {
      "VLAN_01": "10",
      "VLAN_02": "20",
      "VLAN_03": "30",
      "VLAN_04": "40",
      "VLAN_05": "none",
      "VLAN_06": "none",
      "VLAN_07": "none",
      "VLAN_08": "none",
      "VLAN_09": "none",
      "VLAN_10": "none",
      "VLAN_11": "none",
      "VLAN_12": "none"
    }
  }
}
EOF

cat > "$WORK/settings_xt8_node.json" <<'EOF'
{
  "Hardware": {
    "MAX_SSIDS": "12"
  },
  "Limits": {
    "MAX_SSID_CAP": "16"
  },
  "WiFi": {
    "SSIDs": {
      "SSID_01": "IoT",
      "SSID_02": "Guest Net",
      "SSID_03": "Kids\\Net",
      "SSID_04": "caseonlyguest",
      "SSID_05": "unused-placeholder",
      "SSID_06": "unused-placeholder",
      "SSID_07": "unused-placeholder",
      "SSID_08": "unused-placeholder",
      "SSID_09": "unused-placeholder",
      "SSID_10": "unused-placeholder",
      "SSID_11": "unused-placeholder",
      "SSID_12": "unused-placeholder"
    },
    "SSIDassign": {
      "SSIDassign_01": "MAIN,NODE1",
      "SSIDassign_02": "MAIN,NODE1",
      "SSIDassign_03": "NODE1",
      "SSIDassign_04": "NODE1",
      "SSIDassign_05": "MAIN",
      "SSIDassign_06": "MAIN",
      "SSIDassign_07": "MAIN",
      "SSIDassign_08": "MAIN",
      "SSIDassign_09": "MAIN",
      "SSIDassign_10": "MAIN",
      "SSIDassign_11": "MAIN",
      "SSIDassign_12": "MAIN"
    }
  },
  "VLAN": {
    "Pool": {
      "VLAN_01": "10",
      "VLAN_02": "20",
      "VLAN_03": "40",
      "VLAN_04": "60",
      "VLAN_05": "none",
      "VLAN_06": "none",
      "VLAN_07": "none",
      "VLAN_08": "none",
      "VLAN_09": "none",
      "VLAN_10": "none",
      "VLAN_11": "none",
      "VLAN_12": "none"
    }
  }
}
EOF

cat > "$WORK/settings_full16.json" <<'EOF'
{
  "Hardware": {
    "MAX_SSIDS": "16"
  },
  "Limits": {
    "MAX_SSID_CAP": "16"
  },
  "WiFi": {
    "SSIDs": {
      "SSID_01": "IoT",
      "SSID_02": "Guest Net",
      "SSID_03": "Work=VLAN",
      "SSID_04": "Kids\\Net",
      "SSID_05": "caseonlyguest",
      "SSID_06": "ExtraSSID_04",
      "SSID_07": "ExtraSSID_05",
      "SSID_08": "ExtraSSID_06",
      "SSID_09": "ExtraSSID_07",
      "SSID_10": "ExtraSSID_08",
      "SSID_11": "ExtraSSID_09",
      "SSID_12": "ExtraSSID_10",
      "SSID_13": "ExtraSSID_11",
      "SSID_14": "ExtraSSID_12",
      "SSID_15": "ExtraSSID_13",
      "SSID_16": "ExtraSSID_14"
    },
    "SSIDassign": {
      "SSIDassign_01": "MAIN", "SSIDassign_02": "MAIN", "SSIDassign_03": "MAIN", "SSIDassign_04": "MAIN",
      "SSIDassign_05": "MAIN", "SSIDassign_06": "MAIN", "SSIDassign_07": "MAIN", "SSIDassign_08": "MAIN",
      "SSIDassign_09": "MAIN", "SSIDassign_10": "MAIN", "SSIDassign_11": "MAIN", "SSIDassign_12": "MAIN",
      "SSIDassign_13": "MAIN", "SSIDassign_14": "MAIN", "SSIDassign_15": "MAIN", "SSIDassign_16": "MAIN"
    }
  },
  "VLAN": {
    "Pool": {
      "VLAN_01": "10", "VLAN_02": "20", "VLAN_03": "30", "VLAN_04": "40",
      "VLAN_05": "60", "VLAN_06": "70", "VLAN_07": "80", "VLAN_08": "90",
      "VLAN_09": "100", "VLAN_10": "110", "VLAN_11": "120", "VLAN_12": "130",
      "VLAN_13": "140", "VLAN_14": "150", "VLAN_15": "160", "VLAN_16": "170"
    }
  }
}
EOF

python3 - "$REPO" "$ORIG" "$CAND" "$WORK" <<'PYEOF'
import os, subprocess, sys, time
from collections import Counter

repo, orig, cand, work = sys.argv[1:5]

def make_script(snap_path, inv_dir, body):
    return f'''
MERV_BASE="{repo}"
MERV_NVRAM_INVENTORY_ROOT="{inv_dir}"
MERV_NVRAM_INVENTORY_SCOPE="bench"
MERV_SSH_TMPDIR="{work}/ssh"
export MERV_BASE MERV_NVRAM_INVENTORY_ROOT MERV_NVRAM_INVENTORY_SCOPE MERV_SSH_TMPDIR
LIB_NODE_JOBS_LOADED=1
. "$MERV_BASE/settings/lib_identity.sh"
. "$MERV_BASE/settings/lib_json.sh"
. "$MERV_BASE/settings/lib_radio.sh"
. "$MERV_BASE/settings/lib_ssid_filter.sh"
. "$MERV_BASE/settings/lib_mervqt.sh"
. "{snap_path}"
info() {{ :; }}
warn() {{ :; }}
error() {{ :; }}
{body}
'''

workloads = [
    ("W3. Guest lookup: disabled-iface (x6 VAPs)", f"{work}/settings_xt8_main.json", f"{work}/nvram_xt8.raw", "", 10,
     'merv_nvram_inventory_invalidate >/dev/null 2>&1 || :; merv_nvram_inventory_read || exit 1; : > "$COUNT_FILE"; for v in wl0.1 wl0.2 wl0.3 wl1.1 wl1.2 wl2.1; do merv_nvram_guest_lookup disabled-iface "$v" >/dev/null 2>&1 || :; done',
     'merv_nvram_inventory_invalidate >/dev/null 2>&1 || :; merv_nvram_inventory_read || exit 1; i=0; while [ $i -lt 10 ]; do for v in wl0.1 wl0.2 wl0.3 wl1.1 wl1.2 wl2.1; do merv_nvram_guest_lookup disabled-iface "$v" >/dev/null 2>&1 || :; done; i=$((i+1)); done'),
    ("W4. XT8 MAIN (3 SSIDs, 12 slots, warm inv)", f"{work}/settings_xt8_main.json", f"{work}/nvram_xt8.raw", "", 3,
     'merv_nvram_inventory_invalidate >/dev/null 2>&1 || :; merv_nvram_inventory_read || exit 1; : > "$COUNT_FILE"; merv_mac_build_expected_iface_vid >/dev/null || exit 1',
     'merv_nvram_inventory_invalidate >/dev/null 2>&1 || :; merv_nvram_inventory_read || exit 1; i=0; while [ $i -lt 3 ]; do merv_mac_build_expected_iface_vid >/dev/null || exit 1; i=$((i+1)); done'),
    ("W5. XT8 NODE1 (4 SSIDs, 12 slots, warm inv)", f"{work}/settings_xt8_node.json", f"{work}/nvram_xt8.raw", "1", 3,
     'merv_nvram_inventory_invalidate >/dev/null 2>&1 || :; merv_nvram_inventory_read || exit 1; : > "$COUNT_FILE"; merv_mac_build_expected_iface_vid >/dev/null || exit 1',
     'merv_nvram_inventory_invalidate >/dev/null 2>&1 || :; merv_nvram_inventory_read || exit 1; i=0; while [ $i -lt 3 ]; do merv_mac_build_expected_iface_vid >/dev/null || exit 1; i=$((i+1)); done'),
    ("W6. Full 16 slots + large NVRAM (warm inv)", f"{work}/settings_full16.json", f"{work}/nvram_large.raw", "", 2,
     'merv_nvram_inventory_invalidate >/dev/null 2>&1 || :; merv_nvram_inventory_read || exit 1; : > "$COUNT_FILE"; merv_mac_build_expected_iface_vid >/dev/null || exit 1',
     'merv_nvram_inventory_invalidate >/dev/null 2>&1 || :; merv_nvram_inventory_read || exit 1; i=0; while [ $i -lt 2 ]; do merv_mac_build_expected_iface_vid >/dev/null || exit 1; i=$((i+1)); done'),
    ("W7. Derived-cache hit via cmdsub", f"{work}/settings_xt8_main.json", f"{work}/nvram_xt8.raw", "", 10,
     'merv_iface_vid_cache_disable >/dev/null 2>&1 || :; merv_iface_vid_cache_enable || exit 1; _w=$(merv_iface_vid_list) || exit 1; : > "$COUNT_FILE"; _h=$(merv_iface_vid_list) || exit 1',
     'merv_iface_vid_cache_disable >/dev/null 2>&1 || :; merv_iface_vid_cache_enable || exit 1; _w=$(merv_iface_vid_list) || exit 1; i=0; while [ $i -lt 10 ]; do _h=$(merv_iface_vid_list) || exit 1; i=$((i+1)); done'),
]

for label, sfile, nfile, nid, iters, count_body, time_body in workloads:
    print(f"\n--- {label} ---")
    for tag, snap, idir in [("ORIG", orig, f"{work}/inv_orig"), ("CAND", cand, f"{work}/inv_cand")]:
        cfile = f"{work}/cnt_{tag}.log"
        open(cfile, "w").close()
        env_c = os.environ.copy()
        env_c["PATH"] = f"{work}/cbin:{work}/bbin:" + env_c["PATH"]
        env_c.update({"SETTINGS_FILE": sfile, "HW_SETTINGS_FILE": sfile, "NVRAM_FIXTURE": nfile, "MERV_NODE_ID": nid, "COUNT_FILE": cfile})
        rc_c = subprocess.run(["dash", "-c", make_script(snap, idir, count_body)], env=env_c, capture_output=True, text=True)
        if rc_c.returncode != 0:
            print(f"  {tag} COUNT ERR rc={rc_c.returncode} stderr={rc_c.stderr}")
            sys.exit(1)
        counts = Counter(open(cfile).read().splitlines())
        env_t = os.environ.copy()
        env_t["PATH"] = f"{work}/bbin:" + env_t["PATH"]
        env_t.update({"SETTINGS_FILE": sfile, "HW_SETTINGS_FILE": sfile, "NVRAM_FIXTURE": nfile, "MERV_NODE_ID": nid})
        runs = []
        for _ in range(3):
            t0 = time.perf_counter()
            rt = subprocess.run(["dash", "-c", make_script(snap, idir, time_body)], env=env_t, capture_output=True, text=True)
            dt = (time.perf_counter() - t0) * 1000.0 / iters
            if rt.returncode != 0:
                print(f"  {tag} TIME ERR rc={rt.returncode} stderr={rt.stderr}")
                sys.exit(1)
            runs.append(dt)
        med = sorted(runs)[1]
        print(f"  {tag}: median={med:7.2f} ms/op (runs={[round(x,2) for x in runs]}) | nvram={counts['nvram_show']} awk={counts['awk']} sed={counts['sed']} tr={counts['tr']} wc={counts['wc']} head={counts['head']} cat={counts['cat']} mv={counts['mv']} total={sum(counts.values())}")
PYEOF
