const express = require('express');
const screenshotDesktop = require('screenshot-desktop');
const os = require('os');
const fs = require('fs');
const path = require('path');
const { exec, execFile, spawn } = require('child_process');
// Clipboard helpers (avoids pkg C:\snapshot\...\clipboard_x86_64.exe ENOENT)
let clipboardMonitorText = null;
function readClipboard() {
  if (clipboardMonitorText !== null) return Promise.resolve(clipboardMonitorText);
  return new Promise((resolve) => {
    const command = '[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false); Get-Clipboard -Raw';
    execFile('powershell', ['-NoProfile', '-Command', command], { timeout: 2500, windowsHide: true, encoding: 'utf8' }, (err, stdout) => {
      if (err) console.warn(`[clipboard] read failed: ${err.message}`);
      resolve(err ? '' : (stdout || '').replace(/\r\n$/, ''));
    });
  });
}
function writeClipboard(text) {
  return new Promise((resolve, reject) => {
    const command = '$stream = [Console]::OpenStandardInput(); $buffer = New-Object System.IO.MemoryStream; $stream.CopyTo($buffer); $value = [System.Text.Encoding]::Unicode.GetString($buffer.ToArray()); Set-Clipboard -Value $value; $actual = Get-Clipboard -Raw; if ($actual -cne $value) { exit 2 }';
    const p = spawn('powershell', ['-Sta', '-NoProfile', '-Command', command], { windowsHide: true, stdio: ['pipe', 'ignore', 'pipe'] });
    let errorOutput = '';
    p.stderr.on('data', chunk => { errorOutput += String(chunk).slice(0, 1000); });
    p.on('error', reject);
    p.on('close', (code) => (code === 0 ? resolve() : reject(new Error(`Set-Clipboard failed (exit ${code}): ${errorOutput.trim()}`))));
    p.stdin.end(Buffer.from(String(text), 'utf16le'));
  });
}
const http = require('http');
const dgram = require('dgram');
const crypto = require('crypto');
const { PairingManager } = require('./pairing');
const { HistoryStore } = require('./history-store');
const { PhotoDismissals } = require('./photo-dismissals');
const { parseScreenMetrics } = require('./screen-info');
const { safeFileName, saveReceivedFile } = require('./received-file');
const { RemoteSessions } = require('./remote-sessions');
const { upsertDiscoveredPeer } = require('./device-registry');
const { getGroupConnectionState: resolveGroupConnectionState } = require('./group-connection-state');
const { NotificationStore, NotificationRelayQueue } = require('./notification-store');
const { CallHistoryStore, sanitizePhoneNumber } = require('./call-history-store');
const { notificationPresentation } = require('./notification-presentation');
const { callbackPayload } = require('./callback-payload');
const { EXTENSION_ROUTES, isLocalHost, originPolicy, validToken } = require('./local-auth');

const PORT = Number(process.env.NEARBIND_PORT || 52520);
const BUILD_ID = 'phase3-3.0.18';
const NOTCH_ON_STARTUP = process.argv.includes('--notch-on-startup');
const LOCAL_SESSION_TOKEN = crypto.randomBytes(32).toString('hex');

const { Phase3Settings } = require('./phase3-settings');
const desktopSettings = new Phase3Settings(path.join(process.env.NEARBIND_DATA_DIR || os.homedir(), '.nearbind_phase3_settings.json'));
let trayProc = null;
function startSystemTray() {
  if (trayProc) return;
  trayProc=spawn('powershell',['-Sta','-NoProfile','-ExecutionPolicy','Bypass','-File',path.join(appDir,'tray.ps1'),'-SessionToken',LOCAL_SESSION_TOKEN,'-Port',String(PORT),'-AppIcon',path.join(appDir,'icon.ico')],{windowsHide:true,stdio:'ignore'});
  trayProc.on('exit',()=>{trayProc=null;});
}

// Persistent Device ID
const CONFIG_PATH = path.join((process.env.NEARBIND_DATA_DIR || os.homedir()), '.clipshare_id');
let DEVICE_ID;
try {
  if (fs.existsSync(CONFIG_PATH)) {
    DEVICE_ID = fs.readFileSync(CONFIG_PATH, 'utf8').trim();
  } else {
    DEVICE_ID = require('crypto').randomUUID();
    fs.writeFileSync(CONFIG_PATH, DEVICE_ID, 'utf8');
  }
} catch (e) {
  DEVICE_ID = require('crypto').randomUUID();
}

const DEVICE_NAME = os.hostname() + " (PC)";
const OS_TYPE = 'windows';
const pairing = new PairingManager(path.join((process.env.NEARBIND_DATA_DIR || os.homedir()), '.nearbind_phase1_pairing.json'), DEVICE_ID, DEVICE_NAME, PORT);
const notificationStore = new NotificationStore(path.join((process.env.NEARBIND_DATA_DIR || os.homedir()), '.clipshare_notifications.json'));
const callHistoryStore = new CallHistoryStore(path.join((process.env.NEARBIND_DATA_DIR || os.homedir()), '.clipshare_recent_calls.json'), 5);
if (callHistoryStore.list().length === 0) {
  for (const item of notificationStore.list().slice().reverse()) {
    callHistoryStore.recordIfMissedOrCallNotification(item);
  }
}
const notificationRelayQueue = new NotificationRelayQueue(path.join((process.env.NEARBIND_DATA_DIR || os.homedir()), '.clipshare_notification_delivery.json'));
const remoteSessions = new RemoteSessions({ onRequest: pending => {
  console.log(`[remote] approval requested peer=${pending.peerId}`);
  emitNotchActivity({
    title: 'Remote Control Request',
    subtitle: `${pending.name} wants screen & input access`,
    kind: 'info'
  });
  toastIfNotNotch({ label: 'REMOTE CONTROL REQUEST', title: pending.name,
    body: 'Allow this trusted device to view and control this PC for five minutes?', glyph: 'E7F4',
    width: 440, height: 220, duration: 60000,
    resolveUrl: `http://127.0.0.1:${PORT}/api/remote/session/decide`, resolveId: pending.id,
    acceptLabel: 'Allow 5 min', rejectLabel: 'Decline' });
} });

// Deduplicate strictly by IP Address to prevent ghost devices
const discoveredPeers = new Map();
let lastCopiedText = "";
let latestClipboardText = "";
let latestClipboardSource = "This PC";

// Persistent trusted screenshot senders & transfer history for notch parity
const TRUSTED_SENDERS_FILE = path.join((process.env.NEARBIND_DATA_DIR || os.homedir()), '.clipshare_trusted.json');
const TRANSFERS_HISTORY_FILE = path.join((process.env.NEARBIND_DATA_DIR || os.homedir()), '.clipshare_transfers.json');
const trustedSenders = new Set();
let transferHistory = [];
const activeTransfers = new Map();
const transferCancellers = new Map();
let activitySeq = 0;
let latestActivity = null;
let activeCallKey = null;
const notificationEventOrder = new (require('./notification-event-order'))();

try {
  if (fs.existsSync(TRUSTED_SENDERS_FILE)) {
    const arr = JSON.parse(fs.readFileSync(TRUSTED_SENDERS_FILE, 'utf8'));
    if (Array.isArray(arr)) arr.forEach(s => { if (s) trustedSenders.add(String(s)); });
  }
} catch (e) {}

function saveTrustedSenders() {
  try {
    fs.writeFileSync(TRUSTED_SENDERS_FILE, JSON.stringify(Array.from(trustedSenders)), 'utf8');
  } catch (e) {}
}

try {
  if (fs.existsSync(TRANSFERS_HISTORY_FILE)) {
    const arr = JSON.parse(fs.readFileSync(TRANSFERS_HISTORY_FILE, 'utf8'));
    if (Array.isArray(arr)) transferHistory = arr.slice(0, 60);
  }
} catch (e) {}

function saveTransferHistory() {
  try {
    fs.writeFileSync(TRANSFERS_HISTORY_FILE, JSON.stringify(transferHistory.slice(0, 60)), 'utf8');
  } catch (e) {}
}

function recordTransfer(entry) {
  transferHistory.unshift({
    id: entry.id || `${Date.now()}-${Math.random().toString(36).slice(2, 7)}`,
    fileName: entry.fileName || 'file',
    direction: entry.direction || 'RECEIVED',
    peerName: entry.peerName || 'Network Peer',
    localPath: entry.localPath || null,
    targetId: entry.targetId || '',
    byteCount: Number(entry.byteCount) || 0,
    timestamp: entry.timestamp || Date.now(),
    status: entry.status || 'COMPLETED',
    statusMessage: entry.statusMessage || ''
  });
  if (transferHistory.length > 60) transferHistory.length = 60;
  saveTransferHistory();
}

function emitNotchActivity({ title, subtitle = '', kind = 'info', localPath = null, call = null, notification = null, systemNotification = true }) {
  const notice = require('./activity-notification').activityNotification({ title, subtitle, systemNotification });
  if (notice) showActivityNotification(notice);
  // Keep live call controls visible when unrelated notifications arrive.
  if (activeCallKey && kind !== 'call' && kind !== 'call-ended') return;
  activitySeq += 1;
  latestActivity = {
    seq: activitySeq,
    id: String(activitySeq),
    title: String(title || ''),
    subtitle: String(subtitle || ''),
    kind: String(kind || 'info'),
    localPath: localPath || null,
    call: call || null,
    notification: notification || null,
    time: Date.now()
  };
}

// Content-hash dedup: prevents broadcasting the same screenshot twice
function computeFileHash(filePath) {
  try {
    return crypto.createHash('sha256').update(fs.readFileSync(filePath)).digest('hex').slice(0, 16);
  } catch (e) { return ''; }
}
const broadcastedHashes = new Set();

const app = express();
app.use((req, res, next) => {
  if (isLocalRequest(req) && !isLocalHost(req.headers.host, PORT)) return res.status(403).json({ error: 'Invalid local Host' });
  const extensionHeader = req.headers['x-clipshare-extension'] === '1' ||
    (req.method === 'OPTIONS' && String(req.headers['access-control-request-headers'] || '').toLowerCase().includes('x-clipshare-extension')) ? '1' : '';
  const policy = originPolicy(req.headers.origin, req.path, PORT, extensionHeader);
  if (!policy.allowed) return res.status(403).json({ error: 'Cross-origin request denied' });
  if (policy.corsOrigin) {
    res.setHeader('Access-Control-Allow-Origin', policy.corsOrigin);
    res.setHeader('Vary', 'Origin');
    res.setHeader('Access-Control-Allow-Methods', 'GET, POST, OPTIONS');
    res.setHeader('Access-Control-Allow-Headers', 'Content-Type, X-ClipShare-Extension');
    res.setHeader('Access-Control-Allow-Private-Network', 'true');
  }
  if (req.method === 'OPTIONS') return res.status(204).end();
  next();
});

// In-memory terminal activity ring buffer for in-app Logcat / Activity Console
const activityLogs = [];
const MAX_ACTIVITY_LOGS = 300;
let activityLogSequence = 0;
function logActivity(text, level = 'info') {
  const time = new Date().toLocaleTimeString('en-GB', { hour12: false });
  const entry = { id: ++activityLogSequence, time, text, level };
  activityLogs.push(entry);
  if (activityLogs.length > MAX_ACTIVITY_LOGS) activityLogs.shift();
}

const origLog = console.log;
const origError = console.error;
const origWarn = console.warn;
const diagnosticLogFile = process.env.CLIPSHARE_LOG_FILE;
function writeDiagnosticLog(message) {
  if (!diagnosticLogFile) return;
  try { fs.appendFileSync(diagnosticLogFile, `${new Date().toISOString()} ${message}\n`); } catch (_) {}
}
console.log = function(...args) {
  try {
    const msg = args.map(a => typeof a === 'object' ? JSON.stringify(a) : String(a)).join(' ');
    logActivity(msg, 'info');
    writeDiagnosticLog(msg);
  } catch (e) {}
  origLog.apply(console, args);
};
console.error = function(...args) {
  try {
    const msg = args.map(a => typeof a === 'object' ? JSON.stringify(a) : String(a)).join(' ');
    logActivity(msg, 'error');
    writeDiagnosticLog(`ERROR ${msg}`);
  } catch (e) {}
  origError.apply(console, args);
};
console.warn = function(...args) {
  try {
    const msg = args.map(a => typeof a === 'object' ? JSON.stringify(a) : String(a)).join(' ');
    logActivity(msg, 'warn');
    writeDiagnosticLog(`WARN ${msg}`);
  } catch (e) {}
  origWarn.apply(console, args);
};
process.on('uncaughtException', (err) => {
  console.error('⚠️ Uncaught Exception:', err.message);
});
process.on('unhandledRejection', (reason) => {
  console.error('⚠️ Unhandled Rejection:', reason);
});
const Bonjour = require('bonjour-service');
const bonjour = new Bonjour();
app.use(express.json({ limit: '10mb', verify: (req, res, buffer) => {
  if (req.originalUrl.split('?')[0] === '/api/notifications/event') req.rawBody = Buffer.from(buffer);
} }));
app.use('/api/phone-mirror/frame', express.raw({ type: 'image/jpeg', limit: '3mb' }));

function isLocalRequest(req) {
  return ['127.0.0.1', '::1', '::ffff:127.0.0.1'].includes(req.socket.remoteAddress);
}
const LOCAL_PAIR_ROUTES = new Set(['/api/pair/state', '/api/pair/admin', '/api/pair/relinquish-admin', '/api/pair/invite',
  '/api/pair/respond', '/api/pair/confirm']);
const REMOTE_ROUTES = new Set(['/api/remote/session/stop','/api/devices', '/api/ring', '/api/clipboard', '/api/upload',
  '/api/group/devices', '/api/upload-screenshot', '/api/media', '/api/media/control', '/api/screen-frame',
  '/api/screen-info', '/api/input', '/api/pc-clipboard', '/api/pair/revoke',
  '/api/phone-mirror/frame', '/api/phone-mirror/stop', '/api/notifications/event', '/api/notifications/dismiss', '/api/call/action']);
const REMOTE_CONTROL_ROUTES = new Set(['/api/screen-frame', '/api/screen-info', '/api/input']);
const TARGET_RELAY_ROUTES = new Set(['/api/remote/session/stop','/api/media', '/api/media/control', '/api/screen-frame', '/api/screen-info',
  '/api/input', '/api/phone-mirror/frame', '/api/phone-mirror/stop', '/api/ring']);
app.use('/api', (req, res, next) => {
  const route = req.originalUrl.split('?')[0];
  if (req.method === 'GET' && route === '/api/ping') return next();
  if (req.method === 'POST' && ['/api/pair/request', '/api/pair/accept'].includes(route)) return next();
  if (req.method === 'POST' && route === '/api/pair/finalize') return next();
  if (isLocalRequest(req)) {
    if (validToken(req.headers['x-clipshare-session'], LOCAL_SESSION_TOKEN) ||
      (req.method === 'GET' && (route.endsWith('/preview') || route === '/api/phone-mirror/stream') && validToken(req.query.session, LOCAL_SESSION_TOKEN))) return next();
    if (EXTENSION_ROUTES.has(route) && req.headers['x-clipshare-extension'] === '1') return next();
    if (route === '/api/clipboard-history/events' && req.method === 'GET') return next();
    return res.status(403).json({ error: 'Local session token required' });
  }
  if (LOCAL_PAIR_ROUTES.has(route)) return res.status(403).json({ error: 'Local pairing UI only' });
  if (!REMOTE_ROUTES.has(route)) return res.status(403).json({ error: 'Local app action only' });
  if (!pairing.verify(req.headers, req.method, route)) return res.status(403).json({ error: 'Device is not paired or request proof is invalid' });
  req.pairedDeviceId = String(req.headers['x-clipshare-id']);
  const relayTargetId = String(req.headers['x-clipshare-target-id'] || '').trim();
  if (relayTargetId && relayTargetId !== DEVICE_ID && TARGET_RELAY_ROUTES.has(route)) {
    if (pairing.role !== 'admin') return res.status(403).json({ error: 'Only group admin may relay targeted requests' });
    if (!pairing.isTrusted(relayTargetId)) return res.status(403).json({ error: 'Target device is not trusted in this group' });
    const targetPeer = deduplicatedPeerList().find(p => p.id === relayTargetId);
    if (!targetPeer) return res.status(502).json({ error: 'Target device offline' });
    const payloadBuf = req.method === 'GET'
      ? Buffer.alloc(0)
      : (Buffer.isBuffer(req.body) ? req.body : (req.body && Object.keys(req.body).length ? Buffer.from(JSON.stringify(req.body), 'utf8') : Buffer.alloc(0)));
    const originId = String(req.headers['x-clipshare-origin-id'] || req.pairedDeviceId || '').trim();
    const originName = String(
      req.headers['x-clipshare-origin-name'] ||
      req.headers['x-clipshare-device-name'] ||
      discoveredPeers.get(req.pairedDeviceId)?.name ||
      originId
    ).slice(0, 100);
    const headers = {
      ...pairing.sign(targetPeer.id, req.method, route),
      'X-ClipShare-Group-Relay': DEVICE_ID,
      'X-ClipShare-Origin-Id': originId,
      'X-ClipShare-Origin-Name': originName
    };
    if (req.headers['content-type']) headers['Content-Type'] = req.headers['content-type'];
    if (payloadBuf.length > 0) headers['Content-Length'] = payloadBuf.length;
    if (req.headers['x-clipshare-device-name']) headers['X-ClipShare-Device-Name'] = req.headers['x-clipshare-device-name'];
    const fwd = http.request({ hostname: targetPeer.address || targetPeer.host, port: targetPeer.port, path: req.originalUrl,
      method: req.method, timeout: 4500, headers }, upstream => {
      const chunks = [];
      upstream.on('data', chunk => chunks.push(chunk));
      upstream.on('end', () => {
        const ct = upstream.headers['content-type'];
        if (ct) res.setHeader('Content-Type', ct);
        res.status(upstream.statusCode || 200).send(Buffer.concat(chunks));
      });
    });
    fwd.on('error', err => res.status(502).json({ error: `Relay failed: ${err.message}` }));
    fwd.on('timeout', () => fwd.destroy(new Error('timeout')));
    fwd.end(payloadBuf);
    return;
  }
  if (REMOTE_CONTROL_ROUTES.has(route)) {
    const isRelayedOrigin = Boolean(req.headers['x-clipshare-group-relay'] && req.headers['x-clipshare-origin-id']);
    const requesterId = isRelayedOrigin ? String(req.headers['x-clipshare-origin-id']).trim() : req.pairedDeviceId;
    const peer = discoveredPeers.get(requesterId) || groupMembersCache.find(m => m.id === requesterId);
    req.remoteRequesterId = requesterId;
    const requesterName = (isRelayedOrigin && req.headers['x-clipshare-origin-name']) || peer?.name || requesterId;
    const consent = remoteSessions.request(requesterId, requesterName);
    if (!consent.allowed) {
      if (consent.busy) return res.status(409).json({ error: `Another peer is already using this PC (${consent.owner?.name || 'trusted device'})` });
      return res.status(403).json({ error: consent.denied ? 'remote_control_denied' : 'remote_control_approval_required' });
    }
  }
  next();
});

