#!/usr/bin/env python3
"""NL1 host fixtures; only private paths and synthetic pins, no network."""
import base64, hashlib, json, os, pathlib, shutil, struct, subprocess, tempfile, time, sys
ROOT = pathlib.Path(__file__).resolve().parents[3]
WORKER = (ROOT/'functions/pull_node_logs.sh').read_text()
FPKEY = struct.pack('>I',11)+b'ssh-ed25519'+struct.pack('>I',32)+bytes(range(32))
KEY = base64.b64encode(FPKEY).decode()
FP = 'SHA256:'+base64.b64encode(hashlib.sha256(FPKEY).digest()).decode().rstrip('=')
HEADER = 'MERV_SSH_TRUST_V1\nversion\tnode_id\tslot\tmac\thost\tport\talgorithm\tpublic_key_b64\tfingerprint_sha256\tcreated_epoch\tupdated_epoch\n'

def check(value, label):
    if not value: raise AssertionError(label)
    print('PASS:',label,flush=True)

class Fixture:
    def __init__(self, path, shell):
        self.p=path; self.shell=shell; self.base=path/'base'; self.log=path/'runtime/logs'; self.pub=path/'public'; self.acks=self.pub/'tmp/results/node_log_actions'; self.state=path/'state'; self.remote=path/'remote'; self.runs=self.remote/'results/node_runs'; self.bin=path/'bin'; self.cache=self.log/'node_logs/NODE1.json'; self.trust=self.state/'ssh_trust/known_hosts.v1'
        for d in [self.base/'settings',self.base/'functions',self.base/'.ssh',self.log/'node_logs',self.log/'.node_logs_stage',self.acks,self.pub/'tmp/logs',self.pub/'tmp/results/actions',self.state/'ssh_trust/staging',self.remote/'logs',self.runs,self.bin,path/'locks',path/'backups']:
            d.mkdir(parents=True,exist_ok=True)
        (self.pub/'tmp/logs/node_logs').symlink_to(self.log/'node_logs')
        for f in ['lib_action_ack','lib_json','lib_owner_lock','lib_identity','lib_update_state','lib_maintenance_recovery','lib_ssh','lib_ssh_trust','lib_action_lock','lib_action_progress','log_settings']:
            shutil.copyfile(ROOT/f'settings/{f}.sh', self.base/f'settings/{f}.sh')
        self.settings=self.base/'settings/settings.json'; self.config={'General':{'IS_NODE':'0'},'Nodes':{**{f'NODE{i}':'none' for i in range(1,11)},'NODE1':'198.51.100.10','NODE_SSH_PORT':'22','NODE_SSH_USER':'admin','SSH_KEYS_INSTALLED':'1'}}; self.save()
        for f in ['vlan_manager','vlan_manager.pub']: (self.base/'.ssh'/f).write_text('fixture only\n')
        self.trust.write_text(HEADER+'\t'.join(['1','NODE1@198.51.100.10:22','1','none','198.51.100.10','22','ssh-ed25519',KEY,FP,str(int(time.time())),str(int(time.time()))])+'\n')
        for cmd in ['awk','sed','grep','wc','tr','ls','cat','head','tail','cmp','rm','mv','mkdir','rmdir','chmod','date','cut','sort','readlink','cp','sleep','basename','dirname','printf','echo','kill','[','base64','dd','find','touch','expr','uniq','xargs','env']:
            dest=shutil.which(cmd)
            if shell[0].endswith('busybox') and cmd in subprocess.check_output([shell[0],'--list'],text=True).splitlines(): dest=shell[0]
            if dest: (self.bin/cmd).symlink_to(dest)
        (self.bin/'sh').symlink_to(shell[0]); (self.bin/'openssl').symlink_to(shutil.which('openssl'))
        for cmd in ['ping','logger']:
            f=self.bin/cmd;f.write_text('#!/bin/sh\nexit 0\n');f.chmod(0o755)
        self.worker=self.base/'functions/pull_node_logs.sh'; self.worker.write_text(WORKER.replace('/tmp/mervlan_node_logs.',str(path/'diag.'))); self.worker.chmod(0o755)
        self.runner=path/'runner.sh'; self.runner.write_text(f'#!/bin/sh\nVAR_SETTINGS_LOADED=1; LOG_SETTINGS_LOADED=1; LIB_MERVQT_LOADED=1\nRESULTDIR={self.remote}/results\nMERV_NODE_STATUS_ROOT={self.runs}\nmerv_is_valid_node_id() {{ case "$1" in [1-9]|10) return 0;; *) return 1;; esac; }}\n'+(ROOT/'functions/mervlan_node_runner.sh').read_text())
        self.client=path/'fake-client'; self.client.write_text('''#!/usr/bin/python3
import os,sys,pathlib,subprocess,time
p=pathlib.Path(os.environ['FIXTURE']); args=sys.argv[1:]; mode=os.environ.get('FAKE_MODE','valid')
assert 'BatchMode=yes' in args and 'PasswordAuthentication=no' in args and 'admin@198.51.100.10' in args, args[:-1]
assert (pathlib.Path(os.environ['HOME'])/'.ssh/known_hosts').read_text() == os.environ['KNOWN']
assert sys.stdin.read()==''
(p/'calls').open('a').write('transfer\\n')
if mode=='hold':
 (p/'entered').touch()
 for _ in range(300):
  if (p/'release').exists(): break
  time.sleep(.025)
 else: sys.exit(9)
cmd=args[-1].replace('root=/tmp/mervlan_tmp','root='+str(p/'remote')).replace('runner=/jffs/addons/mervlan/functions/mervlan_node_runner.sh','runner='+str(p/'runner.sh'))
r=subprocess.run(['sh','-c',cmd],stdout=subprocess.PIPE,check=False)
body=r.stdout
if mode=='partial': sys.stdout.buffer.write(body);sys.exit(7)
if mode=='nul': body=body.replace(b'ordinary',b'ordinary\\x00')
if mode=='incomplete': body=body[:-3]
if mode=='extra': body+=b'extra\\n'
if mode=='oversize': body=b'x'*2000000
sys.stdout.buffer.write(body);sys.exit(r.returncode)
''');self.client.chmod(0o755)
        self.env={'PATH':str(self.bin),'HOME':str(path),'LC_ALL':'C','MERV_BASE':str(self.base),'LOGROOT':str(self.log),'LOCKDIR':str(path/'locks'),'PUBLIC_MERV_BASE':str(self.pub),'MERV_STATE_ROOT':str(self.state),'MERV_MAINTENANCE_RECOVERY_ROOT':str(path/'backups'),'MERV_SSH_CLIENT':str(self.client),'MERV_SSH_TIMEOUT':'12','FIXTURE':str(path),'KNOWN':f'198.51.100.10 ssh-ed25519 {KEY}\n'}
        self.runrecord('100-1',120); self.runrecord('101-2',140); self.runrecord('102-3',130)
        (self.remote/'logs/vlan_manager.log').write_text('ordinary <b>text</b>\n');(self.remote/'logs/boot_wrap.log').touch()
    def save(self): self.settings.write_text(json.dumps(self.config,indent=2)+'\n')
    def runrecord(self,run,epoch,node=1,state='complete',extra=''):
        d=self.runs/run;d.mkdir(exist_ok=True)
        (d/'vlan.log').write_text(f'run {run}\n'); (d/'node_1.status').write_text(f'format_version=1\nrun_id={run}\nnode_id={node}\nstate={state}\npid=1\nproc_start_time=1\nstarted_epoch=100\ncompleted_epoch={epoch}\nexit_code={0 if state=="complete" else 1}\nreason=complete\n'+extra)
    def run(self,*args,mode='valid',wait=True):
        proc=subprocess.Popen([*self.shell,str(self.worker),*args],env={**self.env,'FAKE_MODE':mode},stdout=subprocess.PIPE,stderr=subprocess.PIPE)
        if not wait:return proc
        out,err=proc.communicate(timeout=25);return proc.returncode,out,err
    def ack(self,token):return json.loads((self.acks/(token+'.json')).read_text())
    def pull(self,token,mode='valid',ok=True):
        rc,o,e=self.run('manual','1',token,mode=mode)
        ack=self.ack(token)
        assert (rc==0)==ok and ack['status']==('ok' if ok else 'error'),(rc,o,e,ack)
        return ack
    def clear_all(self):
        return subprocess.run([*self.shell,'-c','. "$MERV_BASE/settings/log_settings.sh"; log_clear_all'],env=self.env,capture_output=True,timeout=10)
    def hold(self,token):
        for name in ['entered','release']: (self.p/name).unlink(missing_ok=True)
        proc=self.run('manual','1',token,mode='hold',wait=False)
        for _ in range(300):
            if (self.p/'entered').exists():return proc
            if proc.poll() is not None:raise AssertionError(('early exit',proc.communicate(),self.ack(token)))
            time.sleep(.025)
        proc.kill();raise AssertionError('no mock SSH arrival')
    def finish(self,proc):
        (self.p/'release').touch();return proc.communicate(timeout=20)

