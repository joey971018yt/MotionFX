# MotionFX Agent 接力交接文件 (`HANDOFF.md`)

> 最後更新：2026-12-29（`main` 分支已發布 `v1.0.22`；**第 6 節已寫入下一輪 PR #5 的 8 項問題定位與詳細改動藍圖，待下一個 Agent 接力實作**）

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
2. 修改前先閱讀本文件第 3 節（不可破壞之架構約定）與下方 **第 6 節（待辦 8 項問題定位與詳細改動藍圖）**。
3. 切新分支（例如 `feat/ux-timeline-keyframes-snap-audio-cleanup`）開發與補齊單元測試，開 **PR #5** 並待 `iOS Build & Test (Xcode 27)` 通過後合併發布新版 IPA。
4. **特別提醒（使用者指定交付物）**：完成第 6 節全部修改後，**必須在回覆中額外生成一份清楚易懂的《MotionFX 曲線編輯器與關鍵幀完整邏輯解釋＆教學說明書》**給使用者。

---

## 6. 待辦接力任務（PR #5）：8 項問題定位與詳細改動藍圖（已定位、待實作）

> 狀態：**僅完成問題定位與架構設計，尚未修改程式碼**（`main` 目前維持 `v1.0.22` 乾淨狀態）。下一個 Agent 請直接依下列 8 點逐項實作。

### 待辦 1：特效面板的關鍵幀和關鍵幀曲線按鈕做大一點
- **問題定位**：
  - `App/MotionFX/EditorUI/Inspector/InspectorPanelView.swift` 的 `parameterKeyframeHeader`（L1566–1706）：碼錶 `timer`（`10pt`）、上一幀 `chevron.left`（`8.5pt`）、關鍵幀 `diamond`（`9pt`）、下一幀 `chevron.right`（`8.5pt`）、曲線按鈕 `point.topleft.down...`（`10pt`）與重置鈕（`9.5pt`）全部使用 `.buttonStyle(.plain)` 且**無 `frame` / `padding` / 底框**，實際觸控熱區僅約 `9×10 pt`。
  - 同檔案 `.bool`（L1808–1820）、`.enumChoice`（L1858–1870）的 `diamond` 按鈕（`9pt`），`.vec2`（L1953–1962、L1994–2003）與 `vec3ChannelSlider`（L2159–2168）的分量曲線按鈕（`9pt`），以及 Transform 區的 `transformKeyframeStrip`（L1211–1286）皆有相同過小問題。
- **詳細改動方向**：
  1. 建立共用的大尺寸按鈕輔助元件（圖示放大至 `14–15pt`，每顆按鈕強制 `.frame(minWidth: 32, minHeight: 30)`、圓角底色 `Color.white.opacity(0.08)`／啟用態 `Color.cyan.opacity(0.22)` 或 `Color.yellow.opacity(0.22)`，並加 `.contentShape(Rectangle())`）。
  2. 曲線按鈕改為醒目的膠囊／圓角方塊（例如 `Image + "曲線"` 或 `34×30pt` 高對比青色按鈕）；若單行同時放參數名、數值與大按鈕在窄面板過擠，將 `parameterKeyframeHeader` 拆為雙層或左名右控清晰排版。
  3. 同步放大 `.vec2` / `.vec3` 分量曲線按鈕、`.bool` / `.enumChoice` 定格關鍵幀按鈕與 `transformKeyframeStrip` 的碼錶／`< ◆ >`／曲線按鈕至 `≥ 30×30pt`。

