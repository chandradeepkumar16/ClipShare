const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const html = fs.readFileSync(path.join(__dirname, 'public', 'index.html'), 'utf8');
const source = html.match(/    function layoutContentPage\(\) \{[\s\S]*?\r?\n    \}\r?\n    let contentLayoutFrame/)[0]
  .replace(/\r?\n    let contentLayoutFrame$/, '');

function layout(cardTops) {
  const control = () => ({ style: {}, classList: { contains: () => false } });
  const cards = cardTops.map(top => ({ style: {}, classList: { contains: name => name === 'device-card' },
    getBoundingClientRect: () => ({ top, height: 50 }) }));
  const pageNumber = { textContent: '' };
  const previous = { disabled: false };
  const next = { disabled: false };
  const controls = [control(), control()];
  const context = {
    pagedBody: { children: [...controls, ...cards], classList: { contains: name => name === 'devices-view' },
      getBoundingClientRect: () => ({ bottom: 290 }) },
    contentPager: { style: {} }, contentPage: 0,
    getComputedStyle: () => ({ rowGap: '8px' }),
    document: { getElementById: id => ({ pageNumber, pagePrevious: previous, pageNext: next })[id] }
  };
  vm.runInNewContext(`${source}\nlayoutContentPage()`, context);
  return { controls, cards, pager: context.contentPager, pageNumber };
}

test('one or two devices do not show pagination', () => {
  for (const tops of [[220], [220, 220]]) {
    const result = layout(tops);
    assert.equal(result.pager.style.visibility, 'hidden');
    assert.ok(result.cards.every(card => card.style.display === ''));
  }
});

test('pagination keeps controls visible and pages only device cards', () => {
  const result = layout([220, 220, 280, 280]);
  assert.equal(result.pager.style.visibility, 'visible');
  assert.equal(result.pageNumber.textContent, '1 / 2');
  assert.ok(result.controls.every(control => control.style.display === ''));
  assert.deepEqual(result.cards.map(card => card.style.display), ['', '', 'none', 'none']);
});
