package dev.fira.fira_player

import androidx.annotation.OptIn
import androidx.media3.common.Metadata
import androidx.media3.common.util.UnstableApi
import androidx.media3.extractor.metadata.id3.ChapterFrame
import androidx.media3.extractor.metadata.id3.TextInformationFrame
import okhttp3.Request
import java.io.File
import java.io.RandomAccessFile
import kotlin.math.min

/**
 * Lightweight chapter extractor for Media3 playback:
 * 1. Parses ID3 `ChapterFrame` (`CHAP` + `TIT2`) from Media3 `onMetadata`.
 * 2. Probes MKV EBML `SeekHead` -> `Chapters` (`0x1043A770`) -> `ChapterAtom`
 *    for local files and HTTP Range streams (including the Rust `127.0.0.1` proxy)
 *    so Skip Intro / Skip Outro and seekbar chapter markers work on Android HDR/DV!
 */
@OptIn(UnstableApi::class)
internal object FiraMedia3ChapterExtractor {

    data class ChapterItem(
        val index: Int,
        val title: String,
        val startMs: Long,
    ) {
        fun toEventMap(): Map<String, Any?> = mapOf(
            "index" to index,
            "title" to title,
            "startMs" to startMs,
        )
    }

    // EBML element IDs (Matroska specification)
    private const val ID_EBML = 0x1A45DFA3L
    private const val ID_SEGMENT = 0x18538067L
    private const val ID_SEEK_HEAD = 0x114D9B74L
    private const val ID_SEEK = 0x4DBBL
    private const val ID_SEEK_ID = 0x53ABL
    private const val ID_SEEK_POSITION = 0x53ACL
    private const val ID_CHAPTERS = 0x1043A770L
    private const val ID_EDITION_ENTRY = 0x45B9L
    private const val ID_CHAPTER_ATOM = 0xB6L
    private const val ID_CHAPTER_TIME_START = 0x91L
    private const val ID_CHAPTER_DISPLAY = 0x80L
    private const val ID_CHAP_STRING = 0x85L

    private const val HEADER_PROBE_BYTES = 64 * 1024
    private const val MAX_CHAPTERS_BYTES = 512 * 1024

    fun extractFromMetadata(metadata: Metadata): List<ChapterItem> {
        val out = ArrayList<ChapterItem>()
        for (i in 0 until metadata.length()) {
            val entry = metadata.get(i)
            if (entry is ChapterFrame) {
                var title: String? = null
                for (subIdx in 0 until entry.subFrameCount) {
                    val sub = entry.getSubFrame(subIdx)
                    if (sub is TextInformationFrame && (sub.id == "TIT2" || sub.id == "TT2")) {
                        title = sub.values.firstOrNull()?.takeIf { it.isNotBlank() }
                        if (title != null) break
                    }
                }
                val startMs = entry.startTimeMs.toLong().coerceAtLeast(0L)
                out.add(
                    ChapterItem(
                        index = out.size,
                        title = title ?: entry.chapterId.ifBlank { "Chapter ${out.size + 1}" },
                        startMs = startMs,
                    ),
                )
            }
        }
        return normalizeChapters(out)
    }

    /**
     * Probes Matroska (`MKV`/`MKA`/`WebM`) chapters from a local file path or HTTP/HTTPS URL
     * using at most two bounded range reads (`SeekHead` header + `Chapters` element).
     */
    fun probeMatroskaChapters(
        rawUri: String,
        headers: Map<String, String>,
        allowInsecureTls: Boolean,
    ): List<ChapterItem> {
        val trimmed = rawUri.trim()
        if (trimmed.isEmpty()) return emptyList()
        return try {
            val reader: (Long, Int) -> ByteArray? = when {
                trimmed.startsWith("http://", ignoreCase = true) ||
                    trimmed.startsWith("https://", ignoreCase = true) -> { offset, length ->
                    readHttpRange(trimmed, headers, allowInsecureTls, offset, length)
                }
                trimmed.startsWith("file://", ignoreCase = true) -> {
                    val path = android.net.Uri.parse(trimmed).path ?: return emptyList()
                    val file = File(path)
                    if (!file.isFile) return emptyList()
                    val localReader: (Long, Int) -> ByteArray? = { offset, length ->
                        readLocalRange(file, offset, length)
                    }
                    localReader
                }
                !trimmed.contains("://") -> {
                    val file = File(trimmed)
                    if (!file.isFile) return emptyList()
                    val localReader: (Long, Int) -> ByteArray? = { offset, length ->
                        readLocalRange(file, offset, length)
                    }
                    localReader
                }
                else -> return emptyList()
            }
            extractMatroskaChapters(reader)
        } catch (_: Throwable) {
            emptyList()
        }
    }

