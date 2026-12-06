//
//  ContainingAppOpener.swift
//  LekhiKeyboard
//
//  Opens the Lekhi app from the keyboard, after Hex
//  (github.com/anomalyco/hex, MIT).
//
//  A keyboard extension has no working way to open a URL: SwiftUI `Link`,
//  the `openURL` action and `extensionContext.open` all do nothing in one.
//  The extension process still has a `UIApplication` at the end of its
//  responder chain, and its `open(_:options:completionHandler:)` works. That
//  method is marked unavailable to extensions at compile time, so it is called
//  through the Objective-C runtime. (`openURL:` alone does nothing since
//  iOS 18.)
//

import UIKit

@MainActor
enum ContainingAppOpener {
    private typealias OpenFunction = @convention(c) (
        AnyObject, Selector, NSURL, NSDictionary, AnyObject?
    ) -> Void

    /// Opens `url`. Returns whether there was anything to open it with.
    @discardableResult
    static func open(_ url: URL, from responder: UIResponder) -> Bool {
        let selector = NSSelectorFromString("openURL:options:completionHandler:")
        guard let application = application(from: responder),
              application.responds(to: selector) else {
            return false
        }
        let implementation = application.method(for: selector)
        let open = unsafeBitCast(implementation, to: OpenFunction.self)
        open(application, selector, url as NSURL, NSDictionary(), nil)
        return true
    }

    private static func application(from responder: UIResponder) -> UIResponder? {
        var current: UIResponder? = responder
        while let candidate = current {
            if candidate.isKind(of: UIApplication.self) {
                return candidate
            }
            current = candidate.next
        }
        return (UIApplication.self as AnyObject).value(forKey: "sharedApplication") as? UIResponder
    }
}
