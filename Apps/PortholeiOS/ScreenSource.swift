// SPDX-License-Identifier: Apache-2.0
// The whole iPhone screen through Apple's picker (iOS 27). The simulator has
// no ScreenCaptureKit, so it sends a generated picture instead.

import CoreMedia
import UIKit
import Foundation
import PortholeCore

protocol ScreenSourceDelegate: AnyObject {
    func sourceStarted()
    func sourceCancelled()
    func sourceStopped(_ reason: String)
    func sourceNote(_ text: String)
}

#if canImport(ScreenCaptureKit)
import ScreenCaptureKit

@available(iOS 27, *)
final class ScreenSource: NSObject, SCContentSharingPickerObserver, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    weak var delegate: ScreenSourceDelegate?
    var onLayout: ((VideoLayout) -> Void)?
    private let encoder: FrameEncoder
    private var layout: VideoLayout?   // encoder queue
    private var stream: SCStream?
    private var lastOrientation = ""   // encoder queue
    private var stopped = false        // main

    init(encoder: FrameEncoder) { self.encoder = encoder }

    static var isAvailable: Bool { !ProcessInfo.processInfo.isiOSAppOnMac && SCContentSharingPicker.shared.isAvailable }

    @MainActor func present() {
        let picker = SCContentSharingPicker.shared
        var config = SCContentSharingPickerConfiguration()
        config.showsMicrophoneControl = false      // picture only
        config.showsCameraControl = false
        picker.defaultConfiguration = config
        picker.add(self)
        picker.isActive = true
        picker.present()
    }

    @MainActor func stop() {
        stopped = true
        SCContentSharingPicker.shared.remove(self)
        SCContentSharingPicker.shared.isActive = false
        let s = stream
        stream = nil
        Task { try? await s?.stopCapture() }
    }

    func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        DispatchQueue.main.async { self.delegate?.sourceCancelled() }
    }

    func contentSharingPickerStartDidFailWithError(_ error: any Error) {
        DispatchQueue.main.async { self.delegate?.sourceStopped(String(localized: "The screen picker didn't open: \(error.localizedDescription)")) }
    }

    func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        Task { @MainActor in
            if self.stopped { return }                    // ended while the picker was up
            if let old = self.stream { try? await old.stopCapture() }
            let rect = filter.contentRect
            let scale = CGFloat(filter.pointPixelScale)
            let config = SCStreamConfiguration()
            config.capturesAudio = false
            // Frames come in the screen's built-in orientation, so ask for its own shape.
            // (The filter's rect doesn't have to match: on an iPhone Duo it gave black borders.)
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            if let native = (scenes.first { $0.activationState != .unattached } ?? scenes.first)?.screen.nativeBounds.size,
               min(native.width, native.height) > 0 {
                let k = min(1, 2000 / max(native.width, native.height))      // long edge, enough to read text
                config.width = Int(native.width * k) & ~1
                config.height = Int(native.height * k) & ~1
            }
            self.delegate?.sourceNote("picked style \(filter.style.rawValue), \(Int(rect.width))x\(Int(rect.height)) pt @\(scale), capture \(config.width)x\(config.height)")
            let s = SCStream(filter: filter, configuration: config, delegate: self)
            do {
                try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: self.encoder.queue)
                try await s.startCapture()
                if self.stopped { try? await s.stopCapture(); return }
                self.stream = s
                self.delegate?.sourceStarted()
            } catch {
                self.delegate?.sourceStopped(String(localized: "Capture didn't start: \(error.localizedDescription)"))
            }
        }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sample.isValid, let pixels = sample.imageBuffer,
              let info = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
              let raw = info[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete else { return }
        let o = info[.videoOrientation].map { "\($0)" } ?? "-"
        let w = CVPixelBufferGetWidth(pixels), h = CVPixelBufferGetHeight(pixels)
        let points = (info[.contentRect] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0 as CFDictionary) }
        let factor = (info[.scaleFactor] as? NSNumber)?.doubleValue ?? 1
        let rect = points.map { CGRect(x: $0.minX * factor, y: $0.minY * factor, width: $0.width * factor, height: $0.height * factor) }
        let newLayout = VideoLayout(orientation: (info[.videoOrientation] as? NSNumber)?.intValue, rect: rect, frameWidth: w, frameHeight: h)
        if newLayout != layout {
            layout = newLayout
            onLayout?(newLayout)
        }
        let now = "\(o) \(w)x\(h), picture \(points.map { "\(Int($0.minX)),\(Int($0.minY)) \(Int($0.width))x\(Int($0.height))" } ?? "-") @\(factor), turns \(newLayout.turns)"
        if now != lastOrientation {
            lastOrientation = now
            DispatchQueue.main.async { self.delegate?.sourceNote("frame orientation \(now)") }
        }
        encoder.submit(pixels)
    }

    func stream(_ stream: SCStream, didStopWithError error: any Error) {
        DispatchQueue.main.async { if !self.stopped { self.delegate?.sourceStopped(String(localized: "iOS stopped the capture: \(error.localizedDescription)")) } }
    }
}
#else
@available(iOS 27, *)
final class ScreenSource: @unchecked Sendable {
    weak var delegate: ScreenSourceDelegate?
    var onLayout: ((VideoLayout) -> Void)?
    private let encoder: FrameEncoder
    private var timer: DispatchSourceTimer?
    init(encoder: FrameEncoder) { self.encoder = encoder }
    static var isAvailable: Bool { true }

    @MainActor func present() {
        let picture = TestPicture()
        let t = DispatchSource.makeTimerSource(queue: encoder.queue)
        t.schedule(deadline: .now(), repeating: .milliseconds(33))
        t.setEventHandler { [encoder] in if let p = picture.next() { encoder.submit(p) } }
        t.resume()
        timer = t
        delegate?.sourceNote("simulator: generated picture")
        delegate?.sourceStarted()
    }

    @MainActor func stop() { timer?.cancel(); timer = nil }
}
#endif
