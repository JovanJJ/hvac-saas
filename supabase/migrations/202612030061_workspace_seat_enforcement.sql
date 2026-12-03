-- This private aggregate is owned by the migration role, which can read Auth emails.
-- The command executor receives only counts and flags for one company and email.
create function hvac_private.workspace_seat_usage(target uuid, target_email text default null)
returns table(active_count integer, reserved_count integer, already_active boolean, worker_email boolean)
language sql security definer set search_path='' as $$
  with input as (
    select lower(btrim(target_email)) as email, clock_timestamp() as checked_at
  ), worker as (
    select w.user_id, lower(btrim(u.email)) as email
    from hvac_private.pdf_worker_identity w join auth.users u on u.id=w.user_id
  ), staff as (
    select lower(btrim(u.email)) as email
    from public.memberships m join auth.users u on u.id=m.user_id
    where m.organization_id=target and m.active
      and not exists (select 1 from worker w where w.user_id=m.user_id)
  )
  select (select count(*)::integer from staff),
    (select count(distinct lower(btrim(i.email)))::integer from hvac_private.invitations i
     where i.organization_id=target and i.role in ('technician','coordinator')
       and i.accepted_at is null and i.revoked_at is null and i.expires_at>input.checked_at
       and lower(btrim(i.email)) is distinct from input.email
       and not exists (select 1 from staff s where s.email=lower(btrim(i.email)))
       and not exists (select 1 from worker w where w.email=lower(btrim(i.email)))),
    exists (select 1 from staff s where s.email=input.email),
    exists (select 1 from worker w where w.email=input.email)
  from input;
$$;
revoke all on function hvac_private.workspace_seat_usage(uuid,text) from public,anon,authenticated,service_role;
grant execute on function hvac_private.workspace_seat_usage(uuid,text) to hvac_identity_executor;

do $$ begin execute format('grant hvac_identity_executor to %I with inherit true, set true',current_user); end $$;
grant create on schema public,hvac_private to hvac_identity_executor;
set local role hvac_identity_executor;

create function hvac_private.require_tim(target uuid) returns integer
language plpgsql stable set search_path='' as $$
declare capacity integer;
begin
  select seat_limit into capacity from hvac_private.workspace_plans
    where organization_id=target and plan='tim';
  if not found then raise exception 'tim_plan_required' using errcode='42501'; end if;
  return capacity;
end $$;

-- Caller has already locked the organization and authorized the mutation.
-- An existing reservation for this email converts to an active seat on acceptance or reactivation.
create function hvac_private.require_workspace_seat(target uuid, target_email text) returns void
language plpgsql set search_path='' as $$
declare capacity integer:=hvac_private.require_tim(target); usage record;
begin
  select * into usage from hvac_private.workspace_seat_usage(target,target_email);
  if nullif(btrim(target_email),'') is null or usage.worker_email then
    raise exception 'invalid_member' using errcode='22023';
  end if;
  if not usage.already_active and usage.active_count+usage.reserved_count>=capacity then
    raise exception 'workspace_capacity_reached' using errcode='PT409';
  end if;
end $$;

revoke all on function hvac_private.require_tim(uuid),hvac_private.require_workspace_seat(uuid,text)
  from public,anon,authenticated,service_role;

create function public.workspace_seats(p_organization_id uuid)
returns table(active_count integer,reserved_count integer,free_count integer,seat_limit integer)
language plpgsql security definer set search_path='' as $$
declare capacity integer;
begin
  perform hvac_private.require_verified_actor();
  if not hvac_private.has_workspace_role(p_organization_id,array['owner']) then
    raise exception 'workspace_access_denied' using errcode='42501';
  end if;
  capacity:=hvac_private.require_tim(p_organization_id);
  return query select u.active_count,u.reserved_count,
    greatest(0,capacity-u.active_count-u.reserved_count),capacity
  from hvac_private.workspace_seat_usage(p_organization_id) u;
end $$;
revoke all on function public.workspace_seats(uuid) from public,anon,authenticated,service_role;
grant execute on function public.workspace_seats(uuid) to authenticated;

