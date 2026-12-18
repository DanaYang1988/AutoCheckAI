import CryptoKit
import Foundation

/// SHA-256 hex（非隔离纯函数——ZIP 复核等非 MainActor 上下文使用；
/// CollectionImageStore.sha256Hex 为 MainActor 变体，内部委托本函数）。
enum SHA256Util {
    static func hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

/// CRC32（表驱动，IEEE 802.3 多项式 0xEDB88320）。
/// 纯 Swift 实现——系统无公开原生 ZIP API，STORED 模式无需压缩算法，
/// JPEG/CSV/JSON 本身已压缩，体积代价 ≈ 0，因此不引入第三方依赖。
enum CRC32 {
    static let table: [UInt32] = {
        (0..<256).map { index in
            var crc = UInt32(index)
            for _ in 0..<8 {
                crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xEDB8_8320 : crc >> 1
            }
            return crc
        }
    }()

    static func checksum(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc = table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
        }
        return crc ^ 0xFFFF_FFFF
    }
}

/// 纯 Swift 最小 ZIP 写入器（STORED 模式，无压缩）。
/// 文件名以 UTF-8 编码（通用标志位 0x0800）；时间戳固定 2000-01-01（输出确定性，可字节级测试）。
enum MinimalZIPWriter {
    struct Entry {
        var name: String
        var data: Data
    }

    private static func appendUInt16(_ value: UInt16, to output: inout Data) {
        output.append(UInt8(value & 0xFF))
        output.append(UInt8(value >> 8))
    }

    private static func appendUInt32(_ value: UInt32, to output: inout Data) {
        output.append(UInt8(value & 0xFF))
        output.append(UInt8((value >> 8) & 0xFF))
        output.append(UInt8((value >> 16) & 0xFF))
        output.append(UInt8((value >> 24) & 0xFF))
    }

    static func archive(entries: [Entry]) -> Data {
        var output = Data()
        var centralDirectory = Data()
        var offset: UInt32 = 0

        // 固定 DOS 时间：2000-01-01 00:00:00（date = (2000-1980)<<9 | 1<<5 | 1 = 0x2821, time = 0）
        let dosDate: UInt16 = 0x2821
        let dosTime: UInt16 = 0
        // 通用标志位：0x0800 = 文件名 UTF-8
        let flags: UInt16 = 0x0800
        let method: UInt16 = 0 // STORED

        for entry in entries {
            let nameData = Data(entry.name.utf8)
            let crc = CRC32.checksum(entry.data)
            let size = UInt32(entry.data.count)
            let localHeaderStart = offset

            // 本地文件头（sig 0x04034B50）
            appendUInt32(0x0403_4B50, to: &output)
            appendUInt16(20, to: &output)          // version needed
            appendUInt16(flags, to: &output)
            appendUInt16(method, to: &output)
            appendUInt16(dosTime, to: &output)
            appendUInt16(dosDate, to: &output)
            appendUInt32(crc, to: &output)
            appendUInt32(size, to: &output)        // compressed size == uncompressed（STORED）
            appendUInt32(size, to: &output)
            appendUInt16(UInt16(nameData.count), to: &output)
            appendUInt16(0, to: &output)           // extra len
            output.append(nameData)
            output.append(entry.data)

            // 中央目录（sig 0x02014B50）
            appendUInt32(0x0201_4B50, to: &centralDirectory)
            appendUInt16(20, to: &centralDirectory)      // version made by
            appendUInt16(20, to: &centralDirectory)      // version needed
            appendUInt16(flags, to: &centralDirectory)
            appendUInt16(method, to: &centralDirectory)
            appendUInt16(dosTime, to: &centralDirectory)
            appendUInt16(dosDate, to: &centralDirectory)
            appendUInt32(crc, to: &centralDirectory)
            appendUInt32(size, to: &centralDirectory)
            appendUInt32(size, to: &centralDirectory)
            appendUInt16(UInt16(nameData.count), to: &centralDirectory)
            appendUInt16(0, to: &centralDirectory)       // extra
            appendUInt16(0, to: &centralDirectory)       // comment
            appendUInt16(0, to: &centralDirectory)       // disk
            appendUInt16(0, to: &centralDirectory)       // internal attrs
            appendUInt32(0, to: &centralDirectory)       // external attrs
            appendUInt32(localHeaderStart, to: &centralDirectory)
            centralDirectory.append(nameData)

            offset = UInt32(output.count)
        }

        let cdOffset = UInt32(output.count)
        output.append(centralDirectory)

        // EOCD（sig 0x06054B50）
        appendUInt32(0x0605_4B50, to: &output)
        appendUInt16(0, to: &output)               // disk
        appendUInt16(0, to: &output)               // cd disk
        appendUInt16(UInt16(entries.count), to: &output)
        appendUInt16(UInt16(entries.count), to: &output)
        appendUInt32(UInt32(centralDirectory.count), to: &output)
        appendUInt32(cdOffset, to: &output)
        appendUInt16(0, to: &output)               // comment len

        return output
    }
}

