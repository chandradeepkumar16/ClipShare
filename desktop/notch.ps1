param(
    [switch]$Force,
    [switch]$Prewarm,
    [string]$SessionToken = ''
)

$ErrorActionPreference = 'Stop'
$script:notchStartupWatch = [System.Diagnostics.Stopwatch]::StartNew()

# Ensure single Notch instance across Windows session
$createdNew = $false
$script:notchMutex = New-Object System.Threading.Mutex($false, 'Local\ClipShareWindowsNotchSingleton', [ref]$createdNew)
try {
    $acquired = $script:notchMutex.WaitOne(1200, $false)
    if (-not $acquired -and -not $Force) {
        try { $script:notchMutex.Dispose() } catch {}
        exit 0
    }
} catch {
    if (-not $Force) { exit 0 }
}

Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

# Native 0ms CoreAudio Hardware Volume + Cursor Screen Containment Helpers
$nativeHelperCode = @'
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
        [PreserveSig] int GetChannelCount(out int pnChannelCount);
        [PreserveSig] int SetMasterVolumeLevel(float fLevelDB, ref Guid pguidEventContext);
        [PreserveSig] int SetMasterVolumeLevelScalar(float fLevel, ref Guid pguidEventContext);
        [PreserveSig] int GetMasterVolumeLevel(out float pfLevelDB);
        [PreserveSig] int GetMasterVolumeLevelScalar(out float pfLevel);
        int NotImpl3();
        int NotImpl4();
        int NotImpl5();
        int NotImpl6();
        [PreserveSig] int SetMute([MarshalAs(UnmanagedType.Bool)] bool bMute, ref Guid pguidEventContext);
        [PreserveSig] int GetMute(out bool pbMute);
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
        } catch {
            _cachedVol = null;
            return null;
        }
    }

    public static float GetMasterVolume() {
        try {
            var v = GetVolInterface();
            if (v == null) return 0.5f;
            float val;
            int hr = v.GetMasterVolumeLevelScalar(out val);
            if (hr != 0) { _cachedVol = null; return 0.5f; }
            return Math.Max(0.0f, Math.Min(1.0f, val));
        } catch {
            _cachedVol = null;
            return 0.5f;
        }
    }

    public static void SetMasterVolume(float scalar) {
        try {
            var v = GetVolInterface();
            if (v == null) return;
            if (scalar < 0.0f) scalar = 0.0f;
            if (scalar > 1.0f) scalar = 1.0f;
            Guid ctx = Guid.Empty;
            int hr = v.SetMasterVolumeLevelScalar(scalar, ref ctx);
            if (hr != 0) _cachedVol = null;
        } catch {
            _cachedVol = null;
        }
    }

    public static bool GetMute() {
        try {
            var v = GetVolInterface();
            if (v == null) return false;
            bool m;
            v.GetMute(out m);
            return m;
        } catch { return false; }
    }

    public static void SetMute(bool muted) {
        try {
            var v = GetVolInterface();
            if (v == null) return;
            Guid ctx = Guid.Empty;
            v.SetMute(muted, ref ctx);
        } catch { _cachedVol = null; }
    }

    [DllImport("user32.dll")]
    private static extern void keybd_event(byte bVk, byte bScan, uint dwFlags, UIntPtr dwExtraInfo);

    public static void PressKey(byte vk) {
        try {
            keybd_event(vk, 0, 0, UIntPtr.Zero);
            keybd_event(vk, 0, 2, UIntPtr.Zero);
        } catch {}
    }
}
'@

if (-not ([System.Management.Automation.PSTypeName]'FastAudio').Type) {
    Add-Type -TypeDefinition $nativeHelperCode
}

