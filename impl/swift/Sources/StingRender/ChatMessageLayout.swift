import Foundation

enum ChatMessageLayout {
    static func gutter(width: Double) -> Double { min(8, max(0, width) * 0.02) }
    static func availableWidth(_ width: Double) -> Double {
        max(0, width - 2 * gutter(width: width))
    }
}
