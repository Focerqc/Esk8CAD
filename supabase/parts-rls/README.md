# Catalog access rules

These files control who can read and change the catalog in the database. Nothing here runs by itself.

Run the SQL files in the [site's SQL Editor](https://supabase.com/dashboard/project/vupaclakcmrkzmrgmfou/sql/new). The address must contain `vupaclakcmrkzmrgmfou`.

1. Run `1-apply.sql`. It tests itself and either says "Done" or stops with an error and changes nothing.
2. Run `node supabase/parts-rls/check-public-view.mjs` from the project folder. Every line should say `OK`.
3. Open the admin page and check that the queue, hidden and deleted parts are all there.
4. If the site or admin page misbehaves, run `2-undo.sql`. It restores the old rules exactly, including their gaps.

`3-storage-apply.sql` does the same for the images in the `brand-assets` storage: everyone sees them, only the admin uploads or replaces them. Run it after `1-apply.sql`. Its undo is `4-storage-undo.sql`.

`0-export-current-rules.sql` only reads. It shows the current rules.

| Who | Parts | Brands, models, categories, methods |
|---|---|---|
| Visitor, or signed in but not admin | Read live parts, submit pending ones | Read |
| Admin | Everything | Everything |

The database recognises the admin by the email in their sign-in, in the rule "Admin has full access to parts". If the admin's email changes, change that rule and the four "Admin has full access" rules and the two "Only admin … brand assets" storage rules, as well as `VITE_ADMIN_EMAIL`.
