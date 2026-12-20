// GROUP=UPDATE WEBUI
// COLLISION=0
// Exercise production Update modal and parent code with a fake DOM and router.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import vm from 'node:vm';

const ui = readFileSync(new URL('../../../www/index.html', import.meta.url), 'utf8');
const asp = readFileSync(new URL('../../../mervlan.asp', import.meta.url), 'utf8');
function section(source, start, end) {
  const offset = source.indexOf(start);
  const limit = source.indexOf(end, offset + start.length);
  assert.ok(offset >= 0 && limit > offset, start);
  return source.slice(offset, limit);
}

const source = [
  section(ui, 'function normalizeVersionString(', 'const MAX_NODES'),
  section(ui, 'function mvmIsModalVisible(', 'function ensureConfigViewForModal('),
  section(ui, '// === Version/update modal live status', '/* === BEGIN: temporarily disable toggleHelp'),
  section(ui, 'function queueServiceAction(', 'function triggerAction('),
  section(ui, 'async function runMacRefresh(', '// Ensures dynamic tables exist'),
  section(ui, 'function setMaintenanceBusy(', 'function formatBackupSize('),
  section(ui, 'function makeMaintenanceRequestToken(', 'function validateMaintenanceConfirmationInput('),
  section(ui, 'function startMaintenanceOperation(', 'function refreshBackupInventory('),
  section(ui, 'function openVersionModal(', '// Advanced Port Mapping Override – Modal Logic'),
  section(ui, 'let _releasesData', 'function fetchSSHKey(')
].join('\n');
const parentSource = section(asp, 'function MVM_updateRef(', 'function MVM_hexAscii(');
const key = 'mervlan.update.request.v1';
const historical = '2026-12-03 12:00:00 [INFO] MerVLAN update completed successfully. Undo Update is available until the router reboots.\n';
const updateStart = '2026-12-04 12:06:00 [INFO] Update log policy: preserving existing history (subject to configured log limits).\n';
const repairSuccess = '[mervlan-lean] SUCCESS elapsed=9s files=41 replaced=0 verified no-op\n';
const version = text => response('MerVLAN v' + text + '\n');
const response = (body, status = 200) => ({ ok: status === 200, status, text: async () => body, json: async () => body });
function deferred() {
  let resolve;
  const promise = new Promise(done => { resolve = done; });
  return { promise, resolve };
}