### 待辦 2：特效曲線面板沒拉開時字體重疊
- **問題定位**：
  - `App/MotionFX/EditorUI/Workspace/EditorWorkspaceView.swift`（L988–1011）：`.graphEditor` 與 `.velocityEditor` 的 `.sheet` 設定為 `.presentationDetents([.medium, .large])`，SwiftUI 預設以半高 **`.medium`（沒拉開時可用高度僅約 260–310pt）** 開啟，且未設 `.navigationBarTitleDisplayMode(.inline)`（大標題列佔約 96pt），而 `GraphEditorView.headerBar`（L299–342）又重複渲染了一列標題與關閉鈕。
  - `App/MotionFX/EditorUI/GraphEditor/GraphEditorView.swift`（L272–282）：`body` 為**無 `ScrollView` 的固定 `VStack(spacing: 10)`**，內含 7 列元件且 `graphCanvasContainer`（L872）強制 `.frame(minHeight: 200, maxHeight: 300)`，總最小高度 `> 510pt`；在 `.medium` 半高下，上下 6 列文字控制列被 `GeometryReader(minHeight: 200)` 強行擠壓重疊。（`VelocityEditorView.swift` L81–95 亦同樣缺少 `ScrollView`。）
  - 此外 `GraphEditorView.targetAndModeRow`（L353–447）把「長名稱目標 `Menu`＋`Stepper` 區段＋X/Y 分離或特效單位徽章」塞在同一列 `HStack`，窄寬度時水平也會擠壓。
- **詳細改動方向**：
  1. 於 `EditorWorkspaceView.swift` 為 `.graphEditor` 與 `.velocityEditor` 加上 `.navigationBarTitleDisplayMode(.inline)`，並綁定 `selection: $activeSheetDetent` 預設以 `.large` 開啟（仍保留 `[.medium, .large]` 供下拉半屏預覽）。
  2. 於 `GraphEditorView.swift` 與 `VelocityEditorView.swift` 最外層包上 `ScrollView(.vertical, showsIndicators: true)`，確保下拉至 `.medium` 或橫向窄高時**可捲動、絕不重疊**；當以 Sheet 開啟時隱藏 `headerBar` 重複的標題與 `xmark`（複製／貼上移至 `.toolbar` 或緊湊列）。
  3. 將 `targetAndModeRow` 拆為兩行（第 1 行：全寬度「目標屬性選擇器」；第 2 行：區段切換＋維度分離／特效徽章，均加 `.lineLimit(1)`）。

### 待辦 3：重構曲線編輯器關鍵幀互動 + 時間軸直覺增減/選取關鍵幀 + 產出教學說明書
- **問題定位**：
  - `GraphEditorView.swift`（L453–557）：目前僅有抽象的 `<`、`+ ◆ / - ◆`、`>` 與純秒數膠囊，**既不能在曲線面板內拖動時間軸播放頭，也不能直接調整該時間點的參數數值**；直接按 `+ ◆` 只會插入與前一幀相同數值（`Δv = 0`）的關鍵幀，畫面不會產生任何動畫變化，用戶也看不出正規化 `(0,0) → (1,1)` 曲線對應哪兩顆關鍵幀與實際數值。
  - `TimelineView.swift` 主時間軸也缺少一鍵增減關鍵幀的直覺入口。
- **詳細改動方向**：
  1. **主時間軸直覺增減關鍵幀（`TimelineView.swift`）**：於時間軸工具列／快速動作列提供清楚的 **`＋關鍵幀` / `刪除關鍵幀`** 與 **`<` `>` 跳轉關鍵幀** 按鈕（與目前選取的關鍵幀或 `activeGraphTarget` 連動）。
  2. **升級 `GraphEditorView` 為直覺三步式關鍵幀＋曲線介面**：
     - **視覺化片段迷你時間軸（Mini-Timeline Scrubber）**：繪製對應片段 `[入點 ... 出點]` 的橫向時間軌，顯示**可拖曳的播放頭指針**、依時間比例排列的**關鍵幀菱形 `◆`**，並以**青色高亮區間標示目前正在編輯曲線的區段 `[◆ i ──► ◆ i+1]`**（點擊任意兩顆關鍵幀之間即可切換區段，點擊／拖曳軌道即可移動播放頭並支援磁吸）。
     - **即時「當前時間＆參數數值滑桿」＋白話按鈕**：在迷你時間軸下方直接提供當前目標屬性的**數值調整滑桿／控制項**與明確按鈕 **`＋ 在此時間新增關鍵幀`**／**`刪除此關鍵幀`**。當該屬性已有關鍵幀時，移動播放頭並拉動此數值滑桿即**自動在該時間點新增／更新關鍵幀**（如同 AE / CapCut 直覺流程）。
     - **畫布實數標註與空狀態教學引導**：在 Value Graph 左下 `P0` 與右上 `P3` 標出該區段起終點的真實時間與數值（例如 `0.00s → 10.0`、`1.20s → 85.0`），並繪製隨播放頭移動的曲線進度點；當關鍵幀 `< 2` 顆時，顯示清楚的「① 移至起點按＋新增關鍵幀 → ② 移至終點拉動數值滑桿自動產生第 2 幀 → ③ 拖曳青／橘手把控制快慢」引導卡與「一鍵建立起終示範關鍵幀」按鈕。
  3. **必交說明書**：改完後在回覆中產出完整的**《MotionFX 曲線編輯器與關鍵幀邏輯解釋＆教學說明書》**（含關鍵幀與區段原理、`Value Graph` vs `Speed Graph` 差異、`Out / In` 貝茲手把與 `Smooth / Broken`、`Linear / Bezier / Hold` 與 `Overshoot` 實戰步驟）。