def qualify(f):
    f.pull('aa'); original=f.cache.read_bytes(); check(b'@NL1 apply ok 101-2 complete' in original and b'ordinary <b>text</b>' in original and b'@NL1 boot empty' in original,'actual worker + canonical status + pinned mock SSH / buffered fallback')
    check((f.p/'calls').read_text()=='transfer\n','one content transfer')
    for i,mode in enumerate(['partial','nul','incomplete','extra','oversize']):
        f.pull(f'b{i}',mode,False);check(f.cache.read_bytes()==original,mode+' rejected; old cache preserved')
    check(f.run('manual','11','ff')[0]!=0 and f.run('manual','1','Z!')[0]!=0,'closed worker grammar')
    f.config['General']['IS_NODE']='1';f.save();check(f.run('manual','1','ac')[0]!=0,'NODE identity refused');f.config['General']['IS_NODE']='0';f.save()
    f.trust.rename(f.trust.with_suffix('.save'));f.pull('ad',ok=False);f.trust.with_suffix('.save').rename(f.trust);check(f.cache.read_bytes()==original,'missing trust fails closed')
    f.runrecord('103-4',140);f.pull('ae');check(b'@NL1 apply unavailable' in f.cache.read_bytes() and b'ordinary' in f.cache.read_bytes(),'tie unavailable; Manager retained');shutil.rmtree(f.runs/'103-4')
    f.runrecord('104-5',500,extra='unexpected=1\n');f.pull('af');check(b'@NL1 apply unavailable' in f.cache.read_bytes(),'canonical invalid winner not replaced by older');shutil.rmtree(f.runs/'104-5')
    f.runrecord('105-6',600,node=2);f.runrecord('106-7',700,state='started');f.runrecord('107-8',800,extra='x'*5000);(f.runs/'108-9').symlink_to(f.runs/'101-2');f.pull('a0');check(b'@NL1 apply ok 101-2 complete' in f.cache.read_bytes(),'wrong slot, started, oversized, symlink excluded')
    m=f.remote/'logs/vlan_manager.log';m.write_bytes(b'a'*131071+b'\n');f.pull('a1');check(b'@NL1 manager ok' in f.cache.read_bytes(),'exact Manager cap');m.write_bytes(b'x'+m.read_bytes());f.pull('a2');check(b'@NL1 manager shortened' in f.cache.read_bytes(),'one-byte over Manager cap');m.write_text('ordinary\n')
    (f.remote/'logs/boot_wrap.log').unlink();f.pull('a3');check(b'@NL1 boot missing' in f.cache.read_bytes(),'missing vs empty')
    p=f.hold('c1'); rc,o,e=f.run('clear','c2');check(rc!=0 and f.ack('c2')['status']=='busy','manual Clear busy during actual transfer');c=f.clear_all();assert c.returncode==0,(c.stdout,c.stderr);f.finish(p);check(p.returncode!=0 and not f.cache.exists(),'lifecycle Clear invalidates staging before publication')
    f.pull('c3');p=f.hold('c4');f.config['Nodes']['NODE1']='198.51.100.11';f.save();old=f.cache.read_bytes();f.finish(p);check(p.returncode!=0 and f.cache.read_bytes()==old,'configuration changed during transfer; previous cache preserved');f.config['Nodes']['NODE1']='198.51.100.10';f.save()
    f.cache.unlink();f.cache.mkdir();rc,o,e=f.run('clear','c5');check(rc!=0 and f.ack('c5')['status']=='error','Clear refuses false success on obstructed slot');f.cache.rmdir();f.pull('c6');rc,o,e=f.run('clear','c7');check(rc==0 and not f.cache.exists() and f.ack('c7')['status']=='ok','manual Clear success')
    p=f.hold('c8');shutil.rmtree(f.log.parent);shutil.rmtree(f.acks);f.finish(p);check(p.returncode!=0 and not f.log.parent.exists() and not f.acks.exists(),'runtime removed mid-transfer; no late recreation')

