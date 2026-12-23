# wav

Chat with a model that runs on this machine: in the terminal, in the browser, and from code.

The chat, the browser page and the API are all [llama](https://llama.app), llama.cpp's own
command. This project is the model, its settings, and three short scripts that start llama with
them.

The model is one setting. It starts out as `qwen4-fable`, a 35B coding model that fits a 16 GB
GPU; another model is one command away, see [Another model](#another-model).

What the two models here wrote for the same prompt, running live:
[dubydu.github.io/llms](https://dubydu.github.io/llms/).

## What you need

- Linux with bash and curl. It was written and tried on Ubuntu.
- 33.5 GB of disk for the model it starts out with, which is two downloads.
- A GPU with 16 GB of memory for the speeds quoted here: 55 to 60 tokens a second on an NVIDIA
  RTX 5060 Ti. With less, llama runs what doesn't fit from system RAM, slower.
- For the browser chat's [web search and browser](#web-search-and-a-browser): Python 3 with its
  venv module, Node, and Google Chrome or Chromium from snap. Without them, set `MCP=` in
  `config.env` and everything else works.

## Start

```bash
git clone https://github.com/dubydu/wav.git
cd wav
./setup.sh    # once: installs llama if it is missing, fetches the model, installs the web helpers
./chat        # a conversation in the terminal
```

`setup.sh` needs no sudo. It installs llama with llama's own installer, which puts the one
program in `~/.local/bin/llama`. `llama update` gets a newer version later. The two helper
programs for [web search and a browser](#web-search-and-a-browser) go to
`~/.local/share/wav/helpers`; they need Python 3 and Node.

## Chat in the terminal

```bash
./chat                        # a conversation
./chat -st -p "a question"    # one answer, then back to the shell
./chat -st -f prompt.txt      # the same, with the question in a file
./chat -rea off               # answer straight away, without reasoning first
```

In a conversation:

| Key or command | What it does |
|---|---|
| Enter | starts a new line in your message |
| Ctrl-D | sends your message; on an empty line it leaves the chat |
| Ctrl-C | stops the answer that is being written; at the prompt it leaves the chat |
| `/clear` | forgets the conversation so far |
| `/regen` | answers the last message again |
| `/read <file>` | adds a text file to your message |
| `/exit` | leaves the chat |

A command is sent like a message, with Ctrl-D.

The model's reasoning is printed between `[Start thinking]` and `[End thinking]`, and the answer
follows it.

Whatever comes after `./chat` goes to `llama cli` unchanged and wins over `config.env`, so every
option in `llama cli --help` works: `./chat -c 8192`, `./chat --temp 0.2`,
`./chat --reasoning-effort low`, `./chat -sys "Answer in French."`.

## Chat in the browser

```bash
./web    # then open http://localhost:9931 ; Ctrl-C stops it
```

This is llama's own page ([what it can do](https://llama.app/docs/webui)): conversations that are
kept, the reasoning folded away, files to attach, a preview of HTML the model writes.

The page starts on the model from `config.env`. To switch, click the model's name beside the
message box: the list has every model build that is on disk. Pick one, and llama stops the model
that is running and then starts that one, so only one model runs at a time. A switch took 7 to
19 seconds on a 16 GB GPU.

`./chat` and `./web` each load the model, and the GPU holds it once. Close one before you start
the other.

### Files and folders

In the browser chat the model can read, search, create and change files on this machine. The
terminal chat can't: there, `/read <file>` puts a file into the conversation, and that is all.

1. Under the message box, click **Set working directory** and pick a folder, for example
   `Downloads`.
2. Ask for what you want, for example "save that page as ocean.html".
3. The page asks **Allow use of write_file?** Click **Allow once**. The file is then in the
   folder you picked.

Next to the model's name, **Auto** sets how often it asks: before each tool call unless you
chose "always allow" for that tool, before every call, or never ("Bypass permissions").

The folder you pick is where the model works, but it is not a fence: with these tools it can
name any file you can reach, so read what it asks for before you allow it. Which tools it gets
is `TOOLS` in `config.env`. `exec_shell_command`, which runs any command as you, is left out;
an empty `TOOLS=` turns them all off. The server listens on this machine only and refuses
requests that come from other websites.

### Web search and a browser

In the browser chat the model can also search the web and open pages in a browser, so it can
look something up, or load a page it wrote and read the errors itself. Ask in plain words:
"search the web for ...", "open ocean.html from Downloads in the browser and tell me what the
console says".

llama gets such extra tools from helper programs, called MCP servers, that it starts itself.
`mcp.json` lists two, and `./setup.sh` installs them:

| Helper | What the model gets | Where it is from |
|---|---|---|
| `duckduckgo` | search DuckDuckGo, and read a web page as plain text | `duckduckgo-mcp-server` on PyPI; no account or key |
| `playwright` | a browser window of its own: open a page or a local file, click, type, read the page and its console | `@playwright/mcp` on npm, by Microsoft |

The browser is Google Chrome when it is installed, and otherwise the Chromium that Ubuntu
installs with snap. Either way it runs with a profile of its own, so the model is not signed in
anywhere you are. Its window opens the first time the model uses it; add `--headless` after
`--allow-unrestricted-file-access` in `mcp.json` to keep it out of sight.

Things to know:

- **A web page can talk the model into things.** What a search or a page returns goes straight
  to the model, and text on a page can be written as instructions for it. With the file tools on
  as well, that could end in a private file being read and sent out through the browser. Keep
  the permission mode on **Auto** while the model is on the web, and read what it asks to do.
- **One browser tool runs code on this machine.** `browser_run_code_unsafe` runs any script the
  model writes, the same as a shell command. Click **+** beside the message box, then **Tools**:
  each helper has a switch, and the arrow beside its name opens the list of its tools. Turn that
  one off unless you want it.
- **They take room.** The browser helper alone describes 25 tools to the model, roughly 6,000
  tokens of the context (`CTX`) before the conversation starts, and a big web page read through
  the browser takes far more. For reading, the search helper's page reader is much lighter.
  Switch off what you don't use under **+**, **Tools**, or drop a helper from `mcp.json`.
- **Which browser.** The helper finds Google Chrome by itself. Without Chrome, `mcp.json`
  points it at snap's Chromium (`/snap/bin/chromium`), which can only keep its profile under
  `~/snap/chromium`. For any other browser, change those two options.

`mcp.json` is in the format that Cursor and other apps use, so a helper's own instructions
("add this to your MCP config") work here as they are. An empty `MCP=` in `config.env` turns
the helpers off. A newer version of a helper: change its number in `setup.sh` and run it again.

## From code

While `./web` runs, the model answers at `http://localhost:9931/v1` in the OpenAI format, so an
OpenAI client library works with that base URL. `example.mjs` does it with plain HTTP and
nothing to install:

```bash
node example.mjs    # one answer, an answer under instructions, an answer as JSON that follows a schema
```

Every request names the model. `example.mjs` asks the server which one it has loaded. A request
that names another model from the page's list makes the server switch to it, as the page does.

## Another model

```bash
./setup.sh Qwen/Qwen2.5-0.5B-Instruct-GGUF:Q4_K_M    # fetch it (a small one, 0.4 GB) and make it the project's model
MODEL=/path/to/a-model.gguf ./chat                   # or try a model for one run, without switching
```

`MODEL` in `config.env` is one of:

| `MODEL` | Meaning |
|---|---|
| a name from `models/` | a model with a recipe here: `qwen4-fable` or `qwen4` |
| `user/repo` or `user/repo:quant` | a [Hugging Face repo of GGUF files](https://huggingface.co/models?library=gguf); llama downloads it into the Hugging Face cache (`llama cli -cl` lists what is there) |
| the full path of a `.gguf` file | that file |

`setup.sh <model>` fetches the model and writes it to `config.env`. If the fetch fails,
`config.env` stays as it was.

`MODEL` is the model that `./chat` talks to and that `./web` starts on. The list in the browser
chat has more: every build that is on disk of every model in `models/`.

The settings in `config.env` apply to whichever model is set, and in `./web` to every model in
the list. A model that needs more than one file, or settings of its own, gets a recipe: a file
`models/<name>.sh`. `models/qwen4-fable.sh` is one, and its header says what a recipe has to
set. That model is two downloads (22.0 GB and 11.5 GB), which `setup.sh` checks against their
checksums and keeps in `~/.local/share/wav/models`.

`models/qwen4.sh` is the other: [Qwen4-35B-A3B](https://huggingface.co/Qwen/Qwen4-35B-A3B) as
Qwen released it, the model that `qwen4-fable` was fine-tuned from. Its 6-bit build is two
downloads (29.2 GB and 21.8 GB). It is slower than `qwen4-fable` (46 tokens a second against 60
on a 16 GB GPU) and reasons much longer before it answers. The recipe's header has the other
builds and the measurements.

```bash
MODEL=qwen4 ./setup.sh    # fetch it, and leave the project's model as it is
MODEL=qwen4 ./chat        # talk to it for one run
./setup.sh qwen4          # or make it the project's model
```

## Settings

All in `config.env`. A variable set in the environment wins, for example `CTX=8192 ./chat`.

| Variable | Starts as | What it is |
|---|---|---|
| `MODEL` | `qwen4-fable` | the model, see above |
| `CTX` | `131072` | how much text the model keeps in mind at once, in tokens (about 3 characters each): the conversation so far plus the answer it is writing. A bigger value takes more memory, and on a GPU the model already fills, answers get slower |
| `THINK_BUDGET` | `8192` | the most tokens the model may spend reasoning before it has to start its answer; `-1` is no limit, `0` is no reasoning |
| `NO_REPEATS` | `on` | keep the model from writing the same lines over and over |
| `MULTILINE` | `on` | in `./chat`, Enter starts a new line and Ctrl-D sends; with `off`, Enter sends |
| `TOOLS` | the five file tools | in `./web`, what the model may do with files: read, search, create, change; empty for none |
| `MCP` | `mcp.json` | in `./web`, the file that lists the helper programs for web search and the browser; empty for none |

`THINK_BUDGET` and `NO_REPEATS` are there because a local model sometimes goes in circles: it
repeats the same few lines, in its reasoning or in its answer, until its context is full, which
takes minutes. The budget ends reasoning that runs on. `NO_REPEATS` makes a word-for-word repeat
of the last few lines less likely the longer it runs, and leaves everything else alone; turn it
off for a task that is meant to repeat, such as "print this line 200 times". Neither makes the
model more capable. When an answer goes wrong anyway, Ctrl-C stops it, and `/regen` tries again.

`MULTILINE=on` is what makes a pasted text of many lines one message. With `off`, llama sends a
pasted text line by line, each line as a message of its own.

## The GPU

`qwen4-fable` takes about 15 GB of GPU memory while `./chat` or `./web` runs, and gives it back
when they stop. If another program holds the GPU at that moment (an Ollama server with a model
loaded, for example), llama puts what doesn't fit on the CPU and answers several times slower.
`./chat` and `./web` print a note when they see that. `nvidia-smi` shows who holds the memory.

## Layout

| Path | What it is |
|---|---|
| `config.env` | the settings |
| `setup.sh` | installs llama, fetches a model, installs the helper programs |
| `chat`, `web` | start llama's terminal chat and llama's server with the settings |
| `lib.sh` | what the scripts share: reading the settings, and the options llama is started with |
| `models/` | recipes for models that need more than a name |
| `mcp.json` | the helper programs that give the model web search and a browser in `./web` |
| `example.mjs` | calling the model from code |
