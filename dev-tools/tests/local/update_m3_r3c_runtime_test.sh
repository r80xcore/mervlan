#!/bin/sh
set -eu
repo=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd)
engine=$1 variant=$2 mode=${3:-qualification}
M3_R3C_FAILURE_SCENARIO=${M3_R3C_FAILURE_SCENARIO:-none}
M3_R3C_ORIGINAL_PRODUCTID=RT-AX86U
export M3_R3C_ORIGINAL_PRODUCTID
M3_R3A_TRACE=0 M3_R3C_TRACE_TARGET=0 M3_R3A_RECORD_TIMING=0
export M3_R3A_TRACE M3_R3C_TRACE_TARGET M3_R3A_RECORD_TIMING
case "$engine:$variant:$mode:$M3_R3C_FAILURE_SCENARIO" in
  dash:present:activation:none|busybox:absent:activation:none|dash:present:activation:preflight|busybox:absent:activation:verify) ;;
  *) exit 2 ;;
esac
tmp=$(mktemp -d /tmp/mervlan_m3_r3c.XXXXXX)
M3_R3C_START_NS=$(/bin/date +%s%N)
export M3_R3C_START_NS
cleanup() {
  rc=$?
  if [ "$rc" -ne 0 ] || [ "${M3_R3C_KEEP_TMP:-0}" != 1 ]; then
    rm -rf "$tmp"
  else
    printf 'R3C_FIXTURE_DIR=%s\n' "$tmp"
  fi
}
trap cleanup EXIT
for key in host1 host2 client; do ssh-keygen -q -t ed25519 -N '' -f "$tmp/$key" >/dev/null 2>&1; done
R3A_HOST1_KEY=$(awk '{print $2}' "$tmp/host1.pub")
R3A_HOST1_FP=$(ssh-keygen -lf "$tmp/host1.pub" -E sha256 | awk '{print $2}')
R3A_HOST2_KEY=$(awk '{print $2}' "$tmp/host2.pub")
R3A_HOST2_FP=$(ssh-keygen -lf "$tmp/host2.pub" -E sha256 | awk '{print $2}')
R3A_CLIENT_KEY=$tmp/client
export R3A_HOST1_KEY R3A_HOST1_FP R3A_HOST2_KEY R3A_HOST2_FP R3A_CLIENT_KEY
export M3_R3A_CASE=$variant M3_R3A_REPO=$repo M3_R3A_MODE=$mode M3_R3C_FAILURE_SCENARIO

cat >"$tmp/assertions.sh" <<'R3A_HELPERS'
r3a_configure_target() (
  target=$1 MERV_BASE=$M3_R3A_REPO SETTINGS_FILE=$1/settings/settings.json
  unset LIB_JSON_LOADED
  . "$M3_R3A_REPO/settings/lib_json.sh" || exit 1
  json_set_flag NODE_PARALLELISM 9 "$SETTINGS_FILE" || exit 1
  json_set_flag R3A_TARGET_DEFAULT kept "$SETTINGS_FILE" || exit 1
  sed 's/"MODEL": ""/"MODEL": "APPROVED-TARGET"/' "$SETTINGS_FILE" >"$target/settings/settings.new" || exit 1
  mv "$target/settings/settings.new" "$SETTINGS_FILE" || exit 1
  mkdir -p "$target/tmp" "$target/.ssh" || exit 1
  printf '%s\n' bundled-mac >"$target/tmp/mac_shield.db"
  printf '%s\n' bundled-override >"$target/tmp/mac_shield_override.db"
  printf '%s\n' bundled-name >"$target/tmp/client_name_override.db"
  printf '%s\n' bundled-private >"$target/.ssh/vlan_manager"
  printf '%s\n' 'ssh-ed25519 BUNDLED_PUBLIC_KEY fixture' >"$target/.ssh/vlan_manager.pub"
  chmod 600 "$target/.ssh/vlan_manager" && chmod 644 "$target/.ssh/vlan_manager.pub" || return 1
  r3c_relocate_target "$target"
)

r3a_configure_original() {
  BACKUP_LIST='settings/settings.json
tmp/mac_shield.db
tmp/mac_shield_override.db
tmp/client_name_override.db
.ssh/vlan_manager
.ssh/vlan_manager.pub'
  SSH_KEY_RELATIVE=.ssh/vlan_manager SSH_PUBKEY_RELATIVE=.ssh/vlan_manager.pub
  case "$M3_R3A_CASE" in
    present)
      json_set_flag BOOT_ENABLED 1 "$MERV_BASE/settings/settings.json" || return 1
      json_set_flag NODE_PARALLELISM 3 "$MERV_BASE/settings/settings.json" || return 1
      json_set_flag NODE1 192.0.2.10 "$MERV_BASE/settings/settings.json" || return 1
      json_set_flag NODE_SSH_USER assembled-user "$MERV_BASE/settings/settings.json" || return 1
      json_set_flag NODE_SSH_PORT 2222 "$MERV_BASE/settings/settings.json" || return 1
      json_set_flag SSH_KEYS_INSTALLED 1 "$MERV_BASE/settings/settings.json" || return 1
      sed 's/"MODEL": ""/"MODEL": "ORIGINAL-HARDWARE"/' "$MERV_BASE/settings/settings.json" >"$root/original-settings.new" || return 1
      mv "$root/original-settings.new" "$MERV_BASE/settings/settings.json" || return 1
      printf '%s\n' original-override >"$MERV_BASE/tmp/mac_shield_override.db"
      : >"$MERV_BASE/tmp/client_name_override.db"
      mkdir -p "$MERV_BASE/.ssh" || return 1
      cp -p "$R3A_CLIENT_KEY" "$MERV_BASE/.ssh/vlan_manager" || return 1
      cp -p "$R3A_CLIENT_KEY.pub" "$MERV_BASE/.ssh/vlan_manager.pub" || return 1
      chmod 600 "$MERV_BASE/.ssh/vlan_manager" && chmod 644 "$MERV_BASE/.ssh/vlan_manager.pub" || return 1
      merv_ssh_trust_init >/dev/null 2>&1 || return 1
      stage=$(merv_ssh_trust_stage_record 1 none 192.0.2.10 2222 ssh-ed25519 "$R3A_HOST1_KEY" "$R3A_HOST1_FP") || return 1
      merv_ssh_trust_publish_stage "$stage" >/dev/null 2>&1 || return 1
      ;;
    absent)
      json_set_flag BOOT_ENABLED 0 "$MERV_BASE/settings/settings.json" || return 1
      json_set_flag NODE_PARALLELISM 3 "$MERV_BASE/settings/settings.json" || return 1
      json_set_flag NODE1 none "$MERV_BASE/settings/settings.json" || return 1
      json_set_flag NODE_SSH_USER assembled-user "$MERV_BASE/settings/settings.json" || return 1
      json_set_flag SSH_KEYS_INSTALLED 0 "$MERV_BASE/settings/settings.json" || return 1
      sed 's/"MODEL": ""/"MODEL": "ORIGINAL-HARDWARE"/' "$MERV_BASE/settings/settings.json" >"$root/original-settings.new" || return 1
      mv "$root/original-settings.new" "$MERV_BASE/settings/settings.json" || return 1
      rm -f "$MERV_BASE/tmp/mac_shield_override.db" "$MERV_BASE/tmp/client_name_override.db" \
        "$MERV_BASE/.ssh/vlan_manager" "$MERV_BASE/.ssh/vlan_manager.pub" "$MERV_SSH_TRUST_FILE" || return 1
      mkdir -p "$(dirname "$MERV_SSH_TRUST_FILE")" || return 1
      ;;
  esac
  cp "$MERV_BASE/settings/settings.json" "$root/public-view/settings.json" || return 1
  cp "$MERV_BASE/settings/settings.json" "$root/enabled" || return 1
  UPDATE_M3_NODES=$(merv_node_list "$MERV_BASE/settings/settings.json") || return 1
}

r3a_setup_client() {
  R3A_CLIENT_LOG=$root/r3a-client.log; export R3A_CLIENT_LOG
  cat >"$root/fake-dbclient" <<'CLIENT'
#!/bin/sh
set -eu
port=22 target= identity=
while [ "$#" -gt 0 ]; do case "$1" in -p) port=$2; shift 2; continue ;; -i) identity=$2; shift 2; continue ;; *@*) target=$1 ;; esac; shift; done
host=$(printf '%s\n' "$target" | sed 's/^[^@]*@//'); token=$host
[ "$port" = 22 ] || token="[$host]:$port"
printf 'target=%s|identity=%s|base=%s|trust=%s\n' "$target" "$identity" "$MERV_BASE" "$MERV_SSH_TRUST_FILE" >>"$R3A_CLIENT_LOG"
case "$R3A_PROBE_MODE" in
  transport) printf '%s\n' 'Connect failed' >&2; exit 1 ;;
  changed) key=$R3A_HOST2_KEY; fp=$R3A_HOST2_FP ;;
  mismatchfp) key=$R3A_HOST1_KEY; fp=$R3A_HOST2_FP ;;
  *) key=$R3A_HOST1_KEY; fp=$R3A_HOST1_FP ;;
esac
printf '%s %s %s\n' "$token" ssh-ed25519 "$key" >"$HOME/.ssh/known_hosts"
printf 'host key fingerprint %s\n' "$fp" >&2
child=
stop() { [ -z "$child" ] || kill "$child" 2>/dev/null || :; exit 0; }
trap stop INT TERM
while :; do sleep 1 & child=$!; wait "$child"; done
CLIENT
  chmod 700 "$root/fake-dbclient" || return 1
  cat >"$root/fake-dropbearkey" <<'KEYGEN'
#!/bin/sh
set -eu
key=
while [ "$#" -gt 0 ]; do case "$1" in -f) key=$2; shift 2; continue ;; esac; shift; done
[ -n "$key" ] || exit 1
printf '%s\n' synthetic-key >"$key"; chmod 600 "$key"
KEYGEN
  chmod 700 "$root/fake-dropbearkey" || return 1
  MERV_SSH_CLIENT=$root/fake-dbclient
  MERV_SSH_CONNECT_TIMEOUT=3 R3A_PROBE_MODE=match
  export MERV_SSH_CLIENT MERV_SSH_CONNECT_TIMEOUT R3A_PROBE_MODE
}

r3a_bind_private_trust() {
  tree=$TMP_BASE/updated_tree proof=$TMP_BASE/m3-target-proof
  MERV_M3_PROBE_TARGET_TREE=$tree MERV_STATE_ROOT=$proof MERV_SSH_TRUST_ROOT=$proof/ssh_trust
  MERV_SSH_TRUST_FILE=$MERV_SSH_TRUST_ROOT/known_hosts.v1
  MERV_SSH_TRUST_PENDING_ROOT=$MERV_SSH_TRUST_ROOT/pending
  MERV_SSH_TRUST_REQUESTS_ROOT=$MERV_SSH_TRUST_ROOT/requests
  MERV_SSH_TRUST_STAGING_ROOT=$MERV_SSH_TRUST_ROOT/staging
  MERV_SSH_TRUST_QUARANTINE_ROOT=$MERV_SSH_TRUST_ROOT/quarantine
  MERV_SSH_TRUST_LOCK_PATH=$MERV_SSH_TRUST_ROOT/state.lock
  export MERV_M3_PROBE_TARGET_TREE MERV_STATE_ROOT MERV_SSH_TRUST_ROOT MERV_SSH_TRUST_FILE
  export MERV_SSH_TRUST_PENDING_ROOT MERV_SSH_TRUST_REQUESTS_ROOT MERV_SSH_TRUST_STAGING_ROOT
  export MERV_SSH_TRUST_QUARANTINE_ROOT MERV_SSH_TRUST_LOCK_PATH
}

r3a_run_integrated_assembly() {
  r3a_setup_client
  update_m3_sha256 "$ARCHIVE" >"$root/archive.before"
  update_m3_sha256 "$UPDATE_BACKUP_FINAL" >"$root/backup.before"
  update_m3_sha256 "$UPDATE_BACKUP_FINAL.meta" >"$root/meta.before"
  update_m3_sha256 "$MERV_UPDATE_JOURNAL" >"$root/journal.before"
  update_m3_sha256 "$MERV_UPDATE_QUIESCE_FILE" >"$root/quiesce.before"
  if [ -f "$MERV_SSH_TRUST_FILE" ]; then cp -p "$MERV_SSH_TRUST_FILE" "$root/trust.before"; else rm -f "$root/trust.before"; fi
  [ ! -e "$TMP_BASE/updated_tree" ] && [ ! -e "$TMP_BASE/m3-target-proof" ] || return 1
  M3_R3C_TIMING_GROUP=assembly; M3_R3C_PROFILE=1; export M3_R3C_TIMING_GROUP M3_R3C_PROFILE
  r3c_phase_begin target_assembly
  if [ "${M3_R3A_RECORD_TIMING:-1}" = 1 ]; then start=$(/bin/date +%s%N); fi
  build_rc=0
  if [ "${M3_R3A_TRACE:-0}" = 1 ]; then
    exec 9>&2; exec 2>>"$root/r3a-build.trace"; set -x
    update_m3_build_target_tree || build_rc=$?
    set +x; exec 2>&9; exec 9>&-
  else
    update_m3_build_target_tree || build_rc=$?
  fi
  [ "$build_rc" -eq 0 ] || { tail -n 100 "$root/r3a-build.trace" 2>/dev/null >&2; return 1; }
  r3c_phase_end target_assembly "$build_rc"
  M3_R3C_PROFILE=0; export M3_R3C_PROFILE
  if [ "${M3_R3A_RECORD_TIMING:-1}" = 1 ]; then
    end=$(/bin/date +%s%N)
    printf 'R3A_ASSEMBLY_MS=%s variant=%s\n' "$(((end - start) / 1000000))" "$M3_R3A_CASE"
  fi
  tree=$TMP_BASE/updated_tree proof=$TMP_BASE/m3-target-proof
  [ "$MERVLAN_UPDATED_TREE_DIR" = "$tree" ] && [ -n "$UPDATE_M3_TARGET_TREE_SEAL" ] || return 1
  [ "$(LC_ALL=C ls -ld "$tree" | cut -c1-10)" = drwx------ ] || return 1
  [ "$(LC_ALL=C ls -ld "$proof" | cut -c1-10)" = drwx------ ] || return 1
  update_m3_target_tree_ready || return 1
  update_m3_target_inventory "$tree" | cmp -s - "$proof/inventory" || return 1
  [ "$(json_get_section_value General BOOT_ENABLED "$tree/settings/settings.json")" = \
    "$(json_get_section_value General BOOT_ENABLED "$UPDATE_ORIGINAL_DIR/settings/settings.json")" ] || return 1
  [ "$(json_get_section_value General BOOT_ENABLED "$tree/settings/settings.json")" = \
    "$( [ "$M3_R3A_CASE" = present ] && printf 1 || printf 0 )" ] || return 1
  [ "$(json_get_flag NODE_PARALLELISM '' "$tree/settings/settings.json")" = 3 ] || return 1
  [ "$(json_get_flag R3A_TARGET_DEFAULT '' "$tree/settings/settings.json")" = kept ] || return 1
  [ "$(json_get_section_value Hardware MODEL "$tree/settings/settings.json")" = APPROVED-TARGET ] || return 1
  if [ "$M3_R3A_CASE" = present ]; then
    cmp -s "$UPDATE_ORIGINAL_DIR/tmp/mac_shield_override.db" "$tree/tmp/mac_shield_override.db" || return 1
    cmp -s "$UPDATE_ORIGINAL_DIR/tmp/client_name_override.db" "$tree/tmp/client_name_override.db" || return 1
    [ -f "$tree/tmp/client_name_override.db" ] && [ ! -s "$tree/tmp/client_name_override.db" ] || return 1
    cmp -s "$UPDATE_ORIGINAL_DIR/.ssh/vlan_manager" "$tree/.ssh/vlan_manager" || return 1
    cmp -s "$UPDATE_ORIGINAL_DIR/.ssh/vlan_manager.pub" "$tree/.ssh/vlan_manager.pub" || return 1
    [ "$(LC_ALL=C ls -ld "$tree/.ssh/vlan_manager" | cut -c1-10)" = -rw------- ] || return 1
    [ "$(LC_ALL=C ls -ld "$tree/.ssh/vlan_manager.pub" | cut -c1-10)" = -rw-r--r-- ] || return 1
    grep -F "identity=$tree/.ssh/vlan_manager" "$root/r3a-client.log" >/dev/null || return 1
    grep -F 'target=assembled-user@192.0.2.10' "$root/r3a-client.log" >/dev/null || return 1
    grep -F "$proof/ssh_trust/known_hosts.v1" "$root/r3a-client.log" >/dev/null || return 1
    [ "$(wc -l <"$root/r3a-client.log" | tr -d '[:space:]')" = 1 ] || return 1
  else
    cmp -s "$STAGE_DIR/tmp/mac_shield_override.db" "$tree/tmp/mac_shield_override.db" || return 1
    cmp -s "$STAGE_DIR/tmp/client_name_override.db" "$tree/tmp/client_name_override.db" || return 1
    [ ! -e "$tree/.ssh/vlan_manager" ] && [ ! -e "$tree/.ssh/vlan_manager.pub" ] || return 1
    [ ! -s "$root/r3a-client.log" ] || return 1
  fi
  cmp -s "$root/active-before" "$tree/tmp/mac_shield.db" || return 1
  if cmp -s "$root/checkpoint-before" "$root/active-before"; then return 1; fi
  find "$STAGE_DIR" -type f -print >"$root/files" || return 1
  while IFS= read -r file; do
    rel=$(printf '%s\n' "$file" | sed "s|^$STAGE_DIR/||")
    if [ ! -f "$tree/$rel" ]; then
      case "$rel" in .ssh/vlan_manager|.ssh/vlan_manager.pub) continue ;; *) return 1 ;; esac
    fi
    mode=$(LC_ALL=C ls -ld "$tree/$rel" | cut -c1-10)
    case "$mode" in *x*) cmp -s "$file" "$tree/$rel" || return 1 ;; esac
  done <"$root/files"
  [ "$UPDATE_ACTIVATION_STARTED:$DESTRUCTIVE_TOUCHED" = 0:0 ] || return 1
  [ "$UPDATE_M3_PUBLICATION_STATE" = repair-verified ] || return 1
  [ "$(update_m3_sha256 "$ARCHIVE")" = "$(cat "$root/archive.before")" ] || return 1
  [ "$(update_m3_sha256 "$UPDATE_BACKUP_FINAL")" = "$(cat "$root/backup.before")" ] || return 1
  [ "$(update_m3_sha256 "$UPDATE_BACKUP_FINAL.meta")" = "$(cat "$root/meta.before")" ] || return 1
  [ "$(update_m3_sha256 "$MERV_UPDATE_JOURNAL")" = "$(cat "$root/journal.before")" ] || return 1
  [ "$(update_m3_sha256 "$MERV_UPDATE_QUIESCE_FILE")" = "$(cat "$root/quiesce.before")" ] || return 1
  if [ -f "$root/trust.before" ]; then cmp -s "$root/trust.before" "$MERV_SSH_TRUST_FILE" || return 1
  else [ ! -e "$MERV_SSH_TRUST_FILE" ] || return 1; fi
  printf '%s\n' 'PASS integrated assembly, settings, active-first MAC, permissions and seal'
  if [ "$M3_R3A_MODE" = activation ]; then
    r3b_activate_target || return 1
    exit 0
  fi
}

