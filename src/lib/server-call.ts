// Time limits, retries and sign-in recovery for calls to the CookBook server.
// Kept free of browser-only imports so the rules can be tested in Node.
export class ApiError extends Error {
    status: number;
    constructor(message: string, status: number) { super(message); this.status = status; }
}
export const TIMEOUT_MESSAGE = 'CookBook didn’t answer in time. Check your connection and try again.';
// 0: the request never reached CookBook. 408: it took too long. Both are worth
// trying again later; the offline outbox and photo queue keep their work.
export const isConnectionFailure = (error: unknown) => error instanceof ApiError && (error.status === 0 || error.status === 408);

// Imports fetch a remote page on the server; restores and photo uploads send large bodies.
export function timeoutFor(path: string, method = 'GET') {
    const name = path.split('?')[0];
    if (name === 'import') return 45000;
    if (name === 'restore' || (name === 'photos' && method.toUpperCase() === 'POST')) return 60000;
    return 25000;
}
const isTimeout = (error: unknown) => error instanceof Error && error.name === 'TimeoutError' || (typeof DOMException !== 'undefined' && error instanceof DOMException && error.name === 'TimeoutError');
// fetch rejects with a TypeError when the network is down or the connection drops.
const isNetworkFailure = (error: unknown) => error instanceof TypeError;
const busyGateway = (error: unknown) => error instanceof ApiError && (error.status === 502 || error.status === 503 || error.status === 504);

type Limits = { timeout: number; signal?: AbortSignal | null; retry?: boolean };
// Runs one call with a time limit, combined with the caller's own signal. A
// timeout or dropped connection becomes a clear ApiError. With `retry` (only
// for reads that are safe to repeat), it tries once more after such a failure
// or a busy gateway. A caller's own cancel is passed through unchanged.
export async function withLimits<T>(attempt: (signal: AbortSignal) => Promise<T>, { timeout, signal, retry = false }: Limits): Promise<T> {
    for (let tries = 0; ; tries++) {
        const limit = AbortSignal.timeout(timeout);
        const combined = signal ? AbortSignal.any([signal, limit]) : limit;
        let failure: unknown;
        try { return await attempt(combined); }
        catch (error) {
            if (isTimeout(error) || limit.aborted || signal?.aborted && isTimeout(signal.reason)) failure = new ApiError(TIMEOUT_MESSAGE, 408);
            else if (signal?.aborted) throw error;
            else if (isNetworkFailure(error)) failure = new ApiError(TIMEOUT_MESSAGE, 0);
            else if (busyGateway(error)) failure = error;
            else throw error;
        }
        if (!retry || tries >= 1 || signal?.aborted) throw failure;
    }
}

export type SignIn = {
    token: string;
    // A fresh access token for the same account, or null when it can't be
    // renewed. Throws when CookBook couldn't be reached to ask.
    refresh: () => Promise<string | null>;
    // Signs out on this device only. Unsynced changes stay saved for the same account.
    signOut: () => Promise<void>;
};
// The server answered 401: the access token may simply have expired. Renew it
// and try once more; sign out only when the session can't be renewed.
export async function withSignIn<T extends { status: number }>(send: (token: string) => Promise<T>, auth: SignIn): Promise<T> {
    const first = await send(auth.token);
    if (first.status !== 401) return first;
    const token = await auth.refresh();
    const second = token ? await send(token) : first;
    if (second.status === 401) await auth.signOut();
    return second;
}
