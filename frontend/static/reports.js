'use strict';
const shades=['#185398','#47a99e','#e69b32','#8c8bce','#e87c7c','#c5d0df'];
const colors={Offered:0,UnderReview:1,Interview:2,Submitted:3,Rejected:4,Withdrawn:5};
function datasets(allIntakes=false){
 const r=db.reports;
 if(r)return allIntakes?r:Object.fromEntries(Object.entries(r).map(([k,rows])=>[k,rows.filter(x=>+x.period===period)]));
 const all=allIntakes?db.apps.filter(a=>a.submitted&&a.status!=='Draft'):cohort(), issued=all.filter(a=>a.offer?.issued), approved=all.filter(a=>a.offer);
 const key=(a,m)=>({period:a.period,major:m,college:major(m).college,n:1});
 return {
  submissions:all.map(a=>({...key(a,a.prefs[0]),date:a.submitted,status:a.status})),
  offers:issued.map(a=>({...key(a,a.offer.major),date:a.offer.issued,accepted:+(a.offer.status==='Accepted'),status:a.offer.status})),
  awards:approved.map(a=>({...key(a,a.offer.major),date:a.offer.approved,rate:a.offer.rate,tier:a.offer.components.find(x=>x.category==="MeritBased")?.id||0,status:a.offer.status}))
 };
}
const matchesReport=x=>(!filters.major||x.major==filters.major)&&(!filters.college||x.college==filters.college)
 &&(!filters.from||x.date.slice(0,10)>=filters.from)&&(!filters.to||x.date.slice(0,10)<=filters.to);
