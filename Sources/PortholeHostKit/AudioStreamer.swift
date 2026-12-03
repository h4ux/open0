// SPDX-License-Identifier: Apache-2.0
// What the Mac plays, as small AAC packets. Separate from the picture, so neither can stall the other.

import AVFoundation
import CoreMedia
import PortholeCore
import ScreenCaptureKit

final class AudioStreamer: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    var onFormat: ((AudioFormat) -> Void)?
    var onPacket: ((Data) -> Void)?
    var onStopped: (() -> Void)?

    private let queue = DispatchQueue(label: "porthole.audio", qos: .userInteractive)
    private var stream: SCStream?
    private var encoder: AudioEncoder?
    private var input: AVAudioFormat?

    func start(display: SCDisplay) async throws {
        let cfg = SCStreamConfiguration()
        cfg.capturesAudio = true
        cfg.excludesCurrentProcessAudio = true
        cfg.sampleRate = 48_000
        cfg.channelCount = 2
        // ScreenCaptureKit always makes a picture: the smallest, and rarely.
        cfg.width = 2
        cfg.height = 2
        cfg.minimumFrameInterval = CMTime(value: 10, timescale: 1)
        cfg.showsCursor = false
        let s = SCStream(filter: SCContentFilter(display: display, excludingApplications: [], exceptingWindows: []), configuration: cfg, delegate: self)
        try s.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
        try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        try await s.startCapture()
        stream = s
    }

    func stop() async {
        if let s = stream { try? await s.stopCapture() }
        stream = nil
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        hostLog("!! Sound capture stopped: \(error.localizedDescription)")
        onStopped?()
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, sample.isValid, sample.numSamples > 0,
              var asbd = sample.formatDescription?.audioStreamBasicDescription else { return }
        if encoder == nil || input?.streamDescription.pointee.mSampleRate != asbd.mSampleRate
            || input?.streamDescription.pointee.mChannelsPerFrame != asbd.mChannelsPerFrame {
            guard let f = AVAudioFormat(streamDescription: &asbd), let e = AudioEncoder(input: f) else { return }
            input = f
            encoder = e
            onFormat?(e.format)
        }
        guard let input, let encoder else { return }
        try? sample.withAudioBufferList { list, _ in
            guard let pcm = AVAudioPCMBuffer(pcmFormat: input, bufferListNoCopy: list.unsafePointer) else { return }
            encoder.encode(pcm).forEach { self.onPacket?($0) }
        }
    }
}