let seed = 0;
const settle = () => new Promise(resolve => setImmediate(resolve));
function browser({ storage = new Map(), clock = { now: 1796356800000 }, parent = {}, output = [] } = {}) {
  const els = new Map();
  const timers = new Map();
  const info = { requests: [], restores: 0, parentReloads: 0, status: [] };
  let timerId = 0;
  let progress = null;
  let repair = null;
  let vlan = historical;
  let route = () => undefined;
  const element = id => {
    if (!els.has(id)) {
      const cls = new Set();
      const el = {
        id, style: { display: '' }, dataset: {}, value: '', checked: false,
        options: [{}, {}, {}], textContent: '', children: [],
        classList: {
          add: (...names) => names.forEach(name => cls.add(name)),
          remove: (...names) => names.forEach(name => cls.delete(name)),
          contains: name => cls.has(name),
          toggle: (name, value) => value ? cls.add(name) : cls.delete(name)
        },
        focus() {}, setAttribute() {}, removeAttribute() {},
        appendChild(child) { this.children.push(child); },
        querySelector() { return null; }
      };
      els.set(id, el);
    }
    return els.get(id);
  };
  if (!Object.hasOwn(parent, 'MVM_SEQUENTIAL_UPDATE')) {
    const transport = vm.createContext({
      MVM_exec(action, payload, opts) {
        output.push({ action, payload, opts });
        if (parent.result instanceof Error) throw parent.result;
        return parent.result !== false;
      }
    });
    vm.runInContext(parentSource, transport);
    Object.assign(parent, { MVM_SEQUENTIAL_UPDATE: 1, MVM_updateRef: transport.MVM_updateRef });
  }

  const parentWindow = Object.create(parent, { location: { value: { reload() { info.parentReloads++; } } } });
  const context = vm.createContext({
    window: {
      parent: parentWindow,
      getComputedStyle: el => ({ display: el.style.display || (el.id === 'versionModal' ? 'none' : 'block') }),
      sessionStorage: {
        getItem: name => storage.get(name) ?? null,
        setItem: (name, value) => storage.set(name, value),
        removeItem: name => storage.delete(name)
      },
      crypto: { getRandomValues: bytes => bytes.fill(++seed) }
    },
    document: { getElementById: element, createElement: () => ({ setAttribute() {}, appendChild() {}, querySelector() { return null; } }) },
    PATHS: { CLI_LOG: 'tmp/logs/cli_output.json', UPDATE_LOG: 'tmp/logs/vlan_manager.json', MAINTENANCE_RESULT: 'tmp/results/maintenance_result.json' },
    Date: class extends Date { static now() { return clock.now; } },
    AbortController,
    async fetch(url) {
      const path = url.split('?')[0];
      info.requests.push(path);
      const override = route(path);
      if (override !== undefined) return override;
      if (path.endsWith('-repair.json')) return repair ? response(repair) : response(null, 404);
      if (path.startsWith('tmp/progress/')) return progress ? response(progress) : response(null, 404);
      if (path.endsWith('vlan_manager.json')) return response(vlan);
      if (path.includes('/releases')) return response([
        { tag_name: 'v3.0', body: '<b>latest release notes</b>' },
        { tag_name: 'v2.0', body: 'installed release notes' },
        { tag_name: 'v1.0', body: 'older release notes' }
      ]);
      if (path.endsWith('/changelog.txt')) return version('3.0');
      throw new Error('Unexpected request ' + path);
    },
    setTimeout(fn, delay) {
      timers.set(++timerId, { fn, at: clock.now + delay });
      return timerId;
    },
    clearTimeout(id) { timers.delete(id); },
    setInterval() { return ++timerId; },
    clearInterval() {},
    getIndexHtmlVersion: () => '2.0',
    formatBackupSize: bytes => bytes + ' B',
    ensureConfigViewForModal() {}, settleMaintenanceConfirmation() {}, anchorModalToForm() {},
    syncInfoLatchVisibility() {}, setMaintenanceStatus(message, state) { info.status.push([message, state]); }, updateBackupActionState() {},
    validateManualBackupTag() {}, releaseAnchoredModal() {}, closeVlanManagerModal() {}, stopPolling() {}, startPolling() {},
    appendCliText() {}, releaseActionLock() {}, stopMaintenancePolling() {},
    submitMaintenanceThroughParent(method, token) { return parent[method](token); },
    fetchBackupInventoryFile() { info.restores++; },
    withActionLock: (action, handler) => handler(),
    refreshBackupInventory() { info.restores++; }
  });
  vm.runInContext(source, context);
  return {
    el: element, sameTab: { storage, clock, parent, output }, output, info,
    run: code => vm.runInContext(code, context),
    request: () => JSON.parse(storage.get(key) || 'null'),
    setVlan: text => { vlan = text; },
    setRepair(phase, message, overrides = {}) {
      repair = { token: this.request().token + '-repair', action: 'updateref_repair',
        state: 'running', started_at: 100, phase, message, ...overrides };
    },
    setProgress: value => { progress = value; },
    setRoute: fn => { route = fn; },
    open() { this.run('openVersionModal()'); },
    choose(channel) {
      element('versionChannelSelect').value = channel;
      this.run('onChannelSelectChange()');
    },
    mode(value) {
      element('updateRepairMode').value = value;
      this.run('onRepairModeChange()');
    },
    advance(ms) {
      clock.now += ms;
      for (const [id, timer] of timers) {
        if (timer.at > clock.now) continue;
        timers.delete(id);
        timer.fn();
      }
    },
    async submit() {
      await this.run('runUpdateFromModal(document.getElementById("runUpdateBtn"))');
      await settle();
    },
    async poll(state, which = {}) {
      if (state) progress = { token: this.request().token, action: 'updateref_vlanmgr', state, started_at: 100, ...which };
      await this.run('pollUpdateLogOnce()');
    }
  };
}

{
  const panel = section(ui, '<div id="versionUpdatePanel"', '<div id="versionRestorePanel"');
  const layout = ['versionChannelSelect', 'channelCapabilityHint', 'customBranchInput', 'releaseSelect',
    'checkUpdateBtn', 'toggleChangelogBtn', 'changelogSection', 'updateRepairMode', 'clearLogsBeforeUpdate', 'updateStatusText'];
  let position = -1;
  for (const id of layout) {
    const next = panel.indexOf('id="' + id + '"');
    assert.ok(next > position, id + ' is out of order in the Update panel');
    position = next;
  }
  assert.match(panel, /<option value="off">OFF<\/option>\s*<option value="adaptive">Adaptive \(recommended\)<\/option>\s*<option value="full">Full<\/option>/);
  const b = browser();
  b.open();
  assert.equal(b.el('updateOperationSummary').style.display, 'none');
  assert.match(b.el('channelCapabilityHint').textContent, /Uses the GitHub API, which has rate limits/);
  assert.equal(b.el('updateRepairCompatibility').style.display, 'none');
  b.mode('adaptive');
  assert.equal(b.el('updateRepairCompatibility').style.display, 'block');
  assert.match(b.el('updateRepairHint').textContent, /only missing or mismatched files/);
  b.mode('full');
  assert.match(b.el('updateRepairHint').textContent, /even if they already match/);
  b.choose('custom');
  assert.equal(b.el('checkUpdateBtn').textContent, 'Check branch');
  assert.match(b.el('updateComparisonText').textContent, /click Check branch/);
  b.choose('main_direct');
  assert.equal(b.el('checkUpdateBtn').textContent, 'Check for updates');
  assert.match(b.el('channelCapabilityHint').textContent, /No GitHub API required for version checks/);
}
console.log('PASS: Update decision order, Repair descriptions and channel-specific check labels');

