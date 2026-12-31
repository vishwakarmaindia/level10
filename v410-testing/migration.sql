-- V4.1.0 testing candidate. Apply only to isolated staging until release approval.
begin;
create schema vaw410_private;
revoke all on schema vaw410_private from public,anon,authenticated;
grant usage on schema vaw410_private to authenticated;
create table vaw410_private.access (
 member_id uuid primary key references public.team_members(id) on delete cascade,
 modules text[] not null,
 facilitator_modules text[] not null default '{}',
 all_departments boolean not null default false,
 department_ids uuid[] not null default '{}',
 updated_at timestamptz not null default now(),
 changed_by uuid not null,
 check(modules <@ array['tasks','diary','level10','core','org']),
 check(facilitator_modules <@ modules)
);
create table vaw410_private.diary (
 id uuid primary key default gen_random_uuid(), owner_id uuid not null references public.team_members(id),
 department_id uuid references public.departments(id), created_by uuid not null references public.team_members(id),
 title text not null check(length(trim(title)) between 1 and 250), instructions text not null default '',
 start_date date not null, end_date date, due_time time not null default '10:00',
 unit text not null check(unit in ('day','week','month','year','workday')), step integer not null check(step between 1 and 365),
 weekdays integer[] not null default '{}', require_remarks boolean not null default false,
 created_at timestamptz not null default now(), stopped_at date,
 check(end_date is null or end_date>=start_date), check(weekdays <@ array[1,2,3,4,5,6,7])
);
create table vaw410_private.diary_completion (
 diary_id uuid references vaw410_private.diary(id), occurrence date not null, completed_at timestamptz not null default now(),
 completed_by uuid not null references public.team_members(id), remarks text not null default '', primary key(diary_id,occurrence)
);
create index on vaw410_private.diary(owner_id,start_date);
create index on vaw410_private.diary(department_id,start_date);
create index on vaw410_private.diary_completion(occurrence);
create table vaw410_private.quarter_closed (
 quarter_start date primary key, closed_at timestamptz not null default now(),
 closed_by uuid not null references public.team_members(id)
);
create table vaw410_private.rock_results (
 quarter_start date not null references vaw410_private.quarter_closed(quarter_start), rock_id uuid not null,
 owner_id uuid, department_id uuid not null, category text, title text not null, owner_name text not null,
 outcome text not null check(outcome in ('done','not_done')), original jsonb not null,
 primary key(quarter_start,rock_id)
);
create table vaw410_private.carry (
 source_id uuid primary key, source_quarter date not null, target_id uuid unique not null,
 target_quarter date not null, carried_at timestamptz not null default now(), carried_by uuid not null
);
alter table vaw410_private.access enable row level security;
alter table vaw410_private.diary enable row level security;
alter table vaw410_private.diary_completion enable row level security;
alter table vaw410_private.quarter_closed enable row level security;
alter table vaw410_private.rock_results enable row level security;
alter table vaw410_private.carry enable row level security;
revoke all on all tables in schema vaw410_private from public,anon,authenticated;

create function vaw410_private.today() returns date language sql stable set search_path='' as $$select (now() at time zone 'Asia/Kolkata')::date$$;
create function vaw410_private.qstart(d date) returns date language sql immutable set search_path='' as $$select date_trunc('quarter',d::timestamp)::date$$;
create function vaw410_private.qend(d date) returns date language sql immutable set search_path='' as $$select (date_trunc('quarter',d::timestamp)+interval '3 months - 1 day')::date$$;
create function vaw410_private.me() returns uuid language sql stable security definer set search_path='' as $$select public.vaw2_member_id()$$;
create function vaw410_private.has_menu(p_menu text) returns boolean language sql stable security definer set search_path='' as $$
 select coalesce((select case when t.role='admin' then true when a.member_id is not null then p_menu=any(a.modules)
 else p_menu in ('diary','tasks','org') or (t.core_access and p_menu in ('core','level10')) end
 from public.team_members t left join vaw410_private.access a on a.member_id=t.id where t.id=public.vaw2_member_id()),false)
$$;
create function vaw410_private.facilitates(p_menu text,p_dep uuid) returns boolean language sql stable security definer set search_path='' as $$
 select coalesce((select case when t.role='admin' then true when a.member_id is not null then p_menu=any(a.facilitator_modules) and (a.all_departments or p_dep=any(a.department_ids))
 else t.core_access and t.facilitator_role and p_menu in ('diary','level10','core','org','tasks') end
 from public.team_members t left join vaw410_private.access a on a.member_id=t.id where t.id=public.vaw2_member_id()),false)
$$;
create function vaw410_private.access_list() returns jsonb language plpgsql stable security definer set search_path='' as $$
declare r jsonb;
begin
 if vaw410_private.me() is null then raise exception 'Active account required'; end if;
 select coalesce(jsonb_agg(jsonb_build_object('member_id',t.id,'modules',coalesce(a.modules,array['tasks','diary','org']||case when t.core_access or t.role='admin' then array['core','level10'] else '{}'::text[] end),'facilitator_modules',coalesce(a.facilitator_modules,case when t.facilitator_role or t.role='admin' then array['tasks','diary','level10','core','org'] else '{}'::text[] end),'all_departments',coalesce(a.all_departments,t.facilitator_role or t.role='admin'),'department_ids',coalesce(a.department_ids,'{}'::uuid[]),'configured',a.member_id is not null,'legacy_core',t.core_access,'legacy_facilitator',t.facilitator_role)),'[]') into r
 from public.team_members t left join vaw410_private.access a on a.member_id=t.id where public.is_admin() or t.id=vaw410_private.me();
 return r;
end$$;
create function vaw410_private.save_member(p_id uuid,p_name text,p_email text,p_department uuid,p_active boolean,p_modules text[],p_facilitator text[],p_all boolean,p_departments uuid[]) returns uuid language plpgsql security definer set search_path='' as $$
declare mid uuid; legacy_core boolean; legacy_fac boolean;
begin
 if not public.is_admin() then raise exception 'CEO/Admin only';end if;
 if length(trim(coalesce(p_name,''))) not between 1 and 150 or p_department is null or not exists(select 1 from public.departments where id=p_department) then raise exception 'Name and valid department required'; end if;
 if p_modules is null or p_facilitator is null or not(p_modules <@ array['tasks','diary','level10','core','org']) or not(p_facilitator <@ p_modules) then raise exception 'Invalid permissions';end if;
 if p_all is null or p_departments is null or (cardinality(p_facilitator)>0 and not p_all and cardinality(p_departments)=0) or exists(select 1 from unnest(p_departments) d where not exists(select 1 from public.departments where id=d)) then raise exception 'Select permitted departments or all departments';end if;
 -- Only full, unrestricted legacy core grants receive the original coordinator powers.
 legacy_core:= 'core'=any(p_modules) and 'level10'=any(p_modules) and cardinality(p_facilitator)=0;
 legacy_fac:=p_all and array['tasks','diary','level10','core','org'] <@ p_facilitator;
 legacy_core:=legacy_core or legacy_fac;
 if p_id is null then
  insert into public.team_members(email,display_name,department_id,active,core_access,facilitator_role) values(lower(trim(p_email)),trim(p_name),p_department,p_active,legacy_core,legacy_fac) returning id into mid;
 else
  update public.team_members set display_name=trim(p_name),department_id=p_department,active=p_active,core_access=legacy_core,facilitator_role=legacy_fac where id=p_id and role='member' returning id into mid;
  if mid is null then raise exception 'Member unavailable';end if;
 end if;
 insert into vaw410_private.access(member_id,modules,facilitator_modules,all_departments,department_ids,changed_by) values(mid,p_modules,p_facilitator,p_all,p_departments,vaw410_private.me())
 on conflict(member_id) do update set modules=excluded.modules,facilitator_modules=excluded.facilitator_modules,all_departments=excluded.all_departments,department_ids=excluded.department_ids,updated_at=now(),changed_by=excluded.changed_by;
 return mid;
end$$;
-- Menu-aware domain checks. Private API only; caller cannot supply their own actor.
create function vaw410_private.diary_visible(p_owner uuid,p_dep uuid,p_creator uuid) returns boolean language sql stable security definer set search_path='' as $$
 select coalesce(vaw410_private.has_menu('diary') and (public.is_admin() or vaw410_private.me()=p_owner or vaw410_private.facilitates('diary',p_dep) or (not exists(select 1 from vaw410_private.access a where a.member_id=vaw410_private.me() and 'diary'=any(a.facilitator_modules) and not a.all_departments) and (vaw410_private.me()=p_creator or public.vaw3_direct_manager(p_owner,vaw410_private.me())))),false)
$$;
create function vaw410_private.diary_people() returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 if not vaw410_private.has_menu('diary') then raise exception 'Diary access required';end if;
 return coalesce((select jsonb_agg(jsonb_build_object('id',t.id,'name',t.display_name,'department_id',t.department_id,'department',d.name) order by t.display_name) from public.team_members t left join public.departments d on d.id=t.department_id where t.active and vaw410_private.diary_visible(t.id,t.department_id,null) and coalesce((select 'diary'=any(a.modules) from vaw410_private.access a where a.member_id=t.id),true)),'[]');
end$$;
create function vaw410_private.diary_create(p_owner uuid,p_title text,p_instructions text,p_start date,p_end date,p_time time,p_unit text,p_step integer,p_weekdays integer[],p_remarks boolean) returns uuid language plpgsql security definer set search_path='' as $$
declare d uuid; new_id uuid;
begin
 if not vaw410_private.has_menu('diary') then raise exception 'Diary access required';end if;
 select t.department_id into d from public.team_members t where t.id=p_owner and t.active and coalesce((select 'diary'=any(a.modules) from vaw410_private.access a where a.member_id=t.id),true);
 if not found or not(vaw410_private.diary_visible(p_owner,d,null)) then raise exception 'Assignee outside your permitted departments';end if;
 if p_start is null or p_start<vaw410_private.today() or p_start>vaw410_private.today()+730 or (p_end is not null and p_end<p_start) then raise exception 'Choose valid start/end dates, starting today or later';end if;
 insert into vaw410_private.diary(owner_id,department_id,created_by,title,instructions,start_date,end_date,due_time,unit,step,weekdays,require_remarks)
 values(p_owner,d,vaw410_private.me(),trim(p_title),coalesce(p_instructions,''),p_start,p_end,coalesce(p_time,'10:00'),p_unit,p_step,coalesce(p_weekdays,'{}'),coalesce(p_remarks,false)) returning id into new_id;
 return new_id;
end$$;
create function vaw410_private.occurs(p_start date,p_end date,p_stop date,p_unit text,p_step integer,p_weekdays integer[],p_date date) returns boolean language plpgsql immutable set search_path='' as $$
declare months integer; first_month date; desired date;
begin
 if p_date<p_start or (p_end is not null and p_date>p_end) or (p_stop is not null and p_date>=p_stop) then return false;end if;
 if p_unit='day' then return (p_date-p_start)%p_step=0;end if;
 if p_unit='workday' then return extract(isodow from p_date) between 1 and 6;end if;
 if p_unit='week' then
  if cardinality(p_weekdays)=0 then return (p_date-p_start)%(7*p_step)=0;end if;
  return ((p_date-date_trunc('week',p_start::timestamp)::date)/7)%p_step=0 and extract(isodow from p_date)::integer=any(p_weekdays);
 end if;
 months:=(extract(year from p_date)::int-extract(year from p_start)::int)*12+extract(month from p_date)::int-extract(month from p_start)::int;
 if months%(case when p_unit='year' then 12*p_step else p_step end)<>0 then return false;end if;
 first_month:=date_trunc('month',p_date::timestamp)::date;
 desired:=least(first_month+extract(day from p_start)::int-1,(first_month+interval '1 month - 1 day')::date);
 return p_date=desired;
end$$;
create function vaw410_private.diary_rows(p_from date,p_to date) returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 if not vaw410_private.has_menu('diary') then raise exception 'Diary access required';end if;
 if p_from is null or p_to is null or p_to<p_from or p_to-p_from>366 then raise exception 'Choose a date range of at most 367 days';end if;
 return coalesce((select jsonb_agg(jsonb_build_object('diary_id',d.id,'owner_id',d.owner_id,'owner_name',m.display_name,'department_id',d.department_id,'title',d.title,'instructions',d.instructions,'date',g.day::date,'due_time',d.due_time,'require_remarks',d.require_remarks,'completed_at',c.completed_at,'remarks',c.remarks,'status',case when c.completed_at is not null then case when c.completed_at>((g.day::date+d.due_time) at time zone 'Asia/Kolkata') then 'late' else 'done' end when g.day::date<vaw410_private.today() then 'missed' when now()>((g.day::date+d.due_time) at time zone 'Asia/Kolkata') then 'overdue' else 'pending' end) order by g.day,d.due_time,d.title)
 from vaw410_private.diary d join public.team_members m on m.id=d.owner_id cross join lateral generate_series(greatest(d.start_date,p_from)::timestamp,least(coalesce(d.end_date,p_to),p_to)::timestamp,interval '1 day') g(day)
 left join vaw410_private.diary_completion c on c.diary_id=d.id and c.occurrence=g.day::date
 where vaw410_private.diary_visible(d.owner_id,d.department_id,d.created_by) and vaw410_private.occurs(d.start_date,d.end_date,d.stopped_at,d.unit,d.step,d.weekdays,g.day::date)),'[]');
end$$;
create function vaw410_private.diary_definitions() returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 if not vaw410_private.has_menu('diary') then raise exception 'Diary access required';end if;
 return coalesce((select jsonb_agg(to_jsonb(d)||jsonb_build_object('owner_name',m.display_name,'can_manage',public.is_admin() or d.created_by=vaw410_private.me() or vaw410_private.facilitates('diary',d.department_id) or public.vaw3_direct_manager(d.owner_id,vaw410_private.me())) order by d.created_at desc) from vaw410_private.diary d join public.team_members m on m.id=d.owner_id where vaw410_private.diary_visible(d.owner_id,d.department_id,d.created_by)),'[]');
