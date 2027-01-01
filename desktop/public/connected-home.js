/* Nearbind workspace presentation. Existing transfer, consent, pairing and media handlers remain authoritative. */
(() => {
  if (location.search.includes('notch=1')) return;
  document.body.classList.add('connected-home');
  const $=id=>document.getElementById(id);
  const island=$('mainIsland'), header=document.querySelector('.island-bar');
  const paths={menu:'M4 6h16M4 12h16M4 18h16',send:'m22 2-7 20-4-9-9-4 20-7M22 2 11 13',
    clipboard:'M8 5H5v17h14V5h-3M8 2h8v6H8z',files:'M3 7h7l2 2h9v11H3zM3 7V4h7l2 3',
    pc:'M3 3h18v13H3zM8 21h8M12 16v5',phone:'M6 2h12v20H6zM10 18h4',
    photos:'M3 3h18v18H3zM3 17l6-6 5 5 3-3 4 4',devices:'M3 3h12v10H3zM1 16h15M18 9h5v12h-5z',
    activity:'M4 6h16M4 12h10M4 18h7M17 15l3 3-3 3M14 18h6',media:'M9 18V4l11-2v14M9 8l11-2M5 16a3 3 0 1 0 0 6 3 3 0 0 0 0-6M17 14a3 3 0 1 0 0 6 3 3 0 0 0 0-6',
    moon:'M20.6 13.5A9 9 0 0 1 10.5 3.4 9 9 0 1 0 20.6 13.5Z',sun:'M12 2v2M12 20v2M2 12h2M20 12h2M5 5l2 2M17 17l2 2M5 19l2-2M17 7l2-2M16 12a4 4 0 1 1-8 0 4 4 0 0 1 8 0',bell:'M5 17h14l-2-4V8a5 5 0 0 0-10 0v5l-2 4M10 21h4'};
  const icon=name=>`<svg class="home-icon" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="${paths[name]||paths.pc}"/></svg>`;
  const brand=document.querySelector('.island-title');brand.textContent='Nearbind';
  const logo=document.createElement('img');logo.src='/icon.png';logo.alt='';logo.className='home-brand-icon';brand.prepend(logo);
  $('logcatConsole')?.classList.add('hidden');
  let dark=document.documentElement.dataset.theme==='dark';
  const theme=document.createElement('button');theme.id='homeTheme';theme.className='btn home-icon-button';theme.type='button';header.append(theme);
  function applyTheme(){document.documentElement.dataset.theme=dark?'dark':'light';document.body.classList.toggle('home-dark',dark);theme.innerHTML=icon(dark?'sun':'moon');theme.setAttribute('aria-label',dark?'Use light theme':'Use dark theme');theme.setAttribute('aria-pressed',String(dark));}
  theme.onclick=()=>{dark=!dark;try{localStorage.setItem('nearbind-theme',dark?'dark':'light');}catch{}applyTheme();};applyTheme();
  window.addEventListener('storage',e=>{if(e.key==='nearbind-theme'){dark=e.newValue==='dark';applyTheme();}});
  function popup(id,title,contents){const node=document.createElement('dialog');node.id=id;node.className='home-dialog';node.innerHTML=`<div class="home-dialog-heading"><h2>${title}</h2><button class="btn home-icon-button" aria-label="Close ${title}" data-close>✕</button></div>${contents}`;node.querySelector('[data-close]').onclick=()=>node.close();document.body.append(node);return node;}
  const drawer=popup('homeNavigation','Nearbind','<p class="home-muted">App preferences and help</p><button class="home-nav-entry" id="navSettings">Settings</button><button class="home-nav-entry" id="navDiagnostics">Diagnostics / Troubleshooting</button><button class="home-nav-entry" id="navAbout">About</button>');drawer.classList.add('home-navigation');
  const menu=document.createElement('button');menu.id='homeMenu';menu.type='button';menu.className='btn home-icon-button';menu.innerHTML=icon('menu');menu.setAttribute('aria-label','Open navigation menu');menu.setAttribute('aria-haspopup','dialog');menu.setAttribute('aria-expanded','false');header.prepend(menu);
  menu.onclick=()=>{drawer.showModal();menu.setAttribute('aria-expanded','true');};drawer.addEventListener('close',()=>menu.setAttribute('aria-expanded','false'));
  // Legacy tabs stay mounted for the existing click delegation; primary navigation invokes those handlers.
  const legacyTabs=$('islandTabs');legacyTabs.classList.add('home-legacy-tabs');legacyTabs.setAttribute('aria-hidden','true');legacyTabs.querySelectorAll('button').forEach(b=>b.tabIndex=-1);
  const secondary=document.createElement('div');secondary.hidden=true;secondary.id='homeLegacyUtilities';document.body.append(secondary);
  ['btnSettings','btnHeaderScan','btnToggleTerminal'].forEach(id=>{const node=$(id);if(node)secondary.append(node);});
  const notch=$('btnMinimize');if(notch){notch.classList.remove('desktop-only');notch.textContent='Notch';notch.classList.add('home-notch-toggle');}
  const primary=document.createElement('nav');primary.className='home-primary-tabs';primary.setAttribute('aria-label','Main navigation');
  const pages=[['home','Home'],['history','Clipboard'],['photos','Photos'],['devices','Devices'],['transfers','Transfers'],['screen','Screen'],['media','Media'],['calls','Calls'],['notifications','Alerts']];
  for(const [id,label] of pages){const button=document.createElement('button');button.textContent=label;button.dataset.homePage=id;button.onclick=()=>navigate(id);primary.append(button);}header.after(primary);
  const heading=document.createElement('div');heading.className='home-page-heading';heading.innerHTML='<h1 id="homePageTitle"></h1><p id="homePageDescription"></p><nav class="home-context-tabs" id="homeContextTabs" aria-label="More features in this section"></nav>';primary.after(heading);
  const hero=document.createElement('section');hero.className='connected-home-hero';hero.setAttribute('aria-label','Home workspace');
  hero.innerHTML=`<div class="home-send-heading"><h1>Send something</h1><span class="home-muted">Only to the device you choose.</span></div><div class="home-minimal-send"><div class="home-target-field"><label for="homeTargetSelect">Send to</label><select id="homeTargetSelect" aria-label="Send destination"></select></div><button class="home-send-button" id="homeSend">${icon('clipboard')} Send text</button><button class="btn btn-ghost home-file-action" id="homeQuickFiles">${icon('files')} Send files</button></div><p class="home-drop-hint">Or drop files here to send them.</p>`;heading.after(hero);
  const summaries=document.createElement('section');summaries.className='home-summaries';summaries.setAttribute('aria-label','Recent activity');summaries.innerHTML='<div class="home-activity-heading"><h2>Recent activity</h2><div class="home-activity-filters" role="group" aria-label="Filter recent activity"><button data-activity-filter="all" aria-pressed="true">All</button><button data-activity-filter="clipboard" aria-pressed="false">Clipboard</button><button data-activity-filter="file" aria-pressed="false">Files</button></div></div><div id="homeActivityList" aria-live="polite" aria-relevant="additions text"></div>';hero.after(summaries);
  const workspace=document.createElement('section');workspace.className='home-workspace';workspace.innerHTML='<div class="home-bento" id="homeWorkspaceTools"></div><p class="home-muted">Screen sharing and remote input require approval on the device being controlled.</p>';summaries.after(workspace);
  for(const [id,label] of [['screen','Screen & input'],['media','Media controls'],['notifications','Notch & notifications'],['calls','Calls'],['notch','Toggle Windows notch'],['prompts','Saved snippets'],['assets','Images'],['downloads','Downloads folder']]){const b=document.createElement('button');b.className='home-bento-tile';b.textContent=label;b.onclick=()=>id==='notch'?notch?.click():id==='downloads'?openDownloadsFolder():navigate(id);$('homeWorkspaceTools').append(b);}
  const overview=document.createElement('main');overview.className='home-overview';overview.setAttribute('aria-label','Home');heading.after(overview);overview.append(hero,summaries);overview.after(workspace);
  const mediaEmpty=document.createElement('p');mediaEmpty.className='home-media-empty';mediaEmpty.textContent='No media is playing. Start playback on your PC or a connected device to use these controls.';$('mediaIslandCard').after(mediaEmpty);
  const mediaCard=$('mediaIslandCard');
  mediaCard.innerHTML='<div class="home-media-heading"><button id="mediaArtBox" class="home-media-art" aria-label="Focus playing browser tab">♪</button><div class="home-media-track"><div class="home-media-eyebrow">NOW PLAYING</div><h2 id="mediaTitle"></h2><p id="mediaArtist"></p><label for="mediaSession">Playback source</label><select id="mediaSession" aria-label="Playback source"></select></div></div><div class="home-media-timeline"><span id="mediaElapsed">0:00</span><input id="mediaTimeline" aria-label="Playback position" type="range" min="0" max="1" value="0" step="1"><span id="mediaDuration">0:00</span></div><div class="home-media-buttons"><button class="btn btn-ghost" data-media="seek_-10" aria-label="Back 10 seconds">−10</button><button class="btn btn-ghost" data-media="prev" aria-label="Previous">⏮</button><button class="btn btn-primary" id="btnMediaPlay" data-media="playpause" aria-label="Play or pause">▶</button><button class="btn btn-ghost" data-media="next" aria-label="Next">⏭</button><button class="btn btn-ghost" data-media="seek_10" aria-label="Forward 10 seconds">+10</button></div><div class="home-media-volume"><button class="btn btn-ghost" id="mediaMute" aria-label="Mute playback">Mute</button><label for="mediaVolume">Volume</label><input id="mediaVolume" type="range" min="0" max="100" value="100" aria-label="Playback volume"><span id="mediaVolumeLabel">100%</span></div><p id="mediaCapability" class="home-muted" role="status"></p>';
  const mediaLayout=document.createElement('div');mediaLayout.className='home-media-layout';mediaCard.before(mediaLayout);mediaLayout.append(mediaCard);
  const mediaAside=document.createElement('aside');mediaAside.className='home-media-aside';mediaAside.innerHTML='<section class="home-media-info"><div class="home-media-info-icon">⌘</div><div><h2>Playback, in sync</h2><p>Control this session here, from the Notch, or from your paired phone.</p></div><div class="home-media-sync"><span class="home-media-live-dot"></span><span id="mediaSyncState">Waiting for playback</span></div></section><section class="home-media-info"><h3>Quick controls</h3><p>Use the timeline to jump to a moment. The volume slider controls this browser session when the browser bridge is connected, and Windows output otherwise.</p><div class="home-media-shortcuts"><span>−10 sec</span><span>Play / pause</span><span>+10 sec</span></div></section><section class="home-media-info home-media-bridge"><h3>Browser connection</h3><p id="mediaBridgeState" role="status"></p><button class="btn btn-ghost" id="mediaBridgeHelp">Set up browser media</button></section>';
  mediaLayout.append(mediaAside);
  let mediaSnapshot=null,mediaAnchor=null,mediaAnchorAt=0,mediaAnchorSession='',allowTimelineReset=false,volumeTimer=0;
  const clock=seconds=>`${Math.floor(Math.max(0,seconds||0)/60)}:${String(Math.floor(Math.max(0,seconds||0)%60)).padStart(2,'0')}`;
  mediaCard.querySelectorAll('[data-media]').forEach(b=>b.onclick=()=>controlMedia(b.dataset.media,undefined,undefined,mediaSnapshot?.sessionId));
  $('mediaTimeline').oninput=e=>{$('mediaElapsed').textContent=clock(Number(e.target.value));};
  $('mediaTimeline').onchange=e=>{allowTimelineReset=true;mediaAnchor=Number(e.target.value);mediaAnchorAt=Date.now();controlMedia('seek_to',undefined,mediaAnchor,mediaSnapshot?.sessionId);};
  $('mediaVolume').oninput=e=>{const value=Number(e.target.value);$('mediaVolumeLabel').textContent=`${value}%`;clearTimeout(volumeTimer);volumeTimer=setTimeout(()=>controlMedia('set_media_volume',value/100,undefined,mediaSnapshot?.sessionId),110);};
  $('mediaMute').onclick=()=>controlMedia(mediaSnapshot?.muted?'unmute':'mute',undefined,undefined,mediaSnapshot?.sessionId);
  $('mediaSession').onchange=e=>controlMedia('select_session',undefined,undefined,e.target.value);
  $('mediaArtBox').onclick=()=>{if(mediaSnapshot?.sourceType==='extension')controlMedia('focus_tab',undefined,undefined,mediaSnapshot.sessionId);};
  mediaEmpty.after(mediaLayout);
  const bridgeHelp=popup('homeBridgeHelp','Browser media setup','<p>The browser bridge shares playback title, artwork and controls with Nearbind on Windows, the Notch and your paired phone.</p><ol><li>Open your browser’s Extensions page.</li><li>Enable Developer mode and choose Load unpacked.</li><li>Select the browser-extension folder beside NearBind.exe, then refresh your video tab.</li></ol><p class="home-muted">For this installation: E:\\NearBind\\test\\browser-extension. The prepared package is also in E:\\NearBind\\test\\media-bridge-1.1.1.</p>');
  $('mediaBridgeHelp').onclick=()=>bridgeHelp.showModal();
  window.nearbindRenderMedia=m=>{
    mediaSnapshot=m;
    $('mediaBridgeState').textContent=m.extensionConnected?'Browser bridge connected · controls also available on your paired phone.':'Browser bridge not connected. Install it for video details and precise browser controls.';
    const sessionSelect=$('mediaSession'),sessionList=m.sessions||[];
    const signature=JSON.stringify(sessionList.map(s=>[s.sessionId,s.title,s.browserOrApp]));
    if(sessionSelect.dataset.signature!==signature){sessionSelect.replaceChildren();for(const s of sessionList){const o=document.createElement('option');o.value=s.sessionId;o.textContent=`${s.browserOrApp||s.app||'Media'} · ${s.title}`;sessionSelect.append(o);}sessionSelect.dataset.signature=signature;}
    sessionSelect.value=m.sessionId||'';
    const seek=Boolean(m.canSeek)&&m.duration>0;
    $('mediaTimeline').disabled=!seek;$('mediaTimeline').max=String(Math.max(1,m.duration||0));
    const now=Date.now(),sameSession=mediaAnchorSession===m.sessionId;
    let position=Math.max(0,Number(m.currentTime)||0);
    if(m.playing&&sameSession&&mediaAnchor!==null&&!allowTimelineReset){const projected=mediaAnchor+Math.max(0,now-mediaAnchorAt)/1000*(m.playbackRate||1);const sampled=position+Math.max(0,now-(Number(m.updated)||now))/1000*(m.playbackRate||1);position=sampled<projected&&projected-sampled<2?projected:sampled;}
    if(!m.playing||!sameSession||allowTimelineReset||!mediaAnchor){mediaAnchor=position;mediaAnchorAt=now;mediaAnchorSession=m.sessionId;allowTimelineReset=false;}else{mediaAnchor=position;mediaAnchorAt=now;}
    if(document.activeElement!==$('mediaTimeline'))$('mediaTimeline').value=String(position);
    $('mediaElapsed').textContent=clock(position);$('mediaDuration').textContent=clock(m.duration);
    for(const action of ['seek_-10','seek_10'])mediaCard.querySelector(`[data-media="${action}"]`).disabled=!seek;
    for(const action of ['prev','next'])mediaCard.querySelector(`[data-media="${action}"]`).disabled=m.canNextPrev===false;
    $('mediaMute').textContent=m.muted?'Unmute':'Mute';$('mediaMute').setAttribute('aria-pressed',String(Boolean(m.muted)));
    if(document.activeElement!==$('mediaVolume'))$('mediaVolume').value=String(m.volume??100);
    $('mediaVolumeLabel').textContent=`${Math.round(m.volume??100)}%`;
    $('mediaVolume').disabled=m.canControlVolume===false;
    $('mediaCapability').textContent=m.sourceType==='audio'?'Windows audio fallback · install the browser bridge for artwork and seeking.':m.playing?'Playing · controls stay in sync across devices.':'Paused';
    $('mediaSyncState').textContent=m.playing?'Playing · synced across devices':m.hasMedia?'Paused · ready to resume':'Waiting for playback';
  };
  setInterval(()=>{const m=mediaSnapshot;if(!m?.playing||!m.duration||document.activeElement===$('mediaTimeline'))return;const elapsed=Math.min(m.duration,(mediaAnchor||0)+Math.max(0,Date.now()-mediaAnchorAt)/1000*(m.playbackRate||1));$('mediaElapsed').textContent=clock(elapsed);$('mediaTimeline').value=String(elapsed);},250);
  const diagnostics=popup('homeDiagnostics','Diagnostics','<p class="home-muted">Use the same local network, allow Nearbind through Windows Firewall, or add a device by IP using port 52520. Pairing and remote sessions require approval.</p><div class="home-dialog-actions"><button class="btn btn-ghost" id="diagnosticsDevices">Open Devices / Add IP</button><button class="btn btn-ghost" id="diagnosticsScan">Rescan network</button><button class="btn btn-ghost" id="diagnosticsLogs">Show activity logs</button></div>');
  const about=popup('homeAbout','About Nearbind','<p>Nearbind · 3.0.18</p><p class="home-muted">Clipboard, files and screens across your trusted devices.</p><a href="https://chandradeepkumar16.github.io/NearBind/privacy.html" target="_blank" rel="noreferrer">Privacy policy</a>');
  $('navSettings').onclick=()=>{drawer.close();openSettingsModal();};$('navDiagnostics').onclick=()=>{drawer.close();diagnostics.showModal();};$('navAbout').onclick=()=>{drawer.close();about.showModal();};
  $('diagnosticsDevices').onclick=()=>{diagnostics.close();navigate('devices');};$('diagnosticsScan').onclick=()=>scanForDevices($('diagnosticsScan'));$('diagnosticsLogs').onclick=()=>{diagnostics.close();toggleTerminalDrawer();};
  const labels={home:'Home',history:'Clipboard & send',photos:'Screenshots & photos',devices:'Devices & private group',transfers:'Transfers',screen:'Screen & input',media:'Media controls',notifications:'Notch & notifications',calls:'Calls',prompts:'Snippets',assets:'Images',workspace:'Workspace tools'};
  const descriptions={devices:'Connected and saved devices, with their status and actions.',screen:'Choose a trusted phone to view. To control this PC, open View desktop or Trackpad on Android.',transfers:'Live progress, cancellation and completed transfers.',media:'Playback controls for the current media session.'};
  const tab=id=>document.querySelector(`.island-tab[data-tab="${id}"]`)?.click();
  function showPage(id){
    island.dataset.homePage=id;const search=$('islandSearch');if(search){search.placeholder=id==='history'?'Search history…':'Search this section…';search.setAttribute('aria-label',id==='history'?'Search history':'Search this section');}const banner=$('incomingNotificationPrompt');if(banner&&id!=='notifications')banner.style.display='none';$('homePageTitle').textContent=labels[id]||id;$('homePageDescription').textContent=descriptions[id]||'';
    primary.querySelectorAll('button').forEach(b=>{b.classList.toggle('active',b.dataset.homePage===id);if(b.dataset.homePage===id)b.setAttribute('aria-current','page');else b.removeAttribute('aria-current');});
    $('homeContextTabs').replaceChildren();const context=['history','prompts','assets'].includes(id)?[['history','Clipboard'],['prompts','Snippets'],['assets','Images']]:['notifications','calls'].includes(id)?[['notifications','Notifications'],['calls','Calls']]:[];
    for(const [page,label] of context){const b=document.createElement('button');b.className='btn btn-ghost';b.textContent=label;b.onclick=()=>navigate(page);b.setAttribute('aria-pressed',String(page===id));$('homeContextTabs').append(b);}
    $('islandBody').scrollTop=0;
  }
  function navigate(id){if(id==='screen')tab('devices');else if(!['home','media','workspace'].includes(id))tab(id);showPage(id);}
  legacyTabs.addEventListener('click',event=>{const b=event.target.closest('.island-tab');if(b)showPage(b.dataset.tab);});
  $('homeQuickFiles').onclick=()=>openFiles();
  let targets=[],selectedId='',hasChosen=false;
  try{selectedId=localStorage.getItem('nearbind-target')||'';}catch{}
  const selected=()=>targets.find(d=>d.id===selectedId&&d.online!==false);
  const recipient=()=>selectedId==='__all__'?`All connected (${targets.filter(d=>d.online!==false&&d.trusted).length})`:selected()?.name||'Choose device';
  const setTarget=id=>{selectedId=id;hasChosen=true;if(id&&id!=='__all__')try{localStorage.setItem('nearbind-target',id);}catch{}refreshTargetView();};
  function refreshTargetView(){
    const select=$('homeTargetSelect');select.replaceChildren();const empty=document.createElement('option');empty.value='';empty.textContent='Choose device';select.append(empty);
    for(const device of targets.filter(d=>d.trusted&&d.online!==false)){const option=document.createElement('option');option.value=device.id;option.textContent=device.name||'Device';select.append(option);}
    const all=document.createElement('option');all.value='__all__';all.textContent='All connected · confirm before sending';select.append(all);select.value=selectedId;
    $('homeSend').disabled=!selected()&&selectedId!=='__all__';

    if($('homeSendRecipient'))$('homeSendRecipient').textContent='Sending to: '+recipient();
  }
  $('homeTargetSelect').onchange=e=>setTarget(e.target.value);
  const send=popup('homeSendDialog','Send text','<button class="btn btn-ghost" id="homeSendRecipient"></button><textarea id="homeMessage" aria-label="Text to send" placeholder="Write or paste text and links…"></textarea><p id="homeSendStatus" role="status"></p><div class="home-dialog-actions"><button class="btn btn-primary" id="homeSendText">Send text</button></div>');
  function openSend(device){if(device)setTarget(device.id);if(!selected()&&selectedId!=='__all__'){$('homeTargetSelect').focus();showToast('Choose a connected trusted device first');return;}$('homeSendRecipient').textContent='Sending to: '+recipient();$('homeSendStatus').textContent='';send.showModal();}
  window.nearbindOpenSend=openSend;$('homeSend').onclick=()=>openSend();$('homeSendRecipient').onclick=()=>{send.close();navigate('home');$('homeTargetSelect').focus();};
  async function confirmAll(){return selectedId!=='__all__'||window.confirm('Send this content to ALL connected trusted devices?');}
  $('homeSendText').onclick=async()=>{
    const text=$('homeMessage').value;if(!text.trim()||(!selected()&&selectedId!=='__all__'))return;if(!await confirmAll())return;
    const device=selected();const button=$('homeSendText');button.disabled=true;$('homeSendStatus').textContent='Sending…';
    try{const response=await fetch(selectedId==='__all__'?'/api/send-all':'/api/send-direct',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(device?{targetId:device.id,text}:{text})});const result=await response.json();const ok=response.ok&&(device?result.success:result.sent>0);$('homeSendStatus').textContent=ok?'Sent to '+recipient():'Failed · '+(result.error||'No connected device acknowledged the send');if(ok)$('homeMessage').value='';}catch{$('homeSendStatus').textContent='Failed · check device connection';}finally{button.disabled=false;}
  };
  async function chooseFiles(folder=false){if(!selected()&&selectedId!=='__all__')return;if(!await confirmAll())return;const target=selected();send.close();if(!folder){pickAndSendFileToTarget(target?{targetId:target.id,name:target.name}:{});return;}
    const input=document.createElement('input');input.type='file';input.multiple=true;input.webkitdirectory=true;input.onchange=async()=>{let ok=0;for(const file of input.files){const form=new FormData();form.append('file',file);if(target)form.append('targetId',target.id);try{const res=await fetch('/api/send-file-to-device',{method:'POST',body:form});if(res.ok&&(await res.json()).status==='ok')ok++;}catch{}}showToast(`Sent ${ok} of ${input.files.length} folder files`);};input.click();}
  const files=popup('homeFilesDialog','Send files','<p id="homeFilesRecipient"></p><div class="home-dialog-actions"><button class="btn btn-primary" id="homePickFiles">Choose files</button><button class="btn btn-ghost" id="homePickFolder">Choose folder</button></div>');
  function openFiles(){if(!selected()&&selectedId!=='__all__'){showToast('Choose a connected trusted device first');return;}$('homeFilesRecipient').textContent='Sending to: '+recipient();files.showModal();}
  $('homePickFiles').onclick=()=>{files.close();chooseFiles();};$('homePickFolder').onclick=()=>{files.close();chooseFiles(true);};
  const detail=popup('homeDeviceDetails','Device details','<p id="homeDeviceStatus"></p><div class="home-dialog-actions" id="homeDeviceActions"></div>');
  function openDevice(device){const index=targets.findIndex(item=>item.id===device.id);if(index<0)targets.push(device);else targets[index]=device;if(device.trusted&&device.online!==false)setTarget(device.id);detail.querySelector('h2').textContent=device.name||'Device';$('homeDeviceStatus').textContent=`${device.online===false?'Offline':'Connected'} · ${device.os||'Device'} · ${device.address||device.host||'Unknown IP'}:${device.port||52520}`;const box=$('homeDeviceActions');box.replaceChildren();
    const action=(label,fn,disabled=false)=>{const b=document.createElement('button');b.className='btn btn-ghost';b.textContent=label;b.disabled=disabled;b.onclick=fn;box.append(b);};
    const offline=device.online===false;
    action('Send Text',()=>{detail.close();openSend(device);},offline||!device.trusted);
    action('Send Image / File',()=>{detail.close();setTarget(device.id);openFiles();},offline||!device.trusted);
    action('Ping',async()=>{const res=await fetch('/api/ring-device',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({targetId:device.id})});showToast(res.ok?'Ping sent':'Ping failed');},offline||!device.trusted);
    action(device.trusted?'Remove trust':'Trust / Pair',async()=>{if(device.trusted&&!confirm('Remove trust for '+device.name+'?'))return;detail.close();await pairAction(device.trusted?'/api/pair/revoke':'/api/pair/invite',device.trusted?{peerId:device.id}:{peerId:device.id});navigate('devices');});
    detail.showModal();
  }
  $('islandBody').addEventListener('click',event=>{if(event.target.closest('button,input,select,textarea'))return;const card=event.target.closest('[data-device-id]');const d=card&&(card.dataset.deviceRecord?JSON.parse(card.dataset.deviceRecord):targets.find(d=>d.id===card.dataset.deviceId));if(d)openDevice(d);});
  let busy=false,deviceSignature='';
  async function refreshDevices(){if(busy)return;busy=true;try{
    const [self,response,members]=await Promise.all([fetch('/api/ping').then(r=>r.json()),fetch('/api/devices').then(r=>r.json()),fetch('/api/group/members').then(r=>r.ok?r.json():[]).catch(()=>[])]);
    if(!Array.isArray(response))return;targets=[...response,...(Array.isArray(members)?members:[]).filter(m=>m.id!==self.id&&!response.some(d=>d.id===m.id)).map(m=>({...m,trusted:true}))];
    if(!hasChosen&&!selectedId){selectedId=targets.find(d=>d.trusted&&d.online!==false)?.id||'';}
    const signature=JSON.stringify([targets.map(d=>[d.id,d.name,d.os,d.trusted,d.online,d.address,d.port]),selectedId]);if(signature===deviceSignature)return;deviceSignature=signature;
    refreshTargetView();
  }catch{}finally{busy=false;}}
  let summaryBusy=false,lastSummary='',activityItems=[],activityFilter='all';
  const activityTime=value=>{const number=Number(value);return Number.isFinite(number)&&number>0?number:(Date.parse(value)||0);};
  function renderActivity(){
    const list=$('homeActivityList');list.replaceChildren();
    summaries.querySelectorAll('[data-activity-filter]').forEach(button=>button.setAttribute('aria-pressed',String(button.dataset.activityFilter===activityFilter)));
    const visible=activityItems.filter(item=>activityFilter==='all'||item.kind===activityFilter).slice(0,12);
    if(!visible.length){const empty=document.createElement('p');empty.className='home-activity-empty';empty.textContent=activityFilter==='clipboard'?'Copied and received text will appear here.':activityFilter==='file'?'Your file transfers will appear here.':'Your clipboard and file activity will appear here.';list.append(empty);return;}
    for(const entry of visible){
      const item=entry.item;const row=document.createElement('article');row.className='home-activity-row';row.dataset.kind=entry.kind;
      const glyph=document.createElement('span');glyph.className='home-activity-icon';glyph.innerHTML=icon(entry.kind==='clipboard'?'clipboard':'files');
      const info=document.createElement('div');info.className='home-activity-info';const title=document.createElement('div');title.className='home-activity-title';title.textContent=entry.kind==='clipboard'?item.text:item.fileName||'File';
      const metadata=document.createElement('div');metadata.className='home-activity-meta';
      metadata.textContent=entry.kind==='clipboard'?['Clipboard',item.senderName,entry.time?timeAgo(entry.time):''].filter(Boolean).join(' · '):[item.direction==='SENT'?'Sent':'Received',item.peerName,item.status==='FAILED'?'Failed':item.status==='CANCELLED'?'Cancelled':'',entry.time?timeAgo(entry.time):''].filter(Boolean).join(' · ');
      info.append(title,metadata);const actions=document.createElement('div');actions.className='home-activity-actions';
      const button=(label,run)=>{const b=document.createElement('button');b.className='btn btn-ghost';b.textContent=label;b.onclick=run;actions.append(b);};
      if(entry.kind==='clipboard'){
        button('Copy',()=>navigator.clipboard.writeText(item.text).then(()=>showToast('Copied')).catch(()=>showToast('Could not access clipboard')));
        button('Send',()=>{openSend();$('homeMessage').value=item.text;});
      }else button('View',()=>navigate('transfers'));
      row.append(glyph,info,actions);list.append(row);
    }
  }
  summaries.querySelectorAll('[data-activity-filter]').forEach(button=>button.onclick=()=>{activityFilter=button.dataset.activityFilter;renderActivity();});
  async function refreshSummaries(){if(summaryBusy)return;summaryBusy=true;try{
    const [clips,state]=await Promise.all([fetch('/api/clipboard-history').then(r=>r.json()),fetch('/api/notch-state').then(r=>r.json())]);
    const clipItems=Array.isArray(clips)?clips:[],transfers=Array.isArray(state.transferHistory)?state.transferHistory:[];const signature=JSON.stringify([clipItems,transfers]);if(signature===lastSummary)return;lastSummary=signature;
    activityItems=[...clipItems.map(item=>({kind:'clipboard',item,time:activityTime(item.time)})),...transfers.map(item=>({kind:'file',item,time:activityTime(item.timestamp||item.time)}))].sort((a,b)=>b.time-a.time);
    renderActivity();
  }catch{}finally{summaryBusy=false;}}
  hero.addEventListener('dragover',e=>{e.preventDefault();hero.classList.add('home-drop-active');});hero.addEventListener('dragleave',()=>hero.classList.remove('home-drop-active'));
  hero.addEventListener('drop',async e=>{e.preventDefault();e.stopPropagation();hero.classList.remove('home-drop-active');if(!selected()&&selectedId!=='__all__'){showToast('Choose a destination before dropping files');return;}if(!await confirmAll())return;const target=selected();for(const file of e.dataTransfer.files){const fd=new FormData();fd.append('file',file);if(target)fd.append('targetId',target.id);const response=await fetch('/api/send-file-to-device',{method:'POST',body:fd});showToast(response.ok?'File transfer completed':'File transfer failed');}});
  refreshDevices();refreshSummaries();setInterval(refreshDevices,3000);setInterval(refreshSummaries,2500);renderIsland();showPage('home');
})();