for (const [mode, policy, channel, refKind, refName] of [
  ['off', 'keep', 'main', 't', 'v3.0'],
  ['adaptive', 'clear', 'dev', 'h', 'dev'],
  ['full', 'keep', 'main_direct', 'h', 'main']
]) {
  const b = browser();
  assert.equal(b.run('mvmIsModalVisible("versionModal")'), false);
  b.open();
  assert.equal(b.run('mvmIsModalVisible("versionModal")'), true);
  assert.equal(b.el('versionChannelSelect').value, 'main');
  assert.equal(b.el('updateRepairMode').value, 'off');
  assert.equal(b.el('clearLogsBeforeUpdate').checked, false);
  b.mode(mode);
  b.choose(channel);
  b.el('clearLogsBeforeUpdate').checked = policy === 'clear';
  await b.run('checkForUpdates()');
  Object.assign(b.el('runUpdateBtn').dataset, { channel: 'custom', ref: 'refs/heads/wrong' });
  await Promise.all([b.submit(), b.submit()]);
  const { token, ref, startedAt } = b.request();
  assert.match(token, /^[a-f0-9]{12}$/);
  assert.equal(ref, `refs/${refKind === 't' ? 'tags' : 'heads'}/${refName}`);
  assert.equal(b.output.length, 1);
  assert.equal(b.output[0].action, `updateref_vlanmgr_${mode[0]}${policy[0]}_${token}_${refKind}_${Buffer.from(refName).toString('hex')}`);
  assert.equal(b.output[0].payload, null);
  assert.equal(b.el('toggleChangelogBtn').disabled, true);
  assert.equal(b.el('activeUpdateWarning').style.display, 'block');
  assert.equal(b.output[0].opts.skipRefresh, true);
  assert.equal(b.el('versionRestoreTab').disabled, true);
  b.run('selectVersionModalTab("restore")');
  b.run('startMaintenanceOperation({ parentMethod: "MVM_restoreBackup" })');
  assert.equal(b.info.restores, 0);
  assert.equal(b.output.length, 1);
  b.run('closeVersionModal()');
  assert.equal(b.el('updateExitWarning').style.display, 'block');
  assert.equal(b.run('mvmIsModalVisible("versionModal")'), true);
  b.run('forceCloseVersionModal()');
  assert.equal(b.run('mvmIsModalVisible("versionModal")'), false);
  const reads = b.info.requests.length;
  b.run('startUpdateLogPolling(true)');
  assert.equal(b.info.requests.length, reads);
  b.open();
  assert.equal(b.run('mvmIsModalVisible("versionModal")'), true);
  assert.equal(b.el('updateRepairMode').value, mode);
  assert.equal(b.el('clearLogsBeforeUpdate').checked, policy === 'clear');
  const reload = browser(b.sameTab);
  reload.open();
  await settle();
  assert.equal(reload.output.length, 1);
  assert.equal(reload.request().token, token);
  assert.equal(reload.request().startedAt, startedAt);
  assert.equal(reload.info.requests.some(url => url.endsWith('/progress/' + token + '.json')), true);
}
console.log('PASS: all mode/ref/log mappings, single submission, modal guards and same-tab reconnection');

