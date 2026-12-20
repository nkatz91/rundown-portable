# feed-watch.ps1 - checks driver/BIOS/tool sources for updates relevant to this PC and toasts on new ones.
# Sources: Station-Drivers daily news (RSS -> each day's post), ASUS BIOS API, FanControl GitHub releases.
# State: state.json (seen items), log: feedwatch.log, history of hits: found.csv
param([switch]$Quiet)   # -Quiet: no toasts (for testing)

$ErrorActionPreference = 'Continue'
$dir   = 'C:\ProgramData\DevinFix\FeedWatch'
$state = Join-Path $dir 'state.json'
$log   = Join-Path $dir 'feedwatch.log'
$found = Join-Path $dir 'found.csv'
$UA    = @{ 'User-Agent' = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)' }
$SD    = 'https://www.station-drivers.com'

function Log($m){ "$(Get-Date -f 'yyyy-MM-dd HH:mm:ss') $m" | Add-Content $log -Encoding UTF8 }
function Ver($s){ $m=[regex]::Match($s,'\d+(\.\d+)+'); if($m.Success){ try{ [version]($m.Value -replace '^(\d+(\.\d+){0,3}).*','$1') }catch{ $null } } }

# ---- what's installed (so already-installed releases are skipped) ----
function Uninst($pat){ (Get-ItemProperty HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*,HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\* -ea 0 | ?{ $_.DisplayName -match $pat } | Select -First 1).DisplayVersion }
# 12-07: MT7922 (VEN_14C3&DEV_0616) retired; live NIC = Intel AX210 (VEN_8086&DEV_2725, "Wi-Fi 2")
$wifiDrv = (Get-CimInstance Win32_PnPSignedDriver -Filter "DeviceID LIKE 'PCI\\VEN_8086&DEV_2725%'" -ea 0 | Select -First 1).DriverVersion
$inst = @{
  Adrenalin = Ver (Uninst '^AMD Software')
  Chipset   = Ver (Uninst '^AMD Chipset Software')
  WifiVer   = Ver $wifiDrv
  Bios      = (Get-CimInstance Win32_BIOS).SMBIOSBIOSVersion
  FanCtl    = (Get-Item 'C:\FanControl48\FanControl.exe' -ea 0).VersionInfo.FileMajorPart
}

# ---- watch rules for Station-Drivers entries: regex + "is it newer than what I have?" ----
$rules = @(
  @{ Name='Intel Wi-Fi (AX210)';            Re='Intel.*(Wi-Fi|Wireless WiFi)';           Newer={ param($t) $v=Ver $t; (-not $v) -or (-not $inst.WifiVer) -or $v -gt $inst.WifiVer } }
  @{ Name='AMD Adrenalin';                 Re='Adrenalin';                             Newer={ param($t) $v=Ver $t; (-not $v) -or (-not $inst.Adrenalin) -or $v -gt $inst.Adrenalin } }
  @{ Name='AMD Chipset';                   Re='AMD Chipset';                           Newer={ param($t) $v=Ver $t; (-not $v) -or (-not $inst.Chipset) -or $v -gt $inst.Chipset } }
  @{ Name='ASUS B850 BIOS';                Re='PRIME B850-PLUS';                       Newer={ param($t) $v=[regex]::Match($t,'Version (\d+)').Groups[1].Value; (-not $v) -or [int]$v -gt [int]$inst.Bios } }
)

# ---- state ----
$st = if(Test-Path $state){ Get-Content $state -Raw | ConvertFrom-Json } else { $null }
$seenPosts = [System.Collections.Generic.HashSet[string]]::new([string[]]@($st.seenPosts))
$notified  = [System.Collections.Generic.HashSet[string]]::new([string[]]@($st.notified))
$hits = New-Object System.Collections.ArrayList

function Hit($source,$title,$url){
  $key = "$source|$title"
  if($notified.Contains($key)){ return }
  [void]$notified.Add($key)
  [void]$hits.Add([pscustomobject]@{ Found=(Get-Date -f 'yyyy-MM-dd HH:mm'); Source=$source; Title=$title; Url=$url })
  Log "HIT [$source] $title  $url"
}

