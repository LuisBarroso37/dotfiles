# dotfiles

My personal dev environment: terminal, editor, shell, and CLI tools.

## What is inside

| Tool | Config path | Purpose |
|------|-------------|---------|
| [Neovim](https://neovim.io) 0.13+ | `.config/nvim/` | Editor |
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

Use Worktrunk (`wt`) to create, switch, and remove Git worktrees. Use `sesh`
for tmux sessions. Open a Herdr workspace from the worktree directory. See the
[worktree commands](cheatsheet.md#git-worktrees-worktrunk--sesh).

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

### Update Neovim plugins

In Neovim, run `:lua vim.pack.update()`. Review the proposed updates. Run
`:write` in the update buffer to install them and save their revisions to
`nvim-pack-lock.json`. Restart Neovim before you save the new lockfile to chezmoi.
If Neovim reports a local patch error, restore the previous lockfile or update the patch.
If `nvim-treesitter` changed, run `:TSUpdate` to update its parsers.

To copy the new lockfile into the chezmoi repository, run:

```sh
chezmoi diff ~/.config/nvim/nvim-pack-lock.json
chezmoi re-add ~/.config/nvim/nvim-pack-lock.json
chezmoi git -- add home/private_dot_config/nvim/nvim-pack-lock.json
chezmoi git -- commit -m "Update Neovim plugin versions"
chezmoi git -- push
```

`chezmoi diff` shows what `apply` will change in your home directory. If you
want to undo the plugin update before `re-add`, run
`chezmoi apply ~/.config/nvim/nvim-pack-lock.json`. Follow the plugin sync
steps in [Updating an existing machine](#updating-an-existing-machine).

If `ya pkg` changes the Yazi package list, use
`chezmoi re-add ~/.config/yazi/package.toml` to copy that change into the repository.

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

Before you apply this configuration, make sure that `nvim --version` reports 0.13 or later.
If Neovim is older or missing, run the installer for your operating system first.
The installer applies the configuration only after Neovim meets this requirement.

To get configuration changes that you pushed from another machine, run:

```sh
chezmoi update
```

If the update or rollback removes plugins, remove their old copies after you restart Neovim.
Run `:lua vim.pack.del({ 'plugin-name' })` for each removed plugin.
Replace `plugin-name` with the name from the previous lockfile.
Neovim can add an installed copy back to the lockfile at startup.

If the update changes `nvim-pack-lock.json`, restart Neovim if you did not do so yet. Run
`:lua vim.pack.update(nil, { target = 'lockfile' })` to match the installed plugins to the lockfile.
Run `:write` in the update buffer to apply the changes. If `nvim-treesitter` changed,
restart Neovim and run `:TSUpdate`.

For an existing installation, run `:TSUninstall diff` once before `:TSUpdate`.
This removes the external diff parser so Neovim uses its bundled copy.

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

## Neovim

This repository has a standalone Lua configuration for Neovim 0.13 or later.
Neovim uses its built-in `vim.pack` to install plugins.
The lockfile, `nvim-pack-lock.json`, records the exact plugin revisions.
Neovim 0.13 uses `vim.async` for parallel plugin installation and updates.
Plugin setup stays sequential because it changes shared editor state.

Multicursors are extra cursor positions that repeat your edits.
Press `Q` to toggle a cursor, or `zq*` to place cursors at each match of the current word.
Edit in normal, visual, or insert mode. Press `Ctrl+l` to clear the cursors.
Press `gQ` to restore them. Use `]C` and `[C` to move between cursors.
Without active multicursors, `Ctrl+l` still selects the next buffer.

Neovim enables `autoread` by default, so it watches files for external changes.
Neovim reloads unmodified buffers when another tool changes their files.
The built-in directory browser remains available through `:edit path/to/dir/`.
The configuration uses native Lua callbacks for Tree-sitter folds and highlights yanked or pasted text.
Neovim supplies the diff parser, so the configuration does not install another copy.
An older external copy takes precedence until you remove it with `:TSUninstall diff`.
The `scrolloffpad` option keeps the four-line scroll margin at the end of files.

Start `nvim` without a file or run `nvim .` to open the Snacks dashboard.
Press `:` to open the command line in a centered window. Bufferline shows open
files as tabs above the editor.
Press `Space e` to browse the project with `mini.files`. Press `Space fm` to
browse from the current file. MiniFiles moves deleted files into `mini.files/trash`
under `:echo stdpath('data')`. Each deletion gets its own recovery directory.
Markdown shows its source by default. Press
`Space um` to toggle rendering. See the [Neovim keybindings](cheatsheet.md#neovim)
for the other shortcuts.

### Shortcuts removed or changed

| Previous shortcut | Current behavior or replacement |
|-------------------|---------------------------------|
| `Space l` for the Lazy plugin manager | Run `:lua vim.pack.update()` to update plugins. |
| `Space cp` for Markdown preview in a browser | Browser preview is gone. Use `Space um` to render Markdown inside Neovim. |
| `Space D` for Dadbod | The database browser and its commands are gone. SQL formatting and linting still use SQLFluff. |
| `Space snl`, `Space snh`, `Space sna`, `Space snd`, `Space snt` for Noice | Use `:messages` to review Neovim messages. |
| `Shift+Enter` on the command line, `Ctrl+f` and `Ctrl+b` to scroll Noice views | Noice displays the command line without these bindings. |
| `Space xx` and `Space xX` for Trouble diagnostics | The same keys open Neovim lists for all diagnostics or the current buffer. |
| `Space cs`, `Space cS`, `Space xL`, `Space xQ`, `Space xt`, `Space xT` for other Trouble views | Use `gr` for references, `:lopen` or `:copen` for lists, and `Space st` for TODO comments. `[q` and `]q` now move through the quickfix list only. |
| `Shift+h`, `Shift+l`, `Space bp`, `Space bP`, `Space bl`, `Space br`, `Space bj` for Bufferline | Use `[b` and `]b` to cycle buffers or `Space ,` to pick one. Buffer pinning is gone. |
| `[B` and `]B` to reorder buffers in Bufferline | These keys now jump to the first and last buffers. |
| `Space dr` for Rust debugging | The debug shortcut is gone. `Space cR` still opens Rust code actions. |
| `Space e`, `Space fe`, `Space E`, and `Space fE` for the Snacks explorer | The same keys open `mini.files` at the project root or working directory. |

### First launch

Install Node.js with npm, Go, Python with `venv`, and a C compiler before you open Neovim.
Mason uses these tools to install language servers and command-line tools.
Neovim installs the plugin revisions from the lockfile on the first launch.
If a plugin download fails, quit Neovim. Move any incomplete plugin directory
out of `~/.local/share/nvim/site/pack/core/opt` before you retry.
If you use `XDG_DATA_HOME` or `NVIM_APPNAME`, use `:echo stdpath('data')` to find the data directory.
Run `chezmoi apply ~/.config/nvim/nvim-pack-lock.json` to restore the recorded revisions.
Open Neovim and install the command-line tools with:

```vim
:MasonInstall tree-sitter-cli stylua shfmt goimports gofumpt golangci-lint hadolint markdownlint-cli2 markdown-toc sqlfluff
```

Restart Neovim to start the language parser installation. If you opened a file
before its parser finished installing, reopen the file.
Rust uses `rust-analyzer` from your `PATH`. Terraform uses `terraform` from your `PATH`.
Fish formatting uses `fish_indent` from your `PATH`.

### Project tools

Neovim uses `vtsls` for JavaScript and TypeScript. On save, Neovim runs ESLint
fixes first if the ESLint server is active for the file. Prettier runs only if
it is available and the file has project configuration for it.

SQLFluff uses the SQL dialect for the edited file, even if Neovim starts outside
its project. The default dialect in `~/.sqlfluff` is PostgreSQL.

Put project-specific Neovim configuration in the repository's `.nvim.lua`.
Open that file and run `:trust` if you trust its code. Restart Neovim from the
project directory to load it.

## Notes

On macOS, the [sesh Raycast extension](https://www.raycast.com/joshmedeski/sesh)
can switch to running tmux sessions from outside Ghostty. It uses the same
sessions as the shell and tmux pickers. It needs a running tmux server.
