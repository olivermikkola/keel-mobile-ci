import Foundation

/// A single particle target in normalized card coordinates.
/// `(0, 0)` is the center, `x ∈ [-1, 1]` left-to-right, `y ∈ [-1, 1]` top-to-bottom,
/// and `+z` points toward the viewer.
public struct ParticleTarget: Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var z: Double
    public var radius: Double
    public var r: Double
    public var g: Double
    public var b: Double
    public var a: Double
    /// `0` = gentle breathe, `1` = 3D rotate, `2` = twinkle star,
    /// `3` = horizontal shimmer/flow, `4` = great-circle arc pulse.
    public var motion: UInt8

    public init(
        x: Double,
        y: Double,
        z: Double = 0,
        radius: Double = 2.0,
        r: Double,
        g: Double,
        b: Double,
        a: Double = 1.0,
        motion: UInt8 = 0
    ) {
        self.x = x.isFinite ? x : 0
        self.y = y.isFinite ? y : 0
        self.z = z.isFinite ? z : 0
        self.radius = radius.isFinite ? max(0.6, min(6.0, radius)) : 2.0
        self.r = r.isFinite ? max(0, min(1, r)) : 0.5
        self.g = g.isFinite ? max(0, min(1, g)) : 0.5
        self.b = b.isFinite ? max(0, min(1, b)) : 0.5
        self.a = a.isFinite ? max(0, min(1, a)) : 1.0
        self.motion = motion
    }
}

/// Pure-math particle layout generator shared across all live visual cards.
/// Always emits exactly `count` finite, bounded targets.
public enum LiveVisualParticles {
    public static let defaultCount = 480
    private static let goldenAngle = 2.399963229728653

    public static func targets(
        for card: LiveVisualCard,
        count: Int = defaultCount,
        isDarkMode: Bool = false
    ) -> [ParticleTarget] {
        let clampedCount = max(1, min(1000, count))
        switch card.kind {
        case .billSplit(let split):
            return billSplitTargets(split, count: clampedCount, isDarkMode: isDarkMode)
        case .math:
            return mathTargets(count: clampedCount, isDarkMode: isDarkMode)
        case .unitConversion:
            return unitTargets(count: clampedCount, isDarkMode: isDarkMode)
        case .worldClock(let clock):
            return clockTargets(
                hour24: clock.hour24,
                minute: clock.minute,
                second: clock.second,
                isNight: clock.isNight,
                isTwilight: clock.isTwilight,
                count: clampedCount,
                isDarkMode: isDarkMode
            )
        case .distance(let distance):
            return distanceTargets(distance, count: clampedCount, isDarkMode: isDarkMode)
        case .plot(let plot):
            return plotTargets(plot, count: clampedCount)
        case .color(let swatch):
            return colorTargets(swatch, count: clampedCount)
        }
    }

    // MARK: - Bill Split

    private static func billSplitTargets(
        _ split: LiveVisualCard.BillSplit,
        count: Int,
        isDarkMode: Bool
    ) -> [ParticleTarget] {
        let groups = min(max(split.people, 1), 9)
        let tipPercent = split.tipPercent.isFinite ? max(0, min(100, split.tipPercent)) : 0
        let tipFraction = tipPercent > 0 ? tipPercent / (100.0 + tipPercent) : 0.0

        let jade: (Double, Double, Double) = isDarkMode ? (0.38, 0.86, 0.73) : (0.14, 0.62, 0.50)
        let rust: (Double, Double, Double) = isDarkMode ? (0.94, 0.48, 0.28) : (0.86, 0.40, 0.19)

        let centers = clusterCenters(count: groups)
        let radiusScale: Double
        switch groups {
        case 1: radiusScale = 0.72
        case 2: radiusScale = 0.42
        case 3, 4: radiusScale = 0.36
        case 5, 6: radiusScale = 0.28
        default: radiusScale = 0.23
        }

        var result: [ParticleTarget] = []
        result.reserveCapacity(count)

        let basePerGroup = count / groups
        let remainder = count % groups
        for groupIdx in 0..<groups {
            let groupCount = basePerGroup + (groupIdx < remainder ? 1 : 0)
            let center = centers[groupIdx]
            let tipStart = Int((Double(groupCount) * (1.0 - tipFraction)).rounded())
            for i in 0..<groupCount {
                let frac = (Double(i) + 0.5) / Double(max(1, groupCount))
                let dist = sqrt(frac) * radiusScale
                let angle = Double(i) * goldenAngle + Double(groupIdx) * 0.4
                let x = center.0 + cos(angle) * dist
                let y = center.1 + sin(angle) * dist
                let isTip = tipPercent > 0 && i >= tipStart
                let color = isTip ? rust : jade
                let dotRadius = groups == 1 ? 2.1 : (groups <= 4 ? 1.9 : 1.65)
                result.append(ParticleTarget(
                    x: x, y: y, z: 0,
                    radius: isTip ? dotRadius + 0.25 : dotRadius,
                    r: color.0, g: color.1, b: color.2,
                    a: isTip ? 0.95 : (0.72 + 0.24 * (1.0 - frac)),
                    motion: 0
                ))
            }
        }
        return result
    }

