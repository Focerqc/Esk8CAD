-- Tightens who can read and change the catalog. CHANGES THE DATABASE'S RULES, not any part, brand or model.
--
-- Supabase dashboard > SQL Editor > New query > paste all of this > Run.
-- It tests itself before finishing. If anything is wrong it stops with an error and changes nothing.
-- To go back, run 2-undo.sql.
--
-- Afterwards:
--   visitors               read parts that are approved, not deleted and not hidden; submit pending parts
--   signed in, not admin   the same as visitors
--   admin                  everything, through the existing rule "Admin has full access to parts"
-- Brands, models, categories and fabrication methods: everyone can read them, only the admin can change them.
-- A new model typed into the submit form is then saved as text on the part, and created when the admin approves it.

do $$
declare
  keep  constant text[] := array['Admin has full access to parts', 'Anyone can submit pending parts'];
  -- Rules are added together, so one that says "everyone" wins over all the careful ones.
  remove constant text[] := array[
    'Allow public read access', 'Public Read', 'Public read access',
    'Enable read access for approved parts', 'Public can read approved parts',
    'Enable all access for authenticated users',
    'Admins insert', 'Admins update',  -- these read auth.users, which signed-in users may not do
    'Authenticated Insert', 'Authenticated Update', 'Authenticated Delete',
    'Enable insert for anonymous users', 'Restrict modifications to authenticated admins'];
  others constant text[] := array['brands', 'fabrication_methods', 'models', 'part_categories'];
  others_expected constant text[] := array[
    'brands: Enable all access for all users', 'brands: Enable read access for all users', 'brands: Allow authenticated brand updates',
    'fabrication_methods: Enable all access for all users', 'fabrication_methods: Enable read access for all users',
    'models: Enable all access for all users', 'models: Enable read access for all users', 'models: Allow authenticated model updates',
    'part_categories: Enable all access for all users', 'part_categories: Enable read access for all users'];
  admin_rule text;
  tbl text;
  found text[];
  rule text;
  admin_claims text;
  total bigint;
  live bigint;
  n bigint;
