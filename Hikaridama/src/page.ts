// SPDX-License-Identifier: AGPL-3.0-only

export function page(share: boolean, nonce: string) {
	return `<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>MakkuroScope · ${share ? "Diagnostic report" : "Community"}</title>
<style nonce="${nonce}">
:root{color-scheme:dark;--text:#edf5f5;--quiet:#aab8bc;--line:#364449;--mint:#87e5cb;background:#14222b;color:var(--text);font:16px/1.53 -apple-system,BlinkMacSystemFont,system-ui,sans-serif}
body{max-width:970px;margin:auto;padding:32px clamp(18px,5vw,60px);overflow-wrap:anywhere}
header,footer,.row,nav{display:flex;justify-content:space-between;align-items:center;gap:8px 18px;flex-wrap:wrap}
header{border-bottom:1px solid var(--line);padding-bottom:18px}
header b{font-size:19px;letter-spacing:-.03em}
main{min-height:64vh;padding-block:32px}
h1{font-size:clamp(34px,6vw,57px);font-weight:640;letter-spacing:-.05em;line-height:1.04;margin:16px 0}
h2{font-size:26px;letter-spacing:-.03em;margin:0 0 12px}
h3{margin:0;font-size:18px;letter-spacing:-.015em}
p,small,footer,details{color:var(--quiet);max-width:72ch}
footer{max-width:none;padding-top:20px;border-top:1px solid var(--line);font-size:14px}
a{color:var(--mint);text-underline-offset:4px}
a,summary{display:inline-flex;align-items:center;min-height:44px}
summary{display:list-item;cursor:pointer;line-height:44px;color:var(--mint)}
:focus-visible,.switch input:focus-visible+span{outline:3px solid #fff;outline-offset:3px}
section{scroll-margin:20px}
section+section{padding-top:32px;border-top:1px solid var(--line);margin-top:32px}
select,.switch{box-sizing:border-box;max-width:100%;background:#1d333e;color:inherit;border:1px solid #637984;font:inherit;border-radius:10px}
select{min-height:46px;padding:8px 12px;cursor:pointer;font-variant-numeric:tabular-nums}
.switch{display:inline-flex;padding:3px}
.switch input{position:absolute;opacity:0;width:1px;height:1px}
.switch span{display:grid;place-content:center;min-height:44px;padding-inline:20px;border-radius:7px;cursor:pointer}
.switch input:checked+span{color:#102b27;background:var(--mint);font-weight:600}
.controls{margin:24px 0 16px}
.controls>label:not([hidden]){display:flex;gap:6px 12px;align-items:center;flex-wrap:wrap;color:var(--quiet);font-size:14px}
.controls select{font-size:16px;color:var(--text)}
.score{display:block;color:var(--mint);font-size:22px;font-weight:600;line-height:1.3}
figure{margin:0;border-top:1px solid var(--line);padding:16px 0}
#groups{display:grid;grid-template-columns:repeat(auto-fit,minmax(min(345px,100%),1fr));gap:22px}
#groups:not(:empty){margin-top:24px}
dl{margin:12px 0}
dl div{display:flex;justify-content:space-between;border-top:1px solid var(--line);padding:7px 0}
dd{font-variant-numeric:tabular-nums;margin-left:12px;text-align:right}
progress{display:block;width:100%;height:8px;accent-color:var(--mint);margin:7px 0 15px}
pre{white-space:pre-wrap;overflow-wrap:anywhere}
table{width:100%;font-size:14px;text-align:left;border-collapse:collapse;overflow-wrap:normal}
td,th{padding:9px;border-bottom:1px solid var(--line)}
.scroll{overflow-x:auto}
.signal{display:grid;grid-template-columns:minmax(0,1.3fr) minmax(0,1fr);align-items:center;gap:8px 24px;padding:16px 0;border-top:1px solid var(--line)}
.signal dl{margin:0;font-size:15px}
.signal dl div:first-child{border-top:none}
.signal strong{color:var(--mint)}
.signal .missing{color:#ffcf91}
.meta{font-size:14px;color:var(--quiet)}
@media(max-width:640px){
  body{padding-block:16px}
  main{padding-block:16px}
  .signal{grid-template-columns:1fr}
  .switch,.controls>label,.controls select{width:100%}
  .switch label{flex:1}
  .switch span{padding-inline:6px}
  .controls{gap:14px}
  .score{font-size:19px}
  .meta{gap:0 12px}
}
</style></head>
<body><header><b>MakkuroScope</b>${share ? '<a href="/">Community data</a>' : '<nav aria-label="Community"><a href="#usage">Statistics</a><a href="#interfaces">Interface changes</a><a href="#compatibility">Compatibility</a></nav>'}</header>
<main><h1>${share ? "Diagnostic report" : "Community hardware"}</h1>
${share ? '<p id="status" role="status">Loading…</p><section id="main"></section>' : dashboardMarkup}
</main>
<footer><span>Hikaridama · MakkuroScope</span><a href="https://github.com/KohakuKirisame/MakkuroScope/tree/main/Hikaridama">Source · AGPLv3</a></footer>
<script nonce="${nonce}">
const byID=id=>document.getElementById(id);
function el(tag,parent,text){const node=document.createElement(tag);if(text!==undefined)node.textContent=String(text);parent.appendChild(node);return node}
function pair(parent,label,value){const row=el('div',parent);el('dt',row,label);el('dd',row,value)}
async function get(path,headers={}){const r=await fetch(path,{headers,credentials:'omit',cache:'no-store',redirect:'error'});if(!r.ok)throw Error();return r.json()}
${share ? reportScript : dashboardScript}
</script></body></html>`;
}

