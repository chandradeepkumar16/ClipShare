const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('fs');
const os = require('os');
const path = require('path');
const { PhotoDismissals } = require('./photo-dismissals');

test('cleared photos stay hidden after restart, while changed files reappear', () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'clipshare-photo-test-'));
  try {
    const file = path.join(dir, 'dismissals.json');
    const photo = { path: path.join(dir, 'photo.png'), time: 100, size: 42 };
    const first = new PhotoDismissals(file, 300000);
    first.addAll([photo]);
    const restarted = new PhotoDismissals(file, 300000);
    assert.equal(restarted.has(photo), true);
    assert.equal(restarted.has({ ...photo, time: 101 }), false);
    assert.equal(restarted.has({ ...photo, size: 43 }), false);
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});
