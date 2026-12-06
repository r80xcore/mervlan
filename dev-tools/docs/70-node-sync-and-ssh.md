# Node sync and SSH

## Roles

The main router is the deployment source and cluster coordinator. Nodes receive
the curated runtime subset through Sync Nodes; do not make divergent direct
edits on a node.

## Sync flow

1. Validate configured node IDs, IPs, duplicates, and SSH reachability.
2. Verify the main-router source and settings before touching a node.
3. Create a node-local staging directory below the approved addon root.
4. Copy explicit files using the supported legacy SCP protocol when required.
5. Check file presence, mode/owner, and BusyBox `sh -n` in staging.
6. Activate with an exact same-filesystem move and retain rollback information.
7. After the node baseline is installed, staged activation reads the
   synchronized `BOOT_ENABLED` value and runs the node-local `enable` or
   `disable` action under node context. It verifies the resulting manager
   boot marker, addon/event markers, and health cron before publishing success;
   this does not recursively propagate back to other nodes.
8. After the hardware probe, set the active node settings file to mode 0644
   before discarding rollback and publishing the per-node terminal result.
   Settings-only activation stages its replacement at mode 0600 and keeps
   the existing mode-0644 public projection.
9. Verify node hashes, versions, observation state, and idle workers afterward.

Restore uses this same Sync flow as the only NODE builder.  A normal Restore
keeps the currently installed executable cohort and overlays validated
persistent state from the selected archive; it does not activate the archive's
older scripts or libraries.  Before activation, Restore validates the
candidate's local identity/trust state and performs one bounded, read-only
authenticated `echo connected` probe per configured NODE using that candidate
identity and the canonical expected-first endpoint resolver.  Only after this
remote-auth gate passes does Restore activate the current-code candidate,
refresh the public tree, reconcile MAIN boot/hooks, and delegate NODE
connectivity, staging, transfer, activation, boot reconciliation, hooks, cron,
and runtime convergence to `sync_nodes.sh`.  A failed readiness gate or Sync
is reported as a partial/blocked Restore; Restore does not regenerate keys,
edit trust, run NODE boot commands, retry NODE runtime repair, or perform a
second NODE installation path.  Restore-specific MAC Shield database
publication is allowed only after canonical Sync succeeds, followed by
read-only runtime reporting.

The staging verifier checks every file's exact size and digest through one
verified SSH stream carrying a compact manifest, including the node-specific
rewritten settings file. This reports a deterministic file mismatch directly,
without treating it as a retriable SSH transport failure. A normal worker may
skip only a redundant ICMP check after its first authenticated connection;
every subsequent SSH operation still checks the configured node identity,
pinned host key, and client key. Activation returns the verified node report
and hardware metadata in its activation command, rather than opening
additional post-activation SSH sessions.

Within one trusted action, the router may reuse a fully validated trust
database and the selected pinned record across short-lived worker children.
That optimization is always guarded by a fresh SHA-256 content stamp; before
each connection the endpoint, record shape, and expiry are checked again, and
an enroll, revoke, or changed trust file invalidates both caches.

The configured `Nodes.NODE<n>` address remains the canonical ASUS/recovery
identity. When `WAN_NATIVE_NODE<n>` is numeric, its configured
`NODE<n>_WAN_NATIVE_IP` is the preferred connection endpoint; the canonical
address is a transport fallback only for a proven pre-session failure
(unreachable, timeout, refused, or no route). Remote command exits, trust/key
errors, host-key mismatches, and any ambiguous SSH failure never retry a
command on another endpoint. This contract applies to host-key preflight as
well as Sync, Execute, collection, MAC Shield, update, and backup workflows.

Endpoint discovery and reachability prechecks may retry before a remote command
is started. `merv_ssh_exec_endpoint()` executes a command once by default; an
explicit `MERV_SSH_EXEC_RETRY_SAFE=1` is reserved for callers that have already
established the command as read-only/idempotent, and still cannot replay an
ambiguous command/session timeout or remote exit. Client collection may connect
through the preferred WAN Native address, but its published router identity and
remote observation metadata remain the configured ASUS/recovery address.

On development and test branches, the same staged pipeline also copies:

```text
dev-tools/tests/router/mervlan_selftest.sh
dev-tools/safety/mervlan_live_test_guard.sh
```

to the corresponding `dev-tools/` paths inside each node's addon. The
developer manifest is empty when these files are absent, so a production-style
tree without `dev-tools/` follows the normal runtime-only sync flow. Developer
documentation, planning, evidence, local tests, specifications, and agent
rules are never copied to devices.

