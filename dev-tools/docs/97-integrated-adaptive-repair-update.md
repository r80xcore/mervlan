# RC3 — Integrated Adaptive Repair and Update

## Sequential Update

The simplified RC3 uses `functions/update_mervlan_manager.sh` to coordinate
standalone Repair and ordinary Update. Repair Off uses the ordinary updater
directly. Adaptive and Full complete Repair first, including its durable
commit and owner cleanup. The Update worker then opens its own maintenance
transaction from the repaired installation. A failure during Update restores
that starting state through ordinary Update Recovery. The standalone Repair
helper can settle interrupted Repair publication and refuses to roll back a
committed Repair.

The dispatcher or CLI manager owns the existing action lock. The Repair
worker borrows it and releases its maintenance and Manager ownership before
the fresh Update worker claims maintenance. The Update launcher validates the
verified Repair cohort under that lock and execs the repaired updater in the
same PID. The updater authenticates that exact owner before loading its
dependencies. The proof lives in a private temporary directory and boot never
uses it to resume an interrupted request.

Direct CLI Adaptive and Full requests can wait up to 120 seconds on kernel
uptime for a verified live action owner at Manager entry. The Manager waits
without holding action or maintenance ownership and refuses incomplete or
unverifiable owners. This entry wait is separate from the Repair worker's
admission budget. WebUI requests still use the dispatcher's nonblocking
global action lock before launching the Manager. An encoded Adaptive or Full
request can therefore report contention before the authenticated handoff.

Remote Repair-enabled requests resolve one commit and download that commit
through each worker's normal acquisition path. The validated original ref
selects the ordinary payload policy. Development branches retain the two
approved router tools, and main, tags and bare commits use runtime-only
payloads. Local workers use the same private archive and the existing
changelog-based payload policy.
The selected Repair and manager must match their trusted
installed bootstraps. The manager is delivered by ordinary installation and
Update. It stays outside the 58-file Repair publication cohort so Repair can
leave the running controller intact. For the initial supported transition,
the boot, hook templates, DHCP/L2, settings and durable-state readers must
match across Repair. Ordinary Update drains runtime owners, tears down those
hooks and guards, and verifies the MAIN postconditions before touching NODEs.
Transitions with a changed runtime contract require Repair Off.
Both archive readers reject GNU or BusyBox tar diagnostics that report
normalizing a member path during listing.

Repair uses a 120-second admission budget measured with kernel uptime,
including time spent classifying processes. It polls canonical live owners
before scanning, including Heal's `vlan_event.lock`, the observation worker
lock, the MAC snapshot lock, and the boot shield transient lock. It also checks
boot shield publications and canonical DHCP Hold state. It reuses the staged
snapshot while waiting.
After acquiring ownership it rechecks the runtime locks and scans again.
If it encounters verified contention, it releases its own claims before
waiting. A sequential Repair worker retains the authenticated parent's
action context. A cluster snapshot that needs that action owner defers on
contention and leaves its observation generation pending.

Repair scans once more before the first installed-file rename and during
final verification. A successful write run has four scans regardless of the
publication batch size. A verified Adaptive no-op has three. Each rename
still checks ownership and the prepared and original files. The phase scans
provide fewer opportunities to see a writer that appears and exits between
checks. Cooperative ownership and runtime admission provide exclusion.

The scanner compares the PID's start time around argv and cwd inspection.
If the process has exited, it continues with the remaining PIDs. A changed
generation requires a fresh complete scan. Unverifiable live processes and
unknown lock ownership still refuse admission. Heal's existing maintenance
checks defer new work, and the observation worker checks Manager ownership
under its own worker lock before processing a pending generation.
Heal reconciles DHCP Hold after its lock and maintenance checks. Boot shield
startup rechecks Maintenance under its transient lock. Direct hardware probe,
boot enable/disable, and cron toggles use the global Action lock unless an
authenticated lifecycle already owns Maintenance. The immediate dispatcher
shield relink remains available during maintenance. Standalone Recovery uses
the same runtime admission checks without sourcing installed libraries and
leaves blocked or interrupted restoration evidence intact.

Direct boot `status` and `report` use Action or authenticated Maintenance for
DHCP reconciliation only. They skip that step on admission refusal and
continue with status output. A deferred node retry that gets exit 75 keeps its
original marker for the next scheduled Heal tick. Duplicate Heal coalescing
may finish across the Maintenance boundary. Under `dhcp_hold/state.lock` it
only atomically records `heal.pending`. It creates no lease, modifies no
handoff record, and performs no bridge or firewall operation. Repair may defer
if it observes the short-lived state lock.

After Repair or Recovery releases ownership, an admitted boot `status` or
`report` can reconcile dead DHCP owners and reclaim a provably stale DHCP
state lock. Let live protection drain. Dead protected or verified leases can
retire; an interrupted mutation may leave a failsafe and `recovery.pending`.
The existing Manager Apply path can clear pending recovery and covered
failsafes after final security verification.

Cold Repair Recovery can restore files with the exact abandoned pending boot
handoff accepted by the existing retirement command, after it claims
ownership and verifies runtime admission. It leaves the handoff bytes
untouched. Recover the files, durably settle the Repair journal and release
ownership before invoking the existing boot retirement command.
An earlier saved helper retains its original admission policy. The updated
standalone engine accepts the existing `recover` command and verifies the
original transaction-bound helper and backup before restoring files.
Cold Recovery also accepts complete, recognized DHCP failsafes and
`recovery.pending` records when no active owner, legacy marker, state lock,
DHCP handoff, incomplete publication or unknown Hold state is present. It
restores manifest bytes and modes, keeps the exact protection evidence and
leaves firewall rules untouched. The existing Manager settlement path
requires working restored DHCP libraries and final verification. Preserve
the Repair and DHCP records if admission refuses ambiguous or incomplete
evidence or settlement still cannot run. New Repair continues to defer while
retained DHCP protection or the abandoned boot handoff is present.

Synchronous rollback scans before restore or sibling cleanup and before
settlement. Cold Recovery adds scans before acquisition and after runtime
admission. Re-verifying an already rolled-back transaction uses only the
two admission scans.

After durably committing a replacement transaction, Repair keeps its current
backup and, while it still owns maintenance, removes earlier Repair backups
with verified payloads and complete committed or rolled-back journals. It
preserves unknown, malformed, incomplete and unresolved transactions.
Retirement renames an eligible directory out of the canonical Repair namespace
before deletion. Failed or interrupted deletion can leave a
`.mervlan.repair-retired.*` directory for inspection and does not undo the
commit or fence future admission. Adaptive no-op leaves backups alone.
Ordinary Update retains its existing three-archive policy. Repair retention
does not touch manual archives or the independent Recovery cache.

Ordinary Update 0.117 reports fixed backup substages and allowlisted tar
error hints. Recovery 0.21 can return a fixed validation substage to the
Update caller. The diagnostic output excludes raw tar errors and archive
member names. Backup validation and failure cleanup still guard publication.

