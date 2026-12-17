#if os(iOS)
import Flutter
import UIKit
#elseif os(macOS)
import Cocoa
import FlutterMacOS
#endif
import AVFoundation
#if canImport(audio_decoder_native)
import audio_decoder_native
#endif

public class AudioDecoderPlugin: NSObject, FlutterPlugin, FlutterStreamHandler {
    /// Sink of the "audio_decoder/progress" event channel; only touched on
    /// the main thread.
    fileprivate var progressSink: FlutterEventSink?

    /// Ids of calls that Dart asked to cancel and that have not stopped yet.
    private var cancelledIds = Set<Int>()
    private let cancelLock = NSLock()

    /// Whether Dart cancelled the call with [id]; forgets the id.
    fileprivate func takeCancel(_ id: Int) -> Bool {
        cancelLock.lock()
        defer { cancelLock.unlock() }
        return cancelledIds.remove(id) != nil
    }

    /// The error for a failed call: CANCELLED when it was cancelled, [code]
    /// otherwise.
    private func flutterError(_ error: Error, code: String) -> FlutterError {
        if error is CancelledError {
            return FlutterError(code: "CANCELLED", message: "Cancelled", details: nil)
        }
        return FlutterError(code: code, message: error.localizedDescription, details: nil)
    }


    /// Standard RIFF/WAV header size in bytes (no extra chunks).
    private static let wavHeaderSize = 44
    /// Maximum PCM data size for a valid WAV file (~4 GB).
    private static let maxWavDataSize: Int64 = 0xFFFF_FFFF - 36
    /// Frames per chunk read from the native MP3 decoder.
    private static let nativeChunkFrames = 8192

    /// Whether MP3 is decoded with dr_mp3 instead of AVFoundation. Only the
    /// integration tests and the benchmark turn it off (method channel call
    /// "setNativeMp3Enabled").
    private static var nativeMp3Enabled = true

    public static func register(with registrar: FlutterPluginRegistrar) {
        #if os(iOS)
        let messenger = registrar.messenger()
        #elseif os(macOS)
        let messenger = registrar.messenger
        #endif
        let channel = FlutterMethodChannel(
            name: "audio_decoder",
            binaryMessenger: messenger
        )
        let instance = AudioDecoderPlugin()
        registrar.addMethodCallDelegate(instance, channel: channel)
        let progressChannel = FlutterEventChannel(name: "audio_decoder/progress", binaryMessenger: messenger)
        progressChannel.setStreamHandler(instance)
    }

