// In the Mac app this file stands in for Claude's desktop app: the same functions, answered by mac/main.swift.
{
const call=(op,...a)=>window.webkit.messageHandlers.cabinet.postMessage({op,a}).catch(e=>{throw Error(String(e?.message||e))});
const enc=u=>{let s='';for(let i=0;i<u.length;i+=32768)s+=String.fromCharCode(...u.subarray(i,i+32768));return btoa(s)},dec=s=>Uint8Array.from(atob(s),c=>c.charCodeAt(0));
const fs={
  readFile:async(p,e)=>{const s=await call('read',p);return e==='base64'?s:e?new TextDecoder().decode(dec(s)):dec(s)},
  writeFile:(p,d)=>call('write',p,enc(typeof d==='string'?new TextEncoder().encode(d):d))};
for(const k of ['exists','realpath','mkdir','readdir','stat','rename','copyFile','rm'])fs[k]=(...a)=>call(k,...a.slice(0,2));
const desktop={fs,install:{state:async()=>'installed'},permissions:{state:async()=>localStorage.getItem('pc.root')?'granted':'prompt',manage:()=>call('privacy')},app:{dock:{setIcon:async()=>{}}},
  shell:{openPath:p=>call('openPath',p),showItemInFolder:p=>call('showItem',p),trashItem:p=>call('trash',p)},
  chooseFolder:m=>call('chooseFolder',m),crossref:d=>call('crossref',d),toText:p=>call('toText',p),aiSettings:()=>call('aiSettings')};
const heard={};window.cabinetSaid=(id,t)=>heard[id]?.(t);
const b64=async b=>enc(new Uint8Array(await b.arrayBuffer()));
async function sample(input,o={}){
  const id=crypto.randomUUID?.()||String(Math.random()),M=typeof input==='string'?[{role:'user',content:input}]:input.map(m=>({role:m.role,content:m.content}));
  if(o.images?.length){const m=M.at(-1);m.content=[...await Promise.all(o.images.map(async b=>({type:'image',source:{type:'base64',media_type:b.type,data:await b64(b)}}))),{type:'text',text:m.content}]}
  // follow-up questions send the same pages again; keeping them ready for a few minutes makes those cheaper
  if(M.length>1&&typeof M[0].content==='string')M[0].content=[{type:'text',text:M[0].content,cache_control:{type:'ephemeral'}}];
  const stop=()=>call('stop',id);if(o.signal?.aborted)throw {code:'cancelled',message:'Stopped.'};
  heard[id]=t=>{if(!o.signal?.aborted)o.onText?.({text:t})};o.signal?.addEventListener('abort',stop);
  try{const r=await call('ask',id,M,{quick:!!o.quick,json:!!o.json});if(r.error)throw r.error;return r.ok}finally{delete heard[id];o.signal?.removeEventListener('abort',stop)}
}
sample.limits=async()=>({images:{maxCount:await call('pictures')}});sample.hints=true;
window.claude={use:async n=>n==='desktop'?desktop:n==='sample'?sample:null};
Object.defineProperty(navigator,'clipboard',{value:{writeText:t=>call('copy',t)}});
// the notice about a new version
let later='';
window.cabinetUpdate=v=>{
  if(later===v&&document.getElementById('upd'))return;later=v;document.getElementById('upd')?.remove();
  const d=document.createElement('div'),p=document.createElement('p'),row=document.createElement('div'),b=(t,c,f)=>{const x=document.createElement('button');x.className=c;x.textContent=t;x.onclick=f;row.append(x);return x};
  d.id='upd';d.setAttribute('role','status');p.innerHTML='<strong></strong><br><span>Your papers and notes stay as they are.</span>';p.firstChild.textContent=`Version ${v} is available`;row.className='row';d.append(p,row);
  const say=t=>p.lastChild.textContent=t;
  const go=b('Update','btn pri',async()=>{
    if(window.cabinet?.busy())return say('Papers are still being added. Update when that has finished.');
    go.disabled=true;say('Downloading. The app will close and open again.');
    try{await window.cabinet?.flush();await call('update')}catch(e){go.disabled=false;go.textContent='Try again';say(e.message)}});
  b('What’s new','btn',()=>call('releasePage'));b('Later','btn',()=>d.remove());document.body.append(d)};
const css=document.createElement('style');css.textContent='#upd{position:fixed;right:20px;bottom:20px;z-index:7;width:min(380px,calc(100vw - 40px));background:var(--card);border:1px solid var(--line);border-radius:12px;box-shadow:0 6px 26px #0004;padding:14px 16px;display:grid;gap:12px}';document.head.append(css);
}