/// ZIP 读取与逐文件复核（导出后验证用）。
enum MinimalZIPReader {
    enum ZIPError: Error, Equatable {
        case notAZIP
        case corrupt(String)
    }

    struct ReadEntry: Equatable {
        var name: String
        var crc32: UInt32
        var size: Int
        var data: Data
    }

    private static func u16(_ data: Data, _ offset: Int) -> UInt16 {
        UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    private static func u32(_ data: Data, _ offset: Int) -> UInt32 {
        UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }

    /// 解析全部条目（EOCD → 中央目录 → 本地头 → 数据）。
    static func readEntries(from zipData: Data) throws -> [ReadEntry] {
        let bytes = [UInt8](zipData)
        // 从尾部扫描 EOCD 签名
        guard bytes.count >= 22 else { throw ZIPError.notAZIP }
        var eocdOffset = -1
        var search = bytes.count - 22
        while search >= 0 {
            if bytes[search] == 0x50, bytes[search + 1] == 0x4B,
               bytes[search + 2] == 0x05, bytes[search + 3] == 0x06 {
                eocdOffset = search
                break
            }
            search -= 1
        }
        guard eocdOffset >= 0 else { throw ZIPError.notAZIP }

        let entryCount = Int(u16(zipData, eocdOffset + 10))
        let cdSize = Int(u32(zipData, eocdOffset + 12))
        let cdOffset = Int(u32(zipData, eocdOffset + 16))
        guard entryCount > 0, cdOffset + cdSize <= bytes.count else {
            throw ZIPError.corrupt("中央目录越界")
        }

        var entries: [ReadEntry] = []
        var cursor = cdOffset
        for _ in 0..<entryCount {
            guard u32(zipData, cursor) == 0x0201_4B50 else {
                throw ZIPError.corrupt("中央目录签名错误 @\(cursor)")
            }
            let crc = u32(zipData, cursor + 16)
            let size = Int(u32(zipData, cursor + 24)) // compressed size（STORED == uncompressed）
            let nameLen = Int(u16(zipData, cursor + 28))
            let extraLen = Int(u16(zipData, cursor + 30))
            let commentLen = Int(u16(zipData, cursor + 32))
            let localOffset = Int(u32(zipData, cursor + 42))
            let nameStart = cursor + 46
            guard let name = String(bytes: zipData[nameStart..<(nameStart + nameLen)], encoding: .utf8) else {
                throw ZIPError.corrupt("文件名非 UTF-8")
            }
            // 本地头：sig(4)+版本(2)+flags(2)+方法(2)+时间(2)+日期(2)+crc(4)+cs(4)+us(4)+nl(2)+el(2) = 30 + name
            guard u32(zipData, localOffset) == 0x0403_4B50 else {
                throw ZIPError.corrupt("本地头签名错误 @\(localOffset)")
            }
            let localNameLen = Int(u16(zipData, localOffset + 26))
            let localExtraLen = Int(u16(zipData, localOffset + 28))
            let dataStart = localOffset + 30 + localNameLen + localExtraLen
            guard dataStart + size <= bytes.count else {
                throw ZIPError.corrupt("条目数据越界：\(name)")
            }
            let data = Data(zipData[dataStart..<(dataStart + size)])
            entries.append(ReadEntry(name: name, crc32: crc, size: size, data: data))
            cursor += 46 + nameLen + extraLen + commentLen
        }
        return entries
    }

    /// 逐文件复核：名称/大小/CRC32/SHA-256 与期望值对比，返回失败描述（空 = 全部通过）。
    static func verify(
        _ zipData: Data,
        against expected: [(name: String, sha256Hex: String, size: Int)]
    ) -> [String] {
        var failures: [String] = []
        do {
            let entries = try readEntries(from: zipData)
            let entryMap = Dictionary(uniqueKeysWithValues: entries.map { ($0.name, $0) })
            if entryMap.count != entries.count {
                failures.append("ZIP 内存在重复文件名")
            }
            for expectation in expected {
                guard let entry = entryMap[expectation.name] else {
                    failures.append("缺失条目：\(expectation.name)")
                    continue
                }
                if entry.size != expectation.size {
                    failures.append("大小不匹配：\(expectation.name) 期望 \(expectation.size) 实际 \(entry.size)")
                }
                if CRC32.checksum(entry.data) != entry.crc32 {
                    failures.append("CRC32 不匹配：\(expectation.name)")
                }
                if CollectionImageStore.sha256Hex(entry.data) != expectation.sha256Hex {
                    failures.append("SHA-256 不匹配：\(expectation.name)")
                }
            }
            if entries.count != expected.count {
                failures.append("条目数量不匹配：ZIP \(entries.count) vs 清单 \(expected.count)")
            }
        } catch {
            failures.append("ZIP 解析失败：\(error)")
        }
        return failures
    }
}
