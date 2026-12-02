#!/bin/sh
# Host firmware substitutes for the private original runtime runner. The
# imported B0 files and generated public assets remain byte-exact; only fixed
# firmware paths and commands are redirected inside the isolated fixture.

runtime_fixture_menu() {
  local base=$1 page=${2:-} occupy=${3:-}
  {
    printf '%s\n' 'var menuTree = [' '{index: "menu_LAN", tabName: "LAN"},'
    if [ -n "$occupy" ]; then printf '{url: "%s", tabName: "OtherAddon"},\n' "$occupy"; fi
    if [ -n "$page" ]; then printf '{url: "%s", tabName: "MerVLAN"},\n' "$page"; fi
    printf '%s\n' '{url: "user9.asp", tabName: "OtherAddonTwo"},' \
      '{url: "NULL", tabName: "__INHERIT__"},' \
      '{index: "menu_HOME", tabName: "Home"},' \
      '{url: "home.asp", tabName: "Home"}' '];'
  } >"$base/runtime-menu-underlay.js"
}

runtime_fixture_assets() {
  local base=$1 tree=$2 src dest
  mkdir -p "$base/runtime-www/mervlan/settings" "$base/runtime-www/mervlan/docs" \
    "$base/runtime-www/mervlan/diagrams" "$base/runtime-www/mervlan/images" \
    "$base/runtime-www/mervlan/vendor" "$base/runtime-www/mervlan/.ssh" \
    "$base/runtime-www/mervlan/tmp/logs" "$base/runtime-www/mervlan/tmp/results"
  while IFS=' ' read -r src dest; do
    [ -n "$src" ] || continue
    case "$dest" in */*) mkdir -p "$base/runtime-www/mervlan/${dest%/*}" ;; esac
    cp -p "$tree/$src" "$base/runtime-www/mervlan/$dest" || return 1
  done <<'ASSETS'
www/index.html index.html
www/vlan_index_style.css vlan_index_style.css
www/vlan_form_style.css vlan_form_style.css
www/help.html help.html
www/view_logs.html view_logs.html
www/settings/loading_actions.json settings/loading_actions.json
www/vendor/marked.umd.js vendor/marked.umd.js
www/vendor/github-markdown-dark.css vendor/github-markdown-dark.css
www/vendor/THIRD_PARTY_LICENSES.md vendor/THIRD_PARTY_LICENSES.json
docs/HELP.md docs/HELP.json
docs/diagrams/topology-1_local.svg diagrams/topology-1_local.svg
docs/diagrams/topology-2_aimesh.svg diagrams/topology-2_aimesh.svg
docs/diagrams/topology-3_standalone-ap.svg diagrams/topology-3_standalone-ap.svg
docs/diagrams/topology-4_node-to-main.svg diagrams/topology-4_node-to-main.svg
docs/images/mervlan_help.svg images/mervlan_help.svg
ASSETS
  sed -n '/^merv_generate_public_hardware_profiles() {$/,/^}$/p' \
    "$tree/functions/hw_probe.sh" >"$base/catalog.sh"
  env -i PATH="$PATH" MERV_BASE="$tree" \
    PUBLIC_SETTINGS_DIR="$base/runtime-www/mervlan/settings" \
    /bin/sh -c '. "$1" && merv_generate_public_hardware_profiles' \
    runtime-catalog "$base/catalog.sh" || return 1
}

runtime_fixture_projection_reset() {
  local base=$1 tree=$2 state=${3:-correct} page=${4-user1.asp} occupy=${5:-}
  local generated="$base/runtime-menu-generated.js" effective="$base/runtime-www/require/modules/menuTree.js"
  rm -rf "$base/runtime-www/mervlan"
  mkdir -p "${effective%/*}" "$base/runtime-tmp/logs/node_workers" \
    "$base/runtime-tmp/progress" "$base/runtime-tmp/results"
  rm -f "$generated" "$effective" "$base/runtime-mountinfo" \
    "$base/runtime-www/user1.asp" "$base/runtime-www/user2.asp" \
    "$base/runtime-www/user9.asp" "$base/runtime-custom-settings" \
    "$base/runtime-metadata-written"
  runtime_fixture_menu "$base" "${page:-}" "$occupy" || return 1
  cp "$base/runtime-menu-underlay.js" "$effective"
  printf '%s\n' 'mervlan_page user1.asp' 'other_addon_page user9.asp' \
    'opaque_setting keep-this-line' >"$base/runtime-custom-settings"
  printf '%s\n' 'OTHER ADDON ASP' >"$base/runtime-www/user9.asp"
  if [ -n "$occupy" ]; then printf '%s\n' 'RESERVED ADDON ASP' >"$base/runtime-www/${occupy##*/}"; fi
  case "$state" in
    correct)
      runtime_fixture_menu "$base" "" "$occupy" || return 1
      cp "$base/runtime-menu-underlay.js" "$effective"
      runtime_fixture_menu "$base" "$page" "$occupy" || return 1
      cp "$base/runtime-menu-underlay.js" "$generated"
      runtime_fixture_menu "$base" "" "$occupy" || return 1
      rm -f "$effective"
      ln "$generated" "$effective" || return 1
      printf '41 1 0:1 /tmp/menuTree.js %s rw - none none rw\n' "$effective" >"$base/runtime-mountinfo"
      cp "$tree/mervlan.asp" "$base/runtime-www/$page"
      printf 'mervlan_page %s\nother_addon_page user9.asp\nopaque_setting keep-this-line\n' \
        "$page" >"$base/runtime-custom-settings"
      version=$(awk 'NF { print $NF; exit }' "$tree/changelog.txt")
      case "$version" in v*) ;; *) version=unknown ;; esac
      printf 'mervlan_state enabled\nmervlan_version %s\n' "$version" >>"$base/runtime-custom-settings"
      ;;
    unreserved)
      # A real unrelated LAN reservation occupies user1; the allocator must
      # select the next free page and leave that ASP and entry intact.
      if [ -z "$occupy" ]; then
        runtime_fixture_menu "$base" "" user1.asp || return 1
        cp "$base/runtime-menu-underlay.js" "$effective"
        printf '%s\n' 'RESERVED ADDON ASP' >"$base/runtime-www/user1.asp"
      fi
      printf '%s\n' 'other_addon_page user9.asp' 'opaque_setting keep-this-line' >"$base/runtime-custom-settings"
      ;;
    *) return 1 ;;
  esac
  runtime_fixture_assets "$base" "$tree"
  [ -f "$base/runtime-tmp/logs/cli_output.log" ] || printf 'preserve-cli_output-log\n' >"$base/runtime-tmp/logs/cli_output.log"
  [ -f "$base/runtime-tmp/logs/vlan_manager.log" ] || printf 'preserve-vlan_manager-log\n' >"$base/runtime-tmp/logs/vlan_manager.log"
  [ -f "$base/runtime-tmp/logs/boot_wrap.log" ] || printf 'preserve-boot_wrap-log\n' >"$base/runtime-tmp/logs/boot_wrap.log"
  [ -f "$base/runtime-tmp/results/vlan_clients.json" ] || : >"$base/runtime-tmp/results/vlan_clients.json"
  ln -s "$tree/settings/settings.json" "$base/runtime-www/mervlan/settings/settings.json"
  for file in cli_output vlan_manager boot_wrap; do
    ln -s "$base/runtime-tmp/logs/$file.log" "$base/runtime-www/mervlan/tmp/logs/$file.json"
  done
  ln -s "$base/runtime-tmp/logs/node_workers" "$base/runtime-www/mervlan/tmp/logs/node_workers"
  ln -s "$base/runtime-tmp/results/vlan_clients.json" "$base/runtime-www/mervlan/tmp/results/vlan_clients.json"
  ln -s "$base/runtime-tmp/progress" "$base/runtime-www/mervlan/tmp/progress"
  : >"$base/runtime-mountinfo" 2>/dev/null || :
  if [ "$state" = correct ]; then
    printf '41 1 0:1 /tmp/menuTree.js %s rw - none none rw\n' "$effective" >"$base/runtime-mountinfo"
  fi
}

