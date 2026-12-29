import Cocoa
import CoreGraphics
import FlutterMacOS
import IOKit.pwr_mgt
import MediaPlayer
import QuartzCore
import WebKit

/// Metal-backed HDR/EDR NSView placed beneath Flutter's transparent view so
/// libmpv (`vo=gpu-next`, `target-colorspace-hint=yes`) renders true 10-bit
/// Extended Dynamic Range (EDR/XDR) HDR & Dolby Vision on macOS.
private final class FiraMetalHdrView: NSView {
  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    self.wantsLayer = true
    self.autoresizingMask = [.width, .height]
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func makeBackingLayer() -> CALayer {
    let metal = CAMetalLayer()
    metal.isOpaque = true
    metal.backgroundColor = NSColor.black.cgColor
    metal.pixelFormat = .rgba16Float
    metal.wantsExtendedDynamicRangeContent = true
    return metal
  }

  override func hitTest(_ point: NSPoint) -> NSView? {
    // Pass all pointer/scroll events through to Flutter's OSD & gesture layer.
    return nil
  }
}

/// Bounded, redirect-validated HTTP(S) artwork downloader for macOS Now Playing.
/// Blocks link-local / cloud metadata / unspecified targets while permitting
/// LAN & localhost personal media servers, and aborts responses > 5 MiB before
/// unbounded memory buffering.
private final class FiraArtworkUrlSessionDelegate: NSObject, URLSessionDataDelegate {
  static let maxArtworkBytes = 5 * 1024 * 1024
  private static let maxRedirects = 5

  private struct TaskState {
    var buffer = Data()
    var redirectCount = 0
    let completion: (Data?) -> Void
  }

  private var states: [Int: TaskState] = [:]

  static func isAllowedArtworkUrl(_ url: URL) -> Bool {
    guard let scheme = url.scheme?.lowercased(),
          scheme == "http" || scheme == "https",
          let rawHost = url.host?.trimmingCharacters(in: .whitespacesAndNewlines),
          !rawHost.isEmpty else {
      return false
    }
    var host = rawHost.lowercased()
    if host.hasPrefix("[") && host.hasSuffix("]") {
      host = String(host.dropFirst().dropLast())
    }
    if host == "0.0.0.0" || host == "::" ||
       host == "metadata.google.internal" ||
       host == "metadata.goog" ||
       host.hasSuffix(".internal") {
      return false
    }
    // Block IPv6 link-local (fe80::/10) and IPv4-mapped link-local/unspecified.
    if host.hasPrefix("fe8") || host.hasPrefix("fe9") ||
       host.hasPrefix("fea") || host.hasPrefix("feb") ||
       host.contains("::ffff:169.254.") || host.contains("::ffff:0.") {
      return false
    }
    let parts = host.split(separator: ".")
    if parts.count == 4,
       let a = Int(parts[0]), let b = Int(parts[1]),
       let c = Int(parts[2]), let d = Int(parts[3]),
       (0...255).contains(a), (0...255).contains(b),
       (0...255).contains(c), (0...255).contains(d) {
      // Block 0.0.0.0/8 (unspecified) and 169.254.0.0/16 (link-local / cloud metadata).
      if a == 0 || (a == 169 && b == 254) {
        return false
      }
    }
    return true
  }

  func register(task: URLSessionDataTask, completion: @escaping (Data?) -> Void) {
    states[task.taskIdentifier] = TaskState(completion: completion)
  }

  func urlSession(
    _ session: URLSession,
    task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest,
    completionHandler: @escaping (URLRequest?) -> Void
  ) {
    guard var state = states[task.taskIdentifier],
          state.redirectCount < Self.maxRedirects,
          let targetUrl = request.url,
          Self.isAllowedArtworkUrl(targetUrl) else {
      completionHandler(nil)
      return
    }
    state.redirectCount += 1
    states[task.taskIdentifier] = state
    completionHandler(request)
  }

  func urlSession(
    _ session: URLSession,
    dataTask: URLSessionDataTask,
    didReceive response: URLResponse,
    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
  ) {
    if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
      completionHandler(.cancel)
      return
    }
    if response.expectedContentLength > Int64(Self.maxArtworkBytes) {
      completionHandler(.cancel)
      return
    }
    completionHandler(.allow)
  }

  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
    guard var state = states[dataTask.taskIdentifier] else { return }
    if state.buffer.count + data.count > Self.maxArtworkBytes {
      states.removeValue(forKey: dataTask.taskIdentifier)
      dataTask.cancel()
      state.completion(nil)
      return
    }
    state.buffer.append(data)
    states[dataTask.taskIdentifier] = state
  }

  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
    guard let state = states.removeValue(forKey: task.taskIdentifier) else { return }
    if error == nil && !state.buffer.isEmpty {
      state.completion(state.buffer)
    } else {
      state.completion(nil)
    }
  }
}

/// Weak proxy so `WKUserContentController` never strongly retains the sniffer.
private final class FiraWeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
  weak var delegate: WKScriptMessageHandler?

  init(delegate: WKScriptMessageHandler) {
    self.delegate = delegate
  }

  func userContentController(
    _ userContentController: WKUserContentController,
    didReceive message: WKScriptMessage
  ) {
    delegate?.userContentController(userContentController, didReceive: message)
  }
}