    private static func clusterCenters(count: Int) -> [(Double, Double)] {
        switch count {
        case 1: return [(0.0, 0.0)]
        case 2: return [(-0.46, 0.0), (0.46, 0.0)]
        case 3: return [(0.0, -0.36), (-0.42, 0.34), (0.42, 0.34)]
        case 4: return [(-0.40, -0.38), (0.40, -0.38), (-0.40, 0.38), (0.40, 0.38)]
        case 5: return [(-0.56, -0.34), (0.0, -0.34), (0.56, -0.34), (-0.30, 0.34), (0.30, 0.34)]
        case 6: return [(-0.58, -0.34), (0.0, -0.34), (0.58, -0.34), (-0.58, 0.34), (0.0, 0.34), (0.58, 0.34)]
        case 7: return [(-0.58, -0.46), (0.0, -0.46), (0.58, -0.46), (-0.58, 0.0), (0.0, 0.0), (0.58, 0.0), (0.0, 0.46)]
        case 8: return [(-0.58, -0.46), (0.0, -0.46), (0.58, -0.46), (-0.58, 0.0), (0.0, 0.0), (0.58, 0.0), (-0.30, 0.46), (0.30, 0.46)]
        default: return [(-0.58, -0.48), (0.0, -0.48), (0.58, -0.48), (-0.58, 0.0), (0.0, 0.0), (0.58, 0.0), (-0.58, 0.48), (0.0, 0.48), (0.58, 0.48)]
        }
    }

    // MARK: - Math Rosette

    private static func mathTargets(count: Int, isDarkMode: Bool) -> [ParticleTarget] {
        let jade: (Double, Double, Double) = isDarkMode ? (0.42, 0.88, 0.75) : (0.13, 0.56, 0.46)
        let rust: (Double, Double, Double) = isDarkMode ? (0.94, 0.52, 0.32) : (0.85, 0.43, 0.22)
        var result: [ParticleTarget] = []
        result.reserveCapacity(count)
        for i in 0..<count {
            let frac = (Double(i) + 0.5) / Double(count)
            let theta = Double(i) * goldenAngle
            let petal = 1.0 + 0.14 * cos(5.0 * theta)
            let r = sqrt(frac) * 0.70 * petal
            let accent = (i % 13 == 0) || frac > 0.90
            let col = accent ? rust : jade
            result.append(ParticleTarget(
                x: cos(theta) * r,
                y: sin(theta) * r,
                z: 0,
                radius: accent ? 2.3 : 1.85,
                r: col.0, g: col.1, b: col.2,
                a: accent ? 0.92 : (0.52 + 0.42 * (1.0 - frac)),
                motion: 0
            ))
        }
        return result
    }

    // MARK: - Unit Conversion

    private static func unitTargets(count: Int, isDarkMode: Bool) -> [ParticleTarget] {
        let jade: (Double, Double, Double) = isDarkMode ? (0.42, 0.88, 0.75) : (0.14, 0.60, 0.49)
        let rust: (Double, Double, Double) = isDarkMode ? (0.94, 0.52, 0.32) : (0.85, 0.43, 0.22)
        var result: [ParticleTarget] = []
        result.reserveCapacity(count)

        let leftCount = count * 38 / 100
        let rightCount = count * 38 / 100
        let bridgeCount = count - leftCount - rightCount

        for i in 0..<leftCount {
            let frac = (Double(i) + 0.5) / Double(max(1, leftCount))
            let a = Double(i) * goldenAngle
            let dist = sqrt(frac) * 0.32
            result.append(ParticleTarget(
                x: -0.54 + cos(a) * dist,
                y: sin(a) * dist,
                radius: 1.9,
                r: jade.0, g: jade.1, b: jade.2,
                a: 0.62 + 0.32 * (1.0 - frac),
                motion: 0
            ))
        }
        for i in 0..<rightCount {
            let frac = (Double(i) + 0.5) / Double(max(1, rightCount))
            let a = Double(i) * goldenAngle + 0.8
            let dist = sqrt(frac) * 0.32
            result.append(ParticleTarget(
                x: 0.54 + cos(a) * dist,
                y: sin(a) * dist,
                radius: 1.95,
                r: rust.0, g: rust.1, b: rust.2,
                a: 0.62 + 0.32 * (1.0 - frac),
                motion: 0
            ))
        }
        for i in 0..<bridgeCount {
            let t = (Double(i) + 0.5) / Double(max(1, bridgeCount))
            let x = -0.34 + t * 0.68
            let lane = Double((i % 5) - 2) * 0.055
            let y = lane + sin(t * Double.pi) * (lane * 0.4)
            let r = jade.0 + (rust.0 - jade.0) * t
            let g = jade.1 + (rust.1 - jade.1) * t
            let b = jade.2 + (rust.2 - jade.2) * t
            result.append(ParticleTarget(
                x: x, y: y,
                radius: 1.85,
                r: r, g: g, b: b,
                a: 0.82,
                motion: 3
            ))
        }
        return result
    }