    public func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
        progressSink = events
        return nil
    }

    public func onCancel(withArguments arguments: Any?) -> FlutterError? {
        progressSink = nil
        return nil
    }

    /// Progress reporter for the call, from its "progressId" argument.
    private func progress(of call: FlutterMethodCall) -> ProgressReporter? {
        guard let args = call.arguments as? [String: Any], let id = args["progressId"] as? Int else { return nil }
        return ProgressReporter(id: id, plugin: self)
    }

    public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        switch call.method {
        case "cancel":
            if let args = call.arguments as? [String: Any], let id = args["progressId"] as? Int {
                cancelLock.lock()
                cancelledIds.insert(id)
                cancelLock.unlock()
            }
            result(nil)
        case "setNativeMp3Enabled":
            // Not part of the Dart API: lets the tests and the benchmark
            // compare the native MP3 decoder with AVFoundation.
            let args = call.arguments as? [String: Any]
            AudioDecoderPlugin.nativeMp3Enabled = args?["enabled"] as? Bool ?? true
            result(true)
        case "convertToWav":
            guard let args = call.arguments as? [String: Any],
                  let inputPath = args["inputPath"] as? String,
                  let outputPath = args["outputPath"] as? String else {
                result(FlutterError(
                    code: "INVALID_ARGUMENTS",
                    message: "inputPath and outputPath are required",
                    details: nil
                ))
                return
            }
            let sampleRate = args["sampleRate"] as? Int
            let channels = args["channels"] as? Int
            let bitDepth = args["bitDepth"] as? Int
            convertToWav(inputPath: inputPath, outputPath: outputPath, sampleRate: sampleRate, channels: channels, bitDepth: bitDepth, progress: progress(of: call), result: result)
        case "convertToM4a":
            guard let args = call.arguments as? [String: Any],
                  let inputPath = args["inputPath"] as? String,
                  let outputPath = args["outputPath"] as? String else {
                result(FlutterError(
                    code: "INVALID_ARGUMENTS",
                    message: "inputPath and outputPath are required",
                    details: nil
                ))
                return
            }
            convertToM4a(inputPath: inputPath, outputPath: outputPath, options: M4aOptions(args), progress: progress(of: call), result: result)
        case "getAudioInfo":
            guard let args = call.arguments as? [String: String],
                  let path = args["path"] else {
                result(FlutterError(
                    code: "INVALID_ARGUMENTS",
                    message: "path is required",
                    details: nil
                ))
                return
            }
            getAudioInfo(path: path, result: result)
        case "trimAudio":
            guard let args = call.arguments as? [String: Any],
                  let inputPath = args["inputPath"] as? String,
                  let outputPath = args["outputPath"] as? String,
                  let startMs = args["startMs"] as? Int,
                  let endMs = args["endMs"] as? Int else {
                result(FlutterError(
                    code: "INVALID_ARGUMENTS",
                    message: "inputPath, outputPath, startMs and endMs are required",
                    details: nil
                ))
                return
            }
            trimAudio(inputPath: inputPath, outputPath: outputPath, startMs: startMs, endMs: endMs, progress: progress(of: call), result: result)
        case "getWaveform":
            guard let args = call.arguments as? [String: Any],
                  let path = args["path"] as? String,
                  let numberOfSamples = args["numberOfSamples"] as? Int else {
                result(FlutterError(
                    code: "INVALID_ARGUMENTS",
                    message: "path and numberOfSamples are required",
                    details: nil
                ))
                return
            }
            let normalization = args["normalization"] as? String ?? "perFile"
            getWaveform(path: path, numberOfSamples: numberOfSamples, normalization: normalization, progress: progress(of: call), result: result)
        case "convertToWavBytes":
            guard let args = call.arguments as? [String: Any],
                  let inputData = args["inputData"] as? FlutterStandardTypedData,
                  let formatHint = args["formatHint"] as? String else {
                result(FlutterError(code: "INVALID_ARGUMENTS", message: "inputData and formatHint are required", details: nil))
                return
            }
            let sampleRate = args["sampleRate"] as? Int
            let channels = args["channels"] as? Int
            let bitDepth = args["bitDepth"] as? Int
            let includeHeader = args["includeHeader"] as? Bool ?? true
            convertToWavBytes(inputData: inputData, formatHint: formatHint, sampleRate: sampleRate, channels: channels, bitDepth: bitDepth, includeHeader: includeHeader, progress: progress(of: call), result: result)
        case "convertToM4aBytes":
            guard let args = call.arguments as? [String: Any],
                  let inputData = args["inputData"] as? FlutterStandardTypedData,
                  let formatHint = args["formatHint"] as? String else {
                result(FlutterError(code: "INVALID_ARGUMENTS", message: "inputData and formatHint are required", details: nil))
                return
            }
            convertToM4aBytes(inputData: inputData, formatHint: formatHint, options: M4aOptions(args), progress: progress(of: call), result: result)
        case "getAudioInfoBytes":
            guard let args = call.arguments as? [String: Any],
                  let inputData = args["inputData"] as? FlutterStandardTypedData,
                  let formatHint = args["formatHint"] as? String else {
                result(FlutterError(code: "INVALID_ARGUMENTS", message: "inputData and formatHint are required", details: nil))
                return
            }
            getAudioInfoBytes(inputData: inputData, formatHint: formatHint, result: result)
        case "trimAudioBytes":
            guard let args = call.arguments as? [String: Any],
                  let inputData = args["inputData"] as? FlutterStandardTypedData,
                  let formatHint = args["formatHint"] as? String,
                  let startMs = args["startMs"] as? Int,
                  let endMs = args["endMs"] as? Int else {
                result(FlutterError(code: "INVALID_ARGUMENTS", message: "inputData, formatHint, startMs and endMs are required", details: nil))
                return
            }
            let outputFormat = args["outputFormat"] as? String ?? "wav"
            trimAudioBytes(inputData: inputData, formatHint: formatHint, startMs: startMs, endMs: endMs, outputFormat: outputFormat, progress: progress(of: call), result: result)
        case "getWaveformBytes":
            guard let args = call.arguments as? [String: Any],
                  let inputData = args["inputData"] as? FlutterStandardTypedData,
                  let formatHint = args["formatHint"] as? String,
                  let numberOfSamples = args["numberOfSamples"] as? Int else {
                result(FlutterError(code: "INVALID_ARGUMENTS", message: "inputData, formatHint and numberOfSamples are required", details: nil))
                return
            }
            let normalization = args["normalization"] as? String ?? "perFile"
            getWaveformBytes(inputData: inputData, formatHint: formatHint, numberOfSamples: numberOfSamples, normalization: normalization, progress: progress(of: call), result: result)
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    // MARK: - Convert to WAV

    private func convertToWav(inputPath: String, outputPath: String, sampleRate: Int?, channels: Int?, bitDepth: Int?, progress: ProgressReporter?, result: @escaping FlutterResult) {
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try self.performConversion(inputPath: inputPath, outputPath: outputPath, targetSampleRate: sampleRate, targetChannels: channels, targetBitDepth: bitDepth, progress: progress)
                DispatchQueue.main.async {
                    result(outputPath)
                }
            } catch {
                DispatchQueue.main.async {
                    result(self.flutterError(error, code: "CONVERSION_ERROR"))
                }
            }
        }
    }

    private func performConversion(inputPath: String, outputPath: String, targetSampleRate: Int? = nil, targetChannels: Int? = nil, targetBitDepth: Int? = nil, progress: ProgressReporter? = nil) throws {
        let inputURL = URL(fileURLWithPath: inputPath)
        let outputURL = URL(fileURLWithPath: outputPath)

        let fm = FileManager.default
        if fm.fileExists(atPath: outputPath) {
            try fm.removeItem(at: outputURL)
        }

        let asset = AVURLAsset(url: inputURL)

        if let mp3 = openNativeMp3(path: inputPath, asset: asset) {
            defer { adn_mp3_close(mp3) }
            try writeNativeMp3Wav(
                mp3, outputURL: outputURL,
                sampleRate: targetSampleRate, channels: targetChannels, bitsPerSample: targetBitDepth ?? 16,
                frameRange: nil, overflowCode: 7, createFileFailedCode: 6,
                progress: progress, expectedSeconds: CMTimeGetSeconds(asset.duration))
            return
        }

        guard let assetReader = try? AVAssetReader(asset: asset) else {
            throw NSError(domain: "AudioDecoder", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "Cannot create AVAssetReader for \(inputPath)"])
        }

        guard let audioTrack = asset.tracks(withMediaType: .audio).first else {
            throw NSError(domain: "AudioDecoder", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "No audio track found in \(inputPath)"])
        }

        let bitsPerSample = targetBitDepth ?? 16

        var outputSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: bitsPerSample,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        if let sr = targetSampleRate {
            outputSettings[AVSampleRateKey] = sr
        }
        if let ch = targetChannels {
            outputSettings[AVNumberOfChannelsKey] = ch
        }

        let trackOutput = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: outputSettings)
        trackOutput.alwaysCopiesSampleData = false
        assetReader.add(trackOutput)

        guard let formatDesc = audioTrack.formatDescriptions.first else {
            throw NSError(domain: "AudioDecoder", code: 5,
                          userInfo: [NSLocalizedDescriptionKey: "No format description available"])
        }

        let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(
            formatDesc as! CMAudioFormatDescription
        )!.pointee

        let sampleRate = targetSampleRate ?? Int(asbd.mSampleRate)
        let channels = targetChannels ?? Int(asbd.mChannelsPerFrame)

        guard assetReader.startReading() else {
            throw NSError(domain: "AudioDecoder", code: 3,
                          userInfo: [NSLocalizedDescriptionKey:
                                        "AVAssetReader failed to start: \(assetReader.error?.localizedDescription ?? "unknown")"])
        }

        try streamPcmToWav(
            assetReader: assetReader, trackOutput: trackOutput,
            outputURL: outputURL, sampleRate: sampleRate, channels: channels,
            bitsPerSample: bitsPerSample,
            readerFailedCode: 4, overflowCode: 7, createFileFailedCode: 6,
            progress: progress, timeRange: CMTimeRange(start: .zero, duration: asset.duration))
    }

    // MARK: - Convert to M4A

    private func convertToM4a(inputPath: String, outputPath: String, options: M4aOptions, progress: ProgressReporter?, result: @escaping FlutterResult) {
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try self.performM4aConversion(inputPath: inputPath, outputPath: outputPath, options: options, progress: progress)
                DispatchQueue.main.async {
                    result(outputPath)
                }
            } catch {
                DispatchQueue.main.async {
                    result(self.flutterError(error, code: "CONVERSION_ERROR"))
                }
            }
        }
    }

    private func performM4aConversion(inputPath: String, outputPath: String, options: M4aOptions, progress: ProgressReporter?) throws {
        let asset = AVURLAsset(url: URL(fileURLWithPath: inputPath))
        try encodeM4a(
            asset: asset, outputURL: URL(fileURLWithPath: outputPath),
            timeRange: CMTimeRange(start: .zero, duration: asset.duration),
            options: options, progress: progress, errorCode: 10)
    }

    /// Decodes [timeRange] of [asset] with AVAssetReader and encodes it to
    /// AAC-LC in an M4A file with AVAssetWriter.
    ///
    /// Unlike AVAssetExportSession, this lets the caller choose the sample
    /// rate, channel count and bit rate. Errors use codes from [errorCode]
    /// up to [errorCode] + 5.
    private func encodeM4a(
        asset: AVURLAsset,
        outputURL: URL,
        timeRange: CMTimeRange,
        options: M4aOptions,
        progress: ProgressReporter?,
        errorCode: Int
    ) throws {
        func failure(_ offset: Int, _ message: String) -> NSError {
            NSError(domain: "AudioDecoder", code: errorCode + offset,
                    userInfo: [NSLocalizedDescriptionKey: message])
        }

        let fm = FileManager.default
        if fm.fileExists(atPath: outputURL.path) {
            try fm.removeItem(at: outputURL)
        }

        guard let audioTrack = asset.tracks(withMediaType: .audio).first,
              let formatDesc = audioTrack.formatDescriptions.first else {
            throw failure(0, "No audio track found in \(asset.url.path)")
        }
        let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(
            formatDesc as! CMAudioFormatDescription
        )!.pointee
        // Without settings, keep the source's format as far as AAC-LC allows,
        // like the AVAssetExportSession preset that 0.9.2 and earlier used.
        let sampleRate = options.sampleRate ?? min(Int(asbd.mSampleRate), 48_000)
        let channels = options.channels ?? min(Int(asbd.mChannelsPerFrame), 2)

        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = timeRange
        let readerSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: channels,
        ]
        let readerOutput = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: readerSettings)
        readerOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(readerOutput) else {
            throw failure(1, "Cannot decode to \(sampleRate) Hz, \(channels) channels")
        }
        reader.add(readerOutput)

        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .m4a)
        let writerSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: channels,
            AVEncoderBitRateKey: options.bitRate,
        ]
        guard writer.canApply(outputSettings: writerSettings, forMediaType: .audio) else {
            throw failure(2, "AAC encoding does not support \(sampleRate) Hz, \(channels) channels at \(options.bitRate) bit/s")
        }
        let writerInput = AVAssetWriterInput(mediaType: .audio, outputSettings: writerSettings)
        writerInput.expectsMediaDataInRealTime = false
        guard writer.canAdd(writerInput) else {
            throw failure(2, "AAC encoding does not support \(sampleRate) Hz, \(channels) channels at \(options.bitRate) bit/s")
        }
        writer.add(writerInput)

        var success = false
        defer {
            if !success {
                reader.cancelReading()
                try? fm.removeItem(at: outputURL)
            }
        }

        guard reader.startReading() else {
            throw failure(3, "AVAssetReader failed to start: \(reader.error?.localizedDescription ?? "unknown")")
        }
        guard writer.startWriting() else {
            throw failure(4, "AVAssetWriter failed to start: \(writer.error?.localizedDescription ?? "unknown")")
        }
        // Output starts at zero, also for a trim that starts later.
        writer.startSession(atSourceTime: timeRange.start)

        let expectedSeconds = CMTimeGetSeconds(timeRange.duration)
        let done = DispatchSemaphore(value: 0)
        let queue = DispatchQueue(label: "audio_decoder.m4a")
        var cancelled = false
        writerInput.requestMediaDataWhenReady(on: queue) {
            while writerInput.isReadyForMoreMediaData {
                if progress?.isCancelled == true {
                    cancelled = true
                    reader.cancelReading()
                    writerInput.markAsFinished()
                    done.signal()
                    return
                }
                guard let buffer = readerOutput.copyNextSampleBuffer() else {
                    writerInput.markAsFinished()
                    done.signal()
                    return
                }
                if expectedSeconds > 0 {
                    let end = CMTimeAdd(CMSampleBufferGetPresentationTimeStamp(buffer), CMSampleBufferGetDuration(buffer))
                    progress?.report(CMTimeGetSeconds(CMTimeSubtract(end, timeRange.start)) / expectedSeconds)
                }
                if !writerInput.append(buffer) {
                    reader.cancelReading()
                    writerInput.markAsFinished()
                    done.signal()
                    return
                }
            }
        }
        done.wait()

        if cancelled {
            writer.cancelWriting()
            throw CancelledError()
        }
        if reader.status == .failed {
            writer.cancelWriting()
            throw failure(5, "AVAssetReader failed: \(reader.error?.localizedDescription ?? "unknown")")
        }
        if writer.status == .failed {
            throw failure(5, "AVAssetWriter failed: \(writer.error?.localizedDescription ?? "unknown")")
        }
        let finished = DispatchSemaphore(value: 0)
        writer.finishWriting { finished.signal() }
        finished.wait()
        if writer.status != .completed {
            throw failure(5, "AVAssetWriter failed: \(writer.error?.localizedDescription ?? "unknown")")
        }
        success = true
    }

    // MARK: - Get Audio Info

    private func getAudioInfo(path: String, result: @escaping FlutterResult) {
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let info = try self.performGetAudioInfo(path: path)
                DispatchQueue.main.async {
                    result(info)
                }
            } catch {
                DispatchQueue.main.async {
                    result(self.flutterError(error, code: "INFO_ERROR"))
                }
            }
        }
    }

    private func performGetAudioInfo(path: String) throws -> [String: Any] {
        let url = URL(fileURLWithPath: path)
        let asset = AVURLAsset(url: url)

        let durationMs = Int(CMTimeGetSeconds(asset.duration) * 1000)

        guard let audioTrack = asset.tracks(withMediaType: .audio).first else {
            throw NSError(domain: "AudioDecoder", code: 20,
                          userInfo: [NSLocalizedDescriptionKey: "No audio track found in \(path)"])
        }

        guard let formatDesc = audioTrack.formatDescriptions.first else {
            throw NSError(domain: "AudioDecoder", code: 21,
                          userInfo: [NSLocalizedDescriptionKey: "No format description available"])
        }

        let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(
            formatDesc as! CMAudioFormatDescription
        )!.pointee

        let sampleRate = Int(asbd.mSampleRate)
        let channels = Int(asbd.mChannelsPerFrame)
        let bitRate = Int(audioTrack.estimatedDataRate)

        let formatID = asbd.mFormatID
        let format = formatIDToString(formatID)

        return [
            "durationMs": durationMs,
            "sampleRate": sampleRate,
            "channels": channels,
            "bitRate": bitRate,
            "format": format,
        ]
    }

    private func formatIDToString(_ formatID: AudioFormatID) -> String {
        switch formatID {
        case kAudioFormatLinearPCM: return "pcm"
        case kAudioFormatMPEG4AAC: return "aac"
        case kAudioFormatMPEGLayer3: return "mp3"
        case kAudioFormatAppleLossless: return "alac"
        case kAudioFormatFLAC: return "flac"
        case kAudioFormatOpus: return "opus"
        case kAudioFormatAMR: return "amr"
        default:
            let bytes = withUnsafeBytes(of: formatID.bigEndian) { Array($0) }
            if let s = String(bytes: bytes, encoding: .ascii) {
                return s.trimmingCharacters(in: .whitespaces).lowercased()
            }
            return "unknown"
        }
    }

    // MARK: - Trim Audio

    private func trimAudio(inputPath: String, outputPath: String, startMs: Int, endMs: Int, progress: ProgressReporter?, result: @escaping FlutterResult) {
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try self.performTrimAudio(inputPath: inputPath, outputPath: outputPath, startMs: startMs, endMs: endMs, progress: progress)
                DispatchQueue.main.async {
                    result(outputPath)
                }
            } catch {
                DispatchQueue.main.async {
                    result(self.flutterError(error, code: "TRIM_ERROR"))
                }
            }
        }
    }

    private func performTrimAudio(inputPath: String, outputPath: String, startMs: Int, endMs: Int, progress: ProgressReporter? = nil) throws {
        let inputURL = URL(fileURLWithPath: inputPath)
        let outputURL = URL(fileURLWithPath: outputPath)
        let outputExt = outputURL.pathExtension.lowercased()

        let fm = FileManager.default
        if fm.fileExists(atPath: outputPath) {
            try fm.removeItem(at: outputURL)
        }

        let asset = AVURLAsset(url: inputURL)
        let startTime = CMTime(value: CMTimeValue(startMs), timescale: 1000)
        let endTime = CMTime(value: CMTimeValue(endMs), timescale: 1000)
        let timeRange = CMTimeRange(start: startTime, end: endTime)

        // The part of the range that lies inside the audio, for progress.
        let clampedRange = CMTimeRangeGetIntersection(timeRange, otherRange: CMTimeRange(start: .zero, duration: asset.duration))

        if outputExt == "m4a" {
            try encodeM4a(
                asset: asset, outputURL: outputURL,
                timeRange: clampedRange.isValid && !clampedRange.isEmpty ? clampedRange : timeRange,
                options: M4aOptions(), progress: progress, errorCode: 30)
        } else if let mp3 = openNativeMp3(path: inputPath, asset: asset) {
            defer { adn_mp3_close(mp3) }
            // Cut at the exact sample, like the Android plugin.
            let rate = Int64(adn_mp3_sample_rate(mp3))
            let startFrame = Int64(startMs) * rate / 1000
            let endFrame = Int64(endMs) * rate / 1000
            try writeNativeMp3Wav(
                mp3, outputURL: outputURL,
                sampleRate: nil, channels: nil, bitsPerSample: 16,
                frameRange: startFrame..<max(startFrame, endFrame), overflowCode: 38, createFileFailedCode: 37,
                progress: progress, expectedSeconds: CMTimeGetSeconds(clampedRange.duration))
        } else {
            guard let assetReader = try? AVAssetReader(asset: asset) else {
                throw NSError(domain: "AudioDecoder", code: 32,
                              userInfo: [NSLocalizedDescriptionKey: "Cannot create AVAssetReader"])
            }

            assetReader.timeRange = timeRange

            guard let audioTrack = asset.tracks(withMediaType: .audio).first else {
                throw NSError(domain: "AudioDecoder", code: 33,
                              userInfo: [NSLocalizedDescriptionKey: "No audio track found"])
            }

            let outputSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
            ]

            let trackOutput = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: outputSettings)
            trackOutput.alwaysCopiesSampleData = false
            assetReader.add(trackOutput)

            guard let formatDesc = audioTrack.formatDescriptions.first else {
                throw NSError(domain: "AudioDecoder", code: 36,
                              userInfo: [NSLocalizedDescriptionKey: "No format description available"])
            }

            let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(
                formatDesc as! CMAudioFormatDescription
            )!.pointee

            let sampleRate = Int(asbd.mSampleRate)
            let channels = Int(asbd.mChannelsPerFrame)

            guard assetReader.startReading() else {
                throw NSError(domain: "AudioDecoder", code: 34,
                              userInfo: [NSLocalizedDescriptionKey: "AVAssetReader failed to start"])
            }

            try streamPcmToWav(
                assetReader: assetReader, trackOutput: trackOutput,
                outputURL: outputURL, sampleRate: sampleRate, channels: channels,
                bitsPerSample: 16,
                readerFailedCode: 35, overflowCode: 38, createFileFailedCode: 37,
                progress: progress, timeRange: clampedRange)
        }
    }

    // MARK: - Get Waveform

    private func getWaveform(path: String, numberOfSamples: Int, normalization: String, progress: ProgressReporter?, result: @escaping FlutterResult) {
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let waveform = try self.performGetWaveform(path: path, numberOfSamples: numberOfSamples, normalization: normalization, progress: progress)
                DispatchQueue.main.async {
                    result(waveform)
                }
            } catch {
                DispatchQueue.main.async {
                    result(self.flutterError(error, code: "WAVEFORM_ERROR"))
                }
            }
        }
    }

    private func performGetWaveform(path: String, numberOfSamples: Int, normalization: String = "perFile", progress: ProgressReporter? = nil) throws -> [Double] {
        // Fail fast on an invalid normalization mode before opening the asset
        // and decoding the PCM samples.
        guard normalization == "perFile" || normalization == "absolute" else {
            throw NSError(
                domain: "AudioDecoder", code: 43,
                userInfo: [NSLocalizedDescriptionKey:
                    "Unknown waveform normalization: \(normalization)"]
            )
        }

        let url = URL(fileURLWithPath: path)
        let asset = AVURLAsset(url: url)
        let expectedSeconds = CMTimeGetSeconds(asset.duration)

        if let mp3 = openNativeMp3(path: path, asset: asset) {
            defer { adn_mp3_close(mp3) }
            let accumulator = WaveformAccumulator(numberOfSamples: numberOfSamples)
            let channels = Int(adn_mp3_channels(mp3))
            let expectedFrames = expectedSeconds * Double(adn_mp3_sample_rate(mp3))
            var framesRead = 0.0
            try readNativeMp3(mp3, frameRange: nil) { pcm in
                accumulator.addPcm(pcm)
                framesRead += Double(pcm.count / (2 * channels))
                try progress?.update(expectedFrames > 0 ? framesRead / expectedFrames : 0)
            }
            return accumulator.build(normalization: normalization)
        }

        guard let assetReader = try? AVAssetReader(asset: asset) else {
            throw NSError(domain: "AudioDecoder", code: 40,
                          userInfo: [NSLocalizedDescriptionKey: "Cannot create AVAssetReader"])
        }

        guard let audioTrack = asset.tracks(withMediaType: .audio).first else {
            throw NSError(domain: "AudioDecoder", code: 41,
                          userInfo: [NSLocalizedDescriptionKey: "No audio track found"])
        }

        let outputSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]

        let trackOutput = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: outputSettings)
        trackOutput.alwaysCopiesSampleData = false
        assetReader.add(trackOutput)

        guard assetReader.startReading() else {
            throw NSError(domain: "AudioDecoder", code: 42,
                          userInfo: [NSLocalizedDescriptionKey: "AVAssetReader failed to start"])
        }

        // RMS energy is folded into the accumulator while decoding, so the whole
        // track never has to be held in memory (#49).
        let accumulator = WaveformAccumulator(numberOfSamples: numberOfSamples)
        while let sampleBuffer = trackOutput.copyNextSampleBuffer() {
            try progress?.checkCancelled()
            if expectedSeconds > 0 {
                let end = CMTimeAdd(CMSampleBufferGetPresentationTimeStamp(sampleBuffer), CMSampleBufferGetDuration(sampleBuffer))
                progress?.report(CMTimeGetSeconds(end) / expectedSeconds)
            }
            if let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) {
                let length = CMBlockBufferGetDataLength(blockBuffer)
                var data = Data(count: length)
                _ = data.withUnsafeMutableBytes { ptr in
                    CMBlockBufferCopyDataBytes(blockBuffer, atOffset: 0, dataLength: length,
                                               destination: ptr.baseAddress!)
                }
                data.withUnsafeBytes { rawPtr in
                    accumulator.addPcm(rawPtr)
                }
            }
        }

        return accumulator.build(normalization: normalization)
    }

    // MARK: - Temp file helper

    private func writeTempInput(data: FlutterStandardTypedData, formatHint: String) throws -> URL {
        let tempDir = FileManager.default.temporaryDirectory
        let fileName = "audio_decoder_in_\(ProcessInfo.processInfo.globallyUniqueString).\(formatHint)"
        let url = tempDir.appendingPathComponent(fileName)
        try data.data.write(to: url)
        return url
    }

    private func tempOutputURL(ext: String) -> URL {
        let tempDir = FileManager.default.temporaryDirectory
        let fileName = "audio_decoder_out_\(ProcessInfo.processInfo.globallyUniqueString).\(ext)"
        return tempDir.appendingPathComponent(fileName)
    }

    // MARK: - Bytes-based methods

    private func convertToWavBytes(inputData: FlutterStandardTypedData, formatHint: String, sampleRate: Int?, channels: Int?, bitDepth: Int?, includeHeader: Bool = true, progress: ProgressReporter?, result: @escaping FlutterResult) {
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let tempInputURL = try self.writeTempInput(data: inputData, formatHint: formatHint)
                let tempOutputURL = self.tempOutputURL(ext: "wav")
                defer {
                    try? FileManager.default.removeItem(at: tempInputURL)
                    try? FileManager.default.removeItem(at: tempOutputURL)
                }
                try self.performConversion(inputPath: tempInputURL.path, outputPath: tempOutputURL.path, targetSampleRate: sampleRate, targetChannels: channels, targetBitDepth: bitDepth, progress: progress)
                var outputData = try Data(contentsOf: tempOutputURL)
                // Strip the WAV header to return raw PCM.
                let h = AudioDecoderPlugin.wavHeaderSize
                if !includeHeader && outputData.count >= h {
                    outputData = outputData.subdata(in: h..<outputData.count)
                }
                DispatchQueue.main.async {
                    result(FlutterStandardTypedData(bytes: outputData))
                }
            } catch {
                DispatchQueue.main.async {
                    result(self.flutterError(error, code: "CONVERSION_ERROR"))
                }
            }
        }
    }

    private func convertToM4aBytes(inputData: FlutterStandardTypedData, formatHint: String, options: M4aOptions, progress: ProgressReporter?, result: @escaping FlutterResult) {
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let tempInputURL = try self.writeTempInput(data: inputData, formatHint: formatHint)
                let tempOutputURL = self.tempOutputURL(ext: "m4a")
                defer {
                    try? FileManager.default.removeItem(at: tempInputURL)
                    try? FileManager.default.removeItem(at: tempOutputURL)
                }
                try self.performM4aConversion(inputPath: tempInputURL.path, outputPath: tempOutputURL.path, options: options, progress: progress)
                let outputData = try Data(contentsOf: tempOutputURL)
                DispatchQueue.main.async {
                    result(FlutterStandardTypedData(bytes: outputData))
                }
            } catch {
                DispatchQueue.main.async {
                    result(self.flutterError(error, code: "CONVERSION_ERROR"))
                }
            }
        }
    }

    private func getAudioInfoBytes(inputData: FlutterStandardTypedData, formatHint: String, result: @escaping FlutterResult) {
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let tempInputURL = try self.writeTempInput(data: inputData, formatHint: formatHint)
                defer {
                    try? FileManager.default.removeItem(at: tempInputURL)
                }
                let info = try self.performGetAudioInfo(path: tempInputURL.path)
                DispatchQueue.main.async {
                    result(info)
                }
            } catch {
                DispatchQueue.main.async {
                    result(self.flutterError(error, code: "INFO_ERROR"))
                }
            }
        }
    }

    private func trimAudioBytes(inputData: FlutterStandardTypedData, formatHint: String, startMs: Int, endMs: Int, outputFormat: String, progress: ProgressReporter?, result: @escaping FlutterResult) {
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let tempInputURL = try self.writeTempInput(data: inputData, formatHint: formatHint)
                let tempOutputURL = self.tempOutputURL(ext: outputFormat)
                defer {
                    try? FileManager.default.removeItem(at: tempInputURL)
                    try? FileManager.default.removeItem(at: tempOutputURL)
                }
                try self.performTrimAudio(inputPath: tempInputURL.path, outputPath: tempOutputURL.path, startMs: startMs, endMs: endMs, progress: progress)
                let outputData = try Data(contentsOf: tempOutputURL)
                DispatchQueue.main.async {
                    result(FlutterStandardTypedData(bytes: outputData))
                }
            } catch {
                DispatchQueue.main.async {
                    result(self.flutterError(error, code: "TRIM_ERROR"))
                }
            }
        }
    }

    private func getWaveformBytes(inputData: FlutterStandardTypedData, formatHint: String, numberOfSamples: Int, normalization: String, progress: ProgressReporter?, result: @escaping FlutterResult) {
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let tempInputURL = try self.writeTempInput(data: inputData, formatHint: formatHint)
                defer {
                    try? FileManager.default.removeItem(at: tempInputURL)
                }
                let waveform = try self.performGetWaveform(path: tempInputURL.path, numberOfSamples: numberOfSamples, normalization: normalization, progress: progress)
                DispatchQueue.main.async {
                    result(waveform)
                }
            } catch {
                DispatchQueue.main.async {
                    result(self.flutterError(error, code: "WAVEFORM_ERROR"))
                }
            }
        }
    }

    // MARK: - WAV streaming & header helpers

    /// Streams decoded PCM chunks from an AVAssetReader to a WAV file on disk.
    ///
    /// The caller must have already called `assetReader.startReading()` before invoking this method.
    private func streamPcmToWav(
        assetReader: AVAssetReader,
        trackOutput: AVAssetReaderTrackOutput,
        outputURL: URL,
        sampleRate: Int,
        channels: Int,
        bitsPerSample: Int,
        readerFailedCode: Int,
        overflowCode: Int,
        createFileFailedCode: Int,
        progress: ProgressReporter? = nil,
        timeRange: CMTimeRange? = nil
    ) throws {
        let fm = FileManager.default
        let outputPath = outputURL.path
        let expectedSeconds = timeRange.map { CMTimeGetSeconds($0.duration) } ?? 0

        guard fm.createFile(atPath: outputPath, contents: nil) else {
            throw NSError(domain: "AudioDecoder", code: createFileFailedCode,
                          userInfo: [NSLocalizedDescriptionKey: "Cannot create output file at \(outputPath)"])
        }
        let fileHandle = try FileHandle(forWritingTo: outputURL)
        var success = false
        defer {
            try? fileHandle.close()
            if !success {
                try? fm.removeItem(at: outputURL)
            }
        }

        // Write placeholder WAV header (will be updated after decoding)
        fileHandle.write(buildWavHeader(pcmDataSize: 0,
                                        sampleRate: sampleRate, channels: channels, bitsPerSample: bitsPerSample))

        var totalPcmBytes: Int64 = 0
        while let sampleBuffer = trackOutput.copyNextSampleBuffer() {
            try progress?.checkCancelled()
            if let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) {
                let length = CMBlockBufferGetDataLength(blockBuffer)
                var chunk = Data(count: length)
                _ = chunk.withUnsafeMutableBytes { ptr in
                    CMBlockBufferCopyDataBytes(blockBuffer, atOffset: 0, dataLength: length,
                                               destination: ptr.baseAddress!)
                }
                totalPcmBytes += Int64(length)
                if totalPcmBytes > AudioDecoderPlugin.maxWavDataSize {
                    throw NSError(domain: "AudioDecoder", code: overflowCode,
                                  userInfo: [NSLocalizedDescriptionKey:
                                                "WAV output exceeds maximum size (~4 GB). Consider splitting the audio into shorter segments."])
                }
                fileHandle.write(chunk)
            }
            if let range = timeRange, expectedSeconds > 0 {
                let end = CMTimeAdd(CMSampleBufferGetPresentationTimeStamp(sampleBuffer), CMSampleBufferGetDuration(sampleBuffer))
                progress?.report(CMTimeGetSeconds(CMTimeSubtract(end, range.start)) / expectedSeconds)
            }
        }

        if assetReader.status == .failed {
            throw NSError(domain: "AudioDecoder", code: readerFailedCode,
                          userInfo: [NSLocalizedDescriptionKey:
                                        "AVAssetReader failed: \(assetReader.error?.localizedDescription ?? "unknown")"])
        }

        // Seek back and write the final WAV header with the actual data size.
        // The Int cast is safe: totalPcmBytes is validated against maxWavDataSize (< 2^32),
        // so the value always fits within Int on 64-bit Apple platforms.
        fileHandle.seek(toFileOffset: 0)
        fileHandle.write(buildWavHeader(pcmDataSize: Int(totalPcmBytes),
                                        sampleRate: sampleRate, channels: channels, bitsPerSample: bitsPerSample))
        success = true
    }

    // MARK: - Native MP3

    /// Opens the asset's file with dr_mp3 when its audio track is MP3, or
    /// returns nil to decode with AVFoundation.
    ///
    /// AVFoundation trims the MP3 decoder delay inconsistently: the same file
    /// can decode to lengths 529 frames apart from one call to the next, and
    /// MPEG-2 files come out more than a thousand frames longer than on other
    /// platforms. dr_mp3 gives the same samples every time, and the same as
    /// the Android plugin.
    private func openNativeMp3(path: String, asset: AVURLAsset) -> OpaquePointer? {
        guard AudioDecoderPlugin.nativeMp3Enabled,
              let track = asset.tracks(withMediaType: .audio).first,
              let formatDesc = track.formatDescriptions.first,
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(
                  formatDesc as! CMAudioFormatDescription),
              asbd.pointee.mFormatID == kAudioFormatMPEGLayer3 else {
            return nil
        }
        return path.withCString { adn_mp3_open($0) }
    }

    /// Hands the decoded 16-bit PCM of [mp3] to [consume] chunk by chunk.
    /// [frameRange] limits the output to those frames.
    private func readNativeMp3(
        _ mp3: OpaquePointer,
        frameRange: Range<Int64>?,
        consume: (UnsafeRawBufferPointer) throws -> Void
    ) throws {
        let channels = Int(adn_mp3_channels(mp3))
        var remaining = Int64.max
        if let range = frameRange {
            remaining = range.count > 0 ? Int64(range.count) : 0
            if range.lowerBound > 0 && adn_mp3_seek(mp3, UInt64(range.lowerBound)) == 0 {
                remaining = 0
            }
        }
        var buffer = [Int16](repeating: 0, count: AudioDecoderPlugin.nativeChunkFrames * channels)
        while remaining > 0 {
            let want = Int(min(Int64(AudioDecoderPlugin.nativeChunkFrames), remaining))
            let frames = buffer.withUnsafeMutableBufferPointer { adn_mp3_read(mp3, $0.baseAddress!, want) }
            if frames == 0 { break }
            remaining -= Int64(frames)
            try buffer.withUnsafeBytes { raw in
                try consume(UnsafeRawBufferPointer(rebasing: raw[0..<(frames * channels * 2)]))
            }
        }
    }

    /// Decodes [mp3] to a WAV file, converting channels, sample rate and bit
    /// depth in C with the same arithmetic as the Android plugin.
    private func writeNativeMp3Wav(
        _ mp3: OpaquePointer,
        outputURL: URL,
        sampleRate targetSampleRate: Int?,
        channels targetChannels: Int?,
        bitsPerSample: Int,
        frameRange: Range<Int64>?,
        overflowCode: Int,
        createFileFailedCode: Int,
        progress: ProgressReporter? = nil,
        expectedSeconds: Double = 0
    ) throws {
        let sourceRate = Int(adn_mp3_sample_rate(mp3))
        let expectedFrames = expectedSeconds * Double(sourceRate)
        var framesRead = 0.0
        let sourceChannels = Int(adn_mp3_channels(mp3))
        let sampleRate = targetSampleRate ?? sourceRate
        let channels = targetChannels ?? sourceChannels
        guard let converter = adn_converter_create(
            Int32(sourceRate), Int32(sourceChannels), Int32(sampleRate), Int32(channels), Int32(bitsPerSample)
        ) else {
            throw NSError(domain: "AudioDecoder", code: 8,
                          userInfo: [NSLocalizedDescriptionKey:
                                        "Unsupported output format: \(sampleRate) Hz, \(channels) channels, \(bitsPerSample)-bit"])
        }
        defer { adn_converter_destroy(converter) }

        let fm = FileManager.default
        let outputPath = outputURL.path
        guard fm.createFile(atPath: outputPath, contents: nil) else {
            throw NSError(domain: "AudioDecoder", code: createFileFailedCode,
                          userInfo: [NSLocalizedDescriptionKey: "Cannot create output file at \(outputPath)"])
        }
        let fileHandle = try FileHandle(forWritingTo: outputURL)
        var success = false
        defer {
            try? fileHandle.close()
            if !success {
                try? fm.removeItem(at: outputURL)
            }
        }

        fileHandle.write(buildWavHeader(pcmDataSize: 0,
                                        sampleRate: sampleRate, channels: channels, bitsPerSample: bitsPerSample))
        var totalPcmBytes: Int64 = 0
        func write(_ count: Int, _ bytes: UnsafePointer<UInt8>?) throws {
            if count < 0 {
                throw NSError(domain: "AudioDecoder", code: 9,
                              userInfo: [NSLocalizedDescriptionKey: "Out of memory while converting PCM"])
            }
            guard count > 0, let bytes = bytes else { return }
            totalPcmBytes += Int64(count)
            if totalPcmBytes > AudioDecoderPlugin.maxWavDataSize {
                throw NSError(domain: "AudioDecoder", code: overflowCode,
                              userInfo: [NSLocalizedDescriptionKey:
                                            "WAV output exceeds maximum size (~4 GB). Consider splitting the audio into shorter segments."])
            }
            fileHandle.write(Data(bytes: bytes, count: count))
        }

        try readNativeMp3(mp3, frameRange: frameRange) { pcm in
            var out: UnsafePointer<UInt8>?
            let count = adn_converter_process(
                converter, pcm.baseAddress!.assumingMemoryBound(to: UInt8.self), pcm.count, &out)
            try write(count, out)
            try progress?.checkCancelled()
            if expectedFrames > 0 {
                framesRead += Double(pcm.count / (2 * sourceChannels))
                progress?.report(framesRead / expectedFrames)
            }
        }
        var out: UnsafePointer<UInt8>?
        let count = adn_converter_finish(converter, &out)
        try write(count, out)

        fileHandle.seek(toFileOffset: 0)
        fileHandle.write(buildWavHeader(pcmDataSize: Int(totalPcmBytes),
                                        sampleRate: sampleRate, channels: channels, bitsPerSample: bitsPerSample))
        success = true
    }

    private func buildWavHeader(pcmDataSize: Int, sampleRate: Int, channels: Int, bitsPerSample: Int) -> Data {
        let byteRate = sampleRate * channels * (bitsPerSample / 8)
        let blockAlign = channels * (bitsPerSample / 8)

        var header = Data()
        header.append(contentsOf: [UInt8]("RIFF".utf8))
        header.append(UInt32(36 + pcmDataSize).littleEndianBytes)
        header.append(contentsOf: [UInt8]("WAVE".utf8))
        header.append(contentsOf: [UInt8]("fmt ".utf8))
        header.append(UInt32(16).littleEndianBytes)
        header.append(UInt16(1).littleEndianBytes)
        header.append(UInt16(channels).littleEndianBytes)
        header.append(UInt32(sampleRate).littleEndianBytes)
        header.append(UInt32(byteRate).littleEndianBytes)
        header.append(UInt16(blockAlign).littleEndianBytes)
        header.append(UInt16(bitsPerSample).littleEndianBytes)
        header.append(contentsOf: [UInt8]("data".utf8))
        header.append(UInt32(pcmDataSize).littleEndianBytes)
        return header
    }
}

