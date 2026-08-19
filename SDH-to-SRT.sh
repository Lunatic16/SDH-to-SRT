#!/usr/bin/env bash
#
# SDH-to-SRT.sh — strip SDH annotations from subtitle files
#
# Removes bracketed sound-cue annotations -- (parens), [brackets], and
# optionally {braces}, ♪ music notes ♪, and speaker labels ("JOHN:",
# leading "- ") -- to turn an SDH (Subtitles for the Deaf and
# Hard-of-hearing) track into a plain dialogue-only SRT.
#
# Parenthesis and bracket removal is nesting-aware, so "((a) b)" is
# fully stripped rather than leaving stray delimiters behind.
#
# Usage:
#   ./SDH-to-SRT.sh [OPTIONS] FILE [FILE ...]
#   ./SDH-to-SRT.sh [OPTIONS] DIR ...        (with -r/--recursive)
#   echo "Hello (test) world!" | ./SDH-to-SRT.sh [OPTIONS]
#
# Options:
#   -n, --dry-run        Show what would change; don't write anything
#   -v, --verbose        Print per-file removal counts
#   -B, --no-backup      Don't write a .bak file before editing
#       --ext SUFFIX      Backup suffix (default: .bak)
#   -r, --recursive       Treat arguments as directories; process all
#                          *.srt files under them
#       --braces          Also strip {braces}          (off by default)
#       --music           Also strip ♪ music note cues  (off by default)
#       --speakers         Also strip speaker labels     (off by default)
#                          (leading "- " and "NAME:" cues)
#       --no-parens        Don't strip (parens)          (on by default)
#       --no-brackets      Don't strip [brackets]        (on by default)
#       --all              Enable every strip category (parens, brackets,
#                          braces, music, speakers)
#       --restore          Restore FILE from its backup instead of processing
#   -h, --help             Show this help message
#
# A summary is always printed after processing: files updated/skipped/
# errored, plus a per-category breakdown of everything removed across
# all files (e.g. "parens:4, brackets:2 (6 total across all files)").
# In --dry-run mode the breakdown is phrased as "Would remove ...".
#
# Each in-place edit creates a backup first (see --no-backup / --ext).

set -uo pipefail

readonly SCRIPT_DIR="$(
  # Resolve the script's real directory even when invoked through a
  # symlink (e.g. one placed on $PATH), by following symlinks until we
  # land on the actual file.
  src="${BASH_SOURCE[0]}"
  while [[ -h "$src" ]]; do
    dir="$(cd -P -- "$(dirname -- "$src")" &>/dev/null && pwd)"
    src="$(readlink -- "$src")"
    [[ "$src" != /* ]] && src="$dir/$src"
  done
  cd -P -- "$(dirname -- "$src")" &>/dev/null && pwd
)"
readonly TRANSFORM_PL="$SCRIPT_DIR/transform.pl"

readonly C_RED=$'\033[31m'
readonly C_GREEN=$'\033[32m'
readonly C_YELLOW=$'\033[33m'
readonly C_DIM=$'\033[2m'
readonly C_BOLD=$'\033[1m'
readonly C_RESET=$'\033[0m'

# ---- defaults -------------------------------------------------------------
do_parens=1
do_brackets=1
do_braces=0
do_music=0
do_speakers=0

dry_run=0
verbose=0
make_backup=1
backup_ext=".bak"
recursive=0
restore_mode=0

updated_count=0
skipped_count=0
error_count=0
declare -A agg_counts=([parens]=0 [brackets]=0 [braces]=0 [music]=0 [speakers]=0 [blanks]=0)

usage() {
  # Print everything between the second and the "set -uo" line of this
  # file's header comment, i.e. the Usage/Options block above.
  sed -n '2,/^# Each in-place/p' "${BASH_SOURCE[0]}" | sed 's/^#//; s/^ //'
}

# ---- arg parsing ------------------------------------------------------------
files=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    -n|--dry-run)   dry_run=1 ;;
    -v|--verbose)   verbose=1 ;;
    -B|--no-backup) make_backup=0 ;;
    --ext)          backup_ext="${2:?--ext requires a value}"; shift ;;
    -r|--recursive) recursive=1 ;;
    --braces)       do_braces=1 ;;
    --music)        do_music=1 ;;
    --speakers)     do_speakers=1 ;;
    --no-parens)    do_parens=0 ;;
    --no-brackets)  do_brackets=0 ;;
    --all)          do_parens=1; do_brackets=1; do_braces=1; do_music=1; do_speakers=1 ;;
    --restore)      restore_mode=1 ;;
    -h|--help)      usage; exit 0 ;;
    --)             shift; files+=("$@"); break ;;
    -*)
      echo "${C_RED}Error:${C_RESET} unknown option '$1'" >&2
      echo "Run '${0##*/} --help' for usage." >&2
      exit 2
      ;;
    *) files+=("$1") ;;
  esac
  shift
