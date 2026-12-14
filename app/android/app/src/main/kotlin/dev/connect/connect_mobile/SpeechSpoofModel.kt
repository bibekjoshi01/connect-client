package dev.connect.connect_mobile

import ai.onnxruntime.OnnxTensor
import ai.onnxruntime.OrtEnvironment
import ai.onnxruntime.OrtSession
import android.content.res.AssetManager
import java.nio.FloatBuffer
import java.security.MessageDigest
import kotlin.math.exp
import kotlin.math.sqrt

internal interface SpeechSpoofModel : AutoCloseable {
    // The calling pipeline supplies contiguous 16 kHz mono samples in [-1, 1].
    val windowSamples: Int
    val warningThreshold: Float
    fun spoofScore(samples: FloatArray): Float
}

internal class OnnxSpeechSpoofModel(
    assets: AssetManager,
    private val config: Config,
) : SpeechSpoofModel {
    internal data class Config(
        val asset: String,
        val sha256: String,
        val windowSamples: Int,
        val input: String,
        val output: String,
        val spoofClass: Int,
        val warningThreshold: Float,
        val standardize: Boolean = false,
        val temperature: Float = 1f,
    )

    override val windowSamples = config.windowSamples
    override val warningThreshold = config.warningThreshold
    private val environment = OrtEnvironment.getEnvironment()
    private val shape = longArrayOf(1, windowSamples.toLong())
    private val session: OrtSession

    init {
        require(config.spoofClass in 0..1 && config.temperature > 0 && warningThreshold in 0f..1f)
        val model = assets.open(config.asset).use { it.readBytes() }
        val hash = MessageDigest.getInstance("SHA-256").digest(model).joinToString("") { "%02x".format(it) }
        check(hash == config.sha256)
        session = OrtSession.SessionOptions().use { options ->
            options.setIntraOpNumThreads(1)
            options.setInterOpNumThreads(1)
            environment.createSession(model, options)
        }
    }

    override fun spoofScore(samples: FloatArray): Float {
        require(samples.size == windowSamples)
        if (config.standardize) {
            val mean = samples.average()
            val variance = samples.sumOf { (it - mean) * (it - mean) } / samples.size
            val scale = sqrt(variance + 1e-7)
            for (i in samples.indices) samples[i] = ((samples[i] - mean) / scale).toFloat()
        }
        return OnnxTensor.createTensor(environment, FloatBuffer.wrap(samples), shape).use { input ->
            session.run(mapOf(config.input to input)).use { result ->
                val batch = result.get(config.output)
                    .orElseThrow { IllegalStateException("Missing detector output") }.value as Array<*>
                val logits = batch.single() as FloatArray
                check(logits.size == 2 && logits.all { it.isFinite() })
                val margin = (logits[config.spoofClass] - logits[1 - config.spoofClass]) / config.temperature
                (1.0 / (1.0 + exp(-margin.toDouble()))).toFloat()
            }
        }
    }

    override fun close() = session.close()
}

// A model swap is an asset and adapter change. Keep transport and UI model-agnostic.
internal fun openSpeechSpoofModel(assets: AssetManager): SpeechSpoofModel =
    OnnxSpeechSpoofModel(
        assets,
        OnnxSpeechSpoofModel.Config(
            asset = "speech/tiny-en-int8.onnx",
            sha256 = "dd6949486831a521021e32f1b47d3327b8fd6771d4b210eebe6b4803f14793da",
            windowSamples = 48_000,
            input = "input_values",
            output = "logits",
            spoofClass = 0,
            warningThreshold = .75f,
            standardize = true,
            temperature = 1.6584f,
        ),
    )
