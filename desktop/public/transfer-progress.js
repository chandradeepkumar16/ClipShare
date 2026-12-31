(() => {
  const host=document.getElementById('liveTransfers');
  host.style.cssText='max-height:180px;overflow-y:auto;padding:0 18px;flex-shrink:0';
  const rows=new Map();let busy=false;
  window.cancelActiveTransfer=async(id,button)=>{
    button.disabled=true;button.textContent='Cancelling…';
    try{
      const r=await fetch('/api/transfers/cancel',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({id})});
      if(!r.ok&&r.status!==404)throw Error((await r.json()).error||'Could not cancel');
      await refresh();
    }catch(e){button.disabled=false;button.textContent='Cancel';if(typeof showToast==='function')showToast(e.message);}
  };
  function render(items){
    const alive=new Set();
    for(const item of items){
      alive.add(item.id);let row=rows.get(item.id);
      if(!row){
        const box=document.createElement('div');box.className='live-transfer';
        box.style.cssText='display:flex;align-items:center;gap:12px;padding:10px 0;border-top:1px solid #ffffff12';
        const info=document.createElement('div');info.style.cssText='flex:1;min-width:0';
        const title=document.createElement('div');title.style.cssText='font-size:13px;color:#fff;overflow:hidden;text-overflow:ellipsis;white-space:nowrap';
        const meter=document.createElement('progress');meter.max=100;meter.style.cssText='width:100%;height:8px;accent-color:#0a84ff';
        const detail=document.createElement('div');detail.style.cssText='font-size:11px;color:#aaa';
        const percent=document.createElement('strong');percent.style.cssText='color:#0a84ff;min-width:42px;font-variant-numeric:tabular-nums';
        const cancel=document.createElement('button');cancel.className='btn btn-ghost';cancel.textContent='Cancel';cancel.onclick=()=>window.cancelActiveTransfer(item.id,cancel);
        info.append(title,meter,detail);box.append(info,percent,cancel);host.appendChild(box);
        row={box,title,meter,detail,percent,cancel};rows.set(item.id,row);
      }
      const pct=Math.min(99,Math.max(0,Math.floor((Number(item.progress)||0)*100)));
      row.title.textContent=`${item.direction==='RECEIVED'?'Receiving':'Sending'} ${item.fileName||'File'}`;
      row.percent.textContent=`${pct}%`;row.meter.value=pct;row.meter.setAttribute('aria-label',`${item.fileName}: ${pct}%`);
      const mb=n=>(Math.max(0,Number(n)||0)/1048576).toFixed(1);
      row.detail.textContent=`${item.peerName||'Device'} · ${mb(item.bytesTransferred)} / ${mb(item.totalBytes)} MB${item.progress>=1?' · Waiting for receiver to finish':''}`;
    }
    for(const [id,row] of rows)if(!alive.has(id)){row.box.remove();rows.delete(id);}
    host.hidden=rows.size===0;
  }
  async function refresh(){if(busy||document.hidden)return;busy=true;try{const r=await fetch('/api/transfers/active',{cache:'no-store'});if(r.ok)render(await r.json());}catch{}finally{busy=false;}}
  setInterval(refresh,500);document.addEventListener('visibilitychange',refresh);refresh();
})();
