#!/bin/sh
# Production CLI under a private Linux user, mount, PID and network namespace.
set -eu
repo=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd)
fixture="$repo/dev-tools/tests/local/fixtures/repeatable-update"
case "${1:-all}" in
  all) set -- dash ash ;;
  dash|ash) ;;
  *) exit 2 ;;
esac
if ! unshare -Urmpfn true 2>/dev/null; then
  printf '%s\n' 'SKIP production repeatability fixture: private Linux namespaces are unavailable'
  exit 77
fi
root=$(mktemp -d /tmp/mervlan-repeatable-target.XXXXXX)
trap 'rc=$?; if [ "$rc" -eq 0 ]; then rm -rf "$root"; else printf "Retained test files: %s\n" "$root" >&2; fi' EXIT
trap 'exit 1' HUP INT TERM
for engine do
  current=$root/$engine
  /bin/sh "$fixture/prepare.sh" "$repo" "$current"
  cp "$fixture/sequence.sh" "$current/sequence.sh"
  # The fixture must launch the same installed CLI used on the router.
  unshare -Urmpfn /bin/sh "$fixture/namespace.sh" "$current" "$engine" /bin/sh /qualification/sequence.sh
  printf 'PASS %s production repeatability\n' "$engine"
done
