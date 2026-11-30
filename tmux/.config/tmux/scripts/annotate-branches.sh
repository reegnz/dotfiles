#!/usr/bin/env bash
# annotate-branches.sh <repo-root> [local|all]
# Prints branches for fzf (--ansi) as three columns:
#   1. branch glyph + name: glyph coloured by state: green = worktree + window,
#      yellow = worktree, no window, grey = branch only; remote-only (all mode) is
#      magenta with "<none>" in place of the name
#   2. upstream in the same colour as the glyph (red if gone): origin/<name>, then
#      ⇡N (commits to push) / ⇣N (commits to pull), or "gone", or "no upstream"
#   3. worktree path relative to the repo root (blank for the main checkout)
# Field 2 is the branch name, so the picker's {2} extracts it (PR rows keep the number there too).
# Remote-only rows put "<none>" in field 2 and origin/<branch> in field 3.
# "all" appends remote branches that have no local counterpart, by short name;
# picking one makes tmux-worktree.sh create a local tracking branch.
set -euo pipefail
root="$1"
mode="${2:-local}"

# ---- constants --------------------------------------------------------------

BRANCH_GLYPH=$'\xef\x84\xa6' # nf-fa-code_branch (U+F126)
GREEN=$'\e[32m'
YELLOW=$'\e[33m'
GREY=$'\e[90m'
MAGENTA=$'\e[35m'
RED=$'\e[31m'
RESET=$'\e[0m'

# ---- facts (one stream per awk input file) ----------------------------------

# Paths with a window open, across all sessions.
windows() { tmux list-windows -a -F '#{pane_current_path}' 2>/dev/null || true; }
# Local branches, sorted, tab-separated:
#   "<branch><TAB><worktree-path><TAB><upstream-short><TAB><ahead/behind>"
# worktree-path & upstream-short are empty when absent; the track field is git's
# "ahead N, behind M" / "gone" / "" (empty == tracked and in sync).
# The default branch (origin/HEAD) comes first; the rest keep refname order.
locals() {
  local def; def=$(git -C "$root" symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null || true)
  git -C "$root" for-each-ref --sort=refname \
    --format='%(refname:short)%09%(worktreepath)%09%(upstream:short)%09%(upstream:track,nobracket)' refs/heads |
    awk -F '\t' -v def="${def#origin/}" '{ print ($1 == def ? 0 : 1) "\t" $0 }' | sort -s -t $'\t' -k1,1n | cut -f2-
}
# Remote-tracking refs as "<remote>/<branch>", sorted (only in "all" mode).
remotes() {
  [[ "$mode" == all ]] || return 0
  git -C "$root" for-each-ref --sort=refname --format='%(refname:lstrip=2)' refs/remotes
}

# ---- classify, size, print -------------------------------------------------

# Rows are buffered so widths come from what is actually printed: column 1 from the
# longest shown name, column 2 from the longest upstream (+ suffix) on rows that get
# a path. Each input file is labelled by a kind=... assignment, evaluated between files.
awk -F '\t' -v glyph="$BRANCH_GLYPH" -v root="$root" \
  -v green="$GREEN" -v yellow="$YELLOW" -v grey="$GREY" -v magenta="$MAGENTA" -v red="$RED" -v reset="$RESET" '
    function pad(n) { return n > 0 ? sprintf("%" n "s", "") : "" }

    # Visible width of the ahead/behind or gone suffix; each arrow is one cell.
    function suffix_width(track,   ahead, behind, w) {
      if (track == "gone") return 5                       # " gone"
      ahead = behind = 0
      if (match(track, /ahead [0-9]+/))  ahead  = substr(track, RSTART + 6, RLENGTH - 6)
      if (match(track, /behind [0-9]+/)) behind = substr(track, RSTART + 7, RLENGTH - 7)
      w = 0
      if (ahead  + 0 > 0) w += 2 + length(ahead)          # " ⇡N"
      if (behind + 0 > 0) w += 2 + length(behind)         # " ⇣N"
      return w
    }

    # Column 2 text: upstream name and suffix, in colour (gone is always red).
    function upcell(i,   c, up, track, ahead, behind, s) {
      up = R_up[i]; track = R_track[i]; c = R_colour[i]
      if (R_remote[i]) return magenta up reset
      if (up == "") return c "no upstream" reset
      if (track == "gone") return red up reset " " red "gone" reset
      s = ""
      ahead = behind = 0
      if (match(track, /ahead [0-9]+/))  ahead  = substr(track, RSTART + 6, RLENGTH - 6)
      if (match(track, /behind [0-9]+/)) behind = substr(track, RSTART + 7, RLENGTH - 7)
      if (ahead  + 0 > 0) s = s " " c "⇡" ahead reset
      if (behind + 0 > 0) s = s " " c "⇣" behind reset
      return c up reset s
    }
    function upwidth(i) {
      if (R_remote[i]) return 0
      return (R_up[i] == "" ? 11 : length(R_up[i])) + (R_up[i] == "" ? 0 : suffix_width(R_track[i]))
    }

    # Worktree path for display, relative to the repo root; empty for the main checkout.
    function relpath(path) { if (path == root) return ""
                             if (index(path, root "/") == 1) return substr(path, length(root) + 2)
                             return path }

    kind == "window" { window[$0]; next }            # vivify: a window sits at this path
    kind == "local"  { local[$1]; n++
                       R_name[n] = $1; R_up[n] = $3; R_track[n] = $4; R_remote[n] = 0
                       R_loc[n] = relpath($2)        # empty = main checkout, no path shown
                       R_has_loc[n] = ($2 != "")
                       R_colour[n] = ($2 == "") ? grey : ($2 in window) ? green : yellow
                       next }
    kind == "remote" { short = $1; sub(/^[^\/]*\//, "", short)   # branch part of origin/<branch>
                       if (short == "HEAD") next               # the origin/HEAD pointer
                       if (short in local || short in seen) next  # already a local branch / another remote
                       seen[short]; n++
                       R_name[n] = "<none>"; R_up[n] = $1; R_track[n] = ""; R_remote[n] = 1
                       R_loc[n] = ""; R_has_loc[n] = 0; R_colour[n] = magenta }

    END {
      w1 = 0; w2 = 0
      for (i = 1; i <= n; i++) {
        if (length(R_name[i]) > w1) w1 = length(R_name[i])
        if (R_has_loc[i] && upwidth(i) > w2) w2 = upwidth(i)
      }
      for (i = 1; i <= n; i++) {
        line = R_colour[i] glyph reset " " R_name[i] pad(w1 - length(R_name[i])) "  "
        if (R_has_loc[i]) {
          line = line upcell(i) pad(w2 - upwidth(i)) "  " grey R_loc[i] reset
        } else line = line upcell(i)
        print line
      }
    }
  ' \
  kind=window <(windows) \
  kind=local <(locals) \
  kind=remote <(remotes)
