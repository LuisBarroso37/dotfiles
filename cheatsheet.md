# Dev Cheatsheet

## tmux

> Tmux and herdr both use `Ctrl+b` as the prefix key.
> If tmux runs inside herdr, press `Ctrl+b` twice before the tmux command key.

### Splits & Panes

| Action | Key |
|--------|-----|
| Split vertically (pane right) | `Ctrl+b \|` |
| Split horizontally (pane below) | `Ctrl+b -` |
| Switch pane | `Ctrl+b h/j/k/l` |
| Close current pane (no prompt) | `Ctrl+b x` |
| Zoom pane (toggle fullscreen) | `Ctrl+b z` |
| Resize pane | `Ctrl+b H/J/K/L` (repeatable) |

### Windows (tabs)

| Action | Key |
|--------|-----|
| New window (in current path) | `Ctrl+b c` |
| Next window | `Ctrl+b n` |
| Previous window | `Ctrl+b p` |
| Pick window by number | `Ctrl+b 1–9` |
| Last window | `Ctrl+b Tab` (stock `Ctrl+b l`; `l` is rebound to pane right) |
| Rename window | `Ctrl+b ,` |
| Close window | `Ctrl+b &` |

### Sessions

| Action | Key |
|--------|-----|
| Open session picker (sesh) | `Ctrl+b T` |
| Switch to last session | `Ctrl+b S` |
| New session | `tmux new -s name` |
| Detach | `Ctrl+b d` |
| List sessions | `tmux ls` |
| Attach to session | `tmux attach -t name` |

> `Ctrl+b S`, not the stock `Ctrl+b L` — `L` is rebound to "resize pane right".
> Worth having with one session per worktree and `detach-on-destroy off`.
>
> Outside tmux, `s` opens sesh's built-in picker. It works before a tmux
> server exists; inside tmux, `Ctrl+b T` opens it in a popup.

---

## herdr

> Herdr uses the same `Ctrl+b` prefix as tmux. Press the prefix, release it,
> then press the key. `Ctrl+b ?` lists every binding.

| Action | Key |
|--------|-----|
| New tab | `Ctrl+b c` |
| Next / previous tab | `Ctrl+b n` / `Ctrl+b p` |
| Split right / split below | `Ctrl+b v` / `Ctrl+b -` |
| Move between panes | `Ctrl+b h/j/k/l` |
| Swap pane with a neighbor | `Ctrl+b H/J/K/L` |
| Zoom pane | `Ctrl+b z` |
| Close pane | `Ctrl+b x` |
| Resize mode | `Ctrl+b r` |
| Copy mode | `Ctrl+b [` |
| Workspace picker | `Ctrl+b w` |
| New workspace | `Ctrl+b N` |
| Session navigator (goto) | `Ctrl+b g` |
| Next / previous agent | `Ctrl+b Alt+j` / `Ctrl+b Alt+k` (set in the config) |
| Toggle sidebar | `Ctrl+b b` |
| Detach, keep everything running | `Ctrl+b q` |

> Agent cycling uses `Alt`, because `Ctrl+b J/K` swap panes. In navigate mode,
> `j`/`k` move through workspaces and `Ctrl+j` / `Ctrl+k` move between panes.

---

## GitLab tokens (opread)

> Three GitLab personal access tokens live in 1Password and are fetched **on
> demand** — never at shell startup, because a cold `op read` wakes the desktop
> app for a biometric unlock (~6-8s; ~1.2s warm).

| Command | Effect |
| --- | --- |
| `opread` | all three (same as `opread all`) |
| `opread npm` | exports `GITLAB_NPM_REGISTRY_TOKEN`, which `~/.npmrc` interpolates as `${GITLAB_NPM_REGISTRY_TOKEN}` |
| `opread tf` | exports `TF_TOKEN_gitlab_com`, read natively by Terraform ≥ 1.2 — no `~/.terraformrc` needed |
| `opread go` | writes `~/.netrc` (mode 600) with the golang-private-modules token |

Selectors accept long spellings and commas: `opread terraform,golang`.

