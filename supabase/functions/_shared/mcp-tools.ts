import type { ClaudeAccess, HealthLog, LogChange, LogRow } from './claude.ts';
import { HEALTH_OFF } from './claude.ts';
import { clean, DomainError, formatAmount, NUTRIENTS, positive, reserved, shiftDate, validDate, type State } from './domain.ts';
import type { Food, foodSources } from './foods.ts';
import { suggestWeek } from './planner.ts';
import type { Snapshot } from './state-patch.ts';
import type { householdStore } from './store.ts';

// The tools added when HealthyTracking joined CookBook: the rest of the shared
// kitchen, each person's private log, and the list of what Claude changed.
export type McpExtras = { claude: ClaudeAccess; foods: () => Promise<ReturnType<typeof foodSources>> };
/** Runs a cookbook command and lists what it did. */
export type Change = (type: string, payload: unknown, operationId: string, summary: (saved: State, before: State) => string) => Promise<{ saved: Snapshot; changeId: string | null; listed: boolean }>;

const object = (properties: Record<string, unknown> = {}, required: string[] = []) => ({ type: 'object', properties, required, additionalProperties: false });
const text = (maxLength: number, minLength = 1) => ({ type: 'string', minLength, maxLength });
const day = { type: 'string', pattern: '^\\d{4}-\\d{2}-\\d{2}$', description: 'YYYY-MM-DD, as the date is where the person is. Ask or use their local date, not UTC.' };
const id = text(100), operationId = { ...text(100, 8), description: 'A new unique id for this step. Reuse the same one only to retry it.' };
const confirmed = { type: 'boolean', description: 'Only true after the person has said yes to removing exactly this. Leave it out first to see what would go.' };
const some = { type: 'number', minimum: 0, maximum: 1000000 }, amountOrNull = { type: ['number', 'null'], minimum: 0, maximum: 1000000, description: 'null when unknown.' };
const slot = { type: 'string', enum: ['Breakfast', 'Lunch', 'Dinner', 'Snack'] }, meal = { type: 'string', enum: ['breakfast', 'lunch', 'dinner', 'snack'] };
const when = { type: 'string', maxLength: 40, description: 'Optional time it happened, with its time zone, such as 2027-01-14T12:30:00-07:00.' };
const GOALS = ['calories', 'caloriesAtMost', 'protein', 'carbs', 'fat', 'water', 'weight', 'steps'] as const;
const amounts = { type: 'object', description: 'Amounts eaten, not per 100 g: calories (kcal); protein, carbs, fat, fiber, sugar, saturatedFat (g); sodium, caffeine and most minerals (mg). Leave out what isn’t known; never use 0 for unknown.', additionalProperties: some };
const read = (name: string, description: string, inputSchema: any) => ({ name, description, inputSchema, annotations: { readOnlyHint: true, destructiveHint: false, openWorldHint: false } });
const write = (name: string, description: string, properties: Record<string, unknown>, required: string[], destructiveHint = false) => ({ name, description, inputSchema: object({ ...properties, operationId }, [...required, 'operationId']), annotations: { readOnlyHint: false, destructiveHint, idempotentHint: true, openWorldHint: false } });
const remove = (name: string, description: string, properties: Record<string, unknown>, required: string[]) => write(name, description + ' Asks first: without confirmed it removes nothing and returns what would go. Can be undone for 30 days.', { ...properties, confirmed }, required, true);
const PRIVATE = ' This is the signed-in person’s private log; it needs the health access they choose in the app.';

