# 01｜核心資料模型、曲線數學與 ZIP 封裝格式規格

- **文件版本**：v1.0
- **核心原則**：純資料驅動（Data-Driven）、與 UI/渲染引擎完全解耦、跨平台純 Swift 可測試（`Codable` + `Sendable` + `Equatable`）。

---

## 1. 核心資料模型階層

```text
Project
 ├── metadata (id, name, createdAt, updatedAt, schemaVersion, appVersion)
 ├── assets[] (Video / Image / Audio / Font / LUT 引用表)
 ├── globalExportSettings (resolution, fps, codec, upscalerConfig, colorSpace)
 ├── beatMarkers[] (專案全域節拍標記)
 ├── savedCurves[] (使用者自訂貝茲曲線預設)
 └── compositions[]
      └── Composition (id, name, width, height, fps, duration, backgroundColor, shutterAngle, samplesPerFrame)
           └── layers[] (依渲染順序排列，支援 Parent / Pre-comp)
                └── Layer
                     ├── id, name, type, parentID?, inPoint, outPoint, startTime, stretch
                     ├── blendMode, isEnabled, isLocked, isSolo, isMotionBlurEnabled
                     ├── transform: TransformState
                     ├── timeRemap?: TimeRemapTrack (SpeedRamp / KeyframeRemap)
                     ├── frameInterpolation: FrameInterpolationConfig
                     ├── masks[]: MaskPath
                     ├── effects[]: EffectInstance
                     └── payload: LayerPayload (Video/Image/Solid/Shape/Text/Audio/Null/Adjustment/Precomp)
```

### 1.1 時間表示方式
- 所有時間欄位統一使用 **高精度有理數 `RationalTime`**（避免 `Float/Double` 累積誤差導致音畫偏移或關鍵幀跑位）：

```swift
public struct RationalTime: Codable, Sendable, Equatable, Hashable, Comparable {
    public var value: Int64
    public var timescale: Int32 // 預設 60000（可整除 24, 25, 30, 50, 60, 120 fps 及 29.97/59.94）
    public var seconds: Double { Double(value) / Double(timescale) }
}
```

### 1.2 核心 Swift 結構設計

```swift
public enum LayerType: String, Codable, Sendable {
    case video, image, solid, shape, text, audio, null, adjustment, precomp
}

public enum BlendMode: String, Codable, Sendable {
    case normal, add, screen, multiply, overlay, softLight, hardLight
    case lighten, darken, difference, exclusion, colorDodge, colorBurn
}

public struct TransformState: Codable, Sendable, Equatable {
    /// 若為 true，Position 改讀 positionX / positionY，方便分別拉 X/Y 速度曲線
    public var separateDimensions: Bool
    public var position: AnimatableProperty<Vec2>
    public var positionX: AnimatableProperty<Double>
    public var positionY: AnimatableProperty<Double>
    public var anchorPoint: AnimatableProperty<Vec2>
    public var scale: AnimatableProperty<Vec2> // 預設 (100, 100) 百分比
    public var uniformScaleLocked: Bool
    public var rotation: AnimatableProperty<Double> // 角度 (degrees)
    public var opacity: AnimatableProperty<Double> // 0...100
    public var shutterAngleOverride: Double? // nil 代表繼承 Composition 設定
}

public enum PropertyValue: Codable, Sendable, Equatable {
    case double(Double)
    case vec2(Vec2)
    case vec3(Vec3)
    case color(RGBA) // Linear FP32 儲存
    case bool(Bool)
    case enumIndex(String)
    case path(BezierShapePath) // 供鋼筆遮罩 / 形狀路徑動畫使用
    case resourceRef(String) // LUT / Font 等資產 ID
}

public struct AnimatableProperty<T: Codable & Sendable & Equatable>: Codable, Sendable, Equatable {
    public var staticValue: T
    public var keyframes: [Keyframe<T>] // 必須依 time 嚴格遞增排序
    public var modifier: ExpressionModifier? // Wiggle / Loop / AudioReact
}

public enum KeyframeInterpolation: String, Codable, Sendable {
    case linear
    case bezier
    case hold // 階躍定格（不做過渡）
}

public enum HandleLockMode: String, Codable, Sendable {
    case smooth // 左右切線保持共線（連續速度）
    case autoSmooth // 依前後關鍵幀自動平滑
    case broken // 左右手把完全獨立斷開
}

public struct BezierHandle: Codable, Sendable, Equatable {
    /// 正規化時間偏移：outHandle x ∈ [0, 1]；inHandle x ∈ [-1, 0]
    public var timeRatio: Double
    /// 相對數值偏移：Value Graph 模式下代表 deltaValue 比例；或直接存正規化 y
    public var valueRatio: Double
}

public struct Keyframe<T: Codable & Sendable & Equatable>: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public var time: RationalTime // 相對於 Layer 的時間
    public var value: T
    public var interpolation: KeyframeInterpolation
    public var handleLock: HandleLockMode
    /// 控制「前一段到當前幀」的進入曲線（x ∈ [0, 1] 為標準化進度，y ∈ [0, 1] 或超越區間支援 Overshoot）
    public var inInfluence: Vec2   // 例：(0.33, 1.0)
    /// 控制「當前幀到下一段」的離開曲線
    public var outInfluence: Vec2  // 例：(0.33, 0.0)
}
```

