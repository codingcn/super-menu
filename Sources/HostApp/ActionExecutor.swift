import AppKit
import CryptoKit
import Foundation

// MARK: - Translucent Native Floating HUD

final class HUDPresenter {
    static let shared = HUDPresenter()

    private var panel: NSPanel?
    private var hideWorkItem: DispatchWorkItem?

    func show(symbol: String, title: String, subtitle: String? = nil, duration: TimeInterval = 2.0) {
        DispatchQueue.main.async {
            self.hideWorkItem?.cancel()

            let p: NSPanel
            if let existing = self.panel {
                p = existing
            } else {
                p = NSPanel(
                    contentRect: NSRect(x: 0, y: 0, width: 320, height: 64),
                    styleMask: [.borderless, .nonactivatingPanel],
                    backing: .buffered,
                    defer: false
                )
                p.isFloatingPanel = true
                p.level = .statusBar
                p.backgroundColor = .clear
                p.isOpaque = false
                p.hasShadow = true
                p.ignoresMouseEvents = true
                p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
                self.panel = p
            }

            let container = NSVisualEffectView()
            container.material = .hudWindow
            container.blendingMode = .behindWindow
            container.state = .active
            container.wantsLayer = true
            container.layer?.cornerRadius = 12
            container.layer?.masksToBounds = true
            container.layer?.borderWidth = 0.5
            container.layer?.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor

            let iconView = NSImageView()
            if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) {
                let cfg = NSImage.SymbolConfiguration(pointSize: 16, weight: .medium)
                iconView.image = img.withSymbolConfiguration(cfg)
            }
            iconView.contentTintColor = .labelColor
            iconView.translatesAutoresizingMaskIntoConstraints = false

            let titleLabel = NSTextField(labelWithString: title)
            titleLabel.font = .systemFont(ofSize: 12.5, weight: .medium)
            titleLabel.textColor = .labelColor
            titleLabel.lineBreakMode = .byTruncatingTail
            titleLabel.maximumNumberOfLines = 1

            let textStack = NSStackView(views: [titleLabel])
            textStack.orientation = .vertical
            textStack.alignment = .leading
            textStack.spacing = 1.5
            textStack.translatesAutoresizingMaskIntoConstraints = false

            if let sub = subtitle, !sub.isEmpty {
                let subLabel = NSTextField(labelWithString: sub)
                subLabel.font = .systemFont(ofSize: 11, weight: .regular)
                subLabel.textColor = .secondaryLabelColor
                subLabel.lineBreakMode = .byTruncatingMiddle
                subLabel.maximumNumberOfLines = 1
                textStack.addArrangedSubview(subLabel)
            }

            let hStack = NSStackView(views: [iconView, textStack])
            hStack.orientation = .horizontal
            hStack.alignment = .centerY
            hStack.spacing = 10
            hStack.edgeInsets = NSEdgeInsets(top: 10, left: 14, bottom: 10, right: 16)
            hStack.translatesAutoresizingMaskIntoConstraints = false

            container.addSubview(hStack)
            NSLayoutConstraint.activate([
                hStack.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                hStack.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                hStack.topAnchor.constraint(equalTo: container.topAnchor),
                hStack.bottomAnchor.constraint(equalTo: container.bottomAnchor),
                iconView.widthAnchor.constraint(equalToConstant: 20),
                iconView.heightAnchor.constraint(equalToConstant: 20),
                container.widthAnchor.constraint(greaterThanOrEqualToConstant: 170),
                container.widthAnchor.constraint(lessThanOrEqualToConstant: 360),
            ])

            container.layoutSubtreeIfNeeded()
            let fitSize = container.fittingSize
            p.contentView = container
            p.setContentSize(fitSize)

            // Position near bottom-center of screen where mouse currently is
            let mouseLoc = NSEvent.mouseLocation
            let screen = NSScreen.screens.first(where: { NSMouseInRect(mouseLoc, $0.frame, false) }) ?? NSScreen.main
            if let vf = screen?.visibleFrame {
                let x = vf.midX - fitSize.width / 2
                let y = vf.minY + 72
                p.setFrameOrigin(NSPoint(x: x, y: y))
            }

            p.alphaValue = 0
            p.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.16
                p.animator().alphaValue = 1
            }

