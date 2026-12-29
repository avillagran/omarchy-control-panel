#!/usr/bin/env bash
# Atomic, symlink-safe writes for the control-panel plugin.
# Args: <target-lua-path>  <content>
#
# SECURITY (Omarchy marketplace review, HEAD d6f3a1c follow-up):
# - Both file writes use an EXCLUSIVE mktemp temp in the SAME directory + mv -f
#   (atomic; a planted symlink on a fixed name cannot redirect the write).
# - NO `>>` shell redirection anywhere (that is the symlink-append vector).
# - Every read is byte-capped with `timeout 5 head -c 65536` so a huge or
#   FIFO/hostile file cannot hang the helper or exhaust memory.
#
# IDEMPOTENT: if the new content is byte-identical to the existing file, skip
# the write entirely. Otherwise Quickshell/Omarchy's file-watch on ~/.config/hypr
# sees a changed mtime on every refresh and reloads the plugin in a loop, which
# makes Hyprland re-register binds/config and "jumps" the windows.
set -uo pipefail

f="$1"; content="$2"

# Make hyprland.lua load the generated file; without it a reload or a new login
# drops every setting in there. Either spelling counts as present: a second
# require would run control-panel.lua twice per reload. pcall keeps the config
# valid if the generated file is deleted. A symlinked hyprland.lua (dotfiles)
# is resolved so the link survives; a file over the read cap is left alone.
ensure_required() {
  local hl cur tmp
  hl="$(readlink -f -- "$(dirname -- "$f")/hyprland.lua")" || return 0
  [ -f "$hl" ] || return 0
  [ "$(stat -c %s -- "$hl")" -lt 65536 ] || return 0
  cur="$(timeout 5 head -c 65536 "$hl")" || return 0
  grep -qE "^[^-]*require.*[\"'](hypr\.)?control-panel[\"']" <<<"$cur" && return 0
  tmp="$(mktemp "$(dirname -- "$hl")/.ocp-hl.XXXXXX")" || return 0
  if printf '%s\n\n-- Omarchy Control Panel settings\npcall(require, "hypr.control-panel")\n' "$cur" > "$tmp" \
      && chmod --reference="$hl" "$tmp"; then
    mv -f "$tmp" "$hl"
  else
    rm -f "$tmp"
  fi
}

# If the file already exists with identical content, do nothing (keep mtime).
if [ -f "$f" ]; then
  existing="$(timeout 5 head -c 65536 "$f" 2>/dev/null)"
  if [ "$existing" = "$content" ]; then
    ensure_required
    exit 0
  fi
fi

d="$(dirname -- "$f")"
TMP="$(mktemp "$d/.ocp-lua.XXXXXX")"
chmod 644 "$TMP" 2>/dev/null || true
printf '%s\n' "$content" > "$TMP"
mv -f "$TMP" "$f"
ensure_required
