const crypto = require('crypto');

const EXTENSION_ROUTES = new Set(['/api/media/browser-sessions', '/api/media/browser-commands']);

function isLocalHost(host, port) {
  return [`127.0.0.1:${port}`, `localhost:${port}`, `[::1]:${port}`].includes(String(host || '').toLowerCase());
}

function originPolicy(origin, route, port, extensionHeader) {
  if (!origin) return { allowed: true, corsOrigin: null };
  const local = [`http://127.0.0.1:${port}`, `http://localhost:${port}`, `http://[::1]:${port}`];
  if (local.includes(origin)) return { allowed: true, corsOrigin: null };
  if ((EXTENSION_ROUTES.has(route) || route === '/api/ping') && extensionHeader === '1' &&
      /^(chrome-extension|moz-extension):\/\/[a-z0-9-]+$/i.test(origin)) {
    return { allowed: true, corsOrigin: origin };
  }
  return { allowed: false, corsOrigin: null };
}

function validToken(provided, expected) {
  if (typeof provided !== 'string' || provided.length !== expected.length) return false;
  const candidate = Buffer.from(provided);
  const reference = Buffer.from(expected);
  return candidate.length === reference.length && crypto.timingSafeEqual(candidate, reference);
}

module.exports = { EXTENSION_ROUTES, isLocalHost, originPolicy, validToken };
