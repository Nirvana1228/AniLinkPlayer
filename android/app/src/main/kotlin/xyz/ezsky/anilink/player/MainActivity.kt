package xyz.ezsky.anilink.player

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import kotlin.math.roundToInt

/**
 * 与 Flutter 侧通信的原生通道。
 *
 * 只做两件 Flutter 自己做不到的事：
 * 1. **读取系统动态色彩**（Material You / Android 12+ 的壁纸取色）；
 * 2. **暴露应用专属外部目录**（不用运行时权限就能写，且在文件管理器里可见）。
 *
 * 为什么不直接用 `dynamic_color` 包：它 2.x 把 `ColorScheme` 从
 * `package:flutter/material.dart` 换成了自带的 `material_ui` 实现，
 * 与当前 Flutter 的 `ColorScheme` 类型不兼容，编译期就炸。
 * 我们自己只需要一个强调色，一个 MethodChannel 就够了。
 */
class MainActivity : FlutterActivity() {
    private val channelName = "xyz.ezsky.anilink/system"

    /** 「播放中返回桌面」是否允许自动进小窗（由 Flutter 侧按设置项开关）。 */
    private var pipArmed = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "systemAccentColor" -> result.success(systemAccentColor())
                    "systemAccentDark" -> result.success(systemAccentColor(dark = true))
                    "externalDir" -> result.success(externalDir())
                    "sdkInt" -> result.success(Build.VERSION.SDK_INT)
                    "setBrightness" -> {
                        val value = call.argument<Double>("value") ?: -1.0
                        setBrightness(value)
                        result.success(null)
                    }
                    "listFontFamilies" -> result.success(listFontFamilies())
                    "getSystemVolume" -> result.success(systemVolume())
                    "setSystemVolume" -> {
                        val value = call.argument<Double>("value")
                        result.success(setSystemVolume(value ?: 1.0))
                    }
                    // ---- 播放器控制栏 / 设置项新增的原生能力 ----
                    "getBattery" -> result.success(batterySnapshot())
                    "setHighRefreshRate" -> {
                        val enabled = call.argument<Boolean>("enabled") ?: false
                        result.success(setHighRefreshRate(enabled))
                    }
                    "isPipSupported" -> result.success(isPipSupported())
                    "setPipArmed" -> {
                        pipArmed = call.argument<Boolean>("armed") ?: false
                        result.success(null)
                    }
                    "enterPip" -> result.success(enterPip())
                    "primaryAbi" -> result.success(Build.SUPPORTED_ABIS.firstOrNull() ?: "")
                    "installApk" -> result.success(installApk(call.argument<String>("path")))
                    else -> result.notImplemented()
                }
            }
    }

    /**
     * 调起系统安装器安装下载到应用缓存目录的 APK。
     * Android 8+ 需要用户允许「安装未知应用」；未授权时跳到对应设置页并返回 false。
     */
    private fun installApk(path: String?): Boolean {
        if (path.isNullOrBlank()) return false
        return try {
            val file = File(path)
            if (!file.exists() || file.length() <= 0) return false
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                !packageManager.canRequestPackageInstalls()
            ) {
                startActivity(
                    Intent(
                        Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                        Uri.parse("package:$packageName"),
                    ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                )
                return false
            }
            val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, "application/vnd.android.package-archive")
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            startActivity(intent)
            true
        } catch (error: Exception) {
            false
        }
    }

    /**
     * 电量快照：`{"level": 0..100, "charging": true/false}`。
     *
     * 控制栏的「显示剩余电量」需要它。用 `ACTION_BATTERY_CHANGED` 的**粘性
     * 广播**读取（传 null receiver 直接拿最后一次广播），不必注册监听，
     * 也不会因为注册/注销时序而漏掉第一次读数。
     */
    private fun batterySnapshot(): Map<String, Any> {
        return try {
            val intent = registerReceiver(
                null,
                android.content.IntentFilter(android.content.Intent.ACTION_BATTERY_CHANGED),
            )
            if (intent == null) return emptyMap()
            val level = intent.getIntExtra(android.os.BatteryManager.EXTRA_LEVEL, -1)
            val scale = intent.getIntExtra(android.os.BatteryManager.EXTRA_SCALE, -1)
            val status = intent.getIntExtra(android.os.BatteryManager.EXTRA_STATUS, -1)
            val percent = if (level >= 0 && scale > 0) level * 100 / scale else -1
            mapOf(
                "level" to percent,
                "charging" to (
                    status == android.os.BatteryManager.BATTERY_STATUS_CHARGING ||
                        status == android.os.BatteryManager.BATTERY_STATUS_FULL
                    ),
            )
        } catch (_: Throwable) {
            emptyMap()
        }
    }

    /**
     * 强制使用本屏的最高刷新率（`preferredDisplayModeId`）。
     *
     * Android 的自适应刷新率会在「画面没变化」时降到 24/30Hz，播放 60fps
     * 动画时肉眼可见地一顿一顿。开启后锁定到 refreshRate 最高的那个
     * `Display.Mode`；关闭时把 id 设回 0（跟随系统）。
     *
     * 返回实际生效的刷新率（Hz），拿不到返回 0。
     */
    private fun setHighRefreshRate(enabled: Boolean): Double {
        return try {
            runOnUiThread {
                val params = window.attributes
                params.preferredDisplayModeId = if (enabled) {
                    val display = windowManager.defaultDisplay
                    val best = display.supportedModes.maxByOrNull { it.refreshRate }
                    best?.modeId ?: 0
                } else {
                    0
                }
                window.attributes = params
            }
            if (!enabled) return 0.0
            // `supportedModes[].refreshRate` 是 Float，这里统一升成 Double：
            // 直接 `?: 0.0` 会让整条表达式的类型退化成
            // `Number & Comparable<*>`，Kotlin 会拒绝把它当作 Double 返回。
            (windowManager.defaultDisplay.supportedModes.maxOfOrNull { it.refreshRate }
                ?: 0f).toDouble()
        } catch (_: Throwable) {
            0.0
        }
    }

    private fun isPipSupported(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
        return packageManager.hasSystemFeature(
            android.content.pm.PackageManager.FEATURE_PICTURE_IN_PICTURE,
        )
    }

    /** 进小窗（16:9）。返回是否真的进去了。 */
    private fun enterPip(): Boolean {
        if (!isPipSupported()) return false
        return try {
            val params = android.app.PictureInPictureParams.Builder()
                .setAspectRatio(android.util.Rational(16, 9))
                .build()
            enterPictureInPictureMode(params)
        } catch (_: Throwable) {
            false
        }
    }

    /**
     * 用户按 Home / 上划离开时：若「播放中返回桌面」选的是画中画，
     * 自动进小窗，而不是把视频停掉。
     *
     * 放在 `onUserLeaveHint` 而不是 Flutter 的 `AppLifecycleState.paused`：
     * 后者在锁屏、下拉通知栏、权限弹窗时也会触发，那些场景不该弹小窗。
     */
    override fun onUserLeaveHint() {
        if (pipArmed) {
            pipArmed = false
            enterPip()
        }
        super.onUserLeaveHint()
    }

    /**
     * 读取 / 设置**系统媒体音量**（STREAM_MUSIC）。
     *
     * 播放器里「右侧上下滑动调音量」应该是调**系统音量**：用户按音量键、
     * 其他 App 的提示音都走同一条流，退出播放器后音量也是他期望的那个值。
     * 之前直接改 mpv 的 `volume`，那只是**应用内部**的一个增益系数——系统
     * 音量格数一点没动，耳机/蓝牙设备上更是完全对不上，所以手感是「拖了
     * 半天，系统音量还是原来那个」。
     *
     * 用 `AudioManager` 的 STREAM_MUSIC 流调；不弹系统音量 UI（flag=0），
     * 我们自己的 HUD 已经在显示了。
     */
    private fun audioManager(): android.media.AudioManager? =
        getSystemService(Context.AUDIO_SERVICE) as? android.media.AudioManager

    private fun systemVolume(): Double {
        val manager = audioManager() ?: return 1.0
        val max = manager.getStreamMaxVolume(android.media.AudioManager.STREAM_MUSIC)
        if (max <= 0) return 1.0
        val current =
            manager.getStreamVolume(android.media.AudioManager.STREAM_MUSIC)
        return (current.toDouble() / max).coerceIn(0.0, 1.0)
    }

    /** 返回设置后的实际音量（0.0~1.0）。 */
    private fun setSystemVolume(value: Double): Double {
        val manager = audioManager() ?: return value
        val max = manager.getStreamMaxVolume(android.media.AudioManager.STREAM_MUSIC)
        if (max <= 0) return value
        val index = (value.coerceIn(0.0, 1.0) * max).roundToInt().coerceIn(0, max)
        try {
            manager.setStreamVolume(
                android.media.AudioManager.STREAM_MUSIC,
                index,
                0, // 不弹系统音量条：播放器自己的 HUD 已经在显示
            )
        } catch (_: Throwable) {
            // 个别 ROM（勿扰/静音策略）会拒绝，忽略。
        }
        return index.toDouble() / max
    }

    /**
     * 枚举可用的字体族名，给「字幕字体」下拉用。
     *
     * 为什么要走原生：`sub-font` 要的是字体**族名**，而 Flutter 侧拿不到
     * 这份清单（mpv 的 `sub-fonts` 属性在部分构建里返回空）。Android 把
     * 全部字体登记在 `/system/etc/fonts.xml` 里，直接解析 `<family name>`
     * 就能给出真实可选项；再补一遍 `/system/fonts` 的文件名，覆盖那些
     * 只在 XML 里被别名引用的字体（fontconfig 对文件名也做近似匹配，
     * 配 `sub-fallback-fonts=yes` 不会出现无字可显示）。
     */
    private fun listFontFamilies(): List<String> {
        val families = sortedSetOf<String>()
        try {
            val xml = java.io.File("/system/etc/fonts.xml")
            if (xml.exists()) {
                Regex("<family[^>]*\\bname=\"([^\"]+)\"").findAll(xml.readText())
                    .forEach { match ->
                        val name = match.groupValues[1].trim()
                        // 过滤掉单字符/空值这类无意义别名。
                        if (name.length > 1) families.add(name)
                    }
            }
        } catch (_: Throwable) {
            // 读不到就落到下面的兜底。
        }
        // 只有读不到 fonts.xml（极老的 ROM）时才退回用**文件名**。
        //
        // 为什么不能把文件名混进这个列表：libass 只按字体里登记的
        // **族名**匹配（`Noto Sans CJK SC`），文件名（`NotoSansCJK-Regular`）
        // 永远匹配不上。之前列表里两者混着给，用户一选到文件名那一项，
        // 字幕就会整份消失——而且没有任何报错。
        if (families.isEmpty()) {
            try {
                java.io.File("/system/fonts").listFiles()?.forEach { file ->
                    val base = file.name.substringBeforeLast('.')
                    if (base.isNotBlank()) families.add(base)
                }
            } catch (_: Throwable) {
                // 同上。
            }
        }
        return families.toList()
    }

    /**
     * 直接设置**本窗口**的屏幕亮度（0.0~1.0），传负数恢复系统亮度。
     *
     * 为什么不改 Settings.System.SCREEN_BRIGHTNESS：那需要
     * `WRITE_SETTINGS` 特殊权限（要跳系统设置页手动授权），而且会改掉
     * 全局亮度、退出播放器后还得记着还原。`window.attributes.screenBrightness`
     * 只作用于当前 Activity 窗口——退出播放页把值设回 -1 就自动跟随
     * 系统，不污染用户设置。这也是主流播放器（MX Player / VLC）的做法。
     */
    private fun setBrightness(value: Double) {
        runOnUiThread {
            val params = window.attributes
            params.screenBrightness = if (value < 0) {
                android.view.WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
            } else {
                value.toFloat().coerceIn(0f, 1f)
            }
            window.attributes = params
        }
    }

    /**
     * 系统强调色（Android 12 起由壁纸生成）。
     *
     * 返回 ARGB int；取不到时返回 null，由 Flutter 侧回落到用户选的主题色。
     * 低版本（< 12）没有这个资源，直接返回 null 即可——上层本来就知道
     * 「设备不支持动态色彩」时不该把 UI 弄成灰的。
     */
    private fun systemAccentColor(dark: Boolean = false): Int? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return null
        return try {
            val res = resources
            val id = if (dark) {
                android.R.color.system_accent1_400
            } else {
                android.R.color.system_accent1_300
            }
            @Suppress("DEPRECATION")
            res.getColor(id, theme)
        } catch (error: Throwable) {
            null
        }
    }

    /**
     * 应用专属外部目录：`/sdcard/Android/data/<pkg>/files`。
     *
     * 这个路径**不需要任何运行时权限**（自 Android 4.4 起），
     * 卸载时会自动清理；用系统文件管理器也能进（Android 11+ 需要
     * 用户点一次授权，但那是访问，不是写入）。
     */
    private fun externalDir(): String? {
        val dir = getExternalFilesDir(null) ?: return null
        return dir.absolutePath
    }
}
