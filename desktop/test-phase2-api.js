const {test}=require('node:test');const assert=require('node:assert/strict');
const fs=require('node:fs');const path=require('node:path');const os=require('node:os');const {spawn}=require('node:child_process');
test('Phase 3 live HTTP: documents, binary data, dedup, history and gated capabilities', {timeout:60000},async()=>{
 const dir=fs.mkdtempSync(path.join(os.tmpdir(),'nearbind-phase2-'));fs.mkdirSync(path.join(dir,'Downloads'));
 const port=52632;const base=`http://127.0.0.1:${port}`;
 const crypto=require('node:crypto'),http=require('node:http');const {PairingManager}=require('./pairing');
 const serverId=crypto.randomUUID(),phoneId=crypto.randomUUID(),key=crypto.randomBytes(32).toString('base64');
 fs.writeFileSync(path.join(dir,'.clipshare_id'),serverId);
 fs.writeFileSync(path.join(dir,'.nearbind_phase1_pairing.json'),JSON.stringify({role:'admin',peers:[{id:phoneId,name:'Test phone',host:'127.0.0.2',port:52521,key}]}));
 const phone=new PairingManager(path.join(dir,'phone.json'),phoneId,'Test phone',52521);phone.role='admin';phone.peers.set(serverId,{id:serverId,key});
 function phoneRequest(route,body,signed=true,method='POST',mime='image/jpeg'){return new Promise((resolve,reject)=>{
  const q=http.request({hostname:'127.0.0.1',localAddress:'127.0.0.2',port,path:route,method,headers:{'Content-Type':mime,'Content-Length':body.length,...(signed?phone.sign(serverId,method,route):{})}},res=>{let text='';res.on('data',b=>text+=b);res.on('end',()=>resolve({status:res.statusCode,text}));});q.on('error',reject);q.end(body);
 });}

 const executable=process.env.NEARBIND_TEST_EXE || process.execPath;
 const app=spawn(executable,process.env.NEARBIND_TEST_EXE ? [] : [path.join(__dirname,'server.js')],{env:{...process.env,NEARBIND_PORT:String(port),NEARBIND_DATA_DIR:dir,NEARBIND_HEADLESS:'1'},stdio:['ignore','pipe','pipe']});
 let shutdown=async()=>{};
 let logs='';app.stdout.on('data',b=>logs+=b);app.stderr.on('data',b=>logs+=b);
 try{
  let html='';for(let i=0;i<100;i++){try{const q=await fetch(base);if(q.ok){html=await q.text();break;}}catch{} await new Promise(r=>setTimeout(r,200));}
  assert.ok(html,logs);const token=html.match(/const localSessionToken = "([a-f0-9]+)"/)?.[1];assert.ok(token,'session bootstrap');
  const headers={'X-ClipShare-Session':token};
  async function json(route,body){return fetch(base+route,{method:'POST',headers:{...headers,'Content-Type':'application/json'},body:JSON.stringify(body)});}
  shutdown=()=>json('/api/app/quit',{});
  assert.equal((await fetch(base+'/api/notch-state')).status,403);
  const ping=await(await fetch(base+'/api/ping')).json();assert.equal(ping.buildId,'phase3-'+require('./package.json').version);assert.equal(ping.capabilities.notch,true);assert.equal(ping.capabilities.mediaControl,true);assert.equal(ping.capabilities.phoneProjection,true);
  assert.equal((await fetch(base+'/api/phone-mirror/status',{headers})).status,200);
  // Reopen must request fresh approval, not inherit the Windows-rejection cooldown.
  let request=await phoneRequest('/api/screen-info',Buffer.alloc(0),true,'GET');assert.equal(request.status,403);
  let remote=await(await fetch(base+'/api/remote/session',{headers})).json();assert.equal(remote.pending.length,1);
  await json('/api/remote/session/decide',{id:remote.pending[0].id,accept:true});
  // The native PowerShell helper may still be compiling just after startup.
  let metricsReady;
  for(let attempt=0;attempt<25;attempt++){
    metricsReady=await phoneRequest('/api/screen-info',Buffer.alloc(0),true,'GET');
    if(metricsReady.status!==503)break;
    await new Promise(r=>setTimeout(r,200));
  }
  assert.equal(metricsReady.status,200,metricsReady.text);
  const udp=require('node:dgram').createSocket('udp4');
  const command='move 0 0';const proof=phone.sign(serverId,'UDP',command);
  const packet=Buffer.from(`CS1|${proof['X-ClipShare-Id']}|${proof['X-ClipShare-Time']}|${proof['X-ClipShare-Nonce']}|${command}:${proof['X-ClipShare-Signature']}`);
  try { await new Promise((resolve,reject)=>udp.send(packet,port,'127.0.0.1',error=>error?reject(error):resolve())); }
  finally {udp.close();}
  for(let i=0;i<20;i++){
    remote=await(await fetch(base+'/api/remote/session',{headers})).json();
    if(remote.active[0]?.inputCount===1)break;await new Promise(r=>setTimeout(r,25));
  }
  assert.equal(remote.active[0].inputCount,1);assert.equal(remote.active[0].transport,'UDP');
  assert.equal((await phoneRequest('/api/remote/session/stop',Buffer.alloc(0))).status,200);
  request=await phoneRequest('/api/screen-info',Buffer.alloc(0),true,'GET');assert.equal(request.status,403);
  assert.equal(JSON.parse(request.text).error,'remote_control_approval_required');
  remote=await(await fetch(base+'/api/remote/session',{headers})).json();
  await json('/api/remote/session/decide',{id:remote.pending[0].id,accept:true});
  const event={action:'upsert',originDeviceId:phoneId,originDeviceName:'Test phone',notificationId:'n1',appName:'Test app',title:'Test notification',message:'Test body',targetIds:[serverId],timestamp:Date.now()};
  const eventBody=Buffer.from(JSON.stringify(event));
  const eventResult=await new Promise((resolve,reject)=>{const q=http.request({hostname:'127.0.0.1',localAddress:'127.0.0.2',port,path:'/api/notifications/event',method:'POST',headers:{'Content-Type':'application/json','Content-Length':eventBody.length,...phone.sign(serverId,'POST','/api/notifications/event'),'X-ClipShare-Content-Signature':phone.signPayload(serverId,eventBody)}},res=>{res.resume();res.on('end',()=>resolve(res.statusCode));});q.on('error',reject);q.end(eventBody);});assert.equal(eventResult,200);
  const inbox=await(await fetch(base+'/api/notifications',{headers})).json();assert.ok(inbox.length>=1);
  // Exercise the Windows callback relay against a fake phone: never dial a real number.
  let callbackReceived;
  const fakePhone=http.createServer((req,res)=>{
    res.setHeader('Content-Type','application/json');
    if(req.url==='/api/ping'){res.end(JSON.stringify({status:'ok',id:phoneId,name:'Test phone',os:'android',port:52521}));return;}
    if(req.url==='/api/call/callback'){
      let body='';req.on('data',b=>body+=b);req.on('end',()=>{
        callbackReceived=JSON.parse(body);res.writeHead(202);
        res.end(JSON.stringify({status:'review_on_phone',message:'Preview only; no call placed',requiresPhoneAction:true}));
      });return;
    }
    res.writeHead(404);res.end('{}');
  });
  await new Promise((resolve,reject)=>{fakePhone.once('error',reject);fakePhone.listen(52521,'127.0.0.2',resolve);});
  async function submitNote(id) {
    const payload=Buffer.from(JSON.stringify({...event,notificationId:id,timestamp:Date.now(),revision:Date.now()}));
    return new Promise((resolve,reject)=>{
      const request=http.request({hostname:'127.0.0.1',localAddress:'127.0.0.2',port,path:'/api/notifications/event',method:'POST',headers:{'Content-Type':'application/json','Content-Length':payload.length,...phone.sign(serverId,'POST','/api/notifications/event'),'X-ClipShare-Content-Signature':phone.signPayload(serverId,payload)}},res=>{res.resume();res.on('end',()=>resolve(res.statusCode));});
      request.on('error',reject);request.end(payload);
    });
  }
  try{
    assert.equal(await submitNote('connected-note'),200);
    const liveState=await(await fetch(base+'/api/notch-state',{headers})).json();
    assert.equal(liveState.latestActivity.notification.key,`${phoneId}:connected-note`);
    assert.equal((await json('/api/devices/add',{address:'127.0.0.2',port:52521})).status,200);
    const callback=await json('/api/call/callback',{sourceId:phoneId,displayName:'Example Contact',preview:true});
    assert.equal(callback.status,202);
    const result=await callback.json();assert.equal(result.status,'review_on_phone');assert.equal(result.requiresPhoneAction,true);
    assert.equal(callbackReceived.phoneNumber,'');assert.equal(callbackReceived.displayName,'Example Contact');assert.equal(callbackReceived.preview,true);
  }finally{await new Promise(resolve=>fakePhone.close(resolve));}
  assert.equal(await submitNote('disconnected-note'),200);
  const offlineState=await(await fetch(base+'/api/notch-state',{headers})).json();
  assert.notEqual(offlineState.latestActivity?.notification?.key,`${phoneId}:disconnected-note`,'Offline phone must not create a popup');
  assert.equal((await json('/api/notifications/read',{key:inbox[0].key,read:true})).status,200);
  assert.equal((await json('/api/notifications/clear',{})).status,200);
  const jpeg=Buffer.from([255,216,255,217]);
  assert.equal((await phoneRequest('/api/phone-mirror/frame',jpeg,false)).status,403);
  assert.equal((await phoneRequest('/api/phone-mirror/frame',jpeg)).status,200);
  assert.equal((await(await fetch(base+'/api/phone-mirror/status',{headers})).json()).active,true);
  assert.deepEqual(Buffer.from(await(await fetch(base+'/api/phone-mirror/frame',{headers})).arrayBuffer()),jpeg);
  assert.equal((await phoneRequest('/api/phone-mirror/stop',Buffer.alloc(0))).status,200);
  assert.equal((await(await fetch(base+'/api/phone-mirror/status',{headers})).json()).active,false);

  for(const route of ['/api/media','/api/notifications','/api/settings'])assert.equal((await fetch(base+route,{headers})).status,200);
  assert.equal((await json('/api/settings',{launchAtLogin:'invalid'})).status,400);
  assert.equal((await(await json('/api/settings',{launchAtLogin:false})).json()).launchAtLogin,false);
  assert.equal((await json('/api/media/control',{action:'unsupported'})).status,400);
  const extensionHeaders={'Content-Type':'application/json','X-ClipShare-Extension':'1'};
  const media=await fetch(base+'/api/media/browser-sessions',{method:'POST',headers:extensionHeaders,body:JSON.stringify({clientId:'test-browser',browserName:'Test',sessions:[{sessionId:'test-session',title:'Test media',playbackStatus:'Paused',sourceType:'browser',canControl:true}]})});assert.equal(media.status,200);
  const control=await json('/api/media/control',{action:'playpause',sessionId:'test-session'});assert.equal(control.status,200);
  const commands=await(await fetch(base+'/api/media/browser-commands?clientId=test-browser&waitMs=500',{headers:{'X-ClipShare-Extension':'1'}})).json();assert.equal(commands.commands[0].action,'playpause');


  for(const [name,bytes] of [['report.pdf',Buffer.from('%PDF-1.7\nNearbind test')],['data.bin',Buffer.from([0,255,127,1,0,23])],['notes.txt',Buffer.from('Unicode: café — hello')]]){
   const upload=()=>{const form=new FormData();form.append('senderName','API test');form.append('file',new Blob([bytes]),name);return fetch(base+'/api/upload',{method:'POST',headers:{...headers,'X-ClipShare-Transfer-Id':name},body:form});};
   const first=await upload();assert.equal(first.status,200);const saved=await first.json();assert.equal(saved.status,'saved');
   assert.deepEqual(fs.readFileSync(path.join(dir,'Downloads',saved.file)),bytes);
   const repeat=await upload();assert.equal((await repeat.json()).duplicate,true);
  }
  let state=await(await fetch(base+'/api/notch-state',{headers})).json();assert.equal(state.transferHistory.length,3);
  const removed=state.transferHistory[0];assert.equal((await json('/api/transfers/remove',{id:removed.id})).status,200);assert.ok(fs.existsSync(removed.localPath));
  assert.equal((await json('/api/transfers/resend',{id:'missing'})).status,404);
  const fail=await json('/api/transfers/resend',{id:state.transferHistory[1].id});assert.equal(fail.status,502);
  const deleteItem=state.transferHistory[1];assert.equal((await json('/api/transfers/remove',{id:deleteItem.id,deleteFile:true})).status,200);assert.equal(fs.existsSync(deleteItem.localPath),false);
  assert.equal((await fetch(base+'/api/remote/session',{headers})).status,200);
  const metrics=await fetch(base+'/api/screen-info',{headers});assert.equal(metrics.status,200);assert.ok((await metrics.json()).width>0);
  const frame=await fetch(base+'/api/screen-frame',{headers});assert.equal(frame.status,200);assert.match(frame.headers.get('content-type'),/image\/jpeg/);assert.ok((await frame.arrayBuffer()).byteLength>100);
  assert.equal((await fetch(base+'/api/media',{headers})).status,200);
  await json('/api/transfers/clear',{});state=await(await fetch(base+'/api/notch-state',{headers})).json();assert.equal(state.transferHistory.length,0);
  if(process.env.NEARBIND_TEST_NOTCH==='1'){
    assert.equal((await json('/api/window/minimize',{})).status,200);
    assert.equal((await json('/api/window/minimize',{})).status,200);
    assert.equal((await json('/api/window/restore',{})).status,200);
  }
 }finally{await shutdown().catch(()=>{});await new Promise(r=>setTimeout(r,200));app.kill();}
});
