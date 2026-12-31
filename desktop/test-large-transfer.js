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
 remote.post('/api/upload',multer({dest:dir}).single('file'),async(req,res)=>{received={bytes:req.file.size,hash:await digest(req.file.path)};res.json({status:'saved'});});
 const listener=await new Promise(resolve=>{const s=remote.listen(52643,'127.0.0.2',()=>resolve(s));});
 const base='http://127.0.0.1:52642';const exe=process.env.NEARBIND_TEST_EXE;
 const child=spawn(exe||process.execPath,exe?[]:[path.join(__dirname,'server.js')],{env:{...process.env,NEARBIND_PORT:'52642',NEARBIND_DATA_DIR:dir,NEARBIND_HEADLESS:'1'},stdio:'ignore'});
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
 }finally{
  if(headers)await fetch(base+'/api/app/quit',{method:'POST',headers,body:'{}'}).catch(()=>{});child.kill();await new Promise(r=>listener.close(r));
  await new Promise(r=>setTimeout(r,300));
  if(path.dirname(dir)===os.tmpdir()&&path.basename(dir).startsWith('nearbind-large-'))fs.rmSync(dir,{recursive:true,force:true});
 }
});
