import Foundation
import CurveMath
import EditorCore

/// 內建特效目錄：涵蓋 AE 核心組與熱門插件風格等效組（自有命名 + 別名搜尋索引）。
public enum BuiltinEffectCatalog {
    public static let all: [EffectDescriptor] = [
        // MARK: - 扭曲變形 (Distort)
        EffectDescriptor(
            id: "distort.turbulent_displace",
            category: .distort,
            displayName: "湍流置換",
            searchAliases: ["Turbulent Displace", "置換", "波紋", "noise warp"],
            minTier: .tierC,
            milestone: "M3",
            parameters: [
                ParameterDescriptor(
                    key: "mode",
                    displayName: "變形類型",
                    type: .enumChoice,
                    defaultValue: .enumIndex("turbulent"),
                    enumOptions: ["turbulent", "bulge", "twist"],
                    isAnimatable: false
                ),
                ParameterDescriptor(key: "amount", displayName: "數量", type: .float, defaultValue: .double(50.0), minValue: -1000, maxValue: 1000, unitLabel: "px"),
                ParameterDescriptor(key: "size", displayName: "尺寸", type: .float, defaultValue: .double(100.0), minValue: 2, maxValue: 1000, unitLabel: "px"),
                ParameterDescriptor(key: "complexity", displayName: "複雜度", type: .float, defaultValue: .double(2.0), minValue: 1, maxValue: 8),
                ParameterDescriptor(key: "evolution", displayName: "演化", type: .angle, defaultValue: .double(0.0), minValue: -36000, maxValue: 36000, unitLabel: "°"),
                ParameterDescriptor(key: "cycleEvolution", displayName: "循環演化", type: .bool, defaultValue: .bool(false), isAnimatable: false),
                ParameterDescriptor(key: "offset", displayName: "偏移", type: .vec2, defaultValue: .vec2(.zero)),
                ParameterDescriptor(key: "aspectRatio", displayName: "縱橫拉扯比", type: .float, defaultValue: .double(1.0), minValue: 0.2, maxValue: 5.0),
                ParameterDescriptor(key: "randomSeed", displayName: "隨機種子", type: .float, defaultValue: .double(0.0), minValue: 0, maxValue: 9999, isAnimatable: false),
                ParameterDescriptor(
                    key: "edgeMode",
                    displayName: "邊緣模式",
                    type: .enumChoice,
                    defaultValue: .enumIndex("reflect"),
                    enumOptions: ["clamp", "reflect", "transparent"],
                    isAnimatable: false
                )
            ]
        ),
        EffectDescriptor(
            id: "distort.motion_tile",
            category: .distort,
            displayName: "動態拼貼",
            searchAliases: ["Motion Tile", "拼貼", "鏡像邊緣", "mirror edges"],
            minTier: .tierC,
            milestone: "M3",
            parameters: [
                ParameterDescriptor(key: "tileCenter", displayName: "拼貼中心", type: .vec2, defaultValue: .vec2(Vec2(x: 0.5, y: 0.5))),
                ParameterDescriptor(key: "tileWidth", displayName: "拼貼寬度", type: .float, defaultValue: .double(100.0), minValue: 10, maxValue: 400, unitLabel: "%"),
                ParameterDescriptor(key: "tileHeight", displayName: "拼貼高度", type: .float, defaultValue: .double(100.0), minValue: 10, maxValue: 400, unitLabel: "%"),
                ParameterDescriptor(key: "outputWidth", displayName: "輸出寬度", type: .float, defaultValue: .double(200.0), minValue: 10, maxValue: 600, unitLabel: "%"),
                ParameterDescriptor(key: "outputHeight", displayName: "輸出高度", type: .float, defaultValue: .double(200.0), minValue: 10, maxValue: 600, unitLabel: "%"),
                ParameterDescriptor(key: "phase", displayName: "相位", type: .angle, defaultValue: .double(0.0), minValue: -3600, maxValue: 3600, unitLabel: "°"),
                ParameterDescriptor(key: "mirrorEdges", displayName: "鏡像邊緣", type: .bool, defaultValue: .bool(true), isAnimatable: false)
            ]
        ),
        EffectDescriptor(
            id: "distort.optics_compensation",
            category: .distort,
            displayName: "光學補償",
            searchAliases: ["Optics Compensation", "魚眼", "拉鏡畸變", "FOV"],
            minTier: .tierC,
            milestone: "M3",
            parameters: [
                ParameterDescriptor(key: "fov", displayName: "視角 FOV", type: .float, defaultValue: .double(0.0), minValue: 0, maxValue: 180, unitLabel: "°"),
                ParameterDescriptor(key: "scale", displayName: "畫面縮放補償", type: .float, defaultValue: .double(100.0), minValue: 50, maxValue: 200, unitLabel: "%"),
                ParameterDescriptor(key: "reverseLens", displayName: "反轉鏡頭畸變", type: .bool, defaultValue: .bool(true), isAnimatable: false),
                ParameterDescriptor(key: "viewCenter", displayName: "視角中心", type: .vec2, defaultValue: .vec2(Vec2(x: 0.5, y: 0.5))),
                ParameterDescriptor(
                    key: "edgeMode",
                    displayName: "邊緣模式",
                    type: .enumChoice,
                    defaultValue: .enumIndex("reflect"),
                    enumOptions: ["reflect", "clamp", "tile", "transparent"],
                    isAnimatable: false
                )
            ]
        ),
        EffectDescriptor(
            id: "distort.transform",
            category: .distort,
            displayName: "幾何變換",
            searchAliases: ["Transform", "獨立變換", "shutter"],
            minTier: .tierC,
            milestone: "M3",
            parameters: [
                ParameterDescriptor(key: "anchor", displayName: "錨點偏移", type: .vec2, defaultValue: .vec2(.zero)),
                ParameterDescriptor(key: "position", displayName: "位置", type: .vec2, defaultValue: .vec2(.zero)),
                ParameterDescriptor(key: "scale", displayName: "縮放", type: .vec2, defaultValue: .vec2(Vec2(x: 100, y: 100)), unitLabel: "%"),
                ParameterDescriptor(key: "skew", displayName: "傾斜", type: .angle, defaultValue: .double(0.0), minValue: -70, maxValue: 70, unitLabel: "°"),
                ParameterDescriptor(key: "rotation", displayName: "旋轉", type: .angle, defaultValue: .double(0.0), minValue: -3600, maxValue: 3600, unitLabel: "°"),
                ParameterDescriptor(key: "opacity", displayName: "不透明度", type: .float, defaultValue: .double(100.0), minValue: 0, maxValue: 100, unitLabel: "%"),
                ParameterDescriptor(key: "shutterAngle", displayName: "快門角度", type: .float, defaultValue: .double(180.0), minValue: 0, maxValue: 720, unitLabel: "°"),
                ParameterDescriptor(
                    key: "edgeMode",
                    displayName: "邊緣模式",
                    type: .enumChoice,
                    defaultValue: .enumIndex("transparent"),
                    enumOptions: ["transparent", "reflect", "clamp", "tile"],
                    isAnimatable: false
                )
            ]
        ),
        EffectDescriptor(
            id: "fx.motion_curve_blur",
            category: .distort,
            displayName: "動態曲線模糊變形",
            searchAliases: ["S_BlurMoCurves", "BlurMoCurves", "推拉轉場", "Z-Dist", "sapphire", "藍寶石"],
            minTier: .tierC,
            milestone: "M3",
            parameters: [
                ParameterDescriptor(key: "center", displayName: "變形中心", type: .vec2, defaultValue: .vec2(Vec2(x: 0.5, y: 0.5))),
                ParameterDescriptor(key: "shift", displayName: "平移", type: .vec2, defaultValue: .vec2(.zero)),
                ParameterDescriptor(key: "rotate", displayName: "旋轉", type: .angle, defaultValue: .double(0.0), minValue: -3600, maxValue: 3600, unitLabel: "°"),
                ParameterDescriptor(key: "zDist", displayName: "Z 距離縮放", type: .float, defaultValue: .double(1.0), minValue: 0.05, maxValue: 10.0),
                ParameterDescriptor(key: "blurLength", displayName: "模糊長度", type: .float, defaultValue: .double(1.0), minValue: 0.0, maxValue: 5.0),
                ParameterDescriptor(key: "samples", displayName: "採樣數", type: .float, defaultValue: .double(12.0), minValue: 4, maxValue: 32, isAnimatable: false),
                ParameterDescriptor(
                    key: "wrapMode",
                    displayName: "邊緣包覆",
                    type: .enumChoice,
                    defaultValue: .enumIndex("reflect"),
                    enumOptions: ["reflect", "tile", "clamp", "black"],
                    isAnimatable: false
                )
            ]
        ),
        EffectDescriptor(
            id: "fx.multi_octave_shake",
            category: .distort,
            displayName: "進階多頻震動",
            searchAliases: ["S_Shake", "Shake", "X-Shake", "Impact Shake", "震動", "卡點震", "sapphire"],
            minTier: .tierC,
            milestone: "M3",
            parameters: [
                ParameterDescriptor(key: "amplitude", displayName: "振幅", type: .float, defaultValue: .double(0.5), minValue: 0.0, maxValue: 5.0),
                ParameterDescriptor(key: "frequency", displayName: "頻率", type: .float, defaultValue: .double(8.0), minValue: 0.1, maxValue: 40.0, unitLabel: "Hz"),
                ParameterDescriptor(key: "phase", displayName: "相位偏移", type: .float, defaultValue: .double(0.0), minValue: -100.0, maxValue: 100.0),
                ParameterDescriptor(key: "xAmp", displayName: "X 強度", type: .float, defaultValue: .double(1.0), minValue: 0.0, maxValue: 5.0),
                ParameterDescriptor(key: "yAmp", displayName: "Y 強度", type: .float, defaultValue: .double(1.0), minValue: 0.0, maxValue: 5.0),
                ParameterDescriptor(key: "tiltAmp", displayName: "旋轉強度", type: .float, defaultValue: .double(0.4), minValue: 0.0, maxValue: 5.0),
                ParameterDescriptor(key: "zAmp", displayName: "縮放強度", type: .float, defaultValue: .double(0.2), minValue: 0.0, maxValue: 5.0),
                ParameterDescriptor(key: "octaves", displayName: "八度噪點", type: .float, defaultValue: .double(2.0), minValue: 1, maxValue: 5, isAnimatable: false),
                ParameterDescriptor(key: "seed", displayName: "隨機種子", type: .float, defaultValue: .double(42.0), minValue: 0, maxValue: 9999, isAnimatable: false),
                ParameterDescriptor(key: "motionBlur", displayName: "動態模糊", type: .bool, defaultValue: .bool(true), isAnimatable: false),
                ParameterDescriptor(key: "shutterAngle", displayName: "快門角度", type: .float, defaultValue: .double(180.0), minValue: 0, maxValue: 360, unitLabel: "°"),
                ParameterDescriptor(
                    key: "wrapMode",
                    displayName: "邊緣包覆",
                    type: .enumChoice,
                    defaultValue: .enumIndex("reflect"),
                    enumOptions: ["reflect", "tile", "clamp", "black"],
                    isAnimatable: false
                )
            ]
        ),
        EffectDescriptor(
            id: "fx.chromatic_warp",
            category: .distort,
            displayName: "色散畸變",
            searchAliases: ["S_DistortChroma", "S_WarpChroma", "RGB Split", "色差", "chromatic aberration"],
            minTier: .tierC,
            milestone: "M3",
            parameters: [
                ParameterDescriptor(key: "amount", displayName: "偏移量", type: .float, defaultValue: .double(0.02), minValue: -0.5, maxValue: 0.5),
                ParameterDescriptor(key: "angle", displayName: "色散角度", type: .angle, defaultValue: .double(0.0), minValue: -360, maxValue: 360, unitLabel: "°"),
                ParameterDescriptor(key: "center", displayName: "色散中心", type: .vec2, defaultValue: .vec2(Vec2(x: 0.5, y: 0.5))),
                ParameterDescriptor(key: "redScale", displayName: "R 通道縮放", type: .float, defaultValue: .double(1.02), minValue: 0.5, maxValue: 2.0),
                ParameterDescriptor(key: "greenScale", displayName: "G 通道縮放", type: .float, defaultValue: .double(1.0), minValue: 0.5, maxValue: 2.0),
                ParameterDescriptor(key: "blueScale", displayName: "B 通道縮放", type: .float, defaultValue: .double(0.98), minValue: 0.5, maxValue: 2.0),
                ParameterDescriptor(key: "steps", displayName: "平滑階數", type: .float, defaultValue: .double(8.0), minValue: 1, maxValue: 16, isAnimatable: false),
                ParameterDescriptor(
                    key: "wrapMode",
                    displayName: "邊緣包覆",
                    type: .enumChoice,
                    defaultValue: .enumIndex("reflect"),
                    enumOptions: ["reflect", "clamp", "tile", "black"],
                    isAnimatable: false
                )
            ]
        ),

        // MARK: - 模糊與銳化 (Blur & Sharpen)
        EffectDescriptor(
            id: "blur.gaussian",
            category: .blur,
            displayName: "高斯模糊",
            searchAliases: ["Gaussian Blur", "模糊"],
            minTier: .tierC,
            milestone: "M3",
            parameters: [
                ParameterDescriptor(key: "radius", displayName: "模糊半徑", type: .float, defaultValue: .double(12.0), minValue: 0, maxValue: 200, unitLabel: "px"),
                ParameterDescriptor(
                    key: "blurDimensions",
                    displayName: "模糊方向",
                    type: .enumChoice,
                    defaultValue: .enumIndex("both"),
                    enumOptions: ["both", "horizontal", "vertical"],
                    isAnimatable: false
                ),
                ParameterDescriptor(key: "aspectRatio", displayName: "水平/垂直比", type: .float, defaultValue: .double(1.0), minValue: 0.1, maxValue: 4.0),
                ParameterDescriptor(key: "repeatEdge", displayName: "重複邊緣像素", type: .bool, defaultValue: .bool(true), isAnimatable: false)
            ]
        ),
        EffectDescriptor(
            id: "blur.directional",
            category: .blur,
            displayName: "方向模糊",
            searchAliases: ["Directional Blur", "運動模糊"],
            minTier: .tierC,
            milestone: "M3",
            parameters: [
                ParameterDescriptor(key: "direction", displayName: "方向", type: .angle, defaultValue: .double(0.0), minValue: -3600, maxValue: 3600, unitLabel: "°"),
                ParameterDescriptor(key: "length", displayName: "模糊長度", type: .float, defaultValue: .double(20.0), minValue: 0, maxValue: 500, unitLabel: "px"),
                ParameterDescriptor(key: "samples", displayName: "採樣品質", type: .float, defaultValue: .double(14.0), minValue: 4, maxValue: 32, isAnimatable: false),
                ParameterDescriptor(
                    key: "edgeMode",
                    displayName: "邊緣模式",
                    type: .enumChoice,
                    defaultValue: .enumIndex("clamp"),
                    enumOptions: ["clamp", "reflect", "transparent"],
                    isAnimatable: false
                )
            ]
        ),
        EffectDescriptor(
            id: "blur.zoom_radial",
            category: .blur,
            displayName: "放射縮放模糊",
            searchAliases: ["CC Radial Fast Blur", "Zoom Blur", "放射模糊"],
            minTier: .tierC,
            milestone: "M3",
            parameters: [
                ParameterDescriptor(key: "center", displayName: "中心點", type: .vec2, defaultValue: .vec2(Vec2(x: 0.5, y: 0.5))),
                ParameterDescriptor(key: "amount", displayName: "強度", type: .float, defaultValue: .double(25.0), minValue: 0, maxValue: 100),
                ParameterDescriptor(key: "samples", displayName: "採樣品質", type: .float, defaultValue: .double(14.0), minValue: 4, maxValue: 32, isAnimatable: false),
                ParameterDescriptor(key: "mode", displayName: "模式", type: .enumChoice, defaultValue: .enumIndex("zoom"), enumOptions: ["zoom", "spin"], isAnimatable: false),
                ParameterDescriptor(
                    key: "edgeMode",
                    displayName: "邊緣模式",
                    type: .enumChoice,
                    defaultValue: .enumIndex("clamp"),
                    enumOptions: ["clamp", "reflect", "transparent"],
                    isAnimatable: false
                )
            ]
        ),
        EffectDescriptor(
            id: "blur.unsharp_mask",
            category: .blur,
            displayName: "非銳化遮罩",
            searchAliases: ["Unsharp Mask", "銳化"],
            minTier: .tierC,
            milestone: "M3",
            parameters: [
                ParameterDescriptor(key: "amount", displayName: "強度", type: .float, defaultValue: .double(50.0), minValue: 0, maxValue: 500, unitLabel: "%"),
                ParameterDescriptor(key: "radius", displayName: "半徑", type: .float, defaultValue: .double(1.5), minValue: 0.1, maxValue: 50, unitLabel: "px"),
                ParameterDescriptor(key: "threshold", displayName: "閾值", type: .float, defaultValue: .double(0.0), minValue: 0, maxValue: 255)
            ]
        ),
        EffectDescriptor(
            id: "fx.micro_contrast_sharpen",
            category: .blur,
            displayName: "高畫質微對比銳化",
            searchAliases: ["BCC Unsharp Mask", "Clarity", "4K CC", "清晰度"],
            minTier: .tierC,
            milestone: "M3",
            parameters: [
                ParameterDescriptor(key: "amount", displayName: "微對比強度", type: .float, defaultValue: .double(0.65), minValue: 0.0, maxValue: 3.0),
                ParameterDescriptor(key: "radius", displayName: "半徑", type: .float, defaultValue: .double(2.0), minValue: 0.5, maxValue: 20.0, unitLabel: "px"),
                ParameterDescriptor(key: "edgeThreshold", displayName: "邊緣閾值", type: .float, defaultValue: .double(0.05), minValue: 0.0, maxValue: 1.0)
            ]
        ),
        EffectDescriptor(
            id: "fx.pixel_motion_blur",
            category: .blur,
            displayName: "光流像素動態模糊",
            searchAliases: ["RSMB", "Optical Flow Motion Blur", "ReelSmart", "像素動態模糊"],
            minTier: .tierB,
            milestone: "M4",
            parameters: [
                ParameterDescriptor(key: "blurAmount", displayName: "模糊強度", type: .float, defaultValue: .double(0.5), minValue: 0.0, maxValue: 4.0),
                ParameterDescriptor(key: "sensitivity", displayName: "靈敏度", type: .float, defaultValue: .double(70.0), minValue: 0.0, maxValue: 100.0),
                ParameterDescriptor(key: "vectorSmooth", displayName: "向量平滑", type: .float, defaultValue: .double(0.4), minValue: 0.0, maxValue: 1.0)
            ]
        ),

        // MARK: - 調色與風格化 (Color & Stylize)
        EffectDescriptor(
            id: "color.exposure",
            category: .color,
            displayName: "曝光度",
            searchAliases: ["Exposure", "閃白", "閃黑", "beat flash"],
            minTier: .tierC,
            milestone: "M3",
            parameters: [
                ParameterDescriptor(key: "exposure", displayName: "曝光 EV", type: .float, defaultValue: .double(0.0), minValue: -10, maxValue: 10, unitLabel: "EV"),
                ParameterDescriptor(key: "offset", displayName: "偏移", type: .float, defaultValue: .double(0.0), minValue: -1, maxValue: 1),
                ParameterDescriptor(key: "gamma", displayName: "Gamma", type: .float, defaultValue: .double(1.0), minValue: 0.1, maxValue: 5.0)
            ]
        ),
        EffectDescriptor(
            id: "color.basic",
            category: .color,
            displayName: "基礎調色",
            searchAliases: ["Brightness", "Contrast", "Saturation", "CC", "調色"],
            minTier: .tierC,
            milestone: "M3",
            parameters: [
                ParameterDescriptor(key: "brightness", displayName: "亮度", type: .float, defaultValue: .double(0.0), minValue: -1, maxValue: 1),
                ParameterDescriptor(key: "contrast", displayName: "對比度", type: .float, defaultValue: .double(1.0), minValue: 0, maxValue: 3),
                ParameterDescriptor(key: "highlights", displayName: "高光", type: .float, defaultValue: .double(0.0), minValue: -1, maxValue: 1),
                ParameterDescriptor(key: "shadows", displayName: "陰影", type: .float, defaultValue: .double(0.0), minValue: -1, maxValue: 1),
                ParameterDescriptor(key: "saturation", displayName: "飽和度", type: .float, defaultValue: .double(1.0), minValue: 0, maxValue: 3),
                ParameterDescriptor(key: "vibrance", displayName: "自然飽和度", type: .float, defaultValue: .double(0.0), minValue: -1, maxValue: 1),
                ParameterDescriptor(key: "temperature", displayName: "色溫", type: .float, defaultValue: .double(0.0), minValue: -1, maxValue: 1),
                ParameterDescriptor(key: "tint", displayName: "色調 (綠↔洋紅)", type: .float, defaultValue: .double(0.0), minValue: -1, maxValue: 1)
            ]
        ),
        EffectDescriptor(
            id: "color.hsl",
            category: .color,
            displayName: "色相與飽和度",
            searchAliases: ["Hue/Saturation", "HSL"],
            minTier: .tierC,
            milestone: "M3",
            parameters: [
                ParameterDescriptor(key: "hueShift", displayName: "色相偏移", type: .angle, defaultValue: .double(0.0), minValue: -180, maxValue: 180, unitLabel: "°"),
                ParameterDescriptor(key: "saturation", displayName: "飽和度", type: .float, defaultValue: .double(0.0), minValue: -100, maxValue: 100),
                ParameterDescriptor(key: "lightness", displayName: "明度", type: .float, defaultValue: .double(0.0), minValue: -100, maxValue: 100)
            ]
        ),
        EffectDescriptor(
            id: "color.lut",
            category: .color,
            displayName: "LUT 色彩查找表",
            searchAliases: ["LUT", ".cube", "film look"],
            minTier: .tierC,
            milestone: "M3",
            parameters: [
                ParameterDescriptor(key: "lutAssetID", displayName: "LUT 檔案", type: .resource, defaultValue: .resourceRef(""), isAnimatable: false),
                ParameterDescriptor(key: "intensity", displayName: "強度", type: .float, defaultValue: .double(100.0), minValue: 0, maxValue: 100, unitLabel: "%")
            ]
        ),
        EffectDescriptor(
            id: "fx.color_wheels",
            category: .color,
            displayName: "三向色輪",
            searchAliases: ["Magic Bullet Looks", "Lift Gamma Gain", "Color Wheels", "電影調色"],
            minTier: .tierC,
            milestone: "M3",
            parameters: [
                ParameterDescriptor(key: "lift", displayName: "暗部 Lift", type: .vec3, defaultValue: .vec3(.zero)),
                ParameterDescriptor(key: "gamma", displayName: "中間調 Gamma", type: .vec3, defaultValue: .vec3(.zero)),
                ParameterDescriptor(key: "gain", displayName: "亮部 Gain", type: .vec3, defaultValue: .vec3(.zero)),
                ParameterDescriptor(key: "saturation", displayName: "飽和度", type: .float, defaultValue: .double(1.0), minValue: 0, maxValue: 3)
            ]
        ),
        EffectDescriptor(
            id: "fx.deep_bloom",
            category: .stylize,
            displayName: "物理深度發光",
            searchAliases: ["Deep Glow", "Bloom", "深層發光", "輝光"],
            minTier: .tierC,
            milestone: "M3",
            parameters: [
                ParameterDescriptor(key: "radius", displayName: "半徑", type: .float, defaultValue: .double(1.0), minValue: 0.05, maxValue: 4.0),
                ParameterDescriptor(key: "exposure", displayName: "曝光強度", type: .float, defaultValue: .double(1.0), minValue: 0.0, maxValue: 5.0),
                ParameterDescriptor(key: "threshold", displayName: "高光閾值", type: .float, defaultValue: .double(0.75), minValue: 0.0, maxValue: 3.0),
                ParameterDescriptor(key: "thresholdSmooth", displayName: "閾值柔化", type: .float, defaultValue: .double(0.25), minValue: 0.01, maxValue: 1.0),
                ParameterDescriptor(key: "aspectRatio", displayName: "寬高拉絲比", type: .float, defaultValue: .double(1.0), minValue: 0.25, maxValue: 4.0),
                ParameterDescriptor(key: "chromaticSpread", displayName: "色散擴散", type: .float, defaultValue: .double(0.0), minValue: 0.0, maxValue: 1.0),
                ParameterDescriptor(key: "tint", displayName: "染色", type: .color, defaultValue: .color(.white)),
                ParameterDescriptor(key: "originalMix", displayName: "原圖混合", type: .float, defaultValue: .double(100.0), minValue: 0.0, maxValue: 100.0, unitLabel: "%")
            ]
        ),
        EffectDescriptor(
            id: "fx.prism_glow",
            category: .stylize,
            displayName: "稜鏡高階輝光",
            searchAliases: ["S_Glow", "S_UltraGlow", "sapphire glow", "藍寶石發光"],
            minTier: .tierC,
            milestone: "M3",
            parameters: [
                ParameterDescriptor(key: "brightness", displayName: "亮度", type: .float, defaultValue: .double(1.2), minValue: 0, maxValue: 5),
                ParameterDescriptor(key: "threshold", displayName: "閾值", type: .float, defaultValue: .double(0.6), minValue: 0, maxValue: 2),
                ParameterDescriptor(key: "thresholdSmooth", displayName: "閾值柔化", type: .float, defaultValue: .double(0.25), minValue: 0.01, maxValue: 1.0),
                ParameterDescriptor(key: "width", displayName: "擴散寬度", type: .float, defaultValue: .double(0.4), minValue: 0.05, maxValue: 2),
                ParameterDescriptor(key: "aspectRatio", displayName: "寬高拉絲比", type: .float, defaultValue: .double(1.0), minValue: 0.25, maxValue: 4.0),
                ParameterDescriptor(key: "rgbShift", displayName: "RGB 色散", type: .float, defaultValue: .double(0.01), minValue: 0, maxValue: 0.1),
                ParameterDescriptor(key: "tint", displayName: "輝光染色", type: .color, defaultValue: .color(.white)),
                ParameterDescriptor(key: "originalMix", displayName: "原圖混合", type: .float, defaultValue: .double(100.0), minValue: 0.0, maxValue: 100.0, unitLabel: "%")
            ]
        ),
        EffectDescriptor(
            id: "fx.exposure_flicker",
            category: .stylize,
            displayName: "曝光閃爍",
            searchAliases: ["S_Flicker", "Flicker", "頻閃", "閃燈"],
            minTier: .tierC,
            milestone: "M3",
            parameters: [
                ParameterDescriptor(
                    key: "waveMode",
                    displayName: "閃爍波形",
                    type: .enumChoice,
                    defaultValue: .enumIndex("noise"),
                    enumOptions: ["noise", "sine", "square"],
                    isAnimatable: false
                ),
                ParameterDescriptor(key: "amplitude", displayName: "振幅", type: .float, defaultValue: .double(0.35), minValue: 0, maxValue: 3),
                ParameterDescriptor(key: "frequency", displayName: "頻率", type: .float, defaultValue: .double(12.0), minValue: 0.5, maxValue: 60, unitLabel: "Hz"),
                ParameterDescriptor(key: "bias", displayName: "亮度偏移 EV", type: .float, defaultValue: .double(0.0), minValue: -2, maxValue: 2, unitLabel: "EV"),
                ParameterDescriptor(key: "phase", displayName: "相位", type: .angle, defaultValue: .double(0.0), minValue: -3600, maxValue: 3600, unitLabel: "°"),
                ParameterDescriptor(key: "seed", displayName: "隨機種子", type: .float, defaultValue: .double(7.0), minValue: 0, maxValue: 9999, isAnimatable: false)
            ]
        ),
        EffectDescriptor(
            id: "stylize.vignette",
            category: .stylize,
            displayName: "暗角",
            searchAliases: ["Vignette", "壓角"],
            minTier: .tierC,
            milestone: "M3",
            parameters: [
                ParameterDescriptor(key: "amount", displayName: "強度", type: .float, defaultValue: .double(0.35), minValue: -1, maxValue: 1),
                ParameterDescriptor(key: "midpoint", displayName: "中點", type: .float, defaultValue: .double(0.55), minValue: 0, maxValue: 1),
                ParameterDescriptor(key: "feather", displayName: "羽化", type: .float, defaultValue: .double(0.4), minValue: 0.01, maxValue: 1),
                ParameterDescriptor(key: "roundness", displayName: "圓度", type: .float, defaultValue: .double(0.5), minValue: 0, maxValue: 1),
                ParameterDescriptor(key: "center", displayName: "中心點", type: .vec2, defaultValue: .vec2(Vec2(x: 0.5, y: 0.5)))
            ]
        ),
        EffectDescriptor(
            id: "stylize.film_grain",
            category: .stylize,
            displayName: "顆粒雜訊",
            searchAliases: ["Noise", "Grain", "雜訊", "膠片顆粒"],
            minTier: .tierC,
            milestone: "M3",
            parameters: [
                ParameterDescriptor(key: "amount", displayName: "強度", type: .float, defaultValue: .double(0.08), minValue: 0, maxValue: 1),
                ParameterDescriptor(key: "size", displayName: "顆粒大小", type: .float, defaultValue: .double(1.0), minValue: 0.5, maxValue: 4),
                ParameterDescriptor(key: "monochrome", displayName: "單色顆粒", type: .bool, defaultValue: .bool(true), isAnimatable: false),
                ParameterDescriptor(key: "seed", displayName: "隨機種子", type: .float, defaultValue: .double(1.0), minValue: 0, maxValue: 9999, isAnimatable: false)
            ]
        ),
        EffectDescriptor(
            id: "stylize.invert",
            category: .stylize,
            displayName: "色彩反轉",
            searchAliases: ["Invert", "負片"],
            minTier: .tierC,
            milestone: "M3",
            parameters: [
                ParameterDescriptor(key: "blend", displayName: "混合比例", type: .float, defaultValue: .double(100.0), minValue: 0, maxValue: 100, unitLabel: "%")
            ]
        ),
        EffectDescriptor(
            id: "generate.fill",
            category: .generate,
            displayName: "純色填充",
            searchAliases: ["Fill", "上色"],
            minTier: .tierC,
            milestone: "M3",
            parameters: [
                ParameterDescriptor(key: "color", displayName: "顏色", type: .color, defaultValue: .color(.white)),
                ParameterDescriptor(key: "opacity", displayName: "不透明度", type: .float, defaultValue: .double(100.0), minValue: 0, maxValue: 100, unitLabel: "%"),
                ParameterDescriptor(
                    key: "blendMode",
                    displayName: "混合模式",
                    type: .enumChoice,
                    defaultValue: .enumIndex("normal"),
                    enumOptions: ["normal", "multiply", "screen", "add", "overlay"],
                    isAnimatable: false
                )
            ]
        ),
        EffectDescriptor(
            id: "key.chroma",
            category: .keying,
            displayName: "色度去背",
            searchAliases: ["Keylight", "Chroma Key", "綠幕", "藍幕"],
            minTier: .tierC,
            milestone: "M5",
            parameters: [
                ParameterDescriptor(key: "screenColor", displayName: "鍵色", type: .color, defaultValue: .color(RGBA(r: 0, g: 1, b: 0, a: 1))),
                ParameterDescriptor(key: "tolerance", displayName: "容差", type: .float, defaultValue: .double(0.3), minValue: 0, maxValue: 1),
                ParameterDescriptor(key: "softness", displayName: "邊緣柔化", type: .float, defaultValue: .double(0.1), minValue: 0, maxValue: 1),
                ParameterDescriptor(key: "despill", displayName: "去溢色", type: .float, defaultValue: .double(0.5), minValue: 0, maxValue: 1)
            ]
        ),

        // MARK: - 超分與 AI 補幀 (Upscale & Time)
        EffectDescriptor(
            id: "upscale.fsr1",
            category: .upscale,
            displayName: "AMD FSR 1.0 超分/銳化",
            searchAliases: ["FSR", "EASU", "RCAS", "AMD FSR 1.0", "超解析", "4K"],
            minTier: .tierC,
            milestone: "M4",
            parameters: [
                ParameterDescriptor(
                    key: "mode",
                    displayName: "模式",
                    type: .enumChoice,
                    defaultValue: .enumIndex("upscaleAndSharpen"),
                    enumOptions: ["upscaleAndSharpen", "rcasOnly"],
                    isAnimatable: false
                ),
                ParameterDescriptor(key: "scaleFactor", displayName: "放大倍率", type: .float, defaultValue: .double(1.5), minValue: 1.0, maxValue: 2.5, isAnimatable: false),
                ParameterDescriptor(key: "rcasSharpness", displayName: "RCAS 銳化", type: .float, defaultValue: .double(0.6), minValue: 0.0, maxValue: 1.0)
            ]
        ),
        EffectDescriptor(
            id: "upscale.metalfx",
            category: .upscale,
            displayName: "Apple MetalFX 超分",
            searchAliases: ["MetalFX", "Spatial", "Temporal", "超解析", "4K"],
            minTier: .tierC,
            milestone: "M4",
            parameters: [
                ParameterDescriptor(
                    key: "engine",
                    displayName: "引擎",
                    type: .enumChoice,
                    defaultValue: .enumIndex("spatial"),
                    enumOptions: ["spatial", "temporal"],
                    isAnimatable: false
                ),
                ParameterDescriptor(
                    key: "colorMode",
                    displayName: "色彩模式",
                    type: .enumChoice,
                    defaultValue: .enumIndex("perceptual"),
                    enumOptions: ["perceptual", "linear"],
                    isAnimatable: false
                ),
                ParameterDescriptor(key: "postSharpen", displayName: "後段輕量銳化", type: .float, defaultValue: .double(0.0), minValue: 0.0, maxValue: 0.5),
                ParameterDescriptor(key: "sceneResetThreshold", displayName: "切鏡重置閾值", type: .float, defaultValue: .double(0.35), minValue: 0.0, maxValue: 1.0, isAnimatable: false)
            ]
        ),
        EffectDescriptor(
            id: "time.optical_flow_retime",
            category: .time,
            displayName: "AI 光流曲線變速",
            searchAliases: ["Twixtor", "RIFE", "光流補幀", "Velocity", "慢動作"],
            minTier: .tierB,
            milestone: "M4",
            parameters: [
                ParameterDescriptor(key: "sceneCutThreshold", displayName: "切鏡偵測靈敏度", type: .float, defaultValue: .double(0.35), minValue: 0.05, maxValue: 0.95, isAnimatable: false),
                ParameterDescriptor(
                    key: "modelVariant",
                    displayName: "RIFE 模型版本",
                    type: .enumChoice,
                    defaultValue: .enumIndex("rife-v4.15-lite-fp16"),
                    enumOptions: ["rife-v4.15-lite-fp16", "rife-v4.6-fp16"],
                    isAnimatable: false
                )
            ]
        )
    ]
}
