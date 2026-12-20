# Test workflows

This is the practical guide for choosing and running developer tests. Read
`90-testing-and-evidence.md` first for safety and evidence policy.

## 1. Local checkout tests

Use these for progress/loading lifecycle changes and deterministic logic that
does not require router state. They use temporary state and must not contact
hardware:

```sh
sh dev-tools/tests/local/action_progress_test.sh
sh dev-tools/tests/local/loading_progress_test.sh
```

For the complete local gate, run the host-neutral runner from the repository
root:

```sh
sh dev-tools/tests/local/run_all.sh
```

The maintained runner discovers `*_test.sh` files and runs their registered
shell cases, then invokes `*_test.mjs` with `node`. Nonzero test exits and
missing Node.js count as failures. The runner reports shell, Node, failure,
and skip counts. Multiple `--group` options select the union of groups, and a
test matching more than one selected group still runs once:

```sh
sh dev-tools/tests/local/run_all.sh --group SETTINGS --group NODES
```

Use `sh dev-tools/tests/local/run_all.sh --check-metadata` to validate all
maintained GROUP, COLLISION and optional PRIORITY comments and the collision registry without executing tests. This is useful before a
filtered qualification; the unfiltered gate remains the broader behavioral run.
When a new local test is included in an already-required native Linux
qualification, preferably capture elapsed time and peak resource use then. Do
not execute the test again solely for profiling; use `/usr/bin/time -v` for
that qualification run when available.

### Parallel local tests

Plain `sh dev-tools/tests/local/run_all.sh` and `--q=1` run sequentially.
Use a single `--q=N` with a decimal worker limit from 1 to 20. Start with
four workers on Linux. For example, from the repository root run

```sh
sh dev-tools/tests/local/run_all.sh --check-metadata
sh dev-tools/tests/local/run_all.sh --group WEBUI --q=4
sh dev-tools/tests/local/run_all.sh --rerun --q=2 --nolog
```

For a user-authorized full parallel gate use
`sh dev-tools/tests/local/run_all.sh --q=4`. Record the worker count and
selection with the results. A filtered run only qualifies the selected tests.

The Python 3 coordinator reads the validated assignment for each test.
Parallel full, filtered and rerun queues prefer eligible tests in order
1, 2, 3, then untagged. For example, a long shell test can declare

```sh
# GROUP=UPDATE REPAIR RECOVERY
# COLLISION=7
# PRIORITY=1
```

