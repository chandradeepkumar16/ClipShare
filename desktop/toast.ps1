param(
  [string]$Label = 'CLIPBOARD COPIED',
  [string]$Title = '',
  [string]$Body = '',
  [string]$GlyphHex = 'E794',
  [string]$ResolveUrl = '',
  [string]$ResolveId = '',
  [string]$SessionToken = '',
  [string]$AcceptLabel = 'Save',
  [string]$RejectLabel = 'Dismiss',
  [int]$Width = 400,
  [int]$Height = 96,
  [int]$DurationMs = 4000,
  [int]$Margin = 24,
  [string]$BodyFile = ''
)

$ErrorActionPreference = 'Stop'

$LogPath = Join-Path $env:TEMP 'clipshare_toast.log'
function Write-Log($m) { try { Add-Content -LiteralPath $LogPath -Value ("[{0}] {1}" -f (Get-Date -Format 'HH:mm:ss'), $m) } catch {} }

Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase

$glyph = [char][Convert]::ToInt32($GlyphHex, 16)

if ($BodyFile -ne '' -and (Test-Path -LiteralPath $BodyFile)) {
  try { $Body = Get-Content -LiteralPath $BodyFile -Raw } catch {}
}

$buttonPanel = ''
if ($ResolveUrl -ne '') {
  $buttonPanel = @"
        <Grid Grid.Row="1" Margin="0,14,0,0">
          <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
          </Grid.RowDefinitions>
          <Border Grid.Row="0" Height="1" Background="#EDF1F7" Margin="0,0,0,12"/>
          <StackPanel Grid.Row="1" Orientation="Horizontal" HorizontalAlignment="Right">
            <Button x:Name="DismissBtn" Content="$RejectLabel" Style="{StaticResource GhostBtn}"/>
            <Button x:Name="SaveBtn" Content="$AcceptLabel" Style="{StaticResource PrimaryBtn}" Margin="8,0,0,0"/>
          </StackPanel>
        </Grid>
"@
}

$xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent"
        Topmost="True" ShowInTaskbar="False" ResizeMode="NoResize" ShowActivated="False"
        SizeToContent="Height" Width="$Width"
        Title="ClipShare" WindowStartupLocation="Manual"
        FontFamily="Segoe UI" UseLayoutRounding="True" SnapsToDevicePixels="True">
  <Window.Resources>
    <Style x:Key="GhostBtn" TargetType="Button">
      <Setter Property="FontFamily" Value="Segoe UI"/>
      <Setter Property="FontSize" Value="12.5"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Foreground" Value="#334155"/>
      <Setter Property="Background" Value="#F8FAFC"/>
      <Setter Property="BorderBrush" Value="#E2E8F0"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Width" Value="96"/>
      <Setter Property="Height" Value="34"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}"
                    BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="9">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="bd" Property="Background" Value="#EEF2F7"/>
              </Trigger>
              <Trigger Property="IsPressed" Value="True">
                <Setter TargetName="bd" Property="Opacity" Value="0.75"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="PrimaryBtn" TargetType="Button">
      <Setter Property="FontFamily" Value="Segoe UI"/>
      <Setter Property="FontSize" Value="12.5"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Foreground" Value="White"/>
      <Setter Property="Background" Value="#6366F1"/>
      <Setter Property="BorderBrush" Value="#6366F1"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Width" Value="96"/>
      <Setter Property="Height" Value="34"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}"
                    BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="9">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="bd" Property="Background" Value="#4F46E5"/>
              </Trigger>
              <Trigger Property="IsPressed" Value="True">
                <Setter TargetName="bd" Property="Opacity" Value="0.82"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
  </Window.Resources>
$escLabel = [System.Security.SecurityElement]::Escape([string]$Label)
$escTitle = [System.Security.SecurityElement]::Escape([string]$Title)
$escBody = [System.Security.SecurityElement]::Escape([string]$Body)

$xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent"
        Topmost="True" ShowInTaskbar="False" ShowActivated="False"
        Width="$Width" SizeToContent="Height" ResizeMode="NoResize">
  <Border x:Name="Card" Background="#EC0E1016" CornerRadius="16" BorderBrush="#26FFFFFF" BorderThickness="1"
          Margin="18" Padding="16,14,16,14" RenderTransformOrigin="0.5,1">
    <Border.RenderTransform>
      <TranslateTransform x:Name="CardShift" Y="26"/>
    </Border.RenderTransform>
    <Border.Effect>
      <DropShadowEffect Color="#000000" BlurRadius="32" ShadowDepth="6" Opacity="0.58"/>
    </Border.Effect>
    <Grid>
      <Grid.RowDefinitions>
        <RowDefinition Height="Auto"/>
        <RowDefinition Height="Auto"/>
      </Grid.RowDefinitions>
      <Grid Grid.Row="0">
        <Grid.ColumnDefinitions>
          <ColumnDefinition Width="Auto"/>
          <ColumnDefinition Width="*"/>
        </Grid.ColumnDefinitions>
        <Border Grid.Column="0" Width="36" Height="36" CornerRadius="10" Background="#0A84FF">
          <Border.Effect>
            <DropShadowEffect Color="#0A84FF" BlurRadius="12" ShadowDepth="0" Opacity="0.45"/>
          </Border.Effect>
          <TextBlock Text="$glyph" FontFamily="Segoe MDL2 Assets" FontSize="17" Foreground="White"
                     HorizontalAlignment="Center" VerticalAlignment="Center"/>
        </Border>
        <StackPanel Grid.Column="1" Margin="12,0,0,0" VerticalAlignment="Center">
          <TextBlock Text="$escLabel" FontSize="10" FontWeight="Bold" Foreground="#35D6E8" Margin="0,0,0,2"/>
          <TextBlock Text="$escTitle" FontSize="14" FontWeight="SemiBold" Foreground="#F5F5F7"
                     TextTrimming="CharacterEllipsis"/>
          <TextBlock Text="$escBody" FontSize="12" Foreground="#A1A1AA" TextWrapping="Wrap"
                     TextTrimming="CharacterEllipsis" Margin="0,2,0,0"/>
        </StackPanel>
      </Grid>
      $buttonPanel
    </Grid>
  </Border>