$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        WindowStyle="None" AllowsTransparency="True" Background="{x:Null}"
        Topmost="True" ShowInTaskbar="False" ResizeMode="NoResize" ShowActivated="False"
        Width="352" SizeToContent="Height" Title="NearBind Notch"
        WindowStartupLocation="Manual" UseLayoutRounding="True" SnapsToDevicePixels="True"
        FontFamily="Segoe UI Variable Text, Segoe UI">
  <Window.Resources>
    <Style x:Key="FlatCapsuleBtn" TargetType="Button">
      <Setter Property="Foreground" Value="#D8FFFFFF"/>
      <Setter Property="Background" Value="#14FFFFFF"/>
      <Setter Property="BorderThickness" Value="0"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="Bd" Background="{TemplateBinding Background}"
                    BorderBrush="{TemplateBinding BorderBrush}"
                    BorderThickness="{TemplateBinding BorderThickness}"
                    CornerRadius="8" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="Bd" Property="Background" Value="#26FFFFFF"/>
              </Trigger>
              <Trigger Property="IsPressed" Value="True">
                <Setter TargetName="Bd" Property="Opacity" Value="0.78"/>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False">
                <Setter Property="Opacity" Value="0.4"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="BluePrimaryBtn" TargetType="Button">
      <Setter Property="Foreground" Value="#FFFFFF"/>
      <Setter Property="Background" Value="#0A84FF"/>
      <Setter Property="BorderThickness" Value="0"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="Bd" Background="{TemplateBinding Background}" CornerRadius="9" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="Bd" Property="Background" Value="#2894FF"/>
              </Trigger>
              <Trigger Property="IsPressed" Value="True">
                <Setter TargetName="Bd" Property="Background" Value="#0066CC"/>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False">
                <Setter Property="Opacity" Value="0.45"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="HeaderCircleBtn" TargetType="Button">
      <Setter Property="Width" Value="22"/>
      <Setter Property="Height" Value="22"/>
      <Setter Property="Foreground" Value="#C8FFFFFF"/>
      <Setter Property="Background" Value="#14FFFFFF"/>
      <Setter Property="BorderThickness" Value="0"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="Bd" Background="{TemplateBinding Background}" CornerRadius="11">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="Bd" Property="Background" Value="#2BFFFFFF"/>
              </Trigger>
              <Trigger Property="IsPressed" Value="True">
                <Setter TargetName="Bd" Property="Opacity" Value="0.72"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="MediaCircleBtn" TargetType="Button">
      <Setter Property="Width" Value="26"/>
      <Setter Property="Height" Value="24"/>
      <Setter Property="Foreground" Value="#E0FFFFFF"/>
      <Setter Property="Background" Value="#14FFFFFF"/>
      <Setter Property="BorderThickness" Value="0"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="Bd" Background="{TemplateBinding Background}" CornerRadius="12">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="Bd" Property="Background" Value="#29FFFFFF"/>
              </Trigger>
              <Trigger Property="IsPressed" Value="True">
                <Setter TargetName="Bd" Property="Opacity" Value="0.72"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="TabPillBtn" TargetType="Button">
      <Setter Property="Background" Value="Transparent"/>
      <Setter Property="Foreground" Value="#94FFFFFF"/>
      <Setter Property="BorderThickness" Value="0"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Padding" Value="8,3"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="Bd" Background="{TemplateBinding Background}" CornerRadius="10" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="Bd" Property="Background" Value="#18FFFFFF"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="NotchProgressBar" TargetType="ProgressBar">
      <Setter Property="Height" Value="4"/>
      <Setter Property="Minimum" Value="0"/>
      <Setter Property="Maximum" Value="100"/>
      <Setter Property="Foreground" Value="#0A84FF"/>
      <Setter Property="Background" Value="#26FFFFFF"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ProgressBar">
            <Grid Height="{TemplateBinding Height}">
              <Border x:Name="PART_Track" Background="{TemplateBinding Background}" CornerRadius="2"/>
              <Border x:Name="PART_Indicator" HorizontalAlignment="Left" Background="{TemplateBinding Foreground}" CornerRadius="2"/>
            </Grid>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="NotchVolumeSlider" TargetType="Slider">
      <Setter Property="Minimum" Value="0"/>
      <Setter Property="Maximum" Value="100"/>
      <Setter Property="IsMoveToPointEnabled" Value="True"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Slider">
            <Grid VerticalAlignment="Center" Height="16" Background="Transparent">
              <Track x:Name="PART_Track" IsDirectionReversed="False">
                <Track.DecreaseRepeatButton>
                  <RepeatButton Command="Slider.DecreaseLarge" Focusable="False">
                    <RepeatButton.Template>
                      <ControlTemplate TargetType="RepeatButton">
                        <Border Height="4" CornerRadius="2" Background="#FFFFFFFF" VerticalAlignment="Center"/>
                      </ControlTemplate>
                    </RepeatButton.Template>
                  </RepeatButton>
                </Track.DecreaseRepeatButton>
                <Track.IncreaseRepeatButton>
                  <RepeatButton Command="Slider.IncreaseLarge" Focusable="False">
                    <RepeatButton.Template>
                      <ControlTemplate TargetType="RepeatButton">
                        <Border Height="4" CornerRadius="2" Background="#29FFFFFF" VerticalAlignment="Center"/>
                      </ControlTemplate>
                    </RepeatButton.Template>
                  </RepeatButton>
                </Track.IncreaseRepeatButton>
                <Track.Thumb>
                  <Thumb Focusable="False">
                    <Thumb.Template>
                      <ControlTemplate TargetType="Thumb">
                        <Ellipse Width="11" Height="11" Fill="#FFFFFFFF" Stroke="#33000000" StrokeThickness="0.5"/>
                      </ControlTemplate>
                    </Thumb.Template>
                  </Thumb>
                </Track.Thumb>
              </Track>
            </Grid>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
  </Window.Resources>

  <Grid Background="{x:Null}" HorizontalAlignment="Center" VerticalAlignment="Top">
    <!-- Morphing Obsidian Bezel Notch Shell -->
    <Grid x:Name="NotchShell" Width="352" Height="34" HorizontalAlignment="Center" VerticalAlignment="Top"
          RenderTransformOrigin="0.5,0" AllowDrop="True">
      <Grid.RenderTransform>
        <TransformGroup>
          <ScaleTransform x:Name="NotchScale" ScaleX="1.0" ScaleY="1.0"/>
          <TranslateTransform x:Name="NotchTranslate" Y="0.0"/>
        </TransformGroup>
      </Grid.RenderTransform>

      <!-- Smoked Obsidian Liquid Glass Concave Hardware Notch Curve -->
      <Path x:Name="NotchShapePath" Stroke="#28FFFFFF" StrokeThickness="0.9">
        <Path.Fill>
          <LinearGradientBrush StartPoint="0.5,0" EndPoint="0.5,1">
            <GradientStop Color="#F211141C" Offset="0.0"/>
            <GradientStop Color="#EF090B10" Offset="0.45"/>
            <GradientStop Color="#EE050609" Offset="1.0"/>
          </LinearGradientBrush>
        </Path.Fill>
        <Path.Effect>
          <DropShadowEffect x:Name="NotchShadow" BlurRadius="22" ShadowDepth="5" Opacity="0.0" Color="#000000"/>
        </Path.Effect>
      </Path>

      <!-- Content Clipped Cleanly Inside Hardware Curve -->
      <Grid x:Name="NotchClipGrid" Background="Transparent">
        <Grid.RowDefinitions>
          <RowDefinition Height="34"/>
          <RowDefinition Height="*"/>
        </Grid.RowDefinitions>

        <!-- ================= ROW 0: TOP BEZEL HEADER ================= -->
        <Grid Grid.Row="0" Height="34">
          <!-- State A: Collapsed Minimal Bezel Wings -->
          <Grid x:Name="CollapsedHeader" Visibility="Visible" Background="Transparent" Cursor="Hand" Panel.ZIndex="2"
                ToolTip="Hover or click to open NearBind Notch | Right-click for quick menu | Drop files to send">
            <Grid.ColumnDefinitions>
              <ColumnDefinition Width="128"/>
              <ColumnDefinition Width="*"/>
              <ColumnDefinition Width="128"/>
            </Grid.ColumnDefinitions>

            <!-- Left Wing: Live Status / Mini Art / Track or Brand -->
            <StackPanel Grid.Column="0" Orientation="Horizontal" VerticalAlignment="Center" Margin="14,0,4,0">
              <Border x:Name="CollapsedArtBorder" Width="17" Height="17" CornerRadius="4" Visibility="Collapsed" Margin="0,0,6,0" ClipToBounds="True">
                <Image x:Name="CollapsedArtImage" Stretch="UniformToFill"/>
              </Border>
              <Ellipse x:Name="CollapsedStatusDot" Width="7" Height="7" Fill="#30D158" Margin="0,0,6,0" VerticalAlignment="Center"/>
              <TextBlock x:Name="CollapsedLeftLabel" Text="NearBind" Foreground="#EBFFFFFF" FontSize="11" FontWeight="SemiBold"
                         VerticalAlignment="Center" MaxWidth="92" TextTrimming="CharacterEllipsis"/>
            </StackPanel>

            <!-- Keep the center hardware bridge quiet; status stays in the side wings. -->
            <Border Grid.Column="1" Width="38" Height="10" VerticalAlignment="Center" HorizontalAlignment="Center"
                    CornerRadius="5" Background="#0AFFFFFF"/>

            <!-- Right Wing: Spinner / Badge / Equalizer / Linked Count -->
            <StackPanel Grid.Column="2" Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="4,0,14,0">
              <TextBlock x:Name="CollapsedTransferText" Text="" Foreground="#0A84FF" FontSize="10.5" FontWeight="Bold"
                         Visibility="Collapsed" Margin="0,0,4,0" VerticalAlignment="Center"/>
              <Border x:Name="CollapsedScreenshotBadge" Background="#FF9F0A" CornerRadius="6" Padding="5,1" Visibility="Collapsed" Margin="0,0,4,0">
                <TextBlock x:Name="CollapsedScreenshotCount" Text="1" Foreground="#000000" FontSize="9.5" FontWeight="Bold"/>
              </Border>
              <StackPanel x:Name="CollapsedWaveBars" Orientation="Horizontal" VerticalAlignment="Center" Visibility="Collapsed" Margin="0,0,5,0">
                <Rectangle x:Name="WaveBar1" Width="2" Height="6" Fill="#30D158" RadiusX="1" RadiusY="1" Margin="0,0,2,0" VerticalAlignment="Bottom"/>
                <Rectangle x:Name="WaveBar2" Width="2" Height="10" Fill="#30D158" RadiusX="1" RadiusY="1" Margin="0,0,2,0" VerticalAlignment="Bottom"/>
                <Rectangle x:Name="WaveBar3" Width="2" Height="7" Fill="#30D158" RadiusX="1" RadiusY="1" VerticalAlignment="Bottom"/>
              </StackPanel>
              <Ellipse x:Name="CollapsedPeerDot" Width="6" Height="6" Fill="#30D158" Margin="0,0,5,0" VerticalAlignment="Center"/>
              <TextBlock x:Name="CollapsedPeerCount" Text="0" Foreground="#DCFFFFFF" FontSize="11" FontWeight="SemiBold" VerticalAlignment="Center"/>
            </StackPanel>
          </Grid>

          <!-- State B: Peek Top Strip -->
          <Grid x:Name="PeekHeader" Visibility="Collapsed" Margin="16,0,16,0" Panel.ZIndex="2">
            <StackPanel Orientation="Horizontal" HorizontalAlignment="Left" VerticalAlignment="Center">
              <Ellipse x:Name="PeekDot" Width="7" Height="7" Fill="#30D158" Margin="0,0,6,0" VerticalAlignment="Center"/>
              <TextBlock Text="NearBind" Foreground="#E5FFFFFF" FontSize="11" FontWeight="SemiBold" VerticalAlignment="Center"/>
            </StackPanel>
            <TextBlock x:Name="PeekRightMeta" Text="0 linked" Foreground="#A6FFFFFF" FontSize="10.5" FontWeight="Medium"
                       HorizontalAlignment="Right" VerticalAlignment="Center"/>
          </Grid>

          <!-- State C: Expanded Segmented Bento Header -->
          <Grid x:Name="ExpandedHeader" Visibility="Collapsed" Margin="18,0,18,0">
            <Grid.ColumnDefinitions>
              <ColumnDefinition Width="Auto"/>
              <ColumnDefinition Width="*"/>
              <ColumnDefinition Width="Auto"/>
            </Grid.ColumnDefinitions>

            <!-- Left Tabs: Notch / Tray / Alerts / Devices -->
            <StackPanel Grid.Column="0" Orientation="Horizontal" VerticalAlignment="Center">
              <Button x:Name="TabNotchBtn" Style="{StaticResource TabPillBtn}" Background="#29FFFFFF" Foreground="#FFFFFF" Margin="0,0,4,0">
                <TextBlock Text="Notch" FontSize="10.5" FontWeight="SemiBold"/>
              </Button>
              <Button x:Name="TabTrayBtn" Style="{StaticResource TabPillBtn}" Margin="0,0,4,0">
                <StackPanel Orientation="Horizontal">
                  <TextBlock Text="Tray" FontSize="10.5" FontWeight="Medium"/>
                  <Border x:Name="TrayTabBadge" Background="#FF9F0A" CornerRadius="6" Padding="4,0" Margin="4,0,0,0" Visibility="Collapsed">
                    <TextBlock x:Name="TrayTabBadgeText" Text="1" Foreground="#000000" FontSize="9" FontWeight="Bold"/>
                  </Border>
                </StackPanel>
              </Button>
              <Button x:Name="TabAlertsBtn" Style="{StaticResource TabPillBtn}" Margin="0,0,4,0">
                <StackPanel Orientation="Horizontal">
                  <TextBlock Text="Alerts" FontSize="10.5" FontWeight="Medium"/>
                  <Border x:Name="AlertsTabBadge" Background="#0A84FF" CornerRadius="6" Padding="5,0" Margin="4,0,0,0" Visibility="Collapsed">
                    <TextBlock x:Name="AlertsTabBadgeText" Text="0" Foreground="#FFFFFF" FontSize="9" FontWeight="Bold"/>
                  </Border>
                </StackPanel>
              </Button>
              <Button x:Name="TabCallsBtn" Style="{StaticResource TabPillBtn}" Margin="0,0,4,0">
                <StackPanel Orientation="Horizontal">
                  <TextBlock Text="Calls" FontSize="10.5" FontWeight="Medium"/>
                  <Border x:Name="CallsTabBadge" Background="#30D158" CornerRadius="6" Padding="5,0" Margin="4,0,0,0" Visibility="Collapsed">
                    <TextBlock x:Name="CallsTabBadgeText" Text="0" Foreground="#000000" FontSize="9" FontWeight="Bold"/>
                  </Border>
                </StackPanel>
              </Button>
              <Button x:Name="TabDevicesBtn" Style="{StaticResource TabPillBtn}">
                <StackPanel Orientation="Horizontal">
                  <TextBlock Text="Devices" FontSize="10.5" FontWeight="Medium"/>
                  <Border x:Name="DevicesTabBadge" Background="#4830D158" CornerRadius="6" Padding="5,0" Margin="4,0,0,0">
                    <TextBlock x:Name="DevicesTabBadgeText" Text="0" Foreground="#FFFFFF" FontSize="9" FontWeight="Bold"/>
                  </Border>
                </StackPanel>
              </Button>
            </StackPanel>

            <!-- Right Window Controls: Activity Chip + Pin + Tuck + Dashboard + Quit -->
            <StackPanel Grid.Column="2" Orientation="Horizontal" VerticalAlignment="Center">
              <Border x:Name="HeaderActivityPill" Background="#16FFFFFF" CornerRadius="9" Padding="8,2" Margin="0,0,6,0" Visibility="Collapsed" MaxWidth="150">
                <StackPanel Orientation="Horizontal">
                  <Ellipse x:Name="HeaderActivityDot" Width="5.5" Height="5.5" Fill="#30D158" Margin="0,0,5,0" VerticalAlignment="Center"/>
                  <TextBlock x:Name="HeaderActivityText" Text="" Foreground="#E0FFFFFF" FontSize="10" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/>
                </StackPanel>
              </Border>

              <Button x:Name="RemoteStopBtn" Style="{StaticResource HeaderCircleBtn}" Width="44" Visibility="Collapsed" Margin="0,0,5,0" ToolTip="Stop all remote control sessions">
                <TextBlock Text="Stop" FontSize="8.5" FontWeight="Bold" Foreground="#FF6961"/>
              </Button>
              <Button x:Name="PinBtn" Style="{StaticResource HeaderCircleBtn}" Margin="0,0,5,0" ToolTip="Keep notch open when pointer leaves">
                <TextBlock x:Name="PinIconText" Text="Pin" FontSize="8.5" FontWeight="Bold"/>
              </Button>
              <Button x:Name="TuckBtn" Style="{StaticResource HeaderCircleBtn}" Margin="0,0,5,0" ToolTip="Tuck notch for 25 seconds">
                <TextBlock Text="—" FontSize="10" FontWeight="Bold" Margin="0,-2,0,0"/>
              </Button>
              <Button x:Name="DashboardBtn" Style="{StaticResource HeaderCircleBtn}" Margin="0,0,5,0" ToolTip="Open full NearBind Dashboard">
                <Path Width="10" Height="9" Stretch="Uniform" Fill="#D8FFFFFF"
                      Data="M 1,1 H 9 V 8 H 1 Z M 2,3 H 8 V 7 H 2 Z"/>
              </Button>
              <Button x:Name="QuitBtn" Style="{StaticResource HeaderCircleBtn}" Background="#24FF453A" Foreground="#FF6961" ToolTip="Quit NearBind">
                <Path Width="8" Height="8" Stretch="Uniform" Stroke="#FF6961" StrokeThickness="1.7"
                      Data="M 1,1 L 7,7 M 7,1 L 1,7"/>
              </Button>
            </StackPanel>
          </Grid>

        </Grid>

        <!-- ================= ROW 1: DYNAMIC CONTENT BODY ================= -->
        <Grid Grid.Row="1">
          <!-- Peek Body (406 x 50 live notification / progress pill) -->
          <Grid x:Name="PeekBody" Visibility="Collapsed" Margin="18,0,18,8" Cursor="Hand" Background="Transparent"
                ToolTip="Click to expand NearBind Notch">
            <!-- Peek Active Progress -->
            <Grid x:Name="PeekProgressPanel" Visibility="Collapsed" VerticalAlignment="Center">
              <Grid.ColumnDefinitions>
                <ColumnDefinition Width="Auto"/>
                <ColumnDefinition Width="*"/>
                <ColumnDefinition Width="Auto"/>
              </Grid.ColumnDefinitions>
              <Border Grid.Column="0" Width="26" Height="26" CornerRadius="13" Background="#240A84FF" Margin="0,0,10,0">
                <TextBlock x:Name="PeekDirArrow" Text="↑" Foreground="#0A84FF" FontSize="13" FontWeight="Bold" HorizontalAlignment="Center" VerticalAlignment="Center"/>
              </Border>
              <StackPanel Grid.Column="1" VerticalAlignment="Center">
                <DockPanel Margin="0,0,0,4">
                  <TextBlock x:Name="PeekProgressTitle" Text="Transferring..." Foreground="#FFFFFF" FontSize="11.5" FontWeight="SemiBold" TextTrimming="CharacterEllipsis" MaxWidth="250"/>
                  <TextBlock x:Name="PeekProgressPct" Text="0%" Foreground="#0A84FF" FontSize="10.5" FontWeight="Bold" DockPanel.Dock="Right" HorizontalAlignment="Right"/>
                </DockPanel>
                <ProgressBar x:Name="PeekProgressBar" Style="{StaticResource NotchProgressBar}" Value="0"/>
              </StackPanel>
            </Grid>

            <!-- Peek Activity Alert -->
            <Grid x:Name="PeekAlertPanel" Visibility="Collapsed" VerticalAlignment="Center">
              <Grid.ColumnDefinitions>
                <ColumnDefinition Width="Auto"/>
                <ColumnDefinition Width="*"/>
                <ColumnDefinition Width="Auto"/>
              </Grid.ColumnDefinitions>
              <Border x:Name="PeekAlertIconBg" Grid.Column="0" Width="26" Height="26" CornerRadius="13" Background="#2430D158" Margin="0,0,10,0">
                <TextBlock x:Name="PeekAlertGlyph" Text="✓" Foreground="#30D158" FontSize="12" FontWeight="Bold" HorizontalAlignment="Center" VerticalAlignment="Center"/>
              </Border>
              <StackPanel Grid.Column="1" VerticalAlignment="Center" Margin="0,0,8,0">
                <TextBlock x:Name="PeekAlertTitle" Text="" Foreground="#FFFFFF" FontSize="11.5" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/>
                <TextBlock x:Name="PeekAlertSubtitle" Text="" Foreground="#A8FFFFFF" FontSize="10.5" TextWrapping="Wrap" MaxHeight="28" TextTrimming="CharacterEllipsis"/>
                <TextBlock x:Name="PeekCallDuration" Text="" Foreground="#63E58B" FontSize="9.5" Visibility="Collapsed"/>
              </StackPanel>
              <StackPanel Grid.Column="2" Orientation="Horizontal" VerticalAlignment="Center">
                <Button x:Name="PeekCallAnswerBtn" Style="{StaticResource FlatCapsuleBtn}" Padding="9,4" Margin="0,0,5,0" Background="#2430D158" Visibility="Collapsed" ToolTip="Answer this call on your phone">
                  <TextBlock Text="Answer" Foreground="#63E58B" FontSize="10.5" FontWeight="SemiBold"/>
                </Button>
                <Button x:Name="PeekCallMuteBtn" Style="{StaticResource FlatCapsuleBtn}" Padding="9,4" Margin="0,0,5,0" Background="#22FFFFFF" Visibility="Collapsed" ToolTip="Mute this call on your phone">
                  <TextBlock x:Name="PeekCallMuteText" Text="Mute" Foreground="#E5FFFFFF" FontSize="10.5" FontWeight="SemiBold"/>
                </Button>
                <Button x:Name="PeekCallEndBtn" Style="{StaticResource FlatCapsuleBtn}" Padding="9,4" Margin="0,0,5,0" Background="#24FF453A" Visibility="Collapsed" ToolTip="End or decline this call on your phone">
                  <TextBlock x:Name="PeekCallEndText" Text="End call" Foreground="#FF8A82" FontSize="10.5" FontWeight="SemiBold"/>
                </Button>
                <Button x:Name="PeekCallDeclineBtn" Style="{StaticResource FlatCapsuleBtn}" Padding="9,4" Margin="0,0,5,0" Background="#24FF453A" Visibility="Collapsed" ToolTip="Decline this call on your phone">
                  <TextBlock x:Name="PeekCallDeclineText" Text="Decline" Foreground="#FF8A82" FontSize="10.5" FontWeight="SemiBold"/>
                </Button>
                <Button x:Name="PeekNotifReadBtn" Style="{StaticResource FlatCapsuleBtn}" Padding="8,4" Margin="0,0,5,0" Background="#240A84FF" Visibility="Collapsed" ToolTip="Mark notification as read">
                  <TextBlock Text="Read" Foreground="#FFFFFF" FontSize="10" FontWeight="SemiBold"/>
                </Button>
                <Button x:Name="PeekNotifDismissBtn" Style="{StaticResource FlatCapsuleBtn}" Padding="8,4" Margin="0,0,5,0" Background="#22FFFFFF" Visibility="Collapsed" ToolTip="Dismiss notification">
                  <TextBlock Text="Dismiss" Foreground="#E5FFFFFF" FontSize="10" FontWeight="SemiBold"/>
                </Button>
                <Button x:Name="PeekRevealBtn" Style="{StaticResource FlatCapsuleBtn}" Padding="9,4" Background="#22FFFFFF" Visibility="Collapsed">
                  <TextBlock Text="Reveal" Foreground="#FFFFFF" FontSize="10.5" FontWeight="SemiBold"/>
                </Button>
              </StackPanel>
            </Grid>
          </Grid>

          <!-- Expanded Main Content Container -->
          <Grid x:Name="ExpandedBody" Visibility="Collapsed" Margin="18,4,18,12">
            <Grid.RowDefinitions>
              <RowDefinition Height="Auto"/>
              <RowDefinition Height="Auto"/>
            </Grid.RowDefinitions>

            <!-- Priority Banners (Incoming Screenshot Approval / Live Transfer Bar) -->
            <StackPanel Grid.Row="0" Margin="0,0,0,7">
              <Border x:Name="ExpandedNotificationBanner" Background="#120A84FF" BorderBrush="#330A84FF" BorderThickness="0.8"
                      CornerRadius="11" Padding="11,8" Margin="0,0,0,6" Visibility="Collapsed">
                <StackPanel>
                  <DockPanel LastChildFill="True">
                    <StackPanel Orientation="Horizontal" DockPanel.Dock="Right" VerticalAlignment="Center">
                      <Button x:Name="NotifBannerReadBtn" Style="{StaticResource FlatCapsuleBtn}" Padding="7,2.5" Margin="0,0,4,0" Background="#240A84FF" Visibility="Collapsed">
                        <TextBlock x:Name="NotifBannerReadText" Text="Mark read" Foreground="#FFFFFF" FontSize="9.5" FontWeight="SemiBold"/>
                      </Button>
                      <Button x:Name="NotifBannerDismissBtn" Style="{StaticResource FlatCapsuleBtn}" Padding="7,2.5" Margin="0,0,4,0" Background="#1FFFFFFF" Visibility="Collapsed">
                        <TextBlock Text="Dismiss" Foreground="#E5FFFFFF" FontSize="9.5" FontWeight="SemiBold"/>
                      </Button>
                      <Button x:Name="NotifBannerCloseBtn" Style="{StaticResource HeaderCircleBtn}" Width="18" Height="18" Background="#18FFFFFF" Visibility="Collapsed" ToolTip="Hide notification prompt">
                        <TextBlock Text="✕" FontSize="8.5" FontWeight="Bold"/>
                      </Button>
                    </StackPanel>
                    <StackPanel Orientation="Horizontal" VerticalAlignment="Center" Margin="0,0,8,0">
                      <Border x:Name="ExpandedNotificationIconBorder" Width="16" Height="16" CornerRadius="4" Background="#220A84FF" Margin="0,0,6,0" Visibility="Collapsed" ClipToBounds="True">
                        <Image x:Name="ExpandedNotificationIcon" Stretch="UniformToFill"/>
                      </Border>
                      <TextBlock x:Name="ExpandedNotificationSource" Foreground="#A8FFFFFF" FontSize="10" TextWrapping="Wrap" VerticalAlignment="Center"/>
                    </StackPanel>
                  </DockPanel>
                  <TextBlock x:Name="ExpandedNotificationTitle" Foreground="#FFFFFF" FontSize="12" FontWeight="SemiBold" TextWrapping="Wrap" Margin="0,3,0,3"/>
                  <ScrollViewer MaxHeight="180" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">
                    <TextBlock x:Name="ExpandedNotificationMessage" Foreground="#DCFFFFFF" FontSize="11" TextWrapping="Wrap"/>
                  </ScrollViewer>
                </StackPanel>
              </Border>
              <Border x:Name="ExpandedRemotePendingBanner" Background="#24FF9F0A" BorderBrush="#54FF9F0A" BorderThickness="0.8"
                      CornerRadius="11" Padding="10,6" Margin="0,0,0,6" Visibility="Collapsed">
                <DockPanel LastChildFill="True">
                  <StackPanel Orientation="Horizontal" DockPanel.Dock="Right" VerticalAlignment="Center">
                    <Button x:Name="RemoteAllowBtn" Style="{StaticResource BluePrimaryBtn}" Padding="9,4" Margin="0,0,5,0">
                      <TextBlock Text="Allow 5m" FontSize="10.5" FontWeight="SemiBold"/>
                    </Button>
                    <Button x:Name="RemoteDeclineBtn" Style="{StaticResource FlatCapsuleBtn}" Background="#24FFFFFF" Padding="9,4">
                      <TextBlock Text="Decline" FontSize="10.5" FontWeight="SemiBold"/>
                    </Button>
                  </StackPanel>
                  <StackPanel VerticalAlignment="Center" Margin="0,0,10,0">
                    <TextBlock Text="Remote Control Request" Foreground="#FFFFFF" FontSize="11" FontWeight="SemiBold"/>
                    <TextBlock x:Name="RemotePendingSub" Text="" Foreground="#B8FFFFFF" FontSize="10" TextTrimming="CharacterEllipsis"/>
                  </StackPanel>
                </DockPanel>
              </Border>
              <Border x:Name="ExpandedRemoteActiveBanner" Background="#1EFF9F0A" BorderBrush="#48FF9F0A" BorderThickness="0.8"
                      CornerRadius="10" Padding="10,5" Margin="0,0,0,6" Visibility="Collapsed">
                <DockPanel LastChildFill="True">
                  <Button x:Name="RemoteBannerStopBtn" DockPanel.Dock="Right" Style="{StaticResource FlatCapsuleBtn}" Background="#D9FF453A" Padding="9,3">
                    <TextBlock Text="Stop" Foreground="#FFFFFF" FontSize="10" FontWeight="Bold"/>
                  </Button>
                  <TextBlock x:Name="RemoteActiveLabel" Text="REMOTE ACTIVE" Foreground="#FFB340" FontSize="10.5" FontWeight="Bold" VerticalAlignment="Center" TextTrimming="CharacterEllipsis"/>
                </DockPanel>
              </Border>
              <Border x:Name="ExpandedPairingBanner" Background="#1C0A84FF" BorderBrush="#4C0A84FF" BorderThickness="0.8"
                      CornerRadius="11" Padding="10,6" Margin="0,0,0,6" Visibility="Collapsed">
                <DockPanel LastChildFill="True">
                  <StackPanel Orientation="Horizontal" DockPanel.Dock="Right" VerticalAlignment="Center">
                    <Button x:Name="PairingTrustBtn" Style="{StaticResource BluePrimaryBtn}" Padding="9,4" Margin="0,0,5,0" Visibility="Collapsed">
                      <TextBlock Text="Trust" FontSize="10.5" FontWeight="SemiBold"/>
                    </Button>
                    <Button x:Name="PairingDeclineBtn" Style="{StaticResource FlatCapsuleBtn}" Background="#24FFFFFF" Padding="9,4" Margin="0,0,5,0" Visibility="Collapsed">
                      <TextBlock Text="Decline" FontSize="10.5" FontWeight="SemiBold"/>
                    </Button>
                    <Button x:Name="PairingConnectBtn" Style="{StaticResource FlatCapsuleBtn}" Background="#30D158" Padding="9,4" Visibility="Collapsed">
                      <TextBlock Text="Connect" Foreground="#000000" FontSize="10.5" FontWeight="Bold"/>
                    </Button>
                  </StackPanel>
                  <StackPanel VerticalAlignment="Center" Margin="0,0,10,0">
                    <TextBlock x:Name="PairingBannerTitle" Text="Pairing Request" Foreground="#FFFFFF" FontSize="11" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/>
                    <TextBlock x:Name="PairingBannerSub" Text="" Foreground="#B8FFFFFF" FontSize="10" TextTrimming="CharacterEllipsis"/>
                  </StackPanel>
                </DockPanel>
              </Border>
              <Border x:Name="ExpandedCallBanner" Background="#1E0A84FF" BorderBrush="#550A84FF" BorderThickness="0.8"
                      CornerRadius="11" Padding="10,7" Margin="0,0,0,6" Visibility="Collapsed">
                <DockPanel LastChildFill="True">
                  <StackPanel Orientation="Horizontal" DockPanel.Dock="Right" VerticalAlignment="Center">
                    <Button x:Name="ExpandedCallAnswerBtn" Style="{StaticResource FlatCapsuleBtn}" Padding="9,4" Margin="0,0,5,0" Background="#2430D158" Visibility="Collapsed"><TextBlock Text="Answer" Foreground="#63E58B" FontSize="10.5" FontWeight="SemiBold"/></Button>
                    <Button x:Name="ExpandedCallMuteBtn" Style="{StaticResource FlatCapsuleBtn}" Padding="9,4" Margin="0,0,5,0" Background="#22FFFFFF" Visibility="Collapsed"><TextBlock x:Name="ExpandedCallMuteText" Text="Mute" Foreground="#E5FFFFFF" FontSize="10.5" FontWeight="SemiBold"/></Button>
                    <Button x:Name="ExpandedCallEndBtn" Style="{StaticResource FlatCapsuleBtn}" Padding="9,4" Margin="0,0,5,0" Background="#24FF453A" Visibility="Collapsed"><TextBlock x:Name="ExpandedCallEndText" Text="End call" Foreground="#FF8A82" FontSize="10.5" FontWeight="SemiBold"/></Button>
                    <Button x:Name="ExpandedCallDeclineBtn" Style="{StaticResource FlatCapsuleBtn}" Padding="9,4" Background="#24FF453A" Visibility="Collapsed"><TextBlock x:Name="ExpandedCallDeclineText" Text="Decline" Foreground="#FF8A82" FontSize="10.5" FontWeight="SemiBold"/></Button>
                  </StackPanel>
                  <StackPanel VerticalAlignment="Center" Margin="0,0,10,0">
                    <TextBlock x:Name="ExpandedCallTitle" Foreground="#FFFFFF" FontSize="11.5" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/>
                    <TextBlock x:Name="ExpandedCallSubtitle" Foreground="#A8FFFFFF" FontSize="10.5" TextTrimming="CharacterEllipsis"/>
                    <TextBlock x:Name="ExpandedCallDuration" Foreground="#63E58B" FontSize="9.5" Visibility="Collapsed"/>
                  </StackPanel>
                </DockPanel>
              </Border>
              <Border x:Name="PendingScreenshotBanner" Background="#24FF9F0A" BorderBrush="#54FF9F0A" BorderThickness="0.8"
                      CornerRadius="11" Padding="10,6" Margin="0,0,0,6" Visibility="Collapsed">
                <DockPanel>
                  <StackPanel Orientation="Horizontal" DockPanel.Dock="Right" VerticalAlignment="Center">
                    <Button x:Name="AcceptShotBtn" Style="{StaticResource BluePrimaryBtn}" Padding="9,4" Margin="0,0,5,0">
                      <TextBlock Text="Accept" FontSize="10.5" FontWeight="SemiBold"/>
                    </Button>
                    <Button x:Name="TrustShotBtn" Style="{StaticResource FlatCapsuleBtn}" Background="#24FFFFFF" Padding="9,4" Margin="0,0,5,0">
                      <TextBlock Text="Trust" FontSize="10.5" FontWeight="SemiBold"/>
                    </Button>
                    <Button x:Name="DismissShotBtn" Style="{StaticResource HeaderCircleBtn}" Width="20" Height="20" Background="#1FFFFFFF">
                      <TextBlock Text="✕" FontSize="9" FontWeight="Bold"/>
                    </Button>
                  </StackPanel>
                  <StackPanel VerticalAlignment="Center" Margin="0,0,10,0">
                    <TextBlock x:Name="ShotBannerTitle" Text="Incoming Screenshot" Foreground="#FFFFFF" FontSize="11" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/>
                    <TextBlock x:Name="ShotBannerSub" Text="" Foreground="#B8FFFFFF" FontSize="10" TextTrimming="CharacterEllipsis"/>
                  </StackPanel>
                </DockPanel>
              </Border>

              <Border x:Name="ExpandedTransferBanner" Background="#12FFFFFF" CornerRadius="10" Padding="10,5" Visibility="Collapsed">
                <Grid>
                  <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="Auto"/>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="140"/>
                    <ColumnDefinition Width="38"/>
                  </Grid.ColumnDefinitions>
                  <TextBlock x:Name="ExpTransferArrow" Grid.Column="0" Text="↑" Foreground="#0A84FF" FontSize="12" FontWeight="Bold" Margin="0,0,7,0" VerticalAlignment="Center"/>
                  <TextBlock x:Name="ExpTransferLabel" Grid.Column="1" Text="" Foreground="#FFFFFF" FontSize="11" FontWeight="Medium" TextTrimming="CharacterEllipsis" VerticalAlignment="Center" Margin="0,0,8,0"/>
                  <ProgressBar x:Name="ExpTransferBar" Grid.Column="2" Style="{StaticResource NotchProgressBar}" VerticalAlignment="Center"/>
                  <TextBlock x:Name="ExpTransferPct" Grid.Column="3" Text="0%" Foreground="#DCFFFFFF" FontSize="10.5" FontWeight="Bold" HorizontalAlignment="Right" VerticalAlignment="Center"/>
                </Grid>
              </Border>
            </StackPanel>

            <!-- TAB 1: Two-Column Apple Bento Hub (Media+Volume | ClipShare Continuity) -->
            <Grid x:Name="NotchTabPanel" Grid.Row="1" Visibility="Visible">
              <Grid.ColumnDefinitions>
                <ColumnDefinition Width="252"/>
                <ColumnDefinition Width="17"/>
                <ColumnDefinition Width="*"/>
              </Grid.ColumnDefinitions>

              <!-- Left Column: Album Art + Media Transport + CoreAudio 0ms Hardware Volume -->
              <StackPanel Grid.Column="0" VerticalAlignment="Top">
                <Grid Margin="0,0,0,10">
                  <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="60"/>
                    <ColumnDefinition Width="*"/>
                  </Grid.ColumnDefinitions>

                  <!-- 54x54 Album Art + Corner App Badge -->
                  <Grid Grid.Column="0" Width="56" Height="56" HorizontalAlignment="Left">
                    <Border Width="54" Height="54" CornerRadius="11" Background="#18FFFFFF" BorderBrush="#22FFFFFF" BorderThickness="0.8" ClipToBounds="True" HorizontalAlignment="Left" VerticalAlignment="Top">
                      <Grid>
                        <TextBlock x:Name="MediaFallbackNote" Text="♫" FontSize="22" Foreground="#7AFFFFFF" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        <Image x:Name="MediaArtImage" Stretch="UniformToFill" Visibility="Collapsed"/>
                      </Grid>
                    </Border>
                    <Border x:Name="MediaAppBadge" Width="18" Height="18" CornerRadius="5" Background="#FA243C" HorizontalAlignment="Right" VerticalAlignment="Bottom" Visibility="Collapsed">
                      <TextBlock x:Name="MediaAppBadgeChar" Text="♪" Foreground="#FFFFFF" FontSize="9.5" FontWeight="Bold" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                    </Border>
                  </Grid>

                  <StackPanel Grid.Column="1" VerticalAlignment="Center" Margin="6,0,0,0">
                    <TextBlock x:Name="MediaTitleText" Text="No Media Playing" Foreground="#FFFFFF" FontSize="12.5" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/>
                    <TextBlock x:Name="MediaArtistText" Text="Play Spotify, Music, or Browser media" Foreground="#9EFFFFFF" FontSize="10.5" TextTrimming="CharacterEllipsis" Margin="0,1,0,1"/>
                    <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                      <TextBlock x:Name="MediaStatusText" Text="Media controls ready" Foreground="#78FFFFFF" FontSize="9.5" FontWeight="Medium" TextTrimming="CharacterEllipsis"/>
                      <Button x:Name="MediaSessionBtn" Style="{StaticResource FlatCapsuleBtn}" Padding="5,1" Margin="6,0,0,0" Visibility="Collapsed" ToolTip="Switch active media tab or app">
                        <TextBlock x:Name="MediaSessionCountText" Text="2 ▾" Foreground="#E5FFFFFF" FontSize="8.5" FontWeight="Bold"/>
                      </Button>
                    </StackPanel>
                  </StackPanel>
                </Grid>

                <!-- Interactive Playback Timeline Scrubber -->
                <StackPanel x:Name="MediaTimelinePanel" Margin="0,0,0,7" Visibility="Collapsed">
                  <Slider x:Name="MediaTimelineSlider" Style="{StaticResource NotchVolumeSlider}" Minimum="0" Maximum="100" Value="0" Cursor="Hand"/>
                  <DockPanel Margin="0,1,0,0">
                    <TextBlock x:Name="MediaCurTimeText" Text="0:00" Foreground="#8EFFFFFF" FontSize="8.5" FontFamily="Consolas"/>
                    <TextBlock x:Name="MediaDurTimeText" Text="0:00" Foreground="#8EFFFFFF" FontSize="8.5" FontFamily="Consolas" HorizontalAlignment="Right"/>
                  </DockPanel>
                </StackPanel>

                <!-- Transport Controls Row (-10s | Prev | Play/Pause | Next | +10s) -->
                <StackPanel Orientation="Horizontal" HorizontalAlignment="Center" Margin="0,0,0,10">
                  <Button x:Name="MediaSeekBackBtn" Style="{StaticResource MediaCircleBtn}" Margin="0,0,10,0" ToolTip="Rewind 10 seconds">
                    <TextBlock Text="-10" FontSize="9.5" FontWeight="Bold"/>
                  </Button>
                  <Button x:Name="MediaPrevBtn" Style="{StaticResource MediaCircleBtn}" Margin="0,0,10,0" ToolTip="Previous track">
                    <Path Width="10" Height="9" Stretch="Uniform" Fill="#E5FFFFFF"
                          Data="M 0,0 H 2 V 9 H 0 Z M 9,0 L 3,4.5 L 9,9 Z"/>
                  </Button>
                  <Button x:Name="MediaPlayBtn" Width="34" Height="26" Cursor="Hand" FocusVisualStyle="{x:Null}" Margin="0,0,10,0" ToolTip="Play / Pause">
                    <Button.Template>
                      <ControlTemplate TargetType="Button">
                        <Border x:Name="Bd" Background="#FFFFFF" CornerRadius="13">
                          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                          <Trigger Property="IsMouseOver" Value="True">
                            <Setter TargetName="Bd" Property="Background" Value="#E8E8ED"/>
                          </Trigger>
                          <Trigger Property="IsPressed" Value="True">
                            <Setter TargetName="Bd" Property="Opacity" Value="0.82"/>
                          </Trigger>
                        </ControlTemplate.Triggers>
                      </ControlTemplate>
                    </Button.Template>
                    <Grid Width="11" Height="11">
                      <Path x:Name="PlayGlyph" Stretch="Uniform" Fill="#000000" Data="M 2,0 L 10,5.5 L 2,11 Z"/>
                      <StackPanel x:Name="PauseGlyph" Orientation="Horizontal" HorizontalAlignment="Center" VerticalAlignment="Center" Visibility="Collapsed">
                        <Rectangle Width="2.6" Height="9" Fill="#000000" RadiusX="1" RadiusY="1" Margin="0,0,2.5,0"/>
                        <Rectangle Width="2.6" Height="9" Fill="#000000" RadiusX="1" RadiusY="1"/>
                      </StackPanel>
                    </Grid>
                  </Button>
                  <Button x:Name="MediaNextBtn" Style="{StaticResource MediaCircleBtn}" Margin="0,0,10,0" ToolTip="Next track">
                    <Path Width="10" Height="9" Stretch="Uniform" Fill="#E5FFFFFF"
                          Data="M 8,0 H 10 V 9 H 8 Z M 1,0 L 7,4.5 L 1,9 Z"/>
                  </Button>
                  <Button x:Name="MediaSeekFwdBtn" Style="{StaticResource MediaCircleBtn}" ToolTip="Forward 10 seconds">
                    <TextBlock Text="+10" FontSize="9.5" FontWeight="Bold"/>
                  </Button>
                </StackPanel>

                <!-- 0ms Hardware Volume Row -->
                <Border Background="#11FFFFFF" CornerRadius="10" Padding="10,5">
                  <Grid>
                    <Grid.ColumnDefinitions>
                      <ColumnDefinition Width="26"/>
                      <ColumnDefinition Width="*"/>
                      <ColumnDefinition Width="34"/>
                    </Grid.ColumnDefinitions>
                    <Button x:Name="MuteBtn" Grid.Column="0" Width="26" Height="22" Cursor="Hand" FocusVisualStyle="{x:Null}" ToolTip="Mute / Unmute output">
                      <Button.Template>
                        <ControlTemplate TargetType="Button">
                          <Border Background="#01000000" CornerRadius="6">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                          </Border>
                        </ControlTemplate>
                      </Button.Template>
                      <Grid Width="14" Height="12">
                        <Path x:Name="VolSpeakerIcon" Stretch="Uniform" Fill="#D8FFFFFF"
                              Data="M 0,3.5 H 3 L 6.5,0.5 V 10.5 L 3,7.5 H 0 Z"/>
                        <Path x:Name="VolWavesIcon" Stretch="Uniform" Stroke="#D8FFFFFF" StrokeThickness="1.3"
                              Data="M 8.5,3 C 9.8,4.2 9.8,6.8 8.5,8 M 10.7,1.5 C 12.8,3.6 12.8,7.4 10.7,9.5"/>
                        <Path x:Name="VolMuteLine" Stretch="Uniform" Stroke="#FF453A" StrokeThickness="1.5" Visibility="Collapsed"
                              Data="M 8.5,3 L 12,8 M 12,3 L 8.5,8"/>
                      </Grid>
                    </Button>
                    <Slider x:Name="VolSlider" Grid.Column="1" Style="{StaticResource NotchVolumeSlider}" Margin="6,0,6,0" Value="50"/>
                    <TextBlock x:Name="VolPercentText" Grid.Column="2" Text="50%" Foreground="#99FFFFFF" FontSize="10" FontWeight="SemiBold" HorizontalAlignment="Right" VerticalAlignment="Center"/>
                  </Grid>
                </Border>
              </StackPanel>

              <!-- Vertical Hairline Divider -->
              <Border Grid.Column="1" Width="1" Height="148" Background="#1CFFFFFF" HorizontalAlignment="Center" VerticalAlignment="Center"/>

              <!-- Right Column: Connected Devices + Clipboard Card + Quick Actions -->
              <StackPanel Grid.Column="2" VerticalAlignment="Center">
                <!-- Connected Row -->
                <DockPanel Margin="0,0,0,8">
                  <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                    <Ellipse x:Name="HubPeerDot" Width="7" Height="7" Fill="#FF9F0A" Margin="0,0,6,0" VerticalAlignment="Center"/>
                    <TextBlock x:Name="HubPeerSummary" Text="No Devices Nearby" Foreground="#EBFFFFFF" FontSize="11.5" FontWeight="SemiBold" VerticalAlignment="Center"/>
                  </StackPanel>
                  <StackPanel Orientation="Horizontal" DockPanel.Dock="Right" HorizontalAlignment="Right" VerticalAlignment="Center">
                    <StackPanel x:Name="QuickPeerChips" Orientation="Horizontal" Margin="0,0,6,0"/>
                    <Button x:Name="QuickScanBtn" Style="{StaticResource HeaderCircleBtn}" ToolTip="Scan Wi-Fi for nearby devices">
                      <TextBlock Text="↻" FontSize="11" FontWeight="Bold"/>
                    </Button>
                  </StackPanel>
                </DockPanel>

                <!-- Clipboard / Inline Quick Note Box -->
                <Border Background="#11FFFFFF" BorderBrush="#18FFFFFF" BorderThickness="0.8" CornerRadius="11" Padding="10,7" Margin="0,0,0,9">
                  <StackPanel>
                    <DockPanel Margin="0,0,0,4">
                      <TextBlock x:Name="ClipSourceBadge" Text="CLIPBOARD • THIS PC" Foreground="#0A84FF" FontSize="9.5" FontWeight="Bold" VerticalAlignment="Center"/>
                      <Button x:Name="QuickNoteToggleBtn" DockPanel.Dock="Right" HorizontalAlignment="Right" Background="Transparent" BorderThickness="0" Cursor="Hand" FocusVisualStyle="{x:Null}">
                        <TextBlock x:Name="QuickNoteToggleLabel" Text="Quick Note" Foreground="#9EFFFFFF" FontSize="9.5" FontWeight="SemiBold"/>
                      </Button>
                    </DockPanel>

                    <TextBlock x:Name="ClipPreviewText" Text="Copy text on Windows or another device to sync live..."
                               Foreground="#DCEEEEEE" FontSize="11.5" TextWrapping="Wrap" TextTrimming="CharacterEllipsis"
                               MaxHeight="34" MinHeight="31"/>

                    <Grid x:Name="QuickNoteRow" Visibility="Collapsed" MinHeight="31">
                      <Grid.ColumnDefinitions>
                        <ColumnDefinition Width="*"/>
                        <ColumnDefinition Width="52"/>
                      </Grid.ColumnDefinitions>
                      <TextBox x:Name="QuickNoteInput" Grid.Column="0" Background="#16FFFFFF" Foreground="#FFFFFF" CaretBrush="#FFFFFF"
                               BorderBrush="#2CFFFFFF" BorderThickness="0.8" FontSize="11.5" Padding="7,4" Margin="0,0,6,0"
                               VerticalContentAlignment="Center"/>
                      <Button x:Name="QuickNoteSendBtn" Grid.Column="1" Style="{StaticResource BluePrimaryBtn}" Padding="8,4">
                        <TextBlock Text="Send" FontSize="10.5" FontWeight="SemiBold"/>
                      </Button>
                    </Grid>
                  </StackPanel>
                </Border>

                <!-- Primary Action Row: Sync Clip | Send File | Send Folder | Downloads -->
                <DockPanel>
                  <Button x:Name="OpenDownloadsBtn" DockPanel.Dock="Right" Style="{StaticResource FlatCapsuleBtn}" Padding="8,6" ToolTip="Open Downloads Folder">
                    <Path Width="12" Height="10" Stretch="Uniform" Fill="#CCFFFFFF"
                          Data="M 0,1.5 C 0,0.7 0.7,0 1.5,0 H 4.6 L 5.8,1.5 H 10.5 C 11.3,1.5 12,2.2 12,3 V 8.5 C 12,9.3 11.3,10 10.5,10 H 1.5 C 0.7,10 0,9.3 0,8.5 Z"/>
                  </Button>
                  <StackPanel Orientation="Horizontal">
                    <Button x:Name="SyncClipBtn" Style="{StaticResource BluePrimaryBtn}" Padding="11,6" Margin="0,0,6,0">
                      <TextBlock Text="Sync Clip" FontSize="11" FontWeight="SemiBold"/>
                    </Button>
                    <Button x:Name="SendFileBtn" Style="{StaticResource FlatCapsuleBtn}" Background="#22FFFFFF" Padding="11,6" Margin="0,0,6,0">
                      <StackPanel Orientation="Horizontal">
                        <TextBlock x:Name="SendFileBtnLabel" Text="Send File" Foreground="#FFFFFF" FontSize="11" FontWeight="SemiBold"/>
                        <TextBlock x:Name="SendFileChevron" Text=" ▾" Foreground="#B8FFFFFF" FontSize="10" Visibility="Collapsed"/>
                      </StackPanel>
                    </Button>
                    <Button x:Name="SendFolderBtn" Style="{StaticResource FlatCapsuleBtn}" Background="#1AFFFFFF" Padding="10,6" ToolTip="Send all files inside a folder">
                      <TextBlock Text="Folder" Foreground="#E5FFFFFF" FontSize="11" FontWeight="SemiBold"/>
                    </Button>
                  </StackPanel>
                </DockPanel>
              </StackPanel>
            </Grid>

            <!-- TAB 2: Tray Tab (Drag & Drop Zone + Multi-Peer Delivery + Recent Transfers) -->
            <Grid x:Name="TrayTabPanel" Grid.Row="1" Visibility="Collapsed">
              <!-- Multi-target Explorer Drop Picker -->
              <Border x:Name="DropDeliveryCard" Background="#11FFFFFF" CornerRadius="13" Padding="12" Visibility="Collapsed">
                <StackPanel>
                  <DockPanel Margin="0,0,0,6">
                    <TextBlock x:Name="DropDeliveryTitle" Text="Dropped Items Ready to Send" Foreground="#FFFFFF" FontSize="12.5" FontWeight="SemiBold"/>
                    <Button x:Name="CancelDropBtn" DockPanel.Dock="Right" HorizontalAlignment="Right" Background="Transparent" BorderThickness="0" Cursor="Hand" FocusVisualStyle="{x:Null}">
                      <TextBlock Text="Cancel" Foreground="#A8FFFFFF" FontSize="11"/>
                    </Button>
                  </DockPanel>
                  <TextBlock x:Name="DropDeliveryNames" Text="" Foreground="#A8FFFFFF" FontSize="11" TextTrimming="CharacterEllipsis" Margin="0,0,0,10"/>
                  <WrapPanel x:Name="DropTargetButtons"/>
                </StackPanel>
              </Border>

              <!-- Split Tray: Drop Well + Recent Transfers -->
              <Grid x:Name="TraySplitView">
                <Grid.ColumnDefinitions>
                  <ColumnDefinition Width="166"/>
                  <ColumnDefinition Width="12"/>
                  <ColumnDefinition Width="*"/>
                </Grid.ColumnDefinitions>

                <!-- Drop Zone Well (Clickable & Explorer Drop Enabled) -->
                <Grid x:Name="DropWellGrid" Grid.Column="0" Cursor="Hand" Background="Transparent">
                  <Border x:Name="DropWellBg" Background="#0DFFFFFF" CornerRadius="13"/>
                  <Rectangle x:Name="DropWellOutline" RadiusX="13" RadiusY="13" Stroke="#33FFFFFF" StrokeThickness="1.2" StrokeDashArray="4,3"/>
                  <StackPanel VerticalAlignment="Center" HorizontalAlignment="Center" Margin="10">
                    <TextBlock x:Name="DropWellIcon" Text="⇩" Foreground="#D0FFFFFF" FontSize="22" FontWeight="Bold" HorizontalAlignment="Center" Margin="0,0,0,4"/>
                    <TextBlock x:Name="DropWellTitle" Text="Drop Files Here" Foreground="#FFFFFF" FontSize="11.5" FontWeight="SemiBold" HorizontalAlignment="Center"/>
                    <TextBlock Text="Or click to pick files" Foreground="#88FFFFFF" FontSize="9.5" HorizontalAlignment="Center" TextAlignment="Center" Margin="0,2,0,0"/>
                  </StackPanel>
                </Grid>

                <!-- Recent Transfers List -->
                <DockPanel Grid.Column="2">
                  <DockPanel DockPanel.Dock="Top" Margin="0,0,0,6">
                    <TextBlock Text="Recent Transfers" Foreground="#DCFFFFFF" FontSize="11" FontWeight="SemiBold" VerticalAlignment="Center"/>
                    <Button x:Name="TrayOpenFolderBtn" DockPanel.Dock="Right" HorizontalAlignment="Right" Background="Transparent" BorderThickness="0" Cursor="Hand" FocusVisualStyle="{x:Null}">
                      <TextBlock Text="Open Folder" Foreground="#0A84FF" FontSize="10" FontWeight="SemiBold"/>
                    </Button>
                  </DockPanel>
                  <TextBlock x:Name="TrayEmptyLabel" Text="No sent or received files yet." Foreground="#78FFFFFF" FontSize="11"
                             HorizontalAlignment="Center" VerticalAlignment="Center" Visibility="Collapsed"/>
                  <ScrollViewer x:Name="TrayHistoryScroll" MaxHeight="168" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">
                    <StackPanel x:Name="TrayHistoryList"/>
                  </ScrollViewer>
                </DockPanel>
              </Grid>
            </Grid>

            <!-- TAB 3: Alerts / Synced Notification Panel -->
            <DockPanel x:Name="AlertsTabPanel" Grid.Row="1" Visibility="Collapsed">
              <DockPanel DockPanel.Dock="Top" Margin="0,0,0,8">
                <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                  <TextBlock Text="Synced Notifications" Foreground="#DCFFFFFF" FontSize="11.5" FontWeight="SemiBold" VerticalAlignment="Center"/>
                  <TextBlock x:Name="AlertsSummaryCount" Text="" Foreground="#8EFFFFFF" FontSize="10.5" Margin="7,0,0,0" VerticalAlignment="Center"/>
                </StackPanel>
                <Button x:Name="AlertsClearAllBtn" DockPanel.Dock="Right" Style="{StaticResource FlatCapsuleBtn}" Padding="9,3.5" HorizontalAlignment="Right">
                  <TextBlock Text="Clear All" Foreground="#E5FFFFFF" FontSize="10" FontWeight="SemiBold"/>
                </Button>
              </DockPanel>
              <TextBlock x:Name="AlertsEmptyLabel" Text="No notifications from trusted devices yet."
                         Foreground="#82FFFFFF" FontSize="11.5" HorizontalAlignment="Center" VerticalAlignment="Center" Visibility="Collapsed"/>
              <ScrollViewer MaxHeight="168" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">
                <StackPanel x:Name="AlertsListPanel"/>
              </ScrollViewer>
            </DockPanel>

            <!-- TAB 4: Recent Top 5 Phone & WhatsApp Calls + Phone Callback -->
            <DockPanel x:Name="CallsTabPanel" Grid.Row="1" Visibility="Collapsed">
              <DockPanel DockPanel.Dock="Top" Margin="0,0,0,8">
                <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                  <TextBlock Text="Recent Calls (Top 5)" Foreground="#DCFFFFFF" FontSize="11.5" FontWeight="SemiBold" VerticalAlignment="Center"/>
                  <TextBlock x:Name="CallsSummaryCount" Text="" Foreground="#8EFFFFFF" FontSize="10.5" Margin="7,0,0,0" VerticalAlignment="Center"/>
                </StackPanel>
                <Button x:Name="CallsClearBtn" DockPanel.Dock="Right" Style="{StaticResource FlatCapsuleBtn}" Padding="9,3.5" HorizontalAlignment="Right">
                  <TextBlock Text="Clear" Foreground="#E5FFFFFF" FontSize="10" FontWeight="SemiBold"/>
                </Button>
              </DockPanel>
              <Border x:Name="CallbackNumberRow" DockPanel.Dock="Top" Background="#16FFFFFF" BorderBrush="#33FFFFFF" BorderThickness="0.8" CornerRadius="10" Padding="8,6" Margin="0,0,0,8" Visibility="Collapsed">
                <DockPanel>
                  <TextBlock x:Name="CallbackNumberTitle" DockPanel.Dock="Top" Text="Enter phone number to call back on phone" Foreground="#DCFFFFFF" FontSize="10" FontWeight="SemiBold" Margin="0,0,0,5" TextTrimming="CharacterEllipsis"/>
                  <DockPanel>
                    <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
                      <Button x:Name="CallbackDialWaBtn" Style="{StaticResource FlatCapsuleBtn}" Padding="8,3.5" Margin="0,0,4,0">
                        <TextBlock Text="WhatsApp" Foreground="#FF5EF084" FontSize="9.5" FontWeight="SemiBold"/>
                      </Button>
                      <Button x:Name="CallbackDialPhoneBtn" Style="{StaticResource BluePrimaryBtn}" Padding="9,3.5" Margin="0,0,4,0">
                        <TextBlock Text="Phone" FontSize="9.5" FontWeight="SemiBold"/>
                      </Button>
                      <Button x:Name="CallbackNumberCancelBtn" Style="{StaticResource HeaderCircleBtn}" Width="20" Height="20">
                        <TextBlock Text="✕" FontSize="9" FontWeight="Bold"/>
                      </Button>
                    </StackPanel>
                    <TextBox x:Name="CallbackNumberInput" Background="#1AFFFFFF" Foreground="#FFFFFF" CaretBrush="#FFFFFF"
                             BorderBrush="#33FFFFFF" BorderThickness="0.8" FontSize="11" Padding="6,3" Margin="0,0,6,0"
                             VerticalContentAlignment="Center"/>
                  </DockPanel>
                </DockPanel>
              </Border>
              <TextBlock x:Name="CallsEmptyLabel" Text="No Phone or WhatsApp calls captured yet."
                         Foreground="#82FFFFFF" FontSize="11.5" HorizontalAlignment="Center" VerticalAlignment="Center" Visibility="Collapsed"/>
              <ScrollViewer MaxHeight="168" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">
                <StackPanel x:Name="CallsListPanel"/>
              </ScrollViewer>
            </DockPanel>

            <!-- TAB 5: Devices Tab (Peers List + Manual IP + Scan + Clip / Ping / Send File) -->
            <DockPanel x:Name="DevicesTabPanel" Grid.Row="1" Visibility="Collapsed">
              <DockPanel DockPanel.Dock="Top" Margin="0,0,0,8">
                <TextBlock Text="LAN Discovery Active" Foreground="#30D158" FontSize="11" FontWeight="SemiBold" VerticalAlignment="Center"/>
                <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" HorizontalAlignment="Right">
                  <StackPanel x:Name="ManualIpRow" Orientation="Horizontal" Visibility="Collapsed" Margin="0,0,6,0">
                    <TextBox x:Name="ManualIpBox" Width="116" Background="#1AFFFFFF" Foreground="#FFFFFF" CaretBrush="#FFFFFF"
                             BorderBrush="#33FFFFFF" BorderThickness="0.8" FontSize="11" Padding="6,3" Margin="0,0,5,0"
                             VerticalContentAlignment="Center"/>
                    <Button x:Name="ManualIpAddBtn" Style="{StaticResource BluePrimaryBtn}" Padding="9,3" Margin="0,0,4,0">
                      <TextBlock Text="Add" FontSize="10.5" FontWeight="SemiBold"/>
                    </Button>
                    <Button x:Name="ManualIpCancelBtn" Style="{StaticResource HeaderCircleBtn}" Width="20" Height="20">
                      <TextBlock Text="✕" FontSize="9" FontWeight="Bold"/>
                    </Button>
                  </StackPanel>
                  <Button x:Name="ShowAddIpBtn" Style="{StaticResource FlatCapsuleBtn}" Padding="9,4" Margin="0,0,6,0">
                    <TextBlock Text="+ Add IP" Foreground="#FFFFFF" FontSize="10.5" FontWeight="SemiBold"/>
                  </Button>
                  <Button x:Name="DevicesScanBtn" Style="{StaticResource FlatCapsuleBtn}" Padding="9,4">
                    <TextBlock Text="Scan" Foreground="#FFFFFF" FontSize="10.5" FontWeight="SemiBold"/>
                  </Button>
                </StackPanel>
              </DockPanel>

              <TextBlock x:Name="DevicesEmptyLabel" Text="No NearBind devices found on this Wi-Fi network. Click Scan or + Add IP."
                         Foreground="#82FFFFFF" FontSize="11.5" HorizontalAlignment="Center" VerticalAlignment="Center" Visibility="Collapsed"/>
              <ScrollViewer VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">
                <StackPanel x:Name="DevicesListPanel"/>
              </ScrollViewer>
            </DockPanel>
          </Grid>
        </Grid>
      </Grid>
    </Grid>
  </Grid>
