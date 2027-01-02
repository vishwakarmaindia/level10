-- V4.2.0 isolated staging candidate. Does not touch existing users, data, roles or delivery.
begin;
create schema vaw420_private;
revoke all on schema vaw420_private from public, anon, authenticated;
grant usage on schema vaw420_private to authenticated;
create table vaw420_private.facilitator_rights (
 member_id uuid primary key references public.team_members(id) on delete cascade,
 rights text[] not null,
 changed_by uuid not null references public.team_members(id),
 changed_at timestamptz not null default now()
);
create table vaw420_private.rights_audit (
 event_id bigint generated always as identity primary key,
 member_id uuid not null, actor_id uuid not null, old_rights text[], new_rights text[] not null, recorded_at timestamptz not null default now()
);
alter table vaw420_private.facilitator_rights enable row level security;
alter table vaw420_private.rights_audit enable row level security;
revoke all on all tables in schema vaw420_private from public,anon,authenticated;

create function vaw420_private.right_module(p_right text) returns text language sql immutable set search_path='' as $$
 select case p_right
 when 'profile_edit' then 'org'
 when 'diary_manage' then 'diary'
 when 'rock_manage' then 'core'
 when 'kpi_manage' then 'core'
 when 'kpi_carry' then 'core'
 when 'kpi_entry' then 'core'
 when 'task_manage' then 'tasks'
 when 'todo_manage' then 'level10'
 when 'meeting_edit' then 'level10'
 when 'attendance_window' then 'level10'
 else null end
$$;
-- Checking the existing module + department scope is mandatory, even with a granular right.
-- Missing explicit configuration retains the existing module-based delegation; an empty array denies all new delegated actions.
create function vaw420_private.can_act(p_right text,p_department uuid) returns boolean language sql stable security definer set search_path='' as $$
 select coalesce(vaw410_private.me() is not null and vaw420_private.right_module(p_right) is not null and
 (public.is_admin() or (vaw410_private.has_menu(vaw420_private.right_module(p_right)) and
 vaw410_private.facilitates(vaw420_private.right_module(p_right),p_department) and
 coalesce((select p_right=any(r.rights) from vaw420_private.facilitator_rights r where r.member_id=vaw410_private.me()),true))),false)
$$;
create function vaw420_private.rights_get(p_member uuid) returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 if vaw410_private.me() is null or (not public.is_admin() and vaw410_private.me()<>p_member) then raise exception 'Permission denied'; end if;
 if not exists(select 1 from public.team_members where id=p_member) then raise exception 'Member unavailable';end if;
 return coalesce((select to_jsonb(r) from vaw420_private.facilitator_rights r where r.member_id=p_member),jsonb_build_object('member_id',p_member,'rights',null));
end$$;
create function vaw420_private.rights_save(p_member uuid,p_rights text[]) returns jsonb language plpgsql security definer set search_path='' as $$
declare prior text[]; actor uuid:=vaw410_private.me(); fac text[];
begin
 if actor is null or not public.is_admin() then raise exception 'Only CEO/Admin may assign facilitator rights';end if;
 if p_member is null or not exists(select 1 from public.team_members where id=p_member and role='member' and active) then raise exception 'Active member required';end if;
 select coalesce(a.facilitator_modules,case when t.core_access and t.facilitator_role then array['tasks','diary','level10','core','org'] else '{}'::text[] end) into fac
 from public.team_members t left join vaw410_private.access a on a.member_id=t.id where t.id=p_member;
 if p_rights is null or exists(select 1 from unnest(p_rights) x where x is null or vaw420_private.right_module(x) is null or not coalesce(vaw420_private.right_module(x)=any(fac),false)) then raise exception 'Select only valid rights within assigned facilitator modules';end if;
 if cardinality(p_rights)<>cardinality(array(select distinct x from unnest(p_rights) x)) then raise exception 'Duplicate rights';end if;
 perform 1 from public.team_members where id=p_member for update;
 select rights into prior from vaw420_private.facilitator_rights where member_id=p_member;
 insert into vaw420_private.facilitator_rights(member_id,rights,changed_by) values(p_member,p_rights,actor)
 on conflict(member_id) do update set rights=excluded.rights,changed_by=excluded.changed_by,changed_at=now();
 insert into vaw420_private.rights_audit(member_id,actor_id,old_rights,new_rights) values(p_member,actor,prior,p_rights);
 return vaw420_private.rights_get(p_member);
end$$;
-- These are invoker wrappers. Only authenticated users can invoke; definer checks are in the private schema.
create function public.vaw420_rights_get(p_member uuid) returns jsonb language sql stable set search_path='' as $$select vaw420_private.rights_get(p_member)$$;
create function public.vaw420_rights_save(p_member uuid,p_rights text[]) returns jsonb language sql set search_path='' as $$select vaw420_private.rights_save(p_member,p_rights)$$;
create function public.vaw420_can_act(p_right text,p_department uuid) returns boolean language sql stable set search_path='' as $$select vaw420_private.can_act(p_right,p_department)$$;
revoke all on all functions in schema vaw420_private from public,anon,authenticated;
grant execute on function vaw420_private.rights_get(uuid),vaw420_private.rights_save(uuid,text[]),vaw420_private.can_act(text,uuid) to authenticated;
revoke all on function public.vaw420_rights_get(uuid),public.vaw420_rights_save(uuid,text[]),public.vaw420_can_act(text,uuid) from public,anon,authenticated;
grant execute on function public.vaw420_rights_get(uuid),public.vaw420_rights_save(uuid,text[]),public.vaw420_can_act(text,uuid) to authenticated;
commit;
