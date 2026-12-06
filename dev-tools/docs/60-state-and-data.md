# State and data files

## Persistent addon state

The addon normally lives below `/jffs/addons/mervlan/` on a device.

- `settings/settings.json`: user configuration; preserve during deployment.
  `General.NODE_PARALLELISM` is a MAIN-local node-operation scheduler control:
  it accepts integer values 1–5 and defaults to 2 when absent. It is not part
  of node-sync change detection; malformed runtime or persisted input is
  resolved fail-closed to one worker. The node-operation policy is consumed by
  MAIN; normal staged settings payloads remain governed by the Sync workflow.
  `VLAN.WAN_Native` stores the per-device native uplink request as
  `WAN_NATIVE_MAIN`, `MAIN_WAN_NATIVE_IP`, `MAIN_ASUS_IP`, `PERSISTENT_DEBUG_LOGGING`, and
  `WAN_NATIVE_NODE1..NODE10`;
  the MAIN endpoints are the exact DHCP IPv4s required after numeric and
  ASUS/default MAIN handoffs. ASUS/default is supported only when `br0` uses
  the positively identified physical WAN uplink; unknown tagged-native topology
  is not inferred. `Nodes.NODE<n>_ROLE` is `aimesh` or `standalone`; AiMesh
  derives effective WAN Native from MAIN while Standalone uses its own value.
  Legacy role-less nodes read as Standalone for compatibility.
- `settings/`: shared libraries and runtime defaults.
- `logs/debug/`: bounded persistent WAN Native diagnostic records, created only
  when the explicitly opt-in setting is enabled.
- `tmp/`: persistent databases and generated addon data where configured,
  including MAC Shield and metadata stores.
- `www/`: main-router WebUI and static assets.

## Volatile runtime state

Runtime state is normally below `/tmp/mervlan_tmp/`:

| Area | Purpose |
|---|---|
| `logs/` | CLI, VLAN, general, and isolated worker log channels. |
| `locks/` | Manager, node, observation, DHCP Hold, and recovery ownership. |
| `progress/` | Atomic WebUI action progress records. |
| `results/` | Public merged client JSON and action status results. |
| `client_collection/` | Local/node observation artifacts and temporary files. |
| `node_jobs/` | Isolated per-run node worker directories and terminal results for the shared 1–5-worker node-operation pool. |
| `selftest.<run-id>/` | Fake backend and state for deterministic tests. |

`locks/dhcp_hold/` is a fail-closed protocol state, not disposable temporary
data. A retained recovery marker and DHCP hold may be cleared only by the
token-owned MerVLAN recovery API after its final topology verification; direct
file or ebtables deletion is not a supported recovery action.

## Ownership and publication

- Lock directories are owned and released by the process that acquired them.
- Generic locks publish one authoritative v2 `owner` record with exactly five
  fields: `pid`, `proc_start_time`, `owner_nonce`, `created`, and `heartbeat`.
  Fields are validated as untrusted text, published atomically, and mode 0600.
  Compatibility sidecars may remain for named readers but never establish
  liveness or reclaimability.
- A complete owner is reclaimed only after exact PID/start identity proves it
  dead or PID-reused. Incomplete claims use bounded publication grace and
  fail closed when age is unavailable. Failed release restores the complete
  owner record before returning failure.
- Worker completion is an explicit validated terminal result, not merely a
  missing PID or lock.
- Complete-node SSH trust preflight is a serial gate before node workers run.
  Workers write private artifacts/results; the MAIN parent validates and
  aggregates them serially. MAIN-local work does not consume a remote pool
  slot.
- For MAC Shield synchronization, MAIN applies the authoritative database
  locally before the bounded node push; a failed MAIN enforcement suppresses
  node propagation.
- Shared files are written to a same-directory temporary file and published by
  atomic rename.
- Client JSON must remain readable if a new generation fails; a required
  collector failure must not publish a partial replacement generation.
- The process-scoped bounded NVRAM inventory (`nvram_inventory.<scope>.<pid>.<start>.data`)
  selects `wlX_ssid`, `wlX_ifname`, `wlX.Y_ssid`, `wlX.Y_ifname`, and VAP-only
  `wlX.Y_bss_enabled` records (canonicalized to `0`, `1`, or empty at ingestion),
  capped at 384 selected records and 32768 selected bytes. Expected VAP resolution
  publishes a strict three-view contract:
  - **Protected (`merv_iface_vid_list`):** conservative historical coverage plus
    all legitimately active managed VAPs; authoritative for `MERV_QT` quarantine
    and `br0` eviction.
  - **Active (`merv_iface_vid_active_list`):** operationally eligible managed VAPs
    subject to bridge binding, AP isolation, and watchdog correction.
  - **Classified (`merv_iface_vid_classified_list`):** explicit `strict` or
    `dormant` placement requirements; only positively identified, unambiguous
    `wlX.Y_bss_enabled=0` state permits `dormant` verification (detached or
    exclusively on `br<vid>`, never `br0`/wrong/unknown bridge), while enabled and
    legacy missing/empty BSS values retain `strict` placement and unresolved or
    conflicting states fail closed without dormant exemptions.
