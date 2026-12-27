import test from 'node:test';
import assert from 'node:assert/strict';
import { initialState, blankRecipe, parseIngredient } from '../supabase/functions/_shared/domain.ts';
import { applyCommand } from '../supabase/functions/_shared/commands.ts';
import { barcode, estimateRecipe, foodSources, gramsOf, openFoodFactsFood, rankFoods, usdaFood } from '../supabase/functions/_shared/foods.ts';
import { fixture } from './fixtures/backend.mjs';

// Made-up foods in the shape each service answers with.
const nutrients = (kcal, protein = 1, carbs = 2, fat = 3) => [
    { nutrientId: 1008, unitName: 'KCAL', value: kcal }, { nutrientId: 1003, unitName: 'G', value: protein },
    { nutrientId: 1005, unitName: 'G', value: carbs }, { nutrientId: 1004, unitName: 'G', value: fat },
];
const plain = (fdcId, description, kcal, extra = {}) => ({ fdcId, description, dataType: 'SR Legacy', foodNutrients: nutrients(kcal), ...extra });
const bar = { fdcId: 900, description: 'SAMPLE OAT BAR', dataType: 'Branded', brandOwner: 'SAMPLE FOODS', gtinUpc: '00012345678905', servingSize: 40, servingSizeUnit: 'g', householdServingFullText: '1 BAR', foodNutrients: nutrients(400, 10, 60, 12) };
const product = { product_name: 'Sample oat bar', brands: 'Sample,Other', serving_size: '1 bar (40 g)', serving_quantity: '40', nutriments: { 'energy-kcal_100g': 410, proteins_100g: 9, carbohydrates_100g: 61, fat_100g: 13, sodium_100g: 0.25, 'vitamin-d_100g': 0.000002 } };
const CODE = '012345678905';

function web(routes) {
    const seen = [];
    const get = async (input, init = {}) => {
        const url = new URL(String(input)), body = init.body ? JSON.parse(init.body) : null;
        seen.push({ url, body, headers: init.headers });
        const answer = await routes({ url, body });
        return answer instanceof Response ? answer : answer === null ? new Response('{"status":0}', { status: 404 }) : Response.json(answer);
    };
    return { seen, sources: options => foodSources({ usdaKey: 'test-key', fetch: get, ...options }), get };
}

test('USDA foods keep amounts per 100 g, convert units and leave unknown amounts out', () => {
    const food = usdaFood({ ...plain(7, 'Milk, whole', 61), foodNutrients: [...nutrients(61), { nutrientId: 1110, unitName: 'IU', value: 51 }, { nutrientId: 1177, unitName: 'UG', value: 5 }, { nutrientId: 1104, unitName: 'IU', value: 162 }, { nutrientId: 1093, unitName: 'MG', value: 43 }, { nutrientId: 1087, unitName: 'MG', value: null }] });
    assert.deepEqual(food.per100, { calories: 61, protein: 1, carbs: 2, fat: 3, sodium: 43, folate: 5, vitaminD: 1.275 });
    const full = usdaFood({ fdcId: 8, description: 'Egg, whole, raw', foodNutrients: [{ nutrient: { id: 2047, unitName: 'kcal' }, amount: 140 }, { nutrient: { id: 1062, unitName: 'kJ' }, amount: 600 }], foodPortions: [{ amount: 1, modifier: 'large', gramWeight: 50, measureUnit: { name: 'undetermined' } }, { portionDescription: 'Quantity not specified', gramWeight: 60 }, { amount: 1, measureUnit: { name: 'cup' }, gramWeight: 243 }] });
    assert.equal(full.per100.calories, 140);
    assert.deepEqual(full.portions, [{ label: '1 large', quantity: 50 }, { label: '1 cup', quantity: 243 }]);
    assert.equal(usdaFood({ fdcId: 0, description: 'x' }), null);
    assert.equal(usdaFood({ fdcId: 1, description: '' }), null);
});

test('packages keep their serving, and drinks are measured in ml', () => {
    const food = usdaFood(bar);
    assert.equal(food.name, 'Sample oat bar');
    assert.equal(food.brand, 'Sample foods');
    assert.deepEqual(food.portions, [{ label: '1 serving (1 bar)', quantity: 40 }]);
    assert.equal(usdaFood({ ...bar, servingSize: 355, servingSizeUnit: 'MLT' }).basis, 'ml');
    assert.deepEqual(usdaFood({ ...bar, servingSizeUnit: 'IU' }).portions, []);
});

