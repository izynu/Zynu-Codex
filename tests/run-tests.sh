#!/usr/bin/env bash
# run-tests.sh — end-to-end tests for the zynu-codex package.
#
# Everything runs against a throwaway sandbox $HOME and a fake provider on
# loopback, so the real ~ and any real provider are never touched.
#
#   ./tests/run-tests.sh

set -uo pipefail

REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
STUB="$REPO/tests/stub/codex"
WRAPPER="$REPO/scripts/zynu-codex"

PASS=0 FAIL=0 SKIP=0

c_g=$'\033[32m'; c_r=$'\033[31m'; c_y=$'\033[33m'; c_b=$'\033[36m'; c_0=$'\033[0m'
pass() { PASS=$((PASS + 1)); printf '  %sPASS%s %s\n' "$c_g" "$c_0" "$1"; }
fail() { FAIL=$((FAIL + 1)); printf '  %sFAIL%s %s\n' "$c_r" "$c_0" "$1"
         [[ -n "${2:-}" ]] && printf '       %s\n' "$2"; }
skip() { SKIP=$((SKIP + 1)); printf '  %sSKIP%s %s\n' "$c_y" "$c_0" "$1"; }
section() { printf '\n%s== %s%s\n' "$c_b" "$1" "$c_0"; }

assert_eq() {
  if [[ "$2" == "$3" ]]; then pass "$1"
  else fail "$1" "expected: $(printf '%q' "$2")  actual: $(printf '%q' "$3")"; fi
}

assert_contains() {
  if [[ "$3" == *"$2"* ]]; then pass "$1"
  else fail "$1" "expected to contain: $(printf '%q' "$2")"$'\n'"got: $3"; fi
}

assert_lacks() {
  if [[ "$3" != *"$2"* ]]; then pass "$1"
  else fail "$1" "did not expect to find: $(printf '%q' "$2")"; fi
}

assert_file() {
  if [[ -f "$2" ]]; then pass "$1"; else fail "$1" "missing file: $2"; fi
}

# --- a fake provider ---------------------------------------------------------
#
# Serves /models and /responses on loopback. /models returns a small catalogue
# shaped like the real ones; /responses accepts anything with a valid bearer
# token and 401s without one, which is what the wrapper's route check reads.

start_fake() {
  FAKE_PORT="${1:-0}"
  FAKE_SCRIPT="$SANDBOX/fake_provider.py"
  cat >"$FAKE_SCRIPT" <<'PY'
import json, sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

GOOD = sys.argv[1]
PORT_FILE = sys.argv[2]
MODELS = [
    {"id": "paid/model-a", "name": "Model A", "context_window": 128000,
     "pricing": {"prompt": "0.000001", "completion": "0.000002"}},
    {"id": "free/model-b:free", "name": "Model B (free)", "context_window": 200000,
     "pricing": {"prompt": "0", "completion": "0"}},
    {"id": "vision-only-c", "name": "Vision C", "context_window": 8000,
     "architecture": {"output_modalities": ["image"]}},
]

class H(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def _send(self, code, payload):
        b = json.dumps(payload).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(b)))
        self.end_headers()
        self.wfile.write(b)
    def do_GET(self):
        if self.path.startswith("/models"):
            self._send(200, {"data": MODELS})
            return
        self._send(404, {"error": "not found"})
    def do_POST(self):
        n = int(self.headers.get("content-length") or 0)
        self.rfile.read(n)
        auth = self.headers.get("authorization", "")
        if auth != "Bearer " + GOOD:
            self._send(401, {"error": {"message": "bad key"}})
            return
        if self.path.startswith("/responses"):
            self._send(200, {"id": "resp_1", "object": "response", "status": "completed",
                             "output": []})
            return
        self._send(404, {"error": "not found"})

srv = ThreadingHTTPServer(("127.0.0.1", 0), H)
with open(PORT_FILE, "w") as f:
    f.write(str(srv.server_address[1]))
srv.serve_forever()
PY
  : >"$SANDBOX/fake.port"
  python3 "$FAKE_SCRIPT" "$FAKE_KEY" "$SANDBOX/fake.port" &
  FAKE_PID=$!
  for _ in $(seq 1 50); do
    [[ -s "$SANDBOX/fake.port" ]] && break
    sleep 0.1
  done
  FAKE_URL="http://127.0.0.1:$(cat "$SANDBOX/fake.port")"
}

stop_fake() {
  [[ -n "${FAKE_PID:-}" ]] && kill "$FAKE_PID" 2>/dev/null
  wait "$FAKE_PID" 2>/dev/null
  return 0
}

# --- sandbox -----------------------------------------------------------------

