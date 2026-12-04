# dotfiles

My personal dev environment: terminal, editor, shell, and CLI tools.

## What is inside

| Tool | Config path | Purpose |
|------|-------------|---------|
| [Neovim](https://neovim.io) + [LazyVim](https://lazyvim.org) | `.config/nvim/` | Editor |
| [SQLFluff](https://sqlfluff.com) | `.sqlfluff` | Default SQL dialect (Postgres) for Neovim formatting and linting |
| [tmux](https://github.com/tmux/tmux) | `.config/tmux/tmux.conf` | Terminal multiplexer |
| [sesh](https://github.com/joshmedeski/sesh) | `.config/sesh/sesh.toml` | tmux session manager |
| [Worktrunk](https://worktrunk.dev) | `.config/worktrunk/config.toml` | Git worktree create/switch/remove |
| [Ghostty](https://ghostty.org) | `.config/ghostty/` | Terminal emulator |
| [Zsh](https://zsh.sourceforge.io) | `.zshrc`, `.zprofile`, `.zshenv` | Shell |
| [Starship](https://starship.rs) | `.config/starship.toml` | Shell prompt |
| [Atuin](https://atuin.sh) | `.config/atuin/config.toml` | Shell history search |
| [lazygit](https://github.com/jesseduffield/lazygit) | `.config/lazygit/config.yml` | Terminal git UI |
| [yazi](https://github.com/sxyazi/yazi) | `.config/yazi/` | Terminal file manager |
| [Git](https://git-scm.com) | `.gitconfig`, `.gitconfig-work`, `.config/git/config` | Identity and shared git settings |
| [delta](https://github.com/dandavison/delta) | `.config/git/config` | Syntax-highlighting git diff pager |
| [OpenSSH](https://www.openssh.com) | `.ssh/config` | SSH key per git host (the keys are not tracked) |
| [OpenCode](https://opencode.ai) | `.config/opencode/` | AI coding agent: configuration, instructions and the simple-english skill |
| [gh](https://cli.github.com) | none | GitHub CLI |
| [zoxide](https://github.com/ajeetdsouza/zoxide) | none | Smarter `cd` |
| [bat](https://github.com/sharkdp/bat) | none | Better `cat` |
| [fzf](https://github.com/junegunn/fzf) | none | Fuzzy finder |
| [fd](https://github.com/sharkdp/fd) | none | Better `find` |
| [ripgrep](https://github.com/BurntSushi/ripgrep) | none | Better `grep` |
| [carapace](https://carapace.sh) | none | Multi-shell completion engine |
| [mise](https://mise.jdx.dev) | `~/.config/mise/config.toml` (untracked) | Runtime version manager |
| [herdr](https://herdr.dev) | `.config/herdr/config.toml` | Agent workspace multiplexer |
| [jq](https://jqlang.github.io/jq/) | none | Reads release metadata and parses JSON in `check.sh` |

Every config path is relative to `~`.

## How it works

[chezmoi](https://www.chezmoi.io) deploys these files. The repo is the chezmoi
source directory. It lives at `~/.local/share/chezmoi`, and `chezmoi cd` opens
a shell there.

The `.chezmoiroot` file tells chezmoi that the home directory starts at
`home/`. chezmoi renames `dot_` to `.` when it deploys a file. The `private_`
prefix keeps `~/.config` readable only by you (mode 0700):

```
home/dot_zshrc                            →  ~/.zshrc
home/private_dot_config/nvim/init.lua     →  ~/.config/nvim/init.lua
home/private_dot_config/starship.toml     →  ~/.config/starship.toml
```

chezmoi copies each file into place. The files in `~` are not symlinks. If you
edit `~/.config/nvim/init.lua` directly, the repo does not change until you run
`chezmoi re-add`. The safer habit is `chezmoi edit`, which opens the repo copy.

The repo root holds what chezmoi does not deploy:

- `install.sh`, `install.linux.sh` and `install.common.sh` install the tools and run `chezmoi apply`.
- `check.sh` checks that the machine matches the repo.
- `terminfo/` holds an `xterm-256color` variant with undercurl support. The installer compiles it into `~/.terminfo` with `tic`. Zsh uses it for local Neovim in herdr panes.
- `cheatsheet.md` lists keybindings and commands for the tools.

`home/.chezmoiignore` lists runtime files that tools write next to their
configuration, for example herdr logs, Worktrunk approvals and the tmux plugins
that TPM clones. chezmoi never adds or deploys these files. It also keeps the
OpenCode service password, the generated Trellis plugin and the work-only
skills out of the repo.

Files that end in `.tmpl` are templates: `home/dot_gitconfig.tmpl`,
`home/dot_gitconfig-work.tmpl`, the SSH `private_config.tmpl` and the OpenCode
`opencode.json.tmpl`. chezmoi fills in the work details from
`~/.config/chezmoi/chezmoi.toml`, which `home/.chezmoi.toml.tmpl` creates at
`chezmoi init`. `chezmoi re-add` skips templates, so change these files with
`chezmoi edit`, for example `chezmoi edit ~/.gitconfig`.

### macOS settings and Touch ID for sudo

`home/.chezmoiscripts/` holds two scripts that chezmoi runs at the end of
`chezmoi apply`. They do nothing on Linux. Each script runs again only when its
content changes. chezmoi deploys no file for them.

`run_onchange_after_macos-defaults.sh.tmpl` writes the macOS settings that
differ from the default with `defaults write`:

- Dock: auto-hide with no delay and no animation, scale effect, minimize into the app icon, the app list and the Downloads stack.
- Dark mode, and key repeat instead of the accent popup when you hold a key.
- No `.DS_Store` files on network and USB drives, and no removable media icons on the desktop.
- Window tiling without margins and without drag to the top edge.
- Battery percentage in the menu bar, and no Spotlight icon.
- "Reopen windows when logging back in" off.
- Keyboard shortcuts: Cmd-Space no longer opens Spotlight, so Raycast can use it, and Ctrl-Opt-Shift-Cmd-C moves focus to the next window of the same app.

The script restarts the Dock and Finder. Some settings only apply after you log
out. If you remove a line, macOS keeps the last value, so set the default back
by hand or with `defaults delete`.

To find the key for a setting, run `defaults read > before.txt` (and
`defaults -currentHost read`), change the setting in System Settings, read
again and compare the two files.

`run_onchange_after_touch-id-sudo.sh.tmpl` turns on Touch ID for `sudo` in
`/etc/pam.d/sudo_local`. macOS updates keep this file. The script uses `sudo`
when the file or the module copy must change, so it can ask for your password. If the file has rules that the
script did not write, the script stops and asks you to add Touch ID by hand.

If `pam-reattach` is installed in `/opt/homebrew` (Apple Silicon), the script
also adds it, so Touch ID works inside tmux. `sudo` loads this module as root,
so the script copies it to the root-owned `/usr/local/lib/pam` and uses that
copy, not the Homebrew file that your user can change. `install.sh` installs
`pam-reattach` when Homebrew uses `/opt/homebrew`. If you install or upgrade it later, run `chezmoi apply` again.

Text replacements and Raycast settings are not in the repo. iCloud syncs the
text replacements, and Raycast uses its own export or cloud sync.

## Daily workflow

These are the commands you use most. Each one works from any directory.

| Task | Command |
|------|---------|
| Edit a config in the repo copy | `chezmoi edit ~/.config/nvim/init.lua` |
| Edit, then deploy when the editor closes | `chezmoi edit --apply ~/.zshrc` |
| See what `apply` will change in `~` | `chezmoi diff` |
| Deploy the repo to `~` | `chezmoi apply` |
| Copy changes that a tool made in `~` back into the repo | `chezmoi re-add` |
| Start to track a new file or directory | `chezmoi add ~/.config/<tool>` |
| Stop tracking a file, but keep it in `~` | `chezmoi forget ~/.config/<tool>/file` |
| List files that differ between `~` and the repo | `chezmoi status` |
| Open a shell in the repo | `chezmoi cd` |
| Run git in the repo from anywhere | `chezmoi git -- status` |
| Pull the latest commits and deploy them | `chezmoi update` |
| Check the whole machine against the repo | `~/.local/share/chezmoi/check.sh` |

### Change a config and push it

```sh
chezmoi edit --apply ~/.config/tmux/tmux.conf
chezmoi cd
git add -A
git commit -m "Describe the change"
git push
exit
```

Without `chezmoi cd`, use `chezmoi git -- add -A`, `chezmoi git -- commit -m "..."`
and `chezmoi git -- push`.

### Keep a change that a tool made

Some tools write their own configuration. For example, `:Lazy update` in Neovim
rewrites `lazy-lock.json`, and `ya pkg` rewrites the yazi `package.toml`. These
writes change the copy in `~`, not the repo. To keep them, run:

```sh
chezmoi diff        # read the change first
chezmoi re-add      # copy every changed file back into the repo
chezmoi git -- add -A
chezmoi git -- commit -m "Update Neovim plugin versions"
chezmoi git -- push
```

`chezmoi diff` shows the change in reverse, because it shows what `apply` will
do to `~`. If you do not want to keep the change, run `chezmoi apply` to put
the repo version back.

### Add a new tool

```sh
chezmoi add ~/.config/<tool>
chezmoi diff            # must show nothing
chezmoi git -- add -A
chezmoi git -- commit -m "Add <tool> configuration"
chezmoi git -- push
```

If the tool writes runtime files into its configuration directory, add them to
`home/.chezmoiignore` before you run `chezmoi add`. If the tool must be
installed on every machine, also add it to `install.sh` and `install.linux.sh`.

## Fresh machine setup

### 1. Clone the repo

```sh
git clone https://github.com/LuisBarroso37/dotfiles.git ~/.local/share/chezmoi
```

### 2. Run the install script

On macOS:

```sh
~/.local/share/chezmoi/install.sh
```

On Linux with `pacman`, `apt`, or `dnf` (Arch, Manjaro, CachyOS, Debian,
Ubuntu, Mint, Fedora, RHEL, Rocky, 64-bit only), run the script as your own
user. Do not use sudo, because the script asks for it when it needs it:

```sh
~/.local/share/chezmoi/install.linux.sh
```

Linux requires Git 2.36 or later for the shared Git configuration. If your
distribution ships an older version, install a newer Git before you run the script.

Both scripts install every tool above, including chezmoi, and run
`chezmoi apply`. If a file already exists where chezmoi deploys one, the
installer moves it to `~/.dotfiles-backup/<date>/` first. Chezmoi creates
`~/.config/sesh.local.toml` if it is missing and keeps any existing sessions.
The scripts also install mise, set up the tmux plugins, and compile the terminfo entry.

`install.common.sh` holds the steps that both scripts share. An optional
untracked `install.local.sh` next to them can hold per-machine toolchains.

### 3. Restart your terminal

### 4. Git identity and SSH keys

Copy `id_ed25519_personal` and `id_ed25519_work` into `~/.ssh` by hand. The
repo holds no keys.

chezmoi deploys the Git identity and `~/.ssh/config`. A fetch URL is the address that Git reads from.
A fetch URL inside your
configured work group selects `~/.gitconfig-work`, regardless of the repository location.
The rules support `git@<host>:<group>/...`, `https://<host>/<group>/...`, and `ssh://git@<host>/<group>/...`.
Other repositories use your personal identity. Any matching fetch URL selects the work identity, even if it is not `origin`.
A separate push URL does not select the Git identity.
New repositories use your personal identity until you add a work fetch URL. The SSH connection URL selects the SSH key:

| Remote URL starts with | SSH key |
|------------------------|---------|
| `git@github-personal:` | personal |
| `git@<work host>:` | work |
| anything else | SSH default |

`github-personal` is an SSH alias for `github.com`. Clone personal repos with
it, for example `git clone git@github-personal:LuisBarroso37/dotfiles.git`.

The work host, group, email, and folder stay out of this public
repo. On first setup, the install script runs `chezmoi init`. Chezmoi asks
for the work details and saves them in `~/.config/chezmoi/chezmoi.toml`:

- The work host is the host in your work remotes, for example `gitlab.com`. If you leave it empty, chezmoi adds no work rule to `~/.ssh/config`.
- The work group is the path before the repository name, for example `company/projects`. Git uses the work identity for that group and its subgroups. If the host, group, or email is empty, Git uses no work rule.
- If you leave the work email empty, chezmoi creates no `~/.gitconfig-work`.
- OpenCode reads `AGENTS.md` from the work folder. If you leave it empty, OpenCode reads no work instructions.

If the work account is on GitHub too, enter `github.com` as the work host. The
work key then serves every `git@github.com:` remote. Personal repos must use
the `github-personal` alias for the personal key. The configured host and group select the Git identity.

Chezmoi asks only in a terminal, so a non-interactive first install gets no
work configuration. Rerunning the installer keeps the existing chezmoi configuration.

To set or change the work details later, edit the values under `[data]` in `~/.config/chezmoi/chezmoi.toml`.
Keep the other values. Then apply the configuration:

```sh
chezmoi apply
```

If you use `chezmoi init --prompt` instead, enter every value again. An empty answer clears that value.

### 5. Set up private-registry tokens (optional)

You need this step only for `npm`, `terraform`, or `go` against a private
registry that requires a token. This repo ships no tokens or vault names. An
untracked `opread` shell function in `~/.zshrc.local` fetches them when a
command needs them, not at shell startup. See the worked example in
[cheatsheet.md](cheatsheet.md#gitlab-tokens-opread).

## Updating an existing machine

If your local configuration lacks `workGitGroup`, add it under `[data]` in `~/.config/chezmoi/chezmoi.toml` before updating.
Replace the example with your work group path. Keep the existing host, email, and folder values:

```toml
workGitGroup = "company/projects"
```

Without this value, work repositories use your personal Git identity after the update.

To get configuration changes that you pushed from another machine, run:

```sh
chezmoi update
```

If the new commits also add a tool, run the install script again. It installs
missing packages and applies the configuration:

```sh
chezmoi update && ~/.local/share/chezmoi/install.sh      # or install.linux.sh
```

On macOS, `brew install` can upgrade an outdated formula that the installer lists.
To upgrade all installed tools, run `brew update && brew upgrade`. To include casks that update
themselves, run `brew upgrade --cask --greedy`. Then run
`~/.local/share/chezmoi/check.sh` to check the result.

## Machine-specific configuration

`~/.zshrc.local` is untracked, and `~/.zshrc` sources it last. Put anything
that only one machine needs there, for example embedded toolchains, Docker
hosts or SDKMAN.

Language runtimes follow the same split through [mise](https://mise.jdx.dev).
The tracked `~/.zshrc` only activates mise. The versions live in an untracked
`~/.config/mise/config.toml`:

```sh
mise use -g node@lts go@latest java@corretto-25
```

## Notes

Neovim is set up for JS, TS and web work (`vtsls`, ESLint LSP, and `prettier`
through conform). Each piece starts only if the project has a configuration
for it, so nothing runs on machines without JS projects. Settings that belong
to one codebase, for example LSP heap sizes or per-repo lint autocmds, go in
that repo's own `.nvim.lua`. Neovim loads that file through `vim.o.exrc`.

On macOS, the [sesh Raycast extension](https://www.raycast.com/joshmedeski/sesh)
can switch to running tmux sessions from outside Ghostty. It uses the same
sessions as the shell and tmux pickers. It needs a running tmux server.
