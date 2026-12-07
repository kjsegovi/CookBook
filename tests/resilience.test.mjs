import test from 'node:test';
import assert from 'node:assert/strict';
import { ApiError, TIMEOUT_MESSAGE, isConnectionFailure, timeoutFor, withLimits, withSignIn } from '../src/lib/server-call.ts';
import { discardUnsynced, outboxKey, pendingUploadIds, unsyncedCount, uploadsKey } from '../src/lib/unsynced.ts';
import { safeRecipe, safeState } from '../src/lib/safe-recipe.ts';
import { SyncEngine } from '../src/lib/sync-engine.ts';
import { availability, blankRecipe, initialState, parseIngredient } from '../supabase/functions/_shared/domain.ts';
import { fixture } from './fixtures/backend.mjs';

const memory = () => { const data = new Map(); return { data, getItem: k => data.get(k) ?? null, setItem: (k, v) => data.set(k, v), removeItem: k => data.delete(k) }; };
const host = 'kitchen.supabase.co';
// Never answers; rejects with the signal's reason once it is aborted, as fetch does.
// (Node's AbortSignal.timeout doesn't keep the process alive, so a timer does.)
const hang = signal => new Promise((_, reject) => { const alive = setInterval(() => {}, 1000); signal.addEventListener('abort', () => { clearInterval(alive); reject(signal.reason); }, { once: true }); });

// Item 1: an automatic sign-out keeps unsynced changes for the same account.

test('a 401 renews the session and retries once without signing out', async () => {
    const tokens = [], signOuts = [];
    const result = await withSignIn(async token => { tokens.push(token); return { status: token === 'fresh' ? 200 : 401 }; }, { token: 'old', refresh: async () => 'fresh', signOut: async () => { signOuts.push(true); } });
    assert.equal(result.status, 200); assert.deepEqual(tokens, ['old', 'fresh']); assert.equal(signOuts.length, 0);
});

test('a session that cannot be renewed signs out; one that cannot be reached does not', async () => {
    const signOuts = [];
    const auth = refresh => ({ token: 'old', refresh, signOut: async () => { signOuts.push(true); } });
    assert.equal((await withSignIn(async () => ({ status: 401 }), auth(async () => null))).status, 401);
    assert.equal(signOuts.length, 1, 'no renewal: signed out on this device');
    await assert.rejects(withSignIn(async () => ({ status: 401 }), auth(async () => { throw new ApiError(TIMEOUT_MESSAGE, 0); })), error => isConnectionFailure(error));
    assert.equal(signOuts.length, 1, 'offline renewal keeps the session');
    let sends = 0;
    assert.equal((await withSignIn(async () => ({ status: ++sends === 1 ? 401 : 401 }), auth(async () => 'fresh'))).status, 401);
    assert.equal(sends, 2, 'only one retry'); assert.equal(signOuts.length, 2, 'still rejected after renewal: signed out');
});

