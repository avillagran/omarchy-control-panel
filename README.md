[Install](#install)

# Omarchy Control Panel

A system settings panel for **Omarchy / Hyprland**, built as an Omarchy shell plugin (Quickshell/QML). Familiar for users coming from macOS, useful for everyone.

**Scroll inertia, like on macOS:** swipe with two fingers and lift them, and
the page keeps scrolling and slows down. A fast mouse-wheel spin can coast the
same way. It comes from
[omarchy-hyprland-inertia](https://github.com/avillagran/omarchy-hyprland-inertia),
a small Hyprland plugin that loads into the Hyprland Omarchy already runs.
Turn it on in the Trackpad tab, for the touchpad and for the mouse wheel
([details](#scroll-inertia)).

![Trackpad](screenshot-1-trackpad.png)

## Install

One command, from a terminal in your Omarchy desktop session:

```bash
omarchy plugin add https://github.com/avillagran/omarchy-control-panel --enable --yes
```

That is Omarchy's own plugin manager: it clones this repository, validates it
and puts the panel's widget on the bar, ready to click, in the current session.
Nothing else is downloaded, nothing runs as root and no Hyprland is replaced.

Requires Omarchy with a running Hyprland desktop, Git, Python 3, jq and
Quickshell (all part of Omarchy). Scroll inertia also needs `base-devel` the
first time you turn it on ([details](#scroll-inertia)).

Update:

```bash
omarchy plugin update io.github.avillagran.omarchy-control-panel --yes
```

### Apple Silicon HDR fix (one-liner)

On Apple Silicon Macs running `linux-aurora` (such as `7.3.0.aurora11`), HDR on external HDMI displays and on internal Mini-LED XDR panels (DCP firmware `13.5`) needs three `appledrm` fixes until they ship in a newer `linux-aurora` release: binding `AppleDCPPS190` as an HDR10 static metadata service ([aurora-silicon/linux#3777](https://github.com/aurora-silicon/linux/pull/3777)), admitting 12-bit YCbCr 4:2:2 when compositors set `max bpc = 10` ([aurora-silicon/linux#5721](https://github.com/aurora-silicon/linux/pull/5721)), and enabling internal panel EDR (up to 1600 nits, hardware PQ EOTF + BT.2020→Display P3 CSC) on DCP firmware `13.5` ([aurora-silicon/linux#5748](https://github.com/aurora-silicon/linux/pull/5748)).

Install Control Panel and build the matching out-of-tree `appledrm.ko` override (verifies 100% `__ksymtab_*` exported symbol parity against the stock module, keeps the stock module untouched, backs up the stock initramfs with a Limine fallback entry, and skips any patch already present upstream):

```bash
bash ~/.config/omarchy/plugins/io.github.avillagran.omarchy-control-panel/scripts/apple-hdr-fix.sh
```

Check status (no sudo) or undo the kernel override cleanly:

```bash
bash ~/.config/omarchy/plugins/io.github.avillagran.omarchy-control-panel/scripts/apple-hdr-fix.sh --status
bash ~/.config/omarchy/plugins/io.github.avillagran.omarchy-control-panel/scripts/apple-hdr-fix.sh --uninstall
```

Control Panel never runs `sudo` itself; when an Apple Silicon machine needs the kernel override, the Displays tab shows this same one-liner with a **Copy one-liner** button.

## Remove

```bash
omarchy plugin remove io.github.avillagran.omarchy-control-panel --yes
```

Then, to leave no trace (all optional, none of it runs without the panel):

- Delete `~/.config/hypr/control-panel.lua` and
  `~/.config/hypr/control-panel-gestures.lua`, and the `require("control-panel")`
  line (or `pcall(require, "hypr.control-panel")`) the panel added to `~/.config/hypr/hyprland.lua`.
- Delete `~/.local/state/omarchy/control-panel-prefs.json`,
  `~/.local/state/omarchy/control-panel-profiles.json`,
  `~/.local/state/omarchy/control-panel-display-topology` and the inertia build
  in `~/.local/state/omarchy/control-panel-inertia/`.
- Inertia unloads at the next login; to unload it now:
  `hyprctl plugin unload "$(cat ~/.local/state/omarchy/control-panel-inertia/loaded)"`.

## Features

A quick settings panel summoned from the Omarchy bar. It manages settings without touching `/usr/share/omarchy` and without sudo:

- **Trackpad / Mouse** (tuned for the Apple MTP multi-touch, which Hyprland classifies as a mouse):
  - Tap to click (no physical press)
  - Natural/inverted scrolling (per-device via `natural_scroll` + `scroll_factor`)
  - Inertial scrolling for the touchpad and, optionally, the mouse wheel ([omarchy-hyprland-inertia](https://github.com/avillagran/omarchy-hyprland-inertia), [details](#scroll-inertia))
  - 3-finger swipe to switch workspaces, into empty ones too or only between busy ones
- **Animations**: system animations, workspace transition, flat pointer acceleration, speed/sensitivity
- **Windows**: inner/outer gaps, font size, Omarchy's square single-window and no-gaps toggles, animations, `SUPER+SHIFT+S` screenshots and workspace distribution (on Omarchy 4.6 and later, Omarchy's own per-monitor workspaces are left in charge)
- **Displays**: layout, resolution/refresh/orientation/scale (with effective logical resolution readout and an opt-in **Intermediate scales** toggle that unlocks 125%, 150%, 175%, etc. on any panel via `debug:disable_scale_checks`), per-display **Color & HDR** (10-bit PQ HDR with SDR brightness/saturation/tone-curve controls and 15 s rollback on HDR-capable monitors, plus Display P3 / EDID / 10-bit profile selection on non-HDR panels), a color per monitor, and square/rounded/circle/none workspace indicators in the bar. Profiles remember a separate layout for each physical monitor combination using EDID identity rather than connector names.
- **Devices**: keyboard backlight, APFS (macOS disks): mount and unmount through udisks (`udisksctl`, polkit asks when needed). The driver, [linux-apfs-rw-dkms](https://aur.archlinux.org/packages/linux-apfs-rw-dkms), comes from the AUR; the panel only links to it.
- **Keyboard & Language**: physical layout, system language
- **Task Manager**: [omarchy-task-manager](https://github.com/avillagran/omarchy-task-manager) pauses memory-hungry apps before the desktop freezes. It stays its own plugin and repo. Control Panel > Task Manager shows Omi, live CPU/RAM and the activity graph; its switch adds it through `omarchy plugin add` the first time you turn it on, and enables or disables it with `omarchy plugin enable|disable` after that.
- **OmaBridge (optional, off by default)**: private links between your devices ([details](#omabridge))
- **Night light**, and more

## Development: unified tooltips

[Omarchy PR #15694](https://github.com/omacom/omarchy/pull/15694) adds shared themed hints and optional interactive cards. This Control Panel integration adds live appearance settings at the end of Windows, translated into all 19 UI languages.

## What's new in 1.0.9

- **Screenshots with `SUPER+SHIFT+S`**: a new switch in Windows, off by
  default. It replaces the Omarchy shortcut on that key (Google Maps in most
  regions), which comes back when you turn it off.

## What's new in 1.0.8

- **No more gesture errors on a fresh Omarchy 4.6**: the panel's 3-finger swipe replaces Omarchy's own instead of clashing with it. Gesture files from older versions are repaired when the panel opens.
- **The 3-finger swipe follows natural scrolling** as soon as you toggle it.
- **Settings survive a Hyprland reload on new installs**: the panel adds the line that loads `control-panel.lua` to `hyprland.lua` when it is missing.

## What's new in 1.0.7

- **OmaBridge is now optional and off by default**: its page appears only
  after turning on **OmaBridge** in Profiles, and the panel no longer looks
  for the copy bundled with the discontinued Omarchy T3 Code.

## What's new in 1.0.6

- **Inertia builds on Hyprland 0.56 too** (Omarchy 4.5), not only on 0.57.
- **Reinstall inertia** retries a build that failed before, and the header
  alert says why when it still fails.
- **APFS disks mount through udisks**: no more copy-and-run root commands or
  `/etc/fstab` edits; the driver button opens its AUR page.

## What's new in 1.0.5

- **Inertia repairs itself after updates**: an Omarchy update can rebuild
  Hyprland against newer libraries without changing its version, and the old
  inertia build stopped loading. The build now follows Hyprland's full header,
  the bar reloads inertia at login and after every Hyprland reload, and if it
  still cannot load the panel says so (a dismissible alert in its header and a
  notification with a **Reinstall inertia** button).
- **Swipe into empty workspaces**: a new switch under the 3-finger swipe. On
  (the default), swiping moves to the next workspace even when it is empty,
  like Omarchy's own gesture; off, it only cycles workspaces with windows.
- **One-command install with Omarchy's plugin manager**: the download-and-run
  installer, the retired Hyprland scroll-patch installer and its patches are
  gone. Task Manager is no longer installed automatically on first launch.

## What's new in 1.0.4

- **Omarchy's per-monitor workspaces stay in charge**: Omarchy 4.6 gives every
  monitor its own block of ten workspaces and renumbers, on each config
  reload, any workspace sitting in another monitor's block. The panel's own
  workspace rules (1-5 on one monitor, 6-10 on the next) fought that, so
  windows jumped to workspaces such as 26 or 261. When Omarchy's
  `monitor-workspaces.lua` is present, the panel now writes no workspace rules
  and removes the ones it wrote before. The bar's colored workspaces follow the
  same rules as Omarchy's bar: each bar shows its own monitor's workspaces,
  numbered 1-10 like Super + 1-0, in that monitor's color. Older Omarchy
  versions keep the panel's distribution.

## What's new in 0.5

- **Monitor hotplug without the panel open**: the always-running bar widget
  now resyncs displays when a monitor is connected or disconnected, and once
  at shell start. It restores the active profile's layout for that exact
  monitor combination, places an unsaved monitor flush to the right instead
  of overlapping, redistributes workspace ranges, and keeps
  `control-panel.lua` and the bar's workspace colors in sync. Disconnected
  monitors no longer keep workspace rules for an absent output.

- **Crash-safe scroll inertia**: the always-running bar widget now restores the
  persisted touchpad and physical mouse scroll settings when Quickshell starts.
  A lightweight watchdog repairs live values after delayed Hyprland reloads or
  another component resets them, without requiring the Control Panel window to
  be opened and without reapplying values that are already correct.

## What's new in 0.4

- **Monitor-aware profile layouts**: each profile stores layouts by the exact
  connected monitor combination (`make | model | serial`). Connecting another
  display to the same HDMI/DisplayPort connector no longer applies geometry
  belonging to a different monitor. Existing connector-based profiles remain
  compatible.
- **Reliable display persistence**: confirmed arrangements survive later
  Trackpad, Windows, Keyboard, Device, and profile edits instead of reverting
  when Hyprland reloads. Reordering displays also recalculates numbered
  workspace ranges immediately.
- **Save from every section**: section headers now use one icon/title/action
  pattern, with direct saving to the active custom profile where applicable.
- **Safe `SUPER+W` behavior**: Omarchy's Chromium/Firefox window tags identify
  browsers reliably. Browser windows receive native `Ctrl+W` and close only the
  active tab; other applications close normally. The binding consumes the
  original key press and key-repeat, so terminals receive no escape-sequence
  text while the shortcut is held. It is installed by the always-running bar
  widget at login and repaired automatically after a Hyprland reload, without
  requiring the Control Panel window to be opened.
- **Safe installer reruns**: running the one-liner again updates an existing
  plugin checkout instead of leaving an older installed revision in place.

## OmaBridge

OmaBridge is optional and off by default: its page stays hidden, and the panel
never runs `omabridge`, until you turn on **OmaBridge** in Profiles. Turning it
off hides the page again.

The OmaBridge page manages private links between your devices: this device's
identity, publishing it (off by default; T3 Code and/or SSH), one-use
invitations with an optional QR code, pairing from an invitation file,
*Check again* for pairings awaiting approval, approving requests and revoking
paired devices.

A paired device can be allowed to manage this one, either when this device
accepts an invitation that asks for it (the confirmation warns what that
allows and the consent box starts unticked) or later with *Let it manage…*;
*Stop management…* withdraws it at once, and only this device can change it.
On the managing device, *Manage…* opens that device's name, publishing, relay,
pending requests and paired devices; OmaBridge on the managed device decides
what is allowed and records every change.

From *Manage…*, a device with a public address can also host a private relay
for the devices paired with it: OmaBridge suggests a URL from that device's own
certificate, and *Use on my devices…* then moves the devices you manage, and
this one last, to that relay.

A paired device that shares SSH shows *Copy SSH command*: an `ssh` command
that reaches it through OmaBridge (`omabridge connect` as its ProxyCommand),
with no port open on that device. It needs an OmaBridge that supports
`connect`.

*Connection between networks* chooses how this device reaches devices behind
NAT or with private IPs, without opening ports: n0's public relays (the
default), your own relay (for example one hosted with `omabridge relay`) or
direct connections only. Devices that already connect to this one must pair
again after the relay changes.

OmaBridge is independent of this panel, which is just a front end. The page talks only to `omabridge manage` through
`bin/omabridge-client`, one JSON request on stdin per action, so validation,
secrets and the single `omabridge-serve.service` unit stay in OmaBridge. The
helper uses `omabridge` from `PATH` or `~/.local/bin`, skipping releases that
predate `manage`. Every change of trust
asks for confirmation first. An invitation's path and QR are shown once and
forgotten when their dialog closes or the page is left; *Delete invitation
file* removes the file. Nothing from OmaBridge is logged or saved in the
panel's preferences.

When OmaBridge is missing, or too old to provide `omabridge manage`, the page
asks you to install or update it and changes nothing.

## Backup and recovery (development)

Backup, Network Devices, and the SUPER+W / SUPER+R browser shortcuts are development features hidden by default. Enable **Dev mode** from the Profiles title only when testing them.

The standalone desktop panel includes a Backup page, before Profiles, with
independent configuration and file selections, preview/confirmation, snapshot
history, and restore into an existing empty staging directory outside home.
Configurations use Git commits; plaintext file versions use rsync and hard links
where supported. Optional age public-key encryption uses full encrypted snapshots.

The UI is a four-step wizard: destination, connection/folder, content, review.
Time Capsule offers discovery or manual address entry. SMB and SFTP open the
system file manager for authentication, then verify the actual GVfs mount before
continuing. Passwords never enter the panel. Native folder pickers replace raw
paths; technical output lives under expandable details. Encryption can generate
a recovery key through a save dialog (keep it separate from backup storage).

Git and rsync are required for their respective streams; `age` enables encryption.
Guided network setup uses GIO/GVfs (`gvfs-smb` for SMB and Time Capsule), with
Avahi for discovery. The direct CLI also supports preconfigured rclone SFTP
remotes, but the wizard uses verified mounted folders for all network types.
Legacy Time Capsule firmware may require SMB options unsupported by modern
clients; compatibility must be tested with the actual device, not assumed.

This is not yet an unattended migration wizard or an exact full-home clone:
credential stores and symlinks are excluded, package inventory is saved but
packages are not reinstalled, and staged configurations are not activated.
Review restored data before applying it. See [the backup contract](docs/backup.md)
for exclusions, format, recovery procedure, limitations and fixture-only tests.

## Scroll inertia

The Trackpad tab has two switches: **Inertial scrolling** for the touchpad and
**Inertia with the mouse wheel**. Either one loads a small Hyprland plugin into
the compositor Omarchy already runs. The plugin lives in its own repository,
[omarchy-hyprland-inertia](https://github.com/avillagran/omarchy-hyprland-inertia),
meant to become an Omarchy package like its titlebars plugin; `native/inertia`
keeps a copy for systems without that package. It does not replace
Hyprland or hook its functions: it listens to touchpad scroll events and, after
the fingers lift, keeps scrolling for up to 0.8 s while slowing down. Moving
the pointer, touching the pad, clicking, typing or changing window stops it.
With the mouse-wheel switch on, a fast spin coasts once the wheel stops; a
single notch or a slow scroll stops exactly where it is, and moving the mouse
does not cut the coast. Browsers and terminals keep their own inertia.

When the `omarchy-hyprland-inertia` package is installed, the switch loads it
and builds nothing. If inertia is already on in Omarchy's own settings, the
panel leaves it alone, so it never scrolls twice. Otherwise
`bin/inertia-plugin` compiles the plugin on your machine the first time
(a few seconds; needs `base-devel`, Hyprland's headers ship with the
`hyprland` package) into `~/.local/state/omarchy/control-panel-inertia/`,
outside the plugin folder. No binary is shipped. A plugin only works with the
exact Hyprland build it was compiled for (including the library versions in its
header), so a build is kept per header. After a Hyprland update inertia pauses
until the next login, then rebuilds itself. If anything fails, Hyprland keeps
running without inertia. The bar widget reloads the plugin at login and after
each Hyprland reload; when inertia is on but cannot load, the panel shows an
alert in its header and one notification per session offers to reinstall it.

## Internationalization

- **19 UI languages**: `en`, `es`, `pt`, `fr`, `de`, `it`, `nl`, `pl`, `ru`, `ja`, `ko`, `zh`, `ar`, `tr`, `sv`, `da`, `no`, `fi`, `cs`. The new backup wizard currently has English and Spanish strings; other languages use the English fallback.
- The UI language is **auto-detected** from the system locale (no manual selector needed).
- All UI strings live in `i18n.json`, editable as plain data without touching the QML.
- The **language and keyboard-layout pickers** are searchable dropdowns (`SearchableDropdown`): they list every locale/layout available on the system with type-to-filter.
- **Missing locales**: picking an ungenerated locale shows a one-time command to install a small root-owned helper at `/usr/local/bin/omarchy-control-panel-locale-helper`. After that, "Install & apply" installs the locale in one click. The helper is installed with root ownership and mode 755, so the plugin never executes mutable plugin code as root.

## Technical notes

- **External i18n**: all UI strings live in `i18n.json` (19 fully translated languages). The UI language follows the OS locale.
- **Persistence**: state is saved to `~/.config/hypr/control-panel.lua` (re-applied on Hyprland load) and to the plugin's prefs JSON.
- **No root**: the plugin never writes to `/usr/share/omarchy` and never asks for sudo for normal operation; only essential changes via `hyprctl`. Locale changes use the root-owned `localectl` binary directly (`pkexec localectl set-locale <locale>`). Installing a *missing* locale uses a root-owned helper installed once at `/usr/local/bin/omarchy-control-panel-locale-helper` (pkexec argv, not plugin code). APFS disks mount through udisks with a fixed argv; the panel never edits `/etc/fstab`.
- **Security hardening**: all writes to user files (`~/.config/hypr/control-panel.lua`, plugin prefs JSON, and the idempotent `require("control-panel")` line in `~/.config/hypr/hyprland.lua`) go through exclusive `mktemp` temp files in the same directory followed by an atomic `mv -f` — never a predictable `*.tmp` name (which a planted symlink could redirect) and never a `>>` append (the symlink-append vector). Every file/probe read, including inside the write helpers, is byte-capped and FIFO-safe (`timeout 5 head -c 65536`) so a large or malicious file cannot hang or exhaust memory.
- **No state flicker**: the UI syncs from the Lua file (source of truth) on open, avoiding the `hyprctl` read flip-flop on mouse-class devices.

## Development note: `import QtQuick 6.11`

Every QML file imports `QtQuick 6.11` (and `QtQuick.Window 6.11`), never the
unversioned module. Qt 6.12 added a `QtQuick` `Color` singleton that shadows
`Color` from Omarchy's `qs.Commons`, leaving theme colors `undefined`
(white surfaces, black text, `Cannot read property 'background' of
undefined`). An unversioned `import QtQuick.Window` re-imports the latest
QtQuick and brings the problem back. New files must use the pinned import.

## Structure

```
manifest.json        # plugin declaration (id, kinds, entry points)
BarWidget.qml        # bar widget that summons the panel
desktop/shell.qml    # the settings window (its own Quickshell process)
desktop/Core.qml     # the settings pages
i18n.json            # UI strings in 19 languages
bin/locale-list.sh   # enumerates available system locales for the picker
bin/locale-helper    # root-owned helper for one-click locale install
write-lua-atomic.sh  # atomic, symlink-safe write of control-panel.lua
write-prefs-atomic.sh # atomic, symlink-safe write of plugin prefs
```

## Verification

Before publishing, run the smoke test:

```bash
~/.local/bin/verify-omarchy-control-panel.sh
```

It validates the manifest with `omarchy-plugin-validate`, checks for symlinks, JSON validity, and that the panel loads without errors.

## Screenshots

![Animation](screenshot-2-animation.png)
![Windows](screenshot-3-windows.png)
![Devices](screenshot-4-devices.png)
![Keyboard](screenshot-5-keyboard-a.png)
![Keyboard](screenshot-5-keyboard-b.png)

## History: retired scroll experiments

Before the inertia plugin, the panel tried to get scroll acceleration and
inertia by patching Hyprland itself. Those upstream pull requests were closed
without merging, and that approach is finished:

- [hyprwm/Hyprland#16254](https://github.com/hyprwm/Hyprland/pull/16254) (scroll
  acceleration, coast and `scroll_ignore_classes`) and
  [hyprwm/aquamarine#405](https://github.com/hyprwm/aquamarine/pull/405)
  (Wayland axis source for nested sessions): closed.
- The **Scroll feel** presets and sliders, and the Dev-mode **Apply to mouse
  wheel** switch, remain behind Dev mode. They only act on a patched Hyprland
  and do nothing on the one Omarchy ships. Mouse-wheel inertia now comes from
  the plugin's own switch.
- The combined scroll and tooltip trial installer, and the Hyprland patches
  it applied, were removed in 1.0.5. It installed a separate Hyprland binary,
  which could drift from Omarchy's and break login after an update. Machines
  that still run it can undo it with the `--uninstall` mode of the copy that
  installed it (see this repository's history before 1.0.5).

## License

MIT — see [LICENSE](LICENSE).