/// Accumulates RMS energy for a waveform while the audio is still decoding.
///
/// Keeping every decoded sample is not an option — three hours of 44.1 kHz
/// stereo audio is close to a billion samples — so energy is folded into a
/// fixed set of buckets instead. Each bucket covers `samplesPerBucket`
/// consecutive samples; once the arrays are full, adjacent buckets are merged
/// pairwise and the span per bucket doubles. Memory therefore stays bounded
/// regardless of duration, while short inputs (which never trigger a merge) are
/// summarized sample-exact.
///
/// The caller is expected to validate the normalization mode beforehand.
private final class WaveformAccumulator {
    /// Aim for this many buckets per output point so window bounds land close
    /// to a bucket edge, keeping the RMS error negligible once merging kicks in.
    private static let bucketsPerWindow = 256
    private static let minBuckets = 1024
    /// Caps the accumulator at ~4 MB (one Double plus one Int64 per bucket).
    private static let maxBuckets = 262_144

    private let numberOfSamples: Int
    private var sumSquares: [Double]
    private var counts: [Int64]

    /// Number of samples each full bucket covers; doubles on every merge.
    private var samplesPerBucket: Int64 = 1
    private var bucketCount = 0
    private var totalSamples: Int64 = 0
    private var pendingByte: UInt8 = 0
    private var hasPendingByte = false

