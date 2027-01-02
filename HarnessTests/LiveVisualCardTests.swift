import XCTest
#if canImport(KeelHarness)
@testable import KeelHarness
#else
@testable import KeelMobile
#endif

final class LiveVisualCardTests: XCTestCase {
    // MARK: - Bill Split & Tip

    func testBillSplitProgressiveTyping() throws {
        let step1 = try XCTUnwrap(LiveVisualCard.parse("$184"))
        XCTAssertEqual(step1.headline, "$184")
        XCTAssertEqual(step1.subtitle, "total")
        XCTAssertEqual(step1.note, "Calculated on this device")

        let step2 = try XCTUnwrap(LiveVisualCard.parse("$184 dinner"))
        XCTAssertEqual(step2.headline, "$184")
        XCTAssertEqual(step2.subtitle, "dinner")

        let step3 = try XCTUnwrap(LiveVisualCard.parse("$184 dinner, 4 people"))
        XCTAssertEqual(step3.headline, "$46.00")
        XCTAssertEqual(step3.subtitle, "each")
        XCTAssertEqual(step3.detail, "$184 split 4 ways")

        let step4 = try XCTUnwrap(LiveVisualCard.parse("$184 dinner, 4 people, 20% tip"))
        XCTAssertEqual(step4.headline, "$55.20")
        XCTAssertEqual(step4.subtitle, "each, with the tip")
        XCTAssertEqual(step4.detail, "Total $220.80 · 20% tip ($36.80)")
        if case .billSplit(let split) = step4.kind {
            XCTAssertEqual(split.currencySymbol, "$")
            XCTAssertEqual(split.subtotal, 184.0, accuracy: 0.001)
            XCTAssertEqual(split.people, 4)
            XCTAssertEqual(split.tipPercent, 20.0, accuracy: 0.001)
            XCTAssertEqual(split.perPerson, 55.20, accuracy: 0.001)
            XCTAssertEqual(split.total, 220.80, accuracy: 0.001)
            XCTAssertEqual(split.tipAmount, 36.80, accuracy: 0.001)
        } else {
            XCTFail("Expected billSplit kind")
        }

        let eur = try XCTUnwrap(LiveVisualCard.parse("€80 split 4 ways"))
        XCTAssertEqual(eur.headline, "€20.00")

        let tipFirst = try XCTUnwrap(LiveVisualCard.parse("20% tip on $184"))
        XCTAssertEqual(tipFirst.headline, "$220.80")
        XCTAssertEqual(tipFirst.subtitle, "with 20% tip")

        let jpy = try XCTUnwrap(LiveVisualCard.parse("¥12000, 3 people, 10% tip"))
        XCTAssertEqual(jpy.headline, "¥4,400")
    }

    // MARK: - Math & Unit Conversion

    func testMathMatchesQuickArithmeticContract() throws {
        let card = try XCTUnwrap(LiveVisualCard.parse("What is 17 × 23?"))
        XCTAssertEqual(card.headline, "391")
        XCTAssertEqual(card.answerText, "391")
        XCTAssertEqual(card.note, "Calculated on this device")
        if case .math = card.kind {} else { XCTFail("Expected math kind") }

        let pct = try XCTUnwrap(LiveVisualCard.parse("15% of 240"))
        XCTAssertEqual(pct.headline, "36")
        XCTAssertEqual(pct.note, "Calculated on this device")

        let root = try XCTUnwrap(LiveVisualCard.parse("sqrt(144)"))
        XCTAssertEqual(root.headline, "12")

        // Divide by zero falls back to plain-text QuickArithmetic.
        XCTAssertNil(LiveVisualCard.parse("2 ÷ 0"))
    }

    func testUnitConversions() throws {
        let mass = try XCTUnwrap(LiveVisualCard.parse("180 lbs to kg"))
        XCTAssertEqual(mass.headline, "81.65 kg")
        XCTAssertEqual(mass.subtitle, "180 lb")
        XCTAssertEqual(mass.note, "Calculated on this device")
        if case .unitConversion = mass.kind {} else { XCTFail("Expected unitConversion kind") }

        let temp = try XCTUnwrap(LiveVisualCard.parse("72 F in C"))
        XCTAssertEqual(temp.headline, "22.22 °C")

        let dist = try XCTUnwrap(LiveVisualCard.parse("how many km in 5 miles?"))
        XCTAssertEqual(dist.headline, "8.05 km")
    }

    // MARK: - World Clock

