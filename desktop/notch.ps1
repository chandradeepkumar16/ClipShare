Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase
Add-Type -AssemblyName System.Windows.Forms

# Embedded Native Fast CoreAudio Volume Controller (0ms In-Process latency)
$audioHelperCode = @'
using System;
using System.Runtime.InteropServices;

public class FastAudio {
    [ComImport]
    [Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")]
    internal class MMDeviceEnumerator {}

    [Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IMMDeviceEnumerator {
        int NotImpl1();
        [PreserveSig] int GetDefaultAudioEndpoint(int dataFlow, int role, out IMMDevice ppDevice);
    }

    [Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IMMDevice {
        [PreserveSig] int Activate(ref Guid iid, int dwClsCtx, IntPtr pActivationParams, [MarshalAs(UnmanagedType.IUnknown)] out object ppInterface);
    }

    [Guid("5CDF2C82-841E-4546-9722-0CF74078229A"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IAudioEndpointVolume {
        int NotImpl1();
        int NotImpl2();
        int NotImpl3();
        int NotImpl4();
        [PreserveSig] int SetMasterVolumeLevelScalar(float fLevel, ref Guid pguidEventContext);
        int NotImpl5();
        [PreserveSig] int GetMasterVolumeLevelScalar(out float pfLevel);
    }

    private static IAudioEndpointVolume _cachedVol = null;

    private static IAudioEndpointVolume GetVolInterface() {
        if (_cachedVol != null) return _cachedVol;
        try {
            var enumerator = (IMMDeviceEnumerator)(new MMDeviceEnumerator());
            IMMDevice dev;
            if (enumerator.GetDefaultAudioEndpoint(0, 1, out dev) != 0) return null;
            var iid = typeof(IAudioEndpointVolume).GUID;
            object o;
            dev.Activate(ref iid, 23, IntPtr.Zero, out o);
            _cachedVol = (IAudioEndpointVolume)o;
            return _cachedVol;
        } catch { return null; }
    }

    public static float GetMasterVolume() {
        try {
            var v = GetVolInterface();
            if (v == null) return 0.5f;
            float val;
            v.GetMasterVolumeLevelScalar(out val);
            return val;
        } catch { return 0.5f; }
    }

    public static void SetMasterVolume(float scalar) {
        try {
            var v = GetVolInterface();
            if (v == null) return;
            if (scalar < 0.0f) scalar = 0.0f;
            if (scalar > 1.0f) scalar = 1.0f;
            Guid ctx = Guid.Empty;
            v.SetMasterVolumeLevelScalar(scalar, ref ctx);
        } catch {}
    }
}

public class WinAreaHelper {
    [StructLayout(LayoutKind.Sequential)]
    public struct RECT {
        public int Left;
        public int Top;
        public int Right;
        public int Bottom;
    }

    [DllImport("user32.dll", SetLastError = true)]
    public static extern bool SystemParametersInfo(uint uiAction, uint uiParam, ref RECT pvParam, uint fWinIni);

    public const uint SPI_GETWORKAREA = 0x0030;
    public const uint SPI_SETWORKAREA = 0x002F;
    public const uint SPIF_SENDCHANGE = 0x0002;

    public static RECT GetWorkArea() {
        RECT r = new RECT();
        SystemParametersInfo(SPI_GETWORKAREA, 0, ref r, 0);
        return r;
    }

    public static void SetTopInset(int insetPx) {
        try {
            RECT r = GetWorkArea();
            r.Top = insetPx;
            SystemParametersInfo(SPI_SETWORKAREA, 0, ref r, SPIF_SENDCHANGE);
        } catch {}
    }

    public static void ResetWorkArea() {
        try {
            RECT r = GetWorkArea();
            r.Top = 0;
            SystemParametersInfo(SPI_SETWORKAREA, 0, ref r, SPIF_SENDCHANGE);
        } catch {}
    }
}
'@
if (-not ([System.Management.Automation.PSTypeName]'FastAudio').Type) {
    Add-Type -TypeDefinition $audioHelperCode
}

$xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent"
        Topmost="True" ShowInTaskbar="False" ResizeMode="NoResize"
        Width="540" SizeToContent="Height" Title="ClipShare Dynamic Notch"
        WindowStartupLocation="Manual" UseLayoutRounding="True">
  <Grid HorizontalAlignment="Center" VerticalAlignment="Top">
    <!-- Top Notch Pill with Apple Glass Glow Effect -->
    <Border x:Name="NotchPill" Background="#05070D" CornerRadius="0,0,12,12"
            BorderBrush="#440A84FF" BorderThickness="1,0,1,1"
            Padding="8,1,8,3" Cursor="Hand" SnapsToDevicePixels="True" ToolTip="Click to hide notch temporarily (30s)">
      <Border.Effect>
        <DropShadowEffect BlurRadius="12" ShadowDepth="1" Opacity="0.7" Color="#0A84FF"/>
      </Border.Effect>
      <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
        <Ellipse Width="6" Height="6" Fill="#30D158" Margin="0,0,5,0">
          <Ellipse.Effect>
            <DropShadowEffect BlurRadius="6" ShadowDepth="0" Color="#30D158" Opacity="0.9"/>
          </Ellipse.Effect>
        </Ellipse>
        <TextBlock Text="ClipShare" Foreground="#E5E7EB" FontSize="10" FontWeight="SemiBold" VerticalAlignment="Center"/>
        <Border Background="#1A0A84FF" CornerRadius="8" Padding="5,1" Margin="5,0,0,0">
          <TextBlock x:Name="PeerText" Text="Connected" Foreground="#0A84FF" FontSize="8.5" FontWeight="SemiBold"/>
        </Border>
        <Border x:Name="NotchMediaBadge" Background="#1A30D158" CornerRadius="8" Padding="5,1" Margin="5,0,0,0" Visibility="Collapsed">
          <TextBlock x:Name="NotchMediaTitle" Text="Playing" Foreground="#30D158" FontSize="8.5" FontWeight="SemiBold"/>
        </Border>
      </StackPanel>
    </Border>

    <!-- Expanded Flyout (Slim, compact height, 60fps responsiveness) -->
    <Border x:Name="ExpandedFlyout" Visibility="Collapsed" Margin="0,18,0,0"
            Background="#0C0D14" CornerRadius="18" BorderBrush="#330A84FF" BorderThickness="1"
            Width="500" Padding="14" SnapsToDevicePixels="True" Opacity="0" RenderTransformOrigin="0.5,0"
            RenderOptions.BitmapScalingMode="HighQuality" RenderOptions.ClearTypeHint="Enabled">
      <Border.RenderTransform>
        <TransformGroup>
          <ScaleTransform x:Name="FlyoutScale" ScaleX="0.94" ScaleY="0.90"/>
          <TranslateTransform x:Name="FlyoutTranslate" Y="-10"/>
        </TransformGroup>
      </Border.RenderTransform>
      <Border.Effect>
        <DropShadowEffect BlurRadius="24" ShadowDepth="4" Opacity="0.65" Color="#0A84FF"/>
      </Border.Effect>
      <StackPanel>
        <!-- Header -->
        <DockPanel Margin="0,0,0,8">
          <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
            <TextBlock Text="DYNAMIC NOTCH" Foreground="#86868B" FontSize="9.5" FontWeight="Bold"/>
            <Border Background="#14FFFFFF" CornerRadius="6" Padding="6,1" Margin="8,0,0,0">
              <TextBlock x:Name="StatusBadge" Text="Ready" Foreground="#30D158" FontSize="9" FontWeight="SemiBold"/>
            </Border>
          </StackPanel>
          <TextBlock Text="Auto-hides on leave" Foreground="#52525B" FontSize="9" HorizontalAlignment="Right" VerticalAlignment="Center"/>
        </DockPanel>

        <!-- Media Island Controller Bar -->
        <Border x:Name="MediaFlyoutCard" Background="#141520" CornerRadius="12" Padding="10" Margin="0,0,0,8" BorderBrush="#330A84FF" BorderThickness="1" Visibility="Collapsed">
          <StackPanel>
            <Grid>
              <Grid.ColumnDefinitions>
                <ColumnDefinition Width="34"/>
                <ColumnDefinition Width="*"/>
                <ColumnDefinition Width="Auto"/>
              </Grid.ColumnDefinitions>
              <!-- Media Art Icon -->
              <Border Grid.Column="0" Width="30" Height="30" CornerRadius="8" Background="#1A0A84FF" BorderBrush="#330A84FF" BorderThickness="1" HorizontalAlignment="Left">
                <TextBlock Text="M" FontSize="14" FontWeight="Bold" Foreground="#0A84FF" HorizontalAlignment="Center" VerticalAlignment="Center"/>
              </Border>
              <!-- Media Meta -->
              <StackPanel Grid.Column="1" VerticalAlignment="Center" Margin="8,0,8,0">
                <TextBlock x:Name="FlyoutMediaTitle" Text="Active Media" Foreground="#FFFFFF" FontSize="12" FontWeight="Bold" TextTrimming="CharacterEllipsis"/>
                <TextBlock x:Name="FlyoutMediaArtist" Text="Windows Audio" Foreground="#86868B" FontSize="10" TextTrimming="CharacterEllipsis" Margin="0,1,0,0"/>
              </StackPanel>
              <!-- Controls (-10s, Play/Pause, +10s) -->
              <StackPanel Grid.Column="2" Orientation="Horizontal" VerticalAlignment="Center">
                <Button x:Name="MediaPrevBtn" Content="-10s" Width="38" Height="28" Background="#1FFFFFFF" Foreground="#FFFFFF" BorderThickness="0" Cursor="Hand" Margin="0,0,4,0" FontSize="10.5" FontWeight="Bold" ToolTip="Rewind 10 Seconds">
                  <Button.Resources><Style TargetType="Border"><Setter Property="CornerRadius" Value="8"/></Style></Button.Resources>
                </Button>
                <Button x:Name="MediaPlayBtn" Width="32" Height="28" Background="#0A84FF" BorderThickness="0" Cursor="Hand" Margin="0,0,4,0" ToolTip="Play / Pause">
                  <Button.Resources><Style TargetType="Border"><Setter Property="CornerRadius" Value="8"/></Style></Button.Resources>
                  <Grid Width="12" Height="12">
                    <Rectangle x:Name="PauseBar1" Width="3" Height="10" Fill="#FFFFFF" HorizontalAlignment="Left" RadiusX="1" RadiusY="1"/>
                    <Rectangle x:Name="PauseBar2" Width="3" Height="10" Fill="#FFFFFF" HorizontalAlignment="Right" RadiusX="1" RadiusY="1"/>
                    <Polygon x:Name="PlayTriangle" Points="2,0 10,5 2,10" Fill="#FFFFFF" Visibility="Collapsed"/>
                  </Grid>
                </Button>
                <Button x:Name="MediaNextBtn" Content="+10s" Width="38" Height="28" Background="#1FFFFFFF" Foreground="#FFFFFF" BorderThickness="0" Cursor="Hand" FontSize="10.5" FontWeight="Bold" ToolTip="Forward 10 Seconds">
                  <Button.Resources><Style TargetType="Border"><Setter Property="CornerRadius" Value="8"/></Style></Button.Resources>
                </Button>
              </StackPanel>
            </Grid>

            <!-- Instant 60fps Direct Hardware Volume Slider -->
            <Grid Margin="0,8,0,0">
              <Grid.ColumnDefinitions>
                <ColumnDefinition Width="20"/>
                <ColumnDefinition Width="*"/>
                <ColumnDefinition Width="38"/>
              </Grid.ColumnDefinitions>
              <TextBlock Text="VOL" FontSize="9" FontWeight="Bold" Foreground="#86868B" VerticalAlignment="Center" Grid.Column="0"/>
              <Slider x:Name="VolSlider" Grid.Column="1" Minimum="0" Maximum="100" Value="50" Margin="8,0,8,0" VerticalAlignment="Center" Cursor="Hand" IsMoveToPointEnabled="True"/>
              <TextBlock x:Name="VolPercentText" Text="50%" FontSize="10" FontWeight="SemiBold" Foreground="#38BDF8" VerticalAlignment="Center" HorizontalAlignment="Right" Grid.Column="2"/>
            </Grid>
          </StackPanel>
        </Border>

        <!-- Live Clipboard Text Bar (Scrollable with max height) -->
        <Border Background="#141520" CornerRadius="10" Padding="10,6" Margin="0,0,0,8" BorderBrush="#1FFFFFFF" BorderThickness="1" MaxHeight="68">
          <DockPanel>
            <TextBlock Text="CLIP:" Foreground="#636366" FontSize="9" FontWeight="Bold" VerticalAlignment="Top" Margin="0,1,6,0"/>
            <ScrollViewer VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">
              <TextBlock x:Name="ClipPreview" Text="No copied text yet." Foreground="#F5F5F7" FontSize="11" TextWrapping="Wrap" LineHeight="15"/>
            </ScrollViewer>
          </DockPanel>
        </Border>

        <!-- Quick Action Bar (Sync to Phone, Send File, Open Full Dashboard) -->
        <Grid>
          <Grid.ColumnDefinitions>
            <ColumnDefinition Width="*"/>
            <ColumnDefinition Width="6"/>
            <ColumnDefinition Width="*"/>
            <ColumnDefinition Width="6"/>
            <ColumnDefinition Width="1.1*"/>
            <ColumnDefinition Width="6"/>
            <ColumnDefinition Width="52"/>
          </Grid.ColumnDefinitions>

          <Button x:Name="SendAllBtn" Content="Sync Clip" Grid.Column="0" Height="30" Background="#161824" Foreground="#0A84FF"
                  BorderThickness="1" BorderBrush="#400A84FF" Cursor="Hand" FontWeight="SemiBold" FontSize="10.5">
            <Button.Resources><Style TargetType="Border"><Setter Property="CornerRadius" Value="8"/></Style></Button.Resources>
          </Button>

          <Button x:Name="SendFileBtn" Content="Send File" Grid.Column="2" Height="30" Background="#161824" Foreground="#30D158"
                  BorderThickness="1" BorderBrush="#4030D158" Cursor="Hand" FontWeight="SemiBold" FontSize="10.5">
            <Button.Resources><Style TargetType="Border"><Setter Property="CornerRadius" Value="8"/></Style></Button.Resources>
          </Button>

          <Button x:Name="OpenAppBtn" Content="Dashboard" Grid.Column="4" Height="30" Background="#0A84FF" Foreground="#FFFFFF" ToolTip="Open Full Dashboard"
                  BorderThickness="0" Cursor="Hand" FontWeight="Bold" FontSize="10.5">
            <Button.Resources><Style TargetType="Border"><Setter Property="CornerRadius" Value="8"/></Style></Button.Resources>
          </Button>

          <Button x:Name="CloseAppBtn" Content="Quit" Grid.Column="6" Height="30" Background="#26FF453A" Foreground="#FF453A"
                  BorderThickness="1" BorderBrush="#4DFF453A" Cursor="Hand" FontWeight="Bold" FontSize="10.5" ToolTip="Quit ClipShare">
            <Button.Resources><Style TargetType="Border"><Setter Property="CornerRadius" Value="8"/></Style></Button.Resources>
          </Button>
        </Grid>
      </StackPanel>
    </Border>
  </Grid>
</Window>
"@

$reader = [System.Xml.XmlReader]::Create([System.IO.StringReader]::new($xaml))
$win = [System.Windows.Markup.XamlReader]::Load($reader)

$notchPill = $win.FindName("NotchPill")
$expandedFlyout = $win.FindName("ExpandedFlyout")
$flyoutScale = $win.FindName("FlyoutScale")
$flyoutTranslate = $win.FindName("FlyoutTranslate")
$openAppBtn = $win.FindName("OpenAppBtn")
$closeAppBtn = $win.FindName("CloseAppBtn")
$sendFileBtn = $win.FindName("SendFileBtn")
$sendAllBtn = $win.FindName("SendAllBtn")
$clipPreview = $win.FindName("ClipPreview")
$peerText = $win.FindName("PeerText")
$statusBadge = $win.FindName("StatusBadge")

$notchMediaBadge = $win.FindName("NotchMediaBadge")
$notchMediaTitle = $win.FindName("NotchMediaTitle")
$mediaFlyoutCard = $win.FindName("MediaFlyoutCard")
$flyoutMediaTitle = $win.FindName("FlyoutMediaTitle")
$flyoutMediaArtist = $win.FindName("FlyoutMediaArtist")
$mediaPlayBtn = $win.FindName("MediaPlayBtn")
$mediaPrevBtn = $win.FindName("MediaPrevBtn")
$mediaNextBtn = $win.FindName("MediaNextBtn")
$pauseBar1 = $win.FindName("PauseBar1")
$pauseBar2 = $win.FindName("PauseBar2")
$playTriangle = $win.FindName("PlayTriangle")
$volSlider = $win.FindName("VolSlider")
$volPercentText = $win.FindName("VolPercentText")

$win.Add_Loaded({
    $win.Left = ([System.Windows.SystemParameters]::PrimaryScreenWidth - $win.Width) / 2
    $win.Top = 0
    # Reserve top bezel for the notch (MacBook notch behavior: windows maximize below the notch)
    [WinAreaHelper]::SetTopInset(24)
})

$script:isMediaPlaying = $false
$script:isUserAdjustingVol = $false

function UpdatePlayPauseUI($isPlaying) {
    if ($isPlaying) {
        $pauseBar1.Visibility = [System.Windows.Visibility]::Visible
        $pauseBar2.Visibility = [System.Windows.Visibility]::Visible
        $playTriangle.Visibility = [System.Windows.Visibility]::Collapsed
    } else {
        $pauseBar1.Visibility = [System.Windows.Visibility]::Collapsed
        $pauseBar2.Visibility = [System.Windows.Visibility]::Collapsed
        $playTriangle.Visibility = [System.Windows.Visibility]::Visible
    }
}

# Initial hardware volume query
$initVol = [int]([Math]::Round([FastAudio]::GetMasterVolume() * 100))
$volSlider.Value = $initVol
$volPercentText.Text = "$initVol%"

$refreshData = {
    try {
        $wc = New-Object System.Net.WebClient
        $wc.Encoding = [System.Text.Encoding]::UTF8

        # 1. Fetch live media state from ClipShare server
        try {
            $mediaJson = $wc.DownloadString("http://127.0.0.1:52520/api/media") | ConvertFrom-Json
            if ($mediaJson -and $mediaJson.hasMedia -and $mediaJson.title) {
                $mediaFlyoutCard.Visibility = [System.Windows.Visibility]::Visible
                $notchMediaBadge.Visibility = [System.Windows.Visibility]::Visible
                $flyoutMediaTitle.Text = [string]$mediaJson.title
                $flyoutMediaArtist.Text = if ($mediaJson.artist) { [string]$mediaJson.artist } else { [string]$mediaJson.app }
                $script:isMediaPlaying = [bool]$mediaJson.playing
                UpdatePlayPauseUI $script:isMediaPlaying
                $notchMediaTitle.Text = if ($script:isMediaPlaying) { [string]$mediaJson.title } else { "Paused" }
            } else {
                $mediaFlyoutCard.Visibility = [System.Windows.Visibility]::Collapsed
                $notchMediaBadge.Visibility = [System.Windows.Visibility]::Collapsed
            }
        } catch {
            $mediaFlyoutCard.Visibility = [System.Windows.Visibility]::Collapsed
            $notchMediaBadge.Visibility = [System.Windows.Visibility]::Collapsed
        }

        # 2. Sync volume from hardware if user is not dragging
        if (-not $script:isUserAdjustingVol) {
            $curVol = [int]([Math]::Round([FastAudio]::GetMasterVolume() * 100))
            if ([Math]::Abs($volSlider.Value - $curVol) -gt 2) {
                $volSlider.Value = $curVol
                $volPercentText.Text = "$curVol%"
            }
        }

        # 3. Clipboard preview
        try {
            $pcJson = $wc.DownloadString("http://127.0.0.1:52520/api/pc-clipboard") | ConvertFrom-Json
            if ($pcJson.text -and $pcJson.text.Trim() -ne "") {
                $clipPreview.Text = [string]$pcJson.text
            }
        } catch {}

        # 4. Device count & list
        try {
            $script:connectedDevices = @($wc.DownloadString("http://127.0.0.1:52520/api/devices") | ConvertFrom-Json)
            $peerText.Text = "$($script:connectedDevices.Count) connected"
            if ($script:connectedDevices.Count -gt 0) {
                $script:activeDeviceName = $script:connectedDevices[0].name
                $script:activeDeviceIp = $script:connectedDevices[0].address
            } else {
                $script:activeDeviceName = ""
                $script:activeDeviceIp = ""
            }
        } catch {}
    } catch {}
}

# Low-overhead timer (runs every 2.5s)
$timer = New-Object System.Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromSeconds(2.5)
$timer.Add_Tick({ & $refreshData })
$timer.Start()

# Liquid Dynamic Island Fluid Curves (iOS CoreAnimation Cubic EaseInOut)
$easeOpen = New-Object System.Windows.Media.Animation.CubicEase
$easeOpen.EasingMode = [System.Windows.Media.Animation.EasingMode]::EaseOut

$easeClose = New-Object System.Windows.Media.Animation.CubicEase
$easeClose.EasingMode = [System.Windows.Media.Animation.EasingMode]::EaseInOut

$script:isFlyoutExpanded = $false

$expandFlyoutAnim = {
    if ($script:isFlyoutExpanded) { return }
    $script:isFlyoutExpanded = $true
    $expandedFlyout.Visibility = [System.Windows.Visibility]::Visible

    $dur = [TimeSpan]::FromMilliseconds(320)

    $animFade = New-Object System.Windows.Media.Animation.DoubleAnimation(0.0, 1.0, [TimeSpan]::FromMilliseconds(220))
    $animScaleX = New-Object System.Windows.Media.Animation.DoubleAnimation(0.94, 1.0, $dur)
    $animScaleY = New-Object System.Windows.Media.Animation.DoubleAnimation(0.90, 1.0, $dur)
    $animTransY = New-Object System.Windows.Media.Animation.DoubleAnimation(-10.0, 0.0, $dur)

    $animFade.EasingFunction = $easeOpen
    $animScaleX.EasingFunction = $easeOpen
    $animScaleY.EasingFunction = $easeOpen
    $animTransY.EasingFunction = $easeOpen

    $expandedFlyout.BeginAnimation([System.Windows.Controls.Border]::OpacityProperty, $animFade)
    $flyoutScale.BeginAnimation([System.Windows.Media.ScaleTransform]::ScaleXProperty, $animScaleX)
    $flyoutScale.BeginAnimation([System.Windows.Media.ScaleTransform]::ScaleYProperty, $animScaleY)
    $flyoutTranslate.BeginAnimation([System.Windows.Media.TranslateTransform]::YProperty, $animTransY)

    # Safe asynchronous background refresh without ThreadPool cross-thread CLR crashes
    $wcRefresh = New-Object System.Net.WebClient
    $wcRefresh.Encoding = [System.Text.Encoding]::UTF8
    $wcRefresh.Add_DownloadStringCompleted({
        param($s, $e)
        if (-not $e.Error -and $e.Result) {
            try {
                $m = $e.Result | ConvertFrom-Json
                if ($m -and $m.hasMedia -and $m.title) {
                    $mediaFlyoutCard.Visibility = [System.Windows.Visibility]::Visible
                    $notchMediaBadge.Visibility = [System.Windows.Visibility]::Visible
                    $flyoutMediaTitle.Text = [string]$m.title
                    $flyoutMediaArtist.Text = if ($m.artist) { [string]$m.artist } else { [string]$m.app }
                    $script:isMediaPlaying = [bool]$m.playing
                    UpdatePlayPauseUI $script:isMediaPlaying
                    $notchMediaTitle.Text = if ($script:isMediaPlaying) { [string]$m.title } else { "Paused" }
                }
            } catch {}
        }
    })
    try {
        $wcRefresh.DownloadStringAsync([Uri]"http://127.0.0.1:52520/api/media")
    } catch {}
}

$collapseFlyoutAnim = {
    if (-not $script:isFlyoutExpanded) { return }
    $script:isFlyoutExpanded = $false

    $dur = [TimeSpan]::FromMilliseconds(240)

    $animFade = New-Object System.Windows.Media.Animation.DoubleAnimation(1.0, 0.0, [TimeSpan]::FromMilliseconds(190))
    $animScaleX = New-Object System.Windows.Media.Animation.DoubleAnimation(1.0, 0.94, $dur)
    $animScaleY = New-Object System.Windows.Media.Animation.DoubleAnimation(1.0, 0.90, $dur)
    $animTransY = New-Object System.Windows.Media.Animation.DoubleAnimation(0.0, -10.0, $dur)

    $animFade.EasingFunction = $easeClose
    $animScaleX.EasingFunction = $easeClose
    $animScaleY.EasingFunction = $easeClose
    $animTransY.EasingFunction = $easeClose

    $animFade.Add_Completed({
        if (-not $script:isFlyoutExpanded) {
            $expandedFlyout.Visibility = [System.Windows.Visibility]::Collapsed
            $statusBadge.Text = "Ready"
        }
    })

    $expandedFlyout.BeginAnimation([System.Windows.Controls.Border]::OpacityProperty, $animFade)
    $flyoutScale.BeginAnimation([System.Windows.Media.ScaleTransform]::ScaleXProperty, $animScaleX)
    $flyoutScale.BeginAnimation([System.Windows.Media.ScaleTransform]::ScaleYProperty, $animScaleY)
    $flyoutTranslate.BeginAnimation([System.Windows.Media.TranslateTransform]::YProperty, $animTransY)
}

$notchPill.Add_MouseEnter({
    & $expandFlyoutAnim
})

# Quick click or right-click to tuck/hide notch away for 30 seconds when accessing browser tabs underneath
$notchPill.Add_MouseRightButtonUp({
    $win.Opacity = 0.05
    $timerTuck = New-Object System.Windows.Threading.DispatcherTimer
    $timerTuck.Interval = [TimeSpan]::FromSeconds(25)
    $timerTuck.Add_Tick({
        $win.Opacity = 1.0
        $timerTuck.Stop()
    })
    $timerTuck.Start()
})

$win.Add_MouseLeave({
    & $collapseFlyoutAnim
})

# Direct Media Controls (Async HTTP to keep UI 100% responsive without crossing threading boundaries)
$sendMediaCmd = {
    param([string]$act)
    try {
        $req = [System.Net.WebRequest]::Create("http://127.0.0.1:52520/api/media/control")
        $req.Method = "POST"
        $req.ContentType = "application/json"
        $req.Timeout = 2000
        $data = [System.Text.Encoding]::UTF8.GetBytes("{`"action`":`"$act`"}")
        $req.ContentLength = $data.Length
        $stream = $req.GetRequestStream()
        $stream.Write($data, 0, $data.Length)
        $stream.Close()
        $req.BeginGetResponse({
            param($ar)
            try {
                $r = $ar.AsyncState.EndGetResponse($ar)
                $r.Close()
            } catch {}
        }, $req) | Out-Null
    } catch {}
}

$mediaPlayBtn.Add_Click({
    $script:isMediaPlaying = -not $script:isMediaPlaying
    UpdatePlayPauseUI $script:isMediaPlaying
    & $sendMediaCmd "playpause"
})
$mediaPrevBtn.Add_Click({ & $sendMediaCmd "prev" })
$mediaNextBtn.Add_Click({ & $sendMediaCmd "next" })

# ZERO-LAG In-Process Volume Adjustment (Direct WASAPI memory call, 0ms latency)
$volSlider.Add_ValueChanged({
    $pct = [int]$volSlider.Value
    $volPercentText.Text = "$pct%"
    [FastAudio]::SetMasterVolume([float]($pct / 100.0))
})
$volSlider.Add_PreviewMouseDown({ $script:isUserAdjustingVol = $true })
$volSlider.Add_PreviewMouseUp({ $script:isUserAdjustingVol = $false })

# Helper to dispatch file to a specific target address or all
$dispatchFileToTarget = {
    param([string]$targetIp, [string]$targetLabel)
    try {
        $cleanTargetIp = if ($targetIp) { [string]$targetIp } else { "" }
        if ($cleanTargetIp -match 'Address\(|mscorlib|System\.Object') {
            $cleanTargetIp = if ($script:activeDeviceIp) { [string]$script:activeDeviceIp } else { "" }
        }

        $ofd = New-Object Microsoft.Win32.OpenFileDialog
        $ofd.Title = "Select File to Send to $targetLabel"
        $ofd.Filter = "All Supported Files|*.*|Images|*.png;*.jpg;*.jpeg;*.webp|PDF Documents|*.pdf|Documents|*.docx;*.txt;*.zip"
        if ($ofd.ShowDialog($win) -eq $true) {
            $selPath = $ofd.FileName
            $fName = [System.IO.Path]::GetFileName($selPath)
            $statusBadge.Text = "Sending $fName..."

            try {
                $wc2 = New-Object System.Net.WebClient
                $wc2.Headers.Add("Content-Type", "application/json")
                $payloadObj = @{ filePath = $selPath; address = $cleanTargetIp }
                $payloadJson = $payloadObj | ConvertTo-Json
                $wc2.UploadStringAsync([Uri]"http://127.0.0.1:52520/api/send-file-to-device", "POST", $payloadJson)
                $statusBadge.Text = "Sent to $targetLabel!"
            } catch {
                $statusBadge.Text = "Send failed"
            }
        }
    } catch {
        $statusBadge.Text = "Error"
    }
}

# Actions
$sendFileBtn.Add_Click({
    try {
        $devs = @($script:connectedDevices | Where-Object { $_ -and $_.address })
        if ($devs.Count -gt 1) {
            $cm = New-Object System.Windows.Controls.ContextMenu
            $cm.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString("#12141F")
            $cm.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString("#FFFFFF")
            $cm.BorderThickness = New-Object System.Windows.Thickness(1)
            $cm.BorderBrush = [System.Windows.Media.BrushConverter]::new().ConvertFromString("#2A2E45")

            $headerItem = New-Object System.Windows.Controls.MenuItem
            $headerItem.Header = "SELECT DEVICE:"
            $headerItem.IsEnabled = $false
            $headerItem.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString("#8E8E93")
            $headerItem.FontWeight = [System.Windows.FontWeights]::Bold
            $headerItem.FontSize = 10
            $cm.Items.Add($headerItem) | Out-Null

            foreach ($d in $devs) {
                $devIp = [string]$d.address
                $devName = if ($d.name) { [string]$d.name } else { $devIp }
                $mi = New-Object System.Windows.Controls.MenuItem
                $mi.Header = "     $devName ($devIp)"
                $mi.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString("#FFFFFF")
                $mi.FontSize = 11
                $handler = { & $dispatchFileToTarget "$devIp" "$devName" }.GetNewClosure()
                $mi.Add_Click($handler)
                $cm.Items.Add($mi) | Out-Null
            }

            $sep = New-Object System.Windows.Controls.Separator
            $cm.Items.Add($sep) | Out-Null

            $allMi = New-Object System.Windows.Controls.MenuItem
            $allMi.Header = "     Broadcast to All Devices"
            $allMi.Foreground = [System.Windows.Media.BrushConverter]::new().ConvertFromString("#30D158")
            $allMi.FontWeight = [System.Windows.FontWeights]::SemiBold
            $allMi.FontSize = 11
            $allMi.Add_Click({ & $dispatchFileToTarget "" "All Devices" })
            $cm.Items.Add($allMi) | Out-Null

            $cm.PlacementTarget = $sendFileBtn
            $cm.Placement = [System.Windows.Controls.Primitives.PlacementMode]::Bottom
            $cm.IsOpen = $true
        } elseif ($devs.Count -eq 1) {
            $d = $devs[0]
            $dIp = [string]$d.address
            $dName = if ($d.name) { [string]$d.name } else { "Phone" }
            & $dispatchFileToTarget $dIp $dName
        } else {
            & $dispatchFileToTarget "" "Phone"
        }
    } catch {
        $statusBadge.Text = "Error"
    }
})

$sendAllBtn.Add_Click({
    try {
        $targetName = if ($script:activeDeviceName) { $script:activeDeviceName } else { "Phone" }
        $req = [System.Net.WebRequest]::Create("http://127.0.0.1:52520/api/send-all")
        $req.Method = "POST"
        $req.ContentType = "application/json"
        $payloadObj = @{ text = $clipPreview.Text }
        $payloadJson = $payloadObj | ConvertTo-Json
        $data = [System.Text.Encoding]::UTF8.GetBytes($payloadJson)
        $req.ContentLength = $data.Length
        $stream = $req.GetRequestStream()
        $stream.Write($data, 0, $data.Length)
        $stream.Close()
        $req.BeginGetResponse({
            param($ar)
            try {
                $resp = $ar.AsyncState.EndGetResponse($ar)
                $resp.Close()
                $win.Dispatcher.Invoke([Action]{ $statusBadge.Text = "Synced to $targetName!" })
            } catch {
                $win.Dispatcher.Invoke([Action]{ $statusBadge.Text = "Sync failed" })
            }
        }, $req) | Out-Null
    } catch {
        $statusBadge.Text = "Sync failed"
    }
})

$win.Add_Closed({
    [WinAreaHelper]::ResetWorkArea()
})

$restore = {
    try {
        [WinAreaHelper]::ResetWorkArea()
        $wc = New-Object System.Net.WebClient
        $null = $wc.UploadString("http://127.0.0.1:52520/api/window/restore", "POST", "")
    } catch {}
    $timer.Stop()
    $win.Close()
}

$openAppBtn.Add_Click($restore)

$quitApp = {
    try {
        [WinAreaHelper]::ResetWorkArea()
        $wc = New-Object System.Net.WebClient
        $null = $wc.UploadString("http://127.0.0.1:52520/api/app/quit", "POST", "")
    } catch {}
    $timer.Stop()
    $win.Close()
}
$closeAppBtn.Add_Click($quitApp)

& $refreshData

$win.ShowDialog() | Out-Null