For development-PC/agent connections, including local `socket: Operation not
permitted` and SSH configuration ownership failures, follow
[Agent-host SSH permission failures](../agent-rules/30-ssh-and-device-operations.md#agent-host-ssh-permission-failures).
These host execution-policy diagnostics are separate from router-to-node
runtime behavior and do not authorize a new device connection.

## SSH authentication and diagnostics

MerVLAN NODE SSH is explicitly key-only on the supported Dropbear baseline:
the client receives `-o BatchMode=yes -o PasswordAuthentication=no`, and the
child environment removes `DROPBEAR_PASSWORD`, `SSH_ASKPASS`,
`SSH_ASKPASS_ALWAYS`, `DISPLAY`, `SSH_AUTH_SOCK`, and `SSH_AGENT_PID`.  These
values are authentication inputs rather than MerVLAN configuration; removing
them prevents CGI/cron/service launchers from turning an intended key-only
operation into a password prompt or agent attempt.  The supported ASUS target
for the current qualification uses Dropbear 2025.87; targets older than the
Dropbear 2024.84 option support must fail closed rather than silently falling
back to password authentication.

SSH failures are classified from the most specific evidence first.  A local
`Failed loading keyfile`/invalid-key diagnostic is
`private-key-load-failed`; an explicit public-key rejection is
`publickey-rejected`; a password/no-authentication-method result without
proof of explicit-key rejection is `auth-method-failed`.  Transport, pinned
host-key, session-timeout, remote-command, and ambiguous command/session
failures retain separate reasons.  The explicit key path, key metadata and
fingerprint, pinned trust fingerprint, selected endpoint, client options,
execution context, and bounded sanitized stderr are retained in mode-600
forensic records.  Worker records stay in the existing private worker log
retention flow; the WebUI projection exposes only the sanitized SSH channel.
Private keys, passwords, and secret environment values are never recorded.
Successful Restore candidate probes additionally leave a bounded maintenance
log summary of the candidate settings/key/trust paths and execution context,
so a later post-activation Sync failure can be compared without retaining the
candidate tree or private key material.

`merv_ssh_test` captures probe stdout through a private file in the current
shell; it does not put `merv_ssh_exec` in command substitution, so its
caller-visible reason/detail state survives.  A potentially mutating remote
command remains single-shot unless an explicitly idempotent caller enables
the existing safe retry contract; authentication ambiguity never replays it.

## SSH limits

- Node-operation SSH work is bounded by the shared pool width resolved from
  MAIN-local `General.NODE_PARALLELISM` (1–5, default 2). MAIN-local work does
  not consume a remote slot; do not create additional unbounded node workers.
- Complete-node trust preflight runs serially before node operations. Worker
  payloads and terminal results remain private until the MAIN parent validates
  and aggregates them serially.
- Use bounded noninteractive connections and no host-key bypass.
- Use explicit paths, not wildcards or directory destinations.
- The router's shell may not provide `command`, `timeout`, or `mktemp`.
- Close/reap one validation or monitoring session before opening another when
  the session budget is uncertain.

## Deployment boundary

Router deployment and node synchronization are separate approvals. A
router-only deployment does not authorize Sync Nodes. Apply is disruptive and
requires a human-controlled gate with target, management access, locks, DHCP
Hold, MAC Shield, healing, workers, and expected client placement verified.

## SSH trust review lifecycle

When a node action discovers an unpinned or changed host key, the router
publishes a bounded, router-owned pending review rather than modifying a node.
The WebUI blocks the underlying page and presents only the affected nodes,
their endpoints, algorithms, and fingerprints. A user may select and trust a
subset: the router re-probes and pins only those selected keys, then republishes
the remaining review while the original node action stays paused.

The router-created review expires after at most five minutes. The UI shows the
same countdown and offers an explicit **Abort action**; it must not hold an
action lock while a person reviews keys. Abort or expiry cancels the stored
action without resuming it. Pins that the user explicitly accepted before an
abort remain trusted; remaining unreviewed challenges are canceled. Closing the
review dialog changes it to a blocking “MerVLAN loading paused” tray so the user
can resume review or abort without leaving the page interactive.

## Development-tool rollout

When the checkout is on the development branch, Sync Nodes may also copy the
curated executable tools to each node:

```text
/jffs/addons/mervlan/dev-tools/tests/router/mervlan_selftest.sh
/jffs/addons/mervlan/dev-tools/safety/mervlan_live_test_guard.sh
```

The node must not receive Markdown, plans, raw evidence, local harnesses,
specifications, or PC-only guidance files. Verify files with size, mode, hash, and `sh -n`
on the node. A node-only selftest may omit `execute_nodes.sh`, because it is a
main-router orchestration helper; do not classify that omission as a node
runtime failure.

The router shell may not provide GNU `timeout`, `mktemp`, `scp`, or Bash. Keep
SSH calls bounded by the configured worker controls, use explicit paths, and
preserve the shared pool's 1–5 node-operation bound.
