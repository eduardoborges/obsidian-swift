import AppKit
import SwiftUI
import UniformTypeIdentifiers
import VaultKit

/// File › Export Canvas as Image: the whole canvas or the visible area, at 1×, 2× or 3×, with a privacy mode
/// that hides the text, as Obsidian's export offers. The sheet draws the picture as the choices change, shows it
/// with its size, and saves it as a PNG where the save panel says.
struct CanvasExportSheet: View {
    let viewer: CanvasViewer
    let vault: VaultModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("canvasExportArea") private var area = CanvasImageExport.Area.wholeCanvas
    @AppStorage("canvasExportScale") private var chosenScale = 2.0
    @AppStorage("canvasExportHidesText") private var hidesText = false
    /// What the cards show, read once when the sheet opens.
    @State private var content: CanvasStillContent?
    @State private var picture: CanvasPicture?
    /// The choices `picture` was drawn with. Save stays off until they match the ones on screen, so it can't
    /// write a picture that still shows the text privacy mode just hid.
    @State private var drawnChoices: Choices?
    @State private var isDrawing = false
    @State private var errorMessage: String?

    private struct Choices: Hashable {
        let area: CanvasImageExport.Area
        let scale: CGFloat
        let hidesText: Bool
        let isDark: Bool
    }

    /// The scales whose picture stays under the size limits, and always the smallest.
    private var scales: [CGFloat] {
        let all = CanvasImageExport.scales
        guard let region = CanvasPictureRenderer.export(area, scale: 1, viewer: viewer)?.region else { return all }
        let fitting = all.filter { CanvasImageExport.fits(region, pixelsPerUnit: $0 * (area == .visibleArea ? viewer.viewport.zoom : 1)) }
        return fitting.isEmpty ? [all[0]] : fitting
    }

    private var choices: Choices {
        Choices(area: area, scale: scale, hidesText: hidesText, isDark: colorScheme == .dark)
    }

    private var canSave: Bool {
        picture != nil && drawnChoices == choices && !isDrawing
    }

    /// The scale chosen, or the largest that fits when the chosen one doesn't.
    private var scale: CGFloat {
        let scales = scales
        return scales.contains(CGFloat(chosenScale)) ? CGFloat(chosenScale) : scales.last { $0 < CGFloat(chosenScale) } ?? scales[0]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Export “\(viewer.item.name)” as Image")
                .font(.headline)
            Form {
                Picker("Export:", selection: $area) {
                    Text("Whole Canvas").tag(CanvasImageExport.Area.wholeCanvas)
                    Text("Visible Area").tag(CanvasImageExport.Area.visibleArea)
                }
                .pickerStyle(.segmented)
                .help("Export every card, or only what the window shows now")
                Picker("Scale:", selection: Binding(get: { scale }, set: { chosenScale = Double($0) })) {
                    ForEach(scales, id: \.self) { scale in
                        Text("\(Int(scale))×").tag(scale)
                    }
                }
                .pickerStyle(.segmented)
                .help("A larger scale makes a larger, sharper image")
                Toggle("Privacy mode", isOn: $hidesText)
                    .help("Hide all the text on the canvas, and keep its shapes, colors and images")
            }
            preview
            HStack {
                Text(details)
                    .font(.callout)
                    .foregroundStyle(errorMessage == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.red))
                    .monospacedDigit()
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save…", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSave)
                    .help("Choose where to save the PNG")
            }
        }
        .padding(20)
        .frame(width: 480)
        .task(id: choices) {
            await draw(choices)
        }
    }

    private var preview: some View {
        ZStack {
            if let picture {
                Image(decorative: picture.image, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .accessibilityLabel("Preview of the exported image")
            }
            if isDrawing {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel("Drawing the image")
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 240)
        .background(.quaternary.opacity(0.35), in: .rect(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator))
    }

    /// `3,280 × 1,764 pixels, 1.2 MB`, and whether the picture had to be made smaller.
    private var details: String {
        if let errorMessage { return errorMessage }
        guard let picture else { return isDrawing ? "Drawing…" : " " }
        let size = "\(Int(picture.pixelSize.width).formatted()) × \(Int(picture.pixelSize.height).formatted()) pixels, "
            + Int64(picture.png.count).formatted(.byteCount(style: .file))
        return picture.export.isReduced ? size + ", made smaller to fit the size limit" : size
    }

    private func draw(_ choices: Choices) async {
        isDrawing = true
        // Lets a run of quick changes settle before drawing, which can take a moment on a large canvas.
        try? await Task.sleep(for: .milliseconds(120))
        guard !Task.isCancelled else { return }
        guard let scene = viewer.scene, let export = CanvasPictureRenderer.export(choices.area, scale: choices.scale, viewer: viewer) else {
            picture = nil
            isDrawing = false
            return
        }
        if content == nil {
            content = await CanvasStillContent.load(scene.nodes, viewer: viewer)
        }
        // A newer choice took over while the cards loaded, and it ends the drawing.
        guard !Task.isCancelled, let content else { return }
        picture = CanvasPictureRenderer.render(
            export, area: choices.area, scene: scene, content: content, hidesText: choices.hidesText,
            colorScheme: choices.isDark ? .dark : .light, vault: vault, viewport: viewer.viewport
        )
        drawnChoices = choices
        errorMessage = picture == nil ? "Couldn't draw the image." : nil
        isDrawing = false
    }

    /// Shows the save panel over the sheet, named after the canvas as Obsidian names it.
    private func save() {
        guard canSave, let picture, let window = NSApp.keyWindow else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "\(viewer.item.name).png"
        panel.canCreateDirectories = true
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try picture.png.write(to: url, options: .atomic)
                dismiss()
            } catch {
                errorMessage = "Couldn't save the image. \(error.localizedDescription)"
            }
        }
    }
}

extension CanvasViewer {
    /// Whether File › Export Canvas as Image has something to draw. As in Obsidian, an empty canvas doesn't export.
    var canExportImage: Bool {
        !(scene?.nodes.isEmpty ?? true)
    }
}
