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
    [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager, Windows.Media, ContentType = WindowsRuntime] | Out-Null
    $op = [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager]::RequestAsync()
    $m = $asTask.MakeGenericMethod([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager])
    $task = $m.Invoke($null, @($op))
    $mgr = $task.GetAwaiter().GetResult()
} catch {}

function Normalize-AppLabel([string]$rawApp) {
    if ($rawApp -match "Spotify") { return "Spotify" }
    if ($rawApp -match "AppleMusic|AppleInc\.AppleMusic") { return "Apple Music" }
    if ($rawApp -match "brave") { return "Brave" }
    if ($rawApp -match "chrome") { return "Chrome" }
    if ($rawApp -match "msedge") { return "Edge" }
    if ($rawApp -match "firefox") { return "Firefox" }
    if ($rawApp -match "vlc") { return "VLC" }
    if ($rawApp -match "Music|ZuneMusic") { return "Media Player" }
    if ($rawApp) { return (($rawApp -split '!' | Select-Object -First 1) -replace '\.exe$', '') }
    return "Windows Media"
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
    }
    Start-Sleep -Milliseconds 90
}

$volLevel = [int]([Math]::Round([CoreAudioHelper]::GetVolume() * 100))
$isMuted = [bool]([CoreAudioHelper]::GetMute())
$mProp = $asTask.MakeGenericMethod([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionMediaProperties])

$sessionPayloads = @()
$primaryPayload = $null
foreach ($sess in $allSessions) {
    try {
        $pOp = $sess.TryGetMediaPropertiesAsync()
        $pTask = $mProp.Invoke($null, @($pOp))
        $props = $pTask.GetAwaiter().GetResult()
        $info = $sess.GetPlaybackInfo()
        $isPlaying = ($info.PlaybackStatus -eq [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionPlaybackStatus]::Playing)
        $isPaused = ($info.PlaybackStatus -eq [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionPlaybackStatus]::Paused)
        if (-not $props.Title -or (-not $isPlaying -and -not $isPaused)) { continue }

        $t = $props.Title.Normalize([System.Text.NormalizationForm]::FormD)
        $t = [regex]::Replace($t, "\p{Mn}+", "")
        $t = [regex]::Replace($t, "[^\x20-\x7E]+|\?+", " ").Trim()
        $t = [regex]::Replace($t, "\s+", " ")
        $cleanTitle = [regex]::Replace($t, "[\s\|:\-]+$", "")
        if ($cleanTitle.Length -gt 52) { $cleanTitle = $cleanTitle.Substring(0, 52).Trim() }

        $rawApp = if ($sess.SourceAppUserModelId) { [string]$sess.SourceAppUserModelId } else { "" }
        $friendlyApp = Normalize-AppLabel $rawApp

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
            sourceType = "smtc"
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
        if ($isPrimary -or -not $primaryPayload) {
            $primaryPayload = $itemObj
        }
    } catch {}
}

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
        sourceType = "smtc"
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
