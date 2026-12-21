# PixSnap 技术文档

本文说明 PixSnap 的技术选型、模块划分、关键流程、数据格式和工程约定。产品功能见 [PRODUCT.md](PRODUCT.md)，构建发布见 [DEVELOPMENT.md](DEVELOPMENT.md)。

## 1. 技术栈

| 方面 | 选型 |
| --- | --- |
| 语言 / 工具链 | Swift 6 工具链，语言模式 Swift 5（`swiftLanguageModes: [.v5]`），Swift Package Manager |
| 最低系统 | macOS 14（部分功能 macOS 15） |
| UI | AppKit 为主（窗口、浮层、自绘视图、Core Animation 图层）；设置窗口用 SwiftUI |
| 截图 / 录屏 | ScreenCaptureKit（`SCScreenshotManager` 截图，`SCStream` 录屏） |
| 编码 | AVFoundation（`AVAssetWriter` H.264 + AAC）、ImageIO（HEIC / PNG / JPEG / GIF） |
| 绘制 | Core Graphics（标注、翻译贴字、教程配图）、Core Image（美化背景、录屏逐帧精修） |
| 文字 | Vision（文字识别）、VisionKit `ImageAnalysisOverlayView`（实况文本）、NaturalLanguage（分词）、Translation（macOS 15 本机翻译） |
| 存储 | SQLite3（系统自带 C 接口）+ 文件；偏好设置用 `UserDefaults` |
| 全局快捷键 | Carbon `RegisterEventHotKey`（不需要辅助功能权限） |
| 第三方依赖 | 无 |

## 2. 模块分层

```
┌──────────────────────────────────────────────────────────────┐
│ PixSnap（可执行目标，AppKit）                                   │
│ 菜单栏 · 快捷键 · 截图/录屏 · 浮动截图 · 编辑器 · 晾衣架 · 精修 … │
└───────────────┬───────────────────────────┬──────────────────┘
                │                           │
┌───────────────▼──────────────┐            │
│ PixSnapRender（macOS 绘制）    │            │
│ Core Graphics / Core Image    │            │
└───────────────┬──────────────┘            │
                │                           │
┌───────────────▼───────────────────────────▼──────────────────┐
│ PixSnapCore（纯逻辑，无 AppKit）                                 │
│ 几何 · 数据模型 · 撤销重做 · 历史数据库 · 拼接算法 · 时间线 · 计划 │
└──────────────────────────────────────────────────────────────┘
```

| 目标 | 职责 | 约束 |
| --- | --- | --- |
| `PixSnapCore` | 与平台无关的逻辑和数据模型 | 不依赖 AppKit，只用 Foundation（个别文件条件引入 CoreGraphics / SQLite3），为将来的 Windows 版保留可移植性；单元测试覆盖最全 |
| `PixSnapRender` | 把 Core 的模型画出来 | 只依赖 Core；编辑器画布和导出图片共用同一套绘制代码，保证所见即所得 |
| `PixSnap` | macOS 应用本体 | 窗口、事件、系统框架集成 |
| `PixSnapCoreTests` / `PixSnapRenderTests` / `PixSnapTests` | XCTest 单元测试 | 渲染测试直接比对像素；`PixSnapTests` 测选区、操作栏、菜单和精修的状态与控件，不能碰 `HistoryLibrary.shared`（那是运行者自己的截图历史） |

依赖方向严格单向：`PixSnap → PixSnapRender → PixSnapCore`。新增可测试的逻辑优先放进 Core。三个模块都打开了严格并发检查（`StrictConcurrency`），新代码不应带来并发警告。

## 3. 目录与文件职责

### 3.1 `Sources/PixSnapCore`