def dispatch_ack(f):
    handler=f.p/'handler.sh'
    handler.write_text((ROOT/'functions/service-event-handler.sh').read_text().replace('SETTINGS_FILE="/jffs/addons/mervlan/settings/settings.json"',f'SETTINGS_FILE="{f.settings}"').replace('CUSTOM_SETTINGS_FILE="/jffs/addons/custom_settings.txt"',f'CUSTOM_SETTINGS_FILE="{f.p}/custom_settings.txt"'))
    def dispatch(action): return subprocess.run([*f.shell,str(handler),action],env=f.env,capture_output=True,timeout=4)
    worker_backup=f.worker.with_suffix('.real')
    f.worker.rename(worker_backup)
    try:
        r=dispatch('pulllogs_vlanmgr_n1_vrt_d1');check(r.returncode==0 and f.ack('d1')['status']=='error','missing optional worker returns correlated volatile ack')
    finally:
        worker_backup.rename(f.worker)
    check(dispatch('pulllogs_vlanmgr_n11_vrt_d2').returncode!=0 and not (f.acks/'d2.json').exists(),'invalid slot rejected at dispatcher')
    f.worker.rename(worker_backup);f.worker.write_text('#!/bin/sh\nprintf "%s %s %s\\n" "$1" "$2" "$3" > "$FIXTURE/dispatched"\nwhile [ ! -e "$FIXTURE/dispatch-release" ]; do sleep 0.05; done\n');f.worker.chmod(0o644)
    started=time.monotonic();r=dispatch('pulllogs_vlanmgr_n10_vrt_d3');elapsed=time.monotonic()-started
    try:
        for _ in range(100):
            if (f.p/'dispatched').exists():break
            time.sleep(.025)
        check(r.returncode==0 and elapsed<2 and (f.p/'dispatched').read_text()=='manual 10 d3\n','dispatcher runs a non-executable worker through sh and exits while it is still running')
    finally:(f.p/'dispatch-release').touch()
    check(not list((f.p/'locks').iterdir()),'dispatcher does not create shared action locks')
    ordinary=f.pub/'tmp/results/actions/ordinary.json';ordinary.write_text('ordinary');latest=f.pub/'tmp/results/action_result.json';latest.write_text('latest');durable=f.state/'action_ack.latest.json';durable.write_text('durable')
    # Prepopulate diagnostic retention instead of spending 66 shell render calls.
    for i in range(70):(f.acks/f'{i:04x}.json').write_text('{}')
    cmd='. "$MERV_BASE/settings/lib_action_ack.sh"; node_log_ack pulllogs_vlanmgr_clear_vrt_ff ok fixture'
    r=subprocess.run([*f.shell,'-c',cmd],env=f.env,capture_output=True,timeout=10)
    check(r.returncode==0 and len(list(f.acks.glob('*.json')))<=64 and ordinary.read_text()=='ordinary' and latest.read_text()=='latest' and durable.read_text()=='durable','volatile retention isolated from ordinary and durable acknowledgements')
    shutil.rmtree(f.acks);r=subprocess.run([*f.shell,'-c',cmd],env=f.env,capture_output=True,timeout=10);check(r.returncode!=0 and not f.acks.exists(),'missing ack projection not recreated')


