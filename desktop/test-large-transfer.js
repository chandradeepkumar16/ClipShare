const {test}=require('node:test'),assert=require('node:assert/strict');
const fs=require('node:fs'),path=require('node:path'),os=require('node:os'),http=require('node:http'),crypto=require('node:crypto');
const {spawn}=require('node:child_process');const {pipeline}=require('node:stream/promises');
const digest=p=>new Promise((resolve,reject)=>{const h=crypto.createHash('sha256');fs.createReadStream(p).on('error',reject).on('data',c=>h.update(c)).on('end',()=>resolve(h.digest('hex')));});
test('256 MiB transfers stream in both directions beyond the old limit',{timeout:120000},async()=>{
 const dir=fs.mkdtempSync(path.join(os.tmpdir(),'nearbind-large-'));fs.mkdirSync(path.join(dir,'Downloads'));
 const peer=crypto.randomUUID(),id=crypto.randomUUID(),key=crypto.randomBytes(32).toString('base64');
 fs.writeFileSync(path.join(dir,'.clipshare_id'),id);fs.writeFileSync(path.join(dir,'.nearbind_phase1_pairing.json'),JSON.stringify({role:'admin',peers:[{id:peer,key,host:'127.0.0.2',port:52643,name:'Streaming peer'}]}));
 const source=path.join(dir,'large.bin'),fd=fs.openSync(source,'w');const block=crypto.randomBytes(1024*1024);for(let n=0;n<256;n++)fs.writeSync(fd,block);fs.closeSync(fd);const expected=await digest(source);
 const express=require('express'),multer=require('multer'),remote=express();let received;
 remote.get('/api/ping',(req,res)=>res.json({id:peer,port:52643,name:'Streaming peer',os:'android'}));
 let cancelling=false, receiverAborted=false, cancelledRequests=0;
 remote.post('/api/upload',(req,res,next)=>{if(!cancelling)return next();cancelledRequests++;req.on('error',()=>{});req.on('aborted',()=>receiverAborted=true);req.on('data',()=>{req.pause();setTimeout(()=>req.resume(),50);});},multer({dest:dir}).single('file'),async(req,res)=>{received={bytes:req.file.size,hash:await digest(req.file.path)};res.json({status:'saved'});});
 const listener=await new Promise(resolve=>{const s=remote.listen(52643,'127.0.0.2',()=>resolve(s));});
 const base='http://127.0.0.1:52642';const exe=process.env.NEARBIND_TEST_EXE;
 const child=spawn(exe||process.execPath,exe?[]:[path.join(__dirname,'server.js')],{env:{...process.env,NEARBIND_PORT:'52642',NEARBIND_DATA_DIR:dir,NEARBIND_HEADLESS:'1'},stdio:['ignore','pipe','pipe']});
 let logs="";child.stdout.on("data",c=>logs=(logs+c).slice(-6000));child.stderr.on("data",c=>logs=(logs+c).slice(-6000));
 let headers;
 try{
  let html='';for(let n=0;n<100;n++){try{html=await(await fetch(base)).text();break;}catch{}await new Promise(r=>setTimeout(r,100));}
  headers={'X-ClipShare-Session':html.match(/const localSessionToken = "([a-f0-9]+)"/)[1],'Content-Type':'application/json'};
  const post=(route,data)=>fetch(base+route,{method:'POST',headers,body:JSON.stringify(data)});
  assert.equal((await post('/api/devices/add',{address:'127.0.0.2',port:52643})).status,200);
  const response=await post('/api/send-paths',{paths:[source],targetId:peer});assert.equal(response.status,200,await response.text());assert.deepEqual(received,{bytes:256*1024*1024,hash:expected});
  const boundary='nearbind-large-test',pre=Buffer.from(`--${boundary}\r\nContent-Disposition: form-data; name="file"; filename="received.bin"\r\nContent-Type: application/octet-stream\r\n\r\n`),end=Buffer.from(`\r\n--${boundary}--\r\n`);
  const result=await new Promise((resolve,reject)=>{const req=http.request(base+'/api/upload',{method:'POST',headers:{'X-ClipShare-Session':headers['X-ClipShare-Session'],'Content-Type':`multipart/form-data; boundary=${boundary}`,'Content-Length':pre.length+fs.statSync(source).size+end.length}},res=>{let body='';res.on('data',c=>body+=c);res.on('end',()=>resolve({status:res.statusCode,body:JSON.parse(body)}));});req.on('error',reject);req.write(pre);const stream=fs.createReadStream(source);stream.on('error',reject);stream.pipe(req,{end:false});stream.on('end',()=>req.end(end));});
  assert.equal(result.status,200);assert.equal(await digest(path.join(dir,'Downloads',result.body.file)),expected);

  assert.equal((await fetch(base+'/api/transfers/cancel',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({id:'none'})})).status,403);
  assert.equal((await post('/api/transfers/cancel',{id:'none'})).status,404);
  cancelling=true;fs.writeFileSync(source+'.next','Must not be sent after cancellation');
  const pending=post('/api/send-paths',{paths:[source,source+'.next'],targetId:peer});pending.catch(()=>{});
  let active;
  for(let i=0;i<100;i++){const rows=await(await fetch(base+'/api/transfers/active',{headers})).json();active=rows.find(x=>x.direction==='SENT'&&x.progress>0);if(active)break;await new Promise(r=>setTimeout(r,30));}
  assert.ok(active,'Live outgoing progress must be visible outside notch mode');assert.ok(active.progress>0&&active.progress<1);
  if(process.env.NEARBIND_TEST_BROWSER==='1'){
    const {chromium}=require('../.work/browser/node_modules/playwright');
    const browser=await chromium.launch({headless:true,executablePath:'C:\\Program Files (x86)\\Microsoft\\Edge\\Application\\msedge.exe'});
    try{
      const page=await browser.newPage({viewport:{width:1400,height:1000}});const errors=[];page.on('pageerror',e=>errors.push(e.message));await page.goto(base);
      try{await page.locator('#liveTransfers .live-transfer').waitFor({timeout:6000});}catch(error){console.log('Browser errors',JSON.stringify(errors));console.log('Live panel',await page.locator('#liveTransfers').evaluate(e=>e.outerHTML));console.log('Active request',await page.evaluate(async()=>({status:(await fetch('/api/transfers/active')).status})));throw error;}
      await page.locator('[data-tab="devices"]').click();
      assert.ok(await page.locator('#liveTransfers progress').isVisible());
      await page.waitForFunction(()=>document.querySelector('#liveTransfers progress')?.value>=1);
      await page.screenshot({path:path.join(__dirname,'../.work/transfer-progress-full-app.png')});
      await page.locator('#liveTransfers button').click();
      await page.locator('#liveTransfers').waitFor({state:'hidden'});assert.deepEqual(errors,[]);
    }finally{await browser.close();}
  }else assert.equal((await post('/api/transfers/cancel',{id:active.id})).status,200);
  const stopped=await(await pending).json();assert.equal(stopped.status,'cancelled');assert.equal(stopped.fileCount,2);assert.equal(cancelledRequests,1,'Cancel must stop the remaining batch files');
  let cancelledState;
  for(let i=0;i<60;i++){cancelledState=await(await fetch(base+'/api/notch-state',{headers})).json();if(!cancelledState.activeTransfers.length&&receiverAborted)break;await new Promise(r=>setTimeout(r,30));}
  assert.equal(cancelledState.activeTransfers.length,0);assert.equal(receiverAborted,true);
  assert.ok(cancelledState.transferHistory.some(x=>x.status==='CANCELLED'));assert.equal(fs.statSync(source).size,256*1024*1024);
  // Cancel a partially received upload too; the server must remain alive.
  const incoming=http.request(base+'/api/upload',{method:'POST',headers:{'X-ClipShare-Session':headers['X-ClipShare-Session'],'X-ClipShare-File-Name':'cancelled-in.bin','Content-Type':`multipart/form-data; boundary=${boundary}`,'Content-Length':pre.length+256*1024*1024+end.length}});
  incoming.on('error',()=>{});incoming.write(pre);
  const tick=setInterval(()=>{if(!incoming.destroyed)incoming.write(block.subarray(0,65536));},30);
  try{
    let transfer;
    for(let i=0;i<60;i++){transfer=(await(await fetch(base+'/api/transfers/active',{headers})).json()).find(x=>x.direction==='RECEIVED');if(transfer)break;await new Promise(r=>setTimeout(r,30));}
    assert.ok(transfer);assert.equal((await post('/api/transfers/cancel',{id:transfer.id})).status,200);
    await new Promise(r=>setTimeout(r,150));assert.equal((await fetch(base+'/api/ping')).status,200);
    assert.equal((await(await fetch(base+'/api/transfers/active',{headers})).json()).length,0);
  }finally{clearInterval(tick);incoming.destroy();}

 }catch(error){console.error(logs);throw error;}finally{
  if(headers)await fetch(base+'/api/app/quit',{method:'POST',headers,body:'{}'}).catch(()=>{});child.kill();await new Promise(r=>listener.close(r));
  await new Promise(r=>setTimeout(r,300));
  if(path.dirname(dir)===os.tmpdir()&&path.basename(dir).startsWith('nearbind-large-'))fs.rmSync(dir,{recursive:true,force:true});
 }
});