/// Headless offscreen `WKWebView` stream sniffer for macOS (`dev.fira.player/kazumi_sniffer`).
/// Intercepts `fetch`, `XMLHttpRequest`, `<video>`/`<source>` elements, and navigation
/// responses to extract HLS/MP4/FLV/MKV/WebM playback URLs without popping up UI.
private final class FiraKazumiWebViewSniffer: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
  private static let handlerName = "firaSniffer"

  private static let adHostKeywords: [String] = [
    "doubleclick.net",
    "googlesyndication.com",
    "google-analytics.com",
    "googletagmanager.com",
    "adservice.google",
    "popads.net",
    "exoclick.com",
    "juicyads.com",
    "propellerads.com",
    "adnxs.com",
    "taboola.com",
    "outbrain.com",
    "mgid.com",
    "criteo.com",
    "pubmatic.com",
    "adsterra.com",
    "clickadu.com",
    "hilltopads.net",
    "trafficjunky.net",
    "admarvel.com",
    "baidustatic.com",
    "pos.baidu.com",
    "cnzz.com",
    "umeng.com",
  ]

  private static let adPathKeywords: [String] = [
    "/ads/",
    "/adserver/",
    "/ad_video",
    "preroll",
    "banner_ad",
    "vast.xml",
    "vpaid",
  ]

  private static let videoExtensions: Set<String> = [
    "m3u8", "mp4", "flv", "mkv", "webm",
  ]

  private static let nonVideoExtensions: Set<String> = [
    "ts", "m4s", "js", "css", "png", "jpg", "jpeg", "gif",
    "webp", "svg", "ico", "woff", "woff2", "ttf", "otf",
    "html", "htm", "json", "xml", "vtt", "srt",
  ]

  private static let hookScript: String = """
  (function() {
    if (window.__firaMacSniffHooked) return;
    window.__firaMacSniffHooked = true;

    function resolveUrl(raw) {
      if (typeof raw !== 'string') return '';
      var trimmed = raw.trim();
      if (!trimmed || trimmed.indexOf('blob:') === 0 || trimmed.indexOf('data:') === 0) return '';
      try {
        return new URL(trimmed, location.href).href;
      } catch (_) {
        return trimmed;
      }
    }

    function report(raw, mime) {
      try {
        var resolved = resolveUrl(raw);
        if (!resolved) return;
        if (resolved.indexOf('http://') !== 0 && resolved.indexOf('https://') !== 0) return;
        if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.firaSniffer) {
          window.webkit.messageHandlers.firaSniffer.postMessage({
            url: resolved,
            referer: document.referrer || location.href || '',
            mime: typeof mime === 'string' ? mime : ''
          });
        }
      } catch (_) {}
    }

    if (typeof window.fetch === 'function') {
      var origFetch = window.fetch;
      window.fetch = function(input, init) {
        var reqUrl = '';
        try {
          if (typeof input === 'string') {
            reqUrl = input;
          } else if (input && typeof input.url === 'string') {
            reqUrl = input.url;
          } else if (input && typeof input.href === 'string') {
            reqUrl = input.href;
          }
          if (reqUrl) report(reqUrl, '');
        } catch (_) {}
        var promise = origFetch.apply(this, arguments);
        if (promise && typeof promise.then === 'function') {
          promise.then(function(resp) {
            try {
              if (!resp) return;
              var ct = (resp.headers && resp.headers.get) ? (resp.headers.get('content-type') || '') : '';
              var finalUrl = resp.url || reqUrl;
              if (finalUrl) report(finalUrl, ct);
            } catch (_) {}
          }).catch(function() {});
        }
        return promise;
      };
    }

    if (window.XMLHttpRequest && window.XMLHttpRequest.prototype) {
      var origOpen = window.XMLHttpRequest.prototype.open;
      window.XMLHttpRequest.prototype.open = function(method, url) {
        try {
          if (typeof url === 'string') {
            this.__firaReqUrl = url;
            report(url, '');
          }
        } catch (_) {}
        return origOpen.apply(this, arguments);
      };
      var origSend = window.XMLHttpRequest.prototype.send;
      window.XMLHttpRequest.prototype.send = function() {
        try {
          this.addEventListener('readystatechange', function() {
            try {
              if (this.readyState >= 2) {
                var ct = this.getResponseHeader('content-type') || '';
                var u = this.responseURL || this.__firaReqUrl || '';
                if (u) report(u, ct);
              }
            } catch (_) {}
          });
        } catch (_) {}
        return origSend.apply(this, arguments);
      };
    }

    function scanMediaElements() {
      try {
        var videos = document.querySelectorAll('video');
        for (var i = 0; i < videos.length; i++) {
          var v = videos[i];
          try {
            v.muted = true;
            v.volume = 0;
          } catch (_) {}
          var vSrc = v.currentSrc || v.src || v.getAttribute('src') || '';
          if (vSrc) report(vSrc, '');
          var sources = v.querySelectorAll('source');
          for (var j = 0; j < sources.length; j++) {
            var sSrc = sources[j].src || sources[j].getAttribute('src') || '';
            var sType = sources[j].type || sources[j].getAttribute('type') || '';
            if (sSrc) report(sSrc, sType);
          }
        }
        var loose = document.querySelectorAll('source');
        for (var k = 0; k < loose.length; k++) {
          var lSrc = loose[k].src || loose[k].getAttribute('src') || '';
          var lType = loose[k].type || loose[k].getAttribute('type') || '';
          if (lSrc) report(lSrc, lType);
        }
      } catch (_) {}
    }

    document.addEventListener('DOMContentLoaded', scanMediaElements, true);
    document.addEventListener('loadedmetadata', scanMediaElements, true);
    document.addEventListener('loadstart', scanMediaElements, true);
    setInterval(scanMediaElements, 350);
  })();
  """

  private var webView: WKWebView?
  private var timeoutWorkItem: DispatchWorkItem?
  private var activeCompletion: (([String: Any]) -> Void)?
  private var adBlockerEnabled: Bool = true
  private var currentPageUrl: String = ""
  private var currentReferer: String = ""
  private var currentUserAgent: String = ""
  private var isFinished: Bool = true

  func sniff(
    url rawUrl: String,
    userAgent: String?,
    referer: String?,
    adBlocker: Bool,
    timeoutMs: Int,
    completion: @escaping ([String: Any]) -> Void
  ) {
    cancel()

    guard let targetUrl = URL(string: rawUrl), Self.isHttpUrl(targetUrl) else {
      completion(["error": "INVALID_URL", "usedNativeWebView": true])
      return
    }

    isFinished = false
    activeCompletion = completion
    adBlockerEnabled = adBlocker
    currentPageUrl = rawUrl
    currentReferer = (referer ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    currentUserAgent = (userAgent ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

    let clampedTimeoutMs = min(max(timeoutMs, 1_500), 45_000)

    let userContent = WKUserContentController()
    let script = WKUserScript(
      source: Self.hookScript,
      injectionTime: .atDocumentStart,
      forMainFrameOnly: false
    )
    userContent.addUserScript(script)
    userContent.add(FiraWeakScriptMessageHandler(delegate: self), name: Self.handlerName)

    let config = WKWebViewConfiguration()
    config.userContentController = userContent
    config.websiteDataStore = .nonPersistent()
    config.mediaTypesRequiringUserActionForPlayback = []
    config.suppressesIncrementalRendering = true

    let wv = WKWebView(frame: NSRect(x: 0, y: 0, width: 1280, height: 720), configuration: config)
    wv.navigationDelegate = self
    if !currentUserAgent.isEmpty {
      wv.customUserAgent = currentUserAgent
    }
    self.webView = wv

    let timeoutItem = DispatchWorkItem { [weak self] in
      self?.finish(with: [
        "error": "TIMEOUT",
        "usedNativeWebView": true,
      ])
    }
    self.timeoutWorkItem = timeoutItem
    DispatchQueue.main.asyncAfter(
      deadline: .now() + .milliseconds(clampedTimeoutMs),
      execute: timeoutItem
    )

    var request = URLRequest(
      url: targetUrl,
      cachePolicy: .reloadIgnoringLocalCacheData,
      timeoutInterval: Double(clampedTimeoutMs) / 1000.0
    )
    if !currentReferer.isEmpty,
       let refUrl = URL(string: currentReferer),
       Self.isHttpUrl(refUrl) {
      request.setValue(currentReferer, forHTTPHeaderField: "Referer")
    }
    wv.load(request)
  }

  func cancel() {
    if !isFinished {
      finish(with: [
        "error": "CANCELLED",
        "usedNativeWebView": true,
      ])
    } else {
      teardownWebView()
    }
  }

  private func finish(with payload: [String: Any]) {
    guard !isFinished else { return }
    isFinished = true
    timeoutWorkItem?.cancel()
    timeoutWorkItem = nil
    let completion = activeCompletion
    activeCompletion = nil
    teardownWebView()
    completion?(payload)
  }

  private func teardownWebView() {
    timeoutWorkItem?.cancel()
    timeoutWorkItem = nil
    if let wv = webView {
      wv.stopLoading()
      wv.navigationDelegate = nil
      wv.configuration.userContentController.removeScriptMessageHandler(forName: Self.handlerName)
      wv.configuration.userContentController.removeAllUserScripts()
      wv.loadHTMLString("", baseURL: nil)
      webView = nil
    }
  }

  private static func isHttpUrl(_ url: URL) -> Bool {
    guard let scheme = url.scheme?.lowercased(),
          scheme == "http" || scheme == "https",
          let host = url.host,
          !host.isEmpty else {
      return false
    }
    return true
  }

  private func isAdUrl(_ url: URL) -> Bool {
    guard adBlockerEnabled else { return false }
    let host = (url.host ?? "").lowercased()
    for kw in Self.adHostKeywords {
      if host == kw || host.hasSuffix(".\(kw)") || host.contains(kw) {
        return true
      }
    }
    let full = url.absoluteString.lowercased()
    for kw in Self.adPathKeywords {
      if full.contains(kw) {
        return true
      }
    }
    return false
  }

  private static func isVideoMimeType(_ rawMime: String?) -> Bool {
    guard let raw = rawMime?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
          !raw.isEmpty else {
      return false
    }
    let mime = raw.split(separator: ";").first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? raw
    if mime == "application/vnd.apple.mpegurl" || mime == "application/x-mpegurl" {
      return true
    }
    if mime.hasPrefix("video/") && mime != "video/mp2t" {
      return true
    }
    return false
  }

  private func isCandidateStream(url: URL, mimeType: String?) -> Bool {
    guard Self.isHttpUrl(url) else { return false }
    if isAdUrl(url) { return false }

    let ext = url.pathExtension.lowercased()
    if Self.nonVideoExtensions.contains(ext) {
      return false
    }
    if Self.videoExtensions.contains(ext) {
      return true
    }
    let lower = url.absoluteString.lowercased()
    if lower.contains(".m3u8?") || lower.contains(".m3u8#") ||
       lower.contains(".mp4?") || lower.contains(".flv?") ||
       lower.contains(".mkv?") || lower.contains(".webm?") {
      return true
    }
    if Self.isVideoMimeType(mimeType) {
      return true
    }
    return false
  }

  private func completeWithStream(_ streamUrl: String, referer candidateReferer: String?) {
    var resolvedReferer = currentReferer
    if let candidate = candidateReferer?.trimmingCharacters(in: .whitespacesAndNewlines),
       !candidate.isEmpty,
       let refUrl = URL(string: candidate),
       Self.isHttpUrl(refUrl) {
      resolvedReferer = candidate
    }
    if resolvedReferer.isEmpty {
      resolvedReferer = currentPageUrl
    }
    finish(with: [
      "streamUrl": streamUrl,
      "referer": resolvedReferer,
      "userAgent": currentUserAgent,
      "usedNativeWebView": true,
    ])
  }

  // MARK: - WKScriptMessageHandler

  func userContentController(
    _ userContentController: WKUserContentController,
    didReceive message: WKScriptMessage
  ) {
    guard !isFinished, message.name == Self.handlerName else { return }
    guard let dict = message.body as? [String: Any],
          let rawUrl = dict["url"] as? String,
          let url = URL(string: rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)) else {
      return
    }
    let mime = dict["mime"] as? String
    if isCandidateStream(url: url, mimeType: mime) {
      completeWithStream(url.absoluteString, referer: dict["referer"] as? String)
    }
  }

  // MARK: - WKNavigationDelegate

  func webView(
    _ webView: WKWebView,
    decidePolicyFor navigationAction: WKNavigationAction,
    decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
  ) {
    guard !isFinished else {
      decisionHandler(.cancel)
      return
    }
    guard let url = navigationAction.request.url else {
      decisionHandler(.cancel)
      return
    }
    let scheme = (url.scheme ?? "").lowercased()
    if scheme != "http" && scheme != "https" &&
       scheme != "about" && scheme != "blob" && scheme != "data" {
      decisionHandler(.cancel)
      return
    }
    if Self.isHttpUrl(url) {
      if adBlockerEnabled && navigationAction.targetFrame?.isMainFrame == false && isAdUrl(url) {
        decisionHandler(.cancel)
        return
      }
      if isCandidateStream(url: url, mimeType: nil) {
        decisionHandler(.cancel)
        completeWithStream(
          url.absoluteString,
          referer: navigationAction.request.value(forHTTPHeaderField: "Referer")
        )
        return
      }
    }
    decisionHandler(.allow)
  }

  func webView(
    _ webView: WKWebView,
    decidePolicyFor navigationResponse: WKNavigationResponse,
    decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void
  ) {
    guard !isFinished else {
      decisionHandler(.cancel)
      return
    }
    if let url = navigationResponse.response.url {
      let headerContentType = (navigationResponse.response as? HTTPURLResponse)?
        .value(forHTTPHeaderField: "Content-Type")
      let mime = headerContentType ?? navigationResponse.response.mimeType
      if isCandidateStream(url: url, mimeType: mime) {
        decisionHandler(.cancel)
        completeWithStream(url.absoluteString, referer: nil)
        return
      }
    }
    decisionHandler(.allow)
  }
}

