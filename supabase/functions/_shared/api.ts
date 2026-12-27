import type { SupabaseClient } from '@supabase/supabase-js';
import { clean, DomainError, parseIngredient } from './domain.ts';
import { body, failure, json } from './http.ts';
import { householdStore } from './store.ts';
import { readBackup } from './backup.ts';
import { handleMcp } from './mcp.ts';
import { claudeAccess, isConnectedApp } from './claude.ts';
import { challenge, protectedResource } from './oauth.ts';
import { photoKey, rehostImage, signedPhotos, uploadPhotos } from './photos.ts';
export { photoExtension } from './photos.ts';
import { beginRemindersSync, finishRemindersSync, remindersSyncStatus } from './reminders-api.ts';

// Loaded on demand so other requests don't pay for feed parsing at cold start.
const recommendations = () => import('./recommendations.ts');
const foods = () => import('./foods.ts');
// Constant-time comparison for the optional scheduled-refresh secret.
function sameSecret(given: string | null, expected: string) {
    if (!given || given.length !== expected.length) return false;
    let difference = 0;
    for (let i = 0; i < expected.length; i++) difference |= given.charCodeAt(i) ^ expected.charCodeAt(i);
    return difference === 0;
}
export type HandlerOptions = {
    /** YouTube Data API v3 key for recommendation searches (optional). */
    youtubeKey?: string;
    /** Lets a daily schedule refresh recommendations without a login (optional, 32+ characters). */
    cronSecret?: string;
    /** USDA FoodData Central key for food search (free; without it USDA allows only a few lookups an hour). */
    usdaKey?: string;
    /** Anthropic API key, billed by use, for working out food someone describes (optional). */
    claudeKey?: string;
    /** How Open Food Facts can reach the operator, sent with lookups (optional). */
    foodContact?: string;
};

