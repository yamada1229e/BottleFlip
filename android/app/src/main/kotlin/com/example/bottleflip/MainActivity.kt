package com.example.bottleflip

import android.util.AtomicFile
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileNotFoundException

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val snapshot = AtomicFile(File(noBackupFilesDir, "bottleflip.json"))
        fun readSnapshot(): String? = try {
            snapshot.readFully().toString(Charsets.UTF_8)
        } catch (_: FileNotFoundException) {
            null
        }
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        val channel = MethodChannel(
            messenger,
            "bottleflip/local",
            io.flutter.plugin.common.StandardMethodCodec.INSTANCE,
            messenger.makeBackgroundTaskQueue(),
        )
        channel.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "load" -> result.success(readSnapshot())
                    "save" -> {
                        if (readSnapshot() != call.argument<String>("expected")) {
                            result.success(false)
                            return@setMethodCallHandler
                        }
                        val bytes = requireNotNull(call.argument<String>("snapshot")).toByteArray(Charsets.UTF_8)
                        val stream = snapshot.startWrite()
                        try {
                            stream.write(bytes)
                            snapshot.finishWrite(stream)
                        } catch (error: Exception) {
                            snapshot.failWrite(stream)
                            throw error
                        }
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            } catch (error: Exception) {
                result.error("storage", error.localizedMessage, null)
            }
        }
    }
}
