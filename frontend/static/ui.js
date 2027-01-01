'use strict';
const paths={
 grid:'M3 3h7v7H3zM14 3h7v7h-7zM3 14h7v7H3zM14 14h7v7h-7z',
 file:'M6 2h8l5 5v15H5V2zM14 2v6h5M9 12h6M9 16h5',
 inbox:'M3 13l3-9h12l3 9v7H3zM3 13h5l2 3h4l2-3h5',
 calendar:'M4 5h16v16H4zM4 10h16M8 3v4M16 3v4M8 14h1m3 0h1m3 0h1m-9 3h1m3 0h1',
 lock:'M5 10h14v11H5zM8 10V7a4 4 0 1 1 8 0v3M12 14v3',
 mail:'M3 5h18v14H3zM3 6l9 7 9-7',
 award:'M8 14l-2 8 6-3 6 3-2-8M19 9a7 7 0 1 1-14 0 7 7 0 1 1 14 0zM9.5 9l1.5 1.5 3-3',
 slots:'M4 3h16v6H4zM4 15h16v6H4zM8 6h.5M8 18h.5',
 chart:'M4 3v18h17M9 16v-5m5 5V5m5 11V8',
 book:'M12 6Q7 3 2 5v15q5-2 10 1 5-3 10-1V5q-5-2-10 1v15',
 uni:'M2 9l10-6 10 6H2zM5 12v6m5-6v6m4-6v6m5-6v6M2 21h20',
 users:'M16 21v-2a5 5 0 0 0-5-5H7a5 5 0 0 0-5 5v2M13 7a4 4 0 1 1-8 0 4 4 0 1 1 8 0zM17 4a4 4 0 0 1 0 7m1 4q4 1 4 6',
 user:'M16 7a4 4 0 1 1-8 0 4 4 0 1 1 8 0zM4 21a8 7 0 0 1 16 0',
 shield:'M12 2l9 4v6c0 5-5 8-9 10-4-2-9-5-9-10V6zM8 12l3 3 5-6',
 history:'M3 12a9 9 0 1 1 3 7M3 5v7h6m3-5v6l3 2',
 search:'M17 10a7 7 0 1 1-14 0 7 7 0 1 1 14 0zM16 16l5 5',
 menu:'M3 5h18M3 12h18M3 19h18',panel:'M3 4h18v16H3zM9 4v16',
 bell:'M18 9a6 6 0 0 0-12 0c0 6-3 7-3 8h18c0-1-3-2-3-8M10 21q2 2 4 0',
 down:'M6 9l6 6 6-6',up:'M6 15l6-6 6 6',right:'M9 6l6 6-6 6',arrow:'M4 12h16m-6-6 6 6-6 6',back:'M20 12H4m6 6-6-6 6-6',
 export:'M12 3v12m-5-5 5 5 5-5M4 15v5h16v-5',plus:'M12 5v14M5 12h14',
 switch:'M3 7h17l-4-4M21 17H4l4 4',exit:'M10 3H4v18h6m-1-9h12m-5-5 5 5-5 5',
 close:'M6 6l12 12M18 6L6 18',check:'M4 12l5 5L20 6',
 circle:'M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0zM8 12l3 3 5-6',
 filter:'M3 7h4m4 0h10M3 17h10m4 0h4M7 4h4v6H7zM13 14h4v6h-4z',
 edit:'M14 5l5 5M4 20l5-1L21 7l-5-5L4 14z',clock:'M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0zM12 6v6l4 3',
 percent:'M5 19L19 5M9 7a2.5 2.5 0 1 1-5 0 2.5 2.5 0 1 1 5 0zM20 17a2.5 2.5 0 1 1-5 0 2.5 2.5 0 1 1 5 0z',
 help:'M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0zM9 9a3 3 0 1 1 5 2q-2 1-2 3m0 3h.01',
 layers:'M2 8l10-5 10 5-10 5zM2 12l10 5 10-5M2 16l10 5 10-5',
 logout:'M10 3H4v18h6m-1-9h12m-5-5 5 5-5 5'
};
function icon(k,size=18){return `<svg width="${size}" height="${size}" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="${paths[k]}"/></svg>`}
function brand(){return `<div class="brand"><svg viewBox="0 0 40 40" width="36" height="36" aria-hidden="true"><path fill="currentColor" d="M1 12 20 3l19 9-19 9zM6 18l12 5.7V36L6 30z"/><path fill="#fc505c" d="m22 23.7 12-5.8V30l-12 6z"/><path stroke="currentColor" stroke-width="2.2" d="M37.5 12v12"/></svg>ScholarLink</div>`}
const button=(text,act,ico='',cls='btn',attr='')=>`<button type="button" class="${cls}" data-act="${esc(act)}" ${attr}>${ico?icon(ico,16):''}${esc(text)}</button>`;
const mini=(k,act,label)=>button('',act,k,'iconbtn','aria-label="'+esc(label)+'" title="'+esc(label)+'"');
const submit=(label,cls='primary')=>`<button class="btn ${cls}" type="submit">${esc(label)}</button>`;
function initials(name){const n=(name||'?').split(' ');return (n[0][0]+(n.length>1?n[n.length-1][0]:'')).toUpperCase()}
const avatar=(name,i=0)=>`<span class="avatar hue${i%6}">${esc(initials(name))}</span>`;
const badge=(k,label)=>`<span class="badge ${esc(k)}"><i></i>${esc(label||titleOf(k))}</span>`;
const empty=(s='No records match your filters.')=>`<div class="empty">${icon('inbox',28)}<span>${esc(s)}</span></div>`;
const heading=(title,desc='',actions='')=>`<div class="heading"><div><h1>${esc(title)}</h1>${desc?'<p>'+esc(desc)+'</p>':''}</div><div class="actions">${actions}</div></div>`;
const block=(title,html,actions='',cls='')=>`<section class="card ${cls}"><div class="cardhead"><h2>${esc(title)}</h2>${actions}</div>${html}</section>`;
const kv=(name,value)=>`<div class="kv"><small>${esc(name)}</small><strong>${esc(value||'—')}</strong></div>`;
const selectBox=(name,arr,val,aria,attr='')=>`<select aria-label="${esc(aria)}" name="${name}" ${attr}>${options(arr,val)}</select>`;
const input=(name,label,value='',type='text',attr='')=>`<label>${esc(label)}<input type="${type}" name="${name}" value="${esc(value)}" ${attr}></label>`;
const selectField=(name,label,arr,val,attr='')=>`<label>${esc(label)}${selectBox(name,arr,val,label,attr)}</label>`;
const area=(name,label,value='',attr='')=>`<label class="full">${esc(label)}<textarea name="${name}" rows="4" ${attr}>${esc(value)}</textarea></label>`;
const choices=arr=>arr.map(x=>[x.id,x.name]);
const filterBox=(key,label,arr)=>selectBox(key,[['',label],...arr],filters[key],label,'data-filter');
const tabBar=(items,key,act)=>`<div class="tabs">${items.map(([id,label])=>button(label,act+':'+id,'',String(id)===String(key)?'selected':'')).join('')}</div>`;
const table=(headers,rows)=>rows.length?`<div class="scroll"><table><thead><tr>${headers.map(s=>'<th>'+esc(s)+'</th>').join('')}</tr></thead><tbody>${rows.join('')}</tbody></table></div>`:empty();
const tr=(cells,act='')=>`<tr ${act?'data-act="'+esc(act)+'" class="clickable"':''}>${cells.map(c=>'<td>'+c+'</td>').join('')}</tr>`;
const periodPicker=()=>`<div class="period">${icon('calendar',16)}${selectBox('intake',choices([...db.periods].reverse()),period,'Admission period','id="intake"')}${icon('down',15)}</div>`;
const query=()=>`<div class="searchbox">${icon('search',17)}<input name="query" id="query" placeholder="Search by name or ID" aria-label="Search by name or ID" value="${esc(filters.q||'')}"></div>`;
const match=(...str)=>!filters.q||str.join(' ').toLowerCase().includes(filters.q.trim().replace(/^#/,'').toLowerCase());
const toolsBar=html=>`<div class="toolbar">${query()}${html}${button('Reset','clear','','textbtn')}</div>`;
const pageSize=10;
function pages(arr,headers,fn){
 const n=pageSize, end=Math.max(1,Math.ceil(arr.length/n));pageNum=Math.min(end,Math.max(1,pageNum));
 return table(headers,arr.slice((pageNum-1)*n,pageNum*n).map(fn))+(arr.length?`<div class="pagination"><small>${(pageNum-1)*n+1}–${Math.min(pageNum*n,arr.length)} of ${fmt(arr.length)}</small><div class="actions">${button('Previous','prev','','btn sm',pageNum===1?'disabled':'')}${button('Next','next','','btn sm',pageNum===end?'disabled':'')}</div></div>`:'');
}
let toasting;
function toast(msg){clearTimeout(toasting);$('#notice').textContent=msg;$('#notice').classList.add('show');toasting=setTimeout(()=>$('#notice').classList.remove('show'),3500)}
function fail(e){let t=$('#modal[open] .error')||$('#app .error');if(t){t.textContent=e.message;t.scrollIntoView({block:'nearest'})}else toast(e.message)}
function dialog(title,body,wide=false){
 const el=$('#modal');el.className=wide?'wide':'';
 el.innerHTML=`<div class="cardhead"><h2 id="modal-title">${esc(title)}</h2>${mini('close','close','Close')}</div><div class="dialogbody">${body}<div class="error" role="alert"></div></div>`;
 if(!el.open)el.showModal();el.scrollTop=0;
}
function closeDialog(){if($('#modal').open)$('#modal').close()}
function confirmAction(title,desc,act,label,danger=false){
 dialog(title,`<p>${esc(desc)}</p><div class="foot">${button('Cancel','close')}${button(label,act,'',danger?'btn danger':'btn primary')}</div>`);
}
const caseViews=['review','applications','interviews','offers'];
function currentSection(){
 if(!admin()||reporting())return page;
 if(caseViews.includes(page))return 'review';
 return ({reports:'overview',slots:'scholarships',accounts:'academics'})[page]||page;
}
function sectionTabs(label,items,selected=page){
 const buttons=items.map(([key,title,n])=>{
  const active=key===selected;
  const action=key.includes(':')?key:'go:'+key;
  const tally=n==null?'':'<span class="view-count">'+fmt(n)+'</span>';
  return `<button type="button" data-act="${esc(action)}" class="${active?'selected':''}" ${active?'aria-current="page"':''}>${esc(title)}${tally}</button>`;
 });
 return `<div class="tabs section-tabs" role="group" aria-label="${esc(label)}">${buttons.join('')}</div>`;
}
const sideMenu=()=>reporting()?[['Insights',['reports','chart','Reports']]]:admin()?[
 ['Workspace',['review','inbox','Applications'],['overview','chart','Analytics'],['audit','history','Audit log']],
 ['Management',['scholarships','award','Scholarships'],['academics','layers','Settings']]
]:[['Applicant portal',['overview','grid','Overview'],['profile','user','My profile'],['application','file','Application'],['offer','mail','Admission offer']]];
function shell(content){
 const section=currentSection(),menu=sideMenu();
 const name=menu.flatMap(x=>x.slice(1)).find(x=>x[0]===section)?.[2]||'Overview';
 const item=([key,ico,label])=>{
  const active=key===section;
  const count=key==='review'?'<span class="review-count" title="Assigned applications needing review">'+fmt(reviewCases().length)+'</span>':'';
  const action=key==='review'?'view:review':'go:'+key;
  return `<button data-act="${action}" class="${active?'active':''}" ${active?'aria-current="page"':''}>${icon(ico,19)}${label}${count}</button>`;
 };
 return `<div class="scrim" data-act="toggle"></div><aside>${brand()}<nav aria-label="Main menu">${menu.map(([groupName,...items])=>`<h3>${groupName}</h3>${items.map(item).join('')}`).join('')}</nav>
 ${admin()?campus():''}
 <div class="sidefoot">${demo?`<button class="demo" data-act="demo">${icon('switch',16)}<span>Switch demo role</span></button>`:''}
 <button class="person" data-act="account">${avatar(me.name)}<span><b>${esc(me.name)}</b><small>${esc(me.role)}</small></span>${icon('down',16)}</button></div></aside>
 <div class="workspace"><header><div class="actions crumbs">${mini('panel','toggle','Toggle navigation')}<span>${admin()?'Admissions':'Applicant portal'}</span>${icon('right',14)}<b>${name}</b></div><div class="actions">${reporting()?button('Refresh','refresh','history'):admin()?`<button class="global" data-act="search" aria-label="Search assigned applications">${icon('search',17)}<span>Find assigned applications</span><kbd>⌘ K</kbd></button>`:periodPicker()}${!demo&&!reporting()&&page!=='profile'&&(page!=='application'||mine()?.status!=='Draft')?mini('history','refresh','Refresh data'):''}${mini('help','help','Help')}<button class="iconbtn bell" ${reporting()?'hidden':''} data-act="notifications" aria-label="Notifications">${icon('bell',20)}${notifications().length?'<i></i>':''}</button></div></header>
 <main>${content}</main></div>`;
}
