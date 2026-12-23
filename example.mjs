// Ask the model from your own code. Start it first, in another terminal:  ./web
// Then:  node example.mjs
//
// ./web speaks the OpenAI API, so this is plain HTTP with nothing to install, and an OpenAI
// client library works the same way with the base URL http://localhost:9931/v1.
const url = process.env.LLAMA_URL ?? 'http://localhost:9931';

// The server lists its models, and every request has to name one. This takes the one that is
// loaded. A request that names another one makes the server switch to it.
const models = await fetch(`${url}/v1/models`)
  .then((response) => response.json())
  .catch(() => {
    throw new Error(`Can't reach the model at ${url}. Start it with ./web`);
  });
const running = (entry) => ['loaded', 'loading'].includes(entry.status?.value);
const model = (models.data.find(running) ?? models.data[0])?.id;
if (!model) throw new Error(`No model is loaded at ${url}. Start it with ./web`);

async function ask(messages, more = {}) {
  const response = await fetch(`${url}/v1/chat/completions`, {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ model, messages, ...more }),
  });
  if (!response.ok) throw new Error(`${response.status} from the model: ${await response.text()}`);
  const { choices } = await response.json();
  return choices[0].message.content;
}

// One question, one answer.
console.log(await ask([{ role: 'user', content: 'In one sentence: what is a WAV file?' }]));

// A conversation is the list of what was said so far.
console.log(
  await ask([
    { role: 'system', content: 'Answer in French.' },
    { role: 'user', content: 'Wish me a good day.' },
  ]),
);

// An answer as JSON that follows a schema, for code that reads the answer.
const notes = await ask(
  [{ role: 'user', content: 'Standup, 15 minutes. We talked about the release and two bugs.' }],
  {
    response_format: {
      type: 'json_schema',
      json_schema: {
        name: 'meeting',
        schema: {
          type: 'object',
          properties: {
            title: { type: 'string' },
            minutes: { type: 'integer' },
            topics: { type: 'array', items: { type: 'string' } },
          },
          required: ['title', 'minutes', 'topics'],
        },
      },
    },
  },
);
console.log(JSON.parse(notes));
