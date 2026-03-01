import Foundation

struct PositionScratchController: Sendable {
    struct Configuration: Sendable {
        var maxScratchRate: Double
        var proportionalGain: Double
        var derivativeGain: Double
        var iirFilterFactor: Double
        var idleTimeout: TimeInterval
        var controlSamplingInterval: TimeInterval
        var missingInputHoldWindow: TimeInterval
        var positionDeadband: Double
        var rateDeadband: Double
        var throwThreshold: Double
        var inertiaDecayRate: Double
        var referenceCallbackInterval: TimeInterval
        var longCallbackIntervalMultiplier: Double
        var adaptiveGainFloor: Double
        var adaptiveGainCeiling: Double

        static let `default` = Configuration(
            maxScratchRate: 12.0,
            proportionalGain: 8.0,
            derivativeGain: -4.0,
            iirFilterFactor: 0.5,
            idleTimeout: 0.04,
            controlSamplingInterval: 0.016,
            missingInputHoldWindow: 0.04,
            positionDeadband: 0.000_5,
            rateDeadband: 0.01,
            throwThreshold: 0.15,
            inertiaDecayRate: 8.0,
            referenceCallbackInterval: 1.0 / 60.0,
            longCallbackIntervalMultiplier: 2.0,
            adaptiveGainFloor: 0.45,
            adaptiveGainCeiling: 1.25
        )
    }

    private let configuration: Configuration

    // Public state
    private(set) var isScratching = false
    private(set) var currentRate: Double = 0
    private(set) var wasPlayingBeforeScratch = false
    private var playingReleaseRate: Double = 1

    // Position tracking
    private var targetPosition: Double = 0
    private var actualPosition: Double = 0

    // PD state
    private var previousError: Double = 0

    // IIR filter state
    private var filteredRate: Double = 0

    // Idle detection
    private var elapsedSinceTargetChange: TimeInterval = 0
    private var controlUpdateAccumulator: TimeInterval = 0

    // Release state
    private var isInertiaActive = false
    private var suppressNextRateCalculation = false

    // Adaptive coefficient state
    private var proportionalGain: Double
    private var derivativeGain: Double
    private var iirFilterFactor: Double
    private var hasRenderCadenceOverride = false

    init(configuration: Configuration = .default) {
        self.configuration = configuration
        proportionalGain = configuration.proportionalGain
        derivativeGain = configuration.derivativeGain
        iirFilterFactor = configuration.iirFilterFactor
    }

    mutating func begin(
        wasPlaying: Bool,
        playbackRateWhenPlaying: Double = 1
    ) {
        isScratching = true
        wasPlayingBeforeScratch = wasPlaying
        playingReleaseRate = normalizedPlayingReleaseRate(playbackRateWhenPlaying)
        currentRate = 0
        targetPosition = 0
        actualPosition = 0
        previousError = 0
        filteredRate = 0
        elapsedSinceTargetChange = 0
        controlUpdateAccumulator = 0
        isInertiaActive = false
        suppressNextRateCalculation = false
    }

    mutating func setPlayingReleaseRate(_ rate: Double) {
        playingReleaseRate = normalizedPlayingReleaseRate(rate)
    }

    @discardableResult
    mutating func process(
        scratchTargetOffset targetOffset: Double,
        dt rawDeltaTime: TimeInterval
    ) -> Double {
        let dt = normalizedDeltaTime(rawDeltaTime)
        applyAdaptiveTuningIfNeeded(for: dt)

        if suppressNextRateCalculation {
            suppressNextRateCalculation = false
            previousError = 0
            controlUpdateAccumulator = 0
            actualPosition += currentRate * dt
            return currentRate
        }

        let sanitizedTarget = clampTargetOffset(targetOffset)
        let targetChanged = ScratchTargetContract.hasSignificantChange(
            from: targetPosition,
            to: sanitizedTarget
        )
        let targetStep = targetChanged
            ? (sanitizedTarget - targetPosition)
            : 0
        if targetChanged {
            targetPosition = sanitizedTarget
        }

        if targetChanged {
            elapsedSinceTargetChange = 0
        } else {
            elapsedSinceTargetChange += dt
        }

        actualPosition += currentRate * dt
        controlUpdateAccumulator += dt
        guard controlUpdateAccumulator >= configuration.controlSamplingInterval else {
            return currentRate
        }
        controlUpdateAccumulator = 0

        let shouldHoldForMissingInput = !targetChanged
            && elapsedSinceTargetChange < configuration.missingInputHoldWindow
            && abs(targetStep) < configuration.positionDeadband
        if shouldHoldForMissingInput {
            previousError = targetPosition - actualPosition
            return currentRate
        }

        // 2. Compute position error
        let error = targetPosition - actualPosition

        // 3. Determine derivative term (zero if idle)
        let isIdle = elapsedSinceTargetChange > configuration.idleTimeout

        let derivativeTerm: Double
        if isIdle {
            derivativeTerm = 0
        } else {
            derivativeTerm = error - previousError
        }

        // 4. PD controller tuned for scratch response
        let rawRate = proportionalGain * error
            + derivativeGain * derivativeTerm

        // 5. IIR filter (skip on strong deceleration to avoid overshoot)
        let isStrongDeceleration = (rawRate * filteredRate < 0)
            && (abs(rawRate) < abs(filteredRate))
        if isStrongDeceleration {
            filteredRate = rawRate
        } else {
            let f = iirFilterFactor
            filteredRate = filteredRate * (1 - f) + rawRate * f
        }

        // 6. Clamp
        filteredRate = clampRate(filteredRate)

        if isIdle,
           abs(error) <= configuration.positionDeadband,
           abs(filteredRate) <= configuration.rateDeadband {
            filteredRate = 0
        }

        // 8. Store state
        previousError = error
        currentRate = filteredRate

        return currentRate
    }

