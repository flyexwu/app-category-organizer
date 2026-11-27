import Cocoa

// MARK: - 数据模型

/// 待整理的未分类应用条目
struct PendingAppItem {
    let url: URL
    let name: String
    let bundleId: String
    let categoryType: String
    var recommendedCategory: String
    let reason: String
    var selectedCategory: String
    var isSelected: Bool
    var markIgnored: Bool
    let isCurrentlyIgnored: Bool
}

/// 失效的软链接条目
struct BrokenLinkItem {
    let category: String
    let name: String
    let linkPath: String
    let targetPath: String
    var isSelected: Bool
}

/// 分类扫描汇总结果
struct ScanResult {
    let rootDir: String
    let categories: [String]
    let pendingItems: [PendingAppItem]
    let ignoredItems: [PendingAppItem]
    let brokenLinks: [BrokenLinkItem]
    let managedCount: Int
}

/// 单次整理操作结果统计
struct ApplyReport {
    var createdLinks: [(appName: String, category: String)] = []
    var removedBrokenLinks: [(name: String, category: String)] = []
    var ignoredApps: [String] = []
    var skippedItems: [(name: String, reason: String)] = []
    var errors: [String] = []
}

// MARK: - 核心扫描与分类引擎

final class OrganizerEngine {
    let rootDir: String
    let sourceDirs: [String]
    let ignoredConfigPath: String
    var extraAppURLs: [URL] = []

    /// 下拉菜单中“永久忽略”选项的显示文本
    static let ignoreOptionTitle = "永久忽略此应用"

    init(
        rootDir: String = "/Applications/应用分类",
        sourceDirs: [String]? = nil,
        ignoredConfigPath: String? = nil
    ) {
        self.rootDir = (rootDir as NSString).expandingTildeInPath
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if let customSources = sourceDirs {
            self.sourceDirs = customSources.map { ($0 as NSString).expandingTildeInPath }
        } else {
            self.sourceDirs = [
                "/Applications",
                "\(home)/Applications",
                "\(home)/Applications/Chrome Apps.localized"
            ]
        }
        if let customConfig = ignoredConfigPath {
            self.ignoredConfigPath = (customConfig as NSString).expandingTildeInPath
        } else {
            self.ignoredConfigPath = "\(home)/.config/app-category-organizer/ignored.json"
        }
    }