app.post('/api/remote/session/stop', (req,res)=>{ remoteSessions.end(req.pairedDeviceId || '');res.json({status:'stopped'}); });
app.post('/api/window/open',(req,res)=>{notchActive=false;if(process.env.NEARBIND_HEADLESS!=='1')restoreMainWindow(true);res.json({status:'opened'});});
app.get('/api/settings',(req,res)=>res.json(desktopSettings.value));
app.post('/api/settings',async(req,res)=>{
  if(typeof req.body?.launchAtLogin!=='boolean')return res.status(400).json({error:'launchAtLogin must be boolean'});
  const enable=req.body.launchAtLogin;
  try {
    if(process.env.NEARBIND_HEADLESS!=='1')await new Promise((resolve,reject)=>{
      const command=process.pkg ? `"${process.execPath}" --app-window` : `"${process.execPath}" "${__filename}"`;
      const literal=command.replace(/'/g,"''");
      const script=enable ? `New-Item -Path 'HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\Run' -Force | Out-Null; Set-ItemProperty -Path 'HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\Run' -Name NearBindPhase3 -Value '${literal}'` : `Remove-ItemProperty -Path 'HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\Run' -Name NearBindPhase3 -ErrorAction SilentlyContinue`;
      execFile('powershell',['-NoProfile','-Command',script],{windowsHide:true},err=>err?reject(err):resolve());
    });
    res.json(desktopSettings.save(enable));
  }catch(error){res.status(500).json({error:error.message});}
});

app.get('/api/remote/session', (req, res) => res.json(remoteSessions.snapshot()));
app.post('/api/remote/session/decide', (req, res) => {
  const decision = remoteSessions.decide(String(req.body?.id || ''), req.body?.accept === true);
  if (!decision) return res.status(404).json({ error: 'Request expired or unavailable' });
  console.log(`[remote] ${decision.accepted ? 'approved' : 'declined'} peer=${decision.peerId}`);
  res.json({ status: decision.accepted ? 'approved' : 'declined' });
});
app.post('/api/remote/session/revoke', (req, res) => {
  remoteSessions.revoke(String(req.body?.peerId || ''));
  res.json({ status: 'revoked' });
});

app.get('/api/pair/state', (req, res) => res.json(pairing.snapshot()));
app.post('/api/pair/admin', (req, res) => {
  try { pairing.becomeAdmin(); res.json(pairing.snapshot()); }
  catch (error) { res.status(409).json({ error: error.message }); }
});
app.post('/api/pair/relinquish-admin', async (req, res) => {
  try { await pairing.relinquishAdmin(); res.json(pairing.snapshot()); }
  catch (error) { res.status(409).json({ error: error.message }); }
});
app.post('/api/pair/invite', async (req, res) => {
  const peer = discoveredPeers.get(String(req.body && req.body.peerId));
  try { res.json({ requestId: await pairing.invite(peer), status: 'waiting_for_acceptance' }); }
  catch (error) { res.status(409).json({ error: error.message }); }
});
app.post('/api/pair/request', (req, res) => {
  try {
    pairing.receiveRequest(req.body, req.socket.remoteAddress);
    const reqName = String(req.body?.name || 'Nearby device').slice(0, 80);
    emitNotchActivity({ title: 'Trust Request', subtitle: `${reqName} wants to join your group`, kind: 'info' });
    res.json({ status: 'pending_user_approval' });
  }
  catch (error) { res.status(409).json({ error: error.message }); }
});
app.post('/api/pair/respond', async (req, res) => {
  try {
    if (req.body && req.body.accept === false) { pairing.decline(); return res.json({ status: 'declined' }); }
    res.json({ status: 'waiting_for_admin', code: await pairing.accept() });
  } catch (error) { res.status(409).json({ error: error.message }); }
});
app.post('/api/pair/accept', (req, res) => {
  try {
    pairing.receiveAccept(req.body, req.socket.remoteAddress);
    emitNotchActivity({ title: 'Pairing Code Ready', subtitle: 'Confirm the 6-digit code to connect', kind: 'info' });
    res.json({ status: 'awaiting_code_confirmation' });
  }
  catch (error) { res.status(409).json({ error: error.message }); }
});
app.post('/api/pair/confirm', async (req, res) => {
  try { await pairing.confirm(String(req.body && req.body.requestId)); res.json({ status: 'paired' }); }
  catch (error) { res.status(409).json({ error: error.message }); }
});
app.post('/api/pair/finalize', (req, res) => {
  try { pairing.finalize(String(req.body && req.body.requestId), req.headers); res.json({ status: 'paired' }); }
  catch (error) { res.status(403).json({ error: error.message }); }
});
app.post('/api/pair/revoke', async (req, res) => {
  try {
    const id = isLocalRequest(req) ? String(req.body && req.body.peerId) : req.pairedDeviceId;
    if (isLocalRequest(req)) await pairing.revoke(id);
    else pairing.receiveRevoke(id);
    remoteSessions.revoke(id);
    res.json({ status: 'revoked' });
  } catch (error) { res.status(400).json({ error: error.message }); }
});

app.get('/api/activity-logs', (req, res) => {
  const since = Number(req.query.since) || 0;
  const filtered = since > 0 ? activityLogs.filter(l => l.id > since) : activityLogs;
  res.json(filtered);
});

app.post('/api/activity-logs/clear', (req, res) => {
  activityLogs.length = 0;
  res.json({ status: 'cleared' });
});

const appDir = process.pkg ? path.dirname(process.execPath) : __dirname;
const UI_HTML = fs.readFileSync(path.join(process.pkg ? __dirname : appDir, 'public', 'index.html'), 'utf8');
app.get('/transfer-progress.js', (req, res) => {
  res.type('application/javascript').send(fs.readFileSync(path.join(process.pkg ? __dirname : appDir, 'public', 'transfer-progress.js'), 'utf8'));
});

// --- Native Windows toast (borderless WPF window, bottom-right) ---
const TOAST_SCRIPT = path.join(appDir, 'toast.ps1');
let currentToast = null;

function showNativeToast(opts) {
  if (process.env.NEARBIND_HEADLESS === '1') return;
  if (!fs.existsSync(TOAST_SCRIPT)) return;
  try {
    // Replace any toast already on screen so notifications never stack
    if (currentToast && !currentToast.killed) {
      try { currentToast.kill(); } catch (e) {}
    }
    const args = [
      '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', TOAST_SCRIPT,
      '-Label', String(opts.label || ''),
      '-Title', String(opts.title || ''),
      '-GlyphHex', String(opts.glyph || 'E794'),
      '-Width', String(opts.width || 400),
      '-Height', String(opts.height || 96),
      '-DurationMs', String(opts.duration || 4000)
    ];
    args.push('-SessionToken', LOCAL_SESSION_TOKEN);

    let bodyArg = String(opts.body || '');
    let bodyFile = null;
    if (Buffer.byteLength(bodyArg) > 2000) {
      const tmpPath = path.join(os.tmpdir(), `clipshare_toast_body_${Date.now()}.txt`);
      try {
        fs.writeFileSync(tmpPath, bodyArg, 'utf8');
        bodyFile = tmpPath;
        setTimeout(() => { try { fs.unlinkSync(tmpPath); } catch (e) {} }, (opts.duration || 4000) + 1000);
      } catch (e) {
        console.log(`Toast body file failed: ${e.message}`);
      }
    }

    if (bodyFile) {
      args.push('-BodyFile', bodyFile);
    } else {
      args.push('-Body', bodyArg);
    }

    if (opts.resolveUrl) {
      args.push('-ResolveUrl', String(opts.resolveUrl));
      args.push('-ResolveId', String(opts.resolveId || ''));
      if (opts.acceptLabel) args.push('-AcceptLabel', String(opts.acceptLabel));
      if (opts.rejectLabel) args.push('-RejectLabel', String(opts.rejectLabel));
    }
    currentToast = spawn('powershell', args, {
      windowsHide: true,
      stdio: 'ignore',
      detached: false
    });
    currentToast.on('error', () => {});
    currentToast.unref();
  } catch (e) {
    console.log(`Toast failed: ${e.message}`);
  }
}

function toastIfNotNotch(opts) {
  // Ordinary activities use Windows Notification Center. Keep actionable prompts.
  if (!notchActive && opts.resolveUrl) {
    showNativeToast(opts);
  }
}

// --- Notification text formatters (200-400 char bodies) ---

function formatTextNotificationBody(senderName, text) {
  const trimmed = String(text).trim();
  const preview = trimmed.length > 200 ? trimmed.slice(0, 200).trim() + '...' : trimmed;
  const intro = `Copied from ${senderName}:`;
  const outro = ' — Copied to your Windows clipboard.';
  let body = `${intro} ${preview}${outro}`;
  if (body.length > 400) {
    const keep = Math.max(0, 400 - intro.length - outro.length - 3);
    body = `${intro} ${trimmed.slice(0, keep).trim()}...${outro}`;
  }
  return body;
}

function formatScreenshotNotificationBody(senderName, fileName) {
  const intro = `Incoming screenshot from ${senderName}:`;
  const outro = ' — Tap Save to download to your PC.';
  let body = `${intro} ${fileName}${outro}`;
  if (body.length > 400) {
    const keep = Math.max(0, 400 - intro.length - outro.length - 3);
    body = `${intro} ${fileName.slice(0, keep)}...${outro}`;
  }
  return body;
}

app.get('/', (req, res) => {
  if (!isLocalRequest(req)) return res.status(403).end();
  res.set('Cache-Control', 'no-store, no-cache, must-revalidate, private');
  res.set('Pragma', 'no-cache');
  res.set('Expires', '0');
  res.type('html').send(UI_HTML.replace('__CLIPSHARE_SESSION_TOKEN__', LOCAL_SESSION_TOKEN));
});

app.get('/icon.png', (req, res) => {
  const iconPath = path.join(appDir, 'public', 'icon.png');
  if (fs.existsSync(iconPath)) {
    res.sendFile(iconPath);
  } else {
    res.status(404).end();
  }
});

function ipv4ToNumber(address) {
  const parts = String(address || '').split('.').map(Number);
  if (parts.length !== 4 || parts.some(part => !Number.isInteger(part) || part < 0 || part > 255)) return null;
  return parts.reduce((value, part) => ((value * 256) + part) >>> 0, 0) >>> 0;
}

function numberToIPv4(value) {
  const n = value >>> 0;
  return `${(n >>> 24) & 255}.${(n >>> 16) & 255}.${(n >>> 8) & 255}.${n & 255}`;
}

function getLocalIPv4Targets() {
  const targets = new Set();
  const interfaces = os.networkInterfaces();
  for (const name of Object.keys(interfaces)) {
    // Virtual tunnel adapters commonly expose large subnets but are not the
    // local Wi-Fi/Ethernet segment where ClipShare peers are advertised.
    if (/^(vEthernet|vgate|VMware|VirtualBox|Loopback|Docker|WSL|Tailscale|WireGuard)/i.test(name)) continue;
    for (const net of interfaces[name]) {
      if ((net.family !== 'IPv4' && net.family !== 4) || net.internal || String(net.address).startsWith('169.254.')) continue;
      const address = ipv4ToNumber(net.address);
      const rawMask = ipv4ToNumber(net.netmask) ?? 0xffffff00;
      if (address === null) continue;
      const network = (address & rawMask) >>> 0;
      const broadcast = (network | (~rawMask)) >>> 0;
      let hostCount = broadcast - network - 1;

      // mDNS handles large routed LANs. For subnet probing, cap work and scan
      // the /24 containing this adapter instead of flooding a /16 network.
      let firstHost = network + 1;
      let lastHost = broadcast - 1;
      if (hostCount > 1022 || hostCount < 1) {
        const local24 = (address & 0xffffff00) >>> 0;
        firstHost = local24 + 1;
        lastHost = local24 + 254;
        hostCount = 254;
      }

      for (let host = firstHost; host <= lastHost; host++) {
        const ip = numberToIPv4(host);
        if (ip === net.address) continue;
        // Bonjour and manual IP handle non-default ports; the periodic fallback
        // probes only the standard port to avoid tripling LAN traffic.
        targets.add(`${ip}:${PORT}`);
      }
    }
  }
  return Array.from(targets, value => {
    const splitAt = value.lastIndexOf(':');
    return [value.slice(0, splitAt), Number(value.slice(splitAt + 1))];
  });
}

const CANDIDATE_PORTS = [52520, 52521, 52522];

function removePeerByEndpoint(ip, port) {
  for (const [key, peer] of discoveredPeers.entries()) {
    if (peer.address === ip && peer.port === port) {
      discoveredPeers.delete(key);
    }
  }
}

const activeDiscoveryRequests = new Set();
function probeHost(ip, port = 52520, retries = 0) {
  return new Promise((resolve) => {
    const attempt = (remaining) => {
      let completed = false;
      let request;
      const finish = (found) => {
        if (completed) return;
        completed = true;
        activeDiscoveryRequests.delete(request);
        if (!found && remaining > 0) attempt(remaining - 1);
        else resolve(found);
      };
      request = http.get({ hostname: ip, port, path: '/api/ping', timeout: 900 }, (response) => {
        if (response.statusCode !== 200) { response.resume(); finish(false); return; }
        let body = '';
        response.on('data', chunk => { if (body.length < 4096) body += chunk; });
        response.on('end', () => {
          try {
            const info = JSON.parse(body);
            if (!info.id || info.id === DEVICE_ID) { finish(false); return; }
            const peerPort = Number(info.port) || port;
            // A reinstalled peer can answer from the same endpoint with a new
            // UUID. Keep the identity returned by the current ping only.
            upsertDiscoveredPeer(discoveredPeers, {
              id: String(info.id), name: info.name || `Device (${ip})`,
              os: info.os || 'unknown', address: ip, port: peerPort,
              lastSeen: Date.now()
            });
            pairing.refreshPeerEndpoint(String(info.id), info.name, ip, peerPort);
            finish(true);
          } catch (error) { finish(false); }
        });
        response.on('error', () => finish(false));
      });
      activeDiscoveryRequests.add(request);
      request.on('error', () => finish(false));
      request.on('timeout', () => { request.destroy(); finish(false); });
    };
    attempt(retries);
  });
}

let scanInProgress = false;
let lastSubnetScan = 0;
let discoveryStopped = false;
let rescanAfterCurrent = false;
let discoveryGeneration = 0;
const SUBNET_SCAN_INTERVAL = 300000;
async function scanLocalSubnet(force = false) {
  if (discoveryStopped || scanInProgress) return false;
  if (Date.now() - lastSubnetScan < (force ? 15000 : SUBNET_SCAN_INTERVAL)) return false;
  scanInProgress = true;
  lastSubnetScan = Date.now();
  const generation = discoveryGeneration;
  const start = Date.now();
  const targets = getLocalIPv4Targets();
  const initialCount = discoveredPeers.size;
  let discovered = 0;
  let failures = 0;
  let cursor = 0;
  console.log(`[discovery] scan started interfaces=${Object.keys(os.networkInterfaces()).length} targets=${targets.length}`);
  try {
    const workers = Array.from({ length: Math.min(32, targets.length) }, async () => {
      while (!discoveryStopped && generation === discoveryGeneration && cursor < targets.length) {
        const [ip, port] = targets[cursor++];
        if (await probeHost(ip, port)) discovered++;
        else failures++;
      }
    });
    await Promise.all(workers);
    console.log(`[discovery] scan ${discoveryStopped || generation !== discoveryGeneration ? 'cancelled' : 'completed'} targets=${cursor} responses=${discovered} devices=${discoveredPeers.size} new=${Math.max(0, discoveredPeers.size - initialCount)} timeouts_or_failures=${failures} duration_ms=${Date.now() - start}`);
  } catch (error) {
    console.error(`[discovery] scan failed reason=${error.message}`);
  } finally {
    scanInProgress = false;
    if (rescanAfterCurrent && !discoveryStopped) {
      rescanAfterCurrent = false;
      lastSubnetScan = 0;
      setImmediate(() => scanLocalSubnet());
    }
  }
  return true;
}

// --- REST Endpoints ---
app.get('/api/ping', (req, res) => {
  res.json({
    status: 'ok',
    id: DEVICE_ID,
    name: DEVICE_NAME,
    os: OS_TYPE,
    port: PORT,
    localIp: getLocalIPv4(),
    version: 1,
    appVersion: '3.0.18',
    buildId: BUILD_ID,
    capabilities: { files: true, groups: true, pcScreen: true, pcInput: true, notch: true, mediaControl: true, notifications: true, phoneProjection: true }
  });
});

app.get('/api/devices', (req, res) => {
  const nearby = Array.from(discoveredPeers.values()).map(peer => ({ ...peer, online: true }));
  if (isLocalRequest(req)) {
    const ids = new Set(nearby.map(peer => peer.id));
    for (const peer of pairing.peers.values()) if (!ids.has(peer.id)) {
      nearby.push({ id: peer.id, name: peer.name, os: 'device', address: peer.host, port: peer.port || PORT, online: false });
    }
  }
  res.json((isLocalRequest(req) ? nearby : nearby.filter(p => pairing.isTrusted(p.id)))
    .map(p => ({ ...p, trusted: pairing.isTrusted(p.id) })));
});

let groupMembersCache = [];
function getEffectiveGroupMembers() {
  if (pairing.role === 'admin') {
    const members = [{ id: DEVICE_ID, name: DEVICE_NAME, os: OS_TYPE, online: true }];
    for (const peer of pairing.peers.values()) {
      const active = discoveredPeers.get(peer.id);
      members.push({ id: peer.id, name: active?.name || peer.name, os: active?.os || 'device', online: !!active });
    }
    return members;
  }
  if (pairing.role === 'member') return groupMembersCache;
  return [];
}

function refreshGroupMembersFromAdmin() {
  if (pairing.role !== 'member' || !pairing.adminId) {
    groupMembersCache = [];
    return Promise.resolve([]);
  }
  const stored = pairing.peers.get(pairing.adminId);
  const adminPeer = discoveredPeers.get(pairing.adminId) || (stored ? { id: stored.id, address: stored.host, port: stored.port } : null);
  if (!adminPeer || !(adminPeer.address || adminPeer.host)) return Promise.resolve(groupMembersCache);
  return new Promise(resolve => {
    const req = http.request({
      hostname: adminPeer.address || adminPeer.host,
      port: adminPeer.port || PORT,
      path: '/api/group/devices',
      method: 'GET',
      timeout: 2500,
      headers: pairing.sign(pairing.adminId, 'GET', '/api/group/devices')
    }, response => {
      let body = '';
      response.on('data', c => { if (body.length < 65536) body += c; });
      response.on('end', () => {
        if (response.statusCode === 200) {
          try {
            const parsed = JSON.parse(body);
            if (Array.isArray(parsed)) groupMembersCache = parsed.filter(m => m && m.id && m.id !== DEVICE_ID);
          } catch (_) {}
        }
        resolve(groupMembersCache);
      });
    });
    req.on('error', () => resolve(groupMembersCache));
    req.on('timeout', () => { req.destroy(); resolve(groupMembersCache); });
    req.end();
  });
}

app.get('/api/group/devices', (req, res) => {
  if (pairing.role !== 'admin') return res.status(409).json({ error: 'Group directory is available from its admin' });
  const members = getEffectiveGroupMembers();
  res.setHeader('Cache-Control', 'no-store');
  res.json(members);
});

app.get('/api/group/members', async (req, res) => {
  if (pairing.role === 'member') await refreshGroupMembersFromAdmin();
  res.setHeader('Cache-Control', 'no-store');
  res.json(getEffectiveGroupMembers());
});

// Notification events use the same paired-device proof as all other remote actions.
// The admin is the only relay; senders never receive their own notification.
app.get('/api/notifications', (req, res) => {
  const q = String(req.query.q || '').trim().toLowerCase();
  if (req.query.count === '1') return res.json({ count: notificationStore.list().length });
  const items = notificationStore.list().filter(item => !q || `${item.appName} ${item.title} ${item.message} ${item.sourceName}`.toLowerCase().includes(q));
  res.setHeader('Cache-Control', 'no-store');
  res.json(items);
});

app.post('/api/notifications/read', (req, res) => {
  const key = String(req.body?.key || '');
  const read = req.body?.read !== false;
  if (!notificationStore.markRead(key, read)) return res.status(404).json({ error: 'Notification not found or already updated' });
  res.json({ status: read ? 'read' : 'unread' });
});

app.post('/api/notifications/event', async (req, res) => {
  const event = req.body || {};
  const senderId = req.pairedDeviceId;
  const originId = String(event.originDeviceId || '');
  const notificationId = String(event.notificationId || '');
  const action = event.action === 'remove' ? 'remove' : event.action === 'dismiss' ? 'dismiss' : event.action === 'upsert' ? 'upsert' : '';
  if (!pairing.verifyPayload(senderId, req.headers['x-clipshare-content-signature'], req.rawBody))
    return res.status(403).json({ error: 'Notification content proof is invalid' });
  if (!originId || !notificationId || notificationId.length > 96 || !action ||
      String(event.appIcon || '').length > 110000 || String(event.message || '').length > 4000 ||
      String(event.title || '').length > 300 || String(event.appName || '').length > 120) {
    return res.status(400).json({ error: 'Invalid notification event' });
  }
  if (pairing.role === 'admin' && (originId !== senderId || !pairing.isTrusted(originId))) {
    return res.status(403).json({ error: 'Only the notification source may submit events to the group admin' });
  }
  if (pairing.role !== 'admin' && senderId !== pairing.adminId) {
    return res.status(403).json({ error: 'Notification relay is not the trusted group admin' });
  }
  const bodyTargets = Array.isArray(event.targetIds) ? event.targetIds.map(String).filter(Boolean) : [];
  const targets = new Set(bodyTargets);
  const key = `${originId}:${notificationId}`;
  if (!notificationEventOrder.accept(key, event)) return res.json({ status: 'already-accepted' });
  const enriched = { ...event, key, sourceId: originId,
    sourceName: String(event.originDeviceName || discoveredPeers.get(originId)?.name || originId).slice(0, 100),
    receivedAt: Date.now() };
  const deliverLocally = targets.size === 0 || targets.has(DEVICE_ID);
  if (deliverLocally) {
    if (action === 'remove' || action === 'dismiss') {
      const previous = notificationStore.list().find(item => item.key === key);
      notificationStore.remove(key); removeMirroredNotificationToast(key);
      if (previous?.callNotification === true) {
        if (activeCallKey === key) {
          activeCallKey = null;
          emitNotchActivity({ title: `${previous.appName || 'Phone'} call status unavailable`, subtitle: 'Call notification removed on phone', kind: 'call-ended', systemNotification: false });
        }
      } else if (!activeCallKey) {
        // Dismissal is silent; a delayed removal must not create a new popup.
      }
    } else {
      notificationStore.upsert(enriched);
      callHistoryStore.recordIfMissedOrCallNotification(enriched);
      const presentLive = await notificationSourceConnected(originId);
      if (presentLive) {
      showMirroredNotification(enriched);
      const safeCallActions = event.callNotification === true && Array.isArray(event.callActions)
        ? event.callActions.filter(action => action && ['answer', 'decline', 'mute', 'unmute', 'end'].includes(action.id)).map(action => ({ id: action.id, label: String(action.label || action.id).slice(0, 24) }))
        : [];
      const callPhase = ['incoming', 'outgoing', 'connecting', 'active'].includes(event.callPhase) ? event.callPhase : 'connecting';
      const startedAt = callPhase === 'active' ? Number(event.callStartedAt) || 0 : 0;
      const call = event.callNotification === true && event.callPhase !== 'ended' ? { sourceId: originId, notificationId, actions: safeCallActions, phase: callPhase, startedAt } : null;
      if (call) activeCallKey = key;
      else if (activeCallKey === key) activeCallKey = null;
      const appName = String(event.appName || 'Phone').slice(0, 60);
      const caller = String(event.callDisplayName || event.title || '').trim();
      const subtitle = caller && caller !== 'New notification'
        && caller.toLowerCase() !== appName.toLowerCase() ? caller.slice(0, 100)
        : safeCallActions.some(action => ['answer', 'decline'].includes(action.id)) ? 'Tap to respond on your phone' : 'Open your phone to answer';
      const endedCall = event.callNotification === true && event.callPhase === 'ended';
      if (!call && !endedCall) {
        emitNotchActivity({ ...notificationPresentation(enriched), systemNotification: false });
      } else {
        emitNotchActivity({ title: endedCall ? `${appName} call ended` : (callPhase === 'active' ? `${appName} call in progress` : callPhase === 'outgoing' ? `Calling with ${appName}` : callPhase === 'connecting' ? `Connecting ${appName} call` : `Incoming ${appName} call`),
          subtitle, kind: endedCall ? 'call-ended' : 'call', call, systemNotification: false });
      }
      }
    }
  }
  let relayed = 0;
  if (pairing.role === 'admin') {
    const relayEvent = { ...event, action: action === 'dismiss' ? 'remove' : action, targetIds: [...targets] };
    relayed = await relayNotificationEvent(relayEvent, originId, targets);
  }
  res.json({ status: 'accepted', deliveredLocally: deliverLocally, relayed });
});

app.post('/api/notifications/dismiss', async (req, res) => {
  const srcParam = String(req.body?.sourceId || '');
  const nidParam = String(req.body?.notificationId || '');
  const key = String(req.body?.key || (srcParam && nidParam ? `${srcParam}:${nidParam}` : ''));
  const item = notificationStore.list().find(entry => entry.key === key);
  if (!item) {
    if (pairing.role === 'member' && pairing.adminId) {
      const adminPeer = deduplicatedPeerList().find(p => p.id === pairing.adminId);
      if (adminPeer) {
        const body = Buffer.from(JSON.stringify(req.body || {}), 'utf8');
        const hdrs = { 'Content-Type': 'application/json', 'Content-Length': body.length, ...pairing.sign(adminPeer.id, 'POST', '/api/notifications/dismiss') };
        const reqAdmin = http.request({ hostname: adminPeer.address || adminPeer.host, port: adminPeer.port, path: '/api/notifications/dismiss', method: 'POST', timeout: 4500, headers: hdrs }, r => r.resume());
        reqAdmin.on('error', () => {}); reqAdmin.end(body);
        return res.json({ status: 'relayed_to_admin' });
      }
    }
    if (pairing.role === 'admin' && srcParam && nidParam && pairing.isTrusted(srcParam)) {
      const event = { action: 'dismiss', notificationId: nidParam, originDeviceId: srcParam, originDeviceName: srcParam, targetIds: [] };
      const source = deduplicatedPeerList().find(peer => peer.id === srcParam);
      let sourceReached = false;
      if (source) sourceReached = await postNotificationEvent(source, event);
      if (!sourceReached) notificationRelayQueue.enqueue(srcParam, event);
      await relayNotificationEvent({ ...event, action: 'remove' }, srcParam, new Set());
      return res.json({ status: 'dismissed', sourceReached });
    }
    return res.status(404).json({ error: 'Notification not found' });
  }
  notificationStore.remove(key); removeMirroredNotificationToast(key);
  const event = { action: 'dismiss', notificationId: item.notificationId, originDeviceId: item.sourceId,
    originDeviceName: item.sourceName, targetIds: [] };
  let sourceReached = false;
  if (pairing.role === 'member' && !pairing.isTrusted(item.sourceId) && pairing.adminId) {
    const stored = pairing.peers.get(pairing.adminId);
    const adminPeer = deduplicatedPeerList().find(p => p.id === pairing.adminId) || (stored ? { id: stored.id, address: stored.host, port: stored.port } : null);
    if (adminPeer) {
      const body = Buffer.from(JSON.stringify({ key, sourceId: item.sourceId, notificationId: item.notificationId }), 'utf8');
      const hdrs = { 'Content-Type': 'application/json', 'Content-Length': body.length, ...pairing.sign(adminPeer.id, 'POST', '/api/notifications/dismiss') };
      const reqAdmin = http.request({ hostname: adminPeer.address || adminPeer.host, port: adminPeer.port, path: '/api/notifications/dismiss', method: 'POST', timeout: 4500, headers: hdrs }, r => r.resume());
      reqAdmin.on('error', () => {}); reqAdmin.end(body);
      sourceReached = true;
    }
  } else if (pairing.isTrusted(item.sourceId)) {
    const source = deduplicatedPeerList().find(peer => peer.id === item.sourceId);
    if (source) sourceReached = await postNotificationEvent(source, event);
    if (!sourceReached && pairing.role === 'admin') notificationRelayQueue.enqueue(item.sourceId, event);
  }
  if (pairing.role === 'admin') await relayNotificationEvent({ ...event, action: 'remove' }, item.sourceId, new Set());
  res.json({ status: 'dismissed', sourceReached });
});

app.post('/api/notifications/clear', (req, res) => {
  const removed = notificationStore.list();
  notificationStore.clear();
  activeCallKey = null;
  for (const item of removed) removeMirroredNotificationToast(item.key);
  res.json({ status: 'cleared', count: removed.length });
});

app.post('/api/call/action', async (req, res) => {
  const sourceId = String(req.body?.sourceId || '');
  const notificationId = String(req.body?.notificationId || '');
  const action = String(req.body?.action || '');
  if (!sourceId || sourceId.length > 128 || !notificationId || notificationId.length > 96 || !['answer', 'decline', 'mute', 'unmute', 'end'].includes(action))
    return res.status(400).json({ error: 'Invalid call action' });
  const item = notificationStore.list().find(entry => entry.sourceId === sourceId && entry.notificationId === notificationId);
  const actionAvailable = item
    ? (item.callNotification === true && Array.isArray(item.callActions) && item.callActions.some(value => value?.id === action))
    : (pairing.role === 'admin' && !isLocalRequest(req));
  if (!actionAvailable) return res.status(409).json({ error: 'This call action is no longer available' });
  if (!pairing.isTrusted(sourceId) && !(pairing.role === 'member' && pairing.adminId)) return res.status(403).json({ error: 'Call source is no longer trusted' });
  const peer = deduplicatedPeerList().find(candidate => candidate.id === sourceId)
    || (pairing.role === 'member' && pairing.adminId ? deduplicatedPeerList().find(c => c.id === pairing.adminId) : null);
  if (!peer) return res.status(503).json({ error: 'The phone is currently offline' });
  const route = '/api/call/action';
  const body = Buffer.from(JSON.stringify(peer.id === sourceId ? { notificationId, action } : { sourceId, notificationId, action }), 'utf8');
  const headers = { 'Content-Type': 'application/json', 'Content-Length': body.length, ...pairing.sign(peer.id, 'POST', route) };
  const delivered = await new Promise(resolve => {
    const request = http.request({ hostname: peer.address || peer.host, port: peer.port, path: route, method: 'POST', timeout: 4500, headers }, response => {
      let responseBody = '';
      response.setEncoding('utf8'); response.on('data', chunk => { responseBody += chunk; });
      response.on('end', () => resolve({ ok: response.statusCode >= 200 && response.statusCode < 300, status: response.statusCode, body: responseBody }));
    });
    request.on('error', error => resolve({ ok: false, status: 0, body: error.message }));
    request.on('timeout', () => request.destroy(new Error('timeout')));
    request.end(body);
  });
  if (!delivered.ok) return res.status(delivered.status || 502).json({ error: delivered.body || 'Phone could not perform this call action' });
  res.json({ status: 'action_sent', action });
});

app.get('/api/calls', (req, res) => {
  res.setHeader('Cache-Control', 'no-store');
  res.json(callHistoryStore.list());
});

app.post('/api/calls/clear', (req, res) => {
  callHistoryStore.clear();
  res.json({ status: 'cleared' });
});

app.post('/api/calls/update-number', (req, res) => {
  const id = String(req.body?.id || '');
  const phoneNumber = sanitizePhoneNumber(req.body?.phoneNumber || '');
  if (!id || !phoneNumber) return res.status(400).json({ error: 'Valid call id and phoneNumber required' });
  if (!callHistoryStore.updatePhoneNumber(id, phoneNumber)) return res.status(404).json({ error: 'Call entry not found' });
  res.json({ status: 'updated', phoneNumber });
});

app.post('/api/call/callback', async (req, res) => {
  const callId = String(req.body?.id || '');
  const record = callId ? callHistoryStore.list().find(c => c.id === callId) : null;
  let callback;
  try { callback = callbackPayload(req.body, record); }
  catch (error) { return res.status(400).json({error: error.message}); }
  const {sourceId, displayName, phoneNumber, callKind} = callback;
  if (callId && record && phoneNumber && phoneNumber !== record.phoneNumber) callHistoryStore.updatePhoneNumber(callId, phoneNumber);
  if (!pairing.isTrusted(sourceId) && !(pairing.role === 'member' && pairing.adminId)) {
    return res.status(403).json({ error: 'Phone is no longer trusted' });
  }
  const peer = deduplicatedPeerList().find(candidate => candidate.id === sourceId)
    || (pairing.role === 'member' && pairing.adminId ? deduplicatedPeerList().find(c => c.id === pairing.adminId) : null);
  if (!peer) return res.status(503).json({ error: 'The phone is currently offline' });
  const route = '/api/call/callback';
  const payload = { displayName: displayName || phoneNumber, phoneNumber, callKind, preview: callback.preview };
  const body = Buffer.from(JSON.stringify(payload), 'utf8');
  const headers = {
    'Content-Type': 'application/json',
    'Content-Length': body.length,
    ...pairing.sign(peer.id, 'POST', route)
  };
  if (peer.id !== sourceId) headers['X-ClipShare-Target-Id'] = sourceId;
  const delivered = await new Promise(resolve => {
    const request = http.request({ hostname: peer.address || peer.host, port: peer.port, path: route, method: 'POST', timeout: 4500, headers }, response => {
      let responseBody = '';
      response.setEncoding('utf8'); response.on('data', chunk => { responseBody += chunk; });
      response.on('end', () => resolve({ ok: response.statusCode >= 200 && response.statusCode < 300, status: response.statusCode, body: responseBody }));
    });
    request.on('error', error => resolve({ ok: false, status: 0, body: error.message }));
    request.on('timeout', () => request.destroy(new Error('timeout')));
    request.end(body);
  });
  let phoneResult;
  try { phoneResult = JSON.parse(delivered.body); } catch { phoneResult = {}; }
  if (!delivered.ok) {
    if (delivered.status === 404) {
      return res.status(404).json({ error: 'Update NearBind Android app on your phone to enable phone callback' });
    }
    return res.status(delivered.status || 502).json({ error: phoneResult.message || phoneResult.error || 'Phone could not process the callback', status: phoneResult.status || 'callback_failed' });
  }
  emitNotchActivity({
    title: phoneResult.status === 'call_requested' ? 'Call requested on phone' : 'Action needed on phone',
    subtitle: phoneResult.message || 'Review the callback on your phone.',
    kind: 'info'
  });
  res.status(delivered.status).json({ status: phoneResult.status || 'review_on_phone', message: phoneResult.message || 'Review the callback on your phone.', requiresPhoneAction: phoneResult.requiresPhoneAction !== false, callKind });
});

app.post('/api/devices/add', async (req, res) => {
  const { address, port } = req.body || {};
  const trimmed = String(address || '').trim();
  if (!trimmed) return res.status(400).json({ error: 'Missing IP address' });
  const parts = trimmed.match(/^([^:]+)(?::(\d{1,5}))?$/);
  if (!parts || ipv4ToNumber(parts[1]) === null) return res.status(400).json({ error: 'Enter a valid IPv4 address, optionally followed by :port' });
  const ports = parts[2] ? [Number(parts[2])] : (port ? [Number(port)] : CANDIDATE_PORTS);
  if (ports.some(p => p < 1 || p > 65535)) return res.status(400).json({ error: 'Invalid port' });
  const found = await Promise.all(ports.map(p => probeHost(parts[1], p, 1)));
  emitNotchActivity({ title: found.some(Boolean) ? 'Device Found' : 'Device Not Found', subtitle: parts[1], kind: found.some(Boolean) ? 'info' : 'error' });
  res.json({ status: found.some(Boolean) ? 'found' : 'not_found', address: parts[1], ports });
});

app.post('/api/ring', (req, res) => {
  console.log('🔔 Ping / Ring received from network peer!');
  emitNotchActivity({ title: 'Ping Received', subtitle: 'Nearby NearBind device pinged this PC', kind: 'info' });
  toastIfNotNotch({
    label: 'CLIPSHARE PING',
    title: 'NearBind',
    body: 'A nearby NearBind device pinged this PC.',
    glyph: 'E7E7',
    width: 380,
    height: 96,
    duration: 4500
  });
  res.json({ status: 'ok' });
});

// Proxy ring request to target device (bypasses browser CORS / fetch restrictions)
app.post('/api/ring-device', (req, res) => {
  const { address, targetIp, port, targetId } = req.body || {};
  const targetAddress = address || targetIp;
  let destPeer = null;
  let fwdTargetId = '';
  let label = targetAddress || 'Device';

  if (targetId && String(targetId).trim()) {
    const tid = String(targetId).trim();
    const direct = Array.from(discoveredPeers.values()).find(p => p.id === tid && pairing.isTrusted(p.id));
    if (direct) {
      destPeer = direct;
      label = direct.name || tid;
    } else if (pairing.role === 'member' && pairing.adminId) {
      const stored = pairing.peers.get(pairing.adminId);
      const adminPeer = discoveredPeers.get(pairing.adminId) || (stored ? { id: stored.id, address: stored.host, port: stored.port } : null);
      if (!adminPeer) return res.status(503).json({ error: 'Group admin is offline' });
      destPeer = adminPeer;
      fwdTargetId = tid;
      label = groupMembersCache.find(m => m.id === tid)?.name || tid;
    } else {
      return res.status(403).json({ error: 'Pair with this device first' });
    }
  } else {
    if (!targetAddress) return res.status(400).json({ error: 'Missing address' });
    const reqPort = Number(port) || 0;
    const peerObj = Array.from(discoveredPeers.values()).find(p => p.address === targetAddress && (!reqPort || p.port === reqPort))
      || Array.from(discoveredPeers.values()).find(p => p.address === targetAddress);
    if (!peerObj || !pairing.isTrusted(peerObj.id)) return res.status(403).json({ error: 'Pair with this device first' });
    destPeer = peerObj;
    label = peerObj.name || targetAddress;
  }

  const hostAddr = destPeer.address || destPeer.host;
  const hostPort = (fwdTargetId ? destPeer.port : (Number(port) || destPeer.port)) || PORT;
  const headers = { 'Content-Length': 0, ...pairing.sign(destPeer.id, 'POST', '/api/ring') };
  if (fwdTargetId) headers['X-ClipShare-Target-Id'] = fwdTargetId;

  const clientReq = http.request({
    hostname: hostAddr,
    port: hostPort,
    path: '/api/ring',
    method: 'POST',
    timeout: 3000,
    headers
  }, (clientRes) => {
    let data = '';
    clientRes.on('data', chunk => data += chunk);
    clientRes.on('end', () => {
      emitNotchActivity({ title: `Pinged ${label}`, subtitle: fwdTargetId ? 'Via Group Admin' : `${hostAddr}:${hostPort}`, kind: 'success' });
      res.json({ status: 'ok', deviceResponse: data });
    });
  });
  clientReq.on('error', (e) => {
    emitNotchActivity({ title: 'Ping Failed', subtitle: `Could not reach ${label}`, kind: 'error' });
    res.status(500).json({ status: 'failed', error: e.message });
  });
  clientReq.on('timeout', () => {
    clientReq.destroy();
    emitNotchActivity({ title: 'Ping Timeout', subtitle: `${label} did not respond`, kind: 'error' });
    res.status(504).json({ status: 'failed', error: 'timeout' });
  });
  clientReq.end();
});

// Real-time screen capture for phone remote view
// Only one trusted phone stream is displayed at a time. Frames are kept in memory and
// expire quickly; no screen content is written to disk.
let phoneMirror = { peerId: null, frame: null, updatedAt: 0 };
const phoneMirrorFrameTimes = [];
const phoneMirrorClients = new Set();
function canViewPhoneMirrorPeer(peerId) {
  if (!peerId) return false;
  return pairing.isTrusted(peerId) || groupMembersCache.some(m => m.id === peerId);
}
function writePhoneMirrorFrame(client, frame) {
  if (client.destroyed || client.writableNeedDrain) return;
  client.write(`--clipshare-frame\r\nContent-Type: image/jpeg\r\nContent-Length: ${frame.length}\r\n\r\n`);
  client.write(frame);
  client.write('\r\n');
}
app.post('/api/phone-mirror/frame', (req, res) => {
  if (isLocalRequest(req)) return res.status(403).json({ error: 'A paired phone is required' });
  if (!Buffer.isBuffer(req.body) || req.body.length < 4 || req.body.length > 3 * 1024 * 1024 ||
      req.body[0] !== 0xff || req.body[1] !== 0xd8) return res.status(400).json({ error: 'JPEG frame required' });
  const isRelay = Boolean(req.headers['x-clipshare-group-relay'] && req.headers['x-clipshare-origin-id']);
  const originPeerId = isRelay ? String(req.headers['x-clipshare-origin-id']).trim() : req.pairedDeviceId;
  if (phoneMirror.peerId && phoneMirror.peerId !== originPeerId && Date.now() - phoneMirror.updatedAt < 4000) {
    const currentPeer = discoveredPeers.get(phoneMirror.peerId) || groupMembersCache.find(member => member.id === phoneMirror.peerId);
    return res.status(409).json({ error: `Screen sharing is busy. ${currentPeer?.name || 'Another peer'} is already sharing this PC.` });
  }
  phoneMirror = { peerId: originPeerId, frame: req.body, updatedAt: Date.now() };
  phoneMirrorFrameTimes.push(phoneMirror.updatedAt);
  while (phoneMirrorFrameTimes.length && phoneMirrorFrameTimes[0] < phoneMirror.updatedAt - 1000)
    phoneMirrorFrameTimes.shift();
  for (const client of phoneMirrorClients) writePhoneMirrorFrame(client, req.body);
  res.json({ status: 'ok' });
});
app.post('/api/phone-mirror/stop', (req, res) => {
  const isRelay = Boolean(req.headers['x-clipshare-group-relay'] && req.headers['x-clipshare-origin-id']);
  const originPeerId = isRelay ? String(req.headers['x-clipshare-origin-id']).trim() : req.pairedDeviceId;
  if (!isLocalRequest(req) && phoneMirror.peerId === originPeerId)
    phoneMirror = { peerId: null, frame: null, updatedAt: 0 };
  if (!phoneMirror.peerId) phoneMirrorFrameTimes.length = 0;
  res.json({ status: 'ok' });
});
app.get('/api/phone-mirror/status', (req, res) => {
  if (!isLocalRequest(req)) return res.status(403).end();
  const active = !!phoneMirror.frame && Date.now() - phoneMirror.updatedAt < 4000 && canViewPhoneMirrorPeer(phoneMirror.peerId);
  const owner = active ? discoveredPeers.get(phoneMirror.peerId) || groupMembersCache.find(member => member.id === phoneMirror.peerId) : null;
  res.json({ active, peerId: active ? phoneMirror.peerId : null,
    updatedAt: active ? phoneMirror.updatedAt : null,
    peerName: active ? owner?.name || phoneMirror.peerId : null,
    fps: active ? phoneMirrorFrameTimes.filter(time => time >= Date.now() - 1000).length : 0 });
});
app.get('/api/phone-mirror/stream', (req, res) => {
  if (!isLocalRequest(req)) return res.status(403).end();
  res.writeHead(200, {
    'Content-Type': 'multipart/x-mixed-replace; boundary=clipshare-frame',
    'Cache-Control': 'no-store, no-transform',
    'Connection': 'keep-alive',
    'X-Content-Type-Options': 'nosniff'
  });
  phoneMirrorClients.add(res);
  if (phoneMirror.frame && Date.now() - phoneMirror.updatedAt < 4000 && canViewPhoneMirrorPeer(phoneMirror.peerId))
    writePhoneMirrorFrame(res, phoneMirror.frame);
  req.on('close', () => phoneMirrorClients.delete(res));
});
app.get('/api/phone-mirror/frame', (req, res) => {
  if (!isLocalRequest(req)) return res.status(403).end();
  if (!phoneMirror.frame || Date.now() - phoneMirror.updatedAt >= 4000 || !canViewPhoneMirrorPeer(phoneMirror.peerId))
    return res.status(404).end();
  res.setHeader('Content-Type', 'image/jpeg');
  res.setHeader('Cache-Control', 'no-store');
  res.setHeader('X-ClipShare-Frame', String(phoneMirror.updatedAt));
  res.end(phoneMirror.frame);
});
let lastScreenJpeg = null;
let screenCaptureBusy = false;
let lastCaptureTime = 0;

async function updateScreenFrame() {
  if (screenCaptureBusy) return;
  screenCaptureBusy = true;
  try {
    const buf = await screenshotDesktop({ format: 'jpeg' });
    lastScreenJpeg = buf;
    lastCaptureTime = Date.now();
  } catch (e) {
  } finally {
    screenCaptureBusy = false;
  }
}

app.get('/api/screen-frame', async (req, res) => {
  if (!lastScreenJpeg || (Date.now() - lastCaptureTime > 16)) {
    await updateScreenFrame();
  }
  if (lastScreenJpeg) {
    res.setHeader('Content-Type', 'image/jpeg');
    res.setHeader('Cache-Control', 'no-cache, no-store, must-revalidate');
    res.send(lastScreenJpeg);
  } else {
    res.status(503).json({ error: 'Capturing screen' });
  }
});

app.get('/api/screen-info', async (req, res) => {
  try { res.json(await getScreenInfo()); }
  catch (error) { res.status(503).json({ error: error.message }); }
});

// Remote input: move/click/scroll the PC mouse cursor (low-latency via persistent PS process)
app.post('/api/input', (req, res) => {
  if (req.remoteRequesterId) remoteSessions.recordInput(req.remoteRequesterId, 'HTTP');
  const { type, dx, dy, button } = req.body || {};
  if (type === 'move') {
    sendInputCmd('move ' + (dx || 0) + ' ' + (dy || 0));
  } else if (type === 'click') {
    sendInputCmd('click ' + (button || 'left'));
  } else if (type === 'mousedown' || type === 'mdown') {
    sendInputCmd('mdown ' + (button || 'left'));
  } else if (type === 'mouseup' || type === 'mup') {
    sendInputCmd('mup ' + (button || 'left'));
  } else if (type === 'scroll') {
    sendInputCmd('scroll ' + (dy || 0));
  } else if (type === 'setpos') {
    sendInputCmd('setpos ' + Math.round(req.body.x || 0) + ' ' + Math.round(req.body.y || 0));
  } else if (type === 'setpos_norm') {
    sendInputCmd('setpos_norm ' + Math.round(req.body.x || 0) + ' ' + Math.round(req.body.y || 0));
  } else if (type === 'key') {
    sendInputCmd('key ' + (req.body.key || ''));
  }
  res.json({ status: 'ok' });
});

app.get('/api/pc-clipboard', async (req, res) => {
  try {
    const text = await readClipboard();
    if (text && normalizeClipText(text) !== normalizeClipText(latestClipboardText)) {
      latestClipboardText = text;
      latestClipboardSource = 'This PC';
    }
    res.json({ text });
  } catch (e) {
    res.json({ text: '' });
  }
});

app.post('/api/send-direct', async (req, res) => {
  const { address, port, text, targetId } = req.body || {};
  if (!text || (!address && !targetId)) return res.status(400).json({ error: 'Missing parameters' });
  latestClipboardText = text;
  latestClipboardSource = 'This PC';
  lastCopiedText = normalizeClipText(text);

  let peerObj = null;
  let fwdTargetId = '';
  let label = address || 'Device';

  if (targetId && String(targetId).trim()) {
    const tid = String(targetId).trim();
    const direct = Array.from(discoveredPeers.values()).find(p => p.id === tid && pairing.isTrusted(p.id));
    if (direct) {
      peerObj = direct;
      label = direct.name || tid;
    } else if (pairing.role === 'member' && pairing.adminId) {
      const stored = pairing.peers.get(pairing.adminId);
      peerObj = discoveredPeers.get(pairing.adminId) || (stored ? { id: stored.id, address: stored.host, port: stored.port, name: stored.name } : null);
      if (!peerObj) return res.status(503).json({ error: 'Group admin is offline' });
      fwdTargetId = tid;
      label = groupMembersCache.find(m => m.id === tid)?.name || tid;
    } else {
      return res.status(403).json({ error: 'Pair with this device first' });
    }
  } else {
    const reqPort = Number(port) || 0;
    peerObj = Array.from(discoveredPeers.values()).find(p => p.address === address && (!reqPort || p.port === reqPort))
      || Array.from(discoveredPeers.values()).find(p => p.address === address);
    if (!peerObj || !pairing.isTrusted(peerObj.id)) return res.status(403).json({ error: 'Pair with this device first' });
    label = peerObj.name || address;
  }

  const dest = fwdTargetId ? peerObj : { ...peerObj, port: Number(port) || peerObj.port };
  const success = await sendToSinglePeer(dest, text, crypto.randomUUID().slice(0, 8), false, DEVICE_NAME, fwdTargetId || dest.id);
  emitNotchActivity({
    title: success ? 'Sent Text' : 'Send Failed',
    subtitle: success ? `To ${label}` : `Could not reach ${label}`,
    kind: success ? 'clipboard' : 'error'
  });
  res.json({ success });
});

app.post('/api/send-all', async (req, res) => {
  let text = req.body && req.body.text;
  if (!text || (req.body && req.body.syncPcClipboard)) {
    text = await readClipboard();
  }
  if (!text || !String(text).trim()) {
    emitNotchActivity({ title: 'Clipboard Empty', subtitle: 'Copy text on PC first', kind: 'info' });
    return res.status(400).json({ error: 'Empty text' });
  }
  latestClipboardText = String(text);
  latestClipboardSource = 'This PC';
  lastCopiedText = normalizeClipText(text);
  const targets = deduplicatedPeerList();
  if (targets.length === 0) {
    emitNotchActivity({ title: 'No Devices Found', subtitle: 'Connect a phone or Mac on Wi-Fi', kind: 'error' });
    return res.json({ sent: 0 });
  }
  let sent = 0;
  for (const peer of targets) {
    if (await sendToSinglePeer(peer, text)) sent++;
  }
  emitNotchActivity({
    title: sent > 0 ? 'Clipboard Broadcast' : 'Broadcast Failed',
    subtitle: sent > 0 ? `Delivered to ${sent} device(s)` : 'Devices did not respond',
    kind: sent > 0 ? 'clipboard' : 'error'
  });
  res.json({ sent });
});

function deduplicatedPeerList() {
  const seenIds = new Set();
  const list = [];
  for (const peer of discoveredPeers.values()) {
    if (peer.id !== DEVICE_ID && pairing.isTrusted(peer.id) && !seenIds.has(peer.id)) {
      seenIds.add(peer.id);
      list.push(peer);
    }
  }
  return list;
}

function getGroupConnectionState() {
  const snapshot = pairing.snapshot();
  return resolveGroupConnectionState({
    trustedPeers: deduplicatedPeerList(),
    role: snapshot.role,
    memberCount: snapshot.peers.length,
    networkInterfaces: os.networkInterfaces()
  });
}

function postNotificationEvent(peer, event, targets = []) {
  const route = '/api/notifications/event';
  const body = Buffer.from(JSON.stringify(event), 'utf8');
  return new Promise(resolve => {
    const headers = { 'Content-Type': 'application/json', 'Content-Length': body.length,
      ...pairing.sign(peer.id, 'POST', route), 'X-ClipShare-Content-Signature': pairing.signPayload(peer.id, body) };
    const request = http.request({ hostname: peer.address || peer.host, port: peer.port, path: route,
      method: 'POST', timeout: 4500, headers }, response => {
      response.resume();
      response.on('end', () => resolve(response.statusCode >= 200 && response.statusCode < 300));
    });
    request.on('error', error => { console.warn(`[notifications] delivery failed peer=${peer.id}: ${error.message}`); resolve(false); });
    request.on('timeout', () => request.destroy(new Error('timeout')));
    request.end(body);
  });
}

async function relayNotificationEvent(event, originId, targets) {
  if (pairing.role !== 'admin') return 0;
  const recipients = [...pairing.peers.values()].filter(peer => peer.id !== originId && (!targets.size || targets.has(peer.id)));
  let delivered = 0;
  for (const trusted of recipients) {
    const peer = discoveredPeers.get(trusted.id);
    if (peer && await postNotificationEvent(peer, event, [...targets])) delivered++;
    else notificationRelayQueue.enqueue(trusted.id, { ...event, originDeviceId: originId });
  }
  return delivered;
}

async function flushNotificationRelayQueue() {
  if (pairing.role !== 'admin') { notificationRelayQueue.clear(); return; }
  for (const item of notificationRelayQueue.list()) {
    if (!pairing.isTrusted(item.targetId)) { notificationRelayQueue.remove(item.targetId, item.event.notificationId, item.event.originDeviceId || ''); continue; }
    const peer = discoveredPeers.get(item.targetId);
    if (peer && await postNotificationEvent(peer, item.event, [item.targetId]))
      notificationRelayQueue.remove(item.targetId, item.event.notificationId, item.event.originDeviceId || '');
  }
}
setInterval(() => { flushNotificationRelayQueue().catch(error => console.warn(`[notifications] queue retry failed: ${error.message}`)); }, 12000).unref();

function notificationSourceConnected(sourceId) {
  if (!pairing.isTrusted(sourceId)) return Promise.resolve(false);
  const peer = discoveredPeers.get(sourceId) || pairing.peers.get(sourceId);
  const host = peer?.address || peer?.host;
  if (!host || !peer.port) return Promise.resolve(false);
  return new Promise(resolve => {
    const request = http.get({ hostname: host, port: peer.port, path: '/api/ping', timeout: 900 }, response => {
      let body = '';
      response.on('data', chunk => { if (body.length < 4096) body += chunk; });
      response.on('end', () => {
        try { resolve(response.statusCode === 200 && JSON.parse(body).id === sourceId && pairing.isTrusted(sourceId)); }
        catch (_) { resolve(false); }
      });
      response.on('error', () => resolve(false));
    });
    request.on('error', () => resolve(false));
    request.on('timeout', () => { request.destroy(); resolve(false); });
  });
}
const deliveredMirrored = new Map();
const systemNotificationQueue = new (require('./notification-delivery'))({ deliver: args => new Promise(resolve => {
    const child = spawn('powershell', args, { windowsHide: true, stdio: ['ignore', 'ignore', 'pipe'] });
    const timer = setTimeout(() => { child.kill(); resolve(); }, 8000);
    let errorText = '';
    child.stderr.on('data', chunk => { errorText = (errorText + chunk).slice(-800); });
    child.on('error', error => { clearTimeout(timer); console.warn(`[notifications] Launch failed: ${error.message}`); resolve(); });
    child.on('exit', code => { clearTimeout(timer); if (code) console.warn(`[notifications] Windows notification failed (${code}): ${errorText.trim()}`); resolve(); });
}) });
function dispatchSystemNotification(args, key = crypto.randomUUID(), allowed) {
  if (process.env.NEARBIND_HEADLESS === '1' || process.platform !== 'win32') return;
  systemNotificationQueue.enqueue(key, args, allowed);
}
// Windows retains delivered toasts across app restarts. Do not resurrect an old
// phone session; notification history remains available inside NearBind.
dispatchSystemNotification(['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', path.join(appDir, 'native-notification.ps1'),
  '-Action', 'remove', '-Group', 'clipshare-notifications']);
function showActivityNotification(notice) {
  dispatchSystemNotification(['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', path.join(appDir, 'native-notification.ps1'),
    '-AppName', 'Nearbind', '-Title', notice.title, '-Body', notice.body,
    '-Tag', crypto.randomUUID().replace(/-/g, '').slice(0, 16), '-Group', 'nearbind-activity']);
}
function showMirroredNotification(item) {
  const args = ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', path.join(appDir, 'native-notification.ps1'),
    '-Action', 'show', '-AppName', `${item.appName} · ${item.sourceName}`, '-Title', item.title, '-Body', item.message,
    '-Tag', crypto.createHash('sha256').update(item.key).digest('hex').slice(0, 16),
    '-Group', 'clipshare-notifications'];
  try {
    if (item.appIcon) {
      const bytes = Buffer.from(item.appIcon, 'base64');
      if (bytes.length > 0 && bytes.length <= 80 * 1024 && bytes.subarray(0, 8).equals(Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]))) {
        const iconDir = path.join((process.env.NEARBIND_DATA_DIR || os.homedir()), '.clipshare_notification_icons');
        fs.mkdirSync(iconDir, { recursive: true });
        const iconPath = path.join(iconDir, `${crypto.createHash('sha256').update(item.packageName).digest('hex').slice(0, 20)}.png`);
        if (!fs.existsSync(iconPath)) fs.writeFileSync(iconPath, bytes, { mode: 0o600 });
        args.push('-IconPath', iconPath);
      }
    }
    dispatchSystemNotification(args, item.key, async () => {
      const current = notificationStore.list().find(entry => entry.key === item.key);
      if (!current || current.revision !== item.revision || Date.now() - item.receivedAt > 10000 ||
          Date.now() - Number(item.timestamp) > 30000 || !await notificationSourceConnected(item.sourceId)) return false;
      const fingerprint = JSON.stringify([item.appName, item.title, item.message, item.callPhase]);
      if (deliveredMirrored.get(item.key)?.fingerprint === fingerprint) return false;
      deliveredMirrored.set(item.key, { sourceId: item.sourceId, fingerprint });
      return true;
    });
  } catch (error) { console.warn(`[notifications] Windows toast failed: ${error.message}`); }
}

