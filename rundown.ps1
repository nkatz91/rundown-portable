# rundown.ps1 - collects everything for the "rundown" report into one fixed-format data sheet.
# Output: C:\ProgramData\DevinFix\rundown\latest.txt (+ dated copy). Run elevated (task DevinFix-Rundown) for full detail.
$ErrorActionPreference='SilentlyContinue'
$D='C:\ProgramData\DevinFix'; $RD="$D\rundown"; New-Item $RD -ItemType Directory -Force | Out-Null
$stateF="$RD\state.json"
$now=Get-Date
$prev= if(Test-Path $stateF){ [datetime](Get-Content $stateF -Raw | ConvertFrom-Json).lastRun } else { $now.AddDays(-7) }
if(($now-$prev).TotalDays -gt 7){ $prev=$now.AddDays(-7) }
$out=New-Object System.Collections.Generic.List[string]
$script:sw=[Diagnostics.Stopwatch]::StartNew(); $script:lastMark=$script:sw.Elapsed; $script:curSec='BOOTSTRAP'; $timings=[ordered]@{}
$tf="$RD\timing-last.txt"; '' | Set-Content $tf
function Mark{ $e=$script:sw.Elapsed; $d=[int]($e-$script:lastMark).TotalSeconds; $script:lastMark=$e; $timings[$script:curSec]=$d; "$($script:curSec)`t$d" | Add-Content $tf }
function W($s=''){ $out.Add([string]$s) }
function Sec($n){ Mark; W ''; W "## $n"; $script:curSec=$n }
function KV($k,$v){ W ("{0}: {1}" -f $k,$v) }
function R1($x){ if($x -eq $null){'n/a'}else{[math]::Round([double]$x,1)} }
$elev = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

W "RUNDOWN DATA  generated $($now.ToString('yyyy-MM-dd HH:mm'))  window: since $($prev.ToString('yyyy-MM-dd HH:mm')) ($([math]::Round(($now-$prev).TotalHours,1))h)  elevated=$elev"

