#!/bin/sh
# Focused checks for the P1 digest provider and exact filesystem comparator.
set -eu
repo=$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd)
work=$(mktemp -d /tmp/mervlan-m3-lean-validation.XXXXXX)
trap 'rm -rf "$work"' EXIT HUP INT TERM
src=$repo/functions/update_mervlan.sh
{
  sed -n '/^update_m3_sha256_init() {/,/^}$/p' "$src"
  sed -n '/^update_m3_sha256() {/,/^}$/p' "$src"
  sed -n '/^update_m3_target_entries_valid() {/,/^}$/p' "$src"
  sed -n '/^update_m3_trees_equal() (/,/^)/p' "$src"
} >"$work/helpers"

fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
reject() { if "$@"; then fail "unexpected success: $*"; fi; }

(
  . "$work/helpers"
  update_m3_sha256_init || fail 'system SHA-256 provider selection'
  [ "$UPDATE_M3_SHA256_PROVIDER" = sum ] || fail "unexpected system provider $UPDATE_M3_SHA256_PROVIDER"
  printf payload >"$work/digest-input"
  expected=$(/usr/bin/sha256sum "$work/digest-input" | cut -d ' ' -f1)
  [ "$(update_m3_sha256 "$work/digest-input")" = "$expected" ] || fail 'system digest result'
  printf 'PASS system digest provider\n'
)

# Restrict only this private test copy's provider lookup path. This models a
# target with OpenSSL but no sha256sum; production files and PATH are untouched.
sed 's|PATH=/sbin:/bin:/usr/sbin:/usr/bin|PATH=$R3C_PROVIDER_PATH|' "$work/helpers" >"$work/helpers.openssl"
mkdir "$work/openssl-bin"
cat >"$work/openssl-bin/openssl" <<'OPENSSL'
#!/bin/sh
exec /usr/bin/openssl "$@"
OPENSSL
chmod 700 "$work/openssl-bin/openssl"
(
  PATH=$work/openssl-bin:$PATH
  export PATH
  hash -r 2>/dev/null || :
  R3C_PROVIDER_PATH=$work/openssl-bin
  export R3C_PROVIDER_PATH
  type() {
    case "${1:-}" in
      sha256sum) return 1 ;;
      openssl) return 0 ;;
      *) return 1 ;;
    esac
  }
  . "$work/helpers.openssl"
  update_m3_sha256_init || fail 'OpenSSL fallback selection'
  [ "$UPDATE_M3_SHA256_PROVIDER" = openssl ] || fail "unexpected fallback $UPDATE_M3_SHA256_PROVIDER"
  [ "$(update_m3_sha256 "$work/digest-input")" = "$(/usr/bin/sha256sum "$work/digest-input" | cut -d ' ' -f1)" ] || fail 'OpenSSL digest result'
  printf 'PASS OpenSSL fallback provider\n'
)

# The provider must fail closed when its self-test or a file digest is bad.
mkdir "$work/bad-provider"
cat >"$work/bad-provider/sha256sum" <<'BAD_PROVIDER'
#!/bin/sh
printf 'malformed digest\n'
BAD_PROVIDER
chmod 700 "$work/bad-provider/sha256sum"
(
  PATH=$work/bad-provider
  export PATH
  hash -r 2>/dev/null || :
  R3C_PROVIDER_PATH=$work/bad-provider
  export R3C_PROVIDER_PATH
  sha256sum() { printf 'malformed digest\n'; }
  . "$work/helpers.openssl"
  reject update_m3_sha256_init
  printf 'PASS malformed provider self-test refused\n'
)

mkdir "$work/bad-file-provider"
cat >"$work/bad-file-provider/sha256sum" <<'BAD_FILE_PROVIDER'
#!/bin/sh
if [ "$#" -eq 0 ]; then exec /usr/bin/sha256sum; fi
case "$1" in
  */failed) exit 1 ;;
  */malformed) printf 'not-a-digest  %s\n' "$1" ;;
  *) exec /usr/bin/sha256sum "$@" ;;
esac
BAD_FILE_PROVIDER
chmod 700 "$work/bad-file-provider/sha256sum"
printf x >"$work/malformed"
printf x >"$work/failed"
(
  hash -r 2>/dev/null || :
  R3C_PROVIDER_PATH=$work/bad-file-provider
  export R3C_PROVIDER_PATH
  sha256sum() {
    if [ "$#" -eq 0 ]; then /usr/bin/sha256sum; return $?; fi
    case "$1" in
      */failed) return 1 ;;
      */malformed) printf 'not-a-digest  %s\n' "$1" ;;
      *) /usr/bin/sha256sum "$@" ;;
    esac
  }
  . "$work/helpers.openssl"
  update_m3_sha256_init || fail 'valid provider self-test'
  PATH=$work/bad-file-provider:$PATH
  export PATH
  reject update_m3_sha256 "$work/malformed"
  reject update_m3_sha256 "$work/failed"
  printf 'PASS malformed and failed file digests refused\n'
)

# The exact comparison accepts an identical tree, then rejects each relevant
# divergence class at its input-consumption boundary.
(
  . "$work/helpers"
  left=$work/left right=$work/right
  mkdir -p "$left/functions" "$right/functions"
  printf content >"$left/functions/tool.sh"
  cp -p "$left/functions/tool.sh" "$right/functions/tool.sh"
  chmod 755 "$left/functions/tool.sh" "$right/functions/tool.sh"
  update_m3_trees_equal "$left" "$right" || fail 'identical trees rejected'
  printf changed >"$right/functions/tool.sh"
  reject update_m3_trees_equal "$left" "$right"
  cp -p "$left/functions/tool.sh" "$right/functions/tool.sh"
  rm "$right/functions/tool.sh"
  reject update_m3_trees_equal "$left" "$right"
  cp -p "$left/functions/tool.sh" "$right/functions/tool.sh"
  printf extra >"$right/functions/extra"
  reject update_m3_trees_equal "$left" "$right"
  rm "$right/functions/extra"
  ln -s tool.sh "$right/functions/link"
  reject update_m3_trees_equal "$left" "$right"
  rm "$right/functions/link"
  chmod 644 "$right/functions/tool.sh"
  reject update_m3_trees_equal "$left" "$right"
  printf 'PASS exact trees: changed, missing, additional, unsupported and mode differences refused\n'
)
