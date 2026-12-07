import test from 'node:test';
import assert from 'node:assert/strict';
import { initialState, blankRecipe, parseIngredient } from '../supabase/functions/_shared/domain.ts';
import { libraryPicks, mergeShelf, usableOutsidePicks, cookingHistory, dailyJitter } from '../src/lib/recommend.ts';
import { canonicalLink, linkKey, sourceOf, sourceLabel, httpsImage } from '../supabase/functions/_shared/recommendation-links.ts';

const TODAY = '2026-12-07';
const recipe = (id, extra = {}) => ({ ...blankRecipe(), id, title: '[Sample] ' + id, wantToTry: false, ingredients: [parseIngredient('1 onion')], steps: ['Cook.'], ...extra });
const plan = (recipeId, date, extra = {}) => ({ id: 'plan-' + recipeId + date, date, slot: 'Dinner', kind: 'cook', recipeId, batchId: '', cookServings: 2, eatServings: 2, done: false, note: '', ...extra });
const state = (recipes, extra = {}) => ({ ...initialState(), recipes, ...extra });
const reasonFor = (picks, id) => picks.find(p => p.recipe.id === id)?.reason;

test('want-to-try recipes never cooked or planned are suggested', () => {
    const s = state([recipe('fresh', { wantToTry: true }), recipe('tried', { wantToTry: true }), recipe('planned', { wantToTry: true })], {
        batches: [{ id: 'b', recipeId: 'tried', title: 'Tried', remaining: 0, cookedServings: 2, preparedAt: '2026-09-01T18:00:00Z', location: 'Fridge', planId: '' }],
        plan: [plan('planned', '2026-10-01')],
    });
    const picks = libraryPicks(s, TODAY);
    assert.equal(reasonFor(picks, 'fresh'), 'On your want-to-try list');
    assert.ok(!picks.some(p => p.recipe.id === 'tried' && p.kind === 'try'));
    assert.ok(!picks.some(p => p.recipe.id === 'planned' && p.kind === 'try'));
});

test('favorites and high-rated recipes return after 30 days, never while planned or just made', () => {
    const s = state([recipe('old-favorite', { favorite: true }), recipe('recent-favorite', { favorite: true }), recipe('upcoming', { favorite: true }), recipe('five-stars', { rating: 5 }), recipe('three-stars', { rating: 3 }), recipe('never-made', { favorite: true })], {
        plan: [plan('old-favorite', '2026-10-20', { done: true }), plan('recent-favorite', '2026-11-30', { done: true }), plan('upcoming', '2026-12-09'), plan('five-stars', '2026-08-01', { done: true }), plan('three-stars', '2026-01-01', { done: true })],
    });
    const picks = libraryPicks(s, TODAY);
    assert.equal(reasonFor(picks, 'old-favorite'), 'You haven’t made this in 6 weeks');
    assert.equal(reasonFor(picks, 'five-stars'), 'You haven’t made this in 4 months');
    assert.equal(reasonFor(picks, 'never-made'), 'One of your favorites');
    for (const id of ['recent-favorite', 'upcoming', 'three-stars']) assert.equal(reasonFor(picks, id), undefined, id);
});

test('the pantry suggestion counts covered ingredients', () => {
    const r = recipe('stew', { ingredients: ['2 onion', '1 carrot', '100 g rice', '1 tsp salt'].map(parseIngredient), servings: 2 });
    let s = state([r, recipe('bare', { ingredients: ['1 kg beef', '1 leek', '1 l stock'].map(parseIngredient) })]);
    s.pantry = [['onion', 5, ''], ['carrot', 3, ''], ['rice', 500, 'g']].map(([name, amount, unit], i) => ({ id: 'p' + i, name, amount, unit, location: 'Pantry', note: '' }));
    s.settings.servings = 2;
    const picks = libraryPicks(s, TODAY);
    assert.equal(reasonFor(picks, 'stew'), 'Your pantry covers 3 of 4 ingredients');
    assert.equal(reasonFor(picks, 'bare'), undefined);
    const custom = libraryPicks(s, TODAY, { availability: (_s, recipe) => recipe.ingredients.map(() => ({ status: 'ready' })) });
    assert.equal(reasonFor(custom, 'bare'), 'Your pantry covers all 3 ingredients');
});

test('recipes like a favorite are suggested by shared tags', () => {
    const s = state([recipe('butter', { title: 'Butter Chicken', favorite: true, tags: ['Indian', 'curry'] }), recipe('tikka', { tags: ['indian'] }), recipe('pasta', { tags: ['italian'] })]);
    s.plan = [plan('butter', '2026-12-01', { done: true })];
    const picks = libraryPicks(s, TODAY);
    assert.equal(reasonFor(picks, 'tikka'), 'Like your favorite Butter Chicken');
    assert.equal(reasonFor(picks, 'pasta'), undefined);
});