{
  const b = browser();
  b.open();
  await b.run('checkForUpdates()');
  assert.equal(b.el('updateTargetStatus').textContent, 'Update available');
  assert.equal(b.el('updateComparisonText').textContent, 'Selected version: v3.0');
  assert.equal(b.el('updateOperationSummary').textContent, 'Standard Update');
  b.el('releaseSelect').value = 'v2.0';
  b.run('onReleaseSelectChange()');
  assert.equal(b.el('updateTargetStatus').textContent, 'Already up to date');
  assert.equal(b.el('updateOperationSummary').style.display, 'none');
  assert.equal(b.el('runUpdateBtn').style.display, 'none');
  for (const mode of ['adaptive', 'full']) {
    b.mode(mode);
    assert.equal(b.el('runUpdateBtn').style.display, 'inline-block');
    assert.equal(b.el('updateOperationSummary').textContent, mode === 'full' ? 'Full Repair + Update' : 'Adaptive Repair + Update');
  }
  await b.run('toggleChangelogDisplay()');
  assert.equal(b.el('changelogContent').textContent, 'installed release notes');
  b.el('releaseSelect').value = 'v1.0';
  b.run('onReleaseSelectChange()');
  assert.equal(b.el('changelogContent').textContent, '');
  assert.equal(b.el('downgradeWarning').style.display, 'block');
  assert.equal(b.el('updateComparisonText').textContent, 'Selected version: v1.0');
  assert.equal(b.el('updateTargetStatus').textContent, '');
  assert.equal(b.el('runUpdateBtn').classList.contains('update-btn--warn'), true);
  await b.run('toggleChangelogDisplay()');
  assert.equal(b.el('changelogContent').textContent, 'older release notes');
  b.el('releaseSelect').value = 'v3.0';
  await b.submit();
  assert.equal(b.output.length, 0, 'unchecked release change must not reuse the previous target');
  b.run('onReleaseSelectChange()');
  await b.run('toggleChangelogDisplay()');
  assert.equal(b.el('changelogContent').textContent, '<b>latest release notes</b>');

  const old = deferred();
  b.choose('main_direct');
  await b.run('checkForUpdates()');
  b.setRoute(path => path.includes('/main/changelog.txt') ? old.promise : undefined);
  const older = b.run('toggleChangelogDisplay()');
  b.setRoute(() => undefined);
  b.choose('dev');
  await b.run('checkForUpdates()');
  b.setRoute(path => path.includes('/dev/changelog.txt') ? response('Dev log') : undefined);
  await b.run('toggleChangelogDisplay()');
  old.resolve(response('Stale main log'));
  await older;
  assert.equal(b.el('changelogContent').textContent, 'Dev log');

  b.choose('custom');
  assert.equal(b.el('updateOperationSummary').style.display, 'none');
  const input = b.el('customBranchInput');
  input.value = 'a'.repeat(41);
  b.run('onCustomBranchInput()');
  await b.submit();
  assert.equal(b.output.length, 0);
  assert.equal(b.run('isValidCustomBranchName("a".repeat(40))'), true);
  input.value = 'feature/g1';
  b.setRoute(path => path.includes('/feature/g1/changelog.txt') ? version('1.0') : undefined);
  b.run('onCustomBranchInput()');
  assert.equal(b.el('updateTargetStatus').textContent, '');
  assert.equal(b.el('updateOperationSummary').style.display, 'none');
  b.advance(400);
  await settle();
  assert.equal(b.el('downgradeWarning').style.display, 'block');
  assert.match(b.el('updateComparisonText').textContent, /Selected version: v1\.0/);
  const closed = deferred();
  b.setRoute(path => path.includes('/feature/g1/changelog.txt') ? closed.promise : undefined);
  const late = b.run('toggleChangelogDisplay()');
  b.run('closeVersionModal()');
  closed.resolve(response('Late custom log'));
  await late;
  assert.equal(b.el('changelogContent').textContent, '');
  b.open();
  b.choose('custom');
  input.value = 'feature/g1';
  b.setRoute(() => undefined);
  b.run('onCustomBranchInput()');
  b.advance(400);
  await settle();
  b.setRoute(path => path.includes('/feature/g1/changelog.txt') ? response('Custom log') : undefined);
  await b.run('toggleChangelogDisplay()');
  assert.equal(b.el('changelogContent').textContent, 'Custom log');
  b.setRoute(path => path.includes('/feature/g1/changelog.txt') ? response('', 404) : undefined);
  await b.submit();
  assert.equal(b.output.length, 0, 'custom target is revalidated at submission');
  assert.match(b.el('updateStatusText').textContent, /was not found/);
  assert.equal(b.el('updateOperationSummary').style.display, 'none');

  b.choose('custom');
  const staleValidation = deferred();
  b.setRoute(path => path.includes('/old/changelog.txt') ? staleValidation.promise
    : path.includes('/current/changelog.txt') ? version('2.0') : undefined);
  input.value = 'old';
  b.run('onCustomBranchInput()');
  b.advance(400);
  input.value = 'current';
  b.run('onCustomBranchInput()');
  b.advance(400);
  await settle();
  staleValidation.resolve(version('1.0'));
  await settle();
  assert.equal(b.el('updateComparisonText').textContent, 'Selected version: v2.0');
  assert.equal(b.el('updateTargetStatus').textContent, 'Branch verified');
  b.mode('full');
  await b.submit();
  assert.equal(b.el('updateOperationSummary').style.display, 'none');
  const { token } = b.request();
  assert.equal(b.output[0].action, `updateref_vlanmgr_fk_${token}_h_${Buffer.from('current').toString('hex')}`);
}
console.log('PASS: same-version Repair, downgrade warning, changelog binding, and custom validation');

