// Keep tombstones so delayed retries cannot resurrect removed call controls.
class NotificationEventOrder {
  constructor(limit = 4000) { this.limit = limit; this.revisions = new Map(); }
  accept(key, event) {
    const revision = Number(event.revision || event.timestamp);
    if (!Number.isFinite(revision) || revision <= 0) return false;
    const previous = this.revisions.get(key);
    if (previous && revision <= previous) return false;
    this.revisions.delete(key);
    this.revisions.set(key, revision);
    while (this.revisions.size > this.limit) this.revisions.delete(this.revisions.keys().next().value);
    return true;
  }
}
module.exports = NotificationEventOrder;
