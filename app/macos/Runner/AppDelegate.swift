import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  private var pendingDeepLink: String?
  private var pendingOpenedFilePaths: [String] = []

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }

  override func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    if !flag {
      MainFlutterWindow.activeWindow?.makeKeyAndOrderFront(nil)
    }
    return true
  }

  override func application(_ application: NSApplication, open urls: [URL]) {
    var openedFiles: [String] = []
    for url in urls {
      if url.scheme?.lowercased() == "fira" {
        let uri = url.absoluteString
        if let window = MainFlutterWindow.activeWindow {
          window.handleIncomingDeepLink(uri)
        } else {
          pendingDeepLink = uri
        }
      } else if url.isFileURL {
        openedFiles.append(url.path)
      }
    }
    if !openedFiles.isEmpty {
      if let window = MainFlutterWindow.activeWindow {
        window.handleOpenedFiles(openedFiles)
      } else {
        pendingOpenedFilePaths.append(contentsOf: openedFiles)
      }
    }
  }

  func consumePendingDeepLink() -> String? {
    let uri = pendingDeepLink
    pendingDeepLink = nil
    return uri
  }

  func consumePendingOpenedFilePaths() -> [String] {
    let paths = pendingOpenedFilePaths
    pendingOpenedFilePaths.removeAll()
    return paths
  }

  override func applicationWillTerminate(_ notification: Notification) {
    MainFlutterWindow.activeWindow?.cleanupDesktopPlatformState()
    super.applicationWillTerminate(notification)
  }
}
