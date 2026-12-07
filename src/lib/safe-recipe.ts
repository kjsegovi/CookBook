// Recipes for display. Records saved by older versions or imports can miss a
// list or hold a number where text belongs; the screens would throw on them.
// These helpers fill the gaps with blanks and never throw. A record that is
// already well formed is returned as is (same object), so caches keyed on it
// keep working, and ids and updatedAt stay exactly as saved for sync checks.
import { NUTRIENTS, normalizeNutrition, type ImportDraft, type IngredientLine, type Nutrition, type Recipe, type State } from '../../supabase/functions/_shared/domain.ts';

const text = (value: unknown): string => typeof value === 'string' ? value : typeof value === 'number' && Number.isFinite(value) ? String(value) : '';
const count = (value: unknown, fallback: number, min = 0) => typeof value === 'number' && Number.isFinite(value) && value >= min ? value : fallback;
// The same list when every entry is already text.
function texts(value: unknown): string[] {
    if (!Array.isArray(value)) return [];
    return value.every(item => typeof item === 'string') ? value : value.map(text).filter(Boolean);
}
function ingredient(value: any, index: number): IngredientLine {
    if (!value || typeof value !== 'object') return { id: 'ingredient-' + index, name: text(value), amount: null, unit: '', group: '', note: '', raw: text(value) };
    const amount = typeof value.amount === 'number' && Number.isFinite(value.amount) ? value.amount : null;
    if (typeof value.id === 'string' && value.id && typeof value.name === 'string' && (value.amount === null || amount !== null) && ['unit', 'group', 'note', 'raw'].every(key => typeof value[key] === 'string')) return value;
    return { ...value, id: text(value.id) || 'ingredient-' + index, name: text(value.name), amount, unit: text(value.unit), group: text(value.group), note: text(value.note), raw: text(value.raw) };
}
function ingredients(value: unknown): IngredientLine[] {
    if (!Array.isArray(value)) return [];
    const list = value.map(ingredient);
    return list.every((item, i) => item === value[i]) ? value : list;
}
function nutrition(value: unknown): Nutrition | null {
    if (!value || typeof value !== 'object') return null;
    const n = value as Record<string, unknown>;
    const valid = NUTRIENTS.every(key => n[key] === undefined || typeof n[key] === 'number' && Number.isFinite(n[key])) &&
        ['servingSize', 'text'].every(key => n[key] === undefined || typeof n[key] === 'string') && (n.estimated === undefined || typeof n.estimated === 'boolean');
    return valid ? value as Nutrition : normalizeNutrition(value);
}
const fixed = new WeakMap<object, Recipe>();
export function safeRecipe(input: unknown): Recipe {
    const r = (input && typeof input === 'object' ? input : {}) as any;
    const done = fixed.get(r);
    if (done) return done;
    const recipe: Recipe = {
        ...r,
        id: text(r.id), title: text(r.title), description: text(r.description),
        servings: count(r.servings, 2, 0.000001), prepMinutes: count(r.prepMinutes, 0), cookMinutes: count(r.cookMinutes, 0),
        category: text(r.category), tags: texts(r.tags), favorite: r.favorite === true, wantToTry: r.wantToTry === true,
        image: text(r.image), sourceUrl: text(r.sourceUrl), author: text(r.author),
        ingredients: ingredients(r.ingredients), steps: texts(r.steps), notes: text(r.notes),
        createdAt: text(r.createdAt), updatedAt: typeof r.updatedAt === 'string' ? r.updatedAt : '',
        rating: count(r.rating, 0), categories: texts(r.categories), images: texts(r.images), related: texts(r.related), nutrition: nutrition(r.nutrition),
    };
    // Nothing needed fixing: keep the original object.
    if ((Object.keys(recipe) as (keyof Recipe)[]).every(key => Object.is(recipe[key], r[key]))) return r;
    if (input && typeof input === 'object') fixed.set(r, recipe);
    return recipe;
}
export function safeDraft(input: unknown): ImportDraft {
    const d = (input && typeof input === 'object' ? input : {}) as any;
    const draft: ImportDraft = { ...d, id: text(d.id), recipe: safeRecipe(d.recipe), text: text(d.text), warnings: texts(d.warnings), createdAt: text(d.createdAt) };
    return (Object.keys(draft) as (keyof ImportDraft)[]).every(key => Object.is(draft[key], d[key])) ? d : draft;
}
// The state the screens draw: recipes and drafts made safe to show. The same
// state object comes back when nothing needed fixing.
const fixedLists = new WeakMap<object, unknown[]>();
function list<T>(value: unknown, fix: (item: unknown) => T): T[] {
    if (!Array.isArray(value)) return [];
    const known = fixedLists.get(value);
    if (known) return known as T[];
    const next = value.map(fix);
    const result = next.every((item, i) => item === value[i]) ? value as T[] : next;
    fixedLists.set(value, result);
    return result;
}
export function safeState(state: State): State {
    const recipes = list(state.recipes, safeRecipe), drafts = list(state.drafts, safeDraft);
    return recipes === state.recipes && drafts === state.drafts ? state : { ...state, recipes, drafts };
}
