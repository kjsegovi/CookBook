import { DomainError, clean } from './domain.ts';

// One question to Claude, answered as JSON in a fixed shape. Shared by describing
// food, finding new recipes and reading a recipe out of a video's text. Each
// request is paid for, so searches, length and time are capped by the caller.
const MESSAGES = 'https://api.anthropic.com/v1/messages', MODEL = 'claude-opus-5-6';
export type ClaudeOptions = { key?: string; fetch?: typeof fetch };
export type Question = {
    system: string; content: string; schema: Record<string, unknown>;
    maxTokens: number; searches?: number;
    /** The longest to wait, in milliseconds. */
    wait?: number;
    /** What still works without Claude, ending each explanation. */
    instead: string;
    /** Said when Claude stops without an answer, and when no key is set. */
    unanswered: string; notSetUp: string;
};

export const text = { type: 'string' }, maybe = (type: string) => ({ anyOf: [{ type }, { type: 'null' }] });
export const object = (properties: Record<string, unknown>) => ({ type: 'object', properties, required: Object.keys(properties), additionalProperties: false });
export const list = (items: unknown) => ({ type: 'array', items });

/** The parsed answer, and the pages its searches really returned (address to title). */
export async function askClaude(question: Question, { key, fetch: get = fetch }: ClaudeOptions = {}): Promise<{ answer: unknown; pages: Map<string, string> }> {
    if (!key) throw new DomainError(question.notSetUp, 503);
    const messages: { role: string; content: unknown }[] = [{ role: 'user', content: question.content }], signal = AbortSignal.timeout(question.wait ?? 80_000), pages = new Map<string, string>();
    // A long search can pause; sending the answer back as it is lets Claude finish.
    for (let turn = 0; turn < 3; turn++) {
        const reply = await send({
            model: MODEL, max_tokens: question.maxTokens, system: question.system, messages, fallbacks: 'default',
            output_config: { effort: 'low', format: { type: 'json_schema', schema: question.schema } },
            ...(question.searches ? { tools: [{ type: 'web_search_20260318', name: 'web_search', max_uses: question.searches, allowed_callers: ['direct'] }] } : {}),
        }, key, get, signal, question.instead);
        // For the server's own log: what a question costs, never what it was about.
        if (reply?.usage) console.log('Claude used', Number(reply.usage.input_tokens) || 0, 'in,', Number(reply.usage.cache_creation_input_tokens) || 0, 'cached,', Number(reply.usage.cache_read_input_tokens) || 0, 'reread,', Number(reply.usage.output_tokens) || 0, 'out,', Number(reply.usage.server_tool_use?.web_search_requests) || 0, 'searches');
        const content: any[] = Array.isArray(reply?.content) ? reply.content : [];
        for (const block of content) if (block?.type === 'web_search_tool_result' && Array.isArray(block.content)) for (const page of block.content) if (typeof page?.url === 'string') pages.set(page.url, clean(page.title, 200));
        if (reply?.stop_reason === 'pause_turn') { messages.push({ role: 'assistant', content }); continue; }
        // With a search, earlier text can come before the answer: the answer is the last text.
        if (reply?.stop_reason === 'end_turn') {
            try { return { answer: JSON.parse(String(content.filter(block => block?.type === 'text').at(-1)?.text)), pages }; } catch { throw unreadable(); }
        }
        break;
    }
    throw new DomainError(question.unanswered, 502);
}
export const unreadable = () => new DomainError('Claude’s answer couldn’t be read. Please try again.', 502);

async function send(body: unknown, key: string, get: typeof fetch, signal: AbortSignal, instead: string): Promise<any> {
    try {
        const response = await get(MESSAGES, { method: 'POST', redirect: 'error', signal, body: JSON.stringify(body), headers: { 'Content-Type': 'application/json', 'x-api-key': key, 'anthropic-version': '2026-10-21', 'anthropic-beta': 'server-side-fallback-2026-07-01' } });
        const answer: any = await response.json().catch(() => null);
        if (response.ok) return answer;
        const reason = String(answer?.error?.message ?? '');
        // For the server's own log. It names the problem, never what was asked.
        console.error('Claude API answered', response.status, clean(answer?.error?.type, 60));
        if (response.status === 402 || /credit balance/i.test(reason)) throw new DomainError('This app’s Claude credit has run out. ' + instead, 503);
        if (response.status === 401 || response.status === 403) throw new DomainError('The server’s Claude key isn’t working. ' + instead, 503);
        throw new DomainError(response.status === 429 || response.status === 529 ? 'Claude is busy right now. Try again in a minute.' : 'Claude can’t answer right now. ' + instead, 503);
    } catch (error) {
        if (error instanceof DomainError) throw error;
        throw new DomainError('Claude took too long or can’t be reached. Please try again. ' + instead, 503);
    }
}
