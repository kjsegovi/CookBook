import { avoiding } from './avoid.ts';
import { availability, clean, DomainError, inventoryIndex, positive, reserved, shiftDate, validDate, type Nutrition, type PlanEntry, type Recipe, type State } from './domain.ts';

// Suggests meals from the recipes, pantry and leftovers already here. It is
// plain arithmetic with no guessing: every meal says why it was picked, and
// nothing joins the plan until someone saves it.
export type PlannerGoals = { calories?: number; caloriesAtMost?: number; protein?: number; carbs?: number; fat?: number; fiber?: number; sodium?: number };
export type Slot = 'Breakfast' | 'Lunch' | 'Dinner';
export type Choice = { recipeId: string; title: string; image: string; calories: number | null; protein: number | null; estimated: boolean; cookedBefore: boolean; missing: number; why: string };
export type Dinner = Choice & {
    date: string; slot: Slot; kind: 'cook' | 'leftover';
    /** Set for a leftover: portions already cooked, or a meal in the same slot earlier in this suggestion. */
    batchId?: string; leftoverOf?: string;
    cookServings: number; eatServings: number;
    /** Other good fits, best first. */
    swaps: Choice[];
};
export type Suggestion = { dinners: Dinner[]; planned: { date: string; slot: Slot; title: string; calories: number | null }[]; note: string };

/** Each meal's part of the day. What is left over is for snacks and drinks. */
export const SHARE: Record<Slot, number> = { Breakfast: 0.25, Lunch: 0.3, Dinner: 0.35 };
/** Cooked food keeps about this many days. */
const KEEPS = 3;
const MAX_DAYS = 14;
const daysBetween = (from: string, to: string) => Math.round((Date.parse(to + 'T12:00:00Z') - Date.parse(from + 'T12:00:00Z')) / 86400000);
const list = (parts: string[]) => parts.join('. ') + (parts.length ? '.' : '');
const round = (n: number) => Math.round(n);

/** The last day each recipe was cooked. */
function lastCooked(state: State) {
    const last = new Map<string, string>(), note = (id: string, day: string) => { if (day > (last.get(id) ?? '')) last.set(id, day); };
    for (const batch of state.batches) note(batch.recipeId, batch.preparedAt.slice(0, 10));
    for (const entry of state.plan) if (entry.done && entry.kind === 'cook') note(entry.recipeId, entry.date);
    return last;
}
const kindOf = (recipe: Recipe) => [recipe.category, ...(recipe.categories ?? []), ...recipe.tags].join(' ').toLowerCase();
const isDinner = (recipe: Recipe) => {
    const names = kindOf(recipe);
    return !/(sauce|side|snack|dessert|pastr|breakfast|brunch|drink|bread|condiment|dressing|marinade)/.test(names) || /(entr[ée]e|dinner|main)/.test(names);
};
export const suits: Record<Slot, (recipe: Recipe) => boolean> = {
    Breakfast: recipe => /(breakfast|brunch)/.test(kindOf(recipe)),
    Lunch: recipe => /(lunch|salad|soup|sandwich|wrap|bowl)/.test(kindOf(recipe)) || isDinner(recipe),
    Dinner: isDinner,
};
export const slotOf = (value: unknown): Slot => value === 'Breakfast' || value === 'Lunch' ? value : 'Dinner';

/** Someone could work the calories out: most lines say how much. */
const canEstimate = (recipe: Recipe) => recipe.ingredients.length > 0 && recipe.ingredients.filter(line => line.amount !== null).length >= recipe.ingredients.length * 0.7;
const known = (nutrition: Nutrition | null | undefined, name: 'calories' | 'protein' | 'carbs' | 'fat' | 'fiber' | 'sodium') => typeof nutrition?.[name] === 'number' ? nutrition[name]! : null;

type Input = { from?: unknown; days?: unknown; servings?: unknown; goals?: PlannerGoals; exclude?: unknown; slots?: unknown; avoid?: unknown;
    /** Ideas for a day that may be planned already: the plan and leftovers are left out of it. */
    fresh?: unknown };