    internal fun extractMatroskaChapters(readRange: (Long, Int) -> ByteArray?): List<ChapterItem> {
        val head = readRange(0L, HEADER_PROBE_BYTES) ?: return emptyList()
        if (head.size < 16) return emptyList()

        // Verify EBML magic (0x1A 0x45 0xDF 0xA3).
        val firstId = readElementId(head, 0) ?: return emptyList()
        if (firstId.value != ID_EBML) return emptyList()
        val ebmlSize = readVintSize(head, firstId.nextPos) ?: return emptyList()
        val ebmlRemaining = (head.size - ebmlSize.nextPos).coerceAtLeast(0).toLong()
        if (ebmlSize.value < 0L || ebmlSize.value > ebmlRemaining) return emptyList()
        val segmentStart = ebmlSize.nextPos + ebmlSize.value.toInt()
        if (segmentStart < 0 || segmentStart >= head.size) return emptyList()

        val segId = readElementId(head, segmentStart) ?: return emptyList()
        if (segId.value != ID_SEGMENT) return emptyList()
        val segSize = readVintSize(head, segId.nextPos) ?: return emptyList()
        val segmentDataOffset = segSize.nextPos.toLong()

        var pos = segSize.nextPos
        var chaptersRelativeOffset: Long? = null

        // Scan top-level Segment children present in the initial 64 KiB header.
        while (pos < head.size - 2) {
            val childId = readElementId(head, pos) ?: break
            val childSize = readVintSize(head, childId.nextPos) ?: break
            val childDataStart = childSize.nextPos
            val childDataLen = childSize.value
            val remaining = (head.size - childDataStart).coerceAtLeast(0).toLong()
            if (childDataLen < 0L) break

            if (childId.value == ID_CHAPTERS) {
                if (childDataLen <= remaining && childDataLen <= MAX_CHAPTERS_BYTES.toLong()) {
                    val endPos = childDataStart + childDataLen.toInt()
                    return parseChaptersElement(head, childDataStart, endPos)
                }
                chaptersRelativeOffset = (pos - segmentDataOffset.toInt()).toLong()
                break
            } else if (childId.value == ID_SEEK_HEAD) {
                val endPos = childDataStart + childDataLen.coerceAtMost(remaining).toInt()
                val found = findChaptersOffsetInSeekHead(head, childDataStart, endPos)
                if (found != null) {
                    chaptersRelativeOffset = found
                    break
                }
            }

            if (childDataLen > remaining) break
            val nextPos = childDataStart + childDataLen.toInt()
            if (nextPos <= pos) break
            pos = nextPos
        }

        val relOffset = chaptersRelativeOffset ?: return emptyList()
        if (relOffset < 0L || relOffset > Long.MAX_VALUE - segmentDataOffset) return emptyList()
        val absOffset = segmentDataOffset + relOffset
        if (absOffset < 0L) return emptyList()

        val chapChunk = readRange(absOffset, MAX_CHAPTERS_BYTES) ?: return emptyList()
        val chapId = readElementId(chapChunk, 0) ?: return emptyList()
        if (chapId.value != ID_CHAPTERS) return emptyList()
        val chapSize = readVintSize(chapChunk, chapId.nextPos) ?: return emptyList()
        val chapRemaining = (chapChunk.size - chapSize.nextPos).coerceAtLeast(0).toLong()
        val chapLen = if (chapSize.value < 0L) {
            chapRemaining
        } else {
            chapSize.value.coerceAtMost(chapRemaining)
        }
        val chapEnd = chapSize.nextPos + chapLen.toInt()
        return parseChaptersElement(chapChunk, chapSize.nextPos, chapEnd)
    }