test('an automatic sign-out keeps the outbox and queued photos; they sync for the same account only', async () => {
    const f = fixture(), storage = memory(), signOuts = [];
    const alice = outboxKey(host, 'alice'), bob = outboxKey(host, 'bob');
    storage.setItem(uploadsKey(host, 'alice'), JSON.stringify(['photo-1']));
    let expired = true;
    const save = async (type, payload, id) => {
        const response = await withSignIn(async () => {
            if (expired) return { status: 401, data: { error: 'Please sign in again.' } };
            const r = await f.send('command', { method: 'POST', body: { type, payload, id } });
            return { status: r.response.status, data: r.data };
        }, { token: 'old', refresh: async () => null, signOut: async () => { signOuts.push('alice'); first.close(); } });
        if (response.status !== 200) throw new ApiError(response.data.error, response.status);
        return response.data;
    };
    const read = async () => (await f.send('state')).data;
    const make = key => new SyncEngine(f.row, { save, read, storage, key, retryDelay: () => 60000 });
    const first = make(alice);
    first.enqueue('shopping.save', { id: 'lemons', name: 'lemons', amount: 2, unit: '' });
    assert.equal(await first.flush(), false);
    assert.deepEqual(signOuts, ['alice'], 'the session could not be renewed');
    assert.equal(first.status.problems.length, 0, 'a 401 is not a rejected change');
    // What the app does on SIGNED_OUT no longer touches the saved changes.
    assert.equal(unsyncedCount(storage, host, 'alice'), 1);
    assert.deepEqual(pendingUploadIds(storage, host, 'alice'), ['photo-1']);
    // Another account on this device never sees or sends them.
    const other = make(bob);
    assert.equal(other.pending, 0); assert.equal(other.view.state.shopping.length, 0); other.close();
    // The same account signs back in: the outbox replays and syncs.
    expired = false;
    const again = make(alice);
    assert.equal(again.view.state.shopping[0].name, 'lemons');
    assert.equal(await again.flush(), true);
    assert.equal(f.row.state.shopping[0].name, 'lemons'); assert.equal(unsyncedCount(storage, host, 'alice'), 0);
});

test('signing out on purpose discards only that account\'s unsynced changes', () => {
    const storage = memory();
    storage.setItem(outboxKey(host, 'alice'), JSON.stringify({ queue: [{ id: '1', type: 'shopping.save', payload: {}, at: 0 }], problems: [] }));
    storage.setItem(uploadsKey(host, 'alice'), JSON.stringify(['photo-1', 'photo-2']));
    storage.setItem(outboxKey(host, 'bob'), JSON.stringify({ queue: [{ id: '2', type: 'shopping.save', payload: {}, at: 0 }], problems: [] }));
    assert.deepEqual(discardUnsynced(storage, host, 'alice'), ['photo-1', 'photo-2'], 'returns the photos to forget');
    assert.equal(unsyncedCount(storage, host, 'alice'), 0); assert.deepEqual(pendingUploadIds(storage, host, 'alice'), []);
    assert.equal(unsyncedCount(storage, host, 'bob'), 1, 'another account keeps its changes');
    assert.deepEqual(discardUnsynced(storage, host, ''), []);
});

// Item 2: every server call has a time limit; only reads retry.

test('a call that takes too long becomes a clear ApiError', async () => {
    const started = Date.now();
    await assert.rejects(withLimits(hang, { timeout: 20 }), error => error instanceof ApiError && error.status === 408 && error.message === TIMEOUT_MESSAGE);
    assert.ok(Date.now() - started < 2000);
    await assert.rejects(withLimits(async () => { throw new TypeError('Failed to fetch'); }, { timeout: 1000 }), error => error instanceof ApiError && error.status === 0 && error.message === TIMEOUT_MESSAGE);
});

test('reads retry once after a timeout or dropped connection; writes do not', async () => {
    let attempts = 0;
    await assert.rejects(withLimits(signal => { attempts++; return hang(signal); }, { timeout: 15, retry: true }), { status: 408 });
    assert.equal(attempts, 2, 'GET: one retry, then the error');
    attempts = 0;
    await assert.rejects(withLimits(signal => { attempts++; return hang(signal); }, { timeout: 15, retry: false }), { status: 408 });
    assert.equal(attempts, 1, 'POST: no retry');
    attempts = 0;
    assert.equal(await withLimits(async () => { if (++attempts === 1) throw new TypeError('Failed to fetch'); return 'ok'; }, { timeout: 1000, retry: true }), 'ok');
    assert.equal(attempts, 2);
    attempts = 0;
    assert.equal(await withLimits(async () => { if (++attempts === 1) throw new ApiError('Busy', 503); return 'ok'; }, { timeout: 1000, retry: true }), 'ok', 'a busy gateway is retried for reads');
    attempts = 0;
    await assert.rejects(withLimits(async () => { attempts++; throw new ApiError('Not found', 404); }, { timeout: 1000, retry: true }), { status: 404 });
    assert.equal(attempts, 1, 'an answer from the server is not retried');
});

