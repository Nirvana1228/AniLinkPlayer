import AVKit
import Flutter
import MediaPlayer

final class PlayerSystem: NSObject {
  let pictureInPicture = PictureInPicture()
  private let channel: FlutterMethodChannel
  private var originalBrightness: CGFloat?
  private var requestedBrightness: CGFloat?
  private var commands: [(MPRemoteCommand, Any)] = []
  private var sessionOpen = false
  private var resumeAfterInterruption = false

  private var window: UIWindow? {
    UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
      .flatMap { $0.windows }.first { $0.isKeyWindow }
  }

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "xyz.ezsky.anilink/system", binaryMessenger: messenger)
    super.init()
    pictureInPicture.command = { [weak self] method, args in
      self?.channel.invokeMethod(method, arguments: args)
    }
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { return result(FlutterMethodNotImplemented) }
      self.handle(call, result)
    }
    let center = NotificationCenter.default
    center.addObserver(self, selector: #selector(interruption), name: AVAudioSession.interruptionNotification, object: nil)
    center.addObserver(self, selector: #selector(routeChange), name: AVAudioSession.routeChangeNotification, object: nil)
    center.addObserver(self, selector: #selector(resignActive), name: UIApplication.willResignActiveNotification, object: nil)
    center.addObserver(self, selector: #selector(becomeActive), name: UIApplication.didBecomeActiveNotification, object: nil)
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "getBrightness":
      result(Double(UIScreen.main.brightness))
    case "setBrightness":
      let value = args["value"] as? Double ?? -1
      requestedBrightness = value < 0 ? nil : CGFloat(min(1, max(0.05, value)))
      if requestedBrightness == nil { resignActive() } else { becomeActive() }
      result(nil)
    case "getBattery":
      let device = UIDevice.current
      let wasMonitoring = device.isBatteryMonitoringEnabled
      device.isBatteryMonitoringEnabled = true
      defer { device.isBatteryMonitoringEnabled = wasMonitoring }
      let level = device.batteryLevel
      guard level >= 0 else { return result(nil) }
      result(["level": Int((level * 100).rounded()),
              "charging": device.batteryState == .charging || device.batteryState == .full])
    case "listFontFamilies":
      result(UIFont.familyNames.sorted())
    case "isPipSupported":
      result(AVPictureInPictureController.isPictureInPictureSupported())
    case "setPipArmed":
      if args["armed"] as? Bool == true, let window = window {
        pictureInPicture.arm(in: window)
      } else {
        pictureInPicture.disarm()
      }
      result(nil)
    case "enterPip":
      result(pictureInPicture.start())
    case "pipActive":
      result(pictureInPicture.active)
    case "openPlayback":
      do {
        try activate()
        if !sessionOpen { bindCommands() }
        sessionOpen = true
        result(true)
      } catch {
        result(false)
      }
    case "nowPlaying":
      if sessionOpen { updatePlayback(args) }
      result(nil)
    case "closePlayback":
      closePlayback()
      result(nil)
    case "excludeDownloadsFromBackup":
      do {
        var folder = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
          appropriateFor: nil, create: true).appendingPathComponent("anilink_downloads", isDirectory: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        result(true)
      } catch { result(false) }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  @objc private func resignActive() {
    if let value = originalBrightness { UIScreen.main.brightness = value }
    originalBrightness = nil
  }

  @objc private func becomeActive() {
    guard UIApplication.shared.applicationState == .active,
          let value = requestedBrightness else { return }
    if originalBrightness == nil { originalBrightness = UIScreen.main.brightness }
    UIScreen.main.brightness = value
  }

  private func activate() throws {
    let audio = AVAudioSession.sharedInstance()
    try audio.setCategory(.playback, mode: .moviePlayback)
    try audio.setActive(true)
  }

  private func bindCommands() {
    let center = MPRemoteCommandCenter.shared()
    for (command, method) in [(center.playCommand, "play"), (center.pauseCommand, "pause"),
                              (center.togglePlayPauseCommand, "toggle"),
                              (center.changePlaybackPositionCommand, "seek")] {
      let token = command.addTarget { [weak self] event in
        let seconds = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime
        DispatchQueue.main.async {
          guard let self = self, self.sessionOpen else { return }
          self.channel.invokeMethod(method, arguments: seconds)
        }
        return .success
      }
      commands.append((command, token))
    }
  }

  private func updatePlayback(_ args: [String: Any]) {
    let playing = args["playing"] as? Bool ?? false
    if pictureInPicture.playing != playing {
      pictureInPicture.playing = playing
      if playing { try? activate() }
    }
    MPNowPlayingInfoCenter.default().nowPlayingInfo = [
      MPMediaItemPropertyTitle: args["title"] as? String ?? "AniLink Player",
      MPMediaItemPropertyPlaybackDuration: args["duration"] as? Double ?? 0,
      MPNowPlayingInfoPropertyElapsedPlaybackTime: args["position"] as? Double ?? 0,
      MPNowPlayingInfoPropertyPlaybackRate: playing ? (args["rate"] as? Double ?? 1) : 0
    ]
  }

  private func closePlayback() {
    sessionOpen = false
    resumeAfterInterruption = false
    pictureInPicture.disarm()
    pictureInPicture.playing = false
    for (command, token) in commands { command.removeTarget(token) }
    commands.removeAll()
    MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
  }

  @objc private func interruption(_ notification: Notification) {
    guard sessionOpen, let info = notification.userInfo,
          let raw = info[AVAudioSessionInterruptionTypeKey] as? UInt else { return }
    if raw == AVAudioSession.InterruptionType.began.rawValue {
      resumeAfterInterruption = pictureInPicture.playing
      channel.invokeMethod("pause", arguments: nil)
    } else {
      let options = AVAudioSession.InterruptionOptions(rawValue:
        info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
      if resumeAfterInterruption && options.contains(.shouldResume) &&
          (UIApplication.shared.applicationState == .active || pictureInPicture.active) {
        channel.invokeMethod("play", arguments: nil)
      }
      resumeAfterInterruption = false
    }
  }

  @objc private func routeChange(_ notification: Notification) {
    guard let raw = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
          raw == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue else { return }
    DispatchQueue.main.async { [weak self] in
      guard let self = self, self.sessionOpen else { return }
      self.resumeAfterInterruption = false
      self.channel.invokeMethod("pause", arguments: nil)
    }
  }
}
