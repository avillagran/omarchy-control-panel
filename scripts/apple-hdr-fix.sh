#!/usr/bin/env bash
# Modular Apple Silicon HDR fix & Control Panel (dev) one-liner installer.
#
# Usage:
#   bash <(curl -fsSL https://raw.githubusercontent.com/avillagran/omarchy-control-panel/dev/scripts/apple-hdr-fix.sh)
#   bash scripts/apple-hdr-fix.sh [--install|--status|--status-short|--uninstall]
#                                 [--kernel-only|--panel-only]
#                                 [--ref <panel-branch>] [--kernel-branch <aurora-branch>]
#                                 [--dry-run]
#
# What it does (idempotent and reversible):
#   1. Installs or fast-forwards Omarchy Control Panel on the requested ref (default: dev).
#   2. On Apple Silicon running linux-aurora (`appledrm`), builds a patched out-of-tree
#      `appledrm.ko` from the exact matching `omacom/linux-aurora` carry branch, verifies
#      100% exported-symbol (`__ksymtab_*`) parity against the stock module before touching
#      the system, installs it under `/usr/lib/modules/<krel>/updates/appledrm.ko` (leaving
#      the stock module untouched), backs up the stock initramfs + adds a Limine fallback
#      entry once, and rebuilds the initramfs.
#
# Current kernel patch stack (in patches/apple-hdr/):
#   - 01-ps190-hdr-service.patch:     Bind AppleDCPPS190 as HDR10 static metadata service
#                                     (upstream aurora-silicon/linux#3777).
#   - 02-dcp-color-422-max-bpc.patch: Admit 12-bit YCbCr 4:2:2 (24 wire bpp) when
#                                     compositors set max_bpc=10/8 (aurora-silicon/linux#5721).
#   - 03-fw13-5-panel-edr.patch:      Enable internal Mini-LED XDR panel EDR (up to 1600 nits,
#                                     PQ EOTF + BT.2020->P3 CSC) on DCP firmware 13.5.

set -euo pipefail

REPO_SLUG="${OMARCHY_CONTROL_PANEL_REPO:-avillagran/omarchy-control-panel}"
PANEL_REF="${OMARCHY_CONTROL_PANEL_REF:-dev}"
KERNEL_REPO="${OMARCHY_AURORA_KERNEL_REPO:-https://github.com/omacom/linux-aurora.git}"
KERNEL_BRANCH="${OMARCHY_AURORA_KERNEL_BRANCH:-}"
PLUGIN_ID="io.github.avillagran.omarchy-control-panel"
PLUGIN_DIR="${HOME}/.config/omarchy/plugins/${PLUGIN_ID}"

ACTION="install"
DO_PANEL=1
DO_KERNEL=1
DRY_RUN=0
WORKDIR=""

cleanup() {
  if [[ -n "${WORKDIR:-}" && -d "$WORKDIR" ]]; then
    rm -rf "$WORKDIR"
  fi
}
trap cleanup EXIT

# Ordered modular patch list:
#   "patch_filename|target_relpath|upstream_present_regex|summary"
PATCH_SPECS=(
  '01-ps190-hdr-service.patch|drivers/gpu/drm/apple/epic/dpavservep.c|"AppleDCPPS190"|Bind AppleDCPPS190 HDR10 static metadata service (aurora-silicon/linux#3777)'
  '02-dcp-color-422-max-bpc.patch|drivers/gpu/drm/apple/dcp-color.h|dcp_color_format_is_ycbcr422\(fmt\) &&|Allow 12-bit YCbCr 4:2:2 when wire bpp fits max_bpc (aurora-silicon/linux#5721)'
  '03-fw13-5-panel-edr.patch|drivers/gpu/drm/apple/dcp-internal.h|dcp_v13_panel_color_sync|Enable internal Mini-LED XDR panel EDR (PQ + BT.2020) on DCP firmware 13.5'
)

log()  { printf '[apple-hdr-fix] %s\n' "$*"; }
warn() { printf '[apple-hdr-fix] WARNING: %s\n' "$*" >&2; }
die()  { printf '[apple-hdr-fix] ERROR: %s\n' "$*" >&2; exit 1; }

