'use strict';
const reportLogin=document.documentElement.dataset.mode==='reports';
let authPage='login',busy=false,resetToken='';
const campusPhoto=()=>'<div class="vinuni-photo" role="img" aria-label="VinUniversity campus"></div>';
function authField(name,label,type,ico,hint,attrs){
 return `<label>${esc(label)}<span class="auth-input">${icon(ico,19)}<input name="${name}" type="${type}" placeholder="${esc(hint)}" required ${attrs}></span></label>`;
}
function authScreen(){
 if(reportLogin)return '<div class="auth"><section>'+brand()+'<div class="auth-caption"><h1>Admissions reports</h1><p>Aggregate access · ScholarLink</p></div>'+campusPhoto()+'</section><main><div class="stack"><small class="institution">VinUniversity</small><h1>Sign in to reports</h1><form data-form="login" class="stack">'+input('password','Local report passphrase','','password','required autocomplete="current-password"')+submit('Sign in')+'</form><div class="error" role="alert"></div></div></main></div>';
 const register=authPage==='register',login=authPage==='login',reset=authPage==='reset',forgot=authPage==='forgot';
 const title={login:'Welcome back',register:'Create an applicant account',forgot:'Reset your password',reset:'Choose a new password'}[authPage];
 return `<div class="auth"><section>${brand()}<div class="auth-caption"><h1>Admissions &<br> scholarships</h1><p>Apply to VinUniversity, track your interview and review your admission offer.</p></div>${campusPhoto()}</section>
 <main><div class="stack"><small class="institution">VinUniversity</small><h1>${title}</h1>${demo?'<p>Practice mode · Use synthetic details only. Sign in with a demo role or a test account created in this tab.</p>':''}
 <form data-form="${authPage}" class="stack">
 ${register?authField('name','Full name','text','user','Your full name','maxlength="120" autocomplete="name"'):''}
 ${!reset?authField('email','Email address','email','mail','you@example.com','autocomplete="email"'):''}
 ${!forgot?authField('password',login?'Password':'Password (at least 8 characters)','password','lock',login?'Enter your password':'Choose a password',login?'autocomplete="current-password"':'minlength="8" autocomplete="new-password"'):''}
 ${login?button('Forgot password?','auth:forgot','','textbtn'):''}
 <button class="btn primary" type="submit">${login?'Sign in':register?'Create account':forgot?'Request reset link':'Update password'}${icon('arrow',18)}</button></form>
 <div class="error" role="alert"></div>
 <div class="auth-switch">${login?'New to ScholarLink? ':''}${button(login?'Create an applicant account':'Back to sign in',login?'auth:register':'auth:login','','textbtn')}</div>
 ${demo&&login?'<div class="actions">'+button('Applicant demo','role:2','user')+button('Admin demo','role:1','shield')+'</div>':''}
 </div></main></div>`;
}
function notifications(){
 if(reporting())return [];
 if(admin()){
  const pending=reviewCases().length,ready=count(cohort(),a=>a.offer?.status==='Accepted'&&!a.offer.applied);
  return [...(pending?[[pending+(pending===1?' application':' applications')+' in your review queue','go:review']]:[]),
   ...(ready?[[ready+(ready===1?' accepted offer':' accepted offers')+' awaiting scholarship recording','go:offers:Accepted']]:[])];
 }
 const a=mine();
 if(!a)return [];
 return a.offer?.issued?[[titleOf(a.offer.status)+' · '+major(a.offer.major).name,'go:offer']]:[[titleOf(labelStatus(a))+' · Application #'+a.id,'go:application']];
}
function render(){
 if(!me){$('#app').innerHTML=authScreen();return}
 const view=admin()?({overview,review:reviewQueue,applications:caseList,interviews:caseList,offers:caseList,academics:catalogue,accounts:catalogue,slots:catalogue,scholarships:catalogue,reports,audit}[page]||overview):portal;
 const content=view();$('#app').innerHTML=shell(content);
 document.title='ScholarLink · '+(page==='review'?'Review queue':page.charAt(0).toUpperCase()+page.slice(1));
}
// Restore a reviewer's place only on navigation between work views.
// Explicit links such as the overview KPIs always apply their own filter.
const casePositions=new Map();
function go(key,status,restore=false){
 closeDialog();document.body.classList.remove('toggled');
 if(admin()&&!reporting()&&caseViews.includes(page))casePositions.set(page,{filters,pageNum});
 const saved=restore&&casePositions.get(key);
 page=key;part=key==='application'&&mine()?.status==='Draft'?6:0;
 filters=saved?.filters||(status?{status}:{});pageNum=saved?.pageNum||1;focusID=null;render();window.scrollTo(0,0);
}
function setSession(user){
 casePositions.clear();page='overview';catalogueTab='majors';
 me=user;draft=null;period=(db.periods?.find(isOpen)||db.periods?.filter(x=>x.status!=='Planned').at(-1)||db.periods?.at(-1))?.id;
 go(reporting()?'reports':admin()?'review':'overview');
}
async function reload(){
 db=await api('workspace');me=db.user;
}
async function change(action,x={},msg='Changes saved'){
 const keep=action==='reassign'?null:focusID;
 if(demo)demoAction(action,x);else{await api('actions/'+action,x);await reload();if(action==='save'||action==='copy')draft=clone(mine());if(action==='reassign')focusID=null}
 closeDialog();render();
 if(keep&&admin()&&x.id===keep&&action!=='entity'){
  await openCase(keep,action==='verify'?'evidence':'decision');
 }
 if(msg)toast(msg);
}
async function saveDraft(){
 ensure(draft&&draft.status==='Draft','No editable draft.');
 ensure(words(draft.profile.essay)<=400,'The personal statement exceeds 400 words.');
 await change('save',{id:draft.id,profile:draft.profile,prefs:draft.prefs,revision:draft.revision??0},'Draft saved');
}
function demoPicker(){
 const custom=db.users.filter(u=>u.id!==2&&u.role==='Applicant'&&u.dirty&&u.status==='Active'&&demoAuth.has(u.id));
 dialog('Demo workspace',`<div class="stack"><p>Synthetic data · ${dateStr(now(),true)}. Changes are shared between roles on this browser.</p>
 ${button('Administrator · Nguyễn Mai Anh','role:1','shield')}
 ${button('Applicant · Lê Khánh Linh','role:2','user')}
 ${custom.map(u=>button('Applicant · '+u.name,'role:'+u.id,'user')).join('')}
 ${admin()?button('Advance one day','day','clock'):''}
 ${button('Sign out','logout','exit')}${button('Reset demo data','askReset','','btn danger')}</div>`);
}
function findCases(q=''){
 const l=q.toLowerCase().replace(/^#/,'').trim();
 $('#hits').innerHTML=allApplications().filter(a=>[a.name,a.id,a.owner,a.applicantId,a.reviewerName].join(' ').toLowerCase().includes(l))
  .sort((a,b)=>Number(b.id===+l)-Number(a.id===+l)||b.submitted.localeCompare(a.submitted)).slice(0,8)
  .map(a=>row(a.name,'#'+a.id+' · '+(major(a.prefs[0])?.name||'—')+' · Assigned to '+reviewerLabel(a),button('Open',directoryAction(a),'right','textbtn'))).join('')||empty();
}
function searchDialog(){
 if(!admin()||reporting())return;
 dialog('Search assigned applications','<input id="lookup" aria-label="Applicant, ID or reviewer" placeholder="Applicant, ID or reviewer"><div id="hits"></div>');findCases();$('#lookup').focus();
}
async function authSubmit(k,v){
 if(!demo){
  const response=await api('auth/'+k,{...v,...(k==='reset'?{token:resetToken}:{})});
  if(response.csrf)db.csrf=response.csrf;db.mailEnabled=response.mailEnabled;
  if(k==='login'||(k==='register'&&response.authenticated)){await reload();setSession(db.user);return}
 }else{
  const user=db.users.find(x=>x.email.toLowerCase()===v.email?.trim().toLowerCase());
  if(k==='register'){
    ensure(!user&&v.name.trim(),'Enter a unique email and full name.');
    const n={id:nextId(db.users),name:v.name.trim(),email:v.email.trim(),status:'Active',role:'Applicant',dirty:true};
    db.users.push(n);demoAuth.set(n.id,await testDigest(v.password));record('LOGIN_SUCCESS','Success',n.name);persist();setSession(n);return;
  }
  if(k==='login'){
    if(!user||user.status!=='Active'||demoAuth.get(user.id)!==await testDigest(v.password)){
      record('LOGIN_FAILURE','Failure');persist();throw Error('Invalid credentials. Use a demo role or an account created in this tab.');
    }
    record('LOGIN_SUCCESS','Success',user.name);persist();setSession(user);return;
  }
  if(k==='forgot'){
    record('PASSWORD_RESET_REQUEST');persist();
    localReset=user&&demoAuth.has(user.id)?{id:user.id,until:Date.now()+900000}:null;
  }
  if(k==='reset'){
    ensure(localReset&&Date.now()<localReset.until,'This practice link is invalid or expired.');
    demoAuth.set(localReset.id,await testDigest(v.password));localReset=null;record('PASSWORD_RESET_SUCCESS');persist();
  }
 }
 authPage='login';render();
 if(k==='forgot'&&!demo&&!db.mailEnabled)dialog('Password reset is not available','<p>ScholarLink cannot send password reset emails right now. If you remember your password, go back and sign in. If not, please contact the Admissions Office for help.</p>');
 else if(k==='forgot')dialog('Check your email','<p>If this address is registered, you will receive a single-use reset link that works for 15 minutes. If it does not arrive, check your spam folder.</p>'+(demo?'<div class="foot">'+button('Simulate opening reset link','auth:reset','mail')+'</div>':''));
 else toast(k==='reset'?'Password updated. Sign in again.':'Account created. Sign in to continue.');
}
async function testDigest(value){
 // Ephemeral demo comparison only. The Flask service must independently use Argon2id.
 const salt=crypto.getRandomValues(new Uint8Array(16));
 if(!testDigest.salt)testDigest.salt=salt.join('.');
 return Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256',new TextEncoder().encode(testDigest.salt+value)))).join('.');
}
async function handle(action){
 const [k,v,z]=action.split(':'),id=focusID;
 switch(k){
 case 'refresh':await reload();render();toast('Data refreshed');return;
 case 'toggle':document.body.classList.toggle('toggled');return;
 case 'close':closeDialog();return;
 case 'go':go(v,z);return;
 case 'view':go(v,undefined,true);return;
 case 'next':pageNum++;render();return;
 case 'prev':pageNum--;render();return;
 case 'trend':moveTrend(v);return;
 case 'clear':filters=page==='audit'?{type:filters.type}:{};pageNum=1;render();return;
 case 'export':exportCSV();return;
 case 'search':searchDialog();return;
 case 'account':dialog('My account',`<div class="stack">${kv('Name',me.name)}${kv('Email',me.email)}${kv('Role',me.role)}${demo?button('Switch demo role','demo','switch'):''}${button('Sign out','logout','exit')}</div>`);return;
 case 'notifications':dialog('Notifications',notifications().map(([title,act])=>row(title,'',mini('right',act,'Open'))).join('')||empty('You’re up to date.'));return;
 case 'help':if(reporting()){dialog('Reporting access','<p>Read-only MySQL aggregates. Refresh after changes to the database. Filter scholarships by merit tier. No applicant identities are loaded.</p>');return}dialog('Using ScholarLink','<div class="stack"><p>'+(admin()?'Applications opens your review queue. Assigned applications lists your cases for this intake. Analytics shows aggregate results across reviewers. Use Submitted for new files or Under review to resume. Next in queue follows your filters and sort order. Open Interviews to record an outcome or Offers to check a deadline.</p><p>Analytics contains Overview and Reports. Find scholarship slots under Scholarships. Settings contains academic setup and applicant accounts.':'Complete your profile and rank up to three different majors. Once submitted, your profile is locked. Check Admission offer for the response deadline.')+'</p>'+(demo?'<p>Use Switch demo role to try both sides. The simulation clock starts on December 24, 2026. Only synthetic data belongs here.</p>'+button('Switch demo role','demo','switch'):'')+'</div>');return;
 case 'demo':if(demo)demoPicker();return;
 case 'role':if(demo){const u=byId(db.users,v);ensure(u?.status==='Active','This account is inactive.');if(me)record('LOGOUT');record('LOGIN_SUCCESS','Success',u.name);persist();setSession(u)}return;
 case 'logout':if(demo){record('LOGOUT');persist()}else{db=await api('auth/logout',{})}authPage='login';setSession(null);return;
 case 'auth':closeDialog();authPage=v;render();return;
 case 'askReset':confirmAction('Reset practice data?','All local changes in this demo will be cleared.','reset','Reset demo',true);return;
 case 'reset':if(demo){db=fixtures();demoFiles.clear();demoAuth.clear();localReset=null;persist();setSession(db.users[0])}return;
 case 'day':if(demo)await change('advance',{at:addDays(now(),1)},'Practice clock advanced');return;
 case 'case':await openCase(+v);return;
 case 'submission':await openSubmission(+v);return;
 case 'caseTab':drawerTab=v;showCase();return;
 case 'start':await change('start',{id},'Review started');drawerTab='evidence';showCase();return;
 case 'verify':{
   const e=activeCase().evidence.find(x=>x.id===+z&&x.type===v);
   await change('verify',{id,item:e.id,type:e.type,decision:'Verified'},'Verified');return;
 }
 case 'deny':reasonDialog(+z,v);return;
 case 'reject':reasonDialog();return;
 case 'document':{
   const e=activeCase().evidence.find(x=>x.id===+v&&x.type!=='Reference');
   if(demo||e.downloadable===0){
     const file=demo?demoFiles.get(e.key):null;
     if(file)download(file,e.name);
     else dialog('Document details',row(e.name,e.type)+'<p>'+(e.key?'This practice file is no longer in memory.':'This is a synthetic evidence record. No original file is attached.')+'</p><div class="foot">'+button('Back to evidence','caseTab:evidence','back')+'</div>');
   }else location.assign('./api/cases/'+id+'/files/'+encodeURIComponent(e.id));
   return;
 }
 case 'ownFile':location.assign('./api/applications/'+v+'/documents/'+encodeURIComponent(z));return;
 case 'advance':if(demo){await change('advance',{at:activeCase().when,id},'Practice clock advanced')}return;
 case 'askApply':confirmAction('Record scholarship?','This records the agreed '+activeCase().offer.rate+'% scholarship once. It does not transfer money.','apply','Record scholarship');return;
 case 'askCancelApproval':confirmAction('Cancel this approval?','The approved terms are removed. You can then choose other terms or reject the application.','cancelApproval','Cancel approval',true);return;
 case 'cancelApproval':await change('cancelApproval',{id,offer:activeCase().offer.id},'Approval cancelled');return;
 case 'addAdmin':addAdminDialog();return;
 case 'apply':await change('apply',{id,offer:activeCase().offer.id});return;
 case 'expire':if(demo)await change('expire',{},'Overdue offers processed');return;
 case 'audit':filters={type:v};pageNum=1;render();return;
 case 'catalog':catalogueTab=v;go('academics');return;


 case 'edit':editEntity(v,z?+z:null);return;


 case 'sameAddress':for(const suffix of ['Country','ProvinceOrCity','WardOrCommune','StreetAddress'])draft.profile['permanent'+suffix]=draft.profile['current'+suffix]||'';render();return;
 case 'copyPrompt':confirmAction('Copy previous details?','This replaces unsaved entries. Upload new documents and choose your majors again.','copy:'+v,'Copy profile');return;
 case 'copy':await change('copy',{id:mine().id,source:+v},'Profile copied. Check your details.');return;
 case 'create':await change('create',{period},'Draft created');go('profile');return;
 case 'part':part=+v;page=part<6?'profile':'application';render();window.scrollTo(0,0);return;
 case 'add':draft.profile[v].push(v==='grades'?{scale:'10'}:{});render();return;
 case 'remove':removeItem(v,+z);return;
 case 'save':await saveDraft();return;
 case 'askSubmit':confirmAction('Submit your application?','You cannot edit your profile, documents or major choices after submission.','submit','Submit application');return;
 case 'submit':ensure(!issues(draft).length,issues(draft)[0]?.msg);await saveDraft();await change('submit',{id:draft.id,revision:draft.revision??0},'Application submitted');draft=null;go('application');return;
 case 'askWithdraw':confirmAction('Withdraw your application?','You cannot apply again for this admission period.','withdraw','Withdraw',true);return;
 case 'withdraw':await change('withdraw',{id:mine().id},'Application withdrawn');return;
 case 'answer':confirmAction(v+' this offer?','Your response is final. The agreed scholarship covers '+mine().offer.rate+'% of tuition.','respond:'+v,v+' offer',v==='Decline');return;
 case 'respond':await change('respond',{id:mine().id,offer:mine().offer.id,response:v},'Response recorded');return;
 }
}
async function submitForm(form){
 const data=new FormData(form),v=Object.fromEntries(data),id=focusID,k=form.dataset.form;
 if(['login','register','forgot','reset'].includes(k))return authSubmit(k,v);
 if(k==='editor'){await saveDraft();await handle('part:'+Math.min(7,part+1));return}
 if(k==='entity'){
  const key=form.dataset.key;
  for(const name in v)if(typeof v[name]==='string')v[name]=v[name].trim();
  if('name'in v)ensure(v.name,'Name is required.');
  for(const n of ['college','scholarship','rate','max'])if(n in v)v[n]=+v[n];
  if(['periods','scholarships'].includes(key))v.majors=data.getAll('majors').map(Number);
  ensure(!v.start||!v.end||v.start<=v.end,'Closing date cannot precede opening date.');
  await change('entity',{key,id:+form.dataset.id,values:v,period:+form.dataset.period});return;
 }
 if(k==='reason'){
   const reason=v.reason.trim();ensure(reason,'Enter a reason.');
   if(v.item)await change('verify',{id,item:+v.item,type:v.type,decision:'Rejected',reason});
   else await change('reject',{id,reason});return;
 }
 if(k==='createAdmin'){await change(k,v,'Administrator account created');return}
 if(k==='reassign'){await change(k,{id,newAdmin:+v.newAdmin},'Application reassigned');return}
 if(k==='schedule')await change(k,{id,when:v.when+':00'});
 if(k==='result')await change(k,{id,result:v.result});
 if(k==='evaluate')await change(k,{id,major:+v.major,decision:v.decision,reason:v.reason.trim()},'Decision recorded');
 if(k==='approve')scholarshipRate([+v.merit,...data.getAll('awards').map(Number)].filter(Boolean).map(scholarship));
 if(k==='approve')await change(k,{id,major:+v.major,awards:[+v.merit,...data.getAll('awards').map(Number)].filter(Boolean),confirmed:!!v.confirmed},'Terms approved');
 if(k==='issue')await change(k,{id,offer:activeCase().offer.id,},'Offer issued');
}
async function run(fn){
 if(busy)return;busy=true;
 try{await fn()}catch(e){fail(e)}finally{busy=false}
}
document.addEventListener('click',e=>{
 const t=e.target.closest('[data-act]');if(t&&!t.disabled){e.preventDefault();run(()=>handle(t.dataset.act))}
});
document.addEventListener('submit',e=>{e.preventDefault();run(()=>submitForm(e.target))});
document.addEventListener('input',e=>{
 const t=e.target;
 if(t.id==='lookup')findCases(t.value);
 if(t.id==='query'){
  const pos=t.selectionStart;filters.q=t.value;pageNum=1;render();$('#query').focus();$('#query').setSelectionRange(pos,pos);
 }
 if(t.closest('#editor')&&t.tagName!=='SELECT'&&t.type!=='file')updateDraft(t);
});
document.addEventListener('change',e=>run(async()=>{
 const t=e.target;
 if(t.id==='intake'){
  if(draft&&JSON.stringify(draft)!==JSON.stringify(mine())&&!confirm('You have unsaved changes. Switch intake without saving?')){t.value=period;return}
  casePositions.clear();period=+t.value;filters={};pageNum=1;part=0;draft=null;render();return}
 if(t.id==='trendEnd'){
  if(!t.value){delete filters.trendEnd;render();return}
  if(!t.reportValidity())return;
  filters.trendEnd=t.value;render();return;
 }
 if(t.id.startsWith('granularity')){group=t.value;render();return}
 if(t.hasAttribute('data-filter')){
  if(['from','to','yearScope','major','college','tier'].includes(t.name)){
   if((t.name==='from'&&filters.to&&t.value>filters.to)||(t.name==='to'&&t.value&&t.value<filters.from)){t.value=filters[t.name]||'';throw Error('Choose a start date no later than the end date.')}
   for(const key of ['trendYear','trendMonth','trendEnd'])delete filters[key];
  }
  filters[t.name]=t.value;pageNum=1;render();return;
 }
 if(t.name==='merit'||t.name==='awards'){
   const f=new FormData(t.form);
   $('#total').textContent=scholarshipRate([+f.get('merit'),...f.getAll('awards').map(Number)].filter(Boolean).map(scholarship))+'%';return;
 }
 if(t.id==='docType'){
   if(t.value==='Other'){$('#linkTo').innerHTML='<label>Specify the document type<input id="docOther" maxlength="80" placeholder="For example, portfolio"></label>';$('#docOther').focus();return}
   const key=docLinks[t.value];$('#linkTo').innerHTML=key?draft.profile[key].map((x,i)=>`<label class="inline"><input type="checkbox" name="docLink" value="${i}">${esc(entryName(x)||'Entry '+(i+1))}</label>`).join('')||'<small>Add a matching entry first.</small>':'';return;
 }
 if(t.id==='upload'){try{await uploadFile(t.files[0])}finally{t.value=''}return}
 if(t.closest('#editor')&&t.tagName==='SELECT')updateDraft(t);
}));
document.addEventListener('keydown',e=>{
 if((e.metaKey||e.ctrlKey)&&e.key.toLowerCase()==='k'&&admin()&&!$('#modal').open){e.preventDefault();searchDialog()}
 if(e.key==='Escape')document.body.classList.remove('toggled');
});
async function init(){
 if(demo){db=restore();setSession(db.users[0]);return}
 try{
   db=await api('session');resetToken=new URLSearchParams(location.hash.slice(1)).get('reset')||'';
   if(resetToken&&!reportLogin){history.replaceState(null,'',location.pathname);authPage='reset';render();return}
   if(db.user){await reload();setSession(db.user)}else render();
 }catch(e){$('#app').innerHTML='<main><h1>Unable to load ScholarLink</h1><p>'+esc(e.message)+'</p>'+button('Try again','retry','','btn')+'</main>'}
}
document.addEventListener('click',e=>{if(e.target.dataset.act==='retry')init()});
init();