export function createHandler(admin: SupabaseClient, allowedOrigins: string[], remindersSecret?: string, options: HandlerOptions = {}) {
    const cronSecret = options.cronSecret && options.cronSecret.length >= 32 ? options.cronSecret : '';
    // The personal cookbook's identity is immutable after migration. Cache only
    // that public identifier; user authentication is still verified per request.
    let identity: Promise<string> | undefined;
    const cookbookId = () => identity ??= (async () => {
        const { data, error } = await admin.from('cookbook_meta').select('household_id').single();
        if (error || !data) { identity = undefined; throw new DomainError('The shared cookbook is not ready. Please finish the database update.', 503); }
        return data.household_id as string;
    })();
    return async (request: Request): Promise<Response> => {
        const start = performance.now(), timings = new Map<string, number>();
        const timing = (name: string, duration: number) => timings.set(name, (timings.get(name) ?? 0) + duration);
        const origin = request.headers.get('origin');
        const cors = new Headers({ Vary: 'Origin', 'Access-Control-Allow-Methods': 'GET, POST, OPTIONS', 'Access-Control-Allow-Headers': 'authorization, apikey, content-type, x-household-id, x-client-info, x-region' });
        if (origin && !allowedOrigins.includes(origin)) return json({ error: 'This website is not allowed to access your kitchen.' }, 403);
        if (origin) cors.set('Access-Control-Allow-Origin', origin);
        const respond = (response: Response) => {
            for (const [key, value] of cors) response.headers.set(key, value);
            timing('total', performance.now() - start);
            response.headers.set('Server-Timing', [...timings].map(([name, duration]) => name + ';dur=' + duration.toFixed(1)).join(', '));
            response.headers.set('Access-Control-Expose-Headers', 'Server-Timing, x-sb-edge-region');
            if (response.status === 401) response.headers.set('WWW-Authenticate', challenge(request));
            return response;
        };
        if (request.method === 'OPTIONS') { cors.set('Access-Control-Max-Age', '3600'); return respond(new Response(null, { status: 204 })); }
        try {
            const url = new URL(request.url);
            const path = url.pathname.match(/^\/(?:functions\/v1\/)?cookbook(?:\/(.*))?$/)?.[1] ?? '';
            if (path === '.well-known/oauth-protected-resource' && request.method === 'GET') return respond(json(protectedResource(request)));
            if ((path === 'reminders/finish' || path === 'reminders/ack') && request.method === 'POST') {
                // Native Shortcuts gets only a signed, expiring grocery scope, never a user JWT.
                return respond(json(await finishRemindersSync(admin, await body(request), remindersSecret, path === 'reminders/ack')));
            }
            if (path === 'recommendations/refresh' && request.method === 'POST' && request.headers.has('x-cookbook-cron')) {
                // A scheduled refresh (pg_cron + pg_net) proves itself with a server-only secret.
                if (!cronSecret || !sameSecret(request.headers.get('x-cookbook-cron'), cronSecret)) throw new DomainError('This schedule is not allowed.', 403);
                const householdId = await cookbookId(), state = (await householdStore(admin, householdId, timing).snapshot()).state;
                const { refreshed, added } = await (await recommendations()).refreshRecommendations(admin, householdId, state, { youtubeKey: options.youtubeKey });
                return respond(json({ refreshed, added }));
            }
            const token = request.headers.get('authorization')?.match(/^Bearer (\S+)$/i)?.[1];
            if (!token) throw new DomainError('Sign in to open your kitchen.', 401);
            const authStart = performance.now();
            const { data: { user }, error: authError } = await admin.auth.getUser(token);
            timing('auth', performance.now() - authStart);
            if (authError || !user || !user.email_confirmed_at) throw new DomainError('Confirm your email and sign in to open your kitchen.', 401);
            const householdId = await cookbookId();
            const requestedHousehold = request.headers.get('x-household-id');
            if (requestedHousehold && requestedHousehold !== householdId) throw new DomainError('This connection refers to an old cookbook. Reconnect to open the shared cookbook.', 403);
            const store = householdStore(admin, householdId, timing);
            if (path === 'reminders/begin' && request.method === 'POST') return respond(json(await beginRemindersSync(request, admin, householdId, user.id, await body(request, 5000), allowedOrigins, remindersSecret)));
            if (path === 'reminders/status' && request.method === 'GET') return respond(json(await remindersSyncStatus(admin, householdId, user.id, url.searchParams.get('id') ?? '')));
            if (path === 'state' && request.method === 'GET') return respond(json(await store.snapshot()));
            if (path === 'command' && request.method === 'POST') {
                const input = await body(request);
                if (String(input.type).startsWith('reminders.')) throw new DomainError('Use the grocery sync connection for Reminders updates.', 403);
                if (String(input.type).startsWith('change.')) throw new DomainError('Undo this from the list of changes.', 403);
                return respond(json(await (input.response === 'delta' ? store.commandDelta : store.command)(input.type, input.payload, input.id, input.revision)));
            }
            if (path === 'import' && request.method === 'POST') {
                const input = await body(request, 10000), current = await store.snapshot();
                if (current.state.operations.includes(input.id)) return respond(json({ ...current, draftId: input.id }));
                const { importLink } = await import('./importer.ts');
                const draft = await importLink(input.url);
                const saved = await store.command('draft.save', { id: input.id, recipe: draft.recipe, text: draft.text, warnings: draft.warnings }, input.id);
                return respond(json({ ...saved, draftId: input.id }));
            }
            if (path === 'recommendations' && request.method === 'GET') return respond(json({ recommendations: await (await recommendations()).listRecommendations(admin, householdId) }));
            if (path === 'recommendations/dismiss' && request.method === 'POST') return respond(json(await (await recommendations()).dismissRecommendation(admin, householdId, await body(request, 2000))));
            if (path === 'recommendations/refresh' && request.method === 'POST') return respond(json(await (await recommendations()).refreshRecommendations(admin, householdId, (await store.snapshot()).state, { youtubeKey: options.youtubeKey })));
            // Food lookups for the health log. The log itself never passes through here:
            // each phone reads and writes its own through sync_health_log.
            if (path === 'foods/describe' && request.method === 'POST') {
                const { describeFood } = await import('./describe-food.ts');
                return respond(json(await describeFood((await body(request, 4000)).text, { key: options.claudeKey })));
            }
            if (path.startsWith('foods/')) {
                const { foodSources, estimateRecipe } = await foods(), sources = foodSources({ usdaKey: options.usdaKey, contact: options.foodContact });
                if (path === 'foods/search' && request.method === 'POST') return respond(json({ foods: await sources.search((await body(request, 2000)).query) }));
                if (path === 'foods/barcode' && request.method === 'POST') return respond(json({ food: await sources.byBarcode((await body(request, 2000)).code) }));
                if (path === 'foods/details' && request.method === 'POST') return respond(json({ food: (await sources.details([String((await body(request, 2000)).id ?? '')]))[0] ?? null }));
                if (path === 'foods/estimate' && request.method === 'POST') {
                    const { recipeId } = await body(request, 2000), recipe = (await store.snapshot()).state.recipes.find(r => r.id === recipeId);
                    if (!recipe) throw new DomainError('This recipe was removed. Refresh and choose another.', 404);
                    return respond(json({ updatedAt: recipe.updatedAt, lines: await estimateRecipe(recipe.ingredients, sources) }));
                }
            }
            if (path === 'export' && request.method === 'GET') return respond(json({ format: 'cookbook-household-v1', exportedAt: new Date().toISOString(), ...await store.snapshot() }));
            if (path === 'restore' && request.method === 'POST') {
                const state = readBackup(await body(request, 20000000)), current = await store.snapshot(); // up to 2,000 recipes
                if (Object.entries(current.state).some(([key,value]) => key !== 'operations' && Array.isArray(value) && value.length)) throw new DomainError('Restore into an empty kitchen so existing records are preserved.', 409);
                const saved = await store.replace(state, current.revision, current.state);
                if (!saved) throw new DomainError('Your kitchen changed. Refresh before restoring.', 409);
                return respond(json(saved));
            }
            if (path === 'photos/urls' && request.method === 'POST') return respond(json(await signedPhotos(admin, householdId, await body(request, 12000))));
            if (path === 'photos' && request.method === 'POST') return respond(json(await uploadPhotos(request, admin, householdId)));
            if (path === 'photos' && request.method === 'GET') {
                const key = photoKey(url.searchParams.get('reference'), householdId);
                const { data, error } = await admin.storage.from('cookbook-photos').createSignedUrl(key, 300);
                if (error || !data) throw new DomainError('Your photo could not be loaded.', 404);
                return respond(json({ url: data.signedUrl }));
            }
            if (path === 'claude/undo' && request.method === 'POST') {
                if (isConnectedApp(token)) throw new DomainError('Open HealthyTracking to do this.', 403);
                return respond(json(await claudeAccess(admin, user.id, store).undo(String((await body(request, 2000)).id ?? ''), false)));
            }
            if (path === 'planner/suggest' && request.method === 'POST') {
                // The app sends the goals it already has; they are used once and not kept.
                const input = await body(request, 20000), { suggestWeek } = await import('./planner.ts');
                return respond(json(suggestWeek((await store.snapshot()).state, input)));
            }
            // New recipes. Nothing here is saved: a pick is opened with import, looked over and then saved.
            if (path === 'planner/discover' && request.method === 'POST') {
                const { findRecipes } = await import('./new-recipes.ts');
                return respond(json(await findRecipes((await store.snapshot()).state, await body(request, 20000), { key: options.claudeKey })));
            }
            if (path === 'planner/new-recipes' && request.method === 'POST') {
                const { findWeek } = await import('./new-recipes.ts');
                return respond(json(await findWeek((await store.snapshot()).state, await body(request, 40000), { key: options.claudeKey })));
            }
            if (path === 'recipes/read' && request.method === 'POST') {
                const { readRecipe } = await import('./new-recipes.ts');
                return respond(json(await readRecipe((await body(request, 400000)).text, { key: options.claudeKey })));
            }
            if (path === 'recipes/parse' && request.method === 'POST') {
                const { lines } = await body(request, 300000);
                if (!Array.isArray(lines) || lines.length > 200) throw new DomainError('Enter up to 200 ingredients.');
                return respond(json({ ingredients: lines.map(line => clean(line, 1000)).filter(Boolean).map(parseIngredient) }));
            }
            if (path === 'mcp' && request.method === 'POST') {
                return respond(await handleMcp(request, store, {
                    rehost: link => rehostImage(admin, householdId, link),
                    addRecommendations: async (picks, state) => (await recommendations()).addRecommendations(admin, householdId, state, picks),
                }, { claude: claudeAccess(admin, user.id, store), foods: async () => (await foods()).foodSources({ usdaKey: options.usdaKey, contact: options.foodContact }) }));
            }
            if (path === 'mcp') return respond(new Response(null, { status: 405, headers: { Allow: 'POST' } }));
            throw new DomainError('This action is not available.', 404);
        } catch (e) { return respond(failure(e)); }
    };
}
