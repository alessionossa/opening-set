import Metal
import MetalKit
import SwiftUI

#if canImport(UIKit)
import UIKit
#endif
#if canImport(AppKit)
import AppKit
#endif

private let waveformMaxInflightBuffers = 3

private struct WaveformFragmentUniforms {
    var windowStartNormalized: Float
    var windowLengthNormalized: Float
    var amplitudeGain: Float
    var padding0: Float = 0
    // x = total bucket count, y = completed bucket count.
    var bucketCounts: SIMD2<UInt32>
    var bucketCountsPadding: SIMD2<UInt32> = .zero
    var color: SIMD4<Float>
    var viewportPixelWidth: Float
    var padding: SIMD3<Float> = .zero
}

private struct WaveformViewportState {
    var windowStartTime: TimeInterval
    var windowDuration: TimeInterval
    var amplitudeGain: Float
    var color: SIMD4<Float>
}

@MainActor
final class WaveformMetalRenderer: NSObject, MTKViewDelegate {
    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private let inflightSemaphore = DispatchSemaphore(value: waveformMaxInflightBuffers)

    private let coordinator: WaveformRenderCoordinator
    private let deckID: DeckID

    private var gpuResource: WaveformMetalSharedResource?
    private var uniforms = WaveformFragmentUniforms(
        windowStartNormalized: 0,
        windowLengthNormalized: 1,
        amplitudeGain: 1,
        bucketCounts: SIMD2<UInt32>(0, 0),
        color: SIMD4<Float>(1, 1, 1, 1),
        viewportPixelWidth: 1
    )
    private var viewportState = WaveformViewportState(
        windowStartTime: 0,
        windowDuration: 1,
        amplitudeGain: 1,
        color: SIMD4<Float>(1, 1, 1, 1)
    )
    private var windowDuration: TimeInterval = 1
    private var drawablePixelWidth: CGFloat = 1

    private var activeSourceKey: String?
    private var activeSourceProgressSignature: UInt64 = 0
    private var pendingSourceKey: String?
    private var pendingSourceProgressSignature: UInt64 = 0
    private var isActive: Bool = false
    private var pendingDisplay: Bool = true

    private(set) var hasRuntimeFailure: Bool = false
    var onRuntimeFailure: (() -> Void)?
    var onNeedsDisplay: (() -> Void)?

    init?(
        device: MTLDevice,
        coordinator: WaveformRenderCoordinator,
        deckID: DeckID
    ) {
        self.device = device
        self.coordinator = coordinator
        self.deckID = deckID

        guard
            let queue = device.makeCommandQueue(),
            let library = device.makeDefaultLibrary() ?? (try? device.makeDefaultLibrary(bundle: .module)),
            let vertexFunction = library.makeFunction(name: "waveform_vertex"),
            let fragmentFunction = library.makeFunction(name: "waveform_fragment")
        else {
            return nil
        }

        self.queue = queue

        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = vertexFunction
        descriptor.fragmentFunction = fragmentFunction

        let attachment = descriptor.colorAttachments[0]
        attachment?.pixelFormat = .bgra8Unorm
        attachment?.isBlendingEnabled = true
        attachment?.sourceRGBBlendFactor = .sourceAlpha
        attachment?.sourceAlphaBlendFactor = .sourceAlpha
        attachment?.destinationRGBBlendFactor = .oneMinusSourceAlpha
        attachment?.destinationAlphaBlendFactor = .oneMinusSourceAlpha

        guard let pipeline = try? device.makeRenderPipelineState(descriptor: descriptor) else {
            return nil
        }

        self.pipeline = pipeline

        super.init()
    }

    var metalDevice: MTLDevice {
        device
    }

    func setActive(_ isActive: Bool) {
        guard self.isActive != isActive else {
            return
        }

        self.isActive = isActive
        if isActive {
            pendingDisplay = true
        }
    }

