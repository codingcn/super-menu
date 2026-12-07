import AppKit
import Foundation
import UniformTypeIdentifiers

final class ConfigStore {
    static let shared = ConfigStore()

    private let fm = FileManager.default

    var localAppSupportDir: URL {
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = base.appendingPathComponent("SuperMenu", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    var localConfigURL: URL {
        localAppSupportDir.appendingPathComponent(SuperMenuConstants.configFileName)
    }

    var customTemplatesDir: URL {
        let dir = localAppSupportDir.appendingPathComponent(SuperMenuConstants.customTemplatesFolderName, isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    var localAppIconsDir: URL {
        let dir = localAppSupportDir.appendingPathComponent("AppIcons", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    var localTemplateIconsDir: URL {
        let dir = localAppSupportDir.appendingPathComponent("TemplateIcons", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private var extensionMirrorDir: URL {
        URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Containers/\(SuperMenuConstants.extensionBundleID)/Data/Library/Application Support/SuperMenu", isDirectory: true)
    }

    private var extensionMirrorConfigURL: URL {
        extensionMirrorDir.appendingPathComponent(SuperMenuConstants.configFileName)
    }

    private var extensionMirrorIconsDir: URL {
        extensionMirrorDir.appendingPathComponent("AppIcons", isDirectory: true)
    }

    private var extensionMirrorTemplateIconsDir: URL {
        extensionMirrorDir.appendingPathComponent("TemplateIcons", isDirectory: true)
    }

    // MARK: - Load & Save

    func loadConfig(isExtension: Bool = false) -> SuperMenuConfig {
        if let data = try? Data(contentsOf: localConfigURL),
           var cfg = try? JSONDecoder().decode(SuperMenuConfig.self, from: data),
           cfg.version >= 2 {
            if !isExtension {
                cfg.customTemplateFiles = scanCustomTemplateFiles()
                cfg.hiddenFilesVisible = readFinderShowAllFiles()
                ensureAllMenuItems(&cfg)
            }
            return cfg
        }
        var fresh = makeDefaultConfig(scanSystemApps: !isExtension)
        if !isExtension {
            fresh.customTemplateFiles = scanCustomTemplateFiles()
            fresh.hiddenFilesVisible = readFinderShowAllFiles()
            saveConfig(fresh)
        }
        return fresh
    }

    func saveConfig(_ config: SuperMenuConfig) {
        var mutable = config
        mutable.version = 2
        mutable.customTemplateFiles = scanCustomTemplateFiles()
        mutable.hiddenFilesVisible = readFinderShowAllFiles()

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(mutable) else { return }

        try? fm.createDirectory(at: localConfigURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: localConfigURL, options: .atomic)

        let mirrorDir = extensionMirrorConfigURL.deletingLastPathComponent()
        try? fm.createDirectory(at: mirrorDir, withIntermediateDirectories: true)
        try? data.write(to: extensionMirrorConfigURL, options: .atomic)

        syncAppIcons(for: mutable.terminals + mutable.editors)
        syncTemplateIcons(templates: mutable.templates, customFiles: mutable.customTemplateFiles)

        DistributedNotificationCenter.default().post(
            name: Notification.Name("com.codingcn.SuperMenu.configDidChange"),
            object: nil
        )
    }

    func readFinderShowAllFiles() -> Bool {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
        proc.arguments = ["read", "com.apple.finder", "AppleShowAllFiles"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = Pipe()
        do {
            try proc.run()
            proc.waitUntilExit()
            let s = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
            return s == "1" || s == "true" || s == "yes"
        } catch {
            return false
        }
    }

    func scanCustomTemplateFiles() -> [String] {
        guard let items = try? fm.contentsOfDirectory(atPath: customTemplatesDir.path) else {
            return []
        }
        return items
            .filter { !$0.hasPrefix(".") }
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    func importCustomTemplate(from url: URL) -> Bool {
        let dest = customTemplatesDir.appendingPathComponent(url.lastPathComponent)
        do {
            if fm.fileExists(atPath: dest.path) {
                try fm.removeItem(at: dest)
            }
            try fm.copyItem(at: url, to: dest)
            return true
        } catch {
            return false
        }
    }

    func removeCustomTemplate(named filename: String) {
        let target = customTemplatesDir.appendingPathComponent(filename)
        try? fm.removeItem(at: target)
    }

    private func syncAppIcons(for apps: [AppEntry]) {
        try? fm.createDirectory(at: extensionMirrorIconsDir, withIntermediateDirectories: true)
        for app in apps where fm.fileExists(atPath: app.appPath) {
            let icon = NSWorkspace.shared.icon(forFile: app.appPath)
            guard let pngData = renderIconToRetinaPNG(icon, pointSize: 16) else { continue }
            let fileName = "\(app.id).png"
            try? pngData.write(to: localAppIconsDir.appendingPathComponent(fileName), options: .atomic)
            try? pngData.write(to: extensionMirrorIconsDir.appendingPathComponent(fileName), options: .atomic)
        }
    }

    private func syncTemplateIcons(templates: [FileTemplateItem], customFiles: [String]) {
        try? fm.createDirectory(at: extensionMirrorTemplateIconsDir, withIntermediateDirectories: true)

        var exts = Set(templates.map { $0.fileExtension.lowercased() }.filter { !$0.isEmpty })
        for filename in customFiles {
            let ext = (filename as NSString).pathExtension.lowercased()
            if !ext.isEmpty { exts.insert(ext) }
        }

        for ext in exts {
            let utType = UTType(filenameExtension: ext) ?? .data
            let icon = NSWorkspace.shared.icon(for: utType)
            guard let pngData = renderIconToRetinaPNG(icon, pointSize: 16) else { continue }
            let fileName = "ext_\(ext).png"
            try? pngData.write(to: localTemplateIconsDir.appendingPathComponent(fileName), options: .atomic)
            try? pngData.write(to: extensionMirrorTemplateIconsDir.appendingPathComponent(fileName), options: .atomic)
        }
    }

    private func renderIconToRetinaPNG(_ image: NSImage, pointSize: CGFloat) -> Data? {
        let px = Int(pointSize * 2)
        var proposed = NSRect(x: 0, y: 0, width: pointSize, height: pointSize)
        guard let cgImg = image.cgImage(
            forProposedRect: &proposed,
            context: nil,
            hints: [.ctm: AffineTransform(scale: 2.0)]
        ) else { return nil }

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: px,
            pixelsHigh: px,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }
        rep.size = NSSize(width: pointSize, height: pointSize)

        if let ctx = NSGraphicsContext(bitmapImageRep: rep)?.cgContext {
            ctx.interpolationQuality = .high
            ctx.draw(cgImg, in: CGRect(x: 0, y: 0, width: px, height: px))
        }
        return rep.representation(using: .png, properties: [:])
    }

    private func ensureAllMenuItems(_ cfg: inout SuperMenuConfig) {
        let existing = Set(cfg.menuItems.map { $0.kind })
        for kind in MenuItemKind.allCases where !existing.contains(kind) {
            cfg.menuItems.append(
                MenuItemSetting(kind: kind, enabled: true, placement: defaultPlacement(for: kind))
            )
        }
    }

    private func defaultPlacement(for kind: MenuItemKind) -> MenuPlacement {
        switch kind {
        case .newFile, .openTerminal, .openWithApp, .copyPath, .pasteClipboard:
            return .primary
        case .cleanZip, .cutMove, .toggleHidden, .fileHash, .permanentDelete, .customScripts:
            return .secondary
        }
    }

    // MARK: - Default Config (Curated, Restraint-First)

    func makeDefaultConfig(scanSystemApps: Bool) -> SuperMenuConfig {
        let menuItems: [MenuItemSetting] = [
            // Primary (context-aware: only ~3-4 appear at once!)
            MenuItemSetting(kind: .newFile, enabled: true, placement: .primary),
            MenuItemSetting(kind: .openWithApp, enabled: true, placement: .primary),
            MenuItemSetting(kind: .openTerminal, enabled: true, placement: .primary),
            MenuItemSetting(kind: .copyPath, enabled: true, placement: .primary),
            MenuItemSetting(kind: .pasteClipboard, enabled: true, placement: .primary),
            // Secondary (neatly tucked in "更多操作 ▸")
            MenuItemSetting(kind: .cutMove, enabled: true, placement: .secondary),
            MenuItemSetting(kind: .cleanZip, enabled: true, placement: .secondary),
            MenuItemSetting(kind: .fileHash, enabled: true, placement: .secondary),
            MenuItemSetting(kind: .toggleHidden, enabled: true, placement: .secondary),
            MenuItemSetting(kind: .customScripts, enabled: true, placement: .secondary),
            MenuItemSetting(kind: .permanentDelete, enabled: true, placement: .secondary),
        ]

        let templates: [FileTemplateItem] = [
            FileTemplateItem(id: "md", name: "Markdown 文稿", fileExtension: "md", defaultBaseName: "未命名", content: "# 未命名\n\n", bundledTemplateName: nil, makeExecutable: false, systemImage: "doc.richtext", category: .document, enabled: true),
            FileTemplateItem(id: "txt", name: "纯文本文稿", fileExtension: "txt", defaultBaseName: "未命名", content: "", bundledTemplateName: nil, makeExecutable: false, systemImage: "doc.text", category: .document, enabled: true),
            FileTemplateItem(id: "docx", name: "Word 文稿", fileExtension: "docx", defaultBaseName: "未命名文稿", content: "", bundledTemplateName: "blank.docx", makeExecutable: false, systemImage: "doc", category: .document, enabled: true),
            FileTemplateItem(id: "xlsx", name: "Excel 表格", fileExtension: "xlsx", defaultBaseName: "未命名表格", content: "", bundledTemplateName: "blank.xlsx", makeExecutable: false, systemImage: "tablecells", category: .document, enabled: true),
            FileTemplateItem(id: "pptx", name: "PPT 演示文稿", fileExtension: "pptx", defaultBaseName: "未命名演示", content: "", bundledTemplateName: "blank.pptx", makeExecutable: false, systemImage: "rectangle.on.rectangle.angled", category: .document, enabled: true),

            FileTemplateItem(id: "json", name: "JSON 文件", fileExtension: "json", defaultBaseName: "data", content: "{\n  \n}\n", bundledTemplateName: nil, makeExecutable: false, systemImage: "curlybraces", category: .code, enabled: true),
            FileTemplateItem(id: "yaml", name: "YAML 配置", fileExtension: "yaml", defaultBaseName: "config", content: "# Configuration\n", bundledTemplateName: nil, makeExecutable: false, systemImage: "list.bullet.rectangle", category: .code, enabled: true),
            FileTemplateItem(id: "sh", name: "Shell 脚本", fileExtension: "sh", defaultBaseName: "script", content: "#!/usr/bin/env bash\nset -euo pipefail\n\n", bundledTemplateName: nil, makeExecutable: true, systemImage: "terminal", category: .code, enabled: true),
            FileTemplateItem(id: "py", name: "Python 脚本", fileExtension: "py", defaultBaseName: "main", content: "#!/usr/bin/env python3\n\n\ndef main():\n    pass\n\n\nif __name__ == \"__main__\":\n    main()\n", bundledTemplateName: nil, makeExecutable: false, systemImage: "chevron.left.forwardslash.chevron.right", category: .code, enabled: true),
            FileTemplateItem(id: "html", name: "HTML 页面", fileExtension: "html", defaultBaseName: "index", content: "<!DOCTYPE html>\n<html lang=\"zh-CN\">\n<head>\n  <meta charset=\"UTF-8\">\n  <meta name=\"viewport\" content=\"width=device-width, initial-scale=1.0\">\n  <title>Untitled</title>\n</head>\n<body>\n  \n</body>\n</html>\n", bundledTemplateName: nil, makeExecutable: false, systemImage: "globe", category: .code, enabled: false),
        ]

        let terminals = scanSystemApps ? detectInstalledTerminals() : []
        let editors = scanSystemApps ? detectInstalledEditors() : []

        let scripts: [CustomScriptAction] = [
            CustomScriptAction(
                id: "disk-usage",
                name: "查看占用体积",
                command: "du -sh {path}",
                systemImage: "internaldrive",
                scope: .all,
                runInTerminal: false,
                showOutputHUD: true,
                enabled: true
            ),
            CustomScriptAction(
                id: "git-remote",
                name: "拷贝 Git 远程地址",
                command: "cd {dir} && git remote get-url origin | pbcopy && git remote get-url origin",
                systemImage: "arrow.triangle.branch",
                scope: .all,
                runInTerminal: false,
                showOutputHUD: true,
                enabled: true
            ),
        ]

        return SuperMenuConfig(
            version: 2,
            general: GeneralSettings(),
            menuItems: menuItems,
            details: DetailOptions(),
            templates: templates,
            customTemplateFiles: [],
            terminals: terminals,
            editors: editors,
            customScripts: scripts,
            cutBoard: CutBoardState(),
            hiddenFilesVisible: false
        )
    }

    // MARK: - App Auto-Scanner

    private func findAppPath(candidates: [String]) -> String? {
        let searchDirs = [
            "/Applications",
            NSHomeDirectory() + "/Applications",
            "/System/Applications",
            "/System/Applications/Utilities",
        ]
        for appName in candidates {
            for dir in searchDirs {
                let full = (dir as NSString).appendingPathComponent(appName)
                if fm.fileExists(atPath: full) {
                    return full
                }
            }
        }
        return nil
    }

    func detectInstalledTerminals() -> [AppEntry] {
        let known: [(id: String, display: String, apps: [String])] = [
            ("iterm", "iTerm", ["iTerm.app"]),
            ("ghostty", "Ghostty", ["Ghostty.app"]),
            ("warp", "Warp", ["Warp.app"]),
            ("wezterm", "WezTerm", ["WezTerm.app"]),
            ("kitty", "Kitty", ["kitty.app", "Kitty.app"]),
            ("alacritty", "Alacritty", ["Alacritty.app"]),
            ("terminal", "终端", ["Terminal.app"]),
        ]

        var results: [AppEntry] = []
        for item in known {
            if let path = findAppPath(candidates: item.apps) {
                let bundle = Bundle(path: path)
                let isFirst = results.isEmpty
                results.append(
                    AppEntry(
                        id: item.id,
                        name: item.display,
                        appPath: path,
                        bundleID: bundle?.bundleIdentifier,
                        isTerminal: true,
                        enabled: true,
                        pinnedDirect: isFirst
                    )
                )
            }
        }
        return results
    }

    func detectInstalledEditors() -> [AppEntry] {
        let known: [(id: String, display: String, apps: [String])] = [
            ("antigravity", "Antigravity", ["Antigravity.app"]),
            ("cursor", "Cursor", ["Cursor.app"]),
            ("vscode", "VS Code", ["Visual Studio Code.app"]),
            ("zed", "Zed", ["Zed.app"]),
            ("xcode", "Xcode", ["Xcode.app"]),
            ("android-studio", "Android Studio", ["Android Studio.app"]),
            ("obsidian", "Obsidian", ["Obsidian.app"]),
            ("sublime", "Sublime Text", ["Sublime Text.app"]),
            ("webstorm", "WebStorm", ["WebStorm.app"]),
            ("idea", "IntelliJ IDEA", ["IntelliJ IDEA.app"]),
            ("pycharm", "PyCharm", ["PyCharm.app"]),
            ("goland", "GoLand", ["GoLand.app"]),
            ("windsurf", "Windsurf", ["Windsurf.app"]),
            ("trae", "Trae", ["Trae.app"]),
            ("typora", "Typora", ["Typora.app"]),
        ]

        var results: [AppEntry] = []
        for item in known {
            if let path = findAppPath(candidates: item.apps) {
                let bundle = Bundle(path: path)
                results.append(
                    AppEntry(
                        id: item.id,
                        name: item.display,
                        appPath: path,
                        bundleID: bundle?.bundleIdentifier,
                        isTerminal: false,
                        enabled: true,
                        pinnedDirect: false // Keep top-level clean by default; user can pin favorite IDE!
                    )
                )
            }
        }
        return results
    }
}