def additional(f):
    f.pull('e1'); old=f.cache.read_bytes()
    p=f.hold('e2'); original=f.trust.read_bytes(); f.trust.write_bytes(original+b'\n'); f.finish(p)
    check(p.returncode!=0 and f.cache.read_bytes()==old,'changed trust DB during SSH rejects publication');f.trust.write_bytes(original)
    # Inject a failure in the primary rename only. R1 fallback must unlink
    # known staging objects without failing the ordinary lifecycle clear.
    p=f.hold('e3'); mv=f.bin/'mv'; real=mv.resolve();mv.unlink()
    # Explicit shell function avoids newer BusyBox built-in applet lookup.
    cmd='. "$MERV_BASE/settings/log_settings.sh"; mv() { if [ "$1" = .node_logs_stage ]; then return 1; fi; '+str(real)+(' mv' if real.name=='busybox' else '')+' "$@"; }; log_clear_all'
    r=subprocess.run([*f.shell,'-c',cmd],env=f.env,capture_output=True,timeout=10);mv.symlink_to(real)
    check(r.returncode==0 and not f.cache.exists(),'failed optional invalidation never fails lifecycle Clear')
    f.finish(p);check(p.returncode!=0 and not f.cache.exists(),'R1 fallback invalidates in-flight publication after failed rename')
    for i in range(129): (f.runs/f'junk{i}').touch()
    f.pull('e4');check(b'@NL1 apply unavailable' in f.cache.read_bytes() and b'ordinary' in f.cache.read_bytes(),'entry cap makes Apply unavailable without losing Manager')
    for i in range(129):(f.runs/f'junk{i}').unlink()
    # The direct timeout path uses the same fixed command and key-only client.
    timeout=shutil.which('timeout');(f.bin/'timeout').symlink_to(timeout)
    f.pull('e5');check(b'@NL1 apply ok 101-2 complete' in f.cache.read_bytes(),'direct timeout path')