| 文件 | 内容 |
| --- | --- |
| `ScreenGeometry.swift` | 多屏全局坐标（AppKit 左下原点）与 CG 坐标换算、按光标排序屏幕、可达性判断 |
| `SelectionGeometry.swift` | 选区：视图点（左下原点）↔ 图像像素（左上原点） |
| `NotchGeometry.swift` | 刘海矩形、把手位置/大小、悬停放大区域 |
| `NotchConflict.swift` | 已知刘海类应用的 bundle ID 列表与冲突判断 |
| `Annotation.swift` / `AnnotationDocument.swift` | 标注模型（形状、颜色、样式）与文档（含裁剪区域） |
| `EditHistory.swift` | 基于快照的撤销 / 重做 |
| `CaptureAction.swift` / `Shortcut.swift` | 截图方式枚举、默认快捷键、平台无关的修饰键 |
| `CaptureFileNamer.swift` | 保存文件命名与重名处理 |
| `FileReplacement.swift` | 先写临时文件、成功后再替换目标；导出和保存失败时不动原来的文件 |
| `LaunchArguments.swift` | 解析命令行参数 |
| `HistoryDatabase.swift` | 历史索引（SQLite），见 §6.1 |
| `HistoryGrouping.swift` / `ClotheslineLayout.swift` / `FilmStrip.swift` | 晾衣架按天分绳、照片尺寸排布、胶片布局 |
| `FloatingLayout.swift` / `FallPath.swift` | 浮动截图与操作栏的位置、缩放档位；照片掉进洗衣篮的轨迹 |
| `RopeStyle.swift` | 绳子粗细、颜色、材质 |
| `ScrollStitcher.swift` | 长截图拼接算法，见 §5.4 |
| `Beautify.swift` | 美化：内容类型判断、推荐样式、用户方案 |
| `BigBangText.swift` | 大爆炸分词结果与拼回原文的空格规则 |
| `Translate.swift` | 识别行合并成段落、译文排布 |
| `ReadingOrder.swift` | 识别出的文字按行、从左到右排序 |
| `PixelColor.swift` | 像素坐标与颜色字符串 |
| `RecordingTimeline.swift` | 录屏时间线、`ZoomPlan`（跟随放大计划）、`StepGuide`（图文教程步骤） |
| `VideoEdit.swift` | 剪掉 / 加速片段，原始时间 ↔ 成片时间双向换算 |
| `StudioProject.swift` | 精修工程（剪辑、关闭的放大、打码框）及剪辑后的时间平移 |
| `ExportPreset.swift` | 导出档位的尺寸和码率计算（含微信 25 MB 限制） |
| `GIFPlan.swift` | GIF 取帧时刻、尺寸和每帧时长 |
| `KeyNoise.swift` | 去键盘声：按键时间 → 麦克风压低区间 |
| `Keystroke.swift` | 按键显示文本（只显示快捷键和特殊键） |
| `Update.swift` | 版本号比较、`latest.json` 模型 |

### 3.2 `Sources/PixSnapRender`

| 文件 | 内容 |
| --- | --- |
| `AnnotationRenderer.swift` | 标注绘制（编辑器与导出共用） |
| `Beautifier.swift` | 美化成图：背景、边距、圆角、阴影、窗口/手机外框 |
| `WindowBackdrop.swift` | 窗口截图的阴影和背景 |
| `MagnifierRenderer.swift` | 选区放大镜 |
| `TranslationOverlay.swift` | 用原背景色抹掉原文并写入译文 |
| `RecordingFinisher.swift` | 精修逐帧绘制（Core Image）：放大裁切、点击涟漪、光晕、按键字幕、马赛克、背景 |
| `GuideRenderer.swift` | 图文教程配图与长图拼接 |

### 3.3 `Sources/PixSnap`

