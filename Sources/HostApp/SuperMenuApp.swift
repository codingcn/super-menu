import AppKit
import SwiftUI

final class SuperMenuAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var statusItem: NSStatusItem?
    private var settingsWindow: NSWindow?
    private let viewModel = SettingsViewModel()
    private var launchedViaURL = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        // Ensure initial config + sandbox mirror exists immediately
        ConfigStore.shared.saveConfig(viewModel.config)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        ActionExecutor.shared.onOpenSettingsRequested = { [weak self] in
            self?.openSettingsWindow()
        }
        ActionExecutor.shared.onConfigUpdated = { [weak self] updated in
            self?.viewModel.config = updated
        }

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleLocalConfigUpdate),
            name: .superMenuConfigUpdated,
            object: nil
        )

        updateStatusBarVisibility()

        // If user explicitly opened the app (not invoked silently via supermenu:// URL), show Settings window
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            if !self.launchedViaURL {
                self.openSettingsWindow()
            }
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        launchedViaURL = true
        for url in urls {
            if let payload = ActionPayload.decode(from: url) {
                ActionExecutor.shared.execute(payload)
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettingsWindow()
        return true
    }

    // MARK: - Status Bar

    @objc private func handleLocalConfigUpdate() {
        updateStatusBarVisibility()
    }

    private func updateStatusBarVisibility() {
        if viewModel.config.general.showMenuBarIcon {
            if statusItem == nil {
                let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
                if let btn = item.button {
                    if let img = NSImage(systemSymbolName: "cursorarrow.click.2", accessibilityDescription: "SuperMenu") {
                        img.isTemplate = true
                        btn.image = img
                    } else {
                        btn.title = "SM"
                    }
                    btn.toolTip = "SuperMenu"
                }
                item.menu = buildStatusMenu()
                statusItem = item
            } else {
                statusItem?.menu = buildStatusMenu()
            }
        } else {
            if let existing = statusItem {
                NSStatusBar.system.removeStatusItem(existing)
                statusItem = nil
            }
        }
    }

    private func buildStatusMenu() -> NSMenu {
        let menu = NSMenu()

        let statusLine = NSMenuItem(
            title: viewModel.extensionEnabled ? "访达扩展：已激活" : "访达扩展：未启用",
            action: nil,
            keyEquivalent: ""
        )
        statusLine.isEnabled = false
        menu.addItem(statusLine)

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(title: "打开 SuperMenu 设置…", action: #selector(openSettingsWindow), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let templatesItem = NSMenuItem(title: "打开自定义模板文件夹", action: #selector(openTemplatesAction), keyEquivalent: "")
        templatesItem.target = self
        menu.addItem(templatesItem)

        menu.addItem(.separator())

        let enableItem = NSMenuItem(title: "启用 / 刷新访达扩展", action: #selector(enableExtensionAction), keyEquivalent: "")
        enableItem.target = self
        menu.addItem(enableItem)

        let finderItem = NSMenuItem(title: "重启访达以刷新菜单", action: #selector(restartFinderAction), keyEquivalent: "")
        finderItem.target = self
        menu.addItem(finderItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出 SuperMenu", action: #selector(quitAction), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        return menu
    }

    // MARK: - Settings Window

    @objc func openSettingsWindow() {
        viewModel.reload()
        NSApp.setActivationPolicy(.regular)

        if let win = settingsWindow {
            win.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let contentView = SettingsRootView(vm: viewModel)
        let hosting = NSHostingController(rootView: contentView)

        let win = NSWindow(contentViewController: hosting)
        win.title = "SuperMenu"
        win.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        win.toolbar = NSToolbar(identifier: "SuperMenuMainToolbar")
        win.toolbarStyle = .unified
        win.titleVisibility = .visible
        win.setContentSize(NSSize(width: 840, height: 580))
        win.center()
        win.isReleasedWhenClosed = false
        win.delegate = self

        settingsWindow = win
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        // Keep running quietly in menu bar without cluttering Dock
        if viewModel.config.general.showMenuBarIcon {
            NSApp.setActivationPolicy(.accessory)
        }
    }

    @objc private func openTemplatesAction() {
        viewModel.openCustomTemplatesFolder()
    }

    @objc private func enableExtensionAction() {
        viewModel.enableExtensionViaPluginkit()
    }

    @objc private func restartFinderAction() {
        viewModel.restartFinder()
    }

    @objc private func quitAction() {
        NSApp.terminate(nil)
    }
}

// MARK: - Entry Point

@main
struct SuperMenuApp {
    static let delegate = SuperMenuAppDelegate()

    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        app.run()
    }
}