</Window>
"@

$stream = New-Object System.IO.MemoryStream
$bytes = [System.Text.Encoding]::UTF8.GetBytes($xaml)
$stream.Write($bytes, 0, $bytes.Length)
$stream.Position = 0
$window = [Windows.Markup.XamlReader]::Load($stream)

function Close-Toast {
  param($win)
  if ($null -eq $win) { return }
  try {
    $card = $win.FindName('Card')
    if ($card -ne $null) {
      $cardOp = New-Object System.Windows.Media.Animation.DoubleAnimation
      $cardOp.From = $card.Opacity
      $cardOp.To = 0
      $cardOp.Duration = [TimeSpan]::FromMilliseconds(140)
      $cardOp.Add_Completed({ try { $win.Close() | Out-Null } catch {} }.GetNewClosure())
      $card.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $cardOp)
    } else {
      $win.Close() | Out-Null
    }
  } catch {
    try { $win.Close() } catch {}
  }
}

$script:toastWin = $window
$script:toastTimer = $null

$window.Add_Loaded({
  try {
    $win = $script:toastWin
    $wa = [System.Windows.SystemParameters]::WorkArea
    $win.Left = $wa.Right - $win.Width - 24
    $win.Top = $wa.Bottom - $win.Height - 24
    # Clamp to work area so the toast is never clipped by screen edges
    if ($win.Left -lt 0) { $win.Left = 0 }
    if ($win.Top -lt 0) { $win.Top = 0 }
    if ($win.Left + $win.Width -gt $wa.Right) { $win.Left = $wa.Right - $win.Width }
    if ($win.Top + $win.Height -gt $wa.Bottom) { $win.Top = $wa.Bottom - $win.Height }
    $win.Opacity = 1

    $card = $win.FindName('Card')
    if ($card -ne $null) {
      $card.Opacity = 0
      $shift = $win.FindName('CardShift')
      $shiftY = New-Object System.Windows.Media.Animation.DoubleAnimation
      $shiftY.From = 26
      $shiftY.To = 0
      $shiftY.Duration = [TimeSpan]::FromMilliseconds(260)
      $ease = New-Object System.Windows.Media.Animation.CubicEase
      $ease.EasingMode = [System.Windows.Media.Animation.EasingMode]::EaseOut
      $shiftY.EasingFunction = $ease
      $shift.BeginAnimation([System.Windows.Media.TranslateTransform]::YProperty, $shiftY)

      $cardOp = New-Object System.Windows.Media.Animation.DoubleAnimation
      $cardOp.From = 0
      $cardOp.To = 1
      $cardOp.Duration = [TimeSpan]::FromMilliseconds(200)
      $card.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $cardOp)
    }

    $script:toastTimer = New-Object System.Windows.Threading.DispatcherTimer
    $script:toastTimer.Interval = [TimeSpan]::FromMilliseconds($DurationMs)
    $script:toastTimer.Add_Tick({
      $script:toastTimer.Stop()
      Close-Toast $script:toastWin
    })
    $script:toastTimer.Start()
  } catch {
    Write-Log ("ERROR: " + $_.Exception.Message)
  }
})

if ($ResolveUrl -ne '') {
  $save = $window.FindName('SaveBtn')
  $dismiss = $window.FindName('DismissBtn')
  if ($save -ne $null) {
    $save.Add_Click({
      try {
        $payload = @{ id = $ResolveId; accept = $true } | ConvertTo-Json -Compress
        Invoke-RestMethod -Uri $ResolveUrl -Method Post -ContentType 'application/json' -Headers @{ 'X-ClipShare-Session' = $SessionToken } -Body $payload | Out-Null
      } catch {}
      Close-Toast $script:toastWin
    })
  }
  if ($dismiss -ne $null) {
    $dismiss.Add_Click({
      try {
        $payload = @{ id = $ResolveId; accept = $false } | ConvertTo-Json -Compress
        Invoke-RestMethod -Uri $ResolveUrl -Method Post -ContentType 'application/json' -Headers @{ 'X-ClipShare-Session' = $SessionToken } -Body $payload | Out-Null
      } catch {}
      Close-Toast $script:toastWin
    })
  }
}

$window.Show()
[System.Windows.Threading.Dispatcher]::Run()
