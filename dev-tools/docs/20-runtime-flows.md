# Runtime flows

## Apply

There are three user-visible modes:

1. **Local Apply** invokes `mervlan_manager.sh` on the main router.
2. **Nodes Only** invokes `execute_nodes.sh nodesonly`, skipping local VLAN
   mutation.
3. **Main + Nodes** invokes `execute_nodes.sh`, which coordinates both sides.

Every mode must end with exactly one coordinated snapshot/client refresh. The
loading task remains active until that final observation generation completes.
The progress phase is `Refreshing client inventory...`.

Each asynchronous action has one authenticated owner and one terminal result.
Busy, malformed, unknown-owner, invalid-parent, and cleanup-failure outcomes
are explicit failures; an accepted token is never left running because a
worker disappeared. INT/TERM handlers terminate after bounded child
reconciliation and cannot resume normal work after cleanup.

Main + Nodes and Nodes Only use `execute_nodes.sh` Phase 4. A direct local
manager run performs the same request and waits through `post_apply_worker.sh
run-wait`. Combined runs pass `--no-collect` to the local manager so collection
is not duplicated.

### Disabled guest bands

A guest slot with a unique, explicit self-mapping and a literal
`bss_enabled=0` may stay absent or detached. Its configured VLAN still
requires exact MERV_QT coverage, and an attached interface must be exclusively
in that VLAN bridge. If every matching guest band is disabled, Heal allows
the SSID VLAN bridge to be absent unless Ethernet or trunk policy requires it.
Apply reuses its NVRAM inventory during the RC quiet wait and refreshes it
once after quiet, before re-arming quarantine, evicting, and binding again.

### LAN trunks and NODE uplinks

Sync and Apply project LAN trunk settings as disabled on NODEs. Manager and
Heal also ignore trunk values from older NODE settings. A direct MAIN trunk
connects to the NODE WAN port, where the normal uplink VLAN interfaces carry
tagged traffic. NODE LAN access assignments and WAN Native policy still apply.

### WAN Native transport

`functions/mervlan_wan.sh` is the sole runtime owner of the optional native
WAN/uplink transport. `mervlan_manager.sh` retains lifecycle ownership only:
it performs read-only preflight, preserves the actual live `br0` uplink VLAN
member during generic cleanup, invokes WAN convergence before ordinary VLAN
creation, reapplies it after ASUS rc/trunk work, and includes WAN verification
in the final fail-closed gate.

The persisted keys live under `VLAN.WAN_Native` as `WAN_NATIVE_MAIN`,
`MAIN_WAN_NATIVE_IP`, `MAIN_ASUS_IP`, and `WAN_NATIVE_NODE1..NODE10`.
The two MAIN endpoints are explicit IPv4-only expectations for the numeric and
ASUS/default DHCP domains respectively. Any MAIN domain transition requires
ASUS LAN DHCP and acquisition of the target-domain endpoint before commit.
`PERSISTENT_DEBUG_LOGGING` is an independent troubleshooting switch: it is
disabled by default and, when explicitly enabled, records only selected WAN
Native lifecycle boundaries in a bounded JFFS diagnostic stream. It never
enables boot/heal, resumes a transaction, or participates in recovery logic.
The node endpoint resolver does not consume either MAIN-only endpoint. The
current supported ASUS/default restoration boundary is `br0 -> WAN_IF` on the
positively detected physical uplink; unknown firmware-owned tagged-native
topology is rejected rather than inferred. A numeric value (2-4094) may replace an existing native `br0` uplink
path with `WAN_IF.VID`, but must fail closed if there is no existing native
path to replace. The selected VID is exclusive on that device and cannot also
be used by a managed SSID, access port, or trunk membership.

Transitions are convergent from live topology rather than a remembered prior
setting: create/validate the replacement upper first, perform a short
break-before-make bridge swap, preserve the `br0` MAC, verify exact membership,
and roll back to the captured prior path on failure. Returning to ASUS removes
only an active MerVLAN tagged-native upper; otherwise it is a no-op.

For either MAIN transport-domain transition, DHCP lifecycle is part of that same rollback
transaction. MerVLAN authenticates the existing ASUS `udhcpc` by PID, process
start identity, and allowlisted `br0` argv; sends `SIGUSR2` to release and
waits for the old address to disappear. A released client may either exit or
remain alive. A live client is authenticated again immediately before one
`SIGTERM`, and a replacement is started only after the old process is gone and
no `udhcpc` remains on `br0`. A proven-dead PID file may be removed only when
it still names that dead client. On any failure, `br0` is restored to its
original L2 member first; a released-but-live exact client is then renewed on
that original domain. There is no SIGKILL fallback and no concurrent DHCP
client launch. The helper `health` mode is read-only and provides strict L2
verification for fast/full heal checks; MAIN additionally verifies its explicit
expected DHCP address and default route when configured. Heal detects a mismatch
but hands any mutation back to the normal manager owner.

