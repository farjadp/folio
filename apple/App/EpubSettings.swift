import FolioLibrary
import SwiftUI

/// How the text of an EPUB is set, for every book. Kept beside the other preferences of this iPad.
@MainActor @Observable
final class EpubSettings {
    static let shared = EpubSettings()

    enum Margin: String, CaseIterable, Identifiable {
        case narrow, normal, wide
        var id: String { rawValue }
        var points: Double {
            switch self {
            case .narrow: 48
            case .normal: 68
            case .wide: 100
            }
        }
        var name: LocalizedStringKey {
            switch self {
            case .narrow: "Narrow"
            case .normal: "Normal"
            case .wide: "Wide"
            }
        }
    }
    enum Spacing: Double, CaseIterable, Identifiable {
        case book = 0, tight = 1.5, normal = 1.8, open = 2.2
        var id: Double { rawValue }
        var name: LocalizedStringKey {
            switch self {
            case .book: "Book"
            case .tight: "Tight"
            case .normal: "Normal"
            case .open: "Open"
            }
        }
    }
    struct Values: Equatable {
        var size = 20.0
        var face = EpubLook.Face.book
        var spacing = Spacing.book
        var margin = Margin.normal
    }
    static let sizes = 14.0 ... 36.0

    var values: Values {
        didSet {
            store.set(values.size, forKey: "epubSize")
            store.set(values.face.rawValue, forKey: "epubFont")
            store.set(values.spacing.rawValue, forKey: "epubSpacing")
            store.set(values.margin.rawValue, forKey: "epubMargin")
        }
    }
    @ObservationIgnored private let store: UserDefaults

    private init() {
        store = Preferences.testName.flatMap(UserDefaults.init(suiteName:)) ?? .standard
        var values = Values()
        if let size = store.object(forKey: "epubSize") as? Double, Self.sizes.contains(size) { values.size = size }
        values.face = store.string(forKey: "epubFont").flatMap(EpubLook.Face.init) ?? values.face
        values.spacing = (store.object(forKey: "epubSpacing") as? Double).flatMap(Spacing.init) ?? values.spacing
        values.margin = store.string(forKey: "epubMargin").flatMap(Margin.init) ?? values.margin
        self.values = values
    }
}

extension EpubLook.Face {
    var name: LocalizedStringKey {
        switch self {
        case .book: "The book's own"
        case .vazirmatn: "Vazirmatn"
        case .amiri: "Amiri"
        case .serif: "Crimson Pro"
        }
    }
}

/// Paper and type, beside the page so every change is seen at once.
struct EpubAppearance: View {
    /// On a small screen it is a sheet of its own, which may be too low for everything.
    var isSmall = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Group {
            if isSmall {
                ScrollView { choices.padding(.top, 36) }
                    .overlay(alignment: .topTrailing) { CloseButton { dismiss() } }
                    .presentationDetents([.height(500), .large])
            } else {
                choices.frame(width: 360)
            }
        }
        .presentationBackground(Palette.ivory)
        .presentationCompactAdaptation(.sheet)
        .preferredColorScheme(Preferences.shared.theme == .dark ? .dark : .light)
    }

    private var choices: some View {
        @Bindable var prefs = Preferences.shared
        @Bindable var settings = EpubSettings.shared
        return VStack(alignment: .leading, spacing: 18) {
            row("Paper") { Picker("Paper", selection: $prefs.theme) { ForEach(Theme.allCases) { Text($0.name).tag($0) } }.pickerStyle(.segmented) }
            row("Text size") {
                HStack(spacing: 12) {
                    step("Smaller text", "textformat.size.smaller", -2)
                    Text(settings.values.size, format: .number).font(.folio(16, .medium)).monospacedDigit().frame(minWidth: 40).accessibilityIdentifier("size")
                    step("Larger text", "textformat.size.larger", 2)
                }
            }
            HStack {
                Text("Font").font(.folio(14)).foregroundStyle(Palette.muted)
                Spacer()
                Picker("Font", selection: $settings.values.face) { ForEach(EpubLook.Face.allCases, id: \.self) { Text($0.name).tag($0) } }.pickerStyle(.menu).fixedSize()
            }
            row("Line spacing") { Picker("Line spacing", selection: $settings.values.spacing) { ForEach(EpubSettings.Spacing.allCases) { Text($0.name).tag($0) } }.pickerStyle(.segmented) }
            row("Margins") { Picker("Margins", selection: $settings.values.margin) { ForEach(EpubSettings.Margin.allCases) { Text($0.name).tag($0) } }.pickerStyle(.segmented) }
            if !isSmall { Toggle("One page at a time", isOn: $prefs.singlePage).font(.folio(15)) }
        }
        .foregroundStyle(Palette.text)
        .padding(20)
    }

    private func row(_ name: LocalizedStringKey, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(name).font(.folio(14)).foregroundStyle(Palette.muted)
            content()
        }
    }

    private func step(_ label: LocalizedStringKey, _ symbol: String, _ by: Double) -> some View {
        let to = EpubSettings.shared.values.size + by
        return Button { EpubSettings.shared.values.size = to } label: { Image(systemName: symbol).font(.system(size: 18)).frame(maxWidth: .infinity) }
            .buttonStyle(QuietButton()).disabled(!EpubSettings.sizes.contains(to)).accessibilityLabel(label)
    }
}
