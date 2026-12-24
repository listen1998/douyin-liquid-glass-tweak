# Douyin Liquid Glass

为抖音带来 iOS 26 液态玻璃风格的悬浮底部导航栏。

## 功能

- 原生液态玻璃底栏，自动适配深色/浅色模式
- 首页、朋友/商城、发布、消息、我，功能与原版一致
- 长按首页、朋友等标签，弹出原版菜单
- 底栏文字跟随系统语言
- 进入详情页自动隐藏，返回自动恢复

## 使用

### 编译

需要 macOS + Xcode：

```bash
make
```

产物为 `dist/DouyinLiquidGlass.dylib`。

### 安装

将 `DouyinLiquidGlass.dylib` 注入抖音 IPA 后签名安装即可，打开抖音底栏即为液态玻璃样式。

## 要求

- iOS 26+
- 抖音 arm64 版本
