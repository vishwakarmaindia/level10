-- V4.2.0 quarterly scorecard integration. Additive; existing KPI and scorecard values stay untouched.
begin;
create table vaw420_private.release_config(cutover_quarter date not null primary key);
insert into vaw420_private.release_config values(vaw410_private.qstart(vaw410_private.today()));
alter table vaw420_private.release_config enable row level security;
revoke all on vaw420_private.release_config from public,anon,authenticated;
alter table public.kpi_templates add column v420_quarter date, add column v420_root uuid, add column v420_source uuid, add column v420_source_q date, add column v420_archived_at timestamptz;
alter table public.kpi_templates add constraint v420_quarter_start check(v420_quarter is null or v420_quarter=vaw410_private.qstart(v420_quarter));
create index v420_kpi_owner_quarter on public.kpi_templates(owner_member_id,v420_quarter);
create function vaw420_private.kpi_q(p_q date) returns date language sql stable security definer set search_path='' as $$select coalesce(p_q,(select cutover_quarter from vaw420_private.release_config))$$;
create function vaw420_private.member_core(p_member uuid) returns boolean language sql stable security definer set search_path='' as $$
select coalesce((select t.active and (t.role='admin' or coalesce('core'=any(a.modules),t.core_access)) from public.team_members t left join vaw410_private.access a on a.member_id=t.id where t.id=p_member),false)
$$;
create function vaw420_private.kpi_read(p_owner uuid,p_dep uuid) returns boolean language sql stable security definer set search_path='' as $$
select coalesce(vaw410_private.me() is not null and vaw410_private.has_menu('core') and (public.is_admin() or p_owner=vaw410_private.me() or vaw410_private.facilitates('core',p_dep)),false)
$$;
create function vaw420_private.kpi_write(p_right text,p_owner uuid,p_dep uuid) returns boolean language sql stable security definer set search_path='' as $$
select coalesce(vaw410_private.me() is not null and vaw410_private.has_menu('core') and vaw420_private.member_core(p_owner) and (public.is_admin() or p_owner=vaw410_private.me() or vaw420_private.can_act(p_right,p_dep)),false)
$$;
create function vaw420_private.kpi_next(p_owner uuid) returns uuid language sql stable security definer set search_path='' as $$
select m.id from public.meetings m join public.meeting_attendance a on a.meeting_id=m.id and a.member_id=p_owner where m.status='open' and m.deleted_at is null and m.closed_at is null and m.planned_at>=now() order by m.planned_at,m.id limit 1
$$;
-- Existing templates without new metadata belong to the cutover quarter. Existing score snapshots keep their historical meeting quarter and targets.
create or replace function public.vaw2_kpi_owner_guard() returns trigger language plpgsql security definer set search_path='' as $$
begin if new.owner_member_id is not null and new.active and not vaw420_private.member_core(new.owner_member_id) then raise exception 'Choose an active Core Team KPI owner';end if;return new;end$$;
create or replace function public.vaw309_kpi_owner_guard() returns trigger language plpgsql security definer set search_path='' as $$
begin if new.active and not vaw420_private.member_core(new.owner_member_id) then raise exception 'Assign an active Core Team KPI owner';end if;return new;end$$;
create function vaw420_private.template_guard() returns trigger language plpgsql security definer set search_path='' as $$
declare q date; d uuid;
begin
 if tg_op='DELETE' then raise exception 'Archive KPIs instead of deleting their history';end if;
 if auth.uid() is null then return new;end if;
 if tg_op='UPDATE' then
  q:=vaw420_private.kpi_q(old.v420_quarter);
  if q<vaw410_private.qstart(vaw410_private.today()) or not old.active then raise exception 'Historical or archived KPI is read only';end if;
  if new.owner_member_id is distinct from old.owner_member_id or new.department_id is distinct from old.department_id or new.v420_quarter is distinct from old.v420_quarter or new.v420_root is distinct from old.v420_root or new.v420_source is distinct from old.v420_source or new.v420_source_q is distinct from old.v420_source_q then raise exception 'KPI ownership, quarter and source are immutable';end if;
  if old.active and not new.active then if not public.is_admin() then raise exception 'Only CEO/Admin can delete KPI';end if; new.v420_archived_at:=clock_timestamp();return new;end if;
 else
  new.v420_quarter:=coalesce(new.v420_quarter,vaw410_private.qstart(vaw410_private.today()));q:=new.v420_quarter;
  new.v420_root:=coalesce(new.v420_root,new.id);
  if new.v420_source is not null and not vaw420_private.kpi_write('kpi_carry',new.owner_member_id,new.department_id) then raise exception 'Carry-forward right not granted';end if;
 end if;
 if not vaw420_private.kpi_write(case when tg_op='INSERT' and new.v420_source is not null then 'kpi_carry' else 'kpi_manage' end,new.owner_member_id,new.department_id) then raise exception 'KPI management right not granted';end if;
 if q<vaw410_private.qstart(vaw410_private.today()) or q<>vaw410_private.qstart(q) then raise exception 'Choose an editable quarter';end if;
 select department_id into d from public.team_members where id=new.owner_member_id for update;
 if (d is null and not exists(select 1 from public.team_members t where t.id=new.owner_member_id and t.role='admin' and exists(select 1 from public.departments x where x.id=new.department_id))) or (d is not null and d<>new.department_id) or length(trim(coalesce(new.name,''))) not between 1 and 250 or length(trim(coalesce(new.unit,''))) not between 1 and 100 or new.target is null or new.target::text in ('NaN','Infinity','-Infinity') or new.direction not in ('gte','lte') then raise exception 'Valid owner, name, unit, target and rule required';end if;
 if exists(select 1 from public.kpi_templates k where k.id<>new.id and k.owner_member_id=new.owner_member_id and vaw420_private.kpi_q(k.v420_quarter)=q and (lower(trim(k.name))=lower(trim(new.name)) or coalesce(k.v420_root,k.id)=new.v420_root)) then raise exception 'KPI already in destination quarter';end if;
 return new;
