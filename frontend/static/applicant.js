'use strict';
const sections=['Personal details','Guardians','Education','Activities & awards','Essay & references','Documents','Major preferences','Review & submit'];
let draft;
const uploadMB = Number(document.documentElement.dataset.uploadMb) || 5;
const docTypes={IdentityDocument:'Identity document',Transcript:'Transcript',CV:'CV',ActivityProof:'Activity evidence',Certificate:'Award certificate',TestScore:'Test score report',Other:'Other'};
const docKind=d=>d.type==='Other'&&d.other||docTypes[d.type]||d.type;
const docLinks={ActivityProof:'activities',Certificate:'honors',TestScore:'tests'};
function campus(){
 // The two wings share the same windows and stepped roofline.
 const windows=(x,y,n,spacing=17)=>Array.from({length:n},(_,i)=>`<path d="M${x+i*spacing} ${y}v-14a3 3 0 0 1 6 0v14z"/>`).join('');
 const tree=x=>`<path d="M${x} 193v-8c-16 0-3-41 0-41s16 41 0 41v8"/>`;
 const wing=`<path d="M37 192v-72h27v-9h38v9h68v72zM32 120h142M34 127h140M37 155h137M60 111h46M71 111v-7h24v7"/>
 ${windows(46,150,7)}${windows(46,179,7)}
 <path d="M134 190v-82h8V98h23v10h7v82zM130 108h45m-41 6h38M150 127v16m6-16v16M150 159v16m6-16v16"/>`;
 return `<svg class="campus" viewBox="0 0 500 205" fill="none" stroke="currentColor" stroke-width="1.65" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
 <circle cx="322" cy="85" r="57" fill="#ffdba2" stroke="none" opacity=".78"/>
 <path d="M78 81h68m-54-6q2-9 13-6 15-22 31 6h6M351 61h69m-58-5q6-11 16-7 12-16 27 6h8M166 39q6-5 13 3 4-8 13-6M139 54q5-3 10 2 5-6 11-4"/>
 <g fill="#f8fbff">${wing}<g transform="translate(500) scale(-1 1)">${wing}</g>
 <path d="M250 8v31m-5-27 5-6 5 6-5 5zM240 51l4-12h12l4 12v11h-20zM237 51h26m-16 4v5m6-5v5M234 64h32v18h-32zM245 82V72q5-6 10 0v10"/>
 <path d="M195 109V93h12V82h86v11h12v16zM202 82h96M190 93h120m-101-5h20m42 0h20M211 100h78M167 191v-81h166v81zM163 109h174m-170 6h166m-166 26h166"/>
 ${windows(178,137,9)}${windows(178,168,2)}${windows(297,168,2)}
 <path d="M207 188v-41h86v41zM204 147h92m-87 6h82M239 188v-24h22v24m-11-24v24"/>
 ${[214,228,267,281].map(x=>`<path d="M${x} 153v35h5v-35"/>`).join('')}
 <path d="M204 188h92v5h-92zM197 193h106v5H197zM16 193h468M85 198h69m167 0h89"/>
 ${[32,55,113,141,177,323,359,387,445,468].map(tree).join('')}</g></svg>`;
}
function checklist(a){
 const errors=issues(a),n=7-new Set(errors.map(x=>x.i)).size;
 return block('Application checklist',`<div class="pad"><progress value="${n}" max="7"></progress>${sections.slice(0,7).map((name,i)=>row(name,'',button(errors.some(e=>e.i===i)?'Complete':'Ready','part:'+i,errors.some(e=>e.i===i)?'right':'circle','textbtn'))).join('')}</div>`,`<small>${n} of 7 ready</small>`);
}
function portal(){
 const a=mine(),user=me.name.split(' ').pop();
 const title=!a?'Start your application':a.status==='Draft'?'Continue application':'View application';
 const desc=!a?(isOpen(current())?'Choose your majors and prepare your application.':'Submissions are closed for this intake. The window is '+dateStr(current().start)+' – '+dateStr(current().end)+' (Vietnam time).'):a.status==='Draft'?'Complete your profile and rank your preferred majors.':'Track your application and view your admission decision.';
 const control=!a?button(title,'create','plus','btn primary',isOpen(current())?'':'disabled'):button(title,'go:application','file','btn primary');
 if(page==='overview')return `<div class="welcome"><div><small>UNDERGRADUATE ADMISSIONS  ·  ${esc(current().name)}</small><h1>Welcome, ${esc(user)}!</h1><p>${desc}</p>${control}</div>${campus()}</div>
 <div class="two">${a?.status==='Draft'?checklist(a):a?progressCard(a):block('Application','<div class="pad">'+empty('No application in this intake.')+'</div>')}
 <div class="stack top">${block('Admission period','<div class="pad">'+row(current().name,dateStr(current().start)+' – '+dateStr(current().end),badge(current().status))+'</div>')}
 ${block('Admission offer','<div class="pad">'+(a?.offer?.issued?row(major(a.offer.major).name,'Scholarship · '+a.offer.rate+'%',button('View offer','go:offer','arrow','textbtn')):'<p>Once an offer is issued, you can respond here before the deadline.</p>')+'</div>')}</div></div>`;
 if(page==='offer')return heading('Admission offer')+block('Decision','<div class="pad">'+offerDetails(a||{})+'</div>');
 if(!a)return heading(page==='profile'?'My profile':'Application')+block('No application for '+current().name,'<div class="pad stack"><p>'+(isOpen(current())?'Create a draft to edit your profile.':'This admission period is closed.')+'</p><div>'+control+'</div></div>');
 if(a.status!=='Draft')return heading(page==='profile'?'My profile':'Application #'+a.id,'Submitted on '+dateStr(a.submitted)+'. Your submitted information is locked.',badge(labelStatus(a)))+
 (page==='profile'?'':progressCard(a))+block('Submitted profile','<div class="pad">'+profileSummary(a)+'</div>');
 if(!draft||draft.id!==a.id)draft=clone(a);
 return editor(draft);
}
function progressCard(a){
 const states=[['Submitted','Application received'],['UnderReview','Form review'],['Interview','Interview'],['Offered','Admission offer']];
 const ix=states.findIndex(([k])=>k===a.status);
 return block('Application progress',`<div class="pad stack">${ix<0?row(titleOf(a.status),a.history?.[a.history.length-1]?.reason||'This application is closed.'):states.map(([s,n],i)=>row(n,s==='Interview'&&a.when?'Form passed · '+dateStr(a.when,true):'',i<ix?badge('Verified','Complete'):i===ix?badge(labelStatus(a)):badge('Upcoming'))).join('')}
 <div>${a.status==='Offered'?button('View offer','go:offer','mail','btn primary'):ix>=0?button('Withdraw application','askWithdraw','','btn danger'):''}</div></div>`,'');
}
const fileButton=(a,d)=>button('View file','ownFile:'+a.id+':'+d.key,'file','textbtn');
function profileSummary(a){
 const p=a.profile;
 const fieldPairs=[['Full name',p.name],...(p.identity||p.identityMask?[['Identification ID',p.identity||p.identityMask]]:[]),['Email',p.email],['Preferred name',p.preferred],['Gender',p.gender],['Phone',p.phone],['Ethnicity',p.ethnicity],['Religion',p.religion],...['current','permanent'].map(k=>[k==='current'?'Current address':'Permanent address',['StreetAddress','WardOrCommune','ProvinceOrCity','Country'].map(t=>p[k+t]).filter(Boolean).join(', ')]),['High school',[p.school,p.city,p.country].filter(Boolean).join(', ')],['Curriculum',p.curriculum]];
 return `<div class="stack"><div>${a.prefs.map((id,i)=>row((i+1)+'. '+major(id).name,college(major(id).college).code)).join('')}</div>
 <div class="grid">${fieldPairs.map(x=>kv(...x)).join('')}</div>
 ${[['Guardians','guardians'],['Academic records','grades'],['Activities','activities'],['Awards','honors'],['Test scores','tests'],['References','refs'],['Documents','docs']].map(([n,k])=>p[k]?.length?`<div><h3>${n}</h3>${p[k].map(x=>row(entryName(x)||(k==='grades'?'Grade '+x.grade+' · Semester '+x.term:n),k==='grades'?x.gpa+' / '+x.scale:k==='docs'?docKind(x):Object.entries(x).filter(([key,v])=>!['id','name','other','file','key','link'].includes(key)&&v).map(([key,v])=>key+': '+v).join(' · '),k==='docs'&&x.key&&!admin()?fileButton(a,x):'')).join('')}</div>`:'').join('')}
 ${kv('Personal statement',p.essay)}</div>`;
}
function repeating(p,key,label,renderItem,limit=Infinity,min=0){
 return `<section class="stack"><div class="between"><h3>${label}</h3>${p[key].length<limit?button('Add','add:'+key,'plus','btn sm'):''}</div>
 ${p[key].map((x,i)=>{
 const path=field=>key+'.'+i+'.'+field;
 const field=(k,t,type='text',attr='')=>input(path(k),t,x[k],type,attr);
 const select=(k,t,list)=>selectField(path(k),t,[['','Select…'],...list],x[k]);
 return `<div class="subcard stack"><div class="between"><b>${key==='guardians'?(i?'Secondary':'Primary')+' guardian':'Entry '+(i+1)}</b>${i>=min?button('Remove','remove:'+key+':'+i,'close','textbtn'):''}</div><div class="grid">${renderItem(field,select,x,path)}</div></div>`}).join('')}</section>`;
}
function docEditor(a){
 const p=a.profile;
 return `<div class="stack"><p>Attach exactly one ID document and one CV. Each activity needs proof. One file may support several entries. Transcripts, award certificates, test reports and other documents are optional. Use synthetic PDF, JPEG or PNG files only (up to ${uploadMB} MB each).</p>
 ${demo?'<div class="callout">Practice mode keeps file contents in this tab. Only the file names and links survive a reload.</div>':''}
 <div>${p.docs.map((d,i)=>row(d.name,docKind(d)+(d.links?.length?' · '+d.links.map(j=>entryName(p[docLinks[d.type]]?.[j])).join(', '):''),(demo?'':fileButton(a,d))+mini('close','remove:docs:'+i,'Remove document'))).join('')}</div>
 <div class="grid">${selectField('docType','Document type',Object.entries(docTypes),'IdentityDocument','id="docType"')}<div id="linkTo"></div></div>
 <label>Choose a file<input id="upload" type="file" accept=".pdf,.jpg,.jpeg,.png"></label></div>`;
}
function prefsEditor(a){
 const list=availableMajors(current());
 return `<p>Rank up to three different majors. Your first choice has the highest priority.</p>

 ${[0,1,2].map(i=>selectField('pref.'+i,'Choice '+(i+1)+(i?' (optional)':''),[['','Select a major'],...list.filter(m=>m.id===a.prefs[i]||!a.prefs.includes(m.id)).map(m=>[m.id,college(m.college).code+' · '+m.name])],a.prefs[i],i>a.prefs.length?'disabled':'')).join('')}`;
}
// Vietnam has full lists. Other countries accept a typed province and ward.
// A value saved before these lists existed stays selectable.
function placeSelect(name,label,list,value,attr=''){
 return selectField(name,label,[['','Select…'],...(value&&!list.includes(value)?[value]:[]),...list],value,attr);
}
function placeFields(p,f,country,province,ward){
 const vietnam=p[country]==='Vietnam',wards=vietnam&&vietnamPlaces[p[province]];
 return placeSelect(country,'Country',countryNames,p[country])+
 (vietnam||!p[country]?placeSelect(province,'Province or city',vietnam?Object.keys(vietnamPlaces):[],p[province],vietnam?'':'disabled'):f(province,'Province or city','text','maxlength="'+(ward?100:80)+'"'))+
 (!ward?'':wards||!p[province]&&(vietnam||!p[country])?placeSelect(ward,'Ward or commune (optional)',wards||[],p[ward],wards?'':'disabled'):f(ward,'Ward or commune (optional)','text','maxlength="100"'));
}
const placeChildren=name=>({country:['city'],currentCountry:['currentProvinceOrCity','currentWardOrCommune'],permanentCountry:['permanentProvinceOrCity','permanentWardOrCommune'],currentProvinceOrCity:['currentWardOrCommune'],permanentProvinceOrCity:['permanentWardOrCommune']})[name];
const phoneAttr='maxlength="16" inputmode="tel" placeholder="Up to 15 digits"';
function addresses(p,f,a){
 const previous=db.apps.filter(x=>x.submitted&&byId(db.periods,x.period)?.start<current().start)
  .sort((a,b)=>b.submitted.localeCompare(a.submitted))[0];
 const copy=previous&&!a.revision&&!p.phone?button('Copy profile from '+byId(db.periods,previous.period).name,'copyPrompt:'+previous.id):'';
 const address=k=>'<div class="grid">'+placeFields(p,f,k+'Country',k+'ProvinceOrCity',k+'WardOrCommune')+f(k+'StreetAddress','Street and house number','text','maxlength="255"')+'</div>';
 return copy+'<h3>Current address</h3>'+address('current')+'<div class="between"><h3>Permanent address</h3>'+button('Same as current address','sameAddress','','textbtn')+'</div>'+address('permanent');
}
function formPage(a){
 const p=a.profile, f=(k,t,type='text',attr='')=>input(k,t,p[k],type,attr);
 const repeat=(...args)=>repeating(p,...args);
 // Submitted cases show this ID, so it cannot change in a later draft.
 const locked=!!p.identityMask&&db.apps.some(x=>x.submitted);
 switch(part){
 case 0:return '<div class="grid">'+f('name','Account name','text','readonly')+f('preferred','Preferred name (optional)')+f('email','Account email','email','readonly')+f('phone','Phone number','tel',phoneAttr)+selectField('gender','Gender',[['','Select…'],'Female','Male','Other','Undisclosed'],p.gender)+f('ethnicity','Ethnicity (optional)')+f('religion','Religion (optional)')+f('identity','Identification ID (Citizen Identity ID, Passport, other)'+(locked?' (locked after submission)':''),'text','maxlength="64" autocomplete="off" placeholder="Synthetic data only"'+(locked?' disabled':''))+'</div>'+addresses(p,f,a);
 case 1:return repeat('guardians','Parents and guardians',(f,s,x)=>f('name','Full name')+f('relation','Relationship')+f('email','Email','email')+f('phone','Phone number','tel',phoneAttr)+f('job','Job role')+s('employee','Vingroup employee',['No','Yes'])+(x.employee==='Yes'?f('company','Vingroup institution'):''),2,1);
 case 2:return '<div class="grid">'+f('school','High school')+placeFields(p,f,'country','city')+f('curriculum','Curriculum')+'</div>'+repeat('grades','Academic records',(f,s)=>s('grade','Grade',[9,10,11,12])+s('term','Semester',[1,2])+f('gpa','GPA','number','min="0" step=".01"')+f('scale','GPA scale','number','min=".01" max="99.99" step=".01"'),Infinity,1);
 case 3:return repeat('activities','Extracurricular activities',(f,s,x,path)=>f('name','Activity')+f('org','Organization')+f('role','Role')+f('start','Start date','date')+f('end','End date (optional)','date')+area(path('description'),'Description',x.description)+area(path('achievements'),'Achievements',x.achievements))+
 repeat('honors','Awards and honors',(f,s,x,path)=>f('name','Award name')+f('org','Issuer')+f('date','Date received','date')+s('level','Level',['School','District','Provincial','National','International'])+area(path('description'),'Significance',x.description))+
 repeat('tests','Standardized test results',(f,s,x)=>s('name','Test',[...testNames,'Other'])+(x.name==='Other'?f('other','Test name','text','maxlength="80"'):'')+f('score','Score or level','text','maxlength="20"')+f('scale','Score scale (optional)','number','min=".01" max="99999.99" step=".01" placeholder="For example 9 or 1600"')+f('date','Obtained','date')+f('expiry','Expiry (optional)','date'));
 case 4:return area('essay','Personal statement',p.essay,'id="essay" placeholder="Describe your achievements, long-term commitments and aspirations."')+'<small id="wordcount">'+words(p.essay)+' / 400 words</small>'+repeat('refs','References',(f)=>f('name','Full name')+f('org','Organization')+f('position','Position')+f('relation','Relationship')+f('email','Email','email')+f('phone','Phone (optional)','tel',phoneAttr));
 case 5:return docEditor(a);
 case 6:return prefsEditor(a);
 case 7:return (issues(a).length?'<div class="stack callout"><b>Before you submit</b>'+issues(a).map(x=>button(x.msg,'part:'+x.i,'right','textbtn')).join('')+'</div>':'<div class="callout">Your application is ready for review. Submission will lock your profile and preferences.</div>')+profileSummary(a);
 }
}
function editor(a){
 return heading('Your application',current().name+' · Draft #'+a.id,button('Save draft','save','check'))+
 `<div class="editor"><div class="steps card">${sections.map((s,i)=>`<button data-act="part:${i}" class="${part===i?'active':''}"><span>${i+1}</span>${s}</button>`).join('')}</div>
 ${block(sections[part],`<form id="editor" data-form="editor" class="pad stack" novalidate>${formPage(a)}<div class="error" role="alert"></div><div class="between">${part?button('Previous','part:'+(part-1),'back'):'<span></span>'}
 ${part===7?button('Submit application','askSubmit','check','btn primary',issues(a).length?'disabled':''):submit('Save & continue')}</div></form>`,`<small>Step ${part+1} of 8</small>`)}
 </div>`;
}
function updateDraft(el){
 const [k,i,key]=el.name.split('.');
 if(!k||k==='docType'||k==='docLink')return;
 if(k==='pref'){draft.prefs[+i]=+el.value;draft.prefs=draft.prefs.filter(Boolean);render();return}

 if(key)draft.profile[k][+i][key]=el.value;else draft.profile[k]=el.value;
 if(k==='tests'&&key==='name'){if(el.value!=='Other')draft.profile.tests[+i].other='';render()}
 if(!key&&el.tagName==='SELECT'&&placeChildren(k)){for(const child of placeChildren(k))draft.profile[child]='';render();$('[name="'+k+'"]').focus()}
 if(key==='employee'){if(el.value!=='Yes')draft.profile.guardians[+i].company='';render()}
 if(k==='essay')$('#wordcount').textContent=words(el.value)+' / 400 words';
}
function removeItem(key,i){
 const p=draft.profile;p[key].splice(i,1);
 for(const d of p.docs)if(docLinks[d.type]===key)d.links=(d.links||[]).filter(n=>n!==i).map(n=>n>i?n-1:n);
 p.docs=p.docs.filter(d=>docLinks[d.type]!==key||d.links.length);
 render();
}
async function uploadFile(file){
 if(!file)return;
 ensure(['application/pdf','image/jpeg','image/png'].includes(file.type)&&file.size<=uploadMB*1024*1024&&file.size>0,`Use a non-empty PDF, JPEG or PNG up to ${uploadMB} MB.`);
 const type=$('#docType').value,k=docLinks[type],links=k?[...document.querySelectorAll('input[name=docLink]:checked')].map(x=>Number(x.value)):[];
 ensure(!k||links.length&&links.every(i=>draft.profile[k][i]),'Select one or more matching records first.');
 const other=type==='Other'?$('#docOther').value.trim():'';
 ensure(type!=='Other'||other,'Enter the type of this document first.');
 let key;
 if(demo){key=Date.now()+'-'+draft.profile.docs.length;demoFiles.set(key,file)}
 else{
   const data=new FormData();data.append('file',file);
   const r=await fetch('./api/cases/'+draft.id+'/files',{method:'POST',body:data,headers:{'X-CSRF-Token':db.csrf}});
   ensure(r.status!==413,`Choose a file up to ${uploadMB} MB.`);
   const result=await r.json();ensure(r.ok,result.message||'The file could not be uploaded.');key=result.key;
 }
 draft.profile.docs.push({key,type,name:file.name,links,...(other?{other}:{})});render();toast('File added. Save your draft to keep this entry.');
}
