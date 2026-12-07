import { Component, useMemo, type ReactNode } from 'react';
import { ArrowUpRight } from 'lucide-react';
import type { Recipe, State } from '../lib/domain';
import { libraryPicks, mergeShelf, type ShelfItem } from '../lib/recommend';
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

function Shelf({ state, busy, onPlan }: Props) {
    const day = localDay();
    const library = useMemo(() => {
        try { return libraryPicks(state, day, { availability: cachedAvailability }); } catch { return []; }
    }, [state.recipes, state.plan, state.batches, state.pantry, state.ingredients, state.settings.servings, day]);
    const items = useMemo(() => mergeShelf(library, []), [library]);
    if (!items.length) return null;
    return <section className="recommended-shelf" aria-label="Recommended for you"><SectionHead title="Recommended for you"/><div className="recipe-grid home-grid">{items.map(item => <Card key={item.key} item={item} busy={busy} onPlan={onPlan}/>)}</div></section>;
}

function Card({ item, busy, onPlan }: { item: ShelfItem; busy: boolean; onPlan: (recipe: Recipe) => void }) {
    if (item.type !== 'library') return null;
    const { recipe } = item, href = '#/recipes/' + encodeURIComponent(recipe.id);
    return <article className="recipe-card"><a href={href} className="photo-link" aria-label={'Open ' + recipe.title}><Photo recipe={recipe}/></a><div className="recipe-card-body"><span className="category-label">{item.badge}</span><h3><a href={href}>{recipe.title}</a></h3><p className="muted">{item.reason}</p><div className="inline-actions"><a className="text-link" href={href}>Open <ArrowUpRight size={14}/></a><button type="button" className="text-link" disabled={busy} onClick={() => onPlan(recipe)}>Plan it</button></div></div></article>;
}