    // MARK: - World Clock

    /// Builds clock dial, ticks, hands, and ambient sky/stars for the given time.
    /// Exposed publicly so the live preview can tick every second.
    public static func clockTargets(
        hour24: Int,
        minute: Int,
        second: Int,
        isNight: Bool,
        isTwilight: Bool,
        count: Int = defaultCount,
        isDarkMode: Bool = false
    ) -> [ParticleTarget] {
        let clampedCount = max(1, min(1000, count))
        let dialColor: (Double, Double, Double) = isNight ? (0.86, 0.90, 0.98)
            : (isTwilight ? (0.98, 0.84, 0.68) : (isDarkMode ? (0.88, 0.90, 0.86) : (0.12, 0.16, 0.16)))
        let handColor: (Double, Double, Double) = isNight ? (0.95, 0.97, 1.0)
            : (isTwilight ? (1.0, 0.94, 0.84) : (isDarkMode ? (0.95, 0.95, 0.92) : (0.08, 0.11, 0.12)))
        let secondColor: (Double, Double, Double) = (0.90, 0.36, 0.24)
        let starColor: (Double, Double, Double) = isNight ? (0.82, 0.88, 1.0) : (0.98, 0.78, 0.50)

        let ringRadius = 0.72
        var result: [ParticleTarget] = []
        result.reserveCapacity(clampedCount)

        let ringCount = min(100, clampedCount / 4)
        let tickCount = min(36, max(0, (clampedCount - ringCount) / 8))
        let hourCount = min(22, max(0, clampedCount / 20))
        let minuteCount = min(32, max(0, clampedCount / 14))
        let secondCount = min(34, max(0, clampedCount / 14))
        let centerCount = min(4, max(0, clampedCount - ringCount - tickCount - hourCount - minuteCount - secondCount))

        // Dial ring
        for i in 0..<ringCount {
            let a = (Double(i) / Double(max(1, ringCount))) * 2.0 * Double.pi
            result.append(ParticleTarget(
                x: cos(a) * ringRadius,
                y: sin(a) * ringRadius,
                radius: 1.75,
                r: dialColor.0, g: dialColor.1, b: dialColor.2,
                a: isNight ? 0.65 : 0.55,
                motion: 0
            ))
        }
        // 12 hour ticks
        for i in 0..<tickCount {
            let hour = i / 3
            let sub = i % 3
            let a = Double(hour) * (Double.pi / 6.0) - Double.pi * 0.5
            let isMajor = hour % 3 == 0
            let inner = ringRadius - (isMajor ? 0.12 : 0.08)
            let rad = inner + Double(sub) * (isMajor ? 0.045 : 0.028)
            result.append(ParticleTarget(
                x: cos(a) * rad,
                y: sin(a) * rad,
                radius: isMajor ? 2.4 : 1.9,
                r: dialColor.0, g: dialColor.1, b: dialColor.2,
                a: isMajor ? 0.95 : 0.72,
                motion: 0
            ))
        }
        // Hour hand
        let hourAngle = (Double(hour24 % 12) + Double(minute) / 60.0) * (Double.pi / 6.0) - Double.pi * 0.5
        for i in 0..<hourCount {
            let t = Double(i + 1) / Double(max(1, hourCount))
            let rad = t * (ringRadius * 0.50)
            result.append(ParticleTarget(
                x: cos(hourAngle) * rad,
                y: sin(hourAngle) * rad,
                radius: 2.6,
                r: handColor.0, g: handColor.1, b: handColor.2,
                a: 0.98,
                motion: 0
            ))
        }
        // Minute hand
        let minuteAngle = (Double(minute) + Double(second) / 60.0) * (Double.pi / 30.0) - Double.pi * 0.5
        for i in 0..<minuteCount {
            let t = Double(i + 1) / Double(max(1, minuteCount))
            let rad = t * (ringRadius * 0.76)
            result.append(ParticleTarget(
                x: cos(minuteAngle) * rad,
                y: sin(minuteAngle) * rad,
                radius: 2.2,
                r: handColor.0, g: handColor.1, b: handColor.2,
                a: 0.96,
                motion: 0
            ))
        }
        // Second hand (rust accent)
        let secondAngle = Double(second) * (Double.pi / 30.0) - Double.pi * 0.5
        for i in 0..<secondCount {
            let t = Double(i) / Double(max(1, secondCount - 1))
            let rad = -0.14 + t * (ringRadius * 0.96)
            result.append(ParticleTarget(
                x: cos(secondAngle) * rad,
                y: sin(secondAngle) * rad,
                radius: 1.75,
                r: secondColor.0, g: secondColor.1, b: secondColor.2,
                a: 0.95,
                motion: 0
            ))
        }
        // Center pivot
        for i in 0..<centerCount {
            let a = Double(i) * (Double.pi * 0.5)
            result.append(ParticleTarget(
                x: cos(a) * 0.025,
                y: sin(a) * 0.025,
                radius: 2.4,
                r: secondColor.0, g: secondColor.1, b: secondColor.2,
                a: 1.0,
                motion: 0
            ))
        }
        // Fill remaining particles as twinkling night/twilight stars or airy daylight halo
        let remaining = max(0, clampedCount - result.count)
        for i in 0..<remaining {
            let seed = Double(i + 1)
            if isNight || isTwilight {
                let x = sin(seed * 12.9898) * 43758.5453
                let y = sin(seed * 78.233) * 24634.6345
                let rx = (x - floor(x)) * 2.1 - 1.05
                let ry = (y - floor(y)) * 1.9 - 0.95
                let dist = sqrt(rx * rx + ry * ry)
                let alpha = dist < ringRadius * 0.92 ? 0.16 : (0.35 + 0.55 * abs(sin(seed * 3.17)))
                result.append(ParticleTarget(
                    x: rx, y: ry,
                    radius: dist < ringRadius ? 1.1 : (1.1 + 1.0 * abs(cos(seed * 2.31))),
                    r: starColor.0, g: starColor.1, b: starColor.2,
                    a: alpha,
                    motion: 2
                ))
            } else {
                let a = seed * goldenAngle
                let dist = ringRadius + 0.08 + 0.24 * (Double(i) / Double(max(1, remaining)))
                result.append(ParticleTarget(
                    x: cos(a) * dist,
                    y: sin(a) * dist,
                    radius: 1.3,
                    r: dialColor.0, g: dialColor.1, b: dialColor.2,
                    a: 0.12,
                    motion: 0
                ))
            }
        }
        return result
    }