end$$;
create trigger vaw420_template_guard before insert or update or delete on public.kpi_templates for each row execute function vaw420_private.template_guard();
-- Legacy scorecard schedulers and existing reports still use the original public.scorecards table.
create function vaw420_private.score_insert_guard() returns trigger language plpgsql security definer set search_path='' as $$
declare k public.kpi_templates%rowtype; m public.meetings%rowtype;
begin
 if new.template_id is null then if auth.uid() is not null then raise exception 'Use a quarterly KPI template';end if;return new;end if;
 select * into k from public.kpi_templates where id=new.template_id;
 select * into m from public.meetings where id=new.meeting_id;
 if not found or k.id is null or not k.active or k.owner_member_id is null or not vaw420_private.member_core(k.owner_member_id) or m.status<>'open' or m.closed_at is not null or m.deleted_at is not null or m.planned_at<now() or vaw420_private.kpi_q(k.v420_quarter)<>vaw410_private.qstart((m.planned_at at time zone 'Asia/Kolkata')::date) or not exists(select 1 from public.meeting_attendance a where a.meeting_id=m.id and a.member_id=k.owner_member_id) or (m.v3_scoped and not k.department_id=any(m.v3_department_ids)) then return null;end if;
 if exists(select 1 from public.scorecards s where s.meeting_id=m.id and s.template_id=k.id) then return null;end if;
 new.owner_member_id:=k.owner_member_id;new.department_id:=k.department_id;new.name:=k.name;new.unit:=k.unit;new.target:=k.target;new.direction:=k.direction;
 if auth.uid() is not null and (new.actual is not null or coalesce(new.notes,'')<>'') then raise exception 'Enter actuals through next meeting scorecard';end if;
 return new;