</Window>
'@

$reader = [System.Xml.XmlReader]::Create([System.IO.StringReader]::new($xaml))
$win = [System.Windows.Markup.XamlReader]::Load($reader)
$win.Title = "NearBind Notch"
$nearbindIcon = Join-Path $PSScriptRoot 'public\icon.png'
if (Test-Path -LiteralPath $nearbindIcon) {
    $win.Icon = [System.Windows.Media.Imaging.BitmapImage]::new([Uri]$nearbindIcon)
}
[Console]::Error.WriteLine("[notch] xaml_loaded_ms=$($script:notchStartupWatch.ElapsedMilliseconds)")
# WebClient captures the current SynchronizationContext when an async request
# starts. Without a dispatcher context its completion events run on a CLR
# worker thread, where PowerShell event scriptblocks have no runspace and can
# terminate the entire notch process (GetContextFromTLS).
[System.Threading.SynchronizationContext]::SetSynchronizationContext(
    [System.Windows.Threading.DispatcherSynchronizationContext]::new($win.Dispatcher)
)
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class ClipShareWindowSwitch {
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr handle, int command);
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr handle);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr handle);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr handle, out RECT rect);
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left; public int Top; public int Right; public int Bottom; }
}
'@
$script:dashboardHandles = [System.Collections.Generic.List[IntPtr]]::new()
function Hide-DashboardWindow {
    $windows = @(Get-Process msedge -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne 0 -and $_.MainWindowTitle -match 'NearBind' })
    foreach ($process in $windows) {
        if (-not $script:dashboardHandles.Contains($process.MainWindowHandle)) {
            [void]$script:dashboardHandles.Add($process.MainWindowHandle)
        }
        [ClipShareWindowSwitch]::ShowWindow($process.MainWindowHandle, 0) | Out-Null
    }
}
function Show-DashboardWindow {
    $restored = $false
    foreach ($h in @($script:dashboardHandles)) {
        if ($h -ne [IntPtr]::Zero) {
            $cmd = if ([ClipShareWindowSwitch]::IsIconic($h)) { 9 } else { 5 }
            [ClipShareWindowSwitch]::ShowWindow($h, $cmd) | Out-Null
            [ClipShareWindowSwitch]::SetForegroundWindow($h) | Out-Null
            $restored = $true
        }
    }
    return $restored
}
$win.Dispatcher.Add_UnhandledException({
    param($sender, $eventArgs)
    [Console]::Error.WriteLine("[notch] dispatcher_error=$($eventArgs.Exception.ToString())")
    $eventArgs.Handled = $true
})

# Look up UI references cleanly
$notchShell = $win.FindName("NotchShell")
$notchShapePath = $win.FindName("NotchShapePath")
$notchShadow = $win.FindName("NotchShadow")
$notchClipGrid = $win.FindName("NotchClipGrid")
$notchScale = $win.FindName("NotchScale")
$notchTranslate = $win.FindName("NotchTranslate")

$collapsedHeader = $win.FindName("CollapsedHeader")
$collapsedArtBorder = $win.FindName("CollapsedArtBorder")
$collapsedArtImage = $win.FindName("CollapsedArtImage")
$collapsedStatusDot = $win.FindName("CollapsedStatusDot")
$collapsedLeftLabel = $win.FindName("CollapsedLeftLabel")
$collapsedTransferText = $win.FindName("CollapsedTransferText")
$collapsedScreenshotBadge = $win.FindName("CollapsedScreenshotBadge")
$collapsedScreenshotCount = $win.FindName("CollapsedScreenshotCount")
$collapsedWaveBars = $win.FindName("CollapsedWaveBars")
$collapsedPeerDot = $win.FindName("CollapsedPeerDot")
$collapsedPeerCount = $win.FindName("CollapsedPeerCount")

$peekHeader = $win.FindName("PeekHeader")
$peekDot = $win.FindName("PeekDot")
$peekRightMeta = $win.FindName("PeekRightMeta")
$peekBody = $win.FindName("PeekBody")
$peekProgressPanel = $win.FindName("PeekProgressPanel")
$peekDirArrow = $win.FindName("PeekDirArrow")
$peekProgressTitle = $win.FindName("PeekProgressTitle")
$peekProgressPct = $win.FindName("PeekProgressPct")
$peekProgressBar = $win.FindName("PeekProgressBar")
$peekAlertPanel = $win.FindName("PeekAlertPanel")
$peekAlertIconBg = $win.FindName("PeekAlertIconBg")
$peekAlertGlyph = $win.FindName("PeekAlertGlyph")
$peekAlertTitle = $win.FindName("PeekAlertTitle")
$peekAlertSubtitle = $win.FindName("PeekAlertSubtitle")
$peekCallDuration = $win.FindName("PeekCallDuration")
$peekRevealBtn = $win.FindName("PeekRevealBtn")
$peekCallAnswerBtn = $win.FindName("PeekCallAnswerBtn")
$peekCallMuteBtn = $win.FindName("PeekCallMuteBtn")
$peekCallMuteText = $win.FindName("PeekCallMuteText")
$peekCallEndBtn = $win.FindName("PeekCallEndBtn")
$peekCallEndText = $win.FindName("PeekCallEndText")
$peekCallDeclineBtn = $win.FindName("PeekCallDeclineBtn")
$peekCallDeclineText = $win.FindName("PeekCallDeclineText")
$expandedCallBanner = $win.FindName("ExpandedCallBanner")
$expandedNotificationBanner = $win.FindName("ExpandedNotificationBanner")
$expandedNotificationIconBorder = $win.FindName("ExpandedNotificationIconBorder")
$expandedNotificationIcon = $win.FindName("ExpandedNotificationIcon")
$expandedNotificationSource = $win.FindName("ExpandedNotificationSource")
$expandedNotificationTitle = $win.FindName("ExpandedNotificationTitle")
$expandedNotificationMessage = $win.FindName("ExpandedNotificationMessage")
$notifBannerReadBtn = $win.FindName("NotifBannerReadBtn")
$notifBannerReadText = $win.FindName("NotifBannerReadText")
$notifBannerDismissBtn = $win.FindName("NotifBannerDismissBtn")
$notifBannerCloseBtn = $win.FindName("NotifBannerCloseBtn")
$peekNotifReadBtn = $win.FindName("PeekNotifReadBtn")
$peekNotifDismissBtn = $win.FindName("PeekNotifDismissBtn")
$expandedRemotePendingBanner = $win.FindName("ExpandedRemotePendingBanner")
$remotePendingSub = $win.FindName("RemotePendingSub")
$remoteAllowBtn = $win.FindName("RemoteAllowBtn")
$remoteDeclineBtn = $win.FindName("RemoteDeclineBtn")
$expandedRemoteActiveBanner = $win.FindName("ExpandedRemoteActiveBanner")
$remoteActiveLabel = $win.FindName("RemoteActiveLabel")
$remoteBannerStopBtn = $win.FindName("RemoteBannerStopBtn")
$expandedPairingBanner = $win.FindName("ExpandedPairingBanner")
$pairingBannerTitle = $win.FindName("PairingBannerTitle")
$pairingBannerSub = $win.FindName("PairingBannerSub")
$pairingTrustBtn = $win.FindName("PairingTrustBtn")
$pairingDeclineBtn = $win.FindName("PairingDeclineBtn")
$pairingConnectBtn = $win.FindName("PairingConnectBtn")
$expandedCallTitle = $win.FindName("ExpandedCallTitle")
$expandedCallSubtitle = $win.FindName("ExpandedCallSubtitle")
$expandedCallDuration = $win.FindName("ExpandedCallDuration")
$expandedCallAnswerBtn = $win.FindName("ExpandedCallAnswerBtn")
$expandedCallMuteBtn = $win.FindName("ExpandedCallMuteBtn")
$expandedCallMuteText = $win.FindName("ExpandedCallMuteText")
$expandedCallEndBtn = $win.FindName("ExpandedCallEndBtn")
$expandedCallEndText = $win.FindName("ExpandedCallEndText")
$expandedCallDeclineBtn = $win.FindName("ExpandedCallDeclineBtn")
$expandedCallDeclineText = $win.FindName("ExpandedCallDeclineText")

$expandedHeader = $win.FindName("ExpandedHeader")
$expandedBody = $win.FindName("ExpandedBody")
$tabNotchBtn = $win.FindName("TabNotchBtn")
$tabTrayBtn = $win.FindName("TabTrayBtn")
$tabAlertsBtn = $win.FindName("TabAlertsBtn")
$tabCallsBtn = $win.FindName("TabCallsBtn")
$tabDevicesBtn = $win.FindName("TabDevicesBtn")
$trayTabBadge = $win.FindName("TrayTabBadge")
$trayTabBadgeText = $win.FindName("TrayTabBadgeText")
$alertsTabBadge = $win.FindName("AlertsTabBadge")
$alertsTabBadgeText = $win.FindName("AlertsTabBadgeText")
$callsTabBadge = $win.FindName("CallsTabBadge")
$callsTabBadgeText = $win.FindName("CallsTabBadgeText")
$devicesTabBadgeText = $win.FindName("DevicesTabBadgeText")
$headerActivityPill = $win.FindName("HeaderActivityPill")
$headerActivityDot = $win.FindName("HeaderActivityDot")
$headerActivityText = $win.FindName("HeaderActivityText")
$remoteStopBtn = $win.FindName("RemoteStopBtn")
$pinBtn = $win.FindName("PinBtn")
$pinIconText = $win.FindName("PinIconText")
$tuckBtn = $win.FindName("TuckBtn")
$dashboardBtn = $win.FindName("DashboardBtn")
$quitBtn = $win.FindName("QuitBtn")

$pendingScreenshotBanner = $win.FindName("PendingScreenshotBanner")
$acceptShotBtn = $win.FindName("AcceptShotBtn")
$trustShotBtn = $win.FindName("TrustShotBtn")
$dismissShotBtn = $win.FindName("DismissShotBtn")
$shotBannerTitle = $win.FindName("ShotBannerTitle")
$shotBannerSub = $win.FindName("ShotBannerSub")
$expandedTransferBanner = $win.FindName("ExpandedTransferBanner")
$expTransferArrow = $win.FindName("ExpTransferArrow")
$expTransferLabel = $win.FindName("ExpTransferLabel")
$expTransferBar = $win.FindName("ExpTransferBar")
$expTransferPct = $win.FindName("ExpTransferPct")

$notchTabPanel = $win.FindName("NotchTabPanel")
$trayTabPanel = $win.FindName("TrayTabPanel")
$alertsTabPanel = $win.FindName("AlertsTabPanel")
$callsTabPanel = $win.FindName("CallsTabPanel")
$devicesTabPanel = $win.FindName("DevicesTabPanel")
$alertsSummaryCount = $win.FindName("AlertsSummaryCount")
$alertsClearAllBtn = $win.FindName("AlertsClearAllBtn")
$alertsEmptyLabel = $win.FindName("AlertsEmptyLabel")
$alertsListPanel = $win.FindName("AlertsListPanel")
$callsSummaryCount = $win.FindName("CallsSummaryCount")
$callsClearBtn = $win.FindName("CallsClearBtn")
$callbackNumberRow = $win.FindName("CallbackNumberRow")
$callbackNumberTitle = $win.FindName("CallbackNumberTitle")
$callbackNumberInput = $win.FindName("CallbackNumberInput")
$callbackDialWaBtn = $win.FindName("CallbackDialWaBtn")
$callbackDialPhoneBtn = $win.FindName("CallbackDialPhoneBtn")
$callbackNumberCancelBtn = $win.FindName("CallbackNumberCancelBtn")
$callsEmptyLabel = $win.FindName("CallsEmptyLabel")
$callsListPanel = $win.FindName("CallsListPanel")

$mediaFallbackNote = $win.FindName("MediaFallbackNote")
$mediaArtImage = $win.FindName("MediaArtImage")
$mediaAppBadge = $win.FindName("MediaAppBadge")
$mediaAppBadgeChar = $win.FindName("MediaAppBadgeChar")
$mediaTitleText = $win.FindName("MediaTitleText")
$mediaArtistText = $win.FindName("MediaArtistText")
$mediaStatusText = $win.FindName("MediaStatusText")
$mediaSessionBtn = $win.FindName("MediaSessionBtn")
$mediaSessionCountText = $win.FindName("MediaSessionCountText")
$mediaTimelinePanel = $win.FindName("MediaTimelinePanel")
$mediaTimelineSlider = $win.FindName("MediaTimelineSlider")
$mediaCurTimeText = $win.FindName("MediaCurTimeText")
$mediaDurTimeText = $win.FindName("MediaDurTimeText")
$mediaSeekBackBtn = $win.FindName("MediaSeekBackBtn")
$mediaPrevBtn = $win.FindName("MediaPrevBtn")
$mediaPlayBtn = $win.FindName("MediaPlayBtn")
$playGlyph = $win.FindName("PlayGlyph")
$pauseGlyph = $win.FindName("PauseGlyph")
$mediaNextBtn = $win.FindName("MediaNextBtn")
$mediaSeekFwdBtn = $win.FindName("MediaSeekFwdBtn")
$muteBtn = $win.FindName("MuteBtn")
$volSpeakerIcon = $win.FindName("VolSpeakerIcon")
$volWavesIcon = $win.FindName("VolWavesIcon")
$volMuteLine = $win.FindName("VolMuteLine")
$volSlider = $win.FindName("VolSlider")
$volPercentText = $win.FindName("VolPercentText")

$hubPeerDot = $win.FindName("HubPeerDot")
$hubPeerSummary = $win.FindName("HubPeerSummary")
$quickPeerChips = $win.FindName("QuickPeerChips")
$quickScanBtn = $win.FindName("QuickScanBtn")
$clipSourceBadge = $win.FindName("ClipSourceBadge")
$quickNoteToggleBtn = $win.FindName("QuickNoteToggleBtn")
$quickNoteToggleLabel = $win.FindName("QuickNoteToggleLabel")
$clipPreviewText = $win.FindName("ClipPreviewText")
$quickNoteRow = $win.FindName("QuickNoteRow")
$quickNoteInput = $win.FindName("QuickNoteInput")
$quickNoteSendBtn = $win.FindName("QuickNoteSendBtn")
$syncClipBtn = $win.FindName("SyncClipBtn")
$sendFileBtn = $win.FindName("SendFileBtn")
$sendFileBtnLabel = $win.FindName("SendFileBtnLabel")
$sendFileChevron = $win.FindName("SendFileChevron")
$sendFolderBtn = $win.FindName("SendFolderBtn")
$openDownloadsBtn = $win.FindName("OpenDownloadsBtn")