### 待辦 4：在素材上新增的特效新增刪除功能（而不是只有關閉開關）
- **問題定位**：
  - `App/MotionFX/EditorUI/Inspector/InspectorPanelView.swift` 的 `effectStackCard`（L1447–1533）：卡片標題列表面只有左側 `Toggle` 啟用／關閉開關，刪除功能僅藏在微小的 `⋯`（`ellipsis.circle`）選單內，極難發現。
- **詳細改動方向**：
  - 在 `effectStackCard` 標題列右側**直接顯示獨立、醒目的紅色垃圾桶刪除按鈕**（`Image(systemName: "trash")`，`30×30pt` 圓角紅底 `Color.red.opacity(0.15)`＋`Color.red` 圖示），點擊直接執行 `expandedEffectIDs.remove(effect.id); store.removeEffect(layerID: layer.id, effectID: effect.id)`（可透過 Undo 一鍵復原）；同時保留 `⋯` 選單供上移／下移／複製／重置全部參數使用。

### 待辦 5：時間軸控制列依素材類型（影片／圖片／音訊）精準過濾功能按鈕
- **問題定位**：
  - `App/MotionFX/EditorUI/Timeline/TimelineView.swift` 的 `selectedLayerQuickActionsBar(for:)`（L385–533）：`補幀`（L388）、`超分`（L419）、`變速`（L446）、`曲線`（L453）、`MB`（L504）完全未檢查 `layer.type`；`倒放`（L460）也對 `.audio` 顯示。
  - 另 `InspectorPanelView.swift` 的 `propertiesTabContent`（L110–198）選取 `.audio` 時也誤顯示混合模式、動態模糊、Transform 與水平／垂直反轉。
- **詳細改動方向**：
  1. 於 `TimelineView.selectedLayerQuickActionsBar(for layer: Layer)` 嚴格套用顯示矩陣：
     - **影片素材（`.video`）**：顯示 `裁切`、`超分`、`補幀`、`倒放`、`變速`、`曲線`（及 `反轉`、`MB`、`顯示/隱藏`、`刪除`）。
     - **圖片素材（`.image`）**：**不顯示** `補幀`、`倒放`、`變速`；顯示 `裁切`、`超分`、`曲線`（及 `反轉`、`MB`、`顯示/隱藏`、`刪除`）。
     - **音訊素材（`.audio`）**：**不顯示任何影片／畫面相關功能**（隱藏 `裁切`、`超分`、`補幀`、`倒放`、`變速`、`曲線`、`反轉`、`MB`）；僅顯示音訊適用操作（如 `靜音/啟用`、`自動踩點/清除節拍點`、`刪除`）。
     - **其他圖層（`.solid`、`.shape`、`.text`、`.adjustment`、`.null`、`.precomp`）**：不顯示影片專屬的 `裁切`、`超分`、`補幀`、`倒放`、`變速`（並依使用者規則將上述六顆媒體快捷鈕嚴格對應影片／圖片規則，避免背景色塊與空物件出現不適用按鈕）。
  2. 同步於 `InspectorPanelView.propertiesTabContent`：當 `layer.type == .audio` 時隱藏混合模式、動態模糊、Transform、翻轉與裁切區塊，改顯示音訊專屬控制卡（音量 `volumeDB` 滑桿、靜音開關、節拍標記管理）。