    func setSource(_ source: WaveformMetalRenderSource?) {
        guard let source else {
            gpuResource = nil
            activeSourceKey = nil
            activeSourceProgressSignature = 0
            pendingSourceKey = nil
            pendingSourceProgressSignature = 0
            uniforms.bucketCounts = SIMD2<UInt32>(0, 0)
            pendingDisplay = true
            onNeedsDisplay?()
            return
        }

        if activeSourceKey == source.cacheKey {
            guard activeSourceProgressSignature != source.progressSignature else {
                return
            }

            if let gpuResource,
               updateExistingResource(gpuResource, with: source) {
                activeSourceProgressSignature = source.progressSignature
                resolveViewportUniforms()
                pendingDisplay = true
                onNeedsDisplay?()
                return
            }
        }

        guard pendingSourceKey != source.cacheKey
                || pendingSourceProgressSignature != source.progressSignature else {
            return
        }

        pendingSourceKey = source.cacheKey
        pendingSourceProgressSignature = source.progressSignature

        Task { [weak self] in
            guard let self else {
                return
            }

            if let cachedPayload = await self.coordinator.resourceCache.payload(for: source),
               let cached = cachedPayload as? WaveformMetalSharedResource {
                guard self.pendingSourceKey == source.cacheKey else {
                    return
                }

                _ = self.updateExistingResource(cached, with: source)
                self.applyResource(
                    cached,
                    sourceKey: source.cacheKey,
                    progressSignature: source.progressSignature
                )
                return
            }

            guard let builtResource = self.makeResource(from: source) else {
                guard self.pendingSourceKey == source.cacheKey else {
                    return
                }

                self.pendingSourceKey = nil
                self.pendingSourceProgressSignature = 0
                self.reportRuntimeFailure()
                return
            }

            await self.coordinator.resourceCache.store(builtResource)

            guard self.pendingSourceKey == source.cacheKey else {
                return
            }

            self.applyResource(
                builtResource,
                sourceKey: source.cacheKey,
                progressSignature: source.progressSignature
            )
        }
    }

    func updateViewport(
        windowStartTime: TimeInterval,
        windowDuration: TimeInterval,
        amplitudeGain: Float,
        color: SIMD4<Float>
    ) {
        viewportState = WaveformViewportState(
            windowStartTime: windowStartTime,
            windowDuration: windowDuration,
            amplitudeGain: amplitudeGain,
            color: color
        )
        resolveViewportUniforms()
        pendingDisplay = true
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        drawablePixelWidth = max(1, size.width)
        pendingDisplay = true
    }

    func draw(in view: MTKView) {
        autoreleasepool {
            guard !hasRuntimeFailure else {
                return
            }

            guard (isActive && coordinator.shouldRender(deckID: deckID)) || pendingDisplay else {
                return
            }

            guard
                let gpuResource,
                let commandBuffer = queue.makeCommandBuffer(),
                let descriptor = view.currentRenderPassDescriptor,
                let drawable = view.currentDrawable
            else {
                return
            }

            _ = inflightSemaphore.wait(timeout: .distantFuture)
            let semaphore = inflightSemaphore
            commandBuffer.addCompletedHandler { _ in
                semaphore.signal()
            }

            drawablePixelWidth = max(1, view.drawableSize.width)

            guard let levelBuffers = selectLevel(for: drawablePixelWidth, source: gpuResource) else {
                commandBuffer.commit()
                return
            }

            descriptor.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)

            guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: descriptor) else {
                commandBuffer.commit()
                return
            }

            var uniforms = uniforms
            let totalBucketCount = max(1, levelBuffers.descriptor.bucketCapacity)
            let completedBucketCount = max(
                0,
                min(levelBuffers.completedBucketCount, totalBucketCount)
            )
            uniforms.bucketCounts = SIMD2<UInt32>(
                UInt32(totalBucketCount),
                UInt32(completedBucketCount)
            )
            uniforms.viewportPixelWidth = max(1, Float(drawablePixelWidth.rounded(.up)))