    private fun findChaptersOffsetInSeekHead(buf: ByteArray, start: Int, end: Int): Long? {
        var pos = start
        while (pos < end - 2) {
            val id = readElementId(buf, pos) ?: break
            val size = readVintSize(buf, id.nextPos) ?: break
            val remaining = (end - size.nextPos).coerceAtLeast(0).toLong()
            if (size.value < 0L) break
            val dataEnd = size.nextPos + size.value.coerceAtMost(remaining).toInt()
            if (dataEnd <= pos) break
            if (id.value == ID_SEEK) {
                var seekPos = size.nextPos
                var targetId: Long? = null
                var targetOffset: Long? = null
                while (seekPos < dataEnd - 1) {
                    val fId = readElementId(buf, seekPos) ?: break
                    val fSize = readVintSize(buf, fId.nextPos) ?: break
                    val fRemaining = (dataEnd - fSize.nextPos).coerceAtLeast(0).toLong()
                    if (fSize.value < 0L) break
                    val fEnd = fSize.nextPos + fSize.value.coerceAtMost(fRemaining).toInt()
                    if (fEnd <= seekPos) break
                    when (fId.value) {
                        ID_SEEK_ID -> targetId = readUnsignedInt(buf, fSize.nextPos, fEnd - fSize.nextPos)
                        ID_SEEK_POSITION -> targetOffset = readUnsignedInt(buf, fSize.nextPos, fEnd - fSize.nextPos)
                    }
                    seekPos = fEnd
                }
                if (targetId == ID_CHAPTERS && targetOffset != null) {
                    return targetOffset
                }
            }
            pos = dataEnd
        }
        return null
    }

    private fun parseChaptersElement(buf: ByteArray, start: Int, end: Int): List<ChapterItem> {
        val raw = ArrayList<ChapterItem>()
        var pos = start
        while (pos < end - 2) {
            val id = readElementId(buf, pos) ?: break
            val size = readVintSize(buf, id.nextPos) ?: break
            val remaining = (end - size.nextPos).coerceAtLeast(0).toLong()
            if (size.value < 0L) break
            val dataEnd = size.nextPos + size.value.coerceAtMost(remaining).toInt()
            if (dataEnd <= pos) break
            if (id.value == ID_EDITION_ENTRY) {
                parseEditionEntry(buf, size.nextPos, dataEnd, raw)
                if (raw.isNotEmpty()) break // Use primary EditionEntry.
            }
            pos = dataEnd
        }
        return normalizeChapters(raw)
    }

    private fun parseEditionEntry(buf: ByteArray, start: Int, end: Int, out: MutableList<ChapterItem>) {
        var pos = start
        while (pos < end - 2) {
            val id = readElementId(buf, pos) ?: break
            val size = readVintSize(buf, id.nextPos) ?: break
            val remaining = (end - size.nextPos).coerceAtLeast(0).toLong()
            if (size.value < 0L) break
            val dataEnd = size.nextPos + size.value.coerceAtMost(remaining).toInt()
            if (dataEnd <= pos) break
            if (id.value == ID_CHAPTER_ATOM) {
                parseChapterAtom(buf, size.nextPos, dataEnd, out)
            }
            pos = dataEnd
        }
    }

    private fun parseChapterAtom(buf: ByteArray, start: Int, end: Int, out: MutableList<ChapterItem>) {
        var pos = start
        var startNs: Long? = null
        var title: String? = null
        while (pos < end - 1) {
            val id = readElementId(buf, pos) ?: break
            val size = readVintSize(buf, id.nextPos) ?: break
            val remaining = (end - size.nextPos).coerceAtLeast(0).toLong()
            if (size.value < 0L) break
            val dataEnd = size.nextPos + size.value.coerceAtMost(remaining).toInt()
            if (dataEnd <= pos) break
            when (id.value) {
                ID_CHAPTER_TIME_START -> startNs = readUnsignedInt(buf, size.nextPos, dataEnd - size.nextPos)
                ID_CHAPTER_DISPLAY -> {
                    if (title == null) {
                        title = parseChapterDisplayTitle(buf, size.nextPos, dataEnd)
                    }
                }
            }
            pos = dataEnd
        }
        if (startNs != null) {
            val startMs = (startNs / 1_000_000L).coerceAtLeast(0L)
            out.add(
                ChapterItem(
                    index = out.size,
                    title = title?.takeIf { it.isNotBlank() } ?: "Chapter ${out.size + 1}",
                    startMs = startMs,
                ),
            )
        }
    }

