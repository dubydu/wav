# wav

Chat with a model that runs on this machine, from the terminal and from code.
[Ollama](https://ollama.com) runs the model. The code is TypeScript on Node and needs no packages
to run.

The model is one setting. It starts out as `qwen4-fable`; another model is one command away, see
[Another model](#another-model).

## Start

```bash
./setup.sh    # once: installs Ollama and Node if they are missing, and fetches the model
./chat        # a conversation in the terminal
```

`setup.sh` needs no sudo. It puts Ollama in `~/.local/ollama`, Node in `~/.local/node`, and links
`ollama`, `node`, `npm` and `npx` into `~/.local/bin`. What is already installed is left alone.

## Chat

```bash
./chat                           # a conversation
./chat "why is the sky blue?"    # one answer
echo "why is the sky blue?" | ./chat    # the same, from a pipe
```

| Option | What it does |
|---|---|
| `-m, --model <name>` | another model than `MODEL` in `config.env`, for this run |
| `-s, --system <text>` | instructions the model follows for the whole conversation |
| `--no-think` | answer straight away, without reasoning first |
| `--stream` | print the answer while it is being written, not when it is complete |
| `--show-thinking` | print the model's reasoning as well |

In a conversation, `/new` starts over, `/bye` or Ctrl-D leaves, and Ctrl-C stops an answer that is
being worked on.

- **One answer, when it is ready.** While the model works, one line says what it is doing
  (`thinking… 12s`, then `writing… 240 words`). The answer is printed when it is complete; the
  reasoning is never printed unless you ask for it.
- **A pasted text is one message**, however many lines it has. What you type while the model is
  working is ignored.
- **A stuck model is stopped.** A local model sometimes starts repeating the same few lines and
  would go on until its context is full, which takes minutes. The chat notices, stops it, and
  ends the answer where the repetition began. From code, `chat()` does the same and sets
  `reply.repeated`; `allowRepeats: true` turns that off.

The answer goes to stdout and everything else to stderr, so `./chat "..." > file` saves the
answer alone.

## Another model

```bash
./setup.sh gemma3:12b     # fetch it and make it the project's model
./chat -m gemma3:12b      # or try a model for one run, without switching
```

`setup.sh <name>` fetches the model if Ollama doesn't have it, then writes its name to `MODEL` in
`config.env`. The name is one from [ollama.com/library](https://ollama.com/library), or
`hf.co/<user>/<repo>:<quant>` for a GGUF file on Hugging Face.

Nothing in `src/` is written for one model:

- **Reasoning:** Ollama says whether a model can reason before it answers. Only such a model is
  asked to, so `THINK=true` is harmless for the others.
- **`<think>` tags:** a model that writes its reasoning into the answer itself, between `<think>`
  tags, gets it separated out here.
- **Context size:** `NUM_CTX` applies to whatever model is set. A bigger model may need a smaller
  value to fit the GPU.

A model that needs more than a pull gets a recipe: a script `models/<name>.sh`, which `setup.sh`
runs instead of pulling. `models/qwen4-fable.sh` is one (that model is two downloads that have to
be joined), and its header says what a recipe has to do.

`ollama list` shows the models on this machine, and `ollama rm <name>` deletes one.

## From code

```ts
import { ask, chat } from './src/llm.ts';

const answer = await ask('In one sentence: what is a WAV file?');

const reply = await chat([{ role: 'user', content: 'Count to five.' }], {
  onPiece: (piece) => process.stdout.write(piece.text), // each bit as it arrives
});
```

`src/example.ts` shows three uses: one answer, an answer as it is written, and an answer as JSON
that follows a schema. Run it with `npm run example`. `chat()` also takes `model`, `think`,
`temperature`, `maxTokens`, `tools` and `signal`; `src/llm.ts` lists them.

From another language, call Ollama directly at `http://127.0.0.1:11434`: its own API is
`POST /api/chat`, and `/v1/chat/completions` speaks the OpenAI format for libraries that expect it.

## Settings

All in `config.env`. A variable set in the environment wins, for example `MODEL=gemma3:12b ./chat`.

| Variable | Starts as | What it is |
|---|---|---|
| `MODEL` | `qwen4-fable` | the model, by its name in Ollama |
| `NUM_CTX` | `16384` | how much text the model keeps in mind at once, in tokens (about 3 characters each) |
| `THINK` | `true` | let a model that can reason do so before it answers |
| `OLLAMA_ADDR` | `127.0.0.1:11434` | where the Ollama server listens |

## The model server

```bash
./server status    # is it running, and which model is loaded
./server stop      # stop it and free the GPU
./server start
```

`./chat` and `npm run example` start the server when it isn't running, and it stays up afterwards.
A model stays loaded for 30 minutes after its last answer; `qwen4-fable` holds about 13 GB of GPU
memory while it is.

If an Ollama server is already running on the machine, started by another project or as a system
service, this project uses that one and `./server stop` leaves it alone. Two projects that share a
model should also share `NUM_CTX`: with different values Ollama reloads the model every time they
take turns.

## Checks

```bash
npm test             # the client and the settings, without Ollama
npm run typecheck
```

## Layout

| Path | What it is |
|---|---|
| `config.env` | the settings |
| `setup.sh` | installs Ollama and Node, fetches a model |
| `server`, `chat` | the commands above |
| `lib.sh` | what the shell scripts share: the settings and the download helper |
| `models/` | recipes for models that need more than a pull |
| `src/llm.ts` | the client: `chat()`, `ask()`, `capabilities()` |
| `src/chat.ts` | the terminal chat |
| `src/config.ts` | reads `config.env` |
| `src/example.ts` | calling the model from code |
| `test/` | tests for the client and the settings |
| `logs/`, `run/` | the server's log and process id, when it was started from here |

Packages installed with `npm install -g` land in `~/.local/node/current`; add
`~/.local/node/current/bin` to your `PATH` if you want their commands.
