const test = require('node:test');
const assert = require('node:assert/strict');
const { activityNotification } = require('./activity-notification');
test('activity banners work with notch on or off and during a call', () => {
 for(const notchActive of [true,false]) for(const activeCallKey of [null,'call'])
  assert.deepEqual(activityNotification({title:'File received',subtitle:'Saved to Downloads',notchActive,activeCallKey}),{title:'File received',body:'Saved to Downloads'});
});
test('mirrored notifications do not generate duplicate activity banners',()=>{
 assert.equal(activityNotification({title:'Message',systemNotification:false}),null);
 assert.equal(activityNotification({title:''}),null);
});