const reportScript = `
const main=byID('main'),statusLine=byID('status');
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
shared().catch(()=>{statusLine.textContent='This link is invalid, expired or revoked.'});
`;

const dashboardMarkup = `
<section id="usage" aria-labelledby="usage-title">
  <h2 id="usage-title">Usage statistics</h2>
  <p>Daily summaries from installations that opted in. Each installation counts once per week or calendar month. Weeks start on Monday in UTC.</p>
  <div class="row controls">
    <div class="switch" role="radiogroup" aria-label="Reporting period">
      <label><input id="weekly" type="radio" name="period" checked><span>Weekly</span></label>
      <label><input id="monthly" type="radio" name="period"><span>Monthly</span></label>
    </div>
    <label id="period-label" hidden><span id="period-title"></span><select id="period"></select></label>
  </div>
  <div id="status" class="score" role="status">Loading statistics…</div>
  <p>Periods and groups need at least five contributing installations. Percentages include hidden groups in each metric’s valid total, so visible shares may add up to less than 100%.</p>
  <details><summary>How are shares calculated?</summary>
    For each model or version field, the first value received per installation in the period counts.
    Power and speed use all valid samples for each metric. Missing readings and shared diagnostic reports are excluded.
    A fully hidden distribution also hides its total.
  </details>
  <div id="groups"></div>
  <div class="row meta" id="usage-meta"></div>
</section>
<section id="interfaces" aria-labelledby="interface-title">
  <h2 id="interface-title">Interface changes</h2>
  <p>This automatic analysis compares macOS versions on the same Mac model across all reporting periods. A missing interface may have been retired or gone unobserved. The comparison cannot confirm that Apple removed it.</p>
  <details><summary>How are changes detected?</summary>
    Counts show installations that observed the interface out of those that could check its family.
    Each group needs at least five eligible installations. A change requires at least five observations and 80% coverage on one version, and zero observations on the adjacent reported version.
    An unrecognized type is a code outside the current catalog seen on at least five installations.
  </details>
  <p role="status" id="interface-status">Loading interface changes…</p>
  <div id="signals"></div>
  <div class="row meta" id="interface-meta"></div>
</section>
<section id="compatibility" aria-labelledby="compatibility-title">
  <h2 id="compatibility-title">Reviewed compatibility reports</h2>
  <p>Only separately approved contributions reviewed by maintainers appear here.</p>
  <p role="status" id="catalog-status">Loading compatibility reports…</p>
  <div id="catalog"></div>
</section>`;