$dropDeliveryCard = $win.FindName("DropDeliveryCard")
$dropDeliveryTitle = $win.FindName("DropDeliveryTitle")
$cancelDropBtn = $win.FindName("CancelDropBtn")
$dropDeliveryNames = $win.FindName("DropDeliveryNames")
$dropTargetButtons = $win.FindName("DropTargetButtons")
$traySplitView = $win.FindName("TraySplitView")
$dropWellGrid = $win.FindName("DropWellGrid")
$dropWellOutline = $win.FindName("DropWellOutline")
$dropWellBg = $win.FindName("DropWellBg")
$dropWellTitle = $win.FindName("DropWellTitle")
$trayOpenFolderBtn = $win.FindName("TrayOpenFolderBtn")
$trayEmptyLabel = $win.FindName("TrayEmptyLabel")
$trayHistoryList = $win.FindName("TrayHistoryList")

$manualIpRow = $win.FindName("ManualIpRow")
$manualIpBox = $win.FindName("ManualIpBox")
$manualIpAddBtn = $win.FindName("ManualIpAddBtn")
$manualIpCancelBtn = $win.FindName("ManualIpCancelBtn")
$showAddIpBtn = $win.FindName("ShowAddIpBtn")
$devicesScanBtn = $win.FindName("DevicesScanBtn")
$devicesEmptyLabel = $win.FindName("DevicesEmptyLabel")
$devicesListPanel = $win.FindName("DevicesListPanel")

# Brushes cache
$bc = [System.Windows.Media.BrushConverter]::new()
function Get-Brush([string]$hex) { return $bc.ConvertFromString($hex) }
$script:brushGreen = Get-Brush "#30D158"
$script:brushBlue = Get-Brush "#0A84FF"
$script:brushRed = Get-Brush "#FF453A"
$script:brushAmber = Get-Brush "#FF9F0A"
$script:brushMuted = Get-Brush "#8E8E93"
$script:brushWhite = Get-Brush "#FFFFFF"
$script:brushSubtleBorder = Get-Brush "#1EFFFFFF"
$script:brushDropBorder = Get-Brush "#D90A84FF"

# State Machine
$script:baseUrl = "http://127.0.0.1:$($env:NEARBIND_PORT)"
if (-not $env:NEARBIND_PORT) { $script:baseUrl = "http://127.0.0.1:52520" }
$script:presentation = "collapsed"  # 'collapsed' | 'peek' | 'expanded'
$script:selectedTab = "notch"       # 'notch' | 'tray' | 'alerts' | 'calls' | 'devices'
$script:isPinnedOpen = $false
$script:isTucked = $false
$script:isDragTargeted = $false
$script:isMenuOpen = $false
$script:isDialogOpen = $false
$script:isEditingInput = $false
$script:isUserAdjustingVol = $false
$script:isMediaPlaying = $false
$script:notchVisible = -not $Prewarm

$script:connectedPeers = @()
$script:pendingScreenshots = @()
$script:activeTransfers = @()
$script:transferHistory = @()
$script:notificationsList = @()
$script:recentCalls = @()
$script:pendingCallbackCall = $null
$script:lastCallsSig = ""
$script:droppedPaths = @()
$script:currentClipboard = ""
$script:lastActivitySeq = 0
$script:currentAlert = $null
$script:activeBannerNotifKey = ""
$script:dismissedBannerNotifKey = ""
$script:lastRemotePendingId = ""
$script:lastPairingPromptSig = ""
$script:pendingRemoteId = ""
$script:activeRemotePeerId = ""
$script:pairingConfirmReqId = ""
$script:currentArtworkB64 = ""
$script:pollInFlight = $false
$script:isHovered = $false

# Dimensions matching macOS HardwareNotchMetrics
$script:W_COLLAPSED = 352.0
$script:H_COLLAPSED = 34.0
$script:W_PEEK = 406.0
$script:H_PEEK = 84.0
$script:W_EXPANDED = 664.0
$script:H_EXPANDED = 252.0
$script:notchAnchor = 'center'
try {
    $savedAnchor = [string](Get-ItemPropertyValue -Path 'HKCU:\Software\ClipShare' -Name 'NotchAnchor' -ErrorAction Stop)
    if ($savedAnchor -in @('left', 'center', 'right')) { $script:notchAnchor = $savedAnchor }
} catch {}

# Concave Hardware Bezier Geometry Builder (exact Apple M4 curve math)
function Build-NotchGeometry([double]$w, [double]$h, [double]$topR, [double]$botR) {
    if ($w -lt 20) { $w = 20 }
    if ($h -lt 12) { $h = 12 }
    $topR = [Math]::Min($topR, [Math]::Min($w / 6.0, $h / 2.0))
    $botR = [Math]::Min($botR, [Math]::Min(($w - 2.0 * $topR) / 2.0, [Math]::Max(0.0, $h - $topR)))

    $sg = New-Object System.Windows.Media.StreamGeometry
    $ctx = $sg.Open()
    $ctx.BeginFigure((New-Object System.Windows.Point(0, 0)), $true, $true)
    $ctx.QuadraticBezierTo((New-Object System.Windows.Point($topR, 0)), (New-Object System.Windows.Point($topR, $topR)), $true, $false)
    $ctx.LineTo((New-Object System.Windows.Point($topR, ($h - $botR))), $true, $false)
    $ctx.QuadraticBezierTo((New-Object System.Windows.Point($topR, $h)), (New-Object System.Windows.Point(($topR + $botR), $h)), $true, $false)
    $ctx.LineTo((New-Object System.Windows.Point(($w - $topR - $botR), $h)), $true, $false)
    $ctx.QuadraticBezierTo((New-Object System.Windows.Point(($w - $topR), $h)), (New-Object System.Windows.Point(($w - $topR), ($h - $botR))), $true, $false)
    $ctx.LineTo((New-Object System.Windows.Point(($w - $topR), $topR)), $true, $false)
    $ctx.QuadraticBezierTo((New-Object System.Windows.Point(($w - $topR), 0)), (New-Object System.Windows.Point($w, 0)), $true, $false)
    $ctx.Close()
    $sg.Freeze()
    return $sg
}

function Update-NotchGeometry {
    $w = $notchShell.ActualWidth
    if ($w -le 1) { $w = $notchShell.Width }
    $h = $notchShell.ActualHeight
    if ($h -le 1) { $h = $notchShell.Height }

    $t = [Math]::Max(0.0, [Math]::Min(1.0, ($h - $script:H_COLLAPSED) / ($script:H_EXPANDED - $script:H_COLLAPSED)))
    $topR = 6.0 + (6.0 * $t)
    $botR = 11.0 + (11.0 * $t)

    $geom = Build-NotchGeometry $w $h $topR $botR
    $notchShapePath.Data = $geom
    $notchClipGrid.Clip = $geom
}

$notchShell.Add_SizeChanged({
    Update-NotchGeometry
    # A transparent 700px WPF window still intercepts Chrome tabs outside the
    # visible 352px shell. Match the real window to the animated shell bounds.
    $width = [Math]::Ceiling($notchShell.ActualWidth)
    if ($width -gt 0 -and [Math]::Abs($win.Width - $width) -ge 1) {
        $win.Width = $width
        Update-NotchWindowPosition
    }
})

# DPI-safe placement within the primary screen work area.
function Update-NotchWindowPosition {
    try {
        $wa = [System.Windows.SystemParameters]::WorkArea
        $left = switch ($script:notchAnchor) {
            'left' { $wa.Left + 16 }
            'right' { $wa.Right - $win.Width - 16 }
            default { $wa.Left + (($wa.Width - $win.Width) / 2.0) }
        }
        $win.Left = [Math]::Round([Math]::Max($wa.Left, [Math]::Min($left, $wa.Right - $win.Width)))
        $win.Top = [Math]::Max(0.0, $wa.Top)
    } catch {}
}

function Set-NotchAnchor([string]$anchor) {
    if ($anchor -notin @('left', 'center', 'right')) { return }
    $script:notchAnchor = $anchor
    Update-NotchWindowPosition
    try {
        New-Item -Path 'HKCU:\Software\ClipShare' -Force | Out-Null
        Set-ItemProperty -Path 'HKCU:\Software\ClipShare' -Name 'NotchAnchor' -Value $anchor
    } catch { [Console]::Error.WriteLine("[notch] could not save position: $($_.Exception.Message)") }
}

$script:displayChangedHandler = [EventHandler]{
    param($s, $e)
    try {
        $win.Dispatcher.BeginInvoke([Action]{ Update-NotchWindowPosition }) | Out-Null
    } catch {}
}
[Microsoft.Win32.SystemEvents]::add_DisplaySettingsChanged($script:displayChangedHandler)

$win.Add_Loaded({
    Update-NotchWindowPosition
    Update-NotchGeometry
})

# Async HTTP helper (zero UI-thread stalls, proxy bypass for 0ms localhost dispatch)
function Invoke-ApiPostAsync([string]$path, $bodyObj) {
    try {
        $requestPath = $path
        $wc = New-Object System.Net.WebClient
        $wc.Headers.Add('X-ClipShare-Session', $SessionToken)
        $wc.Proxy = $null
        $wc.Encoding = [System.Text.Encoding]::UTF8
        $wc.Headers.Add("Content-Type", "application/json")
        $json = if ($null -eq $bodyObj) { "{}" } else { $bodyObj | ConvertTo-Json -Compress -Depth 6 }
        $uploadCompleted = {
            param($sender, $args)
            if ($args.Error -and $requestPath -eq "/api/call/action") {
                $script:peekAlertSubtitle.Text = "Call control failed · check phone permission or call availability"
                $script:expandedCallSubtitle.Text = "Call control failed · check phone permission or call availability"
            } elseif ($args.Error -and $requestPath -eq "/api/call/callback") {
                Set-NotchLocalAlert "Callback Failed" "Ensure your phone is connected & NearBind APK supports calls" "error"
            } elseif (-not $args.Error -and $requestPath -eq "/api/call/callback") {
                try {
                    $result = $args.Result | ConvertFrom-Json
                    $label = if ($result.status -eq "call_requested") { "Call requested on phone" } else { "Action needed on phone" }
                    Set-NotchLocalAlert $label ([string]$result.message) "phone"
                } catch {}
            }
            try { $sender.Dispose() } catch {}
        }.GetNewClosure()
        $wc.Add_UploadStringCompleted($uploadCompleted)
        $wc.UploadStringAsync([Uri]"$($script:baseUrl)$path", "POST", $json)
    } catch {}
}