    /// 读取现有的分类子目录列表（排除隐藏文件与非目录项）
    func loadCategories() -> [String] {
        let fm = FileManager.default
        let rootURL = URL(fileURLWithPath: rootDir)
        guard let entries = try? fm.contentsOfDirectory(
            at: rootURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        var result: [String] = []
        for entry in entries {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: entry.path, isDirectory: &isDir), isDir.boolValue {
                result.append(entry.lastPathComponent)
            }
        }
        return result.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// 读取持久化的忽略应用路径列表
    func loadIgnoredPaths() -> Set<String> {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: ignoredConfigPath)),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [String] else {
            return []
        }
        return Set(arr.map { URL(fileURLWithPath: $0).standardizedFileURL.path })
    }

    /// 保存忽略应用路径列表
    func saveIgnoredPaths(_ paths: Set<String>) throws {
        let fm = FileManager.default
        let configURL = URL(fileURLWithPath: ignoredConfigPath)
        let parentDir = configURL.deletingLastPathComponent()
        if !fm.fileExists(atPath: parentDir.path) {
            try fm.createDirectory(at: parentDir, withIntermediateDirectories: true)
        }
        let sorted = Array(paths).sorted()
        let data = try JSONSerialization.data(withJSONObject: sorted, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: configURL, options: .atomic)
    }

    /// 执行全量扫描：检测已分类应用、失效软链接与待整理应用
    func scan() -> ScanResult {
        let fm = FileManager.default
        let categories = loadCategories()
        let ignoredSet = loadIgnoredPaths()

        var classifiedPaths = Set<String>()
        var classifiedNamesLower = Set<String>()
        var brokenLinks: [BrokenLinkItem] = []
        var managedCount = 0

        // 1. 遍历现有分类目录，收集有效已分类目标与失效软链接
        for cat in categories {
            let catURL = URL(fileURLWithPath: rootDir).appendingPathComponent(cat)
            guard let items = try? fm.contentsOfDirectory(
                at: catURL,
                includingPropertiesForKeys: [.isSymbolicLinkKey],
                options: [.skipsHiddenFiles]
            ) else {
                continue
            }

            for itemURL in items {
                let itemName = itemURL.lastPathComponent
                let linkDest = try? fm.destinationOfSymbolicLink(atPath: itemURL.path)

                if let dest = linkDest {
                    // 是符号链接：判断最终目标是否存在（可穿透 Safari.app 等多重软链接）
                    if !fm.fileExists(atPath: itemURL.path) {
                        brokenLinks.append(
                            BrokenLinkItem(
                                category: cat,
                                name: itemName,
                                linkPath: itemURL.path,
                                targetPath: dest,
                                isSelected: true
                            )
                        )
                        continue
                    }

                    managedCount += 1
                    let directTargetURL: URL
                    if dest.hasPrefix("/") {
                        directTargetURL = URL(fileURLWithPath: dest)
                    } else {
                        directTargetURL = catURL.appendingPathComponent(dest)
                    }
                    classifiedPaths.insert(directTargetURL.standardizedFileURL.path)
                    classifiedPaths.insert(itemURL.resolvingSymlinksInPath().standardizedFileURL.path)
                    classifiedNamesLower.insert(itemName.lowercased())
                    classifiedNamesLower.insert(directTargetURL.lastPathComponent.lowercased())
                } else {
                    // 真实目录或文件
                    managedCount += 1
                    classifiedPaths.insert(itemURL.standardizedFileURL.path)
                    classifiedPaths.insert(itemURL.resolvingSymlinksInPath().standardizedFileURL.path)
                    classifiedNamesLower.insert(itemName.lowercased())
                }
            }
        }

        // 2. 收集源目录与用户拖拽传入的 .app
        var candidateURLs: [URL] = []
        var seenStdPaths = Set<String>()
        let selfStdPath = Bundle.main.bundleURL.standardizedFileURL.path

        func addCandidate(_ url: URL) {
            let stdPath = url.standardizedFileURL.path
            let name = url.lastPathComponent
            guard name.lowercased().hasSuffix(".app") else { return }
            guard name != "应用分类整理.app", stdPath != selfStdPath else { return }
            guard fm.fileExists(atPath: url.path) else { return }
            guard !seenStdPaths.contains(stdPath) else { return }
            seenStdPaths.insert(stdPath)
            candidateURLs.append(url)
        }

        for dir in sourceDirs {
            let dirURL = URL(fileURLWithPath: dir)
            guard let items = try? fm.contentsOfDirectory(
                at: dirURL,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) else {
                continue
            }
            for item in items {
                addCandidate(item)
            }
        }

        for extra in extraAppURLs {
            addCandidate(extra)
        }

        candidateURLs.sort {
            $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
        }

        // 3. 过滤已分类项，并对未分类应用生成推荐分类
        var pendingItems: [PendingAppItem] = []
        var ignoredItems: [PendingAppItem] = []

        for appURL in candidateURLs {
            let stdPath = appURL.standardizedFileURL.path
            let resolvedPath = appURL.resolvingSymlinksInPath().standardizedFileURL.path
            let lowerName = appURL.lastPathComponent.lowercased()

            if classifiedPaths.contains(stdPath)
                || classifiedPaths.contains(resolvedPath)
                || classifiedNamesLower.contains(lowerName) {
                continue
            }

            let meta = readAppMetadata(at: appURL)
            let (recCat, reason) = recommendCategory(
                appName: appURL.lastPathComponent,
                bundleId: meta.bundleId,
                categoryType: meta.categoryType,
                categories: categories
            )
            let isIgnored = ignoredSet.contains(stdPath)
            let item = PendingAppItem(
                url: appURL,
                name: appURL.lastPathComponent,
                bundleId: meta.bundleId,
                categoryType: meta.categoryType,
                recommendedCategory: recCat,
                reason: reason,
                selectedCategory: recCat,
                isSelected: !isIgnored,
                markIgnored: false,
                isCurrentlyIgnored: isIgnored
            )

            if isIgnored {
                ignoredItems.append(item)
            } else {
                pendingItems.append(item)
            }
        }

        return ScanResult(
            rootDir: rootDir,
            categories: categories,
            pendingItems: pendingItems,
            ignoredItems: ignoredItems,
            brokenLinks: brokenLinks,
            managedCount: managedCount
        )
    }

    /// 执行勾选的分类软链接创建、失效链接清理及忽略列表保存
    func apply(items: [PendingAppItem], brokenLinks: [BrokenLinkItem]) -> ApplyReport {
        let fm = FileManager.default
        var report = ApplyReport()
        var ignoredSet = loadIgnoredPaths()
        var ignoredChanged = false

        for item in items where item.isSelected {
            let stdPath = item.url.standardizedFileURL.path
            if item.markIgnored {
                ignoredSet.insert(stdPath)
                ignoredChanged = true
                report.ignoredApps.append(item.name)
                continue
            }

            // 如果之前在忽略列表中，用户此次明确选择归类，则自动移出忽略列表
            if ignoredSet.contains(stdPath) {
                ignoredSet.remove(stdPath)
                ignoredChanged = true
            }

            let targetCat = item.selectedCategory
            guard !targetCat.isEmpty else {
                report.skippedItems.append((item.name, "未选择目标分类"))
                continue
            }

            let catDirURL = URL(fileURLWithPath: rootDir).appendingPathComponent(targetCat)
            if !fm.fileExists(atPath: catDirURL.path) {
                do {
                    try fm.createDirectory(at: catDirURL, withIntermediateDirectories: true)
                } catch {
                    report.errors.append("创建分类目录 \(targetCat) 失败：\(error.localizedDescription)")
                    continue
                }
            }

            let linkURL = catDirURL.appendingPathComponent(item.name)
            // 检查目标位置是否已存在内容或失效软链接
            if let _ = try? fm.destinationOfSymbolicLink(atPath: linkURL.path) {
                if fm.fileExists(atPath: linkURL.path) {
                    report.skippedItems.append((item.name, "\(targetCat) 中已存在有效链接"))
                    continue
                } else {
                    // 删除旧的失效软链接后再重建
                    try? fm.removeItem(at: linkURL)
                }
            } else if fm.fileExists(atPath: linkURL.path) {
                report.skippedItems.append((item.name, "\(targetCat) 中已存在同名项目"))
                continue
            }

            do {
                try fm.createSymbolicLink(atPath: linkURL.path, withDestinationPath: item.url.path)
                report.createdLinks.append((item.name, targetCat))
                NSWorkspace.shared.noteFileSystemChanged(catDirURL.path)
            } catch {
                report.errors.append("链接 \(item.name) 到 \(targetCat) 失败：\(error.localizedDescription)")
            }
        }

        // 清理勾选的失效软链接
        for broken in brokenLinks where broken.isSelected {
            do {
                try fm.removeItem(atPath: broken.linkPath)
                report.removedBrokenLinks.append((broken.name, broken.category))
                let catPath = URL(fileURLWithPath: rootDir).appendingPathComponent(broken.category).path
                NSWorkspace.shared.noteFileSystemChanged(catPath)
            } catch {
                report.errors.append("删除失效链接 \(broken.name) 失败：\(error.localizedDescription)")
            }
        }

        if ignoredChanged {
            do {
                try saveIgnoredPaths(ignoredSet)
            } catch {
                report.errors.append("保存忽略列表失败：\(error.localizedDescription)")
            }
        }

        if !report.createdLinks.isEmpty || !report.removedBrokenLinks.isEmpty {
            NSWorkspace.shared.noteFileSystemChanged(rootDir)
        }

        return report
    }

    // MARK: - 元数据读取与智能匹配

    private func readAppMetadata(at appURL: URL) -> (bundleId: String, categoryType: String) {
        let plistURL = appURL.appendingPathComponent("Contents/Info.plist")
        guard let dict = NSDictionary(contentsOf: plistURL) else {
            return ("", "")
        }
        let bundleId = (dict["CFBundleIdentifier"] as? String ?? "").lowercased()
        let categoryType = (dict["LSApplicationCategoryType"] as? String ?? "").lowercased()
        return (bundleId, categoryType)
    }

    private enum CategoryBucket {
        case aiDev
        case browserDownload
        case commSocial
        case officeProd
        case mediaGraphic
        case systemTools
    }

    /// 根据关键词与系统应用分类标签，匹配最合适的现有分类文件夹
    func recommendCategory(
        appName: String,
        bundleId: String,
        categoryType: String,
        categories: [String]
    ) -> (category: String, reason: String) {
        guard !categories.isEmpty else { return ("", "无可用分类") }

        let baseName = appName.lowercased().replacingOccurrences(of: ".app", with: "")
        let searchText = "\(baseName) \(bundleId.lowercased())"

        let keywordRules: [(CategoryBucket, [String])] = [
            (.aiDev, [
                "antigravity", "chatgpt", "openai", "claude", "anthropic", "deepseek", "dsh",
                "grok", "qwen", "gemini", "copilot", "cursor", "windsurf", "xcode", "vscode",
                "visual studio", "textmate", "sublime", "jetbrains", "intellij", "pycharm",
                "webstorm", "goland", "clion", "iterm", "warp", "ghostty", "terminal",
                "docker", "orbstack", "postman", "insomnia", "proxyman", "charles",
                "wireshark", "github", "sourcetree", "fork", "codex", "ollama", "lmstudio",
                "trae", "kiro", "zed", "git", "python", "developer"
            ]),
            (.browserDownload, [
                "chrome", "safari", "firefox", "edge", "arc", "brave", "opera", "vivaldi",
                "orion", "chromium", "thunder", "aria", "motrix", "folx", "downie",
                "permute", "qbittorrent", "transmission", "fdm", "neatdownload", "browser"
            ]),
            (.commSocial, [
                "telegram", "wechat", "weixin", "qq", "discord", "slack", "teams", "zoom",
                "feishu", "lark", "dingtalk", "dingding", "whatsapp", "signal", "line",
                "skype", "v2ex", "twitter", "weibo", "xiaohongshu", "zhihu", "reddit",
                "mastodon", "threads", "thunderbird", "mimestream", "spark", "foxmail",
                "netnewswire"
            ]),
            (.officeProd, [
                "wps", "office", "word", "excel", "powerpoint", "onenote", "outlook",
                "microsoft to do", "todo", "notion", "obsidian", "logseq", "craft", "bear",
                "ulysses", "typora", "xmind", "mindnode", "google docs", "google drive",
                "google sheets", "google slides", "googledrive", "workbuddy", "pages",
                "numbers", "keynote", "reminders", "calendar", "alfred", "raycast",
                "1password", "bitwarden", "keepass", "linear", "jira", "trello", "asana",
                "figma", "sketch", "canva", "anki", "zotero", "acrobat", "skim", "pdf"
            ]),
            (.mediaGraphic, [
                "vidzer", "iina", "vlc", "mpv", "infuse", "plex", "emby", "jellyfin",
                "plezy", "senplayer", "nplayer", "movist", "elmedia", "potplayer", "peach",
                "douyin", "抖音", "hongguo", "红果", "bilibili", "youtube", "spotify",
                "netease", "网易云", "qqmusic", "foobar", "audacity", "obs", "handbrake",
                "ffmpeg", "photoshop", "lightroom", "illustrator", "pixelmator", "affinity",
                "gimp", "krita", "blender", "davinci", "final cut", "premiere", "capcut",
                "剪映", "kodi", "quicktime", "shottr", "cleanshot", "xnip", "snipaste",
                "picgo", "imageoptim", "video", "music"
            ]),
            (.systemTools, [
                "rustdesk", "anydesk", "teamviewer", "sunlogin", "向日葵", "todesk",
                "synology", "群晖", "speedtest", "lghub", "logi", "karabiner",
                "betterdisplay", "bartender", "stats", "istat", "cleanmymac", "lemon",
                "mac优化", "appcleaner", "pearcleaner", "vram", "monitor", "keka",
                "unarchiver", "betterzip", "crossover", "parallels", "vmware", "utm",
                "tailscale", "clash", "surge", "mihomo", "shadowrocket", "openvpn",
                "wireguard", "balena", "etcher", "opencore", "hackintool", "cyberduck",
                "transmit", "filezilla", "alt-tab", "rectangle", "magnet", "maccy", "paste",
                "ice", "mos"
            ])
        ]

        // 特判单字母社交 WebApp（如 Chrome 应用 X.app）
        if baseName == "x" {
            if let target = resolveBucket(.commSocial, in: categories) {
                return (target, "关键词匹配 (X)")
            }
        }

        for (bucket, keywords) in keywordRules {
            for kw in keywords {
                if matchesKeyword(in: searchText, keyword: kw) {
                    if let target = resolveBucket(bucket, in: categories) {
                        return (target, "关键词匹配")
                    }
                }
            }
        }

        // 其次参考 Info.plist 中的 LSApplicationCategoryType
        if !categoryType.isEmpty {
            let bucket: CategoryBucket?
            if categoryType.contains("developer-tools") {
                bucket = .aiDev
            } else if categoryType.contains("social-networking") {
                bucket = .commSocial
            } else if categoryType.contains("productivity")
                        || categoryType.contains("business")
                        || categoryType.contains("education")
                        || categoryType.contains("finance")
                        || categoryType.contains("reference") {
                bucket = .officeProd
            } else if categoryType.contains("video")
                        || categoryType.contains("music")
                        || categoryType.contains("entertainment")
                        || categoryType.contains("graphics-design")
                        || categoryType.contains("photography") {
                bucket = .mediaGraphic
            } else if categoryType.contains("utilities") {
                bucket = .systemTools
            } else {
                bucket = nil
            }

            if let b = bucket, let target = resolveBucket(b, in: categories) {
                return (target, "系统应用分类")
            }
        }

        // 兜底归入“系统与工具”或最后一个分类
        if let fallback = resolveBucket(.systemTools, in: categories) ?? categories.last {
            return (fallback, "默认分类")
        }
        return (categories[0], "默认分类")
    }

    private func matchesKeyword(in text: String, keyword: String) -> Bool {
        if keyword.count <= 3 && keyword.allSatisfy({ $0.isASCII && $0.isLetter }) {
            let pattern = "(^|[^a-z0-9])\(NSRegularExpression.escapedPattern(for: keyword))([^a-z0-9]|$)"
            return text.range(of: pattern, options: .regularExpression) != nil
        }
        return text.contains(keyword)
    }

    private func resolveBucket(_ bucket: CategoryBucket, in categories: [String]) -> String? {
        let hints: [String]
        switch bucket {
        case .aiDev:
            hints = ["ai", "开发", "dev", "01"]
        case .browserDownload:
            hints = ["浏览器", "下载", "browser", "download", "02"]
        case .commSocial:
            hints = ["通讯", "社交", "comm", "social", "03"]
        case .officeProd:
            hints = ["办公", "效率", "office", "productivity", "04"]
        case .mediaGraphic:
            hints = ["影音", "图像", "视频", "音乐", "media", "05"]
        case .systemTools:
            hints = ["系统", "工具", "system", "tool", "util", "06"]
        }

        for hint in hints {
            if let match = categories.first(where: { $0.lowercased().contains(hint) }) {
                return match
            }
        }
        return nil
    }
}

