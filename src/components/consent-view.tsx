import { useEffect, useRef, useState } from 'react';
import { BookOpen } from 'lucide-react';
import type { OAuthAuthorizationDetails } from '@supabase/supabase-js';
import { appUrl, requireClient } from '../lib/supabase';
import { Action } from './kitchen-ui';

export default function ConsentView({ authorizationId }: { authorizationId: string | null }) {
    const [details, setDetails] = useState<OAuthAuthorizationDetails | null>(null), [busy, setBusy] = useState(false), [error, setError] = useState(''), [result, setResult] = useState(''), [redirect, setRedirect] = useState('');
    // What the health log's owner allows. Unknown until it is read, and hidden when the server has no health log yet.
    const [access, setAccess] = useState<{ health: boolean; movement: boolean } | null>(null), [health, setHealth] = useState(false);
    const inFlight = useRef(false);
    useEffect(() => {
        if (!authorizationId) return;
        let active = true;
        const load = async () => {
            try {
                const { data, error } = await requireClient().auth.oauth.getAuthorizationDetails(authorizationId);
                if (!active) return;
                if (error) throw error;
                if ('redirect_url' in data) { window.location.assign(data.redirect_url); return; }
                new URL(data.redirect_uri);
                setDetails(data);
                const saved = await requireClient().rpc('read_claude_access');
                if (active && !saved.error && saved.data) { setAccess(saved.data); setHealth(saved.data.health === true); }
            } catch { if (active) setError('Please restart authorization from your client to try again.'); }
        };
        void load();
        return () => { active = false; };
    }, [authorizationId]);
    const decide = async (approve: boolean) => {
        if (!authorizationId || !details || inFlight.current) return;
        inFlight.current = true; setBusy(true); setError('');
        try {
            // The choice is saved first, so the app never gets more than was chosen.
            if (approve && access && health !== access.health) {
                const saved = await requireClient().rpc('set_claude_access', { health, movement: health && access.movement });
                if (saved.error) { setError('Your health log choice could not be saved, so nothing was connected. Please try again.'); return; }
                setAccess(saved.data);
            }
            const oauth = requireClient().auth.oauth;
            const { data, error } = await (approve ? oauth.approveAuthorization(authorizationId, { skipBrowserRedirect: true }) : oauth.denyAuthorization(authorizationId, { skipBrowserRedirect: true }));
            if (error) throw error;
            setRedirect(data.redirect_url);
            setResult('You can close this window and return to ' + details.client.name + '.');
        } catch { setError('Please restart authorization from your client to try again.'); }
        finally { inFlight.current = false; setBusy(false); }
    };
    return <main className="consent-view"><BookOpen aria-hidden="true" /><h1>{authorizationId ? 'Connect to CookBook' : 'This authorization link is incomplete'}</h1>{!authorizationId ? <a className="text-link" href={appUrl()}>Back home</a> : <>{error && <div className="alert error" role="alert">{error}</div>}<div aria-live="polite">{result && <><p>{result}</p><a className="button" href={redirect}>Return to {details?.client.name}</a></>}</div>{!result && (details ? <><h2>{details.client.name}</h2><p>Redirect host: <strong>{new URL(details.redirect_uri).host}</strong></p><h3>What it can use</h3><div className="consent-choices"><label><input type="checkbox" checked disabled /><span><strong>Our kitchen</strong><small>Recipes, week plan, pantry and shopping list, shared at home. Always included.</small></span></label>{access && <label><input type="checkbox" checked={health} disabled={busy} onChange={event => setHealth(event.target.checked)} /><span><strong>My health log</strong><small>Only yours: food, drinks, exercise, weight and goals. Off unless you choose it.</small></span></label>}</div>{access && <p>Steps and workouts from Apple Health are a separate choice in the iPhone app. You can change all of this there at any time, and undo anything Claude changes. <a className="text-link" href={new URL('privacy.html', appUrl()).href}>Privacy</a></p>}<h3>Sign-in details requested</h3>{details.scope.trim() ? <ul>{details.scope.trim().split(/\s+/).map(scope => <li key={scope}>{scope.replace(/[_:]/g, ' ')}</li>)}</ul> : <p>No scopes requested.</p>}<div className="inline-actions"><Action disabled={busy} onClick={() => void decide(true)}>Approve</Action><Action secondary disabled={busy} onClick={() => void decide(false)}>Deny</Action></div></> : !error && <p role="status">Loading authorization details…</p>)}</>}</main>;
}
