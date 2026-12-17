import Foundation
import Testing
@testable import AutoCheckCore

/// 记录序列化：版本化信封往返、前向兼容、isDemo 留痕。
struct RecordSerializationTests {
    private func sampleResult() -> InspectionResult {
        InspectionResult(
            inspectionID: UUID(uuidString: "11111111-2222-3333-4444-555555555555")!,
            verdict: .ng,
            issues: [
                InspectionIssue(kind: .missing, partID: PartID("BJ7-HINGE-L"), severity: .error),
                InspectionIssue(kind: .lowConfidence, partID: PartID("BJ7-SENSOR"), severity: .warning)
            ],
            counts: ["BJ7-HINGE-R": 1, "BJ7-CLIP": 2],
            detections: [
                TestFixtures.detection(
                    TestFixtures.hingeR,
                    box: BoundingBox(x: 0.65, y: 0.3, width: 0.2, height: 0.2)
                )
            ],
            vehicleModelCode: "BJ7",
            ruleSetVersion: "1.0.0",
            modelVersion: "demo-scripted-1.0.0",
            isDemo: true,
            inspectedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
    }

    @Test func envelopeRoundTripsExactly() throws {
        let envelope = InspectionRecordEnvelope(
            imageQuality: QualityDecision(
                verdict: .pass,
                failedMetrics: [],
                metrics: ImageQualityMetrics(laplacianVariance: 120, meanBrightness: 100, clippedPixelRatio: 0.01)
            ),
            result: sampleResult()
        )
        let data = try InspectionRecordEnvelope.encode(envelope)
        let decoded = try InspectionRecordEnvelope.decode(data)
        #expect(decoded == envelope)
        #expect(decoded.schemaVersion == InspectionRecordEnvelope.currentSchemaVersion)
    }

    @Test func envelopeWithoutQualityRoundTrips() throws {
        let envelope = InspectionRecordEnvelope(result: sampleResult())
        let decoded = try InspectionRecordEnvelope.decode(InspectionRecordEnvelope.encode(envelope))
        #expect(decoded.imageQuality == nil)
        #expect(decoded.result == envelope.result)
    }

    @Test func unknownExtraFieldsAreTolerated() throws {
        // 模拟未来版本新增字段：旧 App 解码不应失败
        var envelope = InspectionRecordEnvelope(result: sampleResult())
        envelope.schemaVersion = InspectionRecordEnvelope.currentSchemaVersion
        var object = try JSONSerialization.jsonObject(with: InspectionRecordEnvelope.encode(envelope)) as! [String: Any]
        object["futureField"] = "anything"
        object["result2"] = ["nested": 42]
        let data = try JSONSerialization.data(withJSONObject: object)
        let decoded = try InspectionRecordEnvelope.decode(data)
        #expect(decoded.result == envelope.result)
    }

    @Test func newerSchemaVersionIsBestEffortDecoded() throws {
        var envelope = InspectionRecordEnvelope(result: sampleResult())
        envelope.schemaVersion = 999 // 未来版本
        let data = try InspectionRecordEnvelope.encode(envelope)
        let decoded = try InspectionRecordEnvelope.decode(data)
        #expect(decoded.result == envelope.result)
    }

    @Test func demoFlagSurvivesPersistence() throws {
        let envelope = InspectionRecordEnvelope(result: sampleResult())
        let decoded = try InspectionRecordEnvelope.decode(InspectionRecordEnvelope.encode(envelope))
        #expect(decoded.result.isDemo)
        #expect(decoded.result.modelVersion.hasPrefix("demo-"))
    }

    @Test func partIDEncodesAsPlainString() throws {
        // PartID 自定义 Codable：JSON 中应为纯字符串而非对象
        let data = try JSONEncoder().encode(PartID("BJ7-HINGE-L"))
        let string = String(data: data, encoding: .utf8)!
        #expect(string == "\"BJ7-HINGE-L\"")
    }
}
