const fs = require('fs');

class NotificationStore {
  constructor(filePath, limit = 500) {
    this.filePath = filePath;
    this.limit = limit;
    this.items = new Map();
    try {
      const list = JSON.parse(fs.readFileSync(filePath, 'utf8'));
      if (Array.isArray(list)) for (const item of list.slice(0, limit)) {
        if (item && typeof item.key === 'string') this.items.set(item.key, item);
      }
    } catch (_) {}
  }

  upsert(item) {
    this.items.delete(item.key);
    this.items.set(item.key, { ...item, updatedAt: Date.now() });
    while (this.items.size > this.limit) this.items.delete(this.items.keys().next().value);
    this.save();
  }

  remove(key) {
    const removed = this.items.delete(key);
    if (removed) this.save();
    return removed;
  }

  markRead(key, read = true) {
    const item = this.items.get(key);
    if (!item || item.read === read) return false;
    this.items.set(key, { ...item, read, updatedAt: Date.now() }); this.save(); return true;
  }

  clear() {
    this.items.clear();
    this.save();
  }

  list() { return [...this.items.values()].reverse(); }

  save() {
    try {
      fs.mkdirSync(require('path').dirname(this.filePath), { recursive: true });
      const temp = `${this.filePath}.tmp`;
      fs.writeFileSync(temp, JSON.stringify(this.list()), { encoding: 'utf8', mode: 0o600 });
      fs.renameSync(temp, this.filePath);
    } catch (error) { console.warn(`[notifications] persist failed: ${error.message}`); }
  }
}

class NotificationRelayQueue {
  constructor(filePath, limit = 800) {
    this.filePath = filePath; this.limit = limit; this.items = new Map();
    try {
      const list = JSON.parse(fs.readFileSync(filePath, 'utf8'));
      if (Array.isArray(list)) for (const item of list.slice(0, limit)) {
        if (item && item.targetId && item.event?.notificationId) this.items.set(this.key(item.targetId, item.event), item);
      }
    } catch (_) {}
  }
  enqueue(targetId, event) {
    const key = this.key(targetId, event);
    this.items.delete(key); this.items.set(key, { targetId, event, updatedAt: Date.now() });
    while (this.items.size > this.limit) this.items.delete(this.items.keys().next().value);
    this.save();
  }
  key(targetId, event) { return `${targetId}:${event.originDeviceId || ''}:${event.notificationId}`; }
  remove(targetId, notificationId, originDeviceId = '') {
    if (this.items.delete(`${targetId}:${originDeviceId}:${notificationId}`)) this.save();
  }
  clear() { if (this.items.size) { this.items.clear(); this.save(); } }
  list() { return [...this.items.values()]; }
  save() {
    try {
      fs.mkdirSync(require('path').dirname(this.filePath), { recursive: true });
      const temp = `${this.filePath}.tmp`;
      fs.writeFileSync(temp, JSON.stringify(this.list()), { encoding: 'utf8', mode: 0o600 });
      fs.renameSync(temp, this.filePath);
    } catch (error) { console.warn(`[notifications] relay queue persist failed: ${error.message}`); }
  }
}

module.exports = { NotificationStore, NotificationRelayQueue };