function removeMirroredNotificationToast(key) {
  deliveredMirrored.delete(key);
  if (!key) return;
  try {
    const tag = crypto.createHash('sha256').update(key).digest('hex').slice(0, 16);
    const child = spawn('powershell', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', path.join(appDir, 'native-notification.ps1'),
      '-Action', 'remove', '-Tag', tag, '-Group', 'clipshare-notifications'], { windowsHide: true, stdio: 'ignore' });
    child.on('error', () => {}); child.unref();
  } catch (_) {}
}

let checkingNotificationSources = false;
setInterval(async () => {
  if (checkingNotificationSources) return;
  checkingNotificationSources = true;
  try {
    const sources = [...new Set([...deliveredMirrored.values()].map(item => item.sourceId))];
    for (const sourceId of sources) if (!await notificationSourceConnected(sourceId)) {
      for (const [key, item] of deliveredMirrored) if (item.sourceId === sourceId) {
        removeMirroredNotificationToast(key);
        if (activeCallKey === key) activeCallKey = null;
        if (latestActivity?.notification?.key === key || latestActivity?.call?.sourceId === sourceId) latestActivity = null;
      }
    }
  } finally { checkingNotificationSources = false; }
}, 5000).unref();

async function relayGroupUpload(filePath, fileName, senderName, senderId, screenshot, targetId = '', transferId = '', sha256Hex = '') {
  if (pairing.role !== 'admin' || !senderId || !pairing.isTrusted(senderId)) return [];
  const route = screenshot ? '/api/upload-screenshot' : '/api/upload';
  const peers = deduplicatedPeerList().filter(peer => peer.id !== senderId && pairing.isTrusted(peer.id) &&
    (!targetId || peer.id === targetId));
  if (!peers.length) return [];
  const stat = await fs.promises.stat(filePath);
  const boundary = 'clipshare-' + crypto.randomUUID();
  const safeName = safeFileName(fileName);
  const pre = Buffer.from(`--${boundary}\r\nContent-Disposition: form-data; name="senderName"\r\n\r\n${senderName}\r\n--${boundary}\r\nContent-Disposition: form-data; name="transferId"\r\n\r\n${transferId || crypto.randomUUID()}\r\n--${boundary}\r\nContent-Disposition: form-data; name="file"; filename="${safeName}"\r\nContent-Type: application/octet-stream\r\n\r\n`);
  const post = Buffer.from(`\r\n--${boundary}--\r\n`);
  return Promise.all(peers.map(peer => new Promise(resolve => {
    const id = transferId || crypto.randomUUID();
    const hdrs = {
      'Content-Type': `multipart/form-data; boundary=${boundary}`,
      'Content-Length': pre.length + stat.size + post.length,
      'X-ClipShare-Transfer-Id': id,
      'X-ClipShare-Sender-Name': String(senderName || 'Device'),
      'X-ClipShare-File-Name': safeName,
      'X-ClipShare-Group-Relay': DEVICE_ID,
      ...pairing.sign(peer.id, 'POST', route)
    };
    if (sha256Hex) hdrs['X-ClipShare-Sha256'] = sha256Hex;
    const req = http.request({ hostname: peer.address, port: peer.port, path: route, method: 'POST', timeout: 600000, headers: hdrs }, response => {
      response.resume();
      response.on('end', () => resolve(response.statusCode >= 200 && response.statusCode < 300));
    });
    req.on('error', error => { console.warn(`[group] relay failed to ${peer.id}: ${error.message}`); resolve(false); });
    req.on('timeout', () => req.destroy(new Error('timeout')));
    req.write(pre);
    const stream = fs.createReadStream(filePath);
    stream.on('error', error => req.destroy(error));
    stream.on('end', () => req.end(post));
    stream.pipe(req, { end: false });
  })));
}

