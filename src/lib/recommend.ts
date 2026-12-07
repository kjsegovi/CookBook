// "Recommended for you": picks from the household's own library, worked out on
// the device from the cookbook snapshot, so they also work offline.
import { availability as computeAvailability, type Recipe, type State } from '../../supabase/functions/_shared/domain.ts';
import { canonicalLink, httpsImage, linkKey, sourceLabel, type Recommendation } from '../../supabase/functions/_shared/recommendation-links.ts';

export type PickKind = 'try' | 'favorite' | 'pantry' | 'similar';
export type LibraryPick = { kind: PickKind; recipe: Recipe; reason: string; score: number };
export type ShelfItem =
    | { type: 'library'; key: string; recipe: Recipe; badge: string; reason: string }
    | { type: 'outside'; key: string; pick: Recommendation; badge: string; reason: string };
type Availability = (state: State, recipe: Recipe, servings: number) => { status: string }[];

const DAY = 86400000;
export const daysBetween = (from: string, to: string) => Math.round((Date.parse(to + 'T12:00:00Z') - Date.parse(from + 'T12:00:00Z')) / DAY);
/** Deterministic 0–1 value per day and recipe, so the shelf changes daily but not on every render. */
export function dailyJitter(date: string, id: string) {
    let hash = 0x811c9dc5;
    for (const char of date + ':' + id) { hash ^= char.charCodeAt(0); hash = Math.imul(hash, 0x01000193) >>> 0; }
    return hash / 0x100000000;
}
const shorten = (text: string, max = 40) => text.length > max ? text.slice(0, max - 1).trimEnd() + '…' : text;

export type History = { lastCooked: string; lastPlanned: string; upcoming: boolean };
/** Last cooked (batches and finished plans), last past plan, and whether a meal is still ahead. */
export function cookingHistory(state: Pick<State, 'plan' | 'batches'>, today: string) {
    const map = new Map<string, History>();
    const entry = (id: string) => { let h = map.get(id); if (!h) { h = { lastCooked: '', lastPlanned: '', upcoming: false }; map.set(id, h); } return h; };
    for (const batch of state.batches) { const h = entry(batch.recipeId), date = batch.preparedAt.slice(0, 10); if (date > h.lastCooked) h.lastCooked = date; }
    for (const plan of state.plan) {
        if (!plan.recipeId) continue;
        const h = entry(plan.recipeId);
        if (!plan.done && plan.date >= today) h.upcoming = true;
        else if (plan.kind !== 'cook') continue;
        else if (plan.done) { if (plan.date > h.lastCooked) h.lastCooked = plan.date; }
        else if (plan.date > h.lastPlanned) h.lastPlanned = plan.date;
    }
    return map;
}

function sinceLabel(days: number) {
    if (days >= 84) return `You haven’t made this in ${Math.floor(days / 30)} months`;
    return `You haven’t made this in ${Math.max(1, Math.floor(days / 7))} weeks`;
}
const words = (recipe: Recipe) => new Set(recipe.tags.map(tag => tag.toLowerCase().trim()).filter(Boolean));
const categories = (recipe: Recipe) => new Set((recipe.categories?.length ? recipe.categories : [recipe.category]).filter(Boolean));

/**
 * Library recipes worth suggesting today, best first, mixing the reasons:
 * want-to-try recipes never cooked or planned, favorites or 4–5 star recipes
 * not made in 30+ days, recipes the pantry mostly covers, and recipes like a
 * favorite. Meals already planned ahead or made in the last two weeks are left out.
 */
