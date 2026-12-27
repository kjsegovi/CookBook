// In-memory stand-ins for the preview: the private log's database function, and
// made-up foods in the shape USDA and Open Food Facts answer with.
const kinds = ['food', 'drink', 'weight', 'exercise'];
const uuid = /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
export function healthLogs() {
    const accounts = new Map(), access = new Map(), moved = new Map(); let changes = [];
    const ok = data => ({ data, error: null }), refuse = (message, code = '22023') => ({ data: null, error: { code, message, status: code === '42501' ? 403 : 400 } });
    const logOf = account => { if (!accounts.has(account)) accounts.set(account, { revision: 0, entries: new Map(), goals: null, goalsRevision: 0 }); return accounts.get(account); };
    const accessOf = account => access.get(account) ?? { health: false, movement: false };
    const sync = (account, { changes = [], new_goals = null, since = 0 } = {}) => {
        const now = new Date().toISOString(), log = logOf(account);
        if (!Array.isArray(changes) || changes.length > 200) return refuse('This update could not be read.');
        for (const c of changes) if (!uuid.test(c.id) || !kinds.includes(c.kind) || !/^\d{4}-\d{2}-\d{2}$/.test(c.day) || !c.changedAt || !(c.deleted || c.data)) return refuse('This entry could not be saved.');
        for (const c of changes) {
            const id = c.id.toLowerCase(), old = log.entries.get(id), changedAt = c.changedAt < now ? c.changedAt : now;
            log.revision++;
            if (!old || (!old.deleted && changedAt >= old.changedAt)) log.entries.set(id, { id, kind: c.kind, day: c.day, data: c.deleted ? {} : c.data, deleted: !!c.deleted, changedAt, revision: log.revision });
            else old.revision = log.revision; // The device that lost hears what is kept.
        }
        if (new_goals) { log.goals = new_goals; log.goalsRevision = ++log.revision; }
        const rows = [...log.entries.values()].filter(e => e.revision > since).sort((a, b) => a.revision - b.revision).slice(0, 500), more = rows.length === 500;
        return ok({ revision: more ? rows.at(-1).revision : log.revision, more, entries: rows.map(({ revision, ...entry }) => entry), ...(log.goalsRevision > since ? { goals: log.goals } : {}) });
    };
    const listed = account => changes.filter(c => c.area === 'home' || c.account === account).map(({ id, area, summary, at, undone, account: by }) => ({ id, area, summary, at, undone, mine: by === account })).reverse();
    /** What the signed-in person may call, by name. */
    const person = {
        sync_health_log: sync,
        read_claude_access: account => ok(accessOf(account)),
        set_claude_access: (account, { health, movement }) => { access.set(account, { health: !!health, movement: !!(health && movement) }); if (!(health && movement)) moved.delete(account); return ok(accessOf(account)); },
        save_movement: (account, { days }) => { if (!accessOf(account).movement) return refuse('Sharing steps and workouts is off.'); const map = moved.get(account) ?? new Map(); for (const d of days) map.set(d.day, { steps: null, workouts: [], ...d }); moved.set(account, map); return ok(true); },
        list_claude_changes: account => ok(listed(account)),
    };
    /** What only the server may call for Claude. */
    const server = {
        claude_read_health: ({ account, from_day, to_day, entry_id }) => {
            const may = accessOf(account), log = logOf(account); if (!may.health) return ok({ allowed: false });
            const within = day => day >= from_day && day <= to_day;
            return ok(structuredClone({ allowed: true, goals: log.goals?.values ?? {}, movementShared: may.movement, movement: may.movement && !entry_id ? [...(moved.get(account)?.values() ?? [])].filter(d => within(d.day)) : [],
                entries: [...log.entries.values()].filter(e => !e.deleted && (entry_id ? e.id === entry_id : within(e.day))).map(({ id, kind, day, data }) => ({ id, kind, day, data })) }));
        },
        claude_write_health: ({ account, operation, summary, changes: edits, goal_changes }) => {
            if (!accessOf(account).health) return ok({ allowed: false });
            const log = logOf(account), known = changes.find(c => c.account === account && c.operation === operation);
            if (known) return ok({ allowed: true, changeId: known.id, duplicate: true });
            if (edits.some(e => log.entries.get(e.id)?.deleted)) return refuse('This entry was removed.', '40001');
            const before = structuredClone(edits.map(e => ({ id: e.id, before: log.entries.get(e.id) ?? null }))), at = new Date().toISOString(), old = log.goals?.values ?? {};
            const values = goal_changes && Object.fromEntries(Object.entries({ ...old, ...goal_changes }).filter(([, v]) => v !== null));
            const saved = sync(account, { changes: edits.map(e => ({ ...e, changedAt: at })), new_goals: values && { changedAt: at, values } }); if (saved.error) return saved;
            const change = { id: crypto.randomUUID(), account, operation, area: 'health', summary, at, undone: false, undo: { entries: before.map(b => ({ ...b, revision: log.entries.get(b.id).revision })), goals: values && { before: old, after: values } } };
            changes.push(change); return ok({ allowed: true, changeId: change.id, duplicate: false });
        },
        claude_record_change: ({ account, operation, summary, undo }) => {
            if (changes.some(c => c.account === account && c.operation === operation)) return ok(null);
            const change = { id: crypto.randomUUID(), account, operation, area: 'home', summary, at: new Date().toISOString(), undone: false, undo: structuredClone(undo) };
            changes.push(change); return ok(change.id);
        },
        claude_changes_for: ({ account }) => ok(listed(account)),
        claude_find_change: ({ account, change_id }) => { const c = changes.find(c => c.id === change_id && (c.area === 'home' || c.account === account)); return ok(c ? { area: c.area, summary: c.summary, undone: c.undone, undo: c.area === 'home' ? structuredClone(c.undo) : null } : null); },
        claude_mark_undone: ({ change_id }) => { const c = changes.find(c => c.id === change_id && c.area === 'home'); if (c) c.undone = true; return ok(null); },
        claude_undo_health: ({ account, change_id }) => {
            const c = changes.find(c => c.id === change_id && c.account === account && c.area === 'health'), log = logOf(account);
            if (!c) return refuse('This change can no longer be undone.', '40001'); if (c.undone) return ok(null);
            if (c.undo.entries.some(e => log.entries.get(e.id).revision !== e.revision) || (c.undo.goals && JSON.stringify(log.goals.values) !== JSON.stringify(c.undo.goals.after))) return refuse('This was changed again since.', '40001');
            const at = new Date().toISOString();
            sync(account, { changes: c.undo.entries.map(e => { const now = log.entries.get(e.id); return e.before ? { ...e.before, id: now.deleted ? crypto.randomUUID() : e.id, deleted: false, changedAt: at } : { ...now, deleted: true, changedAt: at }; }), new_goals: c.undo.goals && { changedAt: at, values: c.undo.goals.before } });
            c.undone = true; return ok(null);
        },
    };
    return { person, server };
}

