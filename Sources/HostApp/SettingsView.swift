import AppKit
import Combine
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

// MARK: - ViewModel

final class SettingsViewModel: ObservableObject {
    @Published var config: SuperMenuConfig
    @Published var extensionEnabled: Bool = false
    @Published var fullDiskAccessGranted: Bool = false
    @Published var commonFoldersGranted: Bool = false
    @Published var showFDAGuideSheet: Bool = false
    @Published var selectedTab: SidebarTab = .general
    @Published var showPreviewPopover: Bool = false
    @Published var previewBlankSpace: Bool = true
    @Published var editingScript: CustomScriptAction?
    @Published var editingTemplateID: String?
    @Published var launchAtLogin: Bool = {
        if #available(macOS 13.0, *) {
            return SMAppService.mainApp.status == .enabled
        }
        return false
    }()

    init() {
        self.config = ConfigStore.shared.loadConfig(isExtension: false)
        refreshAllPermissions()

        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.refreshAllPermissions()
        }
    }

    func save() {
        ConfigStore.shared.saveConfig(config)
        NotificationCenter.default.post(name: .superMenuConfigUpdated, object: nil)
    }

    func reload() {
        self.config = ConfigStore.shared.loadConfig(isExtension: false)
        refreshAllPermissions()
    }

    func refreshAllPermissions() {
        refreshExtensionStatus()
        refreshFullDiskAccessStatus()
    }

    /// Silent, non-intrusive Full Disk Access check (never triggers a TCC popup).
    func refreshFullDiskAccessStatus() {
        let probes = [
            "/Library/Application Support/com.apple.TCC/TCC.db",
            NSHomeDirectory() + "/Library/Safari/Bookmarks.plist",
            NSHomeDirectory() + "/Library/Safari/History.db",
            NSHomeDirectory() + "/Library/Messages/chat.db",
        ]
        var granted = false
        for path in probes {
            let fd = open(path, O_RDONLY)
            if fd >= 0 {
                close(fd)
                granted = true
                break
            }
        }
        DispatchQueue.main.async {
            let wasShowingGuide = self.showFDAGuideSheet
            self.fullDiskAccessGranted = granted
            if granted {
                self.commonFoldersGranted = true
                if wasShowingGuide {
                    self.showFDAGuideSheet = false
                    HUDPresenter.shared.show(symbol: "checkmark.circle.fill", title: "完全磁盘访问权限已授权")
                }
            }
        }
    }

    /// Attempts a harmless open() on an FDA-protected file to nudge macOS TCC registration, then opens System Settings.
    func triggerFDARegistrationAndOpenSettings() {
        let probes = [
            NSHomeDirectory() + "/Library/Safari/Bookmarks.plist",
            NSHomeDirectory() + "/Library/Messages/chat.db",
            NSHomeDirectory() + "/Library/Application Support/com.apple.TCC/TCC.db",
        ]
        for path in probes {
            let fd = open(path, O_RDONLY)
            if fd >= 0 { close(fd) }
        }
        openFullDiskAccessSettings()
    }

    func openFullDiskAccessSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }

    func openFilesAndFoldersSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders") {
            NSWorkspace.shared.open(url)
        }
    }

    func revealAppInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }

    /// Triggers native macOS folder access prompts for Desktop / Documents / Downloads (1-click Allow).
    func requestCommonFoldersAccess() {
        DispatchQueue.global(qos: .userInitiated).async {
            let fm = FileManager.default
            let targets = [
                ("桌面", NSHomeDirectory() + "/Desktop"),
                ("文稿", NSHomeDirectory() + "/Documents"),
                ("下载", NSHomeDirectory() + "/Downloads"),
            ]
            var okNames: [String] = []
            var deniedNames: [String] = []
            for (label, path) in targets {
                if (try? fm.contentsOfDirectory(atPath: path)) != nil {
                    okNames.append(label)
                } else {
                    deniedNames.append(label)
                }
            }
            DispatchQueue.main.async {
                self.commonFoldersGranted = deniedNames.isEmpty
                self.refreshFullDiskAccessStatus()
                if deniedNames.isEmpty {
                    HUDPresenter.shared.show(symbol: "checkmark.circle", title: "常用目录权限已就绪", subtitle: "已授权：\(okNames.joined(separator: "、"))")
                } else {
                    HUDPresenter.shared.show(symbol: "exclamationmark.triangle", title: "部分目录未授权", subtitle: "未允许：\(deniedNames.joined(separator: "、"))，可在系统设置开启", duration: 3.0)
                }
            }
        }
    }

    func refreshExtensionStatus() {
        DispatchQueue.global(qos: .userInitiated).async {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/pluginkit")
            proc.arguments = ["-m", "-v", "-i", SuperMenuConstants.extensionBundleID]
            let pipe = Pipe()
            proc.standardOutput = pipe
            proc.standardError = Pipe()
            try? proc.run()
            proc.waitUntilExit()

            let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            let lines = out.components(separatedBy: .newlines).filter { $0.contains(SuperMenuConstants.extensionBundleID) }
            let enabled = lines.contains { $0.trimmingCharacters(in: .whitespaces).hasPrefix("+") }

            DispatchQueue.main.async {
                self.extensionEnabled = enabled
            }
        }
    }

    func enableExtensionViaPluginkit() {
        DispatchQueue.global(qos: .userInitiated).async {
            if let plugInURL = Bundle.main.builtInPlugInsURL?.appendingPathComponent("SuperMenuFinder.appex"),
               FileManager.default.fileExists(atPath: plugInURL.path) {
                let add = Process()
                add.executableURL = URL(fileURLWithPath: "/usr/bin/pluginkit")
                add.arguments = ["-a", plugInURL.path]
                try? add.run()
                add.waitUntilExit()
            }

            let use = Process()
            use.executableURL = URL(fileURLWithPath: "/usr/bin/pluginkit")
            use.arguments = ["-e", "use", "-i", SuperMenuConstants.extensionBundleID]
            try? use.run()
            use.waitUntilExit()

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                self.refreshExtensionStatus()
                HUDPresenter.shared.show(symbol: "checkmark.circle", title: "访达扩展已启用")
            }
        }
    }

    func openSystemExtensionSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.ExtensionsPreferences") {
            NSWorkspace.shared.open(url)
        }
    }

    func restartFinder() {
        DispatchQueue.global(qos: .userInitiated).async {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
            proc.arguments = ["Finder"]
            try? proc.run()
            proc.waitUntilExit()
            DispatchQueue.main.async {
                HUDPresenter.shared.show(symbol: "arrow.clockwise", title: "已重新载入访达")
            }
        }
    }

    func rescanApps() {
        let detectedTerms = ConfigStore.shared.detectInstalledTerminals()
        let detectedEditors = ConfigStore.shared.detectInstalledEditors()

        var mergedTerms = config.terminals.filter { FileManager.default.fileExists(atPath: $0.appPath) }
        for item in detectedTerms where !mergedTerms.contains(where: { $0.appPath == item.appPath }) {
            mergedTerms.append(item)
        }

        var mergedEditors = config.editors.filter { FileManager.default.fileExists(atPath: $0.appPath) }
        for item in detectedEditors where !mergedEditors.contains(where: { $0.appPath == item.appPath }) {
            mergedEditors.append(item)
        }

        config.terminals = mergedTerms
        config.editors = mergedEditors
        save()
        HUDPresenter.shared.show(symbol: "checkmark.circle", title: "已更新本机应用列表", subtitle: "\(mergedTerms.count) 个终端 · \(mergedEditors.count) 个应用")
    }

    func pickCustomApp(isTerminal: Bool) {
        let panel = NSOpenPanel()
        panel.title = isTerminal ? "选择终端应用" : "选择应用程序"
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")

        if panel.runModal() == .OK, let url = panel.url {
            let name = url.deletingPathExtension().lastPathComponent
            let bundleID = Bundle(url: url)?.bundleIdentifier
            let entry = AppEntry(
                id: "custom-\(UUID().uuidString.prefix(8))",
                name: name,
                appPath: url.path,
                bundleID: bundleID,
                isTerminal: isTerminal,
                enabled: true,
                pinnedDirect: false
            )
            if isTerminal {
                if !config.terminals.contains(where: { $0.appPath == url.path }) {
                    config.terminals.append(entry)
                }
            } else {
                if !config.editors.contains(where: { $0.appPath == url.path }) {
                    config.editors.append(entry)
                }
            }
            save()
        }
    }

    func pickCustomTemplateFile() {
        let panel = NSOpenPanel()
        panel.title = "选择要添加为模板的文件"
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        if panel.runModal() == .OK {
            var count = 0
            for url in panel.urls {
                if ConfigStore.shared.importCustomTemplate(from: url) {
                    count += 1
                }
            }
            if count > 0 {
                config.customTemplateFiles = ConfigStore.shared.scanCustomTemplateFiles()
                save()
                HUDPresenter.shared.show(symbol: "doc.badge.plus", title: "已添加 \(count) 个自定义模板")
            }
        }
    }

    func pickWatchedDirectory() {
        let panel = NSOpenPanel()
        panel.title = "选择右键生效目录"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            if !config.general.watchedDirectories.contains(url.path) {
                config.general.watchedDirectories.append(url.path)
                save()
            }
        }
    }

    func openCustomTemplatesFolder() {
        NSWorkspace.shared.open(ConfigStore.shared.customTemplatesDir)
    }

    func resetDefaults() {
        config = ConfigStore.shared.makeDefaultConfig(scanSystemApps: true)
        save()
        HUDPresenter.shared.show(symbol: "arrow.counterclockwise", title: "已恢复默认设置")
    }
}

