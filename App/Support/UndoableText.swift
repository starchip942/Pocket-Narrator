import SwiftUI

/// Replaces everything in the text box as one edit the system can undo: three-finger swipe left, three-finger
/// double tap, shake, or ⌘Z. Setting a TextEditor's text from code erases its undo history instead.
@MainActor
final class UndoableText {
    private let marker = UIView()
    private var shortcuts: (leading: [UIBarButtonItemGroup], trailing: [UIBarButtonItemGroup])?

    /// Goes behind the TextEditor, to find the text view inside it.
    var finder: some View { Finder(marker: marker) }

    /// The text box's text afterwards, or nil if the text view wasn't found (nothing is changed then).
    func replaceAll(with new: String) -> String? {
        guard let view = textView,
              let all = view.textRange(from: view.beginningOfDocument, to: view.endOfDocument) else { return nil }
        // The undo gesture goes to whichever view has the keyboard.
        view.becomeFirstResponder()
        view.replace(all, withText: new)
        view.selectedRange = NSRange(location: 0, length: 0)
        return view.text
    }

    /// iPad's undo, redo and paste buttons. They sit on the on-screen keyboard, or in a bar that floats over the
    /// screen's bottom edge, covering the tab bar, when a hardware keyboard is used (which has ⌘Z and ⌘V for them).
    /// Without them that bar doesn't show.
    func showShortcuts(_ show: Bool) {
        guard let item = textView?.inputAssistantItem else { return }
        if shortcuts == nil { shortcuts = (item.leadingBarButtonGroups, item.trailingBarButtonGroups) }
        item.leadingBarButtonGroups = show ? shortcuts?.leading ?? [] : []
        item.trailingBarButtonGroups = show ? shortcuts?.trailing ?? [] : []
    }

    /// The text view nearest to the marker.
    var textView: UITextView? {
        var parent = marker.superview
        while let current = parent {
            if let found = Self.firstTextView(in: current) { return found }
            parent = current.superview
        }
        return nil
    }

    private static func firstTextView(in view: UIView) -> UITextView? {
        if let found = view as? UITextView { return found }
        for child in view.subviews {
            if let found = firstTextView(in: child) { return found }
        }
        return nil
    }

    private struct Finder: UIViewRepresentable {
        let marker: UIView
        func makeUIView(context: Context) -> UIView {
            marker.isUserInteractionEnabled = false
            return marker
        }
        func updateUIView(_ view: UIView, context: Context) {}
    }
}
