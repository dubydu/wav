// A small client for the model behind Ollama. It needs no packages: Node's own fetch does the work.
//
//   const reply = await chat([{ role: 'user', content: 'Hello' }]);
//   console.log(reply.content);
//
// Nothing here is tied to one model. Which model answers comes from config.env (or the `model`
// option), and what that model can do, such as reason before it answers, is asked from Ollama.
//
// This is Ollama's native /api/chat, not its OpenAI-compatible /v1 endpoint: only the native API
// takes a context size (NUM_CTX) and the thinking switch with each request.
import { config } from './config.ts';

export type ToolCall = { function: { name: string; arguments: Record<string, unknown> } };

export type Message =
  | { role: 'system' | 'user'; content: string }
  | { role: 'assistant'; content: string; tool_calls?: ToolCall[] }
  | { role: 'tool'; tool_name: string; content: string };

export type Tool = {
  type: 'function';
  function: { name: string; description: string; parameters: Record<string, unknown> };
};

// A bit of the reply, as it arrives.
export type Piece = { kind: 'thinking' | 'answer'; text: string };

export type Options = {
  model?: string; // another model than config.env's, for this call
  think?: boolean; // overrides THINK; a model that can't reason first ignores it
  temperature?: number; // left out: the model's own default
  maxTokens?: number; // stop the reply at this length
  format?: 'json' | Record<string, unknown>; // 'json', or a JSON schema that the answer has to follow
  tools?: Tool[]; // tools the model may ask for, see Reply.toolCalls
  signal?: AbortSignal; // stops a reply that is being written
  allowRepeats?: boolean; // left out: a reply that gets stuck repeating itself is stopped, see Reply.repeated
  onPiece?: (piece: Piece) => void; // called with each bit of the reply as it arrives
};

export type Reply = {
  content: string; // the answer
  thinking: string; // the model's reasoning, when it reasoned
  toolCalls: ToolCall[]; // what the model asks to have run; answer with a { role: 'tool' } message each
  cutOff: boolean; // the reply ran into maxTokens or the end of the context
  repeated: boolean; // the model got stuck repeating itself and was stopped; `content` ends where that began
  stats: { promptTokens: number; replyTokens: number; seconds: number; tokensPerSecond: number };
};

// Something went wrong that the message explains: Ollama is not running, the model is not there.
export class LlmError extends Error {}

// How long Ollama keeps the model loaded after a call. Loading it again takes a while.
const KEEP_ALIVE = '30m';

type Chunk = {
  message?: { content?: string; thinking?: string; tool_calls?: ToolCall[] };
  error?: string;
  done?: boolean;
  done_reason?: string;
  prompt_eval_count?: number;
  eval_count?: number;
  eval_duration?: number; // nanoseconds
  total_duration?: number; // nanoseconds
};

