# MotionFX（暫定專案名）— iOS 26 / iPadOS 26 AE 級短影音動效剪輯軟體

專為 **AMV / Velocity / Reels / 卡點轉場** 打造的行動端合成與動態圖形（Motion Graphics）剪輯軟體。鎖定 **iOS 26.0 / iPadOS 26.0** 以上版本，直接吃滿 **Metal 4**、**Apple MetalFX**、**Apple Neural Engine（ANE）** 與 **Studio Cobalt** 深色介面，目標是在 iPhone 與 iPad 上提供接近桌面端 After Effects 的曲線控制、特效堆疊與高畫質輸出體驗。

---

## 局部特效與顏色遮罩

- **局部特效**　加入「湍流置換」，展開「特效蒙版」並新增橢圓。圈內套用扭曲，圈外保留原圖。開啟「畫布編輯蒙版」後可移動、縮放、旋轉和調整羽化。點一下菱形設定關鍵幀，再移動播放頭調整位置或尺寸。X／Y 共用位置關鍵幀，寬／高共用尺寸關鍵幀。
- **圖層蒙版**　在「屬性」新增圖層蒙版，可裁出透明區域。調整圖層的蒙版則會保留下方原圖。預覽窗左上角的棋盤格可暫時隱藏合成背景色，不影響匯出。
- **顏色遮罩**　在「特效」搜尋「留色」。按目標顏色旁的吸管，在畫布拖曳並放開以取樣。吸管讀取該特效之前的圖層影像，中央 3×3 像素依透明度加權。預設「透明遮罩」會留下選取色，其餘區域變透明。可切換「黑白遮罩檢視」調整容差，再選「局部留色」或「目標色替換」。
- **數值編輯**　水平拖曳數值微調，點一下輸入精確數字，按回轉箭頭還原預設值。

## 進階特效與內建預設

在「檢視器 → 特效」用中文名稱或英文別名搜尋，點選「＋」加入圖層。目錄共 46 項，包含 45 項影像效果與獨立的光流變速。以下 17 項使用內建 Metal 核心，無需安裝第三方外掛。

| 類別 | 新增效果 | 試用方式 |
|---|---|---|
| 扭曲 | 波形變形、球面化、數位塊狀故障 | 將波形方向設為 90°，配合故障強度從 90% 降至 0%，做出水平訊號錯位。 |
| 調色 | 色階、雙色調、三色調 | 在色階選擇單一色頻，或用三色調的中間調位置調整上色分界。 |
| 風格化 | 馬賽克、邊緣偵測、閾值、星芒閃光、體積光線、映像管掃描線、VHS 磁帶、底片光暈 | 搜尋 `S_Glint` 或 `S_Rays`，以亮部閾值篩選光源，再用角度或中心關鍵幀帶動光效。 |
| 模糊、摳像 | 柔焦濾鏡、亮度摳像、顏色遮罩 | 黑底光效素材可用「亮度摳像」移除暗部，調整羽化保留半透明邊緣。 |

專案大廳可直接套用「斷訊卡點」、「逆光星芒」、「午夜錄影帶」與「暖調底片」。前兩組的關鍵幀會隨片段長度伸縮。VHS 和數位故障使用時間與種子計算雜訊，固定種子即可重現相同時間點的效果。

---

## 核心定位與差異化特色

| 維度 | 規劃重點 |
|---|---|
| **目標平台** | 同時支援 **iPhone**（直式拇指操作 + 橫式預覽）與 **iPad**（橫式專業工作區 + Apple Pencil / 鍵盤快捷鍵）；支援自訂畫布像素長寬與比例；最低門檻 **iOS 26.0 / iPadOS 26.0** |
| **曲線靈魂** | 同時支援 **Value Graph / Speed Graph**、三次貝茲雙手把（鎖定/斷開）、X/Y 軸分離、曲線複製貼上與自訂預設 |
| **曲線變速** | 整合 **Speed Ramp** 速度曲線（`0.05x～10x`、`0x` 定格、負值倒放）與 AE 風格 **Time Remap**，搭配音訊波形與節拍磁吸 |
| **雙超分自選** | 開放用戶自由切換 **AMD FSR 1.0（EASU + RCAS）** 與 **Apple MetalFX（Spatial / Temporal）**，內建畫布即時分割對比滑桿 |
| **補幀與模糊** | 可選下載 **RIFE Core ML** 光流補幀（支援任意小數時間戳 `t ∈ (0, 1)` + 切鏡偵測 + 預烘焙快取）、評估 **MetalFX Frame Interpolation（固定 2x）**，以及雙模式動態模糊（Transform 快門多採樣 + 像素級光流模糊） |
| **特效生態** | 涵蓋 AE 原生核心特效與熱門第三方插件（Sapphire / Deep Glow / BCC / Magic Bullet Looks / Universe / Twixtor / RSMB）等效自研 FP16 Metal Shader，並附 **短影音卡點／轉場／4K 調色一鍵預設包** |
| **分享格式** | 統一採用 **ZIP 封裝格式**（預設包 `.mfxpreset.zip`、完整專案包 `.mfxproj.zip`），含校驗碼、安全解壓防護與自訂 `UTType` 整合 |

