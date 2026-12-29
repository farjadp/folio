import FolioLibrary
import SwiftUI
import UniformTypeIdentifiers

/// Which files Folio takes, and why it refuses one. A new format changes this file, CFBundleDocumentTypes in Info.plist and the library.
enum BookFiles {
    /// Folio can open these.
    static let accepted: [UTType] = [.pdf, .epub]
    /// What the picker and a drop let through. The rest is not gray: the library reads the bytes and the reader gets the reason.
    static let selectable: [UTType] = accepted + [.data]

    static func reason(_ error: LibraryError?) -> LocalizedStringResource {
        switch error {
        case .unsupported: "It is not a PDF or an EPUB."
        case .corrupt: "The file is damaged and cannot be read."
        case .drm: "This EPUB is locked by its shop (DRM). Folio cannot open it. A copy without the lock works."
        case .tooLarge: "This EPUB is larger than Folio can open safely."
        case .password: "This PDF has a password. Save a copy without it and add that copy."
        case .noSpace: "The device is out of space."
        case .unreadable: "The file could not be read. If it is in iCloud Drive, download it first."
        default: "Something went wrong while saving. Try again."
        }
    }

    /// The best kind another app offers for a dropped or pasted file.
    static func best(of types: [UTType]) -> UTType? {
        types.first { type in accepted.contains { type.conforms(to: $0) } } ?? types.first { $0.conforms(to: .data) }
    }
}
