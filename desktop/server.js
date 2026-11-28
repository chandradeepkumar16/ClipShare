const express = require('express');
const screenshotDesktop = require('screenshot-desktop');
const os = require('os');
const fs = require('fs');
const path = require('path');
const { exec, execFile, spawn } = require('child_process');
// Clipboard helpers (avoids pkg C:\snapshot\...\clipboard_x86_64.exe ENOENT)
function readClipboard() {
  return new Promise((resolve) => {
    execFile('powershell', ['-NoProfile', '-Command', 'Get-Clipboard -Raw'], { timeout: 2500, windowsHide: true }, (err, stdout) => {
      resolve(err ? '' : (stdout || '').replace(/\r\n$/, ''));
    });
  });
}
function writeClipboard(text) {
  return new Promise((resolve, reject) => {
    const p = spawn('powershell', ['-NoProfile', '-Command', '$input | Set-Clipboard'], { windowsHide: true });
    p.on('error', reject);
    p.on('close', (code) => (code === 0 ? resolve() : reject(new Error('Set-Clipboard failed'))));
    p.stdin.write(String(text));
    p.stdin.end();
  });
}
const http = require('http');
const dgram = require('dgram');
const crypto = require('crypto');

// Automatically hide the terminal / cmd window in production EXE mode so only the clean app UI runs
if (process.platform === 'win32') {
  exec('powershell -NoProfile -ExecutionPolicy Bypass -Command "Add-Type @\'\nusing System;\nusing System.Runtime.InteropServices;\npublic class WinCon { [DllImport(\\\"kernel32.dll\\\")] public static extern IntPtr GetConsoleWindow(); [DllImport(\\\"user32.dll\\\")] public static extern bool ShowWindow(IntPtr h, int n); }\n\'@; [WinCon]::ShowWindow([WinCon]::GetConsoleWindow(), 0)"', { windowsHide: true }, () => {});
}

const PORT = 52520;

// Persistent Device ID
const CONFIG_PATH = path.join(os.homedir(), '.clipshare_id');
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

// Deduplicate strictly by IP Address to prevent ghost devices
const discoveredPeers = new Map();
let lastCopiedText = "";

// Content-hash dedup: prevents broadcasting the same screenshot twice
function computeFileHash(filePath) {
  try {
    return crypto.createHash('sha256').update(fs.readFileSync(filePath)).digest('hex').slice(0, 16);
  } catch (e) { return ''; }
}
const broadcastedHashes = new Set();

const app = express();

// In-memory terminal activity ring buffer for in-app Logcat / Activity Console
const activityLogs = [];
const MAX_ACTIVITY_LOGS = 300;
function logActivity(text, level = 'info') {
  const time = new Date().toLocaleTimeString('en-GB', { hour12: false });
  const entry = { id: Date.now() + Math.random(), time, text, level };
  activityLogs.push(entry);
  if (activityLogs.length > MAX_ACTIVITY_LOGS) activityLogs.shift();
}

