const test = require('node:test');
const assert = require('node:assert/strict');
const { isLocalHost, originPolicy, validToken } = require('./local-auth');

test('foreign origins and rebinding hosts cannot reach local actions', () => {
  assert.equal(isLocalHost('127.0.0.1:52520', 52520), true);
  assert.equal(isLocalHost('attacker.test:52520', 52520), false);
  assert.equal(originPolicy('https://attacker.test', '/api/app/uninstall', 52520, '').allowed, false);
  assert.equal(originPolicy('chrome-extension://abc', '/api/app/uninstall', 52520, '1').allowed, false);
  assert.equal(originPolicy('chrome-extension://abc', '/api/media/browser-sessions', 52520, '1').allowed, true);
  assert.equal(originPolicy('http://127.0.0.1:52520', '/api/app/uninstall', 52520, '').allowed, true);
  const token = 'a'.repeat(64);
  assert.equal(validToken(token, token), true);
  assert.equal(validToken('b'.repeat(64), token), false);
  assert.equal(validToken('é'.repeat(64), token), false);
});
