<p align="center">
  <img src="Resources/AppIcon.png" width="128" alt="SuperMenu Icon" />
</p>

# SuperMenu — 现代原生 macOS 超级右键

纯 Swift + SwiftUI + 原生 `FinderSync` 扩展打造的轻量级 macOS 访达右键增强工具。遵循 Apple macOS HIG 设计语言，零第三方依赖、零广告遥测、无需完整 Xcode 即可一键编译打包。

## 核心特性

1. **上下文智能右键菜单（精简、零干扰）**
   - **空白处右键**：自动呈现 `新建文件 ▸`、`在终端中打开`、`拷贝当前路径`、`更多操作 ▸`；当剪贴板含图片或文本时自动浮现 `将剪贴板图片存为 PNG` / `将剪贴板文本存为文件`；刚剪切过项目时动态浮现 `移到此处`。
   - **选中文件/文件夹右键**：自动隐藏无关的新建/剪贴板项，聚焦 `用编辑器打开`、`在终端中打开`、`拷贝路径`（一键直达）与 `更多操作 ▸`。
   - **原生统一图标**：默认与 macOS 访达自带图标保持一致的自适应单色风格（支持切换柔和彩色），第三方 App 展示真实 `@2x` 彩色图标。
2. **新建文件（有效 OOXML Office 模板 + 拖拽导入自定义模板）**
   - 内置 Markdown、纯文本、Word (`.docx`)、Excel (`.xlsx`)、PPT (`.pptx`)、JSON、YAML、Shell（自动 `+x`）、Python、HTML 模板，点击文件名即可自定义默认名称。
   - 支持直接将任意文件拖入设置窗口作为自定义模板，新建时自动防重名并在访达中高亮选中。
3. **终端与编辑器打开**
   - 自动扫描本机已装现代终端（iTerm、终端、Ghostty、Warp、WezTerm、Kitty、Alacritty）与编辑器/IDE（Antigravity、Cursor、VS Code、Android Studio、Obsidian、Xcode、Zed、Sublime 等）。
   - 支持添加任意 `.app`，支持图钉置顶到右键一级菜单。
4. **实用文件工具与路径拷贝**
   - 一键拷贝完整路径，更多操作内提供 Shell 转义路径、文件名、`file://` 链接。
   - **剪切与移动**、**归档为纯净 ZIP**（自动剔除 `.DS_Store` / `__MACOSX` / `._*`）、**直接删除**（带二次确认）、**动态切换显示/隐藏系统文件**、**流式计算 SHA-256 / MD5**。
5. **自定义右键 Shell 命令**
   - 支持 `{path}`、`{dir}`、`{name}`、`{paths}` 占位符，可后台静默运行并以原生毛玻璃浮动 HUD 展示输出，或在终端窗口中执行。
6. **原生 macOS 设置界面**
   - 采用标准两栏 `.formStyle(.grouped)` 设计，支持拖拽调整菜单顺序与一级/更多层级，标题栏内置「预览菜单」Popover 随时对比空白处与选中文件效果。

## 编译与安装

仅需 macOS Command Line Tools（无需完整 Xcode）：

```bash
chmod +x build.sh
./build.sh --install
```

安装完成后会自动注册并启用 `SuperMenuFinder.appex`，启动 `/Applications/SuperMenu.app` 即可配置。