test('Open Food Facts amounts move from grams to the usual units', () => {
    const food = openFoodFactsFood(product, CODE);
    assert.deepEqual(food.per100, { calories: 410, protein: 9, carbs: 61, fat: 13, sodium: 250, vitaminD: 2 });
    assert.deepEqual(food.portions, [{ label: '1 serving (1 bar (40 g))', quantity: 40 }]);
    assert.equal(openFoodFactsFood({ product_name: 'x', nutriments: { energy_100g: 418.4 } }, CODE).per100.calories, 100);
    // Typing mistakes in volunteer data don't become a million calories.
    assert.deepEqual(openFoodFactsFood({ product_name: 'x', nutriments: { 'energy-kcal_100g': 99999, proteins_100g: 900, fat_100g: -1 } }, CODE).per100, {});
    assert.equal(openFoodFactsFood({ product_name: '', nutriments: {} }, CODE), null);
});

test('barcodes need the right length and check digit', () => {
    assert.equal(barcode(' 0123-4567 8905 '), CODE);
    assert.equal(barcode('4006381333931'), '4006381333931');
    assert.equal(barcode('96385074'), '96385074');
    for (const bad of ['012345678906', '123', 'https://example.test', '', null, '0123456789051234']) assert.throws(() => barcode(bad), { status: 400 });
});

test('search asks for plain foods and packages, plain first, and skips foods without calories', async () => {
    const { seen, sources } = web(({ body }) => ({ foods: body.dataType.includes('Branded') ? [bar] : [plain(1, 'Oats, raw', 380), { ...plain(2, 'Oat bran', 1), foodNutrients: [] }] }));
    assert.deepEqual((await sources().search(' oat <bar> ')).map(f => f.id), ['usda:1', 'usda:900']);
    assert.equal(seen[0].body.query, 'oat  bar');
    assert.equal(seen[0].url.searchParams.get('api_key'), 'test-key');
    await assert.rejects(sources().search('a'), /two letters/);
});

test('a barcode uses the more complete record, and one service failing is not a failure', async () => {
    const both = web(({ url }) => url.hostname === 'world.openfoodfacts.org' ? { status: 1, product } : { foods: [bar] });
    assert.equal((await both.sources().byBarcode(CODE)).id, 'off:' + CODE);
    assert.equal(both.seen.find(r => r.url.hostname === 'world.openfoodfacts.org').headers['User-Agent'], 'HealthyTracking/1.0');
    const patchy = web(({ url }) => url.hostname === 'world.openfoodfacts.org' ? { status: 1, product: { ...product, nutriments: { 'energy-kcal_100g': 410 } } } : { foods: [bar] });
    assert.equal((await patchy.sources().byBarcode(CODE)).id, 'usda:900');
    const down = web(({ url }) => url.hostname === 'world.openfoodfacts.org' ? new Response('', { status: 500 }) : { foods: [bar] });
    assert.equal((await down.sources().byBarcode(CODE)).id, 'usda:900');
    // USDA search can answer with other products; only the same barcode counts.
    const other = web(({ url }) => url.hostname === 'world.openfoodfacts.org' ? null : { foods: [{ ...bar, gtinUpc: '4006381333931' }] });
    assert.equal(await other.sources().byBarcode(CODE), null);
    const offline = web(() => { throw new TypeError('no network'); });
    await assert.rejects(offline.sources().byBarcode(CODE), { status: 503 });
});

test('limits and refusals say what to do next', async () => {
    const limited = web(() => new Response('', { status: 429 }));
    await assert.rejects(limited.sources().search('rice'), /limit for now/);
    const broken = web(() => new Response('<html>'));
    await assert.rejects(broken.sources().search('rice'), /couldn’t be read/);
});

test('ingredients prefer the raw plain food over prepared ones', () => {
    const foods = [plain(1, 'Onion rings, breaded, frozen', 270), plain(2, 'Onions, cooked, boiled', 44), plain(3, 'Babyfood, onions', 30), plain(4, 'Onions, raw', 40), plain(5, 'Leeks, raw', 61)].map(usdaFood);
    assert.deepEqual(rankFoods('large yellow onion, chopped', foods).map(f => f.id).slice(0, 1), ['usda:4']);
    assert.ok(!rankFoods('onion', foods).some(f => f.id === 'usda:5'));
});

test('weights come from the recipe or the food’s own measures, never a guess', () => {
    const food = usdaFood(plain(1, 'Flour', 364, { foodMeasures: [{ disseminationText: '1 cup', gramWeight: 125 }] }));
    const egg = usdaFood(plain(2, 'Egg, whole, raw', 143, { foodMeasures: [{ disseminationText: '1 small', gramWeight: 38 }, { disseminationText: '1 large', gramWeight: 50 }] }));
    const garlic = usdaFood(plain(3, 'Garlic, raw', 149, { foodMeasures: [{ disseminationText: '3 cloves', gramWeight: 9 }] }));
    const bare = usdaFood(plain(4, 'Something', 100));
    const grams = (text, f) => { const value = gramsOf(parseIngredient(text), f); return value === null ? null : Math.round(value); };
    assert.equal(grams('2 cups flour', food), 250);
    assert.equal(grams('8 tbsp flour', food), 63);
    assert.equal(grams('1 lb flour', food), 454);
    assert.equal(grams('3 eggs', egg), 150);
    assert.equal(grams('2 small eggs', egg), 76);
    assert.equal(grams('2 cloves garlic', garlic), 6);
    assert.equal(grams('1 cup water', bare), 237);
    assert.equal(grams('1 cup something', bare), null);
    assert.equal(grams('2 something', bare), null);
    assert.equal(grams('salt', bare), null);
});

