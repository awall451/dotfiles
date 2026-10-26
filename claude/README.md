# Claude Code config

Portable subset of `~/.claude/` and `~/.config/ccstatusline/` for this dotfiles repo.

## What's tracked

- `settings.json` — portable Claude Code user settings: status line, `skipAutoPermissionPrompt`, `remoteControlAtStartup` (auto-connect Remote Control in every session; explicit so it does not depend on the server-side default), caveman marketplace + enabled plugin.
- `ccstatusline/settings.json` — full ccstatusline layout (the multi-line bar with model / context / git / context-bar / session-usage / weekly-usage / caveman line).

## What's NOT tracked (machine-local)

- Per-machine hooks (e.g. auto-commit Stop hook).
- Local-only plugin marketplaces (e.g. `themes` pointing at `~/lab/projectorion/themes`).
- Local-only enabled plugins (e.g. `rock@themes`).

These survive `install.sh` thanks to the JSON deep-merge — only keys present in `claude/settings.json` are overwritten; everything else in `~/.claude/settings.json` is preserved.

## How it's deployed

`install.sh` does two things for this directory:

1. **`merge_json claude/settings.json .claude/settings.json`** — deep-merges using `jq`. Tracked keys win, local keys preserved. Backup written as `~/.claude/settings.json.backup-<timestamp>` before any write. No-op if the merged result equals the current file.
2. **`link claude/ccstatusline/settings.json .config/ccstatusline/settings.json`** — symlinks. Edits made via the ccstatusline TUI land back in this repo automatically.

Requires `jq` on PATH. If missing, the merge step skips with a notice (rest of install still runs).

## First-time setup on a new machine

1. Run `./install.sh` from the repo root. It installs a Linux Node (if none is on PATH) and then `ccstatusline` via `npm install -g`, with npm's prefix set to `~/.npm-global`. Both are skipped with `--no-tools`; in that case install Node yourself, then run `npm install -g ccstatusline`. On WSL2, a Windows-side `npm install -g ccstatusline` won't work: that shim needs a Linux `node`. `shell/wsl-path.sh` strips the Windows PATH, so that shim isn't picked up anymore.
2. Open a new shell (or `source ~/.bashrc`) so the npm global bin dir lands on PATH.
3. Launch `claude`. The caveman marketplace + plugin registration in the merged settings auto-resolves on first run; the marketplace is fetched from GitHub and the plugin enabled.
4. Verify with `/plugin` — `caveman@caveman` should appear as enabled.

## Caveman statusline path quirk

`ccstatusline/settings.json` has a `custom-command` line running the caveman statusline hook. It points at the **marketplace clone**, which has no version in its path:

```
/home/dillon/.claude/plugins/marketplaces/caveman/src/hooks/caveman-statusline.sh
```

Don't point it at the plugin cache (`~/.claude/plugins/cache/caveman/caveman/<version>/...`). That folder is renamed on every caveman update, and the script inside has moved before: until 2026-10-26 the line pointed at `.../<hash>/hooks/caveman-statusline.sh`, which disappeared when caveman 4.0.1 moved the script to `src/hooks/`. That made the line exit 127. If caveman moves the script inside its repo again, re-select it via the `ccstatusline` TUI (`Custom Commands`).

## Adding new portable settings

Edit `claude/settings.json` — anything you add will be merged in on next `install.sh` run. To remove a previously-tracked key from machines, you have to delete it from `~/.claude/settings.json` by hand (the merge only adds/overwrites, never deletes).

## Adding new plugins

1. Add the marketplace entry under `extraKnownMarketplaces` in `claude/settings.json`.
2. Add the plugin under `enabledPlugins` in the same file.
3. Run `./install.sh`.
4. Inside `claude`, run `/plugin` and confirm. Marketplace fetch happens on first claude launch after the settings change.

If the plugin source is a local directory (like `themes`), it is not portable — leave it out of tracked settings and rely on the merge to preserve it in each machine's local `~/.claude/settings.json`.
