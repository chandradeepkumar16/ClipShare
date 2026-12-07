const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('fs');
const os = require('os');
const path = require('path');
const crypto = require('crypto');
const { safeFileName, saveReceivedFile } = require('./received-file');

test('received files preserve existing Downloads and verify size and hash', async () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'clipshare-upload-test-'));
  try {
    const downloads = path.join(root, 'Downloads');
    fs.mkdirSync(downloads);
    const source = path.join(root, 'incoming');
    fs.writeFileSync(source, 'new contents');
    fs.writeFileSync(path.join(downloads, 'report.txt'), 'original');
    const hash = crypto.createHash('sha256').update('new contents').digest('hex');
    const saved = await saveReceivedFile(source, '..\\report.txt', downloads, 12, hash);
    assert.equal(saved.name, 'report (1).txt');
    assert.equal(fs.readFileSync(path.join(downloads, 'report.txt'), 'utf8'), 'original');
    assert.equal(fs.readFileSync(saved.path, 'utf8'), 'new contents');
    await assert.rejects(saveReceivedFile(source, 'bad.txt', downloads, 12, '0'.repeat(64)), /hash mismatch/);
    assert.equal(fs.existsSync(path.join(downloads, 'bad.txt')), false);
    await assert.rejects(saveReceivedFile(source, 'size.txt', downloads, 5), /size mismatch/);
    assert.equal(fs.existsSync(path.join(downloads, 'size.txt')), false);
    assert.equal(safeFileName('..\\CON?.txt'), 'CON_.txt');
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
});
