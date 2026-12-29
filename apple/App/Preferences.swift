import FolioCore
import SwiftUI

enum Theme: String, CaseIterable, Identifiable {
    case white, light, sepia, dark
    var id: String { rawValue }
    var name: LocalizedStringKey {
        switch self {
        case .white: "White"
        case .light: "Ivory"
        case .sepia: "Sepia"
        case .dark: "Night"
        }
    }
}

enum InterfaceFont: String, CaseIterable, Identifiable {
    case vazirmatn, classic, system
    var id: String { rawValue }
    var name: LocalizedStringKey {
        switch self {
        case .vazirmatn: "Vazirmatn"
        case .classic: "Classic book"
        case .system: "System font"
        }
    }
}

enum TextSize: Double, CaseIterable, Identifiable {
    case small = 0.9, normal = 1, large = 1.15, larger = 1.3
    var id: Double { rawValue }
    var name: LocalizedStringKey {
        switch self {
        case .small: "Small"
        case .normal: "Normal"
        case .large: "Large"
        case .larger: "Larger"
        }
    }
}

enum Sort: String, CaseIterable, Identifiable {
    case recent, title, author, added
    var id: String { rawValue }
    var name: LocalizedStringKey {
        switch self {
        case .recent: "Last read"
        case .title: "Title"
        case .author: "Author"
        case .added: "Date added"
        }
    }
}

enum NotebookSort: String, CaseIterable, Identifiable {
    case recent, title, mine
    var id: String { rawValue }
    var name: LocalizedStringKey {
        switch self {
        case .recent: "Last used"
        case .title: "Title"
        case .mine: "My order"
        }
    }
}

enum Ambience: String, CaseIterable, Identifiable {
    case off, rain, brown
    var id: String { rawValue }
    var name: LocalizedStringKey {
        switch self {
        case .off: "Off"
        case .rain: "Rain"
        case .brown: "Soft noise"
        }
    }
}

/// How a page goes over.
enum TurnStyle: String, CaseIterable, Identifiable {
    case curl, fade, none
    var id: String { rawValue }
    var name: LocalizedStringKey {
        switch self {
        case .curl: "Like paper"
        case .fade: "Fade"
        case .none: "At once"
        }
    }
}

/// How Folio looks and behaves on this device. Never leaves it, and holds no book text and no keys.
@MainActor @Observable
final class Preferences {
    static let shared = Preferences()

    static var testName: String? {
        #if DEBUG
        ProcessInfo.processInfo.environment["FOLIO_TEST_LIBRARY"]
        #else
        nil
        #endif
    }

    /// No iPhone works with an Apple Pencil, so there a finger is the only pen. This is about the hardware, not about the layout.
    static let hasPencil = UIDevice.current.userInterfaceIdiom != .phone

    @ObservationIgnored private let store: UserDefaults

