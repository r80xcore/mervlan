#!/usr/bin/env node
// GROUP=SETTINGS WEBUI NODES
// COLLISION=0
// Behavioral Save, Settings-modal presentation, and convergence contract.
// Runs production WebUI code from www/index.html in private VMs only.

import fs from 'node:fs';
import vm from 'node:vm';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const root = path.resolve(here, '../../..');
const source = fs.readFileSync(path.join(root, 'www/index.html'), 'utf8');
const loadingPolicyPath = 'settings/loading_actions.json';
const loadingPolicy = JSON.parse(fs.readFileSync(path.join(root, 'www', loadingPolicyPath), 'utf8'));
const convergencePath = 'tmp/results/settings_reconcile.json';

function fail(message) {
  console.error(`FAIL: ${message}`);
  process.exit(1);
}
function pass(message) { console.log(`PASS: ${message}`); }
let assertions = 0;
function expect(value, message) { assertions++; if (!value) fail(message); }
function equal(actual, expected, message) { expect(actual === expected, `${message}: expected ${expected}, got ${actual}`); }

function extractFunction(name) {
  const start = source.indexOf(`function ${name}(`);
  if (start < 0) fail(`production helper missing: ${name}`);
  const brace = source.indexOf(') {', start) + 2;
  let depth = 0;
  for (let i = brace; i < source.length; i++) {
    if (source[i] === '{') depth++;
    else if (source[i] === '}') {
      depth--;
      if (depth === 0) return source.slice(start, i + 1);
    }
  }
  fail(`production helper is unterminated: ${name}`);
}

const context = vm.createContext({
  console,
  Set,
  Number,
  String,
  Array,
  MAX_NODES: 10,
  sshTrustRegistryNeeds: [],
  CURRENT_SETTINGS_CACHE: {}
});
[
  'buildServiceSettingsTransaction',
  'serviceSettingsAutoSyncPrerequisites',
  'parseServiceConvergenceStatus',
  'validSettingsObligationId',
  'describeServiceConvergenceSettings',
  'describeServiceConvergence',
  'describeServiceSyncProgress',
  'describeServiceSaveResult',
  'unwrapVerifiedActionAcknowledgement',
  'normalizeSettingsSaveAcknowledgement'
].forEach(name => vm.runInContext(extractFunction(name), context));

const boot = { key: 'BOOT_ENABLED', desired: '1', definition: { kind: 'action', action: { order: 100 } } };
const nodeSetting = { key: 'DRY_RUN', desired: 'yes', definition: { kind: 'setting' } };
const localSetting = { key: 'HTML_CLIENT_REFRESH_MINUTES', desired: '15', definition: { kind: 'setting' } };
const tx = context.buildServiceSettingsTransaction([nodeSetting, localSetting, boot]);
equal(tx.length, 2, 'mixed Settings transaction remains two stages');
equal(tx[0].type, 'verified-action', 'Boot action precedes durable settings Save');
equal(tx[1].type, 'settings-save', 'ordinary settings are coalesced after actions');
equal(tx[1].changes.length, 2, 'ordinary Settings changes remain one scoped save');
pass('mixed Boot/node/local transaction is serialized without self-contention');

function verifiedWrapper(rawAck) {
  return {
    ok: rawAck.status === 'ok', status: rawAck.status, message: rawAck.message,
    warnings: rawAck.warnings || [], result: rawAck
  };
}

const pendingRawAck = {
  request_token: 't.settings-pending', action: 'save_vlanmgr', status: 'ok',
  message: 'Settings saved successfully; node settings synchronization is pending.', warnings: [],
  result: { local_saved: '1', node_sync: 'pending', node_sync_generation: '7' }
};
const pendingSave = context.normalizeSettingsSaveAcknowledgement(verifiedWrapper(pendingRawAck));
expect(pendingSave.ok, 'verified helper wrapper preserves an acknowledged pending Save');
equal(pendingSave.publicSettings, 'ok', 'normal Save publication state is preserved');
equal(pendingSave.nodeSyncStatus, 'pending', 'verified helper wrapper preserves pending node convergence');
equal(pendingSave.nodeSyncGeneration, 7, 'verified helper wrapper exposes the durable generation');

// Exercise the actual verified-helper -> Settings-normalizer boundary. The
// helper deliberately returns a wrapper whose `result` is the raw action ACK;
// this is the production shape that the prior fixture failed to model.
const helperContext = vm.createContext({
  AbortController: undefined,
  Date,
  Promise,
  String,
  Number,
  Object,
  encodeURIComponent,
  setTimeout(callback) { callback(); return 1; },
  clearTimeout() {},
  PATHS: { ACTION_RESULTS_DIR: '/token/', ACTION_RESULT: '/stable.json' }
});
vm.runInContext('async ' + extractFunction('waitForVerifiedActionResult'), helperContext);
['unwrapVerifiedActionAcknowledgement', 'validSettingsObligationId', 'normalizeSettingsSaveAcknowledgement']
  .forEach(name => vm.runInContext(extractFunction(name), helperContext));
const helperPaths = [];
helperContext.fetch = async path => {
  helperPaths.push(path);
  return { ok: true, json: async () => pendingRawAck };
};
const verifiedFromHelper = await helperContext.waitForVerifiedActionResult(
  pendingRawAck.request_token, pendingRawAck.action, { local_saved: '1' }, 1000
);
const normalizedFromHelper = helperContext.normalizeSettingsSaveAcknowledgement(verifiedFromHelper);
expect(verifiedFromHelper.ok, 'verified helper accepts the correlated pending Save acknowledgement');
expect(helperPaths.length === 1, 'verified helper reads the correlated acknowledgement once');
expect(normalizedFromHelper.ok, 'verified helper wrapper reaches the Settings Save normalizer successfully');
equal(normalizedFromHelper.nodeSyncStatus, 'pending', 'verified-helper composition preserves pending node convergence');
equal(normalizedFromHelper.nodeSyncGeneration, 7, 'verified-helper composition preserves the durable generation');
pass('real verified-helper acknowledgement shape reaches Settings convergence');

const busyCases = [
  {
    action: 'save_vlanmgr',
    expected: { local_saved: '1' },
    message: 'Another action is already running; try again after it finishes.'
  },
  {
    action: 'enableservice_vlanmgr',
    expected: { boot_enabled: '1' },
    message: 'Another action is already running; try again after it finishes.'
  },
  {
    action: 'hwprobe_vlanmgr',
    expected: {},
    message: ''
  }
];
for (const busyCase of busyCases) {
  const busyRawAck = {
    request_token: 't.busy.' + busyCase.action,
    action: busyCase.action,
    status: 'busy',
    message: busyCase.message,
    warnings: [],
    error_code: 'action-lock-busy',
    result: { lock: 'global', class: 'action-lock-busy' }
  };
  helperContext.fetch = async () => ({ ok: true, json: async () => busyRawAck });
  const busyVerified = await helperContext.waitForVerifiedActionResult(
    busyRawAck.request_token, busyRawAck.action, busyCase.expected, 1000
  );
  equal(busyVerified.ok, false, `${busyCase.action} busy result is not ok`);
  equal(busyVerified.status, 'busy', `${busyCase.action} preserves busy status`);
  expect(
    busyVerified.message.includes('Another action is already running'),
    `${busyCase.action} surfaces busy message instead of field-mismatch or completion fallback`
  );
  if (busyCase.action === 'save_vlanmgr') {
    const normalizedBusy = helperContext.normalizeSettingsSaveAcknowledgement(busyVerified);
    equal(normalizedBusy.ok, false, 'busy Save acknowledgement is rejected by Settings normalizer');
    equal(normalizedBusy.error, busyCase.message, 'busy Save normalizer preserves backend busy message');
    const resumedBusy = helperContext.normalizeSettingsSaveAcknowledgement({ status: 'busy', result: busyRawAck });
    equal(resumedBusy.ok, false, 'resumed busy Save acknowledgement is rejected');
    equal(resumedBusy.error, busyCase.message, 'resumed busy Save preserves raw acknowledgement message');
  }
}
pass('waitForVerifiedActionResult and Settings Save normalizer preserve correlated busy refusals');

const publicPartial = context.normalizeSettingsSaveAcknowledgement(verifiedWrapper({
  request_token: 't.public-partial', action: 'save_vlanmgr', status: 'partial', message: 'public copy unavailable', warnings: [],
  result: { local_saved: '1', public_settings: 'failed', node_sync: 'pending', node_sync_generation: '7' }
}));
expect(publicPartial.ok, 'public publication partial preserves authoritative MAIN save');
equal(publicPartial.publicSettings, 'failed', 'public failure remains distinct');
equal(publicPartial.nodeSyncStatus, 'pending', 'public failure does not become node failure');
equal(publicPartial.nodeSyncGeneration, 7, 'ack exposes only valid durable generation');
pass('structured public-save partial preserves durable node convergence');

const nodeFailure = context.normalizeSettingsSaveAcknowledgement(verifiedWrapper({
  request_token: 't.node-failure', action: 'save_vlanmgr', status: 'partial', message: 'node verification failed', warnings: [],
  result: { local_saved: '1', node_sync: 'failed', node_sync_generation: '8' }
}));
expect(nodeFailure.ok, 'authoritative MAIN save remains true when node convergence fails');
equal(nodeFailure.nodeSyncStatus, 'failed', 'authoritative node failure remains visible');
const localOnlyAck = context.normalizeSettingsSaveAcknowledgement(verifiedWrapper({
  request_token: 't.local-only', action: 'save_vlanmgr', status: 'ok', message: 'Settings saved.', warnings: [],
  result: { local_saved: '1', node_sync: 'skipped-local-only' }
}));
expect(localOnlyAck.ok && localOnlyAck.nodeSyncStatus === 'skipped-local-only', 'successful local-only Save remains a successful local Save');
const rejected = context.normalizeSettingsSaveAcknowledgement(verifiedWrapper({
  request_token: 't.no-main', action: 'save_vlanmgr', status: 'ok', message: 'save did not persist', warnings: [],
  result: { local_saved: '0' }
}));
expect(!rejected.ok, 'missing MAIN persistence is a real save failure');
expect(!context.normalizeSettingsSaveAcknowledgement(pendingRawAck).ok, 'raw acknowledgement is not accepted where the verified wrapper is required');
expect(!context.normalizeSettingsSaveAcknowledgement({ ok: true, status: 'ok', message: 'bad wrapper', result: { local_saved: '1' } }).ok,
  'malformed verified wrapper cannot impersonate an action payload');
expect(!context.normalizeSettingsSaveAcknowledgement({ ...verifiedWrapper(pendingRawAck), status: 'error' }).ok,
  'mismatched verified-wrapper and raw acknowledgement states cannot claim MAIN persistence');
pass('MAIN-save and node-failure semantics remain separate');