const multer = require('multer');
const downloadsDir = path.join((process.env.NEARBIND_DATA_DIR || os.homedir()), 'Downloads');
const tempDir = path.join(process.env.NEARBIND_DATA_DIR || os.tmpdir(), 'nearbind_pending');
try { if (!fs.existsSync(tempDir)) fs.mkdirSync(tempDir, { recursive: true }); } catch (e) {}

const storage = multer.diskStorage({
  destination: (req, file, cb) => cb(null, tempDir),
  filename: (req, file, cb) => cb(null, `${crypto.randomUUID()}_${safeFileName(file.originalname)}`)
});
const upload = multer({ storage, limits: { fileSize: 10 * 1024 * 1024 * 1024, files: 1, parts: 16 } });

const pendingStorage = multer.diskStorage({
  destination: (req, file, cb) => cb(null, tempDir),
  filename: (req, file, cb) => cb(null, `${crypto.randomUUID()}_${safeFileName(file.originalname || 'screenshot.png')}`)
});
const uploadScreenshot = multer({ storage: pendingStorage, limits: { fileSize: 25 * 1024 * 1024, files: 1, parts: 16 } });

function receiveSingleFile(middleware) {
  return (req, res, next) => middleware.single('file')(req, res, error => {
    if (!error) return next();
    const tooLarge = error.code === 'LIMIT_FILE_SIZE';
    res.status(tooLarge ? 413 : 400).json({ status: 'failed', error: tooLarge ? 'File exceeds upload limit' : error.message });
  });
}

let pendingScreenshots = [];

// Shared, persistent history used by both dashboard and notch.
const clipboardHistory = new HistoryStore(path.join((process.env.NEARBIND_DATA_DIR || os.homedir()), '.clipshare_history.json'));

// Purge pending screenshots older than 10 minutes to prevent unbounded growth.
setInterval(() => {
  const cutoff = Date.now() - 10 * 60 * 1000;
  let removed = 0;
  for (let i = pendingScreenshots.length - 1; i >= 0; i--) {
    if (pendingScreenshots[i].time < cutoff) {
      try { fs.unlinkSync(pendingScreenshots[i].tempPath); } catch (e) {}
      pendingScreenshots.splice(i, 1);
      removed++;
    }
  }
  if (removed > 0) console.log(`🧹 Purged ${removed} stale pending screenshot(s)`);
}, 60000);

const { TransferDedup } = require('./transfer-dedup');
const transferDedup = new TransferDedup();
const completedTransfers = transferDedup.completed;
function checkDuplicateUploadTransfer(req,res,next) {
  const id=String(req.headers['x-clipshare-transfer-id']||'').trim();
  req.transferKey=transferDedup.key(`${req.pairedDeviceId||'local'}:${req.path}`,id);
  const state=transferDedup.start(req.transferKey);
  if(state==='completed')return res.json({status:'saved',...completedTransfers.get(req.transferKey),duplicate:true});
  if(state==='pending')return res.status(409).json({status:'pending',error:'Transfer is still in progress; retry later'});
  const json=res.json.bind(res);
  res.json=(body)=>{if(res.statusCode<300 && ['saved','pending'].includes(body.status))transferDedup.finish(req.transferKey,{file:body.file||'',status:body.status});return json(body);};
  res.once('close',()=>transferDedup.release(req.transferKey));
  res.once('finish',()=>transferDedup.release(req.transferKey));
  next();
}

app.get('/api/transfers/active', (req, res) => res.json(Array.from(activeTransfers.values())));
app.post('/api/transfers/cancel', (req, res) => {
  const id = String(req.body?.id || '');
  const cancel = transferCancellers.get(id);
  if (!cancel) return res.status(404).json({ error: 'Transfer already finished or cannot be cancelled' });
  cancel();
  res.json({ status: 'cancelled', id });
});

function trackIncomingUploadProgress(req, res, next) {
  const contentLength = Number(req.headers['content-length']) || 0;
  const sock = req.socket;
  if (contentLength > 16384 && sock) {
    const tid = `in-${Date.now()}-${Math.random().toString(36).slice(2, 7)}`;
    const startBytes = sock.bytesRead || 0;
    activeTransfers.set(tid, {
      id: tid,
      fileName: safeFileName(req.headers['x-clipshare-file-name'] || 'Incoming File'),
      peerName: 'Network Peer',
      direction: 'RECEIVED',
      progress: 0,
      bytesTransferred: 0,
      totalBytes: contentLength,
      startedAt: Date.now()
    });
    transferCancellers.set(tid, () => {
      recordTransfer({ fileName: activeTransfers.get(tid)?.fileName || 'Incoming File', direction: 'RECEIVED',
        peerName: 'Network Peer', status: 'CANCELLED', statusMessage: 'Cancelled by you' });
      req.once('error', () => {});
      req.destroy(new Error('Transfer cancelled by user'));
    });
    const timer = setInterval(() => {
      const received = Math.max(0, (sock.bytesRead || startBytes) - startBytes);
      const entry = activeTransfers.get(tid);
      if (entry) {
        entry.bytesTransferred = Math.min(received, contentLength);
        entry.progress = Math.min(1, entry.bytesTransferred / contentLength);
      }
    }, 80);
    const cleanup = () => {
      clearInterval(timer);
      activeTransfers.delete(tid);
      transferCancellers.delete(tid);
    };
    res.once('finish', cleanup);
    res.once('close', cleanup);
  }
  next();
}