class MainFlutterWindow: NSWindow, NSDraggingDestination {
  static weak var activeWindow: MainFlutterWindow?

  private var hdrSurfaceChannel: FlutterMethodChannel?
  private var hdrSurfaceView: FiraMetalHdrView?
  private weak var flutterVC: FlutterViewController?

  // "dev.fira.player/desktop_platform": macOS AFR, Now Playing, Desktop PiP, and Wakelock.
  private var desktopPlatformChannel: FlutterMethodChannel?
  private var kazumiSnifferChannel: FlutterMethodChannel?
  private var kazumiSniffer: FiraKazumiWebViewSniffer?
  private var deepLinkChannel: FlutterMethodChannel?
  private var fileDropChannel: FlutterMethodChannel?
  private var launchChannelsReady: Bool = false
  private var fileDropChannelReady: Bool = false
  private var pendingInitialDeepLink: String?
  private var pendingInitialOpenedFiles: [String] = []
  private var pendingFileDropFlushScheduled: Bool = false
  private var pendingFileDropFlushAttempts: Int = 0

  // IOKit display sleep wakelock assertion ID (kIOPMNullAssertionID == 0).
  private var keepScreenOnAssertionID: IOPMAssertionID = IOPMAssertionID(kIOPMNullAssertionID)

  // Auto Frame-Rate (AFR) saved CGDisplayMode for guaranteed restore.
  private var savedDisplayID: CGDirectDisplayID?
  private var savedDisplayMode: CGDisplayMode?

  // MPNowPlayingInfoCenter + MPRemoteCommandCenter state.
  private var remoteCommandTargets: [(MPRemoteCommand, Any)] = []
  private var nowPlayingTitle: String = "Fira Player"
  private var nowPlayingSubtitle: String = ""
  private var nowPlayingDurationMs: Int64 = 0
  private var nowPlayingArtworkSource: String = ""
  private var nowPlayingArtwork: MPMediaItemArtwork?
  private var artworkLoadTask: URLSessionDataTask?
  private var artworkSessionDelegate: FiraArtworkUrlSessionDelegate?
  private var artworkSessionQueue: OperationQueue?
  private var artworkUrlSession: URLSession?
  private var artworkGeneration: UInt64 = 0

