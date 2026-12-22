// The terminal chat: ./chat for a conversation, ./chat "a question" for one answer.
import { once } from 'node:events';
import { stderr, stdin, stdout } from 'node:process';
import { createInterface } from 'node:readline';
import { Writable } from 'node:stream';
import { text } from 'node:stream/consumers';
import { parseArgs } from 'node:util';
import { config } from './config.ts';
import { capabilities, chat, LlmError, type Message } from './llm.ts';

const HELP = `Talk to the local model.

  ./chat                        a conversation
  ./chat "a question"           one answer
  echo "a question" | ./chat    the same, from a pipe

  -m, --model <name>     another model than MODEL in config.env, for this run
  -s, --system <text>    instructions the model follows for the whole conversation
      --no-think         answer straight away, without reasoning first
      --stream           print the answer while it is being written, not when it is complete
      --show-thinking    print the model's reasoning as well
  -h, --help             this text

In a conversation: /new starts over, /bye or Ctrl-D leaves, Ctrl-C stops an answer.
A text that is pasted with several lines is one message.
`;

// A pasted text arrives as several lines in one go. Lines that come this close together, in
// milliseconds, are one message.
const PASTE_MS = 80;

// Progress and notes are for a person at the terminal. They go to stderr, so that stdout holds
// the answer alone, and they are left out when nobody is watching.
const live = Boolean(stderr.isTTY);
const dim = (s: string): string => (live && !process.env.NO_COLOR ? `\x1b[2m${s}\x1b[0m` : s);
const note = (s: string): void => {
  if (live) stderr.write(`${dim(s)}\n`);
};

// One line that is redrawn in place while the model works. status(null) wipes it, which has to
// happen before anything else is written.
let drawn = false;
function status(line: string | null): void {
  if (!live || (line === null && !drawn)) return;
  stderr.write(`\r\x1b[K${line === null ? '' : dim(line)}`);
  drawn = line !== null;
}

