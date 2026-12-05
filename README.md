<div align="center">

<h1>Zynu-Codex</h1>

<p><strong>Codex, pointed at any provider. By Zynu.</strong></p>

<p>Same flags, same subcommands, same interactive UI as <code>codex</code>.<br>
It talks to OpenRouter, TokenHarbor, Coarena, Kenari, Crowllm, Logfare and Groq
instead of OpenAI.</p>

<p>
<a href="https://github.com/izynu"><img alt="Zynu on GitHub" src="https://img.shields.io/badge/github-izynu-161b22?style=flat-square&logo=github"></a>
<a href="https://github.com/izynu/Zynu-Codex/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/izynu/Zynu-Codex?style=flat-square&color=2ea043"></a>
<a href="#install"><img alt="Platforms" src="https://img.shields.io/badge/platform-linux%20%7C%20macos-555?style=flat-square"></a>
<a href="#providers"><img alt="Providers" src="https://img.shields.io/badge/providers-seven-555?style=flat-square"></a>
</p>

</div>

---

## What it is

A drop-in replacement for `codex`. Every flag and subcommand passes through untouched:

```bash
zynu-codex                                   # interactive session
zynu-codex exec "explain this function"      # non-interactive
zynu-codex resume --last                     # any codex subcommand works
zynu-codex mcp list                          # arguments pass through untouched
zynu-codex --dangerously-bypass-approvals-and-sandbox
```

The wrinkle is the wire. **Codex speaks only the OpenAI Responses API**
(`POST /v1/responses`). That is not the same API Claude Code speaks — Claude Code
uses Anthropic Messages — so Zynu-Claude's translation proxy does not carry over.
What does carry over is everything around it: one provider menu, one key per
provider, a model picker built from the provider's own catalogue, and a session
that is scoped to this process only.

```
  codex  ──OpenAI Responses /v1/responses──▶  provider  ──▶  the model you picked
  zynu-codex  (adds the route as -c overrides, then hands over)
```

There is no proxy, no daemon, no `~/.codex/config.toml` edit and no shell-profile
mutation. The route is passed as `-c key=value` overrides on this one invocation,
so a plain `codex` in another terminal is untouched and nothing has to be undone
when the session ends.

That is the whole design. It is a thinner tool than Zynu-Claude because Codex has
a seam Claude Code does not: providers are first-class configuration.

## Providers

Pick one from the menu when you run `zynu-codex`, or pin one with its shim.

| Provider | Key variable | Shim | Notes |
|---|---|---|---|
| OpenRouter | `OPENROUTER_API_KEY` | `zynu-openrouter` | largest catalogue, `:free` ids |
| TokenHarbor | `TOKENHARBOR_API_KEY` | `zynu-tokenharbor` | tiny catalogue, `:free` ids |
| Coarena | `COARENA_API_KEY` | `zynu-coarena` | priced catalogue, no free ids |
| Kenari | `KENARI_API_KEY` | `zynu-kenari` | |
| Crowllm | `CROWLLM_API_KEY` | `zynu-crowllm` | |
| Logfare | `LOGFARE_API_KEY` | `zynu-logfare` | |
| Groq | `GROQ_API_KEY` | `zynu-groq` | strict schema, fast |

Keys go in one file, `~/.config/zynu-codex/api-keys.env` (mode 600), or the
provider's conventional variable can be exported. `~/.config/zynu-claude/api-keys.env`
is read too, so a key already pasted for Zynu-Claude is not pasted twice. A key
typed at the prompt is cached per provider in `~/.local/share/zynu-codex/<provider>.key`.

### Why Numes and NVIDIA are absent

They serve `/chat/completions` and nothing else; both answer **404** on
`/v1/responses`, which is the only route Codex will call. Pointing Codex at them
fails on the first turn, so they are refused up front with a message saying to use
`zynu-claude` for those two. A menu entry that cannot work is worse than no entry.

Every provider listed above answered a real `POST /v1/responses` request when this
was written (2026-12-05). That is a property of the provider, and providers change:
if one starts answering 404, `zynu-codex` says so instead of starting a session
that dies on turn one.

### Free-only

`f` in the model picker toggles **free-only** (models priced $0 in and $0 out).
The preference is remembered across launches and providers. A provider with no free
tier (Coarena) would otherwise produce an empty list, so the wrapper names the
cheapest model and its price and asks
`start a session on the paid catalogue for THIS run only?`. Answering `y` proceeds
without changing the saved setting. Nothing is billed without that confirmation.

## Install

```bash
git clone https://github.com/izynu/Zynu-Codex.git
cd Zynu-Codex
./install.sh
```

It installs into `~/.local/bin`, adds that directory to your `PATH`, and records
what it placed in a manifest. `./install.sh --uninstall` removes exactly that.

Codex itself is a separate install: `npm install -g @openai/codex`. If it is not on
`PATH`, set `ZYNU_CODEX_BIN` to the binary.

