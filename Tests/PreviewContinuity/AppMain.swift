// Actual UIKit + actual production H264Surface + real H264 decode. No imitation renderer.
import UIKit
import AVFoundation
import CoreImage
import ObjectiveC

private enum Metrics {
    static var flushes = 0
    static var removals = 0
}
extension AVSampleBufferDisplayLayer {
    @objc fileprivate func fixtureFlush() { Metrics.flushes += 1; fixtureFlush() }
    @objc fileprivate func fixtureRemove() { Metrics.removals += 1; fixtureRemove() }
}

@main
@MainActor
final class PreviewFixtureApp: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    private var checks: [String] = []
    private var failures: [String] = []
    private let surface = H264Surface()
    private var keyframeRequests = 0
    private var earlyFlushes = -1

    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        let cls: AnyClass = AVSampleBufferDisplayLayer.self
        method_exchangeImplementations(class_getInstanceMethod(cls, #selector(AVSampleBufferDisplayLayer.flush))!,
                                       class_getInstanceMethod(cls, #selector(AVSampleBufferDisplayLayer.fixtureFlush))!)
        method_exchangeImplementations(class_getInstanceMethod(cls, #selector(AVSampleBufferDisplayLayer.flushAndRemoveImage))!,
                                       class_getInstanceMethod(cls, #selector(AVSampleBufferDisplayLayer.fixtureRemove))!)
        let controller = UIViewController()
        controller.view.backgroundColor = .systemBackground
        let title = UILabel(frame: CGRect(x: 24, y: 80, width: 340, height: 32))
        title.text = "Preview continuity · H.264 fixture"
        title.font = .preferredFont(forTextStyle: .headline)
        controller.view.addSubview(title)
        surface.frame = CGRect(x: 24, y: 140, width: 340, height: 191.25)
        controller.view.addSubview(surface)
        surface.onKeyframeNeeded = { [weak self] _ in self?.keyframeRequests += 1 }
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = controller; window.makeKeyAndVisible(); self.window = window
        Task { await run() }
        return true
    }

    private func expect(_ condition: Bool, _ name: String) {
        checks.append((condition ? "PASS " : "FAIL ") + name)
        if !condition { failures.append(name) }
    }
    private func wait(_ condition: () -> Bool, seconds: Double = 3) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while !condition(), Date() < end { try? await Task.sleep(nanoseconds: 20_000_000) }
        return condition()
    }
    private var holdView: UIImageView? {
        surface.subviews.compactMap { $0 as? UIImageView }.first { $0.accessibilityIdentifier == "carplay.preview.last-frame" }
    }
    private func frame(_ name: String) throws -> Data {
        try Data(contentsOf: Bundle.main.url(forResource: name, withExtension: "h264")!)
    }
    private func screenshot(_ name: String) {
        guard let window else { return }
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        try? image.pngData()?.write(to: documents.appendingPathComponent(name + ".png"))
    }
    private var documents: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }
    private func finish(code: Int, note: String = "") {
        let result: [String: Any] = ["exit_status": code, "checks": checks, "failures": failures,
            "flushes": Metrics.flushes, "removals": Metrics.removals, "early_flushes_before_idr": earlyFlushes,
            "keyframe_requests": keyframeRequests, "note": note]
        if let data = try? JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: documents.appendingPathComponent("result.json"), options: .atomic)
        }
    }
    private func run() async {
        do {
            try surface.enqueue(accessUnit: frame("warm"), codec: .h264)
            guard await wait({ self.surface.isReadyForPictureInPicture }) else {
                finish(code: 2, note: "SETUP_FAILED: real H264 layer never became ready"); return
            }
            screenshot("01-warm")
            let warmPixel = surface.pictureInPictureLayer.sampleBufferRenderer.displayedPixelBuffer()
            expect(warmPixel != nil, "displayed_pixel_buffer_available")
            let beforeIdle = Metrics.flushes
            surface.resumeAfterBackground(skippedFrames: false)
            expect(Metrics.flushes == beforeIdle, "healthy_foreground_no_flush")
            // The production view observes this before iOS revokes decoder resources.
            NotificationCenter.default.post(name: UIApplication.willResignActiveNotification, object: nil)
            surface.suspendForExternalOutput()
            expect(Metrics.flushes == beforeIdle, "suspend_no_early_flush")
            expect(holdView?.image != nil && holdView?.isHidden == false, "last_real_frame_visible_while_suspended")
            screenshot("02-suspended")
            surface.resumeAfterBackground(skippedFrames: true)
            expect(Metrics.flushes == beforeIdle, "resume_waits_for_idr_before_flush")
            try surface.enqueue(accessUnit: frame("dependent"), codec: .h264)
            earlyFlushes = Metrics.flushes - beforeIdle
            expect(Metrics.flushes == beforeIdle, "dependent_frame_does_not_flush_or_replace_hold")
            expect(holdView?.isHidden == false, "hold_stays_until_fresh_frame")
            screenshot("03-waiting-for-idr")
            try surface.enqueue(accessUnit: frame("fresh"), codec: .h264)
            let freshDisplayed = await wait({
                guard let current = self.surface.pictureInPictureLayer.sampleBufferRenderer.displayedPixelBuffer() else { return false }
                return self.surface.isReadyForPictureInPicture && current !== warmPixel
                    && (self.holdView == nil || self.holdView?.isHidden == true)
            })
            expect(freshDisplayed, "new_idr_displayed_then_hold_removed")
            expect(Metrics.flushes == beforeIdle + 1, "exactly_one_flush_at_new_idr")
            expect(Metrics.removals == 0, "no_remove_image_during_resume")
            screenshot("04-fresh")
            // A transient inactive event (e.g. Control Center) does not stop frame admission.
            // Returning must not flush a healthy renderer just because the scene became active.
            let beforeInactive = Metrics.flushes
            let beforePixel = surface.pictureInPictureLayer.sampleBufferRenderer.displayedPixelBuffer()
            NotificationCenter.default.post(name: UIApplication.willResignActiveNotification, object: nil)
            try surface.enqueue(accessUnit: frame("warm"), codec: .h264)
            let renderedWhileInactive = await wait({
                guard let current = self.surface.pictureInPictureLayer.sampleBufferRenderer.displayedPixelBuffer() else { return false }
                return current !== beforePixel
            })
            expect(renderedWhileInactive, "inactive_only_still_decodes_live_frames")
            surface.resumeAfterBackground(skippedFrames: false)
            let revealed = await wait({ self.holdView == nil || self.holdView?.isHidden == true })
            expect(revealed, "inactive_only_return_reveals_fresh_frame")
            expect(Metrics.flushes == beforeInactive, "inactive_only_return_does_not_flush")
            surface.reset()
            expect(holdView == nil || (holdView?.isHidden == true && holdView?.image == nil), "explicit_stop_releases_held_frame")
            finish(code: failures.isEmpty ? 0 : 1)
        } catch { finish(code: 2, note: "FIXTURE_ERROR: \(error)") }
    }
}
