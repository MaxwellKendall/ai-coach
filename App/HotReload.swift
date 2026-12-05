//
//  HotReload.swift — the app's half of Swift hot reload. Copied from ~/dev/factory/templates/hotreload/app/.
//
//  The engine that recompiles a saved file and swaps it into the running app is never linked into this binary: it is
//  inserted at launch, in the simulator only, by `node ~/dev/factory/bin/hotreload.js start`. This file is the one
//  piece that has to live in the app, because only the app can tell SwiftUI to draw again.
//
//  Swapping a function's implementation does not invalidate any view: SwiftUI re-runs a body when something the view
//  read in that body changes. So a screen ends its body with one line:
//
//      struct HomeView: View {
//          var body: some View {
//              VStack { … }
//                  .hotReload()      // ← nothing in release
//          }
//      }
//
//  Reading `HotReloadStore.shared.generation` while the body runs is what registers the view with Observation, so the
//  next reload re-runs that body — with the new code, on the same screen, with its state intact. In a release build
//  `hotReload()` returns the view untouched and `HotReloadStore` does not exist.
//
//  A property wrapper would read better, but `@ObservedObject`'s initializer is main-actor isolated, so a view in a
//  nonisolated context cannot give it a default value under Swift 6 ("return from initializer without initializing
//  all stored properties"). A modifier runs inside the body, which is already `@MainActor`.
//
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

public extension View {
    /// Redraws this view whenever hot reload swaps in new code. No effect in release.
    @MainActor func hotReload() -> some View {
        #if DEBUG
        // The environment value makes the read a real use of the value, not something a compiler may drop, and
        // carries the invalidation down the subtree. It changes no layout and resets no state.
        return environment(\.hotReloadGeneration, HotReloadStore.shared.generation)
        #else
        return self
        #endif
    }
}

#if DEBUG
/// Counts the reloads the engine reports. One object, on the main actor, read by every screen that opted in.
@MainActor @Observable
public final class HotReloadStore {
    public static let shared = HotReloadStore()

    /// Bumped once per successful injection. A body that reads this re-runs when it changes.
    public private(set) var generation = 0

    private init() {
        // Posted by the engine after each successful injection. The name is its public contract. The block must not
        // capture a non-Sendable `self`, so it goes back through `shared`.
        NotificationCenter.default.addObserver(
            forName: Notification.Name("INJECTION_BUNDLE_NOTIFICATION"),
            object: nil,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated { HotReloadStore.shared.reloaded() }
        }
    }

    private func reloaded() {
        generation += 1
        Self.redrawUIKit()
    }

    /// SwiftUI is invalidated by `generation`; anything hosted in UIKit has to be told to lay out and draw again.
    private static func redrawUIKit() {
        #if canImport(UIKit)
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows {
                window.setNeedsLayout()
                var controller = window.rootViewController
                while let current = controller {
                    current.view.setNeedsLayout()
                    current.view.setNeedsDisplay()
                    controller = current.presentedViewController
                }
            }
        }
        #endif
    }
}

private struct HotReloadGenerationKey: EnvironmentKey {
    static let defaultValue = 0
}

public extension EnvironmentValues {
    /// How many hot reloads have landed. Present so `hotReload()` has somewhere real to put the value it read.
    var hotReloadGeneration: Int {
        get { self[HotReloadGenerationKey.self] }
        set { self[HotReloadGenerationKey.self] = newValue }
    }
}
#endif
