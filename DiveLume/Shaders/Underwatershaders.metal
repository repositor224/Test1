#include <metal_stdlib>
using namespace metal;

struct ShaderParameters {
    float zValue;
    float4 weights;  // x:red_factor, y:green_factor, z:blue_factor, w:gamma (auto)
    float3 channelParams;  // x:saturation_factor, y:brightness_factor, z:unused (auto)
    
    // 用户手动调节参数
    float3 userRGB;  // x:red, y:green, z:blue
    float3 userAdjustments;  // x:saturation, y:brightness, z:gamma
    float4 colorGrading;     // colorTemp, tint, highlights, shadows
};

// RGB 转 LAB 的辅助函数
float3 rgb2lab(float3 rgb) {
    // 首先转换到 0-1 范围
    float3 xyz;
    
    // 线性化 RGB
    float3 rgbLinear;
    rgbLinear.r = (rgb.r > 0.04045f) ? pow((rgb.r + 0.055f) / 1.055f, 2.4f) : rgb.r / 12.92f;
    rgbLinear.g = (rgb.g > 0.04045f) ? pow((rgb.g + 0.055f) / 1.055f, 2.4f) : rgb.g / 12.92f;
    rgbLinear.b = (rgb.b > 0.04045f) ? pow((rgb.b + 0.055f) / 1.055f, 2.4f) : rgb.b / 12.92f;
    
    // RGB to XYZ (使用 D65 白点)
    const float3x3 rgb2xyz = float3x3(
        0.4124564f, 0.3575761f, 0.1804375f,
        0.2126729f, 0.7151522f, 0.0721750f,
        0.0193339f, 0.1191920f, 0.9503041f
    );
    xyz = rgb2xyz * rgbLinear;
    
    // XYZ to LAB
    // 使用 D65 白点参考值
    const float3 whitePoint = float3(0.95047f, 1.0f, 1.08883f);
    xyz = xyz / whitePoint;
    
    // 应用 LAB 转换函数
    float3 f;
    f.x = (xyz.x > 0.008856f) ? pow(xyz.x, 1.0f/3.0f) : (7.787f * xyz.x + 16.0f/116.0f);
    f.y = (xyz.y > 0.008856f) ? pow(xyz.y, 1.0f/3.0f) : (7.787f * xyz.y + 16.0f/116.0f);
    f.z = (xyz.z > 0.008856f) ? pow(xyz.z, 1.0f/3.0f) : (7.787f * xyz.z + 16.0f/116.0f);
    
    float3 lab;
    lab.x = (116.0f * f.y) - 16.0f;    // L [0,100]
    lab.y = 500.0f * (f.x - f.y);      // a [-128,127]
    lab.z = 200.0f * (f.y - f.z);      // b [-128,127]
    
    return lab;
}

// LAB 转 RGB 的辅助函数
float3 lab2rgb(float3 lab) {
    float fy = (lab.x + 16.0f) / 116.0f;
    float fx = lab.y / 500.0f + fy;
    float fz = fy - lab.z / 200.0f;
    
    const float3 whitePoint = float3(0.95047f, 1.0f, 1.08883f);
    
    float3 xyz;
    xyz.x = whitePoint.x * ((fx * fx * fx > 0.008856f) ? fx * fx * fx : (fx - 16.0f/116.0f) / 7.787f);
    xyz.y = whitePoint.y * ((fy * fy * fy > 0.008856f) ? fy * fy * fy : (fy - 16.0f/116.0f) / 7.787f);
    xyz.z = whitePoint.z * ((fz * fz * fz > 0.008856f) ? fz * fz * fz : (fz - 16.0f/116.0f) / 7.787f);
    
    // XYZ to RGB
    const float3x3 xyz2rgb = float3x3(
        3.2404542f, -1.5371385f, -0.4985314f,
        -0.9692660f, 1.8760108f, 0.0415560f,
        0.0556434f, -0.2040259f, 1.0572252f
    );
    
    float3 rgbLinear = xyz2rgb * xyz;
    
    // 转回非线性RGB
    float3 rgb;
    rgb.r = (rgbLinear.r > 0.0031308f) ? 1.055f * pow(rgbLinear.r, 1.0f/2.4f) - 0.055f : 12.92f * rgbLinear.r;
    rgb.g = (rgbLinear.g > 0.0031308f) ? 1.055f * pow(rgbLinear.g, 1.0f/2.4f) - 0.055f : 12.92f * rgbLinear.g;
    rgb.b = (rgbLinear.b > 0.0031308f) ? 1.055f * pow(rgbLinear.b, 1.0f/2.4f) - 0.055f : 12.92f * rgbLinear.b;
    
    return saturate(rgb);
}

// RGB 转 HSV
float3 rgb2hsv(float3 rgb) {
    float maxc = max(max(rgb.r, rgb.g), rgb.b);
    float minc = min(min(rgb.r, rgb.g), rgb.b);
    float diff = maxc - minc;
    
    float3 hsv = float3(0.0f, 0.0f, maxc);
    
    if (maxc > 0.0f && diff > 0.0f) {
        hsv.y = diff / maxc;
        if (maxc == rgb.r) {
            hsv.x = 60.0f * fmod(((rgb.g - rgb.b) / diff), 6.0f);
        } else if (maxc == rgb.g) {
            hsv.x = 60.0f * (((rgb.b - rgb.r) / diff) + 2.0f);
        } else {
            hsv.x = 60.0f * (((rgb.r - rgb.g) / diff) + 4.0f);
        }
        
        if (hsv.x < 0.0f) {
            hsv.x += 360.0f;
        }
    }
    
    return hsv;
}

