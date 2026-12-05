#!/usr/bin/env bash
# update.sh — bring an installed Zynu-Codex up to date, in the foreground.
#
#   ./update.sh              fetch, fast-forward, and re-install now
#   ./update.sh --check      say whether an update exists, change nothing
#   ./update.sh --dry-run    print what would happen, change nothing
#   ./update.sh --help
#
# This is the manual counterpart to the background self-updater that zynu-codex
# launches on each run (scripts/zynu-codex-update.sh). Every decision is the same
# conservative one the background updater makes:
#
#   - fast-forward only: never reset, force, stash or merge
#   - a dirty checkout is reported and left exactly as it is
#   - a diverged branch is reported and left alone
#   - after a fast-forward it re-runs this checkout's install.sh
#
# It works from a git checkout. Installed from a tarball there is nothing to pull
# from, and it says so.

set -uo pipefail

_SELF="${BASH_SOURCE[0]:-}"
[[ -n "$_SELF" && -f "$_SELF" ]] || { printf '[x] run update.sh from a file.\n' >&2; exit 1; }
while [[ -L "$_SELF" ]]; do
  _d="$(cd -- "$(dirname -- "$_SELF")" && pwd -P)"
  _SELF="$(readlink -- "$_SELF")"
  [[ "$_SELF" == /* ]] || _SELF="$_d/$_SELF"
done
SRC_DIR="$(cd -- "$(dirname -- "$_SELF")" && pwd -P)"

CHECK=0 DRY_RUN=0
usage() { sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'; }
while (($#)); do
  case "$1" in
    --check)   CHECK=1 ;;
    --dry-run) DRY_RUN=1 ;;
    -h|--help) usage; exit 0 ;;
    *) printf 'unknown option: %s\n\n' "$1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done

if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then
  C_SAY=$'\033[36m'; C_WARN=$'\033[33m'; C_ERR=$'\033[31m'; C_OK=$'\033[32m'; C_DIM=$'\033[2m'; C_OFF=$'\033[0m'
else
  C_SAY=""; C_WARN=""; C_ERR=""; C_OK=""; C_DIM=""; C_OFF=""
fi
say()  { printf '%s==>%s %s\n' "$C_SAY" "$C_OFF" "$*"; }
warn() { printf '%s[!]%s %s\n' "$C_WARN" "$C_OFF" "$*" >&2; }
err()  { printf '%s[x]%s %s\n' "$C_ERR" "$C_OFF" "$*" >&2; }
ok()   { printf '%s[+]%s %s\n' "$C_OK" "$C_OFF" "$*"; }
dim()  { printf '%s    %s%s\n' "$C_DIM" "$*" "$C_OFF"; }

state_dir="${ZYNU_CODEX_STATE_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/zynu-codex}"
update_conf="$state_dir/update.conf"
branch="main"

if [[ -r "$update_conf" ]]; then
  # shellcheck disable=SC1090
  . "$update_conf" 2>/dev/null || true
  branch="${ZYNU_CODEX_REPO_BRANCH:-$branch}"
fi

cd "$SRC_DIR" || { err "cannot enter $SRC_DIR"; exit 1; }

if ! git rev-parse --git-dir >/dev/null 2>&1; then
  err "this is not a git checkout; there is nothing to pull from."
  dim "  Install updates by re-downloading the package."
  exit 1
fi

if [[ -n "$(git status --porcelain 2>/dev/null)" ]]; then
  warn "the checkout has uncommitted changes; leaving it exactly as it is."
  dim "  Commit or stash them, then re-run."
  exit 1
fi

say "fetching origin/$branch"
if (( DRY_RUN )); then
  dim "would run: git fetch origin $branch"
else
  git fetch --quiet origin "$branch" || { err "fetch failed"; exit 1; }
fi

behind="$(git rev-list --count "HEAD..origin/$branch" 2>/dev/null || echo 0)"
ahead="$(git rev-list --count "origin/$branch..HEAD" 2>/dev/null || echo 0)"

if (( behind == 0 )); then
  ok "already up to date ($(git rev-parse --short HEAD 2>/dev/null))"
  (( CHECK )) && exit 0
  exit 0
fi

if (( ahead > 0 )); then
  warn "the branch has diverged ($ahead local, $behind incoming); not merging."
  exit 1
fi

if (( CHECK )); then
  say "$behind commit(s) behind origin/$branch"
  exit 0
fi

if (( DRY_RUN )); then
  dim "would fast-forward $behind commit(s)"
  exit 0
fi

say "fast-forwarding $behind commit(s)"
git merge --ff-only --quiet "origin/$branch" || { err "fast-forward failed"; exit 1; }
ok "now at $(git rev-parse --short HEAD 2>/dev/null)"

if [[ -x "$SRC_DIR/install.sh" ]]; then
  say "re-installing"
  "$SRC_DIR/install.sh" --no-rc
fi

ok "done."
