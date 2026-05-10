package com.linkall.linkall

import android.content.ContentValues
import android.content.Context
import android.net.Uri
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.android.FlutterActivity
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var multicastLock: WifiManager.MulticastLock? = null
    private val pendingDownloads = mutableMapOf<String, Uri>()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "linkall/network")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "enableMulticast" -> {
                        enableMulticast()
                        result.success(null)
                    }
                    "disableMulticast" -> {
                        disableMulticast()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "linkall/storage")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "createDownload" -> createDownload(call.arguments as Map<*, *>, result)
                    "appendDownload" -> appendDownload(call.arguments as Map<*, *>, result)
                    "finishDownload" -> finishDownload(call.arguments as Map<*, *>, result)
                    "deleteDownload" -> deleteDownload(call.arguments as Map<*, *>, result)
                    else -> result.notImplemented()
                }
            }
    }

    private fun createDownload(args: Map<*, *>, result: MethodChannel.Result) {
        try {
            val id = args["id"] as String
            val name = args["name"] as String
            val mimeType = args["mimeType"] as? String ?: "application/octet-stream"
            val values = ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, name)
                put(MediaStore.Downloads.MIME_TYPE, mimeType)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    put(MediaStore.Downloads.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS + "/LinkAll")
                    put(MediaStore.Downloads.IS_PENDING, 1)
                }
            }
            val uri = contentResolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                ?: throw IllegalStateException("MediaStore insert returned null")
            pendingDownloads[id] = uri
            result.success(uri.toString())
        } catch (error: Exception) {
            result.error("create_download_failed", error.message, null)
        }
    }

    private fun appendDownload(args: Map<*, *>, result: MethodChannel.Result) {
        try {
            val id = args["id"] as String
            val bytes = args["bytes"] as ByteArray
            val uri = pendingDownloads[id] ?: throw IllegalStateException("download not found: $id")
            contentResolver.openOutputStream(uri, "wa")?.use { stream ->
                stream.write(bytes)
            } ?: throw IllegalStateException("openOutputStream returned null")
            result.success(null)
        } catch (error: Exception) {
            result.error("append_download_failed", error.message, null)
        }
    }

    private fun finishDownload(args: Map<*, *>, result: MethodChannel.Result) {
        try {
            val id = args["id"] as String
            val uri = pendingDownloads.remove(id) ?: throw IllegalStateException("download not found: $id")
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val values = ContentValues().apply { put(MediaStore.Downloads.IS_PENDING, 0) }
                contentResolver.update(uri, values, null, null)
            }
            result.success(uri.toString())
        } catch (error: Exception) {
            result.error("finish_download_failed", error.message, null)
        }
    }

    private fun deleteDownload(args: Map<*, *>, result: MethodChannel.Result) {
        try {
            val id = args["id"] as String
            val uri = pendingDownloads.remove(id)
            if (uri != null) {
                contentResolver.delete(uri, null, null)
            }
            result.success(null)
        } catch (error: Exception) {
            result.error("delete_download_failed", error.message, null)
        }
    }

    private fun enableMulticast() {
        if (multicastLock?.isHeld == true) {
            return
        }
        val wifiManager = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
        multicastLock = wifiManager.createMulticastLock("LinkAllMulticastLock").apply {
            setReferenceCounted(false)
            acquire()
        }
    }

    private fun disableMulticast() {
        multicastLock?.let {
            if (it.isHeld) {
                it.release()
            }
        }
        multicastLock = null
    }

    override fun onDestroy() {
        disableMulticast()
        super.onDestroy()
    }
}
