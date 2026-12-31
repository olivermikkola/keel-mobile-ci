import Foundation

/// Finished code that is switched off until it has been tried on a real device.
/// Health also needs its entitlement, its usage descriptions and the build
/// setting `KEEL_ENABLE_HEALTH`; room scanning needs its camera text back (#276).
enum Release12Features {
    static let healthApp = false
    static let roomPlanAnd3D = false
    /// The two optional third-party image model packs (about 1 GB each, with their own licence terms).
    static let imagePresets = false
}