export async function chat(messages: Message[], opts: Options = {}): Promise<Reply> {
  const settings = config();
  const model = opts.model ?? settings.model;
  // Ollama refuses `think` for a model that can't do it, so it is only sent to one that can.
  const canThink = (await capabilities(model)).includes('thinking');
  const res = await post(
    '/api/chat',
    {
      model,
      messages,
      stream: true,
      think: canThink ? (opts.think ?? settings.think) : undefined,
      tools: opts.tools?.length ? opts.tools : undefined,
      format: opts.format,
      keep_alive: KEEP_ALIVE,
      options: { num_ctx: settings.numCtx, temperature: opts.temperature, num_predict: opts.maxTokens },
    },
    model,
    opts.signal,
  );

  let content = '';
  let thinking = '';
  const toolCalls: ToolCall[] = [];
  let last: Chunk = {};
  const emit = (piece: Piece): void => {
    if (piece.kind === 'answer') content += piece.text;
    else thinking += piece.text;
    opts.onPiece?.(piece);
  };
  const inline = inlineThinking();
  const began = Date.now();
  let chunks = 0; // about one token each
  let checked = 0;
  let repeated = false;
  for await (const line of lines(res.body!)) {
    const chunk = JSON.parse(line) as Chunk;
    if (chunk.error) throw new LlmError(chunk.error);
    if (chunk.message?.thinking) emit({ kind: 'thinking', text: chunk.message.thinking });
    if (chunk.message?.content) inline.push(chunk.message.content).forEach(emit);
    if (chunk.message?.tool_calls) toolCalls.push(...chunk.message.tool_calls);
    if (chunk.done) last = chunk;
    chunks++;

    // A stuck model would go on until the context is full, which takes minutes. Looking every
    // few hundred characters is often enough; leaving the loop closes the connection, and
    // Ollama stops writing.
    if (opts.allowRepeats || content.length + thinking.length - checked < REPEAT_CHECK_EVERY) continue;
    checked = content.length + thinking.length;
    const inAnswer = repeatsFrom(content);
    const inThinking = inAnswer < 0 ? repeatsFrom(thinking) : -1;
    if (inAnswer >= 0) content = content.slice(0, inAnswer);
    if (inThinking >= 0) thinking = thinking.slice(0, inThinking);
    if (inAnswer >= 0 || inThinking >= 0) {
      repeated = true;
      break;
    }
  }
  if (!repeated) inline.end().forEach(emit);

  // Seen with qwen4-fable: reasoning in front of the answer, ended by a </think> that was never
  // opened. By then the pieces have gone out, but the reply that is returned is put right.
  const stray = content.lastIndexOf('</think>');
  if (stray >= 0) {
    thinking += content.slice(0, stray);
    content = content.slice(stray + '</think>'.length);
  }

  // Ollama gives the counts with the last line. A reply that was stopped here has none, so
  // the lines that did arrive are counted instead.
  const elapsed = (Date.now() - began) / 1000;
  const replyTokens = last.eval_count ?? chunks;
  const writing = last.eval_duration === undefined ? elapsed : last.eval_duration / 1e9;
  return {
    content: content.trim(),
    thinking: thinking.trim(),
    toolCalls,
    cutOff: last.done_reason === 'length',
    repeated,
    stats: {
      promptTokens: last.prompt_eval_count ?? 0,
      replyTokens,
      seconds: last.total_duration === undefined ? elapsed : last.total_duration / 1e9,
      tokensPerSecond: writing > 0 ? replyTokens / writing : 0,
    },
  };
}

const REPEAT_CHECK_EVERY = 400; // characters between two looks
const REPEAT_TAIL = 600; // this much at the end is the same stretch again and again...
const REPEAT_STRETCH = 200; // ...when the stretch is at most this long
const REPEAT_LINES = 80; // or: the last this many lines that aren't blank...
const REPEAT_DISTINCT = 16; // ...are no more than this many different ones

// Where a text starts going round in circles, or -1 when it doesn't. A local model sometimes
// gets stuck: the same few lines or the same phrase, again and again, until its context is full.
// The position is after the first round, so cutting the text there keeps what was said once.
export function repeatsFrom(text: string): number {
  // The same stretch of characters, at least four times in a row.
  if (text.length >= REPEAT_TAIL + REPEAT_STRETCH) {
    const tail = text.slice(-REPEAT_TAIL);
    for (let stretch = 1; stretch <= REPEAT_STRETCH; stretch++) {
      if (text.slice(-REPEAT_TAIL - stretch, -stretch) !== tail) continue;
      let start = text.length - REPEAT_TAIL - stretch;
      while (start > 0 && text[start - 1] === text[start - 1 + stretch]) start--;
      // One round on from where the circle began. That can be in the middle of a line, when
      // the text before the circle ends the way the round does: then the line is finished.
      const end = start + stretch;
      const lineEnd = text[end - 1] === '\n' ? -1 : text.indexOf('\n', end);
      return lineEnd >= 0 && lineEnd < end + stretch ? lineEnd + 1 : end;
    }
  }

  // The same few lines in a changing order, which the check above does not see. Real text and
  // real code do not fill 80 lines with 16 different ones.
  const all = text.split('\n');
  all.pop(); // the line that is still being written
  const full: { at: number; line: string }[] = [];
  let at = 0;
  for (const raw of all) {
    if (raw.trim()) full.push({ at, line: raw.trim() });
    at += raw.length + 1;
  }
  if (full.length < REPEAT_LINES) return -1;
  const few = new Set(full.slice(-REPEAT_LINES).map((entry) => entry.line));
  if (few.size > REPEAT_DISTINCT) return -1;
  // Back to the first line of the circle, then forward to the first line that comes again.
  let first = full.length - REPEAT_LINES;
  while (first > 0 && few.has(full[first - 1]!.line)) first--;
  const seen = new Set<string>();
  for (let i = first; i < full.length; i++) {
    if (seen.has(full[i]!.line)) return full[i]!.at;
    seen.add(full[i]!.line);
  }
  return -1;
}