export const extraTools = [
    // The shared kitchen
    remove('delete_recipe', 'Remove a saved recipe from the shared library.', { recipeId: id }, ['recipeId']),
    remove('delete_menu', 'Remove a saved menu. Its recipes stay.', { menuId: id }, ['menuId']),
    write('plan_meal', 'Add one meal to the shared week plan: cook a saved recipe, or eat leftovers from a batch (get_leftovers) or a planned cooking day (get_meal_plan).', { date: day, slot, recipeId: { ...id, description: 'The recipe to cook.' }, leftoverFrom: { ...id, description: 'Instead of recipeId: a batch id, or the id of a planned meal that is cooked first.' }, eatServings: some, cookServings: some, note: text(500, 0) }, ['date']),
    write('move_meal', 'Move a planned meal to another day or slot.', { entryId: id, date: day, slot }, ['entryId', 'date']),
    write('swap_meal', 'Cook a different saved recipe on a planned day. Use suggest_week first when the person wants ideas.', { entryId: id, recipeId: id }, ['entryId', 'recipeId']),
    remove('remove_meal', 'Take a meal off the week plan.', { entryId: id }, ['entryId']),
    read('suggest_week', 'Suggest dinners for the days that have none, from saved recipes, the pantry and leftovers. Uses the person’s calorie and protein goals when they allowed health access. Every dinner says why and has swaps. Saves nothing: show it, let the person change it, then call save_week.', object({ from: day, days: { type: 'integer', minimum: 1, maximum: 14 }, servings: some, exclude: { type: 'array', items: id, maxItems: 100, description: 'Recipe ids they don’t want.' } }, ['from'])),
    write('save_week', 'Add the dinners the person agreed to, all at once. Copy date, kind, recipeId, batchId, leftoverOf, cookServings and eatServings from suggest_week.', { meals: { type: 'array', minItems: 1, maxItems: 42, items: object({ date: day, slot, kind: { type: 'string', enum: ['cook', 'leftover'] }, recipeId: id, batchId: id, leftoverOf: day, cookServings: some, eatServings: some }, ['date', 'kind', 'eatServings']) } }, ['meals']),
    write('save_pantry_item', 'Add something to the shared pantry, or change its amount, unit or place. When changing, give its id and only what changes.', { id, name: text(200), amount: amountOrNull, unit: text(40, 0), location: { type: 'string', enum: ['Pantry', 'Fridge', 'Freezer'] }, note: text(500, 0) }, []),
    remove('remove_pantry_item', 'Remove something from the pantry, for example when it is used up.', { id }, ['id']),
    write('update_leftovers', 'Set how many portions of a cooked batch are left (0 when finished), or move it to the fridge or freezer.', { batchId: id, remaining: some, location: { type: 'string', enum: ['Fridge', 'Freezer'] } }, ['batchId']),
    read('get_shopping_list', 'Read the shared shopping list.', object()),
    write('save_shopping_item', 'Add something to the shopping list, or change it. When changing, give its id and only what changes.', { id, name: text(200), amount: amountOrNull, unit: text(40, 0), note: text(500, 0), group: { ...text(100, 0), description: 'The aisle.' } }, []),
    write('check_shopping_item', 'Check something off the shopping list, or uncheck it.', { id, checked: { type: 'boolean' } }, ['id', 'checked']),
    remove('remove_shopping_item', 'Take something off the shopping list.', { id }, ['id']),
    // The person's own log
    { ...read('search_foods', 'Look up a food’s nutrition in USDA FoodData Central by name, or a package by its barcode (USDA and Open Food Facts). Amounts are per 100 g or 100 ml. Returns food ids for log_food.', object({ query: text(100, 2), barcode: text(20, 6) })), annotations: { readOnlyHint: true, destructiveHint: false, openWorldHint: true } },
    read('get_food_log', 'Read food, drinks, water, exercise and weight for one day or a range of up to 31 days, with each day’s totals and the person’s goals. Steps and workouts from Apple Health are included only if they chose to share those too. Each of those workouts can have its start, minutes without pauses (elapsedMinutes with them), distanceMeters, average and highest heart rate, and for a run its splits in order: the seconds and average heart rate of each splitUnit. A last split with meters is shorter than the others. Anything missing wasn’t recorded or shared.' + PRIVATE, object({ from: day, to: day }, ['from'])),
    read('get_progress', 'Read daily totals, averages and weight over up to a year, with the goals. Workouts from Apple Health come without splits; get_food_log has those.' + PRIVATE, object({ from: day, to: day }, ['from', 'to'])),
    write('log_food', 'Add food to the log. Best: a foodId from search_foods with grams (or ml), or with a portion label and count. Or a saved recipeId with servings. Or a name with amounts you estimated; say so to the person.' + PRIVATE, { day, meal, foodId: id, grams: some, portion: text(80), count: some, recipeId: id, servings: some, name: text(200), amounts, loggedAt: when }, ['day', 'meal']),
    write('log_drink', 'Add water or another drink.' + PRIVATE, { day, name: text(200), amount: some, unit: { type: 'string', enum: ['ml', 'fl oz', 'cup'] }, countsAsWater: { type: 'boolean', description: 'Counts toward the water goal. Normally false for alcohol.' }, amounts, loggedAt: when }, ['day', 'amount', 'unit']),
    write('log_exercise', 'Add exercise. Leave calories out when nobody knows. It never changes the food goal by itself.' + PRIVATE, { day, name: text(200), minutes: some, calories: some, effort: { type: 'string', enum: ['easy', 'medium', 'hard'] }, loggedAt: when }, ['day', 'name', 'minutes']),
    write('log_weight', 'Add a weight.' + PRIVATE, { day, weight: some, unit: { type: 'string', enum: ['lb', 'kg'] }, loggedAt: when }, ['day', 'weight', 'unit']),
    write('change_log_entry', 'Fix one entry from get_food_log. Send only what changes. Changing count scales a food’s amounts; amounts replaces the ones named.' + PRIVATE, { entryId: id, day, meal, name: text(200), count: some, amounts, milliliters: some, countsAsWater: { type: 'boolean' }, minutes: some, calories: some, effort: { type: 'string', enum: ['easy', 'medium', 'hard'] }, kilograms: some }, ['entryId']),
    remove('remove_log_entry', 'Remove one entry from the log.' + PRIVATE, { entryId: id }, ['entryId']),
    write('set_goal', 'Change one daily goal, or remove it with null, only when the person asks for that number. calories (with caloriesAtMost as the top of a range), protein, carbs and fat in grams, water in ml, weight in kg, steps. Don’t suggest very low calorie goals; a doctor or dietitian can help choose.' + PRIVATE, { goal: { type: 'string', enum: GOALS }, value: { type: ['number', 'null'], minimum: 0, maximum: 1000000 } }, ['goal', 'value']),
    // What Claude changed
    read('get_recent_changes', 'List what Claude changed in the last 30 days: the shared kitchen, and this person’s own log if they allow it. Both people at home see the shared ones.', object()),
    { name: 'undo_change', description: 'Undo one change from get_recent_changes when the person asks. Refused when the same thing was changed again since.', inputSchema: object({ changeId: id }, ['changeId']), annotations: { readOnlyHint: false, destructiveHint: true, idempotentHint: true, openWorldHint: false } },
];

