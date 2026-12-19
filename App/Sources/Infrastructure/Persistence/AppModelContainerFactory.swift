import Foundation
import SwiftData
import os

extension Logger {
    /// App 级统一日志（Xcode 控制台 / Console.app 过滤 subsystem）
    static let app = Logger(subsystem: "com.autocheck.autocheckai", category: "App")
}

/// App 级 SwiftData 容器工厂：磁盘优先，失败降级内存。
///
/// 降级场景（沙箱限制/存储损坏/开发期 schema 迁移失败）下 App 保持可用：
/// - 全部 6 个实体由同一 Schema 定义，磁盘与内存容器完全一致
/// - 种子数据照常导入，全部查询/插入 API 对两种存储透明
/// - 明确记录日志（error 级），并由 UI 提示"数据不会持久保存"（RootTabView 横幅）
/// - 只有磁盘与内存容器都失败才终止（真正不可恢复）
enum AppModelContainerFactory {
    /// 计算属性而非静态存储：Xcode 16 的 Schema 非 Sendable，静态 let 触发并发安全错误；
    /// 每次调用重建（Schema 初始化开销可忽略），两种模式使用完全相同的实体集合。
    static var schema: Schema {
        Schema([
            UserEntity.self,
            VehicleModelEntity.self,
            PartEntity.self,
            RuleSetEntity.self,
            MLModelInfoEntity.self,
            InspectionRecordEntity.self,
            // 阶段三 A：采集数据（与检测记录完全独立）
            PhysicalSampleEntity.self,
            CaptureBatchEntity.self,
            CaptureImageEntity.self,
            // 轮廓比对检测：标准样张
            ReferenceSampleEntity.self
        ])
    }

    struct Result {
        let container: ModelContainer
        /// false = 本次启动为内存降级模式（记录不会持久保存）
        let isPersistent: Bool
    }

    /// 创建容器。
    /// - Parameter diskURL: 测试注入点——正常启动传 nil（默认磁盘位置）；
    ///   测试可传入不可写路径（如根目录）模拟磁盘失败，验证降级路径。
    static func make(diskURL: URL? = nil) -> Result {
        do {
            // print 打点：CI 的 xcodebuild 日志能捕获模拟器 stdout（os.Logger 进统一日志不可见）
            print("[AutoCheckAI] 初始化 SwiftData 磁盘容器…")
            let container: ModelContainer
            if let diskURL {
                container = try ModelContainer(
                    for: schema,
                    configurations: [ModelConfiguration(schema: schema, url: diskURL)]
                )
            } else {
                container = try ModelContainer(for: schema)
            }
            print("[AutoCheckAI] SwiftData 磁盘存储就绪（记录持久保存）")
            Logger.app.info("SwiftData 磁盘存储就绪（记录持久保存）")
            return Result(container: container, isPersistent: true)
        } catch {
            print("[AutoCheckAI] SwiftData 磁盘容器失败：\(error.localizedDescription) → 降级内存容器")
            Logger.app.error("SwiftData 磁盘容器初始化失败，降级为内存存储（本次运行的检测记录不会持久保存）：\(error.localizedDescription, privacy: .public)")
            do {
                let inMemory = try ModelContainer(
                    for: schema,
                    configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
                )
                print("[AutoCheckAI] 内存容器就绪（降级模式）")
                return Result(container: inMemory, isPersistent: false)
            } catch {
                fatalError("SwiftData 磁盘与内存容器均初始化失败：\(error)")
            }
        }
    }
}