begin
  -- 1. Stop if the rules are not the ones this file was written for.
  select array_agg(policyname::text) into found from pg_policies where schemaname = 'public' and tablename = 'parts';
  if not (coalesce(found, '{}') @> (keep || remove) and coalesce(found, '{}') <@ (keep || remove)) then
    raise exception 'The rules on parts are not the expected ones, so nothing was changed. Already applied? Otherwise run 0-export-current-rules.sql again.';
  end if;
  select array_agg(tablename || ': ' || policyname) into found from pg_policies where schemaname = 'public' and tablename = any (others);
  if not (coalesce(found, '{}') @> others_expected and coalesce(found, '{}') <@ others_expected) then
    raise exception 'The rules on brands, models, categories or methods are not the expected ones, so nothing was changed. Run 0-export-current-rules.sql again.';
  end if;
  if exists (select 1 from pg_class where relnamespace = 'public'::regnamespace
             and relname = any (others || 'parts'::text) and not relrowsecurity) then
    raise exception 'Row-level security is off on one of the tables, so nothing was changed.';
  end if;

  -- 2. Change the rules.
  foreach rule in array remove loop
    execute format('drop policy %I on public.parts', rule);
  end loop;

  create policy "Public can read live parts" on public.parts
    for select to anon, authenticated
    using (status = 'approved' and deleted_at is null and is_hidden is not true);

  -- The other tables get the same admin test that parts already uses, so there is one definition of "admin".
  select qual into strict admin_rule from pg_policies
    where schemaname = 'public' and tablename = 'parts' and policyname = 'Admin has full access to parts';
  foreach tbl in array others loop
    execute format('drop policy "Enable all access for all users" on public.%I', tbl);
    execute format('create policy "Admin has full access" on public.%I for all to authenticated using (%s) with check (%s)', tbl, admin_rule, admin_rule);
  end loop;
  drop policy "Allow authenticated brand updates" on public.brands;
  drop policy "Allow authenticated model updates" on public.models;

  -- 3. Test as each kind of person. Every test is rolled back; a failed one cancels step 2 as well.
  select count(*), count(*) filter (where status = 'approved' and deleted_at is null and is_hidden is not true)
    into total, live from public.parts;

  select json_build_object('sub', id, 'role', 'authenticated', 'email', email)::text into strict admin_claims
    from auth.users where raw_app_meta_data ->> 'role' = 'admin';

  begin -- a visitor
    perform set_config('request.jwt.claims', '{"role":"anon"}', true), set_config('role', 'anon', true);
    select count(*) into n from public.parts;
    if n <> live then raise exception 'Test failed: a visitor reads % parts instead of %.', n, live; end if;
    update public.parts set title = title;
    get diagnostics n = row_count;
    if n <> 0 then raise exception 'Test failed: a visitor can edit parts.'; end if;
    delete from public.parts;
    get diagnostics n = row_count;
    if n <> 0 then raise exception 'Test failed: a visitor can delete parts.'; end if;
    insert into public.parts (title, status) values ('rule test', 'pending');
    begin
      insert into public.parts (title, status) values ('rule test', 'approved');
      raise exception 'Test failed: a visitor can add an approved part.';
    exception when insufficient_privilege then null; -- refused, as it should be
    end;
    foreach tbl in array others loop
      execute format('update public.%I set name = name', tbl);
      get diagnostics n = row_count;
      if n <> 0 then raise exception 'Test failed: a visitor can edit %.', tbl; end if;
      execute format('delete from public.%I', tbl);
      get diagnostics n = row_count;
      if n <> 0 then raise exception 'Test failed: a visitor can delete %.', tbl; end if;
      begin
        execute format('insert into public.%I (name) values (''rule test'')', tbl);
        raise exception 'Test failed: a visitor can add to %.', tbl;
      exception when insufficient_privilege then null; -- refused, as it should be
      end;
    end loop;
    raise exception using errcode = 'RT000'; -- passed: roll this test back
  exception when sqlstate 'RT000' then null;
  end;

  begin -- someone who made an account
    perform set_config('request.jwt.claims', '{"role":"authenticated","sub":"00000000-0000-0000-0000-000000000000","email":"someone@example.com"}', true),
            set_config('role', 'authenticated', true);
    select count(*) into n from public.parts;
    if n <> live then raise exception 'Test failed: a signed-in stranger reads % parts instead of %.', n, live; end if;
    update public.parts set title = title;
    get diagnostics n = row_count;
    if n <> 0 then raise exception 'Test failed: a signed-in stranger can edit parts.'; end if;
    delete from public.parts;
    get diagnostics n = row_count;
    if n <> 0 then raise exception 'Test failed: a signed-in stranger can delete parts.'; end if;
    foreach tbl in array others loop
      execute format('update public.%I set name = name', tbl);
      get diagnostics n = row_count;
      if n <> 0 then raise exception 'Test failed: a signed-in stranger can edit %.', tbl; end if;
      execute format('delete from public.%I', tbl);
      get diagnostics n = row_count;
      if n <> 0 then raise exception 'Test failed: a signed-in stranger can delete %.', tbl; end if;
      begin
        execute format('insert into public.%I (name) values (''rule test'')', tbl);
        raise exception 'Test failed: a signed-in stranger can add to %.', tbl;
      exception when insufficient_privilege then null; -- refused, as it should be
      end;
    end loop;
    raise exception using errcode = 'RT000';
  exception when sqlstate 'RT000' then null;
  end;

  begin -- the admin
    perform set_config('request.jwt.claims', admin_claims, true), set_config('role', 'authenticated', true);
    select count(*) into n from public.parts;
    if n <> total then raise exception 'Test failed: the admin reads % parts instead of %.', n, total; end if;
    update public.parts set title = title;
    get diagnostics n = row_count;
    if n <> total then raise exception 'Test failed: the admin can edit % parts instead of %.', n, total; end if;
    foreach tbl in array others loop
      execute format('select count(*) from public.%I', tbl) into total;
      execute format('update public.%I set name = name', tbl);
      get diagnostics n = row_count;
      if n <> total then raise exception 'Test failed: the admin can edit % rows of % instead of %.', n, tbl, total; end if;
    end loop;
    raise exception using errcode = 'RT000';
  exception when sqlstate 'RT000' then null;
  end;
end $$;

select 'Done. Visitors can read ' || count(*) filter (where status = 'approved' and deleted_at is null and is_hidden is not true)
       || ' of ' || count(*) || ' parts.' as result
from public.parts;
