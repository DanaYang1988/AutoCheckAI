import CoreML
import Foundation

/// 模型输出解析（纯函数，CI 可测）。
/// 输出格式规范见 Docs/ai-training-pipeline.md 第 4 节——训练导出时必须严格匹配，
/// 不匹配时抛 invalidOutput，绝不猜测。
enum AIOutputParser {
    /// NMS 输出解析：检测模型输出 [N, 7]
    /// 每行 = [cx, cy, w, h, confidence, classIndex, 1]
    /// - cx/cy/w/h 归一化 [0,1]，左上原点（YOLO 约定，与 Core BoundingBox 一致）
    /// - 最后一位为 NMS 占位（恒 1）
    static func parseNMSDetections(
        array: MLMultiArray,
        classNames: [String],
        minConfidence: Double = 0.25
    ) throws -> [(className: String, confidence: Double, box: CGRect)] {
        guard array.shape.count == 2, array.shape[1].intValue == 7 else {
            throw AIInferenceError.invalidOutput("检测输出形状应为 [N, 7]，实际 \(array.shape)")
        }
        var results: [(String, Double, CGRect)] = []
        let count = array.shape[0].intValue
        for i in 0..<count {
            let cx = array[[i, 0] as [NSNumber]].doubleValue
            let cy = array[[i, 1] as [NSNumber]].doubleValue
            let w = array[[i, 2] as [NSNumber]].doubleValue
            let h = array[[i, 3] as [NSNumber]].doubleValue
            let confidence = array[[i, 4] as [NSNumber]].doubleValue
            let classIndex = array[[i, 5] as [NSNumber]].intValue
            guard confidence >= minConfidence else { continue }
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
        for i in 0..<classNames.count {
            let value = array[[0, i] as [NSNumber]].doubleValue
            if value >= minConfidence {
                candidates.append(AICandidate(className: classNames[i], confidence: value))
            }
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
            vector[i] = value
            norm += value * value
        }
        norm = norm.squareRoot()
        guard norm > 0 else {
            throw AIInferenceError.invalidOutput("特征向量全零（模型输出异常）")
        }
        return vector.map { $0 / norm }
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
        return scores.sorted { $0.similarity > $1.similarity }.prefix(topK).map { $0 }
    }
}
