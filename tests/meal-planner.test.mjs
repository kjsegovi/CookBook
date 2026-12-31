import test from 'node:test';
import assert from 'node:assert/strict';
import { avoiding } from '../supabase/functions/_shared/avoid.ts';
import { applyCommand } from '../supabase/functions/_shared/commands.ts';
import { blankRecipe, initialState, parseIngredient } from '../supabase/functions/_shared/domain.ts';
import { findRecipes, findWeek, readRecipe } from '../supabase/functions/_shared/new-recipes.ts';
import { suggestWeek } from '../supabase/functions/_shared/planner.ts';
import { fixture } from './fixtures/backend.mjs';
import { sampleFoodServices } from './fixtures/health-log.mjs';

const op = () => crypto.randomUUID(), DAY = '2027-01-14';
const dish = (id, calories = 600, extra = {}) => ({ ...blankRecipe(), id, title: id, servings: 2, ingredients: [parseIngredient('200 g rice')], steps: ['Cook.'], nutrition: { calories, protein: 40 }, ...extra });
const kitchen = (...recipes) => recipes.reduce((state, r) => applyCommand(state, 'recipe.save', r, op()), initialState());
const breakfast = (id, calories) => dish(id, calories, { categories: ['Breakfast'] });
const withSamples = async run => { const real = globalThis.fetch; globalThis.fetch = sampleFoodServices(); try { return await run(); } finally { globalThis.fetch = real; } };

