// Duplicate IDs are scoped to a sender. Never acknowledge an in-progress write as saved.
class TransferDedup {
  constructor(limit = 500) { this.limit = limit; this.completed = new Map(); this.inFlight = new Set(); }
  key(sender, id) { return id ? JSON.stringify([String(sender || 'local'), String(id)]) : ''; }
  start(key) {
    if (!key) return 'new';
    if (this.completed.has(key)) return 'completed';
    if (this.inFlight.has(key)) return 'pending';
    this.inFlight.add(key); return 'new';
  }
  finish(key, result) {
    if (!key) return;
    this.inFlight.delete(key); this.completed.set(key, result);
    while (this.completed.size > this.limit) this.completed.delete(this.completed.keys().next().value);
  }
  release(key) { this.inFlight.delete(key); }
}
module.exports = { TransferDedup };
