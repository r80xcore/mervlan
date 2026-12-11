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

## Local test selection and group metadata

- Select the smallest sufficient set of tests based on changed behavior,
  affected callers and shared dependencies.
- Run affected shell behavior tests under Dash and BusyBox ash where
  applicable. Retain valid evidence for unchanged behavior and avoid
  repeating successful tests without cause.
- Use direct focused tests or the maintained runner's `--group` filters.
  Multiple `--group` options select the union; each matching test runs once.
  Use a direct test when it gives clearer evidence for a narrow behavior.
- Run `sh dev-tools/tests/local/run_all.sh --check-metadata` when adding or
  reclassifying tests and before claiming the maintained inventory is classified.
  This checks metadata only and does not execute tests.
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

### Mandatory test classification

Every maintained local `*_test.sh` or `*_test.mjs` file must declare one or
more functional groups in exactly one comment within its first ten lines.
Keep any shebang on the first line and list each approved group at most once.

Shell example:

```sh
# GROUP=UPDATE REPAIR
```

JavaScript example:

```javascript
// GROUP=WEBUI UPDATE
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

Group metadata is plain text and must never be sourced or executed.

A test matching any requested group must run once, even if several groups
match. Unknown group arguments, duplicate group names, and missing or invalid
metadata in maintained tests must prevent filtered qualification. The
`--check-metadata` option validates the complete maintained inventory without
executing tests and rejects an empty inventory. Unfiltered execution must
retain complete maintained test discovery.

Update metadata when a test's behavioral scope changes.

New group names require maintainer approval. Apply this classification rule
to every maintained test, including existing files.

If an AI tool does not automatically discover this nested `RULES.md`, tell it
explicitly to read `dev-tools/RULES.md`. A tool-specific adapter may point to
this file, but `dev-tools/RULES.md` and `dev-tools/agent-rules/` remain the
source of truth.