usage() {
  cat <<'EOF'
Usage: apple-hdr-fix.sh [options]

Actions (default: --install):
  --install         Install/update Control Panel (dev) and apply Apple HDR kernel fix
  --status          Show Control Panel and Apple HDR kernel fix status (no root needed)
  --status-short    Print one-word kernel fix status: none|needed|pending_reboot|active|upstream
  --uninstall       Remove the appledrm override module and rebuild initramfs

Scope & overrides:
  --kernel-only     Only apply/remove the appledrm kernel override (skip Control Panel)
  --panel-only      Only install/update Control Panel on the target ref (skip kernel)
  --ref <branch>    Control Panel git ref to install/fetch patches from (default: dev)
  --kernel-branch <ref>
                    Override omacom/linux-aurora branch (default: auto-detected from uname -r)
  --dry-run         Validate environment, detect branch and patches, do not modify system
  -h, --help        Show this help
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --install)        ACTION="install" ;;
    --status)         ACTION="status" ;;
    --status-short)   ACTION="status_short" ;;
    --uninstall)      ACTION="uninstall" ;;
    --kernel-only)    DO_PANEL=0 ;;
    --panel-only)     DO_KERNEL=0 ;;
    --ref)            [[ $# -ge 2 ]] || die "--ref requires an argument"; PANEL_REF="$2"; shift ;;
    --kernel-branch)  [[ $# -ge 2 ]] || die "--kernel-branch requires an argument"; KERNEL_BRANCH="$2"; shift ;;
    --dry-run)        DRY_RUN=1 ;;
    -h|--help)        usage; exit 0 ;;
    *)                die "Unknown option: $1 (try --help)" ;;
  esac
  shift
done

KREL="${OMARCHY_HDR_FAKE_KREL:-$(uname -r)}"
SYS_MODULE_DIR="${OMARCHY_HDR_SYS_MODULE_DIR:-/sys/module/appledrm}"
MOD_ROOT="${OMARCHY_HDR_MOD_ROOT:-/usr/lib/modules/${KREL}}"
STOCK_KO=""
UPDATES_KO="${MOD_ROOT}/updates/appledrm.ko"

find_stock_ko() {
  local cand
  for cand in \
    "${MOD_ROOT}/kernel/drivers/gpu/drm/apple/appledrm.ko" \
    "${MOD_ROOT}/kernel/drivers/gpu/drm/apple/appledrm.ko.zst" \
    "${MOD_ROOT}/kernel/drivers/gpu/drm/apple/appledrm.ko.xz"; do
    if [[ -f "$cand" ]]; then
      printf '%s\n' "$cand"
      return 0
    fi
  done
  return 1
}

read_ko_strings() {
  local ko="$1"
  case "$ko" in
    *.zst) zstdcat "$ko" | strings ;;
    *.xz)  xzcat "$ko" | strings ;;
    *)     strings "$ko" ;;
  esac
}

extract_ksymtabs() {
  local ko="$1" tmp_ko="$2"
  case "$ko" in
    *.zst) zstdcat "$ko" > "$tmp_ko"; nm --defined-only "$tmp_ko" ;;
    *.xz)  xzcat "$ko" > "$tmp_ko";   nm --defined-only "$tmp_ko" ;;
    *)     nm --defined-only "$ko" ;;
  esac | awk '$3 ~ /^__ksymtab_/ { print $3 }' | sort -u
}

ko_has_ps190() {
  local ko="$1"
  read_ko_strings "$ko" 2>/dev/null | grep -F -- "AppleDCPPS190" >/dev/null
}

ko_has_v13_panel_edr() {
  local ko="$1"
  read_ko_strings "$ko" 2>/dev/null | grep -F -- "v13.5 EDR PQ curve" >/dev/null
}

