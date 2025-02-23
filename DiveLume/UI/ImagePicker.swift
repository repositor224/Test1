//
//  ImagePicker.swift
//  DiveLume
//
//  Created by GuangBao Xu on 2025/2/20.
//

import UIKit
import SwiftUI
import PhotosUI

struct ImagePicker: UIViewControllerRepresentable {
    @Environment(\.presentationMode) private var presentationMode
    private let completion: (UIImage) -> Void
    
    init(completion: @escaping (UIImage) -> Void) {
        self.completion = completion
    }
    
    func makeUIViewController(context: Context) -> PHPickerViewController {
        var config = PHPickerConfiguration()
        config.filter = .images
        config.selectionLimit = 1
        config.preferredAssetRepresentationMode = .automatic
        
        // 使用主线程创建 picker
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = context.coordinator
        return picker
    }
    
    func updateUIViewController(_ uiViewController: PHPickerViewController, context: Context) {}
    
    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }
    
    class Coordinator: NSObject, PHPickerViewControllerDelegate {
        private let parent: ImagePicker
        
        init(_ parent: ImagePicker) {
            self.parent = parent
        }
        
        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            // 使用异步方式处理选择结果
            Task { @MainActor in
                // 关闭选择器
                parent.presentationMode.wrappedValue.dismiss()
                
                // 如果没有选择图片，直接返回
                guard let provider = results.first?.itemProvider,
                      provider.canLoadObject(ofClass: UIImage.self) else {
                    return
                }
                
                // 使用 async/await 加载图片
                do {
                    let image = try await provider.loadObject(of: UIImage.self)
                    parent.completion(image)
                } catch {
                    print("图片加载错误: \(error)")
                }
            }
        }
    }
}

// 扩展 NSItemProvider 以支持 async/await
extension NSItemProvider {
    func loadObject<T: NSItemProviderReading>(of type: T.Type) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            self.loadObject(ofClass: type) { object, error in
                if let error = error {
                    continuation.resume(throwing: error)
                } else if let object = object as? T {
                    continuation.resume(returning: object)
                } else {
                    continuation.resume(throwing: NSError(domain: "ImagePicker", code: -1))
                }
            }
        }
    }
}
