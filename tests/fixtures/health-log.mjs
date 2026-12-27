// In-memory stand-ins for the preview: the private log's database function, and
// made-up foods in the shape USDA and Open Food Facts answer with.
const kinds = ['food', 'drink', 'weight', 'exercise'];
export function healthLogs() {
    const accounts = new Map(), refuse = message => ({ data: null, error: { code: '22023', message, status: 400 } });
    return (account, { changes = [], new_goals = null, since = 0 } = {}) => {
        const now = new Date().toISOString(), log = accounts.get(account) ?? { revision: 0, entries: new Map(), goals: null, goalsRevision: 0 };
        accounts.set(account, log);
        if (!Array.isArray(changes) || changes.length > 200) return refuse('This update could not be read.');
        for (const c of changes) if (!/^[0-9a-f-]{36}$/i.test(c.id) || !kinds.includes(c.kind) || !/^\d{4}-\d{2}-\d{2}$/.test(c.day) || !c.changedAt || !(c.deleted || c.data)) return refuse('This entry could not be saved.');
        for (const c of changes) {
            const id = c.id.toLowerCase(), old = log.entries.get(id), changedAt = c.changedAt < now ? c.changedAt : now;
            log.revision++;
            if (!old || (!old.deleted && changedAt >= old.changedAt)) log.entries.set(id, { id, kind: c.kind, day: c.day, data: c.deleted ? {} : c.data, deleted: !!c.deleted, changedAt, revision: log.revision });
            else old.revision = log.revision; // The device that lost hears what is kept.
        }
        if (new_goals) { log.goals = new_goals; log.goalsRevision = ++log.revision; }
        const rows = [...log.entries.values()].filter(e => e.revision > since).sort((a, b) => a.revision - b.revision).slice(0, 500), more = rows.length === 500;
        return { data: { revision: more ? rows.at(-1).revision : log.revision, more, entries: rows.map(({ revision, ...entry }) => entry), ...(log.goalsRevision > since ? { goals: log.goals } : {}) }, error: null };
    };
}

const row = (fdcId, description, kcal, protein, carbs, fat, measures = [], extra = {}) => ({
    fdcId, description, dataType: 'SR Legacy',
    foodNutrients: [[1008, 'KCAL', kcal], [1003, 'G', protein], [1005, 'G', carbs], [1004, 'G', fat], [1079, 'G', 2], [1093, 'MG', 40]].map(([nutrientId, unitName, value]) => ({ nutrientId, unitName, value })),
    foodMeasures: measures.map(([disseminationText, gramWeight]) => ({ disseminationText, gramWeight })), ...extra,
});
const foods = [
    row(1, 'Rice, white, raw', 365, 7, 80, 1, [['1 cup', 185]]), row(2, 'Lemons, raw', 29, 1, 9, 0, [['1 fruit', 84]]),
    row(3, 'Eggs, whole, raw', 143, 13, 1, 10, [['1 large', 50]]), row(4, 'Oats, raw', 380, 13, 68, 7, [['1 cup', 81]]),
    row(900, 'SAMPLE OAT BAR', 400, 10, 60, 12, [], { dataType: 'Branded', brandOwner: 'SAMPLE FOODS', gtinUpc: '012345678905', servingSize: 40, servingSizeUnit: 'g', householdServingFullText: '1 BAR' }),
];
/** Answers food lookups on this computer, so the preview never reaches the real services. */
export function sampleFoodServices(real = globalThis.fetch) {
    return async (input, init = {}) => {
        const url = new URL(input instanceof Request ? input.url : String(input));
        if (url.hostname === 'world.openfoodfacts.org') return new Response('{"status":0}', { status: 404 });
        if (url.hostname !== 'api.nal.usda.gov') return real(input, init);
        const body = JSON.parse(init.body);
        if (url.pathname.endsWith('/foods')) return Response.json(foods.filter(f => body.fdcIds.includes(f.fdcId)));
        const words = body.query.toLowerCase().split(/\s+/);
        return Response.json({ foods: foods.filter(f => body.dataType.includes(f.dataType) && words.every(w => (f.description + ' ' + (f.gtinUpc ?? '')).toLowerCase().includes(w))) });
    };
}
