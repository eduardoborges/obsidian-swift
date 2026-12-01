#if DEBUG
import AppKit
import VaultKit

extension EditorDriver {
    static let syntaxSteps: Set<String> = ["codecolors", "footnote"]

    /// Steps for the syntax the editor colors itself. `codecolors=TEXT` prints each piece of the line holding `TEXT`
    /// with a color of its own, in light and dark mode, as code blocks get by their language. `footnote=TEXT` clicks
    /// the footnote label `TEXT`, as `[^1]`, and prints what that selected and the line it's on.
    static func driveSyntax(_ command: String, _ argument: String) async -> Bool {
        guard let textView, let storage = textView.textStorage else {
            print("drive=error no editor")
            return false
        }
        let text = storage.string as NSString
        let found = text.range(of: argument)
        guard found.location != NSNotFound else {
            print("drive=error no text: \(argument)")
            return false
        }
        switch command {
        case "codecolors":
            storage.enumerateAttribute(.foregroundColor, in: text.lineRange(for: found)) { value, range, _ in
                guard let color = value as? NSColor else { return }
                let piece = text.substring(with: range).trimmingCharacters(in: .newlines)
                print("drive=codecolor \(piece.debugDescription) light=\(hex(color, in: .aqua)) dark=\(hex(color, in: .darkAqua))")
            }
        case "footnote":
            guard let link = storage.attribute(.link, at: found.location, effectiveRange: nil) else {
                print("drive=error no link on: \(argument)")
                return false
            }
            textView.clicked(onLink: link, at: found.location)
            // A fold around the target opens first.
            try? await Task.sleep(for: .milliseconds(100))
            let selection = textView.selectedRange()
            let line = text.substring(with: text.lineRange(for: selection)).trimmingCharacters(in: .newlines)
            print("drive=footnote selected \(text.substring(with: selection).debugDescription) on \(line.debugDescription)")
        default:
            return false
        }
        return true
    }

    /// The color as it draws in `appearance`.
    private static func hex(_ color: NSColor, in appearance: NSAppearance.Name) -> String {
        var hex = "?"
        NSAppearance(named: appearance)?.performAsCurrentDrawingAppearance {
            guard let rgb = color.usingColorSpace(.sRGB) else { return }
            hex = String(format: "#%02X%02X%02X", Int(rgb.redComponent * 255), Int(rgb.greenComponent * 255), Int(rgb.blueComponent * 255))
        }
        return hex
    }
}
#endif
