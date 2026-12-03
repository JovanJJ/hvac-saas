create role hvac_enrollment_operator nologin;
grant usage on schema hvac_operator to hvac_enrollment_operator;

create table hvac_private.workspace_enrollments (
  id uuid primary key,
  applicant_id uuid not null references auth.users(id),
  name text not null check (length(btrim(name)) between 1 and 120),
  time_zone text not null,
  plan text not null check (plan in ('solo','tim')),
  state text not null default 'pending' check (state in ('pending','approved','declined')),
  created_at timestamptz not null default clock_timestamp(),
  decided_at timestamptz,
  decided_by text,
  organization_id uuid unique references public.organizations(id),
  check (
    (state='pending' and decided_at is null and decided_by is null and organization_id is null)
    or (state='approved' and decided_at is not null and decided_by is not null and organization_id is not null)
    or (state='declined' and decided_at is not null and decided_by is not null and organization_id is null)
  )
);
create unique index workspace_enrollments_pending_applicant
  on hvac_private.workspace_enrollments(applicant_id) where state='pending';
create index workspace_enrollments_applicant_history
  on hvac_private.workspace_enrollments(applicant_id,created_at desc,id);
revoke all on hvac_private.workspace_enrollments from public,anon,authenticated,service_role,hvac_enrollment_operator;
grant select,insert on hvac_private.workspace_enrollments to hvac_identity_executor;

create function hvac_operator.pending_workspace_enrollments(after_id uuid default null)
returns table(id uuid, applicant_email text, name text, time_zone text, plan text, created_at timestamptz)
language sql stable security definer set search_path='' as $$
  select r.id,u.email::text,r.name,r.time_zone,r.plan,r.created_at
  from hvac_private.workspace_enrollments r join auth.users u on u.id=r.applicant_id
  where r.state='pending' and (after_id is null or r.id>after_id)
  order by r.id limit 50;
$$;

create function hvac_operator.decide_workspace_enrollment(request_id uuid, decision text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
  request hvac_private.workspace_enrollments;
  target uuid;
begin
  if decision is null or decision not in ('approved','declined') then
    raise exception 'invalid_enrollment_decision' using errcode='22023';
  end if;
  select * into request from hvac_private.workspace_enrollments where id=request_id for update;
  if not found then raise exception 'enrollment_unavailable' using errcode='22023'; end if;
  if request.state<>'pending' then
    if request.state<>decision then raise exception 'enrollment_already_decided' using errcode='PT409'; end if;
    return jsonb_build_object('state',request.state,'organization_id',request.organization_id,'replayed',true);
  end if;

  if decision='approved' then
    if not exists(select 1 from auth.users u where u.id=request.applicant_id and u.email_confirmed_at is not null) then
      raise exception 'applicant_unavailable' using errcode='22023';
    end if;
    insert into public.organizations(display_name,time_zone) values(request.name,request.time_zone)
      returning id into target;
    if request.plan='tim' then
      update hvac_private.workspace_plans set plan='tim',seat_limit=5 where organization_id=target;
    end if;
    insert into public.memberships(organization_id,user_id,role) values(target,request.applicant_id,'owner');

  end if;

  update hvac_private.workspace_enrollments
    set state=decision,organization_id=target,decided_at=clock_timestamp(),decided_by=session_user
    where id=request_id;
  return jsonb_build_object('state',decision,'organization_id',target,'replayed',false);
end $$;
revoke all on function hvac_operator.pending_workspace_enrollments(uuid),
  hvac_operator.decide_workspace_enrollment(uuid,text) from public,anon,authenticated,service_role;
grant execute on function hvac_operator.pending_workspace_enrollments(uuid),
  hvac_operator.decide_workspace_enrollment(uuid,text) to hvac_enrollment_operator;

do $$ begin execute format('grant hvac_identity_executor to %I with inherit true, set true',current_user);end $$;
grant create on schema public to hvac_identity_executor;
set local role hvac_identity_executor;

-- Disable the legacy signature even for a replay of a pre-pilot creation.
create or replace function public.create_workspace(p_operation_id uuid,p_name text,p_time_zone text)
returns uuid language plpgsql security definer set search_path='' as $$
begin
  raise exception 'workspace_approval_required' using errcode='42501';
end $$;
revoke all on function public.create_workspace(uuid,text,text) from public,anon,authenticated,service_role;

create function public.request_workspace_enrollment(p_id uuid,p_name text,p_time_zone text,p_plan text)
returns uuid language plpgsql security definer set search_path='' as $$
declare
  actor uuid:=hvac_private.require_verified_actor();
  requested_name text:=btrim(p_name);
  prior hvac_private.workspace_enrollments;
begin
  if p_id is null or requested_name is null or length(requested_name) not between 1 and 120
    or p_time_zone is null or length(p_time_zone)>80
    or not exists(select 1 from pg_catalog.pg_timezone_names z where z.name=p_time_zone)
    or p_plan is null or p_plan not in ('solo','tim') then
    raise exception 'invalid_workspace_enrollment' using errcode='22023';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(actor::text,0));
  select * into prior from hvac_private.workspace_enrollments where id=p_id;
  if found then
    if prior.applicant_id<>actor or prior.name<>requested_name or prior.time_zone<>p_time_zone or prior.plan<>p_plan then
      raise exception 'enrollment_request_conflict' using errcode='PT409';
    end if;
    return prior.id;
  end if;
  select * into prior from hvac_private.workspace_enrollments where applicant_id=actor and state='pending';
  if found then
    if prior.name=requested_name and prior.time_zone=p_time_zone and prior.plan=p_plan then return prior.id; end if;
    raise exception 'enrollment_already_pending' using errcode='PT409';
  end if;
  insert into hvac_private.workspace_enrollments(id,applicant_id,name,time_zone,plan)
    values(p_id,actor,requested_name,p_time_zone,p_plan);
  return p_id;
end $$;

create function public.my_workspace_enrollments()
returns table(id uuid,name text,time_zone text,plan text,state text,organization_id uuid,created_at timestamptz)
language plpgsql stable security definer set search_path='' as $$
declare actor uuid:=hvac_private.require_verified_actor();
begin
  return query select r.id,r.name,r.time_zone,r.plan,r.state,r.organization_id,r.created_at
    from hvac_private.workspace_enrollments r where r.applicant_id=actor
    order by (r.state='pending') desc,r.created_at desc,r.id limit 50;
end $$;
revoke all on function public.request_workspace_enrollment(uuid,text,text,text),
  public.my_workspace_enrollments() from public,anon,authenticated,service_role;
grant execute on function public.request_workspace_enrollment(uuid,text,text,text),
  public.my_workspace_enrollments() to authenticated;
reset role;
revoke create on schema public from hvac_identity_executor;
do $$ begin execute format('revoke hvac_identity_executor from %I',current_user);end $$;
