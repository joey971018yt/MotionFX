# 02｜Metal 4 渲染管線、雙超分引擎、RIFE 補幀與特效架構規格

- **文件版本**：v1.0
- **最低目標**：iOS 26.0+ / iPadOS 26.0+（Metal 4 + MetalFX + Core ML ANE）
- **核心像素格式**：內部統一採用 **`MTLPixelFormat.rgba16Float`（FP16 線性色域 + Premultiplied Alpha）**，防止多重發光、曝光調整與色彩合成產生色帶（Banding）。

---

## 1. 總體渲染管線（Render Graph）

```text
[AVAssetReader / 靜態圖片解碼 / 預烘焙快取 (Bake Cache)]
        │
        ▼ (Rec.709 / Display P3 -> Linear Extended sRGB FP16)
[Time Remap / Speed Ramp 積分計算]
        │  └─ 輸出 (sourceFrameIndex0, sourceFrameIndex1, fractionT)
        ▼
[Frame Interpolation 影格插補（逐片段可選）]
        │  ├─ nearest (直接取 frame0)
        │  ├─ frameBlend (Metal 線性混合)
        │  ├─ rife (Core ML FP16 任意 t 插補 + Scene Cut Detection)
        │  └─ metalFX2x (iOS 26 MTLFXFrameInterpolator 固定 2x 評估選項)
        ▼
[Layer Masking 遮罩合成]
        │  └─ Shape Mask / Bezier Path Rasterization + Feather + Expansion + Invert
        ▼
[Layer Effect Stack（單圖層特效堆疊，由上到下執行）]
        │  ├─ Distort / Turbulent Displace / Motion Tile / Optics Compensation
        │  ├─ BlurMoCurves / Shake / Chromatic Warp / Deep Bloom / Blur / Sharpen
        │  ├─ Color Grading / RGB Curves / .cube 3D LUT / Keying
        │  └─ (選配) 單圖層 Upscaler (AMD FSR 1.0 或 MetalFX)
        ▼
[Transform Matrix（含 Parent 遞迴矩陣）+ Transform Motion Blur]
        │  └─ 快門角度內多子時間點 (Sub-frame) 採樣累加 (Preview: 4~8 / Export: 16~32)
        ▼
[Multi-Layer Compositing 多層混合合成]
        │  ├─ 支援 Normal / Add / Screen / Multiply / Overlay / Difference...
        │  ├─ Adjustment Layer（抓取當前已合成 Buffer -> 跑 Effect Stack -> 覆蓋）
        │  └─ Pre-comp（遞迴子合成渲染至獨立 FP16 Texture）
        ▼
[(選配) Global Pixel Motion Blur（RSMB 等效光流像素動態模糊）]
        ▼
[(選配) Global Upscaler 超解析度升頻（用戶自選：AMD FSR 1.0 / MetalFX Spatial / Temporal）]
        │  └─ 預覽時可開啟 Before/After Split View 分割對比 Shader
        ▼
[Output Transform（Tone Mapping + 目標色彩空間 Rec.709 / Display P3 + Optional Dither）]
        │
        ├──▶ [MTKView 即時預覽]（1/1, 1/2, 1/4 解析度動態切換）
        └──▶ [AVAssetWriter 硬體編碼匯出]（H.264 / HEVC / ProRes，恆定全解析度）
```

### 1.1 色彩管理（Color Management）
1. **輸入正規化**：解碼後的 `CVPixelBuffer`（`YCbCr` 709/2020/P3 或 `BGRA`）透過 `CVMetalTextureCache` 零拷貝映射為 `MTLTexture`，並在入口 Shader 轉為 **Linear Extended sRGB（`rgba16Float`）**。
2. **內部工作空間**：所有混合模式、光學輝光（`DeepBloom`）、曝光與動態模糊累加皆在線性空間計算，高光值可超過 `1.0`（HDR headroom）。
3. **輸出轉換**：匯出或顯示至 `MTKView` 前執行軟性 Tone Mapping（避免高強度發光直接硬切死白），再轉回目標色彩空間（預設 Rec.709；支援 Display P3）。