{
  const b = browser();
  b.open();
  b.mode('adaptive');
  await b.run('checkForUpdates()');
  await b.submit();
  const token = b.request().token;
  b.sameTab.parent.MVM_trigger = () => false;
  assert.equal(await b.run('queueServiceAction("unrelated_vlanmgr")'), false);
  assert.equal(b.request().token, token);

  b.setRepair('PUBLISH', 'Replaced and verified 2 of 4 selected files.');
  await b.poll('running');
  assert.match(b.el('updateLogLine').textContent, /2 of 4 selected files/);
  b.setRepair('STAGING', 'Staged 17 files. Checking maintenance admission…');
  const before = b.info.requests.length;
  await b.poll('running');
  assert.deepEqual(b.info.requests.slice(before), [
    'tmp/progress/' + token + '.json', 'tmp/progress/' + token + '-repair.json'
  ]);
  assert.match(b.el('updateLogLine').textContent, /Staged 17 files/);
  const reconnect = browser(b.sameTab);
  reconnect.run('renderActiveUpdateWarning()');
  assert.equal(reconnect.el('activeUpdatePageWarning').style.display, 'block');
  reconnect.open();
  await settle();
  reconnect.setRepair('WAIT', 'Waiting for maintenance admission (3s elapsed)…');
  await reconnect.poll('running');
  assert.equal(reconnect.el('activeUpdateWarning').style.display, 'block');
  assert.equal(reconnect.el('activeUpdatePageWarning').style.display, 'none');
  assert.match(reconnect.el('updateLogLine').textContent, /maintenance admission/);
  assert.equal(b.output.length, 1);
  for (const overrides of [
    { token: 'unrelated-repair' }, { action: 'sync_vlanmgr' },
    { state: 'complete' }, { started_at: 99 }
  ]) {
    b.setRepair('SUCCESS', 'Stale or unrelated Repair milestone', overrides);
    await b.poll('running');
    assert.doesNotMatch(b.el('updateLogLine').textContent, /Stale or unrelated/);
  }
  b.setRepair('SUCCESS', 'Repair verified 41 files. No replacements were needed. Waiting for Update…');
  b.setVlan(historical + '2026-12-04 12:00:10 [INFO] MerVLAN update completed successfully.\n');
  await b.poll('running');
  assert.match(b.el('updateLogLine').textContent, /verified 41 files.*No replacements/);
  assert.equal(b.request().token, token);
  await b.poll('complete', { action: 'sync_vlanmgr' });
  assert.equal(b.request().token, token);
  await b.poll('failed', { token: '0123456789ab' });
  assert.equal(b.request().token, token);

  b.advance(392000);
  b.setRoute(path => path.startsWith('tmp/progress/') ? Promise.reject(new Error('offline')) : undefined);
  await b.poll();
  assert.match(b.el('updateLogLine').textContent, /Monitoring will retry/);
  assert.equal(b.run('updateFlowState'), 'running');
  b.advance(900000 - 392000);
  assert.equal(b.run('updateFlowState'), 'unknown');
  assert.equal(b.el('activeUpdateWarning').style.display, 'block');
  assert.equal(b.el('updateOperationSummary').style.display, 'none');
  assert.equal(b.el('versionRestoreTab').disabled, true);
  assert.equal(b.el('resumeUpdateMonitoringBtn').style.display, 'inline-block');
  await b.submit();
  assert.equal(b.output.length, 1);
  b.setRoute(() => undefined);
  b.run('startUpdateLogPolling(true)');
  await settle();
  b.setVlan(historical + repairSuccess + updateStart + '2026-12-04 12:06:10 [INFO] Update step start: Sync Nodes\n');
  await b.poll('running');
  assert.match(b.el('updateLogLine').textContent, /Update step start/);
  const record = (message, level = 'INFO') => '2026-12-04 12:06:11 [' + level + '] ' + message + '\n';
  let live = historical + repairSuccess + updateStart;
  for (const stage of [
    'Hardware profile refreshed: fixture router',
    'Sync NODE1: 2026-12-04 12:06:11 [INFO] ✓ SSH connection successful to NODE1',
    'Sync NODE1: 2026-12-04 12:06:11 [INFO] ✓ Ensured remote directories on NODE1',
    'Sync NODE1: 2026-12-04 12:06:11 [INFO] Batch-copying files to NODE1',
    'Sync NODE1: 2026-12-04 12:06:11 [INFO] ✓ All files verified on NODE1',
    'Sync NODE1: 2026-12-04 12:06:11 [INFO] ✓ Set staged permissions on NODE1',
    'Sync NODE1: 2026-12-04 12:06:11 [INFO] ✓ Staged activation verified on NODE1',
    'Sync NODE1 (fixture): complete',
    'Preparing VLAN apply...',
    'Validating VLAN settings...',
    'Configuring Ethernet bridges and ports...',
    'Applying SSID and isolation settings...',
    'Restarting WiFi & bridge services...',
    'Waiting for rc/wlconf to go quiet...',
    'Running final VLAN security verification...',
    'watchdog: consecutive stable security observations passed',
    'Final VLAN security verification passed...',
    'Verified NODE1 (fixture): baseline active, BOOT_ENABLED=1'
  ]) {
    live += record(stage);
    b.setVlan(live + record('Sync NODE1: 2026-12-04 12:06:11 [INFO] ✓ Copied a single file'));
    await b.poll('running');
    assert.ok(b.el('updateLogLine').textContent.includes(stage), stage);
  }
  b.setVlan(live + record('Undo Update is available until the router reboots') +
    record('MerVLAN update completed successfully with warnings. Undo Update is available until the router reboots;', 'WARN'));
  await b.poll('running');
  assert.equal(b.request().token, token, 'current-run log success is advisory');
  await b.poll('complete', { message: 'Update completed.' });
  assert.equal(b.request(), null);
  assert.equal(b.run('updateFlowState'), 'success');
  assert.equal(b.el('updateOperationSummary').style.display, 'none');
  assert.equal(b.el('updateLogLine').textContent, 'Update completed');
  assert.equal(b.el('updateStatusText').textContent, '');
  assert.match(b.el('updateUndoStatus').textContent, /available.*reboots.*backup taken after Repair/);
  assert.match(b.el('updateCompletionWarnings').textContent, /reported warnings/);
  assert.equal(b.el('activeUpdateWarning').style.display, 'none');
  assert.equal(b.el('refreshNowBtn').style.display, 'inline-block');
  b.run('refreshMaintenancePage()');
  assert.equal(b.info.parentReloads, 1);
  b.run('selectVersionModalTab("restore")');
  assert.equal(b.info.restores, 1);
  assert.equal(b.output.length, 1);
}
console.log('PASS: correlated terminal authority, dynamic stages, timeout, retry and Restore access');