const tidy = (n: number) => Math.round(n * 1000) / 1000;
const shown = (date: string) => new Date(date + 'T12:00:00Z').toLocaleDateString('en-US', { month: 'short', day: 'numeric', timeZone: 'UTC' });
const quoted = (name: unknown) => '“' + clean(name, 80) + '”';
const add = (into: Record<string, number>, from: Record<string, number> | undefined) => { for (const [key, value] of Object.entries(from ?? {})) if (typeof value === 'number') into[key] = tidy((into[key] ?? 0) + value); };
const amountsFrom = (input: unknown) => {
    if (input === undefined) return undefined;
    if (!input || typeof input !== 'object' || Array.isArray(input)) throw new DomainError('Amounts need names and numbers.');
    return Object.fromEntries(Object.entries(input).slice(0, 40).map(([key, value]) => [clean(key, 40), tidy(positive(value, 'Amounts', true))]));
};
const loggedAt = (input: unknown) => {
    if (input === undefined) return {};
    const value = clean(input, 40), at = Date.parse(value);
    if (Number.isNaN(at) || !/(Z|[+-]\d{2}:?\d{2})$/.test(value)) throw new DomainError('Give the time with its time zone.');
    return { loggedAt: new Date(at).toISOString() };
};
const isMeal = (input: unknown) => { const name = clean(input, 20).toLowerCase(); if (!meal.enum.includes(name)) throw new DomainError('Choose breakfast, lunch, dinner or snack.'); return name; };
const nameOf = (row: Pick<LogRow, 'kind' | 'data'>) => row.kind === 'weight' ? 'a weight' : quoted(row.data?.name);
const MILLILITERS: Record<string, number> = { ml: 1, 'fl oz': 29.5735, cup: 236.588 };

