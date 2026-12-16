import AVFoundation
import CoreGraphics
import CoreMedia
import CoreText
import Foundation
import QuartzCore
import SubVidCore

public enum VideoExportFormat: String, CaseIterable, Identifiable, Sendable {
    case mp4
    case mov

    public var id: String { rawValue }
    public var fileExtension: String { rawValue }

    public var displayName: String {
        switch self {
        case .mp4: return "MP4 (H.264)"
        case .mov: return "QuickTime Movie"
        }
    }

    public var avFileType: AVFileType {
        switch self {
        case .mp4: return .mp4
        case .mov: return .mov
        }
    }
}

public struct SubtitleBurnInStyle: Sendable, Equatable {
    public var fontSizeRatio: CGFloat
    public var minFontSize: CGFloat
    public var maxFontSize: CGFloat
    public var maxWidthRatio: CGFloat
    public var bottomMarginRatio: CGFloat
    public var horizontalPadding: CGFloat
    public var verticalPadding: CGFloat
    public var cornerRadius: CGFloat
    public var backgroundOpacity: CGFloat

    public static let `default` = SubtitleBurnInStyle(
        fontSizeRatio: 0.042,
        minFontSize: 18,
        maxFontSize: 56,
        maxWidthRatio: 0.84,
        bottomMarginRatio: 0.065,
        horizontalPadding: 20,
        verticalPadding: 10,
        cornerRadius: 10,
        backgroundOpacity: 0.78
    )

    public init(
        fontSizeRatio: CGFloat,
        minFontSize: CGFloat,
        maxFontSize: CGFloat,
        maxWidthRatio: CGFloat,
        bottomMarginRatio: CGFloat,
        horizontalPadding: CGFloat,
        verticalPadding: CGFloat,
        cornerRadius: CGFloat,
        backgroundOpacity: CGFloat
    ) {
        self.fontSizeRatio = fontSizeRatio
        self.minFontSize = minFontSize
        self.maxFontSize = maxFontSize
        self.maxWidthRatio = maxWidthRatio
        self.bottomMarginRatio = bottomMarginRatio
        self.horizontalPadding = horizontalPadding
        self.verticalPadding = verticalPadding
        self.cornerRadius = cornerRadius
        self.backgroundOpacity = backgroundOpacity
    }
}

public struct SubtitleOverlayKeyframe: Sendable, Equatable {
    public let keyTimes: [Double]
    public let values: [Float]

    public init(keyTimes: [Double], values: [Float]) {
        self.keyTimes = keyTimes
        self.values = values
    }
}

public enum VideoExportError: LocalizedError, Sendable, Equatable {
    case noVideoTrack
    case noValidCues
    case invalidDuration
    case exportSessionUnavailable
    case exportFailed(String)

    public var errorDescription: String? {
        switch self {
        case .noVideoTrack:
            return "Burn-in export requires a video file with a video track."
        case .noValidCues:
            return "Add valid subtitles before exporting video."
        case .invalidDuration:
            return "Could not determine the video duration."
        case .exportSessionUnavailable:
            return "Unable to configure an AVAssetExportSession for this video."
        case .exportFailed(let reason):
            return "Video export failed: \(reason)"
        }
    }
}

public struct VideoExportResult: Sendable, Equatable {
    public let outputURL: URL
    public let elapsedSeconds: Double
    public let cueCount: Int
    public let renderWidth: Int
    public let renderHeight: Int

    public init(
        outputURL: URL,
        elapsedSeconds: Double,
        cueCount: Int,
        renderWidth: Int,
        renderHeight: Int
    ) {
        self.outputURL = outputURL
        self.elapsedSeconds = elapsedSeconds
        self.cueCount = cueCount
        self.renderWidth = renderWidth
        self.renderHeight = renderHeight
    }
}