    init(numberOfSamples: Int) {
        self.numberOfSamples = numberOfSamples
        let target = numberOfSamples * WaveformAccumulator.bucketsPerWindow
        var capacity = min(max(target, WaveformAccumulator.minBuckets),
                           WaveformAccumulator.maxBuckets)
        // An even capacity keeps pairwise merging exact.
        if !capacity.isMultiple(of: 2) { capacity += 1 }
        sumSquares = [Double](repeating: 0, count: capacity)
        counts = [Int64](repeating: 0, count: capacity)
    }

    /// Adds a chunk of interleaved little-endian 16-bit PCM. A sample split
    /// across two chunks is carried over instead of dropped.
    func addPcm(_ bytes: UnsafeRawBufferPointer) {
        var offset = 0
        if hasPendingByte, !bytes.isEmpty {
            add(WaveformAccumulator.sample(low: pendingByte, high: bytes[0]))
            hasPendingByte = false
            offset = 1
        }
        while offset + 1 < bytes.count {
            add(WaveformAccumulator.sample(low: bytes[offset], high: bytes[offset + 1]))
            offset += 2
        }
        if offset < bytes.count {
            pendingByte = bytes[offset]
            hasPendingByte = true
        }
    }

    /// Builds the normalized waveform from everything accumulated so far.
    func build(normalization: String) -> [Double] {
        if totalSamples == 0 {
            return Array(repeating: 0.0, count: numberOfSamples)
        }

        let windowSize = max(1, totalSamples / Int64(numberOfSamples))
        var waveform = [Double]()
        var maxRms = 0.0

        for i in 0..<numberOfSamples {
            let start = Int64(i) * totalSamples / Int64(numberOfSamples)
            if start >= totalSamples { break }
            let end = min(start + windowSize, totalSamples)

            let rms = sqrt(sumSquaresIn(start: start, end: end) / Double(end - start))
            waveform.append(rms)
            if rms > maxRms { maxRms = rms }
        }

        // Scale to 0.0-1.0 according to the requested normalization mode.
        // Samples are signed 16-bit PCM with range [-32768, 32767], so the
        // absolute mode divides by the max magnitude (32768) to keep the
        // result inside [0.0, 1.0] even when a window is filled with -32768.
        // (normalization is already validated up front.)
        if normalization == "absolute" {
            waveform = waveform.map { $0 / 32768.0 }
        } else if maxRms > 0 {
            waveform = waveform.map { $0 / maxRms }
        }

        // Pad if the audio was shorter than the requested resolution.
        while waveform.count < numberOfSamples {
            waveform.append(0.0)
        }

        return waveform
    }

