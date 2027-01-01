package com.clipshare.app

import java.io.File
import java.io.InputStream

internal object IncomingFiles {
    const val MAX_BYTES = 10L * 1024 * 1024 * 1024

    fun safeName(name: String?): String {
        val value = name?.trim().orEmpty()
        require(value.isNotEmpty() && value.toByteArray(Charsets.UTF_8).size <= 180 && value != "." && value != "..") { "Invalid file name" }
        require(value.none { it == '/' || it == '\\' || it == ':' || it.code < 32 || it.code == 127 }) { "Invalid file name" }
        return value
    }

    fun stage(input: InputStream, cacheDir: File): File {
        val staged = File.createTempFile("clipshare-incoming-", ".part", cacheDir)
        try {
            staged.outputStream().use { output ->
                val buffer = ByteArray(64 * 1024)
                var total = 0L
                while (true) {
                    val count = input.read(buffer)
                    if (count < 0) break
                    total += count
                    require(total <= MAX_BYTES) { "Incoming file is too large" }
                    output.write(buffer, 0, count)
                }
            }
            return staged
        } catch (error: Exception) {
            staged.delete()
            throw error
        }
    }

    fun save(staged: File, downloadsDir: File, name: String): File {
        val safe = safeName(name)
        require(downloadsDir.isDirectory || downloadsDir.mkdirs()) { "Downloads unavailable" }
        val destinationDir = downloadsDir.canonicalFile
        require(staged.isFile) { "Incoming file is unavailable" }
        val dot = safe.lastIndexOf('.')
        val stem = if (dot > 0) safe.substring(0, dot) else safe
        val ext = if (dot > 0) safe.substring(dot) else ""
        for (index in 0..9999) {
            val candidate = File(destinationDir, if (index == 0) safe else "$stem ($index)$ext")
            require(candidate.canonicalFile.parentFile == destinationDir) { "Invalid destination path" }
            if (!candidate.createNewFile()) continue
            try {
                staged.inputStream().use { input -> candidate.outputStream().use { output -> input.copyTo(output) } }
                staged.delete()
                return candidate
            } catch (error: Exception) {
                candidate.delete()
                throw error
            }
        }
        throw IllegalStateException("Too many files with this name")
    }
}