# Pause the actual worker at a single shell statement in its private fixture.
# No production test hooks, no timing-dependent sleep to choose an ordering.
GATES={
    'before_batch':'    mkdir "$nl_name" || nl_fail',
    'before_open':'    set -C\n',
    'before_publish':'    mv -f "$nl_batch/NODE$nl_slot.json"',
    'after_publish':"    nl_status=ok; nl_message='Historical node logs cached.'",
}
def pause_worker(f, gate, token, mode='valid'):
    for name in ['race-entered','race-release']: (f.p/name).unlink(missing_ok=True)
    source=WORKER.replace('/tmp/mervlan_node_logs.',str(f.p/'diag.'))
    marker=GATES[gate]; assert source.count(marker)==1
    pause="""    : > "$FIXTURE/race-entered"
    _race_wait=0
    while [ ! -e "$FIXTURE/race-release" ]; do
        _race_wait=$((_race_wait+1)); [ "$_race_wait" -lt 400 ] || nl_fail 'fixture pause timed out'
        sleep 0.025
    done
"""
    f.worker.write_text(source.replace(marker,pause+marker,1))
    p=f.run('manual','1',token,mode=mode,wait=False)
    for _ in range(400):
        if (f.p/'race-entered').exists():return p
        if p.poll() is not None:raise AssertionError(('worker exited before gate',gate,p.communicate()))
        time.sleep(.025)
    p.kill();p.communicate();raise AssertionError(('worker did not reach gate',gate))