const row = (fdcId, description, kcal, protein, carbs, fat, measures = [], extra = {}) => ({
    fdcId, description, dataType: 'SR Legacy',
    foodNutrients: [[1008, 'KCAL', kcal], [1003, 'G', protein], [1005, 'G', carbs], [1004, 'G', fat], [1079, 'G', 2], [1093, 'MG', 40]].map(([nutrientId, unitName, value]) => ({ nutrientId, unitName, value })),
    foodMeasures: measures.map(([disseminationText, gramWeight]) => ({ disseminationText, gramWeight })), ...extra,
});
const foods = [
    row(1, 'Rice, white, raw', 365, 7, 80, 1, [['1 cup', 185]]), row(2, 'Lemons, raw', 29, 1, 9, 0, [['1 fruit', 84]]),
    row(3, 'Eggs, whole, raw', 143, 13, 1, 10, [['1 large', 50]]), row(4, 'Oats, raw', 380, 13, 68, 7, [['1 cup', 81]]),
    row(5, 'Rice, white, cooked', 130, 2.7, 28, 0.3, [['1 cup', 158]]), row(6, 'Broccoli, cooked, boiled', 35, 2.4, 7.2, 0.4, [['1 cup', 156]]),
    row(7, 'Eggs, whole, cooked, hard-boiled', 155, 12.6, 1.1, 10.6, [['1 large', 50]]), row(8, 'Chicken, drumstick, with skin, roasted', 191, 23.4, 0, 10.2, [['1 drumstick', 96]]),
    row(900, 'SAMPLE OAT BAR', 400, 10, 60, 12, [], { dataType: 'Branded', brandOwner: 'SAMPLE FOODS', gtinUpc: '012345678905', servingSize: 40, servingSizeUnit: 'g', householdServingFullText: '1 BAR' }),
];
/** Answers food lookups on this computer, so the preview never reaches the real services. */
/** Stands in for Claude in the preview: the same made-up pizza and salad for any description, and no food for "nothing". */
async function describedSample(text) {
    await new Promise(resolve => setTimeout(resolve, 1500));
    const page = { type: 'web_search_result', title: '[Sample] Pesto pizza nutrition', url: 'https://example.com/pesto-pizza' };
    const rest = { fiber: 2, sugar: 3, saturatedFat: 5, sodium: 560 };
    const foods = /nothing/i.test(text) ? [] : [
        { name: 'Pesto pizza', brand: 'Trader Joe’s', portion: '1/3 pizza (140 g)', count: 2, calories: 330, protein: 13, carbs: 37, fat: 14, ...rest, sourceUrl: page.url },
        { name: 'Side salad with oil', brand: null, portion: '1 bowl', count: 1, calories: 120, protein: 2, carbs: 7, fat: 10, ...rest, sourceUrl: null },
    ];
    return Response.json({ stop_reason: 'end_turn', content: [{ type: 'web_search_tool_result', content: [page] }, { type: 'text', text: JSON.stringify({ foods }) }] });
}
/** Made-up recipe pages and one video, so finding and importing recipes works without the internet. */
const samplePages = [
    { url: 'https://www.example.com/lemon-chicken-orzo', title: 'Lemon chicken with orzo', why: 'High in protein, and one pan.', calories: 610, protein: 46, minutes: 40, ingredients: ['500 g chicken thighs', '250 g orzo', '1 lemon', '2 tbsp olive oil', '500 ml chicken stock', '100 g spinach'], steps: ['Brown the chicken in the oil.', 'Stir in the orzo and stock, then simmer for 12 minutes.', 'Add the spinach and lemon juice.'] },
    { url: 'https://example.org/black-bean-tacos', title: 'Smoky black bean tacos', why: 'Quick, with plenty of fiber.', calories: 540, protein: 21, minutes: 25, ingredients: ['2 cans black beans', '8 corn tortillas', '1 avocado', '1 tsp smoked paprika'], steps: ['Warm the beans with the paprika.', 'Fill the tortillas and top with avocado.'] },
    { url: 'https://www.youtube.com/watch?v=sample00001', title: 'Weeknight salmon rice bowls', why: 'Like your rice bowls, with fish.', calories: null, protein: null, minutes: 30 },
];
const VIDEO = 'Weeknight salmon rice bowls. You need 2 salmon fillets, 200 g rice, 1 cucumber, 2 tbsp soy sauce and some sesame seeds. Cook the rice. Roast the salmon for 12 minutes, slice the cucumber, then build the bowls.';
async function claudeSample(request) {
    if (request.system.startsWith('You find recipes')) {
        await new Promise(resolve => setTimeout(resolve, 1500));
        const ideas = samplePages.map(({ title, url, why, calories, protein, minutes }) => ({ title, url, why, calories, protein, minutes }));
        return Response.json({ stop_reason: 'end_turn', content: [{ type: 'web_search_tool_result', content: samplePages.map(({ url, title }) => ({ type: 'web_search_result', url, title })) }, { type: 'text', text: JSON.stringify({ ideas }) }] });
    }
    if (request.system.startsWith('You pick new recipes')) {
        await new Promise(resolve => setTimeout(resolve, 3000));
        const { meals } = JSON.parse(request.messages[0].content);
        const ideas = samplePages.map(({ title, url, why, calories, protein }, index) => ({ meal: meals[index % meals.length].meal, title, url, why, calories, protein }));
        return Response.json({ stop_reason: 'end_turn', content: [{ type: 'web_search_tool_result', content: samplePages.map(({ url, title }) => ({ type: 'web_search_result', url, title })) }, { type: 'text', text: JSON.stringify({ ideas }) }] });
    }
    if (request.system.startsWith('You turn the description')) return Response.json({ stop_reason: 'end_turn', content: [{ type: 'text', text: JSON.stringify({ title: 'Weeknight salmon rice bowls', servings: 2, prepMinutes: 10, cookMinutes: 20, ingredients: ['2 salmon fillets', '200 g rice', '1 cucumber', '2 tbsp soy sauce', 'sesame seeds'], steps: ['Cook the rice.', 'Roast the salmon for 12 minutes.', 'Slice the cucumber and build the bowls.'], missing: ['No amount for the sesame seeds'] }) }] });
    return describedSample(request.messages[0].content);
}
function samplePage(url) {
    if (url.hostname === 'cloudflare-dns.com') return Response.json({ Answer: [{ type: 1, data: '93.184.215.14' }] });
    if (url.pathname === '/oembed') return Response.json({ title: 'Weeknight salmon rice bowls', author_name: 'Sample Kitchen' });
    const page = samplePages.find(page => page.url === url.href);
    if (!page) return null;
    if (!page.ingredients) return new Response(`<script>{"shortDescription":${JSON.stringify(VIDEO)}}</script>`, { headers: { 'content-type': 'text/html' } });
    const recipe = { '@context': 'https://schema.org', '@type': 'Recipe', name: page.title, recipeYield: '4', totalTime: `PT${page.minutes}M`, recipeIngredient: page.ingredients, recipeInstructions: page.steps, nutrition: { '@type': 'NutritionInformation', calories: page.calories + ' kcal', proteinContent: page.protein + ' g' } };
    return new Response(`<html><head><title>${page.title}</title><script type="application/ld+json">${JSON.stringify(recipe)}</script></head></html>`, { headers: { 'content-type': 'text/html' } });
}
export function sampleFoodServices(real = globalThis.fetch) {
    return async (input, init = {}) => {
        const url = new URL(input instanceof Request ? input.url : String(input));
        if (url.hostname === 'world.openfoodfacts.org') return new Response('{"status":0}', { status: 404 });
        if (url.hostname === 'api.anthropic.com') return claudeSample(JSON.parse(init.body));
        const page = samplePage(url); if (page) return page;
        if (url.hostname !== 'api.nal.usda.gov') return real(input, init);
        const body = JSON.parse(init.body);
        if (url.pathname.endsWith('/foods')) return Response.json(foods.filter(f => body.fdcIds.includes(f.fdcId)));
        const words = body.query.toLowerCase().split(/\s+/);
        return Response.json({ foods: foods.filter(f => body.dataType.includes(f.dataType) && words.every(w => (f.description + ' ' + (f.gtinUpc ?? '')).toLowerCase().includes(w))) });
    };
}
