const {chromium}=require('../.work/browser/node_modules/playwright');
const {spawn}=require('node:child_process');const fs=require('node:fs');const path=require('node:path');const os=require('node:os');const assert=require('node:assert/strict');
(async()=>{
 const dir=fs.mkdtempSync(path.join(os.tmpdir(),'nearbind-ui-'));fs.mkdirSync(path.join(dir,'Downloads'));
 const app=spawn(process.env.NEARBIND_TEST_EXE || process.execPath,process.env.NEARBIND_TEST_EXE ? [] : [path.join(__dirname,'../desktop/server.js')],{env:{...process.env,NEARBIND_PORT:'52634',NEARBIND_DATA_DIR:dir,NEARBIND_HEADLESS:'1'},stdio:'ignore'});
 let browser;
 try{
  for(let i=0;i<100;i++){try{if((await fetch('http://127.0.0.1:52634')).ok)break;}catch{}await new Promise(r=>setTimeout(r,100));}
  browser=await chromium.launch({headless:true,executablePath:'C:\\Program Files (x86)\\Microsoft\\Edge\\Application\\msedge.exe'});
  const page=await browser.newPage({viewport:{width:1440,height:1000}});const errors=[];page.on('pageerror',e=>errors.push(e.message));
  await page.goto('http://127.0.0.1:52634/');
  assert.equal(await page.locator('#btnMinimize').isVisible(),true);
  assert.equal(await page.locator('#mediaIslandCard').isVisible(),false);
  assert.equal(await page.locator('[data-tab="notifications"]').isVisible(),true);
  assert.equal(await page.locator('#mainIsland').evaluate(el=>el.classList.contains('notch')),false);
  assert.match(await page.locator('#releaseBuild').innerText(),/3.0.5/);
  assert.equal(await page.locator('#guideBar').count(),0);await page.locator('[data-tab="devices"]').click();
  await page.locator('#btnSettings').click();
  await page.locator('#startupToggle').waitFor();
  assert.equal(await page.locator('#startupToggle').isChecked(),false);
  await page.getByRole('button',{name:'Close',exact:true}).click();
  await page.locator('[data-tab="notifications"]').click();
  await page.locator('[data-tab="transfers"]').click();
  await page.evaluate(async()=>{const fd=new FormData();fd.append('file',new Blob(['%PDF-1.7 test']),'Browser-test.pdf');await fetch('/api/upload',{method:'POST',body:fd});});
  await page.locator('[data-tab="history"]').click();await page.locator('[data-tab="transfers"]').click();
  await page.getByText('Browser-test.pdf',{exact:true}).waitFor();
  await page.waitForTimeout(3000);assert.equal(await page.getByText('Browser-test.pdf',{exact:true}).count(),1,'poll must not duplicate rows');
  assert.ok(await page.getByRole('button',{name:'Resend',exact:true}).count());
  assert.ok(await page.getByRole('button',{name:'Delete file',exact:true}).count());
  await page.screenshot({path:path.join(__dirname,'../artifacts/Phase2-Windows-transfers.png')});
  await page.getByRole('button',{name:'Remove history',exact:true}).click();
  assert.equal(fs.readdirSync(path.join(dir,'Downloads')).length,1,'remove history preserves file');
  assert.deepEqual(errors,[]);console.log('PASS: real Edge UI, transfers, resend/delete controls, polling, history preservation, no page errors');
 }finally{if(browser)await browser.close();app.kill();}
})().catch(error=>{console.error(error);process.exitCode=1;});
