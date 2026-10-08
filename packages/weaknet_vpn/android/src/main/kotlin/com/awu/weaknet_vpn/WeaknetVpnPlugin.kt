package com.awu.weaknet_vpn

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.net.VpnService
import android.os.Build
import android.provider.Settings
import android.util.Log
import com.awu.weaknet.data.model.DelayModel
import com.awu.weaknet.data.model.LossModel
import com.awu.weaknet.data.model.MonitorLadder
import com.awu.weaknet.data.model.NetworkCondition
import com.awu.weaknet.data.model.NetworkProfile
import com.awu.weaknet.data.model.TrafficStats
import com.awu.weaknet.service.LadderStepper
import com.awu.weaknet.service.OverlayController
import com.awu.weaknet.service.VpnStateHolder
import com.awu.weaknet.vpn.WeakNetVpnService
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * Flutter 侧入口：把 VPN 引擎（预设选择、系统授权、启停、实时统计）暴露给 Dart。
 * 控制走 MethodChannel，统计走 EventChannel。
 */
class WeaknetVpnPlugin : FlutterPlugin, MethodChannel.MethodCallHandler,
    EventChannel.StreamHandler, ActivityAware, PluginRegistry.ActivityResultListener {

    private lateinit var methodChannel: MethodChannel
    private lateinit var eventChannel: EventChannel
    private var context: Context? = null
    private var activity: Activity? = null
    private var activityBinding: ActivityPluginBinding? = null

    private var eventSink: EventChannel.EventSink? = null
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private var statsJob: Job? = null

    // 授权对话框是异步的，用它暂存发起方的 Result 与「授权后是否立即启动」
    private var pendingPermissionResult: MethodChannel.Result? = null
    private var startAfterPermission = false

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        methodChannel = MethodChannel(binding.binaryMessenger, METHOD_CHANNEL)
        methodChannel.setMethodCallHandler(this)
        eventChannel = EventChannel(binding.binaryMessenger, EVENT_CHANNEL)
        eventChannel.setStreamHandler(this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        methodChannel.setMethodCallHandler(null)
        eventChannel.setStreamHandler(null)
        statsJob?.cancel()
        context = null
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activity = binding.activity
        activityBinding = binding
        binding.addActivityResultListener(this)
    }

    override fun onDetachedFromActivityForConfigChanges() = detachActivity()

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) =
        onAttachedToActivity(binding)

    override fun onDetachedFromActivity() = detachActivity()

    private fun detachActivity() {
        activityBinding?.removeActivityResultListener(this)
        activityBinding = null
        activity = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getCapabilities" -> result.success(
                mapOf(
                    "overlay" to true,
                    "appFilter" to true,
                    "packageLabel" to "应用",
                ),
            )

            "isRunning" -> result.success(VpnStateHolder.isRunning.value)

            "requestPermission" -> requestPermission(result, startAfter = false)

            // 延迟/丢包模型在下次建立 Pipeline 时生效（即下次 start）
            "setDelayModel" -> {
                val model = enumValues<DelayModel>().firstOrNull { it.name == call.argument<String>("model") }
                if (model == null) {
                    result.error("BAD_MODEL", "Unknown delay model", null)
                } else {
                    VpnStateHolder.setDelayModel(model)
                    result.success(null)
                }
            }

            "setLossModel" -> {
                val model = enumValues<LossModel>().firstOrNull { it.name == call.argument<String>("model") }
                if (model == null) {
                    result.error("BAD_MODEL", "Unknown loss model", null)
                } else {
                    VpnStateHolder.setLossModel(model)
                    result.success(null)
                }
            }

            "getInstalledApps" -> {
                val ctx = context
                if (ctx == null) {
                    result.error("NO_CONTEXT", "Plugin is not attached to a context", null)
                    return
                }
                // 查询已安装应用可能较慢，放到 IO 线程，结果回主线程发送
                scope.launch {
                    val apps = withContext(Dispatchers.IO) { queryInstalledApps(ctx) }
                    result.success(apps)
                }
            }

            "getSelectedApps" -> result.success(VpnStateHolder.selectedApps.value.toList())

            "setSelectedApps" -> {
                val packages = call.argument<List<String>>("packages") ?: emptyList()
                VpnStateHolder.setSelectedApps(packages.toSet())
                result.success(null)
            }

            "canDrawOverlays" -> {
                val ctx = context
                result.success(ctx != null && Settings.canDrawOverlays(ctx))
            }

            "requestOverlayPermission" -> {
                val act = activity
                if (act == null) {
                    result.error("NO_ACTIVITY", "No foreground activity", null)
                    return
                }
                val intent = Intent(
                    Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                    Uri.parse("package:${act.packageName}"),
                )
                act.startActivity(intent)
                result.success(null)
            }

            "setOverlayEnabled" -> {
                val enabled = call.argument<Boolean>("enabled") ?: false
                VpnStateHolder.overlayEnabled = enabled
                val ctx = context
                if (ctx != null) {
                    if (enabled) {
                        // 仅在 VPN 运行且已授权时立即显示；否则等下次启动时显示
                        if (VpnStateHolder.isRunning.value && Settings.canDrawOverlays(ctx)) {
                            OverlayController.show(ctx)
                        }
                    } else {
                        OverlayController.hide()
                    }
                }
                result.success(null)
            }

            "setPaused" -> {
                VpnStateHolder.setPaused(call.argument<Boolean>("paused") ?: false)
                result.success(null)
            }

            // 阶梯定义真源在 Dart 侧，启动时推送一次供悬浮窗步进
            "setLadder" -> {
                @Suppress("UNCHECKED_CAST")
                val raw = call.argument<List<Map<String, Any?>>>("entries") ?: emptyList()
                VpnStateHolder.setLadder(raw.map { MonitorLadder.Entry.fromMap(it) })
                result.success(null)
            }

            "stepLadder" -> {
                val ctx = context
                if (ctx == null) {
                    result.error("NO_CONTEXT", "Plugin is not attached to a context", null)
                    return
                }
                result.success(LadderStepper.step(ctx, call.argument<String>("currentId"))?.id)
            }

            "start" -> {
                val id = call.argument<String>("profileId")
                val name = call.argument<String>("name")
                @Suppress("UNCHECKED_CAST")
                val conditionMap = call.argument<Map<String, Any?>>("condition")
                // 预设自带的模型覆盖（可选）；null 表示沿用全局值
                val delayModel = enumValues<DelayModel>()
                    .firstOrNull { it.name == call.argument<String>("delayModel") }
                val lossModel = enumValues<LossModel>()
                    .firstOrNull { it.name == call.argument<String>("lossModel") }
                // condition 优先：Dart 是预设的唯一真源，原生只负责执行
                val profile: NetworkProfile? = if (conditionMap != null) {
                    NetworkProfile(
                        id = id ?: "custom",
                        name = name ?: "自定义配置",
                        isPreset = id != null,
                        condition = NetworkCondition.fromMap(conditionMap),
                        delayModel = delayModel,
                        lossModel = lossModel,
                    )
                } else {
                    // 兼容旧调用：预设定义已迁走，仅阶梯缓存仍可按 id 解析
                    MonitorLadder.all().firstOrNull { it.id == id }?.let { entry ->
                        NetworkProfile(
                            id = entry.id,
                            name = entry.name,
                            icon = "ladder",
                            isPreset = true,
                            condition = entry.condition,
                            code = entry.code,
                            delayModel = entry.delayModel,
                            lossModel = entry.lossModel,
                        )
                    }
                }
                if (profile == null) {
                    result.error("BAD_PROFILE", "Unknown profile id: $id", null)
                    return
                }
                // 引擎从 VpnStateHolder 读取当前配置，启动前必须先写入
                VpnStateHolder.setActiveProfile(profile)
                requestPermission(result, startAfter = true)
            }

            "stop" -> {
                stopVpn()
                result.success(null)
            }

            else -> result.notImplemented()
        }
    }

    /**
     * 检查 VPN 授权。已授权直接放行；否则拉起系统授权对话框，
     * 结果在 onActivityResult 中回传。
     */
    private fun requestPermission(result: MethodChannel.Result, startAfter: Boolean) {
        val ctx = context
        if (ctx == null) {
            result.error("NO_CONTEXT", "Plugin is not attached to a context", null)
            return
        }

        val intent = VpnService.prepare(ctx)
        if (intent == null) {
            if (startAfter) startVpn()
            result.success(true)
            return
        }

        val act = activity
        if (act == null) {
            result.error("NO_ACTIVITY", "No foreground activity to request VPN permission", null)
            return
        }

        pendingPermissionResult = result
        startAfterPermission = startAfter
        act.startActivityForResult(intent, REQUEST_VPN_PERMISSION)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != REQUEST_VPN_PERMISSION) return false

        val granted = resultCode == Activity.RESULT_OK
        if (granted && startAfterPermission) startVpn()

        pendingPermissionResult?.success(granted)
        pendingPermissionResult = null
        startAfterPermission = false
        return true
    }

    private fun startVpn() {
        val ctx = context ?: return
        val intent = Intent(ctx, WeakNetVpnService::class.java)
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                ctx.startForegroundService(intent)
            } else {
                ctx.startService(intent)
            }
        } catch (e: Exception) {
            Log.e(TAG, "Failed to start VPN service", e)
        }
    }

    private fun stopVpn() {
        val ctx = context ?: return
        // 用 ACTION_STOP 让服务自己走完整清理（reset + 关隧道 + 收起悬浮窗 + stopSelf）。
        // 只调 stopService 时服务已是前台服务，拿不到这条清理路径，会出现悬浮窗残留、
        // activeProfile 不清空的状态。stopService 作为兜底。
        try {
            ctx.startService(
                Intent(ctx, WeakNetVpnService::class.java)
                    .setAction(WeakNetVpnService.ACTION_STOP),
            )
        } catch (e: Exception) {
            Log.w(TAG, "Failed to send STOP action: ${e.message}")
        }
        ctx.stopService(Intent(ctx, WeakNetVpnService::class.java))
        VpnStateHolder.setRunning(false)
    }

    // ---- EventChannel：实时统计 ----

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
        statsJob?.cancel()
        statsJob = scope.launch {
            VpnStateHolder.stats.collect { emitStats(it) }
        }
    }

    override fun onCancel(arguments: Any?) {
        statsJob?.cancel()
        statsJob = null
        eventSink = null
    }

    private fun emitStats(stats: TrafficStats) {
        eventSink?.success(statsAsMap(stats))
    }

    // ---- 数据序列化 ----

    /** 已安装且可启动的应用，按名称排序。图标不传输，由 Dart 用首字母头像代替。 */
    private fun queryInstalledApps(ctx: Context): List<Map<String, Any?>> {
        val pm = ctx.packageManager
        return pm.getInstalledApplications(PackageManager.GET_META_DATA)
            .asSequence()
            .filter { pm.getLaunchIntentForPackage(it.packageName) != null }
            .map {
                mapOf(
                    "packageName" to it.packageName,
                    "appName" to pm.getApplicationLabel(it).toString(),
                    "isSystemApp" to ((it.flags and ApplicationInfo.FLAG_SYSTEM) != 0),
                )
            }
            .sortedBy { (it["appName"] as String).lowercase() }
            .toList()
    }

    private fun statsAsMap(stats: TrafficStats): Map<String, Any?> = mapOf(
        "totalBytesSent" to stats.totalBytesSent,
        "totalBytesReceived" to stats.totalBytesReceived,
        "totalPacketsSent" to stats.totalPacketsSent,
        "totalPacketsReceived" to stats.totalPacketsReceived,
        "uploadSpeedBps" to stats.uploadSpeedBps,
        "downloadSpeedBps" to stats.downloadSpeedBps,
        "activeTcpSessions" to stats.activeTcpSessions,
        "activeUdpSessions" to stats.activeUdpSessions,
        "isRunning" to VpnStateHolder.isRunning.value,
        "isPaused" to VpnStateHolder.isPaused.value,
        "delayModel" to VpnStateHolder.delayModel.value.name,
        "lossModel" to VpnStateHolder.lossModel.value.name,
        // 悬浮窗可自行步进阶梯，界面靠这个字段持续跟随
        "activeProfileId" to VpnStateHolder.activeProfile.value?.id,
    )

    private companion object {
        const val TAG = "WeakNetPlugin"
        const val METHOD_CHANNEL = "com.awu.weaknet/control"
        const val EVENT_CHANNEL = "com.awu.weaknet/stats"
        const val REQUEST_VPN_PERMISSION = 0x5650
    }
}
