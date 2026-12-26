import SwiftUI

enum GallerySection: String, CaseIterable {
  case library = "Library"
  case editions = "Editions"
  case review = "Review"
  case monthly = "Monthly"

  var icon: String {
    switch self {
    case .library: "rectangle.stack"
    case .editions: "square.on.square"
    case .review: "calendar"
    case .monthly: "calendar.badge.clock"
    }
  }

  var title: String {
    switch self {
    case .library: "Family library"
    case .editions: "Family editions"
    case .review: "Milestone review"
    case .monthly: "Monthly updates"
    }
  }

  var subtitle: String {
    switch self {
    case .library: "Browse the selections prepared for your Photos albums."
    case .editions: "Prints and wallpapers made from your library."
    case .review: "Milestone photos without a confirmed child association."
    case .monthly: "Automatic stories, naming and the latest report from this Mac."
    }
  }
}

struct Palette {
  let dark: Bool

  var page: Color { shade(0xf8f5ee, 0x1e211d) }
  var rail: Color { shade(0x263e34, 0x192a23) }
  var railText: Color { Color(hex: 0xfff8e9) }
  var railMuted: Color { Color(hex: 0xc1ccbe) }
  var ink: Color { shade(0x252f27, 0xf2eee3) }
  var muted: Color { shade(0x5e665b, 0xb9c0b3) }
  var line: Color { shade(0xe4ded1, 0x383e35) }
  var panel: Color { shade(0xf0ebe0, 0x292f27) }
  var accent: Color { shade(0x315e4b, 0xb8d7b6) }
  var actionInk: Color { shade(0xffffff, 0x182a20) }
  var error: Color { shade(0x9a3e26, 0xffb49f) }

  func shade(_ light: Int, _ dark: Int) -> Color { Color(hex: self.dark ? dark : light) }
}

extension Color {
  fileprivate init(hex: Int) {
    self.init(
      red: Double((hex >> 16) & 255) / 255,
      green: Double((hex >> 8) & 255) / 255,
      blue: Double(hex & 255) / 255)
  }
}

struct Sidebar: View {
  let model: Model
  let palette: Palette
  let section: GallerySection
  let select: (GallerySection) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 10) {
        Image(systemName: "photo.on.rectangle.angled")
          .font(.system(size: 16, weight: .medium))
          .frame(width: 32, height: 32)
          .foregroundStyle(Color(hex: 0xf4dfb1))
          .background(.white.opacity(0.10), in: .rect(cornerRadius: 8))
          .accessibilityHidden(true)
        Text("Keepsake")
          .font(.system(size: 25, weight: .medium, design: .serif))
          .accessibilityAddTraits(.isHeader)
      }
      .padding(.leading, 7)
      .padding(.bottom, 30)
      ForEach(GallerySection.allCases, id: \.self) { item in
        Button {
          select(item)
        } label: {
          HStack(spacing: 11) {
            Image(systemName: item.icon).frame(width: 18)
            Text(item.rawValue)
            Spacer()
            if item == section {
              Circle().fill(Color(hex: 0xf4dfb1)).frame(width: 5, height: 5)
                .accessibilityHidden(true)
            }
          }
          .font(.system(size: 14, weight: item == section ? .semibold : .medium))
          .foregroundStyle(item == section ? palette.railText : palette.railMuted)
          .padding(.horizontal, 12)
          .frame(height: 39)
          .background(.white.opacity(item == section ? 0.13 : 0), in: .rect(cornerRadius: 7))
          .contentShape(.rect)
        }
        .buttonStyle(GalleryButtonStyle())
        .accessibilityAddTraits(item == section ? .isSelected : [])
        .padding(.bottom, 3)
      }
      Spacer()
      sidebarLink("Open exports", symbol: "folder", file: exports)
      sidebarLink("View report", symbol: "doc.text", file: state.appending(path: "report.txt"))
      Rectangle().fill(.white.opacity(0.14)).frame(height: 1).padding(.vertical, 12)
      Label("Local photo previews", systemImage: "lock")
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(palette.railMuted)
        .padding(.leading, 7)
    }
    .foregroundStyle(palette.railText)
    .padding(.horizontal, 16)
    .padding(.top, 56)
    .padding(.bottom, 23)
    .frame(width: 207)
    .frame(maxHeight: .infinity, alignment: .topLeading)
    .background(palette.rail)
  }

  private func sidebarLink(_ title: String, symbol: String, file: URL) -> some View {
    Button {
      model.open(file)
    } label: {
      HStack(spacing: 9) {
        Image(systemName: symbol).frame(width: 16)
        Text(title)
        Spacer()
        Image(systemName: "arrow.up.right").font(.system(size: 8, weight: .semibold))
      }
      .font(.system(size: 12, weight: .medium))
      .foregroundStyle(palette.railMuted)
      .padding(.horizontal, 7)
      .frame(height: 31)
      .contentShape(.rect)
    }
    .buttonStyle(GalleryButtonStyle())
    .disabled(model.activity.busy)
  }

}
