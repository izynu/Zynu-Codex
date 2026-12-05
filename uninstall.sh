#!/usr/bin/env bash
# uninstall.sh — completely remove Zynu-Codex from the system.
#
#   ./uninstall.sh            remove everything, ask for confirmation
#   ./uninstall.sh --force    remove everything without asking
#   ./uninstall.sh --dry-run  print what would happen, change nothing
#   ./uninstall.sh --keep-state  keep state dir (keys, picks, catalogs)
#   ./uninstall.sh --help     show this help
#
# Removes:
#   - Main wrapper and shims from ~/.local/bin
#   - Proxy wrappers from ~/.local/bin/proxies
#   - State directory ~/.local/share/zynu-codex (unless --keep-state)
#   - Shell RC lines added by installer
#   - environment.d config

set -uo pipefail

_SELF="${BASH_SOURCE[0]:-}"
[[ -n "$_SELF" && -f "$_SELF" ]] || { printf '[x] run uninstall.sh from a file.\n' >&2; exit 1; }
while [[ -L "$_SELF" ]]; do
  _d="$(cd -- "$(dirname -- "$_SELF")" && pwd -P)"
  _SELF="$(readlink -- "$_SELF")"
  [[ "$_SELF" == /* ]] || _SELF="$_d/$_SELF"
done
SRC_DIR="$(cd -- "$(dirname -- "$_SELF")" && pwd -P)"

FORCE=0 DRY_RUN=0 KEEP_STATE=0
usage() { sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; }
while (($#)); do
  case "$1" in
    --force)       FORCE=1 ;;
    --dry-run)     DRY_RUN=1 ;;
    --keep-state)  KEEP_STATE=1 ;;
    -h|--help)     usage; exit 0 ;;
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

run() {
  if (( DRY_RUN )); then
    dim "would run: $*"
  else
    eval "$@"
  fi
}

BIN_DIR="${HOME}/.local/bin"
STATE_DIR="${ZYNU_CODEX_STATE_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/zynu-codex}"
PROXY_DIR="${BIN_DIR}/proxies"
ENV_CONF="${HOME}/.config/environment.d/zynu-codex.conf"

say "Zynu-Codex Uninstaller"
dim "bin dir:  ${BIN_DIR}"
dim "state:    ${STATE_DIR}"
dim "proxies:  ${PROXY_DIR}"
dim "env conf: ${ENV_CONF}"

if (( !FORCE && !DRY_RUN )); then
  printf '\n%sThis will remove Zynu-Codex from your system.%s\n' "$C_WARN" "$C_OFF"
  if (( !KEEP_STATE )); then
    printf '%sAll saved API keys, model picks, and catalogs will be deleted.%s\n' "$C_WARN" "$C_OFF"
  fi
  printf 'Continue? [y/N]: ' >&2
  IFS= read -r reply
  [[ "${reply,,}" == "y" ]] || { say "aborted"; exit 0; }
fi

say "Step 1: Removing installed files"

# Main wrapper and update script
for f in \
  "${BIN_DIR}/zynu-codex" \
  "${BIN_DIR}/zynu-codex-update.sh" \
  "${BIN_DIR}/zynu-codex-instructions.md" \
  ; do
  if [[ -e "$f" ]]; then
    run rm -f -- "$f"
    ok "Removed: $f"
  fi
done

# Provider shims
for f in "${BIN_DIR}"/zynu-*; do
  [[ -e "$f" ]] || continue
  if [[ -x "$f" && "$f" != *"instructions"* ]]; then
    run rm -f -- "$f"
    ok "Removed: $f"
  fi
done

# Proxy wrappers
if [[ -d "$PROXY_DIR" ]]; then
  for f in "${PROXY_DIR}"/*; do
    [[ -e "$f" ]] || continue
    run rm -f -- "$f"
    ok "Removed: $f"
  done
  run rmdir "$PROXY_DIR" 2>/dev/null && ok "Removed proxy dir: $PROXY_DIR"
fi

say "Step 2: Cleaning state directory"
if (( KEEP_STATE )); then
  dim "Keeping state directory: $STATE_DIR"
else
  if [[ -d "$STATE_DIR" ]]; then
    run rm -rf -- "$STATE_DIR"
    ok "Removed state dir: $STATE_DIR"
  else
    dim "State dir not found: $STATE_DIR"
  fi
fi

say "Step 3: Removing shell configuration"

# Remove PATH addition from shell RC files
for rc in \
  "${HOME}/.bashrc" \
  "${HOME}/.zshrc" \
  "${HOME}/.config/fish/config.fish" \
  ; do
  [[ -f "$rc" ]] || continue
  if grep -q 'zynu-codex' "$rc" 2>/dev/null; then
    if (( DRY_RUN )); then
      dim "would clean zynu-codex lines from: $rc"
    else
      # Create backup
      cp "$rc" "$rc.zynu-backup.$(date +%s)"
      # Remove zynu-codex related lines
      grep -v 'zynu-codex' "$rc" > "$rc.tmp" && mv "$rc.tmp" "$rc"
      ok "Cleaned: $rc (backup at ${rc}.zynu-backup.*)"
    fi
  fi
done

# Remove environment.d config
if [[ -f "$ENV_CONF" ]]; then
  run rm -f -- "$ENV_CONF"
  ok "Removed: $ENV_CONF"
  # Remove parent dir if empty
  if (( !DRY_RUN )); then
    rmdir "$(dirname "$ENV_CONF")" 2>/dev/null || true
  fi
fi

if (( !DRY_RUN )); then
  say "Step 4: Verifying cleanup"
  REMAINING=0
  for f in "${BIN_DIR}"/zynu-*; do
    [[ -e "$f" ]] && { warn "Still present: $f"; REMAINING=1; }
  done
  if [[ -d "$PROXY_DIR" ]]; then
    for f in "${PROXY_DIR}"/*; do
      [[ -e "$f" ]] && { warn "Still present: $f"; REMAINING=1; }
    done
  fi

  if (( REMAINING == 0 )); then
    ok "Uninstall complete."
  else
    warn "Some files remain (may need manual cleanup)."
  fi

  if (( !KEEP_STATE && -d "$STATE_DIR" )); then
    warn "State directory still exists: $STATE_DIR"
  fi
else
  say "Step 4: Skipping verification (dry-run mode)"
fi

exit 0
