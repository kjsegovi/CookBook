import { Component, type ErrorInfo, type ReactNode } from 'react';

type Props = { children: ReactNode; resetKey?: unknown; label?: string };
type State = { failed: boolean; resetKey?: unknown };
// Catches a crash in one part of the page so the rest keeps working.
export class LoadBoundary extends Component<Props, State> {
    state: State = { failed: false, resetKey: this.props.resetKey };
    static getDerivedStateFromError(): Partial<State> { return { failed: true }; }
    // A new resetKey (for example, moving to another page) clears the error.
    static getDerivedStateFromProps(props: Props, state: State): Partial<State> | null { return Object.is(props.resetKey, state.resetKey) ? null : { failed: false, resetKey: props.resetKey }; }
    componentDidCatch(error: unknown, info: ErrorInfo) { console.error(`CookBook couldn’t show ${this.props.label ?? 'part of the page'}.`, error, info.componentStack); }
    retry = () => this.setState({ failed: false });
    render() {
        if (this.state.failed) return <div className="alert error" role="alert"><span>This part of your cookbook couldn’t load. Check your connection and reload when you’re ready.</span><button type="button" className="text-link" onClick={() => window.location.reload()}>Reload</button></div>;
        return this.props.children;
    }
}
// One section of the kitchen: a crash shows a short message in that section
// only. "Try again" draws it again without reloading the page.
export class SectionBoundary extends LoadBoundary {
    render() {
        if (this.state.failed) return <div className="alert error section-error" role="alert"><span>This part of your cookbook couldn’t be shown.</span><span className="alert-actions"><button type="button" className="text-link" onClick={this.retry}>Try again</button><button type="button" className="text-link" onClick={() => window.location.reload()}>Reload</button></span></div>;
        return this.props.children;
    }
}
