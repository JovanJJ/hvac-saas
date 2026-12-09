create role hvac_invitation_sender nologin;
create schema hvac_mail;
revoke all on schema hvac_mail from public,anon,authenticated,service_role;
grant usage on schema hvac_mail to hvac_invitation_sender;

create table hvac_private.invitation_mail (
 invitation_id uuid primary key references hvac_private.invitations(id) on delete cascade,
 organization_id uuid not null references public.organizations(id),
 actor_id uuid not null references auth.users(id),
 state text not null default 'queued' check (state in ('queued','sending','accepted','failed','unknown','expired')),
 envelope text,
 expires_at timestamptz not null,
 created_at timestamptz not null default now(),
 finished_at timestamptz,
 lease uuid,
 lease_until timestamptz
);
alter table hvac_private.invitation_mail enable row level security;
revoke all on hvac_private.invitation_mail from public,anon,authenticated,service_role;
grant select,insert on hvac_private.invitation_mail to hvac_identity_executor;
create policy executor_access on hvac_private.invitation_mail to hvac_identity_executor using (true) with check (true);

do $$ begin execute format('grant hvac_identity_executor to %I with inherit true, set true',current_user); end $$;
grant create on schema public to hvac_identity_executor;
set local role hvac_identity_executor;

create function public.create_emailed_invitation(p_organization_id uuid,p_operation_id uuid,p_email text,p_role text,p_token_hash text,p_envelope text)
returns uuid language plpgsql security definer set search_path='' as $$
declare target uuid; actor uuid:=hvac_private.require_verified_actor();
begin
 if p_envelope is null or length(p_envelope) not between 90 and 256 or p_envelope !~ '^[A-Za-z0-9_-]+$' then
   raise exception 'invalid_mail_envelope' using errcode='22023';
 end if;
 target:=public.create_workspace_invitation(p_organization_id,p_operation_id,p_email,p_role,p_token_hash);
 if not exists(select 1 from hvac_private.invitations where id=target and accepted_at is null) then
   raise exception 'invitation_unavailable' using errcode='22023';
 end if;
 insert into hvac_private.invitation_mail(invitation_id,organization_id,actor_id,envelope,expires_at)
 values(target,p_organization_id,actor,p_envelope,now()+interval '30 minutes')
 on conflict(invitation_id) do nothing;
 return target;
end $$;
revoke all on function public.create_emailed_invitation(uuid,uuid,text,text,text,text) from public,anon,authenticated,service_role;
grant execute on function public.create_emailed_invitation(uuid,uuid,text,text,text,text) to authenticated;

reset role;
revoke create on schema public from hvac_identity_executor;
do $$ begin execute format('revoke hvac_identity_executor from %I',current_user); end $$;

create function hvac_mail.claim_invitation() returns jsonb
language plpgsql security definer set search_path='' as $$
declare job hvac_private.invitation_mail; result jsonb;
begin
 update hvac_private.invitation_mail
 set state='unknown',envelope=null,lease=null,lease_until=null,finished_at=clock_timestamp()
 where state='sending' and lease_until<=clock_timestamp();
 update hvac_private.invitation_mail
 set state='expired',envelope=null,finished_at=clock_timestamp()
 where state='queued' and expires_at<=clock_timestamp();

 select * into job from hvac_private.invitation_mail
 where state='queued' and expires_at>clock_timestamp()
 order by created_at,invitation_id limit 1 for update skip locked;
 if not found then return null; end if;

 select jsonb_build_object('id',i.id,'organizationId',i.organization_id,'email',i.email,
   'company',o.display_name,'role',i.role,'inviteExpiresAt',i.expires_at,'digest',i.token_hash,
   'envelope',job.envelope)
 into result from hvac_private.invitations i join public.organizations o on o.id=i.organization_id
 join hvac_private.workspace_plans p on p.organization_id=o.id and p.plan='tim'
 where i.id=job.invitation_id and i.organization_id=job.organization_id
   and i.role in ('coordinator','technician')
   and i.revoked_at is null and i.accepted_at is null and i.expires_at>clock_timestamp();
 if result is null then
   update hvac_private.invitation_mail set state='expired',envelope=null,finished_at=clock_timestamp()
   where invitation_id=job.invitation_id;
   return null;
 end if;

 update hvac_private.invitation_mail set state='sending',lease=gen_random_uuid(),
   lease_until=clock_timestamp()+interval '2 minutes'
 where invitation_id=job.invitation_id returning lease into job.lease;
 return result||jsonb_build_object('lease',job.lease);
end $$;

create function hvac_mail.finish_invitation(target uuid, claim uuid, outcome text) returns boolean
language plpgsql security definer set search_path='' as $$
begin
 if outcome is null or outcome not in ('accepted','failed','unknown') then
   raise exception 'invalid_mail_outcome' using errcode='22023';
 end if;
 update hvac_private.invitation_mail set state=outcome,envelope=null,lease=null,lease_until=null,finished_at=clock_timestamp()
 where invitation_id=target and state='sending' and lease=claim and lease_until>clock_timestamp();
 return found;
end $$;
revoke all on function hvac_mail.claim_invitation(),hvac_mail.finish_invitation(uuid,uuid,text) from public,anon,authenticated,service_role;
grant execute on function hvac_mail.claim_invitation(),hvac_mail.finish_invitation(uuid,uuid,text) to hvac_invitation_sender;
