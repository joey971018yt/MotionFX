# 00｜產品需求文件（PRD）、特效目錄與路線圖

- **文件版本**：v1.0
- **目標系統**：iOS 26.0+ / iPadOS 26.0+
- **產品定位**：專攻短影音（AMV / Velocity / Reels / TikTok / 卡點轉場）的行動端 AE 級動態合成與剪輯軟體

---

## 1. 產品定位與目標用戶

### 1.1 解決的核心痛點
現有行動端剪輯 App 在「快」與「模板化」表現不錯，但在進階玩家真正重視的 **速度曲線（Speed Graph）手感**、**Velocity 絲滑慢動作**、**類 AE 多採樣動態模糊**、**藍寶石級轉場震動/模糊** 與 **高品質超分銳化（4K CC）** 上仍與桌面端 After Effects 落差極大。

### 1.2 核心目標用戶（Personas）
1. **短影音卡點 / AMV 剪輯師（主力族群）**：重度使用 `Speed Graph`、`Velocity`、`BlurMoCurves` 推拉轉場、`Shake`、`Deep Glow`、`Turbulent Displace`、`4K CC` 調色與 ZIP 預設包分享。
2. **行動端 Motion Graphics 創作者**：常在 iPad 上搭配 Apple Pencil 精調關鍵幀曲線、遮罩路徑與多層 `Parenting / Pre-comp` 合成。
3. **進階實拍創作者**：需要流暢的 Curves 變速、光流動態模糊（RSMB 感）與即時 `MetalFX / FSR 1.0` 超分畫質增強。

---

## 2. 平台門檻與裝置效能分級

### 2.1 最低系統門檻
- **iOS 26.0 / iPadOS 26.0** 以上。
- 直接採用 **Metal 4** 指令管線、**MetalFX**（Spatial / Temporal / Frame Interpolation 評估）、**SwiftUI（Liquid Glass）**、**Swift 6 Strict Concurrency** 與 **AVFoundation** 硬體編解碼。
- **不向下相容 iOS 25 及更舊版本**，避免舊版渲染 API 與 UI 樣式分叉包袱。

### 2.2 硬體效能分級（Hardware Capability Tiers）

App 啟動時會依據晶片與統一記憶體容量自動設定預設畫質策略（用戶仍可手動覆蓋）：

| 分級 | 代表晶片 / 裝置 | 預覽預設解析度 | Transform Motion Blur 預覽採樣 | RIFE 建議 | 超分預覽 | 匯出上限 |
|---|---|---|---|---|---|---|
| **Tier A（旗艦）** | A17 Pro、A18 / A19 系列、M2 / M3 / M4 / M5 iPad | `1/1`（複雜合成自動降 `1/2`） | `8` samples | 支援即時預覽輕量版 + 匯出/預烘焙（Full/Lite） | MetalFX Spatial / Temporal、FSR 1.0 皆可即時 | 4K 60fps（HEVC / ProRes） |
| **Tier B（標準）** | A15、A16 Bionic、M1 iPad | `1/2`（可切 `1/1`） | `4～6` samples | 建議單片段預烘焙或匯出套用 | MetalFX Spatial、FSR 1.0 即時；Temporal 視負載 | 4K 30fps / 1080p 60fps |
| **Tier C（入門相容）** | A13、A14 Bionic（支援 iOS 26 機型） | `1/2` 或 `1/4` | 預覽關閉或 `4` samples | 僅限匯出或低解析度預烘焙 | FSR 1.0（EASU+RCAS）與 MetalFX Spatial（依負載） | 1080p 60fps（4K 警告記憶體風險） |

---

## 3. 核心功能矩陣與里程碑（M1～M5）

### M1：iOS 26 地基與引擎核心
**目標**：可建立專案、管理多圖層、即時 Metal 4 預覽並穩定匯出影片。

