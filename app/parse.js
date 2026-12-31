// Turns a paper into numbered sentences and sections. Taken from the owner's "논문 질문 리더" page.
const Parse=(()=>{
const MATH=/\\\[[\s\S]*?\\\]|\\\([\s\S]*?\\\)/g;
// $...$ counts as math only when it looks like it, so "$5 and $10" stays text
const dollars=s=>s.replace(/\$\$([\s\S]+?)\$\$/g,'\\[$1\\]').replace(/\$([^$\n]+?)\$/g,(m,x)=>/[\\^_{}=]/.test(x)||/^\s*[A-Za-z]\s*$/.test(x)?'\\('+x+'\\)':m);
const ABBR=/(?:\b(?:al|e\.g|i\.e|cf|Figs?|Eqs?|Secs?|vs|Dr|Prof|Mr|Ms|St|Nos?|pp?|resp|approx|Ch|Vol|Thm|Prop|Assn|App)|\b[A-Z])\.$/;
function sentences(t){
  const m=[];t=t.replace(MATH,x=>{m.push(x);return '\u0001'+(m.length-1)+'\u0002'});
  const out=[];let from=0;const re=/[.?!]["”’)\]⁰¹²³⁴-⁹]*\s+(?=["“‘(\[]?[A-Z가-힣\u0001])/g;let k;
  while(k=re.exec(t)){const s=t.slice(from,re.lastIndex).trim();if(ABBR.test(s))continue;out.push(s);from=re.lastIndex}
  out.push(t.slice(from).trim());
  return out.filter(Boolean).map(s=>s.replace(/\u0001(\d+)\u0002/g,(_,i)=>m[i]));
}
const ROM=['','I','II','III','IV','V','VI','VII','VIII','IX','X','XI','XII','XIII','XIV','XV'];
const KEY=/^(abstract|introduction|conclusions?|concluding remarks|discussion|references|bibliography|acknowledge?ments?|(online )?appendix\b.{0,60}|초록|국문\s?초록|요약|서론|결론|맺음말|참고\s?문헌|부록.{0,30})$/i;
// raw: [{t, gap, ev, big, note}]  ev: true/false = heading-like font in the PDF, undefined = plain text
function build(raw){
  const lines=[],secs=[];let next=1,buf=[],notes=[];
  const flush=()=>{if(!buf.length)return;let t=buf[0];for(const b of buf.slice(1))t=/[A-Za-z]-$/.test(t)&&/^[a-z]/.test(b)?t.slice(0,-1)+b:t+' '+b;
    buf=[];sentences(t.replace(/\s+/g,' ').trim()).forEach((s,i)=>{if(s.length<4&&lines.length&&i)lines[lines.length-1].t+=' '+s;else lines.push({t:s,k:'t',p:i?0:1})})};
  const dump=()=>{flush();if(notes.length){const n=notes;notes=[];let cur='';for(const x of n){if(cur&&/^([\d⁰¹²³⁴-⁹]{1,3}|[*†‡])\s?\S/.test(x)&&/[.)]$/.test(cur)){lines.push({t:cur,k:'n',p:1});cur=x}else cur=/[a-z]-$/.test(cur)?cur.slice(0,-1)+x:(cur?cur+' ':'')+x}if(cur)lines.push({t:cur,k:'n',p:1})}};
  const sec=t=>{dump();if(!secs.length&&lines.length)secs.push({t:'Title & authors',s:0});secs.push({t,s:lines.length})};
  const level=r=>{
    const t=r.t;if(t.length>110)return 0;
    if(KEY.test(t.replace(/[\s.:]+$/,'').replace(/^(\d+|[IVX]+)\.?\s+/,''))&&(r.ev!==false||r.gap)){const n=t.match(/^(\d+)/);if(n)next=+n[1]+1;return 1}
    if(/[.,;]$/.test(t)||r.ev===false||t.split(/\s+/).length>16)return 0;
    if(/^(\d{1,2}|[A-Z])(\.\d{1,2})+\.?\s+[A-Z가-힣]/.test(t))return 2;
    let m=t.match(/^(\d{1,2})[.)]?\s+[A-Z가-힣]/);if(m&&(+m[1]===next||(next===1&&m[1]==='0'))){next=+m[1]+1;return 1}
    m=t.match(/^([IVX]+)\.\s+\S/);if(m&&m[1]===ROM[next]){next++;return 1}
    if(r.big&&secs.length&&next===1&&/[A-Za-z가-힣]{3}/.test(t))return 1;
    return r.ev&&r.gap&&t.length>3&&secs.length&&/^[A-Z가-힣]/.test(t)&&t.split(/\s+/).length<10?2:0};
  for(const r of raw){
    r.t=r.t.trim();if(!r.t)continue;
    if(r.note){notes.push(r.t);continue}
    const ab=!secs.length&&r.t.match(/^(abstract|초록|요약)\s*[.:—–-]+\s*(.+)/i);
    if(ab){sec(ab[1]);buf.push(ab[2]);continue}
    const lv=r.lv||level(r);
    if(lv===1){sec(r.t);continue}
    if(lv===2){flush();lines.push({t:r.t,k:'h',p:1});continue}
    if(r.gap)flush();buf.push(r.t);
  }
  dump();
  if(!secs.length)secs.push({t:'Full text',s:0});
  let S=secs.filter((s,i)=>s.s<(secs[i+1]?secs[i+1].s:lines.length));
  if(!S.length)S=[{t:'Full text',s:0}];
  if(S.length===1&&lines.length>70){S=[];let last=-99;lines.forEach((l,i)=>{if(!i||(l.p&&i-last>=40)){S.push({t:'Part '+(S.length+1),s:i});last=i}})}
  S[0].s=0;return {lines,secs:S};
}
function fromText(s){
  s=s.replace(/\r/g,'');
  if(/\\(section|begin\{document\})/.test(s)){
    s=s.replace(/(^|[^\\])%.*$/gm,'$1').replace(/[\s\S]*?\\begin\{document\}/,'').replace(/\\end\{document\}[\s\S]*/,'')
     .replace(/\\begin\{abstract\}/g,'\n\n\\section{Abstract}\n').replace(/\\end\{abstract\}/g,'\n\n')
     .replace(/\\begin\{(equation|align|gather|multline)(\*?)\}([\s\S]*?)\\end\{\1\2\}/g,(_,e,x,b)=>'\\['+(e==='align'?'\\begin{aligned}'+b+'\\end{aligned}':e==='equation'?b:'\\begin{gathered}'+b+'\\end{gathered}').replace(/\\(label|tag)\{[^}]*\}|\\(nonumber|notag)\b/g,'').replace(/\n+/g,' ')+'\\]')
     .replace(/\\maketitle|\\(label|vspace|hspace)\*?\{[^}]*\}/g,'').replace(/\\(emph|textbf|textit)\{([^{}]*)\}/g,'$2')
     .replace(/\\section\*?\{([^{}]*)\}/g,'\n\n\u00031$1\n\n').replace(/\\(sub)+section\*?\{([^{}]*)\}/g,'\n\n\u00032$2\n\n');
  }
  s=dollars(s).replace(/\\\[[\s\S]*?\\\]/g,m=>m.replace(/\s*\n\s*/g,' '));
  const L=s.split('\n'),full=L.filter(x=>x.trim());
  const soft=/\n\s*\n/.test(s)||full.filter(x=>/[a-z가-힣,]$/.test(x.trim())&&x.length>40).length>full.length*.3;
  let gap=true;const raw=[];
  for(const x of L){if(!x.trim()){gap=true;continue}
    const h=x.match(/^\u0003([12])(.*)/),m=x.match(/^(#{1,4})\s+(.*)/);
    raw.push(h?{t:h[2],gap:true,lv:+h[1]}:m?{t:m[2],gap:true,lv:m[1].length>2?2:1}:{t:x,gap:gap||!soft});gap=!!(h||m)}
  return build(raw);
}
// The fingerprints are the ones cdnjs publishes, so a changed file would not run.
const script=(u,sum)=>new Promise((ok,no)=>{const s=document.createElement('script');s.integrity=sum;s.crossOrigin='anonymous';s.src=u;s.onload=ok;s.onerror=()=>no(Error('The PDF reader could not load. Check your internet connection.'));document.head.append(s)});
const UP={0:'⁰',1:'¹',2:'²',3:'³',4:'⁴',5:'⁵',6:'⁶',7:'⁷',8:'⁸',9:'⁹',n:'ⁿ',i:'ⁱ','+':'⁺','-':'⁻','−':'⁻'},DN={0:'₀',1:'₁',2:'₂',3:'₃',4:'₄',5:'₅',6:'₆',7:'₇',8:'₈',9:'₉',i:'ᵢ',j:'ⱼ',t:'ₜ',n:'ₙ',k:'ₖ',m:'ₘ',s:'ₛ',p:'ₚ',x:'ₓ',a:'ₐ',e:'ₑ',o:'ₒ',h:'ₕ',l:'ₗ',r:'ᵣ',u:'ᵤ',v:'ᵥ','+':'₊','-':'₋','−':'₋'};
const small=(t,up)=>{const M=up?UP:DN,c=[...t.trim()];return c.every(x=>M[x])?c.map(x=>M[x]).join(''):(up?'^':'_')+(c.length>1?`{${t.trim()}}`:t.trim())};
async function thumb(pdf){try{const pg=await pdf.getPage(1),v0=pg.getViewport({scale:1}),v=pg.getViewport({scale:224/v0.width}),c=document.createElement('canvas');c.width=v.width;c.height=v.height;
  const x=c.getContext('2d');x.fillStyle='#fff';x.fillRect(0,0,c.width,c.height);await pg.render({canvasContext:x,viewport:v}).promise;return c.toDataURL('image/jpeg',.7)}catch(e){return ''}}
async function openPdf(buf){
  if(!window.pdfjsLib){const b='https://cdnjs.cloudflare.com/ajax/libs/pdf.js/3.11.174/';await script(b+'pdf.min.js','sha512-q+4liFwdPC/bNdhUpZx6aXDx/h77yEQtn4I1slHydcbZK34nLaR3cAeYSJshoxIOq3mjEf7xJE8YWIUHMn+oCQ==');await script(b+'pdf.worker.min.js','sha512-BbrZ76UNZq5BhH7LL7pn9A4TKQpQeNCHOo65/akfelcIBbcVvYWOFQKPXIrykE3qZxYjmDX573oa4Ywsc7rpTw==')}
  return pdfjsLib.getDocument({data:buf,isEvalSupported:false,disableFontFace:true}).promise;
}
async function fromPdf(buf,say){
  const pdf=await openPdf(buf);
  const info=(await pdf.getMetadata().catch(()=>null))?.info||{},pic=await thumb(pdf);
  const pages=[],size={},font={};
  for(let n=1;n<=pdf.numPages;n++){
    say(`Reading page ${n} of ${pdf.numPages}`);
    const pg=await pdf.getPage(n),H=pg.view[3]-pg.view[1],L=[];let c=null;
    for(const it of (await pg.getTextContent()).items){
      if(!it.str)continue;const x=it.transform[4],y=it.transform[5],z=Math.hypot(it.transform[2],it.transform[3])||it.height||10;
      if(!it.str.trim()){if(c&&!c.t.endsWith(' '))c.t+=' ';continue}
      if(!c||Math.abs(y-c.y)>Math.max(c.z,z)*.6||x<c.r-c.z*3){c={t:'',x,y,z,r:x,H,f:{}};L.push(c)}
      if(c.t&&x-c.r>z*.18&&!/\s$/.test(c.t))c.t+=' ';
      if(z>c.z*1.2&&/^\s*\d{1,3}\s*$/.test(c.t)&&c.y>y)c.t=small(c.t,true)+' ';
      const dy=y-c.y,tiny=c.t&&z<c.z*.82&&it.str.trim().length<12;if(z>c.z){c.z=z;c.y=y}
      c.t+=tiny&&dy>c.z*.15?small(it.str,true):tiny&&dy<-c.z*.05?small(it.str,false):it.str;c.r=x+it.width;c.f[it.fontName]=(c.f[it.fontName]||0)+it.str.length;
      const k=Math.round(z*2)/2;size[k]=(size[k]||0)+it.str.length;font[it.fontName]=(font[it.fontName]||0)+it.str.length;
    }
    pages.push(L.filter(l=>l.t.trim()));
  }
  const top=o=>Object.entries(o).sort((a,b)=>b[1]-a[1])[0]?.[0],body=+top(size),bf=top(font);
  if(!body||pages.flat().reduce((a,l)=>a+l.t.length,0)<pdf.numPages*60)return {lines:[],secs:[],title:'',info,pic,scan:true};
  const norm=l=>l.t.replace(/\d+/g,'#').replace(/\s+/g,' ').trim(),seen={};
  const edge=l=>l.y>l.H*.9||l.y<l.H*.1;
  for(const p of pages)for(const k of new Set(p.filter(edge).map(norm)))seen[k]=(seen[k]||0)+1;
  const dys=[];for(const p of pages)for(let i=1;i<p.length;i++){const d=p[i-1].y-p[i].y;if(d>body*.8&&d<body*3.5)dys.push(d)}
  dys.sort((a,b)=>a-b);const step=dys[dys.length>>1]||body*1.2,raw=[];
  // running heads: a lone line at the very top or bottom that starts or ends the same way on other pages
  const byY=pages.map(p=>p.slice().sort((a,b)=>b.y-a.y)),ends2=l=>{const n=norm(l);return [n.slice(0,12),n.slice(-12)]},rep={};
  const lone=(o,i)=>{const a=o[i],b=o[i?i-1:1];return a&&b&&Math.abs(a.y-b.y)>step*1.3&&(a.y>a.H*.82||a.y<a.H*.18)};
  const outer=byY.map(o=>[0,o.length-1].filter(i=>lone(o,i)).map(i=>o[i]));
  for(const o of outer)for(const l of o)for(const e of new Set(ends2(l)))rep[e]=(rep[e]||0)+1;
  const drop=new Set(outer.flat().filter(l=>/^[\s\-–—]*(\d{1,4}|[ivx]+)[\s\-–—]*$/.test(l.t)||ends2(l).some(e=>e.length>5&&rep[e]>1)));
  for(const p0 of pages){
    const p=p0.filter(l=>!drop.has(l)&&!(edge(l)&&seen[norm(l)]>=3));
    const foot=new Set();for(let e=p.length;e>0;e--)if(e===p.length||p[e].y>p[e-1].y+body*3)for(let q=e;q>0&&p[q-1].z<body*.93&&p[q-1].y<p[q-1].H*.6;q--)foot.add(q-1);
    p.forEach((l,i)=>{const a=p[i-1],d=a?a.y-l.y:0;
      const ends=a&&/[.?!:]["”)⁰¹²³⁴-⁹]*\s*$/.test(a.t),ind=a&&l.x-a.x>body*.8&&l.x-a.x<body*4;
      const f=top(l.f),big=l.z>body*1.15;
      raw.push({t:l.t.replace(/\s+/g,' '),gap:!!a&&(d>step*1.35||(ends&&ind)||Math.abs(l.z-a.z)>body*.12),ev:l.z>body*1.06||f!==bf,big,note:foot.has(i)})})
  }
  const big=pages[0].slice().sort((a,b)=>b.z-a.z)[0];
  const title=big&&big.z>body*1.1?pages[0].filter(l=>Math.abs(l.z-big.z)<.6).map(l=>l.t.trim()).join(' ').normalize('NFC').slice(0,250):'';
  return {...build(raw),title,info,pic};
}
return {MATH,dollars,fromText,fromPdf,openPdf};
})();
