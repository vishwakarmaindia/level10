import assert from 'node:assert/strict';import fs from 'node:fs';import vm from 'node:vm';
const html=fs.readFileSync(new URL('index.html',import.meta.url),'utf8');
const src=[...html.matchAll(/<script[^>]*>([\s\S]*?)<\/script>/g)].at(-1)[1].replace(/tick\(\);init\(\);\s*$/,'');
const nodes=new Map();const handlers={};
const node=()=>({parentElement:{insertBefore(){},appendChild(){},querySelector(){return null}},insertAdjacentElement(){},insertAdjacentHTML(where,html){if(where==='beforeend')this.innerHTML+=html;else this.innerHTML=html+this.innerHTML},remove(){},innerHTML:'',textContent:'',value:'',style:{},hidden:false,onclick:null,classList:{add(){},remove(){},toggle(){},contains(){return false}},closest(){return this},addEventListener(){},querySelector(){return node()},querySelectorAll(){return[]},showModal(){this.open=true},close(){this.open=false}});
// Parse actual nav HTML into selectable view buttons, unlike the previous
// empty-list DOM stub that could not detect an omitted menu item.
const navNode=node();
navNode.querySelectorAll=function(sel){
 if(sel==='button[data-view]'||sel==='[data-view]'){
  return [...this.innerHTML.matchAll(/<button\b[^>]*data-view="([^"]+)"[^>]*>[\s\S]*?<\/button>/g)].map(m=>({
   dataset:{view:m[1]},remove:()=>{this.innerHTML=this.innerHTML.replace(m[0],'')},addEventListener(){}
  }));
 }
 return [];
};
navNode.querySelector=function(sel){let m=sel.match(/data-view="([^"]+)"/);if(!m)return null;return this.querySelectorAll('[data-view]').find(x=>x.dataset.view===m[1])||null;};
nodes.set('nav',navNode);
const ctx=vm.createContext({console,Date,Intl,crypto:globalThis.crypto,localStorage:{getItem(){return null},setItem(){},removeItem(){}},document:{head:{append(){}},createElement(){return node()},querySelectorAll(){return[]},getElementById(id){if(!nodes.has(id))nodes.set(id,node());return nodes.get(id)},addEventListener(ev,fn){(handlers[ev]||=[]).push(fn)},body:node()},window:{addEventListener(){}},navigator:{},setTimeout,clearTimeout,setInterval(){},location:{origin:'https://example.invalid',pathname:'/'},URLSearchParams,confirm:()=>true});
vm.runInContext(src,ctx);const run=s=>vm.runInContext(s,ctx);


await run("activateDemo('admin')");
const id=run("profile.id");
ctx.fixture={people:[{id,display_name:'Synthetic CEO',can_manage:true,can_carry:true}],definitions:[{id:'fixture1',name:'Demo active KPI',owner_member_id:id,v420_quarter:run('v410Quarter()'),active:true,target:25,unit:'count'}],history:[{id:'old-score',quarter:run('v410Shift(v410Quarter(),-1)'),owner_member_id:id,name:'Historical synthetic KPI',employee_name:'Synthetic CEO',target:15,actual:13,unit:'count',meeting_title:'Past synthetic meeting',planned_at:'2026-09-10T10:00:00Z'}],upcoming:[{id:'next-score',meeting_id:'next',meeting_title:'Next synthetic meeting',planned_at:'2027-01-04T10:00:00Z',owner_member_id:id,employee_name:'Synthetic CEO',name:'Demo active KPI',target:25,actual:null,unit:'count',can_enter:true}]};
ctx.fakeApi={rpc:async(n,a)=>{assert.equal(n,'vaw420_kpi_list');return ctx.fixture}};
run("demo=false;api=fakeApi;v420LiveKpiFor=null;v410AccessFor=profile.id");
await run("route('reports')");
let htmlOut=run("$('main').innerHTML");
assert.match(htmlOut,/Upcoming meeting scorecard/);
assert.match(htmlOut,/Next synthetic meeting/);
assert.match(htmlOut,/Historical synthetic KPI/);
assert.match(htmlOut,/Carry Forward Selected KPIs/);
assert.match(htmlOut,/Delete KPI/);
assert.match(htmlOut,/STAGING/);
assert.ok(run("v420LiveKpiFor===profile.id"));
console.log('PASS connected staging renderer and backend RPC routing using mock response');
const q=run('v410Quarter()'),date=q+'T05:00:00Z';
ctx.meetingFixture=[
 {id:'closed-1',title:'Synthetic last concluded',series:'Sales Level 10',planned_at:date,status:'closed',roster:[{member_id:id,name:'Synthetic CEO',status:'present'},{member_id:'guest',name:'Synthetic member',status:'pending'}]},
 {id:'open-1',title:'Synthetic open',series:'Sales Level 10',planned_at:date,status:'open',roster:[{member_id:id,name:'Synthetic CEO',status:'present'}]}
];
ctx.fakeApi.rpc=async(n,a)=>{assert.equal(n,'vaw410_scoped_meetings');return ctx.meetingFixture};
await run("route('v420-attendance')");
htmlOut=run("$('main').innerHTML");
assert.match(htmlOut,/Synthetic last concluded/);
assert.match(htmlOut,/Quarter-wise attendance/);
assert.doesNotMatch(htmlOut,/Synthetic open/);
assert.equal(run('v420LiveAtRows().filtered.length'),2);
assert.equal(run('v420Count(v420LiveAtRows().filtered).ratio'),50);
run("v420LiveAtPeople=[profile.id];render()");
assert.equal(run('v420Count(v420LiveAtRows().filtered).ratio'),100);
ctx.sheetPerson={id,name:'Synthetic CEO',department:'Leadership',designation:'CEO'};
ctx.sheetRocks=[{title:'Synthetic quarterly Rock',rock_owner_id:id,rock_weeks:5,rock_plan:[{week:1,action:'Synthetic weekly action'}]}];
assert.match(run("v420LiveSheetHTML(sheetPerson,v410Quarter(),sheetRocks)"),/Timeline: 5 weeks/);
assert.match(run("v420LiveSheetHTML(sheetPerson,v410Quarter(),sheetRocks)"),/Synthetic weekly action/);
assert.match(run("v420LiveSheetHTML(sheetPerson,v410Quarter(),sheetRocks)"),/Blank cells may be filled manually/);
console.log('PASS connected reports renderer: latest closed attendance, member multi-filter, invited-only denominator, and Weekly Action Sheet');
