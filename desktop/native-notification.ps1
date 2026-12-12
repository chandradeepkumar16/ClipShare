param(
  [ValidateSet('show','remove')][string]$Action = 'show',
  [string]$AppName = 'App', [string]$Title = 'Notification', [string]$Body = '',
  [string]$Tag = '', [string]$Group = 'clipshare-notifications', [string]$IconPath = '',
  [string]$AppId = 'ClipShare.Desktop'
)
$ErrorActionPreference = 'Stop'
[void][Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime]
[void][Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType = WindowsRuntime]
$notifier = [Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier($AppId)
if ($Action -eq 'remove') {
  if ($Tag) { [Windows.UI.Notifications.ToastNotificationManager]::History.Remove($Tag, $Group, $AppId) }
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