test('picks rotate deterministically by day, stay varied and respect the limit', () => {
    const recipes = Array.from({ length: 20 }, (_, i) => recipe('try-' + i, { wantToTry: true }));
    recipes.push(recipe('fav', { favorite: true }));
    const s = state(recipes);
    const today = libraryPicks(s, TODAY), again = libraryPicks(s, TODAY), tomorrow = libraryPicks(s, '2026-12-08');
    assert.equal(today.length, 8);
    assert.deepEqual(today.map(p => p.recipe.id), again.map(p => p.recipe.id));
    assert.notDeepEqual(today.map(p => p.recipe.id), tomorrow.map(p => p.recipe.id));
    assert.ok(today.some(p => p.kind === 'favorite'), 'other reasons are mixed in');
    assert.equal(libraryPicks(s, TODAY, { limit: 3 }).length, 3);
    assert.ok(dailyJitter(TODAY, 'a') >= 0 && dailyJitter(TODAY, 'a') < 1);
});

test('history reads batches, finished plans and upcoming meals', () => {
    const h = cookingHistory({ batches: [{ recipeId: 'a', preparedAt: '2026-11-01T10:00:00Z' }], plan: [plan('a', '2026-11-20', { done: true }), plan('b', '2026-12-07'), plan('c', '2026-11-01'), plan('d', '2026-12-10', { kind: 'leftover' })] }, TODAY);
    assert.equal(h.get('a').lastCooked, '2026-11-20');
    assert.equal(h.get('b').upcoming, true);
    assert.equal(h.get('c').lastPlanned, '2026-11-01');
    assert.equal(h.get('d').upcoming, true);
});

test('outside picks are https only, deduplicated and skip saved or hidden links', () => {
    const s = state([recipe('saved', { sourceUrl: 'https://www.example.com/soup/' })]);
    const picks = usableOutsidePicks([
        { id: '1', source: 'site', url: 'https://example.com/soup', title: 'Soup' },
        { id: '2', source: 'site', url: 'http://example.org/stew', title: 'Stew' },
        { id: '3', source: 'youtube', url: 'https://youtu.be/abcdefghijk?si=track', title: 'Video', image: 'javascript:alert(1)' },
        { id: '4', source: 'youtube', url: 'https://www.youtube.com/watch?v=abcdefghijk', title: 'Same video' },
        { id: '5', source: 'site', url: 'https://example.net/pie?utm_source=x', title: 'Pie', image: 'https://img.example.net/pie.jpg' },
        { id: '6', source: 'tiktok', url: 'https://www.tiktok.com/@cook/video/1', title: '' },
        { id: '7', source: 'site', url: 'https://hidden.example.com/x', title: 'Hidden' },
        null, 'junk',
    ], s, ['7']);
    assert.deepEqual(picks.map(p => p.id), ['3', '5']);
    assert.equal(picks[0].url, 'https://www.youtube.com/watch?v=abcdefghijk');
    assert.equal(picks[0].image, '');
    assert.equal(picks[1].url, 'https://example.net/pie');
    assert.equal(picks[1].image, 'https://img.example.net/pie.jpg');
});

test('the shelf mixes library and outside picks into at most eight cards', () => {
    const library = Array.from({ length: 8 }, (_, i) => ({ kind: 'try', recipe: recipe('r' + i), reason: 'On your want-to-try list', score: 1 }));
    const outside = Array.from({ length: 5 }, (_, i) => ({ id: 'w' + i, source: i ? 'site' : 'youtube', url: 'https://site' + i + '.example.com/r', title: 'Web ' + i, image: '', author: 'Chef', reason: '', createdAt: '' }));
    const shelf = mergeShelf(library, outside);
    assert.equal(shelf.length, 8);
    assert.equal(shelf.filter(item => item.type === 'outside').length, 3);
    assert.deepEqual(shelf.slice(0, 3).map(item => item.type), ['library', 'library', 'outside']);
    assert.equal(shelf[2].badge, 'YouTube');
    assert.equal(shelf[2].reason, 'From Chef');
    assert.equal(mergeShelf(library.slice(0, 2), outside).length, 7, 'outside picks fill in for a small library');
    assert.equal(mergeShelf([], []).length, 0);
    assert.deepEqual(mergeShelf(library.slice(0, 3), []).map(i => i.badge), ['Your library', 'Your library', 'Your library']);
});

test('link helpers canonicalize, label and reject unsafe addresses', () => {
    assert.equal(canonicalLink('https://www.youtube.com/shorts/abcdefghijk'), 'https://www.youtube.com/watch?v=abcdefghijk');
    assert.equal(canonicalLink('https://Example.com/a?utm_medium=x&id=2#top'), 'https://example.com/a?id=2');
    for (const bad of ['http://example.com/', 'https://user:pw@example.com/', 'https://localhost/', 'https://127.0.0.1/', 'javascript:alert(1)', 'https://example.com:8443/', 42]) assert.equal(canonicalLink(bad), '', String(bad));
    assert.equal(linkKey('https://www.example.com/soup/'), linkKey('https://example.com/soup'));
    assert.equal(sourceOf('https://www.tiktok.com/@a/video/1'), 'tiktok');
    assert.equal(sourceOf('https://youtu.be/abcdefghijk'), 'youtube');
    assert.equal(sourceOf('https://example.com/'), 'site');
    assert.equal(sourceLabel('site', 'https://www.seriouseats.com/x'), 'seriouseats.com');
    assert.equal(httpsImage('http://img.example.com/a.jpg'), '');
});