    private fun parseChapterDisplayTitle(buf: ByteArray, start: Int, end: Int): String? {
        var pos = start
        while (pos < end - 1) {
            val id = readElementId(buf, pos) ?: break
            val size = readVintSize(buf, id.nextPos) ?: break
            val remaining = (end - size.nextPos).coerceAtLeast(0).toLong()
            if (size.value < 0L) break
            val dataEnd = size.nextPos + size.value.coerceAtMost(remaining).toInt()
            if (dataEnd <= pos) break
            if (id.value == ID_CHAP_STRING && dataEnd > size.nextPos) {
                return String(buf, size.nextPos, dataEnd - size.nextPos, Charsets.UTF_8).trim()
            }
            pos = dataEnd
        }
        return null
    }

    private fun normalizeChapters(items: List<ChapterItem>): List<ChapterItem> {
        if (items.isEmpty()) return emptyList()
        return items
            .sortedBy { it.startMs }
            .mapIndexed { idx, item -> item.copy(index = idx) }
    }

    private data class VintToken(val value: Long, val nextPos: Int)

    private fun readElementId(buf: ByteArray, offset: Int): VintToken? {
        if (offset >= buf.size) return null
        val first = buf[offset].toInt() and 0xFF
        if (first == 0) return null
        var mask = 0x80
        var length = 1
        while (length <= 4 && (first and mask) == 0) {
            mask = mask shr 1
            length++
        }
        if (length > 4 || offset + length > buf.size) return null
        var value = first.toLong()
        for (i in 1 until length) {
            value = (value shl 8) or (buf[offset + i].toInt() and 0xFF).toLong()
        }
        return VintToken(value, offset + length)
    }

    private fun readVintSize(buf: ByteArray, offset: Int): VintToken? {
        if (offset >= buf.size) return null
        val first = buf[offset].toInt() and 0xFF
        if (first == 0) return null
        var mask = 0x80
        var length = 1
        while (length <= 8 && (first and mask) == 0) {
            mask = mask shr 1
            length++
        }
        if (length > 8 || offset + length > buf.size) return null
        var value = (first and (mask - 1)).toLong()
        for (i in 1 until length) {
            value = (value shl 8) or (buf[offset + i].toInt() and 0xFF).toLong()
        }
        // In Matroska EBML, all data bits set to 1 encodes "unknown size".
        val allOnes = (1L shl (7 * length)) - 1L
        val decoded = if (value == allOnes) -1L else value
        return VintToken(decoded, offset + length)
    }

    private fun readUnsignedInt(buf: ByteArray, offset: Int, length: Int): Long {
        val safeLen = length.coerceIn(0, 8)
        var value = 0L
        for (i in 0 until safeLen) {
            if (offset + i >= buf.size) break
            value = (value shl 8) or (buf[offset + i].toInt() and 0xFF).toLong()
        }
        return value
    }

    private fun readLocalRange(file: File, offset: Long, length: Int): ByteArray? {
        if (offset < 0L || length <= 0 || offset >= file.length()) return null
        RandomAccessFile(file, "r").use { raf ->
            raf.seek(offset)
            val toRead = min(length.toLong(), file.length() - offset).toInt()
            if (toRead <= 0) return null
            val out = ByteArray(toRead)
            val read = raf.read(out)
            return if (read > 0) {
                if (read == toRead) out else out.copyOf(read)
            } else {
                null
            }
        }
    }

    private fun readHttpRange(
        url: String,
        headers: Map<String, String>,
        allowInsecureTls: Boolean,
        offset: Long,
        length: Int,
    ): ByteArray? {
        if (offset < 0L || length <= 0) return null
        val reqBuilder = Request.Builder()
            .url(url)
            .header("Range", "bytes=$offset-${offset + length - 1}")
        for ((k, v) in headers) {
            if (!k.equals("Range", ignoreCase = true)) {
                reqBuilder.header(k, v)
            }
        }
        val client = FiraMedia3HttpClientHolder.client(allowInsecureTls)
        client.newCall(reqBuilder.build()).execute().use { resp ->
            if (!resp.isSuccessful) return null
            if (offset > 0L && resp.code != 206) return null
            val body = resp.body ?: return null
            val stream = body.byteStream()
            val out = ByteArray(length)
            var total = 0
            while (total < length) {
                val n = stream.read(out, total, length - total)
                if (n <= 0) break
                total += n
            }
            return if (total > 0) {
                if (total == length) out else out.copyOf(total)
            } else {
                null
            }
        }
    }
}
