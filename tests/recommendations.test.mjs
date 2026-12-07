import test from 'node:test';
import assert from 'node:assert/strict';
import { initialState, blankRecipe, parseIngredient } from '../supabase/functions/_shared/domain.ts';
import { applyCommand } from '../supabase/functions/_shared/commands.ts';
import { readBackup } from '../supabase/functions/_shared/backup.ts';
import { cleanPicks, parseFeed, youtubeQueries } from '../supabase/functions/_shared/recommendations.ts';
import { fixture } from './fixtures/backend.mjs';

const HOUR = 3600000;
const saved = (sourceUrl, extra = {}) => ({ ...blankRecipe(), id: crypto.randomUUID(), title: '[Sample] Saved', sourceUrl, ingredients: [parseIngredient('1 onion')], steps: ['Cook.'], ...extra });
const rss = `<?xml version="1.0"?><rss version="2.0" xmlns:media="http://search.yahoo.com/mrss/" xmlns:dc="http://purl.org/dc/elements/1.1/"><channel><title>Example Kitchen</title><link>https://example.com/</link>
<item><title><![CDATA[Weeknight <b>Lentil</b> Soup &amp; Bread]]></title><link>https://example.com/lentil-soup?utm_source=rss</link><dc:creator>Sam</dc:creator><media:content url="https://img.example.com/lentil.jpg" medium="image"/></item>
<item><title>Already saved</title><link>https://www.example.com/saved/</link></item>
<item><title>Plain link</title><link>http://example.com/insecure</link></item>
<item><title>Sneaky</title><link>javascript:alert(1)</link></item>
<item><title>Pie with a picture</title><link>https://example.com/pie</link><enclosure url="https://img.example.com/pie.png" type="image/png"/><description>&lt;p&gt;Hi&lt;/p&gt;</description></item>
<item><title>Inline photo</title><guid isPermaLink="true">https://example.com/inline</guid><description><![CDATA[<p><img src="/photos/inline.jpg"></p>]]></description></item>
</channel></rss>`;
const atom = `<feed xmlns="http://www.w3.org/2005/Atom"><title>Atom Eats</title><entry><title type="html">Tacos &lt;script&gt;x&lt;/script&gt;</title><link rel="self" href="https://atom.example.org/feed/1"/><link rel="alternate" type="text/html" href="/tacos"/><author><name>Robin</name></author></entry><entry><title>No link</title></entry></feed>`;

function mockWeb(t, routes) {
    const original = globalThis.fetch, seen = [];
    t.after(() => { globalThis.fetch = original; });
    globalThis.fetch = async input => {
        const url = String(input instanceof Request ? input.url : input);
        if (url.startsWith('https://cloudflare-dns.com/')) return new Response(JSON.stringify({ Status: 0, Answer: [{ type: 1, data: '93.184.216.34' }] }), { headers: { 'content-type': 'application/dns-json' } });
        seen.push(url);
        for (const [prefix, respond] of routes) if (url.startsWith(prefix)) return respond(url);
        return new Response('missing', { status: 404 });
    };
    return seen;
}
const feedResponse = body => () => new Response(body, { headers: { 'content-type': 'application/rss+xml; charset=utf-8' } });
function withFeeds(f, feeds, recipes = []) {
    let s = initialState();
    s = applyCommand(s, 'settings.save', { ...s.settings, categories: 'Dinner / Soups\nSides', recommendationFeeds: feeds.join('\n') }, crypto.randomUUID());
    for (const r of recipes) s = applyCommand(s, 'recipe.save', r, crypto.randomUUID());
    f.seed(s);
}

test('feeds are parsed into plain titles, https links and images', () => {
    const feed = parseFeed(rss, 'https://example.com/feed.xml');
    assert.equal(feed.title, 'Example Kitchen');
    assert.equal(feed.items[0].title, 'Weeknight Lentil Soup & Bread');
    assert.equal(feed.items[0].image, 'https://img.example.com/lentil.jpg');
    assert.equal(feed.items[0].author, 'Sam');
    assert.equal(feed.items.find(i => i.title === 'Pie with a picture').image, 'https://img.example.com/pie.png');
    assert.equal(feed.items.find(i => i.title === 'Inline photo').image, 'https://example.com/photos/inline.jpg');
    assert.equal(feed.items.length, 6);
    const entries = parseFeed(atom, 'https://atom.example.org/feed.xml');
    assert.deepEqual(entries.items, [{ url: 'https://atom.example.org/tacos', title: 'Tacos x', image: '', author: 'Robin' }]);
    assert.equal(parseFeed('<rss><item><title>Unclosed', 'https://example.com/').items.length, 0);
    assert.equal(parseFeed('not xml at all', 'https://example.com/').items.length, 0);
});

