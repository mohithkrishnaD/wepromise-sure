package am.sure.mobile

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.provider.OpenableColumns
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject

class MainActivity : FlutterFragmentActivity() {
    companion object {
        private const val CHANNEL_NAME = "sure_local/auto_capture"
        private const val PREFS_NAME = "sure_auto_capture_prefs"
        private const val KEY_QUEUE = "captured_queue"
        private const val MAX_ITEMS = 200
        private const val DEDUPE_WINDOW_MS = 60_000L
        private const val PICK_DOCUMENT_REQUEST = 4091
        private const val MAX_PICKED_BYTES = 25 * 1024 * 1024
    }

    private var pendingPickResult: MethodChannel.Result? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        handleIncomingShareIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleIncomingShareIntent(intent)
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != PICK_DOCUMENT_REQUEST) return

        val callback = pendingPickResult
        pendingPickResult = null
        if (callback == null) return

        if (resultCode != Activity.RESULT_OK || data?.data == null) {
            callback.success(null)
            return
        }

        val uri = data.data!!
        try {
            val filename = resolveFileName(uri)
            val mimeType = contentResolver.getType(uri) ?: "application/octet-stream"
            val bytes = contentResolver.openInputStream(uri)?.use { stream ->
                val raw = stream.readBytes()
                if (raw.size > MAX_PICKED_BYTES) {
                    callback.error("FILE_TOO_LARGE", "Selected file exceeds 25 MB limit.", null)
                    return
                }
                raw
            }
            if (bytes == null || bytes.isEmpty()) {
                callback.error("EMPTY_FILE", "Selected file is empty or unreadable.", null)
                return
            }
            callback.success(
                mapOf(
                    "filename" to filename,
                    "mimeType" to mimeType,
                    "bytes" to bytes,
                )
            )
        } catch (e: Exception) {
            callback.error("READ_FAILED", e.message ?: "Could not read selected file.", null)
        }
    }

    private fun resolveFileName(uri: Uri): String {
        contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
            if (cursor.moveToFirst()) {
                val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (idx >= 0) {
                    val name = cursor.getString(idx)
                    if (!name.isNullOrBlank()) return name
                }
            }
        }
        return uri.lastPathSegment ?: "statement"
    }

    private fun handleIncomingShareIntent(incoming: Intent?) {
        if (incoming == null) return
        if (incoming.action != Intent.ACTION_SEND) return
        if (incoming.type?.startsWith("text/") != true) return

        val sharedText = incoming.getStringExtra(Intent.EXTRA_TEXT)?.trim().orEmpty()
        val subject = incoming.getStringExtra(Intent.EXTRA_SUBJECT)?.trim().orEmpty()
        if (sharedText.isEmpty()) return

        val nowMs = System.currentTimeMillis()
        synchronized(MainActivity::class.java) {
            val queue = readQueue()
            for (i in 0 until queue.length()) {
                val existing = queue.optJSONObject(i) ?: continue
                if (existing.optString("text") == sharedText &&
                    (nowMs - existing.optLong("timestampMs", 0L)) < DEDUPE_WINDOW_MS
                ) {
                    return
                }
            }

            val record = JSONObject().apply {
                put("id", "share_${nowMs}")
                put("packageName", "android.share_sheet")
                put("title", subject)
                put("text", sharedText)
                put("timestampMs", nowMs)
            }

            val updated = JSONArray()
            updated.put(record)
            val limit = minOf(queue.length(), MAX_ITEMS - 1)
            for (i in 0 until limit) {
                updated.put(queue.get(i))
            }
            writeQueue(updated)
        }
    }

    private fun readQueue(): JSONArray {
        val prefs = applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val raw = prefs.getString(KEY_QUEUE, "[]") ?: "[]"
        return try {
            JSONArray(raw)
        } catch (_: Exception) {
            JSONArray()
        }
    }

    private fun writeQueue(array: JSONArray) {
        val prefs = applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        prefs.edit().putString(KEY_QUEUE, array.toString()).apply()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL_NAME)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "isNotificationAccessEnabled" -> result.success(false)
                    "openNotificationAccessSettings" -> result.success(null)
                    "pickDocumentFile" -> {
                        if (pendingPickResult != null) {
                            result.error("BUSY", "File picker already open.", null)
                            return@setMethodCallHandler
                        }
                        pendingPickResult = result
                        val pickIntent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "*/*"
                            putExtra(
                                Intent.EXTRA_MIME_TYPES,
                                arrayOf(
                                    "application/pdf",
                                    "text/csv",
                                    "text/comma-separated-values",
                                    "application/vnd.ms-excel",
                                    "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
                                    "text/plain",
                                ),
                            )
                        }
                        @Suppress("DEPRECATION")
                        startActivityForResult(pickIntent, PICK_DOCUMENT_REQUEST)
                    }
                    "getCapturedNotifications" -> {
                        val list = mutableListOf<Map<String, Any>>()
                        val array = readQueue()
                        for (i in 0 until array.length()) {
                            val obj = array.optJSONObject(i) ?: continue
                            list.add(
                                mapOf(
                                    "id" to obj.optString("id"),
                                    "packageName" to obj.optString("packageName"),
                                    "title" to obj.optString("title"),
                                    "text" to obj.optString("text"),
                                    "timestampMs" to obj.optLong("timestampMs", 0L),
                                )
                            )
                        }
                        result.success(list)
                    }
                    "removeCapturedNotification" -> {
                        val id = call.argument<String>("id")
                        if (id != null) {
                            synchronized(MainActivity::class.java) {
                                val array = readQueue()
                                val updated = JSONArray()
                                for (i in 0 until array.length()) {
                                    val obj = array.optJSONObject(i) ?: continue
                                    if (obj.optString("id") != id) {
                                        updated.put(obj)
                                    }
                                }
                                writeQueue(updated)
                            }
                        }
                        result.success(null)
                    }
                    "clearCapturedNotifications" -> {
                        synchronized(MainActivity::class.java) {
                            writeQueue(JSONArray())
                        }
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
