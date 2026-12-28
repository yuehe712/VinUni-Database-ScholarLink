'use strict';
// View model shared by the HTTP client and the offline training sandbox.
const $ = s => document.querySelector(s);
const esc = x => String(x ?? '').replace(/[&<>"']/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const clone = x => JSON.parse(JSON.stringify(x));
const sum = (arr, fn=x=>x) => arr.reduce((a,x)=>a+Number(fn(x)),0);
const count = (arr,fn) => arr.filter(fn).length;
const byId = (arr,id) => arr?.find(x=>String(x.id)===String(id));
const nextId = arr => 1+Math.max(0,...arr.map(x=>+x.id));
const words = s => (s||'').trim().split(/\s+/).filter(Boolean).length;
const fmt = n => Number(n).toLocaleString('en-US',{maximumFractionDigits:2});
const pct = (n,d) => d ? fmt(Math.round(n*1000/d)/10)+'%' : '—';
const options = (arr,selected) => arr.map(x=>{
  const [key,value] = Array.isArray(x) ? x : [x,x];
  return '<option value="'+esc(key)+'" '+(String(key)===String(selected)?'selected':'')+'>'+esc(value)+'</option>';
}).join('');
const titleOf = v => ({UnderReview:'Under review',Offered:'Offer issued',Issued:'Awaiting response',Pass:'Interview passed',Fail:'Interview failed',MeritBased:'Merit-based',SpecialEncouragement:'Encouragement'}[v]||v);
const pad = n => String(n).padStart(2,'0');
function stamp(d) {
  return d.getFullYear()+'-'+pad(d.getMonth()+1)+'-'+pad(d.getDate())+'T'+pad(d.getHours())+':'+pad(d.getMinutes())+':'+pad(d.getSeconds());
}
function addDays(s,n) {const d=new Date(s); d.setDate(d.getDate()+n); return stamp(d)}
function dateStr(s,time=false) {
  if(!s) return '—';
  const d=new Date(s.length===10?s+'T00:00':s);
  return d.toLocaleDateString('en-US',{month:'short',day:'numeric',year:'numeric'})+(time?' · '+pad(d.getHours())+':'+pad(d.getMinutes()):'');
}
function ensure(ok,msg) { if(!ok) throw Error(msg) }
const statuses=['Submitted','UnderReview','Interview','Offered','Rejected','Withdrawn'];
const demo=document.documentElement.dataset.mode==='demo';
let db, me, period=3, page='overview', part=0, filters={}, focusID=null, drawerTab='', catalogueTab='majors', group='Monthly', pageNum=1;
const reporting=()=>!!db?.reportsOnly;
const admin=()=>me?.role==='Administrator';
const current=()=>byId(db.periods,period);
const major=id=>byId(db.majors,id);
const college=id=>byId(db.colleges,id);
const scholarship=id=>byId(db.scholarships,id);
const cohort=()=>db.apps.filter(a=>a.period===period && a.status!=='Draft' && a.submitted);
// Staff workspaces already contain only their assigned cases. Report totals are school-wide.
const reviewStages=['Submitted','UnderReview'];
const reviewCases=()=>admin()&&!reporting()?cohort().filter(a=>reviewStages.includes(a.status)):[];
const mine=()=>db.apps.find(a=>a.owner===me.id && a.period===period);
const now=()=>demo?db.clock:stamp(new Date());
const isOpen=x=>x && (x.status==='Open'||x.status==='Active') && x.start<=now().slice(0,10) && x.end>=now().slice(0,10);
const isWindow=(p,round)=>isOpen(p)&&(!p.rounds?.length||isOpen(byId(p.rounds,round)));
const availableMajors=p=>db.majors.filter(m=>m.status==='Active' && college(m.college)?.status!=='Inactive' && p.majors.includes(m.id));
const labelStatus=a=>a.status==='Interview'&&a.outcome?a.outcome:a.status;
const verified=a=>a.evidence.length>0&&a.evidence.every(x=>x.status==='Verified');
const validEmail=s=>/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(s||'');
const fieldsFilled=(x,keys)=>keys.every(k=>String(x?.[k]??'').trim());
const blankProfile=(u)=>({name:u.name,email:u.email,guardians:[{}],grades:[{grade:'12',term:'1',scale:'10'}],activities:[],honors:[],tests:[],refs:[],docs:[]});
function issues(a){
  const p=a.profile, errs=[], add=(i,msg)=>errs.push({i,msg});
  if(!fieldsFilled(p,['name','phone','gender','address','permanent','ethnicity'])||!validEmail(p.email)) add(0,'Complete personal details and enter a valid email.');
  if(!p.guardians.length||p.guardians.length>2||p.guardians.some(g=>!fieldsFilled(g,['name','phone','relation','job','employee'])||!validEmail(g.email)||(g.employee==='Yes'&&!g.company?.trim()))) add(1,'Complete each guardian’s contact and employment details.');
  if(!fieldsFilled(p,['school','city','country','curriculum']))add(2,'Complete your school and curriculum.');
  if(!p.grades.length||p.grades.some(g=>!fieldsFilled(g,['grade','term','gpa','scale'])||!(+g.gpa>=0&&+g.gpa<=+g.scale&&+g.scale>0&&+g.scale<=99.99))||new Set(p.grades.map(g=>g.grade+'-'+g.term)).size!==p.grades.length)add(2,'Enter a valid GPA for each distinct grade and semester.');
  if(p.activities.some(x=>!fieldsFilled(x,['name','org','role','start'])||(x.end&&x.end<x.start)))add(3,'Check your activity details and dates.');
  if(p.honors.some(x=>!fieldsFilled(x,['name','org','date','level'])))add(3,'Complete your awards.');
  if(p.tests.some(x=>!fieldsFilled(x,['name','score','date'])||(x.expiry&&x.expiry<=x.date)))add(3,'Check test names, scores and expiry dates.');
  if(!words(p.essay)||words(p.essay)>400)add(4,'Enter a personal statement of 1–400 words.');
  if(p.refs.some(x=>!fieldsFilled(x,['name','org','position','relation'])||!validEmail(x.email)))add(4,'Complete each referee’s details.');
  for(const [type,label] of [['IdentityDocument','identity document'],['Transcript','transcript'],['CV','CV']])if(!p.docs.some(d=>d.type===type))add(5,'Attach your '+label+'.');
  for(const [k,type] of [['activities','ActivityProof'],['honors','Certificate'],['tests','TestScore']])if(p[k].some((_,i)=>!p.docs.some(d=>d.type===type&&d.link===i)))add(5,'Attach '+({activities:'proof for each activity',honors:'each award certificate',tests:'each test report'})[k]+'.');
  const majors=availableMajors(byId(db.periods,a.period));
  if(!a.prefs.length||a.prefs.length>3||new Set(a.prefs).size!==a.prefs.length||a.prefs.some(x=>!byId(majors,x)))add(6,'Rank one to three distinct available majors.');
  if(!isWindow(byId(db.periods,a.period),a.round))add(6,'Choose a round with an open application window.');
  return errs;
}
function slotStats(s){
  if(!demo && s.reserved!=null)return {...s,available:s.max-s.used-s.reserved};
  const offers=db.apps.filter(a=>a.period===s.period&&a.offer&&major(a.offer.major).college===s.college&&a.offer.components.some(c=>c.id===s.scholarship));
  const reserved=count(offers,a=>a.offer.status==='Issued'), used=count(offers,a=>a.offer.status==='Accepted');
  return {...s,reserved,used,available:s.max-used-reserved};
}
function qualification(s,a,m){
  if(!s||s.status!=='Active'||(s.start&&now().slice(0,10)<s.start)||(s.end&&now().slice(0,10)>s.end))return 'Outside active dates';
  if((s.majors.length||/^(WIT|Women in Tech|Special Academic)/i.test(s.name))&&!s.majors.includes(m))return 'Major outside scope';
  const p=a.profile;
  if(/^(WIT|Women in Tech)/i.test(s.name)&&p.gender!=='Female')return 'Requires female applicant';
  if(/^Vinschool/i.test(s.name)&&!(p.vinschool&&p.grades.some(g=>+g.grade===12)))return 'Requires verified Vinschool graduation';
  if(/^Vingroup Family/i.test(s.name)&&!p.guardians.some(g=>g.employee==='Yes'&&g.company&&/^(mother|father|parent)$/i.test(g.relation)))return 'Requires a qualifying employee parent';
  if(s.capacity==='Limited'){
    const slot=db.slots.find(t=>t.period===a.period&&t.college===major(m).college&&t.scholarship===s.id);
    if(!slot||slotStats(slot).available<1)return 'No available slots';
  }
  return '';
}
function scholarshipRate(parts) {
  const merit=parts.filter(s=>s.category==='MeritBased');
  ensure(merit.length<=1&&new Set(parts.map(s=>s.id)).size===parts.length,'Select at most one merit tier and no duplicate components.');
  return Math.min(100,Math.round(((merit[0]?.rate??35)+sum(parts.filter(s=>s.category!=='MeritBased'),s=>s.rate))*100)/100);
}
async function api(path,data) {
  const r=await fetch('./api/'+path,{method:data?'POST':'GET',credentials:'same-origin',cache:'no-store',
    headers:data?{'Content-Type':'application/json','X-CSRF-Token':db?.csrf||''}:{},body:data?JSON.stringify(data):undefined});
  let result; try{result=await r.json()}catch{throw Error('The server did not return JSON. Check the Flask connection.')}
  if(!r.ok){
    if(r.status===401){me=null;db={csrf:result.csrf};closeDialog();render()}
    // Keep the original MySQL procedures and their validation messages compatible.
    const message=result.message||'Could not complete this request.';
    throw Error(message.replace(/\bDiscount\b/g,'Scholarship').replace(/\bdiscount\b/g,'scholarship rate'));
  }
  return result;
}
