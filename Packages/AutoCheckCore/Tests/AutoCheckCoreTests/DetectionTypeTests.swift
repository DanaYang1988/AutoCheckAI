import Foundation
import Testing
@testable import AutoCheckCore

struct DetectionTypeTests {
    private let part = PartID("BJ7-HINGE-FR-L")

    // MARK: - PartID

    @Test func partIDRawRepresentableRoundTrip() {
        #expect(PartID(rawValue: "X").rawValue == "X")
        #expect(PartID("X") == PartID("X"))
        #expect(PartID("X") != PartID("Y"))
    }

    @Test func partIDIsCodable() throws {
        let encoded = try JSONEncoder().encode(part)
        let decoded = try JSONDecoder().decode(PartID.self, from: encoded)
        #expect(decoded == part)
    }

    // MARK: - 置信度钳制

    @Test func detectionConfidenceClampedToUnitRange() {
        let over = PartDetection(partID: part, confidence: 1.5, box: .init(x: 0, y: 0, width: 0.1, height: 0.1), modelVersion: "t")
        let under = PartDetection(partID: part, confidence: -0.5, box: .init(x: 0, y: 0, width: 0.1, height: 0.1), modelVersion: "t")
        #expect(over.confidence == 1.0)
        #expect(under.confidence == 0.0)
    }

    @Test func candidateConfidenceClamped() {
        let c = DetectionCandidate(partID: part, confidence: 2.0)
        #expect(c.confidence == 1.0)
    }

    @Test func detectionKeepsValidConfidence() {
        let d = PartDetection(partID: part, confidence: 0.92, box: .init(x: 0, y: 0, width: 0.1, height: 0.1), modelVersion: "t")
        #expect(d.confidence == 0.92)
    }

    // MARK: - 序列化

    @Test func detectionRoundTripsThroughJSON() throws {
        let d = PartDetection(
            partID: part,
            confidence: 0.95,
            box: BoundingBox(x: 0.1, y: 0.2, width: 0.3, height: 0.4),
            candidates: [DetectionCandidate(partID: part, confidence: 0.95)],
            occlusion: .visible,
            orientation: Orientation(rollDegrees: 90, isFlipped: false),
            modelVersion: "demo-scripted-1.0.0"
        )
        let data = try JSONEncoder().encode(d)
        let decoded = try JSONDecoder().decode(PartDetection.self, from: data)
        #expect(decoded == d)
        #expect(decoded.orientation?.rollDegrees == 90)
    }

    @Test func batchCarriesDemoFlagThroughJSON() throws {
        let batch = DetectionBatch(detections: [], modelVersion: "demo-scripted-1.0.0", isDemo: true)
        let data = try JSONEncoder().encode(batch)
        let decoded = try JSONDecoder().decode(DetectionBatch.self, from: data)
        #expect(decoded.isDemo)
        #expect(decoded.modelVersion.hasPrefix("demo-"))
    }

    // MARK: - 像素抽象

    @Test func grayImageBufferAccess() {
        var data = [UInt8](repeating: 0, count: 4)
        data[3] = 200 // (1,1)
        let img = GrayImageBuffer(width: 2, height: 2, data: data)
        #expect(img.luminance(x: 0, y: 0) == 0)
        #expect(img.luminance(x: 1, y: 1) == 200)
        #expect(img.width == 2 && img.height == 2)
    }

    @Test func grayImageBufferFill() {
        let img = GrayImageBuffer(width: 3, height: 2, fill: 128)
        #expect(img.luminance(x: 2, y: 1) == 128)
    }
}