    // MARK: - City Distance 3D Globe

    public struct ProjectedPoint: Equatable, Sendable {
        public let x: Double
        public let y: Double
        public let z: Double
        public let scale: Double
    }

    public static func stageFrame(
        width: Double,
        height: Double,
        isPreview: Bool,
        maxExtent: Double = 1.02
    ) -> (centerX: Double, centerY: Double, scale: Double, topMargin: Double, bottomLimit: Double) {
        let topMargin = 8.0
        let bottomReserve = isPreview ? 58.0 : 68.0
        let bottomLimit = max(topMargin + 24.0, height - bottomReserve)
        let stageHeight = max(24.0, bottomLimit - topMargin)
        let centerX = width * 0.50
        let centerY = topMargin + stageHeight * 0.50
        let safeExtent = max(0.5, maxExtent)
        let scale = max(12.0, min((width - 24.0) * 0.45 / safeExtent, (stageHeight * 0.50 - 4.0) / safeExtent))
        return (centerX, centerY, scale, topMargin, bottomLimit)
    }

    public static func project3D(
        x: Double,
        y: Double,
        z: Double,
        yaw: Double,
        pitch: Double,
        cameraDistance: Double = 4.2
    ) -> ProjectedPoint {
        let cosY = cos(yaw), sinY = sin(yaw)
        let cosP = cos(pitch), sinP = sin(pitch)
        let rx = x * cosY + z * sinY
        let rz1 = -x * sinY + z * cosY
        let ry = y * cosP - rz1 * sinP
        let rz = y * sinP + rz1 * cosP
        let persp = cameraDistance / max(0.9, cameraDistance - rz)
        return ProjectedPoint(x: rx * persp, y: ry * persp, z: rz, scale: persp)
    }

