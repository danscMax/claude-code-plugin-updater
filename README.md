# Claude Code — Plugin Updater

A small, pretty PowerShell tool that updates **all** your [Claude Code](https://www.claude.com/claude-code) plugins in one go: it refreshes every marketplace (git pull) and updates each installed plugin **at its own scope** (user / managed / project / local), with a live progress UI, logging, a failure‑recovery menu, a dry‑run mode, hard timeouts, and an optional weekly scheduled task.

Claude Code has no single "update all my plugins" command yet ([anthropics/claude-code#31462](https://github.com/anthropics/claude-code/issues/31462)), and third‑party marketplaces don't auto‑update on startup the way the official one does. This wraps the official `claude plugin` CLI so a full refresh is one click — or fully automatic.

> **Windows + PowerShell** (5.1 or 7). Requires the `claude` CLI on `PATH`.

## What it does

1. **Refresh marketplaces** — `claude plugin marketplace update` (git pull), with a live spinner so a slow pull never looks frozen.
2. **Update every installed plugin** — reads the active profile's `installed_plugins.json`, then runs `claude plugin update <plugin> --scope <scope>` for each. Passing the correct **scope** is the part people miss: `managed`‑scope plugins are *not* updatable at the default `user` scope.
3. **Restart Claude Code** (or `/reload-plugins`) to apply the staged updates.

## Example output

```
  ┌────────────────────────────────────────────────────────────┐
  │  Claude Code -- Plugin Updater   (interactive)
  └────────────────────────────────────────────────────────────┘

  Pre-flight...
    [OK] claude CLI: ...\npm\claude.ps1
    [INFO] profile: C:\Users\You\.claude
    [OK] marketplaces: 7  |  plugins: 24  (22 managed, 2 user)

  ┌────────────────────────────────────────────────────────────┐
  │  1 / 2  --  Refreshing marketplaces (git pull)
  └────────────────────────────────────────────────────────────┘
    [OK] marketplaces refreshed.

  ┌────────────────────────────────────────────────────────────┐
  │  2 / 2  --  Updating installed plugins
  └────────────────────────────────────────────────────────────┘
    [████████████░░░░░░░░░░░░]  12/24  skill-creator@claude-plugins-official  [managed]   [OK]
    [████████████████████████]  24/24  comprehensive-review@claude-code-workflows  [managed]   [OK]

  ┌────────────────────────────────────────────────────────────┐
  │  DONE  --  0:54
  ├────────────────────────────────────────────────────────────
  │  Marketplaces refreshed: 7 / 7
  │  Plugins updated:        24 / 24
  ├────────────────────────────────────────────────────────────
  │  Restart Claude Code (or /reload-plugins) to APPLY updates.
  └────────────────────────────────────────────────────────────┘
```

## Install

```powershell
git clone https://github.com/danscMax/claude-code-plugin-updater.git
```
…or download the ZIP and unzip it. There's no build step.

## Usage

**Manual (interactive)** — double‑click `update-plugins.bat`, or:
```powershell
pwsh -File .\update-plugins.ps1
```

**Dry run** — changes nothing, just shows what *would* update:
```powershell
powershell -File .\update-plugins.ps1 -DryRun
```

**Unattended** — no prompts; for automation/CI:
```powershell
powershell -File .\update-plugins.ps1 -Unattended
```

If a plugin fails, the interactive run offers **[R]etry / [S]kip / [L]og / [Q]uit**. Unattended auto‑retries once and exits non‑zero on failure. Every `claude` call has a hard timeout, so a stuck pull or hidden prompt can't hang the run.

## Weekly auto‑update (optional)

```powershell
# register: runs update-plugins.ps1 -Unattended weekly (default: Sunday 13:00)
powershell -File .\install-schedule.ps1
powershell -File .\install-schedule.ps1 -Day Saturday -Time 09:30

# remove
powershell -File .\uninstall-schedule.ps1
```
Creates a Windows Scheduled Task named **"Claude Code - Update Plugins"** (current user, runs only when logged on, non‑elevated). Manage it any time in `taskschd.msc`.

## Options

| Param | Default | Meaning |
|---|---|---|
| `-DryRun` | off | Simulate; run nothing. |
| `-Unattended` | off | No recovery menu; auto‑retry once; exit code reflects success. |
| `-MarketTimeoutSec` | 300 | Hard timeout for the marketplace refresh. |
| `-PluginTimeoutSec` | 120 | Hard timeout per plugin update. |

The tool targets the active profile (`$env:CLAUDE_CONFIG_DIR`, else `%USERPROFILE%\.claude`). It writes timestamped logs to `logs\` (keeps the last 15) and an `update-plugins.last.json` status file.

## How it works / notes

- **Marketplaces are refreshed all at once**, not one‑by‑one. Per‑name `claude plugin marketplace update <name>` does a strict `installLocation` check that fails if a marketplace's recorded path points at a different profile (e.g. after moving `CLAUDE_CONFIG_DIR`); the bulk call is lenient and works.
- **Restart Claude Code** (or `/reload-plugins`) to apply — the CLI stages updates and applies them on restart.
- Claude Code also has a native per‑marketplace **auto‑update** toggle in `/plugin` (official marketplaces on by default). This tool is the explicit, scheduled, logged alternative that covers third‑party marketplaces uniformly and gives you a dry‑run + recovery menu.

## License

[MIT](LICENSE) © 2026 danscMax. Not affiliated with Anthropic.
