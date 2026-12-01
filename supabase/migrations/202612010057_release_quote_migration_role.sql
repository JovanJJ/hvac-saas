-- Release the temporary function-owner membership used by migration 056.
do $$ begin
 execute format('revoke hvac_identity_executor from %I',current_user);
end $$;