- 專案管理（新增、複製、刪除、自動存檔、縮圖生成）。
- 畫布設定：比例（`9:16`、`16:9`、`1:1`、`4:5`、自訂）、解析度（720p / 1080p / 2K / 4K）、幀率（24 / 30 / 60 fps）、背景色/透明背景。
- 圖層基礎型別：影片、圖片、純色（Solid）、基礎形狀（矩形/圓形/星形）、文字、音訊。
- Transform 基礎屬性（Position / Scale / Rotation / Anchor Point / Opacity）與線性關鍵幀。
- 時間軸基礎：裁切（Trim）、分割（Split）、排序、隱藏/鎖定/獨奏（Solo）。
- Undo / Redo 歷史紀錄（至少 100 步）與連續手勢合併。
- Metal 4 FP16 線性合成管線、`TexturePool`、`EffectRegistry` 框架。
- AVFoundation 匯出（H.264 / HEVC，MP4 / MOV）。

**驗收標準（AC）**：
- 5 層 1080p 素材合成下，Tier A/B 裝置預覽穩定 ≥ 55 fps。
- 連續執行 50 次拖曳/分割/Undo/Redo 狀態一致無崩潰。
- 1080p 60fps 30 秒影片可完整匯出且音畫同步誤差 ≤ 1 幀。

---

### M2：曲線與變速靈魂 + iPhone/iPad 雙端介面
**目標**：打造同級產品最順手的曲線與變速工作流，並完成雙裝置自適應介面。

- **自適應 UI**：iPhone 直式編輯 + 橫式全螢幕預覽；iPad 橫式工作區 + 外接鍵盤快捷鍵 + Apple Pencil 支援。
- **完整關鍵幀與曲線編輯器（Graph Editor）**：
  - Value Graph（值曲線）與 Speed Graph（速度曲線）即時切換。
  - 三次貝茲雙手把（鎖定平滑 / 斷開獨立）。
  - Position X / Y 軸分離（`separateDimensions`）。
  - 預設曲線庫（Linear、Easy Ease、Fast-Out、Expo、Overshoot、Bounce）與自訂曲線收藏夾。
  - 多選關鍵幀一鍵複製/貼上曲線。
- **曲線變速（Velocity / Time Remapping）**：
  - 速度曲線模式（Speed Ramp：`0.05x～10x`、`0x` 定格、負值倒放）。
  - AE 時間重映射模式（Time Remap 關鍵幀）。
  - 每片段獨立插值模式切換（Nearest / Frame Blend / RIFE 預留接口 / MetalFX 2x 預留接口）。
- **音訊波形與節拍工作流**：高精度波形顯示、手動邊播邊打點（Mark）、自動節拍偵測（Beat Marker）、時間軸與變速點自動磁吸。
- **ZIP 基礎封裝**：實作 `.mfxpreset.zip` 與 `.mfxproj.zip` 核心打包/解包與安全校驗模組。

**驗收標準（AC）**：
- 曲線拖曳互動維持 120Hz（ProMotion 裝置）無明顯卡頓。
- 變速積分測試誤差 ≤ `1e-4` 秒，支援定格與倒放片段無黑幀。
- 匯出/匯入 `.mfxproj.zip` 後所有軌道、關鍵幀、曲線與素材完整還原。

---

### M3：AE 核心動效與第一波短影音必備特效（Top 25）
**目標**：不靠其他軟體，直接剪出高水準 AMV / Velocity / Reels 轉場與質感。

- **合成結構**：父子綁定（Parenting）、空物件（Null Layer）、調整圖層（Adjustment Layer）。
- **動態模糊（模式一）**：Transform 快門角度多採樣動態模糊（預覽 4～8 / 匯出 16～32 samples）。
- **基礎遮罩與混合模式**：矩形/圓形遮罩（羽化/反轉）、Normal / Add / Screen / Multiply / Overlay / Difference 等常用混合模式。
- **Top 25 特效實作**：含 `MotionTile`、`MotionCurveBlur`（`S_BlurMoCurves` 等效）、`MultiOctaveShake`（`S_Shake` 等效）、`TurbulentDisplace`、`DeepBloom`、`OpticsCompensation`、方向/縮放/高斯模糊、`ChromaticWarp`、`MicroContrastSharpen`、基礎調色與 `.cube` LUT 等（詳見第 4 節）。
- **預設系統 v1**：支援將多特效 + 關鍵幀 + 曲線存成 `.mfxpreset.zip` 並透過 Share Sheet / AirDrop 分享。

