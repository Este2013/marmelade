package dev.este2013.marmelade

import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.util.Log
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.BufferedOutputStream
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.IOException
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import kotlin.math.abs
import kotlin.math.max

/**
 * Turns a music file the audio engine cannot read, such as an m4a, into a WAV
 * file that it can, with the phone's own decoder.
 *
 * An old phone takes many seconds over a song, so the answer comes once the
 * first few seconds of sound are there. The file has its full length from the
 * start, silent where the sound is yet to come. "progress" says how far the
 * sound goes, for the player to wait when it gets there first.
 */
object AudioDecoder {
    private const val HEADER_SIZE = 44
    private const val WAIT_US = 10_000L

    /** How much sound is there before a song may start. */
    private const val HEAD_START_S = 3

    /** Every so many pieces of sound, some fiftieth of a second each. */
    private const val CHECK_EVERY = 50

    /** Sound that may not be in the file yet, only on its way there. */
    private const val BUFFER_SIZE = 1 shl 16

    /** The files in the making, and how many milliseconds of each are there. */
    private val making = ConcurrentHashMap<String, Long>()

    // Two, so that preparing the next song never holds up the one asked for.
    private val workers = Executors.newFixedThreadPool(2)
    private val main = Handler(Looper.getMainLooper())

    fun register(engine: FlutterEngine) {
        MethodChannel(engine.dartExecutor.binaryMessenger, "marmelade/decoder")
            .setMethodCallHandler { call, result ->
                if (call.method == "progress") {
                    // Nothing for a file that is whole.
                    result.success(making[call.argument<String>("to")!!])
                    return@setMethodCallHandler
                }
                if (call.method != "decode") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val from = call.argument<String>("from")!!
                val to = call.argument<String>("to")!!
                workers.execute {
                    // An old phone busy drawing the spectrum would hardly get
                    // to it otherwise, and the song waits for this.
                    Process.setThreadPriority(Process.THREAD_PRIORITY_AUDIO)
                    var answered = false
                    val ready = {
                        if (!answered) {
                            answered = true
                            main.post { result.success(null) }
                        }
                    }
                    making[to] = 0L
                    try {
                        decode(File(from), File(to), ready)
                        making.remove(to)
                        ready()
                    } catch (error: Exception) {
                        making.remove(to)
                        if (answered) {
                            // It is playing: what was made of it stays.
                            Log.w("marmelade", "The end of a song could not be decoded", error)
                        } else {
                            File(to).delete()
                            main.post { result.error("decode", error.message ?: error.toString(), null) }
                        }
                    }
                }
            }
    }

    private fun decode(from: File, to: File, ready: () -> Unit) {
        val extractor = MediaExtractor()
        var codec: MediaCodec? = null
        try {
            FileInputStream(from).use { extractor.setDataSource(it.fd) }
            val track = (0 until extractor.trackCount).firstOrNull {
                extractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true
            } ?: throw IOException("There is no audio in this file")
            extractor.selectTrack(track)
            val format = extractor.getTrackFormat(track)
            val mime = format.getString(MediaFormat.KEY_MIME)!!
            codec = try {
                MediaCodec.createDecoderByType(mime)
            } catch (error: Exception) {
                throw IOException("This phone cannot play $mime", error)
            }
            // Not in step with playing: as fast as it goes.
            format.setInteger(MediaFormat.KEY_PRIORITY, 1)
            format.setInteger(MediaFormat.KEY_OPERATING_RATE, Short.MAX_VALUE.toInt())
            codec.configure(format, null, null, 0)
            codec.start()
            val duration =
                if (format.containsKey(MediaFormat.KEY_DURATION)) format.getLong(MediaFormat.KEY_DURATION) else 0L
            RandomAccessFile(to, "rw").use { write(extractor, codec, it, to, duration, ready) }
        } finally {
            codec?.release()
            extractor.release()
        }
    }

