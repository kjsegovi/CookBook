import type { SupabaseClient } from '@supabase/supabase-js';
import { changedRecords } from './changes.ts';
import { DomainError, type State } from './domain.ts';
import type { householdStore } from './store.ts';

// One person's private log as Claude may use it, and the list of what Claude
// changed. The database decides every time whether that person allowed it.
export type LogRow = { id: string; kind: 'food' | 'drink' | 'weight' | 'exercise'; day: string; data: any };
/** As the iPhone copied it. Copies from before December 27, 2026 have only a name, minutes and calories. */
export type Workout = { name: string; minutes: number; calories?: number; start?: string; elapsedMinutes?: number; distanceMeters?: number; averageHeartRate?: number; maxHeartRate?: number; splitUnit?: 'mile' | 'kilometer'; splits?: { seconds: number; averageHeartRate?: number; meters?: number }[] };
export type Movement = { day: string; steps: number | null; workouts: Workout[] };
export type HealthLog = { goals: Record<string, number>; movementShared: boolean; entries: LogRow[]; movement: Movement[] };
export type Change = { id: string; area: 'home' | 'health'; summary: string; at: string; undone: boolean; mine: boolean };
export type LogChange = { id: string; kind: LogRow['kind']; day: string; data?: unknown; deleted?: true };

export const HEALTH_OFF = 'Health access is off for this person. They can turn it on in the HealthyTracking app on their iPhone: Goals and privacy, then Claude. Don’t ask for their log another way.';
type Store = ReturnType<typeof householdStore>;

/** True for a sign-in made by a connected app, such as Claude, and not by the person. The token was already checked. */
export function isConnectedApp(token: string) {
    try { return !!JSON.parse(new TextDecoder().decode(Uint8Array.from(atob(token.split('.')[1].replace(/-/g, '+').replace(/_/g, '/')), c => c.charCodeAt(0)))).client_id; } catch { return false; }
}

export function claudeAccess(admin: SupabaseClient, account: string, store: Store) {
    const call = async (name: string, input: Record<string, unknown>) => {
        const { data, error } = await admin.rpc(name, { account, ...input });
        if (!error) return data as any;
        if (error.code === '40001') throw new DomainError(error.message.includes('undone') ? 'This change can no longer be undone.' : 'This was changed again since. Read it again first.', 409);
        if (error.code === '22023' || error.code?.startsWith('23')) throw new DomainError('That can’t be saved. Check the day and the amounts.');
        throw new DomainError('The health log can’t be reached right now. Please try again.', 503);
    };
    const allowed = <T>(reply: any): T => { if (!reply?.allowed) throw new DomainError(HEALTH_OFF, 403); return reply as T; };
    const readDays = async (from: string, to: string) => allowed<HealthLog>(await call('claude_read_health', { from_day: from, to_day: to }));
    /** Null when the person hasn't allowed it, for tools that work either way. */
    const ifAllowed = async (day: string): Promise<HealthLog | null> => { const reply = await call('claude_read_health', { from_day: day, to_day: day }); return reply?.allowed ? reply : null; };
    const entry = async (id: string): Promise<LogRow> => {
        if (!/^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(id)) throw new DomainError('Use an entry id from get_food_log.');
        const found = allowed<HealthLog>(await call('claude_read_health', { from_day: null, to_day: null, entry_id: id })).entries[0];
        if (!found) throw new DomainError('This entry was removed. Read the log again.', 404);
        return found;
    };
    const write = async (operation: string, summary: string, changes: LogChange[], goals: Record<string, number | null> | null = null) =>
        allowed<{ changeId: string; duplicate: boolean }>(await call('claude_write_health', { operation, summary: summary.slice(0, 300), changes, goal_changes: goals }));

    /** Runs a cookbook command and lists what it did, so it can be undone. */
    const change = async (type: string, payload: unknown, operation: string, summary: (saved: State, before: State) => string, basis?: Parameters<Store['execute']>[4]) => {
        const { before, saved, duplicate } = await store.execute(type, payload, operation, undefined, basis);
        let changeId: string | null = null, listed = true;
        const records = duplicate ? [] : changedRecords(before.state, saved.state);
        if (records.length) {
            const input = { operation, summary: summary(saved.state, before.state).slice(0, 300), undo: { records } };
            try { changeId = await call('claude_record_change', input).catch(() => call('claude_record_change', input)); } catch { listed = false; }
        }
        return { saved, changeId, listed };
    };
    const changes = async (): Promise<Change[]> => await call('claude_changes_for', {});
    const undo = async (id: string, throughClaude: boolean) => {
        const uuid = /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(id), found = uuid ? await call('claude_find_change', { change_id: id }) : null;
        if (!found) throw new DomainError('This change can no longer be undone.', 404);
        if (found.area === 'health') {
            // The person can always undo in the app. Claude needs access that is still on.
            if (throughClaude && !await ifAllowed(new Date().toISOString().slice(0, 10))) throw new DomainError(HEALTH_OFF, 403);
            await call('claude_undo_health', { change_id: id });
        } else if (!found.undone) {
            // The same id each time, so pressing Undo twice does it once.
            await store.execute('change.undo', found.undo, 'undo-' + id);
            await call('claude_mark_undone', { change_id: id });
        }
        return { undone: found.summary as string };
    };
    return { readDays, ifAllowed, entry, write, change, changes, undo };
}
export type ClaudeAccess = ReturnType<typeof claudeAccess>;