const obligationId = '123.12.321.1';
const otherId = '123.12.321.2';
const issuedSyncToken = 'auto.123.12.321.3';
const pending = { obligation_id: obligationId, obligationId, format: 1, active: true, generation: 7, status: 'pending', attempt: 0, next_epoch: 0, updated_epoch: 1 };
const running = { ...pending, status: 'running' };
const blocked = { ...pending, status: 'blocked' };
const retry = { ...pending, status: 'retry' };
const paused = { ...pending, status: 'paused' };
const verified = { ...pending, active: false, status: 'verified' };
equal(context.describeServiceConvergenceSettings(false).state, 'success', 'ordinary MAIN persistence remains green');
equal(context.describeServiceConvergenceSettings(true).state, 'warning', 'public publication failure remains a Settings warning');
expect(context.describeServiceConvergenceSettings(true).message.includes('publication'), 'public publication warning is explicit');
expect(context.describeServiceConvergence(null, 0).silent, 'modal reopen without an obligation keeps its ordinary loaded status');
expect(context.describeServiceConvergence(verified, 0).silent, 'old verified projection is not reused for an unrelated modal open');
equal(context.describeServiceConvergence(pending, obligationId).terminal, false, 'pending remains nonterminal');
expect(context.describeServiceConvergence(running, obligationId).message.includes('Synchronizing'), 'running is visible');
expect(context.describeServiceConvergence(blocked, obligationId).message.includes('trust'), 'trust block is visible');
expect(context.describeServiceConvergence(retry, obligationId).message.includes('retry'), 'retry is visible');
expect(context.describeServiceConvergence(paused, obligationId).message.includes('Disabled'), 'paused is visible');
equal(context.describeServiceConvergence(verified, obligationId).terminal, true, 'verified is terminal');
equal(context.describeServiceConvergence(pending, obligationId).state, 'info', 'pending is neutral information, not a warning');
equal(context.describeServiceConvergence(running, obligationId).state, 'info', 'running is neutral information, not a warning');
equal(context.describeServiceConvergence(verified, obligationId).state, 'success', 'verified is green terminal success');
equal(context.describeServiceConvergence(retry, obligationId).state, 'warning', 'retry remains a warning');
equal(context.describeServiceConvergence(blocked, obligationId).state, 'warning', 'trust block remains a warning');
equal(context.describeServiceConvergence(paused, obligationId).state, 'warning', 'paused convergence remains a warning');
expect(!context.describeServiceConvergence({ ...verified, obligationId: otherId }, obligationId).terminal,
  'a stale verified projection with the same numeric generation cannot verify this obligation');
expect(context.describeServiceConvergence({ ...verified, obligationId: '' }).silent,
  'legacy completion has no exact Save attribution');
const { obligationId: _, ...projectedPending } = pending;
equal(context.parseServiceConvergenceStatus({ ...projectedPending, settings_digest: 'secret' }), null, 'observer rejects an unexpected public field');
equal(context.parseServiceConvergenceStatus({ ...projectedPending, generation: 0 }), null, 'invalid generation is rejected');
equal(context.parseServiceConvergenceStatus({ ...projectedPending, status: 'bad' }), null, 'invalid status is rejected');
equal(context.parseServiceConvergenceStatus(projectedPending).obligationId, obligationId, 'opaque identity enters the parsed projection');
pass('identity-aware observer covers pending through verified safely');

const liveProgress = context.describeServiceSyncProgress({ state: 'running', message: 'Synchronizing NODE1…' });
expect(liveProgress && liveProgress.message === 'Synchronizing NODE1…', 'real loader progress is preserved for Settings display');
equal(liveProgress.state, 'info', 'real running loader progress is neutral information');
equal(context.describeServiceSyncProgress({ state: 'complete', message: 'Synchronization complete' }), null, 'loader completion cannot directly fabricate durable success');
equal(context.describeServiceSyncProgress({ state: 'failed', message: 'Synchronization failed' }), null, 'loader failure is left to durable reconciliation truth');
pass('loader progress is mirrored without becoming convergence authority');

function transactionRow() {
  const classes = new Set();
  const row = { mutations: 0, get message() { return fields['.svc-transaction-message'].textContent; } };
  const fields = Object.fromEntries(['label', 'message'].map(name => {
    let text = '';
    return [`.svc-transaction-${name}`, {
      get textContent() { return text; },
      set textContent(value) { row.mutations++; text = value; }
    }];
  }));
  row.querySelector = selector => fields[selector];
  row.classList = {
    contains: key => classes.has(key),
    add(...keys) { row.mutations++; keys.forEach(key => classes.add(key)); },
    remove(...keys) { row.mutations++; keys.forEach(key => classes.delete(key)); },
    toggle(key, enabled) { enabled ? this.add(key) : this.remove(key); }
  };
  return row;
}

const mainRow = transactionRow();
const syncRow = transactionRow();
const detailRow = transactionRow();
const modal = { style: { display: 'block' } };
const polls = [];
const responses = [];
const noop = () => {};
Object.assign(context, {
  document: { getElementById: id => ({
    serviceSettingsModal: modal, svcTransactionSettings: mainRow,
    svcTransactionAutoSync: syncRow, svcTransactionAutoSyncDetail: detailRow
  })[id] },
  window: { setTimeout: poll => polls.push(poll) },
  fetchServiceConvergenceStatus: () => new Promise(resolve => responses.push(resolve)),
  actionLocks: new Set(), appendCliText: noop, releaseModalCentering: noop,
  releaseAnchoredModal: noop, syncInfoLatchVisibility: noop, scheduleHostIframeResize: noop
});
vm.runInContext(source.slice(source.indexOf('let _svcSnapshot ='), source.indexOf('// Last successful status check result')), context);
[
  'setServiceTransactionRow', 'setServiceTransactionRows', 'setServiceTransactionStatus',
  'setServiceConvergenceStatus', 'stopServiceConvergenceObservation', 'observeServiceConvergence',
  'mirrorServiceAutoSyncProgress', 'closeServiceSettingsModal'
].forEach(name => vm.runInContext(extractFunction(name), context));

const settle = () => new Promise(resolve => setImmediate(resolve));
const respond = async status => {
  const { obligationId: _, ...raw } = status || {};
  responses.shift()(status ? context.parseServiceConvergenceStatus(raw) : null);
  await settle();
};
const nextPoll = () => polls.shift()();
const visible = row => row.classList.contains('is-visible');

context.observeServiceConvergence(obligationId, { publicFailure: true });
await respond(running);
const primary = syncRow.message;
const primaryMutations = syncRow.mutations;
const mainMutations = mainRow.mutations;
context.mirrorServiceAutoSyncProgress({ state: 'running', message: 'Synchronizing NODE1…' });
equal(syncRow.message, primary, 'loader progress never replaces the authoritative Auto-sync message');
expect(visible(detailRow) && detailRow.message === 'Synchronizing NODE1…', 'detail is visible below Auto-sync');
expect(/id="svcTransactionAutoSync"[\s\S]*?<\/div>\s*<div id="svcTransactionAutoSyncDetail" class="svc-transaction-row"/.test(source), 'HTML places the detail directly below Auto-sync with existing row styling');
nextPoll();
expect(visible(syncRow) && visible(detailRow) && syncRow.message === primary, 'in-flight poll preserves both rows');
await respond(running);
context.mirrorServiceAutoSyncProgress({ state: 'running', message: 'Synchronizing NODE2…' });
equal(detailRow.message, 'Synchronizing NODE2…', 'loader detail updates independently across observer responses');
const detailMutations = detailRow.mutations;
context.mirrorServiceAutoSyncProgress({ state: 'running', message: 'Synchronizing NODE2…' });
equal(detailRow.mutations, detailMutations, 'identical detail does not touch the DOM');
equal(syncRow.mutations, primaryMutations, 'unchanged primary text, visibility and activity classes are undisturbed');
equal(mainRow.mutations, mainMutations, 'unchanged MAIN row is undisturbed');
expect(mainRow.classList.contains('is-warning') && mainRow.message.includes('publication warning'), 'progress retains the MAIN publication warning');

for (const [status, message] of [[retry, 'retry'], [blocked, 'trust'], [paused, 'Disabled'], [null, 'Waiting']]) {
  nextPoll();
  await respond(status);
  expect(syncRow.classList.contains('is-warning') && syncRow.message.includes(message) && !visible(detailRow), `${message} supersedes obsolete detail`);
}
nextPoll();
await respond({ ...verified, obligation_id: otherId });
expect(!syncRow.classList.contains('is-success'), 'a reused generation cannot show verified for this Save');
nextPoll();
await respond(verified);
expect(syncRow.classList.contains('is-success') && !visible(detailRow) && mainRow.classList.contains('is-warning'),
  'exact convergence clears activity and preserves the MAIN publication warning');

context.observeServiceConvergence(obligationId);
context.closeServiceSettingsModal();
modal.style.display = 'block';
context.setServiceTransactionStatus('Settings loaded.');
context.observeServiceConvergence();
await respond(verified);
expect(mainRow.message === 'Settings loaded.' && !visible(syncRow), 'a closed modal poll cannot overwrite the reopened modal');
await respond(running);
nextPoll();
await respond(verified);
expect(syncRow.classList.contains('is-success'), 'modal reopening adopts an active obligation and verifies only that identity');
pass('Settings presentation keeps durable state and loader detail independent across polls and modal lifecycles');

const noNodes = context.serviceSettingsAutoSyncPrerequisites({ SSH_KEYS_INSTALLED: '1' });
expect(!noNodes.ready && noNodes.message.includes('No nodes'), 'no nodes preserves Auto-sync prerequisite');
const noKeys = context.serviceSettingsAutoSyncPrerequisites({ NODE1: '192.0.2.10' });
expect(!noKeys.ready && noKeys.message.includes('SSH keys'), 'missing keys preserve Auto-sync prerequisite');
const ready = context.serviceSettingsAutoSyncPrerequisites({ NODE1: '192.0.2.10', SSH_KEYS_INSTALLED: '1' });
expect(ready.ready, 'configured trusted node allows Auto-sync control');
pass('Auto-sync prerequisites survive modal control-state transitions');

const localOnly = context.describeServiceSaveResult({ nodeSyncStatus: 'skipped-local-only', publicSettings: 'ok' });
expect(!localOnly.observe && localOnly.message === 'Settings saved.', 'local-only save has no fabricated node stage');
const pausedSave = context.describeServiceSaveResult({ nodeSyncStatus: 'paused', obligationId, publicSettings: 'ok' });
expect(pausedSave.observe && pausedSave.obligationId === obligationId, 'paused durable generation is observed, not called verified');
pass('local-only and paused Save outcomes remain truthful');

expect(!source.includes("transactionWarnings.length ? transactionWarnings.join(' ') : 'Settings Saved!'"), 'modal no longer overwrites convergence state with generic success');
expect(source.includes('stopServiceConvergenceObservation();'), 'modal close stops only its observer');
expect(!source.includes('queueAutomaticNodeSettingsSync'), 'the ordinary browser accelerator has been removed');

const settingsMarkup = source.slice(source.indexOf('<div id="serviceSettingsModal"'),
  source.indexOf('<!-- ======== Development-only Developer Tools Modal'));
