#!/bin/sh
set -eu
export MERV_UPDATE_QUIESCE_WAIT_SEC=0
live=/jffs/addons/mervlan
update() {
  /bin/sh "$1" local "/qualification/$2.tgz" "--repair=$3"
  test ! -e /jffs/addons/mervlan_state/update.journal
  test ! -e /jffs/addons/mervlan_state/update.quiesce
  test ! -e /jffs/addons/mervlan_state/target-runtime.started
  printf 'PASS completed %s %s\n' "$2" "$3"
}
update /qualification/controller.sh first adaptive
update "$live/functions/update_mervlan.sh" first full
update "$live/functions/update_mervlan.sh" changed adaptive
FULL=1 /bin/sh /qualification/pkg/mervlan-corrected/functions/update_mervlan_repair.sh local /qualification/first.tgz
update "$live/functions/update_mervlan.sh" changed full
for path in install.sh uninstall.sh functions/mervlan_boot.sh functions/hw_probe.sh \
  functions/sync_nodes.sh settings/mac_shield_snapshot.sh settings/lib_owner_lock.sh; do
  cmp -s "$live/$path" "/qualification/pkg/mervlan-changed/$path"
done
backups=/jffs/addons/mervlan_backups
before=$(ls -A "$backups")
if /bin/sh "$live/functions/update_mervlan.sh" local /qualification/incompatible.tgz --repair=adaptive; then
  printf '%s\n' 'FAIL accepted incompatible target runtime' >&2
  exit 1
fi
[ "$(ls -A "$backups")" = "$before" ]
cmp -s "$live/install.sh" /qualification/pkg/mervlan-changed/install.sh
grep -Fq 'Target archive lacks a required combined Update runtime or fleet contract' /tmp/mervlan_tmp/logs/cli_output.log
printf '%s\n' 'PASS incompatible runtime refused before backup, publication and teardown'
