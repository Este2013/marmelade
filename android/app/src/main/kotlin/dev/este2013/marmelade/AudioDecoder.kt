package dev.este2013.marmelade

import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.os.Handler
import android.os.Looper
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
import java.util.concurrent.Executors

/**
 * Turns a music file the audio engine cannot read, such as an m4a, into a WAV
 * file that it can, with the phone's own decoder.
 */
object AudioDecoder {
    private const val HEADER_SIZE = 44
    private const val WAIT_US = 10_000L

    // Two, so that preparing the next song never holds up the one asked for.
    private val workers = Executors.newFixedThreadPool(2)
    private val main = Handler(Looper.getMainLooper())

    fun register(engine: FlutterEngine) {
        MethodChannel(engine.dartExecutor.binaryMessenger, "marmelade/decoder")
            .setMethodCallHandler { call, result ->
                if (call.method != "decode") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val from = call.argument<String>("from")!!
                val to = call.argument<String>("to")!!
                workers.execute {
                    try {
                        decode(File(from), File(to))
                        main.post { result.success(null) }
                    } catch (error: Exception) {
                        File(to).delete()
                        main.post { result.error("decode", error.message ?: error.toString(), null) }
                    }
                }
            }
    }

    private fun decode(from: File, to: File) {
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
            BufferedOutputStream(FileOutputStream(to), 1 shl 18).use { out ->
                out.write(ByteArray(HEADER_SIZE))
                write(extractor, codec, out, to)
            }
        } finally {
            codec?.release()
            extractor.release()
        }
    }

    private fun write(
        extractor: MediaExtractor,
        codec: MediaCodec,
        out: BufferedOutputStream,
        to: File,
    ) {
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
                    val buffer = codec.getOutputBuffer(index)!!
                    buffer.position(info.offset)
                    buffer.limit(info.offset + info.size)
                    if (bytes.size < info.size) bytes = ByteArray(info.size)
                    buffer.get(bytes, 0, info.size)
                    out.write(bytes, 0, info.size)
                    written += info.size
                }
                codec.releaseOutputBuffer(index, false)
                if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) break
            }
        }
        if (written == 0L) throw IOException("Nothing in this file could be played")
        out.flush()
        RandomAccessFile(to, "rw").use { it.write(header(output, written)) }
    }

    private fun header(format: MediaFormat, length: Long): ByteArray {
        val channels = format.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
        val rate = format.getInteger(MediaFormat.KEY_SAMPLE_RATE)
        val encoding =
            if (format.containsKey(MediaFormat.KEY_PCM_ENCODING)) {
                format.getInteger(MediaFormat.KEY_PCM_ENCODING)
            } else {
                AudioFormat.ENCODING_PCM_16BIT
            }
        val bits = when (encoding) {
            AudioFormat.ENCODING_PCM_16BIT -> 16
            AudioFormat.ENCODING_PCM_FLOAT -> 32
            AudioFormat.ENCODING_PCM_24BIT_PACKED -> 24
            AudioFormat.ENCODING_PCM_32BIT -> 32
            else -> throw IOException("Unknown sound format $encoding")
        }
        val frame = channels * bits / 8
        return ByteBuffer.allocate(HEADER_SIZE).order(ByteOrder.LITTLE_ENDIAN).apply {
            put("RIFF".toByteArray())
            putInt((length + HEADER_SIZE - 8).toInt())
            put("WAVEfmt ".toByteArray())
            putInt(16)
            putShort((if (encoding == AudioFormat.ENCODING_PCM_FLOAT) 3 else 1).toShort())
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
