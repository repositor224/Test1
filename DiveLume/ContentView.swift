import SwiftUI
import PhotosUI
import Metal
import Combine

struct ContentView: View {
    @StateObject private var processor: UnderwaterProcessor
    @StateObject private var languageManager = LanguageManager.shared
    @State private var inputImage: UIImage?
    @State private var showPicker = false {
        didSet {
            if showPicker && !isImagePickerActive {
                isImagePickerActive = true
            }
        }
    }
    @State private var showErrorAlert = false
    @State private var lastError: MetalContext.UnderwaterError?
    @State private var cancellables = Set<AnyCancellable>()
    @State private var initialImage: UIImage?
    @State private var showSaveAlert = false
    @State private var saveAlertMessage = ""
    @State private var showSaveToast = false
    @State private var saveToastMessage = ""
    @State private var showSettings = false
    @State private var isImagePickerActive = false
    @State private var isShowingOriginal = false
    
    // 使用处理器的参数绑定
    private var parameters: Binding<UnderwaterProcessor.ProcessingParameters> {
        $processor.parameters
    }
    
    init() {
        if let processor = try? UnderwaterProcessor(context: .shared) {
            _processor = StateObject(wrappedValue: processor)
        } else {
            fatalError("无法初始化图像处理器，请检查Metal支持")
        }
    }
    
