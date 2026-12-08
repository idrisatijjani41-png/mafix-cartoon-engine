
package com.mafix.mafix_ai

import android.net.Uri
import android.content.Intent
import android.media.MediaScannerConnection
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {

    private val channelName = "mafix/cartoon_renderer"
    private val executor = Executors.newSingleThreadExecutor()
    private var renderer: CartoonRenderer? = null
    private var channel: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        renderer = CartoonRenderer(applicationContext)

        channel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            channelName
        ).also { methodChannel ->

            methodChannel.setMethodCallHandler { call, result ->

                when (call.method) {

                    "render" -> {
                        val arguments = call.arguments as? Map<String, Any?>
                        if (arguments == null) {
                            result.error(
                                "INVALID_ARGUMENTS",
                                "Render arguments are missing.",
                                null
                            )
                            return@setMethodCallHandler
                        }

                        executor.execute {
                            try {
                                val path = renderer?.render(arguments) { progress ->
                                    Handler(Looper.getMainLooper()).post {
                                        methodChannel.invokeMethod(
                                            "progress",
                                            progress
                                        )
                                    }
                                } ?: throw IllegalStateException(
                                    "Renderer is not ready"
                                )

                                Handler(Looper.getMainLooper()).post {
                                    result.success(path)
                                }
                            } catch (error: Exception) {
                                Handler(Looper.getMainLooper()).post {
                                    result.error(
                                        "RENDER_FAILED",
                                        error.message ?: "Video rendering failed",
                                        null
                                    )
                                }
                            }
                        }
                    }

                    "saveToDownloads" -> {
                        val arguments = call.arguments as? Map<*, *>
                        val path = arguments?.get("path")?.toString()

                        if (path.isNullOrBlank()) {
                            result.error(
                                "MISSING_PATH",
                                "Video path is missing.",
                                null
                            )
                            return@setMethodCallHandler
                        }

                        executor.execute {
                            try {
                                val savedPath = renderer?.saveToDownloads(path)
                                    ?: throw IllegalStateException(
                                        "Renderer is not ready"
                                    )

                                Handler(Looper.getMainLooper()).post {
                                    result.success(savedPath)
                                }
                            } catch (error: Exception) {
                                Handler(Looper.getMainLooper()).post {
                                    result.error(
                                        "SAVE_FAILED",
                                        error.message ?: "Could not save video",
                                        null
                                    )
                                }
                            }
                        }
                    }

                    "openInPlayer" -> {
                        val arguments = call.arguments as? Map<*, *>
                        val path = arguments?.get("path")?.toString()

                        if (path.isNullOrBlank()) {
                            result.error(
                                "MISSING_PATH",
                                "Video path is missing.",
                                null
                            )
                            return@setMethodCallHandler
                        }

                        try {
                            val uri = if (path.startsWith("content://")) {
                                Uri.parse(path)
                            } else {
                                Uri.fromFile(File(path))
                            }

                            val intent = Intent(
                                Intent.ACTION_VIEW
                            ).apply {
                                setDataAndType(uri, "video/mp4")
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            }

                            startActivity(intent)
                            result.success(true)
                        } catch (error: Exception) {
                            result.error(
                                "PLAYER_FAILED",
                                error.message ?: "Could not open video player",
                                null
                            )
                        }
                    }

                    "cancel" -> {
                        renderer?.cancel()
                        result.success(true)
                    }

                    else -> result.notImplemented()
                }
            }
        }
    }

    override fun onDestroy() {
        renderer?.cancel()
        executor.shutdownNow()
        channel?.setMethodCallHandler(null)
        channel = null
        renderer = null
        super.onDestroy()
    }
}
