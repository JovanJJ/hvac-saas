-- SQL-only operator interface. Grant this group to individually provisioned logins.
create role hvac_plan_operator nologin;
create schema hvac_operator;
revoke all on schema hvac_operator from public,anon,authenticated,service_role;
grant usage on schema hvac_operator to hvac_plan_operator;

create table hvac_private.workspace_plan_events (
  organization_id uuid not null references public.organizations(id) on delete cascade,
  operation_id uuid not null,
  operator_login text not null,
  requested jsonb not null,
  before_plan jsonb not null,
  after_plan jsonb not null,
  changed_at timestamptz not null default clock_timestamp(),
  primary key (organization_id,operation_id)
);
revoke all on hvac_private.workspace_plan_events from public,anon,authenticated,service_role,hvac_plan_operator;

create function hvac_operator.change_workspace_plan(
  target uuid, expected_version integer, next_plan text, next_limit integer,
  operation uuid, apply_change boolean, devices_reviewed boolean
) returns jsonb language plpgsql security definer set search_path='' as $$
declare
  entitlement hvac_private.workspace_plans;
  updated hvac_private.workspace_plans;
  prior hvac_private.workspace_plan_events;
  usage record;
  live_invites integer;
  active_owners integer;
  open_assignments integer;
  recurring_assignments integer;
  reduction boolean;
  blockers text[] := '{}';
  summary jsonb;
  requested jsonb := jsonb_build_object(
    'version',expected_version,'plan',next_plan,'seat_limit',next_limit,'devices_reviewed',devices_reviewed
  );
begin
  -- Team changes, scheduling and plan jobs share this lock.
  perform 1 from public.organizations where id=target for update;
  select * into entitlement from hvac_private.workspace_plans where organization_id=target;
  if not found then raise exception 'workspace_unavailable' using errcode='22023'; end if;
  if apply_change is true then
    if operation is null then raise exception 'operation_required' using errcode='22023'; end if;
    select * into prior from hvac_private.workspace_plan_events where organization_id=target and operation_id=operation;
    if found then
      if prior.requested<>requested or prior.operator_login<>session_user then
        raise exception 'operation_conflict' using errcode='PT409';
      end if;
      return jsonb_build_object('state','replayed','current',to_jsonb(entitlement),'applied',prior.after_plan);
    end if;
  end if;

  select * into usage from hvac_private.workspace_seat_usage(target);
  select count(*) into live_invites from hvac_private.invitations i
    where i.organization_id=target and i.role in ('technician','coordinator')
      and i.accepted_at is null and i.revoked_at is null and i.expires_at>clock_timestamp();
  select count(*) into active_owners from public.memberships m
    where m.organization_id=target and m.active and m.role='owner'
      and not exists (select 1 from hvac_private.pdf_worker_identity w where w.user_id=m.user_id);
  select count(*) into open_assignments from public.visit_assignees a
    join public.visits v on v.organization_id=a.organization_id and v.id=a.visit_id
    join public.memberships m on m.organization_id=a.organization_id and m.id=a.membership_id
    where a.organization_id=target and v.status in ('scheduled','in_progress')
      and (not m.active or (next_plan='solo' and m.role<>'owner'));
  select count(*) into recurring_assignments from public.maintenance_plan_assignees a
    join public.maintenance_plans p on p.organization_id=a.organization_id and p.id=a.plan_id
    join public.memberships m on m.organization_id=a.organization_id and m.id=a.membership_id
    where a.organization_id=target and p.enabled
      and (not m.active or (next_plan='solo' and m.role<>'owner'));

  summary:=jsonb_build_object('current',to_jsonb(entitlement),'active',usage.active_count,
    'reserved',usage.reserved_count,'live_invites',live_invites,'active_owners',active_owners,
    'outstanding_other_assignments',open_assignments,'enabled_other_plan_assignments',recurring_assignments);
  if apply_change is false and next_plan is null and next_limit is null then
    return summary||jsonb_build_object('state','inspection');
  end if;
  if next_plan is null or next_limit is null
    or not ((next_plan='solo' and next_limit=1) or (next_plan='tim' and next_limit>=5)) then
    raise exception 'invalid_workspace_plan' using errcode='22023';
  end if;
  if expected_version is distinct from entitlement.version then
    return summary||jsonb_build_object('state','blocked','blockers',array['stale_version']);
  end if;
  if entitlement.plan=next_plan and entitlement.seat_limit=next_limit then
    return summary||jsonb_build_object('state','unchanged');
  end if;

  reduction:=next_limit<entitlement.seat_limit or (next_plan='solo' and entitlement.plan='tim');
  if usage.active_count+usage.reserved_count>next_limit then
    blockers:=array_append(blockers,'active_members_and_reservations_exceed_capacity');
  end if;
  if next_plan='solo' then
    if usage.active_count<>1 or active_owners<>1 then
      blockers:=array_append(blockers,'solo_requires_one_active_owner');
    end if;
    if live_invites>0 then blockers:=array_append(blockers,'revoke_live_invitations'); end if;
  end if;
  if reduction then
    if open_assignments>0 then blockers:=array_append(blockers,'resolve_outstanding_visit_assignments'); end if;
    if recurring_assignments>0 then blockers:=array_append(blockers,'resolve_enabled_maintenance_assignments'); end if;
    if devices_reviewed is distinct from true then blockers:=array_append(blockers,'review_offline_work_with_owner'); end if;
  end if;
  if cardinality(blockers)>0 then
    return summary||jsonb_build_object('state','blocked','blockers',blockers);
  end if;
  if apply_change is distinct from true then
    return summary||jsonb_build_object('state','ready','proposed',requested);
  end if;

  update hvac_private.workspace_plans set plan=next_plan,seat_limit=next_limit,version=version+1
    where organization_id=target returning * into updated;
  insert into hvac_private.workspace_plan_events
    (organization_id,operation_id,operator_login,requested,before_plan,after_plan)
    values(target,operation,session_user,requested,to_jsonb(entitlement),to_jsonb(updated));
  return jsonb_build_object('state','applied','current',to_jsonb(updated));
end $$;
revoke all on function hvac_operator.change_workspace_plan(uuid,integer,text,integer,uuid,boolean,boolean)
  from public,anon,authenticated,service_role;
grant execute on function hvac_operator.change_workspace_plan(uuid,integer,text,integer,uuid,boolean,boolean)
  to hvac_plan_operator;

do $$ begin execute format('grant hvac_identity_executor to %I with inherit true, set true',current_user); end $$;
grant create on schema public to hvac_identity_executor;
set local role hvac_identity_executor;
create function public.offline_workspace_context(p_organization_id uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare assignments uuid[]; entitlement hvac_private.workspace_plans;
begin
  -- Reuse the existing verified membership and assignment checks.
  assignments:=public.offline_assignment_ids(p_organization_id);
  select * into entitlement from hvac_private.workspace_plans where organization_id=p_organization_id;
  if not found then raise exception 'workspace_plan_unavailable' using errcode='22023'; end if;
  return jsonb_build_object('assignments',assignments,'plan',entitlement.plan,'planVersion',entitlement.version);
end $$;
revoke all on function public.offline_workspace_context(uuid) from public,anon,authenticated,service_role;
grant execute on function public.offline_workspace_context(uuid) to authenticated;
reset role;
revoke create on schema public from hvac_identity_executor;
do $$ begin execute format('revoke hvac_identity_executor from %I',current_user); end $$;