test('a week can hold every meal, with no recipe twice and its own share of the calories', () => {
    const state = kitchen(breakfast('Oats', 500), breakfast('Feast', 1400), dish('Stew', 700), dish('Bowl', 650), dish('Salad', 600), dish('Curry', 720));
    const { dinners, note } = suggestWeek(state, { from: DAY, days: 2, slots: ['Breakfast', 'Lunch', 'Dinner'], goals: { calories: 2000, protein: 120 } });
    assert.deepEqual(dinners.map(d => d.date + d.slot), ['2027-01-14Breakfast', '2027-01-14Lunch', '2027-01-14Dinner', '2027-01-15Breakfast', '2027-01-15Lunch', '2027-01-15Dinner']);
    assert.equal(dinners[0].title, 'Oats'); assert.equal(new Set(dinners.map(d => d.recipeId)).size, 6); assert.equal(note, '');
    const used = new Set(dinners.map(d => d.recipeId)); assert.ok(dinners.every(d => d.swaps.every(s => !used.has(s.recipeId))));
    const next = applyCommand(state, 'plan.week', { meals: dinners }, op()); assert.deepEqual(next.plan.map(p => p.slot).sort(), ['Breakfast', 'Breakfast', 'Dinner', 'Dinner', 'Lunch', 'Lunch']);
    assert.throws(() => suggestWeek(state, { from: DAY, slots: ['Snack'] }), /which meals/);
    assert.ok(suggestWeek(state, { from: DAY, days: 1 }).dinners.every(d => d.slot === 'Dinner'), 'dinner unless asked otherwise');
});
test('leftovers follow the meal of the same slot', () => {
    const state = kitchen(dish('Pot', 650, { servings: 4 }), dish('Tray', 640, { servings: 4 }));
    const meals = [{ date: DAY, slot: 'Lunch', kind: 'cook', recipeId: 'Pot', cookServings: 4, eatServings: 2 }, { date: DAY, slot: 'Dinner', kind: 'cook', recipeId: 'Tray', cookServings: 4, eatServings: 2 },
        { date: '2027-01-15', slot: 'Lunch', kind: 'leftover', leftoverOf: DAY, recipeId: 'Pot', cookServings: 0, eatServings: 2 }, { date: '2027-01-15', slot: 'Dinner', kind: 'leftover', leftoverOf: DAY, recipeId: 'Tray', cookServings: 0, eatServings: 2 }];
    const { plan } = applyCommand(state, 'plan.week', { meals }, op());
    assert.deepEqual(plan.filter(p => p.kind === 'leftover').map(p => [p.slot, plan.find(q => q.id === p.batchId).recipeId]), [['Lunch', 'Pot'], ['Dinner', 'Tray']]);
});
test('changing a planned day cooks the new recipe and drops leftovers that won’t exist', () => {
    let state = kitchen(dish('Pot', 650, { servings: 4 }), dish('Soup', 500, { servings: 6 }));
    state = applyCommand(state, 'plan.week', { meals: [{ date: DAY, kind: 'cook', recipeId: 'Pot', cookServings: 4, eatServings: 2 }, { date: '2027-01-16', kind: 'leftover', leftoverOf: DAY, recipeId: 'Pot', cookServings: 0, eatServings: 2 }] }, op());
    const [cook, leftover] = state.plan;
    const swapped = applyCommand(state, 'plan.change', { id: cook.id, recipeId: 'Soup' }, op());
    assert.deepEqual(swapped.plan.map(p => [p.id, p.date, p.kind, p.recipeId, p.cookServings, p.eatServings]), [[cook.id, DAY, 'cook', 'Soup', 6, 2]]);
    const instead = applyCommand(state, 'plan.change', { id: leftover.id, recipeId: 'Soup' }, op());
    assert.deepEqual(instead.plan.map(p => [p.kind, p.recipeId, p.batchId]), [['cook', 'Pot', ''], ['cook', 'Soup', '']]);
    assert.throws(() => applyCommand(state, 'plan.change', { id: 'gone', recipeId: 'Soup' }, op()), /removed/);
    assert.throws(() => applyCommand(state, 'plan.change', { id: cook.id, recipeId: 'gone' }, op()));
});
test('ideas for a planned day leave out what is on the plan', () => {
    const state = applyCommand(kitchen(dish('Pot'), dish('Soup'), dish('Pie')), 'plan.save', { date: DAY, kind: 'cook', recipeId: 'Pot', cookServings: 2, eatServings: 2 }, op());
    assert.equal(suggestWeek(state, { from: DAY, days: 1 }).dinners.length, 0);
    const [idea] = suggestWeek(state, { from: DAY, days: 1, fresh: true }).dinners; assert.deepEqual([idea.title, ...idea.swaps.map(s => s.title)].sort(), ['Pie', 'Soup']);
});
test('foods someone leaves out stay out, without catching look-alikes', () => {
    const has = (words, line, title = 'Dish') => avoiding(words)({ title, ingredients: [parseIngredient(line)] });
    for (const [word, line] of [['dairy', '200 ml milk'], ['dairy', '50 g butter'], ['nuts', '30 g toasted walnuts'], ['gluten', '200 g flour'], ['vegetarian', '1 cup chicken stock'], ['vegetarian', '2 tbsp fish sauce'], ['vegan', '2 eggs'], ['shellfish', '12 prawns'], ['Mushrooms', '1 mushroom'], ['tomato', '3 tomatoes'], ['cilantro', 'fresh cilantro']]) assert.equal(has([word], line), true, `${word}: ${line}`);
    for (const [word, line] of [['dairy', '1 can coconut milk'], ['dairy', '2 tbsp peanut butter'], ['dairy', '1 butternut squash'], ['nuts', '1 tsp nutmeg'], ['gluten', '1 cup almond flour'], ['eggs', '1 eggplant'], ['vegetarian', '2 celery ribs'], ['pork', '1 graham cracker']]) assert.equal(has([word], line), false, `${word}: ${line}`);
    assert.equal(has(['pork'], '200 g rice', 'Pork fried rice'), true); assert.equal(has([], '1 egg'), false); assert.equal(has(['('], '1 egg'), false);
    const { dinners } = suggestWeek(kitchen(dish('Ham bake'), dish('Bean stew')), { from: DAY, days: 2, avoid: ['pork'] });
    assert.deepEqual(dinners.map(d => d.title), ['Bean stew']);
});
test('leaving out also covers cooked leftovers', () => {
    let state = kitchen(dish('Ham bake', 600, { servings: 4 }));
    state = applyCommand({ ...state, settings: { ...state.settings, autoLeftovers: false } }, 'cook', { recipeId: 'Ham bake', cookServings: 4, eatServings: 2, usage: [] }, op(), DAY + 'T18:00:00Z');
    assert.equal(suggestWeek(state, { from: '2027-01-15', days: 1 }).dinners.length, 1); assert.equal(suggestWeek(state, { from: '2027-01-15', days: 1, avoid: ['pork'] }).dinners.length, 0);
});

