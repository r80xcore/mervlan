# Testing and evidence

Apply the [parallel test checklist](../RULES.md#parallel-test-checklist)
to maintained local tests and affected callers of shared code. Recheck
`GROUP`, `COLLISION` and optional `PRIORITY` against the
[registry](../tests/local/collisions.conf) and
[queue behavior](../docs/92-test-workflows.md#parallel-local-tests).
Run `sh dev-tools/tests/local/run_all.sh --check-metadata` and verify
changed overlap with affected peers. Full runs need explicit permission.

Use for tests, debugging, guarded recovery, or live validation.

- Maintained deterministic tests: `dev-tools/tests/router/mervlan_selftest.sh`.
- Live disruption safety guard: `dev-tools/safety/mervlan_live_test_guard.sh`.
- Add permanent router regression cases to
  `dev-tools/tests/router/mervlan_selftest.sh` and maintained deterministic
  host-only regression tests to `dev-tools/tests/local/`. Preferably capture
  each new local test's timing and peak resource use during an already-required
  native Linux qualification run; do not repeat it solely for profiling.
- Use `dev-tools/docs/92-test-workflows.md` for exact commands and selection.
  Run static/local checks before router checks, and router/node checks before
  asking for a human disruptive test.
- Run the narrow affected self-test first. Run broad tests only when the change justifies them; do not repeat successful soak tests without a relevant new symptom.
- Lab observation (2026-07-27): the full `mervlan_selftest.sh all` run exceeded
  a 180-second host command limit while older DHCP/heal cases were still
  running. Treat that result as inconclusive, retain its output, verify that
  child processes and test state are clean, and use focused affected cases for
  a reliable pass/fail result.
- Runtime state: `/tmp/mervlan_tmp/{logs,locks,results,client_collection}`. Self-test state: `/tmp/mervlan_tmp/selftest.<run-id>`.
- Put router/AP evidence under
  `/tmp/mervlan_tmp/evidence/<run-id>/<device>/<stage>/`, download it to
  `dev-tools/evidence/<run-id>/` when collection is authorized, and verify it.
  Retain evidence needed for an investigation; do not automatically delete it.
  Remove an exact remote directory only when cleanup is authorized and the
  verified local copy is sufficient.
- Raw PC evidence under `dev-tools/evidence/` is ignored; never stage or deploy
  it. Keep only the workflow README in that directory. If a sanitized summary
  is intentionally retained, place it in an appropriate non-evidence document
  rather than weakening the raw-evidence ignore rule.
- Record target, command/action, expected result, actual result, duration, PASS/FAIL/PARTIAL, before/during/after state, and fixes/retests.
- Prefer disruptive tests on a configured non-primary node when one is
  available; main-router disruption requires explicit approval. On each
  installation, identify and document the equivalent test target before using
  this recommendation.
- Before guarded kill/stale-lock work, verify exact PID plus process start identity and arm the live-test guard.
- Stop and preserve evidence on unexpected `br0` leak, persistent outage, stale Hold/lock, inconsistent state, failed recovery, or loss of management access.
- Cold boots require the user. If the selected test node is unavailable beyond
  the agreed diagnostic window, request a physical power cycle from the user.
- A node-only selftest must not fail merely because the main-router
  `execute_nodes.sh` orchestration helper is absent; classify required files by
  execution role.
- After every UI/API test, verify terminal backend state and UI state; never
  accept a spinner disappearing as proof of success.