app.post('/api/upload', checkDuplicateUploadTransfer, trackIncomingUploadProgress, receiveSingleFile(upload), async (req, res) => {
  const transferId = String(req.headers['x-clipshare-transfer-id'] || (req.body && req.body.transferId) || '').trim();
  const senderName = String((req.body && req.body.senderName) || 'Network Peer').trim();
  if (req.file) {
    const targetId = String(req.headers['x-clipshare-target-id'] || '').trim();
    const relayed = Boolean(req.headers['x-clipshare-group-relay']);
    if (targetId && targetId !== DEVICE_ID) {
      if (pairing.role !== 'admin' || !req.pairedDeviceId || targetId === req.pairedDeviceId || !pairing.isTrusted(targetId)) {
        await fs.promises.unlink(req.file.path).catch(() => {});
        return res.status(403).json({ status: 'failed', error: 'Invalid group destination' });
      }
      const results = await relayGroupUpload(req.file.path, req.file.originalname, senderName, req.pairedDeviceId,
        false, targetId, transferId);
      await fs.promises.unlink(req.file.path).catch(() => {});
      return res.status(results.some(Boolean) ? 200 : 502).json({ status: results.some(Boolean) ? 'saved' : 'failed', relayed: true });
    }
    let saved;
    try {
      saved = await saveReceivedFile(req.file.path, req.file.originalname, downloadsDir, req.file.size,
        req.headers['x-clipshare-sha256']);
    } catch (error) {
      return res.status(422).json({ status: 'failed', error: error.message });
    } finally {
      await fs.promises.unlink(req.file.path).catch(() => {});
    }
    if (transferId) {
      if (completedTransfers.size > 500) {
        const firstKey = completedTransfers.keys().next().value;
        completedTransfers.delete(firstKey);
      }
    }
    if (!relayed && !targetId && pairing.role === 'admin' && req.pairedDeviceId) {
      relayGroupUpload(saved.path, saved.name, senderName, req.pairedDeviceId, false, '', transferId)
        .catch(error => console.warn(`[group] upload relay failed: ${error.message}`));
    }
    const fileSize = saved.size;
    console.log(`📥 Received file: "${saved.name}" saved to ${downloadsDir}`);

    recordTransfer({
      fileName: saved.name,
      direction: 'RECEIVED',
      peerName: senderName,
      localPath: saved.path,
      byteCount: fileSize,
      status: 'COMPLETED',
      statusMessage: `Saved to ${path.basename(downloadsDir)}`
    });
    emitNotchActivity({
      title: `Saved ${saved.name}`,
      subtitle: `From ${senderName}`,
      kind: 'success',
      localPath: saved.path
    });

    const ext = path.extname(saved.name).toLowerCase();
    if (PHOTO_EXTENSIONS.has(ext)) {
      // Register received image immediately so the Photos tab reflects it
      try {
        const stat = fs.statSync(saved.path);
        const entry = { id: String(++recentPhotoIdCounter), path: saved.path, name: saved.name, time: stat.mtimeMs, size: stat.size };
        // avoid duplicates by path
        if (!recentPhotos.some(p => p.path === saved.path)) {
          recentPhotos.unshift(entry);
        }
      } catch (e) {}
      toastIfNotNotch({
        label: 'IMAGE RECEIVED',
        title: 'NearBind',
        body: `Received image "${saved.name}" from ${senderName}. Saved to Downloads.`,
        glyph: 'E722',
        width: 420,
        height: 96,
        duration: 5000
      });
    }
    return res.json({ status: 'saved', file: saved.name, bytes: saved.size, sha256: saved.sha256 });
  }
  recordTransfer({
    fileName: 'Incoming File',
    direction: 'RECEIVED',
    peerName: senderName,
    byteCount: 0,
    status: 'FAILED',
    statusMessage: 'No file payload received'
  });
  emitNotchActivity({
    title: 'Receive Failed',
    subtitle: 'No file payload received',
    kind: 'error'
  });
  res.status(400).json({ status: 'failed' });
});

// Endpoint for screenshot notifications
app.post('/api/upload-screenshot', checkDuplicateUploadTransfer, receiveSingleFile(uploadScreenshot), async (req, res) => {
  if (req.file) {
    const senderId = req.pairedDeviceId || '';
    const senderName = String((req.body && req.body.senderName) || 'Remote Device').trim();
    const transferId = String(req.headers['x-clipshare-transfer-id'] || '').trim();
    const targetId = String(req.headers['x-clipshare-target-id'] || '').trim();
    const relayed = Boolean(req.headers['x-clipshare-group-relay']);
    if (transferId && completedTransfers.has(req.transferKey)) {
      await fs.promises.unlink(req.file.path).catch(() => {});
      return res.json({ status: 'saved', duplicate: true });
    }
    if (transferId) {
      if (completedTransfers.size > 500) completedTransfers.delete(completedTransfers.keys().next().value);
    }
    if (targetId && targetId !== DEVICE_ID) {
      if (pairing.role !== 'admin' || !senderId || targetId === senderId || !pairing.isTrusted(targetId)) {
        await fs.promises.unlink(req.file.path).catch(() => {});
        return res.status(403).json({ status: 'failed', error: 'Invalid group destination' });
      }
      const results = await relayGroupUpload(req.file.path, req.file.originalname, senderName, senderId, true, targetId, transferId);
      await fs.promises.unlink(req.file.path).catch(() => {});
      return res.status(results.some(Boolean) ? 200 : 502).json({ status: results.some(Boolean) ? 'saved' : 'failed', relayed: true });
    }
    const id = Date.now().toString();
    if (trustedSenders.has(senderName) || (senderId && pairing.isTrusted(senderId))) {
      try {
        const saved = await saveReceivedFile(req.file.path, req.file.originalname, downloadsDir, req.file.size,
          req.headers['x-clipshare-sha256']);
        await fs.promises.unlink(req.file.path);
        recordTransfer({
          fileName: saved.name,
          direction: 'RECEIVED',
          peerName: senderName,
          localPath: saved.path,
          byteCount: saved.size,
          status: 'COMPLETED',
          statusMessage: `Trusted screenshot from ${senderName}`
        });
        emitNotchActivity({
          title: `Saved ${saved.name}`,
          subtitle: `Screenshot from ${senderName}`,
          kind: 'success',
          localPath: saved.path
        });
        console.log(`📸 Auto-saved trusted screenshot from ${senderName} to ${saved.path}`);
        if (!relayed && !targetId && pairing.role === 'admin' && senderId) relayGroupUpload(saved.path, saved.name, senderName, senderId, true, '', transferId)
          .catch(error => console.warn(`[group] screenshot relay failed: ${error.message}`));
        return res.json({ status: 'saved', id, file: saved.name, trusted: true, bytes: saved.size, sha256: saved.sha256 });
      } catch (error) {
        await fs.promises.unlink(req.file.path).catch(() => {});
        return res.status(422).json({ status: 'failed', error: error.message });
      }
    }

    const item = {
      id,
      originalName: req.file.originalname,
      tempPath: req.file.path,
      senderName,
      time: Date.now()
    };
    pendingScreenshots.push(item);
    console.log(`📸 Received pending screenshot from ${item.senderName}: "${item.originalName}"`);
    if (!relayed && !targetId && pairing.role === 'admin' && senderId) {
      await relayGroupUpload(item.tempPath, item.originalName, senderName, senderId, true, '', transferId)
        .catch(error => console.warn(`[group] screenshot relay failed: ${error.message}`));
    }
    emitNotchActivity({
      title: 'Incoming Screenshot',
      subtitle: `From ${item.senderName}`,
      kind: 'info'
    });

    // Native Windows toast prompt only when not inside the hardware notch UI
    toastIfNotNotch({
      label: 'INCOMING SCREENSHOT',
      title: item.senderName,
      body: formatScreenshotNotificationBody(item.senderName, item.originalName),
      glyph: 'E722',
      width: 420,
      height: 220,
      duration: 12000,
      resolveUrl: `http://127.0.0.1:${PORT}/api/pending-screenshots/resolve`,
      resolveId: id
    });

    return res.json({ status: 'pending', id });
  }
  res.status(400).json({ status: 'failed' });
});

app.get('/api/pending-screenshots', (req, res) => {
  res.json(pendingScreenshots.map(p => ({
    id: p.id,
    originalName: p.originalName,
    senderName: p.senderName,
    time: p.time
  })));
});

app.get('/api/clipboard-history', (req, res) => {
  res.json(clipboardHistory.snapshot());
});

app.post('/api/clipboard-history/clear', (req, res) => {
  try { clipboardHistory.clear(); res.json({ status: 'cleared' }); }
  catch (error) { res.status(500).json({ error: error.message }); }
});

app.post('/api/clipboard-history/add', (req, res) => {
  try {
    const item = clipboardHistory.add({ text: req.body?.text, senderName: 'This PC' });
    if (!item) return res.status(400).json({ error: 'Invalid clipboard text' });
    res.json(item);
  } catch (error) { res.status(500).json({ error: error.message }); }
});

app.post('/api/clipboard-history/import', (req, res) => {
  try { res.json({ imported: clipboardHistory.import(req.body?.items) }); }
  catch (error) { res.status(500).json({ error: error.message }); }
});

app.get('/api/clipboard-history/events', (req, res) => {
  res.setHeader('Content-Type', 'text/event-stream');
  res.setHeader('Cache-Control', 'no-cache');
  res.flushHeaders();
  const send = items => res.write(`data: ${JSON.stringify(items)}\n\n`);
  const unsubscribe = clipboardHistory.subscribe(send);
  send(clipboardHistory.snapshot());
  req.on('close', unsubscribe);
});

app.post('/api/scan', (req, res) => {
  const started = !scanInProgress && Date.now() - lastSubnetScan >= 15000;
  if (started) scanLocalSubnet(true);
  res.json({ status: started ? 'scanning' : 'already_running_or_recent' });
});

// History removal never deletes the user's original document.
app.post('/api/transfers/remove', (req,res) => {
  const index=transferHistory.findIndex(item=>item.id===String(req.body?.id||''));
  if(index<0)return res.status(404).json({error:'History record not found'});
  const item=transferHistory[index];
  if(req.body?.deleteFile===true){
    if(item.direction!=='RECEIVED' || !item.localPath)return res.status(400).json({error:'Only received files may be deleted'});
    try {
      if(fs.existsSync(item.localPath)){
        const actual=fs.realpathSync(item.localPath), allowed=fs.realpathSync(downloadsDir)+path.sep;
        if(!actual.toLowerCase().startsWith(allowed.toLowerCase()))return res.status(403).json({error:'File is outside Downloads'});
        fs.unlinkSync(actual);
      }
    }catch(error){return res.status(409).json({error:error.message});}
  }
  transferHistory.splice(index,1);saveTransferHistory();res.json({status:'removed'});
});
app.post('/api/transfers/clear', (req,res)=>{transferHistory=[];saveTransferHistory();res.json({status:'cleared'});});
app.post('/api/transfers/resend', async(req,res)=>{
  const item=transferHistory.find(item=>item.id===String(req.body?.id||''));
  if(!item?.localPath || !fs.existsSync(item.localPath))return res.status(404).json({error:'Original file unavailable; select it again'});
  const result=await dispatchFileAsync(item.localPath,item.fileName,'',PORT,false,String(req.body?.targetId||''));
  res.status(result.okCount>0?200:502).json(result);
});

// Endpoint to send a local file/image/pdf from PC to connected devices (broadcasts to all if no address specified)
app.post('/api/send-file-to-device', (req, res) => {
  let filePath = '';
  let targetAddress = '';
  let targetPort = PORT;
  let targetId = '';

  if (req.is('application/json')) {
    filePath = req.body && req.body.filePath;
    targetAddress = req.body && req.body.address;
    targetId = String((req.body && req.body.targetId) || '').trim();
    if (req.body && req.body.port) targetPort = parseInt(req.body.port, 10);
  } else {
    return upload.single('file')(req, res, () => {
      if (!req.file) return res.status(400).json({ error: 'No file' });
      dispatchFile(req.file.path, req.file.originalname, req.body.address, req.body.port, res, true, req.body.targetId || '');
    });
  }

  if (!filePath || !fs.existsSync(filePath)) {
    return res.status(400).json({ error: 'File path does not exist on PC' });
  }

  dispatchFile(filePath, path.basename(filePath), targetAddress, targetPort, res, false, targetId);
});

function collectFilesRecursively(inputPath, outList) {
  try {
    if (!fs.existsSync(inputPath)) return;
    const stat = fs.statSync(inputPath);
    if (stat.isFile()) {
      outList.push(inputPath);
    } else if (stat.isDirectory()) {
      for (const entry of fs.readdirSync(inputPath)) {
        if (entry.startsWith('.')) continue;
        collectFilesRecursively(path.join(inputPath, entry), outList);
      }
    }
  } catch (e) {}
}

function resolveDispatchTargets(targetAddress, targetPort, targetId = '') {
  if (targetId && String(targetId).trim()) {
    const tid = String(targetId).trim();
    const direct = Array.from(discoveredPeers.values()).find(p => p.id === tid && pairing.isTrusted(p.id));
    if (direct) {
      return [{ id: direct.id, address: direct.address, port: direct.port || PORT, name: direct.name || tid }];
    }
    if (pairing.role === 'member' && pairing.adminId) {
      const stored = pairing.peers.get(pairing.adminId);
      const adminPeer = discoveredPeers.get(pairing.adminId) || (stored ? { id: stored.id, address: stored.host, port: stored.port, name: stored.name } : null);
      if (adminPeer && (adminPeer.address || adminPeer.host)) {
        const display = groupMembersCache.find(m => m.id === tid)?.name || tid;
        return [{ id: adminPeer.id, address: adminPeer.address || adminPeer.host, port: adminPeer.port || PORT, name: display, targetId: tid }];
      }
    }
    return [];
  }
  if (targetAddress && !targetAddress.includes('mscorlib') && !targetAddress.includes('Address(')) {
    const reqPort = Number(targetPort) || 0;
    const peerObj = Array.from(discoveredPeers.values()).find(p => p.address === targetAddress && (!reqPort || p.port === reqPort))
      || Array.from(discoveredPeers.values()).find(p => p.address === targetAddress);
    if (!peerObj || !pairing.isTrusted(peerObj.id)) return [];
    return [{
      id: peerObj.id,
      address: targetAddress,
      port: reqPort || (peerObj ? peerObj.port : PORT) || PORT,
      name: peerObj ? peerObj.name : targetAddress
    }];
  }
  return deduplicatedPeerList().map(p => ({
    id: p.id,
    address: p.address,
    port: p.port || PORT,
    name: p.name || p.address
  }));
}

function sha256File(filePath) {
  return new Promise((resolve, reject) => {
    const hash = crypto.createHash('sha256');
    const s = fs.createReadStream(filePath, { highWaterMark: 262144 });
    s.on('data', chunk => hash.update(chunk));
    s.on('end', () => resolve(hash.digest('hex')));
    s.on('error', reject);
  });
}

function sendChunkedHttpUpload(target, uploadSpec, fileName, transferId) {
  return new Promise((resolve) => {
    const progressId = `out-${transferId}`;
    const totalBytes = uploadSpec.totalBytes;
    activeTransfers.set(progressId, {
      id: progressId,
      fileName,
      peerName: target.name || target.address,
      direction: 'SENT',
      progress: 0,
      bytesTransferred: 0,
      totalBytes,
      startedAt: Date.now()
    });

    let settled = false;
    let cancelled = false;
    let fileStream = null;
    const finish = (res) => {
      if (settled) return;
      settled = true;
      activeTransfers.delete(progressId);
      transferCancellers.delete(progressId);
      if (fileStream && !fileStream.destroyed) {
        try { fileStream.destroy(); } catch (_) {}
      }
      resolve(res);
    };

    const hdrs = {
      'Content-Type': `multipart/form-data; boundary=${uploadSpec.boundary}`,
      'Content-Length': totalBytes,
      'X-ClipShare-Transfer-Id': transferId,
      'X-ClipShare-Sha256': uploadSpec.sha256,
      'X-ClipShare-Sender-Name': DEVICE_NAME,
      'X-ClipShare-File-Name': fileName,
      ...pairing.sign(target.id, 'POST', '/api/upload')
    };
    if (target.targetId) hdrs['X-ClipShare-Target-Id'] = target.targetId;
    const request = http.request({
      hostname: target.address,
      port: target.port,
      path: '/api/upload',
      method: 'POST',
      headers: hdrs,
      timeout: 600000
    }, (response) => {
      response.resume();
      const ok = response.statusCode >= 200 && response.statusCode < 300;
      console.log(`${ok ? '✅ Sent' : '⚠️ Rejected'} "${fileName}" to ${target.address} (HTTP ${response.statusCode})`);
      finish({ ok, status: response.statusCode, error: ok ? '' : `HTTP ${response.statusCode}` });
    });

    transferCancellers.set(progressId, () => {
      if (settled) return;
      cancelled = true;
      request.destroy(new Error('Cancelled by you'));
      finish({ ok: false, status: 0, error: 'Cancelled by you', cancelled: true });
    });

    request.on('error', (err) => {
      console.error(`❌ Failed sending "${fileName}" to ${target.address}: ${err.message}`);
      finish({ ok: false, status: 0, error: cancelled ? 'Cancelled by you' : err.message, cancelled });
    });

    request.on('timeout', () => {
      console.error(`⏱ Timeout sending "${fileName}" to ${target.address}`);
      request.destroy();
      finish({ ok: false, status: 0, error: 'Timeout' });
    });

    let sentBytes = uploadSpec.header.length;
    request.write(uploadSpec.header);
    fileStream = fs.createReadStream(uploadSpec.filePath, { highWaterMark: 262144 });
    fileStream.on('data', (chunk) => {
      sentBytes += chunk.length;
      const entry = activeTransfers.get(progressId);
      if (entry) {
        entry.bytesTransferred = Math.min(sentBytes, totalBytes);
        entry.progress = totalBytes > 0 ? Math.min(1, entry.bytesTransferred / totalBytes) : 1;
      }
      if (!request.write(chunk)) {
        fileStream.pause();
        request.once('drain', () => {
          if (fileStream && !fileStream.destroyed) fileStream.resume();
        });
      }
    });
    fileStream.on('end', () => {
      const entry = activeTransfers.get(progressId);
      if (entry) {
        entry.bytesTransferred = totalBytes;
        entry.progress = 1;
      }
      request.end(uploadSpec.footer);
    });
    fileStream.on('error', (err) => {
      console.error(`❌ Read failed for "${fileName}": ${err.message}`);
      request.destroy(err);
      finish({ ok: false, status: 0, error: err.message });
    });
  });
}

