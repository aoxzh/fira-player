import Cocoa
import CoreGraphics
import Darwin
import FlutterMacOS
import OpenGL.GL
import OpenGL.GL3
import QuartzCore

// MARK: - libmpv Render API ABI (verified against upstream mpv/include/mpv/render.h & render_gl.h)

private enum MpvRenderParamType: Int32 {
  case invalid = 0
  case apiType = 1
  case openglInitParams = 2
  case openglFbo = 3
  case flipY = 4
  case depth = 5
  case iccProfile = 6
  case ambientLight = 7
  case x11Display = 8
  case wlDisplay = 9
  case advancedControl = 10
  case nextFrameInfo = 11
  case blockForTargetTime = 12
  case skipRendering = 13
  case drmDisplay = 14
  case drmDrawSurfaceSize = 15
  case drmDisplayV2 = 16
  case swSize = 17
  case swFormat = 18
  case swStride = 19
  case swPointer = 20
  case d3d11InitParams = 21
  case d3d11Fbo = 22
  case renderer = 23
}

private let kMpvRenderUpdateFrameFlag: UInt64 = 1 << 0
private let kMpvRenderParamStride = 16  // sizeof(mpv_render_param) on 64-bit Darwin ABI
private let kMpvRenderParamDataOffset = 8  // offsetof(mpv_render_param, data) on 64-bit Darwin ABI

private typealias MpvGetProcAddressFn = @convention(c) (
  UnsafeMutableRawPointer?,
  UnsafePointer<CChar>?
) -> UnsafeMutableRawPointer?

private typealias MpvRenderUpdateFn = @convention(c) (UnsafeMutableRawPointer?) -> Void

private typealias MpvRenderContextCreateFn = @convention(c) (
  UnsafeMutablePointer<UnsafeMutableRawPointer?>?,
  UnsafeMutableRawPointer?,
  UnsafeMutableRawPointer?
) -> CInt

private typealias MpvRenderContextSetUpdateCallbackFn = @convention(c) (
  UnsafeMutableRawPointer?,
  MpvRenderUpdateFn?,
  UnsafeMutableRawPointer?
) -> Void

private typealias MpvRenderContextUpdateFn = @convention(c) (
  UnsafeMutableRawPointer?
) -> UInt64

private typealias MpvRenderContextRenderFn = @convention(c) (
  UnsafeMutableRawPointer?,
  UnsafeMutableRawPointer?
) -> CInt

private typealias MpvRenderContextReportSwapFn = @convention(c) (
  UnsafeMutableRawPointer?
) -> Void

private typealias MpvRenderContextFreeFn = @convention(c) (
  UnsafeMutableRawPointer?
) -> Void

private func withMpvRenderParams<T>(
  _ items: [(MpvRenderParamType, UnsafeMutableRawPointer?)],
  _ body: (UnsafeMutableRawPointer) -> T
) -> T {
  let byteCount = (items.count + 1) * kMpvRenderParamStride
  let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: byteCount, alignment: 8)
  defer { buffer.deallocate() }
  buffer.initializeMemory(as: UInt8.self, repeating: 0)
  for (index, item) in items.enumerated() {
    let base = index * kMpvRenderParamStride
    buffer.storeBytes(of: item.0.rawValue, toByteOffset: base, as: Int32.self)
    if let dataPtr = item.1 {
      buffer.storeBytes(
        of: dataPtr,
        toByteOffset: base + kMpvRenderParamDataOffset,
        as: UnsafeMutableRawPointer.self
      )
    }
  }
  return body(buffer.baseAddress!)
}

/// Dynamic `dlopen`/`dlsym` binding for libmpv's `mpv_render_context_*` C API.
private final class DynamicMpvRenderApi {
  private var libraryHandle: UnsafeMutableRawPointer?
  let create: MpvRenderContextCreateFn
  let setUpdateCallback: MpvRenderContextSetUpdateCallbackFn
  let update: MpvRenderContextUpdateFn
  let render: MpvRenderContextRenderFn
  let reportSwap: MpvRenderContextReportSwapFn?
  let free: MpvRenderContextFreeFn