- Manager post-restart orchestration invalidates the derived cache and NVRAM
  inventory at two bounded phase boundaries — immediately after
  `restart_services()` (generation 1) and immediately after `wait_for_rc_quiet()`
  succeeds (generation 2, with zero per-tick refreshes inside the quiet loop). At
  both `post-restart` and `post-quiet` stages, it establishes coherent NVRAM
  inventory, verifies active/protected same-VID coverage, restores DHCP Hold,
  `MERV_QT`, and `MERV_MAC`, and explicitly verifies effective L2 protection
  (`merv_l2_guard_verify_exact` and `merv_dhcp_hold_rules_present`) before
  authorizing `br0` soft eviction (`manager-post-restart` and `manager-post-quiet`);
  the post-quiet generation is then reused across `merv_guarded_sleep 2` and the
  second `bind_configured_ssids` pass before disabling the cache ahead of final
  verification. Confirmed guard, invalidation, or inventory failures across
  `restart_services()`, post-restart/post-quiet gates, and `merv_guarded_sleep 2`
  abort before bridge mutation, second binding, or verified DHCP Hold release
  while preserving tolerated service-timeout (`124`) and busy-skip (`0`) outcomes.
- Progress and result files are parsed as data, never executed as shell.
- Update maintenance has a journal-bound owner/quiesce marker under the
  maintenance state root; ordinary mutation and observation requests remain
  blocked until terminal cleanup. Observation ownership uses the generic
  identity/owner primitives but keeps generation and coalescing state local to
  the observation worker.
- Restore and standalone Recovery publish a strict `.mervlan.recovery` marker
  beside persistent backups. A successor Update preserves any unresolved or
  malformed marker; only the known pre-activation `prepared` marker with no
  displaced old tree may be retired as abandoned staging.

## Useful diagnostics

```sh
sh /jffs/addons/mervlan/functions/post_apply_worker.sh status
cat /tmp/mervlan_tmp/progress/<token>.json
tail -n 100 /tmp/mervlan_tmp/logs/cli_output.log
tail -n 100 /tmp/mervlan_tmp/logs/vlan_manager.log
```

Use exact known paths and bounded reads. Do not dump whole worker directories
or publish raw worker metadata to the WebUI.

## Canonical paths and important variables

`settings/var_settings.sh` defines the runtime contract. The important roots
are:

- persistent addon: `/jffs/addons/mervlan`;
- volatile runtime: `/tmp/mervlan_tmp`;
- logs: `/tmp/mervlan_tmp/logs` (`cli_output.log`, `vlan_manager.log`);
- locks: `/tmp/mervlan_tmp/locks`;
- progress: `/tmp/mervlan_tmp/progress`;
- results: `/tmp/mervlan_tmp/results` and `results/node_runs`;
- client generations: `/tmp/mervlan_tmp/client_collection`;
- selftest state: `/tmp/mervlan_tmp/selftest.<run-id>`;
- evidence: `/tmp/mervlan_tmp/evidence/<run-id>/...`.

The effective node-operation width is read from `General.NODE_PARALLELISM`
(1–5, default 2) by `lib_node_jobs.sh`; `MERV_NODE_PARALLELISM` is an
optional runtime override. The setting is MAIN-local and excluded from
node-sync change detection.

The full Sync Nodes runtime manifest stages `settings/lib_owner_lock.sh` as a
0644 library and verifies it on the node. Settings-only Sync intentionally
stages only `settings/settings.json`; developer documentation, plans, and raw
evidence are not runtime payload.

Use variables such as `TMPDIR`, `LOGDIR`, `LOCKDIR`, `RESULTDIR`, `COLLECTDIR`,
and `MERV_PROGRESS_ROOT` after loading `var_settings.sh`; this keeps tests
redirectable and avoids path drift. Maintenance has additional persistent
backup/restore markers. Inspect the action token and result marker before
assuming a backup or restore completed. Never delete a lock or recovery marker
merely to make the UI green.

## Full Uninstall residual boundary

Full Uninstall removes active MerVLAN-owned control-plane state: the addon
tree, durable state root, selected backup root, public projections, hooks,
cron entries, guard chains, active locks, and the owned runtime root. It also
removes the exact legacy `/jffs/addons/mervlan.asp` regular file observed on
legacy installations. The current ASP remains inside the addon tree; the
legacy path is not a supported input to Install, Update, Repair, Restore, or
Recovery.

The production Recovery scratch parent `/tmp/mervlan_recovery` is removed only
when it is an empty directory. A non-empty or obstructed parent is retained
for inspection because it may contain a `restore.*` workspace needed for
rollback or forensic recovery. Valid `/tmp/mervlan_repair.*` workspaces with
their ownership/handoff markers, protected snapshot, or retained failure
evidence are likewise outside Full Uninstall's deletion authority.

This boundary is ownership-specific, not a search for every pathname
containing `mervlan`: external ASUS SSH authorization, unrelated administrator
state, retained recovery/repair evidence, and test/diagnostic files are not
MerVLAN production cleanup targets.
