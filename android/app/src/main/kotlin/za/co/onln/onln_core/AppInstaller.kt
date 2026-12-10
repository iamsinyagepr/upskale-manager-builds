package za.co.onln.onln_core

import android.app.PendingIntent
import android.app.admin.DeviceAdminReceiver
import android.app.admin.DevicePolicyManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Installs this app's own updates, downloaded by Dart (lib/core/updates).
 *
 * One path for every device, through PackageInstaller, and Android decides
 * how quiet it can be:
 *
 *  - **Device owner** (a shop's till or kitchen tablet set up with
 *    `dpm set-device-owner`, see README "Updates"): installs with no prompt.
 *  - **Android 12+, and this app installed its own last update**: also no
 *    prompt (USER_ACTION_NOT_REQUIRED). So on a phone the first in-app update
 *    asks, and later ones need not.
 *  - **Anything else**: the system's "Update this app?" screen, one tap.
 *    Nobody goes looking for a file.
 */
object AppInstaller {
    const val CHANNEL = "upskale/updates"
    private const val ACTION_STATUS = "za.co.onln.updates.INSTALL_STATUS"

    /** Set while Flutter is running, so an install's outcome reaches Dart. */
    var channel: MethodChannel? = null

    fun handle(context: Context, call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "info" -> result.success(info(context))
                "install" -> {
                    install(context, File(call.argument<String>("path")!!))
                    result.success(null)
                }
                "leaveDeviceOwner" -> result.success(leaveDeviceOwner(context))
                else -> result.notImplemented()
            }
        } catch (error: Exception) {
            result.error("install_failed", error.message, null)
        }
    }

    private fun info(context: Context): Map<String, Any?> {
        val pm = context.packageManager
        val pkg = context.packageName
        val packageInfo = pm.getPackageInfo(pkg, 0)
        @Suppress("DEPRECATION")
        val versionCode = if (Build.VERSION.SDK_INT >= 28) packageInfo.longVersionCode else packageInfo.versionCode.toLong()
        val installer = try {
            if (Build.VERSION.SDK_INT >= 30) pm.getInstallSourceInfo(pkg).installingPackageName
            else @Suppress("DEPRECATION") pm.getInstallerPackageName(pkg)
        } catch (_: Exception) {
            null
        }
        val deviceOwner = isDeviceOwner(context)
        val updatesDir = File(context.cacheDir, "updates").apply { mkdirs() }
        return mapOf(
            "packageName" to pkg,
            "versionCode" to versionCode,
            "versionName" to packageInfo.versionName,
            "sdk" to Build.VERSION.SDK_INT,
            "deviceOwner" to deviceOwner,
            "installer" to installer,
            // Whether an install goes through without anybody tapping.
            "silent" to (deviceOwner || (Build.VERSION.SDK_INT >= 31 && installer == pkg)),
            "updatesDir" to updatesDir.absolutePath,
        )
    }

    private fun isDeviceOwner(context: Context): Boolean {
        val dpm = context.getSystemService(Context.DEVICE_POLICY_SERVICE) as DevicePolicyManager
        return dpm.isDeviceOwnerApp(context.packageName)
    }

    private fun install(context: Context, apk: File) {
        require(apk.isFile) { "The downloaded update is missing." }
        val installer = context.packageManager.packageInstaller
        val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL).apply {
            setAppPackageName(context.packageName)
            setSize(apk.length())
            if (Build.VERSION.SDK_INT >= 31) {
                setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_NOT_REQUIRED)
            }
            if (Build.VERSION.SDK_INT >= 34) setRequestUpdateOwnership(true)
        }
        val sessionId = installer.createSession(params)
        installer.openSession(sessionId).use { session ->
            apk.inputStream().use { input ->
                session.openWrite("update.apk", 0, apk.length()).use { output ->
                    input.copyTo(output)
                    session.fsync(output)
                }
            }
            val intent = Intent(context, InstallStatusReceiver::class.java).setAction(ACTION_STATUS)
            // Mutable: the installer writes the outcome into it.
            val flags = PendingIntent.FLAG_UPDATE_CURRENT or
                (if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0)
            val pending = PendingIntent.getBroadcast(context, sessionId, intent, flags)
            session.commit(pending.intentSender)
        }
    }

    /** Gives up being device owner, so the app can be uninstalled normally. */
    private fun leaveDeviceOwner(context: Context): Boolean {
        if (!isDeviceOwner(context)) return false
        val dpm = context.getSystemService(Context.DEVICE_POLICY_SERVICE) as DevicePolicyManager
        @Suppress("DEPRECATION")
        dpm.clearDeviceOwnerApp(context.packageName)
        return true
    }

    fun report(status: String, message: String?) {
        Handler(Looper.getMainLooper()).post {
            channel?.invokeMethod("status", mapOf("status" to status, "message" to message))
        }
    }
}

/** Where PackageInstaller says how an install went. */
class InstallStatusReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val message = intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE)
        when (intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)) {
            PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                // Not allowed to go through quietly: show Android's own
                // "Update this app?" screen.
                @Suppress("DEPRECATION")
                val confirm = intent.getParcelableExtra<Intent>(Intent.EXTRA_INTENT)
                if (confirm != null) {
                    context.startActivity(confirm.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                }
                AppInstaller.report("confirm", message)
            }
            PackageInstaller.STATUS_SUCCESS -> AppInstaller.report("installed", message)
            PackageInstaller.STATUS_FAILURE_ABORTED -> AppInstaller.report("cancelled", message)
            else -> AppInstaller.report("failed", message)
        }
    }
}

/**
 * Opens the app again once it has been updated: replacing an app stops it,
 * and a till or kitchen screen should come back by itself rather than wait
 * for somebody to find the icon. Android only lets this through for a device
 * owner (and on Android 9 and older); elsewhere the app is reopened by hand.
 */
class UpdatedReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_MY_PACKAGE_REPLACED) return
        val launch = context.packageManager.getLaunchIntentForPackage(context.packageName) ?: return
        try {
            context.startActivity(launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        } catch (_: Exception) {
        }
    }
}

/**
 * Makes the app a possible device owner, the one kind of app Android lets
 * install updates with nobody tapping. Holds no policies: it is set up with
 * `adb shell dpm set-device-owner <package>/za.co.onln.onln_core.UpdateAdminReceiver`
 * and asks for nothing else.
 */
class UpdateAdminReceiver : DeviceAdminReceiver()