/** One set of meals: every slot asked for, with no recipe used twice. */
export function suggestWeek(state: State, input: Input): Suggestion {
    const wanted = Array.isArray(input.slots) && input.slots.length ? input.slots : ['Dinner'], slots = (['Dinner', 'Lunch', 'Breakfast'] as const).filter(slot => wanted.includes(slot));
    if (!slots.length) throw new DomainError('Choose which meals to plan.');
    const avoids = avoiding(input.avoid), exclude = Array.isArray(input.exclude) ? input.exclude.map(id => clean(id, 100)) : [];
    const all: Suggestion = { dinners: [], planned: [], note: '' }, notes: string[] = [];
    for (const slot of slots) {
        const found = suggestSlot(state, { ...input, exclude }, slot, avoids);
        all.dinners.push(...found.dinners); all.planned.push(...found.planned); if (found.note) notes.push(found.note);
        exclude.push(...found.dinners.map(dinner => dinner.recipeId));
    }
    // A swap offered for lunch must not be the dinner picked a moment ago, or the other way round.
    const used = new Set(all.dinners.map(dinner => dinner.recipeId));
    for (const dinner of all.dinners) dinner.swaps = dinner.swaps.filter(swap => !used.has(swap.recipeId));
    const order = (row: { date: string; slot: Slot }) => row.date + ['Breakfast', 'Lunch', 'Dinner'].indexOf(row.slot), sort = (a: { date: string; slot: Slot }, b: { date: string; slot: Slot }) => order(a).localeCompare(order(b));
    all.dinners.sort(sort); all.planned.sort(sort); all.note = notes.join(' ');
    return all;
}

