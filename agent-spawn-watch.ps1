# agent-spawn-watch.ps1 - fires a headless Devin session when the rundown writes an INVESTIGATE-*.md brief (RED rows).
# Runs as YOUR-USERNAME (interactive + highest via DevinFix-AgentSpawn task, every 5 min). Rate-limited, lock-guarded.
# ALSO the alert gatekeeper: scans results for VERDICT lines and only escalates to the user via
# alert-user.ps1 on NEEDS-USER, a missing verdict, or an investigation that failed/stalled >45 min.
$D='C:\ProgramData\DevinFix'; $NR="$D\rundown\NEEDS-REVIEW"; $AR="$D\rundown\agent-runs"
$DEVIN="$env:LOCALAPPDATA\Programs\Devin\resources\app\extensions\windsurf\devin\bin\devin.exe"
New-Item $AR -ItemType Directory -Force -ea 0 | Out-Null
$lock="$AR\agent.lock"; $stateF="$AR\last-spawn.txt"

# AB40 self-heal: this task is elevated, so re-disable the AMD HD audio bus here every pass.
# Replaces the broken GuardAB40Nudge conhost--headless delegation (conhost never runs the child command).
# Quiet when healthy - only logs on action.
# Match by DEV_AB40 prefix - the trailing devnode (6&...) changes when the GPU re-enumerates (DDU/driver reinstall/BIOS).
$ab40dev=Get-PnpDevice -ErrorAction SilentlyContinue | Where-Object {$_.InstanceId -like 'PCI\VEN_1002&DEV_AB40*'}
foreach($d in @($ab40dev)){
  if($d.Status -eq 'OK'){
    try{
      Disable-PnpDevice -InstanceId $d.InstanceId -Confirm:$false -ErrorAction Stop
      "$(Get-Date -f 'MM-dd HH:mm:ss') re-disabled DEV_AB40 (agent-spawn pass) [$($d.InstanceId)]" | Out-File "$D\fix-amd-audio.log" -Append
    }catch{
      "$(Get-Date -f 'MM-dd HH:mm:ss') DEV_AB40 disable failed: $($_.Exception.Message)" | Out-File "$D\fix-amd-audio.log" -Append
    }
  }
}

function Check-Results {
  # result files: escalate only on NEEDS-USER or missing verdict; RESOLVED/DEFERRED stay silent
  foreach($res in @(Get-ChildItem $NR -Filter 'INVESTIGATE-*.result.md' -ea 0)){
    if(Test-Path "$AR\$($res.Name).alerted"){ continue }
    $verdict=((Select-String -Path $res.FullName -Pattern 'VERDICT:\s*(.+)' | Select-Object -Last 1).Matches.Groups[1].Value+'').Trim()
    $stampV=$res.BaseName -replace 'INVESTIGATE-','' -replace '\.result$',''
    if($verdict -match '^NEEDS-USER\s*:?\s*(.*)'){
      & "$D\alert-user.ps1" -Sig "esc-$stampV" -Body "RUNDOWN NEEDS YOU - $($Matches[1].Trim()) - details: NEEDS-REVIEW\$($res.Name)"
    }elseif(-not $verdict){
      & "$D\alert-user.ps1" -Sig "nov-$stampV" -Body "RUNDOWN: agent finished INVESTIGATE-$stampV but wrote no verdict - check NEEDS-REVIEW\$($res.Name)"
    }
    "alerted $(Get-Date -f o) verdict=$verdict" | Set-Content "$AR\$($res.Name).alerted"
  }
  # stale: investigation ended (.done) but no result file after 45m - unless it was superseded
  # strict stamp match - *.result.md.done artifacts are not investigations
  foreach($dn in @(Get-ChildItem $NR -Filter 'INVESTIGATE-*.md.done' -ea 0 | ?{ $_.Name -match '^INVESTIGATE-\d{8}-\d{4}\.md\.done$' })){
    if((Test-Path "$AR\$($dn.Name).alerted") -or $dn.LastWriteTime -gt (Get-Date).AddMinutes(-45)){ continue }
    $stampD=$dn.Name -replace 'INVESTIGATE-','' -replace '\.md\.done$',''
    $doneTxt=(Get-Content $dn.FullName -Raw)+''
    if($doneTxt -match 'superseded' -or (Test-Path "$NR\INVESTIGATE-$stampD.result.md")){ "alerted ok" | Set-Content "$AR\$($dn.Name).alerted"; continue }
    & "$D\alert-user.ps1" -Sig "nores-$stampD" -Body "RUNDOWN NEEDS YOU - agent investigated ($stampD) but wrote no result ($($doneTxt.Trim())) - red rows may be unresolved. See latest.html"
    "alerted no-result" | Set-Content "$AR\$($dn.Name).alerted"
  }
  # stale: brief written >45m ago, never picked up, and nothing explains it (no active agent, no recent spawn)
  $lockBusy=(Test-Path $lock) -and (Get-Item $lock).LastWriteTime -gt (Get-Date).AddHours(-2)
  $spawnRecent=$false; if(Test-Path $stateF){ try{ $spawnRecent=[datetime](Get-Content $stateF -Raw) -gt (Get-Date).AddHours(-3) }catch{} }
  foreach($pb in @(Get-ChildItem $NR -Filter 'INVESTIGATE-*.md' -ea 0 | ?{ $_.BaseName -match '^INVESTIGATE-\d{8}-\d{4}$' -and -not(Test-Path "$($_.FullName).done") })){
    if($pb.LastWriteTime -gt (Get-Date).AddMinutes(-45) -or (Test-Path "$AR\$($pb.Name).alerted") -or $lockBusy -or $spawnRecent){ continue }
    & "$D\alert-user.ps1" -Sig "nospawn-$($pb.BaseName)" -Body "RUNDOWN NEEDS YOU - red rows flagged ($($pb.BaseName)) but no investigation started in 45m - see latest.html + NEEDS-REVIEW"
    "alerted never-started" | Set-Content "$AR\$($pb.Name).alerted"
  }
}
Check-Results  # runs before every early-exit so escalations fire even if spawning is blocked
& "$D\alert-user.ps1" -Flush     # fire any popups deferred during fullscreen use