| 路径 | 内容 |
| --- | --- |
| `main.swift` / `AppDelegate.swift` | 启动（accessory 模式，无 Dock 图标）、菜单栏；退出前先停下并保存正在进行的录屏、等历史写完 |
| `DevelopmentFlags.swift` | 开发用命令行参数分发（清单见 DEVELOPMENT.md） |
| `JSONFile.swift` | 录屏旁的小 JSON（时间线、精修工程）读写，失败写日志 |
| `HotKey.swift` | Carbon 全局快捷键封装 |
| `CaptureCoordinator.swift` | 各种截图（区域、窗口、全屏、延时、长截图）从选好到留下的流程，录屏交给 `RecordingController`，见 §5.1 |
| `ScreenSelection.swift` | 一次选区：冻结屏幕、逐屏显示选区窗口、把选中的区域或窗口交给发起者 |
| `ScreenCapturer.swift` | ScreenCaptureKit 截屏与预热、显示器列表缓存 |
| `SelectionOverlay.swift` | 每块屏幕一个全屏选区窗口 |
| `WindowDetector.swift` | 枚举可见窗口（用于高亮和截取窗口）；`NSScreen.underMouse` |
| `Floating/` | 浮动截图：`FloatingCaptures`（所有浮动截图和编辑窗口，截图完成后的复制、入历史、浮出）、`FloatingCaptureWindow`（窗口、缩放、钉住、拖出）、`FloatingActionBar`（操作栏和“更多”菜单，统一发出 `FloatingAction`）、`LiveTextSelection`（选取文字）、`FeedbackBadge` |
| `ActionMenuItem.swift` / `DeletionAlert.swift` | 用闭包响应的菜单项；永久删除前的确认框 |
| `CaptureDrag.swift` / `ImageExporter.swift` | 拖出为文件、复制、保存、临时文件清理 |
| `ScrollCapture.swift` | 长截图会话（定时截取、自动滚动、实时预览） |
| `CountdownWindow.swift` | 延时截图倒计时 |
| `BeautifyWindow.swift` | 美化窗口与 `ContentAnalyzer`（内容分析） |
| `BigBangWindow.swift` / `TranslateWindow.swift` | 大爆炸、截图翻译 |
| `PermissionGuide.swift` | 屏幕录制等权限的检查与引导 |
| `CaptureTiming.swift` / `CaptureBenchmark.swift` | 截图耗时打点与基准测试 |
| `Updater.swift` | 自动更新与“软件更新”窗口 |
| `Editor/` | 编辑模式：窗口控制器、画布、工具与每工具记忆的样式 |
| `History/` | `HistoryLibrary`（历史的文件与数据库门面）、`TextRecognizer`、时光胶片 |
| `Notch/` | 刘海把手与窗口（`NotchController` / `NotchWindow`）、绳子的升降翻页搜索（`LinesController`）、洗衣篮（`BasketController`）、晾衣架视图与照片（`ClotheslineView` / `HangingPhotoView` / `PhotoPrint` / `ClipLayer`）、预览、动效、冲突引导 |
| `Recording/` | `RecordingController`（从选好区域到结果窗口、退出前收尾）、录屏设置面板、摄像头小窗、录制会话与 `ScreenRecorder`、`TimelineRecorder`、结果窗口、精修（`StudioWindow` 串起各部分；`StudioState` 是对录屏做的全部修改，`StudioPlayback` 播放，`StudioExporter` / `StudioMedia` 导出，`StudioInspector` / `StudioEditBar` / `StudioExportBar` / 轨道 / 打码是界面，`StudioPreferences` 记住上次的样式）、GIF 导出、图文教程 |
| `Settings/` | `AppSettings`（UserDefaults）、快捷键服务与录制器、设置窗口 |

## 4. 运行模型

- **单进程菜单栏应用**：`LSUIElement = true`，`NSApp.setActivationPolicy(.accessory)`。
- **主线程优先**：UI 相关类型标注 `@MainActor`。重活（图像编码、文字识别、视频导出、拼接）放到 `Task.detached` 或专用队列，结果回主线程。
- **单例服务**：`AppSettings.shared`、`HistoryLibrary.shared`、`ScreenCapturer.shared`、`Updater.shared`。
- **窗口生命周期**：`FloatingCaptures` 持有浮动截图和编辑窗口，`RecordingController` 持有录屏结果窗口，窗口关闭时通过回调移除。
- **非 Sendable 的系统对象**：`CGImage` 等不可变对象通过 `@unchecked Sendable` 包装（如 `SendableImage`）跨任务传递；`HistoryDatabase` 不是线程安全的，只在主线程使用。

## 5. 关键流程

### 5.1 区域截图

```
快捷键(HotKey) ─► CaptureShortcutService ─► AppDelegate.start(action)
   ─► CaptureCoordinator.startCapture ─► ScreenSelection.start
        ├─ ScreenCapturer：先截光标所在屏幕，其余屏幕并行；每到一张立即建 SelectionWindow
        ├─ SelectionWindow：静止画面上拖选 / 单击窗口（WindowDetector）/ 放大镜
        └─ 松手 ─► 裁剪 CGImage ─► (可选)自动美化 ─► 存历史 ─► (可选)自动复制
              ─► FloatingCaptureWindow 浮在原位置并显示操作栏
```

性能要点（目标：快捷键到首帧 ≤ 100 ms）：

- 启动时 `ScreenCapturer.warmUp()` 预取显示器列表并做一次极小截图，避免首截时 ScreenCaptureKit 冷启动。
- 显示器列表（获取约 25 ms）缓存，截图后和显示器变化时后台刷新。
- 光标所在屏幕优先截取、优先显示。
- 每次截图各阶段耗时由 `CaptureTiming` 写入系统日志（子系统 `com.pixsnap.PixSnap`，类别 `performance`）。
- 实测（2026-10-27，双屏）：热启动中位数 146 ms → 63 ms，p90 155 ms → 77 ms，首次 223 ms → 92 ms。

