# Deployment checklist

## GitHub publication and archive permissions

For Main, Dev, and custom release branches:

1. Verify staged or committed Git modes against the Emergency Repair manifest
   and runtime execution contracts. Required executables use Git mode
   `100755`; source-only files use their intended non-executable mode.
2. After pushing a release candidate or release, download its actual GitHub
   codeload archive and verify its structure, expected contents, file
   identities, and executable permissions.
3. For Repair cohort files intended as `0644`, accept archive modes `0644` or
   `0664`; for files intended as `0755`, accept `0755` or `0775`. GitHub archive
   permissions may differ from final installed permissions.
4. Treat missing required executable bits as a publication qualification
   blocker. Confirm the installed permission-normalization mechanisms set the
   exact intended runtime modes.
5. Do not approve hardware deployment or release distribution until the
   archive checks pass.

## Before deployment

1. Inspect `git status` and `git diff`; preserve unrelated changes.
2. Run focused tests, shell syntax, and `git diff --check` locally.
3. Confirm the exact target, account, key, addon root, branch, and approval.
4. Verify the router is idle and no Apply/manager/node worker owns a lock.

## Stage and activate on the router

1. Create a unique staging directory below the approved addon root.
2. Upload explicit files with host OpenSSH `scp -O` (use `scp.exe -O` only
   from Windows PowerShell).
3. Check size, mode/owner, hashes, and `/bin/sh -n` in staging.
4. Retain exact backups of live files.
5. Activate with same-filesystem `mv` only after validation.
6. Re-run `/bin/sh -n`, hashes, versions, and key non-disruptive tests on the
   active files.

## Roll out to nodes

1. Use the WebUI Sync Nodes action; do not make divergent direct node edits.
2. Verify sync completion in the router log and progress record.
3. Verify node hashes/versions, settings preservation, observation status,
   locks, and worker idleness.

## Human validation

1. Prepare the target and recovery expectations.
2. Run non-disruptive checks first.
3. Run each disruptive action one at a time with the human gate active.
4. Inspect router and node logs after each test.
5. Keep backups and evidence until the release is accepted.

Never overwrite user settings as part of a normal script/UI deployment. Do not
reboot, restore, synchronize, or run Apply without the appropriate approval.

## Developer-tool rollout checklist

When a development branch changes `dev-tools/tests/router` or
`dev-tools/safety`:

1. validate the source scripts locally and on the main router;
2. deploy normal addon/runtime changes to the main router;
3. run development Sync Nodes;
4. verify node hashes, modes, `sh -n`, and the focused node selftest;
5. confirm PC-only docs/plans/evidence/specs were not copied;
6. record the result before any human-controlled Apply test.

A source-to-router deployment and a router-to-node Sync Nodes rollout are two
different operations. Passing one does not prove the other.
