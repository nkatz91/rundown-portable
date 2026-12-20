# game-tracker.ps1 - records game sessions (whatever process is driving the GPU's 3D engine) to games.csv.
# Runs forever, hidden, at logon. Samples every 15s; a session starts after 2 samples >= 30% 3D use
# by the same process and ends after 4 samples below that (or the process exits).
$csv   = 'C:\ProgramData\DevinFix\games.csv'
$log   = 'C:\ProgramData\DevinFix\game-tracker.log'
$skip  = 'dwm|csrss|explorer|parsecd|pservice|SignalRgb|HWiNFO64|FanControl|ShellExperienceHost|StartMenuExperienceHost|SearchHost|Devin|Code|msedgewebview2|TextInputHost|LockApp|Widgets|AMDRSServ|RadeonSoftware|amdow|cncmd'
$watch = 'victory|leila|game_scarlett_master'
$TH=30; $START=2; $STOP=4; $INT=15
if(-not (Test-Path $csv)){ 'Start,End,Minutes,Exe,Name,Path,PeakGPU,AvgGPU' | Set-Content $csv -Encoding UTF8 }
"$(Get-Date -f s) tracker started pid=$PID" | Add-Content $log

Add-Type 'using System;using System.Runtime.InteropServices;public class FG{[DllImport("user32.dll")]public static extern IntPtr GetForegroundWindow();[DllImport("user32.dll")]public static extern uint GetWindowThreadProcessId(IntPtr h,out uint p);}'
$samp='C:\ProgramData\DevinFix\game-samples.csv'
if(-not (Test-Path $samp)){ 'Time,Exe,Foreground,GPU' | Set-Content $samp -Encoding UTF8 }
$lastRam=[datetime]::MinValue
$cur=$null; $cand=$null; $candN=0; $low=0
function Close-Session{
  if(-not $script:cur){ return }
  $c=$script:cur
  $mins=[math]::Round(((Get-Date)-$c.Start).TotalMinutes,1)
  if($mins -ge 3){
    $avg=[math]::Round(($c.Sum/$c.N),0)
    $q={ param($s) '"' + ([string]$s -replace '"','''') + '"' }
    ($c.Start.ToString('yyyy-MM-dd HH:mm:ss'),(Get-Date -f 'yyyy-MM-dd HH:mm:ss'),$mins,(& $q $c.Exe),(& $q $c.Name),(& $q $c.Path),[math]::Round($c.Peak,0),$avg) -join ',' | Add-Content $csv -Encoding UTF8
    "$(Get-Date -f s) session end $($c.Exe) $mins min" | Add-Content $log
  }
  $script:cur=$null
}

while($true){
  try{
    $samples=(Get-Counter '\GPU Engine(*engtype_3D)\Utilization Percentage' -ErrorAction Stop).CounterSamples
    $by=@{}
    foreach($s in $samples){ $m=[regex]::Match($s.InstanceName,'pid_(\d+)_'); if($m.Success){ $p=[int]$m.Groups[1].Value; $by[$p]=[double]$by[$p]+$s.CookedValue } }
    $top=$null
    foreach($k in ($by.Keys | Sort-Object { -$by[$_] })){
      $pr=Get-Process -Id $k -ea 0
      if($pr -and $pr.ProcessName -notmatch "^($skip)"){ $top=[pscustomobject]@{Pid=$k;Proc=$pr;Util=[math]::Min(100.0,[double]$by[$k])}; break }
    }
    # watched engine exes render too light to trip the 30% GPU floor - pin them as the session while alive
    $wproc=Get-Process -ErrorAction SilentlyContinue | Where-Object {
      ($_.ProcessName -eq 'victory' -and $_.Path -match 'ReVIctory') -or
      ($_.ProcessName -eq 'leila' -and $_.Path -match '\\engine\\') -or
      ($_.ProcessName -eq 'game_scarlett_master')
    } | Select-Object -First 1
    if($wproc){ $top=[pscustomobject]@{Pid=$wproc.Id;Proc=$wproc;Util=[math]::Max(30.0,[double]($by[$wproc.Id]))} }

    if($cur){
      $alive = Get-Process -Id $cur.Pid -ea 0
      if(-not $alive){ Close-Session }
      elseif($top -and $top.Pid -eq $cur.Pid -and $top.Util -ge $TH){ $low=0; $cur.N++; $cur.Sum+=$top.Util; if($top.Util -gt $cur.Peak){$cur.Peak=$top.Util} }
      else{ $low++; if($low -ge $STOP){ Close-Session } }
    }
    if($cur){ $fp=0; [void][FG]::GetWindowThreadProcessId([FG]::GetForegroundWindow(),[ref]$fp); $fgName=(Get-Process -Id $fp -ea 0).ProcessName; $isFg=[int]("$fgName.exe" -eq $cur.Exe); $u=if($top -and $top.Pid -eq $cur.Pid){[math]::Round($top.Util,0)}else{0}; "$(Get-Date -f s),$($cur.Exe),$isFg,$u" | Add-Content $samp -Encoding UTF8 }
    $os=Get-CimInstance Win32_OperatingSystem; $rl=100*(1-$os.FreePhysicalMemory/$os.TotalVisibleMemorySize)
    if($rl -ge 90 -and ((Get-Date)-$lastRam).TotalMinutes -ge 10){ $lastRam=Get-Date; $tp5=(Get-Process | Sort WorkingSet64 -Desc | Select -First 5 | %{ "$($_.ProcessName) $([math]::Round($_.WorkingSet64/1GB,1))GB" }) -join ', '; "$(Get-Date -f s) RAMHIGH $([math]::Round($rl,0))% : $tp5" | Add-Content $log }
    if(-not $cur -and $top -and $top.Util -ge $TH){
      if($cand -eq $top.Pid){ $candN++ } else { $cand=$top.Pid; $candN=1 }
      if($candN -ge $START){
        $p=$top.Proc; $path=$p.Path; $name=$null
        if($path){ $vi=(Get-Item $path -ea 0).VersionInfo; $name=@($vi.ProductName,$vi.FileDescription | ?{$_ -and $_.Trim()})[0] }
        if(-not $name){ $name=@($p.MainWindowTitle,(Get-Process -Name $p.ProcessName -ea 0 | ?{$_.MainWindowTitle} | Select -First 1).MainWindowTitle,$p.ProcessName | ?{$_ -and $_.Trim()})[0] }
        $cur=@{Pid=$top.Pid;Exe="$($p.ProcessName).exe";Name=$name;Path=$path;Start=$(if($p.StartTime -and $p.StartTime -lt (Get-Date)){$p.StartTime}else{(Get-Date).AddSeconds(-$INT*$START)});N=1;Sum=$top.Util;Peak=$top.Util}
        $low=0; $cand=$null; $candN=0
        "$(Get-Date -f s) session start $($cur.Exe) [$name] launched=$($cur.Start.ToString('s'))" | Add-Content $log
      }
    } elseif(-not $cur){ $cand=$null; $candN=0 }
  }catch{ if($_.Exception.Message -notmatch 'not valid'){ "$(Get-Date -f s) sample error: $($_.Exception.Message)" | Add-Content $log } }
  Start-Sleep $INT
}
