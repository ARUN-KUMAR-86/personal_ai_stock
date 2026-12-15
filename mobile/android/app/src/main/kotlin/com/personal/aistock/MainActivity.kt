package com.personal.aistock

import android.content.ContentUris
import android.content.ContentValues
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.provider.MediaStore
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "com.personal.aistock/folder_storage"
        private val SUBFOLDERS = listOf("past", "present", "future", "app_files")
    }

    private val ioExecutor = Executors.newSingleThreadExecutor()

    private val rootFolderName: String
        get() = if (applicationContext.packageName.endsWith(".dev")) {
            "ZedAIStockDev"
        } else {
            "ZedAIStock"
        }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Automatically create Past / Present / Future / App Files folders on install / launch
        ioExecutor.execute {
            try {
                ensureFoldersCreated()
            } catch (_: Exception) {
                // Non-fatal fallback; Dart side also retries via channel
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "initFolders" -> {
                        ioExecutor.execute {
                            try {
                                val info = ensureFoldersCreated()
                                runOnUiThread { result.success(info) }
                            } catch (e: Exception) {
                                runOnUiThread { result.error("INIT_ERROR", e.message, null) }
                            }
                        }
                    }

                    "writeFile" -> {
                        val subfolder = call.argument<String>("subfolder") ?: "app_files"
                        val fileName = call.argument<String>("fileName") ?: ""
                        val content = call.argument<String>("content") ?: ""
                        val mimeType = call.argument<String>("mimeType") ?: "application/json"

                        if (fileName.isBlank()) {
                            result.error("ARG_ERROR", "fileName is required", null)
                            return@setMethodCallHandler
                        }

                        ioExecutor.execute {
                            try {
                                val res = writeToFolders(subfolder, fileName, content, mimeType)
                                runOnUiThread { result.success(res) }
                            } catch (e: Exception) {
                                runOnUiThread { result.error("WRITE_ERROR", e.message, null) }
                            }
                        }
                    }

                    "readFile" -> {
                        val subfolder = call.argument<String>("subfolder") ?: "app_files"
                        val fileName = call.argument<String>("fileName") ?: ""
                        ioExecutor.execute {
                            try {
                                val content = readFromAppFolder(subfolder, fileName)
                                runOnUiThread { result.success(content) }
                            } catch (e: Exception) {
                                runOnUiThread { result.error("READ_ERROR", e.message, null) }
                            }
                        }
                    }

                    "getFolderStats" -> {
                        ioExecutor.execute {
                            try {
                                val stats = collectFolderStats()
                                runOnUiThread { result.success(stats) }
                            } catch (e: Exception) {
                                runOnUiThread { result.error("STATS_ERROR", e.message, null) }
                            }
                        }
                    }

                    else -> result.notImplemented()
                }
            }
    }

    private fun getAppRootDir(): File {
        val base = applicationContext.getExternalFilesDir(null) ?: applicationContext.filesDir
        val root = File(base, rootFolderName)
        if (!root.exists()) {
            root.mkdirs()
        }
        return root
    }

    private fun ensureFoldersCreated(): Map<String, Any> {
        val appRoot = getAppRootDir()
        for (sub in SUBFOLDERS) {
            val dir = File(appRoot, sub)
            if (!dir.exists()) {
                dir.mkdirs()
            }
        }

        val readmeText = buildString {
            appendLine("$rootFolderName - Personal AI Stock Storage Vault")
            appendLine("Package: ${applicationContext.packageName}")
            appendLine("Folders:")
            appendLine("  - past/: Closed trades, alert history, past analyzed stocks")
            appendLine("  - present/: Live portfolio, monitored stocks, active signals & alerts")
            appendLine("  - future/: Watchlist, Gemini AI predictions, trading plans")
            appendLine("  - app_files/: App configuration, sync logs, full backup manifest")
        }

        // Write README marker into app_files so Android MediaStore materializes the public Documents folder cleanly
        val markerAppFile = File(File(appRoot, "app_files"), "README.txt")
        if (!markerAppFile.exists()) {
            markerAppFile.writeText(readmeText)
        }

        var publicOk = true
        for (sub in SUBFOLDERS) {
            val placeholderName = if (sub == "app_files") "README.txt" else "folder_ready.txt"
            val placeholderContent = if (sub == "app_files") {
                readmeText
            } else {
                "$rootFolderName/$sub initialized\n"
            }
            val ok = writePublicDocumentIfMissing(sub, placeholderName, placeholderContent, "text/plain")
            if (!ok) publicOk = false
        }

        val publicPath = "${Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOCUMENTS).absolutePath}/$rootFolderName"
        return mapOf(
            "rootFolderName" to rootFolderName,
            "appFolderPath" to appRoot.absolutePath,
            "publicFolderPath" to publicPath,
            "publicFolderAccessible" to publicOk
        )
    }

    private fun writeToFolders(
        subfolder: String,
        fileName: String,
        content: String,
        mimeType: String
    ): Map<String, Any> {
        val safeSub = if (SUBFOLDERS.contains(subfolder)) subfolder else "app_files"
        val appDir = File(getAppRootDir(), safeSub)
        if (!appDir.exists()) appDir.mkdirs()

        val appFile = File(appDir, fileName)
        appFile.writeText(content)

        val publicMirrored = writeOrUpdatePublicDocument(safeSub, fileName, content, mimeType)

        return mapOf(
            "ok" to true,
            "appPath" to appFile.absolutePath,
            "publicMirrored" to publicMirrored
        )
    }

    private fun readFromAppFolder(subfolder: String, fileName: String): String? {
        val safeSub = if (SUBFOLDERS.contains(subfolder)) subfolder else "app_files"
        val appFile = File(File(getAppRootDir(), safeSub), fileName)
        if (appFile.exists()) {
            return appFile.readText()
        }
        return null
    }

    private fun writePublicDocumentIfMissing(
        subfolder: String,
        fileName: String,
        content: String,
        mimeType: String
    ): Boolean {
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val existing = findMediaStoreFileUri(subfolder, fileName)
                if (existing != null) return true
                writeOrUpdatePublicDocument(subfolder, fileName, content, mimeType)
            } else {
                val docsDir = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOCUMENTS)
                val targetDir = File(File(docsDir, rootFolderName), subfolder)
                if (!targetDir.exists()) targetDir.mkdirs()
                val target = File(targetDir, fileName)
                if (!target.exists()) target.writeText(content)
                true
            }
        } catch (_: Exception) {
            false
        }
    }

    private fun findMediaStoreFileUri(subfolder: String, fileName: String): Uri? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return null
        val collection = MediaStore.Files.getContentUri("external")
        val relPathWithSlash = "${Environment.DIRECTORY_DOCUMENTS}/$rootFolderName/$subfolder/"
        val relPathNoSlash = "${Environment.DIRECTORY_DOCUMENTS}/$rootFolderName/$subfolder"

        val projection = arrayOf(MediaStore.MediaColumns._ID)
        val selection = "${MediaStore.MediaColumns.DISPLAY_NAME} = ? AND (${MediaStore.MediaColumns.RELATIVE_PATH} = ? OR ${MediaStore.MediaColumns.RELATIVE_PATH} = ?)"
        val args = arrayOf(fileName, relPathWithSlash, relPathNoSlash)

        contentResolver.query(collection, projection, selection, args, null)?.use { cursor ->
            if (cursor.moveToFirst()) {
                val id = cursor.getLong(cursor.getColumnIndexOrThrow(MediaStore.MediaColumns._ID))
                return ContentUris.withAppendedId(collection, id)
            }
        }
        return null
    }

    private fun writeOrUpdatePublicDocument(
        subfolder: String,
        fileName: String,
        content: String,
        mimeType: String
    ): Boolean {
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val collection = MediaStore.Files.getContentUri("external")
                val relPath = "${Environment.DIRECTORY_DOCUMENTS}/$rootFolderName/$subfolder"
                var targetUri = findMediaStoreFileUri(subfolder, fileName)

                if (targetUri != null) {
                    try {
                        contentResolver.openOutputStream(targetUri, "wt")?.use { out ->
                            out.write(content.toByteArray(Charsets.UTF_8))
                            out.flush()
                        }
                        return true
                    } catch (_: Exception) {
                        // File might have been deleted externally by user; delete stale row and recreate
                        try {
                            contentResolver.delete(targetUri, null, null)
                        } catch (_: Exception) {}
                        targetUri = null
                    }
                }

                val values = ContentValues().apply {
                    put(MediaStore.MediaColumns.DISPLAY_NAME, fileName)
                    put(MediaStore.MediaColumns.MIME_TYPE, mimeType)
                    put(MediaStore.MediaColumns.RELATIVE_PATH, relPath)
                    put(MediaStore.MediaColumns.IS_PENDING, 1)
                }

                val newUri = contentResolver.insert(collection, values) ?: return false
                contentResolver.openOutputStream(newUri, "w")?.use { out ->
                    out.write(content.toByteArray(Charsets.UTF_8))
                    out.flush()
                }
                val done = ContentValues().apply {
                    put(MediaStore.MediaColumns.IS_PENDING, 0)
                }
                contentResolver.update(newUri, done, null, null)
                true
            } else {
                val docsDir = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOCUMENTS)
                val targetDir = File(File(docsDir, rootFolderName), subfolder)
                if (!targetDir.exists()) targetDir.mkdirs()
                File(targetDir, fileName).writeText(content)
                true
            }
        } catch (_: Exception) {
            false
        }
    }

    private fun collectFolderStats(): Map<String, Any> {
        val appRoot = getAppRootDir()
        var totalFiles = 0
        var totalBytes = 0L
        val subfolderCounts = mutableMapOf<String, Int>()
        val subfolderFiles = mutableMapOf<String, List<String>>()

        for (sub in SUBFOLDERS) {
            val dir = File(appRoot, sub)
            val files = dir.listFiles()?.filter { it.isFile } ?: emptyList()
            subfolderCounts[sub] = files.size
            subfolderFiles[sub] = files.map { it.name }.sorted()
            totalFiles += files.size
            totalBytes += files.sumOf { it.length() }
        }

        val publicPath = "${Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOCUMENTS).absolutePath}/$rootFolderName"
        return mapOf(
            "rootFolderName" to rootFolderName,
            "appFolderPath" to appRoot.absolutePath,
            "publicFolderPath" to publicPath,
            "totalFiles" to totalFiles,
            "totalBytes" to totalBytes,
            "subfolderCounts" to subfolderCounts,
            "subfolderFiles" to subfolderFiles
        )
    }

    override fun onDestroy() {
        ioExecutor.shutdown()
        super.onDestroy()
    }
}
