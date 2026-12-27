import test from 'node:test';
import assert from 'node:assert/strict';
import { describeFood } from '../supabase/functions/_shared/describe-food.ts';
import { foodSources } from '../supabase/functions/_shared/foods.ts';
import { fixture } from './fixtures/backend.mjs';

const page = { type: 'web_search_result', title: 'Pesto pizza', url: 'https://example.com/pizza' };
const pizza = { name: 'Pesto pizza', brand: 'Trader Joe’s', portion: '1/3 pizza (140 g)', count: 2, calories: 330.04, protein: 13, carbs: 37, fat: 14, fiber: null, sugar: 3, saturatedFat: 5, sodium: 560, sourceUrl: page.url };
const said = (foods, stop_reason = 'end_turn') => ({ stop_reason, content: [{ type: 'text', text: 'Let me look.' }, { type: 'web_search_tool_result', content: [page] }, { type: 'text', text: JSON.stringify({ foods }) }] });
function claude(...answers) {
    const seen = [];
    const get = async (url, init) => { seen.push({ url: String(url), body: JSON.parse(init.body), headers: init.headers }); const answer = answers.shift(); if (answer instanceof Error) throw answer; return answer instanceof Response ? answer : Response.json(answer); };
    return { seen, describe: text => describeFood(text, { key: 'test-key', fetch: get }) };
}
const refused = status => new Response(JSON.stringify({ error: { type: 'x', message: 'secret detail' } }), { status });

test('a description becomes foods with amounts for one portion and the page they came from', async () => {
    const { seen, describe } = claude(said([pizza]));
    assert.deepEqual(await describe('  Pesto pizza from trader joe’s '), { foods: [{ name: 'Pesto pizza', brand: 'Trader Joe’s', portion: '1/3 pizza (140 g)', count: 2, amounts: { calories: 330, protein: 13, carbs: 37, fat: 14, sugar: 3, saturatedFat: 5, sodium: 560 }, source: { title: 'Pesto pizza', url: page.url } }] });
    assert.equal(seen[0].url, 'https://api.anthropic.com/v1/messages');
    assert.equal(seen[0].headers['x-api-key'], 'test-key');
    assert.deepEqual(seen[0].body.messages, [{ role: 'user', content: 'Pesto pizza from trader joe’s' }], 'only the description is sent');
    assert.equal(seen[0].body.tools[0].max_uses, 3);
});

test('a page Claude never found is not a source, and impossible numbers are dropped', async () => {
    const { foods } = await claude(said([{ ...pizza, sourceUrl: 'https://made-up.example/x', count: -1, protein: 9999, portion: '' }, { ...pizza, calories: null }, { ...pizza, name: ' ' }])).describe('pizza');
    assert.equal(foods.length, 1);
    assert.equal(foods[0].source, null);
    assert.deepEqual([foods[0].count, foods[0].portion, 'protein' in foods[0].amounts], [1, '1 serving', false]);
});

test('a paused search goes on, with the answer so far sent back unchanged', async () => {
    const paused = said([], 'pause_turn'), { seen, describe } = claude(paused, { stop_reason: 'end_turn', content: [{ type: 'text', text: JSON.stringify({ foods: [pizza] }) }] });
    assert.equal((await describe('pizza')).foods[0].source.url, page.url);
    assert.deepEqual(seen[1].body.messages[1], { role: 'assistant', content: paused.content });
});

test('every way it can fail says so in plain words, without leaking details', async t => {
    t.mock.method(console, 'error', () => {});
    const fails = (answers, message) => assert.rejects(claude(...answers).describe('pizza'), error => message.test(error.message) && !/secret/.test(error.message));
    await fails([refused(401)], /key isn’t working/);
    await fails([refused(429)], /busy/);
    await fails([refused(500)], /can’t answer/);
    await fails([new Response(JSON.stringify({ error: { message: 'Your credit balance is too low' } }), { status: 400 })], /credit has run out/);
    await fails([new Error('secret network')], /can’t be reached/);
    await fails([said([], 'refusal')], /another way/);
    await fails([said([pizza], 'schema_enforcement_failed')], /another way/);
    await fails([{ stop_reason: 'end_turn', content: [{ type: 'text', text: '{"foods":[{' }] }], /couldn’t be read/);
    await fails(Array.from({ length: 3 }, () => said([], 'pause_turn')), /another way/);
    await assert.rejects(describeFood('pizza', {}), /isn’t set up/);
    await assert.rejects(describeFood(' a ', { key: 'x' }), /few words/);
});

test('describing food needs a login and changes nothing', async t => {
    const original = globalThis.fetch; t.after(() => { globalThis.fetch = original; }); globalThis.fetch = async () => Response.json(said([pizza]));
    const f = fixture('owner', undefined, [], { claudeKey: 'test-key' });
    assert.equal((await f.send('foods/describe', { method: 'POST', body: { text: 'pizza' }, token: null })).response.status, 401);
    assert.equal((await f.send('foods/describe', { method: 'POST', body: { text: 'pizza' } })).data.foods[0].name, 'Pesto pizza');
    assert.equal((await fixture().send('foods/describe', { method: 'POST', body: { text: 'pizza' } })).response.status, 503);
    assert.equal(f.calls.writes, 0);
});

test('search leaves out words that say nothing about the food', async () => {
    const asked = [], sources = foodSources({ usdaKey: 'k', fetch: async (_, init) => { asked.push(JSON.parse(init.body).query); return Response.json({ foods: [] }); } });
    for (const words of ['Pesto pizza from Amy’s', 'some rice with beans', 'the']) await sources.search(words);
    assert.deepEqual([...new Set(asked)], ["Pesto pizza Amy's", 'rice beans', 'the']);
});
