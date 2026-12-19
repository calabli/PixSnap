# 开发、调试与发布

## 1. 环境

- macOS 14+，Xcode 16+（Swift 6 工具链）
- 可选：钥匙串里有 “Apple Development” 证书。有证书时每次重新编译后“屏幕录制”权限仍然保留；没有时用临时签名，每次编译后都要重新授权。

## 2. 构建与运行

```bash
scripts/build-app.sh debug --run
```

脚本用 SwiftPM 编译，打包成 `build/app.noindex/PixSnap.app`，签名后启动（会先结束正在运行的 PixSnap）。开发版和装好的 PixSnap 是同一个 bundle ID，脚本会在编译完（加 `--run` 时是启动几秒后）把 `build/app.noindex/PixSnap.app` 从系统的应用登记里去掉，免得启动台、“打开方式”里出现两个 PixSnap。也可以用 Xcode 直接打开 `Package.swift` 编辑代码。

运行测试：

```bash
swift test
```

第一次运行：按 ⌘⇧2，系统会请求“屏幕录制”权限；在“系统设置 › 隐私与安全性 › 屏幕与系统录音”里打开 PixSnap，然后重新启动它。

## 3. 打包

同时支持 Apple 芯片和 Intel：

```bash
scripts/package-dmg.sh
```

```bash
scripts/package-pkg.sh
```

分别输出 `build/PixSnap-<版本>.dmg` 和 `build/PixSnap-<版本>.pkg`（系统“安装器”格式，有介绍页、进度条和完成页，资源在 `Resources/Installer/`）。

目前用开发证书签名、没有公证，别的 Mac 第一次打开会被拦下：在“系统设置 › 隐私与安全性”底部点“仍要打开”。

应用图标由 `scripts/make-icon.swift` 绘制，修改后重新生成 `Resources/AppIcon.icns`：

```bash
swift scripts/make-icon.swift
```

## 4. 脚本一览

| 脚本 | 作用 |
| --- | --- |
| `scripts/build-app.sh [debug\|release] [--run]` | 编译、组装 .app、签名、可选启动 |
| `scripts/package-dmg.sh` | release 双架构构建并打 dmg |
| `scripts/package-pkg.sh` | release 双架构构建并打 pkg |
| `scripts/compose-release-notes.sh <版本> <输出>` | 由 `ReleaseNotes/<版本>.md` 生成完整发布说明（补安装说明和 SHA-256） |
| `scripts/make-update-info.sh <发布说明>` | 生成 `build/latest.json` |
| `scripts/make-icon.swift` | 绘制应用图标 |

## 5. 调试用命令行参数

在 `open build/app.noindex/PixSnap.app --args …` 或直接执行 `build/app.noindex/PixSnap.app/Contents/MacOS/PixSnap …` 时可用。坐标参数 `x,y,w,h` 都是 AppKit 全局坐标（主屏左下角为原点）。

### 截图与浮动截图

| 参数 | 作用 |
| --- | --- |
| `--capture region\|fullScreen\|scrolling\|delayed\|window\|recording` | 启动后直接用这种方式截图 |
| `--overlay <图片> [--selection x,y,w,h]` | 在图片上显示选区界面，可预置一个选区 |
| `--delayed-capture x,y,w,h` | 对该区域直接倒计时并截图 |
| `--scroll-capture x,y,w,h <秒数> <输出.png> [--auto]` | 长截图，到时间写入 PNG；`--auto` 自动滚动 |
| `--pin <图片> [--pinned] [--bar] [--select-text] [--bigbang] [--beautify] [--translate] [--airdrop] [--fake-translation]` | 把图片浮动在屏幕中间，并直接进入对应状态；`--fake-translation` 用占位译文，不需要语言包 |
| `--edit <图片>` | 用编辑器打开图片 |
| `--beautify-samples <图片> <文件夹>` | 输出美化的判断，并把每种样式写成 PNG |
| `--benchmark-capture <次数> [--benchmark-output <文件>]` | 截图性能基准测试，见下文 |

### 历史、晾衣架、时光胶片