r3a_refuse_mutation() (
  kind=$1 tree=$TMP_BASE/updated_tree proof=$TMP_BASE/m3-target-proof
  file=$tree/functions/mervlan_boot.sh saved=$root/mutation.saved
  case "$kind" in
    changed) cp -p "$file" "$saved" && printf x >>"$file" || exit 1 ;;
    added) printf x >"$tree/tmp/r3a-added" || exit 1 ;;
    missing) mv "$tree/functions/mervlan_boot_wrap.sh" "$saved" || exit 1 ;;
    mode) chmod 744 "$file" || exit 1 ;;
    inventory) cp -p "$proof/inventory" "$saved" && printf x >>"$proof/inventory" || exit 1 ;;
    hardlink) ln "$file" "$tree/tmp/r3a-link" || exit 1 ;;
    symlink) ln -s "$file" "$tree/tmp/r3a-symlink" || exit 1 ;;
    badname) printf x >"$tree/tmp/bad name" || exit 1 ;;
    authority) UPDATE_RUN_ID=invalid-r3a-run ;;
    journal) cp -p "$MERV_UPDATE_JOURNAL" "$saved" && printf x >>"$MERV_UPDATE_JOURNAL" || exit 1 ;;
    source) cp -p "$STAGE_DIR/changelog.txt" "$saved" && printf x >>"$STAGE_DIR/changelog.txt" || exit 1 ;;
    backup) cp -p "$UPDATE_BACKUP_FINAL.meta" "$saved" && printf x >>"$UPDATE_BACKUP_FINAL.meta" || exit 1 ;;
    trust)
      if [ -f "$MERV_SSH_TRUST_FILE" ]; then cp -p "$MERV_SSH_TRUST_FILE" "$saved" && printf x >>"$MERV_SSH_TRUST_FILE" || exit 1
      else printf absent >"$saved" && printf changed >"$MERV_SSH_TRUST_FILE" || exit 1; fi ;;
  esac
  saved_seal=$UPDATE_M3_TARGET_TREE_SEAL
  if update_m3_target_tree_ready; then exit 1; fi
  case "$kind" in
    changed) mv "$saved" "$file" || exit 1 ;; added) rm -f "$tree/tmp/r3a-added" || exit 1 ;;
    missing) mv "$saved" "$tree/functions/mervlan_boot_wrap.sh" || exit 1 ;; mode) chmod 755 "$file" || exit 1 ;;
    inventory) mv "$saved" "$proof/inventory" || exit 1 ;; hardlink) rm -f "$tree/tmp/r3a-link" || exit 1 ;;
    symlink) rm -f "$tree/tmp/r3a-symlink" || exit 1 ;; badname) rm -f "$tree/tmp/bad name" || exit 1 ;;
    authority) : ;; journal) mv "$saved" "$MERV_UPDATE_JOURNAL" || exit 1 ;;
    source) mv "$saved" "$STAGE_DIR/changelog.txt" || exit 1 ;; backup) mv "$saved" "$UPDATE_BACKUP_FINAL.meta" || exit 1 ;;
    trust) if [ "$(cat "$saved")" = absent ]; then rm -f "$MERV_SSH_TRUST_FILE" "$saved" || exit 1; else mv "$saved" "$MERV_SSH_TRUST_FILE" || exit 1; fi ;;
  esac
  [ -z "$UPDATE_M3_TARGET_TREE_SEAL" ] || exit 1
  UPDATE_M3_TARGET_TREE_SEAL=$saved_seal
)

r3a_run_overlay() (
  exec 9>&2
  exec 2>>"$root/r3a-overlay.trace"
  set -x
  testroot=$root/overlay orig=$root/overlay/original tree=$root/overlay/tree backup=$root/overlay/backup
  TMP_BASE=$root/overlay/tmp UPDATE_ORIGINAL_DIR=$orig BACKUP_DIR=$backup
  SSH_KEY_RELATIVE=.ssh/vlan_manager SSH_PUBKEY_RELATIVE=.ssh/vlan_manager.pub
  BACKUP_LIST='settings/settings.json
tmp/mac_shield.db
tmp/mac_shield_override.db
tmp/client_name_override.db
.ssh/vlan_manager
.ssh/vlan_manager.pub'
  mkdir -p "$orig/settings" "$orig/tmp" "$orig/.ssh" "$tree/settings" "$tree/tmp" "$tree/.ssh" "$backup/tmp" "$TMP_BASE" || exit 1
  cat >"$orig/settings/settings.json" <<'OLD'
{
  "General": {
    "BOOT_ENABLED": "1",
    "NODE_PARALLELISM": "3",
    "USER_ONLY": "original"
  },
  "Hardware": {
    "MODEL": "ORIGINAL"
  }
}
OLD
  cat >"$tree/settings/settings.json" <<'NEW'
{
  "General": {
    "BOOT_ENABLED": "0",
    "NODE_PARALLELISM": "9",
    "USER_ONLY": "target-default",
    "R3A_TARGET_DEFAULT": "kept"
  },
  "Hardware": {
    "MODEL": "APPROVED"
  }
}
NEW
  printf checkpoint >"$orig/tmp/mac_shield.db" && printf active-first >"$backup/tmp/mac_shield.db" || exit 1
  : >"$orig/tmp/mac_shield_override.db" && printf original-name >"$orig/tmp/client_name_override.db" || exit 1
  printf private >"$orig/.ssh/vlan_manager" && printf public >"$orig/.ssh/vlan_manager.pub" || exit 1
  chmod 600 "$orig/.ssh/vlan_manager" && chmod 644 "$orig/.ssh/vlan_manager.pub" || exit 1
  printf bundled >"$tree/tmp/mac_shield.db" && printf bundled-override >"$tree/tmp/mac_shield_override.db" || exit 1
  printf bundled-name >"$tree/tmp/client_name_override.db" && printf bundled-private >"$tree/.ssh/vlan_manager" || exit 1
  printf bundled-public >"$tree/.ssh/vlan_manager.pub" || exit 1
  update_m3_target_user_data "$tree" prepare && update_m3_target_user_data "$tree" apply || exit 1
  [ "$(json_get_flag USER_ONLY '' "$tree/settings/settings.json")" = original ] || exit 1
  [ "$(json_get_flag R3A_TARGET_DEFAULT '' "$tree/settings/settings.json")" = kept ] || exit 1
  [ "$(json_get_section_value Hardware MODEL "$tree/settings/settings.json")" = APPROVED ] || exit 1
  [ -f "$tree/tmp/mac_shield_override.db" ] && [ ! -s "$tree/tmp/mac_shield_override.db" ] || exit 1
  cmp -s "$backup/tmp/mac_shield.db" "$tree/tmp/mac_shield.db" || exit 1
  cmp -s "$orig/.ssh/vlan_manager" "$tree/.ssh/vlan_manager" || exit 1
  cmp -s "$orig/.ssh/vlan_manager.pub" "$tree/.ssh/vlan_manager.pub" || exit 1
  [ "$(LC_ALL=C ls -ld "$tree/.ssh/vlan_manager" | cut -c1-10)" = -rw------- ] || exit 1
  [ "$(LC_ALL=C ls -ld "$tree/.ssh/vlan_manager.pub" | cut -c1-10)" = -rw-r--r-- ] || exit 1
  absent=$root/overlay/absent tree2=$root/overlay/tree2 backup2=$root/overlay/backup2
  mkdir -p "$absent/settings" "$absent/tmp" "$tree2/settings" "$tree2/tmp" "$tree2/.ssh" "$backup2/tmp" || exit 1
  cp "$orig/settings/settings.json" "$absent/settings/settings.json" || exit 1
  cp "$tree/settings/settings.json" "$tree2/settings/settings.json" || exit 1
  UPDATE_ORIGINAL_DIR=$absent BACKUP_DIR=$backup2
  printf bundled >"$tree2/tmp/mac_shield.db" && printf bundled-override >"$tree2/tmp/mac_shield_override.db" || exit 1
  printf bundled-name >"$tree2/tmp/client_name_override.db" && printf bundled-key >"$tree2/.ssh/vlan_manager" || exit 1
  printf bundled-pub >"$tree2/.ssh/vlan_manager.pub" || exit 1
  update_m3_target_user_data "$tree2" prepare && update_m3_target_user_data "$tree2" apply || exit 1
  [ ! -e "$tree2/tmp/mac_shield.db" ] && [ ! -e "$tree2/.ssh/vlan_manager" ] && [ ! -e "$tree2/.ssh/vlan_manager.pub" ] || exit 1
  [ "$(cat "$tree2/tmp/mac_shield_override.db")" = bundled-override ] || exit 1
  [ "$(cat "$tree2/tmp/client_name_override.db")" = bundled-name ] || exit 1
  reject() { if update_m3_target_user_data "$tree2" apply; then return 1; fi; return 0; }
  BACKUP_LIST=../escape; reject || exit 1
  BACKUP_LIST=/tmp/escape; reject || exit 1
  BACKUP_LIST=tmp/client_name_override.db
  mv "$absent/tmp" "$testroot/absent-tmp.saved" || exit 1
  printf x >"$absent/tmp" || exit 1
  reject || exit 1
  rm -f "$absent/tmp" && mv "$testroot/absent-tmp.saved" "$absent/tmp" || exit 1
  mv "$tree2/tmp" "$testroot/tree2-tmp.saved" || exit 1
  printf x >"$tree2/tmp" || exit 1
  reject || exit 1
  rm -f "$tree2/tmp" && mv "$testroot/tree2-tmp.saved" "$tree2/tmp" || exit 1
  printf safe >"$root/overlay/outside" || exit 1
  ln -s "$root/overlay/outside" "$absent/tmp/client_name_override.db" || exit 1
  reject || exit 1
  rm -f "$absent/tmp/client_name_override.db" || exit 1
  UPDATE_ORIGINAL_DIR=$orig BACKUP_DIR=$backup BACKUP_LIST=tmp/mac_shield_override.db
  rm -f "$tree2/tmp/mac_shield_override.db" || exit 1
  ln -s "$root/overlay/outside" "$tree2/tmp/mac_shield_override.db" || exit 1
  reject || exit 1
  rm -f "$tree2/tmp/mac_shield_override.db" || exit 1
  cp() { return 1; }
  if update_m3_target_user_data "$tree2" apply; then exit 1; fi
  unset -f cp
  UPDATE_ORIGINAL_DIR=$absent BACKUP_DIR=$backup2
  BACKUP_LIST=settings/settings.json
  merv_settings_merge_preserved() { return 1; }
  if merge_settings_json "$orig/settings/settings.json" "$tree2/settings/settings.json"; then exit 1; fi
  unset -f merv_settings_merge_preserved
  update_path_size_kb() { printf '100\n'; }; update_fs_stats_kb() { printf '1000|500\n'; }
  STAGE_DIR=$root/overlay/stage; mkdir -p "$STAGE_DIR" || exit 1
  if update_m3_target_capacity; then exit 1; fi
  ln "$tree2/settings/settings.json" "$tree2/tmp/hardlink" || exit 1
  if update_m3_target_inventory "$tree2" >/dev/null; then exit 1; fi
  printf '%s\n' 'PASS present/empty/absent overlays, defaults, paths, obstructions, links, copy/merge and capacity'
)

r3a_probe_failure_no_readiness() (
  tree=$TMP_BASE/updated_tree proof=$root/probe-failed-proof saved=$root/probe-settings.saved
  cp -p "$tree/settings/settings.json" "$saved" || exit 1
  json_set_flag NODE1 192.0.2.10 "$tree/settings/settings.json" || exit 1
  json_set_flag NODE_SSH_USER assembled-user "$tree/settings/settings.json" || exit 1
  json_set_flag NODE_SSH_PORT 2222 "$tree/settings/settings.json" || exit 1
  R3A_PROBE_MODE=transport; export R3A_PROBE_MODE
  UPDATE_M3_TARGET_TREE_SEAL=
  rc=0; merv_ssh_preflight_settings_file "$tree/settings/settings.json" >/dev/null 2>&1 || rc=$?
  mv "$saved" "$tree/settings/settings.json" || exit 1
  [ "$rc" -ne 0 ] && [ -z "$UPDATE_M3_TARGET_TREE_SEAL" ] || exit 1
  grep -F "trust=$MERV_SSH_TRUST_FILE" "$root/r3a-client.log" >/dev/null || exit 1
  if update_m3_target_tree_ready; then exit 1; fi
  [ -z "$UPDATE_M3_TARGET_TREE_SEAL" ]
)

r3a_run_probe_checks() (
  exec 9>&2
  exec 2>>"$root/r3a-probe.trace"
  set -x
  persistent_trust_file=$MERV_SSH_TRUST_FILE
  live_mutated=0 target_key_added=0
  cleanup_probe_fixtures() {
    if [ "$live_mutated" = 1 ]; then
      mv "$root/live-settings.saved" "$MERV_BASE/settings/settings.json" || :
      rm -f "$MERV_BASE/.ssh/vlan_manager"
    fi
    if [ "$target_key_added" = 1 ]; then rm -f "$tree/.ssh/vlan_manager"; fi
  }
  trap 'cleanup_probe_fixtures' EXIT
  tree=$TMP_BASE/updated_tree proof=$TMP_BASE/m3-target-proof
  MERV_M3_PROBE_TARGET_TREE=$tree MERV_STATE_ROOT=$proof
  MERV_SSH_TRUST_ROOT=$proof/ssh_trust MERV_SSH_TRUST_FILE=$proof/ssh_trust/known_hosts.v1
  MERV_SSH_TRUST_PENDING_ROOT=$proof/ssh_trust/pending MERV_SSH_TRUST_REQUESTS_ROOT=$proof/ssh_trust/requests
  MERV_SSH_TRUST_STAGING_ROOT=$proof/ssh_trust/staging MERV_SSH_TRUST_QUARANTINE_ROOT=$proof/ssh_trust/quarantine
  MERV_SSH_TRUST_LOCK_PATH=$proof/ssh_trust/state.lock
  export MERV_M3_PROBE_TARGET_TREE MERV_STATE_ROOT MERV_SSH_TRUST_ROOT MERV_SSH_TRUST_FILE
  export MERV_SSH_TRUST_PENDING_ROOT MERV_SSH_TRUST_REQUESTS_ROOT MERV_SSH_TRUST_STAGING_ROOT
  export MERV_SSH_TRUST_QUARANTINE_ROOT MERV_SSH_TRUST_LOCK_PATH
  if [ "$M3_R3A_CASE" = absent ]; then
    cp -p "$MERV_BASE/settings/settings.json" "$root/live-settings.saved" || exit 1
    live_mutated=1
    json_set_flag NODE_SSH_USER live-decoy-user "$MERV_BASE/settings/settings.json" || exit 1
    mkdir -p "$MERV_BASE/.ssh" && printf live-decoy >"$MERV_BASE/.ssh/vlan_manager" && chmod 600 "$MERV_BASE/.ssh/vlan_manager" || exit 1
    cp "$R3A_CLIENT_KEY" "$tree/.ssh/vlan_manager" && chmod 600 "$tree/.ssh/vlan_manager" || exit 1
    target_key_added=1
  fi
  rc=0; merv_ssh_hostkey_probe 1 192.0.2.10 2222 none 192.0.2.10 >/dev/null 2>&1 || rc=$?
  if [ "$M3_R3A_CASE" = absent ]; then
    [ "$rc:$MERV_SSH_TRUST_LAST_REASON" = 6:ssh-trust-required ] || exit 1
    grep -F 'target=assembled-user@192.0.2.10' "$root/r3a-client.log" >/dev/null || exit 1
    grep -F "trust=$proof/ssh_trust/known_hosts.v1" "$root/r3a-client.log" >/dev/null || exit 1
    grep -F "identity=$tree/.ssh/vlan_manager" "$root/r3a-client.log" >/dev/null || exit 1
    if grep -F "identity=$MERV_BASE/.ssh/vlan_manager" "$root/r3a-client.log" >/dev/null; then return 1; fi
    if grep -F 'live-decoy-user@' "$root/r3a-client.log" >/dev/null; then return 1; fi
    mv "$root/live-settings.saved" "$MERV_BASE/settings/settings.json" || exit 1
    rm -f "$MERV_BASE/.ssh/vlan_manager" || exit 1
    live_mutated=0
  fi
  if [ "$M3_R3A_CASE" = present ]; then [ "$rc" -eq 0 ] || exit 1; fi
  if [ ! -f "$MERV_SSH_TRUST_FILE" ]; then merv_ssh_trust_init >/dev/null 2>&1 || exit 1; fi
  if [ "$M3_R3A_CASE" = absent ]; then
    stage=$(merv_ssh_trust_stage_record 1 none 192.0.2.10 2222 ssh-ed25519 "$R3A_HOST1_KEY" "$R3A_HOST1_FP") || exit 1
    merv_ssh_trust_publish_stage "$stage" >/dev/null 2>&1 || exit 1
  fi
  R3A_PROBE_MODE=changed; export R3A_PROBE_MODE
  rc=0; merv_ssh_hostkey_probe 1 192.0.2.10 2222 none 192.0.2.10 >/dev/null 2>&1 || rc=$?
  [ "$rc:$MERV_SSH_TRUST_LAST_REASON" = 8:key-or-endpoint-changed ] || exit 1
  R3A_PROBE_MODE=mismatchfp; export R3A_PROBE_MODE
  rc=0; merv_ssh_hostkey_probe 1 192.0.2.10 2222 none 192.0.2.10 >/dev/null 2>&1 || rc=$?
  [ "$rc:$MERV_SSH_TRUST_LAST_REASON" = 7:probe-key-invalid ] || exit 1
  R3A_PROBE_MODE=transport; export R3A_PROBE_MODE
  rc=0; merv_ssh_hostkey_probe 1 192.0.2.10 2222 none 192.0.2.10 >/dev/null 2>&1 || rc=$?
  [ "$rc:$MERV_SSH_TRUST_LAST_REASON" = 10:unreachable ] || exit 1
  r3a_probe_failure_no_readiness || return 1
  R3A_PROBE_MODE=match; export R3A_PROBE_MODE
  cp "$tree/settings/settings.json" "$root/bad-node-settings" || exit 1
  json_set_flag NODE1 192.0.2.10 "$root/bad-node-settings" || exit 1
  json_set_flag AUTO_NODE1_MAC invalid-mac "$root/bad-node-settings" || exit 1
  rc=0; merv_ssh_preflight_settings_file "$root/bad-node-settings" >/dev/null 2>&1 || rc=$?
  [ "$rc" -ne 0 ] || exit 1
  probe=$_update_private_dir/ssh-probe/probe.sh
  cp -p "$probe" "$root/probe.saved" && printf '\n# damaged fixture\n' >>"$probe" || exit 1
  rc=0; merv_ssh_hostkey_probe 1 192.0.2.10 2222 none 192.0.2.10 >/dev/null 2>&1 || rc=$?
  [ "$rc:$MERV_SSH_TRUST_LAST_REASON" = 7:probe-local-failed ] || exit 1
  mv "$root/probe.saved" "$probe" || exit 1
  if [ "$target_key_added" = 1 ]; then rm -f "$tree/.ssh/vlan_manager" || exit 1; target_key_added=0; fi
  printf '%s\n' 'PASS private launcher, RAM trust, malformed node and untrusted/changed/damaged probe refusal'
)

