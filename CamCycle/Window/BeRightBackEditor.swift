import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The Be Right Back card: on/off, solid colour or image, title and subtitle.
///
/// Closes the Effects pane: it is a sharing state rather than a part of the
/// shot, and Preview & Sources holds only the shot. The toggle, the shortcut
/// and the footer and preview buttons all reach it from anywhere.
struct BeRightBackEditor: View {

    @ObservedObject var model: AppModel

    @Environment(\.palette) private var palette

    private var card: BeRightBackCard { model.effects.beRightBack }

    var body: some View {
        Card("Be Right Back", subtitle: "Replaces your video with a card while you step away.") {
            SettingRow("Show the Be Right Back card") {
                HStack(spacing: Theme.Spacing.s) {
                    KbdChip(model.shortcutLabel(for: .toggleBeRightBack))
                    Toggle("Show the Be Right Back card", isOn: activeBinding)
                        .toggleStyle(.switch)
                        .labelsHidden()
                }
            }
            RowDivider()
            SettingRow("Style") {
                Picker("Style", selection: model.effectsBinding(\.beRightBack.mode)) {
                    Text("Solid colour").tag(BeRightBackMode.solid)
                    Text("Image").tag(BeRightBackMode.image)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 220)
            }
            SettingRow("Background") {
                ColorPicker("Background colour", selection: backgroundBinding, supportsOpacity: false)
                    .labelsHidden()
            }
            SettingRow("Title") {
                TextField("Be right back", text: model.effectsBinding(\.beRightBack.title))
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 260)
            }
            SettingRow("Subtitle") {
                TextField("Optional", text: model.effectsBinding(\.beRightBack.subtitle))
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 260)
            }
            if card.mode == .image {
                RowDivider()
                imageRow
            }
            HStack {
                Footnote("Your sources stay on so coming back is instant. To turn the camera light off, use Pause.")
                Spacer()
                Button("Reset card") { resetCard() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        } trailing: {
            if model.isBeRightBack {
                PillBadge(text: "Showing", tone: .accent, dot: true)
            }
        }
    }

    // MARK: Image

    private var imageRow: some View {
        HStack(alignment: .top, spacing: Theme.Spacing.l) {
            thumbnail
            VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                HStack(spacing: Theme.Spacing.s) {
                    Button("Choose Image…") { chooseImage() }
                        .buttonStyle(.bordered)
                    if card.hasImage {
                        Button("Remove") { model.removeBeRightBackImage() }
                            .buttonStyle(.bordered)
                    }
                }
                if model.beRightBackImageUnavailable {
                    Text("Image no longer available — choose again.")
                        .font(Theme.Typography.secondary)
                        .foregroundStyle(palette.warning)
                } else if card.hasImage {
                    Footnote("Scaled to fit over the background colour.")
                } else {
                    Footnote("Choose an image to show on the card. Until then the solid colour is used.")
                }
            }
        }
    }

    private var thumbnail: some View {
        ZStack {
            RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                .fill(Color(cgColor: card.background.cgColor))
            if let image = model.beRightBackImage {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .padding(2)
            } else {
                Image(systemName: "photo")
                    .font(.system(size: 18))
                    .foregroundStyle(palette.textMuted)
            }
        }
        .frame(width: 96, height: 54)
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                .strokeBorder(palette.cardBorder, lineWidth: 1))
        .accessibilityLabel(model.beRightBackImage == nil ? "No image chosen" : "Chosen image")
    }

    private func chooseImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = "Choose the picture shown on your Be Right Back card."
        let handle: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            model.chooseBeRightBackImage(url: url)
        }
        if let window = NSApp.keyWindow {
            panel.beginSheetModal(for: window, completionHandler: handle)
        } else {
            handle(panel.runModal())
        }
    }

    /// Back to the default card without touching whether it is showing or
    /// the image the user already picked.
    private func resetCard() {
        model.updateEffects { settings in
            var fresh = BeRightBackCard()
            fresh.active = settings.beRightBack.active
            fresh.hasImage = settings.beRightBack.hasImage
            settings.beRightBack = fresh
        }
    }

    // MARK: Bindings

    private var activeBinding: Binding<Bool> {
        Binding(get: { model.isBeRightBack }, set: { model.setBeRightBack($0) })
    }

    private var backgroundBinding: Binding<Color> {
        Binding(
            get: { Color(cgColor: card.background.cgColor) },
            set: { color in
                guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return }
                model.updateEffects {
                    $0.beRightBack.background = CodableColor(
                        red: rgb.redComponent, green: rgb.greenComponent, blue: rgb.blueComponent, alpha: 1)
                }
            })
    }
}
