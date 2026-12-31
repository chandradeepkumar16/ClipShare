const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { CallHistoryStore } = require('./call-history-store');

test('CallHistoryStore keeps top 5 combined Phone + WhatsApp calls, filters chat messages, and drops generic SIM fallback', () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'nearbind-calls-'));
  const file = path.join(dir, 'recent_calls.json');
  const store = new CallHistoryStore(file, 5);

  // Regular WhatsApp chat mentioning "call back" must NOT be captured
  assert.equal(store.recordIfMissedOrCallNotification({
    key: 'p1:chat1',
    sourceId: 'p1',
    notificationId: 'chat1',
    packageName: 'com.whatsapp',
    appName: 'WhatsApp',
    title: 'Friend',
    message: 'Hey please call back later when free',
    callNotification: false,
    timestamp: 1000
  }), false);

  // Nameless synthetic SIM fallback must NOT pollute call history
  assert.equal(store.recordIfMissedOrCallNotification({
    key: 'p1:clipshare-sim-call',
    sourceId: 'p1',
    notificationId: 'clipshare-sim-call',
    packageName: 'com.android.phone',
    appName: 'Phone',
    title: 'Incoming phone call',
    message: 'SIM phone call',
    callNotification: true,
    callPhase: 'incoming',
    timestamp: 2000
  }), false);

  // Real Phone + WhatsApp + strict Missed calls (6 items -> keeps newest 5)
  for (let i = 1; i <= 6; i++) {
    const isWa = i % 2 === 0;
    store.recordIfMissedOrCallNotification({
      key: `p1:c${i}`,
      sourceId: 'p1',
      sourceName: 'realme RMX3851',
      notificationId: `c${i}`,
      packageName: isWa ? 'com.whatsapp' : 'com.google.android.dialer',
      appName: isWa ? 'WhatsApp' : 'Phone',
      title: isWa ? 'Missed voice call' : `Caller ${i}`,
      message: isWa ? `Caller ${i} · +91987654321${i}` : `+91987654321${i}`,
      callDisplayName: `Caller ${i}`,
      callNotification: !isWa,
      callPhase: isWa ? 'missed' : 'active',
      timestamp: 3000 + i * 1000
    });
  }

  const list = store.list();
  assert.equal(list.length, 5);
  assert.equal(list[0].id, 'p1:c6');
  assert.equal(list[0].callKind, 'whatsapp');
  assert.equal(list[0].lastPhase, 'missed');
  assert.equal(list[0].phoneNumber, '+919876543216');
  assert.equal(list[1].callKind, 'phone');

  // Update phone number & reload from disk
  assert.equal(store.updatePhoneNumber('p1:c6', '+91 99887 76655'), true);
  const reloaded = new CallHistoryStore(file, 5);
  assert.equal(reloaded.list()[0].phoneNumber, '+919988776655');

  reloaded.clear();
  assert.equal(reloaded.list().length, 0);
  fs.rmSync(dir, { recursive: true, force: true });
});