end$$;
create function vaw410_private.diary_complete(p_id uuid,p_date date,p_remarks text) returns void language plpgsql security definer set search_path='' as $$
declare d vaw410_private.diary%rowtype;
begin
 select * into d from vaw410_private.diary where id=p_id for update;
 if not found or not vaw410_private.has_menu('diary') or d.owner_id<>vaw410_private.me() then raise exception 'Only the assigned employee can complete this occurrence';end if;
 if p_date is null or p_date>vaw410_private.today() or not vaw410_private.occurs(d.start_date,d.end_date,d.stopped_at,d.unit,d.step,d.weekdays,p_date) then raise exception 'No scheduled occurrence on this date';end if;
 insert into vaw410_private.diary_completion(diary_id,occurrence,completed_by,remarks) values(d.id,p_date,vaw410_private.me(),coalesce(p_remarks,'')) on conflict(diary_id,occurrence) do nothing;
end$$;
create function vaw410_private.diary_end(p_id uuid,p_end date,p_stop boolean) returns void language plpgsql security definer set search_path='' as $$
declare d vaw410_private.diary%rowtype;
begin
 select * into d from vaw410_private.diary where id=p_id for update;
 if not found or not vaw410_private.has_menu('diary') or not(public.is_admin() or d.created_by=vaw410_private.me() or vaw410_private.facilitates('diary',d.department_id) or public.vaw3_direct_manager(d.owner_id,vaw410_private.me())) then raise exception 'No permission to change this schedule';end if;
 if d.stopped_at is not null then raise exception 'Stopped schedule is historical; create a new schedule to resume';end if;
 if p_stop then update vaw410_private.diary set stopped_at=greatest(vaw410_private.today()+1,d.start_date) where id=p_id;return;end if;
 if p_end is not null and (p_end<d.start_date or p_end<vaw410_private.today() or (d.end_date is not null and d.end_date<vaw410_private.today())) then raise exception 'Cannot rewrite past scheduled occurrences';end if;
 if d.end_date is not null and d.end_date<vaw410_private.today() then raise exception 'Ended schedule is historical; create a new one';end if;
 update vaw410_private.diary set end_date=p_end where id=p_id;
end$$;

-- Quarterly Rocks: the existing item and weekly-plan model is retained.
-- Existing legacy records are classified from start date (deadline fallback); no backfill or edits.
create function vaw410_private.rock_quarter(r public.work_items) returns date language sql immutable set search_path='' as $$select vaw410_private.qstart(coalesce(r.rock_start,r.due_date,(r.created_at at time zone 'Asia/Kolkata')::date))$$;
create function vaw410_private.rock_visible(p_owner uuid,p_dep uuid,p_type text) returns boolean language sql stable security definer set search_path='' as $$
 select coalesce(vaw410_private.has_menu('core') and (public.is_admin() or p_owner=vaw410_private.me() or (p_type is distinct from 'personal' and (vaw410_private.facilitates('core',p_dep) or (not exists(select 1 from vaw410_private.access a where a.member_id=vaw410_private.me() and 'core'=any(a.facilitator_modules) and not a.all_departments) and public.my_department()=p_dep)))),false)
$$;
create function vaw410_private.rock_guard() returns trigger language plpgsql security definer set search_path='' as $$
declare q date;
begin
 if new.kind<>'rock' then return new;end if;
 q:=vaw410_private.rock_quarter(new);
 if tg_op='UPDATE' and exists(select 1 from vaw410_private.quarter_closed c where c.quarter_start=vaw410_private.rock_quarter(old)) then raise exception 'Quarter closed; historical Rocks are locked';end if;
 if exists(select 1 from vaw410_private.quarter_closed c where c.quarter_start=q) then raise exception 'Quarter closed';end if;
 if tg_op='INSERT' or new.rock_start is distinct from old.rock_start or new.rock_weeks is distinct from old.rock_weeks then
  if new.rock_start is not null then new.due_date:=least(new.due_date,vaw410_private.qend(new.rock_start));end if;
 end if;
 return new;
end$$;
create trigger zz_vaw410_quarter_guard before insert or update on public.work_items for each row execute function vaw410_private.rock_guard();
create function vaw410_private.rocks(p_quarter date) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare q date:=vaw410_private.qstart(p_quarter); closed boolean;
begin
 if not vaw410_private.has_menu('core') then raise exception 'Core Team access required';end if;
 if p_quarter is null then raise exception 'Quarter required';end if;
 select exists(select 1 from vaw410_private.quarter_closed c where c.quarter_start=q) into closed;
 if closed then
 return jsonb_build_object('closed',true,'rows',coalesce((select jsonb_agg(r.original||jsonb_build_object('outcome',r.outcome,'carry_target',c.target_id,'carry_quarter',c.target_quarter,'carried_from',prev.source_id) order by r.owner_name,r.title) from vaw410_private.rock_results r left join vaw410_private.carry c on c.source_id=r.rock_id left join vaw410_private.carry prev on prev.target_id=r.rock_id where r.quarter_start=q and vaw410_private.rock_visible(r.owner_id,r.department_id,r.category)),'[]'));
 end if;
 return jsonb_build_object('closed',false,'rows',coalesce((select jsonb_agg(to_jsonb(r)||jsonb_build_object('outcome',case when r.status='done' and r.completed_at is not null and (r.completed_at at time zone 'Asia/Kolkata')::date<=vaw410_private.qend(q) then 'done' when vaw410_private.today()>vaw410_private.qend(q) then 'not_done' else 'open' end,'carry_target',c.target_id,'carry_quarter',c.target_quarter,'carried_from',prev.source_id) order by r.owner_name,r.title) from public.work_items r left join vaw410_private.carry c on c.source_id=r.id left join vaw410_private.carry prev on prev.target_id=r.id where r.kind='rock' and r.deleted_at is null and vaw410_private.rock_quarter(r)=q and vaw410_private.rock_visible(r.rock_owner_id,r.department_id,r.rock_type)),'[]'));
end$$;
create function vaw410_private.close_quarter(p_quarter date) returns void language plpgsql security definer set search_path='' as $$
declare q date:=vaw410_private.qstart(p_quarter);
begin
 if not public.is_admin() then raise exception 'CEO/Admin only';end if;
 if q is null or vaw410_private.today()<=vaw410_private.qend(q) then raise exception 'Quarter must end before it can be closed';end if;
 lock table public.work_items in share row exclusive mode;
 insert into vaw410_private.quarter_closed(quarter_start,closed_by) values(q,vaw410_private.me());
 insert into vaw410_private.rock_results(quarter_start,rock_id,owner_id,department_id,category,title,owner_name,outcome,original)
 select q,r.id,r.rock_owner_id,r.department_id,r.rock_type,r.title,r.owner_name,case when r.status='done' and r.completed_at is not null and (r.completed_at at time zone 'Asia/Kolkata')::date<=vaw410_private.qend(q) then 'done' else 'not_done' end,to_jsonb(r)
 from public.work_items r where r.kind='rock' and r.deleted_at is null and vaw410_private.rock_quarter(r)=q;
end$$;
create function vaw410_private.carry_rock(p_id uuid) returns uuid language plpgsql security definer set search_path='' as $$
declare r vaw410_private.rock_results%rowtype; q date; st date; w integer; new_id uuid; plan jsonb; plan_old jsonb; owner_name text;
begin
 if not public.is_admin() then raise exception 'CEO/Admin only';end if;
 select * into r from vaw410_private.rock_results where rock_id=p_id and outcome='not_done' for update;
 if not found or r.owner_id is null or r.category is null then raise exception 'Only an assigned incomplete Rock from a closed quarter can be carried forward';end if;
 if exists(select 1 from vaw410_private.carry where source_id=p_id) then raise exception 'Already carried forward';end if;
 q:=(r.quarter_start+interval '3 months')::date;
 if exists(select 1 from vaw410_private.quarter_closed where quarter_start=q) or vaw410_private.today()>vaw410_private.qend(q) then raise exception 'Following quarter is already past/closed; create a new current-quarter Rock if required';end if;
 st:=greatest(q,vaw410_private.today());w:=least(13,ceil((vaw410_private.qend(q)-st+1)/7.0)::integer);
 plan_old:=r.original->'rock_plan';
 select coalesce(jsonb_agg(jsonb_build_object('week',i,'action',coalesce(nullif((plan_old->(i-1)->>'action'),''),'Review progress and complete a measurable milestone'),'done',false,'update','') order by i),'[]') into plan from generate_series(1,w) i;
 select display_name into owner_name from public.team_members where id=r.owner_id and active;
 if owner_name is null then raise exception 'Owner inactive';end if;
 insert into public.work_items(kind,department_id,title,owner_name,rock_owner_id,rock_type,rock_start,rock_weeks,rock_plan,due_date,status,notes)
 values('rock',r.department_id,r.title,owner_name,r.owner_id,r.category,st,w,plan,vaw410_private.qend(q),'ontrack',coalesce(r.original->>'notes','')) returning id into new_id;
 insert into vaw410_private.carry(source_id,source_quarter,target_id,target_quarter,carried_by) values(p_id,r.quarter_start,new_id,q,vaw410_private.me());
 return new_id;
end$$;
create function vaw410_private.save_rock(p_id uuid,p_quarter date,p_owner uuid,p_dep uuid,p_title text,p_type text,p_start date,p_weeks integer,p_plan jsonb,p_notes text,p_status text,p_result text,p_expected timestamptz,p_replaces uuid) returns uuid language plpgsql security definer set search_path='' as $$
declare q date:=vaw410_private.qstart(p_quarter); oid uuid; oldr public.work_items%rowtype;
begin
 if not vaw410_private.has_menu('core') or not(public.is_admin() or p_owner=vaw410_private.me()) then raise exception 'Only CEO or Rock owner may save';end if;
 if p_start is null or q is null or vaw410_private.qstart(p_start)<>q or p_weeks not between 1 and 13 or p_start+((p_weeks-1)*7)>vaw410_private.qend(q) then raise exception 'Weekly actions must fit the selected quarter';end if;
 if p_id is null then
 if vaw410_private.today()>vaw410_private.qend(q) then raise exception 'Cannot create a new Rock for an ended quarter';end if;
 insert into public.work_items(kind,department_id,title,owner_name,rock_owner_id,rock_type,rock_start,rock_weeks,rock_plan,due_date,status,notes,completion_result,replaces_rock_id)
 values('rock',p_dep,p_title,'Owner',p_owner,p_type,p_start,p_weeks,p_plan,vaw410_private.qend(q),p_status,coalesce(p_notes,''),p_result,p_replaces) returning id into oid;
 else
 select * into oldr from public.work_items where id=p_id and kind='rock' and deleted_at is null for update;
 if oldr.id is null or not(public.is_admin() or oldr.rock_owner_id=vaw410_private.me()) or oldr.updated_at is distinct from p_expected or vaw410_private.rock_quarter(oldr)<>q then raise exception 'Rock unavailable, quarter locked, or changed; refresh';end if;
 update public.work_items set department_id=p_dep,title=p_title,rock_owner_id=p_owner,rock_type=p_type,rock_start=p_start,rock_weeks=p_weeks,rock_plan=p_plan,status=p_status,notes=coalesce(p_notes,''),completion_result=p_result where id=p_id returning id into oid;
 end if;
 return oid;
end$$;

-- Scoped workspace reads. No global legacy facilitator role is implied.
create function vaw410_private.scoped_people(p_menu text) returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 if p_menu not in ('core','level10','org') or not vaw410_private.has_menu(p_menu) then raise exception 'Module access required';end if;
 return coalesce((select jsonb_agg(jsonb_build_object('id',t.id,'name',t.display_name,'department_id',t.department_id,'department',coalesce(d.name,'Leadership'),'designation',coalesce(p.designation,''),'manager_id',p.manager_id,'core_access',t.core_access,'active',t.active) order by t.display_name) from public.team_members t left join public.departments d on d.id=t.department_id left join public.vaw3_people p on p.member_id=t.id where t.active and (public.is_admin() or t.id=vaw410_private.me() or vaw410_private.facilitates(p_menu,t.department_id) or (p_menu='org' and not exists(select 1 from vaw410_private.access a where a.member_id=vaw410_private.me() and cardinality(a.facilitator_modules)>0)) or (p_menu='core' and t.department_id=public.my_department()))),'[]');
end$$;
create function vaw410_private.meeting_allowed(p_mid uuid,p_manage boolean) returns boolean language sql stable security definer set search_path='' as $$
 select vaw410_private.has_menu('level10') and exists(select 1 from public.meetings m where m.id=p_mid and m.deleted_at is null and (public.is_admin() or (m.v3_scoped and cardinality(m.v3_department_ids)>0 and not exists(select 1 from unnest(m.v3_department_ids) d where not vaw410_private.facilitates('level10',d))) or (not p_manage and exists(select 1 from public.meeting_attendance a where a.meeting_id=m.id and a.member_id=vaw410_private.me()))))
$$;
create function vaw410_private.scoped_meetings() returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 if not vaw410_private.has_menu('level10') then raise exception 'Level 10 access required';end if;
 return coalesce((select jsonb_agg(jsonb_build_object('id',m.id,'title',m.title,'series',m.v3_series,'planned_at',m.planned_at,'status',m.status,'departments',m.v3_department_ids,'facilitator',m.facilitator,'can_manage',vaw410_private.meeting_allowed(m.id,true),'roster',coalesce((select jsonb_agg(jsonb_build_object('member_id',a.member_id,'name',a.member_name,'department_id',a.department_id,'status',a.status) order by a.member_name) from public.meeting_attendance a where a.meeting_id=m.id and (vaw410_private.meeting_allowed(m.id,true) or a.member_id=vaw410_private.me())),'[]')) order by m.planned_at desc) from public.meetings m where vaw410_private.meeting_allowed(m.id,false)),'[]');
