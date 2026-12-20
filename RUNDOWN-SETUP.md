# Rundown — setup / porting handoff

How to get the "rundown" health-report system running on a new PC.
Written 2026-12-20 against YOUR-HOSTNAME's live install.

> **For the receiving Devin:** this doc + the `DevinFix` folder are the
> whole payload. Install order: (1) copy the files listed in Tier 0 to
> `C:\ProgramData\DevinFix\`, (2) register the `DevinFix-Rundown` task
> (elevated block below), (3) copy `rundown\SKILL.md` to
> `%APPDATA%\devin\skills\rundown\SKILL.md`, (4) run the task once and
> verify `rundown\latest.txt` appears, (5) edit the machine-specific
> hardcodes listed near the bottom. Everything else (feeders, alerts,
> self-heal) is additive — install per the Tier tables. If anything's
> ambiguous, `rundown.ps1` is readable top-to-bottom and each feeder
> script is <200 lines.

## What it is

Three layers, all optional-ish, degrading gracefully:

1. **Collector** — `rundown.ps1`, a ~58KB self-contained PowerShell script.
   Reads event logs, scheduled tasks, processes, and a set of CSV/log
   "feeder" files; writes a fixed-format data sheet + colorized HTML to
   `C:\ProgramData\DevinFix\rundown\`. Runs daily at 13:00 via scheduled
   task `DevinFix-Rundown` (SYSTEM/Highest), or on demand.
2. **Feeders** — small always-on watcher scripts that produce the CSVs the
   collector reads (temps, network outages, game sessions, update feed).
   Each is optional; missing ones just yield "n/a"/"no file" rows, or
   flagged health-guard rows you should edit out for the new machine.
3. **Chat front-end** — a Devin skill (`SKILL.md`) that defines the
   "rundown" command: run the collector task, read `latest.txt`, render the
   colored report. Without it the data still collects; you just read
   `latest.html` yourself.

## Tier 0 — minimum viable (15 min)

Copy to `C:\ProgramData\DevinFix\` on the new machine:

| File | Purpose |
|---|---|
| `rundown.ps1` | the collector |
| `ensure-rundown-trigger.ps1` | re-adds the daily trigger if lost (task can't edit itself while running — deadlock fix) |
| `run_hidden.vbs` | generic hidden launcher used by all watcher tasks |

Then, **elevated PowerShell**, register the task:

```powershell
$a = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "C:\ProgramData\DevinFix\rundown.ps1"'
$t = New-ScheduledTaskTrigger -Daily -At 13:00
$p = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
$s = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([timespan]::FromMinutes(10)) -MultipleInstances IgnoreNew
Register-ScheduledTask -TaskName 'DevinFix-Rundown' -Action $a -Trigger $t -Principal $p -Settings $s
```

Verify: `Start-ScheduledTask DevinFix-Rundown` → wait ~30s → read
`C:\ProgramData\DevinFix\rundown\latest.txt`. First run also
self-seeds `persistence-baseline.json` (persist_diff baseline) and
self-registers the `HWiNFO` and `DevinFix-AgentSpawn` tasks.

Install the chat skill (per user) — a copy ships inside the folder:

```
copy C:\ProgramData\DevinFix\rundown\SKILL.md -> %APPDATA%\devin\skills\rundown\SKILL.md
```

That's it — `rundown` works. Sections with missing feeders show n/a; the
machine-specific health guards (below) will flag until edited.

### If zipping a transfer bundle, grab exactly:

```
rundown.ps1
ensure-rundown-trigger.ps1
run_hidden.vbs
rundown\SKILL.md            (the chat command definition)
net-watch.ps1               (network feeder)
game-tracker.ps1            (last-game feeder)
hwinfo-launch.ps1, hwinfo-start-logging.ps1   (temps feeder; needs HWiNFO64 installed)
FeedWatch\feed-watch.ps1    (updates feeder)
alert-user.ps1, send-remote-alert.ps1         (alert layer)
agent-spawn-watch.ps1                         (self-heal layer)
RUNDOWN-SETUP.md            (this doc)
```

Skip `persistence-baseline.json`, `state.json`, `alert-config.json`,
old CSVs/logs — the collector re-seeds all of them on first run; stale
state from the old machine is worse than none.

## Tier 1 — feeders (the good data)

Each feeder = one script + one scheduled task (logon/boot trigger,
runs via `run_hidden.vbs` to stay hidden):

| Section it feeds | Script | Task | Trigger / principal | Output file |
|---|---|---|---|---|
| TELEMETRY (temps/fans/power) | `hwinfo-start-logging.ps1` (+ `hwinfo-launch.ps1`) | `DevinFix-HWiNFO-AutoLog`, `HWiNFO` | logon, elevated | `Sensors.csv` — needs **HWiNFO64** installed, sensor logging enabled |
| NETWORK outages | `net-watch.ps1` | `DevinFix-NetWatch` | boot, any user, limited | `net-watch.csv` (hourly ping/DNS rows) |
| LAST GAME + RAMHIGH | `game-tracker.ps1` | `DevinFix-GameTracker` | logon, limited | `games.csv`, `game-tracker.log`, `game-samples.csv` |
| UPDATES (driver feed) | `FeedWatch\feed-watch.ps1` | `DevinFix-FeedWatch` | logon, limited | `FeedWatch\feedwatch.log`, `found.csv` |
| AP SYSLOG (optional) | `Syslog\syslog-listen.ps1` | `DevinFix-Syslog` | boot, SYSTEM | `Syslog\syslog-*.log` — only if a device actually sends syslog to UDP/514 |

HWiNFO is the big one: the whole temps/cooling table + last-game FPS/
VRAM stats come from `Sensors.csv`. Install HWiNFO64, enable
"auto-start logging" (the launch scripts handle this), and the
collector picks it up.

## Tier 2 — alerting + self-heal (optional)

| Piece | Files | What it does |
|---|---|---|
| Phone push (ntfy) | `alert-config.json`, `send-remote-alert.ps1`, `alert-user.ps1` | RED rows push to an ntfy topic; `alert-config.json` holds `{ntfy_topic, enabled}` — mint a fresh random topic per machine |
| Self-investigation | `agent-spawn-watch.ps1` + task `DevinFix-AgentSpawn` (every 5 min) | On RED rows, writes an INVESTIGATE brief to `NEEDS-REVIEW\` and fires headless `devin.exe -p`; verdict RESOLVED/DEFERRED stays silent, NEEDS-USER pops an alert. Needs Devin CLI installed + `devin auth login` once. **Edit the hardcoded `devin.exe` path** (user-scoped install dir) |
| Calendar line | `integrations-config.json` + `gcal-read.ps1` | optional `calendar_today` row from a Google Calendar ICS URL |
| Persistence watchdog | `persistence-baseline.json` | auto-seeded first run; flags NEW tasks/services/startup/admins vs baseline |

## Machine-specific hardcodes to edit after porting

These are YOUR-HOSTNAME asserts baked into `rundown.ps1` — expect
REGRESSION/false-flag rows until adjusted:

- `ram_speed` — expects ≥5900 MT/s (EXPO 6000). Edit threshold.
- `dev_ab40` — AMD audio device must stay disabled (AMD-specific guard).
- `fancontrol_ver` — expects exactly `286` at `C:\FanControl48` (+ `Updater.exe.disabled`, `ipc_client.exe`, `watchdog.csv`). Change path/version or remove the 3 guard rows if no FanControl.
- `wifi_driver` regex — `MT7922|RZ616|AX210|BE200|MT7921`; add your card.
- `gpu_driver` regex `'RX'` + `adrenalin`/`amd_chipset` rows — AMD-specific.
- WATCHDOGS `$tasks` list + log paths — `C:\FanControl48\watchdog.log`, `C:\ParsecWatch\watchdog.log`, `C:\SM2Watch\watchdog.log`, `parsec-watchdog.log`, `game-tracker.log`. Edit list or accept "missing" rows.
- `$victusRetired=$true` + `net use ... devwatch` share block — Victus/ICS legacy; already gated, leave or delete.
- `ap-api.ps1`/`ap-reboot.ps1` (D-Link M15 wedge fixer, hardcoded AP password) — appliance-specific; the AP SYSLOG section is inert without a syslog sender anyway.
- `fresh_*` freshness asserts — filename | path | max-age-seconds | task name tuples; edit to match which feeders you installed.
- `alert-config.json` — mint a new `ntfy_topic`.
- AgentSpawn's `devin.exe` path + `YOUR-USERNAME` username in task principals (rundown registers some tasks with `-UserId "$env:COMPUTERNAME\YOUR-USERNAME"` — port accordingly).

## State files the collector maintains (in `rundown\`)

`latest.txt`/`latest.html` (current sheet), `YYYY-Www\` dated copies
(45-day prune), `digest.log` (one-line-per-run trend), `state.json`
(last-run timestamp → defines the "since last rundown" window),
`timing-last.txt`/`timing-history.json` (per-section perf),
`selfheal.log`, `ALERTS.txt` (RED history), `NEEDS-REVIEW\`
(flagged copies: RED/FIX/WATCH prefixes + INVESTIGATE briefs),
`agent-runs\` (spawned-agent transcripts), `flags.json`.

## Verify on the new machine

1. `Start-ScheduledTask DevinFix-Rundown` → `rundown\latest.txt` appears <2min (typical 12-40s).
2. `latest.html` opens colorized; `digest.log` gains a line.
3. Type `rundown` in a Devin session → report renders in chat.
4. After the first daily 13:00 run, check `NEEDS-REVIEW\` is empty and `persist_diff: OK`.

## Gotchas learned the hard way (YOUR-HOSTNAME)

- The task **cannot modify itself while running** (Set-ScheduledTask
  deadlock) — hence detached `ensure-rundown-trigger.ps1`.
- Un-elevated runs work but lose detail (`live_kernel_reports` → n/a).
- `hwinfo_archives` watches `SensorLogs\`; HWiNFO CSV rotates there.
- Sheets older than 7 days clamp the window to 7 days.
- On machines with no feeders at all the run is still ~10s and produces
  a useful SYSTEM/STABILITY/NETWORK shell — feeders add the fun parts.

## Peak-potential checklist � new machine bring-up

The bundle above is the *observability* layer � it makes drift and faults
visible. Actual performance is per-machine; work this list on the new box,
then let rundown verify it stays put. Order matters roughly top-down.

### Firmware / silicon
- [ ] BIOS current (check board vendor page; update before OS tuning)
- [ ] **EXPO/XMP on** � the `ram_speed` guard exists to catch this; verify rated MT/s in the first rundown, not "4800"
- [ ] **ReBAR / Smart Access Memory on** (above-4G decoding + ReBAR in BIOS) � free GPU perf on modern boards
- [ ] PBO/Precision Boost defaults sane; no vendor "game boost" auto-OC until baseline is stable
- [ ] Fan curve set (FanControl or BIOS) � the health guards assume FanControl; either install it or delete those rows

### Drivers / OS
- [ ] Chipset driver (AMD/Intel) + latest stable GPU driver � feed-watch will then *track* new releases
- [ ] Windows fully updated; `pending_reboot` row should read "none" after the post-install reboot
- [ ] Power plan: High performance / Ryzen Balanced as appropriate; verify `powercfg /a` sleep states not broken
- [ ] HAGS on (usually fine) � but if game instability shows up, it's an early A/B suspect
- [ ] Startup audit � Task Manager startup tab + `persist_diff` baseline seeded on first rundown run; anything new after that gets flagged automatically

### Monitoring bring-up (in order)
- [ ] Tier 0 core (collector + task + skill) ? first `latest.txt` green-ish
- [ ] HWiNFO + auto-log ? temps/fans/power telemetry fills in
- [ ] net-watch + game-tracker + feed-watch ? outages, last-game stats, update feed
- [ ] persistence-baseline seeded (automatic); ntfy topic if phone alerts wanted

### First-week acceptance criteria
- [ ] `rundown` shows all-green Stability for a normal day
- [ ] A game session produces a LAST GAME table with real FPS/VRAM numbers
- [ ] HEALTH GUARDS all OK � every REGRESSION/FAIL line resolved or edited for this hardware
- [ ] No NEEDS-REVIEW accumulation � flags cleared or fixed within a day

### Honest notes
- Temps only become "peak" after a few days of baseline � don't chase
  single spikes; watch the digest.log trends.
- The self-heal AgentSpawn layer assumes Devin on the new machine;
  without it, RED rows still append to ALERTS.txt, just silently.
- Anything in the bundle that assumes specific hardware (AMD guards,
  FanControl version pin) is a *pattern* to adapt � the value is the
  asserts, not the exact thresholds.