**驗收標準（AC）**：
- 堆疊 1 個 Adjustment Layer（含 `MotionTile` + `MotionCurveBlur` + `DeepBloom` + `ColorAdjust`）於 1080p 1/2 預覽維持流暢播放。
- 匯出的 Transform Motion Blur 在高速推拉/甩鏡時無明顯殘影斷層。

---

### M4：雙超分自選 + AI 光流補幀 + 像素動態模糊
**目標**：達成 4K 畫質增強與極致絲滑慢動作。

- **超解析度引擎（用戶自選）**：
  - **AMD FSR 1.0**（MSL Compute Shader：EASU 12-tap + RCAS 銳化，可單獨掛載 RCAS）。
  - **Apple MetalFX Spatial**（`MTLFXSpatialScaler`）。
  - **Apple MetalFX Temporal**（`MTLFXTemporalScaler`，搭配估測 `motionTexture` 與切鏡 `reset`）。
  - 支援單圖層套用與全域匯出套用。
  - **畫布即時分割對比滑桿（Before / After Split View）**。
- **RIFE Core ML 可選下載模組**：
  - 按需下載 FP16 `.mlpackage`（續傳、SHA-256 校驗、空間管理與刪除）。
  - 支援任意小數時間戳 `t ∈ (0, 1)`，完美配合 Speed Ramp。
  - **場景切換偵測（Scene Cut Detection）**，切鏡處自動停用插補避免鬼影。
  - 支援「僅匯出時套用」與「單片段預烘焙快取（Pre-render Bake）」。
- **光流像素動態模糊（RSMB 等效）**：`PixelMotionBlur`。
- **iOS 26 MetalFX Frame Interpolation 評估整合**：實機評估 `MTLFXFrameInterpolator` 作為固定 `2x`（如 30→60fps）快速補幀選項。

**驗收標準（AC）**：
- 分割對比滑桿可即時對比「原片 / FSR 1.0 / MetalFX Spatial / MetalFX Temporal」。
- RIFE 在 0.25x 曲線慢動作且含切鏡的測試影片上，切鏡前後零果凍鬼影、慢動作流暢。
- 4K 匯出搭配超分與 RIFE 在 Tier A/B 裝置不觸發 Jetsam OOM 閃退。

---

### M5：完整特效生態與專業工作流擴展
**目標**：補齊第二波進階特效與創作生態工具。

- **進階合成**：預合成（Pre-compose / Group，支援巢狀合成）、鋼筆貝茲路徑遮罩（含 Mask Path 關鍵幀動畫）、文字動畫器（逐字/逐詞 Range Selector）與自訂字體匯入（TTF / OTF）。
- **第二波特效**：`VHS`、`DigitalGlitch`、`VolumetricRays`、`StarGlint`、`MultiLensFlare`、`FilmHalation`、`HeatwaveDistort`、`EctoEdgeGlow`、`ChromaKey`（綠幕摳像）、`LumaKey`、簡化表達式修飾器（`Wiggle` / `Loop` / `AudioReact`）。
- **熱門風格預設包**：內建並支援社群匯入 OmarFX 風格 X-Shake、Impact Zoom 轉場、4K CC 調色預設包、閃黑/閃白節拍預設。
- **效率增強**：iPadOS 26 外接螢幕全螢幕預覽、Apple Pencil 懸停微調、專案雲端同步預留介面（iCloud Drive）。

**驗收標準（AC）**：
- Pre-compose 巢狀 2 層以上可正確渲染並保留透明通道與 Parenting。
- 匯入第三方社群分享之 `.mfxpreset.zip`（含 LUT 與預覽圖）可完整套用並顯示正確安全驗證結果。

---

## 4. 完整特效與預設目錄（Effect Catalog）

> **命名規範**：所有特效在程式與 UI 上採用自有專業名稱，並內建**搜尋別名索引（Search Aliases）**，讓習慣桌面端 AE 或常用插件的剪輯師能直接輸入關鍵字找到對應特效。所有參數預設皆支援關鍵幀動畫與曲線調整。

### 4.1 A 組：AE 原生核心等效特效

