import { DomainError, reserved, type State } from './domain.ts';
import { collections, stableJson, type Collection, type Row } from './state-patch.ts';

// What Claude changed in the shared cookbook, kept so it can be put back.
export type ChangeRecord = { collection: Collection; id: string; before: Row | null; after: Row | null };
export type CookbookUndo = { records: ChangeRecord[] };
const same = (a: unknown, b: unknown) => a === b || stableJson(a) === stableJson(b);
// A history of stock changes isn't put back; the change itself is.
const undoable = collections.filter(name => name !== 'movements');
const rows = (state: State, name: Collection) => (state[name] ?? []) as Row[];

/** Every record one change added, edited or removed. */
export function changedRecords(before: State, after: State): ChangeRecord[] {
    return undoable.flatMap(collection => {
        const old = new Map(rows(before, collection).map(row => [row.id, row])), now = new Map(rows(after, collection).map(row => [row.id, row]));
        return [...new Set([...old.keys(), ...now.keys()])].flatMap(id => {
            const a = old.get(id) ?? null, b = now.get(id) ?? null;
            return same(a, b) ? [] : [{ collection, id, before: a, after: b }];
        });
    });
}

/** Things that must point at something that exists. */
function broken(state: State) {
    const recipes = new Set(state.recipes.map(recipe => recipe.id)), problems = new Set<string>();
    for (const entry of state.plan) {
        if (entry.done) continue;
        if (!recipes.has(entry.recipeId)) problems.add('meal ' + entry.id);
        if (entry.kind !== 'leftover') continue;
        const batch = state.batches.find(b => b.id === entry.batchId), cook = state.plan.find(p => p.id === entry.batchId && p.kind === 'cook' && !p.done);
        const available = batch ? batch.remaining : cook ? cook.cookServings - cook.eatServings : -1;
        if (reserved(state, entry.batchId) > available + 0.000001 || (!batch && cook && entry.date < cook.date)) problems.add('leftovers ' + entry.id);
    }
    for (const batch of state.batches) if (batch.remaining > 0 && !recipes.has(batch.recipeId)) problems.add('batch ' + batch.id);
    for (const menu of state.menus ?? []) if (!menu.items.length || menu.items.some(item => !recipes.has(item.recipeId))) problems.add('menu ' + menu.id);
    return problems;
}
const changedSince = () => new DomainError('This was changed again since, so it can’t be undone.', 409);

/** Puts back one change. Anything changed again since is left alone and reported. */
export function undoChange(state: State, input: unknown, at: string): State {
    const records = (input as CookbookUndo)?.records;
    if (!Array.isArray(records) || !records.length || records.some(r => !(undoable as readonly string[]).includes(r?.collection) || typeof r.id !== 'string')) throw new DomainError('This change can no longer be undone.', 409);
    const next = { ...state } as State & Record<Collection, Row[]>;
    for (const { collection, id, before, after } of records) {
        const current = rows(next, collection).find(row => row.id === id) as Record<string, unknown> | undefined;
        const put = (row: Row) => { (next as any)[collection] = current ? rows(next, collection).map(old => old.id === id ? row : old) : [...rows(next, collection), row]; };
        if (!after) { if (current) throw changedSince(); put(before!); continue; }
        if (!current) throw changedSince();
        if (!before) {
            // A save moves updatedAt forward without changing anything a person would see.
            if (!same({ ...current, updatedAt: '' }, { ...after, updatedAt: '' })) throw changedSince();
            (next as any)[collection] = rows(next, collection).filter(row => row.id !== id);
            continue;
        }
        // Only the details Claude changed go back, so a rating given since then stays.
        const old = before as unknown as Record<string, unknown>, made = after as unknown as Record<string, unknown>, row = { ...current };
        for (const key of new Set([...Object.keys(old), ...Object.keys(made)])) {
            if (key === 'updatedAt' || same(old[key], made[key])) continue;
            if (!same(current[key], made[key])) throw changedSince();
            if (key in old) row[key] = old[key]; else delete row[key];
        }
        if (typeof row.updatedAt === 'string') row.updatedAt = Date.parse(at) > Date.parse(row.updatedAt) ? at : new Date(Date.parse(row.updatedAt) + 1).toISOString();
        put(row as Row);
    }
    const known = broken(state);
    if ([...broken(next)].some(problem => !known.has(problem))) throw new DomainError('Something else depends on this now, so it can’t be undone. Remove those meals first.', 409);
    return next;
}
