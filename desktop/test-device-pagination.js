const test=require('node:test');const assert=require('node:assert/strict');const fs=require('node:fs');const vm=require('node:vm');
const html=fs.readFileSync(require('node:path').join(__dirname,'public/index.html'),'utf8');
test('dashboard inline scripts parse and the device content remains scrollable',()=>{
 for(const match of html.matchAll(/<script[^>]*>([\s\S]*?)<\/script>/g))new vm.Script(match[1]);
 assert.match(html,/\.island-body\s*\{[^}]*overflow-y:\s*auto/);
});
