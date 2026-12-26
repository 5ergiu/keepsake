import AppKit

@main struct Checks {
  @MainActor static func main() throws {
    _ = NSApplication.shared
    checkPlacement()

    let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    let fixture = URL(fileURLWithPath: CommandLine.arguments[2])
    let fixtureData = try Data(contentsOf: fixture)
    let plan = try JSONDecoder().decode(Plan.self, from: fixtureData)
    precondition(!plan.designs.isEmpty)
    try checkInvalidRect(in: fixtureData)

    let context = CGContext(
      data: nil, width: 1200, height: 1600, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.setFillColor(NSColor.systemTeal.cgColor)
    context.fill(CGRect(x: 0, y: 0, width: 1200, height: 1600))
    context.setFillColor(NSColor.systemOrange.cgColor)
    context.fill(CGRect(x: 0, y: 800, width: 1200, height: 800))
    let source = context.makeImage()!

    for design in plan.designs {
      try autoreleasepool {
        let data = try design.render { _ in source }
        let jpeg = directory.appending(path: design.name + ".jpg")
        try data.write(to: jpeg, options: .withoutOverwriting)
        let pdf = jpeg.deletingPathExtension().appendingPathExtension("pdf")
        if !design.wallpaper {
          do {
            try design.verifyFiles(at: jpeg)
            preconditionFailure("Verification accepted a missing PDF")
          } catch is Issue {}
          precondition(!FileManager.default.fileExists(atPath: pdf.path))
        }
        try design.verifyAndPrint(at: jpeg)
        try design.verifyFiles(at: jpeg)
        if design.wallpaper {
          precondition(!FileManager.default.fileExists(atPath: pdf.path))
        } else {
          let original = try Data(contentsOf: pdf)
          try design.verifyAndPrint(at: jpeg)
          let unchanged = try Data(contentsOf: pdf) == original
          precondition(unchanged, "Regenerating an edition replaced the existing PDF")
        }
        print("Validated", design.name, data.count)
      }
    }
    try checkConflictingPDF(in: directory, designs: plan.designs)
  }

  private static func checkConflictingPDF(in directory: URL, designs: [Design]) throws {
    let prints = designs.filter { !$0.wallpaper }
    guard let first = prints.first,
      let other = prints.first(where: { $0.width != first.width || $0.height != first.height })
    else { preconditionFailure("Expected print designs with different page sizes") }
    let testJPEG = directory.appending(path: "conflict.jpg")
    let testPDF = directory.appending(path: "conflict.pdf")
    let manager = FileManager.default
    try manager.copyItem(at: directory.appending(path: first.name + ".jpg"), to: testJPEG)
    try manager.copyItem(at: directory.appending(path: other.name + ".pdf"), to: testPDF)
    let before = try digest(testPDF)
    do {
      try first.verifyAndPrint(at: testJPEG)
      preconditionFailure("Accepted a PDF with the wrong page size")
    } catch is Issue {}
    let after = try digest(testPDF)
    precondition(after == before, "Verification replaced a conflicting print file")
  }

  private static func checkPlacement() {
    let source = CGSize(width: 4000, height: 3000)
    let frame = CGRect(x: 0, y: 0, width: 900, height: 1400)
    let spread = [
      CGRect(x: 0.03, y: 0.18, width: 0.2, height: 0.3),
      CGRect(x: 0.73, y: 0.2, width: 0.2, height: 0.3),
    ]
    precondition(frame.contains(placement(source, frame, spread)))
    precondition(placement(source, frame, []) == placement(source, frame, spread))

    let face = CGRect(x: 0.73, y: 0.2, width: 0.2, height: 0.3)
    let cropped = placement(source, frame, [face])
    precondition(cropped.contains(frame))
    let padded = face.insetBy(dx: -0.065, dy: -0.10)
    let translated = CGRect(
      x: cropped.minX + padded.minX * cropped.width,
      y: cropped.minY + padded.minY * cropped.height,
      width: padded.width * cropped.width, height: padded.height * cropped.height)
    precondition(frame.insetBy(dx: -0.001, dy: -0.001).contains(translated))
  }

  private static func checkInvalidRect(in fixture: Data) throws {
    var plan = try JSONSerialization.jsonObject(with: fixture) as! [String: Any]
    var designs = plan["designs"] as! [[String: Any]]
    var frames = designs[0]["frames"] as! [[String: Any]]
    frames[0]["rect"] = [0, 0, 10]
    designs[0]["frames"] = frames
    plan["designs"] = designs
    let invalid = try JSONSerialization.data(withJSONObject: plan)
    do {
      _ = try JSONDecoder().decode(Plan.self, from: invalid)
      preconditionFailure("Accepted an incomplete frame rectangle")
    } catch is DecodingError {}
  }
}
