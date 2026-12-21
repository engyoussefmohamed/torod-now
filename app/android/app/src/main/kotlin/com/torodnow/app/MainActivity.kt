package com.torodnow.app

import android.Manifest
import android.content.pm.PackageManager
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var waiting: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "torod/android").setMethodCallHandler { call, result ->
            if (call.method == "allowNotifications") askForNotifications(result) else result.notImplemented()
        }
    }

    /** Answers true only when the person allowed it just now. Android itself stops asking after two refusals. */
    private fun askForNotifications(result: MethodChannel.Result) {
        val permission = Manifest.permission.POST_NOTIFICATIONS
        if (Build.VERSION.SDK_INT < 33 || checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED) {
            return result.success(false)
        }
        waiting?.success(false)
        waiting = result
        requestPermissions(arrayOf(permission), ASK_NOTIFICATIONS)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != ASK_NOTIFICATIONS) return
        waiting?.success(grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED)
        waiting = null
    }

    private companion object {
        const val ASK_NOTIFICATIONS = 7101
    }
}
