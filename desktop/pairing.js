const crypto = require('crypto');
const fs = require('fs');
const http = require('http');

const TTL_MS = 120000;
const AUTH_WINDOW_MS = 60000;
const CONTEXT = Buffer.from('ClipShare pairing v1', 'utf8');

function sha(data) { return crypto.createHash('sha256').update(data).digest(); }
function normalizeAddress(address) {
  let clean = String(address || '').trim().replace(/^::ffff:/, '');
  if (clean.startsWith('[') && clean.endsWith(']') && clean.length >= 2) clean = clean.slice(1, -1);
  const zoneIdx = clean.indexOf('%');
  if (zoneIdx !== -1) clean = clean.slice(0, zoneIdx);
  return clean;
}
function codeFor(secret) { return String(sha(Buffer.concat([secret, Buffer.from('code')])).readUInt32BE(0) % 1000000).padStart(6, '0'); }

function postJSON(host, port, route, value, headers = {}) {
  return new Promise((resolve, reject) => {
    const body = Buffer.from(JSON.stringify(value));
    const request = http.request({ hostname: host, port, path: route, method: 'POST', timeout: 4000,
      headers: { 'Content-Type': 'application/json', 'Content-Length': body.length, ...headers } }, response => {
      let text = '';
      response.on('data', chunk => { if (text.length < 8192) text += chunk; });
      response.on('end', () => {
        let parsed = {};
        try { parsed = JSON.parse(text); } catch (error) {}
        if (response.statusCode >= 200 && response.statusCode < 300) resolve(parsed);
        else reject(new Error(parsed.error || `HTTP ${response.statusCode}`));
      });
    });
    request.on('timeout', () => request.destroy(new Error('Pairing request timed out')));
    request.on('error', reject);
    request.end(body);
  });
}

class PairingManager {
  constructor(file, deviceId, deviceName, port) {
    this.file = file;
    this.deviceId = deviceId;
    this.deviceName = deviceName;
    this.port = port;
    this.role = 'unpaired';
    this.relinquishing = false;
    this.adminId = null;
    this.peers = new Map();
    this.outgoing = new Map();
    this.incoming = null;
    this.provisional = null;
    this.lastFinalizedRequestId = null;
    this.usedNonces = new Map();
    try {
      const saved = JSON.parse(fs.readFileSync(file, 'utf8'));
      if (['admin', 'member'].includes(saved.role)) this.role = saved.role;
      this.adminId = saved.adminId || null;
      this.lastFinalizedRequestId = saved.lastFinalizedRequestId || null;
      for (const peer of saved.peers || []) {
        if (peer.id && /^[A-Za-z0-9+/]{43}=$/.test(peer.key || '')) this.peers.set(peer.id, peer);
      }
    } catch (error) { if (error.code !== 'ENOENT') console.warn(`[pairing] store load failed: ${error.message}`); }
  }

  save() {
    const temp = `${this.file}.tmp`;
    fs.writeFileSync(temp, JSON.stringify({ role: this.role, adminId: this.adminId,
      lastFinalizedRequestId: this.lastFinalizedRequestId, peers: [...this.peers.values()] }), { mode: 0o600 });
    fs.renameSync(temp, this.file);
  }

  becomeAdmin() {
    if (this.role !== 'unpaired') throw new Error('Leave the existing group before becoming admin');
    this.role = 'admin';
    this.save();
  }

  async relinquishAdmin() {
    if (this.role !== 'admin' || this.relinquishing) throw new Error('This device is not the admin or removal is in progress');
    this.relinquishing = true;
    this.outgoing.clear();
    this.incoming = null;
    this.provisional = null;
    // A peer may have left while this device was offline. Revoke every saved
    // membership here so stale entries cannot permanently lock the admin role.
    try {
      await Promise.allSettled([...this.peers.keys()].map(id => this.revoke(id)));
    } finally {
      this.peers.clear();
      this.role = 'unpaired';
      this.adminId = null;
      this.lastFinalizedRequestId = null;
      this.relinquishing = false;
      this.save();
    }
  }

  refreshPeerEndpoint(id, name, host, port) {
    const existing = this.peers.get(id);
    if (!existing) return;
    const cleanHost = normalizeAddress(host || existing.host);
    const cleanName = String(name || existing.name || '').slice(0, 80) || existing.name;
    const cleanPort = Number(port) || existing.port || 52520;
    if (existing.name === cleanName && existing.host === cleanHost && Number(existing.port) === cleanPort) return;
    this.peers.set(id, { ...existing, name: cleanName, host: cleanHost, port: cleanPort });
    this.save();
  }

  isTrusted(id) {
    return this.peers.has(id) && (this.role === 'admin' || id === this.adminId);
  }

  snapshot() {
    const now = Date.now();
    return { role: this.role, adminId: this.adminId,
      peers: [...this.peers.values()].map(({ id, name, host, port }) => ({ id, name, host, port })),
      incoming: this.incoming && this.incoming.expires > now
        ? { requestId: this.incoming.requestId, adminId: this.incoming.adminId, adminName: this.incoming.adminName,
          code: this.provisional && this.provisional.code, expires: this.incoming.expires } : null,
      outgoing: [...this.outgoing.values()].filter(x => x.expires > now)
        .map(x => ({ requestId: x.requestId, peerId: x.peer.id, peerName: x.peer.name,
          code: x.code || null, status: x.code ? 'verify_code' : 'waiting_for_acceptance' })) };
  }