---

## 2. 雙超分自選架構（`UpscalerEngine`）

將超解析度引擎抽象為統一協定，讓使用者可在 **AMD FSR 1.0**、**Apple MetalFX Spatial**、**Apple MetalFX Temporal** 與 **關閉超分** 之間即時切換：

```swift
public protocol UpscalerEngine: Sendable {
    var engineType: UpscalerEngineType { get }
    func encode(
        commandBuffer: any MTLCommandBuffer,
        inputColor: any MTLTexture,
        outputColor: any MTLTexture,
        motionVectors: (any MTLTexture)?,
        isResetRequired: Bool, // 切鏡、Seek、首幀時必須為 true
        config: UpscalerConfig
    ) throws
}
```

### 2.1 引擎 A：AMD FSR 1.0（Metal Compute Shader 自主實作）
完全遵循 AMD FidelityFX FSR 1.0 開源演算法，改寫為 Metal Compute Shaders（MSL）：
- **Pass 1 — EASU（Edge-Adaptive Spatial Upsampling）**
  - `12-tap` 方向性邊緣自適應放大，從輸入解析度（如 `1280×720` 或 `1920×1080`）升頻至輸出解析度（如 `1920×1080` 或 `3840×2160`）。
  - 計算局部梯度與方向向量，沿邊緣平滑內插、垂直邊緣銳利重建，減少鋸齒。
  - **優點**：完全不依賴運動向量，切鏡不會產生鬼影，極適合**動漫（AMV）、文字線條與高反差短影音**。
- **Pass 2 — RCAS（Robust Contrast-Adaptive Sharpening）**
  - `5-tap` 十字採樣對比自適應銳化，內建防光暈（Halo/Ringing）夾限。
  - 參數：`rcasSharpness`（UI 顯示 `0.0 ～ 1.0`，對應 AMD 衰減參數 `exp2(-(1.0 - sharpness) * 2.0)`）。
  - **獨立模式**：支援跳過 EASU，單獨作為「RCAS 銳化器」掛在圖層特效堆疊上（製作 4K CC 銳化質感非常實用）。
- **Threadgroup 優化**：使用 `8×8` 或 `16×16` threadgroup（單 thread 處理 1~4 像素以提升暫存器利用率）。

### 2.2 引擎 B：Apple MetalFX Spatial（`MTLFXSpatialScaler`）
- 封裝原生 `MTLFXSpatialScalerDescriptor` / `MTLFXSpatialScaler`。
- **設定規範**：
  - 依輸入/輸出尺寸與 `rgba16Float` 建立 Scaler 並快取；尺寸改變時才重建。
  - 配置紋理時必須包含 `scaler.colorTextureUsage`（否則 Metal Validation 會報錯）。
  - `colorProcessingMode`：提供使用者選擇 `.perceptual`（sRGB 感官空間，對一般影片穩定）或 `.linear`（線性高動態空間，適合接在 `DeepBloom` 後方）。
- **可選後處理**：支援選擇性串接輕量 RCAS（例如 `0.0～0.5`）供喜歡稍強銳利度的用戶微調。
- **特性**：Apple Silicon 深度最佳化、耗電低、畫面自然少過衝，適合**實拍與通用素材的即時 60fps 預覽與匯出**。

### 2.3 引擎 C：Apple MetalFX Temporal（`MTLFXTemporalScaler`，進階選項）
- **適用前提**：因影片合成無原生 3D 遊戲深度緩衝與物件速度向量，需透過前級光流估算（`Vision` 或輕量 Metal Farneback / Pyramid 光流）產生 `motionTexture`（`rg16Float`）。
- **無 Depth Buffer 策略**：影片模式下提供平鋪預設深度緩衝（全值 `1.0`）或由邊緣/亮度啟發式結構填補；`isAutoExposureEnabled = false`。
- **防鬼影保護（關鍵）**：
  - 偵測到 **Scene Cut（切鏡）**、時間軸 **Seek / 跳轉**、**片段開頭** 時，強制設定 `scaler.reset = true` 清除歷史影格。
  - `jitterOffsetX / Y = 0`（實拍影片無 sub-pixel render jitter）。
