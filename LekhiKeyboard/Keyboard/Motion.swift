//
//  Motion.swift
//  LekhiKeyboard
//
//  One motion language for the bar and its panels, after Hex's keyboard
//  (github.com/anomalyco/hex, MIT): springs with no bounce, things arriving
//  settle in 0.3 s and things leaving go a fifth quicker, and anything that
//  appears in place grows from 96% as it fades in. Under Reduce Motion it is
//  a short fade and nothing else.
//

import SwiftUI

enum Motion {
    /// Things arriving.
    static let settle: TimeInterval = 0.3
    /// Things leaving, a fifth quicker.
    static let settleExit: TimeInterval = 0.24
    /// Reduce Motion: a fade and nothing else.
    static let reducedFade: TimeInterval = 0.18
    /// How small something is as it arrives and leaves.
    static let arrivalScale: CGFloat = 0.96

    static func arrive(_ reduced: Bool) -> Animation {
        reduced ? .easeOut(duration: reducedFade) : .spring(duration: settle, bounce: 0)
    }

    static func leave(_ reduced: Bool) -> Animation {
        reduced ? .easeOut(duration: reducedFade) : .spring(duration: settleExit, bounce: 0)
    }

    /// Appear in place: fade in while growing from 96%, leave the same way a
    /// fifth quicker.
    static func inPlace(_ reduced: Bool) -> AnyTransition {
        if reduced { return .opacity.animation(arrive(true)) }
        let shape = AnyTransition.opacity.combined(with: .scale(scale: arrivalScale))
        return .asymmetric(
            insertion: shape.animation(arrive(false)),
            removal: shape.animation(leave(false))
        )
    }
}