    var body: some View {
        NavigationView {
            VStack(spacing: 0) {  // 确保 VStack 没有间距
                imagePreviewSection
                controlsSection
            }
            .id(languageManager.version)
            .navigationTitle("app_name".localized)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(Color.black.opacity(0.8), for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(action: resetParameters) {
                        Label("reset_parameters".localized, systemImage: "arrow.clockwise")
                    }
                    .disabled(processor.isProcessing)
                }
                
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(action: { showSettings = true }) {
                        Label("settings".localized, systemImage: "gear")
                    }
                }
            }
            .sheet(isPresented: $showPicker, onDismiss: {
                isImagePickerActive = false
            }) {
                ImagePicker { image in
                    Task { @MainActor in
                        let processableImage = preprocessImage(image)
                        processImage(processableImage)
                    }
                }
            }
            .sheet(isPresented: $showSettings) {
                SettingsView()
            }
            .alert("processing_error".localized, isPresented: $showErrorAlert) {
                Button("ok".localized) {
                    lastError = nil
                }
            } message: {
                if let error = lastError {
                    Text("\(error.errorDescription ?? "unknown_error".localized)\n\(error.recoverySuggestion ?? "")")
                }
            }
            .alert("保存状态", isPresented: $showSaveAlert) {
                Button("确定") { }
            } message: {
                Text(saveAlertMessage)
            }
            .overlay(
                Group {
                    if showSaveToast {
                        Text(saveToastMessage)
                            .font(.system(size: 14))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(Color.black.opacity(0.85))
                            .foregroundColor(.white)
                            .cornerRadius(20)
                            .transition(.move(edge: .top).combined(with: .opacity))
                            .onAppear {
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                                    showSaveToast = false
                                }
                            }
                    }
                }
                .animation(.spring(response: 0.3, dampingFraction: 0.6), value: showSaveToast)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .padding(.top, 40)
            )
            .ignoresSafeArea(.all, edges: .bottom)  // 整个视图忽略底部安全区域
            .background(Color.black)  // 添加整体黑色背景
            .preferredColorScheme(.dark)  // 强制深色模式
            .onAppear {
                // 注册通知监听
                NotificationCenter.default.addObserver(
                    forName: NSNotification.Name("ImageProcessingComplete"),
                    object: nil,
                    queue: .main
                ) { notification in
                    if let texture = notification.userInfo?["texture"] as? MTLTexture {
                        Task { @MainActor in
                            do {
                                let image = try await MetalContext.shared.safeTextureToImage(texture).value
                                self.inputImage = image
                            } catch {
                                print("图像转换失败: \(error)")
                            }
                        }
                    }
                }
            }
            .onDisappear {
                // 移除通知监听
                NotificationCenter.default.removeObserver(self, name: NSNotification.Name("ImageProcessingComplete"), object: nil)
            }
        }
        .persistentSystemOverlays(.hidden)  // 隐藏系统覆盖层（包括 Home Indicator）
    }
    
    
    // MARK: - 图片预览优化
    private var imagePreviewSection: some View {
        GeometryReader { proxy in
            ZStack {
                // 全屏渐变背景
                
                LinearGradient(
                    colors: [.black, Color(white: 0.12)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()
                
                if let image = inputImage {
                    ZStack {
                        // 分屏显示
                        HStack(spacing: 0) {
                            // 左边显示原图
                            if let originalImage = initialImage {
                                ZoomableContainer(maxScale: 5) {
                                    Image(uiImage: originalImage)
                                        .resizable()
                                        .aspectRatio(contentMode: .fit)
                                        .frame(maxWidth: proxy.size.width / 2)
                                        .padding(.vertical, 20)
                                }
                                .frame(maxWidth: .infinity)
                            }
                            
                            // 右边显示处理后的图片
                            ZoomableContainer(maxScale: 5) {
                                Image(uiImage: image)
                                    .resizable()
                                    .aspectRatio(contentMode: .fit)
                                    .frame(maxWidth: proxy.size.width / 2)
                                    .padding(.vertical, 20)
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .opacity(isShowingOriginal ? 1 : 0)
                        
                        // 默认显示处理后的完整图片
                        ZoomableContainer(maxScale: 5) {
                            Image(uiImage: image)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(maxWidth: proxy.size.width)
                                .padding(.vertical, 20)
                        }
                        .opacity(isShowingOriginal ? 0 : 1)
                        
                        // 分割线
                        if isShowingOriginal {
                            Rectangle()
                                .fill(Color.white)
                                .frame(width: 2)
                                .frame(maxHeight: .infinity)
                                .opacity(0.8)
                        }
                        
                        // 对比按钮
                        VStack {
                            Spacer()
                            HStack {
                                CompareButton(isShowingOriginal: $isShowingOriginal)
                                    .padding(.leading, 16)
                                    .padding(.bottom, 40)
                                Spacer()
                            }
                        }
                    }
                    .overlay(
                        ProcessingOverlay(isProcessing: processor.isProcessing)
                            .padding(20)
                    )
                } else {
                    VStack {
//                        Image(systemName: "photo.on.rectangle")
//                            .font(.system(size: 48))
                        Image("divelumeicon")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 80, height: 80)
                            .foregroundColor(.secondary)
                            .foregroundColor(.white.opacity(0.2))
                        Text("select_to_start".localized)
                            .font(.subheadline)
                            .foregroundColor(.white.opacity(0.3))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }

    // MARK: - 控制面板优化
    private var controlsSection: some View {
        VStack(spacing: 0) {
            // 紧凑型参数面板
            AdjustmentsPanel(parameters: parameters)
                .frame(height: 180, alignment: .top)
            
            // 操作按钮区域
            actionButtons
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .padding(.bottom, 24)
        }
    }
    
    // 更新 actionButtons 布局，增加按钮的可见度
    private var actionButtons: some View {
        HStack(spacing: 40) {
            actionButton(systemImage: "photo", text: "select_photo".localized) {
                showPicker = true
            }
            
            actionButton(systemImage: "square.and.arrow.down", text: "save_photo".localized) {
                saveImage()
            }
            .disabled(inputImage == nil)
        }
    }
    
    // 优化按钮样式，增加按钮背景的不透明度
    private func actionButton(systemImage: String, text: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: systemImage)
                    .font(.system(size: 18))
                    .foregroundColor(.white.opacity(0.9))
                    .frame(width: 40, height: 40)
                    .background(Color.black.opacity(0.6)) // 调整按钮背景
                    .clipShape(Circle())
                
                Text(text)
                    .font(.caption)
                    .foregroundColor(.white.opacity(0.9))
            }
        }
        .buttonStyle(PlainButtonStyle())
    }
    
    // MARK: - 业务逻辑
    private func processImage(_ image: UIImage) {
        // 在处理新图片时清理旧图片和渲染管道
        self.inputImage = nil
        // 保存原始图片
        self.initialImage = image  // 修改这里：先保存原始图片
        processor.clearCurrentTextures()
        
        // 重置所有参数到默认值
        withAnimation {
            processor.parameters = UnderwaterProcessor.ProcessingParameters()
        }
        
        autoreleasepool {
            Task { @MainActor in
                do {
                    guard let cgImage = image.cgImage else {
                        throw MetalContext.UnderwaterError.imageConversionFailed
                    }
                    
                    // 设置处理状态
                    processor.isProcessing = true
                    
                    // 创建纹理
                    let texture = try MetalContext.shared.createTexture(from: cgImage)
                    
                    // 处理图像
                    let processedTexture = try await withCheckedThrowingContinuation { continuation in
                        processor.processAsync(texture: texture)
                            .sink(
                                receiveCompletion: { completion in
                                    if case .failure(let error) = completion {
                                        continuation.resume(throwing: error)
                                    }
                                },
                                receiveValue: { texture in
                                    continuation.resume(returning: texture)
                                }
                            )
                            .store(in: &cancellables)
                    }
                    
                    // 转换回 UIImage
                    let processedImage = try await MetalContext.shared.safeTextureToImage(processedTexture).value
                    
                    // 更新处理后的图片
                    self.inputImage = processedImage
                    
                } catch {
                    handleError(error)
                }
                
                // 重置处理状态
                processor.isProcessing = false
            }
        }
    }
    
    private func preprocessImage(_ image: UIImage) -> UIImage {
        let maxDimension: CGFloat = 4096
        let scale = image.scale
        let originalSize = image.size
        
        // 检查是否需要缩放
        if originalSize.width * scale > maxDimension || originalSize.height * scale > maxDimension {
            let widthRatio = maxDimension / (originalSize.width * scale)
            let heightRatio = maxDimension / (originalSize.height * scale)
            let ratio = min(widthRatio, heightRatio)
            
            let newSize = CGSize(
                width: originalSize.width * ratio,
                height: originalSize.height * ratio
            )
            
            UIGraphicsBeginImageContextWithOptions(newSize, false, scale)
            image.draw(in: CGRect(origin: .zero, size: newSize))
            let resizedImage = UIGraphicsGetImageFromCurrentImageContext()
            UIGraphicsEndImageContext()
            
            return resizedImage ?? image
        }
        
        return image
    }
    
    private func saveImage() {
        guard let image = inputImage else { return }
        
        let saver = ImageSaver { error in
            DispatchQueue.main.async {
                if let error = error {
                    saveToastMessage = "save_failed".localized + ": \(error.localizedDescription)"
                } else {
                    saveToastMessage = "photo_saved".localized
                }
                showSaveToast = true
            }
        }
        saver.writeToPhotoAlbum(image: image)
    }
    
    private func resetParameters() {
        withAnimation {
            processor.parameters = UnderwaterProcessor.ProcessingParameters()
        }
    }
    
    // 新增统一错误处理方法
    private func handleError(_ error: Error) {
        if let metalError = error as? MetalContext.UnderwaterError {
            self.lastError = metalError
            self.showErrorAlert = true
        }
        print("处理错误: \(error)")
    }
}

struct ZoomableContainer<Content: View>: View {
    private var content: Content
    private let maxScale: CGFloat
    @State private var currentScale: CGFloat = 1.0
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero
    @State private var contentSize: CGSize = .zero
    
    init(maxScale: CGFloat = 5, @ViewBuilder content: () -> Content) {
        self.maxScale = maxScale
        self.content = content()
    }
    
    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Color.clear
                
                content
                    .overlay(
                        GeometryReader { contentGeometry in
                            Color.clear
                                .preference(key: SizePreferenceKey.self, value: contentGeometry.size)
                        }
                    )
                    .scaleEffect(currentScale)
                    .offset(offset)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            // 先处理双击手势
            .gesture(
                TapGesture(count: 2)
                    .onEnded {
                        withAnimation(.spring()) {
                            toggleZoom()
                        }
                    }
            )
            // 再处理缩放和拖动手势
            .gesture(
                SimultaneousGesture(
                    MagnificationGesture()
                        .onChanged { value in
                            adjustScale(value)
                        },
                    DragGesture()
                        .onChanged { value in
                            adjustOffset(value)
                        }
                        .onEnded { _ in
                            lastOffset = offset
                        }
                )
            )
            .onPreferenceChange(SizePreferenceKey.self) { size in
                contentSize = size
            }
        }
    }
    
    private func toggleZoom() {
        if currentScale > 1.0 {
            // 如果已经放大，则恢复原始大小
            currentScale = 1.0
            offset = .zero
            lastOffset = .zero
        } else {
            // 如果是原始大小，则放大到2倍
            currentScale = 2.0
            offset = .zero
            lastOffset = .zero
        }
    }
    
    private func adjustScale(_ value: CGFloat) {
        let newScale = currentScale * value
        currentScale = min(max(newScale, 1), maxScale)
        constrainOffset()
    }
    
    private func adjustOffset(_ value: DragGesture.Value) {
        let newOffset = CGSize(
            width: lastOffset.width + value.translation.width,
            height: lastOffset.height + value.translation.height
        )
        offset = constrainedOffset(newOffset)
    }
    
    private func constrainOffset() {
        let maxX = (contentSize.width * (currentScale - 1)) / 2
        let maxY = (contentSize.height * (currentScale - 1)) / 2
        offset = constrainedOffset(offset)
    }
    
    private func constrainedOffset(_ proposedOffset: CGSize) -> CGSize {
        let maxX = (contentSize.width * (currentScale - 1)) / 2
        let maxY = (contentSize.height * (currentScale - 1)) / 2
        
        return CGSize(
            width: max(min(proposedOffset.width, maxX), -maxX),
            height: max(min(proposedOffset.height, maxY), -maxY)
        )
    }
}

// 添加 SizePreferenceKey
private struct SizePreferenceKey: PreferenceKey {
    static var defaultValue: CGSize = .zero
    
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
        value = nextValue()
    }
}

