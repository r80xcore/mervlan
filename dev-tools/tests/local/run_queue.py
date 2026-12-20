"""Local Linux worker queue for run_all.sh. Only the coordinator writes the log."""
import os
import re
from pathlib import Path
import shutil
import signal
import subprocess
import sys
import time
import tempfile
from contextlib import ExitStack

stopping = False


def stop(signum, frame):
    # Defer cancellation until a newly launched process has been registered.
    global stopping
    stopping = True


def cancel(processes):
    # Each worker leads its own session. Signal its descendants as well, even
    # if the leader exits during the grace period.
    for sig in (signal.SIGTERM, signal.SIGKILL):
        for proc in processes:
            try:
                os.killpg(proc.pid, sig)
            except ProcessLookupError:
                pass
        if sig == signal.SIGTERM:
            time.sleep(0.5)
    for proc in processes:
        proc.wait()


def latest(output):
    # Read a bounded tail independently of the worker's write position.
    with output.open("rb") as stream:
        size = stream.seek(0, os.SEEK_END)
        stream.seek(max(0, size - 4096))
        lines = stream.read(4096).rstrip().splitlines()
    return lines[-1].decode(errors="replace") if lines else "(running...)"


class Dashboard:
    def __init__(self, title, slots, total, skips):
        self.title = title
        self.slots = slots
        self.total = total
        self.skips = skips
        self.start = time.monotonic()
        self.previous = ""
        self.height = 0

    def rewind(self):
        if self.height:
            return f"\033[{self.height}A\r\033[J"
        return ""

    def draw(self, active, passed, failed, queue_status):
        elapsed = int(time.monotonic() - self.start)
        minutes, seconds = divmod(elapsed, 60)
        clock = f"{minutes:02}:{seconds:02}"
        if minutes >= 60:
            clock = f"{minutes // 60:02}:{minutes % 60:02}:{seconds:02}"
        cols, rows = shutil.get_terminal_size((80, 48))
        width = max(1, min(cols - 2, 120))
        # Page worker pairs on short terminals, keeping the footer stationary.
        capacity = max(1, (rows - 8) // 2)
        pages = (self.slots + capacity - 1) // capacity
        page = (elapsed // 4) % pages
        title = self.title if pages == 1 else f"{self.title} (page {page+1}/{pages})"
        lines = [title]
        workers = {slot: (number, path, output, label)
                   for path, _, output, slot, number, label in active.values()}
        for slot in range(page * capacity + 1, min(self.slots, (page + 1) * capacity) + 1):
            if slot in workers:
                number, path, output, label = workers[slot]
                lines.append(f"Worker_{slot} running: {number:03}/{self.total:03} {label}{path.name}")
                lines.append("Output: " + latest(output))
            else:
                lines.extend([f"Worker_{slot} idle", queue_status])
        pct = (passed + failed) * 100 // self.total
        length = max(1, min(60, width - 8))
        filled = pct * length // 100
        lines.extend([f"[{'#' * filled}{'-' * (length-filled)}] {pct:3}%",
                      "Preliminary Results", f"Reported Pass: {passed:03}",
                      f"Reported Fail: {failed:03}", f"Reported Skip: {self.skips:03}",
                      f"Elapsed Time:  {clock}"])
        # Keep terminal control bytes and wide glyphs out of cursor arithmetic.
        frame = "".join("\r\033[K" + "".join(
            c if " " <= c <= "~" else " " for c in line[:width]) + "\n" for line in lines)
        if frame != self.previous:
            sys.stdout.write(self.rewind() + frame)
            sys.stdout.flush()
            self.previous = frame
            self.height = len(lines)


def idle_status(pending, tags, busy):
    """Explain unused capacity after the scheduler has scanned every job."""
    if not pending:
        return "Queue: empty, finishing active tests"
    status = f"Queue: {len(pending)} pending"
    if "EXCLUSIVE" in busy:
        return status + " | exclusive test running"
    blocked = set()
    exclusive = 0
    for path in pending:
        if "EXCLUSIVE" in tags[path]:
            exclusive += 1
        else:
            blocked.update(busy & tags[path])
    if blocked:
        status += " | blocked by IDs " + ",".join(sorted(blocked, key=int))
    if exclusive:
        status += f" | exclusive: {exclusive}"
    return status


def shards(path, resources):
    """Map each shard label to its required completion records."""
    if path.name == "boot_watchdog_orphan_retirement_contract_test.sh" and resources == {"4", "5"}:
        names = subprocess.check_output(["sh", str(path), "--list-cases"], text=True).splitlines()
        if (len(names) != 49 or len(set(names)) != len(names) or
                any(not re.fullmatch(r"[a-z0-9-]+", n) for n in names)):
            raise ValueError(f"invalid watchdog case inventory: {path}")
        return {f"[watchdog {engine}] ": [f"test_retire_{engine}_{n}" for n in names]
                for engine in ("dash", "busybox")}
    if path.name == "update_sequential_contract_test.sh" and not resources:
        # Launch the unsplit variant early even on small queues.
        plan = {"[BusyBox] ": ()}
        for group in ("ordinary", "adaptive", "admission", "recovery"):
            plan[f"[Dash {group}] "] = [f"test_dash_{group}"]
        return plan
    if path.name == "update_repair_contract_test.sh" and resources == {"7"}:
        inventory = subprocess.check_output(["sh", str(path), "--list-cases"], text=True)
        names = inventory.splitlines()
        if (len(names) < 4 or len(names) != len(set(names)) or
                any(not re.fullmatch(r"test_[a-zA-Z0-9_]+", n) for n in names)):
            raise ValueError(f"invalid Repair case inventory: {path}")
        return {f"[{i+1}/4] ": names[i::4] for i in range(4)}
    # Other files and changed collision contracts keep their original dispatch.
    return {"": ()}


def command(path, label, cases):
    if path.suffix == ".mjs":
        return ["node", str(path)]
    if label in ("[watchdog dash] ", "[watchdog busybox] "):
        return ["sh", str(path), "dash" if label == "[watchdog dash] " else "busybox"]
    if label.startswith("[Dash "):
        return ["dash", str(path), "dash", cases[0]]
    if label == "[BusyBox] ":
        return ["busybox", "ash", str(path), "busybox"]
    return ["sh", str(path.parent / "run_all.sh"), "--queue-shell-case", path.name]


def run(limit, directory, log, title, skips, paths):
    passed = failed = 0
    last_status = ""

    def report(message):
        if not ui:
            print(message, flush=True)
        if log:
            print(message, file=log, flush=True)

    tags = {}
    ranks = {}
    for path in paths:
        rank, _, resources = (directory / path.name).read_text().partition(":")
        ids = resources.split()
        if rank not in ("1", "2", "3", "4") or not ids:
            raise ValueError(f"invalid queue metadata for {path}")
        tags[path] = set() if ids == ["0"] else set(ids)
        ranks[path] = int(rank)

    plans = {path: shards(path, tags[path]) for path in paths}
    # Give each split file one slot before filling the remaining slots.
    split = [p for p in paths if len(plans[p]) > 1]
    pending = [(p, next(iter(plans[p]))) for p in split]
    for path in sorted(split, key=lambda p: len(plans[p])):
        pending.extend((path, label) for label in list(plans[path])[1:])
    pending.extend((p, "") for p in paths if p not in split)
    # Count distinct selected peers, even when two files share several IDs.
    # Preserve the split launch order and leave admission to the live ID checks.
    holders = {}
    for path, ids in tags.items():
        for resource in ids:
            holders.setdefault(resource, set()).add(path)

    def launch_order(job):
        path, label = job
        ids = tags[path]
        exclusive = "EXCLUSIVE" in ids
        peers = set()
        if not label and not exclusive:
            for resource in ids:
                peers.update(holders[resource])
            peers.discard(path)
        return exclusive, ranks[path], not label, -len(peers)

    pending.sort(key=launch_order)
    slots = set(range(1, min(limit, len(pending)) + 1))
    ui = Dashboard(title, len(slots), len(paths), skips) if title and paths else None
    numbers = {}
    started = {}
    results = {path: {} for path in paths}
    active = {}
    try:
        while pending or active:
            if stopping:
                return 2
            for proc, (path, start, output, slot, _, label) in list(active.items()):
                rc = proc.poll()
                if rc is None:
                    continue
                del active[proc]
                slots.add(slot)
                rc = rc if rc >= 0 else 128 - rc
                report(f"== {label}{path} ==")
                with output.open("rb") as stream:
                    expected = plans[path][label]
                    if expected and not rc:
                        actual = [line.strip()[5:].decode(errors="replace") for line in stream
                                  if line.startswith(b"PASS test_")]
                        if actual != expected:
                            report(f"ERROR: {label}{path.name} incomplete or duplicate case results")
                            rc = 1
                    for target in (None if ui else sys.stdout, log):
                        if target:
                            stream.seek(0)
                            shutil.copyfileobj(stream, target.buffer)
                            target.flush()
                output.unlink()
                if label:
                    report(f"\nSHARD DONE {label}{path.name} exit={rc} elapsed={time.monotonic()-start:.1f}s")
                if label in results[path]:
                    raise RuntimeError(f"duplicate result: {label}{path}")
                results[path][label] = rc
                if results[path].keys() != plans[path].keys():
                    continue
                # One result per file. Select the first failing variant in plan order.
                rc = next((results[path][k] for k in plans[path] if results[path][k]), 0)
                elapsed = time.monotonic() - started.pop(path)
                report(f"\nDONE {path.name} exit={rc} elapsed={elapsed:.1f}s")
                if rc:
                    failed += 1
                    report(f"FAIL: {path} (exit {rc})")
                else:
                    passed += 1
                (directory / (path.name + ".rc")).write_text(f"{rc}\n")

            # The parent owns its IDs until the last shard finishes, even if
            # every currently launched sibling has exited between polls.
            busy = set().union(*(tags[p] for p in started))
            for path, label in pending.copy():
                if stopping or len(active) >= limit or "EXCLUSIVE" in busy:
                    break
                if path not in started and started and ("EXCLUSIVE" in tags[path] or busy & tags[path]):
                    continue
                if path not in started:
                    numbers[path] = len(numbers) + 1
                    started[path] = time.monotonic()
                    report(f"[{time.strftime('%Y-%m-%d %H:%M:%S')}] START {path.name}")
                if label:
                    report(f"SHARD START {label}{path.name}")
                cases = plans[path][label]
                # The runner owns this tree through normal exit and cancellation.
                scratch = tempfile.mkdtemp(prefix="job-", dir=directory.resolve())
                env = dict(os.environ, MERVLAN_TEST_TMPDIR=scratch)
                if cases and path.name == "update_repair_contract_test.sh":
                    env["MERVLAN_TEST_NAMES"] = ",".join(cases)
                slot = min(slots)
                slots.remove(slot)
                output = directory / f"worker-{slot}.out"
                with output.open("wb") as stream:
                    proc = subprocess.Popen(command(path, label, cases), env=env, stdin=subprocess.DEVNULL,
                                            stdout=stream, stderr=subprocess.STDOUT, start_new_session=True)
                    active[proc] = (path, time.monotonic(), output, slot, numbers[path], label)
                pending.remove((path, label))
                busy.update(tags[path])
            if active:
                status = idle_status({p for p, _ in pending}, tags, busy) if slots else ""
                if status != last_status:
                    if status and log:
                        print(status, file=log, flush=True)
                    last_status = status
                if ui:
                    ui.draw(active, passed, failed, status)
                time.sleep(0.05)
        if passed + failed != len(paths):
            raise RuntimeError("missing test results")
    finally:
        if active:
            cancel(active)
        if ui and not stopping:
            print(ui.rewind(), end="", flush=True)
    return 2 if stopping else 0


if __name__ == "__main__":
    for sig in (signal.SIGINT, signal.SIGHUP, signal.SIGTERM):
        signal.signal(sig, stop)
    with ExitStack() as stack:
        logfile = stack.enter_context(open(sys.argv[3], "a")) if sys.argv[3] else None
        sys.exit(run(int(sys.argv[1]), Path(sys.argv[2]), logfile, sys.argv[4],
                     int(sys.argv[5]), list(map(Path, sys.argv[6:]))))