runtime_fixture_prepare() {
  local base=$1 live=$2 file fixture_productid=${M3_R3C_ORIGINAL_PRODUCTID:-B0-FIXTURE}
  mkdir -p "$base/runtime-bin" "$base/runtime-rules" "$base/runtime-tmp/logs" \
    "$base/runtime-tmp/locks" "$base/runtime-tmp/progress" "$base/runtime-tmp/results" \
    "$base/runtime-www" "$base/scripts"
  for file in services-start service-event; do
    [ -e "$base/scripts/$file" ] || printf '#!/bin/sh\n' >"$base/scripts/$file"
    chmod 755 "$base/scripts/$file"
  done
  sed "s|\"PRODUCTID\": \"\"|\"PRODUCTID\": \"$fixture_productid\"|" \
    "$live/settings/settings.json" |
    sed 's/"MAX_SSIDS": "0"/"MAX_SSIDS": "1"/;
         s/"ETH_PORTS": \[\]/"ETH_PORTS": ["eth1"]/;
         s/"ETH1_VLAN": "none"/"ETH1_VLAN": "10"/' >"$base/runtime-settings"
  cp "$base/runtime-settings" "$live/settings/settings.json"
  case "${runtime:-}" in *projection*)
    mkdir -p "$live/.ssh"
    printf '%s\n' 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFIXTUREONLY fixture@host' >"$live/.ssh/vlan_manager.pub"
    chmod 644 "$live/.ssh/vlan_manager.pub" ;;
  esac
  runtime_fixture_projection_reset "$base" "$live" correct user1.asp || return 1
  : >"$base/runtime-rules/INPUT"
  printf '%s\n' '-A FORWARD -p IPv4 --ip-proto udp --ip-dport 68 -j ACCEPT' >"$base/runtime-rules/FORWARD"
  : >"$base/runtime-rules/OUTPUT"
  cat >"$base/runtime-helper.sh" <<'HELPER'
