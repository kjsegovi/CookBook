import test from 'node:test';
import assert from 'node:assert/strict';
import { applyCommand } from '../supabase/functions/_shared/commands.ts';
import { isConnectedApp } from '../supabase/functions/_shared/claude.ts';
import { blankRecipe, initialState, parseIngredient } from '../supabase/functions/_shared/domain.ts';
import { suggestWeek } from '../supabase/functions/_shared/planner.ts';
import { fixture } from './fixtures/backend.mjs';
import { sampleFoodServices } from './fixtures/health-log.mjs';

const op = () => crypto.randomUUID(), DAY = '2027-01-14';
const recipe = (id, title, extra = {}) => ({ ...blankRecipe(), id, title, servings: 2, ingredients: [parseIngredient('200 g rice')], steps: ['Cook.'], ...extra });
function kitchen(...recipes) { return recipes.reduce((state, r) => applyCommand(state, 'recipe.save', r, op()), initialState()); }
function setup(state = kitchen(recipe('rice', 'Rice bowl', { nutrition: { calories: 600, protein: 30 } }), recipe('soup', 'Soup'))) {
    const f = fixture(); f.seed(state);
    const call = async (name, args = {}, token = 'valid') => { const { data } = await f.send('mcp', { method: 'POST', token, body: { jsonrpc: '2.0', id: 1, method: 'tools/call', params: { name, arguments: args } } }); return data.result.isError ? { error: data.result.content[0].text } : data.result.structuredContent; };
    const allow = (health = true, movement = false, account = 'user') => f.health.person.set_claude_access(account, { health, movement });
    return { f, call, allow };
}
const withFoods = async run => { const real = globalThis.fetch; globalThis.fetch = sampleFoodServices(); try { return await run(); } finally { globalThis.fetch = real; } };

test('every tool that can remove something says so, and asks first', async () => {
    const { f } = setup(), { data } = await f.send('mcp', { method: 'POST', body: { jsonrpc: '2.0', id: 1, method: 'tools/list' } }), tools = data.result.tools;
    assert.equal(new Set(tools.map(t => t.name)).size, tools.length);
    for (const tool of tools.filter(t => /^(delete|remove)_/.test(t.name))) { assert.equal(tool.annotations.destructiveHint, true, tool.name); assert.ok(tool.inputSchema.properties.confirmed, tool.name); assert.ok(!tool.inputSchema.required.includes('confirmed')); }
    for (const tool of tools.filter(t => !t.annotations.readOnlyHint && !['add_recommendations', 'undo_change'].includes(t.name))) assert.ok(tool.inputSchema.required.includes('operationId'), tool.name);
});

test('deleting a recipe shows what would go, then deletes, then can be undone by either person', async () => {
    const { f, call } = setup(); await call('save_menu', { menu: { name: 'Lunches', items: [{ recipeId: 'soup' }] }, operationId: op() });
    const asked = await call('delete_recipe', { recipeId: 'soup', operationId: op() });
    assert.equal(asked.needsConfirmation, true); assert.deepEqual(asked.wouldRemove.menusUsingIt, ['Lunches']); assert.equal(f.row.state.recipes.length, 2);
    const operationId = op(), gone = await call('delete_recipe', { recipeId: 'soup', confirmed: true, operationId });
    assert.equal(gone.removed, true); assert.equal(f.row.state.recipes.length, 1); assert.equal(f.row.state.menus.length, 0);
    assert.equal((await call('delete_recipe', { recipeId: 'soup', confirmed: true, operationId })).removed, true, 'a retry is calm');
    const { changes } = await call('get_recent_changes', {}, 'valid-second'); assert.equal(changes[0].summary, 'Removed the recipe “Soup”'); assert.equal(changes[0].mine, false);
    const undone = await f.send('claude/undo', { method: 'POST', token: 'valid-second', body: { id: gone.changeId } }); assert.equal(undone.response.status, 200);
    assert.deepEqual(f.row.state.recipes.map(r => r.id).sort(), ['rice', 'soup']); assert.equal(f.row.state.menus[0].items[0].recipeId, 'soup', 'its menu comes back too');
    const revision = f.row.revision; await f.send('claude/undo', { method: 'POST', body: { id: gone.changeId } }); assert.equal(f.row.revision, revision, 'undoing twice does it once');
});

