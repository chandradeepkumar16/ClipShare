'use strict';

function getGroupConnectionState({
  trustedPeers = [],
  role = 'unpaired',
  memberCount = 0,
  networkInterfaces = {},
  now = Date.now(),
  freshnessMs = 15000
} = {}) {
  const hasReachableTrustedPeer = trustedPeers.some(peer => {
    const lastSeen = Number(peer && peer.lastSeen);
    return Number.isFinite(lastSeen) && now - lastSeen >= 0 && now - lastSeen < freshnessMs;
  });
  if (hasReachableTrustedPeer) return 'connected';

  const configured = role === 'member' || (role === 'admin' && memberCount > 0);
  const hasNetworkInterface = Object.values(networkInterfaces).some(entries =>
    (entries || []).some(entry => !entry.internal && entry.family === 'IPv4' && entry.address)
  );
  return configured && hasNetworkInterface ? 'connecting' : 'disconnected';
}

module.exports = { getGroupConnectionState };
