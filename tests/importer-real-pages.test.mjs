// Regressions from running the importer on real recipe pages (Dec 7). Each fixture is a
// small hand-written reproduction of the raw strings those pages served.
import test from 'node:test';
import assert from 'node:assert/strict';
import { extractPage, fetchSource, importLink, plain, readableText, looksLikeRecipe } from '../supabase/functions/_shared/importer.ts';
import { parseIngredient } from '../supabase/functions/_shared/domain.ts';

const jsonld = value => '<script type="application/ld+json">' + JSON.stringify(value).replace(/</g, '\\u003c') + '</script>';
const recipe = extra => ({ '@context': 'https://schema.org', '@type': 'Recipe', name: 'Sample', recipeYield: '4', recipeIngredient: ['1 onion'], recipeInstructions: [{ '@type': 'HowToStep', text: 'Cook.' }], ...extra });
const line = text => { const { amount, unit, name, note } = parseIngredient(text); return { amount, unit, name, note }; };

test('1. double-encoded and named entities decode fully (SBS)', () => {
    const d = extractPage(jsonld(recipe({ name: 'Butter chicken &amp;amp; rice', recipeIngredient: ['1&amp;nbsp;tbsp peeled, finely grated root ginger', '2&amp;nbsp;tsp garam masala'] })), 'https://www.sbs.com.au/food/recipe/x');
    assert.equal(d.recipe.title, 'Butter chicken & rice');
    assert.deepEqual(d.recipe.ingredients.map(i => [i.amount, i.unit, i.name]), [[1, 'tbsp', 'peeled, finely grated root ginger'], [2, 'tsp', 'garam masala']]);
    assert.equal(plain('Don&rsquo;t stir &ndash; wait&hellip; 12&Prime; pan, saut&eacute;, &copy; 2026 &darr; &frac12; &#x27;ok&#39;'), 'Don’t stir – wait… 12″ pan, sauté, © 2026 ↓ ½ \'ok\'');
    assert.equal(plain('&amp;lt;b&amp;gt;Bold&amp;lt;/b&amp;gt; &amp;unknown; 1 &lt; 2'), 'Bold &unknown; 1 < 2');
    assert.equal(readableText('<main><p>It&rsquo;s the cook&rsquo;s choice</p></main>'), 'It’s the cook’s choice');
});

test('2. attached metric units and dual measures keep the first measure (RecipeTin)', () => {
    assert.deepEqual(line('600g/ 1.2lb chicken thigh (boneless, skinless), cut into 3cm cubes'), { amount: 600, unit: 'g', name: 'chicken thigh', note: '1.2lb; boneless, skinless; cut into 3cm cubes' });
    assert.deepEqual(line('30g / 2 tbsp unsalted butter OR ghee'), { amount: 30, unit: 'g', name: 'unsalted butter OR ghee', note: '2 tbsp' });
    // A comma after a modifier is part of the name, not a preparation note.
    assert.equal(line('1 tbsp peeled, finely grated root ginger').name, 'peeled, finely grated root ginger');
    assert.deepEqual(line('1 onion, finely chopped'), { amount: 1, unit: '', name: 'onion', note: 'finely chopped' });
});

test('3. tablespoon abbreviations, attached or separate', () => {
    assert.deepEqual(line('5tbs natural yoghurt'), { amount: 5, unit: 'tbs', name: 'natural yoghurt', note: '' });
    assert.deepEqual(line('1tbs garam masala'), { amount: 1, unit: 'tbs', name: 'garam masala', note: '' });
    assert.deepEqual(line('2 tbsp. olive oil'), { amount: 2, unit: 'tbsp', name: 'olive oil', note: '' });
    assert.deepEqual(line('1 Tbl butter'), { amount: 1, unit: 'tbl', name: 'butter', note: '' });
    assert.deepEqual(line('1 tsp. salt'), { amount: 1, unit: 'tsp', name: 'salt', note: '' });
    assert.deepEqual(line('1tsp cumin'), { amount: 1, unit: 'tsp', name: 'cumin', note: '' });
    // Uppercase T is tablespoon; lowercase t and words such as "T-bone" are not units.
    assert.deepEqual(line('2 T sugar'), { amount: 2, unit: 'tbsp', name: 'sugar', note: '' });
    assert.equal(line('2 t sugar').unit, '');
    assert.deepEqual(line('2 T-bone steaks'), { amount: 2, unit: '', name: 'T-bone steaks', note: '' });
});