// One question, one answer.
export async function ask(prompt: string, opts: Options & { system?: string } = {}): Promise<string> {
  const { system, ...rest } = opts;
  const messages: Message[] = [{ role: 'user', content: prompt }];
  if (system) messages.unshift({ role: 'system', content: system });
  return (await chat(messages, rest)).content;
}

const known = new Map<string, string[]>();

// What a model can do, in Ollama's words: 'completion', 'thinking', 'tools', 'vision', ...
export async function capabilities(model: string = config().model): Promise<string[]> {
  let list = known.get(model);
  if (!list) {
    const res = await post('/api/show', { model }, model);
    list = ((await res.json()) as { capabilities?: string[] }).capabilities ?? [];
    known.set(model, list);
  }
  return list;
}

async function post(path: string, body: unknown, model: string, signal?: AbortSignal): Promise<Response> {
  const url = config().ollamaUrl;
  let res: Response;
  try {
    res = await fetch(url + path, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify(body), signal });
  } catch (error) {
    if (signal?.aborted) throw error;
    throw new LlmError(`Can't reach Ollama at ${url}. Start it with: ./server start`);
  }
  if (res.ok) return res;
  const text = await res.text();
  let said = text;
  try {
    said = (JSON.parse(text) as { error?: string }).error ?? text;
  } catch {
    // not JSON: the text is the message
  }
  if (res.status === 404 && /not found/i.test(said)) throw new LlmError(`The model "${model}" is not in Ollama. Fetch it with: ./setup.sh ${model}`);
  throw new LlmError(`Ollama answered ${res.status}: ${said.trim() || 'no message'}`);
}

// Ollama streams one JSON object a line. A network chunk can end in the middle of one.
async function* lines(body: AsyncIterable<Uint8Array>): AsyncGenerator<string> {
  const decoder = new TextDecoder();
  let rest = '';
  for await (const bytes of body) {
    rest += decoder.decode(bytes, { stream: true });
    for (let end = rest.indexOf('\n'); end >= 0; end = rest.indexOf('\n')) {
      const line = rest.slice(0, end).trim();
      rest = rest.slice(end + 1);
      if (line) yield line;
    }
  }
  if (rest.trim()) yield rest.trim();
}

const OPEN = '<think>';
const CLOSE = '</think>';

// Some models write their reasoning into the answer, between <think> and </think>, instead of
// leaving it for Ollama to separate. The pieces of an answer go through here, and that part comes
// back as thinking. A tag can arrive split over several pieces, so text that may still turn out
// to be one is held back until the next piece settles it.
export function inlineThinking(): { push(text: string): Piece[]; end(): Piece[] } {
  let state: 'start' | 'thinking' | 'after' | 'answer' = 'start';
  let held = '';

  const push = (text: string): Piece[] => {
    if (state === 'answer') return [{ kind: 'answer', text }];
    if (state === 'after') {
      // The blank lines between the reasoning and the answer are not part of the answer.
      const answer = text.trimStart();
      if (answer) state = 'answer';
      return answer ? [{ kind: 'answer', text: answer }] : [];
    }

    held += text;
    if (state === 'start') {
      const begun = held.trimStart();
      if (begun.length < OPEN.length && OPEN.startsWith(begun)) return [];
      if (!begun.startsWith(OPEN)) {
        state = 'answer';
        const answer = held;
        held = '';
        return [{ kind: 'answer', text: answer }];
      }
      state = 'thinking';
      held = begun.slice(OPEN.length);
    }

    const close = held.indexOf(CLOSE);
    if (close >= 0) {
      const reasoning = held.slice(0, close);
      const answer = held.slice(close + CLOSE.length).trimStart();
      held = '';
      state = answer ? 'answer' : 'after';
      const out: Piece[] = [];
      if (reasoning) out.push({ kind: 'thinking', text: reasoning });
      if (answer) out.push({ kind: 'answer', text: answer });
      return out;
    }
    let keep = Math.min(held.length, CLOSE.length - 1);
    while (keep > 0 && !CLOSE.startsWith(held.slice(-keep))) keep--;
    const reasoning = held.slice(0, held.length - keep);
    held = held.slice(held.length - keep);
    return reasoning ? [{ kind: 'thinking', text: reasoning }] : [];
  };

  // The reply is over: whatever was held back goes out as what it looked like so far.
  const end = (): Piece[] => {
    const text = held;
    held = '';
    return text ? [{ kind: state === 'thinking' ? 'thinking' : 'answer', text }] : [];
  };

  return { push, end };
}