const matchesTier=x=>matchesReport(x)&&(!filters.tier||Number(x.tier||0)===Number(filters.tier));
function getReport(){
 const r=datasets(),submissions=r.submissions.filter(matchesReport),offers=r.offers.filter(matchesTier),awards=r.awards.filter(matchesTier);
 const slots=db.slots.filter(x=>x.period===period&&(!filters.college||x.college==filters.college)).map(slotStats);
 return {submissions,offers,awards,slots};
}
const total=rows=>sum(rows,x=>x.n);
const bucket=(s,g)=>s.slice(0,{Daily:10,Monthly:7,Annual:4}[g]);
function series(r,g){
 const map=new Map();
 for(const k of ['submissions','offers','awards'])for(const x of r[k]){
   const date=bucket(x.date,g);
   if(!map.has(date))map.set(date,{date,submissions:0,offers:0,accepted:0,declined:0,expired:0,pending:0,awards:0});
   const t=map.get(date);t[k]+=x.n;if(k==='offers')for(const key of ['accepted','declined','expired','pending'])t[key]+=Number(x[key]||0);
 }
 const ordered=Array.from(map.values()).sort((a,b)=>a.date.localeCompare(b.date));
 let running=0;return ordered.map(x=>({...x,running:running+=x.submissions}));
}
function spark(arr,id,color){
 const values=arr.filter(Number.isFinite);
 if(values.length<2)return '';
 const max=Math.max(...values)||1,segments=[];
 // A month without issued offers has no acceptance rate. Leave a gap there.
 arr.forEach((v,i)=>{
  if(!Number.isFinite(v))return;
  if(!Number.isFinite(arr[i-1]))segments.push([]);
  segments.at(-1).push([i*88/(arr.length-1),30-26*v/max]);
 });
 const marks=segments.map(points=>{
  const first=points[0];
  if(points.length===1)return `<circle cx="${first[0]}" cy="${first[1]}" r="2" fill="${color}"/>`;
  const d='M'+points.join(' L');
  return `<path d="${d}V39H${first[0]}Z" fill="url(#spark${id})"/><path d="${d}" fill="none" stroke="${color}" stroke-width="2" stroke-linejoin="round" stroke-linecap="round"/>`;
 }).join('');
 return `<svg class="spark" aria-hidden="true" viewBox="-2 0 92 39"><defs><linearGradient id="spark${id}" x1="0" x2="0" y1="0" y2="1"><stop stop-color="${color}" stop-opacity=".22"/><stop offset="1" stop-color="${color}" stop-opacity=".01"/></linearGradient></defs>${marks}</svg>`;
}
function kpis(r){
 const month=monthlyWindow(r,null)?.data||[], n=total(r.submissions), under=total(r.submissions.filter(x=>x.status==='UnderReview')), offer=total(r.offers), accepted=sum(r.offers,x=>x.accepted);
 const monthly=month.map(x=>x.date);
 const arr=[['Total applications',fmt(n),'file','#185398',month.map(x=>x.submissions),'applications'],['Under review',fmt(under),'clock','#d58a22',monthly.map(d=>total(r.submissions.filter(x=>x.status==='UnderReview'&&x.date.startsWith(d)))),'applications:UnderReview'],['Offers issued',fmt(offer),'mail','#657ad2',month.map(x=>x.offers),'offers'],['Acceptance rate',pct(accepted,offer),'circle','#168d92',month.map(x=>x.offers?x.accepted/x.offers:null),'offers:Accepted']];
 return '<div class="kpis">'+arr.map(([name,value,ico,c,points,dest],i)=>`<button class="card stat" data-act="go:${dest}"><span class="statlabel"><span class="tile" style="color:${c};background:${c}16">${icon(ico,18)}</span>${name}</span><span class="statbottom"><strong>${value}</strong>${spark(points,i,c)}</span></button>`).join('')+'</div>';
}
const dot=(col,label)=>`<span class="legend"><i style="background:${col}"></i>${esc(label)}</span>`;
const granularity=()=>selectBox('granularity',['Daily','Monthly','Annual'],group,'Group by','id="granularity" class="sm"');
// MySQL report dates are already calendar dates in Vietnam. Add days without
// converting the reporting day to the browser's timezone or crossing DST.
function shiftDay(day,offset){
 const date=new Date(day+'T00:00:00Z');
 date.setUTCDate(date.getUTCDate()+offset);
 return date.toISOString().slice(0,10);
}
function dailyWindow(r,selected=filters.trendEnd){
 const days=series({...r,awards:[]},'Daily');
 const intake=current();
 const today=demo?db.clock.slice(0,10):new Date(Date.now()+7*3600000).toISOString().slice(0,10);
 const first=days[0]?.date,last=days.at(-1)?.date;
 const start=[intake.start,first].filter(Boolean).sort()[0];
 if(!start||(!last && start>today))return null;
 const cutoff=intake.end && intake.end<today?intake.end:today;
 const max=last && last>cutoff?last:cutoff;
 const min=[shiftDay(start,13),max].sort()[0];
 const clamp=s=>s<min?min:s>max?max:s;
 const latest=clamp(last||max);
 const end=clamp(selected||latest);
 const index=new Map(days.map(d=>[d.date,d]));
 const data=Array.from({length:14},(_,i)=>{
  const date=shiftDay(end,i-13);
  return index.get(date)||{date,submissions:0,offers:0};
 });
 return {data,min,max,end,latest};
}
function shiftMonth(month,offset){
 const date=new Date(month+'-01T00:00:00Z');
 date.setUTCMonth(date.getUTCMonth()+offset);
 return date.toISOString().slice(0,7);
}
function monthlyWindow(r,selected=filters.trendMonth){
 const months=series({...r,awards:[]},'Monthly');
 const first=months[0]?.date,last=months.at(-1)?.date;
 const today=demo?db.clock.slice(0,7):new Date(Date.now()+7*3600000).toISOString().slice(0,7);
 const intake=current();
 const min=[intake.start?.slice(0,7),first].filter(Boolean).sort()[0];
 if(!min||(!last && min>today))return null;
 const close=intake.end?.slice(0,7);
 const cutoff=close && close<today?close:today;
 const max=last && last>cutoff?last:cutoff;
 const latest=last||max;
 const end=selected&&selected>=min&&selected<=max?selected:latest;
 const index=new Map(months.map(m=>[m.date,m]));
 const data=Array.from({length:12},(_,i)=>{
  const date=shiftMonth(end,i-11);
  return index.get(date)||{date,submissions:0,offers:0,accepted:0};
 });
 return {data,min,max,end,latest};
}
function annualWindow(r){
 const all=filters.yearScope==='all';
 const source=all?datasets(true):r;
 const entries={submissions:source.submissions.filter(matchesReport),offers:source.offers.filter(matchesTier),awards:[]};
 const years=series(entries,'Annual');
 if(!years.length)return null;
 const min=years[0].date,max=years.at(-1).date;
 const selected=filters.trendYear;
 const end=selected && selected>=min && selected<=max?selected:max;
 const index=new Map(years.map(y=>[y.date,y]));
 const data=[];
 for(let year=Math.max(+min,+end-2);year<=+end;year++){
  const date=String(year);
  data.push(index.get(date)||{date,submissions:0,offers:0});
 }
 return {data,min,max,end,latest:max,all};
}
function trendWindow(r){
 return group==='Daily'?dailyWindow(r):group==='Monthly'?monthlyWindow(r):annualWindow(r);
}
function yearScope(){
 return selectBox('yearScope',[['all','All intakes'],['current',current().name]],filters.yearScope||'current','Annual chart scope','data-filter');
}
function trendControls(w){
 const daily=group==='Daily',yearly=group==='Annual';
 const nav=(label,direction,disabled)=>button(label,'trend:'+direction,'','btn sm',disabled?'disabled':'');
 let picker='';
 if(daily)picker=`<label>End date<input type="date" id="trendEnd" value="${w.end}" min="${w.min}" max="${w.max}" required></label>`;
 else{
  const items=[];
  for(let key=w.max;key>=w.min;key=yearly?String(+key-1):shiftMonth(key,-1)){
   const label=yearly?key:new Date(key+'-01T00:00:00Z').toLocaleDateString('en-US',{month:'short',year:'numeric',timeZone:'UTC'});
   items.push([key,label]);
  }
  const field=yearly?'trendYear':'trendMonth',label=yearly?'End year':'End month';
  picker=`<label>${label}${selectBox(field,items,w.end,label,'data-filter')}</label>`;
 }
 const controls=yearly?yearScope():`<div class="actions">${nav('Previous','previous',w.end===w.min)}${nav('Next','next',w.end===w.max)}${nav('Latest activity','latest',w.end===w.latest)}</div>`;
 return `<div class="trend-controls">${picker}${controls}</div>`;
}
function moveTrend(direction){
 if(group==='Annual')return;
 const w=trendWindow(getReport());
 if(!w)return;
 const monthly=group==='Monthly',key=monthly?'trendMonth':'trendEnd';
 if(direction==='latest')delete filters[key];
 else{
  const sign=direction==='previous'?-1:1;
  const target=monthly?shiftMonth(w.end,sign*12):shiftDay(w.end,sign*14);
  filters[key]=target<w.min?w.min:target>w.max?w.max:target;
 }
 render();
}
function annualPlot(data){
 const max=Math.max(...data.map(x=>Math.max(x.submissions,x.offers)),1);
 const bar=(value,i)=>`<div class="year-column" style="height:${100*value/max}%;background:${shades[i]}"><strong>${fmt(value)}</strong></div>`;
 return `<div class="annual-plot" role="group" aria-label="Applications and offers by calendar year">${data.map(d=>`<div class="year-pair" role="img" aria-label="${d.date}, ${d.submissions} applications, ${d.offers} issued">${bar(d.submissions,0)}${bar(d.offers,2)}<span>${d.date}</span></div>`).join('')}</div>`;
}
function trends(r){
 const daily=group==='Daily',yearly=group==='Annual',w=trendWindow(r);
 if(!w)return block('Application trends',(yearly?'<div class="trend-controls">'+yearScope()+'</div>':'')+empty('No activity for this selection.'),granularity(),'trend');
 const data=w.data;
 const label=yearly?'Calendar years':new Intl.DateTimeFormat('en-US',{month:'short',...(daily?{day:'numeric'}:{}),year:'numeric',timeZone:'UTC'}).formatRange(new Date(data[0].date),new Date(w.end));
 const controls=trendControls(w)+`<div class="legendrow">${dot(shades[0],'Applications')}${dot(shades[2],'Offers issued')}<span class="day-range" aria-live="polite">${label}</span></div>`;
 if(yearly)return block('Application trends',controls+annualPlot(data),granularity(),'trend');
 const max=Math.max(...data.map(x=>Math.max(x.submissions,x.offers)),1);
 const step=[1,2,5,10,20,25,40,50,75,100,200,250,500,1000].find(x=>x*4>=max)||Math.ceil(max/4);
 const x=i=>i*600/(data.length-1), y=v=>187-180*v/(4*step);
 const line=(k,c,fill=false)=>{
  const pts=data.map((o,i)=>[x(i),y(o[k])]);
  const d='M'+pts.join(' L');
  return (fill?`<path d="${d} L600 187 H0 Z" fill="url(#area)"/>`:'')+`<path stroke="${c}" stroke-width="2.6" fill="none" vector-effect="non-scaling-stroke" stroke-linecap="round" stroke-linejoin="round" d="${d}"/>`+pts.map(([cx,cy])=>`<circle cx="${cx}" cy="${cy}" r="2.6" stroke="white" stroke-width="1.2" fill="${c}"/>`).join('');
 };
 const short=s=>new Date(s).toLocaleDateString('en-US',{month:'short',...(daily?{day:'numeric'}:{}),timeZone:'UTC'});
 const keys=data.map((o,i)=>`<button class="point" style="left:${x(i)/6}%;width:${100/(data.length-1)}%" aria-label="${o.date}, ${o.submissions} applications, ${o.offers} issued"><span style="${i<data.length*.3?'left:0':i>data.length*.7?'right:0':'left:50%;transform:translateX(-50%)'}">${o.date}<br>Applications · ${o.submissions}<br>Offers · ${o.offers}</span></button><small style="left:${x(i)/6}%">${short(o.date)}</small>`).join('');
 return block('Application trends',`${controls}<div class="plot ${daily?'daily-plot':'monthly-plot'}"><svg viewBox="0 0 600 190" preserveAspectRatio="none" role="img" aria-label="Applications by submission date and offers by issue date ${label}"><defs><linearGradient id="area" x1="0" x2="0" y1="0" y2="1"><stop stop-color="#387cca" stop-opacity=".18"/><stop offset="1" stop-color="#387cca" stop-opacity=".01"/></linearGradient></defs>
 ${[0,1,2,3,4].map(i=>`<path d="M0 ${y(i*step)}H600" stroke="#dae3ee" stroke-dasharray="4 4"/>`).join('')}${line('submissions',shades[0],true)}${line('offers',shades[2])}</svg>
 ${[0,1,2,3,4].map(i=>`<small class="y" style="top:${y(i*step)/1.9}%">${i*step}</small>`).join('')}${keys}</div>`,granularity(),'trend');
}
function distribution(r){
 const n=total(r.submissions);let start=0;
 const values=['UnderReview','Offered','Submitted','Interview','Rejected','Withdrawn'].map(k=>[k,total(r.submissions.filter(x=>x.status===k)),shades[colors[k]]]);
 const arcs=values.map(([,v,c])=>{const len=n?v*100/n:0;const mark=`<circle cx="80" cy="80" r="66" fill="none" stroke="${c}" stroke-width="20" pathLength="100" stroke-dasharray="${Math.max(0,len-.55)} 100" stroke-dashoffset="${-start}" />`;start+=len;return mark}).join('');
 return block('Application status',n?`<div class="donutwrap"><div class="donut"><svg viewBox="0 0 160 160" aria-hidden="true"><g transform="rotate(-90 80 80)">${arcs}</g></svg><div><strong>${fmt(n)}</strong><small>Total</small></div></div>
 <div class="key">${values.map(([k,v,c])=>`<button data-act="go:applications:${k}" title="${pct(v,n)}">${dot(c,titleOf(k))}<b>${fmt(v)}</b></button>`).join('')}</div></div>`:empty('No submissions yet.'),'','statuscard');
}
function analyticsNav(){
 return reporting()?'':sectionTabs('Analytics',[['overview','Overview'],['reports','Reports']]);
}
function overview(){
 const r=getReport(),recent=cohort().sort((a,b)=>b.submitted.localeCompare(a.submitted)).slice(0,5);
 const queue=button('Review queue ('+fmt(reviewCases().length)+')','go:review','inbox','btn primary');
 return heading('Admissions overview','Totals cover this intake across all reviewers. Your queue lists assigned cases.',periodPicker()+queue+button('Export report','export','export'))+analyticsNav()+kpis(r)+`<div class="charts">${trends(r)}${distribution(r)}</div>`+
 block('Recent assigned applications',table(['Applicant','Application ID','First-choice major','Submitted','Status',''],recent.map(a=>appRow(a))),'<button data-act="go:applications" class="textbtn">View all '+icon('arrow',15)+'</button>','recent');
}
function firstChoices(r){
 const counts=new Map();
 for(const x of r.submissions)counts.set(x.major,(counts.get(x.major)||0)+x.n);
 const sorted=[...counts].map(([id,n])=>[major(id)?.name||'Unknown',n]).sort((a,b)=>b[1]-a[1]||a[0].localeCompare(b[0]));
 let rank=0;
 return sorted.map(([name,n],i)=>{if(i===0||sorted[i-1][1]!==n)rank=i+1;return [rank,name,n]});
}
const activityColumns=['Applications','Cumulative','Issued','Accepted','Declined','Expired','Pending','Acceptance rate'];
const activityLine=x=>[x.date,x.submissions,x.running,x.offers,x.accepted,x.declined,x.expired,x.pending,pct(x.accepted,x.offers)];
const tierOptions=()=>[['0','No merit award'],...choices(db.scholarships.filter(s=>s.category==='MeritBased'||db.meritOnly))];
function reports(){
 const r=getReport(),rows=series(r,group);
 const awards=Array.from(new Set(r.awards.map(x=>x.rate))).sort((a,b)=>a-b).map(v=>[v+'%',total(r.awards.filter(x=>x.rate===v))]);
 const bars=awards.map(([v,n])=>`<div class="bar"><b>${v}</b><progress value="${n}" max="${Math.max(...awards.map(x=>x[1]),1)}"></progress><span>${fmt(n)}</span></div>`).join('');
 return heading('Analytics & reports','',periodPicker()+button('Export CSV','export','export','btn primary'))+analyticsNav()+
 `<div class="toolbar report-filters">${filterBox('college','All colleges',db.colleges.map(c=>[c.id,c.code]))}${filterBox('major','All majors',choices(db.majors))}${filterBox('tier','All merit tiers',tierOptions())}
 ${input('from','From',filters.from||'','date','data-filter')}${input('to','Through',filters.to||'','date','data-filter')}${button('Reset','clear','','textbtn')}</div>
 <p class="hint">Dates are inclusive. Applications use first choice and submission date. Offers use admitted major and issue date. Scholarships use approval date. Merit tier filters only offers and scholarships. Acceptance uses all issued offers.</p>
 <div class="charts">${trends(r)}${distribution(r)}</div>`+
 block(group+' activity · '+current().name,table(['Date',...activityColumns],rows.map(x=>tr(activityLine(x)))),granularity().replace('id="granularity"','id="granularity2"'))+
 block('First-choice demand',table(['Rank','Major','Applications'],firstChoices(r).map(([i,m,n])=>tr([i,esc(m),n]))))+
 block('Approved scholarship rates','<div class="pad">'+(bars||empty())+'</div>')+
 block('Annual slot utilization','<p class="pad">Current commitments for the selected intake and college. Date, major and merit filters do not apply.</p>'+table(['College','Scholarship','Max','Reserved','Consumed','Available','Committed'],r.slots.map(x=>tr([esc(college(x.college).code),esc(scholarship(x.scholarship).name),x.max,x.reserved,x.used,x.available,pct(x.reserved+x.used,x.max)]))));
}
function csvRows(){
 const r=getReport(),rows=series(r,group);
 return [['Academic year',current().name],['College',college(filters.college)?.name||'All'],['Major',major(filters.major)?.name||'All'],
 ['From',filters.from||'Any'],['Through',filters.to||'Any'],['Merit tier (offers and scholarships)',tierOptions().find(([id])=>id==filters.tier)?.[1]||'All'],[],
 [group,...activityColumns],...rows.map(x=>activityLine(x).map(v=>v==='—'?'':v)),[],['Current status','Count'],...statuses.map(k=>[titleOf(k),total(r.submissions.filter(x=>x.status===k))]),
 [],['Rank','First choice','Applications'],...firstChoices(r),[],['Scholarship %','Approved offers'],...Array.from(new Set(r.awards.map(x=>x.rate))).sort((a,b)=>a-b).map(v=>[v,total(r.awards.filter(x=>x.rate===v))]),
 [],['College','Scholarship','Max','Reserved','Consumed','Available','Committed'],...r.slots.map(x=>[college(x.college).code,scholarship(x.scholarship).name,x.max,x.reserved,x.used,x.available,x.max?pct(x.reserved+x.used,x.max):''])];
}
function download(blob,name){
 const a=document.createElement('a');a.href=URL.createObjectURL(blob);a.download=name;a.click();setTimeout(()=>URL.revokeObjectURL(a.href),30000);
}
function exportCSV(){
 const csv=csvRows().map(row=>row.map(v=>'"'+(/^[\s]*[=+@-]/.test(String(v))?"'":'')+String(v).replace(/"/g,'""')+'"').join(',')).join('\r\n');
 download(new Blob(['\uFEFF'+csv],{type:'text/csv;charset=utf-8'}),'ScholarLink-'+current().name+'-'+group+'.csv');
}
