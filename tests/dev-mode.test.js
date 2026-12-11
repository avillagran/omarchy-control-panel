const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const core = fs.readFileSync(path.join(__dirname, '../desktop/Core.qml'), 'utf8');
const shell = fs.readFileSync(path.join(__dirname, '../desktop/shell.qml'), 'utf8');

assert.match(core, /property bool devMode:\s*false/,
  'developer-only features must default to hidden');
assert.match(core, /\{ title: t\(uiLang, "networkDevices"\), page: 5, devOnly: true \}/);
assert.match(core, /\{ title: t\(uiLang, "backup"\), page: 6, devOnly: true \}/);
assert.match(core, /label:\s*"Dev mode"[\s\S]*checked:\s*root\.devMode/,
  'Profiles title must expose the Dev mode toggle');
assert.match(core, /label: root\.t\(root\.uiLang, "browserCloseTab"\)[\s\S]*visible:\s*root\.devMode/,
  'SUPER+W must stay hidden outside Dev mode');
assert.match(core, /label: root\.t\(root\.uiLang, "browserRefresh"\)[\s\S]*visible:\s*root\.devMode/,
  'SUPER+R must stay hidden outside Dev mode');
assert.doesNotMatch(core, /quickview|MissionControl|missionControlEnabled/,
  'QuickView must stay removed in favor of Omarchy-wm');
assert.match(core, /label:\s*"Dev mode"[\s\S]*foreground:\s*Color\.urgent/,
  'Dev mode control must be highlighted in red');
assert.match(shell, /id: devBadge\s*visible: navButton\.modelData\.devOnly\s*[\s\S]*?text: "DEV"/,
  'developer-only navigation entries must carry a DEV badge');
assert.doesNotMatch(shell, /navButton\.modelData\.devOnly \? theme\.urgent/,
  'developer-only navigation is optional, not urgent: no red entries');
assert.match(core, /devMode = d\.devMode === true/);
assert.match(core, /devMode:\s*devMode/,
  'Dev mode must persist locally');
assert.match(shell, /property var navigationTabs:[\s\S]*!tab\.devOnly \|\| core\.devMode/,
  'navigation must remove developer-only pages instead of leaving blank rows');
assert.match(core, /visible: root\.devMode \|\| root\.displaySelectedCm\(\) === "hdredid"[\s\S]*label: root\.t\(root\.uiLang, "hdrMode"\)/,
  'HDR mode (hdredid) must stay behind Dev mode so sRGB-EDID HDR displays stay on Standard BT.2020');
assert.match(core, /visible: root\.displaySelectedHdrOn\(\) && \(root\.devMode \|\| Math\.abs\(root\.displaySelectedSdrBrightness\(\) - 1\.0\) > 0\.01\)[\s\S]*label: root\.t\(root\.uiLang, "sdrBrightness"\)/,
  'post-PQ SDR brightness multiplier must stay behind Dev mode; normal users use SDR white level (nits)');
assert.match(core, /var modeStr = DisplayModel\.canonicalMode\(d\.mode\)/,
  'displaySetSdrEotf must canonicalize monitor refresh rates');

const dropdown = fs.readFileSync(path.join(__dirname, '../desktop/qs/Ui/Dropdown.qml'), 'utf8').replace(/\/\/.*/g, '');
const searchableDropdown = fs.readFileSync(path.join(__dirname, '../desktop/qs/Ui/SearchableDropdown.qml'), 'utf8').replace(/\/\/.*/g, '');
assert.doesNotMatch(dropdown, /\broot\.value\s*=/,
  'Dropdown must never overwrite root.value and break caller QML bindings');
assert.doesNotMatch(searchableDropdown, /\broot\.value\s*=/,
  'SearchableDropdown must never overwrite root.value and break caller QML bindings');

console.log('Dev mode visibility tests passed');