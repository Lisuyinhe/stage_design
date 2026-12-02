package com.stagedesign.stage_design

import android.content.ContentValues
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    private val shareChannel = "stage_design/share"
    private val backupChannel = "stage_design/backup"
    private val backupFileName = "stage_design_backup.zip"
    private val backupRelativePath = "${Environment.DIRECTORY_DOWNLOADS}/StageDesign/"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, shareChannel)
            .setMethodCallHandler { call, result ->
                if (call.method != "shareFiles") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val paths = call.argument<List<String>>("paths")
                if (paths.isNullOrEmpty()) {
                    result.error("INVALID_ARGUMENT", "没有可分享的文件", null)
                    return@setMethodCallHandler
                }
                try {
                    shareFiles(paths)
                    result.success(true)
                } catch (error: Exception) {
                    result.error("SHARE_FAILED", error.message, null)
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, backupChannel)
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "saveBackup" -> {
                            val bytes = call.argument<ByteArray>("bytes")
                            if (bytes == null || bytes.isEmpty()) {
                                result.error("INVALID_ARGUMENT", "备份内容为空", null)
                                return@setMethodCallHandler
                            }
                            saveBackup(bytes)
                            result.success(true)
                        }
                        "loadBackup" -> result.success(loadBackup())
                        else -> result.notImplemented()
                    }
                } catch (error: Exception) {
                    result.error("BACKUP_FAILED", error.message, null)
                }
            }
    }

    private fun backupCollection(): Uri {
        return MediaStore.Downloads.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
    }

    private fun findBackupUris(): List<Uri> {
        val projection = arrayOf(MediaStore.MediaColumns._ID)
        val selection = "${MediaStore.MediaColumns.DISPLAY_NAME} LIKE ?"
        val args = arrayOf("stage_design_backup%")
        val ids = ArrayList<Long>()
        contentResolver.query(
            backupCollection(),
            projection,
            selection,
            args,
            "${MediaStore.MediaColumns.DATE_MODIFIED} DESC",
        )?.use { cursor ->
            while (cursor.moveToNext()) {
                ids.add(cursor.getLong(0))
            }
        }
        return ids.map { Uri.withAppendedPath(backupCollection(), it.toString()) }
    }

    private fun findBackupUri(): Uri? = findBackupUris().firstOrNull()

    private fun deleteOlderBackups(keep: Uri) {
        findBackupUris().filter { it != keep }.forEach {
            try {
                contentResolver.delete(it, null, null)
            } catch (_: Exception) {
                // 旧备份清理失败不影响本次备份。
            }
        }
    }

    private fun saveBackup(bytes: ByteArray) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            throw IllegalStateException("当前 Android 版本不支持公共目录备份")
        }
        val existing = findBackupUri()
        val uri = existing ?: run {
            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, backupFileName)
                put(MediaStore.MediaColumns.MIME_TYPE, "application/zip")
                put(MediaStore.MediaColumns.RELATIVE_PATH, backupRelativePath)
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }
            contentResolver.insert(backupCollection(), values)
                ?: throw IllegalStateException("无法创建备份文件")
        }
        contentResolver.openOutputStream(uri, "wt")?.use { stream ->
            stream.write(bytes)
            stream.flush()
        } ?: throw IllegalStateException("无法写入备份文件")
        if (existing == null) {
            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.IS_PENDING, 0)
            }
            contentResolver.update(uri, values, null, null)
        }
        deleteOlderBackups(uri)
    }

    private fun loadBackup(): ByteArray? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            return null
        }
        val uri = findBackupUri() ?: return null
        return contentResolver.openInputStream(uri)?.use { it.readBytes() }
    }

    private fun shareFiles(paths: List<String>) {
        val uris = ArrayList(paths.map { path ->
            FileProvider.getUriForFile(
                this,
                "$packageName.fileprovider",
                File(path),
            )
        })
        val multiple = uris.size > 1
        val intent = Intent(
            if (multiple) Intent.ACTION_SEND_MULTIPLE else Intent.ACTION_SEND,
        ).apply {
            type = mimeTypeFor(paths)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            clipData = android.content.ClipData.newRawUri("export", uris.first()).apply {
                for (uri in uris.drop(1)) {
                    addItem(android.content.ClipData.Item(uri))
                }
            }
            if (multiple) {
                putParcelableArrayListExtra(Intent.EXTRA_STREAM, uris)
            } else {
                putExtra(Intent.EXTRA_STREAM, uris.first())
            }
        }
        startActivity(Intent.createChooser(intent, "分享导出文件"))
    }

    private fun mimeTypeFor(paths: List<String>): String {
        return when {
            paths.all { it.endsWith(".xlsx", ignoreCase = true) } ->
                "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
            paths.all { it.endsWith(".zip", ignoreCase = true) } -> "application/zip"
            else -> "*/*"
        }
    }
}