// HSV 转 RGB
float3 hsv2rgb(float3 hsv) {
    float3 rgb = float3(0.0f);
    
    if (hsv.y == 0.0f) {
        rgb = float3(hsv.z);
    } else {
        float h = hsv.x / 60.0f;
        int i = int(floor(h));
        float f = h - float(i);
        float p = hsv.z * (1.0f - hsv.y);
        float q = hsv.z * (1.0f - hsv.y * f);
        float t = hsv.z * (1.0f - hsv.y * (1.0f - f));
        
        switch (i) {
            case 0: rgb = float3(hsv.z, t, p); break;
            case 1: rgb = float3(q, hsv.z, p); break;
            case 2: rgb = float3(p, hsv.z, t); break;
            case 3: rgb = float3(p, q, hsv.z); break;
            case 4: rgb = float3(t, p, hsv.z); break;
            default: rgb = float3(hsv.z, p, q); break;
        }
    }
    
    return rgb;
}

kernel void refinedUnderwaterV2(
    texture2d<float, access::read> input [[texture(0)]],
    texture2d<float, access::write> output [[texture(1)]],
    constant ShaderParameters &params [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    float4 pixel = input.read(gid);
    float3 rgb = pixel.rgb;
    
    // 1. 首先进行色彩空间转换和深度估计
    float3 lab = rgb2lab(rgb);
    float depth = (lab.x / 100.0);
    float depthFactor = mix(1.4, 0.7, depth);  // 增加深度对比度
    
    // 2. 改进的色温调整 - 减少蓝色倾向
    float colorTemp = (params.colorGrading.x * 1000.0 - 6500.0) / 4500.0;
    float3 tempAdjust = float3(
        1.0 + (colorTemp > 0.0 ? colorTemp * -0.2 : colorTemp * -0.3),  // 减少红色抑制
        1.0,                                                            // 保持绿色不变
        1.0 + (colorTemp > 0.0 ? colorTemp * 0.4 : colorTemp * 0.1)     // 降低蓝色增强
    );
    rgb *= tempAdjust;
    
    // 3. 水下色彩补偿 - 调整补偿强度
    float3 waterCompensation = float3(
        1.0 + depth * 0.5,      // 更强的红色补偿
        1.0 - depth * 0.1,      // 轻微抑制绿色
        1.0 + depth * 0.2       // 适度增强蓝色
    );
    rgb *= waterCompensation;
    
    // 4. 改进的RGB通道调整
    float3 adjustedRGB;
    float redMix = params.userRGB.x >= 0.0 ? params.userRGB.x : params.userRGB.x * (1.0 - rgb.r);
    float greenMix = params.userRGB.y >= 0.0 ? params.userRGB.y : params.userRGB.y * (1.0 - rgb.g);
    float blueMix = params.userRGB.z >= 0.0 ? params.userRGB.z : params.userRGB.z * (1.0 - rgb.b);
    
    adjustedRGB = rgb * (1.0 + float3(redMix, greenMix, blueMix));
    rgb = clamp(adjustedRGB, 0.0f, 1.0f);
    
    // 5. 局部对比度增强
    float luminance = dot(rgb, float3(0.299, 0.587, 0.114));
    float contrast = mix(1.1, 1.3, luminance);  // 降低对比度增强程度
    rgb = pow(rgb, float3(1.0 / contrast));
    
    // 6. 高光和阴影处理
    float highlightsMask = smoothstep(0.5, 1.0, luminance);
    float shadowsMask = smoothstep(0.4, 0.0, luminance);
    
    // 改进的高光处理
    float highlightsAdjust = params.colorGrading.z;
    float3 highlights = rgb * (1.0 + highlightsAdjust * (1.0 - luminance));
    
    // 改进的阴影处理
    float shadowsAdjust = params.colorGrading.w;
    float3 shadows = rgb * (1.0 + shadowsAdjust * luminance);
    
    rgb = mix(rgb, highlights, highlightsMask);
    rgb = mix(rgb, shadows, shadowsMask);
    
    // 7. 改进的HSV调整
    float3 hsv = rgb2hsv(rgb);
    float saturationBoost = mix(1.2, 1.4, depth);  // 深度越大饱和度提升越多
    hsv.y = clamp(hsv.y * params.userAdjustments.x * saturationBoost, 0.0f, 1.0f);
    hsv.z = clamp(hsv.z * params.userAdjustments.y, 0.0f, 1.0f);
    rgb = hsv2rgb(hsv);
    
    // 8. 紫色调整 - 降低紫色调强度
    float purpleTint = mix(0.05, 0.08, depth);  // 降低紫色调的强度
    rgb.r = mix(rgb.r, rgb.r * (1.0 + purpleTint), depth * 0.7);
    rgb.b = mix(rgb.b, rgb.b * (1.0 + purpleTint), depth * 0.7);
    
    // 9. 最终gamma校正 - 调整gamma范围
    float adaptiveGamma = params.userAdjustments.z * mix(0.85, 1.05, depth);
    rgb = pow(max(rgb, float3(0.0001f)), float3(1.0f / adaptiveGamma));
    
    // 10. 最终色彩平衡 - 减少深度对颜色的影响
    float colorBalance = mix(0.2, 0.4, depth);  // 降低深度影响
    float3 finalBalance = mix(float3(1.0), rgb, colorBalance);
    rgb *= finalBalance;
    
    output.write(float4(clamp(rgb, 0.0f, 1.0f), pixel.a), gid);
}
