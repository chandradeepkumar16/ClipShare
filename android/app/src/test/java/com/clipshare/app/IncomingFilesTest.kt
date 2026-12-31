package com.clipshare.app

import org.junit.Assert.*
import org.junit.Test
import java.io.InputStream
import java.io.IOException
import java.nio.file.Files

class IncomingFilesTest {
    @Test fun stagesFileLargerThanPreviousLimitWithoutReadingEverythingIntoMemory() {
        val directory = Files.createTempDirectory("nearbind-stream-test").toFile()
        val size = 256L * 1024 * 1024
        var remaining = size
        val input = object : InputStream() {
            override fun read(): Int = if (remaining-- > 0) 42 else -1
            override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
                if (remaining <= 0) return -1
                val n = minOf(length.toLong(), remaining).toInt()
                buffer.fill(42, offset, offset + n); remaining -= n
                return n
            }
        }
        try {
            val file = IncomingFiles.stage(input, directory)
            assertEquals(size, file.length())
            file.inputStream().use { assertEquals(42, it.read()) }
            assertEquals(10L * 1024 * 1024 * 1024, IncomingFiles.MAX_BYTES)
        } finally { directory.listFiles()?.forEach { it.delete() }; directory.delete() }
    }
    @Test fun interruptedStreamRemovesItsPartialFile() {
        val directory = Files.createTempDirectory("nearbind-interrupt-test").toFile()
        try {
            try { IncomingFiles.stage(object : InputStream() {
                override fun read(): Int = throw IOException("test interruption")
            }, directory); fail("Expected interruption") } catch (_: IOException) {}
            assertEquals(0, directory.listFiles()!!.size)
        } finally { directory.listFiles()?.forEach { it.delete() }; directory.delete() }
    }
}
