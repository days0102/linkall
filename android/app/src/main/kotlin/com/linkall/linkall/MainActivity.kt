package com.linkall.linkall

import android.content.Context
import android.net.wifi.WifiManager
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.android.FlutterActivity
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var multicastLock: WifiManager.MulticastLock? = null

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
