#!/usr/bin/env bash
# install.sh — install the zynu-codex package for the invoking user.
#
#   ./install.sh                      install into $HOME
#   ./install.sh --dry-run            print every action, change nothing
#   ./install.sh --uninstall          remove what this installer created
#   ./install.sh --force              overwrite files you have hand-edited (still backs up)
#   ./install.sh --no-rc              don't touch ~/.bashrc
#   ./install.sh --skills-from DIR    also install SKILL.md directories from DIR
#                                     into $CODEX_HOME/skills
#   ./install.sh --help
#
# Nothing here writes to ~/.codex/config.toml: the wrapper passes its route on
# the command line, so the installer only places executables and the PATH entry.
#
# Everything is derived from $HOME, so this works for any user on any machine.

set -euo pipefail

_SELF="${BASH_SOURCE[0]:-}"
if [[ -z "$_SELF" ]]; then
  printf '[x] this installer cannot run from a pipe; it needs the package around it.\n' >&2
  printf '    Clone the repository, then run install.sh from it.\n' >&2
  exit 1
fi
SRC_DIR="$(cd -- "$(dirname -- "$_SELF")" && pwd -P)"
if [[ ! -f "$SRC_DIR/scripts/zynu-codex" ]]; then
  printf '[x] %s does not look like the zynu-codex package (no scripts/zynu-codex).\n' \
    "$SRC_DIR" >&2
  printf '    Run the install.sh that lives beside the package, not a copy of it.\n' >&2
  exit 1
fi

PREFIX="${PREFIX:-$HOME/.local}"
BIN_DIR="$PREFIX/bin"

STATE_DIR="$HOME/.local/share/zynu-codex"
STATE_FILE="$STATE_DIR/installed.tsv"
BACKUP_ROOT="$STATE_DIR/backups"
UPDATE_CONF="$STATE_DIR/update.conf"
STAMP="$(date +%Y%m%d-%H%M%S)"

ENVD_DIR="$HOME/.config/environment.d"
ENVD_CONF="$ENVD_DIR/zynu-codex.conf"
MARKER_BEGIN="# >>> zynu-codex >>>"
MARKER_END="# <<< zynu-codex <<<"

CODEX_HOME_DIR="${CODEX_HOME:-$HOME/.codex}"

DRY_RUN=0 UNINSTALL=0 FORCE=0 TOUCH_RC=1 SKILLS_FROM=""

usage() { sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//' | sed '/^$/q' | sed '$d'; }

while (($#)); do
  case "$1" in
    --dry-run)     DRY_RUN=1 ;;
    --uninstall)   UNINSTALL=1 ;;
    --force)       FORCE=1 ;;
    --no-rc)       TOUCH_RC=0 ;;
    --skills-from) SKILLS_FROM="${2:-}"; shift ;;
    --skills-from=*) SKILLS_FROM="${1#--skills-from=}" ;;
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
    printf '%s    would run:%s %s\n' "$C_DIM" "$C_OFF" "$*"
  else
    "$@"
  fi
}

# --- manifest ----------------------------------------------------------------
#
# Every file this installer creates is recorded, so --uninstall removes exactly
# what it placed and nothing the user added beside it.

record_state() {   # record_state <path> <mode>
  (( DRY_RUN )) && return 0
  mkdir -p -- "$STATE_DIR" 2>/dev/null || true
  printf '%s\t%s\n' "$1" "$2" >>"$STATE_FILE"
}

file_is_ours() {   # file_is_ours <path>
  [[ -f "$STATE_FILE" ]] || return 1
  cut -f1 "$STATE_FILE" 2>/dev/null | grep -qxF -- "$1"
}

backup_if_exists() {   # backup_if_exists <path>
  local dest="$1"
  [[ -e "$dest" ]] || return 0
  (( DRY_RUN )) && { dim "would back up $dest"; return 0; }
  mkdir -p -- "$BACKUP_ROOT" 2>/dev/null || true
  local target="$BACKUP_ROOT/$(printf '%s' "$dest" | tr '/' '_').$STAMP"
  cp -a -- "$dest" "$target" 2>/dev/null && dim "backed up -> $target"
}

