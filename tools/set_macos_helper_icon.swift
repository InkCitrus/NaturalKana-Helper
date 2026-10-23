// Apply a Finder custom icon without changing the signed app's Contents.
// Usage: swift tools/set_macos_helper_icon.swift <icon.png> <application.app>
import AppKit

guard CommandLine.arguments.count == 3,
      let image = NSImage(contentsOfFile: CommandLine.arguments[1]) else {
    fputs("Expected an icon image and an application path.\n", stderr)
    exit(2)
}
guard NSWorkspace.shared.setIcon(image, forFile: CommandLine.arguments[2], options: []) else {
    fputs("Could not set the application's custom icon.\n", stderr)
    exit(1)
}
print("Custom icon applied.")
