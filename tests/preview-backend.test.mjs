import test from 'node:test';
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { fileURLToPath } from 'node:url';

// The synthetic UI fixture also accepts scripted clients, which send no Origin header.
const script = fileURLToPath(new URL('./fixtures/preview-backend.mjs', import.meta.url));

async function startFixture() {
    const child = spawn(process.execPath, [script], { env: { ...process.env, COOKBOOK_FIXTURE_PORT: '0' }, stdio: ['ignore', 'pipe', 'inherit'] });
    const base = await new Promise((resolve, reject) => {
        let output = '';
        child.stdout.on('data', chunk => { output += chunk; const match = output.match(/http:\/\/127\.0\.0\.1:\d+/); if (match) resolve(match[0]); });
        child.on('exit', code => reject(new Error('Fixture exited with ' + code)));
    });
    return { base, stop: () => child.kill() };
}

test('the preview fixture accepts native requests without an Origin and still refuses other websites', async () => {
    const { base, stop } = await startFixture();
    try {
        const native = await fetch(base + '/functions/v1/cookbook/state');
        assert.equal(native.status, 401, 'no Origin and no token: sign in, not forbidden');
        const foreign = await fetch(base + '/functions/v1/cookbook/state', { headers: { origin: 'https://other.example.test' } });
        assert.equal(foreign.status, 403);
        const site = await fetch(base + '/auth/v1/token?grant_type=password', {
            method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ email: 'qa@example.test', password: 'local-qa-password' }),
        });
        assert.equal(site.status, 200, 'native sign-in works without an Origin');
    } finally { stop(); }
});

test('the preview fixture keeps a separate health log for each account and looks up sample foods', async () => {
    const { base, stop } = await startFixture();
    try {
        const signIn = async email => (await (await fetch(base + '/auth/v1/token?grant_type=password', { method: 'POST', body: JSON.stringify({ email, password: 'local-qa-password' }) })).json()).access_token;
        const [one, two] = [await signIn('qa@example.test'), await signIn('qa2@example.test')];
        const call = async (path, token, body) => { const r = await fetch(base + path, { method: 'POST', headers: { authorization: 'Bearer ' + token, 'content-type': 'application/json' }, body: JSON.stringify(body) }); return { status: r.status, data: await r.json() }; };
        const sync = (token, body) => call('/rest/v1/rpc/sync_health_log', token, body);
        const id = crypto.randomUUID(), entry = { id, kind: 'weight', day: '2027-01-02', changedAt: '2026-01-02T08:00:00Z', data: { kilograms: 80 } };
        const saved = await sync(one, { changes: [entry] });
        assert.deepEqual(saved.data.entries.map(e => [e.id, e.deleted]), [[id, false]]);
        assert.deepEqual((await sync(two, {})).data.entries, []);
        const removed = await sync(one, { changes: [{ ...entry, data: undefined, deleted: true, changedAt: '2026-01-02T09:00:00Z' }], since: saved.data.revision });
        assert.deepEqual(removed.data.entries.map(e => [e.data, e.deleted]), [[{}, true]]);
        assert.equal((await sync(one, { changes: [{ id }] })).status, 400);
        assert.equal((await call('/functions/v1/cookbook/foods/barcode', one, { code: '012345678905' })).data.food.name, 'Sample oat bar');
        assert.equal((await call('/functions/v1/cookbook/foods/estimate', one, { recipeId: 'lemon-rice' })).data.lines[0].grams, 400);
    } finally { stop(); }
});