am_get_webui_page() {
  am_webui_page=none
  [ "$SIM_FAULT" != projection-no-page ] || return 0
  n=1
  while [ "$n" -le 8 ]; do
    candidate="user$n.asp"
    if [ ! -e "$SIM_ROOT/runtime-www/$candidate" ] &&
       ! grep -Eq "url:[[:space:]]*\"$candidate\"" "$SIM_ROOT/runtime-www/require/modules/menuTree.js" \
         "$SIM_ROOT/runtime-menu-generated.js" 2>/dev/null; then
      am_webui_page=$candidate
      return 0
    fi
    n=$((n + 1))
  done
  return 0
}
am_settings_get() {
  [ "$#" = 1 ] || return 1
  if [ "$SIM_FAULT" = projection-metadata-readback ] && [ -f "$SIM_ROOT/runtime-metadata-written" ]; then
    printf 'incorrect\n'
    return 0
  fi
  awk -v key="$1" '$1==key { n++; value=$2 } END { if (n==1) print value; else exit 1 }' \
    "$SIM_ROOT/runtime-custom-settings"
}
am_settings_set() {
  [ "$#" = 2 ] || return 1
  [ "$SIM_FAULT" != projection-metadata-readback ] || : >"$SIM_ROOT/runtime-metadata-written"
  awk -v key="$1" -v value="$2" '
    $1==key { if (!done++) print key, value; next }
    { print }
    END { if (!done) print key, value }
  ' "$SIM_ROOT/runtime-custom-settings" >"$SIM_ROOT/runtime-custom-settings.new" || return 1
  /bin/mv "$SIM_ROOT/runtime-custom-settings.new" "$SIM_ROOT/runtime-custom-settings"
}
HELPER
  cat >"$base/runtime-bin/nvram" <<'NVRAM'
#!/bin/sh
case "$*" in
  'get productid') printf 'B0-FIXTURE\n' ;;
  show) printf 'wl0_ifname=eth5\n' ;;
  get\ *) : ;;
  *) exit 71 ;;
