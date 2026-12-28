import SwiftUI

/// How much room the window has. Taken from the size classes, so a narrow window on an iPad gets the same layout as a phone.
enum Room {
    /// An iPad in full screen: the rail, two pages, a panel beside the book.
    case wide
    /// Narrow and high, like a phone held upright.
    case tall
    /// Little height, like a phone on its side.
    case low

    /// Space between the edge of a screen and what is on it.
    var margin: CGFloat { self == .wide ? 32 : 20 }
}

extension EnvironmentValues {
    /// Read it in a screen, not in a sheet: a sheet has size classes of its own.
    var room: Room { verticalSizeClass == .compact ? .low : horizontalSizeClass == .compact ? .tall : .wide }
}
