// Actual scoped employee workspace. Reuses the server-authorized existing module APIs.
let v420WorkspaceTaskRows=[],v420WorkspaceOwner=null,v420RightsFor=null,v420RightsLive=null;
const v420RightBefore=v420Right;v420Right=function(key,dep){if(demo)return v420RightBefore(key,dep);if(!v420RightBefore(key,dep))return false;if(isAdmin())return true;return v420RightsFor===profile.id&&(v420RightsLive===null||v420RightsLive.includes(key))};
const v420WorkspaceRefreshBefore=refresh;refresh=async function(initial=false){await v420WorkspaceRefreshBefore(initial);if(demo||!profile||isAdmin())return;const actor=profile.id;try{const x=await api.rpc('vaw420_rights_get',{p_member:actor});if(profile?.id===actor){v420RightsFor=actor;v420RightsLive=x?.rights??null;render()}}catch(err){v420RightsFor=null;v420RightsLive=[]}};
const v420WorkspaceSignoutBefore=signout;signout=async function(){v420WorkspaceTaskRows=[];v420WorkspaceOwner=null;v420RightsFor=null;v420RightsLive=null;return v420WorkspaceSignoutBefore()};
const v420WorkspaceHas=(p,module,right)=>!!(p&&v410Has(module)&&(isAdmin()||p.id===profile.id||v420Right(right,p.department_id)));
const v420WorkspaceBtn=(label,action,id)=>v420B(label,'v420-workspace-'+action,id);
const v420ScopedOrgBefore=v410OrgPage;v410OrgPage=function(){if(demo)return v420ScopedOrgBefore();return header('Organisation Chart','Select an employee to open authorised work')+v410Feedback()+(v410Loading||v410Error?'':'<section class="card">'+v410Table(['Employee','Designation','Department','Reports to'],v410ScopedPeople.map(p=>[v420WorkspaceBtn(p.name,'person',p.id),e(p.designation||'—'),e(p.department),e(v410ScopedPeople.find(x=>x.id===p.manager_id)?.name||'—')]))+'</section>')};
const v420ProfileConnectedBefore=v3ProfilePage;v3ProfilePage=function(){const original=v420ProfileConnectedBefore(),p=v3ProfileData;if(demo||!p)return original;
 const buttons=[
 ['org','profile_edit','Edit profile','profile'],
 ['diary','diary_manage','Add Daily Default Diary task','diary-add'],
 ['diary','diary_manage','View / manage Diary schedules','diary'],
 ['core','rock_manage','Add Rock','rock-add'],
 ['core','rock_manage','View / edit quarterly Rocks','rock'],
 ['core','kpi_manage','Add KPI','kpi-add'],
 ['core','kpi_manage','View / edit quarterly scorecards','kpi'],
 ['tasks','task_manage','Assign company task','task-add'],
 ['tasks','task_manage','View company tasks','task']
 ].filter(([mod,right,label,a])=>a==='profile'?v410Has('org')&&(isAdmin()||v420Right(right,p.department_id)):v420WorkspaceHas(p,mod,right));
 return original+(buttons.length?'<section class="card"><h3>Employee workspace</h3><div class="toolbar">'+buttons.map(([, ,label,a])=>v420WorkspaceBtn(label,a,p.id)).join('')+'</div></section>':'');
};
async function v420LiveProfileOpen(id){await v3OpenProfile(id)}
async function v420WorkspaceAction(a,id){if(a==='person')return v420LiveProfileOpen(id);if(a==='task-edit'){const t=v420WorkspaceTaskRows.find(x=>x.id===id);if(!t)throw Error('Task not in employee workspace');return dialog('Correct task details',field('Title',inp('title',t.title,'text','required maxlength="250"'))+field('Description',ta('description',t.description||''))+field('Deadline (IST)',inp('due',v3LocalDateTime(t.due_at),'datetime-local','required'))+field('Priority','<select name="priority">'+['low','normal','high','urgent'].map(x=>opt(x,x,t.priority)).join('')+'</select>'),async v=>{await api.rpc('vaw420_workspace_task_edit',{p_id:id,p_title:v.title,p_description:v.description,p_due:v3ReadTime(v.due),p_priority:v.priority,p_expected:t.updated_at});toast('Task details updated')},'Save task')}const p=v3ProfileData;if(!p||p.id!==id)throw Error('Select employee');const allowed=(module,right)=>{if(!v420WorkspaceHas(p,module,right))throw Error('Action not granted')};
 if(a==='profile'){if(isAdmin())return v3EditProfile(id);if(!v420Right('profile_edit',p.department_id))throw Error('Profile edit not granted');return dialog('Edit profile · '+p.name,field('Designation',inp('designation',p.designation||'','text','maxlength="150"'))+field('Job duties / KRA',ta('duties',p.duties||'')),async v=>{await api.rpc('vaw420_workspace_profile_save',{p_member:id,p_designation:v.designation,p_duties:v.duties});await v420LiveProfileOpen(id);toast('Profile updated')},'Save profile')}
 if(a==='diary'||a==='diary-add'){allowed('diary','diary_manage');view='v410-diary';v410ResetFilters();v410Person=id;await v410Load();render();if(a==='diary-add'){v420WorkspaceOwner=id;try{v410DiaryEdit()}finally{v420WorkspaceOwner=null}}return}
 if(a==='rock'||a==='rock-add'){allowed('core','rock_manage');view='rock';v410ResetFilters();v410Person=id;await v410Load();render();if(a==='rock-add'){v420WorkspaceOwner=id;try{v410EditRock()}finally{v420WorkspaceOwner=null}}return}
 if(a==='kpi'||a==='kpi-add'){allowed('core','kpi_manage');await route('reports');v420LiveKpiOwner=id;render();if(a==='kpi-add')v420LiveKpiEdit(null,id);return}
 if(a==='task'||a==='task-add'){allowed('tasks','task_manage');if(a==='task-add'){v420WorkspaceOwner=id;try{v3NewTask()}finally{v420WorkspaceOwner=null}return}const tasks=await api.rpc('vaw420_workspace_tasks',{p_member:id});dialog('Company tasks · '+p.name,tasks.length?v410Table(['Task','Status','Deadline','Action'],tasks.map(t=>[e(t.title),tag(t.status,'info'),e(v420Short(t.due_at)),(isAdmin()||v420Right('task_manage',p.department_id))&&!['completed','cancelled'].includes(t.status)?v420WorkspaceBtn('Edit task','task-edit',t.id):'—'])):empty('No tasks'),async()=>{},'Close');v420WorkspaceTaskRows=tasks;return}
}
document.addEventListener('click',async ev=>{const b=ev.target.closest?.('[data-action^="v420-workspace-"]');if(demo||!b)return;ev.preventDefault();ev.stopImmediatePropagation();try{await v420WorkspaceAction(b.dataset.action.slice('v420-workspace-'.length),b.dataset.id)}catch(err){toast(err.message||String(err))}},true);
