const test = require('node:test');
const assert = require('node:assert/strict');
const { upsertDiscoveredPeer } = require('./device-registry');

test('current UUID replaces a stale entry at the same endpoint', () => {
  const peers = new Map();
  upsertDiscoveredPeer(peers, { id: 'old', address: '192.168.1.12', port: 52520 });
  upsertDiscoveredPeer(peers, { id: 'other', address: '192.168.1.13', port: 52520 });
  upsertDiscoveredPeer(peers, { id: 'new', address: '192.168.1.12', port: 52520 });
  assert.deepEqual([...peers.keys()], ['other', 'new']);
  upsertDiscoveredPeer(peers, { id: 'another-service', address: '192.168.1.12', port: 52521 });
  assert.equal(peers.size, 3);
});
