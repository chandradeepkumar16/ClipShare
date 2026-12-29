const test = require('node:test');
const assert = require('node:assert/strict');
const { RemoteSessions } = require('./remote-sessions');

test('remote control requires approval, expires, and can be revoked', () => {
  let clock = 1000;
  const notices = [];
  const sessions = new RemoteSessions({ pendingMs: 100, activeMs: 200, deniedMs: 100,
    now: () => clock, onRequest: request => notices.push(request.id) });
  const first = sessions.request('phone-1', 'Phone');
  assert.equal(first.allowed, false);
  assert.equal(sessions.request('phone-1', 'Phone').pending.id, first.pending.id);
  assert.equal(notices.length, 1);
  assert.equal(sessions.decide(first.pending.id, true).accepted, true);
  assert.equal(sessions.request('phone-1').allowed, true);
  clock += 201;
  assert.equal(sessions.request('phone-1').allowed, false);
  sessions.revoke('phone-1');
  assert.equal(sessions.request('phone-1').denied, true);
  clock += 101;
  assert.equal(sessions.request('phone-1').allowed, false);
});

test('normal controller close allows fresh approval while Windows stop remains denied',()=>{
 const sessions=new RemoteSessions();const first=sessions.request('phone','Phone');sessions.decide(first.pending.id,true);
 sessions.end('phone');const again=sessions.request('phone','Phone');assert.equal(again.allowed,false);assert.ok(again.pending);assert.equal(again.denied,undefined);
 sessions.decide(again.pending.id,true);sessions.revoke('phone');assert.equal(sessions.request('phone').denied,true);
});