    mutating func end() {
        isScratching = false

        if abs(currentRate) >= configuration.throwThreshold {
            isInertiaActive = true
        } else {
            isInertiaActive = false
            currentRate = settledRate
        }
    }

    @discardableResult
    mutating func releaseRate(dt rawDeltaTime: TimeInterval) -> Double {
        guard !isScratching else {
            return currentRate
        }

        suppressNextRateCalculation = false

        guard isInertiaActive else {
            currentRate = settledRate
            return currentRate
        }

        let dt = normalizedDeltaTime(rawDeltaTime)

        // Exponential decay toward settled rate
        let target = settledRate
        let decay = exp(-configuration.inertiaDecayRate * dt)
        currentRate = target + (currentRate - target) * decay

        if abs(currentRate - target) < 0.005 {
            currentRate = target
            isInertiaActive = false
        }

        return currentRate
    }

    mutating func configureRenderCadence(
        frameCount: Int,
        sampleRate: Double
    ) {
        guard frameCount > 0, sampleRate.isFinite, sampleRate > 0 else {
            hasRenderCadenceOverride = false
            applyAdaptiveTuning(for: configuration.referenceCallbackInterval)
            return
        }

        hasRenderCadenceOverride = true
        let callbackInterval = normalizedDeltaTime(Double(frameCount) / sampleRate)
        applyAdaptiveTuning(for: callbackInterval)
    }

    mutating func adoptTransportPosition(
        preservingRate rate: Double? = nil
    ) {
        let adoptedRate = clampRate(rate ?? currentRate)
        currentRate = adoptedRate
        filteredRate = adoptedRate
        targetPosition = actualPosition
        previousError = 0
        elapsedSinceTargetChange = 0
        controlUpdateAccumulator = 0
        suppressNextRateCalculation = true
    }

    var isReleasing: Bool {
        !isScratching && isInertiaActive
    }

    var isScratchAudible: Bool {
        isScratching || isReleasing
    }

    /// The rate the controller converges to after release.
    private var settledRate: Double {
        wasPlayingBeforeScratch ? playingReleaseRate : 0.0
    }

    private func normalizedDeltaTime(_ deltaTime: TimeInterval) -> TimeInterval {
        guard deltaTime.isFinite else {
            return 1 / 60
        }
        return max(1 / 240, min(0.2, deltaTime))
    }

    private func clampRate(_ value: Double) -> Double {
        max(-configuration.maxScratchRate, min(configuration.maxScratchRate, value))
    }

    private func clampTargetOffset(_ value: Double) -> Double {
        ScratchTargetContract.sanitize(value)
    }

    private func normalizedPlayingReleaseRate(_ rate: Double) -> Double {
        guard rate.isFinite else {
            return 1
        }

        return max(0.05, min(4, rate))
    }

    private mutating func applyAdaptiveTuningIfNeeded(for dt: TimeInterval) {
        guard !hasRenderCadenceOverride else { return }
        applyAdaptiveTuning(for: dt)
    }

    private mutating func applyAdaptiveTuning(for callbackInterval: TimeInterval) {
        let ratio = max(
            0.25,
            min(
                4.0,
                callbackInterval / configuration.referenceCallbackInterval
            )
        )
        let gainScale = max(
            configuration.adaptiveGainFloor,
            min(
                configuration.adaptiveGainCeiling,
                1 / sqrt(ratio)
            )
        )

        proportionalGain = configuration.proportionalGain * gainScale
        derivativeGain = configuration.derivativeGain * gainScale

        if ratio > configuration.longCallbackIntervalMultiplier {
            iirFilterFactor = 1
            return
        }

        if ratio > 1 {
            iirFilterFactor = min(
                0.95,
                configuration.iirFilterFactor + ((ratio - 1) * 0.2)
            )
            return
        }

        iirFilterFactor = configuration.iirFilterFactor
    }
}
