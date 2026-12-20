# hwinfo-start-logging.ps1 — dismiss update dialog, click Log Start, fill Save As, confirm overwrite.
# Pure window-message automation: works hidden/other-desktop, no coordinate input.
param([string]$CsvPath='C:\ProgramData\DevinFix\Sensors.csv')

# fast-exit guard (runs on a timer too): nothing to do if HWiNFO isn't up,
# or logging is already live (csv written within 3min) — never archive a live file.
if(-not (Get-Process HWiNFO64 -ea 0)){ exit }
if((Test-Path $CsvPath) -and ((Get-Date)-(Get-Item $CsvPath).LastWriteTime).TotalMinutes -lt 3){ exit }

# archive previous log so a crash-reboot never overwrites the evidence; keep newest 10
if(Test-Path $CsvPath){
  $arch=Join-Path (Split-Path $CsvPath) 'SensorLogs'
  New-Item $arch -ItemType Directory -Force | Out-Null
  $stamp=(Get-Item $CsvPath).LastWriteTime.ToString('yyyyMMdd-HHmmss')
  try{ Move-Item $CsvPath (Join-Path $arch "Sensors-$stamp.csv") -Force -ErrorAction Stop }catch{}
  Get-ChildItem $arch -Filter 'Sensors-*.csv' | Sort LastWriteTime -Descending | Select -Skip 10 | Remove-Item -Force -ErrorAction SilentlyContinue
}
$code=@'
using System;using System.Text;using System.Runtime.InteropServices;using System.Collections.Generic;
public class WHW{
 [DllImport("user32.dll")]public static extern bool EnumWindows(EnumWP cb,IntPtr l);
 [DllImport("user32.dll")]public static extern bool EnumChildWindows(IntPtr p,EnumWP cb,IntPtr l);
 [DllImport("user32.dll")]public static extern int GetWindowText(IntPtr h,StringBuilder s,int n);
 [DllImport("user32.dll",CharSet=CharSet.Unicode)]public static extern int GetClassName(IntPtr h,StringBuilder s,int n);
 [DllImport("user32.dll")]public static extern uint GetWindowThreadProcessId(IntPtr h,out uint p);
 [DllImport("user32.dll")]public static extern bool IsWindowVisible(IntPtr h);
 [DllImport("user32.dll")]public static extern bool PostMessage(IntPtr h,uint m,IntPtr w,IntPtr l);
 [DllImport("user32.dll",CharSet=CharSet.Unicode)]public static extern IntPtr SendMessage(IntPtr h,uint m,IntPtr w,string l);
 public delegate bool EnumWP(IntPtr h,IntPtr l);

 public static List<IntPtr> Tops(uint pid,bool visOnly){
   var r=new List<IntPtr>();
   EnumWindows((h,l)=>{uint p;GetWindowThreadProcessId(h,out p);if(p==pid&&(!visOnly||IsWindowVisible(h)))r.Add(h);return true;},IntPtr.Zero);
   return r;}
 public static string Title(IntPtr h){var b=new StringBuilder(256);GetWindowText(h,b,256);return b.ToString();}
 public static string Cls(IntPtr h){var b=new StringBuilder(64);GetClassName(h,b,64);return b.ToString();}
 public static List<KeyValuePair<IntPtr,string>> Kids(IntPtr p){
   var r=new List<KeyValuePair<IntPtr,string>>();
   EnumChildWindows(p,(h,l)=>{var t=new StringBuilder(256);GetWindowText(h,t,256);r.Add(new KeyValuePair<IntPtr,string>(h,Cls(h)+"|"+t));return true;},IntPtr.Zero);
   return r;}
}
'@
Add-Type $code

function Step($m){ "$(Get-Date -Format 'HH:mm:ss') $m" }

for($try=0;$try -lt 6;$try++){
  $p=Get-Process HWiNFO64 -ea 0
  if(-not $p){ Step "HWiNFO not running (try $try)"; Start-Sleep 5; continue }
  $tops=[WHW]::Tops([uint32]$p.Id,$true)
  $titles=@{}
  foreach($h in $tops){ $titles[$h]=[WHW]::Title($h) }

  # 1) dismiss update dialog if present (click its X / close)
  $upd=$tops | ?{ $titles[$_] -match 'Update' }
  if($upd){
    Step "update dialog present, closing"
    $kids=[WHW]::Kids($upd[0])
    foreach($k in $kids){ if($k.Value -match 'Button\|.*(Close|OK|Cancel|Remind)'){ [WHW]::PostMessage($k.Key,0x00F5,[IntPtr]::Zero,[IntPtr]::Zero)|Out-Null } }
    [WHW]::PostMessage($upd[0],0x0112,[IntPtr]0xF060,[IntPtr]::Zero)|Out-Null  # WM_SYSCOMMAND SC_CLOSE fallback
    Start-Sleep 2; continue
  }

  # 2) find sensors window (may be hidden), click Log Start
  $allTops=[WHW]::Tops([uint32]$p.Id,$false)
  $sens=$allTops | ?{ [WHW]::Title($_) -match 'Sensors Status' }
  if(-not $sens){ Step "no sensors window yet"; Start-Sleep 5; continue }
  $kids=[WHW]::Kids($sens[0])
  $logBtn=$kids | ?{ $_.Value -match 'Button\|Log (Start|Stop)' } | Select -First 1
  if($logBtn.Value -match 'Log Stop'){ Step "logging already active"; break }
  if(-not $logBtn.Key){ Step "no log button"; Start-Sleep 3; continue }
  [WHW]::PostMessage($logBtn.Key,0x00F5,[IntPtr]::Zero,[IntPtr]::Zero)|Out-Null
  Step "clicked Log Start"
  Start-Sleep 3

  # 3) find Save As dialog, set filename, click Save
  $save=[WHW]::Tops([uint32]$p.Id,$true) | ?{ [WHW]::Title($_) -eq 'Save As' } | Select -First 1
  if(-not $save){ Step "no save dialog (maybe logging started directly)"; continue }
  $sk=[WHW]::Kids($save)
  foreach($k in $sk){ if($k.Value -match '^Edit\|'){ [WHW]::SendMessage($k.Key,0x000C,[IntPtr]::Zero,$CsvPath)|Out-Null } }
  $saveBtn=$sk | ?{ $_.Value -match 'Button\|&Save' } | Select -First 1
  [WHW]::PostMessage($saveBtn.Key,0x00F5,[IntPtr]::Zero,[IntPtr]::Zero)|Out-Null
  Step "save clicked"
  Start-Sleep 3

  # 4) confirm overwrite: find &Yes button
  $conf=[WHW]::Tops([uint32]$p.Id,$true) | ?{ [WHW]::Title($_) -match 'Confirm Save As' } | Select -First 1
  if($conf){
    $ck=[WHW]::Kids($conf)
    $yes=$ck | ?{ $_.Value -match 'Button\|&Yes' } | Select -First 1
    if($yes.Key){ [WHW]::PostMessage($yes.Key,0x00F5,[IntPtr]::Zero,[IntPtr]::Zero)|Out-Null; Step "confirmed overwrite" }
  }
  break
}
Start-Sleep 3
$f=Get-Item $CsvPath -ea 0
if($f){ Step "csv: size=$([math]::Round($f.Length/1KB))KB age=$([math]::Round(((Get-Date)-$f.LastWriteTime).TotalSeconds))s" }