### 待辦 6：音訊匯入產生的紅／藍不明標記與刪除音訊後未消失 Bug
- **問題定位**：
  - **紅色標記來源**：`EditorStore.importMedia`（L2084–2091）匯入音訊時自動呼叫 `analyzeAudioAsset(..., replaceAutoBeats: true)`（L3407–3450），將 `AudioWaveformAnalyzer.detectBeatMarkers` 偵測到的 `#FF453A` 紅色 `BeatMarker(isAutoDetected: true)` 寫入 `project.beatMarkers`，在尺規（紅倒三角，L939）、軌道區（全高紅直線，L320）與底部波形帶（紅直線，L1305）同時畫出，無任何說明或開關。
  - **藍色標記來源**：`analyzeAudioAsset` 寫入 `store.waveformPeaks`（180 個振幅柱），而時間軸底部固定的 `TimelineWaveformStrip`（L309–316、L1270–1315）永遠顯示並以藍綠色 `Color.teal` 畫出直立短柱，且錯誤鋪滿 `0...compositionDuration` 而非對齊音訊片段範圍。
  - **刪除不消失根因**：`EditorStore.deleteLayer(id:)`（L578–600）僅移除 `Layer`，**未清除 `project.beatMarkers` 中的自動節拍點、未清空 `store.waveformPeaks = []`、也未取消進行中的 `audioAnalysisTask`**。
- **詳細改動方向**：
  1. 在 `BeatMarker`（`Packages/EditorCore/Sources/EditorCore/RationalTime.swift` L105）新增選填 `public var sourceLayerID: UUID? = nil`（使用 `decodeIfPresent` 保持舊檔相容）。
  2. 修正 `EditorStore.deleteLayer(id:)`：取消對應 `audioAnalysisTask`；在**同一個 `document.mutate(label: "刪除圖層")` Undo 交易**中同時移除圖層與屬於該圖層的 `beatMarkers`（若刪除後合成內已無任何 `.audio` 圖層，一併清除所有 `isAutoDetected == true` 的節拍標記）；若無剩餘 `.audio` 圖層則立即設 `waveformPeaks = []`（若有其他音訊層則重載該層波形），並在 `undo()` / `redo()` 後同步刷新 `waveformPeaks`。
  3. **改善視覺與可控性**：
     - 當合成內**沒有 `.audio` 圖層時，完全隱藏底部 `waveformHeaderCell` 與 `TimelineWaveformStrip`**；有音訊時將波形對齊該音訊層的 `[inPoint, outPoint]`（或直接畫在 `.audio` 軌道片段條內）。
     - 匯入音訊預設**只載入波形、不自動鋪滿紅色節拍線**；於音訊素材快速動作列與屬性面板提供明確中文按鈕 **`🎵 自動偵測節拍點`** 與 **`清除節拍點`**，讓使用者清楚知道用途並可隨時開關／隨音訊刪除自動消失。

### 待辦 7：時間軸上的關鍵幀圖示支援「點擊選取」與「長按拖曳」
- **問題定位**：
  - `TimelineView.swift` 的 `TimelineTrackRowView`（L975–1005、L1182–1191）：`keyframeTimes` 僅回傳去重後的 `[Double]` 秒數（無關鍵幀 ID 與屬性來源），且菱形僅 `7×7pt` 並設定了 **`.allowsHitTesting(false)`**，完全無法互動。