### 1.3 簡化表達式修飾器（Expression Modifiers）

```swift
public enum ExpressionModifier: Codable, Sendable, Equatable {
    case wiggle(frequency: Double, amplitude: Double, octaves: Int, seed: Int)
    case loopOut(type: LoopType, numKeyframes: Int) // cycle / pingPong / offset
    case audioReact(audioLayerID: UUID, band: FrequencyBand, sensitivity: Double, smoothing: Double, range: ClosedRange<Double>)
}
```

### 1.4 曲線變速與時間重映射模型（`TimeRemapTrack`）

```swift
public enum TimeRemapMode: String, Codable, Sendable {
    case disabled
    case speedRamp    // X 軸：輸出時間(秒/比例)，Y 軸：播放速度倍率（支援 0 定格、負值倒放）
    case keyframeMap  // AE Time Remap：直接定義輸出時間 -> 來源影片時間點
}

public struct SpeedPoint: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public var outputTime: RationalTime
    /// 速度倍率：0.05 ~ 10.0；0.0 為定格；負值為倒放（如 -1.0）
    public var speed: Double
    public var inInfluence: Vec2
    public var outInfluence: Vec2
}

public struct TimeRemapTrack: Codable, Sendable, Equatable {
    public var mode: TimeRemapMode
    public var speedPoints: [SpeedPoint]
    public var sourceTimeKeyframes: AnimatableProperty<Double> // mode == .keyframeMap 時使用
}
```

### 1.5 超分與補幀設定模型

```swift
public enum UpscalerEngineType: String, Codable, Sendable {
    case none             // Bilinear / Lanczos
    case amdFSR1          // EASU + RCAS
    case metalFXSpatial   // MTLFXSpatialScaler
    case metalFXTemporal  // MTLFXTemporalScaler
}

public struct UpscalerConfig: Codable, Sendable, Equatable {
    public var engine: UpscalerEngineType
    public var targetScale: Double          // 例：1.5 / 2.0；僅用於單圖層或匯出全域
    public var rcasSharpness: Double        // 0.0...1.0（FSR 1.0 專用，或 MetalFX 選配後段銳化）
    public var metalFXColorMode: String     // "perceptual" | "linear"
    public var sceneResetThreshold: Double  // Temporal 模式切鏡重置閾值（0.0...1.0）
    public var splitCompareEnabled: Bool    // 畫布即時對比（僅 UI 預覽狀態，匯出忽略）
    public var splitComparePosition: Double // 0.0...1.0
}

public enum FrameInterpolationMode: String, Codable, Sendable {
    case nearest      // 無插補（抽幀感）
    case frameBlend   // 線性混合
    case rife         // RIFE Core ML 任意小數時間戳補幀
    case metalFX2x    // iOS 26 MetalFX Frame Interpolation（固定 2x 升格評估）
}

public struct FrameInterpolationConfig: Codable, Sendable, Equatable {
    public var mode: FrameInterpolationMode
    public var sceneCutThreshold: Double  // 0.0...1.0，預設 0.35
    public var rifeModelVariant: String   // 匯出模型，預設 "auto"
    public var rifePreviewVariant: String? // 預覽與預烘焙模型，新專案預設 "auto"，舊專案缺值時沿用匯出選項
    public var previewEnabled: Bool       // 只在選擇 AI 補幀時生效，保留舊專案既有設定
    public var prebakeCacheKey: String?   // 對應磁碟預烘焙快取檔雜湊
}
```