export function libraryPicks(state: State, today: string, options: { limit?: number; availability?: Availability } = {}): LibraryPick[] {
    const limit = options.limit ?? 8, check = options.availability ?? computeAvailability;
    const history = cookingHistory(state, today);
    const loved = state.recipes.filter(recipe => recipe.favorite || (recipe.rating ?? 0) >= 5);
    const best = new Map<string, LibraryPick>();
    const offer = (pick: LibraryPick) => { const current = best.get(pick.recipe.id); if (!current || pick.score > current.score) best.set(pick.recipe.id, pick); };
    for (const recipe of state.recipes) {
        if (!recipe.title) continue;
        const h = history.get(recipe.id), last = [h?.lastCooked ?? '', h?.lastPlanned ?? ''].sort().at(-1) ?? '';
        if (h?.upcoming) continue;
        const since = last ? daysBetween(last, today) : Infinity;
        if (since < 14) continue;
        if (recipe.wantToTry && !h?.lastCooked && !h?.lastPlanned) offer({ kind: 'try', recipe, reason: 'On your want-to-try list', score: 3 });
        const rating = recipe.rating ?? 0;
        if ((recipe.favorite || rating >= 4) && since >= 30) offer({
            kind: 'favorite', recipe, score: 2.5 + (recipe.favorite ? 0.3 : 0) + rating * 0.1,
            reason: Number.isFinite(since) ? sinceLabel(since) : recipe.favorite ? 'One of your favorites' : `You rated this ${rating} stars`,
        });
        const items = recipe.ingredients.length ? check(state, recipe, state.settings.servings) : [];
        const ready = items.filter(item => item.status === 'ready').length;
        if (items.length >= 3 && ready / items.length >= 0.75) offer({
            kind: 'pantry', recipe, score: 2 + ready / items.length,
            reason: ready === items.length ? `Your pantry covers all ${items.length} ingredients` : `Your pantry covers ${ready} of ${items.length} ingredients`,
        });
        if (!recipe.favorite) {
            const tags = words(recipe), cats = categories(recipe);
            let match: Recipe | undefined, strength = 0;
            for (const favorite of loved) {
                if (favorite.id === recipe.id) continue;
                const shared = [...words(favorite)].filter(tag => tags.has(tag)).length + [...categories(favorite)].filter(c => cats.has(c)).length * 0.5;
                if (shared > strength) { strength = shared; match = favorite; }
            }
            if (match && strength >= 1) offer({ kind: 'similar', recipe, score: 1.5 + Math.min(strength, 2) * 0.25, reason: `Like your favorite ${shorten(match.title)}` });
        }
    }
    // Rotate daily, then take the best of each reason in turn so the shelf stays varied.
    const groups = new Map<PickKind, LibraryPick[]>();
    for (const pick of best.values()) {
        const ranked = { ...pick, score: pick.score + dailyJitter(today, pick.recipe.id) * 1.5 };
        groups.set(ranked.kind, [...(groups.get(ranked.kind) ?? []), ranked]);
    }
    const queues = [...groups.values()].map(list => list.sort((a, b) => b.score - a.score || a.recipe.id.localeCompare(b.recipe.id)));
    const result: LibraryPick[] = [];
    while (result.length < limit && queues.some(queue => queue.length)) {
        queues.sort((a, b) => (b[0]?.score ?? -1) - (a[0]?.score ?? -1));
        for (const queue of queues) { const next = queue.shift(); if (next) result.push(next); if (result.length >= limit) break; }
    }
    return result;
}

/** Outside picks that are safe to show: https only, not already saved, not hidden on this device. */
export function usableOutsidePicks(picks: unknown, state: Pick<State, 'recipes' | 'drafts'>, hidden: Iterable<string> = []): Recommendation[] {
    if (!Array.isArray(picks)) return [];
    const hide = new Set(hidden), saved = new Set([...state.recipes.map(r => r.sourceUrl), ...state.drafts.map(d => d.recipe.sourceUrl)].map(linkKey).filter(Boolean));
    const seen = new Set<string>(), result: Recommendation[] = [];
    for (const raw of picks) {
        if (!raw || typeof raw !== 'object') continue;
        const pick = raw as Record<string, unknown>, url = canonicalLink(pick.url), key = linkKey(url);
        const title = typeof pick.title === 'string' ? pick.title.trim().slice(0, 200) : '';
        if (!url || !title || typeof pick.id !== 'string' || hide.has(pick.id) || saved.has(key) || seen.has(key)) continue;
        seen.add(key);
        const source = pick.source === 'youtube' || pick.source === 'tiktok' ? pick.source : 'site';
        result.push({ id: pick.id, source, url, title, image: httpsImage(pick.image), author: typeof pick.author === 'string' ? pick.author.slice(0, 200) : '', reason: typeof pick.reason === 'string' ? pick.reason.slice(0, 200) : '', createdAt: typeof pick.createdAt === 'string' ? pick.createdAt : '' });
    }
    return result;
}

/** Six to eight cards: library picks first, with an outside pick in every third place. */
export function mergeShelf(library: LibraryPick[], outside: Recommendation[], total = 8): ShelfItem[] {
    const outsideCount = Math.min(outside.length, Math.max(3, total - library.length));
    const libraryCount = Math.min(library.length, total - outsideCount);
    const own = library.slice(0, libraryCount).map<ShelfItem>(pick => ({ type: 'library', key: 'recipe:' + pick.recipe.id, recipe: pick.recipe, badge: 'Your library', reason: pick.reason }));
    const web = outside.slice(0, outsideCount).map<ShelfItem>(pick => ({ type: 'outside', key: 'web:' + pick.id, pick, badge: sourceLabel(pick.source, pick.url), reason: pick.reason || (pick.author ? 'From ' + shorten(pick.author) : 'Something new to try') }));
    const shelf: ShelfItem[] = [];
    while (own.length || web.length) {
        if ((shelf.length % 3 === 2 || !own.length) && web.length) shelf.push(web.shift()!);
        else shelf.push(own.shift()!);
    }
    return shelf;
}
