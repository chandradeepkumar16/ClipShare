const {test}=require('node:test');const assert=require('node:assert/strict');const fs=require('node:fs');const vm=require('node:vm');
const source=fs.readFileSync(require('node:path').join(__dirname,'server.js'),'utf8');
const handler=source.match(/app.post\('\/api\/input', \(req, res\) => \{([\s\S]*?)\n\}\);/)[1];
test('Android input names and wheel units match the Windows command contract',()=>{
 const commands=[];
 for(const body of [{type:'mdown',button:'right'},{type:'mup',button:'right'},{type:'scroll',dy:120},{type:'key',key:'a'},{type:'move',dx:3,dy:-2}]){
  vm.runInNewContext(handler,{req:{body},res:{json:()=>{}},sendInputCmd:cmd=>commands.push(cmd)});
 }
 assert.deepEqual(commands,['mdown right','mup right','scroll 120','key a','move 3 -2']);
});