For changes follow the [parallel test checklist](../RULES.md#parallel-test-checklist).
See the [priority guidelines](../RULES.md#optional-parallel-priority).
The runner never reads timings to assign priority. Within a tier, the
existing shard launch order comes first. Ordinary files with more conflicting
peers then start earlier. The queue counts each other selected file sharing
any positive ID once, even for multiple shared IDs or shards. Equal counts
retain input order. Counts are fixed at queue creation and reflect filters
and reruns. For example, two files sharing ID 5 precede an isolated file
in the same tier, and the isolated file can start while one of them waits.
Each shard inherits its parent’s priority. A blocked job keeps its place
while compatible lower tiers can fill free slots. The parent holds every
ID until its last variant finishes. A `0` job needs no IDs. `EXCLUSIVE`
jobs run alone after all ordinary jobs, ordered by priority within that
final phase. Sequential runs ignore priority when ordering tests.
See the [registry](../tests/local/collisions.conf) and
[classification rules](../RULES.md#mandatory-collision-classification).
The limit counts running jobs, including shards. Some files start their own pools or have strict
timeouts. Reproduce unexpected failures sequentially with `--rerun --nolog`
and investigate any discrepancy before accepting the parallel result.

Parallel terminal runs show a stable slot for each worker, its launch number,
test name and latest output. Idle slots show the pending count, blocking IDs
and exclusive backlog, or indicate that the queue is empty. The log records
changes to these wait reasons. The coordinator rechecks pending tests every
poll and can reuse any free slot. Progress counts completed tests. Short terminals
cycle through pages of workers every four seconds. Use `--plain` or redirect
stdout for start notices and buffered output at completion. The log retains
full output and timings in either mode. Allow temporary disk space for active logs.
The standard summary and failed-test list support `--rerun`. An interrupted run
has no completed summary. Coordination covers one invocation only. Avoid
overlapping suites, even with separate `MERVLAN_TEST_LOG` paths.

For host process checks, verify the fixture command actually runs in both
shells. BusyBox ash can dispatch applets ahead of `PATH`. The Repair bootstrap
test scopes `ps` to its simulated router and checks that a local Manager still
blocks handoff retirement. Its ash case redirects only the process probe in
a private wrapper copy. The node runner cancellation contract runs exclusively
pending diagnosis of an intermittent manager-first cancellation failure.
Deferred Heal and MAIN admission share ID 4 after a failed overlap.
The boot watchdog orphan and SSH host-key probe use priority 1 to start
work on IDs 5 and 8 early. Deferred Heal and settings convergence use
priority 2 to keep ID 5 busy when the watchdog finishes. See the
[scheduling audit](../to-do/collision-8-runtime-defaults.md#follow-up-on-the-6m-39s-run).
When comparing runs, time the interval from the first exclusive START to
the last DONE separately. Do not add concurrent parent and shard times.

### Private job directories

Each parallel shell, Node or shard launch receives an absolute
`MERVLAN_TEST_TMPDIR` inside the runner’s unique queue directory. Under
normal Linux permissions it is mode 0700. Slots can be reused without
reusing a previous job’s files. Normal exit, failure and handled cancellation
remove the queue tree after workers stop. Keep retained evidence elsewhere.
For a portable host fixture, use a unique child and clean up only that child.

```sh
parent=${MERVLAN_TEST_TMPDIR:-${TMPDIR:-/tmp}}
work=$(mktemp -d "$parent/example.XXXXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT
```

This separates cooperating tests. Absolute paths, process tables and
timing are still shared. Sequential Update, Repair bootstrap and RC3
candidate tests export the job directory as TMPDIR for compatible tools.
Other fixtures retain their normal TMPDIR unless they opt in. In particular,
Python’s standalone Repair fixture must start under
`/tmp/mervlan_standalone_fixture.*`. Production settings can replace TMPDIR
with readonly `/tmp/mervlan_tmp`. Inspect the actual child paths.

#### Collision 7 review

- Standalone persistent Repair keeps ID 7. The Python harness creates a
  separate standalone root per case, including locks, fake proc, backups
  and a temporary workspace. Real proc checks identify owned processes.
- Bootstrap uses its own uniquely claimed m2 root, case-specific locks,
  fake scanner and backup trees. Its BusyBox process snapshot is filtered
  to that case, including the injected Manager witness. Reassess ID 0 if
  the scoped retirement probe or fixture relocation changes.
- RC3 runs only the candidate with private lean and trial trees, fake proc,
  Update owner and result file. The optional historical Update parent is
  outside this selection. Reassess ID 0 before enabling it.

### Sharding long tests

With `--q=2` or higher, three files can use several available slots without
changing the command line. Each worker displays the parent launch number and
a shard label. For example, `[Dash ordinary]` and `[BusyBox]` can have the same number.
The progress bar advances once per completed file. The log shows each
`SHARD START` and `SHARD DONE`, then one `DONE` with total wall time per file.

- **Watchdog retirement.** With IDs 4 and 5, one worker runs the helper
  under Dash and another under BusyBox ash. Both use separate canonical
  selftest roots and simulated process tables. Snapshot checks batch
  file hashes with `find -exec ... {} +` and stop on hash failure.
  The queue checks the ordered `--list-cases` inventory against each worker’s completion records
  and holds both IDs until both finish. When adding cases, update the
  reviewed count in `run_queue.py` and the synthetic runner contract.
  Direct invocation runs both engines in sequence.
- **Sequential Update.** With collision 0, BusyBox runs the full sequence
  once. Four independent Dash processes each create their own archive
  and fixture. `ordinary` keeps the automatic backup and its Recovery
  together, then exercises overlay faults and OFF selectors. `adaptive`
  covers Adaptive selectors. `admission` checks pinned and Full Update,
  Manager contention and standalone ownership. `recovery` keeps publication
  failure, retention, handoff refusal and rollback together. The coordinator
  checks the exact completion record for each group. Direct and sequential
  runs still execute the entire sequence under both interpreters.
- **Independent named cases.** `update_repair_contract_test.sh --list-cases`
  lists the Python harness inventory without running cases. The queue deals
  the list round-robin into four batches. Each runs the shell checks and sets
  `MERVLAN_TEST_NAMES` for its own Python process. The queue checks the
  reported passing names against the assigned list. ID 7 stays reserved
  against other files until the last batch finishes.

All shards count toward the same worker limit.
A failed shard puts the whole file in the failed-test list. A parallel
`--rerun` schedules all its shards again. Omit `--q` for the original
sequential behavior. M3 and all other tests keep their existing execution
paths. Follow the [sharding rules](../RULES.md#optional-sharding-for-long-tests)
before extending the queue.

On Ubuntu 26.04.1 on 2026-12-19, a focused 11-slot run of Update,
Repair, bootstrap and RC3 finished in 332.4 seconds with four passes.
Dash ordinary, adaptive, admission and recovery took 213.0, 188.2, 138.6
and 215.7 seconds respectively. The previous unsplit Dash run took 562.3
seconds. BusyBox took 301.4 seconds in the focused run. Each interpreter
matched all 38 previous checks exactly once. These timings cover different
queue loads. Use a full run to measure end-to-end performance.

### Focused local checks

Run both after changing action tokens, polling, terminal state, button locks,
or loading text. If a harness needs production paths, set an explicit
`MERV_BASE`; do not rely on the current directory.

For boot and installer settings publication, run
`dash dev-tools/tests/local/boot_installer_settings_test.sh` and
`busybox ash dev-tools/tests/local/boot_installer_settings_test.sh`.
Pass a local MAIN `settings/settings.json` path to either test invocation to
exercise migration from MAIN to the checkout package defaults. A preserve
install uses the shared scalar merge in the private package stage, retains
the saved file's ownership and mode, and applies the selected SSH values.
Hardware detection runs after activation. Tarball mode selects preservation
when an existing installation is detected. Activation copies the completed
candidate under a temporary name and publishes it through the existing
installer lifecycle.

For owner mutation changes, run
`sh dev-tools/tests/local/owner_mutation_concurrency_test.sh`.
It starts concurrent ordinary, cached Recovery, and standalone Repair workers
under Dash and BusyBox ash. All ownership paths are disposable fixture paths.

For sequential Update, run `dash dev-tools/tests/local/update_sequential_contract_test.sh dash`
and `busybox ash dev-tools/tests/local/update_sequential_contract_test.sh busybox`.
The fixture runs the real updater and Repair on disposable roots and models
the device-facing MAIN and NODE commands. Run
`sh dev-tools/tests/local/repair_update_modal_contract_test.sh` for the
single-request UI transport. The maintained gate keeps the independent
format-2 Recovery checks in `update_m3_terminal_reconciliation_test.sh`.
The maintained coordinated Repair fixture runs its synthetic candidate
success and rollback cases.

For standalone Repair scanner changes, run
`sh dev-tools/tests/local/repair_sequential_scan_contract_test.sh [engine-path]`.
The fixture runs under Dash and BusyBox ash. It starts a later synthetic
mutator while an earlier PID is being read and checks exclusion during
initial admission, post-acquisition admission, and publication. It also
covers process exit, PID reuse, the admission budget, runtime lock drain,
and delegated action ownership. Keep the per-PID inspection in order so
the scanner sees a writer that starts before its PID is inspected.
Run `sh dev-tools/tests/local/repair_maintenance_admission_race_test.sh`
for Heal's deferral and lock cleanup when maintenance wins the race.

## 2. Static shell checks

For every changed shell file, run both `sh -n functions/changed_file.sh` and
`busybox sh -n functions/changed_file.sh` when the host provides BusyBox. On a
device, use the installed path and the device's `/bin/sh`. Passing on a host
shell does not prove ASUSWRT BusyBox compatibility. Check command availability
before adding a dependency.

For an ownership/lifecycle round, also sweep for duplicate identity/nonce,
v2 owner, unsafe trap, unsupported `stat`, and unvalidated lock-cleanup
mechanics. Remaining matches must be named compatibility or specialized DHCP,
node-job, Recovery, or observation policy rather than ignored.

For the development-only Developer Tools modal, also run:

```sh
sh dev-tools/tests/local/developer_tools_contract_test.sh
```

This confirms dev-only gating, the isolated handler boundary, the closed
selftest transport, and that frontend options still match the router dispatcher.

## 3. Router selftest

The maintained suite is:

```sh
sh /jffs/addons/mervlan/dev-tools/tests/router/mervlan_selftest.sh shell-syntax
sh /jffs/addons/mervlan/dev-tools/tests/router/mervlan_selftest.sh action-lifecycle
sh /jffs/addons/mervlan/dev-tools/tests/router/mervlan_selftest.sh client-refresh-contract
sh /jffs/addons/mervlan/dev-tools/tests/router/mervlan_selftest.sh signal-termination
sh /jffs/addons/mervlan/dev-tools/tests/router/mervlan_selftest.sh nonce-uniqueness
sh /jffs/addons/mervlan/dev-tools/tests/router/mervlan_selftest.sh owner-lock-contract
sh /jffs/addons/mervlan/dev-tools/tests/router/mervlan_selftest.sh lock-publication
sh /jffs/addons/mervlan/dev-tools/tests/router/mervlan_selftest.sh action-parent-ownership
sh /jffs/addons/mervlan/dev-tools/tests/router/mervlan_selftest.sh direct-manager-save-overlap
sh /jffs/addons/mervlan/dev-tools/tests/router/mervlan_selftest.sh update-exclusivity
sh /jffs/addons/mervlan/dev-tools/tests/router/mervlan_selftest.sh action-lock-failure
sh /jffs/addons/mervlan/dev-tools/tests/router/mervlan_selftest.sh dhcp-incomplete-lock
sh /jffs/addons/mervlan/dev-tools/tests/router/mervlan_selftest.sh router-portability
sh /jffs/addons/mervlan/dev-tools/tests/router/mervlan_selftest.sh maintenance-lock-interop
sh /jffs/addons/mervlan/dev-tools/tests/router/mervlan_selftest.sh observation-lock
```

Use the narrowest case first. The suite uses fake ebtables and a state root
under `/tmp/mervlan_tmp/selftest.<run-id>`; it is not an Apply simulation and
does not mutate VLANs. Confirm exact case names in the script before invoking
a newly added case.

If `all` exceeds the host command limit, retain its output, check for children,
locks, recovery state, and leaked selftest directories, then run affected
focused cases. Report `INCONCLUSIVE`, not PASS.

The explicit `all` selector is a final broad gate, not a substitute for the
focused contract checks above. Do not run `all`, `live-audit`, Apply, Update,
or other disruptive paths as part of a non-disruptive documentation or static
round; retain the reason and focused evidence instead.

Useful focused router selftest selectors are DHCP Hold/ownership
(`dhcp-api`, `dhcp-owners`,
`dhcp-phases`), recovery/healing (`heal-handoff`, `boot-handoff`, `recovery`),
observation (`post-apply`, `observation-concurrency`,
`observation-generations`, `client-refresh-contract`), node operations
(`node-worker-pool`, `execute-node-runner`, `sync-node-pool`), UI action
contracts (`action-lifecycle`, `failure-propagation`, `logging-polling`), and
syntax/read-only audit (`shell-syntax`, `live-audit`). Choose the selector that
matches the changed contract; do not run disruptive Apply merely because a
selftest case has the word “apply” in its name.

## 4. Node validation after Sync Nodes

Verify on the node. ASUSWRT builds may not include `sha256sum`, so use the
first available hash implementation and treat the final branch as unavailable
rather than as a successful verification:

```sh
for file in \
    /jffs/addons/mervlan/dev-tools/tests/router/mervlan_selftest.sh \
    /jffs/addons/mervlan/dev-tools/safety/mervlan_live_test_guard.sh; do
    if type sha256sum >/dev/null 2>&1; then
        sha256sum "$file"
    elif type openssl >/dev/null 2>&1; then
        openssl dgst -sha256 "$file" | awk '{print $NF}'
    else
        printf 'HASH_UNAVAILABLE %s\n' "$file" >&2
        exit 1
    fi
done
sh -n /jffs/addons/mervlan/dev-tools/tests/router/mervlan_selftest.sh
sh /jffs/addons/mervlan/dev-tools/tests/router/mervlan_selftest.sh shell-syntax
```

Compare hashes with the source/router and confirm Markdown, evidence, specs,
and agent files were not copied. A node-only check must not require the main
router's `execute_nodes.sh` orchestration script.

## 5. UI/API validation

For Save, Sync Nodes, Refresh Clients, Metadata, MAC Shield, key generation,
and hardware probe, first use a non-disruptive test. Record the action token,
initial/terminal progress JSON, relevant logs, and final UI state. Exercise
rejected input, empty/optional input, malformed or late status, and timeout/
release paths where the change affects them.

For Apply, run local, node-only, and main+nodes separately. Confirm all three
complete their final client refresh and the loading panel stays open until that
refresh completes. Use the phase label “Refreshing client inventory...”.

## 6. Human-controlled tests

Only after safe layers pass, ask the human to prepare and run one disruptive
action. Record mode, start/end time, affected node, connectivity, UI result,
and logs. Verify token/result, node markers, client generation, locks, DHCP
Hold/MAC Shield, and recovery state before the next test.

Stop for management loss, unexpected br0 exposure, persistent outage, stale
protection state, missing terminal result, or failed recovery.

For a prepared disruptive test, the guard interface is:

```sh
sh /jffs/addons/mervlan/dev-tools/safety/mervlan_live_test_guard.sh status
sh /jffs/addons/mervlan/dev-tools/safety/mervlan_live_test_guard.sh arm 300
# run exactly one prepared action
sh /jffs/addons/mervlan/dev-tools/safety/mervlan_live_test_guard.sh status
sh /jffs/addons/mervlan/dev-tools/safety/mervlan_live_test_guard.sh disarm
```

Arm only after the human preparation gate and disarm only after logs, safety
state, connectivity, and terminal results are verified. If the deadline fires,
stop normal testing and follow recovery; do not simply re-arm it.

## 7. Evidence lifecycle

Keep read-only inventories distinct from behavioral tests. An inventory
records observed state without invoking the behavior under investigation;
behavioral tests execute a scoped operation and need their own private scratch
scope, authorization, and cleanup decision. Do not describe an inventory as a
behavioral qualification or promote a historical device result to a current
build requirement.

On each device use a unique run ID and collect to:

```text
/tmp/mervlan_tmp/evidence/<run-id>/<device>/<stage>/
```

Download to `dev-tools/evidence/<run-id>/` when collection is authorized,
verify transfer and hashes, and write a sanitized summary. Retain evidence
needed for an investigation; do not automatically delete retained evidence.
Remove an exact remote run directory only when cleanup is authorized and the
verified local copy is sufficient. Do not leave temporary behavioral-test
state indefinitely when the approved test plan requires cleanup.