test('undo keeps what someone changed since, and refuses when it would overwrite it', async () => {
    const { f, call } = setup(), updatedAt = f.row.state.recipes.find(r => r.id === 'soup').updatedAt;
    await call('update_recipe', { recipeId: 'soup', expectedUpdatedAt: updatedAt, changes: { title: 'Better soup' }, operationId: op() });
    const [{ id }] = (await call('get_recent_changes')).changes;
    await f.send('command', { method: 'POST', body: { type: 'recipe.rate', id: op(), payload: { id: 'soup', rating: 5 } } });
    assert.deepEqual(await call('undo_change', { changeId: id }), { undone: 'Changed the recipe “Soup”' });
    const soup = f.row.state.recipes.find(r => r.id === 'soup'); assert.equal(soup.title, 'Soup'); assert.equal(soup.rating, 5); assert.ok(soup.updatedAt > updatedAt);
    const { item, changeId } = await call('save_pantry_item', { name: 'Rice', amount: 500, unit: 'g', operationId: op() }); assert.equal(item.name, 'Rice');
    const pantry = f.row.state.pantry[0]; await f.send('command', { method: 'POST', body: { type: 'pantry.save', id: op(), payload: { ...pantry, amount: 200 } } });
    assert.match((await call('undo_change', { changeId })).error, /changed again since/); assert.equal(f.row.state.pantry[0].amount, 200);
});

test('undo is refused when a meal depends on the recipe, and nobody can send an undo of their own', async () => {
    const { f, call } = setup(); const saved = await call('save_recipe', { recipe: recipe('new', 'New dish'), operationId: op() }); assert.equal(saved.recipe.title, 'New dish');
    const [{ id }] = (await call('get_recent_changes')).changes; await call('plan_meal', { date: DAY, recipeId: 'new', operationId: op() });
    assert.match((await call('undo_change', { changeId: id })).error, /depends on this/); assert.equal(f.row.state.recipes.length, 3);
    const forged = await f.send('command', { method: 'POST', body: { type: 'change.undo', id: op(), payload: { records: [{ collection: 'recipes', id: 'rice', before: null, after: null }] } } }); assert.equal(forged.response.status, 403);
    assert.equal((await f.send('claude/undo', { method: 'POST', body: { id: 'nope' } })).response.status, 404);
});

test('the week plan, pantry, leftovers and shopping list can be changed', async () => {
    const { f, call } = setup(), state = () => f.row.state;
    const { entry } = await call('plan_meal', { date: DAY, recipeId: 'rice', operationId: op() }); assert.equal(entry.cookServings, 2);
    await call('move_meal', { entryId: entry.id, date: '2027-01-15', operationId: op() }); await call('swap_meal', { entryId: entry.id, recipeId: 'soup', operationId: op() });
    assert.equal(state().plan[0].date, '2027-01-15'); assert.equal(state().plan[0].recipeId, 'soup');
    assert.equal((await call('remove_meal', { entryId: entry.id, operationId: op() })).needsConfirmation, true); await call('remove_meal', { entryId: entry.id, confirmed: true, operationId: op() }); assert.equal(state().plan.length, 0);
    await call('save_pantry_item', { name: 'Rice', amount: 500, unit: 'g', location: 'Pantry', operationId: op() }); await call('save_pantry_item', { id: state().pantry[0].id, amount: 100, operationId: op() });
    assert.deepEqual([state().pantry[0].name, state().pantry[0].amount, state().pantry[0].unit], ['Rice', 100, 'g'], 'only the amount changes');
    await f.send('command', { method: 'POST', body: { type: 'cook', id: 'cook-operation', payload: { recipeId: 'rice', cookServings: 4, eatServings: 2, usage: [] } } });
    assert.match((await call('update_leftovers', { batchId: 'cook-operation', remaining: 9, operationId: op() })).error, /Only 4/);
    await call('update_leftovers', { batchId: 'cook-operation', remaining: 0, operationId: op() }); assert.equal(state().batches[0].remaining, 0);
    await call('save_shopping_item', { name: 'Lemons', amount: 2, operationId: op() }); const [{ id }] = (await call('get_shopping_list')).items;
    await call('check_shopping_item', { id, checked: true, operationId: op() }); assert.equal(state().shopping[0].checked, true);
    await call('remove_shopping_item', { id, confirmed: true, operationId: op() }); assert.equal(state().shopping.length, 0);
    assert.equal((await call('get_recent_changes')).changes.length, 10);
});