r3a_run_boundary() {
  for kind in changed added missing mode inventory hardlink symlink badname authority journal source backup trust; do
    r3a_refuse_mutation "$kind" || { printf 'FAIL target revalidation kind=%s\n' "$kind" >&2; return 1; }
  done
  r3a_run_overlay || { printf 'FAIL overlay; trace=%s/r3a-overlay.trace\n' "$root" >&2; return 1; }
  r3a_run_probe_checks || { printf 'FAIL private probe; trace=%s/r3a-probe.trace\n' "$root" >&2; return 1; }
  [ "$UPDATE_ACTIVATION_STARTED:$DESTRUCTIVE_TOUCHED" = 0:0 ] || return 1
  [ -f "$UPDATE_BACKUP_FINAL" ] && [ -f "$UPDATE_BACKUP_FINAL.meta" ] &&
    [ -f "$MERV_UPDATE_JOURNAL" ] && [ -f "$MERV_UPDATE_QUIESCE_FILE" ] || return 1
  seal_before=$UPDATE_M3_TARGET_TREE_SEAL
  if update_m3_build_target_tree; then return 1; fi
  [ -z "$UPDATE_M3_TARGET_TREE_SEAL" ] && [ -d "$TMP_BASE/updated_tree" ] &&
    [ -d "$TMP_BASE/m3-target-proof" ] || return 1
  if update_m3_target_tree_ready; then return 1; fi
  UPDATE_M3_TARGET_TREE_SEAL=$seal_before
  mv "$TMP_BASE/updated_tree" "$root/target-held" || return 1
  if update_m3_build_target_tree; then return 1; fi
  [ -z "$UPDATE_M3_TARGET_TREE_SEAL" ] && [ ! -e "$TMP_BASE/updated_tree" ] &&
    [ -d "$TMP_BASE/m3-target-proof" ] || return 1
  mv "$root/target-held" "$TMP_BASE/updated_tree" || return 1
  if update_m3_target_tree_ready; then return 1; fi
  printf '%s\n' 'PASS no activation, rename, node mutation or evidence retirement'
}
R3A_HELPERS

cat >>"$tmp/assertions.sh" <<'R3C_FIXTURE_HELPERS'
r3c_relocate_target() {
  local state_identity recovery_file recovery_reader_body
  target=$1
  fixture_root=$(printf '%s\n' "$target" | sed 's|/build/mervlan-b0-target$||')
  [ -n "$fixture_root" ] && [ "$target" = "$fixture_root/build/mervlan-b0-target" ] || return 1
  for file in "$target/install.sh" "$target/uninstall.sh" "$target"/functions/*.sh \
      "$target"/settings/*.sh "$target"/templates/*.sh; do
    [ -f "$file" ] || continue
    sed "s|$fixture_locks|__R3C_LOCKDIR__|g;
         s|$fixture_root/jffs/addons/mervlan_backups|__R3C_BACKUPS__|g;
         s|$fixture_root/jffs/addons/mervlan|__R3C_BASE__|g;
         s|/tmp/var/wwwext/mervlan/tmp/mac_shield_off|__R3C_MAC_DEBUG__|g;
         s|/jffs/addons/mervlan_state|__R3C_STATE__|g;
         s|/jffs/addons/mervlan_backups|__R3C_BACKUPS__|g;
         s|/jffs/addons/custom_settings.txt|__R3C_CUSTOM__|g;
         s|/jffs/addons/mervlan|__R3C_BASE__|g;
         s|/jffs/addons|$fixture_root/jffs/addons|g;
         s|/jffs/scripts|$fixture_root/scripts|g;
         s|/www/require/modules/menuTree.js|__R3C_MENU_TARGET__|g;
         s|/www/user/mervlan|__R3C_PUBLIC__|g;
         s|/www/user|__R3C_WWW__|g;
         s|/tmp/menuTree.js|__R3C_MENU_TMP__|g;
         s|/proc/self/mountinfo|__R3C_MOUNTINFO__|g;
         s|/tmp/mervlan_tmp|__R3C_TMP__|g;
         s|/usr/sbin/helper.sh|__R3C_HELPER__|g;
         s|/usr/bin/dropbearkey|__R3C_DROPBEARKEY__|g;
         s|__R3C_MAC_DEBUG__|$fixture_root/runtime-www/mervlan/tmp/mac_shield_off|g;
         s|__R3C_STATE__|$fixture_root/state|g;
         s|__R3C_BACKUPS__|$fixture_root/jffs/addons/mervlan_backups|g;
         s|__R3C_CUSTOM__|$fixture_root/runtime-custom-settings|g;
         s|__R3C_BASE__|$fixture_root/jffs/addons/mervlan|g;
         s|__R3C_MENU_TARGET__|$fixture_root/runtime-www/require/modules/menuTree.js|g;
         s|__R3C_PUBLIC__|$fixture_root/runtime-www/mervlan|g;
         s|__R3C_WWW__|$fixture_root/runtime-www|g;
         s|__R3C_MENU_TMP__|$fixture_root/runtime-menu-generated.js|g;
         s|__R3C_MOUNTINFO__|$fixture_root/runtime-mountinfo|g;
         s|__R3C_TMP__|$fixture_root/runtime-tmp|g;
         s|__R3C_LOCKDIR__|$fixture_locks|g;
         s|__R3C_HELPER__|$fixture_root/runtime-helper.sh|g;
         s|__R3C_DROPBEARKEY__|$fixture_root/runtime-bin/dropbearkey|g" \
      "$file" >"$file.r3c" || return 1
    cat "$file.r3c" >"$file" && rm -f "$file.r3c" || return 1
  done
  mkdir -p "$fixture_root/runtime-bin" || return 1
  M3_R3C_RUNTIME_BIN=$fixture_root/runtime-bin
  export M3_R3C_RUNTIME_BIN
  M3_R3C_TIMING_LOG=$fixture_root/r3c-timing.log M3_R3C_PROFILE=1 M3_R3C_TIMING_GROUP=fixture
  export M3_R3C_TIMING_LOG M3_R3C_PROFILE M3_R3C_TIMING_GROUP
  PATH=$fixture_root/runtime-bin:$PATH
  export PATH
  # This conversion is confined to the private target fixture and precedes
  # source inventory, archive, and activation identities.
  for file in "$target/install.sh" "$target/uninstall.sh" "$target"/functions/*.sh \
      "$target"/settings/*.sh "$target"/templates/*.sh; do
    [ -f "$file" ] || continue
    sed '1s|^#!/bin/sh$|#!/bin/busybox ash|; s|/bin/sh|/bin/busybox ash|g' \
      "$file" >"$file.ash" || return 1
    cat "$file.ash" >"$file" && rm -f "$file.ash" || return 1
  done
  # Recovery's isolated original-runtime shell also needs the private firmware
  # command shims. This is a host-only path adaptation, authenticated below.
  sed "s|env -i PATH=/sbin:/bin:/usr/sbin:/usr/bin|\"$fixture_root/runtime-bin/env\" -i PATH=$fixture_root/runtime-bin:/sbin:/bin:/usr/sbin:/usr/bin|g" \
    "$target/functions/mervlan_recover.sh" >"$target/functions/mervlan_recover.sh.host" || return 1
  grep -Fq "\"$fixture_root/runtime-bin/env\" -i PATH=$fixture_root/runtime-bin:/sbin:/bin:/usr/sbin:/usr/bin" \
    "$target/functions/mervlan_recover.sh.host" || return 1
  cat "$target/functions/mervlan_recover.sh.host" >"$target/functions/mervlan_recover.sh" &&
    rm -f "$target/functions/mervlan_recover.sh.host" || return 1
  sed 's/^run_install_hardware_probe() {/_r3c_original_run_install_hardware_probe() {/' \
    "$target/install.sh" | awk '
      /^# DOWNLOAD & BOOTSTRAP UTILITIES/ {
        print "run_install_hardware_probe() {"
        print "  started=${EPOCHREALTIME#*.}; started_sec=${EPOCHREALTIME%%.*}; started_us=$((started_sec * 1000000 + 10#$started))"
        print "  if _r3c_original_run_install_hardware_probe \"$@\"; then rc=0; else rc=$?; fi"
        print "  finished=${EPOCHREALTIME#*.}; finished_sec=${EPOCHREALTIME%%.*}; finished_us=$((finished_sec * 1000000 + 10#$finished))"
        print "  if [ \"${M3_R3C_PROFILE:-0}\" = 1 ]; then printf \047child|%s|hardware_probe|%s|%s\\n\047 \"${M3_R3C_TIMING_GROUP:-runtime}\" \"$((finished_us - started_us))\" \"$rc\" >>\"$M3_R3C_TIMING_LOG\"; fi"
        print "  return \"$rc\""
        print "}"
      }
      { print }
    ' >"$target/install.sh.timed" || return 1
  cat "$target/install.sh.timed" >"$target/install.sh" && rm -f "$target/install.sh.timed" || return 1
  if [ "${M3_R3C_TRACE_TARGET:-0}" = 1 ]; then
    awk 'NR==1 { print; print "PS4=\"R3C_TARGET_UNINSTALL: \"; set -x"; next } { print }' \
      "$target/uninstall.sh" >"$target/uninstall.sh.trace" || return 1
    mv "$target/uninstall.sh.trace" "$target/uninstall.sh" || return 1
    echo 'R3C_TARGET_TRACE=enabled before fixture identity calculation'
  fi
  cat >"$fixture_root/runtime-bin/nvram" <<'NVRAM_R3C'
#!/bin/sh
case "$*" in
  'get productid') printf 'productid\n' >>"$SIM_ROOT/nvram-productid.calls"; printf 'RT-AX86U\n' ;;
  'get rc_support')
    if [ -f "$SIM_ROOT/r3c-preflight-fail" ] && [ -n "${MERV_M3_RT_DIR:-}" ]; then
      printf '%s\n' installer-preflight >>"$SIM_ROOT/runtime-failure-injection"
    else
      printf 'am_addons\n'
    fi ;;
  'get re_mode') printf '0\n' ;;
  'show') printf 'wl0_ifname=eth5\n' ;;
  get\ *) : ;;
  *) exit 71 ;;
esac
NVRAM_R3C
  chmod 700 "$fixture_root/runtime-bin/nvram" || return 1
  cat >"$fixture_root/runtime-bin/sh" <<'SH_R3C'
#!/bin/busybox ash
exec /bin/busybox ash "$@"
SH_R3C
  chmod 700 "$fixture_root/runtime-bin/sh" || return 1
  cat >"$fixture_root/runtime-bin/sha256sum" <<'HASH_R3C'
#!/bin/busybox ash
start=${EPOCHREALTIME#*.}; start_sec=${EPOCHREALTIME%%.*}
start_us=$((start_sec * 1000000 + 10#$start))
/usr/bin/sha256sum "$@"
rc=$?
end=${EPOCHREALTIME#*.}; end_sec=${EPOCHREALTIME%%.*}
end_us=$((end_sec * 1000000 + 10#$end))
if [ "${M3_R3C_PROFILE:-0}" = 1 ]; then
  printf 'tool|%s|sha256sum|%s|%s\n' "${M3_R3C_TIMING_GROUP:-unscoped}" "$((end_us - start_us))" "$rc" >>"$M3_R3C_TIMING_LOG"
fi
exit "$rc"
HASH_R3C
  chmod 700 "$fixture_root/runtime-bin/sha256sum" || return 1
  cat >"$fixture_root/runtime-bin/tar" <<'TAR_R3C'
#!/bin/busybox ash
start=${EPOCHREALTIME#*.}; start_sec=${EPOCHREALTIME%%.*}
start_us=$((start_sec * 1000000 + 10#$start))
/bin/tar "$@"
rc=$?
end=${EPOCHREALTIME#*.}; end_sec=${EPOCHREALTIME%%.*}
end_us=$((end_sec * 1000000 + 10#$end))
if [ "${M3_R3C_PROFILE:-0}" = 1 ]; then
  printf 'tool|%s|tar|%s|%s\n' "${M3_R3C_TIMING_GROUP:-unscoped}" "$((end_us - start_us))" "$rc" >>"$M3_R3C_TIMING_LOG"
fi
exit "$rc"
TAR_R3C
  chmod 700 "$fixture_root/runtime-bin/tar" || return 1
  cat >"$fixture_root/runtime-bin/sync" <<'SYNC_R3C'
#!/bin/busybox ash
start=${EPOCHREALTIME#*.}; start_sec=${EPOCHREALTIME%%.*}
start_us=$((start_sec * 1000000 + 10#$start))
/bin/sync
rc=$?
end=${EPOCHREALTIME#*.}; end_sec=${EPOCHREALTIME%%.*}
end_us=$((end_sec * 1000000 + 10#$end))
if [ "${M3_R3C_PROFILE:-0}" = 1 ]; then
  printf 'tool|%s|sync|%s|%s\n' "${M3_R3C_TIMING_GROUP:-unscoped}" "$((end_us - start_us))" "$rc" >>"$M3_R3C_TIMING_LOG"
fi
exit "$rc"
SYNC_R3C
  chmod 700 "$fixture_root/runtime-bin/sync" || return 1
  : >"$fixture_root/r3c-timing.log"
  cat >"$fixture_root/runtime-bin/umount" <<'UMOUNT_R3C'
#!/bin/sh
[ "$#" = 1 ] && [ "$1" = "$SIM_ROOT/runtime-www/require/modules/menuTree.js" ] || exit 71
if [ -n "$MERV_M3_RT_DIR" ]; then
  [ -d "$MERV_STATE_ROOT/target-runtime.started" ] || {
    printf 'mutation-before-fence:umount\n' >>"$SIM_ROOT/runtime-fence-violations"
    exit 97
  }
  printf '%s\n' umount >>"$SIM_ROOT/runtime-mutations"
fi
/bin/rm -f "$1" || exit 72
awk -v target="$1" '$5 != target { print }' "$SIM_ROOT/runtime-mountinfo" >"$SIM_ROOT/runtime-mountinfo.new" || exit 73
/bin/mv -f "$SIM_ROOT/runtime-mountinfo.new" "$SIM_ROOT/runtime-mountinfo" || exit 74
UMOUNT_R3C
  chmod 700 "$fixture_root/runtime-bin/umount" || return 1
  cat >"$fixture_root/runtime-bin/env" <<'ENV_R3C'
#!/bin/sh
case "$1" in
  -i) ;;
  *) exec /usr/bin/env "$@" ;;
esac
case " $* " in
  *" RUNTIME_PARENT="*)
    root=__R3C_ROOT__
    fixture_locks=__R3C_LOCKS__
    fixture_shell=__R3C_SHELL__
    shift 2
    previous= tree= work=
    for arg do
      case "$previous" in -s) tree=$arg ;; esac
      previous=$arg
      work=$arg
    done
    [ -d "$tree/settings" ] && [ -d "$work" ] || exit 93
    sed "s|/tmp/mervlan_tmp|$root/runtime-tmp|g;
         s|/jffs/scripts|$root/scripts|g;
         s|/www/user/mervlan|$root/runtime-www/mervlan|g;
         s|/jffs/addons/custom_settings.txt|$root/runtime-custom-settings|g" \
      "$tree/settings/var_settings.sh" >"$work/fixture-paths" || exit 94
    cat >>"$work/fixture-paths" <<'FIXTURE_MOUNT_COMMANDS'
mount() { "$SIM_ROOT/runtime-bin/mount" "$@"; }
umount() { "$SIM_ROOT/runtime-bin/umount" "$@"; }
FIXTURE_MOUNT_COMMANDS
    sed 's@^\. "\$_rr_tree/settings/var_settings.sh" ||@. "$SIM_BINDER" ||@' >"$work/fixture-launch.raw" || exit 95
    grep -Fq '. "$SIM_BINDER" || _rr_fail paths' "$work/fixture-launch.raw" || exit 96
    sed "s|_rr_menu_generated=/tmp/menuTree.js|_rr_menu_generated=$root/runtime-menu-generated.js|g;
         s|_rr_menu_effective=/www/require/modules/menuTree.js|_rr_menu_effective=$root/runtime-www/require/modules/menuTree.js|g;
         s|/proc/self/mountinfo|$root/runtime-mountinfo|g;
         s|/usr/sbin/helper.sh|$root/runtime-helper.sh|g" \
      "$work/fixture-launch.raw" >"$work/fixture-launch" || exit 97
    fault=$(cat "$root/runtime-fault") || exit 98
    if [ "${M3_R3C_FAILURE_SCENARIO:-none}" = verify ]; then
      printf 'R3C3_RECOVERY_ENV SIM_ROOT=%s HOLD_MODE=1 HOLD_ROOT=%s HOLD_STATE_ROOT=%s\n' \
        "$root" "$fixture_locks" "$fixture_locks/dhcp_hold" >>"$root/recovery-env.trace"
      sed 's/^_rr_product=/PS4="R3C3_GUARD: "; set -x\
_rr_product=/;
         s/^_rr_menu_generated=/set +x\
_rr_menu_generated=/' \
        "$work/fixture-launch" >"$work/fixture-launch.diag" || exit 99
      /bin/mv -f "$work/fixture-launch.diag" "$work/fixture-launch" || exit 100
    fi
    for arg do
      shift
      [ "$arg" != /bin/sh ] || arg=$fixture_shell
      set -- "$@" "$arg"
    done
    exec /usr/bin/env -i PATH="$root/runtime-bin:/usr/sbin:/usr/bin:/sbin:/bin" \
      SIM_ROOT="$root" SIM_FAULT="$fault" SIM_BINDER="$work/fixture-paths" \
      SIM_PARTIAL_SOURCE="$tree/www/index.html" LOGROOT="$root/runtime-tmp/logs" LOG_SYSLOG=0 \
      MERV_DHCP_HOLD_TEST_MODE=1 MERV_DHCP_HOLD_TEST_ROOT="$fixture_locks" \
      MERV_DHCP_HOLD_STATE_ROOT="$fixture_locks/dhcp_hold" \
      MERV_DHCP_HOLD_LEGACY_MARKER="$fixture_locks/merv_dhcp_hold.active" \
      "$@" <"$work/fixture-launch" ;;
esac
case "$2" in
  PATH=*/runtime-bin:/sbin:/bin:/usr/sbin:/usr/bin) ;;
  *) exec /usr/bin/env "$@" ;;
