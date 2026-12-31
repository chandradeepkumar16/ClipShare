const {test}=require('node:test');
const assert=require('node:assert/strict');
const {callbackPayload}=require('./callback-payload');
test('a named caller without a number is resolved by the phone, not blocked by Windows',()=>{
 const p=callbackPayload({}, {sourceId:'phone',displayName:'Example Contact',callKind:'phone'});
 assert.equal(p.phoneNumber,''); assert.equal(p.displayName,'Example Contact');
});
test('preview stays explicitly non-dialling and WhatsApp is never silently changed to a SIM call',()=>{
 const p=callbackPayload({sourceId:'phone',displayName:'Example Contact',callKind:'whatsapp',preview:true});
 assert.equal(p.preview,true);assert.equal(p.callKind,'whatsapp');
});
test('invalid numbers and unsupported callback kinds are rejected rather than rewritten',()=>{
 for(const phoneNumber of ['*123#','123;456','++123456','123abc'])assert.throws(()=>callbackPayload({sourceId:'phone',phoneNumber}));
 assert.throws(()=>callbackPayload({sourceId:'phone',displayName:'Example',callKind:'unknown'}));
 const p=callbackPayload({sourceId:'phone',phoneNumber:'+1 (202) 555-0100'});assert.equal(p.phoneNumber,'+12025550100');
});
