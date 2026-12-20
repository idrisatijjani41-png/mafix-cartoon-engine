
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

    private val channelName = "mafix/media"
    private val stickmanTtsChannelName = "mafix/stickman_tts"
    private val stickmanVideoChannelName = "mafix/stickman_video"

    private val executor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

    private var stickmanVideoRenderer: StickmanVideoRenderer? = null
    private var frameStream: StickmanFrameStream? = null

    private var channel: MethodChannel? = null
    private var stickmanTtsChannel: MethodChannel? = null
    private var stickmanVideoChannel: MethodChannel? = null

    private var stickmanTtsBridge: StickmanTtsBridge? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        stickmanVideoRenderer = StickmanVideoRenderer(applicationContext)
        stickmanTtsBridge = StickmanTtsBridge(applicationContext)

        channel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            channelName
        ).also { methodChannel ->
            methodChannel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "saveToDownloads" -> {
                        val path = (call.arguments as? Map<*, *>)
                            ?.get("path")?.toString()

                        if (path.isNullOrBlank()) {
                            result.error(
                                "MISSING_PATH",
                                "Video file path is missing.",
                                null
                            )
                            return@setMethodCallHandler
                        }

                        executor.execute {
                            try {
                                val savedPath = MediaSaver.saveToDownloads(
                                    applicationContext,
                                    path
                                )

                                mainHandler.post {
                                    result.success(savedPath)
                                }
                            } catch (error: Exception) {
                                mainHandler.post {
                                    result.error(
                                        "SAVE_FAILED",
                                        error.message,
                                        null
                                    )
                                }
                            }
                        }
                    }

                    "openInPlayer" -> {
                        val path = (call.arguments as? Map<*, *>)
                            ?.get("path")?.toString()

                        if (path.isNullOrBlank()) {
                            result.error(
                                "MISSING_PATH",
                                "Video file path is missing.",
                                null
                            )
                            return@setMethodCallHandler
                        }

                        executor.execute {
                            try {
                                val uri = getPlayableUri(path)

                                mainHandler.post {
                                    try {
                                        val intent = Intent(
                                            Intent.ACTION_VIEW
                                        ).apply {
                                            setDataAndType(uri, "video/mp4")
                                            addFlags(
                                                Intent.FLAG_GRANT_READ_URI_PERMISSION
                                            )
                                        }

                                        startActivity(intent)
                                        result.success(true)
                                    } catch (error: Exception) {
                                        result.error(
                                            "PLAYER_FAILED",
                                            error.message,
                                            null
                                        )
                                    }
                                }
                            } catch (error: Exception) {
                                mainHandler.post {
                                    result.error(
                                        "PLAYER_FAILED",
                                        error.message,
                                        null
                                    )
                                }
                            }
                        }
                    }

                    else -> result.notImplemented()
                }
            }
        }

        stickmanTtsChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            stickmanTtsChannelName
        ).also { methodChannel ->
            methodChannel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "isAvailable" -> {
                        result.success(
                            stickmanTtsBridge?.isAvailable() == true
                        )
                    }

                    "speak" -> {
                        val arguments = call.arguments as? Map<*, *>
                        val text = arguments?.get("text")
                            ?.toString()?.trim().orEmpty()

                        if (text.isBlank()) {
                            result.success(false)
                            return@setMethodCallHandler
                        }

                        val language =
                            arguments?.get("language")?.toString()
                                ?: "en-US"

                        val speechRate =
                            (arguments?.get("speechRate") as? Number)
                                ?.toFloat() ?: 0.9f

                        val pitch =
                            (arguments?.get("pitch") as? Number)
                                ?.toFloat() ?: 1.0f

                        val accepted = stickmanTtsBridge?.speak(
                            text = text,
                            language = language,
                            speechRate = speechRate,
                            pitch = pitch
                        ) == true

                        result.success(accepted)
                    }

                    "synthesizeToFile" -> {
                        val arguments = call.arguments as? Map<*, *>

                        val text = arguments?.get("text")
                            ?.toString()?.trim().orEmpty()

                        val outputPath = arguments?.get("outputPath")
                            ?.toString().orEmpty()

                        if (text.isBlank() || outputPath.isBlank()) {
                            result.error(
                                "INVALID_ARGUMENTS",
                                "Dialogue text and outputPath are required.",
                                null
                            )
                            return@setMethodCallHandler
                        }

                        val language =
                            arguments?.get("language")?.toString() ?: "en-US"

                        val speechRate =
                            (arguments?.get("speechRate") as? Number)
                                ?.toFloat() ?: 0.9f

                        val pitch =
                            (arguments?.get("pitch") as? Number)
                                ?.toFloat() ?: 1.0f

                        executor.execute {
                            try {
                                val audioPath =
                                    stickmanTtsBridge?.synthesizeToFile(
                                        text = text,
                                        outputFile = File(outputPath),
                                        language = language,
                                        speechRate = speechRate,
                                        pitch = pitch
                                    ) ?: throw IllegalStateException(
                                        "Stickman TTS is not ready."
                                    )

                                mainHandler.post {
                                    result.success(audioPath)
                                }
                            } catch (error: Exception) {
                                mainHandler.post {
                                    result.error(
                                        "TTS_SYNTHESIS_FAILED",
                                        error.message,
                                        null
                                    )
                                }
                            }
                        }
                    }

                    "stop" -> {
                        stickmanTtsBridge?.stop()
                        result.success(true)
                    }

                    else -> result.notImplemented()
                }
            }
        }

        stickmanVideoChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            stickmanVideoChannelName
        ).also { methodChannel ->
            methodChannel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "renderFrames" -> {
                        val arguments = call.arguments as? Map<*, *>

                        if (arguments == null) {
                            result.error(
                                "INVALID_ARGUMENTS",
                                "Stickman render arguments are missing.",
                                null
                            )
                            return@setMethodCallHandler
                        }

                        val framePaths =
                            (arguments["framePaths"] as? List<*>)
                                ?.mapNotNull { it as? String }
                                ?: emptyList()

                        val durationSeconds =
                            (arguments["durationSeconds"] as? Number)
                                ?.toInt() ?: 0

                        val audioPath =
                            arguments["audioPath"]?.toString()
                                ?.takeIf { it.isNotBlank() }

                        val audioSegments =
                            (arguments["audioSegments"] as? List<*>)
                                ?.mapNotNull { item ->
                                    val segment = item as? Map<*, *>
                                        ?: return@mapNotNull null

                                    val path = segment["path"]
                                        ?.toString()
                                        ?.takeIf { it.isNotBlank() }
                                        ?: return@mapNotNull null

                                    val startMilliseconds =
                                        (segment["startMilliseconds"] as? Number)
                                            ?.toLong()
                                            ?: return@mapNotNull null

                                    StickmanAudioSegment(
                                        path = path,
                                        startMilliseconds = startMilliseconds
                                    )
                                } ?: emptyList()

                        if (framePaths.isEmpty()) {
                            result.error(
                                "MISSING_FRAMES",
                                "Ba a aika frame ba.",
                                null
                            )
                            return@setMethodCallHandler
                        }

                        executor.execute {
                            var mixedAudioFile: File? = null
                            val decodedAudioFiles = mutableListOf<File>()

                            try {
                                val finalAudioPath =
                                    if (audioSegments.isNotEmpty()) {
                                        val mixedFile = File(
                                            cacheDir,
                                            "mafix_stickman_mixed_${System.currentTimeMillis()}.wav"
                                        )

                                        mixedAudioFile = mixedFile

                                        val wavSegments = audioSegments.map { segment ->
                                            val source = File(segment.path)
                                            if (source.extension.equals("mp3", ignoreCase = true)) {
                                                val wav = File(
                                                    cacheDir,
                                                    "mafix_stickman_decoded_${System.currentTimeMillis()}_${decodedAudioFiles.size}.wav"
                                                )
                                                StickmanAudioDecoder.decodeToWav(source, wav)
                                                decodedAudioFiles.add(wav)
                                                StickmanAudioSegment(
                                                    path = wav.absolutePath,
                                                    startMilliseconds = segment.startMilliseconds
                                                )
                                            } else {
                                                segment
                                            }
                                        }

                                        StickmanAudioMixer.mixToWav(
                                            segments = wavSegments,
                                            durationSeconds = durationSeconds,
                                            outputFile = mixedFile
                                        )
                                    } else {
                                        audioPath
                                    }

                                val path =
                                    stickmanVideoRenderer?.renderFrames(
                                        framePaths = framePaths,
                                        durationSeconds = durationSeconds,
                                        audioPath = finalAudioPath
                                    ) { progress ->
                                        mainHandler.post {
                                            methodChannel.invokeMethod(
                                                "progress",
                                                progress
                                            )
                                        }
                                    } ?: throw IllegalStateException(
                                        "Stickman video renderer is not ready"
                                    )

                                // Kada a sanar da Flutter nasara sai an
                                // tabbatar da cewa MP4 ya kammala rubutu.
                                val outputFile = File(path)

                                check(
                                    outputFile.isFile &&
                                        outputFile.length() > 1024L
                                ) {
                                    "Export bai kammala ba: MP4 file ba ya nan ko bai cika ba."
                                }

                                mainHandler.post {
                                    result.success(outputFile.absolutePath)
                                }
                            } catch (error: Exception) {
                                mainHandler.post {
                                    result.error(
                                        "STICKMAN_RENDER_FAILED",
                                        error.message
                                            ?: "An samu matsala wajen samar da MP4.",
                                        null
                                    )
                                }
                            } finally {
                                mixedAudioFile?.delete()
                                decodedAudioFiles.forEach { it.delete() }
                            }
                        }
                    }


                    "beginStream" -> {
                        val seconds =
                            (call.argument<Number>("durationSeconds"))?.toInt() ?: 0

                        executor.execute {
                            try {
                                frameStream?.cancel()
                                frameStream = null

                                val stream = StickmanFrameStream(applicationContext, seconds)
                                stream.start()
                                frameStream = stream

                                mainHandler.post {
                                    result.success(StickmanFrameStream.FPS)
                                }
                            } catch (error: Throwable) {
                                mainHandler.post {
                                    result.error(
                                        "STICKMAN_STREAM_FAILED",
                                        error.message ?: "Could not start the video encoder.",
                                        null
                                    )
                                }
                            }
                        }
                    }

                    "pushFrame" -> {
                        val index = call.argument<Number>("index")?.toInt()
                        val rgba = call.argument<ByteArray>("rgba")

                        if (index == null || rgba == null) {
                            result.error(
                                "INVALID_ARGUMENTS",
                                "pushFrame needs index and rgba.",
                                null
                            )
                            return@setMethodCallHandler
                        }

                        executor.execute {
                            try {
                                val stream = frameStream
                                    ?: throw IllegalStateException("Video stream has not started.")
                                stream.push(index, rgba)
                                mainHandler.post { result.success(null) }
                            } catch (error: Throwable) {
                                mainHandler.post {
                                    result.error(
                                        "STICKMAN_STREAM_FAILED",
                                        error.message ?: "Could not encode a frame.",
                                        null
                                    )
                                }
                            }
                        }
                    }

                    "cancelStream" -> {
                        executor.execute {
                            try { frameStream?.cancel() } catch (_: Throwable) {}
                            frameStream = null
                            mainHandler.post { result.success(null) }
                        }
                    }

                    "finishStream" -> {
                        val streamSegments =
                            (call.argument<List<*>>("audioSegments"))
                                ?.mapNotNull { item ->
                                    val segment = item as? Map<*, *>
                                        ?: return@mapNotNull null
                                    val path = segment["path"]?.toString()
                                        ?.takeIf { it.isNotBlank() }
                                        ?: return@mapNotNull null
                                    val start = (segment["startMilliseconds"] as? Number)
                                        ?.toLong()
                                        ?: return@mapNotNull null
                                    StickmanAudioSegment(path = path, startMilliseconds = start)
                                } ?: emptyList()

                        executor.execute {
                            var mixedFile: File? = null
                            val decodedFiles = mutableListOf<File>()

                            try {
                                val stream = frameStream
                                    ?: throw IllegalStateException("Video stream has not started.")
                                val seconds = stream.totalFrames / StickmanFrameStream.FPS

                                val silentVideo = stream.finish()
                                frameStream = null

                                val audioForVideo: String? =
                                    if (streamSegments.isNotEmpty()) {
                                        val mixed = File(
                                            cacheDir,
                                            "mafix_stickman_mixed_${System.currentTimeMillis()}.wav"
                                        )
                                        mixedFile = mixed

                                        val wavSegments = streamSegments.map { segment ->
                                            val source = File(segment.path)
                                            if (source.extension.equals("mp3", ignoreCase = true)) {
                                                val wav = File(
                                                    cacheDir,
                                                    "mafix_stickman_decoded_${System.currentTimeMillis()}_${decodedFiles.size}.wav"
                                                )
                                                StickmanAudioDecoder.decodeToWav(source, wav)
                                                decodedFiles.add(wav)
                                                StickmanAudioSegment(
                                                    path = wav.absolutePath,
                                                    startMilliseconds = segment.startMilliseconds
                                                )
                                            } else {
                                                segment
                                            }
                                        }

                                        StickmanAudioMixer.mixToWav(
                                            segments = wavSegments,
                                            durationSeconds = seconds,
                                            outputFile = mixed
                                        )
                                    } else {
                                        null
                                    }

                                val path = stickmanVideoRenderer?.attachAudio(
                                    silentVideo,
                                    audioForVideo
                                ) { progress ->
                                    mainHandler.post {
                                        methodChannel.invokeMethod("progress", progress)
                                    }
                                } ?: throw IllegalStateException(
                                    "Stickman video renderer is not ready"
                                )

                                val outputFile = File(path)
                                check(outputFile.isFile && outputFile.length() > 1024L) {
                                    "Export bai kammala ba: MP4 file ba ya nan ko bai cika ba."
                                }

                                mainHandler.post { result.success(outputFile.absolutePath) }
                            } catch (error: Throwable) {
                                try { frameStream?.cancel() } catch (_: Throwable) {}
                                frameStream = null
                                mainHandler.post {
                                    result.error(
                                        "STICKMAN_RENDER_FAILED",
                                        error.message ?: "An samu matsala wajen samar da MP4.",
                                        null
                                    )
                                }
                            } finally {
                                mixedFile?.delete()
                                decodedFiles.forEach { it.delete() }
                            }
                        }
                    }

                    else -> result.notImplemented()
                }
            }
        }
    }

    private fun getPlayableUri(path: String): Uri {
        if (path.startsWith("content://")) {
            return Uri.parse(path)
        }

        val source = File(path)

        require(source.exists() && source.length() > 0) {
            "Video file does not exist or is empty"
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val values = ContentValues().apply {
                put(
                    MediaStore.MediaColumns.DISPLAY_NAME,
                    "MAFIX_${System.currentTimeMillis()}.mp4"
                )
                put(
                    MediaStore.MediaColumns.MIME_TYPE,
                    "video/mp4"
                )
                put(
                    MediaStore.MediaColumns.RELATIVE_PATH,
                    Environment.DIRECTORY_MOVIES + "/MAFIX"
                )
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }

            val uri = contentResolver.insert(
                MediaStore.Video.Media.EXTERNAL_CONTENT_URI,
                values
            ) ?: throw IllegalStateException(
                "Could not prepare video for playback"
            )

            try {
                contentResolver.openOutputStream(uri).use { output ->
                    requireNotNull(output) {
                        "Could not open video output"
                    }

                    FileInputStream(source).use { input ->
                        input.copyTo(output)
                    }
                }

                val completedValues = ContentValues().apply {
                    put(MediaStore.MediaColumns.IS_PENDING, 0)
                }

                contentResolver.update(
                    uri,
                    completedValues,
                    null,
                    null
                )

                return uri
            } catch (error: Exception) {
                contentResolver.delete(uri, null, null)
                throw error
            }
        }

        MediaScannerConnection.scanFile(
            this,
            arrayOf(source.absolutePath),
            arrayOf("video/mp4"),
            null
        )

        throw IllegalStateException(
            "Opening cached videos on this Android version requires a FileProvider configuration."
        )
    }

    override fun onDestroy() {
        executor.shutdownNow()

        channel?.setMethodCallHandler(null)
        stickmanTtsChannel?.setMethodCallHandler(null)
        stickmanVideoChannel?.setMethodCallHandler(null)

        stickmanTtsBridge?.release()
        stickmanTtsBridge = null

        channel = null
        stickmanTtsChannel = null
        stickmanVideoChannel = null

        stickmanVideoRenderer = null

        super.onDestroy()
    }
}
