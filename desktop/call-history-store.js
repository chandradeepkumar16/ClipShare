const fs = require('fs');
const path = require('path');

const STRIP_CALL_PREFIX = /^(?:whatsapp\s+)?(?:missed|incoming|outgoing|ringing|ongoing|active)?\s*(?:voice\s+|video\s+)?calls?(?:\s+(?:from|with))?\s*[:·-]?\s*/i;
const STRICT_MISSED_REGEX = /^(?:\d+\s+)?missed\s+(?:voice\s+|video\s+|whatsapp\s+)?calls?(?:\s+from\b.*)?$/i;
const GENERIC_NOISE = new Set([
  '', 'phone', 'whatsapp', 'whatsapp call', 'sim phone call',
  'new notification', 'call', 'incoming call', 'outgoing call',
  'missed call', 'call in progress', 'tap to respond on your phone',
  'incoming phone call', 'outgoing phone call'
]);

function sanitizePhoneNumber(raw) {
  const s = String(raw || '').trim();
  let out = '';
  for (let i = 0; i < s.length; i++) {
    const ch = s[i];
    if ((ch >= '0' && ch <= '9') || (ch === '+' && i === 0)) out += ch;
  }
  return out;
}

function extractPhoneNumber(candidates) {
  const regex = /(\+?\d[\d\s\-()]{5,18}\d)/g;
  for (const text of candidates || []) {
    const str = String(text || '');
    regex.lastIndex = 0;
    let match;
    while ((match = regex.exec(str)) !== null) {
      const cleaned = sanitizePhoneNumber(match[1]);
      const digitsCount = cleaned.replace(/\D/g, '').length;
      if (digitsCount >= 7 && digitsCount <= 15) return cleaned;
    }
  }
  return '';
}

function detectCallKind(packageName, appName) {
  const pkg = String(packageName || '').toLowerCase();
  const app = String(appName || '').toLowerCase();
  if (pkg.includes('whatsapp') || app.includes('whatsapp')) return 'whatsapp';
  return 'phone';
}

function looksLikeCallOrMissed(item) {
  if (!item) return false;
  if (item.callNotification === true) return true;
  const pkg = String(item.packageName || '').toLowerCase();
  const app = String(item.appName || '').toLowerCase();
  const isWhatsApp = pkg.includes('whatsapp') || app.includes('whatsapp');
  const isDialer = pkg.includes('dialer') || pkg.includes('incall') || pkg.includes('telecom') ||
    pkg === 'com.android.phone' || pkg.includes('oplus.phone') || pkg.includes('coloros.phone');
  if (!isWhatsApp && !isDialer) return false;
  const titleTrimmed = String(item.title || '').trim();
  const msgTrimmed = String(item.message || '').trim();
  return STRICT_MISSED_REGEX.test(titleTrimmed) || STRICT_MISSED_REGEX.test(msgTrimmed);
}

function normalizeCallPhase(rawPhase, title, message) {
  const combined = `${title || ''} ${message || ''}`.toLowerCase();
  if (combined.includes('missed')) return 'missed';
  const p = String(rawPhase || '').trim().toLowerCase();
  if (p === 'incoming' || p === 'ringing') return 'incoming';
  if (p === 'outgoing' || p === 'dialing' || p === 'placing') return 'outgoing';
  if (p === 'active' || p === 'connected' || p === 'talking') return 'active';
  if (p === 'missed') return 'missed';
  return 'ended';
}

function cleanCallerDisplayName({ callDisplayName, title, message, appName, fallbackNumber, callKind }) {
  const privacyPlaceholder = 'Content hidden by your NearBind privacy setting';
  if (message === privacyPlaceholder || title === 'New notification') {
    return fallbackNumber || 'Private Caller';
  }
  const candidates = [callDisplayName, title, message].map(raw =>
    String(raw || '').trim().replace(STRIP_CALL_PREFIX, '').trim()
  );
  const appLower = String(appName || '').toLowerCase();
  for (const candidate of candidates) {
    const lower = candidate.toLowerCase();
    if (!GENERIC_NOISE.has(lower) && lower !== appLower && candidate.length >= 2) {
      return candidate.slice(0, 80);
    }
  }
  if (fallbackNumber) return fallbackNumber;
  return callKind === 'whatsapp' ? 'WhatsApp Caller' : 'Unknown Caller';
}

class CallHistoryStore {
  constructor(filePath, limit = 5) {
    this.filePath = filePath;
    this.limit = limit;
    this.calls = [];
    this.load();
  }

  load() {
    try {
      const list = JSON.parse(fs.readFileSync(this.filePath, 'utf8'));
      if (Array.isArray(list)) {
        const filtered = list.filter(item =>
          item && typeof item.id === 'string' &&
          (item.notificationId !== 'clipshare-sim-call' || Boolean(item.phoneNumber))
        );
        this.calls = filtered
          .sort((a, b) => Number(b.timestampMs || 0) - Number(a.timestampMs || 0))
          .slice(0, this.limit);
        if (filtered.length !== list.length) this.save();
      }
    } catch (_) {}
  }

