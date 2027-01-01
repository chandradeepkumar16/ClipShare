param(
    [string]$Action = "status",
    [string]$SessionId = "",
    [double]$Value = -1,
    [double]$Position = -1,
    [switch]$WithArt
)

Add-Type -AssemblyName System.Runtime.WindowsRuntime
Add-Type -AssemblyName System.Drawing

$asTask = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
    $_.Name -eq 'AsTask' -and
    $_.GetParameters().Count -eq 1 -and
    $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1'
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
        [PreserveSig] int EnumAudioEndpoints(int dataFlow, uint stateMask, out IMMDeviceCollection devices);
        [PreserveSig]
        int GetDefaultAudioEndpoint(int dataFlow, int role, out IMMDevice ppDevice);
    }

    [Guid("0BD7A1BE-7A1A-44DB-8397-C0A6F926DF2D"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IMMDeviceCollection {
        [PreserveSig] int GetCount(out uint count);
        [PreserveSig] int Item(uint index, out IMMDevice device);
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

    public static bool GetMute() {
        try {
            var enumerator = (IMMDeviceEnumerator)(new MMDeviceEnumerator());
            IMMDevice dev;
            if (enumerator.GetDefaultAudioEndpoint(0, 1, out dev) != 0) return false;
            var IID_IAudioEndpointVolume = typeof(IAudioEndpointVolume).GUID;
            object o;
            dev.Activate(ref IID_IAudioEndpointVolume, 23, IntPtr.Zero, out o);
            var epv = (IAudioEndpointVolume)o;
            bool m;
            epv.GetMute(out m);
            return m;
        } catch { return false; }
    }

    public static bool SetMute(bool m) {
        try {
            var enumerator = (IMMDeviceEnumerator)(new MMDeviceEnumerator());
            IMMDevice dev;
            if (enumerator.GetDefaultAudioEndpoint(0, 1, out dev) != 0) return false;
            var IID_IAudioEndpointVolume = typeof(IAudioEndpointVolume).GUID;
            object o;
            dev.Activate(ref IID_IAudioEndpointVolume, 23, IntPtr.Zero, out o);
            var epv = (IAudioEndpointVolume)o;
            Guid ctx = Guid.Empty;
            epv.SetMute(m, ref ctx);
            return m;
        } catch { return false; }
    }

    [Guid("87CE5498-68D6-44E5-9215-6DA47EF883D8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface ISimpleAudioVolume {
        [PreserveSig] int SetMasterVolume(float fLevel, ref Guid EventContext);
        [PreserveSig] int GetMasterVolume(out float pfLevel);
        [PreserveSig] int SetMute([MarshalAs(UnmanagedType.Bool)] bool bMute, ref Guid EventContext);
        [PreserveSig] int GetMute(out bool pbMute);
    }

    [Guid("C02216F6-8C67-4B5B-9D00-D008E73E0064"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IAudioMeterInformation {
        [PreserveSig] int GetPeakValue(out float pfPeak);
    }

    [Guid("F4B1A599-7266-4319-A8CA-E70ACB11E8CD"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IAudioSessionControl {
        [PreserveSig] int GetState(out int pRetVal);
        [PreserveSig] int GetDisplayName([MarshalAs(UnmanagedType.LPWStr)] out string pRetVal);
        [PreserveSig] int SetDisplayName([MarshalAs(UnmanagedType.LPWStr)] string Value, ref Guid EventContext);
        [PreserveSig] int GetIconPath([MarshalAs(UnmanagedType.LPWStr)] out string pRetVal);
        [PreserveSig] int SetIconPath([MarshalAs(UnmanagedType.LPWStr)] string Value, ref Guid EventContext);
        [PreserveSig] int GetGroupingParam(out Guid pRetVal);
        [PreserveSig] int SetGroupingParam(ref Guid Override, ref Guid EventContext);
        [PreserveSig] int RegisterAudioSessionNotification(IntPtr NewNotifications);
        [PreserveSig] int UnregisterAudioSessionNotification(IntPtr NewNotifications);
    }

    [Guid("bfb7ff88-7239-4fc9-8fa2-07c950be9c6d"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IAudioSessionControl2 {
        [PreserveSig] int GetState(out int pRetVal);
        [PreserveSig] int GetDisplayName([MarshalAs(UnmanagedType.LPWStr)] out string pRetVal);
        [PreserveSig] int SetDisplayName([MarshalAs(UnmanagedType.LPWStr)] string Value, ref Guid EventContext);
        [PreserveSig] int GetIconPath([MarshalAs(UnmanagedType.LPWStr)] out string pRetVal);
        [PreserveSig] int SetIconPath([MarshalAs(UnmanagedType.LPWStr)] string Value, ref Guid EventContext);
        [PreserveSig] int GetGroupingParam(out Guid pRetVal);
        [PreserveSig] int SetGroupingParam(ref Guid Override, ref Guid EventContext);
        [PreserveSig] int RegisterAudioSessionNotification(IntPtr NewNotifications);
        [PreserveSig] int UnregisterAudioSessionNotification(IntPtr NewNotifications);
        [PreserveSig] int GetSessionIdentifier([MarshalAs(UnmanagedType.LPWStr)] out string pRetVal);
        [PreserveSig] int GetSessionInstanceIdentifier([MarshalAs(UnmanagedType.LPWStr)] out string pRetVal);
        [PreserveSig] int GetProcessId(out uint pRetVal);
        [PreserveSig] int IsSystemSoundsSession();
        [PreserveSig] int SetDuckingPreference([MarshalAs(UnmanagedType.Bool)] bool optOut);
    }

    [Guid("E2F5BB11-0570-40CA-ACDD-3AA01277DEE8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IAudioSessionEnumerator {
        [PreserveSig] int GetCount(out int SessionCount);
        [PreserveSig] int GetSession(int SessionCount, out IAudioSessionControl Session);
    }

    [Guid("77AA99A0-1BD6-484F-8BC7-2C654C9A9B6F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IAudioSessionManager2 {
        [PreserveSig] int NotImpl1();
        [PreserveSig] int NotImpl2();
        [PreserveSig] int GetSessionEnumerator(out IAudioSessionEnumerator SessionEnum);
    }

    public class ActiveAudioSessionInfo {
        public uint Pid;
        public float Peak;
        public string DisplayName;
    }

    public static System.Collections.Generic.List<ActiveAudioSessionInfo> GetActiveAudioSessions() {
        var results = new System.Collections.Generic.List<ActiveAudioSessionInfo>();
        var seen = new System.Collections.Generic.HashSet<uint>();
        IMMDeviceCollection devices = null;
        IMMDeviceEnumerator enumerator = null;
        try {
            enumerator = (IMMDeviceEnumerator)(new MMDeviceEnumerator());
            // A browser may be routed to headphones/HDMI rather than the default output.
            if (enumerator.EnumAudioEndpoints(0, 1, out devices) != 0 || devices == null) return results;
            uint deviceCount;
            if (devices.GetCount(out deviceCount) != 0) return results;
            for (uint deviceIndex = 0; deviceIndex < deviceCount; deviceIndex++) {
            IMMDevice dev = null;
            object mgrObj = null;
            IAudioSessionEnumerator sessEnum = null;
            try {
            if (devices.Item(deviceIndex, out dev) != 0 || dev == null) continue;
            var IID_IAudioSessionManager2 = typeof(IAudioSessionManager2).GUID;
            if (dev.Activate(ref IID_IAudioSessionManager2, 23, IntPtr.Zero, out mgrObj) != 0 || mgrObj == null) continue;
            var mgr = (IAudioSessionManager2)mgrObj;
            if (mgr.GetSessionEnumerator(out sessEnum) != 0 || sessEnum == null) continue;
            int count = 0;
            if (sessEnum.GetCount(out count) != 0) continue;
            for (int i = 0; i < count; i++) {
                IAudioSessionControl ctl = null;
                try {
                    if (sessEnum.GetSession(i, out ctl) != 0 || ctl == null) continue;
                    int st = 0;
                    if (ctl.GetState(out st) != 0 || st != 1) continue; // 1 = AudioSessionStateActive
                    var ctl2 = ctl as IAudioSessionControl2;
                    if (ctl2 == null) continue;
                    if (ctl2.IsSystemSoundsSession() == 0) continue;
                    uint pid = 0;
                    if (ctl2.GetProcessId(out pid) != 0 || pid == 0) continue;
                    if (!seen.Add(pid)) continue;
                    float peak = 0.0f;
                    var meter = ctl as IAudioMeterInformation;
                    if (meter != null) {
                        meter.GetPeakValue(out peak);
                    }
                    string disp = "";
                    try { ctl.GetDisplayName(out disp); } catch {}
                    results.Add(new ActiveAudioSessionInfo { Pid = pid, Peak = peak, DisplayName = disp ?? "" });
                } catch {
                } finally {
                    if (ctl != null) { try { Marshal.ReleaseComObject(ctl); } catch {} }
                }
            }
            } catch {} finally {
                if (sessEnum != null) Marshal.ReleaseComObject(sessEnum);
                if (mgrObj != null) Marshal.ReleaseComObject(mgrObj);
                if (dev != null) Marshal.ReleaseComObject(dev);
            }
            }
        } catch {} finally {
            if (devices != null) Marshal.ReleaseComObject(devices);
            if (enumerator != null) Marshal.ReleaseComObject(enumerator);
        }
        return results;
    }

    [DllImport("user32.dll")] public static extern void keybd_event(byte bVk, byte bScan, uint dwFlags, UIntPtr dwExtraInfo);

    public static void PressKey(byte vk) {
        keybd_event(vk, 0, 0, UIntPtr.Zero);
        keybd_event(vk, 0, 2, UIntPtr.Zero);
    }
}
'@

if (-not ([System.Management.Automation.PSTypeName]'CoreAudioHelper').Type) {
    Add-Type -TypeDefinition $keyScript
}

function Resolve-ThumbnailBase64($thumbRef) {
    if (-not $thumbRef) { return "" }
    $winStream = $null
    $dotnetStream = $null
    $srcImg = $null
    $bmp = $null
    $gfx = $null
    $outMs = $null
    try {
        $openOp = $thumbRef.OpenReadAsync()
        $deadline = [DateTime]::UtcNow.AddMilliseconds(600)
        while ([int]$openOp.Status -eq 0 -and [DateTime]::UtcNow -lt $deadline) {
            Start-Sleep -Milliseconds 10
        }
        if ([int]$openOp.Status -ne 1) { return "" }
        $winStream = $openOp.GetResults()
        if (-not $winStream) { return "" }

        $dotnetStream = [System.IO.WindowsRuntimeStreamExtensions]::AsStreamForRead($winStream)
        $srcImg = [System.Drawing.Image]::FromStream($dotnetStream)

        $size = 96
        $bmp = New-Object System.Drawing.Bitmap($size, $size)
        $gfx = [System.Drawing.Graphics]::FromImage($bmp)
        $gfx.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $gfx.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::HighQuality
        $gfx.DrawImage($srcImg, 0, 0, $size, $size)

        $outMs = New-Object System.IO.MemoryStream
        $bmp.Save($outMs, [System.Drawing.Imaging.ImageFormat]::Png)
        return [Convert]::ToBase64String($outMs.ToArray())
    } catch {
        return ""
    } finally {
        if ($gfx) { $gfx.Dispose() }
        if ($bmp) { $bmp.Dispose() }
        if ($srcImg) { $srcImg.Dispose() }
        if ($outMs) { $outMs.Dispose() }
        if ($dotnetStream) { $dotnetStream.Dispose() }
        if ($winStream) { $winStream.Dispose() }
    }
}

$mgr = $null
try {
    [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager, Windows.Media.Control, ContentType = WindowsRuntime] | Out-Null
    $op = [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager]::RequestAsync()
    $m = $asTask.MakeGenericMethod([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager])
    $task = $m.Invoke($null, @($op))
    $mgr = $task.GetAwaiter().GetResult()
} catch {}

function Normalize-AppLabel([string]$rawApp) {
    if ($rawApp -match "Spotify") { return "Spotify" }
    if ($rawApp -match "AppleMusic|AppleInc\.AppleMusic|iTunes") { return "Apple Music" }
    if ($rawApp -match "brave") { return "Brave" }
    if ($rawApp -match "chrome") { return "Chrome" }
    if ($rawApp -match "msedge") { return "Edge" }
    if ($rawApp -match "firefox|librewolf|waterfox|zen") { return "Firefox" }
    if ($rawApp -match "opera") { return "Opera" }
    if ($rawApp -match "vivaldi") { return "Vivaldi" }
    if ($rawApp -match "arc") { return "Arc" }
    if ($rawApp -match "vlc") { return "VLC" }
    if ($rawApp -match "mpc-hc|mpc-be|potplayer|mpv") { return "Video Player" }
    if ($rawApp -match "foobar2000|winamp|musicbee|tidal|qobuz|deezer|Music|ZuneMusic") { return "Music" }
    if ($rawApp) {
        $base = (($rawApp -split '!' | Select-Object -First 1) -replace '\.exe$', '')
        if ($base) { return (Get-Culture).TextInfo.ToTitleCase($base.ToLower()) }
    }
    return "Windows Media"
}

function Resolve-WindowTitleForApp([string]$procName, [uint32]$pidVal = 0) {
    try {
        if ($pidVal -gt 0) {
            $p = Get-Process -Id $pidVal -ErrorAction SilentlyContinue
            if ($p) {
                if ($p.MainWindowTitle) { return [string]$p.MainWindowTitle }
                if (-not $procName -and $p.ProcessName) { $procName = [string]$p.ProcessName }
            }
        }
        if ($procName) {
            $procs = Get-Process -Name $procName -ErrorAction SilentlyContinue
            foreach ($pr in $procs) {
                if ($pr.MainWindowTitle) { return [string]$pr.MainWindowTitle }
            }
        }
    } catch {}
    return ""
}

function Clean-MediaText([string]$raw, [int]$maxLen = 64) {
    if (-not $raw) { return "" }
    $t = $raw.Normalize([System.Text.NormalizationForm]::FormD)
    $t = [regex]::Replace($t, "\p{Mn}+", "")
    $t = [regex]::Replace($t, "[^\x20-\x7E]+|\?+", " ").Trim()
    $t = [regex]::Replace($t, "\s+", " ")
    $t = [regex]::Replace($t, "[\s\|:\-]+$", "")
    if ($t.Length -gt $maxLen) { $t = $t.Substring(0, $maxLen).Trim() }
    return $t
}

$allSessions = @()
if ($mgr) {
    try {
        $rawSessions = $mgr.GetSessions()
        if ($rawSessions) {
            foreach ($s in $rawSessions) { $allSessions += $s }
        }
    } catch {}
}

$curr = $null
if ($SessionId -and $allSessions.Count -gt 0) {
    foreach ($s in $allSessions) {
        $sid = "smtc:" + ([string]$s.SourceAppUserModelId)
        if ($sid -eq $SessionId -or [string]$s.SourceAppUserModelId -eq $SessionId) {
            $curr = $s
            break
        }
    }
}
if (-not $curr -and $mgr) {
    $curr = $mgr.GetCurrentSession()
    if (-not $curr -and $allSessions.Count -gt 0) {
        $curr = $allSessions[0]
    }
}

$commandSucceeded = $Action -eq "status"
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
            [CoreAudioHelper]::PressKey(0xB3) # VK_MEDIA_PLAY_PAUSE
            $handled = $true
        }
        $commandSucceeded = $handled
    } elseif ($Action -eq "play" -and $curr) {
        try {
            $pTask = $mBool.Invoke($null, @($curr.TryPlayAsync()))
            $commandSucceeded = $pTask.GetAwaiter().GetResult()
        } catch {}
    } elseif ($Action -eq "pause" -and $curr) {
        try {
            $pTask = $mBool.Invoke($null, @($curr.TryPauseAsync()))
            $commandSucceeded = $pTask.GetAwaiter().GetResult()
        } catch {}
    } elseif ($Action -eq "next") {
        $handled = $false
        if ($curr) {
            try {
                $pTask = $mBool.Invoke($null, @($curr.TrySkipNextAsync()))
                $handled = $pTask.GetAwaiter().GetResult()
            } catch {}
        }
        if (-not $handled) {
            [CoreAudioHelper]::PressKey(0xB0) # VK_MEDIA_NEXT_TRACK
            $handled = $true
        }
        $commandSucceeded = $handled
    } elseif ($Action -eq "prev") {
        $handled = $false
        if ($curr) {
            try {
                $pTask = $mBool.Invoke($null, @($curr.TrySkipPreviousAsync()))
                $handled = $pTask.GetAwaiter().GetResult()
            } catch {}
        }
        if (-not $handled) {
            [CoreAudioHelper]::PressKey(0xB1) # VK_MEDIA_PREV_TRACK
            $handled = $true
        }
        $commandSucceeded = $handled
    } elseif ($Action -eq "seek_-10" -or $Action -eq "seek_10") {
        $seekHandled = $false
        if ($curr) {
            try {
                $tl = $curr.GetTimelineProperties()
                if ($tl -and $tl.Position) {
                    $delta = if ($Action -eq "seek_10") { 10 } else { -10 }
                    $newTicks = [Math]::Max(0L, $tl.Position.Ticks + ($delta * 10000000L))
                    $pTask = $mBool.Invoke($null, @($curr.TryChangePlaybackPositionAsync($newTicks)))
                    $seekHandled = $pTask.GetAwaiter().GetResult()
                }
            } catch {}
        }
        if (-not $seekHandled) {
            $vk = if ($Action -eq "seek_10") { 0x27 } else { 0x25 }
            [CoreAudioHelper]::PressKey($vk)
            $seekHandled = $true
        }
        $commandSucceeded = $seekHandled
    } elseif ($Action -eq "seek_to" -and $Position -ge 0) {
        if ($curr) {
            try {
                $newTicks = [long]([Math]::Max(0, $Position) * 10000000L)
                $pTask = $mBool.Invoke($null, @($curr.TryChangePlaybackPositionAsync($newTicks)))
                $commandSucceeded = $pTask.GetAwaiter().GetResult()
            } catch {}
        }
    } elseif (($Action -eq "setvol" -or $Action -eq "set_media_volume") -and $Value -ge 0) {
        $scalar = if ($Value -gt 1.0) { [float]($Value / 100.0) } else { [float]$Value }
        [CoreAudioHelper]::SetVolume($scalar)
        $commandSucceeded = [Math]::Abs([CoreAudioHelper]::GetVolume() - $scalar) -lt 0.03
        if ($scalar -gt 0.01 -and [CoreAudioHelper]::GetMute()) {
            $null = [CoreAudioHelper]::SetMute($false)
        }
    } elseif ($Action -eq "toggle_mute") {
        $targetMute = -not [CoreAudioHelper]::GetMute()
        $null = [CoreAudioHelper]::SetMute($targetMute)
        $commandSucceeded = [CoreAudioHelper]::GetMute() -eq $targetMute
    } elseif ($Action -eq "mute" -or $Action -eq "unmute") {
        $targetMute = ($Action -eq "mute")
        $null = [CoreAudioHelper]::SetMute($targetMute)
        $commandSucceeded = [CoreAudioHelper]::GetMute() -eq $targetMute
    }
    Start-Sleep -Milliseconds 90
}

$volLevel = [int]([Math]::Round([CoreAudioHelper]::GetVolume() * 100))
$isMuted = [bool]([CoreAudioHelper]::GetMute())
$mProp = $asTask.MakeGenericMethod([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionMediaProperties])

$sessionPayloads = @()
$playingSmtcApps = @{}
$primaryPayload = $null
foreach ($sess in $allSessions) {
    try {
        $pOp = $sess.TryGetMediaPropertiesAsync()
        $pTask = $mProp.Invoke($null, @($pOp))
        $props = $pTask.GetAwaiter().GetResult()
        $info = $sess.GetPlaybackInfo()
        $isPlaying = ($info.PlaybackStatus -eq [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionPlaybackStatus]::Playing)
        $isPaused = ($info.PlaybackStatus -eq [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionPlaybackStatus]::Paused)
        if (-not $isPlaying -and -not $isPaused) { continue }

        $rawApp = if ($sess.SourceAppUserModelId) { [string]$sess.SourceAppUserModelId } else { "" }
        $friendlyApp = Normalize-AppLabel $rawApp
        $rawTitle = if ($props -and $props.Title) { [string]$props.Title } else { "" }
        if (-not $rawTitle) {
            $procGuess = (($rawApp -split '!' | Select-Object -First 1) -replace '\.exe$', '')
            $rawTitle = Resolve-WindowTitleForApp $procGuess 0
        }
        $cleanTitle = Clean-MediaText $rawTitle 64
        if (-not $cleanTitle) {
            if (-not $isPlaying) { continue }
            $cleanTitle = "$friendlyApp Media"
        }

        $curTime = 0.0
        $durTime = 0.0
        $timelineUpdatedAtMs = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
        try {
            $tl = $sess.GetTimelineProperties()
            if ($tl) {
                if ($tl.Position) { $curTime = [Math]::Round($tl.Position.TotalSeconds, 1) }
                if ($tl.EndTime) { $durTime = [Math]::Round($tl.EndTime.TotalSeconds, 1) }
                # Position is a snapshot at LastUpdatedTime, not at the time
                # GetTimelineProperties is called. Chromium can leave the
                # snapshot unchanged for minutes while playback continues.
                try {
                    $lastUpdated = ([DateTimeOffset]$tl.LastUpdatedTime).ToUnixTimeMilliseconds()
                    if ($lastUpdated -gt 1577836800000 -and $lastUpdated -le $timelineUpdatedAtMs + 5000) {
                        $timelineUpdatedAtMs = $lastUpdated
                    }
                } catch {}
            }
        } catch {}

        $isPrimary = ($curr -and $sess.SourceAppUserModelId -eq $curr.SourceAppUserModelId)
        $artB64 = ""
        if ($WithArt -and $isPrimary -and $props.Thumbnail) {
            $artB64 = Resolve-ThumbnailBase64 $props.Thumbnail
        }

        $itemObj = [PSCustomObject]@{
            sessionId = "smtc:$rawApp"
            sourceType = if ($primaryPayload.sourceType) { [string]$primaryPayload.sourceType } else { "smtc" }
            browserOrApp = $friendlyApp
            siteName = $friendlyApp
            hasMedia = $true
            playing = [bool]$isPlaying
            buffering = $false
            status = $info.PlaybackStatus.ToString()
            title = if ($cleanTitle) { $cleanTitle } else { "Active Media" }
            artist = if ($props.Artist) { [regex]::Replace($props.Artist, "[^\x20-\x7E]+|\?+", " ").Trim() } else { $friendlyApp }
            app = $friendlyApp
            currentTime = $curTime
            duration = $durTime
            volume = [Math]::Round(($volLevel / 100.0), 2)
            muted = $isMuted
            canSeek = ($durTime -gt 0)
            canControlVolume = $true
            canNextPrev = $true
            artworkUrl = ""
            artworkBase64 = $artB64
            updatedAtMs = $timelineUpdatedAtMs
        }
        $sessionPayloads += $itemObj
        if ($isPlaying) {
            $playingSmtcApps[$friendlyApp.ToLowerInvariant()] = $true
        }
        if ($isPrimary -or -not $primaryPayload) {
            $primaryPayload = $itemObj
        }
    } catch {}
}

# Universal WASAPI Active Audio Session fallback: catches ANY browser (Firefox, Brave, Chrome,
# Edge, Opera, Vivaldi, Arc, etc.), WebAudio stream, embedded video, or desktop player outputting
# sound even when SMTC metadata is empty or absent.
try {
    $wasapiSessions = [CoreAudioHelper]::GetActiveAudioSessions()
    $seenAudioApps = @{}
    foreach ($ws in $wasapiSessions) {
        if (-not $ws -or $ws.Pid -le 0) { continue }
        # Skip brief silence / inactive arms unless peak shows real output (>0.0005) or explicit active stream
        $procObj = $null
        $procName = ""
        try {
            $procObj = Get-Process -Id ([int]$ws.Pid) -ErrorAction SilentlyContinue
            if ($procObj) { $procName = [string]$procObj.ProcessName }
        } catch {}
        if (-not $procName) { continue }
        $pLower = $procName.ToLowerInvariant()
        if ($pLower -in @("audiodg", "svchost", "clipshare", "nearbind", "idle", "system", "powershell", "pwsh", "node")) { continue }

        $friendlyAudioApp = Normalize-AppLabel $procName
        $appKey = $friendlyAudioApp.ToLowerInvariant()
        if ($playingSmtcApps.ContainsKey($appKey)) { continue }
        if ($seenAudioApps.ContainsKey($appKey)) { continue }
        $seenAudioApps[$appKey] = $true

        $winTitle = Resolve-WindowTitleForApp $procName $ws.Pid
        $cleanedTitle = Clean-MediaText $winTitle 64
        if (-not $cleanedTitle) {
            $cleanedDisplay = Clean-MediaText $ws.DisplayName 64
            $cleanedTitle = if ($cleanedDisplay -and $cleanedDisplay -notmatch '^@?%|Audio') { $cleanedDisplay } else { "$friendlyAudioApp Media" }
        }
        foreach ($sfx in @(" - Google Chrome", " - Brave", " - Microsoft Edge", " - Mozilla Firefox", " - Opera", " - Vivaldi")) {
            if ($cleanedTitle.EndsWith($sfx)) {
                $cleanedTitle = $cleanedTitle.Substring(0, $cleanedTitle.Length - $sfx.Length).Trim()
                break
            }
        }
        if (-not $cleanedTitle) { $cleanedTitle = "$friendlyAudioApp Media" }

        $audioItem = [PSCustomObject]@{
            sessionId = "audio:$pLower`:$($ws.Pid)"
            sourceType = "audio"
            browserOrApp = $friendlyAudioApp
            siteName = $friendlyAudioApp
            hasMedia = $true
            playing = $true
            buffering = $false
            status = "Playing"
            title = $cleanedTitle
            artist = "Playing on PC ($friendlyAudioApp)"
            app = $friendlyAudioApp
            currentTime = 0.0
            duration = 0.0
            volume = [Math]::Round(($volLevel / 100.0), 2)
            muted = $isMuted
            canSeek = $false
            canControlVolume = $true
            canNextPrev = $true
            artworkUrl = ""
            artworkBase64 = ""
            updatedAtMs = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
        }
        $sessionPayloads += $audioItem
        if (-not $primaryPayload -or (-not $primaryPayload.playing)) {
            $primaryPayload = $audioItem
        }
    }
} catch {}

if ($primaryPayload) {
    [PSCustomObject]@{
        hasMedia = $true
        commandSucceeded = $commandSucceeded
        playing = $primaryPayload.playing
        buffering = $false
        status = $primaryPayload.status
        title = $primaryPayload.title
        artist = $primaryPayload.artist
        app = $primaryPayload.app
        siteName = $primaryPayload.siteName
        sessionId = $primaryPayload.sessionId
        sourceType = if ($primaryPayload.sourceType) { [string]$primaryPayload.sourceType } else { "smtc" }
        currentTime = $primaryPayload.currentTime
        duration = $primaryPayload.duration
        volume = $volLevel
        muted = $isMuted
        canSeek = $primaryPayload.canSeek
        canControlVolume = $true
        canNextPrev = $true
        artworkBase64 = $primaryPayload.artworkBase64
        sessions = $sessionPayloads
    } | ConvertTo-Json -Depth 5 -Compress
    exit 0
}

[PSCustomObject]@{
    hasMedia = $false
    commandSucceeded = $commandSucceeded
    playing = $false
    buffering = $false
    status = "Idle"
    title = ""
    artist = ""
    app = ""
    siteName = ""
    sessionId = ""
    sourceType = ""
    currentTime = 0
    duration = 0
    volume = $volLevel
    muted = $isMuted
    artworkBase64 = ""
    sessions = @()
} | ConvertTo-Json -Depth 4 -Compress