  init?(libmpvPath: String) {
    let trimmed = libmpvPath.trimmingCharacters(in: .whitespacesAndNewlines)
    var handle: UnsafeMutableRawPointer?
    if !trimmed.isEmpty {
      handle = dlopen(trimmed, RTLD_NOW | RTLD_LOCAL)
    }
    if handle == nil {
      // Fallback to already-loaded symbols in the current process image.
      handle = dlopen(nil, RTLD_NOW)
    }
    guard let loadedHandle = handle else {
      return nil
    }

    guard let createSym = dlsym(loadedHandle, "mpv_render_context_create"),
          let setCbSym = dlsym(loadedHandle, "mpv_render_context_set_update_callback"),
          let updateSym = dlsym(loadedHandle, "mpv_render_context_update"),
          let renderSym = dlsym(loadedHandle, "mpv_render_context_render"),
          let freeSym = dlsym(loadedHandle, "mpv_render_context_free") else {
      dlclose(loadedHandle)
      return nil
    }

    self.libraryHandle = loadedHandle
    self.create = unsafeBitCast(createSym, to: MpvRenderContextCreateFn.self)
    self.setUpdateCallback = unsafeBitCast(
      setCbSym,
      to: MpvRenderContextSetUpdateCallbackFn.self
    )
    self.update = unsafeBitCast(updateSym, to: MpvRenderContextUpdateFn.self)
    self.render = unsafeBitCast(renderSym, to: MpvRenderContextRenderFn.self)
    if let swapSym = dlsym(loadedHandle, "mpv_render_context_report_swap") {
      self.reportSwap = unsafeBitCast(swapSym, to: MpvRenderContextReportSwapFn.self)
    } else {
      self.reportSwap = nil
    }
    self.free = unsafeBitCast(freeSym, to: MpvRenderContextFreeFn.self)
  }

  func close() {
    if let handle = libraryHandle {
      libraryHandle = nil
      dlclose(handle)
    }
  }

  deinit {
    close()
  }
}

private let kMacosOpenGLGetProcAddress: MpvGetProcAddressFn = { _, name in
  guard let name = name else { return nil }
  guard let symbol = CFStringCreateWithCString(
    kCFAllocatorDefault,
    name,
    kCFStringEncodingASCII
  ) else {
    return nil
  }
  guard let bundle = CFBundleGetBundleWithIdentifier("com.apple.opengl" as CFString) else {
    return nil
  }
  return CFBundleGetFunctionPointerForName(bundle, symbol)
}

// MARK: - Main-Thread Priority Lock (prevents main-thread starvation during playback, cf. IINA ViewLayer)

private final class MainThreadPriorityLock {
  private let condition = NSCondition()
  private var mainThreadWaiting = false

  func beforeLocking() {
    condition.lock()
    defer { condition.unlock() }
    if Thread.isMainThread {
      mainThreadWaiting = true
    } else {
      while mainThreadWaiting {
        condition.wait()
      }
    }
  }

  func afterLocked() {
    guard Thread.isMainThread else { return }
    condition.lock()
    defer { condition.unlock() }
    mainThreadWaiting = false
    condition.broadcast()
  }
}

// MARK: - Shared Render State & Update Callback Bridge

private final class FiraEdrRenderState {
  let lock = NSLock()
  let mpvApi: DynamicMpvRenderApi
  var renderContext: UnsafeMutableRawPointer?
  var isUninited = false
  var needsFlip = false
  var forceDraw = false
  var inLiveResize = false
  var updateQueued = false
  var lastFbo: GLint = 1
  let bufferDepth: GLint

  init(mpvApi: DynamicMpvRenderApi, renderContext: UnsafeMutableRawPointer, bufferDepth: GLint) {
    self.mpvApi = mpvApi
    self.renderContext = renderContext
    self.bufferDepth = bufferDepth
  }

  func readIsUninited() -> Bool {
    lock.lock()
    defer { lock.unlock() }
    return isUninited
  }

  func readNeedsFlip() -> Bool {
    lock.lock()
    defer { lock.unlock() }
    return needsFlip
  }

  func readInLiveResize() -> Bool {
    lock.lock()
    defer { lock.unlock() }
    return inLiveResize
  }

  func setInLiveResize(_ value: Bool) {
    lock.lock()
    inLiveResize = value
    lock.unlock()
  }

  func beginQueueUpdate(force: Bool) -> Bool {
    lock.lock()
    defer { lock.unlock() }
    if isUninited { return false }
    if force {
      forceDraw = true
    }
    needsFlip = true
    if updateQueued && !force {
      return false
    }
    updateQueued = true
    return true
  }

  func clearUpdateQueued() -> Bool {
    lock.lock()
    defer { lock.unlock() }
    updateQueued = false
    return !isUninited
  }

  /// Must be called with the owning `CGLContextObj` already locked and current.
  func shouldDrawFrameInLockedContext() -> Bool {
    lock.lock()
    defer { lock.unlock() }
    guard !isUninited, let rc = renderContext else { return false }
    if forceDraw {
      return true
    }
    return (mpvApi.update(rc) & kMpvRenderUpdateFrameFlag) != 0
  }

