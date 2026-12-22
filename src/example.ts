// Calling the model from code. Run it with:  npm run example
import { ask, chat } from './llm.ts';

// 1. One question, one answer.
console.log(await ask('In one sentence: what is a WAV file?'));

// 2. The answer as it is being written, piece by piece.
const reply = await chat([{ role: 'user', content: 'Count from 1 to 5, one number a line.' }], {
  onPiece: (piece) => {
    if (piece.kind === 'answer') process.stdout.write(piece.text);
  },
});
console.log(`\n(${reply.stats.replyTokens} tokens, ${Math.round(reply.stats.tokensPerSecond)} a second)`);

// 3. An answer that code can read: the reply has to follow this JSON schema.
type Recording = { title: string; minutes: number; topics: string[] };
const recording = JSON.parse(
  await ask('Describe this recording as data: "Team standup, about a quarter of an hour. We covered the release and two bugs."', {
    think: false,
    format: {
      type: 'object',
      properties: {
        title: { type: 'string' },
        minutes: { type: 'integer' },
        topics: { type: 'array', items: { type: 'string' } },
      },
      required: ['title', 'minutes', 'topics'],
    },
  }),
) as Recording;
console.log(recording);
