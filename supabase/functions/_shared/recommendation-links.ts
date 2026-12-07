// Link rules shared by the website and the Edge Function for "Recommended for
// you" picks from outside the library. Everything here is pure: no fetching.
export type RecommendationSource = 'youtube' | 'tiktok' | 'site';
export type Recommendation = { id: string; source: RecommendationSource; url: string; title: string; image: string; author: string; reason: string; createdAt: string };

const TRACKING = /^(utm_[a-z0-9_]+|fbclid|gclid|dclid|msclkid|mc_cid|mc_eid|igshid|si|feature|_r)$/i;
const YOUTUBE_HOSTS = new Set(['www.youtube.com', 'youtube.com', 'm.youtube.com', 'music.youtube.com']);

export function youtubeVideoId(url: URL): string | null {
    const host = url.hostname.toLowerCase();
    const id = host === 'youtu.be' ? url.pathname.split('/')[1]
        : YOUTUBE_HOSTS.has(host) ? url.searchParams.get('v') ?? url.pathname.match(/^\/(?:shorts|embed|live)\/([^/?]+)/)?.[1] : null;
    return id && /^[\w-]{6,20}$/.test(id) ? id : null;
}

/** An https link with tracking parameters and fragments removed, or '' when the link is not acceptable. */
export function canonicalLink(value: unknown): string {
    const raw = typeof value === 'string' ? value.trim() : '';
    if (!raw || raw.length > 2000) return '';
    let url: URL;
    try { url = new URL(raw); } catch { return ''; }
    if (url.protocol !== 'https:' || url.username || url.password || (url.port && url.port !== '443')) return '';
    const host = url.hostname.toLowerCase().replace(/\.$/, '');
    if (!host.includes('.') || /^[\d.]+$/.test(host) || host.startsWith('[')) return '';
    const video = youtubeVideoId(url);
    if (video) return 'https://www.youtube.com/watch?v=' + video;
    url.hash = '';
    for (const key of [...url.searchParams.keys()]) if (TRACKING.test(key)) url.searchParams.delete(key);
    const href = url.href;
    return href.length <= 2000 ? href : '';
}

/** Comparison key: the same page with or without "www." or a trailing slash matches. */
export function linkKey(value: unknown): string {
    const link = canonicalLink(value);
    if (!link) return '';
    const url = new URL(link);
    return url.hostname.toLowerCase().replace(/^www\./, '') + url.pathname.replace(/\/+$/, '') + url.search;
}

export function sourceOf(link: string): RecommendationSource {
    try {
        const url = new URL(link);
        if (youtubeVideoId(url)) return 'youtube';
        if (/(^|\.)tiktok\.com$/i.test(url.hostname)) return 'tiktok';
    } catch { /* Treated as a recipe site. */ }
    return 'site';
}

export function sourceLabel(source: RecommendationSource, link: string): string {
    if (source === 'youtube') return 'YouTube';
    if (source === 'tiktok') return 'TikTok';
    try { return new URL(link).hostname.replace(/^www\./i, '').slice(0, 60) || 'Recipe site'; } catch { return 'Recipe site'; }
}

/** Photos from the web are shown only from https addresses. */
export function httpsImage(value: unknown): string {
    const raw = typeof value === 'string' ? value.trim() : '';
    if (!raw || raw.length > 2000) return '';
    try { const url = new URL(raw); return url.protocol === 'https:' && !url.username && !url.password ? url.href : ''; } catch { return ''; }
}
