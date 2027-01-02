# MotionFX Agent 接力交接文件 (`HANDOFF.md`)

> 最後更新於 2027-01-02 11:13 (UTC+8)。GitHub Release 與 BariStore 已發布 **v2.12.0**。所有 Xcode 工作一律在本機執行。

## 1. 當前最新狀態

- [MotionFX v2.12.0](https://github.com/joey971018yt/MotionFX/releases/tag/v2.12.0)（build 84，iOS / iPadOS 26.0 起），程式碼 `08d223d`，發布標籤 `af4efe4`。一次新增 18 款 Red Giant 紅巨人原生 Metal 特效（VFX Suite 6 ＋ Magic Bullet 6 ＋ Universe 6），特效目錄擴至 **96**（94 GPU / 72 Metal kernels）。
- 本機 Xcode 27.3、SwiftPM 126/126 通過。[Linux 靜態檢查](https://github.com/joey971018yt/MotionFX/actions/runs/53240351762)與[發布](https://github.com/joey971018yt/MotionFX/actions/runs/53240377700)成功。
- [MotionFX-unsigned.ipa](https://github.com/joey971018yt/MotionFX/releases/download/v2.12.0/MotionFX-unsigned.ipa) 共 23,449,788 bytes，SHA-256 為 `b7a44f47c81ebd5a64491a198d646afa1efa35e5614f194160222f028f579f52`。
- [BariStore / AltStore / SideStore](https://raw.githubusercontent.com/joey971018yt/MotionFX/altsource/apps.json) 已更新（`2333fa01`，保留 30 個版本）。[完整更新紀錄](../CHANGELOG.md)。
- [前版 v2.11.0](https://github.com/joey971018yt/MotionFX/releases/tag/v2.11.0)（build 83，`d98ac04` / `8567a41`）新增跨片段貼上特效參數，調整特效面板順序、關鍵幀磁吸與時間軸縮放。
- [前版 v2.10.1](https://github.com/joey971018yt/MotionFX/releases/tag/v2.10.1)（build 82）簡化時間軸工具列與影音顯示名稱。
- [前版 v2.10.0](https://github.com/joey971018yt/MotionFX/releases/tag/v2.10.0)（build 81）新增六款特效、編解碼偏好、預讀與效能監視器。
- [前版 v2.9.0](https://github.com/joey971018yt/MotionFX/releases/tag/v2.9.0)（build 80）新增 19 款轉場與 3 款圖層特效。
- [前版 v2.8.0](https://github.com/joey971018yt/MotionFX/releases/tag/v2.8.0)（build 79）可收合的特效分類與分組搜尋。
- [前版 v2.7.0](https://github.com/joey971018yt/MotionFX/releases/tag/v2.7.0)（build 78）四款原生轉場及雙圖層進度控制。
- [前版 v2.6.0](https://github.com/joey971018yt/MotionFX/releases/tag/v2.6.0)（build 77）文字錨點、變速曲線與預覽時間軸。
- [前版 v2.5.2](https://github.com/joey971018yt/MotionFX/releases/tag/v2.5.2)（build 76）文字選取框與磁吸貼合字形。
- [前版 v2.5.1](https://github.com/joey971018yt/MotionFX/releases/tag/v2.5.1)（build 75）修正字幕描邊斷筆。
- [前版 v2.5.0](https://github.com/joey971018yt/MotionFX/releases/tag/v2.5.0)（build 74）可直接在屬性面板編輯字幕。
- [前版 v2.4.0](https://github.com/joey971018yt/MotionFX/releases/tag/v2.4.0)（build 73，`483150c`）新增可編輯字幕與專案字體。
- [前版 v2.3.0](https://github.com/joey971018yt/MotionFX/releases/tag/v2.3.0)（build 72，`21004bf`）新增合成長度與特效非線性滑桿。
- [前版 v2.2.1](https://github.com/joey971018yt/MotionFX/releases/tag/v2.2.1)（build 71，`8595355`）修正補幀影片比例與相簿寫入閃退。
- 前版 v2.2.0（build 68，`d24a792`）的[建置](https://github.com/joey971018yt/MotionFX/actions/runs/52750966737)與[發布](https://github.com/joey971018yt/MotionFX/actions/runs/52753559490)。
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

## 2. Agent 接力協作規範與交接紀錄（Agent Relay Log）

> **本專案由多個 Agent 輪流協作開發。** 每位 Agent 接手前請先讀本節最新紀錄，結束／交接前務必在「交接紀錄」**最上方**新增一筆，讓下一位 Agent 清楚掌握異動內容、驗證結果與注意事項。

### 接力規則
1. **接手前**：先執行 `git status -sb && git log -n 5 --oneline` 確認目前分支、基準 Commit 與是否存在未提交改動，並閱讀本節最新紀錄與第 4 節「核心架構與不可破壞之約定」。
2. **建置方式**：所有 Xcode 編譯、測試及正式打包**一律在本地 Mac 運行**（詳見第 5 節），不要依賴雲端 GitHub Actions 排隊驗證，也不要為了驗證編譯而臨時修改 `.github/workflows/ios-build.yml`。
3. **交接前**：在下方「交接紀錄」最上方新增一筆紀錄（包含：時間、Agent／環境、基準與結束 Commit／未提交狀態、完成內容與主要異動檔案、驗證結果、給下一位 Agent 的待辦與注意事項）。
4. **純文件提交**：若僅更新文件並推送至 `main`，commit message 請加上 `[skip ci]`，避免觸發不必要的雲端建置。
5. **發布需明確指示**：使用者已撤回「Xcode 編譯成功直接發布」。本機編譯完成後停止，不自動推送或發布。只有使用者明確要求發布時，才執行正式發布流程。
6. **Release 文案須含白話說明（置於更新細節前）**：每次更新的 Release 文案說明（含 GitHub Release、`CHANGELOG.md` 與軟體源更新說明），**除了專業術語外，必須同時撰寫讓一般大眾用戶容易理解的白話說明**，並將**白話說明放在技術／更新細節前面**。建議結構：
   - **白話說明（給一般用戶）**：以簡單直白的語言說明本次更新改善了什麼體驗、解決了什麼問題、新增哪些功能，讓一般用戶不需理解技術名詞就能看懂。
   - **技術／更新細節（給進階用戶與開發者）**：保留完整的技術術語、修改模組、測試與驗證數據、檔案大小與 SHA-256 等細節。

### 標準紀錄模板
```markdown
### YYYY-MM-DD HH:mm (UTC+8) — <Agent 名稱>（<環境>）
- **Commit / 狀態**：`<基準 SHA>` → `<結束 SHA>`（或標註本地未提交改動）
- **完成內容**：...
- **主要異動檔案**：...
- **驗證結果**：...
- **待辦與注意事項**：...
```

### 交接紀錄（最新在前）

#### 2027-01-02 11:13 (UTC+8) — Antigravity（本機 Xcode 27.3 發布 v2.12.0）
- **Commit / 狀態**：僅本次依使用者明確指示發布 **v2.12.0**（build `84`），未恢復自動發布。`d50e870` → `08d223d`（三批 18 款 Red Giant 特效、測試、`VERSION`、`project.yml`、白話在前之 `CHANGELOG.md`）→ `af4efe4`（`.github/local-ipa.json`，已建立 `v2.12.0` 標籤）。
- **驗證結果**：本機靜態檢查（`94/96`、72 Metal kernels、0 HLSL）、SwiftPM **126/126**、本機 Xcode 27.3 Release iOS 未簽名編譯與 IPA 打包驗證通過（`23,449,788` bytes，SHA-256 `b7a44f47c81ebd5a64491a198d646afa1efa35e5614f194160222f028f579f52`，blob `859cb4b61f55834b007bad4490f4d0de7f6d8119`）。[Linux 靜態檢查](https://github.com/joey971018yt/MotionFX/actions/runs/53240351762)與[發布流程](https://github.com/joey971018yt/MotionFX/actions/runs/53240377700)皆成功；GitHub Release 回下載 IPA 與本機 `build/local84/MotionFX-unsigned.ipa` 逐位元組完全一致；BariStore `altsource`（`2333fa0`）已驗證版本、build、大小、SHA-256 與白話更新說明。
- **待辦與注意事項**：保留本機 `build/local84/MotionFX-unsigned.ipa`；待 iPad 實機驗證 18 款 Red Giant 特效效果與效能，以及既有 `v2.11.0` 待辦項目。

#### 2027-01-02 11:08 (UTC+8) — Antigravity（本機 Xcode 27.3）
- **Commit / 狀態**：基準 `d50e870`（承接本機未提交的第一批 VFX Suite 6 款與第二批 Magic Bullet 6 款）。三批共 **18 款 Red Giant 原生 Metal 特效均留存於本地工作區，未提交、未推送、未發布**；線上仍為 `v2.11.0` build 83。發布須另有明確指示。
- **完成內容**：完成 Red Giant 紅巨人全套**第三批 — Red Giant Universe 熱門風格組（6 款原生 Metal 特效）**，目錄由 **90 → 96**（GPU 特效 **88 → 94**、Metal kernels **66 → 72**），並將 `.universe`（「Universe」）插件對照家族擴至 **8 款**。
  1. `fx.uni_ecto`（靈氣霓虹發光 / `Universe Ecto`）：支援 `edges`/`alpha`/`luma` 三種發光來源、`fbm3D` 氣流擾動與雙層霓虹／靈氣染色光環。
  2. `fx.uni_holomatrix`（科幻全息投影 / `Universe Holomatrix II`）：水平掃描條干擾、訊號重影、單色化全息染色、捲動細掃描線＋寬光帶與閃爍。
  3. `fx.uni_retrograde`（復古 8mm 底片 / `Universe Retrograde`）：支援 `super8`/`8mm`/`16mm` 三種規格圓角片框、片門微抖動、邊緣柔焦、泛黃褪色、漏光與顆粒。
  4. `fx.uni_prism_displacement`（稜鏡折射位移 / `Universe Prism Displacement`）：`linear`/`radial`/`diamond` 三種玻璃切面折射位移與 R/G/B 稜鏡色散。
  5. `fx.uni_chromatic_aberration`（鏡頭色差畸變 / `Universe Chromatic Aberration`）：中心保護之徑向＋切向旋轉 R/B 色差畸變與邊緣柔化。
  6. `fx.uni_finisher`（質感微雕潤飾 / `Universe Finisher`）：9-tap 雙邊降噪、高頻細節微雕銳化、通透微對比、暗部提亮與自然鮮豔度。
- **主要異動檔案**：`Packages/EffectRegistry/Sources/EffectRegistry/EffectRegistry.swift`、`Packages/EffectRegistry/Sources/EffectRegistry/BuiltinEffectCatalog.swift`、`App/MotionFX/RenderEngineMetal/Shaders/RedGiantUniverse.metal`（新增）、`App/MotionFX/RenderEngineMetal/Core/EffectKernelProtocol.swift`、`.github/workflows/ios-build.yml`、`Packages/EffectRegistry/Tests/EffectRegistryTests/EffectRegistryTests.swift`、`Tests/MaskRasterTests/VideoExportTests.swift`、`docs/HANDOFF.md`（連同前兩批 `RedGiantVFX.metal`、`RedGiantMagicBullet.metal`）
- **驗證結果**：
  - 靜態檢查通過：`OK: 94/96 effects covered, 72 Metal kernels aligned, 0 HLSL hits.`
  - 本機 SwiftPM 建置與單元測試通過：**126/126**（`PresetArchiveTests` 6、`MediaImportTests` 5、`MaskRasterTests` 35、`EffectRegistryTests` 17、`EditorCoreTests` 55、`CurveMathTests` 8），含新增 `testRedGiantUniverseSuiteDiscoveryAndDefaults` 與真實 Metal GPU 像素測試 `testRedGiantUniverseSuiteMetalRendering`（無 NaN/Inf）。
  - 本機 `xcodegen generate` 與 `Xcode 27.3` Release iOS 未簽名編譯通過：`** BUILD SUCCEEDED **`（41 秒，0 Swift／Metal 警告，三份新 `.metal` 皆已編譯連結進 `default.metallib`）。
- **待辦與注意事項**：
  - 若後續使用者指示發布，須先更新 `VERSION`、`project.yml`、`CHANGELOG.md`（**白話說明置於技術細節前**）並走本機 IPA 打包＋`.github/local-ipa.json` 流程。
  - iPad 實機待驗證 18 款 Red Giant 特效的視覺表現與效能，以及既有 `v2.11.0` 待辦項目。

#### 2027-01-02 11:01 (UTC+8) — Antigravity（本機 Xcode 27.3）
- **Commit / 狀態**：基準 `d50e870`（承接本機未提交的第一批 Red Giant VFX Suite 6 款）。兩批共 **12 款 Red Giant 原生 Metal 特效均留存於本地工作區，未提交、未推送、未發布**；線上仍為 `v2.11.0` build 83。發布須另有明確指示。
- **完成內容**：完成 Red Giant 紅巨人全套**第二批 — Red Giant Magic Bullet 電影調色組（6 款原生 Metal 特效）**，目錄由 **84 → 90**（GPU 特效 **82 → 88**、Metal kernels **60 → 66**），並將 `.magic`（「Magic Bullet」）插件對照家族擴至 **8 款**。
  1. `fx.cinema_mojo`（電影青橙調色 / `Magic Bullet Mojo II`）：膚色偵測保護、非膚色陰影推向青藍、膚色暖調、電影反差、柔霧與漂白質感。
  2. `fx.film_emulation`（膠片底片模擬 / `Magic Bullet Film`）：5 款經典底片曲線（`kodak2383`、`fuji3510`、`portra`、`bleach`、`bw_tri_x`）、對比／褪色／色溫、有機顆粒與暗角。
  3. `fx.skin_retouch`（人像柔膚修飾 / `Magic Bullet Cosmo II`）：HSV 膚色遮罩隔離、13-tap 邊緣保留雙邊濾波、膚色均勻／紅潤微調與 `showMask` 檢視。
  4. `fx.film_renoiser`（電影噪點重塑 / `Magic Bullet Renoiser`）：暗部／中間調／高光分區有機顆粒、彩色噪點比例與 5-tap 質感微銳化。
  5. `fx.colorista_grade`（分區電影調色 / `Magic Bullet Colorista`）：暗／中／亮三區獨立染色、色溫色調、`pop` 局部反差、飽和度與軟性高光柔降。
  6. `fx.vintage_misfire`（老電影膠片做舊 / `Magic Bullet Misfire`）：離散片門抖動、放映機亮度閃爍、垂直刮痕、灰塵斑點、暖黃褪色與片門暗角。
- **主要異動檔案**：`Packages/EffectRegistry/Sources/EffectRegistry/EffectRegistry.swift`、`Packages/EffectRegistry/Sources/EffectRegistry/BuiltinEffectCatalog.swift`、`App/MotionFX/RenderEngineMetal/Shaders/RedGiantMagicBullet.metal`（新增）、`App/MotionFX/RenderEngineMetal/Core/EffectKernelProtocol.swift`、`.github/workflows/ios-build.yml`、`Packages/EffectRegistry/Tests/EffectRegistryTests/EffectRegistryTests.swift`、`Tests/MaskRasterTests/VideoExportTests.swift`、`docs/HANDOFF.md`（連同第一批 `RedGiantVFX.metal`）
- **驗證結果**：
  - 靜態檢查通過：`OK: 88/90 effects covered, 66 Metal kernels aligned, 0 HLSL hits.`
  - 本機 SwiftPM 建置與單元測試通過：**124/124**（`PresetArchiveTests` 6、`MediaImportTests` 5、`MaskRasterTests` 34、`EffectRegistryTests` 16、`EditorCoreTests` 55、`CurveMathTests` 8），含新增 `testRedGiantMagicBulletSuiteDiscoveryAndDefaults` 與真實 Metal GPU 像素測試 `testRedGiantMagicBulletSuiteMetalRendering`（無 NaN/Inf）。
  - 本機 `xcodegen generate` 與 `Xcode 27.3` Release iOS 未簽名編譯通過：`** BUILD SUCCEEDED **`（40 秒，0 Swift／Metal 警告，`RedGiantMagicBullet.air` 已連結進 `default.metallib`）。
- **待辦與注意事項**：
  - 若後續使用者指示發布，須先更新 `VERSION`、`project.yml`、`CHANGELOG.md`（**白話說明置於技術細節前**）並走本機 IPA 打包＋`.github/local-ipa.json` 流程。
  - iPad 實機待驗證 12 款 Red Giant 特效的視覺表現與效能，以及既有 `v2.11.0` 待辦項目。

#### 2027-01-02 10:55 (UTC+8) — Antigravity（本機 Xcode 27.3）
- **Commit / 狀態**：基準 `d50e870`（已同步遠端第 6 條白話 Release 文案規則）。本批修改**留存於本地工作區，未提交、未推送、未發布**；線上仍為 `v2.11.0` build 83。發布須另有明確指示。
- **完成內容**：完成 Red Giant 紅巨人全套**第一批 — Red Giant VFX Suite（6 款原生 Metal 特效）**，目錄由 **78 → 84**（GPU 特效 **76 → 82**、Metal kernels **53 → 60**），並於 `EffectFamily` 新增 `.vfx`（「Red Giant VFX」）插件對照分組與「紅巨人」跨家族搜尋詞（`.vfx` / `.magic` / `.universe`）。
  1. `fx.optical_glow`（光學反平方輝光）：`optical_glow_prefilter_kernel` + `deep_bloom` 金字塔 + `optical_glow_composite_kernel`（雙染色、反平方核心＋寬層光暈、`alphaGlow`、`vibrance`、HDR 安全 `screen`/`add`）。
  2. `fx.chromatic_displacement`（色散位移）：依 `luminance`/`radial`/`edges` 位移並進行多階連續光譜展開取樣。
  3. `fx.lens_flare`（真實鏡頭眩光）：光源核心、6/8/圓形光圈葉片星芒、變形水平拉絲、6 組色散光斑與彩虹光環。
  4. `fx.planar_reflection`（鏡面地板倒影）：反射面位置、間距、漸隱、模糊與動態波紋，自動相容透明圖層前景與不透明地板。
  5. `fx.drop_shadow_3d`（透視長投影）：角度、距離、柔邊、傾斜與縱向拉伸（支援 `shadowOnly`）。
  6. `fx.heat_distortion`（熱浪空氣扭曲）：`fbm3D` 升騰熱氣流扭曲、熱霧模糊與微閃爍。
- **主要異動檔案**：`Packages/EffectRegistry/Sources/EffectRegistry/EffectRegistry.swift`、`Packages/EffectRegistry/Sources/EffectRegistry/BuiltinEffectCatalog.swift`、`App/MotionFX/RenderEngineMetal/Shaders/RedGiantVFX.metal`（新增）、`App/MotionFX/RenderEngineMetal/Core/EffectKernelProtocol.swift`、`.github/workflows/ios-build.yml`、`Packages/EffectRegistry/Tests/EffectRegistryTests/EffectRegistryTests.swift`、`Tests/MaskRasterTests/VideoExportTests.swift`、`docs/HANDOFF.md`
- **驗證結果**：
  - 靜態檢查通過：`OK: 82/84 effects covered, 60 Metal kernels aligned, 0 HLSL hits.`
  - 本機 SwiftPM 建置與單元測試通過：**122/122**（`PresetArchiveTests` 6、`MediaImportTests` 5、`MaskRasterTests` 33、`EffectRegistryTests` 15、`EditorCoreTests` 55、`CurveMathTests` 8），含新增 `testRedGiantVFXSuiteDiscoveryAndDefaults` 與真實 Metal GPU 像素測試 `testRedGiantVFXSuiteMetalRendering`（無 NaN/Inf）。
  - 本機 `xcodegen generate` 與 `Xcode 27.3` Release iOS 未簽名編譯通過：`** BUILD SUCCEEDED **`（47 秒，0 Swift／Metal 警告，`RedGiantVFX.air` 已連結進 `default.metallib`）。
- **待辦與注意事項**：
  - **第二批規劃**：Red Giant Magic Bullet 電影調色組（建議 6 款，如 Mojo 青橙調色、Film 膠片模擬、Cosmo 人像柔膚、Renoiser 電影顆粒等）。
  - 若後續依指示發布，須先同步更新 `VERSION`、`project.yml` 與 `CHANGELOG.md`（**白話說明置於技術細節前**）。
  - iPad 實機待驗證 6 款 VFX Suite 效果的視覺手感、4K 效能及既有 `v2.11.0` 待辦項目。

#### 2027-01-01 15:52 (UTC+8) — Antigravity（遠端文件維護）
- **Commit / 狀態**：`15caa2f` → 本次純文件提交（`[skip ci]`）
- **完成內容**：依使用者指示於第 2 節「接力規則」新增第 6 條，規定未來每次發布更新的 Release 文案除專業術語外須附上白話說明，且白話說明置於技術／更新細節前面。未重建既有接力文件，也未改動任何程式碼。
- **主要異動檔案**：`docs/HANDOFF.md`
- **驗證結果**：純文件修改，已核對 Markdown 格式與既有內容未受影響。
- **待辦與注意事項**：後續發布新版本時請務必套用白話說明在前的 Release 文案格式；iPad 實機待辦項目沿用前筆紀錄。

#### 2027-01-01 14:07 (UTC+8) — Codex（本機 Xcode 27.3）
- 本次依明確指示發布 v2.11.0 build 83，29a6a27 → d98ac04（下方兩筆修改、測試、VERSION、project.yml、CHANGELOG.md）→ 8567a41（.github/local-ipa.json）。未恢復自動發布。
- 本機 120 項測試、Release 建置及靜態檢查通過。GitHub Latest 下載檔與本機逐位元組一致，BariStore 來源 144bfe7 已驗證版本、build、下載網址與檔案大小。待 iPad 實測跨片段貼上、縮放定位與磁吸手感。

#### 2027-01-01 14:04 (UTC+8) — Codex（本機 Xcode 27.3）
- 基準及 HEAD 29a6a27，承接前次特效面板與參數拷貝修改，均未提交、未發布。線上仍 v2.10.1。發布須另有明確指示。
- TimelineView.swift、TimelineSnapEngine.swift 將主時間軸拖曳關鍵幀與吸附至關鍵幀的半徑由 14 pt 改 6 pt，其他磁吸目標維持 14 pt。曲線編輯器不變。
- 主時間軸縮放每秒 28–1200 pt，預設仍為 96，滑桿採對數映射。縮放時錨定可見播放頭或視窗中心，放大後尺規顯示逐幀刻度，尺規及波形分塊繪製。
- EditorCoreTests.swift 補磁吸、縮放與錨點測試。SwiftPM 120/120、本機 iOS Release 無簽名建置與 git diff --check 通過。待 iPad 驗證長片捲動、縮放定位和手指拖曳感受。

#### 2027-01-01 14:01 (UTC+8) — Codex（本機 Xcode 27.3）
- 基準與 HEAD 29a6a27，未提交、未推送、未發布。線上仍 v2.10.1，僅在明確要求後發布。
- InspectorPanelView.swift 由上而下反向顯示特效，調整上移、下移和預設選取。保留原有渲染順序，逐字動畫與時間殘影固定於來源端。
- EditorStore.swift 與新增的 EditorCore/EffectParameterCopy.swift 支援同專案跨片段拷貝、貼為新特效或指定同款覆寫。複製參數、曲線及特效不透明度，依入點平移關鍵幀，保留目標遮罩與開關。切換文件時清除剪貼內容。
- 新增 EffectParameterCopyTests.swift。SwiftPM 118/118、本機 iOS Release 無簽名建置、git diff --check 通過。待 iPad 實機操作選單與檢查同款特效辨識。

#### 2027-01-01 13:37 (UTC+8) — Codex（本機 Xcode 27.3）
- 依本次明確指示發布 v2.10.1 build 82，e97d981 → 72160d5（時間軸工具列、影音顯示名稱、測試、VERSION、project.yml、CHANGELOG.md）→ aa1a33b（.github/local-ipa.json）。未恢復自動發布。
- 本機 114 項測試、Release 建置及靜態檢查通過，GitHub Latest IPA 與本機逐位元組一致，BariStore 來源 ee5fb2d 已驗證版本、build、下載網址與大小。仍待 iPad 實機檢視工具列。

#### 2027-01-01 12:39 (UTC+8) — Codex（本機 Xcode 27.3）
- 基準與 HEAD e97d981，未提交、未推送、未發布。線上仍為 v2.10.0。使用者只要改時間軸工具列與影音名稱，保持軌道呈現。
- TimelineView.swift 的工具改用無框圖示與分隔線，增加分割，變速與超分沿用檢查器，動態模糊使用全名。未更改片段、波形、關鍵幀佈局或手勢。
- ProjectModels.swift 新增 TimelineMediaNames，時間軸依專案素材順序分別編號影片與音訊，保留自訂名稱和分割後綴，不改寫專案與檔名。
- EditorCoreTests 新增命名測試。本機 SwiftPM 114/114、iOS Release 無簽名建置、git diff --check 通過。待 iPad 實機確認不同寬度的工具列觸控體驗。

#### 2027-01-01 12:26 (UTC+8) — Codex（本機 Xcode 27.3）
- 本次依明確指示發布 v2.10.0 build 81。cfffcc4 → 847675c（程式碼、VERSION、project.yml、CHANGELOG.md）→ a501289（.github/local-ipa.json）。未恢復自動發布。
- 本機 113 項測試、Release 建置及靜態檢查通過。GitHub Latest IPA 下載後與本機逐位元組一致，BariStore 來源 9a488ed 確認版本、build 和大小。待 M4 iPad 驗證實際播放表現。

#### 2027-01-01 12:21 (UTC+8) — Codex（本機 Xcode 27.3）
- HEAD cfffcc4，承接前兩筆未提交變更，未推送、未發布。線上仍 v2.9.0，等待 Joey 明確指示才發布。
- 大廳設定「影片與效能」新增系統自動（預設）、硬體優先、軟體優先。新增檔案 MediaIO/VideoAcceleration.swift 須一併提交。MediaDecodeActor、VideoExporter 將 H.264／HEVC 指定模式接到 VideoToolbox，略過空時間標記，無法建立指定管線時使用 AVFoundation。自動與未回報狀態不推斷實際引擎。
- SDR 以 NV12 雙平面送 Metal 轉線性色彩，每素材最多快取 8 幀 NV12，補幀按需轉 BGRA，HDR 保留原流程。預讀預設開啟，依時間映射預測下一幀，暫停／取消時停止。監視器預設關閉，顯示呈現 FPS、GPU 時間、記憶體、快取與編解碼狀態。
- 本機 SwiftPM 113/113、iOS Release 無簽名建置、靜態檢查（76/78、53 kernels）通過。Mac 測試含預讀開關、三種模式、兩種輸出編碼與跳轉。硬體優先觀察到硬體編解碼，軟體優先未回報引擎。待 M4 iPad 實測 60fps 多特效、色彩、長片與溫度。

#### 2027-01-01 12:11 (UTC+8) — Codex（本機 Xcode 27.3）
- 基準與 HEAD cfffcc4。承接未提交的收合與插件對照修改，未推送、未發布，線上仍 v2.9.0。等明確要求再發布。
- BuiltinEffectCatalog、EffectRegistry、EffectKernelProtocol、CreativeEffects.metal 新增萬花筒、鏡像反射、漩渦扭轉、浮雕、色階分離、霓虹描邊。共 78 項，支援插件對照、關鍵幀與混合。
- MetalCanvasView 傳入播放狀態，RenderActor 播放時跳過中性色輪，體積光線改 16 次取樣並校正亮度，暫停、取色、匯出保留 32 次。略過單層轉場不改變輸入的端點，僅運動相關效果求前幀參數。
- 本機 SwiftPM 111/111、iOS Release 無簽名建置與靜態檢查通過。MOTIONFX_BENCHMARK=1 swift test --filter testFourEffectPreviewPlaybackAndPause 可重測。交替測試預設湍流置換、三向色輪、微對比銳化、體積光線，停格精度與播放精度各 20 次。完整預覽單幀中位數 1080p 4.90 / 3.95 ms，2560×1440 9.05 / 7.16 ms。Mac 合成圖測試未含解碼、螢幕呈現，待實機檢查光束細節、播放及鎖屏恢復。

#### 2027-01-01 09:21 (UTC+8) — Codex（本機 Xcode 27.3）
- 基準與 HEAD 均為 cfffcc4。本機未提交、未推送、未發布，線上 v2.9.0 build 80。後續僅在使用者明確要求時發布。
- InspectorPanelView 與 EffectRegistry 將特效堆疊的展開狀態獨立管理，修正只剩一款特效時強制展開（錄影為膠卷滾動）。特效目錄加入「AE 插件對照」，依 BCC、Sapphire、AE 內建、RE:Vision、Magic Bullet、Universe、Deep Glow、Film Impact 分組，顯示相近效果名稱。維持原生 ID，無第三方插件執行或預設檔相容功能。
- 接續修正「藍寶石震動」組合別名索引。EffectRegistryTests 涵蓋單項及多項收合、插件分組與搜尋。SwiftPM 111/111 通過，本機 iOS Release 無簽名編譯與 git diff --check 通過。待 iPad 實機確認觸控操作、窄面板顯示。

#### 2027-01-01 01:11 (UTC+8) — Codex（本機 Xcode 27.3）
- 依本次明確指示發布 v2.9.0 build 80。從 7fd7eaa 至 0001ee3（原始碼）與 94cc3e4（發布清單）。僅本次發布，未恢復自動發布。
- 本機重跑 109 項測試、XcodeGen、iOS Release、ZIP 與 Metal 函式庫驗證。GitHub Latest 回下載與 build/local80/MotionFX-unsigned.ipa 逐位元一致，BariStore 公開來源版本、建置、大小、SHA-256 均相符。
- 待實機確認 M4 iPad 暫停與鎖屏恢復狀況，尚不能斷言 IOFence 阻塞已完全消失。

#### 2027-01-01 01:07 (UTC+8) — Codex（本機 Xcode 27.3）
- MotionFX gpuEvent（284），restart_reason 7、blocked by IOFence，1 個 IOSurface、5 筆等待。報告沒有 App 版本、個別 shader 或 Jetsam 證據，v2.8.0 依使用者描述。優先排查共用影像同步，不能從記錄確定是哪個資源或特效造成。
- MediaDecodeActor 一般及預烘焙解碼回傳的紋理現在強持有 CachedFrame，避免清快取時失去 CVMetalTexture、CVPixelBuffer。RenderActor 保留輸入到 GPU 完成，以 commandBuffer.present 在 commit 前排程顯示。MetalCanvasView 完成解碼後在主執行緒外取得 drawable，避免切換前景與視窗尺寸改變後繼續提交過期畫面。
- iOS Release 本機無簽名編譯成功，SwiftPM 109/109 通過，含 testVideoSurfaceSurvivesDecoderEviction（解碼真實 MP4 後清快取，再套用使用者的四款特效）。尚未在 M4 iPad 實測鎖屏、恢復及長時間停格。保持未發布，沒有提交或推送。

#### 2027-01-01 01:03 (UTC+8) — Codex（本機 Xcode 27.3）
- 使用者明確要求先不發布。本機修改未提交、未推送，保留兩批 Film Impact 風格效果。v2.8.0 在 iPad Pro M4 停在同一幀也會卡住，需關屏再開。素材可能為 1080p 或 2K、60 fps，預覽完整或 1/2。無實機診斷記錄，尚未確認直接成因。
- 比對 v2.8.0，暫停時原本仍有 MTKView 定時回呼，內容相同通常略過渲染。改為按需更新，合併進行中的更新，回前景重繪，暫停重試限兩次。RenderActor 等 GPU 完成才結束一幀，影片和圖片特效依預覽比例縮小並校正像素參數，匯出維持原尺寸。
- 暫存紋理按特效及圖層生命週期在同一 command buffer 內重用，閒置池硬上限 192 MiB，配置失敗清快取後重試、可拋錯。記憶體警告清除預覽快取，不取消解碼 reader。
- 本機未簽名 iOS Release 成功，SwiftPM 108/108 通過。testPausedFourEffectPreview 使用合成測試圖與預設湍流置換、三向色輪、高畫質微對比銳化、體積光線，60 fps 固定同一幀各重繪三次。暫存紋理完整 / 一半分別為 1920×1080 的 50,135,040 / 12,533,760 bytes 及 2560×1440 的 88,473,600 / 22,609,920 bytes，非整體記憶體或新舊版比較。另測 1080p 兩層與八層高斯模糊在半解析度均為 16,711,680 bytes。
- 下一步用原始專案在 M4 iPad 驗證暫停、調參、鎖屏恢復，必要時取得同時間 MotionFX、JetsamEvent 或系統卡頓紀錄。Mac 渲染測試未覆蓋 UIKit、實機解碼與系統異常。

#### 2027-01-01 00:50 (UTC+8) — Codex（本機 Xcode 27.3）
- 接續 7fd7eaa 之上的第一批未提交改動。兩批都還在本機，未推送、未發布。線上 v2.8.0，使用者要求後才發布。
- 第二批 Film Impact 風格原生實作。穿梭運鏡、彈性拉伸、對開分裂、膠卷滾動、立體方塊、立體翻面、立體滾動、螢光餘暉、光束爆發共 9 款新轉場，支援緩入、緩出、回彈與依進度變化取樣的動態模糊。合計 23 款轉場、72 項特效。
- 文字圖層「生成」含逐字動畫（Core Text 排版，正序、倒序、種子隨機）。「風格化」含流光掃過、影片專用時間殘影（最多 4 個歷史影格，預覽及匯出按時間解碼）。逐字動畫與殘影每層各限一個，固定在特效最前方。流光及逐字動畫預設片頭 0.5 秒進度關鍵幀。
- 兩批的 Film Impact 搜尋項目均提供 Surprise Me，保留來源、模式、進度及有關鍵幀的控制。種子用於隨機型效果。
- 本機 iOS Release 未簽名編譯成功，SwiftPM 106/106 通過，靜態檢查通過（70 個 GPU 效果、50 個 Metal kernel）。已檢視 build/impact-grid.png（本機測試圖，43% 進度）。尚未在實機驗證 4K 播放與多幀解碼負載。

#### 2027-01-01 00:39 (UTC+8) — Codex（本機 Xcode 27.3）
- 基準 7fd7eaa，本機未提交、未發布，線上仍為 v2.8.0。使用者已撤回自動發布指示。
- 新增 10 款 Film Impact 風格的原生 Metal 轉場，可搜尋 Film Impact。快速甩鏡、景深模糊、漏光、底片燃燒、故障、閃白、液態、像素、方向擦除、形狀擦除。轉場共 14 款，特效共 60 項。已同步更新 CI 數量檢查。
- BuiltinEffectCatalog 註冊參數，EffectKernelProtocol 傳遞參數至 ExtendedEffects.metal 的 creative_transition_kernel。沿用進出場、雙圖層、進度曲線。
- 本機 iOS Release 無簽名編譯成功，SwiftPM 103/103 通過。VideoExportTests 涵蓋端點、透明進出場、重複取樣及紋理圖案。已檢視本機 build/transition-grid.png（43%），尚未實機驗證 4K 效能。

#### 2026-12-31 19:37 (UTC+8) — Codex（本機 Xcode 27.3 發布 v2.8.0）
- 依本次明確指示發布，未恢復自動發布。`f550736` → `be4c3a8` → `d678d5c`，build 79。
- InspectorPanelView 與 EffectRegistry 支援「全部」分類計數、獨立展開與收合、搜尋自動展開、清除後恢復手動狀態。橫向分類直接開啟清單。
- SwiftPM 102/102，本機 Release 成功，iPad 模擬器獨立副本確認預設九類、同時展開、搜尋 blur 三類七項。公開 IPA 與本機一致，BariStore 已核對。尚未在實機驗證。

#### 2026-12-31 18:41 (UTC+8) — Codex（本機 Xcode 27.3 發布 v2.7.0）
- 依使用者明確要求發布，未恢復自動發布。基準 `8236c61` → `3512833` → `ca0f5f3`，build 78。更新 VERSION、project.yml、CHANGELOG.md 和 .github/local-ipa.json。
- 101 項測試通過，本機 Release 成功，公開 IPA 與本機完全一致，BariStore 版本、大小、SHA-256 相符。待 iPad 真機驗證複雜合成和 4K 效能。

#### 2026-12-31 18:29 (UTC+8) — Codex（本機 Xcode 27.3）
- 基準 `8236c61`，本機未提交、未發布，線上仍為 v2.6.0。等使用者明確指示發布。
- EffectRegistry、LayerModels、EditorStore 和 InspectorPanelView 加入轉場分類，包含變焦、旋轉、交叉溶解、亮度溶解。預設片頭進場 0.5 秒，支援片尾出場及來源 UUID 指定雙圖層，進度沿用特效關鍵幀和曲線，可重設至重疊時段。
- RenderActor、EffectKernelProtocol、ExtendedEffects.metal 共用預覽及匯出。雙圖層以透明背景分別合成至畫布空間，在 B 層位置正常混合，後續特效套用於合成結果。僅同時可見時生效，每層同一時間限一組 A/B，依時間軸由上而下優先。待實機測試複雜預合成、自訂混合模式及 4K 效能。
- SwiftPM 101/101，VideoExportTests 實際 Metal 測試含進出場、雙層端點、中間混合、透明、缺來源與非重疊。更新靜態檢查預期數量，49/50 GPU、47 Metal kernels 通過。本機 iOS Release 成功。獨立 iPad 模擬器測試版略過 MetalFX，確認標題和純色轉場並修正鏡像殘字，預設邊緣改延伸，截圖 build/transition-preview.png，已清除獨立測試版。

#### 2026-12-31 13:51 (UTC+8) — Codex（本機 Xcode 27.3 發布 v2.6.0）
- 本次依使用者明確要求發布，未恢復自動發布。基準 `20e47ee` → `642a270` → `c151463`，build 77。包含下方三筆修改，更新 VERSION、project.yml、CHANGELOG.md 和 .github/local-ipa.json。
- SwiftPM 100/100，本機 Release 成功，公開 IPA 與本機完全一致，BariStore 版本、大小、SHA-256 相符。待 iPad 真機實測長按與影片匯出。舊專案已變換文字可能因新預設錨點而移位。

#### 2026-12-31 13:49 (UTC+8) — Codex（本機 Xcode 27.3）
- 基準 `20e47ee`，保留文字錨點與變速頁修改，未提交、未推送、未發布。等使用者明確指示才發布。
- 專業模式 Speed Graph 現在以 SpeedScale.proPosition 的刻度做貝茲插值，經 proSpeed 還原實際倍率並積分。VelocityIntegrator、ClipTiming、LayerModels 與 EditorStore 已同步，舊檔已有速度點時沿用舊算法，編輯速度點或手把後才啟用新算法。Time Remap 不變。
- SwiftPM 100/100，含 ClipTimingTests 線性跨越正負倍率、緩動中點、舊檔、定格及換向。iOS Release 成功。獨立 iPad 模擬器測試副本比對相同 7× 至 0.3× 曲線（build/pro.png 與 build/pro79.png）。已移除獨立測試版。待真機驗證，專業模式維持固定輸出長度，超出素材範圍時仍停在邊界。

#### 2026-12-31 13:40 (UTC+8) — Codex（本機 Xcode 27.3）
- 基準 `20e47ee`，保留前次文字錨點修改。未提交、未推送、未發布。使用者已撤回自動發布。
- VelocityIntegrator、ClipTiming、LayerModels 與 EditorStore 支援簡易曲線的對數倍率插值，積分採用實際速度。舊檔保留原曲線，編輯簡易曲線才切換。專業模式只修改 SpeedScale 和 VelocityEditorView 縱軸，−2× 到 1× 等距，1× 以上用對數。
- GraphWorkspace 預覽時間軸支援點按與拖曳，變速頁以片段為單位循環及逐格定位。曲線頁與 EditorWorkspaceView 主工具列左右鍵使用 buttonRepeatBehavior。
- SwiftPM 99/99，含 ClipTimingTests 新舊檔、七組預設時長、倍率中點及負速軸往返測試。本機 iOS Release 成功。獨立 iPad 模擬器測試副本移除 MetalFX 連結、使用純色背景，確認兩種布局，截圖在 build/simple.png、build/pro.png。未實測長按與真實素材。
- 模擬器 iPad Pro 11-inch (M5) 首次安裝測試副本時 Info.plist 固定識別碼 com.motionfx.editor，移除該安裝被自動審核拒絕，為保留資料未清除。改正測試副本識別碼後已清除 com.motionfx.curvepreviewtest 並關閉模擬器。日後在該模擬器測試正式 App 時需確認安裝的是正確建置。

#### 2026-12-31 13:28 (UTC+8) — Codex（本機 Xcode 27.3）
- **發布規則已變更**。使用者撤回編譯完成直接發布。基準 `20e47ee`，本次僅本機修改、測試、編譯，未提交、未推送、未發布。線上仍為 v2.5.2。
- EditorStore、MetalCanvasView、InspectorPanelView、LayerModels、TransformMatrix 共用文字排版範圍。預設以藍框中心縮放與旋轉。手動錨點可保存，移動時補償位置，重置保留既有錨點動畫。舊專案已變換且使用預設錨點的字幕可能改變位置。
- VideoExportTests 新增文字中心、分軸縮放、旋轉、移動錨點、存檔測試。SwiftPM 97/97，本機 iOS Release 編譯成功。待 iPad 實測預覽及匯出。
- 僅分析簡易變速曲線。ClipTiming 的 simpleIntegrator 對實際倍率做三次平滑插值，VelocityEditorView 縱軸採 log10。未更動變速。

#### 2026-12-31 08:38 (UTC+8) — Codex（本機 Xcode 27.3 發布 v2.5.2）
- `1b6decc` → `b0cfcd5` → `d5167d1`，build 76。LayerTextureGenerator 共用 Core Text 排版量測字形及描邊。EditorStore 快取文字邊界，MetalCanvasView 和 TransformMatrix 將其套用於選取框、磁吸、置中與貼合。保留合成尺寸紋理及原旋轉樞紐。
- SwiftPM 96/96，VideoExportTests 比對實際字幕像素，涵蓋換行、對齊、描邊與空字串。iOS Release 成功，公開 IPA 與本機一致，BariStore 已核對。
- 待 iPad 原專案驗收拖曳、旋轉、自訂字體和縮放。

#### 2026-12-31 08:27 (UTC+8) — Codex（本機 Xcode 27.3 發布 v2.5.1）
- 由 `51e6a6e` 經 `82938fe` 發布 `f9760e4`。更新 VERSION、project.yml、CHANGELOG.md、.github/local-ipa.json 和接力規則。當時採用編譯成功直接發布，使用者已於後續撤回。
- 字幕描邊修正通過 95 項測試。build 75 本機打包成功，GitHub Latest 加版本查詢參數後與本機 IPA 完全一致，BariStore 來源版本、大小、SHA-256 相符。
- 待 iPad 原專案實測字幕預覽及匯出。

#### 2026-12-31 08:23 (UTC+8) — Codex（本機 Xcode 27.3）
- **狀態**：基準 `51e6a6e`，本機未提交、未發布，線上仍為 v2.5.0。
- **修正**：內建黑體、明體皆可重現「文字」交叉筆畫被黑色描邊切斷。LayerTextureGenerator.textBitmap 改為先描邊再填滿完整字形，半透明字幕合成後只套用一次透明度。
- **驗證**：VideoExportTests 新增 testSubtitleOutlineDoesNotCrossGlyphInteriors，修正前失敗、修正後通過。兩款字體均已比對渲染圖。SwiftPM 95/95 通過，本機 Xcode iOS Release 未簽名編譯成功。
- **待驗收**：在 iPad 原專案檢查描邊與半透明字幕的預覽及匯出。

#### 2026-12-31 01:55 (UTC+8) — Codex（本機 Xcode 27.3 發布 v2.5.0）
- **狀態**：`8e00e7f` → `9187c10` → `191dd4a`，已發布 build 74。
- **內容**：Workspace 與 EditorStore 直接建立預設「文字」圖層。TextLayerEditor.swift 改為屬性面板內的 TextLayerInspector，移除文字編輯彈窗。LayerModels 與 LayerTextureGenerator 支援水平對齊，舊專案預設置中。README 及 CHANGELOG 已更新。
- **驗證**：SwiftPM 94/94，含預設字幕、即時編輯、舊檔解碼、對齊紋理檢查。iOS Release 編譯成功。GitHub Latest 與 build/local74/MotionFX-unsigned.ipa 逐位元組相同，公開來源的版本、build 及 SHA-256 一致。
- **待驗收**：iPad 右側屬性、iPhone 橫向側欄與直向抽屜、中文輸入及實機匯出。

#### 2026-12-31 01:41 (UTC+8) — Codex（本機 Xcode 27.3 發布 v2.4.0）
- **狀態**：`7946a3a` → `32ff7ca`（文字字幕、字體、測試、版本與文件）→ `483150c`（發布清單及 v2.4.0 標籤）。下方 01:37 的改動均已發布。
- **驗證**：SwiftPM 91/91，iOS Release build 73。兩個 TTF 和兩份 OFL 均與原檔一致。GitHub Latest 檔案與 build/local73/MotionFX-unsigned.ipa 逐位元組相同，公開 BariStore 來源的版本、build 與 SHA-256 一致。
- **待驗收**：實機安裝與多行字幕、匯入 OTF、文字特效匯出。所有 Xcode 操作維持本機執行。

#### 2026-12-31 01:37 (UTC+8) — Codex（本地 macOS / Apple M3）
- **狀態**：基準 `7946a3a`。文字圖層與字幕已在本機完成，尚未提交或發布，線上仍為 v2.3.0。
- **操作**：＋ → 文字（字幕），選取後從屬性編輯文字與字體，從特效面板套用圖層效果。預設從播放頭開始 3 秒、下方白字黑邊。支援多行、位置、字級、顏色、TTF／OTF 專案字體。詳見 README.md。
- **實作**：`TextLayerEditor.swift`、Workspace、Inspector 與 EditorStore 共用新增及編輯流程。LayerModels 新增可選 textStyle，舊資料維持置中無描邊，UndoHistory 分割時保留樣式。ProjectStorage 驗證本機字體，LayerTextureGenerator 以 Core Text 讀取字型並共用排版，限制文字紋理快取。內建 Noto Sans TC、Noto Serif TC 及兩份 OFL 授權位於 `App/MotionFX/Resources/Fonts/`，提交時須包含新檔。
- **驗證**：本機 SwiftPM 91/91 通過，涵蓋舊資料、分割、字體匯入與重開、無效檔案、字幕位置、字體切換、反相特效保持背景。Xcode 27.3 iOS Release 未簽名建置成功。已逐一比對 App 內兩個 TTF 及兩份授權與原檔一致。
- **待驗收**：iPhone／iPad 實測輸入、外部 OTF、時間軸剪輯、套用特效與實際影片匯出。匯入字體僅供當前專案使用，未加入跨專案字體庫。若後續發布，須以二進位上傳兩個 TTF，勿以文字讀取。

#### 2026-12-30 22:26 (UTC+8) — Codex（本機 Xcode 27.3 發布 v2.3.0）
- **狀態**：`858294d` → `1bb968a` → `21004bf`，下列時間軸與特效調整改版已發布。README.md 新增 BariStore 設定、來源、安裝與更新教學。
- **流程變更**：依使用者要求取消舊 macOS 排隊工作，移除雲端 Xcode 建置。更新 .github/workflows 與 .github/local-ipa.json。初次對較舊提交建立標籤回傳 403，改於發布提交建立標籤，清單保留本機編譯的程式碼 SHA。
- **驗證**：GitHub Latest 下載檔與本機 build/local72/MotionFX-unsigned.ipa 逐位元組相同。公開來源版本、build 及 SHA-256 均一致。
- **待驗收**：iPad 從 BariStore 實際更新，驗證時間軸、非線性滑桿及前版兩項修復。

#### 2026-12-30 22:04 (UTC+8) — Codex（本地 macOS / Apple M3）
- **狀態**：以 `858294d` 為基準，整合下方時間軸改動，準備 v2.3.0。此筆取代 21:58 的拖曳加速方案。
- **完成內容**：`EffectDescriptor.swift` 的 `EffectSliderScale` 讓 0–1 線性，絕對值大於 1 使用以 10 為底的對數，負值鏡射。`StudioMicroSlider.swift` 和 `StudioScrubField.swift` 在特效面板共用刻度換算，保留精確輸入與原始參數範圍。
- **驗證**：SwiftPM 87/87，含等距刻度、正負對稱及內建參數範圍雙向換算。Xcode 27.3 iOS Release 未簽名編譯成功。
- **待驗收**：iPad 檢查大角度與小數拖曳、指示器位置及時間軸終點操作。

#### 2026-12-30 21:58 (UTC+8) — Codex（本地 macOS / Apple M3）
- **狀態**：基準 `858294d`，保留前一筆時間軸修改，均未提交、未發布。
- **完成內容**：`InspectorPanelView.swift` 僅在特效分頁啟用精細拖曳，涵蓋特效參數與特效蒙版。`StudioMicroSlider.swift`、`StudioScrubField.swift` 共用 `EffectDescriptor.swift` 中的相對位移計算。前 32 pt 每點變動為全距的千分之一，上限 0.25，拉遠逐步加速。參數範圍及舊專案值不變。
- **驗證**：`EffectRegistryTests.testRelativeEffectDrag` 覆蓋大角度、小數、長短距離及上下限。SwiftPM 86/86 通過，iOS Release 未簽名編譯成功。
- **待驗收**：iPad 實測湍流置換的數量、演化、偏移與特效蒙版，確認微調、長距離拖曳及復原手感。

#### 2026-12-30 21:54 (UTC+8) — Codex（本地 macOS / Apple M3）
- **狀態**：基準 `858294d`，本地未提交、未發布。
- **完成內容**：`TimelineView.swift` 移除工具列「補幀」，保留變速面板功能。新增「合成長度」秒數輸入、設為播放頭位置及橘色尺規終點拖曳。拖曳只預覽，放開時寫入一次，超出合成範圍的片段保留並暗化。
- **主要異動**：`TimelineSnapEngine.swift` 與 `EditorWorkspaceView.swift` 共用 1–600 秒範圍；終點支援按影格調整及時間軸磁吸。`EditorStore.swift` 在調整時長及復原／重做時暫停播放並限制播放頭位置。
- **驗證**：新增 `EditorCoreTests.testCompositionEndDrag`，SwiftPM 85/85 通過，Xcode 27.3 iOS Release 未簽名建置成功。
- **待驗收**：iPhone／iPad 實測拖曳終點與播放頭重疊時的操作、縮短後再延長、復原／重做及匯出時長。

#### 2026-12-30 21:37 (UTC+8) — Codex（發布 v2.2.1）
- **狀態**：`263715a` → `8595355`，已將下列兩筆修正、測試、VERSION、project.yml、CHANGELOG.md 與交接紀錄發布至 main，標籤 v2.2.1。此後只更新交接文件。
- **驗證**：本機 84/84，GitHub 建置 52760404127 與發布 52761299186 成功。從 Latest 下載並核對 IPA，ZIP 完整，版本 2.2.1、build 71、相簿新增權限說明、大小與 SHA-256 均符合預期，更新來源為 e5190e9。
- **待驗收**：iPad 實測下列兩項修正，並接續第 7 節清單。

#### 2026-12-30 21:25 (UTC+8) — Codex（本地 macOS / Apple M3）
- **狀態**：基準 `263715a`，保留前一筆縮放修正，兩項均未提交、未發布。
- **修正**：v2.2.0 build 68 閃退報告顯示 Photos 寫入佇列觸發 `EditorStore.saveVideoToPhotos` 的主執行緒斷言。`EditorStore.swift` 將手動與自動儲存共用的寫入閉包明確宣告為 `@Sendable`，只捕獲影片 URL，UI 狀態留在 MainActor。
- **驗證**：抽取修改前後方法，以 iOS SDK 編譯比對 Swift SIL，寫入閉包由 MainActor 改為 nonisolated。iOS Release 未簽名建置成功。SwiftPM 84/84 通過（不含 EditorStore）。
- **待驗收**：iPad 上以首次授權、已授權與拒絕權限測試手動及自動儲存，確認相簿影片能播放。

#### 2026-12-30 21:23 (UTC+8) — Codex（本地 macOS / Apple M3）
- **狀態**：基準 `263715a`，本地未提交，未發布。
- **修正**：`RenderActor.swift` 將素材資料傳入各層合成，與藍框共用 `TransformMatrix.swift` 的影片原始尺寸。預烘焙或即時補幀的紋理尺寸不再改變圖層比例。素材尺寸缺失時仍使用紋理尺寸。
- **驗證**：`VideoExportTests.swift` 新增 Metal 像素測試，4:3 素材搭配 16:9 代理影格，分離縮放後回到 100% 時，修正前左右邊界失敗，修正後通過。SwiftPM 84/84 通過，iOS Release 未簽名編譯成功。
- **待驗收**：M4 iPad Pro 使用既有補幀快取，在 1/2 預覽下分離 X/Y、縮放並重設，確認影像對齊藍框。

#### 2026-12-30 21:05 (UTC+8) — Antigravity（本地 macOS / Apple M3）
- **Commit / 狀態**：`e718d87` → `907b2be`（已從 `origin/main` 快進更新至 `v2.2.0`）；本份 `docs/HANDOFF.md` 更新已透過 GitHub 推送至 `main`（`[skip ci]`），本地工作區同步對齊。
- **完成內容**：
  - 透過 `git fetch origin --tags` 與 `git merge --ff-only origin/main` 同步遠端最新 20 個 commits（`e718d87` → `907b2be`，含 `v2.2.0` 標籤與 `altsource` 更新參考）。
  - 安裝 **`xcodegen 2.49.1`** 至 `~/.local/bin/xcodegen`（模板位於 `~/.local/share/xcodegen`），並於 `~/.zshrc` 與 `~/.zprofile` 加入 `export PATH="$HOME/.local/bin:$PATH"`。
  - 透過 `xcodebuild -downloadComponent MetalToolchain` 下載安裝 Xcode 27.3 選用元件 **`Metal Toolchain 27C47`**（838.9 MB）。
  - 更新 `docs/HANDOFF.md`：建立跨 Agent 接力規則與紀錄日誌、補齊 PR #13–#15 與 `v2.2.0` 摘要、切換日常編譯流程為本地 Xcode、記錄本次本地驗證結果。
- **主要異動檔案**：`docs/HANDOFF.md`（另有 `.gitignore` 忽略之本機建置產物 `MotionFX.xcodeproj/`、`DerivedData/`、`build/`）
- **驗證結果**：
  - 靜態特效與 MSL 檢查通過：`45/46 effects covered, 46 Metal kernels aligned, 0 HLSL hits`。
  - 本地 SwiftPM 建置與單元測試通過：**83/83**（`PresetArchiveTests` 6、`MediaImportTests` 4、`MaskRasterTests` 16、`EffectRegistryTests` 8、`EditorCoreTests` 41、`CurveMathTests` 8）。
  - 本地 Xcode 27.3 Release iOS 未簽名編譯通過：`** BUILD SUCCEEDED **`（52 秒），產出 `build/Release-iphoneos/MotionFX.app`（含 `MotionFX` 15 MB、`default.metallib` 358 KB、`Assets.car` 1.1 MB、`com.motionfx.editor` `2.2.0`）。
- **待辦與注意事項**：
  - 本機尚未設定 `git user.name` / `user.email`，如需由 Agent 提交推送請先向使用者確認身分設定。
  - 本機沙盒提醒：若在受限沙盒內執行 `xcodegen generate` 會無法讀取 `~/.local/share/xcodegen/SettingPresets`（出現 `No "base" settings found` 並導致 `.app` 檔名缺失），需確保可讀取 `~/.local/share/xcodegen`。
  - M4 iPad Pro 實機驗收項目仍待完成（詳見第 7 節）。

#### 2026-12-30 20:51 (UTC+8) — 前一任 Agent（遠端 / GitHub CI）
- **Commit / 狀態**：功能合併 [`d24a792`](https://github.com/joey971018yt/MotionFX/commit/d24a7929ff9ab587ffd56bcef9ff03a3bfc6e003)、Release 紀錄 [`907b2be`](https://github.com/joey971018yt/MotionFX/commit/907b2be)（已推送 `main` 與 `v2.2.0` 標籤）。
- **完成內容**：完成 **v2.2.0**（build `68`），新增 RIFE v4.25 Lite 與 v4.26 Core ML 模型、分離預覽與匯出補幀設定並支援裝置自動選擇、HDR（PQ / HLG）延伸動態範圍預覽與 HEVC Main 10（BT.2020 HLG）匯出、匯出後自動儲存至相簿。
- **主要異動檔案**：`App/MotionFX/InterpolationML/{HDRFrames,RIFEPipeline,FrameInterpolatorEngine,RIFEModelManager}.swift`、`App/MotionFX/MediaIO/{MediaDecodeActor,VideoExporter}.swift`、`App/MotionFX/RenderEngineMetal/`、`App/MotionFX/EditorUI/`、`Models/{RIFE425,RIFE426}.mlpackage`、`scripts/rife/convert.py`、`Tests/MaskRasterTests/`、`CHANGELOG.md`、`VERSION`、`project.yml`、`docs/`
- **驗證結果**：GitHub Actions `macos-26` / `arm64` / Xcode 26.6 建置與 **83/83** 測試全數通過（含 Main 10 HLG 匯出及解碼，[Run 52750966737](https://github.com/joey971018yt/MotionFX/actions/runs/52750966737)），[Release 發布](https://github.com/joey971018yt/MotionFX/actions/runs/52753559490)與 BariStore `altsource`（`d497362`）已同步完成。
- **待辦與注意事項**：M4 iPad Pro 的補幀速度與 HDR 顯示仍待實機驗證。

---

## 3. 已完成功能與修復總表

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

### PR #13 — `v2.0.0`（commit `5e8ede4`，build `51`）

- **Studio Cobalt 全介面大改版**：新增 `DesignTokens.swift`、`StudioMicroSlider.swift`、`StudioScrubField.swift`，重構大廳、工作區、預覽窗、時間軸、檢視器與曲線／變速面板。
- **Phase 1 — 特效蒙版與圖層蒙版系統**：新增 `MaskGeometry`、`MaskSelection`、`InspectorMaskSection`、`CanvasMaskEditorOverlay` 與 Metal `effect_mask_blend_kernel`，支援矩形／橢圓／自由路徑、反轉、羽化、擴張、不透明度、關鍵幀與透明棋盤格切換。
- **Phase 2 — 顏色遮罩特效與畫布吸管**：新增 `key.color_mask`（特效目錄擴充至 **46 款**、45 GPU 效果分支、46 Metal kernels）、`color_mask_kernel` 與 `CanvasEyedropper`。
- **匯出與測試**：修復音訊尾端長於視訊時的末幀維持與 AAC 完成信號；補齊 `MaskTests`、`MaskRasterTests`、`VideoExportTests`（**69/69** 測試通過）。

### PR #14 — `v2.0.1`（commit `6193e00`，build `54`）

- **全新 App Icon 與自動同步**：更新 `AppIcon-1024.png`（不透明 RGB 1024×1024 PNG），發布流程自動同步縮放 `altsource/icon.png`。
- **修復 RIFE 模型下載卡在 0%**：替換為固定 Commit 的 MIT 開源 Core ML FP16 RIFE 模型，補齊 SHA-256 校驗、下載進度與錯誤重試、`.mlpackage` 與 STORE-mode `.zip` 安裝及動態 Core ML 推論。
- **修復時間軸多選取消後工具列按鈕消失**：進入多選時備份選取狀態、取消時還原，並補齊 `TimelineNormalBar` 版面保護（**75/75** 測試通過）。

### PR #15 — `v2.1.0`（commit `b705fa8`，build `56`）

- 移除新建專案預設「主背景圖層」（空時間軸附引導提示）。
- 修正圖層堆疊為 AE 標準由上而下（`layers[0]` 為最上方／前景，`UndoHistory.addLayer` 插入 index `0`，`RenderActor.renderComposition` 以 `comp.layers.reversed()` 繪製）。
- 強化時間軸關鍵幀與播放頭雙向磁吸（納入蒙版關鍵幀、`14pt` 半徑、`34pt` `highPriorityGesture` 播放頭熱區、拖曳關鍵幀時播放頭靜止、對齊高亮外框）。
- 修正 RIFE Lite（`4.8 MB` `singletonstudio/RIFE-CoreML`）與進階版（`9.0 MB` `jc-builds/LiquidInbetween`）容量順序。
- 範本預設「套用」改為開啟 `PresetApplyTargetSheet` 選擇目標專案與圖層（或新增置頂調整圖層）。**77/77** 測試通過。

### `v2.2.0`（commit `d24a792`，build `68`）

- **四組 RIFE 插值模型與效能優化**：新增 Core ML 版 `RIFE v4.25 Lite` 與 `v4.26`（保留 `RIFE v4 Classic` 與 `LiquidInbetween`），升級時依已下載模型內容辨識舊版設定；可分別指定預覽與匯出模型或由裝置自動選擇；新模型預設開啟快速補幀（降低推論解析度並重用縮放結果，輸出尺寸不變）。
- **HDR 預覽與 HEVC Main 10 匯出**：支援 PQ 與 HLG 素材延伸動態範圍預覽；HDR 匯出統一轉為 BT.2020 HLG（HEVC Main 10，不保留 Dolby Vision 動態中繼資料）；AI 插值使用 8-bit HLG 代理影格。
- **相簿儲存與測試**：新增匯出後直接存入相簿（僅要求新增權限，保留系統分享）；GitHub Actions Xcode 26.6 建置與 **83/83** 測試通過（含 Main 10 HLG 匯出及解碼）。

---

## 4. 核心架構與不可破壞之約定

1. **色彩管線**：
   - SDR H.264／HEVC 可用 NV12 雙平面轉線性，SDR BGRA 路徑保持 `.bgra8Unorm_srgb`（`MediaDecodeActor.swift`、`VideoExporter.swift`），內部於線性 FP16 合成。
   - `Compositor.metal` 的 `output_transform_kernel` 必須維持 `access::sample` 雙線性 UV 縮放與 HDR-only `softCompressHDR`（**禁止對 SDR `[0, 1]` 跑 ACES tone map**）。
   - `RenderActor.clearTexture` 必須維持 `srgbToLinear` 預乘。
   - `VideoExporter` 輸出給 `AVAssetWriter` 的 `CVPixelBuffer` 必須維持 `.bgra8Unorm`（不可改 sRGB，否則會雙重 gamma）。
2. **座標、縮放樞紐與自動貼合**：
   - `.video` / `.image` 透過 `LayerTransformResolver.contentToWorldMatrix` 自動貼合置中；文字圖層預設以藍框中心縮放和旋轉，自訂錨點優先。其他圖層以**素材中心點**為固定縮放基準，並繞自訂 `anchorPoint`（相對素材中心點偏移，視窗範圍夾緊於 `[0, width] × [0, height]`）旋轉。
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

## 5. 開發環境、建置與發布流程

> **使用者指定所有 Xcode 工作一律使用本機 Mac**，包含測試、正式版建置與 IPA 打包。不得啟動雲端 Xcode。

### 本地建置環境（已實測驗證通過，2026-12-30）
- **工作區路徑**：`/Users/zhoujiayun/Desktop/MotionFX/MotionFX`
- **硬體／作業系統**：Apple Silicon `arm64`（Apple M3），`macOS 27.3.1`（Build `26C91`）
- **Xcode 與 SDK**：`/Applications/Xcode.app` — **Xcode 27.3**（Build `27C47`），已安裝 `iphoneos27.3`、`iphonesimulator27.3`、`macosx27.3` SDK 及選用元件 **`Metal Toolchain 27C47`**（`metal` 編譯器已就緒）
- **工具狀態**：`swift`、`xcodebuild`、`xcodegen 2.49.1` 皆已安裝就緒。`xcodegen` 位於 `~/.local/bin/xcodegen`（模板位於 `~/.local/share/xcodegen`），並已寫入 `~/.zshrc` 與 `~/.zprofile`；若非登入 shell 未載入 `PATH`，可直接呼叫 `"$HOME/.local/bin/xcodegen" generate`。
- **注意事項**：在受限沙盒環境內執行 `xcodegen generate` 時，若無法讀取 `~/.local/share/xcodegen/SettingPresets`，會出現 `No "base" settings found` 並產生錯誤的 `.xcodeproj`（導致 `.app` 檔名缺失），務必確保執行環境可讀取該目錄。

### 本地驗證與編譯標準指令
```bash
# 1. Swift 套件編譯與單元測試
swift build --build-tests
swift test --skip-build

# 2. 產生 Xcode 工程（首次或修改 project.yml 後執行）
xcodegen generate

# 3. 本地 Xcode 編譯（Release, iOS generic device, unsigned）
xcodebuild build \
  -project MotionFX.xcodeproj \
  -scheme MotionFX \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -derivedDataPath "$PWD/DerivedData" \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  BUILD_DIR="$PWD/build"
```

### 本機打包與正式發布

1. 依下方規則調整 VERSION、project.yml 與 CHANGELOG.md，先推送原始碼並記下完整 SHA。GitHub 的 ios-build.yml 僅執行 Linux 靜態檢查。
2. 本機執行上述測試和 XcodeGen，Release 建置指令加上 `CURRENT_PROJECT_VERSION=<新 build 編號>`。在空白暫存資料夾中將 .app 複製為 `Payload/MotionFX.app`，以 `zip -qr MotionFX-unsigned.ipa Payload` 打包。驗證 Info.plist、ZIP、Metal 函式庫及 SHA-256。
3. 透過 GitHub Git Blobs API 以 base64 上傳完整 IPA，核對回傳的 blob SHA 與 `git hash-object` 相同。隨即更新 `.github/local-ipa.json` 的 commit（程式碼 SHA）、version、build、blob、sha256 並推送 main。未被 Git 樹引用的 blob 日後可能清除，應保留本機 IPA 和 Release 附件。
4. 只有變更此清單才會觸發 release-ipa.yml。Linux 驗證清單與本機 IPA，在發布提交建立版本標籤、上傳附件並更新 altsource。核對 Latest 與本機檔案、apps.json 後更新本文件。純文件提交使用 `[skip ci]`。

- **版本命名規則（SemVer `MAJOR.MINOR.PATCH`）**：
  - 單一來源為根目錄 [`VERSION`](../VERSION)（與 `project.yml` 的 `MARKETING_VERSION` 同步），可透過 `./scripts/bump-version.sh` 調整：
    - **修復 Bug（第二個小數點後 Patch）**：`./scripts/bump-version.sh patch`（例：`1.0.45` → `1.0.46`）
    - **新增少數功能（第一個小數點後 Minor）**：`./scripts/bump-version.sh minor`（例：`1.0.45` → `1.1.0`）
    - **大規模整改／架構與 UI 重塑（第一位大版本號 Major）**：`./scripts/bump-version.sh major`（例：`1.x.y` → `2.0.0`）
  - `CFBundleVersion` 必須大於上一版的 buildVersion。版本號與 build 編號都需在本機建置前設定。

---

## 6. 下一個 Agent 快速起步指令

1. 確認當前分支、未提交改動與最新提交：
   ```bash
   git status -sb && git log -n 5 --oneline
   ```
2. 閱讀本文件第 2 節「Agent 接力交接紀錄」最新項目與第 4 節「核心架構與不可破壞之約定」（特別是第 8 條大型 SwiftUI 面板非泛型具體 struct 防火牆）。
3. 完成修改後，**一律於本地執行驗證**：先跑 SwiftPM 單元測試（`swift build --build-tests && swift test --skip-build`），再跑本地 Xcode 編譯（`xcodegen generate` 後 `xcodebuild build`，詳見第 5 節；`xcodegen` 與 `Metal Toolchain 27C47` 皆已安裝就緒）。
4. **結束／交接前**：務必在本文件第 2 節「交接紀錄」最上方新增一筆交接紀錄；若需發布新版本，再依變更規模執行 `./scripts/bump-version.sh patch|minor|major` 並同步更新 `CHANGELOG.md`（純文件推送 `main` 請加 `[skip ci]`）。

---

## 7. 任務狀態

**v2.12.0**（build `84`）已發布。

- **最新狀態（`v2.12.0`）**：
  - 一次新增 **18 款 Red Giant 原生 Metal 特效**（VFX Suite 6 ＋ Magic Bullet 6 ＋ Universe 6），目錄達 **96 款**（94 GPU / 72 Metal kernels），並新增 `Red Giant VFX` 對照家族與「紅巨人」跨家族搜尋。
  - 本機 Xcode 27.3 建置、SwiftPM **126/126** 測試、Linux 靜態檢查與發布流程全數通過，公開 IPA 與本機逐位元組一致，BariStore `altsource`（`2333fa0`）已同步。
- **前版功能（`v2.2.0`）**：
  - 新增 RIFE v4.25 Lite 與 v4.26 Core ML 模型，保留 RIFE v4 Classic 與 LiquidInbetween，可分別指定預覽與匯出模型或自動選擇，新模型預設開啟快速補幀。
  - 支援 HDR（PQ / HLG）延伸動態範圍預覽與 HEVC Main 10（BT.2020 HLG）匯出，支援匯出後自動儲存至相簿。
  - GitHub Actions `macos-26` / Apple Silicon `arm64` / Xcode 26.6 建置成功，**83/83** 測試全數通過（含 Main 10 HLG 匯出及解碼）。
  - 本機 Apple M3 / **Xcode 27.3**（含 `xcodegen 2.49.1` 與 `Metal Toolchain 27C47`）已完成首次本地驗證：靜態檢查通過、SwiftPM 測試 **83/83** 通過、Release iOS 未簽名編譯 **BUILD SUCCEEDED**。
  - BariStore / AltStore / SideStore 來源已同步至 `v2.2.0`（`altsource` 提交 `d497362`）。
- **當前待辦**：
  - **M4 iPad Pro 實機驗收**：
    - `v2.12.0`：從 BariStore 更新並實機測試 18 款 Red Giant 特效（VFX Suite 光學輝光／眩光／倒影／投影／熱浪／色散位移、Magic Bullet 青橙／底片／柔膚／顆粒／分區調色／老電影、Universe 靈氣／全息／復古 8mm／稜鏡／色差／質感微雕）之畫面品質與播放效能。
    - `v2.11.0`：跨片段貼上特效參數、特效面板順序、縮放定位與 `6pt` 磁吸手感。
    - `v2.10.x`：工具列簡化、影音顯示名稱與效能監視器。
    - `v2.9.0`：暫停與鎖屏恢復狀況（確認 `IOFence` 阻塞是否改善）。
    - `v2.5.0`：直接新增文字、面板即時編輯與左右對齊。
    - `v2.4.0`：字幕輸入、字體匯入、分割與特效匯出。
    - `v2.3.0`：BariStore 安裝與更新、合成長度及特效非線性滑桿。
    - `v2.2.1`：以既有預烘焙快取重設分離縮放，檢查藍框對齊。手動與自動儲存至相簿後確認可播放，另測拒絕授權。
    - `v2.2.0`：RIFE 四組模型補幀速度、快速補幀畫質／耗時、HDR 延伸動態範圍預覽與 Main 10 HLG 匯出顯示、匯出後直接儲存相簿。
    - `v2.1.0`：新建專案無「主背景圖層」、多圖層疊放上下順序與調整圖層效果、關鍵幀與時間線雙向磁吸高亮、範本套用選擇目標專案與圖層流程。
