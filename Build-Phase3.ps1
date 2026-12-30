param([string]$SigningDirectory = 'E:\NearBind\phase-1\playstore\private-signing', [switch]$SkipAndroid)
$ErrorActionPreference='Stop'
$root=$PSScriptRoot
$artifacts=Join-Path $root 'artifacts'
New-Item -ItemType Directory -Force $artifacts | Out-Null
Push-Location (Join-Path $root 'desktop')
try { & cmd /c build.bat; if($LASTEXITCODE -ne 0){throw 'Desktop build failed'} }
finally { Pop-Location }
Copy-Item (Join-Path $root 'desktop\Nearbind-Setup-3.0.0.exe') $artifacts -Force
if(!$SkipAndroid){
 $secure=Import-Clixml (Join-Path $SigningDirectory 'password.dpapi.xml')
 $env:NEARBIND_UPLOAD_PASSWORD=(New-Object System.Net.NetworkCredential('', $secure)).Password
 $env:NEARBIND_UPLOAD_STORE=Join-Path $SigningDirectory 'nearbind-upload.jks'
 $env:ANDROID_HOME=Join-Path $env:LOCALAPPDATA 'Android\Sdk'
 Push-Location (Join-Path $root 'android')
 try {
  & .\gradlew.bat :app:assembleRelease :app:bundleRelease :app:lintRelease --console=plain
  if($LASTEXITCODE -ne 0){throw 'Android build or lint failed'}
  Copy-Item 'app\build\outputs\apk\release\app-release.apk' (Join-Path $artifacts 'Nearbind-Phase3-3.0.0.apk') -Force
  Copy-Item 'app\build\outputs\bundle\release\app-release.aab' (Join-Path $artifacts 'Nearbind-Phase3-3.0.0.aab') -Force
 } finally {Pop-Location;Remove-Item Env:NEARBIND_UPLOAD_PASSWORD,Env:NEARBIND_UPLOAD_STORE -ErrorAction SilentlyContinue}
}
$stage=Join-Path $root 'msix\stage'
New-Item -ItemType Directory -Force $stage | Out-Null
Copy-Item (Join-Path $root 'msix\AppxManifest.xml') $stage -Force
Copy-Item (Join-Path $root 'msix\Assets') $stage -Recurse -Force
foreach($name in @('NearBind.exe','icon.ico','clipboard_monitor.ps1','toast.ps1','native-notification.ps1','register-notification-app.ps1','uninstall.ps1','notch.ps1','media_control.ps1','tray.ps1')){
 Copy-Item (Join-Path $root "desktop\$name") $stage -Force
}
Copy-Item (Join-Path $root 'desktop\public') $stage -Recurse -Force
$sdk=Get-ChildItem 'E:\NearBind\phase-1\msix\tools\sdk' -Filter makeappx.exe -Recurse | Where-Object FullName -Match '\\x64\\' | Select-Object -First 1 -ExpandProperty FullName
if(!$sdk){throw 'Install the Windows SDK and configure the MakeAppx path in this script'}
& $sdk pack /d $stage /p (Join-Path $artifacts 'Nearbind-Phase3-Store-x64.msix') /o
if($LASTEXITCODE -ne 0){throw 'MSIX validation failed'}
Get-ChildItem $artifacts -File | Where-Object Name -ne "SHA256.json" | Get-FileHash -Algorithm SHA256 | Select-Object Hash,Path | ConvertTo-Json | Set-Content (Join-Path $artifacts 'SHA256.json')
