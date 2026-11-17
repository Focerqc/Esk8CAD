/**
 * GET /api/scrape?url=<model page>
 *
 * Fetches title / author / image for the submit form. Runs on Cloudflare Pages
 * Functions because the browser can't call these sources directly (no CORS).
 *
 *   Printables -> their public GraphQL API (free, no key)
 *   Others     -> Firecrawl, only if FIRECRAWL_API_KEY is set in Cloudflare
 *
 * When nothing works it returns { success: false } and the form falls back to
 * reading the title out of the URL slug (src/util/urlMetadata.ts).
 */

interface Env {
    FIRECRAWL_API_KEY?: string;
    SUBMIT_RATE_LIMIT?: KVNamespace;
}

interface ScrapeResult {
    title?: string;
    author?: string;
    image?: string;
    source: 'printables' | 'firecrawl';
}

// Only these sites can be looked up, so the endpoint can't be used as an open
// proxy or to burn Firecrawl credits on arbitrary pages.
const ALLOWED_HOSTS = ['printables.com', 'grabcad.com', 'thingiverse.com', 'makerworld.com'];

const CACHE_TTL_SECONDS = 60 * 60 * 24 * 7; // successful lookups are cached for a week
const RATE_LIMIT_PER_HOUR = 30;              // per IP, uncached lookups only

const json = (body: unknown, status = 200) =>
    new Response(JSON.stringify(body), {
        status,
        headers: { 'Content-Type': 'application/json', 'Cache-Control': 'no-store' },
    });

const fetchWithTimeout = async (url: string, init: RequestInit = {}, timeoutMs = 10000) => {
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), timeoutMs);
    try {
        return await fetch(url, { ...init, signal: controller.signal });
    } finally {
        clearTimeout(timer);
    }
};

function parseTarget(raw: string | null): URL | null {
    if (!raw) return null;
    try {
        const trimmed = raw.trim();
        const url = new URL(/^https?:\/\//i.test(trimmed) ? trimmed : `https://${trimmed}`);
        const host = url.hostname.replace(/^www\./, '');
        const allowed = ALLOWED_HOSTS.some(h => host === h || host.endsWith(`.${h}`));
        return allowed && url.protocol === 'https:' ? url : null;
    } catch {
        return null;
    }
}

async function fromPrintables(target: URL): Promise<ScrapeResult | null> {
    const id = target.pathname.match(/\/model\/(\d+)/)?.[1];
    if (!id) return null;

    const res = await fetchWithTimeout('https://api.printables.com/graphql/', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
            query: 'query Print($id: ID!) { print(id: $id) { name user { publicUsername } images { filePath } } }',
            variables: { id },
        }),
    });
    if (!res.ok) return null;

    const print = ((await res.json()) as any)?.data?.print;
    if (!print?.name) return null;

    const filePath: string | undefined = print.images?.[0]?.filePath;
    return {
        title: print.name,
        author: print.user?.publicUsername || undefined,
        image: filePath ? (filePath.startsWith('http') ? filePath : `https://media.printables.com/${filePath}`) : undefined,
        source: 'printables',
    };
}

async function fromFirecrawl(target: URL, apiKey: string): Promise<ScrapeResult | null> {
    // "markdown" is the cheapest format; we only read the page metadata it returns.
    const res = await fetchWithTimeout('https://api.firecrawl.dev/v1/scrape', {
        method: 'POST',
        headers: { Authorization: `Bearer ${apiKey}`, 'Content-Type': 'application/json' },
        body: JSON.stringify({ url: target.toString(), formats: ['markdown'], onlyMainContent: true }),
    }, 25000);
    if (!res.ok) {
        console.log(`Firecrawl failed: ${res.status} ${await res.text().catch(() => '')}`);
        return null;
    }

    const meta = ((await res.json()) as any)?.data?.metadata;
    const first = (v: unknown) => (Array.isArray(v) ? v[0] : v) as string | undefined;
    const rawTitle = first(meta?.ogTitle) || first(meta?.title);
    if (!rawTitle) return null;

    return {
        // "Motor Mount | 3D CAD Model Library | GrabCAD" -> "Motor Mount"
        title: rawTitle.split(/\s+[|–]\s+/)[0].trim(),
        author: first(meta?.author) || undefined,
        image: first(meta?.ogImage) || undefined,
        source: 'firecrawl',
    };
}

export const onRequestGet: PagesFunction<Env> = async ({ request, env }) => {
    const target = parseTarget(new URL(request.url).searchParams.get('url'));
    if (!target) {
        return json({ success: false, message: `Only links from ${ALLOWED_HOSTS.join(', ')} can be auto-filled.` }, 400);
    }

    const kv = env.SUBMIT_RATE_LIMIT;
    const cacheKey = `scrape:v1:${target.hostname.replace(/^www\./, '')}${target.pathname}`;

    if (kv) {
        const cached = await kv.get(cacheKey, 'json');
        if (cached) return json({ success: true, cached: true, ...(cached as object) });

        const ip = request.headers.get('CF-Connecting-IP') || 'unknown';
        const rlKey = `scrape-rl:${ip}:${Math.floor(Date.now() / 3_600_000)}`;
        const count = Number((await kv.get(rlKey)) || 0);
        if (count >= RATE_LIMIT_PER_HOUR) {
            return json({ success: false, message: 'Too many lookups. Please fill details manually or try again later.' }, 429);
        }
        await kv.put(rlKey, String(count + 1), { expirationTtl: 3600 });
    }

    let result: ScrapeResult | null = null;
    try {
        if (target.hostname.endsWith('printables.com')) {
            result = await fromPrintables(target);
        }
        if (!result && env.FIRECRAWL_API_KEY) {
            result = await fromFirecrawl(target, env.FIRECRAWL_API_KEY);
        }
    } catch (err) {
        console.error('Scrape error:', err);
    }

    if (!result) {
        return json({ success: false, message: 'Could not fetch metadata. Please fill details manually.' }, 422);
    }

    if (kv) await kv.put(cacheKey, JSON.stringify(result), { expirationTtl: CACHE_TTL_SECONDS });
    return json({ success: true, ...result });
};
