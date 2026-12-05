# Zynu-Codex

Codex, pointed at any provider. By Zynu.

Same flags, same subcommands, same interactive UI as `codex`. It talks to OpenRouter, TokenHarbor, Coarena, Kenari, Crowllm, Logfare, Groq, NVIDIA, TryFlama, Apinex, and WandB instead of OpenAI.

## What it is

A drop-in replacement for `codex`. Every flag and subcommand passes through untouched:

```bash
zynu-codex                                   # interactive session
zynu-codex exec "explain this function"      # non-interactive
zynu-codex resume --last                     # any codex subcommand works
zynu-codex mcp list                          # arguments pass through untouched
```

The wrinkle is the wire. **Codex speaks only the OpenAI Responses API** (`POST /v1/responses`). That is not the same API Claude Code speaks — Claude Code uses Anthropic Messages — so Zynu-Claude's translation proxy does not carry over. What does carry over is everything around it: one provider menu, one key per provider, a model picker built from the provider's own catalogue, and a session that is scoped to this process only.

```
  codex  ──OpenAI Responses /v1/responses──▶  provider  ──▶  the model you picked
  zynu-codex  (adds the route as -c overrides, then hands over)
```

There is no proxy, no daemon, no `~/.codex/config.toml` edit and no shell-profile mutation. The route is passed as `-c key=value` overrides on this one invocation, so a plain `codex` in another terminal is untouched and nothing has to be undone when the session ends.

## Providers

Pick one from the menu when you run `zynu-codex`, or pin one with its shim.

| Provider | Key variable | Shim | Type | Notes |
|---|---|---|---|---|
| OpenRouter | `OPENROUTER_API_KEY` | `zynu-openrouter` | native | largest catalogue, `:free` ids |
| TokenHarbor | `TOKENHARBOR_API_KEY` | `zynu-tokenharbor` | native | tiny catalogue, `:free` ids |
| Coarena | `COARENA_API_KEY` | `zynu-coarena` | native | priced catalogue, no free ids |
| Kenari | `KENARI_API_KEY` | `zynu-kenari` | native | |
| Crowllm | `CROWLLM_API_KEY` | `zynu-crowllm` | native | |
| Logfare | `LOGFARE_API_KEY` | `zynu-logfare` | anthropic | Anthropic Messages → Responses proxy |
| Groq | `GROQ_API_KEY` | `zynu-groq` | native | strict schema, fast |
| NVIDIA | `NVIDIA_API_KEY` | — | proxy | via LiteLLM + wrapper (ports 4011/4012) |
| TryFlama | `TRYFLAMA_API_KEY` | — | anthropic | Anthropic Messages → Responses proxy + wrapper |
| Apinex | `APINEX_API_KEY` | — | proxy | Chat Completions → Responses proxy + wrapper |
| WandB | `WANDB_API_KEY` | — | proxy | Chat Completions → Responses proxy + wrapper |
| All Free | `OPENROUTER_API_KEY` | — | native | aggregates free models from all providers |

### Provider Types

- **native** — serves POST `/v1/responses` directly (no proxy needed)
- **proxy** — serves OpenAI Chat Completions; needs Responses→Chat proxy with 429/5xx retry absorption
- **anthropic** — serves Anthropic Messages; needs Responses→Anthropic proxy with 429/5xx retry absorption

### NVIDIA

NVIDIA NIM only serves Chat Completions. The route goes through a LiteLLM translation stack:

```
Codex (Responses) ──▶ wrapper :4012 ──▶ LiteLLM :4011 ──▶ NVIDIA API
```

The wrapper absorbs 429/5xx retries and supplies its own NVIDIA key upstream, so Codex only needs `NVIDIA_API_KEY` in the environment.

### All Free Models

The `all-free` pseudo-provider aggregates free models from OpenRouter, TokenHarbor, Coarena, Kenari, Crowllm, Logfare, and Groq. It uses the OpenRouter key to query each provider and prefixes model IDs with the provider name (e.g., `openrouter/anthropic/claude-3.5-sonnet:free`).

## Free-only

Free-only is **always on** (zim-codex style). The model picker shows only models priced $0 in and $0 out. This is not a toggle — it is the default and only mode.

## Reasoning Effort

Select reasoning effort level (minimal, low, medium, high, max, ultra) plus an **Ultra Code** toggle that enhances the system prompt with additional reasoning instructions.

## Install

```bash
git clone https://github.com/izynu/Zynu-Codex.git
cd Zynu-Codex
./install.sh
```

It installs into `~/.local/bin`, adds that directory to your `PATH`, and records what it placed in a manifest. `./install.sh --dry-run` prints every action without changes.

Codex itself is a separate install: `npm install -g @openai/codex`. If it is not on `PATH`, set `ZYNU_CODEX_BIN` to the binary.

Options:

```
./install.sh --dry-run            print every action, change nothing
./install.sh --no-rc              skip shell rc updates
./install.sh --skills-from DIR    install skills from another repo
ZYNU_CODEX_AUTO_INSTALL=1         auto-install missing requirements
```

### Requirements (auto-installed if missing)

- `codex` — the Codex CLI
- `curl` — HTTP client
- `python3` — 3.8+ for catalogue parsing
- `litellm` — for NVIDIA model mapping
- `uvicorn` — ASGI server for proxy wrappers
- `fastapi` — framework for proxy wrappers
- `httpx` — async HTTP client
- `curl_cffi` — browser-like TLS for TryFlama

## Uninstall

```bash
./uninstall.sh [--force] [--dry-run] [--keep-state]
```

Removes wrappers, shims, proxies, state directory, shell RC lines, and environment.d config.

## Update

```bash
./update.sh [--check] [--dry-run] [--force]
```

Fast-forwards the git checkout and re-runs install.sh. Background self-updater runs once an hour.

## Environment

| Variable | Effect |
|---|---|
| `ZYNU_CODEX_PROVIDER` | provider to use; skips the menu |
| `ZYNU_CODEX_API_KEY` | key to use; skips the prompt and the cache |
| `ZYNU_CODEX_MODEL` | model id; skips the picker |
| `ZYNU_CODEX_BASE_URL` | API root (default depends on the provider) |
| `ZYNU_CODEX_BIN` | codex binary (default: `codex` on PATH) |
| `ZYNU_CODEX_STATE_DIR` | key cache, last pick, catalogs, overlays |
| `ZYNU_CODEX_NO_UPDATE=1` | never auto-update |
| `ZYNU_CODEX_NO_CATALOG=1` | don't hand Codex a generated model catalog |
| `ZYNU_CODEX_NO_INSTRUCTIONS=1` | keep Codex's own instructions |
| `ZYNU_CODEX_VERBOSE=1` | print the endpoint and notices |
| `ZYNU_CODEX_EFFORT` | reasoning effort (minimal, low, medium, high, max, ultra) |
| `ZYNU_CODEX_ULTRA_CODE=1` | enable Ultra Code enhanced prompt |

## Testing

```bash
./tests/run-tests.sh
```

67 assertions against a throwaway `$HOME`, a stub `codex` and a fake provider on loopback. Nothing real is touched and no key is needed.

## Architecture

Each provider has its own isolated proxy/wrapper stack — no shared or intersecting proxies. Configuration is environment-driven via `ZYNU_CODEX_*` variables. No global config file is modified.

## License

MIT — see [LICENSE](LICENSE).
