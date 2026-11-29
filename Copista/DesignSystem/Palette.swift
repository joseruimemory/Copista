import AppKit
import SwiftUI

/// Copista's colours.
///
/// They come from the design system of My Bright Shadow, the author's own app, after Dieter Rams and the Braun
/// radios: two surfaces and one light.
///
/// - The **panel** is the warm cream of the window: the library, the live view around the picture, the control
///   bar, the strip of pages and the inspector. What lies on it (thumbnail frames, fields, keys) is a lighter
///   **face**, edged with the **ring**.
/// - The **glass** is the black well that shows a picture: the live picture, the photograph in the crop editor.
///   It shows the picture and nothing else.
///
/// **Controls never sit on the glass, over a picture or against it.** The scanner's mat is black, and a dark bar
/// on the glass disappears into it. Controls and status text live on the panel, with a clear gutter (20) between
/// them and the picture. What is drawn on a picture is about the picture: the cut, the alignment grid, the
/// handles that move the cut.
/// - There is **one light**, the orange. On the panel it says "active" or "the main action" (the shutter, the
///   selected page, the outline of the pages) and never decorates. As small text on the panel it is darkened to
///   `lightText`, which passes 4.5:1. On the glass the orange itself is the light.
/// - The **pencil** blue is for the column grid of the Dev menu only, so that it is never taken for a light of the
///   app.
///
/// Values are Display P3, as in My Bright Shadow. Light appearance is the design; dark appearance gets warm dark
/// equivalents so that the app stays readable. The glass is the same in both.
///
/// Contrast (WCAG, measured in Display P3), light appearance, remeasured for the brighter cream: on
/// the panel (EEECE2), on the plate of the live instrument (E9E7DD), and on a face (F2F0E8):
///
/// | Colour | On panel | On plate | On face | Use |
/// |---|---|---|---|---|
/// | `ink` 2E2C24 | 11.8 | 11.3 | 12.3 | text |
/// | `lightText` A8452F | 4.8 | 4.6 | 5.0 | orange as small text |
/// | `done` 736B1E | 4.6 | 4.4 | 4.8 | "done" |
/// | `inkSecondary` 85837A | 3.2 | 3.1 | 3.3 | supporting text (as in My Bright Shadow, below 4.5 for small text; kept by choice) |
/// | `light` E37355 | 2.5 | 2.4 | 2.6 | lights, icons, the shutter: never small text on the panel |
/// | `inkMuted` 9E9C92 | 2.3 | 2.2 | 2.4 | printed labels at rest, meant to be dim |
/// | `pencil` 3B78B4 | 3.9 | 3.7 | | the column grid only |
///
/// On the plate, `lightText` (the status row's lit text) passes 4.5:1, and `done` (4.4) is not used there.
///
/// On the glass (1A1917), where only the "camera is off" message is written: `light` 5.9, `glassInk` (F2F0E8)
/// 15.4, `glassLabel` (B7B5AB) 8.5, `pencil` 3.8.
/// Dark appearance: `ink` 12.6, `inkSecondary` 6.3, `lightText` (the orange itself) 5.1, `done` 6.5 on its panel.
///
/// The orange since 0.2.2 (variant D, as in My Bright Shadow): the light E37355 (was E07743), the Ghost World
/// palette's F48466 saturated to the lightness and chroma of the old one, only the hue turned 9° towards red; its top
/// EA9680 (was E89972); the orange as text A8452F (was A6491B), in the new hue with the same contrasts. The contrasts
/// above, recomputed for the new values, did not move at one decimal, but the dark panel's 5.2, now 5.1.
enum Palette {
    // MARK: The panel