async function main(): Promise<void> {
  const { values, positionals } = parseArgs({
    allowPositionals: true,
    options: {
      model: { type: 'string', short: 'm' },
      system: { type: 'string', short: 's' },
      'no-think': { type: 'boolean' },
      stream: { type: 'boolean' },
      'show-thinking': { type: 'boolean' },
      help: { type: 'boolean', short: 'h' },
    },
  });
  if (values.help) {
    stdout.write(HELP);
    return;
  }

  const settings = config();
  const model = values.model ?? settings.model;
  const think = values['no-think'] ? false : settings.think;
  const canThink = (await capabilities(model)).includes('thinking');
  const start: Message[] = values.system ? [{ role: 'system', content: values.system }] : [];
  let messages = [...start];
  let stop: AbortController | undefined; // set while the model is working on an answer

  // Sends the conversation plus this message and prints the answer: when it is complete, or
  // with --stream while it is being written.
  const turn = async (said: string): Promise<void> => {
    messages.push({ role: 'user', content: said });
    stop = new AbortController();
    const began = Date.now();
    let answer = '';
    let phase: 'waiting' | 'thinking' | 'writing' = 'waiting';
    let reasoned = false; // reasoning is on the screen (--show-thinking)
    const progress = (): void => {
      if (phase === 'writing') {
        if (!values.stream) status(`writing… ${answer.split(/\s+/).filter(Boolean).length} words`);
      } else if (!reasoned) {
        status(`${phase === 'thinking' ? 'thinking' : 'working'}… ${Math.round((Date.now() - began) / 1000)}s`);
      }
    };
    const ticker = setInterval(progress, 1000);
    progress();
    try {
      const reply = await chat(messages, {
        model,
        think,
        signal: stop.signal,
        onPiece: (piece) => {
          if (piece.kind === 'thinking') {
            phase = 'thinking';
            if (!values['show-thinking']) return;
            status(null);
            stderr.write(dim(piece.text));
            reasoned = true;
            return;
          }
          if (phase !== 'writing') {
            phase = 'writing';
            status(null);
            if (reasoned) stderr.write('\n\n');
          }
          answer += piece.text;
          if (values.stream) stdout.write(piece.text);
        },
      });
      clearInterval(ticker);
      status(null);
      if (values.stream) stdout.write(answer ? '\n' : '');
      else if (reply.content) stdout.write(`${reply.content}\n`);
      // A question that got no answer is not kept: it would only be in the way of the next one.
      if (reply.content) messages.push({ role: 'assistant', content: reply.content });
      else messages.pop();

      const { promptTokens, replyTokens, seconds, tokensPerSecond } = reply.stats;
      note(`${replyTokens} tokens in ${seconds.toFixed(1)}s, ${Math.round(tokensPerSecond)} a second`);
      const used = (promptTokens + replyTokens) / settings.numCtx;
      if (reply.repeated && reply.content) note('Stopped: the model got stuck repeating itself. The answer ends where that began.');
      else if (reply.repeated) note('Stopped: the model got stuck repeating itself before it wrote an answer. Ask again, perhaps in other words.');
      else if (reply.cutOff && reply.content) note('The answer was cut off: the model ran out of room. /new starts a fresh conversation.');
      else if (reply.cutOff) note('No answer: the model ran out of room before it wrote one. /new starts a fresh conversation.');
      else if (used > 0.8) note(`This conversation fills ${Math.round(used * 100)}% of what the model keeps in mind (NUM_CTX). /new starts a fresh one.`);
    } catch (error) {
      clearInterval(ticker);
      status(null);
      if (!stop.signal.aborted) {
        messages.pop(); // the question got no answer
        throw error;
      }
      // Stopped with Ctrl-C. What was written so far is shown and stays in the conversation,
      // so "go on" works.
      const written = answer.trim();
      if (reasoned && !answer) stderr.write('\n');
      if (values.stream) stdout.write(answer ? '\n' : '');
      else if (written) stdout.write(`${written}\n`);
      note('Stopped.');
      if (written) messages.push({ role: 'assistant', content: written });
      else messages.pop();
    } finally {
      clearInterval(ticker);
      stop = undefined;
    }
  };

  const question = positionals.join(' ') || (stdin.isTTY ? '' : await text(stdin));
  if (question.trim()) {
    process.once('SIGINT', () => stop?.abort());
    await turn(question.trim());
    return;
  }
  if (!stdin.isTTY) throw new Error('nothing to ask: the input was empty');

  const reasoning = !canThink ? '' : think ? ', reasons before it answers' : ', reasoning off';
  note(`${model}${reasoning}. /new starts over, /bye leaves, Ctrl-C stops an answer.`);

  // Readline echoes what is typed. While the model works that would land in the middle of the
  // output, so readline writes through a tap that is shut for that time.
  let muted = false;
  const tap = new Writable({
    write(chunk, _encoding, done) {
      if (!muted) stdout.write(chunk);
      done();
    },
  });
  Object.defineProperty(tap, 'columns', { get: () => stdout.columns });
  stdout.on('resize', () => tap.emit('resize'));
  const rl = createInterface({ input: stdin, output: tap, prompt: 'you> ', terminal: true });

  let closed = false;
  let busy = false; // a message is being handled; what is typed meanwhile is dropped
  let pasted: string[] = []; // the lines of a message that may not be complete yet
  let settle: NodeJS.Timeout | undefined;
  let working: Promise<void> = Promise.resolve();

  const handle = async (said: string): Promise<void> => {
    if (/^\/(bye|exit|quit)$/.test(said)) {
      rl.close();
    } else if (said === '/new') {
      messages = [...start];
      note('New conversation.');
    } else if (/^\/[a-z]+$/.test(said)) {
      note(`${said} is not a command here. /new starts over, /bye leaves.`);
    } else {
      try {
        await turn(said);
      } catch (error) {
        if (!(error instanceof LlmError)) throw error;
        note(error.message);
      }
    }
  };

  const send = (): void => {
    // The last line of a pasted text has no line end yet: Enter sends all of it.
    if (rl.line) return;
    const said = pasted.join('\n').trim();
    pasted = [];
    if (!said) return rl.prompt();
    busy = true;
    muted = true;
    working = handle(said)
      .catch((error: unknown) => {
        stderr.write(`chat: ${error instanceof Error ? error.message : String(error)}\n`);
        process.exitCode = 1;
        rl.close();
      })
      .finally(() => {
        busy = false;
        if (closed) return;
        // Whatever was typed in the meantime is not the start of the next message.
        rl.write(null, { ctrl: true, name: 'u' });
        rl.write(null, { ctrl: true, name: 'k' });
        muted = false;
        rl.prompt();
      });
  };

  rl.on('line', (line) => {
    if (busy) return;
    pasted.push(line);
    clearTimeout(settle);
    settle = setTimeout(send, PASTE_MS);
  });
  // Ctrl-C stops the answer that is being worked on; at the prompt it leaves.
  rl.on('SIGINT', () => {
    if (stop) return stop.abort();
    stdout.write('\n');
    rl.close();
  });
  rl.on('close', () => {
    closed = true;
    clearTimeout(settle);
    stop?.abort();
  });
  rl.prompt();
  await once(rl, 'close');
  await working;
}

main().catch((error: unknown) => {
  status(null);
  stderr.write(`chat: ${error instanceof Error ? error.message : String(error)}\n`);
  process.exitCode = 1;
});
