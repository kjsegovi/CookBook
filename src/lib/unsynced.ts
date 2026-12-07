// Changes made on this device that the server hasn't confirmed yet: the offline
// outbox and the photos waiting to upload. Both are saved per server and
// account, so they only ever sync for the account that made them.
type StorageLike = Pick<Storage, 'getItem' | 'setItem' | 'removeItem'>;
export const outboxKey = (host: string, account: string) => 'cookbook-outbox-v1:' + host + ':' + account;
export const uploadsKey = (host: string, account: string) => 'cookbook-photo-uploads-v1:' + host + ':' + account;
export function pendingUploadIds(storage: StorageLike | undefined, host: string, account: string): string[] {
    try {
        const ids = JSON.parse(storage?.getItem(uploadsKey(host, account)) ?? '[]');
        return Array.isArray(ids) ? ids.filter((id): id is string => typeof id === 'string') : [];
    } catch { return []; }
}
export function unsyncedCount(storage: StorageLike | undefined, host: string, account: string) {
    if (!account) return 0;
    try { const queue = JSON.parse(storage?.getItem(outboxKey(host, account)) ?? 'null')?.queue; return Array.isArray(queue) ? queue.length : 0; } catch { return 0; }
}
// Only for a sign-out the person chose, after the app warns them. An automatic
// sign-out (a session that can't be renewed) keeps everything, so it syncs when
// the same account signs back in. Returns the photo ids whose saved bytes can go too.
export function discardUnsynced(storage: StorageLike | undefined, host: string, account: string): string[] {
    if (!account) return [];
    const photos = pendingUploadIds(storage, host, account);
    try { storage?.removeItem(outboxKey(host, account)); } catch { /* Optional. */ }
    try { storage?.removeItem(uploadsKey(host, account)); } catch { /* Optional. */ }
    return photos;
}