end$$;
create trigger vaw420_score_insert before insert on public.scorecards for each row execute function vaw420_private.score_insert_guard();
-- Guard EVERY write path, including old scorecard/preparation RPCs and direct table calls.
create or replace function public.vaw309_score_guard() returns trigger language plpgsql security definer set search_path='' as $$
declare k public.kpi_templates%rowtype; m public.meetings%rowtype;
begin
 if auth.uid() is null then return new;end if;
 if new.owner_member_id is distinct from old.owner_member_id or new.meeting_id is distinct from old.meeting_id or new.template_id is distinct from old.template_id or new.department_id is distinct from old.department_id or new.id is distinct from old.id then raise exception 'Scorecard identity is immutable';end if;
 select * into k from public.kpi_templates where id=old.template_id;select * into m from public.meetings where id=old.meeting_id;
 if new.actual is distinct from old.actual or new.notes is distinct from old.notes then
  if not vaw420_private.kpi_write('kpi_entry',old.owner_member_id,old.department_id) or old.meeting_id is distinct from vaw420_private.kpi_next(old.owner_member_id) or not coalesce(k.active,false) or vaw420_private.kpi_q(k.v420_quarter)<>vaw410_private.qstart((m.planned_at at time zone 'Asia/Kolkata')::date) then raise exception 'Score entry is limited to the next upcoming meeting and assigned active KPI';end if;
  if new.actual::text in ('NaN','Infinity','-Infinity') or length(coalesce(new.notes,''))>8000 then raise exception 'Invalid achievement or note';end if;
 end if;
 if (new.name,new.unit,new.target,new.direction) is distinct from (old.name,old.unit,old.target,old.direction) then
  if old.actual is not null or coalesce(old.notes,'')<>'' or m.status<>'open' or m.planned_at<now() or m.closed_at is not null or not vaw420_private.kpi_write('kpi_manage',old.owner_member_id,old.department_id) or not coalesce(k.active,false) or (new.name,new.unit,new.target,new.direction) is distinct from (k.name,k.unit,k.target,k.direction) or vaw420_private.kpi_q(k.v420_quarter)<>vaw410_private.qstart((m.planned_at at time zone 'Asia/Kolkata')::date) then raise exception 'Recorded/historical scorecard targets are immutable';end if;
 end if;
 return new;
end$$;
create function vaw420_private.score_delete_guard() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if auth.uid() is not null and (old.actual is not null or coalesce(old.notes,'')<>'' or not exists(select 1 from public.meetings m where m.id=old.meeting_id and m.status='open' and m.closed_at is null and m.planned_at>=now()) or not public.is_admin()) then raise exception 'Recorded or historical scorecards cannot be deleted';end if;return old;
end$$;
create trigger vaw420_score_delete before delete on public.scorecards for each row execute function vaw420_private.score_delete_guard();
-- Write through the original scorecard rows, preserving notification/report compatibility.
create function vaw420_private.kpi_sync(p_id uuid) returns void language plpgsql security definer set search_path='' as $$
declare k public.kpi_templates%rowtype;
begin
 select * into k from public.kpi_templates where id=p_id;
 if not k.active then
  delete from public.scorecards s using public.meetings m where s.template_id=k.id and s.meeting_id=m.id and s.actual is null and coalesce(s.notes,'')='' and m.status='open' and m.closed_at is null and m.planned_at>=now();
  update public.report_updates r set submitted=exists(select 1 from public.scorecards z where z.meeting_id=r.meeting_id and z.department_id=r.department_id) and not exists(select 1 from public.scorecards z where z.meeting_id=r.meeting_id and z.department_id=r.department_id and (z.actual is null or z.target is null or z.owner_member_id is null)),updated_at=clock_timestamp() from public.meetings m where r.meeting_id=m.id and r.department_id=k.department_id and m.status='open' and m.closed_at is null and m.planned_at>=now() and (not m.v3_scoped or k.department_id=any(m.v3_department_ids));
  return;
 end if;
 update public.scorecards s set name=k.name,unit=k.unit,target=k.target,direction=k.direction,updated_at=clock_timestamp() from public.meetings m where s.template_id=k.id and s.meeting_id=m.id and s.actual is null and coalesce(s.notes,'')='' and m.status='open' and m.closed_at is null and m.planned_at>=now() and vaw420_private.kpi_q(k.v420_quarter)=vaw410_private.qstart((m.planned_at at time zone 'Asia/Kolkata')::date) and (s.name,s.unit,s.target,s.direction) is distinct from (k.name,k.unit,k.target,k.direction);
 insert into public.scorecards(meeting_id,department_id,template_id,name,unit,target,direction,owner_member_id)
 select m.id,k.department_id,k.id,k.name,k.unit,k.target,k.direction,k.owner_member_id from public.meetings m join public.meeting_attendance a on a.meeting_id=m.id and a.member_id=k.owner_member_id where m.status='open' and m.closed_at is null and m.deleted_at is null and m.planned_at>=now() and vaw420_private.kpi_q(k.v420_quarter)=vaw410_private.qstart((m.planned_at at time zone 'Asia/Kolkata')::date) and (not m.v3_scoped or k.department_id=any(m.v3_department_ids)) and not exists(select 1 from public.scorecards s where s.meeting_id=m.id and s.template_id=k.id);
 update public.report_updates r set submitted=exists(select 1 from public.scorecards z where z.meeting_id=r.meeting_id and z.department_id=r.department_id) and not exists(select 1 from public.scorecards z where z.meeting_id=r.meeting_id and z.department_id=r.department_id and (z.actual is null or z.target is null or z.owner_member_id is null)),updated_at=clock_timestamp() from public.meetings m where r.meeting_id=m.id and r.department_id=k.department_id and m.status='open' and m.closed_at is null and m.planned_at>=now() and exists(select 1 from public.scorecards z where z.meeting_id=m.id and z.template_id=k.id);
