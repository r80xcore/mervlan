// GROUP=NODES WEBUI
// COLLISION=0
// Actual viewer script in an isolated DOM/transport harness; no browser/network.
import assert from 'node:assert/strict';
import fs from 'node:fs';
import vm from 'node:vm';
import {webcrypto} from 'node:crypto';
const root=new URL('../../../',import.meta.url);
const html=fs.readFileSync(new URL('www/view_logs.html',root),'utf8');
const asp=fs.readFileSync(new URL('mervlan.asp',root),'utf8');
const source=html.match(/<script>([\s\S]*?)<\/script>/)[1];
let calls=[],downloaded='',downloadBlob=null,revoked=false,timers=new Map(),seq=0,send=[],confirmations=[];
class Element {
 constructor(type=''){this.type=type;this.options=[];this.value='';this.style={};this.hidden=false;this.disabled=false;this.scrollTop=0;this.clientHeight=100;this.scrollHeight=100;this.classList={toggle(){}};this.events={};}
 set textContent(v){this.text=String(v);this.options=[];if(this.type==='select')this.value='';}
 get textContent(){return this.text||'';}
 set innerHTML(v){throw new Error('markup rendering forbidden');}
 appendChild(o){this.options.push(o);if(this.type==='select'&&!this.value)this.value=o.value;}
 addEventListener(n,f){this.events[n]=f;}
 getAttribute(){return this.type;}
 setAttribute(){} remove(){} click(){downloaded=this.download;}
 contains(node){return node===this || node?.parentNode===this;}
}
const els=new Map();const get=id=>{if(!els.has(id))els.set(id,new Element(['logDevice','workerLog','refreshRate'].includes(id)?'select':''));return els.get(id);};
get('refreshRate').value='2000';const tabs=['vlanmgr','cli','boot','worker'].map(n=>new Element(n));
const docEvents={};
const doc={getElementById:get,querySelectorAll:()=>tabs,createElement:n=>new Element(n),addEventListener(n,f){docEvents[n]=f;},body:new Element()};
const config={General:{IS_NODE:'0'},Nodes:{NODE1:'198.51.100.10',NODE2:'none',NODE_SSH_PORT:'22'}};
const fp='SHA256:'+'A'.repeat(43);
const snapshot=`NL1 manual 1 198.51.100.10 none 22 ${fp} 1796800000\nNL1\n@NL1 apply ok 100-1 complete\napply <img>\n\n@NL1 end apply ok\n@NL1 manager shortened - -\nfragment\nordinary <script>\n\n@NL1 end manager ok\n@NL1 boot empty - -\n\n@NL1 end boot ok\n@NL1 done\n`;
const reply=(body,status=200)=>({ok:status===200,status,text:async()=>body,json:async()=>JSON.parse(body)});
let fetcher=async url=>url==='settings/settings.json'?reply(JSON.stringify(config)):url.includes('/node_logs/')?reply(snapshot):reply('MAIN log');
let selectedText=null;
const win={getSelection:()=>selectedText,crypto:webcrypto,opener:{closed:false,parent:{MVM_nodeLogAsync:a=>{send.push(a);return {accepted:true};}}},confirm:m=>{confirmations.push(m);return true;},addEventListener(){}};
const timeoutDelays=new Map();
let now=Date.now();class FakeDate extends Date {static now(){return now;}}
const ctx=vm.createContext({document:doc,window:win,AbortController,Uint8Array,Date:FakeDate,Blob,URL:{createObjectURL:blob=>{downloadBlob=blob;return 'blob:fixture';},revokeObjectURL:()=>{revoked=true;}},fetch:(u,o)=>{calls.push([u,o.cache]);return fetcher(u);},setTimeout:(fn,ms)=>{if(ms<=750){now+=ms;queueMicrotask(fn);}else {timers.set(++seq,fn);timeoutDelays.set(seq,ms);}return seq;},clearTimeout:id=>{timers.delete(id);timeoutDelays.delete(id);},setInterval:(fn,ms)=>{timers.set(++seq,fn);return seq;},clearInterval:id=>timers.delete(id),console});
vm.runInContext(source,ctx);const run=code=>vm.runInContext(code,ctx);
const flush=()=>new Promise(r=>setImmediate(r));const pass=s=>console.log('PASS:',s);
assert.match(html, /id="downloadNode" disabled/);
await run('refreshDevices()');assert.equal(get('logDevice').options.length,2);
run('setupAutoRefresh()');assert.ok(run('refreshInterval'));await run('loadLog()');assert.equal(get('logContent').textContent,'MAIN log');
// All MAIN categories use the actual displayed response, with the selected
// worker job/node/channel frozen at render time. No HTML or placeholder export.
const job='sync-123', workerBase=job+'/node_2/';
const index={format_version:1,jobs:[{job,phase:'sync',node_id:'2',state:'ok',cli:workerBase+'cli.json',vlan:workerBase+'vlan.json',stdout:workerBase+'stdout.json',ssh:workerBase+'ssh.log'}]};
fetcher=async u=>u==='settings/settings.json'?reply(JSON.stringify(config)):u.endsWith('node_workers/index.json')?reply(JSON.stringify(index)):u.includes('/node_logs/')?reply(snapshot):reply('MAIN <b>log</b> '+u);
for(const category of ['vlanmgr','cli','boot','worker']){
 run(`switchTab('${category}')`);await run('loadLog(true)');
 assert.equal(get('downloadNode').hidden,false);assert.equal(get('downloadNode').disabled,false);
 run('downloadLog()');await flush();assert.match(downloaded,new RegExp('^MerVLAN_MAIN_'+category+(category==='worker'?'_sync-123_node_2_cli':'')+'_.*\\.log$'));
 assert.equal(await downloadBlob.text(),get('logContent').textContent);assert.equal(revoked,true);
}
get('workerLog').value=workerBase+'ssh.log';get('workerLog').events.change.call(get('workerLog'));await flush();run('downloadLog()');await flush();assert.match(downloaded,/^MerVLAN_MAIN_worker_sync-123_node_2_ssh_/);assert.equal(await downloadBlob.text(),get('logContent').textContent);
// Pause an older worker response, select a different channel, then settle it.
let releaseWorker;fetcher=u=>u.endsWith('node_workers/index.json')?Promise.resolve(reply(JSON.stringify(index))):u.endsWith('/ssh.log')?new Promise(r=>releaseWorker=r):Promise.resolve(reply('new worker channel'));
const staleWorker=run('loadLog()');await flush();get('workerLog').value=workerBase+'vlan.json';get('workerLog').events.change.call(get('workerLog'));await flush();releaseWorker(reply('obsolete ssh'));await staleWorker;run('downloadLog()');await flush();assert.match(downloaded,/^MerVLAN_MAIN_worker_sync-123_node_2_vlan_/);assert.equal(await downloadBlob.text(),'new worker channel');
for(const category of ['vlanmgr','cli','boot','worker']){
 for(const body of [reply(''),reply('',404),null]){
  fetcher=async u=>u.endsWith('node_workers/index.json')?reply(JSON.stringify(index)):body??Promise.reject(new Error('fixture error'));
  run(`switchTab('${category}')`);await run('loadLog(true)');assert.equal(get('downloadNode').disabled,true);
  const previous=downloadBlob;run('downloadLog()');assert.equal(downloadBlob,previous);
 }
}
fetcher=async u=>u.endsWith('node_workers/index.json')?reply(JSON.stringify({format_version:1,jobs:[]})):reply('');await run('loadLog(true)');assert.equal(get('downloadNode').disabled,true);assert.match(get('logContent').textContent,/No worker logs/);
pass('all four MAIN downloads, worker channel filename, stale worker response, empty/missing/error placeholders');
fetcher=async u=>u==='settings/settings.json'?reply(JSON.stringify(config)):u.includes('/node_logs/')?reply(snapshot):reply('MAIN log');
run("switchTab('cli'); switchDevice('NODE1')");await flush();assert.equal(run('currentLog'),'vlanmgr');assert.equal(run('refreshInterval'),null);assert.ok(tabs[1].hidden&&tabs[3].hidden);assert.ok(get('logContent').textContent.includes('apply <img>'));assert.ok(get('logContent').textContent.includes('ordinary <script>'));assert.ok(!get('logContent').textContent.includes('\nfragment\n'));assert.equal(get('downloadNode').disabled,false);pass('device, tabs, no timer, text-only rendering and shortened leading fragment');
run('downloadLog()');await flush();assert.match(downloaded,/^MerVLAN_NODE1_vlanmgr_.*\.log$/);assert.equal(revoked,true);assert.match(await downloadBlob.text(),/Historical manual pull: .*198\.51\.100\.10.*SHA256:.*not live identity verification/);assert.match(await downloadBlob.text(),/apply <img>/);
run("switchTab('boot')");await flush();assert.match(get('logContent').textContent,/empty/);assert.equal(get('downloadNode').disabled,true);run("switchDevice('MAIN')");await flush();assert.equal(run('currentLog'),'boot');assert.ok(run('refreshInterval'));assert.ok(tabs.every(t=>!t.hidden));pass('Boot preserved and MAIN refresh restored, placeholder download disabled');
for(const fail of [false,true]){let settle;fetcher=u=>u.includes('boot_wrap')?new Promise((res,rej)=>settle=()=>fail?rej(new Error('stale')):res(reply('stale success'))):Promise.resolve(u==='settings/settings.json'?reply(JSON.stringify(config)):u.includes('/node_logs/')?reply(snapshot):reply('new MAIN'));const stale=run('loadLog()');await flush();run("switchTab('vlanmgr')");await flush();settle();await stale;assert.equal(get('logContent').textContent,'new MAIN');run("switchTab('boot')");await flush();settle();await flush();}pass('stale MAIN success and error discarded');
fetcher=async u=>u==='settings/settings.json'?reply(JSON.stringify(config)):u.includes('/node_logs/')?reply(snapshot):reply('MAIN log');run("switchDevice('NODE1'); switchTab('vlanmgr')");await flush();run('isUserSelecting=true; resumeSelectionLater()');for(const fn of [...timers.values()])fn();assert.equal(run('refreshInterval'),null);pass('NODE selection resume does not create periodic refresh');
fetcher=async u=>u==='settings/settings.json'?reply(JSON.stringify(config)):u.includes('/node_log_actions/')?reply(JSON.stringify({request_token:send.at(-1).split('_vrt_')[1],action:send.at(-1),status:'error',message:'fixture failure'})):u.includes('/node_logs/')?reply(snapshot):reply('MAIN log');await run('loadLog(true)');const good=get('logContent').textContent;await run('nodeLogAction(false)');assert.equal(send.length,1);assert.equal(get('logContent').textContent,good);assert.match(get('nodeStatus').textContent,/Failure:/);assert.match(get('nodeProvenance').textContent,/Historical manual pull:/);assert.equal(get('downloadNode').disabled,false);run('downloadLog()');await flush();assert.match(await downloadBlob.text(),/Historical manual pull:/);assert.ok((await downloadBlob.text()).endsWith(good));pass('correlated failure retains historical log, provenance and download');
let ackResolve;fetcher=async u=>u==='settings/settings.json'?reply(JSON.stringify(config)):u.includes('/node_log_actions/')?new Promise(r=>ackResolve=r):u.includes('/node_logs/')?reply(snapshot):reply('MAIN log');let action=run('nodeLogAction(false)');await flush();run("switchDevice('MAIN')");await flush();ackResolve(reply(JSON.stringify({request_token:send.at(-1).split('_vrt_')[1],action:send.at(-1),status:'ok',message:'old ack'})));await action;assert.equal(get('logContent').textContent,'MAIN log');assert.ok(!get('nodeStatus').textContent.includes('old ack'));pass('ack after device switch cannot replace active view');
fetcher=async u=>u==='settings/settings.json'?reply(JSON.stringify(config)):u.includes('/node_log_actions/')?reply('',404):u.includes('/node_logs/')?reply(snapshot):reply('MAIN log');run("switchDevice('NODE1')");await flush();await run('nodeLogAction(true)');assert.match(get('nodeStatus').textContent,/Unknown completion/);assert.match(confirmations.at(-1),/Actual remote logs are untouched/);assert.equal(get('downloadNode').disabled,false);pass('Clear confirmation and bounded unknown completion');
config.Nodes.NODE1='198.51.100.11';await run('loadLog(true)');assert.match(get('logContent').textContent,/identity mismatch/);assert.equal(get('downloadNode').disabled,true);win.opener.closed=true;await run('nodeLogAction(false)');assert.match(get('nodeStatus').textContent,/transport unavailable/);assert.ok(calls.every(c=>c[1]==='no-store'));pass('identity mismatch hidden, closed opener, no-store reads');
const ac=vm.createContext({MVM_ALLOWED_ACTIONS:new Set(),_mvmLast:{},MVM_execAsync:(...args)=>args});vm.runInContext(asp.slice(asp.indexOf('function _mvmPrepareAction('),asp.indexOf('function MVM_execAsync(')),ac);vm.runInContext(asp.slice(asp.indexOf('function MVM_nodeLogAsync('),asp.indexOf('function MVM_triggerVerifiedAsync(')),ac);for(const action of ['pulllogs_vlanmgr_n0_vrt_aa','pulllogs_vlanmgr_n11_vrt_aa','pulllogs_vlanmgr_n1_vrt_AA','pulllogs_vlanmgr_n1_vrt_aa\n','pulllogs_vlanmgr_clear_vrt_a'])assert.equal(ac._mvmPrepareAction(action,null,{}).accepted,false);const wire='pulllogs_vlanmgr_n10_vrt_aabb';assert.equal(ac._mvmPrepareAction(wire,null,{}).accepted,true);assert.equal(JSON.stringify(ac.MVM_nodeLogAsync(wire)),JSON.stringify([wire,null,{loading:false,skipRefresh:true,waitSec:0,minLoadingMs:0}]));pass('actual ASP closed grammar and null-payload transport options');