## Save Settings

`index.html` validates and prepares the settings payload, then submits it
through the parent/service action path. The UI waits for acknowledged backend
completion and, where applicable, verifies that persisted settings match the
requested managed values before releasing the action state.

For an ordinary Save that produces eligible node work, the dispatcher starts
settings-only reconciliation after settling the local Save and releasing its
ownership. The page observes the linked Sync token while it verifies and
reloads public settings. The backend decides eligibility from the saved
configuration and the durable obligation. The obligation survives browser
loss, bounded retry expiry and public-settings publication warnings.

Correlated Save receipts carry the backend's validated Save scope. Only a
matching backend-issued Sync token starts the bounded Save coordinator; an
APMO override receipt leaves that follow-up to APMO. The independent periodic
Heal cron can still service an eligible override obligation during the APMO
sequence, so strict exclusion across its probe and reload steps is not
guaranteed.

Settings-only Sync owns node preflight and transfer. SSH trust approval can
resume the stored Sync after revalidating its obligation. MAIN-only changes
create no new node work. Toggling `AUTO_SYNC_SETTINGS` can pause or re-enable
an existing obligation. APMO keeps its override and hardware-probe sequence.
Boot Enable retains its existing system-wide synchronization behavior.

## Sync Nodes

`sync_nodes.sh` validates the node list, stages a curated runtime subset,
verifies each staged installation, activates it atomically, and reports
per-node terminal results. The main router is validated first. Node-specific
settings and hardware identity are preserved.

The full runtime manifest includes `settings/lib_owner_lock.sh` with mode
0644, and staged validation checks it. Settings-only Sync remains a
`settings/settings.json`-only operation; developer documentation and evidence
are never copied to nodes.

## Refresh Clients

Manual and page-load refreshes request the observation coordinator. The worker
serializes snapshot and collection generations, and the WebUI waits for fresh
client data or a bounded, visible timeout. Health cron normally requests a
snapshot only; it does not turn into a recurring client collection job.
After Shield restoration and VLAN placement checks, Heal completes its exit
cleanup and releases its event lock before requesting the snapshot and pruning
orphaned inventory files. The snapshot uses bounded observation autostart, and
pruning uses its own process ownership checks.

MAIN and NODE keep the five-minute Heal cron trigger. The shared
`General.HEAL_CRON_MINUTES` setting offers 5, 10, 15, 30, 45, or 60 minutes
under Settings → Boot & Heal. Values above five minutes space out full
periodic health, Shield, DHCP Hold, deferred boot/node recovery, and client
snapshot work. An eligible settings-sync obligation can still wake every five
minutes, and router events trigger Heal on their usual schedule.

Each device tracks the start of its last completed periodic pass in
`/tmp/mervlan_tmp/locks/vlan_heal_cron.last`. Heal records it after successful
cleanup and release of its event lock. Unconfirmed Manager repair, failed
health work, and admission or cleanup failures leave the next scheduled tick
eligible to retry. The stamp is volatile and invalid time data allows a pass.
Log trimming has its own due stamp. A trimming failure is logged and a
healthy Heal pass still records its cadence stamp.

After wireless restart and again after RC quiet, Manager may retry a malformed
wireless record twice with fresh inventory and verified DHCP protection.
A healthy deferred or periodic check can request a normal Manager Apply when
a pending recovery and a retained mutating Manager failsafe agree. Pause,
cooldown and ownership checks still apply. Heal never clears the failsafe.

With Pause Event Reactions on, the periodic tick still reconciles DHCP Hold
ownership, restores the Shields, services pending settings and boot-hook
retries, and prunes stale inventory after releasing the event lock. VLAN
health validation, automatic rebuilds, and the cron snapshot resume on
scheduled ticks after clearing Pause. A queued router-event Heal keeps its
protection window and retires its unmutated lease on successful cleanup.

On a node, Apply requests a snapshot only. Boot Apply queues it for the boot
wrapper to run after Shield retirement. Normal Apply requests worker autostart.
After boot Apply exits and the watchdog publication lock is released, the
wrapper tries to register health cron. Existing hooks still run their delayed
registration attempt, including when Shield startup prevents Manager launch.
Both attempts check the current boot setting under Action and leave a matching
cron entry in place.

When a paused client refresh resumes after SSH trust enrollment, the resume
action remains the browser-visible progress owner. Its nested host-key recheck
uses an isolated child progress record, while the observation coordinator
relays queued, configuration-wait, snapshot, and collection phases back to the
resume action. This prevents a verified recheck from leaving a false running
progress record or making queued snapshot work look like a stalled resume.