test('a recipe estimate shows what was counted and what was not', async () => {
    const { seen, sources } = web(({ url, body }) => {
        if (url.pathname.endsWith('/foods')) return body.fdcIds.map(id => ({ fdcId: id, description: 'full', foodNutrients: [], foodPortions: [{ amount: 1, measureUnit: { name: 'cup' }, gramWeight: 185 }] }));
        const words = body.query;
        if (words === 'rice') return { foods: [plain(1, 'Rice, white, raw', 365)] };
        if (words === 'boneless skinless chicken thigh') return { foods: [] };
        if (words === 'chicken thigh') return { foods: [plain(2, 'Chicken, thigh, raw', 121)] };
        if (words === 'salt') return { foods: [plain(3, 'Salt, table', 0)] };
        return { foods: [] };
    });
    const lines = ['2 cups rice', '1 lb boneless skinless chicken thighs', 'salt', '1 tsp moonbeam dust'].map(parseIngredient);
    const result = await estimateRecipe(lines, sources());
    assert.deepEqual(result.map(l => [l.status, l.food?.id ?? null, l.grams && Math.round(l.grams)]), [['counted', 'usda:1', 370], ['counted', 'usda:2', 454], ['noAmount', 'usda:3', null], ['noFood', null, null]]);
    assert.deepEqual(result.map(l => l.ingredientId), lines.map(l => l.id));
    assert.equal(seen.filter(r => r.url.pathname.endsWith('/foods')).length, 1, 'household measures come in one request');
});

// The order and names USDA answered with in December 2026, shortened.
const RICE = ['Beans and white rice', 'Rice, white, puffed', 'Rice, white, cooked, glutinous', 'Flour, rice, white, unenriched', 'Rice flour, white, unenriched', 'Rice, white, cooked, no added fat', 'Rice, white, glutinous, unenriched, uncooked', 'Rice, white, with corn, no added fat', 'White rice, flour, pre-gelatinized', 'Rice mix, white and wild, flavored, unprepared', 'Rice, white, long grain, unenriched, raw', 'Rice, white, medium-grain, cooked, unenriched', 'Rice, white, medium-grain, raw, unenriched'];
const EGGS = ['Eggs, Grade A, Large, egg white', 'Eggs, Grade A, Large, egg whole', 'Eggs, Grade A, Large, egg yolk', 'Egg, Benedict', 'Egg, creamed', 'Egg, deviled', 'Bagels, egg', 'Egg burrito', 'Egg omelet or scrambled egg, no added fat', 'Duck egg, cooked', 'Egg, whole, pickled', 'Egg, whole, raw'];

test('plain ingredients win over dishes and processed foods in real USDA answers', () => {
    const best = (name, list) => rankFoods(name, list.map((text, i) => usdaFood(plain(i + 1, text, 100))))[0].name;
    assert.equal(best('white rice', RICE), 'Rice, white, long grain, unenriched, raw');
    assert.equal(best('eggs', EGGS), 'Egg, whole, raw');
    assert.match(best('rice flour', RICE), /flour/i, 'flour is right when the recipe says flour');
});

test('everyday ingredients find their plain food among USDA\u2019s dishes', () => {
    const best = (name, ...list) => rankFoods(name, list.map((text, i) => usdaFood(plain(i + 1, text, 100))))[0].name;
    assert.equal(best('chicken breasts', 'Lunchmeat, chicken breast, sliced', 'Chicken breast tenders, breaded, uncooked', 'Chicken breast, stewed, skin eaten', 'Chicken, breast, boneless, skinless, raw'), 'Chicken, breast, boneless, skinless, raw');
    assert.equal(best('milk', 'Coconut milk', 'Crackers, milk', 'Goat milk', 'Milk, human', 'Milk, malted', 'Milk, NFS'), 'Milk, NFS');
    assert.equal(best('butter', 'Fruit butter', 'Butter, tub', 'Butter, light', 'Butter, NFS'), 'Butter, NFS');
    assert.equal(best('salmon', 'Lomi salmon', 'Salmon salad', 'Fish, salmon, fried', 'Fish, salmon, NFS', 'Fish, salmon, raw'), 'Fish, salmon, raw');
    assert.equal(best('chicken broth', 'Chicken, canned, no broth', 'Soup, chicken broth, ready-to-serve'), 'Soup, chicken broth, ready-to-serve');
    assert.equal(best('greek yogurt', 'Yogurt, Greek, with oats', 'Yogurt, Greek, whole milk, plain'), 'Yogurt, Greek, whole milk, plain');
});

