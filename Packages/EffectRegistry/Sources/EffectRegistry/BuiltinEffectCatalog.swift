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
                    defaultValue: .enumIndex("auto"),
                    enumOptions: ["auto", "rife-v4-classic-fp16", "liquid-inbetween-fp16", "rife-v4.25-lite-fp16", "rife-v4.26-fp16"],
                    isAnimatable: false
                )
            ]
        )
    ] + creativeEffects + redGiantVFXEffects + redGiantMagicBulletEffects + redGiantUniverseEffects + transitions

    private static let transitions: [EffectDescriptor] = {
        let common = [
            ParameterDescriptor(key: "mode", displayName: "模式", type: .enumChoice,
                                defaultValue: .enumIndex("進場"), enumOptions: ["進場", "出場", "雙圖層"], isAnimatable: false),
            ParameterDescriptor(key: "sourceLayer", displayName: "來源圖層", type: .enumChoice,
                                defaultValue: .enumIndex(""), enumOptions: [""], isAnimatable: false),
            scalar("progress", "轉場進度", 50, 0...100, "%")
        ]
        func motion(_ zoom: Double, _ spin: Double) -> [ParameterDescriptor] {
            common + [scalar("zoom", "變焦強度", zoom, -80...500, "%"),
                      scalar("rotation", "旋轉角度", spin, -720...720, "°"),
                      scalar("blur", "動態模糊", 50, 0...100, "%"),
                      scalar("centerX", "中心 X", 50, 0...100, "%"),
                      scalar("centerY", "中心 Y", 50, 0...100, "%"),
                      choice("edgeMode", "邊緣模式", ["clamp", "reflect", "transparent", "tile"])]
        }
        let direction = scalar("direction", "方向", 0, -360...360, "°")
        let softness = scalar("softness", "柔邊", 12, 0...100, "%")
        let intensity = scalar("intensity", "強度", 80, 0...100, "%")
        let variation = scalar("seed", "隨機種子", 7, 0...999)
        let centerXY = [scalar("centerX", "中心 X", 50, 0...100, "%"),
                        scalar("centerY", "中心 Y", 50, 0...100, "%")]
        func style(id: String, _ title: String, _ alias: String, _ controls: [ParameterDescriptor]) -> EffectDescriptor {
            EffectDescriptor(id: id, category: .transition, displayName: title,
                             searchAliases: [alias, "Film Impact", "轉場"], parameters: common + controls)
        }
        let timing = [scalar("easeIn", "緩入", 25, 0...100, "%"),
                      scalar("easeOut", "緩出", 25, 0...100, "%"),
                      scalar("overshoot", "回彈", 15, 0...100, "%"),
                      scalar("shutter", "動態模糊", 35, 0...100, "%")]
        let depth = scalar("depth", "透視深度", 55, 0...100, "%")
        let axis = choice("axis", "軸向", ["向左", "向右", "向上", "向下"])
        let progress = scalar("progress", "進度", 50, 0...100, "%")
        return [
            style(id: "transition.camera", "穿梭運鏡", "Motion Camera",
                  [direction, scalar("zoom", "推進", 95, 0...300, "%"), scalar("roll", "傾斜", 18, -180...180, "°")] + timing),
            style(id: "transition.stretch", "彈性拉伸", "Stretch", [direction, intensity] + timing),
            style(id: "transition.split", "對開分裂", "Split", [direction, scalar("pivot", "分割位置", 50, 5...95, "%")] + timing),
            style(id: "transition.film_roll", "膠卷滾動", "Film Roll",
                  [axis, scalar("turns", "捲動格數", 3, 1...8), scalar("gap", "格間距", 3, 0...15, "%")] + timing),
            style(id: "transition.cube", "立體方塊", "3D Cube", [axis, depth] + timing),
            style(id: "transition.flip", "立體翻面", "3D Flip", [axis, depth] + timing),
            style(id: "transition.roll", "立體滾動", "3D Roll", [axis, depth] + timing),
            style(id: "transition.phosphor", "螢光餘暉", "Phosphor", [direction, intensity, variation] + timing),
            style(id: "transition.ray", "光束爆發", "Ray", centerXY + [intensity, variation] + timing),
            EffectDescriptor(id: "fx.text_animator", category: .generate, displayName: "逐字動畫",
                searchAliases: ["Text Animator", "Film Impact", "字幕"], parameters: [
                    progress, choice("order", "順序", ["正序", "倒序", "隨機"]), variation,
                    scalar("delay", "逐字延遲", 65, 0...95, "%"), scalar("lift", "起始下移", 60, -200...200, "%"),
                    scalar("scale", "起始大小", 50, 0...300, "%"), scalar("rotation", "起始旋轉", -15, -360...360, "°"),
                    scalar("blur", "起始模糊", 0, 0...20, "%")] + Array(timing.prefix(3))),
            EffectDescriptor(id: "fx.light_sweep", category: .stylize, displayName: "流光掃過",
                searchAliases: ["Light Sweep", "Film Impact"], parameters: [progress, direction, intensity,
                    scalar("width", "光帶寬度", 15, 1...100, "%"), scalar("warmth", "暖度", 30, 0...100, "%")]),
            EffectDescriptor(id: "fx.echo", category: .stylize, displayName: "時間殘影",
                searchAliases: ["Echo", "Film Impact"], parameters: [
                    scalar("count", "殘影數量", 3, 1...4), scalar("interval", "影格間隔", 2, 1...30),
                    scalar("decay", "殘影保留率", 65, 0...100, "%")]),
            style(id: "transition.whip", "快速甩鏡", "Whip Pan",
                  [direction, scalar("blur", "拖影長度", 65, 0...100, "%")]),
            style(id: "transition.lens", "景深模糊轉場", "Lens Blur",
                  [scalar("radius", "散景半徑", 4, 0...12, "%"), scalar("highlights", "高光增益", 40, 0...100, "%")]),
            style(id: "transition.leak", "漏光轉場", "Light Leak",
                  [intensity, direction, scalar("warmth", "冷暖", 80, 0...100, "%"), variation]),
            style(id: "transition.burn", "底片燃燒", "Film Burn", [direction, intensity, softness, variation]),
            style(id: "transition.glitch", "故障轉場", "Glitch",
                  [intensity, scalar("bands", "切片數", 36, 4...120), scalar("split", "色差", 35, 0...100, "%"), variation]),
            style(id: "transition.flash", "閃白轉場", "Flash",
                  [scalar("intensity", "閃光強度", 100, 0...100, "%"), scalar("width", "閃光寬度", 45, 5...100, "%")]),
            style(id: "transition.liquid", "液態轉場", "Liquid",
                  [intensity, scalar("frequency", "波紋密度", 5, 1...20), variation]),
            style(id: "transition.pixel", "像素轉場", "Pixelate",
                  [scalar("block", "最大方塊", 6, 0.1...30, "%"), scalar("scatter", "隨機切換", 60, 0...100, "%"), variation]),
            style(id: "transition.wipe", "方向擦除", "Directional Wipe", [direction, softness]),
            style(id: "transition.iris", "形狀擦除", "Shape Wipe",
                  [choice("shape", "形狀", ["圓形", "菱形", "矩形"]), softness] + centerXY),
            EffectDescriptor(id: "transition.zoom", category: .transition, displayName: "變焦轉場",
                             searchAliases: ["Zoom Blur", "推拉"], parameters: motion(150, 0)),
            EffectDescriptor(id: "transition.spin", category: .transition, displayName: "旋轉轉場",
                             searchAliases: ["Spin"], parameters: motion(30, 120)),
            EffectDescriptor(id: "transition.dissolve", category: .transition, displayName: "交叉溶解",
                             searchAliases: ["Cross Dissolve", "淡入淡出"], parameters: common),
            EffectDescriptor(id: "transition.luma", category: .transition, displayName: "亮度溶解",
                             searchAliases: ["Luma Fade"], parameters: common + [scalar("softness", "柔邊", 20, 1...100, "%")])
        ]
    }()

    // MARK: - 進階變形、色彩、光學與訊號效果

    private static func scalar(_ key: String, _ label: String, _ value: Double,
                               _ range: ClosedRange<Double>, _ unit: String? = nil) -> ParameterDescriptor {
        ParameterDescriptor(key: key, displayName: label, type: unit == "°" ? .angle : .float,
                            defaultValue: .double(value), minValue: range.lowerBound,
                            maxValue: range.upperBound, unitLabel: unit)
    }

    private static func choice(_ key: String, _ label: String, _ options: [String]) -> ParameterDescriptor {
        ParameterDescriptor(key: key, displayName: label, type: .enumChoice,
                            defaultValue: .enumIndex(options[0]), enumOptions: options)
    }

    private static func color(_ key: String, _ label: String, _ value: RGBA) -> ParameterDescriptor {
        ParameterDescriptor(key: key, displayName: label, type: .color, defaultValue: .color(value))
    }

    private static let center = ParameterDescriptor(key: "center", displayName: "中心", type: .vec2,
                                                    defaultValue: .vec2(Vec2(x: 0.5, y: 0.5)))
    private static let edgeMode = choice("edgeMode", "邊緣模式", ["reflect", "clamp", "tile", "transparent"])
    private static let blend = scalar("blend", "效果混合", 100, 0...100, "%")
    private static let seed = scalar("seed", "隨機種子", 7, 0...9999)
    private static let creativeEffects: [EffectDescriptor] = [
        EffectDescriptor(id: "distort.kaleidoscope", category: .distort, displayName: "萬花筒",
            searchAliases: ["CC Kaleida", "Kaleidoscope", "鏡面拼花"],
            parameters: [center, scalar("segments", "扇區數", 6, 2...24), scalar("angle", "旋轉", 0, -720...720, "°"),
                         scalar("zoom", "圖案縮放", 100, 10...400, "%"), edgeMode, blend]),
        EffectDescriptor(id: "distort.mirror", category: .distort, displayName: "鏡像反射",
            searchAliases: ["Mirror", "對稱"], parameters: [center, scalar("angle", "反射角度", 0, -360...360, "°"), edgeMode, blend]),
        EffectDescriptor(id: "distort.vortex", category: .distort, displayName: "漩渦扭轉",
            searchAliases: ["S_WarpVortex", "Twirl", "旋渦"],
            parameters: [center, scalar("angle", "扭轉角度", 180, -1440...1440, "°"),
                         scalar("radius", "半徑", 65, 1...200, "%"), edgeMode, blend]),
        EffectDescriptor(id: "stylize.emboss", category: .stylize, displayName: "浮雕",
            searchAliases: ["S_Emboss", "Relief"], parameters: [scalar("angle", "光源方向", 135, -360...360, "°"),
                scalar("width", "浮雕寬度", 2, 0.5...30, "px"), scalar("strength", "深度", 2, 0...10), blend]),
        EffectDescriptor(id: "stylize.posterize", category: .stylize, displayName: "色階分離",
            searchAliases: ["BCC Posterize", "色調分離", "海報化"],
            parameters: [scalar("levels", "每通道色階", 5, 2...64), blend]),
        EffectDescriptor(id: "stylize.glow_edges", category: .stylize, displayName: "霓虹描邊",
            searchAliases: ["S_GlowEdges", "Neon", "發光邊緣"], parameters: [
                color("tint", "光色", RGBA(r: 0.18, g: 0.82, b: 1)),
                scalar("width", "描邊寬度", 2, 0.5...20, "px"), scalar("strength", "亮度", 2, 0...10),
                scalar("original", "保留原圖", 20, 0...100, "%"), blend]),
        EffectDescriptor(
            id: "distort.wave_warp", category: .distort, displayName: "波形變形",
            searchAliases: ["Wave Warp", "波浪", "水波"], milestone: "M5",
            parameters: [
                choice("waveType", "波形", ["sine", "square", "triangle", "noise"]),
                scalar("height", "波高", 18, -300...300, "px"),
                scalar("width", "波長", 240, 2...2000, "px"),
                scalar("direction", "傳播方向", 0, -360...360, "°"),
                scalar("speed", "速度", 1, -10...10, "Hz"),
                scalar("phase", "相位", 0, -3600...3600, "°"),
                scalar("pinning", "邊緣固定", 0, 0...100, "%"), edgeMode
            ]
        ),
        EffectDescriptor(
            id: "distort.spherize", category: .distort, displayName: "球面化",
            searchAliases: ["Spherize", "Bulge", "凸鏡", "凹鏡"], milestone: "M5",
            parameters: [center, scalar("radius", "半徑（短邊比例）", 45, 0...150, "%"),
                         scalar("amount", "凸凹強度", 60, -100...100, "%"), edgeMode]
        ),
        EffectDescriptor(
            id: "color.levels", category: .color, displayName: "色階",
            searchAliases: ["Levels", "黑白點", "Gamma"],
            parameters: [
                choice("channel", "通道", ["RGB", "R", "G", "B"]),
                scalar("inputBlack", "輸入黑點", 0, 0...1),
                scalar("inputWhite", "輸入白點", 1, 0...4),
                scalar("gamma", "中間調", 1, 0.1...5),
                scalar("outputBlack", "輸出黑點", 0, 0...1),
                scalar("outputWhite", "輸出白點", 1, 0...4), blend
            ]
        ),
        EffectDescriptor(
            id: "color.tint", category: .color, displayName: "雙色調",
            searchAliases: ["Tint", "Duotone", "黑白", "上色"],
            parameters: [color("shadows", "黑色映射", .black), color("highlights", "白色映射", .white), blend]
        ),
        EffectDescriptor(
            id: "color.tritone", category: .color, displayName: "三色調",
            searchAliases: ["Tritone", "漸層對應", "Gradient Map"], milestone: "M5",
            parameters: [
                color("shadows", "暗部", RGBA(r: 0.06, g: 0.03, b: 0.22)),
                color("midtones", "中間調", RGBA(r: 0.9, g: 0.24, b: 0.42)),
                color("highlights", "亮部", RGBA(r: 1, g: 0.94, b: 0.65)),
                scalar("pivot", "中間調位置", 0.3, 0.01...0.99), blend
            ]
        ),
        EffectDescriptor(
            id: "stylize.mosaic", category: .stylize, displayName: "馬賽克",
            searchAliases: ["Mosaic", "Pixelate", "像素化"], milestone: "M5",
            parameters: [
                scalar("horizontal", "水平格數", 64, 1...1024),
                scalar("vertical", "垂直格數", 64, 1...1024),
                ParameterDescriptor(key: "sharp", displayName: "銳利色塊", type: .bool, defaultValue: .bool(true)), blend
            ]
        ),
        EffectDescriptor(
            id: "stylize.find_edges", category: .stylize, displayName: "邊緣偵測",
            searchAliases: ["Find Edges", "Sobel", "輪廓", "線稿"], milestone: "M5",
            parameters: [
                scalar("width", "線寬", 1, 0.5...12, "px"), scalar("gain", "增益", 2, 0...10),
                ParameterDescriptor(key: "invert", displayName: "反相", type: .bool, defaultValue: .bool(false)), blend
            ]
        ),
        EffectDescriptor(
            id: "stylize.threshold", category: .stylize, displayName: "閾值",
            searchAliases: ["Threshold", "二值化", "高反差"], milestone: "M5",
            parameters: [scalar("level", "分界亮度", 0.18, 0...1), scalar("softness", "柔和度", 0, 0...1), blend]
        ),
        EffectDescriptor(
            id: "key.color_mask", category: .keying, displayName: "顏色遮罩",
            searchAliases: ["Color Mask", "Color Range", "顏色遮罩", "抽色", "留色", "色彩範圍", "去色"],
            milestone: "M5",
            parameters: [
                color("targetColor", "目標顏色", RGBA(r: 229.0/255, g: 57.0/255, b: 53.0/255, a: 1)),
                ParameterDescriptor(key: "colorSpace", displayName: "比對空間", type: .enumChoice,
                                    defaultValue: .enumIndex("hsv"), enumOptions: ["hsv", "rgb", "chroma"], isAnimatable: false),
                scalar("hueTolerance", "色相容差", 20, 0...180, "°"),
                scalar("satTolerance", "飽和度容差", 35, 0...100, "%"),
                scalar("lumaTolerance", "明度容差", 45, 0...100, "%"),
                scalar("softness", "邊緣柔化", 15, 0...100, "%"),
                scalar("choke", "遮罩收縮／擴張", 0, -1...1),
                scalar("despill", "溢色抑制", 0, 0...100, "%"),
                ParameterDescriptor(key: "invert", displayName: "遮罩反轉", type: .bool, defaultValue: .bool(false),
                                    isAnimatable: false),
                ParameterDescriptor(key: "outputMode", displayName: "輸出模式", type: .enumChoice,
                                    defaultValue: .enumIndex("alphaMask"),
                                    enumOptions: ["alphaMask", "colorIsolation", "mattePreview", "replaceTint"],
                                    isAnimatable: false),
                color("replaceColor", "替換顏色", RGBA(r: 59.0/255, g: 130.0/255, b: 246.0/255, a: 1)),
                scalar("blend", "混合強度", 100, 0...100, "%")
            ]
        ),
        EffectDescriptor(
            id: "key.luma", category: .keying, displayName: "亮度摳像",
            searchAliases: ["Luma Key", "Luminance Key", "亮度去背", "去黑底"], milestone: "M5",
            parameters: [choice("remove", "移除範圍", ["darker", "brighter"]),
                         scalar("threshold", "亮度閾值", 0.08, 0...1),
                         scalar("feather", "羽化", 0.04, 0...1), blend]
        ),
        EffectDescriptor(
            id: "fx.star_glint", category: .stylize, displayName: "星芒閃光",
            searchAliases: ["S_Glint", "Glint", "Sapphire", "藍寶石", "十字星光"], milestone: "M5",
            parameters: [
                scalar("threshold", "亮部閾值", 0.65, 0...2), scalar("brightness", "亮度", 1.5, 0...8),
                scalar("size", "星芒長度", 36, 0...160, "px"), choice("points", "星芒數", ["4", "6", "8"]),
                scalar("angle", "角度", 20, -360...360, "°"), scalar("dispersion", "彩虹色散", 30, 0...100, "%")
            ]
        ),
        EffectDescriptor(
            id: "fx.volumetric_rays", category: .stylize, displayName: "體積光線",
            searchAliases: ["S_Rays", "God Rays", "Light Rays", "Sapphire", "藍寶石", "丁達爾光"], milestone: "M5",
            parameters: [
                center, scalar("threshold", "亮部閾值", 0.4, 0...2), scalar("length", "光束長度", 55, 0...100, "%"),
                scalar("brightness", "亮度", 1.3, 0...8), scalar("falloff", "衰減", 2, 0...8),
                color("tint", "光色", RGBA(r: 1, g: 0.93, b: 0.76))
            ]
        ),
        EffectDescriptor(
            id: "fx.crt_scanlines", category: .stylize, displayName: "映像管掃描線",
            searchAliases: ["S_ScanLines", "Scanlines", "CRT", "Sapphire", "電視"], milestone: "M5",
            parameters: [
                scalar("spacing", "線距", 5, 2...60, "px"), scalar("thickness", "線寬比例", 35, 0...100, "%"),
                scalar("sharpness", "銳利度", 0.7, 0...1), scalar("speed", "漂移速度", 0, -10...10, "Hz"),
                scalar("opacity", "不透明度", 45, 0...100, "%")
            ]
        ),
        EffectDescriptor(
            id: "fx.digital_glitch", category: .distort, displayName: "數位塊狀故障",
            searchAliases: ["Universe Glitch", "RGB Glitch", "Glitch", "訊號錯位"], milestone: "M5",
            parameters: [
                scalar("intensity", "干擾強度", 50, 0...100, "%"), scalar("blockSize", "區塊高度", 28, 2...256, "px"),
                scalar("rgbOffset", "色頻偏移", 12, 0...100, "px"), scalar("frameRate", "故障更新率", 12, 0...60, "fps"),
                seed, edgeMode
            ]
        ),
        EffectDescriptor(
            id: "fx.vhs_tape", category: .stylize, displayName: "VHS 磁帶",
            searchAliases: ["Universe VHS", "錄影帶", "復古錄影帶", "類比雜訊"], milestone: "M5",
            parameters: [
                scalar("chromaShift", "色度偏移", 5, -50...50, "px"), scalar("tracking", "磁頭干擾", 35, 0...100, "%"),
                scalar("noise", "磁帶雜訊", 12, 0...100, "%"), scalar("blur", "亮度模糊", 2, 0...20, "px"),
                scalar("wobble", "水平抖動", 3, 0...40, "px"), seed, blend
            ]
        ),
        EffectDescriptor(
            id: "fx.film_halation", category: .stylize, displayName: "底片光暈",
            searchAliases: ["Halation", "Magic Bullet", "紅暈", "膠片"], milestone: "M5",
            parameters: [
                scalar("threshold", "亮部閾值", 0.5, 0...2), scalar("radius", "擴散半徑", 12, 0...80, "px"),
                scalar("strength", "強度", 0.8, 0...4), color("tint", "光暈顏色", RGBA(r: 1, g: 0.32, b: 0.12)), blend
            ]
        ),
        EffectDescriptor(
            id: "fx.pro_diffusion", category: .blur, displayName: "柔焦濾鏡",
            searchAliases: ["Diffusion", "Black Pro-Mist", "黑柔", "柔光", "BCC"], milestone: "M5",
            parameters: [scalar("strength", "強度", 45, 0...100, "%"), scalar("radius", "柔焦半徑", 8, 0...60, "px"),
                         scalar("shadowLift", "暗部提升", 0.025, 0...0.3), scalar("warmth", "暖色", 0.15, -1...1)]
        )
    ]

    // MARK: - Red Giant VFX Suite 原生等效組

    private static let redGiantVFXEffects: [EffectDescriptor] = [
        EffectDescriptor(
            id: "fx.optical_glow", category: .stylize, displayName: "光學反平方輝光",
            searchAliases: ["Optical Glow", "VFX Optical Glow", "Red Giant", "紅巨人", "光學輝光"],
            milestone: "M5",
            parameters: [
                scalar("amount", "輝光強度", 1.2, 0...5),
                scalar("size", "擴散大小", 1.0, 0.05...4.0),
                scalar("threshold", "高光閾值", 0.55, 0...3.0),
                scalar("softness", "閾值柔化", 0.25, 0.01...1.0),
                scalar("anamorphic", "寬高拉絲比", 1.0, 0.2...5.0),
                scalar("vibrance", "輝光鮮豔度", 50, 0...100, "%"),
                color("innerTint", "核心染色", .white),
                color("outerTint", "外緣染色", .white),
                ParameterDescriptor(key: "alphaGlow", displayName: "從透明度發光", type: .bool,
                                    defaultValue: .bool(false), isAnimatable: false),
                ParameterDescriptor(key: "blendMode", displayName: "混合模式", type: .enumChoice,
                                    defaultValue: .enumIndex("add"), enumOptions: ["add", "screen"],
                                    isAnimatable: false),
                scalar("originalMix", "原圖混合", 100, 0...100, "%")
            ]
        ),
        EffectDescriptor(
            id: "fx.chromatic_displacement", category: .distort, displayName: "色散位移",
            searchAliases: ["Chromatic Displacement", "VFX Chromatic Displacement", "Red Giant", "紅巨人", "光譜位移"],
            milestone: "M5",
            parameters: [
                scalar("displacement", "位移量", 28, -200...200, "px"),
                scalar("spread", "光譜展開", 65, 0...100, "%"),
                ParameterDescriptor(key: "mapSource", displayName: "位移依據", type: .enumChoice,
                                    defaultValue: .enumIndex("luminance"),
                                    enumOptions: ["luminance", "radial", "edges"], isAnimatable: false),
                scalar("softness", "位移柔化", 3, 0...24, "px"),
                scalar("angle", "偏移角度", 0, -360...360, "°"),
                center,
                ParameterDescriptor(key: "samples", displayName: "光譜階數", type: .float,
                                    defaultValue: .double(10), minValue: 4, maxValue: 20, isAnimatable: false),
                edgeMode, blend
            ]
        ),
        EffectDescriptor(
            id: "fx.lens_flare", category: .stylize, displayName: "真實鏡頭眩光",
            searchAliases: ["Real Lens Flares", "Knoll Light Factory", "Lens Flare", "Red Giant", "紅巨人", "鏡頭光暈", "光斑"],
            milestone: "M5",
            parameters: [
                ParameterDescriptor(key: "source", displayName: "光源位置", type: .vec2,
                                    defaultValue: .vec2(Vec2(x: 0.32, y: 0.28))),
                scalar("brightness", "亮度", 1.2, 0...5),
                scalar("scale", "眩光比例", 100, 10...300, "%"),
                scalar("streak", "水平拉絲", 65, 0...200, "%"),
                scalar("ghosts", "光圈光斑", 75, 0...200, "%"),
                scalar("halo", "彩虹光環", 45, 0...200, "%"),
                ParameterDescriptor(key: "blades", displayName: "光圈葉片", type: .enumChoice,
                                    defaultValue: .enumIndex("6"), enumOptions: ["6", "8", "circle"],
                                    isAnimatable: false),
                scalar("angle", "旋轉角度", 15, -360...360, "°"),
                color("tint", "主光色", RGBA(r: 1.0, g: 0.92, b: 0.80, a: 1.0)),
                color("streakTint", "拉絲色", RGBA(r: 0.35, g: 0.68, b: 1.0, a: 1.0)),
                blend
            ]
        ),
        EffectDescriptor(
            id: "fx.planar_reflection", category: .stylize, displayName: "鏡面地板倒影",
            searchAliases: ["VFX Reflection", "Reflection", "Red Giant", "紅巨人", "倒影", "水面反射"],
            milestone: "M5",
            parameters: [
                scalar("floorY", "反射面位置", 72, 0...100, "%"),
                scalar("gap", "垂直間距", 0, -100...100, "px"),
                scalar("opacity", "倒影不透明度", 60, 0...100, "%"),
                scalar("falloff", "漸隱長度", 45, 5...100, "%"),
                scalar("blur", "模糊度", 8, 0...40, "px"),
                scalar("ripple", "波紋強度", 0, 0...30, "px"),
                scalar("rippleFreq", "波紋密度", 12, 1...40),
                color("tint", "倒影染色", .white),
                blend
            ]
        ),
        EffectDescriptor(
            id: "fx.drop_shadow_3d", category: .stylize, displayName: "透視長投影",
            searchAliases: ["VFX Shadow", "Drop Shadow", "Red Giant", "紅巨人", "投影", "立體陰影"],
            milestone: "M5",
            parameters: [
                scalar("angle", "投影角度", 135, -360...360, "°"),
                scalar("distance", "投影距離", 24, 0...200, "px"),
                scalar("softness", "柔和度", 12, 0...60, "px"),
                scalar("skew", "傾斜角度", 0, -70...70, "°"),
                scalar("scaleY", "縱向拉伸", 100, 10...200, "%"),
                scalar("opacity", "不透明度", 65, 0...100, "%"),
                color("color", "陰影顏色", RGBA(r: 0, g: 0, b: 0, a: 1)),
                ParameterDescriptor(key: "shadowOnly", displayName: "僅顯示陰影", type: .bool,
                                    defaultValue: .bool(false), isAnimatable: false)
            ]
        ),
        EffectDescriptor(
            id: "fx.heat_distortion", category: .distort, displayName: "熱浪空氣扭曲",
            searchAliases: ["Heat Wave", "VFX Heat Wave", "Heatwave", "Red Giant", "紅巨人", "熱浪", "空氣扭曲"],
            milestone: "M5",
            parameters: [
                scalar("intensity", "扭曲強度", 16, 0...100, "px"),
                scalar("scale", "波紋尺度", 80, 10...300, "px"),
                scalar("speed", "上升速度", 2.0, -10...10),
                scalar("angle", "流動方向", 0, -360...360, "°"),
                scalar("heatBlur", "熱霧模糊", 2, 0...20, "px"),
                scalar("shimmer", "亮暗閃爍", 20, 0...100, "%"),
                seed, edgeMode, blend
            ]
        )
    ]

    // MARK: - Red Giant Magic Bullet 電影調色原生等效組

    private static let redGiantMagicBulletEffects: [EffectDescriptor] = [
        EffectDescriptor(
            id: "fx.cinema_mojo", category: .color, displayName: "電影青橙調色",
            searchAliases: ["Magic Bullet Mojo", "Mojo II", "Red Giant", "紅巨人", "青橙色調", "好萊塢調色"],
            milestone: "M5",
            parameters: [
                scalar("mojo", "青橙強度", 65, 0...100, "%"),
                scalar("skinProtect", "膚色保護", 75, 0...100, "%"),
                scalar("warmth", "膚色暖度", 15, -100...100, "%"),
                scalar("tint", "陰影青調", 25, -100...100, "%"),
                scalar("punch", "電影反差", 20, 0...100, "%"),
                scalar("fade", "暗部柔霧", 10, 0...100, "%"),
                scalar("bleach", "漂白質感", 0, 0...100, "%"),
                blend
            ]
        ),
        EffectDescriptor(
            id: "fx.film_emulation", category: .color, displayName: "膠片底片模擬",
            searchAliases: ["Magic Bullet Film", "Film Stock", "Kodak 2383", "Red Giant", "紅巨人", "底片模擬", "電影膠片"],
            milestone: "M5",
            parameters: [
                ParameterDescriptor(key: "stock", displayName: "底片類型", type: .enumChoice,
                                    defaultValue: .enumIndex("kodak2383"),
                                    enumOptions: ["kodak2383", "fuji3510", "portra", "bleach", "bw_tri_x"],
                                    isAnimatable: false),
                scalar("strength", "模擬強度", 80, 0...100, "%"),
                scalar("contrast", "對比度", 110, 0...200, "%"),
                scalar("fade", "褪色度", 12, 0...100, "%"),
                scalar("warmth", "色溫偏移", 0, -100...100, "%"),
                scalar("grain", "底片顆粒", 18, 0...100, "%"),
                scalar("grainSize", "顆粒大小", 1.2, 0.5...4.0),
                scalar("vignette", "暗角", 20, 0...100, "%"),
                seed, blend
            ]
        ),
        EffectDescriptor(
            id: "fx.skin_retouch", category: .blur, displayName: "人像柔膚修飾",
            searchAliases: ["Magic Bullet Cosmo", "Cosmo II", "Skin Retouch", "Red Giant", "紅巨人", "磨皮", "人像柔膚"],
            milestone: "M5",
            parameters: [
                scalar("smooth", "柔膚強度", 55, 0...100, "%"),
                scalar("radius", "平滑半徑", 6, 1...24, "px"),
                scalar("detailPreserve", "細節保留", 60, 0...100, "%"),
                scalar("skinHue", "膚色色相偏移", 0, -60...60, "°"),
                scalar("skinRange", "膚色範圍", 50, 10...100, "%"),
                scalar("evenness", "膚色均勻", 30, 0...100, "%"),
                scalar("warmth", "紅潤微調", 10, -100...100, "%"),
                ParameterDescriptor(key: "showMask", displayName: "檢視膚色遮罩", type: .bool,
                                    defaultValue: .bool(false), isAnimatable: false),
                blend
            ]
        ),
        EffectDescriptor(
            id: "fx.film_renoiser", category: .stylize, displayName: "電影噪點重塑",
            searchAliases: ["Magic Bullet Renoiser", "Renoiser", "Film Texture", "Red Giant", "紅巨人", "電影顆粒", "質感噪點"],
            milestone: "M5",
            parameters: [
                scalar("amount", "顆粒強度", 28, 0...100, "%"),
                scalar("size", "顆粒尺度", 1.3, 0.5...5.0),
                scalar("shadowGrain", "暗部顆粒", 120, 0...200, "%"),
                scalar("midtoneGrain", "中間調顆粒", 100, 0...200, "%"),
                scalar("highlightGrain", "高光顆粒", 45, 0...200, "%"),
                scalar("colorAmount", "彩色噪點", 35, 0...100, "%"),
                scalar("sharpen", "質感銳化", 25, 0...100, "%"),
                seed, blend
            ]
        ),
        EffectDescriptor(
            id: "fx.colorista_grade", category: .color, displayName: "分區電影調色",
            searchAliases: ["Magic Bullet Colorista", "Colorista", "Red Giant", "紅巨人", "分區調色", "電影色彩"],
            milestone: "M5",
            parameters: [
                color("shadowColor", "暗部色偏", .white),
                color("midtoneColor", "中間調色偏", .white),
                color("highlightColor", "高光色偏", .white),
                scalar("zoneStrength", "分區強度", 50, 0...100, "%"),
                scalar("temperature", "色溫", 0, -100...100, "%"),
                scalar("tint", "色調", 0, -100...100, "%"),
                scalar("pop", "局部反差", 15, -100...100, "%"),
                scalar("saturation", "飽和度", 100, 0...200, "%"),
                scalar("highlightRoll", "高光柔降", 20, 0...100, "%"),
                blend
            ]
        ),
        EffectDescriptor(
            id: "fx.vintage_misfire", category: .stylize, displayName: "老電影膠片做舊",
            searchAliases: ["Magic Bullet Misfire", "Misfire", "Old Film", "Red Giant", "紅巨人", "老電影", "膠片刮痕"],
            milestone: "M5",
            parameters: [
                scalar("scratches", "垂直刮痕", 45, 0...100, "%"),
                scalar("dust", "灰塵斑點", 35, 0...100, "%"),
                scalar("flicker", "亮度閃爍", 30, 0...100, "%"),
                scalar("gateWeave", "片門抖動", 2, 0...20, "px"),
                scalar("fading", "老片褪色", 40, 0...100, "%"),
                scalar("vignette", "片門暗角", 45, 0...100, "%"),
                ParameterDescriptor(key: "frameRate", displayName: "播放更新率", type: .float,
                                    defaultValue: .double(18), minValue: 4, maxValue: 30,
                                    unitLabel: "fps", isAnimatable: false),
                seed, blend
            ]
        )
    ]

    // MARK: - Red Giant Universe 熱門風格原生等效組

    private static let redGiantUniverseEffects: [EffectDescriptor] = [
        EffectDescriptor(
            id: "fx.uni_ecto", category: .stylize, displayName: "靈氣霓虹發光",
            searchAliases: ["Universe Ecto", "uni.Ecto", "Ecto", "Red Giant", "紅巨人", "靈氣光環", "鬼火發光"],
            milestone: "M5",
            parameters: [
                scalar("glow", "發光強度", 1.6, 0...5),
                scalar("radius", "靈氣半徑", 12, 1...40, "px"),
                scalar("turbulence", "氣流擾動", 55, 0...100, "%"),
                scalar("speed", "流動速度", 2.0, -10...10),
                color("innerColor", "內層霓虹色", RGBA(r: 0.35, g: 0.95, b: 1.0, a: 1.0)),
                color("outerColor", "外層靈氣色", RGBA(r: 0.42, g: 0.22, b: 1.0, a: 1.0)),
                ParameterDescriptor(key: "sourceMode", displayName: "發光來源", type: .enumChoice,
                                    defaultValue: .enumIndex("edges"),
                                    enumOptions: ["edges", "alpha", "luma"], isAnimatable: false),
                scalar("originalMix", "原圖混合", 100, 0...100, "%"),
                seed, blend
            ]
        ),
        EffectDescriptor(
            id: "fx.uni_holomatrix", category: .stylize, displayName: "科幻全息投影",
            searchAliases: ["Universe Holomatrix", "Holomatrix II", "uni.Holomatrix", "Hologram", "Red Giant", "紅巨人", "全息投影"],
            milestone: "M5",
            parameters: [
                color("tint", "全息色調", RGBA(r: 0.18, g: 0.85, b: 1.0, a: 1.0)),
                scalar("colorize", "單色化程度", 85, 0...100, "%"),
                scalar("scanlines", "掃描線強度", 55, 0...100, "%"),
                scalar("lineDensity", "掃描線密度", 140, 20...400),
                scalar("glitch", "訊號干擾", 30, 0...100, "%"),
                scalar("flicker", "亮度閃爍", 25, 0...100, "%"),
                scalar("ghosting", "訊號重影", 4, 0...30, "px"),
                scalar("speed", "滾動速度", 2.5, -10...10),
                seed, blend
            ]
        ),
        EffectDescriptor(
            id: "fx.uni_retrograde", category: .stylize, displayName: "復古 8mm 底片",
            searchAliases: ["Universe Retrograde", "uni.Retrograde", "Retrograde", "Super 8", "8mm", "Red Giant", "紅巨人", "復古膠片"],
            milestone: "M5",
            parameters: [
                ParameterDescriptor(key: "format", displayName: "底片規格", type: .enumChoice,
                                    defaultValue: .enumIndex("super8"),
                                    enumOptions: ["super8", "8mm", "16mm"], isAnimatable: false),
                scalar("colorAge", "年代泛黃", 55, 0...100, "%"),
                scalar("grain", "膠片顆粒", 35, 0...100, "%"),
                scalar("edgeBlur", "邊緣柔焦", 30, 0...100, "%"),
                scalar("frameBorder", "圓角片框", 40, 0...100, "%"),
                scalar("jitter", "片門抖動", 2, 0...15, "px"),
                scalar("lightLeak", "邊緣漏光", 25, 0...100, "%"),
                seed, blend
            ]
        ),
        EffectDescriptor(
            id: "fx.uni_prism_displacement", category: .distort, displayName: "稜鏡折射位移",
            searchAliases: ["Universe Prism Displacement", "uni.Prism Displacement", "Prism Displacement", "Red Giant", "紅巨人", "稜鏡位移", "玻璃折射"],
            milestone: "M5",
            parameters: [
                ParameterDescriptor(key: "style", displayName: "切面樣式", type: .enumChoice,
                                    defaultValue: .enumIndex("linear"),
                                    enumOptions: ["linear", "radial", "diamond"], isAnimatable: false),
                scalar("facets", "稜鏡數量", 8, 2...32),
                scalar("refraction", "折射位移", 26, -150...150, "px"),
                scalar("dispersion", "稜鏡色散", 55, 0...100, "%"),
                scalar("angle", "切面角度", 25, -360...360, "°"),
                scalar("softness", "切邊柔化", 15, 0...100, "%"),
                center, edgeMode, blend
            ]
        ),
        EffectDescriptor(
            id: "fx.uni_chromatic_aberration", category: .distort, displayName: "鏡頭色差畸變",
            searchAliases: ["Universe Chromatic Aberration", "uni.Chromatic Aberration", "Lens Aberration", "Red Giant", "紅巨人", "邊緣色差"],
            milestone: "M5",
            parameters: [
                scalar("amount", "色差強度", 35, -100...100, "%"),
                scalar("falloff", "中心保護範圍", 35, 0...100, "%"),
                scalar("twist", "切向旋轉色差", 0, -100...100, "%"),
                scalar("edgeBlur", "邊緣柔化", 2, 0...20, "px"),
                scalar("redShift", "R 偏移倍數", 1.0, -2...2),
                scalar("blueShift", "B 偏移倍數", -1.0, -2...2),
                center, edgeMode, blend
            ]
        ),
        EffectDescriptor(
            id: "fx.uni_finisher", category: .blur, displayName: "質感微雕潤飾",
            searchAliases: ["Universe Finisher", "uni.Finisher", "Finisher", "Red Giant", "紅巨人", "畫面降噪銳化", "畫質潤飾"],
            milestone: "M5",
            parameters: [
                scalar("denoise", "智慧降噪", 35, 0...100, "%"),
                scalar("detail", "微雕銳化", 40, 0...100, "%"),
                scalar("radius", "處理半徑", 3, 1...16, "px"),
                scalar("clarity", "通透微對比", 20, -100...100, "%"),
                scalar("vibrance", "自然鮮豔度", 15, -100...100, "%"),
                scalar("shadowRecover", "暗部提亮", 15, 0...100, "%"),
                blend
            ]
        )
    ]
}
