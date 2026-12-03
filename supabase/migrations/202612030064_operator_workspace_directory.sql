-- Directory data is projected inside SQL. The operator role has no raw table access.
create function hvac_operator.workspace_directory_plan(target uuid) returns jsonb
language sql set search_path='' as $$
  select jsonb_build_object('plan',p.plan,'seat_limit',p.seat_limit,
    'used_seats',s.active_count,'reserved_seats',s.reserved_count)
  from hvac_private.workspace_plans p
  cross join lateral hvac_private.workspace_seat_usage(p.organization_id) s
  where p.organization_id=target;
$$;
revoke all on function hvac_operator.workspace_directory_plan(uuid)
  from public,anon,authenticated,service_role,hvac_enrollment_operator;

create function hvac_operator.directory_accounts(query text, after_id uuid default null)
returns table(id uuid,email text,email_confirmed_at timestamptz,created_at timestamptz,memberships jsonb,enrollment jsonb)
language plpgsql security definer set search_path='' as $$
declare needle text:=lower(btrim(query));
begin
  if needle is null or length(needle) not between 1 and 254 then
    raise exception 'invalid_directory_query' using errcode='22023';
  end if;
  return query
  with matched as materialized (
    select u.id,u.email,u.email_confirmed_at,u.created_at
    from auth.users u
    where (after_id is null or u.id>after_id)
      and (u.id::text=needle or strpos(lower(u.email),needle)>0)
      and not exists (select 1 from hvac_private.pdf_worker_identity w where w.user_id=u.id)
    order by u.id limit 26
  )
  select u.id,u.email::text,u.email_confirmed_at,u.created_at,
    coalesce((
      select jsonb_agg(jsonb_build_object(
        'organization_id',o.id,'company',o.display_name,'role',m.role,'active',m.active,
        'entitlement',hvac_operator.workspace_directory_plan(o.id)
      ) order by o.id)
      from public.memberships m join public.organizations o on o.id=m.organization_id
      where m.user_id=u.id
    ),'[]'::jsonb),
    (select jsonb_build_object('id',r.id,'state',r.state,'requested_plan',r.plan,'organization_id',r.organization_id)
     from hvac_private.workspace_enrollments r where r.applicant_id=u.id
     order by (r.state='pending') desc,r.created_at desc,r.id desc limit 1)
  from matched u order by u.id;
end $$;

create function hvac_operator.directory_workspaces(query text, after_id uuid default null)
returns table(id uuid,name text,entitlement jsonb,memberships jsonb,enrollment jsonb)
language plpgsql security definer set search_path='' as $$
declare needle text:=lower(btrim(query));
begin
  if needle is null or length(needle) not between 1 and 120 then
    raise exception 'invalid_directory_query' using errcode='22023';
  end if;
  return query
  with matched as materialized (
    select o.id,o.display_name
    from public.organizations o
    where (after_id is null or o.id>after_id)
      and (o.id::text=needle or strpos(lower(o.display_name),needle)>0)
    order by o.id limit 26
  )
  select o.id,o.display_name,hvac_operator.workspace_directory_plan(o.id),
    coalesce((
      select jsonb_agg(jsonb_build_object(
        'account_id',u.id,'email',u.email,'email_confirmed_at',u.email_confirmed_at,
        'created_at',u.created_at,'role',m.role,'active',m.active
      ) order by u.id)
      from public.memberships m join auth.users u on u.id=m.user_id
      where m.organization_id=o.id
        and not exists (select 1 from hvac_private.pdf_worker_identity w where w.user_id=u.id)
    ),'[]'::jsonb),
    (select jsonb_build_object('id',r.id,'state',r.state,'requested_plan',r.plan)
     from hvac_private.workspace_enrollments r where r.organization_id=o.id)
  from matched o order by o.id;
end $$;

revoke all on function hvac_operator.directory_accounts(text,uuid),hvac_operator.directory_workspaces(text,uuid)
  from public,anon,authenticated,service_role;
grant execute on function hvac_operator.directory_accounts(text,uuid),hvac_operator.directory_workspaces(text,uuid)
  to hvac_enrollment_operator;
