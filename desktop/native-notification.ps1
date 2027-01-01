param(
  [ValidateSet('show','remove')][string]$Action = 'show',
  [string]$AppName = 'App', [string]$Title = 'Notification', [string]$Body = '',
  [string]$Tag = '', [string]$Group = 'clipshare-notifications', [string]$IconPath = '',
  [string]$AppId = 'ClipShare.Desktop'
)
$ErrorActionPreference = 'Stop'
# Register under the interactive user's identity, including after an elevated install.
# A Start menu shortcut with an AppUserModelID is needed for unpackaged Win32 toasts.
if ($Action -eq 'show') {
  $shortcut = Join-Path ([Environment]::GetFolderPath('StartMenu')) 'Programs\Nearbind\Nearbind.lnk'
  $legacyShortcut = Join-Path ([Environment]::GetFolderPath('StartMenu')) 'Programs\Nearbind\Nearbind notifications.lnk'
  if (Test-Path -LiteralPath $legacyShortcut) { Remove-Item -LiteralPath $legacyShortcut -Force }
  $shell = New-Object -ComObject WScript.Shell
  $existing = $shell.CreateShortcut($shortcut)
  if ((Get-ItemPropertyValue -Path "HKCU:\Software\Classes\AppUserModelId\$AppId" -Name DisplayName -ErrorAction SilentlyContinue) -cne 'Nearbind' -or !(Test-Path -LiteralPath $shortcut) -or $existing.TargetPath -ne (Join-Path $PSScriptRoot 'NearBind.exe') -or !(Test-Path "HKCU:\Software\Classes\AppUserModelId\$AppId")) {
    New-Item -ItemType Directory -Force -Path (Split-Path $shortcut) | Out-Null
    $link = (New-Object -ComObject WScript.Shell).CreateShortcut($shortcut)
    $link.TargetPath = Join-Path $PSScriptRoot 'NearBind.exe'
    $link.Arguments = '--app-window'
    $link.IconLocation = Join-Path $PSScriptRoot 'icon.ico'
    $link.Save()
    & (Join-Path $PSScriptRoot 'register-notification-app.ps1') -Shortcut $shortcut -AppId $AppId -DisplayName 'Nearbind'
  }
}
[void][Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime]
[void][Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType = WindowsRuntime]
$notifier = [Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier($AppId)
if ($Action -eq 'remove') {
  if ($Tag) { [Windows.UI.Notifications.ToastNotificationManager]::History.Remove($Tag, $Group, $AppId) }
  else { [Windows.UI.Notifications.ToastNotificationManager]::History.RemoveGroup($Group, $AppId) }
  exit 0
}
function XmlEscape([string]$value) { return [System.Security.SecurityElement]::Escape($value) }
$lines = '<text>' + (XmlEscape $AppName) + '</text><text>' + (XmlEscape $Title) + '</text>'
if ($Body) { $lines += '<text>' + (XmlEscape $Body) + '</text>' }
$image = ''
if ($IconPath -and (Test-Path -LiteralPath $IconPath)) {
  $uri = [System.Uri]::new((Resolve-Path -LiteralPath $IconPath).Path).AbsoluteUri
  $image = '<image placement="appLogoOverride" hint-crop="circle" src="' + (XmlEscape $uri) + '" />'
}
$xml = [Windows.Data.Xml.Dom.XmlDocument]::new()
$xml.LoadXml('<toast><visual><binding template="ToastGeneric">' + $image + $lines + '</binding></visual></toast>')
$toast = [Windows.UI.Notifications.ToastNotification]::new($xml)
if ($Tag) { $toast.Tag = $Tag }
$toast.Group = $Group
$toast.ExpirationTime = [DateTimeOffset]::Now.AddDays(3)
$notifier.Show($toast)