test('4. alternate measures and asides in parentheses go to the note', () => {
    assert.deepEqual(line('3 tbsp (65ml) vegetable oil (Note 3)'), { amount: 3, unit: 'tbsp', name: 'vegetable oil', note: '65ml; Note 3' });
    assert.deepEqual(line('3 tbsp (65ml) vegetable oil ((Note 3))'), { amount: 3, unit: 'tbsp', name: 'vegetable oil', note: '65ml; Note 3' });
    const passata = line('1 2/3 cups (400ml) tomato passata (tomato puree)');
    assert.ok(Math.abs(passata.amount - 5 / 3) < 1e-9);
    assert.deepEqual({ ...passata, amount: 0 }, { amount: 0, unit: 'cups', name: 'tomato passata', note: '400ml; tomato puree' });
    assert.deepEqual(line('100 ml (1/3 cup + 1 tbsp) cream (thickened or pure is fine)'), { amount: 100, unit: 'ml', name: 'cream', note: '1/3 cup + 1 tbsp; thickened or pure is fine' });
    assert.deepEqual(line('2 (14 oz) cans tomatoes'), { amount: 2, unit: 'cans', name: 'tomatoes', note: '14 oz' });
    assert.deepEqual(line('1 bunch coriander (optional)'), { amount: 1, unit: 'bunch', name: 'coriander', note: 'optional' });
    // WP Recipe Maker doubled the parentheses around its notes.
    const d = extractPage(jsonld(recipe({ recipeIngredient: ['600 g chicken thigh ((boneless, skinless)', '2 cloves garlic ((minced))'] })), 'https://www.recipetineats.com/x');
    assert.deepEqual(d.recipe.ingredients.map(i => [i.unit, i.name, i.note]), [['g', 'chicken thigh', 'boneless, skinless'], ['cloves', 'garlic', 'minced']]);
});

test('5. unicode fraction ranges become a range note like ASCII ranges', () => {
    const range = note => ({ amount: null, note: 'Quantity range ' + note + ': confirm the amount.' });
    for (const [text, unit, name, note] of [['½-¾ tsp chilli powder', 'tsp', 'chilli powder', '½-¾'], ['1½-2 cups stock', 'cups', 'stock', '1½-2'], ['2 ½ - 3 tbsp oil', 'tbsp', 'oil', '2 ½ - 3'], ['1 - 2 tbsp oil', 'tbsp', 'oil', '1 - 2'], ['5–6 garlic cloves', '', 'garlic cloves', '5–6']])
        assert.deepEqual(line(text), { ...range(note), unit, name }, text);
});

test('6. ingredient headings inside recipeIngredient become groups (Irish Times)', () => {
    const d = extractPage(jsonld(recipe({ recipeIngredient: ['For the marinade:', '500g chicken thighs', '2 tbsp yoghurt', 'For the sauce:', '1 onion, chopped', '400g tin tomatoes'] })), 'https://www.irishtimes.com/x');
    assert.deepEqual(d.recipe.ingredients.map(i => [i.group, i.name]), [['For the marinade', 'chicken thighs'], ['For the marinade', 'yoghurt'], ['For the sauce', 'onion'], ['For the sauce', 'tin tomatoes']]);
});