            encoder.setRenderPipelineState(pipeline)
            encoder.setFragmentBuffer(levelBuffers.minBuffer, offset: 0, index: 0)
            encoder.setFragmentBuffer(levelBuffers.maxBuffer, offset: 0, index: 1)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<WaveformFragmentUniforms>.size, index: 2)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            encoder.endEncoding()

            commandBuffer.present(drawable)
            commandBuffer.commit()
            pendingDisplay = false
        }
    }

    private func applyResource(
        _ resource: WaveformMetalSharedResource,
        sourceKey: String,
        progressSignature: UInt64
    ) {
        gpuResource = resource
        activeSourceKey = sourceKey
        activeSourceProgressSignature = progressSignature
        pendingSourceKey = nil
        pendingSourceProgressSignature = 0
        resolveViewportUniforms()
        pendingDisplay = true
        onNeedsDisplay?()
    }

    private func makeResource(from source: WaveformMetalRenderSource) -> WaveformMetalSharedResource? {
        var levels: [WaveformMetalSharedLevelBuffers] = []
        levels.reserveCapacity(source.levels.count)
        var estimatedBytes: Int = 0

        for level in source.levels {
            let bucketCapacity = level.totalBucketCount
            guard bucketCapacity > 0 else {
                continue
            }

            let byteLength = MemoryLayout<Float>.stride * bucketCapacity
            guard
                let minBuffer = device.makeBuffer(length: byteLength, options: .storageModeShared),
                let maxBuffer = device.makeBuffer(length: byteLength, options: .storageModeShared)
            else {
                continue
            }

            memset(minBuffer.contents(), 0, byteLength)
            memset(maxBuffer.contents(), 0, byteLength)

            let availableBucketCount = min(level.availableBucketCount, bucketCapacity)
            write(
                amplitudes: level.minAmplitudes,
                startIndex: 0,
                count: availableBucketCount,
                to: minBuffer
            )
            write(
                amplitudes: level.maxAmplitudes,
                startIndex: 0,
                count: availableBucketCount,
                to: maxBuffer
            )

            estimatedBytes += byteLength * 2
            levels.append(
                WaveformMetalSharedLevelBuffers(
                    descriptor: WaveformMetalLevelDescriptor(
                        levelIndex: level.levelIndex,
                        samplesPerBucket: level.samplesPerBucket,
                        bucketCapacity: bucketCapacity,
                        stableSignature: level.stableSignature
                    ),
                    minBuffer: minBuffer,
                    maxBuffer: maxBuffer,
                    completedBucketCount: availableBucketCount
                )
            )
        }

        guard !levels.isEmpty else {
            return nil
        }

        let descriptor = WaveformMetalResourceDescriptor(
            cacheKey: source.cacheKey,
            stableSignature: source.stableBufferSignature,
            duration: source.duration,
            sampleRate: source.sampleRate,
            levels: levels.map(\.descriptor),
            estimatedBytes: estimatedBytes
        )

        return WaveformMetalSharedResource(descriptor: descriptor, levels: levels)
    }

    private func updateExistingResource(
        _ resource: WaveformMetalSharedResource,
        with source: WaveformMetalRenderSource
    ) -> Bool {
        guard resource.descriptor.cacheKey == source.cacheKey else {
            return false
        }

        let sourceByLevelIndex = Dictionary(
            uniqueKeysWithValues: source.levels.map { ($0.levelIndex, $0) }
        )

        for levelBuffers in resource.levels {
            guard let sourceLevel = sourceByLevelIndex[levelBuffers.descriptor.levelIndex] else {
                return false
            }

            guard sourceLevel.samplesPerBucket == levelBuffers.descriptor.samplesPerBucket,
                  sourceLevel.totalBucketCount == levelBuffers.descriptor.bucketCapacity,
                  sourceLevel.stableSignature == levelBuffers.descriptor.stableSignature
            else {
                return false
            }

            let newCompletedBucketCount = min(
                sourceLevel.availableBucketCount,
                levelBuffers.descriptor.bucketCapacity
            )
            let currentCompletedBucketCount = levelBuffers.completedBucketCount

            guard newCompletedBucketCount >= currentCompletedBucketCount else {
                return false
            }

            guard newCompletedBucketCount > currentCompletedBucketCount else {
                continue
            }

            let deltaCount = newCompletedBucketCount - currentCompletedBucketCount
            write(
                amplitudes: sourceLevel.minAmplitudes,
                startIndex: currentCompletedBucketCount,
                count: deltaCount,
                to: levelBuffers.minBuffer
            )
            write(
                amplitudes: sourceLevel.maxAmplitudes,
                startIndex: currentCompletedBucketCount,
                count: deltaCount,
                to: levelBuffers.maxBuffer
            )
            levelBuffers.completedBucketCount = newCompletedBucketCount
        }

        return true
    }

    private func selectLevel(for drawableWidth: CGFloat, source: WaveformMetalSharedResource) -> WaveformMetalSharedLevelBuffers? {
        let availableLevels = source.levels.filter { $0.completedBucketCount > 0 }
        guard !availableLevels.isEmpty else {
            return nil
        }

        let targetBucketCount = max(1, Int(drawableWidth.rounded(.up)))
        let requestedSampleCount = max(1, Int((windowDuration * source.descriptor.sampleRate).rounded(.up)))

        var candidate = availableLevels[0]

        for level in availableLevels {
            let bucketsInWindow = Int(
                ceil(
                    Double(requestedSampleCount) /
                        Double(max(1, level.descriptor.samplesPerBucket))
                )
            )
            if bucketsInWindow >= targetBucketCount {
                candidate = level
            } else {
                break
            }
        }

        return candidate
    }

    private func write(
        amplitudes: [Float],
        startIndex: Int,
        count: Int,
        to buffer: MTLBuffer
    ) {
        guard count > 0 else {
            return
        }

        let clampedStartIndex = max(0, startIndex)
        let clampedCount = max(
            0,
            min(count, amplitudes.count - clampedStartIndex)
        )
        guard clampedCount > 0 else {
            return
        }

        let byteOffset = clampedStartIndex * MemoryLayout<Float>.stride
        let byteCount = clampedCount * MemoryLayout<Float>.stride

        amplitudes.withUnsafeBufferPointer { pointer in
            guard let baseAddress = pointer.baseAddress else {
                return
            }

            memcpy(
                buffer.contents().advanced(by: byteOffset),
                baseAddress.advanced(by: clampedStartIndex),
                byteCount
            )
        }
    }

    private func reportRuntimeFailure() {
        guard !hasRuntimeFailure else {
            return
        }

        hasRuntimeFailure = true
        coordinator.recordRendererFailure()
        onRuntimeFailure?()
    }

    private func resolveViewportUniforms() {
        let safeDuration = max(0.001, viewportState.windowDuration)
        windowDuration = safeDuration

        guard let source = gpuResource, source.descriptor.duration > 0 else {
            uniforms = WaveformFragmentUniforms(
                windowStartNormalized: 0,
                windowLengthNormalized: 1,
                amplitudeGain: max(0.1, viewportState.amplitudeGain),
                bucketCounts: SIMD2<UInt32>(0, 0),
                color: viewportState.color,
                viewportPixelWidth: max(1, Float(drawablePixelWidth.rounded(.up)))
            )
            return
        }

        let normalizedStart = Float(viewportState.windowStartTime / source.descriptor.duration)
        let normalizedLength = max(0.0001, Float(safeDuration / source.descriptor.duration))
        let viewportPixelWidth = max(1, Float(drawablePixelWidth.rounded(.up)))
        let pixelStep = max(normalizedLength / viewportPixelWidth, 0.0000001)
        let snappedStart = floor(normalizedStart / pixelStep) * pixelStep

        uniforms = WaveformFragmentUniforms(
            windowStartNormalized: snappedStart,
            windowLengthNormalized: normalizedLength,
            amplitudeGain: max(0.1, viewportState.amplitudeGain),
            bucketCounts: uniforms.bucketCounts,
            color: viewportState.color,
            viewportPixelWidth: viewportPixelWidth
        )
    }
}