extension CGFloat {
    func clamped(to range: ClosedRange<Self>) -> Self {
        return Swift.max(Swift.min(self, range.upperBound), range.lowerBound)
    }
}

// MARK: - 辅助视图
struct PlaceholderView: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12)
                .fill(Color(.systemFill))
            VStack {
                Image(systemName: "photo")
                    .font(.largeTitle)
                Text("选择图片开始处理")
                    .font(.headline)
            }
            .foregroundColor(.secondary)
        }
        .padding()
    }
}

// MARK: - 错误恢复建议扩展
extension MetalContext.UnderwaterError {
    var recoverySuggestion: String? {
        switch self {
        case .shaderCompilationFailed:
            return "请检查.metal文件是否包含在编译目标中"
        case .commandBufferCreationFailed:
            return "尝试释放设备内存后重试"
        case .textureCreationFailed:
            return "请检查图像格式是否支持"
        case .textureCacheCreationFailed:
            return "重启应用或设备"
        case .imageConversionFailed:
            return "尝试使用其他图像格式"
        case .cameraUnavailable:
            return "检查相机权限设置"
        case .filterInitializationFailed:
            return "检查滤波器参数设置"
        case .histogramCalculationFailed:
            return "调整直方图参数后重试"
        }
    }
}

// 在 ContentView 结构体外添加（文件底部）
private class ImageSaver: NSObject {
    var completionHandler: ((Error?) -> Void)?
    