const categories = [
  ['Network behavior', ['svcToggleSTP', 'svcToggleENS']],
  ['Boot &amp; Heal', ['svcToggleBoot', 'svcBootRcTimeout', 'svcTogglePause', 'svcHealCronSelect']],
  ['Node synchronization', ['svcToggleAutoSync', 'svcNodeParallelismSelect']],
  ['WebUI', ['svcClientRefreshSelect']],
  ['Advanced &amp; diagnostics', ['svcToggleDryRun', 'svcToggleExperimental', 'svcTogglePersistentDebug']]
];
const sections = [...settingsMarkup.matchAll(/<h4 class="svc-settings-category">([^<]+)<\/h4>([\s\S]*?)(?=<h4|<!-- Service status)/g)];
equal(sections.length, categories.length, 'all visible categories are present');
const elements = { serviceSettingsModal: modal, svcSettingsApplyBtn: { disabled: true } };
const helpButtons = [];
for (const [index, [heading, ids]] of categories.entries()) {
  const [, actualHeading, section] = sections[index];
  equal(actualHeading, heading, 'category heading and order');
  const controls = [...section.matchAll(/<(input|select)\b[^>]*\bid="([^"]+)"[^>]*>/g)];
  equal(controls.map(control => control[2]).join(','), ids.join(','), `setting controls in ${heading}`);
  for (const [tag, type, id] of controls) {
    const expectedType = id.endsWith('Select') ? 'select' : id === 'svcBootRcTimeout' ? 'number' : 'checkbox';
    equal(type === 'select' ? type : tag.match(/type="([^"]+)"/)?.[1], expectedType, `${id} retains its input type`);
    expect(tag.includes('onchange="markSvcSettingsDirty()"'), `${id} retains the dirty-state handler`);
    elements[id] = { dataset: {} };
  }
  const help = [...section.matchAll(/<button type="button" class="svc-help-icon" aria-label="Help for [^"]+"\s+aria-expanded="false"\s+aria-controls="([^"]+)"\s+onclick="setServiceSettingsHelp\(this\)">/g)];
  equal(help.map(button => button[1]).join(','), ids.map(id => id + 'Help').join(','), `accessible help buttons in ${heading}`);
  for (const [, id] of help) {
    expect(section.includes(`id="${id}" hidden>`), `${id} is collapsed in the initial markup`);
    elements[id] = { hidden: true };
    const attributes = { 'aria-controls': id, 'aria-expanded': 'false' };
    helpButtons.push({
      getAttribute: name => attributes[name],
      setAttribute: (name, value) => { attributes[name] = value; }
    });
  }
}
expect(/id="svcNodeParallelismSelect"[\s\S]*?<option value="1">1<\/option>\s+<option value="2">2<\/option>\s+<option value="3">3<\/option>\s+<option value="4">4<\/option>\s+<option value="5">5<\/option>\s*<\/select>/.test(settingsMarkup), 'parallelism options are unchanged');
expect(/id="svcClientRefreshSelect"[\s\S]*?<option value="0">OFF<\/option>\s+<option value="5">5m<\/option>\s+<option value="10">10m<\/option>\s+<option value="15">15m<\/option>\s+<option value="30">30m<\/option>\s+<option value="60">60m<\/option>\s*<\/select>/.test(settingsMarkup), 'client refresh options are unchanged');
const healSelect = settingsMarkup.match(/id="svcHealCronSelect"[^>]*>([\s\S]*?)<\/select>/)[1];
equal([...healSelect.matchAll(/<option value="(\d+)">/g)].map(option => option[1]).join(','), '5,10,15,30,45,60', 'Heal interval choices');
expect(settingsMarkup.includes('type="number" min="0" max="120" step="1"'), 'boot timeout bounds and step are unchanged');
expect(settingsMarkup.includes('(Recommended)'), 'auto-sync retains its Recommended indicator');
expect(/id="svcSettingsHelpAll"\s+onclick="setServiceSettingsHelp\(\)">Show all\s+help<\/button>\s+<button class="modal__close"/.test(settingsMarkup), 'global help is in the header beside Close');
expect(/id="svcToggleAutoSyncHelp" hidden>[\s\S]*?<\/span>\s+<span [^>]+id="svcToggleAutoSyncHint" role="status" hidden>/.test(settingsMarkup), 'warning is a sibling of the static auto-sync help');
expect(/class="svc-settings-action-pair">\s+<button [^>]+id="svcSettingsApplyBtn"[\s\S]*?<button [^>]+id="svcSettingsCancelBtn"[\s\S]*?<\/div>\s+<div id="developmentSettingsSection" style="display:none;" aria-hidden="true">\s+<button type="button" class="button_gen" id="developerToolsBtn" onclick="showDeveloperToolsModal\(\)"\s+aria-label="Developer Tools" title="Developer Tools"/.test(settingsMarkup), 'dev gear is hidden initially and outside the centered action pair');

const globalHelp = elements.svcSettingsHelpAll = { textContent: 'Show all help' };
const warning = elements.svcToggleAutoSyncHint = { hidden: true, textContent: '' };
const gear = elements.developmentSettingsSection = { style: { display: 'none' }, setAttribute(name, value) { this[name] = value; } };
const autoSync = elements.svcToggleAutoSync;
const devModal = elements.developerToolsModal = { style: { display: 'none' } };
const readySettings = { NODE1: '192.0.2.10', SSH_KEYS_INSTALLED: '1' };
let version = '0.53.29';
let settingsRequests = 0;
Object.assign(context, {
  document: { getElementById: id => elements[id] },
  CURRENT_SETTINGS_CACHE: readySettings,
  ensureConfigViewForModal: noop, anchorModalToForm: noop, observeServiceConvergence: noop,
  captureMainPageDraftSnapshot: noop, restoreMainPageDraftToCache: noop, refreshMainSaveNeededState: noop,
  loadSettings: async () => { settingsRequests++; return true; },
  getIndexHtmlVersion: () => version,
  setDeveloperToolsModalVisible: visible => { devModal.style.display = visible ? 'flex' : 'none'; },
  updateDeveloperSelftestCommand: noop, refreshDeveloperSnapshot: noop
});
modal.querySelectorAll = selector => selector === '.svc-help-icon' ? helpButtons : [];
modal.style.display = 'none';
vm.runInContext(source.slice(source.indexOf('const SERVICE_SETTINGS_DEFINITIONS ='), source.indexOf('let _svcSnapshot =')), context);
vm.runInContext(source.match(/const HEAL_CRON_MINUTES_OPTIONS = .*?;/)[0], context);
vm.runInContext('let _svcLastStatusData = null, _developerToolsOperation = null, _developerToolsSettingsDraft = null;', context);
[
  'getServiceSettingValue', 'writeServiceSettingControl', 'syncServiceSettingsControls',
  'readServiceSettingsControls', 'captureServiceSettingsSnapshot', 'calculateServiceSettingsChanges',
  'normalizeHealCronMinutes', 'validateServiceSettings', 'buildServiceSettingsPayloadForMerlin',
  'markSvcSettingsDirty', 'setServiceSettingsBusy', 'setServiceSettingsLoadState', 'setServiceSettingsHelp',
  'isDeveloperToolsBuild', 'updateDeveloperToolsVisibility', 'captureDeveloperSettingsDraft',
  'restoreDeveloperSettingsDraft', 'showDeveloperToolsModal', 'closeDeveloperToolsModal', 'backToSettingsFromDeveloperTools'
].forEach(name => vm.runInContext(extractFunction(name), context));
vm.runInContext('async ' + extractFunction('showServiceSettingsModal'), context);

function expectHelp(indices, label, message) {
  expect(helpButtons.every((button, index) => {
    const shown = indices.includes(index);
    return elements[button.getAttribute('aria-controls')].hidden === !shown &&
      button.getAttribute('aria-expanded') === String(shown);
  }), message);
  equal(globalHelp.textContent, label, 'global action matches individual visibility');
}
const allHelp = helpButtons.map((_, index) => index);
const opening = context.showServiceSettingsModal();
expectHelp([], 'Show all help', 'fresh open begins collapsed during the load');
context.setServiceSettingsHelp(helpButtons[0]);
await Promise.all([opening, context.showServiceSettingsModal()]);
equal(settingsRequests, 1, 'repeated open during loading stays single-flight');
expectHelp([0], 'Show all help', 'repeated open and load completion preserve expanded help');
context.setServiceSettingsHelp(helpButtons[1]);
expectHelp([0, 1], 'Show all help', 'multiple individual explanations remain open');
context.setServiceSettingsHelp(helpButtons[0]);
expectHelp([1], 'Show all help', 'an individual explanation collapses independently');
await context.showServiceSettingsModal();
expectHelp([1], 'Show all help', 'repeating open after loading preserves help');
context.setServiceSettingsHelp();
expectHelp(allHelp, 'Hide all help', 'global Show all expands every explanation from a mixed state');
context.setServiceSettingsHelp(helpButtons[0]);
expectHelp(allHelp.slice(1), 'Show all help', 'collapsing one from all-expanded restores Show all');
context.setServiceSettingsHelp(helpButtons[0]);
expectHelp(allHelp, 'Hide all help', 'individually expanding the last item restores Hide all');
context.setServiceSettingsHelp();
expectHelp([], 'Show all help', 'global Hide all collapses every explanation');
context.markSvcSettingsDirty();
expect(elements.svcSettingsApplyBtn.disabled, 'help interactions leave Apply clean and controls equal to the saved snapshot');

equal(elements.svcClientRefreshSelect.value, '0', 'missing client refresh interval renders OFF');
context.syncServiceSettingsControls({ ...readySettings, HTML_CLIENT_REFRESH_MINUTES: '30' });
equal(context.readServiceSettingsControls().HTML_CLIENT_REFRESH_MINUTES, '30', 'saved client refresh interval survives Settings rendering');
context.syncServiceSettingsControls(readySettings);

equal(elements.svcHealCronSelect.value, '5', 'missing Heal interval renders the default');
elements.svcHealCronSelect.value = '45';
const healBefore = context.captureServiceSettingsSnapshot(readySettings);
const healAfter = context.readServiceSettingsControls();
equal(context.validateServiceSettings(healAfter).length, 0, 'selected Heal interval is valid');
const healChanges = context.calculateServiceSettingsChanges(healBefore, healAfter);
const [healStage] = context.buildServiceSettingsTransaction(healChanges);
equal(healStage.type, 'settings-save', 'Heal interval uses scoped Save');
const healPayload = context.buildServiceSettingsPayloadForMerlin(healStage.changes);
equal(JSON.stringify(healPayload), '{"vlanmgr_SAVE_SCOPE":"normal","vlanmgr_HEAL_CRON_MINUTES":"45"}', 'scoped Heal payload');
expect(context.validateServiceSettings({ ...healAfter, HEAL_CRON_MINUTES: '045' }).length > 0, 'noncanonical interval rejected');
context.syncServiceSettingsControls(readySettings);

const conversion = vm.createContext({
  MAX_NODES: 0, HW_SETTINGS: { MAX_ETH_PORTS: 0 }, CURRENT_LAN_TARGET: 'MAIN',
  CURRENT_SETTINGS_SHAPE: 'sectioned', CURRENT_SETTINGS_STRUCTURED: {},
  effectiveMaxSsids: () => 0, effectiveMaxSsidCap: () => 0, nodeTokens: () => [],
  requireAuthoritativeSettings: () => true, syncLanFieldsToCache: noop,
  document: { getElementById: () => ({ value: '' }) }
});
vm.runInContext(source.match(/const HEAL_CRON_MINUTES_OPTIONS = .*?;/)[0], conversion);
[
  'ensurePlainObject', 'stringOrDefault', 'normalizeHealCronMinutes', 'flattenStructuredSettingsPayload',
  'cloneStructuredSettingsPayload', 'expandFlatSettingsToStructured', 'formToSettingsJSON',
  'buildNormalSettingsPayloadForMerlin', 'extractManagedKeys', 'extractManagedKeysForScope'
].forEach(name => vm.runInContext(extractFunction(name), conversion));
vm.runInContext(source.match(/const CLIENTS_AUTO_REFRESH_DEFAULT_MINUTES =[\s\S]*?const CLIENTS_AUTO_REFRESH_MINUTES_MAX = .*?;/)[0], conversion);
['clientAutoRefreshCooldownMs', 'canAutoRefreshClients'].forEach(name => vm.runInContext(extractFunction(name), conversion));
for (const [settings, interval] of [
  [{ General: {} }, '0'],
  [{ General: {}, HTML_CLIENT_REFRESH_MINUTES: '30' }, '30'],
  [{ General: { HTML_CLIENT_REFRESH_MINUTES: '0' }, HTML_CLIENT_REFRESH_MINUTES: '30' }, '0']
]) {
  conversion.CURRENT_SETTINGS_CACHE = conversion.flattenStructuredSettingsPayload(settings);
  equal(conversion.CURRENT_SETTINGS_CACHE.HTML_CLIENT_REFRESH_MINUTES, interval, 'client refresh flattens with the saved interval or OFF');
  equal(conversion.buildNormalSettingsPayloadForMerlin().vlanmgr_HTML_CLIENT_REFRESH_MINUTES, interval, 'normal Save keeps the client refresh interval');
  equal(JSON.parse(conversion.formToSettingsJSON()).General.HTML_CLIENT_REFRESH_MINUTES, interval, 'form JSON keeps the client refresh interval');
}
conversion.CURRENT_SETTINGS_CACHE = {};
equal(conversion.canAutoRefreshClients(null), false, 'missing refresh setting suppresses page-load collection');
conversion.CURRENT_SETTINGS_CACHE.HTML_CLIENT_REFRESH_MINUTES = '30';
equal(conversion.clientAutoRefreshCooldownMs(), 30 * 60 * 1000, 'saved interval enables the existing cooldown');
pass('Client refresh defaults to OFF and preserves saved intervals');

const healFlat = conversion.flattenStructuredSettingsPayload({ General: { HEAL_CRON_MINUTES: '30' } });
equal(healFlat.HEAL_CRON_MINUTES, '30', 'structured interval flattens');
equal(conversion.flattenStructuredSettingsPayload({ General: { HEAL_CRON_MINUTES: 30 } }).HEAL_CRON_MINUTES, '5', 'numeric JSON is invalid');
conversion.CURRENT_SETTINGS_CACHE = { HEAL_CRON_MINUTES: healFlat.HEAL_CRON_MINUTES };
equal(JSON.parse(conversion.formToSettingsJSON()).General.HEAL_CRON_MINUTES, '30', 'form JSON preserves the shared interval');
equal(conversion.buildNormalSettingsPayloadForMerlin().vlanmgr_HEAL_CRON_MINUTES, '30', 'normal Save sends the shared interval');
equal(conversion.extractManagedKeys(conversion.CURRENT_SETTINGS_CACHE).HEAL_CRON_MINUTES, '30', 'interval is managed');
for (const scope of ['normal', 'service']) {
  equal(conversion.extractManagedKeysForScope(conversion.CURRENT_SETTINGS_CACHE, scope).HEAL_CRON_MINUTES, '30', `interval is managed in ${scope}`);
}
pass('Periodic Heal control, scoped Save, and structured payload preserve the interval');

for (const [settings, trust, message] of [
  [{}, [], 'No nodes are configured'],
  [{ NODE1: '192.0.2.10' }, [], 'SSH keys are not installed'],
  [readySettings, ['NODE1'], 'Configured node host keys are not verified']
]) {
  context.sshTrustRegistryNeeds = trust;
  context.syncServiceSettingsControls({ ...settings, AUTO_SYNC_SETTINGS: '1' });
  expect(!warning.hidden && warning.textContent.includes(message), `collapsed help leaves warning visible: ${message}`);
  expect(autoSync.disabled && !autoSync.checked, 'prerequisites still disable and uncheck auto-sync');
  equal(context.readServiceSettingsControls().AUTO_SYNC_SETTINGS, '1', 'disabled auto-sync preserves the saved value');
  context.setServiceSettingsHelp();
  expect(!warning.hidden && warning.textContent.includes(message), 'global expand leaves the warning visible');
  context.setServiceSettingsHelp();
  expect(!warning.hidden && elements.svcToggleAutoSyncHelp.hidden, 'global collapse keeps the warning visible');
}
context.sshTrustRegistryNeeds = [];
context.setServiceSettingsHelp(helpButtons[0]);
context.syncServiceSettingsControls(readySettings);
expect(warning.hidden && !warning.textContent && !autoSync.disabled && autoSync.checked, 'ready prerequisites clear the warning and restore auto-sync');
expectHelp([0], 'Show all help', 'a prerequisite refresh preserves individual help');
context.closeServiceSettingsModal();
await context.showServiceSettingsModal();
expectHelp([], 'Show all help', 'closing and reopening restores the compact default');

for (const stable of ['0.53.29', '0.53.29-dev-extra', '0.53.29-DEV', '']) {
  version = stable;
  equal(context.showDeveloperToolsModal(), false, `Developer Tools rejects "${stable}"`);
  expect(gear.style.display === 'none' && gear['aria-hidden'] === 'true' && devModal.style.display === 'none', 'stable builds fully hide the gear');
}
version = '0.53.29-dev';
expect(context.updateDeveloperToolsVisibility() && gear.style.display === '' && gear['aria-hidden'] === 'false', 'exact -dev suffix reveals the gear');
elements.svcToggleSTP.checked = true;
context.markSvcSettingsDirty();
context.setServiceSettingsHelp();
expect(!elements.svcSettingsApplyBtn.disabled, 'help leaves an already-dirty draft eligible to Apply');
expect(context.showDeveloperToolsModal() && devModal.style.display === 'flex' && modal.style.display === 'none', 'gear action opens Developer Tools from Settings');
expect(context.backToSettingsFromDeveloperTools(), 'Developer Tools can return to Settings');
await settle();
expect(elements.svcToggleSTP.checked && !elements.svcSettingsApplyBtn.disabled, 'Developer Tools Back restores unsaved Settings');
expectHelp([], 'Show all help', 'returning from Developer Tools starts a fresh help session');
pass('compact help, independent warnings and the Developer Tools gear preserve Settings behavior');

// Exercise the real Save, settings reload, queue, and loader together. The
// fixture controls DOM writes, transport, progress files, and timers independently.
async function saveBrowser({ storage = new Map(), reload = true } = {}) {
  const timers = new Map();
  const pageShowListeners = [];
  const elements = new Map();
  const requests = [];
  const records = new Map();
  const panelWrites = [];
  const compactWrites = [];
  const logs = [];
  const tasks = [];
  const reloadEvents = [];
  const b = { requests, storage, records, panelWrites, compactWrites, logs, tasks, reloadEvents,
    now: Date.now(), trigger: () => true };
  let timerId = 0;
  const schedule = (callback, delay, repeat = false) => {
    timers.set(++timerId, { callback, delay, repeat });
    return timerId;
  };
  function element(id) {
    if (!elements.has(id)) {
      const classes = new Set();
      const attributes = new Map();
      elements.set(id, {
        style: {}, dataset: {}, addEventListener: noop,
        classList: {
          add: name => classes.add(name), remove: name => classes.delete(name),
          contains: name => classes.has(name),
          toggle(name, on) { on ? classes.add(name) : classes.delete(name); }
        },
        setAttribute(name, value) {
          attributes.set(name, value);
          if (id === 'mervlanLoadingBackdrop' && name === 'aria-hidden') panelWrites.push(value);
        },
        getAttribute: name => attributes.get(name) ?? null,
        removeAttribute: name => attributes.delete(name),
        closest: () => null
      });
    }
    return elements.get(id);
  }
  const parent = {
    MVM_save: noop,
    MVM_saveAsync(_payload, opts) {
      requests.push({ action: 'save_vlanmgr', token: opts.progressToken });
      return new Promise(() => {}); // Save must advance on its ACK, even with no iframe load.
    },
    MVM_triggerAsync(action, opts) {
      if (action === 'syncsettings_vlanmgr') reloadEvents.push('sync');
      requests.push({ action, token: opts.progressToken });
      return b.trigger();
    },
    MVM_triggerVerified(action, token, payload) {
      requests.push({ action, token, resumeId: payload.vlanmgr_sshtrust_resume_id });
      return true;
    }
  };
  const ctx = vm.createContext({
    window: {
      parent, setTimeout: schedule,
      addEventListener(event, listener) {
        if (event === 'pageshow') pageShowListeners.push(listener);
      },
      setInterval: (fn, delay) => schedule(fn, delay, true),
      sessionStorage: { getItem: key => storage.get(key), setItem: (key, value) => storage.set(key, value),
        removeItem: key => storage.delete(key) }
    },
    document: { getElementById: element, querySelector: () => null, addEventListener: noop },
    HTMLElement: class {}, Date: class extends Date { static now() { return b.now; } },
    fetch: async url => {
      const requestPath = url.split('?')[0];
      if (requestPath === loadingPolicyPath) return { ok: true, json: async () => loadingPolicy };
      if (requestPath === 'settings.json') {
        reloadEvents.push('fetch');
        b.beforeReload?.();
        const response = { ok: reload, status: reload ? 200 : 503, text: async () => '{}' };
        return b.reloadResponse ? b.reloadResponse(response) : response;
      }
      const record = await (requestPath === convergencePath && b.fetchConvergence
        ? b.fetchConvergence()
        : records.get(requestPath));
      return { ok: !!record, json: async () => record };
    },
    setTimeout: schedule, clearTimeout: id => timers.delete(id), clearInterval: id => timers.delete(id),
    PATHS: { SETTINGS: 'settings.json', ACTION_RESULTS_DIR: 'tmp/results/actions/', ACTION_RESULT: 'tmp/results/action_result.json',
      SETTINGS_RECONCILE_STATUS: convergencePath },
    lastLogText: '', _svcSettingsLoadSequence: 0, _svcConvergenceObservation: null,
    appendCliText: message => logs.push(message),
    stopPolling: noop, startPolling: noop, requireAuthoritativeSettings: () => true,
    firstInvalidNodeIpDraft: () => 0, validateAllWanNativeSettings: () => ({ ok: true }),
    formToSettingsJSON: () => '{}', fetchSettingsObjNoStore: () => null,
    buildNormalSettingsPayloadForMerlin: () => ({}), MERLIN_SAVE_PAYLOAD_LIMIT: 8192,
    normalizeToFlatSettings: obj => obj, extractManagedKeysForScope: obj => obj,
    waitForSettingsToMatch: () => true,
    SETTINGS_AUTHORITY_GENERATION: 0, CURRENT_SETTINGS_CACHE: null, HW_SETTINGS: {},
    beginSettingsAuthorityLoad: () => ++ctx.SETTINGS_AUTHORITY_GENERATION,
    invalidateSettingsAuthority: () => { ctx.SETTINGS_AUTHORITY_GENERATION++; },
    clearFields: () => { reloadEvents.push('clear'); ctx.invalidateSettingsAuthority(); },
    isStructuredSettingsPayload: () => false,
    commitSettingsAuthority(generation, flat) {
      if (generation !== ctx.SETTINGS_AUTHORITY_GENERATION) return false;
      ctx.CURRENT_SETTINGS_CACHE = flat;
      reloadEvents.push('commit');
      return true;
    },
    updatePersistedSettingsBaseline: noop, updateNodeButtonsFromSettings: noop,
    refreshHwSettingsFromCache: () => false, ensureTablesReady: noop, updateLanPortLabels: noop,
    CURRENT_LAN_TARGET: 'MAIN', updatePauseIndicator: noop,
    fillFormFromSettings: () => reloadEvents.push('fill'),
    syncInfoLatchVisibility: () => compactWrites.push(element('mervlanLoadingMini').dataset.state),
    checkForConfiguredNodes: () => 'configured', prepareAdvancedOverrideLoadingLayer: noop,
    mirrorServiceAutoSyncProgress: noop, _svcConvergenceObservation: null,
    trustNodeForDisplay: node => node, renderSshTrustDecisionNodes: noop,
    updateSshTrustDecisionButtonState: noop, startSshTrustCountdown: noop,
    showSshTrustModalElement: () => { b.trustOpened = !b.panelOpen(); }
  });
  vm.runInContext(source.match(/^ +const SETTINGS_STATUS_(?:FADE_IN|FADE_OUT|LOADING_MIN)_MS = .*;$/gm).join('\n'), ctx);
  vm.runInContext(source.slice(source.indexOf('const actionLocks = new Map()'), source.indexOf('function triggerAction(')), ctx);
  // Reproduce a live page that has already loaded the policy after an earlier action.
  await vm.runInContext('loadMerVLANLoadingConfig()', ctx);
  for (const name of ['createActionRequestToken', 'submitCorrelatedSettingsSave', 'unwrapVerifiedActionAcknowledgement',
    'normalizeSettingsSaveAcknowledgement', 'sshTrustPendingIdIsValid', 'openSshTrustDecision', 'submitSshTrustResume',
    'parseServiceConvergenceStatus', 'validSettingsObligationId', 'describeServiceConvergence']) {
    vm.runInContext(extractFunction(name), ctx);
  }
  for (const name of ['settleCorrelatedTransport', 'waitForVerifiedActionResult', 'autoSyncAdvancedOverrideNodes',
    'uploadSettingsAndSave', 'loadSettings', 'fetchServiceConvergenceStatus']) {
    vm.runInContext('async ' + extractFunction(name), ctx);
  }
  const loading = ctx.window.MerVLANLoading;
  const start = loading.start;
  loading.start = (...args) => {
    const task = start(...args);
    if (task) tasks.push(task);
    return task;
  };
  const observeSavedSync = loading.observeSavedSync;
  loading.observeSavedSync = (...args) => {
    const task = observeSavedSync(...args);
    if (task) tasks.push(task);
    return task;
  };
  const phase = id => element('mervlanLoading' + id).textContent;
  return Object.assign(b, {
    ctx, loading, phase, lock: action => vm.runInContext('actionLocks', ctx).has(action),
    progressAnimated: () => element('mervlanLoadingProgress').classList.contains('is-indeterminate'),
    run: code => vm.runInContext(code, ctx),
    panelOpen: () => element('mervlanLoadingBackdrop').getAttribute('aria-hidden') === 'false',
    async pageShow() {
      pageShowListeners.forEach(listener => listener());
      await settle();
    },
    timeouts: delay => [...timers.values()].filter(timer => !timer.repeat && timer.delay === delay).map(timer => timer.callback),
    async fire(delay, repeat = false) {
      const [id, timer] = [...timers].find(([, timer]) => timer.delay === delay && timer.repeat === repeat);
      if (!repeat) timers.delete(id);
      timer.callback();
      await settle();
    },
    ack(action, token, status, message, result = {}, error_code) {
      records.set('tmp/results/actions/' + token + '.json', { action, request_token: token, status, message, result, error_code });
    },
    progress(action, token, state, message, percent, notice = '') {
      records.set('tmp/progress/' + token + '.json', { action, token, state, message, percent, notice, mode: 'determinate' });
    },
    async beginSave() {
      const result = ctx.uploadSettingsAndSave();
      await settle();
      await b.fire(300);
      equal(requests.length, 1, 'Sync waits for the Save acknowledgement');
      return { result };
    },
    async acknowledgeSave(nodeSync = 'pending', { status = 'ok', publicFailure = false, generation = '7' } = {}) {
      const { result } = await b.beginSave();
      b.ack('save_vlanmgr', requests[0].token, status, publicFailure ? 'Public settings publication failed' : 'Save result',
        { local_saved: status === 'error' ? '0' : '1', node_sync: nodeSync, node_sync_generation: generation,
          public_settings: publicFailure ? 'failed' : 'ok',
          ...(status !== 'error' && nodeSync === 'pending' ? { obligation_id: obligationId, sync_token: issuedSyncToken } : {}) });
      await b.fire(750);
      return { result };
    },
    async save(...args) {
      const { result } = await b.acknowledgeSave(...args);
      if (b.timeouts(650).length) await b.fire(650);
      return result;
    }
  });
}

const syncAction = 'syncsettings_vlanmgr';
const storageKey = 'mervlan.loading.resume.v1';
const main = await saveBrowser();
const previous = main.loading.start('hwprobe_vlanmgr', 'Previous action', { progressBacked: false });
previous.complete('Previous action complete');
const [staleClose] = main.timeouts(450);
const [staleIdle] = main.timeouts(5000);
main.loading.close();
main.panelWrites.length = 0;
main.compactWrites.length = 0;
let finishMainReload;
main.reloadResponse = response => new Promise(resolve => { finishMainReload = () => resolve(response); });
const { result: mainSave } = await main.acknowledgeSave();
equal(main.reloadEvents.join(','), 'clear,fetch', 'verified Save clears the form before fetching authoritative settings');
equal(main.requests.length, 1, 'ordinary Save is the only browser submission');
expect(main.loading.active.token === issuedSyncToken, 'the observer attaches before authoritative reload completes');
finishMainReload();
await settle();
equal(main.timeouts(650).length, 1, 'authoritative reload retains the normal presentation hold');
await main.fire(650);
const mainSaved = await mainSave;
equal(main.reloadEvents.join(','), 'clear,fetch,commit,fill', 'the authoritative reload still clears, commits, and fills in order');
expect(main.panelOpen() && !main.panelWrites.includes('true'), 'verified Save keeps the panel open throughout the Sync handoff');
expect(!main.compactWrites.includes('completed') && main.timeouts(450).length === 1,
  'Save does not publish compact completion or schedule a new close during handoff');
const [, saveTask, syncTask] = main.tasks;
const syncToken = syncTask.token;
expect(mainSaved.ok && mainSaved.obligationId === obligationId && mainSaved.nodeSyncStatus === 'pending',
  'MAIN persistence and the independently queued obligation are recorded');
equal(main.loading.active.token, syncToken, 'the active loader belongs to Sync');
expect(syncToken === issuedSyncToken && syncToken !== main.requests[0].token && saveTask.token === main.requests[0].token,
  'the Save receipt and observed Sync use distinct correlation tokens');
expect(!main.lock(syncAction) && main.lock('save'), 'read-only observation holds no browser Sync lock');
equal((await saveTask.completion).action, 'save_vlanmgr', 'the retired Save resolves its own terminal result');
expect(!saveTask.complete('Late Save') && !saveTask.fail('Late Save') && !saveTask.phase('Late Save', 100),
  'retired Save callbacks cannot affect Sync');
main.loading.transportComplete(saveTask.token);
main.loading.transportComplete(main.requests[0].token);
staleClose();
staleIdle();
expect(main.panelOpen() && main.loading.active.token === syncToken && main.compactWrites.at(-1) === 'running',
  'stale terminal timers and transport callbacks leave Sync visible and running');
equal(JSON.parse(main.storage.get(storageKey)).token, syncToken, 'Sync replaces the Save token in reload storage');
expect(main.phase('Percent') === '—' && main.progressAnimated(), 'queued Sync starts indeterminate');
main.progress(syncAction, syncToken, 'running', 'Verifying NODE1 settings', 61);
await main.fire(1000, true);
expect(main.phase('Phase') === 'Verifying NODE1 settings' && main.phase('Percent') === '61%', 'live Sync uses backend phase and percentage');

const pendingSavePage = await saveBrowser();
pendingSavePage.ctx.buildNormalSettingsPayloadForMerlin = () => ({ AUTO_SYNC_SETTINGS: '1' });
await pendingSavePage.beginSave();
const persistedSaveToken = pendingSavePage.requests[0].token;
const savedAction = JSON.parse(pendingSavePage.storage.get(storageKey) ?? 'null');
expect(savedAction?.action === 'save_vlanmgr' && savedAction.token === persistedSaveToken,
  'initial Save persists the backend request token before its acknowledgement under the production policy');
equal(Object.keys(savedAction).sort().join(','), 'action,deadline_at,label,mode,notice,started_at,token,version',
  'initial Save stores observation metadata only');
const beforeReceiptReload = await saveBrowser({ storage: pendingSavePage.storage });
await beforeReceiptReload.pageShow();
expect(beforeReceiptReload.panelOpen() && beforeReceiptReload.loading.active?.token === persistedSaveToken &&
  beforeReceiptReload.loading.active.state === 'running' && !beforeReceiptReload.requests.length,
  'pageshow reopens the initial Save panel while the acknowledgement is absent');

const pendingReceipt = {
  local_saved: '1', public_settings: 'failed', node_sync: 'pending', obligation_id: obligationId,
  sync_token: issuedSyncToken, save_scope: 'normal'
};
beforeReceiptReload.ack(syncAction, persistedSaveToken, 'partial', 'Wrong action', pendingReceipt);
await beforeReceiptReload.fire(1000, true);
expect(beforeReceiptReload.loading.active?.token === persistedSaveToken && !beforeReceiptReload.loading.active.terminal,
  'a same-token result for another action cannot settle recovered Save');
beforeReceiptReload.ack('save_vlanmgr', persistedSaveToken, 'partial', 'Public settings publication failed', pendingReceipt);
await beforeReceiptReload.fire(1000, true);
const chainedAction = JSON.parse(beforeReceiptReload.storage.get(storageKey));
expect(beforeReceiptReload.panelOpen() && beforeReceiptReload.loading.active?.action === syncAction &&
  chainedAction.token === issuedSyncToken && chainedAction.obligationId === obligationId,
  'recovered Save adopts and persists the backend-issued Sync token and obligation');
const recoveredWarning = beforeReceiptReload.phase('Notice');
equal(recoveredWarning, 'Settings saved on MAIN. Public WebUI publication failed.',
  'recovered Save retains verified MAIN persistence and the publication warning');
beforeReceiptReload.progress(syncAction, issuedSyncToken, 'running', 'Verifying NODE1 settings', 61, 'Backend progress notice');
await beforeReceiptReload.fire(1000, true);
expect(beforeReceiptReload.phase('Percent') === '61%' && beforeReceiptReload.phase('Notice') === recoveredWarning,
  'recovered Save-to-Sync handoff displays backend progress and preserves the MAIN warning');
beforeReceiptReload.ack(syncAction, issuedSyncToken, 'ok', 'Settings transfer verified.', {
  sync_outcome: 'verified', verified_generation: 7, obligation_id: obligationId
});
await beforeReceiptReload.fire(1000, true);
expect(beforeReceiptReload.loading.active?.state === 'complete' &&
  beforeReceiptReload.phase('Phase').includes('The saved settings generation was verified.') &&
  !beforeReceiptReload.storage.has(storageKey) && !beforeReceiptReload.requests.length &&
  pendingSavePage.requests.length === 1,
  'recovered Save-to-Sync settles the matching generation without replaying either submission');
pass('refresh before Save acknowledgement continues through backend-issued Sync');

for (const publicFailure of [false, true]) {
  const initial = await saveBrowser();
  await initial.beginSave();
  const token = initial.requests[0].token;
  const reloaded = await saveBrowser({ storage: initial.storage });
  await reloaded.pageShow();
  expect(reloaded.panelOpen() && reloaded.loading.active?.token === token, 'local-only Save reattaches to the original request');
  const warning = 'Settings saved locally, but public settings publication failed.';
  reloaded.ack('save_vlanmgr', token, publicFailure ? 'partial' : 'ok', publicFailure ? warning : 'Settings saved successfully.', {
    local_saved: '1', public_settings: publicFailure ? 'failed' : 'ok', node_sync: 'skipped-local-only', save_scope: 'normal'
  });
  await reloaded.fire(1000, true);
  equal(reloaded.loading.active?.state, publicFailure ? 'partial' : 'complete', 'recovered local-only Save settles from its acknowledgement');
  equal(reloaded.phase('Phase'), publicFailure ? warning : 'Settings saved on MAIN.', 'recovered local-only Save shows MAIN outcome');
  await reloaded.fire(450);
  expect(!reloaded.panelOpen() && !reloaded.storage.has(storageKey) && !reloaded.requests.length &&
    initial.requests.length === 1, 'recovered local-only Save closes and clears storage without submitting an action');
}
pass('refresh before acknowledgement also completes local-only Save with or without a publication warning');

const recovered = await saveBrowser({ storage: main.storage });
recovered.progress(syncAction, syncToken, 'running', 'Checking NODE settings', 68);
expect(recovered.loading.resumePersistedProgressAction(), 'reload reattaches to the existing Sync token');
await settle();
expect(recovered.panelOpen() && recovered.loading.active.token === syncToken && recovered.phase('Percent') === '68%',
  'recovered Sync consumes backend progress without resubmitting');
recovered.progress(syncAction, syncToken, 'complete', 'Synchronization complete', 100);
await recovered.fire(1000, true);
expect(recovered.panelOpen() && !recovered.loading.active.terminal && !recovered.timeouts(450).length &&
  recovered.compactWrites.at(-1) === 'running' && recovered.phase('Percent') === '—',
  'recovered Sync stays open after complete progress while its acknowledgement is absent');
recovered.ack(syncAction, syncToken, 'ok', 'All configured nodes have verified SSH host keys.', { nodes: [] });
await recovered.fire(1000, true);
expect(recovered.panelOpen() && !recovered.loading.active.terminal && !recovered.timeouts(450).length,
  'same-token SSH probe success cannot settle a chained Sync');
recovered.ack(syncAction, syncToken, 'ok', 'Settings transfer verified for the current node set.',
  { sync_outcome: 'verified', verified_generation: 7, obligation_id: obligationId });
await recovered.fire(1000, true);
equal(recovered.phase('Phase'), 'Settings transfer verified for the current node set. The saved settings generation was verified.',
  'recovered Sync matches the acknowledged generation to the original Save');

for (const generation of [0, 8]) {
  const b = await saveBrowser();
  await b.save();
  const task = b.tasks.at(-1);
  b.ack(syncAction, task.token, 'ok', 'Settings transfer verified for the current node set.',
    { sync_outcome: 'verified', verified_generation: generation });
  await b.fire(1000, true);
  expect((await task.completion).state === 'complete' && !b.lock(syncAction) &&
    b.phase('Phase').includes('Convergence of the saved settings generation is unconfirmed.'),
    'verified transfer retires the action without claiming a missing or different Save generation');
}

for (const [status, progressState, message, expected] of [
  ['partial', 'complete', 'Settings synchronization was deferred.', 'deferred'],
  ['error', 'failed', 'A node rejected the settings', 'failed']
]) {
  const b = await saveBrowser();
  const result = await b.save();
  const task = b.tasks.at(-1);
  if (progressState) {
    b.progress(syncAction, task.token, progressState, 'Worker reached a terminal phase', 100, 'Backend progress notice');
    await b.fire(1000, true);
    expect(b.panelOpen() && task.isRunning() && !b.lock(syncAction) && b.storage.has(storageKey),
      'terminal progress keeps the action protected pending the ' + status + ' acknowledgement');
  }
  b.ack(syncAction, task.token, status, message, { sync_outcome: expected, verified_generation: 0 });
  await b.fire(1000, true);
  equal((await task.completion).state, expected, 'Sync records the correlated action outcome: ' + message);
  expect(result.ok && b.phase('Notice') === 'Settings saved on MAIN.', 'the Sync outcome retains confirmed MAIN persistence');
  equal(b.phase(expected === 'failed' ? 'Error' : 'Phase'), message, 'the panel displays the actual backend result');
  expect(!b.lock(syncAction) && !b.storage.has(storageKey), 'the terminal Sync releases its lock and recovery record');
  if (expected === 'deferred') expect(b.phase('Percent') === '—' && !b.progressAnimated(), 'settled deferral adds no artificial progress');
  await b.fire(450);
  expect(!b.panelOpen() && !b.loading.active, 'terminal Sync closes normally without waiting for reconciliation');
  if (expected === 'deferred') {
    b.loading.restore();
    expect(b.phase('Percent') === '—' && !b.progressAnimated() && b.phase('Phase') === message,
      'restored deferral keeps distinct terminal presentation');
  }
}

const dismissed = await saveBrowser();
await dismissed.save();
const dismissedToken = dismissed.loading.active.token;
dismissed.loading.minimize();
expect(!dismissed.panelOpen(), 'queued backend Sync can be minimized');
dismissed.loading.restore();
dismissed.loading.close();
const nextTask = dismissed.loading.start('hwprobe_vlanmgr', 'Hardware probe', { progressBacked: false });
dismissed.ack(syncAction, dismissedToken, 'ok', 'Late Sync result',
  { sync_outcome: 'verified', verified_generation: 7, obligation_id: obligationId });
dismissed.loading.transportComplete(dismissedToken);
await settle();
expect(nextTask.isRunning() && dismissed.phase('Phase') === 'Starting hardware probe...' && dismissed.requests.length === 1,
  'dismissal allows a foreground action and fences old Sync callbacks');
const unconfirmed = await saveBrowser();
await unconfirmed.save();
const unsettledTask = unconfirmed.tasks.at(-1);
unconfirmed.records.set(convergencePath, verified);
unconfirmed.ack(syncAction, unsettledTask.token, 'ok', 'Malformed generation',
  { sync_outcome: 'verified', verified_generation: '7' });
await unconfirmed.fire(1000, true);
expect(unsettledTask.isRunning() && !unconfirmed.loading.active.transportUnknown, 'malformed settlement is ignored');
unconfirmed.ack(syncAction, unsettledTask.token, 'error', 'Settings synchronization settlement could not be confirmed.',
  { sync_outcome: 'unconfirmed', verified_generation: 0 });
await unconfirmed.fire(1000, true);
expect(unsettledTask.isRunning() && unconfirmed.loading.active.transportUnknown &&
  !unconfirmed.lock(syncAction) && unconfirmed.storage.has(storageKey),
  'unconfirmed settlement leaves the action protected immediately');

for (const message of ['Synchronization complete', 'Synchronization deferred; current settings remain pending']) {
  const b = await saveBrowser();
  await b.save();
  const token = b.loading.active.token;
  b.progress(syncAction, token, 'complete', message, 100);
  await b.fire(1000, true);
  expect(b.phase('Phase').includes('Worker reported: ' + message) && b.loading.active.state === 'running',
    'terminal progress is displayed as a worker report while the action result is pending');
  b.now = b.loading.active.deadlineAt + 1;
  await b.fire(1000, true);
  expect(b.loading.active.transportUnknown && !b.lock(syncAction) && b.storage.has(storageKey) &&
    b.phase('Error').includes('not confirmed') && b.phase('Error').includes(message) && !b.timeouts(450).length,
    'missing ACK leaves the worker report visible without claiming completion or releasing ownership');
  await b.fire(1000, true);
  equal(b.compactWrites.at(-1), 'running', 'repeated terminal progress preserves the protected compact state');
}

for (const nodeSync of ['skipped-local-only', 'skipped-no-nodes', 'paused']) {
  const b = await saveBrowser();
  const { result: save } = await b.acknowledgeSave(nodeSync);
  equal(b.timeouts(650).length, 1, nodeSync + ' retains the reload presentation hold');
  equal(b.reloadEvents.join(','), 'clear,fetch', nodeSync + ' waits before committing the reload');
  await b.fire(650);
  const result = await save;
  expect(result.ok && result.nodeSyncStatus === nodeSync && b.requests.length === 1 && !b.loading.active && !b.panelOpen(),
    nodeSync + ' completes Save normally without a Sync');
  equal(b.phase('Phase'), 'Saved settings loaded', 'ordinary Save retains its completion message');
}
for (const deferFill of [false, true]) {
  const b = await saveBrowser();
  const load = b.ctx.loadSettings({ deferFill });
  await settle();
  equal(b.timeouts(650).length, 1, 'manual and cache-only Settings reloads retain the presentation hold');
  await b.fire(650);
  expect(await load, 'ordinary reload commits after the presentation hold');
}
for (const nodeSync of ['failed', 'deferred']) {
  const b = await saveBrowser();
  const result = await b.save(nodeSync, { status: nodeSync === 'failed' ? 'partial' : 'ok' });
  expect(result.ok && b.requests.length === 1 && !b.panelOpen() &&
    b.phase('Phase') === 'Settings saved on MAIN; node synchronization ' + nodeSync,
    'Save reports the backend node outcome without beginning an ineligible Sync');
}
const failedSave = await saveBrowser();
const failedResult = await failedSave.save('pending', { status: 'error' });
expect(!failedResult.ok && failedSave.requests.length === 1 && failedSave.loading.active.state === 'failed',
  'failed Save receives no follow-up');
const failedReload = await saveBrowser({ reload: false });
await failedReload.save();
expect(failedReload.requests.length === 1 && failedReload.loading.active.token === issuedSyncToken &&
  failedReload.phase('Notice') === 'Settings saved on MAIN.', 'browser reload failure cannot change the confirmed MAIN receipt or the observed Sync');

const unknown = await saveBrowser();
const warned = await unknown.save('pending', { status: 'partial', publicFailure: true });
expect(warned.ok && warned.publicSettings === 'failed' && unknown.phase('Notice').includes('publication failed'),
  'the chained panel retains the MAIN public-publication warning');
expect(unknown.loading.active.state === 'running' && unknown.requests.length === 1,
  'transport timeout does not settle the backend action');
const trustToken = unknown.loading.active.token;
const mainNotice = unknown.phase('Notice');
unknown.progress(syncAction, trustToken, 'running', 'Checking NODE settings', 25, 'Backend progress notice');
await unknown.fire(1000, true);
expect(unknown.phase('Notice') === mainNotice && JSON.parse(unknown.storage.get(storageKey)).notice === mainNotice,
  'incoming progress cannot overwrite the visible or persisted MAIN publication warning');
unknown.progress(syncAction, trustToken, 'failed', 'Synchronization stopped', 15, 'Backend terminal notice');
unknown.now = unknown.loading.active.deadlineAt + 1;
await unknown.fire(1000, true);
expect(unknown.loading.active.transportUnknown && unknown.phase('Error').includes('not confirmed') && !unknown.lock(syncAction),
  'unconfirmed backend state is visible and stays protected for a correlated result');
equal(unknown.phase('Notice'), mainNotice, 'terminal progress also preserves the MAIN publication warning');
unknown.ack('save_vlanmgr', trustToken, 'ok', 'Wrong action');
await unknown.fire(1000, true);
expect(unknown.loading.active.token === trustToken && unknown.loading.active.transportUnknown, 'wrong-action ACK cannot complete Sync');
unknown.ack(syncAction, trustToken, 'ssh_trust_required', 'Review the host key', {
  action: syncAction, nodes: [{ status: 'unverified' }], pending_id: 'p.settings-sync', expires_in_sec: 300
});
await unknown.fire(1000, true);
expect(unknown.trustOpened && !unknown.loading.active && !unknown.lock(syncAction), 'trust ACK pauses Sync before terminal progress can close out the action');
expect(unknown.run('trustDecisionPending.originalAction') === syncAction &&
  unknown.run('trustDecisionPending.sourceToken') === trustToken, 'trust review retains the paused Sync action and token');
expect(unknown.ctx.submitSshTrustResume('r.settings-sync'), 'existing trust resume path submits the stored action');
const resume = unknown.requests.at(-1);
expect(resume.action === 'sshtrustresume_vlanmgr' && resume.resumeId === 'r.settings-sync' && resume.token !== trustToken,
  'trust resume uses the stored ID and its own token');

const minimized = await saveBrowser();
minimized.beforeReload = minimized.loading.minimize;
await minimized.save();
expect(!minimized.panelOpen() && minimized.compactWrites.at(-1) === 'running', 'Sync inherits a minimized Save panel');
minimized.loading.restore();
expect(minimized.panelOpen() && minimized.loading.active.action === syncAction, 'restoring the compact slot opens Sync');

const embedded = await saveBrowser();
embedded.loading.observeSavedSync({ syncToken: issuedSyncToken, obligationId });
expect(embedded.loading.active.embedded && !embedded.panelOpen() && embedded.storage.has(storageKey) && !embedded.requests.length,
  'Settings-modal observer is embedded and refresh-recoverable without a submission');
expect(embedded.loading.start('hwprobe_vlanmgr', 'Hardware probe')?.isRunning(),
  'a foreground action can take over from the embedded read-only observer');
const standalone = await saveBrowser();
await standalone.ctx.autoSyncAdvancedOverrideNodes();
expect(standalone.panelOpen() && standalone.loading.active.action === syncAction && !standalone.loading.active.embedded,
  'independent and APMO settings-only Sync retain the existing panel');
expect(!standalone.loading.start('hwprobe_vlanmgr', 'Hardware probe'), 'a running independent Sync still excludes unrelated loading actions');
pass('main-page Save hands the existing panel to independently owned settings-only Sync');

// Verify saveClientMeta() serialization, loading-start refusal, correlated Save
// busy refusal, and backend-terminal gating against an earlier worker snapshot.
{
  const makeClientMetaHarness = async ({ trustPending = null, preActiveAction = '', saveAckBody = null } = {}) => {
    let now = 10000;
    let nextTimer = 1;
    const timers = new Map();
    const records = new Map();
    const storage = new Map();
    const elements = new Map();
    const cli = [];
    const savedCalls = [];
    const applyCalls = [];
    const renderedRuns = [];
    let pollForFreshCalls = 0;
    let clientSnapshot = { run_id: 'run-initial', generated: 100, nodes: [{ router: 'Main Router', clients: [] }] };
    const btn = { disabled: false, style: {}, dataset: {} };
    const schedule = (fn, delay, repeat = false) => {
      const id = nextTimer++;
      timers.set(id, { fn, at: now + Math.max(Number(delay) || 0, 0), delay: Math.max(Number(delay) || 0, 1), repeat });
      return id;
    };
    const element = id => {
      if (!elements.has(id)) {
        const classes = new Set();
        const attributes = new Map();
        elements.set(id, {
          id, textContent: '', value: '', disabled: false,
          style: {}, dataset: {},
          classList: {
            add: (...names) => names.forEach(n => classes.add(n)),
            remove: (...names) => names.forEach(n => classes.delete(n)),
            toggle: (n, force) => {
              if (force === undefined) classes.has(n) ? classes.delete(n) : classes.add(n);
              else if (force) classes.add(n);
              else classes.delete(n);
            },
            contains: n => classes.has(n)
          },
          setAttribute: (k, v) => attributes.set(k, v),
          getAttribute: k => attributes.get(k) ?? null,
          removeAttribute: k => attributes.delete(k),
          addEventListener: () => {},
          closest: () => null
        });
      }
      return elements.get(id);
    };
    const ctx = vm.createContext({
      Date: class extends Date { static now() { return now; } },
      Promise, Set, Map, String, Number, Object, JSON, Array, Math, encodeURIComponent,
      HTMLElement: class {},
      setTimeout: schedule,
      clearTimeout: id => timers.delete(id),
      setInterval: (fn, delay) => schedule(fn, delay, true),
      clearInterval: id => timers.delete(id),
      CLIENT_META_SAVE_DELAY_MS: 1000,
      MERLIN_SAVE_PAYLOAD_LIMIT: 4096,
      CLIENT_META_EDIT: true,
      clientMetaSaveSequence: 0,
      LAST_CLIENTS_DATA: clientSnapshot,
      PATHS: {
        ACTION_RESULTS_DIR: 'tmp/results/actions/',
        ACTION_RESULT: 'tmp/results/action_result.json'
      },
      document: {
        getElementById: element,
        querySelector: () => null,
        addEventListener: () => {},
        querySelectorAll(sel) {
          if (sel === '.cm-ovr-input') return [{ checked: true, getAttribute: () => 'aa:bb:cc:dd:ee:ff' }];
          if (sel === '.cm-name-input') return [{ value: 'Admin Laptop', getAttribute: () => 'aa:bb:cc:dd:ee:ff' }];
          return [];
        }
      },
      window: {
        parent: {
          MVM_saveAsync(payload, opts) {
            savedCalls.push({ payload, opts });
            return Promise.resolve({ accepted: true, transportState: 'load' });
          },
          MVM_macClientMeta(opts) {
            applyCalls.push(opts);
            return true;
          }
        },
        setTimeout: schedule,
        clearTimeout: id => timers.delete(id),
        setInterval: (fn, delay) => schedule(fn, delay, true),
        clearInterval: id => timers.delete(id),
        addEventListener: () => {},
        sessionStorage: {
          getItem: key => storage.get(key) ?? null,
          setItem: (key, value) => storage.set(key, String(value)),
          removeItem: key => storage.delete(key)
        }
      },
      requireAuthoritativeSettings: () => true,
      cmMacKey: v => String(v || '').toLowerCase(),
      cmIsValidMac: () => true,
      cmSanitizeName: v => String(v || '').trim(),
      cmSerializeOverrides: s => Array.from(s).join(','),
      cmSerializeNames: m => Array.from(m.entries()).map(([k, v]) => `${k}=${v}`).join(','),
      buildClientMetaPayloadForMerlin: (o, n) => ({ vlanmgr_MAC_SHIELD_OVERRIDES: o, vlanmgr_CLIENT_NAME_OVERRIDES: n }),
      createActionRequestToken: () => 'cm-save-tok-1',
      appendCliText: msg => cli.push(msg),
      syncInfoLatchVisibility: () => {},
      waitForSettingsToMatch: async () => true,
      loadSettings: async () => true,
      toggleClientMetaEdit: v => { ctx.CLIENT_META_EDIT = !!v; },
      fetchClientsJSON: async () => clientSnapshot,
      renderClientsOverview: data => {
        if (data) ctx.LAST_CLIENTS_DATA = data;
        if (ctx.CLIENT_META_EDIT) return;
        renderedRuns.push(data && data.run_id);
      },
      pollForFreshClientData() { pollForFreshCalls++; },
      fetch: async url => {
        const requestPath = url.split('?')[0];
        if (requestPath === loadingPolicyPath) return { ok: true, json: async () => loadingPolicy };
        if (requestPath === 'tmp/results/actions/cm-save-tok-1.json' && saveAckBody) {
          return { ok: true, json: async () => saveAckBody };
        }
        const record = records.get(requestPath);
        return { ok: !!record, json: async () => record };
      }
    });
    vm.runInContext(source.slice(source.indexOf('const actionLocks = new Map()'), source.indexOf('function triggerAction(')), ctx);
    await vm.runInContext('loadMerVLANLoadingConfig()', ctx);
    for (const name of [
      'unwrapVerifiedActionAcknowledgement', 'validSettingsObligationId',
      'normalizeSettingsSaveAcknowledgement', 'submitCorrelatedSettingsSave'
    ]) {
      vm.runInContext(extractFunction(name), ctx);
    }
    for (const name of ['settleCorrelatedTransport', 'waitForVerifiedActionResult', 'saveClientMeta']) {
      vm.runInContext('async ' + extractFunction(name), ctx);
    }
    if (trustPending) vm.runInContext(`trustDecisionPending = ${JSON.stringify(trustPending)};`, ctx);
    if (preActiveAction) vm.runInContext('MerVLANLoading', ctx).start(preActiveAction, 'Busy Action', { progressBacked: true });

    const fireTimers = async ms => {
      now += ms;
      for (let pass = 0; pass < 4; pass++) {
        const due = Array.from(timers.entries()).filter(([, t]) => t.at <= now);
        if (!due.length) break;
        for (const [id, t] of due) {
          if (t.repeat) t.at = now + t.delay;
          else timers.delete(id);
          await t.fn();
        }
        await new Promise(resolve => setImmediate(resolve));
      }
    };
    const hasLock = () => vm.runInContext('actionLocks.has("macclientmeta_vlanmgr")', ctx);
    return {
      ctx, btn, cli, savedCalls, applyCalls, renderedRuns, records, fireTimers, hasLock,
      setSnapshot: snap => { clientSnapshot = snap; },
      getPollForFreshCalls: () => pollForFreshCalls,
      setProgress: (token, body) => records.set('tmp/progress/' + token + '.json', body),
      errorText: () => element('mervlanLoadingError').textContent
    };
  };

  const blockedTrust = await makeClientMetaHarness({ trustPending: { originalAction: 'sync_vlanmgr' } });
  equal(await blockedTrust.ctx.saveClientMeta(blockedTrust.btn), false, 'saveClientMeta is blocked while SSH trust decision is pending');
  equal(blockedTrust.savedCalls.length, 0, 'trust-blocked saveClientMeta submits no save');
  equal(blockedTrust.hasLock(), false, 'trust-blocked saveClientMeta holds no action lock');

  const blockedLoader = await makeClientMetaHarness({ preActiveAction: 'sync_vlanmgr' });
  equal(await blockedLoader.ctx.saveClientMeta(blockedLoader.btn), false, 'saveClientMeta aborts when MerVLANLoading.start returns null');
  equal(blockedLoader.savedCalls.length, 0, 'loader-refused saveClientMeta submits no save');
  equal(blockedLoader.hasLock(), false, 'loader-refused saveClientMeta releases action lock');

  const busyMsg = 'Another action is already running; try again after it finishes.';
  const busySave = await makeClientMetaHarness({
    saveAckBody: {
      request_token: 'cm-save-tok-1', action: 'save_vlanmgr', status: 'busy',
      message: busyMsg, warnings: [], error_code: 'action-lock-busy',
      result: { lock: 'global', class: 'action-lock-busy' }
    }
  });
  const busyPromise = busySave.ctx.saveClientMeta(busySave.btn);
  await busySave.fireTimers(1000);
  equal(await busyPromise, false, 'saveClientMeta fails cleanly on correlated Save busy ack');
  equal(busySave.savedCalls.length, 1, 'busy saveClientMeta submitted one correlated Save');
  equal(busySave.savedCalls[0].opts.progressToken, 'cm-save-tok-1', 'saveClientMeta passes correlated save token');
  equal(busySave.applyCalls.length, 0, 'busy Save skips mac_client_meta apply');
  equal(busySave.errorText(), busyMsg, 'busy Save surfaces correlated busy message');
  equal(busySave.ctx.CLIENT_META_EDIT, true, 'busy Save keeps editor open');
  equal(busySave.hasLock(), false, 'busy Save releases action lock');
  equal(busySave.btn.disabled, false, 'busy Save re-enables button');

  // Race regression: an earlier observation worker publishes a new client
  // snapshot (changed run_id) while mac_client_meta.sh is still running.
  // The editor must stay open and the action lock must stay held until the
  // matching backend task token publishes its terminal result.
  const raceSave = await makeClientMetaHarness({
    saveAckBody: {
      request_token: 'cm-save-tok-1', action: 'save_vlanmgr', status: 'ok',
      message: 'Settings saved.', warnings: [],
      result: { local_saved: '1', node_sync: 'skipped-local-only' }
    }
  });
  let raceSettled = false;
  const racePromise = raceSave.ctx.saveClientMeta(raceSave.btn).then(res => { raceSettled = true; return res; });
  await raceSave.fireTimers(1000);
  equal(raceSave.applyCalls.length, 1, 'saveClientMeta dispatches MVM_macClientMeta after verified Save');
  const metaToken = raceSave.applyCalls[0].progressToken;
  expect(!!metaToken, 'MVM_macClientMeta receives real MerVLANLoading progress token');
  equal(raceSave.getPollForFreshCalls(), 0, 'correlated saveClientMeta does not race via pollForFreshClientData');

  // Earlier worker finishes and publishes a new run_id while metadata task is still running.
  raceSave.setProgress(metaToken, {
    token: metaToken, action: 'macclientmeta_vlanmgr', label: 'Applying Client Metadata',
    state: 'running', phase: 'collect', percent: 94, message: 'Refreshing client inventory...'
  });
  raceSave.setSnapshot({ run_id: 'run-earlier-worker', generated: 200, nodes: [{ router: 'Main Router', clients: [] }] });
  await raceSave.fireTimers(2000);
  equal(raceSettled, false, 'earlier worker snapshot does not settle saveClientMeta while backend task is running');
  equal(raceSave.ctx.CLIENT_META_EDIT, true, 'earlier worker snapshot leaves metadata editor open');
  equal(raceSave.hasLock(), true, 'earlier worker snapshot keeps macclientmeta_vlanmgr action lock held');
  equal(raceSave.btn.disabled, true, 'earlier worker snapshot keeps Save button disabled');
  equal(raceSave.renderedRuns.length, 0, 'earlier worker snapshot does not close/render over open editor');

  // Now the metadata task finishes its own collection generation and publishes terminal complete.
  raceSave.setSnapshot({ run_id: 'run-meta-own', generated: 300, nodes: [{ router: 'Main Router', clients: [{ name: 'Admin Laptop' }] }] });
  raceSave.setProgress(metaToken, {
    token: metaToken, action: 'macclientmeta_vlanmgr', label: 'Applying Client Metadata',
    state: 'complete', phase: 'complete', percent: 100, message: 'Client metadata saved'
  });
  await raceSave.fireTimers(1000);
  equal(await racePromise, true, 'saveClientMeta resolves true after matching backend task completes');
  equal(raceSave.ctx.CLIENT_META_EDIT, false, 'editor closes only after matching backend task completes');
  equal(raceSave.hasLock(), false, 'action lock releases after matching backend task completes');
  equal(raceSave.btn.disabled, false, 'button re-enables after matching backend task completes');
  equal(raceSave.ctx.LAST_CLIENTS_DATA.run_id, 'run-meta-own', 'post-completion refresh loads the metadata task inventory');
  equal(raceSave.renderedRuns.at(-1), 'run-meta-own', 'overview renders the metadata task inventory');

  // The backend completion releases the lock. Delay the inventory response
  // while a new editor session starts another metadata save.
  const delayedSave = await makeClientMetaHarness({
    saveAckBody: {
      request_token: 'cm-save-tok-1', action: 'save_vlanmgr', status: 'ok',
      message: 'Settings saved.', warnings: [],
      result: { local_saved: '1', node_sync: 'skipped-local-only' }
    }
  });
  let resolveInventory;
  delayedSave.ctx.fetchClientsJSON = () => new Promise(resolve => { resolveInventory = resolve; });
  const firstSave = delayedSave.ctx.saveClientMeta(delayedSave.btn);
  await delayedSave.fireTimers(1000);
  let token = delayedSave.applyCalls[0].progressToken;
  delayedSave.setProgress(token, {
    token, action: 'macclientmeta_vlanmgr', state: 'complete', message: 'Client metadata saved'
  });
  await delayedSave.fireTimers(1000);
  expect(typeof resolveInventory === 'function', 'first inventory request is outstanding');
  equal(delayedSave.ctx.CLIENT_META_EDIT, false, 'successful save closes the editor before awaiting inventory');
  await delayedSave.fireTimers(600);
  delayedSave.ctx.toggleClientMetaEdit(true);
  const secondSave = delayedSave.ctx.saveClientMeta(delayedSave.btn);
  await delayedSave.fireTimers(1000);
  equal(delayedSave.applyCalls.length, 2, 'second save starts while first inventory request is outstanding');
  resolveInventory({ run_id: 'run-first-save', nodes: [] });
  equal(await firstSave, true, 'first save reports its confirmed success');
  equal(delayedSave.ctx.CLIENT_META_EDIT, true, 'late inventory response leaves the second editor open');
  equal(delayedSave.hasLock(), true, 'late inventory response leaves the second action lock held');
  equal(delayedSave.btn.disabled, true, 'late inventory response leaves the second Save button disabled');
  equal(delayedSave.ctx.LAST_CLIENTS_DATA.run_id, 'run-initial', 'late inventory response leaves the newer editor cache intact');
  token = delayedSave.applyCalls[1].progressToken;
  delayedSave.setProgress(token, {
    token, action: 'macclientmeta_vlanmgr', state: 'failed', error: 'Second save failed'
  });
  await delayedSave.fireTimers(1000);
  equal(await secondSave, false, 'second save settles through its own terminal result');

  // Failure after earlier worker snapshot: editor stays open and lock releases.
  const failRace = await makeClientMetaHarness({
    saveAckBody: {
      request_token: 'cm-save-tok-1', action: 'save_vlanmgr', status: 'ok',
      message: 'Settings saved.', warnings: [],
      result: { local_saved: '1', node_sync: 'skipped-local-only' }
    }
  });
  const failPromise = failRace.ctx.saveClientMeta(failRace.btn);
  await failRace.fireTimers(1000);
  const failToken = failRace.applyCalls[0].progressToken;
  failRace.setProgress(failToken, {
    token: failToken, action: 'macclientmeta_vlanmgr', label: 'Applying Client Metadata',
    state: 'running', phase: 'collect', percent: 94, message: 'Refreshing client inventory...'
  });
  failRace.setSnapshot({ run_id: 'run-earlier-worker-2', generated: 250, nodes: [] });
  await failRace.fireTimers(1000);
  equal(failRace.ctx.CLIENT_META_EDIT, true, 'earlier worker snapshot keeps editor open before backend failure');
  equal(failRace.hasLock(), true, 'earlier worker snapshot keeps lock held before backend failure');
  failRace.setProgress(failToken, {
    token: failToken, action: 'macclientmeta_vlanmgr', label: 'Applying Client Metadata',
    state: 'failed', phase: 'failed', percent: 94, error: 'Client metadata saved, but client inventory refresh was deferred while router work is active'
  });
  await failRace.fireTimers(1000);
  equal(await failPromise, false, 'saveClientMeta resolves false when matching backend task fails');
  equal(failRace.ctx.CLIENT_META_EDIT, true, 'failed backend task preserves open editor draft');
  equal(failRace.hasLock(), false, 'failed backend task releases action lock');
  equal(failRace.btn.disabled, false, 'failed backend task re-enables button');
  equal(failRace.renderedRuns.length, 0, 'failed backend task does not overwrite open editor');
}
pass('saveClientMeta waits for matching backend task completion before closing editor or refreshing inventory');

// Verify refreshHwProfile() runs frontend-owned loading with progressBacked: false
// and does not poll nonexistent tmp/progress/*.json endpoints.
{
  const hw = await saveBrowser();
  const fetchedUrls = [];
  const origFetch = hw.ctx.fetch;
  hw.ctx.fetch = async url => {
    fetchedUrls.push(String(url));
    return origFetch(url);
  };
  let activeProgressBacked = null;
  hw.ctx.runVerifiedHardwareProbe = async () => {
    activeProgressBacked = hw.loading.active?.progressBacked;
    return { ok: true, status: 'ok', message: 'Hardware profile updated.' };
  };
  hw.ctx.loadSettings = async () => true;
  hw.ctx.refreshOpenAdvancedOverrideModalFromCache = () => {};
  vm.runInContext('async ' + extractFunction('refreshHwProfile'), hw.ctx);
  const hwResult = await hw.ctx.refreshHwProfile();
  equal(hwResult.ok, true, 'refreshHwProfile completes successfully');
  equal(activeProgressBacked, false, 'refreshHwProfile starts hwprobe_vlanmgr with progressBacked: false');
  equal(
    fetchedUrls.some(url => url.includes('tmp/progress/')),
    false,
    'refreshHwProfile does not poll nonexistent tmp/progress endpoints'
  );
}
pass('refreshHwProfile disables backend progress polling');

console.log(`SERVICE_SETTINGS_BEHAVIOR_OK (${assertions} assertions)`);