const origLog = console.log;
const origError = console.error;
const origWarn = console.warn;
console.log = function(...args) {
  try {
    const msg = args.map(a => typeof a === 'object' ? JSON.stringify(a) : String(a)).join(' ');
    logActivity(msg, 'info');
  } catch (e) {}
  origLog.apply(console, args);
};
console.error = function(...args) {
  try {
    const msg = args.map(a => typeof a === 'object' ? JSON.stringify(a) : String(a)).join(' ');
    logActivity(msg, 'error');
  } catch (e) {}
  origError.apply(console, args);
};
console.warn = function(...args) {
  try {
    const msg = args.map(a => typeof a === 'object' ? JSON.stringify(a) : String(a)).join(' ');
    logActivity(msg, 'warn');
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
app.use(express.json({ limit: '10mb' }));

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
const UI_HTML = fs.readFileSync(path.join(appDir, 'public', 'index.html'), 'utf8');

// --- Native Windows toast (borderless WPF window, bottom-right) ---
const TOAST_SCRIPT = path.join(appDir, 'toast.ps1');
let currentToast = null;

function showNativeToast(opts) {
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
  res.set('Cache-Control', 'no-store, no-cache, must-revalidate, private');
  res.set('Pragma', 'no-cache');
  res.set('Expires', '0');
  res.type('html').send(UI_HTML);
});

app.get('/icon.png', (req, res) => {
  const iconPath = path.join(appDir, 'public', 'icon.png');
  if (fs.existsSync(iconPath)) {
    res.sendFile(iconPath);
  } else {
    res.status(404).end();
  }
});

function getAllSubnetPrefixes() {
  const prefixes = new Set();
  const interfaces = os.networkInterfaces();
  for (const name of Object.keys(interfaces)) {
    for (const net of interfaces[name]) {
      if (net.family === 'IPv4' && !net.internal) {
        const parts = net.address.split('.');
        if (parts.length === 4) {
          prefixes.add(`${parts[0]}.${parts[1]}.${parts[2]}`);
        }
      }
    }
  }
  return Array.from(prefixes);
}

const CANDIDATE_PORTS = [52520, 52521, 52522];

function removePeerByEndpoint(ip, port) {
  for (const [key, peer] of discoveredPeers.entries()) {
    if (peer.address === ip && peer.port === port) {
      discoveredPeers.delete(key);
    }
  }
}

function probeHost(ip, port = 52520, retries = 1) {
  const attempt = (n) => {
    const req = http.get({
      hostname: ip,
      port: port,
      path: '/api/ping',
      timeout: 1500
    }, (res) => {
      if (res.statusCode === 200) {
        let data = '';
        res.on('data', chunk => data += chunk);
        res.on('end', () => {
          try {
            const info = JSON.parse(data);
            if (info.id && info.id !== DEVICE_ID) {
              const peerPort = Number(info.port) || port;
              discoveredPeers.set(info.id, {
                id: info.id,
                name: info.name || `Device (${ip})`,
                os: info.os || 'unknown',
                address: ip,
                port: peerPort
              });
            }
          } catch (e) {}
        });
      }
    });
    req.on('error', () => {
      if (n > 0) { attempt(n - 1); return; }
      removePeerByEndpoint(ip, port);
    });
    req.on('timeout', () => {
      req.destroy();
      if (n > 0) { attempt(n - 1); return; }
      removePeerByEndpoint(ip, port);
    });
  };
  attempt(retries);
}

let scanInProgress = false;
function scanLocalSubnet() {
  if (scanInProgress) return;
  scanInProgress = true;
  const prefixes = getAllSubnetPrefixes();
  const targets = [];
  for (const prefix of prefixes) {
    for (const port of CANDIDATE_PORTS) {
      for (let i = 1; i <= 254; i++) {
        targets.push([`${prefix}.${i}`, port]);
      }
    }
  }
  const chunkSize = 48;
  let offset = 0;
  function nextChunk() {
    const end = Math.min(offset + chunkSize, targets.length);
    for (let k = offset; k < end; k++) {
      probeHost(targets[k][0], targets[k][1]);
    }
    offset = end;
    if (offset < targets.length) {
      setTimeout(nextChunk, 90);
    } else {
      scanInProgress = false;
    }
  }
  nextChunk();
}

// Initial and recurring sweep
scanLocalSubnet();
setInterval(scanLocalSubnet, 6000);

// --- REST Endpoints ---
app.get('/api/ping', (req, res) => {
  res.json({
    status: 'ok',
    id: DEVICE_ID,
    name: DEVICE_NAME,
    os: OS_TYPE,
    port: PORT,
    version: 1
  });
});

app.get('/api/devices', (req, res) => {
  res.json(Array.from(discoveredPeers.values()));
});

// Proxy ring request to target device (bypasses browser CORS / fetch restrictions)
app.post('/api/ring-device', (req, res) => {
  const { address, targetIp, port } = req.body || {};
  const targetAddress = address || targetIp;
  if (!targetAddress) return res.status(400).json({ error: 'Missing address' });
  const targetPort = port || 52520;
  const postData = '';
  const clientReq = http.request({
    hostname: targetAddress,
    port: targetPort,
    path: '/api/ring',
    method: 'POST',
    timeout: 3000,
    headers: { 'Content-Length': 0 }
  }, (clientRes) => {
    let data = '';
    clientRes.on('data', chunk => data += chunk);
    clientRes.on('end', () => res.json({ status: 'ok', deviceResponse: data }));
  });
  clientReq.on('error', (e) => res.status(500).json({ status: 'failed', error: e.message }));
  clientReq.on('timeout', () => { clientReq.destroy(); res.status(504).json({ status: 'failed', error: 'timeout' }); });
  clientReq.end();
});

// Real-time screen capture for phone remote view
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
  if (!lastScreenJpeg || (Date.now() - lastCaptureTime > 600)) {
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

app.get('/api/screen-info', (req, res) => {
  sendInputCmd('getcursor');
  res.json({ width: 2880, height: 1800, cursorX: latestCursorX, cursorY: latestCursorY });
});

// Remote input: move/click/scroll the PC mouse cursor (low-latency via persistent PS process)
app.post('/api/input', (req, res) => {
  const { type, dx, dy, button } = req.body || {};
  if (type === 'move') {
    sendInputCmd('move ' + (dx || 0) + ' ' + (dy || 0));
  } else if (type === 'click') {
    sendInputCmd('click ' + (button || 'left'));
  } else if (type === 'mousedown') {
    sendInputCmd('mdown ' + (button || 'left'));
  } else if (type === 'mouseup') {
    sendInputCmd('mup ' + (button || 'left'));
  } else if (type === 'scroll') {
    sendInputCmd('scroll ' + ((dy || 0) * 120));
  } else if (type === 'setpos') {
    sendInputCmd('setpos ' + Math.round(req.body.x || 0) + ' ' + Math.round(req.body.y || 0));
  } else if (type === 'key') {
    sendInputCmd('key ' + (req.body.key || ''));
  }
  res.json({ status: 'ok' });
});

app.get('/api/pc-clipboard', async (req, res) => {
  try {
    const text = await readClipboard();
    res.json({ text });
  } catch (e) {
    res.json({ text: '' });
  }
});

app.post('/api/send-direct', async (req, res) => {
  const { address, port, text } = req.body;
  if (!address || !text) return res.status(400).json({ error: 'Missing parameters' });
  const success = await sendToSinglePeer({ address, port: port || 52520, name: address }, text);
  res.json({ success });
});

app.post('/api/send-all', async (req, res) => {
  const { text } = req.body;
  if (!text) return res.status(400).json({ error: 'Empty text' });
  let sent = 0;
  for (const peer of discoveredPeers.values()) {
    if (await sendToSinglePeer(peer, text)) sent++;
  }
  res.json({ sent });
});

const multer = require('multer');
const downloadsDir = path.join(os.homedir(), 'Downloads');
const tempDir = path.join(os.tmpdir(), 'clipshare_pending');
try { if (!fs.existsSync(tempDir)) fs.mkdirSync(tempDir, { recursive: true }); } catch (e) {}

const storage = multer.diskStorage({
  destination: (req, file, cb) => cb(null, downloadsDir),
  filename: (req, file, cb) => cb(null, file.originalname)
});
const upload = multer({ storage });

const pendingStorage = multer.diskStorage({
  destination: (req, file, cb) => cb(null, tempDir),
  filename: (req, file, cb) => cb(null, `${Date.now()}_${file.originalname}`)
});
const uploadScreenshot = multer({ storage: pendingStorage });

let pendingScreenshots = [];

// Received clipboard text history (from other devices)
let receivedClipboardHistory = [];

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

const completedTransfers = new Map();

function checkDuplicateUploadTransfer(req, res, next) {
  const transferId = String(req.headers['x-clipshare-transfer-id'] || '').trim();
  if (transferId) {
    const existing = completedTransfers.get(transferId);
    if (existing) {
      console.log(`🔁 Duplicate transfer ignored (transferId=${transferId})`);
      return res.json({ status: 'saved', file: existing.file || '', duplicate: true });
    }
  }
  next();
}

app.post('/api/upload', checkDuplicateUploadTransfer, upload.single('file'), (req, res) => {
  const transferId = String(req.headers['x-clipshare-transfer-id'] || (req.body && req.body.transferId) || '').trim();
  if (req.file) {
    if (transferId) {
      completedTransfers.set(transferId, { file: req.file.originalname, time: Date.now() });
      if (completedTransfers.size > 500) {
        const firstKey = completedTransfers.keys().next().value;
        completedTransfers.delete(firstKey);
      }
    }
    console.log(`📥 Received file: "${req.file.originalname}" saved to ${downloadsDir}`);
    const ext = path.extname(req.file.originalname || '').toLowerCase();
    if (PHOTO_EXTENSIONS.has(ext)) {
      // Register received image immediately so the Photos tab reflects it
      try {
        const stat = fs.statSync(req.file.path);
        const entry = { id: String(++recentPhotoIdCounter), path: req.file.path, name: req.file.originalname, time: stat.mtimeMs, size: stat.size };
        // avoid duplicates by path
        if (!recentPhotos.some(p => p.path === req.file.path)) {
          recentPhotos.unshift(entry);
        }
      } catch (e) {}
      showNativeToast({
        label: 'IMAGE RECEIVED',
        title: 'ClipShare',
        body: `Received image "${req.file.originalname}" from phone. Saved to Downloads.`,
        glyph: 'E722',
        width: 420,
        height: 96,
        duration: 5000
      });
    }
    return res.json({ status: 'saved', file: req.file.originalname });
  }
  res.status(400).json({ status: 'failed' });
});

// Endpoint for screenshot notifications
app.post('/api/upload-screenshot', uploadScreenshot.single('file'), (req, res) => {
  if (req.file) {
    const id = Date.now().toString();
    const item = {
      id,
      originalName: req.file.originalname,
      tempPath: req.file.path,
      senderName: req.body.senderName || 'Android Phone',
      time: Date.now()
    };
    pendingScreenshots.push(item);
    console.log(`📸 Received pending screenshot from ${item.senderName}: "${item.originalName}"`);
    
    // Native Windows toast prompt (borderless, transparent, bottom-right)
    showNativeToast({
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
  res.json(receivedClipboardHistory);
});

app.post('/api/scan', (req, res) => {
  scanLocalSubnet();
  res.json({ status: 'scanning' });
});

// Endpoint to send a local file/image/pdf from PC to connected devices (broadcasts to all if no address specified)
app.post('/api/send-file-to-device', (req, res) => {
  let filePath = '';
  let targetAddress = '';
  let targetPort = PORT;

  if (req.is('application/json')) {
    filePath = req.body && req.body.filePath;
    targetAddress = req.body && req.body.address;
    if (req.body && req.body.port) targetPort = parseInt(req.body.port, 10);
  } else {
    return upload.single('file')(req, res, () => {
      if (!req.file) return res.status(400).json({ error: 'No file' });
      dispatchFile(req.file.path, req.file.originalname, req.body.address, req.body.port, res, true);
    });
  }

  if (!filePath || !fs.existsSync(filePath)) {
    return res.status(400).json({ error: 'File path does not exist on PC' });
  }

  dispatchFile(filePath, path.basename(filePath), targetAddress, targetPort, res, false);
});

function dispatchFile(absPath, originalName, targetAddress, targetPort, res, shouldDelete) {
  const peers = Array.from(discoveredPeers.values());
  let targets = [];

  if (targetAddress && !targetAddress.includes('mscorlib') && !targetAddress.includes('Address(')) {
    targets.push({ address: targetAddress, port: targetPort || PORT });
  } else if (peers.length > 0) {
    const seenIds = new Set();
    targets = peers
      .filter(p => p.id !== DEVICE_ID && !seenIds.has(p.id) && seenIds.add(p.id))
      .map(p => ({ address: p.address, port: p.port || PORT }));
  } else {
    if (shouldDelete) try { fs.unlinkSync(absPath); } catch (e) {}
    return res.status(400).json({ error: 'No connected devices found on Wi-Fi' });
  }

  try {
    const boundary = '----WebKitFormBoundary' + Math.random().toString(36).substring(2);
    const fileData = fs.readFileSync(absPath);
    const header = Buffer.from(
      `--${boundary}\r\n` +
      `Content-Disposition: form-data; name="file"; filename="${originalName}"\r\n` +
      `Content-Type: application/octet-stream\r\n\r\n`
    );
    const footer = Buffer.from(`\r\n--${boundary}--\r\n`);
    const body = Buffer.concat([header, fileData, footer]);

    let completed = 0;
    let responded = false;
    const finish = () => {
      if (responded) return;
      responded = true;
      if (shouldDelete) try { fs.unlinkSync(absPath); } catch (e) {}
      res.json({ status: 'ok', file: originalName, targetCount: targets.length });
    };
    targets.forEach(t => {
      const transferId = crypto.randomUUID ? crypto.randomUUID() : `${Date.now()}-${Math.random().toString(36).slice(2)}`;
      console.log(`📤 Dispatching "${originalName}" to ${t.address}:${t.port} (transferId=${transferId})`);
      const request = http.request({
        hostname: t.address,
        port: t.port,
        path: '/api/upload',
        method: 'POST',
        headers: {
          'Content-Type': `multipart/form-data; boundary=${boundary}`,
          'Content-Length': body.length,
          'X-ClipShare-Transfer-Id': transferId
        },
        timeout: 15000
      }, (response) => {
        response.resume(); // consume response to free socket
        console.log(`✅ Sent "${originalName}" to ${t.address} (HTTP ${response.statusCode})`);
        completed++;
        if (completed === targets.length) finish();
      });

      request.on('error', (err) => {
        console.error(`❌ Failed sending "${originalName}" to ${t.address}: ${err.message}`);
        completed++;
        if (completed === targets.length) finish();
      });

      request.on('timeout', () => {
        console.error(`⏱ Timeout sending "${originalName}" to ${t.address}`);
        request.destroy();
      });

      request.write(body);
      request.end();
    });
  } catch (err) {
    if (shouldDelete) try { fs.unlinkSync(absPath); } catch (e) {}
    res.status(500).json({ error: err.message });
  }
}

// --- Dynamic Island Media Controller Endpoints ---
const MEDIA_PS_SCRIPT = path.join(appDir, 'media_control.ps1');
let cachedMediaState = { hasMedia: false, playing: false, status: 'Idle', title: '', artist: '', app: '', updated: 0 };
let mediaPollingActive = false;

function queryMediaState(action = 'status', value = -1) {
  return new Promise((resolve) => {
    if (!fs.existsSync(MEDIA_PS_SCRIPT)) return resolve(cachedMediaState);
    const valArg = value >= 0 ? ` -Value ${value}` : '';
    exec(`powershell -NoProfile -ExecutionPolicy Bypass -File "${MEDIA_PS_SCRIPT}" -Action ${action}${valArg}`, { timeout: 3500, windowsHide: true }, (err, stdout) => {
      if (!err && stdout && stdout.trim()) {
        try {
          const parsed = JSON.parse(stdout.trim());
          cachedMediaState = { ...parsed, updated: Date.now() };
          return resolve(cachedMediaState);
        } catch (e) {}
      }
      resolve(cachedMediaState);
    });
  });
}

// Background auto-poller every 2.5s so client queries are instantaneous
setInterval(() => {
  if (Date.now() - cachedMediaState.updated > 2000) {
    queryMediaState('status');
  }
}, 2500);

app.get('/api/media', async (req, res) => {
  if (Date.now() - cachedMediaState.updated > 1500) {
    const fresh = await queryMediaState('status');
    return res.json(fresh);
  }
  res.json(cachedMediaState);
});

app.post('/api/media/control', async (req, res) => {
  const action = req.body && req.body.action; // 'playpause' | 'next' | 'prev' | 'setvol'
  const value = req.body && typeof req.body.value === 'number' ? req.body.value : -1;
  if (['playpause', 'next', 'prev', 'setvol'].includes(action)) {
    const updated = await queryMediaState(action, value);
    return res.json({ status: 'ok', media: updated });
  }
  res.status(400).json({ error: 'invalid action' });
});

// Minimize main window into a topmost notch overlay
// Track current window mode for periodic topmost re-assertion
let windowMode = 'normal';

// Track main Edge window PID (set at launch) for reliable minimize/restore
let mainWindowPid = null;
// Saved window handle (as hex string) before SW_HIDE so restore can find it
let savedWindowHandle = null;

// Track notch overlay process
let notchProcess = null;
let notchActive = false;
let notchMode = 'compact';

function minimizeMainWindow() {
  const script = `Add-Type -AssemblyName System.Windows.Forms
Add-Type @"
using System;
using System.Runtime.InteropServices;
public class W { [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int n); }
"@
$all = Get-Process msedge -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne 0 }
$found = $null
foreach ($p in $all) {
  if ($p.MainWindowTitle -match 'ClipShare') {
    $found = $p.MainWindowHandle
    [W]::ShowWindow($p.MainWindowHandle, 0) | Out-Null # SW_HIDE = 0
  }
}
if ($found) { Write-Output $found.ToInt64() }
`;
  const tmpPath = path.join(os.tmpdir(), 'clipshare_minimize_main.ps1');
  try { fs.writeFileSync(tmpPath, script, 'utf8'); } catch (e) {}
  exec('powershell -NoProfile -ExecutionPolicy Bypass -File "' + tmpPath + '"', { timeout: 4000, windowsHide: true }, (err, stdout) => {
    if (stdout && stdout.trim()) {
      savedWindowHandle = stdout.trim();
    }
  });
}

function restoreMainWindow() {
  const handleVal = savedWindowHandle || '0';
  const script = `Add-Type -AssemblyName System.Windows.Forms
Add-Type @"
using System;
using System.Runtime.InteropServices;
public class W {
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int n);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
}
"@
$hh = [IntPtr]${handleVal}
if ($hh -ne [IntPtr]::Zero) {
  [W]::ShowWindow($hh, 9) | Out-Null
  [W]::SetForegroundWindow($hh) | Out-Null
} else {
  $all = Get-Process msedge -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne 0 }
  foreach ($p in $all) {
    if ($p.MainWindowTitle -match 'ClipShare') {
      [W]::ShowWindow($p.MainWindowHandle, 9) | Out-Null
      [W]::SetForegroundWindow($p.MainWindowHandle) | Out-Null
    }
  }
}
`;
  const tmpPath = path.join(os.tmpdir(), 'clipshare_restore_main.ps1');
  try { fs.writeFileSync(tmpPath, script, 'utf8'); } catch (e) {}
  exec('powershell -NoProfile -ExecutionPolicy Bypass -File "' + tmpPath + '"', { timeout: 4000, windowsHide: true }, () => {
    savedWindowHandle = null;
  });
}

function spawnNotchWindow(compact) {
  if (notchProcess && !notchProcess.killed) return notchProcess;
  const userDataDir = path.join(os.tmpdir(), 'clipshare_notch_profile');
  try { if (!fs.existsSync(userDataDir)) fs.mkdirSync(userDataDir, { recursive: true }); } catch (e) {}
  const url = 'http://127.0.0.1:' + PORT + '/?notch=1';
  const w = compact ? 200 : 440;
  const h = compact ? 44 : 560;
  const edgePath = 'C:\\Program Files (x86)\\Microsoft\\Edge\\Application\\msedge.exe';
  const altEdge = 'C:\\Program Files\\Microsoft\\Edge\\Application\\msedge.exe';
  const exe = fs.existsSync(edgePath) ? edgePath : (fs.existsSync(altEdge) ? altEdge : 'msedge');
  const args = ['--app=' + url, '--user-data-dir=' + userDataDir, '--window-size=' + w + ',' + h, '--window-position=9999,6'];
  const child = spawn(exe, args, { detached: false, stdio: 'ignore', windowsHide: false });
  notchProcess = child;
  setTimeout(() => {
    const script = "Add-Type -AssemblyName System.Windows.Forms\nAdd-Type @\"\nusing System;\nusing System.Runtime.InteropServices;\npublic class W { [DllImport(\"user32.dll\")] public static extern bool SetWindowPos(IntPtr h, IntPtr a, int x, int y, int cx, int cy, uint f); [DllImport(\"user32.dll\")] public static extern int SetWindowLong(IntPtr h, int n, int v); [DllImport(\"user32.dll\")] public static extern int GetWindowLong(IntPtr h, int n); }\n\"@\n$all = Get-Process msedge | Where-Object { $_.MainWindowHandle -ne 0 } | Sort-Object StartTime -Descending\n$target = $all | Select-Object -First 1\nif ($target) {\n  $hh = $target.MainWindowHandle\n  [W]::SetWindowLong($hh, -16, ([W]::GetWindowLong($hh, -16) -band -bnot 0x00CF0000)) | Out-Null\n  [W]::SetWindowPos($hh, [IntPtr]-1, ([System.Windows.Forms.Screen]::PrimaryScreen.Bounds.Width - " + w + ")/2, 6, " + w + ", " + h + ", 0x0050) | Out-Null\n}\n";
    const tmpPath = path.join(os.tmpdir(), 'clipshare_notch_style.ps1');
    try { fs.writeFileSync(tmpPath, script, 'utf8'); } catch (e) {}
    exec('powershell -NoProfile -ExecutionPolicy Bypass -File "' + tmpPath + '"', { timeout: 4000, windowsHide: true }, () => {});
  }, 2500);
  return child;
}

function applyWindowStyle(mode, w, h) {
  // mode: 'notch-compact' | 'notch-expanded' | 'normal'
  const isCompact = (mode === 'notch-compact');
  const isExpanded = (mode === 'notch-expanded');
  const isNotch = isCompact || isExpanded;

  const script = `
Add-Type -AssemblyName System.Windows.Forms
$code = @'
using System;
using System.Runtime.InteropServices;
public class WinUtil {
  [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr a, int x, int y, int cx, int cy, uint f);
  [DllImport("user32.dll")] public static extern int SetWindowLong(IntPtr h, int n, int v);
  [DllImport("user32.dll")] public static extern int GetWindowLong(IntPtr h, int n);
  [DllImport("user32.dll")] public static extern bool SetWindowRgn(IntPtr h, IntPtr rgn, bool redraw);
  [DllImport("gdi32.dll")] public static extern IntPtr CreateRoundRectRgn(int x1, int y1, int x2, int y2, int cx, int cy);
}
'@
if (-not ([System.Management.Automation.PSTypeName]'WinUtil').Type) {
  Add-Type -TypeDefinition $code
}

$all = Get-Process msedge -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne 0 } | Sort-Object StartTime -Descending
$target = $all | Select-Object -First 1
if ($target) {
  $hh = $target.MainWindowHandle
  $sw = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds.Width
  $sh = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds.Height

  if (${isNotch}) {
    # Strip standard window caption, title bar, minimize/maximize/close buttons and borders
    $cur = [WinUtil]::GetWindowLong($hh, -16)
    [WinUtil]::SetWindowLong($hh, -16, ($cur -band -bnot 0x00CF0000)) | Out-Null
    
    # Enable WS_EX_TOPMOST (0x00000008) so the notch permanently floats over Chrome, games, VS Code, and any other window
    $exCur = [WinUtil]::GetWindowLong($hh, -20)
    [WinUtil]::SetWindowLong($hh, -20, ($exCur -bor 0x00000008)) | Out-Null

    $width = ${w}
    $height = ${h}
    $x = [int](($sw - $width) / 2)
    $y = 0
    # Topmost (HWND_TOPMOST = -1), SWP_FRAMECHANGED | SWP_SHOWWINDOW = 0x0060
    [WinUtil]::SetWindowPos($hh, [IntPtr]-1, $x, $y, $width, $height, 0x0060) | Out-Null
    # Clip window into rounded notch region to remove any square artifact
    $rgn = [WinUtil]::CreateRoundRectRgn(0, 0, $width, $height, 32, 32)
    [WinUtil]::SetWindowRgn($hh, $rgn, $true) | Out-Null
  } else {
    # Restore normal window styles and remove clipping region
    $cur = [WinUtil]::GetWindowLong($hh, -16)
    [WinUtil]::SetWindowLong($hh, -16, ($cur -bor 0x00CF0000)) | Out-Null
    $exCur = [WinUtil]::GetWindowLong($hh, -20)
    [WinUtil]::SetWindowLong($hh, -20, ($exCur -band -bnot 0x00000008)) | Out-Null
    [WinUtil]::SetWindowRgn($hh, [IntPtr]0, $true) | Out-Null
    $width = 820
    $height = 680
    $x = [int](($sw - $width) / 2)
    $y = [int](($sh - $height) / 2)
    [WinUtil]::SetWindowPos($hh, [IntPtr]-2, $x, $y, $width, $height, 0x0060) | Out-Null
  }
}
`;
  const tmpPath = path.join(os.tmpdir(), 'clipshare_win_style.ps1');
  try { fs.writeFileSync(tmpPath, script, 'utf8'); } catch (e) {}
  exec('powershell -NoProfile -ExecutionPolicy Bypass -File "' + tmpPath + '"', { timeout: 4000, windowsHide: true }, () => {});
}

let notchProc = null;

app.post('/api/window/minimize', (req, res) => {
  minimizeMainWindow();
  notchActive = true;
  
  if (notchProc) {
    try { notchProc.kill(); } catch (e) {}
    notchProc = null;
  }

  const notchScript = path.join(appDir, 'notch.ps1');
  if (fs.existsSync(notchScript)) {
    notchProc = spawn('powershell', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', notchScript], {
      detached: false,
      stdio: 'ignore',
      windowsHide: true
    });
  }
  res.json({ status: 'notch' });
});

app.post('/api/window/restore', (req, res) => {
  notchActive = false;
  if (notchProc) {
    try { notchProc.kill(); } catch (e) {}
    notchProc = null;
  }
  restoreMainWindow();
  res.json({ status: 'restored' });
});

app.post('/api/app/quit', (req, res) => {
  res.json({ status: 'quitting' });
  if (notchProc) {
    try { notchProc.kill(); } catch (e) {}
  }
  setTimeout(() => {
    process.exit(0);
  }, 250);
});



// Serve a pending screenshot image for the expanded history view
app.get('/api/pending-screenshot/:id', (req, res) => {
  const item = pendingScreenshots.find(p => p.id === req.params.id);
  if (!item || !fs.existsSync(item.tempPath)) return res.status(404).json({ error: 'Not found' });
  res.sendFile(item.tempPath);
});

app.post('/api/pending-screenshots/resolve', (req, res) => {
  const { id, accept } = req.body;
  const index = pendingScreenshots.findIndex(p => p.id === id);
  if (index === -1) return res.status(404).json({ error: 'Not found' });

  const item = pendingScreenshots[index];
  pendingScreenshots.splice(index, 1);

  if (accept) {
    const finalPath = path.join(downloadsDir, item.originalName);
    try {
      fs.copyFileSync(item.tempPath, finalPath);
      fs.unlinkSync(item.tempPath);
      console.log(`✅ Accepted screenshot saved to ${finalPath}`);
      return res.json({ status: 'saved', file: item.originalName });
    } catch (e) {
      return res.status(500).json({ error: 'Failed copying file' });
    }
  } else {
    try { fs.unlinkSync(item.tempPath); } catch (e) {}
    console.log(`❌ Rejected screenshot "${item.originalName}"`);
    return res.json({ status: 'dismissed' });
  }
});

function normalizeClipText(s) {
  return String(s || '').replace(/\r\n/g, '\n').trim();
}

app.post('/api/clipboard', async (req, res) => {
  const { text, senderId, senderName } = req.body;
  if (senderId && senderId === DEVICE_ID) {
    return res.json({ status: 'received', ignored: 'self', length: typeof text === 'string' ? text.length : 0 });
  }
  if (typeof text === 'string') {
    lastCopiedText = normalizeClipText(text);
    try {
      await writeClipboard(text);
      console.log(`📋 Copied clipboard from "${senderName || 'Device'}" (${text.length} chars).`);

      receivedClipboardHistory.unshift({ senderName: senderName || 'Device', text, time: Date.now() });
      if (receivedClipboardHistory.length > 50) receivedClipboardHistory.length = 50;

      showNativeToast({
        label: 'CLIPBOARD COPIED',
        title: senderName || 'Device',
        body: formatTextNotificationBody(senderName || 'Device', text),
        glyph: 'E794',
        width: 420,
        height: 160,
        duration: 5000
      });
    } catch (err) {
      console.log(`❌ Failed to write copied text to clipboard: ${err.message}`);
      showNativeToast({
        label: 'CLIPBOARD COPIED',
        title: senderName || 'Device',
        body: 'Failed to copy to Windows clipboard. Please try again.',
        glyph: 'E794',
        width: 420,
        height: 96,
        duration: 5000
      });
    }
    return res.json({ status: 'received', length: text.length });
  }
  res.status(400).json({ error: 'Invalid payload' });
});

function sendToSinglePeer(peer, text) {
  return new Promise((resolve) => {
    const payload = JSON.stringify({
      text,
      senderId: DEVICE_ID,
      senderName: DEVICE_NAME,
      timestamp: Date.now()
    });

    const req = http.request({
      hostname: peer.address,
      port: peer.port,
      path: '/api/clipboard',
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        'Content-Length': Buffer.byteLength(payload)
      },
      timeout: 2500
    }, (res) => {
      resolve(res.statusCode === 200);
    });

    req.on('error', () => resolve(false));
    req.on('timeout', () => { req.destroy(); resolve(false); });
    req.write(payload);
    req.end();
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

setInterval(async () => {
  try {
    const currentClip = await readClipboard();
    const normalizedClip = normalizeClipText(currentClip);
    if (normalizedClip && normalizedClip !== lastCopiedText) {
      lastCopiedText = normalizedClip;
      const seenIds = new Set();
      for (const peer of discoveredPeers.values()) {
        if (peer.id !== DEVICE_ID && !seenIds.has(peer.id)) {
          seenIds.add(peer.id);
          sendToSinglePeer(peer, currentClip);
        }
      }
    }
  } catch (err) {}
}, 1000);

// Check for screenshots taken on Windows (Snipping tool / Win+Shift+S / PrintScreen)
function broadcastScreenshotToPeers(filePath, fileName, contentHash) {
  for (const peer of discoveredPeers.values()) {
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
          'Content-Length': payload.length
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
const winScreenshotsDir1 = path.join(os.homedir(), 'Pictures', 'Screenshots');
const winScreenshotsDir2 = path.join(os.homedir(), 'OneDrive', 'Pictures', 'Screenshots');
let lastSeenWinScreenshot = "";

// Persist broadcast state across restarts to prevent re-sending old screenshots
const SCREENSHOT_STATE_FILE = path.join(os.homedir(), '.clipshare_ss_state.json');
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
const dismissedPhotos = new Set();
let recentPhotoIdCounter = 0;

function getPhotoDirectories() {
  const dirs = [];
  const home = os.homedir();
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
    if (dismissedPhotos.has(p)) continue;
    if (existingByPath.has(p)) {
      next.push(existingByPath.get(p));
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
  const destDir = (req.body && req.body.destDir) || path.join(os.homedir(), 'Downloads');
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
  for (const p of recentPhotos) dismissedPhotos.add(p.path);
  recentPhotos = [];
  res.json({ status: 'cleared' });
});
function launchNativeAppWindow() {
  const edgePath = 'C:\\Program Files (x86)\\Microsoft\\Edge\\Application\\msedge.exe';
  const appUrl = `http://127.0.0.1:${PORT}`;
  
  if (fs.existsSync(edgePath)) {
    const child = spawn(edgePath, ['--app=' + appUrl, '--window-size=820,680'], { detached: false, stdio: 'ignore' });
    mainWindowPid = child.pid;
  } else {
    exec(`start ${appUrl}`);
  }
}

// Persistent PowerShell process for low-latency mouse input (avoids spawning a process per event)
let inputPs = null;
let latestCursorX = 1440;
let latestCursorY = 900;
function initInputPs() {
  const { spawn } = require('child_process');
  const initScript = `$ws = New-Object -ComObject WScript.Shell
Add-Type @"
using System;
using System.Runtime.InteropServices;
public struct Pt { public int X; public int Y; }
public class M { [DllImport("user32.dll")] public static extern bool GetCursorPos(out Pt lpPoint); [DllImport("user32.dll")] public static extern bool SetCursorPos(int X, int Y); [DllImport("user32.dll")] public static extern void mouse_event(uint dwFlags, uint dx, uint dy, int dwData, int dwExtraInfo); }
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
      [M]::mouse_event(0x8001, [uint32]$parts[1], [uint32]$parts[2], 0, 0)
    }
    'getcursor' {
      $p = New-Object Pt
      [M]::GetCursorPos([ref]$p) | Out-Null
      [Console]::WriteLine("CURSOR " + $p.X + " " + $p.Y)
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
    const s = d.toString('utf8');
    const m = s.match(/CURSOR\s+(\d+)\s+(\d+)/);
    if (m) {
      latestCursorX = parseInt(m[1], 10);
      latestCursorY = parseInt(m[2], 10);
    }
  });
  inputPs.on('exit', () => { inputPs = null; setTimeout(initInputPs, 1000); });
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
    const text = msg.toString('utf8').replace(/[\r\n]+$/, '');
    if (text) {
      sendInputCmd(text);
    }
  } catch (e) {}
});
udpInputServer.on('error', (err) => {
  console.log('UDP server error:', err.message);
});
udpInputServer.bind(PORT, '0.0.0.0', () => {
  console.log(`⚡ UDP Input Server listening on port ${PORT}`);
});

const server = app.listen(PORT, '0.0.0.0', () => {
  console.log(`🚀 ClipShare Native Window launched on http://127.0.0.1:${PORT}`);
  launchNativeAppWindow();
});

function getLocalIPv4() {
  const interfaces = os.networkInterfaces();
  for (const name of Object.keys(interfaces)) {
    for (const net of interfaces[name]) {
      if (net.family === 'IPv4' && !net.internal) return net.address;
    }
  }
  return null;
}

// mDNS peer discovery via bonjour-service (works across arbitrary subnets)
try {
  const publishedService = bonjour.publish({
    name: DEVICE_NAME + ' ' + Math.random().toString(36).substring(2, 6),
    type: 'clipshare',
    protocol: 'tcp',
    port: PORT,
    txt: { id: DEVICE_ID, name: DEVICE_NAME, os: OS_TYPE, port: String(PORT), v: '1' }
  });
  publishedService.on('error', (err) => {
    console.log('Bonjour publish note:', err.message);
  });
} catch (e) {}

let bonjourBrowser = null;
try {
  bonjourBrowser = bonjour.find({ type: 'clipshare', protocol: 'tcp' }, (service) => {
    if (!service.addresses || !service.addresses.length) return;
    const ipv4 = service.addresses.find(a => a && a.includes('.') && !a.startsWith('127.')) || service.addresses[0];
    const svcPort = Number(service.port) || (service.txt && Number(service.txt.port)) || 52520;
    if (ipv4 === getLocalIPv4() && svcPort === PORT) return;
    probeHost(ipv4, svcPort);
  });
  setInterval(() => {
    try { if (bonjourBrowser && typeof bonjourBrowser.update === 'function') bonjourBrowser.update(); } catch (e) {}
  }, 15000);
} catch (e) {}

server.on('error', (err) => {
  if (err.code === 'EADDRINUSE') {
    launchNativeAppWindow();
  }
});
