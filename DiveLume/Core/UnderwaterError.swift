//
//  UnderwaterError.swift
//  DiveLume
//
//  Created by GuangBao Xu on 2025/2/20.
//

import Foundation

extension MetalContext {
    enum UnderwaterError: Error, LocalizedError {
        case shaderCompilationFailed
        case commandBufferCreationFailed
        case textureCreationFailed
        case textureCacheCreationFailed
        case imageConversionFailed
        case cameraUnavailable
        case filterInitializationFailed
        case histogramCalculationFailed
        
        var errorDescription: String? {
            switch self {
            case .shaderCompilationFailed: return "Shader编译失败"
            case .commandBufferCreationFailed: return "命令缓冲区创建失败"
            case .textureCreationFailed: return "纹理创建失败"
            case .textureCacheCreationFailed: return "纹理缓存创建失败"
            case .imageConversionFailed: return "图像转换失败"
            case .cameraUnavailable: return "相机不可用"
            case .filterInitializationFailed: return "滤波器初始化失败"
            case .histogramCalculationFailed: return "直方图计算失败"
            }
        }
    }
}

// 删除MetalContext.swift中的重复错误定义