/** Each day's entries and what they add up to. */
function daysOf(log: HealthLog, withEntries: boolean) {
    const days = new Map<string, any>();
    const on = (date: string) => { if (!days.has(date)) days.set(date, { day: date, totals: {}, waterMilliliters: 0, exerciseMinutes: 0, ...(withEntries ? { entries: [] } : {}) }); return days.get(date); };
    for (const entry of log.entries) {
        const at = on(entry.day);
        if (withEntries) at.entries.push({ id: entry.id, kind: entry.kind, ...entry.data });
        if (entry.kind === 'food' || entry.kind === 'drink') add(at.totals, entry.data.amounts);
        if (entry.kind === 'drink' && entry.data.countsAsWater) at.waterMilliliters = tidy(at.waterMilliliters + entry.data.milliliters);
        if (entry.kind === 'exercise') at.exerciseMinutes = tidy(at.exerciseMinutes + entry.data.minutes);
        if (entry.kind === 'weight') at.weightKilograms = entry.data.kilograms;
    }
    for (const moved of log.movement) { const at = on(moved.day); if (moved.steps !== null) at.steps = moved.steps; if (moved.workouts.length) at.appleHealthWorkouts = withEntries ? moved.workouts : moved.workouts.map(({ splits, splitUnit, ...workout }) => workout); }
    return [...days.values()].sort((a, b) => a.day.localeCompare(b.day));
}

async function foodEntry(a: any, state: State, extras: McpExtras) {
    const given = [a.foodId, a.recipeId, a.amounts].filter(value => value !== undefined).length;
    if (given !== 1) throw new DomainError('Give a foodId, a recipeId, or a name with amounts.');
    const base = { meal: isMeal(a.meal), ...loggedAt(a.loggedAt) };
    if (a.recipeId !== undefined) {
        const recipe = state.recipes.find(r => r.id === a.recipeId), servings = positive(a.servings ?? 1, 'Servings');
        if (!recipe) throw new DomainError('Recipe not found.', 404);
        if (typeof recipe.nutrition?.calories !== 'number') throw new DomainError('This recipe has no calories yet. Add them in the app, or log it with a name and amounts you estimate.');
        const perServing = Object.fromEntries(NUTRIENTS.flatMap(key => typeof recipe.nutrition![key] === 'number' ? [[key, tidy(recipe.nutrition![key]! * servings)]] : []));
        return { ...base, name: clean(recipe.title, 200), amounts: perServing, portion: '1 serving', count: servings, recipeID: recipe.id, ...(recipe.nutrition.estimated ? { estimated: true } : {}) };
    }
    if (a.foodId !== undefined) {
        const foodId = clean(a.foodId, 40), sources = await extras.foods();
        const food: Food | null = foodId.startsWith('usda:') ? (await sources.details([foodId]))[0] ?? null : foodId.startsWith('off:') ? await sources.byBarcode(foodId.slice(4)) : null;
        if (!food) throw new DomainError('Use a food id from search_foods.', 404);
        let quantity: number, portion: string, count: number;
        if (a.grams !== undefined) { quantity = count = positive(a.grams, 'The amount'); portion = '1 ' + food.basis; }
        else {
            const label = clean(a.portion, 80), found = food.portions.find(p => p.label.toLowerCase() === label.toLowerCase());
            if (!found) throw new DomainError(food.portions.length ? 'Choose one of these portions: ' + food.portions.map(p => p.label).join('; ') + '. Or give grams.' : 'Give grams for this food.');
            count = positive(a.count ?? 1, 'Count'); quantity = found.quantity * count; portion = found.label;
        }
        return { ...base, name: food.name, ...(food.brand ? { brand: food.brand } : {}), amounts: Object.fromEntries(Object.entries(food.per100).map(([key, value]) => [key, tidy(value * quantity / 100)])), portion, count, foodID: food.id };
    }
    const name = clean(a.name, 200), eaten = amountsFrom(a.amounts)!;
    if (!name) throw new DomainError('Give the food a name.');
    if (eaten.calories === undefined) throw new DomainError('Include calories, even as an estimate.');
    return { ...base, name, amounts: eaten, estimated: true };
}

