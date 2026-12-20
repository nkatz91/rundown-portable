# ensure-rundown-trigger.ps1 - idempotent: adds the daily 13:00 trigger to DevinFix-Rundown if absent.
# Launched detached from rundown.ps1 - the task cannot Set-ScheduledTask on itself while running (deadlocks),
# so this waits for the task to go quiet first. Runs as SYSTEM (inherited) which has full task rights.
$log='C:\ProgramData\DevinFix\rundown\selfheal.log'
for($i=0;$i -lt 20;$i++){
  try{
    $t=Get-ScheduledTask DevinFix-Rundown -ea Stop
    if(@($t.Triggers | ?{$_.Enabled}).Count){ exit }   # already has a schedule - nothing to do
    if($t.State -eq 'Running'){ Start-Sleep 15; continue }   # wait for the running instance to finish
    Set-ScheduledTask -TaskName DevinFix-Rundown -Trigger @(New-ScheduledTaskTrigger -Daily -At 13:00) -ea Stop
    "$(Get-Date -f 'yyyy-MM-dd HH:mm:ss') daily 13:00 trigger installed on DevinFix-Rundown" | Add-Content $log
    exit
  }catch{ "$(Get-Date -f 'yyyy-MM-dd HH:mm:ss') trigger ensure attempt $i failed: $($_.Exception.Message)" | Add-Content $log; Start-Sleep 15 }
}