esac
NVRAM
  cat >"$base/runtime-bin/cru" <<'CRU'
#!/bin/sh
case "$1" in
  l) [ ! -f "$SIM_ROOT/runtime-cron" ] || cat "$SIM_ROOT/runtime-cron" ;;
  d) rm -f "$SIM_ROOT/runtime-cron" ;;
  a)
    [ "$2" = mervlan_health ] || exit 71
    case "$SIM_FAULT" in no-cron) exit 0 ;; authority) rm -f "$RUNTIME_LOCK/owner" ;; interrupted) kill -TERM "$PPID"; exit 1 ;; esac
    printf '%s #%s#\n' "$3" "$2" >"$SIM_ROOT/runtime-cron" ;;
  *) exit 71 ;;
esac
CRU
  cat >"$base/runtime-bin/ebtables" <<'EBTABLES'
#!/bin/sh
[ "$1:$2" = -t:filter ] || exit 71
shift 2
op=$1
shift
dir=$SIM_ROOT/runtime-rules
case "$op" in
  -L)
    format=normal
    for opt do [ "$opt" != --Lx ] || format=restore; done
    [ "$SIM_FAULT" != hold-incomplete-inventory ] || {
      printf '%s\n' 'ebtables -t filter -P FORWARD ACCEPT'
      exit 0
    }
    case "${1:-}" in
      ''|--Lx)
        [ "$format" != normal ] || printf '%s\n' 'Bridge table: filter'
        set -- "$dir"/* ;;
      *) set -- "$dir/$1" ;;
    esac
    for chain do
      [ -f "$chain" ] || exit 1
      name=${chain##*/}
      case "$name" in INPUT|FORWARD|OUTPUT) policy=ACCEPT ;; *) policy=RETURN ;; esac
      if [ "$format" = restore ]; then
        [ "$policy" != RETURN ] || printf 'ebtables -t filter -N %s\n' "$name"
        sed "s/^-A /ebtables -t filter -A /" "$chain" || exit 1
      else
        printf 'Bridge chain: %s, entries: %s, policy: %s\n' "$name" "$(awk 'END {print NR}' "$chain")" "$policy"
        sed 's/^-A [^ ]* //' "$chain" || exit 1
      fi
    done ;;
  -N) [ ! -e "$dir/$1" ] && : >"$dir/$1" ;;
  -X) rm "$dir/$1" ;;
  -F) [ -f "$dir/$1" ] && : >"$dir/$1" ;;
  -I|-A)
    chain=$1; shift
    [ -f "$dir/$chain" ] && printf '%s\n' "-A $chain $*" >>"$dir/$chain" ;;
  -D)
    chain=$1; shift
    awk -v rule="-A $chain $*" '$0==rule && !removed { removed=1; next }
      {print} END {if (!removed) exit 1}' "$dir/$chain" >"$dir/$chain.new" &&
       mv "$dir/$chain.new" "$dir/$chain" ;;
  *) exit 71 ;;
esac
EBTABLES
  cat >"$base/runtime-bin/mount" <<'MOUNT'
#!/bin/sh
[ "$#" = 4 ] && [ "$1:$2" = -o:bind ] || exit 71
src=$3 dest=$4
case "$SIM_FAULT" in projection-mount-fail) exit 71 ;; esac
[ -f "$src" ] && [ -f "$SIM_ROOT/runtime-menu-underlay.js" ] || exit 72
rm -f "$dest" && ln "$src" "$dest" || exit 73
printf '41 1 0:1 /tmp/menuTree.js %s rw - none none rw\n' "$dest" >"$SIM_ROOT/runtime-mountinfo" || exit 74
case "$SIM_FAULT" in projection-interrupt) kill -TERM "$PPID"; exit 143 ;; esac
MOUNT
  cat >"$base/runtime-bin/umount" <<'UMOUNT'
#!/bin/sh
[ "$#" = 1 ] && [ "$1" = "$SIM_ROOT/runtime-www/require/modules/menuTree.js" ] || exit 71
case "$SIM_FAULT" in projection-unmount-fail) exit 71 ;; esac
rm -f "$1" "$SIM_ROOT/runtime-mountinfo" && cp "$SIM_ROOT/runtime-menu-underlay.js" "$1"
UMOUNT
  cat >"$base/runtime-bin/mv" <<'MV'
