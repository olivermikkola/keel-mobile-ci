import SwiftUI
#if canImport(KeelHarness)
import KeelHarness
#endif

/// Above the message box after dictating: the words Keel may have misheard.
/// A tap shows what else it could have been. Nothing here blocks sending.
struct DictationDoubtsRow: View {
    @Binding var draft: String
    @Binding var doubts: [DictationCheck.Doubt]
    let edit: () -> Void

    private var shown: [DictationCheck.Doubt] {
        doubts.filter { DictationCheck.range(of: $0, in: draft) != nil }
    }

    var body: some View {
        if !shown.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Text("Heard right?").font(.footnote).foregroundStyle(.secondary)
                    ForEach(shown) { doubt in
                        Menu {
                            ForEach(doubt.alternatives, id: \.self) { word in
                                Button(word) { DictationCheck.replace(doubt, with: word, in: &draft, doubts: &doubts) }
                            }
                            Button { drop(doubt); edit() } label: { Label("Type it myself", systemImage: "keyboard") }
                            Button { drop(doubt) } label: { Label("Keep \u{201C}\(doubt.word)\u{201D}", systemImage: "checkmark") }
                        } label: {
                            Text(doubt.word).underline(pattern: .dot).font(.footnote.weight(.medium))
                                .padding(.horizontal, 12).frame(minHeight: 44)
                                .background(KeelStyle.surface, in: Capsule())
                        }
                        .accessibilityLabel("Check the word \(doubt.word)")
                        .accessibilityIdentifier("dictationDoubt")
                    }
                }.padding(.horizontal, 10)
            }
        }
    }

    private func drop(_ doubt: DictationCheck.Doubt) { doubts.removeAll { $0.id == doubt.id } }
}
