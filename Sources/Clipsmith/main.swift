import AppKit

let arguments = Array(CommandLine.arguments.dropFirst())
if arguments.first == "make" {
  Task { exit(await Make.run(Array(arguments.dropFirst()))) }
  dispatchMain()
}
MainActor.assumeIsolated {
  let app = NSApplication.shared
  let delegate = App()
  app.delegate = delegate
  app.setActivationPolicy(.regular)
  withExtendedLifetime(delegate) { app.run() }
}