| 参数 | 作用 |
| --- | --- |
| `--history-dir <文件夹>` | 把截图历史放到别的文件夹（拍演示截图用） |
| `--history-add <图片>` | 把图片当作一次截图存进历史 |
| `--clothesline [--preview \| --basket \| --throw \| --search <文字> \| --older <数字>]` | 打开晾衣架，并预览最新一张 / 打开洗衣篮 / 扔掉最新一张 / 搜索 / 往前翻几根绳 |
| `--pretend-notch-app <名字>` | 假装有刘海类应用在运行（测试冲突提示） |
| `--translate-newest [--fake-translation]` | 翻译历史里最新的一张 |

### 录屏与精修

| 参数 | 作用 |
| --- | --- |
| `--record x,y,w,h <秒数> [输出.gif]` | 录制该区域，到时间自动停止，可同时导出 GIF |
| `--recording-setup x,y,w,h [--auto-start <秒数>]` | 打开录屏设置；`--auto-start` 一秒后开始并在指定时长后停止 |
| `--studio <录屏.mp4> [--studio-export <输出.mp4\|.gif>] [--studio-preset original\|hd1080\|wechat\|gif] [--studio-edit 2-4:0,6-10:4]` | 打开精修，可直接导出；`--studio-edit` 中 `开始-结束:倍速`，倍速 0 表示剪掉 |
| `--guide <录屏.mp4> [--guide-export <文件夹>]` | 打开图文教程，可直接导出长图和 Markdown |

### 设置与更新

| 参数 | 作用 |
| --- | --- |
| `--settings` | 启动后打开设置 |
| `--check-update [--update-feed <路径或网址>] [--pretend-version 0.3.0] [--install-update]` | 检查更新；可换更新信息文件、假装旧版本、直接下载安装 |

## 6. 性能测量

目标：按下快捷键到光标所在屏幕出现选区界面 ≤ 100 ms。每次截图的各阶段耗时写进系统日志（子系统 `com.pixsnap.PixSnap`，类别 `performance`）。

release 版连续截图 20 次，结果写入文件后自动退出（期间屏幕会闪几下，不保存任何截图）：

```bash
scripts/build-app.sh release && open build/app.noindex/PixSnap.app --args --benchmark-capture 20 --benchmark-output /tmp/pixsnap-benchmark.txt
```

## 7. 持续集成与发布

每次推送到 main 和每个拉取请求，GitHub Actions 编译并跑测试（`.github/workflows/check.yml`）。

推送 `v*` 标签后 `.github/workflows/release.yml` 会核对版本、测试、导入证书、打包、校验签名，并发布 pkg、dmg 和 `latest.json`（已安装的 PixSnap 读它提示更新）。发布步骤：

1. 修改 `Resources/Info.plist` 里的 `CFBundleShortVersionString`（和 `CFBundleVersion`）。
2. 写 `ReleaseNotes/<版本>.md`，只写这次的新功能（`## 标题` 加条目）；安装说明和 SHA-256 由脚本自动补上。
3. 提交，然后打标签并推送：

```bash
git tag v0.7.1
```

```bash
git push origin main v0.7.1
```

标签必须与 Info.plist 中的版本一致，且发布说明存在，否则发布会停下。

### 签名证书（只需设置一次）

没有证书时不会发布：临时签名的版本在 macOS 看来每次都是新应用，用户每次更新都要重新授权屏幕录制。在“钥匙串访问”里把 “Apple Development” 证书连同私钥导出成 `.p12` 并设密码，然后：

```bash
base64 -i 证书.p12 | gh secret set MACOS_CERT_P12
```

```bash
gh secret set MACOS_CERT_PASSWORD
```

设好后删掉导出的 `.p12`。开发证书一年到期，到期后需要更换。

### 本机手动发布

打好 pkg 和 dmg 后：

```bash
scripts/compose-release-notes.sh 0.7.1 build/release-notes.md
```

```bash
scripts/make-update-info.sh build/release-notes.md
```

把 pkg、dmg 和 `build/latest.json` 一起放进 GitHub Release。