done

# ---- helpers ----------------------------------------------------------------

# Expand directory args into their *.srt files when --recursive is set.
expand_targets() {
  local target expanded=()
  for target in "${files[@]}"; do
    if [[ -d "$target" && "$recursive" -eq 1 ]]; then
      while IFS= read -r -d '' f; do
        expanded+=("$f")
      done < <(find "$target" -type f -iname '*.srt' -print0 | sort -z)
    else
      expanded+=("$target")
    fi
  done
  files=("${expanded[@]}")
}

# Looks-like-SRT heuristic: at least one "-->" timestamp line.
looks_like_srt() {
  grep -q -- '-->' "$1" 2>/dev/null
}

# Run the transform, writing transformed content to stdout and
# "category=count" lines into the count-file path given as $2.
# NOTE: $2 must be created by the caller *before* calling this function
# (e.g. via mktemp) rather than inside it -- this function is normally
# invoked via command substitution ("$(run_transform ...)"), which runs
# it in a subshell, so any variable it assigned internally would be
# lost once that subshell exits.
run_transform() {
  local input_file="$1" count_file="$2"
  SDH_DO_PARENS="$do_parens" \
  SDH_DO_BRACKETS="$do_brackets" \
  SDH_DO_BRACES="$do_braces" \
  SDH_DO_MUSIC="$do_music" \
  SDH_DO_SPEAKERS="$do_speakers" \
  SDH_COUNT_FD=3 \
    perl -CIO "$TRANSFORM_PL" < "$input_file" 3>"$count_file"
}

print_counts() {
  local prefix="$1" count_file="$2"
  local line total=0
  local -a parts=()
  while IFS='=' read -r key val; do
    total=$((total + val))
    [[ "$val" -gt 0 ]] && parts+=("$key:$val")
  done < "$count_file"
  if [[ "${#parts[@]}" -eq 0 ]]; then
    echo "  ${C_DIM}${prefix}no changes${C_RESET}"
  else
    local joined
    joined="$(IFS=', '; echo "${parts[*]}")"
    echo "  ${C_DIM}${prefix}${joined} ${C_BOLD}(${total} total)${C_RESET}"
  fi
}

# Fold a file's "category=count" lines into the running agg_counts totals,
# so the closing summary can report removals across the whole run.
accumulate_counts() {
  local count_file="$1"
  local key val
  while IFS='=' read -r key val; do
    agg_counts["$key"]=$(( agg_counts["$key"] + val ))
  done < "$count_file"
}

restore_file() {
  local file="$1" backup="${file}${backup_ext}"
  if [[ ! -f "$backup" ]]; then
    echo "${C_RED}Error:${C_RESET} no backup '$backup' for '$file'." >&2
    error_count=$((error_count + 1))
    return
  fi
  if [[ "$dry_run" -eq 1 ]]; then
    echo "${C_YELLOW}Would restore${C_RESET} '$file' from '$backup'"
  else
    mv -- "$backup" "$file"
    echo "${C_GREEN}Restored${C_RESET} '$file' from '$backup'"
  fi
  updated_count=$((updated_count + 1))
}

