import AppKit
import SwiftData
import UniformTypeIdentifiers
import ImageIO
import QuartzCore
import Carbon.HIToolbox

@main
@MainActor
struct MacOSRegression {
    static var checks = 0

    static func check(_ condition: @autoclosure () -> Bool, _ message: String) {
        precondition(condition(), message)
        checks += 1
    }

    static func png(red: UInt8, width: Int = 8, height: Int = 8) -> Data {
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: width * 4, bitsPerPixel: 32)!
        for pixel in 0..<(width * height) {
            let offset = pixel * 4
            bitmap.bitmapData![offset] = red
            bitmap.bitmapData![offset + 1] = 0
            bitmap.bitmapData![offset + 2] = 0
            bitmap.bitmapData![offset + 3] = 255
        }
        return bitmap.representation(using: .png, properties: [:])!
    }

    static func checkPanelContentReuse() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let panel = FloatingPanel(contentRect: NSRect(x: 0, y: 0, width: 360, height: 480))
        defer { panel.close() }
        var creations = 0
        func configure(_ layout: PanelLayout, _ size: NSSize) {
            panel.configureContent(layout: layout, size: size) {
                creations += 1
                let controller = NSViewController()
                controller.view = NSView(frame: CGRect(origin: .zero, size: size))
                return controller
            }
        }

        configure(.bar, NSSize(width: 1440, height: 300))
        let barContent = panel.contentViewController
        // Alternate display widths, then change the configured bar height.
        for size in [NSSize(width: 2560, height: 300), NSSize(width: 1440, height: 300),
                     NSSize(width: 1440, height: 400)] {
            configure(.bar, size)
            check(panel.contentViewController === barContent, "Cross-display resizing must retain the warmed controller")
            check(panel.contentView?.frame.size == size, "Reused content must fill the new panel size")
        }
        check(creations == 1, "Geometry changes must not rebuild panel content")

        configure(.vertical, NSSize(width: 360, height: 480))
        check(creations == 2 && panel.contentViewController !== barContent, "Switching layout must replace content")
        let verticalContent = panel.contentViewController
        configure(.vertical, NSSize(width: 360, height: 1000))
        check(panel.contentViewController === verticalContent, "Sidebar resizing must retain vertical content")
        panel.setContentSize(NSSize(width: 420, height: 900))
        configure(.vertical, NSSize(width: 360, height: 1000))
        check(panel.contentView?.frame.size == NSSize(width: 420, height: 900), "Unchanged configuration preserves manual resizing")
        configure(.bar, NSSize(width: 1440, height: 300))
        check(creations == 3, "Returning to bar layout must configure bar content")
        panel.contentViewController = nil
        configure(.bar, NSSize(width: 1440, height: 300))
        check(creations == 4, "Missing content must be recreated even when layout is unchanged")
    }

    static func checkDeleteKeys() {
        typealias K = KeyboardSelector
        func action(_ key: UInt16, repeat isRepeat: Bool = false, composing: Bool = false,
                    empty: Bool = true, selected: Bool = true, mods: NSEvent.ModifierFlags = []) -> K.Action {
            K.action(keyCode: key, modifiers: mods, isRepeat: isRepeat, composing: composing,
                     searchEmpty: empty, hasSelection: selected)
        }
        check(action(51) == .delete, "Backspace with empty search deletes the selection")
        check(action(51, repeat: true) == .swallow, "Held backspace never deletes a run of records")
        check(action(117, repeat: true) == .swallow, "Held forward delete never deletes a run of records")
        check(action(51, empty: false) == .pass, "Backspace edits a non-empty search")
        check(action(117, empty: false) == .pass, "Forward delete edits a non-empty search")
        check(action(51, composing: true) == .pass, "Backspace during IME composition belongs to the input method")
        check(action(51, selected: false) == .pass, "Backspace without selection passes through")
        check(action(51, mods: .command) == .pass, "⌘⌫ is left to the key handler")
        check(action(0) == .pass, "Other keys pass through")
    }

    static func checkBarHeightPreview() {
        let region = NSRect(x: 100, y: 50, width: 1600, height: 1000)
        let edge = BarGeometry.size(height: 300, region: region, attachToEdge: true)
        check(edge == NSSize(width: 1600, height: 300), "An edge-attached bar spans the full screen width")
        let inset = BarGeometry.size(height: 300, region: region, attachToEdge: false)
        check(inset.width == 1576, "A bar inside the visible area keeps a small side margin")
        check(BarGeometry.origin(size: edge, region: region, atTop: false, attachToEdge: true) == NSPoint(x: 100, y: 50),
              "An edge-attached bottom bar sits on the very bottom edge")
        check(BarGeometry.origin(size: inset, region: region, atTop: false, attachToEdge: false).y == 50 + BarGeometry.gap,
              "A bottom bar inside the visible area clears the Dock by the gap")
        check(BarGeometry.origin(size: edge, region: region, atTop: true, attachToEdge: true).y == 750,
              "A top bar hangs from the top edge")

        let settings = AppSettings.shared
        let previous = (settings.panelPosition, settings.barAttachToScreenEdge)
        defer { settings.panelPosition = previous.0; settings.barAttachToScreenEdge = previous.1 }
        settings.panelPosition = .bottom
        settings.barAttachToScreenEdge = true
        let preview = BarHeightPreview.shared
        preview.show(height: 320)
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        check(preview.isVisible && preview.frame == BarGeometry.frame(height: 320, on: screen, atTop: false, attachToEdge: true),
              "Dragging the height slider previews the bar at its real place and size")
        preview.show(height: 400)
        check(preview.frame?.height == 400, "The preview follows the slider while dragging")
        preview.hide(after: 0)
        let end = Date().addingTimeInterval(1)
        while preview.isVisible && Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
        check(!preview.isVisible, "Releasing the slider fades the preview out")
    }

    static func checkPanelMotion() {
        let panel = FloatingPanel(contentRect: NSRect(x: 0, y: 0, width: 600, height: 300))
        defer { panel.close() }
        panel.contentView = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 300))
        for position in PanelPosition.allCases {
            for effect in PanelAnimation.allCases {
                for reduceMotion in [false, true] {
                    panel.prepareEntrance(effect, position: position, reduceMotion: reduceMotion)
                    let layer = panel.contentView!.layer!
                    let slide = layer.animation(forKey: "paster.slideIn") as? CABasicAnimation
                    let fade = layer.animation(forKey: "paster.fadeIn")
                    let slidesFromEdge = effect == .slideFromEdge && !reduceMotion
                        && position != .cursor && position != .center
                    check(panel.hasShadow != slidesFromEdge,
                          "Only Slide from Edge hides the static window shadow while it travels")
                    if effect == .none {
                        check(slide == nil && fade == nil, "Off cancels a previous entrance immediately")
                    } else if reduceMotion || effect == .fade {
                        check(slide == nil && fade != nil, "Reduce Motion permits opacity only")
                    } else if slidesFromEdge {
                        let along = position == .left || position == .right ? 600.0 : 300.0
                        check(slide != nil && fade == nil, "Slide from Edge moves the solid panel without fading")
                        check(abs((slide!.fromValue as! NSNumber).doubleValue) == along,
                              "Slide from Edge travels the panel's full size, starting just past the screen edge")
                    } else {
                        check(slide != nil && fade != nil, "Motion effects include a short slide")
                        check(abs((slide!.fromValue as! NSNumber).doubleValue) <= 28,
                              "Large panels must not travel their full width or height")
                    }
                    let squash = layer.animation(forKey: "paster.squash") as? CASpringAnimation
                    if effect == .jelly && !reduceMotion {
                        let from = (squash?.fromValue as? NSValue)?.caTransform3DValue
                        check(squash?.isAdditive == true, "Jelly squash stacks on top of the slide")
                        check(from.map { $0.m11 <= 1 && $0.m22 <= 1 && min($0.m11, $0.m22) >= 0.85 } == true,
                              "Jelly only squashes, so nothing is clipped by the window edge")
                        check(squash.map { $0.damping / (2 * ($0.stiffness * $0.mass).squareRoot()) < 0.5 } == true,
                              "Jelly squash is underdamped enough to wobble")
                    } else {
                        check(squash == nil, "Only Jelly adds the squash animation")
                    }
                    check(layer.opacity == 1 && CATransform3DIsIdentity(layer.transform),
                          "Model layer stays at its final state when entrance is interrupted")
                }
            }
        }
        panel.prepareEntrance(.elastic, position: .bottom, reduceMotion: false)
        panel.cancelEntrance()
        check(panel.contentView!.layer!.animationKeys()?.isEmpty != false,
              "Dismissing mid-animation must remove all entrance effects")
        panel.prepareEntrance(.smooth, position: .right, reduceMotion: false)
        check(panel.contentView!.layer!.animation(forKey: "paster.slideIn") != nil && panel.hasShadow,
              "Immediate reopening starts a fresh animation with its shadow intact")
        panel.prepareEntrance(.slideFromEdge, position: .bottom, reduceMotion: false)
        panel.cancelEntrance()
        check(panel.hasShadow, "Dismissing a slide from the edge restores the window shadow")
    }

    static func checkWheelNavigation() {
        var wheel = WheelNavigation()
        func scroll(_ dy: CGFloat, x: CGFloat = 0, precise: Bool = true,
                    phase: NSEvent.Phase = [], momentum: NSEvent.Phase = [],
                    at time: TimeInterval) -> Int? {
            wheel.steps(dx: x, dy: dy, precise: precise, phase: phase,
                        momentum: momentum, timestamp: time)
        }
        check(scroll(-3, at: 1) == 0, "Precise mouse wheel starts accumulating rather than passing through")
        check(scroll(-7, at: 1.35) == 0, "A small movement stays on the current card")
        check(scroll(-20, at: 1.70) == 1, "Slow, spaced-out wheel input still completes a step")
        check(scroll(-95, at: 1.72) == 3, "Quick travel advances several cards at once")
        check(scroll(30, at: 1.74) == -1, "Reversal does not have to overcome leftover travel")
        wheel.reset()
        let slow = (0..<12).map { scroll(-10, at: 2 + Double($0) * 0.4) ?? 0 }
        wheel.reset()
        let fast = (0..<3).map { scroll(-40, at: 2 + Double($0) * 0.01) ?? 0 }
        check(slow.reduce(0, +) == 4 && fast.reduce(0, +) == 4,
              "Equal total travel covers the same number of cards at different speeds and event sizes")
        check(scroll(-29, at: 3) == 0, "Sub-card movement is held until enough travel accumulates")
        wheel.reset()
        check(scroll(-9, at: 4) == 0, "Reopening discards old residual movement")
        check(scroll(0, phase: .ended, at: 4.01) == nil, "Zero-delta end events without a known axis pass through")
        check(scroll(-1, phase: .began, at: 4.02) == 0, "A new gesture does not inherit old fractional travel")
        wheel.reset()
        check(scroll(-2, x: -12, phase: .began, at: 5) == nil, "Horizontal gestures stay native")
        check(scroll(-15, x: -1, phase: .changed, at: 5.01) == nil, "Diagonal jitter does not change the gesture axis")
        check(scroll(0, phase: .ended, at: 5.02) == nil, "Finger-lift event reaches native scrolling")
        check(scroll(-1, x: -10, momentum: .began, at: 5.03) == nil, "Horizontal momentum stays native")
        check(scroll(0, momentum: .ended, at: 5.04) == nil, "Momentum-end event reaches native scrolling")
        check(scroll(-30, phase: .began, at: 5.05) == 1, "Vertical precise gestures select even when a driver supplies phases")
        check(scroll(0, phase: .ended, at: 5.06) == 0, "Lifting after vertical selection ends the gesture")
        check(scroll(-90, momentum: .began, at: 5.07) == 0, "Vertical inertia does not overshoot the selected card")
        check(scroll(0, momentum: .ended, at: 5.08) == 0, "Vertical inertia ends without a late step")
        check(scroll(0, x: -20, at: 6) == nil, "Unphased horizontal precise events stay native")
        check(scroll(-1, precise: false, at: 7) == 1, "Ordinary mouse wheels still select")
        check(scroll(-1, precise: false, at: 7) == 0, "Redelivery of the same notch does not overstep")
        check(scroll(-1, precise: false, at: 7.01) == 1, "Fast consecutive notches are preserved")
        check(scroll(1, precise: false, at: 7.02) == -1, "A quick coarse reversal changes direction immediately")
    }

    static func main() throws {
        checkPanelContentReuse()
        checkPanelMotion()
        checkBarHeightPreview()
        checkWheelNavigation()
        try checkClipboardBoundaries()
        try checkHistoryAgeCleanup()
        var seen: [Int: Data] = [:]
        var collision: (Data, Data)?
        for value in 0...255 {
            let data = png(red: UInt8(value))
            if let other = seen[data.count], other != data { collision = (other, data); break }
            seen[data.count] = data
        }
        let (a, b) = collision!
        check(a.count == b.count && a != b, "Fixture must contain distinct, equal-length PNGs")
        let first = ClipboardItem(type: .image, imageData: a)
        check(first.deduplicationKey != ClipboardItem(type: .image, imageData: b).deduplicationKey,
              "Different images must both be recorded")
        check(first.deduplicationKey == ClipboardItem(type: .image, imageData: a).deduplicationKey,
              "Repeated identical images must still deduplicate")
        let regular = ClipboardItem(type: .richText, text: "Hello", rtfData: Data("{\\rtf1 Hello}".utf8))
        let bold = ClipboardItem(type: .richText, text: "Hello", rtfData: Data("{\\rtf1 \\b Hello}".utf8))
        check(regular.deduplicationKey != bold.deduplicationKey, "Rich text formatting must be preserved")
        first.contentDigest = first.computedDeduplicationKey
        check(first.deduplicationKey == first.computedDeduplicationKey, "Cached and legacy fingerprints agree")

        let processed = ImageUtils.processForStorage(png(red: 100, width: 4000, height: 1))!
        for (data, bound) in [(processed.image, 1600), (processed.thumbnail, 240)] {
            let source = CGImageSourceCreateWithData(data as CFData, nil)!
            let image = CGImageSourceCreateImageAtIndex(source, 0, nil)!
            check(image.width <= bound && image.height >= 1, "Downsample pixel size and keep narrow images valid")
        }
        let thumbnailType = CGImageSourceGetType(CGImageSourceCreateWithData(processed.thumbnail as CFData, nil)!)! as String
        check(thumbnailType == UTType.jpeg.identifier, "Thumbnails are stored as JPEG")
        let imageType = CGImageSourceGetType(CGImageSourceCreateWithData(processed.image as CFData, nil)!)! as String
        check(imageType == UTType.png.identifier, "Full-size images stay lossless PNG")
        check(ImageUtils.processForStorage(Data("not an image".utf8)) == nil, "Malformed images fail safely")

        check(ClipboardSelection.afterDeleting(2, from: [1, 2, 3]) == 3, "Middle deletion selects next item")
        check(ClipboardSelection.afterDeleting(3, from: [1, 2, 3]) == 2, "Last deletion selects previous item")
        check(ClipboardSelection.afterDeleting(1, from: [1]) == nil, "Last remaining item leaves no selection")
        check(ClipboardSelection.afterDeleting(1, from: [1, 2]) == 2, "First deletion selects next item")
        checkDeleteKeys()
        for preset in EffectsPreset.selectable {
            check(EffectsPreset.matching(preset.options!) == preset, "Preset \(preset) round-trips through its options")
        }
        var tweaked = EffectsPreset.balanced.options!
        tweaked.selectionShadow = false
        check(EffectsPreset.matching(tweaked) == .custom, "A changed detail reads back as a custom combination")
        tweaked = EffectsPreset.balanced.options!
        tweaked.hoverAnimation = true
        check(EffectsPreset.matching(tweaked) == .effects, "Balanced differs from Effects only by the hover fade")
        check(EffectsPreset.balanced.options!.hoverAnimation == false, "Balanced keeps the costly hover fade off")
        check(EffectsPreset.performance.options!.panelAnimation == .none, "Responsive mode shows the panel instantly")
        let padded = ClipboardItem(text: "  \n hello world \n ")
        check(padded.previewSnippet(limit: 100) == padded.previewText, "Short snippet matches the trimmed preview")
        check(padded.previewSnippet(limit: 5) == "hello", "Snippet is bounded and starts after leading whitespace")
        check(ClipboardItem(text: String(repeating: "x", count: 50_000)).previewSnippet(limit: 800).count == 800,
              "Long text is cut before layout")
        check(ClipboardItem(text: " \n ").previewSnippet(limit: 10).isEmpty, "Whitespace-only text yields an empty snippet")
        check(KeyCodeTranslator.isReservedShortcut(keyCode: 8, carbonModifiers: UInt32(cmdKey)), "⌘C is reserved")
        check(!KeyCodeTranslator.isReservedShortcut(keyCode: 9, carbonModifiers: UInt32(cmdKey | shiftKey)),
              "⌘⇧V stays available as a hotkey")
        check(FloatingPanel.presentationLevel.rawValue > Int(CGWindowLevelForKey(.dockWindow)), "Panel must be above Dock")
        check(FloatingPanel.presentationLevel.rawValue < Int(CGWindowLevelForKey(.mainMenuWindow)), "Panel must stay below menus")

        for marker in ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType", "com.agilebits.onepassword"] {
            check(ClipboardMonitor.hasPrivateContent(types: [.string, .init(marker)]), "Never retain marked content")
        }
        check(!ClipboardMonitor.hasPrivateContent(types: [.string]), "Normal text remains recordable")
        check(ClipboardMonitor.shouldSkipCopy(previousBundleID: "secret", currentBundleID: "editor", excluded: ["secret"]),
              "Copy then immediately leave an excluded app")
        check(ClipboardMonitor.shouldSkipCopy(previousBundleID: "editor", currentBundleID: "secret", excluded: ["secret"]),
              "Entering an excluded app also suppresses ambiguous content")
        check(!ClipboardMonitor.shouldSkipCopy(previousBundleID: "editor", currentBundleID: "browser", excluded: ["secret"]),
              "Ordinary app transitions remain recordable")

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("PasterRegression-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let schema = PersistenceManager.schema
        let badStore = root.appendingPathComponent("corrupt.store")
        let original = Data("Preserve this original database even when opening fails".utf8)
        try original.write(to: badStore)
        let fallback = PersistenceManager(configuration: ModelConfiguration(schema: schema, url: badStore))
        check(fallback.storageError != nil, "A failed open must be reported")
        let preserved = try Data(contentsOf: badStore)
        check(preserved == original, "Never remove or replace a failed database")
        fallback.mainContext.insert(ClipboardItem(text: "temporary session"))
        try fallback.mainContext.save()
        let temporaryItems = try fallback.mainContext.fetch(FetchDescriptor<ClipboardItem>())
        check(temporaryItems.count == 1, "Fallback remains usable without touching original data")

        let store = root.appendingPathComponent("roundtrip.store")
        let persistent = PersistenceManager(configuration: ModelConfiguration(schema: schema, url: store))
        check(persistent.storageError == nil, "Valid storage opens normally")
        first.isPinned = true
        persistent.mainContext.insert(first)
        persistent.mainContext.insert(bold)
        try persistent.mainContext.save()
        let reopened = PersistenceManager(configuration: ModelConfiguration(schema: schema, url: store))
        let rows = try reopened.mainContext.fetch(FetchDescriptor<ClipboardItem>())
        check(rows.count == 2, "History survives reopening")
        check(rows.first(where: { $0.isPinned })?.deduplicationKey == first.deduplicationKey, "Pinned image digest survives reopening")
        try checkImageStorage(root: root)
        print("PASS: \(checks) macOS regression checks")
    }

    static func checkClipboardBoundaries() throws {
        typealias Action = ClipboardViewModel.PasteKeyAction
        check(Action.resolve(target: 10, frontmost: 10, beforeDeadline: true) == .send(10), "Send to the original process")
        check(Action.resolve(target: 10, frontmost: 11, beforeDeadline: true) == .wait, "Wait for the original app")
        check(Action.resolve(target: 10, frontmost: 11, beforeDeadline: false) == .cancel, "Never paste into the wrong app on timeout")
        check(Action.resolve(target: nil, frontmost: 11, beforeDeadline: true) == .cancel, "A missing target cancels delivery")

        let store = PersistenceManager(configuration: ModelConfiguration(schema: PersistenceManager.schema, isStoredInMemoryOnly: true))
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let monitor = ClipboardMonitor(context: store.mainContext, settings: .shared, pasteboard: board)
        let sender = NSWorkspace.shared.runningApplications.first {
            $0.bundleIdentifier != nil && $0.processIdentifier != ProcessInfo.processInfo.processIdentifier
                && !AppSettings.shared.isExcluded(bundleID: $0.bundleIdentifier)
        }!
        monitor.poll(source: sender)
        let padded = "  https://example.com/path?q=1  \n"
        board.clearContents()
        board.setString(padded, forType: .string)
        monitor.poll(source: .current)
        board.clearContents()
        board.setString("another copy", forType: .string)
        board.setString("test.paster.declared", forType: .init("org.nspasteboard.source"))
        monitor.poll(source: .current)
        board.clearContents()
        board.setString("third copy", forType: .string)
        monitor.poll(source: .current)

        let all = FetchDescriptor<ClipboardItem>(sortBy: [SortDescriptor(\.createdAt)])
        let deadline = Date.now.addingTimeInterval(2)
        while try store.mainContext.fetchCount(all) < 3, Date.now < deadline {
            RunLoop.current.run(until: Date.now.addingTimeInterval(0.01))
        }
        let rows = try store.mainContext.fetch(all)
        check(rows.count == 3, "All three captures reached storage")
        let link = "https://example.com/path?q=1"
        check(rows[0].urlString == link, "Store the trimmed URL after capture")
        check(rows[0].sourceBundleID == sender.bundleIdentifier && rows[0].sourceAppName == sender.localizedName,
              "A pending copy belongs to the app active before the switch")
        check(rows[1].sourceBundleID == "test.paster.declared", "An explicit source takes priority")
        check(rows[2].sourceBundleID == NSRunningApplication.current.bundleIdentifier, "The next copy belongs to the new app")

        for item in [rows[0], ClipboardItem(type: .url, text: padded, urlString: padded)] {
            PasteService.shared.copyToPasteboard(item, to: board)
            check(board.string(forType: .URL) == link && board.string(forType: .string) == link,
                  "New and existing records provide both URL and text on the pasteboard")
        }
        PasteService.shared.copyToPasteboard(ClipboardItem(type: .url, text: "original", urlString: "invalid URL"), to: board)
        check(board.string(forType: .string) == "original", "Invalid stored URLs retain a text fallback")
    }

    static func checkHistoryAgeCleanup() throws {
        let store = PersistenceManager(configuration: ModelConfiguration(schema: PersistenceManager.schema, isStoredInMemoryOnly: true))
        let cutoff = Date(timeIntervalSince1970: 1_700_000_000)
        let old = cutoff.addingTimeInterval(-1)
        let pinned = ClipboardItem(text: "keep", createdAt: old)
        pinned.isPinned = true
        for item in [ClipboardItem(type: .image, imageData: png(red: 5), createdAt: old), pinned,
                     ClipboardItem(text: "boundary", createdAt: cutoff), ClipboardItem(text: "new")] {
            store.mainContext.insert(item)
        }
        try store.mainContext.save()
        let count = try store.countUnpinnedItems(before: cutoff)
        check(count == 1, "Age preview excludes pinned, new and exact-cutoff rows")
        try store.deleteUnpinnedItems(before: cutoff)
        try store.deleteUnpinnedItems(before: cutoff)
        let rows = try store.mainContext.fetch(FetchDescriptor<ClipboardItem>())
        check(Set(rows.compactMap(\.text)) == ["keep", "boundary", "new"], "Age cleanup deletes exactly the previewed rows")
        let images = try store.mainContext.fetchCount(FetchDescriptor<ClipboardImage>())
        check(images == 0, "Age cleanup releases the deleted image")
    }

    /// Full-size images live in their own entity so list fetches never load them, and rows
    /// written by older versions into the inline column are moved over on open.
    static func checkImageStorage(root: URL) throws {
        let schema = PersistenceManager.schema
        let store = root.appendingPathComponent("images.store")
        let large = Data(repeating: 0xAB, count: 512_000)
        // Keep the manager alive: its container owns the context used below.
        let initial = PersistenceManager(configuration: ModelConfiguration(schema: schema, url: store))
        let context = initial.mainContext
        let fresh = ClipboardItem(type: .image, imageData: large, thumbnailData: png(red: 1))
        check(fresh.imageData == large, "Image is readable before the item is inserted")
        context.insert(fresh)
        // Simulate a row persisted by an older version: bytes still in the legacy inline column.
        let legacy = ClipboardItem(type: .image, thumbnailData: png(red: 2))
        legacy.legacyImageData = large
        context.insert(legacy)
        let orphan = ClipboardImage(data: large)
        context.insert(orphan)
        try context.save()

        let reopened = PersistenceManager(configuration: ModelConfiguration(schema: schema, url: store))
        let ctx = reopened.mainContext
        func imageRows() throws -> Int { try ctx.fetchCount(FetchDescriptor<ClipboardImage>()) }
        let legacyRows = try ctx.fetchCount(FetchDescriptor<ClipboardItem>(predicate: #Predicate { $0.legacyImageData != nil }))
        check(legacyRows == 0, "Opening the store moves legacy inline images out of the item row")
        let afterOpen = try imageRows()
        check(afterOpen == 2, "One image row per item; orphans are removed on open")
        let items = try ctx.fetch(FetchDescriptor<ClipboardItem>())
        check(items.count == 2 && items.allSatisfy { $0.imageData == large }, "Both images stay readable after migration")
        check(reopened.migrateLegacyImages() == 0, "Migration is idempotent")

        for item in items { ctx.delete(item) }
        try ctx.save()
        let afterDelete = try imageRows()
        check(afterDelete == 0, "Deleting an item cascades to its image")

        let replaced = ClipboardItem(type: .image, imageData: large)
        ctx.insert(replaced)
        replaced.imageData = Data([1, 2, 3])
        replaced.imageData = nil
        try ctx.save()
        let afterClear = try imageRows()
        check(afterClear == 0, "Replacing or clearing an image leaves no stray rows")
        try checkThumbnailRegeneration(root: root)
    }

    /// Older versions stored Retina-sized PNG thumbnails of several hundred KB; they are
    /// regenerated from the original on open, and decoded thumbnails are cached per item.
    static func checkThumbnailRegeneration(root: URL) throws {
        let schema = PersistenceManager.schema
        let store = root.appendingPathComponent("thumbnails.store")
        let original = png(red: 40, width: 1200, height: 900)
        // Noise-free PNGs compress well, so pad a large legacy thumbnail past the threshold.
        var legacyThumbnail = png(red: 40, width: 480, height: 360)
        legacyThumbnail.append(Data(count: ImageUtils.oversizedThumbnailBytes))
        let manager = PersistenceManager(configuration: ModelConfiguration(schema: schema, url: store))
        let oversized = ClipboardItem(type: .image, imageData: original, thumbnailData: legacyThumbnail)
        let modern = ClipboardItem(type: .image, imageData: original, thumbnailData: ImageUtils.thumbnail(from: original)!)
        let modernThumbnail = modern.thumbnailData
        let broken = ClipboardItem(type: .image, thumbnailData: legacyThumbnail)
        for item in [oversized, modern, broken] { manager.mainContext.insert(item) }
        try manager.mainContext.save()

        let reopened = PersistenceManager(configuration: ModelConfiguration(schema: schema, url: store))
        let items = try reopened.mainContext.fetch(FetchDescriptor<ClipboardItem>(sortBy: [SortDescriptor(\.createdAt)]))
        check(items.count == 3, "All image rows survive thumbnail regeneration")
        let regenerated = items[0].thumbnailData!
        check(regenerated.count < ImageUtils.oversizedThumbnailBytes, "Oversized legacy thumbnail is replaced on open")
        let regeneratedSource = CGImageSourceCreateWithData(regenerated as CFData, nil)!
        let regeneratedImage = CGImageSourceCreateImageAtIndex(regeneratedSource, 0, nil)!
        check(max(regeneratedImage.width, regeneratedImage.height) <= ImageUtils.thumbnailMaxDimension,
              "Regenerated thumbnail respects the pixel bound")
        check(items[0].imageData == original, "Regeneration leaves the original untouched")
        check(items[1].thumbnailData == modernThumbnail, "Already small thumbnails are left alone")
        check(items[2].thumbnailData == legacyThumbnail, "Rows without an original keep their thumbnail")
        check(reopened.regenerateOversizedThumbnails() == 0, "Regeneration is idempotent")

        let cache = ThumbnailCache.shared
        var decodes = 0
        func decode() -> Data? { decodes += 1; return regenerated }
        let first = cache.image(for: items[0].id, data: decode())
        let second = cache.image(for: items[0].id, data: decode())
        check(first != nil && first === second && decodes == 1, "Thumbnail decoding is cached per item")
        check(cache.image(for: UUID(), data: nil) == nil, "Missing data yields no cached image")
        cache.invalidate(items[0].id)
        _ = cache.image(for: items[0].id, data: decode())
        check(decodes == 2, "Invalidation forces a fresh decode")
        try checkStorageMaintenance(root: root)
    }

    /// Storage statistics, VACUUM with the container open, detached image reads and the
    /// decoded-cache counter behind the Settings storage section.
    static func checkStorageMaintenance(root: URL) throws {
        let schema = PersistenceManager.schema
        let store = root.appendingPathComponent("maintenance.store")
        let manager = PersistenceManager(configuration: ModelConfiguration(schema: schema, url: store))
        let ctx = manager.mainContext
        let blob = Data(repeating: 0x5A, count: 400_000)
        let thumb = png(red: 9)
        var items: [ClipboardItem] = []
        for _ in 0..<12 {
            let item = ClipboardItem(type: .image, imageData: blob, thumbnailData: thumb)
            ctx.insert(item)
            items.append(item)
        }
        ctx.insert(ClipboardItem(text: "plain"))
        try ctx.save()

        let stats = manager.storageStats()!
        check(stats.itemCount == 13 && stats.imageCount == 12, "Statistics count items and images")
        check(stats.imageBytes == 12 * blob.count && stats.thumbnailBytes == 12 * thumb.count,
              "Statistics sum image and thumbnail bytes via SQL")
        check(stats.fileBytes > stats.imageBytes, "File size includes stored data")

        let detached = items[0].detachedImageData()
        check(detached == blob, "Detached read returns the full original")
        check(ClipboardItem(type: .image, imageData: blob).detachedImageData() == blob,
              "Detached read falls back to memory before insertion")

        for item in items.dropFirst(2) { ctx.delete(item) }
        try ctx.save()
        let afterDelete = manager.storageStats()!
        check(afterDelete.imageCount == 2 && afterDelete.reclaimableBytes > 0, "Deleted rows leave reclaimable pages")
        let freed = manager.compactStorage()
        check(freed != nil && freed! > 0, "VACUUM with the container open shrinks the file")
        let compacted = manager.storageStats()!
        check(compacted.reclaimableBytes == 0 && compacted.fileBytes < afterDelete.fileBytes, "Compaction reclaims free pages")
        let survivors = try ctx.fetch(FetchDescriptor<ClipboardItem>(predicate: #Predicate { $0.typeRaw == "image" }))
        check(survivors.count == 2 && survivors.allSatisfy { $0.imageData == blob }, "Data survives compaction")
        ctx.insert(ClipboardItem(type: .image, imageData: blob))
        try ctx.save()
        check(manager.storageStats()!.imageCount == 3, "The container keeps working after compaction")
        let reopened = PersistenceManager(configuration: ModelConfiguration(schema: schema, url: store))
        let reopenedImages = try reopened.mainContext.fetchCount(FetchDescriptor<ClipboardImage>())
        check(reopened.storageError == nil && reopenedImages == 3, "Compacted store reopens cleanly")

        let cache = ThumbnailCache.shared
        cache.removeAll()
        check(cache.count == 0, "Cleared cache reports zero entries")
        _ = cache.image(for: items[0].id, data: thumb)
        _ = cache.image(for: items[1].id, data: thumb)
        _ = cache.image(for: items[1].id, data: thumb)
        check(cache.count == 2, "Cache counts distinct decoded images")
        cache.invalidate(items[0].id)
        check(cache.count == 1, "Invalidation updates the counter")
        cache.removeAll()
        check(cache.count == 0, "Clearing the cache resets the counter")
    }
}