  /// Must be called with the owning `CGLContextObj` already locked and current.
  func renderFrameInLockedContext(fboBinding: GLint, width: GLint, height: GLint) {
    lock.lock()
    defer { lock.unlock() }
    guard !isUninited else { return }
    needsFlip = false
    forceDraw = false

    glClearColor(0.0, 0.0, 0.0, 1.0)
    glClear(GLbitfield(GL_COLOR_BUFFER_BIT))

    guard let rc = renderContext, width > 0, height > 0 else {
      glFlush()
      return
    }

    if fboBinding != 0 {
      lastFbo = fboBinding
    }
    let targetFbo = fboBinding != 0 ? fboBinding : lastFbo
    var fboData: [Int32] = [Int32(targetFbo), Int32(width), Int32(height), 0]
    var flipY: CInt = 1
    var depth: CInt = CInt(bufferDepth)

    fboData.withUnsafeMutableBufferPointer { fboBuf in
      withUnsafeMutablePointer(to: &flipY) { flipPtr in
        withUnsafeMutablePointer(to: &depth) { depthPtr in
          withMpvRenderParams([
            (.openglFbo, UnsafeMutableRawPointer(fboBuf.baseAddress)),
            (.flipY, UnsafeMutableRawPointer(flipPtr)),
            (.depth, UnsafeMutableRawPointer(depthPtr)),
          ]) { paramsPtr in
            _ = mpvApi.render(rc, paramsPtr)
          }
        }
      }
    }
    _ = glGetError()
    glFlush()
  }

  /// Must be called with the owning `CGLContextObj` already locked and current.
  func skipRenderIfNeededInLockedContext() {
    lock.lock()
    defer { lock.unlock() }
    guard !isUninited, let rc = renderContext else { return }
    if (mpvApi.update(rc) & kMpvRenderUpdateFrameFlag) != 0 {
      var skip: CInt = 1
      var blockForTargetTime: CInt = 0
      withUnsafeMutablePointer(to: &skip) { skipPtr in
        withUnsafeMutablePointer(to: &blockForTargetTime) { blockPtr in
          withMpvRenderParams([
            (.skipRendering, UnsafeMutableRawPointer(skipPtr)),
            (.blockForTargetTime, UnsafeMutableRawPointer(blockPtr)),
          ]) { paramsPtr in
            _ = mpvApi.render(rc, paramsPtr)
          }
        }
      }
    }
  }

  /// Must be called with the owning `CGLContextObj` already locked and current.
  func teardownInLockedContext() {
    lock.lock()
    if isUninited {
      lock.unlock()
      return
    }
    isUninited = true
    let rc = renderContext
    renderContext = nil
    lock.unlock()

    if let rc = rc {
      mpvApi.setUpdateCallback(rc, nil, nil)
      mpvApi.free(rc)
    }
    mpvApi.close()
  }
}

private final class MpvUpdateCallbackBox {
  weak var layer: FiraEdrGlLayer?

  init(layer: FiraEdrGlLayer) {
    self.layer = layer
  }
}

private let kMpvEdrUpdateCallback: MpvRenderUpdateFn = { ctx in
  guard let ctx = ctx else { return }
  let box = Unmanaged<MpvUpdateCallbackBox>.fromOpaque(ctx).takeUnretainedValue()
  box.layer?.requestUpdate(force: false)
}

// MARK: - 16-bit Half-Float EDR CAOpenGLLayer (IINA ViewLayer + mpv GLLayer architecture)

private final class FiraEdrGlLayer: CAOpenGLLayer {
  private static let glVersions: [CGLOpenGLProfile] = [
    kCGLOGLPVersion_3_2_Core,
    kCGLOGLPVersion_Legacy,
  ]

  private static let glFormat16BitFloat: [CGLPixelFormatAttribute] = [
    kCGLPFAColorSize,
    CGLPixelFormatAttribute(rawValue: 64),
    kCGLPFAColorFloat,
  ]

  private static let glFormatOptional: [[CGLPixelFormatAttribute]] = [
    [kCGLPFABackingStore],
    [kCGLPFAAllowOfflineRenderers],
    [kCGLPFASupportsAutomaticGraphicsSwitching],
  ]

  let cglPixelFormat: CGLPixelFormatObj
  let cglContext: CGLContextObj
  let bufferDepth: GLint
  let state: FiraEdrRenderState

  private let mpvGLQueue: DispatchQueue
  private let displayLock: NSRecursiveLock
  private let mainThreadPriorityLock: MainThreadPriorityLock

  static func createCglResources(
    prefer16BitFloat: Bool
  ) -> (pixelFormat: CGLPixelFormatObj, context: CGLContextObj, depth: GLint)? {
    guard let (pixelFormat, depth) = choosePixelFormat(prefer16BitFloat: prefer16BitFloat) else {
      return nil
    }
    var context: CGLContextObj?
    let err = CGLCreateContext(pixelFormat, nil, &context)
    guard err == kCGLNoError, let cglContext = context else {
      CGLReleasePixelFormat(pixelFormat)
      return nil
    }

    var swapInterval: GLint = 1
    _ = CGLSetParameter(cglContext, kCGLCPSwapInterval, &swapInterval)
    _ = CGLEnable(cglContext, kCGLCEMPEngine)
    return (pixelFormat, cglContext, depth)
  }