截图期间插拔显示器（`didChangeScreenParametersNotification`）会取消选区；落在已不存在屏幕上的浮动截图被移回主屏中央。

### 5.2 浮动截图与标注

- 标注数据是 `AnnotationDocument`（Core），撤销重做是 `EditHistory<AnnotationDocument>`（快照式）。
- 浮动截图上的快捷标注和编辑模式共享同一份 `EditHistory`，进入/退出编辑模式时原样传递，所以标注始终可编辑。
- 复制、保存、拖出都用 `AnnotationRenderer` 把标注合成到原图上，与屏幕显示一致。
- 拖出时写一个临时 PNG（录屏为 MP4）到 Caches，提供文件 URL 和 PNG 数据两种表示；临时文件一天后清理。
- 隔空投送同样写临时 PNG，再交给 `NSSharingService(named: .sendViaAirDrop)`；`canPerform` 为假（Wi-Fi/蓝牙关闭）时提示不可用。

### 5.3 历史与文字识别

- `HistoryLibrary.add` 立即返回 `HistoryEntry`（浮动截图可以马上引用它），图像在后台编码：原图 HEIC（失败退回 PNG）+ 480 px JPEG 缩略图，写完才插入数据库。
- 写入期间用户收藏或删除：记录在 `pendingFavorites` / `pendingDeletions`，写完后再应用，避免竞态。
- 插入后触发 `cleanUp()`（按保留时长和洗衣篮 7 天期限清理）和文字识别。
- 文字识别：Vision 精确模式，识别结果写入 `ocr_text`；空字符串表示“识别过、没有文字”，与 `NULL`（未识别）区分。启动 5 秒后 `recognizeMissingText()` 逐批补齐旧截图，每轮每张只尝试一次。
- 搜索：每个词都要在 `ocr_text` 或 `source_app_name` 中出现（`LIKE`，对通配符转义）。

### 5.4 长截图拼接（`ScrollStitcher`）

输入：同一区域的连续帧（RGBA，自上而下）。输出：一张长图。

1. **行哈希**：每行像素做 FNV-1a 哈希，同时标记该行是否“有内容”（不是纯色）。
2. **识别吸顶/吸底**：第一次检测到内容移动时，比较前后两帧，顶部和底部哈希不变的行视为固定标题栏/底栏，从主体中拿出，只在结果的顶部和底部各保留一份。
3. **定位**：在当前位置 `place` 附近滑动新帧的主体行，与已拼接主体的行哈希比较，只统计有内容的行；匹配率 ≥ 90%、至少 6 行可比较才算命中；同分时取离上次位置最近的偏移，避免列表等重复图案跳位。
4. **拼接**：偏移为负则把顶部新出现的行插到上面，超出底部则把新行接到下面，落在已有范围内只更新位置；找不到位置返回 `.lost`（提示跟丢，往回滚即可接上）；达到 `maximumHeight`（40000 px）返回 `.full`。
5. 主体按“片段数组”存储，向上追加不需要复制整张图。

自动滚动由 `ScrollCaptureSession` 用合成滚轮事件驱动（需辅助功能权限）：每次滚区域高度的 40%，等画面稳定再截；连续多次 `.unchanged` 判定到底，`.lost` 时回滚一点。

### 5.5 录屏

```
RecordingSetupPanel（模式/麦克风/系统声音/摄像头）
   ─► RecordingSession（红框 + 控制条，排除自身窗口）
        ├─ ScreenRecorder：SCStream ─► AVAssetWriter
        │     视频 H.264 MP4（最长边 > 3840 时等比缩小）
        │     系统声音、麦克风各一条 AAC 轨；暂停期间丢弃样本并平移时间戳
        └─ TimelineRecorder：约 30 Hz 记录鼠标、点击（含辅助功能读到的元素名）、
              快捷键、⌥⇧M 标记、按键时间 ─► <video>.timeline.json
   ─► 普通模式：RecordingResultWindow；讲解模式：StudioWindow
   ─► HistoryLibrary.addRecording：MP4 与 timeline/studio JSON 一并移入历史，
        生成封面 JPEG 和 8 fps、最长 10 秒的 GIF 缩略图
```

### 5.6 精修渲染管线

精修不修改原始录屏，所有效果都在播放/导出时实时计算：

