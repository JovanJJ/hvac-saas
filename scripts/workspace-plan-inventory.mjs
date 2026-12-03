import { withDatabase, reportFailure } from "./database.mjs";

await withDatabase(async (db) => {
  if (process.argv.includes("--legacy")) {
    const { rows } = await db.query(`
      select organization_id, plan, seat_limit, version
      from hvac_private.workspace_plans
      where legacy_compatibility order by organization_id
    `);
    console.log(JSON.stringify({ legacyWorkspaces: rows }, null, 2));
    return;
  }

  const { rows } = await db.query(`
    with active_staff as (
      select m.organization_id, u.email
      from public.memberships m
      join auth.users u on u.id = m.user_id
      where m.active and not exists (
        select 1 from hvac_private.pdf_worker_identity w where w.user_id = m.user_id
      )
    ), seats as (
      select o.id,
        (select count(*)::int from active_staff a where a.organization_id = o.id) as active_members,
        (select count(distinct lower(btrim(i.email)))::int
          from hvac_private.invitations i
          where i.organization_id = o.id and i.role in ('technician','coordinator')
            and i.accepted_at is null and i.revoked_at is null and i.expires_at > now()
            and not exists (select 1 from active_staff a where a.organization_id = o.id and lower(btrim(a.email)) = lower(btrim(i.email)))
            and not exists (select 1 from hvac_private.pdf_worker_identity w join auth.users u on u.id = w.user_id where lower(btrim(u.email)) = lower(btrim(i.email)))
        ) as reservations
      from public.organizations o
    )
    select s.*,
      greatest(5, active_members + reservations) as proposed_capacity,
      (select count(*)::int from public.visit_assignees a
        join public.visits v on v.organization_id = a.organization_id and v.id = a.visit_id
        where a.organization_id = s.id and v.status in ('scheduled','in_progress','submitted')) as outstanding_visit_assignments,
      (select count(*)::int from public.maintenance_plan_assignees a
        join public.maintenance_plans p on p.organization_id = a.organization_id and p.id = a.plan_id
        where a.organization_id = s.id and p.enabled) as enabled_plan_assignments,
      (select count(*)::int from hvac_private.invitations i where i.organization_id = s.id
        and i.role = 'owner' and i.accepted_at is null and i.revoked_at is null and i.expires_at > now()) as blocked_owner_invites
    from seats s order by s.id
  `);
  console.log(JSON.stringify({ workspaceCount: rows.length, workspaces: rows }, null, 2));
}).catch(reportFailure);