extension Notification.Name {
    static let superMenuConfigUpdated = Notification.Name("SuperMenuLocalConfigUpdated")
}

// MARK: - Sidebar Navigation

enum SidebarTab: String, CaseIterable, Identifiable {
    case general = "通用"
    case menu = "菜单"
    case templates = "新建模板"
    case apps = "应用与终端"
    case scripts = "自定义命令"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .general: return "gearshape"
        case .menu: return "list.bullet"
        case .templates: return "doc.badge.plus"
        case .apps: return "square.grid.2x2"
        case .scripts: return "command"
        }
    }
}

// MARK: - Root Settings Window (Clean 2-Column Native macOS Layout)

struct SettingsRootView: View {
    @ObservedObject var vm: SettingsViewModel

    var body: some View {
        NavigationSplitView {
            List(SidebarTab.allCases, selection: $vm.selectedTab) { tab in
                Label(tab.rawValue, systemImage: tab.icon)
                    .font(.system(size: 13))
                    .padding(.vertical, 2)
                    .tag(tab)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 190, ideal: 200, max: 215)
        } detail: {
            Group {
                switch vm.selectedTab {
                case .general:
                    GeneralTabView(vm: vm)
                case .menu:
                    MenuTabView(vm: vm)
                case .templates:
                    TemplatesTabView(vm: vm)
                case .apps:
                    AppsTabView(vm: vm)
                case .scripts:
                    ScriptsTabView(vm: vm)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle(vm.selectedTab.rawValue)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        vm.showPreviewPopover.toggle()
                    } label: {
                        Label("预览菜单", systemImage: "eye")
                    }
                    .help("预览当前访达右键菜单效果")
                    .popover(isPresented: $vm.showPreviewPopover, arrowEdge: .bottom) {
                        FinderMenuPreviewPopover(vm: vm)
                    }
                }
            }
        }
        .frame(minWidth: 780, minHeight: 540)
        .onChange(of: vm.config) {
            vm.save()
        }
    }
}

