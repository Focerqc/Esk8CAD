/**
 * Shows what a stranger can read in `parts`, using only the public key. It only reads.
 *
 *   node supabase/parts-rls/check-public-view.mjs [path to .env]
 */
import { readFileSync } from 'node:fs';

const file = {};
for (const line of readFileSync(process.argv[2] ?? '.env', 'utf8').split(/\r?\n/)) {
    const m = line.match(/^\s*(VITE_SUPABASE_URL|VITE_SUPABASE_ANON_KEY)\s*=\s*(.*?)\s*$/);
    if (m) file[m[1]] = m[2].replace(/^(['"])(.*)\1$/, '$2');
}
const url = file.VITE_SUPABASE_URL?.replace(/\/+$/, '');
const key = file.VITE_SUPABASE_ANON_KEY;
if (!url || !key) throw new Error('VITE_SUPABASE_URL or VITE_SUPABASE_ANON_KEY is missing.');
// Never run this with a secret key: it skips the rules, so the answer would be wrong.
if (!key.startsWith('sb_publishable_')) throw new Error('VITE_SUPABASE_ANON_KEY is not a publishable key.');

async function count(label, filter, expected) {
    const res = await fetch(`${url}/rest/v1/parts?select=id${filter}&limit=1`, {
        headers: { apikey: key, Prefer: 'count=exact' },
    });
    if (!res.ok) throw new Error(`${label}: ${res.status} ${await res.text()}`);
    const n = Number(res.headers.get('content-range').split('/')[1]);
    const ok = expected(n);
    if (!ok) process.exitCode = 1;
    console.log(`${ok ? 'OK     ' : 'PROBLEM'} ${label}: ${n}`);
}

await count('live parts a visitor can read (should be more than 0)', '&status=eq.approved&deleted_at=is.null&is_hidden=not.is.true', n => n > 0);
await count('parts not approved (should be 0)', '&or=(status.is.null,status.neq.approved)', n => n === 0);
await count('deleted parts (should be 0)', '&deleted_at=not.is.null', n => n === 0);
await count('hidden parts (should be 0)', '&is_hidden=is.true', n => n === 0);
