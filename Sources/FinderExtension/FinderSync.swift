import AppKit
import FinderSync
import Foundation
import UniformTypeIdentifiers
import os

@objc(FinderSync)
class FinderSync: FIFinderSync {
    private let logger = Logger(subsystem: SuperMenuConstants.extensionBundleID, category: "FinderSync")
    private let lock = NSLock()
    private var actionTable: [Int: ActionPayload] = [:]
    private var nextActionTag: Int = 1000

    override init() {
        super.init()
        applyWatchedDirectories()

        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(handleConfigDidChange),
            name: Notification.Name("com.codingcn.SuperMenu.configDidChange"),
            object: nil
        )
    }

    deinit {
        DistributedNotificationCenter.default().removeObserver(self)
    }

    @objc private func handleConfigDidChange() {
        applyWatchedDirectories()
    }

    private func applyWatchedDirectories() {
        let cfg = ConfigStore.shared.loadConfig(isExtension: true)
        let dirs = cfg.general.watchedDirectories
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let urls = (dirs.isEmpty ? ["/", "/Volumes"] : dirs).map { URL(fileURLWithPath: $0) }
        FIFinderSyncController.default().directoryURLs = Set(urls)
    }

    override var toolbarItemName: String { "SuperMenu" }
    override var toolbarItemToolTip: String { "SuperMenu" }
    override var toolbarItemImage: NSImage {
        NSImage(systemSymbolName: "cursorarrow.click.2", accessibilityDescription: "SuperMenu")
            ?? NSImage(named: NSImage.actionTemplateName)!
    }

    // MARK: - Context Analysis

    private enum ClipboardContentKind {
        case image
        case text
        case none
    }

    private struct MenuContext {
        let menuKind: FIMenuKind
        let targetDir: String
        let selectedPaths: [String]
        let clipboard: ClipboardContentKind

        var isBlankSpace: Bool {
            menuKind == .contextualMenuForContainer || selectedPaths.isEmpty
        }

        var hasSelection: Bool { !selectedPaths.isEmpty }

        var isSingleFile: Bool {
            guard selectedPaths.count == 1, let first = selectedPaths.first else { return false }
            var isDir: ObjCBool = false
            return FileManager.default.fileExists(atPath: first, isDirectory: &isDir) && !isDir.boolValue
        }

        var isAllFolders: Bool {
            guard !selectedPaths.isEmpty else { return false }
            return selectedPaths.allSatisfy { p in
                var isDir: ObjCBool = false
                return FileManager.default.fileExists(atPath: p, isDirectory: &isDir) && isDir.boolValue
            }
        }

        var isAllFiles: Bool {
            guard !selectedPaths.isEmpty else { return false }
            return selectedPaths.allSatisfy { p in
                var isDir: ObjCBool = false
                return FileManager.default.fileExists(atPath: p, isDirectory: &isDir) && !isDir.boolValue
            }
        }
    }

    private func inspectClipboard() -> ClipboardContentKind {
        let pb = NSPasteboard.general
        guard let types = pb.types, !types.isEmpty else { return .none }
        // Ignore normal Finder file copies (user is using native Cmd+C / Cmd+V for files)
        if types.contains(.fileURL) {
            return .none
        }
        if types.contains(.png) || types.contains(.tiff) {
            return .image
        }
        if types.contains(.string),
           let str = pb.string(forType: .string),
           !str.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .text
        }
        return .none
    }

    // MARK: - Menu Builder

    override func menu(for menuKind: FIMenuKind) -> NSMenu {
        let rootMenu = NSMenu(title: "SuperMenu")
        guard menuKind == .contextualMenuForContainer
            || menuKind == .contextualMenuForItems
            || menuKind == .contextualMenuForSidebar
            || menuKind == .toolbarItemMenu else {
            return rootMenu
        }

        let config = ConfigStore.shared.loadConfig(isExtension: true)
        let style = config.general.menuIconStyle
        let controller = FIFinderSyncController.default()
        let targetURL = controller.targetedURL() ?? URL(fileURLWithPath: NSHomeDirectory())
        let selectedURLs = controller.selectedItemURLs() ?? []

        // Keep only recent tags without wiping currently displayed menu items
        lock.lock()
        if actionTable.count > 400 {
            let cutoff = nextActionTag - 150
            actionTable = actionTable.filter { $0.key >= cutoff }
        }
        lock.unlock()

        let ctx = MenuContext(
            menuKind: menuKind,
            targetDir: targetURL.path,
            selectedPaths: selectedURLs.map { $0.path },
            clipboard: inspectClipboard()
        )

        let targetContainer: NSMenu
        if config.general.wrapAllInRootSubmenu {
            let wrap = NSMenuItem(title: config.general.rootSubmenuTitle, action: nil, keyEquivalent: "")
            wrap.image = nativeSymbol("cursorarrow.click.2", accent: Palette.blue, style: style)
            let sub = NSMenu(title: config.general.rootSubmenuTitle)
            wrap.submenu = sub
            rootMenu.addItem(wrap)
            targetContainer = sub
        } else {
            targetContainer = rootMenu
        }

        // Dynamic priority item: "移到此处 (N 项)" when CutBoard has pending items and user right-clicks a folder / blank space
        let cutEnabled = config.menuItems.first(where: { $0.kind == .cutMove })?.enabled ?? true
        if cutEnabled && !config.cutBoard.paths.isEmpty && (ctx.isBlankSpace || ctx.isAllFolders) {
            let n = config.cutBoard.paths.count
            targetContainer.addItem(
                makeItem(
                    title: n == 1 ? "移到此处（1 项）" : "移到此处（\(n) 项）",
                    image: nativeSymbol("folder.badge.plus", accent: Palette.green, style: style),
                    payload: ActionPayload(kind: .pasteMovedItems, targetDirectory: ctx.targetDir, selectedPaths: ctx.selectedPaths)
                )
            )
        }

        var secondaryItems: [NSMenuItem] = []

        for setting in config.menuItems where setting.enabled {
            let built = buildEntries(for: setting.kind, placement: setting.placement, config: config, ctx: ctx, style: style)
            guard !built.isEmpty else { continue }

            if setting.placement == .primary {
                for item in built {
                    targetContainer.addItem(item)
                }
            } else {
                if !secondaryItems.isEmpty && (setting.kind == .permanentDelete || setting.kind == .customScripts || setting.kind == .toggleHidden) {
                    secondaryItems.append(.separator())
                }
                secondaryItems.append(contentsOf: built)
            }
        }

        // Extra copy-path variants neatly inside "更多操作 ▸" when primary "拷贝路径" is active
        let copyEnabled = config.menuItems.first(where: { $0.kind == .copyPath })?.enabled ?? true
        if copyEnabled {
            var extraCopy: [NSMenuItem] = []
            if config.details.includeEscapedPathInMore {
                extraCopy.append(
                    makeItem(
                        title: "拷贝 Shell 转义路径",
                        image: nativeSymbol("terminal", accent: Palette.slate, style: style),
                        payload: ActionPayload(kind: .copyEscapedPath, targetDirectory: ctx.targetDir, selectedPaths: ctx.selectedPaths)
                    )
                )
            }
            if config.details.includeFileNameInMore {
                extraCopy.append(
                    makeItem(
                        title: ctx.selectedPaths.count > 1 ? "拷贝文件名" : "拷贝名称",
                        image: nativeSymbol("textformat", accent: Palette.slate, style: style),
                        payload: ActionPayload(kind: .copyFileName, targetDirectory: ctx.targetDir, selectedPaths: ctx.selectedPaths)
                    )
                )
            }
            if config.details.includeFileURLInMore {
                extraCopy.append(
                    makeItem(
                        title: "拷贝 file:// 链接",
                        image: nativeSymbol("link", accent: Palette.slate, style: style),
                        payload: ActionPayload(kind: .copyFileURL, targetDirectory: ctx.targetDir, selectedPaths: ctx.selectedPaths)
                    )
                )
            }
            if !extraCopy.isEmpty {
                if !secondaryItems.isEmpty {
                    secondaryItems.insert(.separator(), at: 0)
                }
                secondaryItems.insert(contentsOf: extraCopy, at: 0)
            }
        }

        // Clean trailing/leading/duplicate separators in secondaryItems
        let cleanedSecondary = cleanSeparators(secondaryItems)
        if !cleanedSecondary.isEmpty {
            let moreTitle = config.general.moreSubmenuTitle.isEmpty ? "更多操作" : config.general.moreSubmenuTitle
            let moreItem = NSMenuItem(title: moreTitle, action: nil, keyEquivalent: "")
            moreItem.image = nativeSymbol("ellipsis.circle", accent: Palette.slate, style: style)
            let sub = NSMenu(title: moreTitle)
            for item in cleanedSecondary {
                sub.addItem(item)
            }
            moreItem.submenu = sub
            targetContainer.addItem(moreItem)
        }

        return rootMenu
    }

    private func cleanSeparators(_ items: [NSMenuItem]) -> [NSMenuItem] {
        var result: [NSMenuItem] = []
        for item in items {
            if item.isSeparatorItem {
                if result.isEmpty || result.last?.isSeparatorItem == true { continue }
            }
            result.append(item)
        }
        while result.last?.isSeparatorItem == true {
            result.removeLast()
        }
        return result
    }

    // MARK: - Context-Aware Module Builders

    private func buildEntries(
        for kind: MenuItemKind,
        placement: MenuPlacement,
        config: SuperMenuConfig,
        ctx: MenuContext,
        style: MenuIconStyle
    ) -> [NSMenuItem] {
        switch kind {
        case .newFile:
            // Show on blank space by default; only show on file click if user explicitly opted in
            guard ctx.isBlankSpace || config.details.showNewFileOnItemClick else { return [] }
            let subItems = buildNewFileSubItems(config: config, ctx: ctx, style: style)
            guard !subItems.isEmpty else { return [] }
            let parent = NSMenuItem(title: "新建文件", action: nil, keyEquivalent: "")
            parent.image = nativeSymbol("doc.badge.plus", accent: Palette.blue, style: style)
            let sub = NSMenu(title: "新建文件")
            subItems.forEach { sub.addItem($0) }
            parent.submenu = sub
            return [parent]

        case .openTerminal:
            let terms = config.terminals.filter { $0.enabled }
            guard !terms.isEmpty else { return [] }
            // On file selection, still useful on folders & blank space (and on files if user wants)
            if placement == .primary {
                let pinned = terms.filter { $0.pinnedDirect }
                let targets = pinned.isEmpty ? [terms[0]] : pinned
                if targets.count == 1, let first = targets.first {
                    let icon = (style == .nativeMonochrome)
                        ? nativeSymbol("terminal", accent: Palette.green, style: style)
                        : loadAppIcon(for: first, fallback: "terminal", style: style)
                    return [
                        makeItem(
                            title: "在 \(first.name) 中打开",
                            image: icon,
                            payload: ActionPayload(kind: .openTerminal, targetDirectory: ctx.targetDir, selectedPaths: ctx.selectedPaths, itemID: first.id)
                        )
                    ]
                }
            }
            let parent = NSMenuItem(title: "在终端中打开", action: nil, keyEquivalent: "")
            parent.image = nativeSymbol("terminal", accent: Palette.green, style: style)
            let sub = NSMenu(title: "在终端中打开")
            for t in terms {
                sub.addItem(
                    makeItem(
                        title: t.name,
                        image: loadAppIcon(for: t, fallback: "terminal", style: style),
                        payload: ActionPayload(kind: .openTerminal, targetDirectory: ctx.targetDir, selectedPaths: ctx.selectedPaths, itemID: t.id)
                    )
                )
            }
            parent.submenu = sub
            return [parent]

        case .openWithApp:
            let editors = config.editors.filter { $0.enabled }
            guard !editors.isEmpty else { return [] }

            var result: [NSMenuItem] = []
            let pinned = editors.filter { $0.pinnedDirect }
            if placement == .primary && !pinned.isEmpty {
                for app in pinned {
                    result.append(
                        makeItem(
                            title: "用 \(app.name) 打开",
                            image: loadAppIcon(for: app, fallback: "arrow.up.forward.app", style: style),
                            payload: ActionPayload(kind: .openWithApp, targetDirectory: ctx.targetDir, selectedPaths: ctx.selectedPaths, itemID: app.id)
                        )
                    )
                }
                let remaining = editors.filter { !$0.pinnedDirect }
                if !remaining.isEmpty {
                    let parent = NSMenuItem(title: "用其他编辑器打开", action: nil, keyEquivalent: "")
                    parent.image = nativeSymbol("arrow.up.forward.app", accent: Palette.indigo, style: style)
                    let sub = NSMenu(title: "用其他编辑器打开")
                    for app in remaining {
                        sub.addItem(
                            makeItem(
                                title: app.name,
                                image: loadAppIcon(for: app, fallback: "arrow.up.forward.app", style: style),
                                payload: ActionPayload(kind: .openWithApp, targetDirectory: ctx.targetDir, selectedPaths: ctx.selectedPaths, itemID: app.id)
                            )
                        )
                    }
                    parent.submenu = sub
                    result.append(parent)
                }
                return result
            }

            // Clean submenu (default: only on file/folder or blank space without clutter)
            if ctx.isBlankSpace && pinned.isEmpty {
                // On blank space, opening current folder in an editor is nice inside submenu
            }
            let parent = NSMenuItem(title: "用编辑器打开", action: nil, keyEquivalent: "")
            parent.image = nativeSymbol("chevron.left.forwardslash.chevron.right", accent: Palette.indigo, style: style)
            let sub = NSMenu(title: "用编辑器打开")
            for app in editors {
                sub.addItem(
                    makeItem(
                        title: app.name,
                        image: loadAppIcon(for: app, fallback: "arrow.up.forward.app", style: style),
                        payload: ActionPayload(kind: .openWithApp, targetDirectory: ctx.targetDir, selectedPaths: ctx.selectedPaths, itemID: app.id)
                    )
                )
            }
            parent.submenu = sub
            return [parent]

        case .copyPath:
            let title: String
            if ctx.isBlankSpace {
                title = "拷贝当前路径"
            } else if ctx.selectedPaths.count > 1 {
                title = "拷贝 \(ctx.selectedPaths.count) 项路径"
            } else {
                title = "拷贝路径"
            }
            return [
                makeItem(
                    title: title,
                    image: nativeSymbol("doc.on.doc", accent: Palette.blue, style: style),
                    payload: ActionPayload(kind: .copyPosixPath, targetDirectory: ctx.targetDir, selectedPaths: ctx.selectedPaths)
                )
            ]

        case .pasteClipboard:
            // Smart context: only show on blank space AND only when clipboard actually has image or text!
            guard ctx.isBlankSpace else { return [] }
            switch ctx.clipboard {
            case .image:
                return [
                    makeItem(
                        title: "将剪贴板图片存为 PNG",
                        image: nativeSymbol("photo", accent: Palette.purple, style: style),
                        payload: ActionPayload(kind: .pasteClipboardToFile, targetDirectory: ctx.targetDir, selectedPaths: ctx.selectedPaths)
                    )
                ]
            case .text:
                return [
                    makeItem(
                        title: "将剪贴板文本存为文件",
                        image: nativeSymbol("doc.text", accent: Palette.purple, style: style),
                        payload: ActionPayload(kind: .pasteClipboardToFile, targetDirectory: ctx.targetDir, selectedPaths: ctx.selectedPaths)
                    )
                ]
            case .none:
                return []
            }

        case .cutMove:
            guard ctx.hasSelection else { return [] }
            let title = ctx.selectedPaths.count > 1 ? "剪切 \(ctx.selectedPaths.count) 个项目" : "剪切项目"
            return [
                makeItem(
                    title: title,
                    image: nativeSymbol("scissors", accent: Palette.orange, style: style),
                    payload: ActionPayload(kind: .cutItems, targetDirectory: ctx.targetDir, selectedPaths: ctx.selectedPaths)
                )
            ]

        case .cleanZip:
            guard ctx.hasSelection else { return [] }
            return [
                makeItem(
                    title: "归档为纯净 ZIP",
                    image: nativeSymbol("doc.zipper", accent: Palette.amber, style: style),
                    payload: ActionPayload(kind: .cleanZip, targetDirectory: ctx.targetDir, selectedPaths: ctx.selectedPaths)
                )
            ]

        case .fileHash:
            guard ctx.isSingleFile else { return [] }
            var items = [
                makeItem(
                    title: "拷贝 SHA-256 校验值",
                    image: nativeSymbol("number", accent: Palette.teal, style: style),
                    payload: ActionPayload(kind: .computeSHA256, targetDirectory: ctx.targetDir, selectedPaths: ctx.selectedPaths)
                )
            ]
            if config.details.includeMD5InMore {
                items.append(
                    makeItem(
                        title: "拷贝 MD5 校验值",
                        image: nativeSymbol("number.square", accent: Palette.teal, style: style),
                        payload: ActionPayload(kind: .computeMD5, targetDirectory: ctx.targetDir, selectedPaths: ctx.selectedPaths)
                    )
                )
            }
            return items

        case .toggleHidden:
            guard ctx.isBlankSpace else { return [] }
            let shown = config.hiddenFilesVisible
            return [
                makeItem(
                    title: shown ? "隐藏系统文件" : "显示隐藏文件",
                    image: nativeSymbol(shown ? "eye.slash" : "eye", accent: Palette.slate, style: style),
                    payload: ActionPayload(kind: .toggleHiddenFiles, targetDirectory: ctx.targetDir, selectedPaths: ctx.selectedPaths)
                )
            ]

        case .permanentDelete:
            guard ctx.hasSelection else { return [] }
            return [
                makeItem(
                    title: "直接删除…",
                    image: nativeSymbol("trash", accent: Palette.red, style: style, isDestructive: true),
                    payload: ActionPayload(kind: .permanentDelete, targetDirectory: ctx.targetDir, selectedPaths: ctx.selectedPaths)
                )
            ]

        case .customScripts:
            var items: [NSMenuItem] = []
            for s in config.customScripts where s.enabled {
                switch s.scope {
                case .all: break
                case .filesOnly: if !ctx.isAllFiles { continue }
                case .foldersOnly: if !(ctx.isBlankSpace || ctx.isAllFolders) { continue }
                }
                items.append(
                    makeItem(
                        title: s.name,
                        image: nativeSymbol(s.systemImage, accent: Palette.slate, style: style),
                        payload: ActionPayload(kind: .runCustomScript, targetDirectory: ctx.targetDir, selectedPaths: ctx.selectedPaths, itemID: s.id)
                    )
                )
            }
            return items
        }
    }

    private func buildNewFileSubItems(config: SuperMenuConfig, ctx: MenuContext, style: MenuIconStyle) -> [NSMenuItem] {
        let docs = config.templates.filter { $0.enabled && $0.category == .document }
        let code = config.templates.filter { $0.enabled && $0.category == .code }
        var items: [NSMenuItem] = []

        for tpl in docs {
            items.append(
                makeItem(
                    title: tpl.name,
                    image: loadFileTypeIcon(ext: tpl.fileExtension, fallbackSymbol: tpl.systemImage, style: style),
                    payload: ActionPayload(kind: .newBuiltInFile, targetDirectory: ctx.targetDir, selectedPaths: ctx.selectedPaths, itemID: tpl.id)
                )
            )
        }

        if !docs.isEmpty && !code.isEmpty {
            items.append(.separator())
        }

        for tpl in code {
            items.append(
                makeItem(
                    title: tpl.name,
                    image: loadFileTypeIcon(ext: tpl.fileExtension, fallbackSymbol: tpl.systemImage, style: style),
                    payload: ActionPayload(kind: .newBuiltInFile, targetDirectory: ctx.targetDir, selectedPaths: ctx.selectedPaths, itemID: tpl.id)
                )
            )
        }

        if !config.customTemplateFiles.isEmpty {
            if !items.isEmpty { items.append(.separator()) }
            for filename in config.customTemplateFiles {
                let ext = (filename as NSString).pathExtension
                items.append(
                    makeItem(
                        title: filename,
                        image: loadFileTypeIcon(ext: ext, fallbackSymbol: "doc", style: style),
                        payload: ActionPayload(kind: .newCustomTemplateFile, targetDirectory: ctx.targetDir, selectedPaths: ctx.selectedPaths, itemID: filename)
                    )
                )
            }
        }
        return items
    }

    // MARK: - Authentic Apple Native Menu Icon Renderer

    private struct Tone {
        let dark: NSColor
        let light: NSColor
    }

    private enum Palette {
        static let blue   = Tone(dark: NSColor(calibratedRed: 0.36, green: 0.68, blue: 1.00, alpha: 1.0), light: NSColor(calibratedRed: 0.08, green: 0.42, blue: 0.88, alpha: 1.0))
        static let indigo = Tone(dark: NSColor(calibratedRed: 0.56, green: 0.60, blue: 1.00, alpha: 1.0), light: NSColor(calibratedRed: 0.28, green: 0.32, blue: 0.82, alpha: 1.0))
        static let teal   = Tone(dark: NSColor(calibratedRed: 0.36, green: 0.82, blue: 0.84, alpha: 1.0), light: NSColor(calibratedRed: 0.08, green: 0.52, blue: 0.56, alpha: 1.0))
        static let green  = Tone(dark: NSColor(calibratedRed: 0.38, green: 0.84, blue: 0.56, alpha: 1.0), light: NSColor(calibratedRed: 0.12, green: 0.56, blue: 0.30, alpha: 1.0))
        static let purple = Tone(dark: NSColor(calibratedRed: 0.76, green: 0.58, blue: 1.00, alpha: 1.0), light: NSColor(calibratedRed: 0.48, green: 0.30, blue: 0.80, alpha: 1.0))
        static let orange = Tone(dark: NSColor(calibratedRed: 1.00, green: 0.68, blue: 0.34, alpha: 1.0), light: NSColor(calibratedRed: 0.82, green: 0.42, blue: 0.08, alpha: 1.0))
        static let amber  = Tone(dark: NSColor(calibratedRed: 0.98, green: 0.78, blue: 0.34, alpha: 1.0), light: NSColor(calibratedRed: 0.74, green: 0.50, blue: 0.08, alpha: 1.0))
        static let slate  = Tone(dark: NSColor(calibratedWhite: 0.92, alpha: 0.92), light: NSColor(calibratedWhite: 0.20, alpha: 0.88))
        static let red    = Tone(dark: NSColor(calibratedRed: 1.00, green: 0.40, blue: 0.38, alpha: 1.0), light: NSColor(calibratedRed: 0.84, green: 0.18, blue: 0.18, alpha: 1.0))
    }

    private func isDarkMode() -> Bool {
        if let s = UserDefaults.standard.string(forKey: "AppleInterfaceStyle") {
            return s.caseInsensitiveCompare("dark") == .orderedSame
        }
        return false
    }

    private func loadRetinaPNG(at url: URL, pointSize: CGFloat = 16) -> NSImage? {
        guard let data = try? Data(contentsOf: url),
              let rep = NSBitmapImageRep(data: data) else {
            return nil
        }
        // Explicitly declare @2x point size on the bitmap rep so Finder XPC never downscales to 1x
        rep.size = NSSize(width: pointSize, height: pointSize)
        let img = NSImage(size: NSSize(width: pointSize, height: pointSize))
        img.addRepresentation(rep)
        img.isTemplate = false
        return img
    }

    private func loadAppIcon(for app: AppEntry, fallback: String, style: MenuIconStyle) -> NSImage? {
        let cached = ConfigStore.shared.localAppIconsDir.appendingPathComponent("\(app.id).png")
        if let img = loadRetinaPNG(at: cached) {
            return img
        }
        return nativeSymbol(fallback, accent: Palette.slate, style: style)
    }

    private func loadFileTypeIcon(ext: String, fallbackSymbol: String, style: MenuIconStyle) -> NSImage? {
        let lower = ext.lowercased()
        if !lower.isEmpty {
            let cached = ConfigStore.shared.localTemplateIconsDir.appendingPathComponent("ext_\(lower).png")
            if let img = loadRetinaPNG(at: cached) {
                return img
            }
            if let utType = UTType(filenameExtension: lower) {
                let icon = NSWorkspace.shared.icon(for: utType)
                var rect = NSRect(x: 0, y: 0, width: 16, height: 16)
                if let cg = icon.cgImage(forProposedRect: &rect, context: nil, hints: [.ctm: AffineTransform(scale: 2.0)]) {
                    let rep = NSBitmapImageRep(cgImage: cg)
                    rep.size = NSSize(width: 16, height: 16)
                    let out = NSImage(size: NSSize(width: 16, height: 16))
                    out.addRepresentation(rep)
                    out.isTemplate = false
                    return out
                }
            }
        }
        return nativeSymbol(fallbackSymbol, accent: Palette.blue, style: style)
    }

    /// Renders a pixel-locked 32×32 (@2x 16×16pt) monochrome/accent SF Symbol with zero fractional-scale blur.
    private func nativeSymbol(_ name: String, accent: Tone, style: MenuIconStyle, isDestructive: Bool = false) -> NSImage? {
        let dark = isDarkMode()
        let tint: NSColor
        if isDestructive {
            tint = dark ? Palette.red.dark : Palette.red.light
        } else {
            switch style {
            case .nativeMonochrome:
                tint = dark
                    ? NSColor(calibratedWhite: 1.0, alpha: 1.0)
                    : NSColor(calibratedWhite: 0.0, alpha: 0.90)
            case .subtleAccent:
                tint = dark ? accent.dark : accent.light
            }
        }

        guard let base = NSImage(systemSymbolName: name, accessibilityDescription: nil) else {
            return nil
        }

        // Pass [tint, tint, tint] so multi-layer SF Symbols (terminal, ellipsis.circle, doc.on.doc) never dim secondary strokes
        let cfg = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .regular, scale: .medium)
            .applying(NSImage.SymbolConfiguration(paletteColors: [tint, tint, tint]))
        let configured = base.withSymbolConfiguration(cfg) ?? base

        var proposed = NSRect(origin: .zero, size: configured.size)
        guard let cgSym = configured.cgImage(
            forProposedRect: &proposed,
            context: nil,
            hints: [.ctm: AffineTransform(scale: 2.0)]
        ) else {
            return configured
        }

        let pt: CGFloat = 16
        let px = 32
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: px,
            height: px,
            bitsPerComponent: 8,
            bytesPerRow: px * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return configured
        }

        ctx.interpolationQuality = .high
        let symW = CGFloat(cgSym.width)
        let symH = CGFloat(cgSym.height)
        let maxDim = max(symW, symH, 1)
        let scale: CGFloat = maxDim > 30.0 ? (30.0 / maxDim) : 1.0
        let drawW = (symW * scale).rounded()
        let drawH = (symH * scale).rounded()
        let x = ((CGFloat(px) - drawW) / 2.0).rounded()
        let y = ((CGFloat(px) - drawH) / 2.0).rounded()
        let drawRect = CGRect(x: x, y: y, width: drawW, height: drawH)
        ctx.clip(to: drawRect, mask: cgSym)
        ctx.setFillColor(tint.cgColor)
        ctx.fill(drawRect)

        guard let outCG = ctx.makeImage() else { return configured }
        let rep = NSBitmapImageRep(cgImage: outCG)
        rep.size = NSSize(width: pt, height: pt)

        let out = NSImage(size: NSSize(width: pt, height: pt))
        out.addRepresentation(rep)
        out.isTemplate = false
        return out
    }

    // MARK: - Action Factory (XPC-Safe via NSMenuItem.tag)

    private func makeItem(title: String, image: NSImage?, payload: ActionPayload) -> NSMenuItem {
        lock.lock()
        let tag = nextActionTag
        nextActionTag += 1
        actionTable[tag] = payload
        lock.unlock()

        let item = NSMenuItem(title: title, action: #selector(onMenuItemClick(_:)), keyEquivalent: "")
        item.target = self
        item.image = image
        item.tag = tag
        return item
    }

    @objc private func onMenuItemClick(_ sender: NSMenuItem) {
        lock.lock()
        let payload = actionTable[sender.tag]
        lock.unlock()

        guard let payload else {
            logger.error("No payload found for menu item tag \(sender.tag, privacy: .public) title=\(sender.title, privacy: .public)")
            return
        }
        guard let url = payload.encodeToURL() else {
            logger.error("Failed to encode ActionPayload to URL")
            return
        }
        logger.notice("Dispatching action \(payload.kind.rawValue, privacy: .public) dir=\(payload.targetDirectory, privacy: .public)")
        NSWorkspace.shared.open(url)
    }
}