Install the simplified generation on a settled `32241db8` installation
using an ordinary Update without a Repair selector. Its ordinary inventory
refresh can republish the Recovery cache. The first Repair-enabled Update
checks the cache before writing a new Update journal and refreshes it under
maintenance ownership if its readers differ. Preserve the exact bound cache,
journal, sidecars and activation slots for any unresolved M3 run, and settle
it using its original Recovery commands before migrating. Retain the
independent combined Recovery reader and commands during this migration.
Retire that compatibility code when support for settling the native M3
reference has ended.

For the native R3 admission correction, migrate the settled RC3 installation
with ordinary Update in Repair Off mode to the exact candidate commit or
archive. The installed sequential Repair and Manager bootstraps must match
the selected snapshot, and the guarded runtime must match the installed
cohort. After verifying the installed identities and clear Recovery state,
use that same source for standalone and sequential overlap qualification
against the existing five-minute health cron.

### Update log policy

Repair Off checks configured-node trust before acquiring the right to clear
logs. It prepares its normal Update workspace and waits for runtime work to
drain, then revalidates its Maintenance owner before applying Clear. Early
Update records are captured using a private logging channel and replayed to both
public logs. Refusal or interruption before Clear appends the captured diagnostics
to the existing history.

Sequential Repair applies the requested policy after ownership admission and
staged compatibility verification, including Adaptive no-op. It publishes the
Manager and Repair prefix to the VLAN Manager log, then appends live Repair
status records by path. The ordinary Update that follows runs with
`--logs=keep`. Manager publishes early refusals if Repair did not claim the
prefix. Standalone Repair continues to report through stderr with no dependency
on installed logging libraries.

Temporary prefixes are limited to 64 KiB. Overflow blocks Clear and reports
the capture failure. A partially failed clear is reported without retry.
The first CLI line after sequential Clear is the existing Repair admission
marker. The ordinary Clear marker remains the first line after its truncation.
Default maintenance limits are 10,000 lines and 2 MiB for the VLAN Manager
log and 2,000 lines and 1 MiB for other logs. `LOG_MAX_LINES` and
`LOG_MAX_BYTES` still override the corresponding limit across channels.

Sequential WebUI Repair uses the existing transient progress directory. The
manager gives Repair a derived `<update-token>-repair` token and a private copy
of the progress writer. The running-only record contains selected milestones
and counts, including steps before admission. The browser checks the
dispatcher record first and reads the Repair record while Repair runs. After
success it follows the VLAN Manager log at the Repair-to-Update boundary.
Reloading the parent page resumes monitoring from the stored request. The
dispatcher remains responsible for terminal completion. Once the sequential
worker exits or is reaped after a handled interruption, the dispatcher
best-effort removes the derived record before releasing ownership. Uncatchable
termination can leave an orphan under the existing crash semantics.

For L4 native migration, settle any active Recovery state, then install the
exact candidate with ordinary Update in Repair OFF mode. Verify the installed
Repair and Manager bootstraps and guarded runtime against the candidate archive
before choosing Adaptive or Full against that same source. Reload the ASUSWRT
parent page to load the updated iframe. A refused backup inventory request
uses the token-scoped dispatcher acknowledgement. Check Backups starts a fresh
request once the owner has released admission.

Repair keeps resource measurements and backup identifiers in the VLAN Manager
log. The CLI shows Repair milestones and retains the admission and success
markers. Update logs Sync readiness and result verification even when it runs
Sync without a web progress token. The existing Sync relay reads the worker's
VLAN log so file details reach the primary diagnostic log. Ordinary Update
reinstalls and verifies the runtime. VLAN Apply logs its own milestones when
invoked separately.

L4 owns the Update modal's stage filters and Repair text formatting. The
current filters recognize specific markers and timestamp formats.

## Historical native M3 reference

The following sections document the qualified native M3 reference and its
Recovery contract. Its forward controller has been retired in the
simplified generation.

## Status

The combined CLI now binds executable identities to each transaction. It
captures the installed dependency closure before use and takes the target
identities from the selected frozen archive. These checks establish byte
identity for the transaction. The original operating environment, GitHub
HTTPS source, or operator-supplied archive supplies the corresponding trust.

Combined backup metadata carries one bounded `combined_recovery` field
under the existing journal's metadata digest. It binds the cached Recovery
executable, the original and target Update and maintenance readers, and the
two target ownership libraries used during independent retirement. Recovery
checks the field before importing a cached reader. It verifies original
runtime inputs from the transaction-bound backup. Ordinary backup metadata
and the Update journal format are unchanged.

Combined targets declare the existing runtime and fleet contracts in the
corresponding scripts. The controller checks those declarations and required
executable modes before publication. The sealed target inventory supplies the
expected bytes at runtime and fleet dispatch. Compatible edits to the
installer, uninstaller, boot script, hardware probe, Sync Nodes, or MAC Shield
library can keep their contract declaration. The installer reserves exit 76
for a settled combined reinstall failure. Other nonzero exits from that
child leave completion unconfirmed and retain the Recovery fence.

Combined targets still need the current delegated Repair and Recovery
contracts, the exact publisher cohort, and the reviewed early boot wrapper.
A change to the cohort needs coordinated publisher and Repair-engine support.
A change to the boot wrapper needs renewed approval of its early format-2
fence, which must hold even during mixed-generation publication and boot.

Update 0.113 requires the mutation guard in its original owner library and
the `owner-mutation-v1` contract in the target owner library, Repair, and
Recovery. Original and target bytes remain transaction-bound, and compatible
targets may have different file digests. The guard protects cooperating
versions that implement it. Finish any pre-guard transaction with its bound
Recovery under operational isolation before switching generations. A
pre-guard executable left running can bypass the guard.

The B0 qualification below is historical. Luna's maintained gate of 140
shell and 5 Node scripts, including the additional cold-Recovery evidence,
applied to the earlier pinned controller. B0 remains a test fixture.
Independent focused QC passed the owner-mutation candidate. The
exact-generation migration components passed under Dash and BusyBox ash.
Ordinary Update 0.112 with `--repair=off` is the selected MAIN migration,
pending native qualification of activation and configured NODE settlement.
After migration, verify the bytes and modes of cached `recover.sh`,
`update_state.sh`, and `recovery_state.sh` against the installed generation.
Backup inventory can finish successfully after a cache copy failure. Run
`update_mervlan.sh inventory rc3-migration` after settlement if a refresh is
needed, and repeat the identity checks.

The maintained [repeatability test](../tests/local/update_m3_repeatable_target_test.sh)
uses private Linux namespaces and the actual CLI. It remains inconclusive on
the development host, which refuses namespace creation. The local gate
reports exit 77 in the skip count. The [fleet contract test](../tests/local/update_m3_target_fleet_contract_test.sh)
exercises stage binding and dispatch admission without contacting a node.
Combined Update remains a CLI workflow with native qualification pending.

## M3-R4B fleet handoff