end$$;
create function vaw410_private.scoped_schedule(p_title text,p_at timestamptz,p_dept uuid,p_members uuid[]) returns uuid language plpgsql security definer set search_path='' as $$
declare mid uuid; selected uuid[]; fac text;
begin
 if not vaw410_private.has_menu('level10') or not vaw410_private.facilitates('level10',p_dept) or p_dept is null or not exists(select 1 from public.departments where id=p_dept) then raise exception 'Department not permitted';end if;
 if p_at is null or p_at<=now() or length(trim(coalesce(p_title,''))) not between 1 and 250 then raise exception 'Future date/time and meeting title required';end if;
 select array_agg(distinct x) into selected from unnest(coalesce(p_members,'{}')||array[vaw410_private.me()]) x;
 if exists(select 1 from unnest(selected) x where x<>vaw410_private.me() and not exists(select 1 from public.team_members t where t.id=x and t.active and t.department_id=p_dept and coalesce((select 'level10'=any(a.modules) from vaw410_private.access a where a.member_id=t.id),t.core_access))) then raise exception 'Invite only active Level 10 members in the permitted department';end if;
 select display_name into fac from public.team_members where id=vaw410_private.me();
 perform public.vaw3_check_conflict(null,p_at,90,selected);
 insert into public.meetings(title,planned_at,facilitator,durations,v3_scoped,v3_department_ids,v3_series,v3_facilitator_id) values(trim(p_title),p_at,fac,'[5,5,5,5,5,60,5]',true,array[p_dept],trim(p_title),vaw410_private.me()) returning id into mid;
 insert into public.meeting_attendance(meeting_id,member_id,member_name,department_id) select mid,id,display_name,department_id from public.team_members where id=any(selected);
 insert into public.scorecards(meeting_id,department_id,template_id,name,unit,target,direction,owner_member_id) select mid,department_id,id,name,unit,target,direction,owner_member_id from public.kpi_templates where active and department_id=p_dept and (owner_member_id is null or owner_member_id=any(selected));
 insert into public.report_updates(meeting_id,department_id) values(mid,p_dept);
 perform public.vaw3_event('meeting',mid,'Scoped facilitator scheduled meeting',jsonb_build_object('department',p_dept));return mid;
end$$;
create function vaw410_private.scoped_attendance(p_mid uuid,p_member uuid,p_status text) returns void language plpgsql security definer set search_path='' as $$
declare prior text; m public.meetings%rowtype; aid uuid;
begin
 if not vaw410_private.meeting_allowed(p_mid,true) or p_status is null or p_status not in ('present','absent','excused','pending') then raise exception 'Meeting or attendance status not permitted';end if;
 select * into m from public.meetings where id=p_mid and deleted_at is null for share;
 if not found or m.status<>'open' or now()<m.planned_at-interval '24 hours' then raise exception 'Attendance opens 24 hours before an open meeting';end if;
 select a.status,t.auth_id into prior,aid from public.meeting_attendance a join public.team_members t on t.id=a.member_id where a.meeting_id=p_mid and a.member_id=p_member for update of a;
 if not found then raise exception 'Member not on roster';end if;
 if p_status<>'present' and exists(select 1 from public.ratings r where r.meeting_id=p_mid and r.member_auth_id=aid) then raise exception 'Attendee already rated the meeting';end if;
 update public.meeting_attendance set status=p_status,marked_at=now(),marked_by=auth.uid() where meeting_id=p_mid and member_id=p_member;
 perform public.vaw3_event('attendance',p_mid,'Scoped facilitator attendance',jsonb_build_object('member_id',p_member,'previous',prior,'status',p_status,'reason','Scoped facilitator live attendance','early',now()<m.planned_at));
end$$;
-- Only authenticated API wrappers. Private functions validate actor and domain themselves.
revoke all on all functions in schema vaw410_private from public,anon,authenticated;
create function public.vaw410_access_list() returns jsonb language sql set search_path='' as $$select vaw410_private.access_list()$$;
revoke all on function public.vaw410_access_list() from public,anon,authenticated; grant execute on function public.vaw410_access_list() to authenticated; grant execute on function vaw410_private.access_list() to authenticated;
create function public.vaw410_save_member(p_id uuid,p_name text,p_email text,p_department uuid,p_active boolean,p_modules text[],p_facilitator text[],p_all boolean,p_departments uuid[]) returns uuid language sql set search_path='' as $$select vaw410_private.save_member(p_id,p_name,p_email,p_department,p_active,p_modules,p_facilitator,p_all,p_departments)$$;
revoke all on function public.vaw410_save_member(uuid,text,text,uuid,boolean,text[],text[],boolean,uuid[]) from public,anon,authenticated; grant execute on function public.vaw410_save_member(uuid,text,text,uuid,boolean,text[],text[],boolean,uuid[]) to authenticated; grant execute on function vaw410_private.save_member(uuid,text,text,uuid,boolean,text[],text[],boolean,uuid[]) to authenticated;
create function public.vaw410_diary_people() returns jsonb language sql set search_path='' as $$select vaw410_private.diary_people()$$;
revoke all on function public.vaw410_diary_people() from public,anon,authenticated; grant execute on function public.vaw410_diary_people() to authenticated; grant execute on function vaw410_private.diary_people() to authenticated;
create function public.vaw410_diary_create(p_owner uuid,p_title text,p_instructions text,p_start date,p_end date,p_time time,p_unit text,p_step integer,p_weekdays integer[],p_remarks boolean) returns uuid language sql set search_path='' as $$select vaw410_private.diary_create(p_owner,p_title,p_instructions,p_start,p_end,p_time,p_unit,p_step,p_weekdays,p_remarks)$$;
revoke all on function public.vaw410_diary_create(uuid,text,text,date,date,time,text,integer,integer[],boolean) from public,anon,authenticated; grant execute on function public.vaw410_diary_create(uuid,text,text,date,date,time,text,integer,integer[],boolean) to authenticated; grant execute on function vaw410_private.diary_create(uuid,text,text,date,date,time,text,integer,integer[],boolean) to authenticated;
create function public.vaw410_diary_rows(p_from date,p_to date) returns jsonb language sql set search_path='' as $$select vaw410_private.diary_rows(p_from,p_to)$$;
revoke all on function public.vaw410_diary_rows(date,date) from public,anon,authenticated; grant execute on function public.vaw410_diary_rows(date,date) to authenticated; grant execute on function vaw410_private.diary_rows(date,date) to authenticated;
create function public.vaw410_diary_definitions() returns jsonb language sql set search_path='' as $$select vaw410_private.diary_definitions()$$;
revoke all on function public.vaw410_diary_definitions() from public,anon,authenticated; grant execute on function public.vaw410_diary_definitions() to authenticated; grant execute on function vaw410_private.diary_definitions() to authenticated;
create function public.vaw410_diary_complete(p_id uuid,p_date date,p_remarks text) returns void language sql set search_path='' as $$select vaw410_private.diary_complete(p_id,p_date,p_remarks)$$;
revoke all on function public.vaw410_diary_complete(uuid,date,text) from public,anon,authenticated; grant execute on function public.vaw410_diary_complete(uuid,date,text) to authenticated; grant execute on function vaw410_private.diary_complete(uuid,date,text) to authenticated;
create function public.vaw410_diary_end(p_id uuid,p_end date,p_stop boolean) returns void language sql set search_path='' as $$select vaw410_private.diary_end(p_id,p_end,p_stop)$$;
revoke all on function public.vaw410_diary_end(uuid,date,boolean) from public,anon,authenticated; grant execute on function public.vaw410_diary_end(uuid,date,boolean) to authenticated; grant execute on function vaw410_private.diary_end(uuid,date,boolean) to authenticated;
create function public.vaw410_rocks(p_quarter date) returns jsonb language sql set search_path='' as $$select vaw410_private.rocks(p_quarter)$$;
revoke all on function public.vaw410_rocks(date) from public,anon,authenticated; grant execute on function public.vaw410_rocks(date) to authenticated; grant execute on function vaw410_private.rocks(date) to authenticated;
create function public.vaw410_close_quarter(p_quarter date) returns void language sql set search_path='' as $$select vaw410_private.close_quarter(p_quarter)$$;
revoke all on function public.vaw410_close_quarter(date) from public,anon,authenticated; grant execute on function public.vaw410_close_quarter(date) to authenticated; grant execute on function vaw410_private.close_quarter(date) to authenticated;
create function public.vaw410_carry_rock(p_id uuid) returns uuid language sql set search_path='' as $$select vaw410_private.carry_rock(p_id)$$;
revoke all on function public.vaw410_carry_rock(uuid) from public,anon,authenticated; grant execute on function public.vaw410_carry_rock(uuid) to authenticated; grant execute on function vaw410_private.carry_rock(uuid) to authenticated;
create function public.vaw410_save_rock(p_id uuid,p_quarter date,p_owner uuid,p_dep uuid,p_title text,p_type text,p_start date,p_weeks integer,p_plan jsonb,p_notes text,p_status text,p_result text,p_expected timestamptz,p_replaces uuid) returns uuid language sql set search_path='' as $$select vaw410_private.save_rock(p_id,p_quarter,p_owner,p_dep,p_title,p_type,p_start,p_weeks,p_plan,p_notes,p_status,p_result,p_expected,p_replaces)$$;
revoke all on function public.vaw410_save_rock(uuid,date,uuid,uuid,text,text,date,integer,jsonb,text,text,text,timestamptz,uuid) from public,anon,authenticated; grant execute on function public.vaw410_save_rock(uuid,date,uuid,uuid,text,text,date,integer,jsonb,text,text,text,timestamptz,uuid) to authenticated; grant execute on function vaw410_private.save_rock(uuid,date,uuid,uuid,text,text,date,integer,jsonb,text,text,text,timestamptz,uuid) to authenticated;
create function public.vaw410_scoped_people(p_menu text) returns jsonb language sql set search_path='' as $$select vaw410_private.scoped_people(p_menu)$$;
revoke all on function public.vaw410_scoped_people(text) from public,anon,authenticated; grant execute on function public.vaw410_scoped_people(text) to authenticated; grant execute on function vaw410_private.scoped_people(text) to authenticated;
create function public.vaw410_scoped_meetings() returns jsonb language sql set search_path='' as $$select vaw410_private.scoped_meetings()$$;
revoke all on function public.vaw410_scoped_meetings() from public,anon,authenticated; grant execute on function public.vaw410_scoped_meetings() to authenticated; grant execute on function vaw410_private.scoped_meetings() to authenticated;
create function public.vaw410_scoped_schedule(p_title text,p_at timestamptz,p_dept uuid,p_members uuid[]) returns uuid language sql set search_path='' as $$select vaw410_private.scoped_schedule(p_title,p_at,p_dept,p_members)$$;
revoke all on function public.vaw410_scoped_schedule(text,timestamptz,uuid,uuid[]) from public,anon,authenticated; grant execute on function public.vaw410_scoped_schedule(text,timestamptz,uuid,uuid[]) to authenticated; grant execute on function vaw410_private.scoped_schedule(text,timestamptz,uuid,uuid[]) to authenticated;
create function public.vaw410_scoped_attendance(p_mid uuid,p_member uuid,p_status text) returns void language sql set search_path='' as $$select vaw410_private.scoped_attendance(p_mid,p_member,p_status)$$;
revoke all on function public.vaw410_scoped_attendance(uuid,uuid,text) from public,anon,authenticated; grant execute on function public.vaw410_scoped_attendance(uuid,uuid,text) to authenticated; grant execute on function vaw410_private.scoped_attendance(uuid,uuid,text) to authenticated;

-- V4.1.0 final testing: preserve unconfigured member behavior; constrain configured department facilitators.

create function vaw410_private.person_in_scope(p_member uuid) returns boolean language sql stable security definer set search_path='' as $$
 select coalesce(public.is_active_member() and (public.is_admin() or p_member=vaw410_private.me() or not exists (select 1 from vaw410_private.access a where a.member_id=vaw410_private.me() and cardinality(a.facilitator_modules)>0 and not a.all_departments) or exists(select 1 from vaw410_private.access a join public.team_members t on t.id=p_member and t.department_id=any(a.department_ids) where a.member_id=vaw410_private.me())),false)
$$;
revoke all on function vaw410_private.person_in_scope(uuid) from public,anon,authenticated;
grant execute on function vaw410_private.person_in_scope(uuid) to authenticated;
grant execute on function vaw410_private.has_menu(text) to authenticated;
CREATE OR REPLACE FUNCTION public.vaw3_directory()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare me uuid:=public.vaw2_member_id(); result jsonb;
begin
 if not public.is_active_member() then raise exception 'Active employee required'; end if;
 select coalesce(jsonb_agg(jsonb_build_object('id',t.id,'name',t.display_name,'department_id',t.department_id,'department',coalesce(d.name,'Leadership'),
 'role',t.role,'core_access',t.core_access,'active',t.active,'manager_id',p.manager_id,'designation',coalesce(p.designation,''),'photo',p.photo,
 'email',case when public.is_admin() or t.id=me or public.vaw3_direct_manager(t.id,me) or public.vaw3_direct_manager(me,t.id) then t.email else null end,
 'mobile',case when public.is_admin() or t.id=me or public.vaw3_direct_manager(t.id,me) or public.vaw3_direct_manager(me,t.id) then p.work_mobile else null end)
 order by t.display_name),'[]') into result
 from public.team_members t left join public.vaw3_people p on p.member_id=t.id left join public.departments d on d.id=t.department_id
 where (t.active or public.is_admin()) and vaw410_private.person_in_scope(t.id);
 return result;