    init(completion: @escaping (Error?) -> Void) {
        self.completionHandler = completion
    }
    
    func writeToPhotoAlbum(image: UIImage) {
        UIImageWriteToSavedPhotosAlbum(image, self, #selector(saveCompleted), nil)
    }
    
    @objc func saveCompleted(_ image: UIImage,
                           didFinishSavingWithError error: Error?,
                           contextInfo: UnsafeRawPointer) {
        completionHandler?(error)
    }
}

// 优化处理状态提示
struct ProcessingOverlay: View {
    let isProcessing: Bool
    
    var body: some View {
        Group {
            if isProcessing {
                VStack {
                    ProgressView()
                        .progressViewStyle(CircularProgressViewStyle(tint: .white))
                        .scaleEffect(1.5)
                    
                    Text("enhancing".localized)
                        .font(.caption)
                        .foregroundColor(.white)
                        .padding(.top, 8)
                }
                .padding(12)
                .background(Color.black.opacity(0.7))
                .cornerRadius(8)
            }
        }
        .animation(.spring(), value: isProcessing)
    }
}

// MARK: - 图片占位符
struct PhotoPlaceholder: View {
    var body: some View {
        VStack(spacing: 20) {
//            Image(systemName: "photo.on.rectangle.angled")
//            Image(systemName: "photo.on.rectangle.angled")
//                .font(.system(size: 60))
            Image("divelumeicon")
                .resizable()
                .scaledToFit()
                .frame(width: 80, height: 80)
                .foregroundColor(.secondary)
            
            Text("select_to_start".localized)
                .font(.title3)
                .foregroundColor(.secondary)
        }
    }
}


// MARK: - 参数调整面板
struct AdjustmentsPanel: View {
    @Binding var parameters: UnderwaterProcessor.ProcessingParameters
    @State private var selectedParameter: Parameter = .gamma
    