// Actual selection event handlers: native touch and mouse share pointer events.
// A selected range survives the grace period until copied or deselected.
win.opener.closed=false;config.Nodes.NODE1='198.51.100.10';
fetcher=async u=>u==='settings/settings.json'?reply(JSON.stringify(config)):u.includes('/node_logs/')?reply(snapshot):reply('MAIN log');
run("switchDevice('MAIN'); switchTab('vlanmgr'); setupSelectionSupport()");await flush();
const log=get('logContent'), select=get('logDevice');
const optionBefore=select.options[1];await run('refreshDevices()');assert.equal(select.options[1],optionBefore);assert.equal(select.events.focus,undefined);
pass('native selector options unchanged for identical settings; no focus rebuild');
function fireGrace(){const id=run('selectionTimer');assert.ok(id);assert.equal(timeoutDelays.get(id),2000);const fn=timers.get(id);timers.delete(id);timeoutDelays.delete(id);fn();}
let resolveOld;fetcher=u=>new Promise(r=>resolveOld=r);const old=run('loadLog()');await flush();
log.events.pointerdown();assert.equal(run('refreshInterval'),null);
selectedText={isCollapsed:false,anchorNode:{parentNode:log},focusNode:{parentNode:log}};
docEvents.selectionchange();docEvents.pointerup();fireGrace();assert.equal(run('isUserSelecting'),true);assert.equal(run('refreshInterval'),null);
docEvents.copy();fireGrace();assert.equal(run('isUserSelecting'),false);assert.ok(run('refreshInterval'));
resolveOld(reply('obsolete response from before selection'));await old;assert.notEqual(log.textContent,'obsolete response from before selection');
pass('selected text held past two seconds, copy resumes after grace, in-flight refresh invalidated');
log.events.pointerdown();docEvents.selectionchange();docEvents.pointercancel();fireGrace();assert.equal(run('refreshInterval'),null);
selectedText=null;docEvents.selectionchange();fireGrace();assert.ok(run('refreshInterval'));
log.events.pointerdown();docEvents.pointerup();fireGrace();assert.ok(run('refreshInterval'));
pass('touch cancellation, deselection and plain tap resume after two seconds');
fetcher=async u=>u==='settings/settings.json'?reply(JSON.stringify(config)):u.includes('/node_logs/')?reply(snapshot):reply('MAIN log');
log.events.pointerdown();docEvents.pointerup();const expiredGrace=timers.get(run('selectionTimer'));run("switchDevice('NODE1')");await flush();expiredGrace();assert.equal(run('refreshInterval'),null);assert.equal(run('isUserSelecting'),false);
pass('view switch invalidates old grace timer and never restarts polling on NODE');

