# ProCamera for iOS

由 Android 版 ProCamera（Kotlin + Camera2 分层骨架）移植而来的 iOS 版本：
Swift + SwiftUI + AVFoundation + CoreImage + CoreMotion + Vision + Metal + Photos，无第三方依赖。当前版本 2.1（build 9），
最低系统 iOS 16。

> **验证状态（诚实标注）：v2.1 尚未编译/真机验证。** 当前 Linux 环境无 Swift/Xcode 工具链，
> 代码已做静态语法/括号/API 可用性与符号检查；请在 Mac 或 GitHub Actions（`xcodegen` + `xcodebuild`）
> 编译后按文末验收清单逐项过真机。

## 架构对应关系

分层与 Android 版一致，未改变；v2 只是把此前缺位的管线层与算法层文件
补回来（对应 Android 原分层的 pipeline / algorithm），不是重构。

| Android 版 | iOS 版 | 职责 |
|---|---|---|
| hal / SensorProber + DeviceCapability | `DeviceCapability.swift`（CapabilityProbe） | 开机探测镜头/手动范围/视频规格/ProRAW/最大尺寸，生成能力画像并分级（PRO / FULL / STANDARD / BASIC） |
| capture / SessionController | `CameraManager.swift` | 会话配置、镜头切换、3A 与手动控制、拍照/录像/Live Photo/RAW 编排 |
| pipeline / 滤镜管线 | `FilterEngine.swift` | 预览与成片的滤镜处理管线 |
| algorithm / 分析与多帧 | `AnalysisEngine.swift` + `StackEngine.swift` | 画面分析（直方图/峰值等）与多帧堆栈合成 |
| domain / PhotoSaver | `PhotoSaver.swift` | 照片/录像/Live Photo/RAW 配对存入系统相册并归档到「ProCamera」相簿 |
| ui / MainActivity + ViewModel | `ContentView.swift` + `CameraPreview.swift` | 预览、网格、镜头与规格按钮（按硬件能力出现）、快门、能力画像弹层 |

自适应思路与 Android 版一致：同一份代码，界面功能随设备能力增减——
没有超广角就不显示 0.5x 按钮，不支持的视频规格不出现，永远保证能出图。

## 功能（v2）

- 实时预览、点按对焦/测光、双指缩放、三分法网格
- 后置多镜头切换（0.5x / 1x / Tele，按实际硬件显示）、前后摄像头切换
- 手动控制：ISO / 快门范围按每颗镜头 `activeFormat` 实际探测；
  手动对焦仅在支持的镜头出现（超广角定焦，不给假入口）
- 闪光灯（关/自动/开）、EV 曝光补偿滑杆
- 视频规格按主摄 formats 实际探测后才显示：4K60 / 杜比4K30（HLG）/
  1080p240 / 1080p60 / 1080p30；录像带声音，存入 ProCamera 相簿
- Live Photo：静态图 + 配对视频归档（content identifier 由拍摄侧写入）
- Bayer RAW（DNG）：有 HEIF 时 HEIF 主图 + DNG alternatePhoto 配对，
  无 HEIF 时 DNG 作主图；是否可用以拍摄时 `CameraManager.rawAvailable`
  探测为准，能力画像阶段不预判
- 滤镜管线（FilterEngine）、画面分析与多帧堆栈（AnalysisEngine / StackEngine）
- 左上角徽章显示能力等级，点按查看完整能力画像
  （各镜头 ISO/快门范围、视频规格列表、RAW/ProRAW 说明）

## 目标机上限：iPhone 12

- 后置双摄 0.5x + 1x（无长焦），主摄 1200 万像素
- **无 ProRAW、无 ProRes、无 LiDAR** —— 界面不出现这些假入口；
  RAW 只有 Bayer DNG 一条路
- 视频上限：4K60、杜比视界 4K30、慢动作 1080p240
- 超广角定焦：无自动/手动对焦

## 构建（GitHub Actions，无需本地 Mac）

1. `.github/workflows/build.yml` 在 `macos-15` 构建机上运行：
   优先 pin Xcode 16.4（`/Applications/Xcode_16.4.app`），镜像里没有时
   回退默认 Xcode 并在日志里打印 `xcodebuild -version`，不让构建因此挂掉。
2. XcodeGen 生成工程（`project.yml`，iOS 16 部署目标）→
   xcodebuild 关闭签名编译，输出 tee 到 `build.log` → 打包未签名
   `ProCamera.ipa`。