detect_kernel_status() {
  if [[ ! -d "$SYS_MODULE_DIR" ]]; then
    printf 'none\n'
    return 0
  fi

  local stock=""
  stock=$(find_stock_ko || true)

  if [[ -f "$UPDATES_KO" ]]; then
    if ! ko_has_ps190 "$UPDATES_KO" || ! ko_has_v13_panel_edr "$UPDATES_KO"; then
      printf 'needed\n'
      return 0
    fi
    local taint=""
    taint=$(cat "${SYS_MODULE_DIR}/taint" 2>/dev/null || true)
    if [[ "$taint" == *O* ]]; then
      printf 'active\n'
    else
      printf 'pending_reboot\n'
    fi
    return 0
  fi

  if [[ -n "$stock" ]] && ko_has_ps190 "$stock" && ko_has_v13_panel_edr "$stock"; then
    printf 'upstream\n'
  else
    printf 'needed\n'
  fi
}

derive_kernel_branch() {
  if [[ -n "$KERNEL_BRANCH" ]]; then
    printf '%s\n' "$KERNEL_BRANCH"
    return 0
  fi
  if [[ "$KREL" =~ ^([0-9]+\.[0-9]+\.[0-9]+)-([0-9]+)- ]]; then
    printf 'carry/aurora-%s-%s\n' "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}"
    return 0
  fi
  return 1
}

ensure_sudo() {
  if [[ $EUID -eq 0 ]]; then
    SUDO=()
    return 0
  fi
  command -v sudo >/dev/null 2>&1 || die "sudo is required for kernel module installation"
  # Keep interactive password prompt working even if invoked via `curl ... | bash`
  if [[ ! -t 0 && -r /dev/tty ]]; then
    sudo -v </dev/tty || die "sudo authentication failed"
  else
    sudo -v || die "sudo authentication failed"
  fi
  SUDO=(sudo)
}

run_status() {
  local st
  st=$(detect_kernel_status)
  if [[ "$ACTION" == "status_short" ]]; then
    printf '%s\n' "$st"
    return 0
  fi

  local branch="unknown"
  branch=$(derive_kernel_branch || printf 'unknown')
  local panel_info="not installed"
  if [[ -d "${PLUGIN_DIR}/.git" ]]; then
    local pbr psha
    pbr=$(git -C "$PLUGIN_DIR" rev-parse --abbrev-ref HEAD 2>/dev/null || printf '?')
    psha=$(git -C "$PLUGIN_DIR" rev-parse --short HEAD 2>/dev/null || printf '?')
    panel_info="${pbr} @ ${psha} (${PLUGIN_DIR})"
  fi

  printf 'Control Panel: %s\n' "$panel_info"
  printf 'Kernel:        %s (expected branch: %s)\n' "$KREL" "$branch"
  printf 'appledrm fix:  %s\n' "$st"
  if [[ -f "$UPDATES_KO" ]]; then
    printf 'Override ko:   %s\n' "$UPDATES_KO"
  fi
  if command -v modinfo >/dev/null 2>&1 && [[ -d "$SYS_MODULE_DIR" ]]; then
    printf 'modinfo path:  %s\n' "$(modinfo -F filename appledrm 2>/dev/null || printf 'n/a')"
  fi
}