  private static func choosePixelFormat(
    prefer16BitFloat: Bool
  ) -> (CGLPixelFormatObj, GLint)? {
    for profile in glVersions {
      let base: [CGLPixelFormatAttribute] = [
        kCGLPFAOpenGLProfile,
        CGLPixelFormatAttribute(rawValue: profile.rawValue),
        kCGLPFAAccelerated,
        kCGLPFADoubleBuffer,
      ]
      var groups: [[CGLPixelFormatAttribute]] = [base]
      if prefer16BitFloat {
        groups.append(glFormat16BitFloat)
      }
      groups.append(contentsOf: glFormatOptional)

      for index in stride(from: groups.count - 1, through: 0, by: -1) {
        let attributes = groups.flatMap { $0 } + [CGLPixelFormatAttribute(rawValue: 0)]
        var pix: CGLPixelFormatObj?
        var npix: GLint = 0
        let err = CGLChoosePixelFormat(attributes, &pix, &npix)
        if err == kCGLNoError, let chosen = pix {
          let has16f = groups.contains { group in
            group.count == glFormat16BitFloat.count &&
              zip(group, glFormat16BitFloat).allSatisfy { $0.rawValue == $1.rawValue }
          }
          return (chosen, has16f ? 16 : 8)
        }
        if err == kCGLBadAttribute || err == kCGLBadPixelFormat || pix == nil {
          groups.remove(at: index)
        }
      }
    }
    return nil
  }

  init(
    pixelFormat: CGLPixelFormatObj,
    context: CGLContextObj,
    bufferDepth: GLint,
    state: FiraEdrRenderState
  ) {
    self.cglPixelFormat = pixelFormat
    self.cglContext = context
    self.bufferDepth = bufferDepth
    self.state = state
    self.mpvGLQueue = DispatchQueue(
      label: "dev.fira.player.macos.edr.gl",
      qos: .userInteractive
    )
    self.displayLock = NSRecursiveLock()
    self.mainThreadPriorityLock = MainThreadPriorityLock()
    super.init()

    self.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
    self.backgroundColor = NSColor.black.cgColor
    self.isOpaque = true
    // Composite strictly beneath FlutterView's FlutterSurfaceManager sublayers (zPosition >= 0).
    self.zPosition = -1000
    if bufferDepth > 8 {
      self.contentsFormat = .RGBA16Float
    }
    self.isAsynchronous = false
    self.contentsGravity = .resizeAspectFill
  }

  /// Shadow-copy initializer invoked by CoreAnimation during backing/scale transitions.
  override init(layer: Any) {
    guard let previous = layer as? FiraEdrGlLayer else {
      fatalError("FiraEdrGlLayer.init(layer:) received unexpected layer type")
    }
    _ = CGLRetainPixelFormat(previous.cglPixelFormat)
    _ = CGLRetainContext(previous.cglContext)
    self.cglPixelFormat = previous.cglPixelFormat
    self.cglContext = previous.cglContext
    self.bufferDepth = previous.bufferDepth
    self.state = previous.state
    self.mpvGLQueue = previous.mpvGLQueue
    self.displayLock = previous.displayLock
    self.mainThreadPriorityLock = previous.mainThreadPriorityLock
    super.init(layer: layer)

    self.autoresizingMask = previous.autoresizingMask
    self.backgroundColor = previous.backgroundColor
    self.isOpaque = previous.isOpaque
    self.zPosition = previous.zPosition
    self.wantsExtendedDynamicRangeContent = previous.wantsExtendedDynamicRangeContent
    self.contentsFormat = previous.contentsFormat
    self.colorspace = previous.colorspace
    self.isAsynchronous = previous.isAsynchronous
    self.contentsGravity = previous.contentsGravity
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  deinit {
    CGLReleaseContext(cglContext)
    CGLReleasePixelFormat(cglPixelFormat)
  }

  func setInLiveResize(_ live: Bool) {
    state.setInLiveResize(live)
    if live {
      isAsynchronous = true
    }
    requestUpdate(force: true)
  }

  func requestUpdate(force: Bool = false) {
    guard state.beginQueueUpdate(force: force) else { return }
    mpvGLQueue.async { [weak self] in
      guard let self = self else { return }
      guard self.state.clearUpdateQueued() else { return }
      self.display()
    }
  }

  func teardownRenderContext() {
    _ = CGLLockContext(cglContext)
    _ = CGLSetCurrentContext(cglContext)
    state.teardownInLockedContext()
    _ = CGLSetCurrentContext(nil)
    _ = CGLUnlockContext(cglContext)
  }

  override func copyCGLPixelFormat(forDisplayMask mask: UInt32) -> CGLPixelFormatObj {
    _ = CGLRetainPixelFormat(cglPixelFormat)
    return cglPixelFormat
  }

  override func copyCGLContext(forPixelFormat pf: CGLPixelFormatObj) -> CGLContextObj {
    _ = CGLRetainContext(cglContext)
    return cglContext
  }

  override func canDraw(
    inCGLContext ctx: CGLContextObj,
    pixelFormat pf: CGLPixelFormatObj,
    forLayerTime t: CFTimeInterval,
    displayTime ts: UnsafePointer<CVTimeStamp>?
  ) -> Bool {
    if state.readInLiveResize() && Thread.isMainThread {
      return false
    }
    if state.readIsUninited() {
      return false
    }
    if !state.readInLiveResize() {
      isAsynchronous = false
    }
    return state.shouldDrawFrameInLockedContext()
  }

  override func draw(
    inCGLContext ctx: CGLContextObj,
    pixelFormat pf: CGLPixelFormatObj,
    forLayerTime t: CFTimeInterval,
    displayTime ts: UnsafePointer<CVTimeStamp>?
  ) {
    var fboBinding: GLint = 0
    glGetIntegerv(GLenum(GL_DRAW_FRAMEBUFFER_BINDING), &fboBinding)
    var viewport: [GLint] = [0, 0, 0, 0]
    glGetIntegerv(GLenum(GL_VIEWPORT), &viewport)

    var width = viewport[2]
    var height = viewport[3]
    if width <= 0 || height <= 0 {
      let scale = max(contentsScale, 1.0)
      width = GLint((bounds.width * scale).rounded())
      height = GLint((bounds.height * scale).rounded())
    }
    state.renderFrameInLockedContext(fboBinding: fboBinding, width: width, height: height)
  }

  /// Off-main-thread safe display with explicit `CATransaction` & occluded skip-render
  /// (verified against IINA issues #5025, #5029, #5038).
  override func display() {
    mainThreadPriorityLock.beforeLocking()
    displayLock.lock()
    defer { displayLock.unlock() }
    mainThreadPriorityLock.afterLocked()

    guard !state.readIsUninited() else { return }

    let wasUpdate = state.readNeedsFlip()

    if Thread.isMainThread {
      super.display()
    } else {
      CATransaction.begin()
      super.display()
      CATransaction.commit()
    }
    CATransaction.flush()

    guard wasUpdate && state.readNeedsFlip() else { return }

    _ = CGLLockContext(cglContext)
    _ = CGLSetCurrentContext(cglContext)
    state.skipRenderIfNeededInLockedContext()
    _ = CGLSetCurrentContext(nil)
    _ = CGLUnlockContext(cglContext)
  }
}

// MARK: - Transparent Pass-Through Video Host NSView

private final class FiraEdrVideoView: NSView {
  let edrLayer: FiraEdrGlLayer