The controller verifies the configured Node set with the existing host-key
preflight and read-only SSH authentication using Update's retry policy. This
gate runs before log clearing, workspace publication, or Repair. Target
settings must carry the same Node set and pass their own trust preflight.

The local controller commits and retires through R3D. It holds the same
maintenance owner and Manager and action barriers while the foreground Sync
Nodes child runs. The child authenticates those owners after the journal,
quiesce marker, and runtime fence are gone. It reuses the staged Node
activation and boot reconciliation. Nodes with existing recovery artifacts
or unprepared JFFS are reported as failures. MAC Shield distribution uses
the verified active MAIN database and only runs for Nodes whose activation
was verified.

Settled Node failures produce named warnings and a successful MAIN Update
with warnings. Missing results, timeouts, or unverified remote activation
produce a nonzero result with fleet completion unconfirmed. The controller
retains its workspace and ownership records when fleet completion is
unconfirmed. A signal delivered only to the controller waits for the
foreground child before the shell handles it. A signal reaching the child
uses the existing worker abort and reconciliation path. Node evidence stays
in the private jobs or worker-log archive. An interrupted remote command
can continue after its local SSH process exits. The retired MAIN transaction
cannot restore Node state.

## M3-R4A local CLI

Run the candidate controller from a separate file outside the frozen B0
installation. Its installed Update script is part of the original identity.
For a local target archive, the CLI is
`sh ./update_mervlan.sh local /absolute/path/archive.tar.gz --repair=adaptive`.
The selector also accepts `full`. Existing remote source selection and log
options remain available. The default and `--repair=off` use ordinary Update.

The R4A private controller authenticates the installed parent libraries before
import, admits the canonical main installation under the existing Update
owner, and temporarily refuses configured Nodes before log clearing or
workspace and quiesce publication. It checks settings again after the idle
wait. The controller acquires the selected archive once and prepares the
stage and genuine original backup. It prepares and delegates verification
of the Repair input, records `prepared` and `publication-possible`, publishes
and verifies Repair, then tears down the original, builds and activates the
target, verifies target runtime, and commits and retires the transaction.

A synchronous source or private snapshot preparation failure can retire this
run's format-1 workspace records before durable backup and Recovery-cache
preparation begins. The controller checks its live maintenance owner, the
quiesced journal and matching workspace, and the admitted installed control
files before cleanup. It confirms both records are absent and releases its
maintenance ownership. The failed Update still returns nonzero. Interruptions,
unconfirmed retirement, or possible persistent work retain Recovery protection.
After verified publication, a failure before
teardown admission or after the dispatched boot actions have completed can
attempt qualified original Recovery once. Assembly and activation failures
retain that same rollback path. A nonzero boot action result after teardown
admission leaves completion unconfirmed. The controller preserves evidence
and directs the operator to reboot manually before the dedicated combined
Recovery procedure. The reboot instruction is procedural at activation zero.
The cached `recover.sh update-status` inspects the retained journal.
Recovery 0.20 exposes the independent finalize path as
`/bin/sh /jffs/addons/mervlan_backups/recover.sh restore-combined yes`.
Start it in a fresh shell. The transaction authenticates the executable,
readers, and backup before recovery. The engine verifies MAIN runtime and
retires the transaction before reporting success. Ordinary
`recover.sh restore` refuses combined state. For an older in-flight
transaction, retain its bound cached executable and use its original
procedure. When Update reports unconfirmed teardown or Recovery reports a
same-boot runtime fence, reboot manually before retrying.

The runtime and finalization phases own their own rollback attempts.
An uncertain runtime interruption retains the boot fence for
independent Recovery. If the target is committed and retirement is
incomplete, cached `recover.sh retire-target` can resume retirement. A
restored original is a failed Update. Successful retirement releases the
controller workspace and owner barriers while retaining the original backup.

## Implemented backend and planned WebUI behavior

- Standalone Repair accepts branches, tags, commits, and offline tarballs.
- Its modes are **Adaptive** (`FULL=0`) and **Full** (`FULL=1`); its default is
  Adaptive.
- The planned GUI will offer pre-update Repair enabled by default, with an
  option to disable it.
- The selected Update target is also the source for pre-update Repair. There is
  no separate Installed-mode selector.
- Before Repair publishes anything, Update establishes and verifies the
  rollback point for the pre-repair installation.
- Update owns the combined Repair/Update transaction and its recovery
  boundaries.
- The planned Update popup will report continuous, reconnectable progress
  through Repair, Update, and post-update actions.
- Prefer reliable, straightforward code and maintainable tests over further
  scanner optimization.

## Integration boundary

Standalone Repair has an independent entry point. The combined backend runs
under Update's transaction ownership. The sections below record the earlier
implementation stages and their boundaries as they were accepted.

## R2A partial controller work

The private controller receives the original argument vector and refuses
Repair-enabled Update before loading installed libraries. A verified copy is
removed on that refusal; an unverifiable copy or nonempty directory is kept.
This is not yet a controller lifecycle for an active transaction or Recovery.

The future controller still needs a stable old-version dependency closure.
Update loads most libraries initially, but MAC Shield snapshot is sourced late;
it can load node-job helpers, while SSH trust, identity and radio are indirect
library dependencies. Target setup, boot, node sync and post-install scripts
are deliberately target-bound in the normal Update path; their exact use
across Repair and rollback still requires review. Do not enable Repair merely
because the controller script itself is private.

The M3 preparation helpers remain dormant. Normal Update creates its own
backup and rollback tree, and rollback prefers the JFFS old tree. These paths
must be integrated and qualified before Repair publication: the latter tree
could otherwise contain repaired intermediate bytes. No R2A readiness or
one-backup transaction has been established by this partial change.

### R2A-2 dependency audit (not an admission gate)

The current private handoff refuses before initialization. Dormant parent
initialization can import verified private original copies before the late
snapshot and node-job preparation. Neither readiness marker authorizes Repair
publication; the external probe, teardown, and transaction remain unintegrated.
`var_settings.sh` is sourced with the live `MERV_BASE` to bind readonly data
paths. The dormant initializer admits only the audited, source-free version
0.72.2 with SHA-256
`8a7adf72df52f7233efb4c4f2955dd1d6f5fae84db05393430ca708c698f14e5`.
Any other bytes, or an unavailable or failing checked SHA-256 provider, refuse
before that file executes. Supporting another original requires auditing and
explicitly admitting its exact identity. Ordinary Repair-off Update does not
use this compatibility gate.

