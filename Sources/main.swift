import AppKit
import SwiftUI

#if !HARNESS
@main
struct TimberMain {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = AppDelegate()
        delegate.setup()
        app.delegate = delegate
        app.run()
    }
}
#endif