public enum SubtitleBurnInLayout {
    public static func captionText(for cue: Cue) -> String {
        let speaker = (cue.speaker ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let body = cue.text
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
        return speaker.isEmpty ? body : "\(speaker): \(body)"
    }

    public static func fontSize(
        for renderSize: CGSize,
        style: SubtitleBurnInStyle = .default
    ) -> CGFloat {
        let scaled = renderSize.height * style.fontSizeRatio
        return min(style.maxFontSize, max(style.minFontSize, scaled.rounded()))
    }

    public static func containerFrames(
        for text: String,
        renderSize: CGSize,
        style: SubtitleBurnInStyle = .default
    ) -> (pillFrame: CGRect, textFrame: CGRect) {
        let size = fontSize(for: renderSize, style: style)
        let font = makeFont(size: size)
        let maxTextWidth = max(80, renderSize.width * style.maxWidthRatio - style.horizontalPadding * 2)
        let maxTextHeight = max(size * 1.5, renderSize.height * 0.35)

        let paragraph = makeCenteredParagraphStyle()
        let attributes: [CFString: Any] = [
            kCTFontAttributeName: font,
            kCTParagraphStyleAttributeName: paragraph,
        ]
        let attributed = CFAttributedStringCreate(
            kCFAllocatorDefault,
            text as CFString,
            attributes as CFDictionary
        )!
        let framesetter = CTFramesetterCreateWithAttributedString(attributed)
        var fitRange = CFRange(location: 0, length: 0)
        let measured = CTFramesetterSuggestFrameSizeWithConstraints(
            framesetter,
            CFRange(location: 0, length: 0),
            nil,
            CGSize(width: maxTextWidth, height: maxTextHeight),
            &fitRange
        )

        let textWidth = min(maxTextWidth, ceil(measured.width) + 4)
        let textHeight = max(ceil(size * 1.25), ceil(measured.height) + 4)
        let pillWidth = min(renderSize.width * style.maxWidthRatio, textWidth + style.horizontalPadding * 2)
        let pillHeight = textHeight + style.verticalPadding * 2
        let pillX = ((renderSize.width - pillWidth) / 2).rounded()
        let pillY = (renderSize.height * style.bottomMarginRatio).rounded()

        let pillFrame = CGRect(x: pillX, y: pillY, width: pillWidth, height: pillHeight)
        let textFrame = CGRect(
            x: style.horizontalPadding,
            y: style.verticalPadding,
            width: pillWidth - style.horizontalPadding * 2,
            height: textHeight
        )
        return (pillFrame, textFrame)
    }

    public static func opacityKeyframes(
        startMs: Int,
        endMs: Int,
        totalDurationMs: Int
    ) -> SubtitleOverlayKeyframe? {
        guard totalDurationMs > 0 else { return nil }
        let clampedStart = max(0, min(startMs, totalDurationMs))
        let clampedEnd = max(0, min(endMs, totalDurationMs))
        guard clampedEnd > clampedStart else { return nil }

        let total = Double(totalDurationMs)
        let startFraction = Double(clampedStart) / total
        let endFraction = Double(clampedEnd) / total

        if clampedStart == 0 {
            if clampedEnd >= totalDurationMs {
                return SubtitleOverlayKeyframe(keyTimes: [0.0, 1.0], values: [1.0, 1.0])
            }
            return SubtitleOverlayKeyframe(
                keyTimes: [0.0, endFraction, 1.0],
                values: [1.0, 0.0, 0.0]
            )
        }

        if clampedEnd >= totalDurationMs {
            return SubtitleOverlayKeyframe(
                keyTimes: [0.0, startFraction, 1.0],
                values: [0.0, 1.0, 1.0]
            )
        }

        return SubtitleOverlayKeyframe(
            keyTimes: [0.0, startFraction, endFraction, 1.0],
            values: [0.0, 1.0, 0.0, 0.0]
        )
    }

    fileprivate static func makeFont(size: CGFloat) -> CTFont {
        CTFontCreateUIFontForLanguage(.system, size, nil)
            ?? CTFontCreateWithName("HelveticaNeue-Medium" as CFString, size, nil)
    }

    fileprivate static func makeCenteredParagraphStyle() -> CTParagraphStyle {
        var alignment = CTTextAlignment.center
        var lineBreak = CTLineBreakMode.byWordWrapping
        return withUnsafePointer(to: &alignment) { alignPtr in
            withUnsafePointer(to: &lineBreak) { breakPtr in
                let settings = [
                    CTParagraphStyleSetting(
                        spec: .alignment,
                        valueSize: MemoryLayout<CTTextAlignment>.size,
                        value: alignPtr
                    ),
                    CTParagraphStyleSetting(
                        spec: .lineBreakMode,
                        valueSize: MemoryLayout<CTLineBreakMode>.size,
                        value: breakPtr
                    ),
                ]
                return CTParagraphStyleCreate(settings, settings.count)
            }
        }
    }
}

public actor SubtitleVideoExporter {
    public init() {}

    public func export(
        sourceURL: URL,
        cues: [Cue],
        to destinationURL: URL,
        format: VideoExportFormat = .mp4,
        style: SubtitleBurnInStyle = .default,
        onProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> VideoExportResult {
        let validCues = cues
            .filter(SubtitleCodec.isValidCue)
            .sorted { $0.startMs < $1.startMs }
        guard !validCues.isEmpty else {
            throw VideoExportError.noValidCues
        }

        let asset = AVURLAsset(url: sourceURL)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        guard !videoTracks.isEmpty else {
            throw VideoExportError.noVideoTrack
        }

        let duration = try await asset.load(.duration)
        let durationSeconds = CMTimeGetSeconds(duration)
        guard durationSeconds.isFinite, durationSeconds > 0 else {
            throw VideoExportError.invalidDuration
        }
        let totalDurationMs = max(1, Int((durationSeconds * 1000.0).rounded()))

        let clock = ContinuousClock()
        let startedAt = clock.now

        var compositionConfig = try await AVVideoComposition.Configuration(for: asset)
        let renderSize = compositionConfig.renderSize
        guard renderSize.width > 0, renderSize.height > 0 else {
            throw VideoExportError.noVideoTrack
        }

        compositionConfig.animationTool = Self.makeAnimationTool(
            cues: validCues,
            renderSize: renderSize,
            totalDurationMs: totalDurationMs,
            durationSeconds: durationSeconds,
            style: style
        )
        let videoComposition = AVVideoComposition(configuration: compositionConfig)

        guard let session = AVAssetExportSession(
            asset: asset,
            presetName: AVAssetExportPresetHighestQuality
        ) else {
            throw VideoExportError.exportSessionUnavailable
        }
        session.videoComposition = videoComposition
        session.shouldOptimizeForNetworkUse = true

        if FileManager.default.fileExists(atPath: destinationURL.path) {
            try FileManager.default.removeItem(at: destinationURL)
        }

        let states = session.states(updateInterval: 0.1)
        let progressTask = Task {
            for await state in states {
                if case .exporting(let progress) = state {
                    onProgress?(min(1, max(0, progress.fractionCompleted)))
                }
            }
        }
        defer { progressTask.cancel() }

        do {
            try await session.export(to: destinationURL, as: format.avFileType)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw VideoExportError.exportFailed(error.localizedDescription)
        }

        onProgress?(1.0)
        let elapsedDuration = clock.now - startedAt
        let elapsed = max(
            0,
            Double(elapsedDuration.components.seconds) + Double(elapsedDuration.components.attoseconds) / 1e18
        )

        return VideoExportResult(
            outputURL: destinationURL,
            elapsedSeconds: elapsed,
            cueCount: validCues.count,
            renderWidth: Int(renderSize.width.rounded()),
            renderHeight: Int(renderSize.height.rounded())
        )
    }

    private static func makeAnimationTool(
        cues: [Cue],
        renderSize: CGSize,
        totalDurationMs: Int,
        durationSeconds: Double,
        style: SubtitleBurnInStyle
    ) -> AVVideoCompositionCoreAnimationTool {
        let bounds = CGRect(origin: .zero, size: renderSize)

        let videoLayer = CALayer()
        videoLayer.frame = bounds

        let overlayLayer = CALayer()
        overlayLayer.frame = bounds

        let fontSize = SubtitleBurnInLayout.fontSize(for: renderSize, style: style)
        let font = SubtitleBurnInLayout.makeFont(size: fontSize)
        let paragraph = SubtitleBurnInLayout.makeCenteredParagraphStyle()
        let bgColor = CGColor(red: 0, green: 0, blue: 0, alpha: style.backgroundOpacity)
        let borderColor = CGColor(red: 1, green: 1, blue: 1, alpha: 0.2)
        let textColor = CGColor(red: 1, green: 1, blue: 1, alpha: 1)

        for cue in cues {
            let caption = SubtitleBurnInLayout.captionText(for: cue)
            guard !caption.isEmpty,
                  let keyframes = SubtitleBurnInLayout.opacityKeyframes(
                      startMs: cue.startMs,
                      endMs: cue.endMs,
                      totalDurationMs: totalDurationMs
                  )
            else {
                continue
            }

            let frames = SubtitleBurnInLayout.containerFrames(
                for: caption,
                renderSize: renderSize,
                style: style
            )

            let pillLayer = CALayer()
            pillLayer.frame = frames.pillFrame
            pillLayer.backgroundColor = bgColor
            pillLayer.borderColor = borderColor
            pillLayer.borderWidth = 1
            pillLayer.cornerRadius = style.cornerRadius
            pillLayer.opacity = 0

            let textLayer = CATextLayer()
            textLayer.frame = frames.textFrame
            textLayer.contentsScale = 2.0
            textLayer.isWrapped = true
            textLayer.alignmentMode = .center
            let attributes: [CFString: Any] = [
                kCTFontAttributeName: font,
                kCTForegroundColorAttributeName: textColor,
                kCTParagraphStyleAttributeName: paragraph,
            ]
            textLayer.string = CFAttributedStringCreate(
                kCFAllocatorDefault,
                caption as CFString,
                attributes as CFDictionary
            )

            pillLayer.addSublayer(textLayer)

            let animation = CAKeyframeAnimation(keyPath: "opacity")
            animation.values = keyframes.values
            animation.keyTimes = keyframes.keyTimes.map { NSNumber(value: $0) }
            animation.calculationMode = .discrete
            animation.beginTime = AVCoreAnimationBeginTimeAtZero
            animation.duration = durationSeconds
            animation.fillMode = .both
            animation.isRemovedOnCompletion = false
            pillLayer.add(animation, forKey: "subtitleVisibility")

            overlayLayer.addSublayer(pillLayer)
        }

        let parentLayer = CALayer()
        parentLayer.frame = bounds
        parentLayer.addSublayer(videoLayer)
        parentLayer.addSublayer(overlayLayer)

        let toolConfig = AVVideoCompositionCoreAnimationTool.Configuration(
            postProcessingAsVideoLayer: videoLayer,
            containingLayer: parentLayer
        )
        return AVVideoCompositionCoreAnimationTool(configuration: toolConfig)
    }
}