esac
fixture_root=${2#PATH=}
fixture_root=${fixture_root%/runtime-bin:/sbin:/bin:/usr/sbin:/usr/bin}
shift 2
case " $* " in
  *" /bin/sh -s "*|*" /bin/busybox ash -s "*)
    if [ "${M3_R3C_FAILURE_SCENARIO:-none}" = verify ] &&
       [ ! -e "$fixture_root/final-verify-fault-fired" ]; then
      : >"$fixture_root/final-verify-fault-fired"
      /bin/rm -f "$fixture_root/runtime-www/mervlan/help.html" || exit 92
    fi ;;
esac
[ -d "$fixture_root/state/target-runtime.started" ] || {
  printf '%s\n' 'runtime child launch before durable fence' >"$fixture_root/runtime-fence-violations"
  exit 91
}
printf '%s\n' fence-present >>"$fixture_root/runtime-fence-observed"
exec /usr/bin/env -i PATH="$fixture_root/runtime-bin:/sbin:/bin:/usr/sbin:/usr/bin" \
  SIM_ROOT="$fixture_root" SIM_FAULT=pass SIM_BINDER="$fixture_root/runtime-helper.sh" \
  SIM_PARTIAL_SOURCE="$fixture_root/jffs/addons/mervlan/www/index.html" LOGROOT="$fixture_root/runtime-tmp/logs" LOG_SYSLOG=0 \
  MERV_INSTALL_WWW_USER_ROOT="$fixture_root/runtime-www" \
  MERV_INSTALL_MENU_TREE="$fixture_root/runtime-menu-generated.js" \
  MERV_INSTALL_MENU_TARGET="$fixture_root/runtime-www/require/modules/menuTree.js" \
  MERV_INSTALL_SERVICE_EVENT="$fixture_root/scripts/service-event" \
  MERV_INSTALL_SERVICES_START="$fixture_root/scripts/services-start" \
  MERV_REINSTALL_WWW_USER_ROOT="$fixture_root/runtime-www" \
  MERV_REINSTALL_MENU_TREE="$fixture_root/runtime-menu-generated.js" \
  MERV_DHCP_HOLD_TEST_MODE=1 MERV_DHCP_HOLD_TEST_ROOT="__R3C_LOCKS__" \
  MERV_DHCP_HOLD_STATE_ROOT="__R3C_LOCKS__/dhcp_hold" \
  MERV_DHCP_HOLD_LEGACY_MARKER="__R3C_LOCKS__/merv_dhcp_hold.active" "$@"
ENV_R3C
  sed "s|__R3C_ROOT__|$fixture_root|g;
       s|__R3C_LOCKS__|$fixture_locks|g;
       s|__R3C_SHELL__|$shell|g" \
    "$fixture_root/runtime-bin/env" >"$fixture_root/runtime-bin/env.new" &&
    mv "$fixture_root/runtime-bin/env.new" "$fixture_root/runtime-bin/env" || return 1
  chmod 700 "$fixture_root/runtime-bin/env" || return 1
  : >"$fixture_root/nvram-productid.calls"
  for utility in rm mv cp mkdir ln chmod; do
    cat >"$fixture_root/runtime-bin/$utility" <<'MUTATOR_R3C'
#!/bin/sh
utility=$(basename "$0")
if [ -n "$MERV_M3_RT_DIR" ]; then
  [ -d "$MERV_STATE_ROOT/target-runtime.started" ] || {
    printf 'mutation-before-fence:%s\n' "$utility" >>"$SIM_ROOT/runtime-fence-violations"
    exit 97
  }
  printf '%s\n' "$utility" >>"$SIM_ROOT/runtime-mutations"
fi
exec "/bin/$utility" "$@"
MUTATOR_R3C
    chmod 700 "$fixture_root/runtime-bin/$utility" || return 1
  done
  cat >"$fixture_root/runtime-bin/sed" <<'SED_R3C'
#!/bin/sh
mutating=0
for arg do case "$arg" in -i|-i*) mutating=1 ;; esac; done
if [ "$mutating" = 1 ] && [ -n "$MERV_M3_RT_DIR" ]; then
  [ -d "$MERV_STATE_ROOT/target-runtime.started" ] || {
    printf 'mutation-before-fence:sed\n' >>"$SIM_ROOT/runtime-fence-violations"
    exit 97
  }
  printf '%s\n' sed-i >>"$SIM_ROOT/runtime-mutations"
fi
exec /bin/sed "$@"
SED_R3C
  chmod 700 "$fixture_root/runtime-bin/sed" || return 1
  for network_tool in ssh scp curl wget; do
    cat >"$fixture_root/runtime-bin/$network_tool" <<'NETWORK_R3C'
#!/bin/sh
basename "$0" >>"$SIM_ROOT/network-attempts"
exit 97
NETWORK_R3C
    chmod 700 "$fixture_root/runtime-bin/$network_tool" || return 1
  done
  cat >"$fixture_root/runtime-bin/dropbearkey" <<'DROPBEAR_R3C'
#!/bin/sh
echo dropbearkey >>"$SIM_ROOT/unexpected-keygen"
exit 97
DROPBEAR_R3C
  chmod 700 "$fixture_root/runtime-bin/dropbearkey" || return 1
  cat >"$fixture_root/runtime-bin/logger" <<'LOGGER_R3C'
#!/bin/sh
echo "$*" >>"$SIM_ROOT/runtime-logger.log"
exit 0
LOGGER_R3C
  chmod 700 "$fixture_root/runtime-bin/logger" || return 1
  cat >"$fixture_root/runtime-bin/command-functions.sh" <<'R3C_COMMAND_FUNCTIONS'
if [ -n "${SIM_ROOT:-}" ] && [ -d "$SIM_ROOT/runtime-bin" ]; then
  rm() { "$SIM_ROOT/runtime-bin/rm" "$@"; }
  mv() { "$SIM_ROOT/runtime-bin/mv" "$@"; }
  cp() { "$SIM_ROOT/runtime-bin/cp" "$@"; }
  mkdir() { "$SIM_ROOT/runtime-bin/mkdir" "$@"; }
  ln() { "$SIM_ROOT/runtime-bin/ln" "$@"; }
  chmod() { "$SIM_ROOT/runtime-bin/chmod" "$@"; }
  sed() { "$SIM_ROOT/runtime-bin/sed" "$@"; }
  mount() { "$SIM_ROOT/runtime-bin/mount" "$@"; }
  umount() { "$SIM_ROOT/runtime-bin/umount" "$@"; }
  logger() { "$SIM_ROOT/runtime-bin/logger" "$@"; }
  nvram() { "$SIM_ROOT/runtime-bin/nvram" "$@"; }
  sha256sum() { "$SIM_ROOT/runtime-bin/sha256sum" "$@"; }
  tar() { "$SIM_ROOT/runtime-bin/tar" "$@"; }
  sync() { "$SIM_ROOT/runtime-bin/sync" "$@"; }
  ssh() { "$SIM_ROOT/runtime-bin/ssh" "$@"; }
  scp() { "$SIM_ROOT/runtime-bin/scp" "$@"; }
  curl() { "$SIM_ROOT/runtime-bin/curl" "$@"; }
  wget() { "$SIM_ROOT/runtime-bin/wget" "$@"; }
  dropbearkey() { "$SIM_ROOT/runtime-bin/dropbearkey" "$@"; }