1. **剪辑**：`StudioMedia.edited` 按 `VideoEdit.pieces` 构建 `AVMutableComposition`；加速片段 `scaleTimeRange` 并静音（插入空音频段）。
2. **放大计划**：`ZoomPlan` 由时间线点击生成——点击前开始推近，最后一次点击后保持 `hold` 秒，间隔小于 `gap` 的点击合并为一段，镜头在段内平滑移动；被用户关闭的点击不参与。
3. **逐帧绘制**：`AVMutableVideoComposition.videoComposition(with:applyingCIFiltersWithHandler:)` 中调用 `RecordingFinisher.frame`，按当前时间裁切放大区域，叠加点击涟漪、光晕、按键字幕、马赛克，再放到带圆角阴影的背景上。时间线事件通过 `VideoEdit` 换算到成片时间。
4. **去键盘声**：`KeyNoise` 把按键时间转成压低区间（约 −14 dB，带淡入淡出，相近按键合并），用 `AVMutableAudioMix` 的音量渐变只作用于麦克风轨。
5. **导出**：`StudioMedia.write` 用 `AVAssetReaderVideoCompositionOutput` + `AVAssetReaderAudioMixOutput` 读出，`AVAssetWriter` 写成 H.264 + 单条 AAC；`SamplePump` 按写入端节奏搬运样本。尺寸码率由 `ExportPreset.settings(size:duration:)` 决定（微信档在码率过低时降分辨率）；GIF 走 `GIFExporter` + `GIFPlan`。
6. **持久化**：剪辑、关闭的放大、打码框保存为 `<video>.studio.json`；剪辑原始录屏（结果窗口的“剪辑”）时，时间线和工程文件同步平移。

### 5.7 截图翻译与美化

- **翻译**：Vision 识别行 → `Translate` 合并为段落 → Translation 框架本机翻译 → `TranslationOverlay` 用从原图采样的背景色抹掉原文，按原文字颜色写入译文（尽量大地适配原区域）。
- **美化**：`ContentAnalyzer` 汇总文字（是否像代码/聊天/文档）、颜色、来源应用、长宽比 → `Beautify` 给出内容类型和推荐 `BeautifyStyle` → `Beautifier` 绘制。

### 5.8 晾衣架与刘海

- `NotchController` 为每块屏幕建一个 `NotchWindow`（刘海处覆盖刘海，无刘海屏是顶部小黑条，或按设置挪到刘海旁边），显示器变化或设置变化时重建。
- `NotchWindow` 只管把手、展开收起、按键和对照片的操作；绳子交给 `LinesController`，洗衣篮（含下落动画、⌘Z）交给 `BasketController`。
- 下拉手势直接驱动绳子位置，超过阈值或单击则展开；展开后窗口只在有内容的位置接收点击，其余点击穿透。
- `ClotheslineView` 按 `HistoryGrouping` 分绳、`ClotheslineLayout` 排布；`RopeView` 画二次曲线绳子；`Motion` 提供系统弹簧参数，动画可被打断并从当前状态继续。
- `NotchConflictGuide` 监听应用启动，发现已知刘海应用时引导用户选择共存方式。

### 5.9 自动更新

- 读取 `https://github.com/<owner>/PixSnap/releases/latest/download/latest.json`（普通下载，不走 API）。
- `UpdateInfo.isUpdate(over:system:)` 比较版本号并检查 `minimumSystemVersion`。
- 只接受 https 的 `.pkg` 地址（本地更新源可用本地文件）；关掉窗口即取消下载；流式下载到 `~/Library/Caches/com.pixsnap.PixSnap/Updates/`，边下边算 SHA-256，校验失败删除文件并报错；通过后交给系统“安装器”并退出应用。
- 启动时和每天检查更新时，删除缓存里当前版本及更旧的安装包（“安装器”开着时跳过；更新的版本可能还没装，留着）。

## 6. 数据与文件格式

### 6.1 历史目录

```
~/Library/Application Support/PixSnap/History/
├── history.sqlite            # 索引（WAL 模式）
├── originals/
│   ├── <uuid>.heic|png       # 截图原图
│   ├── <uuid>.mp4            # 录屏
│   ├── <uuid>.timeline.json  # 录屏时间线
│   └── <uuid>.studio.json    # 精修工程
└── thumbnails/
    ├── <uuid>.jpg            # 缩略图 / 录屏封面
    └── <uuid>.gif            # 录屏动态缩略图
```

`captures` 表：