#### 扭曲變形（Distort）
| 自有特效 ID / 顯示名稱 | 搜尋別名 | 關鍵參數 | 階段 |
|---|---|---|---|
| `distort.turbulent_displace` **湍流置換** | Turbulent Displace, 置換, 波紋 | 類型（Turbulent / Bulge / Twist）、Amount、Size、Complexity、Evolution（支援循環）、Offset、邊緣模式 | M3 |
| `distort.motion_tile` **動態拼貼** | Motion Tile, 拼貼, 鏡像邊緣 | Tile Center、Tile Width/Height、Output Width/Height、Phase、Mirror Edges（開關） | M3 |
| `distort.optics_compensation` **光學補償** | Optics Compensation, 魚眼, 拉鏡畸變 | Field of View、Reverse Lens Distortion、View Center、Optimal Pixels | M3 |
| `distort.transform` **幾何變換** | Transform, 獨立變換 | Anchor、Position、Scale X/Y、Rotation、Skew、Opacity、獨立 Shutter Angle | M3 |
| `distort.wave_warp` **波形變形** | Wave Warp, 波浪 | Wave Type（Sine/Square/Triangle/Noise）、Height、Width、Direction、Speed、Phase、Pinning | M5 |
| `distort.spherize` **球面化** | Spherize, 凸鏡 | Radius、Center | M5 |
| `distort.displacement_map` **置換貼圖** | Displacement Map | Source Layer、Max Horizontal/Vertical Displacement、Use For H/V、Edge Behavior | M5 |
| `distort.mesh_warp` **網格扭曲** | Mesh Warp, 液化 | Rows/Cols、網格控制點偏移 | M5 |

#### 模糊與銳化（Blur & Sharpen）
| 自有特效 ID / 顯示名稱 | 搜尋別名 | 關鍵參數 | 階段 |
|---|---|---|---|
| `blur.gaussian` **高斯模糊** | Gaussian Blur | Blurriness、Dimensions（H+V/H/V）、Repeat Edge Pixels | M3 |
| `blur.directional` **方向模糊** | Directional Blur, 運動模糊 | Direction（角度）、Blur Length | M3 |
| `blur.zoom_radial` **放射縮放模糊** | CC Radial Fast Blur, Zoom Blur | Center、Amount、Zoom/Spin 模式 | M3 |
| `blur.unsharp_mask` **非銳化遮罩** | Unsharp Mask, 銳化 | Amount、Radius、Threshold | M3 |
| `blur.camera_lens` **鏡頭散景模糊** | Camera Lens Blur, Bokeh | Blur Radius、Iris Shape、Highlight Gain/Threshold | M5 |

#### 調色與風格化（Color & Stylize）
| 自有特效 ID / 顯示名稱 | 搜尋別名 | 關鍵參數 | 階段 |
|---|---|---|---|
| `color.exposure` **曝光度** | Exposure, 閃白, 閃黑 | Exposure（EV）、Offset、Gamma Correction | M3 |
| `color.basic` **基礎調色** | Brightness/Contrast, 飽和度 | Brightness、Contrast、Saturation、Vibrance、Temperature、Tint | M3 |
| `color.hsl` **色相與飽和度** | Hue/Saturation, HSL | Master & 6 色相區間（Hue / Sat / Lightness） | M3 |
| `color.levels` **色階** | Levels | Input Black/White、Gamma、Output Black/White（RGB / 單通道） | M3 |
| `color.rgb_curves` **RGB 曲線** | Curves, 曲線調色 | Master / R / G / B 貝茲控制點 | M3 |
| `color.lut` **LUT 色彩查找表** | LUT, .cube | `.cube` 檔案、Intensity（0～100%） | M3 |
| `color.tint` **雙色調** | Tint, 黑白, 上色 | Map Black To、Map White To、Amount to Tint | M3 |
| `color.tritone` **三色調** | Tritone | Highlights、Midtones、Shadows、Blend | M5 |
| `stylize.glow` **基礎發光** | Glow, 輝光 | Threshold、Radius、Intensity、A/B Color、Composite Mode | M3 |
| `stylize.vignette` **暗角** | Vignette, 壓角 | Amount、Midpoint、Roundness、Feather | M3 |
| `stylize.film_grain` **顆粒雜訊** | Noise, Grain, 雜訊 | Amount、Size、Color/Mono、Animated Seed | M3 |
| `stylize.mosaic` **馬賽克** | Mosaic, 像素化 | Horizontal/Vertical Blocks、Sharp Colors | M5 |
| `stylize.find_edges` **邊緣偵測** | Find Edges | Invert、Blend with Original | M5 |
| `stylize.threshold` **閾值** | Threshold | Level、Softness | M5 |
| `stylize.invert` **色彩反轉** | Invert, 負片 | Channel（RGB/Alpha/Luminance）、Blend | M3 |
| `stylize.echo` **殘影拖尾** | Echo, 抽幀殘影 | Echo Time、Number of Echoes、Starting Intensity、Decay、Operator | M5 |