    var theme: Theme { didSet { store.set(theme.rawValue, forKey: "theme") } }
    /// Also gives the pages of a PDF the paper color. Only on the screen; the file stays as it is.
    var tintsPages: Bool { didSet { store.set(tintsPages, forKey: "tintsPages") } }
    var font: InterfaceFont { didSet { store.set(font.rawValue, forKey: "font") } }
    var textSize: TextSize { didSet { store.set(textSize.rawValue, forKey: "textSize") } }
    var singlePage: Bool { didSet { store.set(singlePage, forKey: "singlePage") } }
    var sort: Sort { didSet { store.set(sort.rawValue, forKey: "sort") } }
    var notebookSort: NotebookSort { didSet { store.set(notebookSort.rawValue, forKey: "notebookSort") } }
    var markColor: AnnotationColor { didSet { store.set(markColor.rawValue, forKey: "markColor") } }
    var fingerDraws: Bool { didSet { store.set(fingerDraws, forKey: "fingerDraws") } }
    /// The margin beside the book: open, its part of the room, and whether it lies on the other side than usual.
    var marginOpen: Bool { didSet { store.set(marginOpen, forKey: "marginOpen") } }
    var marginShare: Double { didSet { store.set(marginShare, forKey: "marginShare") } }
    var marginFlipped: Bool { didSet { store.set(marginFlipped, forKey: "marginFlipped") } }
    /// Text boxes, pictures and stickers beside the pen.
    var advancedWriting: Bool { didSet { store.set(advancedWriting, forKey: "advancedWriting") } }
    /// The reader's own words in the handwriting font, when this app has one.
    var handwriting: Bool { didSet { store.set(handwriting, forKey: "handwriting") } }
    /// For the next inserted sheet.
    var paperStyle: PaperStyle { didSet { store.set(paperStyle.rawValue, forKey: "paperStyle") } }
    var staysAwake: Bool { didSet { store.set(staysAwake, forKey: "staysAwake") } }
    var turnStyle: TurnStyle { didSet { store.set(turnStyle.rawValue, forKey: "turnStyle") } }
    var pageSound: Bool { didSet { store.set(pageSound, forKey: "pageSound") } }
    var ambience: Ambience { didSet { store.set(ambience.rawValue, forKey: "ambience") } }
    var volume: Double { didSet { store.set(volume, forKey: "volume") } }
    var keepsStatistics: Bool { didSet { store.set(keepsStatistics, forKey: "keepsStatistics") } }
    /// Minutes a day. 0 means no goal.
    var dailyGoal: Int { didSet { store.set(dailyGoal, forKey: "dailyGoal") } }

    /// The reader has not yet shown that the connection code is kept somewhere. The code itself is only in the Keychain.
    var codeIsUnsaved: Bool { didSet { store.set(codeIsUnsaved, forKey: "codeIsUnsaved") } }

    private init() {
        let store = Self.testName.flatMap(UserDefaults.init(suiteName:)) ?? .standard
        self.store = store
        func choice<T: RawRepresentable>(_ key: String, _ fallback: T) -> T { (store.object(forKey: key) as? T.RawValue).flatMap(T.init) ?? fallback }
        func flag(_ key: String, _ fallback: Bool) -> Bool { store.object(forKey: key) as? Bool ?? fallback }
        theme = choice("theme", .light)
        tintsPages = flag("tintsPages", false)
        font = choice("font", .vazirmatn)
        textSize = choice("textSize", .normal)
        singlePage = flag("singlePage", false)
        sort = choice("sort", .recent)
        notebookSort = choice("notebookSort", .recent)
        markColor = choice("markColor", .sun)
        // Without a Pencil the reader says so first, see `ReaderView.takePen`.
        fingerDraws = flag("fingerDraws", Self.hasPencil && !UIPencilInteraction.prefersPencilOnlyDrawing)
        var opensMargin = true
        #if DEBUG
        // Older tests touch the book at places that a margin would move.
        opensMargin = ProcessInfo.processInfo.environment["FOLIO_TEST_NO_MARGIN"] == nil
        #endif
        marginOpen = flag("marginOpen", opensMargin)
        marginShare = store.object(forKey: "marginShare") as? Double ?? MarginLayout.share
        marginFlipped = flag("marginFlipped", false)
        advancedWriting = flag("advancedWriting", false)
        handwriting = flag("handwriting", true)
        paperStyle = choice("paperStyle", .ruled)
        staysAwake = flag("staysAwake", false)
        turnStyle = choice("turnStyle", .curl)
        // Obeys the silent switch, see Sound.
        pageSound = flag("pageSound", true)
        ambience = choice("ambience", .off)
        volume = store.object(forKey: "volume") as? Double ?? 0.4
        keepsStatistics = flag("keepsStatistics", true)
        dailyGoal = store.object(forKey: "dailyGoal") as? Int ?? 0
        codeIsUnsaved = flag("codeIsUnsaved", false)
        #if DEBUG
        if let wanted = ProcessInfo.processInfo.environment["FOLIO_TEST_AMBIENCE"].flatMap(Ambience.init) { ambience = wanted }
        #endif
    }
}
