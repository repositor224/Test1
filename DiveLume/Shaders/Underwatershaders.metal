#include <metal_stdlib>
using namespace metal;

struct ShaderParameters {
    float zValue;
    float4 weights;  // x:red_factor, y:green_factor, z:blue_factor, w:gamma (auto)
    float3 channelParams;  // x:saturation_factor, y:brightness_factor, z:unused (auto)
    
    // 用户手动调节参数
    float3 userRGB;  // x:red, y:green, z:blue
    float3 userAdjustments;  // x:saturation, y:brightness, z:gamma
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

// 新增：自动色彩平衡函数
float3 autoColorBalance(float3 rgb) {
    float avgLuminance = max(dot(rgb, float3(0.299, 0.587, 0.114)), 0.001);  // 避免除零
    float blueDominance = min(rgb.b / avgLuminance, 2.0);  // 限制最大值
    float redWeakness = clamp(1.0 - (rgb.r / avgLuminance), 0.0, 1.0);  // 确保在 0-1 范围内
    
    return float3(
        rgb.r * (1.0 + redWeakness * 0.5),
        rgb.g,
        rgb.b * (1.0 - blueDominance * 0.3)
    );
}

kernel void refinedUnderwaterV2(
    texture2d<float, access::read> input [[texture(0)]],
    texture2d<float, access::write> output [[texture(1)]],
    constant ShaderParameters &params [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    float4 pixel = input.read(gid);
    float3 rgb = pixel.rgb;
    
    // 1. 应用自动调色算法的参数
    float3 lab = rgb2lab(rgb);
    float normalizedA = (lab.y + 128.0f) / 255.0f;
    normalizedA = normalizedA + params.weights.x * (0.5f - normalizedA);
    lab.y = (normalizedA * 255.0f) - 128.0f;
    rgb = lab2rgb(lab);
    
    // 2. 应用用户的RGB调整
    float3 adjustedRGB;
    float redMix = params.userRGB.x >= 0.0 ? params.userRGB.x : params.userRGB.x * (1.0 - rgb.r);
    float greenMix = params.userRGB.y >= 0.0 ? params.userRGB.y : params.userRGB.y * (1.0 - rgb.g);
    float blueMix = params.userRGB.z >= 0.0 ? params.userRGB.z : params.userRGB.z * (1.0 - rgb.b);

    adjustedRGB = rgb * (1.0 + float3(redMix, greenMix, blueMix));
    rgb = clamp(adjustedRGB, 0.0f, 1.0f);
    
    // 3. 应用用户的HSV调整
    float3 hsv = rgb2hsv(rgb);
    hsv.y = clamp(hsv.y * params.userAdjustments.x, 0.0f, 1.0f);
    hsv.z = clamp(hsv.z * params.userAdjustments.y, 0.0f, 1.0f);
    rgb = hsv2rgb(hsv);
    
    // 4. 应用用户的Gamma校正
    rgb = pow(max(rgb, float3(0.0001f)), float3(1.0f / max(params.userAdjustments.z, 0.0001f)));
    
    output.write(float4(rgb, pixel.a), gid);
}