fi
R3C_COMMAND_FUNCTIONS
  for file in "$target/install.sh" "$target/uninstall.sh" \
      "$target/functions/mervlan_boot.sh" "$target/functions/hw_probe.sh"; do
    [ -f "$file" ] || continue
    { /bin/sed -n '1p' "$file"; cat "$fixture_root/runtime-bin/command-functions.sh"; /bin/sed -n '2,$p' "$file"; } \
      >"$file.commands" || return 1
    cat "$file.commands" >"$file" && rm -f "$file.commands" || return 1
  done
  for file in "$target/install.sh" "$target/uninstall.sh" "$target"/functions/*.sh \
      "$target"/settings/*.sh "$target"/templates/*.sh; do
    [ -f "$file" ] || continue
    busybox ash -n "$file" || return 1
  done
  state_identity=$(r3c_sha256_file "$target/settings/lib_update_state.sh") || return 1
  recovery_file=$target/functions/mervlan_recover.sh
  recovery_reader_body=$(sed -n '/^recovery_load_update_state() {/,/^}/p' "$recovery_file") || return 1
  [ "$(printf '%s\n' "$recovery_reader_body" | grep -Fc d9a8b0f30a009a7d7ede5c5adde04ea77a0d53c414b928d6fec65d8cb6a13a16)" = 1 ] &&
    [ "$(printf '%s\n' "$recovery_reader_body" | grep -Fc 6df0540232218cd952cdb91ead1d02fc41b8e821a47d0c561eab88b9e0aba284)" = 1 ] || return 1
  sed -i -e "/^recovery_load_update_state() {/,/^}/s|d9a8b0f30a009a7d7ede5c5adde04ea77a0d53c414b928d6fec65d8cb6a13a16|$state_identity|g" \
    "$recovery_file" || return 1
  busybox ash -n "$recovery_file" || return 1
  recovery_reader_body=$(sed -n '/^recovery_load_update_state() {/,/^}/p' "$recovery_file") || return 1
  [ "$(printf '%s\n' "$recovery_reader_body" | grep -Fc "$state_identity")" = 1 ] &&
    [ "$(printf '%s\n' "$recovery_reader_body" | grep -Fc 6df0540232218cd952cdb91ead1d02fc41b8e821a47d0c561eab88b9e0aba284)" = 1 ] &&
    ! printf '%s\n' "$recovery_reader_body" | grep -F d9a8b0f30a009a7d7ede5c5adde04ea77a0d53c414b928d6fec65d8cb6a13a16 >/dev/null || return 1
  : >"$fixture_root/runtime-mutations"
  : >"$fixture_root/network-attempts"
  : >"$fixture_root/unexpected-keygen"
  : >"$fixture_root/runtime-logger.log"
  echo 'R3C_TARGET_ADAPTATION=relocated paths, BusyBox ash launchers and firmware shims prepared before archive'
}

r3c_sha256_file() {
  sha256sum "$1" | awk 'NR == 1 { print $1 }'
}

r3c_bind_target_identities() {
  local target=$1 fixture_root state_identity recovery_identity boot_identity engine_identity manifest_identity
  local install_identity uninstall_identity hw_probe_identity boot_script_identity recovery_reader_body
  fixture_root=${target%/build/mervlan-b0-target}
  [ "$target" = "$fixture_root/build/mervlan-b0-target" ] || return 1
  state_identity=$(r3c_sha256_file "$target/settings/lib_update_state.sh") || return 1
  recovery_identity=$(r3c_sha256_file "$target/functions/mervlan_recover.sh") || return 1
  recovery_reader_body=$(sed -n '/^recovery_load_update_state() {/,/^}/p' \
    "$target/functions/mervlan_recover.sh") || return 1
  [ "$(printf '%s\n' "$recovery_reader_body" | grep -Fc "$state_identity")" = 1 ] &&
    [ "$(printf '%s\n' "$recovery_reader_body" | grep -Fc 6df0540232218cd952cdb91ead1d02fc41b8e821a47d0c561eab88b9e0aba284)" = 1 ] &&
    ! printf '%s\n' "$recovery_reader_body" | grep -F d9a8b0f30a009a7d7ede5c5adde04ea77a0d53c414b928d6fec65d8cb6a13a16 >/dev/null || return 1
  boot_identity=$(r3c_sha256_file "$target/functions/mervlan_boot_wrap.sh") || return 1
  engine_identity=$(r3c_sha256_file "$target/functions/update_mervlan_repair.sh") || return 1
  manifest_identity=$(r3c_sha256_file "$target/functions/update_mervlan_repair.manifest") || return 1
  install_identity=$(r3c_sha256_file "$target/install.sh") || return 1
  uninstall_identity=$(r3c_sha256_file "$target/uninstall.sh") || return 1
  hw_probe_identity=$(r3c_sha256_file "$target/functions/hw_probe.sh") || return 1
  boot_script_identity=$(r3c_sha256_file "$target/functions/mervlan_boot.sh") || return 1
  M3_R3C_TARGET_SYNC_SHA256=$(r3c_sha256_file "$target/functions/sync_nodes.sh") || return 1
  M3_R3C_TARGET_MAC_SHA256=$(r3c_sha256_file "$target/settings/mac_shield_snapshot.sh") || return 1
  export M3_R3C_TARGET_SYNC_SHA256 M3_R3C_TARGET_MAC_SHA256
  M3_R3C_TARGET_STATE_SHA256=$state_identity
  M3_R3C_TARGET_RECOVERY_SHA256=$recovery_identity
  M3_R3C_TARGET_BOOT_SHA256=$boot_identity
  M3_R3C_TARGET_ENGINE_SHA256=$engine_identity
  M3_R3C_TARGET_INSTALL_SHA256=$install_identity
  M3_R3C_TARGET_UNINSTALL_SHA256=$uninstall_identity
  M3_R3C_TARGET_HW_PROBE_SHA256=$hw_probe_identity
  M3_R3C_TARGET_BOOT_SCRIPT_SHA256=$boot_script_identity
  export M3_R3C_TARGET_STATE_SHA256 M3_R3C_TARGET_RECOVERY_SHA256
  export M3_R3C_TARGET_BOOT_SHA256 M3_R3C_TARGET_ENGINE_SHA256
  export M3_R3C_TARGET_INSTALL_SHA256 M3_R3C_TARGET_UNINSTALL_SHA256
  export M3_R3C_TARGET_HW_PROBE_SHA256 M3_R3C_TARGET_BOOT_SCRIPT_SHA256
  {
    printf 'settings/lib_update_state.sh=%s\n' "$state_identity"
    printf 'functions/mervlan_recover.sh=%s\n' "$recovery_identity"
    printf 'recovery_reader_target_state_pin=%s\n' "$state_identity"
    printf 'recovery_reader_frozen_b0_state_pin=%s\n' \
      6df0540232218cd952cdb91ead1d02fc41b8e821a47d0c561eab88b9e0aba284
    printf 'functions/mervlan_boot_wrap.sh=%s\n' "$boot_identity"
    printf 'functions/update_mervlan_repair.sh=%s\n' "$engine_identity"
    printf 'functions/update_mervlan_repair.manifest=%s\n' "$manifest_identity"
    printf 'install.sh=%s\n' "$install_identity"
    printf 'uninstall.sh=%s\n' "$uninstall_identity"
    printf 'functions/hw_probe.sh=%s\n' "$hw_probe_identity"
    printf 'functions/mervlan_boot.sh=%s\n' "$boot_script_identity"
  } >"$fixture_root/r3c-target-identities" || return 1
  echo 'R3C_IDENTITIES=adapted hashes calculated before archive and exported for generated controller'
}
R3C_FIXTURE_HELPERS

if [ "$mode" = activation ]; then
  sed -n '/^# BEGIN M3 PERSISTENT ACTIVATION$/,/^# END M3 PERSISTENT ACTIVATION$/p' \
    "$repo/functions/update_mervlan.sh" >>"$tmp/assertions.sh"
  sed -n '/^# BEGIN M3 TARGET FINALIZATION$/,/^# END M3 TARGET FINALIZATION$/p' \
    "$repo/functions/update_mervlan.sh" |
    sed 's|\$LOCKDIR|\$FIXTURE_LOCKDIR|g' >>"$tmp/assertions.sh"
  sed -n \
    -e '/^update_pool_state_unresolved() {/,/^}/p' \
    -e '/^update_abort_node_pool() {/,/^}/p' \
    -e '/^cleanup_tmp() {/,/^}/p' \
    "$repo/functions/update_mervlan.sh" >>"$tmp/assertions.sh"
  cat >>"$tmp/assertions.sh" <<'R3B_HELPERS'
r3c_assert_controller_pin() {
  local file=$1 function_name=$2 expected=$3 stale=$4 body
  body=$(sed -n "/^$function_name() {/,/^}/p" "$file") || return 1
  [ "$(printf '%s\n' "$body" | grep -Fc "$expected")" = 1 ] &&
    ! printf '%s\n' "$body" | grep -F "$stale" >/dev/null
}
r3c_assert_cached_reader_pins() {
  local recovery=$1 state=$2 state_pin=$3 recovery_pin=$4 body
  [ "$(update_m3_sha256 "$recovery")" = "$recovery_pin" ] &&
    [ "$(update_m3_sha256 "$state")" = 6df0540232218cd952cdb91ead1d02fc41b8e821a47d0c561eab88b9e0aba284 ] || return 1
  body=$(sed -n '/^recovery_load_update_state() {/,/^}/p' "$recovery") || return 1
  [ "$(printf '%s\n' "$body" | grep -Fc "$state_pin")" = 1 ] &&
    [ "$(printf '%s\n' "$body" | grep -Fc 6df0540232218cd952cdb91ead1d02fc41b8e821a47d0c561eab88b9e0aba284)" = 1 ] &&
    ! printf '%s\n' "$body" | grep -F d9a8b0f30a009a7d7ede5c5adde04ea77a0d53c414b928d6fec65d8cb6a13a16 >/dev/null
}
r3c_runtime_continue() {
  local fixture_root=$1 activation_ready_rc=0 runtime_start runtime_end prerequisite_ms runtime_ms
  local target_rc=0 ready_rc=0 expected actual key expected_mac binding canonical_check
  local failure_case=${M3_R3C_FAILURE_SCENARIO:-none}
  local original_path=$PATH
  M3_R3C_TIMING_LOG=$fixture_root/r3c-timing.log
  M3_R3C_PROFILE=1
  export M3_R3C_TIMING_LOG M3_R3C_PROFILE
  . "$fixture_root/runtime-fixture.sh" || return 1
  [ "$MERV_BASE" = "$fixture_root/jffs/addons/mervlan" ] || {
    printf 'FAIL R3C relocated MERV_BASE=%s\n' "$MERV_BASE" >&2
    return 1
  }
  r3c_assert_controller_pin "$M3_R3C_CONTROLLER_FILE" update_m3_target_state_valid \
    "$M3_R3C_TARGET_STATE_SHA256" d9a8b0f30a009a7d7ede5c5adde04ea77a0d53c414b928d6fec65d8cb6a13a16 &&
    r3c_assert_controller_pin "$M3_R3C_CONTROLLER_FILE" update_m3_recovery_target_valid \
      "$M3_R3C_TARGET_RECOVERY_SHA256" afcb92d9d94b490a2a6a4b1d510d67eaecb1efbe392e9514b6a11076e6751a09 &&
    r3c_assert_cached_reader_pins "$MERVLAN_BACKUP_DIR/recover.sh" \
      "$MERVLAN_BACKUP_DIR/update_state.sh" "$M3_R3C_TARGET_STATE_SHA256" \
      "$M3_R3C_TARGET_RECOVERY_SHA256" || {
        printf '%s\n' 'FAIL generated controller or cached Recovery pins do not match authenticated relocated fixture bytes' >&2
        return 1
      }
  canonical_check='[ "$MERV_BASE" = '"$fixture_root"'/jffs/addons/mervlan ]'
  grep -F "$canonical_check" "$0" >/dev/null || {
    printf 'FAIL canonical controller path check missing: %s\n' "$canonical_check" >&2
    return 1
  }
  update_m3_activation_ready || activation_ready_rc=$?
  [ "$activation_ready_rc" = 0 ] || {
    printf 'FAIL update_m3_activation_ready rc=%s\n' "$activation_ready_rc" >&2
    return 1
  }
  merv_update_combined_read "$MERV_UPDATE_JOURNAL" || return 1
  [ "$MERV_UPDATE_COMBINED_STATE:$MERV_UPDATE_JOURNAL_ACTIVATION" = activation-started:1 ] || return 1
  binding=$MERV_UPDATE_COMBINED_BINDING
  sha256sum "$ARCHIVE" "$UPDATE_BACKUP_FINAL" "$UPDATE_BACKUP_FINAL.meta" \
    "$MERVLAN_BACKUP_DIR/recover.sh" "$MERVLAN_BACKUP_DIR/update_state.sh" \
    "$MERVLAN_BACKUP_DIR/recovery_state.sh" "$MERV_UPDATE_JOURNAL" "$MERV_UPDATE_QUIESCE_FILE" \
    >"$fixture_root/r3c-evidence-before" || return 1
  if [ "$failure_case" != none ]; then
    cp -a "$fixture_root/runtime-www" "$fixture_root/runtime-www.before-rollback" || return 1
    cp -a "$fixture_root/runtime-rules" "$fixture_root/runtime-rules.before-rollback" || return 1
    cp -p "$fixture_root/runtime-menu-generated.js" "$fixture_root/runtime-menu-generated.before-rollback" || return 1
    cp -p "$fixture_root/runtime-custom-settings" "$fixture_root/runtime-custom-settings.before-rollback" || return 1
    cp -p "$fixture_root/runtime-mountinfo" "$fixture_root/runtime-mountinfo.before-rollback" || return 1
    cp -p "$fixture_root/scripts/service-event" "$fixture_root/service-event.before-rollback" || return 1
    cp -p "$fixture_root/scripts/services-start" "$fixture_root/services-start.before-rollback" || return 1
    if [ -f "$fixture_root/runtime-cron" ]; then
      cp -p "$fixture_root/runtime-cron" "$fixture_root/runtime-cron.before-rollback" || return 1
    else
      : >"$fixture_root/runtime-cron.was-absent"
    fi
    sha256sum "$UPDATE_MAINTENANCE_LOCK/owner" "$UPDATE_RC3_ACTION_BARRIER_PATH/owner" \
      "$UPDATE_RC3_MANAGER_BARRIER_PATH/owner" >"$fixture_root/rollback-owner.before" || return 1
    [ "$failure_case" != preflight ] || : >"$fixture_root/r3c-preflight-fail"
    mv() {
      /bin/mv "$@" || return $?
      if [ -f "$MERV_UPDATE_JOURNAL" ] && grep -qx 'state=reconciled' "$MERV_UPDATE_JOURNAL"; then
        cp -p "$MERV_UPDATE_JOURNAL" "$fixture_root/reconciled-journal.before-retirement" || return 1
      fi
      return 0
    }
    rm() {
      case " $* " in
        *" $MERV_UPDATE_JOURNAL "*)
          [ -s "$fixture_root/reconciled-journal.before-retirement" ] &&
            grep -qx 'state=reconciled' "$fixture_root/reconciled-journal.before-retirement" &&
            grep -qx 'activation_started=1' "$fixture_root/reconciled-journal.before-retirement" || return 89
          : >"$fixture_root/reconciled-terminal-retirement" ;;
      esac
      /bin/rm "$@"
    }
  fi

  M3_R3C_FIXTURE_ROOT=$fixture_root
  M3_R3C_FIXTURE_LOCKS=$FIXTURE_LOCKDIR
  M3_R3C_TARGET_BASE=$MERV_BASE
  UPDATE_MAINTENANCE_LOCK_NONCE=${MERV_UPDATE_OWNER_NONCE:-}
  export M3_R3C_FIXTURE_ROOT M3_R3C_FIXTURE_LOCKS M3_R3C_TARGET_BASE
  # The accepted assembly fixture's env() function redirects its teardown
  # launches. R3C must exercise the production env -i launcher and its PID
  # binding, so hand command lookup back to the private fixed-PATH shim here.
  unset -f env || return 1
  PATH=$fixture_root/runtime-bin:$PATH
  export PATH
  hash -r 2>/dev/null || :
  M3_R3C_TIMING_GROUP=runtime; export M3_R3C_TIMING_GROUP
  runtime_start=$(/bin/date +%s%N)
  prerequisite_ms=$(((runtime_start - M3_R3C_START_NS) / 1000000))
  exec 8>&1; exec 1>>"$fixture_root/r3c-runtime.stdout"
  exec 9>&2; exec 2>>"$fixture_root/r3c-runtime.stderr"
  update_m3_runtime_target || target_rc=$?
  if [ "$target_rc" = 0 ]; then
    [ ! -e "$FIXTURE_LOCKDIR/vlan_event.lock" ] && [ ! -L "$FIXTURE_LOCKDIR/vlan_event.lock" ] || {
      printf 'FAIL runtime Heal lock was not released before handoff\n' >&2; return 1;
    }
    if ( MERV_ACTION_LOCK_PARENT_HELD=0; merv_action_lock_enter "$UPDATE_RC3_ACTION_BARRIER_PATH" self ); then
      concurrent_rc=0
    else concurrent_rc=$?; fi
    [ "$concurrent_rc" = 3 ] || {
      printf 'FAIL concurrent action after Heal release returned rc=%s, expected busy rc=3\n' "$concurrent_rc" >&2; return 1;
    }
    printf '%s\n' 'PASS ordinary action remains excluded by retained action barrier after Heal lock release'
    M3_R3C_TIMING_GROUP=readiness; export M3_R3C_TIMING_GROUP
    update_m3_target_runtime_ready || ready_rc=$?
  else ready_rc=99; fi
  exec 2>&9; exec 9>&-
  exec 1>&8; exec 8>&-
  if [ "$failure_case" != none ]; then unset -f mv rm || return 1; fi
  M3_R3C_PROFILE=0; export M3_R3C_PROFILE
  PATH=$original_path
  export PATH
  runtime_end=$(/bin/date +%s%N)
  runtime_ms=$(((runtime_end - runtime_start) / 1000000))
  printf 'R3C_PREREQUISITE_MS=%s (fixture preparation, publication, teardown, assembly, activation)\n' "$prerequisite_ms"
  printf 'R3C_RUNTIME_MS=%s target_rc=%s readiness_rc=%s\n' "$runtime_ms" "$target_rc" "$ready_rc"
  if [ "$failure_case" != none ]; then
    [ "$target_rc:$ready_rc" = 1:99 ] || {
      printf 'FAIL automatic Recovery result target=%s readiness=%s\n' "$target_rc" "$ready_rc" >&2
      tail -n 100 "$fixture_root/r3c-runtime.stderr" >&2
      return 1
    }
    [ "$(wc -c <"$fixture_root/rollback-attempts" | tr -d '[:space:]')" = 1 ] || return 1
    [ -f "$fixture_root/reconciled-terminal-retirement" ] &&
      grep -qx 'state=reconciled' "$fixture_root/reconciled-journal.before-retirement" &&
      grep -qx 'activation_started=1' "$fixture_root/reconciled-journal.before-retirement" || return 1
    grep -Eq '^[^|]+[|][^|]+[|][A-Za-z0-9._:-]+[|].+' "$fixture_root/live-handoff" || return 1
    [ "$(update_m3_sha256 "$MERVLAN_BACKUP_DIR/recover.sh")" = "$M3_R3C_TARGET_RECOVERY_SHA256" ] || return 1
    [ ! -e "$FIXTURE_LOCKDIR/vlan_event.lock" ] && [ ! -L "$FIXTURE_LOCKDIR/vlan_event.lock" ] || return 1
    [ ! -e "$MERV_STATE_ROOT/target-runtime.started" ] &&
      [ ! -e "$MERV_UPDATE_JOURNAL" ] && [ ! -e "$MERV_UPDATE_QUIESCE_FILE" ] &&
      [ ! -e "$MERVLAN_BACKUP_DIR/.mervlan.recovery" ] &&
      [ ! -e "$UPDATE_JFFS_STAGE" ] && [ ! -e "$UPDATE_JFFS_OLD" ] || return 1
    [ -f "$UPDATE_MAINTENANCE_LOCK/owner" ] &&
      [ -f "$UPDATE_RC3_ACTION_BARRIER_PATH/owner" ] &&
      [ -f "$UPDATE_RC3_MANAGER_BARRIER_PATH/owner" ] || return 1
    sha256sum -c "$fixture_root/rollback-owner.before" >/dev/null || return 1
    diff -r "$UPDATE_ORIGINAL_DIR" "$MERV_BASE" >/dev/null || return 1
    cmp -s "$fixture_root/active-before" "$MERV_MAC_DB_ACTIVE" || return 1
    cmp -s "$fixture_root/checkpoint-before" "$MERV_MAC_DB_JFFS" || return 1
    if [ -f "$fixture_root/trust.before" ]; then cmp -s "$fixture_root/trust.before" "$MERV_SSH_TRUST_FILE" || return 1; fi
    runtime_fixture_projection_assert "$fixture_root" "$UPDATE_ORIGINAL_DIR" || return 1
    for chain in FORWARD INPUT OUTPUT; do
      while IFS= read -r rule; do
        [ -z "$rule" ] || grep -Fqx -- "$rule" "$fixture_root/runtime-rules/$chain" || return 1
      done <"$fixture_root/runtime-rules.before-rollback/$chain"
    done
    cmp -s "$fixture_root/runtime-custom-settings.before-rollback" "$fixture_root/runtime-custom-settings" || return 1
    cmp -s "$fixture_root/runtime-mountinfo.before-rollback" "$fixture_root/runtime-mountinfo" || return 1
    grep -Fq "$MERV_BASE/functions/service-event-handler.sh" "$fixture_root/scripts/service-event" || return 1
    grep -Fq "$MERV_BASE/functions/mervlan_boot_wrap.sh install" "$fixture_root/scripts/services-start" || return 1
    if [ "$(json_get_section_value General BOOT_ENABLED "$UPDATE_ORIGINAL_DIR/settings/settings.json")" = 1 ]; then
      grep -Fq "$MERV_BASE/functions/heal_event.sh cron #mervlan_health#" "$fixture_root/runtime-cron" || return 1
    else
      [ ! -e "$fixture_root/runtime-cron" ] || return 1
    fi
    [ ! -s "$fixture_root/network-attempts" ] && [ ! -e "$fixture_root/node-mutation" ] &&
      [ "${UPDATE_NODES_TOUCHED:-0}" = 0 ] || return 1
    [ -s "$fixture_root/runtime-mutations" ] || return 1
    case "$failure_case" in
      preflight)
        grep -q 'installer-preflight' "$fixture_root/runtime-failure-injection" || return 1
        grep -Fq 'child|runtime|uninstall.sh.reinstall|' "$fixture_root/r3c-timing.log" || return 1
        grep -Fq 'child|runtime|install.sh.reinstall|' "$fixture_root/r3c-timing.log" || return 1
        grep -Eq '^child[|]runtime[|]uninstall[.]sh[.]reinstall[|][0-9]+[|]0$' "$fixture_root/r3c-timing.log" || return 1
        grep -Eq '^child[|]runtime[|]install[.]sh[.]reinstall[|][0-9]+[|]5$' "$fixture_root/r3c-timing.log" || return 1 ;;
      verify)
        [ -f "$fixture_root/final-verify-fault-fired" ] || return 1
        grep -Eq '^child[|]runtime[|]uninstall[.]sh[.]reinstall[|][0-9]+[|]0$' "$fixture_root/r3c-timing.log" || return 1
        grep -Eq '^child[|]runtime[|]install[.]sh[.]reinstall[|][0-9]+[|]0$' "$fixture_root/r3c-timing.log" || return 1
        grep -Eq '^child[|]runtime[|]mervlan_boot[.]sh[.]setupenable[|][0-9]+[|]0$' "$fixture_root/r3c-timing.log" || return 1
        grep -Eq '^child[|]runtime[|]mervlan_boot[.]sh[.]disable[|][0-9]+[|]0$' "$fixture_root/r3c-timing.log" || return 1 ;;
    esac
    printf 'PASS actual same-boot automatic Recovery scenario=%s restored original runtime; one authenticated live attempt, owner barriers retained, Update failed\n' "$failure_case"
    return 0
  fi
  [ "$target_rc" = 0 ] || {
    printf 'FAIL update_m3_runtime_target rc=%s; stderr=%s/r3c-runtime.stderr\n' "$target_rc" "$fixture_root" >&2
    tail -n 300 "$fixture_root/r3c-runtime.stderr" >&2
    return 1
  }
  [ "$ready_rc" = 0 ] || {
    printf 'FAIL update_m3_target_runtime_ready rc=%s; stderr=%s/r3c-runtime.stderr\n' "$ready_rc" "$fixture_root" >&2
    tail -n 300 "$fixture_root/r3c-runtime.stderr" >&2
    return 1
  }
  if [ "${M3_R3D_FINALIZE_SUCCESS:-0}" = 1 ]; then
    [ -n "${UPDATE_M3_RUNTIME_COMPLETE:-}" ] || {
      printf '%s\n' 'FAIL production runtime coordinator did not retain its completion handoff for finalization' >&2
      return 1
    }
    printf '%s\n' 'PASS production runtime completion retained for actual target finalization; prior readiness-negative evidence reused'
  else
    cp "$_update_private_dir/target-runtime/hardware.identity" "$fixture_root/hardware.identity.saved" || {
      printf '%s\n' 'FAIL readiness invalidation fixture could not save current hardware evidence' >&2; return 1;
    }
    printf 'changed-current-hardware-evidence\n' >>"$_update_private_dir/target-runtime/hardware.identity" || {
      printf '%s\n' 'FAIL readiness invalidation fixture could not alter current hardware evidence' >&2; return 1;
    }
    if update_m3_target_runtime_ready; then
      mv "$fixture_root/hardware.identity.saved" "$_update_private_dir/target-runtime/hardware.identity"
      printf '%s\n' 'FAIL readiness accepted changed current hardware evidence' >&2
      return 1
    fi
    [ -z "${UPDATE_M3_RUNTIME_COMPLETE:-}" ] || {
      printf '%s\n' 'FAIL readiness failure retained in-memory completion evidence' >&2; return 1;
    }
    mv "$fixture_root/hardware.identity.saved" "$_update_private_dir/target-runtime/hardware.identity" || {
      printf '%s\n' 'FAIL readiness invalidation fixture could not restore current hardware evidence' >&2; return 1;
    }
    printf '%s\n' 'PASS readiness invalidated on changed current hardware evidence and recovered after restoration'
  fi
  [ -d "$MERV_STATE_ROOT/target-runtime.started" ] &&
    [ "$(LC_ALL=C ls -ld "$MERV_STATE_ROOT/target-runtime.started" | cut -c1-10)" = drwx------ ] || return 1
  [ -s "$fixture_root/runtime-fence-observed" ] &&
    [ ! -s "$fixture_root/runtime-fence-violations" ] || return 1
  [ "$(wc -l <"$fixture_root/runtime-fence-observed" | tr -d '[:space:]')" -ge 4 ] || return 1
  [ ! -s "$fixture_root/network-attempts" ] && [ ! -s "$fixture_root/unexpected-keygen" ] &&
    [ ! -e "$fixture_root/node-mutation" ] && [ "${UPDATE_NODES_TOUCHED:-0}" = 0 ] || return 1
  expected_action=disable
  [ "$(json_get_section_value General BOOT_ENABLED "$UPDATE_ORIGINAL_DIR/settings/settings.json")" = 1 ] && expected_action=enable
  for grant in uninstall.sh.reinstall install.sh.reinstall mervlan_boot.sh.setupenable "mervlan_boot.sh.$expected_action"; do
    [ -f "$_update_private_dir/target-runtime/$grant" ] || return 1
  done

  expected_mac=$(update_m3_sha256 "$BACKUP_DIR/tmp/mac_shield.db") || return 1
  [ "$(update_m3_sha256 "$MERV_MAC_DB_ACTIVE")" = "$expected_mac" ] &&
    [ "$(update_m3_sha256 "$MERV_MAC_DB_JFFS")" = "$expected_mac" ] || return 1
  [ "$(cat "$_update_private_dir/target-runtime/hardware.identity" 2>/dev/null)" = \
    "$(printf 'RT-AX86U\nRT-AX86U')" ] || return 1
  probe_count=$(grep -c 'Hardware detection complete' "$fixture_root/r3c-runtime.stdout" 2>/dev/null || true)
  [ "$probe_count" = 1 ] || {
    printf 'FAIL hardware probe execution count=%s; output=%s/r3c-runtime.stdout\n' \
      "$probe_count" "$fixture_root" >&2
    return 1
  }
  printf 'R3C_HARDWARE_PROBE_COUNT=%s\n' "$probe_count"
  [ "$(json_get_section_value Hardware MODEL "$MERV_BASE/settings/settings.json")" = RT-AX86U ] &&
    [ "$(json_get_section_value Hardware PRODUCTID "$MERV_BASE/settings/settings.json")" = RT-AX86U ] || return 1
  [ "$(json_get_section_value General BOOT_ENABLED "$MERV_BASE/settings/settings.json")" = "$UPDATE_M3_RUNTIME_BOOT" ] &&
    [ "$UPDATE_M3_RUNTIME_BOOT" = "$(json_get_section_value General BOOT_ENABLED "$UPDATE_ORIGINAL_DIR/settings/settings.json")" ] || return 1
  for key in BOOT_ENABLED NODE_PARALLELISM NODE1 NODE_SSH_USER NODE_SSH_PORT SSH_KEYS_INSTALLED; do
    expected=$(json_get_flag "$key" __MISSING__ "$UPDATE_ORIGINAL_DIR/settings/settings.json") || return 1
    actual=$(json_get_flag "$key" __MISSING__ "$MERV_BASE/settings/settings.json") || return 1
    [ "$expected" = "$actual" ] || return 1
  done
  [ "$(json_get_flag R3A_TARGET_DEFAULT '' "$MERV_BASE/settings/settings.json")" = kept ] || return 1
  if [ "$(json_get_flag SSH_KEYS_INSTALLED 0 "$UPDATE_ORIGINAL_DIR/settings/settings.json")" = 1 ]; then
    cmp -s "$UPDATE_ORIGINAL_DIR/.ssh/vlan_manager" "$MERV_BASE/.ssh/vlan_manager" &&
      cmp -s "$UPDATE_ORIGINAL_DIR/.ssh/vlan_manager.pub" "$MERV_BASE/.ssh/vlan_manager.pub" || return 1
    [ "$(LC_ALL=C ls -ld "$MERV_BASE/.ssh/vlan_manager" | cut -c1-10)" = -rw------- ] &&
      [ "$(LC_ALL=C ls -ld "$MERV_BASE/.ssh/vlan_manager.pub" | cut -c1-10)" = -rw-r--r-- ] || return 1
  else
    [ ! -e "$MERV_BASE/.ssh/vlan_manager" ] && [ ! -e "$MERV_BASE/.ssh/vlan_manager.pub" ] || return 1
  fi
  if [ -f "$fixture_root/trust.before" ]; then cmp -s "$fixture_root/trust.before" "$MERV_SSH_TRUST_FILE" || return 1; fi
  runtime_fixture_projection_assert "$fixture_root" "$MERV_BASE" || return 1
  grep -Fq "$MERV_BASE/functions/service-event-handler.sh" "$fixture_root/scripts/service-event" &&
    grep -Fq "$MERV_BASE/functions/mervlan_boot_wrap.sh install" "$fixture_root/scripts/services-start" || return 1
  expected_cron=0; [ "$UPDATE_M3_RUNTIME_BOOT" = 1 ] && expected_cron=1
  actual_cron=0
  [ ! -f "$fixture_root/runtime-cron" ] ||
    actual_cron=$(grep -c 'mervlan_health' "$fixture_root/runtime-cron" 2>/dev/null || true)
  [ "$actual_cron" = "$expected_cron" ] || return 1
  [ -s "$fixture_root/runtime-mutations" ] || return 1

  merv_update_combined_read "$MERV_UPDATE_JOURNAL" || return 1
  [ "$MERV_UPDATE_COMBINED_STATE:$MERV_UPDATE_JOURNAL_ACTIVATION:$MERV_UPDATE_COMBINED_BINDING" = \
    "activation-started:1:$binding" ] && [ "$UPDATE_ACTIVATION_STARTED" = 1 ] || return 1
  sha256sum "$ARCHIVE" "$UPDATE_BACKUP_FINAL" "$UPDATE_BACKUP_FINAL.meta" \
    "$MERVLAN_BACKUP_DIR/recover.sh" "$MERVLAN_BACKUP_DIR/update_state.sh" \
    "$MERVLAN_BACKUP_DIR/recovery_state.sh" "$MERV_UPDATE_JOURNAL" "$MERV_UPDATE_QUIESCE_FILE" \
    >"$fixture_root/r3c-evidence-after" || return 1
  cmp -s "$fixture_root/r3c-evidence-before" "$fixture_root/r3c-evidence-after" || return 1
  [ -d "$UPDATE_ORIGINAL_DIR" ] && [ -d "$STAGE_DIR" ] && [ -d "$TMP_BASE/m3-target-proof" ] &&
    [ -d "$TMP_BASE/m3-backup-original-check" ] && [ -d "$UPDATE_JFFS_OLD" ] || return 1
  printf '%s\n' 'PASS durable fence before BusyBox ash target children and actual uninstall/install/probe/MAC/setupenable/disable execution'
  printf '%s\n' 'PASS RT-AX86U identity/catalog, MAC destinations, public projection, hooks/cron/quarantine/MAC Shield'
  printf '%s\n' 'PASS original config/SSH/trust/logs, no Node propagation, activation journal and retained evidence'
  awk -F'|' -v prereq_ms="$prerequisite_ms" '
    function hot(name) {
      return name ~ /^(update_m3_sha256_init|create_durable_preupdate_backup|update_m3_runtime_code_valid|update_m3_activation_ready|update_m3_activation_authority|update_m3_publication_backup_valid|update_m3_target_inventory|update_m3_trees_equal|update_m3_archive_unchanged|update_m3_prepare_original|update_m3_original_generation_valid|update_m3_publish_repair_once|update_m3_runtime_verify|update_m3_runtime_restore_mac|update_m3_target_runtime_ready)$/
    }
    $1 == "phase" {
      printf "R3C_PHASE group=%s name=%s elapsed_ms=%.3f rc=%s\n", $2, $3, $4 / 1000, $5
      if ($2 != "runtime" && $2 != "readiness") prereq_phases_us += $4
    }
    $1 == "fn" && hot($3) {
      key=$2 SUBSEP $3; fn_count[key]++; fn_inclusive[key]+=$4; fn_exclusive[key]+=$5
      if ($6 != 0) fn_failed[key]++
    }
    $1 == "child" {
      key=$2 SUBSEP $3; child_count[key]++; child_us[key]+=$4; if ($5 != 0) child_failed[key]++
    }
    $1 == "tool" {
      key=$2 SUBSEP $3; tool_count[key]++; tool_us[key]+=$4; if ($5 != 0) tool_failed[key]++
    }
    END {
      printf "R3C_PREREQ_NONPHASE_REMAINDER_MS=%.3f (fixture setup/assertions plus uncaptured controller work)\n", prereq_ms - prereq_phases_us / 1000
      for (key in fn_count) {
        split(key, part, SUBSEP)
        printf "R3C_FUNCTION group=%s name=%s calls=%d inclusive_ms=%.3f exclusive_ms=%.3f failures=%d\n", part[1], part[2], fn_count[key], fn_inclusive[key] / 1000, fn_exclusive[key] / 1000, fn_failed[key]+0
      }
      for (key in child_count) {
        split(key, part, SUBSEP)
        printf "R3C_CHILD group=%s name=%s calls=%d elapsed_ms=%.3f failures=%d\n", part[1], part[2], child_count[key], child_us[key] / 1000, child_failed[key]+0
      }
      for (key in tool_count) {
        split(key, part, SUBSEP)
        printf "R3C_TOOL group=%s name=%s calls=%d cumulative_ms=%.3f failures=%d\n", part[1], part[2], tool_count[key], tool_us[key] / 1000, tool_failed[key]+0
      }
    }
  ' "$fixture_root/r3c-timing.log" >"$fixture_root/r3c-timing-summary" || return 1
  LC_ALL=C sort "$fixture_root/r3c-timing-summary" || return 1
  if [ "${M3_R3D_FINALIZE_SUCCESS:-0}" = 1 ]; then
    update_m3_target_inventory "$MERV_BASE" >"$fixture_root/target-inventory.before-commit" || return 1
    : >"$fixture_root/target-retirement-order"
    mv() {
      /bin/mv "$@" || return $?
      if [ -f "$MERV_UPDATE_JOURNAL" ] &&
         grep -qx 'state=target-committed' "$MERV_UPDATE_JOURNAL"; then
        /bin/cp -p "$MERV_UPDATE_JOURNAL" "$fixture_root/target-committed.journal" || return 1
      fi
    }
    rm() {
      case " $* " in
        *" $UPDATE_JFFS_OLD "*) printf '%s\n' forward-old >>"$fixture_root/target-retirement-order" ;;
        *" $MERV_STATE_ROOT/target-runtime.started/boot "*) printf '%s\n' fence-boot >>"$fixture_root/target-retirement-order" ;;
        *" $MERV_UPDATE_QUIESCE_FILE "*) printf '%s\n' quiesce >>"$fixture_root/target-retirement-order" ;;
        *" $MERV_UPDATE_JOURNAL "*) printf '%s\n' journal >>"$fixture_root/target-retirement-order" ;;
      esac
      /bin/rm "$@"
    }
    rmdir() {
      case " $* " in *" $MERV_STATE_ROOT/target-runtime.started "*)
        printf '%s\n' fence-dir >>"$fixture_root/target-retirement-order" ;; esac
      /bin/rmdir "$@"
    }
    exec 7>&2
    exec 2>>"$fixture_root/r3d-finalizer.xtrace"
    PS4='+R3D_FINALIZE: '
    set -x
    finalize_rc=0
    update_m3_finalize_target || finalize_rc=$?
    set +x
    exec 2>&7
    exec 7>&-
    if [ "$finalize_rc" -ne 0 ]; then
      printf 'FAIL actual update_m3_finalize_target rc=%s\n' "$finalize_rc" >&2
      tail -n 240 "$fixture_root/r3d-finalizer.xtrace" >&2
      printf 'journal=%s\n' "$(sed -n 's/^state=//p' "$MERV_UPDATE_JOURNAL" 2>/dev/null || true)" >&2
      for file in "$MERVLAN_BACKUP_DIR/recover.sh" "$MERVLAN_BACKUP_DIR/update_state.sh" \
          "$MERV_BASE/settings/lib_update_state.sh" "$MERV_UPDATE_QUIESCE_FILE" \
          "$MERV_STATE_ROOT/target-runtime.started/boot"; do
        [ ! -e "$file" ] || sha256sum "$file" >&2
      done
      find "$MERVLAN_BACKUP_DIR" "$MERV_STATE_ROOT" -maxdepth 1 -mindepth 1 -printf '%y %p\n' 2>/dev/null >&2 || :
      return 1
    fi
    unset -f mv rm rmdir || return 1
    [ -f "$fixture_root/target-committed.journal" ] &&
      grep -qx 'state=target-committed' "$fixture_root/target-committed.journal" || return 1
    merv_update_combined_read "$fixture_root/target-committed.journal" || return 1
    [ "$MERV_UPDATE_COMBINED_STATE:$MERV_UPDATE_JOURNAL_ACTIVATION:$MERV_UPDATE_COMBINED_BINDING" = \
      "target-committed:1:$binding" ] || return 1
    [ "$(update_m3_sha256 "$UPDATE_BACKUP_FINAL")" = "$UPDATE_M3_ORIGINAL_BACKUP_SHA256" ] &&
      [ "$(update_m3_sha256 "$UPDATE_BACKUP_FINAL.meta")" = "$UPDATE_M3_ORIGINAL_META_SHA256" ] &&
      [ "$(update_m3_sha256 "$MERVLAN_BACKUP_DIR/update_state.sh")" = "$M3_R3C_TARGET_STATE_SHA256" ] || return 1
    update_m3_target_inventory "$MERV_BASE" | cmp -s - "$fixture_root/target-inventory.before-commit" || return 1
    [ ! -e "$UPDATE_JFFS_STAGE" ] && [ ! -e "$UPDATE_JFFS_OLD" ] &&
      [ ! -e "$MERV_STATE_ROOT/target-runtime.started" ] &&
      [ ! -e "$MERV_UPDATE_QUIESCE_FILE" ] && [ ! -e "$MERV_UPDATE_JOURNAL" ] &&
      [ ! -e "$MERVLAN_BACKUP_DIR/.mervlan.recovery" ] && [ ! -d "$TMP_BASE" ] || return 1
    [ "$UPDATE_M3_TARGET_RETIRED:$UPDATE_RECOVERY_REQUIRED:$UPDATE_PRESERVE_TMP:$UPDATE_QUIESCE_ACTIVE" = 1:0:0:0 ] || return 1
    [ "$UPDATE_MAINTENANCE_LOCK_OWNED:${UPDATE_RC3_MANAGER_BARRIER_OWNED:-0}" = 0:0 ] || return 1
    [ ! -e "$UPDATE_MAINTENANCE_LOCK/owner" ] &&
      [ ! -e "$UPDATE_RC3_ACTION_BARRIER_PATH/owner" ] &&
      [ ! -e "$UPDATE_RC3_MANAGER_BARRIER_PATH/owner" ] || return 1
    [ "$(cat "$fixture_root/target-retirement-order")" = \
      "$(printf 'forward-old\nfence-boot\nfence-dir\nquiesce\njournal')" ] || return 1
    [ ! -e "$fixture_root/rollback-attempts" ] && [ ! -e "$fixture_root/node-mutation" ] &&
      [ "${UPDATE_NODES_TOUCHED:-0}" = 0 ] || return 1
    printf '%s\n' 'PASS actual target-committed publication and live retirement; target, original backup, and metadata retained; workspace and owners released'
  fi
}

r3b_activate_target() {
  local fixture_root=$root binding original_inode tree proof backup_hash meta_hash cache_hash reader_hash recovery_state_hash
  local activation_start activation_end activate_rc call_line authority_line mkdir_line
  M3_R3C_CONTROLLER_FILE=$root/helpers
  tree=$TMP_BASE/updated_tree proof=$TMP_BASE/m3-target-proof
  UPDATE_JFFS_STAGE=$MERVLAN_BACKUP_DIR/.mervlan.new.$$ UPDATE_JFFS_OLD=$MERVLAN_BACKUP_DIR/.mervlan.old.$$
  MERV_MAINTENANCE_RECOVERY_ROOT=$MERVLAN_BACKUP_DIR
  MERV_MAINTENANCE_RECOVERY_MARKER=$MERVLAN_BACKUP_DIR/.mervlan.recovery
  MERV_MAC_DB_JFFS=$MERV_BASE/tmp/mac_shield.db
  merv_update_combined_read "$MERV_UPDATE_JOURNAL" || return 1
  [ "$MERV_UPDATE_COMBINED_STATE:$MERV_UPDATE_JOURNAL_ACTIVATION" = repair-verified:0 ] || return 1
  binding=$MERV_UPDATE_COMBINED_BINDING
  original_inode=$(update_m3_activation_inode "$MERV_BASE") || return 1
  backup_hash=$(update_m3_sha256 "$UPDATE_BACKUP_FINAL") || return 1
  meta_hash=$(update_m3_sha256 "$UPDATE_BACKUP_FINAL.meta") || return 1
  cache_hash=$(update_m3_sha256 "$MERVLAN_BACKUP_DIR/recover.sh") || return 1
  reader_hash=$(update_m3_sha256 "$MERVLAN_BACKUP_DIR/update_state.sh") || return 1
  recovery_state_hash=$(update_m3_sha256 "$MERVLAN_BACKUP_DIR/recovery_state.sh") || return 1
  sha256sum "$UPDATE_BACKUP_FINAL" "$UPDATE_BACKUP_FINAL.meta" \
    "$MERVLAN_BACKUP_DIR/recover.sh" "$MERVLAN_BACKUP_DIR/update_state.sh" \
    "$MERVLAN_BACKUP_DIR/recovery_state.sh" >"$fixture_root/r3b-retained-before" || return 1
  [ ! -e "$UPDATE_JFFS_STAGE" ] && [ ! -L "$UPDATE_JFFS_STAGE" ] &&
    [ ! -e "$UPDATE_JFFS_OLD" ] && [ ! -L "$UPDATE_JFFS_OLD" ] || return 1

  M3_R3C_TIMING_GROUP=activation; M3_R3C_PROFILE=1; export M3_R3C_TIMING_GROUP M3_R3C_PROFILE
  activation_start=$(/bin/date +%s%N)
  r3c_phase_begin persistent_activation
  activate_rc=0; update_m3_activate_target || activate_rc=$?
  r3c_phase_end persistent_activation "$activate_rc"
  M3_R3C_PROFILE=0; export M3_R3C_PROFILE
  activation_end=$(/bin/date +%s%N)
  [ "$activate_rc" = 0 ] || { printf 'FAIL integrated activation rc=%s\n' "$activate_rc" >&2; return 1; }
  printf 'R3B_ACTIVATION_MS=%s shell=%s\n' "$(((activation_end - activation_start) / 1000000))" "$M3_R3A_MODE"

  call_line=$(grep -n 'update_m3_publication_readback activation-started' "$M3_R3C_CONTROLLER_FILE" | head -n 1 | cut -d: -f1)
  authority_line=$(awk '/^_r3c_original_update_m3_activate_target\(\)/ { in_fn=1 }
    in_fn && /update_m3_activation_authority && merv_maintenance_recovery_direct_gate/ { print NR; exit }
    in_fn && /^}/ { exit }' "$M3_R3C_CONTROLLER_FILE")
  mkdir_line=$(awk '/^_r3c_original_update_m3_activate_target\(\)/ { in_fn=1 }
    in_fn && /mkdir "\$UPDATE_JFFS_STAGE"/ { print NR; exit }
    in_fn && /^}/ { exit }' "$M3_R3C_CONTROLLER_FILE")
  [ -n "$call_line" ] && [ -n "$authority_line" ] && [ -n "$mkdir_line" ] &&
    [ "$call_line" -lt "$authority_line" ] && [ "$authority_line" -lt "$mkdir_line" ] || {
      printf 'FAIL cached Recovery did not confirm activation before persistent stage creation\n' >&2; return 1;
    }
  merv_update_combined_read "$MERV_UPDATE_JOURNAL" || { printf 'FAIL activation journal readback\n' >&2; return 1; }
  [ "$MERV_UPDATE_COMBINED_STATE:$MERV_UPDATE_JOURNAL_ACTIVATION:$MERV_UPDATE_COMBINED_BINDING" = \
    "activation-started:1:$binding" ] && [ "$UPDATE_ACTIVATION_STARTED" = 1 ] || {
      printf 'FAIL activation journal state, binding or flag\n' >&2; return 1;
    }
  [ "$DESTRUCTIVE_TOUCHED:${UPDATE_NODES_TOUCHED:-0}" = 1:0 ] || { printf 'FAIL activation touched flags\n' >&2; return 1; }
  [ ! -e "$UPDATE_JFFS_STAGE" ] && [ -d "$UPDATE_JFFS_OLD" ] || { printf 'FAIL activation forward slots\n' >&2; return 1; }
  [ "$(update_m3_activation_inode "$UPDATE_JFFS_OLD")" = "$original_inode" ] &&
    [ "$(update_m3_activation_inode "$MERV_BASE")" = "$UPDATE_M3_ACTIVATION_STAGE_INODE" ] || {
      printf 'FAIL activation directory identity\n' >&2; return 1;
    }
  update_m3_activation_same_fs "$MERV_BASE" "$UPDATE_JFFS_OLD" || { printf 'FAIL activation same filesystem\n' >&2; return 1; }
  update_m3_activation_ready || { printf 'FAIL update_m3_activation_ready revalidation\n' >&2; return 1; }
  update_m3_target_inventory "$MERV_BASE" | cmp -s - "$proof/inventory" || { printf 'FAIL activated target inventory\n' >&2; return 1; }
  [ "$(update_m3_sha256 "$UPDATE_BACKUP_FINAL")" = "$backup_hash" ] &&
    [ "$(update_m3_sha256 "$UPDATE_BACKUP_FINAL.meta")" = "$meta_hash" ] &&
    [ "$(update_m3_sha256 "$MERVLAN_BACKUP_DIR/recover.sh")" = "$cache_hash" ] &&
    [ "$(update_m3_sha256 "$MERVLAN_BACKUP_DIR/update_state.sh")" = "$reader_hash" ] &&
    [ "$(update_m3_sha256 "$MERVLAN_BACKUP_DIR/recovery_state.sh")" = "$recovery_state_hash" ] || {
      printf 'FAIL retained archive or cached Recovery evidence\n' >&2; return 1;
    }
  [ -d "$UPDATE_ORIGINAL_DIR" ] && [ -f "$ARCHIVE" ] && [ -d "$STAGE_DIR" ] &&
    [ -d "$TMP_BASE/m3-target-proof" ] && [ -d "$TMP_BASE/m3-backup-original-check" ] || {
      printf 'FAIL retained private target transaction evidence\n' >&2; return 1;
    }
  [ ! -e "$fixture_root/target-runtime-ran" ] && [ ! -e "$fixture_root/node-mutation" ] || {
    printf 'FAIL target runtime or Node mutation was observed\n' >&2; return 1;
  }
  printf '%s\n' 'PASS integrated activation, durable binding, cached Recovery ordering, stage identity and retained original evidence'

  r3c_runtime_continue "$fixture_root" || return 1
  return 0

  sha256sum "$UPDATE_MAINTENANCE_LOCK/owner" "$UPDATE_RC3_ACTION_BARRIER_PATH/owner" \
    "$UPDATE_RC3_MANAGER_BARRIER_PATH/owner" >"$fixture_root/r3b-owner-before"
  mv() {
    /bin/mv "$@" || return $?
    if [ "${3:-}" = "$MERV_UPDATE_JOURNAL" ] && grep -qx 'state=reconciled' "$MERV_UPDATE_JOURNAL"; then
      cp -p "$MERV_UPDATE_JOURNAL" "$fixture_root/r3b-terminal-journal" || return 1
    fi
    return 0
  }
  rm() {
    case "$*" in
      "-rf $UPDATE_JFFS_STAGE"|"-rf $UPDATE_JFFS_OLD")
        merv_update_combined_read "$MERV_UPDATE_JOURNAL" || return 1
        [ "$MERV_UPDATE_COMBINED_STATE:$MERV_UPDATE_JOURNAL_ACTIVATION:$MERV_UPDATE_COMBINED_BINDING" = \
          "reconciled:1:$binding" ] || return 1 ;;
    esac
    command rm "$@"
  }
  # The integrated helper runs before the baseline driver's normal live-
  # rollback branch sources this shim. Recovery's clean runtime launch needs
  # the same synthetic firmware commands and path redirects.
  . "$fixture_root/runtime-fixture.sh"
  merv_update_combined_read "$MERV_UPDATE_JOURNAL" || return 1
  [ "$MERV_UPDATE_COMBINED_STATE:$MERV_UPDATE_JOURNAL_ACTIVATION" = activation-started:1 ] || return 1
  UPDATE_ACTIVATION_STARTED=0
  [ "$UPDATE_ACTIVATION_STARTED" = 0 ] &&
    [ "$MERV_UPDATE_JOURNAL_ACTIVATION" = 1 ] || return 1
  update_m3_rollback_original finalize || return 1
  [ "$UPDATE_ACTIVATION_STARTED" = 0 ] || return 1
  merv_update_combined_read "$fixture_root/r3b-terminal-journal" || return 1
  [ "$MERV_UPDATE_COMBINED_STATE:$MERV_UPDATE_JOURNAL_ACTIVATION:$MERV_UPDATE_COMBINED_BINDING" = \
    "reconciled:1:$binding" ] || return 1
  [ ! -e "$MERV_UPDATE_JOURNAL" ] && [ ! -e "$MERV_UPDATE_QUIESCE_FILE" ] &&
    [ ! -e "$MERVLAN_BACKUP_DIR/.mervlan.recovery" ] &&
    [ ! -e "$UPDATE_JFFS_STAGE" ] && [ ! -e "$UPDATE_JFFS_OLD" ] || return 1
  [ -f "$UPDATE_MAINTENANCE_LOCK/owner" ] &&
    [ -f "$UPDATE_RC3_ACTION_BARRIER_PATH/owner" ] &&
    [ -f "$UPDATE_RC3_MANAGER_BARRIER_PATH/owner" ] || return 1
  sha256sum -c "$fixture_root/r3b-owner-before" >/dev/null || return 1
  sha256sum "$UPDATE_BACKUP_FINAL" "$UPDATE_BACKUP_FINAL.meta" \
    "$MERVLAN_BACKUP_DIR/recover.sh" "$MERVLAN_BACKUP_DIR/update_state.sh" \
    "$MERVLAN_BACKUP_DIR/recovery_state.sh" >"$fixture_root/r3b-retained-after"
  cmp -s "$fixture_root/r3b-retained-before" "$fixture_root/r3b-retained-after" || return 1
  diff -r "$UPDATE_ORIGINAL_DIR" "$MERV_BASE" >/dev/null || return 1
  cmp -s "$fixture_root/active-before" "$MERV_MAC_DB_ACTIVE" || return 1
  if [ -f "$fixture_root/trust.before" ]; then cmp -s "$fixture_root/trust.before" "$MERV_SSH_TRUST_FILE" || return 1; fi
  (
    unset MERV_UPDATE_OWNER MERV_UPDATE_OWNER_PID MERV_UPDATE_OWNER_START MERV_UPDATE_OWNER_NONCE
    unset MERV_MAINTENANCE_DELEGATION_KIND
    merv_update_mutation_blocked || exit 1
    if merv_maintenance_direct_admit; then exit 1; fi
  ) || return 1
  printf '%s\n' 'PASS live true-original rollback restored MAC/trust/runtime and retained controller owner/barriers through terminal retirement'
}

r3b_snapshot_independent() {
  local fixture_root=$1 cold owner lock_snapshot name journal_tmp
  cold=$fixture_root/r3b-independent
  owner=$(sed -n 's/^owner_pid=//p' "$MERV_UPDATE_JOURNAL") || return 1
  lock_snapshot=$FIXTURE_LOCKDIR/r3b-controller
  mkdir -p "$cold/jffs/addons" "$cold/state" "$cold/controller-work" "$cold/runtime" "$cold/scripts" \
    "$cold/independent-tmp" "$lock_snapshot"
  cp -a "$MERVLAN_BACKUP_DIR" "$cold/jffs/addons/" || return 1
  cp -a "$MERV_BASE" "$cold/jffs/addons/mervlan" || return 1
  cp -a "$MERV_STATE_ROOT/." "$cold/state/" || return 1
  cp -a "$fixture_root"/runtime-* "$cold/" || return 1
  cp -a "$fixture_root/scripts/." "$cold/scripts/" || return 1
  cp -p "$fixture_root/target.tar.gz" "$cold/target.tar.gz" || return 1
  cp -p "$fixture_root/trust.before" "$fixture_root/r3b-retained-before" "$cold/" || return 1
  journal_tmp=$cold/state/update.journal.snapshot
  sed "s|^tmp_base=.*|tmp_base=$cold/controller-work/updates.$owner|" \
    "$cold/state/update.journal" >"$journal_tmp" &&
    mv "$journal_tmp" "$cold/state/update.journal" || return 1
  for name in mervlan_maintenance.lock mervlan_action.lock mervlan_manager.lock; do
    cp -a "$FIXTURE_LOCKDIR/$name" "$lock_snapshot/" || return 1
  done
  [ -d "$cold/jffs/addons/mervlan" ] &&
    [ -d "$cold/jffs/addons/mervlan_backups/.mervlan.old.$owner" ] &&
    [ ! -e "$cold/jffs/addons/mervlan_backups/.mervlan.new.$owner" ] || return 1
  printf 'PASS prepared independent post-install interruption snapshot for owner %s\n' "$owner"
}
R3B_HELPERS
fi

cat >"$tmp/r3c-profile-functions.sh" <<'R3C_PROFILE'
r3c_now_us() {
  local stamp seconds fraction
  stamp=${EPOCHREALTIME:-}
  if [ -z "$stamp" ]; then
    stamp=$(/bin/date +%s%N) || return 1
    case "$stamp" in ''|*N|*[!0-9]*) return 1 ;; esac
    M3_R3C_NOW_US=$((stamp / 1000))
    return 0
  fi
  seconds=${stamp%%.*}; fraction=${stamp#*.}
  case "$seconds:$fraction" in *[!0-9:.]*|:*|*:|.*) return 1 ;; esac
  M3_R3C_NOW_US=$((seconds * 1000000 + 10#$fraction))
}
r3c_phase_begin() {
  M3_R3C_PHASE_NAME=$1
  r3c_now_us || return 1
  M3_R3C_PHASE_START_US=$M3_R3C_NOW_US
}
r3c_phase_end() {
  local name=$1 rc=${2:-0}
  r3c_now_us || return 1
  printf 'phase|%s|%s|%s|%s\n' "${M3_R3C_TIMING_GROUP:-unscoped}" "$name" \
    "$((M3_R3C_NOW_US - M3_R3C_PHASE_START_US))" "$rc" >>"$M3_R3C_TIMING_LOG"
}
r3c_profiled_tool() {
  local tool=$1
  shift
  if [ "${M3_R3C_PROFILE:-0}" = 1 ] && [ -x "${M3_R3C_RUNTIME_BIN:-}/$tool" ]; then
    "$M3_R3C_RUNTIME_BIN/$tool" "$@"
  else
    command "$tool" "$@"
  fi
}
sha256sum() { r3c_profiled_tool sha256sum "$@"; }
tar() { r3c_profiled_tool tar "$@"; }
r3c_measure_call() {
  local name=$1 original=$2 depth started child elapsed exclusive rc parent diag_file
  shift 2
  if [ "${M3_R3C_PROFILE:-0}" != 1 ]; then
    if "$original" "$@"; then return 0; else return $?; fi
  fi
  r3c_now_us || return 1
  started=$M3_R3C_NOW_US
  depth=${_r3c_profile_depth:-0}
  depth=$((depth + 1)); _r3c_profile_depth=$depth
  eval "_r3c_profile_start_${depth}=$started"
  eval "_r3c_profile_children_${depth}=0"
  if [ "$name" = create_durable_preupdate_backup ] && [ "${M3_R3D_DIAGNOSTICS:-0}" = 1 ]; then
    diag_file=${M3_R3C_FIXTURE_ROOT:-${TMP_BASE:-/tmp}}/r3d-backup-preparation.xtrace
    : >"$diag_file" || return 1
    exec 9>&2
    exec 2>>"$diag_file"
    PS4='+R3D_BACKUP: '
    set -x
    if "$original" "$@"; then rc=0; else rc=$?; fi
    set +x
    exec 2>&9
    exec 9>&-
  elif "$original" "$@"; then rc=0; else rc=$?; fi
  r3c_now_us || return 1
  elapsed=$((M3_R3C_NOW_US - started))
  eval "child=\${_r3c_profile_children_${depth}:-0}"
  exclusive=$((elapsed - child)); [ "$exclusive" -ge 0 ] || exclusive=0
  parent=$((depth - 1)); _r3c_profile_depth=$parent
  if [ "$parent" -gt 0 ]; then
    eval "_r3c_profile_children_${parent}=\$((_r3c_profile_children_${parent} + elapsed))"
  fi
  printf 'fn|%s|%s|%s|%s|%s|%s\n' "${M3_R3C_TIMING_GROUP:-unscoped}" "$name" \
    "$elapsed" "$exclusive" "$rc" "$$" >>"$M3_R3C_TIMING_LOG"
  return "$rc"
}
R3C_PROFILE
: >"$tmp/r3c-profile-names"
for function_name in \
  update_m3_sha256_init create_durable_preupdate_backup update_m3_acquire_selected_source update_m3_freeze_source update_m3_bind_stage \
  update_m3_prepare_prepublication update_m3_prepare_original update_m3_original_generation_valid \
  update_m3_publish_repair update_m3_publish_repair_once update_m3_teardown_original update_m3_teardown_execute \
  update_m3_build_target_tree update_m3_activate_target update_m3_runtime_code_valid \
  update_m3_activation_ready update_m3_activation_authority update_m3_publication_backup_valid \
  update_m3_target_inventory update_m3_trees_equal update_m3_archive_unchanged \
  update_m3_runtime_verify update_m3_runtime_restore_mac update_m3_runtime_target \
  update_m3_runtime_target_once update_m3_runtime_child update_m3_target_runtime_ready \
  update_m3_runtime_authority update_m3_activation_installed_valid; do
  printf '%s() { r3c_measure_call %s _r3c_original_%s "$@"; }\n' \
    "$function_name" "$function_name" "$function_name" >>"$tmp/r3c-profile-functions.sh"
  printf '%s\n' "$function_name" >>"$tmp/r3c-profile-names"
done
export M3_R3C_PROFILE_SOURCE=$tmp/r3c-profile-functions.sh
export M3_R3C_PROFILE_NAMES=$tmp/r3c-profile-names

cat >"$tmp/r3c-import-runtime.sh" <<'R3C_IMPORT_RUNTIME'
#!/bin/sh
up=$1 fixture_root=$2 helpers=$3 fixture_locks=$4
sed -n "/^# BEGIN M3 TARGET RUNTIME$/,/^# END M3 TARGET RUNTIME$/p" "$up" |
  sed "s|/jffs/addons/mervlan|$fixture_root/jffs/addons/mervlan|g;
       s|/tmp/mervlan_tmp|$fixture_root/runtime-tmp|g;
       s|\\\$LOCKDIR|\\\$FIXTURE_LOCKDIR|g;
       s|env -i PATH=/sbin:/bin:/usr/sbin:/usr/bin|env -i PATH=$fixture_root/runtime-bin:/sbin:/bin:/usr/sbin:/usr/bin M3_R3C_PROFILE=1 M3_R3C_TIMING_LOG=$fixture_root/r3c-timing.log M3_R3C_TIMING_GROUP=__R3C_GROUP__|g;
       s|env -i PATH=$fixture_root/runtime-bin|\"$fixture_root/runtime-bin/env\" -i PATH=$fixture_root/runtime-bin|g;
       s|__R3C_GROUP__|\\\$M3_R3C_TIMING_GROUP|g;
       s|PATH=/sbin:/bin:/usr/sbin:/usr/bin|PATH=$fixture_root/runtime-bin:/sbin:/bin:/usr/sbin:/usr/bin|g;
       s|/usr/sbin/helper.sh|$fixture_root/runtime-helper.sh|g;
       s|/tmp/menuTree.js|$fixture_root/runtime-menu-generated.js|g;
       s|/www/require/modules/menuTree.js|$fixture_root/runtime-www/require/modules/menuTree.js|g;
       s|\$SERVICES_START|$fixture_root/scripts/services-start|g;
       s|\$SERVICE_EVENT_WRAPPER|$fixture_root/scripts/service-event|g;
       s|MERVLAN_RUNTIME_TMP_OVERRIDE=\"\$TMP_DIR\"|MERVLAN_RUNTIME_TMP_OVERRIDE=\"$fixture_root/runtime-tmp\"|g;
       s|/bin/sh|/bin/busybox ash|g;
       s|/bin/sh|/bin/busybox ash|g" |
  awk '
    index($0, "-i PATH=") && index($0, "M3_R3C_TIMING_GROUP") {
      print "\t\tr3c_now_us || return 1"
      print "\t\tM3_R3C_CHILD_STARTED_US=$M3_R3C_NOW_US"
      print
      next
    }
    index($0, "hash_file() {") {
      print "\t\t\tsha256sum() { \"$SIM_ROOT/runtime-bin/sha256sum\" \"$@\"; }"
      print
      next
    }
    index($0, "wait \"$pid\" || wait_rc=$?") {
      print "\twait \"$pid\" || wait_rc=$?"
      print "\tr3c_now_us || return 1"
      print "\tprintf \"child|%s|%s.%s|%s|%s\\n\" \"${M3_R3C_TIMING_GROUP:-runtime}\" \"${entry##*/}\" \"$arg\" \"$((M3_R3C_NOW_US - M3_R3C_CHILD_STARTED_US))\" \"$wait_rc\" >>\"$M3_R3C_TIMING_LOG\""
      next
    }
    { print }
  ' >>"$helpers"
