---
name: rundown
description: Full uniform health + gaming report for this PC (YOUR-HOSTNAME). Use whenever the user says "rundown" (one word). Reviews every log (crashes, watchdogs, FanControl, HWiNFO, Parsec, Wi-Fi, feed watcher), reports findings, suggests fixes/installs, and reports last-game performance.
allowed-tools:
  - read
  - grep
  - glob
  - exec
---

# Rundown

The user typed "rundown". Produce the SAME report, with the SAME sections in the SAME order, every time, shown in chat — the collector already persists everything (`latest.txt`/`latest.html` + dated copies), just confirm where it saved.

**"rundown highlights"** (user phrase) = same collection, but report ONLY the non-green rows: any yellow/red/purple rows from the sheet, plus a one-line "everything else green" confirmation. Skip the full section tables.

## 1. Collect
Run the collector elevated via its on-demand task, then read the data sheet:

```powershell
$f='C:\ProgramData\DevinFix\rundown\latest.txt'; $b=(Get-Item $f -ea 0).LastWriteTime
Start-ScheduledTask DevinFix-Rundown
for($i=0;$i -lt 150;$i++){ Start-Sleep 2; if((Get-Item $f -ea 0).LastWriteTime -ne $b){ break } }
Start-Sleep 2; Get-Content $f
```
(shell_flavor powershell, timeout 400000). If the task fails, run `C:\ProgramData\DevinFix\rundown.ps1` directly (less detail when not elevated).

**Expected timing — do NOT wait blindly.** The collector writes `rundown\timing-last.txt` incrementally (one `section<TAB>seconds` line per completed section). Measured medians: BOOTSTRAP 0s, SYSTEM 1s, VERSIONS 1s, STABILITY 0s, WATCHDOGS ~5s, HEALTH GUARDS 0s, TELEMETRY ~2s, NETWORK 1s, AP SYSLOG ~2s (single batched login), LAST GAME 0s (no game in window) to ~9-25s (session stats slice), UPDATES 1s, SELF-HEAL ~1s (+janitor time only when it finds files). **Total typically 12-15s; up to ~40s when a game session is in the window; hard ceiling ~2 min.** If `timing-last.txt` hasn't gained a line in >120s, or the run exceeds ~5min, **it's wedged — stop it**: `Stop-ScheduledTask DevinFix-Rundown`, read `timing-last.txt` to see which section froze, investigate that specifically (the known wedge was Set-ScheduledTask-on-running-task; fixed via detached `ensure-rundown-trigger.ps1`). Don't keep polling a dead run.

The user-facing colored report is `rundown\latest.html` — a table where whole rows are tinted: green normal / yellow watch / red needs-user / purple auto-fixed. Dated copies live in ISO-week folders `rundown\<YYYY-Www>\` (45-day prune). Any non-clean run also lands a prefixed copy in `rundown\NEEDS-REVIEW\` (`RED - ` / `FIX - ` / `WATCH - rundown-*.html`). Flags record which keys earned them (`flags.json`); **when those keys are green again the flag auto-clears** (selfheal.log notes it) — only unresolved or user-unread flags accumulate. Check that folder when reporting and mention anything still sitting there. RED rows append `rundown\ALERTS.txt` and write an INVESTIGATE brief — **the user popup is LAST RESORT:** `agent-spawn-watch.ps1` escalates via `alert-user.ps1` only when the agent's result verdicts `NEEDS-USER` or the investigation fails/stalls >45m. RESOLVED/DEFERRED verdicts and all self-heals stay silent. LAST GAME only emits stats for sessions overlapping the window — older sessions show one "none in window" line. SELF-HEAL also runs a DISK JANITOR on `C:\Games\extracted from jd` (purges duplicate repack dirs + orphan bin fragments + installers for confirmed-installed games; never touches never-installed games), a weekly zip-backup of DevinFix to Victus `C:\DevinBackups` (keeps 4), a Sunday weekly-rollup html, and registers `DevinFix-AgentSpawn` (fires headless `devin.exe -p` on `NEEDS-REVIEW\INVESTIGATE-*.md` briefs — transcripts in `rundown\agent-runs\`; gated on one-time `devin auth login`). Guards: `persist_diff` (new tasks/services/startup/admins vs baseline), `nvme_deep` (media-error deltas), `wu_update_errors`. ntfy phone push via `send-remote-alert.ps1` (topic in `alert-config.json`). Share the folder path when the user asks for the visual version (a Desktop shortcut `Rundown Reports.lnk` exists).
Also read the previous sheet (`rundown\rundown-*.txt`, second newest) to note trends.

The sheet covers "since last rundown" (max 7 days). It also runs unattended daily at 13:00 — so the window may be hours, not minutes. Sections: SYSTEM, VERSIONS, STABILITY, WATCHDOGS, HEALTH GUARDS, TELEMETRY, NETWORK, AP SYSLOG, LAST GAME, UPDATES, SELF-HEAL. A rolling one-line-per-run history lives in `rundown\digest.log` — read it for multi-day trends.

HEALTH GUARDS rows are regression/freshness asserts — anything saying REGRESSION / FAIL / STALE / MISSING / PAST REBOOT WINDOW is a finding by definition. `notable_app_events` is crashes/hangs minus known Windows noise — only those need investigation. `ap_clients_online` names every AP client; syslog lines already have MACs/IPs resolved to device names (e.g. `<LAN>.225=SuperComPueTor`). Other useful keys: `pending_reboot` (SYSTEM), `victus_remote` (WinRM/Invoke-Command reachability + Victus-side WLAN drops), `victus_ping_ms`, `net_outage_kinds` (per-leg outage counts: AP-DOWN / VICTUS-DOWN / DNS-DOWN / NET-DOWN), `ap_uptime` (wedge zone is ~11-12h), `syslog_last_heard` (silence = wedge or listener dead).

SELF-HEAL reports automated actions already taken: AP reboots on the 5GHz wedge signature (>=3 "disconnected while associating" with uptime >=11h, or >=4 LINK-DOWNs with uptime >=12h) and restarts dead watcher tasks. If it fired, say so in Findings — the machine fixed itself, that's the point.

## 2. Investigate before reporting
For anything non-zero or odd, look it up before writing the report: event details (time, module, exit code), which log lines, whether it's already-fixed history or new. Context and past fixes are in `C:\ProgramData\DevinFix\HANDOFF.md` — note it is Windows-1252 encoded; read with `Get-Content -Encoding Default`, not UTF-8 file reads. Durable machine facts (header map, topology, credentials inventory, script landmines) are in `C:\ProgramData\DevinFix\MACHINE.md`; deeper history in `C:\Users\YOUR-USERNAME\AppData\Roaming\devin\cli\summaries\history_*.md`. Known background:
- FanControl: ADLX disabled + plugins removed 11-19 00:15; crash-loop events before that are history.
- MediaTek Wi-Fi 3.7.0.1476 + MT7922 shutdown hook since 11-19 01:36 (fixes the 0x9F).
- HWiNFO FPS (PresentMon) follows the FOREGROUND app; trust `fps_scope` (foreground-only when game-samples.csv has data).
- Thermal reference: post-BIOS-1804 CPU peaks ~84-90C under load; Tjmax 95C. GPU hotspot/mem junction OK below ~95/100C.
- Longshot has built-in frame generation (~240 FPS shown in game). HWiNFO 'presented' FPS (~60) is the base render rate; 'fps_displayed_avg' may include generated frames. Don't flag the 60 base as a cap.
- Parsec: user WANTS start-at-boot and ghost-session restarts (ParsecSelfHeal + parsec watchdog) so they can get back in remotely. Never suggest removing that; the post-boot restart is accepted.
- MSI Center app removed 11-20; SignalRGB is the only RGB controller.
- Pump is header-controlled (curve: 30C 50% ... 88C 100%), hardware floor ~1375 RPM.
- HWiNFO PresentMon counters attach to parsecd.exe (the Parsec stream) — FPS = what the remote user sees, not the game's internal rate.
- AP syslog receiver: UDP/514 -> C:\ProgramData\DevinFix\Syslog\syslog-*.log (task DevinFix-Syslog). Recurring AP-side 5GHz radio wedge (same "driver disconnected while associating" signature 11-18 and 11-20); AP power-cycle is the fix.

## 3. Report (exact layout)

```
# Rundown — <YYYY-MM-DD HH:mm>  (covers <window>)
**Verdict:** <Healthy | Watch | Action needed> — <one sentence>

