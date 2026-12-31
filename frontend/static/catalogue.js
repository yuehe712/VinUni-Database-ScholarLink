'use strict';
const entityNames={majors:'major',colleges:'college',periods:'period',scholarships:'scholarship',slots:'allocation',users:'account'};
function entities(key){return db[key]}
function catalogue(){
 const academic=page==='academics',key=academic?catalogueTab:page==='accounts'?'users':page;
 const slot=key==='slots',school=key==='scholarships',accounts=key==='users';
 let list=entities(key).filter(x=>slot?x.period===period:accounts?x.role==='Applicant':true);
 const statusList=[...new Set(list.map(x=>x.status))];
 const title=academic||accounts?'Settings':'Scholarships';
 const tabs=academic||accounts?sectionTabs(title,[
  ['catalog:majors','Majors'],['catalog:colleges','Colleges'],['catalog:periods','Admission periods'],
  ['accounts','Applicant accounts']
 ],accounts?'accounts':'catalog:'+key):sectionTabs(title,[['scholarships','Scholarships'],['slots','Scholarship slots']]);
 const cols={majors:['Major','College'],colleges:['College','Code'],periods:['Period','Dates','Majors'],users:['Applicant','User ID','Email'],scholarships:['Scholarship name','Type','Scholarship (%)','Capacity'],slots:['College','Scholarship','Maximum','Reserved','Consumed','Available']}[key];
 const filtersHTML=(slot||key==='majors'?filterBox('college','All colleges',db.colleges.map(c=>[c.id,c.code])):'')+
 (slot?filterBox('scholarship','All tiers',choices(db.scholarships.filter(s=>s.capacity==='Limited'))):filterBox('status','All statuses',statusList))+
 (school?filterBox('category','All categories',[['MeritBased','Merit-based'],['SpecialEncouragement','Encouragement']]):'')+
 selectBox('sort',[['name','Name A–Z'],['desc','Name Z–A'],['id','ID ascending'],...(school?[['rate','Highest scholarship']]:[])],filters.sort,'Sort by','data-filter');
 list=list.filter(x=>match(x.name||scholarship(x.scholarship)?.name,x.id,x.email||'',x.code||'',college(x.college)?.code||'')&&['college','scholarship','category','status'].every(k=>!filters[k]||x[k]==filters[k]));
 const name=x=>x.name||college(x.college).code;
 list.sort((x,y)=>filters.sort==='id'?x.id-y.id:filters.sort==='rate'?y.rate-x.rate:name(x).localeCompare(name(y))*(filters.sort==='desc'?-1:1));
 function line(x){
   const edit=
    mini('edit','edit:'+key+':'+x.id,'Edit '+name(x));
   if(slot){
     const s=slotStats(x);
     return tr([esc(college(x.college).code),esc(scholarship(x.scholarship).name),s.max,s.reserved,s.used,'<b>'+s.available+'</b>',edit]);
   }
   const content=['<b>'+esc(x.name)+'</b>'];
   if(key==='majors')content.push(esc(college(x.college).code));
   if(key==='colleges')content.push(esc(x.code));
   if(key==='periods')content.push(dateStr(x.start)+' – '+dateStr(x.end));
   if(key==='periods')content.push(x.majors.length);
   if(accounts)content.push('#'+x.id,esc(x.email));
   if(school)content.push(titleOf(x.category),x.rate+'%',x.capacity);
   return tr([...content,badge(x.status),edit]);
 }
 const buttons=(slot?periodPicker():'')+(accounts?(demo?'':button('Add administrator','addAdmin','plus','btn primary')):button('Add '+entityNames[key],'edit:'+key,'plus','btn primary'));
 const desc=slot?'Available = maximum − reserved − consumed. Only limited awards use slots.':school?'Manage merit tiers and encouragement awards. The default 35% subsidy needs no slot.':accounts?'Suspend or deactivate accounts while retaining previous decisions.':'';
 return heading(title,desc,buttons)+tabs+toolsBar(filtersHTML)+
 '<section class="card">'+pages(list,[...cols,...(slot?[]:['Status']),''],line)+'</section>';
}
function addAdminDialog(){
 dialog('Add administrator',`<form data-form="createAdmin" class="stack"><p>New administrators sign in with this email and receive assigned applications.</p><div class="grid">
 ${input('name','Full name','','text','required maxlength="120" autocomplete="off"')}${input('email','Email address','','email','required maxlength="255" autocomplete="off"')}
 ${input('employee','Employee ID','','text','required maxlength="20" autocomplete="off"')}${input('password','Password (at least 12 characters)','','password','required minlength="12" maxlength="128" autocomplete="new-password"')}
 </div><div class="foot">${button('Cancel','close')}${submit('Create account')}</div></form>`,true);
}
function editEntity(key,id,intake=period){
 const old=byId(entities(key,intake),id),x=old||{},isNew=!old;
 const f=(k,t,attr='required',type='text')=>input(k,t,x[k],type,attr);
 const s=(k,t,opts)=>selectField(k,t,opts,x[k],'required');
 const scope=(t)=>`<div class="full stack"><h3>${t}</h3><div class="grid">${db.majors.map(m=>`<label class="inline"><input type="checkbox" name="majors" value="${m.id}" ${x.majors?.includes(m.id)?'checked':''}>${esc(m.name)}</label>`).join('')}</div></div>`;

 let content=['slots','users'].includes(key)?'':f('name',key==='periods'?'Academic year (YYYY-YYYY)':'Name','required maxlength="120"');
 if(key==='users')content=kv('Account',x.name)+s('status','Account status',['Active','Suspended','Deactivated']);
 if(key==='slots'){
  const opts=choices(db.scholarships.filter(s=>s.capacity==='Limited'));
  content=(isNew?s('college','College',choices(db.colleges))+s('scholarship','Limited scholarship',opts):kv('College',college(x.college).code)+kv('Scholarship',scholarship(x.scholarship).name))+f('max','Maximum recipients','required min="0" step="1"','number');
 }
 if(key==='majors')content+=s('college','College',choices(db.colleges))+s('status','Status',['Active','Inactive']);
 if(key==='colleges')content+=f('code','Short code','required maxlength="12"')+s('status','Status',['Active','Inactive']);
 if(key==='periods')content+=s('status','Status',['Planned','Open','Closed'])+'<small>October 15 of the year before – August 15 of the first year. The intake opens and closes on these dates. Choose Closed to end it early. The year cannot be changed after creation.</small>'+scope('Available majors');
 if(key==='scholarships')content+=s('ruleCode','Scholarship rule',[
 ['PresidentsExcellence','President’s Excellence · 100%'],['ProvostsMerit','Provost’s Merit · 100%'],
 ['DeansDistinction','Dean’s Distinction · 80 / 90%'],['DisciplinesHonor','Discipline’s Honor · 50 / 60 / 70%'],
 ['SpecialAcademic','Special Academic · 5% · select majors'],['WomenInTech','Women in Tech · 5% · select majors'],
 ['VinschoolVinUni','Vinschool VinUni · 5%'],['VingroupFamily','Vingroup Family']])+f('rate','Scholarship (%)','required min=".01" max="100" step=".01"','number')+s('capacity','Capacity',['Unlimited','Limited'])+s('status','Status',[['Draft','Draft'],['Active','Published'],['Inactive','Closed']])+area('criteria','Eligibility criteria',x.criteria,'required')+scope('Eligible majors · leave empty for all');
 const title=(isNew?'Add ':'Edit ')+entityNames[key];
 dialog(title,`<form data-form="entity" data-key="${key}" data-id="${id||''}" data-period="${intake}"><div class="grid">${content}</div><div class="foot">${button('Cancel','close')}${submit('Save changes')}</div></form>`,true);
}
