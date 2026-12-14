package dev.connect.connect_mobile

import android.os.Process
import android.os.SystemClock
import android.util.Log
import java.util.concurrent.ThreadPoolExecutor
import kotlin.math.PI
import kotlin.math.ceil
import kotlin.math.cos
import kotlin.math.roundToInt
import kotlin.math.sin

private const val ANALYSIS_HOP_FRAMES = 50
private const val CONFIRMATION_FRAMES = 2 * ANALYSIS_HOP_FRAMES
private const val MIN_VOICED_FRAMES = 50
private const val MIN_RECENT_VOICED_FRAMES = 30
private const val MIN_RMS_SQUARED = .000016f
private const val DISCONTINUITY_FRAMES = 10
private const val WARNING_HOLD_MS = 4_000L

internal enum class SpeechInputState { WAITING, CHECKING, INTERRUPTED }

internal data class SpeechDetectionUpdate(
    val score: Int? = null,
    val unavailable: Boolean = false,
    val input: SpeechInputState? = null,
)

internal class CallSpeechDetection(
    private val handle: Long,
    private val executor: ThreadPoolExecutor,
    private val modelFactory: () -> SpeechSpoofModel,
    private val report: (SpeechDetectionUpdate) -> Unit,
) : Runnable, AutoCloseable {
    @Volatile private var running = true
    private var generation = 0L

    fun start() {
        generation = NativeVoice.setSpeechAnalysis(handle, true)
        if (generation != 0L) executor.execute(this)
    }

    override fun run() {
        if (!running) return
        Process.setThreadPriority(Process.THREAD_PRIORITY_BACKGROUND)
        val pcm = ShortArray(960)
        var input = FloatArray(0)
        try {
            modelFactory().use { model ->
                val window = SpeechAnalysisWindow(model.windowSamples)
                val warning = SpeechWarningPolicy(model.warningThreshold)
                val metadata = LongArray(2)
                input = FloatArray(model.windowSamples)
                var lastSequence = 0L
                var lastScored = 0L
                var lastStatusCheck = 0L
                var waitingFrames = 0
                var inputState = SpeechInputState.WAITING
                var lastUpdate = SpeechDetectionUpdate(input = inputState)
                var heldScore: Int? = null
                var warningUntil = 0L

                fun publish(score: Int? = null) {
                    val now = SystemClock.elapsedRealtime()
                    if (score != null) {
                        heldScore = score
                        warningUntil = now + WARNING_HOLD_MS
                    }
                    if (now >= warningUntil) heldScore = null
                    val update = SpeechDetectionUpdate(score = heldScore, input = inputState)
                    if (running && update != lastUpdate) {
                        lastUpdate = update
                        report(update)
                    }
                }

                try {
                    while (running) {
                        if (!NativeVoice.readSpeechFrame(handle, generation, pcm, metadata)) {
                            if (heldScore != null) publish()
                            Thread.sleep(15)
                            continue
                        }
                        if (!running) break
                        val sequence = metadata[0]
                        waitingFrames = if (metadata[1] == 0L) waitingFrames + 1 else 0
                        if ((lastSequence != 0L && !window.bridgeGap(sequence - lastSequence - 1)) ||
                            waitingFrames == DISCONTINUITY_FRAMES
                        ) {
                            window.clear()
                            warning.clear()
                            inputState = SpeechInputState.INTERRUPTED
                            lastStatusCheck = sequence
                            publish()
                        }
                        lastSequence = sequence
                        if (waitingFrames >= DISCONTINUITY_FRAMES) {
                            if (heldScore != null) publish()
                            continue
                        }
                        window.append(pcm, metadata[1] == NativeVoice.SPEECH_FRAME_DECODED)
                        val currentInput = window.inputState
                        if (currentInput == SpeechInputState.CHECKING && sequence - lastScored >= ANALYSIS_HOP_FRAMES) {
                            lastScored = sequence
                            lastStatusCheck = sequence
                            inputState = currentInput
                            window.copyTo(input)
                            publish(warning.add(model.spoofScore(input), sequence, window.hasRecentSpeech))
                        } else if (currentInput != SpeechInputState.CHECKING &&
                            sequence - lastStatusCheck >= ANALYSIS_HOP_FRAMES
                        ) {
                            lastStatusCheck = sequence
                            inputState = currentInput
                            warning.clear()
                            publish()
                        }
                    }
                } finally {
                    window.clear()
                }
            }
        } catch (error: Exception) {
            unavailable(error)
        } catch (error: LinkageError) {
            unavailable(error)
        } finally {
            pcm.fill(0)
            input.fill(0f)
        }
    }

    private fun unavailable(error: Throwable) {
        if (!running) return
        Log.w("ConnectCalls", "Speech detector unavailable: ${error.javaClass.simpleName}")
        report(SpeechDetectionUpdate(unavailable = true))
    }

    override fun close() {
        running = false
        executor.remove(this)
        NativeVoice.setSpeechAnalysis(handle, false)
    }
}