install_panel_dev() {
  command -v git >/dev/null 2>&1 || die "git is required"
  local remote_url="https://github.com/${REPO_SLUG}.git"

  if [[ "$DRY_RUN" -eq 1 ]]; then
    log "[dry-run] Would install/update Control Panel at ${PLUGIN_DIR} on ref '${PANEL_REF}'"
    return 0
  fi

  if [[ ! -d "$PLUGIN_DIR" ]]; then
    if command -v omarchy >/dev/null 2>&1; then
      log "Adding Omarchy Control Panel via omarchy plugin manager..."
      omarchy plugin add "https://github.com/${REPO_SLUG}" --enable --yes
    else
      log "Cloning ${remote_url} into ${PLUGIN_DIR}..."
      mkdir -p "$(dirname "$PLUGIN_DIR")"
      git clone --branch "$PANEL_REF" "$remote_url" "$PLUGIN_DIR"
      return 0
    fi
  fi

  if [[ ! -d "${PLUGIN_DIR}/.git" ]]; then
    warn "${PLUGIN_DIR} exists without .git; skipping Control Panel git update"
    return 0
  fi

  if [[ -n "$(git -C "$PLUGIN_DIR" status --porcelain 2>/dev/null)" ]]; then
    warn "${PLUGIN_DIR} has local uncommitted changes; leaving checkout untouched"
    return 0
  fi

  log "Syncing Control Panel (${PLUGIN_DIR}) to ${PANEL_REF}..."
  git -C "$PLUGIN_DIR" fetch "$remote_url" "$PANEL_REF"
  if git -C "$PLUGIN_DIR" show-ref --verify --quiet "refs/heads/${PANEL_REF}"; then
    git -C "$PLUGIN_DIR" checkout "$PANEL_REF"
    git -C "$PLUGIN_DIR" merge --ff-only FETCH_HEAD
  else
    git -C "$PLUGIN_DIR" checkout -b "$PANEL_REF" FETCH_HEAD
  fi

  if command -v omarchy >/dev/null 2>&1; then
    omarchy plugin validate "$PLUGIN_DIR" >/dev/null
    omarchy plugin enable "$PLUGIN_ID" >/dev/null 2>&1 || true
  fi
  log "Control Panel ready on ${PANEL_REF} ($(git -C "$PLUGIN_DIR" rev-parse --short HEAD))."
}

resolve_patch_file() {
  local name="$1" dest="$2"
  local script_dir=""
  if [[ -n "${BASH_SOURCE[0]:-}" && -f "${BASH_SOURCE[0]}" ]]; then
    script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
  fi

  if [[ -n "$script_dir" && -f "${script_dir}/patches/apple-hdr/${name}" ]]; then
    cp "${script_dir}/patches/apple-hdr/${name}" "$dest"
    return 0
  fi
  if [[ -f "${PLUGIN_DIR}/patches/apple-hdr/${name}" ]]; then
    cp "${PLUGIN_DIR}/patches/apple-hdr/${name}" "$dest"
    return 0
  fi

  local url="https://raw.githubusercontent.com/${REPO_SLUG}/${PANEL_REF}/patches/apple-hdr/${name}"
  command -v curl >/dev/null 2>&1 || die "curl is required to download ${name}"
  curl -fsSL "$url" -o "$dest" || die "Failed to download patch ${url}"
}

