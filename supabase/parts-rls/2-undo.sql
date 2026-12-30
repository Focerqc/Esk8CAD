-- Puts the rules back exactly as they were before 1-apply.sql.
-- This also brings the old gaps back, so use it only if the site or the admin page stops working.
--
-- Supabase dashboard > SQL Editor > New query > paste all of this > Run.

do $$
declare
  tbl text;
begin
  -- Stops with an error, changing nothing, if 1-apply.sql is not in place.
  drop policy "Public can read live parts" on public.parts;

  create policy "Allow public read access" on public.parts for select using (true);
  create policy "Public Read" on public.parts for select using (true);
  create policy "Public read access" on public.parts for select to anon, authenticated using (true);
  create policy "Enable read access for approved parts" on public.parts for select to anon using (status = 'approved');
  create policy "Public can read approved parts" on public.parts for select to anon, authenticated using (status = 'approved');

  create policy "Enable all access for authenticated users" on public.parts for all to authenticated using (true) with check (true);

  create policy "Admins insert" on public.parts for insert to authenticated
    with check (auth.uid() in (select users.id from auth.users where users.raw_app_meta_data ->> 'role' = 'admin'));
  create policy "Admins update" on public.parts for update to authenticated
    using (auth.uid() in (select users.id from auth.users where users.raw_app_meta_data ->> 'role' = 'admin'))
    with check (auth.uid() in (select users.id from auth.users where users.raw_app_meta_data ->> 'role' = 'admin'));

  create policy "Authenticated Insert" on public.parts for insert with check (auth.role() = 'authenticated');
  create policy "Authenticated Update" on public.parts for update using (auth.role() = 'authenticated');
  create policy "Authenticated Delete" on public.parts for delete using (auth.role() = 'authenticated');
  create policy "Enable insert for anonymous users" on public.parts for insert to anon with check (true);
  create policy "Restrict modifications to authenticated admins" on public.parts for insert with check (auth.role() = 'authenticated');

  foreach tbl in array array['brands', 'fabrication_methods', 'models', 'part_categories'] loop
    execute format('drop policy "Admin has full access" on public.%I', tbl);
    execute format('create policy "Enable all access for all users" on public.%I for all using (true) with check (true)', tbl);
  end loop;
  create policy "Allow authenticated brand updates" on public.brands for update to authenticated using (true) with check (true);
  create policy "Allow authenticated model updates" on public.models for update to authenticated using (true) with check (true);
end $$;

select 'Undone. The old rules are back.' as result;