#!/bin/sh
last=
for last do :; done
case "$SIM_FAULT:$last" in
  projection-publish-fail:*runtime-www*) exit 71 ;;
esac
exec /bin/mv "$@"
MV
  cat >"$base/runtime-bin/cat" <<'CAT'
#!/bin/sh
if [ "$SIM_FAULT" = projection-temp-partial ] && [ "$1" = "$SIM_PARTIAL_SOURCE" ]; then
  /usr/bin/head -c 64 "$1"
  exit 1
fi
exec /bin/cat "$@"
CAT
  chmod 700 "$base/runtime-bin/"*
  printf 'pass\n' >"$base/runtime-fault"
}

runtime_fixture_projection_fault() {
  local base=$1 tree=$2 fault=$3 page="$base/runtime-www/mervlan"
  case "$fault" in
    projection-matrix)
      runtime_fixture_projection_reset "$base" "$tree" correct user1.asp || return 1
      sed '/tabName: "MerVLAN"/a {url: "user1.asp", tabName: "MerVLAN"},' \
        "$base/runtime-menu-generated.js" >"$base/runtime-menu-duplicate"
      cp "$base/runtime-menu-duplicate" "$base/runtime-menu-generated.js"
      rm -f "$base/runtime-www/require/modules/menuTree.js"
      ln "$base/runtime-menu-generated.js" "$base/runtime-www/require/modules/menuTree.js"
      printf '41 1 0:1 /tmp/menuTree.js %s rw - none none rw\n' \
        "$base/runtime-www/require/modules/menuTree.js" >"$base/runtime-mountinfo"
      rm -f "$page/index.html" "$page/help.html" "$page/settings/hardware_profiles.json" \
        "$page/vendor/THIRD_PARTY_LICENSES.json" "$page/tmp/logs/vlan_manager.json" \
        "$page/tmp/results/vlan_clients.json" "$base/runtime-www/user1.asp"
      printf 'stale asset\n' >"$page/vlan_index_style.css"
      rm -f "$page/settings/settings.json"
      ln -s "$base/runtime-wrong-settings" "$page/settings/settings.json"
      printf 'wrong target\n' >"$base/runtime-wrong-settings"
      printf 'stale logs must survive\n' >>"$base/runtime-tmp/logs/cli_output.log"
      ;;
    projection-no-page|projection-interrupt)
      runtime_fixture_projection_reset "$base" "$tree" unreserved '' user1.asp || return 1 ;;
    projection-duplicate)
      runtime_fixture_projection_reset "$base" "$tree" correct user1.asp || return 1
      sed '/tabName: "MerVLAN"/a {url: "user1.asp", tabName: "MerVLAN"},' \
        "$base/runtime-menu-generated.js" >"$base/runtime-menu-duplicate"
      cp "$base/runtime-menu-duplicate" "$base/runtime-menu-generated.js"
      rm -f "$base/runtime-www/require/modules/menuTree.js"
      ln "$base/runtime-menu-generated.js" "$base/runtime-www/require/modules/menuTree.js"
      ;;
    projection-conflict)
      runtime_fixture_projection_reset "$base" "$tree" correct user1.asp || return 1
      sed 's/^mervlan_page user1.asp$/mervlan_page user2.asp/' \
        "$base/runtime-custom-settings" >"$base/runtime-custom-settings.new"
      /bin/mv "$base/runtime-custom-settings.new" "$base/runtime-custom-settings" ;;
    projection-menu-conflict)
      runtime_fixture_projection_reset "$base" "$tree" correct user1.asp || return 1
      sed '/tabName: "MerVLAN"/a {url: "user2.asp", tabName: "MerVLAN"},' \
        "$base/runtime-menu-generated.js" >"$base/runtime-menu-conflict"
      cp "$base/runtime-menu-conflict" "$base/runtime-menu-generated.js"
      rm -f "$base/runtime-www/require/modules/menuTree.js"
      ln "$base/runtime-menu-generated.js" "$base/runtime-www/require/modules/menuTree.js"
      printf '41 1 0:1 /tmp/menuTree.js %s rw - none none rw\n' \
        "$base/runtime-www/require/modules/menuTree.js" >"$base/runtime-mountinfo" ;;
    projection-obstructed)
      runtime_fixture_projection_reset "$base" "$tree" correct user1.asp || return 1
      rm -f "$page/vlan_index_style.css" && mkdir "$page/vlan_index_style.css" ;;
    projection-publish-fail|projection-temp-partial)
      runtime_fixture_projection_reset "$base" "$tree" correct user1.asp || return 1
      printf 'stale\n' >"$page/index.html" ;;
    projection-mount-fail|projection-unmount-fail|hold-incomplete-inventory)
      runtime_fixture_projection_reset "$base" "$tree" correct user1.asp || return 1
      printf 'stale\n' >"$page/index.html" ;;
    projection-metadata-readback)
      runtime_fixture_projection_reset "$base" "$tree" unreserved '' user1.asp || return 1 ;;
    *) return 1 ;;
  esac
}