add_limine_backup_entry() {
  local limine_conf="/boot/limine.conf"
  [[ -f "$limine_conf" ]] || return 0
  if grep -Fq "//linux-aurora (stock appledrm backup)" "$limine_conf"; then
    log "Limine stock backup entry already present in ${limine_conf}."
    return 0
  fi

  local cmdline=""
  cmdline=$(awk '
    /^[[:space:]]*\/\/linux-aurora[[:space:]]*$/ { in_blk = 1; next }
    in_blk && /^[[:space:]]*\/\// { exit }
    in_blk && /^[[:space:]]*cmdline:/ { sub(/^[[:space:]]*cmdline:[[:space:]]*/, ""); print; exit }
  ' "$limine_conf")

  if [[ -z "$cmdline" ]]; then
    warn "Could not parse //linux-aurora cmdline in ${limine_conf}; skipping Limine backup entry"
    return 0
  fi

  local tmp_limine
  tmp_limine=$(mktemp)
  awk -v cmdline="$cmdline" '
    BEGIN { inserted = 0; in_blk = 0 }
    {
      if (in_blk && !inserted && /^[[:space:]]*\/\//) {
        print "  //linux-aurora (stock appledrm backup)"
        print "    protocol: linux"
        print "    path: boot():/vmlinuz-linux-aurora"
        print "    module_path: boot():/initramfs-linux-aurora.img.stock-hdr-backup"
        print "    cmdline: " cmdline
        inserted = 1
        in_blk = 0
      }
      if (/^[[:space:]]*\/\/linux-aurora[[:space:]]*$/) {
        in_blk = 1
      }
      print
    }
    END {
      if (in_blk && !inserted) {
        print "  //linux-aurora (stock appledrm backup)"
        print "    protocol: linux"
        print "    path: boot():/vmlinuz-linux-aurora"
        print "    module_path: boot():/initramfs-linux-aurora.img.stock-hdr-backup"
        print "    cmdline: " cmdline
      }
    }
  ' "$limine_conf" > "$tmp_limine"

  "${SUDO[@]}" install -m 644 "$tmp_limine" "$limine_conf"
  rm -f "$tmp_limine"
  log "Added Limine fallback entry '//linux-aurora (stock appledrm backup)'."
}

rebuild_initramfs() {
  if command -v mkinitcpio >/dev/null 2>&1 && [[ -f /etc/mkinitcpio.d/linux-aurora.preset ]]; then
    log "Rebuilding initramfs via mkinitcpio -p linux-aurora..."
    "${SUDO[@]}" mkinitcpio -p linux-aurora
  elif command -v mkinitcpio >/dev/null 2>&1; then
    log "Rebuilding initramfs via mkinitcpio -P..."
    "${SUDO[@]}" mkinitcpio -P
  else
    warn "mkinitcpio not found; rebuild your initramfs manually so the module loads at boot"
  fi
}

install_kernel_fix() {
  if [[ ! -d "$SYS_MODULE_DIR" ]]; then
    log "Not running Apple Silicon appledrm (${SYS_MODULE_DIR} absent); skipping kernel fix."
    return 0
  fi

  STOCK_KO=$(find_stock_ko || true)
  [[ -n "$STOCK_KO" ]] || die "Stock appledrm module not found under ${MOD_ROOT}/kernel/drivers/gpu/drm/apple/"

  local branch
  branch=$(derive_kernel_branch) || die "Cannot derive omacom/linux-aurora branch from '${KREL}'. Pass --kernel-branch <ref>."

  local build_dir="${MOD_ROOT}/build"
  [[ -d "$build_dir" ]] || die "Kernel headers missing at ${build_dir} (install linux-aurora-headers)"

  local make_cc_args=()
  local req_compiler="gcc"
  if [[ -f "${build_dir}/.config" ]] && grep -q '^CONFIG_CC_IS_CLANG=y$' "${build_dir}/.config"; then
    if command -v clang >/dev/null 2>&1; then
      make_cc_args=(CC=clang)
      req_compiler="clang"
    fi
  fi

  local tool
  for tool in git make "$req_compiler" patch depmod nm strip; do
    command -v "$tool" >/dev/null 2>&1 || die "Missing required build tool: ${tool} (install base-devel git)"
  done

  log "Kernel: ${KREL} -> ${KERNEL_REPO} (${branch})"
  if ! git ls-remote --exit-code --heads "$KERNEL_REPO" "refs/heads/${branch}" >/dev/null 2>&1; then
    die "Branch '${branch}' not found in ${KERNEL_REPO}. Override with --kernel-branch <ref>."
  fi

  WORKDIR=$(mktemp -d "${TMPDIR:-/tmp}/apple-hdr-fix.XXXXXX")

  log "Fetching drivers/gpu/drm/apple from ${branch}..."
  git clone --depth 1 --filter=blob:none --sparse --branch "$branch" "$KERNEL_REPO" "${WORKDIR}/src" >/dev/null 2>&1
  git -C "${WORKDIR}/src" sparse-checkout set drivers/gpu/drm/apple >/dev/null 2>&1

  local applied=0 spec pfile target regex summary patch_path
  for spec in "${PATCH_SPECS[@]}"; do
    IFS='|' read -r pfile target regex summary <<< "$spec"
    local full_target="${WORKDIR}/src/${target}"
    [[ -f "$full_target" ]] || die "Expected target missing in kernel tree: ${target}"

    if grep -Eq "$regex" "$full_target"; then
      log "[skip] ${pfile}: already present in ${branch}"
      continue
    fi

    patch_path="${WORKDIR}/${pfile}"
    resolve_patch_file "$pfile" "$patch_path"
    log "[apply] ${pfile}: ${summary}"
    patch -d "${WORKDIR}/src" -p1 --forward --batch < "$patch_path"
    applied=$((applied + 1))
  done

  if [[ "$applied" -eq 0 ]]; then
    log "All Apple HDR patches are already present in ${branch}; no override module needed."
    return 0
  fi

  if [[ "$DRY_RUN" -eq 1 ]]; then
    log "[dry-run] ${applied} patch(es) applied cleanly to ${branch}. Skipping build and install."
    return 0
  fi

  log "Building appledrm.ko against ${build_dir}..."
  make -C "$build_dir" M="${WORKDIR}/src/drivers/gpu/drm/apple" "${make_cc_args[@]}" -j"$(nproc)" modules

  local built_ko="${WORKDIR}/src/drivers/gpu/drm/apple/appledrm.ko"
  [[ -f "$built_ko" ]] || die "Build succeeded but ${built_ko} was not produced"

  strip --strip-debug "$built_ko"

  log "Verifying exported kernel symbol (__ksymtab_*) parity against stock module..."
  extract_ksymtabs "$STOCK_KO" "${WORKDIR}/stock.ko" > "${WORKDIR}/stock.syms"
  extract_ksymtabs "$built_ko" "${WORKDIR}/built.ko" > "${WORKDIR}/built.syms"

  local stock_sym_count
  stock_sym_count=$(wc -l < "${WORKDIR}/stock.syms")
  [[ "$stock_sym_count" -gt 0 ]] || die "Could not extract __ksymtab_* symbols from stock ${STOCK_KO}; aborting safely"

  local missing_syms
  missing_syms=$(comm -23 "${WORKDIR}/stock.syms" "${WORKDIR}/built.syms")
  if [[ -n "$missing_syms" ]]; then
    printf '%s\n' "$missing_syms" >&2
    die "Built appledrm.ko is missing exported symbols required by other modules (e.g. aurora.ko); refusing to install"
  fi
  log "Exported symbol parity verified (${stock_sym_count}/${stock_sym_count} symbols present)."

  ensure_sudo

  local initramfs="/boot/initramfs-linux-aurora.img"
  local backup="${initramfs}.stock-hdr-backup"
  if [[ -f "$initramfs" && ! -f "$backup" ]]; then
    log "Backing up stock initramfs to ${backup}..."
    "${SUDO[@]}" cp -a "$initramfs" "$backup"
  fi
  if [[ -f "$backup" ]]; then
    add_limine_backup_entry
  fi

  log "Installing override module to ${UPDATES_KO}..."
  "${SUDO[@]}" install -Dm644 "$built_ko" "$UPDATES_KO"
  "${SUDO[@]}" depmod -a "$KREL"

  rebuild_initramfs

  log "Done! Reboot to activate the patched appledrm module, then toggle HDR in Control Panel > Displays."
  log "To undo at any time: bash <(curl -fsSL https://raw.githubusercontent.com/${REPO_SLUG}/${PANEL_REF}/scripts/apple-hdr-fix.sh) --uninstall"
}

uninstall_kernel_fix() {
  if [[ ! -f "$UPDATES_KO" ]]; then
    log "No appledrm override installed at ${UPDATES_KO}; nothing to remove."
    return 0
  fi
  if [[ "$DRY_RUN" -eq 1 ]]; then
    log "[dry-run] Would remove ${UPDATES_KO}, run depmod -a ${KREL}, and rebuild initramfs."
    return 0
  fi
  ensure_sudo
  log "Removing ${UPDATES_KO}..."
  "${SUDO[@]}" rm -f "$UPDATES_KO"
  "${SUDO[@]}" depmod -a "$KREL"
  rebuild_initramfs
  log "Override removed. Reboot to return to the stock appledrm module."
}

case "$ACTION" in
  status|status_short)
    run_status
    ;;
  uninstall)
    uninstall_kernel_fix
    ;;
  install)
    if [[ "$DO_PANEL" -eq 1 ]]; then
      install_panel_dev
    fi
    if [[ "$DO_KERNEL" -eq 1 ]]; then
      install_kernel_fix
    fi
    ;;
  *)
    die "Unexpected action: $ACTION"
    ;;
esac
