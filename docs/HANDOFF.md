# MotionFX Agent 接力交接文件 (`HANDOFF.md`)

> 最後更新：2026-12-29（`main` 分支已同步最新功能與 Release，無未合併 PR、無待辦開發分支）

## 1. 當前最新狀態

- **GitHub Repository**：`joey971018yt/MotionFX`（本地路徑：`/home/antigravity/joey971018yt/MotionFX`）
- **目前主分支**：`main`
- **最新功能合併 Commit**：`572efdb`（`572efdbae0164020133bcd8cc415b6603555e408`，PR #4 squash merge）
- **先前功能合併 Commit**：`b68142b`（PR #3，`v1.0.18`）、`092e628`（PR #2，`v1.0.16`）、`8be19c1`（PR #1，`v1.0.15`）
- **最新 GitHub Release**：[MotionFX v1.0.22 (Xcode 27 · Unsigned IPA)](https://github.com/joey971018yt/MotionFX/releases/tag/latest)
  - **Tag**：`latest`（Build `22`）
  - **檔案**：`MotionFX-unsigned.ipa`（`4,435,636` bytes，約 `4.23 MB`）
  - **SHA-256**：`1778625623b0cd5cc89a8874108890398f209b0a2aec6102d358f4a6034e020c`
  - **BariStore / AltStore / SideStore 自動更新來源**：`https://raw.githubusercontent.com/joey971018yt/MotionFX/altsource/apps.json`（已同步更新至 `v1.0.22`）
- **相關連結與 CI 紀錄**：
  - [PR #1](https://github.com/joey971018yt/MotionFX/pull/1)（已合併為 `8be19c1`）· Xcode 27 CI：`52437389101` · Release：`52437978029`
  - [PR #2](https://github.com/joey971018yt/MotionFX/pull/2)（已合併為 `092e628`）· 驗證通過的 Xcode 27 CI：[Run 52441939230](https://github.com/joey971018yt/MotionFX/actions/runs/52441939230)（`3m53s`，28/28 測試通過，0 錯誤／0 警告）· Release 發布：[Run 52445710591](https://github.com/joey971018yt/MotionFX/actions/runs/52445710591)（`15s` 成功）
  - [PR #3](https://github.com/joey971018yt/MotionFX/pull/3)（已合併為 `b68142b`）· 驗證通過的 Xcode 27 CI：[Run 52451311944](https://github.com/joey971018yt/MotionFX/actions/runs/52451311944)（31/31 測試通過，0 Swift 錯誤／0 警告）· Release 發布：[Run 52454053144](https://github.com/joey971018yt/MotionFX/actions/runs/52454053144)（`10s` 成功）
  - [PR #4](https://github.com/joey971018yt/MotionFX/pull/4)（已合併為 `572efdb`）· 驗證通過的 Xcode 27 CI：[Run 52464794981](https://github.com/joey971018yt/MotionFX/actions/runs/52464794981)（`4m30s`，33/33 測試通過，0 Swift／Metal 錯誤與警告）· Release 發布：[Run 52465588213](https://github.com/joey971018yt/MotionFX/actions/runs/52465588213)（`9s` 成功）
  - 備註：PR #4 前兩次分別修正 `MotionBlurAndShake.metal:156` 的 `max()` 少參數筆誤與 `EditorStore.swift:2393` 的 `Int.clamped`（誤撞 SwiftUI `package` 級別方法）後通過；因 `git diff 29b75a3 572efdb` 完全為空，直接從 `52464794981` 透過 `workflow_dispatch` 發布 `v1.0.22`（並取消重複的 `main` push 建置 `52465556953`）。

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
   - 所有 `UIKit` 專屬 API（如 `UIImpactFeedbackGenerator`、`keyboardType`）必須包在 `#if canImport(UIKit)` 內，確保 Swift 6 package 測試在非 UIKit 環境與 Xcode 27 皆可編譯。

---

## 4. 開發環境、建置與發布流程

- **遠端 Linux VM 限制**：環境中沒有安裝 `swift` 或 `xcodebuild`，所有 Swift 編譯、單元測試與 iOS 打包皆透過 GitHub Actions 雲端 **Xcode 27**（`runs-on: xcode-27`）執行。
- **工程檔生成**：專案使用 XcodeGen（`project.yml`）產生 `.xcodeproj`，`AppIcon` 位於 `App/MotionFX/Resources/Assets.xcassets/AppIcon.appiconset/`。
- **CI 與靜態檢查**（`.github/workflows/ios-build.yml`）：
  - Step 1 會執行靜態特效覆蓋與 MSL 語法檢查（28/29 特效、kernel 對齊、0 HLSL 關鍵字）。
  - 接著執行 `swift build --build-tests`、`swift test --skip-build`、`xcodegen generate`、`xcodebuild build`（Release iOS unsigned）並上傳 `MotionFX-unsigned-ipa` artifact。
- **Release 發布流程**（`.github/workflows/release-ipa.yml`）：
  - PR 合併至 `main` 後會自動觸發 `ios-build.yml`；成功後自動觸發 `release-ipa.yml` 更新 GitHub Release `latest` 與 BariStore `altsource/apps.json`。
  - 若 `main` push 的 hosted `xcode-27` 執行節點因排隊逾時被取消（且確認 PR 驗證過的 commit 與 `main` merge commit 程式碼 diff 為空），可改用手動觸發：
    ```bash
    gh workflow run release-ipa.yml -R joey971018yt/MotionFX --ref main \
      -f run_id=<已通過的_ios-build_run_id> \
      -f tag=latest \
      -f target_commit=<main_merge_sha>
    ```
  - **純文件更新推送 `main` 時**，commit message 請加上 `[skip ci]`，避免觸發不必要的 Xcode 27 建置。

---

## 5. 下一個 Agent 快速起步指令

1. 確認當前在最新 `main` 分支且工作區乾淨：
   ```bash
   git status -sb && git log -n 3 --oneline
   ```
2. 修改前先閱讀本文件與對應模組（勿覆蓋上述第 3 節架構約定）。
3. 開發完成後切新分支開 PR，待 `iOS Build & Test (Xcode 27)` 通過後再詢問／依使用者指示合併並發布新 Release。