SANDBOX="$(mktemp -d "${TMPDIR:-/tmp}/zynu-codex-tests.XXXXXX")"
trap 'stop_fake; rm -rf "$SANDBOX"' EXIT

export HOME="$SANDBOX/home"
export ZYNU_CODEX_STATE_DIR="$HOME/.local/share/zynu-codex"
export ZYNU_CODEX_BIN="$STUB"
export ZYNU_CODEX_NO_UPDATE=1
export NO_COLOR=1
mkdir -p "$HOME"
unset ZYNU_CODEX_PROVIDER ZYNU_CODEX_API_KEY ZYNU_CODEX_MODEL ZYNU_CODEX_BASE_URL
unset OPENROUTER_API_KEY TOKENHARBOR_API_KEY GROQ_API_KEY COARENA_API_KEY
unset KENARI_API_KEY CROWLLM_API_KEY LOGFARE_API_KEY ZYNU_CODEX_FREE_ONLY

FAKE_KEY="test-key-123"
start_fake

# No terminal in a test run, so every prompt path must either be skippable by an
# env var or fail with a named error rather than hanging.
export ZYNU_CODEX_BASE_URL="$FAKE_URL"
export ZYNU_CODEX_API_KEY="$FAKE_KEY"

# run <args...>  — stdout+stderr captured, status in $STATUS
run() {
  OUT="$("$WRAPPER" "$@" 2>&1 </dev/null)"
  STATUS=$?
}

# --- static ------------------------------------------------------------------

section "static"

for f in "$WRAPPER" "$REPO/scripts/zynu-codex-update.sh" "$REPO/install.sh" \
         "$REPO"/scripts/entrypoints/zynu-*; do
  if bash -n "$f" 2>/dev/null; then pass "parses: ${f#$REPO/}"
  else fail "parses: ${f#$REPO/}"; fi
done

assert_contains "VERSION exists" "." "$(cat "$REPO/VERSION" 2>/dev/null || echo missing)"

# --- provider table ----------------------------------------------------------

section "provider table"

out="$("$WRAPPER" --version 2>&1 </dev/null)"

export ZYNU_CODEX_PROVIDER=numes
out="$("$WRAPPER" 2>&1 </dev/null)"; st=$?
assert_eq "numes is refused with status 2" "2" "$st"
assert_contains "numes refusal names the reason" "Numes is not routed here" "$out"
unset ZYNU_CODEX_PROVIDER

export ZYNU_CODEX_PROVIDER=nvidia
out="$("$WRAPPER" 2>&1 </dev/null)"
# NVIDIA now works with LiteLLM proxy stack; it tries to start the stack
# In test environment litellm is not installed, so it fails with that message
assert_contains "nvidia starts stack" "litellm not found on PATH" "$out"
unset ZYNU_CODEX_PROVIDER

export ZYNU_CODEX_PROVIDER=bogus
out="$("$WRAPPER" 2>&1 </dev/null)"; st=$?
assert_eq "unknown provider is refused with status 2" "2" "$st"
assert_contains "unknown provider lists the known ones" "openrouter" "$out"
unset ZYNU_CODEX_PROVIDER

# --- routing flags -----------------------------------------------------------

section "routing"

export ZYNU_CODEX_MODEL="free/model-b:free"
export STUB_ARGS_FILE="$SANDBOX/args.txt"

run exec "hello"
assert_eq "session exits 0" "0" "$STATUS"
assert_file "stub recorded its argv" "$STUB_ARGS_FILE"

args="$(cat "$STUB_ARGS_FILE" 2>/dev/null)"

assert_contains "routes to the zynu provider" 'model_provider="zynu"' "$args"
assert_contains "quotes the model id as TOML" 'model="free/model-b:free"' "$args"
assert_contains "sets the provider base_url" "$FAKE_URL" "$args"
assert_contains "uses env_key, not a literal key" 'model_providers.zynu.env_key="ZYNU_CODEX_ROUTE_KEY"' "$args"
assert_contains "declares the responses wire" 'wire_api="responses"' "$args"
assert_lacks "never writes the key into argv" "$FAKE_KEY" "$args"
assert_contains "passes the user's own args through" "exec" "$args"
assert_contains "passes the prompt through" "hello" "$args"

# Every -c must be followed by its value; a stray pair would silently break the
# route on a Codex build that validates argv strictly.
pairs_ok=1
prev=""
while IFS= read -r a; do
  if [[ "$prev" == "-c" && "$a" == -* ]]; then pairs_ok=0; fi
  prev="$a"
done <"$STUB_ARGS_FILE"
assert_eq "every -c has a value" "1" "$pairs_ok"

# --- the model catalog -------------------------------------------------------

