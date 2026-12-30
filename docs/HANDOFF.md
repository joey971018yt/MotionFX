# MotionFX Agent 接力交接文件 (`HANDOFF.md`)

> 最後更新於 2026-12-30 UTC。RIFE 與 HDR 改版已合併，GitHub Release 與 BariStore 已發布 **v2.2.0**。

## 1. 當前最新狀態

- [joey971018yt/MotionFX](https://github.com/joey971018yt/MotionFX) 主分支為 `main`。最新功能提交為 [`d24a792`](https://github.com/joey971018yt/MotionFX/commit/d24a7929ff9ab587ffd56bcef9ff03a3bfc6e003)。
- [MotionFX v2.2.0（未簽名 IPA）](https://github.com/joey971018yt/MotionFX/releases/tag/v2.2.0) 使用獨立版本標籤 `v2.2.0`（build `68`，最低支援 iOS / iPadOS 26.0；GitHub 原生 [Latest](https://github.com/joey971018yt/MotionFX/releases/latest) 永久指向最新版本）。
- 建置環境為 Apple Silicon `macos-26` / `arm64`，Xcode 26.6。
- [MotionFX-unsigned.ipa](https://github.com/joey971018yt/MotionFX/releases/download/v2.2.0/MotionFX-unsigned.ipa) 共 4,906,795 bytes（[完整版本更新紀錄](../CHANGELOG.md)）。
- SHA-256 為 `b43ecbfa79460d86eac77f002ede4bc729432ed5eff5a677ff737926a12c792d`。
- [BariStore / AltStore / SideStore 更新來源](https://raw.githubusercontent.com/joey971018yt/MotionFX/altsource/apps.json) 已同步至 `v2.2.0`（`altsource` 提交 `d497362`，共保留 17 個 SemVer 版本，且 `altsource/icon.png` 已同步新 AppIcon）。
- v2.2.0 [建置及測試](https://github.com/joey971018yt/MotionFX/actions/runs/52750966737) 83/83 通過，含 Main 10 HLG 匯出及解碼。[發布流程](https://github.com/joey971018yt/MotionFX/actions/runs/52753559490) 已完成。M4 iPad Pro 的補幀速度與 HDR 顯示仍待實機驗證。
- **相關連結與 CI 紀錄**：
  - [PR #1](https://github.com/joey971018yt/MotionFX/pull/1)（已合併為 `8be19c1`）· Xcode 27 CI：`52437389101` · Release：`52437978029`
  - [PR #2](https://github.com/joey971018yt/MotionFX/pull/2)（已合併為 `092e628`）· 驗證通過的 Xcode 27 CI：[Run 52441939230](https://github.com/joey971018yt/MotionFX/actions/runs/52441939230)（`3m53s`，28/28 測試通過，0 錯誤／0 警告）· Release 發布：[Run 52445710591](https://github.com/joey971018yt/MotionFX/actions/runs/52445710591)（`15s` 成功）
  - [PR #3](https://github.com/joey971018yt/MotionFX/pull/3)（已合併為 `b68142b`）· 驗證通過的 Xcode 27 CI：[Run 52451311944](https://github.com/joey971018yt/MotionFX/actions/runs/52451311944)（31/31 測試通過，0 Swift 錯誤／0 警告）· Release 發布：[Run 52454053144](https://github.com/joey971018yt/MotionFX/actions/runs/52454053144)（`10s` 成功）
  - [PR #4](https://github.com/joey971018yt/MotionFX/pull/4)（已合併為 `572efdb`）· 驗證通過的 Xcode 27 CI：[Run 52464794981](https://github.com/joey971018yt/MotionFX/actions/runs/52464794981)（`4m30s`，33/33 測試通過，0 Swift／Metal 錯誤與警告）· Release 發布：[Run 52465588213](https://github.com/joey971018yt/MotionFX/actions/runs/52465588213)（`9s` 成功）
  - [PR #5](https://github.com/joey971018yt/MotionFX/pull/5)（已合併為 `d719c74`）· 驗證通過的 Xcode 27 CI：[Run 52483616672](https://github.com/joey971018yt/MotionFX/actions/runs/52483616672)（`4m43s`，35/35 測試通過，0 Swift／Metal 錯誤與警告）· Release 發布：[Run 52489113813](https://github.com/joey971018yt/MotionFX/actions/runs/52489113813)（`13s` 成功）
  - [PR #6](https://github.com/joey971018yt/MotionFX/pull/6)（已合併為 `7378fd4`）· 驗證通過的 Xcode 26 Apple Silicon CI：[Run 52511466567](https://github.com/joey971018yt/MotionFX/actions/runs/52511466567)（`4m41s`，`arm64` / Xcode 26.6，28/29 特效、30 Metal kernels、0 HLSL、35/35 測試通過，0 Swift／Metal 錯誤與警告）· Release 發布：[Run 52512440364](https://github.com/joey971018yt/MotionFX/actions/runs/52512440364)（`9s` 成功）
  - [PR #7](https://github.com/joey971018yt/MotionFX/pull/7)（已合併為 `af940b6`）· 驗證通過的 Xcode 26 Apple Silicon CI：[Run 52523671156](https://github.com/joey971018yt/MotionFX/actions/runs/52523671156)（`arm64` / Xcode 26.6 `17F113`，28/29 特效、30 Metal kernels、0 HLSL、35/35 測試通過，0 編譯錯誤）· Release 發布：[Run 52524869160](https://github.com/joey971018yt/MotionFX/actions/runs/52524869160)（成功）
  - [PR #8](https://github.com/joey971018yt/MotionFX/pull/8) 已合併為 `553895d`，v1.0.35 的 [CI 紀錄](https://github.com/joey971018yt/MotionFX/actions/runs/52558124469) 與 [發布紀錄](https://github.com/joey971018yt/MotionFX/actions/runs/52567128443)。
  - [PR #9](https://github.com/joey971018yt/MotionFX/pull/9) 已合併為 `ac4c54d`，v1.0.38 的 [CI 紀錄](https://github.com/joey971018yt/MotionFX/actions/runs/52585627802) 與 [發布紀錄](https://github.com/joey971018yt/MotionFX/actions/runs/52631474616)。
  - [PR #10](https://github.com/joey971018yt/MotionFX/pull/10) 已合併為 `f221849`，v1.0.41 的 [CI 紀錄](https://github.com/joey971018yt/MotionFX/actions/runs/52634067561) 與 [發布紀錄](https://github.com/joey971018yt/MotionFX/actions/runs/52636529318)。
  - [PR #11](https://github.com/joey971018yt/MotionFX/pull/11) 已合併為 `042a04b`，v1.0.43 的 [CI 紀錄](https://github.com/joey971018yt/MotionFX/actions/runs/52644320500) 與 [發布紀錄](https://github.com/joey971018yt/MotionFX/actions/runs/52646472211)。
  - [PR #12](https://github.com/joey971018yt/MotionFX/pull/12) 已合併為 `f199af9`，v1.0.45 的 [CI 紀錄](https://github.com/joey971018yt/MotionFX/actions/runs/52662880819) 與 [發布紀錄](https://github.com/joey971018yt/MotionFX/actions/runs/52674521809)。
  - [PR #13](https://github.com/joey971018yt/MotionFX/pull/13) 已合併為 `5e8ede4`，**v2.0.0**（build `51`）的 [CI 紀錄](https://github.com/joey971018yt/MotionFX/actions/runs/52686807743)（`arm64` / Xcode 26，45/46 特效、46 Metal kernels、0 HLSL、69/69 測試通過）與 [發布紀錄](https://github.com/joey971018yt/MotionFX/actions/runs/52688238390)。
  - [PR #14](https://github.com/joey971018yt/MotionFX/pull/14) 已合併為 `6193e00`，**v2.0.1**（build `54`）的 [CI 紀錄](https://github.com/joey971018yt/MotionFX/actions/runs/52691217128)（`arm64` / Xcode 26.6，45/46 特效、46 Metal kernels、0 HLSL、75/75 測試通過）與 [發布紀錄](https://github.com/joey971018yt/MotionFX/actions/runs/52692085832)。
  - [PR #15](https://github.com/joey971018yt/MotionFX/pull/15) 已合併為 `b705fa8`，**v2.1.0**（build `56`）的 [CI 紀錄](https://github.com/joey971018yt/MotionFX/actions/runs/52694583429)（`arm64` / Xcode 26.6，45/46 特效、46 Metal kernels、0 HLSL、77/77 測試通過）與 [發布紀錄](https://github.com/joey971018yt/MotionFX/actions/runs/52695357977)。

---

## 2. 已完成功能與修復總表

### PR #1 — `v1.0.15`（commit `8be19c1`）
- **色彩與渲染修復**：
  - 匯入影片泛白修復：影片 `CVMetalTexture` 改用 `.bgra8Unorm_srgb`，`output_transform_kernel` 改為僅對 HDR `> 1.0` 亮部套用 `softCompressHDR`，`clearTexture` 先轉線性預乘。
  - `1/2`、`1/4` 預覽縮小修復：`output_transform_kernel` 改用 `access::sample` 雙線性 UV 取樣鋪滿輸出目標。
- **畫布互動與屬性面板**：
  - 單指直接拖曳圖層移動、監視窗口 6 線邊緣／中心吸附、真實四角世界座標選取框。
  - Transform 一鍵重置、單項滑桿重置與置中／貼合／填滿快捷按鈕。
- **剪輯、時間軸與介面**：
  - 素材 4 邊裁切（`LayerCrop`）、水平／垂直反轉、片段倒放（含預合成、預烘焙快取 key、EOF 回退與匯出音訊倒放）。
  - 刪除所選素材片段（工具列、快捷鍵、屬性面板、快速動作欄）。
  - 時間軸長按 `0.25s` 拖曳移動與軌道交換（已移除衝突的 `.contextMenu`），選取片段後於時間軸上方工具列顯示快速動作欄。
  - 預覽窗／控制面板／時間軸可拖曳自訂佔比（`@AppStorage` 持久化，雙擊重置）。
- **匯出與 App Icon**：
  - MP4 限定匯出，可選 H.264 / HEVC、推薦或自訂位元率（`500...100,000 kbps`，1 kbps 精度）、AAC 音訊碼率（`128 / 192 / 256 / 320 kbps`）與離線 48 kHz 混音交錯寫入。
  - 滿版不透明 `1024×1024` RGB `AppIcon`（`App/MotionFX/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png`），已接線 `project.yml`。

### PR #2 — `v1.0.16`（commit `092e628`）
1. **`1/1`（及 `1/2`、`1/4`、匯出）自動滿版貼合**：
   - `Packages/EditorCore/Sources/EditorCore/TransformMatrix.swift`：新增 `LayerBaseFit`、`baseFitParams`、`baseFittedSize`、`contentToWorldMatrix`，並更新 `worldBounds`。`.video` / `.image` 自動等比貼合置中（1.5% 長寬比容差自動填滿消除細線）並以畫布中心為縮放／旋轉軸心；`.solid` 等維持原始像素。
   - `App/MotionFX/RenderEngineMetal/Core/RenderActor.swift`：`compositeLayerWithMotionBlur` 改用 `contentToWorldMatrix`。
2. **時間軸邊緣拖曳調整長度（Trim）**：
   - `App/MotionFX/EditorUI/Timeline/TimelineView.swift`：新增左右邊緣 Trim 拖曳手把（`highPriorityGesture(DragGesture(minimumDistance: 2))`），與捲動及中段長按拖曳互斥；支援吸附至 `0s`、合成尾端、播放頭、節拍、其他片段入出點，附青色垂直輔助線與浮動時長 HUD。
3. **主背景圖層及所有圖層長度調整**：
   - `App/MotionFX/App/EditorStore.swift`：新專案 `主背景圖層` 預設改為 `10.0s`；新增 `trimBounds`、`beginLayerTrim`、`updateLayerTrimDuringDrag`、`endLayerTrim`、`setLayerTiming`、`matchLayerToCompositionDuration`、`matchLayerToContentEnd`、`updateCompositionDuration`。`.solid` 等圖層支援無上限拉長並自動擴展合成時長。
   - `App/MotionFX/EditorUI/Inspector/InspectorPanelView.swift`：頂部圖層卡片升級為 `layerTimingCard`，支援時長／入點拉桿與微調按鈕、「貼齊合成全長／對齊片段尾端」按鈕。
   - `App/MotionFX/EditorUI/Workspace/EditorWorkspaceView.swift`：`CanvasSettingsSheetView` 新增「合成總時長」（`1–600s`、Stepper 與預設膠囊）。
4. **縮放 X/Y 軸分離**：
   - `Packages/EditorCore/Sources/EditorCore/LayerModels.swift`：`TransformState` 新增 `separateScaleDimensions`、`scaleX`、`scaleY`、`evaluatedScale(at:)`、`setSeparateScaleDimensions(_:)`（含向下相容 `decodeIfPresent`）。
   - `App/MotionFX/EditorUI/Inspector/InspectorPanelView.swift`、`TimelineView.swift`、`GraphEditorView.swift`：全面接入獨立 `X/Y 分離` 切換、關鍵幀菱形顯示與曲線編輯目標（`縮放 X`／`縮放 Y`）。
5. **參數拉桿即時磁吸**：
   - `App/MotionFX/App/EditorStore.swift` & `MetalCanvasView.swift`：磁吸輔助線統一由 `EditorStore.activeSnapGuides` 驅動；新增 `beginTransformSliderEdit`、`endTransformSliderEdit`、`updatePositionAxisWithSnap`、`updateScaleWithSnap`（邊緣線性斜率精準對齊 + `100%` 吸附）、`updateRotationWithSnap`（45° 倍數 ±4° 吸附）。
   - `App/MotionFX/EditorUI/Inspector/InspectorPanelView.swift`：位置 X/Y、縮放／縮放 X／縮放 Y、旋轉拉桿全面接入磁吸開關、即時參考線、觸覺回饋與單筆 Undo 交易，並於 Transform 標題列新增 `磁吸` 開關。

### PR #3 — `v1.0.18`（commit `b68142b`）
1. **縮放基準點固定為「素材中心點」（不可更改）**：
   - `Packages/EditorCore/Sources/EditorCore/TransformMatrix.swift`：`localMatrix` 分離縮放與旋轉樞紐為 `T(pos) * T(anchor) * R(rot) * T(-anchor) * S(scale)`，`contentToWorldMatrix` 對所有圖層統一套用素材中心點樞紐。
   - `App/MotionFX/EditorUI/Inspector/InspectorPanelView.swift`：「縮放」標題旁新增 `基準：素材中心` 固定標示。
2. **可自訂式旋轉錨點（預設素材中心點）**：
   - `Packages/EditorCore/Sources/EditorCore/TransformMatrix.swift`：新增 `Matrix3x3.inverted()`、`mediaCenterPivot`、`parentContextMatrix`、`clampedAnchorToComposition`、`rotationAnchorInWorld`、`resolveAnchorMove`（移動錨點時補償 `position` 使已旋轉畫面不跳動）、`mediaAnchorSnapPoints`（素材中心、四頂點、四邊中點共 9 點）與 `AnchorSnapEngine`（`snap2D` / `snapAxis`，僅吸附落於視窗內的基準點並嚴格夾緊 `[0, width] × [0, height]`）。
   - `App/MotionFX/App/EditorStore.swift`：新增 `isAnchorPointUnlocked`、`isActivelyRotating`、`activeAnchorSnapPoint`，以及 `rotationAnchorInCanvas`、`mediaAnchorSnapPoints`、`begin/update/endAnchorPointDrag`、`updateRotationAnchorAxisWithSnap`、`setRotationAnchorManual`、`resetRotationAnchor`（以未裁切素材中心計算，避免裁切＋旋轉時跳動）。
   - `App/MotionFX/EditorUI/Canvas/MetalCanvasView.swift`：新增 `rotationAnchorOverlay`（實心圓點＋空心小圓＋四向超出預覽窗的虛線，裁切後無穿幫、**不隨畫面旋轉**，僅於正在旋轉或解鎖時顯示）與九點磁吸提示點、HUD `錨點已解鎖` 膠囊與優先手指拖曳手勢。
   - `App/MotionFX/EditorUI/Inspector/InspectorPanelView.swift`：新增「旋轉錨點」區塊（`解除鎖定` 開關、`重置` 按鈕、`錨點 X/Y` 拉桿、手動數字輸入 `TextField`＋`套用`／Enter／失焦提交）；旋轉滑桿拖曳期間連動 `store.isActivelyRotating`。
   - `Packages/EditorCore/Tests/EditorCoreTests/EditorCoreTests.swift`：更新既有旋轉方塊案例並新增 3 組測試（共 14 項 EditorCore 測試，全 repo 31/31 通過）。

### PR #4 — `v1.0.22`（commit `572efdb`）
1. **特效參數全面擴充（維持 29 個內建特效 ID，預設值向下相容）**：
   - `Packages/EffectRegistry/Sources/EffectRegistry/BuiltinEffectCatalog.swift`：擴充 16 款特效參數（`turbulent_displace` 的 `aspectRatio`/`randomSeed`、`optics_compensation` 的 `scale`/`edgeMode`、`distort.transform` 的 `anchor`/`skew`/`edgeMode`、`motion_curve_blur` 的 `center`、`multi_octave_shake` 的 `phase`/`shutterAngle`/`wrapMode`、`chromatic_warp` 的 `angle`/`center`/`greenScale`/`wrapMode`、`blur.gaussian` 的 `blurDimensions`/`aspectRatio`、`blur.directional`/`zoom_radial` 的 `samples`/`edgeMode`、`color.basic` 的 `highlights`/`shadows`/`vibrance`/`tint`、`deep_bloom` 的 `originalMix`、`prism_glow` 的 `thresholdSmooth`/`aspectRatio`/`tint`/`originalMix`、`exposure_flicker` 的 `waveMode`/`bias`/`phase`、`vignette` 的 `roundness`/`center`、`film_grain` 的 `seed` 與 `monochrome` GPU 實裝、`generate.fill` 的 `blendMode`）。
   - 同步更新 6 個 `.metal` Shader（`TurbulentDisplace`、`MotionCurveBlur`、`DeepBloom`、`MotionBlurAndShake`、`ColorAndBlur`、`ExtendedEffects`）與 `EffectKernelProtocol.swift`（新增 `wrapModeCode` 輔助函式）。
2. **AE 級全屬性關鍵幀、自動插幀與特效堆疊管理**：
   - `App/MotionFX/App/EditorStore.swift`：新增 `TransformCurveChannel`（9 通道，含旋轉錨點）、`EffectParameterComponent`、`GraphCurveTarget`、`activeGraphTarget`；所有 Transform（含錨點）與特效參數支援碼錶 `< ◆ >`、自動插幀、連續 Undo 合併，以及特效上移／下移／複製／重設全部／刪除。
   - `App/MotionFX/EditorUI/Inspector/InspectorPanelView.swift`：於 Transform（含 `rotationAnchorSection`）加入 `transformKeyframeStrip`；特效堆疊支援多張同時展開、`◆ N` 徽章與選單；`parameterControlRow` 支援點擊直接輸入精確值、`vec2`/`vec3` 分量獨立曲線按鈕與 `bool`/`enumChoice` 定格（Hold）關鍵幀。
3. **曲線編輯器全面升級**：
   - `App/MotionFX/EditorUI/GraphEditor/GraphEditorView.swift`：串接 `store.activeGraphTarget`，新增動態選單（已建立關鍵幀／Transform 9 通道／各特效可動畫參數）、插值模式切換（貝茲／線性／定格，Value 與 Speed Graph 皆依模式繪製）、關鍵幀迷你時間列（`<`/`+ ◆`/`- ◆`/`>`/`清除`＋可點擊菱形跳轉選段）、全部 8 個 `CubicBezierCurve` 預設，並修正 `insertStarterKeyframes()` 為圖層本地時間。
4. **時間軸關鍵幀對齊與徽章**：
   - `App/MotionFX/EditorUI/Timeline/TimelineView.swift`：`keyframeTimes` 為 Transform（含 `anchorPoint`）與特效關鍵幀加上 `layer.startTime.seconds` 對齊至合成時間（保留 `timeRemap` 合成時間基準），並於片段條新增黃色 `◆ N` 徽章。
5. **單元測試（全 repo 33/33 通過）**：
   - 新增 `EditorCoreTests.testEffectPropertyValueBezierAndHoldKeyframeEvaluation`（15 項 EditorCore）與 `EffectRegistryTests.testExpandedEffectParametersDefaultsAndLegacyEvaluation`（5 項 EffectRegistry），另含 PresetArchive 6 項與 CurveMath 7 項。

### PR #5 — `v1.0.25`（commit `d719c74`）
1. **放大特效與 Transform 關鍵幀／曲線按鈕**（`InspectorPanelView.swift`）：共用大尺寸按鈕元件（`>= 32×30pt` 觸控熱區與圓角底框），放大 `parameterKeyframeHeader`（雙列排版）、`transformKeyframeStrip`、`.bool`/`.enumChoice` 定格菱形鈕與 `.vec2`/`.vec3` 分量曲線鈕。
2. **修正曲線／變速面板未拉開時字體重疊**（`EditorWorkspaceView.swift`、`GraphEditorView.swift`、`VelocityEditorView.swift`）：預設 `.large` detent 開啟並設 `.navigationBarTitleDisplayMode(.inline)`，外層包覆 `ScrollView`（拖曳手把／時間條鎖定捲動），隱藏 Sheet 重複標題列，並將 `targetAndModeRow` 拆為雙行。
3. **重構曲線編輯器三步式關鍵幀互動 ＋ 主時間軸快速增減關鍵幀**（`GraphEditorView.swift`、`TimelineView.swift`、`EditorStore.swift`）：新增視覺化片段迷你時間軸（播放頭磁吸拖曳、青色高亮編輯區段、比例菱形）、即時「當前時間＆參數數值滑桿」（移動播放頭拉動自動插幀、單筆 Undo）、畫布 `P0`/`P3` 實數角標與進度點、`< 2` 顆引導卡，以及時間軸 `<`/`＋關鍵幀`/`>` 快速控制組。
4. **特效卡片直接紅色垃圾桶刪除鈕**（`InspectorPanelView.swift`）：`effectStackCard` 標題列右側直接顯示獨立 `30×30pt` 紅色垃圾桶刪除鈕（支援 Undo 復原），保留 `⋯` 選單供順序移動／複製／重置全部。
5. **依素材類型過濾時間軸與屬性面板**（`TimelineView.swift`、`InspectorPanelView.swift`）：`.video` 顯示完整媒體與時間功能；`.image` 隱藏 `補幀`/`倒放`/`變速`；`.audio` 隱藏所有畫面功能並僅顯示音訊操作（`靜音/啟用`、`🎵 自動偵測節拍點`、`清除節拍點`、`刪除`）；Inspector 選取 `.audio` 時改顯示專屬音訊控制卡（音量 dB、靜音、節拍管理）。
6. **修正音訊匯入紅／藍標記與刪除殘留 Bug**（`RationalTime.swift`、`EditorStore.swift`、`TimelineView.swift`）：`BeatMarker` 新增 `sourceLayerID: UUID?`（`decodeIfPresent` 向下相容）；匯入音訊預設不自動鋪滿紅線（改手動偵測）；刪除音訊層於單一 Undo 交易內一併移除對應節拍並清空／重載波形（同步 Undo/Redo）；無 `.audio` 時隱藏底部波形列，有音訊時波形對齊 `[inPoint, outPoint]`。
7. **時間軸關鍵幀菱形互動**（`EditorStore.swift`、`TimelineView.swift`）：建立穩定 UUID 的 `TimelineKeyframeOwner` / `TimelineKeyframeCluster`（`< 0.015s` 聚合，拖曳越過其他幀不斷手勢），於 `.zIndex(20)` 提供 `26×26pt` 熱區、點擊選取＋同步曲線目標、長按 `0.22s` 拖曳改時間與時間碼 HUD（無 `.contextMenu`）。
8. **時間軸全域磁吸與 `TimelineSnapEngine`**（`TimelineSnapEngine.swift`、`EditorCoreTests.swift`、`EditorStore.swift`、`TimelineView.swift`、`GraphEditorView.swift`）：新增純 Swift `TimelineSnapEngine`（單點 `snap` 與雙邊 `snapClipMove`），接通至播放頭、片段長按移動、左右修剪、關鍵幀長按拖曳與曲線迷你時間軸，共用青色磁吸線與輕觸覺。
9. **單元測試（全 repo 35/35 通過）**：新增 `testBeatMarkerSourceLayerIDAndLegacyDecoding` 與 `testTimelineSnapEnginePointAndClipMoveSnapping`（17 項 EditorCore、5 項 EffectRegistry、6 項 PresetArchive、7 項 CurveMath）。

### PR #6 — `v1.0.29`（commit `7378fd4`）
1. **修復 iPadOS 27.3.1 點進專案（舊專案／新建專案）立即閃退的 `TypeDecoder` 堆疊溢位 Bug**：
   - **根因確認**（`MotionFX-2026-12-29-183254.ips`，`iPad16,3` / iPadOS 27.3.1 / `v1.0.25`）：主執行緒發生 `EXC_BAD_ACCESS` / `SIGSEGV`（撞到 1 MB Stack Guard `0x16ed64000-0x16ed68000`）。`InspectorPanelView.body` 透過 `__swift_instantiateConcreteTypeFromMangledNameV2` → `swift_getTypeByMangledName` 觸發連續 60+ 層遞迴 `swift::Demangle::TypeDecoder::decodeMangledType` / `decodeGenericArgs`。原因為 `InspectorPanelView` 將 25 個 `some View` 屬性／函式內聯在單一 struct，PR #5 新增的 `ViewThatFits` 把靜態 tuple 型別深度推爆堆疊上限。
   - **修復方式**：以**非泛型具體 `@MainActor private struct ...: View`** 名義型別防火牆全面重構：
     - `App/MotionFX/EditorUI/Inspector/InspectorPanelView.swift`：拆出 **27 個**非泛型具體 `View` struct（分頁、各卡片、特效列、`InspectorKeyframeNavGroup`、`InspectorKeyframeControlBar`、`InspectorIconButton`、`InspectorCurvePillButton`、`InspectorKeyframeCountBadge`、`InspectorNumericSliderRow` 等），`@State` / `@FocusState` 下放至對應 struct。
     - `App/MotionFX/EditorUI/GraphEditor/GraphEditorView.swift`：預防性拆出 **6 個**非泛型具體 `View` struct（`GraphEditorHeaderBar`、`GraphEditorTargetAndModeRow`、`GraphEditorMiniTimelineSection`、`GraphEditorValueControlSection`、`GraphEditorCanvasSection`、`GraphEditorFooterSection`）。
     - `App/MotionFX/EditorUI/Timeline/TimelineView.swift`：抽離 `TimelineSelectedLayerQuickActionsBar` 並移除重複未使用的 `interpolationLabel` / `upscalerMenuLabel`。
2. **切換 CI Runner 為 Apple Silicon `macos-26`（Xcode 26.6，`arm64`）**：
   - `.github/workflows/ios-build.yml` 與 `.github/workflows/release-ipa.yml`：由經常排隊滿 15 分鐘逾時的 `xcode-27` 改為 `runs-on: macos-26`（官方 Apple Silicon `arm64`，嚴禁 `macos-26-intel`），並在建置步驟加入 `uname -m == arm64` 硬性防護與自動選用最新 `/Applications/Xcode_26*.app`。

### PR #7 — `v1.0.32`（commit `af940b6`）
1. **直式內嵌底部檢視器面板（不覆蓋預覽與時間軸）**：
   - `App/MotionFX/EditorUI/Workspace/EditorWorkspaceView.swift`：新增獨立非泛型 `@MainActor private struct DockedPortraitInspectorContainer: View`，於 `iPadNarrowLayout` 與 `iPhonePortraitLayout` 開啟屬性／特效／超分時直接停靠在 `TimelineView` 下方，支援頂部拖曳調整高度（`@AppStorage("motionfx.layout.portraitInspectorHeightRatio")`）、雙擊重置與右上角「收合」。
   - `iPhonePortraitLayout` 的「特效」按鈕改為切換底部內嵌 `.effects` 分頁（不再彈出 `.effectPicker` modal sheet）；底部按鈕與 `iPadNarrowLayout` 面板鈕新增青色高亮狀態；橫向緊湊模式（`iPhoneLandscapeLayout`）保留 `showLandscapeInspectorSheet`。
2. **修復時間軸右側尺規與軌道頂部留白偏移**：
   - `App/MotionFX/EditorUI/Timeline/TimelineView.swift`：`timelineBody` 改為 `HStack(alignment: .top, spacing: 0)`，右側 `ScrollView([.horizontal, .vertical])` 以 `GeometryReader` 包裹並固定 `.frame(width: trackCanvasWidth, height: trackCanvasHeight, alignment: .topLeading)`；節拍垂直吸附線補上明確高度，`playheadIndicator(lineHeight:)` 貫穿整個可視時間軸高度，尺規與左側「圖層」標題切齊 `y = 0`。
3. **修復不可見磁吸按鈕與無效 `"magnet"` / `"magnet.fill"` SF Symbol**：
   - 全專案移除不存在的 `"magnet"`／`"magnet.fill"`（`TimelineView.swift`、`MetalCanvasView.swift`、`InspectorPanelView.swift`、`GraphEditorView.swift`），統一替換為 `"scope"`（`App/` 確認 `0` 殘留）。
   - 將時間軸磁吸開關抽離為 `TimelineSnapToggleButton`（常駐外框與 `"磁吸"` 文字膠囊按鈕，開／關皆清晰可見）。
4. **時間軸工具列去重與加寬縮放控制**：
   - 移除 `TimelineView.timelineToolbar` 中與上方 `transportBar` 重複的播放控制、時間碼、`scissors`、`trash` 與 `bookmark.fill`，快速動作欄與磁吸按鈕左移。
   - 抽離非泛型 `TimelineZoomControl`，將縮放滑桿由 `72pt` (`.mini`) 加寬至 `minWidth: 116, idealWidth: 156, maxWidth: 180` (`.small`, `.tint(.cyan)`)，`-`／`+` 按鈕點擊熱區加大至 `28×26pt`（同時解決單行內聯 Swift 型別推斷逾時）。

### PR #8 — v1.0.35

新增 16 款 Metal 效果與 4 組內建預設，效果目錄共 45 款。光流變速使用獨立時間取樣管線，其餘 44 款在效果分支檢查覆蓋。

### PR #9 — v1.0.38

屬性曲線編輯器改用單一 Metal 預覽，支援播放、逐格、長按移動關鍵幀與復原。此版曾以 Xcode 27.2 驗證。本次 #10 依任務指定使用 Xcode 26。

### PR #10 — v1.0.41

- 「屬性／特效／變速／超分」四分頁保留屬性曲線入口。變速支援 0.1–10 倍線性滑桿、7 組簡易曲線模板、專業 Speed Graph 與 Time Remap。展開時與屬性編輯器共用 GraphWorkspace。
- `ClipTimeMap` 統一預覽、影片匯出、預合成與音訊的來源時間。曲線啟用時停用線性倍率，簡易曲線透過 Simpson 積分換算片段時長。舊專案缺少風格資料時採專業模式。
- 影片與音訊可在裁切區間內倒放。預烘焙鍵加入時間原點及伸縮倍率。多選工具列僅提供建立複合片段與取消。
- `Project.createCompoundClip` 建立透明子合成，保留層序與內部關聯，同步平移變速點和時間重映射鍵。使用「進入編輯」與時間軸上方的父合成名稱往返。`AudioLayerPath` 依父層時間窗遞迴混音，深度上限為 4。

### PR #11 — v1.0.43

- 已修正專業速度曲線負倍率定格。舊版將位移加到裁切頭，負值會被限制在同一幀。現在依裁切範圍內第一個非零倍率決定起點，負速從尾端開始，正速從頭端開始，起始為 0× 時先定格。
- `VelocityIntegrator.BoundedPlayback` 在換向處扣除越界的位移。預覽拖曳、匯出和音訊取樣均可非順序查詢。速度持續朝範圍外移動時會停在邊界，換向後立即恢復播放。
- 專業 Speed Graph 的預烘焙雜湊加入 `signed-v2`，避免讀回舊版定格快取。驗證案例包含來源第 2 至 8 秒套用 −1×，播放中點應落在來源第 5 秒。

### PR #12 — v1.0.45

- 在 iPhone 和 iPad 的「＋」選單選擇「匯入影片」，可從「照片圖庫」或「檔案」加入影片。圖庫透過 PhotosPicker 選取單支影片，以 FileRepresentation 複製到暫存目錄，再交給 ProjectStorage 保存。不要求整個圖庫的讀取權限。
- 「＋ → 從影片提取音訊」提供相同兩種來源。AVFoundation 產生獨立 M4A，專案只加入音訊素材和一個音軌，沿用原有波形分析。節拍可於音軌上手動偵測。取消或影片沒有音軌時不建立圖層。
- SwiftPM 新增 MediaImportTests，使用一秒的黑畫面測試檔（無音軌或含低音量雜訊）驗證暫存清除、專案副本、M4A 軌道組成和無音軌錯誤。AVFoundation 測試需在 Apple 平台執行。

---

## 3. 核心架構與不可破壞之約定

1. **色彩管線**：
   - 影片解碼輸入紋理保持 `.bgra8Unorm_srgb`（`MediaDecodeActor.swift`、`VideoExporter.swift`），內部於線性 FP16 合成。
   - `Compositor.metal` 的 `output_transform_kernel` 必須維持 `access::sample` 雙線性 UV 縮放與 HDR-only `softCompressHDR`（**禁止對 SDR `[0, 1]` 跑 ACES tone map**）。
   - `RenderActor.clearTexture` 必須維持 `srgbToLinear` 預乘。
   - `VideoExporter` 輸出給 `AVAssetWriter` 的 `CVPixelBuffer` 必須維持 `.bgra8Unorm`（不可改 sRGB，否則會雙重 gamma）。
2. **座標、縮放樞紐與自動貼合**：
   - `.video` / `.image` 透過 `LayerTransformResolver.contentToWorldMatrix` 自動貼合置中；所有圖層皆以**素材中心點**為固定縮放基準（不可更改），並繞自訂 `anchorPoint`（相對素材中心點偏移，視窗範圍夾緊於 `[0, width] × [0, height]`）旋轉。
   - `.solid` / `.shape` / `.text` / `.precomp` / `.null` / `.adjustment` / `.audio` 維持 `usesAutoFit = false` 以保護既有測試與自訂色塊行為。
   - `fitLayerToCanvas` 必須使用 `LayerTransformResolver.baseFittedSize(...)`。
3. **資料模型向下相容**：
   - `LayerModels.swift` 與 `ProjectModels.swift` 新增欄位一律以 `decodeIfPresent` 搭配合理預設值解碼，並在 `EditorCoreTests.swift` 補齊舊版 JSON 解碼測試。
4. **磁吸與 Undo 交易**：
   - 所有即時磁吸輔助線統一寫入 `EditorStore.activeSnapGuides`，不要在 View 中另建私有 `@State`。
   - 連續拖曳／滑桿一律使用 `beginContinuousEdit` / `applyContinuousEdit` / `commitContinuousEdit` 合併為單筆 Undo。
5. **時間軸手勢分層**：
   - 左右 Trim 手把使用 `.highPriorityGesture(DragGesture(minimumDistance: 2, coordinateSpace: .named("timelineTracks")))`。
   - 片段中段移動使用 `LongPressGesture(minimumDuration: 0.25).sequenced(before: DragGesture)`。
   - **禁止恢復片段上的 `.contextMenu`**（會與長按拖曳衝突；快速操作已統一放至時間軸上方工具列）。
6. **Shader / Exporter 對齊**：
   - `LayerCompositeParams` 在 Swift（`RenderActor.swift`）與 MSL（`Compositor.metal`）必須保持 96-byte struct 對齊一致。
   - `VideoExporter` 僅輸出 MP4（H.264 / HEVC，`500...100,000 kbps`，AAC `128 / 192 / 256 / 320 kbps`）。
7. **跨平台編譯防護**：
   - 所有 `UIKit` 專屬 API（如 `UIImpactFeedbackGenerator`、`keyboardType`）必須包在 `#if canImport(UIKit)` 內，確保 Swift 6 package 測試在非 UIKit 環境皆可編譯。
8. **大型 SwiftUI 面板型別深度防火牆**：
   - 在 `InspectorPanelView`、`GraphEditorView`、`TimelineView` 等大型視圖新增區塊或使用 `ViewThatFits` 時，**必須拆為非泛型具體 `@MainActor private struct ...: View`**（**不可**使用泛型 wrapper `struct Foo<Content: View>`，也不要把大量 `some View` 屬性堆疊在單一 struct 中），避免 Swift runtime `TypeDecoder` 遞迴深度爆破主執行緒 1 MB 堆疊。

---

## 4. 開發環境、建置與發布流程

- Linux 可安裝 Swift 執行套件測試。iOS Release 使用 GitHub Actions 的 `macos-26`，工作流程會檢查 `arm64` 與 Xcode 26 主版本。禁止改用 Intel。
- **工程檔生成**：專案使用 XcodeGen（`project.yml`）產生 `.xcodeproj`，`AppIcon` 位於 `App/MotionFX/Resources/Assets.xcassets/AppIcon.appiconset/`。
- **CI 與靜態檢查**（`.github/workflows/ios-build.yml`）：
  - Step 1 會執行靜態特效覆蓋與 MSL 語法檢查（46 款目錄、45 個 GPU 效果分支含 `key.color_mask`、46 個 Metal 核心對齊、0 HLSL 關鍵字）。
  - 接著執行 `uname -m == arm64` 檢查與 Xcode 26 選取、`swift build --build-tests`、`swift test --skip-build`、`xcodegen generate`、`xcodebuild build`（Release iOS unsigned）並上傳 `MotionFX-unsigned-ipa` artifact。
- **Release 發布流程**（`.github/workflows/release-ipa.yml`）：
  - 每次成功建置後會自動建立獨立版本標籤 **`v<APP_VERSION>`**（並標記 `--latest`），保留所有歷史 GitHub Release 與正確的 `published_at` 發布時間（不再覆寫同一個 `latest` tag）。
  - Release Notes 會優先從根目錄 `CHANGELOG.md` 擷取對應 `## [v<APP_VERSION>]` 區段（發布前建議先補上更新說明），否則自動退回 `$TARGET` 的 commit 標題。
  - `altsource/apps.json` 會將新版本插入 `versions` 最上方並保留最多 30 筆歷史版本。
  - 若欲直接複用已通過驗證的 PR 建置產物（確認 PR 驗證過的 commit 與 `main` merge commit git tree SHA 完全相同），可手動觸發並取消重複的 `main` push 建置：
    ```bash
    gh workflow run release-ipa.yml -R joey971018yt/MotionFX --ref main \
      -f run_id=<已通過的_ios-build_run_id> \
      -f target_commit=<main_merge_commit_sha>
    ```
  - **純文件更新推送 `main` 時**，commit message 請加上 `[skip ci]`，避免觸發不必要的雲端建置。
- **版本命名規則（SemVer `MAJOR.MINOR.PATCH`）**：
  - 單一來源為根目錄 [`VERSION`](../VERSION)（與 `project.yml` 的 `MARKETING_VERSION` 同步），可透過 `./scripts/bump-version.sh` 調整：
    - **修復 Bug（第二個小數點後 Patch）**：`./scripts/bump-version.sh patch`（例：`1.0.45` → `1.0.46`）
    - **新增少數功能（第一個小數點後 Minor）**：`./scripts/bump-version.sh minor`（例：`1.0.45` → `1.1.0`）
    - **大規模整改／架構與 UI 重塑（第一位大版本號 Major）**：`./scripts/bump-version.sh major`（例：`1.x.y` → `2.0.0`）
  - `CFBundleVersion`（`buildVersion`）永遠維持 `github.run_number` 單調遞增，`altsource/apps.json` 以 SemVer 數值排序，確保 BariStore / AltStore / SideStore 偵測更新零影響；若忘記更新 `VERSION`，CI 會自動遞增 `PATCH` 避免撞號。

---

## 5. 下一個 Agent 快速起步指令

1. 確認當前在最新 `main` 分支且工作區乾淨：
   ```bash
   git status -sb && git log -n 3 --oneline
   ```
2. 修改前先閱讀本文件第 3 節（不可破壞之架構約定，特別是第 8 條大型 SwiftUI 面板非泛型具體 struct 防火牆）。
3. 開發完成後依變更規模執行 `./scripts/bump-version.sh patch|minor|major` 並同步更新 `CHANGELOG.md`，切新分支開 PR，待 `iOS Build & Test (Xcode 26)`（`macos-26` Apple Silicon `arm64`）通過後再合併並發布新 Release。

---

## 6. 任務狀態

PR #1 至 #15 已合併並發布。**PR #15（`v2.1.0`，build `56`）**完成：
- 移除新建專案預設「主背景圖層」（空時間軸附引導提示）。
- 修正圖層堆疊邏輯為 AE 標準由上而下（`layers[0]` 為時間軸最上方／畫面最前景，`UndoHistory.addLayer` 插入 index `0`，`RenderActor.renderComposition` 以 `comp.layers.reversed()` 由底層畫至頂層）。
- 強化時間軸關鍵幀與播放頭雙向磁吸（納入蒙版關鍵幀至 `TimelineKeyframeOwner` 與磁吸目標、`14pt` 半徑、`34pt` `highPriorityGesture` 播放頭熱區、拖曳關鍵幀時播放頭保持靜止 `syncPlayhead: false`、對齊／吸附外框高亮）。
- 修正 RIFE 模型 Lite（`4.8 MB` `singletonstudio/RIFE-CoreML`）與進階變速版（`9.0 MB` `jc-builds/LiquidInbetween`）容量順序。
- 範本預設「套用」改為開啟 `PresetApplyTargetSheet`，可指定套用至哪個專案與哪個畫面圖層（或新增置頂調整圖層）。

Xcode 26.6 Apple Silicon 建置成功、**77/77** 測試全部通過。

實機驗收時可確認：新建專案無「主背景圖層」、多圖層疊放上下順序與調整圖層效果、關鍵幀與時間線雙向磁吸高亮、RIFE 模型大小順序（Lite 4.8 MB < 進階 9.0 MB），以及範本套用選擇目標專案與圖層流程。