{
  const b = browser();
  b.open();
  await b.run('checkForUpdates()');
  b.sameTab.parent.result = false;
  await b.submit();
  assert.equal(b.request(), null);
  assert.equal(b.run('updateFlowState'), 'failed');
  assert.equal(b.el('versionRestoreTab').disabled, false);
  b.sameTab.parent.result = new Error('transport uncertain');
  await b.submit();
  assert.equal(b.run('updateFlowState'), 'unknown');
  const token = b.request().token;
  const stale = deferred();
  b.setRoute(path => path.startsWith('tmp/progress/') ? stale.promise : undefined);
  b.run('startUpdateLogPolling(true)');
  b.run('forceCloseVersionModal()');
  assert.equal(b.el('activeUpdatePageWarning').style.display, 'block');
  b.setRoute(() => undefined);
  b.open();
  await settle();
  await b.poll('failed', { message: 'Dispatcher reported failure' });
  assert.equal(b.request(), null);
  assert.equal(b.run('updateFlowState'), 'failed');
  assert.equal(b.el('updateLogLine').textContent, 'Dispatcher reported failure');
  assert.equal(b.el('toggleChangelogBtn').disabled, false);
  assert.equal(b.el('activeUpdateWarning').style.display, 'none');
  assert.equal(b.el('versionRestoreTab').disabled, false);
  assert.equal(b.output.length, 2);
  b.sameTab.parent.result = true;
  await b.run('checkForUpdates()');
  await b.submit();
  const newer = b.request().token;
  assert.notEqual(newer, token);
  stale.resolve(response({ token, action: 'updateref_vlanmgr', state: 'complete' }));
  await settle();
  assert.equal(b.request().token, newer);
}
console.log('PASS: explicit rejection, transport uncertainty, stale poll and matching failure');

{
  const old = [];
  const b = browser({ parent: { MVM_SEQUENTIAL_UPDATE: 0, MVM_exec: (...args) => { old.push(args); } } });
  b.open();
  await b.run('checkForUpdates()');
  assert.equal(b.el('updateRepairMode').options[1].disabled, true);
  b.mode('full');
  await b.submit();
  assert.equal(old.length, 0);
  assert.match(b.el('updateStatusText').textContent, /Refresh the router page/);
  b.mode('off');
  await b.submit();
  assert.equal(old.length, 0);
  assert.equal(b.request(), null);
}
console.log('PASS: parent must support correlated Update submission in all Repair modes');

for (const logPolicy of ['keep', 'clear']) {
  const token = '0123456789ab';
  const b = browser();
  const request = {
    token, ref: 'refs/tags/v3.0', channel: 'main', mode: 'off', logPolicy,
    startedAt: b.sameTab.clock.now, canonical: false,
    baselines: { vlan: { empty: false, first: historical.trimEnd(), tail: historical.trimEnd() } }
  };
  b.sameTab.storage.set(key, JSON.stringify(request));
  const reconnect = browser(b.sameTab);
  reconnect.open();
  await settle();
  assert.equal(reconnect.request().token, token, 'historical completion does not settle a legacy request');
  assert.equal(reconnect.el('versionRestoreTab').disabled, true);
  await reconnect.submit();
  reconnect.run('refreshMaintenancePage()');
  assert.equal(reconnect.output.length, 0);
  assert.equal(reconnect.info.parentReloads, 0);

  const failure = '2026-12-04 12:06:01 [ERROR] Update failed in stage: fixture (no backup restore needed)\n';
  const success = '2026-12-04 12:06:01 [WARN] MerVLAN update completed successfully with warnings. Review the named warning entries above.\n';
  reconnect.setVlan(logPolicy === 'keep'
    ? 'Unrelated log with no retained history\n' + success
    : 'Unrelated log without a Clear boundary\n' + failure);
  await reconnect.poll();
  assert.equal(reconnect.request().token, token, 'terminal text without a trusted boundary is advisory');

  reconnect.setVlan(logPolicy === 'keep' ? historical + success :
    '2026-12-04 12:06:00 [INFO] Existing MerVLAN log history cleared by update policy; complete update log begins here\n' + failure);
  await reconnect.poll();
  assert.equal(reconnect.request(), null);
  assert.equal(reconnect.el('versionRestoreTab').disabled, false);
  assert.equal(reconnect.el('activeUpdateWarning').style.display, 'none');
  assert.ok(!reconnect.info.requests.some(path => path.startsWith('tmp/progress/')));
  if (logPolicy === 'keep') {
    assert.equal(reconnect.el('updateLogLine').textContent, 'Legacy Update log reports completion');
    assert.match(reconnect.el('updateUndoStatus').textContent, /unknown/);
    assert.match(reconnect.el('updateCompletionWarnings').textContent, /reported warnings/);
  } else {
    assert.equal(reconnect.el('updateStatusText').textContent, 'Legacy Update log reports failure');
    assert.match(reconnect.el('updateLogLine').textContent, /Update failed in stage: fixture/);
  }
  reconnect.run('refreshMaintenancePage()');
  assert.equal(reconnect.info.parentReloads, 1);
  assert.equal(reconnect.output.length, 0);
}
console.log('PASS: saved legacy OFF reconnects and settles from its log boundary without resubmitting');

