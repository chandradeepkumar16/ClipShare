const {test}=require('node:test');const assert=require('node:assert/strict');
const {TransferDedup}=require('./transfer-dedup');
test('concurrent duplicate is pending until successfully committed',()=>{
 const d=new TransferDedup();const k=d.key('phone-a','same');
 assert.equal(d.start(k),'new');assert.equal(d.start(k),'pending');
 d.finish(k,{file:'document.pdf'});assert.equal(d.start(k),'completed');
});
test('failed upload can retry; distinct senders do not collide; bounded history',()=>{
 const d=new TransferDedup(1);const a=d.key('a','1'), b=d.key('b','1');
 d.start(a);d.release(a);assert.equal(d.start(a),'new');assert.equal(d.start(b),'new');
 d.finish(a,{});d.finish(b,{});assert.equal(d.completed.size,1);assert.equal(d.start(a),'new');
});