function Select-NotchTab([string]$tab) {
    $script:selectedTab = $tab
    $notchTabPanel.Visibility = if ($tab -eq "notch") { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    $trayTabPanel.Visibility = if ($tab -eq "tray") { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    $alertsTabPanel.Visibility = if ($tab -eq "alerts") { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    $callsTabPanel.Visibility = if ($tab -eq "calls") { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    $devicesTabPanel.Visibility = if ($tab -eq "devices") { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }

    $tabNotchBtn.Background = if ($tab -eq "notch") { Get-Brush "#29FFFFFF" } else { [System.Windows.Media.Brushes]::Transparent }
    $tabNotchBtn.Foreground = if ($tab -eq "notch") { $script:brushWhite } else { Get-Brush "#94FFFFFF" }
    $tabTrayBtn.Background = if ($tab -eq "tray") { Get-Brush "#29FFFFFF" } else { [System.Windows.Media.Brushes]::Transparent }
    $tabTrayBtn.Foreground = if ($tab -eq "tray") { $script:brushWhite } else { Get-Brush "#94FFFFFF" }
    $tabAlertsBtn.Background = if ($tab -eq "alerts") { Get-Brush "#29FFFFFF" } else { [System.Windows.Media.Brushes]::Transparent }
    $tabAlertsBtn.Foreground = if ($tab -eq "alerts") { $script:brushWhite } else { Get-Brush "#94FFFFFF" }
    $tabCallsBtn.Background = if ($tab -eq "calls") { Get-Brush "#29FFFFFF" } else { [System.Windows.Media.Brushes]::Transparent }
    $tabCallsBtn.Foreground = if ($tab -eq "calls") { $script:brushWhite } else { Get-Brush "#94FFFFFF" }
    $tabDevicesBtn.Background = if ($tab -eq "devices") { Get-Brush "#29FFFFFF" } else { [System.Windows.Media.Brushes]::Transparent }
    $tabDevicesBtn.Foreground = if ($tab -eq "devices") { $script:brushWhite } else { Get-Brush "#94FFFFFF" }

    if ($tab -ne "notch") { Close-QuickNoteInput }
    if ($tab -ne "calls") { Close-CallbackNumberInput }
    if ($tab -ne "devices") { Close-ManualIpInput }
    Update-ExpandedNotchHeight
}

$easeOut = New-Object System.Windows.Media.Animation.QuarticEase
$easeOut.EasingMode = [System.Windows.Media.Animation.EasingMode]::EaseOut
$easeInOut = New-Object System.Windows.Media.Animation.CubicEase
$easeInOut.EasingMode = [System.Windows.Media.Animation.EasingMode]::EaseInOut

function Get-ExpandedNotchHeight {
    # Measure banners and the selected tab with their natural heights. A fixed
    # star row otherwise compresses the player when a live call is shown.
    $expandedBody.InvalidateMeasure()
    $expandedBody.Measure([System.Windows.Size]::new($script:W_EXPANDED, [double]::PositiveInfinity))
    return [Math]::Ceiling($script:H_COLLAPSED + $expandedBody.DesiredSize.Height)
}

function Update-ExpandedNotchHeight {
    if ($script:presentation -ne "expanded") { return }
    $height = Get-ExpandedNotchHeight
    if ([Math]::Abs($height - $script:H_EXPANDED) -lt 1) { return }
    $script:H_EXPANDED = $height
    # Commit the natural height so newly inserted controls never spend an
    # animation frame clipped under a banner.
    $notchShell.BeginAnimation([System.Windows.FrameworkElement]::HeightProperty, $null)
    $notchShell.Height = $height
}

function Set-NotchPresentation([string]$targetState) {
    if ($script:presentation -eq $targetState) { return }
    $script:presentation = $targetState

    $targetW = $script:W_COLLAPSED
    $targetH = $script:H_COLLAPSED
    $durMs = 140
    $ease = $easeInOut

    if ($targetState -eq "peek") {
        $targetW = $script:W_PEEK
        $targetH = $script:H_PEEK
        $durMs = 155
        $ease = $easeOut
    } elseif ($targetState -eq "expanded") {
        $targetW = $script:W_EXPANDED
        $targetH = $script:H_EXPANDED
        $durMs = 165
        $ease = $easeOut
    }

    # Toggle state layers cleanly
    $collapsedHeader.Visibility = if ($targetState -eq "collapsed") { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    $peekHeader.Visibility = if ($targetState -eq "peek") { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    $peekBody.Visibility = if ($targetState -eq "peek") { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    $expandedHeader.Visibility = if ($targetState -eq "expanded") { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    $expandedBody.Visibility = if ($targetState -eq "expanded") { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    if ($targetState -eq "expanded") {
        $script:H_EXPANDED = Get-ExpandedNotchHeight
        $targetH = $script:H_EXPANDED
    }
    $notchShadow.Opacity = if ($targetState -eq "collapsed") { 0.0 } elseif ($targetState -eq "peek") { 0.44 } else { 0.60 }

    $startW = if ($notchShell.ActualWidth -gt 1) { $notchShell.ActualWidth } else { $notchShell.Width }
    $startH = if ($notchShell.ActualHeight -gt 1) { $notchShell.ActualHeight } else { $notchShell.Height }
    $dur = [TimeSpan]::FromMilliseconds($durMs)
    $animW = New-Object System.Windows.Media.Animation.DoubleAnimation($startW, $targetW, $dur)
    $animH = New-Object System.Windows.Media.Animation.DoubleAnimation($startH, $targetH, $dur)
    $animW.EasingFunction = $ease
    $animH.EasingFunction = $ease
    $notchShell.BeginAnimation([System.Windows.FrameworkElement]::WidthProperty, $animW)
    $notchShell.BeginAnimation([System.Windows.FrameworkElement]::HeightProperty, $animH)

    if ($targetState -eq "expanded") {
        $animSX = New-Object System.Windows.Media.Animation.DoubleAnimation(0.97, 1.0, [TimeSpan]::FromMilliseconds(170))
        $animSY = New-Object System.Windows.Media.Animation.DoubleAnimation(0.96, 1.0, [TimeSpan]::FromMilliseconds(170))
        $animSX.EasingFunction = $easeOut
        $animSY.EasingFunction = $easeOut
        $notchScale.BeginAnimation([System.Windows.Media.ScaleTransform]::ScaleXProperty, $animSX)
        $notchScale.BeginAnimation([System.Windows.Media.ScaleTransform]::ScaleYProperty, $animSY)
    }

    if ($targetState -ne "expanded") {
        Close-QuickNoteInput
        Close-CallbackNumberInput
        Close-ManualIpInput
    }
}

function Expand-Interactive([string]$tab = "", [bool]$pin = $false) {
    $script:collapseDelayTimer.Stop()
    $script:tuckTimer.Stop()
    if ($script:isTucked) {
        $script:isTucked = $false
        $win.Opacity = 1.0
    }
    if ($tab) { Select-NotchTab $tab }
    if ($pin) {
        $script:isPinnedOpen = $true
        Update-PinVisual
    }
    Set-NotchPresentation "expanded"
}

function Collapse-ToRestingState {
    if ($script:isDragTargeted -or $script:isMenuOpen -or $script:isDialogOpen -or $script:isEditingInput) { return }
    if ($script:pendingScreenshots.Count -gt 0 -or $script:droppedPaths.Count -gt 0) { return }
    $script:isPinnedOpen = $false
    Update-PinVisual
    $hasUrgentPeek = ($null -ne $script:currentAlert) -or ($script:activeTransfers.Count -gt 0) -or ([bool]$script:pendingRemoteId) -or ([bool]$script:pairingConfirmReqId) -or ($expandedPairingBanner.Visibility -eq [System.Windows.Visibility]::Visible)
    $next = if ($hasUrgentPeek) { "peek" } else { "collapsed" }
    Set-NotchPresentation $next
}

function Update-PinVisual {
    if ($script:isPinnedOpen) {
        $pinBtn.Background = Get-Brush "#380A84FF"
        $pinIconText.Foreground = $script:brushBlue
    } else {
        $pinBtn.Background = Get-Brush "#14FFFFFF"
        $pinIconText.Foreground = Get-Brush "#C8FFFFFF"
    }
}

# Timers (0ms proximity hover expand, snappy leave collapse, peek auto-dismiss, 25s tuck restore)
$script:hoverExpandTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:hoverExpandTimer.Interval = [TimeSpan]::FromMilliseconds(15)
$script:hoverExpandTimer.Add_Tick({
    $script:hoverExpandTimer.Stop()
    if (-not $script:isTucked -and $script:presentation -ne "expanded") {
        Expand-Interactive "" $false
    }
})

$script:enterModeCollapseTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:enterModeCollapseTimer.Interval = [TimeSpan]::FromSeconds(2.6)
$script:enterModeCollapseTimer.Add_Tick({
    $script:enterModeCollapseTimer.Stop()
    if ($script:notchVisible -and -not $script:isHovered -and -not $script:isPinnedOpen -and -not $script:isDragTargeted -and $script:pendingScreenshots.Count -eq 0 -and -not $script:isEditingInput) {
        Collapse-ToRestingState
    }
})

$script:collapseDelayTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:collapseDelayTimer.Interval = [TimeSpan]::FromMilliseconds(110)
$script:collapseDelayTimer.Add_Tick({
    $script:collapseDelayTimer.Stop()
    if ($script:isPinnedOpen -or $script:isMenuOpen -or $script:isDialogOpen -or $script:isDragTargeted -or $script:isEditingInput) { return }
    try {
        if ([System.Windows.Input.Mouse]::LeftButton -eq [System.Windows.Input.MouseButtonState]::Pressed) {
            $script:collapseDelayTimer.Start()
            return
        }
        if (Test-PointerNearNotch 10 10) {
            $script:collapseDelayTimer.Start()
            return
        }
    } catch {}
    $script:isHovered = $false
    Collapse-ToRestingState
})

function Test-PointerNearNotch([double]$hCushion = 16.0, [double]$vCushion = 14.0) {
    try {
        $pt = [System.Windows.Forms.Cursor]::Position
        $src = [System.Windows.PresentationSource]::FromVisual($win)
        $scaleX = if ($src -and $src.CompositionTarget) { $src.CompositionTarget.TransformToDevice.M11 } else { 1.0 }
        $scaleY = if ($src -and $src.CompositionTarget) { $src.CompositionTarget.TransformToDevice.M22 } else { 1.0 }
        if ($scaleX -le 0) { $scaleX = 1.0 }
        if ($scaleY -le 0) { $scaleY = 1.0 }
        $dipX = $pt.X / $scaleX
        $dipY = $pt.Y / $scaleY
        $w = if ($notchShell.ActualWidth -gt 1) { $notchShell.ActualWidth } else { $win.Width }
        $h = if ($notchShell.ActualHeight -gt 1) { $notchShell.ActualHeight } else { $script:H_COLLAPSED }
        $minX = $win.Left - $hCushion
        $maxX = $win.Left + $w + $hCushion
        $minY = [Math]::Max(0.0, $win.Top - 4.0)
        $maxY = $win.Top + $h + $vCushion
        return ($dipX -ge $minX -and $dipX -le $maxX -and $dipY -ge $minY -and $dipY -le $maxY)
    } catch {
        return $false
    }
}

$script:proximityTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:proximityTimer.Interval = [TimeSpan]::FromMilliseconds(45)
$script:proximityTimer.Add_Tick({
    if (-not $script:notchVisible -or $script:isTucked) { return }
    $isCallPeek = ($script:presentation -eq "peek" -and $null -ne $script:currentAlert -and $null -ne $script:currentAlert.call)
    if ($script:presentation -eq "collapsed" -or ($script:presentation -eq "peek" -and -not $isCallPeek)) {
        if (Test-PointerNearNotch 16.0 14.0) {
            $script:isHovered = $true
            $script:collapseDelayTimer.Stop()
            $script:enterModeCollapseTimer.Stop()
            Expand-Interactive "" $false
        }
    } elseif ($script:presentation -eq "expanded") {
        if (Test-PointerNearNotch 10.0 10.0) {
            $script:isHovered = $true
            $script:collapseDelayTimer.Stop()
        } elseif ($script:isHovered -and -not $script:isPinnedOpen -and -not $script:isMenuOpen -and -not $script:isDialogOpen -and -not $script:isDragTargeted -and -not $script:isEditingInput) {
            $script:isHovered = $false
            $script:collapseDelayTimer.Start()
        }
    }
})
$script:proximityTimer.Start()

$script:peekDismissTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:peekDismissTimer.Interval = [TimeSpan]::FromSeconds(3.2)
$script:peekDismissTimer.Add_Tick({
    $script:peekDismissTimer.Stop()
    $script:currentAlert = $null
    $headerActivityPill.Visibility = [System.Windows.Visibility]::Collapsed
    if ($script:presentation -eq "peek" -and -not $script:isPinnedOpen -and $script:activeTransfers.Count -eq 0 -and $script:pendingScreenshots.Count -eq 0) {
        Set-NotchPresentation "collapsed"
    }
})

$script:tuckTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:tuckTimer.Interval = [TimeSpan]::FromSeconds(25)
$script:tuckTimer.Add_Tick({
    $script:tuckTimer.Stop()
    $script:isTucked = $false
    $anim = New-Object System.Windows.Media.Animation.DoubleAnimation($win.Opacity, 1.0, [TimeSpan]::FromMilliseconds(220))
    $win.BeginAnimation([System.Windows.Window]::OpacityProperty, $anim)
})

function Tuck-Temporarily {
    $script:hoverExpandTimer.Stop()
    $script:collapseDelayTimer.Stop()
    $script:isPinnedOpen = $false
    Update-PinVisual
    $script:isTucked = $true
    Set-NotchPresentation "collapsed"
    $win.Opacity = 0.08
    $script:tuckTimer.Stop()
    $script:tuckTimer.Start()
}

# Artwork Base64 + HTTP URL Decoder
$script:currentArtworkUrl = ""
$script:activeMediaSessionId = ""
$script:activeMediaSourceType = ""
$script:mediaSessions = @()
$script:mediaDurationSec = 0.0
$script:isUserScrubbingTimeline = $false
$script:mediaOptimisticUntil = [DateTime]::MinValue

function Format-MediaDuration([double]$sec) {
    if ($sec -lt 0) { $sec = 0 }
    $tot = [int][Math]::Floor($sec)
    $h = [int][Math]::Floor($tot / 3600)
    $m = [int](($tot % 3600) / 60)
    $s = [int]($tot % 60)
    if ($h -gt 0) { return ("{0}:{1:D2}:{2:D2}" -f $h, $m, $s) }
    return ("{0}:{1:D2}" -f $m, $s)
}

function Apply-ArtworkBitmap($bmp) {
    $mediaArtImage.Source = $bmp
    $mediaArtImage.Visibility = [System.Windows.Visibility]::Visible
    $mediaFallbackNote.Visibility = [System.Windows.Visibility]::Collapsed
    $collapsedArtImage.Source = $bmp
    $collapsedArtBorder.Visibility = [System.Windows.Visibility]::Visible
    $collapsedStatusDot.Visibility = [System.Windows.Visibility]::Collapsed
}

function Clear-ArtworkBitmap {
    $mediaArtImage.Visibility = [System.Windows.Visibility]::Collapsed
    $mediaArtImage.Source = $null
    $mediaFallbackNote.Visibility = [System.Windows.Visibility]::Visible
    $collapsedArtBorder.Visibility = [System.Windows.Visibility]::Collapsed
    $collapsedArtImage.Source = $null
    $collapsedStatusDot.Visibility = [System.Windows.Visibility]::Visible
}

function Update-MediaArtworkUI([string]$b64, [string]$artUrl = "") {
    if ($b64 -eq $script:currentArtworkB64 -and $artUrl -eq $script:currentArtworkUrl) { return }
    $script:currentArtworkB64 = $b64
    $script:currentArtworkUrl = $artUrl
    if ($b64) {
        try {
            $bytes = [Convert]::FromBase64String($b64)
            $ms = [System.IO.MemoryStream]::new($bytes)
            $bmp = New-Object System.Windows.Media.Imaging.BitmapImage
            $bmp.BeginInit()
            $bmp.CacheOption = [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad
            $bmp.StreamSource = $ms
            $bmp.EndInit()
            $bmp.Freeze()
            $ms.Dispose()
            Apply-ArtworkBitmap $bmp
            return
        } catch {}
    }
    if ($artUrl -and ($artUrl.StartsWith("http://") -or $artUrl.StartsWith("https://"))) {
        try {
            $wc = New-Object System.Net.WebClient
            $wc.Headers.Add('X-ClipShare-Session', $SessionToken)
            $wc.Add_DownloadDataCompleted({
                param($sender, $args)
                if ($args.Cancelled -or $args.Error -or -not $args.Result) {
                    $script:currentArtworkUrl = ""
                    return
                }
                try {
                    $ms = [System.IO.MemoryStream]::new($args.Result)
                    $bmp = New-Object System.Windows.Media.Imaging.BitmapImage
                    $bmp.BeginInit()
                    $bmp.CacheOption = [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad
                    $bmp.StreamSource = $ms
                    $bmp.EndInit()
                    $bmp.Freeze()
                    $ms.Dispose()
                    $win.Dispatcher.Invoke([action]{ Apply-ArtworkBitmap $bmp })
                } catch { $script:currentArtworkUrl = "" }
            })
            $wc.DownloadDataAsync([Uri]$artUrl)
            return
        } catch {}
    }
    Clear-ArtworkBitmap
}

function Update-PlayPauseUI([bool]$isPlaying) {
    if ($isPlaying) {
        $playGlyph.Visibility = [System.Windows.Visibility]::Collapsed
        $pauseGlyph.Visibility = [System.Windows.Visibility]::Visible
    } else {
        $playGlyph.Visibility = [System.Windows.Visibility]::Visible
        $pauseGlyph.Visibility = [System.Windows.Visibility]::Collapsed
    }
}

function Update-VolumeDisplay([int]$pct) {
    $muted = [FastAudio]::GetMute()
    if ($muted -or $pct -le 0) {
        $volWavesIcon.Visibility = [System.Windows.Visibility]::Collapsed
        $volMuteLine.Visibility = [System.Windows.Visibility]::Visible
    } else {
        $volMuteLine.Visibility = [System.Windows.Visibility]::Collapsed
        $volWavesIcon.Visibility = [System.Windows.Visibility]::Visible
    }
    $volPercentText.Text = "$pct%"
}

function Format-BytesHuman([long]$bytes) {
    if ($bytes -lt 1024) { return "$bytes B" }
    if ($bytes -lt 1048576) { return "{0:0.#} KB" -f ($bytes / 1024.0) }
    if ($bytes -lt 1073741824) { return "{0:0.##} MB" -f ($bytes / 1048576.0) }
    return "{0:0.##} GB" -f ($bytes / 1073741824.0)
}

function Get-KindTint([string]$kind) {
    switch ($kind) {
        "success" { return $script:brushGreen }
        "call" { return $script:brushBlue }
        "call-ended" { return $script:brushMuted }
        "error" { return $script:brushRed }
        "clipboard" { return $script:brushBlue }
        default { return $script:brushAmber }
    }
}

function Get-KindGlyph([string]$kind) {
    switch ($kind) {
        "success" { return "✓" }
        "call" { return "☎" }
        "call-ended" { return "•" }
        "error" { return "!" }
        "clipboard" { return "⌘" }
        default { return "•" }
    }
}

function Set-NotchLocalAlert([string]$title, [string]$subtitle, [string]$kind) {
    $alertObj = [PSCustomObject]@{
        title = $title
        subtitle = $subtitle
        kind = $kind
        localPath = $null
    }
    Apply-AlertUI $alertObj
}

function Update-CallDurationUI {
    $call = $script:currentAlert.call
    if (-not $call -or [string]$call.phase -ne "active" -or [double]$call.startedAt -le 0) {
        $peekCallDuration.Visibility = [System.Windows.Visibility]::Collapsed
        $expandedCallDuration.Visibility = [System.Windows.Visibility]::Collapsed
        return
    }
    $elapsed = [Math]::Max(0, ([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() - [double]$call.startedAt) / 1000.0)
    $duration = [TimeSpan]::FromSeconds([double][Math]::Floor($elapsed))
    $label = "Live call · {0:00}:{1:00}:{2:00}" -f [int][Math]::Floor($duration.TotalHours), $duration.Minutes, $duration.Seconds
    $peekCallDuration.Text = $label
    $expandedCallDuration.Text = $label
    $peekCallDuration.Visibility = [System.Windows.Visibility]::Visible
    $expandedCallDuration.Visibility = [System.Windows.Visibility]::Visible
}

function Decode-PngBase64([string]$b64) {
    if (-not $b64) { return $null }
    try {
        $bytes = [Convert]::FromBase64String($b64)
        $ms = [System.IO.MemoryStream]::new($bytes)
        $bmp = New-Object System.Windows.Media.Imaging.BitmapImage
        $bmp.BeginInit()
        $bmp.CacheOption = [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad
        $bmp.StreamSource = $ms
        $bmp.EndInit()
        $bmp.Freeze()
        $ms.Dispose()
        return $bmp
    } catch { return $null }
}

function Apply-AlertUI($alert) {
    $script:currentAlert = $alert
    if (-not $alert) {
        $script:activeBannerNotifKey = ""
        $peekCallDuration.Visibility = [System.Windows.Visibility]::Collapsed
        $expandedCallDuration.Visibility = [System.Windows.Visibility]::Collapsed
        $headerActivityPill.Visibility = [System.Windows.Visibility]::Collapsed
        $peekAlertPanel.Visibility = [System.Windows.Visibility]::Collapsed
        $peekNotifReadBtn.Visibility = [System.Windows.Visibility]::Collapsed
        $peekNotifDismissBtn.Visibility = [System.Windows.Visibility]::Collapsed
        $peekCallAnswerBtn.Visibility = [System.Windows.Visibility]::Collapsed
        $peekCallMuteBtn.Visibility = [System.Windows.Visibility]::Collapsed
        $peekCallEndBtn.Visibility = [System.Windows.Visibility]::Collapsed
        $peekCallDeclineBtn.Visibility = [System.Windows.Visibility]::Collapsed
        $expandedCallBanner.Visibility = [System.Windows.Visibility]::Collapsed
        $expandedNotificationBanner.Visibility = [System.Windows.Visibility]::Collapsed
        $expandedNotificationIconBorder.Visibility = [System.Windows.Visibility]::Collapsed
        $expandedNotificationIcon.Source = $null
        Update-ExpandedNotchHeight
        return
    }
    $tint = Get-KindTint ([string]$alert.kind)
    $headerActivityDot.Fill = $tint
    $headerActivityText.Text = [string]$alert.title
    $headerActivityPill.Visibility = [System.Windows.Visibility]::Visible

    $peekDot.Fill = $tint
    $peekAlertGlyph.Text = Get-KindGlyph ([string]$alert.kind)
    $peekAlertGlyph.Foreground = $tint
    $peekAlertTitle.Text = [string]$alert.title
    $peekAlertSubtitle.Text = [string]$alert.subtitle
    $hasNotification = $null -ne $alert.notification -and -not $alert.call
    $expandedNotificationBanner.Visibility = if ($hasNotification) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    if ($hasNotification) {
        $note = $alert.notification
        $nKey = [string]$note.key
        $script:activeBannerNotifKey = $nKey
        $peekAlertTitle.Text = [string]$note.title
        $peekAlertSubtitle.Text = [string]$note.message
        $peekAlertPanel.ToolTip = ([string]$note.title + "`n" + [string]$note.message)
        $expandedNotificationSource.Text = ([string]$note.appName + " · " + [string]$note.sourceName)
        $expandedNotificationTitle.Text = [string]$note.title
        $expandedNotificationMessage.Text = [string]$note.message

        $matchingNote = @($script:notificationsList | Where-Object { [string]$_.key -eq $nKey } | Select-Object -First 1)
        $isRead = if ($matchingNote.Count -gt 0) { [bool]$matchingNote[0].read } else { $false }
        $iconB64 = if ($matchingNote.Count -gt 0) { [string]$matchingNote[0].appIcon } else { "" }
        $iconBmp = Decode-PngBase64 $iconB64
        if ($iconBmp) {
            $expandedNotificationIcon.Source = $iconBmp
            $expandedNotificationIconBorder.Visibility = [System.Windows.Visibility]::Visible
        } else {
            $expandedNotificationIcon.Source = $null
            $expandedNotificationIconBorder.Visibility = [System.Windows.Visibility]::Collapsed
        }
        $canActOnNote = [bool]$nKey
        $peekNotifReadBtn.Visibility = if ($canActOnNote -and -not $isRead) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
        $peekNotifDismissBtn.Visibility = if ($canActOnNote) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
        $notifBannerReadBtn.Visibility = if ($canActOnNote) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
        $notifBannerReadText.Text = if ($isRead) { "Mark unread" } else { "Mark read" }
        $notifBannerDismissBtn.Visibility = if ($canActOnNote) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
        $notifBannerCloseBtn.Visibility = [System.Windows.Visibility]::Visible
    } else {
        $script:activeBannerNotifKey = ""
        $peekAlertPanel.ToolTip = $null
        $peekNotifReadBtn.Visibility = [System.Windows.Visibility]::Collapsed
        $peekNotifDismissBtn.Visibility = [System.Windows.Visibility]::Collapsed
        $notifBannerReadBtn.Visibility = [System.Windows.Visibility]::Collapsed
        $notifBannerDismissBtn.Visibility = [System.Windows.Visibility]::Collapsed
        $notifBannerCloseBtn.Visibility = [System.Windows.Visibility]::Collapsed
        $expandedNotificationIconBorder.Visibility = [System.Windows.Visibility]::Collapsed
        $expandedNotificationIcon.Source = $null
    }

    $callActionIds = @()
    if ($alert.call -and $alert.call.actions) { $callActionIds = @($alert.call.actions | ForEach-Object { [string]$_.id }) }
    $phase = [string]$alert.call.phase
    $peekCallAnswerBtn.Visibility = if ($phase -eq "incoming" -and $callActionIds -contains "answer") { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    $hasMuteToggle = ($callActionIds -contains "mute") -or ($callActionIds -contains "unmute")
    $peekCallMuteBtn.Visibility = if (($phase -eq "incoming" -or $phase -eq "active") -and $hasMuteToggle) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    $muteAction = if ($callActionIds -contains "unmute") { "unmute" } else { "mute" }
    $muteLabel = if ($muteAction -eq "unmute") { "Unmute" } elseif ($phase -eq "active") { "Mute mic" } else { "Mute ringer" }
    $peekCallMuteBtn.Tag = $muteAction; $expandedCallMuteBtn.Tag = $muteAction
    $peekCallMuteText.Text = $muteLabel; $expandedCallMuteText.Text = $muteLabel
    $hasEndAction = $callActionIds -contains "end"
    $endLabel = if ($phase -eq "incoming") { "Decline" } else { "End call" }
    $peekCallEndBtn.Tag = "end"
    $expandedCallEndBtn.Tag = "end"
    $peekCallEndText.Text = $endLabel
    $expandedCallEndText.Text = $endLabel
    $hasDeclineAction = $callActionIds -contains "decline"
    $preferDecline = $hasDeclineAction -and $phase -eq "incoming"
    $showEndAction = $hasEndAction -and (-not $preferDecline)
    $showDeclineAction = $hasDeclineAction -and $phase -eq "incoming" -and -not $showEndAction
    $peekCallEndBtn.Visibility = if ($showEndAction) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    $peekCallDeclineBtn.Visibility = if ($showDeclineAction) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    $expandedCallEndBtn.Visibility = if ($showEndAction) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    $expandedCallDeclineBtn.Visibility = if ($showDeclineAction) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    $declineLabel = "Decline"
    $peekCallDeclineBtn.Tag = "decline"
    $expandedCallDeclineBtn.Tag = "decline"
    $peekCallDeclineText.Text = $declineLabel
    $expandedCallDeclineText.Text = $declineLabel
    $expandedCallBanner.Visibility = if ($alert.call) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    $expandedCallTitle.Text = [string]$alert.title
    $expandedCallSubtitle.Text = [string]$alert.subtitle
    $expandedCallAnswerBtn.Visibility = $peekCallAnswerBtn.Visibility
    $expandedCallMuteBtn.Visibility = $peekCallMuteBtn.Visibility
    Update-CallDurationUI
    Update-ExpandedNotchHeight

    if ($alert.localPath -and (Test-Path -LiteralPath ([string]$alert.localPath))) {
        $localP = [string]$alert.localPath
        $peekRevealBtn.Visibility = [System.Windows.Visibility]::Visible
        $peekRevealBtn.Tag = $localP
    } else {
        $peekRevealBtn.Visibility = [System.Windows.Visibility]::Collapsed
        $peekRevealBtn.Tag = $null
    }

    if ($script:activeTransfers.Count -eq 0) {
        $peekAlertPanel.Visibility = [System.Windows.Visibility]::Visible
        $peekProgressPanel.Visibility = [System.Windows.Visibility]::Collapsed
    }

    if ($script:presentation -eq "collapsed" -and -not $script:isTucked) {
        Set-NotchPresentation "peek"
    }
    $script:peekDismissTimer.Stop()
    if (-not $alert.call) {
        $script:peekDismissTimer.Interval = [TimeSpan]::FromSeconds(3.2)
        $script:peekDismissTimer.Start()
    }
}

$peekRevealBtn.Add_Click({
    param($s, $e)
    $e.Handled = $true
    $p = [string]$s.Tag
    if ($p) {
        Invoke-ApiPostAsync "/api/files/reveal" @{ path = $p }
    }
})

function Invoke-PhoneCallAction([string]$action) {
    $call = $script:currentAlert.call
    if (-not $call -or -not $call.sourceId -or -not $call.notificationId) { return }
    Invoke-ApiPostAsync "/api/call/action" @{ sourceId = [string]$call.sourceId; notificationId = [string]$call.notificationId; action = $action }
}
$peekCallAnswerBtn.Add_Click({ param($s, $e) $e.Handled = $true; Invoke-PhoneCallAction "answer" })
$peekCallMuteBtn.Add_Click({ param($s, $e) $e.Handled = $true; Invoke-PhoneCallAction ([string]$s.Tag) })
$peekCallEndBtn.Add_Click({ param($s, $e) $e.Handled = $true; Invoke-PhoneCallAction ([string]$s.Tag) })
$peekCallDeclineBtn.Add_Click({ param($s, $e) $e.Handled = $true; Invoke-PhoneCallAction ([string]$s.Tag) })
$expandedCallAnswerBtn.Add_Click({ param($s, $e) $e.Handled = $true; Invoke-PhoneCallAction "answer" })
$expandedCallMuteBtn.Add_Click({ param($s, $e) $e.Handled = $true; Invoke-PhoneCallAction ([string]$s.Tag) })
$expandedCallEndBtn.Add_Click({ param($s, $e) $e.Handled = $true; Invoke-PhoneCallAction ([string]$s.Tag) })
$expandedCallDeclineBtn.Add_Click({ param($s, $e) $e.Handled = $true; Invoke-PhoneCallAction ([string]$s.Tag) })

function Update-DropDeliveryUI {
    $count = $script:droppedPaths.Count
    $trayCount = $script:pendingScreenshots.Count + $(if ($count -gt 0) { 1 } else { 0 })
    if ($trayCount -gt 0) {
        $trayTabBadge.Visibility = [System.Windows.Visibility]::Visible
        $trayTabBadgeText.Text = "$trayCount"
    } else {
        $trayTabBadge.Visibility = [System.Windows.Visibility]::Collapsed
    }

    if ($count -eq 0) {
        $dropDeliveryCard.Visibility = [System.Windows.Visibility]::Collapsed
        $traySplitView.Visibility = [System.Windows.Visibility]::Visible
        return
    }

    $dropDeliveryCard.Visibility = [System.Windows.Visibility]::Visible
    $traySplitView.Visibility = [System.Windows.Visibility]::Collapsed
    $dropDeliveryTitle.Text = "$count Dropped Item(s) Ready to Send"
    $names = @($script:droppedPaths | ForEach-Object { [System.IO.Path]::GetFileName($_) })
    $dropDeliveryNames.Text = ($names -join ", ")

    $dropTargetButtons.Children.Clear()
    $peers = @($script:connectedPeers | Where-Object { $_ -and $_.address })
    if ($peers.Count -eq 0) {
        $lbl = New-Object System.Windows.Controls.TextBlock
        $lbl.Text = "No connected NearBind devices found yet. Add an IP or wait for discovery."
        $lbl.Foreground = $script:brushAmber
        $lbl.FontSize = 11
        $dropTargetButtons.Children.Add($lbl) | Out-Null
        return
    }

    $allBtn = New-Object System.Windows.Controls.Button
    $allBtn.Style = $win.FindResource("BluePrimaryBtn")
    $allBtn.Padding = New-Object System.Windows.Thickness(12, 6, 12, 6)
    $allBtn.Margin = New-Object System.Windows.Thickness(0, 0, 7, 5)
    $allBtn.Content = "Broadcast All ($($peers.Count))"
    $allBtn.FontSize = 11
    $allBtn.FontWeight = [System.Windows.FontWeights]::SemiBold
    $allBtn.Add_Click({
        $pathsToSend = @($script:droppedPaths)
        $script:droppedPaths = @()
        Update-DropDeliveryUI
        Invoke-ApiPostAsync "/api/send-paths" @{ paths = $pathsToSend }
        Set-NotchLocalAlert "Broadcasting Files" "Sending $($pathsToSend.Count) item(s)..." "info"
        Restore-NotchAfterFileAction
    })
    $dropTargetButtons.Children.Add($allBtn) | Out-Null

    foreach ($p in $peers) {
        $pAddr = [string]$p.address
        $pPort = if ($p.port) { [int]$p.port } else { 52520 }
        $pName = if ($p.name) { [string]$p.name } else { $pAddr }
        $b = New-Object System.Windows.Controls.Button
        $b.Style = $win.FindResource("FlatCapsuleBtn")
        $b.Padding = New-Object System.Windows.Thickness(10, 6, 10, 6)
        $b.Margin = New-Object System.Windows.Thickness(0, 0, 7, 5)
        $b.Content = $pName
        $b.FontSize = 11
        $b.FontWeight = [System.Windows.FontWeights]::Medium
        $b.Tag = [PSCustomObject]@{ address = $pAddr; port = $pPort; name = $pName }
        $b.Add_Click({
            param($s, $e)
            $t = $s.Tag
            $pathsToSend = @($script:droppedPaths)
            $script:droppedPaths = @()
            Update-DropDeliveryUI
            Invoke-ApiPostAsync "/api/send-paths" @{ paths = $pathsToSend; address = [string]$t.address; port = ([int]$t.port) }
            Set-NotchLocalAlert "Sending Files" "To $([string]$t.name)..." "info"
            Restore-NotchAfterFileAction
        })
        $dropTargetButtons.Children.Add($b) | Out-Null
    }
}

$cancelDropBtn.Add_Click({
    $script:droppedPaths = @()
    Update-DropDeliveryUI
    Restore-NotchAfterFileAction
})

function Restore-NotchAfterFileAction {
    if ($null -ne $script:pinBeforeDrop) {
        $script:isPinnedOpen = [bool]$script:pinBeforeDrop
        $script:pinBeforeDrop = $null
        Update-PinVisual
    }
    if (-not $script:isPinnedOpen) { $script:collapseDelayTimer.Start() }
}

$script:lastHistorySig = ""
function Rebuild-TrayHistoryUI($records) {
    $sigParts = @($records | Select-Object -First 12 | ForEach-Object { '{0}|{1}' -f $_.id, $_.status })
    $sig = $sigParts -join ';'
    if ($sig -eq $script:lastHistorySig) { return }
    $script:lastHistorySig = $sig
    $trayHistoryList.Children.Clear()

    if (-not $records -or $records.Count -eq 0) {
        $trayEmptyLabel.Visibility = [System.Windows.Visibility]::Visible
        return
    }
    $trayEmptyLabel.Visibility = [System.Windows.Visibility]::Collapsed

    foreach ($rec in ($records | Select-Object -First 12)) {
        $rowBorder = New-Object System.Windows.Controls.Border
        $rowBorder.Background = Get-Brush "#0DFFFFFF"
        $rowBorder.CornerRadius = New-Object System.Windows.CornerRadius(8)
        $rowBorder.Padding = New-Object System.Windows.Thickness(9, 5, 9, 5)
        $rowBorder.Margin = New-Object System.Windows.Thickness(0, 0, 0, 5)

        $dp = New-Object System.Windows.Controls.DockPanel

        # Right side buttons/status
        $rightPanel = New-Object System.Windows.Controls.StackPanel
        $rightPanel.Orientation = [System.Windows.Controls.Orientation]::Horizontal
        $rightPanel.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
        [System.Windows.Controls.DockPanel]::SetDock($rightPanel, [System.Windows.Controls.Dock]::Right)

        if ($rec.status -eq "FAILED") {
            $failTxt = New-Object System.Windows.Controls.TextBlock
            $failTxt.Text = "Failed"
            $failTxt.Foreground = $script:brushRed
            $failTxt.FontSize = 9.5
            $failTxt.FontWeight = [System.Windows.FontWeights]::SemiBold
            $rightPanel.Children.Add($failTxt) | Out-Null
        } elseif ($rec.localPath) {
            $locPath = [string]$rec.localPath
            $openBtn = New-Object System.Windows.Controls.Button
            $openBtn.Style = $win.FindResource("FlatCapsuleBtn")
            $openBtn.Padding = New-Object System.Windows.Thickness(7, 2, 7, 2)
            $openBtn.Margin = New-Object System.Windows.Thickness(0, 0, 4, 0)
            $openBtn.Content = "Open"
            $openBtn.FontSize = 9.5
            $openBtn.FontWeight = [System.Windows.FontWeights]::SemiBold
            $openBtn.Tag = $locPath
            $openBtn.Add_Click({
                param($s, $e)
                Invoke-ApiPostAsync "/api/files/open" @{ path = [string]$s.Tag }
            })
            $rightPanel.Children.Add($openBtn) | Out-Null

            $revBtn = New-Object System.Windows.Controls.Button
            $revBtn.Style = $win.FindResource("FlatCapsuleBtn")
            $revBtn.Padding = New-Object System.Windows.Thickness(6, 2, 6, 2)
            $revBtn.Content = "↗"
            $revBtn.FontSize = 9.5
            $revBtn.ToolTip = "Reveal in Explorer"
            $revBtn.Tag = $locPath
            $revBtn.Add_Click({
                param($s, $e)
                Invoke-ApiPostAsync "/api/files/reveal" @{ path = [string]$s.Tag }
            })
            $rightPanel.Children.Add($revBtn) | Out-Null
        } else {
            $okTxt = New-Object System.Windows.Controls.TextBlock
            $okTxt.Text = "Sent"
            $okTxt.Foreground = $script:brushGreen
            $okTxt.FontSize = 9.5
            $okTxt.FontWeight = [System.Windows.FontWeights]::SemiBold
            $rightPanel.Children.Add($okTxt) | Out-Null
        }
        $dp.Children.Add($rightPanel) | Out-Null

        # Left direction indicator + title/meta
        $leftStack = New-Object System.Windows.Controls.StackPanel
        $leftStack.Orientation = [System.Windows.Controls.Orientation]::Horizontal
        $leftStack.VerticalAlignment = [System.Windows.VerticalAlignment]::Center

        $isSent = ($rec.direction -eq "SENT")
        $arrow = New-Object System.Windows.Controls.TextBlock
        $arrow.Text = if ($isSent) { "↑" } else { "↓" }
        if ($rec.status -eq "FAILED") { $arrow.Foreground = $script:brushRed }
        elseif ($isSent) { $arrow.Foreground = $script:brushBlue }
        else { $arrow.Foreground = $script:brushGreen }
        $arrow.FontSize = 12
        $arrow.FontWeight = [System.Windows.FontWeights]::Bold
        $arrow.Margin = New-Object System.Windows.Thickness(0, 0, 8, 0)
        $arrow.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
        $leftStack.Children.Add($arrow) | Out-Null

        $textCol = New-Object System.Windows.Controls.StackPanel
        $fname = New-Object System.Windows.Controls.TextBlock
        $fname.Text = [string]$rec.fileName
        $fname.Foreground = $script:brushWhite
        $fname.FontSize = 11
        $fname.FontWeight = [System.Windows.FontWeights]::Medium
        $fname.TextTrimming = [System.Windows.TextTrimming]::CharacterEllipsis
        $fname.MaxWidth = 230
        $textCol.Children.Add($fname) | Out-Null

        $meta = New-Object System.Windows.Controls.TextBlock
        $sizeTxt = Format-BytesHuman ([long]$rec.byteCount)
        $meta.Text = "$([string]$rec.peerName) • $sizeTxt"
        $meta.Foreground = Get-Brush "#88FFFFFF"
        $meta.FontSize = 9.5
        $meta.TextTrimming = [System.Windows.TextTrimming]::CharacterEllipsis
        $meta.MaxWidth = 230
        $textCol.Children.Add($meta) | Out-Null

        $leftStack.Children.Add($textCol) | Out-Null
        $dp.Children.Add($leftStack) | Out-Null

        $rowBorder.Child = $dp
        $trayHistoryList.Children.Add($rowBorder) | Out-Null
    }
}

$script:lastPeersSig = ""
function Rebuild-DevicesUI($peers) {
    $sig = (@($peers | ForEach-Object { "$($_.id)|$($_.address)|$($_.port)|$($_.name)|$($_.targetId)" }) -join ";")
    if ($sig -eq $script:lastPeersSig) { return }
    $script:lastPeersSig = $sig

    $quickPeerChips.Children.Clear()
    $devicesListPanel.Children.Clear()

    $count = if ($peers) { $peers.Count } else { 0 }
    $devicesTabBadgeText.Text = "$count"
    $collapsedPeerCount.Text = "$count"
    $collapsedPeerDot.Fill = if ($count -gt 0) { $script:brushGreen } else { Get-Brush "#66FFFFFF" }
    if (-not $script:isMediaPlaying) {
        $collapsedStatusDot.Fill = if ($count -gt 0) { $script:brushGreen } else { $script:brushAmber }
    }
    $hubPeerDot.Fill = if ($count -gt 0) { $script:brushGreen } else { $script:brushAmber }
    $hubPeerSummary.Text = if ($count -gt 0) { "$count Connected" } else { "No Devices Nearby" }
    $peekRightMeta.Text = if ($count -gt 0) { "$count linked" } else { "Offline" }
    $sendFileChevron.Visibility = if ($count -gt 1) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }

    if ($count -eq 0) {
        $devicesEmptyLabel.Visibility = [System.Windows.Visibility]::Visible
        return
    }
    $devicesEmptyLabel.Visibility = [System.Windows.Visibility]::Collapsed

    foreach ($p in ($peers | Select-Object -First 2)) {
        $shortName = ([string]$p.name -split ' ' | Select-Object -First 1)
        $chip = New-Object System.Windows.Controls.Button
        $chip.Style = $win.FindResource("FlatCapsuleBtn")
        $chip.Padding = New-Object System.Windows.Thickness(7, 2, 7, 2)
        $chip.Margin = New-Object System.Windows.Thickness(0, 0, 4, 0)
        $chip.Content = $shortName
        $chip.FontSize = 10
        $chip.Add_Click({ Expand-Interactive "devices" $true })
        $quickPeerChips.Children.Add($chip) | Out-Null
    }

    foreach ($p in $peers) {
        $pAddr = [string]$p.address
        $pPort = if ($p.port) { [int]$p.port } else { 52520 }
        $pTargetId = if ($p.targetId) { [string]$p.targetId } else { "" }
        $pName = if ($p.name) { [string]$p.name } else { $pAddr }
        $pOs = if ($p.os) { ([string]$p.os).ToUpper() } else { "DEVICE" }

        $card = New-Object System.Windows.Controls.Border
        $card.Background = Get-Brush "#10FFFFFF"
        $card.CornerRadius = New-Object System.Windows.CornerRadius(10)
        $card.Padding = New-Object System.Windows.Thickness(10, 6, 10, 6)
        $card.Margin = New-Object System.Windows.Thickness(0, 0, 0, 6)

        $dp = New-Object System.Windows.Controls.DockPanel

        $actions = New-Object System.Windows.Controls.StackPanel
        $actions.Orientation = [System.Windows.Controls.Orientation]::Horizontal
        $actions.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
        [System.Windows.Controls.DockPanel]::SetDock($actions, [System.Windows.Controls.Dock]::Right)

        $peerTag = [PSCustomObject]@{ address = $pAddr; port = $pPort; name = $pName; targetId = $pTargetId }

        $clipBtn = New-Object System.Windows.Controls.Button
        $clipBtn.Style = $win.FindResource("FlatCapsuleBtn")
        $clipBtn.Padding = New-Object System.Windows.Thickness(8, 4, 8, 4)
        $clipBtn.Margin = New-Object System.Windows.Thickness(0, 0, 5, 0)
        $clipBtn.Content = "Clip"
        $clipBtn.FontSize = 10
        $clipBtn.FontWeight = [System.Windows.FontWeights]::SemiBold
        $clipBtn.Tag = $peerTag
        $clipBtn.Add_Click({
            param($s, $e)
            $t = $s.Tag
            $txt = $script:currentClipboard
            if (-not $txt -or -not $txt.Trim()) {
                Set-NotchLocalAlert "Clipboard Empty" "Copy text on Windows first" "info"
            } else {
                $payload = @{ address = [string]$t.address; port = ([int]$t.port); text = $txt }
                if ($t.targetId) { $payload.targetId = [string]$t.targetId }
                Invoke-ApiPostAsync "/api/send-direct" $payload
                Set-NotchLocalAlert "Sending Text" "To $([string]$t.name)..." "clipboard"
            }
        })
        $actions.Children.Add($clipBtn) | Out-Null

        $pingBtn = New-Object System.Windows.Controls.Button
        $pingBtn.Style = $win.FindResource("FlatCapsuleBtn")
        $pingBtn.Padding = New-Object System.Windows.Thickness(8, 4, 8, 4)
        $pingBtn.Margin = New-Object System.Windows.Thickness(0, 0, 5, 0)
        $pingBtn.Content = "Ping"
        $pingBtn.FontSize = 10
        $pingBtn.FontWeight = [System.Windows.FontWeights]::SemiBold
        $pingBtn.Tag = $peerTag
        $pingBtn.Add_Click({
            param($s, $e)
            $t = $s.Tag
            $payload = @{ address = [string]$t.address; port = ([int]$t.port) }
            if ($t.targetId) { $payload.targetId = [string]$t.targetId }
            Invoke-ApiPostAsync "/api/ring-device" $payload
            Set-NotchLocalAlert "Pinging $([string]$t.name)" "$(if ($t.targetId) { 'Via Group Admin' } else { "$([string]$t.address):$([int]$t.port)" })" "info"
        })
        $actions.Children.Add($pingBtn) | Out-Null

        $sendBtn = New-Object System.Windows.Controls.Button
        $sendBtn.Style = $win.FindResource("BluePrimaryBtn")
        $sendBtn.Padding = New-Object System.Windows.Thickness(9, 4, 9, 4)
        $sendBtn.Content = "Send File"
        $sendBtn.FontSize = 10
        $sendBtn.FontWeight = [System.Windows.FontWeights]::SemiBold
        $sendBtn.Tag = $peerTag
        $sendBtn.Add_Click({
            param($s, $e)
            $t = $s.Tag
            Invoke-PickAndSendFiles ([string]$t.address) ([int]$t.port) ([string]$t.name) ([string]$t.targetId)
        })
        $actions.Children.Add($sendBtn) | Out-Null

        $dp.Children.Add($actions) | Out-Null

        $metaCol = New-Object System.Windows.Controls.StackPanel
        $metaCol.VerticalAlignment = [System.Windows.VerticalAlignment]::Center

        $nameTxt = New-Object System.Windows.Controls.TextBlock
        $nameTxt.Text = $pName
        $nameTxt.Foreground = $script:brushWhite
        $nameTxt.FontSize = 11.5
        $nameTxt.FontWeight = [System.Windows.FontWeights]::SemiBold
        $nameTxt.TextTrimming = [System.Windows.TextTrimming]::CharacterEllipsis
        $metaCol.Children.Add($nameTxt) | Out-Null

        $subTxt = New-Object System.Windows.Controls.TextBlock
        $subTxt.Text = if ($pTargetId) { "$pOs • Group Member (via Admin)" } else { "$pOs • ${pAddr}:$pPort" }
        $subTxt.Foreground = Get-Brush "#8EFFFFFF"
        $subTxt.FontSize = 10
        $metaCol.Children.Add($subTxt) | Out-Null

        $dp.Children.Add($metaCol) | Out-Null
        $card.Child = $dp
        $devicesListPanel.Children.Add($card) | Out-Null
    }
}

# File & Folder Pickers
function Invoke-PickAndSendFiles([string]$targetIp = "", [int]$targetPort = 52520, [string]$targetLabel = "All Devices", [string]$targetId = "") {
    $script:isDialogOpen = $true
    try {
        $ofd = New-Object Microsoft.Win32.OpenFileDialog
        $ofd.Title = "Select Files to Send to $targetLabel"
        $ofd.Multiselect = $true
        $ofd.Filter = "All Files|*.*|Images|*.png;*.jpg;*.jpeg;*.webp;*.heic|PDF Documents|*.pdf|Documents|*.docx;*.txt;*.zip"
        if ($ofd.ShowDialog($win) -eq $true -and $ofd.FileNames.Length -gt 0) {
            $body = @{ paths = @($ofd.FileNames) }
            if ($targetId) { $body.targetId = $targetId }
            elseif ($targetIp) { $body.address = $targetIp; $body.port = $targetPort }
            Invoke-ApiPostAsync "/api/send-paths" $body
            Set-NotchLocalAlert "Preparing Upload" "To $targetLabel ($($ofd.FileNames.Length) item)" "info"
        }
    } finally {
        $script:isDialogOpen = $false
        Restore-NotchAfterFileAction
    }
}

function Invoke-PickAndSendFolder([string]$targetIp = "", [int]$targetPort = 52520, [string]$targetLabel = "All Devices") {
    $script:isDialogOpen = $true
    try {
        $fbd = New-Object System.Windows.Forms.FolderBrowserDialog
        $fbd.Description = "Select a folder to send to $targetLabel"
        if ($fbd.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK -and $fbd.SelectedPath) {
            $body = @{ paths = @($fbd.SelectedPath) }
            if ($targetIp) { $body.address = $targetIp; $body.port = $targetPort }
            Invoke-ApiPostAsync "/api/send-paths" $body
            $fname = [System.IO.Path]::GetFileName($fbd.SelectedPath)
            Set-NotchLocalAlert "Sending Folder" "$fname -> $targetLabel" "info"
        }
    } finally {
        $script:isDialogOpen = $false
        Restore-NotchAfterFileAction
    }
}

$script:lastAlertsSig = ""
function Rebuild-AlertsUI($notifications, [int]$unreadCount = 0) {
    $items = @($notifications | Where-Object { $_ -and $_.key })
    if ($unreadCount -gt 0) {
        $alertsTabBadge.Visibility = [System.Windows.Visibility]::Visible
        $alertsTabBadgeText.Text = "$unreadCount"
        $alertsSummaryCount.Text = "$unreadCount unread"
    } else {
        $alertsTabBadge.Visibility = [System.Windows.Visibility]::Collapsed
        $alertsSummaryCount.Text = if ($items.Count -gt 0) { "$($items.Count) total" } else { "" }
    }

    $sig = (@($items | ForEach-Object { "$([string]$_.key)|$([bool]$_.read)|$([string]$_.title)|$([string]$_.message)|$([string]$_.callPhase)" }) -join ";")
    if ($sig -eq $script:lastAlertsSig) { return }
    $script:lastAlertsSig = $sig
    $alertsListPanel.Children.Clear()

    if ($items.Count -eq 0) {
        $alertsEmptyLabel.Visibility = [System.Windows.Visibility]::Visible
        return
    }
    $alertsEmptyLabel.Visibility = [System.Windows.Visibility]::Collapsed

    foreach ($n in $items) {
        $nKey = [string]$n.key
        $nRead = [bool]$n.read
        $card = New-Object System.Windows.Controls.Border
        $card.Background = if ($nRead) { Get-Brush "#0BFFFFFF" } else { Get-Brush "#160A84FF" }
        $card.BorderBrush = if ($nRead) { Get-Brush "#18FFFFFF" } else { Get-Brush "#380A84FF" }
        $card.BorderThickness = New-Object System.Windows.Thickness(0.8)
        $card.CornerRadius = New-Object System.Windows.CornerRadius(10)
        $card.Padding = New-Object System.Windows.Thickness(10, 7, 10, 7)
        $card.Margin = New-Object System.Windows.Thickness(0, 0, 0, 6)

        $dp = New-Object System.Windows.Controls.DockPanel

        $btnCol = New-Object System.Windows.Controls.StackPanel
        $btnCol.Orientation = [System.Windows.Controls.Orientation]::Horizontal
        $btnCol.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
        [System.Windows.Controls.DockPanel]::SetDock($btnCol, [System.Windows.Controls.Dock]::Right)

        $readBtn = New-Object System.Windows.Controls.Button
        $readBtn.Style = $win.FindResource("FlatCapsuleBtn")
        $readBtn.Padding = New-Object System.Windows.Thickness(8, 3.5, 8, 3.5)
        $readBtn.Margin = New-Object System.Windows.Thickness(0, 0, 5, 0)
        $readBtn.Content = if ($nRead) { "Unread" } else { "Read" }
        $readBtn.FontSize = 9.5
        $readBtn.FontWeight = [System.Windows.FontWeights]::SemiBold
        $readBtn.Tag = [PSCustomObject]@{ key = $nKey; nextRead = (-not $nRead) }
        $readBtn.Add_Click({
            param($s, $e)
            $t = $s.Tag
            Invoke-ApiPostAsync "/api/notifications/read" @{ key = [string]$t.key; read = [bool]$t.nextRead }
            Request-NotchStateRefresh
        })
        $btnCol.Children.Add($readBtn) | Out-Null

        $dismissBtn = New-Object System.Windows.Controls.Button
        $dismissBtn.Style = $win.FindResource("FlatCapsuleBtn")
        $dismissBtn.Padding = New-Object System.Windows.Thickness(8, 3.5, 8, 3.5)
        $dismissBtn.Content = "Dismiss"
        $dismissBtn.FontSize = 9.5
        $dismissBtn.FontWeight = [System.Windows.FontWeights]::SemiBold
        $dismissBtn.Tag = $nKey
        $dismissBtn.Add_Click({
            param($s, $e)
            $k = [string]$s.Tag
            if ($k -eq $script:activeBannerNotifKey) {
                $script:dismissedBannerNotifKey = $k
                Apply-AlertUI $null
            }
            Invoke-ApiPostAsync "/api/notifications/dismiss" @{ key = $k }
            Request-NotchStateRefresh
        })
        $btnCol.Children.Add($dismissBtn) | Out-Null
        $dp.Children.Add($btnCol) | Out-Null

        $infoCol = New-Object System.Windows.Controls.StackPanel
        $infoCol.Margin = New-Object System.Windows.Thickness(0, 0, 10, 0)

        $metaRow = New-Object System.Windows.Controls.StackPanel
        $metaRow.Orientation = [System.Windows.Controls.Orientation]::Horizontal
        $metaRow.Margin = New-Object System.Windows.Thickness(0, 0, 0, 2)

        if (-not $nRead) {
            $dot = New-Object System.Windows.Shapes.Ellipse
            $dot.Width = 6
            $dot.Height = 6
            $dot.Fill = $script:brushBlue
            $dot.Margin = New-Object System.Windows.Thickness(0, 0, 5, 0)
            $dot.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
            $metaRow.Children.Add($dot) | Out-Null
        }

        $iconBmp = Decode-PngBase64 ([string]$n.appIcon)
        if ($iconBmp) {
            $img = New-Object System.Windows.Controls.Image
            $img.Source = $iconBmp
            $img.Width = 13
            $img.Height = 13
            $img.Margin = New-Object System.Windows.Thickness(0, 0, 5, 0)
            $img.Stretch = [System.Windows.Media.Stretch]::UniformToFill
            $metaRow.Children.Add($img) | Out-Null
        }

        $timeLabel = ""
        if ($n.receivedAt) {
            try {
                $dt = [DateTimeOffset]::FromUnixTimeMilliseconds([long]$n.receivedAt).ToLocalTime()
                $timeLabel = " · " + $dt.ToString("HH:mm")
            } catch {}
        }
        $metaTxt = New-Object System.Windows.Controls.TextBlock
        $metaTxt.Text = "$([string]$n.appName) · $([string]$n.sourceName)$timeLabel"
        $metaTxt.Foreground = Get-Brush "#9EFFFFFF"
        $metaTxt.FontSize = 9.5
        $metaTxt.FontWeight = [System.Windows.FontWeights]::SemiBold
        $metaTxt.TextTrimming = [System.Windows.TextTrimming]::CharacterEllipsis
        $metaRow.Children.Add($metaTxt) | Out-Null
        $infoCol.Children.Add($metaRow) | Out-Null

        $titleTxt = New-Object System.Windows.Controls.TextBlock
        $titleTxt.Text = [string]$n.title
        $titleTxt.Foreground = $script:brushWhite
        $titleTxt.FontSize = 11
        $titleTxt.FontWeight = [System.Windows.FontWeights]::SemiBold
        $titleTxt.TextTrimming = [System.Windows.TextTrimming]::CharacterEllipsis
        $infoCol.Children.Add($titleTxt) | Out-Null

        if ($n.message) {
            $msgTxt = New-Object System.Windows.Controls.TextBlock
            $msgTxt.Text = [string]$n.message
            $msgTxt.Foreground = Get-Brush "#C8FFFFFF"
            $msgTxt.FontSize = 10
            $msgTxt.TextWrapping = [System.Windows.TextWrapping]::Wrap
            $msgTxt.MaxHeight = 42
            $msgTxt.TextTrimming = [System.Windows.TextTrimming]::CharacterEllipsis
            $infoCol.Children.Add($msgTxt) | Out-Null
        }

        $dp.Children.Add($infoCol) | Out-Null
        $card.Child = $dp
        $alertsListPanel.Children.Add($card) | Out-Null
    }
}

function Open-CallbackNumberInput($callObj) {
    $script:pendingCallbackCall = $callObj
    $script:isEditingInput = $true
    $disp = if ($callObj -and $callObj.displayName) { [string]$callObj.displayName } else { "caller" }
    $kindLabel = if ($callObj -and ([string]$callObj.callKind) -eq "whatsapp") { "WhatsApp" } else { "Phone" }
    $callbackNumberTitle.Text = "Phone number for $disp ($kindLabel call via phone)"
    $callbackNumberInput.Text = if ($callObj -and $callObj.phoneNumber) { [string]$callObj.phoneNumber } else { "" }
    $callbackNumberRow.Visibility = [System.Windows.Visibility]::Visible
    $win.Activate() | Out-Null
    $callbackNumberInput.Focus() | Out-Null
    $callbackNumberInput.SelectAll()
    if ($script:presentation -eq "expanded" -and $script:selectedTab -eq "calls") {
        Update-ExpandedNotchHeight
    }
}

function Close-CallbackNumberInput {
    $script:pendingCallbackCall = $null
    $script:isEditingInput = $false
    $callbackNumberRow.Visibility = [System.Windows.Visibility]::Collapsed
    if ($script:presentation -eq "expanded" -and $script:selectedTab -eq "calls") {
        Update-ExpandedNotchHeight
    }
}

function Invoke-PhoneCallback($callObj, [string]$phoneNumber, [string]$callKind) {
    $num = ([string]$phoneNumber).Trim()
    $kind = if (([string]$callKind) -eq "whatsapp") { "whatsapp" } else { "phone" }
    $disp = if ($callObj -and $callObj.displayName) { [string]$callObj.displayName } else { $num }
    $payload = @{
        id          = if ($callObj -and $callObj.id) { [string]$callObj.id } else { "" }
        sourceId    = if ($callObj -and $callObj.sourceId) { [string]$callObj.sourceId } else { "" }
        displayName = $disp
        phoneNumber = $num
        callKind    = $kind
    }
    Invoke-ApiPostAsync "/api/call/callback" $payload
    Set-NotchLocalAlert "Requesting callback" "Checking the caller on your phone..." "phone"
    Close-CallbackNumberInput
    Request-NotchStateRefresh
}

function Rebuild-CallsUI($calls) {
    $items = @($calls | Where-Object { $_ -and $_.id } | Select-Object -First 5)
    if ($items.Count -gt 0) {
        $callsTabBadge.Visibility = [System.Windows.Visibility]::Visible
        $callsTabBadgeText.Text = "$($items.Count)"
        $callsSummaryCount.Text = "Phone + WhatsApp"
    } else {
        $callsTabBadge.Visibility = [System.Windows.Visibility]::Collapsed
        $callsSummaryCount.Text = ""
    }

    $sig = (@($items | ForEach-Object { "$([string]$_.id)|$([string]$_.callKind)|$([string]$_.phase)|$([string]$_.displayName)|$([string]$_.phoneNumber)|$([string]$_.timestamp)" }) -join ";")
    if ($sig -eq $script:lastCallsSig) { return }
    $script:lastCallsSig = $sig
    $callsListPanel.Children.Clear()

    if ($items.Count -eq 0) {
        $callsEmptyLabel.Visibility = [System.Windows.Visibility]::Visible
        if ($script:presentation -eq "expanded" -and $script:selectedTab -eq "calls") {
            Update-ExpandedNotchHeight
        }
        return
    }
    $callsEmptyLabel.Visibility = [System.Windows.Visibility]::Collapsed

    foreach ($c in $items) {
        $isWa = (([string]$c.callKind) -eq "whatsapp")
        $card = New-Object System.Windows.Controls.Border
        $card.Background = Get-Brush "#0BFFFFFF"
        $card.BorderBrush = if ($isWa) { Get-Brush "#3230D158" } else { Get-Brush "#320A84FF" }
        $card.BorderThickness = New-Object System.Windows.Thickness(0.8)
        $card.CornerRadius = New-Object System.Windows.CornerRadius(10)
        $card.Padding = New-Object System.Windows.Thickness(10, 7, 10, 7)
        $card.Margin = New-Object System.Windows.Thickness(0, 0, 0, 6)

        $dp = New-Object System.Windows.Controls.DockPanel

        $btnCol = New-Object System.Windows.Controls.StackPanel
        $btnCol.Orientation = [System.Windows.Controls.Orientation]::Horizontal
        $btnCol.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
        [System.Windows.Controls.DockPanel]::SetDock($btnCol, [System.Windows.Controls.Dock]::Right)

        $editBtn = New-Object System.Windows.Controls.Button
        $editBtn.Style = $win.FindResource("FlatCapsuleBtn")
        $editBtn.Padding = New-Object System.Windows.Thickness(8, 3.5, 8, 3.5)
        $editBtn.Margin = New-Object System.Windows.Thickness(0, 0, 5, 0)
        $editBtn.Content = "Edit #"
        $editBtn.FontSize = 9.5
        $editBtn.FontWeight = [System.Windows.FontWeights]::SemiBold
        $editBtn.Tag = $c
        $editBtn.Add_Click({
            param($s, $e)
            Open-CallbackNumberInput $s.Tag
        })
        $btnCol.Children.Add($editBtn) | Out-Null

        $cbBtn = New-Object System.Windows.Controls.Button
        $cbBtn.Style = $win.FindResource("BluePrimaryBtn")
        if ($isWa) { $cbBtn.Background = Get-Brush "#FF1FA855" }
        $cbBtn.Padding = New-Object System.Windows.Thickness(9, 3.5, 9, 3.5)
        $cbBtn.Content = if ($isWa) { "Open WhatsApp" } else { "Call Back" }
        $cbBtn.FontSize = 9.5
        $cbBtn.FontWeight = [System.Windows.FontWeights]::SemiBold
        $cbBtn.Tag = $c
        $cbBtn.Add_Click({
            param($s, $e)
            $callRow = $s.Tag
            Invoke-PhoneCallback $callRow ([string]$callRow.phoneNumber) ([string]$callRow.callKind)
        })
        $btnCol.Children.Add($cbBtn) | Out-Null
        if ($isWa) {
            $phoneBtn = New-Object System.Windows.Controls.Button
            $phoneBtn.Style = $win.FindResource("FlatCapsuleBtn")
            $phoneBtn.Content = "Call via phone"
            $phoneBtn.Padding = New-Object System.Windows.Thickness(9, 3.5, 9, 3.5)
            $phoneBtn.Margin = New-Object System.Windows.Thickness(5, 0, 0, 0)
            $phoneBtn.FontSize = 9.5
            $phoneBtn.Tag = $c
            $phoneBtn.Add_Click({ param($s, $e) Invoke-PhoneCallback $s.Tag ([string]$s.Tag.phoneNumber) "phone" })
            $btnCol.Children.Add($phoneBtn) | Out-Null
        }
        $dp.Children.Add($btnCol) | Out-Null

        $infoCol = New-Object System.Windows.Controls.StackPanel
        $infoCol.Margin = New-Object System.Windows.Thickness(0, 0, 10, 0)

        $metaRow = New-Object System.Windows.Controls.StackPanel
        $metaRow.Orientation = [System.Windows.Controls.Orientation]::Horizontal
        $metaRow.Margin = New-Object System.Windows.Thickness(0, 0, 0, 2)

        $kindPill = New-Object System.Windows.Controls.Border
        $kindPill.CornerRadius = New-Object System.Windows.CornerRadius(5)
        $kindPill.Padding = New-Object System.Windows.Thickness(5, 1, 5, 1)
        $kindPill.Margin = New-Object System.Windows.Thickness(0, 0, 6, 0)
        $kindPill.Background = if ($isWa) { Get-Brush "#2630D158" } else { Get-Brush "#260A84FF" }
        $kindTxt = New-Object System.Windows.Controls.TextBlock
        $kindTxt.Text = if ($isWa) { "WhatsApp Call" } else { "Normal Phone Call" }
        $kindTxt.Foreground = if ($isWa) { Get-Brush "#FF66F08A" } else { Get-Brush "#FF7CC4FF" }
        $kindTxt.FontSize = 9
        $kindTxt.FontWeight = [System.Windows.FontWeights]::Bold
        $kindPill.Child = $kindTxt
        $metaRow.Children.Add($kindPill) | Out-Null

        $phaseText = switch ([string]$c.phase) {
            "incoming" { "Incoming" }
            "outgoing" { "Outgoing" }
            "active"   { "Active" }
            "missed"   { "Missed" }
            default    { "Ended" }
        }
        $timeLabel = ""
        if ($c.timestamp) {
            try {
                $dt = [DateTimeOffset]::FromUnixTimeMilliseconds([long]$c.timestamp).ToLocalTime()
                $timeLabel = " · " + $dt.ToString("HH:mm")
            } catch {}
        }
        $metaTxt = New-Object System.Windows.Controls.TextBlock
        $metaTxt.Text = "$phaseText$timeLabel"
        $metaTxt.Foreground = Get-Brush "#9EFFFFFF"
        $metaTxt.FontSize = 9.5
        $metaTxt.FontWeight = [System.Windows.FontWeights]::SemiBold
        $metaTxt.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
        $metaRow.Children.Add($metaTxt) | Out-Null
        $infoCol.Children.Add($metaRow) | Out-Null

        $nameTxt = New-Object System.Windows.Controls.TextBlock
        $nameTxt.Text = if ($c.displayName) { [string]$c.displayName } else { "Caller" }
        $nameTxt.Foreground = $script:brushWhite
        $nameTxt.FontSize = 11
        $nameTxt.FontWeight = [System.Windows.FontWeights]::SemiBold
        $nameTxt.TextTrimming = [System.Windows.TextTrimming]::CharacterEllipsis
        $infoCol.Children.Add($nameTxt) | Out-Null

        $numPart = if ($c.phoneNumber -and ([string]$c.phoneNumber).Trim()) { ([string]$c.phoneNumber).Trim() } else { "No number detected · tap Call Back to enter" }
        $srcPart = if ($c.sourceName) { " · $([string]$c.sourceName)" } else { "" }
        $subTxt = New-Object System.Windows.Controls.TextBlock
        $subTxt.Text = "$numPart$srcPart"
        $subTxt.Foreground = Get-Brush "#B0FFFFFF"
        $subTxt.FontSize = 9.5
        $subTxt.TextTrimming = [System.Windows.TextTrimming]::CharacterEllipsis
        $infoCol.Children.Add($subTxt) | Out-Null

        $dp.Children.Add($infoCol) | Out-Null
        $card.Child = $dp
        $callsListPanel.Children.Add($card) | Out-Null
    }
    if ($script:presentation -eq "expanded" -and $script:selectedTab -eq "calls") {
        Update-ExpandedNotchHeight
    }
}

# Async Notch State Poller (zero UI block)
function Update-NotchFromServerState($state) {
    if (-not $state) { return }

    if ($Prewarm) {
        $shouldShow = [bool]$state.notchActive
        if ($shouldShow -ne $script:notchVisible) {
            $script:notchVisible = $shouldShow
            if ($shouldShow) {
                Hide-DashboardWindow
                $win.IsHitTestVisible = $true
                $win.Opacity = 1
                Update-NotchWindowPosition
                Expand-Interactive "notch" $false
                $script:enterModeCollapseTimer.Stop()
                $script:enterModeCollapseTimer.Start()
            } else {
                $script:hoverExpandTimer.Stop()
                $script:collapseDelayTimer.Stop()
                $script:enterModeCollapseTimer.Stop()
                $script:isHovered = $false
                $script:isPinnedOpen = $false
                Update-PinVisual
                Set-NotchPresentation "collapsed"
                $win.IsHitTestVisible = $false
                $win.Opacity = 0
                Show-DashboardWindow | Out-Null
            }
        }
    }
    # 1. Peers (Direct trusted + online sibling group members)
    $selfId = [string]$state.deviceId
    $directPeers = @($state.peers | Where-Object { $_ -and $_.address -and [string]$_.id -ne $selfId })
    $knownIds = @{}
    foreach ($dpItem in $directPeers) { $knownIds[[string]$dpItem.id] = $true }
    $combinedPeers = [System.Collections.ArrayList]::new()
    foreach ($dpItem in $directPeers) { [void]$combinedPeers.Add($dpItem) }
    foreach ($gm in @($state.groupMembers)) {
        if ($gm -and $gm.online -and $gm.id -and [string]$gm.id -ne $selfId -and -not $knownIds.ContainsKey([string]$gm.id)) {
            [void]$combinedPeers.Add([PSCustomObject]@{
                id = [string]$gm.id
                name = [string]$gm.name
                os = [string]$gm.os
                address = ""
                port = 52520
                targetId = [string]$gm.id
            })
        }
    }
    $script:connectedPeers = @($combinedPeers)
    Rebuild-DevicesUI $script:connectedPeers

    # 2. Media, Timeline, Sessions & Artwork
    $m = $state.media
    if ($m -and $m.hasMedia -and $m.title) {
        if ([DateTime]::UtcNow -ge $script:mediaOptimisticUntil) {
            $script:isMediaPlaying = [bool]$m.playing
        }
        $script:activeMediaSessionId = [string]$m.sessionId
        $script:activeMediaSourceType = [string]$m.sourceType
        $script:mediaSessions = @($m.sessions)
        $mediaTitleText.Text = [string]$m.title
        $mediaArtistText.Text = if ($m.artist) { [string]$m.artist } else { [string]$m.app }
        $appTag = if ($m.siteName -and $m.app -and $m.siteName -ne $m.app) { "$($m.siteName) • $($m.app)" } elseif ($m.app) { [string]$m.app } else { "Media" }
        $mediaStatusText.Text = "$appTag • $([string]$m.status)"
        $mediaStatusText.Foreground = if ($script:isMediaPlaying) { $script:brushGreen } else { Get-Brush "#78FFFFFF" }

        if ($script:mediaSessions.Count -gt 1) {
            $mediaSessionCountText.Text = "$($script:mediaSessions.Count) ▾"
            $mediaSessionBtn.Visibility = [System.Windows.Visibility]::Visible
        } else {
            $mediaSessionBtn.Visibility = [System.Windows.Visibility]::Collapsed
        }

        $dur = [double]($m.duration)
        $cur = [double]($m.currentTime)
        $script:mediaIsBuffering = [bool]$m.buffering
        $script:mediaDurationSec = $dur
        $optimisticActive = ([DateTime]::UtcNow -lt $script:mediaOptimisticUntil)
        if ($dur -gt 0 -and -not $script:isUserScrubbingTimeline -and -not $optimisticActive) {
            $mediaTimelinePanel.Visibility = [System.Windows.Visibility]::Visible
            $mediaTimelineSlider.Maximum = $dur
            $elapsed = [Math]::Max(0, ([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() - [double]$m.updated) / 1000.0)
            $script:mediaPlaybackRate = if ([double]$m.playbackRate -gt 0) { [double]$m.playbackRate } else { 1.0 }
            $target = if ($script:isMediaPlaying -and -not $script:mediaIsBuffering) { $cur + ($elapsed * $script:mediaPlaybackRate) } else { $cur }
            $script:timelineAnchorPosition = [Math]::Min($dur, [Math]::Max(0, $target))
            $script:timelineAnchorTime = [DateTime]::UtcNow
            $mediaTimelineSlider.Value = $script:timelineAnchorPosition
            $mediaCurTimeText.Text = Format-MediaDuration $script:timelineAnchorPosition
            $mediaDurTimeText.Text = Format-MediaDuration $dur
        } elseif ($dur -le 0) {
            $mediaTimelinePanel.Visibility = [System.Windows.Visibility]::Collapsed
        }

        $mediaAppBadge.Visibility = [System.Windows.Visibility]::Visible
        if ($appTag -match "Spotify") {
            $mediaAppBadge.Background = Get-Brush "#1DB954"
        } elseif ($appTag -match "YouTube|Netflix") {
            $mediaAppBadge.Background = Get-Brush "#FF0033"
        } elseif ($appTag -match "Music") {
            $mediaAppBadge.Background = Get-Brush "#FA243C"
        } else {
            $mediaAppBadge.Background = $script:brushBlue
        }
        if (-not $optimisticActive) { Update-PlayPauseUI $script:isMediaPlaying }
        Update-MediaArtworkUI ([string]$m.artworkBase64) ([string]$m.artworkUrl)

        $collapsedLeftLabel.Text = if ($script:isMediaPlaying) { [string]$m.title } else { "NearBind" }
        $collapsedWaveBars.Visibility = if ($script:isMediaPlaying) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
    } else {
        $script:isMediaPlaying = $false
        $script:activeMediaSessionId = ""
        $script:activeMediaSourceType = ""
        $script:mediaSessions = @()
        $mediaTitleText.Text = "No Media Playing"
        $mediaArtistText.Text = "Play Spotify, Music, or Browser media"
        $mediaStatusText.Text = "Media controls ready"
        $mediaStatusText.Foreground = Get-Brush "#78FFFFFF"
        $mediaSessionBtn.Visibility = [System.Windows.Visibility]::Collapsed
        $mediaTimelinePanel.Visibility = [System.Windows.Visibility]::Collapsed
        $mediaAppBadge.Visibility = [System.Windows.Visibility]::Collapsed
        Update-PlayPauseUI $false
        Update-MediaArtworkUI "" ""
        $collapsedLeftLabel.Text = "NearBind"
        $collapsedWaveBars.Visibility = [System.Windows.Visibility]::Collapsed
    }

    # 3. Volume Sync (Browser Extension tab volume OR 0ms local WASAPI)
    if (-not $script:isUserAdjustingVol) {
        if ($script:activeMediaSourceType -eq "extension" -and $m) {
            $extVol = [int]$m.volume
            if ([Math]::Abs($volSlider.Value - $extVol) -gt 1) {
                $volSlider.Value = $extVol
            }
            if ([bool]$m.muted -or $extVol -le 0) {
                $volWavesIcon.Visibility = [System.Windows.Visibility]::Collapsed
                $volMuteLine.Visibility = [System.Windows.Visibility]::Visible
            } else {
                $volMuteLine.Visibility = [System.Windows.Visibility]::Collapsed
                $volWavesIcon.Visibility = [System.Windows.Visibility]::Visible
            }
            $volPercentText.Text = "$extVol%"
        } else {
            $curVol = [int]([Math]::Round([FastAudio]::GetMasterVolume() * 100))
            if ([Math]::Abs($volSlider.Value - $curVol) -gt 1) {
                $volSlider.Value = $curVol
            }
            Update-VolumeDisplay ([int]$volSlider.Value)
        }
    }

    # 4. Clipboard Preview
    $clipTxt = [string]$state.clipboard
    $script:currentClipboard = $clipTxt
    $src = if ($state.clipboardSource) { ([string]$state.clipboardSource).ToUpper() } else { "THIS PC" }
    $clipSourceBadge.Text = "CLIPBOARD • $src"
    if ($clipTxt -and $clipTxt.Trim()) {
        $clipPreviewText.Text = $clipTxt.Trim()
        $clipPreviewText.Foreground = Get-Brush "#E2FFFFFF"
    } else {
        $clipPreviewText.Text = "Copy text on Windows or another device to sync live..."
        $clipPreviewText.Foreground = Get-Brush "#66FFFFFF"
    }

    # 5. Active Transfers
    $script:activeTransfers = @($state.activeTransfers)
    if ($script:activeTransfers.Count -gt 0) {
        $tr = $script:activeTransfers[0]
        $pct = [int]([Math]::Round([double]$tr.progress * 100.0))
        $isSent = ($tr.direction -eq "SENT")
        $dirWord = if ($isSent) { "Sending" } else { "Receiving" }
        $arrowTxt = if ($isSent) { "↑" } else { "↓" }

        $collapsedTransferText.Text = "$pct%"
        $collapsedTransferText.Visibility = [System.Windows.Visibility]::Visible

        $expandedTransferBanner.Visibility = [System.Windows.Visibility]::Visible
        $expTransferArrow.Text = $arrowTxt
        $expTransferLabel.Text = "$dirWord $([string]$tr.fileName)"
        $expTransferBar.Value = $pct
        $expTransferPct.Text = "$pct%"

        $peekDot.Fill = $script:brushBlue
        $peekDirArrow.Text = $arrowTxt
        $peekProgressTitle.Text = "$dirWord $([string]$tr.fileName)"
        $peekProgressPct.Text = "$pct%"
        $peekProgressBar.Value = $pct
        $peekProgressPanel.Visibility = [System.Windows.Visibility]::Visible
        $peekAlertPanel.Visibility = [System.Windows.Visibility]::Collapsed

        if ($script:presentation -eq "collapsed" -and -not $script:isTucked) {
            Set-NotchPresentation "peek"
        }
    } else {
        $collapsedTransferText.Visibility = [System.Windows.Visibility]::Collapsed
        $expandedTransferBanner.Visibility = [System.Windows.Visibility]::Collapsed
        $peekProgressPanel.Visibility = [System.Windows.Visibility]::Collapsed
        if ($script:currentAlert) {
            $peekAlertPanel.Visibility = [System.Windows.Visibility]::Visible
        } elseif ($script:presentation -eq "peek" -and -not $script:isPinnedOpen -and $script:pendingScreenshots.Count -eq 0) {
            Set-NotchPresentation "collapsed"
        }
    }

    # 6. Pending Screenshots (auto-expands notch like macOS)
    $prevPendingCount = $script:pendingScreenshots.Count
    $script:pendingScreenshots = @($state.pendingScreenshots)
    if ($script:pendingScreenshots.Count -gt 0) {
        $ps = $script:pendingScreenshots[0]
        $pendingScreenshotBanner.Visibility = [System.Windows.Visibility]::Visible
        $shotBannerTitle.Text = "Incoming Screenshot from $([string]$ps.senderName)"
        $shotBannerSub.Text = [string]$ps.originalName
        $collapsedScreenshotBadge.Visibility = [System.Windows.Visibility]::Visible
        $collapsedScreenshotCount.Text = "$($script:pendingScreenshots.Count)"
        if ($prevPendingCount -eq 0 -and -not $script:isTucked -and $script:notchVisible) {
            Expand-Interactive "notch" $false
        }
    } else {
        $pendingScreenshotBanner.Visibility = [System.Windows.Visibility]::Collapsed
        $collapsedScreenshotBadge.Visibility = [System.Windows.Visibility]::Collapsed
    }

    Update-DropDeliveryUI

    # 7. Transfer History in Tray & Synced Notifications Panel
    $script:transferHistory = @($state.transferHistory)
    Rebuild-TrayHistoryUI $script:transferHistory

    $script:notificationsList = @($state.notifications)
    $unreadCount = if ($null -ne $state.unreadNotifications) { [int]$state.unreadNotifications } else { @($script:notificationsList | Where-Object { $_ -and -not $_.read }).Count }
    Rebuild-AlertsUI $script:notificationsList $unreadCount

    $script:recentCalls = @($state.recentCalls)
    Rebuild-CallsUI $script:recentCalls

    # 8. Monotonic Latest Activity Event
    if ($state.latestActivity -and [int]$state.latestActivity.seq -gt $script:lastActivitySeq) {
        $isInitialBootSync = ($script:lastActivitySeq -eq 0)
        $script:lastActivitySeq = [int]$state.latestActivity.seq
        if (-not $isInitialBootSync -or $state.latestActivity.call) {
            Apply-AlertUI $state.latestActivity
        }
    }
    if ($script:activeBannerNotifKey -and $expandedNotificationBanner.Visibility -eq [System.Windows.Visibility]::Visible) {
        $liveNote = @($script:notificationsList | Where-Object { [string]$_.key -eq $script:activeBannerNotifKey } | Select-Object -First 1)
        if ($liveNote.Count -eq 0) {
            $expandedNotificationBanner.Visibility = [System.Windows.Visibility]::Collapsed
            $script:activeBannerNotifKey = ""
        } else {
            $isReadNow = [bool]$liveNote[0].read
            $notifBannerReadText.Text = if ($isReadNow) { "Mark unread" } else { "Mark read" }
            $peekNotifReadBtn.Visibility = if (-not $isReadNow) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
        }
    }

    # 9. Remote Control Approval & Active Session Banners
    $remoteActive = @($state.remoteSession.active | Where-Object { $_ })
    $remotePending = @($state.remoteSession.pending | Where-Object { $_ })
    if ($remotePending.Count -gt 0) {
        $rp = $remotePending[0]
        $rpId = [string]$rp.id
        $script:pendingRemoteId = $rpId
        $expandedRemotePendingBanner.Visibility = [System.Windows.Visibility]::Visible
        $remotePendingSub.Text = "$([string]$rp.name) wants screen & input access"
        if ($rpId -ne $script:lastRemotePendingId) {
            $script:lastRemotePendingId = $rpId
            if (-not $script:isTucked -and $script:notchVisible) {
                if ($script:presentation -eq "collapsed") { Set-NotchPresentation "peek" }
                Expand-Interactive "notch" $false
            }
        }
    } else {
        $script:pendingRemoteId = ""
        $script:lastRemotePendingId = ""
        $expandedRemotePendingBanner.Visibility = [System.Windows.Visibility]::Collapsed
    }

    if ($remoteActive.Count -gt 0) {
        $ra = $remoteActive[0]
        $script:activeRemotePeerId = [string]$ra.peerId
        $expandedRemoteActiveBanner.Visibility = [System.Windows.Visibility]::Visible
        $remoteActiveLabel.Text = "REMOTE ACTIVE • $([string]$ra.name)"
        $collapsedStatusDot.Fill = Get-Brush "#FF453A"
        $collapsedLeftLabel.Text = "REMOTE ACTIVE"
        $collapsedHeader.ToolTip = "Remote control is active. Expand the notch to stop it."
        $headerActivityDot.Fill = Get-Brush "#FF453A"
        $headerActivityText.Text = "Remote control active"
        $headerActivityPill.Visibility = [System.Windows.Visibility]::Visible
        $remoteStopBtn.Visibility = [System.Windows.Visibility]::Visible
        $script:remoteIndicatorShown = $true
    } elseif ($remotePending.Count -gt 0) {
        $script:activeRemotePeerId = ""
        $expandedRemoteActiveBanner.Visibility = [System.Windows.Visibility]::Collapsed
        $collapsedStatusDot.Fill = Get-Brush "#FF9F0A"
        $collapsedLeftLabel.Text = "APPROVAL NEEDED"
        $collapsedHeader.ToolTip = "A trusted device requests remote control approval."
        $headerActivityDot.Fill = Get-Brush "#FF9F0A"
        $headerActivityText.Text = "Remote approval needed"
        $headerActivityPill.Visibility = [System.Windows.Visibility]::Visible
        $remoteStopBtn.Visibility = [System.Windows.Visibility]::Collapsed
        $script:remoteIndicatorShown = $true
    } else {
        $script:activeRemotePeerId = ""
        $expandedRemoteActiveBanner.Visibility = [System.Windows.Visibility]::Collapsed
        if ($script:remoteIndicatorShown) {
            $remoteStopBtn.Visibility = [System.Windows.Visibility]::Collapsed
            $headerActivityPill.Visibility = [System.Windows.Visibility]::Collapsed
            $collapsedHeader.ToolTip = "Hover or click to open NearBind Notch"
            $script:remoteIndicatorShown = $false
        }
    }

    # 10. Interactive Pairing Prompt Banner (Incoming Invite or 6-digit Confirmation)
    $pairState = $state.pairing
    $pairSig = ""
    if ($pairState -and $pairState.role -eq "unpaired" -and $pairState.incoming) {
        $inc = $pairState.incoming
        $pairSig = "inc|$([string]$inc.requestId)|$([string]$inc.code)"
        $expandedPairingBanner.Visibility = [System.Windows.Visibility]::Visible
        if ($inc.code) {
            $pairingBannerTitle.Text = "Pairing Code: $([string]$inc.code)"
            $pairingBannerSub.Text = "Confirm on $([string]$inc.name)"
            $pairingTrustBtn.Visibility = [System.Windows.Visibility]::Collapsed
            $pairingDeclineBtn.Visibility = [System.Windows.Visibility]::Collapsed
            $pairingConnectBtn.Visibility = [System.Windows.Visibility]::Collapsed
        } else {
            $pairingBannerTitle.Text = "Trust Request from $([string]$inc.name)"
            $pairingBannerSub.Text = "Join private sync group?"
            $pairingTrustBtn.Visibility = [System.Windows.Visibility]::Visible
            $pairingDeclineBtn.Visibility = [System.Windows.Visibility]::Visible
            $pairingConnectBtn.Visibility = [System.Windows.Visibility]::Collapsed
        }
        $script:pairingConfirmReqId = ""
    } elseif ($pairState -and $pairState.role -eq "admin" -and $pairState.outgoing) {
        $outMatch = @($pairState.outgoing | Where-Object { $_ -and $_.code } | Select-Object -First 1)
        if ($outMatch.Count -gt 0) {
            $outItem = $outMatch[0]
            $script:pairingConfirmReqId = [string]$outItem.requestId
            $pairSig = "out|$($script:pairingConfirmReqId)|$([string]$outItem.code)"
            $expandedPairingBanner.Visibility = [System.Windows.Visibility]::Visible
            $pairingBannerTitle.Text = "$([string]$outItem.name): $([string]$outItem.code)"
            $pairingBannerSub.Text = "Verify codes match to connect"
            $pairingTrustBtn.Visibility = [System.Windows.Visibility]::Collapsed
            $pairingDeclineBtn.Visibility = [System.Windows.Visibility]::Collapsed
            $pairingConnectBtn.Visibility = [System.Windows.Visibility]::Visible
        } else {
            $script:pairingConfirmReqId = ""
            $expandedPairingBanner.Visibility = [System.Windows.Visibility]::Collapsed
        }
    } else {
        $script:pairingConfirmReqId = ""
        $expandedPairingBanner.Visibility = [System.Windows.Visibility]::Collapsed
    }

    if ($pairSig -and $pairSig -ne $script:lastPairingPromptSig) {
        $script:lastPairingPromptSig = $pairSig
        if (-not $script:isTucked -and $script:notchVisible) {
            Expand-Interactive "notch" $false
        }
    } elseif (-not $pairSig) {
        $script:lastPairingPromptSig = ""
    }
    Update-ExpandedNotchHeight
}

$script:stateWebClient = New-Object System.Net.WebClient
$script:stateWebClient.Headers.Add('X-ClipShare-Session', $SessionToken)
$script:stateWebClient.Encoding = [System.Text.Encoding]::UTF8
$script:stateWebClient.Add_DownloadStringCompleted({
    param($s, $e)
    $script:pollInFlight = $false
    if ($e.Cancelled -or $e.Error -or -not $e.Result) { return }
    try {
        $parsed = $e.Result | ConvertFrom-Json
        Update-NotchFromServerState $parsed
    } catch {}
})

function Request-NotchStateRefresh {
    if ($script:pollInFlight) { return }
    try {
        $script:pollInFlight = $true
        $script:stateWebClient.DownloadStringAsync([Uri]"$($script:baseUrl)/api/notch-state")
    } catch {
        $script:pollInFlight = $false
    }
}

$script:pollTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:pollTimer.Interval = [TimeSpan]::FromMilliseconds(150)
$script:pollTimer.Add_Tick({
    $script:pollTimer.Interval = if ($script:notchVisible) { [TimeSpan]::FromMilliseconds(1100) } else { [TimeSpan]::FromMilliseconds(150) }
    Request-NotchStateRefresh
})
$script:pollTimer.Start()

# Smooth 1s timeline ticker while media is playing (keeps slider synced between GSMTC updates)
$script:timelineTickTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:timelineTickTimer.Interval = [TimeSpan]::FromSeconds(1)
$script:timelineTickTimer.Add_Tick({
    if ($script:isMediaPlaying -and -not $script:mediaIsBuffering -and $script:mediaDurationSec -gt 0 -and -not $script:isUserScrubbingTimeline) {
        $nextPos = [Math]::Min($script:mediaDurationSec, $script:timelineAnchorPosition + (([DateTime]::UtcNow - $script:timelineAnchorTime).TotalSeconds * $script:mediaPlaybackRate))
        $mediaTimelineSlider.Value = $nextPos
        $mediaCurTimeText.Text = Format-MediaDuration $nextPos
    }
    Update-CallDurationUI
})
$script:timelineTickTimer.Start()

# Subtle Equalizer Wave Animation Tick while Music Plays Collapsed
$script:wavePhase = 0
$script:waveTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:waveTimer.Interval = [TimeSpan]::FromMilliseconds(220)
$script:waveTimer.Add_Tick({
    if ($script:isMediaPlaying -and $script:presentation -eq "collapsed") {
        $script:wavePhase = ($script:wavePhase + 1) % 3
        $win.FindName("WaveBar1").Height = if ($script:wavePhase -eq 0) { 10 } elseif ($script:wavePhase -eq 1) { 5 } else { 8 }
        $win.FindName("WaveBar2").Height = if ($script:wavePhase -eq 1) { 11 } elseif ($script:wavePhase -eq 2) { 6 } else { 9 }
        $win.FindName("WaveBar3").Height = if ($script:wavePhase -eq 2) { 10 } elseif ($script:wavePhase -eq 0) { 6 } else { 8 }
    }
})
$script:waveTimer.Start()

# Context Menu Builder (attached cleanly to menu open/close locks)
function Attach-MenuLock($cm) {
    $cm.Add_Opened({ $script:isMenuOpen = $true; $script:collapseDelayTimer.Stop() })
    $cm.Add_Closed({ $script:isMenuOpen = $false })
}

function Style-DarkContextMenu {
    $cm = New-Object System.Windows.Controls.ContextMenu
    $cm.Background = Get-Brush "#141620"
    $cm.Foreground = $script:brushWhite
    $cm.BorderThickness = New-Object System.Windows.Thickness(1)
    $cm.BorderBrush = Get-Brush "#2EFFFFFF"
    Attach-MenuLock $cm
    return $cm
}

function Add-DarkMenuItem($cm, [string]$label, [string]$colorHex, [scriptblock]$handler) {
    $mi = New-Object System.Windows.Controls.MenuItem
    $mi.Header = $label
    $mi.Foreground = Get-Brush $colorHex
    $mi.FontSize = 11.5
    if ($handler) { $mi.Add_Click($handler) }
    $cm.Items.Add($mi) | Out-Null
    return $mi
}

# Mouse Enter / Leave / Click / Right-Click
$notchShell.Add_MouseEnter({
    $script:collapseDelayTimer.Stop()
    $script:enterModeCollapseTimer.Stop()
    $script:isHovered = $true
    $isCallPeek = ($script:presentation -eq "peek" -and $null -ne $script:currentAlert -and $null -ne $script:currentAlert.call)
    if (-not $script:isTucked -and $script:presentation -ne "expanded" -and -not $isCallPeek) {
        Expand-Interactive "" $false
    }
})

$notchShell.Add_MouseLeave({
    $script:hoverExpandTimer.Stop()
    if (-not $script:isPinnedOpen -and -not $script:isMenuOpen -and -not $script:isDialogOpen -and -not $script:isDragTargeted -and -not $script:isEditingInput) {
        if (-not (Test-PointerNearNotch 10.0 10.0)) {
            $script:isHovered = $false
            $script:collapseDelayTimer.Start()
        }
    }
})

$collapsedHeader.Add_MouseLeftButtonUp({
    Expand-Interactive "" $false
})

$peekBody.Add_MouseLeftButtonUp({
    Expand-Interactive "" $false
})

$notchShell.Add_MouseRightButtonUp({
    param($s, $e)
    $e.Handled = $true
    $cm = Style-DarkContextMenu
    if ($script:presentation -eq "expanded") {
        Add-DarkMenuItem $cm "Collapse Notch" "#FFFFFF" { $script:isPinnedOpen = $false; Collapse-ToRestingState } | Out-Null
    } else {
        Add-DarkMenuItem $cm "Expand Notch" "#FFFFFF" { Expand-Interactive "" $true } | Out-Null
    }
    Add-DarkMenuItem $cm "Sync Clipboard to All" "#0A84FF" { Invoke-ApiPostAsync "/api/send-all" @{ syncPcClipboard = $true } } | Out-Null
    Add-DarkMenuItem $cm "Scan Wi-Fi Devices" "#FFFFFF" { Invoke-ApiPostAsync "/api/scan" $null; Set-NotchLocalAlert "Scanning Wi-Fi" "Probing nearby devices..." "info" } | Out-Null
    $cm.Items.Add((New-Object System.Windows.Controls.Separator)) | Out-Null
    Add-DarkMenuItem $cm "Move notch left" "#FFFFFF" { Set-NotchAnchor 'left' } | Out-Null
    Add-DarkMenuItem $cm "Move notch center" "#FFFFFF" { Set-NotchAnchor 'center' } | Out-Null
    Add-DarkMenuItem $cm "Move notch right" "#FFFFFF" { Set-NotchAnchor 'right' } | Out-Null
    $cm.Items.Add((New-Object System.Windows.Controls.Separator)) | Out-Null
    Add-DarkMenuItem $cm "Open NearBind Dashboard" "#FFFFFF" { Restore-Dashboard } | Out-Null
    Add-DarkMenuItem $cm "Tuck Notch for 25 Seconds" "#FFB340" { Tuck-Temporarily } | Out-Null
    $cm.Items.Add((New-Object System.Windows.Controls.Separator)) | Out-Null
    Add-DarkMenuItem $cm "Uninstall NearBind..." "#FF9F0A" { Invoke-UninstallClipShare } | Out-Null
    Add-DarkMenuItem $cm "Quit NearBind" "#FF453A" { Invoke-QuitClipShare } | Out-Null

    $cm.PlacementTarget = $notchShell
    $cm.IsOpen = $true
})

# Drag & Drop (Single Files, Multiple Files, AND Whole Folders from Explorer)
$notchShell.Add_DragEnter({
    param($s, $e)
    if ($e.Data.GetDataPresent([System.Windows.DataFormats]::FileDrop)) {
        $e.Effects = [System.Windows.DragDropEffects]::Copy
        $script:isDragTargeted = $true
        $notchShapePath.Stroke = $script:brushDropBorder
        $notchShapePath.StrokeThickness = 1.6
        $dropWellOutline.Stroke = $script:brushDropBorder
        $dropWellBg.Background = Get-Brush "#260A84FF"
        $dropWellTitle.Text = "Release to Send"
        Expand-Interactive "tray" $false
    } else {
        $e.Effects = [System.Windows.DragDropEffects]::None
    }
    $e.Handled = $true
})

$notchShell.Add_DragOver({
    param($s, $e)
    $e.Effects = if ($e.Data.GetDataPresent([System.Windows.DataFormats]::FileDrop)) { [System.Windows.DragDropEffects]::Copy } else { [System.Windows.DragDropEffects]::None }
    $e.Handled = $true
})

$notchShell.Add_DragLeave({
    $script:isDragTargeted = $false
    $notchShapePath.Stroke = $script:brushSubtleBorder
    $notchShapePath.StrokeThickness = 0.9
    $dropWellOutline.Stroke = Get-Brush "#33FFFFFF"
    $dropWellBg.Background = Get-Brush "#0DFFFFFF"
    $dropWellTitle.Text = "Drop Files Here"
    $script:collapseDelayTimer.Start()
})

$notchShell.Add_Drop({
    param($s, $e)
    $script:isDragTargeted = $false
    $notchShapePath.Stroke = $script:brushSubtleBorder
    $notchShapePath.StrokeThickness = 0.9
    $dropWellOutline.Stroke = Get-Brush "#33FFFFFF"
    $dropWellBg.Background = Get-Brush "#0DFFFFFF"
    $dropWellTitle.Text = "Drop Files Here"

    if ($e.Data.GetDataPresent([System.Windows.DataFormats]::FileDrop)) {
        $dropped = @($e.Data.GetData([System.Windows.DataFormats]::FileDrop))
        if ($dropped.Count -gt 0) {
            $peers = @($script:connectedPeers | Where-Object { $_ -and $_.address })
            if ($peers.Count -eq 1) {
                $only = $peers[0]
                $script:droppedPaths = @()
                Update-DropDeliveryUI
                Invoke-ApiPostAsync "/api/send-paths" @{ paths = $dropped; address = [string]$only.address; port = ([int]$only.port) }
                Set-NotchLocalAlert "Sending Dropped Items" "To $([string]$only.name)..." "info"
            } else {
                $script:droppedPaths = $dropped
                Update-DropDeliveryUI
                $script:pinBeforeDrop = [bool]$script:isPinnedOpen
                Expand-Interactive "tray" $true
            }
        }
    }
    $e.Handled = $true
})

# Header Buttons
$tabNotchBtn.Add_Click({ Select-NotchTab "notch" })
$tabTrayBtn.Add_Click({ Select-NotchTab "tray" })
$tabAlertsBtn.Add_Click({ Select-NotchTab "alerts" })
$tabCallsBtn.Add_Click({ Select-NotchTab "calls" })
$tabDevicesBtn.Add_Click({ Select-NotchTab "devices" })

$alertsClearAllBtn.Add_Click({
    Invoke-ApiPostAsync "/api/notifications/clear" @{}
    Apply-AlertUI $null
    Request-NotchStateRefresh
})

$callsClearBtn.Add_Click({
    Invoke-ApiPostAsync "/api/calls/clear" @{}
    Request-NotchStateRefresh
})
$callbackDialWaBtn.Add_Click({
    Invoke-PhoneCallback $script:pendingCallbackCall $callbackNumberInput.Text "whatsapp"
})
$callbackDialPhoneBtn.Add_Click({
    Invoke-PhoneCallback $script:pendingCallbackCall $callbackNumberInput.Text "phone"
})
$callbackNumberCancelBtn.Add_Click({ Close-CallbackNumberInput })
$callbackNumberInput.Add_KeyDown({
    param($s, $e)
    if ($e.Key -eq [System.Windows.Input.Key]::Return) {
        $kind = if ($script:pendingCallbackCall -and ([string]$script:pendingCallbackCall.callKind) -eq "whatsapp") { "whatsapp" } else { "phone" }
        Invoke-PhoneCallback $script:pendingCallbackCall $callbackNumberInput.Text $kind
    } elseif ($e.Key -eq [System.Windows.Input.Key]::Escape) {
        Close-CallbackNumberInput
    }
})

$peekNotifReadBtn.Add_Click({
    param($s, $e)
    $e.Handled = $true
    if ($script:activeBannerNotifKey) {
        Invoke-ApiPostAsync "/api/notifications/read" @{ key = $script:activeBannerNotifKey; read = $true }
        Apply-AlertUI $null
        Request-NotchStateRefresh
    }
})
$peekNotifDismissBtn.Add_Click({
    param($s, $e)
    $e.Handled = $true
    if ($script:activeBannerNotifKey) {
        $k = $script:activeBannerNotifKey
        Apply-AlertUI $null
        Invoke-ApiPostAsync "/api/notifications/dismiss" @{ key = $k }
        Request-NotchStateRefresh
    }
})
$notifBannerReadBtn.Add_Click({
    if ($script:activeBannerNotifKey) {
        $liveNote = @($script:notificationsList | Where-Object { [string]$_.key -eq $script:activeBannerNotifKey } | Select-Object -First 1)
        $nextRead = if ($liveNote.Count -gt 0) { -not [bool]$liveNote[0].read } else { $true }
        Invoke-ApiPostAsync "/api/notifications/read" @{ key = $script:activeBannerNotifKey; read = $nextRead }
        Request-NotchStateRefresh
    }
})
$notifBannerDismissBtn.Add_Click({
    if ($script:activeBannerNotifKey) {
        $k = $script:activeBannerNotifKey
        Apply-AlertUI $null
        Invoke-ApiPostAsync "/api/notifications/dismiss" @{ key = $k }
        Request-NotchStateRefresh
    }
})
$notifBannerCloseBtn.Add_Click({
    Apply-AlertUI $null
})

$remoteAllowBtn.Add_Click({
    if ($script:pendingRemoteId) {
        Invoke-ApiPostAsync "/api/remote/session/decide" @{ id = $script:pendingRemoteId; accept = $true }
        Request-NotchStateRefresh
    }
})
$remoteDeclineBtn.Add_Click({
    if ($script:pendingRemoteId) {
        Invoke-ApiPostAsync "/api/remote/session/decide" @{ id = $script:pendingRemoteId; accept = $false }
        Request-NotchStateRefresh
    }
})
$remoteBannerStopBtn.Add_Click({
    $body = if ($script:activeRemotePeerId) { @{ peerId = $script:activeRemotePeerId } } else { @{} }
    Invoke-ApiPostAsync "/api/remote/session/revoke" $body
    Request-NotchStateRefresh
})

$pairingTrustBtn.Add_Click({
    Invoke-ApiPostAsync "/api/pair/respond" @{ accept = $true }
    Request-NotchStateRefresh
})
$pairingDeclineBtn.Add_Click({
    Invoke-ApiPostAsync "/api/pair/respond" @{ accept = $false }
    Request-NotchStateRefresh
})
$pairingConnectBtn.Add_Click({
    if ($script:pairingConfirmReqId) {
        Invoke-ApiPostAsync "/api/pair/confirm" @{ requestId = $script:pairingConfirmReqId }
        Request-NotchStateRefresh
    }
})

$pinBtn.Add_Click({
    $script:isPinnedOpen = -not $script:isPinnedOpen
    Update-PinVisual
})
$tuckBtn.Add_Click({ Tuck-Temporarily })

function Restore-Dashboard {
    $win.IsHitTestVisible = $false
    $win.Opacity = 0
    Show-DashboardWindow | Out-Null
    try {
        $wc = New-Object System.Net.WebClient
        $wc.Headers.Add('X-ClipShare-Session', $SessionToken)
        $null = $wc.UploadString("$($script:baseUrl)/api/window/restore", "POST", "{}")
    } catch {
        $win.Opacity = 1
        $win.IsHitTestVisible = $true
        return
    }
    if (-not $Prewarm) { $win.Close() }
}

function Invoke-QuitClipShare {
    try {
        $wc = New-Object System.Net.WebClient
        $wc.Headers.Add('X-ClipShare-Session', $SessionToken)
        $null = $wc.UploadString("$($script:baseUrl)/api/app/quit", "POST", "{}")
    } catch {}
    $win.Close()
}

function Invoke-UninstallClipShare {
    $script:isDialogOpen = $true
    $ans = [System.Windows.MessageBox]::Show(
        "Completely uninstall NearBind from this PC?`n`nThis stops background services, removes Startup entries, uninstalls app files, clears registry keys, and removes app data (personal Downloads stay safe).",
        "Uninstall NearBind",
        [System.Windows.MessageBoxButton]::YesNo,
        [System.Windows.MessageBoxImage]::Warning
    )
    $script:isDialogOpen = $false
    if ($ans -ne [System.Windows.MessageBoxResult]::Yes) { return }
    try {
        $wc = New-Object System.Net.WebClient
        $wc.Headers.Add('X-ClipShare-Session', $SessionToken)
        $wc.Headers["Content-Type"] = "application/json"
        $null = $wc.UploadString("$($script:baseUrl)/api/app/uninstall", "POST", "{}")
    } catch {}
    $win.Close()
}

$dashboardBtn.Add_Click({ Restore-Dashboard })
$remoteStopBtn.Add_Click({ Invoke-ApiPostAsync "/api/remote/session/revoke" @{} })
$quitBtn.Add_Click({ Invoke-QuitClipShare })

# Incoming Screenshot Actions
$acceptShotBtn.Add_Click({
    if ($script:pendingScreenshots.Count -eq 0) { return }
    $id = [string]$script:pendingScreenshots[0].id
    Invoke-ApiPostAsync "/api/pending-screenshots/resolve" @{ id = $id; accept = $true; alwaysTrust = $false }
    Request-NotchStateRefresh
})
$trustShotBtn.Add_Click({
    if ($script:pendingScreenshots.Count -eq 0) { return }
    $id = [string]$script:pendingScreenshots[0].id
    Invoke-ApiPostAsync "/api/pending-screenshots/resolve" @{ id = $id; accept = $true; alwaysTrust = $true }
    Request-NotchStateRefresh
})
$dismissShotBtn.Add_Click({
    if ($script:pendingScreenshots.Count -eq 0) { return }
    $id = [string]$script:pendingScreenshots[0].id
    Invoke-ApiPostAsync "/api/pending-screenshots/resolve" @{ id = $id; accept = $false }
    Request-NotchStateRefresh
})

# Media, Timeline Scrubbing, Multi-Session Picker & Volume Handlers
$mediaSessionBtn.Add_Click({
    if ($script:mediaSessions.Count -le 1) { return }
    $cm = Style-DarkContextMenu
    foreach ($sess in $script:mediaSessions) {
        $prefix = if ($sess.playing) { "▶ " } else { "⏸ " }
        $label = "$prefix$([string]$sess.title) ($([string]$sess.browserOrApp))"
        if ($label.Length -gt 54) { $label = $label.Substring(0, 54) + "..." }
        $sid = [string]$sess.sessionId
        $color = if ($sid -eq $script:activeMediaSessionId) { "#0A84FF" } else { "#FFFFFF" }
        $mi = Add-DarkMenuItem $cm $label $color $null
        $mi.Tag = $sid
        $mi.Add_Click({
            param($s, $e)
            $chosen = [string]$s.Tag
            $script:activeMediaSessionId = $chosen
            Invoke-ApiPostAsync "/api/media/control" @{ action = "select_session"; sessionId = $chosen }
            Request-NotchStateRefresh
        })
    }
    $cm.PlacementTarget = $mediaSessionBtn
    $cm.IsOpen = $true
})

$mediaTimelineSlider.Add_PreviewMouseDown({ $script:isUserScrubbingTimeline = $true })
$mediaTimelineSlider.Add_PreviewMouseUp({
    $script:isUserScrubbingTimeline = $false
    $script:mediaOptimisticUntil = [DateTime]::UtcNow.AddMilliseconds(1800)
    $targetPos = [double]$mediaTimelineSlider.Value
    $script:timelineAnchorPosition = $targetPos
    $script:timelineAnchorTime = [DateTime]::UtcNow
    $mediaCurTimeText.Text = Format-MediaDuration $targetPos
    Invoke-ApiPostAsync "/api/media/control" @{ action = "seek_to"; sessionId = $script:activeMediaSessionId; position = $targetPos }
})

$mediaSeekBackBtn.Add_Click({
    $script:mediaOptimisticUntil = [DateTime]::UtcNow.AddMilliseconds(1400)
    if ($script:mediaDurationSec -gt 0) {
        $targetPos = [Math]::Max(0, [double]$mediaTimelineSlider.Value - 10.0)
        $mediaTimelineSlider.Value = $targetPos
        $script:timelineAnchorPosition = $targetPos
        $script:timelineAnchorTime = [DateTime]::UtcNow
        $mediaCurTimeText.Text = Format-MediaDuration $targetPos
        Invoke-ApiPostAsync "/api/media/control" @{ action = "seek_to"; sessionId = $script:activeMediaSessionId; position = $targetPos }
    } else {
        Invoke-ApiPostAsync "/api/media/control" @{ action = "seek_-10"; sessionId = $script:activeMediaSessionId }
    }
})
$mediaPrevBtn.Add_Click({
    $script:mediaOptimisticUntil = [DateTime]::UtcNow.AddMilliseconds(1200)
    if ($script:activeMediaSourceType -ne "extension") { [FastAudio]::PressKey(0xB1) }
    else { Invoke-ApiPostAsync "/api/media/control" @{ action = "prev"; sessionId = $script:activeMediaSessionId } }
})
$mediaPlayBtn.Add_Click({
    $script:mediaOptimisticUntil = [DateTime]::UtcNow.AddSeconds(2)
    $script:timelineAnchorPosition = [double]$mediaTimelineSlider.Value
    $script:timelineAnchorTime = [DateTime]::UtcNow
    $script:isMediaPlaying = -not $script:isMediaPlaying
    Update-PlayPauseUI $script:isMediaPlaying
    if ($script:activeMediaSourceType -ne "extension") { [FastAudio]::PressKey(0xB3) }
    else { Invoke-ApiPostAsync "/api/media/control" @{ action = "playpause"; sessionId = $script:activeMediaSessionId } }
})
$mediaNextBtn.Add_Click({
    $script:mediaOptimisticUntil = [DateTime]::UtcNow.AddMilliseconds(1200)
    if ($script:activeMediaSourceType -ne "extension") { [FastAudio]::PressKey(0xB0) }
    else { Invoke-ApiPostAsync "/api/media/control" @{ action = "next"; sessionId = $script:activeMediaSessionId } }
})
$mediaSeekFwdBtn.Add_Click({
    $script:mediaOptimisticUntil = [DateTime]::UtcNow.AddMilliseconds(1400)
    if ($script:mediaDurationSec -gt 0) {
        $targetPos = [Math]::Min($script:mediaDurationSec, [double]$mediaTimelineSlider.Value + 10.0)
        $mediaTimelineSlider.Value = $targetPos
        $script:timelineAnchorPosition = $targetPos
        $script:timelineAnchorTime = [DateTime]::UtcNow
        $mediaCurTimeText.Text = Format-MediaDuration $targetPos
        Invoke-ApiPostAsync "/api/media/control" @{ action = "seek_to"; sessionId = $script:activeMediaSessionId; position = $targetPos }
    } else {
        Invoke-ApiPostAsync "/api/media/control" @{ action = "seek_10"; sessionId = $script:activeMediaSessionId }
    }
})

$volSlider.Add_ValueChanged({
    $pct = [int]([Math]::Round($volSlider.Value))
    if ($script:activeMediaSourceType -eq "extension") {
        $volPercentText.Text = "$pct%"
        if ($script:isUserAdjustingVol) {
            Invoke-ApiPostAsync "/api/media/control" @{ action = "set_media_volume"; sessionId = $script:activeMediaSessionId; value = ($pct / 100.0) }
        }
    } else {
        [FastAudio]::SetMasterVolume([float]($pct / 100.0))
        if ($pct -gt 0 -and [FastAudio]::GetMute()) {
            [FastAudio]::SetMute($false)
        }
        Update-VolumeDisplay $pct
    }
})
$volSlider.Add_PreviewMouseDown({ $script:isUserAdjustingVol = $true })
$volSlider.Add_PreviewMouseUp({
    $script:isUserAdjustingVol = $false
    if ($script:activeMediaSourceType -eq "extension") {
        $pct = [int]([Math]::Round($volSlider.Value))
        Invoke-ApiPostAsync "/api/media/control" @{ action = "set_media_volume"; sessionId = $script:activeMediaSessionId; value = ($pct / 100.0) }
    }
})

$muteBtn.Add_Click({
    $m = -not [FastAudio]::GetMute()
    [FastAudio]::SetMute($m)
    if ($script:activeMediaSourceType -eq "extension") {
        Invoke-ApiPostAsync "/api/media/control" @{ action = "toggle_mute"; sessionId = $script:activeMediaSessionId }
    }
    Update-VolumeDisplay ([int]([Math]::Round($volSlider.Value)))
})

# Initial hardware volume load
$initVol = [int]([Math]::Round([FastAudio]::GetMasterVolume() * 100))
$volSlider.Value = $initVol
Update-VolumeDisplay $initVol

# Inline Quick Note & Manual IP Focus Management
function Open-QuickNoteInput {
    $script:isEditingInput = $true
    $quickNoteToggleLabel.Text = "Preview"
    $clipPreviewText.Visibility = [System.Windows.Visibility]::Collapsed
    $quickNoteRow.Visibility = [System.Windows.Visibility]::Visible
    $win.Activate() | Out-Null
    $quickNoteInput.Focus() | Out-Null
}

function Close-QuickNoteInput {
    $script:isEditingInput = $false
    $quickNoteToggleLabel.Text = "Quick Note"
    $quickNoteRow.Visibility = [System.Windows.Visibility]::Collapsed
    $clipPreviewText.Visibility = [System.Windows.Visibility]::Visible
}

function Submit-QuickNote {
    $txt = $quickNoteInput.Text.Trim()
    if ($txt) {
        Invoke-ApiPostAsync "/api/send-all" @{ text = $txt }
        $quickNoteInput.Text = ""
        Close-QuickNoteInput
    }
}

$quickNoteToggleBtn.Add_Click({
    if ($quickNoteRow.Visibility -eq [System.Windows.Visibility]::Visible) {
        Close-QuickNoteInput
    } else {
        Open-QuickNoteInput
    }
})
$quickNoteSendBtn.Add_Click({ Submit-QuickNote })
$quickNoteInput.Add_KeyDown({
    param($s, $e)
    if ($e.Key -eq [System.Windows.Input.Key]::Return) { Submit-QuickNote }
    elseif ($e.Key -eq [System.Windows.Input.Key]::Escape) { Close-QuickNoteInput }
})

function Open-ManualIpInput {
    $script:isEditingInput = $true
    $showAddIpBtn.Visibility = [System.Windows.Visibility]::Collapsed
    $manualIpRow.Visibility = [System.Windows.Visibility]::Visible
    $win.Activate() | Out-Null
    $manualIpBox.Focus() | Out-Null
}

function Close-ManualIpInput {
    $script:isEditingInput = $false
    $manualIpRow.Visibility = [System.Windows.Visibility]::Collapsed
    $showAddIpBtn.Visibility = [System.Windows.Visibility]::Visible
}

function Submit-ManualIp {
    $ip = $manualIpBox.Text.Trim()
    if ($ip) {
        Invoke-ApiPostAsync "/api/devices/add" @{ address = $ip }
        $manualIpBox.Text = ""
        Close-ManualIpInput
        Set-NotchLocalAlert "Probing Device" $ip "info"
    }
}

$showAddIpBtn.Add_Click({ Open-ManualIpInput })
$manualIpAddBtn.Add_Click({ Submit-ManualIp })
$manualIpCancelBtn.Add_Click({ Close-ManualIpInput })
$manualIpBox.Add_KeyDown({
    param($s, $e)
    if ($e.Key -eq [System.Windows.Input.Key]::Return) { Submit-ManualIp }
    elseif ($e.Key -eq [System.Windows.Input.Key]::Escape) { Close-ManualIpInput }
})

# Action Buttons (Sync Clip / Send File / Send Folder / Downloads / Scan / Drop Well)
$syncClipBtn.Add_Click({
    Invoke-ApiPostAsync "/api/send-all" @{ syncPcClipboard = $true }
    Set-NotchLocalAlert "Syncing Clipboard" "Broadcasting PC clipboard..." "clipboard"
})

$sendFileBtn.Add_Click({
    $devs = @($script:connectedPeers | Where-Object { $_ -and $_.address })
    if ($devs.Count -gt 1) {
        $cm = Style-DarkContextMenu
        $hdr = New-Object System.Windows.Controls.MenuItem
        $hdr.Header = "SEND FILE TO:"
        $hdr.IsEnabled = $false
        $hdr.Foreground = Get-Brush "#8E8E93"
        $hdr.FontWeight = [System.Windows.FontWeights]::Bold
        $hdr.FontSize = 10
        $cm.Items.Add($hdr) | Out-Null

        foreach ($d in $devs) {
            $dIp = [string]$d.address
            $dPort = if ($d.port) { [int]$d.port } else { 52520 }
            $dName = if ($d.name) { [string]$d.name } else { $dIp }
            $mi = Add-DarkMenuItem $cm "  Send to $dName ($dIp)..." "#FFFFFF" $null
            $mi.Tag = [PSCustomObject]@{ address = $dIp; port = $dPort; name = $dName }
            $mi.Add_Click({
                param($s, $e)
                $t = $s.Tag
                Invoke-PickAndSendFiles ([string]$t.address) ([int]$t.port) ([string]$t.name)
            })
        }

        $cm.Items.Add((New-Object System.Windows.Controls.Separator)) | Out-Null
        Add-DarkMenuItem $cm "  Broadcast to All ($($devs.Count))..." "#30D158" {
            Invoke-PickAndSendFiles "" 52520 "All Devices"
        } | Out-Null
        Add-DarkMenuItem $cm "  Send Folder to All..." "#0A84FF" {
            Invoke-PickAndSendFolder "" 52520 "All Devices"
        } | Out-Null

        $cm.PlacementTarget = $sendFileBtn
        $cm.Placement = [System.Windows.Controls.Primitives.PlacementMode]::Bottom
        $cm.IsOpen = $true
    } elseif ($devs.Count -eq 1) {
        $d = $devs[0]
        Invoke-PickAndSendFiles ([string]$d.address) (if ($d.port) { [int]$d.port } else { 52520 }) (if ($d.name) { [string]$d.name } else { [string]$d.address })
    } else {
        Invoke-PickAndSendFiles "" 52520 "Connected Devices"
    }
})

$sendFolderBtn.Add_Click({
    $devs = @($script:connectedPeers | Where-Object { $_ -and $_.address })
    if ($devs.Count -eq 1) {
        $d = $devs[0]
        Invoke-PickAndSendFolder ([string]$d.address) (if ($d.port) { [int]$d.port } else { 52520 }) (if ($d.name) { [string]$d.name } else { [string]$d.address })
    } else {
        Invoke-PickAndSendFolder "" 52520 "All Devices"
    }
})

$dropWellGrid.Add_MouseLeftButtonUp({
    $devs = @($script:connectedPeers | Where-Object { $_ -and $_.address })
    if ($devs.Count -eq 1) {
        $d = $devs[0]
        Invoke-PickAndSendFiles ([string]$d.address) (if ($d.port) { [int]$d.port } else { 52520 }) (if ($d.name) { [string]$d.name } else { [string]$d.address })
    } else {
        Invoke-PickAndSendFiles "" 52520 "All Devices"
    }
})

$openDownloadsBtn.Add_Click({ Invoke-ApiPostAsync "/api/files/open-downloads" $null })
$trayOpenFolderBtn.Add_Click({ Invoke-ApiPostAsync "/api/files/open-downloads" $null })
$quickScanBtn.Add_Click({ Invoke-ApiPostAsync "/api/scan" $null; Set-NotchLocalAlert "Scanning Wi-Fi" "Probing nearby devices..." "info" })
$devicesScanBtn.Add_Click({ Invoke-ApiPostAsync "/api/scan" $null; Set-NotchLocalAlert "Scanning Wi-Fi" "Probing nearby devices..." "info" })

# Clean Shutdown & Resource Disposal
$win.Add_Closed({
    try { $script:pollTimer.Stop() } catch {}
    try { $script:proximityTimer.Stop() } catch {}
    try { $script:enterModeCollapseTimer.Stop() } catch {}
    try { $script:waveTimer.Stop() } catch {}
    try { $script:hoverExpandTimer.Stop() } catch {}
    try { $script:collapseDelayTimer.Stop() } catch {}
    try { $script:peekDismissTimer.Stop() } catch {}
    try { $script:tuckTimer.Stop() } catch {}
    try { $script:stateWebClient.CancelAsync(); $script:stateWebClient.Dispose() } catch {}
    try { [Microsoft.Win32.SystemEvents]::remove_DisplaySettingsChanged($script:displayChangedHandler) } catch {}
    try {
        if ($script:notchMutex) {
            try { $script:notchMutex.ReleaseMutex() } catch {}
            $script:notchMutex.Dispose()
        }
    } catch {}
})

Select-NotchTab "notch"
Request-NotchStateRefresh

if ($Prewarm) {
    $script:notchVisible = $false
    $win.ShowActivated = $false
    $win.IsHitTestVisible = $false
    $win.Opacity = 0
}

$win.Add_ContentRendered({
    [Console]::Error.WriteLine("[notch] rendered_ms=$($script:notchStartupWatch.ElapsedMilliseconds)")
    [Console]::Out.WriteLine('CLIPSHARE_NOTCH_READY')
    [Console]::Out.Flush()
})
$win.Add_Closing({ [Console]::Error.WriteLine("[notch] closing_ms=$($script:notchStartupWatch.ElapsedMilliseconds)") })
try {
    $win.ShowDialog() | Out-Null
    [Console]::Error.WriteLine("[notch] show_dialog_returned_ms=$($script:notchStartupWatch.ElapsedMilliseconds)")
} catch {
    [Console]::Error.WriteLine("[notch] show_dialog_error=$($_.Exception.ToString())")
    throw
} finally {
    [Console]::Error.WriteLine("[notch] process_finally_ms=$($script:notchStartupWatch.ElapsedMilliseconds)")
}