| 列 | 类型 | 说明 |
| --- | --- | --- |
| `id` | TEXT PK | UUID |
| `created_at` | REAL | Unix 时间，已建索引 |
| `pixel_width` / `pixel_height` | INTEGER | 像素尺寸 |
| `scale` | REAL | 每点像素数（Retina 为 2） |
| `source_app_name` / `source_bundle_id` | TEXT | 来源应用 |
| `is_favorite` | INTEGER | 收藏 |
| `ocr_text` | TEXT | 识别文字；NULL 未识别，"" 无文字 |
| `trashed_at` | REAL | 扔进洗衣篮的时间（v1） |
| `recording_duration` | REAL | 录屏时长，截图为 NULL（v2） |

结构版本记录在 `PRAGMA user_version`；每一步迁移与版本号更新在同一事务内提交，中途中断会整体重做。新增迁移按同样方式追加。

### 6.2 录屏时间线 `<video>.timeline.json`

```json
{
  "width": 1280, "height": 800,
  "moves":  [{ "t": 0.03, "x": 0.41, "y": 0.22 }],
  "clicks": [{ "t": 1.20, "x": 0.50, "y": 0.30, "button": "left", "count": 1,
               "element": "隐私与安全性", "app": "系统设置" }],
  "keys":   [{ "t": 3.10, "label": "⌘F" }],
  "marks":  [5.0],
  "typing": [3.1, 3.3]
}
```

时间为视频内秒数（已扣除暂停）；坐标为录制区域内的比例（左上原点，鼠标离开区域时可超出 0…1）。缺少的字段按空数组读取，兼容旧版本。

### 6.3 精修工程 `<video>.studio.json`

`StudioProject`：`changes`（剪掉/加速片段，`speed` 为 0 表示剪掉）、`disabledClicks`（关闭放大的点击时间）、`mosaics`（打码框：比例坐标 + 起止时间）。

### 6.4 更新信息 `latest.json`

```json
{
  "version": "0.7.1",
  "notes": "## 截图更顺手\n- ...",
  "url": "https://github.com/<owner>/PixSnap/releases/download/v0.7.1/PixSnap-0.7.1.pkg",
  "sha256": "…",
  "size": 12345678,
  "minimumSystemVersion": "14.0"
}
```

由 `scripts/make-update-info.sh` 在发布时生成。

### 6.5 其他存储位置

| 位置 | 内容 |
| --- | --- |
| `UserDefaults`（`AppSettings`） | 偏好设置、快捷键、每个标注工具的颜色和粗细、美化方案、录屏选项、跳过的更新版本 |
| `~/Library/Caches/com.pixsnap.PixSnap/` | 拖出用临时文件、未进历史的录屏、更新安装包（自动清理） |
| `SMAppService` | 登录时打开（由系统管理，不存储在偏好里） |

## 7. 坐标系约定

| 场景 | 原点 | 单位 |
| --- | --- | --- |
| AppKit 全局坐标 | 主屏左下角，向上为正 | 点 |
| CGWindowList / CGDisplay | 主屏左上角，向下为正 | 点 |
| 截得的 `CGImage` | 左上角 | 像素 |
| 标注文档 | 左上角 | 画布点 |
| 时间线 / 打码框 | 录制区域左上角 | 比例 0…1 |

换算集中在 `ScreenGeometry` 和 `SelectionGeometry`，并有单元测试（如 `ScreenGeometryTests` 覆盖“内置屏 + 上方外接屏”布局）。

## 8. 测试

```bash
swift test
```

- `PixSnapCoreTests`：几何、命名、标注模型、撤销重做、历史数据库（含迁移）、拼接算法、时间线与放大计划、剪辑时间换算、导出档位、GIF 计划、去键盘声、版本比较等。
- `PixSnapRenderTests`：标注、美化、窗口背景、放大镜、翻译贴字、精修帧、教程配图——直接检查输出像素。
- App 层除选区、操作栏、菜单和精修的控件外没有自动化 UI 测试，窗口与交互靠 [DEVELOPMENT.md](DEVELOPMENT.md) 中的调试参数直接打开具体界面手动验证。

## 9. 工程约定

- 新逻辑先考虑能否放进 `PixSnapCore` 并写测试；Core 中不要 `import AppKit`。
- 注释写“为什么”和行为约定；类型级注释以功能中文名开头（如 `/// 大爆炸: …`），便于从产品名搜索代码。
- 界面文案统一使用简体中文。
- 不引入第三方依赖。
- 隐私：不记录普通键入内容，不读取文本框内容，不上传任何用户数据。
