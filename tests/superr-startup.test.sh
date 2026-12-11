#!/usr/bin/env bash
set -euo pipefail

project_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/home/.local/state/omarchy"
export CAPTURE="$tmp/eval.lua"
export BIND_MODE=missing

cat > "$tmp/bin/hyprctl" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
if [[ ${1:-} == binds ]]; then
  if [[ ${BIND_MODE:-missing} == pair ]]; then
    printf '%s\n' '[{"key":"R","modmask":64,"release":false,"non_consuming":false,"dispatcher":"function: 0x1"},{"key":"R","modmask":64,"release":true,"non_consuming":false,"dispatcher":"function: 0x2"}]'
  else
    printf '%s\n' '[]'
  fi
  exit 0
fi
if [[ ${1:-} == eval ]]; then
  printf '%s' "${2:-}" > "$CAPTURE"
  printf '%s\n' ok
  exit 0
fi
exit 2
SH
chmod +x "$tmp/bin/hyprctl"

# Default / disabled + no bind installed -> watchdog is a no-op.
printf '%s\n' '{"browserRefresh":false}' > "$tmp/home/.local/state/omarchy/control-panel-prefs.json"
PATH="$tmp/bin:$PATH" HOME="$tmp/home" bash "$project_dir/bin/apply-superr-bind"
test ! -e "$CAPTURE"

# Disabled + stale bind present -> watchdog unbinds SUPER+R.
BIND_MODE=pair PATH="$tmp/bin:$PATH" HOME="$tmp/home" bash "$project_dir/bin/apply-superr-bind"
grep -qxF 'hl.unbind("SUPER + R")' "$CAPTURE"

# Enabled + missing bind -> installs consuming press/release pair sending Ctrl+R.
rm -f "$CAPTURE"
printf '%s\n' '{"browserRefresh":true}' > "$tmp/home/.local/state/omarchy/control-panel-prefs.json"
BIND_MODE=missing PATH="$tmp/bin:$PATH" HOME="$tmp/home" bash "$project_dir/bin/apply-superr-bind"
grep -q 'hl.bind("SUPER + R", function() end)' "$CAPTURE"
grep -q 'hl.dsp.send_key_state({ mods = "CTRL", key = "R", state = "down" })' "$CAPTURE"
grep -q '{ release = true }' "$CAPTURE"

# Enabled + pair already installed -> watchdog is a no-op.
rm -f "$CAPTURE"
BIND_MODE=pair PATH="$tmp/bin:$PATH" HOME="$tmp/home" bash "$project_dir/bin/apply-superr-bind"
test ! -e "$CAPTURE"

# Explicit CLI override forces immediate update regardless of watchdog state.
BIND_MODE=pair PATH="$tmp/bin:$PATH" HOME="$tmp/home" bash "$project_dir/bin/apply-superr-bind" false
grep -qxF 'hl.unbind("SUPER + R")' "$CAPTURE"

rm -f "$CAPTURE"
BIND_MODE=pair PATH="$tmp/bin:$PATH" HOME="$tmp/home" bash "$project_dir/bin/apply-superr-bind" true
grep -q 'hl.dsp.send_key_state({ mods = "CTRL", key = "R", state = "down" })' "$CAPTURE"

printf '%s\n' 'SUPER+R startup binding tests passed'
