import Metal
import SwiftUI
import Combine

final class UnderwaterProcessor: ObservableObject {
    private let context: MetalContext
    private let pipelineState: MTLComputePipelineState
    @Published var parameters = ProcessingParameters() {
        didSet {
            // 当参数变化时，如果有当前处理的纹理，则触发重新处理
            if let currentTexture = self.currentInputTexture {
                try? reprocessWithCurrentTexture(currentTexture)
            }
        }
    }
    @Published var isProcessing = false
    
    // 保存当前输入纹理的引用
    private var currentInputTexture: MTLTexture?
    private var currentOutputTexture: MTLTexture?  // 添加输出纹理引用
    
    struct ProcessingParameters {
        var zValue: Float = 15.0
        // 自动调色算法使用的参数
        var weights: SIMD4<Float> = [0.45, 0.15, 0.25, 1.0]  // 调整红绿蓝通道的权重和gamma
        var channelParams: SIMD3<Float> = [1.3, 1.2, 0.0]   // 提高饱和度和亮度的基准值
        
        // 用户手动调节的参数
        var userParams = UserAdjustments()
        
        struct UserAdjustments {
            // 将RGB调整范围扩大到 -1.0 到 1.0，允许抑制和增强
            var redFactor: Float = -1    // -1.0 表示完全抑制，1.0 表示最大增强
            var greenFactor: Float = -1   // 降低绿色
            var blueFactor: Float = -1     // 提升蓝色
            var saturation: Float = 1.0     // 默认值改回1.0
            var brightness: Float = 1.0     // 默认值改回1.0
            var gamma: Float = 0.85        // 降低gamma使暗部细节更清晰
            
            // 新增高级调色参数
            var colorTemp: Float = 6.5  // 默认值改为 6.5 (对应 6500K)
            var tint: Float = 0.0          // -1.0(绿) 到 1.0(品红)
            var highlights: Float = 0.0    // -1.0 到 1.0
            var shadows: Float = 0.0       // -1.0 到 1.0
        }
        
        static func calculateOptimizedParameters(for texture: MTLTexture) -> ProcessingParameters {
            let params = ProcessingParameters()
            // 这里可以添加动态参数计算逻辑
            return params
        }
    }
    
    init(context: MetalContext) throws {
        self.context = context
        
        guard let library = context.device.makeDefaultLibrary(),
              let function = library.makeFunction(name: "refinedUnderwaterV2") else {
            throw MetalContext.UnderwaterError.shaderCompilationFailed
        }
        
        do {
            self.pipelineState = try context.device.makeComputePipelineState(function: function)
        } catch {
            throw MetalContext.UnderwaterError.filterInitializationFailed
        }
    }
    
    func process(texture: MTLTexture) throws -> MTLTexture {
        // 保存当前输入纹理的引用
        self.currentInputTexture = texture
        
        return try processInternal(texture: texture)
    }
    
    private func processInternal(texture: MTLTexture) throws -> MTLTexture {
        let outputTexture = try createOutputTexture(for: texture)
            
        guard let commandBuffer = context.commandQueue.makeCommandBuffer(),
              let encoder = commandBuffer.makeComputeCommandEncoder() else {
            throw MetalContext.UnderwaterError.commandBufferCreationFailed
        }
        
        encoder.setComputePipelineState(pipelineState)
        encoder.setTexture(texture, index: 0)
        encoder.setTexture(outputTexture, index: 1)
        
        let params = parameters
        // 将用户参数转换为着色器参数格式
        var shaderParams = ShaderParameters(
            zValue: params.zValue,
            weights: params.weights,
            channelParams: params.channelParams,
            userRGB: SIMD3<Float>(params.userParams.redFactor,
                                 params.userParams.greenFactor,
                                 params.userParams.blueFactor),
            userAdjustments: SIMD3<Float>(params.userParams.saturation,
                                         params.userParams.brightness,
                                         params.userParams.gamma),
            colorGrading: SIMD4<Float>(params.userParams.colorTemp,
                                      params.userParams.tint,
                                      params.userParams.highlights,
                                      params.userParams.shadows)
        )
        encoder.setBytes(&shaderParams, length: MemoryLayout<ShaderParameters>.size, index: 0)
        
        let threadgroupSize = MTLSize(width: 16, height: 16, depth: 1)
        let threadgroupCount = MTLSize(
            width: (texture.width + threadgroupSize.width - 1) / threadgroupSize.width,
            height: (texture.height + threadgroupSize.height - 1) / threadgroupSize.height,
            depth: 1
        )
        
        encoder.dispatchThreadgroups(threadgroupCount, threadsPerThreadgroup: threadgroupSize)
        encoder.endEncoding()
        
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        
        return outputTexture
    }
    
    private func reprocessWithCurrentTexture(_ texture: MTLTexture) throws {
        isProcessing = true
        defer { isProcessing = false }
        
        do {
            let outputTexture = try processInternal(texture: texture)
            // 通知 UI 更新
            NotificationCenter.default.post(
                name: NSNotification.Name("ImageProcessingComplete"),
                object: nil,
                userInfo: ["texture": outputTexture]
            )
        } catch {
            print("重新处理失败: \(error)")
        }
    }
    
    private func createOutputTexture(for input: MTLTexture) throws -> MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: input.pixelFormat,
            width: input.width,
            height: input.height,
            mipmapped: false)
        descriptor.usage = [.shaderRead, .shaderWrite]
        
        guard let texture = context.device.makeTexture(descriptor: descriptor) else {
            throw MetalContext.UnderwaterError.textureCreationFailed
        }
        return texture
    }
    
    func updateParameters(z: Float? = nil, alpha: Float? = nil, beta: Float? = nil, gamma: Float? = nil, delta: Float? = nil) {
        DispatchQueue.main.async { [weak self] in
            self?.objectWillChange.send()
            if let z = z { self?.parameters.zValue = z }
            if let alpha = alpha { self?.parameters.weights.x = alpha }
            if let beta = beta { self?.parameters.weights.y = beta }
            if let gamma = gamma { self?.parameters.weights.z = gamma }
            if let delta = delta { self?.parameters.weights.w = delta }
        }
    }
    
    func clearCurrentTextures() {
        currentInputTexture = nil
        currentOutputTexture = nil
    }
    
}

extension UnderwaterProcessor {
    func processAsync(texture: MTLTexture) -> Future<MTLTexture, Error> {
        Future { [weak self] promise in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    guard let self = self else {
                        throw MetalContext.UnderwaterError.commandBufferCreationFailed
                    }
                    let result = try self.process(texture: texture)
                    promise(.success(result))
                } catch {
                    promise(.failure(error))
                }
            }
        }
    }
}

// 添加ShaderParameters结构体定义
struct ShaderParameters {
    var zValue: Float
    var weights: SIMD4<Float>
    var channelParams: SIMD3<Float>
    var userRGB: SIMD3<Float>
    var userAdjustments: SIMD3<Float>
    var colorGrading: SIMD4<Float>  // 新增：colorTemp, tint, highlights, shadows
}
