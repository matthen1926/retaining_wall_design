import Foundation
import CoreGraphics

struct AnimTransform {
    var dx: CGFloat = 0
    var dy: CGFloat = 0
    var rotation: CGFloat = 0
    var sx: CGFloat = 1
    var sy: CGFloat = 1

    static let identity = AnimTransform()
}

/// Procedural loop animations applied to the sticker subject.
/// Every animation is the identity at t = 0, because WhatsApp shows the first
/// frame as the resting image ("the first frame should say it all").
enum StickerAnimation: String, CaseIterable {
    case none, bounce, shake, pulse, wobble, float, spin, pop, jelly, heartbeat

    var frameCount: Int {
        switch self {
        case .none: return 1
        case .spin: return 24
        default: return 18
        }
    }

    /// Seconds per frame. WhatsApp needs ≥ 8 ms per frame and ≤ 10 s total.
    var frameDuration: Double {
        switch self {
        case .spin: return 0.06
        case .shake: return 0.06
        default: return 0.08
        }
    }

    /// How much to shrink the subject so the motion never leaves the canvas.
    var safeScale: CGFloat {
        switch self {
        case .none: return 1
        case .spin: return 0.74
        case .pop, .pulse, .heartbeat, .jelly: return 0.86
        default: return 0.9
        }
    }

    /// `t` runs from 0 (inclusive) to 1 (exclusive) over one loop.
    func transform(at t: Double) -> AnimTransform {
        let twoPi = 2 * Double.pi
        var tr = AnimTransform()
        switch self {
        case .none:
            break
        case .bounce:
            tr.dy = CGFloat(-abs(sin(twoPi * t)) * 30)
            let squash = 0.05 * sin(2 * twoPi * t)
            tr.sx = CGFloat(1 + squash)
            tr.sy = CGFloat(1 - squash)
        case .shake:
            let s = sin(4 * twoPi * t)
            tr.dx = CGFloat(s * 10)
            tr.rotation = CGFloat(s * 0.06)
        case .pulse:
            let s = CGFloat(1 + 0.08 * sin(twoPi * t))
            tr.sx = s; tr.sy = s
        case .wobble:
            tr.rotation = CGFloat(sin(twoPi * t) * 0.18)
        case .float:
            tr.dy = CGFloat(sin(twoPi * t) * 14)
            tr.rotation = CGFloat(sin(twoPi * t) * 0.04)
        case .spin:
            tr.rotation = CGFloat(twoPi * t)
        case .pop:
            let s = CGFloat(1 + 0.15 * sin(2 * twoPi * t) * (1 - t))
            tr.sx = s; tr.sy = s
        case .jelly:
            let s = 0.08 * sin(2 * twoPi * t)
            tr.sx = CGFloat(1 + s)
            tr.sy = CGFloat(1 - s)
        case .heartbeat:
            let s = t < 0.5 ? CGFloat(1 + 0.1 * max(0, sin(2 * twoPi * t))) : 1
            tr.sx = s; tr.sy = s
        }
        return tr
    }
}
