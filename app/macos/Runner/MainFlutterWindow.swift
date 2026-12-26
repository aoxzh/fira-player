import Cocoa
import FlutterMacOS
import QuartzCore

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
    if #available(macOS 14.0, *) {
      metal.preferredDynamicRange = .high
    }
    return metal
  }

  override func hitTest(_ point: NSPoint) -> NSView? {
    // Pass all pointer/scroll events through to Flutter's OSD & gesture layer.
    return nil
  }
}

class MainFlutterWindow: NSWindow {
  private var hdrSurfaceChannel: FlutterMethodChannel?
  private var hdrSurfaceView: FiraMetalHdrView?
  private weak var flutterVC: FlutterViewController?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    self.flutterVC = flutterViewController
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    setupNativeHdrSurfaceChannel(flutterViewController: flutterViewController)

    super.awakeFromNib()
  }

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
}