# --- uninstall ---------------------------------------------------------------

do_uninstall() {
  say "uninstalling zynu-codex"
  if [[ ! -f "$STATE_FILE" ]]; then
    warn "no install manifest at $STATE_FILE; nothing to remove"
  else
    while IFS=$'\t' read -r path _mode; do
      [[ -n "${path:-}" ]] || continue
      if [[ -e "$path" ]]; then
        run rm -f -- "$path"
        say "removed $path"
      fi
    done <"$STATE_FILE"
    run rm -f -- "$STATE_FILE"
  fi

  # The PATH block and the environment.d line are ours; remove both.
  for rc in "$HOME/.bashrc" "$HOME/.zshrc"; do
    [[ -f "$rc" ]] || continue
    if grep -qF "$MARKER_BEGIN" "$rc"; then
      backup_if_exists "$rc"
      if (( DRY_RUN )); then
        dim "would strip the zynu-codex block from $rc"
      else
        awk -v b="$MARKER_BEGIN" -v e="$MARKER_END" '
          $0==b {skip=1; next} $0==e {skip=0; next} !skip {print}
        ' "$rc" >"$rc.zynu-tmp" && mv -f -- "$rc.zynu-tmp" "$rc"
        chmod --reference="$rc" "$rc" 2>/dev/null || true
      fi
      say "removed the PATH block from $rc"
    fi
  done

  if [[ -f "$ENVD_CONF" ]] && grep -qF "$BIN_DIR" "$ENVD_CONF"; then
    run rm -f -- "$ENVD_CONF"
    say "removed $ENVD_CONF"
  fi

  ok "done. State (keys, cached catalogues) is left in $STATE_DIR; remove it by hand if you want it gone."
  exit 0
}

(( UNINSTALL )) && do_uninstall

# --- preconditions -----------------------------------------------------------

if [[ -z "$(command -v codex 2>/dev/null || true)" ]] && [[ ! -x "${ZYNU_CODEX_BIN:-}" ]]; then
  warn "codex is not on PATH yet. zynu-codex needs it at run time:"
  dim "  npm install -g @openai/codex"
  dim "  (or set ZYNU_CODEX_BIN to a codex binary)"
fi

if [[ -z "$(command -v python3 2>/dev/null || true)" ]]; then
  err "python3 is required (catalogue parsing and the model catalog) and was not found"
  exit 1
fi

# --- file installation -------------------------------------------------------

install_file() {   # install_file <src> <dest> <mode>
  local src="$1" dest="$2" mode="$3"

  if [[ -e "$dest" ]] && cmp -s -- "$src" "$dest"; then
    say "unchanged: $dest"
    run chmod "$mode" -- "$dest"
    return 0
  fi

  if [[ -e "$dest" ]] && (( ! FORCE )) && ! file_is_ours "$dest"; then
    warn "you have modified this file; leaving it alone: $dest"
    warn "  re-run with --force to overwrite (a backup is still taken)"
    return 0
  fi

  backup_if_exists "$dest"
  say "installing $dest"
  run install -D -m "$mode" -- "$src" "$dest"
  record_state "$dest" "$mode"
}

# --- the update config -------------------------------------------------------

# The background updater reads this. Auto-update is only enabled on a real git
# checkout with a named branch; an unpacked tarball has nothing to pull from.
write_update_conf() {
  local repo="" branch="" enabled=0

  if git -C "$SRC_DIR" rev-parse --git-dir >/dev/null 2>&1; then
    repo="$SRC_DIR"
    branch="$(git -C "$SRC_DIR" symbolic-ref --quiet --short HEAD 2>/dev/null || true)"
    [[ -n "$branch" ]] && enabled=1
  fi

  if (( enabled )); then
    say "auto-update: tracking origin/$branch in $repo"
  else
    say "auto-update: disabled (source is not a git checkout on a branch)"
  fi

  run mkdir -p -- "$STATE_DIR"
  run chmod 700 -- "$STATE_DIR"
  if (( DRY_RUN )); then
    dim "would write $UPDATE_CONF (auto-update=$enabled, branch=${branch:-none})"
    return 0
  fi
  {
    printf '# Written by zynu-codex install.sh; read by zynu-codex-update.sh.\n'
    printf 'ZYNU_CODEX_AUTO_UPDATE=%s\n' "$enabled"
    printf 'ZYNU_CODEX_REPO_DIR=%q\n' "$repo"
    printf 'ZYNU_CODEX_REPO_BRANCH=%q\n' "$branch"
  } >"$UPDATE_CONF"
  chmod 600 "$UPDATE_CONF"
}