    /// Finer static continent dots for the 3D globe backdrop, oriented to the same
    /// city-midpoint frame used by `distanceTargets`.
    public static func globeLandBackdrop(
        for distance: LiveVisualCard.CityDistance,
        samples: Int = 1400,
        isDarkMode: Bool = false
    ) -> [ParticleTarget] {
        let fromVec = latLonToUnit(lat: distance.fromLatitude, lon: distance.fromLongitude)
        let toVec = latLonToUnit(lat: distance.toLatitude, lon: distance.toLongitude)
        let sum = (fromVec.0 + toVec.0, fromVec.1 + toVec.1, fromVec.2 + toVec.2)
        let sumLen = sqrt(sum.0 * sum.0 + sum.1 * sum.1 + sum.2 * sum.2)
        let forward: (Double, Double, Double) = sumLen > 1e-4
            ? (sum.0 / sumLen, sum.1 / sumLen, sum.2 / sumLen)
            : (0, 0, 1)
        let upHint: (Double, Double, Double) = abs(forward.1) > 0.92 ? (1, 0, 0) : (0, -1, 0)
        let right = normalize(cross(forward, upHint))
        let up = normalize(cross(right, forward))
        let landColor: (Double, Double, Double) = isDarkMode ? (0.36, 0.78, 0.96) : (0.14, 0.42, 0.88)
        let radius = 0.78

        var points: [ParticleTarget] = []
        points.reserveCapacity(samples / 3)
        for i in 0..<samples {
            let t = (Double(i) + 0.5) / Double(samples)
            let ySphere = 1.0 - 2.0 * t
            let latDeg = asin(max(-1, min(1, ySphere))) * 180.0 / Double.pi
            let lonRad = (Double(i) * goldenAngle).truncatingRemainder(dividingBy: 2.0 * Double.pi) - Double.pi
            let lonDeg = lonRad * 180.0 / Double.pi
            guard LiveVisualCities.isLand(latitude: latDeg, longitude: lonDeg) else { continue }
            let unit = latLonToUnit(lat: latDeg, lon: lonDeg)
            points.append(ParticleTarget(
                x: dot(unit, right) * radius,
                y: -dot(unit, up) * radius,
                z: dot(unit, forward) * radius,
                radius: 1.05,
                r: landColor.0, g: landColor.1, b: landColor.2,
                a: isDarkMode ? 0.46 : 0.40,
                motion: 1
            ))
        }
        return points
    }