create or replace function public.create_workspace_invitation(p_organization_id uuid,p_operation_id uuid,p_email text,p_role text,p_token_hash text)
returns uuid language plpgsql security definer set search_path='' as $$
declare actor uuid:=hvac_private.require_verified_actor(); existing hvac_private.invitations; normalized_email text:=lower(btrim(p_email));
begin
  perform 1 from public.organizations where id=p_organization_id for update;
  if not hvac_private.has_workspace_role(p_organization_id,array['owner']) then raise exception 'workspace_access_denied' using errcode='42501'; end if;
  perform hvac_private.require_tim(p_organization_id);
  if p_operation_id is null or p_email is null or length(normalized_email)>254 or normalized_email !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$'
    or p_role is null or p_role not in ('coordinator','technician') or p_token_hash is null or p_token_hash !~ '^[a-f0-9]{64}$' then
    raise exception 'invalid_invitation' using errcode='22023';
  end if;
  select * into existing from hvac_private.invitations where id=p_operation_id;
  if found then
    if existing.organization_id<>p_organization_id or existing.created_by<>actor or existing.email<>normalized_email
      or existing.role<>p_role or existing.token_hash<>p_token_hash then raise exception 'operation_payload_conflict' using errcode='22023'; end if;
    if existing.revoked_at is not null or existing.expires_at<=clock_timestamp() then raise exception 'invitation_unavailable' using errcode='22023'; end if;
    return existing.id;
  end if;
  perform hvac_private.require_workspace_seat(p_organization_id,normalized_email);
  update hvac_private.invitations set revoked_at=now() where organization_id=p_organization_id and lower(btrim(email))=normalized_email and accepted_at is null and revoked_at is null;
  insert into hvac_private.invitations(id,organization_id,email,role,token_hash,created_by)
    values(p_operation_id,p_organization_id,normalized_email,p_role,p_token_hash,actor);
  insert into hvac_private.identity_events(organization_id,actor_id,event_type,subject_id) values(p_organization_id,actor,'invitation_created',p_operation_id);
  return p_operation_id;
end $$;

create or replace function public.lookup_workspace_invitation(p_token_hash text)
returns table(workspace_name text,role text,expires_at timestamptz,accepted boolean)
language sql stable security definer set search_path='' as $$
  select o.display_name,i.role,i.expires_at,i.accepted_at is not null from hvac_private.invitations i
    join public.organizations o on o.id=i.organization_id
  join hvac_private.workspace_plans p on p.organization_id=i.organization_id and p.plan='tim'
  where i.token_hash=p_token_hash and i.revoked_at is null and i.expires_at>now()
    and ((i.accepted_at is null and i.role<>'owner') or i.accepted_by=hvac_private.request_actor_id());
$$;

create or replace function public.accept_workspace_invitation(p_token_hash text) returns uuid
language plpgsql security definer set search_path='' as $$
declare actor uuid:=hvac_private.require_verified_actor(); invitation hvac_private.invitations; target uuid; actor_email text;
begin
  select organization_id into target from hvac_private.invitations where token_hash=p_token_hash;
  if target is null then raise exception 'invitation_unavailable' using errcode='22023'; end if;
  perform 1 from public.organizations where id=target for update;
  perform hvac_private.require_tim(target);
  select * into invitation from hvac_private.invitations where token_hash=p_token_hash for update;
  if invitation.revoked_at is not null or invitation.expires_at<=clock_timestamp() then raise exception 'invitation_unavailable' using errcode='22023'; end if;
  if invitation.role='owner' and invitation.accepted_at is null then
    raise exception 'invitation_unavailable' using errcode='22023';
  end if;
  actor_email:=hvac_private.actor_email();
  if actor_email is distinct from lower(btrim(invitation.email)) then raise exception 'invitation_email_mismatch' using errcode='22023'; end if;
  if invitation.accepted_at is not null then
    if invitation.accepted_by<>actor or not hvac_private.has_workspace_role(target,array['owner','coordinator','technician']) then raise exception 'invitation_unavailable' using errcode='42501'; end if;
    return target;
  end if;
  perform hvac_private.require_workspace_seat(target,actor_email);
  insert into public.memberships(organization_id,user_id,role) values(target,actor,invitation.role)
    on conflict(organization_id,user_id) do update set
      role=case when public.memberships.active then public.memberships.role else excluded.role end,
      active=true,version=public.memberships.version+case when public.memberships.active then 0 else 1 end;
  update hvac_private.invitations set accepted_at=now(),accepted_by=actor where id=invitation.id;
  insert into hvac_private.identity_events(organization_id,actor_id,event_type,subject_id) values(target,actor,'invitation_accepted',invitation.id);
  return target;
