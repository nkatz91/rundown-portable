# send-remote-alert.ps1 - pushes RED-row alerts to the user's phone via ntfy.sh (free, no account).
# No-ops cleanly until alert-config.json exists with enabled=true + ntfy_topic.
param([string]$Title='YOUR-HOSTNAME',[string]$Body='',[string]$Priority='high')
$cfgF='C:\ProgramData\DevinFix\alert-config.json'; if(-not(Test-Path $cfgF)){ exit }
try{ $c=Get-Content $cfgF -Raw | ConvertFrom-Json }catch{ exit }
if(-not $c.enabled -or -not $c.ntfy_topic){ exit }
try{
  Invoke-RestMethod -Uri "https://ntfy.sh/$($c.ntfy_topic)" -Method Post -Body $Body -TimeoutSec 10 `
    -Headers @{Title=$Title;Priority=$Priority;Tags='rotating_light,computer'} | Out-Null
}catch{}