            let work = DispatchWorkItem { [weak p] in
                guard let p else { return }
                NSAnimationContext.runAnimationGroup({ ctx in
                    ctx.duration = 0.25
                    p.animator().alphaValue = 0
                }, completionHandler: {
                    p.orderOut(nil)
                })
            }
            self.hideWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
        }
    }
}

// MARK: - ActionExecutor

final class ActionExecutor {
    static let shared = ActionExecutor()

    private let fm = FileManager.default
    var onOpenSettingsRequested: (() -> Void)?
    var onConfigUpdated: ((SuperMenuConfig) -> Void)?

    func execute(_ payload: ActionPayload) {
        let config = ConfigStore.shared.loadConfig(isExtension: false)

        switch payload.kind {
        case .openSettings:
            DispatchQueue.main.async { self.onOpenSettingsRequested?() }

        case .newBuiltInFile:
            handleNewBuiltInFile(payload: payload, config: config)

        case .newCustomTemplateFile:
            handleNewCustomTemplateFile(payload: payload, config: config)

        case .openTerminal:
            handleOpenTerminal(payload: payload, config: config)

        case .openWithApp:
            handleOpenWithApp(payload: payload, config: config)

        case .copyPosixPath:
            handleCopyPaths(payload: payload, mode: .posix, config: config)

        case .copyEscapedPath:
            handleCopyPaths(payload: payload, mode: .escaped, config: config)

        case .copyFileName:
            handleCopyPaths(payload: payload, mode: .fileName, config: config)

        case .copyFileURL:
            handleCopyPaths(payload: payload, mode: .fileURL, config: config)

        case .pasteClipboardToFile:
            handlePasteClipboardToFile(payload: payload, config: config)

        case .cutItems:
            handleCutItems(payload: payload, config: config)

        case .pasteMovedItems:
            handlePasteMovedItems(payload: payload, config: config)

        case .cleanZip:
            handleCleanZip(payload: payload, config: config)

        case .permanentDelete:
            handlePermanentDelete(payload: payload, config: config)

        case .toggleHiddenFiles:
            handleToggleHiddenFiles(config: config)

        case .computeSHA256:
            handleComputeHash(payload: payload, useSHA256: true, config: config)

        case .computeMD5:
            handleComputeHash(payload: payload, useSHA256: false, config: config)

        case .runCustomScript:
            handleRunCustomScript(payload: payload, config: config)
        }
    }

    // MARK: - Helpers

    private func feedback(_ config: SuperMenuConfig, symbol: String, title: String, subtitle: String? = nil, duration: TimeInterval = 2.0) {
        guard config.general.showHUDFeedback else { return }
        HUDPresenter.shared.show(symbol: symbol, title: title, subtitle: subtitle, duration: duration)
    }