# ---- 1) Station-Drivers: RSS lists daily posts; open each unseen post and scan its entries ----
try{
  $rss = [xml](Invoke-WebRequest "$SD/index.php/en-us/?format=feed&type=rss" -UseBasicParsing -Headers $UA -TimeoutSec 30).Content
  foreach($it in @($rss.rss.channel.item)){
    $link = [string]$it.link
    if($seenPosts.Contains($link)){ continue }
    try{
      $html = (Invoke-WebRequest $link -UseBasicParsing -Headers $UA -TimeoutSec 30).Content
      $s = $html.IndexOf('itemprop="articleBody"'); if($s -lt 0){ $s = $html.IndexOf('com-content-article__body') }
      if($s -lt 0){ Log "station: no article body in $link"; continue }
      $e = $html.IndexOf('</article>',$s); if($e -lt 0){ $e = [Math]::Min($html.Length, $s+30000) }
      $body = $html.Substring($s, $e-$s)
      foreach($m in [regex]::Matches($body,'<li[^>]*>(.*?)</li>','Singleline')){
        $t = [System.Net.WebUtility]::HtmlDecode(([regex]::Replace($m.Groups[1].Value,'<[^>]+>',''))).Trim()
        if(-not $t){ continue }
        $h = [regex]::Match($m.Groups[1].Value,'href="([^"]+)"').Groups[1].Value
        if($h -and $h.StartsWith('/')){ $h = "$SD$h" }
        foreach($r in $rules){ if($t -match $r.Re -and (& $r.Newer $t)){ Hit "Station-Drivers: $($r.Name)" $t ($(if($h){$h}else{$link})) } }
      }
      [void]$seenPosts.Add($link)
    }catch{ Log "station post fail $link : $($_.Exception.Message)" }
  }
}catch{ Log "station rss fail: $($_.Exception.Message)" }

# ---- 2) ASUS BIOS for PRIME B850-PLUS WIFI (official) ----
try{
  $r = Invoke-RestMethod 'https://www.asus.com/support/api/product.asmx/GetPDBIOS?website=us&model=PRIME-B850-PLUS-WIFI&cpu=' -Headers $UA -TimeoutSec 30
  $f = @($r.Result.Obj)[0].Files | Sort-Object { [int]$_.Version } -Descending | Select -First 1
  if($f -and [int]$f.Version -gt [int]$inst.Bios){
    Hit 'ASUS BIOS' "PRIME B850-PLUS WIFI BIOS $($f.Version) ($($f.ReleaseDate)) - you have $($inst.Bios)" 'https://www.asus.com/motherboards-components/motherboards/prime/prime-b850-plus-wifi/helpdesk_bios/'
  }
}catch{ Log "asus bios fail: $($_.Exception.Message)" }

# ---- 3) FanControl releases (GitHub atom) ----
try{
  $a = [xml](Invoke-WebRequest 'https://github.com/Rem0o/FanControl.Releases/releases.atom' -UseBasicParsing -Headers $UA -TimeoutSec 30).Content
  $top = @($a.feed.entry)[0]
  $tv  = [int]([regex]::Match([string]$top.title,'\d+').Value)
  if($tv -and $inst.FanCtl -and $tv -gt $inst.FanCtl){
    Hit 'FanControl' "FanControl V$tv released - you have V$($inst.FanCtl) (re-check ADLX/plugins before updating)" $top.link.href
  }
}catch{ Log "fancontrol feed fail: $($_.Exception.Message)" }

# ---- save state + history ----
@{ seenPosts=@($seenPosts | Select -Last 200); notified=@($notified | Select -Last 500); lastRun=(Get-Date -f s) } | ConvertTo-Json | Set-Content $state -Encoding UTF8
if($hits.Count){ $hits | Export-Csv $found -Append -NoTypeInformation -Encoding UTF8 }
Log "run ok: $($hits.Count) new hit(s); installed wifi=$($inst.WifiVer) adrenalin=$($inst.Adrenalin) chipset=$($inst.Chipset) bios=$($inst.Bios) fanctl=$($inst.FanCtl)"

# ---- toast ----
if($hits.Count -and -not $Quiet){
  try{
    [Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType=WindowsRuntime] | Out-Null
    [Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType=WindowsRuntime] | Out-Null
    $esc = { param($s) [System.Security.SecurityElement]::Escape([string]$s) }
    $head = if($hits.Count -eq 1){ 'Update available' } else { "$($hits.Count) updates available" }
    $lines = ($hits | Select -First 3 | %{ "<text>$(& $esc $_.Title)</text>" }) -join ''
    $launch = & $esc $hits[0].Url
    $x = New-Object Windows.Data.Xml.Dom.XmlDocument
    $x.LoadXml("<toast activationType=`"protocol`" launch=`"$launch`" duration=`"long`"><visual><binding template=`"ToastGeneric`"><text>$head</text>$lines</binding></visual></toast>")
    $appId = '{1AC14E77-02E7-4E5D-B744-2EB1AE5198B7}\WindowsPowerShell\v1.0\powershell.exe'
    [Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier($appId).Show([Windows.UI.Notifications.ToastNotification]::new($x))
  }catch{ Log "toast fail: $($_.Exception.Message)" }
}