runtime_fixture_projection_assert() {
  local base=$1 tree=$2 src dest page version actual
  for pair in \
    'www/index.html index.html' 'www/vlan_index_style.css vlan_index_style.css' \
    'www/vlan_form_style.css vlan_form_style.css' 'www/help.html help.html' \
    'www/view_logs.html view_logs.html' 'www/settings/loading_actions.json settings/loading_actions.json' \
    'www/vendor/marked.umd.js vendor/marked.umd.js' \
    'www/vendor/github-markdown-dark.css vendor/github-markdown-dark.css' \
    'www/vendor/THIRD_PARTY_LICENSES.md vendor/THIRD_PARTY_LICENSES.json' \
    'docs/HELP.md docs/HELP.json' 'docs/diagrams/topology-1_local.svg diagrams/topology-1_local.svg' \
    'docs/diagrams/topology-2_aimesh.svg diagrams/topology-2_aimesh.svg' \
    'docs/diagrams/topology-3_standalone-ap.svg diagrams/topology-3_standalone-ap.svg' \
    'docs/diagrams/topology-4_node-to-main.svg diagrams/topology-4_node-to-main.svg' \
    'docs/images/mervlan_help.svg images/mervlan_help.svg'; do
    set -- $pair; src=$1; dest=$2
    cmp -s "$tree/$src" "$base/runtime-www/mervlan/$dest" || return 1
  done
  sed -n '/^merv_generate_public_hardware_profiles() {$/,/^}$/p' \
    "$tree/functions/hw_probe.sh" >"$base/assert-catalog.sh" || return 1
  mkdir -p "$base/assert-settings"
  env -i PATH="$PATH" MERV_BASE="$tree" PUBLIC_SETTINGS_DIR="$base/assert-settings" \
    /bin/sh -c '. "$1" && merv_generate_public_hardware_profiles' \
    runtime-catalog "$base/assert-catalog.sh" || return 1
  cmp -s "$base/assert-settings/hardware_profiles.json" \
    "$base/runtime-www/mervlan/settings/hardware_profiles.json" || return 1
  [ "$(readlink "$base/runtime-www/mervlan/settings/settings.json")" = \
    "$base/jffs/addons/mervlan/settings/settings.json" ] || return 1
  for pair in \
    'tmp/logs/cli_output.json runtime-tmp/logs/cli_output.log' \
    'tmp/logs/vlan_manager.json runtime-tmp/logs/vlan_manager.log' \
    'tmp/logs/boot_wrap.json runtime-tmp/logs/boot_wrap.log' \
    'tmp/logs/node_workers runtime-tmp/logs/node_workers' \
    'tmp/results/vlan_clients.json runtime-tmp/results/vlan_clients.json' \
    'tmp/progress runtime-tmp/progress'; do
    set -- $pair; [ "$(readlink "$base/runtime-www/mervlan/$1")" = "$base/$2" ] || return 1
  done
  page=$(awk '$1=="mervlan_page" { print $2 }' "$base/runtime-custom-settings")
  case "$page" in
    user1.asp)
      cmp -s "$tree/mervlan.asp" "$base/runtime-www/user1.asp" || return 1
      [ "$(find "$base/runtime-www" -maxdepth 1 -name 'user*.asp' -type f | wc -l | tr -d '[:space:]')" = 2 ] || return 1
      ;;
    user2.asp)
      grep -Fqx 'RESERVED ADDON ASP' "$base/runtime-www/user1.asp" || return 1
      cmp -s "$tree/mervlan.asp" "$base/runtime-www/user2.asp" || return 1
      [ "$(find "$base/runtime-www" -maxdepth 1 -name 'user*.asp' -type f | wc -l | tr -d '[:space:]')" = 3 ] || return 1
      ;;
    *) return 1 ;;
  esac
  grep -Fqx 'OTHER ADDON ASP' "$base/runtime-www/user9.asp" || return 1
  [ ! -e "$base/runtime-www/user3.asp" ] || return 1
  [ -n "$page" ] && [ "$(grep -c 'tabName: "MerVLAN"' "$base/runtime-menu-generated.js")" = 1 ] || return 1
  grep -Fq "url: \"$page\", tabName: \"MerVLAN\"" "$base/runtime-menu-generated.js" || return 1
  grep -Fq 'tabName: "OtherAddonTwo"' "$base/runtime-menu-generated.js" || return 1
  grep -Fq 'url: "home.asp", tabName: "Home"' "$base/runtime-menu-generated.js" || return 1
  [ "$base/runtime-menu-generated.js" -ef "$base/runtime-www/require/modules/menuTree.js" ] || return 1
  cmp -s "$base/runtime-menu-generated.js" "$base/runtime-www/require/modules/menuTree.js" || return 1
  grep -Fqx "41 1 0:1 /tmp/menuTree.js $base/runtime-www/require/modules/menuTree.js rw - none none rw" \
    "$base/runtime-mountinfo" || return 1
  actual=$(awk '$1=="mervlan_page" {print $2}' "$base/runtime-custom-settings")
  [ "$actual" = "$page" ] || return 1
  grep -qx 'other_addon_page user9.asp' "$base/runtime-custom-settings" || return 1
  grep -qx 'opaque_setting keep-this-line' "$base/runtime-custom-settings" || return 1
  [ "$(awk '$1=="mervlan_state" {print $2}' "$base/runtime-custom-settings")" = enabled ] || return 1
  version=$(awk 'NF { print $NF; exit }' "$tree/changelog.txt"); case "$version" in v*) ;; *) version=unknown ;; esac
  [ "$(awk '$1=="mervlan_version" {print $2}' "$base/runtime-custom-settings")" = "$version" ] || return 1
  for src in cli_output vlan_manager boot_wrap; do
    grep -Fq "preserve-$src-log" "$base/runtime-tmp/logs/$src.log" || return 1
  done
  if [ -f "$tree/.ssh/vlan_manager.pub" ]; then
    cmp -s "$tree/.ssh/vlan_manager.pub" "$base/runtime-www/mervlan/.ssh/vlan_manager.json" || return 1
  else
    [ ! -e "$base/runtime-www/mervlan/.ssh/vlan_manager.json" ] &&
      [ ! -L "$base/runtime-www/mervlan/.ssh/vlan_manager.json" ] || return 1
  fi
  ! find "$base/runtime-www" -name '*.mervlan-new.*' -print | grep . || return 1
  return 0
}