for (const [undo, logUnavailable] of [['unavailable', false], ['unknown', false], ['unknown', true]]) {
  const b = browser();
  b.open();
  await b.run('checkForUpdates()');
  await b.submit();
  if (logUnavailable) b.setRoute(path => path.endsWith('vlan_manager.json') ? response('', 503) : undefined);
  b.setVlan(historical + (undo === 'unavailable'
    ? '2026-12-04 12:06:05 [WARN] Update completed without a temporary Undo Update shortcut\n'
    : ''));
  await b.poll('complete');
  assert.equal(b.request(), null);
  assert.equal(b.el('updateLogLine').textContent, 'Update completed');
  assert.match(b.el('updateUndoStatus').textContent, new RegExp(undo));
  assert.doesNotMatch(b.el('updateUndoStatus').textContent, /until the router reboots/);
}
console.log('PASS: canonical completion with explicit Undo failure, historical logs or unavailable VLAN data');

{
  const b = browser();
  b.open();
  b.el('clearLogsBeforeUpdate').checked = true;
  await b.run('checkForUpdates()');
  await b.submit();
  b.setVlan('2026-12-04 12:06:00 [INFO] Existing MerVLAN log history cleared by update policy; complete update log begins here\n' +
    '2026-12-04 12:06:01 [INFO] Validating staged files\n');
  await b.poll('running');
  assert.match(b.el('updateLogLine').textContent, /Validating staged files/);
  assert.ok(!b.info.requests.some(path => path.endsWith('-repair.json')));
}

for (const mode of ['adaptive', 'full']) {
  const b = browser();
  const keep = '2026-12-04 12:06:00 [INFO] Update log policy: preserving existing history (subject to configured log limits)\n';
  const stage = '2026-12-04 12:06:01 [INFO] Validating staged files\n';
  const oldKeep = keep.replace('12-04', '12-02');
  const oldStage = stage.replace('12-04', '12-02');
  b.open();
  b.mode(mode);
  b.el('clearLogsBeforeUpdate').checked = true;
  b.setVlan(oldKeep + oldStage + historical + '2026-12-03 12:00:01 [INFO] Later log line\n');
  await b.run('checkForUpdates()');
  await b.submit();

  const repair = '[mervlan-lean] ADMISSION elapsed=12s standalone Repair admitted for selected-source\n' +
    (mode === 'adaptive'
      ? '[mervlan-lean] SELECT elapsed=13s files=44 replacements=0 bytes=0\n' +
        '[mervlan-lean] SUCCESS elapsed=15s files=44 replaced=0 verified no-op\n'
      : '[mervlan-lean] PUBLISH elapsed=55s replaced=44 verified=44/44\n' +
        '2026-12-04 12:05:55 [mervlan-lean] SUCCESS elapsed=60s files=44 backup=repair-1 replaced=44\n');
  b.setRepair('SUCCESS', mode === 'adaptive' ? 'No replacements were needed.' : 'Repair replaced 44 files.');
  b.setVlan('');
  await b.poll('running');
  assert.match(b.el('updateLogLine').textContent, mode === 'adaptive' ? /No replacements/ : /replaced 44/);

  b.setVlan(oldKeep + oldStage);
  await b.poll('running');
  assert.doesNotMatch(b.el('updateLogLine').textContent, /Validating staged files/);
  b.setVlan(repair + oldKeep + oldStage);
  await b.poll('running');
  assert.doesNotMatch(b.el('updateLogLine').textContent, /Validating staged files/);

  const replacement = repair + '2026-12-04 12:05:58 [INFO] Update node preflight passed on attempt 1\n' + keep;
  b.setVlan(replacement + keep + stage);
  await b.poll('running');
  assert.doesNotMatch(b.el('updateLogLine').textContent, /Validating staged files/);
  b.setVlan(replacement + stage);
  b.setRoute(path => path.endsWith('vlan_manager.json') ? response('', 503) : undefined);
  await b.poll('running');
  assert.doesNotMatch(b.el('updateLogLine').textContent, /Validating staged files/);
  b.setRoute(() => undefined);
  await b.poll('running');
  assert.match(b.el('updateLogLine').textContent, /Validating staged files/);
  assert.ok(b.request(), 'sequential handoff only supplies advisory progress');
}
console.log('PASS: sequential Clear logs handoff for Adaptive no-op and Full');

