/**
 * @desc 阶梯步进器：切到下一档，运行中则原地重启隧道
 */
package com.awu.weaknet.service

import android.content.Context
import android.content.Intent
import android.os.Build
import com.awu.weaknet.data.model.MonitorLadder
import com.awu.weaknet.data.model.NetworkProfile
import com.awu.weaknet.vpn.WeakNetVpnService

/**
 * 阶梯步进。运行中切换档位时，直接再发一次启动 Intent，
 * 复用 [WeakNetVpnService.onStartCommand] 里「已在运行则先内部停止再重建」的分支，
 * 避开 stopService 的异步竞态。
 */
object LadderStepper {

    /**
     * 切到 [currentId] 的下一档。
     * currentId 由调用方给出：悬浮窗传当前生效配置，界面传当前选中档位——
     * 完整停止时 VpnStateHolder.activeProfile 会被清空，不能作为唯一依据。
     * 传 null 表示从第一档开始。
     */
    fun step(context: Context, currentId: String?): NetworkProfile? {
        val entry = MonitorLadder.next(currentId) ?: return null
        // 档位定义来自 Dart 推送的缓存，这里只把它包成可运行的 NetworkProfile
        val next = NetworkProfile(
            id = entry.id,
            name = entry.name,
            icon = "ladder",
            isPreset = true,
            condition = entry.condition,
            code = entry.code,
            delayModel = entry.delayModel,
            lossModel = entry.lossModel,
        )
        VpnStateHolder.setActiveProfile(next)
        if (VpnStateHolder.isRunning.value) restart(context)
        return next
    }

    private fun restart(context: Context) {
        val intent = Intent(context, WeakNetVpnService::class.java)
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        } catch (_: Exception) {
        }
    }
}
