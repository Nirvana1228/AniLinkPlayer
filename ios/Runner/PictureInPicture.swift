import AVKit
import Flutter

/// iOS 15+ sample-buffer PiP. The app keeps one mpv timeline, one authenticated
/// request and one audio session. Only the opted-in background mode uses this.
final class PictureInPicture: NSObject, AVPictureInPictureControllerDelegate,
  AVPictureInPictureSampleBufferPlaybackDelegate {
  private let layer = AVSampleBufferDisplayLayer()
  private var controller: AVPictureInPictureController?
  private var pool: CVPixelBufferPool?
  private var size = CGSize.zero
  private var lastFrame = 0.0
  private var restoring = false
  private var starting = false
  var command: ((String, Any?) -> Void)?
  var active: Bool { starting || controller?.isPictureInPictureActive == true }
  var playing = false {
    didSet {
      controller?.canStartPictureInPictureAutomaticallyFromInline = playing
      controller?.invalidatePlaybackState()
    }
  }

  func arm(in window: UIWindow) {
    guard controller == nil, AVPictureInPictureController.isPictureInPictureSupported() else { return }
    layer.frame = window.bounds
    window.layer.insertSublayer(layer, at: 0)
    let source = AVPictureInPictureController.ContentSource(
      sampleBufferDisplayLayer: layer, playbackDelegate: self)
    let pip = AVPictureInPictureController(contentSource: source)
    pip.delegate = self
    pip.canStartPictureInPictureAutomaticallyFromInline = playing
    controller = pip
  }

  func disarm() {
    controller?.delegate = nil
    controller?.stopPictureInPicture()
    controller = nil
    starting = false
    restoring = false
    layer.flushAndRemoveImage()
    layer.removeFromSuperlayer()
    pool = nil
    size = .zero
  }

  func start() -> Bool {
    guard let pip = controller, pip.isPictureInPicturePossible else { return false }
    if !active { pip.startPictureInPicture() }
    return true
  }

  func display(_ texture: FlutterTexture) {
    guard controller != nil else { return }
    let now = CACurrentMediaTime()
    // Keep a preview ready for the system transition without copying every
    // frame while the player is inline.
    if !active && now - lastFrame < 0.25 { return }
    if layer.status == .failed { layer.flush() }
    guard layer.isReadyForMoreMediaData,
          let source = texture.copyPixelBuffer()?.takeRetainedValue(),
          let frame = snapshot(source) else { return }
    lastFrame = now
    var description: CMVideoFormatDescription?
    guard CMVideoFormatDescriptionCreateForImageBuffer(
      allocator: nil, imageBuffer: frame, formatDescriptionOut: &description
    ) == noErr, let description = description else { return }
    var timing = CMSampleTimingInfo(duration: .invalid,
      presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()), decodeTimeStamp: .invalid)
    var sample: CMSampleBuffer?
    guard CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: frame,
      formatDescription: description, sampleTiming: &timing, sampleBufferOut: &sample) == noErr,
      let sample = sample else { return }
    layer.enqueue(sample)
  }

  // media_kit recycles buffers even while AVKit may still be displaying them.
  // Copy BGRA into a bounded IOSurface pool, dropping frames under backpressure.
  private func snapshot(_ source: CVPixelBuffer) -> CVPixelBuffer? {
    guard CVPixelBufferGetPixelFormatType(source) == kCVPixelFormatType_32BGRA else { return nil }
    let w = CVPixelBufferGetWidth(source), h = CVPixelBufferGetHeight(source)
    let current = CGSize(width: w, height: h)
    if size != current || pool == nil {
      let attrs: [CFString: Any] = [
        kCVPixelBufferWidthKey: w, kCVPixelBufferHeightKey: h,
        kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
        kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any]
      ]
      guard CVPixelBufferPoolCreate(nil, nil, attrs as CFDictionary, &pool) == kCVReturnSuccess
        else { return nil }
      size = current
    }
    let limits = [kCVPixelBufferPoolAllocationThresholdKey: 4] as CFDictionary
    var result: CVPixelBuffer?
    guard let pool = pool,
          CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(nil, pool, limits, &result) == kCVReturnSuccess,
          let result = result, CVPixelBufferLockBaseAddress(source, .readOnly) == kCVReturnSuccess
      else { return nil }
    defer { CVPixelBufferUnlockBaseAddress(source, .readOnly) }
    guard CVPixelBufferLockBaseAddress(result, []) == kCVReturnSuccess else { return nil }
    defer { CVPixelBufferUnlockBaseAddress(result, []) }
    guard let src = CVPixelBufferGetBaseAddress(source),
          let dst = CVPixelBufferGetBaseAddress(result) else { return nil }
    let srcPitch = CVPixelBufferGetBytesPerRow(source), dstPitch = CVPixelBufferGetBytesPerRow(result)
    for row in 0..<h {
      memcpy(dst.advanced(by: row * dstPitch), src.advanced(by: row * srcPitch), w * 4)
    }
    return result
  }

  func pictureInPictureControllerWillStartPictureInPicture(_ controller: AVPictureInPictureController) {
    starting = true
  }

  func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) {
    starting = false
  }

  func pictureInPictureController(_ controller: AVPictureInPictureController,
                                 failedToStartPictureInPictureWithError error: Error) {
    starting = false
    if UIApplication.shared.applicationState == .background { command?("pause", nil) }
  }

  func pictureInPictureController(_ controller: AVPictureInPictureController,
    restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completion: @escaping (Bool) -> Void) {
    restoring = true
    completion(true)
  }

  func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
    starting = false
    if !restoring && UIApplication.shared.applicationState == .background { command?("pause", nil) }
    restoring = false
  }

  func pictureInPictureController(_ controller: AVPictureInPictureController, setPlaying playing: Bool) {
    command?(playing ? "play" : "pause", nil)
  }

  func pictureInPictureControllerIsPlaybackPaused(_ controller: AVPictureInPictureController) -> Bool {
    return !playing
  }

  func pictureInPictureControllerTimeRangeForPlayback(_ controller: AVPictureInPictureController) -> CMTimeRange {
    // Samples use the host clock. Absolute seeks are handled by Now Playing.
    return CMTimeRange(start: .zero, duration: .positiveInfinity)
  }

  func pictureInPictureController(_ controller: AVPictureInPictureController,
                                 didTransitionToRenderSize newRenderSize: CMVideoDimensions) {}

  func pictureInPictureController(_ controller: AVPictureInPictureController,
                                 skipByInterval interval: CMTime, completion: @escaping () -> Void) {
    if interval.seconds.isFinite { command?("skip", interval.seconds) }
    completion()
  }
}