    private func resolvedDirectory(for payload: ActionPayload) -> URL {
        // If exactly one folder is selected, use it for "Open Terminal" / "New File" inside?
        // In Finder, right-clicking blank space gives targetDirectory with empty selectedPaths;
        // right-clicking a folder gives selectedPaths=[folder]; right-clicking a file gives selectedPaths=[file].
        if payload.selectedPaths.count == 1, let first = payload.selectedPaths.first {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: first, isDirectory: &isDir) {
                if isDir.boolValue {
                    return URL(fileURLWithPath: first)
                } else {
                    return URL(fileURLWithPath: first).deletingLastPathComponent()
                }
            }
        }
        return URL(fileURLWithPath: payload.targetDirectory)
    }

    private func uniqueURL(in directory: URL, baseName: String, ext: String) -> URL {
        let suffix = ext.isEmpty ? "" : ".\(ext)"
        var candidate = directory.appendingPathComponent("\(baseName)\(suffix)")
        var index = 2
        while fm.fileExists(atPath: candidate.path) {
            candidate = directory.appendingPathComponent("\(baseName) \(index)\(suffix)")
            index += 1
        }
        return candidate
    }

    private func shellQuote(_ raw: String) -> String {
        if raw.isEmpty { return "''" }
        let safeSet = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "/._-:@+="))
        if raw.unicodeScalars.allSatisfy({ safeSet.contains($0) }) {
            return raw
        }
        return "'" + raw.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private func shellEscapeSpaces(_ raw: String) -> String {
        let specials = CharacterSet(charactersIn: " \\\"'()[]{}*?;&|<>~$`!#")
        var out = ""
        for scalar in raw.unicodeScalars {
            if specials.contains(scalar) {
                out.append("\\")
            }
            out.append(Character(scalar))
        }
        return out
    }

    // MARK: - Permission Error Recovery

    private func isPermissionError(_ error: Error) -> Bool {
        let nsErr = error as NSError
        if nsErr.domain == NSCocoaErrorDomain && (nsErr.code == NSFileWriteNoPermissionError || nsErr.code == NSFileReadNoPermissionError) {
            return true
        }
        if nsErr.domain == NSPOSIXErrorDomain && (nsErr.code == Int(EPERM) || nsErr.code == Int(EACCES)) {
            return true
        }
        if let underlying = nsErr.userInfo[NSUnderlyingErrorKey] as? Error {
            return isPermissionError(underlying)
        }
        return false
    }

    private func handleFileOperationError(_ error: Error, actionName: String, directory: URL, config: SuperMenuConfig) {
        if isPermissionError(error) {
            DispatchQueue.main.async {
                NSApp.activate(ignoringOtherApps: true)
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = "需要目录访问权限才能「\(actionName)」"
                alert.informativeText = "macOS 阻止了在「\(directory.lastPathComponent)」中写入文件。\n\n请前往「系统设置 → 隐私与安全性 → 完全磁盘访问权限」（或「文件和文件夹」），勾选允许 SuperMenu，即可在任意目录顺畅使用。"
                alert.addButton(withTitle: "打开系统设置")
                alert.addButton(withTitle: "打开 SuperMenu 权限引导")
                alert.addButton(withTitle: "稍后")

                let resp = alert.runModal()
                if resp == .alertFirstButtonReturn {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
                        NSWorkspace.shared.open(url)
                    }
                } else if resp == .alertSecondButtonReturn {
                    self.onOpenSettingsRequested?()
                }
            }
        } else {
            feedback(config, symbol: "exclamationmark.triangle", title: "\(actionName)失败", subtitle: error.localizedDescription)
        }
    }

    // MARK: - 1. New File

    private func handleNewBuiltInFile(payload: ActionPayload, config: SuperMenuConfig) {
        guard let tid = payload.itemID,
              let template = config.templates.first(where: { $0.id == tid }) else { return }

        let dir = URL(fileURLWithPath: payload.targetDirectory)
        let destURL = uniqueURL(in: dir, baseName: template.defaultBaseName, ext: template.fileExtension)

        do {
            if let bundled = template.bundledTemplateName,
               let tplURL = Bundle.main.resourceURL?.appendingPathComponent("Templates/\(bundled)"),
               fm.fileExists(atPath: tplURL.path) {
                try fm.copyItem(at: tplURL, to: destURL)
            } else {
                try template.content.write(to: destURL, atomically: true, encoding: .utf8)
                if template.makeExecutable {
                    try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: destURL.path)
                }
            }

            DispatchQueue.main.async {
                NSWorkspace.shared.activateFileViewerSelecting([destURL])
                if config.general.openNewFileAfterCreation {
                    NSWorkspace.shared.open(destURL)
                }
            }
            feedback(config, symbol: template.systemImage, title: "已新建文件", subtitle: destURL.lastPathComponent)
        } catch {
            handleFileOperationError(error, actionName: "新建文件", directory: dir, config: config)
        }
    }

    private func handleNewCustomTemplateFile(payload: ActionPayload, config: SuperMenuConfig) {
        guard let filename = payload.itemID else { return }
        let srcURL = ConfigStore.shared.customTemplatesDir.appendingPathComponent(filename)
        guard fm.fileExists(atPath: srcURL.path) else {
            feedback(config, symbol: "exclamationmark.triangle", title: "自定义模板不存在", subtitle: filename)
            return
        }

        let dir = URL(fileURLWithPath: payload.targetDirectory)
        let base = srcURL.deletingPathExtension().lastPathComponent
        let ext = srcURL.pathExtension
        let destURL = uniqueURL(in: dir, baseName: base, ext: ext)

        do {
            try fm.copyItem(at: srcURL, to: destURL)
            DispatchQueue.main.async {
                NSWorkspace.shared.activateFileViewerSelecting([destURL])
                if config.general.openNewFileAfterCreation {
                    NSWorkspace.shared.open(destURL)
                }
            }
            feedback(config, symbol: "doc.badge.plus", title: "已从模板新建", subtitle: destURL.lastPathComponent)
        } catch {
            handleFileOperationError(error, actionName: "从模板新建文件", directory: dir, config: config)
        }
    }

    // MARK: - 2. Open Terminal & Open With App

    private func handleOpenTerminal(payload: ActionPayload, config: SuperMenuConfig) {
        let dir = resolvedDirectory(for: payload)
        let app: AppEntry?
        if let appID = payload.itemID {
            app = config.terminals.first(where: { $0.id == appID })
        } else {
            app = config.terminals.first(where: { $0.enabled })
        }

        guard let targetApp = app else {
            feedback(config, symbol: "exclamationmark.triangle", title: "未配置可用终端", subtitle: "请在 SuperMenu 设置中添加终端应用")
            return
        }

        let appURL = URL(fileURLWithPath: targetApp.appPath)
        NSWorkspace.shared.open([dir], withApplicationAt: appURL, configuration: NSWorkspace.OpenConfiguration()) { _, err in
            if let err {
                self.feedback(config, symbol: "exclamationmark.triangle", title: "打开终端失败", subtitle: err.localizedDescription)
            }
        }
    }

    private func handleOpenWithApp(payload: ActionPayload, config: SuperMenuConfig) {
        guard let appID = payload.itemID,
              let targetApp = config.editors.first(where: { $0.id == appID }) else { return }

        let targets: [URL]
        if !payload.selectedPaths.isEmpty {
            targets = payload.selectedPaths.map { URL(fileURLWithPath: $0) }
        } else {
            targets = [URL(fileURLWithPath: payload.targetDirectory)]
        }

        let appURL = URL(fileURLWithPath: targetApp.appPath)
        NSWorkspace.shared.open(targets, withApplicationAt: appURL, configuration: NSWorkspace.OpenConfiguration()) { _, err in
            if let err {
                self.feedback(config, symbol: "exclamationmark.triangle", title: "打开 \(targetApp.name) 失败", subtitle: err.localizedDescription)
            }
        }
    }

    // MARK: - 3. Copy Path & Clipboard to File

    private enum PathCopyMode {
        case posix, escaped, fileName, fileURL
    }

    private func handleCopyPaths(payload: ActionPayload, mode: PathCopyMode, config: SuperMenuConfig) {
        let paths = payload.selectedPaths.isEmpty ? [payload.targetDirectory] : payload.selectedPaths
        let formatted: [String] = paths.map { p in
            switch mode {
            case .posix:
                return p
            case .escaped:
                return shellEscapeSpaces(p)
            case .fileName:
                return (p as NSString).lastPathComponent
            case .fileURL:
                return URL(fileURLWithPath: p).absoluteString
            }
        }
        let result = formatted.joined(separator: "\n")

        DispatchQueue.main.async {
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(result, forType: .string)
        }

        let title: String
        switch mode {
        case .posix: title = paths.count > 1 ? "已拷贝 \(paths.count) 项路径" : "已拷贝路径"
        case .escaped: title = "已拷贝 Shell 转义路径"
        case .fileName: title = paths.count > 1 ? "已拷贝 \(paths.count) 个名称" : "已拷贝名称"
        case .fileURL: title = "已拷贝 file:// 链接"
        }
        feedback(config, symbol: "doc.on.doc", title: title, subtitle: formatted.first, duration: 1.6)
    }

    private func handlePasteClipboardToFile(payload: ActionPayload, config: SuperMenuConfig) {
        let dir = URL(fileURLWithPath: payload.targetDirectory)
        let df = DateFormatter()
        df.dateFormat = "yyyyMMdd_HHmmss"
        let stamp = df.string(from: Date())

        DispatchQueue.main.async {
            let pb = NSPasteboard.general

            // 1. Check image data first (PNG / TIFF / NSImage)
            if let pngData = pb.data(forType: .png) {
                let dest = self.uniqueURL(in: dir, baseName: "剪贴板图片_\(stamp)", ext: "png")
                do {
                    try pngData.write(to: dest)
                    NSWorkspace.shared.activateFileViewerSelecting([dest])
                    self.feedback(config, symbol: "photo", title: "已保存剪贴板图片", subtitle: dest.lastPathComponent)
                } catch {
                    self.handleFileOperationError(error, actionName: "保存剪贴板图片", directory: dir, config: config)
                }
                return
            }

            if let tiffData = pb.data(forType: .tiff),
               let rep = NSBitmapImageRep(data: tiffData),
               let pngData = rep.representation(using: .png, properties: [:]) {
                let dest = self.uniqueURL(in: dir, baseName: "剪贴板图片_\(stamp)", ext: "png")
                do {
                    try pngData.write(to: dest)
                    NSWorkspace.shared.activateFileViewerSelecting([dest])
                    self.feedback(config, symbol: "photo", title: "已保存剪贴板图片", subtitle: dest.lastPathComponent)
                } catch {
                    self.handleFileOperationError(error, actionName: "保存剪贴板图片", directory: dir, config: config)
                }
                return
            }

            // 2. Plain text / Markdown
            if let text = pb.string(forType: .string), !text.isEmpty {
                let looksLikeMarkdown = text.hasPrefix("# ") || text.contains("\n```") || text.contains("\n## ")
                let ext = looksLikeMarkdown ? "md" : "txt"
                let dest = self.uniqueURL(in: dir, baseName: "剪贴板文本_\(stamp)", ext: ext)
                do {
                    try text.write(to: dest, atomically: true, encoding: .utf8)
                    NSWorkspace.shared.activateFileViewerSelecting([dest])
                    self.feedback(config, symbol: "doc.text", title: "已保存剪贴板文本", subtitle: dest.lastPathComponent)
                } catch {
                    self.handleFileOperationError(error, actionName: "保存剪贴板文本", directory: dir, config: config)
                }
                return
            }

            self.feedback(config, symbol: "clipboard", title: "剪贴板为空或不支持的格式", subtitle: "支持截图图片与纯文本内容")
        }
    }

    // MARK: - 4. File Utilities (Cut/Move, Clean ZIP, Delete, Hidden Files, Hash)

    private func handleCutItems(payload: ActionPayload, config: SuperMenuConfig) {
        guard !payload.selectedPaths.isEmpty else { return }
        var updated = config
        updated.cutBoard = CutBoardState(paths: payload.selectedPaths, timestamp: Date())
        ConfigStore.shared.saveConfig(updated)
        DispatchQueue.main.async { self.onConfigUpdated?(updated) }

        let count = payload.selectedPaths.count
        let preview = count == 1 ? (payload.selectedPaths[0] as NSString).lastPathComponent : "共 \(count) 个项目，请到目标目录右键「粘贴移动」"
        feedback(config, symbol: "scissors", title: "已剪切 \(count) 项", subtitle: preview)
    }

    private func handlePasteMovedItems(payload: ActionPayload, config: SuperMenuConfig) {
        let items = config.cutBoard.paths
        guard !items.isEmpty else {
            feedback(config, symbol: "scissors", title: "没有待移动的剪切项目")
            return
        }

        let targetDir = resolvedDirectory(for: payload)
        var movedURLs: [URL] = []
        var failedCount = 0

        for srcPath in items {
            let srcURL = URL(fileURLWithPath: srcPath)
            guard fm.fileExists(atPath: srcPath) else {
                failedCount += 1
                continue
            }
            // Prevent moving a folder into itself
            if targetDir.path == srcURL.path || targetDir.path.hasPrefix(srcURL.path + "/") {
                failedCount += 1
                continue
            }
            if srcURL.deletingLastPathComponent().path == targetDir.path {
                continue
            }

            let base = srcURL.deletingPathExtension().lastPathComponent
            let ext = srcURL.pathExtension
            let destURL = uniqueURL(in: targetDir, baseName: base, ext: ext)
            do {
                try fm.moveItem(at: srcURL, to: destURL)
                movedURLs.append(destURL)
            } catch {
                failedCount += 1
            }
        }

        var updated = config
        updated.cutBoard = CutBoardState(paths: [], timestamp: Date())
        ConfigStore.shared.saveConfig(updated)
        DispatchQueue.main.async {
            self.onConfigUpdated?(updated)
            if !movedURLs.isEmpty {
                NSWorkspace.shared.activateFileViewerSelecting(movedURLs)
            }
        }

        if failedCount == 0 {
            feedback(config, symbol: "folder.badge.plus", title: "已移动 \(movedURLs.count) 项", subtitle: targetDir.lastPathComponent)
        } else {
            feedback(config, symbol: "exclamationmark.triangle", title: "已移动 \(movedURLs.count) 项，\(failedCount) 项跳过")
        }
    }

    private func handleCleanZip(payload: ActionPayload, config: SuperMenuConfig) {
        let targets = payload.selectedPaths.isEmpty ? [payload.targetDirectory] : payload.selectedPaths
        guard let first = targets.first else { return }

        let parentDir = URL(fileURLWithPath: first).deletingLastPathComponent()
        let baseName: String
        if targets.count == 1 {
            baseName = URL(fileURLWithPath: first).deletingPathExtension().lastPathComponent
        } else {
            baseName = parentDir.lastPathComponent.isEmpty ? "归档" : "\(parentDir.lastPathComponent)_归档"
        }
        let zipURL = uniqueURL(in: parentDir, baseName: baseName, ext: "zip")
        let relativeNames = targets.map { URL(fileURLWithPath: $0).lastPathComponent }

        feedback(config, symbol: "doc.zipper", title: "正在纯净压缩…", subtitle: zipURL.lastPathComponent, duration: 1.2)

        DispatchQueue.global(qos: .userInitiated).async {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
            proc.currentDirectoryURL = parentDir
            var args = ["-r", "-X", zipURL.path]
            args.append(contentsOf: relativeNames)
            args.append(contentsOf: ["-x", "*.DS_Store", "*__MACOSX*", "*/.DS_Store", "*/._*", "._*"])
            proc.arguments = args

            do {
                try proc.run()
                proc.waitUntilExit()
                if proc.terminationStatus == 0 {
                    DispatchQueue.main.async {
                        NSWorkspace.shared.activateFileViewerSelecting([zipURL])
                    }
                    self.feedback(config, symbol: "doc.zipper", title: "纯净压缩完成", subtitle: "\(zipURL.lastPathComponent)（已剔除 .DS_Store）")
                } else {
                    self.feedback(config, symbol: "exclamationmark.triangle", title: "压缩失败", subtitle: "退出码 \(proc.terminationStatus)")
                }
            } catch {
                self.feedback(config, symbol: "exclamationmark.triangle", title: "压缩失败", subtitle: error.localizedDescription)
            }
        }
    }

    private func handlePermanentDelete(payload: ActionPayload, config: SuperMenuConfig) {
        let targets = payload.selectedPaths
        guard !targets.isEmpty else { return }

        let performDelete: () -> Void = {
            var deleted = 0
            var lastError: String?
            for p in targets {
                do {
                    try self.fm.removeItem(atPath: p)
                    deleted += 1
                } catch {
                    lastError = error.localizedDescription
                }
            }
            if let err = lastError {
                self.feedback(config, symbol: "exclamationmark.triangle", title: "已删除 \(deleted) 项，部分失败", subtitle: err)
            } else {
                self.feedback(config, symbol: "trash.slash", title: "已彻底删除 \(deleted) 项", subtitle: "未进入废纸篓")
            }
        }

        if !config.general.confirmPermanentDelete {
            performDelete()
            return
        }

        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.alertStyle = .critical
            alert.messageText = targets.count == 1
                ? "确定要彻底删除「\((targets[0] as NSString).lastPathComponent)」吗？"
                : "确定要彻底删除选中的 \(targets.count) 个项目吗？"
            let previewList = targets.prefix(5).map { "• " + ($0 as NSString).lastPathComponent }.joined(separator: "\n")
            let more = targets.count > 5 ? "\n… 以及其余 \(targets.count - 5) 项" : ""
            alert.informativeText = "此操作将跳过废纸篓且无法撤销。\n\n\(previewList)\(more)"

            let cancelBtn = alert.addButton(withTitle: "取消")
            cancelBtn.keyEquivalent = "\u{1b}"
            let deleteBtn = alert.addButton(withTitle: "彻底删除")
            deleteBtn.hasDestructiveAction = true

            if alert.runModal() == .alertSecondButtonReturn {
                performDelete()
            }
        }
    }

    private func handleToggleHiddenFiles(config: SuperMenuConfig) {
        DispatchQueue.global(qos: .userInitiated).async {
            let readProc = Process()
            readProc.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
            readProc.arguments = ["read", "com.apple.finder", "AppleShowAllFiles"]
            let pipe = Pipe()
            readProc.standardOutput = pipe
            readProc.standardError = Pipe()
            try? readProc.run()
            readProc.waitUntilExit()

            let output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? "false"
            let currentlyShown = (output == "1" || output == "true" || output == "yes")
            let nextValue = currentlyShown ? "NO" : "YES"

            let writeProc = Process()
            writeProc.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
            writeProc.arguments = ["write", "com.apple.finder", "AppleShowAllFiles", "-bool", nextValue]
            try? writeProc.run()
            writeProc.waitUntilExit()

            let killProc = Process()
            killProc.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
            killProc.arguments = ["Finder"]
            try? killProc.run()
            killProc.waitUntilExit()

            var updated = config
            updated.hiddenFilesVisible = !currentlyShown
            ConfigStore.shared.saveConfig(updated)
            DispatchQueue.main.async { self.onConfigUpdated?(updated) }

            let label = currentlyShown ? "已隐藏系统文件" : "已显示隐藏文件"
            let icon = currentlyShown ? "eye.slash" : "eye"
            self.feedback(config, symbol: icon, title: label, duration: 1.6)
        }
    }

    private func handleComputeHash(payload: ActionPayload, useSHA256: Bool, config: SuperMenuConfig) {
        guard let path = payload.selectedPaths.first else { return }
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: path, isDirectory: &isDir), !isDir.boolValue else {
            feedback(config, symbol: "exclamationmark.triangle", title: "哈希校验仅支持单个文件")
            return
        }

        let algoName = useSHA256 ? "SHA-256" : "MD5"
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let handle = try FileHandle(forReadingFrom: URL(fileURLWithPath: path))
                defer { try? handle.close() }

                let digestString: String
                if useSHA256 {
                    var hasher = SHA256()
                    while autoreleasepool(invoking: {
                        let chunk = handle.readData(ofLength: 1024 * 1024)
                        if chunk.isEmpty { return false }
                        hasher.update(data: chunk)
                        return true
                    }) {}
                    digestString = hasher.finalize().map { String(format: "%02x", $0) }.joined()
                } else {
                    var hasher = Insecure.MD5()
                    while autoreleasepool(invoking: {
                        let chunk = handle.readData(ofLength: 1024 * 1024)
                        if chunk.isEmpty { return false }
                        hasher.update(data: chunk)
                        return true
                    }) {}
                    digestString = hasher.finalize().map { String(format: "%02x", $0) }.joined()
                }

                DispatchQueue.main.async {
                    let pb = NSPasteboard.general
                    pb.clearContents()
                    pb.setString(digestString, forType: .string)
                }

                self.feedback(config, symbol: "number", title: "已拷贝 \(algoName)", subtitle: digestString, duration: 2.4)
            } catch {
                self.feedback(config, symbol: "exclamationmark.triangle", title: "计算 \(algoName) 失败", subtitle: error.localizedDescription)
            }
        }
    }

    // MARK: - 5. Custom Shell Scripts

    private func handleRunCustomScript(payload: ActionPayload, config: SuperMenuConfig) {
        guard let sid = payload.itemID,
              let script = config.customScripts.first(where: { $0.id == sid }) else { return }

        let dir = resolvedDirectory(for: payload).path
        let firstPath = payload.selectedPaths.first ?? payload.targetDirectory
        let firstName = (firstPath as NSString).lastPathComponent
        let allPaths = payload.selectedPaths.isEmpty ? [payload.targetDirectory] : payload.selectedPaths
        let quotedPaths = allPaths.map { shellQuote($0) }.joined(separator: " ")

        let expandedCmd = script.command
            .replacingOccurrences(of: "{paths}", with: quotedPaths)
            .replacingOccurrences(of: "{path}", with: shellQuote(firstPath))
            .replacingOccurrences(of: "{dir}", with: shellQuote(dir))
            .replacingOccurrences(of: "{name}", with: shellQuote(firstName))

        if script.runInTerminal {
            // Write temporary executable script and open in preferred terminal
            let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
                .appendingPathComponent("supermenu_cmd_\(UUID().uuidString.prefix(8)).command")
            let body = """
            #!/bin/zsh
            cd \(shellQuote(dir))
            \(expandedCmd)
            """
            try? body.write(to: tmp, atomically: true, encoding: .utf8)
            try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tmp.path)
            if let term = config.terminals.first(where: { $0.enabled }) {
                NSWorkspace.shared.open([tmp], withApplicationAt: URL(fileURLWithPath: term.appPath), configuration: NSWorkspace.OpenConfiguration())
            } else {
                NSWorkspace.shared.open(tmp)
            }
            return
        }

        DispatchQueue.global(qos: .userInitiated).async {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/bin/zsh")
            proc.arguments = ["-lc", expandedCmd]
            proc.currentDirectoryURL = URL(fileURLWithPath: dir)
            var env = ProcessInfo.processInfo.environment
            env["SUPERMENU_PATH"] = firstPath
            env["SUPERMENU_DIR"] = dir
            env["SUPERMENU_NAME"] = firstName
            env["SUPERMENU_PATHS"] = allPaths.joined(separator: "\n")
            proc.environment = env

            let outPipe = Pipe()
            let errPipe = Pipe()
            proc.standardOutput = outPipe
            proc.standardError = errPipe

            do {
                try proc.run()
                proc.waitUntilExit()
                let stdout = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let stderr = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

                if proc.terminationStatus == 0 {
                    if script.showOutputHUD {
                        self.feedback(
                            config,
                            symbol: script.systemImage,
                            title: script.name,
                            subtitle: stdout.isEmpty ? "执行成功" : stdout,
                            duration: 2.8
                        )
                    }
                } else {
                    self.feedback(
                        config,
                        symbol: "exclamationmark.triangle",
                        title: "\(script.name) 失败",
                        subtitle: stderr.isEmpty ? "退出码 \(proc.terminationStatus)" : stderr,
                        duration: 3.0
                    )
                }
            } catch {
                self.feedback(config, symbol: "exclamationmark.triangle", title: "运行脚本失败", subtitle: error.localizedDescription)
            }
        }
    }
}