end$$;
create function vaw420_private.kpi_after_change() returns trigger language plpgsql security definer set search_path='' as $$begin perform vaw420_private.kpi_sync(new.id);return new;end$$;
create trigger vaw420_kpi_sync after insert or update on public.kpi_templates for each row execute function vaw420_private.kpi_after_change();
-- Restrict existing public row access within scope. Legacy views still function for administrators and authorised facilitators.
create policy vaw420_template_scope on public.kpi_templates as restrictive for select to authenticated using(vaw420_private.kpi_read(owner_member_id,department_id));
create policy vaw420_score_scope on public.scorecards as restrictive for select to authenticated using(vaw420_private.kpi_read(owner_member_id,department_id));
grant execute on function vaw420_private.kpi_read(uuid,uuid) to authenticated;
create function vaw420_private.kpi_list() returns jsonb language plpgsql stable security definer set search_path='' as $$
declare p jsonb; defs jsonb; history jsonb; upcoming jsonb;
begin
 if vaw410_private.me() is null or not vaw410_private.has_menu('core') then raise exception 'Scorecard access required';end if;
 select coalesce(jsonb_agg(jsonb_build_object('id',t.id,'display_name',t.display_name,'department_id',t.department_id,'can_manage',vaw420_private.kpi_write('kpi_manage',t.id,t.department_id),'can_carry',vaw420_private.kpi_write('kpi_carry',t.id,t.department_id),'can_enter',vaw420_private.kpi_write('kpi_entry',t.id,t.department_id)) order by t.display_name),'[]') into p from public.team_members t where vaw420_private.member_core(t.id) and vaw420_private.kpi_read(t.id,t.department_id);
 select coalesce(jsonb_agg(to_jsonb(k)||jsonb_build_object('v420_quarter',vaw420_private.kpi_q(k.v420_quarter)) order by k.name),'[]') into defs from public.kpi_templates k where vaw420_private.kpi_read(k.owner_member_id,k.department_id);
 select coalesce(jsonb_agg(to_jsonb(s)||jsonb_build_object('quarter',vaw410_private.qstart((m.planned_at at time zone 'Asia/Kolkata')::date),'meeting_title',m.title,'planned_at',m.planned_at,'employee_name',t.display_name) order by m.planned_at desc,s.name),'[]') into history from public.scorecards s join public.meetings m on m.id=s.meeting_id left join public.team_members t on t.id=s.owner_member_id where vaw420_private.kpi_read(s.owner_member_id,s.department_id) and m.deleted_at is null and m.status<>'cancelled' and vaw410_private.qstart((m.planned_at at time zone 'Asia/Kolkata')::date)<vaw410_private.qstart(vaw410_private.today());
 select coalesce(jsonb_agg(to_jsonb(s)||jsonb_build_object('meeting_title',m.title,'planned_at',m.planned_at,'employee_name',t.display_name,'can_enter',vaw420_private.kpi_write('kpi_entry',s.owner_member_id,s.department_id)) order by m.planned_at,t.display_name,s.name),'[]') into upcoming from public.scorecards s join public.meetings m on m.id=s.meeting_id join public.kpi_templates k on k.id=s.template_id and k.active join public.team_members t on t.id=s.owner_member_id where vaw420_private.kpi_read(s.owner_member_id,s.department_id) and s.meeting_id=vaw420_private.kpi_next(s.owner_member_id) and vaw420_private.kpi_q(k.v420_quarter)=vaw410_private.qstart((m.planned_at at time zone 'Asia/Kolkata')::date);
 return jsonb_build_object('people',p,'definitions',defs,'history',history,'upcoming',upcoming);
