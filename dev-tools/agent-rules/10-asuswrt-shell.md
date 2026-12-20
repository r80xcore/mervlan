# ASUSWRT shell runtime

Use when editing or reviewing runtime shell files.

- Production runs on ASUSWRT BusyBox `/bin/sh`; write POSIX shell only.
- Do not use Bash arrays, `wait -n`, process substitution, `flock`, or assumed GNU options.
- Run both `sh -n` and `busybox sh -n` on every changed shell file when the
  host provides the tools. A native Ubuntu check is the default local
  validation path; a Windows/Git Bash pass alone does not prove BusyBox
  compatibility.
- A host's installed BusyBox or successful `busybox ash` invocation proves
  only that host-side check is available. It does not establish ASUSWRT
  applet availability or qualify that device's complete `ash` behavior. The
  historical one-device evidence and its untested limits are in
  `dev-tools/docs/85-router-platform-capabilities.md`; it is not an RC3, MAIN,
  or other-build qualification.
- On Windows, if a native POSIX shell is unavailable, use the registered
  Ubuntu/WSL2 workflow in `dev-tools/docs/platform-windows-wsl.md`. If WSL2 is
  unavailable, use another equivalent POSIX/BusyBox environment and record
  the limitation rather than claiming BusyBox compatibility.
- If router deployment is not authorized, report router-side BusyBox
  validation as unavailable. After authorized deployment, use the router's
  `/bin/sh -n` as the final compatibility check.
- The Codex host may limit a foreground command to about one minute. If the broad self-test exceeds that limit, do not call it failed without a test result; run the narrow affected test first and capture a longer suite separately when justified.
- Before depending on a router command or option, verify it read-only on the target: `nohup`, `timeout`, `mktemp`, `/proc`, `find`, `tar`, or similar.
- Lab observation (2026-08-16, ASUSWRT-Merlin offline install): a modern desktop
  OpenSSH `scp` attempted SFTP and the router failed with
  `/opt/libexec/sftp-server: not found`; use capital `scp -O` when copying an
  offline archive to such routers. The same target accepted normal BusyBox tar
  extraction but failed wildcard member-to-stdout bootstrap extraction
  (`tar ... -O "*/install.sh"`); extract the archive normally, or extract an
  exact member without wildcard `-O`.
- A validated ASUSWRT BusyBox observation found that `/bin/sh` did not provide
  the `command` builtin; probe required utilities by direct invocation and
  handle nonzero results instead of assuming `command -v` exists.
- Lab observation (2026-08-01): `ebtables -t filter -L --Lx` on the test node
  emitted restore-style `ebtables -t filter -N`/`-A` records instead of
  `Bridge chain:` headings. Exact L2 verification must recognize either
  complete canonical format; do not replace exact matching with substring
  checks.
- A validated ASUSWRT BusyBox observation found no `timeout` or `mktemp`
  applet. The installed `_merv_timeout_run` fallback
  completed `dbclient` in about 1s when output was redirected to a file, but
  took exactly 10s inside `$()` because its background watchdog inherited the
  command-substitution pipe. Redirect watchdog stdout/stderr to `/dev/null`;
  retain the hard timeout. Dropbear emitted `failed creating //.ssh` only with
  `HOME=/`; a writable temporary HOME removed that warning without changing
  connection success.
- BusyBox 1.37.0 validation (2026-08-08) confirmed
  `date -r <directory> +%s` returns a numeric epoch. DHCP incomplete-lock
  recovery may use that form only when the result is validated; an unreadable
  timestamp must remain fail-closed and must never be replaced with `now`.
- Validate numeric values before arithmetic, timeouts, `sleep`, PID use, or path construction.
- Do not use `$$` alone for a temporary filename in concurrent code; BusyBox subshells may share it.
- RC3 H2 MAIN (XT8, Merlin `388.9_2-gnuton2`, BusyBox 1.25.1) returned
  “not found” from `type mktemp` on its native PATH. Use bounded exclusive
  creation with a restrictive umask for combined Update and independent
  Recovery. When testing the missing-provider case, exclude both PATH
  executables and BusyBox applet resolution.
- The RC3 P2 native probe on XT8 MAIN (Merlin `3004.388.9_2-gnuton2`,
  BusyBox ash 1.25.1) returned exit 2 and `illegal option -d` for delimiter
  tests. Retain the full `tr '\000' '\n'` procfs reader for Repair until an
  alternative demonstrates equivalent full-read and error behavior.
- Use temporary-file-plus-same-directory-`mv` for shared state publication.
- Never source markers, status files, or result files as shell code. Parse and validate them as untrusted text.