### 1.6 遮罩與特效實例

```swift
public struct MaskPath: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public var name: String
    public var mode: MaskBlendMode // add / subtract / intersect
    public var isInverted: Bool
    public var feather: AnimatableProperty<Double>
    public var opacity: AnimatableProperty<Double>
    public var expansion: AnimatableProperty<Double>
    public var path: AnimatableProperty<BezierShapePath>
}

public struct EffectInstance: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public var effectID: String           // 對應 EffectRegistry（如 "fx.motion_curve_blur"）
    public var displayName: String?       // 使用者自訂顯示名稱
    public var isEnabled: Bool
    public var parameters: [String: AnimatableProperty<PropertyValue>]
}
```

---

## 2. 核心數學演算法規格

### 2.1 三次貝茲曲線求值（Cubic Bezier Evaluation）
在兩個關鍵幀 $K_0(t_0, v_0)$ 與 $K_1(t_1, v_1)$ 之間，令正規化時間 $x = \frac{t - t_0}{t_1 - t_0} \in [0, 1]$。

控制點定義（$P_0 = (0, 0)$，$P_3 = (1, 1)$）：
- $P_1 = (\text{clamp}(K_0.\text{outInfluence}.x, 0, 1),\ K_0.\text{outInfluence}.y)$
- $P_2 = (1 - \text{clamp}(K_1.\text{inInfluence}.x, 0, 1),\ K_1.\text{inInfluence}.y)$

注意：**允許 $P_1.y, P_2.y$ 超出 $[0, 1]$**（例如 `[-0.5, 1.5]`），以支援 **Overshoot / Anticipation / 回彈** 曲線。