// MARK: - 表格行视图

final class PendingAppCellView: NSTableCellView {
    let checkBox = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    let iconView = NSImageView()
    let titleLabel = NSTextField(labelWithString: "")
    let subtitleLabel = NSTextField(labelWithString: "")
    let categoryPopup = NSPopUpButton(frame: .zero, pullsDown: false)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupUI()
    }

    private func setupUI() {
        checkBox.translatesAutoresizingMaskIntoConstraints = false
        iconView.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        categoryPopup.translatesAutoresizingMaskIntoConstraints = false

        iconView.imageScaling = .scaleProportionallyUpOrDown

        titleLabel.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingTail

        subtitleLabel.font = NSFont.systemFont(ofSize: 11)
        subtitleLabel.textColor = .secondaryLabelColor
        subtitleLabel.lineBreakMode = .byTruncatingMiddle

        categoryPopup.font = NSFont.systemFont(ofSize: 12)
        categoryPopup.controlSize = .regular

        addSubview(checkBox)
        addSubview(iconView)
        addSubview(titleLabel)
        addSubview(subtitleLabel)
        addSubview(categoryPopup)

        NSLayoutConstraint.activate([
            checkBox.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            checkBox.centerYAnchor.constraint(equalTo: centerYAnchor),
            checkBox.widthAnchor.constraint(equalToConstant: 20),

            iconView.leadingAnchor.constraint(equalTo: checkBox.trailingAnchor, constant: 8),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 32),
            iconView.heightAnchor.constraint(equalToConstant: 32),

            categoryPopup.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            categoryPopup.centerYAnchor.constraint(equalTo: centerYAnchor),
            categoryPopup.widthAnchor.constraint(equalToConstant: 165),

            titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 10),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: categoryPopup.leadingAnchor, constant: -10),
            titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 7),

            subtitleLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            subtitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: categoryPopup.leadingAnchor, constant: -10),
            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2)
        ])
    }
}

