import Testing
@testable import AutoCheckCore

struct RuleSetValidationTests {
    @Test func validRuleSetPasses() throws {
        try RuleSetValidator.validate(TestFixtures.bj7RuleSet())
    }

    @Test func emptyVersionFails() {
        let ruleSet = AssemblyRuleSet(version: "  ", vehicleModelCode: "BJ7", expectations: [
            PartExpectation(partID: PartID("A"))
        ])
        #expect(throws: RuleSetValidationError.self) {
            try RuleSetValidator.validate(ruleSet)
        }
    }

    @Test func emptyVehicleCodeFails() {
        let ruleSet = AssemblyRuleSet(version: "1.0.0", vehicleModelCode: "", expectations: [
            PartExpectation(partID: PartID("A"))
        ])
        #expect(throws: RuleSetValidationError.self) {
            try RuleSetValidator.validate(ruleSet)
        }
    }

    @Test func emptyExpectationsFail() {
        let ruleSet = AssemblyRuleSet(version: "1.0.0", vehicleModelCode: "BJ7", expectations: [])
        #expect(throws: RuleSetValidationError.self) {
            try RuleSetValidator.validate(ruleSet)
        }
    }

    @Test func duplicatePartIDFails() {
        let ruleSet = AssemblyRuleSet(version: "1.0.0", vehicleModelCode: "BJ7", expectations: [
            PartExpectation(partID: PartID("A")),
            PartExpectation(partID: PartID("A"))
        ])
        #expect(throws: RuleSetValidationError.self) {
            try RuleSetValidator.validate(ruleSet)
        }
    }

    @Test func zeroRequiredCountFails() {
        let ruleSet = AssemblyRuleSet(version: "1.0.0", vehicleModelCode: "BJ7", expectations: [
            PartExpectation(partID: PartID("A"), requiredCount: 0)
        ])
        #expect(throws: RuleSetValidationError.self) {
            try RuleSetValidator.validate(ruleSet)
        }
    }

    @Test func selfInSimilarListFails() {
        let ruleSet = AssemblyRuleSet(version: "1.0.0", vehicleModelCode: "BJ7", expectations: [
            PartExpectation(partID: PartID("A"), similarPartIDs: [PartID("A")])
        ])
        #expect(throws: RuleSetValidationError.self) {
            try RuleSetValidator.validate(ruleSet)
        }
    }

    @Test func nonBidirectionalSimilarListFails() {
        let ruleSet = AssemblyRuleSet(version: "1.0.0", vehicleModelCode: "BJ7", expectations: [
            PartExpectation(partID: PartID("A"), similarPartIDs: [PartID("B")]),
            PartExpectation(partID: PartID("B")) // B 未回指 A
        ])
        #expect(throws: RuleSetValidationError.self) {
            try RuleSetValidator.validate(ruleSet)
        }
    }

    @Test func bidirectionalSimilarListPasses() throws {
        let ruleSet = AssemblyRuleSet(version: "1.0.0", vehicleModelCode: "BJ7", expectations: [
            PartExpectation(partID: PartID("A"), similarPartIDs: [PartID("B")]),
            PartExpectation(partID: PartID("B"), similarPartIDs: [PartID("A")])
        ])
        try RuleSetValidator.validate(ruleSet)
    }

    @Test func similarToPartOutsideRuleSetIsAllowed() throws {
        // 相似件不在本规则集内（如另一车型的零件）无法双向校验 → 允许
        let ruleSet = AssemblyRuleSet(version: "1.0.0", vehicleModelCode: "BJ7", expectations: [
            PartExpectation(partID: PartID("A"), similarPartIDs: [PartID("X-OTHER")])
        ])
        try RuleSetValidator.validate(ruleSet)
    }

    @Test func emptyZoneFails() {
        let ruleSet = AssemblyRuleSet(version: "1.0.0", vehicleModelCode: "BJ7", expectations: [
            PartExpectation(partID: PartID("A"), zone: BoundingBox(x: 0.5, y: 0.5, width: 0, height: 0))
        ])
        #expect(throws: RuleSetValidationError.self) {
            try RuleSetValidator.validate(ruleSet)
        }
    }

    @Test func negativeOrientationToleranceFails() {
        let ruleSet = AssemblyRuleSet(version: "1.0.0", vehicleModelCode: "BJ7", expectations: [
            PartExpectation(partID: PartID("A"), requiresOrientationCheck: true, orientationToleranceDegrees: -1)
        ])
        #expect(throws: RuleSetValidationError.self) {
            try RuleSetValidator.validate(ruleSet)
        }
    }
}