if(-not(Test-Path $DEVIN)){ exit }
# CLI needs one-time `devin auth login` - without it -p hangs on an unrenderable login prompt. Skip quietly until authed.
$authOut=(& $DEVIN auth status 2>&1 | Out-String)
if($authOut -match 'not logged in' -or -not(Test-Path "$env:APPDATA\devin\credentials.toml")){ "auth-missing $(Get-Date -f 'MM-dd HH:mm')" | Set-Content "$AR\auth-pending.txt"; exit }
Remove-Item "$AR\auth-pending.txt" -Force -ea 0
# clear stale lock (>2h = previous agent run died)
if((Test-Path $lock) -and (Get-Item $lock).LastWriteTime -lt (Get-Date).AddHours(-2)){ Remove-Item $lock -Force -ea 0 }
if(Test-Path $lock){ exit }
if(Test-Path $stateF){ try{ if([datetime](Get-Content $stateF -Raw) -gt (Get-Date).AddHours(-3)){ exit } }catch{} }
$pend=@(Get-ChildItem $NR -Filter 'INVESTIGATE-*.md' -ea 0 | ?{ $_.BaseName -match '^INVESTIGATE-\d{8}-\d{4}$' -and -not(Test-Path "$($_.FullName).done") } | Sort-Object LastWriteTime)
if(-not $pend.Count){ exit }
$b=$pend[-1]
foreach($o in ($pend | Select-Object -SkipLast 1)){ "superseded by $($b.Name)" | Set-Content "$($o.FullName).done"; Move-Item $o.FullName $AR -Force -ea 0 }
"started $(Get-Date -f o)" | Set-Content $lock; Get-Date -f o | Set-Content $stateF
$tag=$b.BaseName -replace 'INVESTIGATE-',''
$log="$AR\run-$tag.log"; $exp="$AR\run-$tag.atif.jsonl"
Push-Location 'C:\ProgramData\DevinFix'
try{
  $proc=Start-Process -FilePath $DEVIN -ArgumentList '-p','--prompt-file',$b.FullName,'--permission-mode','smart','--respect-workspace-trust','false','--export',$exp -WorkingDirectory 'C:\ProgramData\DevinFix' -RedirectStandardOutput $log -RedirectStandardError "$log.err" -PassThru -NoNewWindow
  if(-not $proc.WaitForExit(1800000)){ Stop-Process -Id $proc.Id -Force -ea 0; "timeout 30min $(Get-Date -f o)" | Set-Content "$($b.FullName).done" }
  else{ "done $(Get-Date -f o) exit=$($proc.ExitCode)" | Set-Content "$($b.FullName).done" }
}catch{ "spawn_error $(Get-Date -f o): $($_.Exception.Message)" | Set-Content "$($b.FullName).done" }
Pop-Location
Move-Item $b.FullName $AR -Force -ea 0
Remove-Item $lock -Force -ea 0
Check-Results  # process this run's result immediately instead of waiting for the next pass
