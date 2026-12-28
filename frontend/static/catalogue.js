'use strict';
const entityNames={majors:'major',colleges:'college',periods:'period',rounds:'round',scholarships:'scholarship',slots:'allocation',users:'account'};
function entities(key,intake=period){return key==='rounds'?(byId(db.periods,intake).rounds||[]):db[key]}
function catalogue(){
 const showRounds=(current()?.rounds?.length||0)>1;
 if(page==='academics'&&catalogueTab==='rounds'&&!showRounds){
  catalogueTab='periods';filters={};pageNum=1;
 }
 const academic=page==='academics',key=academic?catalogueTab:page==='accounts'?'users':page;
 const slot=key==='slots',school=key==='scholarships',accounts=key==='users';
 let list=entities(key).filter(x=>slot?x.period===period:accounts?x.role==='Applicant':true);
 const statusList=[...new Set(list.map(x=>x.status))];
 const title=academic||accounts?'Settings':'Scholarships';
 const tabs=academic||accounts?sectionTabs(title,[
  ['catalog:majors','Majors'],['catalog:colleges','Colleges'],['catalog:periods','Admission periods'],
  ...(showRounds?[['catalog:rounds','Rounds']]:[]),['accounts','Applicant accounts']
 ],accounts?'accounts':'catalog:'+key):sectionTabs(title,[['scholarships','Scholarships'],['slots','Scholarship slots']]);
 const cols={majors:['Major','College'],colleges:['College','Code'],periods:['Period','Dates','Majors'],rounds:['Round','Dates'],users:['Applicant','User ID','Email'],scholarships:['Scholarship name','Type','Scholarship (%)','Capacity'],slots:['College','Scholarship','Maximum','Reserved','Consumed','Available']}[key];
 const filtersHTML=(slot||key==='majors'?filterBox('college','All colleges',db.colleges.map(c=>[c.id,c.code])):'')+
 (slot?filterBox('scholarship','All tiers',choices(db.scholarships.filter(s=>s.capacity==='Limited'))):filterBox('status','All statuses',statusList))+
 (school?filterBox('category','All categories',[['MeritBased','Merit-based'],['SpecialEncouragement','Encouragement']]):'')+
 selectBox('sort',[['name','Name A–Z'],['desc','Name Z–A'],['id','ID ascending'],...(school?[['rate','Highest scholarship']]:[])],filters.sort,'Sort by','data-filter');
 list=list.filter(x=>match(x.name||scholarship(x.scholarship)?.name,x.id,x.email||'',x.code||'',college(x.college)?.code||'')&&['college','scholarship','category','status'].every(k=>!filters[k]||x[k]==filters[k]));
 const name=x=>x.name||college(x.college).code;
 list.sort((x,y)=>filters.sort==='id'?x.id-y.id:filters.sort==='rate'?y.rate-x.rate:name(x).localeCompare(name(y))*(filters.sort==='desc'?-1:1));
 function line(x){
   const edit=(key==='periods'?mini('layers','periodRounds:'+x.id,'Manage rounds for '+x.name):'')+
    mini('edit','edit:'+key+':'+x.id,'Edit '+name(x));
   if(slot){
     const s=slotStats(x);
     return tr([esc(college(x.college).code),esc(scholarship(x.scholarship).name),s.max,s.reserved,s.used,'<b>'+s.available+'</b>',edit]);
   }
   const content=['<b>'+esc(x.name)+'</b>'];
   if(key==='majors')content.push(esc(college(x.college).code));
   if(key==='colleges')content.push(esc(x.code));
   if(key==='rounds'||key==='periods')content.push(dateStr(x.start)+' – '+dateStr(x.end));
   if(key==='periods')content.push(x.majors.length);
   if(accounts)content.push('#'+x.id,esc(x.email));
   if(school)content.push(titleOf(x.category),x.rate+'%',x.capacity);
   return tr([...content,badge(x.status),edit]);
 }
 const buttons=(slot||key==='rounds'?periodPicker():'')+(accounts?'':button('Add '+entityNames[key],'edit:'+key,'plus','btn primary'));
 const desc=slot?'Available = maximum − reserved − consumed. Only limited awards use slots.':school?'Manage merit tiers and encouragement awards. The default 35% subsidy needs no slot.':accounts?'Suspend or deactivate accounts while retaining previous decisions.':'';
 return heading(title,desc,buttons)+tabs+toolsBar(filtersHTML)+
 '<section class="card">'+pages(list,[...cols,...(slot?[]:['Status']),''],line)+'</section>';
}
function periodRounds(intake){
 const p=byId(db.periods,intake);
 const list=entities('rounds',intake).map(r=>row(r.name,dateStr(r.start)+' – '+dateStr(r.end),
  badge(r.status)+mini('edit','roundEditor:'+intake+':'+r.id,'Edit '+r.name))).join('');
 dialog('Rounds · '+p.name,list+'<div class="foot">'+button('Add round','roundEditor:'+intake,'plus','btn primary')+'</div>');
}
function editEntity(key,id,intake=period){
 const old=byId(entities(key,intake),id),x=old||{},isNew=!old;
 const f=(k,t,attr='required',type='text')=>input(k,t,x[k],type,attr);
 const s=(k,t,opts)=>selectField(k,t,opts,x[k],'required');
 const scope=(t)=>`<div class="full stack"><h3>${t}</h3><div class="grid">${db.majors.map(m=>`<label class="inline"><input type="checkbox" name="majors" value="${m.id}" ${x.majors?.includes(m.id)?'checked':''}>${esc(m.name)}</label>`).join('')}</div></div>`;
 const dates=req=>f('start','Opening date',req,'date')+f('end','Closing date',req,'date');
 let content=['slots','users'].includes(key)?'':f('name',key==='periods'?'Academic year (YYYY-YYYY)':'Name','required maxlength="120"');
 if(key==='users')content=kv('Account',x.name)+s('status','Account status',['Active','Suspended','Deactivated']);
 if(key==='slots'){
  const opts=choices(db.scholarships.filter(s=>s.capacity==='Limited'));
  content=(isNew?s('college','College',choices(db.colleges))+s('scholarship','Limited scholarship',opts):kv('College',college(x.college).code)+kv('Scholarship',scholarship(x.scholarship).name))+f('max','Maximum recipients','required min="0" step="1"','number');
 }
 if(key==='majors')content+=s('college','College',choices(db.colleges))+s('status','Status',['Active','Inactive']);
 if(key==='colleges')content+=f('code','Short code','required maxlength="12"')+s('status','Status',['Active','Inactive']);
 if(key==='rounds'||key==='periods')content+=dates('required')+s('status','Status',['Planned','Open','Closed'])+(key==='periods'?scope('Available majors'):'');
 if(key==='scholarships')content+=s('category','Category',[['MeritBased','Merit-based'],['SpecialEncouragement','Encouragement']])+f('rate','Scholarship (%)','required min=".01" max="100" step=".01"','number')+s('capacity','Capacity',['Unlimited','Limited'])+s('status','Status',[['Draft','Draft'],['Active','Published'],['Inactive','Closed'],['Archived','Archived']])+area('criteria','Eligibility criteria',x.criteria,'required')+dates('')+scope('Eligible majors · leave empty for all');
 const title=(isNew?'Add ':'Edit ')+entityNames[key]+(key==='rounds'?' · '+byId(db.periods,intake).name:'');
 dialog(title,`<form data-form="entity" data-key="${key}" data-id="${id||''}" data-period="${intake}"><div class="grid">${content}</div><div class="foot">${old&&x.status==='Draft'?button('Delete draft','delete:'+key+':'+id,'','btn danger'):''}${button('Cancel','close')}${submit('Save changes')}</div></form>`,true);
}
function manageDemo({key,id,values:v,remove,period:p}){
 const arr=entities(key,p),old=byId(arr,id);
 ensure(!id||old,'Record unavailable.');
 if(remove){
  ensure(old?.status==='Draft'&&key==='scholarships'&&!db.slots.some(s=>s.scholarship===id)&&!db.apps.some(a=>a.offer?.components.some(c=>c.id===id)),'Only unused scholarship drafts can be deleted.');
  arr.splice(arr.indexOf(old),1);return;
 }
 if(v.name)ensure(!arr.some(x=>x.id!==id&&x.name.toLowerCase()===v.name.toLowerCase()),'This name is already in use.');
 if(key==='colleges'&&v.status==='Inactive')ensure(!db.majors.some(m=>m.college===id&&m.status==='Active'),'Deactivate this college’s majors first.');
 if(key==='majors'&&v.status==='Active')ensure(college(v.college)?.status!=='Inactive','Choose an active college.');
 if(key==='majors'&&old&&old.college!==v.college)ensure(!db.apps.some(a=>a.prefs.includes(id)),'A referenced major cannot change college.');
 if(key==='periods'){
   ensure(/^\d{4}-\d{4}$/.test(v.name)&&+v.name.slice(5)===+v.name.slice(0,4)+1,'Use a consecutive academic year, such as 2027-2028.');
   ensure(v.majors.length,'Select one or more majors.');
   ensure(!old?.rounds?.some(r=>r.start<v.start||r.end>v.end),'Existing rounds must be within the admission period.');
   ensure(!db.apps.some(a=>a.period===id&&a.status!=='Draft'&&a.prefs.some(m=>!v.majors.includes(m))),'Existing submissions depend on those majors.');
   if(!old)v.rounds=[];
 }
 if(key==='rounds'){
  const intake=byId(db.periods,p);
  ensure(v.start>=intake.start&&v.end<=intake.end,'Keep dates inside the admission period.');
 }
 if(key==='slots'){
  v.period=p;
  ensure(Number.isInteger(v.max)&&v.max>=0,'Enter a nonnegative whole number.');
  if(old){const st=slotStats(old);ensure(v.max>=st.reserved+st.used,'Capacity cannot be lower than current commitments.')}
  else ensure(!arr.some(x=>x.period===p&&x.college===v.college&&x.scholarship===v.scholarship),'This allocation already exists.');
 }
 if(key==='scholarships'){
   ensure(v.rate>0&&v.rate<=100&&(v.category!=='MeritBased'||v.rate>=50),'Merit awards start at 50%. All awards are capped at 100%.');
   if(old&&db.apps.some(a=>a.offer?.components.some(c=>c.id===id)))ensure(old.category===v.category&&old.capacity===v.capacity,'Create a new configuration to change the category or capacity of an awarded scholarship.');
   if(old&&old.capacity!==v.capacity)ensure(!db.slots.some(s=>s.scholarship===id),'Capacity is linked to existing slot records.');
   if(old&&db.apps.some(a=>a.offer?.status==='Approved'&&a.offer.components.some(c=>c.id===id)))throw Error('An unissued approval depends on these terms.');
 }
 if(key==='users'){record('ACCOUNT_STATUS_CHANGE');v.dirty=true}
 if(old)Object.assign(old,v);else arr.push({...v,id:nextId(arr)});
}