test('nothing in the health log is read or written until the person allows it', async () => {
    const { f, call, allow } = setup(); let lookups = 0; const real = globalThis.fetch; globalThis.fetch = async () => { lookups++; throw new Error('no'); };
    try {
        for (const [name, args] of [['get_food_log', { from: DAY }], ['get_progress', { from: DAY, to: DAY }], ['log_food', { day: DAY, meal: 'lunch', foodId: 'usda:1', grams: 100 }], ['log_drink', { day: DAY, amount: 8, unit: 'fl oz' }], ['log_weight', { day: DAY, weight: 150, unit: 'lb' }], ['log_exercise', { day: DAY, name: 'Run', minutes: 30 }], ['set_goal', { goal: 'calories', value: 2000 }], ['remove_log_entry', { entryId: op(), confirmed: true }]])
            assert.match((await call(name, { ...args, operationId: op() })).error, /Health access is off/, name);
    } finally { globalThis.fetch = real; }
    assert.equal(lookups, 0);
    allow(); await call('log_drink', { day: DAY, amount: 8, unit: 'fl oz', operationId: op() });
    assert.match((await call('get_food_log', { from: DAY }, 'valid-second')).error, /Health access is off/, 'one person’s choice is theirs alone');
    allow(true, false, 'second'); assert.deepEqual((await call('get_food_log', { from: DAY }, 'valid-second')).days, [], 'and so is their log');
    assert.equal((await call('get_recent_changes', {}, 'valid-second')).changes.length, 0);
    const [{ id }] = (await call('get_recent_changes')).changes; assert.match((await call('undo_change', { changeId: id }, 'valid-second')).error, /can no longer be undone/);
    allow(false); const hidden = await call('get_recent_changes'); assert.equal(hidden.changes.length, 0); assert.match(hidden.note, /off/); assert.match((await call('undo_change', { changeId: id })).error, /Health access is off/);
    assert.equal((await f.send('claude/undo', { method: 'POST', body: { id } })).response.status, 200, 'the person can still undo it in the app');
});

test('Claude logs food by lookup, recipe or estimate, and each day adds up', async () => {
    const { call, allow } = setup(); allow(); await withFoods(async () => {
        const { foods } = await call('search_foods', { query: 'eggs' }); assert.equal(foods[0].name, 'Eggs, whole, raw');
        const operationId = op(), eggs = await call('log_food', { day: DAY, meal: 'breakfast', foodId: foods[0].id, portion: '1 large', count: 2, operationId }); assert.equal(eggs.entry.amounts.calories, 143); assert.equal(eggs.entry.foodID, foods[0].id);
        assert.match((await call('log_food', { day: DAY, meal: 'breakfast', foodId: foods[0].id, portion: '1 large', count: 2, operationId })).message, /already/);
        await call('log_food', { day: DAY, meal: 'lunch', recipeId: 'rice', servings: 1.5, operationId: op() });
        assert.match((await call('log_food', { day: DAY, meal: 'lunch', recipeId: 'soup', operationId: op() })).error, /no calories yet/);
        const guess = await call('log_food', { day: DAY, meal: 'snack', name: 'Cookie', amounts: { calories: 200 }, operationId: op() }); assert.equal(guess.entry.estimated, true);
        assert.match((await call('log_food', { day: DAY, meal: 'snack', name: 'Cookie', amounts: { calories: -5 }, operationId: op() })).error, /Amounts/);
    });
    await call('log_drink', { day: DAY, amount: 8, unit: 'fl oz', operationId: op() }); await call('log_drink', { day: DAY, name: 'Wine', amount: 150, unit: 'ml', countsAsWater: false, amounts: { calories: 120 }, operationId: op() });
    await call('log_exercise', { day: DAY, name: 'Run', minutes: 30, operationId: op() }); await call('log_weight', { day: DAY, weight: 150, unit: 'lb', operationId: op() });
    const { days: [day] } = await call('get_food_log', { from: DAY });
    assert.equal(day.totals.calories, 143 + 900 + 200 + 120); assert.equal(day.waterMilliliters, 236.588); assert.equal(day.exerciseMinutes, 30); assert.equal(day.weightKilograms, 68.039); assert.equal(day.entries.length, 7);
    assert.equal((await call('get_progress', { from: '2027-01-01', to: DAY })).averagesOnLoggedDays.calories, 1363);
    assert.match((await call('get_food_log', { from: '2027-01-01', to: '2027-03-01' })).error, /31 days/);
});

