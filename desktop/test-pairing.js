const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const crypto = require('node:crypto');
const { PairingManager } = require('./pairing');

function listen(handler) {
  const server = http.createServer(async (req, res) => {
    let body = '';
    for await (const part of req) body += part;
    try {
      const result = handler(req, JSON.parse(body || '{}'));
      res.writeHead(200, { 'Content-Type': 'application/json' });
      res.end(JSON.stringify(result || { status: 'ok' }));
    } catch (error) {
      res.writeHead(400, { 'Content-Type': 'application/json' });
      res.end(JSON.stringify({ error: error.message }));
    }
  });
  return new Promise(resolve => server.listen(0, '127.0.0.1', () => resolve(server)));
}

test('two devices require approval and matching proof before sync', async () => {
  const tempRoot = process.env.CLIPSHARE_TEST_TEMP || 'E:\\Tools\\Temp';
  const temp = fs.mkdtempSync(path.join(tempRoot, 'clipshare-pairing-'));
  const adminId = crypto.randomUUID(), memberId = crypto.randomUUID();
  const admin = new PairingManager(path.join(temp, 'admin.json'), adminId, 'Admin', 0);
  const member = new PairingManager(path.join(temp, 'member.json'), memberId, 'Member', 0);
  let adminServer, memberServer;
  try {
    adminServer = await listen((req, body) => {
      if (req.url === '/api/pair/accept') { admin.receiveAccept(body, req.socket.remoteAddress); return { status: 'waiting_for_confirmation' }; }
      if (req.url === '/api/pair/revoke') { assert.equal(admin.verify(req.headers, 'POST', req.url), true); admin.receiveRevoke(req.headers['x-clipshare-id']); return { status: 'removed' }; }
      throw Error('Unknown route');
    });
    memberServer = await listen((req, body) => {
      if (req.url === '/api/pair/request') { member.receiveRequest(body, req.socket.remoteAddress); return { status: 'pending' }; }
      if (req.url === '/api/pair/finalize') { member.finalize(body.requestId, req.headers); return { status: 'paired' }; }
      if (req.url === '/api/pair/revoke') { assert.equal(member.verify(req.headers, 'POST', req.url), true); member.receiveRevoke(req.headers['x-clipshare-id']); return { status: 'removed' }; }
      throw Error('Unknown route');
    });
    admin.port = adminServer.address().port;
    member.port = memberServer.address().port;
    admin.becomeAdmin();
    assert.equal(member.isTrusted(adminId), false);
    const requestId = await admin.invite({ id: memberId, name: 'Member', address: '127.0.0.1', port: member.port });
    assert.equal(member.isTrusted(adminId), false);
    assert.equal(admin.isTrusted(memberId), false);
    const memberCode = await member.accept();
    const adminCode = admin.snapshot().outgoing.find(item => item.requestId === requestId).code;
    assert.equal(memberCode, adminCode);
    assert.equal(member.isTrusted(adminId), false);
    await admin.confirm(requestId);
    assert.equal(admin.isTrusted(memberId), true);
    assert.equal(member.isTrusted(adminId), true);
    member.finalize(requestId, Object.fromEntries(Object.entries(admin.sign(memberId, 'POST', '/api/pair/finalize'))
      .map(([key, value]) => [key.toLowerCase(), value])));
    const headers = admin.sign(memberId, 'POST', '/api/clipboard');
    const normalized = Object.fromEntries(Object.entries(headers).map(([key, value]) => [key.toLowerCase(), value]));
    assert.equal(member.verify(normalized, 'POST', '/api/clipboard'), true);
    assert.equal(member.verify(normalized, 'POST', '/api/clipboard'), false, 'replay must fail');
    await admin.revoke(memberId);
    assert.equal(admin.isTrusted(memberId), false);
    assert.equal(member.isTrusted(adminId), false);
  } finally {
    if (adminServer) await new Promise(resolve => adminServer.close(resolve));
    if (memberServer) await new Promise(resolve => memberServer.close(resolve));
    fs.rmSync(temp, { recursive: true, force: true });
  }
});
