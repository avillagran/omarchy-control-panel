#!/usr/bin/env bash
set -euo pipefail

project_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
fixture_dir=$(mktemp -d)
trap 'rm -rf "$fixture_dir"' EXIT
mkdir -p "$fixture_dir/bin" "$fixture_dir/state"

# Mocking hyprctl alone is insufficient: persist_layout writes Lua directly,
# which the real compositor watches. Isolate every user path before any helper.
export HOME="$fixture_dir/home"
export XDG_CONFIG_HOME="$fixture_dir/config"
export XDG_DATA_HOME="$fixture_dir/data"
export XDG_CACHE_HOME="$fixture_dir/cache"
export XDG_RUNTIME_DIR="$fixture_dir/runtime"
unset HYPRLAND_INSTANCE_SIGNATURE WAYLAND_DISPLAY DISPLAY DBUS_SESSION_BUS_ADDRESS
mkdir -p "$HOME" "$XDG_CONFIG_HOME/hypr" "$XDG_DATA_HOME" "$XDG_CACHE_HOME" "$XDG_RUNTIME_DIR"
chmod 700 "$XDG_RUNTIME_DIR"
# Exercise persistence too, but only inside the fixture.
printf '%s\n' '-- isolated display test configuration' >"$XDG_CONFIG_HOME/hypr/control-panel.lua"

cat >"$fixture_dir/monitors.json" <<'JSON'
[
  {"name":"eDP-1","description":"Internal","make":"BOE","model":"Panel","serial":"ABC","disabled":false,"focused":true,"width":1920,"height":1200,"refreshRate":60.001,"x":0,"y":0,"scale":1,"transform":0,"mirrorOf":"none","availableModes":["1920x1200@60.001","1280x800@60"]},
  {"name":"DP-1","description":"Desk","make":"Dell","model":"U2723QE","serial":"XYZ","disabled":false,"focused":false,"width":3840,"height":2160,"refreshRate":60,"x":1920,"y":0,"scale":2,"transform":0,"mirrorOf":"none","availableModes":["3840x2160@60","2560x1440@60"]}
]
JSON

cat >"$fixture_dir/bin/hyprctl" <<'SH'
#!/usr/bin/env bash
set -euo pipefail

if [[ ${1:-} == -j && ${2:-} == monitors ]]; then
  if [[ ${3:-} == all ]]; then
    cat "$TEST_MONITORS"
  else
    # Active list: entries whose connector is in the active-names ledger,
    # independent of the (possibly inverted) "disabled" JSON field.
    jq -c --slurpfile names <(jq -Rn '[inputs | rtrimstr("\n")] | map(select(length > 0))' "$TEST_ACTIVE_NAMES") \
      '[.[] | select(.name as $n | ($names[0] | index($n)) != null)]' "$TEST_MONITORS"
  fi
  exit 0
fi

if [[ ${1:-} == getoption && ${2:-} == debug:disable_scale_checks ]]; then
  if [[ -f ${TEST_DISABLE_SCALE_CHECKS:-} ]]; then
    printf 'bool: true\nset: true\n'
  else
    printf 'bool: false\nset: false\n'
  fi
  exit 0
fi