    enum Parameter: String, CaseIterable {
        case gamma = "gamma"
        case saturation = "saturation"
        case brightness = "brightness"
        case red = "red"
        case green = "green"
        case blue = "blue"
        
        var localizedName: String {
            return rawValue.localized
        }
    }
    
    var body: some View {
        VStack(spacing: 0) {
            currentParameterView
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 4)
            
            parameterSelector
                .padding(.bottom, 8)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
    
    private var currentParameterView: some View {
        VStack(spacing: 4) {
            CustomSlider(
                value: binding(for: selectedParameter),
                range: rangeFor(parameter: selectedParameter),
                parameterType: selectedParameter
            )
            .frame(height: 60)
            
            HStack(spacing: 4) {
                Text(selectedParameter.localizedName)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(.white)
                
                Text(tickValue(for: selectedParameter))
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(.white.opacity(0.8))
            }
            .padding(.top, 2)
        }
        .transition(.opacity.combined(with: .move(edge: .trailing)))
    }
    
    private var parameterSelector: some View {
        HStack(spacing: 20) {
            ParameterButton(
                icon: ParameterIcons.gamma,
                isSelected: selectedParameter == .gamma
            ) {
                withAnimation(.spring()) {
                    selectedParameter = .gamma
                }
            }
            
            ParameterButton(
                icon: ParameterIcons.saturation,
                isSelected: selectedParameter == .saturation
            ) {
                withAnimation(.spring()) {
                    selectedParameter = .saturation
                }
            }
            
            ParameterButton(
                icon: ParameterIcons.brightness,
                isSelected: selectedParameter == .brightness
            ) {
                withAnimation(.spring()) {
                    selectedParameter = .brightness
                }
            }
            
            ParameterButton(
                icon: ParameterIcons.red,
                isSelected: selectedParameter == .red
            ) {
                withAnimation(.spring()) {
                    selectedParameter = .red
                }
            }
            
            ParameterButton(
                icon: ParameterIcons.green,
                isSelected: selectedParameter == .green
            ) {
                withAnimation(.spring()) {
                    selectedParameter = .green
                }
            }
            
            ParameterButton(
                icon: ParameterIcons.blue,
                isSelected: selectedParameter == .blue
            ) {
                withAnimation(.spring()) {
                    selectedParameter = .blue
                }
            }
        }
    }
    
    private func getCurrentValue() -> Float {
        switch selectedParameter {
        case .red:
            return parameters.userParams.redFactor
        case .green:
            return parameters.userParams.greenFactor
        case .blue:
            return parameters.userParams.blueFactor
        case .saturation:
            return parameters.userParams.saturation
        case .brightness:
            return parameters.userParams.brightness
        case .gamma:
            return parameters.userParams.gamma
        }
    }
    
    private func binding(for parameter: Parameter) -> Binding<Float> {
        switch parameter {
        case .red:
            return $parameters.userParams.redFactor
        case .green:
            return $parameters.userParams.greenFactor
        case .blue:
            return $parameters.userParams.blueFactor
        case .saturation:
            return $parameters.userParams.saturation
        case .brightness:
            return $parameters.userParams.brightness
        case .gamma:
            return $parameters.userParams.gamma
        }
    }
    
    private func rangeFor(parameter: Parameter) -> ClosedRange<Float> {
        switch parameter {
        case .red, .green, .blue:
            return -1.0...1.0
        case .saturation, .brightness:
            return 0...2
        case .gamma:
            return 0...2
        }
    }
    
    private func tickValue(for parameter: Parameter) -> String {
        let value = getCurrentValue()
        return String(format: "%.2f", value)
    }
}

// MARK: - 自定义滑块
struct CustomSlider: View {
    @Binding var value: Float
    let range: ClosedRange<Float>
    private let parameterType: AdjustmentsPanel.Parameter
    @State private var isDragging = false
    @State private var dragValue: Float
    @State private var lastTranslation: CGFloat = 0
    