  init(frame frameRect: NSRect, glLayer: FiraEdrGlLayer) {
    self.edrLayer = glLayer
    super.init(frame: frameRect)
    self.layer = glLayer
    self.wantsLayer = true
    self.autoresizingMask = [.width, .height]
    self.wantsBestResolutionOpenGLSurface = true
    self.wantsExtendedDynamicRangeOpenGLSurface = true
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func hitTest(_ point: NSPoint) -> NSView? {
    // Pass all pointer, scroll, and gesture events through to Flutter's UI layer.
    return nil
  }

  override func draw(_ dirtyRect: NSRect) {
    // Rendered exclusively by FiraEdrGlLayer.
  }

  override func viewDidChangeBackingProperties() {
    super.viewDidChangeBackingProperties()
    let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 1.0
    edrLayer.contentsScale = max(scale, 1.0)
    edrLayer.requestUpdate(force: true)
  }
}

// MARK: - MacosHdrSurfaceController

final class MacosHdrSurfaceController {
  private struct EdrCapabilitySnapshot: Equatable {
    let supported: Bool
    let active: Bool
    let sdrWhiteNits: Double
    let maxLuminanceNits: Double
    let edrPotential: Double
    let edrCurrent: Double
    let edrReference: Double

    func toChannelMap() -> [String: Any] {
      return [
        "supported": supported,
        "active": active,
        "acmActive": false,
        "sdrWhiteNits": sdrWhiteNits,
        "maxLuminanceNits": maxLuminanceNits,
        "backend": "macos_edr_gl",
        "renderMode": "render_api",
        "protocol": "macos_edr",
        "edrPotential": edrPotential,
        "edrCurrent": edrCurrent,
        "edrReference": edrReference,
      ]
    }
  }

  private weak var window: NSWindow?
  private weak var flutterVC: FlutterViewController?
  private weak var channel: FlutterMethodChannel?

  private var videoView: FiraEdrVideoView?
  private var callbackBox: MpvUpdateCallbackBox?
  private var savedWindowBackgroundColor: NSColor?
  private var observers: [NSObjectProtocol] = []
  private var lastReportedCapability: EdrCapabilitySnapshot?
  private var isCleanedUp = false

  init(
    window: NSWindow,
    flutterViewController: FlutterViewController,
    channel: FlutterMethodChannel
  ) {
    self.window = window
    self.flutterVC = flutterViewController
    self.channel = channel
    installScreenObservers()
  }

  deinit {
    removeScreenObservers()
  }

