import SwiftUI
import PhotosUI
import AVFoundation
import ImageIO
import VisionKit
import AICore

enum AIImageSource: String, Identifiable { case camera, library; var id: String { rawValue } }

struct AIPhotoHost: ViewModifier {
    @Binding var source: AIImageSource?
    let onMaterial: (AIMaterial) -> Void
    @State private var pending: AIMaterial?
    func body(content: Content) -> some View {
        content.sheet(item: $source, onDismiss: {
            if let pending { self.pending = nil; onMaterial(pending) }
        }) { value in
            AIPhotoFlow(source: value) { image in
                pending = AIMaterial(title: "图片讲题", text: "请讲一讲这张图片中的问题。", image: image)
                source = nil
            }
        }
    }
}

struct AIPhotoFlow: View {
    let source: AIImageSource
    var purpose = Purpose.explain
    let onImage: (AIImage) -> Void

    enum Purpose {
        case explain, transcribe, english, attachment
        var title: String {
            switch self {
            case .explain: "图片讲题"
            case .transcribe: "公式拍照"
            case .english: "英语答卷"
            case .attachment: "添加图片"
            }
        }
        var action: String {
            switch self {
            case .explain: "讲一讲"
            case .transcribe: "识别公式"
            case .english: "添加此页"
            case .attachment: "添加图片"
            }
        }
        var guidance: String {
            switch self {
            case .explain: "可拖动框选需要讲解的题目。"
            case .transcribe: "框选答案最后一行，再裁剪并识别。"
            case .english: "确保整页文字清晰，也可裁掉多余区域。"
            case .attachment: "可以裁剪后再添加。"
            }
        }
    }

    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?
    @State private var selected: PhotosPickerItem?
    @State private var camera = false
    @State private var scanner = false
    @State private var photoPicker = false
    @State private var issue: String?
    @State private var loading = false
    @State private var crop = CGRect.zero
    @State private var didCrop = false
    @State private var scannedPages: [UIImage] = []
    @State private var scannedIndex = 0
    @State private var croppedScans: Set<Int> = []

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                if let image {
                    preview(image)
                    if scannedPages.count > 1 { scannedPageStrip }
                    Text(purpose.guidance).font(.caption).foregroundStyle(.secondary)
                    submitButton(image)
                } else if loading { ProgressView("读取图片") }
                else { ContentUnavailableView(purpose.title, systemImage: "camera") }
                HStack {
                    Button("拍照", systemImage: "camera") { Task { await openCamera() } }
                    Button("选择图片", systemImage: "photo") { photoPicker = true }
                }
                if let issue { Text(issue).font(.callout).foregroundStyle(.secondary).textSelection(.enabled) }
            }
            .padding()
            .navigationTitle(purpose.title)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
            .fullScreenCover(isPresented: $scanner) {
                AIDocumentScanner { pages, error in
                    scanner = false
                    if let error { issue = error; return }
                    guard !pages.isEmpty else { return }
                    acceptScan(pages)
                }
                .ignoresSafeArea()
            }
            .fullScreenCover(isPresented: $camera) { AICamera { value in
                if let value {
                    image = AIImageProcessor.prepare(value)
                    crop = .zero
                    didCrop = false
                    scannedPages = []
                    scannedIndex = 0
                    croppedScans = []
                }
                camera = false
            }.ignoresSafeArea() }
            .photosPicker(isPresented: $photoPicker, selection: $selected, matching: .images)
            .task { if source == .camera { await openCamera() } else { photoPicker = true } }
            .task(id: selected) {
                guard let selected else { return }
                loading = true
                defer {
                    if self.selected == selected { loading = false; self.selected = nil }
                }
                do {
                    guard let data = try await selected.loadTransferable(type: Data.self) else { throw AIError.generation("无法读取此图片，请选择其他图片。") }
                    try Task.checkCancellation()
                    image = try AIImageProcessor.prepare(data: data)
                    crop = .zero
                    didCrop = false
                    scannedPages = []
                    scannedIndex = 0
                    croppedScans = []
                    issue = nil
                } catch { if !Task.isCancelled { issue = error.localizedDescription } }
            }
        }
    }

    private func preview(_ image: UIImage) -> some View {
        GeometryReader { geometry in
            let scale = min(geometry.size.width / image.size.width, geometry.size.height / image.size.height)
            let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            ZStack(alignment: .topLeading) {
                Image(uiImage: image).resizable().frame(width: size.width, height: size.height)
                if !crop.isEmpty { Rectangle().stroke(.tint, lineWidth: 2).background(.tint.opacity(0.12)).frame(width: crop.width, height: crop.height).offset(x: crop.minX, y: crop.minY) }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 5).onChanged { value in
                let start = CGPoint(x: min(max(value.startLocation.x, 0), size.width), y: min(max(value.startLocation.y, 0), size.height))
                let end = CGPoint(x: min(max(value.location.x, 0), size.width), y: min(max(value.location.y, 0), size.height))
                crop = CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x - start.x), height: abs(end.y - start.y))
            })
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .bottom) {
                if crop.width > 20 && crop.height > 20 {
                    Button("裁剪选区") {
                        let rect = CGRect(x: crop.minX / scale, y: crop.minY / scale, width: crop.width / scale, height: crop.height / scale).integral
                        if let cg = image.cgImage?.cropping(to: rect) { applyCrop(to: cg) }
                    }.buttonStyle(CompactPrimaryButtonStyle())
                }
            }
        }
    }

    private var scannedPageStrip: some View {
        VStack(alignment: .leading, spacing: 6) {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(Array(scannedPages.enumerated()), id: \.offset) { index, page in
                        Button { selectScan(index) } label: {
                            Image(uiImage: page)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 50, height: 66)
                                .clipped()
                                .background(Color.primary.opacity(0.04))
                                .clipShape(RoundedRectangle(cornerRadius: StudyAppearance.radiusSmallCard, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: StudyAppearance.radiusSmallCard, style: .continuous)
                                        .strokeBorder(scannedIndex == index ? AppTheme.accentText : StudyAppearance.separator,
                                                      lineWidth: scannedIndex == index ? 2 : 1)
                                }
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("第 \(index + 1) 页")
                        .accessibilityAddTraits(scannedIndex == index ? .isSelected : [])
                    }
                }
                .padding(.vertical, 2)
            }
            .scrollIndicators(.hidden)
            Text("本次发送第 \(scannedIndex + 1) 页（共 \(scannedPages.count) 页），可点选缩略图切换。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func submitButton(_ image: UIImage) -> some View {
        Button(purpose.action) {
            do { onImage(try AIImageProcessor.encode(image)) }
            catch { issue = error.localizedDescription }
        }.buttonStyle(CompactPrimaryButtonStyle()).disabled(purpose == .transcribe && !didCrop)
    }

    private func acceptScan(_ pages: [UIImage]) {
        let prepared = pages.map { AIImageProcessor.prepare($0) }
        guard let first = prepared.first else { return }
        issue = nil
        scannedPages = prepared.count > 1 ? prepared : []
        scannedIndex = 0
        croppedScans = []
        image = first
        crop = .zero
        didCrop = false
    }

    private func selectScan(_ index: Int) {
        guard scannedPages.indices.contains(index) else { return }
        scannedIndex = index
        image = scannedPages[index]
        crop = .zero
        didCrop = croppedScans.contains(index)
    }

    private func applyCrop(to cg: CGImage) {
        let cropped = UIImage(cgImage: cg)
        image = cropped
        if scannedPages.indices.contains(scannedIndex) {
            scannedPages[scannedIndex] = cropped
            croppedScans.insert(scannedIndex)
        }
        crop = .zero
        didCrop = true
    }

    @MainActor private func openCamera() async {
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else { issue = "此设备没有可用相机，请选择图片。"; return }
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        var allowed = status == .authorized
        if status == .notDetermined { allowed = await AVCaptureDevice.requestAccess(for: .video) }
        if allowed {
            issue = nil
            if AIDocumentScanner.isAvailable { scanner = true } else { camera = true }
        } else { issue = "相机权限未开启。可在系统设置中允许相机，或直接选择图片。" }
    }
}

