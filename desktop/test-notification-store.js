const assert = require('assert');
const fs = require('fs');
const os = require('os');
const path = require('path');
const { NotificationStore, NotificationRelayQueue } = require('./notification-store');
const { PairingManager } = require('./pairing');

const root = fs.mkdtempSync(path.join(os.tmpdir(), 'clipshare-notifications-'));
try {
  const storePath = path.join(root, 'inbox.json');
  let store = new NotificationStore(storePath);
  store.upsert({ key: 'phone:chat:1', appName: 'Chat', title: 'Hello', message: 'one' });
  store.upsert({ key: 'phone:chat:1', appName: 'Chat', title: 'Hello', message: 'updated' });
  assert.strictEqual(store.list().length, 1, 'updates replace by stable source and notification key');
  assert.strictEqual(store.list()[0].message, 'updated');
  assert.strictEqual(store.markRead('phone:chat:1'), true);
  assert.strictEqual(new NotificationStore(storePath).list()[0].read, true, 'read status persists');
  assert.strictEqual(store.remove('phone:chat:1'), true);
  assert.strictEqual(store.list().length, 0);
  store.upsert({ key: 'a' }); store.upsert({ key: 'b' }); store.clear();
  assert.strictEqual(store.list().length, 0, 'clear removes inbox contents');

  const queuePath = path.join(root, 'relay.json');
  const queue = new NotificationRelayQueue(queuePath);
  queue.enqueue('peer-1', { notificationId: 'n1', action: 'upsert', message: 'first' });
  queue.enqueue('peer-1', { notificationId: 'n1', action: 'remove' });
  assert.strictEqual(queue.list().length, 1, 'pending update/removal coalesces per recipient');
  assert.strictEqual(new NotificationRelayQueue(queuePath).list()[0].event.action, 'remove', 'pending relay survives restart');
  queue.enqueue('peer-1', { originDeviceId: 'phone-a', notificationId: 'shared-id', action: 'upsert' });
  queue.enqueue('peer-1', { originDeviceId: 'phone-b', notificationId: 'shared-id', action: 'upsert' });
  assert.strictEqual(queue.list().length, 3, 'same notification ID from different phones stays distinct');
  queue.remove('peer-1', 'n1');
  queue.remove('peer-1', 'shared-id', 'phone-a'); queue.remove('peer-1', 'shared-id', 'phone-b');
  assert.strictEqual(queue.list().length, 0);

  const key = Buffer.alloc(32, 7).toString('base64');
  const sender = new PairingManager(path.join(root, 'pair-a.json'), 'phone-a', 'Phone A', 52520);
  const receiver = new PairingManager(path.join(root, 'pair-b.json'), 'phone-b', 'Phone B', 52520);
  sender.role = receiver.role = 'admin';
  sender.peers.set('phone-b', { id: 'phone-b', key });
  receiver.peers.set('phone-a', { id: 'phone-a', key });
  const payload = Buffer.from('{"title":"private message"}');
  const signature = sender.signPayload('phone-b', payload);
  assert.strictEqual(receiver.verifyPayload('phone-a', signature, payload), true, 'paired payload HMAC verifies');
  assert.strictEqual(receiver.verifyPayload('phone-a', signature, Buffer.from('{}')), false, 'tampered content is rejected');
  console.log('Notification store and offline relay queue checks passed.');
} finally { fs.rmSync(root, { recursive: true, force: true }); }