# --- skills ------------------------------------------------------------------
#
# Codex reads SKILL.md directories from $CODEX_HOME/skills, the same format Claude
# Code uses, so a skill written for one works in the other. Nothing is installed
# by default: the point of --skills-from is that you choose the set. A skill
# directory that already exists is left alone, so re-running never overwrites a
# copy you edited.

install_skills() {
  [[ -n "$SKILLS_FROM" ]] || return 0
  if [[ ! -d "$SKILLS_FROM" ]]; then
    warn "no such skills directory: $SKILLS_FROM"
    return 0
  fi

  local target_dir="$CODEX_HOME_DIR/skills"
  local count=0 skipped=0 dir name
  while IFS= read -r dir; do
    [[ -n "$dir" ]] || continue
    name="$(basename -- "$(dirname -- "$dir")")"
    # skills/<category>/<skill>/SKILL.md is zynu-claude's layout; a flat
    # skills/<skill>/SKILL.md works too.
    if [[ ! -f "$dir" ]]; then continue; fi
    local skill_dir
    skill_dir="$(dirname -- "$dir")"
    name="$(basename -- "$skill_dir")"
    if [[ -e "$target_dir/$name" ]]; then
      skipped=$((skipped + 1))
      continue
    fi
    run mkdir -p -- "$target_dir"
    if (( DRY_RUN )); then
      dim "would install skill $name -> $target_dir/$name"
    else
      cp -a -- "$skill_dir" "$target_dir/$name"
      record_state "$target_dir/$name" "skill"
    fi
    count=$((count + 1))
  done < <(find "$SKILLS_FROM" -name SKILL.md -type f 2>/dev/null | sort)

  if (( count )); then
    ok "installed $count skill(s) into $target_dir"
  fi
  (( skipped )) && dim "left $skipped existing skill(s) untouched"
  return 0
}

# --- PATH --------------------------------------------------------------------

ensure_path() {
  case ":$PATH:" in
    *":$BIN_DIR:"*) say "$BIN_DIR is already on PATH" ;;
    *)
      warn "$BIN_DIR is not on PATH in this shell."
      dim "    export PATH=\"$BIN_DIR:\$PATH\""
      ;;
  esac

  # 1. environment.d — read by systemd user sessions; this is what makes a new
  #    desktop session see the directory without touching a shell rc.
  if [[ -f "$ENVD_CONF" ]] && grep -qF "$BIN_DIR" "$ENVD_CONF"; then
    say "$ENVD_CONF already carries $BIN_DIR"
  else
    run mkdir -p -- "$ENVD_DIR"
    if (( DRY_RUN )); then
      dim "would append to $ENVD_CONF: PATH=$BIN_DIR:\$PATH"
    else
      printf '# Managed by zynu-codex install.sh. Re-run install.sh to update.\n' >>"$ENVD_CONF"
      printf 'PATH=%s:$PATH\n' "$BIN_DIR" >>"$ENVD_CONF"
      say "added $BIN_DIR to $ENVD_CONF"
    fi
  fi

  # 2. shell rc marker block — secondary, covers shells that do not read
  #    environment.d.
  (( TOUCH_RC )) || { say "skipping shell rc (--no-rc)"; return 0; }
  local rc="$HOME/.bashrc"
  [[ -f "$HOME/.zshrc" && ! -f "$rc" ]] && rc="$HOME/.zshrc"
  if [[ -f "$rc" ]] && grep -qF "$MARKER_BEGIN" "$rc"; then
    say "shell rc already configured"
    return 0
  fi
  backup_if_exists "$rc"
  say "adding $BIN_DIR to PATH in $rc"
  if (( DRY_RUN )); then
    dim "would append the zynu-codex block to $rc"
  else
    {
      printf '\n%s\n' "$MARKER_BEGIN"
      printf '# Added by zynu-codex install.sh; remove with install.sh --uninstall.\n'
      printf 'export PATH="%s:$PATH"\n' "$BIN_DIR"
      printf '%s\n' "$MARKER_END"
    } >>"$rc"
  fi
}