// R3: provenance is collapsed, MAIN timestamp is hidden for cached views.
fetcher=async u=>u==='settings/settings.json'?reply(JSON.stringify(config)):u.includes('/node_logs/')?reply(snapshot):reply('MAIN log');
await run('loadLog(true)');assert.equal(get('mainStatus').hidden,true);assert.equal(get('nodeDetails').hidden,false);assert.match(get('nodeSummary').textContent,/Last pulled: .*Cached/);assert.match(get('nodeProvenance').textContent,/SHA256:.*not live identity verification/);assert.equal(get('nodeStatus').textContent,'');
run("switchDevice('MAIN')");await flush();assert.equal(get('nodeDetails').hidden,true);assert.equal(get('mainStatus').hidden,false);run("switchDevice('NODE1')");await flush();
pass('compact cached summary, complete expandable provenance and MAIN timestamp isolation');
// Refuse a new pull if the same runtime marker used by index.html reports Apply.
for(const action of ['apply_vlanmgr','executenodes_vlanmgr','executenodesonly_vlanmgr']){
 const count=send.length;
 fetcher=async u=>u==='settings/settings.json'?reply(JSON.stringify(config)):u.includes('vlan_action_status.json')?reply(JSON.stringify({state:'running',action})):u.includes('/node_logs/')?reply(snapshot):reply('MAIN log');
 await run('nodeLogAction(false)');assert.equal(send.length,count);assert.match(get('nodeStatus').textContent,/Apply is active/);assert.equal(get('downloadNode').disabled,false);
}
pass('known Apply marker blocks new Pull without dispatch or cache modification');
// Acknowledgement alone is not proof of freshness. Exact token/action still required.
let cacheBody=snapshot;
const okAck=()=>reply(JSON.stringify({request_token:send.at(-1).split('_vrt_')[1],action:send.at(-1),status:'ok',message:'Historical node logs cached.'}));
fetcher=async u=>u==='settings/settings.json'?reply(JSON.stringify(config)):u.includes('vlan_action_status.json')?reply('',404):u.includes('/node_log_actions/')?okAck():u.includes('/node_logs/')?reply(cacheBody):reply('MAIN log');
await run('loadLog(true)');await run('nodeLogAction(false)');assert.match(get('nodeStatus').textContent,/fresh snapshot was not confirmed/);assert.equal(run('snapshotEpoch'),1796800000);
cacheBody=snapshot.replace('1796800000','1796800001');await run('nodeLogAction(false)');assert.equal(get('nodeStatus').textContent,'Snapshot loaded.');assert.equal(run('snapshotEpoch'),1796800001);
cacheBody=snapshot;await run('nodeLogAction(false)');assert.match(get('nodeStatus').textContent,/fresh snapshot was not confirmed/);assert.equal(run('snapshotEpoch'),1796800001);
const saved=get('logContent').textContent;
fetcher=async u=>u==='settings/settings.json'?reply(JSON.stringify(config)):u.includes('vlan_action_status.json')?reply('',404):u.includes('/node_log_actions/')?okAck():Promise.reject(new Error('temporary fetch failure'));
await run('nodeLogAction(false)');assert.match(get('nodeStatus').textContent,/fresh snapshot was not confirmed/);assert.equal(get('logContent').textContent,saved);assert.equal(run('snapshotEpoch'),1796800001);
assert.ok(calls.filter(c=>c[0].includes('/node_logs/')||c[0].includes('/node_log_actions/')).every(c=>/\?_=[0-9]+$/.test(c[0])));
pass('acknowledged pull distinguishes unchanged, newer, regressing and temporarily unreadable snapshot; cache-busted reads');
// A settings 404 must not be interpreted as confirmation of cache removal.
let reads=0;
fetcher=async u=>u==='settings/settings.json'? (++reads===1?reply(JSON.stringify(config)):reply('',404)):u.includes('/node_log_actions/')?okAck():reply('',404);
await run('nodeLogAction(true)');assert.match(get('nodeStatus').textContent,/cache removal not confirmed/);
pass('clear acknowledgement does not mistake missing settings for removed cache');

fetcher=async u=>u==='settings/settings.json'?reply(JSON.stringify(config)):u.includes('/node_log_actions/')?okAck():reply('',404);
await run('nodeLogAction(true)');assert.match(get('nodeStatus').textContent,/Acknowledged:/);assert.equal(get('nodeDetails').hidden,true);assert.equal(get('downloadNode').disabled,true);
pass('clear acknowledgement with selected cache absent removes visible provenance');
