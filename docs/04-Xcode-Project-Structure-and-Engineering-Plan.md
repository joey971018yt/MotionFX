# 04｜Xcode 專案結構、Swift 6 並發架構與工程開發計畫

- **文件版本**：v1.0
- **開發工具**：Xcode 26+、Swift 6（開啟 Strict Concurrency Checking）、Swift Package Manager（模組化切分）。
- **最低目標**：`iOS(.v26)`、`iPadOS` 共用 Universal Target。

---

## 1. 模組化專案目錄結構

採用 **Local Swift Packages** 將「**純 Swift 跨平台核心模組**（可在 Linux CI / Mac 上秒跑單元測試）」與「**iOS 26 原生硬體與 UI 模組**」徹底切開：

```text
ios-ae-editor/
├── README.md
├── docs/                                    # 完整規劃與架構規格文件
│   ├── 00-PRD-and-Roadmap.md
│   ├── 01-Data-Model-and-ZIP-Format.md
│   ├── 02-Render-Pipeline-Metal4-Upscaling-RIFE.md
│   ├── 03-UI-UX-iPhone-iPad-Wireframes.md
│   └── 04-Xcode-Project-Structure-and-Engineering-Plan.md
├── Packages/
│   ├── EditorCore/                          # [純 Swift] 專案模型、RationalTime、Command Undo/Redo、SchemaMigrator
│   │   ├── Package.swift
│   │   ├── Sources/EditorCore/
│   │   │   ├── Models/                      # Project, Composition, Layer, Transform, EffectInstance
│   │   │   ├── Time/                        # RationalTime, TimeRange, BeatMarker
│   │   │   ├── Undo/                        # UndoManager, TransactionCoalescer, Commands
│   │   │   └── Migration/                   # SchemaMigrator (v1 -> v2...)
│   │   └── Tests/EditorCoreTests/
│   │
│   ├── CurveMath/                           # [純 Swift] 貝茲曲線求值、Value/Speed Graph 轉換、Speed Ramp 積分 LUT
│   │   ├── Package.swift
│   │   ├── Sources/CurveMath/
│   │   │   ├── CubicBezierSolver.swift      # Newton-Raphson + Bisection Fallback
│   │   │   ├── GraphConverter.swift         # Value <-> Speed Graph 導數與切線轉換
│   │   │   └── VelocityIntegrator.swift     # Prefix-Sum Simpson 積分與 FrameSampleRequest
│   │   └── Tests/CurveMathTests/
│   │
│   ├── EffectRegistry/                      # [純 Swift] EffectDescriptor、ParameterDescriptor、搜尋別名索引
│   │   ├── Package.swift
│   │   ├── Sources/EffectRegistry/
│   │   │   ├── Registry.swift
│   │   │   ├── BuiltinCatalog/              # AE 核心組與第三方風格等效組描述
│   │   │   └── ExpressionModifiers.swift    # Wiggle / Loop / AudioReact 求值器
│   │   └── Tests/EffectRegistryTests/
│   │
│   └── PresetArchive/                       # [純 Swift] .mfxpreset.zip / .mfxproj.zip 打包、解包、安全與 SHA-256 校驗
│       ├── Package.swift
│       ├── Sources/PresetArchive/
│       │   ├── ArchiveManifest.swift
│       │   ├── ZipPackager.swift
│       │   ├── SafeZipExtractor.swift       # Zip Slip / Zip Bomb / Checksum 防護
│       │   └── PresetApplier.swift          # 相對時間關鍵幀拉伸與套用邏輯
│       └── Tests/PresetArchiveTests/
│
└── App/                                     # [iOS 26 / iPadOS 26 Xcode App Target]
    ├── MotionFX.xcodeproj
    ├── MotionFX/
    │   ├── App/                             # Entry, AppState, UTType 匯入處理
    │   ├── RenderEngineMetal/               # Metal 4 FP16 合成管線、TexturePool、RenderGraph
    │   │   ├── Core/                        # RenderActor, TexturePool, ColorManagement
    │   │   ├── Upscalers/                   # UpscalerEngine, FSR1Upscaler, MetalFXSpatialUpscaler, MetalFXTemporalUpscaler
    │   │   ├── Kernels/                     # 各特效 MetalEffectKernel 實作
    │   │   └── Shaders/                     # .metal 著色器 (EASU/RCAS, Turbulent, BlurMoCurves, Shake, DeepBloom, SplitCompare...)
    │   ├── InterpolationML/                 # RIFE Core ML 模型下載管理、SceneCutDetector、MetalFX2x 評估、BakeCache
    │   ├── MediaIO/                         # AVAssetReader 預讀快取、AVAssetWriter 匯出、AudioWaveform/BeatDetector
    │   ├── EditorUI/                        # SwiftUI (Liquid Glass) + UIKit 120Hz 時間軸與曲線元件
    │   │   ├── Lobby/                       # 專案列表、ZIP 匯入摘要卡片、設定與模型管理
    │   │   ├── Workspace/                   # iPhoneCompactLayout / iPadRegularLayout / WindowControlsInsetBridge（iPadOS 26 紅綠燈避讓橋接）
    │   │   ├── Canvas/                      # MTKView Wrapper、手勢變形、分割對比滑桿
    │   │   ├── Timeline/                    # 多軌 UIKit 視圖、波形、節拍吸附、快取綠條
    │   │   ├── GraphEditor/                 # Value/Speed Graph、放大鏡、Apple Pencil 微調
    │   │   ├── VelocityEditor/              # Speed Ramp / Time Remap UI 與 RIFE 預烘焙
    │   │   └── Inspector/                   # 屬性面板、特效搜尋/堆疊、超分與匯出面板
    │   └── Resources/
    │       ├── Info.plist                   # UTExportedTypeDeclarations (.mfxpreset.zip / .mfxproj.zip)
    │       └── BuiltinPresets/              # 內建 OmarFX 風格 X-Shake / 4K CC / BlurMoCurves 範例預設
    └── MotionFXTests/                       # XCTest / Metal Golden Frame 測試 / 效能壓測
```

