package com.mafix.mafix_ai

import android.content.ContentValues
import android.content.Intent
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val channelName = "mafix/cartoon_renderer"
    private val executor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
    private var renderer: CartoonRenderer? = null
    private var wavConverter: AudioWavConverter? = null
    private var channel: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        renderer = CartoonRenderer(applicationContext)
        wavConverter = AudioWavConverter()
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName).also { methodChannel ->
            methodChannel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "render" -> {
                        val arguments = call.arguments as? Map<String, Any?>
                        if (arguments == null) {
                            result.error("INVALID_ARGUMENTS", "Render arguments are missing.", null)
                            return@setMethodCallHandler
                        }
                        executor.execute {
                            try {
                                val path = renderer?.render(arguments) { progress ->
                                    mainHandler.post { methodChannel.invokeMethod("progress", progress) }
                                } ?: error("Renderer is not ready")
                                mainHandler.post { result.success(path) }
                            } catch (error: Exception) {
                                mainHandler.post { result.error("RENDER_FAILED", error.message ?: "Video rendering failed", null) }
                            }
                        }
                    }
                    "convertAudioToWav" -> {
                        val arguments = call.arguments as? Map<*, *>
                        val path = arguments?.get("path")?.toString()
                        if (path.isNullOrBlank()) {
                            result.error("MISSING_AUDIO", "Audio source path is missing.", null)
                            return@setMethodCallHandler
                        }
                        val outputPath = arguments["outputPath"]?.toString()?.takeIf { it.isNotBlank() }
                            ?: File(cacheDir, "mafix_diarization_${System.currentTimeMillis()}.wav").absolutePath
                        executor.execute {
                            try {
                                val converted = wavConverter?.convert(path, outputPath) ?: error("Audio converter is not ready")
                                mainHandler.post { result.success(converted) }
                            } catch (error: Exception) {
                                mainHandler.post { result.error("AUDIO_CONVERSION_FAILED", error.message ?: "Audio conversion failed", null) }
                            }
                        }
                    }
                    "saveToDownloads" -> {
                        val path = (call.arguments as? Map<*, *>)?.get("path")?.toString()
                        if (path.isNullOrBlank()) {
                            result.error("MISSING_PATH", "Video path is missing.", null)
                            return@setMethodCallHandler
                        }
                        executor.execute {
                            try {
                                val saved = renderer?.saveToDownloads(path) ?: error("Renderer is not ready")
                                mainHandler.post { result.success(saved) }
                            } catch (error: Exception) {
                                mainHandler.post { result.error("SAVE_FAILED", error.message ?: "Could not save video", null) }
                            }
                        }
                    }
                    "openInPlayer" -> {
                        val path = (call.arguments as? Map<*, *>)?.get("path")?.toString()
                        if (path.isNullOrBlank()) {
                            result.error("MISSING_PATH", "Video path is missing.", null)
                            return@setMethodCallHandler
                        }
                        executor.execute {
                            try {
                                val uri = getPlayableUri(path)
                                mainHandler.post {
                                    try {
                                        startActivity(Intent(Intent.ACTION_VIEW).apply {
                                            setDataAndType(uri, "video/mp4")
                                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                        })
                                        result.success(true)
                                    } catch (error: Exception) {
                                        result.error("PLAYER_FAILED", error.message ?: "No video player is available", null)
                                    }
                                }
                            } catch (error: Exception) {
                                mainHandler.post { result.error("PLAYER_FAILED", error.message ?: "Could not prepare video", null) }
                            }
                        }
                    }
                    "cancel" -> {
                        renderer?.cancel()
                        wavConverter?.cancel()
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    private fun getPlayableUri(path: String): Uri {
        if (path.startsWith("content://")) return Uri.parse(path)
        val source = File(path)
        require(source.exists() && source.length() > 0) { "Video file does not exist or is empty" }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, "MAFIX_${System.currentTimeMillis()}.mp4")
                put(MediaStore.MediaColumns.MIME_TYPE, "video/mp4")
                put(MediaStore.MediaColumns.RELATIVE_PATH, Environment.DIRECTORY_MOVIES + "/MAFIX")
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }
            val uri = contentResolver.insert(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, values)
                ?: error("Could not prepare video for playback")
            try {
                contentResolver.openOutputStream(uri).use { output ->
                    requireNotNull(output) { "Could not open video output" }
                    FileInputStream(source).use { it.copyTo(output) }
                }
                contentResolver.update(uri, ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) }, null, null)
                return uri
            } catch (error: Exception) {
                contentResolver.delete(uri, null, null)
                throw error
            }
        }
        MediaScannerConnection.scanFile(this, arrayOf(source.absolutePath), arrayOf("video/mp4"), null)
        return Uri.fromFile(source)
    }

    override fun onDestroy() {
        renderer?.cancel()
        wavConverter?.cancel()
        executor.shutdownNow()
        channel?.setMethodCallHandler(null)
        channel = null
        renderer = null
        wavConverter = null
        super.onDestroy()
    }
}
