-- READ ONLY. Shows the rules the database has today. It changes nothing.
--
-- Supabase dashboard > SQL Editor > New query > paste all of this > Run.
-- The result is one cell. Click it, copy the whole text, and paste it back into the chat.
-- No part content is included. Emails, and text that looks like a key, are replaced with <email> or <hidden>.
-- No filter catches everything: before pasting, look through it for a password or key, and remove any you see.

with
tables as (
  select c.oid, c.relname, c.relkind, c.relrowsecurity, c.relforcerowsecurity, c.reloptions
  from pg_class c
  where c.relnamespace = 'public'::regnamespace and c.relkind in ('r', 'p', 'v', 'm')
),
functions as (
  -- Functions written for this project, not the ones that belong to an extension.
  select p.oid, n.nspname, p.proname, p.prosecdef, pg_get_functiondef(p.oid) as definition
  from pg_proc p
  join pg_namespace n on n.oid = p.pronamespace
  where n.nspname !~ '^pg_'
    and n.nspname not in ('information_schema', 'auth', 'storage', 'extensions', 'graphql', 'graphql_public',
                          'realtime', 'vault', 'pgbouncer', 'net', 'cron', 'supabase_functions', 'pgsodium')
    and p.prokind = 'f'
    and not exists (select 1 from pg_depend d
                    where d.classid = 'pg_proc'::regclass and d.objid = p.oid and d.deptype = 'e')
),
-- Only these functions have their code shown: ones a policy calls, and ones a trigger on parts runs.
shown_functions as (
  select d.refobjid as oid from pg_depend d
  where d.classid = 'pg_policy'::regclass and d.refclassid = 'pg_proc'::regclass
  union
  select tgfoid from pg_trigger where tgrelid = 'public.parts'::regclass and not tgisinternal
),
rule_text as (
  select concat_ws(' ', qual, with_check) as body from pg_policies where schemaname = 'public'
  union all
  select definition from functions
),
report as (
  select jsonb_build_object(
    'tables', (
      select jsonb_agg(jsonb_build_object(
        'name', relname,
        'kind', case relkind when 'v' then 'view' when 'm' then 'materialized view' else 'table' end,
        'rls_on', relrowsecurity,
        'rls_forced', relforcerowsecurity,
        'options', reloptions,
        'public_can', (select jsonb_agg(x) from unnest(array['SELECT', 'INSERT', 'UPDATE', 'DELETE', 'TRUNCATE']) x
                       where has_table_privilege('anon', oid, x)),
        'signed_in_can', (select jsonb_agg(x) from unnest(array['SELECT', 'INSERT', 'UPDATE', 'DELETE', 'TRUNCATE']) x
                          where has_table_privilege('authenticated', oid, x))
      ) order by relname) from tables),
    'policies', (
      select jsonb_agg(jsonb_build_object(
        'table', tablename, 'name', policyname, 'type', permissive, 'roles', roles::text[],
        'action', cmd, 'using', qual, 'with_check', with_check
      ) order by tablename, cmd, policyname) from pg_policies where schemaname = 'public'),
    'views_that_read_parts', (
      select jsonb_agg(distinct v.oid::regclass::text)
      from pg_rewrite r
      join pg_depend d on d.classid = 'pg_rewrite'::regclass and d.objid = r.oid
                      and d.refobjid = 'public.parts'::regclass
      join pg_class v on v.oid = r.ev_class),
    'functions', (
      select jsonb_agg(jsonb_build_object(
        'name', nspname || '.' || proname,
        'skips_rls', prosecdef,
        'public_can_run', has_function_privilege('anon', oid, 'EXECUTE'),
        'mentions_parts', definition ~* '\mparts\M',
        'definition', case when oid in (select oid from shown_functions) then definition end
      ) order by nspname, proname) from functions),
    'triggers_on_parts', (
      -- Name and function only: a webhook trigger can hold a key in its arguments.
      select jsonb_agg(jsonb_build_object('name', tgname, 'runs', tgfoid::regproc::text, 'enabled', tgenabled <> 'D')
                       order by tgname)
      from pg_trigger where tgrelid = 'public.parts'::regclass and not tgisinternal),
    'parts_defaults', (
      select jsonb_object_agg(column_name, column_default)
      from information_schema.columns
      where table_schema = 'public' and table_name = 'parts' and column_name in ('status', 'is_hidden', 'deleted_at')),
    'accounts', (
      select jsonb_build_object(
        'total', count(*),
        'email_confirmed', count(*) filter (where email_confirmed_at is not null),
        'named_by_email_in_a_rule', count(*) filter (where exists (
          select 1 from rule_text t where position(lower(u.email) in lower(t.body)) > 0)),
        'named_by_id_in_a_rule', count(*) filter (where exists (
          select 1 from rule_text t where position(u.id::text in t.body) > 0)),
        -- Roles set by the owner, if any. Sign-in details are left out.
        'app_metadata', jsonb_agg(u.raw_app_meta_data - 'provider' - 'providers')
      ) from auth.users u)
  ) as j
)
select
  regexp_replace(
    regexp_replace(
      regexp_replace(
        regexp_replace(jsonb_pretty(j),
          '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}', '<email>', 'g'),
        -- Supabase keys and signed tokens
        '(eyJ[A-Za-z0-9_-]+(\.[A-Za-z0-9_-]+)*|sb_(secret|publishable)_[A-Za-z0-9_-]+)', '<hidden>', 'g'),
      '(bearer|basic)\s+[A-Za-z0-9._~+/=-]+', '\1 <hidden>', 'gi'),
    -- Any other long run of letters and digits. Account ids (uuid) are too short per piece to match.
    '(?=[A-Za-z_]*[0-9])[A-Za-z0-9_]{24,}', '<hidden>', 'g') as "copy this"
from report;
