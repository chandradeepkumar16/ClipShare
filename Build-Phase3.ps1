param([string]$SigningDirectory = 'E:\NearBind\phase-1\playstore\private-signing', [switch]$SkipAndroid, [switch]$AndroidOnly,
      [switch]$SkipTests, [string]$OutputDirectory)
$ErrorActionPreference='Stop'
if($AndroidOnly -and $SkipAndroid){throw 'AndroidOnly and SkipAndroid cannot be used together'}
$root=$PSScriptRoot
$artifacts=if($OutputDirectory){[IO.Path]::GetFullPath($OutputDirectory)}else{Join-Path $root 'artifacts'}
New-Item -ItemType Directory -Force $artifacts | Out-Null
if(!$AndroidOnly){
 Push-Location (Join-Path $root 'desktop')
 try { & cmd /c build.bat; if($LASTEXITCODE -ne 0){throw 'Desktop build failed'} }
 finally { Pop-Location }
 $desktopVersion=(Get-Content (Join-Path $root 'desktop\package.json') -Raw | ConvertFrom-Json).version
 Copy-Item (Join-Path $root "desktop\Nearbind-Setup-$desktopVersion.exe") $artifacts -Force
 Copy-Item (Join-Path $root 'desktop\NearBind.exe') $artifacts -Force
}
if(!$SkipAndroid){
 $androidConfig=Get-Content (Join-Path $root 'android\app\build.gradle.kts') -Raw
 $androidVersion=[regex]::Match($androidConfig, 'versionName\s*=\s*"([^"]+)"').Groups[1].Value
 if([string]::IsNullOrWhiteSpace($androidVersion)){throw 'Android versionName is missing'}
 $secure=Import-Clixml (Join-Path $SigningDirectory 'password.dpapi.xml')
 $env:NEARBIND_UPLOAD_PASSWORD=(New-Object System.Net.NetworkCredential('', $secure)).Password
 $env:NEARBIND_UPLOAD_STORE=Join-Path $SigningDirectory 'nearbind-upload.jks'
 $env:ANDROID_HOME=Join-Path $env:LOCALAPPDATA 'Android\Sdk'
 Push-Location (Join-Path $root 'android')
 try {
  $buildTasks=@(':app:assembleRelease', ':app:bundleRelease')
  if(!$SkipTests){$buildTasks+=@(':app:lintRelease', ':app:testReleaseUnitTest')}
  & .\gradlew.bat @buildTasks --console=plain
  if($LASTEXITCODE -ne 0){throw 'Android build or lint failed'}
  $apkSigner=Join-Path $env:ANDROID_HOME 'build-tools\35.0.0\apksigner.bat'
  if(!(Test-Path -LiteralPath $apkSigner)){throw 'Install Android build-tools 35.0.0 to verify the signed release APK'}
  & $apkSigner verify 'app\build\outputs\apk\release\app-release.apk'
  if($LASTEXITCODE -ne 0){throw 'APK signature verification failed; release artifacts were not copied'}
  Copy-Item 'app\build\outputs\apk\release\app-release.apk' (Join-Path $artifacts "Nearbind-Phase3-$androidVersion.apk") -Force
  Copy-Item 'app\build\outputs\bundle\release\app-release.aab' (Join-Path $artifacts "Nearbind-Phase3-$androidVersion.aab") -Force
 } finally {Pop-Location;Remove-Item Env:NEARBIND_UPLOAD_PASSWORD,Env:NEARBIND_UPLOAD_STORE -ErrorAction SilentlyContinue}
}
if($AndroidOnly){
 Get-ChildItem $artifacts -File | Where-Object Name -ne 'SHA256.json' | Get-FileHash -Algorithm SHA256 | Select-Object Hash,Path | ConvertTo-Json | Set-Content (Join-Path $artifacts 'SHA256.json')
 return
}
$stage=Join-Path $root 'msix\stage'
New-Item -ItemType Directory -Force $stage | Out-Null
Copy-Item (Join-Path $root 'msix\AppxManifest.xml') $stage -Force
Copy-Item (Join-Path $root 'msix\Assets') $stage -Recurse -Force
foreach($name in @('NearBind.exe','icon.ico','clipboard_monitor.ps1','toast.ps1','native-notification.ps1','register-notification-app.ps1','uninstall.ps1','notch.ps1','media_control.ps1','tray.ps1')){
 Copy-Item (Join-Path $root "desktop\$name") $stage -Force
}
Copy-Item (Join-Path $root 'desktop\public') $stage -Recurse -Force
Copy-Item (Join-Path $root 'desktop\browser-extension') $stage -Recurse -Force
$sdk=Get-ChildItem 'E:\NearBind\phase-1\msix\tools\sdk' -Filter makeappx.exe -Recurse | Where-Object FullName -Match '\\x64\\' | Select-Object -First 1 -ExpandProperty FullName
if(!$sdk){throw 'Install the Windows SDK and configure the MakeAppx path in this script'}
& $sdk pack /d $stage /p (Join-Path $artifacts 'Nearbind-Phase3-Store-x64.msix') /o
if($LASTEXITCODE -ne 0){throw 'MSIX validation failed'}
Get-ChildItem $artifacts -File | Where-Object Name -ne "SHA256.json" | Get-FileHash -Algorithm SHA256 | Select-Object Hash,Path | ConvertTo-Json | Set-Content (Join-Path $artifacts 'SHA256.json')
