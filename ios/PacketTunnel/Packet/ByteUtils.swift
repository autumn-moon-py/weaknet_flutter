import Foundation

/// 字节工具：大端读写、IP 地址与字符串互转、校验和计算。
/// 逐函数对照 Kotlin 的 util/ByteUtils.kt。
///
/// 与 Kotlin 的差异：
/// - Kotlin 用有符号 Int 承载，这里统一用 UInt8/UInt16/UInt32，杜绝符号扩展；
///   需要参与算术的字段（长度、偏移）在读取处显式转 Int。
/// - Kotlin 的 ByteBuffer 版 calculateChecksum 在本工程无调用方，未移植。
enum ByteUtils {

    // MARK: - 无符号读写

    /// 读 1 字节。
    static func u8(_ bytes: [UInt8], _ offset: Int) -> UInt8 {
        precondition(
            offset >= 0 && offset + 1 <= bytes.count,
            "u8: offset=\(offset) out of bounds for size=\(bytes.count)"
        )
        return bytes[offset]
    }

    /// 读 2 字节大端无符号，对应 byteArrayToShort（返回 0...65535）。
    static func u16(_ bytes: [UInt8], _ offset: Int) -> UInt16 {
        precondition(
            offset >= 0 && offset + 2 <= bytes.count,
            "u16: offset=\(offset) out of bounds for size=\(bytes.count)"
        )
        return (UInt16(bytes[offset]) << 8) | UInt16(bytes[offset + 1])
    }

    /// 读 4 字节大端无符号，对应 byteArrayToInt。
    static func u32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        precondition(
            offset >= 0 && offset + 4 <= bytes.count,
            "u32: offset=\(offset) out of bounds for size=\(bytes.count)"
        )
        return (UInt32(bytes[offset]) << 24)
            | (UInt32(bytes[offset + 1]) << 16)
            | (UInt32(bytes[offset + 2]) << 8)
            | UInt32(bytes[offset + 3])
    }

    /// 4 字节大端序序列化，对应 intToByteArray。
    static func intToBytes(_ value: UInt32) -> [UInt8] {
        [
            UInt8((value >> 24) & 0xFF),
            UInt8((value >> 16) & 0xFF),
            UInt8((value >> 8) & 0xFF),
            UInt8(value & 0xFF),
        ]
    }

    /// 2 字节大端序序列化，对应 shortToByteArray（Kotlin 会校验入参在 0...0xFFFF）。
    static func shortToBytes(_ value: UInt16) -> [UInt8] {
        [UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF)]
    }

    // MARK: - IP 地址

    /// 把 offset 起的 4 字节按点分十进制输出，对应 ipAddressToString。
    static func ipToString(_ bytes: [UInt8], _ offset: Int = 0) -> String {
        precondition(
            offset >= 0 && offset + 4 <= bytes.count,
            "ipToString: offset=\(offset) out of bounds for size=\(bytes.count)"
        )
        return "\(bytes[offset]).\(bytes[offset + 1]).\(bytes[offset + 2]).\(bytes[offset + 3])"
    }

    /// 点分十进制转 4 字节，对应 stringToIpAddress。
    /// Kotlin 对非法输入抛异常、对越界八位裁剪到 0...255；这里非法输入返回 nil，越界同样裁剪。
    static func stringToIp(_ ip: String) -> [UInt8]? {
        let parts = ip.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var result: [UInt8] = []
        result.reserveCapacity(4)
        for part in parts {
            guard let value = Int(part) else { return nil }
            result.append(UInt8(min(max(value, 0), 255)))
        }
        return result
    }

    // MARK: - 校验和

    /// 16 位反码和校验（已含取反），对应 calculateChecksum(bytes, offset, length)。
    /// 逐位与 Kotlin 对齐：按大端成对求和，奇数尾字节左移 8 参与累加，最后折叠高 16 位。
    static func computeChecksum(_ bytes: [UInt8], _ offset: Int, _ length: Int) -> UInt16 {
        var sum: UInt32 = 0
        var i = 0
        while i < length {
            let word: UInt32 = (i + 1 < length)
                ? (UInt32(bytes[offset + i]) << 8) | UInt32(bytes[offset + i + 1])
                : UInt32(bytes[offset + i]) << 8
            sum = sum &+ word
            i += 2
        }
        while (sum >> 16) != 0 {
            sum = (sum & 0xFFFF) + (sum >> 16)
        }
        // Kotlin: (sum.inv() and 0xFFFF)，等价于低 16 位取反
        return UInt16(truncatingIfNeeded: ~sum)
    }

    /// 先把校验和字段清零再计算并写回，对应 updateChecksum。
    static func updateChecksum(
        _ bytes: inout [UInt8],
        checksumOffset: Int,
        dataOffset: Int,
        dataLength: Int
    ) {
        bytes[checksumOffset] = 0
        bytes[checksumOffset + 1] = 0
        let checksum = computeChecksum(bytes, dataOffset, dataLength)
        bytes[checksumOffset] = UInt8((checksum >> 8) & 0xFF)
        bytes[checksumOffset + 1] = UInt8(checksum & 0xFF)
    }
}
