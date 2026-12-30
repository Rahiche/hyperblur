package org.hyperblur.hb_replay

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import android.util.Log

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        MethodChannel(engine.dartExecutor.binaryMessenger, "org.hyperblur.replay")
            .setMethodCallHandler { call, result ->
                if (call.method == "fastest") {
                    val display = windowManager.defaultDisplay
                    val mode = display.supportedModes.filter {
                        it.physicalWidth == display.mode.physicalWidth &&
                            it.physicalHeight == display.mode.physicalHeight
                    }.maxByOrNull { it.refreshRate }!!
                    window.attributes = window.attributes.apply {
                        preferredDisplayModeId = mode.modeId
                        preferredRefreshRate = mode.refreshRate
                    }
                    result.success(mode.refreshRate.toDouble())
                } else if (call.method == "rate") {
                    result.success(windowManager.defaultDisplay.refreshRate.toDouble())
                } else if (call.method == "thermal") {
                    val pm = getSystemService(android.os.PowerManager::class.java)
                    result.success(if (android.os.Build.VERSION.SDK_INT >= 29) pm.currentThermalStatus else -1)
                } else if (call.method != "done") {
                    result.notImplemented()
                } else {
                    val report = call.arguments as String
                    if (intent.action == "com.google.intent.action.TEST_LOOP") {
                        intent.data?.let { uri ->
                            contentResolver.openOutputStream(uri, "w")!!.bufferedWriter().use { it.write(report) }
                        }
                    }
                    report.chunked(2400).forEachIndexed { i, part -> Log.i("HBReplay", "$i $part") }
                    result.success(null)
                    finish()
                }
            }
    }
}
