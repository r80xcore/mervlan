# Native Linux/Ubuntu development host

Native Linux/Ubuntu is the default host for MerVLAN development, local tests,
SSH deployment, and evidence collection. This host workflow does not require
WSL, PowerShell, Git Bash, or a Windows-mounted checkout.

## Host package baseline

Required for the maintained local gate and normal device work:

- `git`
- `openssh-client`
- `busybox-static` for an explicit BusyBox syntax check
- `python3` for the parallel coordinator, runner contract and repair fixtures
- `nodejs` for the checked-in `.mjs` behavior tests
- `curl` and `openssl` for HTTP, transfer, and digest diagnostics
- `shellcheck` for optional POSIX shell linting
- `shfmt` for optional formatting checks

Recommended network diagnostics are `util-linux`, `iproute2`,
`iputils-ping`, `bind9-dnsutils`, and `tcpdump`.

On Ubuntu, install the baseline with APT:

```sh
sudo apt update
sudo apt install \
    git openssh-client busybox-static python3 nodejs shellcheck shfmt \
    curl openssl util-linux iproute2 iputils-ping \
    bind9-dnsutils tcpdump
```

The current repository has no `package.json`, Makefile, native build, or
container requirement; `npm`, `gcc`, `make`, Docker, and `rsync` are not part
of the normal development gate.

## Preflight

From the repository root:

```sh
uname -a
cat /etc/os-release
for tool in sh busybox node ssh scp openssl; do
    type "$tool" >/dev/null 2>&1 || exit 1
done
```

Run the host gate with:

```sh
sh dev-tools/tests/local/run_all.sh
```

Host observation (2026-11-13): this Ubuntu 26.04.1 host has BusyBox 1.37.0,
and `busybox ash -c 'printf "BUSYBOX_ASH_OK\n"'` succeeded. This confirms
the local BusyBox ash entrypoint is available for host syntax checks; it does
not establish ASUSWRT applet availability or qualify router `ash` behavior.
See [the historical router capability profile](85-router-platform-capabilities.md)
for its deliberately narrower device/build evidence.

Host observation (2026-12-19): on Ubuntu 26.04.1, `/bin/mkdir` is provided by
`rust-coreutils` (`mkdir (uutils coreutils) 0.10.0-1ubuntu2~26.04.2`), which
performs a `statx` check before `mkdir(2)` and can return exit status `0` to
both racing processes on the same path. `busybox mkdir` (`1.37.0`) and
`/usr/bin/gnumkdir` (`gnu-coreutils 9.7`) are atomic. `run_all.sh` and
`node_projection_batch_integration_test.sh` detect `uutils` `mkdir` and
temporarily prepend an atomic `mkdir` shim (`gnumkdir`, falling back to
`busybox mkdir`) to `PATH` for local test runs; ASUSWRT BusyBox `mkdir` is
unaffected.

The gate runs maintained local shell tests and checked-in Node.js behavior
tests sequentially. Historical `deep_audit_*.sh` fixtures are excluded.

An installed `unshare` binary does not guarantee that mount namespaces are
allowed by the current kernel or runner. Tests must probe that capability and
use their safe fallback when it is denied.

## Device boundary

Ubuntu validates host-side syntax and deterministic contracts. Final runtime
proof still requires an authorized ASUSWRT target and its BusyBox `/bin/sh`,
because host packages cannot emulate `nvram`, `brctl`, `ebtables`, `wl`,
service-event hooks, `/jffs`, or physical VLAN/bridge behavior.