    private static func sample(low: UInt8, high: UInt8) -> Int16 {
        Int16(bitPattern: UInt16(low) | (UInt16(high) << 8))
    }

    private func add(_ sample: Int16) {
        if bucketCount == 0 || counts[bucketCount - 1] >= samplesPerBucket {
            if bucketCount == counts.count { mergeAdjacentBuckets() }
            bucketCount += 1
            sumSquares[bucketCount - 1] = 0
            counts[bucketCount - 1] = 0
        }
        let value = Double(sample)
        sumSquares[bucketCount - 1] += value * value
        counts[bucketCount - 1] += 1
        totalSamples += 1
    }

    /// Halves the resolution so more samples fit in the same arrays.
    private func mergeAdjacentBuckets() {
        var dst = 0
        var src = 0
        while src < bucketCount {
            sumSquares[dst] = sumSquares[src] + sumSquares[src + 1]
            counts[dst] = counts[src] + counts[src + 1]
            dst += 1
            src += 2
        }
        bucketCount = dst
        samplesPerBucket *= 2
    }

    /// Sum of squares over the sample range `[start, end)`.
    private func sumSquaresIn(start: Int64, end: Int64) -> Double {
        var sum = 0.0
        // Every bucket but the last is full, so bucket b starts at
        // b * samplesPerBucket.
        var bucket = Int(start / samplesPerBucket)
        while bucket < bucketCount {
            let bucketStart = Int64(bucket) * samplesPerBucket
            if bucketStart >= end { break }
            let bucketEnd = bucketStart + counts[bucket]
            let overlap = min(end, bucketEnd) - max(start, bucketStart)
            if overlap > 0 {
                if overlap >= counts[bucket] {
                    sum += sumSquares[bucket]
                } else {
                    // Partial overlap: assume the energy is spread evenly
                    // across the bucket.
                    sum += sumSquares[bucket] * Double(overlap) / Double(counts[bucket])
                }
            }
            bucket += 1
        }
        return sum
    }
}

