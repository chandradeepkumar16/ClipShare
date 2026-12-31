param([string]$NotchPath = (Join-Path $PSScriptRoot 'notch.ps1'))
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
$tokens = $null; $errors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($NotchPath, [ref]$tokens, [ref]$errors)
if ($errors.Count) { throw 'Notch PowerShell parsing failed' }
$assignment = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq '$xaml' }, $true)
$xaml = $assignment.Right.Expression.Value
$window = [System.Windows.Markup.XamlReader]::Parse($xaml)
$window.Opacity = 0
$window.Left = -10000
$window.Top = -10000
$window.Show()
$body = $window.FindName('ExpandedBody')
$expandedBody = $body
$script:W_EXPANDED = 664.0
$script:H_COLLAPSED = 34.0
$measureFunction = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Get-ExpandedNotchHeight' }, $true)
Invoke-Expression $measureFunction.Extent.Text
$shell = $window.FindName('NotchShell')
$body.Visibility = 'Visible'
$window.FindName('ExpandedHeader').Visibility = 'Visible'
$window.FindName('CollapsedHeader').Visibility = 'Collapsed'
$window.FindName('MediaTitleText').Text = 'A long media title that must stay within its own row'
$window.FindName('ExpandedCallTitle').Text = 'Phone call in progress'
$window.FindName('ExpandedCallSubtitle').Text = 'Caller name'
$window.FindName('ExpandedCallDuration').Text = 'Live call · 00:01:30'
$window.FindName('ExpandedCallEndBtn').Visibility = 'Visible'
$heights = @{}
foreach ($scenario in @('idle', 'notification', 'long-notification', 'call', 'call-timeline', 'all-banners', 'restored')) {
    $notification = $scenario -in @('notification', 'long-notification')
    $window.FindName('ExpandedNotificationBanner').Visibility = if ($notification) {'Visible'} else {'Collapsed'}
    $window.FindName('ExpandedNotificationSource').Text = 'Messages · Test phone'
    $window.FindName('ExpandedNotificationTitle').Text = 'Project chat'
    $window.FindName('ExpandedNotificationMessage').Text = if ($scenario -eq 'long-notification') { ('A long message line with Unicode café and extra details. ' * 80) } else { "Draft is ready.`nPlease review the blue folder." }
    $call = $scenario -in @('call','call-timeline','all-banners')
    $window.FindName('ExpandedCallBanner').Visibility = if ($call) {'Visible'} else {'Collapsed'}
    $window.FindName('ExpandedCallDuration').Visibility = if ($call) {'Visible'} else {'Collapsed'}
    $window.FindName('MediaTimelinePanel').Visibility = if ($scenario -in @('call-timeline','all-banners')) {'Visible'} else {'Collapsed'}
    foreach ($name in @('PendingScreenshotBanner','ExpandedTransferBanner')) {
        $window.FindName($name).Visibility = if ($scenario -eq 'all-banners') {'Visible'} else {'Collapsed'}
    }
    $window.UpdateLayout()
    $height = Get-ExpandedNotchHeight
    $heights[$scenario] = $height
    $shell.Width = 664; $shell.Height = $height; $window.Width = 664
    $window.Measure([System.Windows.Size]::new(664, $height))
    $window.Arrange([System.Windows.Rect]::new(0,0,664,$height)); $window.UpdateLayout()
    $volume = $window.FindName('VolSlider')
    $volumeBottom = $volume.TranslatePoint([System.Windows.Point]::new(0,$volume.ActualHeight), $body).Y
    if ($volumeBottom -gt $body.ActualHeight + 1) { throw "$scenario clips the volume controls" }
    if ($call) {
        $banner = $window.FindName('ExpandedCallBanner')
        $bannerBottom = $banner.TranslatePoint([System.Windows.Point]::new(0,$banner.ActualHeight), $body).Y
        $art = $window.FindName('MediaArtImage').Parent.Parent
        $mediaTop = $art.TranslatePoint([System.Windows.Point]::new(0,0), $body).Y
        if ($mediaTop -lt $bannerBottom) { throw "$scenario overlaps call and media" }
    }
    Write-Output "$scenario passed: height=$height volumeBottom=$([Math]::Round($volumeBottom))"
}
if ($heights['call'] -le $heights['idle']) { throw 'Call banner must grow the notch' }
if ($heights['notification'] -le $heights['idle']) { throw 'Notification message must grow the notch' }
if ($heights['long-notification'] -gt $heights['idle'] + 280) { throw 'Long notifications must scroll instead of exceeding the screen' }
if ($heights['call-timeline'] -le $heights['call']) { throw 'Timeline must grow the notch' }
if ($heights['idle'] -ne $heights['restored']) { throw 'Notch must shrink after banners disappear' }
foreach ($name in @('NotchTabPanel','AlertsTabPanel','CallsTabPanel','DevicesTabPanel','ExpandedCallBanner','ExpandedNotificationBanner','PendingScreenshotBanner','ExpandedTransferBanner')) {
    $window.FindName($name).Visibility = 'Collapsed'
}
$window.FindName('TrayTabPanel').Visibility = 'Visible'
$history = $window.FindName('TrayHistoryList')
$scroll = $window.FindName('TrayHistoryScroll')
$trayHeights = @{}
foreach ($count in @(0, 1, 12, 100)) {
    $history.Children.Clear()
    for ($i = 0; $i -lt $count; $i++) {
        $row = New-Object System.Windows.Controls.Border
        $row.Height = 42
        $history.Children.Add($row) | Out-Null
    }
    $window.UpdateLayout()
    $height = Get-ExpandedNotchHeight
    $trayHeights[$count] = $height
    $shell.Height = $height
    $window.Measure([System.Windows.Size]::new(664,$height))
    $window.Arrange([System.Windows.Rect]::new(0,0,664,$height)); $window.UpdateLayout()
    if ($scroll.ActualHeight -gt 169) { throw 'Transfer history exceeds Alerts viewport limit' }
    if ($count -ge 12) {
        if ($scroll.ScrollableHeight -le 0) { throw 'Transfer history must scroll' }
        $scroll.ScrollToEnd(); $window.UpdateLayout()
        if ($scroll.VerticalOffset -le 0) { throw 'Older transfers are inaccessible' }
    }
    Write-Output "tray-$count passed: height=$height scrollable=$($scroll.ScrollableHeight)"
}
if ($trayHeights[12] -ne $trayHeights[100]) { throw 'Tray grows as transfer history increases' }
$window.Close()