  async invite(peer) {
    if (this.role !== 'admin' || this.relinquishing) throw new Error('Make this device admin before inviting');
    if (!peer || !peer.id || !peer.address || this.isTrusted(peer.id)) throw new Error('Choose an unpaired nearby device');
    const requestId = crypto.randomUUID();
    const ecdh = crypto.createECDH('prime256v1');
    const publicKey = ecdh.generateKeys().toString('base64');
    const record = { requestId, peer, ecdh, expires: Date.now() + TTL_MS, code: null };
    this.outgoing.set(requestId, record);
    try {
      await postJSON(peer.address, peer.port, '/api/pair/request', {
        requestId, adminId: this.deviceId, adminName: this.deviceName,
        adminPort: this.port, publicKey
      });
    } catch (error) { this.outgoing.delete(requestId); throw error; }
    return requestId;
  }

  receiveRequest(body, remoteAddress) {
    if (this.role !== 'unpaired') throw new Error('This device already belongs to a group');
    if (this.incoming && this.incoming.expires > Date.now()) throw new Error('Another invitation is pending');
    const { requestId, adminId, adminName, adminPort, publicKey } = body || {};
    if (!/^[0-9a-f-]{36}$/i.test(String(requestId)) || !adminId || !adminName || !publicKey ||
      !Number.isInteger(Number(adminPort)) || Number(adminPort) < 1 || Number(adminPort) > 65535) throw new Error('Invalid invitation');
    const key = Buffer.from(publicKey, 'base64');
    if (key.length !== 65 || key[0] !== 4) throw new Error('Invalid public key');
    this.incoming = { requestId, adminId: String(adminId), adminName: String(adminName).slice(0, 80),
      adminPort: Number(adminPort), publicKey, host: normalizeAddress(remoteAddress), expires: Date.now() + TTL_MS };
    this.provisional = null;
  }

  decline() { this.incoming = null; this.provisional = null; }

  async accept() {
    const invite = this.incoming;
    if (!invite || invite.expires < Date.now()) throw new Error('Invitation expired');
    const ecdh = crypto.createECDH('prime256v1');
    const publicKey = ecdh.generateKeys().toString('base64');
    const secret = sha(Buffer.concat([ecdh.computeSecret(Buffer.from(invite.publicKey, 'base64')), CONTEXT, Buffer.from(invite.requestId)]));
    this.provisional = { id: invite.adminId, name: invite.adminName, host: invite.host,
      port: invite.adminPort, key: secret.toString('base64'), code: codeFor(secret), requestId: invite.requestId };
    try { await postJSON(invite.host, invite.adminPort, '/api/pair/accept', {
      requestId: invite.requestId, deviceId: this.deviceId, deviceName: this.deviceName,
      devicePort: this.port, publicKey
    }); } catch (error) { this.provisional = null; throw error; }
    return this.provisional.code;
  }

  receiveAccept(body, remoteAddress) {
    const entry = this.outgoing.get(body && body.requestId);
    if (!entry || entry.expires < Date.now()) throw new Error('Unknown or expired invitation');
    if (String(body.deviceId) !== entry.peer.id || normalizeAddress(remoteAddress) !== entry.peer.address) throw new Error('Invitation peer mismatch');
    const publicKey = Buffer.from(String(body.publicKey || ''), 'base64');
    if (publicKey.length !== 65 || publicKey[0] !== 4) throw new Error('Invalid public key');
    const secret = sha(Buffer.concat([entry.ecdh.computeSecret(publicKey), CONTEXT, Buffer.from(entry.requestId)]));
    entry.key = secret.toString('base64');
    entry.code = codeFor(secret);
    entry.peer.name = String(body.deviceName || entry.peer.name).slice(0, 80);
    entry.peer.port = Number(body.devicePort) || entry.peer.port;
    return entry.code;
  }

  async confirm(requestId) {
    const entry = this.outgoing.get(requestId);
    if (!entry || !entry.key || entry.expires < Date.now()) throw new Error('Waiting for peer acceptance or invitation expired');
    const headers = this.signWithKey(this.deviceId, Buffer.from(entry.key, 'base64'), 'POST', '/api/pair/finalize');
    const result = await postJSON(entry.peer.address, entry.peer.port, '/api/pair/finalize', { requestId }, headers);
    if (result.status !== 'paired') throw new Error('Peer did not confirm pairing');
    if (this.role !== 'admin' || this.relinquishing || this.outgoing.get(requestId) !== entry) throw new Error('Invitation was cancelled');
    this.peers.set(entry.peer.id, { id: entry.peer.id, name: entry.peer.name, host: entry.peer.address,
      port: entry.peer.port, key: entry.key });
    this.outgoing.delete(requestId);
    this.save();
  }

