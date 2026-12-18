import CoreML
import Foundation

/// 模型输出解析（纯函数，CI 可测）。
/// 输出格式规范见 Docs/ai-training-pipeline.md 第 4 节——训练导出时必须严格匹配，
/// 不匹配时抛 invalidOutput，绝不猜测。
/// 异常防护：NaN/Inf/负尺寸/越界类别/概率和异常/空输出全部有明确行为（拒绝或空结果）。
enum AIOutputParser {
    /// 数值有限性检查（NaN/Inf 一律拒绝，防止污染规则引擎几何计算）
    private static func requireFinite(_ values: [Double], context: String) throws {
        for value in values where !value.isFinite {
            throw AIInferenceError.invalidOutput("\(context) 含 NaN/Inf 异常值")
        }
    }
    /// NMS 输出解析（契约 v1 + v2，两种均为文档化格式，按形状分派，绝不猜测）：
    /// - v1 [N, 7]：每行 [cx, cy, w, h, confidence, classIndex, 1]（ultralytics Core ML 内置 NMS；
    ///   末位恒 1 占位）
    /// - v2 [N, 6]：每行 [cx, cy, w, h, confidence, classIndex]（ONNX End2End NMS → Core ML 转换）
    /// - cx/cy/w/h 归一化 [0,1]，左上原点（YOLO 约定，与 Core BoundingBox 一致）
    static func parseNMSDetections(
        array: MLMultiArray,
        classNames: [String],
        minConfidence: Double = 0.25
    ) throws -> [(className: String, confidence: Double, box: CGRect)] {
        guard array.shape.count == 2 else {
            throw AIInferenceError.invalidOutput("检测输出应为二维 [N, 6] 或 [N, 7]，实际 \(array.shape)")
        }
        let columns = array.shape[1].intValue
        guard columns == 6 || columns == 7 else {
            throw AIInferenceError.invalidOutput("检测输出列数应为 6（契约 v2）或 7（契约 v1），实际 \(columns)")
        }
        var results: [(String, Double, CGRect)] = []
        let count = array.shape[0].intValue
        for i in 0..<count {
            let cx = array[[i, 0] as [NSNumber]].doubleValue
            let cy = array[[i, 1] as [NSNumber]].doubleValue
            let w = array[[i, 2] as [NSNumber]].doubleValue
            let h = array[[i, 3] as [NSNumber]].doubleValue
            let confidence = array[[i, 4] as [NSNumber]].doubleValue
            let classIndexValue = array[[i, 5] as [NSNumber]].doubleValue
            try requireFinite([cx, cy, w, h, confidence, classIndexValue], context: "检测输出第 \(i) 行")
            guard w >= 0, h >= 0 else {
                throw AIInferenceError.invalidOutput("检测输出第 \(i) 行宽高为负（\(w), \(h)）")
            }
            guard confidence >= minConfidence else { continue }
            let classIndex = Int(classIndexValue)
            guard classIndex >= 0 && classIndex < classNames.count else {
                throw AIInferenceError.invalidOutput("类别索引 \(classIndex) 超出标签表（\(classNames.count) 类）")
            }
            let box = CGRect(
                x: cx - w / 2,
                y: cy - h / 2,
                width: w,
                height: h
            )
            results.append((classNames[classIndex], confidence, box))
        }
        return results
    }

    /// 细分类输出解析：softmax 概率 [1, C]（模型已做 softmax），返回按置信度降序的候选。
    static func parseSoftmaxCandidates(
        array: MLMultiArray,
        classNames: [String],
        minConfidence: Double = 0.01
    ) throws -> [AICandidate] {
        guard array.shape.count == 2, array.shape[1].intValue == classNames.count else {
            throw AIInferenceError.invalidOutput("分类输出形状应为 [1, C=\(classNames.count)]，实际 \(array.shape)")
        }
        var candidates: [AICandidate] = []
        var sum = 0.0
        for i in 0..<classNames.count {
            let value = array[[0, i] as [NSNumber]].doubleValue
            try requireFinite([value], context: "分类输出第 \(i) 项")
            sum += value
            if value >= minConfidence {
                candidates.append(AICandidate(className: classNames[i], confidence: value))
            }
        }
        // softmax 概率和应 ≈ 1，偏差过大说明输出不是概率分布（模型/解析错位）
        guard abs(sum - 1.0) < 0.1 else {
            throw AIInferenceError.invalidOutput("分类概率和为 \(sum)，不是有效 softmax 分布")
        }
        return candidates.sorted { $0.confidence > $1.confidence }
    }

    /// 特征向量输出解析：[1, D] 浮点向量，L2 归一化后返回（cosine 相似度 = 点积）。
    static func parseEmbedding(array: MLMultiArray, expectedDimension: Int = AIModelCatalog.embeddingDimension) throws -> [Float] {
        guard array.shape.count == 2, array.shape[1].intValue == expectedDimension else {
            throw AIInferenceError.invalidOutput("特征输出形状应为 [1, \(expectedDimension)]，实际 \(array.shape)")
        }
        var vector = [Float](repeating: 0, count: expectedDimension)
        var norm: Float = 0
        for i in 0..<expectedDimension {
            let value = Float(truncating: array[[0, i] as [NSNumber]])
            try requireFinite([Double(value)], context: "特征向量第 \(i) 维")
            vector[i] = value
            norm += value * value
        }
        norm = norm.squareRoot()
        guard norm.isFinite, norm > 0 else {
            throw AIInferenceError.invalidOutput("特征向量全零或数值溢出（模型输出异常）")
        }
        return vector.map { $0 / norm }
    }

    /// 标签覆盖校验：模型自带标签必须覆盖规则集全部零件（否则模型与规则集版本不匹配，
    /// 检测结果无法被规则引擎解释）。unknown 类建议存在但不强制。
    static func verifyLabelCoverage(modelLabels: [String], requiredPartIDs: [String]) throws {
        guard !modelLabels.isEmpty else {
            throw AIInferenceError.invalidOutput("模型标签文件为空")
        }
        let missing = requiredPartIDs.filter { !modelLabels.contains($0) }
        guard missing.isEmpty else {
            throw AIInferenceError.invalidOutput(
                "模型类别表与规则集不一致，缺少：\(missing.joined(separator: "、"))"
            )
        }
    }
}

/// 特征向量检索（cosine 相似度 = 归一化向量点积）。
enum AIEmbeddingSearch {
    /// 从候选向量库中检索最相似条目（返回索引与相似度，降序）。
    static func nearestMatches(
        query: [Float],
        gallery: [[Float]],
        topK: Int = 5
    ) -> [(index: Int, similarity: Double)] {
        var scores: [(Int, Double)] = []
        for (index, candidate) in gallery.enumerated() where candidate.count == query.count {
            var dot: Double = 0
            for i in 0..<query.count {
                dot += Double(query[i]) * Double(candidate[i])
            }
            scores.append((index, dot))
        }
        // 数组元素为无标签元组 (index, similarity)，用位置访问避免歧义
        return scores.sorted { $0.1 > $1.1 }.prefix(topK).map { $0 }
    }
}