test('7. one HowToStep holding several paragraphs splits; named sections are kept', () => {
    const sbs = extractPage(jsonld(recipe({ recipeInstructions: [{ '@type': 'HowToStep', text: '<p>Mix the marinade and coat the chicken. Refrigerate for 1 hour (longer will not hurt).</p><p>When you&rsquo;re ready, heat the oil.<br>Fry the onion.</p><ul><li>Serve.</li></ul>' }] })), 'https://www.sbs.com.au/food/recipe/x');
    assert.deepEqual(sbs.recipe.steps, ['Mix the marinade and coat the chicken. Refrigerate for 1 hour (longer will not hurt).', 'When you’re ready, heat the oil.', 'Fry the onion.', 'Serve.']);
    // The same markup encoded as text, and paragraphs joined with no markup left at all.
    const encoded = extractPage(jsonld(recipe({ recipeInstructions: [{ '@type': 'HowToStep', text: 'Coat the chicken.&lt;/p&gt;&lt;p&gt;Heat the oil.\nFry.' }, { '@type': 'HowToStep', text: 'Rest (longer will not hurt).When ready, serve.' }] })), 'https://example.com/x');
    assert.deepEqual(encoded.recipe.steps, ['Coat the chicken.', 'Heat the oil.', 'Fry.', 'Rest (longer will not hurt). When ready, serve.']);
    const tin = extractPage(jsonld(recipe({ recipeInstructions: [
        { '@type': 'HowToSection', name: 'Chicken Tikka:', itemListElement: [{ '@type': 'HowToStep', text: 'Marinate the chicken.' }, { '@type': 'HowToStep', text: 'Grill it.' }] },
        { '@type': 'HowToSection', name: 'Sauce:', itemListElement: [{ '@type': 'HowToStep', text: 'Fry the spices.' }, { '@type': 'HowToStep', text: 'Add cream.' }] },
    ] })), 'https://www.recipetineats.com/x');
    assert.deepEqual(tin.recipe.steps, ['Chicken Tikka: Marinate the chicken.', 'Grill it.', 'Sauce: Fry the spices.', 'Add cream.']);
    // A single section is not labelled.
    const single = extractPage(jsonld(recipe({ recipeInstructions: [{ '@type': 'HowToSection', name: 'Method', itemListElement: [{ text: 'Cook.' }] }] })), 'https://example.com/x');
    assert.deepEqual(single.recipe.steps, ['Cook.']);
});

test('8. description words separated at paragraph boundaries (RecipeTin)', () => {
    for (const description of ['Tastes better than takeout and from supermarkets!Spice level: Low.', '<p>Tastes better than takeout and from supermarkets!</p><p>Spice level: Low.</p>', 'Tastes better than takeout and from supermarkets!&lt;/p&gt;&lt;p&gt;Spice level: Low.'])
        assert.equal(extractPage(jsonld(recipe({ description })), 'https://www.recipetineats.com/x').recipe.description, 'Tastes better than takeout and from supermarkets! Spice level: Low.', description);
    assert.equal(extractPage(jsonld(recipe({ description: 'Made in the U.S.A with 3.5 cups.' })), 'https://example.com/x').recipe.description, 'Made in the U.S.A with 3.5 cups.');
});

test('9. image URLs in meta tags have their entities decoded (Irish Times)', async () => {
    const page = '<html><head><meta property="og:image" content="https://www.irishtimes.com/resizer/v2/X.jpg?smart=true&amp;auth=abc123&amp;width=1200"></head><body>' + jsonld({ '@type': 'Recipe', name: 'Stew', recipeIngredient: ['1 onion'], recipeInstructions: ['Cook.'] }) + '</body></html>';
    const d = extractPage(page, 'https://www.irishtimes.com/food/recipes/stew');
    assert.equal(d.recipe.image, 'https://www.irishtimes.com/resizer/v2/X.jpg?smart=true&auth=abc123&width=1200');
});