end$$;
create function vaw420_private.kpi_save(p_id uuid,p_owner uuid,p_q date,p_name text,p_unit text,p_target numeric,p_direction text,p_department uuid) returns uuid language plpgsql security definer set search_path='' as $$
declare k public.kpi_templates%rowtype; d uuid; out_id uuid;
begin
 select department_id into d from public.team_members where id=p_owner;
 if d is null and p_id is not null then select department_id into d from public.kpi_templates where id=p_id;end if;
 if d is null and exists(select 1 from public.team_members where id=p_owner and role='admin') then d:=p_department;end if;
 if not vaw420_private.kpi_write('kpi_manage',p_owner,d) or p_q is null or p_q<vaw410_private.qstart(vaw410_private.today()) or p_q<>vaw410_private.qstart(p_q) then raise exception 'KPI management right or quarter invalid';end if;
 if p_id is null then
  insert into public.kpi_templates(owner_member_id,department_id,name,unit,target,direction,v420_quarter) values(p_owner,d,trim(p_name),trim(p_unit),p_target,p_direction,p_q) returning id into out_id;
 else
  select * into k from public.kpi_templates where id=p_id for update;
  if not found or not k.active or k.owner_member_id is distinct from p_owner or vaw420_private.kpi_q(k.v420_quarter)<>p_q then raise exception 'KPI owner or quarter mismatch';end if;
  update public.kpi_templates set name=trim(p_name),unit=trim(p_unit),target=p_target,direction=p_direction where id=p_id returning id into out_id;
 end if;
 return out_id;
end$$;
create function vaw420_private.kpi_carry(p_entries jsonb,p_dest date) returns jsonb language plpgsql security definer set search_path='' as $$
declare x jsonb;k public.kpi_templates%rowtype;s public.scorecards%rowtype;m public.meetings%rowtype; src_q date; src_id uuid; root_id uuid; o uuid; d uuid; nm text; u text; dr text; result jsonb:='[]'; new_id uuid;
begin
 if jsonb_typeof(p_entries) is distinct from 'array' or jsonb_array_length(p_entries) not between 1 and 100 or p_dest is null or p_dest<>vaw410_private.qstart(p_dest) or p_dest<vaw410_private.qstart(vaw410_private.today()) then raise exception 'Choose selected KPIs and editable destination';end if;
 for x in select value from jsonb_array_elements(p_entries) loop
  src_id:=(x->>'id')::uuid;
  if x->>'kind'='score' then
   select * into s from public.scorecards where id=src_id; if not found or not vaw420_private.kpi_read(s.owner_member_id,s.department_id) then raise exception 'Historical source unavailable';end if;
   select * into m from public.meetings where id=s.meeting_id and deleted_at is null and status<>'cancelled';if not found then raise exception 'Historical source meeting unavailable';end if;
   src_q:=vaw410_private.qstart((m.planned_at at time zone 'Asia/Kolkata')::date);o:=s.owner_member_id;nm:=s.name;u:=s.unit;dr:=s.direction;
   select coalesce(v420_root,id) into root_id from public.kpi_templates where id=s.template_id;root_id:=coalesce(root_id,s.id);
  elsif x->>'kind'='definition' then
   select * into k from public.kpi_templates where id=src_id and active;if not found or not vaw420_private.kpi_read(k.owner_member_id,k.department_id) then raise exception 'Source definition unavailable';end if;
   src_q:=vaw420_private.kpi_q(k.v420_quarter);o:=k.owner_member_id;nm:=k.name;u:=k.unit;dr:=k.direction;root_id:=coalesce(k.v420_root,k.id);
  else raise exception 'Invalid source kind';end if;
  select department_id into d from public.team_members where id=o;
  if d is null and exists(select 1 from public.team_members where id=o and role='admin') then d:=case when x->>'kind'='score' then s.department_id else k.department_id end;end if;
  if src_q>=p_dest or not vaw420_private.kpi_write('kpi_carry',o,d) then raise exception 'Later quarter and carry-forward right required';end if;
  insert into public.kpi_templates(owner_member_id,department_id,name,unit,target,direction,v420_quarter,v420_root,v420_source,v420_source_q) values(o,d,nm,u,(x->>'target')::numeric,dr,p_dest,root_id,src_id,src_q) returning id into new_id;
  result:=result||jsonb_build_array(new_id);
 end loop;
 return result;
