# Codex and OpenCode server bootstrap

Shared engineering policy for Linux servers, with a matching Windows OpenCode
sync. GitHub (this repository, branch `main`) is the sole source of truth.

## New Linux servers

After the `dev` Linux user exists, the normal bootstrap installs pinned
Superpowers, the global policy, the engineering-standards skill, native skill
links for root/dev, and the 15-minute policy sync job:

```bash
curl -fsSL https://raw.githubusercontent.com/jon4eg04/usefull/main/codex-bootstrap/install.sh | bash
```

The installer is rerunnable and refuses to replace conflicting unmanaged skill
links or an unexpected/modified Superpowers checkout. Per-user authentication,
sessions, and other state are never shared. The existing AGENTS.md symlink
arrangement for Codex remains unchanged; OpenCode should use its existing
`~/.config/opencode/AGENTS.md` global policy link to `/etc/codex/AGENTS.md`.

## Existing Linux servers — one-time sync upgrade

Do **not** reinstall Superpowers. As an administrator, inspect the current
`/usr/local/sbin/codex-agents-sync` and `/etc/cron.d/codex-agents-sync`;
then download and run the upgraded managed script:

```bash
(
  set -e
  tmp="$(mktemp)"
  trap 'rm -f -- "$tmp"' EXIT
  curl -fsSL https://raw.githubusercontent.com/jon4eg04/usefull/main/codex-bootstrap/codex-agents-sync -o "$tmp"
  bash -n "$tmp"
  sudo bash "$tmp" --install
)
```

The existing cron is preserved if it has the expected 15-minute job;
a missing job is installed. Unexpected scripts or cron definitions are not
overwritten. The previous managed script is retained at
`/usr/local/sbin/codex-agents-sync.before-engineering-standards`.
The explicit setup step creates links for root and dev via the respective
user's privileges in `~/.agents/skills/engineering-standards` (shared global
discovery path supported by Codex and OpenCode). No existing skill with that
name is removed. If another account runs the backend, inspect its effective
home and configure it separately.

The existing job now refreshes two Markdown files only, from this repo:

- `/etc/codex/AGENTS.md`
- `/etc/codex/skills/engineering-standards/SKILL.md`

Downloads are validated and replaced atomically per file; failures retain the
last valid copy. No downloaded script is executed by cron, and executable sync
changes require another explicit installation. A single sync lock prevents
overlapping runs. The skill is refreshed before the policy that activates it.

Verify on each host (start with one host, then roll out to the others):

```bash
sudo /usr/local/sbin/codex-agents-sync
sudo sha256sum /etc/codex/AGENTS.md /etc/codex/skills/engineering-standards/SKILL.md
sudo -u dev test -r /home/dev/.agents/skills/engineering-standards/SKILL.md
sudo cat /etc/cron.d/codex-agents-sync
systemctl is-active cron
```

Use the actual dev home if different. In a new OpenCode session ask it to load
`engineering-standards` via the skill tool and report its header/version.
Filesystem readability is not proof of actual model discovery.

## Existing Windows OpenCode installations

Use PowerShell under the same Windows account that runs OpenCode (not SYSTEM).
The existing `OpenCode Global AGENTS Sync` task and its script are not changed.
Install a separate 15-minute user task for the skill:

```powershell
$tmp = Join-Path $env:TEMP ('opencode-engineering-sync-' + [Guid]::NewGuid().ToString('N') + '.ps1')
Invoke-WebRequest -UseBasicParsing -ErrorAction Stop -Uri 'https://raw.githubusercontent.com/jon4eg04/usefull/main/codex-bootstrap/opencode-engineering-sync.ps1' -OutFile $tmp
powershell.exe -NoProfile -ExecutionPolicy Bypass -File $tmp -Install
if ($LASTEXITCODE -eq 0) { Remove-Item -LiteralPath $tmp }
```

The installer validates the Markdown and installs
`~/.config/opencode/skills/engineering-standards/SKILL.md` (or the configured
XDG config location on Windows). It schedules the locally installed script as
`OpenCode Engineering Standards Sync`, running in the interactive user's
context when logged in. The scheduled action uses the GUI-subsystem Windows
Script Host (`wscript.exe`, JScript) to start PowerShell hidden from the outset
and propagate its exit code. This avoids flashing a console. The action
refreshes Markdown only, not executable code. Existing unrelated or conflicting
paths/tasks are not replaced. For installations made with the original v1
script, rerun the same installer once to migrate the task action in place;
its trigger, settings and the AGENTS.md sync task remain unchanged.

```powershell
Get-ScheduledTask -TaskName 'OpenCode Engineering Standards Sync'
Start-ScheduledTask -TaskName 'OpenCode Engineering Standards Sync'
# After the task finishes:
Get-ScheduledTaskInfo -TaskName 'OpenCode Engineering Standards Sync'
Get-FileHash "$HOME\.config\opencode\skills\engineering-standards\SKILL.md"
```

For custom XDG_CONFIG_HOME use the corresponding path. Start a new OpenCode
session and verify actual skill loading. Windows Task Scheduler replaces cron;
a device cannot refresh while offline. The old valid copy remains usable.

## Updating

Edit the skill in `skills/engineering-standards/SKILL.md` and increment the
metadata version for material changes. Keep its identity header and completion
marker. The global AGENTS.md activates it for nontrivial work and uses existing
Superpowers as the workflow. Do not edit synced copies locally. The cron/task
downloads Markdown only; review changes to executable sync code before manually
installing it.

Run isolated sync tests on Linux:

```bash
bash codex-bootstrap/tests/test-codex-agents-sync.sh
```

To roll Superpowers forward, review the new upstream release and change
SUPERPOWERS_REF in install.sh separately. Engineering-standards sync does not
update Superpowers or other skills.