    private static func distanceTargets(
        _ distance: LiveVisualCard.CityDistance,
        count: Int,
        isDarkMode: Bool
    ) -> [ParticleTarget] {
        let fromVec = latLonToUnit(lat: distance.fromLatitude, lon: distance.fromLongitude)
        let toVec = latLonToUnit(lat: distance.toLatitude, lon: distance.toLongitude)

        // Orient the sphere so the great-circle midpoint faces +z toward the viewer.
        let sum = (fromVec.0 + toVec.0, fromVec.1 + toVec.1, fromVec.2 + toVec.2)
        let sumLen = sqrt(sum.0 * sum.0 + sum.1 * sum.1 + sum.2 * sum.2)
        let forward: (Double, Double, Double) = sumLen > 1e-4
            ? (sum.0 / sumLen, sum.1 / sumLen, sum.2 / sumLen)
            : (0, 0, 1)
        let upHint: (Double, Double, Double) = abs(forward.1) > 0.92 ? (1, 0, 0) : (0, -1, 0)
        let right = normalize(cross(forward, upHint))
        let up = normalize(cross(right, forward))

        func project(_ v: (Double, Double, Double)) -> (Double, Double, Double) {
            let sx = dot(v, right)
            let sy = -dot(v, up)
            let sz = dot(v, forward)
            return (sx, sy, sz)
        }

        let arcCount = min(count, count < 32 ? max(1, count / 2) : min(96, max(24, count / 5)))
        let beaconCount = min(count - arcCount, count < 32 ? 0 : min(44, max(0, (count - arcCount) / 10)))
        let globeCount = max(0, count - arcCount - beaconCount)

        let landColor: (Double, Double, Double) = isDarkMode ? (0.36, 0.78, 0.96) : (0.13, 0.39, 0.86)
        let oceanColor: (Double, Double, Double) = isDarkMode ? (0.35, 0.56, 0.68) : (0.34, 0.48, 0.64)
        let arcColor: (Double, Double, Double) = (0.94, 0.28, 0.20)
        let radius = 0.78

        var result: [ParticleTarget] = []
        result.reserveCapacity(count)

        // Fibonacci sphere dots colored with offline continent bitmap.
        for i in 0..<globeCount {
            let t = (Double(i) + 0.5) / Double(max(1, globeCount))
            let ySphere = 1.0 - 2.0 * t
            let latDeg = asin(max(-1, min(1, ySphere))) * 180.0 / Double.pi
            let lonRad = (Double(i) * goldenAngle).truncatingRemainder(dividingBy: 2.0 * Double.pi) - Double.pi
            let lonDeg = lonRad * 180.0 / Double.pi
            let unit = latLonToUnit(lat: latDeg, lon: lonDeg)
            let p = project(unit)
            let land = LiveVisualCities.isLand(latitude: latDeg, longitude: lonDeg)
            let col = land ? landColor : oceanColor
            result.append(ParticleTarget(
                x: p.0 * radius,
                y: p.1 * radius,
                z: p.2 * radius,
                radius: land ? 1.9 : 1.05,
                r: col.0, g: col.1, b: col.2,
                a: land ? 0.92 : 0.14,
                motion: 1
            ))
        }

        // Elevated great-circle SLERP arc between origin and destination.
        for i in 0..<arcCount {
            let t = Double(i) / Double(max(1, arcCount - 1))
            let arcUnit = slerp(from: fromVec, to: toVec, t: t)
            let lift = 1.0 + 0.14 * sin(Double.pi * t)
            let p = project(arcUnit)
            result.append(ParticleTarget(
                x: p.0 * radius * lift,
                y: p.1 * radius * lift,
                z: p.2 * radius * lift,
                radius: (i == 0 || i == arcCount - 1) ? 3.2 : 2.1,
                r: arcColor.0, g: arcColor.1, b: arcColor.2,
                a: 0.98,
                motion: 4
            ))
        }

        // Beacon rings around both cities.
        let halfBeacons = beaconCount / 2
        for i in 0..<beaconCount {
            let isDestination = i >= halfBeacons
            let cityVec = isDestination ? toVec : fromVec
            let idx = isDestination ? (i - halfBeacons) : i
            let total = isDestination ? (beaconCount - halfBeacons) : halfBeacons
            let angle = (Double(idx) / Double(max(1, total))) * 2.0 * Double.pi
            let tangentA = normalize(cross(cityVec, abs(cityVec.1) > 0.9 ? (1, 0, 0) : (0, -1, 0)))
            let tangentB = normalize(cross(cityVec, tangentA))
            let ringSize = 0.08
            let world = normalize((
                cityVec.0 + (tangentA.0 * cos(angle) + tangentB.0 * sin(angle)) * ringSize,
                cityVec.1 + (tangentA.1 * cos(angle) + tangentB.1 * sin(angle)) * ringSize,
                cityVec.2 + (tangentA.2 * cos(angle) + tangentB.2 * sin(angle)) * ringSize
            ))
            let p = project(world)
            result.append(ParticleTarget(
                x: p.0 * radius * 1.02,
                y: p.1 * radius * 1.02,
                z: p.2 * radius * 1.02,
                radius: 1.8,
                r: arcColor.0, g: arcColor.1, b: arcColor.2,
                a: 0.85,
                motion: 1
            ))
        }
        return result
    }

    // MARK: - 2D / 3D Function Plot

