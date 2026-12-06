[CmdletBinding()]
param([string]$Root)

Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$next=Join-Path $PSScriptRoot 'next'
. (Join-Path $next 'nexroute-common.ps1')
. (Join-Path $next 'nexroute-strategies.ps1')
. (Join-Path $next 'nexroute-worker-scopes-072.ps1')
Initialize-NrEnvironment -RootPath $Root

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()

$context=New-Object Windows.Forms.ContextMenuStrip
$open=$context.Items.Add('Open NexRoute')
$toggle=$context.Items.Add('Enable / disable service')
$status=$context.Items.Add('Service status')
$update=$context.Items.Add('Check Update')
[void]$context.Items.Add((New-Object Windows.Forms.ToolStripSeparator))
$exit=$context.Items.Add('Exit tray')

$notify=New-Object Windows.Forms.NotifyIcon
$notify.Icon=[Drawing.SystemIcons]::Shield
$notify.Text='NexRoute'
$notify.ContextMenuStrip=$context
$notify.Visible=$true

$open.add_Click({ Start-Process -FilePath (Join-Path $script:NrRoot 'nexroute.bat') -WorkingDirectory $script:NrRoot | Out-Null })
$toggle.add_Click({
    try {
        $runtime=Get-NrRuntimeStatus090 -Root $script:NrRoot
        if ($runtime.canStop) {
            Invoke-NrOwnedServiceAction073 -Root $script:NrRoot -Action Stop
            $notify.ShowBalloonTip(3000,'NexRoute','Service disabled',[Windows.Forms.ToolTipIcon]::Info)
        } elseif ($runtime.canStart) {
            Invoke-NrOwnedServiceAction073 -Root $script:NrRoot -Action Start
            $notify.ShowBalloonTip(3000,'NexRoute','Service enabled',[Windows.Forms.ToolTipIcon]::Info)
        }
    } catch { $notify.ShowBalloonTip(4000,'NexRoute',$_.Exception.Message,[Windows.Forms.ToolTipIcon]::Error) }
})
$status.add_Click({
    $runtime=Get-NrRuntimeStatus090 -Root $script:NrRoot
    $text=('Runtime: {0}; workers {1}/{2}; unhealthy {3}; legacy {4}' -f $runtime.mode,$runtime.workersRunning,$runtime.workersTotal,$runtime.workersUnhealthy,$runtime.legacyState)
    $notify.ShowBalloonTip(5000,'NexRoute',$text,[Windows.Forms.ToolTipIcon]::Info)
})
$update.add_Click({ Start-Process -FilePath (Join-Path $script:NrRoot 'nexroute.bat') -ArgumentList '--update' -WorkingDirectory $script:NrRoot | Out-Null })
$exit.add_Click({ $notify.Visible=$false; $notify.Dispose(); [Windows.Forms.Application]::Exit() })
$notify.add_DoubleClick({ Start-Process -FilePath (Join-Path $script:NrRoot 'nexroute.bat') -WorkingDirectory $script:NrRoot | Out-Null })

$timer=New-Object Windows.Forms.Timer
$timer.Interval=5000
$timer.add_Tick({
    $runtime=Get-NrRuntimeStatus090 -Root $script:NrRoot
    $running=$runtime.workersRunning -gt 0 -or $runtime.legacyState -eq 'running'
    $toggle.Enabled=$runtime.canStart -or $runtime.canStop
    $notify.Icon=if ($running) { [Drawing.SystemIcons]::Shield } else { [Drawing.SystemIcons]::Warning }
    $text='NexRoute | '+$runtime.mode+' | workers '+$runtime.workersRunning+'/'+$runtime.workersTotal+' | '+$runtime.legacyState
    $notify.Text=$text.Substring(0,[Math]::Min(63,$text.Length))
})
$timer.Start()
[Windows.Forms.Application]::Run()