給定 $x$，需先解 $B_x(u) = x$ 求參數 $u \in [0, 1]$：
1. **初始值**：以 $u = x$ 起算。
2. **Newton-Raphson 迭代**（最多 8 次，收斂條件 $|B_x(u) - x| < 10^{-7}$）：
   $$u_{k+1} = u_k - \frac{B_x(u_k) - x}{B_x'(u_k)}$$
   若 $|B_x'(u_k)| < 10^{-6}$ 或 $u_{k+1} \notin [0, 1]$，立刻轉入二分法。
3. **二分法保底（Bisection Fallback）**：區間 $[lo, hi]$ 迭代至多 24 次，確保單調函數絕對收斂且無 NaN。
4. **輸出插值結果**：
   $$y = B_y(u), \quad v(t) = v_0 + (v_1 - v_0) \cdot y$$

### 2.2 Value Graph 與 Speed Graph 雙向轉換
- **Value Graph**：直接繪製 $v(t)$，縱軸為屬性單位（px / % / °）。
- **Speed Graph**：繪製瞬時速度 $s(t) = \frac{dv}{dt}$。利用鏈鎖律精確求導：
  $$s(t) = \frac{v_1 - v_0}{t_1 - t_0} \cdot \frac{B_y'(u)}{B_x'(u)}$$
- **拖曳 Speed Graph 手把時的映射規則**：
  - 使用者調整端點影響度（Influence $I \in [0.01, 1.0]$）與斜率速度（Speed $S$）：
    $$P_1 = \left(I_0,\ \frac{S_0 \cdot \Delta t}{\Delta v} \cdot I_0\right), \quad P_2 = \left(1 - I_1,\ 1 - \frac{S_1 \cdot \Delta t}{\Delta v} \cdot I_1\right)$$
  - 若 $|\Delta v| < 10^{-6}$（數值相同），Speed Graph 顯示平坦 `0` 並退回 Value Graph 控制避免除以零。

### 2.3 Speed Ramp 速度曲線積分（求精確來源時間與 RIFE 小數 `t`）
在 `speedRamp` 模式下，來源影片時間 $t_{\text{src}}(t_{\text{out}})$ 為速度函數 $r(\tau)$ 的定積分：
$$t_{\text{src}}(t_{\text{out}}) = t_{\text{src}, 0} + \int_{0}^{t_{\text{out}}} r(\tau)\, d\tau$$

- **實作要求**：
  - 每次編輯 `speedPoints` 後，預先在每段區間建立 **64～128 點累積積分查找表（Prefix-Sum LUT）**（含 `Composite Simpson` 數值積分）。
  - 播放/匯出查表為 $O(\log N)$ 二分搜尋 + 線性/Hermite 內插，確保 120Hz 預覽零開銷。
  - **誤差目標**：積分與解析解誤差 $\le 10^{-4}$ 秒。
  - **倒放與定格**：當 $r(\tau) = 0$，來源時間凍結；當 $r(\tau) < 0$，來源時間倒退並自動夾限（clamp）於 $[0, \text{sourceDuration}]$。
- **輸出給解碼器 / RIFE 的結構**：

```swift
public struct FrameSampleRequest: Sendable {
    public let sourceFrameIndex0: Int // floor(sourceTime * sourceFPS)
    public let sourceFrameIndex1: Int // min(index0 + 1, totalSourceFrames - 1)
    public let fractionT: Float       // t ∈ [0.0, 1.0)，精確小數位置，直接送入 RIFE
    public let instantSpeed: Double   // 當下播放倍率（可用於自動調節動態模糊）
}
```

### 2.4 Undo / Redo 與手勢合併（Transaction Coalescing）
- 採 **Command / Snapshot Diff 混合架構**：
  - 結構性操作（新增/刪除圖層、分割、排序、套用預設）記錄可逆 Command。
  - 拖曳滑桿/曲線/畫布等高頻連續手勢，開啟 `beginTransaction(label:)` → 期間僅更新即時狀態 → `commitTransaction()` 時合併為**單一**歷史紀錄，避免 Undo 棧被 100 筆微小位移塞滿。
- 歷史紀錄上限預設 **150 步**（僅存差異 Patch，不複製媒體檔）。

---

## 3. ZIP 分享封裝格式規格

統一使用標準 **ZIP** 容器（Deflate 壓縮，媒體影片/圖片本身採 `STORE` 不二次壓縮以加速打包），搭配專屬副檔名與 iOS 自訂 `UTType`。

| 檔案類型 | 建議副檔名 | 自訂 UTType | 用途 |
|---|---|---|---|
| **預設包（Preset）** | `.mfxpreset.zip` | `com.motionfx.preset-zip`（conforms to `public.zip-archive`） | 分享特效堆疊、關鍵幀曲線、轉場、4K CC 調色、短影音卡點風格包 |
| **完整專案包（Project）** | `.mfxproj.zip` | `com.motionfx.project-zip`（conforms to `public.zip-archive`） | 完整專案搬遷、備份、跨 iPhone/iPad 交接或教學工程檔分享 |

> **副檔名相容策略**：若社群平台將檔案改名為 `.zip`，匯入器仍會檢查根目錄的 `manifest.json` 並自動辨識為 Preset 或 Project。

### 3.1 預設包 `.mfxpreset.zip` 內部結構

```text
my-impact-shake.mfxpreset.zip
├── manifest.json            # 格式版本、類型、作者、相容性、所需可選模組（如 RIFE）
├── preset.json              # 特效堆疊、相對時間關鍵幀、貝茲曲線、Transform 動畫
├── preview.jpg              # 縮圖封面（建議 720p 以內，快速瀏覽）
├── preview.mp4              # [選配] 循環動態預覽短片（≤ 5 秒）
├── luts/                    # [選配] 引用的 .cube LUT 檔案
│   └── cine-teal.cube
├── fonts/                   # [選配] 若預設含文字動畫，附上字體檔（需提醒版權）
│   └── Inter-Bold.otf
├── assets/                  # [選配] 疊加素材（如光斑貼圖、雜訊紋理）
│   └── grain-overlay.png
└── checksums.sha256         # 所有檔案之 SHA-256 校驗清單
```

#### `manifest.json` 範例
```json
{
  "format": "motionfx-archive",
  "packageType": "preset",
  "schemaVersion": 1,
  "minAppVersion": "1.0.0",
  "minOSVersion": "26.0",
  "id": "b7c4a9c2-8f1e-4d3a-9c52-1a2b3c4d5e6f",
  "name": "Impact X-Shake + 4K CC",
  "author": "EditorDemo",
  "description": "卡點衝擊震動搭配動態曲線模糊與 4K 微對比調色",
  "tags": ["shake", "velocity", "4k-cc", "transition"],
  "requiredEffects": [
    "distort.motion_tile",
    "fx.multi_octave_shake",
    "fx.motion_curve_blur",
    "fx.micro_contrast_sharpen",
    "upscale.fsr1"
  ],
  "optionalModules": [],
  "createdAt": "2026-12-28T04:30:00Z",
  "payloadFile": "preset.json",
  "previewImage": "preview.jpg",
  "previewVideo": null
}
```

#### `preset.json` 範例（節錄）
```json
{
  "presetVersion": 1,
  "targetMode": "adjustmentOrClip",
  "durationMode": "stretchToClip",
  "referenceDuration": { "value": 30000, "timescale": 60000 },
  "anchor": "clipStart",
  "transformDelta": null,
  "effects": [
    {
      "id": "0f2e1d3c-4b5a-6789-8012-3456789abcde",
      "effectID": "distort.motion_tile",
      "isEnabled": true,
      "parameters": {
        "outputWidth": { "staticValue": { "double": 200.0 }, "keyframes": [] },
        "outputHeight": { "staticValue": { "double": 200.0 }, "keyframes": [] },
        "mirrorEdges": { "staticValue": { "bool": true }, "keyframes": [] }
      }
    },
    {
      "id": "9a8b7c6d-5e4f-3210-1234-56789abcdef0",
      "effectID": "fx.motion_curve_blur",
      "isEnabled": true,
      "parameters": {
        "zDist": {
          "staticValue": { "double": 1.0 },
          "keyframes": [
            {
              "id": "11111111-2222-3333-4444-555555555555",
              "time": { "value": 0, "timescale": 60000 },
              "value": { "double": 0.65 },
              "interpolation": "bezier",
              "handleLock": "broken",
              "inInfluence": { "x": 0.33, "y": 1.0 },
              "outInfluence": { "x": 0.08, "y": 0.85 }
            },
            {
              "id": "66666666-7777-8888-9999-aaaaaaaaaaaa",
              "time": { "value": 30000, "timescale": 60000 },
              "value": { "double": 1.0 },
              "interpolation": "bezier",
              "handleLock": "broken",
              "inInfluence": { "x": 0.72, "y": 1.0 },
              "outInfluence": { "x": 0.33, "y": 0.0 }
            }
          ]
        },
        "wrapMode": { "staticValue": { "enumIndex": "reflect" }, "keyframes": [] },
        "blurLength": { "staticValue": { "double": 1.2 }, "keyframes": [] }
      }
    }
  ],
  "luts": ["luts/cine-teal.cube"],
  "fonts": []
}
```

### 3.2 完整專案包 `.mfxproj.zip` 內部結構

```text
my-amv-edit.mfxproj.zip
├── manifest.json            # packageType: "project"，含素材總大小與是否含原始影音
├── project.json             # 完整 Project 資料模型（使用套件內相對路徑引用資產）
├── media/                   # 影片與圖片素材（以 assetID 命名避免中文/特殊字元問題）
│   ├── <assetID>.mp4
│   └── <assetID>.png
├── audio/                   # 獨立音訊檔
│   └── <assetID>.m4a
├── luts/
├── fonts/
├── thumbnails/              # 專案封面與時間軸縮圖（可選擇打包或匯入後重建）
└── checksums.sha256
```

- **打包選項**：匯出 `.mfxproj.zip` 時提供兩種模式：
  1. **完整打包（含素材）**：適合跨裝置交接與備份。
  2. **輕量工程檔（不含原始影片，僅含 LUT/字體/JSON）**：適合範本替換流程，匯入後引導用戶重新連結素材。

---

## 4. ZIP 安全性、校驗與相容性規則

### 4.1 解壓安全防護（強制實作）
1. **防路徑遍歷（Zip Slip）**：拒絕任何包含 `..`、以 `/` 或 `\` 開頭、或包含符號連結（symlink）的 ZIP entry；所有解壓目標路徑必須通過 `resolvedURL.path.hasPrefix(sandboxRoot.path + "/")` 驗證。
2. **防壓縮炸彈（Zip Bomb）**：
   - `.mfxpreset.zip`：單檔上限 **100 MB**，解壓總大小上限 **250 MB**，檔案數上限 **200**。
   - `.mfxproj.zip`：解壓前先讀取 Central Directory 估算總大小並檢查裝置剩餘磁碟空間（至少保留 1 GB 緩衝），檔案數上限 **2,000**；單一 JSON 檔（`manifest.json` / `preset.json` / `project.json`）上限 **20 MB**。
3. **SHA-256 校驗**：匯入時比對 `checksums.sha256`，若檔案損毀或被竄改即中止並提示錯誤。
4. **隔離解壓區**：一律先解壓到 `tmp/import-<UUID>/`，所有驗證與 JSON Schema 檢查通過後，才原子移動（atomic move）至正式 App Sandbox 儲存區。

### 4.2 版本遷移與缺漏降級策略
- **`schemaVersion` 遷移鏈**：實作 `SchemaMigrator`（如 `v1 → v2`），舊版專案/預設自動無痛升級。
- **新版檔案開啟提示**：若 `manifest.minAppVersion` 高於當前版本，明確提示用戶更新 App（僅嘗試讀取可辨識欄位，絕不閃退）。
- **未知特效降級**：遇到未來版本新增的 `effectID`，保留該 `EffectInstance` 原始 JSON 不遺失，UI 顯示「不支援的特效（暫時略過）」徽章。
- **缺漏 RIFE 模型**：若專案或預設包含 `frameInterpolation.mode == .rife` 但本機尚未下載模型，不阻斷匯入，而是暫時以 `frameBlend` 替代並顯示「下載 RIFE 模型以啟用」提示條。
- **缺漏素材/字體**：提供「重新連結素材（Relink）」面板，暫以棋盤格/系統字體替代渲染。

### 4.3 iOS 系統整合流程
1. 在 `Info.plist` 宣告 `UTExportedTypeDeclarations`（`com.motionfx.preset-zip` / `com.motionfx.project-zip`）與 `CFBundleDocumentTypes`。
2. 支援透過 **Share Sheet**、**AirDrop**、**檔案 App（Files）** 點擊直接喚起 App 匯入預覽視窗。
3. 匯入前顯示**摘要確認卡片**：預設名稱、作者、封面縮圖/預覽短片、包含的特效清單、是否含 LUT/字體、是否需要下載 RIFE 模型，使用者確認後才寫入資料庫。
