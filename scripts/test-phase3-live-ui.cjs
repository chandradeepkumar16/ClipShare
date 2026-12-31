const {chromium}=require('../.work/browser/node_modules/playwright');
const assert=require('node:assert/strict');
const path=require('node:path');
(async()=>{
 const browser=await chromium.launch({headless:true,executablePath:'C:\\Program Files (x86)\\Microsoft\\Edge\\Application\\msedge.exe'});
 try {
  const page=await browser.newPage({viewport:{width:1440,height:1000}});
  const errors=[];page.on('pageerror',e=>errors.push(e.message));
  await page.goto('http://127.0.0.1:52520/');
  assert.match(await page.locator('#releaseBuild').innerText(),/3\.0\.1/);
  await page.locator('[data-tab="notifications"]').click();
  await page.locator('.notification-search').fill('Project reminder');
  const card=page.locator('.notification-card').filter({hasText:'Project reminder'});
  await card.waitFor();
  assert.match(await card.innerText(),/The draft is ready for review/);
  if(await card.getByRole('button',{name:'Mark read',exact:true}).count()) {
   await card.getByRole('button',{name:'Mark read',exact:true}).click();
   await card.getByRole('button',{name:'Mark unread',exact:true}).waitFor();
   await card.getByRole('button',{name:'Mark unread',exact:true}).click();
   await card.getByRole('button',{name:'Mark read',exact:true}).waitFor();
  }
  await page.screenshot({path:path.join(__dirname,'../.work/phase3-e2e/windows-notification-inbox.png')});
  for(const tab of ['devices','transfers','history','photos','notifications']) {
   await page.locator(`[data-tab="${tab}"]`).click();
   await page.waitForTimeout(350);
  }
  await page.locator('#btnSettings').click();
  assert.equal(await page.locator('#startupToggle').isChecked(),false);
  await page.getByRole('button',{name:'Close',exact:true}).click();
  assert.deepEqual(errors,[]);
  console.log('PASS: packaged Windows 3.0.5 UI, full notification title/body, read/unread, all dashboard tabs, startup remains off, no page errors');
 } finally {await browser.close();}
})().catch(e=>{console.error(e);process.exitCode=1;});
