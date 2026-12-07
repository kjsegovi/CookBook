// Picks from outside the library for "Recommended for you": YouTube searches
// (when YOUTUBE_API_KEY is set), recipe-site RSS/Atom feeds listed in the
// household setting `recommendationFeeds`, and links a connected assistant adds.
// Everything fetched from the web is untrusted text: it is reduced to plain
// strings and https links here, and the website renders it as text only.
import type { SupabaseClient } from '@supabase/supabase-js';
import { clean, DomainError, type State } from './domain.ts';
import { plain, publicFetch, safeUrl } from './importer.ts';
import { canonicalLink, httpsImage, linkKey, sourceOf, type Recommendation } from './recommendation-links.ts';

export const REFRESH_SECONDS = 6 * 3600;       // one refresh per cookbook every six hours
export const YOUTUBE_SECONDS = 20 * 3600;      // YouTube searched at most about once a day
export const YOUTUBE_QUERIES = 3, YOUTUBE_RESULTS = 3, MAX_FEEDS = 10, FEED_ITEMS = 6, SHELF_LIMIT = 12;
const FEED_BYTES = 1000000, FEED_TYPES = /xml|rss|atom/i;

export type PickInput = { url?: unknown; title?: unknown; source?: unknown; reason?: unknown; image?: unknown; author?: unknown };
export type CleanPick = Omit<Recommendation, 'id' | 'createdAt'>;
export type Skipped = { url: string; reason: string };

const shorten = (text: string, max = 40) => text.length > max ? text.slice(0, max - 1).trimEnd() + '…' : text;
const oneLine = (value: unknown, max: number) => clean(String(value ?? '').replace(/[\u0000-\u001f\u007f]+/g, ' ').replace(/\s+/g, ' '), max);
const isPublic = (link: string) => { try { safeUrl(link); return true; } catch { return false; } };
const savedKeys = (state: Pick<State, 'recipes' | 'drafts'>) => new Set([...state.recipes.map(r => r.sourceUrl), ...state.drafts.map(d => d.recipe.sourceUrl)].map(linkKey).filter(Boolean));

/** Keeps only public https links with a title, once each, that are not already in the library. */
export function cleanPicks(input: unknown, state: Pick<State, 'recipes' | 'drafts'>, max = 50): { picks: CleanPick[]; skipped: Skipped[] } {
    const picks: CleanPick[] = [], skipped: Skipped[] = [], saved = savedKeys(state), seen = new Set<string>();
    for (const raw of Array.isArray(input) ? input : []) {
        const pick = (raw && typeof raw === 'object' ? raw : {}) as PickInput;
        const given = oneLine(pick.url, 2000), url = canonicalLink(given), key = linkKey(url), title = oneLine(pick.title, 200);
        if (!url || !isPublic(url)) { skipped.push({ url: given, reason: 'Use a public https link.' }); continue; }
        if (!title) { skipped.push({ url, reason: 'Add a title.' }); continue; }
        if (seen.has(key)) { skipped.push({ url, reason: 'This link is listed twice.' }); continue; }
        if (saved.has(key)) { skipped.push({ url, reason: 'This recipe is already in CookBook.' }); continue; }
        if (picks.length >= max) { skipped.push({ url, reason: `Add up to ${max} picks at a time.` }); continue; }
        seen.add(key);
        const image = httpsImage(pick.image);
        picks.push({ source: sourceOf(url), url, title, image: image && isPublic(image) ? image : '', author: oneLine(pick.author, 200), reason: oneLine(pick.reason, 200) });
    }
    return { picks, skipped };
}

