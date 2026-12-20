# MerVLAN agent entry point

This is the only portable entry point for an AI coding agent working with the
MerVLAN developer bundle.

## Required reading order

1. Read `agent-rules/00-project-safety.md`.
2. Read `agent-rules/05-developer-reference.md`.
3. For an unknown, cross-cutting, or unfamiliar task, read
   `agent-context.json` as the compact static source and task map.
4. Read only the additional rule files and developer notes routed by the task.
5. Use `docs/README.md` as the normal developer-document navigation map.

The rules define mandatory operating constraints. The developer notes explain
the addon, its ownership boundaries, runtime flows, limitations, tests, and
deployment procedures. Do not load every document by default; follow the
focused route and return for more context when a contract or safety boundary
is unclear.

`agent-context.json` is a deliberately small, manually maintained navigation
map for unknown or cross-cutting work. Use it to locate likely source files
and focused notes, not to infer behavior. It contains no credentials,
device-specific values, line counts, or test results. If it is stale or
conflicts with source, follow the current source/tests and update the map only
when a stable boundary or route moved.

In the map, each `task_routes` value is a layer ID. Resolve it through
`layers.<id>` and read that layer's `start`, then `next`, then `notes` as
needed. Treat `hard_constraints` as stop conditions and read the applicable
rule files for their full requirements. Use the exact source and test files to
confirm callers and behavior before editing.

## Environment guidance

### Host capability and permission handling

- Native Linux/Ubuntu is the default host for POSIX shell checks, local test
  harnesses, SSH, and evidence collection. From the repository root, verify
  the host with `uname -a; cat /etc/os-release` and probe required commands
  before using them. See `docs/platform-linux.md` for the package baseline.
- Probe capabilities, not only command names. For example, `unshare` may be
  installed while mount-namespace creation is denied by the kernel or runner;
  local tests must use their documented fallback or report the result as
  `INCONCLUSIVE`.
- Run `/bin/sh -n` and `busybox sh -n` for changed shell files and the
  relevant focused host tests. Use router-side `/bin/sh` and focused selftests
  for final ASUSWRT evidence, subject to device authorization.
- On Windows, use the conditional WSL2 workflow in
  `docs/platform-windows-wsl.md`. WSL2 is an optional Windows-host path, not a
  prerequisite for native Linux development.
- Never infer router capabilities from host utilities. Probe required tools
  and options on the target device before depending on them.
- Never run disruptive Apply, Restore, Update, or recovery actions without the
  required human preparation and approval.
- After each implementation round, run the relevant validations and review the
  changed code and callers for regressions before continuing.
- `dev-tools/` is for development/test branches. Before preparing a main or
  release branch, verify that developer-only files are excluded explicitly.

## Local test selection and collision metadata

- Select the smallest sufficient set of tests based on changed behavior,
  affected callers and shared dependencies.
- Run affected shell behavior tests under Dash and BusyBox ash where
  applicable. Retain valid evidence for unchanged behavior and avoid
  repeating successful tests without cause.
- Use direct focused tests or the maintained runner's `--group` filters.
  Multiple `--group` options select the union; each matching test runs once.
  Use a direct test when it gives clearer evidence for a narrow behavior.
- When broader group qualification would be expensive, explain why it is
  needed and provide the exact command for the user to run on native Linux.
- The complete maintained gate (`sh dev-tools/tests/local/run_all.sh`)
  remains required for final release qualification and whenever broader
  regression evidence is necessary. Never launch it automatically unless
  the user explicitly requests the full gate. Otherwise ask the user to
  execute it directly on the native Linux host.
- Report test scope, interpreter, outcome and remaining qualification.
  Focused or filtered results must not be reported as a complete gate pass.
- Preferably capture a new maintained local test's elapsed time and peak
  resource use during an already-required native Linux qualification run. Do
  not repeat the test solely to collect a profile. Use `/usr/bin/time -v` for
  that run when available; otherwise note that peak resource use was not measured.

### Parallel test checklist

Apply this checklist to new or changed maintained tests and to affected
callers when a shared fixture, helper, runtime default or cleanup path changes.

