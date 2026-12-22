// Run with `npm test`. Nothing here needs Ollama: a stand-in for fetch plays its part.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { afterEach, test } from 'node:test';
import { parseConfig } from '../src/config.ts';
import { chat, inlineThinking, LlmError, repeatsFrom, type Piece } from '../src/llm.ts';

const CONFIG = '# a comment\nMODEL=some-model\nNUM_CTX=8192\nTHINK=false\nOLLAMA_ADDR=127.0.0.1:11434  \n';

test('config.env is read, and the environment wins over it', () => {
  assert.deepEqual(parseConfig(CONFIG), { model: 'some-model', numCtx: 8192, think: false, ollamaUrl: 'http://127.0.0.1:11434' });
  assert.equal(parseConfig(CONFIG, { MODEL: 'other', THINK: 'true' }).model, 'other');
  assert.equal(parseConfig(CONFIG, { MODEL: 'other', THINK: 'true' }).think, true);
});

test('a mistake in config.env is named', () => {
  assert.throws(() => parseConfig(CONFIG.replace('8192', '8k')), /NUM_CTX must be a whole number/);
  assert.throws(() => parseConfig(CONFIG.replace('MODEL=some-model\n', '')), /MODEL is missing/);
  assert.throws(() => parseConfig(CONFIG, { THINK: 'maybe' }), /THINK must be true or false/);
});

// Feeds an answer through in the given pieces and joins what comes out by kind.
function split(...pieces: string[]): { thinking: string; answer: string } {
  const inline = inlineThinking();
  const out = [...pieces.flatMap((piece) => inline.push(piece)), ...inline.end()];
  const join = (kind: Piece['kind']): string => out.filter((piece) => piece.kind === kind).map((piece) => piece.text).join('');
  return { thinking: join('thinking'), answer: join('answer') };
}

test('an answer without think tags passes through as it is', () => {
  assert.deepEqual(split('Hello', ' there', '.'), { thinking: '', answer: 'Hello there.' });
  assert.deepEqual(split('<', 'b>bold</b>'), { thinking: '', answer: '<b>bold</b>' });
  assert.deepEqual(split(' <thi'), { thinking: '', answer: ' <thi' });
});

test('reasoning between think tags is taken out of the answer', () => {
  assert.deepEqual(split('<think>Let me see.</think>\n\nFour.'), { thinking: 'Let me see.', answer: 'Four.' });
  // The same, with the tags and the blank lines arriving in bits.
  assert.deepEqual(split('\n<th', 'ink>Let me', ' see.</', 'think>', '\n\n', 'Four', '.'), { thinking: 'Let me see.', answer: 'Four.' });
  assert.deepEqual(split('<think>a </ b', ' < c</think>d'), { thinking: 'a </ b < c', answer: 'd' });
  assert.deepEqual(split('<think>never closed'), { thinking: 'never closed', answer: '' });
});

// ---- chat(), against a stand-in for Ollama ----------------------------------------------------

const realFetch = globalThis.fetch;
afterEach(() => {
  globalThis.fetch = realFetch;
});

type Call = { path: string; body: Record<string, unknown> };

// Answers /api/show with the capabilities and /api/chat with the lines, cut into network chunks
// of `chunk` characters so that a line can end in the middle of one.
function ollama(capabilities: string[], lines: object[], chunk = 1000): Call[] {
  const calls: Call[] = [];
  globalThis.fetch = (async (url: string | URL | Request, init?: RequestInit) => {
    const path = new URL(String(url)).pathname;
    calls.push({ path, body: JSON.parse(String(init?.body)) as Record<string, unknown> });
    if (path === '/api/show') return Response.json({ capabilities });
    const text = lines.map((line) => `${JSON.stringify(line)}\n`).join('');
    const bytes = new TextEncoder().encode(text);
    return new Response(
      new ReadableStream<Uint8Array>({
        start(controller) {
          for (let at = 0; at < bytes.length; at += chunk) controller.enqueue(bytes.slice(at, at + chunk));
          controller.close();
        },
      }),
    );
  }) as typeof fetch;
  return calls;
}

const DONE = { done: true, done_reason: 'stop', prompt_eval_count: 12, eval_count: 30, eval_duration: 500_000_000, total_duration: 2_000_000_000 };