final class BrokenLinkCellView: NSTableCellView {
    let checkBox = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    let titleLabel = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupUI()
    }

    private func setupUI() {
        checkBox.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = NSFont.systemFont(ofSize: 12)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingMiddle

        addSubview(checkBox)
        addSubview(titleLabel)

        NSLayoutConstraint.activate([
            checkBox.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            checkBox.centerYAnchor.constraint(equalTo: centerYAnchor),
            checkBox.widthAnchor.constraint(equalToConstant: 20),

            titleLabel.leadingAnchor.constraint(equalTo: checkBox.trailingAnchor, constant: 8),
            titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }
}

// MARK: - 主窗口控制器

final class MainWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate {
    private let engine: OrganizerEngine
    private var scanResult: ScanResult?
    private var displayItems: [PendingAppItem] = []
    private var brokenItems: [BrokenLinkItem] = []
    private var showIgnored = false

    private let summaryLabel = NSTextField(labelWithString: "")
    private let showIgnoredCheck = NSButton(checkboxWithTitle: "显示已忽略 (0)", target: nil, action: nil)
    private let pendingScrollView = NSScrollView()
    private let pendingTableView = NSTableView()

    private let brokenHeaderLabel = NSTextField(labelWithString: "")
    private let brokenScrollView = NSScrollView()
    private let brokenTableView = NSTableView()
    private var brokenHeightConstraint: NSLayoutConstraint!

    private let emptyContainer = NSView()
    private let emptyTitleLabel = NSTextField(labelWithString: "所有应用均已分类整理完毕")
    private let emptySubtitleLabel = NSTextField(labelWithString: "")

    private let rescanButton = NSButton(title: "重新扫描", target: nil, action: nil)
    private let openFolderButton = NSButton(title: "打开应用分类", target: nil, action: nil)
    private let closeButton = NSButton(title: "关闭", target: nil, action: nil)
    private let applyButton = NSButton(title: "一键整理", target: nil, action: nil)

    init(engine: OrganizerEngine) {
        self.engine = engine
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 540),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = "应用分类整理"
        win.minSize = NSSize(width: 620, height: 420)
        win.center()
        super.init(window: win)
        setupUI()
        reloadData()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        guard let contentView = window?.contentView else { return }

        // 顶部摘要栏
        summaryLabel.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        summaryLabel.translatesAutoresizingMaskIntoConstraints = false

        showIgnoredCheck.target = self
        showIgnoredCheck.action = #selector(toggleShowIgnored(_:))
        showIgnoredCheck.font = NSFont.systemFont(ofSize: 12)
        showIgnoredCheck.translatesAutoresizingMaskIntoConstraints = false

        // 主应用列表
        let pendingCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("PendingAppCol"))
        pendingCol.resizingMask = .autoresizingMask
        pendingTableView.addTableColumn(pendingCol)
        pendingTableView.headerView = nil
        pendingTableView.rowHeight = 50
        pendingTableView.usesAlternatingRowBackgroundColors = true
        pendingTableView.selectionHighlightStyle = .none
        pendingTableView.dataSource = self
        pendingTableView.delegate = self

        pendingScrollView.documentView = pendingTableView
        pendingScrollView.hasVerticalScroller = true
        pendingScrollView.borderType = .bezelBorder
        pendingScrollView.translatesAutoresizingMaskIntoConstraints = false

        // 失效链接清理区
        brokenHeaderLabel.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        brokenHeaderLabel.textColor = .systemOrange
        brokenHeaderLabel.translatesAutoresizingMaskIntoConstraints = false

        let brokenCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("BrokenLinkCol"))
        brokenCol.resizingMask = .autoresizingMask
        brokenTableView.addTableColumn(brokenCol)
        brokenTableView.headerView = nil
        brokenTableView.rowHeight = 28
        brokenTableView.selectionHighlightStyle = .none
        brokenTableView.dataSource = self
        brokenTableView.delegate = self

        brokenScrollView.documentView = brokenTableView
        brokenScrollView.hasVerticalScroller = true
        brokenScrollView.borderType = .bezelBorder
        brokenScrollView.translatesAutoresizingMaskIntoConstraints = false

        // 空状态视图
        emptyContainer.translatesAutoresizingMaskIntoConstraints = false
        let checkImage = NSImageView()
        checkImage.translatesAutoresizingMaskIntoConstraints = false
        if let sym = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: nil) {
            let config = NSImage.SymbolConfiguration(pointSize: 44, weight: .regular)
            checkImage.image = sym.withSymbolConfiguration(config)
            checkImage.contentTintColor = .systemGreen
        }
        emptyTitleLabel.font = NSFont.systemFont(ofSize: 16, weight: .semibold)
        emptyTitleLabel.alignment = .center
        emptyTitleLabel.translatesAutoresizingMaskIntoConstraints = false

        emptySubtitleLabel.font = NSFont.systemFont(ofSize: 12)
        emptySubtitleLabel.textColor = .secondaryLabelColor
        emptySubtitleLabel.alignment = .center
        emptySubtitleLabel.translatesAutoresizingMaskIntoConstraints = false

        emptyContainer.addSubview(checkImage)
        emptyContainer.addSubview(emptyTitleLabel)
        emptyContainer.addSubview(emptySubtitleLabel)
        NSLayoutConstraint.activate([
            checkImage.centerXAnchor.constraint(equalTo: emptyContainer.centerXAnchor),
            checkImage.topAnchor.constraint(equalTo: emptyContainer.topAnchor),
            emptyTitleLabel.topAnchor.constraint(equalTo: checkImage.bottomAnchor, constant: 10),
            emptyTitleLabel.centerXAnchor.constraint(equalTo: emptyContainer.centerXAnchor),
            emptySubtitleLabel.topAnchor.constraint(equalTo: emptyTitleLabel.bottomAnchor, constant: 6),
            emptySubtitleLabel.centerXAnchor.constraint(equalTo: emptyContainer.centerXAnchor),
            emptySubtitleLabel.bottomAnchor.constraint(equalTo: emptyContainer.bottomAnchor)
        ])

        // 底部按钮栏
        rescanButton.bezelStyle = .rounded
        rescanButton.target = self
        rescanButton.action = #selector(rescanClicked(_:))
        rescanButton.translatesAutoresizingMaskIntoConstraints = false

        openFolderButton.bezelStyle = .rounded
        openFolderButton.target = self
        openFolderButton.action = #selector(openFolderClicked(_:))
        openFolderButton.translatesAutoresizingMaskIntoConstraints = false

        closeButton.bezelStyle = .rounded
        closeButton.target = self
        closeButton.action = #selector(closeClicked(_:))
        closeButton.keyEquivalent = "\u{1b}"
        closeButton.translatesAutoresizingMaskIntoConstraints = false

        applyButton.bezelStyle = .rounded
        applyButton.target = self
        applyButton.action = #selector(applyClicked(_:))
        applyButton.keyEquivalent = "\r"
        applyButton.translatesAutoresizingMaskIntoConstraints = false

        contentView.addSubview(summaryLabel)
        contentView.addSubview(showIgnoredCheck)
        contentView.addSubview(pendingScrollView)
        contentView.addSubview(emptyContainer)
        contentView.addSubview(brokenHeaderLabel)
        contentView.addSubview(brokenScrollView)
        contentView.addSubview(rescanButton)
        contentView.addSubview(openFolderButton)
        contentView.addSubview(closeButton)
        contentView.addSubview(applyButton)

        brokenHeightConstraint = brokenScrollView.heightAnchor.constraint(equalToConstant: 0)

        NSLayoutConstraint.activate([
            summaryLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 16),
            summaryLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 18),

            showIgnoredCheck.centerYAnchor.constraint(equalTo: summaryLabel.centerYAnchor),
            showIgnoredCheck.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -18),
            showIgnoredCheck.leadingAnchor.constraint(greaterThanOrEqualTo: summaryLabel.trailingAnchor, constant: 12),

            pendingScrollView.topAnchor.constraint(equalTo: summaryLabel.bottomAnchor, constant: 12),
            pendingScrollView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 18),
            pendingScrollView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -18),

            emptyContainer.centerXAnchor.constraint(equalTo: pendingScrollView.centerXAnchor),
            emptyContainer.centerYAnchor.constraint(equalTo: pendingScrollView.centerYAnchor),

            brokenHeaderLabel.topAnchor.constraint(equalTo: pendingScrollView.bottomAnchor, constant: 10),
            brokenHeaderLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 18),
            brokenHeaderLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -18),

            brokenScrollView.topAnchor.constraint(equalTo: brokenHeaderLabel.bottomAnchor, constant: 6),
            brokenScrollView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 18),
            brokenScrollView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -18),
            brokenHeightConstraint,

            rescanButton.topAnchor.constraint(equalTo: brokenScrollView.bottomAnchor, constant: 14),
            rescanButton.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 18),
            rescanButton.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -16),

            openFolderButton.centerYAnchor.constraint(equalTo: rescanButton.centerYAnchor),
            openFolderButton.leadingAnchor.constraint(equalTo: rescanButton.trailingAnchor, constant: 8),

            applyButton.centerYAnchor.constraint(equalTo: rescanButton.centerYAnchor),
            applyButton.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -18),

            closeButton.centerYAnchor.constraint(equalTo: rescanButton.centerYAnchor),
            closeButton.trailingAnchor.constraint(equalTo: applyButton.leadingAnchor, constant: -8)
        ])
    }

    func reloadData() {
        let res = engine.scan()
        self.scanResult = res
        self.brokenItems = res.brokenLinks
        self.displayItems = res.pendingItems + (showIgnored ? res.ignoredItems : [])

        showIgnoredCheck.title = "显示已忽略 (\(res.ignoredItems.count))"
        showIgnoredCheck.isEnabled = !res.ignoredItems.isEmpty || showIgnored

        if res.categories.isEmpty {
            summaryLabel.stringValue = "未找到分类目录：\(res.rootDir)"
        } else {
            summaryLabel.stringValue = "待整理 \(res.pendingItems.count) 个新应用 | 失效链接 \(res.brokenLinks.count) 个 | 已管理 \(res.managedCount) 项"
        }

        let hasPending = !displayItems.isEmpty
        pendingScrollView.isHidden = false
        emptyContainer.isHidden = hasPending
        if !hasPending {
            emptySubtitleLabel.stringValue = "当前共 \(res.categories.count) 个分类文件夹，已管理 \(res.managedCount) 个应用链接"
        }

        if res.brokenLinks.isEmpty {
            brokenHeaderLabel.isHidden = true
            brokenScrollView.isHidden = true
            brokenHeightConstraint.constant = 0
        } else {
            brokenHeaderLabel.isHidden = false
            brokenScrollView.isHidden = false
            brokenHeaderLabel.stringValue = "检测到 \(res.brokenLinks.count) 个失效软链接（源应用可能已卸载，建议清理）"
            brokenHeightConstraint.constant = CGFloat(min(res.brokenLinks.count * 28 + 8, 120))
        }

        pendingTableView.reloadData()
        brokenTableView.reloadData()
        updateApplyButtonState()
    }

    private func updateApplyButtonState() {
        let checkedApps = displayItems.filter { $0.isSelected }.count
        let checkedBroken = brokenItems.filter { $0.isSelected }.count
        let total = checkedApps + checkedBroken
        applyButton.isEnabled = total > 0
        applyButton.title = total > 0 ? "一键整理 (\(total))" : "一键整理"
    }

    // MARK: - 交互事件

    @objc private func toggleShowIgnored(_ sender: NSButton) {
        showIgnored = (sender.state == .on)
        reloadData()
    }

    @objc private func rescanClicked(_ sender: Any?) {
        reloadData()
    }

    @objc private func openFolderClicked(_ sender: Any?) {
        NSWorkspace.shared.open(URL(fileURLWithPath: engine.rootDir))
    }

    @objc private func closeClicked(_ sender: Any?) {
        window?.close()
    }

    @objc private func applyClicked(_ sender: Any?) {
        let report = engine.apply(items: displayItems, brokenLinks: brokenItems)
        reloadData()

        let alert = NSAlert()
        alert.messageText = report.errors.isEmpty ? "应用分类整理完成" : "整理完成（部分项遇到错误）"
        var lines: [String] = []
        if !report.createdLinks.isEmpty {
            let detail = report.createdLinks.map { "  - \($0.appName) -> \($0.category)" }.joined(separator: "\n")
            lines.append("已创建 \(report.createdLinks.count) 个分类链接：\n\(detail)")
        }
        if !report.removedBrokenLinks.isEmpty {
            lines.append("已清理 \(report.removedBrokenLinks.count) 个失效链接")
        }
        if !report.ignoredApps.isEmpty {
            lines.append("已永久忽略 \(report.ignoredApps.count) 个应用")
        }
        if !report.skippedItems.isEmpty {
            let detail = report.skippedItems.map { "  - \($0.name)（\($0.reason)）" }.joined(separator: "\n")
            lines.append("已跳过 \(report.skippedItems.count) 项：\n\(detail)")
        }
        if !report.errors.isEmpty {
            lines.append("错误信息：\n" + report.errors.joined(separator: "\n"))
        }
        if lines.isEmpty {
            lines.append("未执行任何更改。")
        }
        alert.informativeText = lines.joined(separator: "\n\n")
        alert.alertStyle = report.errors.isEmpty ? .informational : .warning
        alert.addButton(withTitle: "好")

        if let win = window {
            alert.beginSheetModal(for: win)
        } else {
            alert.runModal()
        }
    }

    @objc private func pendingCheckChanged(_ sender: NSButton) {
        let row = sender.tag
        guard row >= 0 && row < displayItems.count else { return }
        displayItems[row].isSelected = (sender.state == .on)
        updateApplyButtonState()
    }

    @objc private func categoryPopupChanged(_ sender: NSPopUpButton) {
        let row = sender.tag
        guard row >= 0 && row < displayItems.count else { return }
        guard let title = sender.selectedItem?.title else { return }

        if title == OrganizerEngine.ignoreOptionTitle {
            displayItems[row].markIgnored = true
        } else {
            displayItems[row].markIgnored = false
            displayItems[row].selectedCategory = title
        }
        displayItems[row].isSelected = true
        pendingTableView.reloadData(forRowIndexes: IndexSet(integer: row), columnIndexes: IndexSet(integer: 0))
        updateApplyButtonState()
    }

    @objc private func brokenCheckChanged(_ sender: NSButton) {
        let row = sender.tag
        guard row >= 0 && row < brokenItems.count else { return }
        brokenItems[row].isSelected = (sender.state == .on)
        updateApplyButtonState()
    }

    // MARK: - NSTableViewDataSource & NSTableViewDelegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        if tableView === pendingTableView {
            return displayItems.count
        }
        return brokenItems.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        if tableView === pendingTableView {
            let item = displayItems[row]
            let id = NSUserInterfaceItemIdentifier("PendingAppCell")
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? PendingAppCellView)
                ?? PendingAppCellView(frame: .zero)
            cell.identifier = id

            cell.checkBox.tag = row
            cell.checkBox.state = item.isSelected ? .on : .off
            cell.checkBox.target = self
            cell.checkBox.action = #selector(pendingCheckChanged(_:))

            cell.iconView.image = NSWorkspace.shared.icon(forFile: item.url.path)

            if item.isCurrentlyIgnored {
                cell.titleLabel.stringValue = "\(item.name) [已忽略]"
            } else {
                cell.titleLabel.stringValue = item.name
            }

            let shortPath = item.url.path.replacingOccurrences(
                of: FileManager.default.homeDirectoryForCurrentUser.path,
                with: "~"
            )
            cell.subtitleLabel.stringValue = "\(shortPath)  |  推荐依据：\(item.reason)"

            cell.categoryPopup.removeAllItems()
            if let cats = scanResult?.categories {
                cell.categoryPopup.addItems(withTitles: cats)
            }
            cell.categoryPopup.menu?.addItem(NSMenuItem.separator())
            cell.categoryPopup.addItem(withTitle: OrganizerEngine.ignoreOptionTitle)
            cell.categoryPopup.tag = row
            cell.categoryPopup.target = self
            cell.categoryPopup.action = #selector(categoryPopupChanged(_:))

            if item.markIgnored {
                cell.categoryPopup.selectItem(withTitle: OrganizerEngine.ignoreOptionTitle)
            } else {
                cell.categoryPopup.selectItem(withTitle: item.selectedCategory)
            }
            return cell
        } else {
            let broken = brokenItems[row]
            let id = NSUserInterfaceItemIdentifier("BrokenLinkCell")
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? BrokenLinkCellView)
                ?? BrokenLinkCellView(frame: .zero)
            cell.identifier = id

            cell.checkBox.tag = row
            cell.checkBox.state = broken.isSelected ? .on : .off
            cell.checkBox.target = self
            cell.checkBox.action = #selector(brokenCheckChanged(_:))
            cell.titleLabel.stringValue = "[\(broken.category)] \(broken.name)  ->  \(broken.targetPath)（已失效）"
            return cell
        }
    }
}

