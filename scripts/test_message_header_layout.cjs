const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const ts = require(process.argv[2] || 'typescript');

const source = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/components/MessageBubble.ets'), 'utf8');
const start = source.indexOf('  private primaryHeight:', source.indexOf('struct MessageBubbleHeader'));
const end = source.indexOf('  build() {', start);
assert(start >= 0 && end > start);
const code = ts.transpileModule(`class Header { ${source.slice(start, end)} }`, {
  compilerOptions: { target: ts.ScriptTarget.ES2020 }
}).outputText;
const Header = vm.runInNewContext(code + '\nHeader');

function child(width, height, wrap = false) {
  return {
    measure({ maxWidth }) {
      this.measureResult = { width: Math.min(width, maxWidth),
        height: wrap && width > maxWidth ? height * 2 : height };
      return this.measureResult;
    },
    layout(position) { this.position = position; }
  };
}

function layout(width, ...children) {
  const header = new Header();
  const size = header.onMeasureSize({}, children, { maxWidth: width });
  header.onPlaceChildren(size, children);
  return size.height;
}

let author = child(73, 14);
let actions = child(224, 20);
let status = child(79, 17, true);
assert.equal(layout(400, author, actions, status), 20);
assert.equal(status.position.x, 81);
assert(status.position.x + status.measureResult.width < actions.position.x);

for (const badgeWidth of [62, 68, 79]) {
  author = child(73, 14);
  actions = child(224, 20);
  status = child(badgeWidth, 17, true);
  assert.equal(layout(320, author, actions, status), 41);
  assert.equal(status.measureResult.width, badgeWidth);
  assert.equal(status.position.x, 0);
  assert.equal(status.position.y, 24);
  assert.equal(actions.position.y, 0);
}

author = child(105, 14);
actions = child(224, 20);
status = child(79, 17, true);
assert.equal(layout(320, author, actions, status), 41);
assert.equal(author.measureResult.width, 88);
assert.equal(status.position.x, 0);
assert.equal(status.position.y, 24);
assert.equal(actions.position.x, 96);
assert.equal(actions.position.y, 0);

author = child(290, 14);
actions = child(224, 20);
assert.equal(layout(320, author, actions), 20);
assert(author.measureResult.width < actions.position.x);

author = child(60, 14);
actions = child(224, 20);
status = child(260, 17, true);
assert.equal(layout(240, author, actions, status), 58);
assert.equal(status.position.y, 24);
assert.equal(status.measureResult.height, 34);
assert.equal(actions.position.y, 0);
console.log('PASS message header wraps full status labels without overlapping version controls or time');


const popupStart = source.indexOf('  private modelNameIsClipped(');
const popupEnd = source.lastIndexOf('  @Builder', source.indexOf('  private HeaderContent()', popupStart));
assert(popupStart >= 0 && popupEnd > popupStart);
const popupCode = ts.transpileModule(`class Popup { ${source.slice(popupStart, popupEnd)} }`, {
  compilerOptions: { target: ts.ScriptTarget.ES2020 }
}).outputText;
let now = 1000;
const pending = [];
const Popup = vm.runInNewContext(popupCode + '\nPopup', {
  Date: { now: () => now }, MESSAGE_AUTHOR_FONT_SIZE: 11, setTimeout: callback => pending.push(callback)
});
const popup = Object.assign(new Popup(), {
  message: { role: 'assistant', modelName: 'Long model name' },
  authorWidth: 100, modelNamePopup: '', modelNameTouchStartedAt: -1, modelNameOutsideDismissedAt: -1,
  getUIContext: () => ({ getMeasureUtils: () => ({ measureText: () => 300 }), vp2px: width => width * 2 })
});
popup.toggleModelNamePopup();
assert.equal(popup.modelNamePopup, popup.message.modelName);
popup.modelNamePopup = '';
popup.modelNameOutsideDismissedAt = 1100;
popup.modelNameTouchStartedAt = 1102;
now = 1430;
popup.toggleModelNamePopup();
assert.equal(popup.modelNamePopup, '', 'the release of the dismissing tap does not reopen the popup');
now = 1500;
popup.toggleModelNamePopup();
assert.equal(popup.modelNamePopup, popup.message.modelName);
popup.updateAuthorWidth(140);
pending.shift()();
assert.equal(popup.modelNamePopup, popup.message.modelName, 'a still clipped name keeps its popup');
popup.updateAuthorWidth(150);
assert.equal(popup.modelNamePopup, popup.message.modelName, 'layout does not mutate the visible popup synchronously');
pending.shift()();
assert.equal(popup.modelNamePopup, '', 'the popup closes when the full name fits');
popup.toggleModelNamePopup();
assert.equal(popup.modelNamePopup, '', 'a name that fits cannot open the popup');
console.log('PASS the same tap cannot reopen a dismissed name popup and a wider layout closes it');
