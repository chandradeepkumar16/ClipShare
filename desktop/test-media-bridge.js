const {test}=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs'),os=require('node:os'),path=require('node:path'),{spawn}=require('node:child_process');
test('Browser media: shared notch state, source selection and delayed command delivery',{timeout:25000},async()=>{
 const dir=fs.mkdtempSync(path.join(os.tmpdir(),'nearbind-media-'));
 const port=52637,base=`http://127.0.0.1:${port}`;
 const app=spawn(process.env.NEARBIND_TEST_EXE||process.execPath,process.env.NEARBIND_TEST_EXE?[]:[path.join(__dirname,'server.js')],{env:{...process.env,NEARBIND_HEADLESS:'1',NEARBIND_PORT:String(port),NEARBIND_DATA_DIR:dir},stdio:'ignore'});
 let token='';
 try{
  for(let i=0;i<80;i++){try{const html=await(await fetch(base)).text();token=html.match(/const localSessionToken = "([^"]+)"/)?.[1];if(token)break;}catch{}await new Promise(r=>setTimeout(r,100));}
  assert.ok(token);
  const local={'X-ClipShare-Session':token,'Content-Type':'application/json'};
  const extension={'X-ClipShare-Extension':'1','Content-Type':'application/json',Origin:'chrome-extension://abcdefghijklmnopabcdefghijklmnop'};
  const post=(route,body,headers=local)=>fetch(base+route,{method:'POST',headers,body:JSON.stringify(body)});
  const sample=(id,playing,active)=>({sessionId:id,sourceType:'extension',title:id,artist:'Test artist',browserOrApp:'Chrome',playing,isActiveTab:active,status:playing?'Playing':'Paused',artworkUrl:active?'https://example.com/art.png':'',currentTime:20,duration:120,volume:.7,canSeek:true,canNextPrev:true,updatedAtMs:Date.now()});
  const sessions=[sample('ext:chrome:1:0',true,false),sample('ext:chrome:2:0',false,true)];
  assert.equal((await post('/api/media/browser-sessions',{clientId:'fixture',browserName:'Chrome',sessions},{...extension,Origin:'https://untrusted.example'})).status,403);
  assert.equal((await post('/api/media/browser-sessions',{clientId:'fixture',browserName:'Chrome',sessions},extension)).status,200);
  const get=route=>fetch(base+route,{headers:local}).then(r=>r.json());
  let state=await get('/api/media');assert.equal(state.sessionId,sessions[0].sessionId,'playing media wins over paused artwork tab');
  assert.deepEqual((await get('/api/notch-state')).media,state,'all views use the same state');
  const response=await post('/api/media/control',{action:'select_session',sessionId:sessions[1].sessionId});assert.equal((await response.json()).media.sessionId,sessions[1].sessionId,'explicit source selection wins');
  const started=Date.now();const pending=fetch(base+'/api/media/browser-commands?clientId=fixture&waitMs=2000',{headers:extension}).then(r=>r.json());
  await new Promise(r=>setTimeout(r,150));
  const command=await post('/api/media/control',{action:'seek_to',position:44,sessionId:sessions[1].sessionId});assert.equal(command.status,200);
  const commands=(await pending).commands;assert.ok(Date.now()-started>=125);assert.equal(commands.length,1);assert.equal(commands[0].action,'seek_to');assert.equal(commands[0].position,44);assert.equal(commands[0].sessionId,sessions[1].sessionId);
  for(const [action,value] of [['playpause',undefined],['seek_-10',undefined],['seek_10',undefined],['next',undefined],['prev',undefined],['set_media_volume',.35],['toggle_mute',undefined]]){
   assert.equal((await post('/api/media/control',{action,value,sessionId:sessions[0].sessionId})).status,200);
   const queued=await fetch(base+'/api/media/browser-commands?clientId=fixture',{headers:extension}).then(r=>r.json());assert.equal(queued.commands[0].action,action);if(value!==undefined)assert.equal(queued.commands[0].value,value);
  }
 }finally{
  if(token)try{await fetch(base+'/api/app/quit',{method:'POST',headers:{'X-ClipShare-Session':token,'Content-Type':'application/json'},body:'{}'});}catch{}
  if(app.exitCode===null)app.kill();await new Promise(r=>app.exitCode!==null?r():app.once('exit',r));fs.rmSync(dir,{recursive:true,force:true});
 }
});