# Redirect only the new private launch. Ordinary fixture subprocesses retain
# their original transport. All mount/unmount operations are synthetic file
# and mountinfo changes under runtime-www; no host mount operation is invoked.
env() {
  case "$1:$2:${3:-}" in
    -i:PATH=*:RUNTIME_PARENT=*) ;;
    *) command env "$@"; return ;;
  esac
  local arg previous= tree= work= base=$root fault
  fault=$(cat "$base/runtime-fault")
  for arg do case "$previous" in -s) tree=$arg ;; esac; previous=$arg; done
  work=$arg
  [ -d "$tree/settings" ] && [ -d "$work" ] || return 1
  case "$fault" in
    bad-executable) printf '\n# damage\n' >>"$tree/functions/mervlan_boot.sh" ;;
    bad-dependency) printf '\n# damage\n' >>"$tree/settings/lib_mervqt.sh" ;;
    hold)
      mkdir -p "$FIXTURE_LOCKDIR/dhcp_hold"
      : >"$FIXTURE_LOCKDIR/dhcp_hold/recovery.pending" ;;
    stale-result) printf 'runtime-verified|prior-attempt\n' >"$work/runtime.result" ;;
    nonzero) printf '### >>> MERVLAN START: service-event [tpl=service-event.v2.tpl md5=orphan]\n' >"$base/scripts/service-event" ;;
    projection-*) runtime_fixture_projection_fault "$base" "$tree" "$fault" || return 1 ;;
  esac
  sed "s|/tmp/mervlan_tmp|$base/runtime-tmp|g;
       s|/jffs/scripts|$base/scripts|g;
       s|/www/user/mervlan|$base/runtime-www/mervlan|g;
       s|/jffs/addons/custom_settings.txt|$base/runtime-custom-settings|g" \
    "$tree/settings/var_settings.sh" >"$work/fixture-paths" || return 1
  cat >>"$work/fixture-paths" <<'FIXTURE_MOUNT_COMMANDS'
