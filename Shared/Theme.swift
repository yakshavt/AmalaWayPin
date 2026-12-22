import SwiftUI

/// Brand colours from docs/waypin/brand/README.md, plus the Amala UI colours (~/Desktop/amala-ui).
enum Theme {
    static let navy = Color(red: 0x14 / 255, green: 0x2b / 255, blue: 0x48 / 255)
    static let teal = Color(red: 0x00 / 255, green: 0xa3 / 255, blue: 0xa5 / 255)
    static let orange = Color(red: 0xfe / 255, green: 0x82 / 255, blue: 0x18 / 255)
    static let cream = Color(red: 0xf8 / 255, green: 0xe8 / 255, blue: 0xd6 / 255)

    /// Amala UI: buttons, titles and icons.
    static let amalaTeal = Color(red: 0x02 / 255, green: 0x94 / 255, blue: 0xA8 / 255)
    /// Amala UI: page background under the camera.
    static let page = Color(red: 0xF4 / 255, green: 0xF8 / 255, blue: 0xF9 / 255)
    /// Amala UI: pale teal card (frequently used, listening box).
    static let paleTeal = Color(red: 0xE8 / 255, green: 0xF3 / 255, blue: 0xF6 / 255)
}