3. 构建产物在 Actions 运行页的 Artifacts 里下载：`ProCamera-ipa`
   与 `build-log`（build.log 无论成败都上传，编译错误以它为准，
   不要只看网页日志渲染）。
4. 未签名 IPA 用 LiveContainer / SideStore 以个人证书签名后安装。

本地构建（有 Mac 时）：`brew install xcodegen && xcodegen generate` 后用 Xcode 打开。

## 验收清单（真机，逐项打勾后才算可用）

### build 9（v2.1）原生体验、稳定性与画质改进

- [ ] RAW+HEIF 保存不再触发 Error 3300（DNG 改写临时文件 `fileURL:` 传入，`shouldMoveFile = false`）
- [ ] 相簿归档无重复 `ProCamera` 相簿；保存失败弹层显示具体错误原因
- [ ] 曝光包围在部分帧失败/超时兜底时仍按实际硬件 `bracketSettings` EV 档位归一化，高光过渡自然
- [ ] 视频规格新增 `4K30` / `4K24`（按硬件实际支持出现）；Pro 模式 `180°快门` 激活时高亮
- [ ] 滤镜/LUT 强度滑杆（0%–100%）实时生效，成片/视频导出/画廊另存与预览一致，照片保留 EXIF/GPS 且方向正确
- [ ] 支持 Adobe `.cube` 的 `DOMAIN_MIN`/`DOMAIN_MAX`；长按已导入自定义 LUT 可删除
- [ ] 电子水平仪（CoreMotion 独立监听，±1° 变黄+轻微震动）、定时自拍（关/3s/10s 倒计时可取消）
- [ ] 录像中显示 `● 00:00` 实时计时；滤镜视频导出中显示进度横幅且防误触重入
- [ ] 动画对焦框、快门黑闪与原生触觉反馈；直方图左右顶角显示死黑/过曝裁切指示点；峰值对焦改 Sobel 3×3
- [ ] 设置面板标题栏显示能力等级徽章（如 `FULL`），点击可打开「设备能力与诊断」弹层
- [ ] 画廊升级 `NavigationStack` + 原生 `ShareLink` + 分辨率/体积信息 + 放大后边界约束拖动 + LUT 与强度另存
- [ ] 常用开关（网格/直方图/斑马纹/峰值/水平仪/定时/闪光/格式/视频规格/防抖/滤镜/强度）冷启动记忆

### build 8 顶部控件避开状态栏（2026-12-13，build 7 真机反馈后）

- [ ] 顶部行在状态栏下方：自动/Pro 胶囊不被时间遮住、右侧图标
      不与信号/电量重叠（根因：GeometryReader 自己 ignoresSafeArea
      时 safeAreaInsets 全为 0；已改外层读真实 insets、预览手动铺满）
- [ ] 预览仍真全屏铺满（状态栏/Home 条下都有画面、无黑边）
- [ ] 横屏左右控件避开刘海/Home 条、不溢出
- [ ] 底部快门行位置不变（Home 条上方）

### build 7 打包前全量抓 Bug 修复（2026-12-13，用户真机反馈后）

- [ ] 真全屏：上下无黑边、控件恢复正常尺寸（根因是缺 UILaunchScreen
      导致 iOS 兼容模式 letterbox+整体放大，已在 project.yml 补空 dict；
      打包后核 IPA 内 Info.plist 有 UILaunchScreen 键）
- [ ] 菜单收得回：设置/Pro 面板都有「收起」钮+下滑收起；再点 Pro 胶囊
      收/展手动面板；点预览区收设置；设置与 Pro 互斥不同开占半屏
- [ ] 设置面板展开有内容（不再是空条）、横屏展开不溢出不叠压
- [ ] 滤镜不卡：预览约 24fps（原被节流 10fps 且与分析同队列）、
      点选滤镜立即出图、26 款来回切换无首次烘焙卡顿
- [ ] 缩略图冷启动有上次照片（无则图标占位，不再空白方框）；
      点按对焦有黄框反馈；直方图未出帧时不显示空盒
- [ ] 滤镜行「导入 LUT」在行首、打开设置自动滚到当前滤镜；
      导入失败提示具体原因
- [ ] 录像中不能拍照/切自动Pro、堆栈间隔中不能录像、间隔合成不被误清；
      切镜头后变焦/补偿/对焦点归位与界面一致

### build 7 ZV1-Custom 26 款滤镜（2026-12-13，用户批准移植）