#if os(macOS)
private typealias PlatformRepresentable = NSViewRepresentable
#else
private typealias PlatformRepresentable = UIViewRepresentable
#endif

struct WaveformMetalView: PlatformRepresentable {
    static let isRendererAvailable: Bool = {
        guard let device = MTLCreateSystemDefaultDevice() else {
            return false
        }

        return WaveformMetalRenderer(
            device: device,
            coordinator: .shared,
            deckID: .deckA
        ) != nil
    }()

    var deckID: DeckID
    var coordinator: WaveformRenderCoordinator
    var source: WaveformMetalRenderSource?
    var windowStartTime: TimeInterval
    var windowDuration: TimeInterval
    var amplitudeGain: Float
    var color: Color
    var isActive: Bool
    var onRuntimeFailure: () -> Void

    final class Coordinator {
        let renderer: WaveformMetalRenderer?
        var didEmitRuntimeFailure: Bool

        init(renderer: WaveformMetalRenderer?, didEmitRuntimeFailure: Bool = false) {
            self.renderer = renderer
            self.didEmitRuntimeFailure = didEmitRuntimeFailure
        }
    }

    func makeCoordinator() -> Coordinator {
        guard let device = MTLCreateSystemDefaultDevice() else {
            return Coordinator(renderer: nil)
        }

        let renderer = WaveformMetalRenderer(
            device: device,
            coordinator: coordinator,
            deckID: deckID
        )
        return Coordinator(renderer: renderer)
    }

#if os(macOS)
    func makeNSView(context: Context) -> MTKView {
        makeMetalView(context: context)
    }

