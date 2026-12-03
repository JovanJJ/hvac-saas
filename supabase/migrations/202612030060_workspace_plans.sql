-- Prevent workspace creation and seat writes during the compatibility snapshot.
lock table public.organizations, public.memberships, hvac_private.invitations
  in share row exclusive mode;

create table hvac_private.workspace_plans (
  organization_id uuid primary key references public.organizations(id) on delete cascade,
  plan text not null check (plan in ('solo', 'tim')),
  seat_limit integer not null check (seat_limit > 0),
  version integer not null default 1 check (version > 0),
  legacy_compatibility boolean not null default false,
  check ((plan = 'solo' and seat_limit = 1) or (plan = 'tim' and seat_limit >= 5))
);
revoke all on hvac_private.workspace_plans from public, anon, authenticated, service_role;
grant select on hvac_private.workspace_plans to hvac_identity_executor;

with worker as (
  select w.user_id, lower(btrim(u.email)) as email
  from hvac_private.pdf_worker_identity w join auth.users u on u.id = w.user_id
), active_staff as (
  select m.organization_id, lower(btrim(u.email)) as email
  from public.memberships m join auth.users u on u.id = m.user_id
  where m.active and not exists (select 1 from worker w where w.user_id = m.user_id)
), occupied as (
  select organization_id, count(*)::integer as seats
  from active_staff group by organization_id
), reserved as (
  select i.organization_id, count(distinct lower(btrim(i.email)))::integer as seats
  from hvac_private.invitations i
  where i.role in ('technician', 'coordinator')
    and i.accepted_at is null and i.revoked_at is null and i.expires_at > now()
    and not exists (
      select 1 from active_staff a
      where a.organization_id = i.organization_id and a.email = lower(btrim(i.email))
    )
    and not exists (select 1 from worker w where w.email = lower(btrim(i.email)))
  group by i.organization_id
)
insert into hvac_private.workspace_plans(organization_id, plan, seat_limit, legacy_compatibility)
select o.id, 'tim', greatest(5, coalesce(a.seats, 0) + coalesce(r.seats, 0)), true
from public.organizations o
left join occupied a on a.organization_id = o.id
left join reserved r on r.organization_id = o.id;

-- Provision the development default in the same transaction as the organization.
create function hvac_private.initialize_workspace_plan() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  insert into hvac_private.workspace_plans(organization_id, plan, seat_limit)
  values (new.id, 'solo', 1);
  return new;
end $$;
revoke all on function hvac_private.initialize_workspace_plan() from public, anon, authenticated, service_role;
create trigger initialize_workspace_plan
after insert on public.organizations
for each row execute function hvac_private.initialize_workspace_plan();

do $$ begin
  execute format('grant hvac_identity_executor to %I with inherit true, set true',current_user);
end $$;
grant create on schema public to hvac_identity_executor;
set local role hvac_identity_executor;
create function public.workspace_plan(p_organization_id uuid)
returns table(plan text, seat_limit integer, version integer)
language plpgsql stable security definer set search_path='' as $$
begin
  perform hvac_private.require_verified_actor();
  if not hvac_private.has_workspace_role(p_organization_id, array['owner']) then
    raise exception 'workspace_access_denied' using errcode='42501';
  end if;
  return query select e.plan, e.seat_limit, e.version
  from hvac_private.workspace_plans e where e.organization_id = p_organization_id;
end $$;
revoke all on function public.workspace_plan(uuid) from public, anon, authenticated, service_role;
grant execute on function public.workspace_plan(uuid) to authenticated;
reset role;
revoke create on schema public from hvac_identity_executor;
do $$ begin
  execute format('revoke hvac_identity_executor from %I',current_user);
end $$;
