/**
 * @author awu
 * @date 2026-05-26
 * @desc 网络配置文件数据模型：用户自定义配置，以及由 Dart 侧下发的「条件」构造的运行实例
 */
package com.awu.weaknet.data.model

import java.util.UUID

data class NetworkProfile(
    val id: String = UUID.randomUUID().toString(),
    val name: String,
    val icon: String = "network",
    val isPreset: Boolean = false,
    val condition: NetworkCondition,
    val description: String = "",
    /** 阶梯编号，如 "A1"；普通预设与自定义配置为空。 */
    val code: String = "",
    /** 覆盖全局延迟模型；null 表示沿用设置里的全局值。 */
    val delayModel: DelayModel? = null,
    /** 覆盖全局丢包模型；null 表示沿用设置里的全局值。 */
    val lossModel: LossModel? = null,
)
