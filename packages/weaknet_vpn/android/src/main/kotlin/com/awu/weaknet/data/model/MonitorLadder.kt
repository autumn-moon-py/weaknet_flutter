/**
 * @desc 视频监控专项阶梯预设：P2P 视频流压测用，按轴递进便于二分定位
 */
package com.awu.weaknet.data.model

/**
 * 视频监控（P2P）专项阶梯。
 *
 * 档位定义已迁至 Dart 侧（`PresetCatalog.monitor`）作为唯一真源，
 * 这里只保留 Dart 启动时推送并缓存的清单与步进语义：顺序即步进顺序，[next] 走到末尾回到第一档。
 */
object MonitorLadder {

    /**
     * 一个阶梯档位，字段与 Dart 推送的 map 键名一致（id / code / name / condition / delayModel / lossModel）。
     */
    data class Entry(
        val id: String,
        val code: String,
        val name: String,
        val condition: NetworkCondition,
        /** 该档自带的延迟模型覆盖；null 表示沿用全局值。 */
        val delayModel: DelayModel? = null,
        /** 该档自带的丢包模型覆盖；null 表示沿用全局值。 */
        val lossModel: LossModel? = null,
    ) {
        companion object {
            /** 由 Dart 侧推送的 map 还原。 */
            fun fromMap(map: Map<*, *>): Entry {
                @Suppress("UNCHECKED_CAST")
                val conditionMap = (map["condition"] as? Map<String, Any?>) ?: emptyMap()
                return Entry(
                    id = map["id"] as? String ?: "",
                    code = map["code"] as? String ?: "",
                    name = map["name"] as? String ?: "",
                    condition = NetworkCondition.fromMap(conditionMap),
                    delayModel = enumValues<DelayModel>().firstOrNull { it.name == map["delayModel"] },
                    lossModel = enumValues<LossModel>().firstOrNull { it.name == map["lossModel"] },
                )
            }
        }
    }

    /** Dart 启动时推送的阶梯清单，进程内缓存。 */
    @Volatile
    private var cached: List<Entry> = emptyList()

    fun setEntries(entries: List<Entry>) {
        cached = entries
    }

    fun all(): List<Entry> = cached

    /** 下一档；[currentId] 不在阶梯里时从第一档开始，末尾回到开头。 */
    fun next(currentId: String?): Entry? {
        val list = cached
        if (list.isEmpty()) return null
        val index = list.indexOfFirst { it.id == currentId }
        return list[(index + 1) % list.size]
    }
}