| Code | Current boundary and remaining work |
| --- | --- |
| Update controller | The script is copied and compared before exec. Its existing refusal removes the copy; active-transaction retention remains future work. |
| var/log, action/owner, JSON, SSH/trust, backup-state, MERVQT, update-state, maintenance-recovery | Normally sourced during parent initialization, with identity and radio pulled in indirectly. A loaded marker alone does not establish which functions were loaded or their origin; integrated startup still needs authenticated initialization and required-function admission. |
| MAC Shield snapshot and node jobs | Snapshot is loaded after activation and can source node jobs. Node-job functions may later source JSON if its marker is absent. Integrated startup must prevent those installed-path loads and verify that the required originals are present. |
| JSON merge | `merge_settings_json` can unset the JSON marker and source the updated tree's `lib_json.sh` when `merv_settings_merge_preserved` is absent. That replaces parent functions; the combined flow must require an adequate original before publication or otherwise explicitly isolate the target merge. |
| SSH host-key probe | Dormant preparation admits exact audited original probe, var-settings, JSON, identity and SSH-trust bytes, then selects a private launcher for the new shell. The launcher binds live data paths before loading its private code and rechecks the private identities on every invocation. Private-launcher exit 2 is a terminal `probe-local-failed`, not an endpoint-retry reason. This narrow gate refuses unknown versions; the active transaction and controller lifetime are still unimplemented. Ordinary Update keeps its installed probe and the existing meanings of prior statuses. |
| Pre-swap boot teardown | A dormant runner admits the reviewed original `disable` and `setupdisable` actions. The ordinary teardown call sites still use `BOOT_SCRIPT`. The combined transaction must bind preparation and execution to its publication and recovery gates. |
| Post-swap install, hardware, boot, sync and inventory scripts | These intentionally run from the activated target. Rollback reconciliation instead runs scripts from the restored tree; which tree is restored remains a separate R2C issue. Remote Shield reload sources the node's installed libraries, not parent-shell code. |
| Recovery helpers | Durable helper copies are checked before publication by the dormant R1B preparation helper. Parent journal/recovery functions must still have verified initialization, and rollback must select the actual pre-Repair original. |

Future transaction wiring must invoke and retain the dormant parent, probe,
and boot preparations without changing ordinary Update. Each preparation
must succeed before Repair publication.

The dormant `update_m3_acquire_selected_source` records one ordinary local or
remote acquisition for the active owner and run. After staging those bytes,
`update_m3_prepare_prepublication` freezes and binds the source, prepares the
parent and probe closures, captures the original, validates the durable backup
and journal, and prepares the boot closure. It compares the filtered live
tree and the Recovery-checked archive to the RAM original before reporting
preparation readiness. This state is evidence, not child authorization; it
must be revalidated at the future publication boundary. The comparison retains
private diagnostic trees and can refuse unsupported tree entries.

The authenticated preparation marker still fences interruption, unexpected
exit, and later failures. Only the coordinator's synchronous result from a
scratch-only step can qualify for retirement. This includes the initial
read-only DHCP Hold check, before the original snapshot, durable backup,
Recovery-cache work, or Repair delegation. Retirement clears the failed
Update transaction and leaves independent DHCP Hold protection and records
in place.

On the XT8, `ebtables -t filter -L --Lx` may list creation and append
commands without INPUT and FORWARD policy declarations. Update and Recovery
use the standard listing for explicit evidence in that case. An executable
listing with both policies can still establish chain evidence when the
standard listing is unavailable. Positive Hold evidence or contradictory
chain policies in either listing block admission.

Target-tree, runtime-code and Repair retention checks use `find -name` and
`-print` followed by shell file tests. The XT8
BusyBox 1.25.1 build rejected grouped expressions and did not advertise
`-type`. These checks reject unsupported names before splitting paths.
Final comparison reserves space for a filtered live copy and an
extracted original, with the existing reserve covering measured backup-state
overhead when that overhead fits within it.

Future activation must reuse that original and its durable backup rather than
running ordinary Update's backup creation again after Repair publication.
Controller interruption cleanup, publication journaling, teardown
postconditions and true-original rollback remain separate work.

The probe returns status 12 when observed host-key material fails validation;
the trust adapter maps this to terminal `probe-key-invalid`. Status 5 remains
the ambiguous no-record result and retains its existing fallback behavior.
This status contract applies to the ordinary and private probe paths.

### Original boot runner

`update_m3_boot_prepare` runs once after the verified original backup and
before Repair publication. It compares the reviewed executable files in the
original rollback tree to the live originals and the private copies. It
reuses eleven parent libraries and copies the boot script, inline template
library, and either optional library that existed in the original. The
launcher identity binds the resulting manifest, live base, and Update run.
The manifest records absence separately for `lib_action_ack.sh` and
`lib_node_reconcile.sh`. The child suppresses those imports without defining
their functions when the original lacked them.

`update_m3_boot_run` verifies the controller and launcher, then waits
synchronously for a fresh shell with an explicit runtime environment and
firmware executable search path. The child verifies every code identity
before sourcing, binds readonly paths against the live installation, and
preloads the ordered authenticated closure. It binds its direct kernel
parent to the canonical Update owner tuple and requires the matching active
quiesce record and pre-activation journal. It restores the live base for
template rendering and sources the original boot script with just the
selected action and an empty request token. Node preflight and propagation
are skipped. Neither action reaches the deferred reconcile self-exec that
uses `$0`. The controller must retain the private files and owner until the
child returns. Controller interruption and durable recovery remain separate
integration work.

The child returns the script status. In particular, `disable` can exit zero
after a partial result if settings persistence, cron removal, or MAC Shield
teardown failed. Before activation, check the settings and public settings
view, exact boot, addon and service-event marker removal, the cron job,
quarantine and MAC Shield chains and jumps, and the expected MAC database
preservation and removal. Retain the ordinary parent checks for DHCP Hold
status, release and rule absence. Node teardown stays with the later node
phase. Wire pre-swap failure reconciliation and eventual rollback to the
genuine original tree and preserve recovery evidence when a postcondition
cannot be established.

Run `dev-tools/tests/local/update_m3_boot_runner_test.sh` under Dash and
BusyBox ash. The fixture prepares the exact reviewed boot identity and uses
a boot variant fenced at entry to each hardware action for execution. The
firmware command set, hook changes, cron, ebtables, MAC databases, DHCP
Hold, and recovery behavior require a separately authorized XT8 gate.

### Authenticated Repair child verification

`update_m3_repair_delegate` is dormant. It requires the authenticated
controller, matching prepublication run, verified Repair input and Recovery
check, and untouched live installation. Update acquires or authenticates
the action barrier and acquires the Manager barrier using the same helpers
as the existing RC3 path. The foreground child receives the private request
on an inherited descriptor with a clean environment. The request binds the
mode, owner and barrier tuples, run, archive, executable, and the exact
quiesce and backup-phase journal bytes.

The private Repair executable's `--mervlan-update-verify` entry checks that
its direct kernel parent is the private Update controller. It checks the
canonical owner records and the accepted archive, engine and 58-file
manifest before admission. An atomic claim in the private controller
workspace prevents replay. The entry exits before the standalone cleanup
trap or `repair_run`; it creates no Repair backup or journal, acquires or
releases no runtime lock, and publishes no installed files. Status 0 means
verification only, status 2 means refusal, and the parent preserves the
child's nonzero status, including a signal exit. The existing Update
interruption policy retains persistent recovery evidence.