/** Changes the parts of an entry that were named, and refuses ones it doesn't have. */
function edited(row: LogRow, a: any) {
    const allowed: Record<LogRow['kind'], string[]> = { food: ['meal', 'name', 'count', 'amounts'], drink: ['name', 'milliliters', 'countsAsWater', 'amounts'], exercise: ['name', 'minutes', 'calories', 'effort'], weight: ['kilograms'] };
    const wanted = Object.keys(a).filter(key => !['entryId', 'operationId', 'day'].includes(key)), wrong = wanted.find(key => !allowed[row.kind].includes(key));
    if (wrong) throw new DomainError(`This entry is ${row.kind}, which has no ${wrong}.`);
    if (!wanted.length && a.day === undefined) throw new DomainError('Say what to change.');
    const data = structuredClone(row.data);
    if (a.count !== undefined) {
        const count = positive(a.count, 'Count');
        if (!(data.count > 0)) throw new DomainError('This entry has no portion. Change its amounts instead.');
        data.amounts = Object.fromEntries(Object.entries(data.amounts as Record<string, number>).map(([key, value]) => [key, tidy(value * count / data.count)])); data.count = count;
    }
    if (a.milliliters !== undefined) {
        const milliliters = positive(a.milliliters, 'The amount');
        data.amounts = Object.fromEntries(Object.entries(data.amounts as Record<string, number>).map(([key, value]) => [key, tidy(value * milliliters / data.milliliters)])); data.milliliters = milliliters;
    }
    if (a.name !== undefined) { data.name = clean(a.name, 200); if (!data.name) throw new DomainError('Give it a name.'); }
    if (a.meal !== undefined) data.meal = isMeal(a.meal);
    if (a.amounts !== undefined) data.amounts = { ...data.amounts, ...amountsFrom(a.amounts) };
    if (a.countsAsWater !== undefined) data.countsAsWater = a.countsAsWater === true;
    if (a.minutes !== undefined) data.minutes = positive(a.minutes, 'Minutes');
    if (a.calories !== undefined) data.calories = positive(a.calories, 'Calories', true);
    if (a.effort !== undefined) data.effort = clean(a.effort, 10);
    if (a.kilograms !== undefined) data.kilograms = positive(a.kilograms, 'Weight');
    return data;
}