#### 生成與摳像（Generate & Keying）
| 自有特效 ID / 顯示名稱 | 搜尋別名 | 關鍵參數 | 階段 |
|---|---|---|---|
| `generate.gradient` **四色漸層** | 4-Color Gradient, Ramp | 4 點位置與顏色、Blend、Jitter | M5 |
| `generate.fill` **純色填充** | Fill | Color、Opacity、All Masks | M3 |
| `generate.stroke` **描邊** | Stroke | Color、Brush Size、Hardness、Start/End | M5 |
| `key.chroma` **色度去背** | Keylight, 綠幕, 藍幕 | Screen Color、Balance、Clip Black/White、Despill、Edge Feather | M5 |
| `key.luma` **亮度摳像** | Luma Key | Key Type（Brighter/Darker）、Threshold、Tolerance、Feather | M5 |

---

### 4.2 B 組：熱門第三方插件等效組

#### Sapphire（藍寶石）風格等效
| 自有特效 ID / 顯示名稱 | 搜尋別名（僅供搜尋索引） | 關鍵參數 | 階段 |
|---|---|---|---|
| `fx.motion_curve_blur` **動態曲線模糊變形** | S_BlurMoCurves, BlurMoCurves, 推拉轉場 | Shift X/Y、Rotate、Z-Dist（縮放）、Wrap Mode（Reflect/Tile/Black）、Motion Blur Length、Shutter Samples | M3 |
| `fx.multi_octave_shake` **進階多頻震動** | S_Shake, Shake, 震動, 卡點震 | Amplitude、Frequency、X/Y/Z/Tilt 獨立強度與相位、Octaves、Seed、Wrap Mode、Motion Blur | M3 |
| `fx.chromatic_warp` **色散畸變** | S_DistortChroma, S_WarpChroma, RGB Split, 色差 | Red/Green/Blue 獨立縮放/偏移/旋轉、Steps 平滑漸層色散、Center、Edge Mode | M3 |
| `fx.prism_glow` **稜鏡高階輝光** | S_Glow, S_UltraGlow | Brightness、Threshold、Glow Width X/Y、RGB 偏移色散、Inner/Outer Falloff、Tint | M3 |
| `fx.exposure_flicker` **曝光閃爍** | S_Flicker, Flicker, 頻閃 | Amplitude、Frequency、Rand Seed、Color/Luma 模式 | M3 |
| `fx.star_glint` **星芒閃光** | S_Glint, 星芒 | Threshold、Brightness、Size、Points（4/6/8）、Angle、Rainbow Dispersion | M5 |
| `fx.volumetric_rays` **體積光線** | S_Rays, Rays, 丁達爾光 | Source Center、Threshold、Ray Length、Brightness、Falloff、Color | M5 |
| `fx.edge_rays` **邊緣光芒** | S_EdgeRays | Edge Threshold、Ray Length、Color、Glow Blend | M5 |
| `fx.crt_scanlines` **掃描線** | S_ScanLines, Scanlines | Line Frequency、Thickness、Sharpness、Drift Speed、Opacity | M5 |
| `fx.tv_signal_damage` **訊號干擾** | S_TVDamage, 雪花干擾 | Static Noise、Interlace、Roll Offset、Color Drift、V-Hold | M5 |
| `fx.halftone_dots` **半色調網點** | S_Halftone, 漫畫網點 | Dot Frequency、Angle、Color Mode（Mono/CMYK）、Softness | M5 |
| `fx.multi_lens_flare` **多元素鏡頭光暈** | S_LensFlare, Optical Flares | Position（支援追蹤亮點）、Brightness、Scale、Color、Flare Preset | M5 |

