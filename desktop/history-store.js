const fs = require('fs');
const crypto = require('crypto');

class HistoryStore {
  constructor(file, limit = 50) {
    this.file = file;
    this.limit = limit;
    this.listeners = new Set();
    this.items = [];
    try {
      const saved = JSON.parse(fs.readFileSync(file, 'utf8'));
      if (Array.isArray(saved)) this.items = saved.filter(item => item && typeof item.text === 'string').slice(0, limit);
    } catch (error) {
      if (error.code !== 'ENOENT') console.warn(`[history] load failed: ${error.message}`);
    }
  }

  snapshot() { return this.items.slice(); }

  subscribe(listener) {
    this.listeners.add(listener);
    return () => this.listeners.delete(listener);
  }

  persist() {
    const temp = `${this.file}.${process.pid}.tmp`;
    fs.writeFileSync(temp, JSON.stringify(this.items), 'utf8');
    fs.renameSync(temp, this.file);
    for (const listener of this.listeners) listener(this.snapshot());
  }

  add(entry) {
    if (!entry || typeof entry.text !== 'string' || !entry.text.trim()) return null;
    const item = {
      id: entry.id || crypto.randomUUID(),
      text: entry.text,
      senderName: String(entry.senderName || 'This PC'),
      time: Number(entry.time) || Date.now()
    };
    if (this.items.some(existing => existing.id === item.id)) return null;
    this.items.unshift(item);
    this.items.length = Math.min(this.items.length, this.limit);
    this.persist();
    return item;
  }

  import(entries) {
    if (!Array.isArray(entries)) return 0;
    let added = 0;
    for (const entry of entries.slice(0, this.limit)) {
      if (!entry || typeof entry.text !== 'string' || !entry.text.trim()) continue;
      const item = { id: entry.id || crypto.randomUUID(), text: entry.text,
        senderName: String(entry.senderName || 'This PC'), time: Number(entry.time) || Date.now() };
      if (this.items.some(existing => existing.id === item.id ||
        (existing.text === item.text && Math.abs(existing.time - item.time) < 2000))) continue;
      this.items.push(item);
      added++;
    }
    if (added) {
      this.items.sort((a, b) => b.time - a.time);
      this.items.length = Math.min(this.items.length, this.limit);
      this.persist();
    }
    return added;
  }

  clear() {
    this.items = [];
    this.persist();
  }
}

module.exports = { HistoryStore };
