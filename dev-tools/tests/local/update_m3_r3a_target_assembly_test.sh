#!/bin/sh
set -eu
repo=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd)
engine=$1 variant=$2 mode=${3:-qualification}
case "$engine:$variant:$mode" in
  dash:present:qualification|busybox:absent:qualification|dash:present:activation|busybox:present:activation) ;;
  *) exit 2 ;;
esac
tmp=$(mktemp -d /tmp/mervlan_m3_r3a.XXXXXX)
cleanup() { rc=$?; [ "$rc" -ne 0 ] || rm -rf "$tmp"; }
trap cleanup EXIT
for key in host1 host2 client; do ssh-keygen -q -t ed25519 -N '' -f "$tmp/$key" >/dev/null 2>&1; done
R3A_HOST1_KEY=$(awk '{print $2}' "$tmp/host1.pub")
R3A_HOST1_FP=$(ssh-keygen -lf "$tmp/host1.pub" -E sha256 | awk '{print $2}')
R3A_HOST2_KEY=$(awk '{print $2}' "$tmp/host2.pub")
R3A_HOST2_FP=$(ssh-keygen -lf "$tmp/host2.pub" -E sha256 | awk '{print $2}')
R3A_CLIENT_KEY=$tmp/client
export R3A_HOST1_KEY R3A_HOST1_FP R3A_HOST2_KEY R3A_HOST2_FP R3A_CLIENT_KEY
export M3_R3A_CASE=$variant M3_R3A_REPO=$repo M3_R3A_MODE=$mode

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
  chmod 600 "$target/.ssh/vlan_manager" && chmod 644 "$target/.ssh/vlan_manager.pub"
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

if [ "$mode" = activation ]; then
  sed -n '/^# BEGIN M3 PERSISTENT ACTIVATION$/,/^# END M3 PERSISTENT ACTIVATION$/p' \
    "$repo/functions/update_mervlan.sh" >>"$tmp/assertions.sh"
  cat >>"$tmp/assertions.sh" <<'R3B_HELPERS'
r3b_activate_target() {
  local fixture_root=$root binding original_inode tree proof backup_hash meta_hash cache_hash reader_hash recovery_state_hash
  local activation_start activation_end activate_rc call_line cache_line mkdir_line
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

  activation_start=$(/bin/date +%s%N)
  exec 9>&2; exec 2>>"$fixture_root/r3b-activation.trace"; set -x
  activate_rc=0; update_m3_activate_target || activate_rc=$?
  set +x; exec 2>&9; exec 9>&-
  activation_end=$(/bin/date +%s%N)
  [ "$activate_rc" = 0 ] || { printf 'FAIL integrated activation rc=%s\n' "$activate_rc" >&2; return 1; }
  printf 'R3B_ACTIVATION_MS=%s shell=%s\n' "$(((activation_end - activation_start) / 1000000))" "$M3_R3A_MODE"

  call_line=$(grep -n 'update_m3_publication_readback activation-started' "$fixture_root/r3b-activation.trace" | tail -n 1 | cut -d: -f1)
  cache_line=$(grep -n 'recover.sh update-status' "$fixture_root/r3b-activation.trace" | tail -n 1 | cut -d: -f1)
  mkdir_line=$(grep -n "mkdir $UPDATE_JFFS_STAGE" "$fixture_root/r3b-activation.trace" | tail -n 1 | cut -d: -f1)
  [ -n "$call_line" ] && [ -n "$cache_line" ] && [ -n "$mkdir_line" ] &&
    [ "$call_line" -lt "$cache_line" ] && [ "$cache_line" -lt "$mkdir_line" ] || {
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

  r3b_snapshot_independent "$fixture_root" || return 1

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

export M3_R3A_ASSERTIONS=$tmp/assertions.sh
awk -v mode="$mode" '
  /^printf .*PASS complete installed baseline/ { standalone_done=1 }
  { if (mode == "activation" && standalone_done) gsub(/\$root\/backups/, "$root/jffs/addons/mervlan_backups") }
  /^mkdir "\$root\/repair-proc"/ && mode == "activation" { sub(/^mkdir /, "mkdir -p "); print; print "chmod 700 \"$root/jffs/addons/mervlan_backups\""; next }
  /^\[ -z "\$\(ls -A "\$root\/jffs\/addons\/mervlan_backups"\)" \]$/ && mode == "activation" { print; print "mkdir -p \"$root/jffs/addons/mervlan_backups/mervlan.repair.retained\""; next }
  /^repo=/ { print "repo=$M3_R3A_REPO"; next }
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
  /^tar -czf "\$root\/target[.]tar[.]gz"/ { print "r3a_configure_target \"$target\""; print; next }
  /^update_m3_prepare_prepublication [|][|] exit 1$/ { print "r3a_configure_original || exit 1"; print; next }
  />"\$root\/helpers"$/ {
    print
    print "cat \"$M3_R3A_ASSERTIONS\" >>\"$root/helpers\""
    print "sh -n \"$root/helpers\" || exit 1"
    next
  }
  /update_m3_teardown_original && update_m3_teardown_ready [|][|] exit 1/ {
    print; print "            r3a_run_integrated_assembly || exit 1"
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
  busybox) busybox sh "$tmp/instrumented.sh" teardown-ok '' runtime ;;
esac

