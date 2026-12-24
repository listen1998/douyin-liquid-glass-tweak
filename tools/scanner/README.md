# ViewScanner

独立的视图层级扫描工具 dylib，与液态玻璃插件解耦，可注入任意 App 复用。

- 构建：`sh tools/scanner/build.sh`（需 macOS + Xcode），产物 `dist/ViewScanner.dylib`
- 使用：注入目标 App 后三指长按 0.8 秒，生成完整报告/精简快照并复制
- 与插件的开关/主题通过 NSUserDefaults 键 `com.dlg.enabled` / `com.dlg.themeMode` 共享，插件周期同步自动生效
