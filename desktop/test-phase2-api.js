const {test}=require('node:test');const assert=require('node:assert/strict');
const fs=require('node:fs');const path=require('node:path');const os=require('node:os');const {spawn}=require('node:child_process');
test('Phase 2 live HTTP: documents, binary data, dedup, history and gated capabilities', {timeout:60000},async()=>{
 const dir=fs.mkdtempSync(path.join(os.tmpdir(),'nearbind-phase2-'));fs.mkdirSync(path.join(dir,'Downloads'));
 const port=52632;const base=`http://127.0.0.1:${port}`;
 const crypto=require('node:crypto'),http=require('node:http');const {PairingManager}=require('./pairing');
 const serverId=crypto.randomUUID(),phoneId=crypto.randomUUID(),key=crypto.randomBytes(32).toString('base64');
 fs.writeFileSync(path.join(dir,'.clipshare_id'),serverId);
 fs.writeFileSync(path.join(dir,'.nearbind_phase1_pairing.json'),JSON.stringify({role:'admin',peers:[{id:phoneId,name:'Test phone',host:'127.0.0.2',port:52521,key}]}));
 const phone=new PairingManager(path.join(dir,'phone.json'),phoneId,'Test phone',52521);phone.role='admin';phone.peers.set(serverId,{id:serverId,key});
 function phoneRequest(route,body,signed=true){return new Promise((resolve,reject)=>{
  const q=http.request({hostname:'127.0.0.1',localAddress:'127.0.0.2',port,path:route,method:'POST',headers:{'Content-Type':'image/jpeg','Content-Length':body.length,...(signed?phone.sign(serverId,'POST',route):{})}},res=>{let text='';res.on('data',b=>text+=b);res.on('end',()=>resolve({status:res.statusCode,text}));});q.on('error',reject);q.end(body);
 });}

 const executable=process.env.NEARBIND_TEST_EXE || process.execPath;
 const app=spawn(executable,process.env.NEARBIND_TEST_EXE ? [] : [path.join(__dirname,'server.js')],{env:{...process.env,NEARBIND_PORT:String(port),NEARBIND_DATA_DIR:dir,NEARBIND_HEADLESS:'1'},stdio:['ignore','pipe','pipe']});
 let logs='';app.stdout.on('data',b=>logs+=b);app.stderr.on('data',b=>logs+=b);
 try{
  let html='';for(let i=0;i<100;i++){try{const q=await fetch(base);if(q.ok){html=await q.text();break;}}catch{} await new Promise(r=>setTimeout(r,200));}
  assert.ok(html,logs);const token=html.match(/const localSessionToken = "([a-f0-9]+)"/)?.[1];assert.ok(token,'session bootstrap');
  const headers={'X-ClipShare-Session':token};
  async function json(route,body){return fetch(base+route,{method:'POST',headers:{...headers,'Content-Type':'application/json'},body:JSON.stringify(body)});}
  assert.equal((await fetch(base+'/api/notch-state')).status,403);
  const ping=await(await fetch(base+'/api/ping')).json();assert.equal(ping.buildId,'phase2-2.0.2');assert.equal(ping.capabilities.notch,false);assert.equal(ping.capabilities.mediaControl,false);assert.equal(ping.capabilities.phoneProjection,true);
  assert.equal((await fetch(base+'/api/phone-mirror/status',{headers})).status,200);
  const jpeg=Buffer.from([255,216,255,217]);
  assert.equal((await phoneRequest('/api/phone-mirror/frame',jpeg,false)).status,403);
  assert.equal((await phoneRequest('/api/phone-mirror/frame',jpeg)).status,200);
  assert.equal((await(await fetch(base+'/api/phone-mirror/status',{headers})).json()).active,true);
  assert.deepEqual(Buffer.from(await(await fetch(base+'/api/phone-mirror/frame',{headers})).arrayBuffer()),jpeg);
  assert.equal((await phoneRequest('/api/phone-mirror/stop',Buffer.alloc(0))).status,200);
  assert.equal((await(await fetch(base+'/api/phone-mirror/status',{headers})).json()).active,false);

  for(const route of ['/api/media','/api/notifications'])assert.equal((await fetch(base+route,{headers})).status,404);
  for(const route of ['/api/window/minimize','/api/media/control','/api/call/action'])assert.equal((await json(route,{})).status,404);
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
  assert.equal((await fetch(base+'/api/media',{headers})).status,404);
  await json('/api/transfers/clear',{});state=await(await fetch(base+'/api/notch-state',{headers})).json();assert.equal(state.transferHistory.length,0);
 }finally{app.kill();}
});
