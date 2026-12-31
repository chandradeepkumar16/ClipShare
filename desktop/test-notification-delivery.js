const test = require('node:test');
const assert = require('node:assert/strict');
const Delivery = require('./notification-delivery');
const deferred=()=>{let resolve;const promise=new Promise(r=>resolve=r);return{promise,resolve};};
test('queued phone notifications are discarded when phone disconnects before delivery',async()=>{
 const block=deferred();const output=[];let online=true;
 const q=new Delivery({deliver:async v=>{output.push(v);if(v==='busy')await block.promise;}});
 const done=q.enqueue('busy','busy');await new Promise(setImmediate);q.enqueue('phone','old notification',async()=>online);
 online=false;block.resolve();await done;assert.deepEqual(output,['busy']);
 online=true;await q.enqueue('phone','new notification',async()=>online);assert.deepEqual(output,['busy','new notification']);
});
test('old pending activities expire instead of appearing after disconnection',async()=>{
 let now=0;const block=deferred();const output=[];
 const q=new Delivery({now:()=>now,ttl:10000,deliver:async v=>{output.push(v);if(v==='busy')await block.promise;}});
 const done=q.enqueue('busy','busy');await new Promise(setImmediate);q.enqueue('phone','expired');now=10001;block.resolve();await done;assert.deepEqual(output,['busy']);
});
test('only the newest update per notification is queued and removed notifications are suppressed',async()=>{
 const block=deferred();const output=[];let exists=true;
 const q=new Delivery({deliver:async v=>{output.push(v);if(v==='busy')await block.promise;}});
 const done=q.enqueue('busy','busy');await new Promise(setImmediate);q.enqueue('phone','old');q.enqueue('phone','latest');q.enqueue('removed','removed',async()=>exists);
 exists=false;block.resolve();await done;assert.deepEqual(output,['busy','latest']);
});