    /// The cream of the window (#EEECE2): the MBS cream (#E9E7DD) two points brighter, same hue and saturation
    /// (HSB brightness 91.4 % → 93.4 %), because the MBS cream looked rather dark.
    // Since then, the creams of a web design study: the window is its light card cream #F5F1ED, and the control
    // strip its page background #E6E3DF, darker than the window.
    static let panel = Color.adaptiveWeb(light: 0xF5F1ED, dark: 0x262520)
    /// The plate of the live instrument (#E9E7DD, the MBS cream): status row, picture and control bar on one face,
    /// like the front of a Braun device, a little darker than the panel around it.
    static let plate = Color.adaptiveWeb(light: 0xE6E3DF, dark: 0x2B2A25)
    /// What lies on the panel: thumbnail frames, fields (#F2F0E8).
    static let face = Color.adaptiveWeb(light: 0xF5F1ED, dark: 0x2F2E29)
    /// The edge of a face, and the hairlines between panels (#D5D3C9).
    static let ring = Color.adaptive(light: 0xD5D3C9, dark: 0x45433C)
    /// What is switched off (#B7B5AB).
    static let dim = Color.adaptive(light: 0xB7B5AB, dark: 0x5E5C55)
    /// The light catching the top edge of a key at rest (white; a lifted face in dark appearance).
    static let highlight = Color.adaptive(light: 0xFFFFFF, dark: 0x3A3934)

    // MARK: Text

    /// Text (#2E2C24).
    static let ink = Color.adaptive(light: 0x2E2C24, dark: 0xECE9DF)
    /// Supporting text: sizes, dates, counts (#85837A).
    static let inkSecondary = Color.adaptive(light: 0x85837A, dark: 0xA9A69B)
    /// Printed labels at rest ("PHOTOGRAPH", "BOOKS"), dim on purpose (#9E9C92).
    static let inkMuted = Color.adaptive(light: 0x9E9C92, dark: 0x8A877D)

    // MARK: The light

    /// The one light: the shutter, the selection, the outline of the pages (#E37355). It does not follow the
    /// system's accent colour, which turns grey when the window is not active: the outline of the pages must
    /// always be easy to see.
    static let light = Color.p3(0xE37355)
    /// The top of the shutter's dome, the light lit from above: the orange with a quarter of white (#EA9680).
    static let lightTop = Color.p3(0xEA9680)
    /// The orange as small text on the panel (#A8452F, 4.6:1); the orange itself in dark appearance.
    static let lightText = Color.adaptive(light: 0xA8452F, dark: 0xE37355)
    /// Done, saved: olive (#736B1E). Only to confirm that something was done.
    static let done = Color.adaptive(light: 0x736B1E, dark: 0xB5AB48)

    // MARK: The glass

    /// The glass (#1A1917).
    static let glass = Color.p3(0x1A1917)
    /// The well a picture is shown in (#0C0B0A).
    static let glassDeep = Color.p3(0x0C0B0A)
    /// What is drawn on a picture in light: the alignment grid, the face of the handles (#F2F0E8).
    static let glassInk = Color.p3(0xF2F0E8)
    /// Text in an empty well ("the camera is off") (#B7B5AB).
    static let glassLabel = Color.p3(0xB7B5AB)

    // MARK: Drawing

    /// The drawing pencil (#3B78B4): the column grid of the Dev menu, and nothing else.
    static let pencil = Color.adaptive(light: 0x3B78B4, dark: 0x6E9FD6)

    /// The glass as an AppKit colour, for layers.
    static let glassDeepNS = NSColor(p3: 0x0C0B0A)
}

extension NSColor {
    /// A Display P3 colour written as a hex number, the way My Bright Shadow writes its palette.
    convenience init(p3 hex: UInt32, alpha: CGFloat = 1) {
        self.init(displayP3Red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
}

extension Color {
    /// A Display P3 colour written as a hex number.
    static func p3(_ hex: UInt32) -> Color { Color(nsColor: NSColor(p3: hex)) }

    /// One colour in light appearance and another in dark.
    static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(p3: dark) : NSColor(p3: light)
        })
    }

    /// The same, with the light colour read as sRGB, the space of a web page's CSS: for the creams taken from a
    /// web page, so that the app shows exactly what the browser shows. Read as Display P3, a CSS hex
    /// comes out a little more saturated.
    static func adaptiveWeb(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            if appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua { return NSColor(p3: dark) }
            return NSColor(srgbRed: CGFloat((light >> 16) & 0xFF) / 255, green: CGFloat((light >> 8) & 0xFF) / 255,
                           blue: CGFloat(light & 0xFF) / 255, alpha: 1)
        })
    }
}