---

## 2. Swift 6 嚴格並發模型（Concurrency Architecture）

嚴格分離 UI 主執行緒、GPU 指令提交、影音解碼與背景 AI 烘焙，避免死鎖、畫面掉幀或 data race：

| Actor / 隔離域 | 職責 | 關鍵設計 |
|---|---|---|
| **`@MainActor`（`EditorStore`）** | 持有當前可變專案狀態、選取狀態、Undo/Redo、驅動 SwiftUI 介面 | 每次狀態變更產生不可變快照 `CompositionSnapshot: Sendable` 送給渲染端 |
| **`RenderActor`** | 管理 Metal 4 `MTLDevice` / `MTLCommandQueue`、`TexturePool`、MetalFX Scaler 快取、`RenderGraph` 編碼 | 僅接收 `Sendable` 快照與已解碼紋理引用；嚴格限制單幀 in-flight semaphore（最多 3 幀） |
| **`MediaDecodeActor`** | 管理 `AVAssetReader` 解碼器池、滑動視窗預讀快取（前後各 N 幀）、`CVMetalTextureCache` | 支援取消過期請求（Scrubbing 快速滑動時立刻丟棄舊時間點任務） |
| **`ExportBakeActor`** | 執行背景影片匯出（`AVAssetWriter`）、RIFE 片段預烘焙、ZIP 打包與解包、音訊節拍分析 | 低優先權獨立佇列，回報 `AsyncStream<Progress>` 給 UI；響應 `Task.isCancelled` 與系統散熱狀態 |

---

## 3. 測試與驗證策略

### 3.1 跨平台純 Swift 單元測試（可在 Linux & macOS CI 自動執行）
- **`CurveMathTests`**：
  - 驗證 `CubicBezierSolver` 單調、陡峭、Overshoot（`y < 0` 或 `y > 1`）與邊界點 `x = 0, 1` 精度 ≤ `1e-6`，零 `NaN`/`Inf`。
  - 驗證 `Value Graph ↔ Speed Graph` 來回轉換可逆性。
  - 驗證 `VelocityIntegrator` 在常速、急加速、定格 `0x`、負值倒放組合下與解析積分誤差 ≤ `1e-4` 秒。
- **`EditorCoreTests`**：
  - 驗證 `RationalTime` 運算、圖層分割/裁切/Parenting 矩陣遞迴、100+ 步 Undo/Redo 與手勢合併一致性。
  - 驗證 `SchemaMigrator` 與所有內建 `EffectDescriptor` 參數完整性。
- **`PresetArchiveTests`**：
  - 正常打包/解包 `.mfxpreset.zip` 與 `.mfxproj.zip` 往返一致性（含 LUT 與 SHA-256）。
  - 安全性測試：惡意 `../evil.txt`（Zip Slip）、絕對路徑、symlink、超限壓縮檔（Zip Bomb）、損毀 checksums、未知 `effectID` 降級保留。

