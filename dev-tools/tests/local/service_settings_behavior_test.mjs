#!/usr/bin/env node
// GROUP=SETTINGS WEBUI NODES
// Behavioral Settings-modal presentation, transaction and convergence contract.
// Runs production Settings code from www/index.html in a private VM only.

import fs from 'node:fs';
import vm from 'node:vm';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const root = path.resolve(here, '../../..');
const source = fs.readFileSync(path.join(root, 'www/index.html'), 'utf8');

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
  'adoptServiceConvergenceGeneration',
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
['unwrapVerifiedActionAcknowledgement', 'normalizeSettingsSaveAcknowledgement']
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

const pending = { format: 1, active: true, generation: 7, status: 'pending', attempt: 0, next_epoch: 0, updated_epoch: 1 };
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
equal(context.describeServiceConvergence(pending, 7).terminal, false, 'pending remains nonterminal');
expect(context.describeServiceConvergence(running, 7).message.includes('Synchronizing'), 'running is visible');
expect(context.describeServiceConvergence(blocked, 7).message.includes('trust'), 'trust block is visible');
expect(context.describeServiceConvergence(retry, 7).message.includes('retry'), 'retry is visible');
expect(context.describeServiceConvergence(paused, 7).message.includes('Disabled'), 'paused is visible');
equal(context.describeServiceConvergence(verified, 7).terminal, true, 'verified is terminal');
equal(context.describeServiceConvergence(pending, 7).state, 'info', 'pending is neutral information, not a warning');
equal(context.describeServiceConvergence(running, 7).state, 'info', 'running is neutral information, not a warning');
equal(context.describeServiceConvergence(verified, 7).state, 'success', 'verified is green terminal success');
equal(context.describeServiceConvergence(retry, 7).state, 'warning', 'retry remains a warning');
equal(context.describeServiceConvergence(blocked, 7).state, 'warning', 'trust block remains a warning');
equal(context.describeServiceConvergence(paused, 7).state, 'warning', 'paused convergence remains a warning');
equal(context.describeServiceConvergence({ ...pending, generation: 8 }, 7).generation, 8, 'newer generation supersedes stale modal observer');
equal(context.describeServiceConvergence({ ...pending, generation: 6 }, 7).terminal, false, 'stale completion cannot verify newer generation');
equal(context.parseServiceConvergenceStatus({ ...pending, settings_digest: 'secret' }), null, 'observer rejects an unexpected public field');
equal(context.parseServiceConvergenceStatus({ ...pending, generation: 0 }), null, 'invalid generation is rejected');
equal(context.parseServiceConvergenceStatus({ ...pending, status: 'bad' }), null, 'invalid status is rejected');
const adoptedOnReopen = context.adoptServiceConvergenceGeneration(0, running);
equal(adoptedOnReopen, 7, 'reopened observer adopts the live active generation');
equal(context.describeServiceConvergence(verified, adoptedOnReopen).state, 'success', 'adopted generation reaches green verified completion');
equal(context.adoptServiceConvergenceGeneration(0, verified), 0, 'old inactive verified state is not adopted on an unrelated modal open');
equal(context.adoptServiceConvergenceGeneration(8, running), 8, 'acknowledged newer generation is never replaced by an older active generation');
pass('generation-aware observer covers pending through verified safely');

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
let loader;
let transport = true;
Object.assign(context, {
  document: { getElementById: id => ({
    serviceSettingsModal: modal, svcTransactionSettings: mainRow,
    svcTransactionAutoSync: syncRow, svcTransactionAutoSyncDetail: detailRow
  })[id] },
  window: { setTimeout: poll => polls.push(poll) },
  fetchServiceConvergenceStatus: () => new Promise(resolve => responses.push(resolve)),
  actionLocks: new Set(), appendCliText: noop, releaseModalCentering: noop,
  releaseAnchoredModal: noop, syncInfoLatchVisibility: noop, scheduleHostIframeResize: noop,
  queueServiceAction: (_action, options) => {
    let finish;
    const completion = new Promise(resolve => { finish = resolve; });
    loader = { progress: options.loadingOptions.onProgress, finish };
    options.afterSubmit({ completion });
    return transport;
  }
});
vm.runInContext(source.slice(source.indexOf('let _svcSnapshot ='), source.indexOf('// Last successful status check result')), context);
[
  'setServiceTransactionRow', 'setServiceTransactionRows', 'setServiceTransactionStatus',
  'setServiceConvergenceStatus', 'stopServiceConvergenceObservation', 'observeServiceConvergence',
  'mirrorServiceAutoSyncProgress', 'closeServiceSettingsModal'
].forEach(name => vm.runInContext(extractFunction(name), context));
vm.runInContext('async ' + extractFunction('queueAutomaticNodeSettingsSync'), context);

