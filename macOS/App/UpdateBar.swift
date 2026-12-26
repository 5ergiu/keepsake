import SwiftUI

struct UpdateBar: View {
  let model: Model
  let palette: Palette
  @State private var confirmsUpdate = false

  var body: some View {
    VStack(alignment: .leading, spacing: 11) {
      statusLine
      HStack(spacing: 8) {
        Button("Scan", systemImage: "arrow.clockwise") { model.start(.plan) }
          .help("Prepare a new plan from the local catalog")
        Button("Check access", systemImage: "checkmark.shield") { model.start(.check) }
          .help("Check Photos access and pending additions")
        Button("Verify", systemImage: "checkmark.seal") { model.start(.verify) }
          .help("Verify album membership and issued editions")
        Spacer()
        Button("Update albums & editions") { confirmsUpdate = true }
          .buttonStyle(PrimaryActionStyle(palette: palette))
      }
      .controlSize(.large)
      .disabled(model.activity.busy)
    }
    .padding(.horizontal, 30)
    .padding(.vertical, 14)
    .background(palette.panel)
    .overlay(alignment: .top) { Rectangle().fill(palette.line).frame(height: 1) }
    .alert("Update albums & editions?", isPresented: $confirmsUpdate) {
      Button("Cancel", role: .cancel) {}
      Button("Update") { model.start(.apply) }
    } message: {
      Text(
        "Keepsake will refresh selections, create qualifying story albums, add photos and export new editions. Photos may download selected originals for the editions."
      )
    }
  }

  @ViewBuilder private var statusLine: some View {
    Group {
      switch model.activity {
      case .ready:
        if model.loading || model.plan == nil {
          Label("Scan to prepare a plan", systemImage: "info.circle")
        } else {
          Label("Ready to review", systemImage: "checkmark.circle")
        }
      case .working(let message):
        HStack(spacing: 8) {
          ProgressView().controlSize(.small)
          Text(message)
        }
      case .finished(let message):
        Label(message, systemImage: "checkmark.circle").foregroundStyle(palette.accent)
      case .failed(let message):
        Label(message, systemImage: "exclamationmark.circle").foregroundStyle(palette.error)
      }
    }
    .font(.system(size: 12))
    .foregroundStyle(palette.muted)
    .fixedSize(horizontal: false, vertical: true)
  }

}
