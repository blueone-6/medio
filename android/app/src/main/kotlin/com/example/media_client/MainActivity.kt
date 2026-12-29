package com.example.media_client

import android.app.PictureInPictureParams
import android.app.UiModeManager
import android.content.Context
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Build
import android.util.Rational
import com.example.media_client.tv_exo.TvExoPlayerPlugin
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val channelName = "media_client/device"
    private val secureStorageChannelName = "media_client/secure_storage"
    private val pipChannelName = "media_client/pip"

    private var pipChannel: MethodChannel? = null
    private var autoEnterPipEnabled = false
    private var pipAspectWidth = 16
    private var pipAspectHeight = 9

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        flutterEngine.plugins.add(TvExoPlayerPlugin())
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            channelName,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "isAndroidTv" -> result.success(isAndroidTv())
                "isOnWifi" -> result.success(isOnWifi())
                else -> result.notImplemented()
            }
        }
        pipChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            pipChannelName,
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "isSupported" -> result.success(isPipSupported())
                    "enterPip" -> {
                        val w = call.argument<Number>("aspectWidth")?.toInt() ?: 16
                        val h = call.argument<Number>("aspectHeight")?.toInt() ?: 9
                        result.success(enterPipMode(w, h))
                    }
                    "setAutoEnter" -> {
                        val enabled = call.argument<Boolean>("enabled") == true
                        val w = call.argument<Number>("aspectWidth")?.toInt() ?: 16
                        val h = call.argument<Number>("aspectHeight")?.toInt() ?: 9
                        updateAutoEnterPip(enabled, w, h)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        }
        val secureStore = AndroidSecureStore(applicationContext)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            secureStorageChannelName,
        ).setMethodCallHandler { call, result ->
            val key = call.argument<String>("key")
            if (key.isNullOrEmpty()) {
                result.error("INVALID_ARG", "Missing key", null)
                return@setMethodCallHandler
            }
            try {
                when (call.method) {
                    "read" -> result.success(secureStore.read(key))
                    "write" -> {
                        val value = call.argument<String>("value")
                        if (value == null) {
                            result.error("INVALID_ARG", "Missing value", null)
                        } else {
                            secureStore.write(key, value)
                            result.success(null)
                        }
                    }
                    "delete" -> {
                        secureStore.delete(key)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("SECURE_STORAGE_ERROR", e.message, null)
            }
        }
    }

    private fun isAndroidTv(): Boolean {
        val uiModeManager = getSystemService(Context.UI_MODE_SERVICE) as? UiModeManager
        if (uiModeManager?.currentModeType == Configuration.UI_MODE_TYPE_TELEVISION) {
            return true
        }
        // 部分投影仪/电视盒未上报 UI_MODE_TYPE_TELEVISION，回退 leanback 特征。
        return packageManager.hasSystemFeature(PackageManager.FEATURE_LEANBACK)
    }

    private fun isOnWifi(): Boolean {
        return try {
            val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
                ?: return false
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                val active = cm.activeNetwork ?: return false
                val caps = cm.getNetworkCapabilities(active) ?: return false
                caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ||
                    caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)
            } else {
                @Suppress("DEPRECATION")
                val info = cm.activeNetworkInfo
                @Suppress("DEPRECATION")
                info != null && info.isConnected && info.type == ConnectivityManager.TYPE_WIFI
            }
        } catch (_: Exception) {
            false
        }
    }

    private fun isPipSupported(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
        if (isAndroidTv()) return false
        return packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)
    }

    private fun safePipRational(width: Int, height: Int): Rational {
        if (width <= 0 || height <= 0) return Rational(16, 9)
        val clamped = (width.toDouble() / height.toDouble()).coerceIn(0.42, 2.39)
        return Rational((clamped * 1000).toInt(), 1000)
    }

    private fun enterPipMode(width: Int, height: Int): Boolean {
        if (!isPipSupported() || Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            return false
        }
        return try {
            pipAspectWidth = width
            pipAspectHeight = height
            val builder = PictureInPictureParams.Builder()
                .setAspectRatio(safePipRational(width, height))
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                builder.setAutoEnterEnabled(autoEnterPipEnabled)
            }
            enterPictureInPictureMode(builder.build())
        } catch (_: Exception) {
            false
        }
    }

    private fun updateAutoEnterPip(enabled: Boolean, width: Int, height: Int) {
        autoEnterPipEnabled = enabled
        pipAspectWidth = width
        pipAspectHeight = height
        if (!isPipSupported() || Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return
        try {
            val params = PictureInPictureParams.Builder()
                .setAspectRatio(safePipRational(width, height))
                .setAutoEnterEnabled(enabled)
                .build()
            setPictureInPictureParams(params)
        } catch (_: Exception) {
            // Ignore when Activity is not in a resizable/eligible state.
        }
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if (autoEnterPipEnabled &&
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            Build.VERSION.SDK_INT < Build.VERSION_CODES.S &&
            !isInPictureInPictureMode
        ) {
            enterPipMode(pipAspectWidth, pipAspectHeight)
        }
    }

    override fun onPictureInPictureModeChanged(
        isInPictureInPictureMode: Boolean,
        newConfig: Configuration,
    ) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        pipChannel?.invokeMethod("onPipChanged", isInPictureInPictureMode)
    }
}