test('picks keep only public https links with titles, once, and skip the library', () => {
    const state = { ...initialState(), recipes: [saved('https://www.example.com/saved/')] };
    const { picks, skipped } = cleanPicks([
        ...parseFeed(rss, 'https://example.com/feed.xml').items,
        { url: 'https://example.com/lentil-soup', title: 'Duplicate' },
        { url: 'https://192.168.1.10/x', title: 'Private' },
        { url: 'https://kitchen.local/x', title: 'Local' },
        { url: 'https://www.tiktok.com/@cook/video/123', title: '  TikTok\n\tnoodles ', image: 'http://img.example.com/x.jpg' },
    ], state);
    assert.deepEqual(picks.map(p => p.url), ['https://example.com/lentil-soup', 'https://example.com/pie', 'https://example.com/inline', 'https://www.tiktok.com/@cook/video/123']);
    assert.equal(picks.at(-1).source, 'tiktok');
    assert.equal(picks.at(-1).title, 'TikTok noodles');
    assert.equal(picks.at(-1).image, '');
    assert.deepEqual(skipped.map(s => s.reason).sort(), ['This link is listed twice.', 'This recipe is already in CookBook.', 'Use a public https link.', 'Use a public https link.', 'Use a public https link.', 'Use a public https link.'].sort());
});

test('YouTube searches are few, varied by day and built from the household', () => {
    const state = { ...initialState(), recipes: [saved('', { title: 'Butter Chicken', favorite: true })] };
    state.settings.categories = ['Dinner / Soups'];
    const queries = youtubeQueries(state, '2026-12-07');
    assert.deepEqual(queries.map(q => q.q), ['Butter Chicken recipe', 'easy soups recipe', 'winter dinner recipe']);
    assert.equal(queries[0].reason, 'Because you like Butter Chicken');
    assert.ok(youtubeQueries({ ...initialState() }, '2026-07-01').every(q => q.q.length <= 100));
    assert.equal(youtubeQueries({ ...initialState() }, '2026-07-01').at(-1).q, 'summer dinner recipe');
});

test('feed settings accept only https addresses and survive a backup', () => {
    let s = initialState();
    const save = feeds => applyCommand(s, 'settings.save', { ...s.settings, categories: s.settings.categories.join('\n'), recommendationFeeds: feeds }, crypto.randomUUID());
    assert.throws(() => save('http://example.com/feed'), /https/);
    assert.throws(() => save('not a url'), /https/);
    assert.throws(() => save(Array.from({ length: 11 }, (_, i) => 'https://example.com/' + i).join('\n')), /up to 10/);
    s = save('https://example.com/feed.xml\n\nhttps://example.com/feed.xml\nhttps://example.org/rss#top');
    assert.deepEqual(s.settings.recommendationFeeds, ['https://example.com/feed.xml', 'https://example.org/rss']);
    const kept = applyCommand(s, 'settings.save', { ...s.settings, categories: s.settings.categories.join('\n') }, crypto.randomUUID());
    assert.deepEqual(kept.settings.recommendationFeeds, s.settings.recommendationFeeds, 'saving other settings keeps the feeds');
    assert.equal(save('').settings.recommendationFeeds, undefined);
    assert.deepEqual(readBackup({ format: 'cookbook-household-v1', state: s }).settings.recommendationFeeds, s.settings.recommendationFeeds);
});

test('refresh reads feeds, skips saved links, and is rate limited per cookbook', async t => {
    const f = fixture();
    withFeeds(f, ['https://example.com/feed.xml', 'https://broken.example.org/feed'], [saved('https://example.com/saved')]);
    const seen = mockWeb(t, [['https://example.com/feed.xml', feedResponse(rss)], ['https://broken.example.org/', () => new Response('nope', { status: 500 })]]);
    assert.deepEqual((await f.send('recommendations')).data, { recommendations: [] });
    const first = await f.send('recommendations/refresh', { method: 'POST', body: {} });
    assert.equal(first.response.status, 200, JSON.stringify(first.data));
    assert.equal(first.data.refreshed, true);
    assert.equal(first.data.added, 3);
    assert.deepEqual(first.data.warnings, ['broken.example.org could not be read.']);
    assert.ok(first.data.recommendations.every(r => r.url.startsWith('https://') && r.reason === 'New from Example Kitchen'));
    assert.ok(!seen.some(url => url.includes('googleapis')), 'no YouTube search without a key');
    const again = await f.send('recommendations/refresh', { method: 'POST', body: {} });
    assert.equal(again.data.refreshed, false);
    assert.equal(again.data.recommendations.length, 3);
    assert.equal(seen.filter(url => url.startsWith('https://example.com/feed.xml')).length, 1, 'a rate-limited refresh fetches nothing');
    f.clock.now += 7 * HOUR;
    assert.equal((await f.send('recommendations/refresh', { method: 'POST', body: {} })).data.refreshed, true);
    assert.equal(f.recommendations.length, 3, 'known links are not added twice');
});

