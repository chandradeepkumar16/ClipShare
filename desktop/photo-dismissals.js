const fs = require('fs');

class PhotoDismissals {
  constructor(file, ttlMs) {
    this.file = file;
    this.ttlMs = ttlMs;
    this.entries = new Map();
    try {
      const saved = JSON.parse(fs.readFileSync(file, 'utf8'));
      for (const entry of saved) {
        if (entry && typeof entry.path === 'string' && Number(entry.expires) > Date.now()) {
          this.entries.set(entry.path, entry);
        }
      }
    } catch (error) {
      if (error.code !== 'ENOENT') console.warn(`[photos] dismissals load failed: ${error.message}`);
    }
  }

  has(photo, now = Date.now()) {
    const entry = this.entries.get(photo.path);
    return !!entry && entry.expires > now && entry.time === photo.time && entry.size === photo.size;
  }

  addAll(photos, now = Date.now()) {
    for (const photo of photos) {
      this.entries.set(photo.path, { path: photo.path, time: photo.time, size: photo.size, expires: now + this.ttlMs });
    }
    this.prune(now);
    const temp = `${this.file}.${process.pid}.tmp`;
    fs.writeFileSync(temp, JSON.stringify([...this.entries.values()]), 'utf8');
    fs.renameSync(temp, this.file);
  }

  prune(now = Date.now()) {
    for (const [path, entry] of this.entries) if (entry.expires <= now) this.entries.delete(path);
  }
}

module.exports = { PhotoDismissals };
