<div align="center">

# 🎬 SDH-to-SRT

**Strip SDH annotations from subtitle files — sound cues, music notes, speaker labels — leaving clean, plain-dialogue `.srt` behind.**

[![Bash](https://img.shields.io/badge/bash-5%2B-4EAA25?logo=gnubash&logoColor=white)](https://www.gnu.org/software/bash/)
[![Perl](https://img.shields.io/badge/perl-core%20only-39457E?logo=perl&logoColor=white)](https://www.perl.org/)
[![Platform](https://img.shields.io/badge/platform-linux%20%7C%20macos%20%7C%20wsl-lightgrey)]()
[![License](https://img.shields.io/badge/license-unspecified-inactive)]()

</div>

---

SDH (Subtitles for the Deaf and Hard-of-hearing) tracks are great for accessibility but noisy if you just want dialogue:

```text
- JOHN: Hello there. (sighs) [door creaks] ♪ tense music ♪
```

`SDH-to-SRT` turns that into:

```text
Hello there.
```

...in place, safely, with backups, dry-run previews, and a summary of exactly what was removed.

## ✨ Features

- 🪆 **Nesting-aware removal** of `(parens)` and `[brackets]` — `((a) b)` is fully stripped instead of leaving stray delimiters behind
- 🧵 **Same-line matching only** — an unbalanced or stray delimiter never swallows content across subtitle blocks; unmatched text is left as-is
- 🧹 **No orphaned blank lines** — when an entire line is nothing but a stripped cue (e.g. a speaker description like (Raymond and others) sitting alone above the dialogue line), that line is collapsed away instead of leaving a blank line that breaks SRT parsing. Genuine separator blank lines between cues are left untouched.
- 🎚️ Optional stripping of `{braces}`, `♪ music note ♪` cues, and speaker labels (leading `- ` dashes, `NAME:` cues)
- 👀 **Dry-run mode** with unified diffs before you commit to anything
- 🔢 Per-category removal counts, per-file and as a run-wide summary
- 💾 Automatic `.bak` backups (configurable or skippable), with a one-step `--restore`
- 📁 Recursive directory processing
- 🔌 Works as an in-place file editor **or** a stdin → stdout filter

## 📋 Requirements

- `bash`
- `perl` — core install only, no non-core modules required

No build step, no dependencies to install. Tested on Linux; should work anywhere with bash and perl (macOS, WSL, etc.).

## 📂 Project structure

| File            | Purpose                                                                                              |
|------------------|-------------------------------------------------------------------------------------------------------|
| `SDH-to-SRT.sh` | CLI: argument parsing, file/directory handling, backups, dry-run diffing, summaries                  |
| `transform.pl`  | The actual text transform — applies the enabled strip rules and reports per-category match counts     |

> **Note:** both files must live in the same directory. The shell script
> locates `transform.pl` next to itself (even through a symlink) and
> exits with an error if it's missing.

## 🚀 Installation

```bash
git clone <this-repo>
cd sdh-to-srt
chmod +x SDH-to-SRT.sh
```

Optionally symlink it onto your `$PATH`:

```bash
ln -s "$(pwd)/SDH-to-SRT.sh" ~/.local/bin/sdh-to-srt
```

The symlink still finds `transform.pl` correctly — the script resolves its own real location rather than the symlink's directory.

## 🛠️ Usage

```bash
# Edit a file in place (creates movie.srt.bak first)
./SDH-to-SRT.sh movie.srt

# Multiple files at once
./SDH-to-SRT.sh episode01.srt episode02.srt episode03.srt

# Every .srt file under a directory tree
./SDH-to-SRT.sh -r ./Season-1/

# Preview changes without touching anything
./SDH-to-SRT.sh -n movie.srt

# Preview + see exactly what would be removed, and how much
./SDH-to-SRT.sh -n -v --all movie.srt

# Pipe / filter mode (no files touched, no backups)
echo "Hello (test) world!" | ./SDH-to-SRT.sh

# Undo: restore the original from its .bak backup
./SDH-to-SRT.sh --restore movie.srt
```

## 🎯 What gets stripped

| Category    | Example            | Default                          |
|-------------|---------------------|-----------------------------------|
| Parens      | `(sighs)`           | ✅ on                              |
| Brackets    | `[door creaks]`     | ✅ on                              |
| Braces      | `{static}`          | ⬜ off — enable with `--braces`   |
| Music notes | `♪ some lyrics ♪`   | ⬜ off — enable with `--music`    |
| Speakers    | `- `, `JOHN:`       | ⬜ off — enable with `--speakers` |

Turn everything on at once with `--all`, or disable a default with `--no-parens` / `--no-brackets`.

## ⚙️ Options

<details>
<summary>Click to expand full option reference</summary>

```
  -n, --dry-run       Show what would change; don't write anything
  -v, --verbose       Print per-file removal counts
  -B, --no-backup     Don't write a .bak file before editing
      --ext SUFFIX    Backup suffix (default: .bak)
  -r, --recursive     Treat arguments as directories; process all
                       *.srt files under them
      --braces        Also strip {braces}          (off by default)
      --music         Also strip ♪ music note cues  (off by default)
      --speakers      Also strip speaker labels     (off by default)
                       (leading "- " and "NAME:" cues)
      --no-parens     Don't strip (parens)          (on by default)
      --no-brackets   Don't strip [brackets]        (on by default)
      --all           Enable every strip category (parens, brackets,
                       braces, music, speakers)
      --restore       Restore FILE from its backup instead of processing
  -h, --help          Show this help message
```

</details>

Run `./SDH-to-SRT.sh --help` any time to see this straight from the script.

## 🔒 Backups & safety

- Every in-place edit writes a backup first (`movie.srt` → `movie.srt.bak`) unless you pass `-B`/`--no-backup`, or a custom suffix via `--ext`.
- `--restore FILE` moves the backup back over the original — a one-step undo.
- Files with no `-->` timestamp line are detected as "doesn't look like an SRT" and skipped rather than edited.
- Matching never crosses line boundaries, so an unbalanced or stray delimiter (e.g. a lone `(` with no matching `)` anywhere nearby) is left untouched instead of deleting everything up to the next unrelated closing delimiter.
- A line that's fully emptied by stripping (e.g. an SDH speaker description on its own line) is dropped entirely rather than left behind as a blank line, so multi-line cue blocks stay valid SRT.

## 📊 Output & summary

Every run (aside from pure stdin filtering) ends with a summary:

```text
Summary: 3 updated, 1 skipped, 0 errors
  Removed parens:12, brackets:5, music:2 (19 total across all files)
```

- Per-category counts only appear if something was actually removed.
- In `--dry-run` mode the line reads `Would remove ...` instead of `Removed ...`, since nothing was written.
- `-v`/`--verbose` additionally prints a per-file breakdown right after each file is processed.

## 🚦 Exit codes

| Code | Meaning                                        |
|------|-------------------------------------------------|
| `0`  | Success, no errors                              |
| `1`  | One or more files failed (missing file, etc.)   |
| `2`  | Bad command-line usage                          |

## 📄 License

No license specified — add one if you plan to share or accept contributions to this repo.