test('Not for us hides a pick for the whole household and it never returns', async t => {
    const f = fixture();
    withFeeds(f, ['https://example.com/feed.xml']);
    mockWeb(t, [['https://example.com/feed.xml', feedResponse(rss)]]);
    const { recommendations } = (await f.send('recommendations/refresh', { method: 'POST', body: {} })).data;
    const target = recommendations.find(r => r.url === 'https://example.com/pie');
    assert.deepEqual((await f.send('recommendations/dismiss', { method: 'POST', body: { id: target.id }, token: 'valid-second' })).data, { dismissed: true });
    assert.ok(!(await f.send('recommendations')).data.recommendations.some(r => r.id === target.id), 'the other login no longer sees it');
    f.clock.now += 7 * HOUR;
    await f.send('recommendations/refresh', { method: 'POST', body: {} });
    assert.ok(!(await f.send('recommendations')).data.recommendations.some(r => r.url === target.url));
    assert.equal((await f.send('recommendations/dismiss', { method: 'POST', body: { id: 'not-an-id' } })).response.status, 400);
    assert.equal((await f.send('recommendations', { token: '' })).response.status, 401);
    assert.equal((await f.send('recommendations', { token: 'unconfirmed' })).response.status, 401);
});

test('YouTube is searched with a key, safely and at most about daily', async t => {
    const f = fixture('owner', undefined, [], { youtubeKey: 'synthetic-youtube-key' });
    withFeeds(f, [], [saved('', { title: 'Butter Chicken', favorite: true })]);
    const youtube = url => {
        const q = new URL(url).searchParams;
        assert.equal(q.get('safeSearch'), 'strict'); assert.equal(q.get('type'), 'video'); assert.equal(q.get('maxResults'), '3'); assert.equal(q.get('part'), 'snippet');
        const id = (q.get('q').replace(/\W/g, '') + 'xxxxxxxx').slice(0, 11);
        return Response.json({ items: [{ id: { videoId: id }, snippet: { title: 'Cozy &#39;' + q.get('q') + '&#39;', channelTitle: 'Chef &amp; Co', thumbnails: { high: { url: 'https://i.ytimg.com/vi/' + id + '/hqdefault.jpg' } } } }, { id: { videoId: 'bad id!' }, snippet: { title: 'Broken' } }] });
    };
    const seen = mockWeb(t, [['https://www.googleapis.com/youtube/v3/search', youtube]]);
    const first = (await f.send('recommendations/refresh', { method: 'POST', body: {} })).data;
    assert.equal(seen.length, 3);
    assert.equal(first.added, 3);
    const pick = first.recommendations.find(r => r.reason === 'Because you like Butter Chicken');
    assert.equal(pick.source, 'youtube'); assert.equal(pick.title, "Cozy 'Butter Chicken recipe'"); assert.equal(pick.author, 'Chef & Co');
    assert.match(pick.url, /^https:\/\/www\.youtube\.com\/watch\?v=[\w-]{11}$/);
    f.clock.now += 7 * HOUR;
    assert.equal((await f.send('recommendations/refresh', { method: 'POST', body: {} })).data.refreshed, true);
    assert.equal(seen.length, 3, 'the six-hour refresh does not spend YouTube quota again');
    f.clock.now += 14 * HOUR;
    await f.send('recommendations/refresh', { method: 'POST', body: {} });
    assert.equal(seen.length, 6, 'YouTube is searched again the next day');
});

test('a schedule refreshes with its secret and never without one', async t => {
    const secret = 'synthetic-cron-secret-0123456789abcdef';
    mockWeb(t, [['https://example.com/feed.xml', feedResponse(rss)]]);
    const f = fixture('owner', undefined, [], { cronSecret: secret });
    withFeeds(f, ['https://example.com/feed.xml']);
    assert.equal((await f.send('recommendations/refresh', { method: 'POST', body: {}, token: '', origin: '', headers: { 'x-cookbook-cron': secret.replace(/0/, '1') } })).response.status, 403);
    const ok = await f.send('recommendations/refresh', { method: 'POST', body: {}, token: '', origin: '', household: '', headers: { 'x-cookbook-cron': secret } });
    assert.deepEqual(ok.data, { refreshed: true, added: 4 });
    const none = fixture();
    assert.equal((await none.send('recommendations/refresh', { method: 'POST', body: {}, token: '', origin: '', headers: { 'x-cookbook-cron': 'anything' } })).response.status, 403);
    const short = fixture('owner', undefined, [], { cronSecret: 'too-short' });
    assert.equal((await short.send('recommendations/refresh', { method: 'POST', body: {}, token: '', origin: '', headers: { 'x-cookbook-cron': 'too-short' } })).response.status, 403);
});

test('a missing database update gives a quiet 503', async () => {
    const f = fixture(), rpc = f.admin.rpc.bind(f.admin);
    f.admin.rpc = async (name, input) => name.includes('recommendation') ? { data: null, error: { code: 'PGRST202', message: 'missing' } } : rpc(name, input);
    const result = await f.send('recommendations');
    assert.equal(result.response.status, 503);
    assert.match(result.data.error, /not available/);
});