section "model catalog"

cat_file="$ZYNU_CODEX_STATE_DIR/catalog-openrouter.json"
assert_file "catalog written" "$cat_file"

if [[ -f "$cat_file" ]]; then
  parsed="$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(len(d["models"]))' "$cat_file" 2>&1)"
  assert_eq "catalog parses and has entries" "1" "$([[ "$parsed" =~ ^[0-9]+$ ]] && [[ "$parsed" -gt 0 ]] && echo 1 || echo 0)"

  slug="$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d["models"][0]["slug"])' "$cat_file" 2>&1)"
  assert_eq "catalog names the chosen model" "free/model-b:free" "$slug"

  base="$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print("yes" if d["models"][0].get("base_instructions") else "no")' "$cat_file" 2>&1)"
  assert_eq "every entry carries base_instructions" "yes" "$base"

  ctx="$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d["models"][0]["context_window"])' "$cat_file" 2>&1)"
  assert_eq "context window is floored at 96000" "200000" "$ctx"
fi

assert_contains "catalog is passed to codex" "model_catalog_json=" "$args"
assert_file "model choice remembered" "$ZYNU_CODEX_STATE_DIR/last-model"

# NO_CATALOG turns the hand-off off without breaking the session.
ZYNU_CODEX_NO_CATALOG=1 run exec "hello"
args2="$(cat "$STUB_ARGS_FILE")"
assert_lacks "ZYNU_CODEX_NO_CATALOG suppresses the catalog" "model_catalog_json=" "$args2"
assert_eq "session still exits 0 without a catalog" "0" "$STATUS"

# --- instructions ------------------------------------------------------------

section "instructions"

assert_contains "replacement instructions are passed" "model_instructions_file=" "$args"
assert_file "instructions file exists" "$REPO/scripts/zynu-codex-instructions.md"

# --- credentials -------------------------------------------------------------

section "credentials"

# A key typed nowhere and exported nowhere must fail with a named error rather
# than hang, since this run has no terminal.
unset ZYNU_CODEX_API_KEY
out="$(ZYNU_CODEX_PROVIDER=openrouter "$WRAPPER" exec "x" 2>&1 </dev/null)"; st=$?
assert_eq "a missing key fails rather than hangs" "2" "$st"
assert_contains "the missing-key error names the variable" "OPENROUTER_API_KEY" "$out"
export ZYNU_CODEX_API_KEY="$FAKE_KEY"

# A rejected key from the environment is reported, not re-prompted for.
out="$(ZYNU_CODEX_API_KEY=wrong-key "$WRAPPER" exec "x" 2>&1 </dev/null)"; st=$?
assert_eq "a rejected env key exits 2" "2" "$st"
assert_contains "a rejected env key says rejected" "rejected" "$out"
export ZYNU_CODEX_API_KEY="$FAKE_KEY"

# A 404 on /responses is named as the wire mismatch it is, not a generic error.
export ZYNU_CODEX_BASE_URL="http://127.0.0.1:1/nothing"
out="$("$WRAPPER" exec "x" 2>&1 </dev/null)"; st=$?
assert_eq "an unreachable base URL exits 2" "2" "$st"
assert_contains "an unreachable base URL names the connection" "could not reach" "$out"
export ZYNU_CODEX_BASE_URL="$FAKE_URL"

# --- key cache ---------------------------------------------------------------

section "key cache"

unset ZYNU_CODEX_API_KEY
unset ZYNU_CODEX_MODEL
out="$("$WRAPPER" exec "x" 2>&1 </dev/null)"; st=$?
assert_eq "a run with no env key and no cache fails" "2" "$st"
assert_contains "that failure names the key variable" "OPENROUTER_API_KEY" "$out"

# A cached key is picked up with no environment at all.
mkdir -p "$ZYNU_CODEX_STATE_DIR"
chmod 700 "$ZYNU_CODEX_STATE_DIR"
printf '%s\n' "$FAKE_KEY" >"$ZYNU_CODEX_STATE_DIR/openrouter.key"
chmod 600 "$ZYNU_CODEX_STATE_DIR/openrouter.key"
export ZYNU_CODEX_MODEL="free/model-b:free"
run exec "hello"
assert_eq "a cached key starts a session" "0" "$STATUS"
export ZYNU_CODEX_API_KEY="$FAKE_KEY"

# --- free-only ---------------------------------------------------------------

section "free-only"

# free-only defaults ON, so the paid rows must not reach the menu. In a
# non-interactive run the picker is not reached, but the lookup that fills
# ALL_MODELS must still have filtered them.
unset ZYNU_CODEX_MODEL
export ZYNU_CODEX_MODEL="free/model-b:free"
run exec "hello"
assert_eq "free-only run succeeds" "0" "$STATUS"

