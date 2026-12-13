const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const repo = path.join(__dirname, '..');
const shell = fs.readFileSync(path.join(repo, 'desktop/shell.qml'), 'utf8');
const core = fs.readFileSync(path.join(repo, 'desktop/Core.qml'), 'utf8');
const overlay = fs.readFileSync(path.join(repo, 'desktop/DisplayIdentifyOverlay.qml'), 'utf8');
const tmPage = fs.readFileSync(path.join(repo, 'desktop/TaskManagerPage.qml'), 'utf8');
const barWidget = fs.readFileSync(path.join(repo, 'BarWidget.qml'), 'utf8');
const toggleScript = fs.readFileSync(path.join(repo, 'bin/toggle-desktop.sh'), 'utf8');

// Closing the desktop window through any path (x button, Escape, Core signal,
// or compositor close) must flush pending writes and terminate Quickshell via
// Qt.quit() so zero RAM and zero pinned GPU/UMA shmem remain while closed.
assert.match(shell, /onVisibleChanged:\s*if \(!visible\) win\.beginShutdown\(\)/,
  'shell.qml must trigger shutdown whenever the FloatingWindow becomes invisible');
assert.match(shell, /Shortcut\s*\{\s*sequence:\s*"Escape";\s*onActivated:\s*win\.requestClose\(\)/,
  'Escape shortcut must route through requestClose()');
assert.match(shell, /id:\s*closeButton[\s\S]*?onClicked:\s*win\.requestClose\(\)/,
  'header close button must route through requestClose()');
assert.match(shell, /onCloseRequested:\s*win\.requestClose\(\)/,
  'Core closeRequested must route through requestClose()');
assert.match(shell, /function beginShutdown\(\)[\s\S]*?core\.prepareForExit\(\)[\s\S]*?exitDrainTimer\.restart\(\)/,
  'beginShutdown must flush Core writes before draining to Qt.quit()');
assert.match(shell, /id:\s*exitDrainTimer[\s\S]*?core\.hasPendingExitWork\(\)[\s\S]*?Qt\.quit\(\)/,
  'exitDrainTimer must wait for pending writes and call Qt.quit()');
assert.match(shell, /id:\s*omiLoader[\s\S]*?active:\s*win\.visible && !win\.shuttingDown/,
  'OmiFace loader must deactivate when hidden/closing so blink timers stop');
assert.doesNotMatch(shell, /interval:\s*250;\s*repeat:\s*true/,
  'shell.qml must not poll doResize at 250ms');

// Core must flush every debounced mutation timer and wait for in-flight writes.
for (const timer of [
  'pointerFeelLiveTimer',
  'pointerFeelSaveTimer',
  'displaySdrApplyTimer',
  'workspaceTopologyTimer',
  'profileApplyTimer',
  'workspaceWidgetSyncTimer',
]) {
  assert.match(core, new RegExp(`function prepareForExit\\(\\)[\\s\\S]*?${timer}\\.running`),
    `prepareForExit must flush ${timer}`);
}
for (const proc of [
  'luaWriter.running',
  'tooltipWriteProc.running',
  'displayApplyProc.running',
  'displayConfirmProc.running',
  'displayInstantProc.running',
  'displayRevertProc.running',
  'apfsMountProc.running',
  'installProc.running',
  'inertiaReinstallProc.running',
]) {
  assert.ok(core.includes(proc), `Core exit check must account for ${proc}`);
}
assert.match(tmPage, /function flushPendingWrites\(\)/,
  'TaskManagerPage must expose flushPendingWrites() for clean exit');
assert.match(core, /taskManagerPage\.flushPendingWrites\(\)/,
  'Core.prepareForExit must flush TaskManagerPage debounced writes');

// DisplayIdentifyOverlay must not allocate PanelWindows until the Displays tab
// or identify-all overlay is actually active.
assert.doesNotMatch(overlay, /model:\s*Quickshell\.screens\b/,
  'DisplayIdentifyOverlay must gate PanelWindow Variants on active/identifyAll');
assert.match(overlay, /model:\s*root\.active \? Quickshell\.screens : \[\]/,
  'EdgeStrip Variants must instantiate only while DisplayIdentifyOverlay is active');
assert.match(overlay, /model:\s*root\.identifyAll \? Quickshell\.screens : \[\]/,
  'Index popup PanelWindow must instantiate only in identify-all mode');

// BarWidget must wire close() to --close and not spam forks every 5 seconds.
assert.match(barWidget, /function close\(\)\s*\{\s*Quickshell\.execDetached\(\["bash",\s*root\.binPath,\s*"--close"\]\)/,
  'BarWidget.close() must invoke toggle-desktop.sh --close');
assert.match(barWidget, /id:\s*deviceRulesTimer[\s\S]*?root\.ensurePersistentState\(\)/,
  'BarWidget must repair persistent state immediately after Hyprland config reload');
assert.doesNotMatch(barWidget, /interval:\s*5000[\s\S]*?ensurePersistentState/,
  'BarWidget must not spawn persistent-state helpers every 5 seconds');

// toggle-desktop.sh must support --close and wait briefly for graceful drain.
assert.match(toggleScript, /"\$\{1:-\}" = "--close"/,
  'toggle-desktop.sh must support --close');
assert.match(toggleScript, /sleep 0\.05/,
  'toggle-desktop.sh must wait briefly for graceful exit drain before SIGTERM');

console.log('Idle memory & exit-on-close lifecycle tests passed');