  func handleMethodCall(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "queryHdrCapability":
      DispatchQueue.main.async { [weak self] in
        guard let self = self else {
          result([
            "supported": false,
            "active": false,
            "acmActive": false,
            "sdrWhiteNits": 0.0,
            "maxLuminanceNits": 0.0,
            "backend": "macos_edr_gl",
            "renderMode": "render_api",
            "protocol": "macos_edr",
            "edrPotential": 1.0,
            "edrCurrent": 1.0,
            "edrReference": 0.0,
          ])
          return
        }
        let snap = self.probeEdrCapability()
        self.lastReportedCapability = snap
        result(snap.toChannelMap())
      }

    case "attach":
      DispatchQueue.main.async { [weak self] in
        guard let self = self else {
          result([
            "supported": false,
            "wid": 0,
            "backend": "macos_edr_gl",
            "renderMode": "render_api",
          ])
          return
        }
        result(self.attach(args: args))
      }

    case "configureHdrOutput":
      DispatchQueue.main.async { [weak self] in
        guard let self = self else {
          result(false)
          return
        }
        result(self.configureHdrOutput(args: args))
      }

    case "setRect":
      DispatchQueue.main.async { [weak self] in
        self?.setRect(args: args)
        result(true)
      }

    case "setInsets", "clearInsets":
      // Flutter renders transparently above FiraEdrVideoView; no inset shrinking needed.
      result(true)

    case "setVisible":
      let visible = (args["visible"] as? Bool) ?? true
      DispatchQueue.main.async { [weak self] in
        self?.setVisible(visible)
        result(true)
      }

    case "detach":
      DispatchQueue.main.async { [weak self] in
        self?.detach()
        result(true)
      }

    default:
      result(FlutterMethodNotImplemented)
    }
  }

  func cleanup() {
    guard !isCleanedUp else { return }
    isCleanedUp = true
    removeScreenObservers()
    detach()
  }

  // MARK: - EDR Capability Probing (Public AppKit APIs Only)

  private func probeEdrCapability() -> EdrCapabilitySnapshot {
    let screen = window?.screen ?? NSScreen.main
    let rawPotential = Double(screen?.maximumPotentialExtendedDynamicRangeColorComponentValue ?? 1.0)
    let rawCurrent = Double(screen?.maximumExtendedDynamicRangeColorComponentValue ?? 1.0)
    let rawReference = Double(screen?.maximumReferenceExtendedDynamicRangeColorComponentValue ?? 0.0)

    let edrPotential = (rawPotential.isFinite && rawPotential > 0.0) ? rawPotential : 1.0
    let edrCurrent = (rawCurrent.isFinite && rawCurrent > 0.0) ? rawCurrent : 1.0
    let edrReference = (rawReference.isFinite && rawReference > 0.0) ? rawReference : 0.0

    let supported = edrPotential > 1.0
    let active = edrCurrent > 1.0
    let sdrWhiteNits = active ? 100.0 : 0.0

    let peakFactor = edrReference > 0.0 ? edrReference : (supported ? edrPotential : 1.0)
    let maxLuminanceNits = min(max(peakFactor * 100.0, 100.0), 10_000.0)

    return EdrCapabilitySnapshot(
      supported: supported,
      active: active,
      sdrWhiteNits: sdrWhiteNits,
      maxLuminanceNits: maxLuminanceNits,
      edrPotential: edrPotential,
      edrCurrent: edrCurrent,
      edrReference: edrReference
    )
  }

  private func failureAttachMap(cap: EdrCapabilitySnapshot) -> [String: Any] {
    return [
      "supported": false,
      "wid": 0,
      "backend": "macos_edr_gl",
      "renderMode": "render_api",
      "protocol": "macos_edr",
      "bitDepth": 0,
      "hdrDisplayActive": cap.active,
      "hdrSupported": cap.supported,
      "acmActive": false,
      "sdrWhiteNits": cap.sdrWhiteNits,
      "maxLuminanceNits": cap.maxLuminanceNits,
      "isQualcommAdreno": false,
    ]
  }

  // MARK: - Attach / Configure / Detach

