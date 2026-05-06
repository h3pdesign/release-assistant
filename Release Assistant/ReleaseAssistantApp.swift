import SwiftUI
import AppKit

@main
struct ReleaseAssistantApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                .background(TransparentWindowConfigurator())
        }
        .defaultSize(width: 1500, height: 1080)
        .windowResizability(.automatic)
        .windowStyle(.hiddenTitleBar)
    }
}
private struct TransparentWindowConfigurator: NSViewRepresentable {
    final class Coordinator {
        var configuredWindowNumber: Int?
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            if let window = view.window {
                guard context.coordinator.configuredWindowNumber != window.windowNumber else { return }
                context.coordinator.configuredWindowNumber = window.windowNumber

                window.titleVisibility = .hidden
                window.titlebarAppearsTransparent = true
                window.titlebarSeparatorStyle = .none
                window.styleMask.insert(.fullSizeContentView)
                window.isOpaque = false
                window.backgroundColor = .clear
                window.isMovableByWindowBackground = true
                let minimumSize = NSSize(width: 1360, height: 980)
                window.minSize = minimumSize
                let autosaveName = NSWindow.FrameAutosaveName("ReleaseAssistantMainWindow")
                window.setFrameAutosaveName(autosaveName)
                _ = window.setFrameUsingName(autosaveName)
                let currentFrame = window.frame
                if currentFrame.size.width < minimumSize.width || currentFrame.size.height < minimumSize.height {
                    let safeFrame = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? currentFrame
                    let clampedWidth = min(max(minimumSize.width, currentFrame.size.width), safeFrame.width)
                    let clampedHeight = min(max(minimumSize.height, currentFrame.size.height), safeFrame.height)
                    let clampedOriginX = min(max(currentFrame.origin.x, safeFrame.minX), safeFrame.maxX - clampedWidth)
                    let clampedOriginY = min(max(currentFrame.origin.y, safeFrame.minY), safeFrame.maxY - clampedHeight)
                    let correctedFrame = NSRect(
                        x: clampedOriginX,
                        y: clampedOriginY,
                        width: clampedWidth,
                        height: clampedHeight
                    )
                    window.setFrame(correctedFrame, display: true)
                    window.saveFrame(usingName: autosaveName)
                }
            }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) { }
}