  // Aspect-locked frameless Desktop PiP state.
  private var isDesktopPipActive: Bool = false
  private var fullScreenExitObserver: NSObjectProtocol?
  private var pendingPipAspectRatio: Double?
  private var savedPipFrame: NSRect?
  private var savedPipStyleMask: NSWindow.StyleMask?
  private var savedPipLevel: NSWindow.Level?
  private var savedPipCollectionBehavior: NSWindow.CollectionBehavior?
  private var savedPipMinSize: NSSize?
  private var savedPipContentAspectRatio: NSSize?
  private var savedPipTitleVisibility: NSWindow.TitleVisibility?
  private var savedPipTitlebarAppearsTransparent: Bool?
  private var savedPipMovableByBackground: Bool?

  override var canBecomeKey: Bool {
    return isDesktopPipActive ? true : super.canBecomeKey
  }

  override var canBecomeMain: Bool {
    return isDesktopPipActive ? true : super.canBecomeMain
  }

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    self.flutterVC = flutterViewController
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    // Sleek transparent full-size content titlebar preserving native traffic
    // lights and titlebar drag while letting Flutter render edge-to-edge.
    self.styleMask.insert(.fullSizeContentView)
    self.titlebarAppearsTransparent = true
    self.titleVisibility = .hidden
    self.isMovableByWindowBackground = false
    self.title = "Fira Player"
    self.minSize = NSSize(width: 960, height: 620)

    MainFlutterWindow.activeWindow = self
    RegisterGeneratedPlugins(registry: flutterViewController)
    setupNativeHdrSurfaceChannel(flutterViewController: flutterViewController)
    setupDesktopPlatformChannel(flutterViewController: flutterViewController)
    setupKazumiSnifferChannel(flutterViewController: flutterViewController)
    setupLaunchChannels(flutterViewController: flutterViewController)