async function dispatchFileAsync(absPath, originalName, targetAddress, targetPort, shouldDelete, targetId = '') {
  const targets = resolveDispatchTargets(targetAddress, targetPort, targetId);
  if (targets.length === 0) {
    // Outgoing source retained for explicit resend; clear cached copies through management controls.
    return { status: 'no_targets', okCount: 0, targetCount: 0, error: 'No connected devices found on Wi-Fi' };
  }

  try {
    const stat = await fs.promises.stat(absPath);
    const sha256 = await sha256File(absPath);
    const boundary = '----WebKitFormBoundary' + Math.random().toString(36).substring(2);
    const escapedFileName = String(originalName || 'file').replace(/[\r\n"]/g, '_');
    const header = Buffer.from(
      `--${boundary}\r\n` +
      `Content-Disposition: form-data; name="senderName"\r\n\r\n${DEVICE_NAME}\r\n` +
      `--${boundary}\r\n` +
      `Content-Disposition: form-data; name="file"; filename="${escapedFileName}"\r\n` +
      `Content-Type: application/octet-stream\r\n\r\n`
    );
    const footer = Buffer.from(`\r\n--${boundary}--\r\n`);
    const uploadSpec = {
      filePath: absPath,
      fileSize: stat.size,
      header,
      footer,
      totalBytes: header.length + stat.size + footer.length,
      boundary,
      sha256
    };

    let okCount = 0;
    for (const t of targets) {
      const transferId = crypto.randomUUID ? crypto.randomUUID() : `${Date.now()}-${Math.random().toString(36).slice(2)}`;
      console.log(`📤 Dispatching "${originalName}" to ${t.address}:${t.port} (transferId=${transferId})`);
      const resInfo = await sendChunkedHttpUpload(t, uploadSpec, originalName, transferId);
      recordTransfer({
        fileName: originalName,
        direction: 'SENT',
        peerName: t.name || t.address,
        localPath: absPath,
        targetId: t.targetId || t.id,
        byteCount: stat.size,
        status: resInfo.cancelled ? 'CANCELLED' : resInfo.ok ? 'COMPLETED' : 'FAILED',
        statusMessage: resInfo.ok ? `Sent to ${t.name || t.address}` : resInfo.error
      });
      if (resInfo.ok) okCount++;
      if (resInfo.cancelled) return { status: 'cancelled', okCount, targetCount: targets.length };
    }

    // Outgoing source retained for explicit resend; clear cached copies through management controls.

    if (okCount > 0) {
      emitNotchActivity({
        title: `Sent ${originalName}`,
        subtitle: targets.length === 1 ? `To ${targets[0].name}` : `Delivered to ${okCount}/${targets.length} device(s)`,
        kind: 'success'
      });
    } else {
      emitNotchActivity({
        title: `Failed ${originalName}`,
        subtitle: targets.length === 1 ? `Could not reach ${targets[0].name}` : 'No target accepted upload',
        kind: 'error'
      });
    }
    return { status: okCount > 0 ? 'ok' : 'failed', okCount, targetCount: targets.length };
  } catch (err) {
    // Outgoing source retained for explicit resend; clear cached copies through management controls.
    emitNotchActivity({ title: 'Send Failed', subtitle: err.message, kind: 'error' });
    return { status: 'error', okCount: 0, targetCount: targets.length, error: err.message };
  }
}

function dispatchFile(absPath, originalName, targetAddress, targetPort, res, shouldDelete, targetId = '') {
  dispatchFileAsync(absPath, originalName, targetAddress, targetPort, shouldDelete, targetId).then((result) => {
    if (result.status === 'cancelled') return res.json({ ...result, file: originalName });
    if (result.status === 'no_targets') {
      return res.status(400).json({ error: result.error });
    }
    if (result.status === 'error') {
      return res.status(500).json({ error: result.error });
    }
    res.status(result.okCount > 0 ? 200 : 502).json({ ...result, file: originalName });
  });
}

// Send multiple files and/or folders selected or dropped onto the Windows notch
app.post('/api/send-paths', async (req, res) => {
  const { paths, address, port, targetId } = req.body || {};
  const rawPaths = Array.isArray(paths) ? paths : [];
  const files = [];
  for (const p of rawPaths) {
    if (typeof p === 'string' && p.trim()) {
      collectFilesRecursively(p.trim(), files);
    }
  }
  const uniqueFiles = Array.from(new Set(files));
  if (uniqueFiles.length === 0) {
    emitNotchActivity({ title: 'No Valid Files', subtitle: 'Selected path contained no files', kind: 'error' });
    return res.status(400).json({ error: 'No valid files found' });
  }
  const targets = resolveDispatchTargets(address, Number(port) || PORT, targetId || '');
  if (targets.length === 0) {
    emitNotchActivity({ title: 'No Devices Found', subtitle: 'Connect a device on Wi-Fi first', kind: 'error' });
    return res.status(400).json({ error: 'No connected devices found on Wi-Fi' });
  }

  let sentFiles = 0;
  for (const fp of uniqueFiles) {
    const r = await dispatchFileAsync(fp, path.basename(fp), address, Number(port) || PORT, false, targetId || '');
    if (r.status === 'cancelled') return res.json({ status: 'cancelled', fileCount: uniqueFiles.length, sentFiles, targetCount: targets.length });
    if (r.okCount > 0) sentFiles++;
  }

  if (uniqueFiles.length > 1) {
    emitNotchActivity({
      title: sentFiles > 0 ? `Sent ${sentFiles}/${uniqueFiles.length} Files` : 'Batch Send Failed',
      subtitle: targets.length === 1 ? `To ${targets[0].name}` : `Across ${targets.length} device(s)`,
      kind: sentFiles > 0 ? 'success' : 'error'
    });
  }
  res.json({ status: sentFiles > 0 ? 'ok' : 'failed', fileCount: uniqueFiles.length, sentFiles, targetCount: targets.length });
});

app.post('/api/files/open', (req, res) => {
  const targetPath = String((req.body && req.body.path) || '').trim();
  if (!targetPath || !fs.existsSync(targetPath)) return res.status(404).json({ error: 'File not found' });
  try {
    spawn('cmd', ['/c', 'start', '', targetPath], { windowsHide: true, detached: true, stdio: 'ignore' }).unref();
    res.json({ status: 'ok' });
  } catch (e) {
    res.status(500).json({ error: e.message });
  }
});

app.post('/api/files/reveal', (req, res) => {
  const targetPath = String((req.body && req.body.path) || '').trim();
  if (!targetPath || !fs.existsSync(targetPath)) return res.status(404).json({ error: 'File not found' });
  try {
    spawn('explorer.exe', [`/select,${path.resolve(targetPath)}`], { windowsHide: true, detached: true, stdio: 'ignore' }).unref();
    res.json({ status: 'ok' });
  } catch (e) {
    res.status(500).json({ error: e.message });
  }
});

app.post('/api/files/open-downloads', (req, res) => {
  try {
    spawn('explorer.exe', [downloadsDir], { windowsHide: true, detached: true, stdio: 'ignore' }).unref();
    res.json({ status: 'ok' });
  } catch (e) {
    res.status(500).json({ error: e.message });
  }
});

// --- Dynamic Island Media Controller + Cross-Browser Extension Bridge ---
const MEDIA_PS_SCRIPT = path.join(appDir, 'media_control.ps1');
let cachedMediaState = {
  hasMedia: false, playing: false, buffering: false, status: 'Idle', title: '', artist: '', app: '',
  siteName: '', sessionId: '', sourceType: '', currentTime: 0, duration: 0, volume: 50, muted: false,
  artworkBase64: '', artworkUrl: '', extensionConnected: false, sessions: [], updated: 0
};
let cachedArtworkKey = '';
let cachedArtworkBase64 = '';
let selectedMediaSessionId = '';
const browserClients = new Map();       // clientId -> { browserName, sessions, lastSeen }
const sessionOwnerClient = new Map();   // sessionId -> clientId
const browserCommandQueues = new Map(); // clientId -> [cmd]
const browserLongPollWaiters = new Map(); // clientId -> Set<resolveFn>

function pruneStaleBrowserClients() {
  const now = Date.now();
  for (const [cid, bucket] of browserClients.entries()) {
    if (now - bucket.lastSeen > 14000) {
      browserClients.delete(cid);
      for (const [sid, owner] of sessionOwnerClient.entries()) {
        if (owner === cid) sessionOwnerClient.delete(sid);
      }
    }
  }
}

function enqueueBrowserMediaCommand(clientId, sessionId, action, value, position) {
  const cmd = { sessionId, action, value, position, issuedAtMs: Date.now() };
  const waiters = browserLongPollWaiters.get(clientId);
  if (waiters && waiters.size > 0) {
    browserLongPollWaiters.delete(clientId);
    for (const resolve of waiters) {
      try { resolve([cmd]); } catch (e) {}
    }
    return;
  }
  const q = browserCommandQueues.get(clientId) || [];
  q.push(cmd);
  if (q.length > 20) q.shift();
  browserCommandQueues.set(clientId, q);
}

function mergeMediaSessions(smtcData) {
  pruneStaleBrowserClients();
  const extSessions = [];
  const extBrowsers = new Set();
  for (const bucket of browserClients.values()) {
    const activeSessions = (bucket.sessions || []).filter(s => s && s.title);
    if (bucket.browserName && activeSessions.length > 0) {
      extBrowsers.add(String(bucket.browserName).toLowerCase());
    }
    for (const s of activeSessions) {
      extSessions.push(s);
    }
  }

  const smtcList = Array.isArray(smtcData && smtcData.sessions) ? smtcData.sessions : [];
  const filteredSmtc = smtcList.filter(s => {
    const appName = String(s.browserOrApp || s.app || '').toLowerCase();
    return !extBrowsers.has(appName);
  });

  const merged = [...extSessions, ...filteredSmtc].sort((a, b) => {
    if (Boolean(a.playing) !== Boolean(b.playing)) return a.playing ? -1 : 1;
    if ((a.sourceType || '') !== (b.sourceType || '')) {
      if (a.sourceType === 'extension') return -1;
      if (b.sourceType === 'extension') return 1;
    }
    if (Boolean(a.isActiveTab) !== Boolean(b.isActiveTab)) return a.isActiveTab ? -1 : 1;
    return (Number(b.updatedAtMs) || 0) - (Number(a.updatedAtMs) || 0);
  });
  if (selectedMediaSessionId && !merged.some(s => s.sessionId === selectedMediaSessionId)) selectedMediaSessionId = '';

  if (merged.length === 0) {
    cachedArtworkKey = '';
    cachedArtworkBase64 = '';
    cachedMediaState = {
      hasMedia: false,
      playing: false,
      buffering: false,
      status: 'Idle',
      title: '',
      artist: '',
      app: '',
      siteName: '',
      sessionId: '',
      sourceType: '',
      currentTime: 0,
      duration: 0,
      volume: (smtcData && typeof smtcData.volume === 'number') ? smtcData.volume : cachedMediaState.volume,
      muted: Boolean(smtcData && smtcData.muted),
      artworkBase64: '',
      artworkUrl: '',
      extensionConnected: browserClients.size > 0,
      sessions: [],
      updated: Date.now()
    };
    return cachedMediaState;
  }

  // Explicit source selection wins; otherwise choose the playing session first.
  const primary = merged.find(s => s.sessionId === selectedMediaSessionId) || merged[0];
  const trackKey = `${primary.app || primary.browserOrApp || ''}|${primary.title || ''}|${primary.artist || ''}`;

  cachedMediaState = {
    hasMedia: true,
    playing: Boolean(primary.playing),
    buffering: Boolean(primary.buffering),
    status: primary.status || (primary.playing ? 'Playing' : 'Paused'),
    title: primary.title || 'Media',
    artist: primary.artist || primary.siteName || primary.browserOrApp || '',
    app: primary.browserOrApp || primary.app || 'Media',
    siteName: primary.siteName || '',
    sessionId: primary.sessionId,
    sourceType: primary.sourceType || 'smtc',
    currentTime: Number(primary.currentTime || 0),
    duration: Number(primary.duration || 0),
    playbackRate: Number(primary.playbackRate) > 0 ? Number(primary.playbackRate) : 1,
    volume: primary.sourceType === 'extension'
      ? Math.round((Number(primary.volume ?? 1) * 100))
      : ((smtcData && typeof smtcData.volume === 'number') ? smtcData.volume : cachedMediaState.volume),
    muted: primary.sourceType === 'extension' ? Boolean(primary.muted) : Boolean(smtcData && smtcData.muted),
    artworkUrl: primary.artworkUrl || '',
    artworkBase64: (primary.sourceType !== 'extension' && trackKey === cachedArtworkKey) ? cachedArtworkBase64 : '',
    tabUrl: primary.tabUrl || '',
    canSeek: Boolean(primary.canSeek),
    canControlVolume: primary.canControlVolume !== false,
    canNextPrev: primary.canNextPrev !== false,
    extensionConnected: browserClients.size > 0,
    sessions: merged,
    updated: Number(primary.updatedAtMs) || Date.now()
  };
  return cachedMediaState;
}

let mediaQueryInFlight = null;
let mediaRetryAfter = 0;
function queryMediaState(action = 'status', value = -1, forceArt = false, sessionId = '', position = -1) {
  if (action === 'status' && mediaQueryInFlight) return mediaQueryInFlight;
  if (action === 'status' && Date.now() < mediaRetryAfter) return Promise.resolve(cachedMediaState);
  const query = new Promise((resolve, reject) => {
    if (action === 'select_session' && sessionId) {
      selectedMediaSessionId = sessionId;
      return resolve(mergeMediaSessions({ volume: cachedMediaState.volume, muted: cachedMediaState.muted, sessions: cachedMediaState.sessions.filter(s => s.sourceType !== 'extension') }));
    }

    pruneStaleBrowserClients();
    const targetSid = sessionId || selectedMediaSessionId || cachedMediaState.sessionId;
    if (action !== 'status' && String(targetSid).startsWith('ext:') && !sessionOwnerClient.has(targetSid)) {
      return reject(new Error('Browser media session is no longer connected'));
    }
    if (action && action !== 'status' && targetSid && sessionOwnerClient.has(targetSid)) {
      const cid = sessionOwnerClient.get(targetSid);
      const normAction = action === 'setvol' ? 'set_media_volume' : action;
      const extVal = (normAction === 'set_media_volume' && value > 1) ? value / 100.0 : value;
      enqueueBrowserMediaCommand(cid, targetSid, normAction, extVal >= 0 ? extVal : null, position >= 0 ? position : null);
      return resolve(mergeMediaSessions({ volume: cachedMediaState.volume, muted: cachedMediaState.muted, sessions: cachedMediaState.sessions.filter(s => s.sourceType !== 'extension') }));
    }

    if (!fs.existsSync(MEDIA_PS_SCRIPT)) {
      if (action !== 'status') return reject(new Error('Media control helper is missing'));
      return resolve(cachedMediaState);
    }
    const args = ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', MEDIA_PS_SCRIPT, '-Action', action];
    if (targetSid) args.push('-SessionId', targetSid);
    if (value >= 0) args.push('-Value', String(value));
    if (position >= 0) args.push('-Position', String(position));
    if (forceArt) args.push('-WithArt');
    execFile('powershell', args, { timeout: forceArt ? 12000 : 6500, windowsHide: true, encoding: 'utf8' }, (err, stdout) => {
      if (!err && stdout && stdout.trim()) {
        try {
          const parsed = JSON.parse(stdout.trim());
          if (action !== 'status' && parsed.commandSucceeded !== true) {
            return reject(new Error(`Media command ${action} was not accepted by Windows`));
          }
          mediaRetryAfter = 0;
          const trackKey = parsed.hasMedia && parsed.title ? `${parsed.app || ''}|${parsed.title}|${parsed.artist || ''}` : '';
          if (parsed.artworkBase64) {
            cachedArtworkKey = trackKey;
            cachedArtworkBase64 = parsed.artworkBase64;
          } else if (!trackKey) {
            cachedArtworkKey = '';
            cachedArtworkBase64 = '';
          } else if (trackKey !== cachedArtworkKey && !forceArt) {
            cachedArtworkKey = trackKey;
            cachedArtworkBase64 = '';
            setTimeout(() => { queryMediaState('status', -1, true, sessionId); }, 50);
          }
          return resolve(mergeMediaSessions(parsed));
        } catch (error) {
          if (action !== 'status') return reject(error);
        }
      }
      if (action === 'status') {
        mediaRetryAfter = Date.now() + 3000;
        console.warn(`[media] status query failed: ${err ? err.message : 'invalid response'}; retrying in 3s`);
      }
      if (action !== 'status') return reject(new Error(err ? err.message : 'Media control returned no valid response'));
      resolve(mergeMediaSessions({ volume: cachedMediaState.volume, muted: cachedMediaState.muted, sessions: [] }));
    });
  });
  if (action !== 'status') return query;
  mediaQueryInFlight = query.finally(() => { mediaQueryInFlight = null; });
  return mediaQueryInFlight;
}

// One background media sample serves the dashboard and the notch. The WPF
// helper takes several seconds on some machines, so UI requests never spawn it.
if (process.env.NEARBIND_HEADLESS !== '1') setInterval(() => { if (Date.now()-cachedMediaState.updated > 5000) queryMediaState('status'); }, 6000);

app.post('/api/media/browser-sessions', (req, res) => {
  const { clientId, browserName, sessions } = req.body || {};
  if (!clientId) return res.status(400).json({ error: 'clientId required' });

  const list = (Array.isArray(sessions) ? sessions : []).filter(s => s && s.status !== 'Ended');
  browserClients.set(String(clientId), {
    browserName: browserName || 'Browser',
    sessions: list,
    lastSeen: Date.now()
  });
  for (const [sid, owner] of sessionOwnerClient.entries()) {
    if (owner === clientId) sessionOwnerClient.delete(sid);
  }
  for (const s of list) {
    if (s && s.sessionId) sessionOwnerClient.set(s.sessionId, clientId);
  }

  const queued = browserCommandQueues.get(clientId) || [];
  browserCommandQueues.delete(clientId);

  mergeMediaSessions({
    volume: cachedMediaState.volume,
    muted: cachedMediaState.muted,
    sessions: (cachedMediaState.sessions || []).filter(s => s.sourceType !== 'extension')
  });

  res.json({ ok: true, commands: queued });
});

app.get('/api/media/browser-commands', (req, res) => {
  const clientId = String(req.query.clientId || '');
  if (!clientId) return res.json({ commands: [] });

  const queued = browserCommandQueues.get(clientId);
  if (queued && queued.length > 0) {
    browserCommandQueues.delete(clientId);
    return res.json({ commands: queued });
  }

  const waitMs = Math.min(Math.max(parseInt(req.query.waitMs || '15000', 10) || 15000, 500), 20000);
  let resolved = false;
  let timer = null;
  const finish = (cmds) => {
    if (resolved) return;
    resolved = true;
    if (timer) clearTimeout(timer);
    const set = browserLongPollWaiters.get(clientId);
    if (set) {
      set.delete(finish);
      if (set.size === 0) browserLongPollWaiters.delete(clientId);
    }
    if (!res.destroyed && !res.writableEnded) res.json({ commands: cmds || [] });
  };

  if (!browserLongPollWaiters.has(clientId)) browserLongPollWaiters.set(clientId, new Set());
  browserLongPollWaiters.get(clientId).add(finish);
  res.on('close', () => { if (!resolved) finish([]); });
  timer = setTimeout(() => finish([]), waitMs);
});

app.get('/api/media', (req, res) => {
  res.json(cachedMediaState);
});

app.post('/api/media/control', async (req, res) => {
  const action = req.body && req.body.action;
  const value = req.body && typeof req.body.value === 'number' ? req.body.value : -1;
  const position = req.body && typeof req.body.position === 'number' ? req.body.position : -1;
  const sessionId = req.body && typeof req.body.sessionId === 'string' ? req.body.sessionId : '';
  const allowed = ['playpause', 'play', 'pause', 'next', 'prev', 'seek_-10', 'seek_10', 'seek_to', 'setvol', 'set_media_volume', 'toggle_mute', 'mute', 'unmute', 'select_session', 'focus_tab'];
  if (allowed.includes(action)) {
    try {
      const updated = await queryMediaState(action, value, false, sessionId, position);
      const targetSid = sessionId || selectedMediaSessionId || updated.sessionId;
      return res.json({ status: action !== 'select_session' && sessionOwnerClient.has(targetSid) ? 'queued' : 'ok', media: updated });
    } catch (error) {
      console.warn(`[media] control failed action=${action} reason=${error.message}`);
      return res.status(502).json({ status: 'failed', error: error.message, media: cachedMediaState });
    }
  }
  res.status(400).json({ error: 'invalid action' });
});

app.get('/api/notch-state', (req, res) => {
  const clipPreview = latestClipboardText
    ? (latestClipboardText.length > 260 ? latestClipboardText.slice(0, 260) : latestClipboardText)
    : '';
  res.json({
    deviceId: DEVICE_ID,
    deviceName: DEVICE_NAME,
    port: PORT,
    notchActive,
    groupConnectionState: getGroupConnectionState(),
    pairing: pairing.snapshot(),
    groupMembers: getEffectiveGroupMembers(),
    remoteSession: remoteSessions.snapshot(),
    downloadsDir,
    peers: deduplicatedPeerList(),
    clipboard: clipPreview,
    clipboardSource: latestClipboardSource || 'This PC',
    clipboardHistory: clipboardHistory.snapshot().slice(0, 12),
    activeTransfers: Array.from(activeTransfers.values()),
    transferHistory: transferHistory.slice(0, 20),
    pendingScreenshots: pendingScreenshots.map(p => ({
      id: p.id,
      originalName: p.originalName,
      senderName: p.senderName,
      time: p.time
    })),
    notifications: notificationStore.list().slice(0, 25).map(n => ({
      key: n.key,
      appName: n.appName || 'Notification',
      sourceId: n.sourceId || '',
      sourceName: n.sourceName || 'Phone',
      notificationId: n.notificationId || '',
      title: n.title || 'New notification',
      message: n.message || '',
      receivedAt: n.receivedAt || n.updatedAt || Date.now(),
      read: Boolean(n.read),
      callNotification: Boolean(n.callNotification),
      callPhase: n.callPhase || '',
      callActions: Array.isArray(n.callActions) ? n.callActions : [],
      appIcon: n.appIcon || ''
    })),
    unreadNotifications: notificationStore.list().filter(n => !n.read).length,
    recentCalls: callHistoryStore.list(),
    latestActivity,
    media: cachedMediaState
  });
});

// The active notch is the WPF process started by ensureNotchReady().
// Keep the main-window restore path for unexpected notch exits.
let notchActive = false;

function restoreMainWindow(launchIfMissing = false) {
  const script = `Add-Type -AssemblyName System.Windows.Forms
Add-Type @"
using System;
using System.Runtime.InteropServices;
public class W {
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int n);
  [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
}
"@
$all = @(Get-Process msedge -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne 0 -and $_.MainWindowTitle -match 'NearBind' })
foreach ($p in $all) {
  $cmd = if ([W]::IsIconic($p.MainWindowHandle)) { 9 } else { 5 }
  [W]::ShowWindow($p.MainWindowHandle, $cmd) | Out-Null
  [W]::SetForegroundWindow($p.MainWindowHandle) | Out-Null
}
if ($all.Count -eq 0) { exit 2 }
`;
  const tmpPath = path.join(os.tmpdir(), 'clipshare_restore_main.ps1');
  try { fs.writeFileSync(tmpPath, script, 'utf8'); } catch (e) {}
  exec('powershell -NoProfile -ExecutionPolicy Bypass -File "' + tmpPath + '"', { timeout: 4000, windowsHide: true }, (err) => {
    if (launchIfMissing && err && err.code === 2) launchNativeAppWindow();
  });
}

let notchProc = null;
let notchLaunchPromise = null;

function ensureNotchReady() {
  if (notchProc && notchProc.exitCode === null && !notchProc.killed && !notchLaunchPromise) return Promise.resolve();
  if (notchLaunchPromise) return notchLaunchPromise;
  const notchScript = path.join(appDir, 'notch.ps1');
  if (!fs.existsSync(notchScript)) return Promise.reject(new Error('Notch script missing'));
  const proc = spawn('powershell', ['-Sta', '-NoLogo', '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', notchScript, '-Force', '-Prewarm', '-SessionToken', LOCAL_SESSION_TOKEN], {
    detached: false, stdio: ['ignore', 'pipe', 'pipe'], windowsHide: true
  });
  notchProc = proc;
  const launch = new Promise((resolve, reject) => {
  let ready = false;
  let output = '';
  let errorOutput = '';
  const timer = setTimeout(() => fail('Notch window did not become ready within 30 seconds'), 30000);
  const fail = reason => {
    if (ready) return;
    ready = true;
    clearTimeout(timer);
    if (notchProc === proc) notchProc = null;
    try { proc.kill(); } catch (error) {}
    console.error(`[notch] launch failed: ${reason} ${errorOutput.trim().slice(0, 800)}`);
    reject(new Error(reason));
  };
  proc.stdout.on('data', chunk => {
    output += String(chunk);
    if (output.includes('CLIPSHARE_NOTCH_READY') && !ready) {
      ready = true;
      clearTimeout(timer);
      console.log('[notch] window prewarmed');
      resolve();
    }
    if (output.length > 2000) output = output.slice(-2000);
  });
  proc.stderr.on('data', chunk => {
    errorOutput += String(chunk);
    for (const line of String(chunk).split(/\r?\n/)) if (line.trim()) console.log(line.trim());
    if (errorOutput.length > 4000) errorOutput = errorOutput.slice(-4000);
  });
  proc.on('error', error => fail(error.message));
  proc.on('exit', code => {
    if (!ready) fail(`Notch process exited (${code})`);
    if (notchProc === proc) {
      notchProc = null;
      if (notchActive) restoreMainWindow();
      notchActive = false;
      console.error(`[notch] window exited code=${code} ${errorOutput.trim().slice(-1200)}`);
    }
  });
  });
  notchLaunchPromise = launch;
  launch.finally(() => { if (notchLaunchPromise === launch) notchLaunchPromise = null; }).catch(() => {});
  return launch;
}

app.post('/api/window/minimize', async (req, res) => {
  try {
    await ensureNotchReady();
    notchActive = true;
    res.json({ status: 'notch' });
  } catch (error) {
    res.status(500).json({ error: error.message });
  }
});

app.post('/api/window/restore', (req, res) => {
  notchActive = false;
  if (process.env.NEARBIND_HEADLESS !== '1') restoreMainWindow(false);
  res.json({ status: 'restored' });
});

app.post('/api/app/quit', (req, res) => {
  res.json({ status: 'quitting' });
  if (notchProc) {
    try { notchProc.kill(); } catch (e) {}
  }
  if (inputPs) {
    try { inputPs.kill(); } catch (e) {}
  }
  setTimeout(() => shutdownClipShare(), 150);
});

let shutdownStarted = false;
function shutdownClipShare() {
  if (shutdownStarted) return;
  shutdownStarted = true;
  discoveryStopped = true;
  discoveryGeneration++;
  for (const request of activeDiscoveryRequests) request.destroy();
  if (clipboardMonitorRestart) clearTimeout(clipboardMonitorRestart);
  if (clipboardMonitor) clipboardMonitor.kill();
  try { if (notchProc) notchProc.kill(); } catch (e) {}
  try { if (trayProc) trayProc.kill(); } catch (e) {}
  try { if (inputPs) inputPs.kill(); } catch (e) {}
  try { server.close(); } catch (e) {}
  try { udpInputServer.close(); } catch (e) {}
  setTimeout(() => process.exit(0), 100);
}
process.once('SIGINT', shutdownClipShare);
process.once('SIGTERM', shutdownClipShare);

app.post('/api/app/uninstall', (req, res) => {
  const removeDownloads = !!(req.body && req.body.removeDownloads);
  if (process.platform === 'win32') {
    const srcPs = path.join(appDir, 'uninstall.ps1');
    if (!fs.existsSync(srcPs)) {
      return res.status(500).json({ error: 'Uninstaller script not found' });
    }
    try {
      const installDir = (process.pkg ? path.dirname(process.execPath) : appDir);
      const stagedPs = path.join(os.tmpdir(), `clipshare_app_uninstall_${Date.now()}.ps1`);
      fs.writeFileSync(stagedPs, fs.readFileSync(srcPs, 'utf8'), 'utf8');
      const args = [
        '-NoProfile',
        '-ExecutionPolicy', 'Bypass',
        '-WindowStyle', 'Hidden',
        '-File', stagedPs,
        '-Silent',
        '-ShowUI',
        '-WaitPid', String(process.pid),
        '-InstallDir', installDir,
        '-SessionToken', LOCAL_SESSION_TOKEN,
        '-SelfCleanupScriptPath', stagedPs
      ];
      if (removeDownloads) args.push('-RemoveReceivedFiles');
      const child = spawn('powershell', args, { detached: true, stdio: 'ignore', windowsHide: true });
      child.unref();
    } catch (e) {
      return res.status(500).json({ error: e.message });
    }
  } else if (process.platform === 'darwin') {
    try {
      const macUninstaller = path.resolve(appDir, '..', 'macosApp', 'dist', 'Uninstall ClipShare.app', 'Contents', 'MacOS', 'UninstallClipShare');
      if (fs.existsSync(macUninstaller)) {
        const args = ['--wait-pid', String(process.pid), '--auto-start'];
        if (removeDownloads) args.push('--remove-downloads');
        const child = spawn(macUninstaller, args, { detached: true, stdio: 'ignore' });
        child.unref();
      } else {
        return res.status(404).json({ error: 'macOS uninstaller bundle not found' });
      }
    } catch (e) {
      return res.status(500).json({ error: e.message });
    }
  } else {
    return res.status(400).json({ error: 'Unsupported platform for integrated uninstaller' });
  }

  res.json({ status: 'uninstalling' });
  try { if (notchProc) notchProc.kill(); } catch (e) {}
  try { if (trayProc) trayProc.kill(); } catch (e) {}
  try { if (inputPs) inputPs.kill(); } catch (e) {}
  setTimeout(() => shutdownClipShare(), 150);
});



// Serve a pending screenshot image for the expanded history view
app.get('/api/pending-screenshot/:id', (req, res) => {
  const item = pendingScreenshots.find(p => p.id === req.params.id);
  if (!item || !fs.existsSync(item.tempPath)) return res.status(404).json({ error: 'Not found' });
  res.sendFile(item.tempPath);
});

app.post('/api/pending-screenshots/resolve', async (req, res) => {
  const { id, accept, alwaysTrust } = req.body || {};
  const index = pendingScreenshots.findIndex(p => p.id === id);
  if (index === -1) return res.status(404).json({ error: 'Not found' });

  const item = pendingScreenshots[index];
  pendingScreenshots.splice(index, 1);

  if (accept) {
    try {
      const saved = await saveReceivedFile(item.tempPath, item.originalName, downloadsDir);
      await fs.promises.unlink(item.tempPath);
      if (alwaysTrust && item.senderName) {
        trustedSenders.add(item.senderName);
        saveTrustedSenders();
      }
      const fileSize = saved.size;
      recordTransfer({
        fileName: saved.name,
        direction: 'RECEIVED',
        peerName: item.senderName,
        localPath: saved.path,
        byteCount: fileSize,
        status: 'COMPLETED',
        statusMessage: `Screenshot from ${item.senderName}`
      });
      emitNotchActivity({
        title: `Saved ${saved.name}`,
        subtitle: `Screenshot from ${item.senderName}`,
        kind: 'success',
        localPath: saved.path
      });
      console.log(`✅ Accepted screenshot saved to ${saved.path}`);
      return res.json({ status: 'saved', file: saved.name, bytes: saved.size, sha256: saved.sha256 });
    } catch (e) {
      pendingScreenshots.splice(index, 0, item);
      return res.status(500).json({ error: `Failed saving file: ${e.message}` });
    }
  } else {
    try { fs.unlinkSync(item.tempPath); } catch (e) {}
    console.log(`❌ Rejected screenshot "${item.originalName}"`);
    return res.json({ status: 'dismissed' });
  }
});

function normalizeClipText(s) {
  // Normalize platform line endings for echo detection while preserving all
  // meaningful leading and trailing spaces in the actual clipboard content.
  return String(s || '').replace(/\r\n/g, '\n');
}

function clipboardFingerprint(text) {
  return crypto.createHash('sha256').update(String(text), 'utf8').digest('hex').slice(0, 12);
}

app.post('/api/clipboard', async (req, res) => {
  const { text, senderId, senderName } = req.body || {};
  if (!isLocalRequest(req) && senderId !== req.pairedDeviceId) return res.status(403).json({ error: 'Sender identity mismatch' });
  if (senderId && senderId === DEVICE_ID) {
    return res.json({ status: 'received', ignored: 'self', bytes: typeof text === 'string' ? Buffer.byteLength(text, 'utf8') : 0 });
  }
  const targetId = String(req.headers['x-clipshare-target-id'] || '').trim();
  const relayed = Boolean(req.headers['x-clipshare-group-relay']);
  if (targetId && targetId !== DEVICE_ID) {
    if (pairing.role !== 'admin' || !req.pairedDeviceId || targetId === req.pairedDeviceId || !pairing.isTrusted(targetId)) {
      return res.status(403).json({ error: 'Invalid group destination' });
    }
    const peer = deduplicatedPeerList().find(item => item.id === targetId);
    if (!peer) return res.status(503).json({ error: 'Selected group member is offline' });
    const sent = await sendToSinglePeer(peer, text, crypto.randomUUID().slice(0, 8), true, senderName || DEVICE_NAME);
    return res.status(sent ? 200 : 502).json({ status: sent ? 'received' : 'failed' });
  }
  if (typeof text === 'string' && text.trim().length > 0) {
    const normalizedIncoming = normalizeClipText(text);
    const sender = senderName || 'Device';
    try {
      suppressIncomingClipboard = { hash: clipboardFingerprint(text), time: Date.now() };
      await writeClipboard(text);
      clipboardMonitorText = text;
      lastCopiedText = normalizedIncoming;
      latestClipboardText = text;
      latestClipboardSource = `From ${sender}`;
      console.log(`[clipboard] applied source=${sender} hash=${clipboardFingerprint(text)} bytes=${Buffer.byteLength(text, 'utf8')}`);

      try { clipboardHistory.add({ senderName: sender, text }); }
      catch (error) { console.warn(`[history] save failed: ${error.message}`); }
      if (!relayed && !targetId && pairing.role === 'admin' && req.pairedDeviceId) {
        const targets = deduplicatedPeerList().filter(p => p.id !== req.pairedDeviceId);
        for (const peer of targets) {
          sendToSinglePeer(peer, text, crypto.randomUUID().slice(0, 8), true, sender)
            .catch(error => console.warn(`[clipboard] relay failed destination=${peer.id} reason=${error.message}`));
        }
      }

      emitNotchActivity({
        title: 'Clipboard Copied',
        subtitle: `From ${sender} (${text.length} chars)`,
        kind: 'clipboard'
      });

      toastIfNotNotch({
        label: 'CLIPBOARD COPIED',
        title: sender,
        body: formatTextNotificationBody(sender, text),
        glyph: 'E794',
        width: 420,
        height: 160,
        duration: 5000
      });
    } catch (err) {
      suppressIncomingClipboard = null;
      console.log(`❌ Failed to write copied text to clipboard: ${err.message}`);
      emitNotchActivity({
        title: 'Clipboard Failed',
        subtitle: 'Could not update Windows clipboard',
        kind: 'error'
      });
      toastIfNotNotch({
        label: 'CLIPBOARD COPIED',
        title: sender,
        body: 'Failed to copy to Windows clipboard. Please try again.',
        glyph: 'E794',
        width: 420,
        height: 96,
        duration: 5000
      });
      return res.status(500).json({ status: 'error', error: 'clipboard_write_failed' });
    }
    return res.json({ status: 'received', bytes: Buffer.byteLength(text, 'utf8') });
  }
  res.status(400).json({ error: 'Invalid payload' });
});

function sendToSinglePeer(peer, text, eventId = crypto.randomUUID().slice(0, 8), groupRelay = false, senderNameOverride = DEVICE_NAME, targetId = '') {
  return new Promise((resolve) => {
    const payload = JSON.stringify({
      text,
      senderId: DEVICE_ID,
      senderName: senderNameOverride || DEVICE_NAME,
      groupRelay,
      timestamp: Date.now()
    });

    const attempt = (remaining) => {
      let settled = false;
      const finish = (ok) => {
        if (settled) return;
        settled = true;
        if (!ok && remaining > 0) {
          setTimeout(() => attempt(remaining - 1), 300);
        } else {
          resolve(ok);
        }
      };
      const req = http.request({
        hostname: peer.address,
        port: peer.port,
        path: '/api/clipboard',
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          'Content-Length': Buffer.byteLength(payload),
          ...pairing.sign(peer.id, 'POST', '/api/clipboard'),
          ...(groupRelay ? { 'X-ClipShare-Group-Relay': DEVICE_ID } : {}),
          ...(targetId ? { 'X-ClipShare-Target-Id': targetId } : {})
        },
        timeout: 2500
      }, (res) => {
        let body = '';
        res.setEncoding('utf8');
        res.on('data', chunk => body += chunk);
        res.on('end', () => {
          let ack = false;
          try { ack = res.statusCode >= 200 && res.statusCode < 300 && JSON.parse(body).status === 'received'; } catch (e) {}
          if (!ack) console.warn(`[clipboard] send rejected id=${eventId} destination=${peer.id || peer.address} status=${res.statusCode}`);
          finish(ack);
        });
      });
      req.on('error', error => {
        if (settled) return;
        console.warn(`[clipboard] send failed id=${eventId} destination=${peer.id || peer.address} reason=${error.code || error.message}`);
        finish(false);
      });
      req.on('timeout', () => {
        if (settled) return;
        console.warn(`[clipboard] send timeout id=${eventId} destination=${peer.id || peer.address}`);
        finish(false);
        req.destroy();
      });
      req.end(payload);
    };
    attempt(1);
  });
}

// Auto-sync clipboard & PC screenshots to active devices
let lastSentClipboardImageHash = "";
// Time-based dedup shared between folder and clipboard watchers (5s window)
let lastScreenshotBroadcastTime = 0;

function isScreenshotBroadcastRecent() {
  return Date.now() - lastScreenshotBroadcastTime < 5000;
}

function markScreenshotBroadcastTime() {
  lastScreenshotBroadcastTime = Date.now();
}

let clipboardMonitor = null;
let clipboardMonitorRestart = null;
let clipboardMonitorBuffer = '';
let clipboardMonitorReady = false;
let suppressIncomingClipboard = null;

async function processClipboardChange(currentClip) {
  const normalized = normalizeClipText(currentClip);
  if (!normalized || !normalized.trim()) return;
  const fingerprint = clipboardFingerprint(currentClip);
  if (suppressIncomingClipboard && suppressIncomingClipboard.hash === fingerprint && Date.now() - suppressIncomingClipboard.time < 10000) {
    suppressIncomingClipboard = null;
    console.log(`[clipboard] received event suppressed hash=${fingerprint}`);
    return;
  }
  lastCopiedText = normalized;
  latestClipboardText = currentClip;
  latestClipboardSource = 'This PC';
  const eventId = crypto.randomUUID().slice(0, 8);
  const targets = deduplicatedPeerList();
  try { clipboardHistory.add({ senderName: 'This PC', text: currentClip }); }
  catch (error) { console.warn(`[history] save failed: ${error.message}`); }
  console.log(`[clipboard] detected id=${eventId} source=windows bytes=${Buffer.byteLength(currentClip, 'utf8')} targets=${targets.length}`);
  const results = await Promise.all(targets.map(async peer => {
    const ok = await sendToSinglePeer(peer, currentClip, eventId);
    console.log(`[clipboard] ${ok ? 'ack' : 'failed'} id=${eventId} destination=${peer.id}`);
    return ok;
  }));
  const sent = results.filter(Boolean).length;
  if (sent > 0) emitNotchActivity({ title: 'Clipboard Synced', subtitle: `Auto-sent to ${sent} device(s)`, kind: 'clipboard' });
}

function startClipboardMonitor() {
  if (clipboardMonitor || shutdownStarted) return;
  const monitorScript = path.join(appDir, 'clipboard_monitor.ps1');
  if (!fs.existsSync(monitorScript)) { console.error('[clipboard] monitor script missing'); return; }
  const proc = spawn('powershell', ['-Sta', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', monitorScript], {
    windowsHide: true, stdio: ['ignore', 'pipe', 'pipe']
  });
  clipboardMonitor = proc;
  proc.stdout.on('data', chunk => {
    clipboardMonitorBuffer += chunk.toString('utf8');
    let end;
    while ((end = clipboardMonitorBuffer.indexOf('\n')) !== -1) {
      const line = clipboardMonitorBuffer.slice(0, end).trim();
      clipboardMonitorBuffer = clipboardMonitorBuffer.slice(end + 1);
      const delimiter = line.indexOf('|');
      if (delimiter < 0) continue;
      try {
        const text = Buffer.from(line.slice(delimiter + 1), 'base64').toString('utf8');
        clipboardMonitorText = text;
        if (!clipboardMonitorReady) {
          clipboardMonitorReady = true;
          if (text.trim()) latestClipboardText = text;
          lastCopiedText = normalizeClipText(text);
          console.log('[clipboard] monitor ready');
        } else if (text.trim()) {
          processClipboardChange(text).catch(error => console.error(`[clipboard] processing failed: ${error.message}`));
        }
      } catch (error) { console.error(`[clipboard] monitor output invalid: ${error.message}`); }
    }
  });
  proc.stderr.on('data', chunk => console.error(`[clipboard] monitor error: ${String(chunk).trim().slice(0, 500)}`));
  proc.on('error', error => console.error(`[clipboard] monitor launch failed: ${error.message}`));
  proc.on('exit', code => {
    if (clipboardMonitor !== proc) return;
    clipboardMonitor = null;
    clipboardMonitorText = null;
    clipboardMonitorReady = false;
    clipboardMonitorBuffer = '';
    if (!shutdownStarted) {
      console.warn(`[clipboard] monitor exited code=${code}; restarting`);
      clipboardMonitorRestart = setTimeout(startClipboardMonitor, 2000);
    }
  });
}

// Check for screenshots taken on Windows (Snipping tool / Win+Shift+S / PrintScreen)
function broadcastScreenshotToPeers(filePath, fileName, contentHash) {
  for (const peer of deduplicatedPeerList()) {
    try {
      const boundary = '----WebKitFormBoundary' + Math.random().toString(36).substring(2);
      const fileData = fs.readFileSync(filePath);
      
      let pre = `--${boundary}\r\nContent-Disposition: form-data; name="senderName"\r\n\r\n${DEVICE_NAME}\r\n`;
      pre += `--${boundary}\r\nContent-Disposition: form-data; name="contentHash"\r\n\r\n${contentHash || ''}\r\n`;
      pre += `--${boundary}\r\nContent-Disposition: form-data; name="file"; filename="${fileName}"\r\nContent-Type: image/png\r\n\r\n`;
      const post = `\r\n--${boundary}--\r\n`;

      const payload = Buffer.concat([Buffer.from(pre, 'utf8'), fileData, Buffer.from(post, 'utf8')]);
      const req = http.request({
        hostname: peer.address,
        port: peer.port,
        path: '/api/upload-screenshot',
        method: 'POST',
        headers: {
          'Content-Type': `multipart/form-data; boundary=${boundary}`,
          'Content-Length': payload.length,
          'X-ClipShare-Sha256': crypto.createHash('sha256').update(fileData).digest('hex'),
          ...pairing.sign(peer.id, 'POST', '/api/upload-screenshot')
        },
        timeout: 4000
      });
      req.on('error', () => {});
      req.write(payload);
      req.end();
    } catch (e) {}
  }
}

// Watch default Windows screenshot folders (Pictures\Screenshots and OneDrive\Pictures\Screenshots)
const winScreenshotsDir1 = path.join((process.env.NEARBIND_DATA_DIR || os.homedir()), 'Pictures', 'Screenshots');
const winScreenshotsDir2 = path.join((process.env.NEARBIND_DATA_DIR || os.homedir()), 'OneDrive', 'Pictures', 'Screenshots');
let lastSeenWinScreenshot = "";

// Persist broadcast state across restarts to prevent re-sending old screenshots
const SCREENSHOT_STATE_FILE = path.join((process.env.NEARBIND_DATA_DIR || os.homedir()), '.clipshare_ss_state.json');
try {
  if (fs.existsSync(SCREENSHOT_STATE_FILE)) {
    const saved = JSON.parse(fs.readFileSync(SCREENSHOT_STATE_FILE, 'utf8'));
    if (Array.isArray(saved.hashes)) saved.hashes.slice(-100).forEach(h => broadcastedHashes.add(h));
    if (saved.lastSeenPath) lastSeenWinScreenshot = saved.lastSeenPath;
  }
} catch (e) {}
function saveBroadcastState() {
  try {
    fs.writeFileSync(SCREENSHOT_STATE_FILE, JSON.stringify({
      hashes: Array.from(broadcastedHashes).slice(-100),
      lastSeenPath: lastSeenWinScreenshot
    }), 'utf8');
  } catch (e) {}
}

function checkWindowsScreenshots() {
  const dirs = [winScreenshotsDir1, winScreenshotsDir2];
  for (const dir of dirs) {
    try {
      if (fs.existsSync(dir)) {
        const files = fs.readdirSync(dir)
          .map(f => ({ name: f, path: path.join(dir, f), time: fs.statSync(path.join(dir, f)).mtimeMs }))
          .sort((a, b) => b.time - a.time);

        if (files.length > 0) {
          const newest = files[0];
          if (newest.path !== lastSeenWinScreenshot && (Date.now() - newest.time) < 4000) {
            const hash = computeFileHash(newest.path);
            if (hash && broadcastedHashes.has(hash)) {
              lastSeenWinScreenshot = newest.path;
              continue;
            }
            if (isScreenshotBroadcastRecent()) {
              lastSeenWinScreenshot = newest.path;
              continue;
            }
            markScreenshotBroadcastTime();
            lastSeenWinScreenshot = newest.path;
            if (hash) broadcastedHashes.add(hash);
            saveBroadcastState();
            console.log(`📸 Detected new Windows screenshot: ${newest.name}`);
            broadcastScreenshotToPeers(newest.path, newest.name, hash);
          }
        }
      }
    } catch (e) {}
  }
}
setInterval(checkWindowsScreenshots, 1500);

// Detect Win+Shift+S clipboard screenshots safely with robust debounce & hash
let isCheckingClipboard = false;
let lastBroadcastTimestamp = 0;
// Content-based dedup: remember the last clipboard screenshot fingerprint so the
// same persistent clipboard image is not re-broadcast every poll cycle.
let lastClipboardImageFingerprint = "";
const clipSsDir = path.join(os.tmpdir(), 'clipshare_clip_ss');
try { if (!fs.existsSync(clipSsDir)) fs.mkdirSync(clipSsDir, { recursive: true }); } catch (e) {}

function checkClipboardForImage() {
  if (isCheckingClipboard) return;
  const now = Date.now();
  if (now - lastBroadcastTimestamp < 4000) return; // Strict 4s cooldown

  isCheckingClipboard = true;
  const outFile = path.join(clipSsDir, `clip_${now}.png`);

  // Extract dimensions and save if new image
  const ps = `powershell -NoProfile -Command "Add-Type -AssemblyName System.Windows.Forms; $img = [System.Windows.Forms.Clipboard]::GetImage(); if ($img -ne $null) { $w = $img.Width; $h = $img.Height; $img.Save('${outFile.replace(/\\/g, '\\\\')}', [System.Drawing.Imaging.ImageFormat]::Png); Write-Output ('SAVED_' + $w + 'x' + $h) } else { Write-Output 'NONE' }"`;

  exec(ps, { timeout: 3500, windowsHide: true }, (err, stdout) => {
    isCheckingClipboard = false;
    const out = (stdout || '').trim();
    if (out === 'NONE' || !fs.existsSync(outFile)) {
      // No image in clipboard: clear fingerprint so a fresh screenshot can be detected later
      lastClipboardImageFingerprint = "";
      try { fs.unlinkSync(outFile); } catch (e) {}
      return;
    }
    try {
      const stat = fs.statSync(outFile);
      const hash = computeFileHash(outFile);
      if (stat.size > 2000 && hash && hash !== lastClipboardImageFingerprint && !broadcastedHashes.has(hash) && !isScreenshotBroadcastRecent()) {
        lastBroadcastTimestamp = Date.now();
        markScreenshotBroadcastTime();
        lastClipboardImageFingerprint = hash;
        broadcastedHashes.add(hash);
        saveBroadcastState();

        const fileName = `Screenshot_${new Date().toISOString().replace(/[:.]/g, '-')}.png`;
        console.log(`📸 Detected new clipboard screenshot (${stat.size} bytes), broadcasting: ${fileName}`);
        broadcastScreenshotToPeers(outFile, fileName, hash);
      }
    } catch (e) {}
    setTimeout(() => { try { fs.unlinkSync(outFile); } catch (e) {} }, 8000);
  });
}

setInterval(checkClipboardForImage, 2500);

// --- Recent photos captured within the last 5 minutes ---
const RECENT_PHOTO_WINDOW_MS = 5 * 60 * 1000;
const PHOTO_EXTENSIONS = new Set(['.jpg', '.jpeg', '.png', '.gif', '.bmp', '.webp', '.heic', '.heif', '.tiff', '.tif']);
let recentPhotos = [];
const dismissedPhotos = new PhotoDismissals(path.join((process.env.NEARBIND_DATA_DIR || os.homedir()), '.clipshare_photo_dismissals.json'), RECENT_PHOTO_WINDOW_MS);
let recentPhotoIdCounter = 0;

function getPhotoDirectories() {
  const dirs = [];
  const home = (process.env.NEARBIND_DATA_DIR || os.homedir());
  const candidates = [
    path.join(os.tmpdir(), 'clipshare_pending'),
    path.join(home, 'Pictures'),
    path.join(home, 'Pictures', 'Screenshots'),
    path.join(home, 'Pictures', 'Camera Roll'),
    path.join(home, 'Pictures', 'Saved Pictures'),
    path.join(home, 'OneDrive', 'Pictures'),
    path.join(home, 'OneDrive', 'Pictures', 'Screenshots'),
    path.join(home, 'DCIM'),
    path.join(home, 'Downloads')
  ];
  for (const d of candidates) {
    try { if (fs.existsSync(d) && fs.statSync(d).isDirectory()) dirs.push(d); } catch (e) {}
  }
  return dirs;
}

function scanRecentPhotos() {
  const now = Date.now();
  dismissedPhotos.prune(now);
  const cutoff = now - RECENT_PHOTO_WINDOW_MS;
  const found = new Map();
  for (const dir of getPhotoDirectories()) {
    let files;
    try { files = fs.readdirSync(dir); } catch (e) { continue; }
    for (const f of files) {
      const fullPath = path.join(dir, f);
      let stat;
      try { stat = fs.statSync(fullPath); } catch (e) { continue; }
      if (!stat.isFile()) continue;
      const ext = path.extname(f).toLowerCase();
      if (!PHOTO_EXTENSIONS.has(ext)) continue;
      if (stat.mtimeMs < cutoff) continue;
      found.set(fullPath, { path: fullPath, name: f, time: stat.mtimeMs, size: stat.size });
    }
  }
  const existingByPath = new Map(recentPhotos.map(p => [p.path, p]));
  const next = [];
  for (const [p, info] of found) {
    if (dismissedPhotos.has(info, now)) continue;
    const existing = existingByPath.get(p);
    if (existing && existing.time === info.time && existing.size === info.size) {
      next.push(existing);
    } else {
      next.push({ id: String(++recentPhotoIdCounter), path: info.path, name: info.name, time: info.time, size: info.size });
    }
  }
  recentPhotos = next.filter(p => p.time >= cutoff);
}

setInterval(scanRecentPhotos, 3000);
scanRecentPhotos();

app.get('/api/recent-photos', (req, res) => {
  res.json(recentPhotos.map(p => ({ id: p.id, name: p.name, time: p.time, size: p.size })));
});

app.get('/api/recent-photos/:id/preview', (req, res) => {
  const p = recentPhotos.find(x => x.id === req.params.id);
  if (!p || !fs.existsSync(p.path)) return res.status(404).json({ error: 'Not found' });
  res.sendFile(p.path);
});

app.post('/api/recent-photos/:id/save', (req, res) => {
  const p = recentPhotos.find(x => x.id === req.params.id);
  if (!p || !fs.existsSync(p.path)) return res.status(404).json({ error: 'Not found' });
  const destDir = (req.body && req.body.destDir) || path.join((process.env.NEARBIND_DATA_DIR || os.homedir()), 'Downloads');
  try {
    if (!fs.existsSync(destDir)) fs.mkdirSync(destDir, { recursive: true });
    const dest = path.join(destDir, p.name);
    fs.copyFileSync(p.path, dest);
    res.json({ status: 'saved', file: dest });
  } catch (e) {
    res.status(500).json({ error: e.message });
  }
});

app.post('/api/recent-photos/clear', (req, res) => {
  try {
    dismissedPhotos.addAll(recentPhotos);
    recentPhotos = [];
    res.json({ status: 'cleared' });
  } catch (error) { res.status(500).json({ error: error.message }); }
});
function launchNativeAppWindow() {
  const edgePath = 'C:\\Program Files (x86)\\Microsoft\\Edge\\Application\\msedge.exe';
  const appUrl = `http://localhost:${PORT}`;
  
  if (fs.existsSync(edgePath)) {
    const edgeArgs = ['--app=' + appUrl, '--window-size=820,680'];
    const iconPath = path.join(appDir, 'icon.ico');
    if (fs.existsSync(iconPath)) edgeArgs.push('--app-icon=' + iconPath);
    const child = spawn(edgePath, edgeArgs, { detached: false, stdio: 'ignore' });

  } else {
    exec(`start ${appUrl}`);
  }
}

// Persistent PowerShell process for low-latency mouse input (avoids spawning a process per event)
let inputPs = null;
let lastScreenInfo = null;
let screenInfoWaiters = [];
let inputOutputBuffer = '';
function getScreenInfo() {
  return new Promise((resolve, reject) => {
    const waiter = { resolve, reject };
    const timer = setTimeout(() => {
      screenInfoWaiters = screenInfoWaiters.filter(item => item !== waiter);
      if (lastScreenInfo) resolve(lastScreenInfo);
      else reject(new Error('Screen information unavailable'));
    }, 1000);
    waiter.resolve = value => { clearTimeout(timer); resolve(value); };
    waiter.reject = error => { clearTimeout(timer); reject(error); };
    screenInfoWaiters.push(waiter);
    if (screenInfoWaiters.length === 1) sendInputCmd('getscreen');
  });
}
function initInputPs() {
  const { spawn } = require('child_process');
  const initScript = `$ws = New-Object -ComObject WScript.Shell
Add-Type @"
using System;
using System.Runtime.InteropServices;
public struct Pt { public int X; public int Y; }
public class M { [DllImport("user32.dll")] public static extern bool GetCursorPos(out Pt lpPoint); [DllImport("user32.dll")] public static extern bool SetCursorPos(int X, int Y); [DllImport("user32.dll")] public static extern int GetSystemMetrics(int nIndex); [DllImport("user32.dll")] public static extern void mouse_event(uint dwFlags, uint dx, uint dy, int dwData, int dwExtraInfo); }
"@
while ($true) {
  $line = [Console]::ReadLine()
  if ($null -eq $line) { break }
  if ($line -eq 'EXIT') { break }
  $parts = $line -split ' '
  switch ($parts[0]) {
    'move' {
      $p = New-Object Pt
      [M]::GetCursorPos([ref]$p) | Out-Null
      [M]::SetCursorPos($p.X + [int]$parts[1], $p.Y + [int]$parts[2]) | Out-Null
    }
    'setpos' {
      [M]::SetCursorPos([int]$parts[1], [int]$parts[2]) | Out-Null
    }
    'setpos_norm' {
      # Absolute normalized coordinates: $parts[1] = 0..65535, $parts[2] = 0..65535
      # MOUSEEVENTF_VIRTUALDESK maps the entire multi-monitor desktop.
      [M]::mouse_event(0xC001, [uint32]$parts[1], [uint32]$parts[2], 0, 0)
    }
    'getscreen' {
      $p = New-Object Pt
      [M]::GetCursorPos([ref]$p) | Out-Null
      [Console]::WriteLine("SCREEN " + [M]::GetSystemMetrics(76) + " " + [M]::GetSystemMetrics(77) + " " + [M]::GetSystemMetrics(78) + " " + [M]::GetSystemMetrics(79) + " " + $p.X + " " + $p.Y)
    }
    'click' {
      $down = if ($parts[1] -eq 'left') {0x0002} elseif ($parts[1] -eq 'right') {0x0008} else {0x0020}
      $up = if ($parts[1] -eq 'left') {0x0004} elseif ($parts[1] -eq 'right') {0x0010} else {0x0040}
      [M]::mouse_event($down, 0, 0, 0, 0)
      [M]::mouse_event($up, 0, 0, 0, 0)
    }
    'mdown' {
      $down = if ($parts[1] -eq 'left') {0x0002} elseif ($parts[1] -eq 'right') {0x0008} else {0x0020}
      [M]::mouse_event($down, 0, 0, 0, 0)
    }
    'mup' {
      $up = if ($parts[1] -eq 'left') {0x0004} elseif ($parts[1] -eq 'right') {0x0010} else {0x0040}
      [M]::mouse_event($up, 0, 0, 0, 0)
    }
    'scroll' {
      [M]::mouse_event(0x0800, 0, 0, [int]$parts[1], 0)
    }
    'key' {
      $k = $line.Substring(4)
      if ($k -eq '{SPACE}' -or $k -eq 'SPACE') { $k = ' ' }
      try { $ws.SendKeys($k) } catch {}
    }
    'keycombo' {
      $k = $line.Substring(9)
      if ($k -eq '{SPACE}' -or $k -eq 'SPACE') { $k = ' ' }
      try { $ws.SendKeys($k) } catch {}
    }
  }
}
`;
  const scriptPath = path.join(os.tmpdir(), 'clipshare_input.ps1');
  try { fs.writeFileSync(scriptPath, initScript, 'utf8'); } catch (e) {}
  inputPs = spawn('powershell', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', scriptPath], { stdio: ['pipe', 'pipe', 'pipe'], windowsHide: true });
  inputPs.stdout.on('data', (d) => {
    inputOutputBuffer += d.toString('utf8');
    for (const line of inputOutputBuffer.split(/\r?\n/).slice(0, -1)) {
      const info = parseScreenMetrics(line);
      if (!info) continue;
      lastScreenInfo = info;
      for (const waiter of screenInfoWaiters.splice(0)) waiter.resolve(lastScreenInfo);
    }
    inputOutputBuffer = inputOutputBuffer.split(/\r?\n/).at(-1).slice(-200);
  });
  inputPs.on('exit', () => {
    inputPs = null;
    inputOutputBuffer = '';
    for (const waiter of screenInfoWaiters.splice(0)) waiter.reject(new Error('Input service stopped'));
    setTimeout(initInputPs, 1000);
  });
}
function sendInputCmd(cmd) {
  if (!inputPs || !inputPs.stdin.writable) { initInputPs(); }
  try { inputPs.stdin.write(cmd + '\n'); } catch (e) { initInputPs(); }
}
initInputPs();

// Fast UDP listener for low-latency touchpad events
const udpInputServer = dgram.createSocket('udp4');
udpInputServer.on('message', (msg) => {
  try {
    const packet = msg.toString('utf8');
    const text = pairing.verifyUDP(packet);
    if (!text) return;
    const peerId = packet.split('|', 3)[1];
    if (!remoteSessions.request(peerId, discoveredPeers.get(peerId)?.name || peerId).allowed) return;
    remoteSessions.recordInput(peerId, 'UDP');
    sendInputCmd(text);
  } catch (e) {}
});
udpInputServer.on('error', (err) => {
  console.log('UDP server error:', err.message);
  if (err.code === 'EADDRINUSE') handlePortInUse();
});
udpInputServer.bind(PORT, '0.0.0.0', () => {
  console.log(`⚡ UDP Input Server listening on port ${PORT}`);
});

const server = app.listen(PORT, '0.0.0.0', () => {
  console.log(`🚀 NearBind Native Window launched on http://127.0.0.1:${PORT}`);
  if (process.env.NEARBIND_HEADLESS !== '1') { launchNativeAppWindow(); startSystemTray(); if (NOTCH_ON_STARTUP) ensureNotchReady().then(()=>{notchActive=true;}).catch(console.error); }
  startBonjourDiscovery();
  if (process.env.NEARBIND_HEADLESS !== '1') startClipboardMonitor();
  console.log('[discovery] manager initialized; mDNS active, subnet fallback every 300s');
  scanLocalSubnet();
  setInterval(() => scanLocalSubnet(), SUBNET_SCAN_INTERVAL);
  let networkSignature = JSON.stringify(os.networkInterfaces());
  setInterval(() => {
    const current = JSON.stringify(os.networkInterfaces());
    if (current !== networkSignature) {
      networkSignature = current;
      console.log('[discovery] network interfaces changed; scheduling refresh');
      lastSubnetScan = 0;
      if (scanInProgress) {
        rescanAfterCurrent = true;
        discoveryGeneration++;
        for (const request of activeDiscoveryRequests) request.destroy();
      }
      else scanLocalSubnet();
    }
  }, 10000);
  const knownPeerFailures = new Map();
  setInterval(async () => {
    if (discoveryStopped) return;
    if (pairing.role === 'member') {
      refreshGroupMembersFromAdmin().catch(() => {});
    }
    // Reconnect paired devices even after transient probe failures removed
    // them from the visible discovery list.
    await Promise.all([...pairing.peers.values()].map(peer => {
      if (!peer.host || !peer.port || discoveredPeers.has(peer.id)) return Promise.resolve();
      return probeHost(peer.host, peer.port, 1);
    }));
    for (const peer of Array.from(discoveredPeers.values())) {
      if (scanInProgress || discoveryStopped) break;
      const ok = await probeHost(peer.address, peer.port);
      if (ok) knownPeerFailures.delete(peer.id);
      else {
        const failures = (knownPeerFailures.get(peer.id) || 0) + 1;
        knownPeerFailures.set(peer.id, failures);
        if (failures >= 3) {
          discoveredPeers.delete(peer.id);
          knownPeerFailures.delete(peer.id);
          console.log(`[discovery] device offline id=${peer.id}`);
        }
      }
    }
  }, 10000);
});
server.requestTimeout = 0;
server.timeout = 0;

function getLocalIPv4() {
  const interfaces = os.networkInterfaces();
  for (const name of Object.keys(interfaces)) {
    if (/^(vEthernet|vgate|VMware|VirtualBox|Loopback|Docker|WSL|Tailscale|WireGuard)/i.test(name)) continue;
    for (const net of interfaces[name]) {
      if ((net.family === 'IPv4' || net.family === 4) && !net.internal && !String(net.address).startsWith('169.254.')) return net.address;
    }
  }
  return null;
}

function startBonjourDiscovery() {
  if (process.env.NEARBIND_HEADLESS === '1') return;
  // Never advertise an instance that failed to bind the real HTTP endpoint.
  try {
    const publishedService = bonjour.publish({
      name: DEVICE_NAME + ' ' + Math.random().toString(36).substring(2, 6),
      type: 'clipshare',
      protocol: 'tcp',
      port: PORT,
      txt: { id: DEVICE_ID, name: DEVICE_NAME, os: OS_TYPE, port: String(PORT), v: '1' }
    });
    publishedService.on('error', (err) => console.log('Bonjour publish note:', err.message));
  } catch (e) { console.log('Bonjour publish unavailable:', e.message); }

  try {
    const browser = bonjour.find({ type: 'clipshare', protocol: 'tcp' }, (service) => {
      if (!service.addresses || !service.addresses.length) return;
      const ipv4 = service.addresses.find(a => a && a.includes('.') && !a.startsWith('127.')) || service.addresses[0];
      const svcPort = Number(service.port) || (service.txt && Number(service.txt.port)) || PORT;
      if (ipv4 === getLocalIPv4() && svcPort === PORT) return;
      probeHost(ipv4, svcPort, 0);
    });
    setInterval(() => {
      try { if (browser && typeof browser.update === 'function') browser.update(); } catch (e) {}
    }, 15000);
  } catch (e) { console.log('Bonjour discovery unavailable:', e.message); }
}

let startupFailureShown = false;
let portConflictHandling = false;
function reportStartupFailure(message) {
  if (startupFailureShown) return;
  startupFailureShown = true;
  const safeMessage = String(message).replace(/'/g, "''");
  execFile('powershell', ['-NoProfile', '-STA', '-Command', `Add-Type -AssemblyName System.Windows.Forms; [System.Windows.Forms.MessageBox]::Show('${safeMessage}', 'NearBind', 'OK', 'Error') | Out-Null`], { windowsHide: true }, () => {});
  setTimeout(() => shutdownClipShare(), 200);
}

function handlePortInUse() {
  if (portConflictHandling) return;
  portConflictHandling = true;
  // If the occupied port belongs to ClipShare, reuse its window. Never kill
  // the process on this port: it may belong to another application.
  const req = http.get({ hostname: '127.0.0.1', port: PORT, path: '/api/ping', timeout: 1200 }, (res) => {
    let body = '';
    res.on('data', chunk => body += chunk);
    res.on('end', () => {
      let isClipShare = false;
      try { const ping = JSON.parse(body); isClipShare = res.statusCode === 200 && ping.status === 'ok' && Number(ping.port) === PORT && ping.buildId === BUILD_ID; } catch (e) {}
      if (isClipShare && !NOTCH_ON_STARTUP) launchNativeAppWindow();
      else reportStartupFailure('Another Nearbind build or application is using port 52520. Quit the running app completely, then start Nearbind Phase 2 version 2.0.3 again.');
      setTimeout(() => shutdownClipShare(), 200);
    });
  });
  req.on('error', () => reportStartupFailure('Another Nearbind build or application is using port 52520. Quit the running app completely, then start Nearbind Phase 2 version 2.0.3 again.'));
  req.on('timeout', () => req.destroy());
}

server.on('error', (err) => {
  if (err.code === 'EADDRINUSE') return handlePortInUse();
  reportStartupFailure(`Nearbind could not start its network service: ${err.message}`);
});