The publication milestone must reuse `stage_files`, `protected_files`,
`select_publication`, the guarded publication batches, and `final_verify`
under rechecked Update ownership and barriers. It must adapt the standalone
`acquire`, `owner_ok`, `backup_files`, `publication`, `release` and
`cleanup` boundaries so Update owns rollback, lock retirement and the
overall result. Before any possible installed write, coordinate journal
writer, parser, boot recovery and durable Recovery changes to distinguish
prepared-only, publication-started or uncertain, verified publication,
activation-started, and reconciled or Recovery Required. The preparation
marker supplies no proof of publication.

### Durable publication boundary

The historical pre-4B-2 fixture original and the approved format-2 target have
distinct executable identities. The dormant controller compares the
live tree to the authenticated RAM original and verifies the retained
pre-Repair backup and metadata digests. The boot wrapper, journal reader,
and Recovery executable in the stage and private extraction must match
the reviewed new target. The private controller itself is bound to its
verified bootstrap source. The original installed updater is compared
with the rollback snapshot as original data.

The R2 fixture prepares the Recovery executable cache and records
format-2 `prepared` in isolation after the simulated delegation boundary. Under the
same maintenance owner and action and Manager barriers, it stages the
two reviewed target helpers on the backup filesystem. It flushes and
renames the reader first, flushes it, then renames and flushes the
Recovery executable. The intermediate old executable with the new
reader can still classify an ordinary format-1 journal. A failed upgrade
retains its staging evidence and stops that controller. The separate
maintenance-recovery helper, the original tree, and the original archive
and metadata keep their original identities. The controller switches its
state functions to the authenticated new cached reader only after
verification of the pair and the original backup.

Format 2 uses the same `update.journal` with 12 ordered fields. It stores
the format, combined run, state, workspace, archive SHA-256, original
backup ID, backup and metadata SHA-256, owner PID, start time and nonce,
and activation flag. There are no legacy `run_id` or `phase` fields.
After a failed transition or readback, the controller classifies the
visible journal as format-1 backup, format-2 prepared, format-2
publication-possible, or unknown. It retains the owner, quiesce, and
recovery evidence and refuses a retry. A failed post-rename flush can
leave the new record visible.

The pre-4B-2 boot wrapper imports its journal reader from the installed
tree before checking Update state. With the exact original reader
present, the tested entrypoints fenced both prepared and possible state.
With a readable empty reader after the owner died, installer and cron
dispatch reached harmless host sentinels even when quiesce remained
present or malformed. A missing reader failed during sourcing on the
tested shells. The approved new target already carries an early fence,
but a partial publication can still leave the old wrapper in service.

The controller keeps its `publication-possible` refusal for this original.
The reachability checks below distinguish the incomplete-reader challenge
from admission gaps with the original installation intact. Later state
transitions use the low-level primitive only in the isolated fixture.
The publication result, true-original rollback, and verified terminal
retirement remain separate work.

The local `update_m3_publication_state_test.sh` fixture reconstructs and
hash-checks the exact pre-4B-2 code from the recorded Git baseline and
the reviewed boot-wrapper fixture patch. Its target is built from the
current 58-file manifest. It runs the production predicates, cache
preparation, prepared transition, and cached Recovery in synthetic
filesystems. No installed publication occurs.

#### R2 publication reachability

The reachability fixture runs the exact original and target boot wrappers
with both journal readers. It checks `prepared` and `publication-possible`
with live and dead owners and retained, absent, and malformed quiesce.
The old wrapper fences installer, Manager, and cron with status 75 and
suppresses shield with status 0. The target wrapper returns 75 for all
four before importing the installed reader. No action sentinel runs.
The R1 empty-reader challenge is still relevant to unrelated corruption.
The fixture reconstructs the original from the pinned Git tree and
hash-verifies the original wrapper, reader, Recovery and Repair engine.
The rest of the original cohort uses the Git baseline and the fixture
supplies synthetic settings. The target cohort comes from a separate
frozen local archive.

Repair stages and authenticates a same-directory sibling, flushes before
rename, rechecks authority and both file identities, then verifies the
replacement. Injected copy and rename failures, signals, and batch stops
on the host expose verified old or new destination files. A partial copy
can leave a partial sibling. Single-file batching can leave earlier
verified replacements visible when a later copy fails. In whole-cohort
batching, failure during sibling preparation leaves all destinations at
their original bytes. The empty-reader test represents damage outside
this verified copy-and-rename path. Host results do not establish
persistence across physical power loss on the router. The batch flush
precedes the renames, and a later sync is needed for the renamed directory
entries. XT8 qualification must cover persistence of the intent, backup
and cache as well as the destination entries at those boundaries.

The publisher uses manifest and index order. In the approved standalone
manifest, the wrapper is entry 15 and the reader is entry 53. The
reachability fixture separately exercises a proposed combined order.
It puts the wrapper first, then the reader, standalone Repair executable,
and installed Recovery executable, followed by the remaining cohort in
manifest order. Both the cohort and its index use the same order.
Adaptive skips byte- and mode-identical paths and Full still replaces
all 58. The wrapper-first prefix makes boot independent of installed
imports early. With either complete reader, the Manager mutation guard
and the installer's ordinary direct admission gate refuse an unresolved
journal. The service event's action lock provides serialization while
the owner lives.

The intact original has a separate admission gap before any rename.
The service-event handler routes Repair directly to the standalone engine.
That engine checks live owners and processes at admission. It does not
check the unresolved Update journal. The target engine has a standalone
Update fence in `acquire` and `owner_ok`, but those checks are absent
from the verified original engine. The fixture exercises that original
engine with a compatible local input and the existing action
ownership protocol. After Update owner death it acquires standalone
ownership while intent and quiesce remain. A sentinel stops it before
its protected-state snapshot, backup, journal, or installed publication.
The original installed Recovery executable also classifies the same run
as ordinary unresolved Update when it loads the new cached reader and
reaches the ordinary restore pre-lock checkpoint. The independent new
cached Recovery recognizes the combined state, verifies the original
backup, and refuses ordinary restore before that checkpoint.

Ordering cannot close the interval between durable intent and the first
installed rename. Keep the controller's intent refusal. Before allowing
intent, qualify a supported baseline whose standalone Repair and direct
Recovery entrypoints already respect the unresolved combined journal,
or qualify an independent admission fence that those original entrypoints
already honor. Validate the intact-original interval with an exited
owner before qualifying publication handoff.

#### R3 minimum installed release

An explicit Repair-enabled Update requires an installed release qualified
by exact dependency and entrypoint identities. Older installations can
reach a qualified release by a separately requested ordinary Update
with `--repair=off`. The combined request itself always refuses when
the original profile is unsupported.

The pre-4B-2 Repair and installed Recovery admission gaps also occur with
`prepared` after the Update owner exits. The format-2 candidate fences
visible combined journals, including the tested unreadable leaf and
malformed format-2 records. Its standalone Repair gate treats a journal
and quiesce hidden by an unsearchable state root as absent. A retained
pre-4B-2 standalone per-transaction `recover.sh` can also pass the lock
decision beside the newer installed cohort. Ordinary Update replaces the
installed cohort and preserves those per-transaction directories.

