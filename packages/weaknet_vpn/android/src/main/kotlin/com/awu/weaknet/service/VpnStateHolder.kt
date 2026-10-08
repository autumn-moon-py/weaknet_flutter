/**
 * @author awu
 * @date 2026-05-26
 * @desc VPN 全局状态持有者：进程级单例，通过 StateFlow 桥接 Activity、VPN 服务和悬浮窗
 */
package com.awu.weaknet.service

import com.awu.weaknet.data.model.DelayModel
import com.awu.weaknet.data.model.LossModel
import com.awu.weaknet.data.model.MonitorLadder
import com.awu.weaknet.data.model.NetworkProfile
import com.awu.weaknet.data.model.TrafficStats
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

object VpnStateHolder {

    private val _activeProfile = MutableStateFlow<NetworkProfile?>(null)
    val activeProfile: StateFlow<NetworkProfile?> = _activeProfile.asStateFlow()

    private val _selectedApps = MutableStateFlow<Set<String>>(emptySet())
    val selectedApps: StateFlow<Set<String>> = _selectedApps.asStateFlow()

    private val _stats = MutableStateFlow(TrafficStats())
    val stats: StateFlow<TrafficStats> = _stats.asStateFlow()

    private val _isRunning = MutableStateFlow(false)
    val isRunning: StateFlow<Boolean> = _isRunning.asStateFlow()

    private val _isPaused = MutableStateFlow(false)
    val isPaused: StateFlow<Boolean> = _isPaused.asStateFlow()

    private val _delayModel = MutableStateFlow(DelayModel.UNIFORM)
    val delayModel: StateFlow<DelayModel> = _delayModel.asStateFlow()

    private val _lossModel = MutableStateFlow(LossModel.RANDOM)
    val lossModel: StateFlow<LossModel> = _lossModel.asStateFlow()

    fun setActiveProfile(profile: NetworkProfile?) {
        _activeProfile.value = profile
    }

    fun setSelectedApps(apps: Set<String>) {
        _selectedApps.value = apps
    }

    fun updateStats(stats: TrafficStats) {
        // 把暂停状态与当前配置并入统计值：它们变化时也要能触发 StateFlow 重新发布
        _stats.value = stats.copy(
            isPaused = _isPaused.value,
            activeProfileId = _activeProfile.value?.id,
        )
    }

    fun setRunning(running: Boolean) {
        _isRunning.value = running
    }

    fun setPaused(paused: Boolean) {
        _isPaused.value = paused
    }

    fun setDelayModel(model: DelayModel) {
        _delayModel.value = model
    }

    fun setLossModel(model: LossModel) {
        _lossModel.value = model
    }

    /**
     * 注入阶梯清单。定义真源在 Dart 侧，悬浮窗（原生 View）据此独立步进。
     * 属于定义数据而非运行状态，[reset] 刻意不清空。
     */
    fun setLadder(entries: List<MonitorLadder.Entry>) {
        MonitorLadder.setEntries(entries)
    }

    /**
     * 悬浮窗偏好。属于用户设置，reset 时刻意不清空。
     */
    @Volatile
    var overlayEnabled: Boolean = false

    fun reset() {
        _isRunning.value = false
        _isPaused.value = false
        _activeProfile.value = null
        _selectedApps.value = emptySet()
        _stats.value = TrafficStats()
        _delayModel.value = DelayModel.UNIFORM
        _lossModel.value = LossModel.RANDOM
    }

    /**
     * 只重置运行状态，保留 activeProfile/selectedApps/models/isPaused（用于 VPN 重启）。
     *
     * 暂停刻意不清：它是用户态开关（界面上可见「已暂停」），
     * 切换档位属于另一个正交操作，不该把暂停悄悄翻掉。
     * 完整停止走 [reset]，那里会清空暂停。
     */
    fun resetForRestart() {
        _isRunning.value = false
        _stats.value = TrafficStats()
    }
}
