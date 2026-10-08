/**
 * @author awu
 * @date 2026-05-26
 * @desc 流量统计数据模型：记录上下行速率、包数量和活跃会话数
 */
package com.awu.weaknet.data.model

data class TrafficStats(
    val totalBytesSent: Long = 0,
    val totalBytesReceived: Long = 0,
    val totalPacketsSent: Long = 0,
    val totalPacketsReceived: Long = 0,
    val uploadSpeedBps: Long = 0,
    val downloadSpeedBps: Long = 0,
    val activeTcpSessions: Int = 0,
    val activeUdpSessions: Int = 0,
    // 下面两个不是流量本身，但并入统计值后，它们变化时能让 StateFlow 重新发布，
    // 否则暂停 / 切档后如果流量冻结，界面会收不到状态变化（StateFlow 值相等不重发）。
    val isPaused: Boolean = false,
    val activeProfileId: String? = null,
)