    // 添加阻尼系数
    private let normalDampingFactor: Float = 0.9
    private let pressedDampingFactor: Float = 0.1
    
    init(value: Binding<Float>, range: ClosedRange<Float>, parameterType: AdjustmentsPanel.Parameter) {
        self._value = value
        self.range = range
        self.parameterType = parameterType
        self._dragValue = State(initialValue: value.wrappedValue)
    }
    
    private var step: Float {
        switch parameterType {
        case .red, .green, .blue:
            return 0.05
        case .saturation, .brightness, .gamma:
            return 0.05
        }
    }
    
    private var totalSteps: Int {
        Int((range.upperBound - range.lowerBound) / step) + 1
    }
    
    var body: some View {
        ZStack(alignment: .center) {
            // 独立三角形指示器
            Triangle()
                .fill(Color.white)
                .frame(width: 14, height: 14)
                .offset(y: 20)
            
            // 刻度线部分（包含手势）
            GeometryReader { geometry in
                HStack(spacing: 0) {
                    ForEach(0..<totalSteps, id: \.self) { index in
                        let currentValue = range.lowerBound + Float(index) * step
                        VStack(spacing: 4) {
                            Rectangle()
                                .fill(index % 5 == 0 ? Color.white : Color.white.opacity(0.3))
                                .frame(width: 1, height: 12)
                            
                            if index % 5 == 0 {
                                Text(tickLabel(for: currentValue))
                                    .font(.system(size: 10))
                                    .foregroundColor(.white)
                                    .fixedSize()
                                    .frame(width: 20, alignment: .center)
                            }
                        }
                        .frame(width: geometry.size.width / CGFloat(totalSteps - 1))
                    }
                }
                .offset(x: calculateOffset(for: geometry.size.width))
                .offset(y: 10)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { gesture in
                            let stepWidth = geometry.size.width / CGFloat(totalSteps - 1)
                            let translationDelta = gesture.translation.width - lastTranslation
                            
                            let rawDelta = Float(translationDelta / stepWidth) * step
                            let dampingFactor = abs(translationDelta) < 1.0 ? pressedDampingFactor : normalDampingFactor
                            let dampedDelta = rawDelta * dampingFactor
                            
                            value = min(max(value - dampedDelta, range.lowerBound), range.upperBound)
                            lastTranslation = gesture.translation.width
                        }
                        .onEnded { _ in
                            lastTranslation = 0
                            snapToNearestTick()
                        }
                )
            }
        }
        .frame(height: 60)
    }
    
