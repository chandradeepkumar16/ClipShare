package com.clipshare.desktop

import java.io.File
import java.nio.file.Files
import java.nio.file.StandardCopyOption

/**
 * Shared uninstall manifest & cross-platform launcher for ClipShare Desktop (Windows & macOS).
 * Keeps platform-native termination, registry, launchctl, and file cleanup isolated in native scripts/helpers.
 */
object ClipShareUninstallManifest {
    val homeDotfiles = listOf(
        ".clipshare_id",
        ".clipshare_trusted.json",
        ".clipshare_transfers.json",
        ".clipshare_ss_state.json"
    )
    const val macBundleId = "com.clipshare.macos"
    const val windowsRegistryAppKey = "Software\\ClipShare"
    const val defaultPort = 52520
}

object ClipShareDesktopUninstaller {
    fun currentPlatformName(): String {
        val os = System.getProperty("os.name").lowercase()
        return when {
            os.contains("win") -> "windows"
            os.contains("mac") -> "macos"
            else -> "linux"
        }
    }

    fun launchPlatformUninstaller(
        removeReceivedDownloads: Boolean,
        onBeforeExit: () -> Unit
    ): Result<Unit> {
        val platform = currentPlatformName()
        val pid = ProcessHandle.current().pid()
        val res = when (platform) {
            "windows" -> launchWindowsUninstaller(pid, removeReceivedDownloads)
            "macos" -> launchMacOSUninstaller(pid, removeReceivedDownloads)
            else -> Result.failure(UnsupportedOperationException("Uninstaller is only supported on Windows and macOS"))
        }
        if (res.isSuccess) {
            onBeforeExit()
        }
        return res
    }

    private fun launchWindowsUninstaller(pid: Long, removeReceivedDownloads: Boolean): Result<Unit> = runCatching {
        val tmpDir = File(System.getProperty("java.io.tmpdir"))
        val staged = File(tmpDir, "clipshare_kmp_uninstall_${System.currentTimeMillis()}.ps1")

        val bundledCandidates = listOf(
            File("uninstall.ps1"),
            File("../desktop/uninstall.ps1"),
            File(System.getenv("LOCALAPPDATA") ?: "", "Programs\\ClipShare\\uninstall.ps1")
        )
        val foundScript = bundledCandidates.firstOrNull { it.isFile }
        if (foundScript != null) {
            Files.copy(foundScript.toPath(), staged.toPath(), StandardCopyOption.REPLACE_EXISTING)
        } else {
            val dotfiles = ClipShareUninstallManifest.homeDotfiles.joinToString(",") { "'$it'" }
            val dlCleanup = if (removeReceivedDownloads) {
                "Remove-Item -Path (Join-Path ${'$'}env:USERPROFILE 'Downloads\\ClipShare') -Recurse -Force -ErrorAction SilentlyContinue"
            } else ""
            val dollar = "$"
            staged.writeText(
                """
                param([long]${dollar}WaitPid = $pid)
                for (${dollar}i = 0; ${dollar}i -lt 35; ${dollar}i++) { if (-not (Get-Process -Id ${dollar}WaitPid -ErrorAction SilentlyContinue)) { break }; Start-Sleep -Milliseconds 120 }
                Remove-ItemProperty -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run" -Name "ClipShare" -ErrorAction SilentlyContinue
                Remove-Item -Path "HKCU:\Software\ClipShare","HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\ClipShare" -Recurse -Force -ErrorAction SilentlyContinue
                Get-Process -Name "ClipShare" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
                Remove-Item -Path (Join-Path ${dollar}env:LOCALAPPDATA "Programs\ClipShare"),(Join-Path ${dollar}env:LOCALAPPDATA "ClipShare"),(Join-Path ${dollar}env:APPDATA "ClipShare") -Recurse -Force -ErrorAction SilentlyContinue
                foreach (${dollar}df in @($dotfiles)) { Remove-Item -Path (Join-Path ${dollar}env:USERPROFILE ${dollar}df) -Force -ErrorAction SilentlyContinue }
                $dlCleanup
                Remove-Item -Path "${staged.absolutePath}" -Force -ErrorAction SilentlyContinue
                """.trimIndent()
            )
        }

        val args = mutableListOf(
            "powershell.exe",
            "-NoProfile",
            "-ExecutionPolicy", "Bypass",
            "-WindowStyle", "Hidden",
            "-File", staged.absolutePath,
            "-Silent",
            "-ShowUI",
            "-WaitPid", pid.toString(),
            "-SelfCleanupScriptPath", staged.absolutePath
        )
        if (removeReceivedDownloads) args.add("-RemoveReceivedFiles")
        ProcessBuilder(args).start()
    }

    private fun launchMacOSUninstaller(pid: Long, removeReceivedDownloads: Boolean): Result<Unit> = runCatching {
        val candidates = listOf(
            File("../macosApp/dist/Uninstall ClipShare.app/Contents/MacOS/UninstallClipShare"),
            File("/Applications/ClipShare.app/Contents/Resources/Uninstall ClipShare.app/Contents/MacOS/UninstallClipShare")
        )
        val nativeExec = candidates.firstOrNull { it.isFile && it.canExecute() }
        if (nativeExec != null) {
            val runnerDir = Files.createTempDirectory("ClipShareUninstallerRunner-").toFile()
            val srcApp = nativeExec.parentFile.parentFile.parentFile
            val stagedApp = File(runnerDir, "Uninstall ClipShare.app")
            srcApp.copyRecursively(stagedApp, overwrite = true)
            val stagedExec = File(stagedApp, "Contents/MacOS/UninstallClipShare")
            stagedExec.setExecutable(true)

            val cmd = mutableListOf(
                stagedExec.absolutePath,
                "--wait-pid", pid.toString(),
                "--auto-start",
                "--runner-cleanup-dir", runnerDir.absolutePath
            )
            if (removeReceivedDownloads) cmd.add("--remove-downloads")
            ProcessBuilder(cmd).start()
        } else {
            val scriptFile = File.createTempFile("clipshare_kmp_mac_uninstall_", ".sh")
            val home = System.getProperty("user.home")
            val rmDownloads = if (removeReceivedDownloads) "/bin/rm -rf \"$home/Downloads/ClipShare\"" else ""
            scriptFile.writeText(
                """
                #!/bin/bash
                for _ in $(seq 1 40); do
                  if ! kill -0 $pid 2>/dev/null; then break; fi
                  sleep 0.1
                done
                killall -TERM ClipShare 2>/dev/null || true
                rm -rf /Applications/ClipShare.app "$home/Applications/ClipShare.app" "$home/Library/Application Support/ClipShare" "$home/Library/Preferences/${ClipShareUninstallManifest.macBundleId}.plist" "$home/Library/Caches/${ClipShareUninstallManifest.macBundleId}" "$home/Library/Logs/ClipShare" "$home/.clipshare_id" "$home/.clipshare_trusted.json" "$home/.clipshare_transfers.json" "$home/.clipshare_ss_state.json"
                $rmDownloads
                rm -f "${'$'}0"
                """.trimIndent()
            )
            scriptFile.setExecutable(true)
            ProcessBuilder("/bin/bash", scriptFile.absolutePath).start()
        }
    }
}
