import Foundation

/// Optional packs use the same verified import path and memory limits as a pasted link.
public struct ImagePreset: Identifiable, Sendable {
    public let name: String
    public let repository: String
    public let revision: String
    public let bytes: Int64
    public let credit: String
    public var id: String { repository }
    public var link: String { "https://huggingface.co/\(repository)/tree/\(revision)" }

    public static let options = [
        ImagePreset(name: "Photography · Stable Yogi V9",
                    repository: "LocalMuseAI/coreml-realism-by-stable-yogi-sd15-v9-lcm-6bit",
                    revision: "0373bbb77ffffe9317e339ab66d521527435c177", bytes: 995_564_730,
                    credit: "Stable Yogi · Core ML by LocalMuse · OpenRAIL++"),
        ImagePreset(name: "Standard · epiCRealism",
                    repository: "darkmaniac7/TokForge-epiCRealism-CoreML-6bit",
                    revision: "21fbfecc70581f7806a698b2e6bda1c8eec1e635", bytes: 889_147_002,
                    credit: "epinikion · Core ML by TokForge · OpenRAIL-M and creator terms")
    ]

    public static func matching(source: String) -> ImagePreset? {
        options.first { $0.repository.caseInsensitiveCompare(source) == .orderedSame }
    }
}