  save() {
    try {
      fs.mkdirSync(path.dirname(this.filePath), { recursive: true });
      const temp = `${this.filePath}.tmp`;
      fs.writeFileSync(temp, JSON.stringify(this.calls), { encoding: 'utf8', mode: 0o600 });
      fs.renameSync(temp, this.filePath);
    } catch (error) {
      console.warn(`[calls] persist failed: ${error.message}`);
    }
  }

  list() {
    return [...this.calls];
  }

  recordIfMissedOrCallNotification(item) {
    if (!looksLikeCallOrMissed(item)) return false;
    return this.record(item);
  }

  record(item) {
    if (!item || !item.key) return false;
    const callKind = detectCallKind(item.packageName, item.appName);
    const phoneNumber = sanitizePhoneNumber(item.phoneNumber || '') || extractPhoneNumber([item.callDisplayName, item.title, item.message]);
    const displayName = cleanCallerDisplayName({
      callDisplayName: item.callDisplayName,
      title: item.title,
      message: item.message,
      appName: item.appName,
      fallbackNumber: phoneNumber,
      callKind
    });
    const lastPhase = normalizeCallPhase(item.callPhase, item.title, item.message);
    const ts = Number(item.timestamp || item.receivedAt || Date.now());
    const notificationId = String(item.notificationId || '');
    const sourceId = String(item.sourceId || item.originDeviceId || '');

    if (
      notificationId === 'clipshare-sim-call' &&
      !phoneNumber &&
      (displayName === 'Unknown Caller' || displayName === 'Private Caller' ||
        displayName === 'Incoming phone call' || displayName === 'Outgoing phone call' || displayName === 'SIM phone call')
    ) {
      return false;
    }

    if (callKind === 'phone' && notificationId !== 'clipshare-sim-call') {
      this.calls = this.calls.filter(existing => !(
        existing.sourceId === sourceId &&
        existing.notificationId === 'clipshare-sim-call' &&
        Math.abs(ts - Number(existing.timestampMs || 0)) < 120_000
      ));
    }

    let idx = this.calls.findIndex(c => c.id === item.key);
    if (idx === -1 && displayName && displayName !== 'Unknown Caller' && displayName !== 'Private Caller') {
      idx = this.calls.findIndex(existing =>
        existing.sourceId === sourceId &&
        existing.callKind === callKind &&
        String(existing.displayName || '').toLowerCase() === displayName.toLowerCase() &&
        Math.abs(ts - Number(existing.timestampMs || 0)) < 20_000
      );
    }

    let nextRecord;
    if (idx !== -1) {
      const prev = this.calls.splice(idx, 1)[0];
      const keepOldName = (displayName === 'Unknown Caller' || displayName === 'Private Caller') &&
        prev.displayName !== 'Unknown Caller' && prev.displayName !== 'Private Caller';
      nextRecord = {
        ...prev,
        displayName: keepOldName ? prev.displayName : displayName,
        phoneNumber: phoneNumber || prev.phoneNumber || '',
        appIcon: item.appIcon || prev.appIcon || '',
        lastPhase,
        timestampMs: Math.max(Number(prev.timestampMs || 0), ts)
      };
    } else {
      nextRecord = {
        id: String(item.key),
        sourceId,
        sourceName: String(item.sourceName || 'Phone').slice(0, 100),
        notificationId,
        packageName: String(item.packageName || ''),
        appName: String(item.appName || (callKind === 'whatsapp' ? 'WhatsApp' : 'Phone')).slice(0, 120),
        callKind,
        displayName,
        phoneNumber,
        lastPhase,
        timestampMs: ts,
        appIcon: String(item.appIcon || '')
      };
    }

    this.calls.unshift(nextRecord);
    this.calls.sort((a, b) => Number(b.timestampMs || 0) - Number(a.timestampMs || 0));
    if (this.calls.length > this.limit) this.calls.length = this.limit;
    this.save();
    return true;
  }

  updatePhoneNumber(id, phoneNumber) {
    const cleaned = sanitizePhoneNumber(phoneNumber);
    if (!cleaned) return false;
    const idx = this.calls.findIndex(c => c.id === id);
    if (idx === -1) return false;
    this.calls[idx].phoneNumber = cleaned;
    this.save();
    return true;
  }

  clear() {
    this.calls = [];
    this.save();
  }
}

module.exports = {
  CallHistoryStore,
  sanitizePhoneNumber,
  extractPhoneNumber,
  detectCallKind,
  looksLikeCallOrMissed,
  cleanCallerDisplayName
};
