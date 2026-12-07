import Foundation

// MARK: - Constants

enum SuperMenuConstants {
    static let hostBundleID = "com.codingcn.SuperMenu"
    static let extensionBundleID = "com.codingcn.SuperMenu.FinderSync"
    static let urlScheme = "supermenu"
    static let configFileName = "config.json"
    static let customTemplatesFolderName = "Templates"
}

// MARK: - Top-Level Action Modules

enum MenuItemKind: String, Codable, CaseIterable, Identifiable {
    case newFile
    case openTerminal
    case openWithApp
    case copyPath
    case pasteClipboard
    case cleanZip
    case cutMove
    case toggleHidden
    case fileHash
    case permanentDelete
    case customScripts

    var id: String { rawValue }

    var defaultTitle: String {
        switch self {
        case .newFile: return "新建文件"
        case .openTerminal: return "在终端中打开"
        case .openWithApp: return "用应用打开"
        case .copyPath: return "拷贝路径"
        case .pasteClipboard: return "剪贴板存为文件"
        case .cleanZip: return "纯净压缩为 ZIP"
        case .cutMove: return "剪切与移动"
        case .toggleHidden: return "显示/隐藏系统文件"
        case .fileHash: return "校验哈希 (SHA-256)"
        case .permanentDelete: return "直接删除"
        case .customScripts: return "自定义命令"
        }
    }

    var systemImage: String {
        switch self {
        case .newFile: return "doc.badge.plus"
        case .openTerminal: return "terminal"
        case .openWithApp: return "arrow.up.forward.app"
        case .copyPath: return "link"
        case .pasteClipboard: return "clipboard"
        case .cleanZip: return "doc.zipper"
        case .cutMove: return "scissors"
        case .toggleHidden: return "eye"
        case .fileHash: return "number"
        case .permanentDelete: return "trash"
        case .customScripts: return "command"
        }
    }

    var contextHint: String {
        switch self {
        case .newFile: return "空白处右键"
        case .openTerminal: return "空白处 / 文件夹"
        case .openWithApp: return "文件 / 文件夹"
        case .copyPath: return "所有场景"
        case .pasteClipboard: return "空白处（剪贴板有内容时）"
        case .cleanZip: return "选中文件 / 文件夹"
        case .cutMove: return "选中项目 / 目标目录"
        case .toggleHidden: return "空白处右键"
        case .fileHash: return "选中单个文件"
        case .permanentDelete: return "选中文件 / 文件夹"
        case .customScripts: return "按脚本范围"
        }
    }
}

enum MenuPlacement: String, Codable, CaseIterable, Identifiable {
    case primary     // Directly in Finder context menu
    case secondary   // Grouped neatly under "更多操作 ▸"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .primary: return "一级菜单"
        case .secondary: return "收纳至「更多」"
        }
    }
}

struct MenuItemSetting: Codable, Identifiable, Equatable {
    var id: String { kind.rawValue }
    var kind: MenuItemKind
    var enabled: Bool
    var placement: MenuPlacement
}

// MARK: - New File Templates

struct FileTemplateItem: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var fileExtension: String
    var defaultBaseName: String
    var content: String
    var bundledTemplateName: String?
    var makeExecutable: Bool
    var systemImage: String
    var category: TemplateCategory
    var enabled: Bool
}

enum TemplateCategory: String, Codable, CaseIterable {
    case document
    case code

    var title: String {
        switch self {
        case .document: return "常用文稿"
        case .code: return "开发文件"
        }
    }
}

// MARK: - Apps & Terminals

struct AppEntry: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var appPath: String
    var bundleID: String?
    var isTerminal: Bool
    var enabled: Bool
    var pinnedDirect: Bool // Show directly as "用 Cursor 打开" without submenu
}

// MARK: - Path & Hash Sub-options

struct DetailOptions: Codable, Equatable {
    var includeEscapedPathInMore: Bool = true
    var includeFileNameInMore: Bool = true
    var includeFileURLInMore: Bool = false
    var includeMD5InMore: Bool = false
    var showNewFileOnItemClick: Bool = false // Keep item context menu clean by default
}

// MARK: - Custom Shell Scripts

enum ScriptTargetScope: String, Codable, CaseIterable, Identifiable {
    case all
    case filesOnly
    case foldersOnly

    var id: String { rawValue }

    var label: String {
        switch self {
        case .all: return "全部"
        case .filesOnly: return "仅文件"
        case .foldersOnly: return "仅文件夹"
        }
    }
}

struct CustomScriptAction: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var command: String
    var systemImage: String
    var scope: ScriptTargetScope
    var runInTerminal: Bool
    var showOutputHUD: Bool
    var enabled: Bool
}