internal class SpeechWarningPolicy(private val threshold: Float) {
    private var firstPositiveFrame: Long? = null
    private var quiet = 0
    private var warning: Int? = null

    fun add(score: Float, frame: Long, hasRecentSpeech: Boolean): Int? {
        require(score.isFinite() && score in 0f..1f)
        if (score < threshold) {
            firstPositiveFrame = null
        } else {
            val first = firstPositiveFrame ?: frame
            firstPositiveFrame = first
            // Overlapping windows can score the same speech highly more than once.
            if (warning == null && frame - first >= CONFIRMATION_FRAMES && hasRecentSpeech) {
                warning = (score * 100).roundToInt()
            }
        }
        quiet = if (score < threshold - .15f) quiet + 1 else 0
        if (quiet >= 2) warning = null
        return warning
    }

    fun clear() {
        firstPositiveFrame = null
        quiet = 0
        warning = null
    }
}

internal class SpeechAnalysisWindow(private val windowSamples: Int) {
    private val frameSamples = 320
    private val capacity = ceil(windowSamples.toDouble() / frameSamples).toInt()
    private val samples = FloatArray(capacity * frameSamples)
    private val silence = ShortArray(frameSamples * 3)
    private val direct = BooleanArray(capacity)
    private val voiced = BooleanArray(capacity)
    private val resampler = SpeechResampler()
    private var next = 0
    private var count = 0
    private var directCount = 0
    private var voicedCount = 0

    init { require(windowSamples in 16_000..96_000) }

    val eligible: Boolean
        get() = inputState == SpeechInputState.CHECKING

    val inputState: SpeechInputState
        get() = when {
            count < capacity -> SpeechInputState.WAITING
            directCount * 100 < capacity * 85 -> SpeechInputState.INTERRUPTED
            voicedCount < MIN_VOICED_FRAMES -> SpeechInputState.WAITING
            else -> SpeechInputState.CHECKING
        }

    fun bridgeGap(missingFrames: Long): Boolean {
        if (missingFrames !in 0L until DISCONTINUITY_FRAMES.toLong()) return false
        // Preserve the timeline across short analysis drops without counting gaps as speech.
        repeat(missingFrames.toInt()) { append(silence, decoded = false) }
        return true
    }

    val hasRecentSpeech: Boolean
        get() {
            var recentVoiced = 0
            for (i in 1..minOf(count, CONFIRMATION_FRAMES)) {
                if (voiced[(next + capacity - i) % capacity]) recentVoiced++
            }
            return recentVoiced >= MIN_RECENT_VOICED_FRAMES
        }

    fun append(pcm: ShortArray, decoded: Boolean) {
        if (direct[next]) directCount--
        if (voiced[next]) voicedCount--
        val offset = next * frameSamples
        resampler.process(pcm, samples, offset)
        direct[next] = decoded
        // A simple energy gate excludes quiet audio. Quality is checked separately.
        var squares = 0f
        if (decoded) {
            for (i in offset until offset + frameSamples) squares += samples[i] * samples[i]
        }
        voiced[next] = decoded && squares >= frameSamples * MIN_RMS_SQUARED
        if (direct[next]) directCount++
        if (voiced[next]) voicedCount++
        count = minOf(capacity, count + 1)
        next = (next + 1) % capacity
    }

    fun copyTo(output: FloatArray) {
        check(eligible && output.size == windowSamples)
        val start = (next * frameSamples + samples.size - windowSamples) % samples.size
        val first = minOf(windowSamples, samples.size - start)
        samples.copyInto(output, 0, start, start + first)
        samples.copyInto(output, first, 0, windowSamples - first)
    }

    fun clear() {
        next = 0
        count = 0
        directCount = 0
        voicedCount = 0
        samples.fill(0f)
        direct.fill(false)
        voiced.fill(false)
        resampler.clear()
    }
}

// 48 to 16 kHz anti-alias decimator. Retain filter history across 20 ms frames.
private class SpeechResampler {
    private val taps = FloatArray(63) { i ->
        val t = i - 31
        val cutoff = 7_200.0 / 48_000
        val sinc = if (t == 0) 2 * cutoff else sin(2 * PI * cutoff * t) / (PI * t)
        (sinc * (.54 - .46 * cos(2 * PI * i / 62))).toFloat()
    }.also { values ->
        val sum = values.sum()
        for (i in values.indices) values[i] /= sum
    }
    private val history = taps.size - 1
    private val input = FloatArray(history + 960)

    fun process(pcm: ShortArray, output: FloatArray, offset: Int) {
        for (i in pcm.indices) input[history + i] = pcm[i] / 32768f
        for (i in 0 until 320) {
            var sample = 0f
            for (tap in taps.indices) sample += input[i * 3 + tap] * taps[tap]
            output[offset + i] = sample.coerceIn(-1f, 1f)
        }
        input.copyInto(input, 0, 960, 960 + history)
    }

    fun clear() = input.fill(0f)
}
