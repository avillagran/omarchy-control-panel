#!/usr/bin/env bash
set -euo pipefail

project_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
script="$project_dir/scripts/apple-hdr-fix.sh"

bash -n "$script"

# Verify every patch declared in PATCH_SPECS exists under patches/apple-hdr/
while IFS= read -r pfile; do
  [[ -n "$pfile" ]] || continue
  [[ -f "$project_dir/patches/apple-hdr/$pfile" ]] || {
    echo "missing patch file: patches/apple-hdr/$pfile" >&2
    exit 1
  }
done < <(grep -oE "[0-9]{2}-[a-z0-9-]+\.patch" "$script" | sort -u)

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

assert_status() {
  local want="$1"
  shift
  local got
  got=$(env "$@" bash "$script" --status-short)
  if [[ "$got" != "$want" ]]; then
    echo "expected status '$want', got '$got' (env: $*)" >&2
    exit 1
  fi
}

# 1. Non-Apple machine: /sys/module/appledrm absent -> none
assert_status "none" \
  OMARCHY_HDR_FAKE_KREL="7.3.0-11-1-ARCH" \
  OMARCHY_HDR_SYS_MODULE_DIR="$tmp/no-sys" \
  OMARCHY_HDR_MOD_ROOT="$tmp/mods"

# 2. Apple Silicon with stock module lacking AppleDCPPS190 -> needed
mkdir -p "$tmp/sys" "$tmp/mods/kernel/drivers/gpu/drm/apple" "$tmp/mods/updates"
printf '' > "$tmp/sys/taint"
printf 'stock-appledrm-without-ps190\0' > "$tmp/mods/kernel/drivers/gpu/drm/apple/appledrm.ko"
assert_status "needed" \
  OMARCHY_HDR_FAKE_KREL="7.3.0-11-1-ARCH" \
  OMARCHY_HDR_SYS_MODULE_DIR="$tmp/sys" \
  OMARCHY_HDR_MOD_ROOT="$tmp/mods"

# 3. Stale override missing fw13.5 panel EDR patch -> needed
printf 'patched-appledrm-AppleDCPPS190\0' > "$tmp/mods/updates/appledrm.ko"
printf 'OE\n' > "$tmp/sys/taint"
assert_status "needed" \
  OMARCHY_HDR_FAKE_KREL="7.3.0-11-1-ARCH" \
  OMARCHY_HDR_SYS_MODULE_DIR="$tmp/sys" \
  OMARCHY_HDR_MOD_ROOT="$tmp/mods"

# 4. Full override installed on disk, stock still loaded (taint empty) -> pending_reboot
printf '' > "$tmp/sys/taint"
printf 'patched-appledrm-AppleDCPPS190\0v13.5 EDR PQ curve set failed\0' > "$tmp/mods/updates/appledrm.ko"
assert_status "pending_reboot" \
  OMARCHY_HDR_FAKE_KREL="7.3.0-11-1-ARCH" \
  OMARCHY_HDR_SYS_MODULE_DIR="$tmp/sys" \
  OMARCHY_HDR_MOD_ROOT="$tmp/mods"

# 5. Full override installed and loaded (taint contains O) -> active
printf 'OE\n' > "$tmp/sys/taint"
assert_status "active" \
  OMARCHY_HDR_FAKE_KREL="7.3.0-11-1-ARCH" \
  OMARCHY_HDR_SYS_MODULE_DIR="$tmp/sys" \
  OMARCHY_HDR_MOD_ROOT="$tmp/mods"

# 6. Stock already has both fixes and no override -> upstream
rm -f "$tmp/mods/updates/appledrm.ko"
printf '' > "$tmp/sys/taint"
printf 'upstream-appledrm-AppleDCPPS190\0v13.5 EDR PQ curve set failed\0' > "$tmp/mods/kernel/drivers/gpu/drm/apple/appledrm.ko"
assert_status "upstream" \
  OMARCHY_HDR_FAKE_KREL="7.3.0-12-1-ARCH" \
  OMARCHY_HDR_SYS_MODULE_DIR="$tmp/sys" \
  OMARCHY_HDR_MOD_ROOT="$tmp/mods"

# 7. Panel-only dry-run succeeds cleanly with no network/system mutations
out=$(bash "$script" --dry-run --panel-only --ref dev)
grep -Fq "[dry-run] Would install/update Control Panel" <<<"$out"

echo "apple-hdr-fix.test.sh OK"