## 1. Stability
| Check | Result | Note |   (bugchecks, KP41/6008, WHEA, GPU resets, live kernel reports, service crashes, app crashes, app hangs)

## 2. Watchdogs & background
| Item | Status | Note |   (FanControl + watchdog, HWiNFO logging, Parsec + both watchdogs, SM2 watch, game tracker, feed watcher, scheduled tasks)
Then a **Health guards** block: one line per HEALTH GUARDS row (ram_speed, dev_ab40, fancontrol_ver, fc_updater, fc_ipc_sensors, fresh_*). All-OK = one line saying so; any REGRESSION/FAIL/STALE/MISSING gets its own row and must appear in Findings.

## 3. Temps & cooling
| Sensor | Avg | Max | Note |   (CPU, CPU power, GPU, GPU hotspot, mem junction, board power, RAM load, pump, case fans)

## 4. Network
Wi-Fi line + disconnects (with cause) + profiles + `net_outage_kinds` + `victus_ping_ms` + `victus_remote` (one line: WinRM OK + its wlan_drops_24h / ics status, or FAIL). Then an "AP syslog" sub-block: listener status, `ap_uptime` (flag if past reboot window), message count/sources, notable AP-side lines (radio/5GHz/driver errors), last message + `syslog_last_heard` — or "no messages yet".

## 5. Last game — <name>
Session time/length, then | Metric | Value | table: FPS avg, 1% low, 0.1% low, worst 5%, 99% frametime, stutter %, GPU util/clock/power/temps, VRAM, CPU temp/usage, RAM, pump, crashes. Then 1-3 lines: what limited it (cap, GPU-bound, CPU-bound, VRAM/RAM), anything abnormal.

## 6. Updates
New updates from the feed watcher (or "none"), installed versions vs latest.

## 7. Findings
Numbered. Each: [OK|Watch|Fix] — what, evidence, why it matters.

## 8. Suggestions
Numbered. Each: Fix/Install/Tweak — exact action, expected effect, risk. Ask which to do.
```

Rules: every section always present (write "nothing new" if empty); same headings/table columns each time; short plain language; no changes to the system during a rundown — only suggest, then act on the user's pick.

**Data discipline (all agents):** every number in the report comes from a source re-read *this run* — the fresh `latest.txt`, log tails, process states, `Get-Date` math. Never report from memory, a prior rundown's values, or plausible-looking guesses. Distinguish raw vs derived figures (e.g. process uptime = `StartTime`→now, never the `CPU` column) and label derived numbers with their inputs. If a number implies an impossible timeline, re-measure instead of reporting it. If a source is unavailable, say so — stale data is no data.

**Chat rendering = colorized.** Prefix each table row / report line with the same color semantics as the HTML report: 🟢 normal/OK · 🟡 abnormal-watch · 🔴 needs the user · 🟣 auto-fixed (action text = steps taken). Section headers get the color of their worst row; all-green sections collapse to one 🟢 summary line. "rundown highlights" = only the non-green lines + a one-line all-green confirmation.