// MARK: - 应用代理

final class AppDelegate: NSObject, NSApplicationDelegate {
    let engine = OrganizerEngine()
    var windowController: MainWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMainMenu()
        if windowController == nil {
            windowController = MainWindowController(engine: engine)
        }
        windowController?.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return true
    }

    /// 支持把 .app 直接拖到桌面图标上打开整理
    func application(_ application: NSApplication, open urls: [URL]) {
        let appURLs = urls.filter { $0.lastPathComponent.lowercased().hasSuffix(".app") }
        if !appURLs.isEmpty {
            engine.extraAppURLs.append(contentsOf: appURLs)
            windowController?.reloadData()
        }
        windowController?.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)

        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "关于 应用分类整理", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        appMenu.addItem(withTitle: "退出 应用分类整理", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu

        NSApp.mainMenu = mainMenu
    }
}

// MARK: - CLI 入口（用于无界面自检与自动化测试）

func parseCLIAndRunIfNeeded() -> Bool {
    let args = CommandLine.arguments
    let isDryRun = args.contains("--dry-run")
    let isApplyAll = args.contains("--apply-all")
    guard isDryRun || isApplyAll else { return false }

    func argValue(for flag: String) -> String? {
        guard let idx = args.firstIndex(of: flag), idx + 1 < args.count else { return nil }
        return args[idx + 1]
    }

    let rootDir = argValue(for: "--root") ?? "/Applications/应用分类"
    let sources = argValue(for: "--sources")?.split(separator: ",").map(String.init)
    let configPath = argValue(for: "--config")

    let engine = OrganizerEngine(rootDir: rootDir, sourceDirs: sources, ignoredConfigPath: configPath)
    let scan = engine.scan()

    if isDryRun {
        let payload: [String: Any] = [
            "rootDir": scan.rootDir,
            "categories": scan.categories,
            "managedCount": scan.managedCount,
            "pending": scan.pendingItems.map { [
                "name": $0.name,
                "path": $0.url.path,
                "bundleId": $0.bundleId,
                "recommendedCategory": $0.recommendedCategory,
                "reason": $0.reason
            ] },
            "ignored": scan.ignoredItems.map { $0.url.path },
            "brokenLinks": scan.brokenLinks.map { [
                "category": $0.category,
                "name": $0.name,
                "linkPath": $0.linkPath,
                "targetPath": $0.targetPath
            ] }
        ]
        if let jsonData = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]),
           let jsonStr = String(data: jsonData, encoding: .utf8) {
            print(jsonStr)
        }
        return true
    }

    if isApplyAll {
        let report = engine.apply(items: scan.pendingItems, brokenLinks: scan.brokenLinks)
        let payload: [String: Any] = [
            "created": report.createdLinks.map { ["name": $0.appName, "category": $0.category] },
            "removedBroken": report.removedBrokenLinks.map { ["name": $0.name, "category": $0.category] },
            "skipped": report.skippedItems.map { ["name": $0.name, "reason": $0.reason] },
            "errors": report.errors
        ]
        if let jsonData = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]),
           let jsonStr = String(data: jsonData, encoding: .utf8) {
            print(jsonStr)
        }
        if !report.errors.isEmpty {
            exit(1)
        }
        return true
    }

    return false
}

// MARK: - 程序入口

if parseCLIAndRunIfNeeded() {
    exit(0)
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
