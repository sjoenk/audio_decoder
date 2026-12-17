package nl.silversoft.audio_decoder

import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.AudioFormat
import android.os.Handler
import android.os.Looper
import android.os.Process
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.MethodChannel.MethodCallHandler
import io.flutter.plugin.common.MethodChannel.Result
import android.media.MediaCodecInfo
import android.media.MediaMuxer
import android.content.Context
import java.io.BufferedOutputStream
import java.io.Closeable
import java.io.File
import java.io.FileOutputStream
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import kotlin.math.sqrt
import kotlin.math.max
import kotlin.math.min

class AudioDecoderPlugin : FlutterPlugin, MethodCallHandler {
    companion object {
        /// Standard RIFF/WAV header size in bytes (no extra chunks).
        private const val WAV_HEADER_SIZE = 44

        /// Maximum PCM data size for a standard WAV file.
        /// The RIFF chunk header stores total file size minus 8 as a uint32,
        /// so the data payload can be at most 2^32 - 1 - 36 bytes (~4 GB).
        private const val MAX_WAV_DATA_SIZE = 0xFFFFFFFFL - 36L

        /// Maximum supported target sample rate (384 kHz covers all standard
        /// audio formats including DXD and high-resolution PCM).
        private const val MAX_SAMPLE_RATE = 384_000

        /// Timeout for MediaCodec buffer dequeue calls.
        private const val CODEC_TIMEOUT_US = 10_000L

        /// Buffer for WAV output writes (decoders deliver chunks of a few KB).
        private const val WAV_WRITE_BUFFER_SIZE = 256 * 1024

        /// AAC bit rate of M4A output when the caller sets none.
        private const val DEFAULT_AAC_BIT_RATE = 128_000

        /// Frames per chunk from the native MP3 decoder (~186 ms at 44.1 kHz).
        private const val NATIVE_CHUNK_FRAMES = 8192

        /// Decode MP3 in process; switched off only by tests and benchmarks
        /// (method channel call "setNativeMp3Enabled") to compare with MediaCodec.
        @Volatile private var nativeMp3Enabled = true

        /// Whether conversions resample and mix in C (pcm_converter.c) instead
        /// of in Kotlin. Both give the same bytes; hidden toggle
        /// "setNativeConverterEnabled" lets the tests prove that.
        @Volatile private var nativeConverterEnabled = true

        /**
         * Runs every decode job. Threads are reused between calls and run
         * just below normal priority, so a conversion yields the CPU to the UI
         * and audio threads instead of making the app stutter on slow phones.
         * Unbounded on purpose: the app decides how many jobs run at once, and
         * a quick getAudioInfo must not wait behind a long conversion.
         */
        private val worker: ExecutorService = Executors.newCachedThreadPool { task ->
            Thread({
                try {
                    // Nice 9: below the UI thread, but one step above
                    // THREAD_PRIORITY_BACKGROUND, which moves the thread into
                    // the background cgroup (often little cores only).
                    Process.setThreadPriority(
                        Process.THREAD_PRIORITY_BACKGROUND + Process.THREAD_PRIORITY_MORE_FAVORABLE
                    )
                } catch (_: RuntimeException) {
                    // Not available in JVM unit tests; keep the default priority.
                }
                task.run()
            }, "audio_decoder").apply { isDaemon = true }
        }
    }

    private val mainHandler by lazy { Handler(Looper.getMainLooper()) }

    private fun runInBackground(job: () -> Unit) {
        worker.execute(job)
    }

    private lateinit var channel: MethodChannel
    private lateinit var progressChannel: EventChannel
    private lateinit var context: Context

    /** Sink of the "audio_decoder/progress" event channel; only touched on the main thread. */
    private var progressSink: EventChannel.EventSink? = null

    override fun onAttachedToEngine(flutterPluginBinding: FlutterPlugin.FlutterPluginBinding) {
        channel = MethodChannel(flutterPluginBinding.binaryMessenger, "audio_decoder")
        channel.setMethodCallHandler(this)
        progressChannel = EventChannel(flutterPluginBinding.binaryMessenger, "audio_decoder/progress")
        progressChannel.setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                progressSink = events
            }