    super.awakeFromNib()
  }

  override func close() {
    cleanupDesktopPlatformState()
    super.close()
  }

  deinit {
    if Thread.isMainThread {
      cleanupDesktopPlatformState()
    } else {
      _ = setKeepScreenOn(false)
      _ = restoreDisplayMode()
    }
  }

  func cleanupDesktopPlatformState() {
    if Thread.isMainThread {
      _ = setKeepScreenOn(false)
      kazumiSniffer?.cancel()
      cancelPendingFullScreenPip()
      _ = exitDesktopPip()
      _ = restoreDisplayMode()
      teardownRemoteCommands()
      invalidateArtworkSession()
    } else {
      DispatchQueue.main.sync {
        _ = self.setKeepScreenOn(false)
        self.kazumiSniffer?.cancel()
        self.cancelPendingFullScreenPip()
        _ = self.exitDesktopPip()
        _ = self.restoreDisplayMode()
        self.teardownRemoteCommands()
        self.invalidateArtworkSession()
      }
    }
  }

  // MARK: - macOS Deep Link (`fira://`) & Opened Video Files Forwarding

  private func setupLaunchChannels(flutterViewController: FlutterViewController) {
    if let appDelegate = NSApp.delegate as? AppDelegate {
      if let bufferedUri = appDelegate.consumePendingDeepLink() {
        pendingInitialDeepLink = bufferedUri
      }
      let bufferedFiles = appDelegate.consumePendingOpenedFilePaths()
      if !bufferedFiles.isEmpty {
        pendingInitialOpenedFiles.append(contentsOf: bufferedFiles)
      }
    }

    let messenger = flutterViewController.engine.binaryMessenger
    let deepLink = FlutterMethodChannel(
      name: "dev.fira.player/deep_link",
      binaryMessenger: messenger
    )
    self.deepLinkChannel = deepLink
    deepLink.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(nil)
        return
      }
      if call.method == "getInitialDeepLink" {
        self.launchChannelsReady = true
        let initial = self.pendingInitialDeepLink
        self.pendingInitialDeepLink = nil
        result(initial)
      } else {
        result(FlutterMethodNotImplemented)
      }
    }

    let fileDrop = FlutterMethodChannel(
      name: "dev.fira.player/file_drop",
      binaryMessenger: messenger
    )
    self.fileDropChannel = fileDrop
    fileDrop.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result([])
        return
      }
      if call.method == "getInitialFiles" {
        self.fileDropChannelReady = true
        let drained = self.pendingInitialOpenedFiles
        self.pendingInitialOpenedFiles.removeAll()
        result(drained)
      } else {
        result(FlutterMethodNotImplemented)
      }
    }
    self.registerForDraggedTypes([.fileURL])
    if !self.pendingInitialOpenedFiles.isEmpty {
      self.schedulePendingOpenedFilesFlush(delay: 0.25)
    }
  }

  // MARK: - macOS Drag-and-Drop (`NSDraggingDestination`)

  func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    let pasteboard = sender.draggingPasteboard
    let canRead = pasteboard.canReadObject(
      forClasses: [NSURL.self],
      options: [.urlReadingFileURLsOnly: true]
    )
    return canRead ? .copy : []
  }

  func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
    return draggingEntered(sender)
  }

  func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    let pasteboard = sender.draggingPasteboard
    guard let urls = pasteboard.readObjects(
      forClasses: [NSURL.self],
      options: [.urlReadingFileURLsOnly: true]
    ) as? [URL], !urls.isEmpty else {
      return false
    }
    let paths = urls
      .filter { $0.isFileURL }
      .map { $0.path.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
    guard !paths.isEmpty else {
      return false
    }
    DispatchQueue.main.async { [weak self] in
      guard let self = self else { return }
      self.deliverOrBufferOpenedFiles(paths)
      self.makeKeyAndOrderFront(nil)
      NSApp.activate(ignoringOtherApps: true)
    }
    return true
  }

  private func deliverOrBufferOpenedFiles(_ paths: [String]) {
    guard !paths.isEmpty else { return }
    guard let channel = self.fileDropChannel else {
      self.pendingInitialOpenedFiles.append(contentsOf: paths)
      return
    }
    if self.fileDropChannelReady {
      channel.invokeMethod("onFilesDropped", arguments: paths)
      return
    }
    // Deliver directly over file_drop without waiting for deep_link.getInitialDeepLink;
    // if Dart has not yet attached its file_drop handler, re-buffer and retry cleanly.
    channel.invokeMethod("onFilesDropped", arguments: paths) { [weak self] response in
      guard let self = self else { return }
      let isNotImplemented: Bool = {
        guard let respObj = response as? NSObject,
              let sentinel = FlutterMethodNotImplemented as? NSObject else {
          return false
        }
        return respObj === sentinel
      }()
      if isNotImplemented || response is FlutterError {
        self.pendingInitialOpenedFiles.append(contentsOf: paths)
        self.schedulePendingOpenedFilesFlush(delay: 0.3)
      } else {
        self.fileDropChannelReady = true
      }
    }
  }

  private func schedulePendingOpenedFilesFlush(delay: TimeInterval) {
    guard !pendingFileDropFlushScheduled, !pendingInitialOpenedFiles.isEmpty else { return }
    guard pendingFileDropFlushAttempts < 20 else { return }
    pendingFileDropFlushScheduled = true
    pendingFileDropFlushAttempts += 1
    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
      guard let self = self else { return }
      self.pendingFileDropFlushScheduled = false
      self.flushPendingOpenedFiles()
    }
  }

  private func flushPendingOpenedFiles() {
    guard !pendingInitialOpenedFiles.isEmpty else { return }
    guard let channel = self.fileDropChannel else { return }
    let paths = pendingInitialOpenedFiles
    pendingInitialOpenedFiles.removeAll()
    channel.invokeMethod("onFilesDropped", arguments: paths) { [weak self] response in
      guard let self = self else { return }
      let isNotImplemented: Bool = {
        guard let respObj = response as? NSObject,
              let sentinel = FlutterMethodNotImplemented as? NSObject else {
          return false
        }
        return respObj === sentinel
      }()
      if isNotImplemented || response is FlutterError {
        self.pendingInitialOpenedFiles.insert(contentsOf: paths, at: 0)
        self.schedulePendingOpenedFilesFlush(delay: 0.35)
      } else {
        self.fileDropChannelReady = true
        self.pendingFileDropFlushAttempts = 0
      }
    }
  }

  func handleIncomingDeepLink(_ rawUri: String) {
    let trimmed = rawUri.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    DispatchQueue.main.async { [weak self] in
      guard let self = self else { return }
      if self.launchChannelsReady, let channel = self.deepLinkChannel {
        channel.invokeMethod("onDeepLink", arguments: trimmed)
      } else {
        self.pendingInitialDeepLink = trimmed
      }
      self.makeKeyAndOrderFront(nil)
      NSApp.activate(ignoringOtherApps: true)
    }
  }

  func handleOpenedFiles(_ paths: [String]) {
    let validPaths = paths
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
    guard !validPaths.isEmpty else { return }
    DispatchQueue.main.async { [weak self] in
      guard let self = self else { return }
      self.deliverOrBufferOpenedFiles(validPaths)
      self.makeKeyAndOrderFront(nil)
      NSApp.activate(ignoringOtherApps: true)
    }
  }

  // MARK: - Native HDR Surface Channel

  private func setupNativeHdrSurfaceChannel(flutterViewController: FlutterViewController) {
    let channel = FlutterMethodChannel(
      name: "dev.fira.player/native_hdr_surface",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    self.hdrSurfaceChannel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(nil)
        return
      }
      switch call.method {
      case "attach":
        DispatchQueue.main.async {
          result(self.attachHdrSurface())
        }
      case "setRect":
        if let args = call.arguments as? [String: Any],
           let view = self.hdrSurfaceView,
           let contentBounds = self.contentView?.bounds {
          let scale = self.backingScaleFactor
          let left = CGFloat((args["left"] as? NSNumber)?.doubleValue ?? 0) / scale
          let top = CGFloat((args["top"] as? NSNumber)?.doubleValue ?? 0) / scale
          let width = max(1, CGFloat((args["width"] as? NSNumber)?.doubleValue ?? 1) / scale)
          let height = max(1, CGFloat((args["height"] as? NSNumber)?.doubleValue ?? 1) / scale)
          // AppKit uses bottom-left origin; invert Y from Flutter top-left coordinates.
          let y = max(0, contentBounds.height - top - height)
          DispatchQueue.main.async {
            view.frame = NSRect(x: left, y: y, width: width, height: height)
          }
        }
        result(true)
      case "setVisible":
        let visible = (call.arguments as? [String: Any])?["visible"] as? Bool ?? true
        DispatchQueue.main.async {
          self.hdrSurfaceView?.isHidden = !visible
        }
        result(true)
      case "detach":
        DispatchQueue.main.async {
          self.detachHdrSurface()
        }
        result(true)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func attachHdrSurface() -> [String: Any] {
    detachHdrSurface()
    guard let contentView = self.contentView else {
      return ["supported": false, "backend": "metal"]
    }
    let metalView = FiraMetalHdrView(frame: contentView.bounds)
    contentView.addSubview(metalView, positioned: .below, relativeTo: nil)
    self.hdrSurfaceView = metalView
    self.flutterVC?.backgroundColor = .clear
    self.backgroundColor = .black

    let edrPotential = self.screen?.maximumPotentialExtendedDynamicRangeColorComponentValue ?? 1.0
    let wid = Int(bitPattern: Unmanaged.passUnretained(metalView).toOpaque())
    return [
      "supported": true,
      "wid": wid,
      "backend": "metal",
      "hdrDisplayActive": edrPotential > 1.0,
      "maxLuminanceNits": Double(edrPotential * 100.0),
      "isQualcommAdreno": false,
    ]
  }

  private func detachHdrSurface() {
    hdrSurfaceView?.removeFromSuperview()
    hdrSurfaceView = nil
    flutterVC?.backgroundColor = .windowBackgroundColor
  }

  // MARK: - Desktop Platform Parity Channel (AFR, Now Playing, Desktop PiP)

  private func setupDesktopPlatformChannel(flutterViewController: FlutterViewController) {
    let channel = FlutterMethodChannel(
      name: "dev.fira.player/desktop_platform",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    self.desktopPlatformChannel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(false)
        return
      }
      let args = call.arguments as? [String: Any] ?? [:]
      switch call.method {
      case "setAutoFrameRate":
        let fps = (args["fps"] as? NSNumber)?.doubleValue ?? 0.0
        DispatchQueue.main.async {
          result(self.setAutoFrameRate(fps: fps))
        }
      case "restoreDisplayMode":
        DispatchQueue.main.async {
          result(self.restoreDisplayMode())
        }
      case "setKeepScreenOn":
        let keepOn = (args["keepOn"] as? Bool) ?? false
        DispatchQueue.main.async {
          result(self.setKeepScreenOn(keepOn))
        }
      case "startMediaSession":
        DispatchQueue.main.async {
          result(self.startMediaSession(args: args))
        }
      case "updateMediaSession":
        DispatchQueue.main.async {
          result(self.updateMediaSession(args: args))
        }
      case "stopMediaSession":
        DispatchQueue.main.async {
          result(self.stopMediaSession())
        }
      case "enterDesktopPip":
        let ratio = (args["aspectRatio"] as? NSNumber)?.doubleValue ?? (16.0 / 9.0)
        DispatchQueue.main.async {
          result(self.enterDesktopPip(aspectRatio: ratio))
        }
      case "exitDesktopPip":
        DispatchQueue.main.async {
          result(self.exitDesktopPip())
        }
      case "isDesktopPipActive":
        DispatchQueue.main.async {
          result(self.isDesktopPipActive)
        }
      case "startWindowDrag":
        DispatchQueue.main.async {
          if let event = NSApp.currentEvent, self.isDesktopPipActive {
            self.performDrag(with: event)
            result(true)
          } else {
            result(false)
          }
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  // MARK: - Display Wakelock (IOKit IOPMAssertion)

  private func setKeepScreenOn(_ keepOn: Bool) -> Bool {
    if keepOn {
      if keepScreenOnAssertionID != IOPMAssertionID(kIOPMNullAssertionID) {
        return true
      }
      var assertionID: IOPMAssertionID = IOPMAssertionID(kIOPMNullAssertionID)
      let status = IOPMAssertionCreateWithName(
        kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
        IOPMAssertionLevel(kIOPMAssertionLevelOn),
        "Fira Player video playback" as CFString,
        &assertionID
      )
      if status == kIOReturnSuccess {
        keepScreenOnAssertionID = assertionID
        return true
      }
      return false
    } else {
      if keepScreenOnAssertionID == IOPMAssertionID(kIOPMNullAssertionID) {
        return true
      }
      let id = keepScreenOnAssertionID
      keepScreenOnAssertionID = IOPMAssertionID(kIOPMNullAssertionID)
      let status = IOPMAssertionRelease(id)
      return status == kIOReturnSuccess
    }
  }

  // MARK: - Headless WKWebView Kazumi Sniffer Channel

  private func setupKazumiSnifferChannel(flutterViewController: FlutterViewController) {
    let sniffer = FiraKazumiWebViewSniffer()
    self.kazumiSniffer = sniffer
    let channel = FlutterMethodChannel(
      name: "dev.fira.player/kazumi_sniffer",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    self.kazumiSnifferChannel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(["error": "WINDOW_RELEASED", "usedNativeWebView": true])
        return
      }
      let args = call.arguments as? [String: Any] ?? [:]
      switch call.method {
      case "sniffVideoUrl", "sniffUrl":
        let rawUrl = (args["url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !rawUrl.isEmpty,
              let parsed = URL(string: rawUrl),
              let scheme = parsed.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
          result(
            FlutterError(
              code: "INVALID_URL",
              message: "Valid http(s) URL is required",
              details: nil
            )
          )
          return
        }
        let userAgent = args["userAgent"] as? String
        let referer = args["referer"] as? String
        let adBlocker = (args["adBlocker"] as? Bool) ?? true
        let timeoutMs = (args["timeoutMs"] as? NSNumber)?.intValue ?? 15_000
        DispatchQueue.main.async {
          self.kazumiSniffer?.sniff(
            url: rawUrl,
            userAgent: userAgent,
            referer: referer,
            adBlocker: adBlocker,
            timeoutMs: timeoutMs
          ) { payload in
            result(payload)
          }
        }
      case "cancelSniff":
        DispatchQueue.main.async {
          self.kazumiSniffer?.cancel()
          result(true)
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  // MARK: - Auto Frame-Rate (CGDisplayCopyAllDisplayModes / CGDisplaySetDisplayMode)

  private func currentDisplayID() -> CGDirectDisplayID {
    if let screenNumber = self.screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
      return CGDirectDisplayID(screenNumber.uint32Value)
    }
    return CGMainDisplayID()
  }

  private func setAutoFrameRate(fps: Double) -> [String: Any] {
    guard fps.isFinite, fps >= 10.0, fps <= 240.0 else {
      return [
        "matched": false,
        "appliedHz": 0.0,
        "originalHz": 0.0,
        "strategy": "invalid_fps",
      ]
    }

    let displayID = currentDisplayID()
    if let prevID = savedDisplayID, prevID != displayID {
      _ = restoreDisplayMode()
    }

    guard let currentMode = CGDisplayCopyDisplayMode(displayID) else {
      return [
        "matched": false,
        "appliedHz": 0.0,
        "originalHz": 0.0,
        "strategy": "display_mode_unavailable",
      ]
    }

    let originalHz = savedDisplayMode?.refreshRate ?? currentMode.refreshRate
    let options: CFDictionary = [
      kCGDisplayShowDuplicateLowResolutionModes as String: true,
    ] as CFDictionary
    guard let allModes = CGDisplayCopyAllDisplayModes(displayID, options) as? [CGDisplayMode] else {
      return [
        "matched": false,
        "appliedHz": 0.0,
        "originalHz": originalHz,
        "strategy": "modes_unavailable",
      ]
    }

    var bestMode: CGDisplayMode?
    var bestPrecise = false
    var bestMultiple = Int.max
    var bestRelError = Double.greatestFiniteMagnitude

    for mode in allModes {
      guard mode.isUsableForDesktopGUI(),
            mode.width == currentMode.width,
            mode.height == currentMode.height,
            mode.pixelWidth == currentMode.pixelWidth,
            mode.pixelHeight == currentMode.pixelHeight else {
        continue
      }
      let hz = mode.refreshRate
      guard hz.isFinite, hz >= 15.0, hz <= 480.0, hz >= fps * 0.99 else {
        continue
      }
      let multiple = Int((hz / fps).rounded())
      guard multiple >= 1, multiple <= 8 else { continue }
      let expected = Double(multiple) * fps
      let relError = abs(hz - expected) / expected
      guard relError <= 0.005 else { continue }

      let isPrecise = relError <= 0.0005
      let isBetter: Bool
      if bestMode == nil {
        isBetter = true
      } else if isPrecise != bestPrecise {
        isBetter = isPrecise
      } else if multiple != bestMultiple {
        isBetter = multiple < bestMultiple
      } else {
        isBetter = relError < bestRelError
      }

      if isBetter {
        bestMode = mode
        bestPrecise = isPrecise
        bestMultiple = multiple
        bestRelError = relError
      }
    }

    guard let chosenMode = bestMode else {
      return [
        "matched": false,
        "appliedHz": 0.0,
        "originalHz": originalHz,
        "strategy": "no_matching_mode",
      ]
    }

    if abs(chosenMode.refreshRate - currentMode.refreshRate) < 0.05 {
      return [
        "matched": true,
        "appliedHz": chosenMode.refreshRate,
        "originalHz": originalHz,
        "strategy": "already_matched",
      ]
    }

    if savedDisplayMode == nil {
      savedDisplayID = displayID
      savedDisplayMode = currentMode
    }

    let err = CGDisplaySetDisplayMode(displayID, chosenMode, nil)
    if err != .success {
      if savedDisplayMode?.refreshRate == currentMode.refreshRate {
        savedDisplayID = nil
        savedDisplayMode = nil
      }
      return [
        "matched": false,
        "appliedHz": 0.0,
        "originalHz": originalHz,
        "strategy": "cgdisplay_set_failed",
      ]
    }

    return [
      "matched": true,
      "appliedHz": chosenMode.refreshRate,
      "originalHz": originalHz,
      "strategy": "macos_cgdisplay",
    ]
  }

  private func restoreDisplayMode() -> Bool {
    guard let displayID = savedDisplayID, let originalMode = savedDisplayMode else {
      return true
    }
    savedDisplayID = nil
    savedDisplayMode = nil
    let err = CGDisplaySetDisplayMode(displayID, originalMode, nil)
    return err == .success
  }

  // MARK: - macOS MPNowPlayingInfoCenter + MPRemoteCommandCenter

  private func ensureRemoteCommandsRegistered() {
    guard remoteCommandTargets.isEmpty else { return }
    let commands = MPRemoteCommandCenter.shared()

    let register: (MPRemoteCommand, @escaping (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus) -> Void = {
      [weak self] command, handler in
      let token = command.addTarget(handler: handler)
      self?.remoteCommandTargets.append((command, token))
    }

    register(commands.playCommand) { [weak self] _ in
      self?.emitMediaAction(["type": "play"])
      return .success
    }
    register(commands.pauseCommand) { [weak self] _ in
      self?.emitMediaAction(["type": "pause"])
      return .success
    }
    register(commands.togglePlayPauseCommand) { [weak self] _ in
      self?.emitMediaAction(["type": "togglePlayPause"])
      return .success
    }
    register(commands.nextTrackCommand) { [weak self] _ in
      self?.emitMediaAction(["type": "next"])
      return .success
    }
    register(commands.previousTrackCommand) { [weak self] _ in
      self?.emitMediaAction(["type": "previous"])
      return .success
    }
    register(commands.stopCommand) { [weak self] _ in
      self?.emitMediaAction(["type": "stop"])
      return .success
    }
    register(commands.changePlaybackPositionCommand) { [weak self] event in
      guard let posEvent = event as? MPChangePlaybackPositionCommandEvent else {
        return .commandFailed
      }
      let posMs = max(Int64(0), Int64((posEvent.positionTime * 1000.0).rounded()))
      self?.emitMediaAction(["type": "seekTo", "positionMs": posMs])
      return .success
    }
    commands.skipForwardCommand.preferredIntervals = [NSNumber(value: 10)]
    register(commands.skipForwardCommand) { [weak self] _ in
      self?.emitMediaAction(["type": "seekRelative", "offsetMs": Int64(10000)])
      return .success
    }
    commands.skipBackwardCommand.preferredIntervals = [NSNumber(value: 10)]
    register(commands.skipBackwardCommand) { [weak self] _ in
      self?.emitMediaAction(["type": "seekRelative", "offsetMs": Int64(-10000)])
      return .success
    }
  }

  private func teardownRemoteCommands() {
    clearNowPlayingArtwork()
    for (command, token) in remoteCommandTargets {
      command.removeTarget(token)
      command.isEnabled = false
    }
    remoteCommandTargets.removeAll()
    let center = MPNowPlayingInfoCenter.default()
    center.nowPlayingInfo = nil
    center.playbackState = .stopped
  }

  private func invalidateArtworkSession() {
    artworkLoadTask?.cancel()
    artworkLoadTask = nil
    artworkUrlSession?.invalidateAndCancel()
    artworkUrlSession = nil
    artworkSessionDelegate = nil
    artworkSessionQueue = nil
  }

  private func ensureArtworkSession() -> (URLSession, FiraArtworkUrlSessionDelegate, OperationQueue) {
    if let session = artworkUrlSession,
       let delegate = artworkSessionDelegate,
       let queue = artworkSessionQueue {
      return (session, delegate, queue)
    }
    let delegate = FiraArtworkUrlSessionDelegate()
    let queue = OperationQueue()
    queue.maxConcurrentOperationCount = 1
    queue.qualityOfService = .utility
    let config = URLSessionConfiguration.ephemeral
    config.timeoutIntervalForRequest = 8.0
    config.timeoutIntervalForResource = 12.0
    let session = URLSession(configuration: config, delegate: delegate, delegateQueue: queue)
    artworkSessionDelegate = delegate
    artworkSessionQueue = queue
    artworkUrlSession = session
    return (session, delegate, queue)
  }

  private func clearNowPlayingArtwork() {
    artworkLoadTask?.cancel()
    artworkLoadTask = nil
    artworkGeneration &+= 1
    nowPlayingArtworkSource = ""
    nowPlayingArtwork = nil
  }

  private func updateNowPlayingArtworkIfNeeded(from args: [String: Any], resetIfMissing: Bool) {
    let rawSource = (args["artworkUrl"] as? String) ?? (args["artworkPath"] as? String)
    guard let raw = rawSource else {
      if resetIfMissing {
        clearNowPlayingArtwork()
      }
      return
    }
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty {
      clearNowPlayingArtwork()
      return
    }
    if trimmed == nowPlayingArtworkSource {
      return
    }

    artworkLoadTask?.cancel()
    artworkLoadTask = nil
    artworkGeneration &+= 1
    let currentGen = artworkGeneration
    nowPlayingArtworkSource = trimmed
    nowPlayingArtwork = nil

    let applyImage: (NSImage?) -> Void = { [weak self] image in
      guard let image = image, image.size.width > 0, image.size.height > 0 else { return }
      let artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
      DispatchQueue.main.async { [weak self] in
        guard let self = self, self.artworkGeneration == currentGen else { return }
        self.nowPlayingArtwork = artwork
        let center = MPNowPlayingInfoCenter.default()
        if var info = center.nowPlayingInfo {
          info[MPMediaItemPropertyArtwork] = artwork
          center.nowPlayingInfo = info
        }
      }
    }

    let lower = trimmed.lowercased()
    if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
      guard let url = URL(string: trimmed),
            FiraArtworkUrlSessionDelegate.isAllowedArtworkUrl(url) else {
        return
      }
      var request = URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 8.0)
      request.httpMethod = "GET"
      let (session, delegate, queue) = ensureArtworkSession()
      let task = session.dataTask(with: request)
      artworkLoadTask = task
      queue.addOperation {
        guard task.state != .canceling && task.state != .completed else { return }
        delegate.register(task: task) { data in
          guard let data = data, !data.isEmpty else { return }
          applyImage(NSImage(data: data))
        }
        task.resume()
      }
    } else {
      DispatchQueue.global(qos: .utility).async {
        let image: NSImage?
        if lower.hasPrefix("file://"), let fileUrl = URL(string: trimmed) {
          image = NSImage(contentsOf: fileUrl)
        } else {
          image = NSImage(contentsOfFile: trimmed)
        }
        applyImage(image)
      }
    }
  }

  private func emitMediaAction(_ payload: [String: Any]) {
    DispatchQueue.main.async { [weak self] in
      self?.desktopPlatformChannel?.invokeMethod("onMediaAction", arguments: payload)
    }
  }

  private func startMediaSession(args: [String: Any]) -> Bool {
    ensureRemoteCommandsRegistered()
    if let title = args["title"] as? String, !title.isEmpty {
      nowPlayingTitle = title
    } else {
      nowPlayingTitle = "Fira Player"
    }
    nowPlayingSubtitle = args["subtitle"] as? String ?? ""
    nowPlayingDurationMs = (args["durationMs"] as? NSNumber)?.int64Value ?? 0
    updateNowPlayingArtworkIfNeeded(from: args, resetIfMissing: true)
    return applyNowPlayingState(args: args)
  }

  private func updateMediaSession(args: [String: Any]) -> Bool {
    ensureRemoteCommandsRegistered()
    if let title = args["title"] as? String, !title.isEmpty {
      nowPlayingTitle = title
    }
    if let subtitle = args["subtitle"] as? String {
      nowPlayingSubtitle = subtitle
    }
    if let duration = (args["durationMs"] as? NSNumber)?.int64Value {
      nowPlayingDurationMs = duration
    }
    updateNowPlayingArtworkIfNeeded(from: args, resetIfMissing: false)
    return applyNowPlayingState(args: args)
  }

  private func applyNowPlayingState(args: [String: Any]) -> Bool {
    let isPlaying = args["isPlaying"] as? Bool ?? false
    let positionMs = max(Int64(0), (args["positionMs"] as? NSNumber)?.int64Value ?? 0)
    let rawSpeed = (args["speed"] as? NSNumber)?.doubleValue ?? 1.0
    let speed = (rawSpeed.isFinite && rawSpeed > 0.0) ? rawSpeed : 1.0
    let canSkipNext = args["canSkipNext"] as? Bool ?? false
    let canSkipPrev = args["canSkipPrev"] as? Bool ?? false

    var info: [String: Any] = [
      MPMediaItemPropertyTitle: nowPlayingTitle,
      MPNowPlayingInfoPropertyElapsedPlaybackTime: Double(positionMs) / 1000.0,
      MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? speed : 0.0,
      MPNowPlayingInfoPropertyDefaultPlaybackRate: speed,
      MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.video.rawValue,
    ]
    if !nowPlayingSubtitle.isEmpty {
      info[MPMediaItemPropertyArtist] = nowPlayingSubtitle
    }
    if nowPlayingDurationMs > 0 {
      info[MPMediaItemPropertyPlaybackDuration] = Double(nowPlayingDurationMs) / 1000.0
    }
    if let artwork = nowPlayingArtwork {
      info[MPMediaItemPropertyArtwork] = artwork
    }

    let center = MPNowPlayingInfoCenter.default()
    center.nowPlayingInfo = info
    center.playbackState = isPlaying ? .playing : .paused

    let commands = MPRemoteCommandCenter.shared()
    commands.playCommand.isEnabled = true
    commands.pauseCommand.isEnabled = true
    commands.togglePlayPauseCommand.isEnabled = true
    commands.stopCommand.isEnabled = true
    commands.skipForwardCommand.isEnabled = true
    commands.skipBackwardCommand.isEnabled = true
    commands.nextTrackCommand.isEnabled = canSkipNext
    commands.previousTrackCommand.isEnabled = canSkipPrev
    commands.changePlaybackPositionCommand.isEnabled = nowPlayingDurationMs > 0
    return true
  }

  private func stopMediaSession() -> Bool {
    clearNowPlayingArtwork()
    let center = MPNowPlayingInfoCenter.default()
    center.nowPlayingInfo = nil
    center.playbackState = .stopped

    let commands = MPRemoteCommandCenter.shared()
    commands.playCommand.isEnabled = false
    commands.pauseCommand.isEnabled = false
    commands.togglePlayPauseCommand.isEnabled = false
    commands.nextTrackCommand.isEnabled = false
    commands.previousTrackCommand.isEnabled = false
    commands.stopCommand.isEnabled = false
    commands.changePlaybackPositionCommand.isEnabled = false
    commands.skipForwardCommand.isEnabled = false
    commands.skipBackwardCommand.isEnabled = false
    return true
  }

  // MARK: - Aspect-Locked Frameless Desktop PiP Mini Window

  private func cancelPendingFullScreenPip() {
    if let observer = fullScreenExitObserver {
      NotificationCenter.default.removeObserver(observer)
      fullScreenExitObserver = nil
    }
    pendingPipAspectRatio = nil
  }

  private func enterDesktopPip(aspectRatio: Double) -> Bool {
    let ratio = aspectRatio.isFinite ? min(max(aspectRatio, 0.5), 3.0) : (16.0 / 9.0)

    // Never mutate styleMask while in native macOS full-screen: clearing
    // .fullScreen outside a full-screen transition throws NSGenericException.
    // Instead exit full-screen first and defer PiP until didExitFullScreen.
    if self.styleMask.contains(.fullScreen) {
      cancelPendingFullScreenPip()
      pendingPipAspectRatio = ratio
      fullScreenExitObserver = NotificationCenter.default.addObserver(
        forName: NSWindow.didExitFullScreenNotification,
        object: self,
        queue: .main
      ) { [weak self] _ in
        guard let self = self else { return }
        let deferredRatio = self.pendingPipAspectRatio
        self.cancelPendingFullScreenPip()
        if let targetRatio = deferredRatio, self.enterDesktopPip(aspectRatio: targetRatio) {
          self.desktopPlatformChannel?.invokeMethod(
            "onDesktopPipChanged",
            arguments: ["active": true]
          )
        }
      }
      self.toggleFullScreen(nil)
      return false
    }

    cancelPendingFullScreenPip()

    if !isDesktopPipActive {
      savedPipFrame = self.frame
      savedPipStyleMask = self.styleMask.subtracting(.fullScreen)
      savedPipLevel = self.level
      savedPipCollectionBehavior = self.collectionBehavior
      savedPipMinSize = self.minSize
      savedPipContentAspectRatio = self.contentAspectRatio
      savedPipTitleVisibility = self.titleVisibility
      savedPipTitlebarAppearsTransparent = self.titlebarAppearsTransparent
      savedPipMovableByBackground = self.isMovableByWindowBackground
    }

    let visibleFrame = self.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
    let targetWidth = min(max(240.0, 480.0), visibleFrame.width * 0.45)
    let targetHeight = max(120.0, (targetWidth / ratio).rounded())
    let origin = NSPoint(
      x: visibleFrame.maxX - targetWidth - 24.0,
      y: visibleFrame.minY + 24.0
    )

    isDesktopPipActive = true
    self.styleMask = [.borderless, .resizable]
    self.titleVisibility = .hidden
    self.titlebarAppearsTransparent = true
    self.level = .floating
    self.collectionBehavior.insert([.canJoinAllSpaces, .fullScreenAuxiliary])
    self.isMovableByWindowBackground = true
    self.minSize = NSSize(width: 240.0, height: max(120.0, (240.0 / ratio).rounded()))
    self.contentAspectRatio = NSSize(width: ratio * 100.0, height: 100.0)
    self.setFrame(NSRect(origin: origin, size: NSSize(width: targetWidth, height: targetHeight)), display: true, animate: true)
    self.makeKeyAndOrderFront(nil)
    return true
  }

  private func exitDesktopPip() -> Bool {
    cancelPendingFullScreenPip()
    guard isDesktopPipActive else { return true }
    isDesktopPipActive = false

    if let style = savedPipStyleMask, !self.styleMask.contains(.fullScreen) {
      self.styleMask = style.subtracting(.fullScreen)
    }
    if let tv = savedPipTitleVisibility {
      self.titleVisibility = tv
    }
    if let transparent = savedPipTitlebarAppearsTransparent {
      self.titlebarAppearsTransparent = transparent
    }
    if let level = savedPipLevel {
      self.level = level
    }
    if let behavior = savedPipCollectionBehavior {
      self.collectionBehavior = behavior
    }
    if let movable = savedPipMovableByBackground {
      self.isMovableByWindowBackground = movable
    }
    if let minSz = savedPipMinSize {
      self.minSize = minSz
    }
    if let aspect = savedPipContentAspectRatio, aspect.width > 0, aspect.height > 0 {
      self.contentAspectRatio = aspect
    } else {
      self.resizeIncrements = NSSize(width: 1.0, height: 1.0)
    }
    if let frame = savedPipFrame {
      self.setFrame(frame, display: true, animate: true)
    }

    savedPipFrame = nil
    savedPipStyleMask = nil
    savedPipLevel = nil
    savedPipCollectionBehavior = nil
    savedPipMinSize = nil
    savedPipContentAspectRatio = nil
    savedPipTitleVisibility = nil
    savedPipTitlebarAppearsTransparent = nil
    savedPipMovableByBackground = nil
    return true
  }
}