---

## 規格文件導覽

| 文件 | 說明 | 適合對象 |
|---|---|---|
| [00-PRD-and-Roadmap.md](docs/00-PRD-and-Roadmap.md) | 產品需求文件、裝置效能分級（Tier A/B/C）、完整特效目錄（Effect Catalog）與 M1～M5 里程碑驗收標準 | PM、設計、開發 |
| [01-Data-Model-and-ZIP-Format.md](docs/01-Data-Model-and-ZIP-Format.md) | `Project / Composition / Layer / Keyframe / Velocity` 資料模型、貝茲曲線與速度積分演算法、Undo/Redo 設計、`.mfxpreset.zip` 與 `.mfxproj.zip` 規格與安全性規範 | 核心架構、後端/序列化、測試 |
| [02-Render-Pipeline-Metal4-Upscaling-RIFE.md](docs/02-Render-Pipeline-Metal4-Upscaling-RIFE.md) | FP16 線性 Metal 4 渲染管線、`UpscalerEngine`（FSR 1.0 + MetalFX）、RIFE Core ML 按需下載與切鏡偵測、預烘焙快取、雙模式動態模糊、模組化 `EffectRegistry` 與記憶體/散熱保護 | 圖形渲染、ML、效能調校 |
| [03-UI-UX-iPhone-iPad-Wireframes.md](docs/03-UI-UX-iPhone-iPad-Wireframes.md) | iOS 26 / iPadOS 26 Liquid Glass 自適應佈局、iPhone 直/橫式與 iPad 橫式 ASCII 線框圖、曲線編輯器與變速互動手勢、分割對比滑桿與鍵盤快捷鍵對照表 | UI/UX、SwiftUI/UIKit |
| [04-Xcode-Project-Structure-and-Engineering-Plan.md](docs/04-Xcode-Project-Structure-and-Engineering-Plan.md) | 模組化 Swift Package + Xcode 目錄樹、Swift 6 嚴格並發模型、測試與壓測策略、M1～M5 開發衝刺（Sprint）與 Definition of Done | 技術負責人、iOS 工程師 |

| [CHANGELOG.md](CHANGELOG.md) | 完整版本更新紀錄（`v0.1.0` 至今）、對應 PR、發布時間與 [GitHub Releases](https://github.com/joey971018yt/MotionFX/releases) 下載連結 | 所有使用者與開發者 |

---

## 開發環境說明

- 目前工作區為 Linux 環境，適合進行架構設計、規格文件維護、純 Swift 核心套件邏輯與單元測試、以及 Metal Shader 程式碼撰寫與靜態審查。
- iOS Release 建置與自動打包使用 **Apple Silicon `macos-26`（`arm64` / Xcode 26）**（維持最低部署門檻 **iOS 26.0 / iPadOS 26.0**），並依根目錄 `VERSION` 檔（**SemVer `MAJOR.MINOR.PATCH`**：大改版進第一位、新增少數功能進第二位、修復 Bug 進第三位）發布獨立版本號未簽章 `.ipa`，完整歷史版本與正確發布時間保留於 [GitHub Releases](https://github.com/joey971018yt/MotionFX/releases)（最新版本：[Releases Latest](https://github.com/joey971018yt/MotionFX/releases/latest)）。
- **BariStore / SideStore / AltStore 自動更新來源（AltSource JSON）**：`https://raw.githubusercontent.com/joey971018yt/MotionFX/altsource/apps.json`（採用 SemVer 數值排序與單調遞增 `buildVersion`，保留歷史版本清單）。

---

## 命名與合規聲明

- 文件內提及之 Adobe After Effects、Boris FX Sapphire、Deep Glow、BCC、Magic Bullet Looks、Red Giant Universe、Twixtor、RSMB 等名稱僅作為功能等效定位與搜尋別名參考；正式 App 內所有特效與 Shader 均為自主研發，並採用自有命名以符合 App Store 審核規範與商標法規。
