package com.mafix.mafix_ai

import android.content.ContentValues
import android.content.Intent
import android.media.MediaExtractor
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
    private val stickmanVideoChannelName = "mafix/stickman_video"

    private val executor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

    private var stickmanVideoRenderer: StickmanVideoRenderer? = null
    private var frameStream: StickmanFrameStream? = null

    private var channel: MethodChannel? = null
    private var stickmanVideoChannel: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        stickmanVideoRenderer = StickmanVideoRenderer(applicationContext)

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

                        if (framePaths.isEmpty()) {
                            result.error(
                                "MISSING_FRAMES",
                                "Ba a aika frame ba.",
                                null
                            )
                            return@setMethodCallHandler
                        }

                        executor.execute {
                            try {
                                val path =
                                    stickmanVideoRenderer?.renderFrames(
                                        framePaths = framePaths,
                                        durationSeconds = durationSeconds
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
                            }
                        }
                    }

                    "beginStream" -> {
                        val seconds =
                            call.argument<Number>("durationSeconds")?.toInt()
                                ?: 0

                        executor.execute {
                            try {
                                frameStream?.cancel()
                                frameStream = null

                                val stream = StickmanFrameStream(
                                    applicationContext,
                                    seconds
                                )

                                stream.start()
                                frameStream = stream

                                mainHandler.post {
                                    result.success(
                                        StickmanFrameStream.FPS
                                    )
                                }
                            } catch (error: Throwable) {
                                mainHandler.post {
                                    result.error(
                                        "STICKMAN_STREAM_FAILED",
                                        error.message
                                            ?: "Could not start the video encoder.",
                                        null
                                    )
                                }
                            }
                        }
                    }

                    "pushFrame" -> {
                        val index =
                            call.argument<Number>("index")?.toInt()

                        val rgba =
                            call.argument<ByteArray>("rgba")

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
                                    ?: throw IllegalStateException(
                                        "Video stream has not started."
                                    )

                                stream.push(index, rgba)

                                mainHandler.post {
                                    result.success(null)
                                }
                            } catch (error: Throwable) {
                                mainHandler.post {
                                    result.error(
                                        "STICKMAN_STREAM_FAILED",
                                        error.message
                                            ?: "Could not encode a frame.",
                                        null
                                    )
                                }
                            }
                        }
                    }

                    "cancelStream" -> {
                        executor.execute {
                            try {
                                frameStream?.cancel()
                            } catch (_: Throwable) {
                            }

                            frameStream = null

                            mainHandler.post {
                                result.success(null)
                            }
                        }
                    }

                    "finishStream" -> {
                        executor.execute {
                            var completedFile: File? = null

                            try {
                                val stream = frameStream
                                    ?: throw IllegalStateException(
                                        "Video stream has not started."
                                    )

                                val expectedSeconds =
                                    stream.totalFrames.toDouble() /
                                        StickmanFrameStream.FPS

                                // Silent MP4 only. No TTS or audio mixing.
                                val outputFile = stream.finish()
                                completedFile = outputFile
                                frameStream = null

                                validateSilentStickmanMp4(
                                    outputFile,
                                    expectedSeconds
                                )

                                mainHandler.post {
                                    result.success(
                                        outputFile.absolutePath
                                    )
                                }
                            } catch (error: Throwable) {
                                try {
                                    frameStream?.cancel()
                                } catch (_: Throwable) {
                                }

                                frameStream = null

                                try {
                                    completedFile?.delete()
                                } catch (_: Throwable) {
                                }

                                mainHandler.post {
                                    result.error(
                                        "STICKMAN_RENDER_FAILED",
                                        error.message
                                            ?: "An samu matsala wajen samar da MP4.",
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
    }

    private fun validateSilentStickmanMp4(
        file: File,
        expectedSeconds: Double
    ) {
        check(file.isFile && file.length() > 1024L) {
            "Export bai kammala ba: MP4 file ba ya nan ko bai cika ba."
        }

        val extractor = MediaExtractor()

        try {
            extractor.setDataSource(file.absolutePath)

            var videoTrackFound = false
            var audioTrackFound = false
            var actualDurationUs = 0L

            for (index in 0 until extractor.trackCount) {
                val format = extractor.getTrackFormat(index)

                val mime = format.getString(
                    android.media.MediaFormat.KEY_MIME
                ) ?: continue

                if (mime.startsWith("audio/")) {
                    audioTrackFound = true
                }

                if (mime == "video/avc") {
                    videoTrackFound = true

                    val width = format.getInteger(
                        android.media.MediaFormat.KEY_WIDTH
                    )

                    val height = format.getInteger(
                        android.media.MediaFormat.KEY_HEIGHT
                    )

                    check(
                        width == StickmanFrameStream.WIDTH &&
                            height == StickmanFrameStream.HEIGHT
                    ) {
                        "MP4 dimensions ba su dace ba: ${width}x${height}."
                    }

                    if (
                        format.containsKey(
                            android.media.MediaFormat.KEY_DURATION
                        )
                    ) {
                        actualDurationUs = format.getLong(
                            android.media.MediaFormat.KEY_DURATION
                        )
                    }
                }
            }

            check(videoTrackFound) {
                "MP4 bai ƙunshi H.264 video track ba."
            }

            check(!audioTrackFound) {
                "MAFIX silent export bai kamata ya ƙunshi audio ba."
            }

            val expectedUs =
                (expectedSeconds * 1_000_000.0).toLong()

            val toleranceUs =
                (2_000_000L / StickmanFrameStream.FPS) + 50_000L

            check(
                actualDurationUs > 0L &&
                    kotlin.math.abs(
                        actualDurationUs - expectedUs
                    ) <= toleranceUs
            ) {
                "MP4 duration bai dace ba: expected=${expectedUs}us actual=${actualDurationUs}us."
            }
        } finally {
            extractor.release()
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
        stickmanVideoChannel?.setMethodCallHandler(null)

        channel = null
        stickmanVideoChannel = null

        stickmanVideoRenderer = null

        super.onDestroy()
    }
}
