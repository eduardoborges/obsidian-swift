#if DEBUG
import AppKit
import VaultKit

extension EditorDriver {
    /// Steps for formulas and Mermaid diagrams, in reading view or the editor. `renders` waits until nothing is
    /// rendering, up to 15 seconds, so a snapshot after it shows the pictures, and prints a `drive=render` line per
    /// formula and diagram rendered so far, with its size or its error. `diagramlinks` prints the nodes of each
    /// diagram that link to a note, with their frames in the picture, and `diagramfollow=TARGET` opens one the way a
    /// click on it does.
    static func driveRendering(_ command: String, _ argument: String) async -> Bool {
        let renderer = WebRenderer.shared
        switch command {
        case "renders":
            // The views ask for their pictures once they show, a turn or two after the note opens.
            try? await Task.sleep(for: .milliseconds(300))
            var idleChecks = 0
            for _ in 0..<150 where idleChecks < 2 {
                idleChecks = renderer.isRendering ? 0 : idleChecks + 1
                try? await Task.sleep(for: .milliseconds(100))
            }
            for (request, result) in renderer.formulaResults.sorted(by: { $0.key.tex < $1.key.tex }) {
                let kind = request.display ? "display" : "inline"
                print("drive=render formula \(kind) \(request.appearance) \(request.tex.debugDescription) \(describe(result.map(\.image.size)))")
            }
            for (request, result) in renderer.diagramResults.sorted(by: { $0.key.source < $1.key.source }) {
                print("drive=render diagram \(request.appearance) \(request.source.prefix(40).debugDescription) \(describe(result.map(\.image.size)))")
            }
            print("drive=renders \(renderer.formulaResults.count) formulas, \(renderer.diagramResults.count) diagrams, busy \(renderer.isRendering)")
        case "diagramlinks":
            for result in renderer.diagramResults.values {
                guard case .success(let diagram) = result else { continue }
                for link in diagram.links {
                    let frame = link.frame
                    print("drive=diagramlink \(link.target) \(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))x\(Int(frame.height))")
                }
            }
        case "diagramfollow":
            guard let vault else {
                print("drive=error no vault")
                return false
            }
            let links = renderer.diagramResults.values.flatMap { result in
                guard case .success(let diagram) = result else { return [WebRenderer.DiagramLink]() }
                return diagram.links
            }
            guard links.contains(where: { $0.target == argument }) else {
                print("drive=error no diagram link: \(argument)")
                return false
            }
            BlockContext(resolver: vault.resolver, notePath: vault.selection ?? "", vault: vault).followDiagramLink(argument)
            try? await Task.sleep(for: .milliseconds(300))
            print("drive=followed \(argument) open \(vault.selection ?? "none")")
        default:
            return false
        }
        return true
    }

    private static func describe(_ result: WebRenderer.Rendered<CGSize>) -> String {
        switch result {
        case .success(let size): "\(Int(size.width.rounded()))x\(Int(size.height.rounded()))"
        case .failure(let failure): "error \(failure.message.prefix(80).debugDescription)"
        }
    }
}
#endif
