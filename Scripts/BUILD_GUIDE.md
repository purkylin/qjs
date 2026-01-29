# QuickJS XCFramework 构建指南

为 Apple 平台（iOS、macOS、tvOS）构建 QuickJS 静态库。

## 前置要求

- macOS (Apple Silicon)
- Xcode 15+
- CMake (`brew install cmake`)

## 构建步骤

### 1. 克隆 QuickJS

```bash
git clone https://github.com/nickyc975/quickjs.git
cd quickjs
```

### 2. 创建 module.modulemap

```bash
cat > module.modulemap << 'EOF'
module QuickJS {
    header "quickjs.h"
    export *
}
EOF
```

### 3. 创建构建脚本

将 `build_xcframework.sh` 放入项目根目录（见下方完整脚本）。

### 4. 执行构建

```bash
chmod +x build_xcframework.sh
./build_xcframework.sh
```

构建完成后生成 `QuickJS.xcframework`。

## 支持的平台

| 平台 | 架构 | 最低版本 |
|------|------|----------|
| iOS | arm64 | 17.0 |
| iOS Simulator | arm64 | 17.0 |
| macOS | arm64 | 14.0 |
| tvOS | arm64 | 17.0 |
| tvOS Simulator | arm64 | 17.0 |

## 使用方法

1. 将 `QuickJS.xcframework` 拖入 Xcode 项目
2. 设置 **Do Not Embed**（静态库）
3. Swift 中使用：`import QuickJS`

## 注意事项

- **libc 已禁用**：避免使用 `execve`、`fork` 等 API，确保 App Store 审核通过
- **仅 arm64**：不支持 Intel Mac 模拟器（x86_64）
- 需自行实现 `console.log` 等功能

## 文件清单

```
quickjs/
├── build_xcframework.sh   # 构建脚本（必需）
├── module.modulemap       # Swift 模块映射（必需）
└── QuickJS.xcframework/   # 构建产物
```
