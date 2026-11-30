import Testing
@testable import VaultKit

@Suite struct CanvasAttachmentsTests {
    @Test(arguments: [
        ("/", "Projetos/Mapa.canvas", ""),
        ("", "Projetos/Mapa.canvas", ""),
        ("./", "Projetos/Mapa.canvas", "Projetos"),
        ("./", "Mapa.canvas", ""),
        ("./Anexos", "Projetos/Mapa.canvas", "Projetos/Anexos"),
        ("./Anexos/", "Mapa.canvas", "Anexos"),
        ("Anexos", "Projetos/Mapa.canvas", "Anexos"),
        ("/Anexos/Imagens/", "Projetos/Mapa.canvas", "Anexos/Imagens"),
    ])
    func findsTheAttachmentFolder(setting: String, canvasPath: String, folder: String) {
        #expect(CanvasAttachments.folder(setting: setting, canvasPath: canvasPath) == folder)
    }

    @Test func numbersANameThatsTaken() {
        let taken: Set<String> = ["foto.png", "foto 1.png", "notas"]
        #expect(CanvasAttachments.availableName(for: "nova.png") { taken.contains($0) } == "nova.png")
        #expect(CanvasAttachments.availableName(for: "foto.png") { taken.contains($0) } == "foto 2.png")
        #expect(CanvasAttachments.availableName(for: "notas") { taken.contains($0) } == "notas 1")
    }
}