end; $function$;
CREATE OR REPLACE FUNCTION public.vaw3_task_access(p_owner uuid, p_assigner uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
 select public.is_active_member() and vaw410_private.has_menu('tasks') and vaw410_private.person_in_scope(p_owner) and (public.is_admin() or public.vaw2_member_id() in (p_owner,p_assigner) or public.vaw3_direct_manager(p_owner,public.vaw2_member_id()))
$function$;
CREATE OR REPLACE FUNCTION public.vaw3_can_assign(p_owner uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
 select public.is_active_member() and vaw410_private.has_menu('tasks') and vaw410_private.person_in_scope(p_owner) and exists(select 1 from public.team_members where id=p_owner and active)
$function$;
create policy vaw410_tasks_menu_and_scope on public.vaw3_tasks as restrictive for select to authenticated using (vaw410_private.has_menu('tasks') and vaw410_private.person_in_scope(owner_id));

CREATE OR REPLACE FUNCTION public.vaw3_task_history(p_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
begin
 if not exists(select 1 from public.vaw3_tasks where id=p_id and vaw410_private.has_menu('tasks') and vaw410_private.person_in_scope(owner_id) and (deleted_at is null or public.is_admin()) and (public.vaw3_task_access(owner_id,assigner_id) or (public.is_active_member() and public.vaw2_member_id()=any(informed_ids)))) then raise exception 'Task access denied'; end if;
 return coalesce((select jsonb_agg(jsonb_build_object('action',e.action,'details',e.details,'actor',coalesce(t.display_name,'System'),'at',e.created_at) order by e.created_at desc)
 from public.vaw3_events e left join public.team_members t on t.id=e.actor_id where e.entity_type='task' and e.entity_id=p_id),'[]');
end; $function$;

-- V4.1.0 delegated meeting operations. Scoped actions use a meeting-specific authorization decision.
create function vaw410_private.can_manage_meeting(p_mid uuid) returns boolean language sql stable security definer set search_path='' as $$
 select coalesce(vaw410_private.has_menu('level10') and exists(select 1 from public.meetings where id=p_mid and deleted_at is null) and (public.vaw21_can_conduct() or vaw410_private.meeting_allowed(p_mid,true)),false)
$$;
revoke all on function vaw410_private.can_manage_meeting(uuid) from public,anon,authenticated;
create function vaw410_private.member_level10(p_member uuid) returns boolean language sql stable security definer set search_path='' as $$
 select coalesce((select t.active and (t.role='admin' or coalesce('level10'=any(a.modules),t.core_access)) from public.team_members t left join vaw410_private.access a on a.member_id=t.id where t.id=p_member),false)
$$;
revoke all on function vaw410_private.member_level10(uuid) from public,anon,authenticated;
CREATE OR REPLACE FUNCTION public.vaw21_visible_meeting(m uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
 select vaw410_private.meeting_allowed(m,false) or (public.vaw3_core() and exists(select 1 from public.meetings x where x.id=m and x.deleted_at is null and
 (public.vaw21_can_conduct() or (not x.v3_scoped and x.status='closed') or exists(select 1 from public.meeting_attendance a where a.meeting_id=x.id and a.member_id=public.vaw2_member_id()))))
$function$;

CREATE OR REPLACE FUNCTION public.vaw310_allowed(p_mid uuid, p_member uuid, p_write boolean DEFAULT false)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
 select public.vaw21_visible_meeting(p_mid)
 and (vaw410_private.can_manage_meeting(p_mid) or p_member=public.vaw2_member_id())
 and exists(select 1 from public.meeting_attendance a join public.meetings m on m.id=a.meeting_id
 where a.meeting_id=p_mid and a.member_id=p_member and m.deleted_at is null
 and (not p_write or (m.status<>'cancelled' and now()>=m.planned_at-interval '36 hours' and
     ((m.status='open' and m.closed_at is null) or vaw410_private.can_manage_meeting(p_mid) or
     (m.planned_at at time zone 'Asia/Kolkata')::date=public.vaw2_today()))))
$function$;

CREATE OR REPLACE FUNCTION public.vaw310_people(p_mid uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
begin
 if not public.vaw21_visible_meeting(p_mid) then raise exception 'Meeting preparation access denied'; end if;
 return coalesce((select jsonb_agg(jsonb_build_object('id',a.member_id,'name',a.member_name,'department',coalesce(d.name,'CEO / Administration'),'attendance',a.status,'saved',case when p.recorded_by is not null then p.updated_at else null end) order by a.member_name)
 from public.meeting_attendance a left join public.departments d on d.id=a.department_id left join public.vaw310_preparation p on p.meeting_id=a.meeting_id and p.member_id=a.member_id
 where a.meeting_id=p_mid and (vaw410_private.can_manage_meeting(p_mid) or a.member_id=public.vaw2_member_id())),'[]'::jsonb);
end $function$;

CREATE OR REPLACE FUNCTION public.vaw310_save(p_mid uuid, p_member uuid, p_expected timestamp with time zone, p_personal text, p_professional text, p_headlines jsonb, p_scores jsonb, p_rocks jsonb, p_todos jsonb, p_reason text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare m public.meetings%rowtype; oldp public.vaw310_preparation%rowtype; sc public.scorecards%rowtype; w public.work_items%rowtype;
 actor uuid:=public.vaw2_member_id(); source jsonb; review_kind text; entry jsonb; base jsonb; merged jsonb; rock_out jsonb; todo_out jsonb; st text; evidence text; dept uuid; affected uuid[]:='{}'; v jsonb; work_stamp timestamptz;
begin
 if not public.vaw310_allowed(p_mid,p_member,true) then raise exception 'Preparation opens 36 hours before the meeting; access or entry period denied'; end if;
 select * into m from public.meetings where id=p_mid and deleted_at is null for update;
 if not found or not public.vaw310_allowed(p_mid,p_member,true) then raise exception 'Meeting unavailable'; end if;
 if (actor<>p_member or (m.status='closed' or m.closed_at is not null)) and vaw410_private.can_manage_meeting(p_mid) and length(trim(coalesce(p_reason,'')))=0 then raise exception 'Enter reason/source for delegated or late entry'; end if;
 if length(coalesce(p_reason,''))>1000 or length(coalesce(p_personal,''))>500 or length(coalesce(p_professional,''))>500 then raise exception 'Text too long'; end if;
 if jsonb_typeof(p_headlines) is distinct from 'array' or jsonb_array_length(p_headlines)<>3 then raise exception 'Exactly three headline slots required'; end if;
 for v in select value from jsonb_array_elements(p_headlines) loop
  if jsonb_typeof(v)<>'string' or length(v#>>'{}')>300 then raise exception 'Headline must be text, 300 characters maximum'; end if;
 end loop;
 select * into oldp from public.vaw310_preparation where meeting_id=p_mid and member_id=p_member for update;
 if oldp.updated_at is distinct from p_expected then raise exception 'Preparation changed; reload before saving'; end if;
 if jsonb_typeof(p_scores) is distinct from 'array' or jsonb_array_length(p_scores)>200 then raise exception 'Invalid score list'; end if;
 if jsonb_array_length(p_scores)<>(select count(distinct value->>'id') from jsonb_array_elements(p_scores)) then raise exception 'Duplicate score row'; end if;
 for entry in select value from jsonb_array_elements(p_scores) order by value->>'id' loop
  select * into sc from public.scorecards where id=(entry->>'id')::uuid and meeting_id=p_mid and owner_member_id=p_member for update;
  if not found or sc.updated_at is distinct from (entry->>'updated_at')::timestamptz then raise exception 'Scorecard changed or not assigned to this attendee; reload'; end if;
  if length(coalesce(entry->>'notes',''))>8000 then raise exception 'KPI note too long'; end if;
  if sc.actual is distinct from nullif(entry->>'actual','')::numeric then
    update public.scorecards set actual=nullif(entry->>'actual','')::numeric,updated_at=clock_timestamp(),updated_by=auth.uid() where id=sc.id;
    affected:=array_append(affected,sc.department_id);
    perform public.vaw21_log('Scorecard',sc.id,p_mid,'Preparation score recorded',jsonb_build_object('old',sc.actual,'new',nullif(entry->>'actual','')::numeric,'reason',p_reason),p_member);
  end if;
 end loop;
 for dept in select distinct x from unnest(affected) x order by x loop
  update public.report_updates r set submitted=exists(select 1 from public.scorecards s where s.meeting_id=p_mid and s.department_id=dept)
   and not exists(select 1 from public.scorecards s where s.meeting_id=p_mid and s.department_id=dept and (s.owner_member_id is null or s.actual is null or s.target is null)),updated_by=auth.uid(),updated_at=clock_timestamp()
   where r.meeting_id=p_mid and r.department_id=dept;
 end loop;
 foreach review_kind in array array['rock','todo'] loop
  source:=public.vaw310_work(p_mid,p_member,review_kind);
  merged:='[]';
  v:=case when review_kind='rock' then p_rocks else p_todos end;
  if jsonb_typeof(v) is distinct from 'array' or jsonb_array_length(v)>500 then raise exception 'Invalid review list'; end if;
  if jsonb_array_length(v)<>(select count(distinct value->>'id') from jsonb_array_elements(v)) or jsonb_array_length(v)<>jsonb_array_length(source) then raise exception 'Work list changed; reload'; end if;
  for base in select value from jsonb_array_elements(source) loop
   select value into entry from jsonb_array_elements(v) where value->>'id'=base->>'id';
   if not found then raise exception 'Review item changed; reload'; end if;
   st:=coalesce(entry->>'status',''); evidence:=coalesce(entry->>'evidence','');
   if length(evidence)>500 or (review_kind='rock' and st not in ('','ontrack','risk','done')) or (review_kind='todo' and st not in ('','done','carry')) then raise exception 'Invalid review status or evidence'; end if;
   if review_kind='rock' and st='done' and base->>'live_status'<>'done' and base->>'status'<>'done' then raise exception 'Complete Rocks with achieved result in 90-day Rocks'; end if;
   -- Apply explicit review changes to active work while the meeting is open.
   -- For closed meetings retain the entered weekly record; sync only when no later meeting has started and the live row is unchanged from the recorded snapshot.
   if st<>'' and st is distinct from base->>'status' and ((m.status='open' and m.closed_at is null) or not exists(select 1 from public.meetings q join public.meeting_attendance a on a.meeting_id=q.id where a.member_id=p_member and q.deleted_at is null and q.planned_at>m.planned_at and q.planned_at<=now())) then
    select * into w from public.work_items where id=(base->>'id')::uuid and deleted_at is null and (case when review_kind='rock' then rock_owner_id else assigned_member_id end)=p_member and work_items.kind=review_kind for update;
    if (m.status='open' and m.closed_at is null) and (not found or w.updated_at is distinct from (entry->>'updated_at')::timestamptz) then raise exception 'Work item changed; reload'; end if;
    if found and ((m.status='open' and m.closed_at is null) or w.updated_at is not distinct from (base->>'updated_at')::timestamptz) then
    if review_kind='rock' and st in ('ontrack','risk') and w.status<>'done' and w.status<>st then
     update public.work_items set status=st where id=w.id;
    elsif review_kind='todo' and w.status is distinct from (case when st='done' then 'done' else 'open' end) then
     update public.work_items set status=case when st='done' then 'done' else 'open' end,progress=case when st='done' then 100 else 0 end where id=w.id;
    end if;
    if (m.status='closed' or m.closed_at is not null) then
     select updated_at into work_stamp from public.work_items where id=w.id;
     base:=base||jsonb_build_object('updated_at',work_stamp);
    end if;
    end if;
   end if;
   merged:=merged||jsonb_build_array(base||jsonb_build_object('status',st,'evidence',evidence));
  end loop;
  if review_kind='rock' then rock_out:=merged; else todo_out:=merged; end if;
 end loop;
 insert into public.vaw310_preparation(meeting_id,member_id,personal,professional,headlines,rocks,todos,recorded_by)
 values(p_mid,p_member,trim(coalesce(p_personal,'')),trim(coalesce(p_professional,'')),p_headlines,rock_out,todo_out,auth.uid())
 on conflict(meeting_id,member_id) do update set personal=excluded.personal,professional=excluded.professional,headlines=excluded.headlines,rocks=excluded.rocks,todos=excluded.todos,recorded_by=excluded.recorded_by,updated_at=clock_timestamp();
 perform public.vaw21_log('Meeting preparation',p_member,p_mid,case when actor=p_member then 'Member preparation saved' else 'Delegated preparation saved' end,jsonb_build_object('reason',p_reason,'late',(m.status='closed' or m.closed_at is not null),'previous_version',oldp.updated_at),p_member);
end $function$;

CREATE OR REPLACE FUNCTION public.vaw311_check(p_mid uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
begin
 if not vaw410_private.can_manage_meeting(p_mid) or not public.vaw21_visible_meeting(p_mid) then raise exception 'Meeting management only'; end if;
 return jsonb_build_object(
  'pending_attendance',(select count(*) from public.meeting_attendance where meeting_id=p_mid and status='pending'),
  'missing_actuals',(select count(*) from public.scorecards where meeting_id=p_mid and (actual is null or owner_member_id is null)),
  'missing_ratings',(select count(*) from public.meeting_attendance a join public.team_members t on t.id=a.member_id where a.meeting_id=p_mid and a.status='present' and not exists(select 1 from public.ratings r where r.meeting_id=p_mid and r.member_auth_id=t.auth_id)),
  'missing_preparation',(select count(*) from public.meeting_attendance a where a.meeting_id=p_mid and a.status in ('present','pending') and not exists(select 1 from public.vaw310_preparation p where p.meeting_id=p_mid and p.member_id=a.member_id and p.recorded_by is not null and trim(p.personal)<>'' and trim(p.professional)<>'' and exists(select 1 from jsonb_array_elements_text(p.headlines) h where trim(h)<>''))),
  'missing_reviews',(select count(*) from public.meeting_attendance a
    cross join lateral jsonb_array_elements(public.vaw310_work(p_mid,a.member_id,'rock')||public.vaw310_work(p_mid,a.member_id,'todo')) r
    where a.meeting_id=p_mid and a.status in ('present','pending') and coalesce(r->>'status','')=''),
  'official_number',(select meeting_number from public.vaw310_meeting_numbers where meeting_id=p_mid)
 );
end $function$;

CREATE OR REPLACE FUNCTION public.vaw311_conclude(p_mid uuid, p_summary text, p_next date, p_confirm boolean, p_reason text)
 RETURNS bigint
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare m public.meetings%rowtype; checks jsonb; n bigint; first_close boolean;
begin
 if not vaw410_private.can_manage_meeting(p_mid) then raise exception 'Only CEO/Admin or Meeting Facilitator may conclude'; end if;
 if p_confirm is not true then raise exception 'Confirm that the meeting actually took place and the entries have been reviewed'; end if;
 select * into m from public.meetings where id=p_mid and deleted_at is null for update;
 if not found or m.status<>'open' then raise exception 'Meeting is not open'; end if;
 if m.planned_at>now() then raise exception 'A future meeting cannot be concluded. Cancel it if it will not take place.'; end if;
 if length(coalesce(p_summary,''))>20000 or length(coalesce(p_reason,''))>1000 then raise exception 'Text too long'; end if;
 checks:=public.vaw311_check(p_mid);
 if ((checks->>'pending_attendance')::int+(checks->>'missing_actuals')::int+(checks->>'missing_ratings')::int+(checks->>'missing_preparation')::int+(checks->>'missing_reviews')::int)>0 and trim(coalesce(p_reason,''))='' then
  raise exception 'Some records are incomplete. Enter the remaining details or record an explanation before concluding.';
 end if;
 first_close:=m.closed_at is null and not exists(select 1 from public.vaw310_meeting_numbers where meeting_id=p_mid);
 if first_close then
  insert into public.meeting_snapshots(meeting_id,department_id,items)
  select p_mid,d.id,coalesce((select jsonb_agg(to_jsonb(w) order by w.created_at desc) from public.work_items w
   where w.department_id=d.id and w.deleted_at is null and (w.kind<>'rock' or w.rock_type is distinct from 'personal')
   and (w.origin_meeting_id is null or exists(select 1 from public.meetings o where o.id=w.origin_meeting_id and (not m.v3_scoped or not o.v3_scoped or m.v3_series=o.v3_series)))),'[]'::jsonb)
  from public.departments d where not m.v3_scoped or d.id=any(m.v3_department_ids)
  on conflict(meeting_id,department_id) do nothing;
 end if;
 update public.meetings set status='closed',summary=coalesce(p_summary,''),next_meeting=p_next,closed_at=coalesce(m.closed_at,now()),timer=public.vaw311_pause(m.timer) where id=p_mid;
 select meeting_number into n from public.vaw310_meeting_numbers where meeting_id=p_mid;
 if n is null then raise exception 'Official meeting number not allocated'; end if;
 -- No obsolete invitations or scheduled reminders after conclusion.
 update public.vaw21_outbox set status='skipped',last_error='Meeting concluded',updated_at=now()
 where meeting_id=p_mid and status='queued' and kind in ('invitation','meeting-reminder');
 perform public.vaw21_log('Meeting',p_mid,p_mid,case when first_close then 'Meeting concluded' else 'Meeting reconcluded' end,jsonb_build_object('number',n,'completion_check',checks,'reason',coalesce(p_reason,'')),null);
 return n;
end $function$;

CREATE OR REPLACE FUNCTION public.vaw311_cancel(p_mid uuid, p_reason text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare m public.meetings%rowtype;
begin
 if not vaw410_private.can_manage_meeting(p_mid) then raise exception 'Only CEO/Admin or Meeting Facilitator may cancel'; end if;
 if trim(coalesce(p_reason,''))='' or length(p_reason)>1000 then raise exception 'Enter reason for cancellation (maximum 1000 characters)'; end if;
 select * into m from public.meetings where id=p_mid and deleted_at is null for update;
 if not found or m.status<>'open' or m.closed_at is not null or exists(select 1 from public.vaw310_meeting_numbers where meeting_id=p_mid) then
  raise exception 'Only an unconcluded meeting can be cancelled';
 end if;
 -- Keep every live item and its original identity; open To-Dos, Rocks,
 -- issues and decisions remain active. Preserve selected IDS associations
 -- for history; the issue itself is available to select at the next meeting.
 update public.meetings set status='cancelled',vaw311_cancelled_at=now(),vaw311_cancel_reason=trim(p_reason),vaw311_cancelled_by=auth.uid(),timer=public.vaw311_pause(m.timer) where id=p_mid;
 update public.vaw21_outbox set status='skipped',last_error='Meeting cancelled',updated_at=now()
 where meeting_id=p_mid and status='queued' and kind in ('invitation','meeting-reminder');
 perform public.vaw21_log('Meeting',p_mid,p_mid,'Meeting cancelled (not counted)',jsonb_build_object('reason',p_reason),null);
end $function$;

CREATE OR REPLACE FUNCTION public.vaw311_reopen(p_mid uuid, p_reason text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare m public.meetings%rowtype; n bigint;
begin
 if not vaw410_private.can_manage_meeting(p_mid) then raise exception 'Only CEO/Admin or Meeting Facilitator may reopen'; end if;
 if trim(coalesce(p_reason,''))='' or length(p_reason)>1000 then raise exception 'Enter correction reason (maximum 1000 characters)'; end if;
 select * into m from public.meetings where id=p_mid and deleted_at is null for update;
 if not found or m.status<>'closed' then raise exception 'Select a concluded meeting'; end if;
 select meeting_number into n from public.vaw310_meeting_numbers where meeting_id=p_mid;
 if n is null then raise exception 'This legacy record has no official meeting number'; end if;
 -- Keep original closed_at and official number, so only one conclusion
 -- counts. Historic work snapshots remain frozen during corrections.
 update public.meetings set status='open',closed_at=coalesce(m.closed_at,m.planned_at),timer=public.vaw311_pause(m.timer) where id=p_mid;
 perform public.vaw21_log('Meeting',p_mid,p_mid,'Reopened for correction',jsonb_build_object('number',n,'reason',p_reason),null);
end $function$;

CREATE OR REPLACE FUNCTION public.vaw21_edit_meeting(p_mid uuid, p_title text, p_at timestamp with time zone, p_facilitator text, p_durations jsonb, p_warnings jsonb, p_summary text, p_next date)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare m public.meetings%rowtype; i integer; d integer; w integer;
begin
 if not vaw410_private.can_manage_meeting(p_mid) then raise exception 'Meeting management only'; end if;
 select * into m from public.meetings where id=p_mid and deleted_at is null for update;
 if not found then raise exception 'Meeting not found'; end if;
 if p_title is null or trim(p_title)='' or length(p_title)>250 or p_at is null then raise exception 'Title and meeting time required'; end if;
 if jsonb_typeof(p_durations) is distinct from 'array' or jsonb_array_length(p_durations)<>7 or jsonb_typeof(p_warnings) is distinct from 'array' or jsonb_array_length(p_warnings)<>7 then raise exception 'Seven durations and warnings required'; end if;
 for i in 0..6 loop
  d=(p_durations->>i)::integer; w=(p_warnings->>i)::integer;
  if d is null or w is null or d not between 1 and 180 or w<0 or w>d then raise exception 'Warning must be between zero and segment duration'; end if;
 end loop;
 if (m.timer is not null or m.status='closed' or exists(select 1 from public.meeting_attendance where meeting_id=m.id and status<>'pending') or exists(select 1 from public.ratings where meeting_id=m.id)) and (p_at is distinct from m.planned_at or p_durations is distinct from m.durations) then raise exception 'Date, time and durations lock once attendance or timer activity begins'; end if;
 update public.meetings set title=trim(p_title),planned_at=p_at,facilitator=coalesce(p_facilitator,''),durations=p_durations,warnings=p_warnings,summary=coalesce(p_summary,''),next_meeting=p_next where id=m.id;
 if p_at is distinct from m.planned_at then update public.vaw21_outbox set status='skipped',last_error='Meeting rescheduled; queue invitations again',updated_at=now() where meeting_id=m.id and status='queued'; end if;
 perform public.vaw21_log('Meeting',m.id,m.id,'Details edited',jsonb_build_object('old_title',m.title,'title',p_title,'old_time',m.planned_at,'time',p_at),null);
end; $function$;

CREATE OR REPLACE FUNCTION public.vaw21_record_rating(p_mid uuid, p_member uuid, p_rating numeric, p_comment text, p_reason text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare a uuid;
begin
 if not vaw410_private.can_manage_meeting(p_mid) then raise exception 'Meeting management only'; end if;
 if p_rating is null or p_rating not between 1 and 10 or trunc(p_rating)<>p_rating then raise exception 'Rating must be a whole number 1–10'; end if;
 if p_reason is null or trim(p_reason)='' then raise exception 'Enter the reason and source of the recorded rating'; end if;
 select auth_id into a from public.team_members where id=p_member;
 if a is null then raise exception 'Attendee has not activated their account'; end if;
 insert into public.ratings(meeting_id,member_auth_id,rating,comment,entry_reason) values(p_mid,a,p_rating,coalesce(p_comment,''),p_reason)
 on conflict(meeting_id,member_auth_id) do update set rating=excluded.rating,comment=excluded.comment,entry_reason=excluded.entry_reason;
end; $function$;

CREATE OR REPLACE FUNCTION public.vaw21_invite(p_mid uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare m public.meetings%rowtype; v integer;
begin
 if not vaw410_private.can_manage_meeting(p_mid) then raise exception 'Meeting management only'; end if;
 select * into m from public.meetings where id=p_mid and status='open' and deleted_at is null and planned_at>now();
 if not found then raise exception 'Choose an upcoming meeting'; end if;
 insert into public.vaw21_outbox(dedup_key,member_id,meeting_id,kind,channel,subject,body)
 select 'invite:'||m.id||':'||extract(epoch from m.planned_at)::text||':'||t.id||':'||c, t.id,m.id,'invitation',c,
 'VAW Level 10 meeting invitation', 'You are invited to '||m.title||E'\n'||to_char(m.planned_at at time zone 'Asia/Kolkata','DD Mon YYYY, HH24:MI')||' IST'||E'\nFacilitator: '||m.facilitator||E'\nOpen https://vaw-staging.example.invalid/ to view and add the meeting to your phone calendar.'
 from public.team_members t join public.meeting_attendance a on a.member_id=t.id and a.meeting_id=m.id cross join unnest(array['email','push']) c where t.active and vaw410_private.member_level10(t.id)
 on conflict(dedup_key) do nothing;
 get diagnostics v=row_count; return v;
end; $function$;

CREATE OR REPLACE FUNCTION public.vaw3_meeting_email_config(p_mid uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare s public.vaw3_meeting_email_settings%rowtype; o public.vaw3_meeting_email_overrides%rowtype; result jsonb;
begin
 if not (case when p_mid is null then public.vaw21_can_conduct() else vaw410_private.can_manage_meeting(p_mid) end) then raise exception 'Meeting management only'; end if;
 select * into s from public.vaw3_meeting_email_settings where id=1;
 result:=jsonb_build_object('default_enabled',s.enabled,'default_offsets',s.offsets_minutes);
 if p_mid is null then return result; end if;
 if not exists(select 1 from public.meetings where id=p_mid and deleted_at is null) then raise exception 'Meeting unavailable'; end if;
 select * into o from public.vaw3_meeting_email_overrides where meeting_id=p_mid;
 if not found then return result||jsonb_build_object('mode','inherit','enabled',s.enabled,'offsets',s.offsets_minutes); end if;
 return result||jsonb_build_object('mode',case when o.enabled then 'custom' else 'disabled' end,'enabled',o.enabled,'offsets',o.offsets_minutes);
end; $function$;

CREATE OR REPLACE FUNCTION public.vaw3_meeting_email_save(p_mid uuid, p_mode text, p_offsets integer[])
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare normalized integer[]; old_offsets integer[];
begin
 if not (case when p_mid is null then public.vaw21_can_conduct() else vaw410_private.can_manage_meeting(p_mid) end) then raise exception 'Meeting management only'; end if;
 if p_mid is null and not public.is_admin() then raise exception 'CEO/Admin only for company defaults'; end if;
 if p_mode is null or p_mode not in ('inherit','custom','disabled') or (p_mid is null and p_mode='inherit') then raise exception 'Invalid reminder mode'; end if;
 if p_mid is not null and not exists(select 1 from public.meetings where id=p_mid and deleted_at is null and status='open' and planned_at>now()) then raise exception 'Choose an upcoming meeting'; end if;
 if p_mode='custom' then
   if coalesce(cardinality(p_offsets),0) not between 1 and 5 or exists(select 1 from unnest(p_offsets) x where x is null or x not between 5 and 20160) then raise exception 'Enter 1–5 lead times between 5 minutes and 14 days'; end if;
   select array_agg(distinct x order by x desc) into normalized from unnest(p_offsets) x;
   if cardinality(normalized)<>cardinality(p_offsets) then raise exception 'Reminder times must be distinct'; end if;
 end if;
 if p_mid is null then
   update public.vaw3_meeting_email_settings set enabled=(p_mode='custom'),offsets_minutes=coalesce(normalized,offsets_minutes),updated_at=now() where id=1;
 elsif p_mode='inherit' then
   delete from public.vaw3_meeting_email_overrides where meeting_id=p_mid;
 else
   select offsets_minutes into old_offsets from public.vaw3_meeting_email_overrides where meeting_id=p_mid;
   insert into public.vaw3_meeting_email_overrides(meeting_id,enabled,offsets_minutes)
   values(p_mid,p_mode='custom',coalesce(normalized,old_offsets,array[1440,60]))
   on conflict(meeting_id) do update set enabled=excluded.enabled,offsets_minutes=excluded.offsets_minutes,updated_at=now();
 end if;
 perform public.vaw3_event(case when p_mid is null then 'settings' else 'meeting' end,p_mid,'Meeting email reminder schedule changed',jsonb_build_object('mode',p_mode,'minutes',normalized));
end; $function$;

CREATE OR REPLACE FUNCTION public.vaw3_push_save_meeting(p_mid uuid, p_mode text, p_offsets integer[])
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare r integer[];
begin
 if not (case when p_mid is null then public.vaw21_can_conduct() else vaw410_private.can_manage_meeting(p_mid) end) or (p_mid is null and not public.is_admin()) then raise exception 'Meeting manager / CEO only'; end if;
 if p_mode is null or p_mode not in ('inherit','custom','disabled') or (p_mid is null and p_mode='inherit') then raise exception 'Invalid schedule mode'; end if;
 if p_mid is not null and not exists(select 1 from public.meetings where id=p_mid and status='open' and deleted_at is null and planned_at>now()) then raise exception 'Select an upcoming meeting'; end if;
 if p_mode='custom' then r:=public.vaw3_push_offsets(p_offsets); end if;
 if p_mid is null then
   update public.vaw3_push_settings set meeting_enabled=(p_mode='custom'),meeting_offsets=coalesce(r,meeting_offsets) where id=1;
 elsif p_mode='inherit' then delete from public.vaw3_push_meeting_overrides where meeting_id=p_mid;
 else
   insert into public.vaw3_push_meeting_overrides(meeting_id,enabled,offsets)
     values(p_mid,p_mode='custom',coalesce(r,(select meeting_offsets from public.vaw3_push_settings where id=1)))
   on conflict(meeting_id) do update set enabled=excluded.enabled,offsets=excluded.offsets;
 end if;
 perform public.vaw3_event(case when p_mid is null then 'settings' else 'meeting' end,p_mid,'Push reminder schedule changed',jsonb_build_object('mode',p_mode,'minutes',r));
end $function$;

CREATE OR REPLACE FUNCTION public.set_meeting_timer(p_meeting_id uuid, p_timer jsonb, p_expected jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
begin
 if not vaw410_private.can_manage_meeting(p_meeting_id) then raise exception 'Meeting management access required'; end if;
 update public.meetings set timer=p_timer where id=p_meeting_id and status='open' and deleted_at is null and timer is not distinct from p_expected;
 if not found then raise exception 'Timer was changed elsewhere or meeting closed. Refresh and retry'; end if;
end; $function$;

CREATE OR REPLACE FUNCTION public.vaw3_attendance(p_mid uuid, p_member uuid, p_status text, p_reason text, p_correction boolean)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare actor uuid:=public.vaw2_member_id(); m public.meetings%rowtype; t public.team_members%rowtype; prior text;
begin
 if actor is null or not public.vaw21_visible_meeting(p_mid) then raise exception 'Meeting attendance access denied'; end if;
 select * into m from public.meetings where id=p_mid and deleted_at is null for share;
 if not found then raise exception 'Meeting not found'; end if;
 if p_status not in ('present','absent','excused','pending') or p_status is null then raise exception 'Invalid attendance status'; end if;
 if p_correction then
  if not vaw410_private.can_manage_meeting(p_mid) or trim(coalesce(p_reason,''))='' or now()<m.planned_at-interval '24 hours' then raise exception 'Authorized correction requires reason during/after attendance window'; end if;
 else
  if actor<>p_member or p_status<>'present' or m.status<>'open' or now()<m.planned_at-interval '24 hours' then raise exception 'Self check-in opens 24 hours before start and closes at conclusion'; end if;
 end if;
 select * into t from public.team_members where id=p_member;
 if not found then raise exception 'Employee not found'; end if;
 select status into prior from public.meeting_attendance where meeting_id=p_mid and member_id=p_member for update;
 if not found then
  if m.v3_scoped or not p_correction then raise exception 'Not on the meeting roster'; end if;
  insert into public.meeting_attendance(meeting_id,member_id,member_name,department_id) values(m.id,t.id,t.display_name,t.department_id);
  prior:='pending';
 end if;
 if not p_correction and prior<>'pending' and prior<>'present' then raise exception 'Attendance already recorded; ask meeting management to correct it'; end if;
 if p_status<>'present' and exists(select 1 from public.ratings where meeting_id=p_mid and member_auth_id=t.auth_id) then raise exception 'Attendee has already rated the meeting'; end if;
 if p_status=prior and not p_correction then return; end if;
 update public.meeting_attendance set status=p_status,marked_at=now(),marked_by=auth.uid() where meeting_id=p_mid and member_id=p_member;
 perform public.vaw3_event('attendance',p_mid,case when p_correction then 'Management correction' else 'Self check-in' end,jsonb_build_object('member_id',p_member,'previous',prior,'status',p_status,'reason',p_reason,'early',now()<m.planned_at));
end; $function$;

CREATE OR REPLACE FUNCTION public.vaw2_rating_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare mdate date; actor uuid:=public.vaw2_member_id(); attendee uuid; ast text;
begin
 if actor is null or not public.vaw21_visible_meeting(new.meeting_id) then raise exception 'Active member required'; end if;
 if tg_op='UPDATE' and (new.member_auth_id is distinct from old.member_auth_id or new.meeting_id is distinct from old.meeting_id) then raise exception 'Rating identity cannot change'; end if;
 select (planned_at at time zone 'Asia/Kolkata')::date into mdate from public.meetings where id=new.meeting_id and deleted_at is null;
 if mdate is null or mdate>public.vaw2_today() then raise exception 'Meeting has not occurred'; end if;
 if new.member_auth_id is distinct from auth.uid() or mdate<>public.vaw2_today() then
  if not vaw410_private.can_manage_meeting(new.meeting_id) or coalesce(new.entry_reason,'') !~ '[^[:space:]]' then raise exception 'Only meeting management can record a delegated or late rating, with reason'; end if;
 else new.entry_reason=null; end if;
 select id into attendee from public.team_members where auth_id=new.member_auth_id;
 select status into ast from public.meeting_attendance where meeting_id=new.meeting_id and member_id=attendee;
 if ast is distinct from 'present' then raise exception 'Attendee must be marked present'; end if;
 if new.rating<7 and coalesce(new.comment,'') !~ '[^[:space:]]' then raise exception 'Reason required for rating below 7'; end if;
 new.recorded_by=auth.uid(); new.recorded_late=mdate<>public.vaw2_today(); new.updated_at=now();
 return new;
end; $function$;

CREATE OR REPLACE FUNCTION public.vaw309_score_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
begin
 if auth.uid() is not null then
  if new.actual is distinct from old.actual or new.notes is distinct from old.notes then
   if old.owner_member_id is null or not public.vaw21_visible_meeting(old.meeting_id) or (not public.is_admin() and old.owner_member_id is distinct from public.vaw2_member_id() and not
      (vaw410_private.can_manage_meeting(old.meeting_id) and public.vaw310_allowed(old.meeting_id,old.owner_member_id,true)
       and (to_jsonb(new)-'actual'-'updated_at'-'updated_by')=(to_jsonb(old)-'actual'-'updated_at'-'updated_by'))) then
    raise exception 'Only the assigned KPI employee or CEO can enter actuals and KPI notes';
   end if;
  end if;
  if new.owner_member_id is distinct from old.owner_member_id and old.owner_member_id is not null and (old.actual is not null or coalesce(old.notes,'')<>'') then
   raise exception 'This KPI already has results. Change owner for future meetings instead.';
  end if;
 end if;
 return new;
end $function$;

CREATE OR REPLACE FUNCTION public.vaw3_push_config(p_mid uuid DEFAULT NULL::uuid, p_task uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare s public.vaw3_push_settings%rowtype; mo public.vaw3_push_meeting_overrides%rowtype;
 tovr public.vaw3_push_task_overrides%rowtype; r jsonb; a uuid:=public.vaw2_member_id();
begin
 if not public.is_active_member() then raise exception 'Active employee only'; end if;
 if p_mid is not null and p_task is not null then raise exception 'Choose one schedule'; end if;
 select * into strict s from public.vaw3_push_settings where id=1;
 r:=jsonb_build_object('delivery_enabled',s.delivery_enabled,'meeting_enabled',s.meeting_enabled,
  'meeting_offsets',s.meeting_offsets,'task_enabled',s.task_enabled,'task_offsets',s.task_offsets,
  'overdue_enabled',s.overdue_enabled,'overdue_time',left(s.overdue_time::text,5),
  'escalate',s.escalate,'task_events',s.task_events,
  'key_configured',exists(select 1 from public.vaw21_settings where id=1 and coalesce(vapid_public,'')<>''),
  'my_devices',(select count(*) from public.vaw21_push_subscriptions where member_id=a),
  'my_test_status',(select status from public.vaw21_outbox where member_id=a and dedup_key like 'vawpush-test:%' order by created_at desc limit 1));
 if p_mid is not null then
   if not vaw410_private.can_manage_meeting(p_mid) or not exists(select 1 from public.meetings where id=p_mid and deleted_at is null) then raise exception 'Meeting management only'; end if;
   select * into mo from public.vaw3_push_meeting_overrides where meeting_id=p_mid;
   r:=r||jsonb_build_object('mode',case when mo.meeting_id is null then 'inherit' when mo.enabled then 'custom' else 'disabled' end,
    'offsets',coalesce(mo.offsets,s.meeting_offsets),'enabled',coalesce(mo.enabled,s.meeting_enabled));
 elsif p_task is not null then
   if not exists(select 1 from public.vaw3_tasks t where t.id=p_task and public.vaw3_task_access(t.owner_id,t.assigner_id)) then raise exception 'Task access denied'; end if;
   select * into tovr from public.vaw3_push_task_overrides where task_id=p_task;
   r:=r||jsonb_build_object('mode',case when tovr.task_id is null then 'inherit' when tovr.enabled then 'custom' else 'disabled' end,
    'offsets',coalesce(tovr.offsets,s.task_offsets),'enabled',coalesce(tovr.enabled,s.task_enabled),
    'overdue_enabled',coalesce(tovr.overdue_enabled,s.overdue_enabled),
    'overdue_time',left(coalesce(tovr.overdue_time,s.overdue_time)::text,5),
    'escalate',coalesce(tovr.escalate,s.escalate),'can_edit',public.vaw3_push_task_manager(p_task));
 end if;
 return r;
end $function$;

CREATE OR REPLACE FUNCTION public.vaw310_work(p_mid uuid, p_member uuid, p_kind text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare m public.meetings%rowtype; prior_at timestamptz; result jsonb; stored jsonb;
begin
 select * into m from public.meetings where id=p_mid;
 if p_kind not in ('rock','todo') then raise exception 'Invalid work kind'; end if;
 select max(o.planned_at) into prior_at from public.meetings o where o.deleted_at is null and o.status='closed' and o.planned_at<m.planned_at and (not m.v3_scoped or not o.v3_scoped or o.v3_series=m.v3_series);
 select case when p_kind='rock' then p.rocks else p.todos end into stored from public.vaw310_preparation p where p.meeting_id=p_mid and p.member_id=p_member;
 -- A closed sheet retains the recorded row identities and text, not later work list changes.
 if (m.status in ('closed','cancelled') or m.closed_at is not null) and stored is not null then return stored; end if;
 with source as (
  select to_jsonb(w) j from public.work_items w where (m.status='open' and m.closed_at is null) and w.kind=p_kind and w.deleted_at is null
   and (case when p_kind='rock' then w.rock_owner_id else w.assigned_member_id end)=p_member
   and (p_kind<>'rock' or vaw410_private.rock_quarter(w)=vaw410_private.qstart((m.planned_at at time zone 'Asia/Kolkata')::date))
   and (not m.v3_scoped or w.department_id=any(m.v3_department_ids))
  union all
  select j from public.meeting_snapshots sn cross join lateral jsonb_array_elements(sn.items) j
   where (m.status in ('closed','cancelled') or m.closed_at is not null) and sn.meeting_id=p_mid and j->>'kind'=p_kind
   and (case when p_kind='rock' then j->>'rock_owner_id' else j->>'assigned_member_id' end)=p_member::text
 ), eligible as (
  select j,previous.value oldrow
  from source left join lateral (select value from jsonb_array_elements(coalesce(stored,'[]')) where value->>'id'=j->>'id' limit 1) previous on true
  left join public.meetings o on o.id=nullif(j->>'origin_meeting_id','')::uuid
  where (not m.v3_scoped or o.id is null or not o.v3_scoped or o.v3_series=m.v3_series)
    and ((p_kind='rock' and ((j->>'rock_start')::date <= (m.planned_at at time zone 'Asia/Kolkata')::date)
       and (j->>'status'<>'done' or coalesce((j->>'completed_at')::timestamptz,'-infinity'::timestamptz)>=coalesce(prior_at,m.planned_at-interval '7 days')))
     or (p_kind='todo' and (o.id is null or o.planned_at<m.planned_at or (o.status='cancelled' and o.vaw311_cancelled_at<=m.planned_at)) and (j->>'created_at')::timestamptz<m.planned_at
       and (j->>'status'<>'done' or coalesce(o.planned_at,(j->>'created_at')::timestamptz)>=coalesce(prior_at,m.planned_at-interval '7 days') or (j->>'updated_at')::timestamptz>=coalesce(prior_at,m.planned_at-interval '7 days'))))
 )
 select coalesce(jsonb_agg(jsonb_build_object('id',j->>'id','title',j->>'title','due',j->>'due_date','status',coalesce(oldrow->>'status',case when j->>'status'='done' then 'done' else '' end),
 'live_status',j->>'status','progress',j->'progress','start',j->>'rock_start','plan',case when p_kind='rock' then coalesce(j->'rock_plan','[]') else '[]'::jsonb end,
 'evidence',coalesce(oldrow->>'evidence',''),'updated_at',j->>'updated_at') order by j->>'due_date',j->>'title'),'[]') into result from eligible;
 return result;
end $function$;

CREATE OR REPLACE FUNCTION public.vaw2_guard_rock()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare actor uuid:=public.vaw2_member_id(); adm boolean:=public.is_admin(); own public.team_members%rowtype; p jsonb; idx integer:=0; oldp jsonb; plan_out jsonb:='[]'::jsonb; review_time jsonb; prev public.work_items%rowtype;
begin
 -- A coordinator may record only on/off-track, never edit a Rock goal, owner, plan or completion.
 -- The preparation RPC validates the exact meeting, member and row. Normal RLS remains unchanged.
 if tg_op='UPDATE' and old.kind='rock' and old.status in ('ontrack','risk') and new.status in ('ontrack','risk') and
  old.rock_owner_id is not null and
  (to_jsonb(new)-'status'-'updated_at')=(to_jsonb(old)-'status'-'updated_at') and
  exists(select 1 from public.meeting_attendance a where a.member_id=old.rock_owner_id and public.vaw310_allowed(a.meeting_id,a.member_id,true) and vaw410_private.can_manage_meeting(a.meeting_id)) then
  new.updated_at=clock_timestamp(); return new;
 end if;
 if tg_op='UPDATE' and adm and new.deleted_at is distinct from old.deleted_at and
 (to_jsonb(new)-'deleted_at'-'updated_at')=(to_jsonb(old)-'deleted_at'-'updated_at') then
  new.updated_at=now(); return new;
 end if;
 if new.kind<>'rock' then
   if new.rock_owner_id is not null or new.rock_type is not null or new.rock_start is not null or new.rock_weeks is not null or new.rock_plan is not null or new.completed_at is not null or new.completion_result is not null or new.replaces_rock_id is not null then
     raise exception 'Rock-only fields are not allowed on other items.';
   end if;
   return new;
 end if;
 if actor is null then raise exception 'Active member required.'; end if;
 if tg_op='UPDATE' and old.status='done' and not adm then raise exception 'Completed Rocks are locked; ask CEO for a correction.'; end if;
 if tg_op='UPDATE' and old.rock_owner_id is not null and not adm and old.rock_owner_id<>actor then raise exception 'Only the Rock owner or CEO may update this Rock.'; end if;
 if tg_op='UPDATE' and old.rock_owner_id is null and not adm and old.created_by is distinct from auth.uid() then raise exception 'Ask the CEO to assign this legacy Rock.'; end if;
 if new.rock_owner_id is null or new.rock_type is null or new.rock_start is null or new.rock_weeks is null or new.rock_plan is null then raise exception 'Assign a Rock owner, category, start date, duration and weekly action plan.'; end if;
 select * into own from public.team_members where id=new.rock_owner_id;
 if not found or not own.active or (not adm and own.id<>actor) or (own.role<>'admin' and own.department_id is distinct from new.department_id) then raise exception 'Invalid Rock owner or department.'; end if;
 new.owner_name=own.display_name;
 -- Inclusive deadline; 13 weekly slots = up to 90 calendar days.
 if new.rock_start > public.vaw2_today() + 90 then raise exception 'Choose a start within the next 90 days.'; end if;
 new.due_date=new.rock_start + (least(90,7*new.rock_weeks)-1);
 if jsonb_typeof(new.rock_plan)<>'array' or jsonb_array_length(new.rock_plan)<>new.rock_weeks then raise exception 'Enter one action for every planned week.'; end if;
 if tg_op='UPDATE' and old.rock_owner_id is not null and not adm then
   if new.rock_owner_id is distinct from old.rock_owner_id or new.rock_start is distinct from old.rock_start or new.rock_weeks is distinct from old.rock_weeks or new.rock_type is distinct from old.rock_type or new.department_id is distinct from old.department_id or new.replaces_rock_id is distinct from old.replaces_rock_id or new.title is distinct from old.title then
     raise exception 'The original end result, owner, category and deadline are locked after creation.';
   end if;
 end if;
 for p in select value from jsonb_array_elements(new.rock_plan) loop
   idx=idx+1;
   if jsonb_typeof(p)<>'object' or (p->>'week')::integer is distinct from idx or coalesce(p->>'action','') !~ '[^[:space:]]' or jsonb_typeof(p->'done') is distinct from 'boolean' or length(coalesce(p->>'action',''))>500 or length(coalesce(p->>'update',''))>1200 then raise exception 'Each week needs a valid action and review status.'; end if;
   if tg_op='UPDATE' and old.rock_owner_id is not null then
     oldp=old.rock_plan->(idx-1);
     review_time=case when p->>'action' is distinct from oldp->>'action' or p->'done' is distinct from oldp->'done' or coalesce(p->>'update','') is distinct from coalesce(oldp->>'update','') then to_jsonb(now()) else oldp->'reviewed_at' end;
   else
     if (p->>'done')::boolean then raise exception 'Create planned weekly actions before marking them complete.'; end if;
     review_time=null;
   end if;
   plan_out=plan_out || jsonb_build_array(jsonb_build_object('week',idx,'action',p->>'action','done',(p->>'done')::boolean,'update',coalesce(p->>'update',''),'reviewed_at',review_time));
 end loop;
 new.rock_plan=plan_out;
 if tg_op='UPDATE' and new.replaces_rock_id is distinct from old.replaces_rock_id then raise exception 'Replacement link cannot change'; end if;
 if new.replaces_rock_id is not null then
   select * into prev from public.work_items where id=new.replaces_rock_id and kind='rock';
   if not found or prev.status<>'done' or prev.rock_owner_id is distinct from new.rock_owner_id or prev.rock_type is distinct from new.rock_type or prev.id=new.id then raise exception 'A replacement must follow a completed Rock for the same owner and category.'; end if;
 end if;
 if new.status='done' then
   if tg_op='INSERT' then raise exception 'Create the plan before completing the Rock.'; end if;
   if public.vaw2_today()<new.rock_start then raise exception 'The Rock has not started yet.'; end if;
   if coalesce(new.completion_result,'') !~ '[^[:space:]]' then raise exception 'Describe the achieved end result before completing the Rock.'; end if;
   new.completed_at=case when old.status='done' and old.completed_at is not null then old.completed_at else now() end; new.progress=100;
 else
   new.completed_at=null; new.completion_result=null;
   select floor(100.0*count(*) filter(where (value->>'done')::boolean)/new.rock_weeks)::integer into new.progress from jsonb_array_elements(new.rock_plan);
 end if;
 new.updated_at=now();
 return new;
end; $function$;

CREATE OR REPLACE FUNCTION public.guard_work_item()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare p public.team_members%rowtype; manager boolean:=public.vaw21_can_conduct() or (new.kind in ('todo','issue') and vaw410_private.facilitates('level10',new.department_id) and (vaw410_private.can_manage_meeting(coalesce(new.selected_meeting_id,new.origin_meeting_id)) or (tg_op='UPDATE' and (to_jsonb(new)-'status'-'progress'-'updated_at')=(to_jsonb(old)-'status'-'progress'-'updated_at')))); adm boolean:=public.is_admin();
begin
 if tg_op='UPDATE' and adm and new.deleted_at is distinct from old.deleted_at and
 (to_jsonb(new)-'deleted_at'-'updated_at')=(to_jsonb(old)-'deleted_at'-'updated_at') then
  new.updated_at=now(); return new;
 end if;
 if not public.is_active_member() then raise exception 'Active member required'; end if;
 if tg_op='UPDATE' and (new.id<>old.id or new.kind<>old.kind or new.created_by is distinct from old.created_by or new.created_at<>old.created_at or new.origin_meeting_id is distinct from old.origin_meeting_id) then raise exception 'Item identity cannot change'; end if;
 if tg_op='INSERT' and new.created_by is distinct from auth.uid() then raise exception 'Invalid author'; end if;
 if new.kind='rock' then
   if new.assigned_member_id is not null then raise exception 'Use Rock owner field'; end if;
   return new;
 end if;
 if not adm and new.kind='decision' and ((tg_op='INSERT' and (new.status<>'open' or new.resolution<>'')) or (tg_op='UPDATE' and (new.status<>old.status or new.resolution<>old.resolution or old.status='closed'))) then raise exception 'Only CEO can decide'; end if;
 if not manager and ((tg_op='INSERT' and new.selected_meeting_id is not null) or (tg_op='UPDATE' and new.selected_meeting_id is distinct from old.selected_meeting_id)) then raise exception 'Only meeting management selects IDS items'; end if;
 if new.selected_meeting_id is not null and (tg_op='INSERT' or new.selected_meeting_id is distinct from old.selected_meeting_id) and not public.vaw21_visible_meeting(new.selected_meeting_id) then raise exception 'Meeting not available'; end if;
 if new.assigned_member_id is null then
   if tg_op='INSERT' then new.assigned_member_id=public.vaw2_member_id(); end if;
   if tg_op='UPDATE' and old.assigned_member_id is not null then raise exception 'Cannot remove assignment'; end if;
 end if;
 if new.assigned_member_id is not null then
   select * into p from public.team_members where id=new.assigned_member_id and active;
   if not found then raise exception 'Select an active assignee'; end if;
   if p.role<>'admin' and p.department_id is distinct from new.department_id then raise exception 'Assignee department does not match'; end if;
   if not manager and p.id is distinct from public.vaw2_member_id() then raise exception 'You may assign only yourself'; end if;
   if new.kind='decision' and not adm and p.id is distinct from public.vaw2_member_id() then raise exception 'Your decision request must be your own'; end if;
   new.owner_name=p.display_name;
 end if;
 if tg_op='UPDATE' and not manager and (new.department_id is distinct from old.department_id or new.assigned_member_id is distinct from old.assigned_member_id) and old.assigned_member_id is not null then raise exception 'Assignment is locked'; end if;
 if new.deleted_at is not null and (tg_op='INSERT' or old.deleted_at is null) and not (new.kind in ('todo','issue') and (manager or new.assigned_member_id=public.vaw2_member_id())) then raise exception 'Cannot delete this item'; end if;
 new.updated_at=now(); return new;
end; $function$;

CREATE OR REPLACE FUNCTION public.vaw3_due_meeting_email_jobs(p_now timestamp with time zone)
 RETURNS TABLE(dedup_key text, member_id uuid, meeting_id uuid, subject text, body text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
 select 'meeting-email:'||m.id::text||':'||extract(epoch from m.planned_at)::text||':'||t.id::text||':'||slot.lead_minutes::text,
        t.id,m.id,
        'VAW BOS meeting reminder: '||m.title,
        'Hello '||t.display_name||E'\n\nReminder: '||m.title||E'\nDate and time: '||
        to_char(m.planned_at at time zone 'Asia/Kolkata','DD Mon YYYY, HH24:MI')||' IST'||E'\nFacilitator: '||
        coalesce(m.facilitator,'')||E'\n\nOpen VAW BOS to view your meeting and prepare: https://vaw-staging.example.invalid/'
 from public.meetings m
 cross join public.vaw3_meeting_email_settings s
 left join public.vaw3_meeting_email_overrides o on o.meeting_id=m.id
 join public.meeting_attendance a on a.meeting_id=m.id
 join public.team_members t on t.id=a.member_id
 cross join lateral (
   select min(lead_minutes) as lead_minutes
   from unnest(coalesce(o.offsets_minutes,s.offsets_minutes)) as u(lead_minutes)
   where m.planned_at-make_interval(mins=>lead_minutes)<=p_now
 ) slot
 where s.id=1 and coalesce(o.enabled,s.enabled) and slot.lead_minutes is not null
 and m.status='open' and m.deleted_at is null and m.planned_at>p_now
 and t.active and vaw410_private.member_level10(t.id);
$function$;

CREATE OR REPLACE FUNCTION public.vaw3_push_due_meetings(p_now timestamp with time zone)
 RETURNS TABLE(dedup_key text, member_id uuid, meeting_id uuid, subject text, body text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
 select 'vawpush-meeting:'||m.id::text||':'||extract(epoch from m.planned_at)::text||':'||t.id::text||':'||sl.lead::text,
  t.id,m.id,'VAW BOS — meeting '||to_char(m.planned_at at time zone 'Asia/Kolkata','DD Mon HH24:MI')||' IST',
  'Open VAW BOS to review your upcoming meeting.'
 from public.meetings m
 cross join public.vaw3_push_settings s
 left join public.vaw3_push_meeting_overrides o on o.meeting_id=m.id
 join public.meeting_attendance a on a.meeting_id=m.id
 join public.team_members t on t.id=a.member_id
 cross join lateral(select min(x) lead from unnest(coalesce(o.offsets,s.meeting_offsets)) x
    where m.planned_at-make_interval(mins=>x)<=p_now) sl
 where s.id=1 and s.delivery_enabled and coalesce(o.enabled,s.meeting_enabled)
  and sl.lead is not null and m.status='open' and m.deleted_at is null and m.planned_at>p_now
  and t.active and vaw410_private.member_level10(t.id)
  and exists(select 1 from public.vaw21_push_subscriptions p where p.member_id=t.id)
$function$;

CREATE OR REPLACE FUNCTION vaw401_private.vaw401_member_reminder_recap(p_mid uuid, p_member uuid)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare upcoming public.meetings%rowtype; previous public.meetings%rowtype;
 todo_text text; rock_text text; nt integer; nr integer;
begin
 select * into upcoming from public.meetings where id=p_mid and status='open' and deleted_at is null;
 if not found or not exists(select 1 from public.meeting_attendance a where a.meeting_id=p_mid and a.member_id=p_member)
  or not exists(select 1 from public.team_members t where t.id=p_member and t.active and vaw410_private.member_level10(t.id)) then return ''; end if;
 -- Do not expose another department's previous meeting unless the member
 -- was actually invited and the meeting is in the same scoped series.
 select o.* into previous from public.meetings o
 where o.id<>p_mid and o.deleted_at is null and o.status='closed' and o.planned_at<upcoming.planned_at
   and ((not upcoming.v3_scoped and not o.v3_scoped) or (upcoming.v3_scoped and o.v3_scoped and o.v3_series=upcoming.v3_series))
   and exists(select 1 from public.meeting_attendance a where a.meeting_id=o.id and a.member_id=p_member)
 order by o.planned_at desc,o.id limit 1;
 if not found then
   return E'\n\nWelcome to your first meeting in this series. No previous meeting commitments are available.';
 end if;
 -- Pull prior frozen commitments and work created in that meeting, then
 -- resolve the current status only while it remains assigned to this member.
 with previous_items as (
   select j from public.meeting_snapshots sn cross join lateral
   jsonb_array_elements(case when jsonb_typeof(sn.items)='array' then sn.items else '[]'::jsonb end) j
   where sn.meeting_id=previous.id and j->>'kind'='todo' and j->>'assigned_member_id'=p_member::text
     and j->>'id' is not null and coalesce(j->>'status','') not in ('done','closed')
   union all
   select to_jsonb(w) from public.work_items w where w.kind='todo' and w.assigned_member_id=p_member
     and w.origin_meeting_id=previous.id and w.deleted_at is null
 ), distinct_items as (
   select distinct on (j->>'id') j from previous_items order by j->>'id'
 ), lines as (
   select j->>'title' as title,
    '• '||left(coalesce(j->>'title','Untitled To-Do'),350)||' — '||
    case when w.id is null then 'Not available / reassigned; check VAW BOS' else coalesce(w.status::text,'Not entered') end||
    coalesce(' · due '||to_char(w.due_date,'DD Mon YYYY'),'') as line,
    row_number() over(order by coalesce(w.due_date::text,j->>'due_date','9999-12-31'),j->>'title',j->>'id') rn
   from distinct_items left join public.work_items w on w.id::text=j->>'id'
    and w.kind='todo' and w.assigned_member_id=p_member and w.deleted_at is null
 )
 select count(*),string_agg(line,E'\n' order by rn) filter(where rn<=15) into nt,todo_text from lines;
 -- Include only business Rocks currently owned by this member. Where a
 -- prior snapshot included a now-completed Rock, include its current status.
 with previous_rocks as (
   select j->>'id' as id from public.meeting_snapshots sn cross join lateral
   jsonb_array_elements(case when jsonb_typeof(sn.items)='array' then sn.items else '[]'::jsonb end) j
   where sn.meeting_id=previous.id and j->>'kind'='rock' and j->>'rock_owner_id'=p_member::text
    and coalesce(j->>'rock_type','')<>'personal' and coalesce(j->>'status','') not in ('done','closed')
 ), lines as (
   select '• '||left(coalesce(w.title,'Untitled Rock'),350)||' — '||coalesce(w.status::text,'Not entered')||
     ' · '||coalesce(w.progress::text,'0')||'%'||coalesce(' · due '||to_char(w.due_date,'DD Mon YYYY'),'') line,
     row_number() over(order by w.due_date nulls last,w.title,w.id) rn
   from public.work_items w left join public.meetings origin on origin.id=w.origin_meeting_id
   where w.kind='rock' and w.rock_owner_id=p_member and w.deleted_at is null and w.rock_type is distinct from 'personal'
    and (not upcoming.v3_scoped or origin.id is null or not origin.v3_scoped or origin.v3_series=upcoming.v3_series)
    and (w.status not in ('done','closed') or exists(select 1 from previous_rocks p where p.id=w.id::text))
 )
 select count(*),string_agg(line,E'\n' order by rn) filter(where rn<=15) into nr,rock_text from lines;
 return E'\n\nLAST CONCLUDED MEETING\n'||left(coalesce(previous.title,'Level 10'),200)||' · '||
  to_char(previous.planned_at at time zone 'Asia/Kolkata','DD Mon YYYY, HH24:MI')||' IST'||
  E'\n\nYOUR LAST MEETING TO-DO COMMITMENTS\n'||coalesce(todo_text,'None recorded.')||
  case when nt>15 then E'\n… '||(nt-15)||' more — open VAW BOS.' else '' end||
  E'\n\nYOUR BUSINESS ROCK POSITION (current at reminder queue time)\n'||coalesce(rock_text,'None recorded.')||
  case when nr>15 then E'\n… '||(nr-15)||' more — open VAW BOS.' else '' end||
  E'\n\nPlease review and update your commitments before the meeting.';
end $function$;

CREATE OR REPLACE FUNCTION public.vaw3_edit_roster(p_mid uuid, p_members uuid[])
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare m public.meetings%rowtype; selected uuid[];
begin
 if not vaw410_private.can_manage_meeting(p_mid) then raise exception 'Meeting management only'; end if;
 perform pg_advisory_xact_lock(300032);
 select * into m from public.meetings where id=p_mid and status='open' and deleted_at is null for update;
 if not found or not m.v3_scoped or m.planned_at<=now() or m.timer is not null or exists(select 1 from public.meeting_attendance where meeting_id=p_mid and status<>'pending') then raise exception 'Roster locked after check-in or meeting start'; end if;
 select array_agg(distinct x) into selected from unnest(coalesce(p_members,'{}')||array[m.v3_facilitator_id]) x;
 if exists(select 1 from unnest(selected) x where not exists(select 1 from public.team_members t where t.id=x and t.active and vaw410_private.member_level10(t.id) and (public.vaw21_can_conduct() or x=m.v3_facilitator_id or t.department_id=any(m.v3_department_ids)))) then raise exception 'Select active core staff'; end if;
 perform public.vaw3_check_conflict(p_mid,m.planned_at,public.vaw3_duration_minutes(m.durations),selected);
 -- Protect any entered scorecard data: do not remove an assigned KPI after results have been entered.
 if exists(select 1 from public.scorecards where meeting_id=p_mid and owner_member_id is not null and not(owner_member_id=any(selected)) and (actual is not null or notes<>'')) then raise exception 'Roster change would remove a scored KPI; retain the attendee'; end if;
 delete from public.scorecards where meeting_id=p_mid and owner_member_id is not null and not(owner_member_id=any(selected)) and actual is null and notes='';
 delete from public.meeting_attendance where meeting_id=p_mid and not(member_id=any(selected)) and status='pending';
 insert into public.meeting_attendance(meeting_id,member_id,member_name,department_id) select p_mid,id,display_name,department_id from public.team_members where id=any(selected) on conflict do nothing;
 insert into public.scorecards(meeting_id,department_id,template_id,name,unit,target,direction,owner_member_id)
 select p_mid,department_id,id,name,unit,target,direction,owner_member_id from public.kpi_templates where active and department_id=any(m.v3_department_ids) and (owner_member_id is null or owner_member_id=any(selected)) on conflict(meeting_id,template_id) do nothing;
 update public.vaw21_outbox set status='skipped',last_error='Roster changed',updated_at=now() where meeting_id=p_mid and status='queued' and not(member_id=any(selected));
 perform public.vaw3_event('meeting',p_mid,'Roster edited',jsonb_build_object('invitees',cardinality(selected)));
end; $function$;

-- Internal work-review reader is not a standalone authenticated endpoint.
revoke execute on function public.vaw310_work(uuid,uuid,text) from public,anon,authenticated;

-- New scoped meeting UI reads and writes existing meeting records, not parallel records.
create function vaw410_private.scoped_detail(p_mid uuid) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare m public.meetings%rowtype; managing boolean; actor uuid:=vaw410_private.me();
begin
 if not public.vaw21_visible_meeting(p_mid) then raise exception 'Meeting unavailable';end if;
 select * into m from public.meetings where id=p_mid and deleted_at is null;
 if not found then raise exception 'Meeting unavailable';end if;
 managing:=vaw410_private.can_manage_meeting(p_mid);
 return jsonb_build_object('id',m.id,'title',m.title,'planned_at',m.planned_at,'facilitator',m.facilitator,'status',m.status,'durations',m.durations,'warnings',m.warnings,'timer',m.timer,'summary',m.summary,'next_meeting',m.next_meeting,'closed_at',m.closed_at,'cancel_reason',m.vaw311_cancel_reason,'departments',m.v3_department_ids,'series',m.v3_series,'official_number',(select meeting_number from public.vaw310_meeting_numbers where meeting_id=p_mid),'can_manage',managing,
  'people',public.vaw310_people(p_mid),
  'ratings',coalesce((select jsonb_agg(jsonb_build_object('member_id',a.member_id,'name',a.member_name,'rating',r.rating,'comment',r.comment) order by a.member_name) from public.meeting_attendance a join public.team_members t on t.id=a.member_id left join public.ratings r on r.meeting_id=a.meeting_id and r.member_auth_id=t.auth_id where a.meeting_id=p_mid and (managing or a.member_id=actor)),'[]'),
  'items',coalesce((select jsonb_agg(jsonb_build_object('id',w.id,'kind',w.kind,'title',w.title,'department_id',w.department_id,'owner',w.owner_name,'owner_id',w.assigned_member_id,'due_date',w.due_date,'status',w.status,'priority',w.priority,'resolution',w.resolution,'selected',w.selected_meeting_id=p_mid,'updated_at',w.updated_at) order by case w.priority when 'high' then 0 when 'normal' then 1 else 2 end,w.created_at) from public.work_items w left join public.meetings o on o.id=w.origin_meeting_id where m.status='open' and m.closed_at is null and w.deleted_at is null and w.kind in ('issue','todo') and w.department_id=any(m.v3_department_ids) and (o.id is null or o.id=p_mid or o.v3_series=m.v3_series) and (managing or w.assigned_member_id=actor) and (w.status not in ('done','closed','solved') or w.origin_meeting_id=p_mid or w.selected_meeting_id=p_mid)),'[]'));
end$$;

create function vaw410_private.scoped_item(p_mid uuid,p_id uuid,p_kind text,p_department uuid,p_title text,p_owner uuid,p_due date,p_priority text,p_status text,p_resolution text,p_expected timestamptz) returns uuid language plpgsql security definer set search_path='' as $$
declare m public.meetings%rowtype; w public.work_items%rowtype; result uuid;
begin
 if not vaw410_private.can_manage_meeting(p_mid) then raise exception 'Meeting management only';end if;
 select * into m from public.meetings where id=p_mid and status='open' and closed_at is null and deleted_at is null for share;
 if not found then raise exception 'Open live meeting required';end if;
 if p_kind not in ('todo','issue') or p_department is null or not (p_department=any(m.v3_department_ids)) or not vaw410_private.facilitates('level10',p_department) then raise exception 'Permitted department required';end if;
 if length(trim(coalesce(p_title,''))) not between 1 and 250 or p_priority not in ('normal','high','medium') or length(coalesce(p_resolution,''))>8000 then raise exception 'Invalid work item';end if;
 if (p_kind='todo' and p_status not in ('open','done')) or (p_kind='issue' and p_status not in ('open','discuss','closed')) or p_status is null then raise exception 'Invalid work status';end if;
 if p_owner is null or not exists(select 1 from public.meeting_attendance a join public.team_members t on t.id=a.member_id where a.meeting_id=p_mid and a.member_id=p_owner and t.active and (t.department_id=p_department or t.role='admin')) then raise exception 'Select an active attendee in this department';end if;
 if p_id is null then
  insert into public.work_items(kind,department_id,title,owner_name,assigned_member_id,due_date,status,progress,priority,resolution,origin_meeting_id,selected_meeting_id)
  values(p_kind,p_department,trim(p_title),'',p_owner,p_due,p_status,case when p_status='done' then 100 else 0 end,p_priority,coalesce(p_resolution,''),p_mid,case when p_kind='issue' then p_mid else null end) returning id into result;
 else
  select * into w from public.work_items where id=p_id and deleted_at is null and kind=p_kind and department_id=p_department for update;
  if not found or w.updated_at is distinct from p_expected or (w.origin_meeting_id is not null and not exists(select 1 from public.meetings o where o.id=w.origin_meeting_id and (o.id=p_mid or o.v3_series=m.v3_series))) then raise exception 'Work item unavailable or changed; reload';end if;
  -- Do not allow reassignment of historic work; only update permitted current status and IDS selection.
  if w.assigned_member_id is distinct from p_owner or w.title is distinct from trim(p_title) or w.due_date is distinct from p_due or w.priority is distinct from p_priority then raise exception 'Existing item identity and commitment unchanged; use existing work management';end if;
  update public.work_items set status=p_status,progress=case when p_status='done' then 100 when p_kind='todo' then 0 else progress end,resolution=coalesce(p_resolution,''),selected_meeting_id=case when p_kind='issue' then p_mid else selected_meeting_id end where id=w.id returning id into result;
 end if;
 return result;
end$$;

create function vaw410_private.scoped_self_rating(p_mid uuid,p_rating numeric,p_comment text) returns void language plpgsql security definer set search_path='' as $$
begin
 if not public.vaw21_visible_meeting(p_mid) or not exists(select 1 from public.meeting_attendance where meeting_id=p_mid and member_id=vaw410_private.me() and status='present') or p_rating is null or p_rating not between 1 and 10 or trunc(p_rating)<>p_rating then raise exception 'Present attendee and valid rating required';end if;
 insert into public.ratings(meeting_id,member_auth_id,rating,comment) values(p_mid,auth.uid(),p_rating,coalesce(p_comment,''))
 on conflict(meeting_id,member_auth_id) do update set rating=excluded.rating,comment=excluded.comment,entry_reason=null;
end$$;
revoke all on function vaw410_private.scoped_detail(uuid),vaw410_private.scoped_item(uuid,uuid,text,uuid,text,uuid,date,text,text,text,timestamptz),vaw410_private.scoped_self_rating(uuid,numeric,text) from public,anon,authenticated;
create function public.vaw410_scoped_detail(p_mid uuid) returns jsonb language sql set search_path='' as $$select vaw410_private.scoped_detail(p_mid)$$;
create function public.vaw410_scoped_item(p_mid uuid,p_id uuid,p_kind text,p_department uuid,p_title text,p_owner uuid,p_due date,p_priority text,p_status text,p_resolution text,p_expected timestamptz) returns uuid language sql set search_path='' as $$select vaw410_private.scoped_item(p_mid,p_id,p_kind,p_department,p_title,p_owner,p_due,p_priority,p_status,p_resolution,p_expected)$$;
create function public.vaw410_scoped_self_rating(p_mid uuid,p_rating numeric,p_comment text) returns void language sql set search_path='' as $$select vaw410_private.scoped_self_rating(p_mid,p_rating,p_comment)$$;
revoke all on function public.vaw410_scoped_detail(uuid),public.vaw410_scoped_item(uuid,uuid,text,uuid,text,uuid,date,text,text,text,timestamptz),public.vaw410_scoped_self_rating(uuid,numeric,text) from public,anon,authenticated;
grant execute on function public.vaw410_scoped_detail(uuid),public.vaw410_scoped_item(uuid,uuid,text,uuid,text,uuid,date,text,text,text,timestamptz),public.vaw410_scoped_self_rating(uuid,numeric,text) to authenticated;
grant execute on function vaw410_private.scoped_detail(uuid),vaw410_private.scoped_item(uuid,uuid,text,uuid,text,uuid,date,text,text,text,timestamptz),vaw410_private.scoped_self_rating(uuid,numeric,text) to authenticated;


CREATE OR REPLACE FUNCTION vaw410_private.scoped_people(p_menu text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if p_menu not in ('core','level10','org') or not vaw410_private.has_menu(p_menu) then raise exception 'Module access required';end if;
 return coalesce((select jsonb_agg(jsonb_build_object('id',t.id,'name',t.display_name,'department_id',t.department_id,'department',coalesce(d.name,'Leadership'),'designation',coalesce(p.designation,''),'manager_id',p.manager_id,'core_access',t.core_access,'level10_access',vaw410_private.member_level10(t.id),'active',t.active) order by t.display_name) from public.team_members t left join public.departments d on d.id=t.department_id left join public.vaw3_people p on p.member_id=t.id where t.active and (public.is_admin() or t.id=vaw410_private.me() or vaw410_private.facilitates(p_menu,t.department_id) or (p_menu='org' and not exists(select 1 from vaw410_private.access a where a.member_id=vaw410_private.me() and cardinality(a.facilitator_modules)>0)) or (p_menu='core' and t.department_id=public.my_department()))),'[]');
end$function$;

commit;