- **限制與降級**：在大量非剛體扭曲（如強烈的 `TurbulentDisplace`、`DigitalGlitch`）場景可能出現殘影，UI 需標註「進階／實驗性」，並在光流信心度過低時提示改用 `MetalFX Spatial` 或 `FSR 1.0`。

### 2.4 即時分割對比（Before / After Split View）
- 僅在預覽 `MTKView` 階段啟用（匯出強制忽略）。
- 使用單一輕量 Fragment/Compute Shader，傳入 `splitPosition ∈ [0, 1]` 與 `leftTexture`（原片 Bilinear 放大或指定引擎 A）、`rightTexture`（選定引擎 B），繪製 `2px` 半透明分隔線並支援拖曳滑桿，讓用戶直觀比較 **原片 vs FSR 1.0 vs MetalFX**。

---

## 3. 補幀引擎規格（RIFE Core ML + MetalFX 評估）

### 3.1 RIFE Core ML 可選下載模組
為避免 App 本體過大（目標主程式 < 80 MB），RIFE 模型採**按需下載插件模組**設計：

1. **模型規格（推薦雙版本）**：
   - `rife-v4.15-lite-fp16.mlpackage`（輕量快速，建議 Tier B/C 或預烘焙）
   - `rife-v4.6-fp16.mlpackage`（高品質，建議 Tier A 匯出）
2. **下載與管理流程**：
   - 支援 `URLSession` 背景斷點續傳 → SHA-256 校驗 → 原子寫入 `ApplicationSupport/MLModels/`。
   - **設定頁提供「模型管理」**：顯示各模型佔用空間、裝置相容建議、下載/刪除/重新校驗按鈕。
3. **推論架構（`MLComputeUnits.all`）**：
   - 優先走 **Apple Neural Engine（ANE）+ Metal GPU**，輸入格式為 `CVPixelBuffer`（避免多餘 CPU ↔ GPU 複製）。
   - **任意小數時間戳支援**：直接接收 `FrameSampleRequest` 中的 `(frame0, frame1, fractionT ∈ (0, 1))`，精準生成任意慢動作倍率與動態速度曲線對應的中間幀。
4. **防 OOM 高解析度策略**：
   - 若輸入 ≥ 1440p 或裝置屬於 Tier B/C，不直接將整張 4K 送入 RIFE，而是採用：
     1. 降採樣至 `1080p`（或 `720p`）推論光流與遮罩；
     2. 將預測光流場雙線性上採樣回原解析度，於 Metal Compute Shader 完成雙向 Warp 與混合（或採用重疊邊界的 Tiling 分塊推論）。
5. **場景切換偵測（Scene Cut Detection）**：
   - 在呼叫 RIFE 前計算 `frame0` 與 `frame1` 的輕量特徵（`64×36` 縮圖之直方圖巴氏距離 + 亮度平均絕對誤差 SAD）。
   - 當綜合差異超過 `sceneCutThreshold`（預設 `0.35`）時判定為切鏡：**跳過 RIFE 插補**，改以 `fractionT < 0.5 ? frame0 : frame1` 直接切換，徹底消除跨鏡頭果凍鬼影。

### 3.2 片段預烘焙快取（Pre-render / Bake Cache）
為了不在滑動時間軸時即時硬算 AI 補幀導致手機發燙掉幀：
- **快取金鑰（Content Hash）**：`SHA256(sourceAssetID + timeRange + timeRemapHash + interpolationMode + modelVariant + sceneCutThreshold)`。
- **快取格式**：本地 `Caches/BakedClips/<hash>.mov`（HEVC 10-bit 或 ProRes Proxy，視磁碟空間與裝置支援決定）。
- **行為**：
  - 使用者按下「預烘焙此片段」後，由背景 `ExportBakeActor` 跑完並回寫進度條；完成後時間軸該片段顯示**綠色快取指示條**，預覽直接讀取快取達 60fps。
  - 若使用者修改變速曲線，雜湊自動變更並標記快取失效，預覽自動切回 `frameBlend` 直到重新烘焙或匯出。