// MARK: - 1. General Tab

struct GeneralTabView: View {
    @ObservedObject var vm: SettingsViewModel

    var body: some View {
        Form {
            Section {
                // 1. Finder Sync Extension
                HStack(spacing: 12) {
                    Circle()
                        .fill(vm.extensionEnabled ? Color.green : Color.orange)
                        .frame(width: 8, height: 8)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(vm.extensionEnabled ? "访达右键扩展已启用" : "访达右键扩展未启用")
                            .font(.body.weight(.medium))
                        Text(vm.extensionEnabled
                             ? "在访达空白处或文件上右键即可使用 SuperMenu。"
                             : "启用后右键菜单将在访达中生效。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    if !vm.extensionEnabled {
                        Button("启用扩展") {
                            vm.enableExtensionViaPluginkit()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    } else {
                        Button("重启访达") {
                            vm.restartFinder()
                        }
                        .controlSize(.small)
                    }

                    Button("系统设置…") {
                        vm.openSystemExtensionSettings()
                    }
                    .controlSize(.small)
                }
                .padding(.vertical, 2)

                // 2. Common Protected Folders (1-click native macOS dialog)
                HStack(spacing: 12) {
                    Circle()
                        .fill((vm.commonFoldersGranted || vm.fullDiskAccessGranted) ? Color.green : Color.orange)
                        .frame(width: 8, height: 8)

                    VStack(alignment: .leading, spacing: 2) {
                        Text((vm.commonFoldersGranted || vm.fullDiskAccessGranted) ? "常用目录权限已就绪" : "常用目录权限（桌面 / 文稿 / 下载）")
                            .font(.body.weight(.medium))
                        Text((vm.commonFoldersGranted || vm.fullDiskAccessGranted)
                             ? "已在受保护目录中正常放行新建与整理操作。"
                             : "点击右侧按钮会弹出系统授权框，点「允许」即可自动完成。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    if !(vm.commonFoldersGranted || vm.fullDiskAccessGranted) {
                        Button("一键授权") {
                            vm.requestCommonFoldersAccess()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    } else {
                        Button("重新检测") {
                            vm.requestCommonFoldersAccess()
                        }
                        .controlSize(.small)
                    }
                }
                .padding(.vertical, 2)

                // 3. Full Disk Access (Optional, for external drives & all paths, with draggable app icon guide)
                HStack(spacing: 12) {
                    Circle()
                        .fill(vm.fullDiskAccessGranted ? Color.green : Color.secondary.opacity(0.45))
                        .frame(width: 8, height: 8)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(vm.fullDiskAccessGranted ? "完全磁盘访问权限已授权" : "完全磁盘访问权限（可选）")
                            .font(.body.weight(.medium))
                        Text(vm.fullDiskAccessGranted
                             ? "支持外接移动硬盘与全盘任意目录，无需再逐项弹窗。"
                             : "如需在移动硬盘或任意系统目录免弹窗操作，可开启此项。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    if !vm.fullDiskAccessGranted {
                        Button("拖入授权引导…") {
                            vm.showFDAGuideSheet = true
                        }
                        .controlSize(.small)
                    } else {
                        Button("已授权") {
                            vm.refreshAllPermissions()
                        }
                        .controlSize(.small)
                        .disabled(true)
                    }
                }
                .padding(.vertical, 2)
            } header: {
                Text("权限与扩展")
            } footer: {
                Text("系统默认不会将本地编译的应用自动加入「完全磁盘访问」列表；日常使用推荐直接点「一键授权」通过系统弹窗放行。")
            }

            Section("外观与启动") {
                Picker("右键菜单图标", selection: $vm.config.general.menuIconStyle) {
                    ForEach(MenuIconStyle.allCases) { style in
                        Text(style.label).tag(style)
                    }
                }

                Toggle("全部收纳至「SuperMenu」子菜单", isOn: $vm.config.general.wrapAllInRootSubmenu)
                Toggle("在菜单栏显示图标", isOn: $vm.config.general.showMenuBarIcon)
                Toggle("登录时自动启动", isOn: $vm.launchAtLogin)
                    .onChange(of: vm.launchAtLogin) { _, newVal in
                        if #available(macOS 13.0, *) {
                            do {
                                if newVal {
                                    try SMAppService.mainApp.register()
                                } else {
                                    try SMAppService.mainApp.unregister()
                                }
                            } catch {
                                vm.launchAtLogin = (SMAppService.mainApp.status == .enabled)
                                HUDPresenter.shared.show(symbol: "exclamationmark.triangle", title: "开机自启设置失败", subtitle: "请将应用移至「应用程序」文件夹")
                            }
                        }
                    }
            }

            Section("交互偏好") {
                Toggle("直接删除前要求确认", isOn: $vm.config.general.confirmPermanentDelete)
                Toggle("新建文件后立即打开", isOn: $vm.config.general.openNewFileAfterCreation)
                Toggle("操作完成时显示浮动提示", isOn: $vm.config.general.showHUDFeedback)
            }

            Section {
                ForEach(vm.config.general.watchedDirectories, id: \.self) { dir in
                    HStack {
                        Image(systemName: dir == "/" ? "internaldrive" : (dir == "/Volumes" ? "externaldrive" : "folder"))
                            .foregroundStyle(.secondary)
                        Text(dir)
                            .font(.system(.body, design: .monospaced))
                        Spacer()
                        if vm.config.general.watchedDirectories.count > 1 {
                            Button(role: .destructive) {
                                vm.config.general.watchedDirectories.removeAll { $0 == dir }
                            } label: {
                                Image(systemName: "minus.circle")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                Button("添加生效目录…") {
                    vm.pickWatchedDirectory()
                }
            } header: {
                Text("生效目录范围")
            } footer: {
                Text("默认覆盖启动磁盘（/）与外接存储（/Volumes），无需逐个授权文件夹。")
            }

            Section {
                HStack {
                    Text("还原所有菜单项与偏好设置")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("恢复默认", role: .destructive) {
                        vm.resetDefaults()
                    }
                }
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $vm.showFDAGuideSheet) {
            FDAGuideSheet(vm: vm)
        }
    }
}

private struct FDAGuideSheet: View {
    @ObservedObject var vm: SettingsViewModel
    private let pollTimer = Timer.publish(every: 0.8, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 16) {
            VStack(spacing: 8) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath))
                    .resizable()
                    .frame(width: 64, height: 64)
                    .onDrag {
                        NSItemProvider(object: Bundle.main.bundleURL as NSURL)
                    }
                    .help("按住我，直接拖进「完全磁盘访问权限」窗口")

                Text("按住上方图标，直接拖入系统设置列表")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                    .foregroundStyle(.quaternary)
            )

            VStack(alignment: .leading, spacing: 6) {
                Text("授予「完全磁盘访问权限」只需两步：")
                    .font(.headline)
                Text("1. 点击下方「打开系统设置」，进入完全磁盘访问权限列表。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text("2. 将上方 SuperMenu 图标直接拖入列表（或点左下角「+」选择 应用程序 → SuperMenu），开启开关即可。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack {
                Button("在访达中显示") {
                    vm.revealAppInFinder()
                }
                Spacer()
                Button("关闭") {
                    vm.showFDAGuideSheet = false
                }
                .keyboardShortcut(.cancelAction)
                Button("打开系统设置") {
                    vm.triggerFDARegistrationAndOpenSettings()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 420)
        .onReceive(pollTimer) { _ in
            vm.refreshFullDiskAccessStatus()
        }
    }
}

// MARK: - 2. Menu Tab (Full-Width Clean Native Grouped Form)

struct MenuTabView: View {
    @ObservedObject var vm: SettingsViewModel

    var body: some View {
        Form {
            Section {
                ForEach($vm.config.menuItems) { $item in
                    HStack(spacing: 12) {
                        Image(systemName: "line.3.horizontal")
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)

                        Image(systemName: item.kind.systemImage)
                            .font(.system(size: 13.5))
                            .frame(width: 20, alignment: .center)
                            .foregroundStyle(item.enabled ? .primary : .tertiary)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.kind.defaultTitle)
                                .lineLimit(1)
                                .foregroundStyle(item.enabled ? .primary : .secondary)
                            Text(item.kind.contextHint)
                                .font(.caption)
                                .lineLimit(1)
                                .foregroundStyle(.secondary)
                        }

                        Spacer(minLength: 16)

                        Picker("", selection: $item.placement) {
                            ForEach(MenuPlacement.allCases) { p in
                                Text(p.label).tag(p)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .frame(width: 132)
                        .disabled(!item.enabled)

                        Toggle("", isOn: $item.enabled)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }
                    .padding(.vertical, 1)
                }
                .onMove { from, to in
                    vm.config.menuItems.move(fromOffsets: from, toOffset: to)
                }
            } header: {
                Text("菜单项与层级")
            } footer: {
                Text("支持上下拖拽调整顺序。点击右上角「预览菜单」可随时查看空白处与选中文件时的真实效果。")
            }

            Section("「更多操作」附加项") {
                Toggle("拷贝 Shell 转义路径", isOn: $vm.config.details.includeEscapedPathInMore)
                Toggle("拷贝文件名", isOn: $vm.config.details.includeFileNameInMore)
                Toggle("拷贝 file:// 链接", isOn: $vm.config.details.includeFileURLInMore)
                Toggle("拷贝 MD5 校验值", isOn: $vm.config.details.includeMD5InMore)
                Toggle("右键选中文件时也显示「新建文件」", isOn: $vm.config.details.showNewFileOnItemClick)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Toolbar Popover Menu Preview (Zero Clipping!)

private struct FinderMenuPreviewPopover: View {
    @ObservedObject var vm: SettingsViewModel

    private struct RowModel: Identifiable {
        let id = UUID()
        let icon: String
        let appPath: String?
        let title: String
        let hasSubmenu: Bool
        let isDestructive: Bool
    }

    private var previewRows: [RowModel] {
        let config = vm.config
        let isBlank = vm.previewBlankSpace

        if config.general.wrapAllInRootSubmenu {
            return [RowModel(icon: "cursorarrow.click.2", appPath: nil, title: config.general.rootSubmenuTitle, hasSubmenu: true, isDestructive: false)]
        }

        var primary: [RowModel] = []
        var hasSecondary = false

        for item in config.menuItems where item.enabled {
            if item.placement == .secondary {
                hasSecondary = true
                continue
            }
            switch item.kind {
            case .newFile:
                if isBlank || config.details.showNewFileOnItemClick {
                    primary.append(RowModel(icon: "doc.badge.plus", appPath: nil, title: "新建文件", hasSubmenu: true, isDestructive: false))
                }
            case .openTerminal:
                if let term = config.terminals.first(where: { $0.enabled && $0.pinnedDirect }) ?? config.terminals.first(where: { $0.enabled }) {
                    primary.append(RowModel(icon: "terminal", appPath: term.appPath, title: "在 \(term.name) 中打开", hasSubmenu: false, isDestructive: false))
                }
            case .openWithApp:
                let pinned = config.editors.filter { $0.enabled && $0.pinnedDirect }
                if !pinned.isEmpty {
                    for app in pinned {
                        primary.append(RowModel(icon: "arrow.up.forward.app", appPath: app.appPath, title: "用 \(app.name) 打开", hasSubmenu: false, isDestructive: false))
                    }
                } else if config.editors.contains(where: { $0.enabled }) {
                    primary.append(RowModel(icon: "chevron.left.forwardslash.chevron.right", appPath: nil, title: "用编辑器打开", hasSubmenu: true, isDestructive: false))
                }
            case .copyPath:
                primary.append(RowModel(icon: "doc.on.doc", appPath: nil, title: isBlank ? "拷贝当前路径" : "拷贝路径", hasSubmenu: false, isDestructive: false))
            case .pasteClipboard:
                if isBlank {
                    primary.append(RowModel(icon: "photo", appPath: nil, title: "将剪贴板图片存为 PNG", hasSubmenu: false, isDestructive: false))
                }
            case .cleanZip:
                if !isBlank {
                    primary.append(RowModel(icon: "doc.zipper", appPath: nil, title: "归档为纯净 ZIP", hasSubmenu: false, isDestructive: false))
                }
            case .cutMove:
                if !isBlank {
                    primary.append(RowModel(icon: "scissors", appPath: nil, title: "剪切项目", hasSubmenu: false, isDestructive: false))
                }
            case .toggleHidden:
                if isBlank {
                    primary.append(RowModel(icon: "eye", appPath: nil, title: "显示隐藏文件", hasSubmenu: false, isDestructive: false))
                }
            case .fileHash:
                if !isBlank {
                    primary.append(RowModel(icon: "number", appPath: nil, title: "拷贝 SHA-256 校验值", hasSubmenu: false, isDestructive: false))
                }
            case .permanentDelete:
                if !isBlank {
                    primary.append(RowModel(icon: "trash", appPath: nil, title: "直接删除…", hasSubmenu: false, isDestructive: true))
                }
            case .customScripts:
                if config.customScripts.contains(where: { $0.enabled }) {
                    primary.append(RowModel(icon: "command", appPath: nil, title: "自定义命令", hasSubmenu: true, isDestructive: false))
                }
            }
        }

        if hasSecondary || config.details.includeEscapedPathInMore || config.details.includeFileNameInMore {
            primary.append(RowModel(icon: "ellipsis.circle", appPath: nil, title: config.general.moreSubmenuTitle, hasSubmenu: true, isDestructive: false))
        }
        return primary
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("", selection: $vm.previewBlankSpace) {
                Text("空白处右键").tag(true)
                Text("选中文件右键").tag(false)
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            VStack(alignment: .leading, spacing: 2) {
                Text(vm.previewBlankSpace ? "显示简介" : "快速查看")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)

                Divider().padding(.vertical, 3)

                ForEach(previewRows) { row in
                    HStack(spacing: 8) {
                        if let path = row.appPath, FileManager.default.fileExists(atPath: path) {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                                .resizable()
                                .frame(width: 15, height: 15)
                        } else {
                            Image(systemName: row.icon)
                                .font(.system(size: 12))
                                .frame(width: 15)
                                .foregroundStyle(row.isDestructive ? .red : .secondary)
                        }
                        Text(row.title)
                            .font(.system(size: 12.5))
                            .lineLimit(1)
                        Spacer(minLength: 12)
                        if row.hasSubmenu {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                }
            }
            .padding(6)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(Color.primary.opacity(0.1), lineWidth: 0.5)
            )
        }
        .padding(14)
        .frame(width: 260)
    }
}

// MARK: - 3. Templates Tab (Clean, Calm, Zero Cluttered Black Input Boxes)

struct TemplatesTabView: View {
    @ObservedObject var vm: SettingsViewModel

    var body: some View {
        Form {
            Section {
                VStack(spacing: 10) {
                    if vm.config.customTemplateFiles.isEmpty {
                        VStack(spacing: 6) {
                            Image(systemName: "arrow.down.doc")
                                .font(.system(size: 20))
                                .foregroundStyle(.secondary)
                            Text("将任意文件拖放到这里即可设为模板")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Text("支持公司周报 .docx、合同模板、代码脚手架等任意格式")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                                .foregroundStyle(.quaternary)
                        )
                    } else {
                        ForEach(vm.config.customTemplateFiles, id: \.self) { filename in
                            HStack(spacing: 10) {
                                let ext = (filename as NSString).pathExtension
                                Image(nsImage: NSWorkspace.shared.icon(for: UTType(filenameExtension: ext) ?? .data))
                                    .resizable()
                                    .frame(width: 20, height: 20)
                                Text(filename)
                                Spacer()
                                Button(role: .destructive) {
                                    ConfigStore.shared.removeCustomTemplate(named: filename)
                                    vm.config.customTemplateFiles = ConfigStore.shared.scanCustomTemplateFiles()
                                    vm.save()
                                } label: {
                                    Image(systemName: "minus.circle")
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    HStack {
                        Button("选择文件添加…") {
                            vm.pickCustomTemplateFile()
                        }
                        Button("在访达中打开目录") {
                            vm.openCustomTemplatesFolder()
                        }
                        Spacer()
                    }
                }
                .padding(.vertical, 4)
            } header: {
                Text("自定义模板")
            }
            .onDrop(of: [UTType.fileURL], isTargeted: nil) { providers in
                for provider in providers {
                    _ = provider.loadObject(ofClass: URL.self) { url, _ in
                        guard let url else { return }
                        if ConfigStore.shared.importCustomTemplate(from: url) {
                            DispatchQueue.main.async {
                                vm.config.customTemplateFiles = ConfigStore.shared.scanCustomTemplateFiles()
                                vm.save()
                                HUDPresenter.shared.show(symbol: "doc.badge.plus", title: "已导入模板", subtitle: url.lastPathComponent)
                            }
                        }
                    }
                }
                return true
            }

            ForEach(TemplateCategory.allCases, id: \.self) { category in
                Section(category.title) {
                    ForEach($vm.config.templates) { $tpl in
                        if tpl.category == category {
                            HStack(spacing: 12) {
                                Image(nsImage: NSWorkspace.shared.icon(for: UTType(filenameExtension: tpl.fileExtension) ?? .data))
                                    .resizable()
                                    .frame(width: 20, height: 20)
                                    .opacity(tpl.enabled ? 1.0 : 0.45)

                                Text(tpl.name)
                                    .foregroundStyle(tpl.enabled ? .primary : .secondary)

                                Spacer()

                                if vm.editingTemplateID == tpl.id {
                                    HStack(spacing: 4) {
                                        TextField("", text: $tpl.defaultBaseName)
                                            .labelsHidden()
                                            .textFieldStyle(.roundedBorder)
                                            .frame(width: 110)
                                            .onSubmit { vm.editingTemplateID = nil }
                                        Text(".\(tpl.fileExtension)")
                                            .font(.system(.caption, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                        Button("完成") {
                                            vm.editingTemplateID = nil
                                        }
                                        .controlSize(.small)
                                    }
                                } else {
                                    Button {
                                        vm.editingTemplateID = tpl.id
                                    } label: {
                                        Text("\(tpl.defaultBaseName).\(tpl.fileExtension)")
                                            .font(.system(.caption, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                    .help("点击修改默认文件名")
                                }

                                Toggle("", isOn: $tpl.enabled)
                                    .labelsHidden()
                                    .toggleStyle(.switch)
                                    .controlSize(.small)
                            }
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - 4. Apps & Terminals Tab

struct AppsTabView: View {
    @ObservedObject var vm: SettingsViewModel

    var body: some View {
        Form {
            Section {
                ForEach($vm.config.terminals) { $app in
                    AppRow(app: $app, pinHelp: "设为默认直达终端") {
                        vm.config.terminals.removeAll { $0.id == app.id }
                    }
                }
                HStack {
                    Button("添加其他终端…") {
                        vm.pickCustomApp(isTerminal: true)
                    }
                    Spacer()
                    Button("重新扫描本机") {
                        vm.rescanApps()
                    }
                }
            } header: {
                Text("终端")
            } footer: {
                Text("钉选的终端会直接显示在右键一级菜单（如「在 iTerm 中打开」）。")
            }

            Section {
                ForEach($vm.config.editors) { $app in
                    AppRow(app: $app, pinHelp: "钉选到右键一级（如「用 Cursor 打开」）") {
                        vm.config.editors.removeAll { $0.id == app.id }
                    }
                }
                Button("添加其他应用…") {
                    vm.pickCustomApp(isTerminal: false)
                }
            } header: {
                Text("编辑器与常用应用")
            } footer: {
                Text("未钉选的应用收纳在「用编辑器打开 ▸」子菜单中，保持右键清爽。")
            }
        }
        .formStyle(.grouped)
    }
}

private struct AppRow: View {
    @Binding var app: AppEntry
    let pinHelp: String
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.appPath))
                .resizable()
                .frame(width: 24, height: 24)

            VStack(alignment: .leading, spacing: 1) {
                Text(app.name)
                    .lineLimit(1)
                Text(app.appPath)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 12)

            Button {
                app.pinnedDirect.toggle()
            } label: {
                Image(systemName: app.pinnedDirect ? "pin.fill" : "pin")
                    .font(.system(size: 12))
                    .foregroundStyle(app.pinnedDirect ? Color.accentColor : Color.secondary)
            }
            .buttonStyle(.plain)
            .help(pinHelp)

            Toggle("", isOn: $app.enabled)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)

            Button(role: .destructive, action: onDelete) {
                Image(systemName: "minus.circle")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
    }
}

// MARK: - 5. Custom Scripts Tab

struct ScriptsTabView: View {
    @ObservedObject var vm: SettingsViewModel

    var body: some View {
        Form {
            Section {
                if vm.config.customScripts.isEmpty {
                    Text("尚未添加自定义命令")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach($vm.config.customScripts) { $script in
                        HStack(spacing: 12) {
                            Image(systemName: script.systemImage)
                                .font(.system(size: 13.5))
                                .frame(width: 20, alignment: .center)
                                .foregroundStyle(script.enabled ? .primary : .tertiary)

                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(script.name)
                                    Text(script.scope.label)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Text(script.command)
                                    .font(.system(.caption, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }

                            Spacer(minLength: 12)

                            Button("编辑") {
                                vm.editingScript = script
                            }
                            .controlSize(.small)

                            Toggle("", isOn: $script.enabled)
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .controlSize(.small)

                            Button(role: .destructive) {
                                vm.config.customScripts.removeAll { $0.id == script.id }
                            } label: {
                                Image(systemName: "minus.circle")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                Button("新建命令…") {
                    vm.editingScript = CustomScriptAction(
                        id: UUID().uuidString,
                        name: "",
                        command: "",
                        systemImage: "terminal",
                        scope: .all,
                        runInTerminal: false,
                        showOutputHUD: true,
                        enabled: true
                    )
                }
            } header: {
                Text("Shell 右键动作")
            } footer: {
                Text("支持占位符：{path} 首个目标路径、{dir} 所在目录、{name} 文件名、{paths} 所有选中路径。")
            }
        }
        .formStyle(.grouped)
        .sheet(item: $vm.editingScript) { item in
            ScriptEditorSheet(draft: ScriptDraftModel(script: item)) { saved in
                if let idx = vm.config.customScripts.firstIndex(where: { $0.id == saved.id }) {
                    vm.config.customScripts[idx] = saved
                } else {
                    vm.config.customScripts.append(saved)
                }
                vm.editingScript = nil
            } onCancel: {
                vm.editingScript = nil
            }
        }
    }
}

private final class ScriptDraftModel: ObservableObject {
    @Published var script: CustomScriptAction
    init(script: CustomScriptAction) { self.script = script }
}

private struct ScriptEditorSheet: View {
    @ObservedObject var draft: ScriptDraftModel
    let onSave: (CustomScriptAction) -> Void
    let onCancel: () -> Void

    private let icons = ["terminal", "command", "sparkles", "hammer", "arrow.triangle.branch", "internaldrive", "doc.text.magnifyingglass", "paperplane"]

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("基本信息") {
                    TextField("菜单名称", text: $draft.script.name)
                    Picker("适用范围", selection: $draft.script.scope) {
                        ForEach(ScriptTargetScope.allCases) { s in
                            Text(s.label).tag(s)
                        }
                    }
                    HStack {
                        Text("图标")
                        Spacer()
                        ForEach(icons, id: \.self) { sym in
                            Button {
                                draft.script.systemImage = sym
                            } label: {
                                Image(systemName: sym)
                                    .frame(width: 26, height: 26)
                                    .background(
                                        draft.script.systemImage == sym ? Color.accentColor.opacity(0.18) : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 6)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                Section("Shell 命令 (zsh)") {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            Text("插入变量")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            ForEach(["{path}", "{dir}", "{name}", "{paths}"], id: \.self) { token in
                                Button(token) {
                                    let sep = (draft.script.command.isEmpty || draft.script.command.hasSuffix(" ")) ? "" : " "
                                    draft.script.command += sep + token
                                }
                                .controlSize(.mini)
                            }
                        }
                        TextEditor(text: $draft.script.command)
                            .font(.system(size: 12.5, design: .monospaced))
                            .frame(height: 96)
                    }

                    Toggle("在终端窗口中执行", isOn: $draft.script.runInTerminal)
                    Toggle("执行完毕后以浮动提示展示输出", isOn: $draft.script.showOutputHUD)
                        .disabled(draft.script.runInTerminal)
                }
            }
            .formStyle(.grouped)

            Divider()

            HStack {
                Spacer()
                Button("取消", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("保存") {
                    onSave(draft.script)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(
                    draft.script.name.trimmingCharacters(in: .whitespaces).isEmpty
                    || draft.script.command.trimmingCharacters(in: .whitespaces).isEmpty
                )
            }
            .padding(14)
        }
        .frame(width: 480, height: 430)
    }
}
