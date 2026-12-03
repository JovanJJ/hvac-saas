-- Restrict invitations and reserve authority grants for a dedicated command.
do $$ begin execute format('grant hvac_identity_executor to %I with inherit true, set true',current_user); end $$;
grant create on schema public to hvac_identity_executor;
set local role hvac_identity_executor;

create or replace function public.create_workspace_invitation(p_organization_id uuid,p_operation_id uuid,p_email text,p_role text,p_token_hash text)
returns uuid language plpgsql security definer set search_path='' as $$
declare actor uuid:=hvac_private.require_verified_actor(); existing hvac_private.invitations; normalized_email text:=lower(btrim(p_email));
begin
  perform 1 from public.organizations where id=p_organization_id for update;
  if not hvac_private.has_workspace_role(p_organization_id,array['owner']) then raise exception 'workspace_access_denied' using errcode='42501'; end if;
  if p_operation_id is null or p_email is null or length(normalized_email)>254 or normalized_email !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$'
    or p_role is null or p_role not in ('coordinator','technician') or p_token_hash is null or p_token_hash !~ '^[a-f0-9]{64}$' then
    raise exception 'invalid_invitation' using errcode='22023';
  end if;
  select * into existing from hvac_private.invitations where id=p_operation_id;
  if found then
    if existing.organization_id<>p_organization_id or existing.created_by<>actor or existing.email<>normalized_email
      or existing.role<>p_role or existing.token_hash<>p_token_hash then raise exception 'operation_payload_conflict' using errcode='22023'; end if;
    if existing.revoked_at is not null or existing.expires_at<=now() then raise exception 'invitation_unavailable' using errcode='22023'; end if;
    return existing.id;
  end if;
  update hvac_private.invitations set revoked_at=now() where organization_id=p_organization_id and email=normalized_email and accepted_at is null and revoked_at is null;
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
  select * into invitation from hvac_private.invitations where token_hash=p_token_hash for update;
  if invitation.revoked_at is not null or invitation.expires_at<=now() then raise exception 'invitation_unavailable' using errcode='22023'; end if;
  if invitation.role='owner' and invitation.accepted_at is null then
    raise exception 'invitation_unavailable' using errcode='22023';
  end if;
  actor_email:=hvac_private.actor_email();
  if actor_email<>invitation.email then raise exception 'invitation_email_mismatch' using errcode='22023'; end if;
  if invitation.accepted_at is not null then
    if invitation.accepted_by<>actor or not hvac_private.has_workspace_role(target,array['owner','coordinator','technician']) then raise exception 'invitation_unavailable' using errcode='42501'; end if;
    return target;
  end if;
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
  update public.memberships set role=p_role,active=p_active,version=version+1 where id=member.id;
  insert into hvac_private.identity_events(organization_id,actor_id,event_type,subject_id) values(p_organization_id,actor,'membership_updated',member.id);
end $$;

create or replace function public.workspace_invitations(p_organization_id uuid)
returns table(id uuid,email text,role text,expires_at timestamptz,accepted_at timestamptz,revoked_at timestamptz)
language plpgsql stable security definer set search_path='' as $$
begin
  perform hvac_private.require_verified_actor();
  if not hvac_private.has_workspace_role(p_organization_id,array['owner']) then raise exception 'workspace_access_denied' using errcode='42501'; end if;
  return query select i.id,i.email,i.role,i.expires_at,i.accepted_at,i.revoked_at from hvac_private.invitations i where i.organization_id=p_organization_id
    and (i.role<>'owner' or i.accepted_at is not null or i.created_by=hvac_private.request_actor_id())
    order by i.created_at desc,i.id;
end $$;

create function public.promote_workspace_owner(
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

revoke all on function public.promote_workspace_owner(uuid,uuid,integer,boolean) from public,anon,authenticated,service_role;
grant execute on function public.promote_workspace_owner(uuid,uuid,integer,boolean) to authenticated;
reset role;
revoke create on schema public from hvac_identity_executor;
do $$ begin execute format('revoke hvac_identity_executor from %I',current_user); end $$;
