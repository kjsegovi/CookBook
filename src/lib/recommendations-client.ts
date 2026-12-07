// Outside picks for "Recommended for you". The last list is kept on this device
// (24 hours, cleared on sign-out) so the shelf still shows them offline, and a
// "Not for us" made offline is sent with the next successful load.
import { ApiError, cachedSnapshot, request } from './api';
import { requireClient, supabaseUrl } from './supabase';
import type { Recommendation } from '../../supabase/functions/_shared/recommendation-links.ts';

const PREFIX = 'cookbook-recommendations-v1:', MAX_AGE = 24 * 3600000, REFRESH_EVERY = 12 * 3600000;
type Saved = { savedAt: number; picks: Recommendation[]; hidden: string[]; refreshedAt?: number };

const key = () => {
    const household = cachedSnapshot()?.householdId;
    if (!household || !supabaseUrl) return '';
    try { return PREFIX + new URL(supabaseUrl).host + ':' + household; } catch { return ''; }
};
function read(): Saved {
    const empty: Saved = { savedAt: 0, picks: [], hidden: [] }, name = key();
    if (!name) return empty;
    try {
        const saved = JSON.parse(localStorage.getItem(name) ?? 'null') as Saved | null;
        if (!saved || !Array.isArray(saved.picks) || !Array.isArray(saved.hidden)) return empty;
        return Date.now() - saved.savedAt > MAX_AGE ? { ...empty, hidden: saved.hidden, refreshedAt: saved.refreshedAt } : saved;
    } catch { return empty; }
}
function write(saved: Saved) {
    const name = key();
    if (!name) return;
    try { localStorage.setItem(name, JSON.stringify(saved)); } catch { /* Optional. */ }
}
function clearAll() {
    try { for (const name of Object.keys(localStorage)) if (name.startsWith(PREFIX)) localStorage.removeItem(name); } catch { /* Optional. */ }
}
let watching = false;
function watchSignOut() {
    if (watching) return;
    watching = true;
    try { requireClient().auth.onAuthStateChange(event => { if (event === 'SIGNED_OUT') clearAll(); }); } catch { watching = false; }
}

/** What this device remembers: the last picks and picks hidden here but not yet confirmed. */
export function savedPicks() { const saved = read(); return { picks: saved.picks, hidden: saved.hidden }; }

async function sendHidden(saved: Saved) {
    for (const id of [...saved.hidden]) {
        try { await request('recommendations/dismiss', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ id }), signal: AbortSignal.timeout(15000) }); }
        catch (error) { if (!(error instanceof ApiError) || error.status >= 500 || error.status === 401) throw error; }
        saved.hidden = saved.hidden.filter(x => x !== id);
        write(saved);
    }
}

/** Latest picks for the household; falls back to the saved list when offline or unavailable. */
export async function loadPicks(): Promise<{ picks: Recommendation[]; hidden: string[] }> {
    watchSignOut();
    const saved = read();
    if (typeof navigator !== 'undefined' && navigator.onLine === false) return { picks: saved.picks, hidden: saved.hidden };
    try {
        await sendHidden(saved);
        let picks = (await request<{ recommendations: Recommendation[] }>('recommendations', { signal: AbortSignal.timeout(15000) })).recommendations;
        // Ask the server for fresh picks now and then; it limits refreshes itself.
        if (!saved.refreshedAt || Date.now() - saved.refreshedAt > REFRESH_EVERY) {
            saved.refreshedAt = Date.now();
            write(saved);
            try { picks = (await request<{ recommendations: Recommendation[] }>('recommendations/refresh', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: '{}', signal: AbortSignal.timeout(60000) })).recommendations; }
            catch { /* Keep the current picks. */ }
        }
        const next: Saved = { savedAt: Date.now(), picks: Array.isArray(picks) ? picks : [], hidden: saved.hidden, refreshedAt: saved.refreshedAt };
        write(next);
        return { picks: next.picks, hidden: next.hidden };
    } catch {
        return { picks: saved.picks, hidden: saved.hidden };
    }
}

/** "Not for us": hidden here at once, and for the whole household once the server confirms. */
export async function hidePick(id: string) {
    const saved = read();
    saved.picks = saved.picks.filter(pick => pick.id !== id);
    if (!saved.hidden.includes(id)) saved.hidden = [...saved.hidden, id].slice(-200);
    write(saved);
    try { await sendHidden(saved); } catch { /* Sent with the next load. */ }
}