end $$;

create or replace function public.update_workspace_member(p_organization_id uuid,p_membership_id uuid,p_role text,p_active boolean,p_version integer) returns void
language plpgsql security definer set search_path='' as $$
declare actor uuid:=hvac_private.require_verified_actor(); member public.memberships;
begin
  -- Serialize all authority changes within an organization before checking the actor again.
  perform 1 from public.organizations where id=p_organization_id for update;
  if not hvac_private.has_workspace_role(p_organization_id,array['owner']) then raise exception 'workspace_access_denied' using errcode='42501'; end if;
  perform hvac_private.require_tim(p_organization_id);
  select * into member from public.memberships where id=p_membership_id and organization_id=p_organization_id for update;
  if not found then raise exception 'membership_unavailable' using errcode='22023'; end if;
  if p_version is null or member.version<>p_version then raise exception 'stale_membership' using errcode='PT409'; end if;
  if p_role is null or p_role not in ('owner','coordinator','technician') or p_active is null then raise exception 'invalid_member' using errcode='22023'; end if;
  if p_role='owner' and (member.role<>'owner' or (p_active and not member.active)) then
    raise exception 'explicit_owner_promotion_required' using errcode='22023';
  end if;
  if member.active and member.role='owner' and (not p_active or p_role<>'owner')
    and not exists(select 1 from public.memberships where organization_id=p_organization_id and id<>member.id and active and role='owner') then
    raise exception 'last_active_owner' using errcode='22023';
  end if;
  if p_active and not member.active then
    perform hvac_private.require_workspace_seat(p_organization_id, (
      select u.email from hvac_private.workspace_emails(p_organization_id) u where u.user_id=member.user_id
    ));
  end if;
  update public.memberships set role=p_role,active=p_active,version=version+1 where id=member.id;
  insert into hvac_private.identity_events(organization_id,actor_id,event_type,subject_id) values(p_organization_id,actor,'membership_updated',member.id);
end $$;

create or replace function public.revoke_workspace_invitation(p_organization_id uuid,p_invitation_id uuid) returns void
language plpgsql security definer set search_path='' as $$
declare actor uuid:=hvac_private.require_verified_actor();
begin
  perform 1 from public.organizations where id=p_organization_id for update;
  if not hvac_private.has_workspace_role(p_organization_id,array['owner']) then raise exception 'workspace_access_denied' using errcode='42501'; end if;
  perform hvac_private.require_tim(p_organization_id);
  if not exists(select 1 from hvac_private.invitations where id=p_invitation_id and organization_id=p_organization_id) then
    raise exception 'invitation_unavailable' using errcode='22023';
  end if;
  update hvac_private.invitations set revoked_at=now() where id=p_invitation_id and revoked_at is null;
  if found then insert into hvac_private.identity_events(organization_id,actor_id,event_type,subject_id) values(p_organization_id,actor,'invitation_revoked',p_invitation_id); end if;
end $$;

create or replace function public.promote_workspace_owner(
  p_organization_id uuid, p_membership_id uuid, p_version integer, p_confirmed boolean
) returns void language plpgsql security definer set search_path='' as $$
declare
  actor uuid := hvac_private.require_verified_actor();
  member public.memberships;
begin
  perform 1 from public.organizations where id=p_organization_id for update;
  if not hvac_private.has_workspace_role(p_organization_id,array['owner']) then
    raise exception 'workspace_access_denied' using errcode='42501';
  end if;
  perform hvac_private.require_tim(p_organization_id);
  if p_confirmed is distinct from true then
    raise exception 'owner_promotion_confirmation_required' using errcode='22023';
  end if;
  select * into member from public.memberships
    where id=p_membership_id and organization_id=p_organization_id for update;
  if not found or not member.active or member.role='owner' then
    raise exception 'membership_unavailable' using errcode='22023';
  end if;
  if p_version is null or member.version<>p_version then
    raise exception 'stale_membership' using errcode='PT409';
  end if;
  update public.memberships set role='owner',version=version+1 where id=member.id;
  insert into hvac_private.identity_events(organization_id,actor_id,event_type,subject_id)
    values(p_organization_id,actor,'membership_promoted_to_owner',member.id);
end $$;
reset role;
revoke create on schema public,hvac_private from hvac_identity_executor;
do $$ begin execute format('revoke hvac_identity_executor from %I',current_user); end $$;