def resume_worker(f,p):
    (f.p/'race-release').touch();return p.communicate(timeout=25)

def fault_clear(f, block_unlink=False, open_during_cleanup=False):
    # Shell functions, not PATH overrides (BusyBox may prefer built-in applets).
    cmd='. "$MERV_BASE/settings/log_settings.sh"; mv() { if [ "$1" = .node_logs_stage ]; then return 1; fi; '+shutil.which('mv')+' "$@"; }; '
    if block_unlink:
        cmd+='rm() { case "$*" in *batch.*/NODE*.json*) return 1;; esac; '+shutil.which('rm')+' "$@"; }; '
    if open_during_cleanup:
        # Release the pre-open worker after first-pass file removal, but before
        # batch rmdir. Its mock SSH blocks with the new staging FD still open.
        real=shutil.which('rmdir')
        cmd+='rmdir() { case "$1" in batch.*) if [ ! -e "$FIXTURE/race-release" ]; then : > "$FIXTURE/race-release"; _race=0; while [ ! -e "$FIXTURE/entered" ]; do _race=$((_race+1)); [ "$_race" -lt 250 ] || return 1; sleep 0.025; done; if '+real+' "$@"; then return 0; else : > "$FIXTURE/race-rmdir-blocked"; return 1; fi; fi;; esac; '+real+' "$@"; }; '
    return subprocess.run([*f.shell,'-c',cmd+'log_clear_all'],env=f.env,capture_output=True,timeout=10)