R3C_IMPORT_RUNTIME
chmod 700 "$tmp/r3c-import-runtime.sh"
M3_R3C_IMPORT_RUNTIME=$tmp/r3c-import-runtime.sh
export M3_R3C_IMPORT_RUNTIME
cat >"$tmp/r3c-live-rollback-trace.sh" <<'R3C_LIVE_ROLLBACK_TRACE'
r3c_live_rollback_trace() {
  [ -n "${_m3_live_rollback:-}" ] &&
    [ ! -e "$M3_R3C_FIXTURE_LOCKS/vlan_event.lock" ] &&
    [ ! -L "$M3_R3C_FIXTURE_LOCKS/vlan_event.lock" ] &&
    [ -f "$UPDATE_MAINTENANCE_LOCK/owner" ] &&
    [ -f "$UPDATE_RC3_ACTION_BARRIER_PATH/owner" ] &&
    [ -f "$UPDATE_RC3_MANAGER_BARRIER_PATH/owner" ] &&
    [ "$(update_m3_sha256 "$MERVLAN_BACKUP_DIR/recover.sh")" = "$M3_R3C_TARGET_RECOVERY_SHA256" ] || return 89
  printf '%s' "$_m3_live_rollback" >>"$M3_R3C_FIXTURE_ROOT/live-handoff" &&
    printf x >>"$M3_R3C_FIXTURE_ROOT/rollback-attempts"
}
R3C_LIVE_ROLLBACK_TRACE
M3_R3C_LIVE_TRACE=$tmp/r3c-live-rollback-trace.sh
export M3_R3C_LIVE_TRACE
export M3_R3A_ASSERTIONS=$tmp/assertions.sh
M3_R3C_PROFILE_SOURCE=$tmp/r3c-profile-functions.sh
export M3_R3C_PROFILE_SOURCE
awk -v mode="$mode" '
  { if (mode == "activation" && NR > 44) gsub(/\$root\/backups/, "$root/jffs/addons/mervlan_backups") }
  /^mkdir "\$root\/repair-proc"/ && mode == "activation" { sub(/^mkdir /, "mkdir -p "); print; print "chmod 700 \"$root/jffs/addons/mervlan_backups\""; next }
  /^\[ -z "\$\(ls -A "\$root\/jffs\/addons\/mervlan_backups"\)" \]$/ && mode == "activation" { print; print "mkdir -p \"$root/jffs/addons/mervlan_backups/mervlan.repair.retained\""; next }
  /^repo=/ { print "repo=$M3_R3A_REPO"; next }
  /^PATH="\$root\/runtime-bin:\$PATH"$/ {
    print
    print "M3_R3C_TIMING_LOG=\$root/r3c-timing.log M3_R3C_PROFILE=1 M3_R3C_TIMING_GROUP=fixture"
    print "export M3_R3C_TIMING_LOG M3_R3C_PROFILE M3_R3C_TIMING_GROUP"
    next
  }
  /mervlan_standalone_fixture[.]b0/ { print; print ". \"$M3_R3A_ASSERTIONS\""; next }
  /'\''MERVLAN_UPDATE_RC3_MANAGER_PUBLICATION_BARRIER'\''; do$/ {
    sub(/'\''MERVLAN_UPDATE_RC3_MANAGER_PUBLICATION_BARRIER'\''; do$/, "'\''MERVLAN_UPDATE_RC3_MANAGER_PUBLICATION_BARRIER'\'' '\''M3 VERIFIED TARGET ASSEMBLY'\''; do")
    print; next
  }
  /^  for fn in update_changelog_version/ {
    sub(/update_m3_hold_clear; do$/, "update_m3_hold_clear update_normalize_script_permissions; do")
    print "  sed -n '\''/^merge_settings_json() {/,/^}/p'\'' \"$up\""
    print "  sed -n '\''/^update_normalize_script_permissions() {/,/^}/p'\'' \"$up\""
    print; next
  }
  /^tar -czf "\$root\/target[.]tar[.]gz"/ { print "r3a_configure_target \"$target\""; print "r3c_bind_target_identities \"$target\" || exit 1"; print; next }
  /^step=target-acquisition$/ {
    print "M3_R3C_TIMING_GROUP=source; M3_R3C_PROFILE=1; export M3_R3C_TIMING_GROUP M3_R3C_PROFILE"
    print "r3c_phase_begin source_acquisition_and_stage_preparation"
    print; next
  }
  /^step=original-preparation$/ {
    print "r3c_phase_end source_acquisition_and_stage_preparation 0"
    print "M3_R3C_TIMING_GROUP=preparation; M3_R3C_PROFILE=1; export M3_R3C_TIMING_GROUP M3_R3C_PROFILE"
    print; next
  }
  /^update_m3_prepare_prepublication [|][|] exit 1$/ {
    print "M3_R3C_TIMING_GROUP=fixture; M3_R3C_PROFILE=1; export M3_R3C_TIMING_GROUP M3_R3C_PROFILE"
    print "r3a_configure_original || { echo FAIL_R3C_original_configuration >&2; exit 1; }"
    print "M3_R3C_FIXTURE_ROOT=$root; export M3_R3C_FIXTURE_ROOT"
    print "M3_R3C_TIMING_GROUP=preparation; export M3_R3C_TIMING_GROUP"
    print "r3c_phase_begin original_prepublication_and_backup_preparation"
    print "prep_rc=0; update_m3_prepare_prepublication || prep_rc=$?"
    print "r3c_phase_end original_prepublication_and_backup_preparation \"$prep_rc\""
    print "M3_R3C_PROFILE=0; export M3_R3C_PROFILE"
    print "if [ \"$prep_rc\" -ne 0 ]; then"
    print "  echo \"R3D_BACKUP_PREP_DIAGNOSTICS=$root\" >&2"
    print "  [ ! -f \"$root/r3c-target-identities\" ] || cat \"$root/r3c-target-identities\" >&2"
    print "  for file in \"$STAGE_DIR/settings/lib_update_state.sh\" \"$STAGE_DIR/functions/mervlan_recover.sh\" \"$MERVLAN_BACKUP_DIR/recover.sh\" \"$MERVLAN_BACKUP_DIR/update_state.sh\"; do [ ! -f \"$file\" ] || sha256sum \"$file\" >&2; done"
    print "  find \"$MERVLAN_BACKUP_DIR\" -maxdepth 1 -printf '%f\\n' 2>/dev/null >&2 || :"
    print "  tail -n 200 \"$root/r3d-backup-preparation.xtrace\" 2>/dev/null >&2 || :"
    print "  exit 1"
    print "fi"
    next
  }
  index($0, "update_m3_publish_repair \"$mode\" || exit 1") > 0 &&
    $0 !~ /if update_m3_publish_repair/ {
    print "        M3_R3C_TIMING_GROUP=repair; M3_R3C_PROFILE=1; export M3_R3C_TIMING_GROUP M3_R3C_PROFILE"
    print "        r3c_phase_begin repair_verification_and_publication"
    print
    print "        r3c_phase_end repair_verification_and_publication 0"
    print "        M3_R3C_PROFILE=0; export M3_R3C_PROFILE"
    next
  }
  /^sync\(\) \{$/ {
    in_sync=1; print
    print "  r3c_now_us; sync_start_us=$M3_R3C_NOW_US"
    next
  }
  in_sync && /^  \/bin\/sync$/ { next }
  in_sync && /^\}$/ {
    print "  /bin/sync"
    print "  sync_rc=$?"
    print "  if [ \"${M3_R3C_PROFILE:-0}\" = 1 ]; then r3c_now_us; printf \"tool|%s|sync|%s|%s\\n\" \"$M3_R3C_TIMING_GROUP\" \"$((M3_R3C_NOW_US - sync_start_us))\" \"$sync_rc\" >>\"$M3_R3C_TIMING_LOG\"; fi"
    print "  return \"$sync_rc\""
    print; in_sync=0
    next
  }
  />"\$root\/helpers"$/ {
    print
    print "sed -i -e \"/^update_m3_target_state_valid() {/,/^}/s|d9a8b0f30a009a7d7ede5c5adde04ea77a0d53c414b928d6fec65d8cb6a13a16|$M3_R3C_TARGET_STATE_SHA256|g\" -e \"/^update_m3_recovery_target_valid() {/,/^}/s|afcb92d9d94b490a2a6a4b1d510d67eaecb1efbe392e9514b6a11076e6751a09|$M3_R3C_TARGET_RECOVERY_SHA256|g\" -e \"/^update_m3_publication_target_valid() {/,/^}/s|eaa9504849390f5caf56edc172210ed59169cfc78919934dc0b2bd47e48ecb5c|$M3_R3C_TARGET_BOOT_SHA256|g\" -e \"/^update_m3_repair_input_cohort_valid() {/,/^}/s|9a9f90113223430ad28d32652c8d54027169621020889ab1918b578c4cb683fb|$M3_R3C_TARGET_ENGINE_SHA256|g\" -e \"/^update_m3_repair_input_check() {/,/^}/s|9a9f90113223430ad28d32652c8d54027169621020889ab1918b578c4cb683fb|$M3_R3C_TARGET_ENGINE_SHA256|g\" -e \"/^update_m3_repair_input_cohort_valid() {/,/^}/s|$host_digest|$M3_R3C_TARGET_ENGINE_SHA256|g\" -e \"/^update_m3_repair_input_check() {/,/^}/s|$host_digest|$M3_R3C_TARGET_ENGINE_SHA256|g\" -e \"/^update_m3_runtime_target_once() {/,/^}/s|b73c9103c9cbb44f831476d94618cfba3b08d13dc5a443d69f9afc7f0236345e uninstall[.]sh|$M3_R3C_TARGET_UNINSTALL_SHA256 uninstall.sh|g\" -e \"/^update_m3_runtime_target_once() {/,/^}/s|c85d69bfb60653302dd6d10a5e903041541a39a434dd1dcbabb4678b95a78103 install[.]sh|$M3_R3C_TARGET_INSTALL_SHA256 install.sh|g\" -e \"/^update_m3_runtime_target_once() {/,/^}/s|0e40a6a8b504a640ae9cace1595b8418043470dce2bbde28ab9d8c426ab55351 functions/hw_probe[.]sh|$M3_R3C_TARGET_HW_PROBE_SHA256 functions/hw_probe.sh|g\" -e \"/^update_m3_runtime_target_once() {/,/^}/s|05942236773c0275f30f81c60d458c3defe7c6eb162912dc742974f9cbf2287d functions/mervlan_boot[.]sh|$M3_R3C_TARGET_BOOT_SCRIPT_SHA256 functions/mervlan_boot.sh|g\" \"$root/helpers\""
    print "sed -i -e \"/^update_m3_fleet_code_valid() {/,/^}/s|5c0e8f00484a30948a9c73de5cad1be79c7cae717f24312b90afa7c30be0c6b3|$M3_R3C_TARGET_SYNC_SHA256|g\" -e \"/^update_m3_fleet_code_valid() {/,/^}/s|3a0658e1bb9bfad46868e50c452ac12bda27881189dddaeaa3c6bee5c6727703|$M3_R3C_TARGET_MAC_SHA256|g\" \"$root/helpers\""
    print "cat \"\$M3_R3C_LIVE_TRACE\" >>\"\$root/helpers\""
    print "cat >\"\$root/r3c-live-rollback.sed\" <<R3C_LIVE_ROLLBACK_SED"
    print "/^update_m3_rollback_original() {/a\\"
    print "  r3c_live_rollback_trace"
    print "R3C_LIVE_ROLLBACK_SED"
    print "sed -i -f \"\$root/r3c-live-rollback.sed\" \"\$root/helpers\""
    print "cat \"$M3_R3A_ASSERTIONS\" >>\"$root/helpers\""
    print "sh \"$M3_R3C_IMPORT_RUNTIME\" \"$up\" \"$root\" \"$root/helpers\" \"$fixture_locks\""
    print "sed -i -e \"/^update_m3_runtime_target_once() {/,/^}/s|b73c9103c9cbb44f831476d94618cfba3b08d13dc5a443d69f9afc7f0236345e uninstall[.]sh|$M3_R3C_TARGET_UNINSTALL_SHA256 uninstall.sh|g\" -e \"/^update_m3_runtime_target_once() {/,/^}/s|c85d69bfb60653302dd6d10a5e903041541a39a434dd1dcbabb4678b95a78103 install[.]sh|$M3_R3C_TARGET_INSTALL_SHA256 install.sh|g\" -e \"/^update_m3_runtime_target_once() {/,/^}/s|0e40a6a8b504a640ae9cace1595b8418043470dce2bbde28ab9d8c426ab55351 functions/hw_probe[.]sh|$M3_R3C_TARGET_HW_PROBE_SHA256 functions/hw_probe.sh|g\" -e \"/^update_m3_runtime_target_once() {/,/^}/s|05942236773c0275f30f81c60d458c3defe7c6eb162912dc742974f9cbf2287d functions/mervlan_boot[.]sh|$M3_R3C_TARGET_BOOT_SCRIPT_SHA256 functions/mervlan_boot.sh|g\" \"$root/helpers\""
    print "while IFS= read -r fn; do sed \"s/^$fn() /_r3c_original_$fn() /\" \"$root/helpers\" >\"$root/helpers.profile\" && mv \"$root/helpers.profile\" \"$root/helpers\" || exit 1; done <\"$M3_R3C_PROFILE_NAMES\""
    print "cat \"$M3_R3C_PROFILE_SOURCE\" >>\"$root/helpers\""
    print "M3_R3C_CONTROLLER_FILE=$root/helpers; export M3_R3C_CONTROLLER_FILE"
    print "sh -n \"$root/helpers\" || exit 1"
    next
  }
  /update_m3_teardown_original && update_m3_teardown_ready [|][|] exit 1/ {
    print "            M3_R3C_TIMING_GROUP=teardown; M3_R3C_PROFILE=1; export M3_R3C_TIMING_GROUP M3_R3C_PROFILE"
    print "            r3c_phase_begin original_teardown"
    print
    print "            r3c_phase_end original_teardown 0"
    print "            M3_R3C_PROFILE=0; export M3_R3C_PROFILE"
    print "            r3a_run_integrated_assembly || exit 1"
    if (mode != "activation") print "            r3a_run_boundary || exit 1"
    next
  }
  /runtime-cron/ {
    print
    if ($0 ~ /mervlan_health/) print "            : >\"$root/cron-residue\""
    if ($0 ~ /rm /) print "            rm -f \"$root/cron-residue\""
    next
  }
  /^  if \[ "\$cleanup_rc" -eq 0 \]; then$/ {
    print "  if [ \"$cleanup_rc\" -eq 0 ]; then printf '\''R3A_FIXTURE_RETAINED=%s %s\\n'\'' \"$root\" \"$fixture_locks\""
    skip_cleanup=1
    next
  }
  skip_cleanup && /^    rm -rf "\$root" "\$fixture_locks"$/ { skip_cleanup=0; next }
  { print }
' "$repo/dev-tools/tests/local/update_m3_baseline_test.sh" >"$tmp/instrumented.sh"
chmod 700 "$tmp/instrumented.sh"
case "$engine" in
  dash) dash "$tmp/instrumented.sh" teardown-ok '' runtime ;;
  busybox) busybox ash "$tmp/instrumented.sh" teardown-ok '' runtime ;;
esac
