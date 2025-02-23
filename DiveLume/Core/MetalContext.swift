import Metal
import MetalKit
import CoreVideo
import UIKit
import Combine

class MetalContext {
    static let shared: MetalContext = {
        do {
            return try MetalContext()
        } catch {
            fatalError("Failed to create MetalContext: \(error)")
        }
    }()
    
    let device: MTLDevice
    let commandQueue: MTLCommandQueue
    let textureCache: CVMetalTextureCache
    
    private init() throws {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue() else {
            throw UnderwaterError.commandBufferCreationFailed
        }
        
        var textureCache: CVMetalTextureCache?
        guard CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &textureCache) == kCVReturnSuccess,
              let validCache = textureCache else {
            throw UnderwaterError.textureCacheCreationFailed
        }
        
        self.device = device
        self.commandQueue = queue
        self.textureCache = validCache
    }
    
    func createTexture(from cgImage: CGImage) throws -> MTLTexture {
        let loader = MTKTextureLoader(device: device)
        let options: [MTKTextureLoader.Option: Any] = [
            .SRGB: false,
            .generateMipmaps: false,
            .textureUsage: MTLTextureUsage.shaderRead.rawValue | MTLTextureUsage.shaderWrite.rawValue
        ]
        
        do {
            return try loader.newTexture(cgImage: cgImage, options: options)
        } catch {
            throw UnderwaterError.textureCreationFailed
        }
    }
    
    func createTexture(from pixelBuffer: CVPixelBuffer) throws -> MTLTexture {
        var metalTexture: CVMetalTexture?
        let status = CVMetalTextureCacheCreateTextureFromImage(
            nil,
            textureCache,
            pixelBuffer,
            nil,
            .bgra8Unorm,
            CVPixelBufferGetWidth(pixelBuffer),
            CVPixelBufferGetHeight(pixelBuffer),
            0,
            &metalTexture)
        
        guard status == kCVReturnSuccess,
              let texture = metalTexture,
              let validTexture = CVMetalTextureGetTexture(texture) else {
            throw UnderwaterError.textureCreationFailed
        }
        return validTexture
    }
    
    func textureToImage(_ texture: MTLTexture) throws -> UIImage {
        let width = texture.width
        let height = texture.height
        let bytesPerRow = width * 4
        var data = [UInt8](repeating: 0, count: width * height * 4)
        
        texture.getBytes(&data, bytesPerRow: bytesPerRow, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: &data,
                                    width: width,
                                    height: height,
                                    bitsPerComponent: 8,
                                    bytesPerRow: bytesPerRow,
                                    space: colorSpace,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
              let cgImage = context.makeImage() else {
            throw UnderwaterError.imageConversionFailed
        }
        
        return UIImage(cgImage: cgImage)
    }
}

extension MetalContext {
    func safeTextureToImage(_ texture: MTLTexture) -> Future<UIImage, Error> {
        Future { promise in
            DispatchQueue.main.async {
                do {
                    let image = try self.textureToImage(texture)
                    promise(.success(image))
                } catch {
                    promise(.failure(error))
                }
            }
        }
    }
    
}
