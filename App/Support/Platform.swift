import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// The few places iPhone/iPad and the native Mac app differ, in one spot, so views stay shared.
enum Platform {
    /// The native Mac app, or the iPad app running on a Mac.
    static var isMac: Bool {
        #if os(macOS)
        return true
        #else
        return ProcessInfo.processInfo.isiOSAppOnMac
        #endif
    }

    /// "iPhone", "iPad" or "Mac", for on-screen text.
    static var deviceName: String {
        #if os(macOS)
        return "Mac"
        #else
        if ProcessInfo.processInfo.isiOSAppOnMac { return "Mac" }
        return UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        #endif
    }
}

extension View {
    /// Small centred titles on iPhone/iPad; the Mac uses its window title bar.
    func inlineTitle() -> some View {
        #if os(iOS)
        return navigationBarTitleDisplayMode(.inline)
        #else
        return self
        #endif
    }

    /// Mac sheets don't size themselves like iPhone/iPad sheets; give them a comfortable size there.
    func macSheetSize(width: CGFloat = 480, height: CGFloat = 600) -> some View {
        #if os(macOS)
        return frame(minWidth: width, idealWidth: width, minHeight: height, idealHeight: height)
        #else
        return self
        #endif
    }

    /// Pointer highlight on iPad; the Mac has its own.
    func pointerHighlight() -> some View {
        #if os(iOS)
        return hoverEffect(.highlight)
        #else
        return self
        #endif
    }
}

extension ToolbarItemPlacement {
    static var leadingBar: ToolbarItemPlacement {
        #if os(iOS)
        return .topBarLeading
        #else
        return .navigation
        #endif
    }

    static var trailingBar: ToolbarItemPlacement {
        #if os(iOS)
        return .topBarTrailing
        #else
        return .primaryAction
        #endif
    }
}