const found = (...urls) => ({ type: 'web_search_tool_result', content: urls.map(url => ({ url, title: 'Page' })) });
const idea = (url, extra = {}) => ({ title: 'Lemon chicken', url, why: 'Fits.', calories: 600, protein: 40, minutes: 30, ...extra });
const answers = (content, seen = []) => async (_, init) => { seen.push(JSON.parse(init.body)); return Response.json({ stop_reason: 'end_turn', content }); };
test('new ideas are real pages that aren’t saved yet, and Claude is told only about the meal', async () => {
    const state = applyCommand(kitchen(dish('Saved', 600, { sourceUrl: 'https://example.com/saved', favorite: true }), dish('Ham bake', 600, { favorite: true })), 'pantry.save', { name: 'secret tea', amount: null }, op()), seen = [];
    const urls = ['https://example.com/new', 'https://example.com/saved', 'https://www.youtube.com/watch?v=abcdefghijk', 'https://example.com/ham'];
    const { ideas } = await findRecipes(state, { slot: 'Dinner', goals: { calories: 2000, protein: 120, weight: 80 }, avoid: ['pork'], wish: 'something warm', age: 40 }, { key: 'k', fetch: answers([found(...urls), { type: 'text', text: JSON.stringify({ ideas: [idea(urls[0]), idea('https://made-up.example.com/x'), idea(urls[1]), idea('https://youtu.be/abcdefghijk', { calories: null, protein: 9999 }), idea(urls[3], { title: 'Ham pie' })] }) }], seen) });
    assert.deepEqual(ideas.map(i => [i.url, i.source, i.calories, i.protein]), [[urls[0], 'site', 600, 40], [urls[2], 'youtube', null, null]]);
    assert.deepEqual(JSON.parse(seen[0].messages[0].content), { meal: 'dinner', caloriesPerServing: 700, proteinPerServing: 40, leaveOut: ['pork'], wish: 'something warm', likes: ['Saved'] });
    await assert.rejects(findRecipes(state, {}, {}), /isn’t set up/);
});
test('a video’s words become a recipe to check, and other text doesn’t', async () => {
    const reply = extra => ({ key: 'k', fetch: answers([{ type: 'text', text: JSON.stringify({ title: 'Bowls', servings: null, prepMinutes: 5, cookMinutes: null, ingredients: ['2 tbsp soy sauce', ' '], steps: ['Mix.'], missing: ['No oven heat'], ...extra }) }]) }), words = 'Today we are making bowls with soy sauce and more.';
    const recipe = await readRecipe(words, reply()); assert.equal(recipe.ingredients.length, 1); assert.deepEqual([recipe.ingredients[0].amount, recipe.ingredients[0].name, recipe.servings, recipe.cookMinutes], [2, 'soy sauce', 2, 0]);
    await assert.rejects(readRecipe(words, reply({ ingredients: [] })), /no recipe/); await assert.rejects(readRecipe('short', reply()), /enough text/);
});
test('finding, opening and saving a new recipe works end to end, and needs a login', () => withSamples(async () => {
    const f = fixture('owner', undefined, [], { claudeKey: 'k' }); f.seed(kitchen(dish('Pot')));
    for (const path of ['planner/discover', 'planner/new-recipes', 'recipes/read', 'recipes/parse']) assert.equal((await f.send(path, { method: 'POST', body: {}, token: null })).response.status, 401);
    const { ideas } = (await f.send('planner/discover', { method: 'POST', body: { slot: 'Dinner' } })).data; assert.equal(ideas.length, 3); assert.equal(f.row.revision, 0, 'looking saves nothing');
    const id = op(), opened = (await f.send('import', { method: 'POST', body: { url: ideas[0].url, id } })).data, draft = opened.state.drafts.find(d => d.id === opened.draftId);
    assert.equal(draft.recipe.ingredients.length, 6); assert.equal(draft.recipe.nutrition.calories, 610);
    const video = (await f.send('import', { method: 'POST', body: { url: ideas[2].url, id: op() } })).data, words = video.state.drafts.find(d => d.id === video.draftId).text;
    assert.equal((await f.send('recipes/read', { method: 'POST', body: { text: words } })).data.ingredients.length, 5);
    const { ingredients } = (await f.send('recipes/parse', { method: 'POST', body: { lines: ['2 cups rice, rinsed', ''] } })).data; assert.deepEqual(ingredients.map(i => [i.amount, i.unit, i.name]), [[2, ingredients[0].unit, 'rice']]);
    assert.equal((await f.send('recipes/parse', { method: 'POST', body: { lines: 'rice' } })).response.status, 400);
}));

