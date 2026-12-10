package za.co.onln.onln_core

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // The app's own updates: see AppInstaller and lib/core/updates.
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, AppInstaller.CHANNEL)
        channel.setMethodCallHandler { call, result -> AppInstaller.handle(applicationContext, call, result) }
        AppInstaller.channel = channel
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        AppInstaller.channel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
