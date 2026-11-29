package com.example.bottleflip

import android.app.Activity
import android.content.ClipboardManager
import android.content.Intent
import android.provider.OpenableColumns
import android.system.ErrnoException
import android.system.Os
import android.system.OsConstants
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.io.InputStream
import kotlin.concurrent.thread

class MainActivity : FlutterActivity() {
    private companion object {
        val storageLock = Any()
        const val backupPickerRequest = 7214
    }

    private val backupDirectory get() = File(cacheDir, "bottleflip-exports")
    private val backupLock = Any()
    @Volatile private var backupInput: InputStream? = null
    private var backupResult: MethodChannel.Result? = null
    private var backupExport: File? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        registerBackupChannel(flutterEngine)
        val snapshot = File(noBackupFilesDir, "bottleflip.json")
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        val channel = MethodChannel(
            messenger,
            "bottleflip/local",
            io.flutter.plugin.common.StandardMethodCodec.INSTANCE,
            messenger.makeBackgroundTaskQueue(),
        )
        channel.setMethodCallHandler { call, result ->
            try {
                synchronized(storageLock) {
                    when (call.method) {
                        "load" -> result.success(readSnapshot(snapshot))
                        "save" -> {
                            val expected = when (val value = call.argument<Any>("expected")) {
                                null -> null
                                is String -> value.toByteArray(Charsets.UTF_8)
                                is ByteArray -> value
                                else -> error("Invalid storage revision")
                            }
                            if (!readSnapshot(snapshot).contentEquals(expected)) {
                                result.success(false)
                                return@setMethodCallHandler
                            }
                            val bytes = requireNotNull(call.argument<String>("snapshot")).toByteArray(Charsets.UTF_8)
                            replaceSnapshot(snapshot, bytes)
                            result.success(true)
                        }
                        "pickBackup" -> copyFromClipboard(call.arguments<Int>(), result)
                        else -> result.notImplemented()
                    }
                }
            } catch (_: Exception) {
                result.error("storage", "Local storage operation failed", null)
            }
        }
    }

    private fun registerBackupChannel(engine: FlutterEngine) {
        val messenger = engine.dartExecutor.binaryMessenger
        val channel = MethodChannel(
            messenger, "bottleflip/backup", io.flutter.plugin.common.StandardMethodCodec.INSTANCE,
            messenger.makeBackgroundTaskQueue(),
        )
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "directory" -> result.success(backupDirectory.path)
                "open", "export" -> runOnUiThread {
                    showBackupPicker(call.arguments as? String, result, call.method == "export")
                }
                "read", "close" -> {
                    try {
                        synchronized(backupLock) {
                            if (call.method == "read") {
                                val input = checkNotNull(backupInput)
                                val buffer = ByteArray(64 * 1024)
                                val length = input.read(buffer)
                                result.success(if (length < 0) null else buffer.copyOf(length))
                            } else {
                                val input = backupInput
                                backupInput = null
                                input?.close()
                                result.success(null)
                            }
                        }
                    } catch (_: Exception) {
                        backupError(result)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun showBackupPicker(path: String?, result: MethodChannel.Result, exporting: Boolean) {
        if (backupResult != null || backupInput != null) {
            backupError(result)
            return
        }
        try {
            val intent = Intent(if (exporting) Intent.ACTION_CREATE_DOCUMENT else Intent.ACTION_OPEN_DOCUMENT)
                .addCategory(Intent.CATEGORY_OPENABLE)
            if (exporting) {
                val file = File(requireNotNull(path)).canonicalFile
                require(file.parentFile?.parentFile == backupDirectory.canonicalFile &&
                    file.parentFile?.name?.startsWith("bottleflip-export-") == true && file.isFile)
                backupExport = file
                intent.type = "application/json"
                intent.putExtra(Intent.EXTRA_TITLE, file.name)
            } else {
                intent.type = "*/*"
                intent.putExtra(
                    Intent.EXTRA_MIME_TYPES,
                    arrayOf("application/json", "text/plain", "application/octet-stream"),
                )
            }
            backupResult = result
            startActivityForResult(intent, backupPickerRequest)
        } catch (_: Exception) {
            finishBackup(result) { backupError(result) }
        }
    }

    @Deprecated("Receives results from Android's document picker")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != backupPickerRequest) return
        val result = backupResult ?: return
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            finishBackup(result) { result.success(null) }
            return
        }

        val export = backupExport
        thread(name = "BottleFlipBackup") {
            try {
                if (export == null) {
                    val size = runCatching {
                        contentResolver.query(uri, arrayOf(OpenableColumns.SIZE), null, null, null)?.use {
                            if (it.moveToFirst() && !it.isNull(0)) it.getLong(0).takeIf { size -> size >= 0 }
                            else null
                        }
                    }.getOrNull()
                    synchronized(backupLock) {
                        backupInput = checkNotNull(contentResolver.openInputStream(uri))
                    }
                    runOnUiThread { finishBackup(result) { result.success(mapOf("length" to size)) } }
                } else {
                    checkNotNull(contentResolver.openOutputStream(uri, "wt")).use { output ->
                        export.inputStream().use { input -> input.copyTo(output, 64 * 1024) }
                    }
                    runOnUiThread { finishBackup(result) { result.success(true) } }
                }
            } catch (_: Exception) {
                runOnUiThread { finishBackup(result) { backupError(result) } }
            }
        }
    }

    private fun finishBackup(result: MethodChannel.Result, complete: () -> Unit) {
        if (backupResult != null && backupResult !== result) return
        backupResult = null
        backupExport = null
        complete()
    }

    private fun backupError(result: MethodChannel.Result) {
        result.error("backup_file", "Could not access the selected backup file", null)
    }

    private fun exists(file: File): Boolean = try {
        Os.stat(file.path)
        true
    } catch (error: ErrnoException) {
        if (error.errno != OsConstants.ENOENT) throw error
        false
    }

    private fun readSnapshot(file: File): ByteArray? {
        // Complete the recovery path used by older Android AtomicFile versions.
        val legacyBackup = File(file.path + ".bak")
        if (exists(legacyBackup)) Os.rename(legacyBackup.path, file.path)
        return if (exists(file)) file.readBytes() else null
    }

    private fun replaceSnapshot(file: File, bytes: ByteArray) {
        val temporary = File.createTempFile("bottleflip-", ".tmp", file.parentFile)
        try {
            FileOutputStream(temporary).use { stream ->
                stream.write(bytes)
                stream.fd.sync()
            }
            Os.rename(temporary.path, file.path)
        } finally {
            temporary.delete()
        }
    }

    private fun copyFromClipboard(limit: Int?, result: MethodChannel.Result) {
        val clipboard = getSystemService(ClipboardManager::class.java)
        val clip = clipboard.primaryClip
        val text = if (clip != null && clip.itemCount > 0) clip.getItemAt(0).text else null
        val maxBytes = requireNotNull(limit)
        if (text != null &&
            (text.length > maxBytes || text.toString().toByteArray(Charsets.UTF_8).size > maxBytes)
        ) {
            result.error("backup_limit", "Backup is too large", null)
        } else {
            result.success(text?.toString())
        }
    }
}
