import SwiftUI

struct Dashboard: View {
  let model: Model
  @State private var section: GallerySection
  @State private var selectedAlbum: String?
  @State private var inspection: Inspection?
  @Environment(\.colorScheme) private var colorScheme

  private var palette: Palette { Palette(dark: colorScheme == .dark) }

  init(model: Model, section: GallerySection = .library) {
    self.model = model
    _section = State(initialValue: section)
  }

  var body: some View {
    HStack(spacing: 0) {
      Sidebar(model: model, palette: palette, section: section) { newSection in
        section = newSection
        selectedAlbum = nil
      }
      VStack(spacing: 0) {
        content
        UpdateBar(model: model, palette: palette)
      }
      .background(palette.page)
    }
    .foregroundStyle(palette.ink)
    .tint(palette.accent)
    .frame(minWidth: 865, minHeight: 590)
    .task { await model.load() }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification))
    {
      _ in model.refreshAuthorization()
    }
    .sheet(item: $inspection) { item in
      VStack(alignment: .leading, spacing: 16) {
        HStack {
          Text(item.title).font(.system(.title2, design: .serif)).accessibilityAddTraits(.isHeader)
          Spacer()
          Button("Done") { inspection = nil }.keyboardShortcut(.cancelAction)
        }
        LocalPreview(
          model: model, source: item.source, palette: palette,
          aspect: 1.5, fit: true, symbol: "photo", missing: "Preview unavailable on this Mac"
        )
      }
      .padding(24)
      .frame(width: 710)
      .background(palette.page)
    }
  }

  private var content: some View {
    GeometryReader { geometry in
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 24) {
          if let plan = model.plan, section == .library,
            let album = plan.albums.first(where: { $0.path == selectedAlbum })
          {
            albumDetail(album)
          } else {
            pageHeader
            Rectangle().fill(palette.line).frame(height: 1)
            if let plan = model.plan {
              switch section {
              case .library: library(plan, width: min(1310, geometry.size.width - 72))
              case .editions: editions(plan)
              case .review: review(plan)
              case .monthly: Monthly(model: model, palette: palette)
              }
            } else if section == .monthly && !model.loading {
              Monthly(model: model, palette: palette)
            } else if model.loading {
              ProgressView("Opening your library…")
                .frame(maxWidth: .infinity, minHeight: 230)
            } else {
              empty(
                "Your library starts here",
                message: "Scan the local library to see your album selections.",
                icon: "rectangle.stack")
            }
          }
        }
        .frame(maxWidth: 1310)
        .padding(.horizontal, 36)
        .padding(.top, 52)
        .padding(.bottom, 38)
        .frame(maxWidth: .infinity)
      }
      .defaultScrollAnchor(.top)
      .id(ScrollLocation(section: section, album: selectedAlbum))
    }
  }

  private struct ScrollLocation: Hashable {
    let section: GallerySection
    let album: String?
  }

  private var pageHeader: some View {
    VStack(alignment: .leading, spacing: 16) {
      VStack(alignment: .leading, spacing: 6) {
        Text(section.title)
          .font(.system(size: 49, weight: .regular, design: .serif))
          .tracking(-1.6)
          .accessibilityAddTraits(.isHeader)
        Text(section.subtitle).font(.system(size: 14)).foregroundStyle(palette.muted)
          .fixedSize(horizontal: false, vertical: true)
      }
      if section == .library, let plan = model.plan {
        HStack(spacing: 15) {
          count(plan.photos, label: "scanned")
          Circle().fill(palette.muted).frame(width: 3, height: 3).accessibilityHidden(true)
          count(plan.unique, label: "selected")
          Circle().fill(palette.muted).frame(width: 3, height: 3).accessibilityHidden(true)
          count(plan.albums.count, label: plan.albums.count == 1 ? "album" : "albums")
        }
        .padding(.top, 2)
      }
    }
  }

  private func count(_ value: Int, label: String) -> some View {
    let quantity = Text(value.formatted()).fontWeight(.semibold).foregroundStyle(palette.ink)
    return Text("\(quantity) \(label)")
      .font(.system(size: 12))
      .foregroundStyle(palette.muted)
      .monospacedDigit()
  }

  private var accessBanner: some View {
    HStack(spacing: 12) {
      Image(systemName: "lock.rectangle.on.rectangle").font(.system(size: 15))
        .accessibilityHidden(true)
      Text("Full Photos access is needed for local previews.")
        .font(.system(size: 12, weight: .medium))
        .fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 10)
      if model.authorization == .notDetermined {
        Button("Check access") { model.start(.check) }.disabled(model.activity.busy)
      } else {
        Button("Open Settings") { model.openAccessSettings() }
      }
    }
    .padding(12)
    .foregroundStyle(palette.muted)
    .background(palette.panel, in: .rect(cornerRadius: 7))
  }

  @ViewBuilder private func library(_ plan: Plan, width: CGFloat) -> some View {
    if !model.hasPhotosAccess, !plan.albums.isEmpty { accessBanner }
    if plan.albums.isEmpty {
      empty(
        "No albums in this plan", message: "Scan again after updating your selections.",
        icon: "rectangle.stack")
    } else {
      let folders = Dictionary(grouping: plan.albums) { $0.folder }
      ForEach(folders.keys.sorted(), id: \.self) { folder in
        if let albums = folders[folder] {
          VStack(alignment: .leading, spacing: 13) {
            groupHeading(folder, total: albums.count, singular: "album", plural: "albums")
            LazyVGrid(
              columns: albumColumns(count: albums.count, width: width),
              alignment: .leading, spacing: 19
            ) {
              ForEach(albums, id: \.path) { album in
                Button {
                  selectedAlbum = album.path
                } label: {
                  GalleryTile(
                    title: album.title, detail: photoCount(album.ids.count),
                    trailingIcon: "chevron.right", palette: palette
                  ) {
                    LocalPreview(
                      model: model, source: .photos(Array(album.ids.prefix(5)), pixels: 720),
                      palette: palette, aspect: 1.52, symbol: "rectangle.stack",
                      missing: "No local cover")
                  }
                }
                .buttonStyle(GalleryButtonStyle())
                .accessibilityHint("Shows this album’s selected photos")
              }
            }
          }
        }
      }
    }
  }

  private func albumColumns(count: Int, width: CGFloat) -> [GridItem] {
    let spacing: CGFloat = 17
    let minimum: CGFloat = 196
    let fit = max(2, Int((width + spacing) / (minimum + spacing)))
    let columns = count == 4 ? (fit >= 4 ? 4 : 2) : min(3, fit)
    return Array(repeating: GridItem(.flexible(), spacing: spacing), count: columns)
  }

  private func albumDetail(_ album: Album) -> some View {
    VStack(alignment: .leading, spacing: 18) {
      Button {
        selectedAlbum = nil
      } label: {
        Label(album.folder, systemImage: "chevron.left")
      }
      .buttonStyle(.plain)
      .foregroundStyle(palette.accent)
      .accessibilityLabel("Back to family library")
      Text(album.title)
        .font(.system(size: 44, design: .serif))
        .accessibilityAddTraits(.isHeader)
      Text(photoCount(album.ids.count)).font(.callout).foregroundStyle(palette.muted)
      Rectangle().fill(palette.line).frame(height: 1)
      if model.hasPhotosAccess {
        if album.ids.isEmpty {
          empty(
            "No photos selected", message: "Scan again after updating your selections.",
            icon: "photo")
        } else {
          photoGrid(album.ids, title: album.title)
        }
      } else {
        accessBanner
      }
    }
  }

  @ViewBuilder private func editions(_ plan: Plan) -> some View {
    if plan.designs.isEmpty {
      empty(
        "No editions in this plan",
        message: "Prints and wallpapers appear here when the plan has enough matching photos.",
        icon: "square.on.square")
    }
    forEditionGroup("Prints", designs: plan.designs.filter { !$0.wallpaper })
    forEditionGroup("Wallpapers", designs: plan.designs.filter(\.wallpaper))
  }

  @ViewBuilder private func forEditionGroup(_ label: String, designs: [Design]) -> some View {
    if !designs.isEmpty {
      VStack(alignment: .leading, spacing: 13) {
        groupHeading(label, total: designs.count, singular: "edition", plural: "editions")
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 210), spacing: 18)], spacing: 19) {
          ForEach(designs, id: \.key) { design in
            Button {
              model.open(design.file)
            } label: {
              GalleryTile(
                title: design.name, detail: "\(design.width) × \(design.height) px",
                trailingIcon: "arrow.up.right", palette: palette
              ) {
                LocalPreview(
                  model: model, source: .edition(design.key, design.file), palette: palette,
                  aspect: 1.48, fit: true, symbol: "photo.artframe", missing: "Awaiting export")
              }
            }
            .buttonStyle(GalleryButtonStyle())
            .accessibilityHint("Opens the exported edition")
          }
        }
      }
    }
  }

  @ViewBuilder private func review(_ plan: Plan) -> some View {
    if plan.review.isEmpty {
      empty(
        "Nothing to review",
        message: "This plan has no milestone photos awaiting review.",
        icon: "calendar.badge.checkmark")
    } else if !model.hasPhotosAccess {
      accessBanner
    } else {
      groupHeading(
        "Review candidates", total: plan.review.count, singular: "photo", plural: "photos")
      photoGrid(plan.review, title: "Milestone photo")
    }
  }

  private func photoGrid(_ ids: [String], title: String) -> some View {
    LazyVGrid(columns: [GridItem(.adaptive(minimum: 145), spacing: 13)], spacing: 13) {
      ForEach(ids.indices, id: \.self) { index in
        let photoTitle = "\(title) · \(index + 1)"
        Button {
          inspection = Inspection(title: photoTitle, source: .photos([ids[index]], pixels: 1500))
        } label: {
          LocalPreview(
            model: model, source: .photos([ids[index]], pixels: 400),
            palette: palette, aspect: 1.2, symbol: "photo", missing: "Unavailable locally")
        }
        .buttonStyle(GalleryButtonStyle())
        .accessibilityLabel(photoTitle)
        .accessibilityHint("Shows a larger local preview")
      }
    }
  }

  private func groupHeading(_ title: String, total: Int, singular: String, plural: String)
    -> some View
  {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
      Text(title).font(.system(size: 25, weight: .medium, design: .serif))
        .accessibilityAddTraits(.isHeader)
      Spacer()
      Text("\(total.formatted()) \(total == 1 ? singular : plural)")
        .font(.system(size: 12)).foregroundStyle(palette.muted)
        .monospacedDigit()
    }
  }

  private func empty(_ title: String, message: String, icon: String) -> some View {
    VStack(spacing: 9) {
      Image(systemName: icon)
        .font(.system(size: 25, weight: .light))
        .foregroundStyle(palette.accent)
        .frame(width: 53, height: 53)
        .background(palette.panel, in: .rect(cornerRadius: 12))
        .accessibilityHidden(true)
      Text(title).font(.system(size: 26, design: .serif)).accessibilityAddTraits(.isHeader)
      Text(message).font(.callout).foregroundStyle(palette.muted)
      if model.plan == nil {
        Button("Scan library") { model.start(.plan) }
          .buttonStyle(PrimaryActionStyle(palette: palette))
          .padding(.top, 7).disabled(model.activity.busy)
      }
    }
    .multilineTextAlignment(.center)
    .frame(maxWidth: .infinity, minHeight: 270)
  }

  private func photoCount(_ count: Int) -> String {
    "\(count.formatted()) \(count == 1 ? "photo" : "photos")"
  }

  private struct Inspection: Identifiable {
    let title: String
    let source: PreviewSource
    var id: PreviewSource { source }
  }
}

extension Album {
  fileprivate var folder: String {
    path.split(separator: "/", maxSplits: 1).first.map(String.init) ?? path
  }
  fileprivate var title: String {
    path.split(separator: "/", maxSplits: 1).last.map(String.init) ?? path
  }
}
