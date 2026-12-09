alter table hvac_private.invitation_mail
 add column attempts integer not null default 0,
 add column available_at timestamptz not null default now(),
 add column provider_reference text;
update hvac_private.invitation_mail set attempts=1 where state in ('sending','accepted','failed','unknown');
create index invitation_mail_queue on hvac_private.invitation_mail (available_at,created_at) where state='queued';
create index invitation_mail_cooldown on hvac_private.invitation_mail (organization_id,created_at desc);

do $$ begin execute format('grant hvac_identity_executor to %I with inherit true, set true',current_user); end $$;
grant create on schema public to hvac_identity_executor;
set local role hvac_identity_executor;

create or replace function public.create_emailed_invitation(p_organization_id uuid,p_operation_id uuid,p_email text,p_role text,p_token_hash text,p_envelope text)
returns uuid language plpgsql security definer set search_path='' as $$
declare target uuid; actor uuid:=hvac_private.require_verified_actor();
begin
 perform 1 from public.organizations where id=p_organization_id for update;
 if not hvac_private.has_workspace_role(p_organization_id,array['owner']) then raise exception 'workspace_access_denied' using errcode='42501'; end if;
 perform hvac_private.require_tim(p_organization_id);
 if p_envelope is null or length(p_envelope) not between 90 and 256 or p_envelope !~ '^[A-Za-z0-9_-]+$' then
   raise exception 'invalid_mail_envelope' using errcode='22023';
 end if;
 if not exists(select 1 from hvac_private.invitation_mail where invitation_id=p_operation_id and organization_id=p_organization_id) and exists(
   select 1 from hvac_private.invitation_mail m join hvac_private.invitations i on i.id=m.invitation_id
   where m.organization_id=p_organization_id and i.email=lower(btrim(p_email))
     and m.created_at>clock_timestamp()-interval '60 seconds'
 ) then raise exception 'invitation_mail_cooldown' using errcode='PT409'; end if;
 target:=public.create_workspace_invitation(p_organization_id,p_operation_id,p_email,p_role,p_token_hash);
 if not exists(select 1 from hvac_private.invitations where id=target and accepted_at is null) then
   raise exception 'invitation_unavailable' using errcode='22023';
 end if;
 insert into hvac_private.invitation_mail(invitation_id,organization_id,actor_id,envelope,expires_at)
 values(target,p_organization_id,actor,p_envelope,now()+interval '30 minutes')
 on conflict(invitation_id) do nothing;
 return target;
end $$;

create function public.replace_team_invitation(p_organization_id uuid,p_source_id uuid,p_operation_id uuid,p_role text,p_token_hash text,p_envelope text default null)
returns uuid language plpgsql security definer set search_path='' as $$
declare previous hvac_private.invitations; actor uuid:=hvac_private.require_verified_actor();
begin
 perform 1 from public.organizations where id=p_organization_id for update;
 if not hvac_private.has_workspace_role(p_organization_id,array['owner']) then raise exception 'workspace_access_denied' using errcode='42501'; end if;
 perform hvac_private.require_tim(p_organization_id);
 select * into previous from hvac_private.invitations where id=p_source_id and organization_id=p_organization_id;
 if not found or previous.accepted_at is not null or (previous.role='owner' and previous.created_by<>actor)
   or exists(select 1 from hvac_private.invitations i
      where i.organization_id=p_organization_id and i.email=previous.email and i.id<>p_operation_id
        and (i.created_at,i.id)>(previous.created_at,previous.id)) then
   raise exception 'invitation_unavailable' using errcode='22023';
 end if;
 if p_envelope is not null then
   return public.create_emailed_invitation(p_organization_id,p_operation_id,previous.email,p_role,p_token_hash,p_envelope);
 end if;
 return public.create_workspace_invitation(p_organization_id,p_operation_id,previous.email,p_role,p_token_hash);
end $$;

create function public.workspace_invitation_delivery(p_organization_id uuid)
returns table(invitation_id uuid,state text,attempts integer,retry_at timestamptz,cooldown_until timestamptz)
language plpgsql stable security definer set search_path='' as $$
begin
 perform hvac_private.require_verified_actor();
 if not hvac_private.has_workspace_role(p_organization_id,array['owner']) then raise exception 'workspace_access_denied' using errcode='42501'; end if;
 perform hvac_private.require_tim(p_organization_id);
 return query select m.invitation_id,
   case when m.state='sending' and m.lease_until<=now() then 'unknown'
     when m.state='queued' and (m.expires_at<=now() or i.expires_at<=now()
       or i.revoked_at is not null or i.accepted_at is not null) then 'expired'
     else m.state end,
   m.attempts, case when m.state='queued' and m.attempts>0 then m.available_at end,
   m.created_at+interval '60 seconds'
 from hvac_private.invitation_mail m join hvac_private.invitations i on i.id=m.invitation_id
 where m.organization_id=p_organization_id;
end $$;