process_file() {
  local file="$1"

  if [[ ! -f "$file" ]]; then
    echo "${C_RED}Error:${C_RESET} file '$file' not found." >&2
    error_count=$((error_count + 1))
    return
  fi

  if [[ "$restore_mode" -eq 1 ]]; then
    restore_file "$file"
    return
  fi

  if ! looks_like_srt "$file"; then
    echo "${C_YELLOW}Warning:${C_RESET} '$file' has no '-->' timestamp lines — doesn't look like an SRT. Skipping." >&2
    skipped_count=$((skipped_count + 1))
    return
  fi

  local count_file transformed
  count_file="$(mktemp)"
  transformed="$(run_transform "$file" "$count_file")"

  if [[ "$dry_run" -eq 1 ]]; then
    if diff -q <(printf '%s\n' "$transformed") "$file" >/dev/null 2>&1; then
      echo "${C_DIM}No change${C_RESET} '$file'"
    else
      echo "${C_YELLOW}Would update${C_RESET} '$file':"
      diff -u --label "$file (before)" --label "$file (after)" \
        "$file" <(printf '%s\n' "$transformed") | tail -n +3 || true
      [[ "$verbose" -eq 1 ]] && print_counts "" "$count_file"
    fi
    accumulate_counts "$count_file"
    rm -f "$count_file"
    return
  fi

  if [[ "$make_backup" -eq 1 ]]; then
    cp -- "$file" "${file}${backup_ext}"
  fi

  printf '%s\n' "$transformed" > "$file"
  echo "${C_GREEN}Updated${C_RESET} '$file'$([[ "$make_backup" -eq 1 ]] && echo " ${C_DIM}(backup: '${file}${backup_ext}')${C_RESET}")"
  [[ "$verbose" -eq 1 ]] && print_counts "" "$count_file"
  accumulate_counts "$count_file"
  rm -f "$count_file"

  updated_count=$((updated_count + 1))
}

print_summary() {
  local verb="removed"
  [[ "$dry_run" -eq 1 ]] && verb="would remove"

  echo
  echo "${C_BOLD}Summary:${C_RESET} ${C_GREEN}${updated_count} updated${C_RESET}, ${C_YELLOW}${skipped_count} skipped${C_RESET}, ${C_RED}${error_count} errors${C_RESET}"

  local key total=0
  local -a parts=()
  for key in parens brackets braces music speakers blanks; do
    total=$((total + agg_counts["$key"]))
    [[ "${agg_counts[$key]}" -gt 0 ]] && parts+=("$key:${agg_counts[$key]}")
  done

  if [[ "$total" -gt 0 ]]; then
    local joined
    joined="$(IFS=', '; echo "${parts[*]}")"
    echo "  ${C_DIM}${verb^} ${joined} ${C_BOLD}(${total} total across all files)${C_RESET}"
  fi
}

# ---- main -------------------------------------------------------------------
main() {
  if [[ ! -f "$TRANSFORM_PL" ]]; then
    echo "${C_RED}Error:${C_RESET} companion file 'transform.pl' not found next to this script." >&2
    exit 1
  fi

  if [[ "${#files[@]}" -eq 0 ]]; then
    # No files given: filter stdin -> stdout, no backups/summary involved.
    SDH_DO_PARENS="$do_parens" \
    SDH_DO_BRACKETS="$do_brackets" \
    SDH_DO_BRACES="$do_braces" \
    SDH_DO_MUSIC="$do_music" \
    SDH_DO_SPEAKERS="$do_speakers" \
      perl -CIO "$TRANSFORM_PL"
    return
  fi

  expand_targets

  if [[ "${#files[@]}" -eq 0 ]]; then
    echo "${C_YELLOW}Warning:${C_RESET} no .srt files found." >&2
    exit 0
  fi

  local file
  for file in "${files[@]}"; do
    process_file "$file"
  done

  if [[ "$restore_mode" -eq 1 ]]; then
    echo
    echo "${C_BOLD}Summary:${C_RESET} ${C_GREEN}${updated_count} restored${C_RESET}, ${C_RED}${error_count} errors${C_RESET}"
  else
    print_summary
  fi

  [[ "$error_count" -gt 0 ]] && return 1
  return 0
}

main