  private func attach(args: [String: Any]) -> [String: Any] {
    detach()

    let cap = probeEdrCapability()
    lastReportedCapability = cap

    guard let window = self.window, let contentView = window.contentView else {
      return failureAttachMap(cap: cap)
    }

    let rawHandle = (args["mpvHandle"] as? NSNumber)?.int64Value ?? 0
    let libmpvPath = (args["libmpvPath"] as? String)?
      .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let hdrEnabled = (args["hdrEnabled"] as? Bool) ?? true

    guard rawHandle != 0,
          let mpvHandlePtr = UnsafeMutableRawPointer(bitPattern: Int(truncatingIfNeeded: rawHandle)),
          !libmpvPath.isEmpty else {
      return failureAttachMap(cap: cap)
    }

    guard let mpvApi = DynamicMpvRenderApi(libmpvPath: libmpvPath) else {
      return failureAttachMap(cap: cap)
    }

    guard let cgl = FiraEdrGlLayer.createCglResources(prefer16BitFloat: true) else {
      mpvApi.close()
      return failureAttachMap(cap: cap)
    }

    if hdrEnabled && cgl.depth < 16 {
      CGLReleaseContext(cgl.context)
      CGLReleasePixelFormat(cgl.pixelFormat)
      mpvApi.close()
      return failureAttachMap(cap: cap)
    }

    // Create mpv_render_context with CGL context current.
    var createdRenderContext: UnsafeMutableRawPointer?
    var createStatus: CInt = -1

    _ = CGLLockContext(cgl.context)
    _ = CGLSetCurrentContext(cgl.context)

    let initParamsBuffer = UnsafeMutableRawBufferPointer.allocate(byteCount: 16, alignment: 8)
    initParamsBuffer.initializeMemory(as: UInt8.self, repeating: 0)
    let getProcAddrPtr = unsafeBitCast(kMacosOpenGLGetProcAddress, to: UnsafeMutableRawPointer.self)
    initParamsBuffer.storeBytes(of: getProcAddrPtr, toByteOffset: 0, as: UnsafeMutableRawPointer.self)

    "opengl".withCString { apiCString in
      withMpvRenderParams([
        (.apiType, UnsafeMutableRawPointer(mutating: apiCString)),
        (.openglInitParams, initParamsBuffer.baseAddress),
      ]) { paramsPtr in
        createStatus = mpvApi.create(&createdRenderContext, mpvHandlePtr, paramsPtr)
      }
    }
    initParamsBuffer.deallocate()

    _ = CGLSetCurrentContext(nil)
    _ = CGLUnlockContext(cgl.context)

    guard createStatus == 0, let renderContext = createdRenderContext else {
      CGLReleaseContext(cgl.context)
      CGLReleasePixelFormat(cgl.pixelFormat)
      mpvApi.close()
      return failureAttachMap(cap: cap)
    }

    let renderState = FiraEdrRenderState(
      mpvApi: mpvApi,
      renderContext: renderContext,
      bufferDepth: cgl.depth
    )
    let glLayer = FiraEdrGlLayer(
      pixelFormat: cgl.pixelFormat,
      context: cgl.context,
      bufferDepth: cgl.depth,
      state: renderState
    )
    let scale = max(window.backingScaleFactor, 1.0)
    glLayer.contentsScale = scale

    let edrView = FiraEdrVideoView(frame: contentView.bounds, glLayer: glLayer)
    contentView.addSubview(edrView, positioned: .below, relativeTo: nil)
    self.videoView = edrView

    // Enable transparent Flutter compositing above FiraEdrVideoView.
    self.savedWindowBackgroundColor = window.backgroundColor
    window.backgroundColor = .black
    flutterVC?.backgroundColor = .clear
    flutterVC?.view.layer?.isOpaque = false
    for subview in contentView.subviews where subview !== edrView {
      subview.layer?.isOpaque = false
    }

    // Apply initial HDR / SDR color space before wiring update callbacks.
    applyLayerColorSpace(
      layer: glLayer,
      enabled: hdrEnabled && cap.active,
      primaries: "bt.2020",
      transfer: "pq",
      cap: cap
    )

    let box = MpvUpdateCallbackBox(layer: glLayer)
    self.callbackBox = box
    let boxPtr = Unmanaged.passUnretained(box).toOpaque()
    mpvApi.setUpdateCallback(renderContext, kMpvEdrUpdateCallback, boxPtr)
    glLayer.requestUpdate(force: true)

    return [
      "supported": true,
      "wid": 0,
      "backend": "macos_edr_gl",
      "renderMode": "render_api",
      "protocol": "macos_edr",
      "bitDepth": Int(cgl.depth),
      "hdrDisplayActive": cap.active,
      "hdrSupported": cap.supported,
      "acmActive": false,
      "sdrWhiteNits": cap.sdrWhiteNits,
      "maxLuminanceNits": cap.maxLuminanceNits,
      "isQualcommAdreno": false,
    ]
  }

  private func configureHdrOutput(args: [String: Any]) -> Bool {
    guard let edrView = videoView else { return false }
    let enabled = (args["enabled"] as? Bool) ?? false
    let primaries = (args["primaries"] as? String)?
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .lowercased() ?? "bt.2020"
    let transfer = (args["transfer"] as? String)?
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .lowercased() ?? "pq"

    let cap = probeEdrCapability()
    lastReportedCapability = cap
    applyLayerColorSpace(
      layer: edrView.edrLayer,
      enabled: enabled,
      primaries: primaries,
      transfer: transfer,
      cap: cap
    )
    edrView.edrLayer.requestUpdate(force: true)
    return true
  }