**npm and terraform read a reference; go can't.** Both env vars point at a
1Password path, so no token is ever written to disk for them. Go is different:
its own HTTP client authenticates the go-import discovery GET it needs for a
nested GitLab group path (this project's modules aren't at the repo root, so
Go can't skip discovery the way it does for GitHub) using `~/.netrc`, and
`.netrc`'s format holds a literal password, never a reference — there is
nothing to interpolate. A `GOAUTH="git $HOME"` + `op read`-backed git credential
helper (the old `~/.local/bin/git-credential-op-gitlab`, wired into
`~/.config/git/config`) was tried and **does not work**: instrumented it and
confirmed the helper is never even called for that discovery request — GitLab
isn't in `cmd/go`'s hardcoded VCS-host table, the unauthenticated discovery GET
404s, and `go` falls back to guessing the repo root from the first two path
segments, which is wrong for a nested group and fails with a
"project not found" `git ls-remote` error. So `opread go` writes the literal
token to `~/.netrc` instead — still pulled fresh from 1Password on demand, never
pasted by hand or committed anywhere, just landing in a file because that's the
only format Go's discovery step actually honors.

---

## Git worktrees (Worktrunk + sesh)

Worktrunk owns worktree paths and safe branch removal; sesh owns tmux sessions.
New worktrees live under `<main-checkout>/<repo>/<branch-slug>`, with a hash
suffix when sanitizing would collide. Existing worktrees created with the old
`wtc`/`wth` helpers still work: Worktrunk finds them from Git's worktree list.

| Action | Command |
|--------|---------|
| Create a branch and worktree | `wt switch -c ICP-1234-desc` (new branches start from the default branch; `--base @` starts from your current HEAD) |
| Switch to a branch with a worktree | `wt switch ICP-1234-desc` or `wt switch` for the interactive picker |
| Return to the default branch worktree | `wt switch ^` |
| See worktrees and their changes | `wt list` |
| Rebase on current default branch | `git fetch origin && git rebase --autostash origin/main` (substitute the actual default branch) |
| Remove a worktree and, if fully integrated, its branch | `wt remove ICP-1234-desc --foreground` |
| Discard a dirty worktree | `wt remove ICP-1234-desc --force --foreground` (branch deletion has a separate `-D` force flag) |
| Open/attach a tmux session in the current worktree | `sesh connect "$PWD"` |
| Switch tmux sessions | `s` outside tmux, `Ctrl+b T` inside it |

`wt remove` checks whether **the current branch tip** adds anything to the
default branch, including squash merges. It keeps unintegrated branches unless
you explicitly use `-D`. Worktrunk does not close a tmux session for you: leave
the session first and close it with `tmux kill-session -t '=repo/branch'` when
you're done. tmux-resurrect saves periodically; if you remove a session between
saves, save again with `Ctrl+b Ctrl+s` so it does not reappear on restart.

To open a worktree in herdr, first `wt switch <branch>` in your shell, then use
herdr's workspace picker (`Ctrl+b w`) or create a workspace from that directory.
Herdr's own worktree UI may use a different path convention; avoid managing
the same checkout's lifecycle with both tools at once. Do not close a herdr
repo-parent workspace just to tidy up — it also closes linked workspaces.

**From Ghostty:** `s` picks a repo and starts/attaches tmux; `wt switch -c
ICP-1234-desc` creates a ticket worktree; `sesh connect "$PWD"` gives it a tmux
session. Use `wt switch` for Git navigation and `Ctrl+b T` to hop between
already-running terminal sessions. `tmux-continuum` saves and restores sessions
across restarts (`Ctrl+b Ctrl+s` to save, `Ctrl+b Ctrl+r` to restore).

---

## yazi

> Keys are yazi's defaults. `~` opens the help menu. Hidden files show by
> default (`show_hidden = true`); `.` toggles them.

| Action | Key |
|--------|-----|
| Move | `h/j/k/l` (parent / down / up / enter) |
| Top of the list | `gg` |
| Open file | `Enter` or `o` |
| Select file / visual mode | `Space` / `v` |
| Yank / cut / paste | `y` / `x` / `p` |
| Trash / delete permanently | `d` / `D` |
| Create (end with `/` for a directory) | `a` |
| Rename | `r` |
| Toggle hidden files | `.` |
| Find in the list, next match | `/` then `n` |
| Filter the list | `f` |
| Search by name (fd) / by content (rg) | `s` / `S` |
| Jump via fzf / zoxide | `z` / `Z` |
| Copy path / filename | `cc` / `cf` |
| Run a shell command | `;` |
| New tab in the current directory | `tt` |
| Quit | `q` |

---

## Atuin

| Action | Key |
|--------|-----|
| Open history search | `Ctrl+r` or `Up` |
| Cycle the filter (global, host, session, directory, workspace) | `Ctrl+r` inside the search |
| Run the selected command | `Enter` (`enter_accept = true`) |
| Put it on the prompt to edit | `Tab` |

> Search uses the daemon (`search_mode = "daemon-fuzzy"`). Syntax: `'wild`
> exact, `^music` prefix, `.mp3$` suffix, `!fire` exclude. The `|` OR
> operator does not work in this mode.

---

## Neovim

> `<leader>` is `Space`.

### Movement

| Action | Key |
|--------|-----|
| Beginning of line | `0` |
| First non-whitespace of line | `^` |
| End of line | `$` |
| Down / up half page | `Ctrl+d` / `Ctrl+u` |
| Top / bottom of file | `gg` / `G` |
| Go to line | `50G` or `:50` |
| Next / prev word | `w` / `b` |
| Next / prev WORD (whitespace-delimited) | `W` / `B` |
| Next occurrence of word under cursor | `*` |
| Same, partial match (no word boundaries) | `g*` |
| Jump to the matching bracket | `%` |
| Find surrounding (mini.surround) | `sf` / `sF` (next / prev) |
| Back / forward (jump list) | `Ctrl+o` / `Ctrl+i` |
| Open link / path under cursor in system handler | `gx` |
| Open the file whose path is under the cursor | `gf` |

**Marks** — drop a bookmark, come back to it later:

| Action | Key |
|--------|-----|
| Mark, file-local | `m` + **lowercase** letter (e.g. `ma`) |
| Mark, reachable from any file | `m` + **UPPERCASE** letter (e.g. `mA`) |
| Jump back, exact line & column | `` ` `` + the letter (`` `a ``) |
| Jump back, first non-blank of the line | `'` + the letter (`'a`) |
| List all marks | `:marks` |

