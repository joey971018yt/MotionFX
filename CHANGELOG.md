# MotionFX 版本更新紀錄 (CHANGELOG)

本文件記錄 **MotionFX** 每個發布版本的詳細更新內容、對應 PR、建置編號與台灣時間（`UTC+8`）發布紀錄。  
所有歷史版本皆可於 [GitHub Releases](https://github.com/joey971018yt/MotionFX/releases) 下載，最新正式版固定可由 [Releases Latest](https://github.com/joey971018yt/MotionFX/releases/latest) 取得。

> **自動更新來源（BariStore / AltStore / SideStore）**：  
> `https://raw.githubusercontent.com/joey971018yt/MotionFX/altsource/apps.json`
>
> **版本命名規則（SemVer `MAJOR.MINOR.PATCH`）**：  
> - **第一位（Major）**：大規模整改／架構與 UI 重塑（例：`1.x.y` → `2.0.0`）  
> - **第一個小數點後（Minor）**：新增少數功能（例：`1.0.45` → `1.1.0`）  
> - **第二個小數點後（Patch）**：修復 Bug 與細部調整（例：`1.0.45` → `1.0.46`）  
> *(註：`v1.0.13`～`v1.0.45` 為早期自動流水號時期發布，自本規則啟用後改由 `VERSION` 檔與 `./scripts/bump-version.sh` 控制。)*

---

## [v2.12.0] - 2027-01-02

### 白話說明（給一般用戶）

- 一次新增 18 款「紅巨人」風格特效，涵蓋光學輝光、鏡頭眩光、地板倒影、電影青橙調色、底片模擬、人像柔膚、老電影刮痕、霓虹靈氣、全息投影、復古 8mm 底片與稜鏡折射。
- 直接在特效面板搜尋「紅巨人」就能一次找到所有新特效，每一款都支援即時預覽、關鍵幀動畫與本機 GPU 加速，不需安裝任何外部外掛。

### 技術／更新細節（給進階用戶與開發者）

- **目錄與架構**：內建特效目錄由 **78 → 96**（GPU 特效 **76 → 94**、Metal kernels **53 → 72**）。新增 `EffectFamily.vfx`（「Red Giant VFX」）並擴充 `.magic`（8 款）與 `.universe`（8 款）插件對照與「紅巨人」跨家族搜尋。
- **第一批 Red Giant VFX Suite（`RedGiantVFX.metal`）**：
  - `fx.optical_glow`（光學反平方輝光 / `VFX Optical Glow`）
  - `fx.chromatic_displacement`（色散位移 / `VFX Chromatic Displacement`）
  - `fx.lens_flare`（真實鏡頭眩光 / `VFX Real Lens Flares`）
  - `fx.planar_reflection`（鏡面地板倒影 / `VFX Reflection`）
  - `fx.drop_shadow_3d`（透視長投影 / `VFX Shadow`）
  - `fx.heat_distortion`（熱浪空氣扭曲 / `VFX Heat Wave`）
- **第二批 Red Giant Magic Bullet（`RedGiantMagicBullet.metal`）**：
  - `fx.cinema_mojo`（電影青橙調色 / `Magic Bullet Mojo II`）
  - `fx.film_emulation`（膠片底片模擬 / `Magic Bullet Film`，含 `kodak2383`、`fuji3510`、`portra`、`bleach`、`bw_tri_x`）
  - `fx.skin_retouch`（人像柔膚修飾 / `Magic Bullet Cosmo II`，HSV 膚色隔離＋13-tap 雙邊濾波＋`showMask`）
  - `fx.film_renoiser`（電影噪點重塑 / `Magic Bullet Renoiser`）
  - `fx.colorista_grade`（分區電影調色 / `Magic Bullet Colorista`）
  - `fx.vintage_misfire`（老電影膠片做舊 / `Magic Bullet Misfire`）
- **第三批 Red Giant Universe（`RedGiantUniverse.metal`）**：
  - `fx.uni_ecto`（靈氣霓虹發光 / `Universe Ecto`）
  - `fx.uni_holomatrix`（科幻全息投影 / `Universe Holomatrix II`）
  - `fx.uni_retrograde`（復古 8mm 底片 / `Universe Retrograde`，含 `super8`/`8mm`/`16mm` 片框）
  - `fx.uni_prism_displacement`（稜鏡折射位移 / `Universe Prism Displacement`）
  - `fx.uni_chromatic_aberration`（鏡頭色差畸變 / `Universe Chromatic Aberration`）
  - `fx.uni_finisher`（質感微雕潤飾 / `Universe Finisher`）
- **驗證**：靜態檢查 `94/96`、72 kernels、0 HLSL；本機 SwiftPM 單元測試 **126/126** 通過（含三組搜尋／預設值與真實 Metal GPU 像素測試）；本機 Xcode 27.3 Release iOS（build `84`）建置成功。

## [v2.11.0] - 2027-01-01

- 在特效的「⋯」選單拷貝參數，再到同專案的其他片段貼為新特效，或覆寫指定的同款特效。關鍵幀依片段入點對齊，覆寫時保留目標的遮罩與開關。
- 主時間軸的關鍵幀磁吸範圍從 14 pt 縮小至 6 pt。縮放上限提高至每秒 1,200 pt，60 fps 時每幀可相隔 20 pt。
- 特效面板將後加入的一般特效排在上方，維持原有渲染順序。逐字動畫與時間殘影保留在來源端。
- 放大時間軸時優先固定播放頭的位置，播放頭在畫面外時則固定視窗中央的時間點。高倍率下尺規顯示逐幀刻度。

## [v2.10.1] - 2027-01-01

- 時間軸工具列改用無框圖示與文字，新增「分割」按鈕，「MB」改為「動態模糊」。變速與超分統一從檢查器開啟。
- 時間軸依匯入順序分別顯示「影片 1」「音訊 1」等名稱，保留自訂名稱、分割片段後綴及原始檔名。軌道、波形、關鍵幀位置與操作手勢維持原樣。

## [v2.10.0] - 2027-01-01

- 在首頁「設定」的「影片與效能」選擇系統自動、硬體優先或軟體優先。H.264 和 HEVC 無法使用指定模式時會回到系統處理。
- 新增播放預讀與效能監視器，可查看 FPS、GPU 耗時、記憶體、快取與編解碼狀態。預讀預設開啟，監視器預設關閉。
- 支援直接讀取 SDR 影片的 NV12 影格，減少格式轉換。播放時降低體積光線的取樣量，暫停及匯出維持完整取樣。
- 新增萬花筒、鏡像反射、漩渦扭轉、浮雕、色階分離與霓虹描邊。
- 修正已套用特效無法收合的問題。可用 BCC、Sapphire 等插件名稱尋找對應的 MotionFX 原生效果。

## [v2.9.0] - 2027-01-01

- 改善預覽卡頓。暫停時按需重繪，減少 GPU 工作堆積，延長影片影格的保留時間，並調整鎖屏恢復後的畫面提交順序。
- 影片與圖片特效跟隨預覽比例運算，重用暫存紋理並降低快取上限。匯出維持完整解析度。
- 新增 19 款原生轉場，包含快速甩鏡、底片燃燒、穿梭運鏡、立體方塊與光束爆發。部分轉場可獨立調整緩入、緩出、回彈和動態模糊。
- 文字圖層新增「逐字動畫」，影片圖層新增「時間殘影」，另有「流光掃過」。在特效面板搜尋 Film Impact 可找到適用的新效果，使用「隨機變化」可保留進度和已設定的關鍵幀。

---

## [v2.8.0] - 2026-12-31

- 特效目錄的「全部」按分類顯示項目數量，預設收合，可同時展開多個分類。點選上方分類即可直接瀏覽該類特效。
- 搜尋名稱或別名時自動展開符合的分類，清除搜尋後恢復原本的展開狀態。

---

## [v2.7.0] - 2026-12-31

- 特效面板新增「轉場」分類，提供變焦、旋轉、交叉溶解與亮度溶解，支援進場、出場和雙圖層 A/B。
- 轉場進度可設定關鍵幀、編輯曲線，或一鍵套用兩個圖層的重疊時段。
- 雙圖層轉場只在兩層同時可見時生效。每個圖層同一時間限參與一組 A/B 轉場。

---

## [v2.6.0] - 2026-12-31

- 簡易與專業變速曲線依圖表刻度計算，拉開倒放與定格刻度。舊曲線保留原播放效果，編輯後採用新算法。
- 曲線編輯頁新增可拖曳預覽時間軸，變速頁可循環播放選取片段。長按播放鍵兩側的按鈕可連續逐格移動。
- 文字縮放和旋轉預設跟隨藍框中心，支援自訂錨點。舊專案中已縮放或旋轉的文字可能因預設錨點改變而移位。

---

## [v2.5.2] - 2026-12-31

- 文字圖層的藍色選取框和四角控制點現在貼合字形與描邊，會隨字體、字級、換行和對齊方式更新。
- 拖曳磁吸、置中與貼合畫布也改用文字範圍。既有字幕的位置及匯出畫面維持不變。

---

## [v2.5.1] - 2026-12-31

- 修正字幕開啟黑色描邊時，中文字筆畫交叉處出現黑線或斷筆的問題。
- 修正半透明字幕的字形與描邊重疊處顏色變深的問題。

---

## [v2.5.0] - 2026-12-31

- 點「＋」→「文字」立即建立並選取文字圖層，自動開啟屬性面板，直接在畫布顯示預設文字。
- 在屬性面板直接輸入多行字幕、切換或匯入字體、調整字級、顏色、描邊及位置。畫布即時更新，不必再按「套用」。
- 新增靠左、置中、靠右對齊。舊專案維持置中。手機橫向可在畫布旁展開或收合文字屬性。

---

## [v2.4.0] - 2026-12-31

- 「＋」→「文字（字幕）」可從播放頭加入多行字幕，預設 3 秒。選取後可在「屬性」修改文字、字體、字級、顏色、黑色描邊及位置。
- 文字圖層可單獨套用特效、蒙版和關鍵幀。分割片段時保留字體與樣式。
- 內建 Noto Sans TC 黑體及 Noto Serif TC 明體，支援匯入 TTF、OTF 字體供目前專案使用。

---

## [v2.3.0] - 2026-12-30

- 時間軸新增「合成長度」。可輸入 1–600 秒、設為播放頭位置，或拖動尺規上的橘色終點。縮短合成會限制播放與匯出範圍，仍保留範圍外的片段及關鍵幀。
- 特效滑桿改用非線性刻度。0–1、1–10、10–100 各占相同距離，負值左右對稱。從目前數值開始拖曳，也可點按數值直接輸入。
- 移除時間軸上的「補幀」快捷鍵，補幀設定與預烘焙仍可在「變速」面板使用。

---

## [v2.2.1] - 2026-12-30

- 修正補幀預烘焙後影片被拉寬的問題。分離縮放 X、Y 並重設為 100% 時，影像會依原始素材比例對齊藍色選取框。
- 修正匯出影片後手動或自動儲存至相簿時可能閃退的問題。

---

## [v2.2.0] - 2026-12-30

- 新增 RIFE v4.25 Lite 與 v4.26，可分別指定預覽和匯出模型，也能由裝置自動選擇。
- 支援 HDR 預覽與 HEVC Main 10（BT.2020 HLG）匯出，可在匯出完成後直接儲存到相簿。

### 補幀與效能

- 保留 RIFE v4 Classic 和 LiquidInbetween。升級時依已下載的模型內容辨識舊版設定。
- 在影片圖層的「變速」選擇 AI 補幀。預覽與預烘焙共用模型，最終匯出會重新推論。
- 新模型預設開啟快速補幀，降低推論解析度並重用縮放結果。影片輸出尺寸不變，若需要更多細節可關閉快速補幀。

### 色彩與儲存

- 支援 PQ 與 HLG 素材的延伸動態範圍預覽。HDR 匯出統一轉為 HLG，不保留 Dolby Vision 動態中繼資料。AI 插值使用 8-bit HLG 代理影格。
- 可選擇匯出後自動存入相簿，僅要求新增權限。也可繼續使用系統分享功能。

---

## [v2.1.0] - 2026-12-30 (Build 56)
- **發布時間**：2026-12-30 14:32 (UTC+8) · **PR**：[#15](https://github.com/joey971018yt/MotionFX/pull/15) · **Commit**：`b705fa8` · **建置**：Xcode 26 (Apple Silicon `arm64`)
- **Release**：[v2.1.0](https://github.com/joey971018yt/MotionFX/releases/tag/v2.1.0)

### 新增與改進
- **移除預設「主背景圖層」**：新建專案不再自動加入無用的「主背景圖層」，並於空時間軸顯示簡潔引導提示。
- **修正圖層上下順序邏輯（AE 標準由上而下堆疊）**：新圖層改為插入 `layers[0]`（時間軸最上方），且 `RenderActor` 改以 `comp.layers.reversed()` 由底層畫至頂層，確保時間軸最上方圖層永遠位於畫面最前景，調整圖層可正確作用於下方所有圖層。
- **時間軸關鍵幀與拖曳時間線雙向磁吸強化**：將蒙版關鍵幀納入 `TimelineKeyframeOwner` 與磁吸目標；加寬時間尺規／播放頭拖曳熱區（34pt）並提升為 `highPriorityGesture`；磁吸感應半徑增至 `14pt`；長按拖曳關鍵幀時播放頭保持靜止以利對齊白色時間線，並為對齊／吸附的關鍵幀菱形加上高亮外框。
- **修正 RIFE 模型 Lite／進階版大小順序**：將精巧版（`4.8 MB`，`singletonstudio/RIFE-CoreML`）對應為 `.lite`，進階任意時間點版（`9.0 MB`，`jc-builds/LiquidInbetween`）對應為 `.standard`，並更新名稱與說明。
- **範本預設套用支援選擇「目標專案」與「目標圖層」**：點擊「範本預設 → 套用」會開啟目標選擇面板，可挑選任一既有專案與其下任一畫面圖層，或選擇「新增調整圖層（置頂套用）」。

---

## [v2.0.1] - 2026-12-30 (Build 54)
- **發布時間**：2026-12-30 14:07 (UTC+8) · **PR**：[#14](https://github.com/joey971018yt/MotionFX/pull/14) · **Commit**：`6193e00` · **建置**：Xcode 26 (Apple Silicon `arm64`)
- **Release**：[v2.0.1](https://github.com/joey971018yt/MotionFX/releases/tag/v2.0.1)

### 修復與更新
- **替換全新 MotionFX App Icon**：更新 `AppIcon-1024.png`（不透明 RGB 1024×1024 PNG），並修改發布流程使 BariStore / AltStore 來源圖示（`altsource/icon.png`）每次發布自動由真實 AppIcon 縮放同步。
- **修復 RIFE 光流補幀模型下載卡在 0%**：將無效的佔位網址替換為固定 Commit 的 MIT 開源 Core ML FP16 RIFE 模型（`RIFE Lite · 任意時間點` 512×512 與 `RIFE v4 HD · 高畫質` 960×544／544×960），啟用逐檔與目錄樹 SHA-256 校驗、修正 `URLSession` 無限等待與錯誤回報（顯示連線中／位元組進度／校驗安裝中／重試），並支援 `.mlpackage` 目錄與 STORE-mode `.zip` 驗證安裝及動態 Core ML 推論（含無 `t` 輸入模型遞迴二分補幀）。
- **修復時間軸「選取」多選模式點擊「取消」後工具列按鈕消失**：進入多選模式時備份目前選取的圖層與特效，取消多選時自動還原，並補齊無選取圖層時的 `TimelineNormalBar` 版面保護，避免只剩選取與時間軸縮放按鈕。

---

## [v2.0.0] - 2026-12-30 (Build 51)
- **發布時間**：2026-12-30 13:38 (UTC+8) · **PR**：[#13](https://github.com/joey971018yt/MotionFX/pull/13) · **Commit**：`5e8ede4` · **建置**：Xcode 26 (Apple Silicon `arm64`)
- **Release**：[v2.0.0](https://github.com/joey971018yt/MotionFX/releases/tag/v2.0.0)

### 重大更新（UI 大改版＋蒙版與顏色遮罩）
- **Studio Cobalt 全介面美術大改版**：新增集中式 `DesignTokens.swift`、`StudioMicroSlider.swift` 與 `StudioScrubField.swift`（水平拖曳微調、點擊鍵入精確數值、回轉箭頭重置），全面改用中性深灰面板與克制強調色，重構大廳、工作區、預覽窗、時間軸、檢視器與曲線／變速面板。
- **Phase 1 — 特效蒙版與圖層蒙版系統**：新增 `MaskGeometry`、`MaskSelection`、`InspectorMaskSection`、`CanvasMaskEditorOverlay` 與 Metal `effect_mask_blend_kernel`。支援矩形／橢圓／自由路徑、反轉、羽化、擴張、不透明度與關鍵幀動畫；開啟「畫布編輯蒙版」可直接拖曳移動／縮放／旋轉與調羽化，並提供預覽窗透明棋盤格切換。
- **Phase 2 — 新特效「顏色遮罩」與畫布吸管**：新增 `key.color_mask`（特效目錄擴充至 **46 款**、45 GPU 效果分支、46 Metal kernels）與 `color_mask_kernel`（透明遮罩／局部留色／黑白遮罩檢視／目標色替換），並新增 `CanvasEyedropper`（讀取特效前 3×3 像素透明加權平均）。
- **MP4 匯出穩定性與測試補強**：修復音訊尾端長於視訊時末幀無法維持並加速 AAC 完成信號；補齊 `MaskTests`、`MaskRasterTests` 與 `VideoExportTests`（共 **69 項**單元測試全數通過）。

---

## [v1.0.45] - 2026-12-30 (Build 45)
- **發布時間**：2026-12-30 10:42 (UTC+8) · **PR**：[#12](https://github.com/joey971018yt/MotionFX/pull/12) · **Commit**：`f199af9` · **建置**：Xcode 26 (Apple Silicon `arm64`)
- **Release**：[v1.0.45](https://github.com/joey971018yt/MotionFX/releases/tag/v1.0.45)

### 新增與改進
- 在 iPhone 與 iPad 的「＋」選單新增 **「匯入影片」**：支援從「照片圖庫」（`PhotosPicker` 單選，不需完整圖庫權限）或「檔案」匯入。
- 新增 **「從影片提取音訊」**：提供相同兩種來源，透過 `AVFoundation` 產生獨立 M4A 音軌並沿用波形分析與手動節拍偵測。
- 新增 `MediaImportTests`（59 項單元測試全數通過）。

---

## [v1.0.43] - 2026-12-30 (Build 43)
- **發布時間**：2026-12-30 08:31 (UTC+8) · **PR**：[#11](https://github.com/joey971018yt/MotionFX/pull/11) · **Commit**：`042a04b` · **建置**：Xcode 26 (Apple Silicon `arm64`)
- **Release**：[v1.0.43](https://github.com/joey971018yt/MotionFX/releases/tag/v1.0.43)

### 修復
- 修正專業速度曲線（Speed Graph）負倍率倒放時定格與越界後換向延遲問題：依裁切範圍內首個非零倍率決定起點（負速由尾端開始、正速由頭端開始、起始為 `0x` 時先定格）。
- `VelocityIntegrator.BoundedPlayback` 於換向處扣除越界位移，支援預覽拖曳、匯出與音訊取樣非順序查詢。
- 專業 Speed Graph 預烘焙快取金鑰加入 `signed-v2`，避免誤用舊版定格快取。

---

## [v1.0.41] - 2026-12-30 (Build 41)
- **發布時間**：2026-12-30 07:25 (UTC+8) · **PR**：[#10](https://github.com/joey971018yt/MotionFX/pull/10) · **Commit**：`f221849` · **建置**：Xcode 26 (Apple Silicon `arm64`)
- **Release**：[v1.0.41](https://github.com/joey971018yt/MotionFX/releases/tag/v1.0.41)

### 新增與改進
- 檢視器「曲線」分頁升級為 **「變速」專欄**（保留屬性／特效曲線入口）：
  - 線性變速基準滑桿（`0.1x–10x`，`0.1x / 1x / 2x / 5x / 10x` 節點磁吸與手動輸入）。
  - 進階曲線變速開關（啟用時停用線性變速防衝突），提供 **簡易模式（7 組模板、無負倍率）** 與 **專業模式（Speed Graph / Time Remap）**。
- `ClipTimeMap` 統一預覽、匯出、預合成與音訊之來源時間映射；預烘焙快取金鑰納入時間原點與伸縮倍率。
- 時間軸控制列新增獨立 **「倒放」按鈕**（僅對影片與音訊開放，嚴格以裁切頭／裁切尾為基準）。
- 時間軸新增 **「選取」多選模式** 與 **「建立複合片段（預合成）」** 功能：建立透明子合成、保留層序與內部關聯、同步平移時間重映射鍵、支援進入／返回導覽與遞迴混音匯出。

---

## [v1.0.38] - 2026-12-30 (Build 38)
- **發布時間**：2026-12-30 06:53 (UTC+8) · **PR**：[#9](https://github.com/joey971018yt/MotionFX/pull/9) · **Commit**：`ac4c54d` · **建置**：Xcode 27.2 (Apple Silicon `arm64`)
- **Release**：[v1.0.38](https://github.com/joey971018yt/MotionFX/releases/tag/v1.0.38)

### 新增與改進
- 新增 `GraphWorkspace`：屬性曲線編輯器改為單一 Metal 預覽工作區（寬螢幕左右並排、窄螢幕上下排列），支援播放、逐格、固定時間軸與復原／重做。
- 支援點按菱形選取、長按 `0.22s` 水平拖曳移動目前屬性之關鍵幀（含磁吸與相鄰幀／片段邊界保護）。

---

## [v1.0.35] - 2026-12-30 (Build 35)
- **發布時間**：2026-12-30 00:46 (UTC+8) · **PR**：[#8](https://github.com/joey971018yt/MotionFX/pull/8) · **Commit**：`553895d` · **建置**：Xcode 26 (Apple Silicon `arm64`)
- **Release**：[v1.0.35](https://github.com/joey971018yt/MotionFX/releases/tag/v1.0.35)

### 新增
- 新增 **16 款內建 Metal 特效**（特效目錄擴充至 **45 款**，44 個影像效果分支、43 個 Metal kernel），包含波形變形、球面化、數位塊狀故障、色階、雙色調、三色調、馬賽克、邊緣偵測、閾值、星芒閃光、體積光線、映像管掃描線、VHS 磁帶、底片光暈、柔焦濾鏡與亮度摳像。
- 新增 **4 組內建預設**：斷訊卡點、逆光星芒、午夜錄影帶、暖調底片。

---

## [v1.0.32] - 2026-12-29 (Build 32)
- **發布時間**：2026-12-29 20:54 (UTC+8) · **PR**：[#7](https://github.com/joey971018yt/MotionFX/pull/7) · **Commit**：`af940b6` · **建置**：Xcode 26 (Apple Silicon `arm64`)
- **Release**：[v1.0.32](https://github.com/joey971018yt/MotionFX/releases/tag/v1.0.32)

### 改進與修復
- 直式模式（`iPadNarrowLayout` / `iPhonePortraitLayout`）檢視器改為 **內嵌於時間軸下方**（`DockedPortraitInspectorContainer`），不再彈出覆蓋預覽與時間軸的視窗，支援拖曳調整高度、雙擊重置與收合。
- 修復時間軸右側尺規與軌道頂部留白偏移問題，確保與左側「圖層」標題切齊 `y = 0`。
- 全專案移除不存在的 `"magnet"` / `"magnet.fill"` SF Symbol，統一替換為 `"scope"` 並將時間軸磁吸開關改為常駐膠囊按鈕。
- 移除時間軸工具列與上方 `transportBar` 重複的按鈕，並將時間軸縮放滑桿加寬至 `116–180pt`。

---

## [v1.0.29] - 2026-12-29 (Build 29)
- **發布時間**：2026-12-29 19:38 (UTC+8) · **PR**：[#6](https://github.com/joey971018yt/MotionFX/pull/6) · **Commit**：`7378fd4` · **建置**：Xcode 26.6 (Apple Silicon `arm64`)
- **Release**：[v1.0.29](https://github.com/joey971018yt/MotionFX/releases/tag/v1.0.29)

### 修復與建置調整
- 修復 iPadOS 27.3.1 點進舊專案／新建專案時因 `TypeDecoder` 遞迴溢位導致的立即閃退問題（將 `InspectorPanelView`、`GraphEditorView`、`TimelineView` 拆解為非泛型具體 `@MainActor private struct` 防火牆）。
- CI Runner 切換為官方 Apple Silicon `macos-26`（`arm64` / Xcode 26.6），並加入架構檢查防護。

---

## [v1.0.25] - 2026-12-29 (Build 25)
- **發布時間**：2026-12-29 17:15 (UTC+8) · **PR**：[#5](https://github.com/joey971018yt/MotionFX/pull/5) · **Commit**：`d719c74` · **建置**：Xcode 27 (Apple Silicon `arm64`)
- **Release**：[v1.0.25](https://github.com/joey971018yt/MotionFX/releases/tag/v1.0.25)

### 新增與修復
- 放大特效與 Transform 的關鍵幀／曲線按鈕觸控熱區，修正曲線／變速面板未拉開時字體重疊。
- 重構曲線編輯器三步式關鍵幀互動，並於主時間軸上方新增 `< / ＋關鍵幀 / >` 快速控制組。
- 特效卡片新增紅色垃圾桶刪除鈕；依素材類型過濾時間軸與屬性面板操作項目。
- 修正音訊匯入紅／藍標記與刪除後殘留問題（改為手動偵測節拍、刪除音訊同步清除對應節拍與波形）。
- 新增時間軸關鍵幀菱形點擊選取＋長按拖曳改時間，以及 `TimelineSnapEngine` 全域時間軸磁吸（35 項測試通過）。

---

## [v1.0.22] - 2026-12-29 (Build 22)
- **發布時間**：2026-12-29 14:35 (UTC+8) · **PR**：[#4](https://github.com/joey971018yt/MotionFX/pull/4) · **Commit**：`572efdb` · **建置**：Xcode 27 (Apple Silicon `arm64`)
- **Release**：[v1.0.22](https://github.com/joey971018yt/MotionFX/releases/tag/v1.0.22)

### 新增與改進
- 擴充 16 款特效的可自訂參數並同步更新 6 個 Metal Shader（維持 29 個內建特效 ID 向下相容）。
- 支援 AE 級全屬性關鍵幀（含 Transform 9 通道與旋轉錨點、特效各參數分量）、自動插幀與特效堆疊排序／複製／重置。
- 曲線編輯器串接 `activeGraphTarget`、支援貝茲／線性／定格插值模式與全部 8 組貝茲預設；時間軸新增 `◆ N` 關鍵幀數量徽章（33 項測試通過）。

---

## [v1.0.18] - 2026-12-29 (Build 18)
- **發布時間**：2026-12-29 13:08 (UTC+8) · **PR**：[#3](https://github.com/joey971018yt/MotionFX/pull/3) · **Commit**：`b68142b` · **建置**：Xcode 27 (Apple Silicon `arm64`)
- **Release**：[v1.0.18](https://github.com/joey971018yt/MotionFX/releases/tag/v1.0.18)

### 新增與改進
- 將縮放基準點固定為「素材中心點」（不可更改）。
- 新增可自訂旋轉錨點（預設素材中心點，附解鎖開關、拉桿、手動輸入、預覽窗手指拖曳與不隨畫面旋轉的延伸虛線準星）。
- 提供 9 點磁吸（素材中心、四頂點、四邊中點），並將錨點座標嚴格夾緊於預覽視窗範圍內（31 項測試通過）。

---

## [v1.0.16] - 2026-12-29 (Build 16)
- **發布時間**：2026-12-29 12:03 (UTC+8) · **PR**：[#2](https://github.com/joey971018yt/MotionFX/pull/2) · **Commit**：`092e628` · **建置**：Xcode 27 (Apple Silicon `arm64`)
- **Release**：[v1.0.16](https://github.com/joey971018yt/MotionFX/releases/tag/v1.0.16)

### 新增與修復
- 修復影片／圖片於 `1/1`（及 `1/2`、`1/4`、匯出）自動滿版貼合與置中問題。
- 新增時間軸片段左右邊緣拖曳修剪（Trim）手把與即時磁吸 HUD；主背景與圖層支援長度調整與合成總時長設定。
- 支援縮放 X/Y 軸分離控制與關鍵幀獨立編輯；Transform 位置／縮放／旋轉滑桿全面接入即時磁吸與單筆 Undo。

---

## [v1.0.15] - 2026-12-29 (Build 15)
- **發布時間**：2026-12-29 11:04 (UTC+8) · **PR**：[#1](https://github.com/joey971018yt/MotionFX/pull/1) · **Commit**：`8be19c1` · **建置**：Xcode 27 (Apple Silicon `arm64`)
- **Release**：[v1.0.15](https://github.com/joey971018yt/MotionFX/releases/tag/v1.0.15)

### 新增與修復
- 修復匯入影片泛白問題（sRGB 輸入紋理與 HDR-only 壓縮）及 `1/2`、`1/4` 預覽縮小問題（雙線性取樣鋪滿輸出）。
- 新增畫布單指拖曳移動與 6 線吸附、Transform 重置按鈕、四邊裁切、水平／垂直反轉、片段倒放與刪除。
- 新增 MP4 限定匯出選項：H.264 / HEVC 自選、推薦／自訂位元率（`500–100,000 kbps`，1 kbps 精度）與 AAC 音訊碼率（`128 / 192 / 256 / 320 kbps`）。
- 新增時間軸長按 `0.25s` 拖曳換軌、上方快速動作欄、可拖曳調整比例分割面板與滿版 `1024×1024` `AppIcon`。

---

## [v1.0.13] - 2026-12-29 (Build 13)
- **發布時間**：2026-12-29 09:12 (UTC+8) · **Commit**：`786e017` · **建置**：Xcode 27
- **Release**：[v1.0.13](https://github.com/joey971018yt/MotionFX/releases/tag/v1.0.13)

### 新增與修復
- 支援自訂畫布像素長寬與長寬比（不再限制固定 16:9 / 9:16），補齊 `2560×1080` (`21:9`) 比例標籤並修復調整畫布大小時的快取清除。
- 修復特效目錄於直版與橫版頁面的文字與圖示溢出重疊問題。
- 新增 BariStore / AltStore / SideStore 自動更新來源（`altsource/apps.json`）並移除特定第三方插件名稱字樣。

---

## [v0.1.0] - 2026-12-29 (Build 1)
- **發布時間**：2026-12-29 07:50 (UTC+8) · **Commit**：`4de2349` · **建置**：Xcode 27
- **Release**：[v0.1.0](https://github.com/joey971018yt/MotionFX/releases/tag/v0.1.0)

### 初始發布
- MotionFX 首次完整未簽章 iOS / iPadOS 26+ IPA 發布。
- 建立核心模組架構（`EditorCore`、`CurveMath`、`EffectRegistry`、`PresetArchive`）、Metal 渲染引擎、29 款內建特效、雙超分（AMD FSR 1.0 / MetalFX）、可選 RIFE 光流補幀與 `.mfxpreset.zip` / `.mfxproj.zip` 分享封裝。
