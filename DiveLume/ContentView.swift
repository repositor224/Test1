import SwiftUI
import PhotosUI
import Metal
import Combine

struct ContentView: View {
    @StateObject private var processor: UnderwaterProcessor
    @StateObject private var languageManager = LanguageManager.shared
    @State private var inputImage: UIImage?
    @State private var showPicker = false
    @State private var showErrorAlert = false
    @State private var lastError: MetalContext.UnderwaterError?
    @State private var cancellables = Set<AnyCancellable>()
    @State private var initialImage: UIImage?
    @State private var showSaveAlert = false
    @State private var saveAlertMessage = ""
    @State private var showSaveToast = false
    @State private var saveToastMessage = ""
    @State private var showSettings = false
    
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
            .sheet(isPresented: $showPicker) {
                ImagePicker { image in
                    processImage(image)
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
                    ZoomableContainer(maxScale: 5) {
                        Image(uiImage: image)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(maxWidth: proxy.size.width, maxHeight: proxy.size.height)
                            .padding(.vertical, 20)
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
                // .background(Color.blue.opacity(0.2)) // 调试用背景色
            
            // 操作按钮区域 - Safari 风格
            actionButtons
                .padding(.horizontal, 16)
                .padding(.vertical, 8)  // 减小垂直内边距
                .padding(.bottom, 24)   // 减小底部安全距离
                .background(Color.black.opacity(0.92))
        }
    }
    
    // 更新 actionButtons 布局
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
    
    // 优化按钮样式
    private func actionButton(systemImage: String, text: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: systemImage)
                    .font(.system(size: 18))
                    .foregroundColor(.white.opacity(0.8))
                    .frame(width: 40, height: 40)
                    .background(Color.white.opacity(0.15))
                    .clipShape(Circle())
                
                Text(text)
                    .font(.caption)
                    .foregroundColor(.white.opacity(0.8))
            }
        }
        .buttonStyle(.plain)
    }
    
    // MARK: - 业务逻辑
    private func processImage(_ image: UIImage) {
        // 在处理新图片时清理旧图片和渲染管道
        self.inputImage = nil
        self.initialImage = nil
        processor.clearCurrentTextures()
        
        // 重置所有参数到默认值
        withAnimation {
            processor.parameters = UnderwaterProcessor.ProcessingParameters()
        }
        
        autoreleasepool {
            Future<MTLTexture, Error> { promise in
                DispatchQueue.global(qos: .userInitiated).async {
                    autoreleasepool {
                        do {
                            guard let cgImage = image.cgImage else {
                                throw MetalContext.UnderwaterError.imageConversionFailed
                            }
                            let texture = try MetalContext.shared.createTexture(from: cgImage)
                            promise(.success(texture))
                        } catch {
                            promise(.failure(error))
                        }
                    }
                }
            }
            .handleEvents(receiveSubscription: { _ in
                DispatchQueue.main.async {
                    processor.isProcessing = true
                }
            })
            .flatMap { texture in
                processor.processAsync(texture: texture)
                    .receive(on: DispatchQueue.main)
            }
            .flatMap { texture in
                MetalContext.shared.safeTextureToImage(texture)
                    .receive(on: DispatchQueue.main)
            }
            .sink(receiveCompletion: { completion in
                if case .failure(let error) = completion {
                    DispatchQueue.main.async {
                        self.handleError(error)
                    }
                }
                DispatchQueue.main.async {
                    processor.isProcessing = false
                }
            }, receiveValue: { image in
                DispatchQueue.main.async {
                    self.inputImage = image
                    self.initialImage = image
                }
            })
            .store(in: &cancellables)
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
        DispatchQueue.main.async {
            if let metalError = error as? MetalContext.UnderwaterError {
                self.lastError = metalError
            } else {
                self.lastError = .imageConversionFailed
            }
            self.showErrorAlert = true
            self.processor.isProcessing = false
        }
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
            content
                .overlay(
                    GeometryReader { contentGeometry in
                        Color.clear
                            .onAppear {
                                contentSize = contentGeometry.size
                            }
                    }
                )
                .scaleEffect(currentScale)
                .offset(offset)
                .gesture(
                    MagnificationGesture()
                        .onChanged { value in
                            adjustScale(value)
                        }
                )
                .simultaneousGesture(
                    TapGesture(count: 2)
                        .onEnded {
                            withAnimation(.spring()) {
                                toggleScale()
                            }
                        }
                )
                .gesture(
                    DragGesture()
                        .onChanged { value in
                            adjustOffset(value)
                        }
                        .onEnded { _ in
                            lastOffset = offset
                        }
                )
        }
    }
    
    private func adjustScale(_ value: CGFloat) {
        let delta = value / currentScale
        currentScale = min(max(currentScale * delta, 1), maxScale)
        constrainOffset()
    }
    
    private func toggleScale() {
        currentScale = currentScale == 1 ? 3 : 1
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
        
        offset = CGSize(
            width: min(max(offset.width, -maxX), maxX),
            height: min(max(offset.height, -maxY), maxY)
        )
    }
    
    private func constrainedOffset(_ newOffset: CGSize) -> CGSize {
        let maxX = (contentSize.width * (currentScale - 1)) / 2
        let maxY = (contentSize.height * (currentScale - 1)) / 2
        
        return CGSize(
            width: newOffset.width.clamped(to: -maxX...maxX),
            height: newOffset.height.clamped(to: -maxY...maxY)
        )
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
            Image(systemName: "camera.filters")  // 使用系统图标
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
        case colorTemp = "color_temp"
        case tint = "tint"
        case highlights = "highlights"
        case shadows = "shadows"
        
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
                
                Text(tickValue(for: getCurrentValue()))
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(.white.opacity(0.8))
            }
            .padding(.top, 2)
        }
        .transition(.opacity.combined(with: .move(edge: .trailing)))
    }
    
    private var parameterSelector: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 20) {
                ForEach(Parameter.allCases, id: \.self) { parameter in
                    ParameterButton(
                        icon: iconFor(parameter),
                        isSelected: selectedParameter == parameter
                    ) {
                        withAnimation(.spring()) {
                            selectedParameter = parameter
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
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
        case .colorTemp:
            return parameters.userParams.colorTemp
        case .tint:
            return parameters.userParams.tint
        case .highlights:
            return parameters.userParams.highlights
        case .shadows:
            return parameters.userParams.shadows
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
        case .colorTemp:
            return $parameters.userParams.colorTemp
        case .tint:
            return $parameters.userParams.tint
        case .highlights:
            return $parameters.userParams.highlights
        case .shadows:
            return $parameters.userParams.shadows
        }
    }
    
    private func rangeFor(parameter: Parameter) -> ClosedRange<Float> {
        switch parameter {
        case .red, .green, .blue:
            return -1.0...1.0
        case .saturation:
            return 0.0...2.0
        case .brightness:
            return 0.0...2.0
        case .gamma:
            return 0.5...1.5
        case .colorTemp:
            return 2.0...10.0
        case .tint:
            return -1.0...1.0
        case .highlights, .shadows:
            return -1.0...1.0
        }
    }
    
    private func stepFor(parameter: Parameter) -> Float {
        switch parameter {
        case .red, .green, .blue:
            return 0.05
        case .saturation, .brightness, .gamma:
            return 0.05
        case .colorTemp:
            return 0.1
        case .tint, .highlights, .shadows:
            return 0.05
        }
    }
    
    private func tickValue(for value: Float) -> String {
        switch selectedParameter {
        case .colorTemp:
            return String(format: "%.1f", value)
        default:
            return String(format: "%.2f", value)
        }
    }
    
    private func iconFor(_ parameter: Parameter) -> Image {
        switch parameter {
        case .gamma:
            return ParameterIcons.gamma
        case .saturation:
            return ParameterIcons.saturation
        case .brightness:
            return ParameterIcons.brightness
        case .red:
            return ParameterIcons.red
        case .green:
            return ParameterIcons.green
        case .blue:
            return ParameterIcons.blue
        case .colorTemp:
            return Image(systemName: "thermometer")
        case .tint:
            return Image(systemName: "paintpalette")
        case .highlights:
            return Image(systemName: "sun.max")
        case .shadows:
            return Image(systemName: "moon")
        }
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
        case .colorTemp:
            return 0.1
        case .tint, .highlights, .shadows:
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
                let width = max(geometry.size.width, 1) // 确保宽度至少为1
                let spacing = max(width / CGFloat(totalSteps - 1), 0.1) // 确保间距大于0
                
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
                        .frame(width: spacing)
                    }
                }
                .offset(x: calculateOffset(for: width))
                .offset(y: 10)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { gesture in
                            let stepWidth = width / CGFloat(totalSteps - 1)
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
        let stepWidth = max(width / CGFloat(totalSteps - 1), 0.1)
        let currentStep = Int((value - range.lowerBound) / step)
        return min(max((width/2) - (stepWidth * CGFloat(currentStep)) - stepWidth/2, -width), width)
    }
    
    // 在手势结束时对齐到最近的刻度
    private func snapToNearestTick() {
        let roundedValue = round(value / step) * step
        value = min(max(roundedValue, range.lowerBound), range.upperBound)
    }
    
    private func tickLabel(for value: Float) -> String {
        switch parameterType {
        case .colorTemp:
            if value.truncatingRemainder(dividingBy: 1.0) == 0 {
                return String(format: "%.0f", value)
            }
            return ""
        default:
            return String(format: "%.2f", value)
        }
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
        var redFactor: Float = -1.0
        var greenFactor: Float = -1.0
        var blueFactor: Float = -1.0
        var saturation: Float = 1.0
        var brightness: Float = 1.0
        var gamma: Float = 0.85
        var colorTemp: Float = 6.5
        var tint: Float = 0.0
        var highlights: Float = 0.0
        var shadows: Float = 0.0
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