test('entries can be fixed, removed after a yes, and brought back', async () => {
    const { call, allow } = setup(); allow(); const day = async () => (await call('get_food_log', { from: DAY })).days[0]?.entries ?? [];
    await call('log_food', { day: DAY, meal: 'lunch', recipeId: 'rice', operationId: op() }); const [entry] = await day();
    const fixed = await call('change_log_entry', { entryId: entry.id, count: 2, meal: 'dinner', operationId: op() }); assert.equal(fixed.entry.amounts.calories, 1200); assert.equal(fixed.entry.meal, 'dinner');
    assert.match((await call('change_log_entry', { entryId: entry.id, minutes: 5, operationId: op() })).error, /has no minutes/);
    await call('undo_change', { changeId: fixed.changeId }); assert.equal((await day())[0].amounts.calories, 600);
    assert.equal((await call('remove_log_entry', { entryId: entry.id, operationId: op() })).needsConfirmation, true); assert.equal((await day()).length, 1);
    const gone = await call('remove_log_entry', { entryId: entry.id, confirmed: true, operationId: op() }); assert.equal((await day()).length, 0);
    await call('undo_change', { changeId: gone.changeId }); assert.equal((await day())[0].name, 'Rice bowl');
    const goal = await call('set_goal', { goal: 'protein', value: 120, operationId: op() }); assert.equal((await call('get_food_log', { from: DAY })).goals.protein, 120);
    await call('undo_change', { changeId: goal.changeId }); assert.equal((await call('get_food_log', { from: DAY })).goals.protein, undefined);
    assert.match((await call('set_goal', { goal: 'mood', value: 1, operationId: op() })).error, /one of these/);
});

test('steps and workouts show only after the second choice', async () => {
    const { f, call, allow } = setup(), days = [{ day: DAY, steps: 5000, workouts: [{ name: 'Run', minutes: 30 }] }]; allow();
    assert.ok(f.health.person.save_movement('user', { days }).error); allow(true, true); f.health.person.save_movement('user', { days });
    assert.equal((await call('get_food_log', { from: DAY })).days[0].steps, 5000);
    const run = { name: 'Run', start: '2027-01-14T07:05:00-08:00', minutes: 17.5, distanceMeters: 3400, averageHeartRate: 151, maxHeartRate: 168 }, splits = [{ seconds: 500, averageHeartRate: 147 }, { seconds: 495, averageHeartRate: 155 }, { seconds: 55, meters: 181 }];
    f.health.person.save_movement('user', { days: [{ day: DAY, steps: 5000, workouts: [{ ...run, splitUnit: 'mile', splits }] }] });
    assert.deepEqual((await call('get_food_log', { from: DAY })).days[0].appleHealthWorkouts, [{ ...run, splitUnit: 'mile', splits }], 'a day shows a run in full');
    assert.deepEqual((await call('get_progress', { from: DAY, to: DAY })).days[0].appleHealthWorkouts, [run], 'a year of runs stays short');
    allow(true, false); allow(true, true); assert.deepEqual((await call('get_food_log', { from: DAY })).days, [], 'turning it off deletes the copy');
});

test('a connected app is told apart from the person', async () => {
    const token = payload => 'x.' + Buffer.from(JSON.stringify(payload)).toString('base64url') + '.y';
    assert.equal(isConnectedApp(token({ sub: 'user', client_id: 'claude' })), true); assert.equal(isConnectedApp(token({ sub: 'user', name: 'Zoë' })), false); assert.equal(isConnectedApp('valid'), false);
});

