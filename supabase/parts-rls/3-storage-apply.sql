-- Lets only the admin upload or replace images in `brand-assets`. Everyone can still see them.
-- CHANGES THE STORAGE RULES, not any file. Run 1-apply.sql first.
--
-- It tests itself before finishing. If anything is wrong it stops with an error and changes nothing.
-- To go back, run 4-storage-undo.sql.

do $$
declare
  expected constant text[] := array['Admin Upload Access', 'Admin Update Access', 'Public Access'];
  found text[];
  admin_rule text;
  admin_claims text;
  total bigint;
  n bigint;
begin
  select array_agg(policyname::text) into found from pg_policies where schemaname = 'storage' and tablename = 'objects';
  if not (coalesce(found, '{}') @> expected and coalesce(found, '{}') <@ expected) then
    raise exception 'The storage rules are not the expected ones, so nothing was changed. Already applied?';
  end if;

  -- The same admin test that parts uses.
  select qual into strict admin_rule from pg_policies
    where schemaname = 'public' and tablename = 'parts' and policyname = 'Admin has full access to parts';

  -- The old rules were named "Admin" but allowed anyone with an account.
  drop policy "Admin Upload Access" on storage.objects;
  drop policy "Admin Update Access" on storage.objects;
  execute format('create policy "Only admin uploads brand assets" on storage.objects for insert to authenticated
    with check (bucket_id = ''brand-assets'' and %s)', admin_rule);
  execute format('create policy "Only admin replaces brand assets" on storage.objects for update to authenticated
    using (bucket_id = ''brand-assets'' and %s) with check (bucket_id = ''brand-assets'' and %s)', admin_rule, admin_rule);

  -- Tests. Each one is rolled back; a failed one cancels the changes above as well.
  select count(*) into total from storage.objects where bucket_id = 'brand-assets';
  select json_build_object('sub', id, 'role', 'authenticated', 'email', email)::text into strict admin_claims
    from auth.users where raw_app_meta_data ->> 'role' = 'admin';

  begin -- someone who made an account
    perform set_config('request.jwt.claims', '{"role":"authenticated","sub":"00000000-0000-0000-0000-000000000000","email":"someone@example.com"}', true),
            set_config('role', 'authenticated', true);
    update storage.objects set metadata = metadata where bucket_id = 'brand-assets';
    get diagnostics n = row_count;
    if n <> 0 then raise exception 'Test failed: a signed-in stranger can replace images.'; end if;
    begin
      insert into storage.objects (bucket_id, name) values ('brand-assets', 'rule-test');
      raise exception 'Test failed: a signed-in stranger can upload images.';
    exception when insufficient_privilege then null; -- refused, as it should be
    end;
    raise exception using errcode = 'RT000'; -- passed: roll this test back
  exception when sqlstate 'RT000' then null;
  end;

  begin -- the admin
    perform set_config('request.jwt.claims', admin_claims, true), set_config('role', 'authenticated', true);
    update storage.objects set metadata = metadata where bucket_id = 'brand-assets';
    get diagnostics n = row_count;
    if n <> total then raise exception 'Test failed: the admin can replace % images instead of %.', n, total; end if;
    insert into storage.objects (bucket_id, name) values ('brand-assets', 'rule-test');
    raise exception using errcode = 'RT000';
  exception when sqlstate 'RT000' then null;
  end;
end $$;

select 'Done. Only the admin can upload or replace images.' as result;
