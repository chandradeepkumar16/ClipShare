function parseScreenMetrics(line) {
  const match = String(line).match(/^SCREEN (-?\d+) (-?\d+) (\d+) (\d+) (-?\d+) (-?\d+)$/);
  if (!match) return null;
  const [, originX, originY, width, height, cursorX, cursorY] = match.map(Number);
  if (width <= 0 || height <= 0) return null;
  return { originX, originY, width, height, cursorX, cursorY };
}

module.exports = { parseScreenMetrics };