const dashboardScript = `
function publication(parent,date,path,label){
  el('span',parent,date?'Updated '+new Date(date).toLocaleString():'No publication yet.');
  el('a',parent,label).href=path;
}

const names={
  model:'Mac model',osVersion:'macOS version',appVersion:'MakkuroScope version',
  charging:'Battery charging · measured',link:'Negotiated link rate',
  throughput:'Storage throughput · tested',adapter:'Adapter rating · reported',contract:'Selected PD contract'
};

function distribution(parent,group){
  const figure=el('figure',parent);
  el('h3',figure,names[group.id]);
  if(!group.items.length){
    el('small',figure,group.suppressed?'All groups hidden · valid total withheld':'No valid observations in this period.');
    return;
  }
  el('small',figure,group.valid.toLocaleString()+' valid '+group.basis+(group.suppressed?' · some groups hidden':''));
  for(const item of group.items){
    const row=el('dl',figure);
    pair(row,item.label,item.count.toLocaleString()+' · '+item.percent+'%');
    const bar=el('progress',figure);
    bar.setAttribute('aria-label',item.label);
    bar.max=100;
    bar.value=item.percent;
  }
}

async function statistics(){
  const data=await get('/v1/statistics');
  if(data.threshold!==5)throw Error();
  const published=period=>period.installations>=data.threshold &&
    period.groups.every(g=>g.items.every(item=>item.count>=data.threshold));
  const weeks=(data.weeks??[]).filter(published),months=data.months.filter(published);
  const weekly=byID('weekly'),monthly=byID('monthly'),picker=byID('period');
  const choices={week:'',month:''};
  if(!weeks.length && months.length && !changedPeriod)monthly.checked=true;

  function selectPeriod(){
    const unit=weekly.checked?'week':'month';
    const periods=weekly.checked?weeks:months;
    const groups=byID('groups'),status=byID('status');
    picker.replaceChildren();
    byID('period-label').hidden=!periods.length;
    byID('period-title').textContent=weekly.checked?'Week starting Monday (UTC)':'Calendar month (UTC)';
    if(!periods.length){
      groups.replaceChildren();
      status.textContent='No '+unit+' has reached five participating installations yet.';
      return;
    }
    for(const period of periods){
      const option=el('option',picker,period[unit]);
      option.selected=period[unit]===choices[unit];
    }
    function draw(){
      const period=periods[picker.selectedIndex];
      choices[unit]=period[unit];
      status.textContent=period.installations.toLocaleString()+' participating installations';
      groups.replaceChildren();
      for(const group of period.groups)distribution(groups,group);
    }
    picker.onchange=draw;
    draw();
  }
  weekly.onchange=monthly.onchange=selectPeriod;
  selectPeriod();
  publication(byID('usage-meta'),data.generatedAt,'/v1/statistics','Download aggregate JSON');
}

async function interfaces(){
  const data=await get('/v2/interfaces');
  if(data.threshold!==5)throw Error();
  const names={unrecognized:'Unrecognized type',new:'Newly observed',missing:'Missing · possible retirement'};
  const visible=(count,total)=>total>=data.threshold && (count===0 || count>=data.threshold) && count<=total;
  const items=data.items.filter(item=>Object.hasOwn(names,item.kind) && visible(item.observed,item.eligible) &&
    (item.kind==='unrecognized' ? item.observed>=data.threshold :
      item.previousVersion && visible(item.previousObserved,item.previousEligible)));
  const status=byID('interface-status');
  status.textContent=items.length?'Observed / eligible installations by macOS version':'No interface changes meet the publication criteria yet.';
  for(const item of items){
    const row=el('article',byID('signals'));
    row.className='signal';
    const heading=el('div',row);
    el('strong',heading,names[item.kind]).className=item.kind;
    el('h3',heading,item.interface);
    el('small',heading,item.model);
    const counts=el('dl',row);
    if(item.kind!=='unrecognized'){
      pair(counts,'macOS '+item.previousVersion,item.previousObserved+' / '+item.previousEligible);
    }
    pair(counts,'macOS '+item.osVersion,item.observed+' / '+item.eligible);
  }
  publication(byID('interface-meta'),data.generatedAt,'/v2/interfaces','Download interface JSON');
}

async function compatibility(){
  const data=await get('/v1/community');
  if(data.verification!=='reviewed')throw Error();
  const status=byID('catalog-status');
  status.textContent=data.coverage.reports+' reviewed reports · '+data.coverage.models+' Mac models.';
  if(!data.items.length){
    status.textContent+=' No compatibility entries have been published yet.';
    return;
  }
  const div=byID('catalog');
  div.className='scroll';
  div.tabIndex=0;
  div.setAttribute('role','region');
  div.setAttribute('aria-labelledby','compatibility-title');
  const table=el('table',div);
  const header=el('tr',el('thead',table));
  for(const label of ['Model','macOS','Type','Item','Result','Reports'])el('th',header,label).scope='col';
  const body=el('tbody',table);
  for(const item of data.items){
    const row=el('tr',body);
    for(const value of [item.model||'Unknown',item.osVersion,item.category,item.label,item.status,item.reports])el('td',row,value);
  }
}

let changedPeriod=false;
byID('weekly').onchange=byID('monthly').onchange=()=>{changedPeriod=true};
statistics().catch(()=>{byID('status').textContent='Statistics are currently unavailable.'});
interfaces().catch(()=>{byID('interface-status').textContent='Interface changes are currently unavailable.'});
compatibility().catch(()=>{byID('catalog-status').textContent='Compatibility reports are currently unavailable.'});
`;
