'use strict';
function allApplications(){return cohort()}
function reviewerLabel(a){
 if(!a.reviewerId)return 'Unassigned';
 return (a.reviewerName||'Reviewer')+(a.reviewerId===me.id?' (you)':'')+' · #'+a.reviewerId;
}
function directoryAction(a){return 'case:'+a.id}
function appRow(a,kind='recent'){
 const all=kind==='applications';
 const o=a.offer, m=major(kind==='offers'?o.major:a.prefs[0]),action=all?directoryAction(a):'case:'+a.id;
 const majorName=esc(m?.name||'—');
 if(kind==='recent'){
  const name=`<button class="identity" data-act="${action}">${avatar(a.name,a.id)}<b>${esc(a.name)}</b></button>`;
  return tr([name,'#'+a.id,majorName,dateStr(a.submitted),badge(labelStatus(a)),mini('right',action,'View application '+a.id)],action);
 }
 const queue=kind==='review',offer=kind==='offers',interview=kind==='interviews';
 const identity=`<button class="identity" data-act="${action}">${avatar(a.name,a.id)}<span><b>${esc(a.name)}</b><small>#${a.id}</small></span></button>`;
 const detail=offer?o.rate+'% scholarship · '+(o.applied?'Recorded':'Not recorded'):'';
 const choice=majorName+(detail?`<small>${esc(detail)}</small>`:'');
 const time=offer?o.deadline:interview?a.when:a.submitted;
 const status=offer?badge(o.status):interview?badge(a.outcome||'Pending',a.outcome||'Scheduled'):badge(labelStatus(a));
 const label=queue?(a.status==='Submitted'?'Open':'Continue'):'View';
 const assigned=all&&a.reviewerId?esc(a.reviewerName||'Reviewer')+'<small>Reviewer #'+esc(a.reviewerId)+(a.reviewerId===me.id?' (you)':'')+'</small>':'Unassigned';
 return tr([identity,choice,dateStr(time,true),status,...(all?[assigned]:[]),
  button(label,action,'arrow','btn sm review-action','aria-label="'+label+' application '+a.id+'"')],action);
}
function matchesCase(a,m){
 return match(a.name,a.id,a.owner,a.applicantId||'',a.reviewerName||'')&&(!filters.college||major(m)?.college==filters.college)&&(!filters.major||m==filters.major);
}
function caseHeader(){
 const assigned=cohort();
 const views=[
  ['view:review','Review queue',reviewCases().length],
  ['view:applications','Assigned applications',allApplications().length],
  ['view:interviews','Interviews',count(assigned,a=>a.when)],
  ['view:offers','Offers',count(assigned,a=>a.offer)]
 ];
 const actions=periodPicker()+(page==='offers'&&demo?button('Process expirations','expire','clock'):'');
 return heading('Assigned applications','',actions)+sectionTabs('Applications',views,'view:'+page);
}
function caseTools(status,sort,list){
 const queue=page==='review';
 const colleges=filterBox('college','All colleges',db.colleges.map(c=>[c.id,c.code]));
 const majors=filterBox('major','All majors',choices(db.majors));

 let awards='';
 if(!queue){
  const rates=[...new Set(list.filter(a=>a.offer).map(a=>a.offer.rate))].sort((a,b)=>a-b);
  awards='<div class="award-filters">'+filterBox('scholarship','All scholarships',choices(db.scholarships))+
   filterBox('rate','All scholarship rates',rates.map(n=>[n,n+'%']))+'</div>';
 }
 const order=[['old','Oldest first'],['new','Newest first'],['name','Name A–Z']];
 if(!queue)order.push(['rate','Highest scholarship']);
 const filtered=Object.keys(filters).some(k=>k!=='sort'&&filters[k])||sort!==(queue?'old':'new');
 const reset=filtered?button('Reset','clear','','textbtn'):'';

 return `<div class="toolbar case-tools">${query()}${colleges}${majors}${status}${selectBox('sort',order,sort,'Sort by','data-filter')}${awards}${reset}</div>`;
}
function queueRows(){
 const assigned=reviewCases(),sort=filters.sort||'old';
 const matching=assigned.filter(a=>matchesCase(a,a.prefs[0]));
 const results=matching.filter(a=>!filters.status||a.status===filters.status);
 results.sort((a,b)=>sort==='name'?a.name.localeCompare(b.name):
  (a.submitted.localeCompare(b.submitted)||a.id-b.id)*(sort==='old'?1:-1));
 return {assigned,matching,results,sort};
}
function reviewQueue(){
 const {assigned,matching,results,sort}=queueRows();
 const stages=['',...reviewStages].map(stage=>{
  const n=stage?count(matching,a=>a.status===stage):matching.length;
  return [stage,(titleOf(stage)||'All statuses')+' ('+fmt(n)+')'];
 });
 const status=selectBox('status',stages,filters.status||'','Review status','data-filter');
 const list=assigned.length?pages(results,['Applicant','First-choice major','Submitted','Status',''],a=>appRow(a,'review')):
  empty('No applications assigned to you need review this intake.');
 return caseHeader()+caseTools(status,sort,assigned)+'<section class="card review-list">'+list+'</section>';
}
function caseList(){
 const offer=page==='offers',interview=page==='interviews';
 const stat=offer?['Approved','Issued','Accepted','Declined','Expired']:interview?['Pending','Pass','Fail','Waitlist']:statuses;
 const list=page==='applications'?allApplications():cohort().filter(a=>offer?!!a.offer:!!a.when);
 const hdr=['Applicant',offer?'Offered major & scholarship':'First-choice major',...(offer?['Deadline','Offer status']:interview?['Interview time','Outcome']:['Submitted','Status','Assigned to']),''];
 const results=list.filter(a=>{
  const m=offer?a.offer.major:a.prefs[0];
  return matchesCase(a,m)&&

   (!filters.status||filters.status===(offer?a.offer.status:interview?a.outcome||'Pending':a.status))&&(!filters.scholarship||a.offer?.components.some(c=>c.id==filters.scholarship))&&
   (!filters.rate||a.offer?.rate==filters.rate)&&(!filters.due||a.offer?.deadline<=now());
 });
 const sort=filters.sort||'new';
 const key=a=>interview?a.when:offer?a.offer.approved:a.submitted;
 results.sort((a,b)=>sort==='name'?a.name.localeCompare(b.name):sort==='rate'?(b.offer?.rate||0)-(a.offer?.rate||0):key(a).localeCompare(key(b))*(sort==='old'?1:-1));
 const status=filterBox('status',interview?'All outcomes':'All statuses',stat.map(s=>[s,titleOf(s)]));
 return caseHeader()+caseTools(status,sort,list)+
 '<section class="card review-list '+page+'">'+pages(results,hdr,a=>appRow(a,page))+'</section>';
}
const row=(title,desc='',actions='')=>`<div class="item"><div><b>${esc(title)}</b>${desc?'<p>'+esc(desc)+'</p>':''}</div><div class="actions">${actions}</div></div>`;
function historyView(a){
 const o=a.offer;
 const events=a.history.map(h=>[h.at,[titleOf(h.from),titleOf(h.to)].filter(Boolean).join(' → '),h.by,h.reason]);
 if(a.recorded)events.push([a.recorded,titleOf(a.outcome),a.recordedBy||'Admissions team']);
 for(const e of a.evaluations||[])events.push([e.at,major(e.major).name+' · '+e.decision,e.by,e.reason]);
 if(o)for(const [key,label,by] of [['approved','Offer approved',o.approvedBy],['issued','Offer issued',o.issuedBy],['responded',o.status,a.name],['expired','Expired','System'],['applied','Scholarship applied',o.appliedBy]])if(o[key])events.push([o[key],label,by||'Admissions team']);
 return events.sort((a,b)=>b[0].localeCompare(a[0])).map(([d,t,by,reason])=>row(t,dateStr(d,true)+' · '+by+(reason?' · '+reason:''))).join('')||empty('No changes recorded.');
}
function evidencePanel(a){
 return a.evidence.map(e=>{
  let actions=badge(e.status);
  if(e.type!=='Reference')actions+=e.downloadable===0?'<small>Seed record · no file</small>':mini('file','document:'+e.id,'View evidence');
  if(a.status==='UnderReview'&&e.status==='Pending')actions+=button('Verify','verify:'+e.type+':'+e.id,'check','btn sm primary')+button('Reject','deny:'+e.type+':'+e.id,'','btn sm danger');
  const info=[docKind(e),e.related?.join(', '),e.by,e.at?dateStr(e.at,true):'',e.reason].filter(Boolean).join(' · ');
  return row(e.name,info,actions);
 }).join('')||empty('No submitted evidence.');
}
function offerDetails(a){
 const o=a.offer;
 if(!o||(!admin()&&!o.issued))return empty('Your admission offer will appear here once issued.');
 const m=major(o.major),pending=o.status==='Issued'&&o.deadline>now();
 let actions='';
 if(admin()){
   if(o.status==='Approved'&&a.status==='Interview')actions=`<form data-form="issue" class="foot"><small>Applicants have 14 days from issue to respond.</small><div class="actions">${demo?'':button('Cancel approval','askCancelApproval','','btn danger')}${submit('Issue offer')}</div></form>`;
   if(o.status==='Accepted'&&!o.applied)actions='<div class="foot">'+button('Record scholarship','askApply','check','btn primary')+'</div>';
 }else if(pending)actions='<div class="foot">'+button('Decline','answer:Decline','','btn danger')+button('Accept offer','answer:Accept','check','btn primary')+'</div>';
 return `<div class="stack"><div class="between"><div><h2>${esc(m.name)}</h2><p>${esc(college(m.college).name)}</p></div>${badge(o.status)}</div>
 <div class="grid">${kv('Final scholarship',o.rate+'%')}${kv('Response deadline',dateStr(o.deadline,true))}</div>
 <div>${!o.components.some(s=>s.category==='MeritBased')?row('Default tuition subsidy','','35%'):''}${o.components.map(s=>row(s.name,titleOf(s.category),s.rate+'%')).join('')}</div>
 ${o.applied?row('Scholarship recorded',dateStr(o.applied,true),badge('Verified','Applied')):''}
 ${o.status==='Issued'&&!pending?'<p>The response deadline has passed. Expiration is awaiting processing.</p>':''}
 ${actions}</div>`;
}
function decide(a){
 let main='',extra='';
 if(a.offer)return offerDetails(a);
 switch(a.status){
 case 'Submitted':main=button('Start review','start','file','btn primary');break;
 case 'UnderReview':
   main=verified(a)?`<form data-form="schedule" class="stack">${input('when','Interview date and time',addDays(now(),1).slice(0,16),'datetime-local','required')}${submit('Pass form & schedule interview')}</form>`:`<p>Verify all documents and references to pass the form review.</p>${button('Review evidence','caseTab:evidence','shield','btn primary')}`;break;
 case 'Interview':
   if(a.outcome==='Pass')return evaluateForm(a);
   main=badge('Verified','Form passed')+kv('Interview',dateStr(a.when,true))+(a.when<=now()?`<form data-form="result" class="stack">${selectField('result','Outcome',[['','Choose outcome'],'Pass','Fail',...(!a.outcome?['Waitlist']:[])],'','required')}${submit('Record outcome')}</form>`:'<p>Record the outcome after the interview starts.</p>'+(demo?button('Advance demo to interview','advance:'+a.id,'clock'):''));break;
 default:main=badge(a.status)+'<p>This application is closed.</p>';
 }
 if(['UnderReview','Interview'].includes(a.status))extra=button('Reject application','reject','','btn danger');
 const reviewers=(db.reviewers||[]).filter(r=>r.id!==me.id);
 if(reviewers.length&&['Submitted','UnderReview','Interview'].includes(a.status)&&!['Pass','Fail'].includes(a.outcome)){
  extra+=`<form data-form="reassign" class="stack"><hr>${selectField('newAdmin','Reassign to',[['','Choose a reviewer'],...reviewers.map(r=>[r.id,r.name+' · #'+r.id])],'','required')}<small>After reassignment this case will leave your queue.</small>${submit('Reassign application')}</form>`;
 }
 return '<div class="stack">'+main+'<div>'+extra+'</div></div>';
}
// Ranked majors are evaluated in order; the first eligible one moves on to the scholarship terms.
function evaluateForm(a){
 const done=a.evaluations||[],chosen=done.find(e=>e.decision==='Eligible');
 if(chosen)return awardForm(a,chosen.major);
 const n=done.length,id=a.prefs[n];
 return `<form data-form="evaluate" class="stack">
 ${done.map((e,i)=>row((i+1)+'. '+major(e.major).name,e.reason,badge('Rejected',e.decision))).join('')}
 <input type="hidden" name="major" value="${id}">${kv('Preference '+(n+1)+' of '+a.prefs.length,major(id).name)}
 ${selectField('decision','Admission decision',[['','Choose decision'],'Eligible','Ineligible'],'','required')}
 ${area('reason','Decision reason','','required maxlength="500"')}
 <p class="hint">This decision is final. ${n+1<a.prefs.length?'If ineligible, the next preference is evaluated.':'If ineligible, the application is rejected.'}</p>
 <div class="between">${button('Reject application','reject','','btn danger')}${submit('Record decision')}</div></form>`;
}
function awardForm(a,id){
 const list=db.scholarships.filter(s=>s.status==='Active'),merits=list.filter(s=>s.category==='MeritBased');
 return `<form data-form="approve" class="stack">
 <input type="hidden" name="major" value="${id}">${kv('Admitted preference',(a.prefs.indexOf(id)+1)+'. '+major(id).name)}
 <label>Merit award<select name="merit" id="merit"><option value="0">Default tuition subsidy · 35%</option>${merits.map(s=>{const why=qualification(s,a,id);return `<option value="${s.id}" ${why?'disabled':''}>${esc(s.name)} · ${s.rate}%${why?' — '+esc(why):''}</option>`}).join('')}</select></label>
 <div><h3>Recommended encouragement scholarships</h3><p class="hint">Check the evidence, including graduation for Vinschool, before confirming eligibility.</p>
 ${list.filter(s=>s.category==='SpecialEncouragement').map(s=>{const why=qualification(s,a,id);return `<label class="item inline"><input type="checkbox" name="awards" value="${s.id}" ${why?'disabled':''}><span>${esc(s.name)} · +${s.rate}%<br><small>${esc(why||s.criteria)}</small></span></label>`}).join('')}</div>
 <div class="callout between"><b>Approved scholarship</b><h2 id="total">35%</h2></div>
 <label class="inline"><input type="checkbox" name="confirmed" required>I confirm the selected major, eligibility evidence and final scholarship rate.</label>
 <div class="between">${button('Reject application','reject','','btn danger')}${submit('Approve terms')}</div></form>`;
}
function activeCase(){return byId(db.apps,focusID)}
async function openSubmission(id){
 ensure(admin()&&!reporting()&&!demo,'Administrator access required.');
 focusID=null;
 const a=await api('applications/'+id);
 dialog('Application #'+a.id,`<div class="stack">
  <div class="between case-summary"><h2>${esc(a.name)}</h2><div class="actions">${badge(labelStatus(a))}${badge('readonly','Read only')}</div></div>
  <div class="grid subcard">${kv('Assigned to',reviewerLabel(a))}${kv('Submitted',dateStr(a.submitted,true))}</div>
  ${profileSummary(a)}</div>`,true);
}
// Keep the next assigned file available even if a decision removes this one from the queue.
let nextReviewId=null;
async function openCase(id,tab){
 ensure(admin(),'Administrator access required.');
 let a=byId(db.apps,id);ensure(a?.submitted,'Application unavailable.');
 if(!demo)Object.assign(a,await api('cases/'+a.id));
 if(page==='review'&&!tab){
  const rows=queueRows().results,index=rows.findIndex(x=>x.id===a.id);
  nextReviewId=index<0?null:rows[index+1]?.id;
  if(index>=0&&Math.floor(index/pageSize)+1!==pageNum){
   pageNum=Math.floor(index/pageSize)+1;render();
  }
 }
 focusID=a.id;if(demo)hydrate(a);drawerTab=tab||(a.status==='UnderReview'?'evidence':'decision');
 showCase();
}
function showCase(){
 const a=activeCase();
 const next=page==='review'&&nextReviewId&&queueRows().results.some(x=>x.id===nextReviewId)
  ?button('Next in queue','case:'+nextReviewId,'arrow','btn sm next-review'):'';
 const pending=count(a.evidence,e=>e.status==='Pending');
 const body=drawerTab==='decision'?decide(a):drawerTab==='profile'?profileSummary(a):drawerTab==='evidence'?evidencePanel(a):historyView(a);
 dialog('Application #'+a.id,`<div class="stack"><div class="between case-summary"><div class="identity">${avatar(a.name,a.id)}<div><h2>${esc(a.name)}</h2><small>Applicant #${esc(a.applicantId??a.owner)} · ${esc(a.email)}</small></div></div><div class="actions">${badge(labelStatus(a))}${next}</div></div>
 ${page==='applications'?kv('Assigned to',reviewerLabel(a)):''}
 ${tabBar([['decision',a.offer?'Offer':'Decision'],['profile','Profile'],['evidence','Evidence'+(pending?' ('+pending+')':'')],['history','History']],drawerTab,'caseTab')}<div id="casebody">${body}</div>
 ${drawerTab==='evidence'&&verified(a)&&a.status==='UnderReview'?button('Continue to decision','caseTab:decision','arrow','btn primary'):''}</div>`,true);
}
function reasonDialog(item,type=''){
 dialog(item?'Reject evidence':'Reject application',`<form data-form="reason"><input name="item" type="hidden" value="${item||''}"><input name="type" type="hidden" value="${esc(type)}">${area('reason','Decision reason','','required maxlength="500"')}<div class="foot">${button('Back','caseTab:'+(item?'evidence':'decision'))}${submit('Confirm rejection','danger')}</div></form>`);
}
function auditRows(security,sort){
 const events=security?db.logs:cohort().flatMap(a=>(a.history||[]).map(h=>({
  ...h,id:a.id,event:(h.from?titleOf(h.from)+' → ':'')+titleOf(h.to)
 })));
 // The API sends local ISO timestamps. Sort the matching records before paging.
 return events.filter(x=>match(x.by,x.event,x.id||'',x.result||''))
  .sort((a,b)=>sort==='old'?a.at.localeCompare(b.at):b.at.localeCompare(a.at));
}
function audit(){
 const security=filters.type==='security',sort=filters.sort||'new';
 const rows=auditRows(security,sort);
 return heading('Audit log',security?'Up to 500 recent events in the past 365 days.':'Read-only history of assigned cases.',security?'':periodPicker())+
 tabBar([['history','Application history'],['security','Security events']],security?'security':'history','audit')+toolsBar(selectBox('sort',[['new','Newest first'],['old','Oldest first']],sort,'Sort','data-filter'))+
 '<div class="card">'+pages(rows,['Date and time','Actor',security?'Event':'Status change',security?'Result':'Application'],x=>tr([dateStr(x.at,true),esc(x.by),esc(x.event),security?badge(x.result):button('#'+x.id,'case:'+x.id,'','textbtn')]))+'</div>';
}
