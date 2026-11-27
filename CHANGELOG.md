# 更新日志（Changelog）

## [v1.0.0] - 2026-11-27

### 新增特性
- 发布原生 Swift + AppKit 桌面应用 `应用分类整理.app`，支持 macOS 13.0 及以上系统。
- 支持多目录自动扫描（`/Applications`、`~/Applications`、`~/Applications/Chrome Apps.localized`），自动跳过已分类应用与多重软链接应用（如 `Safari.app`）。
- 动态读取 `/Applications/应用分类/` 下的全部子目录，并结合应用名、`CFBundleIdentifier` 与 `LSApplicationCategoryType` 智能推荐目标分类。
- 支持界面手动改选分类、永久忽略列表（保存至 `~/.config/app-category-organizer/ignored.json`）及随时恢复已忽略项。
- 支持检测并一键清理分类目录中的失效软链接。
- 支持将任意 `.app` 拖拽到应用图标上立即加入整理，并提供 `--dry-run` / `--apply-all` 命令行参数用于自动化检查。
