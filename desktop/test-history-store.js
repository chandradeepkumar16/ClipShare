const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('fs');
const os = require('os');
const path = require('path');
const { HistoryStore } = require('./history-store');

test('history survives restart and publishes add, import, and clear', () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'clipshare-history-test-'));
  try {
    const file = path.join(dir, 'history.json');
    const store = new HistoryStore(file, 3);
    const events = [];
    const unsubscribe = store.subscribe(items => events.push(items.map(item => item.id)));
    const first = store.add({ text: 'one', senderName: 'phone', time: 1000 });
    assert.equal(store.import([{ id: first.id, text: 'one', time: 1000 }, { id: 'two', text: 'two', time: 2000 }]), 1);
    assert.deepEqual(new HistoryStore(file).snapshot().map(item => item.text), ['two', 'one']);
    assert.equal(events.length, 2);
    unsubscribe();
    store.clear();
    assert.equal(events.length, 2);
    assert.deepEqual(new HistoryStore(file).snapshot(), []);
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});