revoke all on function public.replace_team_invitation(uuid,uuid,uuid,text,text,text), public.workspace_invitation_delivery(uuid) from public,anon,authenticated,service_role;
grant execute on function public.replace_team_invitation(uuid,uuid,uuid,text,text,text), public.workspace_invitation_delivery(uuid) to authenticated;
reset role;
revoke create on schema public from hvac_identity_executor;
do $$ begin execute format('revoke hvac_identity_executor from %I',current_user); end $$;

-- Invalid jobs are purged without exposing their encrypted payload to the sender.
create or replace function hvac_mail.claim_invitation() returns jsonb
language plpgsql security definer set search_path='' as $$
declare job hvac_private.invitation_mail;
begin
 update hvac_private.invitation_mail
 set state='unknown',envelope=null,lease=null,lease_until=null,finished_at=clock_timestamp()
 where state='sending' and lease_until<=clock_timestamp();
 update hvac_private.invitation_mail m set state='expired',envelope=null,finished_at=clock_timestamp()
 where m.state='queued' and (m.expires_at<=clock_timestamp() or not exists(
   select 1 from hvac_private.invitations i join hvac_private.workspace_plans p on p.organization_id=i.organization_id and p.plan='tim'
   where i.id=m.invitation_id and i.organization_id=m.organization_id and i.role in ('coordinator','technician')
     and i.revoked_at is null and i.accepted_at is null and i.expires_at>clock_timestamp()
 ));
 select * into job from hvac_private.invitation_mail
 where state='queued' and available_at<=clock_timestamp() and expires_at>clock_timestamp() and attempts<3
 order by available_at,created_at,invitation_id limit 1 for update skip locked;
 if not found then return null; end if;
 update hvac_private.invitation_mail set state='sending',lease=gen_random_uuid(),
   lease_until=clock_timestamp()+interval '2 minutes', attempts=attempts+1
 where invitation_id=job.invitation_id returning lease into job.lease;
 return jsonb_build_object('id',job.invitation_id,'lease',job.lease);
end $$;

create function hvac_mail.prepare_invitation(target uuid, claim uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare org uuid; result jsonb;
begin
 select organization_id into org from hvac_private.invitation_mail where invitation_id=target and lease=claim and state='sending';
 if not found then return null; end if;
 perform 1 from public.organizations where id=org for update;
 select jsonb_build_object('organizationId',org,'email',i.email,'company',o.display_name,'role',i.role,
   'inviteExpiresAt',i.expires_at,'digest',i.token_hash,'envelope',m.envelope)
 into result from hvac_private.invitation_mail m join hvac_private.invitations i on i.id=m.invitation_id
 join public.organizations o on o.id=org join hvac_private.workspace_plans p on p.organization_id=org and p.plan='tim'
 where m.invitation_id=target and m.lease=claim and m.state='sending'
   and m.expires_at>clock_timestamp() and m.lease_until>clock_timestamp()
   and i.organization_id=org and i.role in ('coordinator','technician')
   and i.revoked_at is null and i.accepted_at is null and i.expires_at>clock_timestamp()
 for update of m;
 if result is null then
   update hvac_private.invitation_mail set state='expired',envelope=null,lease=null,lease_until=null,finished_at=clock_timestamp()
   where invitation_id=target and lease=claim and state='sending' and lease_until>clock_timestamp();
 end if;
 return result;
end $$;

drop function hvac_mail.finish_invitation(uuid,uuid,text);
create function hvac_mail.finish_invitation(target uuid,claim uuid,outcome text,reference text default null) returns text
language plpgsql security definer set search_path='' as $$
declare job hvac_private.invitation_mail; next_attempt timestamptz;
begin
 if outcome is null or outcome not in ('accepted','failed','unknown','retry') then
   raise exception 'invalid_mail_outcome' using errcode='22023';
 end if;
 select * into job from hvac_private.invitation_mail
 where invitation_id=target and state='sending' and lease=claim and lease_until>clock_timestamp() for update;
 if not found then return 'lease_lost'; end if;
 if outcome='retry' then
   next_attempt:=clock_timestamp()+make_interval(secs=>10*job.attempts);
   if job.attempts<3 and next_attempt<job.expires_at then
     update hvac_private.invitation_mail set state='queued',available_at=next_attempt,lease=null,lease_until=null
     where invitation_id=target;
     return 'queued';
   end if;
   outcome:='failed';
 end if;
 update hvac_private.invitation_mail set state=outcome,envelope=null,lease=null,lease_until=null,finished_at=clock_timestamp(),
   provider_reference=case when outcome='accepted' then left(reference,255) end
 where invitation_id=target;
 return outcome;
end $$;
revoke all on function hvac_mail.prepare_invitation(uuid,uuid),hvac_mail.finish_invitation(uuid,uuid,text,text) from public,anon,authenticated,service_role;
grant execute on function hvac_mail.prepare_invitation(uuid,uuid),hvac_mail.finish_invitation(uuid,uuid,text,text) to hvac_invitation_sender;
