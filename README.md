# 应用分类整理（App Category Organizer）

一个轻量的原生 macOS 桌面应用（Swift + AppKit），用于自动扫描新安装的应用程序，并在 `/Applications/应用分类` 下快速创建软链接，方便搭配程序坞（Dock）文件夹进行分类管理。

## 核心特性
- **多源自动扫描**：自动扫描 `/Applications`、`~/Applications` 与 `~/Applications/Chrome Apps.localized` 中的 `.app`；可穿透 `Safari.app` 等多重系统软链接，避免重复误报。
- **动态分类与智能推荐**：自动读取 `/Applications/应用分类/` 下的全部分类子目录，结合应用名称、`CFBundleIdentifier` 与系统分类标签（`LSApplicationCategoryType`）自动推荐归属分类，也支持在窗口中逐项调整。
- **失效软链接清理**：当原应用卸载或移动后，自动检测分类文件夹内的失效软链接并支持一键清理。
- **永久忽略列表**：对于不想纳入分类的应用，可在下拉菜单选择 `永久忽略此应用`（持久化保存于 `~/.config/app-category-organizer/ignored.json`），随时可勾选界面右上角 `显示已忽略` 恢复。
- **拖拽即整理**：可将磁盘中任意位置的 `.app` 直接拖到 `应用分类整理.app` 图标上加入待整理列表。
- **命令行支持**：内置 `--dry-run`（只读预览）与 `--apply-all`（批处理）参数，便于脚本检查或测试。

---

## 快速安装

### 方式一：下载预编译版本（推荐）
1. 前往本仓库 [Releases](https://github.com/flyexwu/app-category-organizer/releases) 页面下载 `AppCategoryOrganizer-v1.0.0-macOS.zip`（建议同步核对 `SHA256SUMS.txt`）。
2. 解压得到 `应用分类整理.app`，拖放到桌面（Desktop）或 `/Applications` 目录即可使用。
3. 本工具为本地 Ad-hoc 签名；若首次打开遇到 macOS 安全拦截提示（Gatekeeper），可执行以下命令移除隔离属性后再双击打开：
   ```bash
   xattr -cr ~/Desktop/应用分类整理.app
   ```

### 方式二：从源码编译
环境要求：macOS 13.0+，已安装 Xcode Command Line Tools（提供 `swiftc`）。

```bash
git clone https://github.com/flyexwu/app-category-organizer.git
cd app-category-organizer
chmod +x build.sh
./build.sh
```
编译产物位于 `./build/应用分类整理.app`，可直接复制到桌面或应用程序目录。

---

## 使用方式

### 1. 桌面双击整理
1. 确保 `/Applications/应用分类/` 下已建立好您的分类文件夹（例如 `01-AI与开发`、`02-浏览器与下载`、`03-通讯与社交` 等；程序会动态识别全部子目录）。
2. 双击打开 `应用分类整理.app`，核对新增应用与推荐分类。
3. 按需修改右侧分类下拉框或勾选状态，点击右下角 **一键整理**（或按 `Return` 回车键）完成创建。
4. 将 `/Applications/应用分类` 拖入程序坞（Dock）右侧即可随时展开分类启动器。

### 2. 绑定全局键盘快捷键（通过 macOS 快捷指令 Shortcuts）
1. 打开系统自带的 **快捷指令 (Shortcuts)** 应用，点击 `+` 新建快捷指令并命名为 `应用分类整理`。
2. 在动作库搜索 **打开 App (Open App)**，添加到编辑区并选择 `应用分类整理.app`。
3. 点击右侧边栏 **详细信息 (Details / `i` 图标)** → **添加键盘快捷键 (Add Keyboard Shortcut)**，按下习惯的组合键（如 `⌃⌥⌘O`）即可在任意界面呼出。

### 3. 命令行参数
```bash
# 只读扫描当前环境并输出 JSON（不修改任何文件）
./build/应用分类整理.app/Contents/MacOS/AppCategoryOrganizer --dry-run

# 指定自定义分类根目录、源目录与忽略配置文件
./build/应用分类整理.app/Contents/MacOS/AppCategoryOrganizer \
  --dry-run \
  --root "/Applications/应用分类" \
  --sources "/Applications,~/Applications" \
  --config "~/.config/app-category-organizer/ignored.json"
```

---

## 开源协议
本项目采用 [MIT License](LICENSE) 开源。
