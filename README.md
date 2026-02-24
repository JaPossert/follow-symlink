# follow-symlink

**https://github.com/JaPossert/follow-symlink**

An event-driven daemon for Linux that watches directories for folder moves and automatically updates any symlinks or wrapper scripts pointing to the moved paths.

No manual re-linking. No broken references. Runs as a systemd user service.

## The problem

Every existing symlink manager requires you to manually re-run it after reorganising your files:

| Tool | What it does | Gap |
|---|---|---|
| [GNU Stow](https://www.gnu.org/software/stow/) | Symlink farm manager, very popular for dotfiles | No auto-update — you re-run it manually |
| [chezmoi](https://www.chezmoi.io/) | Modern dotfile manager, handles symlinks + templates | Same — pull-based, not event-driven |
| [watchman](https://facebook.github.io/watchman/) (Meta) | Production inotify/FSEvents watcher, scriptable | Infrastructure only, no symlink logic built in |
| [lndir](https://gitlab.freedesktop.org/xorg/util/lndir) | Creates shadow symlink trees | Static, no watching |

`follow-symlink` fills the gap: it listens for filesystem move events via `inotify` and repairs affected symlinks and wrapper scripts in real time.

> **Please let me know if you've found another project that also does this.**
> Open an issue or toot at me — I'd love to know.

## How it works

1. `inotifywait` watches your configured directories for `MOVED_FROM` / `MOVED_TO` event pairs
2. Pairs are matched by inotify cookie (the kernel's way of linking rename halves)
3. Any symlink under `SYMLINK_SEARCH_ROOT` pointing to the old path gets rewritten
4. Any wrapper script under `WRAPPER_DIRS` containing the old path gets patched in-place

## Requirements

- Linux (inotify — kernel ≥ 2.6.13, so effectively anything current)
- `inotify-tools`

```bash
# Fedora / RHEL
sudo dnf install inotify-tools

# Debian / Ubuntu
sudo apt install inotify-tools
```

## Installation

```bash
git clone https://github.com/JaPossert/follow-symlink.git
cd follow-symlink

# Copy the script somewhere in your PATH
cp code/follow-symlink.sh ~/.local/bin/follow-symlink
chmod +x ~/.local/bin/follow-symlink

# Or use the symlink-from-project pattern (edit stays live immediately):
ln -s "$PWD/code/follow-symlink.sh" ~/.local/bin/follow-symlink

# Copy and edit the config
mkdir -p ~/.config/follow-symlink
cp code/follow-symlink.conf.example ~/.config/follow-symlink/follow-symlink.conf
$EDITOR ~/.config/follow-symlink/follow-symlink.conf
```

### Run as a systemd user service (recommended)

```bash
mkdir -p ~/.config/systemd/user
cp code/follow-symlink.service ~/.config/systemd/user/

systemctl --user daemon-reload
systemctl --user enable --now follow-symlink
```

## Configuration

Edit `~/.config/follow-symlink/follow-symlink.conf`:

```bash
# Directories to watch for move events (recursive)
WATCH_DIRS=(
    "$HOME/Documents"
    "$HOME/Projects"
)

# Where to scan for symlinks that may need updating
SYMLINK_SEARCH_ROOT="$HOME"

# Where to scan for wrapper scripts that may need patching
WRAPPER_DIRS=("$HOME/.local/bin")
```

Set `WATCH_DIRS` to the roots where you actually move folders around.
If all your work lives under one tree (e.g. `~/Documents/Projects`), one entry suffices.

## Usage

```bash
# Run directly (foreground, for testing)
follow-symlink

# Dry run — shows what would change without modifying anything
follow-symlink --dry-run

# Check logs
tail -f ~/.config/follow-symlink/follow-symlink.log
journalctl --user -u follow-symlink -f
```

## Wrapper script pattern

Instead of a raw symlink in `~/.local/bin/`, you can use a small wrapper script.
The daemon patches wrapper scripts too, so the `# source:` comment and `exec` path stay current automatically:

```bash
#!/usr/bin/env bash
# source: /your/project/path/tool.sh
exec "/your/project/path/tool.sh" "$@"
```

## Behavior notes

- **There is a short delay** (typically 1–5 seconds) between a folder move and the symlink update. This is the time needed to scan `SYMLINK_SEARCH_ROOT` for affected symlinks. On a large home directory the scan can take a few seconds — this is normal and expected.
- The daemon stays running between events; only the scan is slow, not the detection.

## Limitations

- **Moves out of watched directories** (e.g. to an external drive) produce only a `MOVED_FROM` event — destination stays unknown, so those are logged and skipped
- **Symlinks outside `SYMLINK_SEARCH_ROOT`** won't be found — keep `SYMLINK_SEARCH_ROOT` broad enough
- Linux only — inotify is Linux-specific; macOS uses FSEvents (not currently supported)

## License

MIT