#### Deep Glow 風格等效
| 自有特效 ID / 顯示名稱 | 搜尋別名 | 關鍵參數 | 階段 |
|---|---|---|---|
| `fx.deep_bloom` **物理深度發光** | Deep Glow, Bloom | Radius、Exposure、Threshold、Threshold Smooth、Aspect Ratio（橫向拉絲）、Chromatic Aberration、Tint、Dither、Unmult | M3 |

#### BCC / Magic Bullet Looks / Universe 風格等效
| 自有特效 ID / 顯示名稱 | 搜尋別名 | 關鍵參數 | 階段 |
|---|---|---|---|
| `fx.micro_contrast_sharpen` **高畫質微對比銳化** | BCC Unsharp Mask, Clarity, 4K CC | Amount、Radius、Edge Threshold、Shadow/Highlight Protection | M3 |
| `fx.color_wheels` **三向色輪** | Magic Bullet, Lift Gamma Gain | Lift / Gamma / Gain 色輪與亮度、Contrast Pivot、Saturation | M3 |
| `fx.film_halation` **底片光暈** | Halation, 紅暈 | Threshold、Spread、Strength、Hue（暖紅/橘）、Blend | M5 |
| `fx.pro_diffusion` **柔焦濾鏡** | Diffusion, Black Pro-Mist | Strength、Radius、Shadow Lift、Warmth | M5 |
| `fx.vhs_tape` **VHS 磁帶** | Universe VHS, 復古錄影帶 | Chroma Shift、Tracking Roll、Tape Noise、Luma Blur、Wobble、Edge Sharpen | M5 |
| `fx.digital_glitch` **數位塊狀故障** | Glitch, RGB Glitch | Block Size、Intensity、RGB Offset、Frame Rate、Seed | M5 |
| `fx.heatwave_distort` **熱浪扭曲** | Heatwave | Intensity、Speed、Frequency、Blur Amount、Direction | M5 |
| `fx.ecto_edge_glow` **邊緣能量發光** | Ecto, 能量輪廓 | Threshold、Glow Color A/B、Width、Turbulence Speed | M5 |

#### Twixtor / RSMB / 畫質增強等效
| 自有特效 ID / 顯示名稱 | 搜尋別名 | 關鍵參數 | 階段 |
|---|---|---|---|
| `time.optical_flow_retime` **AI 光流曲線變速** | Twixtor, RIFE, 補幀 | 綁定 `VelocityCurve`、Scene Cut Sensitivity、模型品質（Lite/Standard）、Pre-bake 按鈕 | M4 |
| `fx.pixel_motion_blur` **光流像素動態模糊** | RSMB, Motion Blur | Blur Amount、Sensitivity、Vector Smoothness、Preview Quality | M4 |
| `upscale.fsr1` **AMD FSR 1.0 超分/銳化** | FSR, EASU, RCAS, 超解析 | Mode（Upscale / RCAS Only）、Scale Factor、RCAS Sharpness（0.0～1.0） | M4 |
| `upscale.metalfx` **Apple MetalFX 超分** | MetalFX, Spatial, Temporal | Engine（Spatial / Temporal）、Color Processing（Perceptual/Linear）、Post Sharpen、Scene Reset Threshold | M4 |

---

### 4.3 C 組：熱門短影音風格一鍵預設包（`.mfxpreset.zip`）
支援將「多個特效實例 + 關鍵幀 + 貝茲曲線 + LUT」打包分享。內建範本包含：
1. **OmarFX 風格 X-Shake / Impact Shake**：高衝擊卡點震動（結合 `MotionTile` + `MultiOctaveShake` + `MotionCurveBlur` + 曝光閃白）。
2. **BlurMoCurves 推拉轉場包**：Pull-In / Pull-Out / Spin-Zoom 含預設極速 Speed Graph。
3. **4K CC 高質感調色包**：動漫（AMV）/ 足球運動 / 電影冷暖調色（串接 `FSR 1.0 RCAS` 或 `MetalFX` + `MicroContrastSharpen` + `DeepBloom` + `ColorWheels` + `Vignette`）。
4. **節拍衝擊包**：Beat Flash（閃白/閃黑）、RGB Split Impact、Turbulent Glitch Hit。
