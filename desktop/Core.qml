import QtQuick 6.11
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons
import qs.Ui
import "DisplayModel.js" as DisplayModel
import "WorkspaceModel.js" as WorkspaceModel
import "ProfileModel.js" as ProfileModel
import "ThemePalette.js" as ThemePalette
import "PointerFeelModel.js" as PointerFeelModel
import "ScrollFeelModel.js" as ScrollFeelModel

Item {
  id: root

  QtObject {
    id: loopGuard
    property var _ts: ({})
    property var _blk: ({})
    property string lastBlocked: ""
    property int lastBlockedCount: 0
    function check(key) {
      var now = Date.now()
      var ts = _ts[key] || []
      ts = ts.filter(function(t) { return now - t < 2000 })
      if (_blk[key]) return false
      if (ts.length >= 3) { _blk[key] = true; lastBlocked = key; lastBlockedCount = ts.length; console.error("[LOOPGUARD] " + key); return false }
      ts.push(now); _ts[key] = ts; return true
    }
    function clearAll() { _ts = {}; _blk = {}; lastBlocked = ""; lastBlockedCount = 0 }
  }

  // Desktop standalone - stubs for bar/settings
  property var bar: ({ barForeground: Color.foreground, fontFamily: Style.font.family, switchPanelFrom: function(){return false} })
  property var settings: ({})
  property string moduleName: "omarchy-control-panel"
  property string ipcTarget: "omarchy-control-panel"
  property bool manageIpc: false
  property bool opened: true
  signal closeRequested()
  function toggle(){ opened ? close() : open() }
  property var controller: QtObject { property bool open: root.opened; function show(){ root.opened = true } function hide(){ root.closeRequested() } function toggle(){ root.toggle() } }
  readonly property color barForeground: Color.foreground
  property var anchorItem: null
  property var hostWidget: null
  readonly property int contentWidth: 495
  property bool externalNavigation: false

  property string statusMessage: ""

  readonly property string fontFamily: root.bar ? root.bar.fontFamily : Style.font.family
  readonly property color fg: barForeground

  // UI language follows the OS locale prefix (auto-detected from currentLocale).
  readonly property string uiLang: {
    var p = (currentLocale || "es_ES").toLowerCase().split("_")[0]
    var supported = ["en","es","pt","fr","de","it","nl","pl","ru","ja","ko","zh","ar","tr","sv","da","no","fi","cs"]
    return supported.indexOf(p) >= 0 ? p : "en"
  }
  function t(lang, key) {
    var table = i18nData[lang] || i18nData.en
    return table && table[key] !== undefined ? table[key] : (i18nData.en && i18nData.en[key] !== undefined ? i18nData.en[key] : key)
  }
  // UI strings live in i18n.json (next to this file) so they can be edited as
  // plain data without touching the QML. Fallback below covers the tab titles
  // until the external file loads; everything else comes from i18n.json.
  property var i18nData: ({
    en: { trackpad: "Trackpad", animation: "Animation", windows: "Windows", devices: "Devices", kblang: "Keyboard & Language", home: "Home" },
    es: { trackpad: "Trackpad", animation: "Animación", windows: "Ventanas", devices: "Dispositivos", kblang: "Teclado e Idioma", home: "Inicio" },
    pt: { trackpad: "Trackpad", animation: "Animação", windows: "Janelas", devices: "Dispositivos", kblang: "Teclado e Idioma", home: "Início" },
    fr: { trackpad: "Trackpad", animation: "Animation", windows: "Fenêtres", devices: "Périphériques", kblang: "Clavier et Langue", home: "Accueil" }
  })
  Process {
    id: i18nLoader
    command: ["bash", "-lc",
      "cat '" + Qt.resolvedUrl("i18n.json").toString().replace("file://", "") + "'"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try { root.i18nData = JSON.parse(text) }
        catch (e) { console.error("[mcp] i18n.json parse failed:", e) }
      }
    }
  }

  readonly property var tabs: [
    { title: t(uiLang, "trackpad"), page: 0, devOnly: false },
    { title: t(uiLang, "windows"), page: 1, devOnly: false },
    { title: t(uiLang, "displays"), page: 2, devOnly: false },
    { title: t(uiLang, "kblang"), page: 3, devOnly: false },
    { title: t(uiLang, "devices"), page: 4, devOnly: false },
    { title: t(uiLang, "omabridge"), page: 9, devOnly: false, omabridge: true },
    { title: t(uiLang, "taskManager"), page: 8, devOnly: false },
    { title: t(uiLang, "networkDevices"), page: 5, devOnly: true },
    { title: t(uiLang, "backup"), page: 6, devOnly: true },
    { title: t(uiLang, "profiles"), page: 7, devOnly: false }
  ]
  // Pages shown in the navigation: Dev mode pages and the opt-in OmaBridge page
  // stay hidden until turned on in Profiles.
  readonly property var visibleTabs: tabs.filter(function(tab) {
    return (!tab.devOnly || devMode) && (!tab.omabridge || omabridgeOn)
  })
  // Pages are numbered independently of their order in the navigation.
  readonly property int profilesPage: 7
  property int currentTab: 0
  property bool devMode: false
  // OmaBridge is optional and off until turned on in Profiles; while off its
  // page is hidden and never runs `omabridge`.
  property bool omabridgeOn: false
  // Set once the bundled Task Manager has been offered (auto-installed), so
  // turning it off in the panel sticks.
  property bool taskManagerOffered: false
  readonly property string taskManagerId: "io.github.avillagran.omarchy-task-manager"
  readonly property string taskManagerDir: "file://" + Quickshell.env("HOME") + "/.config/omarchy/plugins/" + taskManagerId
  property var networkDevices: []
  property var selectedNetworkDevice: null

  function setDevMode(on) {
    root.devMode = on
    if (!on && (root.currentTab === 5 || root.currentTab === 6))
      root.currentTab = root.profilesPage
    root.savePrefs()
  }

  function setOmabridge(on) {
    root.omabridgeOn = on
    if (!on && root.currentTab === 9)
      root.currentTab = root.profilesPage
    root.savePrefs()
  }

  // Live system state, refreshed on open.
  property bool naturalScroll: false
  property bool animationsEnabled: true
  property bool wsAnimationOn: false
  property string workspaceIndicatorMode: "none"
  property int workspaceIndicatorPadding: 4
  property string workspaceNumeralStyle: "arabic"
  property bool nightLightOn: false
  // Omarchy's permanent Hyprland flags (~/.local/state/omarchy/toggles/hypr).
  property bool squareSingleWindowOn: false
  property bool noGapsOn: false
  property real cursorSensitivity: 0
  property real trackpadSensitivity: 0
  property real trackpadScrollFactor: 1
  property string trackpadAccelProfile: "adaptive"
  property bool trackpadFeelConfigured: false
  property bool pointerFeelDirty: false
  property var pointerFeelPrevious: null
  // Scroll feel (touchpad scroll acceleration + coast). DEV ONLY: the four
  // input:touchpad:scroll_* keys only exist on a compositor built with the
  // scroll patch; on stock Hyprland they are unknown config keys and would
  // raise config errors. scrollPatchSupported is probed at runtime and gates
  // both the UI controls and the writeLua emission.
  property int scrollAccelProfile: 2
  property real scrollAccelSpeed: 1.0
  property real scrollAccelMax: 3.0
  property int scrollDecel: 600
  property bool mouseScrollFeelEnabled: false
  property bool scrollFeelConfigured: false
  property string scrollIgnoreMode: "browsers"
  property bool scrollIgnoreSupported: false
  property bool scrollPatchProbed: false
  property bool scrollPatchSupported: false
  property bool mouseScrollPatchSupported: false
  // Plugin mode: on a stock Hyprland, omarchy-hyprland-inertia 0.1.2+ is
  // loaded and the card drives its coast length and app scope instead.
  property bool inertiaPluginFeel: false
  readonly property bool scrollPluginMode: !scrollPatchSupported && inertiaPluginFeel
  readonly property bool scrollFeelLive: scrollPatchSupported || inertiaPluginFeel
  property bool disableWhileTyping: true
  property bool clickfingerBehavior: true
  property int practiceHits: 0
  property int practiceTargetIndex: 0
  property bool flatAccel: false
  property int gapsIn: 6
  property int gapsOut: 10
  property int fontBaseSize: 12
  property int cursorSize: 24
  property string kbLayout: "us"
  property int singleMonitorWorkspaces: 10
  property int multiMonitorWorkspaces: 5
  property string workspaceTopology: ""
  property string currentLocale: ""
  property string customLocale: ""
  property int slowSyncLeft: 0

  // Physical-keyboard pairing suggestion for the chosen OS locale.
  readonly property string suggestedLayout: {
    var l = currentLocale.toLowerCase()
    if (l.indexOf("es_es") === 0) return "es"
    if (l.indexOf("es_") === 0) return "latam"
    if (l.indexOf("en_gb") === 0) return "gb"
    if (l.indexOf("en") === 0) return "us"
    if (l.indexOf("pt") === 0) return "br"
    if (l.indexOf("fr") === 0) return "fr"
    if (l.indexOf("de") === 0) return "de"
    return ""
  }
  property bool suggestionDismissed: false
  onSuggestedLayoutChanged: suggestionDismissed = false
  readonly property bool showSuggestion: suggestedLayout !== ""
    && !suggestionDismissed
    && kbLayout.split(",")[0] !== suggestedLayout

  // Keyboard backlight (MacBooks and other laptops with *kbd_backlight*).
  property int kbBacklightPct: 50
  property bool kbdLedFound: false
  readonly property bool hasKbBacklight: kbdLedFound

  property bool swipe3On: false
  // Swipe also lands on empty workspaces (r±1, like Omarchy's own gesture);
  // off = only cycle workspaces that already have windows (e±1).
  property bool swipeEmptyOn: true
  property bool trackpadGesturesInstalled: false
  property bool kittyInstalled: true
  property bool inertiaOn: false
  property bool inertiaMouseOn: false
  // "ok" | "off" | "missing" from `inertia-plugin check`: inertia was turned on
  // here but Hyprland is running without it (an update, a removed package…).
  property string inertiaHealth: ""
  property string inertiaMissingReason: ""
  property bool inertiaReinstalling: false
  property bool inertiaAlertDismissed: false
  property bool inertiaReinstallFailed: false
  property bool tapToClick: false
  property var trackpadNames: []
  property var allMiceNames: []
  property bool middleBtnOff: false
  property bool browserCloseTabOn: true
  property bool browserRefreshOn: false
  property bool screenshotShortcutOn: false
  property string defaultTerm: ""
  property string pluginDir: Qt.resolvedUrl(".").toString().replace("file://", "")
  readonly property string binDir: Quickshell.shellDir + "/../bin"
  readonly property string scriptsDir: Quickshell.shellDir + "/../scripts"
  readonly property string appleHdrFixCommand: "bash \"" + root.scriptsDir + "/apple-hdr-fix.sh\""
  property string appleHdrFixStatus: "none"
  property bool appleHdrFixCopied: false

  // Tooltip appearance is shared with the Omarchy shell, never with Hyprland.
  property bool tooltipAvailable: false
  property bool tooltipLoaded: false
  property bool tooltipBusy: false
  property string tooltipShape: "theme"
  property string tooltipBorderMode: "theme"
  property string tooltipBorderColor: "#ffffff"
  property string tooltipError: ""
  readonly property string tooltipHelperPath: root.binDir + "/tooltip-settings"

  function tooltipErrorKey(code) {
    if (code === "unavailable") return "tooltipUnavailable"
    if (code === "invalid_borderColor") return "tooltipInvalidColor"
    if (code === "invalid_file") return "tooltipInvalidFile"
    return "tooltipWriteFailed"
  }

  function readTooltips() {
    if (tooltipBusy || tooltipReadProc.running) return
    tooltipReadProc.command = ["python3", root.tooltipHelperPath, "get"]
    tooltipReadProc.running = true
  }

  function setTooltip(field, value) {
    if (!tooltipLoaded || !tooltipAvailable || tooltipBusy || tooltipReadProc.running) return
    if (field === "borderColor" && !/^#[0-9a-fA-F]{6}$/.test(value)) {
      tooltipError = "tooltipInvalidColor"
      return
    }
    tooltipBusy = true
    tooltipError = ""
    tooltipWriteProc.command = ["python3", root.tooltipHelperPath, "set", field, value]
    tooltipWriteProc.running = true
  }

  function acceptTooltipResult(output, exitCode) {
    var result
    try { result = JSON.parse(output) }
    catch (e) { tooltipError = "tooltipWriteFailed"; return }
    if (exitCode !== 0 || !result.ok) {
      tooltipError = tooltipErrorKey(result.error)
      if (result.error === "unavailable") tooltipAvailable = false
      return
    }
    tooltipAvailable = result.available === true
    tooltipShape = result.settings.shape
    tooltipBorderMode = result.settings.borderMode
    tooltipBorderColor = result.settings.borderColor
    tooltipColorInput.text = tooltipBorderColor
    tooltipLoaded = true
    tooltipError = ""
  }

  Process {
    id: tooltipReadProc
    stdout: StdioCollector { id: tooltipReadOutput; waitForEnd: true }
    onExited: function(exitCode) { root.acceptTooltipResult(tooltipReadOutput.text, exitCode) }
    onRunningChanged: if (!running && !root.tooltipLoaded && !root.tooltipError) root.tooltipError = "tooltipWriteFailed"
  }
  Process {
    id: tooltipWriteProc
    stdout: StdioCollector { id: tooltipWriteOutput; waitForEnd: true }
    onExited: function(exitCode) {
      root.acceptTooltipResult(tooltipWriteOutput.text, exitCode)
      root.tooltipBusy = false
    }
    onRunningChanged: if (!running && root.tooltipBusy) {
      root.tooltipBusy = false
      if (!root.tooltipError) root.tooltipError = "tooltipWriteFailed"
    }
  }
  onCurrentTabChanged: {
    if (currentTab === 1) readTooltips()
    if (currentTab === 2) {
      root.displayRefresh()
      readDisplayBrightness()
    } else if (root.opened && !readProc.running) {
      readProc.running = true
    }
  }
  onOpenedChanged: {
    if (opened && currentTab === 2) {
      root.displayRefresh()
      readDisplayBrightness()
    }
  }

  // APFS (Extras): driver presence + detected partitions.
  property bool apfsInstalled: false
  property var apfsList: []
  property string apfsCommandText: ""

  // Displays tab: live monitor state and the in-progress layout.
  property var displays: []
  property int displaySelectedIndex: 0
  property bool displayLoading: false
  property var monitorColors: ({})
  property var workspaceThemeColors: ({})
  // Names of outputs seen on the last state read, used to detect a hotplugged
  // (newly connected) monitor and auto-arrange it.
  property var displayKnownNames: []
  property bool displayApplying: false
  property bool displayAwaitingConfirmation: false
  // True for a few seconds after we apply a display change, so the periodic
  // display refresh does not clobber root.displays back to the (possibly not
  // yet adopted or concurrently reverted) live value before the user keeps it.
  property bool displayApplyPending: false
  // Last live/applied layout used only to classify safety. Profiles/prefs are
  // persistence, not a reliable baseline for deciding whether mode changed.
  property var displayConfirmedState: []
  property int displaySecondsRemaining: 15
  property string displayStatusMessage: ""
  property string displayRefreshMessage: ""
  // Identify-all mode: show a numbered overlay on every physical monitor.
  property bool identifyAllDisplays: false
  // Allow non-exact intermediate scales (125%, 150%, 175%, …) via Hyprland's
  // debug:disable_scale_checks option. Off by default.
  property bool intermediateScales: false
  // Persisted per-monitor color/HDR choices, keyed by monitor fingerprint.
  // Monitors absent from this map remain unmanaged (zero extra fields in Lua).
  property var displayColorPrefs: ({})
  // True while a display tile is being dragged. Suppresses the physical
  // identify overlay during the drag so Quickshell does not create/destroy
  // Wayland PanelWindows mid-gesture (which segfaults in QWaylandWindow::setGeometry).
  property bool displayDragging: false
  readonly property string displayHelperPath: root.binDir + "/display-manager"

  // Active profile auto-apply: keeps the selected profile sticky across plugin
  // restarts and monitor hotplug. lastAppliedProfileId avoids loops.
  property string lastAppliedProfileId: ""
  property bool profileApplyQueued: false

  readonly property var displaySelected: displays.length && displaySelectedIndex < displays.length ? displays[displaySelectedIndex] : null

  // Brightness of the selected display, through Omarchy's own helper (kernel
  // backlight for the built-in panel, DDC or Apple for external ones).
  // -1 = unknown or unsupported, which hides the slider.
  property int displayBrightness: -1
  property string displayBrightnessFor: ""
  // Value waiting to be written; -1 when nothing is queued. The helper drops
  // overlapping calls (flock -n), so writes run one at a time and the last
  // slider position is always the one that lands.
  property int displayBrightnessPending: -1

  function readDisplayBrightness() {
    var name = root.displaySelected ? root.displaySelected.name : ""
    root.displayBrightnessFor = name
    if (!name || root.displaySelected.disabled) { root.displayBrightness = -1; return }
    displayBrightnessRead.running = false
    displayBrightnessRead.command = ["omarchy-brightness-display", "--monitor", name]
    displayBrightnessRead.running = true
  }

  function setDisplayBrightness(pct) {
    if (!root.displayBrightnessFor) return
    root.displayBrightness = Math.max(0, Math.min(100, Math.round(pct)))
    root.displayBrightnessPending = root.displayBrightness
    if (!displayBrightnessWrite.running) root.flushDisplayBrightness()
  }

  function flushDisplayBrightness() {
    if (root.displayBrightnessPending < 0 || !root.displayBrightnessFor) return
    var pct = root.displayBrightnessPending
    root.displayBrightnessPending = -1
    displayBrightnessWrite.command = ["omarchy-brightness-display", "--no-osd",
      "--monitor", root.displayBrightnessFor, pct + "%"]
    displayBrightnessWrite.running = true
  }

  onDisplaySelectedChanged: {
    var name = root.displaySelected ? root.displaySelected.name : ""
    if (name !== root.displayBrightnessFor) root.readDisplayBrightness()
  }

  Process {
    id: displayBrightnessRead
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var pct = parseInt(text.trim())
        root.displayBrightness = isNaN(pct) ? -1 : Math.max(0, Math.min(100, pct))
      }
    }
    onExited: function(code) { if (code !== 0) root.displayBrightness = -1 }
  }

  Process {
    id: displayBrightnessWrite
    onExited: root.flushDisplayBrightness()
  }
  readonly property int displayActiveCount: displays.filter(function(d) { return !d.disabled }).length
  readonly property bool displayValidLayout: displayActiveCount > 0 && !DisplayModel.hasOverlap(displays)

  function displayColor(name) {
    return ThemePalette.resolve(root.displayColorRole(name), root.workspaceThemeColors)
  }

  function displayColorRole(name) {
    return WorkspaceModel.explicitColorRoleForMonitor(name, root.monitorColors)
  }

  function setDisplayColor(name, color) {
    if (!name) return
    var copy = Object.assign({}, root.monitorColors)
    if (WorkspaceModel.explicitColorRoleForMonitor(name, copy) === color)
      delete copy[name]
    else
      copy[name] = color
    root.monitorColors = copy
    root.savePrefs()
    root.scheduleWorkspaceWidgetSync()
    root.statusMessage = root.t(root.uiLang, "workspaceColorSaved") + " · " + name
  }

  function indicatorModeKey(mode) {
    if (mode === "square") return "indicatorSquare"
    if (mode === "rounded") return "indicatorRounded"
    if (mode === "circle") return "indicatorCircle"
    return "indicatorNone"
  }

  function setWorkspaceIndicatorMode(mode) {
    root.workspaceIndicatorMode = WorkspaceModel.normalizeIndicatorMode(mode)
    root.savePrefs()
    root.scheduleWorkspaceWidgetSync()
    root.statusMessage = root.t(root.uiLang, "workspaceIndicatorMode") + " · "
      + root.t(root.uiLang, root.indicatorModeKey(root.workspaceIndicatorMode))
  }

  function setWorkspaceIndicatorPadding(value) {
    root.workspaceIndicatorPadding = Math.max(0, Math.min(4, Math.round(value)))
    root.savePrefs()
    root.scheduleWorkspaceWidgetSync()
  }

  function setWorkspaceNumeralStyle(style) {
    root.workspaceNumeralStyle = WorkspaceModel.normalizeNumeralStyle(style)
    root.savePrefs()
    root.scheduleWorkspaceWidgetSync()
  }

  function scheduleWorkspaceWidgetSync() {
    workspaceWidgetSyncTimer.restart()
  }

  function displayParse(text) {
    try { return JSON.parse(String(text || "")) } catch (e) { return null }
  }

  function displayProcessError(text, fallback) {
    var parsed = displayParse(text)
    return parsed && parsed.error ? parsed.error : fallback
  }

  function displayRefresh(message) {
    if (!appleHdrFixProbe.running) appleHdrFixProbe.running = true
    if (displayStateProc.running) { if (message) displayRefreshMessage = message; return }
    displayRefreshMessage = message || ""
    displayLoading = true
    displayStatusMessage = message || displayStatusMessage
    displayStateProc.command = [displayHelperPath, "state"]
    displayStateProc.running = true
  }

  Process {
    id: appleHdrFixProbe
    command: ["bash", root.scriptsDir + "/apple-hdr-fix.sh", "--status-short"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var s = String(text || "").trim()
        if (s === "none" || s === "needed" || s === "pending_reboot" || s === "active" || s === "upstream") {
          root.appleHdrFixStatus = s
        }
      }
    }
  }

  Timer {
    id: appleHdrFixCopiedTimer
    interval: 2000
    repeat: false
    onTriggered: root.appleHdrFixCopied = false
  }

  // Hotplug: when the SET of connected outputs changes (a monitor is plugged or
  // unplugged) refresh the display list automatically. Reconfiguring an existing
  // output (mode/scale/position) keeps the same names, so it does not retrigger.
  readonly property string displayScreenNames: {
    var names = []
    var s = Quickshell.screens
    for (var i = 0; i < s.length; i++) names.push(s[i].name)
    names.sort()
    return names.join(",")
  }
  onDisplayScreenNamesChanged: {
    if (!root.opened) return
    // Hyprland adopts a newly plugged output (and drops an unplugged one) a
    // moment after the Wayland global appears/disappears. A single immediate
    // read races that: the helper can return the OLD monitor list and the UI
    // stays stale in both directions (connected monitor missing / disconnected
    // monitor lingering). Re-read at +1.2s and +3.5s to catch up.
    root.displayRefresh()
    displayHotplugRetry1.restart()
    displayHotplugRetry2.restart()
  }

  Timer {
    id: displayHotplugRetry1
    interval: 1200
    repeat: false
    onTriggered: root.displayRefresh()
  }
  Timer {
    id: displayHotplugRetry2
    interval: 3500
    repeat: false
    onTriggered: root.displayRefresh()
  }

  function displayUpdate(key, value) {
    if (!displaySelected) return
    var copy = DisplayModel.clone(displays)
    copy[displaySelectedIndex][key] = value
    // A scale or mode change alters the logical size but not x, which would
    // leave a gap or overlap. Reflow so every neighbour snaps flush against the
    // changed display, keeping the intended arrangement (stacked or side-by-side).
    if (key === "scale" || key === "mode") copy = DisplayModel.reflowAroundSelected(copy, displaySelectedIndex)
    displays = copy
  }

  function displayScaleFlag() {
    return root.intermediateScales ? "--allow-intermediate" : "--strict-scales"
  }

  function setIntermediateScales(on) {
    on = !!on
    if (root.intermediateScales === on) return
    root.intermediateScales = on
    root.saved.intermediateScales = on
    root.hyprSet("debug", "disable_scale_checks", on ? "true" : "false")
    root.savePrefs()
    root.writeLua()
    if (!on && DisplayModel.hasNonExactScale(root.displays)) {
      root.displays = DisplayModel.snapToExactScales(root.displays)
      root.displayApplyInstant()
    }
  }

  function displaySetResolution(value) {
    if (!displaySelected) return
    var copy = DisplayModel.clone(displays)
    var newMode = DisplayModel.nearestMode(displaySelected.modes, value, DisplayModel.refresh(displaySelected.mode))
    if (DisplayModel.canonicalMode(newMode) === DisplayModel.canonicalMode(displaySelected.mode)) return
    copy[displaySelectedIndex].mode = newMode
    if (!root.intermediateScales) {
      copy[displaySelectedIndex].scale = DisplayModel.nearestScale(newMode, copy[displaySelectedIndex].scale, false)
    }
    copy = DisplayModel.reflowAroundSelected(copy, displaySelectedIndex)
    displays = copy
    root.displayApplyChanges()
  }

  function displaySetRefresh(value) {
    if (!displaySelected) return
    var newMode = DisplayModel.nearestMode(displaySelected.modes, DisplayModel.resolution(displaySelected.mode), value)
    if (DisplayModel.canonicalMode(newMode) === DisplayModel.canonicalMode(displaySelected.mode)) return
    displayUpdate("mode", newMode)
    root.displayApplyChanges()
  }

  function displayToggleEnabled() {
    if (!displaySelected || (!displaySelected.disabled && displayActiveCount <= 1)) return
    displayUpdate("disabled", !displaySelected.disabled)
    root.displayApplyChanges()
  }

  function displaySelectedKey() {
    if (!displaySelected) return ""
    return String(displaySelected.fingerprint || displaySelected.name || "")
  }

  function displaySelectedCm() {
    if (!displaySelected) return "srgb"
    if (DisplayModel.isValidCmPreset(displaySelected.cm)) return displaySelected.cm
    if (displaySelected.color && DisplayModel.isValidCmPreset(displaySelected.color.preset))
      return displaySelected.color.preset
    return "srgb"
  }

  function displaySelectedBitdepth() {
    if (!displaySelected) return 8
    if (Number(displaySelected.bitdepth) === 10 || Number(displaySelected.bitdepth) === 8)
      return Number(displaySelected.bitdepth)
    if (displaySelected.color && Number(displaySelected.color.bitdepth) === 10) return 10
    return 8
  }

  function displaySelectedSdrBrightness() {
    if (!displaySelected) return 1.0
    if (displaySelected.sdrBrightness !== undefined) return Number(displaySelected.sdrBrightness)
    if (displaySelected.color && displaySelected.color.sdrBrightness !== undefined)
      return Number(displaySelected.color.sdrBrightness)
    return 1.0
  }

  function displaySelectedSdrSaturation() {
    if (!displaySelected) return 1.0
    if (displaySelected.sdrSaturation !== undefined) return Number(displaySelected.sdrSaturation)
    if (displaySelected.color && displaySelected.color.sdrSaturation !== undefined)
      return Number(displaySelected.color.sdrSaturation)
    return 1.0
  }

  function displaySelectedSdrMaxLuminance() {
    if (!displaySelected) return 80
    if (displaySelected.sdrMaxLuminance !== undefined) return Math.round(Number(displaySelected.sdrMaxLuminance))
    if (displaySelected.color && displaySelected.color.sdrMaxLuminance !== undefined)
      return Math.round(Number(displaySelected.color.sdrMaxLuminance))
    return 80
  }

  function displaySelectedSdrEotf() {
    if (!displaySelected) return "default"
    return DisplayModel.isValidSdrEotf(displaySelected.sdrEotf) ? displaySelected.sdrEotf : "default"
  }

  function displaySelectedHdrOn() {
    return DisplayModel.isHdrPreset(displaySelectedCm())
  }

  function displaySelectedCanHdr() {
    return !!(displaySelected && displaySelected.caps && displaySelected.caps.hdr === true)
  }

  function displaySelectedCapsKnown() {
    return !!(displaySelected && displaySelected.caps && displaySelected.caps.known === true)
  }

  function displaySelectedIsInternal() {
    return !!(displaySelected && /^eDP-/i.test(String(displaySelected.name || "")))
  }

  function displayBaseCmFor(d) {
    if (!d) return "srgb"
    var key = String(d.fingerprint || d.name || "")
    var savedEntry = key && root.displayColorPrefs ? root.displayColorPrefs[key] : null
    if (savedEntry && DisplayModel.isValidCmPreset(savedEntry.baseCm)) return savedEntry.baseCm
    if (d.baseCm && DisplayModel.isValidCmPreset(d.baseCm)) return d.baseCm
    if (d.color && DisplayModel.isValidCmPreset(d.color.preset) && !DisplayModel.isHdrPreset(d.color.preset))
      return d.color.preset
    return "srgb"
  }

  function displayPreHdrModeFor(d) {
    if (!d) return ""
    var key = String(d.fingerprint || d.name || "")
    var savedEntry = key && root.displayColorPrefs ? root.displayColorPrefs[key] : null
    if (savedEntry && savedEntry.preHdrMode && DisplayModel.modeParts(savedEntry.preHdrMode))
      return savedEntry.preHdrMode
    if (d.preHdrMode && DisplayModel.modeParts(d.preHdrMode)) return d.preHdrMode
    return ""
  }

  function displayDefaultSdrMaxLuminanceFor(d) {
    if (d && /^eDP-/.test(String(d.name || "")) && root.appleHdrFixStatus !== "none")
      return 100
    return 200
  }

  function displaySetHdr(on, forced) {
    if (!displaySelected || displayAwaitingConfirmation) return
    var copy = DisplayModel.clone(displays)
    var d = copy[displaySelectedIndex]
    var baseCm = root.displayBaseCmFor(d)
    d.baseCm = baseCm
    if (on) {
      if (!DisplayModel.isHdrPreset(d.cm) && d.mode && DisplayModel.modeParts(d.mode))
        d.preHdrMode = DisplayModel.canonicalMode(d.mode)
      d.cm = DisplayModel.isHdrPreset(d.cm) ? d.cm : "hdr"
      d.bitdepth = 10
      if (d.sdrBrightness === undefined) d.sdrBrightness = 1.0
      if (d.sdrSaturation === undefined) d.sdrSaturation = 1.0
      if (d.sdrMaxLuminance === undefined) d.sdrMaxLuminance = root.displayDefaultSdrMaxLuminanceFor(d)
      if (!DisplayModel.isValidSdrEotf(d.sdrEotf)) d.sdrEotf = "gamma22"
      if (forced) {
        d.supportsHdr = 1
        d.supportsWideColor = 1
      } else {
        delete d.supportsHdr
        delete d.supportsWideColor
      }
    } else {
      var prevMode = root.displayPreHdrModeFor(d)
      if (prevMode) d.mode = prevMode
      d.cm = baseCm
      d.bitdepth = 8
      delete d.sdrBrightness
      delete d.sdrSaturation
      delete d.sdrMaxLuminance
      delete d.sdrEotf
      delete d.preHdrMode
      delete d.supportsHdr
      delete d.supportsWideColor
    }
    displays = copy
    root.displayApplyPreview()
  }

  function displaySetColorProfile(preset) {
    if (!displaySelected || displayAwaitingConfirmation || !DisplayModel.isValidCmPreset(preset)) return
    var copy = DisplayModel.clone(displays)
    var d = copy[displaySelectedIndex]
    d.baseCm = root.displayBaseCmFor(d)
    var wasHdr = DisplayModel.isHdrPreset(d.cm)
    if (!wasHdr && DisplayModel.isHdrPreset(preset) && d.mode && DisplayModel.modeParts(d.mode))
      d.preHdrMode = DisplayModel.canonicalMode(d.mode)
    d.cm = preset
    if (DisplayModel.isHdrPreset(preset) || preset === "wide") {
      d.bitdepth = 10
      if (DisplayModel.isHdrPreset(preset)) {
        if (d.sdrBrightness === undefined) d.sdrBrightness = 1.0
        if (d.sdrSaturation === undefined) d.sdrSaturation = 1.0
        if (d.sdrMaxLuminance === undefined) d.sdrMaxLuminance = root.displayDefaultSdrMaxLuminanceFor(d)
        if (!DisplayModel.isValidSdrEotf(d.sdrEotf)) d.sdrEotf = "gamma22"
      }
    } else if (d.bitdepth !== 8 && d.bitdepth !== 10) {
      d.bitdepth = root.displaySelectedBitdepth()
    }
    if (!DisplayModel.isHdrPreset(preset)) {
      if (wasHdr) {
        var prevMode = root.displayPreHdrModeFor(d)
        if (prevMode) d.mode = prevMode
      }
      delete d.sdrBrightness
      delete d.sdrSaturation
      delete d.sdrMaxLuminance
      delete d.sdrEotf
      delete d.preHdrMode
      delete d.supportsHdr
      delete d.supportsWideColor
    }
    displays = copy
    root.displayApplyPreview()
  }

  function displaySetBitdepth(depth) {
    if (!displaySelected || displayAwaitingConfirmation) return
    var bd = Number(depth) === 10 ? 10 : 8
    var copy = DisplayModel.clone(displays)
    var d = copy[displaySelectedIndex]
    d.baseCm = root.displayBaseCmFor(d)
    if (!DisplayModel.isValidCmPreset(d.cm)) d.cm = root.displaySelectedCm()
    if (bd === 8 && (DisplayModel.isHdrPreset(d.cm) || d.cm === "wide")) return
    d.bitdepth = bd
    displays = copy
    root.displayApplyPreview()
  }

  function displaySetSdrEotf(eotf) {
    if (!displaySelected || displayAwaitingConfirmation || !DisplayModel.isValidSdrEotf(eotf)) return
    var copy = DisplayModel.clone(displays)
    var d = copy[displaySelectedIndex]
    if (!DisplayModel.isHdrPreset(d.cm)) return
    if (eotf === "default") delete d.sdrEotf
    else d.sdrEotf = eotf
    displays = copy
    // Apply sdr_eotf live directly (hyprctl monitors -j does not expose
    // sdr_eotf, so display-manager's diff would otherwise skip a pure EOTF
    // change).
    var suffix = DisplayModel.monitorColorSuffix(d)
    var modeStr = DisplayModel.canonicalMode(d.mode)
    var posStr = Math.round(Number(d.x) || 0) + "x" + Math.round(Number(d.y) || 0)
    var mirrorStr = d.mirror ? ", mirror = " + JSON.stringify(d.mirror) : ""
    Quickshell.execDetached(["hyprctl", "eval",
      "hl.monitor({ output = " + JSON.stringify(d.name)
      + ", mode = " + JSON.stringify(modeStr)
      + ", position = " + JSON.stringify(posStr)
      + ", scale = " + (Number(d.scale) || 1)
      + ", transform = " + (Number(d.transform) || 0)
      + mirrorStr + suffix + " })"])
    root.syncDisplayColorPrefsFromDisplays(displays)
    root.saved.displays = DisplayModel.clone(displays)
    root.saveActiveProfileDisplayMap()
    root.writeLua()
    root.savePrefs()
    syncTimer.restart()
  }

  function displayStageSdr(key, val) {
    if (!displaySelected || displayAwaitingConfirmation) return
    var copy = DisplayModel.clone(displays)
    var d = copy[displaySelectedIndex]
    if (!DisplayModel.isHdrPreset(d.cm)) return
    d[key] = key === "sdrMaxLuminance"
      ? Math.round(DisplayModel.clamp(val, 80, 400, 80))
      : DisplayModel.round2(val, 1.0)
    displays = copy
    displaySdrApplyTimer.restart()
  }

  function displayResetColor() {
    if (!displaySelected || displayAwaitingConfirmation) return
    var copy = DisplayModel.clone(displays)
    var d = copy[displaySelectedIndex]
    var baseCm = root.displayBaseCmFor(d)
    var prevMode = root.displayPreHdrModeFor(d)
    var key = String(d.fingerprint || d.name || "")
    var nextStore = DisplayModel.clone(root.displayColorPrefs || {})
    delete nextStore[key]
    if (d.name) delete nextStore[d.name]
    root.displayColorPrefs = nextStore
    // Send explicit baseCm / 8-bit so live Hyprland (and Apple wide-gamut.lua)
    // leaves HDR immediately, while clearing the prefs store so future syncs
    // leave the monitor unmanaged once confirmed.
    if (prevMode) d.mode = prevMode
    d.cm = baseCm
    d.bitdepth = 8
    delete d.sdrBrightness
    delete d.sdrSaturation
    delete d.sdrMaxLuminance
    delete d.sdrEotf
    delete d.preHdrMode
    delete d.supportsHdr
    delete d.supportsWideColor
    d._resetColorAfterKeep = true
    displays = copy
    root.displayApplyPreview()
  }

  function syncDisplayColorPrefsFromDisplays(list) {
    var next = DisplayModel.clone(root.displayColorPrefs || {})
    var rows = list || []
    for (var i = 0; i < rows.length; i++) {
      var d = rows[i]
      if (!d || !d.name || WorkspaceModel.isVirtualDisplay(d)) continue
      var key = String(d.fingerprint || d.name)
      if (d._resetColorAfterKeep) {
        delete next[key]
        delete next[d.name]
        delete d.cm
        delete d.bitdepth
        delete d.sdrBrightness
        delete d.sdrSaturation
        delete d.sdrMaxLuminance
        delete d.sdrEotf
        delete d.preHdrMode
        delete d.supportsHdr
        delete d.supportsWideColor
        delete d.baseCm
        delete d._resetColorAfterKeep
        continue
      }
      var entry = DisplayModel.extractColorEntry(d, root.displayBaseCmFor(d))
      if (entry) next[key] = entry
    }
    root.displayColorPrefs = next
  }

  Timer {
    id: displaySdrApplyTimer
    interval: 220
    repeat: false
    onTriggered: root.displayApplyInstant()
  }

  function displayApplyPreview() {
    console.warn("[CP] displayApplyPreview called, awaiting=" + root.displayAwaitingConfirmation + " applying=" + root.displayApplying + " valid=" + root.displayValidLayout)
    // Never start a new preview while one is already awaiting confirmation:
    // the snapshots/rollback timers would chain and corrupt the state.
    if (!displayValidLayout || displayApplying || displayAwaitingConfirmation) return
    displayApplying = true
    displayStatusMessage = "Applying preview…"
    displayApplyProc.command = [displayHelperPath, "preview", root.displayScaleFlag(), JSON.stringify(DisplayModel.clone(displays))]
    displayApplyProc.running = true
  }

  // Apply safe, easily-reversible changes (scale, position) immediately, with
  // no rollback timer. Resolution/orientation still go through the preview +
  // Keep/Revert flow because a bad mode can leave the screen unusable.
  function displayApplyInstant() {
    console.warn("[CP] displayApplyInstant")
    if (!displayValidLayout || displayInstantProc.running) return
    // Suppress the periodic refresh from clobbering root.displays for 3s while
    // the new scale settles in Hyprland (or a concurrent hyprctl reload would
    // revert it). displayApplyPending clears itself via applySettleTimer.
    root.displayApplyPending = true
    applySettleTimer.restart()
    displayInstantProc.command = [displayHelperPath, "apply", root.displayScaleFlag(), JSON.stringify(DisplayModel.clone(displays))]
    displayInstantProc.running = true
  }

  function displayApplyChanges() {
    if (DisplayModel.requiresConfirmation(root.displays, root.displayConfirmedState))
      root.displayApplyPreview()
    else
      root.displayApplyInstant()
  }

  // Safe alignment and scale updates are applied directly. Mode and orientation
  // changes still require the existing preview/Keep confirmation before saving.
  function displaySave() {
    if (!displayValidLayout || displayApplying || displayAwaitingConfirmation) return
    displayApplyChanges()
  }

  // Clears displayApplyPending a few seconds after an instant apply and
  // re-reads live Hyprland state so any compositor-side quantization or color
  // adjustment is reflected in the UI.
  Timer {
    id: applySettleTimer
    interval: 2000
    repeat: false
    onTriggered: {
      root.displayApplyPending = false
      root.displayRefresh()
    }
  }

  // Keep Displays controls synced with external Hyprland changes (hyprctl,
  // brightness keys, hotplug) while the tab is open and idle.
  Timer {
    id: displayLiveSyncTimer
    interval: 2500
    repeat: true
    running: root.opened && root.currentTab === 2
      && !root.displayApplying
      && !root.displayAwaitingConfirmation
      && !root.displayApplyPending
      && !root.displayDragging
      && !displaySdrApplyTimer.running
    onTriggered: {
      root.displayRefresh()
      root.readDisplayBrightness()
    }
  }

  function displayConfirm() {
    if (displayConfirmProc.running || displayRevertProc.running) return
    displayConfirmProc.command = [displayHelperPath, "confirm"]
    displayConfirmProc.running = true
  }


  function hyprReload() {
    if (!loopGuard.check("hyprReload")) return
    console.warn("[CP] hyprReload called, awaiting=" + root.displayAwaitingConfirmation + " applying=" + root.displayApplying + " pending=" + root.hyprReloadPending)
    if (root.displayAwaitingConfirmation || root.displayApplying) {
      root.hyprReloadPending = true
    } else {
          }
  }

  onDisplayApplyingChanged: {
    if (!root.displayApplying && !root.displayAwaitingConfirmation && root.hyprReloadPending) {
      root.hyprReloadPending = false
          }
  }

  function displayRevert() {
    console.warn("[CP] displayRevert, pending=" + root.hyprReloadPending + " seconds=" + root.displaySecondsRemaining)
    if (displayRevertProc.running || displayConfirmProc.running) return
    displayStatusMessage = "Restoring previous layout…"
    displayRevertProc.command = [displayHelperPath, "revert"]
    displayRevertProc.running = true
    if (root.hyprReloadPending) {
      root.hyprReloadPending = false
          }
  }

  // Keep the previewed layout: confirm with the helper (cancels the 15s
  // rollback), then persist into saved.displays so writeLua() records the
  // hl.monitor rules alongside every other setting in control-panel.lua.
  function displayKeep() {
    console.warn("[CP] displayKeep, pending=" + root.hyprReloadPending + " seconds=" + root.displaySecondsRemaining)
    // Stop the rollback timer immediately so it cannot fire (and revert) after
    // we confirm. displayConfirmProc.onExited also stops it, but a race could let
    // the timer expire first and revert the very change the user just kept.
    displayConfirmationTimer.stop()
    root.displayAwaitingConfirmation = false
    displayConfirm()
    root.syncDisplayColorPrefsFromDisplays(displays)
    saved.displays = DisplayModel.clone(displays)
    displayConfirmedState = DisplayModel.clone(displays)
    saveActiveProfileDisplayMap()
    writeLua()
    savePrefs()
    if (root.hyprReloadPending) {
      root.hyprReloadPending = false
          }
  }

  // Menu tab: inline calculator + web search (Alfred-style helpers).
  property string calcInput: ""
  property string calcResult: ""
  property bool calcValid: false
  property string calcStatus: ""
  property string searchInput: ""

  function evaluateCalc() {
    var expr = String(root.calcInput || "").trim()
    if (!expr) {
      root.calcResult = ""
      root.calcValid = false
      root.calcStatus = ""
      return
    }
    // Delegamos el cálculo a un proceso externo (Python ast-whitelist) para
    // no evaluar nunca código arbitrario dentro del shell.
    calcEvalProc.command = ["omarchy-calc", expr]
    calcEvalProc.running = true
  }

  function copyCalc() {
    if (!root.calcValid || !root.calcResult) return
    Quickshell.clipboardText = String(root.calcResult)
    root.calcStatus = root.t(root.uiLang, "calcCopied")
  }

  function webSearch() {
    var q = String(root.searchInput || "").trim()
    if (!q) return
    Quickshell.execDetached(["omarchy-launch-webapp", "https://www.google.com/search?q=" + encodeURIComponent(q)])
  }

  Process {
    id: calcEvalProc
    property string collected: ""
    stdout: SplitParser {
      onRead: function(data) { calcEvalProc.collected += data }
    }
    onExited: function() {
      var raw = String(calcEvalProc.collected || "").trim()
      calcEvalProc.collected = ""
      if (raw && raw !== "Error") {
        root.calcResult = raw
        root.calcValid = true
        root.calcStatus = ""
      } else {
        root.calcResult = ""
        root.calcValid = false
        root.calcStatus = root.t(root.uiLang, "notMath")
      }
    }
  }

  function open(payloadJson) {
    if (!loopGuard.check("open")) return
    controller.show()
    // Check first whether a display preview is still armed. If it is, skip
    // reapplySaved() because replaying control-panel.lua would re-apply the
    // previous (saved) display scale and cancel the pending preview before the
    // user gets a chance to Keep/Revert it.
    if (!root.displayAwaitingConfirmation && !displayPendingProc.running) {
      displayPendingProc.command = [root.displayHelperPath, "pending"]
      displayPendingProc.running = true
    } else {
      root.continueOpen()
    }
  }

  function continueOpen() {
    if (!loopGuard.check("continueOpen")) return
    console.warn("[CP] continueOpen, awaiting=" + root.displayAwaitingConfirmation + " pending=" + root.hyprReloadPending)
    // Re-apply everything we persist before reading, so a plugin/shell
    // restart that dropped the volatile hyprctl eval values still lands on
    // the saved state instead of whatever Hyprland's defaults are.
    reapplySaved()
  }

  // A standalone panel is a new Quickshell process every time it is launched.
  // Opening it must therefore only read persisted state: replaying the Lua here
  // reissues workspace rules and other live configuration even though the user
  // did not change anything. That causes the one-time visible display/workspace
  // flash while Hyprland settles the new panel window.
  property bool startupRefreshPending: false
  function loadSavedState() {
    if (!loopGuard.check("loadSavedState")) return
    startupRefreshPending = true
    if (!luaStateProc.running) luaStateProc.running = true
  }

  // The panel only ever wrote values as volatile `hyprctl eval` calls plus a
  // generated Lua file (~/.config/hypr/control-panel.lua) that hyprland.lua
  // requires last. A plugin/shell restart does not re-run those evals, so the
  // running config can diverge from what the toggles show. Replaying the saved
  // Lua file line by line makes the system match the saved state on every open
  // and on plugin load — idempotent and covers every knob at once.
  function reapplySaved() {
    if (!loopGuard.check("reapplySaved")) return
    console.warn("[CP] reapplySaved called, awaiting=" + root.displayAwaitingConfirmation)
    var f = root.luaPath
    // Replay the generated Lua into Hyprland. Skip hl.monitor lines: re-issuing
    // them on every plugin (re)load forces Hyprland to recompute the workspace
    // grid ("cells") and repositions windows, which is the "windows jump / 287
    // by 86 cells" bug. The live monitor layout is already correct; we only need
    // to restore input/trackpad/keyboard/cursor/bindings, which are the parts
    // that can fall back to defaults between sessions.
    if (reapplyProc.running) return
    reapplyProc.command = ["bash", "-lc",
      "f='" + f + "'; [ -f \"$f\" ] || exit 0; " +
      "for i in $(seq 1 40); do hyprctl getoption general:gaps_out >/dev/null 2>&1 && break; sleep 0.25; done; " +
      "while IFS= read -r l; do l=\"${l%$'\\r'}\"; [ -z \"$l\" ] && continue; " +
      "case \"$l\" in \\#*) continue;; esac; " +
      "case \"$l\" in hl.monitor*) continue;; esac; " +
      "case \"$l\" in hl.bind*) continue;; esac; " +
      "case \"$l\" in hl.unbind*) continue;; esac; " +
      // Scroll-patch lines: replaying them here is pointless (the values
      // persist in the compositor for the whole session) and on an unpatched
      // build each eval would fail. Within-session state comes from the
      // probe/state reader on open instead.
      "case \"$l\" in *scroll_accel*|*scroll_decel*|*scroll_ignore*) continue;; esac; " +
      "hyprctl eval \"$l\" >/dev/null 2>&1 || true; done < \"$f\""]
    reapplyProc.running = true
  }

  Process {
    id: reapplyProc
    stdout: StdioCollector { waitForEnd: true }
    stderr: StdioCollector { waitForEnd: true }
    onExited: function() {
      // The replay and the following read are deliberately serialized. A
      // fire-and-forget replay raced refresh(), which read Hyprland defaults
      // and then rewrote those defaults to control-panel.lua.
      if (!luaStateProc.running) luaStateProc.running = true
      if (root.prefsLoaded) root.refresh()
      syncTimer.restart()
    }
  }

  function close() {
    identifyAllDisplays = false
    controller.hide()
  }

  function refresh() {
    if (!loopGuard.check("refresh")) return
    if (readProc.running) readProc.running = false
    readProc.running = true
    if (!kbdLedProbe.running) kbdLedProbe.running = true
    if (!scrollProbeProc.running) scrollProbeProc.running = true
    root.probeInertiaFeel()
    root.checkInertia()
    displayRefresh()
  }

  function run(cmd) {
    if (cmd.indexOf("hyprctl reload") >= 0) console.warn("[CP] run hyprctl reload")
    Quickshell.execDetached(["bash", "-lc", cmd])
    syncTimer.restart()
  }

  // Copy text to the system clipboard and flash a brief confirmation.
  function copyToClipboard(text) {
    if (text) {
      // In-process: the text never reaches a shell or another process's argv.
      Quickshell.clipboardText = String(text)
      root.statusMessage = "Copied to clipboard"
      syncTimer.restart()
    }
  }

  // ---- Persistence, omasettings-style -------------------------------------
  // Applied live via hyprctl AND written to our own Lua file, which
  // hyprland.lua requires last. Reboots and config reloads therefore keep
  // every setting without this panel doing any replay. User-written files
  // are never parsed or rewritten; ours can be deleted at any time.
  property string luaPath: Quickshell.env("HOME") + "/.config/hypr/control-panel.lua"

  // Omarchy 4.6+ numbers workspaces per monitor itself (see
  // WorkspaceModel.parseOmarchyBlocks). Both files load synchronously, so the
  // answer is known before the first writeLua().
  readonly property string omarchyPath: Quickshell.env("OMARCHY_PATH") || "/usr/share/omarchy"
  property bool omarchyWorkspaces: false
  property var omarchyBlocks: ({})

  property FileView omarchyWorkspaceModule: FileView {
    path: root.omarchyPath + "/default/hypr/monitor-workspaces.lua"
    blockLoading: true
    printErrors: false
    onLoaded: root.omarchyWorkspaces = true
    onLoadFailed: function() { root.omarchyWorkspaces = false }
  }

  property FileView omarchyBlocksFile: FileView {
    path: (Quickshell.env("XDG_STATE_HOME") || Quickshell.env("HOME") + "/.local/state") + "/omarchy/monitors/workspaces"
    blockLoading: true
    watchChanges: true
    printErrors: false
    onLoaded: root.omarchyBlocks = WorkspaceModel.parseOmarchyBlocks(text())
    onLoadFailed: function() { root.omarchyBlocks = ({}) }
    onFileChanged: reload()
  }

  property var saved: ({
    naturalScroll: false,
    flatAccel: false,
    sensitivity: 0,
    trackpadSensitivity: 0,
    trackpadScrollFactor: 1,
    trackpadAccelProfile: "adaptive",
    trackpadFeelConfigured: false,
    scrollAccelProfile: 2,
    scrollAccelSpeed: 1.0,
    scrollAccelMax: 3.0,
    scrollDecel: 600,
    scrollFeelConfigured: false,
    scrollIgnoreMode: "browsers",
    disableWhileTyping: true,
    clickfingerBehavior: true,
    animations: true,
    wsAnimation: false,
    gapsIn: -1,
    gapsOut: -1,
    fontBaseSize: 12,
    cursorSize: 24,
    kbLayout: "",
    swipe3: false,
    swipeEmpty: true,
    tapToClick: false,
    browserCloseTab: true,
    browserRefresh: false,
    screenshotShortcut: false,
    middleButtonScreenshotOff: false,
    inertia: false,
    inertiaMouse: false,
    singleMonitorWorkspaces: 10,
    multiMonitorWorkspaces: 5,
    intermediateScales: false,
    displays: []
  })

  // writeLua() is only safe once the persisted prefs are loaded; otherwise an
  // early caller (e.g. the natural-scroll sync) regenerates control-panel.lua
  // with default values and silently drops the swipe gestures and toggles.
  property bool prefsLoaded: false
  property bool readProcDone: false
  property bool luaStateProcDone: false
  readonly property bool pointerFeelReady: root.prefsLoaded && root.readProcDone && root.luaStateProcDone

  function writeLua() {
    if (!root.prefsLoaded) return
    var L = ["-- Generated by Omarchy Control Panel. Safe to delete."]
    L.push("hl.config({ input = { natural_scroll = " + (saved.naturalScroll ? "true" : "false") + " } })")
    var touchpadSettings = "tap_to_click = " + (saved.tapToClick ? "true" : "false")
    if (saved.trackpadFeelConfigured) {
      touchpadSettings += ", scroll_factor = " + PointerFeelModel.clampScrollFactor(saved.trackpadScrollFactor).toFixed(2)
      touchpadSettings += ", disable_while_typing = " + (saved.disableWhileTyping ? "true" : "false")
      touchpadSettings += ", clickfinger_behavior = " + (saved.clickfingerBehavior ? "true" : "false")
    }
    L.push("hl.config({ input = { touchpad = { " + touchpadSettings + " } } })")
    // Scroll inertia (omarchy-hyprland-inertia). Its options only exist while
    // it is loaded and reset on every reload, so set them here, guarded.
    if (saved.inertia || saved.inertiaMouse) {
      var pluginLines = ScrollFeelModel.pluginLuaLines(saved.inertia, saved.inertiaMouse,
        root.pluginCoastValue(), ScrollFeelModel.pluginAllApps(saved.scrollIgnoreMode))
      for (var pl = 0; pl < pluginLines.length; pl++) L.push(pluginLines[pl])
    }
    // Scroll acceleration + coast (DEV, requires a compositor built with the
    // touchpad scroll patch). Emission is gated on BOTH the runtime capability
    // probe and the user having configured values here, so a stock Hyprland
    // never sees these keys (they are unknown config keys and would raise
    // load-time config errors on it).
    if (root.scrollPatchSupported && saved.scrollFeelConfigured) {
      // "native" mode turns the patch off globally; "browsers" keeps the
      // patch away from apps with their own inertia (browsers, kitty, …).
      var effProfile = ScrollFeelModel.profileForMode(saved.scrollIgnoreMode, saved.scrollAccelProfile)
      var ignoreList = ScrollFeelModel.ignoreListForMode(saved.scrollIgnoreMode)
      var scrollStatement = ScrollFeelModel.luaConfigStatement(
        effProfile, saved.scrollAccelSpeed,
        saved.scrollAccelMax, saved.scrollDecel, ignoreList,
        root.scrollIgnoreSupported)
      if (scrollStatement) {
        L.push("-- Touchpad scroll acceleration + coast (patched compositor only)")
        L.push(scrollStatement)
      }
      if (root.mouseScrollPatchSupported) {
        var mouseScrollStatement = ScrollFeelModel.mouseLuaConfigStatement(
          saved.mouseScrollFeelEnabled === true, saved.scrollAccelProfile,
          saved.scrollAccelSpeed, saved.scrollAccelMax, saved.scrollDecel)
        if (mouseScrollStatement) {
          L.push("-- Opt-in physical mouse-wheel scroll feel (patched compositor only)")
          L.push(mouseScrollStatement)
        }
      }
    }
    L.push("hl.config({ input = { sensitivity = " + Number(saved.sensitivity).toFixed(2) + " } })")
    L.push('hl.config({ input = { accel_profile = "' + (saved.flatAccel ? "flat" : "adaptive") + '" } })')
    L.push('hl.env("XCURSOR_SIZE", "' + (saved.cursorSize >= 0 ? saved.cursorSize : 24) + '")')
    L.push('hl.env("HYPRCURSOR_SIZE", "' + (saved.cursorSize >= 0 ? saved.cursorSize : 24) + '")')
    L.push("hl.config({ animations = { enabled = " + (saved.animations ? "true" : "false") + " } })")
    L.push('hl.animation({ leaf = "workspaces", enabled = ' + (saved.wsAnimation ? "true" : "false")
           + ', speed = 4, bezier = "easeOutQuint", style = "slide" })')
    if (saved.kbLayout !== "")
      L.push('hl.config({ input = { kb_layout = "' + saved.kbLayout + '" } })')
    var gi = saved.gapsIn >= 0 ? saved.gapsIn : 5
    var go = saved.gapsOut >= 0 ? saved.gapsOut : 10
    L.push("hl.config({ general = { gaps_in = " + gi + ", gaps_out = " + go + " } })")

    // Enable Hyprland's scale check override BEFORE hl.monitor rules when the
    // user opted into intermediate scales (125%, 150%, 175%, …), so reloads and
    // logins honour non-exact scales on panels like Apple Retina.
    if (saved.intermediateScales) {
      L.push("hl.config({ debug = { disable_scale_checks = true } })")
    }

    // display-manager persists the applied arrangement in this generated file.
    // Every other setting also rewrites the file, so retain the same exact
    // output rules here; otherwise the rewrite deletes them and Hyprland's
    // automatic reload falls back to monitors.lua a few seconds later.
    var persistedDisplays = saved.displays && saved.displays.length
      ? saved.displays : root.displays
    if (DisplayModel.hasHdrDisplay(persistedDisplays)) {
      L.push("hl.config({ render = { keep_unmodified_copy = 0 } })")
    }
    if (persistedDisplays && persistedDisplays.length) {
      L.push("-- Display layout")
      for (var di = 0; di < persistedDisplays.length; di++) {
        var d = persistedDisplays[di]
        if (!d || !d.name || WorkspaceModel.isVirtualDisplay(d)) continue
        var output = JSON.stringify(d.name)
        if (d.disabled) {
          L.push("hl.monitor({ output = " + output + ", disabled = true })")
          continue
        }
        var mode = JSON.stringify(String(d.mode || "preferred").replace(/Hz$/, ""))
        var position = JSON.stringify(Math.round(Number(d.x) || 0) + "x" + Math.round(Number(d.y) || 0))
        var mirror = d.mirror ? ", mirror = " + JSON.stringify(d.mirror) : ""
        var colorSuffix = DisplayModel.monitorColorSuffix(d)
        L.push("hl.monitor({ output = " + output + ", mode = " + mode
          + ", position = " + position + ", scale = " + (Number(d.scale) || 1)
          + ", transform = " + (Number(d.transform) || 0) + mirror + colorSuffix + " })")
      }
    }

    // With Omarchy's per-monitor blocks, any rule of ours would put a
    // workspace on a monitor whose block it is not in, and Omarchy renumbers
    // it into that monitor's block on the next reload (1 -> 261).
    var workspacePlan = root.omarchyWorkspaces ? [] : WorkspaceModel.assignments(
      saved.displays && saved.displays.length ? saved.displays : root.displays,
      saved.singleMonitorWorkspaces,
      saved.multiMonitorWorkspaces)
    if (workspacePlan.length) {
      L.push("-- Workspace distribution by monitor topology")
      for (var wi = 0; wi < workspacePlan.length; wi++) {
        var wr = workspacePlan[wi]
        L.push('hl.workspace_rule({ workspace = "' + wr.workspace + '", monitor = "' + wr.monitor
          + '", default = ' + (wr.default ? "true" : "false") + ', persistent = true })')
      }
    }
    // 3-finger swipe switches workspaces. We OWN this gesture (the toggle is in
    // this panel) and invert it when natural scrolling is on, so the swipe feels
    // consistent with the rest of the trackpad. Hyprland cannot unbind gestures,
    // so to avoid colliding with user.trackpad-gestures (which also defines a
    // 3-finger swipe) we disable that plugin's 3-finger assignment while our
    // 3-finger swipe gestures are persisted in a separate file
    // (~/.config/hypr/control-panel-gestures.lua) that is required by input.lua,
    // so Hyprland loads them at startup. See syncGesturesFile().
    // The Apple MTP is mouse-classified, so the global input:natural_scroll
    // often doesn't reach it. The working knob is the per-device
    // natural_scroll boolean. scroll_factor must stay >= 0 (negative is
    // rejected), so we pin it to 1 to cancel any stale negative factor and
    // let natural_scroll alone control direction.
    // Invert scroll on every mouse/touchpad so natural scrolling works everywhere.
    var mice = root.allMiceNames
    for (var mi = 0; mi < mice.length; mi++) {
      var touchpad = root.trackpadNames.indexOf(mice[mi]) >= 0
      var factor = saved.trackpadFeelConfigured && touchpad
        ? PointerFeelModel.clampScrollFactor(saved.trackpadScrollFactor).toFixed(2) : "1"
      L.push('hl.device({ name = ' + JSON.stringify(mice[mi]) + ', natural_scroll = ' + (saved.naturalScroll ? "true" : "false") + ', scroll_factor = ' + factor + ' })')
      if (saved.trackpadFeelConfigured && touchpad) {
        var feelStatement = PointerFeelModel.luaDeviceStatement(mice[mi], saved.trackpadSensitivity,
          saved.trackpadScrollFactor, saved.trackpadAccelProfile)
        if (feelStatement) L.push(feelStatement)
      }
    }

    // SUPER+W intentionally stays out of this reloadable Lua. The idempotent
    // apply-superw-bind helper owns it: the bar widget ensures it at login and
    // repairs it only when missing, while preference changes force an update.

    // When enabled, unbind the middle-mouse-button screenshot (mouse:274) that
    // the user.trackpad-gestures plugin defines — an uncomfortable combo for
    // some trackpads. control-panel.lua is required after gestures-generated.lua,
    // so this unbind wins the load order.
    if (saved.middleButtonScreenshotOff) {
      L.push('-- Disable middle-button screenshot (toggle "Middle-button screenshot")')
      L.push('hl.unbind("mouse:274")')
    }

    // SUPER+SHIFT+S takes a screenshot instead of Omarchy's web app. Hyprland
    // reloads when this file changes, so dropping the lines restores whatever
    // Omarchy or the user had on that key.
    if (saved.screenshotShortcut) {
      L.push('hl.unbind("SUPER + SHIFT + S")')
      L.push('hl.bind("SUPER + SHIFT + S", hl.dsp.exec_cmd("omarchy-capture-screenshot"), { description = "Screenshot" })')
    }

    // Atomic, symlink-safe write via external script (mktemp + mv -f).
    luaWriter.command = ["bash", Quickshell.shellDir + "/../write-lua-atomic.sh",
      root.luaPath, L.join("\n")]
    luaWriter.running = true
  }

  // Keep user.trackpad-gestures from ALSO defining a 3-finger swipe, which would
  // collide with ours ("overshadowed" warning — Hyprland can't unbind gestures).
  // While our swipe3 toggle is ON we clear that plugin's generated gesture file
  // so only our (natural-scroll-aware, inverted) swipe is active; while OFF we
  // regenerate it from the plugin's defaults so it works on its own. The two are
  // mutually exclusive, so there is never a double definition.
  // Coalesced: a profile sets natural scroll and the swipe in one go, and two
  // detached writers could finish out of order.
  function syncGesturesFile() { Qt.callLater(root.writeGesturesFile) }
  function writeGesturesFile() {
    var enabled = saved.swipe3 ? "true" : "false"
    var kind = saved.swipeEmpty === false ? "e" : "r"
    var leftTarget = kind + (saved.naturalScroll ? "+1" : "-1")
    var rightTarget = kind + (saved.naturalScroll ? "-1" : "+1")
    Quickshell.execDetached(["bash", "-lc",
      "python3 '" + root.binDir + "/sync-gestures-file.py' " +
      "--enabled " + enabled + " --left '" + leftTarget + "' --right '" + rightTarget
        + "' --no-reload"])
      }

  function syncTrackpadGestures() {
    var tp = Quickshell.env("HOME") + "/.config/hypr/gestures-generated.lua"
    var sh = Quickshell.env("HOME") + "/.config/omarchy/plugins/user.trackpad-gestures/apply-gestures.sh"
    if (root.saved.swipe3) {
      tpSync.command = ["bash", "-lc",
        "printf '%s\\n' '-- Cleared by omarchy-control-panel (swipe3 on): 3-finger swipe owned by control-panel' > '" + tp + "'"]
    } else {
      tpSync.command = ["bash", "-lc",
        "if [ -f '" + sh + "' ]; then '" + sh + "' true clickfinger lrm threefinger screenshot false none none none none none none relative_workspace relative_workspace none none none none none none none none none none none none; else printf '%s\\n' '-- user.trackpad-gestures plugin not installed; cleared by omarchy-control-panel (swipe3 off)' > '" + tp + "'; fi"]
    }
    tpSync.running = true
  }

  Process {
    id: tpSync
    stdout: StdioCollector { waitForEnd: true }
  }

  property FileView profilesFile: FileView {
    path: root.profilesPath
    blockLoading: true
    atomicWrites: true
    printErrors: false
    onLoaded: root.loadProfilesFromText(text())
    onLoadFailed: function() { root.loadProfilesFromText("") }
  }

  Process {
    id: luaWriter
    stdout: StdioCollector { waitForEnd: true }
  }

  // This Hyprland build parses hyprlang/Lua config, so runtime changes go
  // through `hyprctl eval` with an hl.config() expression instead of the
  // legacy `hyprctl keyword`.
  // Flip one of Omarchy's own Hyprland flags, so SUPER+CTRL+BACKSPACE and
  // friends stay in sync with the panel.
  function setHyprFlag(flag, on) {
    if (flag === "single-window-aspect-ratio") root.squareSingleWindowOn = on
    else if (flag === "window-no-gaps") root.noGapsOn = on
    root.run("omarchy-hyprland-toggle " + flag + " " + (on ? "on" : "off"))
  }

  function hyprSet(section, key, valueLiteral) {
    Quickshell.execDetached([
      "hyprctl", "eval",
      "hl.config({ " + section + " = { " + key + " = " + valueLiteral + " } })"
    ])
    syncTimer.restart()
  }

  // Natural scrolling applies to every pointing device the user might use, so we
  // set the global input:natural_scroll flag and then invert scroll direction on
  // every mouse/touchpad via scroll_factor. The M4 real touchpad already works
  // with natural_scroll, so its scroll_factor stays neutral; everything else gets
  // -1 to invert.
  function setNaturalScroll(on, quiet) {
    saved.naturalScroll = on
    naturalScroll = on

    // Global flag for real touchpads.
    Quickshell.execDetached(["bash", "-lc",
      "hyprctl eval 'hl.config({ input = { natural_scroll = " + (on ? "true" : "false") + " } })'"])

    // Per-device scroll inversion for every mouse/touchpad.
    var names = root.allMiceNames
    for (var i = 0; i < names.length; i++) {
      var n = names[i]
      var factor = root.trackpadFeelConfigured && root.trackpadNames.indexOf(n) >= 0
        ? PointerFeelModel.clampScrollFactor(root.trackpadScrollFactor).toFixed(2) : "1"
      Quickshell.execDetached(["hyprctl", "eval",
        'hl.device({ name = ' + JSON.stringify(n) + ', natural_scroll = ' + (on ? "true" : "false") + ', scroll_factor = ' + factor + ' })'])
    }

    if (!quiet) statusMessage = root.t(root.uiLang, "invScroll") + " · " + (on ? "on" : "off")
    writeLua()
    // The 3-finger swipe follows the natural-scroll direction.
    if (saved.swipe3) syncGesturesFile()
    syncTimer.restart()
    savePrefs()
  }

  function applySensitivity(v) {
    saved.sensitivity = v
    cursorSensitivity = v
    hyprSet("input", "sensitivity", Number(v).toFixed(2))
    writeLua()
  }

  function stagePointerFeel(sensitivity, scrollFactor, accelProfile) {
    root.trackpadSensitivity = PointerFeelModel.clampSensitivity(sensitivity)
    root.trackpadScrollFactor = PointerFeelModel.clampScrollFactor(scrollFactor)
    root.trackpadAccelProfile = accelProfile === "flat" ? "flat" : "adaptive"
    root.pointerFeelDirty = !root.trackpadFeelConfigured
      || Math.abs(root.trackpadSensitivity - Number(root.saved.trackpadSensitivity)) > 0.001
      || Math.abs(root.trackpadScrollFactor - Number(root.saved.trackpadScrollFactor)) > 0.001
      || root.trackpadAccelProfile !== root.saved.trackpadAccelProfile
  }

  // Live-apply only (hyprctl eval); persistence is debounced separately.
  function applyPointerFeelLive() {
    if (!root.pointerFeelReady || !root.trackpadNames.length) return
    for (var i = 0; i < root.trackpadNames.length; i++) {
      var statement = PointerFeelModel.luaDeviceStatement(root.trackpadNames[i],
        PointerFeelModel.clampSensitivity(root.trackpadSensitivity),
        PointerFeelModel.clampScrollFactor(root.trackpadScrollFactor),
        root.trackpadAccelProfile)
      if (statement) Quickshell.execDetached(["hyprctl", "eval", statement])
    }
    Quickshell.execDetached(["hyprctl", "eval",
      "hl.config({ input = { touchpad = { scroll_factor = "
        + PointerFeelModel.clampScrollFactor(root.trackpadScrollFactor).toFixed(2) + " } } })"])
  }

  // Persist the staged values (saved prefs + control-panel.lua).
  function savePointerFeel() {
    if (!root.pointerFeelReady) return
    root.saved.trackpadSensitivity = PointerFeelModel.clampSensitivity(root.trackpadSensitivity)
    root.saved.trackpadScrollFactor = PointerFeelModel.clampScrollFactor(root.trackpadScrollFactor)
    root.saved.trackpadAccelProfile = root.trackpadAccelProfile === "flat" ? "flat" : "adaptive"
    root.saved.trackpadFeelConfigured = true
    root.trackpadFeelConfigured = true
    root.pointerFeelDirty = false
    root.writeLua()
    root.savePrefs()
    syncTimer.restart()
  }

  // Immediate live apply + persist (profile apply / restore path).
  function applyPointerFeel() {
    if (!root.pointerFeelReady) return
    if (!root.trackpadNames.length) {
      root.statusMessage = root.t(root.uiLang, "pointerFeelNoDevice")
      return
    }
    root.applyPointerFeelLive()
    root.savePointerFeel()
    root.statusMessage = root.t(root.uiLang, "pointerFeelApplied")
  }

  // User-driven change (sliders, presets): applies in real time and persists
  // the latest value. The FIRST change of the session snapshots the current
  // values so "Restore previous" can undo the whole run of adjustments.
  function userChangePointerFeel(sensitivity, scrollFactor, accelProfile) {
    if (!root.pointerFeelReady) return
    if (root.pointerFeelPrevious === null) {
      root.pointerFeelPrevious = {
        sensitivity: root.trackpadSensitivity,
        scrollFactor: root.trackpadScrollFactor,
        accelProfile: root.trackpadAccelProfile,
        configured: root.saved.trackpadFeelConfigured
      }
    }
    root.stagePointerFeel(sensitivity, scrollFactor, accelProfile)
    pointerFeelLiveTimer.restart()
    pointerFeelSaveTimer.restart()
  }

  Timer {
    id: pointerFeelLiveTimer
    interval: 120
    repeat: false
    onTriggered: root.applyPointerFeelLive()
  }

  Timer {
    id: pointerFeelSaveTimer
    interval: 600
    repeat: false
    onTriggered: root.savePointerFeel()
  }

  function selectPointerPreset(id) {
    var value = PointerFeelModel.preset(id)
    if (value) root.userChangePointerFeel(value.sensitivity, value.scrollFactor, value.accelProfile)
  }

  function restorePointerFeel() {
    if (!root.pointerFeelReady) return
    if (!root.pointerFeelPrevious) return
    var previous = root.pointerFeelPrevious
    root.pointerFeelPrevious = null
    root.stagePointerFeel(previous.sensitivity, previous.scrollFactor, previous.accelProfile)
    previous.configured ? root.applyPointerFeel() : root.resetPointerFeel(previous.sensitivity, previous.scrollFactor, previous.accelProfile)
    root.pointerFeelPrevious = null
    root.statusMessage = root.t(root.uiLang, "pointerFeelRestored")
  }

  function resetPointerFeel(sensitivity, scrollFactor, accelProfile) {
    if (!root.pointerFeelReady) return
    root.trackpadSensitivity = PointerFeelModel.clampSensitivity(sensitivity)
    root.trackpadScrollFactor = PointerFeelModel.clampScrollFactor(scrollFactor)
    root.trackpadAccelProfile = accelProfile === "flat" ? "flat" : "adaptive"
    root.trackpadFeelConfigured = false
    root.saved.trackpadSensitivity = root.trackpadSensitivity
    root.saved.trackpadScrollFactor = root.trackpadScrollFactor
    root.saved.trackpadAccelProfile = root.trackpadAccelProfile
    root.saved.trackpadFeelConfigured = false
    var liveProfile = root.flatAccel ? "flat" : "adaptive"
    for (var i = 0; i < root.trackpadNames.length; i++) {
      var statement = PointerFeelModel.luaDeviceStatement(root.trackpadNames[i], 0, 1, liveProfile)
      if (statement) Quickshell.execDetached(["hyprctl", "eval", statement])
    }
    root.pointerFeelDirty = false
    root.writeLua()
    root.savePrefs()
    syncTimer.restart()
  }

  function setDisableWhileTyping(on) {
    if (!root.pointerFeelReady) return
    root.disableWhileTyping = on
    root.saved.disableWhileTyping = on
    root.saved.trackpadFeelConfigured = true
    root.trackpadFeelConfigured = true
    Quickshell.execDetached(["hyprctl", "eval",
      "hl.config({ input = { touchpad = { disable_while_typing = " + (on ? "true" : "false") + " } } })"])
    root.writeLua()
    root.savePrefs()
    syncTimer.restart()
  }

  // ---- Scroll feel (DEV: touchpad scroll acceleration + coast) ------------
  // Live values are read from the compositor on open (scrollStateProc) after
  // the capability probe confirms the patch keys exist. Setters are inert on
  // an unpatched compositor: touching them cannot emit unknown config keys.

  function stageScrollFeel(profile, speed, max, decel) {
    root.scrollAccelProfile = ScrollFeelModel.clampProfile(profile)
    root.scrollAccelSpeed = ScrollFeelModel.clampSpeed(speed)
    root.scrollAccelMax = ScrollFeelModel.clampMax(max)
    root.scrollDecel = ScrollFeelModel.clampDecel(decel)
  }

  // Coast the plugin should use: the saved value once the user picked one
  // here, otherwise the plugin's own default.
  function pluginCoastValue() {
    var decel = root.saved.scrollFeelConfigured ? root.saved.scrollDecel : ScrollFeelModel.pluginDefaultCoast
    return ScrollFeelModel.pluginCoast(root.saved.scrollIgnoreMode, decel)
  }

  function applyPluginFeel() {
    if (!root.inertiaPluginFeel) return
    Quickshell.execDetached(["hyprctl", "eval", ScrollFeelModel.pluginFeelStatement(
      root.pluginCoastValue(), ScrollFeelModel.pluginAllApps(root.saved.scrollIgnoreMode))])
  }

  function updatePluginCoast(decel, quiet) {
    if (!root.scrollPluginMode) return
    root.scrollDecel = ScrollFeelModel.clampDecel(decel)
    root.scrollFeelConfigured = true
    root.saved.scrollFeelConfigured = true
    root.saved.scrollDecel = root.scrollDecel
    root.applyPluginFeel()
    root.writeLua()
    root.savePrefs()
    if (!quiet) root.statusMessage = root.t(root.uiLang, "scrollFeelApplied")
  }

  function updateScrollFeel(profile, speed, max, decel, quiet) {
    if (root.scrollPluginMode) { root.updatePluginCoast(decel, quiet); return }
    if (!root.scrollPatchSupported) return
    root.stageScrollFeel(profile, speed, max, decel)
    root.scrollFeelConfigured = true
    root.saved.scrollFeelConfigured = true
    root.saved.scrollAccelProfile = root.scrollAccelProfile
    root.saved.scrollAccelSpeed = root.scrollAccelSpeed
    root.saved.scrollAccelMax = root.scrollAccelMax
    root.saved.scrollDecel = root.scrollDecel
    var statement = ScrollFeelModel.luaConfigStatement(
      root.scrollAccelProfile, root.scrollAccelSpeed,
      root.scrollAccelMax, root.scrollDecel,
      ScrollFeelModel.ignoreListForMode(root.saved.scrollIgnoreMode),
      root.scrollIgnoreSupported)
    if (statement) Quickshell.execDetached(["hyprctl", "eval", statement])
    root.applyMouseScrollFeel(true)
    root.writeLua()
    root.savePrefs()
    if (!quiet) root.statusMessage = root.t(root.uiLang, "scrollFeelApplied")
  }

  function applyMouseScrollFeel(quiet) {
    if (!root.mouseScrollPatchSupported) return
    root.saved.mouseScrollFeelEnabled = root.mouseScrollFeelEnabled
    var statement = ScrollFeelModel.mouseLuaConfigStatement(root.mouseScrollFeelEnabled,
      root.scrollAccelProfile, root.scrollAccelSpeed, root.scrollAccelMax, root.scrollDecel)
    if (statement) Quickshell.execDetached(["hyprctl", "eval", statement])
    root.writeLua()
    root.savePrefs()
    if (!quiet) root.statusMessage = root.t(root.uiLang, "scrollFeelApplied")
  }

  function selectScrollPreset(id) {
    if (root.scrollPluginMode) {
      if (!(id in ScrollFeelModel.pluginPresets)) return
      // A preset means coasting is wanted: leave "native" (off) mode.
      if (root.saved.scrollIgnoreMode === "native") {
        root.saved.scrollIgnoreMode = "browsers"
        root.scrollIgnoreMode = "browsers"
      }
      root.updatePluginCoast(ScrollFeelModel.pluginPresets[id])
      return
    }
    if (!root.scrollPatchSupported) return
    var value = ScrollFeelModel.preset(id)
    if (!value) return
    // Choosing an accel preset implies the user wants the patch active:
    // leave "native" (patch off) mode so the choice actually takes effect.
    if (root.saved.scrollIgnoreMode === "native") {
      root.saved.scrollIgnoreMode = "off"
      root.scrollIgnoreMode = "off"
    }
    root.updateScrollFeel(value.profile, value.speed, value.max, value.decel)
  }

  // Where the patch inertia applies: "off" = everywhere (incl. browsers,
  // which then feel doubly inert), "browsers" = browsers/terminals with
  // their own inertia keep it, "native" = patch off globally.
  function updateScrollIgnoreMode(mode, quiet) {
    if (root.scrollPluginMode) {
      mode = ScrollFeelModel.clampIgnoreMode(mode)
      root.scrollIgnoreMode = mode
      root.saved.scrollIgnoreMode = mode
      root.applyPluginFeel()
      root.writeLua()
      root.savePrefs()
      if (!quiet) root.statusMessage = root.t(root.uiLang, "scrollIgnoreApplied")
      return
    }
    if (!root.scrollPatchSupported || !root.scrollIgnoreSupported) return
    mode = ScrollFeelModel.clampIgnoreMode(mode)
    root.scrollIgnoreMode = mode
    root.saved.scrollIgnoreMode = mode
    root.scrollFeelConfigured = true
    root.saved.scrollFeelConfigured = true
    var effProfile = ScrollFeelModel.profileForMode(mode, root.saved.scrollAccelProfile)
    var statement = ScrollFeelModel.luaConfigStatement(
      effProfile, root.saved.scrollAccelSpeed,
      root.saved.scrollAccelMax, root.saved.scrollDecel,
      ScrollFeelModel.ignoreListForMode(mode))
    if (statement) Quickshell.execDetached(["hyprctl", "eval", statement])
    root.scrollAccelProfile = effProfile
    root.writeLua()
    root.savePrefs()
    if (!quiet) root.statusMessage = root.t(root.uiLang, "scrollIgnoreApplied")
  }

  // "Config like macOS": one click applies the whole macOS-style trackpad
  // bundle — natural (inverted) scrolling, tap to click, two-finger right
  // click, pause while typing, 3-finger workspace swipe, middle-button
  // screenshot off, inertial scrolling (Adaptive preset, except browsers and
  // terminals when the patch knows scroll_ignore_classes), system animations
  // and the workspace slide transition. Every setter applies live AND
  // rewrites control-panel.lua, so the bundle survives logout/login.
  // Scroll values use the Adaptive preset: its speed/cap/decel match the
  // macOS coasting feel the patch was tuned for.
  function applyMacOSConfig() {
    root.setNaturalScroll(true, true)
    root.setTapToClick(true)
    root.setDisableWhileTyping(true)
    root.setClickfingerBehavior(true)
    root.setSwipe3(true)
    root.setMiddleBtnOff(true)
    root.setInertia(true)
    root.applyAnimations(true)
    root.animSet(true)
    // writeLua() only persists disable_while_typing / clickfinger_behavior /
    // scroll_factor once the user has configured the trackpad feel — mark it
    // so the macOS bundle actually survives a relogin.
    root.trackpadFeelConfigured = true
    root.saved.trackpadFeelConfigured = true
    if (root.scrollPatchSupported || root.scrollPluginMode) {
      root.selectScrollPreset("adaptive")
      if (root.scrollIgnoreSupported || root.scrollPluginMode)
        root.updateScrollIgnoreMode("browsers", true)
    }
    root.writeLua()
    root.savePrefs()
    root.statusMessage = root.t(root.uiLang, "macConfigApplied")
  }

  Process {
    id: scrollProbeProc
    command: ["hyprctl", "getoption", "input:touchpad:scroll_decel", "-j"]
    stdout: StdioCollector { waitForEnd: true }
    onExited: function(exitCode) {
      root.scrollPatchProbed = true
      root.scrollPatchSupported = ScrollFeelModel.supportsPatchFromProbe(
        scrollProbeProc.stdout.text, exitCode)
      if (root.scrollPatchSupported) {
        if (!scrollStateProc.running) scrollStateProc.running = true
        if (!mouseScrollProbeProc.running) mouseScrollProbeProc.running = true
      }
    }
  }

  // Is omarchy-hyprland-inertia 0.1.2+ loaded? Re-run after inertia changes,
  // since loading the plugin (and building it the first time) is async.
  Process {
    id: inertiaFeelProbe
    command: ["hyprctl", "getoption", "plugin:inertia:coast", "-j"]
    stdout: StdioCollector { waitForEnd: true }
    onExited: function(exitCode) {
      root.inertiaPluginFeel = ScrollFeelModel.supportsPluginFeelFromProbe(
        inertiaFeelProbe.stdout.text, exitCode)
      // Show the plugin's real default until the user picks a coast here.
      if (root.inertiaPluginFeel && !root.scrollPatchSupported && !root.saved.scrollFeelConfigured)
        root.scrollDecel = ScrollFeelModel.pluginDefaultCoast
    }
  }

  function probeInertiaFeel() {
    if (!inertiaFeelProbe.running) inertiaFeelProbe.running = true
  }

  Process {
    id: inertiaCheckProc
    command: ["bash", root.binDir + "/inertia-plugin", "check"]
    stdout: StdioCollector { waitForEnd: true }
    onExited: function(exitCode) {
      var line = String(inertiaCheckProc.stdout.text || "").split("\n")[0]
      var tab = line.indexOf("\t")
      root.inertiaHealth = exitCode === 0 ? (tab >= 0 ? line.slice(0, tab) : line) : ""
      root.inertiaMissingReason = tab >= 0 ? line.slice(tab + 1) : ""
    }
  }

  function checkInertia() {
    if (!inertiaCheckProc.running) inertiaCheckProc.running = true
  }

  // Inertia can vanish (or come back) without the panel doing anything: a
  // Hyprland update, a relogin, the bar's own repair. Keep the alert honest.
  Timer {
    interval: 10000
    repeat: true
    running: root.prefsLoaded && (root.inertiaOn || root.inertiaMouseOn)
    onTriggered: root.checkInertia()
  }

  Process {
    id: inertiaReinstallProc
    command: ["bash", root.binDir + "/inertia-plugin", "reinstall"]
    onExited: function(exitCode) {
      root.inertiaReinstalling = false
      root.inertiaReinstallFailed = exitCode !== 0
      root.statusMessage = root.t(root.uiLang, exitCode === 0 ? "inertiaReinstalled" : "inertiaReinstallFailed")
      root.checkInertia()
      root.probeInertiaFeel()
    }
  }

  function reinstallInertia() {
    if (inertiaReinstallProc.running) return
    inertiaReinstalling = true
    inertiaReinstallFailed = false
    inertiaReinstallProc.running = true
  }

  Timer {
    id: inertiaFeelReprobe
    // The first enable may build the plugin; check again until it settles.
    interval: 1500
    repeat: true
    property int left: 0
    onTriggered: {
      root.probeInertiaFeel()
      root.checkInertia()
      if (--left <= 0) stop()
    }
  }

  Process {
    id: mouseScrollProbeProc
    command: ["hyprctl", "getoption", "input:mouse:scroll_decel", "-j"]
    stdout: StdioCollector { waitForEnd: true }
    onExited: function(exitCode) {
      root.mouseScrollPatchSupported = ScrollFeelModel.supportsPatchFromProbe(
        mouseScrollProbeProc.stdout.text, exitCode)
    }
  }

  Process {
    id: scrollStateProc
    command: ["bash", "-lc",
      "hyprctl getoption input:touchpad:scroll_accel_profile -j; " +
      "hyprctl getoption input:touchpad:scroll_accel_speed -j; " +
      "hyprctl getoption input:touchpad:scroll_accel_max -j; " +
      "hyprctl getoption input:touchpad:scroll_decel -j; " +
      "hyprctl getoption input:touchpad:scroll_ignore_classes -j"]
    stdout: StdioCollector { waitForEnd: true }
    onRunningChanged: {
      if (running) return
      var values = ScrollFeelModel.parseLiveValues(scrollStateProc.stdout.text)
      root.scrollAccelProfile = values.profile
      root.scrollAccelSpeed = values.speed
      root.scrollAccelMax = values.max
      root.scrollDecel = values.decel
      root.scrollIgnoreSupported = values.ignoreSupported
      // Before the user configures anything here, mirror the compositor:
      // profile 0 reads as "native", a class list as "browsers", etc.
      // (Only when the compositor actually knows the ignore key.)
      if (!root.saved.scrollFeelConfigured && values.ignoreSupported) {
        root.scrollIgnoreMode = ScrollFeelModel.modeFromLive(
          values.profile, values.ignoreClasses)
        root.saved.scrollIgnoreMode = root.scrollIgnoreMode
      }
    }
  }

  function setClickfingerBehavior(on) {
    if (!root.pointerFeelReady) return
    root.clickfingerBehavior = on
    root.saved.clickfingerBehavior = on
    root.saved.trackpadFeelConfigured = true
    root.trackpadFeelConfigured = true
    Quickshell.execDetached(["hyprctl", "eval",
      "hl.config({ input = { touchpad = { clickfinger_behavior = " + (on ? "true" : "false") + " } } })"])
    root.writeLua()
    root.savePrefs()
    syncTimer.restart()
  }

  function advancePracticeTarget() {
    root.practiceHits++
    root.practiceTargetIndex = (root.practiceTargetIndex + 1) % PointerFeelModel.practicePointCount()
  }

  function applyFontSize(v) {
    v = Math.round(Math.max(9, Math.min(26, v)))
    if (root.fontBaseSize === v) return
    root.fontBaseSize = v
    saved.fontBaseSize = v
    // Aplica en vivo al panel (sin esperar reinicio del shell)
    Style.fontBaseSize = v
    var f = Quickshell.env("HOME") + "/.config/omarchy/shell.toml"
    Quickshell.execDetached(["bash", "-lc",
      "f='" + f + "'; mkdir -p \"$(dirname \"$f\")\"; " +
      "if grep -q '^\\[font\\]' \"$f\" 2>/dev/null; then " +
      "  if grep -q '^base-size *= ' \"$f\"; then sed -i 's/^base-size *= .*/base-size = " + v + "/' \"$f\"; " +
      "  else sed -i '/^\\[font\\]/a\\base-size = " + v + "' \"$f\"; fi; " +
      "else printf '\\n[font]\\nbase-size = " + v + "\\n' >> \"$f\"; fi"])
    statusMessage = "Font size · " + v + "px"
  }

  function applyCursorSize(v) {
    v = Math.round(Math.max(8, Math.min(64, v)))
    if (root.cursorSize === v) return
    root.cursorSize = v
    saved.cursorSize = v
    // Hyprland does not expose input:cursor_size. Cursor size is controlled by
    // the XCURSOR_SIZE / HYPRCURSOR_SIZE environment variables and the current
    // cursor theme. We update the env vars and reload the cursor theme live.
    Quickshell.execDetached(["hyprctl", "eval", 'hl.env("XCURSOR_SIZE", "' + v + '")'])
    Quickshell.execDetached(["hyprctl", "eval", 'hl.env("HYPRCURSOR_SIZE", "' + v + '")'])
    // Reload the current cursor theme so the size change is visible immediately.
    // Try the GNOME/GTK theme first, then fall back to common themes.
    Quickshell.execDetached(["bash", "-lc",
      "T=$(gsettings get org.gnome.desktop.interface cursor-theme 2>/dev/null | tr -d \"'\"); " +
      "[ -z \"$T\" ] && T=${XCURSOR_THEME:-}; " +
      "[ -z \"$T\" ] && T=${HYPRCURSOR_THEME:-}; " +
      "[ -z \"$T\" ] && T=Adwaita; " +
      "hyprctl setcursor \"$T\" " + v])
    writeLua()
    statusMessage = "Cursor size · " + v
  }

  function applyGaps(key, v) {
    if (key === "gaps_in") saved.gapsIn = v
    else saved.gapsOut = v
    hyprSet("general", key, v)
    writeLua()
  }

  function applyAnimations(on) {
    saved.animations = on
    animationsEnabled = on
    hyprSet("animations", "enabled", on ? "true" : "false")
    writeLua()
  }

  // Workspace transitions use the per-animation leaf API — omarchy ships
  // workspaces disabled by default.
  function animSet(on) {
    saved.wsAnimation = on
    wsAnimationOn = on
    var expr = on
      ? 'hl.animation({ leaf = "workspaces", enabled = true, speed = 4, bezier = "easeOutQuint", style = "slide" })'
      : 'hl.animation({ leaf = "workspaces", enabled = false })'
    Quickshell.execDetached(["hyprctl", "eval", expr])
    statusMessage = root.t(root.uiLang, "wsSlide") + " · " + (on ? "on" : "off")
    writeLua()
    syncTimer.restart()
  }

  function applyKbLayout(layout) {
    kbLayout = layout
    saved.kbLayout = layout
    hyprSet("input", "kb_layout", '"' + layout + '"')
    writeLua()
    statusMessage = root.t(root.uiLang, "physKeyboard") + " · " + layout
  }

  // Apply an already-generated system locale. Uses the root-owned localectl
  // binary directly with a validated argv — no mutable plugin code as root.
  function setLocale(locale) {
    if (!locale || !/^[a-z]{2}(_[A-Z]{2})?\.UTF-8$/.test(locale)) return
    Quickshell.execDetached(["pkexec", "/usr/bin/localectl", "set-locale", locale])
    currentLocale = locale
    statusMessage = root.t(root.uiLang, "sysLanguage") + " · " + locale
    slowSyncLeft = 6
    slowSyncTimer.restart()
  }

  function setKbBacklight(pct) {
    Quickshell.execDetached(["brightnessctl", "-d", "kbd_backlight", "set", pct + "%"])
    kbBacklightPct = pct
  }

  // 3-finger horizontal swipe lives in the user.trackpad-gestures plugin,
  // so flipping it means writing that plugin's layout entry and letting it
  // regenerate its own gestures file.
  // 3-finger horizontal swipe: preference lives in OUR layout entry; when
  // natural scroll is OFF we delegate to the user.trackpad-gestures plugin
  // (it owns the standard bindings); when ON we emit swapped-direction
  // gestures from our own Lua so the swipe matches the inverted axis.
  function setSwipe3(on) {
    swipe3On = on
    saved.swipe3 = on
    savePrefs()
    syncGestures()
    syncTrackpadGestures()
    statusMessage = t(uiLang, "swipe3") + " · " + (on ? "on" : "off")
    slowSyncLeft = 3
    slowSyncTimer.restart()
  }

  function setSwipeEmpty(on) {
    swipeEmptyOn = on
    saved.swipeEmpty = on
    savePrefs()
    syncGesturesFile()
    statusMessage = t(uiLang, "swipeEmpty") + " · " + (on ? "on" : "off")
  }

  function setMiddleBtnOff(on) {
    middleBtnOff = on
    saved.middleButtonScreenshotOff = on
    savePrefs()
    writeLua()
        statusMessage = "Botón central · " + (on ? "desactivado" : "activado")
  }

  // Delegate SUPER+W to the idempotent startup helper. The always-running bar
  // widget repairs a missing bind after login or Hyprland reload; this path
  // forces an immediate update after preferences load or the toggle changes.
  function applySuperWBind() {
    Quickshell.execDetached(["bash", root.binDir + "/apply-superw-bind",
      saved.browserCloseTab ? "true" : "false"])
  }

  function applySuperRBind() {
    Quickshell.execDetached(["bash", root.binDir + "/apply-superr-bind",
      saved.browserRefresh ? "true" : "false"])
  }

  function setBrowserCloseTab(on) {
    browserCloseTabOn = on
    saved.browserCloseTab = on
    savePrefs()
    writeLua()
    root.applySuperWBind()
        statusMessage = "SUPER+W navegadores · " + (on ? "pestaña" : "ventana")
  }

  function setBrowserRefresh(on) {
    browserRefreshOn = on
    saved.browserRefresh = on
    savePrefs()
    writeLua()
    root.applySuperRBind()
    statusMessage = "SUPER+R · " + (on ? "on" : "off")
  }

  function setScreenshotShortcut(on) {
    screenshotShortcutOn = on
    saved.screenshotShortcut = on
    savePrefs()
    writeLua()
    statusMessage = t(uiLang, "screenshotShortcut") + " · " + (on ? "on" : "off")
  }

  // Profiles: save/apply named sets of control-panel settings.
  property var profiles: []
  property string activeProfileId: ""
  property bool profilesLoaded: false
  property string profilesPath: Quickshell.env("HOME") + "/.local/state/omarchy/control-panel-profiles.json"

  function defaultProfiles() {
    return [
      {
        id: "default",
        name: root.t(root.uiLang, "profileDefault"),
        builtin: true,
        settings: {
          displayScale: 1,
          sensitivity: 0,
          trackpadSensitivity: 0,
          trackpadScrollFactor: 1,
          trackpadAccelProfile: "adaptive",
          trackpadFeelConfigured: false,
          disableWhileTyping: true,
          clickfingerBehavior: true,
          cursorSize: 24,
          naturalScroll: false,
          tapToClick: false,
          swipe3: false,
          middleButtonScreenshotOff: false,
          inertia: false,
          fontBaseSize: 12,
          browserCloseTab: true,
          browserRefresh: false,
          screenshotShortcut: false,
          wsAnimation: false,
          animations: true,
          flatAccel: false,
          gapsIn: 6,
          gapsOut: 10,
          kbLayout: "us",
          singleMonitorWorkspaces: 10,
          multiMonitorWorkspaces: 5
        }
      },
      {
        id: "retina",
        name: root.t(root.uiLang, "profileRetina"),
        builtin: true,
        settings: {
          displayScale: 1,
          sensitivity: 0.7,
          trackpadSensitivity: 0.5,
          trackpadScrollFactor: 1.2,
          trackpadAccelProfile: "adaptive",
          trackpadFeelConfigured: true,
          disableWhileTyping: true,
          clickfingerBehavior: true,
          cursorSize: 42,
          naturalScroll: true,
          tapToClick: true,
          swipe3: true,
          middleButtonScreenshotOff: true,
          inertia: true,
          fontBaseSize: 24,
          browserCloseTab: true,
          browserRefresh: false,
          screenshotShortcut: false,
          wsAnimation: true,
          animations: true,
          flatAccel: false,
          gapsIn: 6,
          gapsOut: 10,
          kbLayout: "us",
          singleMonitorWorkspaces: 10,
          multiMonitorWorkspaces: 5
        }
      }
    ]
  }

  // Build a monitor-identity map. The connector name is retained as metadata,
  // but profile layouts are keyed by the detected EDID fingerprint so a new
  // monitor on an old HDMI/DP connector cannot inherit the wrong arrangement.
  function currentDisplayMap() {
    var map = {}
    var list = root.displays && root.displays.length ? root.displays : root.saved.displays
    for (var i = 0; i < list.length; i++) {
      var d = list[i]
      if (!d || !d.name || WorkspaceModel.isVirtualDisplay(d)) continue
      var identity = String(d.fingerprint || d.name)
      var entry = {
        name: d.name,
        fingerprint: identity,
        scale: Number(d.scale) || 1,
        mode: d.mode || "preferred",
        x: Number(d.x) || 0,
        y: Number(d.y) || 0,
        transform: Number(d.transform) || 0,
        disabled: !!d.disabled,
        mirror: d.mirror || ""
      }
      var colorEntry = DisplayModel.extractColorEntry(d, root.displayBaseCmFor(d))
      if (colorEntry) {
        if (colorEntry.cm) entry.cm = colorEntry.cm
        if (colorEntry.bitdepth) entry.bitdepth = colorEntry.bitdepth
        if (colorEntry.sdrBrightness !== undefined) entry.sdrBrightness = colorEntry.sdrBrightness
        if (colorEntry.sdrSaturation !== undefined) entry.sdrSaturation = colorEntry.sdrSaturation
        if (colorEntry.sdrMaxLuminance !== undefined) entry.sdrMaxLuminance = colorEntry.sdrMaxLuminance
        if (colorEntry.sdrEotf) entry.sdrEotf = colorEntry.sdrEotf
        if (colorEntry.supportsHdr) entry.supportsHdr = colorEntry.supportsHdr
        if (colorEntry.supportsWideColor) entry.supportsWideColor = colorEntry.supportsWideColor
      }
      map[identity] = entry
    }
    return map
  }

  function currentDisplayTopology() {
    var list = root.displays && root.displays.length ? root.displays : root.saved.displays
    return list.filter(function(d) { return d && !d.disabled && !WorkspaceModel.isVirtualDisplay(d) })
      .map(function(d) { return String(d.fingerprint || d.name || "") })
      .filter(function(identity) { return identity !== "" })
      .sort().join("::")
  }

  // The persistent bar hotplug helper restores the active profile's map, not
  // the transient panel state. Save a user-confirmed layout here so reconnecting
  // HDMI restores the latest manual left/right order rather than the map from
  // when the profile was first created.
  function saveActiveProfileDisplayMap() {
    if (!root.profilesLoaded || !root.activeProfileId) return
    var map = root.currentDisplayMap()
    if (!Object.keys(map).length) return
    var result = ProfileModel.saveDisplayLayout(root.profiles, root.activeProfileId,
      root.currentDisplayTopology(), map)
    if (!result.found) return
    root.profiles = result.profiles
    root.saveProfiles()
  }

  function currentSettings() {
    return {
      displayScale: root.displaySelected ? Number(root.displaySelected.scale) : 1,
      displays: currentDisplayMap(),
      sensitivity: saved.sensitivity,
      trackpadSensitivity: saved.trackpadSensitivity,
      trackpadScrollFactor: saved.trackpadScrollFactor,
      trackpadAccelProfile: saved.trackpadAccelProfile,
      trackpadFeelConfigured: saved.trackpadFeelConfigured,
      scrollFeelConfigured: saved.scrollFeelConfigured,
      scrollIgnoreMode: saved.scrollIgnoreMode,
      scrollAccelProfile: saved.scrollAccelProfile,
      scrollAccelSpeed: saved.scrollAccelSpeed,
      scrollAccelMax: saved.scrollAccelMax,
      scrollDecel: saved.scrollDecel,
      disableWhileTyping: saved.disableWhileTyping,
      clickfingerBehavior: saved.clickfingerBehavior,
      cursorSize: saved.cursorSize,
      naturalScroll: saved.naturalScroll,
      tapToClick: saved.tapToClick,
      swipe3: saved.swipe3,
      middleButtonScreenshotOff: saved.middleButtonScreenshotOff,
      inertia: saved.inertia,
      fontBaseSize: saved.fontBaseSize,
      browserCloseTab: saved.browserCloseTab,
      browserRefresh: saved.browserRefresh,
      screenshotShortcut: saved.screenshotShortcut,
      wsAnimation: saved.wsAnimation,
      animations: saved.animations,
      flatAccel: saved.flatAccel,
      gapsIn: saved.gapsIn,
      gapsOut: saved.gapsOut,
      kbLayout: saved.kbLayout,
      locale: root.currentLocale,
      nightLight: root.nightLightOn,
      defaultTerminal: root.defaultTerm,
      kbBacklightPct: root.hasKbBacklight ? root.kbBacklightPct : undefined,
      singleMonitorWorkspaces: saved.singleMonitorWorkspaces,
      multiMonitorWorkspaces: saved.multiMonitorWorkspaces
    }
  }

  function applyWorkspaceLayout(quiet) {
    if (!root.prefsLoaded) {
      workspaceTopologyTimer.restart()
      return
    }
    if (root.omarchyWorkspaces) {
      // Omarchy places the workspaces; only refresh the colors that follow
      // its blocks.
      root.savePrefs()
      return
    }
    var plan = WorkspaceModel.assignments(root.displays,
      root.singleMonitorWorkspaces, root.multiMonitorWorkspaces)
    if (!plan.length) return
    root.saved.singleMonitorWorkspaces = root.singleMonitorWorkspaces
    root.saved.multiMonitorWorkspaces = root.multiMonitorWorkspaces
    var statements = []
    for (var i = 0; i < plan.length; i++) {
      var rule = plan[i]
      statements.push('hl.workspace_rule({ workspace = "' + rule.workspace
        + '", monitor = "' + rule.monitor + '", default = '
        + (rule.default ? "true" : "false") + ', persistent = true })')
    }
    Quickshell.execDetached(["hyprctl", "eval", statements.join("; ")])
    root.writeLua()
    root.savePrefs()
    if (!quiet) root.statusMessage = WorkspaceModel.summary(root.displays,
      root.singleMonitorWorkspaces, root.multiMonitorWorkspaces)
  }

  Timer {
    id: workspaceTopologyTimer
    interval: 350
    repeat: false
    onTriggered: root.applyWorkspaceLayout(true)
  }

  function loadProfilesFromText(raw) {
    try {
      var d = JSON.parse(raw || "{}")
      if (Array.isArray(d.profiles)) {
        var merged = ProfileModel.mergeBuiltins(defaultProfiles(), d.profiles)
        root.profiles = merged
        root.profilesLoaded = true
        root.activeProfileId = d.activeProfileId || ""
        root.lastAppliedProfileId = ""
        var normalized = { activeProfileId: root.activeProfileId, profiles: merged }
        if (JSON.stringify(normalized) !== JSON.stringify(d)) Qt.callLater(root.saveProfiles)
        // Loading profile metadata must be read-only. Applying the active
        // profile here reconfigured outputs every time the panel opened, which
        // caused visible flashes and mode/scale changes. Profiles are applied
        // only by an explicit user action or after a real monitor hotplug.
        return
      }
    } catch (e) {}
    root.profiles = defaultProfiles()
    root.profilesLoaded = true
    root.activeProfileId = "default"
    root.lastAppliedProfileId = ""
    saveProfiles()
  }

  function saveProfiles() {
    var data = { activeProfileId: root.activeProfileId, profiles: root.profiles }
    profilesFile.setText(JSON.stringify(data, null, 2) + "\n")
  }

  // Re-apply a per-monitor display map (from a profile) onto the live layout.
  // Only monitors present in BOTH the map and the live list are touched; their
  // scale/mode/position/transform are set from the saved values. This is what
  // makes a profile "sticky": unplug/replug a monitor and its saved config
  // returns instead of Hyprland's default.
  function applyDisplayMap(map) {
    if (!map || !root.displays.length) return
    var copy = DisplayModel.clone(root.displays)
    var changed = false
    for (var i = 0; i < copy.length; i++) {
      var d = copy[i]
      var saved = map[d.fingerprint] || map[d.name]
      if (!saved) continue
      if (saved.scale !== undefined && Number(saved.scale) !== Number(d.scale)) { d.scale = Number(saved.scale); changed = true }
      if (saved.mode !== undefined && saved.mode && saved.mode !== d.mode) { d.mode = saved.mode; changed = true }
      if (saved.x !== undefined && Number(saved.x) !== Number(d.x)) { d.x = Number(saved.x); changed = true }
      if (saved.y !== undefined && Number(saved.y) !== Number(d.y)) { d.y = Number(saved.y); changed = true }
      if (saved.transform !== undefined && Number(saved.transform) !== Number(d.transform)) { d.transform = Number(saved.transform); changed = true }
      if (saved.mirror !== undefined && String(saved.mirror || "") !== String(d.mirror || "")) { d.mirror = saved.mirror || ""; changed = true }
      var savedColor = DisplayModel.sanitizeColorEntry(saved)
      if (savedColor) {
        if (savedColor.cm && savedColor.cm !== d.cm) { d.cm = savedColor.cm; changed = true }
        if (savedColor.bitdepth && savedColor.bitdepth !== d.bitdepth) { d.bitdepth = savedColor.bitdepth; changed = true }
        if (savedColor.sdrBrightness !== undefined && savedColor.sdrBrightness !== d.sdrBrightness) { d.sdrBrightness = savedColor.sdrBrightness; changed = true }
        if (savedColor.sdrSaturation !== undefined && savedColor.sdrSaturation !== d.sdrSaturation) { d.sdrSaturation = savedColor.sdrSaturation; changed = true }
        if (savedColor.sdrMaxLuminance !== undefined && savedColor.sdrMaxLuminance !== d.sdrMaxLuminance) { d.sdrMaxLuminance = savedColor.sdrMaxLuminance; changed = true }
        if (savedColor.sdrEotf && savedColor.sdrEotf !== d.sdrEotf) { d.sdrEotf = savedColor.sdrEotf; changed = true }
        if (savedColor.supportsHdr) { d.supportsHdr = 1; d.supportsWideColor = 1; changed = true }
        else if (savedColor.supportsWideColor) { d.supportsWideColor = 1; changed = true }
      }
    }
    if (!changed) return
    if (!root.intermediateScales && DisplayModel.hasNonExactScale(copy)) {
      root.intermediateScales = true
      root.saved.intermediateScales = true
      root.hyprSet("debug", "disable_scale_checks", "true")
    }
    root.syncDisplayColorPrefsFromDisplays(copy)
    root.displays = copy
    root.saved.displays = DisplayModel.clone(copy)
    root.displayApplyInstant()
    root.writeLua()
    root.savePrefs()
    syncTimer.restart()
  }

  Timer {
    id: profileApplyTimer
    interval: 200
    repeat: false
    onTriggered: root.applyQueuedProfile()
  }

  function queueApplyActiveProfile() {
    profileApplyQueued = true
    profileApplyTimer.restart()
  }

  function applyQueuedProfile() {
    if (!profileApplyQueued) return
    profileApplyQueued = false
    var id = root.activeProfileId
    if (!id) return
    if (root.lastAppliedProfileId === id) return
    if (!root.prefsLoaded || root.displays.length === 0) {
      queueApplyActiveProfile()
      return
    }
    root.applyProfile(id)
  }

  function applyProfileSettings(id) {
    if (!loopGuard.check("applyProfileSettings")) return
    console.warn("[CP] applyProfileSettings id=" + id)
    var p = null
    for (var i = 0; i < root.profiles.length; i++) {
      if (root.profiles[i].id === id) { p = root.profiles[i]; break }
    }
    if (!p) return
    var s = p.settings
    root.activeProfileId = id
    saveProfiles()
    if (s.sensitivity !== undefined) root.applySensitivity(s.sensitivity)
    if (s.trackpadFeelConfigured === true) {
      root.stagePointerFeel(s.trackpadSensitivity, s.trackpadScrollFactor, s.trackpadAccelProfile)
      root.applyPointerFeel()
      if (s.disableWhileTyping !== undefined) root.setDisableWhileTyping(s.disableWhileTyping)
      if (s.clickfingerBehavior !== undefined) root.setClickfingerBehavior(s.clickfingerBehavior)
    } else if (s.trackpadFeelConfigured === false) root.resetPointerFeel(s.trackpadSensitivity, s.trackpadScrollFactor, s.trackpadAccelProfile)
    if (s.cursorSize !== undefined) root.applyCursorSize(s.cursorSize)
    if (s.naturalScroll !== undefined) root.setNaturalScroll(s.naturalScroll, true)
    if (s.tapToClick !== undefined) root.setTapToClick(s.tapToClick)
    if (s.swipe3 !== undefined) root.setSwipe3(s.swipe3)
    if (s.middleButtonScreenshotOff !== undefined) {
      root.middleBtnOff = s.middleButtonScreenshotOff
      root.saved.middleButtonScreenshotOff = s.middleButtonScreenshotOff
    }
    if (s.inertia !== undefined) root.setInertia(s.inertia)
    if (s.fontBaseSize !== undefined) root.applyFontSize(s.fontBaseSize)
    if (s.browserCloseTab !== undefined) {
      root.browserCloseTabOn = s.browserCloseTab
      root.saved.browserCloseTab = s.browserCloseTab
    }
    if (s.browserRefresh !== undefined) {
      root.browserRefreshOn = s.browserRefresh
      root.saved.browserRefresh = s.browserRefresh
      root.applySuperRBind()
    }
    if (s.screenshotShortcut !== undefined) {
      root.screenshotShortcutOn = s.screenshotShortcut
      root.saved.screenshotShortcut = s.screenshotShortcut
    }
    if (s.wsAnimation !== undefined) root.animSet(s.wsAnimation)
    if (s.animations !== undefined) root.applyAnimations(s.animations)
    if (s.flatAccel !== undefined) {
      root.flatAccel = s.flatAccel
      root.saved.flatAccel = s.flatAccel
      root.hyprSet("input", "accel_profile", s.flatAccel ? '"flat"' : '"adaptive"')
    }
    if (s.gapsIn !== undefined) { root.gapsIn = s.gapsIn; root.applyGaps("gaps_in", s.gapsIn) }
    if (s.gapsOut !== undefined) { root.gapsOut = s.gapsOut; root.applyGaps("gaps_out", s.gapsOut) }
    if (s.kbLayout !== undefined && s.kbLayout) root.applyKbLayout(s.kbLayout)
    if (s.nightLight !== undefined && s.nightLight !== root.nightLightOn) {
      root.nightLightOn = s.nightLight
      root.run("omarchy-toggle-nightlight")
    }
    if (s.defaultTerminal !== undefined && s.defaultTerminal && s.defaultTerminal !== root.defaultTerm)
      root.run("omarchy-default-terminal " + Util.shellQuote(s.defaultTerminal))
    if (s.kbBacklightPct !== undefined && root.hasKbBacklight) root.setKbBacklight(s.kbBacklightPct)
    if (s.singleMonitorWorkspaces !== undefined) root.singleMonitorWorkspaces = s.singleMonitorWorkspaces
    if (s.multiMonitorWorkspaces !== undefined) root.multiMonitorWorkspaces = s.multiMonitorWorkspaces
    root.applyWorkspaceLayout(true)
    root.writeLua()
    root.statusMessage = root.t(root.uiLang, "profileApply") + " · " + p.name
    console.warn("[CP] applyProfileSettings done, awaiting=" + root.displayAwaitingConfirmation + " pending=" + root.hyprReloadPending)
  }

  function applyProfile(id) {
    if (!loopGuard.check("applyProfile")) return
    root.lastAppliedProfileId = id
    console.warn("[CP] applyProfile id=" + id)
    var p = null
    for (var i = 0; i < root.profiles.length; i++) {
      if (root.profiles[i].id === id) { p = root.profiles[i]; break }
    }
    if (!p) return
    var s = p.settings
    root.activeProfileId = id
    saveProfiles()
    var layout = s.displayLayouts && s.displayLayouts[root.currentDisplayTopology()]
    if (layout) root.applyDisplayMap(layout)
    else if (s.displays) root.applyDisplayMap(s.displays)
    else if (s.displayScale !== undefined) root.applyDisplayScaleInstant(s.displayScale)
    root.applyProfileSettings(id)
  }

  function applyDisplayScale(scale) {
    if (!root.displays.length) return
    var copy = JSON.parse(JSON.stringify(root.displays))
    for (var i = 0; i < copy.length; i++) {
      if (!copy[i].disabled) copy[i].scale = Number(scale)
    }
    root.displays = copy
    // Scale is a safe change: apply instantly and keep it (no rollback timer).
    // A 15s preview+rollback here meant an unconfirmed scale silently reverted
    // to the old value, which is what the user hit. Resolution/mode still go
    // through displayApplyPreview (Keep/Revert) because a bad mode can blank
    // the screen.
    root.displayApplyInstant()
    if (root.displayAwaitingConfirmation) root.currentTab = root.profilesPage
  }

  function applyDisplayScaleInstant(scale) {
    if (!root.displays.length) return
    var copy = JSON.parse(JSON.stringify(root.displays))
    for (var i = 0; i < copy.length; i++) {
      if (!copy[i].disabled) copy[i].scale = Number(scale)
    }
    root.displays = copy
    root.displayApplyInstant()
    root.saved.displays = DisplayModel.clone(copy)
    root.writeLua()
    root.savePrefs()
    syncTimer.restart()
  }

  function createProfile(name) {
    var result = ProfileModel.create(root.profiles, name,
      root.t(root.uiLang, "profilePersonal"), root.currentSettings(), Date.now())
    root.profiles = result.profiles
    saveProfiles()
    return result.id
  }

  function duplicateProfile(id) {
    var result = ProfileModel.duplicate(root.profiles, id, " (copy)", Date.now())
    if (!result.id) return ""
    root.profiles = result.profiles
    saveProfiles()
    return result.id
  }

  function saveCurrentToProfile(id) {
    var result = ProfileModel.saveSettings(root.profiles, id, root.currentSettings())
    if (!result.found) return
    root.profiles = result.profiles
    root.activeProfileId = id
    saveProfiles()
    root.statusMessage = root.t(root.uiLang, "profileSave") + " · " + result.name
  }

  function saveCurrentToActiveProfile() {
    if (!root.activeProfileId) return
    for (var i = 0; i < root.profiles.length; i++) {
      if (root.profiles[i].id === root.activeProfileId && root.profiles[i].builtin) {
        root.statusMessage = root.t(root.uiLang, "profileDuplicate")
        return
      }
    }
    root.saveCurrentToProfile(root.activeProfileId)
  }

  function deleteProfile(id) {
    if (id === "default" || id === "retina") return
    root.profiles = ProfileModel.remove(root.profiles, id)
    if (root.activeProfileId === id) root.activeProfileId = ""
    saveProfiles()
  }

  property string editingProfileId: ""
  function renameProfile(id, newName) {
    newName = (newName || "").trim()
    if (!newName) { editingProfileId = ""; return }
    var result = ProfileModel.rename(root.profiles, id, newName)
    if (result.found) {
      root.profiles = result.profiles
      saveProfiles()
      root.statusMessage = root.t(root.uiLang, "profileSave") + " · " + newName
    }
    editingProfileId = ""
  }

  function syncGestures(naturalNow) {
    console.info("[mcp] syncGestures swipe=", saved.swipe3, "natural=", naturalNow)
    writeLua()
    root.syncTrackpadGestures()
    root.syncGesturesFile()
  }

  function tryWriteLua() {
    if (root.readProcDone && root.luaStateProcDone && root.prefsLoaded) {
      root.writeLua()
      root.syncTrackpadGestures()
      // NOTE: do NOT call syncGesturesFile() here. syncGesturesFile() ends with
      //  (hyprctl reload), and tryWriteLua runs on EVERY refresh
      // (readProc/luaStateProc fire on each poll). That created an infinite loop:
      // refresh -> tryWriteLua -> syncGesturesFile -> hyprctl reload -> plugin
      // reloads -> refresh -> ... causing the constant window "jump". Gesture
      // files are written explicitly by the swipe3/natural-scroll toggles, which
      // is the only place a reload is actually wanted.
    }
  }

  // Scroll inertia comes from omarchy-hyprland-inertia (or native/inertia,
  // built here) loaded into the running Hyprland. control-panel.lua carries
  // its touchpad/mouse options; with both off the plugin is unloaded.
  function applyInertia() {
    savePrefs()
    writeLua()
    Quickshell.execDetached(["bash", root.binDir + "/inertia-plugin",
      (inertiaOn || inertiaMouseOn) ? "on" : "off"])
    inertiaFeelReprobe.left = 20
    inertiaFeelReprobe.restart()
  }

  function setInertiaMouse(on) {
    inertiaMouseOn = on
    saved.inertiaMouse = on
    applyInertia()
    statusMessage = t(uiLang, "inertiaMouse") + " · " + (on ? "on" : "off")
  }

  function setInertia(on) {
    inertiaOn = on
    saved.inertia = on
    applyInertia()
    statusMessage = t(uiLang, "inertia") + " · " + (on ? "on" : "off")
  }

  // Tap to click: a light tap on the trackpad registers as a click, no
  // physical press needed. Live via hyprctl, persisted in control-panel.lua.
  function setTapToClick(on) {
    saved.tapToClick = on
    tapToClick = on
    Quickshell.execDetached(["hyprctl", "eval",
      'hl.config({ input = { touchpad = { tap_to_click = ' + (on ? "true" : "false") + ' } } })'])
    statusMessage = root.t(root.uiLang, "tapClick") + " · " + (on ? "on" : "off")
    writeLua()
    syncTimer.restart()
    savePrefs()
  }

  // UI preferences that are not Hyprland settings live in their own JSON
  // file; updateEntryInline stays reserved for standard widget keys.
  property string prefsPath: Quickshell.env("HOME") + "/.local/state/omarchy/control-panel-prefs.json"

  function loadPrefs(raw) {
    try {
      var d = JSON.parse(raw || "{}") || {}
      var needsPrefsMigration = d.singleMonitorWorkspaces === undefined
        || d.multiMonitorWorkspaces === undefined
      swipe3On = d.swipe3 === true
      saved.swipe3 = swipe3On
      swipeEmptyOn = d.swipeEmpty !== false
      saved.swipeEmpty = swipeEmptyOn
      inertiaOn = d.inertia === true
      saved.inertia = inertiaOn
      inertiaMouseOn = d.inertiaMouse === true
      saved.inertiaMouse = inertiaMouseOn
      singleMonitorWorkspaces = Math.max(1, Math.min(10, Number(d.singleMonitorWorkspaces) || 10))
      multiMonitorWorkspaces = Math.max(1, Math.min(10, Number(d.multiMonitorWorkspaces) || 5))
      monitorColors = d.monitorColors && typeof d.monitorColors === "object" ? d.monitorColors : ({})
      savedWorkspaceVisuals = d.workspaceVisuals && typeof d.workspaceVisuals === "object" ? d.workspaceVisuals : ({})
      workspaceIndicatorMode = WorkspaceModel.normalizeIndicatorMode(d.workspaceIndicatorMode)
      workspaceIndicatorPadding = Math.max(0, Math.min(4,
        d.workspaceIndicatorPadding === undefined ? 4 : Math.round(Number(d.workspaceIndicatorPadding))))
      workspaceNumeralStyle = WorkspaceModel.normalizeNumeralStyle(d.workspaceNumeralStyle)
      devMode = d.devMode === true
      omabridgeOn = d.omabridgeOn === true
      intermediateScales = d.intermediateScales === true
      saved.intermediateScales = intermediateScales
      var loadedColor = {}
      if (d.displayColor && typeof d.displayColor === "object") {
        for (var dck in d.displayColor) {
          if (!d.displayColor.hasOwnProperty(dck)) continue
          var cleanDc = DisplayModel.sanitizeColorEntry(d.displayColor[dck])
          if (cleanDc) loadedColor[dck] = cleanDc
        }
      }
      displayColorPrefs = loadedColor
      taskManagerOffered = d.taskManagerOffered === true
      trackpadFeelConfigured = d.trackpadFeelConfigured === true
      saved.trackpadFeelConfigured = trackpadFeelConfigured
      scrollFeelConfigured = d.scrollFeelConfigured === true
      saved.scrollFeelConfigured = scrollFeelConfigured
      mouseScrollFeelEnabled = d.mouseScrollFeelEnabled === true
      saved.mouseScrollFeelEnabled = mouseScrollFeelEnabled
      scrollIgnoreMode = ScrollFeelModel.clampIgnoreMode(d.scrollIgnoreMode)
      saved.scrollIgnoreMode = scrollIgnoreMode
      if (scrollFeelConfigured) {
        scrollAccelProfile = ScrollFeelModel.clampProfile(d.scrollAccelProfile)
        scrollAccelSpeed = ScrollFeelModel.clampSpeed(d.scrollAccelSpeed)
        scrollAccelMax = ScrollFeelModel.clampMax(d.scrollAccelMax)
        scrollDecel = ScrollFeelModel.clampDecel(d.scrollDecel)
        saved.scrollAccelProfile = scrollAccelProfile
        saved.scrollAccelSpeed = scrollAccelSpeed
        saved.scrollAccelMax = scrollAccelMax
        saved.scrollDecel = scrollDecel
      }
      if (trackpadFeelConfigured) {
        trackpadSensitivity = PointerFeelModel.clampSensitivity(d.trackpadSensitivity)
        trackpadScrollFactor = PointerFeelModel.clampScrollFactor(d.trackpadScrollFactor)
        trackpadAccelProfile = d.trackpadAccelProfile === "flat" ? "flat" : "adaptive"
        disableWhileTyping = d.disableWhileTyping !== false
        clickfingerBehavior = d.clickfingerBehavior !== false
        saved.trackpadSensitivity = trackpadSensitivity
        saved.trackpadScrollFactor = trackpadScrollFactor
        saved.trackpadAccelProfile = trackpadAccelProfile
        saved.disableWhileTyping = disableWhileTyping
        saved.clickfingerBehavior = clickfingerBehavior
      }
      saved.singleMonitorWorkspaces = singleMonitorWorkspaces
      saved.multiMonitorWorkspaces = multiMonitorWorkspaces
      naturalScroll = d.naturalScroll === true
      saved.naturalScroll = naturalScroll
      tapToClick = d.tapToClick === true
      saved.tapToClick = tapToClick
      // Bring a gesture file written by an older version up to date (e±1
      // targets before 1.0.5, clash with Omarchy's own swipes before 1.0.8).
      // The script only writes when the content changes, so this can't loop.
      if (swipe3On) Qt.callLater(function() {
        if (d.swipeEmpty === undefined) root.savePrefs()
        root.syncGesturesFile()
      })
      saved.browserCloseTab = d.browserCloseTab === true
      browserCloseTabOn = saved.browserCloseTab
      saved.browserRefresh = d.browserRefresh === true
      browserRefreshOn = saved.browserRefresh
      saved.screenshotShortcut = d.screenshotShortcut === true
      screenshotShortcutOn = saved.screenshotShortcut
      saved.middleButtonScreenshotOff = d.middleButtonScreenshotOff === true
      middleBtnOff = saved.middleButtonScreenshotOff
      prefsLoaded = true
      // Preference loading is asynchronous. Bind only after it resolves so
      // startup never installs the object default and waits for a manual toggle.
      root.applySuperWBind()
      root.applySuperRBind()
      // Rewrite once after loading to migrate older prefs files with the new
      // workspace-topology fields, without dropping any existing values.
      if (needsPrefsMigration) Qt.callLater(root.savePrefs)
      // Do NOT call syncTrackpadGestures()/writeLua() here: at this point
      // saved.sensitivity/gaps/kb_layout/accel are still at their object defaults
      // because readProc no longer writes them and luaStateProc hasn't run yet.
      // Writing now would persist those defaults and silently drop the user's
      // config. luaStateProc repopulates saved.* from the persisted Lua (the
      // source of truth) and triggers the write itself once it's done.
      // Do not refresh here. reapplyProc serializes persisted replay -> live
      // read; starting readProc from this loader would reintroduce the race.
    } catch (e) {
      prefsLoaded = true
      root.applySuperWBind()
      root.applySuperRBind()
    }
  }

  function savePrefs() {
    var visuals = omarchyWorkspaces
      ? WorkspaceModel.omarchyVisualMap(displays, omarchyBlocks, monitorColors)
      : WorkspaceModel.workspaceVisualMap(displays, singleMonitorWorkspaces, multiMonitorWorkspaces, monitorColors)
    prefsFile.setText(JSON.stringify({
      swipe3: swipe3On,
      swipeEmpty: swipeEmptyOn,
      inertia: inertiaOn,
      inertiaMouse: inertiaMouseOn,
      naturalScroll: naturalScroll,
      tapToClick: tapToClick,
      browserCloseTab: browserCloseTabOn,
      browserRefresh: browserRefreshOn,
      screenshotShortcut: screenshotShortcutOn,
      middleButtonScreenshotOff: middleBtnOff,
      singleMonitorWorkspaces: singleMonitorWorkspaces,
      multiMonitorWorkspaces: multiMonitorWorkspaces,
      monitorColors: monitorColors,
      workspaceIndicatorMode: workspaceIndicatorMode,
      workspaceIndicatorPadding: workspaceIndicatorPadding,
      workspaceNumeralStyle: workspaceNumeralStyle,
      devMode: devMode,
      omabridgeOn: omabridgeOn,
      intermediateScales: intermediateScales,
      displayColor: displayColorPrefs,
      taskManagerOffered: taskManagerOffered,
      trackpadFeelConfigured: trackpadFeelConfigured,
      scrollFeelConfigured: scrollFeelConfigured,
      scrollIgnoreMode: scrollIgnoreMode,
      scrollAccelProfile: scrollAccelProfile,
      scrollAccelSpeed: scrollAccelSpeed,
      scrollAccelMax: scrollAccelMax,
      scrollDecel: scrollDecel,
      mouseScrollFeelEnabled: mouseScrollFeelEnabled,
      trackpadSensitivity: trackpadSensitivity,
      trackpadScrollFactor: trackpadScrollFactor,
      trackpadAccelProfile: trackpadAccelProfile,
      disableWhileTyping: disableWhileTyping,
      clickfingerBehavior: clickfingerBehavior,
      workspaceVisuals: visuals
    }) + "\n")
    savedWorkspaceVisuals = visuals
  }

  // The last map persisted to preferences; ranges are recomputed from physical
  // monitor order whenever settings are saved.
  property var savedWorkspaceVisuals: ({})

  property FileView prefsFile: FileView {
    path: root.prefsPath
    blockLoading: true
    atomicWrites: true
    printErrors: false
    onLoaded: root.loadPrefs(text())
    onLoadFailed: function() { root.loadPrefs("{}") }
  }

  Timer {
    id: workspaceWidgetSyncTimer
    interval: 300
    onTriggered: Quickshell.execDetached([
      root.binDir + "/register-workspace-colors-widget"
    ])
  }

  property FileView workspaceThemeFile: FileView {
    path: Quickshell.env("HOME") + "/.local/state/omarchy/current/theme/colors.toml"
    blockLoading: true
    watchChanges: true
    printErrors: false
    onLoaded: root.workspaceThemeColors = ThemePalette.parse(text())
    onFileChanged: reload()
  }

  Connections {
    target: Color
    function onAccentChanged() { workspaceThemeFile.reload() }
    function onForegroundChanged() { workspaceThemeFile.reload() }
    function onUrgentChanged() { workspaceThemeFile.reload() }
  }

  function switchToKitty() {
    if (!kittyInstalled) {
      statusMessage = t(uiLang, "kittyInstall") + "…"
      run("omarchy-launch-floating-terminal-with-presentation 'omarchy-install-terminal kitty'")
      slowSyncLeft = 10
      slowSyncTimer.restart()
      return
    }
    run("omarchy-default-terminal kitty")
    statusMessage = "Terminal · kitty"
    syncTimer.restart()
  }

  // APFS disks mount through udisks (polkit asks when it must): fixed argv,
  // no shell, nothing run as root by the plugin. Only devices the probe listed.
  function apfsDevice(dev) {
    if (!/^\/dev\/[A-Za-z0-9._-]+(\/[A-Za-z0-9._-]+)*$/.test(String(dev || ""))) return ""
    for (var i = 0; i < root.apfsList.length; i++)
      if (root.apfsList[i].path === dev) return dev
    return ""
  }

  function autoMountApfs(dev) {
    var device = apfsDevice(dev)
    if (!device || apfsMountProc.running) return
    root.apfsCommandText = ""
    apfsMountProc.command = ["udisksctl", "mount", "--block-device", device]
    apfsMountProc.running = true
  }

  function unmountApfs(dev) {
    var device = apfsDevice(dev)
    if (!device || apfsMountProc.running) return
    root.apfsCommandText = ""
    apfsMountProc.command = ["udisksctl", "unmount", "--block-device", device]
    apfsMountProc.running = true
  }

  Process {
    id: apfsMountProc
    stdout: StdioCollector { id: apfsMountOut; waitForEnd: true }
    stderr: StdioCollector { id: apfsMountErr; waitForEnd: true }
    onExited: function(exitCode) {
      var text = String((exitCode === 0 ? apfsMountOut.text : apfsMountErr.text) || "").slice(0, 400).trim()
      root.apfsCommandText = text
      root.statusMessage = "APFS · " + (exitCode === 0 ? "ok" : "error")
      if (!apfsProbe.running) apfsProbe.running = true
    }
  }

  Process {
    id: readProc
    command: ["bash", "-lc",
      "echo ANIM=$(hyprctl getoption animations:enabled -j | jq -r .bool); " +
      "echo SENS=$(hyprctl getoption input:sensitivity -j | jq -r .float); " +
      "echo TSF=$(hyprctl getoption input:touchpad:scroll_factor -j | jq -r .float); " +
      "echo DWT=$(hyprctl getoption input:touchpad:disable_while_typing -j | jq -r .bool); " +
      "echo CFB=$(hyprctl getoption input:touchpad:clickfinger_behavior -j | jq -r .bool); " +
      "echo ACCEL=$(hyprctl getoption input:accel_profile -j | jq -r .str); " +
      "echo KB=$(hyprctl getoption input:kb_layout -j | jq -r .str); " +
      "echo NL=$(omarchy-toggle-nightlight --status 2>/dev/null | jq -r .enabled); " +
      "echo SQW=$(omarchy-hyprland-toggle-enabled single-window-aspect-ratio && echo yes || echo no); " +
      "echo NOGAPS=$(omarchy-hyprland-toggle-enabled window-no-gaps && echo yes || echo no); " +
      "echo WSA=$(hyprctl animations 2>/dev/null | awk '/^[[:space:]]*name: workspaces$/{f=1;next} f&&/enabled:/{print $2; exit}'); " +
      "echo LOCL=$(localectl status | sed -n 's/.*LANG=//p' | head -1); " +
      "echo TPG=$(test -f ~/.config/omarchy/plugins/user.trackpad-gestures/apply-gestures.sh && echo yes || echo no); " +
      "echo TPD=$(hyprctl devices -j | python3 '" + root.binDir + "/detect-touchpads.py'); " +
      "echo ALLMICE=$(hyprctl devices -j | python3 '" + root.binDir + "/detect-all-mice.py'); " +
      "echo APFSD=$(pacman -Qq linux-apfs-rw-dkms >/dev/null 2>&1 && echo yes || echo no); " +
      "echo DTERM=$(omarchy-default-terminal 2>/dev/null); " +
      "echo KITTY=$(command -v kitty >/dev/null 2>&1 && echo yes || echo no); " +
      "echo DSC=$(hyprctl getoption debug:disable_scale_checks -j 2>/dev/null | jq -r 'if .bool != null then .bool else (.int == 1) end'); " +
      "echo FSIZE=$(sed -n 's/^base-size *= *//p' \"$HOME/.config/omarchy/shell.toml\" 2>/dev/null | head -1)"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var lines = text.split("\n")
        for (var i = 0; i < lines.length; i++) {
          var kv = lines[i].split("=")
          if (kv.length !== 2) continue
          var k = kv[0], v = kv[1]
          if (k === "ANIM") { root.animationsEnabled = v === "true" }
          else if (k === "SENS") { root.cursorSensitivity = parseFloat(v) || 0 }
          else if (k === "TSF" && !root.trackpadFeelConfigured) {
            var sf = parseFloat(v); if (!isNaN(sf) && sf > 0) { root.trackpadScrollFactor = sf; root.saved.trackpadScrollFactor = sf }
          }
          else if (k === "DWT" && !root.trackpadFeelConfigured) { root.disableWhileTyping = v === "true"; root.saved.disableWhileTyping = root.disableWhileTyping }
          else if (k === "CFB" && !root.trackpadFeelConfigured) { root.clickfingerBehavior = v === "true"; root.saved.clickfingerBehavior = root.clickfingerBehavior }
          else if (k === "ACCEL") { root.flatAccel = v.indexOf("flat") === 0 }
          else if (k === "KB") { root.kbLayout = v || "us" }
          else if (k === "NL") root.nightLightOn = v === "true"
          else if (k === "SQW") root.squareSingleWindowOn = v === "yes"
          else if (k === "NOGAPS") root.noGapsOn = v === "yes"
          else if (k === "WSA") { var n = parseInt(v); if (n === 0 || n === 1) { root.wsAnimationOn = n >= 1 } }
          else if (k === "LOCL" && v !== "") root.currentLocale = v
          else if (k === "TPG") root.trackpadGesturesInstalled = v === "yes"
          else if (k === "APFSD") { root.apfsInstalled = v === "yes"; if (!apfsProbe.running) apfsProbe.running = true }
          else if (k === "TPD" && v !== "") { root.trackpadNames = v.split("|") }
          else if (k === "ALLMICE" && v !== "") { root.allMiceNames = v.split("|") }
          else if (k === "SW3") root.swipe3On = v === "relative_workspace"
          else if (k === "KITTY") root.kittyInstalled = v === "yes"
          else if (k === "INERTIA") root.inertiaOn = v === "true"
          else if (k === "DTERM" && v !== "") root.defaultTerm = v
          else if (k === "DSC" && (v === "true" || v === "false")) {
            var dscOn = v === "true"
            root.intermediateScales = dscOn
            root.saved.intermediateScales = dscOn
          }
          else if (k === "FSIZE") { var fs = parseInt(v, 10); if (!isNaN(fs) && fs > 0) { root.fontBaseSize = fs; root.saved.fontBaseSize = fs } }
        }
        root.readProcDone = true
        root.tryWriteLua()
      }
    }
  }

  // The Apple MTP is mouse-classified, so Hyprland does NOT expose
  // tap_to_click via `hyprctl devices -j`, and natural_scroll is applied
  // per-device (the global input:natural_scroll never reaches it). readProc
  // therefore cannot reliably read these two knobs. The persisted Lua file
  // (~/.config/hypr/control-panel.lua) is the source of truth, so we parse it
  // to reflect the real state in the UI instead of trusting hyprctl. The same
  // applies to the animations / workspace-animation toggles: they are NOT in the
  // small prefs JSON, so their saved.* values must come from the Lua (the
  // persisted artifact), never from readProc's live Hyprctl read (which would
  // overwrite saved.* with defaults and get persisted on the next writeLua).
  Process {
    id: luaStateProc
    command: ["bash", "-lc",
      "f='" + root.luaPath + "'; [ -f \"$f\" ] || exit 0; c=$(head -c 65536 \"$f\"); " +
      "echo NS=$(printf '%s' \"$c\" | grep -oE 'natural_scroll = (true|false)' | head -1 | grep -oE '(true|false)'); " +
      "echo TC=$(printf '%s' \"$c\" | grep -oE 'tap_to_click = (true|false)' | head -1 | grep -oE '(true|false)'); " +
      "echo AN=$(printf '%s' \"$c\" | grep -oE 'animations = { enabled = (true|false)' | head -1 | grep -oE '(true|false)'); " +
      "echo WA=$(printf '%s' \"$c\" | grep -oE 'leaf = \"workspaces\", enabled = (true|false)' | head -1 | grep -oE '(true|false)'); " +
      "echo SENS=$(printf '%s' \"$c\" | grep -oE 'sensitivity = [-0-9.]+' | head -1 | grep -oE '[-0-9.]+'); " +
      "echo GIN=$(printf '%s' \"$c\" | grep -oE 'gaps_in = [0-9]+' | head -1 | grep -oE '[0-9]+'); " +
      "echo GOUT=$(printf '%s' \"$c\" | grep -oE 'gaps_out = [0-9]+' | head -1 | grep -oE '[0-9]+'); " +
      "echo KB=$(printf '%s' \"$c\" | grep -oE 'kb_layout = \"[^\"]*\"' | head -1 | sed -E 's/kb_layout = \"([^\"]*)\"/\\1/'); " +
      "echo CSIZE=$(printf '%s' \"$c\" | grep -oE 'HYPRCURSOR_SIZE\", \"[0-9]+' | grep -oE '[0-9]+' | head -1); " +
      "echo ACC=$(printf '%s' \"$c\" | grep -oE 'accel_profile = \"(flat|adaptive)\"' | head -1 | grep -oE '(flat|adaptive)')"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var lines = text.split("\n")
        for (var i = 0; i < lines.length; i++) {
          var kv = lines[i].split("=")
          if (kv.length !== 2) continue
          var k = kv[0], v = kv[1]
          if (k === "NS" && (v === "true" || v === "false")) { root.naturalScroll = (v === "true"); root.saved.naturalScroll = root.naturalScroll }
          if (k === "TC" && (v === "true" || v === "false")) { root.tapToClick = (v === "true"); root.saved.tapToClick = root.tapToClick }
          if (k === "AN" && (v === "true" || v === "false")) { root.animationsEnabled = (v === "true"); root.saved.animations = root.animationsEnabled }
          if (k === "WA" && (v === "true" || v === "false")) { root.wsAnimationOn = (v === "true"); root.saved.wsAnimation = root.wsAnimationOn }
          if (k === "SENS" && v !== "") { var sv = parseFloat(v); if (!isNaN(sv)) { root.cursorSensitivity = sv; root.saved.sensitivity = sv; if (!root.trackpadFeelConfigured) { root.trackpadSensitivity = sv; root.saved.trackpadSensitivity = sv } } }
          if (k === "GIN" && v !== "") { var gin = parseInt(v); if (!isNaN(gin)) { root.gapsIn = gin; root.saved.gapsIn = gin } }
          if (k === "GOUT" && v !== "") { var gout = parseInt(v); if (!isNaN(gout)) { root.gapsOut = gout; root.saved.gapsOut = gout } }
          if (k === "KB" && v !== "") { root.kbLayout = v; root.saved.kbLayout = v }
          if (k === "CSIZE" && v !== "") { var csz = parseInt(v, 10); if (!isNaN(csz) && csz > 0) { root.cursorSize = csz; root.saved.cursorSize = csz } }
          if (k === "ACC" && (v === "flat" || v === "adaptive")) { root.flatAccel = (v === "flat"); root.saved.flatAccel = root.flatAccel }
        }
        // All persisted Lua values are now in saved.*. Regenerate the Lua so it
        // keeps these real values (do NOT let readProc/writeLua ever serialize
        // the object defaults). Only after prefs are loaded to avoid a write
        // race with the JSON side.
        root.luaStateProcDone = true
        root.tryWriteLua()
        if (root.startupRefreshPending) {
          root.startupRefreshPending = false
          root.refresh()
          syncTimer.restart()
        }
      }
    }
  }
  // Dynamic locale list (system locales) for the language picker.
  property var localeOptions: []
  property string pendingInstall: ""
  property string localeInstallHint: ""
  Process {
    id: localeListProc
    command: ["bash", root.binDir + "/locale-list.sh"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var opts = []
        var lines = text.split("\n")
        for (var i = 0; i < lines.length; i++) {
          var parts = lines[i].split("\t")
          if (parts.length < 2) continue
          var v = parts[0].trim()
          if (!v) continue
          var inst = parts[1].trim() === "1"
          opts.push({ value: v, label: v, description: inst ? "installed" : "not installed", installed: inst })
        }
        root.localeOptions = opts
      }
    }
  }

  property bool localeHelperInstalled: false
  property string localeHelperPath: "/usr/local/bin/omarchy-control-panel-locale-helper"
  property string localeInstallCommand: ""
  property bool installing: false

  // Detect whether the root-owned locale helper is installed.
  Process {
    id: localeHelperProbe
    command: ["bash", "-lc", "test -x '" + root.localeHelperPath + "' && echo YES || echo NO"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.localeHelperInstalled = (text.trim() === "YES")
    }
  }

  // Install a missing locale using a ROOT-OWNED helper in /usr/local/bin.
  // The helper is installed once by the user (see showLocaleHelperInstallCommand);
  // afterwards the plugin calls it with pkexec + a validated argv. The mutable
  // plugin code itself never runs as root.
  function installLocale(v) {
    if (!v || !/^[a-z]{2}(_[A-Z]{2})?\.UTF-8$/.test(v)) return
    root.pendingInstall = v
    root.installing = true
    installProc.localeToInstall = v
    if (!installProc.running) installProc.running = true
  }

  // Show the one-time command to install the immutable root-owned helper.
  // The user runs it manually; once installed, locale install is one click.
  function showLocaleHelperInstallCommand() {
    root.localeInstallCommand = "pkexec install -o root -g root -m 755 \""
      + root.binDir + "/locale-helper\" "
      + root.localeHelperPath
  }

  Process {
    id: installProc
    property string localeToInstall: ""
    command: ["pkexec", root.localeHelperPath, localeToInstall]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        root.installing = false
        root.pendingInstall = ""
        if (!localeListProc.running) localeListProc.running = true
        root.refresh()
      }
    }
  }

  // Dynamic keyboard layout list (X11 layouts) for the layout picker.
  property var layoutOptions: []
  Process {
    id: layoutListProc
    command: ["bash", "-lc", "localectl list-x11-keymap-layouts 2>/dev/null | sort -u"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var opts = []
        var lines = text.split("\n")
        for (var i = 0; i < lines.length; i++) {
          var l = lines[i].trim()
          if (l) opts.push({ value: l, label: l })
        }
        root.layoutOptions = opts
      }
    }
  }

  // Keyboard backlight level.
  Process {
    id: kbdLedProbe
    command: ["bash", "-lc",
      "if [ -e /sys/class/leds/kbd_backlight/brightness ]; then " +
      "cur=$(head -c 64 /sys/class/leds/kbd_backlight/brightness); " +
      "max=$(head -c 64 /sys/class/leds/kbd_backlight/max_brightness); " +
      "echo FOUND=$(( max > 0 ? 100 * cur / max : 0 )); " +
      "else echo MISSING; fi"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var kv = text.trim().split("=")
        var pct = kv.length === 2 ? parseInt(kv[1]) : NaN
        root.kbdLedFound = !isNaN(pct)
        if (root.kbdLedFound) root.kbBacklightPct = Math.max(0, Math.min(100, pct))
      }
    }
  }

  // APFS partitions with mount state.
  Process {
    id: apfsProbe
    command: ["bash", "-lc",
      "lsblk -Jno PATH,FSTYPE,SIZE,LABEL,MOUNTPOINT 2>/dev/null | head -c 65536 | jq -c '[.. | objects | select(.fstype? == \"apfs\") | {path,fstype,size,label,mountpoint}] // []'"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          var parsed = JSON.parse(text.trim())
          root.apfsList = Array.isArray(parsed) ? parsed : []
        } catch (e) { root.apfsList = [] }
      }
    }
  }

  // Re-read real system state shortly after every apply.
  Timer {
    id: syncTimer
    interval: 450
    repeat: false
    onTriggered: root.refresh()
  }

  // Slow polling for pkexec/locale-gen paced operations.
  Timer {
    id: slowSyncTimer
    interval: 2500
    repeat: true
    onTriggered: {
      root.refresh()
      if (root.slowSyncLeft-- <= 0) stop()
    }
  }

  // ---- Displays tab: live monitor layout --------------------------------
  Process {
    id: displayStateProc
    property bool outputValid: false
    stderr: StdioCollector { id: displayStateError; waitForEnd: true }
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var parsed = root.displayParse(text)
        if (parsed && Array.isArray(parsed)) {
          displayStateProc.outputValid = true
          // Auto-correct corrupt/weird states (invalid mirror, an output both
          // disabled AND carrying a corrupt mirror, or every output disabled):
          // fix and apply immediately, never ask first — a working picture is
          // better than a blank one. BUT only correct in memory here: applying on
          // every refresh would re-issue hl.monitor to Hyprland on each poll and
          // move windows in a loop. The corrected layout is applied the next time
          // the user edits displays or on a real hotplug.
          var sane = DisplayModel.sanitizeDisplays(parsed)
          if (JSON.stringify(sane) !== JSON.stringify(parsed)) {
            parsed = sane
            root.displays = sane
          }
          parsed = DisplayModel.mergeColor(parsed, root.displayColorPrefs)
          if (root.displayAwaitingConfirmation && root.displays && root.displays.length) {
            // Preserve staged fields Hyprland does not report back (sdrEotf,
            // preHdrMode, baseCm, force flags, reset sentinel) while updating
            // every live field (mode, scale, color preset/format/nits) to match
            // what the compositor actually negotiated during preview.
            var stagedByName = {}
            for (var si = 0; si < root.displays.length; si++) {
              if (root.displays[si] && root.displays[si].name) stagedByName[root.displays[si].name] = root.displays[si]
            }
            for (var sj = 0; sj < parsed.length; sj++) {
              var st = stagedByName[parsed[sj].name]
              if (!st) continue
              if (st.baseCm) parsed[sj].baseCm = st.baseCm
              if (st.preHdrMode) parsed[sj].preHdrMode = st.preHdrMode
              if (st._resetColorAfterKeep) parsed[sj]._resetColorAfterKeep = true
              if (DisplayModel.isHdrPreset(parsed[sj].cm)) {
                if (st.sdrEotf) parsed[sj].sdrEotf = st.sdrEotf
                if (st.supportsHdr) parsed[sj].supportsHdr = st.supportsHdr
                if (st.supportsWideColor) parsed[sj].supportsWideColor = st.supportsWideColor
              }
            }
          }
          // Do NOT overwrite root.displays with the live state while a display
          // change the user just made is still settling. A periodic refresh that
          // reads the state a moment before Hyprland adopted the new scale (or
          // after a concurrent hyprctl reload reverted it) would clobber
          // root.displays back to the old value, so a later Keep would persist
          // the OLD scale and the change would "revert". While displayApplyPending
          // is true we keep root.displays as the user set it; the live state is
          // still used for displayKnownNames / saved.displays bookkeeping below.
          if (!root.displayApplyPending && !root.displayDragging) {
            var prevName = root.displaySelected ? root.displaySelected.name : ""
            root.displays = parsed
            if (parsed.length > 0) {
              var keptIdx = -1
              if (prevName) {
                for (var pi = 0; pi < parsed.length; pi++) {
                  if (parsed[pi].name === prevName) { keptIdx = pi; break }
                }
              }
              root.displaySelectedIndex = keptIdx >= 0 ? keptIdx : 0
            } else {
              root.displaySelectedIndex = 0
            }
            if (!root.displayApplying && !root.displayAwaitingConfirmation)
              root.displayConfirmedState = DisplayModel.clone(parsed)
          }
          // Keep saved.displays in sync with the live layout so a later
          // writeLua() (triggered by any setting) always records the display
          // rules. Without this, a panel reload left saved.displays empty and
          // the next unrelated writeLua wiped the monitor layout from
          // control-panel.lua, losing it on the next Hyprland restart.
          // NOTE: do NOT call writeLua() here. writeLua regenerates the Lua file
          // and, even when idempotent, we never want a periodic refresh to touch
          // the persisted artifact. The displays section is no longer written to
          // the Lua (see writeLua), so there is nothing to persist on refresh.
          if (!root.saved.displays || root.saved.displays.length === 0) {
            root.saved.displays = DisplayModel.clone(parsed)
          }
          // Hotplug CONNECT: a monitor that was just plugged in is auto-placed
          // by Hyprland (often overlapping the others). Snap it flush against the
          // existing layout (which does not move) and apply, so a freshly
          // connected monitor never lands overlapped (which would error and restart).
          // Virtual outputs come and go with the program that owns them;
          // they never count as a topology change here.
          var currentNames = []
          for (var ci = 0; ci < parsed.length; ci++) {
            if (!WorkspaceModel.isVirtualDisplay(parsed[ci])) currentNames.push(parsed[ci].name)
          }
          // Only act when the monitor TOPOLOGY actually changed (a name appeared
          // or disappeared). Comparing against displayKnownNames avoids re-applying
          // on every periodic refresh, which would loop: displayApplyInstant() ->
          // Hyprland state change -> refresh -> re-apply -> ... and move windows.
          var topologyChanged = root.displayKnownNames.length > 0
              && JSON.stringify(root.displayKnownNames.slice().sort()) !== JSON.stringify(currentNames.slice().sort())
          if (topologyChanged) {
            // Re-apply the ACTIVE profile's exact physical-monitor layout. This
            // is what keeps a profile "sticky"
            // across hotplug: the saved scale/position/mode come back instead of
            // Hyprland's default. Runs before the snap-below so a profile's
            // explicit position wins over the auto-flush heuristic.
            var activeP = null
            for (var ai = 0; ai < root.profiles.length; ai++) {
              if (root.profiles[ai].id === root.activeProfileId) { activeP = root.profiles[ai]; break }
            }
            if (activeP && activeP.settings) {
              var byName = {}
              var byIdentity = {}
              for (var bi = 0; bi < parsed.length; bi++) {
                byName[parsed[bi].name] = parsed[bi]
                byIdentity[String(parsed[bi].fingerprint || parsed[bi].name)] = parsed[bi]
              }
              var physicalTopology = parsed.filter(function(d) { return d && !d.disabled && !WorkspaceModel.isVirtualDisplay(d) })
                .map(function(d) { return String(d.fingerprint || d.name || "") })
                .filter(function(identity) { return identity !== "" })
                .sort().join("::")
              var dm = activeP.settings.displayLayouts
                && activeP.settings.displayLayouts[physicalTopology]
              if (!dm) dm = activeP.settings.displays
              if (!dm) dm = {}
              var replanned = parsed
              var replannedChanged = false
              for (var ki in dm) {
                if (!dm.hasOwnProperty(ki)) continue
                var sv = dm[ki]
                var live = byIdentity[ki] || byName[ki]
                  || (sv && sv.name ? byName[sv.name] : null)
                if (!live) continue
                if (sv.scale !== undefined && Number(sv.scale) !== Number(live.scale)) { live.scale = Number(sv.scale); replannedChanged = true }
                if (sv.mode !== undefined && sv.mode && sv.mode !== live.mode) { live.mode = sv.mode; replannedChanged = true }
                if (sv.x !== undefined && Number(sv.x) !== Number(live.x)) { live.x = Number(sv.x); replannedChanged = true }
                if (sv.y !== undefined && Number(sv.y) !== Number(live.y)) { live.y = Number(sv.y); replannedChanged = true }
                if (sv.transform !== undefined && Number(sv.transform) !== Number(live.transform)) { live.transform = Number(sv.transform); replannedChanged = true }
              }
              if (replannedChanged) {
                if (!root.intermediateScales && DisplayModel.hasNonExactScale(replanned)) {
                  root.intermediateScales = true
                  root.saved.intermediateScales = true
                }
                root.displays = replanned
                root.saved.displays = DisplayModel.clone(replanned)
                // Mark the new topology as already known BEFORE applying, so the
                // refresh triggered by this same apply does not re-enter the
                // hotplug branch and loop.
                root.displayKnownNames = currentNames
                root.displayApplyInstant()
              }
            }
            var arranged = parsed
            var changed = false
            for (var ni = 0; ni < parsed.length; ni++) {
              if (root.displayKnownNames.indexOf(parsed[ni].name) < 0
                  && !WorkspaceModel.isVirtualDisplay(parsed[ni])) {
                var before = JSON.stringify(arranged[ni])
                arranged = DisplayModel.snapDraggedFlush(arranged, ni)
                if (JSON.stringify(arranged[ni]) !== before) changed = true
              }
            }
            if (changed) {
              root.displays = arranged
              root.saved.displays = DisplayModel.clone(arranged)
              root.displayApplyInstant()
            }
            // The persisted layout must follow the connected set even when no
            // geometry changed. Otherwise an unplugged monitor stays in
            // saved.displays and the next writeLua() keeps its hl.monitor and
            // workspace rules, binding workspaces to an absent output.
            root.saved.displays = DisplayModel.clone(arranged)
          }
          root.displayKnownNames = currentNames
          var workspaceTopologyKey = currentNames.slice().sort().join("|")
          if (root.workspaceTopology !== workspaceTopologyKey) {
            // The first display read initializes the baseline only. Persisting
            // a workspace plan here can run before luaStateProc has restored
            // sensitivity/kbLayout and would rewrite them with defaults.
            if (root.workspaceTopology !== "")
              workspaceTopologyTimer.restart()
            root.workspaceTopology = workspaceTopologyKey
          }
          root.displayStatusMessage = root.displayRefreshMessage
          root.displayRefreshMessage = ""
        }
      }
    }
    onExited: function(exitCode) {
      if (exitCode !== 0 || !outputValid) {
        root.displayStatusMessage = root.displayProcessError(displayStateError.text, "Could not read Hyprland display state")
        root.displayRefreshMessage = ""
      }
    }
    onRunningChanged: {
      if (running) outputValid = false
      else root.displayLoading = false
    }
  }

  Process {
    id: displayApplyProc
    stdout: StdioCollector { id: displayApplyOutput; waitForEnd: true }
    stderr: StdioCollector { id: displayApplyError; waitForEnd: true }
    onExited: function(exitCode) {
      root.displayApplying = false
      if (exitCode === 0) {
        var result = root.displayParse(displayApplyOutput.text)
        root.displayAwaitingConfirmation = true
        root.displaySecondsRemaining = result && result.timeout ? Number(result.timeout) : 15
        var previewMsg = result && result.modeFallback
          ? "Keep these display settings? (" + String(result.modeFallback) + ")"
          : "Keep these display settings?"
        root.displayStatusMessage = previewMsg
        displayConfirmationTimer.restart()
        // Immediately re-read Hyprland's real negotiated state (mode, format,
        // color preset, bitdepth) so dropdowns and status badges match reality
        // during the Keep/Revert preview (including any 10-bit mode fallback).
        root.displayRefresh(previewMsg)
        console.warn("[CP] displayApplyPreview ok, awaiting=true seconds=" + root.displaySecondsRemaining)
      } else {
        root.displayRefresh(root.displayProcessError(displayApplyError.text, "Preview failed; the previous layout was restored"))
        console.warn("[CP] displayApplyPreview failed")
      }
    }
  }

  Process {
    id: displayConfirmProc
    stdout: StdioCollector { waitForEnd: true }
    stderr: StdioCollector { id: displayConfirmError; waitForEnd: true }
    onExited: function(exitCode) {
      if (exitCode === 0) {
        root.displayAwaitingConfirmation = false
        displayConfirmationTimer.stop()
        root.displayRefresh("Display settings kept and saved for this session")
      } else {
        root.displayStatusMessage = root.displayProcessError(displayConfirmError.text, "Could not confirm display settings; automatic rollback is still active")
      }
    }
  }

  // Instant apply for safe changes (scale, position). No rollback is armed.
  Process {
    id: displayInstantProc
    stdout: StdioCollector { waitForEnd: true }
    stderr: StdioCollector { id: displayInstantError; waitForEnd: true }
    onExited: function(exitCode) {
      if (exitCode === 0) {
        root.displayStatusMessage = "Applied"
        // Persist the safe change so it survives restarts.
        // NOTE: do NOT call displayRefresh() here. displayRefresh() re-reads the
        // live Hyprland state and overwrites root.displays; if the just-applied
        // scale has not propagated yet (or a concurrent hyprctl reload reverted
        // it), that would clobber root.displays back to the old scale, so a later
        // Keep would save the OLD value and the change would appear to "revert".
        // root.displays already holds the new scale (set by applyDisplayScale /
        // applyDisplayMap before the apply), so just persist it.
        root.syncDisplayColorPrefsFromDisplays(root.displays)
        root.saved.displays = DisplayModel.clone(root.displays)
        root.displayConfirmedState = DisplayModel.clone(root.displays)
        root.saveActiveProfileDisplayMap()
        // Workspace IDs are positional: after a display reordering, recompute
        // ranges immediately so 1..N follow the new left/top-to-right/bottom
        // arrangement instead of retaining the previous monitor assignment.
        root.applyWorkspaceLayout(true)
        root.savePrefs()
      } else {
        root.displayRefresh(root.displayProcessError(displayInstantError.text, "Could not apply display settings"))
      }
    }
  }

  // Check whether a preview is still awaiting confirmation (its snapshot is
  // armed on disk). If so, restore the Keep/Revert UI so the user can confirm
  // even after the popup closed on a primary-output reconfiguration.
  Process {
    id: displayPendingProc
    stdout: StdioCollector { id: displayPendingOutput; waitForEnd: true }
    onExited: function(exitCode) {
      if (exitCode !== 0) {
        root.continueOpen()
        return
      }
      var result = root.displayParse(displayPendingOutput.text)
      if (result && result.pending === true && !root.displayAwaitingConfirmation) {
        root.displayAwaitingConfirmation = true
        root.displaySecondsRemaining = 15
        root.displayStatusMessage = "Confirm display settings?"
        // Make sure the user lands on the Profiles tab to see the dialog.
        root.currentTab = root.profilesPage
        console.warn("[CP] pending restored, awaiting=true")
      } else {
        root.continueOpen()
        console.warn("[CP] no pending, continuing open")
      }
    }
  }

  Process {
    id: displayRevertProc
    stdout: StdioCollector { waitForEnd: true }
    stderr: StdioCollector { id: displayRevertError; waitForEnd: true }
    onExited: function(exitCode) {
      root.displayAwaitingConfirmation = false
      displayConfirmationTimer.stop()
      if (exitCode === 0)
        root.displayRefresh("Previous layout restored")
      else
        root.displayRefresh(root.displayProcessError(displayRevertError.text, "Previous layout could not be restored"))
    }
  }

  Timer {
    id: displayConfirmationTimer
    interval: 1000
    repeat: true
    running: root.displayAwaitingConfirmation && root.displaySecondsRemaining > 0
    onTriggered: {
      console.warn("[CP] confirmation timer, seconds=" + root.displaySecondsRemaining)
      root.displaySecondsRemaining--
      if (root.displaySecondsRemaining <= 0) {
        root.displayStatusMessage = "Timed out; restoring previous layout…"
        root.displayRevert()
      }
    }
  }

  // Auto-dismiss the identify-all overlay after a few seconds.
  Timer {
    id: identifyAllTimer
    interval: 3000
    repeat: false
    onTriggered: root.identifyAllDisplays = false
  }

  Component.onCompleted: {
    root.readTooltips()
    if (!i18nLoader.running) i18nLoader.running = true
    if (!localeListProc.running) localeListProc.running = true
    if (!layoutListProc.running) layoutListProc.running = true
    if (!localeHelperProbe.running) localeHelperProbe.running = true
    // The desktop launcher creates a fresh Quickshell process. Defer its
    // read-only state load until the process is fully connected to Hyprland;
    // opening the panel must never reapply display/workspace configuration.
    applyOnLoadTimer.restart()
  }
  // Poll for the root-owned locale helper while a not-yet-installed locale is
  // selected, so the UI switches to "Install & apply" as soon as the user has
  // run the one-time install command.
  Timer {
    id: localeHelperPoller
    interval: 2000
    repeat: true
    running: root.pendingInstall !== ""
    onTriggered: if (!localeHelperProbe.running) localeHelperProbe.running = true
  }

  Timer {
    id: applyOnLoadTimer
    interval: 400
    repeat: false
    onTriggered: {
      root.loadSavedState()
    }
  }

  // Keyboard cursor: Down/j and Up/k move between the setting rows of the
  // visible page, like the panel cursor in Omarchy's own panels. Rows are the
  // focusable controls (ToggleRow, SliderRow, dropdowns); hidden pages drop
  // out of Qt's focus chain on their own.
  function isWithin(item) {
    for (var p = item; p; p = p.parent)
      if (p === root) return true
    return false
  }

  function moveCursor(forward) {
    var start = Window.activeFocusItem
    var item = start
    for (var i = 0; i < 400; i++) {
      item = item ? item.nextItemInFocusChain(forward) : root.nextItemInFocusChain(forward)
      if (!item || item === start) return
      if (item !== keyCatcher && root.isWithin(item)) {
        item.forceActiveFocus(Qt.TabFocusReason)
        return
      }
    }
  }

  Keys.onPressed: function(event) {
    if (event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier)) return
    var forward = event.key === Qt.Key_Down || event.key === Qt.Key_J
    var back = event.key === Qt.Key_Up || event.key === Qt.Key_K
    if (!forward && !back) return
    root.moveCursor(forward)
    event.accepted = true
  }

  implicitWidth: Style.space(620)
  implicitHeight: contentColumn.implicitHeight
  Item { id: buttonPlaceholder; anchors.fill: parent }

  ColumnLayout {
    anchors.fill: parent
    spacing: 0

    PanelKeyCatcher {
      id: keyCatcher
      Layout.fillWidth: true
      Layout.preferredHeight: 0
      // The desktop window owns Escape and Ctrl+Tab and keeps Tab as plain
      // focus movement; rows use the cursor below.
      blocked: root.externalNavigation
      onMoveRequested: function(dx, dy) { if (dy !== 0) root.moveCursor(dy > 0) }
      onCloseRequested: root.close()
      onTabRequested: function(direction) {
        var pages = root.visibleTabs.map(function(tab) { return tab.page })
        var at = Math.max(0, pages.indexOf(root.currentTab))
        root.currentTab = pages[(at + direction + pages.length) % pages.length]
      }
    }

    ColumnLayout {
      id: contentColumn
      Layout.fillWidth: true
      Layout.fillHeight: true
      Layout.minimumWidth: root.width
      Layout.maximumWidth: root.width
      spacing: Style.space(12)

      Row {
        Layout.fillWidth: true
        visible: !root.externalNavigation
        spacing: Style.space(8)

        Text {
          text: "󰒓"
          color: Color.accent
          font.family: root.fontFamily
          font.pixelSize: Style.font.title
          anchors.verticalCenter: parent.verticalCenter
        }

        Text {
          text: "Omarchy Control Panel"
          color: root.fg
          font.family: root.fontFamily
          font.pixelSize: Style.font.subtitle
          font.bold: true
          anchors.verticalCenter: parent.verticalCenter
        }
      }

      Row {
        id: tabRow
        Layout.fillWidth: true
        visible: !root.externalNavigation
        spacing: Style.space(4)

        Repeater {
          model: root.visibleTabs

          Button {
            required property var modelData
            required property int index
            text: modelData.title
            selected: root.currentTab === modelData.page
            fontSize: Style.font.caption
            horizontalPadding: Style.space(6)
            verticalPadding: Style.space(3)
            foreground: root.fg
            onClicked: root.currentTab = modelData.page
          }
        }
      }

      PanelSeparator { visible: !root.externalNavigation; foreground: root.fg }

      // Keep/Revert confirmation is shown right under the tabs so the user can
      // always find it if a bad mode/resolution leaves the panel hard to read.
      Column {
        id: topConfirmRow
        width: parent.width
        spacing: Style.space(16)
        // The desktop window shows the same prompt in a footer outside the
        // scroller; here it serves the bar popup only.
        visible: root.displayAwaitingConfirmation && !root.externalNavigation
        opacity: visible ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: 160 } }

        Text {
          width: parent.width
          text: root.t(root.uiLang, "keepChangesPrompt")
          color: Color.accent
          font.family: root.fontFamily
          font.pixelSize: Style.font.subtitle
          font.bold: true
          wrapMode: Text.WordWrap
        }

        RowLayout {
          width: parent.width
          spacing: Style.space(16)
          Text {
            text: root.displaySecondsRemaining + "s"
            color: Color.accent
            font.family: root.fontFamily
            font.pixelSize: Style.font.title
            font.bold: true
            Layout.alignment: Qt.AlignVCenter
          }
          Item { Layout.fillWidth: true; height: 1 }
          Button {
            text: displayRevertProc.running ? root.t(root.uiLang, "reverting") : root.t(root.uiLang, "revert")
            foreground: root.fg; fontFamily: root.fontFamily; bordered: true
            onClicked: root.displayRevert()
          }
          Button {
            text: displayConfirmProc.running ? root.t(root.uiLang, "keeping") : root.t(root.uiLang, "keepChanges")
            foreground: root.fg; fontFamily: root.fontFamily; bordered: true
            onClicked: root.displayKeep()
          }
        }

        Text {
          width: parent.width
          visible: root.displaySecondsRemaining <= 5
          text: root.t(root.uiLang, "displayRevertHint")
          color: Qt.darker(Color.foreground, 1.4)
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          wrapMode: Text.WordWrap
        }
      }

      // ---------- Keyboard & Language ----------
      Column {
        Layout.fillWidth: true
        visible: root.currentTab === 3
        spacing: Style.space(8)

        PageHeader {
          title: root.t(root.uiLang, "kblang")
          subtitle: root.t(root.uiLang, "kblangSubtitle")
          foreground: root.fg
          fontFamily: root.fontFamily
        }

        GroupHeader {
          topGap: Style.space(4)
          title: root.t(root.uiLang, "sysLanguage")
          note: root.currentLocale || "?"
          foreground: root.fg
          fontFamily: root.fontFamily
        }

        SearchableDropdown {
          width: parent.width
          label: root.t(root.uiLang, "sysLanguage")
          placeholderText: root.t(root.uiLang, "sysLanguage") + "…"
          options: root.localeOptions
          value: root.pendingInstall !== "" ? root.pendingInstall : root.currentLocale
          onChanged: function(v) {
            var opt = null
            for (var i = 0; i < root.localeOptions.length; i++) {
              if (root.localeOptions[i].value === v) { opt = root.localeOptions[i]; break }
            }
            if (opt && opt.installed) { root.setLocale(v); root.pendingInstall = "" }
            else { root.pendingInstall = v }
          }
        }

        Button {
          width: parent.width
          visible: root.pendingInstall !== "" && root.localeHelperInstalled
          enabled: !root.installing
          text: root.installing ? "Instalando…" : "Install & apply " + root.pendingInstall
          selected: true
          foreground: root.fg
          onClicked: root.installLocale(root.pendingInstall)
        }

        Button {
          width: parent.width
          visible: root.pendingInstall !== "" && !root.localeHelperInstalled
          text: "Set up locale installer (one-time)"
          selected: true
          foreground: root.fg
          onClicked: root.showLocaleHelperInstallCommand()
        }

        Text {
          width: parent.width
          visible: root.localeInstallCommand !== ""
          text: root.localeInstallCommand
          color: root.fg
          wrapMode: Text.Wrap
          font.pointSize: Style.font.caption
          opacity: 0.85
        }

        Button {
          width: parent.width
          visible: root.localeInstallCommand !== ""
          text: "Copy command to clipboard"
          foreground: root.fg
          onClicked: root.copyToClipboard(root.localeInstallCommand)
        }

        Rectangle {
          width: parent.width
          visible: root.showSuggestion
          height: suggestionRow.implicitHeight + Style.space(14)
          color: Style.selectedFillFor(root.fg, Color.accent)
          radius: Style.cornerRadius > 0 ? Style.cornerRadius : 4

          Row {
            id: suggestionRow
            anchors.centerIn: parent
            width: parent.width - Style.space(16)
            spacing: Style.space(8)

            Text {
              width: parent.width - sugApplyBtn.width - sugCloseBtn.width - parent.spacing * 2
              anchors.verticalCenter: parent.verticalCenter
              text: root.t(root.uiLang, "suggest").replace("%1", root.suggestedLayout)
              color: root.fg
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
              wrapMode: Text.WordWrap
            }

            Button {
              id: sugApplyBtn
              anchors.verticalCenter: parent.verticalCenter
              text: root.t(root.uiLang, "applyBtn")
              fontSize: Style.font.caption
              foreground: root.fg
              selected: true
              onClicked: root.applyKbLayout(root.suggestedLayout)
            }

            Button {
              id: sugCloseBtn
              anchors.verticalCenter: parent.verticalCenter
              fontFamily: root.fontFamily
              iconText: "󰅙"
              fontSize: Style.font.caption
              foreground: root.fg
              horizontalPadding: Style.space(4)
              onClicked: root.suggestionDismissed = true
            }
          }
        }

        GroupHeader {
          topGap: Style.space(12)
          title: root.t(root.uiLang, "physKeyboard")
          note: root.t(root.uiLang, "curLayout") + " · " + root.kbLayout
          foreground: root.fg
          fontFamily: root.fontFamily
        }

        SearchableDropdown {
          width: parent.width
          label: root.t(root.uiLang, "physKeyboard")
          placeholderText: root.t(root.uiLang, "physKeyboard") + "…"
          options: root.layoutOptions
          value: root.kbLayout.split(",")[0]
          onChanged: function(v) { root.applyKbLayout(v) }
        }

        SliderRow {
          visible: root.hasKbBacklight
          label: root.t(root.uiLang, "kbdBacklight")
          suffix: "%"
          from: 0
          to: 100
          stepSize: 1
          value: root.kbBacklightPct
          foreground: root.fg
          fontFamily: root.fontFamily
          onMoved: root.setKbBacklight(value)
        }
      }

      // ---------- Trackpad / Cursor ----------
      Column {
        Layout.fillWidth: true
        visible: root.currentTab === 0
        spacing: 0

        PageHeader {
          title: root.t(root.uiLang, "trackpad")
          subtitle: (root.trackpadNames.length ? root.trackpadNames[0] + " · " : "")
            + root.t(root.uiLang, "appliesInstantly")
          foreground: root.fg
          fontFamily: root.fontFamily
        }

        GroupHeader {
          topGap: Style.space(10)
          title: root.t(root.uiLang, "groupPointer")
          foreground: root.fg
          fontFamily: root.fontFamily
        }

        SliderRow {
          separator: false
          label: root.t(root.uiLang, "globalPointerSensitivity")
          decimals: 2
          from: -1
          to: 1
          stepSize: 0.05
          value: root.cursorSensitivity
          foreground: root.fg
          fontFamily: root.fontFamily
          onMoved: root.applySensitivity(value)
        }

        SliderRow {
          label: root.t(root.uiLang, "cursorSize")
          suffix: "px"
          from: 8
          to: 64
          stepSize: 1
          value: root.cursorSize
          foreground: root.fg
          fontFamily: root.fontFamily
          onMoved: root.applyCursorSize(value)
        }

        ToggleRow {
          label: root.t(root.uiLang, "globalFlatAccel")
          checked: root.flatAccel
          onClicked: { root.flatAccel = !root.flatAccel; root.hyprSet("input", "accel_profile", root.flatAccel ? '"flat"' : '"adaptive"'); root.writeLua() }
        }

        Item { width: 1; height: Style.space(14) }

        Rectangle {
          id: pointerFeelCard
          width: parent.width
          height: pointerFeelContent.implicitHeight + Style.space(24)
          radius: Style.cornerRadius
          // Contextual depth: one tone step and a border, never a shadow.
          color: Qt.alpha(root.fg, 0.035)
          border.color: root.pointerFeelDirty ? Color.accent : Qt.alpha(root.fg, 0.16)
          border.width: 1
          enabled: root.pointerFeelReady
          opacity: root.pointerFeelReady ? 1 : 0.55

          Column {
            id: pointerFeelContent
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: Style.space(12)
            spacing: Style.space(9)

            Row {
              width: parent.width
              spacing: Style.space(8)

              Column {
                width: parent.width
                spacing: Style.space(2)
                Text {
                  text: root.t(root.uiLang, "pointerFeelTitle")
                  color: root.fg
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.body
                  font.bold: true
                }
                // The page subtitle already names the device; only its
                // absence needs saying here.
                Text {
                  width: parent.width
                  visible: root.trackpadNames.length === 0
                  elide: Text.ElideRight
                  text: (root.trackpadNames.length ? "●  " + root.trackpadNames[0] : "○  " + root.t(root.uiLang, "pointerFeelNoDevice"))
                  color: root.fg
                  opacity: root.trackpadNames.length ? 0.7 : 0.5
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                }
              }
            }

            Grid {
              width: parent.width
              columns: 2
              columnSpacing: Style.space(6)
              rowSpacing: Style.space(6)

              Repeater {
                model: PointerFeelModel.presetIds()
                Button {
                  required property string modelData
                  width: (pointerFeelContent.width - Style.space(6)) / 2
                  text: root.t(root.uiLang, PointerFeelModel.presetLabelKey(modelData))
                  selected: PointerFeelModel.detectPreset(root.trackpadSensitivity, root.trackpadScrollFactor, root.trackpadAccelProfile) === modelData
                  bordered: true
                  foreground: root.fg
                  fontFamily: root.fontFamily
                  onClicked: root.selectPointerPreset(modelData)
                }
              }
            }

            Text {
              width: parent.width
              wrapMode: Text.WordWrap
              text: root.t(root.uiLang, PointerFeelModel.presetDescriptionKey(
                PointerFeelModel.detectPreset(root.trackpadSensitivity, root.trackpadScrollFactor, root.trackpadAccelProfile)))
              color: root.fg
              opacity: 0.66
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
            }

            SliderRow {
              label: root.t(root.uiLang, "pointerFeelPointer")
              note: root.t(root.uiLang, PointerFeelModel.pointerLabel(root.trackpadSensitivity))
              decimals: 2
              from: -1
              to: 1
              stepSize: 0.05
              value: root.trackpadSensitivity
              foreground: root.fg
              fontFamily: root.fontFamily
              onMoved: root.userChangePointerFeel(value, root.trackpadScrollFactor, root.trackpadAccelProfile)
            }

            SliderRow {
              label: root.t(root.uiLang, "pointerFeelScroll")
              note: root.t(root.uiLang, PointerFeelModel.scrollLabel(root.trackpadScrollFactor))
              decimals: 2
              suffix: "×"
              from: 0.1
              to: 2
              stepSize: 0.05
              value: root.trackpadScrollFactor
              foreground: root.fg
              fontFamily: root.fontFamily
              onMoved: root.userChangePointerFeel(root.trackpadSensitivity, value, root.trackpadAccelProfile)
            }

            ToggleRow {
              label: root.t(root.uiLang, "disableWhileTyping")
              checked: root.disableWhileTyping
              onClicked: root.setDisableWhileTyping(!root.disableWhileTyping)
            }

            ToggleRow {
              label: root.t(root.uiLang, "twoFingerRightClick")
              checked: root.clickfingerBehavior
              onClicked: root.setClickfingerBehavior(!root.clickfingerBehavior)
            }

            Row {
              spacing: Style.space(8)
              Button {
                text: root.t(root.uiLang, "pointerFeelRestore")
                bordered: true
                enabled: root.pointerFeelPrevious !== null
                foreground: root.fg
                fontFamily: root.fontFamily
                onClicked: root.restorePointerFeel()
              }
            }

            Text {
              text: root.t(root.uiLang, "pointerFeelPractice") + " · " + root.practiceHits + " "
                + root.t(root.uiLang, root.practiceHits === 1 ? "pointerFeelHit" : "pointerFeelHits")
              color: root.fg
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
            }

            Text {
              width: parent.width
              wrapMode: Text.WordWrap
              text: root.t(root.uiLang, "pointerFeelPracticeHint")
              color: root.fg
              opacity: 0.55
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
            }

            PrecisionCircuit {
              width: parent.width
              foreground: root.fg
              accent: Color.accent
              pointIndex: root.practiceTargetIndex
              hits: root.practiceHits
              onHit: root.advancePracticeTarget()
            }
          }
        }

        GroupHeader {
          title: root.t(root.uiLang, "groupGestures")
          foreground: root.fg
          fontFamily: root.fontFamily
        }

        ToggleRow {
          separator: false
          label: root.t(root.uiLang, "tapClick")
          checked: root.tapToClick
          onClicked: { root.setTapToClick(!root.tapToClick) }
        }

        ToggleRow {
          label: root.t(root.uiLang, "swipe3")
          checked: root.swipe3On
          onClicked: { root.setSwipe3(!root.swipe3On) }
        }

        ToggleRow {
          visible: root.swipe3On
          label: root.t(root.uiLang, "swipeEmpty")
          checked: root.swipeEmptyOn
          onClicked: { root.setSwipeEmpty(!root.swipeEmptyOn) }
        }

        ToggleRow {
          label: root.t(root.uiLang, "middleButtonScreenshotOff")
          checked: root.middleBtnOff
          onClicked: { root.setMiddleBtnOff(!root.middleBtnOff) }
        }

        GroupHeader {
          title: root.t(root.uiLang, "groupScrolling")
          foreground: root.fg
          fontFamily: root.fontFamily
        }

        ToggleRow {
          separator: false
          label: root.t(root.uiLang, "invScroll")
          checked: root.naturalScroll
          onClicked: { root.setNaturalScroll(!root.naturalScroll, false) }
        }

        ToggleRow {
          label: root.t(root.uiLang, "inertia")
          description: "Terminal · " + (root.defaultTerm !== "" ? root.defaultTerm : "?")
          checked: root.inertiaOn
          onClicked: { root.setInertia(!root.inertiaOn) }
        }

        ToggleRow {
          label: root.t(root.uiLang, "inertiaMouse")
          checked: root.inertiaMouseOn
          onClicked: { root.setInertiaMouse(!root.inertiaMouseOn) }
        }

        // Inertia was turned on here but Hyprland runs without it.
        Item {
          width: 1
          height: Style.space(6)
          visible: inertiaMissingBox.visible
        }

        Column {
          id: inertiaMissingBox
          width: parent.width
          spacing: Style.space(6)
          visible: (root.inertiaOn || root.inertiaMouseOn) && root.inertiaHealth === "missing"

          Text {
            width: parent.width
            text: root.t(root.uiLang, "inertiaMissing")
              + (root.inertiaMissingReason !== "" ? " (" + root.inertiaMissingReason + ")" : "")
            textFormat: Text.PlainText
            color: root.fg
            opacity: 0.8
            font.family: root.fontFamily
            font.pixelSize: Style.font.body
            wrapMode: Text.WordWrap
          }

          Button {
            width: parent.width
            leftAlign: true
            fontFamily: root.fontFamily
            iconText: "󰑓"
            text: root.t(root.uiLang, root.inertiaReinstalling ? "inertiaReinstalling" : "inertiaReinstall")
            selected: true
            foreground: root.fg
            onClicked: root.reinstallInertia()
          }
        }

        Item {
          width: 1
          height: Style.space(6)
          visible: root.inertiaOn && (!root.kittyInstalled || root.defaultTerm !== "kitty")
        }

        Button {
          width: parent.width
          visible: root.inertiaOn && !root.kittyInstalled
          leftAlign: true
          fontFamily: root.fontFamily
          iconText: "󰣀"
          text: root.t(root.uiLang, "kittyInstall")
          selected: true
          foreground: root.fg
          onClicked: root.switchToKitty()
        }

        Button {
          width: parent.width
          visible: root.inertiaOn && root.kittyInstalled && root.defaultTerm !== "kitty"
          leftAlign: true
          iconText: "󰆍"
          text: root.t(root.uiLang, "useKitty")
          selected: true
          foreground: root.fg
          onClicked: root.switchToKitty()
        }

        Item { width: 1; height: Style.space(14) }

        // Real input, after Hyprland applied direction, travel and coasting.
        Rectangle {
          width: parent.width
          height: scrollTestContent.implicitHeight + Style.space(24)
          radius: Style.cornerRadius
          color: Qt.alpha(root.fg, 0.035)
          border.color: Qt.alpha(root.fg, 0.16)
          border.width: 1

          Column {
            id: scrollTestContent
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: Style.space(12)
            spacing: Style.space(8)

            Row {
              width: parent.width
              Text {
                width: parent.width - scrollTestNote.implicitWidth
                text: root.t(root.uiLang, "scrollTestTitle")
                color: root.fg
                font.family: root.fontFamily
                font.pixelSize: Style.font.body
                font.bold: true
                elide: Text.ElideRight
              }
              Text {
                id: scrollTestNote
                text: root.t(root.uiLang, "scrollTestNote")
                color: Qt.alpha(root.fg, 0.62)
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                anchors.verticalCenter: parent.verticalCenter
              }
            }

            ScrollTestPad {
              width: parent.width
              foreground: root.fg
              fontFamily: root.fontFamily
            }

            Text {
              width: parent.width
              wrapMode: Text.WordWrap
              text: root.t(root.uiLang, "scrollTestHint")
              color: Qt.alpha(root.fg, 0.62)
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
            }
          }
        }

        Item { width: 1; height: Style.space(14) }

        Text {
          width: parent.width
          visible: !root.devMode && !root.scrollFeelLive
          wrapMode: Text.WordWrap
          text: root.t(root.uiLang, "scrollFeelDevHint")
          color: Qt.alpha(root.fg, 0.72)
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
        }

        // DEV ONLY: touchpad scroll acceleration + coast. Requires a compositor
        // built with the scroll patch; the capability probe decides whether the
        // controls are live or shown disabled. Never emitted to control-panel.lua
        // on a stock Hyprland.
        Rectangle {
          id: scrollFeelCard
          width: parent.width
          visible: root.devMode
          height: visible ? scrollFeelContent.implicitHeight + Style.space(24) : 0
          radius: Style.cornerRadius
          color: Qt.alpha(root.fg, 0.035)
          border.color: Color.urgent
          border.width: 1
          enabled: root.scrollFeelLive
          opacity: root.scrollFeelLive ? 1 : 0.55

          Column {
            id: scrollFeelContent
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: Style.space(12)
            spacing: Style.space(9)

            Row {
              width: parent.width
              spacing: Style.space(8)

              Text {
                text: root.t(root.uiLang, "scrollFeelTitle")
                color: root.fg
                font.family: root.fontFamily
                font.pixelSize: Style.font.body
                font.bold: true
              }

              Rectangle {
                width: devBadgeText.implicitWidth + Style.space(10)
                height: devBadgeText.implicitHeight + Style.space(4)
                radius: 4
                color: Qt.alpha(Color.urgent, 0.18)
                Text {
                  id: devBadgeText
                  anchors.centerIn: parent
                  text: "DEV"
                  color: Color.urgent
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  font.bold: true
                }
              }
            }

            Text {
              width: parent.width
              wrapMode: Text.WordWrap
              text: root.scrollPatchSupported
                ? root.t(root.uiLang, "scrollFeelSupported")
                : root.scrollPluginMode
                  ? root.t(root.uiLang, "scrollFeelPluginSupported")
                  : root.t(root.uiLang, "scrollFeelUnsupported")
              color: root.scrollFeelLive ? root.fg : Color.urgent
              opacity: root.scrollFeelLive ? 0.66 : 1
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
            }

            ToggleRow {
              label: root.t(root.uiLang, "scrollFeelMouseWheel")
              checked: root.scrollPluginMode ? root.inertiaMouseOn : root.mouseScrollFeelEnabled
              enabled: root.mouseScrollPatchSupported || root.scrollPluginMode
              onClicked: {
                if (root.scrollPluginMode) { root.setInertiaMouse(!root.inertiaMouseOn); return }
                root.mouseScrollFeelEnabled = !root.mouseScrollFeelEnabled
                root.applyMouseScrollFeel(false)
              }
            }

            Button {
              width: parent.width
              text: root.t(root.uiLang, "macConfig")
              bordered: true
              foreground: root.fg
              fontFamily: root.fontFamily
              onClicked: root.applyMacOSConfig()
            }

            Text {
              width: parent.width
              wrapMode: Text.WordWrap
              text: root.t(root.uiLang, "macConfigHint")
              color: root.fg
              opacity: 0.66
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
            }

            Grid {
              width: parent.width
              columns: 2
              columnSpacing: Style.space(6)
              rowSpacing: Style.space(6)

              Repeater {
                model: ScrollFeelModel.presetIds()
                Button {
                  required property string modelData
                  width: (scrollFeelContent.width - Style.space(6)) / 2
                  text: root.t(root.uiLang, ScrollFeelModel.presetLabelKey(modelData))
                  selected: (root.scrollPluginMode
                    ? (root.scrollIgnoreMode === "native" ? "native" : ScrollFeelModel.detectPluginPreset(root.scrollDecel))
                    : ScrollFeelModel.detectPreset(root.scrollAccelProfile,
                      root.scrollAccelSpeed, root.scrollAccelMax, root.scrollDecel)) === modelData
                  bordered: true
                  foreground: root.fg
                  fontFamily: root.fontFamily
                  onClicked: root.selectScrollPreset(modelData)
                }
              }
            }

            Text {
              width: parent.width
              visible: !root.scrollPluginMode
              wrapMode: Text.WordWrap
              text: root.t(root.uiLang, ScrollFeelModel.presetDescriptionKey(
                ScrollFeelModel.detectPreset(root.scrollAccelProfile, root.scrollAccelSpeed,
                  root.scrollAccelMax, root.scrollDecel)))
              color: root.fg
              opacity: 0.66
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
            }

            Text {
              width: parent.width
              wrapMode: Text.WordWrap
              text: root.t(root.uiLang, root.scrollPluginMode ? "scrollIgnorePluginLabel" : "scrollIgnoreLabel")
              color: root.fg
              font.family: root.fontFamily
              font.pixelSize: Style.font.body
            }

            Grid {
              width: parent.width
              columns: 3
              columnSpacing: Style.space(6)
              rowSpacing: Style.space(6)

              Repeater {
                model: ScrollFeelModel.ignoreModes
                Button {
                  required property string modelData
                  width: (scrollFeelContent.width - Style.space(12)) / 3
                  text: root.t(root.uiLang, root.scrollPluginMode && modelData !== "off"
                    ? (modelData === "native" ? "scrollIgnorePluginNative" : "scrollIgnorePluginBrowsers")
                    : ScrollFeelModel.ignoreModeLabelKey(modelData))
                  selected: root.scrollIgnoreMode === modelData
                  enabled: root.scrollIgnoreSupported || root.scrollPluginMode
                  bordered: true
                  foreground: root.fg
                  fontFamily: root.fontFamily
                  onClicked: root.updateScrollIgnoreMode(modelData)
                }
              }
            }

            Text {
              width: parent.width
              wrapMode: Text.WordWrap
              text: root.scrollPluginMode
                ? root.t(root.uiLang, "scrollIgnorePluginHint")
                : root.scrollIgnoreSupported
                  ? root.t(root.uiLang, "scrollIgnoreHint")
                  : root.t(root.uiLang, "scrollIgnoreUnsupported")
              color: root.scrollIgnoreSupported || root.scrollPluginMode ? root.fg : Color.urgent
              opacity: root.scrollIgnoreSupported || root.scrollPluginMode ? 0.66 : 1
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
            }

            SliderRow {
              visible: root.scrollAccelProfile > 0 && !root.scrollPluginMode
              label: root.t(root.uiLang, "scrollFeelSpeed")
              note: root.t(root.uiLang, ScrollFeelModel.speedLabel(root.scrollAccelSpeed))
              decimals: 2
              suffix: "×"
              foreground: root.fg
              fontFamily: root.fontFamily
              from: 0.2
              to: 3.0
              stepSize: 0.05
              value: root.scrollAccelSpeed
              onMoved: root.updateScrollFeel(root.scrollAccelProfile, value,
                root.scrollAccelMax, root.scrollDecel, true)
            }

            SliderRow {
              visible: root.scrollAccelProfile > 0 && !root.scrollPluginMode
              label: root.t(root.uiLang, "scrollFeelMax")
              note: root.t(root.uiLang, ScrollFeelModel.maxLabel(root.scrollAccelMax))
              decimals: 2
              suffix: "×"
              foreground: root.fg
              fontFamily: root.fontFamily
              from: 1.0
              to: 10.0
              stepSize: 0.25
              value: root.scrollAccelMax
              onMoved: root.updateScrollFeel(root.scrollAccelProfile,
                root.scrollAccelSpeed, value, root.scrollDecel, true)
            }

            SliderRow {
              label: root.t(root.uiLang, "scrollFeelCoast")
              note: root.scrollDecel === 0 ? root.t(root.uiLang, "scrollFeelCoastOff") : ""
              suffix: "ms"
              foreground: root.fg
              fontFamily: root.fontFamily
              from: 0
              to: 3000
              stepSize: 50
              value: root.scrollDecel
              onMoved: root.updateScrollFeel(root.scrollAccelProfile,
                root.scrollAccelSpeed, root.scrollAccelMax, value, true)
            }
          }
        }

      }

      // ---------- Windows ----------
      Column {
        Layout.fillWidth: true
        visible: root.currentTab === 1
        spacing: 0

        PageHeader {
          title: root.t(root.uiLang, "windows")
          subtitle: root.t(root.uiLang, "windowsSubtitle") + " · " + root.t(root.uiLang, "appliesInstantly")
          foreground: root.fg
          fontFamily: root.fontFamily
        }

        GroupHeader {
          topGap: Style.space(10)
          title: root.t(root.uiLang, "groupLayout")
          foreground: root.fg
          fontFamily: root.fontFamily
        }

        SliderRow {
          separator: false
          label: root.t(root.uiLang, "gapIn")
          suffix: "px"
          from: 0
          to: 40
          stepSize: 1
          value: root.gapsIn
          foreground: root.fg
          fontFamily: root.fontFamily
          onMoved: {
            root.gapsIn = value
            root.applyGaps("gaps_in", value)
          }
        }

        SliderRow {
          label: root.t(root.uiLang, "gapOut")
          suffix: "px"
          from: 0
          to: 40
          stepSize: 1
          value: root.gapsOut
          foreground: root.fg
          fontFamily: root.fontFamily
          onMoved: {
            root.gapsOut = value
            root.applyGaps("gaps_out", value)
          }
        }

        SliderRow {
          label: root.t(root.uiLang, "fontSize")
          suffix: "px"
          from: 9
          to: 26
          stepSize: 1
          value: root.fontBaseSize
          foreground: root.fg
          fontFamily: root.fontFamily
          onMoved: root.applyFontSize(value)
        }

        ToggleRow {
          label: root.t(root.uiLang, "singleWindowSquare")
          description: root.t(root.uiLang, "singleWindowSquareHint")
          checked: root.squareSingleWindowOn
          onClicked: root.setHyprFlag("single-window-aspect-ratio", !root.squareSingleWindowOn)
        }
        ToggleRow {
          label: root.t(root.uiLang, "noGaps")
          checked: root.noGapsOn
          onClicked: root.setHyprFlag("window-no-gaps", !root.noGapsOn)
        }

        GroupHeader {
          title: root.t(root.uiLang, "workspaceSetup")
          foreground: root.fg
          fontFamily: root.fontFamily
        }

        Text {
          width: parent.width
          topPadding: Style.space(8)
          bottomPadding: Style.space(4)
          text: root.omarchyWorkspaces
            ? root.t(root.uiLang, "omarchyWorkspaceBlocks")
              + (WorkspaceModel.omarchySummary(root.displays, root.omarchyBlocks)
                ? "\n" + WorkspaceModel.omarchySummary(root.displays, root.omarchyBlocks) : "")
            : WorkspaceModel.summary(root.displays, root.singleMonitorWorkspaces, root.multiMonitorWorkspaces)
          color: Qt.alpha(root.fg, 0.62)
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          wrapMode: Text.WordWrap
        }

        SliderRow {
          separator: false
          visible: !root.omarchyWorkspaces
          label: root.t(root.uiLang, "oneMonitorWorkspaces")
          from: 1
          to: 10
          stepSize: 1
          value: root.singleMonitorWorkspaces
          foreground: root.fg
          fontFamily: root.fontFamily
          onMoved: root.singleMonitorWorkspaces = Math.round(value)
        }

        SliderRow {
          visible: !root.omarchyWorkspaces
          label: root.t(root.uiLang, "multiMonitorWorkspaces")
          from: 1
          to: 10
          stepSize: 1
          value: root.multiMonitorWorkspaces
          foreground: root.fg
          fontFamily: root.fontFamily
          onMoved: root.multiMonitorWorkspaces = Math.round(value)
        }

        Item { width: 1; height: Style.space(8); visible: !root.omarchyWorkspaces }

        Button {
          visible: !root.omarchyWorkspaces
          width: parent.width
          text: root.t(root.uiLang, "applyWorkspaceLayout")
          selected: true
          foreground: root.fg
          onClicked: root.applyWorkspaceLayout(false)
        }
      }

      // ---------- Devices ----------
      Column {
        Layout.fillWidth: true
        visible: root.currentTab === 4
        spacing: Style.space(8)

        PageHeader {
          title: root.t(root.uiLang, "devices")
          subtitle: root.t(root.uiLang, "devicesSubtitle")
          foreground: root.fg
          fontFamily: root.fontFamily
        }

        GroupHeader {
          topGap: Style.space(4)
          title: root.t(root.uiLang, "apfsTitle")
          foreground: root.fg
          fontFamily: root.fontFamily
        }

        Button {
          width: parent.width
          leftAlign: true
          fontFamily: root.fontFamily
          iconText: root.apfsInstalled ? "󰄬" : "󰏖"
          text: root.apfsInstalled
            ? root.t(root.uiLang, "apfsTitle") + " · ok"
            : root.t(root.uiLang, "apfsInstall")
          selected: !root.apfsInstalled
          foreground: root.fg
          // The driver comes from the AUR: open its page, install it yourself.
          onClicked: if (!root.apfsInstalled) Qt.openUrlExternally("https://aur.archlinux.org/packages/linux-apfs-rw-dkms")
        }

        Text {
          width: parent.width
          visible: root.apfsList.length === 0
          text: root.apfsInstalled ? root.t(root.uiLang, "apfsNone") : root.t(root.uiLang, "apfsMissing")
          color: root.fg
          opacity: 0.5
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          wrapMode: Text.WordWrap
        }

        Repeater {
          model: root.apfsList

          Column {
            required property var modelData
            width: parent.width
            spacing: Style.space(4)

            Row {
              width: parent.width
              spacing: Style.space(6)

              Text {
                width: parent.width - apfsActions.width - parent.spacing
                text: modelData.path + (modelData.label ? "  ·  " + modelData.label : "") + (modelData.size ? "  (" + modelData.size + ")" : "")
                textFormat: Text.PlainText
                color: root.fg
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                elide: Text.ElideRight
                anchors.verticalCenter: parent.verticalCenter
              }

              Row {
                id: apfsActions
                spacing: Style.space(4)
                anchors.verticalCenter: parent.verticalCenter

                Button {
                  visible: !modelData.mountpoint
                  text: root.t(root.uiLang, "apfsAuto")
                  fontSize: Style.font.caption
                  foreground: root.fg
                  onClicked: root.autoMountApfs(modelData.path)
                }

                Button {
                  visible: !!modelData.mountpoint
                  text: root.t(root.uiLang, "unmount")
                  fontSize: Style.font.caption
                  foreground: root.fg
                  onClicked: root.unmountApfs(modelData.path)
                }
              }
            }

            PanelSeparator { foreground: root.fg }
          }
        }

        // udisks' own answer (mounted at …, or why not).
        Text {
          width: parent.width
          visible: root.apfsCommandText !== ""
          text: root.apfsCommandText
          textFormat: Text.PlainText
          color: root.fg
          wrapMode: Text.Wrap
          font.pixelSize: Style.font.caption
          opacity: 0.85
        }
      }

      // ---------- Task Manager (bundled omarchy-task-manager plugin) ----------
      TaskManagerPage {
        id: taskManagerPage
        Layout.fillWidth: true
        visible: root.currentTab === 8
        active: root.opened && root.currentTab === 8
        core: root
      }

      // ---------- OmaBridge (optional, off by default) ----------
      OmaBridgePage {
        id: omabridgePage
        Layout.fillWidth: true
        visible: root.omabridgeOn && root.currentTab === 9
        core: root
      }

      // ---------- Network devices (manual scans only) ----------
      NetworkDevicesPage {
        id: networkDevicesPage
        Layout.fillWidth: true
        visible: root.devMode && root.currentTab === 5
        core: root
      }

      // ---------- Backup (no automatic jobs on load) ----------
      BackupPage {
        id: backupPage
        Layout.fillWidth: true
        visible: root.devMode && root.currentTab === 6
        core: root
      }

      // ---------- Profiles ----------
      ColumnLayout {
        Layout.fillWidth: true
        Layout.fillHeight: true
        visible: root.currentTab === 7
        spacing: Style.space(10)

        PageHeader {
          Layout.fillWidth: true
          title: root.t(root.uiLang, "profiles")
          subtitle: root.t(root.uiLang, "profilesSubtitle")
          foreground: root.fg
          fontFamily: root.fontFamily

          ToggleRow {
            width: Style.space(140)
            separator: false
            topPadding: 0
            bottomPadding: 0
            label: "Dev mode"
            checked: root.devMode
            foreground: Color.urgent
            onClicked: root.setDevMode(!root.devMode)
          }
        }

        ToggleRow {
          Layout.fillWidth: true
          label: root.t(root.uiLang, "omabridgeToggle")
          description: root.t(root.uiLang, "omabridgeToggleDetail")
          checked: root.omabridgeOn
          onClicked: root.setOmabridge(!root.omabridgeOn)
        }

        // Settings apply as they change; storing them in a profile is its
        // own deliberate step, available here instead of on every page.
        RowLayout {
          Layout.fillWidth: true
          Layout.topMargin: Style.space(4)
          spacing: Style.space(12)
          Text {
            Layout.fillWidth: true
            text: root.t(root.uiLang, "profilesSaveHint")
            color: Qt.alpha(root.fg, 0.62)
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            wrapMode: Text.WordWrap
          }
          Button {
            text: root.t(root.uiLang, "profileSave")
            foreground: root.fg
            fontFamily: root.fontFamily
            bordered: true
            enabled: root.activeProfileId !== "default" && root.activeProfileId !== "retina"
            onClicked: root.saveCurrentToActiveProfile()
          }
        }

        // Keep/Revert for pending display changes is also available on the
        // Profiles tab so the user can confirm after applying a profile. The
        // desktop window already shows it in a footer outside the scroller.
        Column {
          width: parent.width
          spacing: Style.space(16)
          visible: root.displayAwaitingConfirmation && !root.externalNavigation
          opacity: visible ? 1 : 0
          Behavior on opacity { NumberAnimation { duration: 180 } }

          Rectangle {
            width: parent.width
            height: Style.space(1)
            color: Color.accent
            opacity: 0.6
          }

          Text {
            width: parent.width
            text: root.t(root.uiLang, "displayConfirmPrompt") + " " + root.displaySecondsRemaining + "s"
            color: root.fg
            font.family: root.fontFamily
            font.pixelSize: Style.font.body
            wrapMode: Text.Wrap
          }

          RowLayout {
            width: parent.width
            spacing: Style.space(8)

            Button {
              Layout.fillWidth: true
              text: root.t(root.uiLang, "keep") + " (" + root.displaySecondsRemaining + "s)"
              foreground: root.fg
              selected: true
              onClicked: root.displayKeep()
            }
            Button {
              Layout.fillWidth: true
              text: root.t(root.uiLang, "revert")
              foreground: root.fg
              bordered: true
              onClicked: root.displayRevert()
            }
          }
        }

        Button {
          width: parent.width
          text: "+ " + root.t(root.uiLang, "profileNew")
          foreground: root.fg
          selected: true
          onClicked: { root.createProfile(""); root.statusMessage = root.t(root.uiLang, "profileNew") }
        }

        Column {
          id: profileColumn
          Layout.fillWidth: true
          spacing: Style.space(8)

          Repeater {
            model: root.profiles

              Rectangle {
                required property var modelData
                width: parent.width
                height: profileCard.height + Style.space(12)
                color: root.activeProfileId === modelData.id ? Style.selectedFillFor(root.fg, Color.accent) : "transparent"
                border.color: root.activeProfileId === modelData.id ? Color.accent : Qt.alpha(root.fg, 0.16)
                border.width: Style.space(1)
                radius: Style.cornerRadius

                Column {
                  id: profileCard
                  width: parent.width - Style.space(16)
                  anchors.centerIn: parent
                  spacing: Style.space(6)

                  RowLayout {
                    width: parent.width
                    spacing: Style.space(8)
                    Text {
                      visible: root.editingProfileId !== modelData.id
                      text: (modelData.builtin ? root.t(root.uiLang, modelData.name) : modelData.name)
                        + (root.activeProfileId === modelData.id ? " · " + root.t(root.uiLang, "current") : "")
                      color: root.fg
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.body
                      font.bold: root.activeProfileId === modelData.id
                      Layout.fillWidth: true
                      verticalAlignment: Text.AlignVCenter
                      MouseArea {
                        anchors.fill: parent
                        enabled: !modelData.builtin
                        onDoubleClicked: root.editingProfileId = modelData.id
                      }
                    }
                    TextField {
                      visible: root.editingProfileId === modelData.id
                      text: modelData.name
                      placeholderText: root.t(root.uiLang, "profilePersonal")
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.body
                      selectByMouse: true
                      Layout.fillWidth: true
                      Keys.onEscapePressed: root.editingProfileId = ""
                      onAccepted: root.renameProfile(modelData.id, text)
                      onActiveFocusChanged: if (visible && activeFocus) selectAll()
                      Component.onCompleted: if (visible) forceActiveFocus()
                    }
                    Text {
                      visible: modelData.builtin
                      text: "Default"
                      color: Qt.darker(root.fg, 1.4)
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                    }
                  }

                  RowLayout {
                    width: parent.width
                    spacing: Style.space(6)
                    Button {
                      Layout.fillWidth: true
                      text: root.t(root.uiLang, "profileApply")
                      foreground: root.fg
                      selected: true
                      onClicked: root.applyProfile(modelData.id)
                    }
                    Button {
                      Layout.fillWidth: true
                      text: root.t(root.uiLang, "profileDuplicate")
                      foreground: root.fg
                      bordered: true
                      onClicked: root.duplicateProfile(modelData.id)
                    }
                  }
                  RowLayout {
                    width: parent.width
                    spacing: Style.space(6)
                    visible: !modelData.builtin
                    // The active profile is saved from the page action above.
                    Button {
                      Layout.fillWidth: true
                      visible: root.activeProfileId !== modelData.id
                      text: root.t(root.uiLang, "profileSave")
                      foreground: root.fg
                      bordered: true
                      onClicked: root.saveCurrentToProfile(modelData.id)
                    }
                    Button {
                      Layout.fillWidth: true
                      text: root.t(root.uiLang, "profileDelete")
                      foreground: root.fg
                      bordered: true
                      onClicked: root.deleteProfile(modelData.id)
                    }
                  }
                }
              }
            }
          }
        }

      // ---------- Displays ----------
      Column {
        Layout.fillWidth: true
        visible: root.currentTab === 2
        spacing: Style.space(10)

        PageHeader {
          title: root.t(root.uiLang, "displays")
          subtitle: root.displays.length + (root.displays.length === 1 ? " " + root.t(root.uiLang, "displayCount") : " " + root.t(root.uiLang, "displaysCount"))
          foreground: root.fg
          fontFamily: root.fontFamily

          // Loading indicator keeps its space, so it never shifts the canvas
          // or the actions when it flashes.
          Text {
            anchors.verticalCenter: parent.verticalCenter
            text: root.t(root.uiLang, "readingDisplays")
            color: Qt.alpha(root.fg, 0.62)
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            opacity: root.displayLoading ? 1 : 0
          }
          Button {
            text: root.t(root.uiLang, "identify")
            foreground: root.fg
            fontFamily: root.fontFamily
            bordered: true
            active: root.identifyAllDisplays
            onClicked: {
              root.identifyAllDisplays = !root.identifyAllDisplays
              if (root.identifyAllDisplays) identifyAllTimer.restart()
            }
          }
          Button {
            text: root.t(root.uiLang, "saveDisplayLayout")
            foreground: root.fg
            fontFamily: root.fontFamily
            bordered: true
            enabled: root.displayValidLayout && !root.displayApplying && !root.displayAwaitingConfirmation
            onClicked: root.displaySave()
          }
        }

        PanelSeparator { foreground: root.fg }

        Text {
          visible: !root.displayLoading && root.displays.length === 0
          width: parent.width
          text: root.t(root.uiLang, "noDisplays")
          color: root.fg
          font.family: root.fontFamily
          font.pixelSize: Style.font.body
          horizontalAlignment: Text.AlignHCenter
        }

        Rectangle {
          id: displayCanvas
          visible: root.displays.length > 0
          width: parent.width
          height: Math.min(240, Math.max(170, root.contentWidth * 0.31))
          radius: Style.cornerRadius
          color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.035)
          border.color: root.displayValidLayout ? Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.18) : Color.urgent
          border.width: 1

          // Commit a drag: convert canvas px to logical coords, keep the layout
          // connected (flush), and auto-apply the new position. Lives on the
          // canvas (a normal child of root) because Repeater delegates cannot
          // reliably reach the `root` id to run processes.
          function commitDrag(idx, px, py) {
            var copy = DisplayModel.clone(root.displays)
            copy[idx].x = Math.round((px - Style.space(16)) / zoom + minX)
            copy[idx].y = Math.round((py - Style.space(16)) / zoom + minY)
            copy = DisplayModel.snapDraggedFlush(copy, idx)
            root.displays = copy
            root.displayApplyChanges()
          }

          property real minX: {
            var v = Infinity; root.displays.forEach(function(d) { if (!d.disabled && !d.mirror) v = Math.min(v, d.x) }); return isFinite(v) ? v : 0
          }
          property real minY: {
            var v = Infinity; root.displays.forEach(function(d) { if (!d.disabled && !d.mirror) v = Math.min(v, d.y) }); return isFinite(v) ? v : 0
          }
          property real maxX: {
            var v = 1; root.displays.forEach(function(d) { var s = DisplayModel.logicalSize(d); if (!d.disabled && !d.mirror) v = Math.max(v, d.x + s.width) }); return v
          }
          property real maxY: {
            var v = 1; root.displays.forEach(function(d) { var s = DisplayModel.logicalSize(d); if (!d.disabled && !d.mirror) v = Math.max(v, d.y + s.height) }); return v
          }
          property real zoom: Math.min((width - Style.space(32)) / Math.max(1, maxX - minX), (height - Style.space(32)) / Math.max(1, maxY - minY))

          Repeater {
            model: root.displays
            Rectangle {
              required property var modelData
              required property int index
              property var logical: DisplayModel.logicalSize(modelData)
              property string assignedColorRole: root.displayColorRole(modelData.name)
              property color assignedColor: assignedColorRole
                ? ThemePalette.resolve(assignedColorRole, root.workspaceThemeColors)
                : root.fg
              visible: !modelData.disabled
              x: Style.space(16) + (modelData.x - displayCanvas.minX) * displayCanvas.zoom
              y: Style.space(16) + (modelData.y - displayCanvas.minY) * displayCanvas.zoom
              width: Math.max(Style.space(70), logical.width * displayCanvas.zoom)
              height: Math.max(Style.space(44), logical.height * displayCanvas.zoom)
              radius: Style.cornerRadius
              color: index === root.displaySelectedIndex
                ? Style.selectedFillFor(root.fg, assignedColor)
                : Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.04)
              border.color: assignedColorRole
                ? assignedColor
                : Qt.rgba(root.fg.r, root.fg.g, root.fg.b, index === root.displaySelectedIndex ? 0.75 : 0.2)
              border.width: index === root.displaySelectedIndex ? 2 : 1
              opacity: modelData.mirror ? 0.65 : 1

              Text {
                anchors.centerIn: parent
                textFormat: Text.PlainText
                text: (index + 1) + "  " + modelData.name + "\n"
                  + (modelData.mirror
                     ? root.t(root.uiLang, "duplicate") + " " + modelData.mirror
                     : logical.width + "×" + logical.height)
                color: root.fg
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                font.bold: true
                horizontalAlignment: Text.AlignHCenter
              }
              MouseArea {
                anchors.fill: parent
                enabled: !root.displayAwaitingConfirmation
                drag.target: parent
                drag.axis: Drag.XAndYAxis
                cursorShape: root.displayAwaitingConfirmation ? Qt.ArrowCursor : Qt.SizeAllCursor
                onPressed: {
                  if (root.displayAwaitingConfirmation) return
                  root.displayDragging = true
                  root.displaySelectedIndex = index
                }
                onReleased: {
                  root.displayDragging = false
                  if (!root.displayAwaitingConfirmation) displayCanvas.commitDrag(index, parent.x, parent.y)
                }
              }
            }
          }
        }

        Text {
          visible: !root.displayValidLayout
          text: root.displayActiveCount === 0 ? root.t(root.uiLang, "displayAtLeastOne") : root.t(root.uiLang, "displayNoOverlap")
          color: Color.urgent
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
        }

        PanelSeparator { visible: root.displays.length > 0; foreground: root.fg }

        Flow {
          visible: root.displays.length > 0
          width: parent.width
          spacing: Style.space(8)
          Repeater {
            model: root.displays
            Button {
              required property var modelData
              required property int index
              text: (index + 1) + " · " + modelData.name
              foreground: root.fg
              fontFamily: root.fontFamily
              bordered: true
              enabled: !root.displayAwaitingConfirmation
              active: index === root.displaySelectedIndex
              onClicked: { if (!root.displayAwaitingConfirmation) root.displaySelectedIndex = index }
            }
          }
        }

        Column {
          visible: root.displaySelected !== null
          width: parent.width
          spacing: Style.space(6)

          GroupHeader {
            topGap: Style.space(8)
            title: root.t(root.uiLang, "workspaceMonitorColor")
            note: root.displaySelected ? root.displaySelected.name : ""
            foreground: root.fg
            fontFamily: root.fontFamily
          }

          Flow {
            width: parent.width
            spacing: Style.space(8)
            Repeater {
              model: ThemePalette.roles
              Rectangle {
                required property var modelData
                width: Style.space(24)
                height: Style.space(24)
                radius: width / 2
                color: ThemePalette.resolve(modelData, root.workspaceThemeColors)
                border.color: root.displaySelected && root.displayColorRole(root.displaySelected.name) === modelData ? root.fg : "transparent"
                border.width: root.displaySelected && root.displayColorRole(root.displaySelected.name) === modelData ? Style.space(2) : 0

                Text {
                  anchors.centerIn: parent
                  text: root.displaySelected && root.displayColorRole(root.displaySelected.name) === parent.modelData ? "✓" : ""
                  color: "#101014"
                  font.family: root.fontFamily
                  font.bold: true
                }
                MouseArea {
                  anchors.fill: parent
                  cursorShape: Qt.PointingHandCursor
                  onClicked: if (root.displaySelected) root.setDisplayColor(root.displaySelected.name, parent.modelData)
                }
              }
            }
          }
          Text {
            width: parent.width
            text: root.t(root.uiLang, "workspaceMonitorColorHint")
            color: Qt.darker(root.fg, 1.35)
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            wrapMode: Text.Wrap
          }

          GroupHeader {
            topGap: Style.space(12)
            title: root.t(root.uiLang, "workspaceIndicatorMode")
            foreground: root.fg
            fontFamily: root.fontFamily
          }

          RowLayout {
            width: parent.width
            spacing: Style.space(16)

            Flow {
              Layout.fillWidth: true
              spacing: Style.space(8)
              Repeater {
                model: ["square", "rounded", "circle", "none"]
                Button {
                  required property string modelData
                  text: root.t(root.uiLang, root.indicatorModeKey(modelData))
                  foreground: root.fg
                  bordered: true
                  selected: root.workspaceIndicatorMode === modelData
                  onClicked: root.setWorkspaceIndicatorMode(modelData)
                }
              }
            }

            SliderRow {
              Layout.preferredWidth: Style.space(220)
              separator: false
              label: root.t(root.uiLang, "workspaceIndicatorPadding")
              suffix: "px"
              from: 0
              to: 4
              stepSize: 1
              value: root.workspaceIndicatorPadding
              foreground: root.fg
              fontFamily: root.fontFamily
              onMoved: root.setWorkspaceIndicatorPadding(value)
            }
          }

          GroupHeader {
            topGap: Style.space(12)
            title: root.t(root.uiLang, "workspaceNumerals")
            foreground: root.fg
            fontFamily: root.fontFamily
          }

          Flow {
            width: parent.width
            spacing: Style.space(8)
            Repeater {
              model: WorkspaceModel.numeralStyles
              Button {
                required property string modelData
                text: WorkspaceModel.numeralPreview(modelData)
                foreground: root.fg
                bordered: true
                selected: root.workspaceNumeralStyle === modelData
                onClicked: root.setWorkspaceNumeralStyle(modelData)
              }
            }
          }
        }

        SliderRow {
          visible: root.displaySelected !== null && root.displayBrightness >= 0
          width: parent.width
          label: root.t(root.uiLang, "displayBrightness")
          note: root.displaySelected ? root.displaySelected.name : ""
          suffix: "%"
          from: 0
          to: 100
          stepSize: 1
          value: Math.max(0, root.displayBrightness)
          foreground: root.fg
          fontFamily: root.fontFamily
          onMoved: root.setDisplayBrightness(value)
        }

        GridLayout {
          visible: root.displaySelected !== null
          width: parent.width
          columns: 3
          columnSpacing: Style.space(10)
          rowSpacing: Style.space(10)

          Dropdown {
            Layout.fillWidth: true
            label: options.length === 1 ? root.t(root.uiLang, "resolution") + " · " + root.t(root.uiLang, "native") : root.t(root.uiLang, "resolution")
            foreground: root.fg; fontFamily: root.fontFamily
            options: root.displaySelected ? DisplayModel.resolutionOptions(root.displaySelected.modes) : []
            value: root.displaySelected ? DisplayModel.resolution(root.displaySelected.mode) : ""
            opacity: options.length > 1 ? 1 : 0.72
            enabled: !root.displayAwaitingConfirmation
            onChanged: function(value) { if (!root.displayAwaitingConfirmation) root.displaySetResolution(value) }
          }
          Dropdown {
            Layout.fillWidth: true
            label: root.t(root.uiLang, "refreshRate")
            foreground: root.fg; fontFamily: root.fontFamily
            options: root.displaySelected ? DisplayModel.refreshOptions(root.displaySelected.modes, DisplayModel.resolution(root.displaySelected.mode)) : []
            value: root.displaySelected ? DisplayModel.refresh(root.displaySelected.mode) : ""
            enabled: !root.displayAwaitingConfirmation
            onChanged: function(value) { if (!root.displayAwaitingConfirmation) root.displaySetRefresh(value) }
          }
          Dropdown {
            Layout.fillWidth: true
            label: root.t(root.uiLang, "orientation")
            foreground: root.fg; fontFamily: root.fontFamily
            options: [{value:"0",label:root.t(root.uiLang, "landscape")},{value:"1",label:root.t(root.uiLang, "portrait")},{value:"2",label:root.t(root.uiLang, "landscapeFlipped")},{value:"3",label:root.t(root.uiLang, "portraitFlipped")}]
            value: root.displaySelected ? String(root.displaySelected.transform) : "0"
            enabled: !root.displayAwaitingConfirmation
            onChanged: function(value) {
              if (!root.displayAwaitingConfirmation && root.displaySelected && Number(root.displaySelected.transform) !== Number(value)) {
                root.displayUpdate("transform", Number(value))
                root.displayApplyChanges()
              }
            }
          }
        }

        // Scale presets + effective logical resolution (and optional
        // intermediate scales via Hyprland's debug:disable_scale_checks).
        Column {
          visible: root.displaySelected !== null
          width: parent.width
          spacing: Style.space(6)

          Row {
            width: parent.width
            spacing: Style.space(8)
            Text {
              id: scaleLabel
              textFormat: Text.PlainText
              text: root.t(root.uiLang, "scale")
              color: Qt.darker(root.fg, 1.4)
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
              font.bold: true
              anchors.verticalCenter: parent.verticalCenter
            }
            Item { width: 1; height: 1; visible: false }
            Text {
              width: parent.width - scaleLabel.width - parent.spacing
              horizontalAlignment: Text.AlignRight
              textFormat: Text.PlainText
              text: {
                if (!root.displaySelected) return "100%"
                var pct = Math.round(Number(root.displaySelected.scale || 1) * 100) + "%"
                var sz = DisplayModel.logicalSize(root.displaySelected)
                return sz.width > 0 && sz.height > 0 ? pct + " · " + sz.width + "×" + sz.height : pct
              }
              color: root.fg
              font.family: root.fontFamily
              font.pixelSize: Style.font.body
              font.bold: true
              anchors.verticalCenter: parent.verticalCenter
            }
          }

          // Scale buttons from DisplayModel.validScales. Without intermediate
          // scales, only exact integer-divisor scales are offered; enabling
          // intermediate scales unlocks 125%, 150%, 175%, etc. on any panel.
          Flow {
            width: parent.width
            spacing: Style.space(6)
            Repeater {
              model: root.displaySelected ? DisplayModel.validScales(root.displaySelected.mode, root.intermediateScales) : []
              delegate: Button {
                required property var modelData
                text: Math.round(modelData * 100) + "%"
                tooltipText: {
                  if (!root.displaySelected) return ""
                  var sz = DisplayModel.logicalSizeForScale(root.displaySelected.mode, modelData, root.displaySelected.transform)
                  if (!sz.width || !sz.height) return ""
                  var exact = DisplayModel.isExactScale(root.displaySelected.mode, modelData)
                  return sz.width + "×" + sz.height + (exact ? " · " + root.t(root.uiLang, "scaleExact") : "")
                }
                selected: root.displaySelected && Math.abs(Number(root.displaySelected.scale) - modelData) < 0.005
                foreground: root.fg; fontFamily: root.fontFamily; bordered: true
                enabled: !root.displayAwaitingConfirmation
                onClicked: {
                  if (root.displayAwaitingConfirmation) return
                  root.displayUpdate("scale", modelData)
                  root.displayApplyChanges()
                }
              }
            }
          }

          ToggleRow {
            separator: false
            topPadding: Style.space(6)
            bottomPadding: Style.space(4)
            label: root.t(root.uiLang, "intermediateScales")
            description: root.t(root.uiLang, "intermediateScalesHint")
            checked: root.intermediateScales
            enabled: !root.displayAwaitingConfirmation
            foreground: root.fg
            accent: Color.accent
            fontFamily: root.fontFamily
            onClicked: root.setIntermediateScales(!root.intermediateScales)
          }
        }

        // Color & HDR section: per-monitor HDR on capable displays, wide-gamut
        // Display P3 / EDID / 10-bit controls on panels without kernel HDR.
        Column {
          visible: root.displaySelected !== null && !root.displaySelected.disabled && !root.displaySelected.mirror
          width: parent.width
          spacing: Style.space(8)

          PanelSeparator { foreground: root.fg }

          RowLayout {
            width: parent.width
            spacing: Style.space(8)
            Text {
              Layout.fillWidth: true
              textFormat: Text.PlainText
              text: root.t(root.uiLang, "displayColorSection")
              color: Qt.darker(root.fg, 1.4)
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
              font.bold: true
            }
            Text {
              textFormat: Text.PlainText
              text: {
                if (!root.displaySelected || !root.displaySelected.color) return ""
                var p = root.displaySelected.color.preset || root.displaySelectedCm()
                var f = root.displaySelected.color.format || ""
                var bd = root.displaySelected.color.bitdepth || root.displaySelectedBitdepth()
                return f ? p + " · " + f + " (" + bd + "-bit)" : p + " (" + bd + "-bit)"
              }
              color: Qt.alpha(root.fg, 0.72)
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
            }
            Button {
              visible: root.displaySelected !== null && DisplayModel.isColorManaged(root.displaySelected)
              text: root.t(root.uiLang, "colorResetDefault")
              foreground: root.fg
              fontFamily: root.fontFamily
              bordered: true
              enabled: !root.displayAwaitingConfirmation
              onClicked: root.displayResetColor()
            }
          }

          ToggleRow {
            visible: root.displaySelectedCanHdr()
            separator: false
            topPadding: Style.space(2)
            bottomPadding: Style.space(4)
            label: root.t(root.uiLang, "hdrToggle")
            description: root.t(root.uiLang, "hdrToggleHint")
            checked: root.displaySelectedHdrOn()
            enabled: !root.displayAwaitingConfirmation
            foreground: root.fg
            accent: Color.accent
            fontFamily: root.fontFamily
            onClicked: root.displaySetHdr(!root.displaySelectedHdrOn(), false)
          }

          Text {
            visible: !root.displaySelectedCanHdr()
            width: parent.width
            textFormat: Text.PlainText
            text: !root.displaySelectedCapsKnown()
              ? root.t(root.uiLang, "hdrNotReported")
              : (root.displaySelectedIsInternal() && root.displaySelected && root.displaySelected.caps && root.displaySelected.caps.chroma
                 ? root.t(root.uiLang, "hdrInternalAppleNote")
                 : root.t(root.uiLang, "hdrUnsupported"))
            color: Qt.alpha(root.fg, 0.68)
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            wrapMode: Text.WordWrap
          }

          GridLayout {
            visible: root.displaySelectedHdrOn()
            width: parent.width
            columns: (root.devMode || root.displaySelectedCm() === "hdredid") ? 2 : 1
            columnSpacing: Style.space(10)
            rowSpacing: Style.space(8)

            Dropdown {
              visible: root.devMode || root.displaySelectedCm() === "hdredid"
              Layout.fillWidth: true
              label: root.t(root.uiLang, "hdrMode")
              foreground: root.fg; fontFamily: root.fontFamily
              options: [
                { value: "hdr", label: root.t(root.uiLang, "hdrModeStandard") },
                { value: "hdredid", label: root.t(root.uiLang, "hdrModeEdid") }
              ]
              value: root.displaySelectedCm() === "hdredid" ? "hdredid" : "hdr"
              enabled: !root.displayAwaitingConfirmation
              onChanged: function(v) { if (!root.displayAwaitingConfirmation) root.displaySetColorProfile(v) }
            }

            Dropdown {
              Layout.fillWidth: true
              label: root.t(root.uiLang, "sdrToneCurve")
              foreground: root.fg; fontFamily: root.fontFamily
              options: [
                { value: "gamma22", label: root.t(root.uiLang, "sdrEotfGamma22") },
                { value: "default", label: root.t(root.uiLang, "sdrEotfDefault") },
                { value: "srgb", label: root.t(root.uiLang, "sdrEotfSrgb") }
              ]
              value: root.displaySelectedSdrEotf()
              enabled: !root.displayAwaitingConfirmation
              onChanged: function(v) { if (!root.displayAwaitingConfirmation) root.displaySetSdrEotf(v) }
            }
          }

          SliderRow {
            visible: root.displaySelectedHdrOn()
            separator: false
            label: root.t(root.uiLang, "sdrWhiteLevel")
            from: 80
            to: 400
            stepSize: 10
            decimals: 0
            value: root.displaySelectedSdrMaxLuminance()
            foreground: root.fg
            fontFamily: root.fontFamily
            enabled: !root.displayAwaitingConfirmation
            onMoved: root.displayStageSdr("sdrMaxLuminance", value)
          }

          SliderRow {
            visible: root.displaySelectedHdrOn() && (root.devMode || Math.abs(root.displaySelectedSdrBrightness() - 1.0) > 0.01)
            separator: false
            label: root.t(root.uiLang, "sdrBrightness")
            from: 0.5
            to: 2.0
            stepSize: 0.05
            decimals: 2
            value: root.displaySelectedSdrBrightness()
            foreground: root.fg
            fontFamily: root.fontFamily
            enabled: !root.displayAwaitingConfirmation
            onMoved: root.displayStageSdr("sdrBrightness", value)
          }

          SliderRow {
            visible: root.displaySelectedHdrOn()
            separator: false
            label: root.t(root.uiLang, "sdrSaturation")
            from: 0.5
            to: 1.5
            stepSize: 0.05
            decimals: 2
            value: root.displaySelectedSdrSaturation()
            foreground: root.fg
            fontFamily: root.fontFamily
            enabled: !root.displayAwaitingConfirmation
            onMoved: root.displayStageSdr("sdrSaturation", value)
          }

          Text {
            visible: root.displaySelectedHdrOn() && root.displaySelected && root.displaySelected.color && Number(root.displaySelected.color.bitdepth) < 10
            width: parent.width
            textFormat: Text.PlainText
            text: root.t(root.uiLang, "hdrBitdepthFallback")
            color: Color.urgent
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            wrapMode: Text.WordWrap
          }

          Rectangle {
            visible: root.appleHdrFixStatus === "pending_reboot"
              || (root.appleHdrFixStatus === "needed" && !root.displaySelectedIsInternal())
              || (root.appleHdrFixStatus === "active" && root.devMode && !root.displaySelectedIsInternal())
            width: parent.width
            height: appleHdrFixCol.implicitHeight + Style.space(16)
            color: Qt.alpha(root.fg, 0.06)
            border.color: root.appleHdrFixStatus === "needed" ? Qt.alpha(Color.accent, 0.45) : Qt.alpha(root.fg, 0.16)
            border.width: 1
            radius: Style.cornerRadius > 0 ? Style.cornerRadius : 4

            Column {
              id: appleHdrFixCol
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              anchors.margins: Style.space(10)
              spacing: Style.space(6)

              RowLayout {
                width: parent.width
                spacing: Style.space(8)
                Text {
                  Layout.fillWidth: true
                  textFormat: Text.PlainText
                  text: root.t(root.uiLang, "appleHdrFixTitle")
                  color: root.fg
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  font.bold: true
                }
                Button {
                  visible: root.appleHdrFixStatus === "needed" || (root.appleHdrFixStatus === "active" && root.devMode)
                  text: root.appleHdrFixCopied ? root.t(root.uiLang, "appleHdrFixCopied") : root.t(root.uiLang, "appleHdrFixCopy")
                  foreground: root.fg
                  fontFamily: root.fontFamily
                  bordered: true
                  selected: root.appleHdrFixStatus === "needed"
                  onClicked: {
                    root.copyToClipboard(root.appleHdrFixCommand)
                    root.appleHdrFixCopied = true
                    appleHdrFixCopiedTimer.restart()
                  }
                }
              }

              Text {
                width: parent.width
                textFormat: Text.PlainText
                text: root.appleHdrFixStatus === "pending_reboot"
                  ? root.t(root.uiLang, "appleHdrFixPendingReboot")
                  : (root.appleHdrFixStatus === "active"
                     ? root.t(root.uiLang, "appleHdrFixActive")
                     : root.t(root.uiLang, "appleHdrFixNeeded"))
                color: Qt.alpha(root.fg, 0.8)
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                wrapMode: Text.WordWrap
              }

              Text {
                visible: root.appleHdrFixStatus === "needed" || (root.appleHdrFixStatus === "active" && root.devMode)
                width: parent.width
                textFormat: Text.PlainText
                text: root.appleHdrFixCommand
                color: Qt.alpha(root.fg, 0.72)
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                wrapMode: Text.WrapAnywhere
              }
            }
          }

          GridLayout {
            visible: !root.displaySelectedHdrOn()
            width: parent.width
            columns: 2
            columnSpacing: Style.space(10)
            rowSpacing: Style.space(8)

            Dropdown {
              Layout.fillWidth: true
              label: root.t(root.uiLang, "colorProfile")
              foreground: root.fg; fontFamily: root.fontFamily
              options: root.displaySelectedIsInternal()
                ? [
                    { value: "edid", label: root.t(root.uiLang, "colorProfileNative") },
                    { value: "dp3", label: root.t(root.uiLang, "colorProfileP3") },
                    { value: "srgb", label: root.t(root.uiLang, "colorProfileSrgb") },
                    { value: "auto", label: root.t(root.uiLang, "colorProfileAuto") }
                  ]
                : [
                    { value: "auto", label: root.t(root.uiLang, "colorProfileAuto") },
                    { value: "edid", label: root.t(root.uiLang, "colorProfileNative") },
                    { value: "dp3", label: root.t(root.uiLang, "colorProfileP3") },
                    { value: "srgb", label: root.t(root.uiLang, "colorProfileSrgb") },
                    { value: "dcip3", label: root.t(root.uiLang, "colorProfileDciP3") },
                    { value: "adobe", label: root.t(root.uiLang, "colorProfileAdobe") },
                    { value: "wide", label: root.t(root.uiLang, "colorProfileWide") }
                  ]
              value: root.displaySelectedCm()
              enabled: !root.displayAwaitingConfirmation
              onChanged: function(v) { if (!root.displayAwaitingConfirmation) root.displaySetColorProfile(v) }
            }

            Dropdown {
              Layout.fillWidth: true
              label: root.t(root.uiLang, "colorDepth")
              foreground: root.fg; fontFamily: root.fontFamily
              options: [
                { value: "8", label: root.t(root.uiLang, "colorDepth8") },
                { value: "10", label: root.t(root.uiLang, "colorDepth10") }
              ]
              value: String(root.displaySelectedBitdepth())
              enabled: !root.displayAwaitingConfirmation && root.displaySelectedCm() !== "wide"
              onChanged: function(v) { if (!root.displayAwaitingConfirmation) root.displaySetBitdepth(Number(v)) }
            }
          }

          ToggleRow {
            visible: root.devMode && !root.displaySelectedCanHdr() && !root.displaySelectedIsInternal()
            separator: false
            topPadding: Style.space(2)
            bottomPadding: Style.space(2)
            label: root.t(root.uiLang, "forceHdr")
            description: root.t(root.uiLang, "forceHdrHint")
            foreground: Color.urgent
            checked: root.displaySelectedHdrOn() && root.displaySelected && Number(root.displaySelected.supportsHdr) === 1
            enabled: !root.displayAwaitingConfirmation
            fontFamily: root.fontFamily
            onClicked: root.displaySetHdr(!(root.displaySelectedHdrOn() && root.displaySelected && Number(root.displaySelected.supportsHdr) === 1), true)
          }
        }

        RowLayout {
          visible: root.displaySelected !== null
          width: parent.width
          spacing: Style.space(10)
          Dropdown {
            Layout.fillWidth: true
            label: root.t(root.uiLang, "multiDisplay")
            foreground: root.fg; fontFamily: root.fontFamily
            options: [{value:"",label:root.t(root.uiLang, "extendDesktop")}].concat(root.displays.filter(function(d){return root.displaySelected && d.name !== root.displaySelected.name && !d.disabled}).map(function(d){return {value:d.name,label:root.t(root.uiLang, "duplicate") + " " + d.name}}))
            value: root.displaySelected ? root.displaySelected.mirror : ""
            enabled: !root.displayAwaitingConfirmation
            onChanged: function(value) {
              if (!root.displayAwaitingConfirmation && root.displaySelected && String(root.displaySelected.mirror || "") !== String(value || "")) {
                root.displayUpdate("mirror", value)
                root.displayApplyChanges()
              }
            }
          }
          Button {
            Layout.alignment: Qt.AlignBottom
            text: root.displaySelected && root.displaySelected.disabled ? root.t(root.uiLang, "connectDisplay") : root.t(root.uiLang, "disconnectDisplay")
            foreground: root.fg; fontFamily: root.fontFamily; bordered: true
            enabled: root.displaySelected && (root.displaySelected.disabled || root.displayActiveCount > 1) && !root.displayAwaitingConfirmation
            onClicked: { if (!root.displayAwaitingConfirmation) root.displayToggleEnabled() }
          }
        }

        PanelSeparator { foreground: root.fg }

        // Bottom region of the Displays tab. When a preview is armed, the
        // in-panel Keep/Revert confirmation replaces the refresh/apply bar so
        // the user can decide when they reopen the panel. The preview snapshot
        // persists on disk, so the dialog reappears after shell restart too.
        Item {
          id: actionHost
          width: parent.width
          // Grow to fit the active child; collapse the other to 0.
          height: root.displayAwaitingConfirmation ? confirmRow.height : barRow.height
          Behavior on height { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
          clip: true

          // ----- Refresh / Apply bar -----
          RowLayout {
            id: barRow
            width: parent.width
            spacing: Style.space(10)
            opacity: root.displayAwaitingConfirmation ? 0 : 1
            Behavior on opacity { NumberAnimation { duration: 160 } }
            Text {
              Layout.fillWidth: true
              Layout.alignment: Qt.AlignVCenter
              text: root.displayStatusMessage || root.t(root.uiLang, "displayPreviewHint")
              color: Qt.darker(root.fg, 1.25)
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
              wrapMode: Text.WordWrap
            }
            Button {
              Layout.alignment: Qt.AlignVCenter
              text: root.t(root.uiLang, "refresh")
              foreground: root.fg; fontFamily: root.fontFamily; bordered: true
              enabled: !root.displayAwaitingConfirmation
              onClicked: root.displayRefresh()
            }
            Button {
              Layout.alignment: Qt.AlignVCenter
              text: root.displayApplying ? root.t(root.uiLang, "applying") : root.t(root.uiLang, "apply")
              foreground: root.fg; fontFamily: root.fontFamily; bordered: true
              enabled: root.displayValidLayout && !root.displayApplying && !root.displayAwaitingConfirmation
              onClicked: root.displayApplyChanges()
            }
          }

          // ----- In-panel Keep/Revert confirmation (large, visible) -----
          Rectangle {
            id: confirmCardBg
            anchors.fill: confirmRow
            color: Color.popups.background
            border.color: Color.accent
            border.width: Style.space(2)
            radius: Style.cornerRadius * 2
            opacity: confirmRow.opacity
            visible: confirmRow.visible
            z: -1
          }

          Column {
            id: confirmRow
            width: parent.width
            spacing: Style.space(16)
            opacity: root.displayAwaitingConfirmation ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: 160 } }
            visible: root.displayAwaitingConfirmation

            Text {
              width: parent.width
              text: root.t(root.uiLang, "keepChangesPrompt")
              color: Color.accent
              font.family: root.fontFamily
              font.pixelSize: Style.font.subtitle
              font.bold: true
              wrapMode: Text.WordWrap
            }

            RowLayout {
              width: parent.width
              spacing: Style.space(16)
              Text {
                text: root.displaySecondsRemaining + "s"
                color: Color.accent
                font.family: root.fontFamily
                font.pixelSize: Style.font.title
                font.bold: true
                Layout.alignment: Qt.AlignVCenter
              }
              Item { Layout.fillWidth: true; height: 1 }
              Button {
                text: displayRevertProc.running ? root.t(root.uiLang, "reverting") : root.t(root.uiLang, "revert")
                foreground: root.fg; fontFamily: root.fontFamily; bordered: true
                onClicked: root.displayRevert()
              }
              Button {
                text: displayConfirmProc.running ? root.t(root.uiLang, "keeping") : root.t(root.uiLang, "keepChanges")
                foreground: root.fg; fontFamily: root.fontFamily; bordered: true
                onClicked: root.displayKeep()
              }
            }

            Text {
              width: parent.width
              visible: root.displaySecondsRemaining <= 5
              text: root.t(root.uiLang, "displayRevertHint")
              color: Qt.darker(Color.foreground, 1.4)
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
              wrapMode: Text.WordWrap
            }
          }
        }
      }

      // ---------- Animation / interface (Windows page, continued) ----------
      Column {
        Layout.fillWidth: true
        visible: root.currentTab === 1
        spacing: 0

        GroupHeader {
          title: root.t(root.uiLang, "groupInterface")
          foreground: root.fg
          fontFamily: root.fontFamily
        }

        ToggleRow {
          separator: false
          label: root.t(root.uiLang, "sysAnims")
          checked: root.animationsEnabled
          onClicked: { root.applyAnimations(!root.animationsEnabled) }
        }
        ToggleRow {
          label: root.t(root.uiLang, "wsSlide")
          checked: root.wsAnimationOn
          onClicked: { root.animSet(!root.wsAnimationOn) }
        }
        ToggleRow {
          label: root.t(root.uiLang, "nightLight")
          checked: root.nightLightOn
          onClicked: { root.nightLightOn = !root.nightLightOn; root.run("omarchy-toggle-nightlight") }
        }
        ToggleRow {
          label: root.t(root.uiLang, "screenshotShortcut")
          checked: root.screenshotShortcutOn
          onClicked: { root.setScreenshotShortcut(!root.screenshotShortcutOn) }
        }

        GroupHeader {
          visible: root.devMode
          title: root.t(root.uiLang, "groupDev")
          accent: Color.urgent
          foreground: root.fg
          fontFamily: root.fontFamily
        }

        ToggleRow {
          separator: false
          label: root.t(root.uiLang, "browserCloseTab")
          visible: root.devMode
          foreground: Color.urgent
          checked: root.browserCloseTabOn
          onClicked: { root.setBrowserCloseTab(!root.browserCloseTabOn) }
        }
        ToggleRow {
          label: root.t(root.uiLang, "browserRefresh")
          visible: root.devMode
          foreground: Color.urgent
          checked: root.browserRefreshOn
          onClicked: { root.setBrowserRefresh(!root.browserRefreshOn) }
        }
        PanelSeparator { foreground: root.fg }

        Text {
          width: parent.width
          text: root.t(root.uiLang, "tooltipAppearance")
          color: root.fg
          font.family: root.fontFamily
          font.pixelSize: Style.font.body
          font.bold: true
        }
        Text {
          width: parent.width
          visible: root.tooltipLoaded && !root.tooltipAvailable
          text: root.t(root.uiLang, "tooltipUnavailable")
          color: Color.urgent
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          wrapMode: Text.WordWrap
        }
        Text {
          width: parent.width
          visible: root.tooltipError !== ""
          text: root.t(root.uiLang, root.tooltipError)
          color: Color.urgent
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          wrapMode: Text.WordWrap
        }
        Text {
          text: root.t(root.uiLang, "tooltipShape")
          color: root.fg
          font.family: root.fontFamily
          font.pixelSize: Style.font.body
        }
        RowLayout {
          width: parent.width
          spacing: Style.space(6)
          Repeater {
            model: ["theme", "square", "rounded"]
            Button {
              required property string modelData
              Layout.fillWidth: true
              text: root.t(root.uiLang, "tooltipShape" + modelData.charAt(0).toUpperCase() + modelData.slice(1))
              selected: root.tooltipShape === modelData
              bordered: true
              foreground: root.fg
              fontFamily: root.fontFamily
              enabled: root.tooltipAvailable && root.tooltipLoaded && !root.tooltipBusy
              onClicked: root.setTooltip("shape", modelData)
            }
          }
        }
        Text {
          text: root.t(root.uiLang, "tooltipBorder")
          color: root.fg
          font.family: root.fontFamily
          font.pixelSize: Style.font.body
        }
        RowLayout {
          width: parent.width
          spacing: Style.space(6)
          Repeater {
            model: ["theme", "transparent", "custom"]
            Button {
              required property string modelData
              Layout.fillWidth: true
              text: root.t(root.uiLang, "tooltipBorder" + modelData.charAt(0).toUpperCase() + modelData.slice(1))
              selected: root.tooltipBorderMode === modelData
              bordered: true
              foreground: root.fg
              fontFamily: root.fontFamily
              enabled: root.tooltipAvailable && root.tooltipLoaded && !root.tooltipBusy
              onClicked: root.setTooltip("borderMode", modelData)
            }
          }
        }
        RowLayout {
          width: parent.width
          visible: root.tooltipBorderMode === "custom" && root.tooltipAvailable
          spacing: Style.space(8)
          Rectangle {
            Layout.preferredWidth: Style.space(28)
            Layout.preferredHeight: Style.space(28)
            radius: Style.cornerRadius
            color: root.tooltipBorderColor
            border.color: root.fg
            border.width: 1
            Accessible.name: root.t(root.uiLang, "tooltipBorderColor") + ": " + root.tooltipBorderColor
          }
          TextField {
            id: tooltipColorInput
            Layout.fillWidth: true
            text: root.tooltipBorderColor
            placeholderText: "#RRGGBB"
            font.family: root.fontFamily
            font.pixelSize: Style.font.body
            color: root.fg
            selectByMouse: true
            maximumLength: 7
            enabled: !root.tooltipBusy
            Accessible.name: root.t(root.uiLang, "tooltipBorderColor")
            onAccepted: root.setTooltip("borderColor", text)
          }
          Button {
            text: root.t(root.uiLang, "tooltipDefine")
            selected: true
            foreground: root.fg
            fontFamily: root.fontFamily
            enabled: root.tooltipLoaded && !root.tooltipBusy
            onClicked: root.setTooltip("borderColor", tooltipColorInput.text)
          }
        }
        Text {
          width: parent.width
          text: root.t(root.uiLang, "tooltipThemeHint")
          color: root.fg
          opacity: 0.7
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          wrapMode: Text.WordWrap
        }

      }

      Text {
        width: parent.width
        visible: statusMessage !== ""
        text: statusMessage
        color: root.fg
        opacity: 0.55
        font.family: root.fontFamily
        font.pixelSize: Style.font.caption
        elide: Text.ElideRight
      }
    }
  }

  // Physical-monitor highlight for the Displays tab. Draws an accent border
  // (and, in identify-all mode, a big index) on real monitors so the user can
  // match each canvas tile to the physical display.
  DisplayIdentifyOverlay {
    id: displayIdentify
    displays: root.displays
    selectedName: root.opened && root.currentTab === 2 && root.displaySelected ? root.displaySelected.name : ""
    identifyAll: root.opened && root.currentTab === 2 && root.identifyAllDisplays
    dragActive: root.displayDragging
    // Per-monitor color chosen in the Displays tab; accent when unset.
    colorFor: function(name) {
      var role = root.displayColorRole(name)
      return role ? ThemePalette.resolve(role, root.workspaceThemeColors) : ""
    }
  }

  // Flush debounced user mutations and stop pure UI-refresh timers so the
  // standalone desktop shell can exit cleanly when closed without dropping
  // recent edits or pinning RAM/GPU memory in the background.
  function prepareForExit() {
    applyOnLoadTimer.stop()
    syncTimer.stop()
    slowSyncTimer.stop()
    applySettleTimer.stop()
    displayLiveSyncTimer.stop()
    appleHdrFixCopiedTimer.stop()
    identifyAllTimer.stop()
    localeHelperPoller.stop()
    root.identifyAllDisplays = false

    if (pointerFeelLiveTimer.running) {
      pointerFeelLiveTimer.stop()
      root.applyPointerFeelLive()
    }
    if (pointerFeelSaveTimer.running) {
      pointerFeelSaveTimer.stop()
      root.savePointerFeel()
    }
    if (displaySdrApplyTimer.running) {
      displaySdrApplyTimer.stop()
      root.displayApplyInstant()
    }
    if (workspaceTopologyTimer.running) {
      workspaceTopologyTimer.stop()
      root.applyWorkspaceLayout(true)
    }
    if (profileApplyTimer.running) {
      profileApplyTimer.stop()
      root.applyQueuedProfile()
    }
    if (workspaceWidgetSyncTimer.running) {
      workspaceWidgetSyncTimer.stop()
      Quickshell.execDetached([root.binDir + "/register-workspace-colors-widget"])
    }
    if (taskManagerPage) taskManagerPage.flushPendingWrites()
  }

  function hasLongRunningExitWork() {
    return installProc.running
      || inertiaReinstallProc.running
      || (taskManagerPage && taskManagerPage.busy)
      || (backupPage && backupPage.busy)
      || (networkDevicesPage && networkDevicesPage.busy)
      || (omabridgePage && omabridgePage.busy)
  }

  function hasPendingExitWork() {
    return luaWriter.running
      || tooltipWriteProc.running
      || displayApplyProc.running
      || displayConfirmProc.running
      || displayInstantProc.running
      || displayRevertProc.running
      || apfsMountProc.running
      || root.hasLongRunningExitWork()
  }

  // Keep/Revert confirmation is shown INSIDE the Displays tab. The snapshot
  // of the previous layout is kept on disk, so when the user reopens the
  // panel (or restarts the shell) while a preview is still armed, the dialog
  // reappears and lets them Keep or Revert.
}