  finalize(requestId, headers) {
    const entry = this.provisional;
    if (!entry && this.role === 'member' && this.lastFinalizedRequestId === requestId &&
      this.verify(headers, 'POST', '/api/pair/finalize')) return;
    if (!entry || entry.requestId !== requestId || !this.incoming || this.incoming.expires < Date.now()) throw new Error('No pending pairing');
    if (!this.verify(headers, 'POST', '/api/pair/finalize', entry)) throw new Error('Invalid pairing proof');
    this.role = 'member';
    this.adminId = entry.id;
    this.lastFinalizedRequestId = requestId;
    this.peers.set(entry.id, { id: entry.id, name: entry.name, host: entry.host, port: entry.port, key: entry.key });
    this.incoming = null;
    this.provisional = null;
    this.save();
  }

  async revoke(id) {
    const peer = this.peers.get(id);
    if (!peer) return;
    try {
      await postJSON(peer.host, peer.port, '/api/pair/revoke', {}, this.sign(id, 'POST', '/api/pair/revoke'));
    } catch (error) { console.warn(`[pairing] peer offline during revoke id=${id}: ${error.message}`); }
    this.peers.delete(id);
    if (this.role === 'member') { this.role = 'unpaired'; this.adminId = null; this.lastFinalizedRequestId = null; }
    this.save();
  }

  receiveRevoke(id) {
    this.peers.delete(id);
    if (this.role === 'member') { this.role = 'unpaired'; this.adminId = null; this.lastFinalizedRequestId = null; }
    this.save();
  }

  signWithKey(id, key, method, path) {
    const timestamp = String(Date.now());
    const nonce = crypto.randomBytes(12).toString('hex');
    const message = `${method.toUpperCase()}\n${path}\n${timestamp}\n${nonce}`;
    return { 'X-ClipShare-Id': id, 'X-ClipShare-Time': timestamp, 'X-ClipShare-Nonce': nonce,
      'X-ClipShare-Signature': crypto.createHmac('sha256', key).update(message).digest('hex') };
  }

  sign(peerId, method, path) {
    const peer = this.peers.get(peerId);
    if (!peer || !this.isTrusted(peerId)) throw new Error('Device is not trusted');
    return this.signWithKey(this.deviceId, Buffer.from(peer.key, 'base64'), method, path);
  }

  signPayload(peerId, payload) {
    const peer = this.peers.get(peerId);
    if (!peer || !this.isTrusted(peerId)) throw new Error('Device is not trusted');
    return crypto.createHmac('sha256', Buffer.from(peer.key, 'base64')).update(Buffer.from(payload)).digest('hex');
  }

  verifyPayload(peerId, signature, payload) {
    const peer = this.peers.get(peerId);
    if (!peer || !this.isTrusted(peerId) || !/^[0-9a-f]{64}$/.test(String(signature || ''))) return false;
    const expected = crypto.createHmac('sha256', Buffer.from(peer.key, 'base64')).update(Buffer.from(payload || '')).digest();
    return crypto.timingSafeEqual(expected, Buffer.from(signature, 'hex'));
  }

  verify(headers, method, path, pending = null) {
    const id = String(headers['x-clipshare-id'] || '');
    const timestamp = String(headers['x-clipshare-time'] || '');
    const nonce = String(headers['x-clipshare-nonce'] || '');
    const mac = String(headers['x-clipshare-signature'] || '');
    const peer = pending || this.peers.get(id);
    if (!peer || id !== peer.id || (!pending && !this.isTrusted(id)) ||
      !/^\d{13}$/.test(timestamp) || Math.abs(Date.now() - Number(timestamp)) > AUTH_WINDOW_MS ||
      !/^[0-9a-f]{24}$/.test(nonce) || !/^[0-9a-f]{64}$/.test(mac)) return false;
    const replayKey = `${id}:${nonce}`;
    if (this.usedNonces.has(replayKey)) return false;
    const message = `${method.toUpperCase()}\n${path}\n${timestamp}\n${nonce}`;
    const expected = crypto.createHmac('sha256', Buffer.from(peer.key, 'base64')).update(message).digest();
    if (!crypto.timingSafeEqual(expected, Buffer.from(mac, 'hex'))) return false;
    this.usedNonces.set(replayKey, Date.now());
    if (this.usedNonces.size > 4096) {
      const cutoff = Date.now() - AUTH_WINDOW_MS * 2;
      for (const [key, time] of this.usedNonces) if (time < cutoff) this.usedNonces.delete(key);
    }
    return true;
  }

  verifyUDP(packet) {
    const parts = String(packet).split('|');
    if (parts.length !== 5 || parts[0] !== 'CS1') return null;
    const [, id, timestamp, nonce, rest] = parts;
    const separator = rest.lastIndexOf(':');
    if (separator < 0) return null;
    const command = rest.slice(0, separator);
    const mac = rest.slice(separator + 1);
    if (!this.verify({ 'x-clipshare-id': id, 'x-clipshare-time': timestamp,
      'x-clipshare-nonce': nonce, 'x-clipshare-signature': mac }, 'UDP', command)) return null;
    return command;
  }
}

module.exports = { PairingManager, postJSON };