const settle = () => new Promise(resolve => setImmediate(resolve));
const respond = async status => {
  responses.shift()(context.parseServiceConvergenceStatus(status));
  await settle();
};
const startLoader = generation => context.queueAutomaticNodeSettingsSync({ automatic: true, checkNodes: false, convergenceGeneration: generation });
const nextPoll = () => polls.shift()();
const visible = row => row.classList.contains('is-visible');

context.observeServiceConvergence(7, { publicFailure: true });
await startLoader(7);
await respond(running);
const primary = syncRow.message;
const primaryMutations = syncRow.mutations;
const mainMutations = mainRow.mutations;
loader.progress({ state: 'running', message: 'Synchronizing NODE1…' });
equal(syncRow.message, primary, 'loader progress never replaces the authoritative Auto-sync message');
expect(visible(detailRow) && detailRow.message === 'Synchronizing NODE1…', 'detail is visible below Auto-sync');
expect(/id="svcTransactionAutoSync"[\s\S]*?<\/div>\s*<div id="svcTransactionAutoSyncDetail" class="svc-transaction-row"/.test(source), 'HTML places the detail directly below Auto-sync with existing row styling');
nextPoll();
expect(visible(syncRow) && visible(detailRow) && syncRow.message === primary, 'in-flight poll preserves both rows');
await respond(running);
loader.progress({ state: 'running', message: 'Synchronizing NODE2…' });
equal(detailRow.message, 'Synchronizing NODE2…', 'loader detail updates independently across observer responses');
const detailMutations = detailRow.mutations;
loader.progress({ state: 'running', message: 'Synchronizing NODE2…' });
equal(detailRow.mutations, detailMutations, 'identical detail does not touch the DOM');
equal(syncRow.mutations, primaryMutations, 'unchanged primary text, visibility and activity classes are undisturbed');
equal(mainRow.mutations, mainMutations, 'unchanged MAIN row is undisturbed');
expect(mainRow.classList.contains('is-warning') && mainRow.message.includes('publication warning'), 'progress retains the MAIN publication warning');

for (const [status, message] of [[retry, 'retry'], [blocked, 'trust'], [paused, 'Disabled'], [null, 'unavailable']]) {
  nextPoll();
  await respond(status);
  loader.progress({ state: 'running', message: 'Obsolete node progress' });
  expect(syncRow.classList.contains('is-warning') && syncRow.message.includes(message) && !visible(detailRow), `${message} supersedes obsolete detail`);
}
nextPoll();
await respond(running);
loader.progress({ state: 'running', message: 'Finishing node sync' });
loader.finish({ state: 'complete' });
await settle();
expect(syncRow.classList.contains('is-info') && !visible(detailRow), 'loader completion clears detail while durable verification is in flight');
await respond(verified);
loader.progress({ state: 'running', message: 'Late progress' });
expect(syncRow.classList.contains('is-success') && syncRow.message.includes('synchronized') && !visible(detailRow), 'verified completion supersedes previous progress');
expect(mainRow.classList.contains('is-warning'), 'verified node completion retains the MAIN publication warning');
await nextPoll(); // Stale timer replaced by the loader completion wake-up.

context.observeServiceConvergence(7);
await startLoader(7);
const olderLoader = loader;
await respond(running);
olderLoader.progress({ state: 'running', message: 'Generation 7 detail' });
nextPoll();
await respond({ ...running, generation: 8 });
olderLoader.progress({ state: 'running', message: 'Late generation 7' });
olderLoader.finish({ state: 'complete' });
await settle();
expect(syncRow.message.includes('newer') && !visible(detailRow) && responses.length === 0, 'older progress and completion cannot reclaim a superseded generation');