  private func applyLayerColorSpace(
    layer: FiraEdrGlLayer,
    enabled: Bool,
    primaries: String,
    transfer: String,
    cap: EdrCapabilitySnapshot
  ) {
    if enabled && layer.bufferDepth > 8 && cap.active {
      let isP3 = primaries == "display-p3" || primaries == "p3" || primaries == "dci-p3"
      let isHlg = transfer == "hlg" || transfer == "arib-std-b67"
      let colorSpaceName: CFString
      if isP3 {
        colorSpaceName = isHlg ? CGColorSpace.displayP3_HLG : CGColorSpace.displayP3_PQ
      } else {
        colorSpaceName = isHlg ? CGColorSpace.itur_2100_HLG : CGColorSpace.itur_2100_PQ
      }
      layer.wantsExtendedDynamicRangeContent = true
      layer.colorspace = CGColorSpace(name: colorSpaceName)
    } else {
      layer.wantsExtendedDynamicRangeContent = false
      let sdrColorSpace = window?.screen?.colorSpace?.cgColorSpace ?? CGColorSpaceCreateDeviceRGB()
      layer.colorspace = sdrColorSpace
    }
  }

  private func setRect(args: [String: Any]) {
    guard let edrView = videoView,
          let window = window,
          let contentBounds = window.contentView?.bounds else {
      return
    }
    let scale = max(window.backingScaleFactor, 1.0)
    let left = CGFloat((args["left"] as? NSNumber)?.doubleValue ?? 0.0) / scale
    let top = CGFloat((args["top"] as? NSNumber)?.doubleValue ?? 0.0) / scale
    let width = max(1.0, CGFloat((args["width"] as? NSNumber)?.doubleValue ?? 1.0) / scale)
    let height = max(1.0, CGFloat((args["height"] as? NSNumber)?.doubleValue ?? 1.0) / scale)
    // AppKit uses bottom-left origin; invert Y from Flutter top-left coordinates.
    let y = max(0.0, contentBounds.height - top - height)
    edrView.frame = NSRect(x: left, y: y, width: width, height: height)
    edrView.edrLayer.requestUpdate(force: true)
  }

  private func setVisible(_ visible: Bool) {
    guard let edrView = videoView else { return }
    edrView.isHidden = !visible
    if visible {
      edrView.edrLayer.requestUpdate(force: true)
    }
  }

  private func detach() {
    if let edrView = videoView {
      edrView.edrLayer.teardownRenderContext()
      edrView.removeFromSuperview()
      videoView = nil
    }
    // Safe to release after teardownRenderContext() cleared update callback & freed render context.
    callbackBox = nil

    if let contentView = window?.contentView {
      for subview in contentView.subviews {
        subview.layer?.isOpaque = true
      }
    }
    flutterVC?.view.layer?.isOpaque = true
    flutterVC?.backgroundColor = .windowBackgroundColor
    if let savedBg = savedWindowBackgroundColor {
      window?.backgroundColor = savedBg
      savedWindowBackgroundColor = nil
    }
  }

  // MARK: - Display & Live Resize Observers

  private func installScreenObservers() {
    guard let window = self.window else { return }
    let nc = NotificationCenter.default

    let onScreenChange: (Notification) -> Void = { [weak self] _ in
      DispatchQueue.main.async { [weak self] in
        self?.handleDisplayPropertiesChanged()
      }
    }

    observers.append(
      nc.addObserver(
        forName: NSWindow.didChangeScreenNotification,
        object: window,
        queue: .main,
        using: onScreenChange
      )
    )
    observers.append(
      nc.addObserver(
        forName: NSWindow.didChangeBackingPropertiesNotification,
        object: window,
        queue: .main,
        using: onScreenChange
      )
    )
    observers.append(
      nc.addObserver(
        forName: NSApplication.didChangeScreenParametersNotification,
        object: nil,
        queue: .main,
        using: onScreenChange
      )
    )
    observers.append(
      nc.addObserver(
        forName: NSWindow.willStartLiveResizeNotification,
        object: window,
        queue: .main
      ) { [weak self] _ in
        self?.videoView?.edrLayer.setInLiveResize(true)
      }
    )
    observers.append(
      nc.addObserver(
        forName: NSWindow.didEndLiveResizeNotification,
        object: window,
        queue: .main
      ) { [weak self] _ in
        self?.videoView?.edrLayer.setInLiveResize(false)
      }
    )
  }

  private func removeScreenObservers() {
    let nc = NotificationCenter.default
    for obs in observers {
      nc.removeObserver(obs)
    }
    observers.removeAll()
  }

  private func handleDisplayPropertiesChanged() {
    guard !isCleanedUp else { return }
    if let edrView = videoView, let window = window {
      edrView.edrLayer.contentsScale = max(window.backingScaleFactor, 1.0)
      edrView.edrLayer.requestUpdate(force: true)
    }

    let snap = probeEdrCapability()
    if lastReportedCapability != snap {
      lastReportedCapability = snap
      channel?.invokeMethod("onHdrCapabilityChanged", arguments: snap.toChannelMap())
    }
  }
}