### 3.3 iOS 26 MetalFX Frame Interpolation（`MTLFXFrameInterpolator`）
- 作為 M4 階段的**評估與選配項目**。
- **定位差異**：
  - `MTLFXFrameInterpolator` 專為遊戲「相鄰兩幀固定產生 1 張中間幀（2x）」最佳化，效能極高且省電；
  - 若實機驗證搭配光流估算的 `motionTexture` 品質良好，將開放於「**固定 2x 升格模式（如 30fps → 60fps / 60fps → 120fps）**」；
  - **曲線變速（Velocity / 任意 `t ∈ (0, 1)`）仍以 RIFE 為唯一主力引擎**。

---

## 4. 雙模式動態模糊（Motion Blur）

### 4.1 模式一：Transform 快門動態模糊（AE 原生感）
- 當 `layer.isMotionBlurEnabled && comp.isMotionBlurEnabled` 時啟用。
- **原理**：在當前輸出幀時間 `t` 與快門開啟區間 `[t - shutterOffset, t + shutterOffset]`（快門角度 `180°` 代表 `0.5 / fps` 秒；最大支援 `720°`）內，均勻或抖動（jittered）採樣 `N` 個子時間點，分別計算該圖層的 `Transform`（含 `Parent` 遞迴矩陣）並於 FP16 緩衝區加權平均累加。
- **效能最佳化**：
  - 先比對快門起終點的 `Transform` 矩陣差值，若當幀幾乎靜止則自動退化為 **1 sample**（零額外開銷）。
  - 預覽採樣數預設 `4～8`，匯出預設 `16～32`（使用者可調）。

### 4.2 模式二：光流像素級動態模糊（RSMB 等效，`fx.pixel_motion_blur`）
- **原理**：對相鄰兩幀影片計算雙向光流向量場（可複用輕量金字塔 Lucas-Kanade / Farneback Metal Shader 或共享快取光流場），再對每個像素沿著 `(vx, vy) * blurAmount` 方向執行自適應多點採樣模糊。
- **保護機制**：加入邊緣與信心度權重（防止背景移動拖曳靜止前景產生光暈滲漏）。
- 支援掛載在單一圖層（讓原片人物/動作絲滑）或全域輸出前。

---

## 5. 模組化特效註冊表（`EffectRegistry`）與關鍵 Shader 規格

### 5.1 插件式註冊架構
每個特效實作統一的 Descriptor + Render Kernel，UI、關鍵幀、曲線、Undo/Redo、JSON 與 ZIP 預設匯入匯出皆由註冊表自動驅動：

```swift
public struct ParameterDescriptor: Sendable, Codable {
    public let key: String
    public let displayName: String
    public let type: ParameterType // float, angle, vec2, color, bool, enum, resource
    public let defaultValue: PropertyValue
    public let range: ClosedRange<Double>?
    public let unitLabel: String?
    public let isAnimatable: Bool
}

public struct EffectDescriptor: Sendable, Codable {
    public let id: String                  // 如 "fx.motion_curve_blur"
    public let category: EffectCategory    // distort / blur / color / stylize / generate / keying / upscale / time
    public let displayName: String
    public let searchAliases: [String]     // 如 ["S_BlurMoCurves", "BlurMoCurves"]
    public let minTier: HardwareTier       // 提示裝置效能需求
    public let parameters: [ParameterDescriptor]
}

public protocol MetalEffectKernel: Sendable {
    var descriptorID: String { get }
    func encode(
        context: inout RenderContext,
        input: any MTLTexture,
        output: any MTLTexture,
        evaluatedParams: EvaluatedEffectParams
    ) throws
}
```

