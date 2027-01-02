import SwiftUI
#if canImport(KeelHarness)
import KeelHarness
#endif

/// What the Studio is making right now.
enum StudioMode: String, CaseIterable, Identifiable {
    case image, video, carousel
    var id: String { rawValue }

    var title: String {
        switch self {
        case .image: return "Image"
        case .video: return "Video"
        case .carousel: return "Carousel"
        }
    }

    var symbol: String {
        switch self {
        case .image: return "photo.on.rectangle.angled"
        case .video: return "film"
        case .carousel: return "square.stack"
        }
    }

    static let lastKey = "studioMode"
}

/// One place to make things: pictures, narrated videos and carousels, each
/// with presets so a small model knows the tone and what every line is for.
/// The three makers are the same screens as before; the Studio switches
/// between them and remembers the last one.
struct CreativeStudioView: View {
    @State private var mode: StudioMode
    /// Photos from "Send to Keel" go to the studio they were sent to, once.
    @State private var shareUsed = false
    private let shared: [Data]
    private let sharedAbout: String

    init(start: StudioMode? = nil, shared: [Data] = [], sharedAbout: String = "") {
        let last = UserDefaults.standard.string(forKey: StudioMode.lastKey).flatMap(StudioMode.init(rawValue:))
        _mode = State(initialValue: start ?? last ?? .image)
        self.shared = shared
        self.sharedAbout = sharedAbout
    }

    var body: some View {
        Group {
            switch mode {
            case .image:
                ImagesView(mode: $mode)
            case .video:
                VideosView(shared: shareUsed ? [] : shared, sharedAbout: shareUsed ? "" : sharedAbout, mode: $mode)
            case .carousel:
                CarouselsView(shared: shareUsed ? [] : shared, sharedAbout: shareUsed ? "" : sharedAbout, mode: $mode)
            }
        }
        .onChange(of: mode) { _, next in
            shareUsed = true
            UserDefaults.standard.set(next.rawValue, forKey: StudioMode.lastKey)
        }
    }
}

/// Image · Video · Carousel, at the top of each studio.
struct StudioModeBar: View {
    @Binding var mode: StudioMode
    var disabled = false

    var body: some View {
        HStack(spacing: 8) {
            ForEach(StudioMode.allCases) { option in
                let on = option == mode
                Button { withAnimation(.snappy) { mode = option } } label: {
                    Label(AppText.local(option.title), systemImage: option.symbol)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .foregroundStyle(on ? KeelStyle.background : Color.primary)
                        .background(on ? KeelStyle.accent : KeelStyle.surface, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("studioMode-\(option.rawValue)")
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .disabled(disabled)
        .opacity(disabled ? 0.5 : 1)
    }
}

/// A row of preset cards: "Your own" first, then the presets for this kind.
/// Picking one shows its short fields in place of the free text box.
struct StudioPresetStrip: View {
    let kind: StudioPreset.Kind
    @Binding var selected: String?
    var disabled = false
    var onPick: (StudioPreset?) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Start with").font(.headline)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    card(title: "Your own", summary: "Write it in your words", symbol: "text.cursor", on: selected == nil, id: "own") {
                        selected = nil; onPick(nil)
                    }
                    ForEach(StudioPreset.options(kind)) { preset in
                        card(title: preset.title, summary: preset.summary, symbol: preset.symbol, on: selected == preset.id, id: preset.id) {
                            selected = preset.id; onPick(preset)
                        }
                    }
                }
            }
        }
        .disabled(disabled)
    }

    private func card(title: String, summary: String, symbol: String, on: Bool, id: String,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: symbol).font(.title3.weight(.semibold)).foregroundStyle(KeelStyle.accent)
                    .frame(width: 36, height: 36)
                    .background(KeelStyle.accent.opacity(0.14), in: Circle())
                Text(AppText.local(title)).font(.subheadline.weight(.semibold)).foregroundStyle(.primary).lineLimit(1)
                Text(AppText.local(summary)).font(.caption).foregroundStyle(.secondary).lineLimit(2, reservesSpace: true)
                    .multilineTextAlignment(.leading)
            }
            .padding(12)
            .frame(width: 140, alignment: .leading)
            .background(KeelStyle.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(on ? KeelStyle.accent : Color.clear, lineWidth: 2))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("preset-\(id)")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A preset's fields: a few short answers the Studio turns into the brief.
struct StudioPresetFields: View {
    let preset: StudioPreset
    @Binding var values: [String: String]
    var disabled = false
    /// Leave the preset and edit the sentence it made.
    var editAsText: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(preset.fields, id: \.id) { field in
                VStack(alignment: .leading, spacing: 4) {
                    Text(field.required ? AppText.local(field.label) : String(localized: "\(AppText.local(field.label)) · optional"))
                        .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    TextField(AppText.local(field.placeholder), text: Binding(
                        get: { values[field.id] ?? "" },
                        set: { values[field.id] = String($0.prefix(StudioPreset.maxFieldCharacters)) }))
                        .padding(12)
                        .background(KeelStyle.background.opacity(0.6), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .accessibilityIdentifier("presetField-\(field.id)")
                }
            }
            if !preset.photoHint.isEmpty {
                Label(AppText.local(preset.photoHint), systemImage: "photo.stack").font(.footnote).foregroundStyle(.secondary)
            }
            if let editAsText, preset.brief(values) != nil {
                Button("Edit as text", action: editAsText).font(.footnote.weight(.medium))
                    .accessibilityIdentifier("presetEditAsText")
            }
        }
        .disabled(disabled)
    }
}