### File & Buffer Navigation

| Action | Key |
|--------|-----|
| Toggle mini.files at the project root | `<leader>e` or `<leader>fe` |
| Toggle mini.files at the working directory | `<leader>E`, `<leader>fE`, or `<leader>fM` |
| Toggle mini.files at the current file | `<leader>fm` |
| Find file (fuzzy) | `<leader><space>` or `<leader>ff` |
| Recent files | `<leader>fr` |
| Switch between open buffers | `<leader>,` |
| Next / prev buffer | `Ctrl+l` / `Ctrl+h` or `]b` / `[b` |
| Close current buffer. Open the dashboard after the last buffer closes. | `<leader>bd` |
| Close other buffers | `<leader>bo` |

### Search & Replace

| Action | Key / Command |
|--------|---------------|
| Search in current file | `/` then type |
| Next / previous match | `n` / `N` |
| Clear search highlight | `Esc` (or `<leader>ur` to also redraw) |
| Search word under cursor (highlight all) | `*` |
| Search text in project (grep) | `<leader>sg` |
| Search word under cursor in project | `<leader>sw` |
| Project-wide find & replace | `<leader>sr` (via **grug-far**) |
| Replace in current file | `:%s/old/new/g` |
| Replace with confirmation | `:%s/old/new/gc` |
| Replace in selection | `:'<,'>s/old/new/g` |

**Find & replace all occurrences of a word in file:**
1. Cursor on the word
2. `*` — highlights all occurrences
3. `cgn` — change first match, type replacement (or nothing to delete), then `Escape`
4. `.` — repeat for each occurrence

The longhand version of the same thing, if `cgn` slips your mind: `*` `N`
(`*` jumps ahead, `N` comes back to where you started) → `ciw` + replacement +
`Escape` → then `n` `.` `n` `.` … `n` moves to the next match, `.` re-runs the
change. `cgn` is the shorter form because it folds the `n` into the repeat.

Or delete all at once after `*`:
- `:%s///g` — empty pattern reuses the `*` search, replaces all with nothing

**Refactor across every file in the project**, when `<leader>sr` (grug-far)
isn't what you want:

```vim
:vim /pattern/ **        " :vimgrep — populate the quickfix list from every file under cwd
:copen                   " inspect the hits before touching anything
:cdo s/old/new/ge | update
```

- `:cdo` runs the command once **per quickfix entry**, not per file.
- The **`e`** flag matters because of that. Two matches on the same line are two
  entries; the first `s/…/…/g` already fixes both, so the second entry's `:s`
  finds nothing, raises `E486: Pattern not found`, and aborts every remaining
  entry. `e` swallows that and lets the run finish.
- `| update` writes each buffer as it goes. **`:cdo` alone does not save
  anything** — the substitution happens in memory and the file on disk is
  unchanged.
- `:cfdo` is the per-*file* variant, which is what you want with `%s`:
  `:cfdo %s/old/new/ge | update`.

### Editing & Text Objects

> `i` = inner (excludes delimiters), `a` = around (includes delimiters). Works with `v`, `d`, `c`, `y`, etc.

| Action | Key |
|--------|-----|
| Yank word under cursor | `yiw` |
| Yank word + surrounding space | `yaw` |
| Select / delete / change / yank inside `{}` | `vi{` / `di{` / `ci{` / `yi{` |
| Select inside `()` | `vi(` |
| Select inside `[]` | `vi[` |
| Select inside `""` | `vi"` |
| Select inside `''` | `vi'` |
| Select inside ` `` ` | `` vi` `` |
| Select inside `<tag>` | `vit` |
| Select current word | `viw` |
| Select current paragraph | `vip` |
| Select around `{}` (incl. braces) | `va{` |
| Change inside `()` | `ci(` |
| Yank inside `[]` | `yi[` |
| Undo / redo | `u` / `Ctrl+r` |
| Select lines (line-visual mode) | `V` then `j`/`k` to extend |
| Reselect the last visual selection | `gv` |
| Move current line or selection down / up | `Alt+j` / `Alt+k` (Mac: `Option+j` / `Option+k`) |
| Join line below onto this one (with a space) | `J` |
| Join with **no** space inserted | `gJ` |
| Paste **before** the cursor | `P` (after is `p`) |
| Re-indent the whole file | `gg=G` |
| Delete the word behind the cursor, in insert mode | `Ctrl+w` |

**Delete a line range:**

| Action | Key / Command |
|--------|---------------|
| Delete lines 38–43 | `:38,43d` |
| Go to line 38, delete 6 lines | `38G` then `6dd` |
| Visual select range then delete | `38G` → `V` → `43G` → `d` |

**Registers (yank vs delete):**

> In Vim `d`/`dd`/`x`/`c` are *cut* — they overwrite the unnamed register `"`. Your
> last **yank** is kept separately in `"0`, which deletes never touch.

| Action | Key / Command |
|--------|---------------|
| Paste your last yank (ignores any deletes) | `"0p` |
| Paste the 3rd-most-recent **delete** | `"3p` |
| Yank to the **system** clipboard | `"+y` (e.g. `"+yy`, or `"+y` over a visual selection) |
| Paste from the system clipboard | `"+p` |
| Paste over selection, keep your yank | `P` (visual) |
| Delete without saving to a register (black hole) | `<leader>d` |
| Explicit black-hole delete | `"_d` (e.g. `"_dd`) |
| Yank current file's relative path to clipboard | `<leader>yp` |
| Yank current file's absolute path to clipboard | `<leader>yP` |
| See what every register holds | `:registers` |

> `"1`–`"9` are the **delete ring**, newest first — `"1p` is your last delete,
> `"3p` the one two before that. Yanks never enter it; they go to `"0`.
> Caveat: only deletes of a line or more land in the ring. A *small* delete
> (`dw`, `x`, `de` — anything inside one line) goes to `"-` instead, so
> `"-p` is the one you want after a `dw`.

**Macros** — record a sequence of edits once, replay it:

| Action | Key |
|--------|-----|
| Start recording into register `h` | `qh` … then do the edits … then `q` |
| Replay it once | `@h` |
| Replay it 20 times | `20@h` |
| Replay whatever you last replayed | `@@` |
| Inspect / edit a recorded macro | `"hp` pastes it onto a line; edit it, then `0"hy$` puts it back |

> Pick any lowercase letter as the register — `h` is just a habit. Recording
> into an UPPERCASE letter (`qH`) **appends** to that macro instead of replacing it.

### Surround (mini.surround)

> Surroundings: `"`, `'`, `` ` ``, `(`, `)`, `[`, `]`, `{`, `}`, `<tag>`.

| Action | Key |
|--------|-----|
| Add surrounding (visual) | select text, then `sa"` / `sa)` etc. |
| Add surrounding (motion) | `saiw"` — inner word; `saaw"` — around word |
| Delete surrounding | `sd"` — delete surrounding `"` |
| Replace surrounding | `sr"'` — change `"` to `'` |
| Find next / prev surrounding | `sf` / `sF` |
| Highlight surrounding | `sh` |

### LSP

| Action | Key |
|--------|-----|
| Go to definition | `gd` |
| Go to declaration | `gD` |
| Go to implementation | `gI` |
| Go to type definition | `gy` |
| Find all references | `gr` |
| Back / forward (jump list) | `Ctrl+o` / `Ctrl+i` |
| Hover docs / type info / possible values | `K` |
| Signature help | `gK` |
| Show diagnostic error popup (red squiggly) | `<leader>cd` |
| All diagnostics in the quickfix list | `<leader>xx` |
| Current buffer diagnostics in the location list | `<leader>xX` |
| Close any popup / float | `q` or `Escape` |
| Code actions for the cursor or selected text | `<leader>ca` |
| Rename symbol | `<leader>cr` |
| Format file | `<leader>cf` |
| Format embedded code | `<leader>cF` |

### Splits & Windows

| Action | Key |
|--------|-----|
| Split horizontally | `<leader>-` |
| Split vertically | `<leader>\|` |
| Move left / right between splits | `Ctrl+w h` / `Ctrl+w l` |
| Move down / up between splits | `Ctrl+j` / `Ctrl+k` |
| Close split | `<leader>wd` |
| Close all splits except current | `<leader>wo` |
| Equalize splits | `<leader>w=` |

### Git

| Action | Key |
|--------|-----|
| Open Lazygit for the current file's repository | `<leader>gg` |
| Diff current file (hunks) | `<leader>gd` |
| **Review branch vs main** (tracked, pre-push) | `<leader>gr` |
| Uncommitted changes, incl. untracked (pre-commit) | `<leader>gv` |
| Close Diffview | `<leader>gV` |
| History: file (follows renames) | `<leader>gH` |
| History: selected range (visual mode) | `<leader>gH` |
| History: current line | `<leader>gL` |
| History: whole repo | `<leader>gA` |
| Git log picker (snacks) | `<leader>gl` |
| Git file history picker (snacks) | `<leader>gf` |
| Toggle deleted lines inline (gitsigns) | `<leader>gtd` |
| Toggle word diff (gitsigns) | `<leader>gtw` |
| Stage or reset the hunk or selected lines | `<leader>ghs` / `<leader>ghr` |

> Diffview mappings (`gr` / `gv` / `gV` / `gH` / `gL` / `gA`) open in their own
> tab — see the **Diffview** section below for navigating inside it.
> `gl` / `gf` open Snacks pickers instead.

### Misc

| Action | Key |
|--------|-----|
| Command history | `<leader>:` |
| Open terminal (root dir / cwd) | `<leader>ft` / `<leader>fT` |
| Focus the project terminal or hide the current Snacks terminal | `Ctrl+/` |
| Toggle word wrap | `<leader>uw` |
| Toggle Markdown rendering (off by default) | `<leader>um` |
| Save | `:w` or `Ctrl+S` (works in normal, insert, visual) |
| Quit | `:q` |
| Save & quit | `:wq` |

---

## Lazygit

> Open from Neovim with `<leader>gg`. Press `?` inside any panel for full keybinding help.

### Navigation

| Action | Key |
|--------|-----|
| Move between panels | `Tab` / `Shift+Tab` |
| Scroll up / down | `↑` / `↓` or `k` / `j` |
| Switch to files panel | `2` |
| Switch to branches panel | `3` |
| Switch to commits panel | `4` |
| Quit | `q` |

### Files & Staging

| Action | Key |
|--------|-----|
| Stage / unstage file | `Space` |
| Stage all files | `a` |
| Open diff for file | `Enter` |
| Stage / unstage line or hunk (in diff) | `Space` (`a` toggles hunk mode) |
| Discard changes to file | `d` |
| Commit staged changes | `c` |
| Commit in the git editor | `C` |
| Amend last commit | `A` |

### Diff View

| Action | Key |
|--------|-----|
| Open file diff (side-by-side by default) | `Enter` on a file |
| Scroll diff left / right | `H` / `L` |
| Scroll diff up / down (without focusing it) | `K` / `J` or `Ctrl+u` / `Ctrl+d` |
| **Focus the diff panel** | `0` |
| **Zoom** — cycle normal → half → fullscreen | `+` (`_` reverses) |
| Next / prev hunk (diff focused) | `l` / `h` (or `→` / `←`) |
| Toggle side-by-side ↔ unified | `\|` (cycles delta pagers; `\` reverse) |
| Open file in Neovim | `e` |

> Zoom only enlarges the **focused** panel: press `0` first, then `+`. With a
> side panel focused instead, half-screen *shrinks* the diff and fullscreen
> hides it entirely. `Esc` returns to the side panel — press `_` back to normal
> first, or the diff will be hidden.

### Commits

| Action | Key |
|--------|-----|
| Amend commit with staged changes | `A` |
| Reword commit message | `r` |
| View the commit's files | `Enter` on a commit |
| Squash into previous commit | `s` |
| Drop commit | `d` |

### Branches

| Action | Key |
|--------|-----|
| Checkout branch | `Space` |
| New branch | `n` |
| Delete branch | `d` |
| Merge into current | `M` |
| Rebase current onto branch | `r` |
| View branch log | `Enter` |

### Remote

| Action | Key |
|--------|-----|
| Pull | `p` |
| Push | `P` (offers force-push if the remote has diverged) |
| Fetch | `f` |

---

## Diffview

> Neovim git-review UI (file panel + side-by-side diffs). Independent of Lazygit
> — use Lazygit to stage/commit, Diffview to review. Open with the `<leader>g`
> mappings below; press `g?` inside any panel for full help.

### When to use which

| Goal | Mapping | Shows |
|------|---------|-------|
| Review the whole branch before pushing / for a PR | `<leader>gr` | Working tree vs merge-base with `main`: committed + staged + unstaged **tracked** changes. **No untracked files** (git can't diff those against a commit). |
| Review before committing | `<leader>gv` | Working tree vs index: unstaged + staged + **untracked new files** (the only view that includes new files). |
| Close the review | `<leader>gV` | — |

### History (shows the actual diff at each change, like `git log -L`)

| Action | Mapping |
|--------|---------|
| File history (follows renames) | `<leader>gH` (normal) |
| History of a selected range | `<leader>gH` (visual) |
| History of the current line | `<leader>gL` |
| Whole-repo history | `<leader>gA` |

### Navigating the file panel

| Action | Key |
|--------|-----|
| Next / prev file entry (move cursor) | `j` / `k` |
| Open diff for selected entry | `<Enter>` / `o` / `l` |
| Open diff for **next / prev** file | `<Tab>` / `<Shift+Tab>` |
| First / last file | `[F` / `]F` |
| Stage / unstage entry | `-` or `s` |
| Stage all / unstage all | `S` / `U` |
| Restore entry (discard changes) | `X` |
| Toggle list ↔ tree view | `i` |
| Refresh | `R` |
| Open commit log panel | `L` |
| Open the file (leave the diff) | `gf` |
| Open file in new split / tab | `Ctrl+w Ctrl+f` / `Ctrl+w gf` |
| Focus file panel | `<leader>e` |
| Help (all keymaps) | `g?` |

### Inside the diff windows

| Action | Key |
|--------|-----|
| Next / prev changed hunk | `]c` / `[c` |
| Switch between base (left) & working (right) | `Ctrl+w h` / `Ctrl+w l` |
| Next / prev file | `<Tab>` / `<Shift+Tab>` |
| Focus / toggle file panel | `<leader>e` / `<leader>b` |

### File-history panel

| Action | Key |
|--------|-----|
| Next / prev commit entry | `j` / `k` |
| Open diff for the commit | `<Enter>` / `o` |
| Open commit details | `L` |
| Copy commit hash | `y` |
