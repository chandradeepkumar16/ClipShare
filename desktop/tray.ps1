param([string]$SessionToken, [int]$Port = 52520, [string]$AppIcon)
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Windows.Forms,System.Drawing
$client=New-Object System.Net.WebClient
$client.Headers.Add('X-ClipShare-Session',$SessionToken)
$client.Headers.Add('Content-Type','application/json')
$base="http://127.0.0.1:$Port"
$tray=New-Object System.Windows.Forms.NotifyIcon
$tray.Text='NearBind Phase 3'
$tray.Icon=if(Test-Path $AppIcon){New-Object System.Drawing.Icon($AppIcon)}else{[System.Drawing.SystemIcons]::Application}
$menu=New-Object System.Windows.Forms.ContextMenuStrip
function Action([string]$route,[string]$body='{}'){
 try{$null=$client.UploadString("$base$route",'POST',$body)}catch{[System.Windows.Forms.MessageBox]::Show('NearBind could not complete the action. Open the dashboard and check Activity.','NearBind')|Out-Null}
}
$open=$menu.Items.Add('Open NearBind');$open.Add_Click({Action '/api/window/open'})
$notch=$menu.Items.Add('Open Notch');$notch.Add_Click({Action '/api/window/minimize'})
$restore=$menu.Items.Add('Restore dashboard');$restore.Add_Click({Action '/api/window/restore';Action '/api/window/open'})
$downloads=$menu.Items.Add('Open Downloads');$downloads.Add_Click({Action '/api/files/open-downloads'})
$startup=New-Object System.Windows.Forms.ToolStripMenuItem('Launch at login')
$startup.CheckOnClick=$false
try{$settings=$client.DownloadString("$base/api/settings")|ConvertFrom-Json;$startup.Checked=$settings.launchAtLogin}catch{}
$startup.Add_Click({$desired=-not $startup.Checked;Action '/api/settings' (ConvertTo-Json @{launchAtLogin=$desired} -Compress);try{$startup.Checked=($client.DownloadString("$base/api/settings")|ConvertFrom-Json).launchAtLogin}catch{}})
$null=$menu.Items.Add($startup)
$quit=$menu.Items.Add('Quit NearBind');$quit.Add_Click({Action '/api/app/quit';[System.Windows.Forms.Application]::ExitThread()})
$tray.ContextMenuStrip=$menu
$tray.Add_DoubleClick({Action '/api/window/open'})
$tray.Visible=$true
try{[System.Windows.Forms.Application]::Run()}finally{$tray.Visible=$false;$tray.Dispose();$client.Dispose();$menu.Dispose()}
