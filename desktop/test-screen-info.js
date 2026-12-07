const test = require('node:test');
const assert = require('node:assert/strict');
const { parseScreenMetrics } = require('./screen-info');

test('screen metrics preserve virtual desktop origin and live dimensions', () => {
  assert.deepEqual(parseScreenMetrics('SCREEN -1920 0 3840 1080 -100 500'), {
    originX: -1920, originY: 0, width: 3840, height: 1080, cursorX: -100, cursorY: 500
  });
  assert.equal(parseScreenMetrics('SCREEN 0 0 0 1080 0 0'), null);
  assert.equal(parseScreenMetrics('anything else'), null);
});