await startLoader(8);
nextPoll();
await respond({ ...running, generation: 8 });
loader.progress({ state: 'running', message: 'Generation 8 detail' });
expect(visible(detailRow), 'detail is active immediately before close');
nextPoll();
context.closeServiceSettingsModal();
loader.progress({ state: 'running', message: 'Closed modal progress' });
expect(!visible(detailRow), 'closing the modal clears progress detail');
modal.style.display = 'block';
context.setServiceTransactionStatus('Settings loaded.');
context.observeServiceConvergence();
await respond({ ...verified, generation: 8 }); // Outstanding poll from the closed modal.
expect(mainRow.message === 'Settings loaded.' && !visible(syncRow), 'closed modal poll cannot overwrite the reopened modal');
await respond({ ...running, generation: 8 });
loader.progress({ state: 'running', message: 'Prior modal progress' });
loader.finish({ state: 'complete' });
await settle();
expect(syncRow.message === primary && !visible(detailRow) && responses.length === 0, 'prior modal callbacks cannot reclaim even the same generation after reopen');

await startLoader(8);
loader.progress({ state: 'running', message: 'Current modal progress' });
nextPoll();
await respond({ ...verified, generation: 8 });
loader.progress({ state: 'running', message: 'Stale after verification' });
loader.finish({ state: 'complete' });
await settle();
expect(syncRow.classList.contains('is-success') && !visible(detailRow) && responses.length === 0,
  'durable verification clears detail and rejects even a live loader’s late callbacks');

context.stopServiceConvergenceObservation();
context.setServiceTransactionStatus('Saving settings…');
let finishTransport;
transport = new Promise(resolve => { finishTransport = resolve; });
const handoff = context.queueAutomaticNodeSettingsSync({
  automatic: true, checkNodes: false, settingsModal: true, convergenceGeneration: 9, publicFailure: true
});
equal(responses.length, 1, 'Settings Save starts durable observation before Sync transport settles');
await respond({ ...pending, generation: 9 });
loader.progress({ state: 'starting', message: 'Preparing node sync' });
expect(syncRow.message.includes('pending') && visible(detailRow) && mainRow.classList.contains('is-warning'),
  'embedded progress and MAIN publication warning are visible during the Save-to-Sync handoff');
finishTransport(true);
await handoff;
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
const pausedSave = context.describeServiceSaveResult({ nodeSyncStatus: 'paused', nodeSyncGeneration: 9, publicSettings: 'ok' });
expect(pausedSave.observe && pausedSave.generation === 9, 'paused durable generation is observed, not called verified');
pass('local-only and paused Save outcomes remain truthful');

expect(!source.includes("transactionWarnings.length ? transactionWarnings.join(' ') : 'Settings Saved!'"), 'modal no longer overwrites convergence state with generic success');
expect(source.includes('stopServiceConvergenceObservation();'), 'modal close stops only its observer');
expect(source.includes('Browser auto-sync accelerator did not start; observing backend convergence.'), 'browser/boundary race is not reported as node failure');

const settingsMarkup = source.slice(source.indexOf('<div id="serviceSettingsModal"'),
  source.indexOf('<!-- ======== Development-only Developer Tools Modal'));
const categories = [
  ['Network behavior', ['svcToggleSTP', 'svcToggleENS']],
  ['Boot &amp; Heal', ['svcToggleBoot', 'svcBootRcTimeout', 'svcTogglePause']],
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
  const help = [...section.matchAll(/<button type="button" class="svc-help-icon" aria-label="Help for [^"]+"\s+aria-expanded="false" aria-controls="([^"]+)"\s+onclick="setServiceSettingsHelp\(this\)">/g)];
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
expect(settingsMarkup.includes('type="number" min="0" max="120" step="1"'), 'boot timeout bounds and step are unchanged');
expect(settingsMarkup.includes('(Recommended)'), 'auto-sync retains its Recommended indicator');
expect(/id="svcSettingsHelpAll"\s+onclick="setServiceSettingsHelp\(\)">Show all help<\/button>\s+<button class="modal__close"/.test(settingsMarkup), 'global help is in the header beside Close');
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
vm.runInContext('let _svcLastStatusData = null, _developerToolsOperation = null, _developerToolsSettingsDraft = null;', context);
[
  'getServiceSettingValue', 'writeServiceSettingControl', 'syncServiceSettingsControls',
  'readServiceSettingsControls', 'captureServiceSettingsSnapshot', 'calculateServiceSettingsChanges',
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

console.log(`SERVICE_SETTINGS_BEHAVIOR_OK (${assertions} assertions)`);
