import SwiftUI

struct GalleryButtonStyle: ButtonStyle {
  @Environment(\.isEnabled) private var enabled
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .opacity(!enabled || configuration.isPressed ? 0.65 : 1)
      .animation(reduceMotion ? nil : .easeOut(duration: 0.13), value: configuration.isPressed)
  }
}

struct PrimaryActionStyle: ButtonStyle {
  let palette: Palette
  @Environment(\.isEnabled) private var enabled

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.system(size: 13, weight: .semibold))
      .foregroundStyle(enabled ? palette.actionInk : palette.muted)
      .padding(.horizontal, 15)
      .frame(height: 32)
      .background(enabled ? palette.accent : palette.line, in: .capsule)
      .contentShape(.capsule)
      .opacity(configuration.isPressed ? 0.75 : 1)
  }
}

struct GalleryTile<Preview: View>: View {
  let title: String
  let detail: String
  let trailingIcon: String
  let palette: Palette
  @ViewBuilder let preview: () -> Preview
  @State private var hovered = false

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      preview()
        .overlay {
          RoundedRectangle(cornerRadius: 7).strokeBorder(
            palette.accent.opacity(hovered ? 0.65 : 0), lineWidth: 2)
        }
      HStack(alignment: .top, spacing: 8) {
        VStack(alignment: .leading, spacing: 3) {
          Text(title)
            .font(.system(size: 15, weight: .semibold)).foregroundStyle(palette.ink)
            .lineLimit(2)
          Text(detail)
            .font(.system(size: 11)).foregroundStyle(palette.muted)
            .monospacedDigit()
        }
        Spacer(minLength: 0)
        Image(systemName: trailingIcon).font(.system(size: 9, weight: .semibold))
          .foregroundStyle(hovered ? palette.accent : palette.muted)
          .padding(.top, 3)
          .accessibilityHidden(true)
      }
      .padding(.horizontal, 2)
    }
    .contentShape(.rect)
    .onHover { hovered = $0 }
    .accessibilityElement(children: .combine)
  }
}

struct LocalPreview: View {
  let model: Model
  let source: PreviewSource
  let palette: Palette
  let aspect: CGFloat
  var fit = false
  let symbol: String
  var missing: String?
  @State private var loaded: (Request, CGImage)?
  @State private var completed: Request?

  var body: some View {
    let request = Request(source: source, revision: model.previewRevision, available: available)
    let preview =
      model.fixtureImage(for: source).map(Image.init(nsImage:))
      ?? loaded.flatMap { $0.0 == request ? Image(decorative: $0.1, scale: 1) : nil }
    Rectangle()
      .fill(palette.panel)
      .aspectRatio(aspect, contentMode: .fit)
      .overlay {
        if let preview {
          GeometryReader { geometry in
            preview.resizable()
              .aspectRatio(contentMode: fit ? .fit : .fill)
              .frame(width: geometry.size.width, height: geometry.size.height)
          }
        } else {
          VStack(spacing: 7) {
            Image(systemName: symbol).font(.system(size: 22, weight: .light))
              .accessibilityHidden(true)
            if let missing, completed == request {
              Text(missing).font(.system(size: 11, weight: .medium))
            }
          }
          .foregroundStyle(palette.muted)
        }
      }
      .clipShape(.rect(cornerRadius: 7))
      .overlay {
        RoundedRectangle(cornerRadius: 7).strokeBorder(palette.line.opacity(0.8), lineWidth: 1)
      }
      .accessibilityHidden(preview != nil || completed != request || missing == nil)
      .task(id: request, priority: .utility) {
        guard request.available, preview == nil else { return }
        let image = await model.image(for: source)
        guard !Task.isCancelled else { return }
        loaded = image.map { (request, $0) }
        completed = request
      }
      .onDisappear {
        loaded = nil
        completed = nil
      }
  }

  private var available: Bool {
    switch source {
    case .photos: model.hasPhotosAccess
    case .edition: true
    }
  }

  private struct Request: Equatable {
    let source: PreviewSource
    let revision: Int
    let available: Bool
  }
}
