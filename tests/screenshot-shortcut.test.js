const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const read = file => fs.readFileSync(path.join(__dirname, '..', file), 'utf8');
const core = read('desktop/Core.qml');

assert.match(core, /property bool screenshotShortcutOn: false/, 'must be opt-in');
assert.match(core, /saved\.screenshotShortcut = d\.screenshotShortcut === true/);
assert.match(core, /screenshotShortcut: screenshotShortcutOn,/, 'must persist in prefs');
assert.match(core, /screenshotShortcut: saved\.screenshotShortcut,/, 'must be stored in profiles');

const block = core.match(/if \(saved\.screenshotShortcut\) \{([\s\S]*?)\n    \}/)[1];
const unbind = block.indexOf('hl.unbind("SUPER + SHIFT + S")');
const bind = block.indexOf('hl.bind("SUPER + SHIFT + S", hl.dsp.exec_cmd("omarchy-capture-screenshot")');
assert.ok(unbind >= 0 && bind > unbind, 'the existing shortcut must be dropped before binding');

const setter = core.match(/function setScreenshotShortcut\(on\) \{([\s\S]*?)\n  \}/)[1];
assert.match(setter, /savePrefs\(\)[\s\S]*writeLua\(\)/);

const row = core.match(/ToggleRow \{\s*label: root\.t\(root\.uiLang, "screenshotShortcut"\)[^}]*/)[0];
assert.doesNotMatch(row, /devMode/, 'must be visible without Dev mode');

for (const file of ['i18n.json', 'desktop/i18n.json'])
  for (const [lang, strings] of Object.entries(JSON.parse(read(file))))
    assert.match(strings.screenshotShortcut || '', /SUPER\+SHIFT\+S/, `${file}: ${lang}`);

console.log('screenshot shortcut tests passed');