if [[ ${1:-} == eval ]]; then
  expression=${2:-}
  printf '%s\n' "$expression" >>"$TEST_CALLS"

  if [[ $expression == *"disable_scale_checks = true"* ]]; then
    touch "$TEST_DISABLE_SCALE_CHECKS"
    exit 0
  fi
  if [[ $expression == *"disable_scale_checks = false"* ]]; then
    rm -f "$TEST_DISABLE_SCALE_CHECKS"
    exit 0
  fi

  if [[ -f $TEST_FAIL_NEXT_EVAL ]]; then
    rm -f "$TEST_FAIL_NEXT_EVAL"
    exit 1
  fi

  if [[ -f $TEST_FAIL_EVAL_AT ]]; then
    fail_at=$(<"$TEST_FAIL_EVAL_AT")
    if (( fail_at <= 1 )); then
      rm -f "$TEST_FAIL_EVAL_AT"
      exit 1
    fi
    printf '%s\n' "$((fail_at - 1))" >"$TEST_FAIL_EVAL_AT"
  fi

  if [[ -f $TEST_IGNORE_EVALS ]]; then
    remaining=$(<"$TEST_IGNORE_EVALS")
    if (( remaining > 0 )); then
      printf '%s\n' "$((remaining - 1))" >"$TEST_IGNORE_EVALS"
      exit 0
    fi
  fi

  [[ $expression =~ output[[:space:]]*=[[:space:]]*\"([^\"]+)\" ]] || exit 1
  name=${BASH_REMATCH[1]}
  tmp="$TEST_MONITORS.tmp"

  if [[ $expression == *"disabled = true"* ]]; then
    jq --arg name "$name" 'map(if .name == $name then .disabled = true else . end)' \
      "$TEST_MONITORS" >"$tmp"
    grep -vxF "$name" "$TEST_ACTIVE_NAMES" >"$TEST_ACTIVE_NAMES.tmp" || true
    mv "$TEST_ACTIVE_NAMES.tmp" "$TEST_ACTIVE_NAMES"
  else
    [[ $expression =~ mode[[:space:]]*=[[:space:]]*\"([^\"]+)\" ]] || exit 1
    mode=${BASH_REMATCH[1]}
    [[ $mode =~ ^([0-9]+)x([0-9]+)@([0-9.]+)$ ]] || exit 1
    width=${BASH_REMATCH[1]}
    height=${BASH_REMATCH[2]}
    refresh=${BASH_REMATCH[3]}
    [[ $expression =~ position[[:space:]]*=[[:space:]]*\"(-?[0-9]+)x(-?[0-9]+)\" ]] || exit 1
    x=${BASH_REMATCH[1]}
    y=${BASH_REMATCH[2]}
    [[ $expression =~ scale[[:space:]]*=[[:space:]]*([0-9.]+) ]] || exit 1
    scale=${BASH_REMATCH[1]}
    [[ $expression =~ transform[[:space:]]*=[[:space:]]*([0-7]) ]] || exit 1
    transform=${BASH_REMATCH[1]}
    mirror=none
    if [[ $expression =~ mirror[[:space:]]*=[[:space:]]*\"([^\"]+)\" ]]; then
      mirror=${BASH_REMATCH[1]}
    fi
    cm=""
    if [[ $expression =~ cm[[:space:]]*=[[:space:]]*\"([^\"]+)\" ]]; then
      cm=${BASH_REMATCH[1]}
    fi
    if [[ -f ${TEST_REJECT_HDR:-} && ($cm == "hdr" || $cm == "hdredid") ]]; then
      cm="srgb"
    fi
    bitdepth=""
    if [[ $expression =~ bitdepth[[:space:]]*=[[:space:]]*([0-9]+) ]]; then
      bitdepth=${BASH_REMATCH[1]}
    fi
    sdrb=""
    if [[ $expression =~ sdrbrightness[[:space:]]*=[[:space:]]*([0-9.]+) ]]; then
      sdrb=${BASH_REMATCH[1]}
    fi
    sdrs=""
    if [[ $expression =~ sdrsaturation[[:space:]]*=[[:space:]]*([0-9.]+) ]]; then
      sdrs=${BASH_REMATCH[1]}
    fi
    jq --arg name "$name" --arg mirror "$mirror" --arg cm "$cm" --arg bitdepth "$bitdepth" --arg sdrb "$sdrb" --arg sdrs "$sdrs" \
      --argjson width "$width" --argjson height "$height" --argjson refresh "$refresh" \
      --argjson x "$x" --argjson y "$y" --argjson scale "$scale" --argjson transform "$transform" '
      map(if .name == $name then
        .disabled = false
        | .width = $width | .height = $height | .refreshRate = $refresh
        | .x = $x | .y = $y | .scale = $scale | .transform = $transform
        | .mirrorOf = $mirror
        | (if $cm != "" then .colorManagementPreset = $cm else . end)
        | (if $bitdepth == "10" then .currentFormat = "XRGB2101010" elif $bitdepth == "8" then .currentFormat = "XRGB8888" else . end)
        | (if $sdrb != "" then .sdrBrightness = ($sdrb | tonumber) else . end)
        | (if $sdrs != "" then .sdrSaturation = ($sdrs | tonumber) else . end)
      else . end)' "$TEST_MONITORS" >"$tmp"
    grep -qxF "$name" "$TEST_ACTIVE_NAMES" || printf '%s\n' "$name" >>"$TEST_ACTIVE_NAMES"
  fi
  mv "$tmp" "$TEST_MONITORS"
  exit 0
fi

exit 1
SH

# The rollback timer is a detached `setsid -f display-manager rollback-after`;
# record it instead of sleeping.
cat >"$fixture_dir/bin/setsid" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$TEST_SYSTEMD_CALLS"
exit 0
SH

chmod +x "$fixture_dir/bin/"*

export PATH="$fixture_dir/bin:$PATH"
for mocked_command in hyprctl setsid; do
  [[ $(command -v "$mocked_command") == "$fixture_dir/bin/$mocked_command" ]] || exit 1
done
export XDG_STATE_HOME="$fixture_dir/state"
export TEST_MONITORS="$fixture_dir/monitors.json"
export TEST_ACTIVE_NAMES="$fixture_dir/active-names"
printf '%s\n' "eDP-1" "DP-1" >"$TEST_ACTIVE_NAMES"
export TEST_CALLS="$fixture_dir/calls"
export TEST_SYSTEMD_CALLS="$fixture_dir/systemd-calls"
export TEST_FAIL_NEXT_EVAL="$fixture_dir/fail-next-eval"
export TEST_FAIL_EVAL_AT="$fixture_dir/fail-eval-at"
export TEST_IGNORE_EVALS="$fixture_dir/ignore-evals"
export TEST_DISABLE_SCALE_CHECKS="$fixture_dir/disable-scale-checks"
export TEST_REJECT_HDR="$fixture_dir/reject-hdr"
export DISPLAY_MANAGER_SETTLE_SECONDS=0
helper="$project_dir/bin/display-manager"

state=$($helper state)
jq -e 'length == 2 and .[0].fingerprint == "BOE|Panel|ABC" and .[1].scale == 2' <<<"$state" >/dev/null
[[ "$($helper topology)" == "BOE|Panel|ABC::Dell|U2723QE|XYZ" ]]

# Real laptops (e.g. Apple) report empty make/model/serial; the fingerprint
# must fall back to the connector name instead of erroring.
jq '[.[] | .make = "" | .model = "" | .serial = ""]' "$TEST_MONITORS" >"$TEST_MONITORS.empty"
cp "$TEST_MONITORS" "$TEST_MONITORS.saved"
mv "$TEST_MONITORS.empty" "$TEST_MONITORS"
empty_state=$($helper state)
jq -e '.[0].fingerprint == "eDP-1" and .[1].fingerprint == "DP-1"' <<<"$empty_state" >/dev/null
mv "$TEST_MONITORS.saved" "$TEST_MONITORS"

# Upstream regression guard: some Hyprland builds (main ~v0.56.x) report the
# JSON "disabled" field inverted (tf(m_enabled)); state must derive the flag
# from the active monitor list, never trusting the raw field.
cp "$TEST_MONITORS" "$TEST_MONITORS.okfield"
jq 'map(.disabled = true)' "$TEST_MONITORS.okfield" >"$TEST_MONITORS"
jq -e 'all(.disabled == false)' <<<"$($helper state)" >/dev/null \
  || { echo "inverted disabled field leaked into state" >&2; exit 1; }
mv "$TEST_MONITORS.okfield" "$TEST_MONITORS"

# A genuinely disabled output (absent from the active list) stays disabled.
dis_cfg=$(jq -c '.[1].disabled = true' <<<"$state")
$helper apply "$dis_cfg" >/dev/null
$helper state | jq -e '.[1].disabled == true and .[0].disabled == false' >/dev/null \
  || { echo "genuinely disabled output not reported as disabled" >&2; exit 1; }
$helper apply "$state" >/dev/null

[[ $($helper pending | jq -r '.pending') == "false" ]]

# `apply` changes the layout immediately and does NOT arm a rollback timer.
apply_config=$(jq -c '[.[0] + {x:3840}, .[1] + {x:0}]' <<<"$state")
: >"$TEST_SYSTEMD_CALLS"
: >"$TEST_CALLS"
$helper apply "$apply_config" >/dev/null
$helper state | jq -e '.[0].x == 3840 and .[1].x == 0' >/dev/null
if grep -q 'rollback' "$TEST_SYSTEMD_CALLS"; then
  echo "apply must not schedule a rollback" >&2
  exit 1
fi
[[ ! -e $XDG_STATE_HOME/omarchy-control-panel/pending.json ]]
# restore for the following cases
$helper apply "$state" >/dev/null

# Only the changed output is re-configured; identical outputs are skipped so
# the compositor does not tear down panels sitting on them.
: >"$TEST_CALLS"
unchanged=$(jq -c '.[0].y += 10' <<<"$state")
$helper apply "$unchanged" >/dev/null
grep -q 'output = "eDP-1"' "$TEST_CALLS" || { echo "expected eDP-1 to be applied" >&2; exit 1; }
if grep -q 'output = "DP-1"' "$TEST_CALLS"; then
  echo "unchanged DP-1 must not be re-applied" >&2
  exit 1
fi
# A fully identical config is a no-op.
: >"$TEST_CALLS"
$helper apply "$($helper state)" >/dev/null
if grep -q 'hl.monitor' "$TEST_CALLS"; then
  echo "identical config must not touch any output" >&2
  exit 1
fi
$helper apply "$state" >/dev/null

# Scales are auto-corrected to the nearest Hyprland-honoured value before
# applying, so an out-of-range request never reaches the compositor.
clamped=$(jq -c '.[0].scale = 1.85 | .[1].scale = 1.35' <<<"$state")
: >"$TEST_CALLS"
$helper apply "$clamped" >/dev/null
grep -q 'scale = 2' "$TEST_CALLS" || { echo "expected eDP-1 scale clamped to 2" >&2; exit 1; }
grep -q 'scale = 1.3333333333333333' "$TEST_CALLS" || { echo "expected DP-1 scale clamped to 4/3" >&2; exit 1; }
$helper apply "$state" >/dev/null

config=$(jq -c '[.[0] + {x:3840,transform:1,mode:"1920x1200@60.001Hz"}, .[1] + {x:0}]' <<<"$state")
$helper preview "$config" >/dev/null
# The helper canonicalizes refresh rates to at most two decimals before eval;
# 60.001 therefore becomes 60, matching what Hyprland reliably honours.
grep -q '^hl.monitor({ output = "eDP-1", mode = "1920x1200@60", position = "3840x0", scale = 1, transform = 1 })$' "$TEST_CALLS"
grep -Eq -- '^-f .*/display-manager rollback-after 15 [0-9a-f]{32}$' "$TEST_SYSTEMD_CALLS"
token=$(tail -n1 "$TEST_SYSTEMD_CALLS" | awk '{print $NF}')
$helper state | jq -e '.[0].x == 3840 and .[0].transform == 1 and .[1].x == 0' >/dev/null
# A timer from an older preview wakes up and does nothing.
$helper rollback-after 0 0123456789abcdef0123456789abcdef >/dev/null
$helper state | jq -e '.[0].x == 3840' >/dev/null
# The current timer rolls the preview back when nobody pressed Keep.
$helper rollback-after 0 "$token" >/dev/null
$helper state | jq -e '.[0].x != 3840' >/dev/null
[[ ! -e $XDG_STATE_HOME/omarchy-control-panel/pending.json ]]
# Keep removes the token, so the timer is a no-op afterwards.
$helper preview "$config" >/dev/null
token=$(tail -n1 "$TEST_SYSTEMD_CALLS" | awk '{print $NF}')
$helper confirm >/dev/null
$helper rollback-after 0 "$token" >/dev/null
$helper state | jq -e '.[0].x == 3840' >/dev/null

# Reject an invalid configuration (mirror onto itself, overlapping layouts).
for invalid in \
  '[]' \
  "$(jq -c '.[1].name = .[0].name' <<<"$state")" \
  "$(jq -c '.[1].x = 1000' <<<"$state")" \
  "$(jq -c '.[1].x = 500' <<<"$state")" \
  "$(jq -c '.[0].mirror = .[0].name' <<<"$state")" \
  "$(jq -c '.[0].mirror = "missing"' <<<"$state")"; do
  if $helper preview "$invalid" >/dev/null 2>&1; then
    echo "Expected invalid configuration to fail" >&2
    exit 1
  fi
done

# A position/transform change the compositor rejects must roll back and
# leave no stale pending snapshot.
rejected=$(jq -c '.[0].x += 100 | .[0].transform = 3' <<<"$state")
touch "$TEST_FAIL_NEXT_EVAL"
if $helper preview "$rejected" >/dev/null 2>&1; then
  echo "Expected a rejected position/transform change to roll back" >&2
  exit 1
fi
[[ ! -e $XDG_STATE_HOME/omarchy-control-panel/pending.json ]]

# A compositor command failure must roll back to the snapshot.
touch "$TEST_FAIL_NEXT_EVAL"
if $helper preview "$state" >/dev/null 2>&1; then
  echo "Expected a compositor command failure to roll back" >&2
  exit 1
fi
[[ ! -e $XDG_STATE_HOME/omarchy-control-panel/pending.json ]]

# Mirror then revert restores the original.
state=$($helper state)
mirror_config=$(jq -c '.[0].mirror = .[1].name' <<<"$state")
$helper preview "$mirror_config" >/dev/null
$helper state | jq -e '.[0].mirror == "DP-1"' >/dev/null
$helper revert >/dev/null
$helper state | jq -e '.[0].mirror == ""' >/dev/null

# Intermediate scales (--allow-intermediate): Retina 3456x2234 accepts 1.5
# without clamping to 2, enables debug:disable_scale_checks BEFORE hl.monitor,
# detects small scale steps (1.2 -> 1.25), and persists the config line above
# "-- Display layout". Turning back to --strict-scales snaps 1.5 -> 2 and drops
# the config line.
cat >"$TEST_MONITORS" <<'JSON'
[
  {"name":"eDP-1","description":"Apple","make":"Apple","model":"Panel","serial":"1","disabled":false,"focused":true,"width":3456,"height":2234,"refreshRate":120,"x":0,"y":0,"scale":2,"transform":0,"mirrorOf":"none","availableModes":["3456x2234@120.00Hz"]},
  {"name":"DP-1","description":"Desk","make":"Dell","model":"U2723QE","serial":"2","disabled":false,"focused":false,"width":2560,"height":1440,"refreshRate":60,"x":1728,"y":0,"scale":1.25,"transform":0,"mirrorOf":"none","availableModes":["2560x1440@60.00Hz"]}
]
JSON
retina_state=$($helper state)
retina_150=$(jq -c '[.[0] + {scale:1.5}, .[1] + {x:2304}]' <<<"$retina_state")
: >"$TEST_CALLS"
$helper apply --allow-intermediate "$retina_150" >/dev/null
$helper state | jq -e '.[0].scale == 1.5 and .[1].x == 2304' >/dev/null \
  || { echo "expected intermediate scale 1.5 to be applied without clamping" >&2; exit 1; }
cfg_line=$(grep -n 'disable_scale_checks = true' "$TEST_CALLS" | head -n1 | cut -d: -f1)
mon_line=$(grep -n 'hl\.monitor' "$TEST_CALLS" | head -n1 | cut -d: -f1)
[[ -n $cfg_line && -n $mon_line && $cfg_line -lt $mon_line ]] \
  || { echo "disable_scale_checks = true must precede hl.monitor calls" >&2; exit 1; }
lua_file="$XDG_CONFIG_HOME/hypr/control-panel.lua"
lua_cfg=$(grep -n 'disable_scale_checks = true' "$lua_file" | head -n1 | cut -d: -f1)
lua_disp=$(grep -n '^-- Display layout$' "$lua_file" | head -n1 | cut -d: -f1)
[[ -n $lua_cfg && -n $lua_disp && $lua_cfg -lt $lua_disp ]] \
  || { echo "disable_scale_checks = true must precede -- Display layout in control-panel.lua" >&2; exit 1; }

# Small step (1.2 -> 1.25, delta 0.05) must still be detected as a change.
retina_120=$(jq -c '[.[0] + {scale:1.2}, .[1] + {x:2880}]' <<<"$retina_state")
$helper apply --allow-intermediate "$retina_120" >/dev/null
retina_125=$(jq -c '[.[0] + {scale:1.25}, .[1] + {x:2765}]' <<<"$retina_state")
$helper apply --allow-intermediate "$retina_125" >/dev/null
$helper state | jq -e '.[0].scale == 1.25 and .[1].x == 2765' >/dev/null \
  || { echo "expected 1.2 -> 1.25 scale step to be applied" >&2; exit 1; }

# Strict mode disables scale checks, snaps 1.5 back to 2, and cleans Lua.
strict_back=$(jq -c '[.[0] + {scale:2}, .[1] + {x:1728}]' <<<"$retina_state")
: >"$TEST_CALLS"
$helper apply --strict-scales "$strict_back" >/dev/null
grep -q 'disable_scale_checks = false' "$TEST_CALLS" \
  || { echo "expected --strict-scales to disable scale check override" >&2; exit 1; }
if grep -q 'disable_scale_checks' "$lua_file"; then
  echo "expected --strict-scales to remove disable_scale_checks from control-panel.lua" >&2
  exit 1
fi

# Color & HDR: state exposes caps/color, preview applies canonical HDR Lua,
# revert explicitly restores previous cm without polluting Lua, invalid/unsafe
# cm values are rejected, and a compositor HDR rejection fails hard & rolls back.
cat >"$TEST_MONITORS" <<'JSON'
[
  {"name":"eDP-1","description":"Apple","make":"Apple","model":"Panel","serial":"1","disabled":false,"focused":true,"width":3456,"height":2234,"refreshRate":120,"x":0,"y":0,"scale":2,"transform":0,"mirrorOf":"none","availableModes":["3456x2234@120.00Hz"],"currentFormat":"XRGB8888","colorManagementPreset":"edid","sdrBrightness":1,"sdrSaturation":1,"hardwareDetails":{"backend":"drm","hdr":false,"chroma":true,"bt2020":false}},
  {"name":"DP-1","description":"LG HDR","make":"LG","model":"HDR QHD","serial":"2","disabled":false,"focused":false,"width":2560,"height":1440,"refreshRate":60,"x":1728,"y":0,"scale":1.25,"transform":0,"mirrorOf":"none","availableModes":["2560x1440@60.00Hz"],"currentFormat":"XRGB8888","colorManagementPreset":"srgb","sdrBrightness":1,"sdrSaturation":1,"hardwareDetails":{"backend":"drm","hdr":true,"chroma":true,"bt2020":true}}
]
JSON
hdr_state=$($helper state)
jq -e '.[0].caps.known == true and .[0].caps.hdr == false and .[0].color.preset == "edid" and .[1].caps.hdr == true and .[1].color.bitdepth == 8' <<<"$hdr_state" >/dev/null \
  || { echo "state did not report caps/color properly" >&2; exit 1; }

# Reject invalid cm (Lua injection guard) and HDR without 10-bit.
for bad_color in \
  "$(jq -c '.[1] += {cm:"hdr\"; os.execute(\"id\")", bitdepth:10}' <<<"$hdr_state")" \
  "$(jq -c '.[1] += {cm:"hdr", bitdepth:8}' <<<"$hdr_state")" \
  "$(jq -c '.[1] += {cm:"wide", bitdepth:8}' <<<"$hdr_state")"; do
  if $helper preview "$bad_color" >/dev/null 2>&1; then
    echo "Expected invalid color configuration to be rejected" >&2
    exit 1
  fi
done

# Preview HDR on DP-1 -> emits canonical color suffix, then revert restores srgb & clean Lua.
hdr_on=$(jq -c '.[1] += {cm:"hdr", bitdepth:10, sdrBrightness:1.2, sdrSaturation:1.05, sdrEotf:"gamma22"}' <<<"$hdr_state")
: >"$TEST_CALLS"
$helper preview "$hdr_on" >/dev/null
grep -qF 'bitdepth = 10, cm = "hdr", sdrbrightness = 1.2, sdrsaturation = 1.05, sdr_eotf = "gamma22"' "$TEST_CALLS" \
  || { echo "expected canonical HDR Lua suffix in eval" >&2; exit 1; }
grep -qF 'bitdepth = 10, cm = "hdr", sdrbrightness = 1.2, sdrsaturation = 1.05, sdr_eotf = "gamma22"' "$lua_file" \
  || { echo "expected canonical HDR Lua suffix persisted" >&2; exit 1; }
$helper state | jq -e '.[1].color.preset == "hdr" and .[1].color.bitdepth == 10' >/dev/null
: >"$TEST_CALLS"
$helper revert >/dev/null
grep -qF 'bitdepth = 8, cm = "srgb"' "$TEST_CALLS" \
  || { echo "revert must explicitly restore previous cm to Hyprland" >&2; exit 1; }
if grep -q 'cm = ' "$lua_file"; then
  echo "revert of previously unmanaged monitor must leave control-panel.lua clean" >&2
  exit 1
fi

# Compositor rejecting HDR (falls back to srgb) must fail hard and not report ok.
touch "$TEST_REJECT_HDR"
if $helper preview "$hdr_on" >/dev/null 2>&1; then
  echo "Expected compositor-rejected HDR to fail preview" >&2
  exit 1
fi
rm -f "$TEST_REJECT_HDR"

echo "display-manager helper tests passed"
