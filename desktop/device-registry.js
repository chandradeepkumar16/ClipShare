function upsertDiscoveredPeer(peers, peer) {
  for (const [id, previous] of peers) {
    if (id !== peer.id && previous.address === peer.address && previous.port === peer.port) {
      peers.delete(id);
    }
  }
  peers.set(peer.id, peer);
}

module.exports = { upsertDiscoveredPeer };