The candidate reader initializes in the real private parent and can use
format 1. The private boot runner and authenticated Repair verifier still
pin the previous original reader. The current cache upgrade also expects
the historical Recovery and reader pair even when ordinary backup
inventory has already cached the candidate pair.

The controller refuses both `prepared` and `publication-possible`
until one release meets the admission and private-closure requirements.
The local state fixture retains cache, journal and interruption tests.
A future supported profile must establish observable state for standalone
Repair and exclude rollback-capable obsolete per-transaction helpers
before the first format-2 write. Once qualified, the private publisher
must recheck the direct parent, owner generation, barriers, journal,
ordered plan and original-backup binding at each rename.

#### B0 release baseline

B0 keeps the first format-2 write and publication intent closed. Its
standalone Repair admission checks the installed addon's sibling state
directory. A missing entry requires an observable parent directory and
an inventory that excludes the entry. A blocked lookup, symlink,
non-regular file, unknown record or unresolved journal refuses. A
completed format-1 journal with clear safety flags and no quiesce marker
retains ordinary Repair admission under its existing ownership checks.
Its stage, original, persistent stage, and persistent old-tree paths must
also be authoritatively absent. The same check runs before acquisition
and during repeated owner validation.
The standalone engine parses journal records as data without importing
the installed addon.

The installed `functions/mervlan_recover.sh` validates an ordinary
Update backup. Backup inventory and other normal Backup refresh paths
publish the independent backup-root `recover.sh` after
`recovery_state.sh` and `update_state.sh`. The private preparation
checks the three cached files against the original and uses that exact
root executable to validate the original backup. The B0 cache check
authenticates the already refreshed pair without copying target code.
Formats and contents of existing archives and metadata are preserved.

Standalone `mervlan.repair.*/recover.sh` files are transaction-specific
copies. The engine inspects their ledgers when checking previous work,
and the current installed Repair engine can explicitly process a named
transaction. Automatic Update, Backup inventory, and the service
dispatcher do not execute the saved helpers. A person can still invoke
an old executable directly, with its historical admission behavior.
B0 preserves those files and does not attempt to intercept that manual
shell operation.

`update_m3_parent_profile` pins the installed original's private parent
files in import order. Initialization authenticates that closure before
sourcing, and the boot runner uses the same identities with its separately
pinned action script and dependencies. The verifier pins the original's
three state and ownership readers. Late parent libraries and the private
probe have their own original-side pins. The frozen target has separate
Repair executable and manifest checks. Its archive digest is bound at
selection, independently of the original backup and metadata digests.
The backup-root Recovery executable and reader have separate exact cache
checks. Script identity is independent of release labels.

`update_m3_baseline_test.sh` builds a complete installed tree from local
release files, runs standalone Repair's zero-write path, and uses a
separate target archive with deliberately distinct payload bytes. It uses
the real private initializer, ordinary journal and locks, original
capture, durable backup creation, Backup inventory refresh, cache
validation, boot-runner preparation, and Repair-input preparation. The
separate boot-runner and verifier fixtures fence device operations and
exercise their respective dispatch and ownership checks.

#### R4 dormant boundaries

The local B0 fixture reconstructs the independently accepted installation
from the recorded Git revision, the frozen B0 source patch, and the
verified source inventory. Its target comes from a separate local
archive. Original, private controller, target, and backup-root Recovery
checks bind their respective inputs independently.

The existing verification-only child must return successfully after
claiming its private request. The controller then binds that result to the
run, original format-1 journal, quiesce, archive, engine, owner generation,
and both barriers. The dormant boundary rechecks the authenticated
original, target, private dependencies, backup, and Recovery cache before
writing `prepared`. Before recording `publication-possible`, it verifies
the same inputs and the ordered cohort confirmed at preparation. Both
transitions require the controller and cached Recovery to agree on the
visible journal. A failed write or readback fences that controller and
preserves the transaction evidence.

Full uses the ordered cohort directly. Adaptive filters it without
reordering the selected entries. The prefix is the boot wrapper, state
reader, Repair engine, and installed Recovery, followed by the remaining
manifest entries in manifest order. The current CLI still refuses both
Repair-enabled selectors. A future publisher requires its own one-use
request bound to the durable intent and the selected replacement plan.

#### Update-owned publication

The private controller records the digest of publication intent only after
the transition and independent readback succeed. It then uses distinct
one-use planning and publishing requests on FD 8. Both requests carry the
mode already authenticated by the verification child. They bind the run,
ordered manifest cohort, owner and barriers, quiesce, frozen archive and
engine, and the confirmed journal that identifies the original backup.

The planning child stages the approved source once and runs the existing
Repair selector. The publisher reuses that stage, repeats selection and
checks the complete classification against the authorized digest before
preparing a sibling file. The existing batch logic checks expected
destination and replacement bytes and modes. Each rename also requires a
fresh writer scan and the unchanged controller authority and intent.

The controller checks the result record, the final cohort and protected
state, backup digests and Recovery cache before it records
`repair-verified`. Child failure fences the controller and preserves the
journal, private evidence and original backup. The child uses the Update
owner throughout and has no standalone backup, rollback, or retirement
step. The production selector entrypoints remain disabled.

#### Authenticated original pre-swap teardown

Update seals Repair completion in the live controller only after the
`repair-verified` write and both readbacks. The seal binds the journal,
mode and transaction authority, selected plan, child result, and original
launcher. The dormant teardown checks the seal and the original backup
before running the preloaded original `disable` and `setupdisable` in
ordinary Update order. Each child checks the journal, quiesce and barrier
identities again. B0's legacy mutation guard refuses format 2, so the
private launcher supplies a guard for its specific reviewed action in
that child shell. Installed entrypoints keep the original fence. The
ordinary format-1 launcher path remains available.

The controller checks that the only settings change is `BOOT_ENABLED=0`,
that the public view agrees, and that the three hook markers, health cron
and DHCP Hold, quarantine and MAC Shield rules are absent. It reuses
ordinary DHCP Hold reconciliation and RAM MAC database preservation.
Before Repair, the single original backup records independent active
and checkpoint identities in `.backup_state/mac/format`. It stores the
active bytes in `.backup_state/mac/active.db` when present. Checkpoint
bytes stay at `tmp/mac_shield.db` in the original tree. An explicit
absence is distinct from a present empty database. Each live database
must still match its own original identity before teardown. The ordinary
activation scratch copy continues to prefer active bytes.

Before format 2, Update refreshes the original cached state readers and
atomically installs the separately approved target Recovery executable.
The new executable validates the MAC payload before passing the rest of
backup-state to the existing parser. Ordinary restore refuses this
combined-only payload. With an unresolved format-2 journal,
`extract-original-mac` authenticates the archive and metadata and emits
a private scratch directory with the record and both exact database
states. It uses persistent evidence and the authenticated cached
reader alone.