test('chat gives the pieces as they arrive and the whole reply at the end', async () => {
  const calls = ollama(
    ['completion', 'thinking'],
    [{ message: { thinking: 'Hmm, ' } }, { message: { thinking: 'café.' } }, { message: { content: 'Bon' } }, { message: { content: 'jour.' } }, DONE],
    7,
  );
  const pieces: Piece[] = [];
  const reply = await chat([{ role: 'user', content: 'Say hello in French.' }], { model: 'thinker', onPiece: (piece) => pieces.push(piece) });

  assert.equal(reply.content, 'Bonjour.');
  assert.equal(reply.thinking, 'Hmm, café.');
  assert.deepEqual(pieces.map((piece) => piece.kind), ['thinking', 'thinking', 'answer', 'answer']);
  assert.deepEqual(reply.stats, { promptTokens: 12, replyTokens: 30, seconds: 2, tokensPerSecond: 60 });
  assert.equal(reply.cutOff, false);
  const sent = calls.find((call) => call.path === '/api/chat')!.body;
  assert.equal(sent.model, 'thinker');
  assert.equal(typeof sent.think, 'boolean');
});

test('think is not sent to a model that cannot reason first', async () => {
  const calls = ollama(['completion'], [{ message: { content: 'Hi.' } }, DONE]);
  await chat([{ role: 'user', content: 'Hi' }], { model: 'plain', think: true });
  assert.equal('think' in calls.find((call) => call.path === '/api/chat')!.body, false);
});

test('reasoning that the model left in its answer is moved out of it', async () => {
  ollama(['completion'], [{ message: { content: 'I should greet.</think>\n\nHello!' } }, DONE]);
  const reply = await chat([{ role: 'user', content: 'Hi' }], { model: 'leaky' });
  assert.equal(reply.content, 'Hello!');
  assert.equal(reply.thinking, 'I should greet.');
});

test('tool calls and a reply that hit the length limit are reported', async () => {
  const call = { function: { name: 'clock', arguments: { zone: 'UTC' } } };
  ollama(['completion', 'tools'], [{ message: { content: '', tool_calls: [call] } }, { ...DONE, done_reason: 'length' }]);
  const reply = await chat([{ role: 'user', content: 'What time is it?' }], { model: 'tooler' });
  assert.deepEqual(reply.toolCalls, [call]);
  assert.equal(reply.cutOff, true);
});

test('a model that is not in Ollama, a server that is down and an error mid-reply are explained', async () => {
  globalThis.fetch = (async () => Response.json({ error: "model 'absent' not found" }, { status: 404 })) as typeof fetch;
  await assert.rejects(chat([{ role: 'user', content: 'Hi' }], { model: 'absent' }), (error: unknown) => error instanceof LlmError && /setup\.sh absent/.test(error.message));

  globalThis.fetch = (async () => {
    throw new TypeError('fetch failed');
  }) as typeof fetch;
  await assert.rejects(chat([{ role: 'user', content: 'Hi' }], { model: 'down' }), (error: unknown) => error instanceof LlmError && /server start/.test(error.message));

  ollama(['completion'], [{ message: { content: 'Once' } }, { error: 'the GPU ran out of memory' }]);
  await assert.rejects(chat([{ role: 'user', content: 'Hi' }], { model: 'broken' }), /GPU ran out of memory/);
});

// ---- a model that gets stuck -------------------------------------------------------------------

test('a text that goes round in circles is noticed, and where the circle began', () => {
  // What a real run looked like: the same few lines, in an order that keeps changing.
  const before = 'function animate(time) {\n  renderer.render(scene, camera);\n';
  const few = ['scene.rotation.z = time * 0.02', 'scene.rotation.y = 0.02', 'scene.rotation.x = 0.02', 'scene.rotation.z = 0.02'];
  let lines = before;
  for (let i = 0, pick = 1; i < 120; i++, pick = (pick * 5 + 3) % 7) lines += `${few[pick % few.length]}\n`;
  const kept = lines.slice(0, repeatsFrom(lines));
  assert.ok(kept.startsWith(before));
  assert.ok(kept.length < before.length + few.join('\n').length + 5, 'no more than one round is kept');
  assert.equal(new Set(kept.split('\n')).size, kept.split('\n').length, 'and no line of it twice');

  // The same lines in the same order. The line before them ends the way they do, and the cut
  // still falls on a line end.
  const exact = `const speed = 0.02;\n${'mesh.rotation.x += 0.02;\nmesh.rotation.y += 0.02;\n'.repeat(40)}`;
  assert.equal(exact.slice(0, repeatsFrom(exact)), 'const speed = 0.02;\nmesh.rotation.x += 0.02;\nmesh.rotation.y += 0.02;\n');

  // One phrase again and again, without a line break.
  const phrase = 'and then it happened again, ';
  const run = `Once upon a time. ${phrase.repeat(40)}`;
  assert.equal(run.slice(0, repeatsFrom(run)).trim(), `Once upon a time. ${phrase}`.trim());
});

