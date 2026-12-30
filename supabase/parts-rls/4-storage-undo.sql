-- Puts the `brand-assets` storage rules back exactly as they were before 3-storage-apply.sql.
-- This also lets anyone with an account upload and replace images again.

do $$
begin
  drop policy "Only admin uploads brand assets" on storage.objects;
  drop policy "Only admin replaces brand assets" on storage.objects;
  create policy "Admin Upload Access" on storage.objects for insert to authenticated with check (bucket_id = 'brand-assets');
  create policy "Admin Update Access" on storage.objects for update to authenticated using (bucket_id = 'brand-assets');
end $$;

select 'Undone. The old storage rules are back.' as result;
