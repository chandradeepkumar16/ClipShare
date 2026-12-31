// Bound pending banners and recheck eligibility at delivery, not enqueue time.
class NotificationDelivery {
  constructor({ deliver, now = Date.now, ttl = 10000, limit = 50 }) {
    Object.assign(this, { deliver, now, ttl, limit }); this.pending = new Map(); this.running = false;
  }
  enqueue(key, args, allowed = async () => true) {
    this.pending.delete(key);
    this.pending.set(key, { args, allowed, time: this.now() });
    while (this.pending.size > this.limit) this.pending.delete(this.pending.keys().next().value);
    return this.drain();
  }
  async drain() {
    if (this.running) return;
    this.running = true;
    try {
      while (this.pending.size) {
        const [key, job] = this.pending.entries().next().value;
        this.pending.delete(key);
        try {
          if (this.now() - job.time <= this.ttl && await job.allowed() && this.now() - job.time <= this.ttl)
            await this.deliver(job.args);
        } catch (error) { console.warn(`[notifications] Delivery failed: ${error.message}`); }
      }
    } finally { this.running = false; }
  }
}
module.exports = NotificationDelivery;