`repair-verified` is unresolved throughout teardown, with activation still
unset. A reported failure attempts `recovery-required` when the controller
retains authority. An interrupted controller can leave `repair-verified`
visible alongside partially disabled hooks. It conveys no teardown proof.
Only the live controller seals and rechecks verified teardown completion.
This milestone adds no production caller.

An older installation reaches a released baseline by explicitly using
ordinary Update with `--repair=off`. Independent release acceptance
and target-device qualification are separate from this host milestone.
Before enabling combined prepared or intent, authenticate the qualified
installed profile and original backup before the first format-2 write.
Retain Update ownership and the existing barriers, verify independent
Recovery and the frozen ordered plan, and keep incomplete work under
Recovery authority.

#### R2C-1 original restoration boundary

The source-only Recovery path can restore the authenticated B0 archive to
the installation. Live Update retains its canonical maintenance owner and
action and Manager barriers. Cold Recovery requires the original PID
generation to be gone, acquires the existing maintenance owner, and
refuses live or ambiguous action and Manager barriers. The original owner
tuple remains in the journal. The cold barrier lookup calls the frozen
owner reader in a guarded command substitution so Dash with errexit can
classify a missing PID as dead. The existing durable maintenance marker
records the exact replacement slots, bound to the original backup metadata
digest. A retry revalidates the original and resumes from a matching verified
stage or already-published tree. The displaced installation stays available.

The restore extracts the original once and stages the original tree with
its archived modes. It consumes the active MAC payload from that extraction,
preserves the independent checkpoint in the restored tree, and verifies
both presence and content records. The existing trust overlay handles the
backup-only SSH trust state. Status 3 marks verified files, MAC and trust.
The original archive, journal, quiesce, and maintenance marker persist.

This is a partial rollback boundary. Frozen B0's ordinary public/runtime
admission calls the legacy journal gate before checking delegation. An
authenticated format-2 runtime entry is still required for both Recovery
owners, including the hardware child and the original boot actions. After
those actions, verify public settings, hooks, cron and applicable DHCP Hold,
quarantine and MAC Shield behavior before any terminal transition. The
current transition requires the original Update owner and private target
archive even when moving from Recovery Required to reconciled. Cold
completion needs an explicit Recovery-owned transition that retains the
original binding. Durable readback must precede retirement of the matching
stages and quiesce, with the journal retired last.

The format-1 interval retains both archive and journal. Its durable record
lacks the MAC-bearing backup and metadata SHA-256 bindings and original
owner generation required by this path. A preparation-only reconciliation
requires persistent evidence that binds those inputs and proves that
publication remained unauthorized. Reconciled records are admitted only by
the terminal retirement path below. Activation-started remains out of scope.

#### R2C-2 pre-activation runtime

The source-only runtime option begins after the existing original tree,
trust and both MAC verifications. In a clean shell it authenticates the
archived B0 boot closure and read-only installer and catalog helpers. It
checks the foreground worker, the canonical maintenance owner, the
journal and quiesce identities, and the applicable action and Manager
barriers. The runner holds the existing Heal lock so another Recovery
attempt refuses while the foreground runner is still live.

The runner invokes the original setupenable and the original enable or
disable action selected by authenticated settings. Its private mutation
guard grants only the action being executed. The BOOT_ENABLED setter
only confirms the already-persisted original value in this shell. This
keeps the source tree byte-exact even if runtime stops partway through.
The B0 boot actions read the effective MAC database for rule generation
and leave both independently restored database files intact. Node
propagation remains skipped.

R2C-2 originally verified the retained public projection with the installer
verifier, the settings link and ASP, and a catalog generated in scratch.
After local actions, the runner checks the rendered addon, service-event and boot
blocks, exact health cron entry or its absence, clear DHCP Hold, and
original quarantine and MAC Shield rule expectations. A successful action
with incomplete readback leaves Recovery unresolved. A retry authenticates
the same archive and durable replacement marker and repeats the actions.
Status 4 reports verified runtime for the current attempt after the
private result, original tree, MAC, trust and authority are rechecked.
The runtime mode retains the durable journal and replacement evidence.

B0 uninstall reloads its admission libraries, and B0 reinstall sources the
hardware probe from the active path. Their ordinary entrypoints refuse
format 2. The original archive does not store a historical Hold lease.

#### R2C-2-R1 public projection and DHCP Hold admission

The private original runtime runner can now restore a missing or stale public
projection from the authenticated archive. It reuses B0 directory, log, link
and Merlin helper conventions, compares asset and ASP bytes, and verifies the
effective LAN menu and metadata. An established page reservation is reused even
when its ASP is missing. Ambiguous ownership or an unverifiable menu leaves
Recovery unresolved.

Combined Update requires observable, clear DHCP Hold before the original
backup, publication transitions, repair publication and both teardown boot
actions. Recovery requires the same clear state before reprovisioning and boot,
and checks it again before returning status 4. This admission is read-only
and can accept authoritatively absent volatile state after reboot. Ordinary
Update and the disabled production combined selectors remain as before.

Native XT8 filter readback observed on 2026-12-01 omitted built-in policy
declarations from successful `ebtables -t filter -L --Lx` output. Combined
teardown and runtime verification use the standard listing for built-in
chain evidence and corroborate chain and ordered rule evidence against the
executable listing. Empty successful executable output is valid with an
empty standard inventory. The DHCP Hold admission checks remain separate.

The wireless inventory builder uses the caller's initialized `MAX_SSIDS` or
reads `Hardware.MAX_SSIDS` from the hardware settings in a fresh shell. It
requires a positive count before applying the normal slot cap and node
assignment filter. Recovery also initializes the count from the authenticated
original settings before mapping interfaces, so the original libraries can
reuse it during quarantine installation and exact verification after Boot.

#### R2C-3 durable rollback reconciliation

The dormant source-only finalize mode verifies the original restoration and
runtime in the same Recovery execution that writes the reconciled journal.
Recovery retains the original owner tuple and authenticates the original
archive and metadata before flushing and reading back the terminal journal.
It retires the bound replacement slots, their maintenance marker, and the
matching quiesce in that order. The journal is removed last, with the original
backup and cached Recovery retained.

A retry with an activation-unset reconciled journal flushes and reads it back,
validates the restored persistent tree, and restores and verifies volatile
runtime under the terminal fence. It can resume after quiesce removal once
the bound slots and marker are verifiably absent. Live Update retains its
maintenance lock and barriers for its later lifecycle. Independent Recovery
releases its own lock. Production entry points remain disabled.

#### R2C-4 interrupted preparation

After verifying the original installation and backup, Update flushes a
prepared candidate beside the canonical format-1 backup journal. Its name
binds the exact journal and quiesce bytes. The normal prepared transition
requires this candidate alongside the existing Repair verification and
retires it after canonical readback. The candidate alone grants no Repair
publication, teardown, or activation authority.