test('the caller\'s signal is respected: its timeout is a clear error, its cancel passes through', async () => {
    let attempts = 0;
    await assert.rejects(withLimits(signal => { attempts++; return hang(signal); }, { timeout: 5000, signal: AbortSignal.timeout(15), retry: true }), { status: 408, message: TIMEOUT_MESSAGE });
    assert.equal(attempts, 1, 'no retry once the caller\'s own time is up');
    const controller = new AbortController();
    const pending = withLimits(hang, { timeout: 5000, signal: controller.signal, retry: true });
    controller.abort();
    await assert.rejects(pending, error => !(error instanceof ApiError) && error.name === 'AbortError');
});

test('imports, restores and photo uploads get longer limits', () => {
    assert.equal(timeoutFor('import', 'POST'), 45000);
    assert.equal(timeoutFor('restore', 'POST'), 60000);
    assert.equal(timeoutFor('photos?id=1', 'POST'), 60000);
    assert.equal(timeoutFor('export'), 25000);
    assert.equal(timeoutFor('command', 'POST'), 25000);
});

// Item 4: malformed records show blanks instead of throwing.

test('malformed recipes are shown with blanks and never throw', () => {
    const broken = { id: 'old', title: 42, ingredients: [{ name: 'rice', amount: '2' }, null, { id: 'x', name: 'salt', amount: null, unit: 5 }], steps: 'Cook.', tags: null, categories: [7, 'Dinner'], images: undefined, servings: 0, nutrition: { calories: '100', text: 3 }, updatedAt: '2024-01-01T00:00:00.000Z' };
    const recipe = safeRecipe(broken);
    assert.equal(recipe.title, '42'); assert.deepEqual(recipe.steps, []); assert.deepEqual(recipe.tags, []); assert.deepEqual(recipe.images, []);
    assert.deepEqual(recipe.categories, ['7', 'Dinner']); assert.equal(recipe.servings, 2); assert.equal(recipe.updatedAt, broken.updatedAt, 'sync checks keep the saved version');
    assert.deepEqual(recipe.ingredients.map(i => [i.name, i.amount, i.unit]), [['rice', null, ''], ['', null, ''], ['salt', null, '5']]);
    assert.ok(recipe.ingredients.every(i => typeof i.id === 'string' && i.id));
    assert.deepEqual(recipe.nutrition, { calories: 100, text: '3' }, 'nutrition is read as numbers and text');
    assert.equal(safeRecipe({ nutrition: 'lots' }).nutrition, null, 'unreadable nutrition is left out');
    assert.equal(safeRecipe(broken), recipe, 'the fixed copy is reused');
    assert.doesNotThrow(() => availability(initialState(), recipe, 4));
    assert.equal(safeRecipe(null).title, '');
});

test('well-formed records and state come back unchanged', () => {
    const good = { ...blankRecipe(), title: 'Rice', ingredients: [parseIngredient('100 g rice')], steps: ['Cook.'] };
    assert.equal(safeRecipe(good), good);
    const state = { ...initialState(), recipes: [good] };
    assert.equal(safeState(state), state);
    const messy = { ...initialState(), recipes: [good, { id: 'bad', title: 'Bad' }], drafts: [{ id: 'd', recipe: { title: null }, text: null }] };
    const shown = safeState(messy);
    assert.notEqual(shown, messy); assert.equal(shown.recipes[0], good); assert.deepEqual(shown.recipes[1].ingredients, []);
    assert.equal(shown.drafts[0].recipe.title, ''); assert.deepEqual(shown.drafts[0].warnings, []); assert.equal(shown.pantry, messy.pantry);
    assert.equal(safeState(messy).recipes, shown.recipes, 'the same lists are reused');
});
