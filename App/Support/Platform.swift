import SwiftUI
import UIKit

enum Platform {
    /// "iPhone" or "iPad", for on-screen text.
    static var deviceName: String { isPad ? "iPad" : "iPhone" }

    static var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }
}

extension View {
    /// Small centred titles.
    func inlineTitle() -> some View {
        navigationBarTitleDisplayMode(.inline)
    }

    /// Pointer highlight on iPad.
    func pointerHighlight() -> some View {
        hoverEffect(.highlight)
    }
}

extension ToolbarItemPlacement {
    static var leadingBar: ToolbarItemPlacement { .topBarLeading }
    static var trailingBar: ToolbarItemPlacement { .topBarTrailing }
}