def races(f):
    # Races target staging/publication, not the already-qualified watchdog.
    # Use the existing direct timeout path to avoid a fallback watchdog delay.
    (f.bin/'timeout').symlink_to(shutil.which('timeout'))
    f.pull('1000'); original=f.cache.read_bytes()
    # Before mkdir, after mkdir/before exclusive-open, immediately before mv,
    # and immediately after successful mv. Both primary and fallback paths.
    for fault in [False,True]:
        for i,gate in enumerate(GATES):
            f.worker.write_text(WORKER.replace('/tmp/mervlan_node_logs.',str(f.p/'diag.')))
            f.cache.write_bytes(original)
            p=pause_worker(f,gate,f'2{i}{int(fault)}0')
            try:
                c=fault_clear(f) if fault else f.clear_all()
                assert c.returncode==0,(c.stdout,c.stderr)
                assert not f.cache.exists()
                assert (f.log/'.node_logs_stage').is_dir()
            finally:out,err=resume_worker(f,p)
            assert not f.cache.exists(),(gate,fault,out,err)
            assert (p.returncode==0)==(gate=='after_publish'),(gate,fault,p.returncode,out,err)
            check(True,f'{"fallback" if fault else "primary"} Clear vs {gate}: no snapshot resurrection')
    # Force creation of the staging file between first-pass unlink and rmdir.
    # The second pass must remove it even while SSH holds the open FD.
    for name in ['entered','release','race-rmdir-blocked']:(f.p/name).unlink(missing_ok=True)
    f.cache.write_bytes(original);ordinary=f.log/'vlan_manager.log';ordinary.write_text('ordinary log\n')
    p=pause_worker(f,'before_open','3020',mode='hold')
    try:
        c=fault_clear(f,open_during_cleanup=True)
        assert c.returncode==0 and (f.p/'race-rmdir-blocked').exists() and (f.p/'entered').exists(),(c.stdout,c.stderr)
        assert not f.cache.exists() and ordinary.read_bytes()==b'' and not list((f.log/'.node_logs_stage').iterdir())
    finally:
        (f.p/'race-release').touch();f.finish(p)
    check(p.returncode!=0 and not f.cache.exists(),'second fallback sweep invalidates file opened between first unlink and rmdir; ordinary Clear succeeds')
    # Unlink fallback must not recursively remove unknown entries or traverse
    # a symlink posing as a batch. This obstruction also exercises stage rmdir failure.
    f.worker.write_text(WORKER.replace('/tmp/mervlan_node_logs.',str(f.p/'diag.')))
    f.cache.write_bytes(original);outside=f.p/'outside';outside.mkdir();sentinel=outside/'NODE1.json';sentinel.write_text('untouched')
    stage=f.log/'.node_logs_stage';(stage/'batch.1.2.3.4').symlink_to(outside,target_is_directory=True)
    unknown=stage/'batch.not-owned';unknown.mkdir();(unknown/'NODE1.json').write_text('unknown')
    p=pause_worker(f,'before_publish','3031')
    try:
        c=fault_clear(f);assert c.returncode==0 and not f.cache.exists()
    finally:resume_worker(f,p)
    check(p.returncode!=0 and not f.cache.exists() and sentinel.read_text()=='untouched' and (unknown/'NODE1.json').read_text()=='unknown' and (stage/'batch.1.2.3.4').is_symlink(),'fallback preserves unknown objects and symlink targets; active file invalidated despite obstructed parent')
    # Persistent filesystem failure: both the primary rename and unlink fail.
    f.worker.write_text(WORKER.replace('/tmp/mervlan_node_logs.',str(f.p/'diag.')));f.cache.write_bytes(original)
    p=pause_worker(f,'before_publish','3041')
    try:
        c=fault_clear(f,True);assert c.returncode==0 and not f.cache.exists()
    finally:resume_worker(f,p)
    check(p.returncode==0 and f.cache.exists(),'RESIDUAL: failed rename AND staging unlink permit publication; lifecycle remains successful')
    # Replace the complete runtime and ack projection while the old worker is
    # poised at publication. The old source path must not publish into the new
    # directory, and the old worker must not acknowledge in the new projection.
    f.worker.write_text(WORKER.replace('/tmp/mervlan_node_logs.',str(f.p/'diag.')));f.cache.write_bytes(original)
    p=pause_worker(f,'before_publish','3051')
    try:
        f.log.parent.rename(f.p/'runtime.retired')
        (f.log/'node_logs').mkdir(parents=True);(f.log/'.node_logs_stage').mkdir()
        f.cache.write_bytes(b'new runtime sentinel\n')
        f.acks.rename(f.p/'acks.retired');f.acks.mkdir()
        (f.acks/'new.json').write_text('new ack')
    finally:resume_worker(f,p)
    check(p.returncode!=0 and f.cache.read_bytes()==b'new runtime sentinel\n' and sorted(x.name for x in f.acks.iterdir())==['new.json'] and not list((f.log/'.node_logs_stage').iterdir()),'old worker after runtime and ack replacement cannot publish, acknowledge or recreate staging in new runtime')


if __name__=='__main__':
    shells = ([shutil.which('dash')],[shutil.which('busybox'),'ash'])
    for shell in shells:
        if any(name in sys.argv[1:] for name in ('dash','busybox')) and not any(name in sys.argv[1:] and name in shell[0] for name in ('dash','busybox')): continue
        if not shell[0]:raise SystemExit('required shell missing')
        print('SHELL:',shell,flush=True)
        with tempfile.TemporaryDirectory(prefix='mervnl1.') as t:
            if 'races' in sys.argv: races(Fixture(pathlib.Path(t),shell))
            elif 'additional' in sys.argv: additional(Fixture(pathlib.Path(t),shell))
            elif 'dispatch' not in sys.argv: qualify(Fixture(pathlib.Path(t),shell))
        if 'additional' not in sys.argv and 'races' not in sys.argv:
            with tempfile.TemporaryDirectory(prefix='mervnl1.') as t:dispatch_ack(Fixture(pathlib.Path(t),shell))