{
  const missing = browser();
  missing.open();
  await missing.run('checkForUpdates()');
  missing.setRoute(path => path.endsWith('vlan_manager.json') ? response('', 503) : undefined);
  await missing.submit();
  missing.setRoute(() => undefined);
  missing.setVlan(historical + '2026-12-03 12:00:01 [INFO] Validating staged files\n');
  await missing.poll('running');
  assert.match(missing.el('updateLogLine').textContent, /Waiting for current-run/);
  missing.setVlan(historical + '2026-12-03 12:00:01 [INFO] Validating staged files\n' +
    '2026-12-04 12:00:00 [INFO] Public install refreshed\n');
  await missing.poll('running');
  assert.match(missing.el('updateLogLine').textContent, /Public install refreshed/);

  const cancelled = browser();
  cancelled.open();
  await cancelled.run('checkForUpdates()');
  const beforeSubmit = deferred();
  cancelled.setRoute(path => path.endsWith('vlan_manager.json') ? beforeSubmit.promise : undefined);
  const preparing = cancelled.submit();
  cancelled.run('forceCloseVersionModal()');
  cancelled.open();
  beforeSubmit.resolve(response(historical));
  await preparing;
  assert.equal(cancelled.output.length, 0);
  assert.equal(cancelled.request(), null);
}
console.log('PASS: clear-log boundaries, failed initial baseline recovery and pre-submission cancellation');


{
  const b = browser();
  const tokens = [];
  b.sameTab.parent.MVM_listBackups = token => { tokens.push(token); return true; };
  const submit = 'startMaintenanceOperation({ parentMethod: "MVM_listBackups", operation: "inventory" })';
  const refused = deferred();
  b.setRoute(path => path.endsWith('maintenance_result.json') ? response(null, 404) :
    path.endsWith('/' + tokens[0] + '.json') ? refused.promise : undefined);
  assert.equal(b.run(submit), true);
  await settle();
  b.run('refreshMaintenancePage()');
  assert.equal(b.info.parentReloads, 0);
  assert.equal(b.run('maintenanceBusy'), true, 'missing result is not proof of refusal');
  refused.resolve(response({
    request_token: tokens[0], action: 'backupinventory_vlanmgr', status: 'busy',
    message: 'Another action is already running; try again after it finishes.'
  }));
  await settle();
  assert.equal(b.run('maintenanceBusy'), false);
  assert.deepEqual(b.info.status.at(-1), ['Another action is already running; try again after it finishes.', 'warning']);
  b.setRoute(path => path.endsWith('maintenance_result.json') ?
    response({ request_token: tokens.at(-1), state: 'success' }) : undefined);
  assert.equal(b.run(submit), true);
  await settle();
  assert.equal(tokens.length, 2);
  assert.notEqual(tokens[0], tokens[1]);
  assert.equal(b.info.restores, 1);
  b.run('refreshMaintenancePage()');
  assert.equal(b.info.parentReloads, 1);
  const refreshed = browser(b.sameTab);
  const submitted = [];
  refreshed.sameTab.parent.MVM_triggerAsync = action => {
    submitted.push(action);
    return Promise.resolve({ accepted: true, transportState: 'load' });
  };
  assert.equal(await refreshed.run('runMacRefresh()'), true);
  assert.deepEqual(submitted, ['macrefresh_vlanmgr']);
  for (const id of ['refreshNowBtn', 'maintenanceRefreshBtn']) {
    assert.match(ui, new RegExp('id="' + id + '" onclick="refreshMaintenancePage\\(\\)"'));
  }
  assert.match(asp, /index\.html\?mvm_load=.*MVM_WEB_LOAD_NONCE/);
}
console.log('PASS: correlated inventory refusal, retry, guarded parent refresh and fresh iframe action submission');

for (const [parentMethod, operation, action, payload] of [
  ['MVM_createBackup', 'create', 'manualbackup_vlanmgr', 'tag1'],
  ['MVM_deleteBackup', 'delete', 'deletebackup_vlanmgr', 'mervlan.manual.backup.20260101-120000.tag1.tar.gz'],
  ['MVM_deleteAllBackups', 'delete-all', 'deleteallbackups_vlanmgr', null],
  ['MVM_restoreBackup', 'restore', 'restorebackup_vlanmgr', 'mervlan.backup.20260101-120000.tar.gz'],
  ['MVM_undoRestore', 'undo-restore', 'undorestore_vlanmgr', null],
  ['MVM_undoUpdate', 'undo-update', 'undoupdate_vlanmgr', null]
]) {
  const b = browser();
  const tokens = [];
  b.sameTab.parent[parentMethod] = token => { tokens.push(token); return true; };
  const busyMessage = 'Another action is already running; try again after it finishes.';
  b.setRoute(path => {
    if (path.endsWith('maintenance_result.json')) return response({ request_token: 'stale-previous-token', state: 'success' });
    if (tokens[0] && path.endsWith('/' + tokens[0] + '.json')) {
      return response({ request_token: tokens[0], action, status: 'busy', message: busyMessage });
    }
    return undefined;
  });
  const payloadArg = payload === null ? 'null' : JSON.stringify(payload);
  assert.equal(b.run(`startMaintenanceOperation({ parentMethod: "${parentMethod}", payload: ${payloadArg}, operation: "${operation}" })`), true);
  await settle();
  assert.equal(b.run('maintenanceBusy'), false, `${operation} cleared maintenanceBusy on correlated busy ack`);
  assert.deepEqual(b.info.status.at(-1), [busyMessage, 'warning'], `${operation} surfaced correlated busy warning`);
}
console.log('PASS: correlated busy refusals settle promptly for all maintenance actions');