// MARK: - Icon & General Preferences

enum MenuIconStyle: String, Codable, CaseIterable, Identifiable {
    case nativeMonochrome
    case subtleAccent

    var id: String { rawValue }

    var label: String {
        switch self {
        case .nativeMonochrome: return "原生单色（与系统一致）"
        case .subtleAccent: return "克制柔和彩色"
        }
    }

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = MenuIconStyle(rawValue: raw) ?? .nativeMonochrome
    }
}

struct GeneralSettings: Codable, Equatable {
    var wrapAllInRootSubmenu: Bool = false
    var rootSubmenuTitle: String = "SuperMenu"
    var moreSubmenuTitle: String = "更多操作"
    var showMenuBarIcon: Bool = true
    var confirmPermanentDelete: Bool = true
    var openNewFileAfterCreation: Bool = false
    var showHUDFeedback: Bool = true
    var menuIconStyle: MenuIconStyle = .nativeMonochrome
    var watchedDirectories: [String] = ["/", "/Volumes"]

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        wrapAllInRootSubmenu = try c.decodeIfPresent(Bool.self, forKey: .wrapAllInRootSubmenu) ?? false
        rootSubmenuTitle = try c.decodeIfPresent(String.self, forKey: .rootSubmenuTitle) ?? "SuperMenu"
        moreSubmenuTitle = try c.decodeIfPresent(String.self, forKey: .moreSubmenuTitle) ?? "更多操作"
        showMenuBarIcon = try c.decodeIfPresent(Bool.self, forKey: .showMenuBarIcon) ?? true
        confirmPermanentDelete = try c.decodeIfPresent(Bool.self, forKey: .confirmPermanentDelete) ?? true
        openNewFileAfterCreation = try c.decodeIfPresent(Bool.self, forKey: .openNewFileAfterCreation) ?? false
        showHUDFeedback = try c.decodeIfPresent(Bool.self, forKey: .showHUDFeedback) ?? true
        menuIconStyle = try c.decodeIfPresent(MenuIconStyle.self, forKey: .menuIconStyle) ?? .nativeMonochrome
        watchedDirectories = try c.decodeIfPresent([String].self, forKey: .watchedDirectories) ?? ["/", "/Volumes"]
    }
}

struct CutBoardState: Codable, Equatable {
    var paths: [String] = []
    var timestamp: Date = Date()
}

// MARK: - Root Configuration (v2)

struct SuperMenuConfig: Codable, Equatable {
    var version: Int = 2
    var general: GeneralSettings = GeneralSettings()
    var menuItems: [MenuItemSetting] = []
    var details: DetailOptions = DetailOptions()
    var templates: [FileTemplateItem] = []
    var customTemplateFiles: [String] = []
    var terminals: [AppEntry] = []
    var editors: [AppEntry] = []
    var customScripts: [CustomScriptAction] = []
    var cutBoard: CutBoardState = CutBoardState()
    var hiddenFilesVisible: Bool = false
}

// MARK: - Extension -> Host Action Payload

enum ActionKind: String, Codable {
    case newBuiltInFile
    case newCustomTemplateFile
    case openTerminal
    case openWithApp
    case copyPosixPath
    case copyEscapedPath
    case copyFileName
    case copyFileURL
    case pasteClipboardToFile
    case cutItems
    case pasteMovedItems
    case cleanZip
    case permanentDelete
    case toggleHiddenFiles
    case computeSHA256
    case computeMD5
    case runCustomScript
    case openSettings
}

struct ActionPayload: Codable {
    var kind: ActionKind
    var targetDirectory: String
    var selectedPaths: [String]
    var itemID: String?
    var extra: String?

    func encodeToURL() -> URL? {
        guard let data = try? JSONEncoder().encode(self) else { return nil }
        let b64 = data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        var comps = URLComponents()
        comps.scheme = SuperMenuConstants.urlScheme
        comps.host = "action"
        comps.queryItems = [URLQueryItem(name: "p", value: b64)]
        return comps.url
    }

    static func decode(from url: URL) -> ActionPayload? {
        guard url.scheme == SuperMenuConstants.urlScheme,
              let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let b64Raw = comps.queryItems?.first(where: { $0.name == "p" })?.value else {
            return nil
        }
        var b64 = b64Raw
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let rem = b64.count % 4
        if rem > 0 {
            b64 += String(repeating: "=", count: 4 - rem)
        }
        guard let data = Data(base64Encoded: b64) else { return nil }
        return try? JSONDecoder().decode(ActionPayload.self, from: data)
    }
}