# ---------------- SYSTEM ----------------
Sec 'SYSTEM'
$os=Get-CimInstance Win32_OperatingSystem
KV 'uptime_h' (R1 ($now-$os.LastBootUpTime).TotalHours)
KV 'last_boot' $os.LastBootUpTime.ToString('yyyy-MM-dd HH:mm')
$rb=Get-WinEvent -FilterHashtable @{LogName='System';Id=1074;StartTime=$prev} -MaxEvents 3 | %{ ($_.Message -split "`n")[0] -replace '\s+',' ' }
KV 'restarts_initiated' ($(if($rb){($rb | %{ [regex]::Match($_,'process (\S+)').Groups[1].Value -replace '.*\\','' }) -join ', '}else{'none'}))
KV 'os_build' "$($os.Caption) $($os.Version)"
KV 'ram_free_gb' (R1 ($os.FreePhysicalMemory/1MB))
$c=Get-PSDrive C; KV 'disk_C_free_gb' "$(R1 ($c.Free/1GB)) of $(R1 (($c.Used+$c.Free)/1GB))"
Get-PhysicalDisk | %{ $rc=$_ | Get-StorageReliabilityCounter; KV "disk[$($_.FriendlyName)]" "health=$($_.HealthStatus) temp=$($rc.Temperature)C wear=$($rc.Wear)% read_err=$($rc.ReadErrorsTotal)" }
$pend=@(); if(Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending'){$pend+='CBS'}; if(Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired'){$pend+='WU'}; if(Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' -Name PendingFileRenameOperations -ea 0){$pend+='file-rename'}
KV 'pending_reboot' $(if($pend){'PENDING: '+($pend -join '+')}else{'none'})
$icfg="$D\integrations-config.json"
if((Test-Path $icfg) -and ((Get-Content $icfg -Raw | ConvertFrom-Json).gcal_ics_url)){
  $evs=@(& "$D\gcal-read.ps1" -DaysAhead 2 -From $now.Date | ?{$_.when -is [datetime]})
  KV 'calendar_today' $(if($evs){ ($evs | %{ "$($_.when.ToString('HH:mm')) $($_.summary)" }) -join ' | ' }else{'none in next 48h'})
}

Sec 'VERSIONS'
function Un($p){ (Get-ItemProperty HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*,HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\* | ?{$_.DisplayName -match $p} | Select -First 1).DisplayVersion }
KV 'bios' (Get-CimInstance Win32_BIOS).SMBIOSBIOSVersion
KV 'adrenalin' (Un '^AMD Software')
KV 'gpu_driver' ((Get-CimInstance Win32_VideoController | ?{$_.Name -match 'RX'}).DriverVersion)
KV 'amd_chipset' (Un '^AMD Chipset Software')
$wa=Get-NetAdapter -ea 0 | ?{$_.InterfaceDescription -match 'Wi-Fi|Wireless|MediaTek|AX210|BE200'} | ?{$_.Status -eq 'Up'} | Select -First 1
if(-not $wa){ $wa=Get-NetAdapter -ea 0 | ?{$_.InterfaceDescription -match 'Wi-Fi|Wireless|MediaTek|AX210|BE200'} | Select -First 1 }
KV 'wifi_driver' $(if($wa){"$($wa.InterfaceDescription -replace '.*(MT7922|RZ616|AX210|BE200|MT7921).*','$1') $($wa.DriverVersion)"}else{'no wifi adapter found'})
KV 'fancontrol' (Get-Item C:\FanControl48\FanControl.exe).VersionInfo.FileMajorPart
KV 'hwinfo' (Get-Item 'C:\Program Files\HWiNFO64\HWiNFO64.exe').VersionInfo.FileVersion

# ---------------- STABILITY ----------------
Sec 'STABILITY (window)'
function Cnt($h){ @(Get-WinEvent -FilterHashtable $h).Count }
KV 'bugchecks_1001' (Cnt @{LogName='System';Id=1001;ProviderName='Microsoft-Windows-WER-SystemErrorReporting';StartTime=$prev})
$bc=Get-WinEvent -FilterHashtable @{LogName='System';Id=1001;ProviderName='Microsoft-Windows-WER-SystemErrorReporting';StartTime=$prev} | %{ "$($_.TimeCreated.ToString('MM-dd HH:mm')) " + [regex]::Match($_.Message,'0x[0-9a-f]{8}').Value }
if($bc){ KV 'bugcheck_list' ($bc -join '; ') }
KV 'kernel_power_41' (Cnt @{LogName='System';Id=41;StartTime=$prev})
KV 'unexpected_shutdown_6008' (Cnt @{LogName='System';Id=6008;StartTime=$prev})
KV 'whea_errors' (Cnt @{LogName='System';ProviderName='Microsoft-Windows-WHEA-Logger';StartTime=$prev})
KV 'gpu_driver_resets_4101' (Cnt @{LogName='System';Id=4101;StartTime=$prev})
$lk=Get-ChildItem C:\Windows\LiveKernelReports -Recurse -Filter *.dmp | ?{$_.LastWriteTime -gt $prev}
KV 'live_kernel_reports' ($(if($lk){($lk | %{ "$($_.Directory.Name)@$($_.LastWriteTime.ToString('MM-dd HH:mm'))" }) -join ', '}else{if($elev){'0'}else{'n/a (not elevated)'}}))
$sv=Get-WinEvent -FilterHashtable @{LogName='System';Id=7031,7034;StartTime=$prev} | Group-Object { $_.Properties[0].Value } | %{ "$($_.Name) x$($_.Count)" }
KV 'service_crashes' ($(if($sv){$sv -join ', '}else{'0'}))
$ac=Get-WinEvent -FilterHashtable @{LogName='Application';Id=1000;StartTime=$prev} | Group-Object { "$($_.Properties[0].Value) [$($_.Properties[3].Value)]" } | Sort Count -Desc | Select -First 8 | %{ "$($_.Name) x$($_.Count)" }
KV 'app_crashes' ($(if($ac){$ac -join ', '}else{'0'}))
$ah=Get-WinEvent -FilterHashtable @{LogName='Application';Id=1002;StartTime=$prev} | Group-Object { $_.Properties[0].Value } | %{ "$($_.Name) x$($_.Count)" }
KV 'app_hangs' ($(if($ah){$ah -join ', '}else{'0'}))
# separate known Windows background noise from anything worth a look
$noise='CrossDevice|SearchHost|TextInputHost|ShellExperience|Widgets|PhoneExperience|StartMenuExperience|LockApp|GameBar|SettingSyncHost|WinStore|smartscreen|RuntimeBroker|dllhost|backgroundTaskHost'
$notable=@($ac+$ah | ?{ $_ -and ($_ -notmatch $noise) })
KV 'notable_app_events' $(if($notable){$notable -join ', '}else{'0'})
$de=Get-WinEvent -FilterHashtable @{LogName='System';Level=1,2;StartTime=$prev} | ?{ $_.Id -notin 7031,7034,1001,41,6008,10010,10005,7000,7009,7023,2042,219 } | Group-Object { "$($_.ProviderName -replace 'Microsoft-Windows-','')/$($_.Id)" } | Sort Count -Desc | Select -First 6 | %{ "$($_.Name) x$($_.Count)" }
KV 'other_system_errors' ($(if($de){$de -join ', '}else{'0'}))

# ---------------- WATCHDOGS / TASKS ----------------
Sec 'WATCHDOGS'
function LogSince($path,$pat){
  if(-not (Test-Path $path)){ return 'missing' }
  $l=Get-Content $path | ?{ $_ -match '^(\d{4}-\d{2}-\d{2}[ T]\d{2}:\d{2}:\d{2})' -and ([datetime]$matches[1]) -gt $prev }
  $hits=@($l | ?{ $_ -match $pat })
  "lines=$(@($l).Count) events=$($hits.Count)" + $(if($hits){ ' | ' + (($hits | Select -Last 3) -join ' || ') })
}
KV 'fancontrol_watchdog' (LogSince 'C:\FanControl48\watchdog.log' 'RESTART|relaunch|fail')
KV 'parsec_selfheal' (LogSince 'C:\ParsecWatch\watchdog.log' 'restart|fix|fail|heal|kill')
KV 'parsec_watchdog' (LogSince "$D\parsec-watchdog.log" 'restart|fail|kill')
KV 'sm2_memwatch' (LogSince 'C:\SM2Watch\watchdog.log' 'kill|restart|high|fail')
KV 'game_tracker' (LogSince "$D\game-tracker.log" 'error')
foreach($p in 'FanControl','HWiNFO64','parsecd','SignalRgb'){ KV "proc_$p" $(if(Get-Process $p){'running'}else{'NOT RUNNING'}) }
KV 'proc_game_tracker' $(if(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | ?{$_.CommandLine -match 'game-tracker'}){'running'}else{'NOT RUNNING'})
$tasks='FanControlWatchdog','FanControl','HWiNFO','DevinFix-HWiNFO-AutoLog','ParsecSelfHeal','SM2MemWatchdog','DevinFix-FeedWatch','DevinFix-GameTracker'
foreach($t in $tasks){ $i=Get-ScheduledTaskInfo -TaskName $t; $s=Get-ScheduledTask -TaskName $t
  KV "task[$t]" $(if($s){ "state=$($s.State) last=$(if($i){$i.LastRunTime.ToString('MM-dd HH:mm')}) result=$(if($i){ if($i.LastTaskResult -eq 0x41303){'not-run-yet'}else{'0x{0:X}' -f $i.LastTaskResult} })" }else{'MISSING'}) }

# ---------------- HEALTH GUARDS (regression + freshness asserts) ----------------
Sec 'HEALTH GUARDS'
$pm=Get-CimInstance Win32_PhysicalMemory | Select -First 1
KV 'ram_speed' "$(if($pm){$pm.ConfiguredClockSpeed}else{'?'}) MT/s $(if($pm -and [int]$pm.ConfiguredClockSpeed -ge 5900){'OK'}else{'REGRESSION - expect 6000 (EXPO off?)'})"
$ab40=Get-PnpDevice -ea 0 | Where-Object {$_.InstanceId -like 'PCI\VEN_1002&DEV_AB40*'}
$ab40en=@($ab40 | Where-Object {$_.Status -ne 'Error'})
KV 'dev_ab40' $(if($ab40en){"ENABLED REGRESSION - rerun fix-amd-audio.ps1 (status=$($ab40en[0].Status) on $($ab40en[0].InstanceId))"}elseif($ab40){'disabled OK'}else{'not found - GPU re-enumerated?'})
$fcv=(Get-Item 'C:\FanControl48\FanControl.exe' -ea 0).VersionInfo.FileMajorPart
KV 'fancontrol_ver' "$fcv $(if($fcv -eq 286){'OK'}else{'WARN - expect 286 (v287+ breaks ipc_client)'})"
KV 'fc_updater' $(if(Test-Path 'C:\FanControl48\Updater.exe.disabled'){'disabled OK'}else{'PRESENT - FC auto-update can rebreak watchdog'})
$fcs=(& 'C:\FanControl48\ipc_client.exe' sensors 2>$null | Select-String '(\d+)').Matches | %{ $_.Groups[1].Value } | Select -First 1
KV 'fc_ipc_sensors' $(if($fcs -and [int]$fcs -gt 50){"$fcs OK"}else{"FAIL (got: $fcs) - check ipc_client"})
$staleCsv=@{}
foreach($lg in @('sensors_csv|Sensors.csv|300|DevinFix-HWiNFO-AutoLog','netwatch_csv|net-watch.csv|4000|DevinFix-NetWatch','fc_watchdog_csv|C:\FanControl48\watchdog.csv|300|FanControlWatchdog')){ $nm,$lp,$mx,$tk=$lg -split '\|'; $lp=if($lp -match '^[A-Z]:'){$lp}else{"$D\$lp"}; $f2=Get-Item $lp -ea 0; KV "fresh_$nm" $(if($f2){ $ag=[math]::Max(0,[int]($now-$f2.LastWriteTime).TotalSeconds); if($ag -ge [int]$mx){ $staleCsv[$nm]=$tk; "${ag}s STALE - watcher dead?" }else{ "${ag}s OK" } }else{ $staleCsv[$nm]=$tk; 'MISSING' }) }
# persistence diff: any NEW task/service/startup/admin vs baseline = needs user confirmation (approve -> re-baseline)
$pb="$D\persistence-baseline.json"; $cur=[ordered]@{}
$cur.tasks=@(Get-ScheduledTask | ?{$_.TaskPath -notlike '\Microsoft*'} | %{ "$($_.TaskPath)$($_.TaskName)" } | Sort-Object)
$cur.services=@(Get-CimInstance Win32_Service | %{ $_.Name } | Sort-Object)
$cur.startup=@(foreach($k in 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run','HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce','HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run'){ (Get-ItemProperty $k -ea 0).psobject.Properties | ?{$_.Name -notmatch '^PS' } | %{ $_.Name } }; Get-ChildItem "$env:ProgramData\Microsoft\Windows\Start Menu\Programs\Startup","$env:APPDATA\Microsoft\Windows\Start Menu\Programs\Startup" -ea 0 | %{ $_.Name } | Sort-Object)
$cur.admins=@(Get-LocalGroupMember 'Administrators' -ea 0 | %{ $_.Name } | Sort-Object)
if(Test-Path $pb){
  $base=Get-Content $pb -Raw | ConvertFrom-Json; $diff=@()
  # churn normalization: trailing {GUID} + 10+ digit runs in task names (SoftLanding per-user tasks), and
  # _<hex> suffixes on per-user service clones (AarSvc_9b504 etc - tag changes every logon)
  $guidRx='-?\{[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\}$'
  $digRx='\d{10,}'; $usrSvcRx='_[0-9a-f]{4,8}$'
  # GoogleUpdater self-update churn: version embedded in task/svc/startup names (159.0.8140.0 -> 160.x) - keep stem
  $gupRx='(GoogleUpdater(?:TaskSystem|TaskUser|InternalService|Service))\d+(\.\d+)*'
  # SoftLanding per-user churn: WW_<creativeId>_<locale>-<trigger> and <n>-render tails rotate per campaign -> keep leaf stem only
  $slRx='^(\\SoftLanding\\[^\\]+\\[^-{]+)-.*$'
  foreach($cat in 'tasks','services','startup','admins'){
    $c=@($cur[$cat]); $b=@($base.$cat)
    if($cat -eq 'tasks'){ $c=@($c | %{ ($_ -replace $guidRx,'') -replace $digRx,'#' -replace $slRx,'$1' }); $b=@($b | %{ ($_ -replace $guidRx,'') -replace $digRx,'#' -replace $slRx,'$1' }) }
    if($cat -eq 'startup'){ $c=@($c | %{ $_ -replace $guidRx,'' }); $b=@($b | %{ $_ -replace $guidRx,'' }) }
    if($cat -eq 'services'){ $c=@($c | %{ $_ -replace $usrSvcRx,'' }); $b=@($b | %{ $_ -replace $usrSvcRx,'' }) }
    $c=@($c | %{ $_ -replace $gupRx,'$1' }); $b=@($b | %{ $_ -replace $gupRx,'$1' })
    $new=@($c | ?{ $_ -notin $b }); if($new){ $diff+=@($new | %{ "$cat`:$_" }) }
  }
  KV 'persist_diff' $(if($diff){ "NEW ITEMS: $($diff -join ' | ') - approve to re-baseline, else remove" }else{'OK'})
}else{ $cur | ConvertTo-Json -Depth 3 | Set-Content $pb; KV 'persist_diff' "baseline seeded t=$($cur.tasks.Count) s=$($cur.services.Count) st=$($cur.startup.Count) a=$($cur.admins.Count)" }
# NVMe deep health: media-error DELTAS (counters are cumulative - only growth is news), wear, power-on hours
try{ $pd=Get-PhysicalDisk | ?{$_.BusType -eq 'NVMe' -or $_.FriendlyName -match 'NVMe|SNV3S'} | Select -First 1
  $rc=$pd | Get-StorageReliabilityCounter -ea Stop
  $re=if($rc.ReadErrorsTotal -ne $null){[int64]$rc.ReadErrorsTotal}else{0}; $we=if($rc.WriteErrorsTotal -ne $null){[int64]$rc.WriteErrorsTotal}else{0}
  $nc="$D\nvme-counters.json"; $dRE=0; $dWE=0
  if(Test-Path $nc){ $lc=Get-Content $nc -Raw | ConvertFrom-Json; $dRE=[math]::Max(0,$re-[int64]$lc.re); $dWE=[math]::Max(0,$we-[int64]$lc.we) }
  @{re=$re;we=$we} | ConvertTo-Json | Set-Content $nc
  KV 'nvme_deep' "wear=$(if($rc.Wear -ne $null){$rc.Wear}else{'?'})% poh=$(if($rc.PowerOnHours -ne $null){$rc.PowerOnHours}else{'?'})h read_err=$re(+$dRE) write_err=$we(+$dWE) $(if($dRE+$dWE -gt 0){'CHECK - media errors grew'}else{'OK'})"
}catch{ KV 'nvme_deep' 'counters unavailable' }
$wuf=Cnt @{LogName='System';ProviderName='Microsoft-Windows-WindowsUpdateClient';Level=2,3;StartTime=$prev}
KV 'wu_update_errors' $(if($wuf){"$wuf in window"}else{'0'})

# ---------------- TELEMETRY (HWiNFO + FanControl) ----------------
Sec 'TELEMETRY'
$csv="$D\Sensors.csv"
$fi=Get-Item $csv
KV 'hwinfo_csv' $(if($fi){ "size_mb=$(R1 ($fi.Length/1MB)) last_write_age_s=$([math]::Max(0,[int]($now-$fi.LastWriteTime).TotalSeconds))" }else{'MISSING'})
KV 'hwinfo_archives' (@(Get-ChildItem "$D\SensorLogs" -Filter *.csv).Count)
$rows=New-Object System.Collections.Generic.List[object]
$col=@{}
if($fi){
  $want=[ordered]@{cpuT='CPU (Tctl/Tdie)';cpuP='CPU Package Power';cpuU='Total CPU Usage';clk='Core Clocks (avg)';ram='Physical Memory Load';gT='"GPU Temperature';gHot='GPU Hot Spot Temperature [';gMem='GPU Memory Junction Temperature';tbp='Total Board Power (TBP) [W]';gClk='"GPU Clock [MHz]';gU='"GPU Utilization';vram='GPU D3D Memory Dedicated';fps='Framerate Presented (avg)';dsp='Framerate Displayed (avg)';l1='Framerate Presented (1% low)';l01='Framerate Presented (0.1% low)';ft='Frame Time Presented (99%)'}
  $first=$true; $cut=$now.AddDays(-2); $cutOrd=$cut.Year*372+$cut.Month*31+$cut.Day
  $fs=New-Object IO.FileStream($csv,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::ReadWrite); $sr=New-Object IO.StreamReader($fs,[Text.Encoding]::Default)
  while(($line=$sr.ReadLine()) -ne $null){
    if($first){ $a=$line.Split(','); foreach($k in $want.Keys){ for($i=0;$i -lt $a.Count;$i++){ if($a[$i].Contains($want[$k])){ $col[$k]=$i; break } } }; $first=$false; continue }
    if($line -notmatch '^(\d{1,2})\.(\d{1,2})\.(\d{4})'){ continue }
    if(([int]$Matches[3]*372+[int]$Matches[2]*31+[int]$Matches[1]) -lt $cutOrd){ continue }
    $a=$line.Split(',')
    $dp=$a[0].Split('.'); $tp=$a[1].Split(':.')
    if($dp.Count -lt 3 -or $tp.Count -lt 3){ continue }
    try{ $t=New-Object DateTime ([int]$dp[2]),([int]$dp[1]),([int]$dp[0]),([int]$tp[0]),([int]$tp[1]),([int]$tp[2]) }catch{ continue }
    if($t -lt $now.AddDays(-2)){ continue }
    $o=@{T=$t}; foreach($k in $col.Keys){ $v=0.0; [void][double]::TryParse($a[$col[$k]],[Globalization.NumberStyles]::Float,[Globalization.CultureInfo]::InvariantCulture,[ref]$v); $o[$k]=$v }
    if($o.vram -gt 24576){ $o.vram=0 }
    $rows.Add($o)
  }
  $sr.Close()
}
function Stat($set,$k,$fmt='max'){ $v=@($set | %{ $_[$k] }); if(-not $v.Count){return 'n/a'}; $m=$v | Measure -Max -Average -Min; switch($fmt){'max'{R1 $m.Maximum}'avg'{R1 $m.Average}'min'{R1 $m.Minimum}} }
$w=@($rows | ?{ $_.T -gt $prev })
KV 'hwinfo_rows_in_window' $w.Count
$rh=@(Get-Content "$D\game-tracker.log" | ?{ $_ -match '^(\S+) RAMHIGH' -and ([datetime]$matches[1]) -gt $prev })
KV 'ram_high_events' $(if($rh){ ($rh | Select -Last 3) -join ' || ' }else{'0'})
if($w.Count){
  KV 'cpu_temp_c'      "avg $(Stat $w cpuT avg) / max $(Stat $w cpuT)"
  KV 'cpu_power_w'     "avg $(Stat $w cpuP avg) / max $(Stat $w cpuP)"
  KV 'cpu_clock_mhz'   "avg $(Stat $w clk avg) / max $(Stat $w clk)"
  KV 'gpu_temp_c'      "avg $(Stat $w gT avg) / max $(Stat $w gT)"
  KV 'gpu_hotspot_c'   "max $(Stat $w gHot)"
  KV 'gpu_memjunc_c'   "max $(Stat $w gMem)"
  KV 'gpu_board_power_w' "max $(Stat $w tbp)"
  KV 'ram_load_pct'    "max $(Stat $w ram)"
  $iv=[math]::Max(1,($w[-1].T-$w[0].T).TotalSeconds/[math]::Max(1,$w.Count-1)); $hot=@($w | ?{ $_.cpuT -ge 85 }); KV 'cpu_minutes_at_85C_plus' (R1 ($hot.Count * $iv / 60))
}
# FanControl watchdog.csv has time-only stamps; rebuild dates walking backwards
$fc=Import-Csv C:\FanControl48\watchdog.csv
$day=$now.Date; $last=[timespan]::MaxValue; $fcr=New-Object System.Collections.Generic.List[object]
for($i=$fc.Count-1;$i -ge 0;$i--){ $ts=[timespan]::Parse($fc[$i].time); if($ts -gt $last){ $day=$day.AddDays(-1) }; $last=$ts; $fcr.Add(@{T=$day+$ts;cpu=[double]$fc[$i].cpu;pump=[double]$fc[$i].fan7;pumpPct=[double]$fc[$i].ctrl7;fan=[double]$fc[$i].fan2}) }
$fw=@($fcr | ?{ $_.T -gt $prev })
if($fw.Count){ KV 'pump_rpm' "min $(Stat $fw pump min) / avg $(Stat $fw pump avg) / max $(Stat $fw pump)  (pct max $(Stat $fw pumpPct))"; KV 'case_fan_rpm' "avg $(Stat $fw fan avg) / max $(Stat $fw fan)" }

# ---------------- NETWORK ----------------
Sec 'NETWORK'
$na=$wa; if(-not $na){ $na=Get-NetAdapter | ?{$_.InterfaceDescription -match 'Wi-Fi|Wireless|MediaTek|AX210|BE200'} | Select -First 1 }
$wl=netsh wlan show interfaces
function NW($k){ (($wl | Select-String "^\s+$k\s+:") -replace '^.*?:\s*','' | Select -First 1) }
KV 'wifi' "$($na.Status) ssid=$(NW 'SSID') band=$(NW 'Band') rx=$(NW 'Receive rate \(Mbps\)')Mbps signal=$(NW 'Signal')"
KV 'wifi_disconnects' (Cnt @{LogName='Microsoft-Windows-WLAN-AutoConfig/Operational';Id=8003;StartTime=$prev})
KV 'wifi_profiles' ((netsh wlan show profiles | Select-String 'All User Profile' | %{ ($_ -split ':',2)[1].Trim() }) -join ', ')
$nw="$D\net-watch.csv"
if(Test-Path $nw){ $nwa=@(Import-Csv $nw | ?{ $ok=$false; try{ $ok=([datetime]$_.Time -ge $prev) }catch{}; $ok -and ($_.Note -match 'DOWN') }); $nwo=@($nwa | %{ "$($_.Time) $($_.Note)" }); KV 'net_outages' $(if($nwo){($nwo|Select -Last 8) -join ' || '}else{'0'}); KV 'net_outage_kinds' $(if($nwa){ ($nwa | Group-Object { [regex]::Match($_.Note,'[A-Z]+-DOWN').Value } | ?{$_.Name} | %{ "$($_.Name)x$($_.Count)" }) -join ', ' }else{'0'}); KV 'net_watch_last' "$(@(Import-Csv $nw | Select -Last 1)[0].Time) $(@(Import-Csv $nw | Select -Last 1)[0].Note)".Trim() }else{ KV 'net_outages' 'no net-watch.csv' }
# Legacy chain detection (12-04): D-Link M15 (<AP-IP>) -> Victus ICS (<BRIDGE-IP>) only exists when this
# PC sits on the <LAN>.x segment. "<SSID>" is now also served directly by a Comcast gateway (10.0.0.x).
# 12-07: Victus is alive on the new segment at <BRIDGE-IP> as the living-room Parsec client (ICS role retired) -
# probe it there whenever reachable; bridge-era probes (connlog/ics) still only make sense on the legacy LAN.
# 12-12: Victus laptop fully retired by user - no pings, no WinRM, no backup target. Flip $victusRetired to $false to restore.
$victusRetired=$true
$legacyAP=[bool](-not $victusRetired -and (Test-Connection <AP-IP> -Count 1 -Quiet -ea 0))
$victusIP=if($victusRetired){$null}elseif($legacyAP){'<BRIDGE-IP>'}elseif(Test-Connection <BRIDGE-IP> -Count 1 -Quiet -ea 0){'<BRIDGE-IP>'}else{$null}
$vcsv="$D\victus-connlog.csv"
if($legacyAP){
KV 'victus_ping_ms' "$(if(($vp=Test-Connection <BRIDGE-IP> -Count 1 -ea 0 | Select -First 1)){$vp.ResponseTime}else{'unreachable'})"
# Victus bridge connlog (via read-only share)
$vshare='\\<BRIDGE-IP>\BridgeWatchdog'
if(!(Test-Path "$vshare\connlog.csv")){ net use $vshare /user:devwatch '<SHARE-PASSWORD>' >$null 2>&1 }
try{ Copy-Item "$vshare\connlog.csv" $vcsv -Force -ea Stop; KV 'victus_connlog' 'ok' }catch{ KV 'victus_connlog' "pull failed: $($_.Exception.Message)" }
# Victus WinRM remote-access check: live Invoke-Command (tests the admin path, not just the share)
# NB: username must be host-qualified (IP\devadmin) -> forces NTLM; bare 'devadmin' hits Kerberos and fails as SYSTEM
try{
  $vcred=New-Object Management.Automation.PSCredential('<BRIDGE-IP>\devadmin',(ConvertTo-SecureString '<WINRM-PASSWORD>' -AsPlainText -Force))
  $vso=New-PSSessionOption -OpenTimeout 8000 -OperationTimeout 20000
  $vr=Invoke-Command -ComputerName <BRIDGE-IP> -Credential $vcred -Authentication Negotiate -SessionOption $vso -ScriptBlock {
    $vOS=Get-CimInstance Win32_OperatingSystem
    $w3=@(Get-WinEvent -FilterHashtable @{LogName='Microsoft-Windows-WLAN-AutoConfig/Operational';Id=8003;StartTime=(Get-Date).AddHours(-24)} -ea 0).Count
    $ics=(Get-Service SharedAccess -ea 0).Status
    "$env:COMPUTERNAME up=$([int]((Get-Date)-$vOS.LastBootUpTime).TotalHours)h wlan_drops_24h=$w3 ics=$ics"
  } -ea Stop
  KV 'victus_remote' "OK: $vr"
}catch{ KV 'victus_remote' "FAIL - Invoke-Command: $($_.Exception.Message -replace '\s+',' ')" }
}elseif($victusIP){
# New segment (Comcast 10.0.0.x): Victus = Parsec client. Ping + WinRM health (same devadmin creds, host-qualified NTLM).
KV 'victus_ping_ms' "$(if(($vp=Test-Connection $victusIP -Count 1 -ea 0 | Select -First 1)){$vp.ResponseTime}else{'WARN unreachable'})"
try{
  $vcred=New-Object Management.Automation.PSCredential("$victusIP\devadmin",(ConvertTo-SecureString '<WINRM-PASSWORD>' -AsPlainText -Force))
  $vso=New-PSSessionOption -OpenTimeout 8000 -OperationTimeout 20000
  $vr=Invoke-Command -ComputerName $victusIP -Credential $vcred -Authentication Negotiate -SessionOption $vso -ScriptBlock {
    $vOS=Get-CimInstance Win32_OperatingSystem
    $w3=@(Get-WinEvent -FilterHashtable @{LogName='Microsoft-Windows-WLAN-AutoConfig/Operational';Id=8003;StartTime=(Get-Date).AddHours(-24)} -ea 0).Count
    $pd=[bool](Get-Process parsecd -ea 0)
    "$env:COMPUTERNAME up=$([int]((Get-Date)-$vOS.LastBootUpTime).TotalHours)h wlan_drops_24h=$w3 parsec_daemon=$(if($pd){'on'}else{'OFF'})"
  } -ea Stop
  KV 'victus_remote' "OK: $vr"
}catch{ KV 'victus_remote' "WARN Invoke-Command: $($_.Exception.Message -replace '\s+',' ')" }
}else{ KV 'victus_ping_ms' $(if($victusRetired){'n/a (Victus retired 12-12)'}else{'WARN unreachable (not on <BRIDGE-IP> or <BRIDGE-IP>)'}) }

# ---------------- AP SYSLOG ----------------
# 12-06 cleanup: syslog_* display rows removed (listener task retired) - parsing below still feeds SELF-HEAL
$apByMac=@{}; $apByIp=@{}; $apOnline=@(); $apUptH=-1; $cx=''; $ur=''
if($legacyAP){
try{
  $apAll=(& "$D\ap-api.ps1" -Password '<AP-PASSWORD>' -Calls 'GetClientInfov2','GetInternetConnUpTime' | Out-String)
  $parts=$apAll -split '===CALL:(\w+)==='
  for($i=1;$i -lt $parts.Count;$i+=2){ if($parts[$i] -eq 'GetClientInfov2'){ $cx=$parts[$i+1] } elseif($parts[$i] -eq 'GetInternetConnUpTime'){ $ur=$parts[$i+1] } }
  $cx=[string]$cx; $ur=[string]$ur
  foreach($mm in [regex]::Matches($cx,'<ClientInfov2>.*?</ClientInfov2>','Singleline')){
    $x=$mm.Value
    $cm=[regex]::Match($x,'<MacAddress>([^<]+)').Groups[1].Value.ToLower()
    $ci=[regex]::Match($x,'<IPv4Address>([^<]+)').Groups[1].Value
    $cn=[regex]::Match($x,'<DeviceName>([^<]*)').Groups[1].Value; if(-not $cn){ $cn=$cm }
    $ct=[regex]::Match($x,'<Type>([^<]*)').Groups[1].Value
    $rs=[regex]::Match($x,'<rssi>(-?\d+)').Groups[1].Value
    if($cm){ $apByMac[$cm]=$cn }; if($ci){ $apByIp[$ci]=$cn }
    if($ct -match 'WiFi|LAN'){ $apOnline+="$cn($($ct -replace 'WiFi_','' -replace 'LAN','eth'),rssi=$rs)" }
  }
  KV 'ap_clients_online' $(if($apOnline){($apOnline -join ', ')}else{'none listed'})
}catch{ KV 'ap_clients_online' "query failed: $($_.Exception.Message -replace '\s+',' ')" }
}
function NameIt($line){
  $l=[string]$line
  foreach($mm in [regex]::Matches($l,'(?i)([0-9a-f]{2}:){5}[0-9a-f]{2}')){ $k=$mm.Value.ToLower(); if($apByMac.ContainsKey($k)){ $l=$l -replace [regex]::Escape($mm.Value), "$($mm.Value)=$($apByMac[$k])" } }
  foreach($im in [regex]::Matches($l,'192\.168\.0\.\d{1,3}')){ if($apByIp.ContainsKey($im.Value)){ $l=$l -replace [regex]::Escape($im.Value), "$($im.Value)=$($apByIp[$im.Value])" } }
  $l
}
$smsgs=@()
foreach($f in @(Get-ChildItem "$D\Syslog\syslog-*.log" -ea 0 | ?{ $_.LastWriteTime -ge $prev.AddDays(-1) })){
  foreach($l in (Get-Content $f)){ if($l -match '^(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2})' -and [datetime]$matches[1] -ge $prev){ $smsgs+=$l } }
}
$apMsgs=@($smsgs | ?{ $_ -notmatch '  LOCAL  ' })
# AP WAN uptime (already fetched in the batched DHMAPI session above) - wedge ~11-12h; reboots at 09:00+21:00 should cap it
$us=[regex]::Match($ur,'<UpTime>(\d+)').Groups[1].Value
if($us){ $uts=[timespan]::FromSeconds([int]$us); $apUptH=$uts.TotalHours; KV 'ap_uptime' ("{0}h {1}m ({2}s){3}" -f [int]$uts.TotalHours,$uts.Minutes,$us,$(if($uts.TotalHours -gt 13){'  PAST REBOOT WINDOW - wedge zone'})) }
else{ KV 'ap_uptime' "no uptime in response" }

# ---------------- LAST GAME ----------------
Sec 'LAST GAME'
$g=$null
$gc="$D\games.csv"
if(Test-Path $gc){ $g=Import-Csv $gc | Select -Last 1 }
$open=$null
if(Test-Path "$D\game-tracker.log"){ $tl=Get-Content "$D\game-tracker.log" | ?{ $_ -match 'session (start|end)' } | Select -Last 1; if($tl -match '^(\S+) session start (\S+) \[(.*)\](?: launched=(\S+))?'){ $open=@{Start=[datetime]$(if($matches[4]){$matches[4]}else{$matches[1]});Exe=$matches[2];Name=$matches[3]} } }
if($open){
  # a reboot or tracker kill leaves the "start" row open with no "end" - verify the process is really alive
  $pn=$open.Exe -replace '\.exe$',''
  if(@(Get-Process -Name $pn -ea 0 | ?{ try{ $_.StartTime -ge $open.Start.AddMinutes(-3) }catch{ $false } }).Count){ $open.Alive=$true }
  else{
    $open.Alive=$false
    $ls=Import-Csv "$D\game-samples.csv" -ea 0 | ?{ $_.Exe -eq $open.Exe -and [datetime]$_.Time -ge $open.Start } | Select -Last 1
    $open.End= if($ls){[datetime]$ls.Time}elseif($open.Start -lt $os.LastBootUpTime){$os.LastBootUpTime}else{$now}
  }
}
if($open -and $open.Alive -and (-not $g -or $open.Start -gt [datetime]$g.Start)){ $gs=$open.Start; $ge=$now; $gname="$($open.Name) ($($open.Exe)) - STILL RUNNING"; $src='tracker' }
elseif($open -and -not $open.Alive -and (-not $g -or $open.Start -gt [datetime]$g.Start)){ $gs=$open.Start; $ge=$open.End; $gname="$($open.Name) ($($open.Exe)) - ended, no clean exit recorded"; $src='tracker' }
elseif($g){ $gs=[datetime]$g.Start; $ge=[datetime]$g.End; $gname="$($g.Name) ($($g.Exe))"; $src='tracker' }
else{
  # fallback: last stretch of >=5 min with dGPU >= 50% in HWiNFO data
  $busy=@($rows | ?{ $_.gU -ge 50 }); $sess=@(); $cs=$null; $pe=$null
  foreach($r in $busy){ if($cs -and ($r.T-$pe).TotalMinutes -le 2){ $pe=$r.T } else { if($cs){$sess+=,@($cs,$pe)}; $cs=$r.T; $pe=$r.T } }
  if($cs){ $sess+=,@($cs,$pe) }
  $l=$sess | ?{ ($_[1]-$_[0]).TotalMinutes -ge 5 } | Select -Last 1
  if($l){ $gs=$l[0]; $ge=$l[1]; $gname='unknown game (GPU-load detected; tracker had no record)'; $src='hwinfo' }
}
if($gs -and $ge -gt $prev){
  KV 'game' $gname
  KV 'session' "$($gs.ToString('yyyy-MM-dd HH:mm')) -> $($ge.ToString('HH:mm'))  ($(R1 ($ge-$gs).TotalMinutes) min)  source=$src"
  $gr=@($rows | ?{ $_.T -ge $gs -and $_.T -le $ge })
  $fgT=@(); $sf="$D\game-samples.csv"
  if(Test-Path $sf){ $gx=($gname -split '\(')[-1] -replace '\).*',''; $fgT=@(Import-Csv $sf | ?{ $_.Exe -eq $gx -and $_.Foreground -eq '1' } | %{ [datetime]$_.Time } | ?{ $_ -ge $gs -and $_ -le $ge } | Sort) }
  if($fgT.Count){
    $fgRows=New-Object System.Collections.Generic.List[object]; $j=0
    foreach($r in $gr){ while($j -lt $fgT.Count-1 -and $fgT[$j+1] -le $r.T){ $j++ }; if($fgT[$j] -le $r.T -and ($r.T-$fgT[$j]).TotalSeconds -le 20){ $fgRows.Add($r) } }
    $gp=@($fgRows | ?{ $_.fps -gt 0 })
    $fgMin=R1 ($fgT.Count*15/60); $cov=if($fgT[0] -gt $gs.AddMinutes(2)){" (no foreground data before $($fgT[0].ToString('HH:mm')))"}else{''}
    KV 'fps_scope' "game in foreground only: $fgMin min$cov"
  } else {
    $gp=@($gr | ?{ $_.fps -gt 0 -and $_.gU -ge 20 })
    KV 'fps_scope' 'all samples (no foreground data - includes alt-tab/desktop time)'
  }
  KV 'samples' "$($gr.Count) (with fps: $($gp.Count))"
  if($gp.Count){
    $f=@($gp | %{$_.fps} | Sort); $p5=$f[[int][math]::Floor($f.Count*0.05)]
    KV 'fps_avg'          (Stat $gp fps avg)
    KV 'fps_displayed_avg' (Stat $gp dsp avg)
    KV 'fps_1pct_low'     (Stat $gp l1 avg)
    KV 'fps_0.1pct_low'   (Stat $gp l01 avg)
    KV 'fps_worst_5pct_window' (R1 $p5)
    KV 'frametime_99pct_ms' (Stat $gp ft avg)
    $st=@($gp | ?{ $_.fps -gt 0 -and $_.l1 -lt 0.5*$_.fps }); KV 'stutter_share_pct' (R1 (100*$st.Count/$gp.Count))
  }
  if($gr.Count){
    KV 'gpu_util_pct'   "avg $(Stat $gr gU avg)"
    KV 'gpu_clock_mhz'  "avg $(Stat $gr gClk avg) / max $(Stat $gr gClk)"
    KV 'gpu_power_w'    "avg $(Stat $gr tbp avg) / max $(Stat $gr tbp)"
    KV 'gpu_temp_c'     "avg $(Stat $gr gT avg) / max $(Stat $gr gT)  hotspot max $(Stat $gr gHot)  memjunc max $(Stat $gr gMem)"
    KV 'vram_mb'        "max $(Stat $gr vram)"
    KV 'cpu_temp_c'     "avg $(Stat $gr cpuT avg) / max $(Stat $gr cpuT)"
    KV 'cpu_usage_pct'  "avg $(Stat $gr cpuU avg) / max $(Stat $gr cpuU)"
    KV 'cpu_power_w'    "avg $(Stat $gr cpuP avg)"
    KV 'ram_load_pct'   "max $(Stat $gr ram)"
  }
  $gf=@($fcr | ?{ $_.T -ge $gs -and $_.T -le $ge }); if($gf.Count){ KV 'pump_rpm' "avg $(Stat $gf pump avg) / max $(Stat $gf pump)" }
  $gcr=@(Get-WinEvent -FilterHashtable @{LogName='Application';Id=1000,1002;StartTime=$gs;EndTime=$ge.AddMinutes(2)} | %{ "$($_.Id):$($_.Properties[0].Value)" })
  $gtdr=@(Get-WinEvent -FilterHashtable @{LogName='System';Id=4101;StartTime=$gs;EndTime=$ge})
  $gpath=$null; if($g -and $g.Path){ $gpath=$g.Path } elseif($open){ $gpath=(Get-Process -Name ($open.Exe -replace '\.exe$','') -ea 0 | Select -First 1).Path }
  if($gpath){
    $roots=@((Split-Path $gpath),(Split-Path (Split-Path $gpath))) | Select -Unique
    $cr=@(foreach($r in $roots){ Get-ChildItem $r -Recurse -Depth 3 -File -Include 'crash*.txt','*.dmp','*.mdmp','*crash*.log' -ea 0 | ?{ $_.LastWriteTime -ge $prev } })
    $cr=$cr | Sort FullName -Unique | Sort LastWriteTime
    KV 'game_crash_reports' $(if($cr){ ($cr | %{ $why=(Select-String $_.FullName -Pattern '^reason:' -ea 0 | Select -First 1).Line; "$($_.LastWriteTime.ToString('MM-dd HH:mm')) $($_.Name) $why" }) -join ' || ' }else{'0'})
  }
  KV 'crashes_during_session' "$(if($gcr){$gcr -join ', '}else{'0'})  gpu_resets=$($gtdr.Count)"
  if($rows.Count -and $gs -lt $rows[0].T){ KV 'note' 'session started before current HWiNFO log; older part is in SensorLogs archive' }
}elseif($gs){ KV 'game' "none in window (last played: $gname, ended $($ge.ToString('MM-dd HH:mm')))" }
else{ KV 'game' 'none recorded' }

# ---------------- UPDATES ----------------
Sec 'UPDATES (feed watcher)'
$fl="$D\FeedWatch\feedwatch.log"
KV 'feedwatch_last_run' ((Get-Content $fl | ?{$_ -match 'run ok'} | Select -Last 1))
KV 'feedwatch_errors_window' (@(Get-Content $fl | ?{ $_ -match '^(\S+ \S+) .*fail' -and ([datetime]$matches[1]) -gt $prev }).Count)
$hf="$D\FeedWatch\found.csv"
$hits=if(Test-Path $hf){ @(Import-Csv $hf | ?{ [datetime]$_.Found -gt $prev }) }else{ @() }
KV 'new_updates' ($(if($hits.Count){ ($hits | %{ "$($_.Title) <$($_.Url)>" }) -join ' || ' }else{'none'}))
$wu=Get-HotFix | Sort InstalledOn -Desc | Select -First 1
KV 'last_windows_update' "$($wu.HotFixID) $($wu.InstalledOn)"

# ---------------- SELF-HEAL (safe auto-remediation; only when elevated) ----------------
Sec 'SELF-HEAL'
$acts=New-Object System.Collections.Generic.List[string]
if($elev){
  # A) AP 5GHz wedge -> reboot AP. Signature: syslog 'disconnected while associating' bursts, or >=4 LINK-DOWN blips with uptime past the reboot window
  $wedge=@($apMsgs | ?{ $_ -match '(?i)disconnected while associating' }).Count
  $linkDowns=@($nwa | ?{ $_.Note -match 'LINK-DOWN' }).Count
  if(($wedge -ge 3 -and $apUptH -ge 11) -or ($linkDowns -ge 4 -and $apUptH -ge 12)){
    $rr=(& "$D\ap-reboot.ps1" 2>&1 | Out-String).Trim()
    $acts.Add("AP reboot fired (wedge_sig=$wedge linkdowns=$linkDowns uptime_h=$([math]::Round($apUptH,1))): $rr")
  }
  # B) dead watchers -> kick their self-healing tasks (all are mutex-guarded; safe to trigger)
  foreach($k in $staleCsv.Keys){
    Start-ScheduledTask -TaskName $staleCsv[$k] -ea 0
    $acts.Add("restarted task $($staleCsv[$k]) (stale: $k)")
  }
  # B2) missing \HWiNFO logon launcher -> recreate (Get-ScheduledTask hides some tasks; schtasks is authoritative)
  schtasks /query /tn 'HWiNFO' > $null 2>&1
  if($LASTEXITCODE -ne 0){
    try{
      $hp=New-ScheduledTaskPrincipal -UserId "$env:COMPUTERNAME\YOUR-USERNAME" -LogonType Interactive -RunLevel Highest
      $ha=New-ScheduledTaskAction -Execute 'wscript.exe' -Argument '"C:\ProgramData\DevinFix\run_hidden.vbs" "C:\ProgramData\DevinFix\hwinfo-launch.ps1"'
      $ht=New-ScheduledTaskTrigger -AtLogOn
      $hs=New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([timespan]::Zero) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -Hidden
      Register-ScheduledTask -TaskName 'HWiNFO' -Action $ha -Trigger $ht -Principal $hp -Settings $hs -Force -Description 'Elevated HWiNFO64 launcher at logon' -ea Stop | Out-Null
      $acts.Add('recreated missing \HWiNFO task (elevated logon launcher -> hwinfo-launch.ps1)')
    }catch{ $acts.Add("HWiNFO task recreate failed: $($_.Exception.Message)") }
  }
  # C) Parsec down >2 checks -> its own watchdog owns this; just note it
  # C2) DISK JANITOR - purge only TRULY extraneous downloads from the repack staging dir.
  #     Rules: same-game duplicate dirs -> keep the most complete; orphan fg-*.bin fragments (no setup.exe, no other payload) -> delete;
  #     repack dir whose normalized name EXACTLY matches an installed C:\Games\<dir> -> delete. Never touches never-installed games.
  $base="$env:SystemDrive\Games\extracted from jd"
  if(Test-Path $base){
    $byGame=@{}
    foreach($gd in @(Get-ChildItem $base -Directory -ea 0)){
      $k=($gd.Name -replace '--_fitgirl-repacks\.site.*','' -replace '_--_.*','' -replace '[^a-zA-Z0-9]','').ToLower()
      if($k){ if(-not $byGame[$k]){$byGame[$k]=@()}; $byGame[$k]+=$gd }
    }
    foreach($k in $byGame.Keys){
      $g=@($byGame[$k]); if($g.Count -lt 2){ continue }
      $scored=$g | Select @{n='D';e={$_}},@{n='Sz';e={(Get-ChildItem $_.FullName -Recurse -File -ea 0|Measure Length -Sum).Sum}},@{n='Setup';e={[bool](Get-ChildItem $_.FullName -Filter 'setup*.exe' -ea 0)}}
      $keep=$scored | Sort @{e='Setup';Descending=$true},@{e='Sz';Descending=$true} | Select -First 1
      foreach($s in $scored){ if($s.D.FullName -ne $keep.D.FullName){ $gb=[math]::Round($s.Sz/1GB,1); Remove-Item $s.D.FullName -Recurse -Force -ea 0; if(-not(Test-Path $s.D.FullName)){ $acts.Add("duplicate download purged: $($s.D.Name) (${gb}GB; kept $($keep.D.Name))") } } }
    }
    $installed=@{}
    Get-ChildItem "$env:SystemDrive\Games" -Directory -ea 0 | ?{$_.FullName -ne $base} | %{ $n=($_.Name -replace '[^a-zA-Z0-9]','').ToLower(); if(Get-ChildItem $_.FullName -Filter '*.exe' -Recurse -Depth 2 -ea 0 | Select -First 1){ $installed[$n]=$_.Name } }
    foreach($gd in @(Get-ChildItem $base -Directory -ea 0)){
      $k=($gd.Name -replace '--_fitgirl-repacks\.site.*','' -replace '_--_.*','' -replace '[^a-zA-Z0-9]','').ToLower()
      $bins=@(Get-ChildItem $gd.FullName -File -ea 0 | ?{$_.Name -match '^fg-.*\.bin$'})
      $hasSetup=[bool](Get-ChildItem $gd.FullName -Filter 'setup*.exe' -ea 0)
      if($installed.ContainsKey($k) -and ($bins -or $hasSetup)){
        $gb=[math]::Round((Get-ChildItem $gd.FullName -Recurse -File -ea 0|Measure Length -Sum).Sum/1GB,1); Remove-Item $gd.FullName -Recurse -Force -ea 0
        if(-not(Test-Path $gd.FullName)){ $acts.Add("installer purged (game installed as '$($installed[$k])'): $($gd.Name) ${gb}GB") }
      }elseif($bins -and -not $hasSetup){
        $payload=@(Get-ChildItem $gd.FullName -File -ea 0 | ?{$_.Name -notmatch '^(fg-.*\.bin|.*\.md5|QuickSFV.*|Verify BIN.*|setup.*\.exe)$' -and $_.Length -gt 500MB})
        if(-not $payload){ $gb=[math]::Round(($bins|Measure Length -Sum).Sum/1GB,1); Remove-Item $gd.FullName -Recurse -Force -ea 0; if(-not(Test-Path $gd.FullName)){ $acts.Add("orphan installer fragment purged: $($gd.Name) ${gb}GB") } }
      }
    }
  }
  # E) weekly DevinFix backup -> Victus C:\DevinBackups via WinRM (devwatch share is read-only; devadmin works - NTLM host-qualified)
  # stage via robocopy first: Sensors.csv etc are write-locked by HWiNFO and break Compress-Archive
  # 12-07: target follows $victusIP (<BRIDGE-IP> on legacy LAN, <BRIDGE-IP> on the Comcast segment)
  $bkM="$D\last-backup.txt"
  if($victusIP -and (-not(Test-Path $bkM) -or (Get-Content $bkM -ea 0) -lt $now.AddDays(-7).ToString('yyyy-MM-dd'))){
    try{
      $zip="$env:TEMP\devinfix-backup.zip"; Remove-Item $zip -Force -ea 0
      Add-Type -AssemblyName System.IO.Compression.FileSystem
      $za=[IO.Compression.ZipFile]::Open($zip,'Create')
      $n=0
      foreach($fp in [IO.Directory]::EnumerateFiles($D,'*',[IO.SearchOption]::AllDirectories)){
        if($fp -match '\\SensorLogs\\' -or $fp -match '\.(exe|zip)$'){ continue }
        $rel=$fp.Substring($D.Length+1)
        try{ $fs=[IO.File]::Open($fp,'Open','Read','ReadWrite'); $en=$za.CreateEntry($rel); $es=$en.Open(); $fs.CopyTo($es); $es.Close(); $fs.Close(); $n++ }catch{}
      }
      $za.Dispose()
      $zsz=[math]::Round((Get-Item $zip).Length/1KB)
      if($n -lt 10){ throw "zip only got $n entries" }
      $sess=New-PSSession -ComputerName $victusIP -Credential (New-Object PSCredential("$victusIP\devadmin",(ConvertTo-SecureString '<WINRM-PASSWORD>' -AsPlainText -Force))) -ea Stop
      Invoke-Command $sess { New-Item 'C:\DevinBackups' -ItemType Directory -Force | Out-Null }
      Copy-Item $zip "C:\DevinBackups\devinfix-$($now.ToString('yyyyMMdd')).zip" -ToSession $sess -Force -ea Stop
      Invoke-Command $sess { Get-ChildItem 'C:\DevinBackups' -Filter 'devinfix-*.zip' | Sort-Object Name -Descending | Select-Object -Skip 4 | Remove-Item -Force }
      Remove-PSSession $sess; Remove-Item $zip -Force
      $now.ToString('yyyy-MM-dd') | Set-Content $bkM
      $acts.Add("backup: DevinFix -> victus C:\DevinBackups (${zsz}KB, $n files)")
      KV 'backup_last' "$($now.ToString('MM-dd')) ok"
    }catch{ KV 'backup_last' "backup_error: $($_.Exception.Message)" }
  }
  # F) weekly rollup: digest -> weekly-<ISOweek>.html in rundown\weekly
  $wr="$RD\weekly"; $wrF="$wr\weekly-$wk.html"
  if($now.DayOfWeek -eq 'Sunday' -and -not(Test-Path $wrF)){
    New-Item $wr -ItemType Directory -Force | Out-Null
    $wkLines=@(Get-Content "$RD\digest.log" -ea 0 | ?{ try{ [datetime]::ParseExact(($_ -split ' \| ')[0],'MM-dd HH:mm',$null) -gt $now.AddDays(-7) }catch{ $false } })
    if($wkLines.Count){
      $perDay=$wkLines | %{ $p=$_ -split ' \| '; @{d=($p[0] -split ' ')[0];att=$p[1] -match 'ATTENTION';bg=[int][regex]::Match($p[2],'bad_guards=(\d+)').Groups[1].Value;bl=[int][regex]::Match($p[2],'net_blips=(\d+)').Groups[1].Value;cpu=[double][regex]::Match($p[2],'cpu_max=([\d.]+)').Groups[1].Value;gpu=[double][regex]::Match($p[2],'gpu_max=([\d.]+)').Groups[1].Value;ac=[int][regex]::Match($p[3],'actions=(\d+)').Groups[1].Value} } | Group-Object d | %{ @{d=$_.Name;runs=$_.Count;att=@($_.Group|?{$_.att}).Count;bg=($_.Group|Measure bg -Max).Maximum;bl=($_.Group|Measure bl -Sum).Sum;cpu=($_.Group|Measure cpu -Max).Maximum;gpu=($_.Group|Measure gpu -Max).Maximum;ac=($_.Group|Measure ac -Sum).Sum} }
      $tr=@($perDay | %{ $cls2=if($_.att){'r'}elseif($_.bg -or $_.bl -or $_.ac){'y'}else{'g'}; "<tr class='$cls2'><td>$($_.d)</td><td>$($_.runs)</td><td>$($_.att)</td><td>$($_.bg)</td><td>$($_.bl)</td><td>$($_.cpu)</td><td>$($_.gpu)</td><td>$($_.ac)</td></tr>" })
      @"
<!doctype html><meta charset="utf-8"><title>Weekly rollup $wk</title>
<style>body{background:#0d1117;color:#c9d1d9;font:13px/1.45 Consolas,monospace;padding:16px 20px;max-width:900px;margin:auto}table{border-collapse:collapse;width:100%}td,th{padding:4px 10px;border-bottom:1px solid #21262d;text-align:right}td:first-child,th:first-child{text-align:left}tr.g{background:rgba(63,185,80,.08)}tr.y{background:rgba(210,153,34,.15)}tr.r{background:rgba(248,81,73,.22)}th{color:#58a6ff}</style>
<h3>Weekly rollup - $wk</h3><table><tr><th>day</th><th>runs</th><th>attention</th><th>bad_guards max</th><th>net_blips</th><th>cpu_max</th><th>gpu_max</th><th>self-heal acts</th></tr>
$($tr -join "`n")
</table>
"@ | Set-Content $wrF -Encoding UTF8
      $acts.Add("weekly rollup -> $wrF")
    }
  }
  # G) headless-agent spawner: user-context elevated task watching for INVESTIGATE-*.md (fires devin.exe -p on RED)
  if(-not(Get-ScheduledTask 'DevinFix-AgentSpawn' -ea 0)){
    try{
      $aa=New-ScheduledTaskAction -Execute 'wscript.exe' -Argument '"C:\ProgramData\DevinFix\run_hidden.vbs" "C:\ProgramData\DevinFix\agent-spawn-watch.ps1"'
      $at=New-ScheduledTaskTrigger -Once -At $now -RepetitionInterval (New-TimeSpan -Minutes 5) -RepetitionDuration (New-TimeSpan -Days 3650)
      $pr=New-ScheduledTaskPrincipal -UserId 'YOUR-USERNAME' -LogonType Interactive -RunLevel Highest
      Register-ScheduledTask -TaskName 'DevinFix-AgentSpawn' -Action $aa -Trigger $at -Principal $pr -Force | Out-Null
      $acts.Add('registered DevinFix-AgentSpawn task (auto-agent on RED)')
    }catch{ }
  }
  # D) daily self-run: task can't modify itself while running - detached helper waits for exit then adds the trigger
  $t2=Get-ScheduledTask DevinFix-Rundown -ea 0
  if($t2 -and -not @($t2.Triggers | ?{$_.Enabled}).Count){
    Start-Process powershell -WindowStyle Hidden -ArgumentList '-NoProfile','-EP','Bypass','-File',"$D\ensure-rundown-trigger.ps1"
    $acts.Add('launched ensure-rundown-trigger.ps1 (daily 13:00 self-run)')
  }
}else{ $acts.Add('skipped - not elevated') }
KV 'actions' $(if($acts.Count){$acts -join ' || '}else{'none needed'})

# ---------------- TIMING (per-section durations + rolling baseline) ----------------
Sec 'TIMING'
foreach($k in $timings.Keys){ KV "sec[$k]" "$($timings[$k])s" }
$histF="$RD\timing-history.json"; $hist=[ordered]@{}
if(Test-Path $histF){ try{ (Get-Content $histF -Raw | ConvertFrom-Json).psobject.Properties | %{ $hist[$_.Name]=@($_.Value) } }catch{} }
$slow=@()
foreach($k in $timings.Keys){ $hist[$k]=@(@($hist[$k]) + $timings[$k] | Select -Last 10); $srt=@($hist[$k] | Sort-Object); $med=$srt[[int]($srt.Count/2)]; if($timings[$k] -gt [math]::Max(60,$med*4)){ $slow+="$k=$($timings[$k])s (median ${med}s)" } }
KV 'slow_sections' $(if($slow){$slow -join ', '}else{'0'})
$hist | ConvertTo-Json | Set-Content $histF -Encoding UTF8

# ---------------- save ----------------
$txt=$out -join "`r`n"
$stamp=$now.ToString('yyyyMMdd-HHmm')
$wk="{0}-W{1:d2}" -f $now.Year,([Globalization.CultureInfo]::InvariantCulture.Calendar.GetWeekOfYear($now,'FirstFourDayWeek','Monday'))
$wkdir="$RD\$wk"; New-Item $wkdir -ItemType Directory -Force | Out-Null
$txt | Set-Content "$RD\latest.txt" -Encoding UTF8
$txt | Set-Content "$wkdir\rundown-$stamp.txt" -Encoding UTF8
@{ lastRun=$now.ToString('s') } | ConvertTo-Json | Set-Content $stateF -Encoding UTF8
# rolling one-line digest - first thing a future session reads for trend context
$badGuards=@($out | ?{ $_ -match 'REGRESSION|FAIL|STALE|PAST REBOOT|NOT RUNNING|MISSING|NEW ITEMS' }).Count
$blips=if($nwa){$nwa.Count}else{0}
$dig="{0} | {1} | bad_guards={2} net_blips={3} cpu_max={4} gpu_max={5} ap_up={6}h | actions={7}" -f $now.ToString('MM-dd HH:mm'),$(if($badGuards){'ATTENTION'}else{'ok'}),$badGuards,$blips,(Stat $w cpuT),$(Stat $w gT),[math]::Round($apUptH,1),$acts.Count
$dig | Add-Content "$RD\digest.log"
(Get-Content "$RD\digest.log" | Select -Last 200) | Set-Content "$RD\digest.log"

# ---------------- colored HTML report (latest.html + dated copy) ----------------
# table format: whole row highlighted. green=normal, yellow=watch, red=needs user, purple=auto-fixed
$rows=New-Object System.Collections.Generic.List[string]
$hasP=$false; $hasR=$false; $hasY=$false; $badKeys=@{}
foreach($l in $out){
  if($l -match '^RUNDOWN DATA'){ $rows.Add("<tr class='meta'><td colspan='2'>$(($l -replace '&','&amp;' -replace '<','&lt;' -replace '>','&gt;'))</td></tr>"); continue }
  if($l -match '^## (.*)'){ $rows.Add("<tr class='sec'><td colspan='2'>$($Matches[1])</td></tr>"); continue }
  if(-not $l.Trim()){ continue }
  $cls='g'; $v=($l -split ':',2)[1]
  if($l -match 'REGRESSION|FAIL|STALE|MISSING|PAST REBOOT|NOT RUNNING|NEW ITEMS'){ $cls='r'; $hasR=$true }
  elseif($l -match '^actions:' -and $l -notmatch 'none needed|skipped'){ $cls='p'; $hasP=$true }
  elseif($v -match '^\s*(0\b|none\b|none needed|none recorded|none yet|no |ok\b|OK\b|OK:|Healthy|running\b|Ready\b|listening|disabled OK|skipped)'){ $cls='g' }
  elseif($l -cmatch 'DOWN' -or $l -match 'crash|hang|deauth|disassoc|\brestart\b|WARN|notable|\bx[1-9][0-9]*\b|error|wedge|stutter|elevated=False'){ $cls='y'; $hasY=$true }
  $kp,$vp=($l -split ':',2)
  if($cls -ne 'g' -and $kp){ $badKeys[$kp.Trim()]=$true }
  $kpE=$kp -replace '&','&amp;' -replace '<','&lt;' -replace '>','&gt;'
  if($vp){ $vpE=$vp.Trim() -replace '&','&amp;' -replace '<','&lt;' -replace '>','&gt;'; $rows.Add("<tr class='$cls'><td class='k'>$($kpE.Trim())</td><td class='v'>$vpE</td></tr>") }
  else{ $rows.Add("<tr class='$cls'><td colspan='2'>$kpE</td></tr>") }
}
$verd= if($hasR){'ACTION NEEDED'}elseif($hasY -or $hasP){'WATCH'}else{'HEALTHY'}
$verdCls= if($verd -eq 'ACTION NEEDED'){'r'}elseif($verd -eq 'WATCH'){'y'}else{'g'}
$html=@"
<!doctype html><meta charset="utf-8"><title>Rundown $($now.ToString('yyyy-MM-dd HH:mm'))</title>
<style>
body{background:#0d1117;color:#c9d1d9;font:13px/1.45 Consolas,'Courier New',monospace;padding:16px 20px;max-width:1150px;margin:auto}
table{border-collapse:collapse;width:100%}
td{padding:3px 10px;vertical-align:top;border-bottom:1px solid #21262d}
td.k{width:240px;white-space:nowrap;color:#8b949e}
tr.g{background:rgba(63,185,80,.09)} tr.g .v{color:#3fb950}
tr.y{background:rgba(210,153,34,.16)} tr.y .v{color:#d29922}
tr.r{background:rgba(248,81,73,.24)} tr.r .v{color:#ff7b72;font-weight:bold}
tr.p{background:rgba(188,140,255,.17)} tr.p .v{color:#bc8cff}
tr.sec td{color:#58a6ff;font-weight:bold;padding-top:16px;border-top:1px solid #30363d;border-bottom:none;font-size:14px}
tr.meta td{color:#8b949e}
.hdr{color:#8b949e;border-bottom:1px solid #30363d;padding-bottom:10px;margin-bottom:8px}
.chip{padding:2px 10px;border-radius:10px;font-weight:bold}
.chip.g{background:#1f3d26;color:#3fb950}.chip.y{background:#3d3115;color:#d29922}.chip.r{background:#3d1f1f;color:#ff7b72}
.lg{font-size:11px}
</style>
<div class="hdr"><b>RUNDOWN â€” $($now.ToString('yyyy-MM-dd HH:mm'))</b> Â· window since $($prev.ToString('MM-dd HH:mm')) Â· verdict <span class="chip $verdCls">$verd</span><br>
<span class="lg">legend: <span style="color:#3fb950">green normal</span> Â· <span style="color:#d29922">yellow watch</span> Â· <span style="color:#ff7b72">red needs-you</span> Â· <span style="color:#bc8cff">purple auto-fixed</span></span></div>
<table>
$($rows -join "`n")
</table>
"@
$html | Set-Content "$RD\latest.html" -Encoding UTF8
$html | Set-Content "$wkdir\rundown-$stamp.html" -Encoding UTF8

# ---------------- organize + alert ----------------
# migrate any loose dated reports into ISO-week folders (idempotent - handles old files + strays)
foreach($f in Get-ChildItem $RD -File -Filter 'rundown-*.*' -ea 0 | ?{$_.Name -match '^rundown-(\d{8})-\d{4}\.(txt|html)$'}){
  $fDate=[datetime]::ParseExact($Matches[1],'yyyyMMdd',$null)
  $wf="{0}-W{1:d2}" -f $fDate.Year,([Globalization.CultureInfo]::InvariantCulture.Calendar.GetWeekOfYear($fDate,'FirstFourDayWeek','Monday'))
  $wd="$RD\$wf"; New-Item $wd -ItemType Directory -Force | Out-Null
  Move-Item $f.FullName $wd -Force
}
# flagged reports get a copy in NEEDS-REVIEW - stands out until the user deletes it (the "read" signal)
$nrDir="$RD\NEEDS-REVIEW"; if(-not(Test-Path "$nrDir\_README.txt")){ New-Item $nrDir -ItemType Directory -Force | Out-Null; "Flagged reports land here when a run finds anything non-green.`n`nPrefix: RED = needs your attention | FIX = auto-addressed (steps inside) | WATCH = abnormal, worth a look.`n`nThese copies stay until YOU clear them - open the report, then delete the file here once handled.`n(Marking read = deleting the file in this folder. Originals stay in the weekly folders.)" | Set-Content "$nrDir\_README.txt" }
$fj="$nrDir\flags.json"; $flags=[ordered]@{}
if(Test-Path $fj){ try{ (Get-Content $fj -Raw | ConvertFrom-Json).psobject.Properties | %{ $flags[$_.Name]=@($_.Value) } }catch{} }
if($hasR -or $hasY -or $hasP){
  $lvl=if($hasR){'RED'}elseif($hasP){'FIX'}else{'WATCH'}
  Copy-Item "$wkdir\rundown-$stamp.html" "$nrDir\$lvl - rundown-$stamp.html" -Force
  $flags["$lvl - rundown-$stamp.html"]=@($badKeys.Keys)
  Get-ChildItem $nrDir -File -Filter '* - rundown-*.html' | Sort LastWriteTime -Desc | Select -Skip 30 | Remove-Item -Force
}
# NEEDS-REVIEW janitor (12-09): closed artifacts retire to retired\ so only open/attention items remain.
# .done always retires; result+brief retire on RESOLVED verdict (kept when DEFERRED/NEEDS-USER - flag still open);
# verdict-matched flag htmls retire too; flag htmls >3d old retire regardless (recurring keys never auto-clear).
$retDir="$nrDir\retired"; New-Item $retDir -ItemType Directory -Force | Out-Null; $jMoved=0
Get-ChildItem $nrDir -File -Filter 'INVESTIGATE-*.md.done' -ea 0 | %{ Move-Item $_.FullName $retDir -Force; $jMoved++ }
foreach($rf in @(Get-ChildItem $nrDir -File -Filter 'INVESTIGATE-*.result.md' -ea 0)){
  $verdict=([regex]::Match("$(Get-Content $rf.FullName -Raw -ea 0)",'VERDICT:\s*(\w+)')).Groups[1].Value
  if($verdict -in 'NEEDS-USER','DEFERRED'){ continue }
  $stamp=$rf.BaseName -replace '\.result$',''
  Move-Item $rf.FullName $retDir -Force; $jMoved++
  if(Test-Path "$nrDir\$stamp.md"){ Move-Item "$nrDir\$stamp.md" $retDir -Force; $jMoved++ }
  Get-ChildItem $nrDir -File -Filter "* - rundown-$($stamp -replace 'INVESTIGATE-','').html" -ea 0 | %{ Move-Item $_.FullName $retDir -Force; $jMoved++ }
}
foreach($pb in @(Get-ChildItem $nrDir -File -Filter 'INVESTIGATE-*.md' -ea 0)){
  if((Test-Path "$retDir\$($pb.Name).done") -or (Test-Path "$retDir\$($pb.BaseName).result.md")){ Move-Item $pb.FullName $retDir -Force; $jMoved++ }
}
Get-ChildItem $nrDir -File -Filter '* - rundown-*.html' -ea 0 | ?{ $_.LastWriteTime -lt $now.AddDays(-3) } | %{ Move-Item $_.FullName $retDir -Force; $jMoved++ }
# spawned 'Investigate*' devin sessions >2h old are closed threads - retire them from the session list too
# rundown runs as SYSTEM - devin resolves sessions.db via USERPROFILE, so point env at YOUR-USERNAME's profile
$devinExe="C:\Users\YOUR-USERNAME\AppData\Local\Programs\Devin\resources\app\extensions\windsurf\devin\bin\devin.exe"
$savEnv=@{}; 'APPDATA','LOCALAPPDATA','USERPROFILE' | %{ $savEnv[$_]=[Environment]::GetEnvironmentVariable($_,'Process') }
$env:APPDATA='C:\Users\YOUR-USERNAME\AppData\Roaming'; $env:LOCALAPPDATA='C:\Users\YOUR-USERNAME\AppData\Local'; $env:USERPROFILE='C:\Users\YOUR-USERNAME'
if(Test-Path $devinExe){
  try{
    Push-Location $D
    $cut=[DateTimeOffset]::UtcNow.AddHours(-2).ToUnixTimeSeconds()
    $sl=@(& $devinExe list --format json 2>$null | ConvertFrom-Json)
    foreach($s in $sl){ if("$($s.title)" -match '^Investigate' -and [int64]$s.last_activity_at -lt $cut){ & $devinExe rm "$($s.id)" --force >$null 2>&1; if($LASTEXITCODE -eq 0){ $jMoved++ } } }
    Pop-Location
  }catch{ try{ Pop-Location }catch{} }
}
# interactive sessions idle >30d: "move" = archive transcript (history_*.md files persist after rm and
# carry the session slug inside) to retired\sessions\<id>\, then rm from the list. No true session-move exists.
$cut30=[DateTimeOffset]::UtcNow.AddDays(-30).ToUnixTimeSeconds()
if(Test-Path $devinExe){ foreach($wd in 'C:\','C:\ProgramData\DevinFix','C:\Users\YOUR-USERNAME'){
  try{
    Push-Location $wd
    foreach($s in @(& $devinExe list --format json 2>$null | ConvertFrom-Json)){
      $sid="$($s.id)"; if(-not $sid -or [int64]$s.last_activity_at -ge $cut30){ continue }
      $dst="$retDir\sessions\$sid"; New-Item $dst -ItemType Directory -Force | Out-Null
      Get-ChildItem "$env:APPDATA\devin\cli\summaries" -File -ea 0 | ?{ "$(Get-Content $_.FullName -Raw -ea 0)".Contains($sid) } | %{ Copy-Item $_.FullName $dst -Force }
      & $devinExe rm $sid --force >$null 2>&1; if($LASTEXITCODE -eq 0){ $jMoved++ }
    }
    Pop-Location
  }catch{ try{ Pop-Location }catch{} }
} }
$savEnv.GetEnumerator() | %{ Set-Item "env:$($_.Key)" $_.Value }
if($jMoved){ "$(Get-Date -f 'yyyy-MM-dd HH:mm:ss') NEEDS-REVIEW janitor: $jMoved item(s) -> retired" | Add-Content "$RD\selfheal.log" }
# auto-clear resolved flags: when every key that earned the flag is green again, the flag is stale
foreach($k in @($flags.Keys)){
  $ff="$nrDir\$k"
  if(-not (Test-Path $ff)){ $flags.Remove($k); continue }
  if(-not @($flags[$k] | ?{ $badKeys.ContainsKey($_) }).Count){ Remove-Item $ff -Force -ea 0; $flags.Remove($k); "$(Get-Date -f 'yyyy-MM-dd HH:mm:ss') auto-cleared resolved flag: $k" | Add-Content "$RD\selfheal.log" }
}
$flags | ConvertTo-Json | Set-Content $fj -Encoding UTF8
# RED rows: log + write investigation brief. The agent triages FIRST - the user only gets a popup if
# the agent verdicts NEEDS-USER or the investigation fails/stalls (agent-spawn-watch.ps1 escalations).
# Failsafe: if the spawn task is gone/disabled nobody will investigate - alert immediately.
if($hasR){
  "$($now.ToString('s')) | RED detected ($(($badKeys.Keys | Sort-Object) -join ', ')) - brief written for agent investigation" | Add-Content "$RD\ALERTS.txt"
  try{ $asT=Get-ScheduledTask 'DevinFix-AgentSpawn' -ea Stop; if($asT.State -eq 'Disabled'){ throw 'disabled' } }
  catch{ & "$D\alert-user.ps1" -Sig 'agentspawn-missing' -Body "RUNDOWN NEEDS YOU - $($now.ToString('MM-dd HH:mm')) - red rows AND DevinFix-AgentSpawn task missing/disabled (no investigator). See latest.html + NEEDS-REVIEW" }
  # investigation brief for the headless agent (DevinFix-AgentSpawn watches for these)
  $redLines=@($out | ?{$_ -match 'REGRESSION|FAIL|STALE|MISSING|PAST REBOOT|NOT RUNNING|NEW ITEMS'})
  @"
# AUTONOMOUS INVESTIGATION - YOUR-HOSTNAME $stamp
You are Devin, spawned headless by the scheduled rundown because it produced RED rows. Diagnose and fix what is safely fixable; document the rest. Work fast (<10 min).
## Red rows from the sheet
``````
$($redLines -join "`n")
``````
## Full data sheet
C:\ProgramData\DevinFix\rundown\latest.txt   (colored: $wkdir\rundown-$stamp.html)
## Read first
- C:\ProgramData\DevinFix\MACHINE.md - machine knowledge base (landmines, credentials, topology)
- C:\ProgramData\DevinFix\HANDOFF.md - history; READ WITH Get-Content -Encoding Default (Windows-1252)
- C:\ProgramData\DevinFix\rundown\digest.log - recent run trend
## Scope
MAY: read anything; edit files/scripts under C:\ProgramData\DevinFix; restart DevinFix scheduled tasks and stopped services; restart dead watchers; purge repack duplicates per MACHINE.md janitor rules; re-baseline persistence-baseline.json ONLY for new items that are clearly OS/driver/vendor-signed additions; write under C:\ProgramData\DevinFix and the user's Desktop.
MUST NOT: reboot or shut down; uninstall or install drivers/Windows updates; delete or modify anything outside C:\ProgramData\DevinFix and C:\Games\extracted from jd; change FanControl or HWiNFO versions; touch installed games. If the fix needs one of those, do NOT do it - write it as FOR-USER in the result file.
## Required output
1. Write diagnosis + actions taken to: C:\ProgramData\DevinFix\rundown\NEEDS-REVIEW\INVESTIGATE-$stamp.result.md
2. Append one summary line to C:\ProgramData\DevinFix\rundown\selfheal.log
3. If nothing is actionable in scope, say so in the result file and stop.
4. END the result file with EXACTLY ONE verdict line - this controls whether the user gets a popup:
   VERDICT: RESOLVED                 - fixed or benign; user is NOT notified
   VERDICT: DEFERRED                 - real issue but not urgent; flag stays in NEEDS-REVIEW, no popup
   VERDICT: NEEDS-USER: <one-line reason>  - needs the user NOW; fires a persistent popup + phone alert
"@ | Set-Content "$nrDir\INVESTIGATE-$stamp.md" -Encoding UTF8
}
# prune dated reports older than 45 days + empty week folders
Get-ChildItem $RD -Recurse -File -Filter 'rundown-*.*' | ?{ $_.LastWriteTime -lt $now.AddDays(-45) } | Remove-Item -Force -ea 0
Get-ChildItem $RD -Directory -Filter '*-W*' | ?{ -not @(Get-ChildItem $_.FullName -File -ea 0).Count } | Remove-Item -Force -ea 0
$txt