### 3.2 圖形與硬體整合測試（需 macOS + Xcode 26 + iOS 26 實機）
- **Metal Shader Golden Frame 測試**：針對每個核心特效（`TurbulentDisplace`、`MotionTile`、`MotionCurveBlur`、`DeepBloom`、`FSR 1.0 EASU/RCAS`）以固定輸入紋理與參數輸出影格，比對基準圖（SSIM ≥ `0.995`）。
- **RIFE 與切鏡偵測測試**：準備含急慢變速與硬切鏡的標準測試片，確認切鏡邊界無鬼影且 `t ∈ (0, 1)` 幀時序平滑。
- **Jetsam 記憶體與長時間散熱壓測**：在 Tier A/B/C 代表機型上連續匯出 4K 60fps 含 `DeepBloom + MotionCurveBlur + Upscaler + RIFE` 專案，記錄尖峰記憶體（確保安全低於 Jetsam 門檻）與 `thermalState` 降級行為。
- **iPadOS 26 視窗模式與紅綠燈避讓測試**：在全螢幕、Windowed Apps／Stage Manager、最小視窗寬度縮放、iPhone 相容視窗與 RTL 語系下，逐頁驗證頂部列按鈕與紅綠燈零遮擋、零誤觸，且 `cornerAdaptation` 差值在全螢幕／iPhone 上自動歸零。

---

## 4. M1～M5 開發衝刺拆解（Sprint Breakdown）

假設單一衝刺為 **2 週**（依團隊規模彈性伸縮）：

| 里程碑 | 預計衝刺 | 核心交付 | Definition of Done（完成定義） |
|---|---|---|---|
| **M1 地基** | Sprint 1–2 | `EditorCore`、`EffectRegistry` 骨架、Metal 4 FP16 `RenderActor` + `TexturePool`、`MediaDecodeActor`、`AVAssetWriter` 匯出、基礎專案頁 | 5 層 1080p 預覽 ≥55fps、Undo/Redo 穩定、匯出音畫同步 ≤1 幀、純 Swift 單元測試全綠 |
| **M2 曲線與雙端** | Sprint 3–4 | `CurveMath`、iPhone/iPad 自適應工作區、Value/Speed Graph、Speed Ramp / Time Remap、音訊波形與節拍吸附、`PresetArchive` 核心 | 曲線 120Hz 跟手、積分誤差 ≤1e-4s、ZIP 安全測試全過、iPad 鍵盤快捷鍵可用、iPadOS 26 視窗紅綠燈零遮擋 |
| **M3 核心動效** | Sprint 5–6 | Parenting/Null、調整圖層、Transform Motion Blur、Top 25 特效 Shaders（含 `MotionTile` / `BlurMoCurves` / `Shake` / `TurbulentDisplace` / `DeepBloom` / 調色 / LUT）、預設儲存分享 | 典型 AMV 轉場預覽流暢、Golden Frame 測試通過、`.mfxpreset.zip` 可跨裝置 Share/匯入 |
| **M4 超分與補幀** | Sprint 7–8 | `FSR 1.0 (EASU+RCAS)`、`MetalFX Spatial / Temporal`、分割對比滑桿、RIFE Core ML 下載管理 + 切鏡偵測 + 預烘焙快取、`PixelMotionBlur`、評估 `MetalFX 2x` | 雙超分可即時對比切換、RIFE 切鏡零鬼影、4K 壓測不閃退 |
| **M5 生態與進階** | Sprint 9–10 | Pre-compose、鋼筆路徑遮罩動畫、文字動畫器與字體匯入、第二波特效（VHS/Glitch/Rays/Glint/LensFlare/Halation/Keying）、表達式修飾器、OmarFX 風格範例包 | 2 層巢狀 Pre-comp 正確渲染、完整特效目錄上線、通過 TestFlight 實機 Beta 驗證 |

---

## 5. 下一步執行建議

若所有規格文件確認定案，建議照以下順序開始實作：
1. **先在當前環境建立純 Swift 套件骨架與單元測試**：依序完成 `EditorCore`、`CurveMath`、`EffectRegistry`、`PresetArchive`（全部可在 Linux 直接以 `swift test` 驗證正確性）。
2. 同步撰寫核心 **Metal Shaders（`.metal`）** 初版：`FSR 1.0 (EASU/RCAS)`、`TurbulentDisplace`、`MotionTile`、`MotionCurveBlur`、`DeepBloom`、`SplitCompare`。
3. 將 repo 移至 **macOS + Xcode 26** 建立 `MotionFX.xcodeproj`，接通 `MTKView`、`MetalFX`、`AVFoundation`、`Core ML RIFE` 與 `SwiftUI Liquid Glass` 介面，展開 M1 真機驗證。