/** Answers one of the tools above, or undefined for a tool that isn't here. */
export async function callExtra(name: string, a: any, current: Snapshot, change: Change, extras?: McpExtras): Promise<any> {
    if (!extraTools.some(tool => tool.name === name)) return undefined;
    const s = current.state;
    const find = <T extends { id: string }>(rows: T[], wanted: unknown, missing: string): T => { const row = rows.find(r => r.id === wanted); if (!row) throw new DomainError(missing, 404); return row; };
    const done = ({ changeId, listed }: { changeId: string | null; listed: boolean }, result: object) => ({ ...result, changeId, ...(listed ? {} : { warning: 'Saved, but it couldn’t be added to the list of changes, so it can’t be undone there.' }) });
    // A retry of a finished removal finds nothing left to show, so it goes straight through.
    const finished = s.operations.includes(a.operationId);
    const ask = (what: object) => a.confirmed === true ? null : { removed: false, needsConfirmation: true, wouldRemove: what, message: 'Nothing was removed. Tell the person what would go, and call this again with confirmed: true only if they say yes.' };
    const recipeTitle = (state: State, recipeId: string) => quoted(state.recipes.find(r => r.id === recipeId)?.title ?? 'a recipe');

    switch (name) {
        case 'delete_recipe': {
            if (finished) return { removed: true };
            const recipe = find(s.recipes, a.recipeId, 'Recipe not found.');
            return ask({ title: recipe.title, ingredients: recipe.ingredients.length, menusUsingIt: s.menus.filter(m => m.items.some(i => i.recipeId === recipe.id)).map(m => m.name) })
                ?? done(await change('recipe.delete', { id: recipe.id }, a.operationId, () => `Removed the recipe ${quoted(recipe.title)}`), { removed: true, title: recipe.title });
        }
        case 'delete_menu': {
            if (finished) return { removed: true };
            const menu = find(s.menus, a.menuId, 'Menu not found.');
            return ask({ name: menu.name, recipes: menu.items.length }) ?? done(await change('menu.delete', { id: menu.id }, a.operationId, () => `Removed the menu ${quoted(menu.name)}`), { removed: true, name: menu.name });
        }
        case 'plan_meal': {
            if (!!a.recipeId === !!a.leftoverFrom) throw new DomainError('Give a recipeId to cook, or leftoverFrom.');
            const date = validDate(a.date), eatServings = a.eatServings ?? s.settings.servings, recipe = a.recipeId ? find(s.recipes, a.recipeId, 'Recipe not found.') : null;
            const payload = recipe ? { kind: 'cook', recipeId: recipe.id, cookServings: a.cookServings ?? Math.max(eatServings, recipe.servings), eatServings } : { kind: 'leftover', batchId: a.leftoverFrom, eatServings };
            const result = await change('plan.save', { ...payload, date, slot: a.slot ?? 'Dinner', note: a.note ?? '' }, a.operationId, saved => `Planned ${recipeTitle(saved, saved.plan.at(-1)!.recipeId)} for ${shown(date)}`);
            return done(result, { entry: result.saved.state.plan.find(p => p.id.startsWith(clean(a.operationId, 90) + '-')) ?? null });
        }
        case 'move_meal': {
            const entry = find(s.plan, a.entryId, 'This meal was removed. Read the plan again.'), date = validDate(a.date);
            return done(await change('plan.move', { id: entry.id, date, slot: a.slot }, a.operationId, saved => `Moved ${recipeTitle(saved, entry.recipeId)} from ${shown(entry.date)} to ${shown(date)}`), { moved: true, date });
        }
        case 'swap_meal': {
            const entry = find(s.plan, a.entryId, 'This meal was removed. Read the plan again.'), recipe = find(s.recipes, a.recipeId, 'Recipe not found.');
            if (entry.kind !== 'cook') throw new DomainError('These are leftovers. Remove the meal and plan another one instead.');
            if (s.plan.some(p => p.batchId === entry.id && !p.done)) throw new DomainError('Leftovers from this dinner are planned too. Remove those first.');
            return done(await change('plan.save', { ...entry, recipeId: recipe.id, cookServings: Math.max(entry.eatServings, recipe.servings) }, a.operationId, (_, before) => `Swapped ${recipeTitle(before, entry.recipeId)} for ${quoted(recipe.title)} on ${shown(entry.date)}`), { date: entry.date, title: recipe.title });
        }
        case 'remove_meal': {
            if (finished) return { removed: true };
            const entry = find(s.plan, a.entryId, 'This meal was removed already.'), title = recipeTitle(s, entry.recipeId);
            return ask({ title, date: entry.date, slot: entry.slot }) ?? done(await change('plan.delete', { id: entry.id }, a.operationId, () => `Took ${title} off ${shown(entry.date)}`), { removed: true });
        }
        case 'suggest_week': {
            const log = extras ? await extras.claude.ifAllowed(validDate(a.from)) : null;
            const suggestion = suggestWeek(s, { from: a.from, days: a.days, servings: a.servings, exclude: a.exclude, goals: log?.goals });
            return { ...suggestion, usedGoals: !!log?.goals.calories, message: 'Nothing is saved. Show these to the person and call save_week with the ones they want.' };
        }
        case 'save_week': {
            const result = await change('plan.week', { meals: a.meals }, a.operationId, () => `Planned ${a.meals.length} dinner${a.meals.length === 1 ? '' : 's'}`);
            const dates = a.meals.map((m: any) => m.date);
            return done(result, { plan: result.saved.state.plan.filter(p => dates.includes(p.date)) });
        }
        case 'save_pantry_item': {
            const old = a.id && !finished ? find(s.pantry, a.id, 'This isn’t in the pantry any more.') : undefined;
            if (!old && !clean(a.name)) throw new DomainError('Enter an ingredient name.');
            const item = { ...(old ?? { amount: null, unit: '', location: 'Pantry', note: '' }), ...Object.fromEntries(['name', 'amount', 'unit', 'location', 'note'].filter(key => a[key] !== undefined).map(key => [key, a[key]])) } as any;
            return done(await change('pantry.save', item, a.operationId, () => old ? `Changed ${quoted(item.name)} in the pantry to ${item.amount === null ? 'an unknown amount' : formatAmount(item.amount, item.unit)}` : `Added ${quoted(item.name)} to the pantry`), { item });
        }
        case 'remove_pantry_item': {
            if (finished) return { removed: true };
            const item = find(s.pantry, a.id, 'This isn’t in the pantry any more.');
            return ask({ name: item.name, amount: item.amount, unit: item.unit, location: item.location }) ?? done(await change('pantry.delete', { id: item.id }, a.operationId, () => `Removed ${quoted(item.name)} from the pantry`), { removed: true, name: item.name });
        }
        case 'update_leftovers': {
            const batch = find(s.batches, a.batchId, 'These leftovers were removed.'), remaining = a.remaining ?? batch.remaining, location = a.location ?? batch.location;
            if (remaining > batch.cookedServings) throw new DomainError(`Only ${batch.cookedServings} portions were cooked.`);
            const result = await change('batch.update', { id: batch.id, remaining, location }, a.operationId, () => `Set leftover ${quoted(batch.title)} to ${remaining} in the ${location.toLowerCase()}`);
            return done(result, { title: batch.title, remaining, location, assigned: reserved(result.saved.state, batch.id) });
        }
        case 'get_shopping_list': return { week: s.shoppingWeek, items: s.shopping.filter(item => !item.addedToPantry).map(({ id, name, amount, unit, note, group, checked }) => ({ id, name, amount, unit, note, group, checked })) };
        case 'save_shopping_item': {
            const old = a.id && !finished ? find(s.shopping, a.id, 'This isn’t on the list any more.') : undefined;
            if (!old && !clean(a.name)) throw new DomainError('Enter an item name.');
            const item = { ...(old ?? { amount: null, unit: '', note: '', group: '' }), ...Object.fromEntries(['name', 'amount', 'unit', 'note', 'group'].filter(key => a[key] !== undefined).map(key => [key, a[key]])) } as any;
            return done(await change('shopping.save', item, a.operationId, () => old ? `Changed ${quoted(item.name)} on the shopping list` : `Added ${quoted(item.name)} to the shopping list`), { item: { name: item.name, amount: item.amount, unit: item.unit } });
        }
        case 'check_shopping_item': {
            const item = find(s.shopping, a.id, 'This isn’t on the list any more.'), checked = a.checked === true;
            return done(await change('shopping.toggle', { id: item.id, checked }, a.operationId, () => `${checked ? 'Checked off' : 'Unchecked'} ${quoted(item.name)}`), { name: item.name, checked });
        }
        case 'remove_shopping_item': {
            if (finished) return { removed: true };
            const item = find(s.shopping, a.id, 'This isn’t on the list any more.');
            return ask({ name: item.name, amount: item.amount, unit: item.unit }) ?? done(await change('shopping.delete', { id: item.id }, a.operationId, () => `Took ${quoted(item.name)} off the shopping list`), { removed: true, name: item.name });
        }
    }

    if (!extras) throw new DomainError('The health log is not available here.', 503);
    const { claude } = extras;
    const logged = async (kind: LogRow['kind'], date: unknown, data: any, summary: string) => {
        const row: LogChange = { id: crypto.randomUUID(), kind, day: validDate(date), data }, { changeId, duplicate } = await claude.write(a.operationId, `${summary} on ${shown(row.day)}`, [row]);
        return duplicate ? { saved: true, changeId, message: 'This was already saved.' } : { saved: true, changeId, entry: { id: row.id, kind, day: row.day, ...data } };
    };
    switch (name) {
        case 'search_foods': {
            if (!!a.query === !!a.barcode) throw new DomainError('Give a query or a barcode.');
            const sources = await extras.foods();
            const foods = a.barcode ? [await sources.byBarcode(a.barcode)].filter((food): food is Food => !!food) : (await sources.search(a.query)).slice(0, 20);
            return { foods, message: foods.length ? undefined : 'Nothing found. Try fewer words, or log it with amounts you estimate.' };
        }
        case 'get_food_log': {
            const from = validDate(a.from), to = validDate(a.to ?? from);
            if (to < from || shiftDate(from, 30) < to) throw new DomainError('Choose up to 31 days. For longer, use get_progress.');
            const log = await claude.readDays(from, to);
            return { goals: log.goals, days: daysOf(log, true), appleHealthShared: log.movementShared };
        }
        case 'get_progress': {
            const from = validDate(a.from), to = validDate(a.to), log = await claude.readDays(from, to), days = daysOf(log, false), sum: Record<string, number> = {};
            const eaten = days.filter(d => d.totals.calories !== undefined);
            for (const d of eaten) add(sum, d.totals);
            return { goals: log.goals, days, averagesOnLoggedDays: Object.fromEntries(Object.entries(sum).map(([key, value]) => [key, Math.round(value / eaten.length * 10) / 10])), loggedDays: eaten.length, weights: days.filter(d => d.weightKilograms !== undefined).map(d => ({ day: d.day, kilograms: d.weightKilograms })), appleHealthShared: log.movementShared };
        }
        case 'log_food': {
            // Ask before looking anything up, so a refused request never reaches the food databases.
            await claude.readDays(validDate(a.day), validDate(a.day));
            const data = await foodEntry(a, s, extras);
            return logged('food', a.day, data, `Added ${quoted(data.name)} to ${data.meal}`);
        }
        case 'log_drink': {
            const milliliters = tidy(positive(a.amount, 'The amount') * (MILLILITERS[a.unit] ?? NaN)), label = clean(a.name, 200) || 'Water';
            if (!Number.isFinite(milliliters)) throw new DomainError('Use ml, fl oz or cup.');
            return logged('drink', a.day, { name: label, milliliters, countsAsWater: a.countsAsWater ?? true, amounts: amountsFrom(a.amounts) ?? {}, ...loggedAt(a.loggedAt) }, `Added ${quoted(label)}, ${a.amount} ${a.unit},`);
        }
        case 'log_exercise': {
            const label = clean(a.name, 200); if (!label) throw new DomainError('Give the exercise a name.');
            const data = { name: label, minutes: positive(a.minutes, 'Minutes'), ...(a.calories === undefined ? {} : { calories: positive(a.calories, 'Calories', true) }), ...(['easy', 'medium', 'hard'].includes(a.effort) ? { effort: a.effort } : {}), ...loggedAt(a.loggedAt) };
            return logged('exercise', a.day, data, `Added ${quoted(label)}, ${data.minutes} min,`);
        }
        case 'log_weight': {
            if (!['lb', 'kg'].includes(a.unit)) throw new DomainError('Use lb or kg.');
            return logged('weight', a.day, { kilograms: tidy(positive(a.weight, 'Weight') * (a.unit === 'lb' ? 0.45359237 : 1)), ...loggedAt(a.loggedAt) }, 'Added a weight');
        }
        case 'change_log_entry': {
            const row = await claude.entry(clean(a.entryId, 40)), data = edited(row, a), date = a.day === undefined ? row.day : validDate(a.day);
            const { changeId } = await claude.write(a.operationId, `Changed ${nameOf(row)} on ${shown(row.day)}`, [{ id: row.id, kind: row.kind, day: date, data }]);
            return { saved: true, changeId, entry: { id: row.id, kind: row.kind, day: date, ...data } };
        }
        case 'remove_log_entry': {
            const row = await claude.entry(clean(a.entryId, 40)), asking = ask({ kind: row.kind, day: row.day, ...row.data });
            if (asking) return asking;
            const { changeId } = await claude.write(a.operationId, `Removed ${nameOf(row)} from ${shown(row.day)}`, [{ id: row.id, kind: row.kind, day: row.day, deleted: true }]);
            return { removed: true, changeId };
        }
        case 'set_goal': {
            if (!GOALS.includes(a.goal)) throw new DomainError('Choose one of these goals: ' + GOALS.join(', ') + '.');
            const value = a.value === null ? null : positive(a.value, 'The goal'), label = ({ caloriesAtMost: 'top calorie', calories: 'calorie', steps: 'step' } as Record<string, string>)[a.goal] ?? a.goal;
            const { changeId } = await claude.write(a.operationId, value === null ? `Removed the ${label} goal` : `Set the ${label} goal to ${Math.round(value * 10) / 10}`, [], { [a.goal]: value });
            return { saved: true, goal: a.goal, value, changeId };
        }
        case 'get_recent_changes': {
            const changes = await claude.changes(), open = changes.some(c => c.area === 'health') ? !!await claude.ifAllowed(new Date().toISOString().slice(0, 10)) : true;
            return { changes: changes.filter(c => open || c.area === 'home'), ...(open ? {} : { note: HEALTH_OFF }) };
        }
        case 'undo_change': return claude.undo(clean(a.changeId, 40), true);
    }
}
