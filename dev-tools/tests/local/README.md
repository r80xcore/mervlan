# Local tests

These tests use isolated temporary state and should not contact router or AP
hardware. They exercise production libraries from the parent repository; they
do not duplicate those libraries under `dev-tools`.

Follow the test selection and user-authorization policy in
[`../../RULES.md`](../../RULES.md). When complete qualification is required,
run the maintained local gate sequentially from the repository root:

```sh
sh dev-tools/tests/local/run_all.sh
```

The runner automatically discovers maintained `*_test.sh` and `*_test.mjs`
files directly in this directory. Historical `deep_audit_*.sh` fixtures are
not discovered. The historical exclusions for `update_r1a_controller_test.sh`
and `rc3_manager_publication_barrier_contract_test.sh` remain in the runner
after removal of those scripts. `local_group_runner_contract_test.sh` checks
both names with synthetic entries.

Node.js is required for the complete local gate. Tests remain sequential
so they do not share mutable temporary state.

New maintained tests must declare functional groups using a single comment
within their first ten lines, after any shebang:
`# GROUP=UPDATE REPAIR` for shell or `// GROUP=WEBUI UPDATE` for JavaScript.

See the approved group list and classification policy in
[`../../RULES.md`](../../RULES.md). Group metadata is plain text and does not
change direct test execution. Run the union of selected groups with, for example:

```sh
sh dev-tools/tests/local/run_all.sh --group UPDATE --group REPAIR
```

Each matching test runs once. Validate the maintained inventory without
executing tests with:

```sh
sh dev-tools/tests/local/run_all.sh --check-metadata
```

By default, test runs log full output to `/tmp/mervlan_run_all.log` (override
with `MERVLAN_TEST_LOG`) and render an in-place progress dashboard when stdout
is an interactive TTY. Useful flags:

- `--rerun`: re-run only tests recorded under `FAILED_TESTS:` in the last log
  (repeatable as failures are fixed).
- `--nolog`: skip writing `/tmp/mervlan_run_all.log`.
- `--plain`: use plain linear output even in an interactive terminal.

Filtered and `--rerun` runs are focused evidence, not a complete gate pass.

Each script derives `MERV_BASE` from its own location unless it is explicitly
set. It cleans its temporary state on exit; a failed or interrupted run still
requires a quick check for a leftover `/tmp/mervlan_tmp/selftest.*` directory.
