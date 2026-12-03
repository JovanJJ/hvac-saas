create table hvac_private.operator_console_accounts (
  user_id uuid primary key references auth.users(id) on delete cascade,
  enabled boolean not null default true,
  provisioned_at timestamptz not null default clock_timestamp()
);
revoke all on hvac_private.operator_console_accounts from public,anon,authenticated,service_role,hvac_enrollment_operator,hvac_plan_operator;

create function public.operator_console_access() returns text
language plpgsql stable security definer set search_path='' as $$
declare
  actor uuid:=hvac_private.require_verified_actor();
  claims jsonb:=auth.jwt();
begin
  if not exists(select 1 from hvac_private.operator_console_accounts o where o.user_id=actor and o.enabled)
    or exists(select 1 from public.memberships m where m.user_id=actor and m.active)
    or exists(select 1 from hvac_private.pdf_worker_identity w where w.user_id=actor) then
    return 'denied';
  end if;
  if claims->>'aal'='aal2' and exists (
    select 1 from auth.sessions s where s.id::text=claims->>'session_id' and s.user_id=actor
      and s.aal='aal2' and (s.not_after is null or s.not_after>now())
  ) and exists (
    select 1 from auth.mfa_factors f where f.user_id=actor and f.status='verified' and f.factor_type='totp'
  ) then
    return 'ready';
  end if;
  return 'mfa_required';
end $$;

create function hvac_operator.require_console_operator() returns uuid
language plpgsql stable set search_path='' as $$
begin
  if public.operator_console_access()<>'ready' then
    raise exception 'operator_mfa_required' using errcode='42501';
  end if;
  return hvac_private.require_verified_actor();
end $$;
revoke all on function hvac_operator.require_console_operator() from public,anon,authenticated,service_role,hvac_enrollment_operator;
create function hvac_operator.decide_workspace_enrollment_as(request_id uuid, decision text, operator_actor text,
  expected_email text default null, expected_name text default null, expected_plan text default null)
returns jsonb language plpgsql set search_path='' as $$
declare
  request hvac_private.workspace_enrollments;
  target uuid;
begin
  if decision is null or decision not in ('approved','declined') then
    raise exception 'invalid_enrollment_decision' using errcode='22023';
  end if;
  select * into request from hvac_private.workspace_enrollments where id=request_id for update;
  if not found then raise exception 'enrollment_unavailable' using errcode='22023'; end if;
  if expected_email is not null and (
    expected_name is distinct from request.name or expected_plan is distinct from request.plan
    or expected_email is distinct from (select u.email::text from auth.users u where u.id=request.applicant_id)
  ) then
    raise exception 'enrollment_confirmation_changed' using errcode='PT409';
  end if;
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
    set state=decision,organization_id=target,decided_at=clock_timestamp(),decided_by=operator_actor
    where id=request_id;
  return jsonb_build_object('state',decision,'organization_id',target,'replayed',false);
end $$;
revoke all on function hvac_operator.decide_workspace_enrollment_as(uuid,text,text,text,text,text)
  from public,anon,authenticated,service_role,hvac_enrollment_operator;

-- CLI and console share one locked decision. Each supplies its own authenticated actor.
create or replace function hvac_operator.decide_workspace_enrollment(request_id uuid, decision text)
returns jsonb language sql security definer set search_path='' as $$
  select hvac_operator.decide_workspace_enrollment_as(request_id,decision,session_user);
$$;

create function public.operator_console_directory(kind text, search text, after_id uuid default null)
returns jsonb language plpgsql security definer set search_path='' as $$
begin
  perform hvac_operator.require_console_operator();
  if kind='accounts' then
    return (select coalesce(jsonb_agg(to_jsonb(row) order by row.id),'[]'::jsonb)
      from hvac_operator.directory_accounts(search,after_id) row);
  elsif kind='companies' then
    return (select coalesce(jsonb_agg(to_jsonb(row) order by row.id),'[]'::jsonb)
      from hvac_operator.directory_workspaces(search,after_id) row);
  end if;
  raise exception 'invalid_directory_kind' using errcode='22023';
end $$;

create function public.operator_console_requests(view_name text, after_id uuid default null, request_id uuid default null)
returns table(id uuid, applicant_email text, name text, time_zone text, plan text, state text,
  created_at timestamptz, decided_at timestamptz, decided_by text, organization_id uuid)
language plpgsql stable security definer set search_path='' as $$
begin
  perform hvac_operator.require_console_operator();
  if view_name is null or view_name not in ('pending','history','detail') then
    raise exception 'invalid_request_view' using errcode='22023';
  end if;
  return query
    select r.id,u.email::text,r.name,r.time_zone,r.plan,r.state,r.created_at,r.decided_at,r.decided_by,r.organization_id
    from hvac_private.workspace_enrollments r join auth.users u on u.id=r.applicant_id
    where ((view_name='pending' and r.state='pending') or
      (view_name='history' and r.state<>'pending') or (view_name='detail' and r.id=request_id))
      and (after_id is null or r.id>after_id)
    order by r.id limit 26;
end $$;

create function public.operator_console_decide(request_id uuid, decision text, confirmation boolean,
  applicant_email text, company_name text, requested_plan text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare actor uuid:=hvac_operator.require_console_operator();
begin
  if confirmation is distinct from true or applicant_email is null or company_name is null or requested_plan is null then
    raise exception 'confirmation_required' using errcode='22023';
  end if;
  return hvac_operator.decide_workspace_enrollment_as(request_id,decision,'auth:'||actor::text,
    applicant_email,company_name,requested_plan);
end $$;

revoke all on function public.operator_console_access(),public.operator_console_directory(text,text,uuid),
  public.operator_console_requests(text,uuid,uuid),public.operator_console_decide(uuid,text,boolean,text,text,text)
  from public,anon,authenticated,service_role;
grant execute on function public.operator_console_access(),public.operator_console_directory(text,text,uuid),
  public.operator_console_requests(text,uuid,uuid),public.operator_console_decide(uuid,text,boolean,text,text,text)
  to authenticated;
