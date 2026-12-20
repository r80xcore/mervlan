#!/bin/sh
# GROUP=REPAIR UPDATE WEBUI
# COLLISION=0
# A single source-bound WebUI request, with a backend-owned terminal result.
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd)
. "$root/dev-tools/tests/local/js_source_helpers.sh"
ui=$root/www/index.html
asp=$root/mervlan.asp
handler=$root/functions/service-event-handler.sh
extract_js_function runUpdateFromModal "$ui" | grep -Fq 'submitRefUpdateThroughParent(parentWin, ref, logPolicy, repairMode, token)'
grep -Fq 'id="updateRepairMode"' "$ui"
! grep -Fq 'id="repairBeforeUpdate"' "$ui"
grep -Fq 'progress.token === token && progress.action === "updateref_vlanmgr"' "$ui"
grep -Fq 'prefix = mode + prefix + "_" + opts.updateToken' "$asp"
grep -Fq '"--repair=$_encoded_update_mode"' "$handler"

. /dev/stdin <<HELPERS
$(sed -n '/^decode_hex_ascii() {/,/^}/p; /^decode_update_ref_action() {/,/^}/p' "$handler")
HELPERS
[ "$(decode_update_ref_action updateref_vlanmgr_k_h_646576)" = 'refs/heads/dev|keep|off|' ]
[ "$(decode_update_ref_action updateref_vlanmgr_ac_123456abcdef_h_646576)" = 'refs/heads/dev|clear|adaptive|123456abcdef' ]
[ "$(decode_update_ref_action updateref_vlanmgr_fk_abcdeffedcba_t_7631)" = 'refs/tags/v1|keep|full|abcdeffedcba' ]
! decode_update_ref_action updateref_vlanmgr_ac_short_h_646576
! decode_update_ref_action updateref_vlanmgr_ak_123456abcdef_h_6465760a
! decode_update_ref_action updateref_vlanmgr_xc_123456abcdef_h_646576
printf '%s\n' 'PASS: Update WebUI sends one validated source, Repair mode and progress token'
node "$root/dev-tools/tests/local/update_modal_behavior_test.mjs"