test('10. times printed on the page fill in when structured data has none (Irish Times)', () => {
    const page = jsonld({ '@type': 'Recipe', name: 'Stew', recipeIngredient: ['1 onion'], recipeInstructions: ['Cook.'] }) + '<div class="info">Cooking Time : 40 mins Prep Time : 20 mins</div>';
    const d = extractPage(page, 'https://www.irishtimes.com/x');
    assert.equal(d.recipe.prepMinutes, 20);
    assert.equal(d.recipe.cookMinutes, 40);
    assert.ok(d.warnings.some(w => w.includes('read from the page text')));
    const both = extractPage(jsonld({ '@type': 'Recipe', name: 'Stew', prepTime: 'PT5M', recipeIngredient: ['1 onion'], recipeInstructions: ['Cook.'] }) + '<p>Prep Time: 20 mins</p>', 'https://example.com/x');
    assert.equal(both.recipe.prepMinutes, 5);
    assert.equal(extractPage(jsonld({ '@type': 'Recipe', name: 'Roast', recipeIngredient: ['1 onion'], recipeInstructions: ['Cook.'] }) + '<p>Cook time: 1 hr 15 mins</p>', 'https://example.com/x').recipe.cookMinutes, 75);
});

test('11. JSON-LD variants real pages ship are still found (Love and Lemons candidates)', () => {
    const body = { '@type': ['Recipe', 'NewsArticle'], name: 'Banana bread', recipeIngredient: ['3 ripe bananas'], recipeInstructions: ['Bake.'] };
    const pages = {
        unquotedType: '<script type=application/ld+json>' + JSON.stringify(body) + '</script>',
        extraAttributes: '<script id="wprm" class="yoast-schema-graph" data-x=\'1\' type="application/ld+json; charset=utf-8">' + JSON.stringify(body) + '</script>',
        bomAndComment: '<script type="application/ld+json">﻿<!--' + JSON.stringify(body) + '--></script>',
        cdata: '<script type="application/ld+json">//<![CDATA[\n' + JSON.stringify(body) + ';\n//]]></script>',
        rawNewlines: '<script type="application/ld+json">' + JSON.stringify(body).replace('Bake.', 'Bake.\n\tCool.') + '</script>',
        hasPart: jsonld({ '@graph': [{ '@type': 'WebPage', hasPart: [body] }] }),
        mainEntityOfPage: jsonld({ '@type': 'Article', mainEntityOfPage: { '@type': 'WebPage', mainEntity: body } }),
        arrayOfGraphs: jsonld([{ '@graph': [{ '@type': 'WebSite', name: 'Site' }] }, { '@graph': [body] }]),
        prefixedType: jsonld({ ...body, '@type': 'schema:Recipe' }),
    };
    for (const [name, page] of Object.entries(pages)) {
        const d = extractPage(page, 'https://www.loveandlemons.com/banana-bread-recipe/');
        assert.equal(d.recipe.title, 'Banana bread', name);
        assert.equal(d.recipe.ingredients[0]?.name, 'ripe bananas', name);
        assert.ok(!d.warnings.some(w => w.includes('could not be read')), name);
    }
    // The same recipe in two blocks (theme plus recipe plugin) is one recipe, not "multiple".
    const twice = extractPage(jsonld({ ...body, '@id': '#recipe' }) + jsonld({ '@graph': [{ ...body, '@id': '#recipe' }] }), 'https://example.com/x');
    assert.ok(!twice.warnings.some(w => w.includes('multiple')));
    // Other script types are ignored.
    assert.equal(extractPage('<script type="text/plain">' + JSON.stringify(body) + '</script><title>Page</title>', 'https://example.com/x').recipe.ingredients.length, 0);
});

// ---- 12. YouTube description through the Data API ----
async function withFetch(routes, run) { const original = globalThis.fetch, calls = []; globalThis.fetch = async (url, init) => { const u = String(url); calls.push(u); for (const [part, handler] of routes) if (u.includes(part)) return handler(u, init); if (u.includes('dns-query')) return Response.json({ Answer: [{ type: 1, data: '93.184.216.34' }] }); throw new Error('Unexpected fetch ' + u); }; try { return await run(calls); } finally { globalThis.fetch = original; } }
const blockedWatch = () => new Response('Sorry', { status: 429 });
const apiVideo = description => Response.json({ items: [{ snippet: { title: 'Easy butter chicken', channelTitle: 'Sample Kitchen', description, thumbnails: { high: { url: 'https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg' }, maxres: { url: 'https://i.ytimg.com/vi/dQw4w9WgXcQ/maxresdefault.jpg' } } } }] });
const recipeDescription = 'My favourite curry.\n\nINGREDIENTS\n500g chicken thigh\n2 tbsp butter\n1 cup cream\n\nMETHOD\nBrown the chicken. Add the rest.';