参数来源 MaxDYF/ZV1-Custom looks/builtin 三包去重 26 款（上游
dino2048/ZV-E10-Custom-LUT，MIT，见 ProCamera/ZV1Looks-MIT.txt），
参数存 ProCamera/ZV1Looks.json（约 13KB），首次选中时烘焙 32^3 cube
进缓存（上限 6）。只烘焙 matrix+gamma96；grid_1620/coef 坐标系
上游未公开，暂忽略，局部色相微调与 ZV-1 会有差异。

- [ ] 滤镜横滚在原 8 款后出现 26 款：ST/PT/NT/FL/FL2/FL3/IN/SH、
      ClassicChrome/ClassicNeg/NostalgicNeg/Astia/Velvia/ProNegHi/
      ProNegStd/Provia/RealaAce/Eterna/BleachBypass/Acros、
      GR_Positive/GR_Negative、Sigma PowderBlue/WarmGold/
      ForestGreen/Teal&Orange，逐个能选、chip 高 30 字 13 不溢出
- [ ] 选中后预览实时变色（首次选中烘焙无明显卡顿），切回原图恢复
- [ ] 拍照成片与预览一致；画廊里同一照片套 26 款另存正常；
      录像套滤镜导出正常
- [ ] 与 ZV-1 同场景同滤镜对照（如 ClassicChrome）：影调/整体色偏
      接近，记录色偏方向（偏绿/高光贴顶等）供下一版校正
- [ ] 导入 .cube LUT 与原 8 款（含黑金）不受影响

### build 6 正常相机布局（2026-12-13，用户否决 build 5 后照 iOS 原生相机/Halide 重做）

- [ ] 竖屏取景真全屏铺满整屏（状态栏/Home 条下都有画面），无上下黑边；
      点按对焦/双指变焦正常
- [ ] 所有控件小尺寸：顶部 30pt 圆钮、自动/Pro 胶囊高 28 字 13、
      0.5x/1x 胶囊高 28、模式小字 13 选中黄色、快门 68、缩略图/翻转 44
- [ ] 无任何元素溢出右边缘：闪光/网格/直方图/Z/峰值/设置、EV 数值、
      设置面板（宽=屏宽-24）全部在左右 12pt 边距内完整可见
- [ ] 底部自下而上：快门行 → 模式横滚（录像/照片/夜景堆栈/长曝光/
      间隔拍摄/曝光包围）→ 镜头胶囊 → EV 细条（仅自动，滑块头小）
- [ ] 点顶部「设置」钮展开次级面板（HEIF/RAW/RAW+HEIF/Live chip、
      8 滤镜+LUT 导入、视频规格/防抖/180°快门、间隔秒数），
      展开在快门行上方、不遮快门，chip 高 30 字 13
- [ ] 切 Pro 显示手动面板：5 行细滑杆（行高 36，ISO/快门/对焦/色温/
      Tint）+ AE/AF/AWB 锁 + 测光表，宽度不溢出；切回自动恢复 EV 细条
- [ ] 横屏全屏，快门靠右居中，左列控件不溢出、不遮挡
- [ ] 画廊（缩略图）可达；录像/堆栈/间隔状态横幅正常显示

- [ ] CI 编译通过，`build.log` 无 error，IPA 能签名安装并启动
- [ ] 能力画像：等级 FULL、镜头 0.5x / 1x、ISO/快门范围数值合理、
      视频规格列表与 iPhone 12 实际一致、ProRAW 显示「不支持」
- [ ] 0.5x / 1x 切换、点按对焦测光、双指缩放、网格、闪光灯、EV 滑杆
- [ ] 手动 ISO / 快门 / 对焦在 1x 可调且成片生效；0.5x 无手动对焦入口
- [ ] 拍照存入相册并归档到 ProCamera 相簿；前后摄切换正常
- [ ] 各视频规格逐个录一段：4K60 / 杜比4K30 / 1080p240 / 1080p60 /
      1080p30，文件分辨率、帧率、声音正确
- [ ] Live Photo 在相册里能长按播放（不是普通照片 + 独立视频）
- [ ] RAW：HEIF+DNG 配对在相册可切换编辑；无 HEIF 时 DNG 单独成图
- [ ] 滤镜管线预览与成片一致；分析/堆栈功能出图正常、不崩
- [ ] 长时间预览/录像不发热崩溃，切后台再回来会话能恢复

## 已知 TODO（诚实标注）

- v2 全部新功能未真机验证（见上），验收清单过完前不要当稳定版用
- ProRAW 拍摄开关未做（目标机 iPhone 12 不支持；画像已能探测，
  Pro 机型上也只是显示「支持」，拍摄路径未接）
- App 图标未做（侧载自用，暂用系统默认图标）
