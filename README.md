# Douyin Liquid Glass Tweak（iOS 26+）

面向 iOS 26+ 的零外部依赖动态库工程（`arm64`、`DouyinLiquidGlass.dylib`），仅链接系统框架（`Foundation`、`UIKit`、`CoreGraphics`、`QuartzCore`），目标是使用原生 `UITabBar` / `UIGlassEffect` 优化抖音底部导航栏视觉效果。

当前处于 **Step 1：一次性视图结构侦察阶段**（不包含任何猜测性 Hook），定版后会移除 `ScoutOverlay.{h,m}` 与 `build-flex.yml`，只保留精简核心功能。

## 目录结构

```text
.
├── Makefile                         # macOS 本地构建 / IPA 检查入口
├── scripts/
│   ├── build.sh                     # clang 编译 arm64 .dylib + strip + 零依赖校验
│   └── inspect_ipa.sh               # 检查 Info.plist (含 UIDesignRequiresCompatibility)、SDK 与 .appex
├── src/
│   ├── SwizzleHelper.{h,m}          # 安全的纯 ObjC Method Swizzling 封装
│   ├── ScoutOverlay.{h,m}           # 一次性侦察面板（定版后删除）
│   └── Tweak.m                      # __attribute__((constructor)) 入口
└── .github/workflows/
    ├── build-dylib.yml              # 自动编译 DouyinLiquidGlass.dylib
    └── build-flex.yml               # 可选手动构建 FLEX.dylib
```

## 快速上手（一次性拿齐底栏信息）

1. **下载产物**：在 GitHub Actions 的 **Build dylib** 中下载 `DouyinLiquidGlass-dylib`（也可顺手手动运行 `Build FLEX dylib` 下载 `FLEX.dylib` 一起装）。
2. **检查 `Info.plist`（可选）**：
   ```bash
   make inspect IPA=/path/to/app.ipa
   ```
   重点看 `UIDesignRequiresCompatibility` 是否为 `YES`。
3. **注入主二进制并安装**（不要注入 `.appex` 插件扩展）。
4. **采集完整侦察报告**：
   - 打开 App，等待顶部绿色提示条出现；
   - **三指长按 0.8 秒** → **「一键扫描底栏并生成完整报告」** → **「复制报告」**发回即可。
   - 一次导出包含：`Info.plist` 与 `UIGlassEffect` 状态、全部底部栏候选类名、父级/同级视图与 `bottomConstraints`、`5` 层子视图树（含文字/图标尺寸/圆角/`UIControl` 与手势回调名）以及筛选后的类属性/方法列表。
   - 若首页（深色视频流）与「消息 / 我」（浅色页面）底栏样式不同，请分别在两种页面各导出一次。