Independent source-only finalize can promote the matching candidate after
the original controller generation is gone. Recovery holds maintenance
authority and verifies the installed tree and persistent trust against one
authenticated B0 extraction. The controller workspace and target archive
can be absent. If the installed original still matches, Recovery retains it
in place and uses a prepared maintenance marker with empty replacement slots
before reconciling MAC and runtime through the existing terminal sequence.

An interruption before the candidate exists follows ordinary format-1
pre-activation handling. An unbound MAC-bearing archive is retained as
evidence and grants no combined Recovery authority. A candidate whose
canonical journal was changed or retired is inert diagnostic evidence.

#### M3-R3A verified target assembly

Update 0.114 shares the RAM copy, permission normalizer, and preserved-file
overlays between ordinary and combined Update. The normalizer sets the four
Repair-managed static files to 0644 when present. Both paths use the
active-first MAC scratch copy and preserve the absence of configured keys and
the MAC database. M3 takes its other overlay inputs from the authenticated
original and proves that applying them did not change the remaining payload.
The original archive retains its independent rollback records.

In an A-to-B Update, the running controller owns this pre-activation assembly
contract. B supplies the validated payload and defaults. B's authenticated
Repair engine may publish before teardown, while teardown still uses pinned A
code. After activation, B supplies the installer, uninstaller, boot and fleet
operations through their existing entry points. Changes confined to B's Update
controller or assembly helpers apply when B starts an Update. A B release that
requires a different pre-activation contract needs a compatible controller
before it can depend on that change.

The authenticated private probe reads the assembled settings and keys and
uses a RAM trust store seeded from the verified original trust records.
Target assembly consumes verified source, original user data and teardown
completion. Activation admission checks the assembled content and mode
inventory under current controller authority. The journal transition
authenticates the durable backup, and the controller checks it again before
displacing the original installation.
Combined assembly and admission failures retain the workspace for recovery.

#### M3-R3B persistent activation and interrupted-swap rollback

The dormant controller confirms the original-bound `activation-started`
journal through cached Recovery before creating a persistent target stage.
It checks the assembled inventory before swapping the installation and
again after the second rename. The controller retains the genuine original
archive, the displaced installation, and the RAM evidence.

Combined finalize can recover from either rename boundary using the
authenticated original archive. Independent Recovery needs only the
persistent transaction records and cached Recovery files. For activation
transactions, `reconciled` records verified original rollback. Retirement
removes the original controller's two exact forward slots before clearing
the maintenance marker, quiesce, and journal. Target runtime and Node
operations remain outside this milestone.

#### M3-R3C-1 authenticated local target runtime

The dormant `update_m3_runtime_target` runs target uninstall and install in
reinstall mode, restores the active-first MAC bytes to both locations, and
runs target `setupenable` followed by the original boot setting. It holds the
existing Heal lock and issues a private, single-use grant for each exact
child PID/start generation and command line. The grants bind the journal,
quiesce, owner and barriers to the activated target source inventory.
Reinstall admits its isolated tokenless hardware probe, leaves the trust
store in place (including an absent store), and revalidates the grant
during external projection work. Target setup restores mapped
quarantine rules with the existing local helper.

After the final boot command, the controller verifies the local projection,
hardware, hooks, cron, firewall, MAC copies and trust under the Heal lock.
`update_m3_target_runtime_ready` checks that this verified result still
belongs to the active installation and controller, with the runtime
exclusion, hardware record, MAC copies and trust intact. The maintenance
owner and barriers remain active after the Heal lock is released. The
journal remains at `activation-started`. The controller syncs the
`target-runtime.started` exclusion before any target operation. It blocks
combined Recovery even after an owner dies. This covers a firmware subprocess that outlives its parent
and keeps R3B from retiring evidence for effects it has yet to reconcile.

R3C-2 must prove worker quiescence and reconcile these effects before
permitting original rollback success.

- Retain the pre-uninstall ASP ownership, Merlin metadata, generated and
  effective menu plus bind state, and both MerVLAN public roots. A killed
  installer can leave a new occupied ASP slot, mismatched menu claims, a
  missing bind, or a partial public tree. The installer captures its own
  projection after uninstall, which cannot reconstruct those prior objects.
- Classify partial target hook blocks and scratch files, restore exact B0
  hooks and cron, and remove target-only quarantine and MAC Shield rules.
  R3B's additive quarantine path can skip repair when the original has no
  mapped pairs, leaving target rules that prevent verification.
- Verify independent original active and checkpoint MAC identities and
  persistent SSH trust after reconciliation. Classify and clean only
  transaction-owned installer, catalog, hook and MAC scratch objects.
  Retire the runtime exclusion only after verified original reconciliation.

#### M3-R3C-2 original Recovery after target runtime

The runtime fence now records the kernel boot ID and the original journal
binding before target commands run. Independent Recovery accepts a recorded
fence only after a manual reboot into a different kernel boot ID. It still
requires the genuine original archive, canonical owner, idle action, manager
and Heal barriers, and clear boot-shield and DHCP Hold state for runtime work.
An unresolved legacy fence without a boot ID remains blocked.

Activated original Recovery stamps the fence before mutating and uses the
existing original projection and boot lifecycle. The projection can allocate
a new ASP slot if another addon has claimed a number retained only in MerVLAN
metadata. The early reboot discards the interrupted volatile publication.
Atomic hook append protects the persistent scripts without recording another
copy. Recovery resets the MerVLAN quarantine chain and restores the original
mapping and MAC Shield state, including empty and disabled configurations.

After original runtime and persistent state verify, Recovery commits the
reconciled activation=1 journal, retires the replacement slots and marker,
then removes the runtime fence before quiesce and the journal. The compound
journal continues to fence ordinary mutation through terminal retries. An
interrupted Recovery with its current-boot fence still recorded needs another
manual reboot. Verify kernel boot ID generation and post-reboot firmware
startup exclusions on XT8. Production selectors remain disabled.

#### M3-R3D local target commit and retirement

The dormant controller admits finalization at
`update_m3_target_runtime_ready` under the existing maintenance owner and
action and Manager barriers, after Heal is released. It publishes the pinned
target reader to the existing Recovery cache before transitioning the
format-2 journal from `activation-started` to `target-committed`. The
transition flushes and reads back the same binding with activation set.
The cached Recovery executable accepts the exact B0 and target reader
identities. B0 still fences the new state, and the target reader keeps it
active until retirement.

An unchanged activation journal remains eligible for original Recovery. A
visible target commit whose flush was interrupted must be flushed and read
back before retirement can proceed. The committed journal authorizes removal
of the exact forward old slot, then the runtime fence, quiesce, and journal.
The forward staging slot and maintenance-recovery marker must already be
absent. The original archive and metadata remain available.

After the original controller exits, cached `recover.sh retire-target` can
resume under a new maintenance owner with the existing action, Manager, and
Heal exclusions. It verifies the two installed owner libraries by digest and
needs no Update RAM copy or archive extraction. Retirement runs no target
runtime or original restoration. The live controller can release workspace
preservation after durable journal absence. Its private executable and
evidence can be released after the controller exits.
