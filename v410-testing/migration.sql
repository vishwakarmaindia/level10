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
commit;