1. Choose [functional groups](#mandatory-test-classification) for every
   behavior covered. Keep one `GROUP` and one `COLLISION` in the first ten
   lines. Check that the intended filters still select the file.
2. Use [private job directories](#private-job-directories) where supported.
   Verify effective paths in child processes and failure cleanup. Preserve
   direct invocation and keep other jobs’ data and retained evidence intact.
3. Review [collision IDs](#mandatory-collision-classification) on both sides
   of each conflict. Consider process scans, signals and timing even with
   separate files. Never drop an ID, weaken assertions or extend timeouts
   merely to make a faster schedule pass.
4. Review [priority](#optional-parallel-priority) using clean parent timings.
   Leave unmeasured tests untagged. Use the existing scheduler. For a
   measured bottleneck, check [sharding](#optional-sharding-for-long-tests)
   before adding concurrency.
5. Run `sh dev-tools/tests/local/run_all.sh --check-metadata` and the
   relevant focused checks. Metadata validation cannot detect interference.
   When overlap changes, compare isolated results with a focused parallel
   run including affected peers. Verify actual overlap or required exclusion,
   case coverage, failure behavior and cleanup. Use a separate
   `MERVLAN_TEST_LOG` to preserve the baseline. Report the selection, worker
   count, timing and remaining risks. Full runs still need explicit permission.

### Mandatory test classification

Every maintained local `*_test.sh` or `*_test.mjs` file must declare one or
more functional groups in exactly one comment within its first ten lines.
Keep any shebang on the first line and list each approved group at most once.

Shell example:

```sh
# GROUP=UPDATE REPAIR
# COLLISION=5 8
```

JavaScript example:

```javascript
// GROUP=WEBUI UPDATE
// COLLISION=0
```

Approved group names and coverage:

| Group | Coverage |
| --- | --- |
| CORE | Ownership, locks, admission, process identity, lifecycle, shared utilities |
| SETTINGS | JSON, Save Settings, reconciliation, migration, settings publication |
| HARDWARE | Hardware probing, APMO, model profiles, NVRAM, interface detection |
| VLAN | Bridges, VLAN placement, Ethernet, DHCP Hold, quarantine, WAN Native |
| MAC_SHIELD | Enforcement, databases, snapshots, overrides, propagation |
| OBSERVATION | Client collection, FDB scanning, observation workers, MAC Refresh |
| BOOT | Boot manager, hooks, watchdog, startup, boot reconciliation |
| HEAL | Heal events, cron reconciliation, automatic correction, event handling |
| SSH | Authentication, trust, endpoints, transport, SSH workspaces |
| NODES | Sync Nodes, Parallel Apply, NODE projection, worker pools, orchestration |
| INSTALL | Installation, uninstallation, bootstrap, installer activation |
| UPDATE | Ordinary and integrated Update, activation, update lifecycle |
| REPAIR | Emergency Repair, standalone operation, staging, file replacement |
| RECOVERY | Backup, Restore, rollback, transaction recovery, persistent state |
| WEBUI | HTML, JavaScript, modals, progress, logging presentation, interaction |

Classify tests according to the behavior actually qualified, not by filename
or incidental helper usage. Assign additional groups when a test covers
multiple functional areas.

### Mandatory collision classification

Every maintained test must also have exactly one `COLLISION` comment within
its first ten lines, using the same comment style as `GROUP`. All declarations
are data. Never source or execute metadata.

- Read [the registry](tests/local/collisions.conf) and inspect direct and
  indirect effects, including wrappers, sourced defaults, cleanup globs,
  process scans, timing assertions, locks, ports and paths outside fixtures.
- Use `0` alone only after checking isolation. For conflicts list every
  applicable positive ID once, separated by spaces. Reuse IDs across
  functional groups. Add a registry row for a new conflict with a unique
  positive decimal ID, unique uppercase name and explanation. Keep existing
  IDs stable and classify every affected peer.
- Use `EXCLUSIVE` alone when whole-run isolation is needed or the scope is
  uncertain. Missing declarations never imply safety.
- Audit each ID independently. Retain ID 5 for real signal, process identity
  or owner handoff timing. A deterministic stub still needs a path audit.
  Before removing ID 8, check effective paths after every settings import,
  including child shells and failure cleanup. Keep known incompatible pairs
  on a common ID and exercise newly permitted overlaps under both shells.
- Recheck callers when changing fixtures or runtime dependencies. Run
  `sh dev-tools/tests/local/run_all.sh --check-metadata` after adding or
  reclassifying tests or editing the registry. This checks syntax and
  membership only. Verify isolation separately.
- Invalid metadata blocks filtered and parallel execution before any test.
  The unfiltered sequential fallback still discovers every maintained test.
  See [parallel workflows](docs/92-test-workflows.md#parallel-local-tests).


A test file remains one qualification result even when its independent cases
use multiple queue slots.

A test matching any requested group must run once, even if several groups
match. Unknown group arguments, duplicate group names, and missing or invalid
metadata in maintained tests must prevent filtered qualification. The
`--check-metadata` option validates the complete maintained inventory without
executing tests and rejects an empty inventory. Unfiltered execution must
retain complete maintained test discovery.

Update metadata when a test's behavioral scope changes.

New group names require maintainer approval. Apply this classification rule
to every maintained test, including existing files.

### Private job directories

The parallel queue supplies a fresh `MERVLAN_TEST_TMPDIR` for every job,
including each shard and each reuse of a worker slot. Prefer this directory
for disposable files. For direct and sequential execution keep an independent
unique fixture. Use [the fixture pattern](docs/92-test-workflows.md#private-job-directories).
Never assume a private mount, rely on a worker number for uniqueness, or
store failure evidence in the queue cleanup tree.

Before exporting TMPDIR in a fixture, check shell imports, Python tempfile,
absolute path validators and nested scripts. Preserve canonical selftest
paths where required. Verify real overlap and cleanup before changing a
collision ID. Recheck process scans, timing and signal ownership separately.

### Optional parallel priority

A maintained test may declare one `# PRIORITY=1`, `# PRIORITY=2` or
`# PRIORITY=3` in the first ten lines. Use `//` for JavaScript. Omit the
line for normal scheduling. Keep GROUP and COLLISION mandatory. Duplicate,
empty, malformed and out-of-range priorities fail metadata validation.

Use a representative clean run’s parent `DONE` elapsed time, excluding
`SHARD DONE` lines. Suggested tiers are 1 for over 120 seconds, 2 for
60 through 120 seconds and 3 for 30 to under 60 seconds. Leave shorter
tests untagged by default. A measured exception can start a long chain of
mutually blocked tests early. Document the replay and confirm the overlap
with a focused queue. Compare more than one worker count. Reassess after
substantial timing changes. Never change a collision assignment to obtain
earlier scheduling. Run
`sh dev-tools/tests/local/run_all.sh --check-metadata` after edits.
See [parallel scheduling](docs/92-test-workflows.md#parallel-local-tests).

### Optional sharding for long tests

Agents may shard a measured bottleneck when the cases are independent. Follow
the [local queue examples](docs/92-test-workflows.md#sharding-long-tests).
Keep ordinary tests on the single-job path. Before enabling a new split:

1. Record the baseline and inspect all subprocesses, fixture roots, locks,
   process probes, timing assumptions and cleanup. Keep dependent steps,
   fault injection and recovery in order within one isolated job.
2. Register the exact file and reviewed collision set in
   [run_queue.py](tests/local/run_queue.py). Use separate interpreter
   invocations or partition a validated case inventory. Require each case
   exactly once. Never infer case boundaries from progress output.
3. Use the existing coordinator and worker limit. Keep all parent collision
   IDs reserved against other files until every shard finishes. Never split
   an exclusive test or add a nested pool to borrow more slots.
4. Preserve direct and sequential execution, filters, shell checks and all
   required variants. Report one parent result, fail on missing, duplicate
   or failed work, and rerun the whole failed file.
5. Extend the synthetic runner contract for coverage, contention, failure
   and reruns. Check metadata, run the focused parallel selection, compare
   against sequential evidence and report actual timings. The complete
   gate still requires explicit authorization.

If an AI tool does not automatically discover this nested `RULES.md`, tell it
explicitly to read `dev-tools/RULES.md`. A tool-specific adapter may point to
this file, but `dev-tools/RULES.md` and `dev-tools/agent-rules/` remain the
source of truth.