private extension UInt32 {
    var littleEndianBytes: Data {
        var value = self.littleEndian
        return Data(bytes: &value, count: MemoryLayout<UInt32>.size)
    }
}

private extension UInt16 {
    var littleEndianBytes: Data {
        var value = self.littleEndian
        return Data(bytes: &value, count: MemoryLayout<UInt16>.size)
    }
}

/// Settings of M4A output from the method call arguments; nil keeps the
/// source's value.
struct M4aOptions {
    var sampleRate: Int?
    var channels: Int?
    var bitRate: Int = 128_000

    init() {}

    init(_ args: [String: Any]) {
        sampleRate = args["sampleRate"] as? Int
        channels = args["channels"] as? Int
        bitRate = args["bitRate"] as? Int ?? 128_000
    }
}

/// Thrown inside a call that Dart cancelled.
struct CancelledError: Error {}

/// Reports the progress of one call on the progress event channel, at most
/// once per percent, and tells whether Dart cancelled the call.
final class ProgressReporter {
    private let id: Int
    private weak var plugin: AudioDecoderPlugin?
    private var lastPercent = -1
    private var cancelled = false
    private let lock = NSLock()

    init(id: Int, plugin: AudioDecoderPlugin) {
        self.id = id
        self.plugin = plugin
    }

    /// Whether Dart cancelled the call.
    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        if !cancelled, plugin?.takeCancel(id) == true {
            cancelled = true
        }
        return cancelled
    }

    /// Throws [CancelledError] once Dart cancelled the call.
    func checkCancelled() throws {
        if isCancelled { throw CancelledError() }
    }

    /// Checks for a cancel, then reports [fraction].
    func update(_ fraction: Double) throws {
        try checkCancelled()
        report(fraction)
    }

    func report(_ fraction: Double) {
        let percent = Int(min(max(fraction, 0), 1) * 100)
        lock.lock()
        guard percent > lastPercent else {
            lock.unlock()
            return
        }
        lastPercent = percent
        lock.unlock()
        let event: [String: Any] = ["id": id, "progress": Double(percent) / 100]
        DispatchQueue.main.async { [weak plugin] in
            plugin?.progressSink?(event)
        }
    }
}