    private static func plotTargets(
        _ plot: LiveVisualCard.FunctionPlot,
        count: Int
    ) -> [ParticleTarget] {
        let validDimensions = plot.is3D
            ? (plot.gridSize >= 2 && plot.gridSize <= 25 && plot.samples.count == plot.gridSize * plot.gridSize)
            : (plot.gridSize >= 2 && plot.gridSize <= 200 && plot.samples.count == plot.gridSize)
        guard validDimensions,
              plot.domainMin.isFinite, plot.domainMax.isFinite, plot.domainMax > plot.domainMin,
              plot.minValue.isFinite, plot.maxValue.isFinite, plot.maxValue > plot.minValue,
              plot.samples.allSatisfy({ $0.map(\.isFinite) ?? true }),
              plot.samples.contains(where: { $0?.isFinite == true }) else {
            return mathTargets(count: count, isDarkMode: true)
        }

        let range = max(1e-6, plot.maxValue - plot.minValue)
        var result: [ParticleTarget] = []
        result.reserveCapacity(count)

        if plot.is3D {
            let n = plot.gridSize
            let available = plot.samples.count
            guard available >= 4 else { return mathTargets(count: count, isDarkMode: true) }

            for i in 0..<count {
                let sampleIdx = (i * available) / count
                let ix = sampleIdx % n
                let iy = sampleIdx / n
                let fx = Double(ix) / Double(max(1, n - 1))
                let fy = Double(iy) / Double(max(1, n - 1))
                let x = (fx * 2.0 - 1.0) * 0.70
                let z = (fy * 2.0 - 1.0) * 0.70
                let raw = plot.samples[sampleIdx]
                let inBounds = raw.map { $0 >= plot.minValue && $0 <= plot.maxValue } ?? false
                let norm = raw.map { max(0.0, min(1.0, ($0 - plot.minValue) / range)) } ?? 0.5
                let y = (0.5 - norm) * 0.68
                let col = rainbow(norm)
                result.append(ParticleTarget(
                    x: x, y: y, z: z,
                    radius: inBounds ? 1.9 : 0.6,
                    r: col.0, g: col.1, b: col.2,
                    a: inBounds ? 0.92 : 0.0,
                    motion: 1
                ))
            }
            return result
        }

        // 2D curve: lush 3-strand ribbon with axes projected strictly through zero
        // (and omitted whenever zero falls outside the plotted range).
        let n = max(2, min(200, plot.samples.count))
        func projectY(_ v: Double) -> Double {
            (0.5 - (v - plot.minValue) / range) * 0.78
        }
        func projectX(_ x: Double) -> Double {
            ((x - plot.domainMin) / (plot.domainMax - plot.domainMin) * 2.0 - 1.0) * 0.86
        }

        let showXAxis = plot.minValue <= 0.0 && plot.maxValue >= 0.0
        let showYAxis = plot.domainMin <= 0.0 && plot.domainMax >= 0.0
        let xAxisCount = showXAxis ? min(56, count / 8) : 0
        let yAxisCount = showYAxis ? min(54, count / 8) : 0
        let axisCount = xAxisCount + yAxisCount
        let curveCount = count - axisCount

        for i in 0..<curveCount {
            let strand = i % 3
            let idx = (i / 3) % n
            let fx = Double(idx) / Double(max(1, n - 1))
            let x = (fx * 2.0 - 1.0) * 0.86
            let raw = plot.samples[idx]
            let inBounds = raw.map { $0 >= plot.minValue && $0 <= plot.maxValue } ?? false
            let norm = raw.map { max(0.0, min(1.0, ($0 - plot.minValue) / range)) } ?? 0.5
            let strandOffset = Double(strand - 1) * 0.022
            let y = raw.map { projectY($0) + strandOffset } ?? 0.0
            let col = rainbow(norm)
            result.append(ParticleTarget(
                x: x, y: y, z: 0,
                radius: strand == 1 ? 2.2 : 1.5,
                r: col.0, g: col.1, b: col.2,
                a: inBounds ? (strand == 1 ? 0.96 : 0.52) : 0.0,
                motion: 0
            ))
        }
        if xAxisCount > 0 {
            let yZero = projectY(0.0)
            for i in 0..<xAxisCount {
                let frac = Double(i) / Double(max(1, xAxisCount - 1))
                result.append(ParticleTarget(
                    x: (frac * 2.0 - 1.0) * 0.88,
                    y: yZero,
                    radius: 1.2,
                    r: 0.78, g: 0.84, b: 0.82,
                    a: 0.24,
                    motion: 0
                ))
            }
        }
        if yAxisCount > 0 {
            let xZero = projectX(0.0)
            for i in 0..<yAxisCount {
                let frac = Double(i) / Double(max(1, yAxisCount - 1))
                result.append(ParticleTarget(
                    x: xZero,
                    y: (frac * 2.0 - 1.0) * 0.44,
                    radius: 1.2,
                    r: 0.78, g: 0.84, b: 0.82,
                    a: 0.24,
                    motion: 0
                ))
            }
        }
        return result
    }

    // MARK: - Color Swatch