    func testWorldClockLocalAndTokyoRelativeDay() throws {
        // 2026-12-31 19:12:05 UTC -> Helsinki (UTC+2) = 9:12 PM Dec 31, Tokyo (UTC+9) = 4:12 AM Jan 1 (tomorrow, night)
        var utcCal = Calendar(identifier: .gregorian)
        utcCal.timeZone = TimeZone(identifier: "UTC")!
        let fixedNow = try XCTUnwrap(utcCal.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 19, minute: 12, second: 5)))
        let helsinki = try XCTUnwrap(TimeZone(identifier: "Europe/Helsinki"))

        let local = try XCTUnwrap(LiveVisualCard.parse("what time is it", now: fixedNow, localTimeZone: helsinki))
        XCTAssertEqual(local.headline, "9:12 PM")
        XCTAssertEqual(local.subtitle, "where you are")
        XCTAssertEqual(local.note, "Clock on this device")

        let tokyo = try XCTUnwrap(LiveVisualCard.parse("what time is it in tokyo", now: fixedNow, localTimeZone: helsinki))
        XCTAssertEqual(tokyo.headline, "4:12 AM")
        XCTAssertEqual(tokyo.subtitle, "tomorrow, in Tokyo")
        if case .worldClock(let state) = tokyo.kind {
            XCTAssertEqual(state.cityName, "Tokyo")
            XCTAssertEqual(state.timeZoneID, "Asia/Tokyo")
            XCTAssertEqual(state.relativeDay, "tomorrow")
            XCTAssertTrue(state.isNight)
            XCTAssertFalse(state.isTwilight)
            XCTAssertEqual(state.utcOffsetLabel, "UTC+9")
        } else {
            XCTFail("Expected worldClock kind")
        }

        // Dynamic IANA fallback for a city not necessarily spelled out as a primary key.
        let chatham = try XCTUnwrap(LiveVisualCard.parse("time in Azores", now: fixedNow, localTimeZone: helsinki))
        if case .worldClock(let state) = chatham.kind {
            XCTAssertEqual(state.timeZoneID, "Atlantic/Azores")
        } else {
            XCTFail("Expected worldClock kind")
        }
    }

    // MARK: - City Distance

    func testCityDistanceAndCatalogIntegrity() throws {
        let tokyoParis = try XCTUnwrap(LiveVisualCard.parse("how far is tokyo from paris"))
        XCTAssertEqual(tokyoParis.note, "Calculated on this device")
        XCTAssertEqual(tokyoParis.detail, "Tokyo ↔ Paris")
        if case .distance(let d) = tokyoParis.kind {
            XCTAssertEqual(d.kilometers, 9713, accuracy: 20)
            XCTAssertEqual(d.miles, 6035, accuracy: 15)
        } else {
            XCTFail("Expected distance kind")
        }

        let nyc = try XCTUnwrap(LiveVisualCard.parse("distance from nyc to helsinki"))
        XCTAssertEqual(nyc.detail, "New York ↔ Helsinki")

        let short = try XCTUnwrap(LiveVisualCard.parse("turku to tampere distance"))
        XCTAssertEqual(short.detail, "Turku ↔ Tampere")

        // Same city is rejected.
        XCTAssertNil(LiveVisualCard.parse("how far is paris from paris"))

        // Every catalog city has a valid time zone and sane coordinates.
        XCTAssertGreaterThanOrEqual(LiveVisualCities.catalog.count, 130)
        for city in LiveVisualCities.catalog {
            XCTAssertNotNil(TimeZone(identifier: city.timeZoneID), "Invalid timezone for \(city.name): \(city.timeZoneID)")
            XCTAssertTrue(city.latitude.isFinite && (-90...90).contains(city.latitude), city.name)
            XCTAssertTrue(city.longitude.isFinite && (-180...180).contains(city.longitude), city.name)
        }

        // Land mask sanity checks.
        for (name, lat, lon, expected) in [
            ("Tokyo", 35.6762, 139.6503, true),
            ("Paris", 48.8566, 2.3522, true),
            ("New York", 40.7128, -74.0060, true),
            ("Helsinki", 60.1699, 24.9384, true),
            ("Sydney", -33.8688, 151.2093, true),
            ("Mid-Pacific", 0.0, -150.0, false),
            ("Mid-Atlantic", 25.0, -40.0, false),
            ("Indian Ocean", -25.0, 80.0, false),
        ] {
            XCTAssertEqual(LiveVisualCities.isLand(latitude: lat, longitude: lon), expected, name)
        }
    }

    // MARK: - 2D / 3D Function Plot

    func testPlot2D3DAndDiscontinuity() throws {
        let wave2D = try XCTUnwrap(LiveVisualCard.parse("plot sin(x)"))
        XCTAssertEqual(wave2D.note, "Plotted on this device")
        if case .plot(let p) = wave2D.kind {
            XCTAssertFalse(p.is3D)
            XCTAssertEqual(p.gridSize, 121)
            XCTAssertEqual(p.samples.count, 121)
            XCTAssertEqual(p.minValue, -1.0, accuracy: 0.05)
            XCTAssertEqual(p.maxValue, 1.0, accuracy: 0.05)
        } else {
            XCTFail("Expected plot kind")
        }

        let wave3D = try XCTUnwrap(LiveVisualCard.parse("plot sin(x) * cos(y)"))
        if case .plot(let p) = wave3D.kind {
            XCTAssertTrue(p.is3D)
            XCTAssertEqual(p.gridSize, 23)
            XCTAssertEqual(p.samples.count, 529)
        } else {
            XCTFail("Expected 3D plot kind")
        }

        // Discontinuous 1/x must stay JSON-encodable with nil gaps instead of NaN/Inf.
        let recip = try XCTUnwrap(LiveVisualCard.parse("plot 1/x"))
        if case .plot(let p) = recip.kind {
            XCTAssertFalse(p.is3D)
            XCTAssertTrue(p.samples.compactMap({ $0 }).allSatisfy(\.isFinite))
        } else {
            XCTFail("Expected plot kind")
        }
        let encoded = try JSONEncoder().encode(recip)
        let decoded = try JSONDecoder().decode(LiveVisualCard.self, from: encoded)
        XCTAssertEqual(decoded, recip)

        // Incomplete / non-math plot prompts return nil.
        XCTAssertNil(LiveVisualCard.parse("plot sin(x) *"))
        XCTAssertNil(LiveVisualCard.parse("plot my sales"))
        XCTAssertNil(LiveVisualCard.parse("plot sin(x) and explain"))
        XCTAssertNil(LiveVisualCard.parse("plot 42"))
    }

    // MARK: - Color Swatch

    func testColorSwatchModifiersHexAndContrast() throws {
        let base = try XCTUnwrap(LiveVisualCard.parse("sunset orange"))
        XCTAssertEqual(base.headline, "#FF6430")
        XCTAssertEqual(base.note, "Color swatch")

        let darker = try XCTUnwrap(LiveVisualCard.parse("sunset orange, but darker"))
        XCTAssertNotEqual(darker.headline, base.headline)
        if case .color(let baseSwatch) = base.kind, case .color(let darkSwatch) = darker.kind {
            XCTAssertLessThan(darkSwatch.lightness, baseSwatch.lightness)
            XCTAssertEqual(baseSwatch.motif, "sun")
        } else {
            XCTFail("Expected color kind")
        }

        let jade = try XCTUnwrap(LiveVisualCard.parse("#36B394"))
        XCTAssertEqual(jade.headline, "#36B394")
        if case .color(let swatch) = jade.kind {
            XCTAssertEqual(swatch.motif, "wave")
        } else {
            XCTFail("Expected color kind")
        }

        let paper = try XCTUnwrap(LiveVisualCard.parse("keel paper"))
        if case .color(let swatch) = paper.kind {
            XCTAssertTrue(swatch.prefersDarkText)
        } else {
            XCTFail("Expected color kind")
        }

        let cueSingle = try XCTUnwrap(LiveVisualCard.parse("color blue"))
        XCTAssertEqual(cueSingle.headline, "#2563EB")

        let modSingle = try XCTUnwrap(LiveVisualCard.parse("muted green"))
        if case .color(let swatch) = modSingle.kind {
            XCTAssertLessThan(swatch.saturation, 0.5)
        } else {
            XCTFail("Expected color kind")
        }
    }

    // MARK: - False Positives & Guards

    func testFalsePositivesAndBoundsReturnNil() {
        let rejected = [
            "",
            "   ",
            "184",
            "blue",
            "red",
            "orange",
            "green",
            "white",
            "black",
            "orange juice recipe",
            "blue sky photography tips",
            "$184 dinner, write an email to Sarah",
            "split the difference",
            "how far is paris from paris",
            "how far is tokyo from paris by flight time?",
            "what time is dinner tonight",
            "good time",
            "Make a chart: Mon 45, Tue 75",
            "Draw a flowchart: Sketch -> Plan -> Build",
            "Write a short, friendly text saying I'll be 10 minutes late.",
            "Explain why leaves change colour in autumn in two short sentences.",
            "Give me a short packing list for a weekend trip.",
            "summarize this meeting transcript",
            "2 ÷ 0",
            "plot sin(x)\nexplain it",
            String(repeating: "a", count: 181),
            "what is 12 + 34 and then write a poem",
        ]
        for input in rejected {
            XCTAssertNil(LiveVisualCard.parse(input), "Should have rejected: \(input)")
        }
    }

    // MARK: - Particle Engine & Codable Round-Trip

    func testParticleTargetsAndCodableForEveryKind() throws {
        var utcCal = Calendar(identifier: .gregorian)
        utcCal.timeZone = TimeZone(identifier: "UTC")!
        let now = try XCTUnwrap(utcCal.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 19, minute: 12, second: 5)))
        let helsinki = try XCTUnwrap(TimeZone(identifier: "Europe/Helsinki"))

        let samples: [LiveVisualCard] = [
            try XCTUnwrap(LiveVisualCard.parse("$184 dinner, 4 people, 20% tip")),
            try XCTUnwrap(LiveVisualCard.parse("What is 17 × 23?")),
            try XCTUnwrap(LiveVisualCard.parse("180 lbs to kg")),
            try XCTUnwrap(LiveVisualCard.parse("what time is it in tokyo", now: now, localTimeZone: helsinki)),
            try XCTUnwrap(LiveVisualCard.parse("how far is tokyo from paris")),
            try XCTUnwrap(LiveVisualCard.parse("plot sin(x) * cos(y)")),
            try XCTUnwrap(LiveVisualCard.parse("plot 1/x")),
            try XCTUnwrap(LiveVisualCard.parse("sunset orange, but darker")),
        ]

        let targetCount = 480
        for card in samples {
            // Codable round-trip
            let data = try JSONEncoder().encode(card)
            let roundTripped = try JSONDecoder().decode(LiveVisualCard.self, from: data)
            XCTAssertEqual(roundTripped, card)

            // Particle bounds
            let particles = LiveVisualParticles.targets(for: card, count: targetCount, isDarkMode: false)
            XCTAssertEqual(particles.count, targetCount)
            for p in particles {
                XCTAssertTrue(p.x.isFinite && p.y.isFinite && p.z.isFinite)
                XCTAssertTrue(p.radius.isFinite && p.radius >= 0.6 && p.radius <= 6.0)
                XCTAssertTrue((0...1).contains(p.r))
                XCTAssertTrue((0...1).contains(p.g))
                XCTAssertTrue((0...1).contains(p.b))
                XCTAssertTrue((0...1).contains(p.a))
            }
        }

        // Semantic particle assertions
        let billParticles = LiveVisualParticles.targets(for: samples[0], count: targetCount)
        let rustCount = billParticles.filter { $0.r > 0.7 && $0.b < 0.35 }.count
        let jadeCount = billParticles.filter { $0.g > 0.5 && $0.r < 0.4 }.count
        XCTAssertGreaterThan(rustCount, 20)
        XCTAssertGreaterThan(jadeCount, 200)

        let clockParticles = LiveVisualParticles.targets(for: samples[3], count: targetCount)
        XCTAssertTrue(clockParticles.contains { $0.motion == 2 })

        let distanceParticles = LiveVisualParticles.targets(for: samples[4], count: targetCount)
        XCTAssertTrue(distanceParticles.contains { $0.motion == 4 })
    }

    // MARK: - PR #307 Review Regression Tests

    func testAmbiguousDatesPhrasesAndPhoneNumbersRejected() {
        let rejected = [
            "2027-01-01",
            "2027/01/01",
            "01-02-2027",
            "2027-01",
            "2 of 5",
            "+358401234567",
            "+1 555 123 4567",
            "+1-555-123-4567",
            "555-1234",
            "+42",
            "-42",
        ]
        for input in rejected {
            XCTAssertNil(LiveVisualCard.parse(input), "Should have rejected ambiguous input: \(input)")
        }
        // Explicit math still works.
        XCTAssertEqual(LiveVisualCard.parse("15% of 240")?.headline, "36")
        XCTAssertEqual(LiveVisualCard.parse("-2^2")?.headline, "-4")
        XCTAssertEqual(LiveVisualCard.parse("(-2)^2")?.headline, "4")
        XCTAssertEqual(LiveVisualCard.parse("2^-3")?.headline, "0.125")
        XCTAssertEqual(LiveVisualCard.parse("100-50")?.headline, "50")
    }

    func testSmallUnitConversionsPreservePrecision() throws {
        let gToKg = try XCTUnwrap(LiveVisualCard.parse("1 g to kg"))
        XCTAssertEqual(gToKg.headline, "0.001 kg")
        XCTAssertEqual(gToKg.subtitle, "1 g")

        let mToKm = try XCTUnwrap(LiveVisualCard.parse("1 m to km"))
        XCTAssertEqual(mToKm.headline, "0.001 km")
        XCTAssertEqual(mToKm.subtitle, "1 m")

        let kgToG = try XCTUnwrap(LiveVisualCard.parse("0.001 kg to g"))
        XCTAssertEqual(kgToG.headline, "1 g")
        XCTAssertEqual(kgToG.subtitle, "0.001 kg")

        let gToLb = try XCTUnwrap(LiveVisualCard.parse("1 g to lb"))
        XCTAssertEqual(gToLb.headline, "0.002205 lb")
    }

    func testBillSplitDecimalCommasAndTipDecimals() throws {
        // Never interpret decimal comma as 50 people.
        XCTAssertNil(LiveVisualCard.parse("split €12,50"))

        let decimalComma = try XCTUnwrap(LiveVisualCard.parse("€12,50"))
        XCTAssertEqual(decimalComma.headline, "€12.50")

        let splitComma = try XCTUnwrap(LiveVisualCard.parse("split €12,50 between 2"))
        XCTAssertEqual(splitComma.headline, "€6.25")
        XCTAssertEqual(splitComma.subtitle, "each")

        let tipTwoDecimals = try XCTUnwrap(LiveVisualCard.parse("$100, 8.25% tip"))
        XCTAssertEqual(tipTwoDecimals.headline, "$108.25")
        XCTAssertEqual(tipTwoDecimals.subtitle, "with 8.25% tip")
        XCTAssertEqual(tipTwoDecimals.detail, "$100 + $8.25 tip")
    }

    func testPlotPrecedenceUnclippedShiftsAndAxisProjection() throws {
        let negSquare = try XCTUnwrap(LiveVisualCard.parse("plot -x^2"))
        let posSquare = try XCTUnwrap(LiveVisualCard.parse("plot x^2"))
        let parenSquare = try XCTUnwrap(LiveVisualCard.parse("plot (-x)^2"))
        if case .plot(let pNeg) = negSquare.kind,
           case .plot(let pPos) = posSquare.kind,
           case .plot(let pPar) = parenSquare.kind {
            XCTAssertNotEqual(pNeg.samples, pPos.samples)
            XCTAssertEqual(pPar.samples, pPos.samples)
            let negFirst = try XCTUnwrap(pNeg.samples.first.flatMap { $0 })
            let posFirst = try XCTUnwrap(pPos.samples.first.flatMap { $0 })
            XCTAssertEqual(negFirst, -posFirst, accuracy: 1e-9)
        } else {
            XCTFail("Expected plot kinds")
        }

        let recipSq = try XCTUnwrap(LiveVisualCard.parse("plot x^-2"))
        if case .plot(let p) = recipSq.kind {
            XCTAssertTrue(p.samples.compactMap({ $0 }).allSatisfy { $0 >= 0 })
        } else {
            XCTFail("Expected plot kind")
        }

        let shifted2D = try XCTUnwrap(LiveVisualCard.parse("plot x + 20"))
        if case .plot(let p) = shifted2D.kind {
            XCTAssertEqual(p.minValue, 16.0, accuracy: 0.01)
            XCTAssertEqual(p.maxValue, 24.0, accuracy: 0.01)
            XCTAssertEqual(p.samples.compactMap({ $0 }).count, 121)
            // Horizontal zero axis is outside [16, 24] so it must be omitted.
            let targets = LiveVisualParticles.targets(for: shifted2D, count: 480)
            let axisDots = targets.filter { $0.a == 0.24 }
            XCTAssertTrue(axisDots.allSatisfy { abs($0.x) < 0.01 }, "Only vertical y-axis should appear when y in [16, 24]")
        } else {
            XCTFail("Expected 2D shifted plot")
        }

        let shifted3D = try XCTUnwrap(LiveVisualCard.parse("plot x + y + 30"))
        if case .plot(let p) = shifted3D.kind {
            XCTAssertEqual(p.minValue, 22.0, accuracy: 0.01)
            XCTAssertEqual(p.maxValue, 38.0, accuracy: 0.01)
            XCTAssertEqual(p.samples.compactMap({ $0 }).count, 529)
        } else {
            XCTFail("Expected 3D shifted plot")
        }

        // `x` and `x + 3` have distinct horizontal axis y-positions.
        let line0 = try XCTUnwrap(LiveVisualCard.parse("plot x"))
        let line3 = try XCTUnwrap(LiveVisualCard.parse("plot x + 3"))
        let dots0 = LiveVisualParticles.targets(for: line0, count: 480)
        let dots3 = LiveVisualParticles.targets(for: line3, count: 480)
        XCTAssertNotEqual(dots0, dots3)
    }

    func testColorModifierDirectionAndDanglingReject() throws {
        let lessSat = try XCTUnwrap(LiveVisualCard.parse("less saturated blue"))
        let moreSat = try XCTUnwrap(LiveVisualCard.parse("more saturated blue"))
        XCTAssertNotEqual(lessSat.headline, moreSat.headline)
        if case .color(let l) = lessSat.kind, case .color(let m) = moreSat.kind {
            XCTAssertLessThan(l.saturation, m.saturation)
        } else {
            XCTFail("Expected color kinds")
        }
        XCTAssertTrue(lessSat.subtitle.lowercased().contains("less saturated"))
        XCTAssertNil(LiveVisualCard.parse("less blue"))
        XCTAssertNil(LiveVisualCard.parse("more blue"))
    }

    func testLivePreviewStaysStableWhileTypingAndClearsOnUnrelatedProse() throws {
        var utcCal = Calendar(identifier: .gregorian)
        utcCal.timeZone = TimeZone(identifier: "UTC")!
        let now = try XCTUnwrap(utcCal.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 19, minute: 12, second: 5)))
        let helsinki = try XCTUnwrap(TimeZone(identifier: "Europe/Helsinki"))

        let sequences: [(startPrefix: Int, full: String, poison: String)] = [
            (2, "$184 dinner, 4 people, 20% tip", "$184 dinner, write an email"),
            (9, "what time is it in tokyo", "what time is it and weather"),
            (11, "plot sin(x) * cos(y)", "plot sin(x) and explain"),
            (13, "sunset orange, but darker", "sunset orange website"),
        ]

        for seq in sequences {
            var current: LiveVisualCard? = nil
            let chars = Array(seq.full)
            for len in seq.startPrefix...chars.count {
                let draft = String(chars.prefix(len))
                current = LiveVisualCard.preview(draft: draft, previous: current, now: now, localTimeZone: helsinki)
                XCTAssertNotNil(current, "Preview dropped to nil at '\(draft)'")
            }
            XCTAssertNil(LiveVisualCard.preview(draft: seq.poison, previous: current, now: now, localTimeZone: helsinki),
                         "Preview should clear on unrelated prose: \(seq.poison)")
        }
    }

    func testAll360YawAnglesStayInsideCardStageBounds() throws {
        let wave3D = try XCTUnwrap(LiveVisualCard.parse("plot sin(x) * cos(y)"))
        let globe = try XCTUnwrap(LiveVisualCard.parse("how far is tokyo from paris"))
        let cards: [(LiveVisualCard, Double, Double, Double)] = [
            (wave3D, 1.12, 0.46, 0.0),
            (globe, 1.15, -0.10, 0.24),
        ]
        for (card, maxExtent, pitch, _) in cards {
            let targets = LiveVisualParticles.targets(for: card, count: 480)
            for (width, height, isPreview) in [(360.0, 178.0, true), (360.0, 232.0, false)] {
                let stage = LiveVisualParticles.stageFrame(width: width, height: height, isPreview: isPreview, maxExtent: maxExtent)
                for deg in stride(from: 0, to: 360, by: 1) {
                    let yaw = Double(deg) * Double.pi / 180.0
                    for p in targets where p.a > 0.02 {
                        let proj = LiveVisualParticles.project3D(x: p.x, y: p.y, z: p.z, yaw: yaw, pitch: pitch)
                        let sy = stage.centerY + proj.y * stage.scale
                        XCTAssertGreaterThanOrEqual(sy, 0.0, "Clipped above top at yaw=\(deg) for \(card.headline)")
                        XCTAssertLessThanOrEqual(sy, stage.bottomLimit + 6.0, "Overlapped text reserve at yaw=\(deg) for \(card.headline)")
                    }
                }
            }
        }
    }

    func testMalformedDecodedPlotIsNotRenderableAndDoesNotCrash() throws {
        let badPlots = [
            LiveVisualCard.FunctionPlot(expression: "x", is3D: false, domainMin: -4, domainMax: 4, gridSize: 2, samples: [], minValue: -4, maxValue: 4),
            LiveVisualCard.FunctionPlot(expression: "x", is3D: false, domainMin: -4, domainMax: 4, gridSize: 2, samples: [1.0], minValue: 0, maxValue: 2),
            LiveVisualCard.FunctionPlot(expression: "x", is3D: false, domainMin: -4, domainMax: 4, gridSize: 120, samples: [1.0, 2.0], minValue: 1, maxValue: 2),
            LiveVisualCard.FunctionPlot(expression: "x", is3D: true, domainMin: -4, domainMax: 4, gridSize: 0, samples: [1.0, 2.0], minValue: 1, maxValue: 2),
        ]
        for bad in badPlots {
            let card = LiveVisualCard(kind: .plot(bad), answerText: "fallback", note: "Plotted on this device", headline: "x", subtitle: "2D")
            XCTAssertFalse(card.isRenderable)
            let targets = LiveVisualParticles.targets(for: card, count: 120)
            XCTAssertEqual(targets.count, 120)
        }
    }

    // MARK: - Second Review Regression Tests (344d8dd)

    func testPunctuatedDatesAndPhoneNumbersRejected() {
        for input in ["2027-01-01?", "2027-01-01.", "2027-01?", "555-1234", "555-1234?", "+358401234567"] {
            XCTAssertNil(LiveVisualCard.parse(input), input)
            XCTAssertNil(QuickArithmetic.answer(input), input)
        }
        XCTAssertEqual(QuickArithmetic.answer("2 ÷ 0"), "Cannot divide by zero.")
    }

    func testScientificNotationPeakPreservationOriginPolesAndExplicit3D() throws {
        // Scientific notation matches decimal literal sample-for-sample.
        let sci = try XCTUnwrap(LiveVisualCard.parse("plot 1e-3 * x"))
        let dec = try XCTUnwrap(LiveVisualCard.parse("plot 0.001 * x"))
        if case .plot(let ps) = sci.kind, case .plot(let pd) = dec.kind {
            XCTAssertEqual(ps.samples.count, pd.samples.count)
            XCTAssertEqual(try XCTUnwrap(ps.samples.last.flatMap { $0 }), 0.004, accuracy: 1e-9)
            for (a, b) in zip(ps.samples, pd.samples) {
                XCTAssertEqual(try XCTUnwrap(a), try XCTUnwrap(b), accuracy: 1e-12)
            }
        } else {
            XCTFail("Expected plots")
        }

        // Narrow Gaussian peak preserves all 121 samples and hits 1.0 at x = 0.
        let peak = try XCTUnwrap(LiveVisualCard.parse("plot exp(-100 * x^2)"))
        if case .plot(let p) = peak.kind {
            XCTAssertEqual(p.samples.count, 121)
            XCTAssertEqual(p.samples.compactMap({ $0 }).count, 121)
            XCTAssertEqual(try XCTUnwrap(p.samples[60]), 1.0, accuracy: 1e-9)
            XCTAssertEqual(p.maxValue, 1.0, accuracy: 1e-9)
        } else {
            XCTFail("Expected peak plot")
        }

        // Odd grid samples origin exactly for x^2.
        let quad = try XCTUnwrap(LiveVisualCard.parse("plot x^2"))
        if case .plot(let p) = quad.kind {
            XCTAssertEqual(p.minValue, 0.0, accuracy: 1e-12)
        } else {
            XCTFail("Expected quadratic plot")
        }

        // 1/x + y has nil at ix = 11 (x = 0) on every row of the 23x23 grid.
        let pole3D = try XCTUnwrap(LiveVisualCard.parse("plot 1/x + y"))
        if case .plot(let p) = pole3D.kind {
            XCTAssertTrue(p.is3D)
            XCTAssertEqual(p.gridSize, 23)
            for iy in 0..<23 {
                XCTAssertNil(p.samples[iy * 23 + 11], "Row \(iy) missing nil at x=0")
            }
        } else {
            XCTFail("Expected 3D pole plot")
        }

        // Off-center pole records a contour break.
        let offCenter = try XCTUnwrap(LiveVisualCard.parse("plot 1/(x - 0.13)"))
        if case .plot(let p) = offCenter.kind {
            XCTAssertFalse((p.breaks ?? []).isEmpty, "Expected discontinuity break across x = 0.13")
        } else {
            XCTFail("Expected off-center pole plot")
        }

        // Explicit 3D cues stay 3D even without y in RHS.
        for prompt in ["plot 3d x^2", "plot z=x^2", "plot f(x,y) = sin(x)"] {
            let card = try XCTUnwrap(LiveVisualCard.parse(prompt), prompt)
            if case .plot(let p) = card.kind {
                XCTAssertTrue(p.is3D, "Expected 3D for \(prompt)")
            } else {
                XCTFail("Expected plot for \(prompt)")
            }
        }
    }

    func testBillSplitRemainderAllocationAndConflictingCurrencyReject() throws {
        let jpy = try XCTUnwrap(LiveVisualCard.parse("split ¥100 between 60"))
        XCTAssertEqual(jpy.subtitle, "40 pay ¥2, 20 pay ¥1")
        XCTAssertTrue(jpy.answerText.contains("40 pay ¥2"))
        XCTAssertTrue(jpy.answerText.contains("20 pay ¥1"))

        let eur = try XCTUnwrap(LiveVisualCard.parse("split €0.50 between 100"))
        XCTAssertEqual(eur.subtitle, "50 pay €0.01, 50 pay €0.00")

        let usd = try XCTUnwrap(LiveVisualCard.parse("split $100 between 3"))
        XCTAssertEqual(usd.subtitle, "1 pays $33.34, 2 pay $33.33")

        XCTAssertNil(LiveVisualCard.parse("split $100 EUR between 2"))
        XCTAssertNil(LiveVisualCard.parse("20% tip on $100 EUR"))
    }

    func testColorContrastAgainstActualGradientStops() throws {
        let midGray = try XCTUnwrap(LiveVisualCard.parse("#AAAAAA"))
        if case .color(let s) = midGray.kind {
            XCTAssertTrue(s.prefersDarkText, "#AAAAAA must prefer dark ink against its gradient")
        } else {
            XCTFail("Expected color swatch")
        }
        let deepRust = try XCTUnwrap(LiveVisualCard.parse("#C33900"))
        if case .color(let s) = deepRust.kind {
            XCTAssertFalse(s.prefersDarkText)
        } else {
            XCTFail("Expected color swatch")
        }
    }

    func testPreviewValuesNeverSnapBackAndStalePreviewsClear() throws {
        // "$184 dinner, 4 people, 20% tip": once 20% is typed, it stays $55.20.
        var billPrev = LiveVisualCard.preview(draft: "$184 dinner, 4 people, 20%", previous: nil)
        XCTAssertEqual(billPrev?.headline, "$55.20")
        billPrev = LiveVisualCard.preview(draft: "$184 dinner, 4 people, 20% t", previous: billPrev)
        XCTAssertEqual(billPrev?.headline, "$55.20")
        billPrev = LiveVisualCard.preview(draft: "$184 dinner, 4 people, 20% tip", previous: billPrev)
        XCTAssertEqual(billPrev?.headline, "$55.20")

        // "split €100 between 2 with 10% tip": stays €50 then €55, never reverts to €100.
        let eurText = "split €100 between 2 with 10% tip"
        var eurPrev: LiveVisualCard?
        for len in 20...eurText.count {
            let draft = String(eurText.prefix(len))
            eurPrev = LiveVisualCard.preview(draft: draft, previous: eurPrev)
            XCTAssertNotEqual(eurPrev?.headline, "€100", "Snapped back to €100 at '\(draft)'")
        }
        XCTAssertEqual(eurPrev?.headline, "€55.00")

        // "dark" -> "darke" -> "darker" stays darkened.
        let darkCard = try XCTUnwrap(LiveVisualCard.preview(draft: "sunset orange, but dark", previous: nil))
        let midCard = try XCTUnwrap(LiveVisualCard.preview(draft: "sunset orange, but darke", previous: darkCard))
        let finalCard = try XCTUnwrap(LiveVisualCard.preview(draft: "sunset orange, but darker", previous: midCard))
        XCTAssertNotEqual(midCard.headline, "#FF6430")
        XCTAssertEqual(midCard.headline, finalCard.headline)

        // Contradictory or complete-invalid edits clear stale previews.
        let tokyoParis = try XCTUnwrap(LiveVisualCard.parse("how far is tokyo from paris"))
        XCTAssertNil(LiveVisualCard.preview(draft: "how far is tokyo from tokyo", previous: tokyoParis))
        let lineX = try XCTUnwrap(LiveVisualCard.parse("plot x"))
        XCTAssertNil(LiveVisualCard.preview(draft: "plot x/0", previous: lineX))
    }

    func testSmallParticleCountsAreExactAcrossEveryKind() throws {
        let cards: [LiveVisualCard] = [
            try XCTUnwrap(LiveVisualCard.parse("$184 dinner, 4 people, 20% tip")),
            try XCTUnwrap(LiveVisualCard.parse("What is 17 × 23?")),
            try XCTUnwrap(LiveVisualCard.parse("180 lbs to kg")),
            try XCTUnwrap(LiveVisualCard.parse("what time is it in tokyo")),
            try XCTUnwrap(LiveVisualCard.parse("how far is tokyo from paris")),
            try XCTUnwrap(LiveVisualCard.parse("plot sin(x) * cos(y)")),
            try XCTUnwrap(LiveVisualCard.parse("sunset orange")),
        ]
        for card in cards {
            for count in [1, 8, 16, 480] {
                XCTAssertEqual(LiveVisualParticles.targets(for: card, count: count).count, count, "\(card.headline) count=\(count)")
            }
        }
    }

    // MARK: - Third Review Regression Tests (b2aa1f3)

    func test2DEquationsWithYAndFunctionNotationMatchBareFormulas() throws {
        let bare = try XCTUnwrap(LiveVisualCard.parse("plot x^2"))
        let yEq = try XCTUnwrap(LiveVisualCard.parse("plot y=x^2"))
        let fxEq = try XCTUnwrap(LiveVisualCard.parse("plot f(x) = x^2"))
        guard case .plot(let pBare) = bare.kind,
              case .plot(let pY) = yEq.kind,
              case .plot(let pFx) = fxEq.kind else {
            return XCTFail("Expected plots")
        }
        XCTAssertFalse(pBare.is3D)
        XCTAssertFalse(pY.is3D)
        XCTAssertFalse(pFx.is3D)
        XCTAssertEqual(pY.samples, pBare.samples)
        XCTAssertEqual(pFx.samples, pBare.samples)

        let sinY = try XCTUnwrap(LiveVisualCard.parse("graph y = sin(x)"))
        if case .plot(let pSin) = sinY.kind {
            XCTAssertFalse(pSin.is3D)
        } else {
            XCTFail("Expected 2D sin plot")
        }

        for prompt in ["plot z = x^2", "plot f(x, y) = x^2", "plot 3d x^2"] {
            let card = try XCTUnwrap(LiveVisualCard.parse(prompt), prompt)
            if case .plot(let p) = card.kind {
                XCTAssertTrue(p.is3D, "Expected 3D for \(prompt)")
            } else {
                XCTFail("Expected plot for \(prompt)")
            }
        }
    }

    func testDecimalArithmeticAndPrefixedDates() {
        XCTAssertEqual(LiveVisualCard.parse("2.5/10")?.headline, "0.25")
        XCTAssertEqual(LiveVisualCard.parse("5-1.25")?.headline, "3.75")
        XCTAssertEqual(LiveVisualCard.parse("10/2.50")?.headline, "4")
        XCTAssertNil(LiveVisualCard.parse("What is 2027-01-01?"))
    }

    func testScaledSmoothPeakStaysVisibleWhilePoleStillCompresses() throws {
        let peak = try XCTUnwrap(LiveVisualCard.parse("plot 100*exp(-100*x^2)"))
        if case .plot(let p) = peak.kind {
            XCTAssertFalse(p.is3D)
            XCTAssertNil(p.breaks)
            XCTAssertEqual(p.maxValue, 100.0, accuracy: 1e-6)
            let center = try XCTUnwrap(p.samples[60])
            XCTAssertEqual(center, 100.0, accuracy: 1e-6)
            XCTAssertLessThanOrEqual(center, p.maxValue)
            // Confirm center particle is visible (alpha > 0).
            let targets = LiveVisualParticles.targets(for: peak, count: 480)
            XCTAssertTrue(targets.contains { $0.a > 0.9 && $0.y < -0.35 })
        } else {
            XCTFail("Expected smooth peak plot")
        }

        let pole = try XCTUnwrap(LiveVisualCard.parse("plot 1/(x - 0.13)"))
        if case .plot(let p) = pole.kind {
            XCTAssertFalse((p.breaks ?? []).isEmpty, "Expected pole break across x = 0.13")
            XCTAssertLessThan(p.maxValue, 300.0)
        } else {
            XCTFail("Expected pole plot")
        }
    }

    func testExactBigIntegerProductsFallThroughToQuickArithmetic() {
        XCTAssertNil(LiveVisualCard.parse("999999999999999 * 999999999999999"))
        XCTAssertNil(LiveVisualCard.parse("1000000000000000000 * 1000000000000000000"))
        XCTAssertEqual(
            QuickArithmetic.answer("999999999999999 * 999999999999999"),
            "999999999999998000000000000001"
        )
    }
}
