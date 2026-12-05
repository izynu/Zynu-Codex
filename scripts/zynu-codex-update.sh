#!/usr/bin/env bash
# zynu-codex-update.sh — fast-forward an installed Zynu-Codex checkout, quietly.
#
# Run by zynu-codex on every launch, detached, so an update can never delay,
# block or fail a session. Everything here is best-effort and silent: a dirty
# checkout, a diverged branch, a missing remote and a network failure are all
# reported to the log and then abandoned.
#
# The conservative contract, same as zynu-claude's updater:
#   - fast-forward only: never reset, force, stash or merge
#   - a dirty checkout is left exactly as it is
#   - rate-limited to once an hour
#   - after a fast-forward, re-run this checkout's install.sh so the installed
#     command and shims match the code
#
#   ./zynu-codex-update.sh --now      ignore the hourly interval
#   ./zynu-codex-update.sh --check    say whether an update exists; change nothing

set -uo pipefail

SELF="${BASH_SOURCE[0]:-}"
[[ -n "$SELF" && -f "$SELF" ]] || exit 0
while [[ -L "$SELF" ]]; do
  _d="$(cd -- "$(dirname -- "$SELF")" && pwd -P)"
  SELF="$(readlink -- "$SELF")"
  [[ "$SELF" == /* ]] || SELF="$_d/$SELF"
done
SELF_DIR="$(cd -- "$(dirname -- "$SELF")" && pwd -P)"

STATE_DIR="${ZYNU_CODEX_STATE_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/zynu-codex}"
CONF="$STATE_DIR/update.conf"
STAMP="$STATE_DIR/update.stamp"
LOG="$STATE_DIR/update.log"

NOW=0 CHECK=0
for a in "$@"; do
  case "$a" in
    --now)   NOW=1 ;;
    --check) CHECK=1 ;;
  esac
done

say() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || echo now)" "$*" >>"$LOG" 2>/dev/null || true; }

mkdir -p -- "$STATE_DIR" 2>/dev/null || exit 0
chmod 700 -- "$STATE_DIR" 2>/dev/null || true

# Keep the log bounded; it is only read when an update misbehaves.
if [[ -f "$LOG" ]] && (( $(wc -c <"$LOG" 2>/dev/null || echo 0) > 65536 )); then
  tail -n 200 "$LOG" >"$LOG.tmp" 2>/dev/null && mv -f -- "$LOG.tmp" "$LOG" 2>/dev/null
fi

[[ -r "$CONF" ]] || { say "no update.conf; nothing to update"; exit 0; }
# shellcheck disable=SC1090
. "$CONF" 2>/dev/null || exit 0

[[ "${ZYNU_CODEX_AUTO_UPDATE:-0}" == "1" ]] || { say "auto-update disabled"; exit 0; }

REPO="${ZYNU_CODEX_REPO_DIR:-}"
BRANCH="${ZYNU_CODEX_REPO_BRANCH:-main}"
[[ -n "$REPO" && -d "$REPO/.git" ]] || { say "repo dir missing: ${REPO:-unset}"; exit 0; }

# Rate limit. --now skips it, which is what update.sh --now and the manual
# updater use.
if (( ! NOW && ! CHECK )); then
  if [[ -f "$STAMP" ]]; then
    last="$(stat -c %Y "$STAMP" 2>/dev/null || stat -f %m "$STAMP" 2>/dev/null || echo 0)"
    now="$(date +%s)"
    (( now - last < 3600 )) && exit 0
  fi
fi
touch "$STAMP" 2>/dev/null || true

cd "$REPO" 2>/dev/null || { say "cannot cd to $REPO"; exit 0; }

git rev-parse --git-dir >/dev/null 2>&1 || { say "not a git checkout"; exit 0; }

# A dirty tree is the user's work in progress. Never touch it.
if [[ -n "$(git status --porcelain 2>/dev/null)" ]]; then
  say "dirty checkout; not updating"
  exit 0
fi

git remote get-url origin >/dev/null 2>&1 || { say "no origin remote"; exit 0; }

if ! git fetch --quiet origin "$BRANCH" 2>>"$LOG"; then
  say "fetch failed"
  exit 0
fi

behind="$(git rev-list --count "HEAD..origin/$BRANCH" 2>/dev/null || echo 0)"
ahead="$(git rev-list --count "origin/$BRANCH..HEAD" 2>/dev/null || echo 0)"

if (( CHECK )); then
  say "behind=$behind ahead=$ahead"
  exit 0
fi

if (( behind == 0 )); then
  say "up to date"
  exit 0
fi

if (( ahead > 0 )); then
  say "diverged (ahead=$ahead); not updating"
  exit 0
fi

if ! git merge --ff-only --quiet "origin/$BRANCH" 2>>"$LOG"; then
  say "fast-forward failed"
  exit 0
fi
say "updated to $(git rev-parse --short HEAD 2>/dev/null)"

# Re-install so the command, shims and skills match the code just pulled.
if [[ -x "$REPO/install.sh" ]]; then
  "$REPO/install.sh" --no-rc >>"$LOG" 2>&1 || say "install.sh failed"
fi
exit 0
