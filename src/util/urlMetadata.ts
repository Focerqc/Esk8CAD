import toTitleCase from '../hooks/toTitleCase';

/**
 * Derive a part title from the URL itself, with no network request.
 *
 * Printables and GrabCAD put a readable slug in their model URLs, but neither
 * can be scraped from a browser (no CORS) or reliably from a server
 * (Printables sits behind a bot challenge, GrabCAD renders its metadata with JS).
 * The slug is always available, so it is the dependable fallback.
 *
 *   printables.com/model/130778-skateboard-wheel  -> "Skateboard Wheel"
 *   grabcad.com/library/vesc-enclosure-2          -> "Vesc Enclosure"
 */
export function titleFromUrl(rawUrl: string): string | null {
    let url: URL;
    try {
        const trimmed = rawUrl.trim();
        url = new URL(/^https?:\/\//i.test(trimmed) ? trimmed : `https://${trimmed}`);
    } catch {
        return null;
    }

    const host = url.hostname.replace(/^www\./, '');
    const segments = url.pathname.split('/').filter(Boolean);

    let slug: string | undefined;

    if (host.endsWith('printables.com')) {
        // /model/<id>-<slug>, optionally prefixed by a locale (/en/model/...) and followed by /files etc.
        const i = segments.indexOf('model');
        slug = i >= 0 ? segments[i + 1]?.replace(/^\d+-?/, '') : undefined;
    } else if (host.endsWith('grabcad.com')) {
        // /library/<slug>, where GrabCAD appends -1, -2 ... to duplicate names
        const i = segments.indexOf('library');
        slug = i >= 0 ? segments[i + 1]?.replace(/-\d+$/, '') : undefined;
    }

    if (!slug) return null;

    const words = decodeURIComponent(slug).replace(/[-_]+/g, ' ').trim();
    return words ? toTitleCase(words) : null;
}