test('a week’s new recipes are read in full, checked for what is left out, and not saved', () => withSamples(async () => {
    const f = fixture('owner', undefined, [], { claudeKey: 'k' }); f.seed(kitchen(dish('Pot')));
    const ask = async (more = {}) => f.send('planner/new-recipes', { method: 'POST', body: { slots: ['Dinner'], count: 3, goals: { calories: 2000 }, ...more } });
    const { recipes } = (await ask()).data;
    assert.deepEqual(recipes.map(r => [r.recipe.title, r.source, r.slot]), [['Lemon chicken with orzo', 'site', 'Dinner'], ['Smoky black bean tacos', 'site', 'Dinner'], ['Weeknight salmon rice bowls', 'youtube', 'Dinner']]);
    assert.ok(recipes.every(r => r.recipe.ingredients.length && r.recipe.steps.length && r.recipe.wantToTry && r.recipe.sourceUrl)); assert.equal(recipes[0].recipe.nutrition.calories, 610);
    assert.equal(f.row.revision, 0, 'finding saves nothing');
    // Soy sauce is only in the video's own words, never in its title.
    assert.deepEqual((await ask({ avoid: ['soy'] })).data.recipes.map(r => r.recipe.title), ['Lemon chicken with orzo', 'Smoky black bean tacos']);
    assert.deepEqual((await ask({ shown: [{ url: recipes[0].recipe.sourceUrl, title: 'x' }], count: 1 })).data.recipes.map(r => r.recipe.title), ['Smoky black bean tacos']);
    assert.deepEqual((await ask({ slots: ['Lunch', 'Dinner'], count: 2 })).data.recipes.map(r => r.slot), ['Lunch', 'Dinner']);
    for (const wrong of [{ count: 0 }, { count: 20 }, { slots: [] }]) assert.equal((await ask(wrong)).response.status, 400);
}));
test('Claude hears about a week’s meals and tastes, and nothing about the person', async () => {
    const seen = [], state = kitchen(dish('Saved', 600, { favorite: true }));
    await assert.rejects(findWeek(state, { slots: ['Breakfast', 'Dinner'], count: 2, goals: { calories: 2000, protein: 120, weight: 80 }, avoid: ['pork'], tastes: 'Thai, spicy', age: 40, shown: [{ url: 'https://example.com/a', title: 'Old pie' }] }, { key: 'k', fetch: answers([found('https://example.com/a'), { type: 'text', text: JSON.stringify({ ideas: [{ meal: 'dinner', ...idea('https://example.com/a') }, { meal: 'dinner', ...idea('https://made-up.example.com/x') }] }) }], seen) }), /no new recipes/);
    assert.deepEqual(JSON.parse(seen[0].messages[0].content), { meals: [{ meal: 'breakfast', caloriesPerServing: 500, proteinPerServing: 30 }, { meal: 'dinner', caloriesPerServing: 700, proteinPerServing: 40 }], howMany: 6, leaveOut: ['pork'], tastes: 'Thai, spicy', likes: ['Saved'], shown: ['Old pie'] });
});
test('saved recipes tell Claude what this home likes, and badly rated ones don’t', async () => {
    const seen = [], state = kitchen(dish('Saved'), dish('Starred', 600, { favorite: true }), dish('Bad', 600, { rating: 1 }), dish('Good', 600, { rating: 4 }));
    await assert.rejects(findWeek(state, { count: 1 }, { key: 'k', fetch: answers([{ type: 'text', text: '{"ideas":[]}' }], seen) }), /no new recipes/);
    assert.deepEqual(JSON.parse(seen[0].messages[0].content).likes, ['Starred', 'Good', 'Saved']);
});
test('two links that lead to one recipe bring it once, and never one that is saved or was offered', async () => {
    const real = globalThis.fetch, page = 'https://food.example.com/stew', link = 'https://food.example.com/?p=7';
    const recipe = { '@type': 'Recipe', name: 'Stew', recipeIngredient: ['1 onion'], recipeInstructions: ['Cook.'] };
    globalThis.fetch = async url => {
        if (String(url).includes('dns-query')) return Response.json({ Answer: [{ type: 1, data: '93.184.216.34' }] });
        if (String(url) === link) return new Response(null, { status: 301, headers: { location: page } });
        return new Response(`<script type="application/ld+json">${JSON.stringify(recipe)}</script>`, { headers: { 'content-type': 'text/html' } });
    };
    try {
        const ask = (urls, state = initialState(), shown = []) => findWeek(state, { count: 3, shown }, { key: 'k', fetch: answers([found(...urls), { type: 'text', text: JSON.stringify({ ideas: urls.map(url => ({ meal: 'dinner', ...idea(url) })) }) }]) });
        assert.equal((await ask([page, link])).recipes.length, 1);
        await assert.rejects(ask([link], kitchen(dish('Mine', 600, { sourceUrl: page }))), /no new recipes/);
        await assert.rejects(ask([link], initialState(), [{ url: page, title: 'Stew' }]), /no new recipes/);
    } finally { globalThis.fetch = real; }
});
