// A window that shows the paper's own pages, where a rectangle is dragged around a formula or figure to cut it out as a picture.
const Crop=(()=>{
let box;
const words=s=>[...new Set((s.toLowerCase().match(/[\p{L}]{4,}|[가-힣]{2,}/gu)||[]))];
async function pageOf(pdf,near,guess){
  const W=words(near.normalize('NFC'));if(W.length<3)return guess;
  const order=[...Array(pdf.numPages)].map((_,i)=>i+1).sort((a,b)=>Math.abs(a-guess)-Math.abs(b-guess));let best=guess,top=0;
  for(const n of order){const t=(await (await pdf.getPage(n)).getTextContent()).items.map(x=>x.str).join(' ').normalize('NFC').toLowerCase(),s=W.filter(w=>t.includes(w)).length/W.length;
    if(s>top){top=s;best=n}if(s>.85)break}
  return best;
}
// near: text around the sentence, at: how far into the paper it is (0 to 1). Resolves {blob,w} or null.
async function open(bytes,{near='',at=0}={}){
  if(!box){box=document.createElement('dialog');box.className='crop';box.setAttribute('aria-label','Crop from the paper');document.body.append(box)}
  box.innerHTML=`<div class="row cb"><button class="btn" id="c-prev">Previous page</button><label>Page <input type="number" id="c-no" min="1" value="1"></label><span id="c-of" class="mute"></span><button class="btn" id="c-next">Next page</button><span class="grow mute sm" id="c-st" role="status">Opening the paper…</span><button class="btn pri" id="c-ok" disabled>Use this picture</button><button class="btn" id="c-no2">Cancel</button></div><div class="cv" id="c-view"><div class="cp" id="c-page"><canvas></canvas><div class="cr" hidden></div></div></div>`;
  const q=s=>box.querySelector(s),st=q('#c-st'),pageEl=q('#c-page'),cv=q('canvas'),cr=q('.cr'),ok=q('#c-ok'),no=q('#c-no');
  let pdf,n=1,r=null,scale=1,turn=0,task=null,done;
  const result=new Promise(f=>done=f);box.showModal();
  const close=v=>{task?.cancel();box.oncancel=null;box.close();done(v);pdf?.destroy()};
  q('#c-no2').onclick=()=>close(null);box.oncancel=e=>{e.preventDefault();close(null)};
  const clear=()=>{r=null;cr.hidden=true;ok.disabled=true};
  async function show(k){
    n=Math.min(pdf.numPages,Math.max(1,k||1));no.value=n;clear();const my=++turn;task?.cancel();
    const pg=await pdf.getPage(n),v1=pg.getViewport({scale:1}),dpr=Math.min(2,devicePixelRatio||1);if(my!==turn)return;
    scale=Math.min(1100,q('#c-view').clientWidth-34)/v1.width;const v=pg.getViewport({scale:scale*dpr});
    cv.width=v.width;cv.height=v.height;pageEl.style.width=v1.width*scale+'px';pageEl.style.height=v1.height*scale+'px';
    task=pg.render({canvasContext:cv.getContext('2d'),viewport:v});await task.promise.catch(()=>{});
    if(my===turn)st.textContent='Drag a box around what you want.';
  }
  let from=null;const xy=e=>{const b=pageEl.getBoundingClientRect();return [Math.min(b.width,Math.max(0,e.clientX-b.left)),Math.min(b.height,Math.max(0,e.clientY-b.top))]};
  pageEl.onpointerdown=e=>{if(e.button)return;e.preventDefault();from=xy(e);try{pageEl.setPointerCapture(e.pointerId)}catch(x){}clear()};
  pageEl.onpointermove=e=>{if(!from)return;const [x,y]=xy(e);r={x:Math.min(x,from[0]),y:Math.min(y,from[1]),w:Math.abs(x-from[0]),h:Math.abs(y-from[1])};cr.hidden=false;Object.assign(cr.style,{left:r.x+'px',top:r.y+'px',width:r.w+'px',height:r.h+'px'})};
  pageEl.onpointerup=pageEl.onpointercancel=()=>{from=null;if(!r||r.w<8||r.h<8)clear();else{ok.disabled=false;ok.focus()}};
  ok.onclick=async()=>{
    ok.disabled=true;const pg=await pdf.getPage(n),k=Math.min(4,2400/(r.w/scale)),f=k/scale,c=document.createElement('canvas');c.width=Math.round(r.w*f);c.height=Math.round(r.h*f);
    const x=c.getContext('2d');x.fillStyle='#fff';x.fillRect(0,0,c.width,c.height);
    await pg.render({canvasContext:x,viewport:pg.getViewport({scale:k,offsetX:-r.x*f,offsetY:-r.y*f})}).promise;
    const w=Math.round(r.w/scale*1.35);c.toBlob(b=>close(b?{blob:b,w}:null),'image/png')};
  try{pdf=await Parse.openPdf(bytes);if(!box.open)return result;q('#c-of').textContent='of '+pdf.numPages;no.max=pdf.numPages;
    q('#c-prev').onclick=()=>show(n-1);q('#c-next').onclick=()=>show(n+1);no.onchange=()=>show(+no.value);
    const g=Math.min(pdf.numPages,Math.max(1,Math.ceil(at*pdf.numPages)));st.textContent='Finding the page…';await show(await pageOf(pdf,near,g));
  }catch(e){st.textContent='The paper could not be opened: '+e.message}
  return result;
}
return {open};
})();