test('ordinary text, code and data are not taken for a circle', () => {
  const samples: Record<string, string> = {};
  for (const file of ['src/llm.ts', 'src/chat.ts', 'test/llm.test.ts', 'README.md', 'setup.sh', 'server', 'package-lock.json']) {
    samples[file] = readFileSync(new URL(`../${file}`, import.meta.url), 'utf8');
  }
  samples['a long list'] = Array.from({ length: 300 }, (_, i) => `${i + 1}. Item number ${i + 1}`).join('\n');
  samples['a table'] = `| n | square |\n|---|---|\n${Array.from({ length: 200 }, (_, i) => `| ${i} | ${i * i} |`).join('\n')}`;
  samples['records'] = JSON.stringify(Array.from({ length: 150 }, (_, i) => ({ id: i, name: `user${i}`, active: i % 2 === 0, tags: [] })), null, 2);
  samples['code with many short lines'] = Array.from({ length: 120 }, (_, i) => `if (x === ${i}) {\n  return ${i * 2};\n}\n`).join('\n');
  for (const [name, text] of Object.entries(samples)) {
    // As in a reply that is being written: every so often, on what there is so far.
    for (let end = 400; end < text.length + 400; end += 400) assert.equal(repeatsFrom(text.slice(0, end)), -1, `${name}, at ${end}`);
  }
});

// A reply that never ends: `first` once, then `again` for ever. Says how much was sent before
// the reader hung up.
function endless(kind: 'content' | 'thinking', first: string, again: string): { sent: number; hungUp: boolean } {
  const seen = { sent: 0, hungUp: false };
  globalThis.fetch = (async (url: string | URL | Request) => {
    if (new URL(String(url)).pathname === '/api/show') return Response.json({ capabilities: ['completion', 'thinking'] });
    const encoder = new TextEncoder();
    return new Response(
      new ReadableStream<Uint8Array>({
        pull(controller) {
          const text = seen.sent++ === 0 ? first : again;
          controller.enqueue(encoder.encode(`${JSON.stringify({ message: { [kind]: text } })}\n`));
        },
        cancel() {
          seen.hungUp = true;
        },
      }),
    );
  }) as typeof fetch;
  return seen;
}

test('a reply that goes round in circles is stopped, and ends where the circle began', async () => {
  const seen = endless('content', 'Here it comes.\n', 'the same line\n');
  const reply = await chat([{ role: 'user', content: 'Go' }], { model: 'stuck' });
  assert.equal(reply.repeated, true);
  assert.equal(reply.content, 'Here it comes.\nthe same line');
  assert.equal(seen.hungUp, true);
  assert.ok(seen.sent < 200, `stopped after ${seen.sent} lines`);
  assert.ok(reply.stats.replyTokens > 0);
});

test('reasoning that goes round in circles is stopped too, with no answer', async () => {
  const seen = endless('thinking', 'Let me think.\n', 'Is it A? No.\nIs it B? No.\n');
  const reply = await chat([{ role: 'user', content: 'Go' }], { model: 'stuck-thinking' });
  assert.equal(reply.repeated, true);
  assert.equal(reply.content, '');
  assert.equal(reply.thinking, 'Let me think.\nIs it A? No.\nIs it B? No.');
  assert.equal(seen.hungUp, true);
});

test('with allowRepeats a repeating reply is left alone', async () => {
  ollama(['completion'], [...Array.from({ length: 300 }, () => ({ message: { content: 'hello\n' } })), DONE]);
  const reply = await chat([{ role: 'user', content: 'Say hello 300 times' }], { model: 'obedient', allowRepeats: true });
  assert.equal(reply.repeated, false);
  assert.equal(reply.content.split('\n').length, 300);
});
