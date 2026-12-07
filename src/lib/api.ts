import { requireClient, supabaseUrl, publishableKey } from './supabase';
import type { Delta, Snapshot } from '../../supabase/functions/_shared/state-patch.ts';
import { SnapshotStore } from './snapshot-store';
import { SnapshotCache } from './snapshot-cache';
import { PhotoResolver, type PhotoVariant } from './photo-resolver';
import { openIdbStorage, requestPersistence } from './idb-storage';
import { cachedPhoto, clearPhotoCache, forgetUpload, queuedUpload, queueUpload, storeLocalPhoto } from './photo-cache';
import { SyncEngine } from './sync-engine';
import { isAuthRetryableFetchError, type SupabaseClient } from '@supabase/supabase-js';
import { ApiError, TIMEOUT_MESSAGE, isConnectionFailure, timeoutFor, withLimits, withSignIn } from './server-call';
import { discardUnsynced, outboxKey as outboxFor, pendingUploadIds, unsyncedCount, uploadsKey as uploadsFor } from './unsynced';
export type { Snapshot } from '../../supabase/functions/_shared/state-patch.ts';
export { ApiError };
let householdId = '', userId = '', snapshots: SnapshotStore | undefined;
const photoResolver = new PhotoResolver(async (references, variant) => (await request<{ urls: Record<string, { url: string; fallback?: string }> }>('photos/urls', {
    method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ references, variant }), signal: AbortSignal.timeout(15000),
})).urls);
export const selectHousehold = (id: string) => { if (id !== householdId) { householdId = id; photoResolver.clear(); } };
type StorageLike = Pick<Storage, 'getItem' | 'setItem' | 'removeItem'>;
let storageReady: Promise<StorageLike | undefined> | undefined;
// IndexedDB keeps large cookbooks offline; localStorage is the fallback.
const savedStorage = () => storageReady ??= openIdbStorage().catch(() => { try { return window.localStorage; } catch { return undefined; } });
let changesAvailable = true;
// Fetch only what changed since the saved revision. Falls back to full reads
// until the database has the change feed (deploy order: migration first).
async function readCookbook(revision: number | null, account: string) {
    if (revision === null || !changesAvailable) return databaseCall<any>('read_cookbook', { known_revision: revision }, account);
    try { return await databaseCall<any>('read_cookbook_changes', { since: revision }, account); }
    catch (error) {
        if (error instanceof ApiError && (error.status === 404 || error.status === 400)) { changesAvailable = false; return databaseCall<any>('read_cookbook', { known_revision: revision }, account); }
        throw error;
    }
}
let currentStorage: StorageLike | undefined;
const serverHost = () => new URL(supabaseUrl!).host;
const outboxKey = (account: string) => outboxFor(serverHost(), account);
export async function selectSession(id: string) {
    if (id === userId) return;
    // Any sign-out keeps this account's unsynced changes and queued photos on
    // this device, so they sync when the same account signs back in. Only the
    // Sign out button discards them, after a warning (see signOut below).
    snapshots?.close(); snapshots = undefined; userId = id; selectHousehold(''); photoResolver.clear();
    if (!id) { void clearPhotoCache(); return; }
    const storage = currentStorage = await savedStorage();
    if (userId !== id) return;
    // Move a cookbook saved by an older version into the larger store once.
    const key = new URL(supabaseUrl!).host + ':' + id;
    try { const legacy = window.localStorage.getItem('cookbook-snapshot-v2:' + key); if (legacy && storage !== window.localStorage && !storage?.getItem('cookbook-snapshot-v2:' + key)) { storage?.setItem('cookbook-snapshot-v2:' + key, legacy); window.localStorage.removeItem('cookbook-snapshot-v2:' + key); } } catch { /* Optional. */ }
    const cache = new SnapshotCache(key, storage);
    snapshots = new SnapshotStore(revision => readCookbook(revision, id), cache);
    const cached = snapshots.peek(); if (cached) selectHousehold(cached.householdId);
    requestPersistence();
}
export const cachedSnapshot = () => snapshots?.peek() ?? null;
// The offline outbox for the signed-in account. Confirmed saves also refresh
// the saved snapshot, so the cookbook reopens with them offline.
export function createSyncEngine(initial: Snapshot, household = householdId) {
    const account = userId;
    return new SyncEngine(initial, {
        save: async (type, payload, id, revision) => { await uploadPendingPhotos(); return saveCommand(type, payload, id, revision, household); },
        read: () => getSnapshot(household),
        storage: currentStorage, key: outboxKey(account),
        online: () => typeof navigator === 'undefined' || navigator.onLine !== false,
    });
}
export const unsyncedChanges = () => unsyncedCount(currentStorage, serverHost(), userId);
// The person chose to sign out, after the app warned about unsynced changes:
// only now are this account's unsynced changes and queued photos discarded.
export async function signOut() {
    const account = userId, storage = currentStorage;
    const { error } = await requireClient().auth.signOut();
    if (error) throw error;
    for (const id of discardUnsynced(storage, serverHost(), account)) await forgetUpload(id);
}
// Renews the access token after the server answered 401. Returns null when the
// session can't be renewed; throws when the auth server couldn't be reached.
async function renewedToken(client: SupabaseClient, account: string) {
    const { data, error } = await client.auth.refreshSession();
    if (account !== userId) throw new ApiError('The cookbook session changed. Please try again.', 401);
    if (data.session) { if (data.session.user.id === account) return data.session.access_token; throw new ApiError('The cookbook session changed. Please try again.', 401); }
    if (error && isAuthRetryableFetchError(error)) throw new ApiError(TIMEOUT_MESSAGE, 0);
    return null;
}
// Signs out on this device only; unsynced changes stay for this account.
const expireSession = async (client: SupabaseClient, account: string) => { if (account === userId) await client.auth.signOut({ scope: 'local' }); };
const readOnlyCalls = new Set(['read_cookbook', 'read_cookbook_changes']);
async function databaseCall<T>(name: string, input: Record<string, unknown>, account = userId): Promise<T> {
    if (!account || account !== userId) throw new ApiError('Sign in to open your cookbook.', 401);
    const client = requireClient();
    const call = () => withLimits(async signal => {
        const result = await client.rpc(name, input).abortSignal(signal);
        // The client reports a dropped connection or timeout as status 0.
        if (result.status === 0 && result.error) throw /^(TimeoutError|AbortError)/.test(result.error.message) ? Object.assign(new Error(result.error.message), { name: 'TimeoutError' }) : new TypeError(result.error.message);
        return result;
    }, { timeout: 20000, retry: readOnlyCalls.has(name) });
    const denied = (r: { status: number; error: { code?: string } | null }) => r.status === 401 || r.error?.code === '42501';
    let result = await call();
    if (account !== userId) throw new ApiError('The cookbook session changed. Please try again.', 401);
    // An expired access token: renew it and try once more before signing out.
    if (denied(result)) {
        if (await renewedToken(client, account)) result = await call();
        if (account !== userId) throw new ApiError('The cookbook session changed. Please try again.', 401);
        if (denied(result)) await expireSession(client, account);
    }
    const { data, error, status } = result;
    if (error || data === null) {
        const code = error?.code;
        throw new ApiError(error?.message ?? 'Your cookbook could not be loaded. Please try again.', code === '40001' ? 409 : code === 'P0002' ? 404 : code === '42501' ? 403 : status || 503);
    }
    return data as T;
}
export async function request<T>(path: string, options: RequestInit = {}, household = householdId): Promise<T> {
    const client = requireClient(), account = userId;
    const { data, error } = await client.auth.getSession();
    if (error || !data.session || data.session.user.id !== account || account !== userId) throw new ApiError('Please sign in to open your cookbook.', 401);
    if (!household || household !== householdId) throw new ApiError('Reload to open the shared cookbook.', 403);
    const method = (options.method ?? 'GET').toUpperCase();
    const send = (token: string) => withLimits(async signal => {
        const headers = new Headers(options.headers);
        headers.set('Authorization', 'Bearer ' + token);
        headers.set('apikey', publishableKey!);
        headers.set('x-household-id', household);
        const region = import.meta.env.VITE_SUPABASE_FUNCTION_REGION?.trim();
        if (region) headers.set('x-region', region);
        const response = await fetch(supabaseUrl + '/functions/v1/cookbook/' + path, { ...options, headers, cache: 'no-store', signal });
        const result = await response.json().catch(() => null);
        // A busy gateway on a read is worth one more try (see withLimits).
        if (method === 'GET' && [502, 503, 504].includes(response.status)) throw new ApiError(result?.error ?? 'CookBook is busy right now. Please try again.', response.status);
        return { status: response.status, ok: response.ok, result };
    }, { timeout: timeoutFor(path, method), signal: options.signal, retry: method === 'GET' });
    // An expired access token is renewed and the call tried once more; only a
    // session that can't be renewed signs out, and unsynced changes are kept.
    const response = await withSignIn(send, { token: data.session.access_token, refresh: () => renewedToken(client, account), signOut: () => expireSession(client, account) });
    const result = response.result;
    if (account !== userId) throw new ApiError('The cookbook session changed. Please try again.', 401);
    if (!response.ok) throw new ApiError(result?.error ?? 'Your changes could not be confirmed. Please try again.', response.status);
    if (result === null) throw new ApiError('The cookbook response could not be read. Please try again.', 502);
    return result;
}
export async function getSnapshot(household?: string): Promise<Snapshot> {
    const store = snapshots;
    if (!store) throw new ApiError('Please sign in to open your cookbook.', 401);
    if (household && household !== householdId) throw new ApiError('Reload to open the shared cookbook.', 403);
    const data = await store.read();
    if (store !== snapshots) throw new ApiError('The cookbook session changed. Please try again.', 401);
    selectHousehold(data.householdId);
    return data;
}
export async function saveCommand(type: string, payload: any, id: string, revision: number, household = householdId): Promise<Snapshot> {
    const store = snapshots;
    if (!store || household !== householdId) throw new ApiError('Reload to open the shared cookbook.', 403);
    let result: Snapshot | Delta;
    if (type === 'shopping.toggle' || type === 'recipe.favorite') result = await databaseCall('set_cookbook_flag', {
        command_type: type, record_id: payload.id, checked: type === 'shopping.toggle' ? payload.checked : payload.favorite,
        operation_id: id, expected_revision: revision, expected_updated_at: payload.expectedUpdatedAt ?? null,
    });
    else result = await request<Snapshot | Delta>('command', {
        method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ type, payload, id, revision, response: 'delta' }), signal: AbortSignal.timeout(20000),
    }, household);
    return store.saved(result);
}
export async function importRecipe(url: string, id: string, revision: number, household = householdId) {
    const store = snapshots;
    const result = await request<Snapshot & { draftId: string }>('import', {
        method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ url, id, revision }),
    }, household);
    if (!store || store !== snapshots) throw new ApiError('The cookbook session changed. Please try again.', 401);
    return { ...store.accept(result), draftId: result.draftId };
}
const uploadsKey = (account: string) => uploadsFor(serverHost(), account);
const pendingUploads = (): string[] => pendingUploadIds(currentStorage, serverHost(), userId);
const setPendingUploads = (ids: string[]) => { try { if (ids.length) currentStorage?.setItem(uploadsKey(userId), JSON.stringify(ids)); else currentStorage?.removeItem(uploadsKey(userId)); } catch { /* Optional. */ } };
const sendPhoto = (id: string, photo: Blob, thumbnail?: Blob) => {
    let body: BodyInit, headers: HeadersInit | undefined;
    if (thumbnail) { const form = new FormData(); form.set('photo', photo, 'recipe.webp'); form.set('thumbnail', thumbnail, 'recipe.thumb.webp'); body = form; }
    else { body = photo; headers = { 'Content-Type': photo.type }; }
    return request<{ url: string }>('photos?id=' + id, { method: 'POST', headers, body });
};
// Photos added offline upload before the changes that use them.
export async function uploadPendingPhotos() {
    for (const id of pendingUploads()) {
        const queued = await queuedUpload(id);
        if (queued) await sendPhoto(id, queued.photo, queued.thumbnail);
        await forgetUpload(id);
        setPendingUploads(pendingUploads().filter(x => x !== id));
    }
}
// The photo's address is chosen here, so a recipe can use it right away, even
// offline; the bytes upload now or with the next sync.
export async function uploadPhoto(file: File) {
    const { preparePhoto } = await import('./prepare-photo');
    const body = await preparePhoto(file);
    const photo = body instanceof File ? body : body.get('photo') as Blob, thumbnail = body instanceof File ? undefined : body.get('thumbnail') as Blob;
    const id = crypto.randomUUID(), extension = photo.type === 'image/png' ? 'png' : photo.type === 'image/jpeg' ? 'jpg' : 'webp';
    const reference = 'photo:' + householdId + '/' + id + '.' + extension;
    await Promise.all([storeLocalPhoto(reference, 'full', photo), storeLocalPhoto(reference, 'thumbnail', thumbnail ?? photo)]);
    if (navigator.onLine) {
        try { return await sendPhoto(id, photo, thumbnail); }
        catch (error) { if (error instanceof ApiError && !isConnectionFailure(error)) throw error; /* No connection or no answer: keep it for later. */ }
    }
    await queueUpload(id, photo, thumbnail);
    setPendingUploads([...pendingUploads(), id]);
    return { url: reference };
}
// Private photos are kept on the device so recipes show their pictures offline.
export const photoSource = (reference: string, variant: PhotoVariant = 'thumbnail') => cachedPhoto(reference, variant, () => photoResolver.resolve(reference, variant));
export async function downloadBackup() {
    const data = await request<unknown>('export');
    const blob = new Blob([JSON.stringify(data, null, 2)], { type: 'application/json' });
    const url = URL.createObjectURL(blob);
    const link = document.createElement('a'); link.href = url; link.download = 'cookbook-household.json'; link.click();
    setTimeout(() => URL.revokeObjectURL(url), 1000);
}
