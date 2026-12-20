# alert-user.ps1 - unified LAST-RESORT user alert: persistent msg * popup + ntfy phone push + ALERTS.txt log.
# Throttled per signature (24h). Fired by agent-spawn-watch.ps1 (NEEDS-USER verdicts, failed/stuck
# investigations) and by rundown.ps1 only when the agent pipeline itself is unavailable.
# Popup defers to pending-alerts.json while a fullscreen game/movie owns the foreground (no stealing
# focus mid-game); -Flush is called each watcher pass to fire queued popups once the screen is free.
# ALERTS.txt + ntfy always fire immediately - only the on-screen popup defers.
param([string]$Sig,[string]$Body='RUNDOWN NEEDS YOU',[switch]$Flush)
$D='C:\ProgramData\DevinFix'; $RD="$D\rundown"; $asF="$RD\alert-state.json"; $qF="$RD\pending-alerts.json"

function Test-ScreenBusy {
  # fullscreen = foreground window covers the whole screen with no caption (borderless game/video).
  try{
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -MemberDefinition @'
[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern System.IntPtr GetForegroundWindow();
[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern bool GetWindowRect(System.IntPtr h, out RECT r);
[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern long GetWindowLong(System.IntPtr h, int i);
public struct RECT { public int Left, Top, Right, Bottom; }
'@ -Name W32 -Namespace U
    $h=[U.W32]::GetForegroundWindow()
    if($h -ne [IntPtr]::Zero){
      $r=New-Object U.W32+RECT; [void][U.W32]::GetWindowRect($h,[ref]$r)
      $style=[U.W32]::GetWindowLong($h,-16)
      $sw=[System.Windows.Forms.SystemInformation]::VirtualScreen.Width
      $sh=[System.Windows.Forms.SystemInformation]::VirtualScreen.Height
      $covers=($r.Right-$r.Left) -ge $sw -and ($r.Bottom-$r.Top) -ge $sh -and $r.Left -le 0 -and $r.Top -le 0
      $noCaption=($style -band 0x00C00000) -ne 0x00C00000
      return ($covers -and $noCaption)
    }
  }catch{}
  # no readable foreground (SYSTEM/session 0): heuristic - a game dir process or media player has a window
  $media='vlc|mpc-hc|mpc-be|mpv|plex|kodi|parsec|chiaki|retroarch|cemu|rpcs3|pcsx2|yuzu|ryujinx|shadps4|dolphin|ppsspp'
  return [bool]@(Get-Process -ea 0 | ?{ $_.MainWindowTitle -and (($_.Path -and $_.Path.StartsWith('C:\Games')) -or $_.ProcessName -match $media) })
}

if($Flush){
  if(-not(Test-Path $qF) -or (Test-ScreenBusy)){ exit }
  try{ $q=@(Get-Content $qF -Raw | ConvertFrom-Json) }catch{ $q=@() }
  foreach($a in $q){ try{ msg * $a.body }catch{} }
  if($q.Count){ Remove-Item $qF -Force -ea 0 }
  exit
}
if(-not $Sig){ exit }

"$(Get-Date -f s) | $Body" | Add-Content "$RD\ALERTS.txt"
$state=@{}
if(Test-Path $asF){ try{ $raw=Get-Content $asF -Raw | ConvertFrom-Json
  if($raw.sig){ $state[$raw.sig]=$raw.at } else{ $raw.PSObject.Properties | %{ $state[$_.Name]=$_.Value } } }catch{} }
if($state.ContainsKey($Sig)){ try{ if([datetime]$state[$Sig] -gt (Get-Date).AddHours(-24)){ exit } }catch{} }
$state[$Sig]=(Get-Date -f s); $state | ConvertTo-Json | Set-Content $asF
& "$D\send-remote-alert.ps1" -Body $Body
if(Test-ScreenBusy){
  $q=@(); if(Test-Path $qF){ try{ $q=@(Get-Content $qF -Raw | ConvertFrom-Json) }catch{ $q=@() } }
  if(-not @($q | ?{ $_.sig -eq $Sig }).Count){ $q += @{sig=$Sig;body=$Body;at=(Get-Date -f s)}; $q | ConvertTo-Json | Set-Content $qF }
  exit
}
try{ msg * $Body }catch{}