    func updateNSView(_ view: MTKView, context: Context) {
        updateMetalView(view, context: context)
    }
#else
    func makeUIView(context: Context) -> MTKView {
        makeMetalView(context: context)
    }

    func updateUIView(_ view: MTKView, context: Context) {
        updateMetalView(view, context: context)
    }
#endif

    private func makeMetalView(context: Context) -> MTKView {
        let device = context.coordinator.renderer?.metalDevice
        let view = MTKView(frame: .zero, device: device)
        view.delegate = context.coordinator.renderer
        view.enableSetNeedsDisplay = true
        view.isPaused = true
        view.framebufferOnly = true
        view.isOpaque = false
        view.clearColor = MTLClearColorMake(0, 0, 0, 0)
        view.preferredFramesPerSecond = 60
        return view
    }

    private func updateMetalView(_ view: MTKView, context: Context) {
        guard let renderer = context.coordinator.renderer else {
            if !context.coordinator.didEmitRuntimeFailure {
                context.coordinator.didEmitRuntimeFailure = true
                onRuntimeFailure()
            }
            return
        }

        renderer.onRuntimeFailure = {
            guard !context.coordinator.didEmitRuntimeFailure else {
                return
            }

            context.coordinator.didEmitRuntimeFailure = true
            onRuntimeFailure()
        }
        renderer.onNeedsDisplay = { [weak view] in
            view?.setNeedsDisplay()
        }

        let shouldRender = isActive && coordinator.shouldRender(deckID: deckID)
        renderer.setActive(shouldRender)
        renderer.setSource(source)
        renderer.updateViewport(
            windowStartTime: windowStartTime,
            windowDuration: windowDuration,
            amplitudeGain: amplitudeGain,
            color: color.rgbaSIMD
        )

        view.setNeedsDisplay()
    }
}

struct WaveformRenderView: View {
    var deckID: DeckID
    var coordinator: WaveformRenderCoordinator
    var source: WaveformMetalRenderSource?
    var windowStartTime: TimeInterval
    var windowDuration: TimeInterval
    var amplitudeGain: Float
    var color: Color
    var isActive: Bool

    @State private var didEncounterRendererFailure: Bool = false

    private var shouldShowRendererError: Bool {
        !WaveformMetalView.isRendererAvailable || didEncounterRendererFailure
    }

    var body: some View {
        Group {
            if shouldShowRendererError {
                WaveformRendererUnavailableView()
            } else {
                WaveformMetalView(
                    deckID: deckID,
                    coordinator: coordinator,
                    source: source,
                    windowStartTime: windowStartTime,
                    windowDuration: windowDuration,
                    amplitudeGain: amplitudeGain,
                    color: color,
                    isActive: isActive,
                    onRuntimeFailure: {
                        didEncounterRendererFailure = true
                    }
                )
            }
        }
        .onChange(of: source?.cacheKey ?? "") { _, _ in
            if WaveformMetalView.isRendererAvailable {
                didEncounterRendererFailure = false
            }
        }
    }
}

private struct WaveformRendererUnavailableView: View {
    var body: some View {
        ZStack {
            Color.clear

            Text("Waveform unavailable.")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(8)
                .accessibilityLabel("Waveform unavailable")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private extension Color {
    var rgbaSIMD: SIMD4<Float> {
#if canImport(UIKit)
        let uiColor = UIColor(self)
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        uiColor.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return SIMD4(Float(red), Float(green), Float(blue), Float(alpha))
#elseif canImport(AppKit)
        let nsColor = NSColor(self).usingColorSpace(.deviceRGB) ?? .white
        return SIMD4(
            Float(nsColor.redComponent),
            Float(nsColor.greenComponent),
            Float(nsColor.blueComponent),
            Float(nsColor.alphaComponent)
        )
#else
        return SIMD4(1, 1, 1, 1)
#endif
    }
}