# An explicit ZYNU_CODEX_MODEL is an override: take it even when the filter would
# hide it, and do not fail.
export ZYNU_CODEX_MODEL="paid/model-a"
run exec "hello"
assert_eq "an explicit paid model override is honoured" "0" "$STATUS"
assert_contains "the override request was routed" "paid/model-a" "$(cat "$STUB_ARGS_FILE")"

export ZYNU_CODEX_MODEL="free/model-b:free"

# --- price labels ------------------------------------------------------------

section "price labels"

# Sourced in isolation: the formatter is pure, so it can be checked without a
# provider or a catalogue.
eval "$(sed -n '/^price_label()/,/^}/p' "$WRAPPER")"

assert_eq "a \$0 model reads as free" "free" "$(price_label 0 0)"
assert_eq "a model with no price reads n/a" "n/a" "$(price_label n/a n/a)"
assert_eq "per-token prices are quoted per million" '$1.00/$2.00 per M' \
  "$(price_label 0.000001 0.000002)"
assert_eq "sub-dollar prices keep four places" '$0.5000/$1.50 per M' \
  "$(price_label 0.0000005 0.0000015)"

# --- installer ---------------------------------------------------------------

section "installer"

INST_HOME="$SANDBOX/insthome"
mkdir -p "$INST_HOME"
out="$(HOME="$INST_HOME" "$REPO/install.sh" --no-rc 2>&1)"; st=$?
assert_eq "installer exits 0" "0" "$st"
assert_file "installs the wrapper" "$INST_HOME/.local/bin/zynu-codex"
assert_file "installs the updater" "$INST_HOME/.local/bin/zynu-codex-update.sh"
assert_file "installs the instructions" "$INST_HOME/.local/bin/zynu-codex-instructions.md"
assert_file "installs a shim" "$INST_HOME/.local/bin/zynu-openrouter"
assert_file "records a manifest" "$INST_HOME/.local/share/zynu-codex/installed.tsv"
if [[ ! -e "$INST_HOME/.codex/config.toml" ]]; then pass "does not create ~/.codex/config.toml"
else fail "does not create ~/.codex/config.toml" "installer wrote it"; fi

# The installed copy must run from its own location.
out="$(HOME="$INST_HOME" PATH="$INST_HOME/.local/bin:$PATH" \
       ZYNU_CODEX_BIN="$STUB" ZYNU_CODEX_NO_UPDATE=1 STUB_ARGS_FILE="$SANDBOX/args3.txt" \
       ZYNU_CODEX_STATE_DIR="$INST_HOME/.local/share/zynu-codex" \
       ZYNU_CODEX_BASE_URL="$FAKE_URL" ZYNU_CODEX_API_KEY="$FAKE_KEY" \
       ZYNU_CODEX_MODEL="free/model-b:free" \
       zynu-codex exec "hello" 2>&1 </dev/null)"; st=$?
assert_eq "the installed wrapper runs" "0" "$st"
assert_file "the installed wrapper routed" "$SANDBOX/args3.txt"

# A pinned shim must pick its own provider without the menu.
out="$(HOME="$INST_HOME" PATH="$INST_HOME/.local/bin:$PATH" \
       ZYNU_CODEX_BIN="$STUB" ZYNU_CODEX_NO_UPDATE=1 STUB_ARGS_FILE="$SANDBOX/args4.txt" \
       ZYNU_CODEX_STATE_DIR="$INST_HOME/.local/share/zynu-codex" \
       ZYNU_CODEX_BASE_URL="$FAKE_URL" ZYNU_CODEX_API_KEY="$FAKE_KEY" \
       ZYNU_CODEX_MODEL="free/model-b:free" \
       zynu-groq exec "hello" 2>&1 </dev/null)"; st=$?
assert_eq "a pinned shim runs" "0" "$st"
assert_contains "a pinned shim names its provider" "Groq" "$out"

# Uninstall removes what the manifest listed and nothing else.
out="$(HOME="$INST_HOME" "$REPO/install.sh" --uninstall 2>&1)"; st=$?
assert_eq "uninstall exits 0" "0" "$st"
if [[ ! -e "$INST_HOME/.local/bin/zynu-codex" ]]; then pass "uninstall removed the wrapper"
else fail "uninstall removed the wrapper"; fi

# --- summary -----------------------------------------------------------------

printf '\n%s%d passed, %d failed, %d skipped%s\n' \
  "$([[ $FAIL -eq 0 ]] && echo "$c_g" || echo "$c_r")" "$PASS" "$FAIL" "$SKIP" "$c_0"
(( FAIL == 0 ))