end$$;
create function vaw420_private.kpi_delete(p_id uuid) returns void language plpgsql security definer set search_path='' as $$
begin if vaw410_private.me() is null or not public.is_admin() then raise exception 'Only CEO/Admin may delete KPI';end if;update public.kpi_templates set active=false where id=p_id and active;if not found then raise exception 'Active KPI unavailable';end if;end$$;
create function vaw420_private.kpi_actuals(p_entries jsonb) returns void language plpgsql security definer set search_path='' as $$
declare x jsonb;s public.scorecards%rowtype;
begin
 if jsonb_typeof(p_entries) is distinct from 'array' or jsonb_array_length(p_entries) not between 1 and 200 or jsonb_array_length(p_entries)<>(select count(distinct value->>'id') from jsonb_array_elements(p_entries)) then raise exception 'Choose unique scorecard rows';end if;
 for x in select value from jsonb_array_elements(p_entries) order by value->>'id' loop
  select * into s from public.scorecards where id=(x->>'id')::uuid for update;
  if not found or not vaw420_private.kpi_write('kpi_entry',s.owner_member_id,s.department_id) or s.meeting_id is distinct from vaw420_private.kpi_next(s.owner_member_id) or s.updated_at is distinct from (x->>'expected')::timestamptz then raise exception 'Upcoming scorecard permission or version changed';end if;
  update public.scorecards set actual=nullif(x->>'actual','')::numeric,notes=coalesce(x->>'notes',''),updated_at=clock_timestamp(),updated_by=auth.uid() where id=s.id;
  update public.report_updates r set submitted=exists(select 1 from public.scorecards z where z.meeting_id=s.meeting_id and z.department_id=s.department_id) and not exists(select 1 from public.scorecards z where z.meeting_id=s.meeting_id and z.department_id=s.department_id and (z.actual is null or z.target is null or z.owner_member_id is null)),updated_by=auth.uid(),updated_at=clock_timestamp() where r.meeting_id=s.meeting_id and r.department_id=s.department_id;
 end loop;
end$$;
create function public.vaw420_kpi_list() returns jsonb language sql stable set search_path='' as $$select vaw420_private.kpi_list()$$;
create function public.vaw420_kpi_save(p_id uuid,p_owner uuid,p_q date,p_name text,p_unit text,p_target numeric,p_direction text,p_department uuid default null) returns uuid language sql set search_path='' as $$select vaw420_private.kpi_save(p_id,p_owner,p_q,p_name,p_unit,p_target,p_direction,p_department)$$;
create function public.vaw420_kpi_carry(p_entries jsonb,p_dest date) returns jsonb language sql set search_path='' as $$select vaw420_private.kpi_carry(p_entries,p_dest)$$;
create function public.vaw420_kpi_delete(p_id uuid) returns void language sql set search_path='' as $$select vaw420_private.kpi_delete(p_id)$$;
create function public.vaw420_kpi_actuals(p_entries jsonb) returns void language sql set search_path='' as $$select vaw420_private.kpi_actuals(p_entries)$$;
revoke all on function vaw420_private.kpi_q(date),vaw420_private.member_core(uuid),vaw420_private.kpi_write(text,uuid,uuid),vaw420_private.kpi_next(uuid),vaw420_private.template_guard(),vaw420_private.score_insert_guard(),vaw420_private.score_delete_guard(),vaw420_private.kpi_sync(uuid),vaw420_private.kpi_after_change() from public,anon,authenticated;
revoke all on function vaw420_private.kpi_read(uuid,uuid),vaw420_private.kpi_list(),vaw420_private.kpi_save(uuid,uuid,date,text,text,numeric,text,uuid),vaw420_private.kpi_carry(jsonb,date),vaw420_private.kpi_delete(uuid),vaw420_private.kpi_actuals(jsonb),public.vaw420_kpi_list(),public.vaw420_kpi_save(uuid,uuid,date,text,text,numeric,text,uuid),public.vaw420_kpi_carry(jsonb,date),public.vaw420_kpi_delete(uuid),public.vaw420_kpi_actuals(jsonb) from public,anon,authenticated;
grant execute on function vaw420_private.kpi_read(uuid,uuid),vaw420_private.kpi_list(),vaw420_private.kpi_save(uuid,uuid,date,text,text,numeric,text,uuid),vaw420_private.kpi_carry(jsonb,date),vaw420_private.kpi_delete(uuid),vaw420_private.kpi_actuals(jsonb),public.vaw420_kpi_list(),public.vaw420_kpi_save(uuid,uuid,date,text,text,numeric,text,uuid),public.vaw420_kpi_carry(jsonb,date),public.vaw420_kpi_delete(uuid),public.vaw420_kpi_actuals(jsonb) to authenticated;
commit;
