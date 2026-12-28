import AppKit

@MainActor final class App: NSObject, NSApplicationDelegate {
  private var window: StudioWindow!

  func applicationDidFinishLaunching(_ notification: Notification) {
    window = StudioWindow()
    setKeepOnTop(UserDefaults.standard.object(forKey: "keepOnTop") as? Bool ?? true)
    buildMenu()
    window.makeKeyAndOrderFront(nil)
    NSApp.activate()
    #if DEV
    runDevHooks(window)
    #else
    window.updateHelper()
    #endif
    window.followLive()
  }

  func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { true }

  // llama-server needs no help to stop: its pipe to this app closes.
  func applicationWillTerminate(_ notification: Notification) { window.discardUnused() }

  @objc private func toggleKeepOnTop() { setKeepOnTop(window.level == .normal) }

  /// Stays above Live, so a take can be dragged straight down into it.
  private func setKeepOnTop(_ on: Bool) {
    window.level = on ? .floating : .normal
    UserDefaults.standard.set(on, forKey: "keepOnTop")
  }

  private func buildMenu() {
    let bar = NSMenu()
    func menu(_ title: String, _ items: [NSMenuItem]) {
      let holder = NSMenuItem(), menu = NSMenu(title: title)
      menu.items = items
      holder.submenu = menu
      bar.addItem(holder)
    }
    func item(_ title: String, _ action: Selector, _ key: String = "", _ flags: NSEvent.ModifierFlags = .command, target: AnyObject? = nil) -> NSMenuItem {
      let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
      (item.keyEquivalentModifierMask, item.target) = (flags, target)
      return item
    }
    let left = String(UnicodeScalar(NSLeftArrowFunctionKey)!), right = String(UnicodeScalar(NSRightArrowFunctionKey)!)
    menu("Clipsmith", [
      item("About Clipsmith", #selector(NSApplication.orderFrontStandardAboutPanel(_:))), .separator(),
      item("Hide Clipsmith", #selector(NSApplication.hide(_:)), "h"), .separator(),
      item("Quit Clipsmith", #selector(NSApplication.terminate(_:)), "q"),
    ])
    menu("Edit", [
      item("Undo", Selector(("undo:")), "z"), item("Redo", Selector(("redo:")), "z", [.command, .shift]), .separator(),
      item("Cut", #selector(NSText.cut(_:)), "x"), item("Copy", #selector(NSText.copy(_:)), "c"),
      item("Paste", #selector(NSText.paste(_:)), "v"), item("Select All", #selector(NSText.selectAll(_:)), "a"),
    ])
    menu("Take", [
      item("Drums", #selector(StudioWindow.chooseFocus), "1", target: window), item("Synth", #selector(StudioWindow.chooseFocus), "2", target: window),
      item("Pad", #selector(StudioWindow.chooseFocus), "3", target: window), item("Piano", #selector(StudioWindow.chooseFocus), "4", target: window), .separator(),
      item("Play or Stop", #selector(StudioWindow.togglePlay), "p", target: window), .separator(),
      item("Next Take", #selector(StudioWindow.pickNext), right, target: window),
      item("Previous Take", #selector(StudioWindow.pickPrevious), left, target: window), .separator(),
      item("Turn Back a Beat", #selector(StudioWindow.turnBack), "[", target: window),
      item("Turn Forward a Beat", #selector(StudioWindow.turnForward), "]", target: window),
      window.muteItem, .separator(),
      item("Send to Live", #selector(StudioWindow.sendToLive), "l", target: window),
      item("Set Up Live…", #selector(StudioWindow.setUpLive), target: window), .separator(),
      item("Show in Finder", #selector(StudioWindow.showInFinder), "r", target: window),
      item("Open Clips Folder", #selector(StudioWindow.openClips), "o", target: window),
    ])
    menu("Window", [
      item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
      item("Keep on Top", #selector(toggleKeepOnTop), "t", target: self),
    ])
    NSApp.mainMenu = bar
  }
}

extension App: NSMenuItemValidation {
  func validateMenuItem(_ item: NSMenuItem) -> Bool {
    if item.action == #selector(toggleKeepOnTop) { item.state = window.level == .floating ? .on : .off }
    return true
  }
}