    private static func colorTargets(
        _ swatch: LiveVisualCard.ColorSwatch,
        count: Int
    ) -> [ParticleTarget] {
        let fg: (Double, Double, Double) = swatch.prefersDarkText
            ? (0.08, 0.09, 0.11)
            : (1.0, 0.96, 0.90)
        var result: [ParticleTarget] = []
        result.reserveCapacity(count)

        if swatch.motif == "sun" {
            let sunCount = count * 56 / 100
            let waterCount = count - sunCount
            for i in 0..<sunCount {
                let frac = (Double(i) + 0.5) / Double(max(1, sunCount))
                let dist = sqrt(frac) * 0.44
                let a = Double(i) * goldenAngle
                result.append(ParticleTarget(
                    x: cos(a) * dist,
                    y: -0.22 + sin(a) * dist,
                    radius: 1.7 + 0.9 * (1.0 - frac),
                    r: fg.0, g: fg.1, b: fg.2,
                    a: 0.28 + 0.62 * (1.0 - frac * 0.55),
                    motion: 0
                ))
            }
            let rows = 8
            for i in 0..<waterCount {
                let row = i % rows
                let rowFrac = Double(row) / Double(rows - 1)
                let colFrac = Double(i / rows) / Double(max(1, waterCount / rows))
                let halfWidth = 0.28 + rowFrac * 0.46
                let x = (colFrac * 2.0 - 1.0) * halfWidth + sin(Double(i) * 1.7) * 0.03
                let y = 0.25 + rowFrac * 0.56
                result.append(ParticleTarget(
                    x: x, y: y,
                    radius: 1.55 + rowFrac * 0.45,
                    r: fg.0, g: fg.1, b: fg.2,
                    a: (0.28 + 0.48 * (1.0 - abs(colFrac - 0.5) * 1.6)) * (1.0 - rowFrac * 0.25),
                    motion: 3
                ))
            }
            return result
        }

        // Cool / neutral wave ribbons.
        let ribbons = 5
        for i in 0..<count {
            let band = i % ribbons
            let t = Double(i / ribbons) / Double(max(1, count / ribbons))
            let x = (t * 2.0 - 1.0) * 0.96
            let baseY = -0.44 + Double(band) * 0.22
            let wave = sin(t * Double.pi * 2.6 + Double(band) * 0.9) * 0.14
            result.append(ParticleTarget(
                x: x,
                y: baseY + wave,
                radius: 1.6 + Double(band % 2) * 0.55,
                r: fg.0, g: fg.1, b: fg.2,
                a: 0.28 + 0.50 * (1.0 - abs(Double(band) - 2.0) * 0.28),
                motion: 3
            ))
        }
        return result
    }

    // MARK: - Math Helpers

    public static func rainbow(_ t: Double) -> (Double, Double, Double) {
        // Blue/violet troughs (240°) through cyan, emerald, amber to red crests (10°).
        let clamped = max(0, min(1, t))
        let hue = 240.0 - clamped * 230.0
        let s = 0.92
        let l = 0.56
        let c = (1.0 - abs(2.0 * l - 1.0)) * s
        let hPrime = (hue.truncatingRemainder(dividingBy: 360.0) + 360.0).truncatingRemainder(dividingBy: 360.0) / 60.0
        let x = c * (1.0 - abs(hPrime.truncatingRemainder(dividingBy: 2.0) - 1.0))
        let m = l - c * 0.5
        let (r1, g1, b1): (Double, Double, Double)
        switch Int(hPrime) {
        case 0: (r1, g1, b1) = (c, x, 0)
        case 1: (r1, g1, b1) = (x, c, 0)
        case 2: (r1, g1, b1) = (0, c, x)
        case 3: (r1, g1, b1) = (0, x, c)
        case 4: (r1, g1, b1) = (x, 0, c)
        default: (r1, g1, b1) = (c, 0, x)
        }
        return (r1 + m, g1 + m, b1 + m)
    }

    private static func latLonToUnit(lat: Double, lon: Double) -> (Double, Double, Double) {
        let rLat = lat * Double.pi / 180.0
        let rLon = lon * Double.pi / 180.0
        return (cos(rLat) * sin(rLon), -sin(rLat), cos(rLat) * cos(rLon))
    }

    private static func dot(_ a: (Double, Double, Double), _ b: (Double, Double, Double)) -> Double {
        a.0 * b.0 + a.1 * b.1 + a.2 * b.2
    }

    private static func cross(_ a: (Double, Double, Double), _ b: (Double, Double, Double)) -> (Double, Double, Double) {
        (a.1 * b.2 - a.2 * b.1, a.2 * b.0 - a.0 * b.2, a.0 * b.1 - a.1 * b.0)
    }

    private static func normalize(_ v: (Double, Double, Double)) -> (Double, Double, Double) {
        let len = sqrt(v.0 * v.0 + v.1 * v.1 + v.2 * v.2)
        guard len > 1e-8 else { return (0, 0, 1) }
        return (v.0 / len, v.1 / len, v.2 / len)
    }

    private static func slerp(
        from a: (Double, Double, Double),
        to b: (Double, Double, Double),
        t: Double
    ) -> (Double, Double, Double) {
        let d = max(-1.0, min(1.0, dot(a, b)))
        let omega = acos(d)
        if omega < 1e-4 {
            return normalize((a.0 + (b.0 - a.0) * t, a.1 + (b.1 - a.1) * t, a.2 + (b.2 - a.2) * t))
        }
        let s = sin(omega)
        let w1 = sin((1.0 - t) * omega) / s
        let w2 = sin(t * omega) / s
        return (a.0 * w1 + b.0 * w2, a.1 * w1 + b.1 * w2, a.2 * w1 + b.2 * w2)
    }
}
