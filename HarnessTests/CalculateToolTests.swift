import XCTest
#if canImport(KeelHarness)
@testable import KeelHarness
#else
@testable import KeelMobile
#endif

final class CalculateToolTests: XCTestCase {
    func testArithmeticPrecedenceFunctionsAndPercentages() throws {
        XCTAssertEqual(try CalculateTool.evaluate("2 + 3 * 4"), 14)
        XCTAssertEqual(try CalculateTool.evaluate("(2 + 3) * 4"), 20)
        XCTAssertEqual(try CalculateTool.evaluate("2 ^ 3 ^ 2"), 512)
        XCTAssertEqual(try CalculateTool.evaluate("-5 + 12"), 7)
        XCTAssertEqual(try CalculateTool.evaluate("15% of 240"), 36)
        XCTAssertEqual(try CalculateTool.evaluate("100 + 25.5%"), 125.5, accuracy: 1e-12)
        XCTAssertEqual(try CalculateTool.evaluate("80 - 20%"), 64, accuracy: 1e-12)
        XCTAssertEqual(try CalculateTool.evaluate("147.80 + 12%"), 165.536, accuracy: 1e-12)
        XCTAssertEqual(try CalculateTool.evaluate("1,250 + 750"), 2000)
        XCTAssertEqual(try CalculateTool.evaluate("sqrt(144) + abs(-8)"), 20)
        XCTAssertEqual(try CalculateTool.evaluate("2(3 + 4)"), 14)
        XCTAssertEqual(try CalculateTool.evaluate("0.1 + 0.2"), 0.3, accuracy: 1e-12)
        XCTAssertEqual(try CalculateTool.execute(["expression": "0.1 + 0.2"]), "0.1 + 0.2 = 0.3")
        XCTAssertEqual(
            try CalculateTool.execute(["expression": "999999999999999 * 999999999999999"]),
            "999999999999999 * 999999999999999 = 999999999999998000000000000001"
        )
    }

    func testUnitConversionsAcrossDimensions() throws {
        XCTAssertEqual(try CalculateTool.execute(["value": "20", "from": "C", "to": "F"]), "20 °C = 68 °F")
        XCTAssertEqual(try CalculateTool.execute(["value": "32", "from": "fahrenheit", "to": "celsius"]), "32 °F = 0 °C")
        XCTAssertEqual(try CalculateTool.execute(["value": "0", "from": "C", "to": "K"]), "0 °C = 273.15 K")
        XCTAssertEqual(try CalculateTool.execute(["value": "5", "from": "km", "to": "m"]), "5 km = 5000 m")
        XCTAssertEqual(try CalculateTool.execute(["value": "10", "from": "kg", "to": "g"]), "10 kg = 10000 g")
        XCTAssertEqual(try CalculateTool.execute(["value": "2", "from": "h", "to": "min"]), "2 h = 120 min")
        XCTAssertEqual(try CalculateTool.execute(["value": "1", "from": "GiB", "to": "MiB"]), "1 GiB = 1024 MiB")
        XCTAssertEqual(try CalculateTool.execute(["expression": "100 + 50", "from": "cm", "to": "m"]), "150 cm = 1.5 m")
    }

    func testRejectsInvalidExpressionsDivisionByZeroAndIncompatibleUnits() {
        XCTAssertThrowsError(try CalculateTool.evaluate("1 / 0")) {
            XCTAssertEqual($0 as? CalculateTool.Problem, .divisionByZero)
        }
        XCTAssertThrowsError(try CalculateTool.evaluate("sqrt(-1)")) {
            XCTAssertEqual($0 as? CalculateTool.Problem, .mathDomain)
        }
        XCTAssertThrowsError(try CalculateTool.evaluate(String(repeating: "(", count: 40) + "1" + String(repeating: ")", count: 40))) {
            if case .syntax = ($0 as? CalculateTool.Problem) { } else { XCTFail("Expected syntax error") }
        }
        XCTAssertThrowsError(try CalculateTool.execute(["value": "10", "from": "km", "to": "kg"])) {
            XCTAssertEqual($0 as? CalculateTool.Problem, .incompatibleUnits("km", "kg"))
        }
        XCTAssertThrowsError(try CalculateTool.execute(["value": "10", "from": "furlongs", "to": "m"])) {
            XCTAssertEqual($0 as? CalculateTool.Problem, .unknownUnit("furlongs"))
        }
        XCTAssertThrowsError(try CalculateTool.execute(["foo": "bar"])) {
            XCTAssertEqual($0 as? CalculateTool.Problem, .badArguments)
        }
    }

    func testSchemaRegistryChatModeAndMentionDetection() throws {
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(CalculateTool.tool.utf8)) as? [String: Any])
        let function = try XCTUnwrap(object["function"] as? [String: Any])
        XCTAssertEqual(function["name"] as? String, CalculateTool.name)
        XCTAssertTrue(ToolRegistry.isAllowedToolName(CalculateTool.name))
        XCTAssertEqual(ToolRegistry.category(for: CalculateTool.name), .compute)
        XCTAssertEqual(ToolRegistry.safety(for: CalculateTool.name), .readOnly)
        XCTAssertEqual(TurnTaint.effect(ofTool: CalculateTool.name), TurnTaint())
        XCTAssertTrue(ChatMode.chat.offers(CalculateTool.name))
        XCTAssertTrue(CalculateTool.isMentioned(in: "Convert 25 celsius to fahrenheit"))
        XCTAssertTrue(CalculateTool.isMentioned(in: "What is 18 * 24?"))
        XCTAssertFalse(CalculateTool.isMentioned(in: "Rewrite this email to be friendlier."))
        XCTAssertTrue(AgentPrompt.local(mode: .chat, calculate: true, hasFiles: false, hasLink: false).contains(#""name":"calculate""#))
    }

    func testFunctionArgumentsNestedDepthAndPercentEdgeCases() throws {
        XCTAssertEqual(try CalculateTool.evaluate("min(5,100)"), 5)
        XCTAssertEqual(try CalculateTool.evaluate("max(5,100)"), 100)
        XCTAssertEqual(try CalculateTool.evaluate("pow(2,10)"), 1024)
        XCTAssertEqual(try CalculateTool.evaluate("min(1.5,100)"), 1.5)
        XCTAssertEqual(try CalculateTool.evaluate("1,000 + 2,500"), 3500)
        XCTAssertEqual(try CalculateTool.evaluate("50% + 25%"), 0.75, accuracy: 1e-9)
        XCTAssertEqual(try CalculateTool.evaluate("100 + 20%"), 120, accuracy: 1e-9)
        XCTAssertEqual(try CalculateTool.evaluate("round(sqrt(abs(sin(cos(tan(1))))))"), 0)
        XCTAssertEqual(try CalculateTool.evaluate("-2^2"), -4, accuracy: 1e-12)
        XCTAssertEqual(try CalculateTool.evaluate("(-2)^2"), 4, accuracy: 1e-12)
        XCTAssertEqual(try CalculateTool.evaluate("2^-3"), 0.125, accuracy: 1e-12)
        XCTAssertEqual(try CalculateTool.evaluate("-2^3^2"), -512, accuracy: 1e-12)
        XCTAssertEqual(CalculateTool.formatNumber(1e-12).lowercased(), "1e-12")
    }
}