    private func calculateOffset(for width: CGFloat) -> CGFloat {
        let stepWidth = width / CGFloat(totalSteps - 1)
        let currentStep = Int((value - range.lowerBound) / step)
        // 精确计算偏移：使当前值刻度线对齐中心点
        return (width/2) - (stepWidth * CGFloat(currentStep)) - stepWidth/2
    }
    
    // 在手势结束时对齐到最近的刻度
    private func snapToNearestTick() {
        let roundedValue = round(value / step) * step
        value = min(max(roundedValue, range.lowerBound), range.upperBound)
    }
    
    private func tickLabel(for value: Float) -> String {
        // 所有参数都使用两位小数显示
        return String(format: "%.2f", value)
    }
}

// MARK: - 三角形指示器
struct Triangle: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

struct ProcessingParameters {
    // 自动调色算法使用的参数
    var weights: SIMD4<Float> = [0.5, 0.6, 0.25, 0.25]
    var channelParams: SIMD3<Float> = [0.4, 1.1, 0.5]   // saturation_factor, brightness_factor, unused
    
    // 用户手动调节的参数，总是从这些默认值开始
    var userParams = UserAdjustments()
    
    struct UserAdjustments {
        var redFactor: Float = 0.0
        var greenFactor: Float = 0.0
        var blueFactor: Float = 0.0
        var saturation: Float = 1.0
        var brightness: Float = 1.0
        var gamma: Float = 0.8  // 默认gamma降低0.2
    }
}

// 更新参数图标枚举
enum ParameterIcons {
    static let red = Image(systemName: "r.circle.fill")       // 红圈R
    static let green = Image(systemName: "g.circle.fill")    // 绿圈G
    static let blue = Image(systemName: "b.circle.fill")     // 蓝圈B
    static let saturation = Image(systemName: "lightspectrum.horizontal")   // 饱和度
    static let brightness = Image(systemName: "sun.max.fill")   // 亮度
    static let gamma = Image(systemName: "righttriangle.fill")   // 伽马
}

// 修改ParameterButton组件，添加点击事件
struct ParameterButton: View {
    let icon: Image
    let isSelected: Bool
    let action: () -> Void
    
    init(icon: Image, isSelected: Bool, action: @escaping () -> Void = {}) {
        self.icon = icon
        self.isSelected = isSelected
        self.action = action
    }
    
    var body: some View {
        Button(action: action) {
            icon
                .symbolRenderingMode(.hierarchical)
                .font(.system(size: 20, weight: .medium))
                .foregroundColor(isSelected ? .black : .white)
                .frame(width: 40, height: 40)
                .background(
                    Circle()
                        .fill(isSelected ? Color.white : Color.white.opacity(0.2))
                )
                .overlay(
                    Circle()
                        .stroke(Color.white.opacity(0.3), lineWidth: 1)
                )
        }
        .buttonStyle(PlainButtonStyle())
    }
}

// 修改 CompareButton 的实现
struct CompareButton: View {
    @Binding var isShowingOriginal: Bool
    
    var body: some View {
        Button(action: {
            withAnimation(.easeInOut(duration: 0.2)) {
                isShowingOriginal.toggle()  // 切换对比状态
            }
        }) {
            Image(systemName: "arrow.left.and.right.circle.fill")
                .font(.system(size: 24))
                .foregroundColor(.white)
                .frame(width: 44, height: 44)
                .background(Color.black.opacity(0.5))
                .clipShape(Circle())
        }
    }
}

