'use strict';

const assert = require('node:assert/strict');
const test = require('node:test');
const { getGroupConnectionState } = require('./group-connection-state');

const wifi = { WiFi: [{ family: 'IPv4', address: '192.168.1.12', internal: false }] };

test('reports connected only for a recently reachable trusted group member', () => {
  assert.equal(getGroupConnectionState({
    trustedPeers: [{ id: 'phone', lastSeen: 95_000 }],
    role: 'admin', memberCount: 1, networkInterfaces: wifi, now: 100_000
  }), 'connected');
});

test('reports connecting while a configured group is searching for its peers', () => {
  assert.equal(getGroupConnectionState({
    trustedPeers: [{ id: 'phone', lastSeen: 80_000 }],
    role: 'admin', memberCount: 1, networkInterfaces: wifi, now: 100_000
  }), 'connecting');
});

test('reports disconnected when there is no group or usable network', () => {
  assert.equal(getGroupConnectionState({ role: 'unpaired', networkInterfaces: wifi }), 'disconnected');
  assert.equal(getGroupConnectionState({ role: 'member', networkInterfaces: {} }), 'disconnected');
});