async function call<T>(admin: SupabaseClient, name: string, args: Record<string, unknown>): Promise<T> {
    const { data, error } = await admin.rpc(name, args);
    if (error) throw new DomainError('Recommendations are not available right now. Finish the database update and try again.', 503);
    return data as T;
}
export async function listRecommendations(admin: SupabaseClient, householdId: string): Promise<Recommendation[]> {
    const data = await call<unknown>(admin, 'list_recommendations', { cookbook_id: householdId, max_count: SHELF_LIMIT });
    return Array.isArray(data) ? data as Recommendation[] : [];
}
export async function dismissRecommendation(admin: SupabaseClient, householdId: string, input: any) {
    const id = clean(input?.id, 40);
    if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(id)) throw new DomainError('Choose a recommendation to hide.');
    return { dismissed: await call<boolean>(admin, 'dismiss_recommendation', { cookbook_id: householdId, recommendation_id: id }) === true };
}
/** Picks a connected assistant suggests (MCP add_recommendations): at most ten at a time. */
export async function addRecommendations(admin: SupabaseClient, householdId: string, state: State, input: unknown) {
    if (!Array.isArray(input) || !input.length) throw new DomainError('List one to ten recommendations.');
    if (input.length > 10) throw new DomainError('Add up to 10 recommendations at a time.');
    const { picks, skipped } = cleanPicks(input, state, 10);
    const added = picks.length ? await call<number>(admin, 'add_recommendations', { cookbook_id: householdId, picks }) : 0;
    // Links suggested earlier, or hidden with "Not for us", are not added again.
    return { added, alreadyKnown: picks.length - added, skipped };
}