mount() {
  [ -x "$SIM_ROOT/runtime-bin/mount" ] || return 127
  "$SIM_ROOT/runtime-bin/mount" "$@"
}
umount() {
  [ -x "$SIM_ROOT/runtime-bin/umount" ] || return 127
  "$SIM_ROOT/runtime-bin/umount" "$@"
}
FIXTURE_MOUNT_COMMANDS
  sed 's@^\. "\$_rr_tree/settings/var_settings.sh" ||@. "$SIM_BINDER" ||@' >"$work/fixture-launch.raw" || return 1
  grep -Fq '. "$SIM_BINDER" || _rr_fail paths' "$work/fixture-launch.raw" || return 1
  ! grep -Fq '. "$_rr_tree/settings/var_settings.sh" ||' "$work/fixture-launch.raw" || return 1
  sed "s|_rr_menu_generated=/tmp/menuTree.js|_rr_menu_generated=$base/runtime-menu-generated.js|g;
       s|_rr_menu_effective=/www/require/modules/menuTree.js|_rr_menu_effective=$base/runtime-www/require/modules/menuTree.js|g;
       s|/proc/self/mountinfo|$base/runtime-mountinfo|g;
       s|/usr/sbin/helper.sh|$base/runtime-helper.sh|g" \
    "$work/fixture-launch.raw" >"$work/fixture-launch" || return 1
  shift 2
  for arg do shift; [ "$arg" != /bin/sh ] || arg=$FIXTURE_SHELL; set -- "$@" "$arg"; done
  command env -i PATH="$base/runtime-bin:/usr/sbin:/usr/bin:/sbin:/bin" \
    SIM_ROOT="$base" SIM_FAULT="$fault" SIM_BINDER="$work/fixture-paths" \
    SIM_PARTIAL_SOURCE="$tree/www/index.html" \
    LOG_SYSLOG=0 LOGROOT="$base/runtime-tmp/logs" \
    MERV_REINSTALL_WWW_USER_ROOT="$base/runtime-www" MERV_REINSTALL_MENU_TREE="$base/runtime-menu-generated.js" \
    MERV_DHCP_HOLD_TEST_MODE=1 MERV_DHCP_HOLD_TEST_ROOT="$FIXTURE_LOCKDIR" \
    MERV_DHCP_HOLD_STATE_ROOT="$FIXTURE_LOCKDIR/dhcp_hold" \
    MERV_DHCP_HOLD_LEGACY_MARKER="$FIXTURE_LOCKDIR/merv_dhcp_hold.active" \
    "$@" <"$work/fixture-launch"
}
