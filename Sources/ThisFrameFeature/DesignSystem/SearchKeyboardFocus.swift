import SwiftUI
#if canImport(UIKit)
import UIKit
#endif
#if canImport(AppKit)
import AppKit
#endif

/// Cross-platform request to focus the native search field.
///
/// The search tab and the search field live in different parts of the view
/// hierarchy (a tab bar / sidebar owns the tap, SwiftUI's `.searchable` owns
/// the field). A process-wide centre is the smallest reliable bridge: the tab
/// control posts a request, `SearchView` consumes it and asks the *native*
/// responder to become first responder — no custom text field, no fake keyboard.
@MainActor
@Observable
final class SearchFocusCenter {
    static let shared = SearchFocusCenter()

    /// A fresh value per request so repeated taps on an already-selected tab
    /// are never coalesced by SwiftUI.
    private(set) var requestID = UUID()

    private init() {}

    func request() {
        requestID = UUID()
    }
}

/// Attach to the search screen. Watches `SearchFocusCenter` and focuses the
/// system search field using the platform's first-responder API.
struct SearchKeyboardFocusModifier: ViewModifier {
    @State private var handledRequest: UUID?
    @State private var retryTask: Task<Void, Never>?

    func body(content: Content) -> some View {
        content
            // The modifier's identity is stable while the tab stays mounted;
            // only a NEW request moves focus, so SwiftUI re-renders cannot
            // dismiss the keyboard a frame after it opened.
            .onChange(of: SearchFocusCenter.shared.requestID) { _, requestID in
                consume(requestID)
            }
            .onAppear {
                // A request can land while the screen is still mounting (the
                // first tap opens the tab, the second one asks for focus):
                // onChange would never fire for a value set before we existed.
                consume(SearchFocusCenter.shared.requestID)
            }
    }

    private func consume(_ requestID: UUID) {
        guard requestID != handledRequest else { return }
        handledRequest = requestID
        // The native field may take a beat to exist after the tab appears:
        // retry a few times instead of giving up after one run loop turn.
        retryTask?.cancel()
        retryTask = Task { @MainActor in
            for delay in [0, 100, 250, 500] {
                if delay > 0 { try? await Task.sleep(for: .milliseconds(delay)) }
                if focusNativeSearchField() { return }
            }
        }
    }

    @discardableResult
    private func focusNativeSearchField() -> Bool {
        #if canImport(UIKit) && !os(macOS)
        guard let window = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .flatMap(\.windows)
            .first(where: { $0.isKeyWindow })
            ?? UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .flatMap(\.windows)
                .first
        else { return false }

        #if os(iOS) || os(visionOS)
        if let searchBar = Self.firstSearchBar(in: window) {
            // `UISearchBar.searchTextField` is public API since iOS 13.
            return searchBar.searchTextField.becomeFirstResponder()
        }
        #endif
        // tvOS/visionOS: the system search field is a plain text field
        // rather than a UISearchBar (UISearchBar is unavailable on tvOS).
        if let textField = Self.firstTextField(in: window) {
            return textField.becomeFirstResponder()
        }
        return false
        #elseif canImport(AppKit)
        guard let window = NSApp.keyWindow ?? NSApp.windows.first(where: { $0.isKeyWindow }) else { return false }
        // SwiftUI puts the `.searchable` field in the toolbar, which is a
        // sibling of contentView under the window's theme frame. Starting
        // from the content view's superview finds both.
        let root = window.contentView?.superview ?? window.contentView
        guard let field = Self.firstSearchField(in: root) else { return false }
        return window.makeFirstResponder(field)
        #else
        return false
        #endif
    }

    #if canImport(UIKit) && !os(macOS)
    #if os(iOS) || os(visionOS)
    private static func firstSearchBar(in view: UIView) -> UISearchBar? {
        if let bar = view as? UISearchBar { return bar }
        for subview in view.subviews {
            if let bar = firstSearchBar(in: subview) { return bar }
        }
        return nil
    }
    #endif

    private static func firstTextField(in view: UIView) -> UITextField? {
        if let field = view as? UITextField { return field }
        for subview in view.subviews {
            if let field = firstTextField(in: subview) { return field }
        }
        return nil
    }
    #endif

    #if canImport(AppKit)
    private static func firstSearchField(in view: NSView?) -> NSSearchField? {
        guard let view else { return nil }
        if let field = view as? NSSearchField { return field }
        for subview in view.subviews {
            if let field = firstSearchField(in: subview) { return field }
        }
        return nil
    }
    #endif
}

extension View {
    /// Focuses the native search field when the user double-taps the search
    /// entry (tab bar or macOS sidebar). Safe to attach to any screen: it is
    /// inert until requested.
    func searchKeyboardFocus() -> some View {
        modifier(SearchKeyboardFocusModifier())
    }
}