function suggestSlot(state: State, input: Input & { exclude: string[] }, slot: Slot, avoids: (recipe: Recipe) => boolean): Suggestion {
    const from = validDate(input.from), days = input.days === undefined ? 7 : Number(input.days);
    if (!Number.isInteger(days) || days < 1 || days > MAX_DAYS) throw new DomainError('Choose between 1 and 14 days.');
    const servings = positive(input.servings ?? state.settings.servings, 'Servings'), name = slot.toLowerCase(), share = SHARE[slot];
    const goal = (value: unknown) => typeof value === 'number' && Number.isFinite(value) && value > 0 ? value : null;
    const low = goal(input.goals?.calories), high = low === null ? null : Math.max(low, goal(input.goals?.caloriesAtMost) ?? low), part = (value: unknown) => { const found = goal(value); return found === null ? null : found * share; };
    const target = low === null ? null : (low + high!) / 2 * share, proteinTarget = part(input.goals?.protein), fiberTarget = part(input.goals?.fiber), sodiumTarget = part(input.goals?.sodium);
    const excluded = new Set(input.exclude);
    const byId = new Map(state.recipes.map(recipe => [recipe.id, recipe])), last = lastCooked(state), pantry = inventoryIndex(state);

    const dates = Array.from({ length: days }, (_, index) => shiftDate(from, index)), end = dates.at(-1)!;
    const already = new Map<string, PlanEntry>();
    for (const entry of input.fresh ? [] : state.plan) if (entry.slot === slot && entry.date >= from && entry.date <= end && !already.has(entry.date)) already.set(entry.date, entry);
    const nearby = (id: string) => state.plan.some(entry => entry.recipeId === id && entry.kind === 'cook' && Math.abs(daysBetween(from, entry.date)) < MAX_DAYS && !entry.done);

    const scored = state.recipes.filter(recipe => suits[slot](recipe) && !avoids(recipe) && !excluded.has(recipe.id) && !nearby(recipe.id) && (recipe.nutrition || last.has(recipe.id) || canEstimate(recipe))).map(recipe => {
        const calories = known(recipe.nutrition, 'calories'), protein = known(recipe.nutrition, 'protein'), cooked = last.get(recipe.id);
        const items = availability(state, recipe, Math.max(servings, recipe.servings), pantry), missing = items.filter(item => item.status === 'missing').length, stocked = items.length ? 1 - missing / items.length : 0;
        let points = stocked * 3 + (recipe.favorite ? 1.5 : 0) + (recipe.rating ?? 0) * 0.4 + (cooked ? 2 : 0) + (recipe.wantToTry ? 0.5 : 0);
        const why: string[] = [];
        if (target !== null) {
            if (calories === null) points -= 2;
            else {
                const away = Math.abs(calories - target) / target;
                points += Math.max(-3, 3 - away * 6);
                if (away <= 0.2) why.push(`Fits your calorie goal`);
                else why.push(calories < target ? `Lighter than a usual ${name}` : `Heavier than a usual ${name}`);
            }
        }
        if (proteinTarget !== null && protein !== null) {
            points += Math.min(1.5, protein / proteinTarget * 1.5);
            if (protein >= proteinTarget * 0.9) why.push(`${round(protein)} g protein`);
        }
        // The smaller goals break ties; they never outweigh calories and protein.
        for (const [part, wantedAmount] of [['carbs', input.goals?.carbs], ['fat', input.goals?.fat]] as const) {
            const aim = goal(wantedAmount), amount = known(recipe.nutrition, part);
            if (aim !== null && amount !== null) points += Math.max(-0.5, 0.5 - Math.abs(amount - aim * share) / (aim * share));
        }
        const fiber = known(recipe.nutrition, 'fiber'), sodium = known(recipe.nutrition, 'sodium');
        if (fiberTarget !== null && fiber !== null) { points += Math.min(0.5, fiber / fiberTarget * 0.5); if (fiber >= fiberTarget) why.push('Plenty of fiber'); }
        if (sodiumTarget !== null && sodium !== null && sodium > sodiumTarget * 1.5) { points -= 0.75; why.push('On the salty side'); }
        const since = cooked ? daysBetween(cooked, from) : null;
        if (since !== null && since < MAX_DAYS) points -= 4 * (1 - Math.max(since, 0) / MAX_DAYS);
        if (items.length && missing === 0) why.push('You have everything'); else if (items.length && missing <= 3) why.push(`${missing} thing${missing === 1 ? '' : 's'} to buy`);
        if (recipe.favorite) why.push('A favorite'); else if ((recipe.rating ?? 0) >= 4) why.push(`You gave it ${recipe.rating} stars`);
        if (since !== null && since >= 21) why.push(`Not cooked for ${Math.floor(since / 7)} weeks`); else if (!cooked) why.push('New to you');
        if (calories === null) why.push('Calories not worked out yet');
        return { points, choice: { recipeId: recipe.id, title: recipe.title, image: recipe.image, calories, protein, estimated: !!recipe.nutrition?.estimated, cookedBefore: !!cooked, missing, why: list(why.slice(0, 3)) } satisfies Choice };
    }).sort((a, b) => b.points - a.points || a.choice.title.localeCompare(b.choice.title));

    const dinners: Dinner[] = [], used = new Set<string>(), free = new Set(dates.filter(date => !already.has(date)));
    const swapsFor = () => scored.filter(({ choice }) => !used.has(choice.recipeId)).slice(0, 5).map(({ choice }) => choice);
    const leftover = (recipeId: string, title: string, why: string): Choice => { const recipe = byId.get(recipeId); return { recipeId, title, image: recipe?.image ?? '', calories: known(recipe?.nutrition, 'calories'), protein: known(recipe?.nutrition, 'protein'), estimated: !!recipe?.nutrition?.estimated, cookedBefore: true, missing: 0, why }; };
    // What is already cooked comes first, oldest first. Frozen portions can wait, so they are only a swap for a person to make.
    for (const batch of slot === 'Breakfast' || input.fresh ? [] : [...state.batches].filter(batch => { const recipe = byId.get(batch.recipeId); return batch.location !== 'Freezer' && !excluded.has(batch.recipeId) && !(recipe && avoids(recipe)); }).sort((a, b) => a.preparedAt.localeCompare(b.preparedAt))) {
        let left = batch.remaining - reserved(state, batch.id);
        for (const date of dates) {
            if (left < servings - 0.000001) break;
            const age = daysBetween(batch.preparedAt.slice(0, 10), date);
            if (!free.has(date) || age > KEEPS + 1 || age < 0) continue;
            dinners.push({ ...leftover(batch.recipeId, batch.title, 'Already cooked. Use it before it goes off.'), date, slot, kind: 'leftover', batchId: batch.id, cookServings: 0, eatServings: servings, swaps: [] });
            free.delete(date); left -= servings;
        }
    }
    const queue = [...scored];
    for (const date of dates) {
        if (!free.has(date)) continue;
        const next = queue.shift(); if (!next) break;
        const recipe = byId.get(next.choice.recipeId)!, cookServings = Math.max(servings, recipe.servings);
        used.add(recipe.id); free.delete(date);
        dinners.push({ ...next.choice, date, slot, kind: 'cook', cookServings, eatServings: servings, swaps: [] });
        // A big batch covers one more meal, with a day in between when there is room.
        if (cookServings - servings < servings - 0.000001) continue;
        const later = dates.filter(other => free.has(other) && daysBetween(date, other) >= 1 && daysBetween(date, other) <= KEEPS), again = later.find(other => daysBetween(date, other) >= 2) ?? later[0];
        if (!again) continue;
        free.delete(again);
        dinners.push({ ...leftover(recipe.id, recipe.title, 'Leftovers from the day you cook it.'), cookedBefore: next.choice.cookedBefore, date: again, slot, kind: 'leftover', leftoverOf: date, cookServings: 0, eatServings: servings, swaps: [] });
    }
    for (const dinner of dinners) dinner.swaps = swapsFor();
    dinners.sort((a, b) => a.date.localeCompare(b.date));
    const planned = [...already.values()].map(entry => ({ date: entry.date, slot, title: byId.get(entry.recipeId)?.title ?? `A planned ${name}`, calories: known(byId.get(entry.recipeId)?.nutrition, 'calories') })).sort((a, b) => a.date.localeCompare(b.date));
    const note = free.size ? `${free.size} ${name}${free.size === 1 ? ' is' : 's are'} still open. More saved recipes would help fill the week.` : '';
    return { dinners, planned, note };
}
