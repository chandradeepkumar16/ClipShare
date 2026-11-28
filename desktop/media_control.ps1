param([string]$Action = "status", [double]$Value = -1)

Add-Type -AssemblyName System.Runtime.WindowsRuntime
$asTask = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object { 
    $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' 
})[0]

$keyScript = @'
using System;
using System.Runtime.InteropServices;

public class CoreAudioHelper {
    [ComImport]
    [Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")]
    internal class MMDeviceEnumerator {}

    [Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IMMDeviceEnumerator {
        int NotImpl1();
        [PreserveSig]
        int GetDefaultAudioEndpoint(int dataFlow, int role, out IMMDevice ppDevice);
    }

    [Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IMMDevice {
        [PreserveSig]
        int Activate(ref Guid iid, int dwClsCtx, IntPtr pActivationParams, [MarshalAs(UnmanagedType.IUnknown)] out object ppInterface);
    }

    [Guid("5CDF2C82-841E-4546-9722-0CF74078229A"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IAudioEndpointVolume {
        int NotImpl1();
        int NotImpl2();
        [PreserveSig]
        int GetChannelCount(out int pnChannelCount);
        [PreserveSig]
        int SetMasterVolumeLevel(float fLevelDB, ref Guid pguidEventContext);
        [PreserveSig]
        int SetMasterVolumeLevelScalar(float fLevel, ref Guid pguidEventContext);
        [PreserveSig]
        int GetMasterVolumeLevel(out float pfLevelDB);
        [PreserveSig]
        int GetMasterVolumeLevelScalar(out float pfLevel);
        [PreserveSig]
        int SetMute([MarshalAs(UnmanagedType.Bool)] bool bMute, ref Guid pguidEventContext);
        [PreserveSig]
        int GetMute(out bool pbMute);
    }

    public static float GetVolume() {
        try {
            var enumerator = (IMMDeviceEnumerator)(new MMDeviceEnumerator());
            IMMDevice dev;
            if (enumerator.GetDefaultAudioEndpoint(0, 1, out dev) != 0) return 0.5f;
            var IID_IAudioEndpointVolume = typeof(IAudioEndpointVolume).GUID;
            object o;
            dev.Activate(ref IID_IAudioEndpointVolume, 23, IntPtr.Zero, out o);
            var epv = (IAudioEndpointVolume)o;
            float val;
            epv.GetMasterVolumeLevelScalar(out val);
            return val;
        } catch { return 0.5f; }
    }

    public static void SetVolume(float scalar) {
        try {
            if (scalar < 0.0f) scalar = 0.0f;
            if (scalar > 1.0f) scalar = 1.0f;
            var enumerator = (IMMDeviceEnumerator)(new MMDeviceEnumerator());
            IMMDevice dev;
            if (enumerator.GetDefaultAudioEndpoint(0, 1, out dev) != 0) return;
            var IID_IAudioEndpointVolume = typeof(IAudioEndpointVolume).GUID;
            object o;
            dev.Activate(ref IID_IAudioEndpointVolume, 23, IntPtr.Zero, out o);
            var epv = (IAudioEndpointVolume)o;
            Guid ctx = Guid.Empty;
            epv.SetMasterVolumeLevelScalar(scalar, ref ctx);
        } catch {}
    }

    [DllImport("user32.dll")] public static extern void keybd_event(byte bVk, byte bScan, uint dwFlags, UIntPtr dwExtraInfo);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd);

    public static void PressKey(byte vk) {
        keybd_event(vk, 0, 0, UIntPtr.Zero);
        keybd_event(vk, 0, 2, UIntPtr.Zero);
    }
}
'@
if (-not ([System.Management.Automation.PSTypeName]'CoreAudioHelper').Type) {
    Add-Type -TypeDefinition $keyScript
}

$mgr = $null
try {
    [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager, Windows.Media, ContentType = WindowsRuntime] | Out-Null
    $op = [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager]::RequestAsync()
    $m = $asTask.MakeGenericMethod([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager])
    $task = $m.Invoke($null, @($op))
    $mgr = $task.GetAwaiter().GetResult()
} catch {}

$curr = $null
if ($mgr) {
    $curr = $mgr.GetCurrentSession()
    if (-not $curr) {
        $sessions = $mgr.GetSessions()
        if ($sessions -and $sessions.Count -gt 0) {
            $curr = $sessions[0]
        }
    }
}

# Perform Action
if ($Action -and $Action -ne "status") {
    $mBool = $asTask.MakeGenericMethod([bool])

    if ($Action -eq "playpause") {
        $handled = $false
        if ($curr) {
            try {
                $pTask = $mBool.Invoke($null, @($curr.TryTogglePlayPauseAsync()))
                $handled = $pTask.GetAwaiter().GetResult()
            } catch {}
        }
        if (-not $handled) {
            [CoreAudioHelper]::PressKey(0xCD)
        }
    } elseif ($Action -eq "next" -or $Action -eq "prev") {
        $seekHandled = $false
        if ($curr) {
            try {
                $tl = $curr.GetTimelineProperties()
                if ($tl -and $tl.Position) {
                    $delta = if ($Action -eq "next") { 10 } else { -10 }
                    $newTicks = [Math]::Max(0L, $tl.Position.Ticks + ($delta * 10000000L))
                    $pTask = $mBool.Invoke($null, @($curr.TryChangePlaybackPositionAsync($newTicks)))
                    $seekHandled = $pTask.GetAwaiter().GetResult()
                }
            } catch {}
        }

        if (-not $seekHandled) {
            try {
                $browsers = Get-Process chrome, msedge, brave, opera, vlc -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne [IntPtr]::Zero }
                $targetWin = $browsers | Select-Object -First 1
                if ($targetWin) {
                    [CoreAudioHelper]::SetForegroundWindow($targetWin.MainWindowHandle) | Out-Null
                    Start-Sleep -Milliseconds 50
                }
            } catch {}

            $vk = if ($Action -eq "next") { 0x27 } else { 0x25 }
            [CoreAudioHelper]::PressKey($vk)
            Start-Sleep -Milliseconds 40
            [CoreAudioHelper]::PressKey($vk)
        }
    } elseif ($Action -eq "setvol" -and $Value -ge 0) {
        [CoreAudioHelper]::SetVolume([float]$Value)
    }
    Start-Sleep -Milliseconds 100
}

$volLevel = [int]([Math]::Round([CoreAudioHelper]::GetVolume() * 100))

# Query State
if ($curr) {
    try {
        $mProp = $asTask.MakeGenericMethod([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionMediaProperties])
        $pOp = $curr.TryGetMediaPropertiesAsync()
        $pTask = $mProp.Invoke($null, @($pOp))
        $props = $pTask.GetAwaiter().GetResult()
        $info = $curr.GetPlaybackInfo()
        $isPlaying = ($info.PlaybackStatus -eq [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionPlaybackStatus]::Playing)
        $hasActualMedia = ($props.Title -and $props.Title.Trim() -ne "" -and ($isPlaying -or $info.PlaybackStatus -eq [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionPlaybackStatus]::Paused))

        $cleanTitle = ""
        if ($props.Title) {
            $t = $props.Title.Normalize([System.Text.NormalizationForm]::FormD)
            $t = [regex]::Replace($t, "\p{Mn}+", "")
            $t = [regex]::Replace($t, "[^\x20-\x7E]+|\?+", " ").Trim()
            $t = [regex]::Replace($t, "\s+", " ")
            $t = [regex]::Replace($t, "[\s\|:\-]+$", "")

            $words = $t.Split(" ")
            if ($words.Length -gt 5) {
                $cleanTitle = ($words[0..4] -join " ")
            } else {
                $cleanTitle = $t
            }
            if ($cleanTitle.Length -gt 24) {
                $cleanTitle = $cleanTitle.Substring(0, 24).Trim()
            }
            $cleanTitle = [regex]::Replace($cleanTitle, "[\s\|:\-]+$", "")
        }

        [PSCustomObject]@{
            hasMedia = [bool]$hasActualMedia
            playing = [bool]$isPlaying
            status = $info.PlaybackStatus.ToString()
            title = if ($cleanTitle) { $cleanTitle } else { "YouTube Media" }
            artist = if ($props.Artist) { [regex]::Replace($props.Artist, "[^\x20-\x7E]+|\?+", " ").Trim() } else { "Active Media" }
            app = if ($curr.SourceAppUserModelId) { $curr.SourceAppUserModelId } else { "" }
            volume = $volLevel
        } | ConvertTo-Json -Compress
        exit 0
    } catch {}
}

[PSCustomObject]@{
    hasMedia = $false
    playing = $false
    status = "Idle"
    title = ""
    artist = ""
    app = ""
    volume = $volLevel
} | ConvertTo-Json -Compress
