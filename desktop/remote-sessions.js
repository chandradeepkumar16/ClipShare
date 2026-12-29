const crypto = require('crypto');

class RemoteSessions {
  constructor({ pendingMs = 60000, activeMs = 300000, deniedMs = 60000, onRequest = () => {}, now = () => Date.now() } = {}) {
    this.pendingMs = pendingMs;
    this.activeMs = activeMs;
    this.deniedMs = deniedMs;
    this.onRequest = onRequest;
    this.now = now;
    this.pending = new Map();
    this.active = new Map();
    this.denied = new Map();
  }

  prune() {
    const now = this.now();
    for (const [id, value] of this.pending) if (value.expires <= now) this.pending.delete(id);
    for (const [id, value] of this.active) if (value.expires <= now) this.active.delete(id);
    for (const [id, expires] of this.denied) if (expires <= now) this.denied.delete(id);
  }

  request(peerId, name) {
    this.prune();
    if (this.active.has(peerId)) return { allowed: true };
    if (this.denied.has(peerId)) return { allowed: false, denied: true };
    const owner = [...this.active.values()][0];
    if (owner && owner.peerId !== peerId) return { allowed: false, busy: true, owner };
    const waiting = [...this.pending.values()][0];
    if (waiting && waiting.peerId !== peerId) return { allowed: false, busy: true, owner: waiting };
    let pending = this.pending.get(peerId);
    if (!pending) {
      pending = { id: crypto.randomUUID(), peerId, name: String(name || 'Trusted device'), expires: this.now() + this.pendingMs };
      this.pending.set(peerId, pending);
      this.onRequest(pending);
    }
    return { allowed: false, pending };
  }

  decide(requestId, accept) {
    this.prune();
    const entry = [...this.pending.values()].find(item => item.id === requestId);
    if (!entry) return null;
    this.pending.delete(entry.peerId);
    if (accept) {
      const owner = [...this.active.values()][0];
      if (owner && owner.peerId !== entry.peerId) return { ...entry, accepted: false, busy: true, owner };
      this.active.set(entry.peerId, { peerId: entry.peerId, name: entry.name, expires: this.now() + this.activeMs });
    }
    else this.denied.set(entry.peerId, this.now() + this.deniedMs);
    return { ...entry, accepted: !!accept };
  }

  recordInput(peerId, transport) {
    const session = this.active.get(peerId);
    if (session && session.expires > this.now()) {
      session.inputCount = (session.inputCount || 0) + 1;
      session.lastInputAt = this.now();
      session.transport = transport;
    }
  }

  end(peerId) {
    // Closing the phone controller is not a Windows rejection. A new session still needs approval.
    this.active.delete(peerId);
    this.pending.delete(peerId);
  }

  revoke(peerId) {
    if (peerId) {
      this.active.delete(peerId);
      this.pending.delete(peerId);
      this.denied.set(peerId, this.now() + this.deniedMs);
    } else {
      const until = this.now() + this.deniedMs;
      for (const id of this.active.keys()) this.denied.set(id, until);
      for (const id of this.pending.keys()) this.denied.set(id, until);
      this.active.clear();
      this.pending.clear();
    }
  }

  snapshot() {
    this.prune();
    return { pending: [...this.pending.values()], active: [...this.active.values()] };
  }
}

module.exports = { RemoteSessions };