struct AIDocumentScanner: UIViewControllerRepresentable {
    let onFinish: ([UIImage], String?) -> Void

    @MainActor static var isAvailable: Bool { VNDocumentCameraViewController.isSupported }

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }
    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let controller = VNDocumentCameraViewController()
        controller.delegate = context.coordinator
        return controller
    }
    func updateUIViewController(_ controller: VNDocumentCameraViewController, context: Context) { }

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let onFinish: ([UIImage], String?) -> Void
        init(onFinish: @escaping ([UIImage], String?) -> Void) { self.onFinish = onFinish }
        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            var pages: [UIImage] = []
            for index in 0..<scan.pageCount { pages.append(scan.imageOfPage(at: index)) }
            onFinish(pages, nil)
        }
        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) { onFinish([], nil) }
        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) {
            onFinish([], error.localizedDescription)
        }
    }
}

struct AICamera: UIViewControllerRepresentable {
    let onImage: (UIImage?) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(onImage: onImage) }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController(); picker.sourceType = .camera; picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: UIImagePickerController, context: Context) { }
    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onImage: (UIImage?) -> Void
        init(onImage: @escaping (UIImage?) -> Void) { self.onImage = onImage }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { onImage(nil) }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) { onImage(info[.originalImage] as? UIImage) }
    }
}

enum AIImageProcessor {
    static func prepare(data: Data) throws -> UIImage {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 2400, kCGImageSourceCreateThumbnailWithTransform: true]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { throw AIError.generation("无法读取此图片，请选择其他图片。") }
        return UIImage(cgImage: image)
    }
    static func prepare(_ image: UIImage) -> UIImage {
        let scale = min(1, 2400 / max(image.size.width, image.size.height))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill(); context.fill(CGRect(origin: .zero, size: size))
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }
    static func encode(_ image: UIImage) throws -> AIImage {
        guard let data = prepare(image).jpegData(compressionQuality: 0.86), data.count <= 8_000_000 else { throw AIError.generation("图片过大，请裁剪题目后重试。") }
        return AIImage(data: data, mimeType: "image/jpeg")
    }
}