            override fun onCancel(arguments: Any?) {
                progressSink = null
            }
        })
        context = flutterPluginBinding.applicationContext
    }

    /** Ids of calls that Dart asked to cancel and that have not stopped yet. */
    private val cancelledIds: MutableSet<Int> = ConcurrentHashMap.newKeySet()

    /** Thrown inside a call that was cancelled. */
    private class CancelledException : Exception("Cancelled")

    /**
     * Reports the progress of the call with [id] ("progressId" argument) on
     * the progress event channel, at most once per percent, and stops the
     * call when Dart cancels it. Without an id it does nothing.
     */
    private inner class Progress(val id: Int?) {
        private var lastPercent = -1
        private var cancelled = false

        /** Throws [CancelledException] once the call has been cancelled. */
        fun checkCancelled() {
            if (id == null) return
            if (cancelled || cancelledIds.remove(id)) {
                cancelled = true
                throw CancelledException()
            }
        }

        fun report(fraction: Double) {
            checkCancelled()
            if (id == null) return
            val percent = (fraction.coerceIn(0.0, 1.0) * 100).toInt()
            if (percent <= lastPercent) return
            lastPercent = percent
            val event = mapOf("id" to id, "progress" to percent / 100.0)
            mainHandler.post { progressSink?.success(event) }
        }
    }

    private fun progressOf(call: MethodCall) = Progress(call.argument<Int>("progressId"))

    /**
     * Answers a failed call with [code], or with CANCELLED when it was
     * cancelled, in which case the partial [outputPath] is removed.
     */
    private fun fail(result: Result, e: Exception, code: String, outputPath: String? = null) {
        val cancelled = e is CancelledException
        if (cancelled && outputPath != null) File(outputPath).delete()
        mainHandler.post { result.error(if (cancelled) "CANCELLED" else code, e.message, null) }
    }

    override fun onMethodCall(call: MethodCall, result: Result) {
        when (call.method) {
            "cancel" -> {
                call.argument<Int>("progressId")?.let { cancelledIds.add(it) }
                result.success(null)
            }
            // Not part of the Dart API: lets the integration tests and the
            // benchmark compare the native MP3 decoder with MediaCodec.
            "setNativeMp3Enabled" -> {
                nativeMp3Enabled = call.argument<Boolean>("enabled") ?: true
                result.success(NativeMp3Decoder.isAvailable)
            }
            "setNativeConverterEnabled" -> {
                nativeConverterEnabled = call.argument<Boolean>("enabled") ?: true
                result.success(NativeMp3Decoder.isAvailable)
            }
            "convertToWav" -> {
                val inputPath = call.argument<String>("inputPath")
                val outputPath = call.argument<String>("outputPath")
                if (inputPath == null || outputPath == null) {
                    result.error("INVALID_ARGUMENTS", "inputPath and outputPath are required", null)
                    return
                }
                val targetSampleRate = call.argument<Int>("sampleRate")
                val targetChannels = call.argument<Int>("channels")
                val targetBitDepth = call.argument<Int>("bitDepth")
                val progress = progressOf(call)
                runInBackground {
                    try {
                        performConversion(inputPath, outputPath, targetSampleRate, targetChannels, targetBitDepth, progress)
                        mainHandler.post {
                            result.success(outputPath)
                        }
                    } catch (e: Exception) {
                        fail(result, e, "CONVERSION_ERROR", outputPath)
                    }
                }
            }
            "convertToM4a" -> {
                val inputPath = call.argument<String>("inputPath")
                val outputPath = call.argument<String>("outputPath")
                if (inputPath == null || outputPath == null) {
                    result.error("INVALID_ARGUMENTS", "inputPath and outputPath are required", null)
                    return
                }
                val options = m4aOptionsOf(call)
                val progress = progressOf(call)
                runInBackground {
                    try {
                        performM4aConversion(inputPath, outputPath, options, progress)
                        mainHandler.post {
                            result.success(outputPath)
                        }
                    } catch (e: Exception) {
                        fail(result, e, "CONVERSION_ERROR", outputPath)
                    }
                }
            }
            "getAudioInfo" -> {
                val path = call.argument<String>("path")
                if (path == null) {
                    result.error("INVALID_ARGUMENTS", "path is required", null)
                    return
                }
                runInBackground {
                    try {
                        val info = performGetAudioInfo(path)
                        mainHandler.post {
                            result.success(info)
                        }
                    } catch (e: Exception) {
                        mainHandler.post {
                            result.error("INFO_ERROR", e.message, null)
                        }
                    }
                }
            }
            "trimAudio" -> {
                val inputPath = call.argument<String>("inputPath")
                val outputPath = call.argument<String>("outputPath")
                val startMs = call.argument<Int>("startMs")
                val endMs = call.argument<Int>("endMs")
                if (inputPath == null || outputPath == null || startMs == null || endMs == null) {
                    result.error("INVALID_ARGUMENTS", "inputPath, outputPath, startMs and endMs are required", null)
                    return
                }
                val progress = progressOf(call)
                runInBackground {
                    try {
                        performTrimAudio(inputPath, outputPath, startMs.toLong(), endMs.toLong(), progress)
                        mainHandler.post {
                            result.success(outputPath)
                        }
                    } catch (e: Exception) {
                        fail(result, e, "TRIM_ERROR", outputPath)
                    }
                }
            }
            "getWaveform" -> {
                val path = call.argument<String>("path")
                val numberOfSamples = call.argument<Int>("numberOfSamples")
                val normalization = call.argument<String>("normalization") ?: "perFile"
                if (path == null || numberOfSamples == null) {
                    result.error("INVALID_ARGUMENTS", "path and numberOfSamples are required", null)
                    return
                }
                val progress = progressOf(call)
                runInBackground {
                    try {
                        val waveform = performGetWaveform(path, numberOfSamples, normalization, progress)
                        mainHandler.post {
                            result.success(waveform)
                        }
                    } catch (e: Exception) {
                        fail(result, e, "WAVEFORM_ERROR")
                    }
                }
            }
            "convertToWavBytes" -> {
                val inputData = call.argument<ByteArray>("inputData")
                val formatHint = call.argument<String>("formatHint")
                if (inputData == null || formatHint == null) {
                    result.error("INVALID_ARGUMENTS", "inputData and formatHint are required", null)
                    return
                }
                val targetSampleRate = call.argument<Int>("sampleRate")
                val targetChannels = call.argument<Int>("channels")
                val targetBitDepth = call.argument<Int>("bitDepth")
                val includeHeader = call.argument<Boolean>("includeHeader") ?: true
                val progress = progressOf(call)
                runInBackground {
                    try {
                        val tempInput = writeTempInput(inputData, formatHint)
                        val tempOutput = File(context.cacheDir, "audio_decoder_out_${System.nanoTime()}.wav")
                        try {
                            performConversion(tempInput.absolutePath, tempOutput.absolutePath, targetSampleRate, targetChannels, targetBitDepth, progress)
                            var outputBytes = tempOutput.readBytes()
                            // Strip the WAV header to return raw PCM.
                            if (!includeHeader && outputBytes.size >= WAV_HEADER_SIZE) {
                                outputBytes = outputBytes.copyOfRange(WAV_HEADER_SIZE, outputBytes.size)
                            }
                            mainHandler.post { result.success(outputBytes) }
                        } finally {
                            tempInput.delete()
                            tempOutput.delete()
                        }
                    } catch (e: Exception) {
                        fail(result, e, "CONVERSION_ERROR")
                    }
                }
            }
            "convertToM4aBytes" -> {
                val inputData = call.argument<ByteArray>("inputData")
                val formatHint = call.argument<String>("formatHint")
                if (inputData == null || formatHint == null) {
                    result.error("INVALID_ARGUMENTS", "inputData and formatHint are required", null)
                    return
                }
                val options = m4aOptionsOf(call)
                val progress = progressOf(call)
                runInBackground {
                    try {
                        val tempInput = writeTempInput(inputData, formatHint)
                        val tempOutput = File(context.cacheDir, "audio_decoder_out_${System.nanoTime()}.m4a")
                        try {
                            performM4aConversion(tempInput.absolutePath, tempOutput.absolutePath, options, progress)
                            val outputBytes = tempOutput.readBytes()
                            mainHandler.post { result.success(outputBytes) }
                        } finally {
                            tempInput.delete()
                            tempOutput.delete()
                        }
                    } catch (e: Exception) {
                        fail(result, e, "CONVERSION_ERROR")
                    }
                }
            }
            "getAudioInfoBytes" -> {
                val inputData = call.argument<ByteArray>("inputData")
                val formatHint = call.argument<String>("formatHint")
                if (inputData == null || formatHint == null) {
                    result.error("INVALID_ARGUMENTS", "inputData and formatHint are required", null)
                    return
                }
                runInBackground {
                    try {
                        val tempInput = writeTempInput(inputData, formatHint)
                        try {
                            val info = performGetAudioInfo(tempInput.absolutePath)
                            mainHandler.post { result.success(info) }
                        } finally {
                            tempInput.delete()
                        }
                    } catch (e: Exception) {
                        mainHandler.post {
                            result.error("INFO_ERROR", e.message, null)
                        }
                    }
                }
            }
            "trimAudioBytes" -> {
                val inputData = call.argument<ByteArray>("inputData")
                val formatHint = call.argument<String>("formatHint")
                val startMs = call.argument<Int>("startMs")
                val endMs = call.argument<Int>("endMs")
                val outputFormat = call.argument<String>("outputFormat") ?: "wav"
                if (inputData == null || formatHint == null || startMs == null || endMs == null) {
                    result.error("INVALID_ARGUMENTS", "inputData, formatHint, startMs and endMs are required", null)
                    return
                }
                val progress = progressOf(call)
                runInBackground {
                    try {
                        val tempInput = writeTempInput(inputData, formatHint)
                        val tempOutput = File(context.cacheDir, "audio_decoder_out_${System.nanoTime()}.$outputFormat")
                        try {
                            performTrimAudio(tempInput.absolutePath, tempOutput.absolutePath, startMs.toLong(), endMs.toLong(), progress)
                            val outputBytes = tempOutput.readBytes()
                            mainHandler.post { result.success(outputBytes) }
                        } finally {
                            tempInput.delete()
                            tempOutput.delete()
                        }
                    } catch (e: Exception) {
                        fail(result, e, "TRIM_ERROR")
                    }
                }
            }
            "getWaveformBytes" -> {
                val inputData = call.argument<ByteArray>("inputData")
                val formatHint = call.argument<String>("formatHint")
                val numberOfSamples = call.argument<Int>("numberOfSamples")
                val normalization = call.argument<String>("normalization") ?: "perFile"
                if (inputData == null || formatHint == null || numberOfSamples == null) {
                    result.error("INVALID_ARGUMENTS", "inputData, formatHint and numberOfSamples are required", null)
                    return
                }
                val progress = progressOf(call)
                runInBackground {
                    try {
                        val tempInput = writeTempInput(inputData, formatHint)
                        try {
                            val waveform = performGetWaveform(tempInput.absolutePath, numberOfSamples, normalization, progress)
                            mainHandler.post { result.success(waveform) }
                        } finally {
                            tempInput.delete()
                        }
                    } catch (e: Exception) {
                        fail(result, e, "WAVEFORM_ERROR")
                    }
                }
            }
            else -> result.notImplemented()
        }
    }

    // region Arguments

    /** Output settings of convertToM4a; `null` keeps the source's value. */
    private data class M4aOptions(val sampleRate: Int?, val channels: Int?, val bitRate: Int)

    private fun m4aOptionsOf(call: MethodCall) = M4aOptions(
        sampleRate = call.argument<Int>("sampleRate"),
        channels = call.argument<Int>("channels"),
        bitRate = call.argument<Int>("bitRate") ?: DEFAULT_AAC_BIT_RATE,
    )

    // endregion

    // region Temp file helpers

    private fun writeTempInput(data: ByteArray, formatHint: String): File {
        val tempFile = File(context.cacheDir, "audio_decoder_in_${System.nanoTime()}.$formatHint")
        tempFile.writeBytes(data)
        return tempFile
    }

    // endregion

    // region Convert to WAV

    private data class AudioTrackInfo(
        val extractor: MediaExtractor,
        val format: MediaFormat,
        val mime: String,
        val sampleRate: Int,
        val channelCount: Int,
        /** Duration of the track in µs, or 0 when the container does not say. */
        val durationUs: Long,
    )

    private fun extractAudioTrack(inputPath: String): AudioTrackInfo {
        val extractor = MediaExtractor()
        extractor.setDataSource(inputPath)

        for (i in 0 until extractor.trackCount) {
            val trackFormat = extractor.getTrackFormat(i)
            val mime = trackFormat.getString(MediaFormat.KEY_MIME) ?: ""
            if (mime.startsWith("audio/")) {
                extractor.selectTrack(i)
                return AudioTrackInfo(
                    extractor = extractor,
                    format = trackFormat,
                    mime = mime,
                    sampleRate = trackFormat.getInteger(MediaFormat.KEY_SAMPLE_RATE),
                    channelCount = trackFormat.getInteger(MediaFormat.KEY_CHANNEL_COUNT),
                    durationUs = if (trackFormat.containsKey(MediaFormat.KEY_DURATION)) {
                        trackFormat.getLong(MediaFormat.KEY_DURATION)
                    } else {
                        0L
                    },
                )
            }
        }

        extractor.release()
        throw Exception("No audio track found in $inputPath")
    }

    private fun performConversion(
        inputPath: String,
        outputPath: String,
        targetSampleRate: Int? = null,
        targetChannels: Int? = null,
        targetBitDepth: Int? = null,
        progress: Progress? = null,
    ) {
        if (targetSampleRate != null && targetSampleRate > MAX_SAMPLE_RATE) {
            throw IllegalArgumentException("targetSampleRate $targetSampleRate exceeds maximum ($MAX_SAMPLE_RATE)")
        }
        val bitsPerSample = targetBitDepth ?: 16

        withPcmSource(inputPath, progress = progress) { source ->
            // The decoder's real output format can differ from the
            // container's (e.g. HE-AAC doubles the rate).
            source.prime()
            // The Kotlin converter also validates the arguments.
            val converter = PcmConverter(
                sourceSampleRate = source.sampleRate,
                sourceChannels = source.channelCount,
                outputSampleRate = targetSampleRate ?: source.sampleRate,
                outputChannels = targetChannels ?: source.channelCount,
                outputBitsPerSample = bitsPerSample,
            )
            val native = if (nativeConverterEnabled) {
                NativePcmConverter.create(
                    source.sampleRate,
                    source.channelCount,
                    converter.outputSampleRate,
                    converter.outputChannels,
                    bitsPerSample,
                )
            } else {
                null
            }
            try {
                writeWav(outputPath, converter.outputSampleRate, converter.outputChannels, bitsPerSample) { write ->
                    var chunk = source.next()
                    while (chunk != null) {
                        val converted = native?.process(chunk, chunk.size) ?: converter.process(chunk)
                        write(converted.bytes, converted.size)
                        chunk = source.next()
                    }
                    val rest = native?.finish() ?: converter.finish()
                    write(rest.bytes, rest.size)
                }
            } finally {
                native?.close()
            }
        }
    }

    // endregion

    // region PCM streaming

    /**
     * Pull-based source of decoded 16-bit PCM.
     *
     * Consumers request one chunk at a time so a track never has to be held in
     * memory as a whole: three hours of 44.1 kHz stereo audio decodes to roughly
     * 1.9 GB of PCM, far beyond the per-app heap limit on Android.
     */
    private interface PcmSource {
        /** The next PCM chunk, or `null` once the stream is exhausted. */
        fun next(): ByteArray?
    }

    /**
     * A [PcmSource] that decodes a file, with the PCM format it produces.
     * Call [prime] before reading [sampleRate] and [channelCount]: some
     * decoders only know their real output format after the first chunk.
     */
    private interface DecodedPcm : PcmSource, Closeable {
        val sampleRate: Int
        val channelCount: Int
        fun prime()
    }

    /**
     * Decodes MP3 in this process with [NativeMp3Decoder].
     *
     * With [timeRangeUs], only the frames from its start up to (not including)
     * its end are emitted, cut at the exact sample. MediaCodec can only filter
     * on whole decoder buffers (one MP3 frame, ~26 ms at 44.1 kHz).
     */
    private class NativeMp3Source(
        private val decoder: NativeMp3Decoder,
        timeRangeUs: LongRange?,
    ) : DecodedPcm {
        override val sampleRate = decoder.sampleRate
        override val channelCount = decoder.channelCount
        private val bytesPerFrame = 2 * channelCount
        private val buffer = ByteArray(NATIVE_CHUNK_FRAMES * bytesPerFrame)
        /** Frames still to emit; Long.MAX_VALUE without a range. */
        private var remainingFrames = Long.MAX_VALUE

        init {
            if (timeRangeUs != null) {
                val startFrame = usToFrame(timeRangeUs.first)
                val endFrame = usToFrame(timeRangeUs.last + 1)
                remainingFrames = (endFrame - startFrame).coerceAtLeast(0)
                if (startFrame > 0 && !decoder.seekToFrame(startFrame)) remainingFrames = 0
            }
        }

        private fun usToFrame(us: Long): Long = us * sampleRate / 1_000_000L

        override fun prime() {}

        override fun next(): ByteArray? {
            if (remainingFrames <= 0) return null
            val maxFrames = minOf(NATIVE_CHUNK_FRAMES.toLong(), remainingFrames).toInt()
            val frames = decoder.read(buffer, maxFrames)
            if (frames <= 0) {
                remainingFrames = 0
                return null
            }
            remainingFrames -= frames
            return buffer.copyOf(frames * bytesPerFrame)
        }

        override fun close() = decoder.close()
    }

    /**
     * Decodes an audio track on demand with [MediaCodec].
     *
     * Each [next] call runs the codec loop just far enough to produce one output
     * chunk, so the decoder stays one buffer ahead of its consumer instead of
     * collecting every chunk up front. When [timeRangeUs] is set, only samples
     * whose presentation time falls inside the range are emitted and input
     * feeding stops as soon as the extractor passes the end of the range.
     *
     * [sampleRate] and [channelCount] start as the container's values and follow
     * the decoder's output format once it reports one (before the first chunk).
     * Chunks are always 16-bit PCM; a decoder that outputs float is converted.
     */
    private class PcmDecoder(
        private val track: AudioTrackInfo,
        private val timeRangeUs: LongRange? = null,
    ) : DecodedPcm {
        override var sampleRate: Int = track.sampleRate
            private set
        override var channelCount: Int = track.channelCount
            private set
        /** PCM encoding of the decoder output; chunks are always handed out as 16-bit. */
        private var outputEncoding = PCM_ENCODING_16BIT
        /** Set once a chunk was handed out; the format may not change after. */
        private var formatFixed = false
        /** A chunk decoded by [prime] and not yet returned by [next]. */
        private var primed: ByteArray? = null
        private var isPrimed = false

        private val decoder = MediaCodec.createDecoderByType(track.mime)
        private val bufferInfo = MediaCodec.BufferInfo()
        private var inputDone = false
        private var outputDone = false
        private var released = false

        init {
            // A throwing initializer leaves the instance unconstructed, so
            // neither close() nor use {} would ever run: release the codec here
            // or its native resources leak.
            try {
                if (timeRangeUs != null && timeRangeUs.first > 0) {
                    track.extractor.seekTo(timeRangeUs.first, MediaExtractor.SEEK_TO_CLOSEST_SYNC)
                }
                decoder.configure(track.format, null, null, 0)
                decoder.start()
            } catch (e: Exception) {
                decoder.release()
                throw e
            }
        }

        /**
         * Decodes the first chunk ahead, so [sampleRate] and [channelCount]
         * hold the decoder's real output format before a caller reads them.
         * [next] returns that chunk first.
         */
        override fun prime() {
            if (isPrimed) return
            primed = decodeNext()
            isPrimed = true
        }

        override fun next(): ByteArray? {
            if (isPrimed) {
                isPrimed = false
                val chunk = primed
                primed = null
                if (chunk != null) return chunk
                if (outputDone) return null
            }
            return decodeNext()
        }

        private fun decodeNext(): ByteArray? {
            while (!outputDone) {
                // Keep every free input buffer filled, and only wait for output
                // when no input could be queued: waiting for one output buffer
                // after each single input left the codec idle for most of the
                // timeout on slow phones.
                val fedInput = feedInput()
                val idx = decoder.dequeueOutputBuffer(bufferInfo, if (fedInput) 0L else CODEC_TIMEOUT_US)
                if (idx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    applyOutputFormat(decoder.outputFormat)
                    continue
                }
                if (idx < 0) continue

                if (bufferInfo.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) {
                    outputDone = true
                }
                val inRange = timeRangeUs == null || bufferInfo.presentationTimeUs in timeRangeUs
                var chunk: ByteArray? = null
                if (bufferInfo.size > 0 && inRange) {
                    val buf = decoder.getOutputBuffer(idx)!!
                    buf.position(bufferInfo.offset)
                    buf.limit(bufferInfo.offset + bufferInfo.size)
                    chunk = toPcm16(buf, outputEncoding)
                }
                decoder.releaseOutputBuffer(idx, false)
                if (chunk != null) {
                    formatFixed = true
                    return chunk
                }
            }
            return null
        }

        /** Queues input into every free buffer; true when at least one was queued. */
        private fun feedInput(): Boolean {
            var fed = false
            while (!inputDone) {
                val idx = decoder.dequeueInputBuffer(0L)
                if (idx < 0) break
                val buf = decoder.getInputBuffer(idx)!!
                val size = track.extractor.readSampleData(buf, 0)
                val sampleTime = track.extractor.sampleTime
                val pastRange = timeRangeUs != null && sampleTime > timeRangeUs.last
                if (size < 0 || pastRange) {
                    decoder.queueInputBuffer(idx, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                    inputDone = true
                } else {
                    decoder.queueInputBuffer(idx, 0, size, sampleTime, 0)
                    track.extractor.advance()
                }
                fed = true
            }
            return fed
        }

        private fun applyOutputFormat(format: MediaFormat) {
            val newRate = if (format.containsKey(MediaFormat.KEY_SAMPLE_RATE)) {
                format.getInteger(MediaFormat.KEY_SAMPLE_RATE)
            } else {
                sampleRate
            }
            val newChannels = if (format.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) {
                format.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
            } else {
                channelCount
            }
            // Callers set up their output from the format of the first chunk;
            // a change after it would silently corrupt the rest of the file.
            if (formatFixed && (newRate != sampleRate || newChannels != channelCount)) {
                throw Exception(
                    "Decoder output format changed mid-stream " +
                        "($sampleRate Hz/$channelCount ch -> $newRate Hz/$newChannels ch)"
                )
            }
            sampleRate = newRate
            channelCount = newChannels
            val encoding = if (format.containsKey(MediaFormat.KEY_PCM_ENCODING)) {
                format.getInteger(MediaFormat.KEY_PCM_ENCODING)
            } else {
                AudioFormat.ENCODING_PCM_16BIT
            }
            if (encoding !in SUPPORTED_DECODER_ENCODINGS) {
                throw Exception(
                    "Unsupported decoder output encoding $encoding " +
                        "(supported: 8, 16, 24 and 32-bit integer PCM and float PCM)"
                )
            }
            outputEncoding = encoding
        }

        override fun close() {
            if (released) return
            released = true
            try { decoder.stop() } catch (_: IllegalStateException) {}
            decoder.release()
            track.extractor.release()
        }
    }

    /**
     * Opens a decoder for [inputPath] and releases it when [block] returns or
     * throws: [NativeMp3Source] for MP3, a MediaCodec [PcmDecoder] otherwise.
     */
    private inline fun <T> withPcmSource(
        inputPath: String,
        timeRangeUs: LongRange? = null,
        progress: Progress? = null,
        block: (DecodedPcm) -> T,
    ): T {
        val track = extractAudioTrack(inputPath)
        // How much audio the source will deliver, for progress reports.
        val expectedUs = if (timeRangeUs == null) {
            track.durationUs
        } else {
            val end = if (track.durationUs > 0) minOf(timeRangeUs.last + 1, track.durationUs) else timeRangeUs.last + 1
            end - timeRangeUs.first
        }
        val wrap: (DecodedPcm) -> DecodedPcm = { source ->
            if (progress == null || progress.id == null) source else ProgressPcm(source, expectedUs, progress)
        }
        if (track.mime == MediaFormat.MIMETYPE_AUDIO_MPEG && nativeMp3Enabled) {
            val native = try {
                NativeMp3Decoder.open(inputPath)
            } catch (e: Exception) {
                track.extractor.release()
                throw e
            }
            if (native != null) {
                track.extractor.release()
                val source = try {
                    NativeMp3Source(native, timeRangeUs)
                } catch (e: Exception) {
                    native.close()
                    throw e
                }
                return source.use { block(wrap(it)) }
            }
            // Not a stream dr_mp3 can read: let MediaCodec try.
        }
        val decoder = try {
            PcmDecoder(track, timeRangeUs)
        } catch (e: Exception) {
            track.extractor.release()
            throw e
        }
        return decoder.use { block(wrap(it)) }
    }

    /**
     * Passes [source] through and reports how much of [expectedUs] of audio
     * it has delivered so far, or only checks for a cancel when [expectedUs]
     * is unknown (0).
     */
    private class ProgressPcm(
        private val source: DecodedPcm,
        private val expectedUs: Long,
        private val progress: Progress,
    ) : DecodedPcm by source {
        private var frames = 0L

        override fun next(): ByteArray? {
            val chunk = source.next() ?: return null
            frames += chunk.size / (2 * source.channelCount)
            if (expectedUs > 0) {
                progress.report(frames * 1_000_000.0 / source.sampleRate / expectedUs)
            } else {
                progress.checkCancelled()
            }
            return chunk
        }
    }

    /**
     * Converts the 16-bit PCM of [source] to [outputSampleRate] Hz and
     * [outputChannels] channels, still 16-bit.
     */
    private class ConvertedPcm(
        private val source: PcmSource,
        sourceSampleRate: Int,
        sourceChannels: Int,
        val outputSampleRate: Int,
        val outputChannels: Int,
    ) : PcmSource, Closeable {
        private val converter = PcmConverter(sourceSampleRate, sourceChannels, outputSampleRate, outputChannels, 16)
        private val native = if (nativeConverterEnabled) {
            NativePcmConverter.create(sourceSampleRate, sourceChannels, outputSampleRate, outputChannels, 16)
        } else {
            null
        }
        private var finished = false

        override fun next(): ByteArray? {
            while (!finished) {
                val chunk = source.next()
                val output = if (chunk == null) {
                    finished = true
                    native?.finish() ?: converter.finish()
                } else {
                    native?.process(chunk, chunk.size) ?: converter.process(chunk)
                }
                if (output.size > 0) return output.bytes.copyOf(output.size)
            }
            return null
        }

        override fun close() {
            native?.close()
        }
    }

    /**
     * Streams every chunk of [source] into a RIFF/WAV file at [outputPath].
     */
    private fun streamPcmToWav(
        source: PcmSource,
        outputPath: String,
        sampleRate: Int,
        channelCount: Int,
        bitsPerSample: Int,
    ) {
        writeWav(outputPath, sampleRate, channelCount, bitsPerSample) { write ->
            while (true) {
                val chunk = source.next() ?: break
                write(chunk, chunk.size)
            }
        }
    }

    /**
     * Writes a RIFF/WAV file at [outputPath] with the PCM that [body] passes
     * to its write function, then patches the header with the final data size.
     *
     * Writes go through a large buffer: decoders deliver chunks of a few
     * kilobytes, and one unbuffered write per chunk made the flash storage of
     * low-end phones a bottleneck. The file is removed when anything fails.
     */
    private fun writeWav(
        outputPath: String,
        sampleRate: Int,
        channelCount: Int,
        bitsPerSample: Int,
        body: (write: (ByteArray, Int) -> Unit) -> Unit,
    ) {
        val outputFile = File(outputPath)
        outputFile.delete()
        try {
            var totalPcmBytes = 0L
            BufferedOutputStream(FileOutputStream(outputFile), WAV_WRITE_BUFFER_SIZE).use { out ->
                // Placeholder header; rewritten below with the actual data size.
                out.write(buildWavHeader(0, sampleRate, channelCount, bitsPerSample))
                body { bytes, length ->
                    if (length > 0) {
                        out.write(bytes, 0, length)
                        totalPcmBytes += length
                        if (totalPcmBytes > MAX_WAV_DATA_SIZE) {
                            throw Exception("WAV output exceeds maximum size (~4 GB). Consider splitting the audio into shorter segments.")
                        }
                    }
                }
            }
            // The toInt() cast is safe: totalPcmBytes is validated against
            // MAX_WAV_DATA_SIZE, so the bit pattern is a valid uint32 value
            // that ByteBuffer.putInt writes correctly in little-endian.
            RandomAccessFile(outputFile, "rw").use { raf ->
                raf.write(buildWavHeader(totalPcmBytes.toInt(), sampleRate, channelCount, bitsPerSample))
            }
        } catch (e: Exception) {
            outputFile.delete()
            throw e
        }
    }

    // endregion

    // region Convert to M4A

    private fun performM4aConversion(
        inputPath: String,
        outputPath: String,
        options: M4aOptions = M4aOptions(null, null, DEFAULT_AAC_BIT_RATE),
        progress: Progress? = null,
    ) {
        if (options.sampleRate != null && options.sampleRate > MAX_SAMPLE_RATE) {
            throw IllegalArgumentException("sampleRate ${options.sampleRate} exceeds maximum ($MAX_SAMPLE_RATE)")
        }
        // Decoding and encoding are interleaved: each PCM chunk is handed to the
        // AAC encoder as soon as it comes out of the decoder, so peak memory
        // stays independent of the audio duration.
        withPcmSource(inputPath, progress = progress) { source ->
            source.prime()
            val sampleRate = options.sampleRate ?: source.sampleRate
            val channels = options.channels ?: source.channelCount
            if (sampleRate == source.sampleRate && channels == source.channelCount) {
                encodePcmToM4a(source, outputPath, sampleRate, channels, options.bitRate)
            } else {
                ConvertedPcm(source, source.sampleRate, source.channelCount, sampleRate, channels).use { converted ->
                    encodePcmToM4a(converted, outputPath, sampleRate, channels, options.bitRate)
                }
            }
        }
    }

    // endregion

    // region Get Audio Info

    private fun performGetAudioInfo(path: String): Map<String, Any> {
        val extractor = MediaExtractor()
        extractor.setDataSource(path)

        var audioTrackIndex = -1
        var format: MediaFormat? = null
        for (i in 0 until extractor.trackCount) {
            val trackFormat = extractor.getTrackFormat(i)
            val mime = trackFormat.getString(MediaFormat.KEY_MIME) ?: ""
            if (mime.startsWith("audio/")) {
                audioTrackIndex = i
                format = trackFormat
                break
            }
        }
        if (audioTrackIndex == -1 || format == null) {
            extractor.release()
            throw Exception("No audio track found in $path")
        }

        val sampleRate = format.getInteger(MediaFormat.KEY_SAMPLE_RATE)
        val channelCount = format.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
        val durationUs = if (format.containsKey(MediaFormat.KEY_DURATION)) {
            format.getLong(MediaFormat.KEY_DURATION)
        } else {
            0L
        }
        val durationMs = (durationUs / 1000).toInt()
        val bitRate = if (format.containsKey(MediaFormat.KEY_BIT_RATE)) {
            format.getInteger(MediaFormat.KEY_BIT_RATE)
        } else {
            0
        }
        val mime = format.getString(MediaFormat.KEY_MIME) ?: "unknown"
        val formatStr = mimeToFormat(mime)

        extractor.release()

        return mapOf(
            "durationMs" to durationMs,
            "sampleRate" to sampleRate,
            "channels" to channelCount,
            "bitRate" to bitRate,
            "format" to formatStr,
        )
    }

    private fun mimeToFormat(mime: String): String {
        return when (mime) {
            "audio/mpeg" -> "mp3"
            "audio/mp4a-latm" -> "aac"
            "audio/flac" -> "flac"
            "audio/vorbis" -> "vorbis"
            "audio/opus" -> "opus"
            "audio/raw" -> "pcm"
            "audio/amr-wb" -> "amr"
            "audio/3gpp" -> "amr"
            else -> mime.removePrefix("audio/")
        }
    }

    // endregion

    // region Trim Audio

    private fun performTrimAudio(inputPath: String, outputPath: String, startMs: Long, endMs: Long, progress: Progress? = null) {
        val bitsPerSample = 16
        val timeRangeUs = (startMs * 1000) until (endMs * 1000)
        val outputExt = outputPath.substringAfterLast('.').lowercase()

        // The trimmed range is streamed straight to the encoder or to disk; a
        // trim that spans hours of audio therefore costs no more memory than a
        // trim of a few seconds.
        withPcmSource(inputPath, timeRangeUs, progress) { source ->
            source.prime()
            if (outputExt == "m4a") {
                encodePcmToM4a(source, outputPath, source.sampleRate, source.channelCount, DEFAULT_AAC_BIT_RATE)
            } else {
                streamPcmToWav(source, outputPath, source.sampleRate, source.channelCount, bitsPerSample)
            }
        }
    }

    // endregion

    // region Get Waveform

    private fun performGetWaveform(
        path: String,
        numberOfSamples: Int,
        normalization: String = "perFile",
        progress: Progress? = null,
    ): List<Double> {
        // Fail fast on an invalid normalization mode before setting up the
        // MediaExtractor and decoding the PCM samples.
        if (normalization != "perFile" && normalization != "absolute") {
            throw IllegalArgumentException(
                "Unknown waveform normalization: $normalization"
            )
        }

        val accumulator = WaveformAccumulator(numberOfSamples)
        withPcmSource(path, progress = progress) { source ->
            while (true) {
                val chunk = source.next() ?: break
                accumulator.addPcm(chunk)
            }
        }
        return accumulator.build(normalization)
    }

    /**
     * Reduces decoded 16-bit PCM [samples] to a normalized RMS waveform of
     * [numberOfSamples] points. Thin wrapper around [WaveformAccumulator] for
     * callers that already hold the full sample array.
     */
    internal fun computeWaveform(
        samples: ShortArray,
        numberOfSamples: Int,
        normalization: String = "perFile",
    ): List<Double> {
        val accumulator = WaveformAccumulator(numberOfSamples)
        accumulator.addSamples(samples, samples.size)
        return accumulator.build(normalization)
    }

    /**
     * Accumulates RMS energy for a waveform while the audio is still decoding.
     *
     * Holding every decoded sample is not an option — three hours of 44.1 kHz
     * stereo audio is close to a billion samples — so energy is folded into a
     * fixed set of buckets instead. Each bucket covers [samplesPerBucket]
     * consecutive samples; once the array is full, adjacent buckets are merged
     * pairwise and the span per bucket doubles. Memory therefore stays bounded
     * regardless of duration, while short inputs (which never trigger a merge)
     * are summarized sample-exact.
     *
     * The window bounds in [build] are computed with 64-bit arithmetic on
     * purpose: for longer files the product `i * totalSamples` easily exceeds
     * Int.MAX_VALUE, which would silently overflow to a negative offset (#45).
     * The caller is expected to validate the normalization mode beforehand.
     */
    internal class WaveformAccumulator(private val numberOfSamples: Int) {
        private val sumSquares: DoubleArray
        private val counts: LongArray

        /** Number of samples each full bucket covers; doubles on every merge. */
        private var samplesPerBucket = 1L
        private var bucketCount = 0
        private var totalSamples = 0L
        private var pendingByte: Byte = 0
        private var hasPendingByte = false

        init {
            // Aim for BUCKETS_PER_WINDOW buckets per output point so window
            // bounds land close to a bucket edge, keeping the RMS error
            // negligible once merging kicks in.
            val target = numberOfSamples.toLong() * BUCKETS_PER_WINDOW
            val capacity = target.coerceIn(MIN_BUCKETS, MAX_BUCKETS).toInt()
            // An even capacity keeps pairwise merging exact.
            val evenCapacity = capacity + (capacity % 2)
            sumSquares = DoubleArray(evenCapacity)
            counts = LongArray(evenCapacity)
        }

        /**
         * Adds a chunk of interleaved little-endian 16-bit PCM. A sample split
         * across two chunks is carried over instead of dropped.
         */
        fun addPcm(chunk: ByteArray) {
            var offset = 0
            if (hasPendingByte && chunk.isNotEmpty()) {
                add(littleEndianShort(pendingByte, chunk[0]))
                hasPendingByte = false
                offset = 1
            }
            while (offset + 1 < chunk.size) {
                add(littleEndianShort(chunk[offset], chunk[offset + 1]))
                offset += 2
            }
            if (offset < chunk.size) {
                pendingByte = chunk[offset]
                hasPendingByte = true
            }
        }

        private fun littleEndianShort(low: Byte, high: Byte): Short =
            (((high.toInt() and 0xFF) shl 8) or (low.toInt() and 0xFF)).toShort()

        /** Adds the first [count] samples of [samples]. */
        fun addSamples(samples: ShortArray, count: Int) {
            for (i in 0 until count) {
                add(samples[i])
            }
        }

        private fun add(sample: Short) {
            if (bucketCount == 0 || counts[bucketCount - 1] >= samplesPerBucket) {
                if (bucketCount == counts.size) mergeAdjacentBuckets()
                bucketCount++
                sumSquares[bucketCount - 1] = 0.0
                counts[bucketCount - 1] = 0L
            }
            val value = sample.toDouble()
            sumSquares[bucketCount - 1] += value * value
            counts[bucketCount - 1]++
            totalSamples++
        }

        /** Halves the resolution so more samples fit in the same arrays. */
        private fun mergeAdjacentBuckets() {
            var dst = 0
            var src = 0
            while (src < bucketCount) {
                sumSquares[dst] = sumSquares[src] + sumSquares[src + 1]
                counts[dst] = counts[src] + counts[src + 1]
                dst++
                src += 2
            }
            bucketCount = dst
            samplesPerBucket *= 2
        }

        /** Sum of squares over the sample range `[start, end)`. */
        private fun sumSquaresIn(start: Long, end: Long): Double {
            var sum = 0.0
            // Every bucket but the last is full, so bucket b starts at
            // b * samplesPerBucket.
            var bucket = (start / samplesPerBucket).toInt()
            while (bucket < bucketCount) {
                val bucketStart = bucket.toLong() * samplesPerBucket
                if (bucketStart >= end) break
                val bucketEnd = bucketStart + counts[bucket]
                val overlap = min(end, bucketEnd) - max(start, bucketStart)
                if (overlap > 0) {
                    sum += if (overlap >= counts[bucket]) {
                        sumSquares[bucket]
                    } else {
                        // Partial overlap: assume the energy is spread evenly
                        // across the bucket.
                        sumSquares[bucket] * overlap / counts[bucket]
                    }
                }
                bucket++
            }
            return sum
        }

        /** Builds the normalized waveform from everything accumulated so far. */
        fun build(normalization: String): List<Double> {
            if (totalSamples == 0L) {
                return List(numberOfSamples) { 0.0 }
            }

            val windowSize = max(1L, totalSamples / numberOfSamples)
            val waveform = mutableListOf<Double>()
            var maxRms = 0.0

            for (i in 0 until numberOfSamples) {
                val start = i.toLong() * totalSamples / numberOfSamples
                if (start >= totalSamples) break
                val end = min(start + windowSize, totalSamples)

                val rms = sqrt(sumSquaresIn(start, end) / (end - start))
                waveform.add(rms)
                if (rms > maxRms) maxRms = rms
            }

            // Scale to 0.0-1.0 according to the requested normalization mode.
            // Samples are signed 16-bit PCM with range [-32768, 32767], so the
            // absolute mode divides by the max magnitude (32768) to keep the
            // result inside [0.0, 1.0] even when a window is filled with -32768.
            // (normalization is already validated up front.)
            val normalized = if (normalization == "absolute") {
                waveform.map { it / 32768.0 }
            } else if (maxRms > 0) {
                waveform.map { it / maxRms }
            } else {
                waveform
            }

            // Pad if needed
            return if (normalized.size < numberOfSamples) {
                normalized + List(numberOfSamples - normalized.size) { 0.0 }
            } else {
                normalized
            }
        }

        private companion object {
            const val BUCKETS_PER_WINDOW = 256L
            const val MIN_BUCKETS = 1024L

            /// Caps the accumulator at ~4 MB (one Double plus one Long per bucket).
            const val MAX_BUCKETS = 262_144L
        }
    }

    // endregion

    // region M4A encoding helper

    /**
     * Encodes the PCM delivered by [source] to AAC and muxes it into an M4A
     * file at [outputPath].
     *
     * Chunks are pulled from [source] one at a time while the encoder drains, so
     * only the chunk currently being copied into an input buffer is held in
     * memory (#49).
     */
    private fun encodePcmToM4a(source: PcmSource, outputPath: String, sampleRate: Int, channelCount: Int, bitRate: Int) {
        val outputFile = File(outputPath)
        if (outputFile.exists()) outputFile.delete()

        val encoderFormat = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_AAC, sampleRate, channelCount)
        encoderFormat.setInteger(MediaFormat.KEY_AAC_PROFILE, MediaCodecInfo.CodecProfileLevel.AACObjectLC)
        encoderFormat.setInteger(MediaFormat.KEY_BIT_RATE, bitRate)
        encoderFormat.setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 16384)

        val encoder = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_AAC)
        val muxer: MediaMuxer
        try {
            encoder.configure(encoderFormat, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            encoder.start()
            muxer = MediaMuxer(outputPath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
        } catch (e: Exception) {
            encoder.release()
            outputFile.delete()
            throw e
        }

        var muxerTrackIndex = -1
        var muxerStarted = false

        val encBufferInfo = MediaCodec.BufferInfo()
        var currentChunk: ByteArray? = null
        var chunkOffset = 0
        var encInputDone = false
        var encOutputDone = false
        var framesEncoded = 0L
        val bytesPerFrame = 2 * channelCount

        try {
            // Inside the try, so a decode error still releases the encoder and
            // muxer and removes the partial file.
            currentChunk = source.next()
            while (!encOutputDone) {
                // Same pattern as the decoder loop: queue PCM into every free
                // input buffer and drain every finished output buffer without
                // waiting, and only block when neither made progress. Waiting
                // up to 10 ms for an input and then 10 ms for an output buffer
                // on every turn (one turn per 1024-sample AAC frame) made WAV
                // to M4A take over two minutes for a 4.5 minute song on a
                // Moto e32.
                var progressed = false
                while (!encInputDone) {
                    val idx = encoder.dequeueInputBuffer(0L)
                    if (idx < 0) break
                    progressed = true
                    val buf = encoder.getInputBuffer(idx)!!
                    buf.clear()
                    // Fill whole frames only, so the frame count below stays
                    // exact even when the buffer size is not a multiple of
                    // the frame size (e.g. multi-channel audio). Buffers too
                    // small for a single frame fall back to a plain fill.
                    val alignedCapacity = (buf.remaining() / bytesPerFrame) * bytesPerFrame
                    val limit = if (alignedCapacity > 0) alignedCapacity else buf.remaining()
                    var written = 0
                    while (written < limit) {
                        val chunk = currentChunk ?: break
                        val toCopy = minOf(chunk.size - chunkOffset, limit - written)
                        buf.put(chunk, chunkOffset, toCopy)
                        written += toCopy
                        chunkOffset += toCopy
                        if (chunkOffset >= chunk.size) {
                            currentChunk = source.next()
                            chunkOffset = 0
                        }
                    }
                    // Derive the timestamp from the running frame count
                    // instead of accumulating per-buffer deltas, which would
                    // drift on long recordings.
                    val presentationTimeUs = framesEncoded * 1_000_000L / sampleRate
                    if (written == 0) {
                        encoder.queueInputBuffer(idx, 0, 0, presentationTimeUs, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                        encInputDone = true
                    } else {
                        encoder.queueInputBuffer(idx, 0, written, presentationTimeUs, 0)
                        framesEncoded += written / bytesPerFrame
                    }
                }
                var timeoutUs = if (progressed) 0L else CODEC_TIMEOUT_US
                while (!encOutputDone) {
                    val idx = encoder.dequeueOutputBuffer(encBufferInfo, timeoutUs)
                    timeoutUs = 0L
                    if (idx >= 0) {
                        if (encBufferInfo.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) {
                            encOutputDone = true
                        }
                        // Codec-specific data reaches the muxer through the output
                        // format, so it must not be written as a sample.
                        val isCodecConfig = encBufferInfo.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG != 0
                        if (encBufferInfo.size > 0 && muxerStarted && !isCodecConfig) {
                            val buf = encoder.getOutputBuffer(idx)!!
                            buf.position(encBufferInfo.offset)
                            buf.limit(encBufferInfo.offset + encBufferInfo.size)
                            muxer.writeSampleData(muxerTrackIndex, buf, encBufferInfo)
                        }
                        encoder.releaseOutputBuffer(idx, false)
                    } else if (idx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                        muxerTrackIndex = muxer.addTrack(encoder.outputFormat)
                        muxer.start()
                        muxerStarted = true
                    } else if (idx == MediaCodec.INFO_TRY_AGAIN_LATER) {
                        break
                    }
                }
            }

            if (muxerStarted) {
                muxer.stop()
            }
        } catch (e: Exception) {
            outputFile.delete()
            throw e
        } finally {
            try { encoder.stop() } catch (_: IllegalStateException) {}
            encoder.release()
            muxer.release()
        }
    }

    // endregion

    // region WAV header helper

    private fun buildWavHeader(
        pcmDataSize: Int, sampleRate: Int, channels: Int, bitsPerSample: Int
    ): ByteArray {
        val byteRate = sampleRate * channels * bitsPerSample / 8
        val blockAlign = channels * bitsPerSample / 8
        val buffer = ByteBuffer.allocate(WAV_HEADER_SIZE).order(ByteOrder.LITTLE_ENDIAN)

        buffer.put("RIFF".toByteArray(Charsets.US_ASCII))
        buffer.putInt(36 + pcmDataSize)
        buffer.put("WAVE".toByteArray(Charsets.US_ASCII))
        buffer.put("fmt ".toByteArray(Charsets.US_ASCII))
        buffer.putInt(16)
        buffer.putShort(1)
        buffer.putShort(channels.toShort())
        buffer.putInt(sampleRate)
        buffer.putInt(byteRate)
        buffer.putShort(blockAlign.toShort())
        buffer.putShort(bitsPerSample.toShort())
        buffer.put("data".toByteArray(Charsets.US_ASCII))
        buffer.putInt(pcmDataSize)

        return buffer.array()
    }

    // endregion

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
        progressChannel.setStreamHandler(null)
    }
}