Options:

```
./install.sh --dry-run            print every action, change nothing
./install.sh --uninstall          remove what this installer created
./install.sh --force              overwrite files you have hand-edited (still backs up)
./install.sh --no-rc              don't touch ~/.bashrc
./install.sh --skills-from DIR    also install SKILL.md directories from DIR
```

### Skills

Codex reads `SKILL.md` directories from `$CODEX_HOME/skills`, the same format
Claude Code uses — so a skill written for one works in the other. Nothing is
installed by default; you choose the set:

```bash
./install.sh --skills-from ~/Tools/Zynu-Claude/skills
```

A skill that already exists in `$CODEX_HOME/skills` is left alone, so re-running
never overwrites a copy you edited.

## What a run actually does

Six steps. Each exists because of something a provider does differently from
OpenAI.

**1. A key comes from the environment, the key cache, or a prompt.**
`ZYNU_CODEX_API_KEY` skips all three. A key typed at the prompt is cached in
`~/.local/share/zynu-codex/<provider>.key`, mode 600, so the prompt is a first-run
cost and not a per-session tax.

**2. The key is validated against the provider's own `/models`.**
A 200 there is not proof: several of these hosts serve `/models` publicly, with no
key at all. So one tiny `/responses` turn follows, using the **first row of the
catalogue just fetched** — not the provider default, which may not be on offer for
this key. `401`/`403` is a rejected key; `404` is a missing route and is named as
such; anything else proves the key got through.

**3. The catalogue is filtered to models that can drive Codex.**
A transcription model, an image model or one that cannot call tools answers prose
but cannot read a file or run a command. The filter is applied only when the
catalogue says enough to apply it, so a sparse catalogue is never emptied by a
guess. Free models sort first.

**4. A model is chosen, and the choice is remembered.**
The picker shows the model id, display name, context window and price per million
tokens. It defaults to last session's model when the catalogue still lists it.
`ZYNU_CODEX_MODEL` skips the picker entirely, which is what a script wants. An
explicit model is an override: it is taken even when free-only would hide it.

**5. A model catalog is written, so Codex stops guessing.**
Codex knows nothing about a third-party model id, and without help it says
`Model metadata for X not found. Defaulting to fallback metadata` on every launch.
`model_catalog_json` fixes that: one entry per catalogue row carrying
`context_window`, `max_context_window`, and the features Codex may use. The
context window is floored at 96k and capped at 1M.

**6. The route is handed over as `-c` overrides, then codex runs.**
`model_provider`, `model`, `model_providers.zynu.*`, `model_context_window`,
`model_catalog_json` and `model_instructions_file` are passed on the command line.
The key is never in argv: Codex is told the *name* of an environment variable
(`env_key`) and reads it from this process's environment.

## Details worth knowing

**The key is never on the command line.** `ps` cannot show it to another user.
Codex receives `env_key = "ZYNU_CODEX_ROUTE_KEY"` and reads the variable from the
environment of the process the wrapper started.

**Instructions are replaced.** Codex's shipped instructions are written for GPT —
they assume `apply_patch` freeform delivery and a unified exec tool that a
third-party model gets wrong. `model_instructions_file` points at a shorter,
provider-neutral prompt. `ZYNU_CODEX_NO_INSTRUCTIONS=1` keeps Codex's own.

**`wire_api = "chat"` is gone.** Codex 0.174 refuses to load a config that sets
it. Only `responses` is left. That is the single fact this whole tool is built
around.

**Nothing is written to `~/.codex/config.toml`.** The route lives in argv. This is
deliberate: a config edit is global state that outlives the session, and the point
of the wrapper is that a plain `codex` keeps working exactly as before.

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
| `ZYNU_CODEX_FREE_ONLY` | `1` for the $0 catalogue only, `0` for all of it |
| `ZYNU_CODEX_REACHABLE=1` | only offer models this key can actually use |
| `ZYNU_CODEX_REACHABLE_REFRESH=1` | re-probe instead of using the day cache |
| `ZYNU_CODEX_NO_PROVIDER_PICKER=1` | never show the provider menu |
| `ZYNU_CODEX_VERBOSE=1` | print the endpoint and notices |

## Testing

```bash
./tests/run-tests.sh
```

Sixty-odd assertions against a throwaway `$HOME`, a stub `codex` and a fake
provider on loopback. Nothing real is touched and no key is needed.

The suite covers the provider table (including the Numes/NVIDIA refusal), the
`-c` routing block, the generated catalog, credential handling, key caching,
free-only, price formatting, and a full install/uninstall round trip.

## Updating

`zynu-codex` fast-forwards its own checkout in the background, once an hour,
detached, so it can never delay a session. It refuses a dirty checkout and a
diverged branch.

```bash
./update.sh            # do it now, in the foreground
./update.sh --check    # is there an update?
```

## Licence

See [LICENSE](LICENSE).