For a normal progress-backed refresh, the browser owns the meaningful client
stages and ignores transient nested SSH-probe progress. A verified parent
preflight grants only the immediately spawned, unchanged node set a short-lived
reuse token, avoiding a second full host-key probe before collection. Each
node command still enforces its pinned host key independently.

## APMO, MAC Shield, and metadata

- APMO persists the requested hardware settings, waits for persistence, then
  requests a verified hardware probe with a correlated terminal acknowledgement.
- MAC Shield rebuild requests a coordinated snapshot and reports backend failure
  before dependent client freshness work is treated as successful.
- Metadata save preserves valid updates, reports partial/failure outcomes, and
  avoids placing full user-provided names in logs.

## Update, restore, keys, and service actions

The Update modal saves the submitted ref, Repair mode, log policy, start time
and token in browser session storage. Reopening or reloading the same tab
resumes observation without submitting again. After 15 minutes the modal
offers Resume monitoring and keeps Update and Restore guarded while the
result is unresolved. The dispatcher progress record supplies the canonical
terminal result. Current-run Repair progress and selected VLAN Manager
milestones supply stage details when the request and log boundary can be
established. After correlated success, current-run VLAN Manager records
confirm Undo Update availability and report completion warnings. A router
page that cannot submit a token-bound Update must be refreshed before
submitting from the modal.

Update/restore activation is staged and validated; Update records a
durable phase journal, performs a measured RAM/tmp-space check, enters an
explicit maintenance-quiesce state before extraction, and keeps the manager,
healer, boot wrapper, Save/APMO, Apply, and ordinary node-sync workers from
starting new mutations during that window. The normal addon backup/archive and
activation recovery paths remain the only router-side copies owned by the
addon; lifecycle journals and retry markers contain metadata only.

Restore, Undo Restore, and Undo Update acquire or authenticate Action before
acquiring Maintenance. Hook and public-tree children use the authenticated
Maintenance delegation. Sync also authenticates the exported Action tuple.
Resolved exits finalize Maintenance before releasing a self-owned Action lock.
The WebUI dispatcher retains responsibility for its own Action lock.
After verifying restored runtime, Restore and both Undo modes retire any
deferred fleet boot request under Action. The marker lives outside the
installation tree and can still match restored nodes. If retirement fails,
the transaction rolls back while the displaced installation is available.

Update child context is authenticated against the live maintenance owner;
`MERV_UPDATE_OWNER=1` by itself is only an untrusted hint. Boot recovery is a
separate journal-bound path, and a failed or interrupted cleanup preserves the
owner/quiesce state for reconciliation instead of reporting success.

Update retries transient node reachability failures within a bounded
pre-mutation window and reports trust, authentication, malformed configuration,
and remote-runtime failures separately. A boot-time node outage creates one
owned delayed reconciliation marker for the health cron. A newer fleet boot
request either replaces that record on deferral or retires it before applying
the new intent. Replay reads and consumes the marker under Action and validates
the configured-node digest before dispatching. SSH key generation and
service checks report explicit terminal success or failure. Restore, undo, and
other disruptive actions require the appropriate human-controlled gate.

## UI action matrix

| User action | Backend action(s) | Completion contract | Human gate |
|---|---|---|---|
| Save | `save_vlanmgr` | persist, verify managed settings, reload UI state | no, unless followed by Apply |
| Sync Nodes | `sync_vlanmgr` | staged copy, activation, per-node verification | no; avoid concurrent node work |
| Apply local | `apply_vlanmgr` | manager verification, then one client refresh | yes before live test |
| Apply nodes | `executenodesonly_vlanmgr` | node results, then one client refresh | yes before live test |
| Apply main + nodes | `executenodes_vlanmgr` | parent/node results, then one client refresh | yes before live test |
| All Settings | save plus selected follow-up | acknowledged save before follow-up | depends on follow-up |
| APMO | hardware probe/action path (`hwprobe_vlanmgr` where selected) | verified hardware result and UI state | only if hardware changes |
| Update/Restore | update/backup/recover actions | staged validation, activation, terminal result | restore/undo/update requires preparation |
| SSH key install | `genkey_vlanmgr` and publication path | key generated, published, connectivity verified | no, node connectivity required |
| Rebuild MAC Shield | `macrefresh_vlanmgr` | rebuild, atomic publish, one client refresh | stop on br0/security anomaly |
| Edit Metadata | `macclientmeta_vlanmgr` | persist, apply annotation, one client refresh | no |
| Refresh Clients | `collectclients_vlanmgr` | new client generation published | no |

The exact visible label may vary. The action identifier in
`service-event-handler.sh` and `www/settings/loading_actions.json` is the
contract to trace. All three Apply paths must end with the same observation
contract; node-only is not fire-and-forget.