test('12. YouTube uses the Data API description when the watch page is blocked', async () => {
    const key = 'TEST-KEY-123';
    await withFetch([['googleapis.com/youtube/v3/videos', u => { const q = new URL(u).searchParams; assert.equal(q.get('id'), 'dQw4w9WgXcQ'); assert.equal(q.get('part'), 'snippet'); assert.equal(q.get('key'), key); return apiVideo(recipeDescription); }], ['youtube.com/watch', blockedWatch]], async calls => {
        const s = await fetchSource('https://youtu.be/dQw4w9WgXcQ', { youtubeApiKey: key });
        assert.equal(s.title, 'Easy butter chicken');
        assert.equal(s.author, 'Sample Kitchen');
        assert.equal(s.description, recipeDescription);
        assert.deepEqual(s.images, ['https://i.ytimg.com/vi/dQw4w9WgXcQ/maxresdefault.jpg']);
        assert.ok(s.warnings.some(w => w.includes('captions are unavailable')));
        assert.ok(!s.warnings.some(w => w.includes('does not include a recipe')));
        assert.ok(!calls.some(u => u.includes('/oembed')), 'oEmbed is not needed when the API answered');
        // The API host is DNS-verified like every other fetch.
        assert.ok(calls.some(u => u.includes('dns-query?name=www.googleapis.com')));
        const d = await importLink('https://www.youtube.com/watch?v=dQw4w9WgXcQ', { youtubeApiKey: key });
        assert.equal(d.text, recipeDescription);
        assert.equal(d.recipe.title, 'Easy butter chicken');
        assert.ok(!JSON.stringify(d).includes(key) && !JSON.stringify(s).includes(key), 'the key never reaches the draft');
    });
});

test('12. YouTube warns plainly when the description has no recipe, and falls back to oEmbed without a key', async () => {
    await withFetch([['googleapis.com/youtube/v3/videos', () => apiVideo('Thanks for watching! Subscribe for more.')], ['youtube.com/watch', blockedWatch]], async () => {
        const d = await importLink('https://youtu.be/dQw4w9WgXcQ', { youtubeApiKey: 'k' });
        assert.ok(d.warnings.some(w => w === 'The video description does not include a recipe. Paste the recipe to finish this draft.'));
    });
    // API failure: the error (which could echo the request) never reaches a warning; oEmbed still names the video.
    await withFetch([['googleapis.com/youtube/v3/videos', () => new Response('{"error":"bad key SECRET"}', { status: 400, headers: { 'content-type': 'application/json' } })], ['/oembed?', () => Response.json({ title: 'Video dish', author_name: 'Sample creator', thumbnail_url: 'https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg' })], ['youtube.com/watch', blockedWatch]], async () => {
        const s = await fetchSource('https://youtu.be/dQw4w9WgXcQ', { youtubeApiKey: 'SECRET' });
        assert.equal(s.title, 'Video dish');
        assert.ok(!JSON.stringify(s).includes('SECRET'));
        assert.ok(s.warnings.some(w => w.includes('Data API could not be reached')));
    });
    // No key: oEmbed for title and author, and a plain request to paste the recipe.
    await withFetch([['/oembed?', () => Response.json({ title: 'Video dish', author_name: 'Sample creator', thumbnail_url: 'https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg' })], ['youtube.com/watch', blockedWatch]], async calls => {
        const d = await importLink('https://youtu.be/dQw4w9WgXcQ', { youtubeApiKey: '' });
        assert.equal(d.recipe.title, 'Video dish');
        assert.equal(d.recipe.author, 'Sample creator');
        assert.ok(d.warnings.some(w => w.includes('description could not be read') && w.includes('Paste the recipe')));
        assert.ok(!calls.some(u => u.includes('googleapis.com')));
    });
    assert.equal(looksLikeRecipe(recipeDescription), true);
    assert.equal(looksLikeRecipe('Subscribe! New videos every week.'), false);
});
