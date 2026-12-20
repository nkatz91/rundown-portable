# net-watch.ps1 - pings AP + Victus ICS + internet every 30s, logs state changes + hourly heartbeat.
# Legs: AP | Victus ICS | internet (8.8.8.8) | DNS.
# Labels: LINK-DOWN (no AP) | VICTUS-DOWN (AP ok, Victus unreachable) | UPSTREAM-DOWN (Victus ok, no net) | DNS-DOWN.
# TOPOLOGY (12-04): on the legacy D-Link LAN (<LAN>.x) the chain is AP@<AP-IP> -> Victus ICS@<BRIDGE-IP>.
# But "<SSID>" is now also served by a Comcast gateway (10.0.0.x) with NO D-Link/Victus in path - in that
# mode the "AP" leg = the Wi-Fi default gateway itself and Victus is reported OK (n/a) so it can't false-flag.
$ErrorActionPreference='SilentlyContinue'
$mutex=New-Object System.Threading.Mutex($false,'Local\DevinFixNetWatch'); if(!$mutex.WaitOne(0)){ exit }
$log='C:\ProgramData\DevinFix\net-watch.csv'
if(-not (Test-Path $log)){ 'Time,SSID,RxMbps,AP_ok,Victus_ok,Net_ok,DNS_ok,RTT_ms,Note' | Out-File $log -Encoding utf8 }
function Ping($a){ (Test-Connection $a -Count 1 -ea 0 | Select-Object -First 1).ResponseTime }
function ApTarget{
  $if=Get-NetIPInterface -InterfaceAlias 'Wi-Fi*' -AddressFamily IPv4 -ea 0 | Where-Object{ $_.ConnectionState -eq 'Connected' -and (Get-NetRoute -InterfaceIndex $_.ifIndex -DestinationPrefix '0.0.0.0/0' -ea 0) } | Select-Object -First 1
  if(-not $if){ return $null }
  $idx=$if.ifIndex
  $ip=(Get-NetIPAddress -InterfaceIndex $idx -AddressFamily IPv4 -ea 0 | Where-Object{ $_.IPAddress -notlike '169.254.*' } | Select-Object -First 1).IPAddress
  if($ip -like '<LAN>.*'){ return '<AP-IP>' }
  (Get-NetRoute -InterfaceIndex $idx -DestinationPrefix '0.0.0.0/0' -ea 0 | Where-Object{ $_.NextHop -and $_.NextHop -ne '0.0.0.0' } | Sort-Object RouteMetric | Select-Object -First 1).NextHop
}
$last=$null; $lastBeat=Get-Date
while($true){
  $apT=ApTarget
  $ap=if($apT){Ping $apT}else{$null}; $vic=$null; $net=Ping '8.8.8.8'; $dns=0
  try{ if(Resolve-DnsName 'github.com' -Type A -DnsOnly -ea Stop){ $dns=1 } }catch{}
  $apOK=($ap -ne $null); $vicOK=$true; $netOK=($net -ne $null)
  $if=netsh wlan show interfaces
  $ssid=([regex]::Match(($if -join "`n"),'SSID\s+:\s+(\S+)').Groups[1].Value)
  $rx=([regex]::Match(($if -join "`n"),'Receive rate \(Mbps\)\s+:\s+([\d.]+)').Groups[1].Value)
  $state="$apOK,$vicOK,$netOK,$dns,$ssid"
  $note=''
  if(-not $ssid){ $note='LINK-DOWN (no WLAN)' }
  elseif($ssid -match '^<SSID2>'){
    if(-not $apOK){ $note='LINK-DOWN (no AP)' }
    elseif(-not $vicOK){ $note='VICTUS-DOWN (AP ok,Victus unreachable)' }
    elseif(-not $netOK){ $note='UPSTREAM-DOWN (Victus ok,no net)' }
    elseif(-not $dns){ $note='DNS-DOWN' }
    elseif($ssid -ne '<SSID>'){ $note="on $ssid" }
  } else {
    if(-not $netOK){ $note="BACKUP-DOWN (on $ssid,no net)" }
    elseif(-not $dns){ $note='DNS-DOWN' }
    else{ $note="on $ssid" }
  }
  $now=Get-Date
  if($state -ne $last -or ($now-$lastBeat).TotalHours -ge 1){
    "$(Get-Date -f 'yyyy-MM-dd HH:mm:ss'),$ssid,$rx,$apOK,$vicOK,$netOK,$dns,$(if($net){$net}else{''}),$note" | Add-Content $log
    $lastBeat=$now
  }
  $last=$state
  Start-Sleep 30
}
