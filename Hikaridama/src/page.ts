// SPDX-License-Identifier: AGPL-3.0-only

export function page(share: boolean, nonce: string) {
	return `<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>MakkuroScope · ${share ? "Diagnostic report" : "Community"}</title>
<style nonce="${nonce}">
:root{color-scheme:dark;--text:#edf5f5;--quiet:#aab8bc;--line:#364449;--mint:#87e5cb;background:#14222b;color:var(--text);font:16px/1.53 -apple-system,BlinkMacSystemFont,system-ui,sans-serif}
body{max-width:970px;margin:auto;padding:32px clamp(18px,5vw,60px)}
header,footer,.row{display:flex;justify-content:space-between;align-items:center;gap:16px;flex-wrap:wrap}
header{border-bottom:1px solid var(--line);padding-bottom:18px}
header b{font-size:19px;letter-spacing:-.03em}
main{min-height:64vh;padding-block:32px}
h1{font-size:clamp(34px,6vw,57px);font-weight:640;letter-spacing:-.05em;line-height:1.04;margin:16px 0}
h2{font-size:23px;margin-top:1.8em;letter-spacing:-.03em}
p,small,footer{color:var(--quiet);max-width:70ch}footer{max-width:none;padding-top:20px;border-top:1px solid var(--line);font-size:14px}
a{color:var(--mint);text-underline-offset:4px}select,button{background:#1d333e;color:inherit;border:1px solid #536a74;font-size:inherit;border-radius:8px;padding:8px 14px}
figure{margin:0;border-top:1px solid var(--line);padding:16px 0}
figure h2{margin:0;font-size:18px}#groups{display:grid;grid-template-columns:repeat(auto-fit,minmax(min(345px,100%),1fr));gap:22px;margin:32px 0}
dl{margin:12px 0}dl div{display:flex;justify-content:space-between;border-top:1px solid var(--line);padding:7px 0}dd{font-variant-numeric:tabular-nums;margin-left:12px;text-align:right}
progress{display:block;width:100%;height:8px;accent-color:var(--mint);margin:7px 0 15px}
pre{white-space:pre-wrap;overflow-wrap:anywhere}table{width:100%;font-size:14px;text-align:left;border-collapse:collapse}
td,th{padding:9px;border-bottom:1px solid var(--line)}.scroll{overflow-x:auto}.score{color:var(--mint);font-size:22px;font-weight:600}
</style></head>
<body><header><b>MakkuroScope</b><a href="/">Community data</a></header>
<main><h1>${share ? "Diagnostic report" : "Community hardware"}</h1>
<p id="status" role="status">Loading…</p><section id="main"></section></main>
<footer><span>Hikaridama · MakkuroScope</span><a href="https://github.com/KohakuKirisame/MakkuroScope/tree/main/Hikaridama">Source · AGPLv3</a></footer>
<script nonce="${nonce}">
const main=document.getElementById('main'),statusLine=document.getElementById('status');
function el(tag,parent,text){const node=document.createElement(tag);if(text!==undefined)node.textContent=String(text);parent.appendChild(node);return node}
function pair(parent,label,value){const row=el('div',parent);el('dt',row,label);el('dd',row,value)}
async function get(path,headers={}){const r=await fetch(path,{headers,credentials:'omit',cache:'no-store',redirect:'error'});if(!r.ok)throw Error();return r.json()}
async function shared(){
  const fragment=location.hash.slice(1);history.replaceState(null,'','/share');
  if(!/^[a-f0-9]{32}[.][a-f0-9]{64}$/.test(fragment))throw Error();
  const [id,token]=fragment.split('.');
  const {report:r,expiresAt}=await get('/v1/shared/'+id,{Authorization:'Bearer '+token});
  statusLine.textContent='Link expires '+new Date(expiresAt).toLocaleString()+'. The sender can revoke it earlier.';
  el('h2',main,r.source==='session'?'Recorded session':'Diagnostic finding');
  const spec=el('dl',main);
  pair(spec,'Hardware',[r.model,r.chip].filter(Boolean).join(' · ')||'Unavailable');
  pair(spec,'macOS',r.osVersion+(r.build?' · '+r.build:''));
  pair(spec,'Environment',r.environmentSource==='recorded'?'At recording time':'At sharing time');
  pair(spec,'Samples',r.sampleCount);
  if(r.diagnoses.length){el('h2',main,'Findings');const findings=el('dl',main);for(const d of r.diagnoses)pair(findings,d.category+' · '+d.confidence+' confidence',d.count)}
  if(r.ports.length){el('h2',main,'Connectors');const ports=el('dl',main);for(const p of r.ports)pair(ports,'Port '+p.index,[p.connected===undefined?'Unknown':p.connected?'Connected':'Disconnected',p.cableType,p.powerRole,...(p.protocols||[])].filter(Boolean).join(' · '))}
  if(r.metrics.length){el('h2',main,'Observed ranges');const list=el('dl',main);for(const m of r.metrics)pair(list,m.code+(m.portIndex?' · Port '+m.portIndex:''),m.min.toFixed(2)+'–'+m.max.toFixed(2)+' '+m.unit+' · '+m.samples+' samples')}
  const details=el('details',main);el('summary',details,'View complete shared JSON');el('pre',details,JSON.stringify(r,null,2))
}
async function dashboard(){
  const [stats,community]=await Promise.all([get('/v1/statistics'),get('/v1/community')]);
  statusLine.textContent='Monthly summaries from people who opted in. Groups with fewer than '+stats.threshold+' contributing installations are hidden. Percentages use all valid observations, including hidden groups.';
  const row=el('div',main);row.className='row';const score=el('span',row);score.className='score';
  const names={model:'Mac model',osVersion:'macOS version',appVersion:'App version',charging:'Battery charging power',link:'Negotiated link speed',throughput:'Tested storage throughput',adapter:'Adapter rating',contract:'Selected PD contract'};
  const groups=el('div',main);groups.id='groups';
  function draw(month){
    groups.replaceChildren();score.textContent=month.installations+' participating installations';
    for(const g of month.groups){const f=el('figure',groups);el('h2',f,names[g.id]);el('small',f,g.valid?g.valid+' valid '+g.basis+(g.suppressed?' · some groups hidden':''):'No publishable data');
    for(const item of g.items){const d=el('dl',f);pair(d,item.label,item.count+' · '+item.percent+'%');const bar=el('progress',f);bar.setAttribute('aria-label',item.label);bar.max=100;bar.value=item.percent}}
  }
  if(stats.months.length){const picker=el('select',row);picker.setAttribute('aria-label','Month');for(const m of stats.months)el('option',picker,m.month);picker.onchange=()=>draw(stats.months[picker.selectedIndex]);draw(stats.months[0])}
  else score.textContent='Awaiting the first publishable month';
  el('p',main,stats.generatedAt?'Updated '+new Date(stats.generatedAt).toLocaleString():'No publication yet.');
  el('a',main,'Download aggregate JSON').href='/v1/statistics';
  el('h2',main,'Reviewed compatibility reports');
  el('p',main,community.coverage.reports+' reviewed reports · '+community.coverage.models+' Mac models. Only separately approved contributions appear here.');
  if(community.items.length){const div=el('div',main);div.className='scroll';const table=el('table',div);
    const header=el('tr',table);for(const h of ['Model','macOS','Type','Item','Result','Reports'])el('th',header,h);
    for(const item of community.items){const tr=el('tr',table);for(const value of [item.model||'Unknown',item.osVersion,item.category,item.label,item.status,item.reports])el('td',tr,value)}}
}
${share ? "shared" : "dashboard"}().catch(()=>{statusLine.textContent=${share ? "'This link is invalid, expired or revoked.'" : "'Community data is currently unavailable.'"}});
</script></body></html>`;
}