# --- warnings about inherited config -----------------------------------------
#
# A shell that exports ANTHROPIC_BASE_URL or an OPENAI_BASE_URL is aimed at
# something else. zynu-codex passes its own route explicitly, so it wins, but a
# user debugging "why is it hitting the wrong host" deserves to be told.

warn_inherited() {
  local v
  for v in ANTHROPIC_BASE_URL ANTHROPIC_API_KEY OPENAI_BASE_URL OPENAI_API_KEY; do
    [[ -n "${!v:-}" ]] || continue
    case "$v" in
      ANTHROPIC_*) warn "$v is set in this shell; zynu-codex does not use it (Codex speaks the Responses API, not Anthropic Messages)" ;;
      OPENAI_*)    warn "$v is set in this shell; zynu-codex passes its own route and ignores it" ;;
    esac
  done
  if [[ -f "$CODEX_HOME_DIR/config.toml" ]] && grep -qE '^\s*model_provider\s*=' "$CODEX_HOME_DIR/config.toml" 2>/dev/null; then
    dim "note: $CODEX_HOME_DIR/config.toml sets model_provider; zynu-codex's -c override wins for its own sessions"
  fi
}

# --- main --------------------------------------------------------------------

section() { printf '\n%s%s%s\n' "$C_SAY" "$1" "$C_OFF"; }

section "installing zynu-codex"
say "package:  $SRC_DIR"
say "bin dir:  $BIN_DIR"
say "state:    $STATE_DIR"
run mkdir -p -- "$BIN_DIR"
run mkdir -p -- "$STATE_DIR"
run chmod 700 -- "$STATE_DIR"

install_file "$SRC_DIR/scripts/zynu-codex"            "$BIN_DIR/zynu-codex" 755
install_file "$SRC_DIR/scripts/zynu-codex-update.sh"  "$BIN_DIR/zynu-codex-update.sh" 755
install_file "$SRC_DIR/scripts/zynu-codex-instructions.md" "$BIN_DIR/zynu-codex-instructions.md" 644

# One pinned entry point per provider, so `zynu-groq`, `zynu-openrouter` and the
# rest skip the provider menu.
if [[ -d "$SRC_DIR/scripts/entrypoints" ]]; then
  for _entry in "$SRC_DIR"/scripts/entrypoints/zynu-*; do
    [[ -f "$_entry" ]] || continue
    install_file "$_entry" "$BIN_DIR/$(basename -- "$_entry")" 755
  done
fi

write_update_conf
install_skills
ensure_path
warn_inherited

section "done"
ok "try:  zynu-codex --version"
say "zynu-codex routes to any of: ${ZYNU_CODEX_PROVIDERS:-openrouter tokenharbor coarena kenari crowllm logfare groq}"
dim "  Run zynu-codex and pick a provider; it asks for that provider's key once"
dim "  and remembers it in $STATE_DIR (mode 600)."
dim "  Pin one with its shim: $(cd "$SRC_DIR/scripts/entrypoints" 2>/dev/null && ls zynu-* 2>/dev/null | tr '\n' ' ')"
dim "  Numes is not routed here; NVIDIA works via LiteLLM; use zynu-claude for those."
dim ""
dim "  Skills are opt-in: ./install.sh --skills-from ~/Tools/Zynu-Claude/skills"
