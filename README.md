# wav

Run a local LLM on your own GPU and chat with it in the terminal, in the browser, or from code.

It is a thin layer over [llama](https://llama.app), llama.cpp's own command: model recipes, one
settings file, and three short scripts that start llama with them. It starts out with
`qwen4-fable`, a 35B coding model that fits a 16 GB GPU.

## Benchmark

What each model wrote for the same prompt, running live. The full list is at
[dubydu.github.io/llms](https://dubydu.github.io/llms/).

- Qwen4-35B-A3B Fable-5 Coding Distilled [demo](https://dubydu.github.io/llms/qwen4-fable-q4/)
- Qwen4-35B-A3B [demo](https://dubydu.github.io/llms/qwen4-q8/)
- Inkling 2 Mini [demo](https://dubydu.github.io/llms/inkling2-mini/)

## What you need

- Linux with bash and curl. It was written and tried on Ubuntu.
- 33.5 GB of disk for the model it starts out with.
- A GPU with 16 GB of memory for the speeds quoted here (55 to 60 tokens a second on an NVIDIA
  RTX 5060 Ti). With less, llama runs what doesn't fit from system RAM, slower.
- For web search and the browser in the browser chat: Python 3 with its venv module, Node, and
  Google Chrome or Chromium from snap. Without them, set `MCP=` in `config.env`.

## Start

```bash
git clone https://github.com/dubydu/wav.git
cd wav
./setup.sh    # once, no sudo: installs llama, fetches the model, installs the web helpers
./chat        # chat in the terminal
./web         # chat in the browser at http://localhost:9931, and an API for your code
```

`./chat` and `./web` each load the model, so close one before you start the other.

## Terminal chat

```bash
./chat                        # a conversation
./chat -st -p "a question"    # one answer, then back to the shell
./chat -rea off               # answer straight away, without reasoning first
```

Enter starts a new line and Ctrl-D sends. Ctrl-C stops an answer. `/clear` forgets the
conversation, `/regen` answers again, `/read <file>` adds a file and `/exit` leaves.

Whatever comes after `./chat` goes to `llama cli` unchanged and wins over `config.env`;
`llama cli --help` lists the options.

## Browser chat

`./web` serves llama's own page ([what it can do](https://llama.app/docs/webui)). There the
model can also:

- **Be switched.** Click the model's name beside the message box to pick any model build that is
  on disk. llama stops the running model before it starts the next, so one runs at a time.
- **Work with files.** Click **Set working directory**, pick a folder, and ask. The page asks
  before each use. Which tools the model gets is `TOOLS` in `config.env`; running shell commands
  is left out.
- **Search the web and use a browser**, through the two helper programs that `mcp.json` lists:
  `duckduckgo-mcp-server` and Microsoft's `@playwright/mcp`. The browser has a profile of its
  own, so the model is not signed in anywhere you are.

Things to know:

- The working directory is not a fence. The model can name any file you can reach, so read what
  it asks for before you allow it.
- Text on a web page can be written as instructions for the model. Keep the permission mode on
  **Auto** while it is on the web.
- The browser tool `browser_run_code_unsafe` runs any script the model writes. Turn it off under
  **+**, **Tools** unless you want it.
- The server listens on this machine only and refuses requests from other websites.

## From code

While `./web` runs, the model answers at `http://localhost:9931/v1` in the OpenAI format, so an
OpenAI client library works with that base URL. `node example.mjs` does it with plain HTTP: one
answer, an answer under instructions, and an answer as JSON that follows a schema.

## Models

| Name | What it is | Download | On a 16 GB GPU |
|---|---|---|---|
| `qwen4-fable` | [Qwen4-35B-A3B Fable-5 Coding Distilled](https://huggingface.co/banyohavlusu23/Qwen4-35B-A3B-Fable-5-Coding-Distilled-GGUF), 4-bit | 33.5 GB | 55 to 60 tokens a second |
| `qwen4` | [Qwen4-35B-A3B](https://huggingface.co/Qwen/Qwen4-35B-A3B) as Qwen released it, 6-bit | 51.0 GB | 46 tokens a second, and it reasons much longer |
| `inkling2-mini` | [Inkling 2 Mini](https://huggingface.co/thinkingmachines/Inkling-2-Mini), Thinking Machines Lab's 26B model for text and pictures, 4-bit | 18.0 GB | 28 tokens a second, or 39 with `CTX=65536` |

```bash
./setup.sh qwen4                                     # fetch it and make it the project's model
MODEL=qwen4 ./setup.sh                               # fetch it and leave the project's model as it is
MODEL=qwen4 ./chat                                   # use it for one run
./setup.sh Qwen/Qwen2.5-0.5B-Instruct-GGUF:Q4_K_M    # any Hugging Face repo of GGUF files
MODEL=/path/to/a-model.gguf ./chat                   # or a .gguf file
```

A model that needs more than one file, or settings of its own, gets a recipe in `models/`. A
recipe's header lists its other builds and the measurements behind its default. Its downloads
are pinned to a commit, checked against their checksums, and kept in `~/.local/share/wav/models`.

## Settings

All in `config.env`. A variable set in the environment wins, for example `CTX=8192 ./chat`.

| Variable | Starts as | What it is |
|---|---|---|
| `MODEL` | `qwen4-fable` | the model: a name from `models/`, a Hugging Face repo, or a `.gguf` file |
| `CTX` | `131072` | how many tokens the model keeps in mind at once; more takes more memory |
| `THINK_BUDGET` | `8192` | the most tokens the model may spend reasoning; `-1` is no limit, `0` is no reasoning |
| `NO_REPEATS` | `on` | keeps the model from writing the same lines over and over |
| `MULTILINE` | `on` | in `./chat`, Enter starts a new line and Ctrl-D sends; with `off`, Enter sends |
| `TOOLS` | the five file tools | in `./web`, what the model may do with files; empty for none |
| `MCP` | `mcp.json` | in `./web`, the file that lists the helper programs; empty for none |

`THINK_BUDGET` and `NO_REPEATS` are there because a local model sometimes goes in circles until
its context is full.

If another program holds the GPU, llama puts what doesn't fit on the CPU and answers several
times slower. `./chat` and `./web` print a note when they see that.