### 5.2 核心高頻特效 Shader 演算法拆解
1. **`distort.turbulent_displace`（湍流置換）**：
   - 使用 2D/3D Simplex Noise 實作多八度 FBM（`complexity` 控制 octaves 1～8，建議小數混合平滑過渡）。
   - `evolution` 控制第 3 維偏移；開啟 `cycleEvolution` 時改用圓環取樣 `(cos(θ), sin(θ))` 實現無縫循環。
   - 支援 `Turbulent`（雙獨立雜訊偏移 X/Y）、`Bulge`（輻射狀脹縮）、`Twist`（旋渦角度偏移），以及邊緣模式（Clamp / Reflect / Transparent）。
2. **`distort.motion_tile`（動態拼貼）**：
   - 單 Pass Compute/Fragment Shader：縮放 UV 並依 `outputWidth / outputHeight` 擴展畫布採樣範圍，開啟 `mirrorEdges` 時對奇數週期執行 `1.0 - frac(uv)` 鏡像翻轉，消除甩鏡黑邊。
3. **`fx.motion_curve_blur`（動態曲線模糊變形，`S_BlurMoCurves` 等效）**：
   - 單 Pass 整合：先於子時間點計算 `Z-Dist`、`Shift`、`Rotate` 反向變換矩陣，搭配 `Wrap Mode`（Reflect/Tile/Black），對快門路徑上 `8～24` 個採樣點（預覽自動降採樣）進行 UV 積分平均，避免先 Blur 再 Transform 造成的邊界裁切。
4. **`fx.multi_octave_shake`（進階多頻震動，`S_Shake` 等效）**：
   - 使用確定性 PRNG + 多八度平滑雜訊（Value/Perlin Noise）產生 X / Y / Z-Tilt 位移與旋轉，可套用 `MotionTile` 鏡像邊緣並與 `MotionCurveBlur` 同構多採樣動態模糊。
5. **`fx.deep_bloom`（物理深度發光，Deep Glow 等效）**：
   - 實作 **Mipmap / Dual-Kawase 降採樣與升採樣鏈（5～7 階）**：
     1. Prefilter（Soft-knee Threshold 萃取高光）
     2. 逐階 2× Downsample（支援 `aspectRatio` 調整 X/Y 擴散比例形成橫向拉絲感）
     3. 逐階加權 Upsample（套用反平方律物理衰減權重，疊加微小色散偏移）
     4. 與原圖相加並加上極微量藍噪點 Dither（消除暗部色帶）。

---

## 6. 效能、記憶體（Jetsam）與散熱保護策略

1. **統一 `TexturePool` 與 `MTLHeap` 複用**：
   - 禁止在每一幀渲染迴圈中反覆呼叫 `device.makeTexture()`；所有中繼紋理皆向 `TexturePool` 借用，依 `(width, height, pixelFormat, usage)` 分桶快取，並在單幀 CommandBuffer 完成（`addCompletedHandler`）後立即歸還。
   - **記憶體警戒上限**：依據 `os_proc_available_memory()` 動態計算預算；超過預算 70% 時釋放未使用的歷史快取與縮小 `TexturePool`。
2. **預覽與匯出雙軌策略**：
   - 預覽支援 `1/1` / `1/2` / `1/4` 解析度與「暫停重負載特效（Bypass Heavy FX）」快捷開關。
   - **拖曳時間軸（Scrubbing）降載**：手指快速滑動時自動暫時以 `1/2` 解析度與關閉多採樣 Motion Blur 渲染，放手停幀後立刻補繪 `1/1` 高品質畫面。
3. **散熱降頻監控（`ProcessInfo.thermalState`）**：
   - `.serious`：彈出非侵入式提示，預覽自動降一階解析度、暫停即時 RIFE 預覽（匯出仍維持品質但主動插入微小冷卻節流避免系統強制中止）。
   - `.critical`：鎖定預覽幀率至 30fps 並暫停背景預烘焙任務。
4. **Render Graph 裁剪與快取**：
   - 不在當前播放時間範圍（`inPoint...outPoint`）或 `opacity == 0` 或被隱藏的圖層完全跳過解碼與渲染。
   - 靜態純色/圖片層且參數未動畫化時快取其 `Effect Stack` 輸出紋理。