    private fun write(
        extractor: MediaExtractor,
        codec: MediaCodec,
        file: RandomAccessFile,
        to: File,
        durationUs: Long,
        ready: () -> Unit,
    ) {
        file.seek(HEADER_SIZE.toLong())
        val out = BufferedOutputStream(FileOutputStream(file.fd), BUFFER_SIZE)
        var expected = 0L
        var second = 0L
        var headStart = Long.MAX_VALUE
        var pieces = 0
        val info = MediaCodec.BufferInfo()
        var output = codec.outputFormat
        var fed = false
        var written = 0L
        var bytes = ByteArray(0)
        while (true) {
            // Every free buffer is filled before waiting for sound. One in, one
            // out would spend the time waiting on the decoder, not decoding.
            while (!fed) {
                val index = codec.dequeueInputBuffer(0)
                if (index < 0) break
                val size = extractor.readSampleData(codec.getInputBuffer(index)!!, 0)
                if (size < 0) {
                    codec.queueInputBuffer(index, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                    fed = true
                } else {
                    codec.queueInputBuffer(index, 0, size, extractor.sampleTime, 0)
                    extractor.advance()
                }
            }
            val index = codec.dequeueOutputBuffer(info, WAIT_US)
            if (index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                // Said before the first sound, and the only place the real
                // rate is given for the kinds of AAC that double it.
                output = codec.outputFormat
            } else if (index >= 0) {
                if (info.size > 0) {
                    if (written == 0L && durationUs > 0) {
                        second = output.getInteger(MediaFormat.KEY_SAMPLE_RATE).toLong() * frameSize(output)
                        expected = durationUs * output.getInteger(MediaFormat.KEY_SAMPLE_RATE) / 1_000_000 *
                            frameSize(output)
                        headStart = second * HEAD_START_S
                        file.setLength(HEADER_SIZE + expected)
                        writeHeader(file, output, expected)
                    }
                    val buffer = codec.getOutputBuffer(index)!!
                    buffer.position(info.offset)
                    buffer.limit(info.offset + info.size)
                    if (bytes.size < info.size) bytes = ByteArray(info.size)
                    buffer.get(bytes, 0, info.size)
                    out.write(bytes, 0, info.size)
                    written += info.size
                    if (written >= headStart) {
                        headStart = Long.MAX_VALUE
                        out.flush()
                        ready()
                    }
                    if (second > 0) making[to.path] = max(0L, written - BUFFER_SIZE) * 1000 / second
                }
                codec.releaseOutputBuffer(index, false)
                if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) break
                // The song was skipped, and its file removed.
                if (++pieces % CHECK_EVERY == 0 && !to.exists()) return
            }
        }
        if (written == 0L) throw IOException("Nothing in this file could be played")
        out.flush()
        // The length said by the music file is right to a few milliseconds.
        // Only a wrong one is put right, for the next time the song is opened.
        if (expected == 0L || abs(written - expected) > frameSize(output).toLong() * output.getInteger(MediaFormat.KEY_SAMPLE_RATE) / 4) {
            writeHeader(file, output, written)
        }
    }

    /** At the start of the file, wherever the writing is. */
    private fun writeHeader(file: RandomAccessFile, format: MediaFormat, length: Long) {
        val header = ByteBuffer.wrap(header(format, length))
        while (header.hasRemaining()) file.channel.write(header, header.position().toLong())
    }

    private fun frameSize(format: MediaFormat) =
        format.getInteger(MediaFormat.KEY_CHANNEL_COUNT) * bitsOf(format) / 8

    private fun bitsOf(format: MediaFormat) = when (val encoding = encodingOf(format)) {
        AudioFormat.ENCODING_PCM_16BIT -> 16
        AudioFormat.ENCODING_PCM_FLOAT -> 32
        AudioFormat.ENCODING_PCM_24BIT_PACKED -> 24
        AudioFormat.ENCODING_PCM_32BIT -> 32
        else -> throw IOException("Unknown sound format $encoding")
    }

    private fun encodingOf(format: MediaFormat) =
        if (format.containsKey(MediaFormat.KEY_PCM_ENCODING)) {
            format.getInteger(MediaFormat.KEY_PCM_ENCODING)
        } else {
            AudioFormat.ENCODING_PCM_16BIT
        }

    private fun header(format: MediaFormat, length: Long): ByteArray {
        val channels = format.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
        val rate = format.getInteger(MediaFormat.KEY_SAMPLE_RATE)
        val bits = bitsOf(format)
        val frame = frameSize(format)
        return ByteBuffer.allocate(HEADER_SIZE).order(ByteOrder.LITTLE_ENDIAN).apply {
            put("RIFF".toByteArray())
            putInt((length + HEADER_SIZE - 8).toInt())
            put("WAVEfmt ".toByteArray())
            putInt(16)
            putShort((if (encodingOf(format) == AudioFormat.ENCODING_PCM_FLOAT) 3 else 1).toShort())
            putShort(channels.toShort())
            putInt(rate)
            putInt(rate * frame)
            putShort(frame.toShort())
            putShort(bits.toShort())
            put("data".toByteArray())
            putInt(length.toInt())
        }.array()
    }
}