const dish = (id, calories, extra = {}) => recipe(id, id, { nutrition: calories === null ? null : { calories, protein: 40 }, ...extra });
test('the planner fits goals, uses leftovers first and explains each dinner', () => {
    let state = kitchen(dish('Fits', 700), dish('Heavy', 1600), dish('Light', 150), dish('Cookies', 700, { category: 'Pastries & Desserts', categories: ['Pastries & Desserts'] }), dish('Unknown', null, { ingredients: [parseIngredient('rice'), parseIngredient('salt')] }));
    state = applyCommand(state, 'pantry.save', { name: 'rice', amount: 5000, unit: 'g' }, op());
    const { dinners } = suggestWeek(state, { from: DAY, days: 3, goals: { calories: 2000, protein: 110 } });
    assert.equal(dinners[0].title, 'Fits'); assert.match(dinners[0].why, /Fits your calorie goal/); assert.ok(dinners.every(d => d.why && !['Cookies', 'Unknown'].includes(d.title)));
    assert.equal(new Set(dinners.map(d => d.recipeId)).size, dinners.length); assert.ok(dinners[0].swaps.every(s => !dinners.some(d => d.recipeId === s.recipeId)));
    assert.deepEqual(suggestWeek(state, { from: DAY, days: 1, goals: { calories: 2000 }, exclude: ['Fits'] }).dinners.map(d => d.title === 'Fits'), [false]);
    const cooked = applyCommand({ ...state, settings: { ...state.settings, autoLeftovers: false } }, 'cook', { recipeId: 'Heavy', cookServings: 4, eatServings: 2, usage: [] }, op(), DAY + 'T18:00:00Z');
    const after = suggestWeek(cooked, { from: '2027-01-15', days: 2 }); assert.equal(after.dinners[0].kind, 'leftover'); assert.equal(after.dinners[0].title, 'Heavy'); assert.notEqual(after.dinners[1].recipeId, 'Heavy');
    assert.throws(() => suggestWeek(state, { from: DAY, days: 60 })); assert.throws(() => suggestWeek(state, { from: 'soon' }));
});
test('a suggested week saves whole, with planned leftovers, and keeps days that are taken', () => {
    let state = kitchen(dish('Big', 700, { servings: 4 }), dish('Other', 650), dish('Third', 600)); state = applyCommand(state, 'plan.save', { date: '2027-01-15', kind: 'cook', recipeId: 'Third', cookServings: 2, eatServings: 2 }, op());
    const { dinners, planned } = suggestWeek(state, { from: DAY, days: 4 }); assert.deepEqual(planned.map(p => p.title), ['Third']); assert.ok(!dinners.some(d => d.date === '2027-01-15'));
    const left = dinners.find(d => d.leftoverOf); assert.ok(left); assert.equal(left.title, 'Big');
    const id = op(), next = applyCommand(state, 'plan.week', { meals: dinners }, id); assert.equal(next.plan.length, 1 + dinners.length); assert.deepEqual(next.operations.slice(-1), [id]); assert.equal(next.operations.length, state.operations.length + 1);
    assert.equal(applyCommand(next, 'plan.week', { meals: dinners }, id), next);
    assert.throws(() => applyCommand(state, 'plan.week', { meals: [...dinners, { date: DAY, kind: 'cook', recipeId: 'gone', cookServings: 2, eatServings: 2 }] }, op())); assert.throws(() => applyCommand(state, 'plan.week', { meals: [] }, op()));
});
test('Claude suggests a week with the person’s goals and saves it only when told', async () => {
    const { f, call, allow } = setup(); assert.equal((await call('suggest_week', { from: DAY, days: 2 })).usedGoals, false); allow(); await call('set_goal', { goal: 'calories', value: 1700, operationId: op() });
    const week = await call('suggest_week', { from: DAY, days: 2 }); assert.equal(week.usedGoals, true); assert.equal(week.dinners[0].title, 'Rice bowl'); assert.equal(f.row.state.plan.length, 0);
    const saved = await call('save_week', { meals: week.dinners.map(({ date, kind, recipeId, cookServings, eatServings }) => ({ date, kind, recipeId, cookServings, eatServings })), operationId: op() }); assert.equal(f.row.state.plan.length, week.dinners.length);
    await call('undo_change', { changeId: saved.changeId }); assert.equal(f.row.state.plan.length, 0);
    const app = await f.send('planner/suggest', { method: 'POST', body: { from: DAY, days: 2, goals: { calories: 1700 } } }); assert.equal(app.data.dinners[0].title, 'Rice bowl');
});
