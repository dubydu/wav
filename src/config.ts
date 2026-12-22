// The project's settings: config.env, with the environment on top of it.
import { readFileSync } from 'node:fs';

export type Config = {
  model: string; // the model's name in Ollama
  numCtx: number; // how much the model keeps in mind at once, in tokens
  think: boolean; // let a model that can reason do so before it answers
  ollamaUrl: string; // where the Ollama server is
};

// The file holds NAME=value lines; every other line is a comment. A variable that is set in the
// environment wins over the file, the same as in lib.sh.
export function parseConfig(text: string, env: Record<string, string | undefined> = {}): Config {
  const file: Record<string, string> = {};
  for (const line of text.split('\n')) {
    const found = /^([A-Z_]+)=(.*)$/.exec(line);
    if (found) file[found[1]!] = found[2]!.trim();
  }
  const get = (name: string): string => {
    const value = env[name] ?? file[name];
    if (!value) throw new Error(`${name} is missing from config.env`);
    return value;
  };

  const numCtx = Number(get('NUM_CTX'));
  if (!Number.isInteger(numCtx) || numCtx <= 0) throw new Error(`NUM_CTX must be a whole number of tokens, not "${get('NUM_CTX')}"`);
  const think = (env.THINK ?? file.THINK ?? 'true').toLowerCase();
  if (think !== 'true' && think !== 'false') throw new Error(`THINK must be true or false, not "${think}"`);
  return { model: get('MODEL'), numCtx, think: think === 'true', ollamaUrl: `http://${get('OLLAMA_ADDR')}` };
}

let loaded: Config | undefined;

// Read on first use, so that a mistake in config.env is reported where the caller can catch it.
export function config(): Config {
  loaded ??= parseConfig(readFileSync(new URL('../config.env', import.meta.url), 'utf8'), process.env);
  return loaded;
}