test('whole vegetables, fillets, shredded cheese and cans are weighed as written', async () => {
    const weigh = (text, measures) => gramsOf(parseIngredient(text), { name: 'x', basis: 'g', per100: {}, portions: measures.map(([label, quantity]) => ({ label, quantity })) });
    assert.equal(weigh('2 carrots', [['1 piece/slice', 5], ['1 regular carrot', 60]]), 120);
    assert.equal(weigh('2 salmon fillets', [['1 cup', 135], ['0.5 fillet', 198]]), 792);
    assert.equal(weigh('1 cup shredded cheddar cheese', [['1 cup, diced', 132], ['1 cup, shredded', 113]]), 113);
    const asked = [], sources = { plain: async query => { asked.push(query); return query.endsWith('canned') ? [usdaFood(plain(1, 'Beans, black, canned, drained', 91))] : []; }, details: async () => [] };
    const [can] = await estimateRecipe([parseIngredient('1 can black beans')], sources);
    assert.deepEqual([asked, can.food.per100.calories, can.status], [['black bean canned'], 91, 'unclearAmount']);
});

test('one slow batch of measures does not lose the whole estimate', async () => {
    let calls = 0; const sources = { plain: async query => [usdaFood(plain(query.length * 100 + query.charCodeAt(0), query, 50))], details: async () => { if (!calls++) throw new Error('slow'); return []; } };
    const names = Array.from({ length: 24 }, (_, i) => '1 cup ' + String.fromCharCode(97 + i).repeat(4 + i % 3) + 'o');
    assert.equal((await estimateRecipe(names.map(parseIngredient), sources)).length, 24);
    assert.equal(calls, 2);
    await assert.rejects(estimateRecipe([parseIngredient('1 cup kale')], { ...sources, details: async () => { throw new Error('down'); } }), /down/);
});

test('an estimate reads far enough down and picks a close match whose measures fit', async () => {
    const { seen, sources } = web(({ url, body }) => {
        if (url.pathname.endsWith('/foods')) return body.fdcIds.map(id => ({ fdcId: id, description: 'full', foodNutrients: [], foodPortions: id === 13 ? [{ amount: 1, modifier: 'cup', gramWeight: 195 }] : [] }));
        return { foods: RICE.map((text, i) => plain(i + 1, text, 365)).slice(0, body.pageSize) };
    });
    const [cups, pounds] = await estimateRecipe(['2 cups white rice', '1 lb white rice'].map(parseIngredient), sources());
    assert.deepEqual([cups.status, cups.food.name, cups.grams], ['counted', 'Rice, white, medium-grain, raw, unenriched', 390]);
    assert.equal(cups.choices[0].id, cups.food.id, 'the chosen food leads the choices');
    assert.equal(new Set(cups.choices.map(f => f.id)).size, cups.choices.length);
    assert.equal(pounds.food.name, 'Rice, white, long grain, unenriched, raw', 'a weight needs no measure');
    assert.ok(seen[0].body.pageSize >= 50);
    assert.equal(seen.length, 2, 'one search and one request for measures');
});

test('the routes need a login and answer over the API', async t => {
    const { get } = web(({ url, body }) => url.pathname.endsWith('/foods') ? [] : { foods: body?.dataType?.includes('Branded') ? [] : [plain(1, 'Rice, white, raw', 365)] });
    const original = globalThis.fetch; t.after(() => { globalThis.fetch = original; }); globalThis.fetch = get;
    const f = fixture();
    const recipe = { ...blankRecipe(), id: 'rice', title: '[Sample] Rice', ingredients: [parseIngredient('400 g rice')], steps: ['Cook.'] };
    f.seed(applyCommand(initialState(), 'recipe.save', recipe, crypto.randomUUID()));
    assert.equal((await f.send('foods/search', { method: 'POST', body: { query: 'rice' }, token: null })).response.status, 401);
    assert.equal((await f.send('foods/search', { method: 'POST', body: { query: 'rice' } })).data.foods[0].name, 'Rice, white, raw');
    assert.equal((await f.send('foods/barcode', { method: 'POST', body: { code: '12' } })).response.status, 400);
    assert.equal((await f.send('foods/estimate', { method: 'POST', body: { recipeId: 'missing' } })).response.status, 404);
    const estimate = (await f.send('foods/estimate', { method: 'POST', body: { recipeId: 'rice' } })).data;
    assert.equal(estimate.lines[0].grams, 400);
    assert.equal(estimate.updatedAt, f.row.state.recipes[0].updatedAt);
    assert.equal(f.calls.writes, 0, 'an estimate changes nothing');
});