- **詳細改動方向**：
  1. **關鍵幀群集識別模型**：於 `EditorStore.swift` 定義 `TimelineKeyframeOwner`（涵蓋 `transform` 9 通道、`effectParameter(effectID:key:keyframeID:)`、`timeRemapKeyframe(UUID)`、`timeRemapSpeedPoint(UUID)`）與 `TimelineKeyframeCluster`（將同圖層相距 `< 0.015s` 的關鍵幀聚為一顆菱形；**`id` 必須使用穩定關鍵幀 `UUID` 字串，不可用陣列 offset 或秒數**，避免拖曳越過其他關鍵幀時手勢中斷），並新增 `selectedTimelineKeyframeMembers: Set<TimelineKeyframeOwner>`。
  2. **點擊選取**：將關鍵幀渲染於 `TimelineTrackRowView` `ZStack` 最上層（`.zIndex(20)`），提供 `26×26pt` 透明觸控熱區與 `10×10pt`（選取態 `12×12pt` 青色白邊發光）菱形圖示。單擊時：選取該圖層與該關鍵幀群集、播放頭跳至該關鍵幀時間、同步 `store.activeGraphTarget` 至該屬性，並支援一鍵刪除該關鍵幀或開啟曲線。
  3. **長按拖曳改時間**：於關鍵幀 `26×26pt` 熱區掛載 `LongPressGesture(minimumDuration: 0.22).sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named("timelineTracks")))`（不影響片段中段長按移動、左右 Trim 手把與 ScrollView 捲動，**嚴禁使用 `.contextMenu`**）。長按啟動 `beginContinuousEdit(label: "移動關鍵幀時間")`＋觸覺回饋；拖曳中經由第 8 點磁吸引擎吸附並即時更新 `members` 時間（Transform／特效寫入 `newCompTime - layer.startTime` 並重排 `keyframes`，`timeRemap` 寫入合成時間）與上方時間碼 HUD；放開時 `commitContinuousEdit()`。

### 待辦 8：時間軸（播放頭／素材片段／修剪）與時間軸關鍵幀全面磁吸
- **問題定位**：
  - `TimelineView.swift` 目前磁吸不完整且綁死節拍：
    1. 播放頭拖曳 `snappedTime(for:)`（L847–860）：`guard snapToBeats, !sortedBeats.isEmpty` 導致**無節拍標記時播放頭完全無磁吸**（不吸片段頭尾、不吸關鍵幀、無輔助線）。
    2. 片段移動 `snappedClipInPoint`（L732–770）：**不會吸附其他片段的入點／出點、不會吸關鍵幀、不會吸 `0s`／合成尾端，也不顯示青色磁吸線**。
    3. 片段修剪 `snappedTrimTime`（L683–719）：未納入關鍵幀時間點。
    4. 關鍵幀拖曳：尚無磁吸。
- **詳細改動方向**：
  1. 在 `Packages/EditorCore` 新增純 Swift 可測試的 **`TimelineSnapEngine`**（類似 `AnchorSnapEngine`），並將 `TimelineView` 工具列的 `snapToBeats` 升級為**全域時間軸磁吸開關（`isTimelineSnapEnabled`，預設 `true`）**，共用單一青色垂直磁吸線 `activeTimelineSnapLineTime: Double?` 與輕觸覺回饋。
  2. **統一磁吸目標池（吸附半徑 `10.0 / pixelsPerSecond` 秒）**：
     - `0.0s` 與合成總時長 `compositionDuration`
     - 播放頭 `playheadTime`（拖曳播放頭自身時排除）
     - 所有圖層片段的 `inPoint` 與 `outPoint`（移動／修剪片段自身時排除自身；**拖曳關鍵幀時保留所屬片段自身的 `inPoint` 與 `outPoint`**，方便關鍵幀貼齊片段起終點）
     - 所有圖層的**關鍵幀時間點**（拖曳關鍵幀群集時排除自身 `members`，支援同層／跨層關鍵幀對齊，亦讓播放頭與片段剪輯能精準吸附關鍵幀）
     - 節拍標記 `beatMarkers`
  3. 全面接通至 **① 播放頭拖曳、② 片段長按移動（入點與出點雙邊最近距離吸附）、③ 片段左右 Trim 修剪、④ 時間軸關鍵幀長按拖曳（及 `GraphEditorView` 迷你時間軸）**，並於 `EditorCoreTests.swift` 新增 `TimelineSnapEngine` 單元測試。
