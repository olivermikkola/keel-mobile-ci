import Foundation

/// Features held back from Keel Mobile 1.1 so they can get dedicated real-device
/// polish and App Store review prep in 1.2.
///
/// Reverting this PR (and restoring HealthKit entitlements/usage descriptions)
/// re-enables everything cleanly for 1.2.
enum Release12Features {
    static let healthApp = false
    static let roomPlanAnd3D = false
    static let imageEnhancerAndPresets = false
}
