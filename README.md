# UsageGlass Next

在 Mac 菜单栏和桌面查看 Codex 的 5 小时与每周剩余额度、重置时间和最近同步状态。应用默认在后台运行，浮动面板按需显示。

## 构建与运行

需要 macOS 26、Xcode 26、可执行的 `/usr/bin/python3`，以及已登录的 Codex CLI。

1. 打开 `UsageGlass.xcodeproj`，选择 UsageGlass scheme。主应用和 Widget 扩展使用同一开发团队签名。
2. 如果更换开发团队，请同步修改两个 target 的签名、Bundle ID，以及两个 entitlements 和 `Sources/UsageGlass/Model.swift` 中的 App Group 标识。
3. 在 Xcode 中运行。点击菜单栏柱状图进入用量概览，在桌面编辑小组件时搜索 Codex Usage。若找不到 CLI，在概览中填写可执行文件路径。

## 使用

- ⌘1 打开用量概览，⌘4 查看 Token 活动，⌘R 刷新。
- ⌘2 显示浮动面板，⌘3 隐藏面板。拖动面板可调整位置。
- 支持跟随系统、浅色和深色。后台刷新间隔可选 5、15、30、60 分钟。桌面刷新由 macOS 调度。
- 手动使用重置机会会消耗账户权益，应用会先请求确认。

## 数据与隐私

`scripts/fetch_usage.py` 通过本机 Codex app-server 获取额度和账户资料。Token 图按本机保留的会话日志统计，可能包含不同账号，无法代表完整云端历史。邮箱仅供资料弹窗使用。用量快照和小组件读取状态保存在 App Group 容器内。

`Sources/UsageGlass` 包含主应用和共享视图，`Widget` 包含 WidgetKit 扩展。Codex 图标来自本机应用资源，相关标志权利归原权利人所有。

## 验证

在仓库根目录运行以下命令。无签名构建仅用于检查编译。

```sh
python3 -m unittest discover -s Tests
xcodebuild -project UsageGlass.xcodeproj -target UsageGlass -configuration Release CODE_SIGNING_ALLOWED=NO build
```

## 偏好设置与后台行为

按 ⌘, 打开偏好设置。菜单栏默认显示 5 小时剩余百分比，也可选择每周、双额度（5 小时在前）或仅图标。额度提醒默认关闭，首次打开时需允许 macOS 通知。两个周期分别在剩余 20% 和 10% 时提醒，阈值可调。回升至第一档以上时发送恢复通知。

Mac 唤醒时如数据过期或上次同步失败，将补刷新。同步失败分别等待 15 秒和 60 秒重试，重试只读取额度，绝不重发额度重置操作。

本机 Token 增量索引在 `~/Library/Caches/local.usageglass.next/activity-v1.json`。索引保存文件指纹、读取位置、时间和计数，不保存对话正文。删除缓存后下次全量重建。

运行 Swift 策略测试可使用以下命令。

```sh
swiftc Sources/UsageGlass/Model.swift Tests/PolicyTests.swift -o .build-policy-test && ./.build-policy-test && rm .build-policy-test
```
