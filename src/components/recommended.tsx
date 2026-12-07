import { Component, useEffect, useMemo, useState, type ReactNode } from 'react';
import { ArrowUpRight, ExternalLink } from 'lucide-react';
import type { Recipe, State } from '../lib/domain';
import { libraryPicks, mergeShelf, usableOutsidePicks, type ShelfItem } from '../lib/recommend';
import { hidePick, loadPicks, savedPicks } from '../lib/recommendations-client';
import type { Recommendation } from '../../supabase/functions/_shared/recommendation-links.ts';
import { cachedAvailability } from '../lib/recipe-index';
import Photo from './photo';
import { SectionHead } from './kitchen-ui';

type Props = { state: State; busy: boolean; onPlan: (recipe: Recipe) => void; onSaveDraft: (url: string) => void | Promise<void> };
const localDay = () => new Intl.DateTimeFormat('en-CA', { year: 'numeric', month: '2-digit', day: '2-digit' }).format(new Date());

// Recommendations are a bonus: if anything in them fails, the home page carries on without them.
class QuietBoundary extends Component<{ children: ReactNode }, { failed: boolean }> {
    state = { failed: false };
    static getDerivedStateFromError() { return { failed: true }; }
    render() { return this.state.failed ? null : this.props.children; }
}

export default function RecommendedShelf(props: Props) {
    return <QuietBoundary><Shelf {...props}/></QuietBoundary>;
}

function Shelf({ state, busy, onPlan, onSaveDraft }: Props) {
    const day = localDay();
    // Outside picks start from this device's saved list, then update quietly when online.
    const [remote, setRemote] = useState<{ picks: Recommendation[]; hidden: string[] }>(() => { try { return savedPicks(); } catch { return { picks: [], hidden: [] }; } });
    useEffect(() => {
        let active = true;
        const load = () => { loadPicks().then(next => { if (active) setRemote(next); }).catch(() => { /* The shelf keeps what it has. */ }); };
        load();
        window.addEventListener('online', load);
        return () => { active = false; window.removeEventListener('online', load); };
    }, []);
    const outside = useMemo(() => { try { return usableOutsidePicks(remote.picks, state, remote.hidden); } catch { return []; } }, [remote, state.recipes, state.drafts]);
    const hide = (id: string) => { setRemote(current => ({ picks: current.picks.filter(pick => pick.id !== id), hidden: [...current.hidden, id] })); void hidePick(id).catch(() => undefined); };
    const library = useMemo(() => {
        try { return libraryPicks(state, day, { availability: cachedAvailability }); } catch { return []; }
    }, [state.recipes, state.plan, state.batches, state.pantry, state.ingredients, state.settings.servings, day]);
    const items = useMemo(() => mergeShelf(library, outside), [library, outside]);
    if (!items.length) return null;
    return <section className="recommended-shelf" aria-label="Recommended for you"><SectionHead title="Recommended for you"/><div className="recipe-grid home-grid">{items.map(item => <Card key={item.key} item={item} busy={busy} onPlan={onPlan} onSaveDraft={onSaveDraft} onHide={hide}/>)}</div></section>;
}

function Card({ item, busy, onPlan, onSaveDraft, onHide }: { item: ShelfItem; busy: boolean; onPlan: (recipe: Recipe) => void; onSaveDraft: Props['onSaveDraft']; onHide: (id: string) => void }) {
    if (item.type === 'outside') {
        // Text from the web is shown as text only; links and photos are https (checked in usableOutsidePicks).
        const { pick } = item, external = { href: pick.url, target: '_blank', rel: 'noopener noreferrer external' };
        return <article className="recipe-card"><a {...external} className="photo-link" aria-label={'Open ' + pick.title + ' on ' + item.badge}><Photo recipe={{ image: pick.image, title: pick.title }}/></a><div className="recipe-card-body"><span className="category-label">{item.badge}</span><h3><a {...external}>{pick.title}</a></h3><p className="muted">{item.reason}</p><div className="inline-actions"><button type="button" className="text-link" disabled={busy} onClick={() => void onSaveDraft(pick.url)}>Save as draft</button><button type="button" className="text-link" onClick={() => onHide(pick.id)} aria-label={'Not for us: hide ' + pick.title}>Not for us</button><a className="text-link" {...external} aria-label={'Open ' + pick.title + ' on ' + item.badge}><ExternalLink size={14}/></a></div></div></article>;
    }
    const { recipe } = item, href = '#/recipes/' + encodeURIComponent(recipe.id);
    return <article className="recipe-card"><a href={href} className="photo-link" aria-label={'Open ' + recipe.title}><Photo recipe={recipe}/></a><div className="recipe-card-body"><span className="category-label">{item.badge}</span><h3><a href={href}>{recipe.title}</a></h3><p className="muted">{item.reason}</p><div className="inline-actions"><a className="text-link" href={href}>Open <ArrowUpRight size={14}/></a><button type="button" className="text-link" disabled={busy} onClick={() => onPlan(recipe)}>Plan it</button></div></div></article>;
}