// ---- Feeds ---------------------------------------------------------------
const cdata = (value: string) => value.replace(/<!\[CDATA\[([\s\S]*?)\]\]>/g, '$1');
const decodeAttr = (value: string) => plain(value.replace(/</g, ' '));
/** Contents of the first `limit` <tag>…</tag> elements, scanned without backtracking-heavy patterns. */
function elements(xml: string, tag: string, limit: number) {
    const out: string[] = [], lower = xml.toLowerCase(), close = '</' + tag.toLowerCase() + '>', open = new RegExp('<' + tag.replace(/[.*+?^${}()|[\]\\]/g, '\\$&') + '(?=[\\s>/])', 'gi');
    let match: RegExpExecArray | null;
    while (out.length < limit && (match = open.exec(xml))) {
        const start = xml.indexOf('>', match.index);
        if (start < 0) break;
        if (xml[start - 1] === '/') { out.push(''); open.lastIndex = start + 1; continue; }
        const end = lower.indexOf(close, start);
        if (end < 0) break;
        out.push(xml.slice(start + 1, end));
        open.lastIndex = end + close.length;
    }
    return out;
}
function attributes(tag: string) {
    const out: Record<string, string> = {};
    for (const m of tag.matchAll(/([\w:-]+)\s*=\s*(?:"([^"]*)"|'([^']*)')/g)) out[m[1].toLowerCase()] = decodeAttr(m[2] ?? m[3] ?? '');
    return out;
}
const tags = (xml: string, name: string) => [...xml.matchAll(new RegExp('<' + name + '\\b[^>]*>', 'gi'))].slice(0, 20).map(m => attributes(m[0]));
// Decoded twice so markup escaped inside a title (type="html") is removed too.
const text = (block: string, ...names: string[]) => { for (const name of names) { const value = plain(plain(cdata(elements(block, name, 1)[0] ?? ''))); if (value) return value; } return ''; };
const absolute = (value: string, base: string) => { try { return value ? new URL(value, base).href : ''; } catch { return ''; } };
function itemImage(block: string, base: string) {
    const isImage = (a: Record<string, string>) => /^image\//i.test(a.type ?? '') || a.medium === 'image' || (!a.type && !a.medium && /\.(jpe?g|png|webp|gif|avif)(\?|$)/i.test(a.url));
    const media = [...tags(block, 'media:thumbnail').filter(a => a.url), ...[...tags(block, 'media:content'), ...tags(block, 'enclosure')].filter(a => a.url && isImage(a))][0];
    if (media) return absolute(media.url, base);
    const itunes = tags(block, 'itunes:image').find(a => a.href);
    if (itunes) return absolute(itunes.href, base);
    for (const name of ['content:encoded', 'description', 'content', 'summary']) {
        let html = cdata(elements(block, name, 1)[0] ?? '');
        if (html.includes('&lt;')) html = html.replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"').replace(/&amp;/g, '&');
        const img = html.match(/<img\b[^>]*>/i);
        if (img) { const src = attributes(img[0]).src; if (src) return absolute(src, base); }
    }
    return '';
}
/** Title, link, image and author of the newest items in an RSS or Atom feed. */
export function parseFeed(xml: string, feedUrl: string, max = FEED_ITEMS) {
    const atom = !/<item[\s>]/i.test(xml) && /<entry[\s>]/i.test(xml);
    const blocks = elements(xml, atom ? 'entry' : 'item', max);
    const first = xml.search(atom ? /<entry[\s>]/i : /<item[\s>]/i), head = first < 0 ? xml : xml.slice(0, first);
    const title = text(head, 'title');
    const items = blocks.map(block => {
        let link = '';
        if (atom) {
            const links = tags(block, 'link').filter(a => a.href);
            link = (links.find(a => (!a.rel || a.rel === 'alternate') && (!a.type || /html/i.test(a.type))) ?? links[0])?.href ?? '';
        } else {
            link = text(block, 'link');
            if (!link) { const guid = elements(block, 'guid', 1)[0]; if (guid && /^https?:/i.test(plain(cdata(guid)))) link = plain(cdata(guid)); }
        }
        return { url: absolute(link, feedUrl), title: text(block, 'title'), image: itemImage(block, feedUrl), author: text(block, 'dc:creator', 'author') || title };
    });
    return { title, items: items.filter(item => item.url && item.title) };
}

// ---- YouTube ---------------------------------------------------------------
const hash = (value: string) => { let h = 0x811c9dc5; for (const c of value) { h ^= c.charCodeAt(0); h = Math.imul(h, 0x01000193) >>> 0; } return h; };
const queryText = (value: string) => value.replace(/\[[^\]]*\]/g, ' ').replace(/[^\p{L}\p{N}\s'&-]/gu, ' ').replace(/\s+/g, ' ').trim().slice(0, 80);
function season(date: string) { const m = Number(date.slice(5, 7)); return m === 12 || m <= 2 ? 'winter' : m <= 5 ? 'spring' : m <= 8 ? 'summer' : 'fall'; }
/** At most three searches, from a favorite, a category and the season, chosen anew each day. */
export function youtubeQueries(state: Pick<State, 'recipes' | 'settings'>, today: string): { q: string; reason: string }[] {
    const choose = <T,>(list: T[], salt: string) => list.length ? list[hash(today + salt) % list.length] : undefined;
    const favorites = state.recipes.filter(r => r.favorite || (r.rating ?? 0) >= 4).map(r => queryText(r.title)).filter(t => t.length >= 3);
    const categories = [...new Set(state.settings.categories.map(c => queryText(c.split(' / ').at(-1) ?? '')).filter(c => c.length >= 3))];
    const result: { q: string; reason: string }[] = [], time = season(today);
    const favorite = choose(favorites, 'favorite'), category = choose(categories, 'category');
    if (favorite) result.push({ q: favorite + ' recipe', reason: 'Because you like ' + shorten(favorite) });
    if (category) result.push({ q: 'easy ' + category.toLowerCase() + ' recipe', reason: 'New ideas for ' + shorten(category) });
    result.push({ q: time + ' dinner recipe', reason: 'A ' + time + ' dish to try' });
    return result.slice(0, YOUTUBE_QUERIES);
}
async function readCapped(response: Response, max: number) {
    const reader = response.body?.getReader(), chunks: Uint8Array[] = [];
    let size = 0;
    while (reader) { const { done, value } = await reader.read(); if (done) break; size += value.length; if (size > max) { await reader.cancel(); throw new Error('Response too large.'); } chunks.push(value); }
    const data = new Uint8Array(size);
    let offset = 0;
    for (const chunk of chunks) { data.set(chunk, offset); offset += chunk.length; }
    return new TextDecoder().decode(data);
}
/** One search.list call (100 quota units). The host is fixed, so no user link is fetched here. */
export async function searchYoutube(key: string, q: string, max = YOUTUBE_RESULTS): Promise<PickInput[]> {
    const url = new URL('https://www.googleapis.com/youtube/v3/search');
    for (const [name, value] of Object.entries({ part: 'snippet', type: 'video', maxResults: String(max), safeSearch: 'strict', q, key })) url.searchParams.set(name, value);
    const response = await fetch(url, { headers: { accept: 'application/json' }, redirect: 'error', signal: AbortSignal.timeout(10000) });
    if (!response.ok) { await response.body?.cancel(); throw new Error('YouTube search returned ' + response.status); }
    const data = JSON.parse(await readCapped(response, 500000));
    return (Array.isArray(data?.items) ? data.items : []).map((item: any) => {
        const id = typeof item?.id?.videoId === 'string' && /^[\w-]{6,20}$/.test(item.id.videoId) ? item.id.videoId : '';
        const thumbs = item?.snippet?.thumbnails ?? {};
        return id ? { url: 'https://www.youtube.com/watch?v=' + id, title: plain(item?.snippet?.title), author: plain(item?.snippet?.channelTitle), image: thumbs.high?.url ?? thumbs.medium?.url ?? thumbs.default?.url ?? '' } : null;
    }).filter(Boolean);
}

/**
 * Looks for new picks: a few YouTube searches (when a key is set, at most about
 * daily) and the household's feeds. Rate limited per cookbook in the database,
 * so the website, a schedule and both logins can all ask without extra cost.
 */
export async function refreshRecommendations(admin: SupabaseClient, householdId: string, state: State, options: { youtubeKey?: string; today?: string } = {}) {
    const youtubeKey = options.youtubeKey?.trim(), today = options.today ?? new Date().toISOString().slice(0, 10);
    const claim = await call<{ claimed?: boolean; youtube?: boolean }>(admin, 'claim_recommendation_refresh', { cookbook_id: householdId, min_seconds: REFRESH_SECONDS, youtube_seconds: YOUTUBE_SECONDS, want_youtube: !!youtubeKey });
    if (!claim?.claimed) return { refreshed: false, added: 0, warnings: [] as string[], recommendations: await listRecommendations(admin, householdId) };
    const found: PickInput[] = [], warnings: string[] = [];
    if (claim.youtube && youtubeKey) {
        for (const query of youtubeQueries(state, today)) {
            try { found.push(...(await searchYoutube(youtubeKey, query.q)).map(pick => ({ ...pick, reason: query.reason }))); }
            catch { warnings.push('YouTube could not be searched just now.'); break; }
        }
    }
    const feeds = (state.settings.recommendationFeeds ?? []).slice(0, MAX_FEEDS);
    const results = await Promise.allSettled(feeds.map(async feed => {
        const page = await publicFetch(feed, FEED_BYTES, { accept: 'application/rss+xml, application/atom+xml, application/xml;q=0.9, text/xml;q=0.8', types: FEED_TYPES });
        const parsed = parseFeed(page.text, page.url);
        return parsed.items.map(item => ({ ...item, reason: parsed.title ? 'New from ' + shorten(parsed.title) : 'New from a site you follow' }));
    }));
    results.forEach((result, i) => {
        if (result.status === 'fulfilled') found.push(...result.value);
        else { let host = 'A feed'; try { host = new URL(feeds[i]).hostname; } catch { /* Keep the generic name. */ } warnings.push(host + ' could not be read.'); }
    });
    const { picks } = cleanPicks(found, state, 50);
    const added = picks.length ? await call<number>(admin, 'add_recommendations', { cookbook_id: householdId, picks }) : 0;
    return { refreshed: true, added, warnings, recommendations: await listRecommendations(admin, householdId) };
}
