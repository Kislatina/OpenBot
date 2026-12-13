import AppKit
import OpenBotCore
import SwiftUI
#if canImport(Virtualization)
@preconcurrency import Virtualization
#endif

#if canImport(Virtualization)
/// Custom `VZVirtualMachineView` subclass that reliably claims first-responder focus on click
/// so keyboard and mouse input always work inside SwiftUI containers and pop-out windows.
final class FocusableVZVirtualMachineView: VZVirtualMachineView {
    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        super.mouseDown(with: event)
    }

    override func rightMouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        super.rightMouseDown(with: event)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window {
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, let window, window.isKeyWindow else { return }
                window.makeFirstResponder(self)
            }
        }
    }
}

/// Native Linux VM display powered by Apple `VZVirtualMachineView` with click-to-focus
/// and stable 1440×900 scaling (avoids Xorg modesetting black screens on resize).
struct LiveVMDisplayView: NSViewRepresentable {
    let virtualMachine: VZVirtualMachine

    func makeNSView(context: Context) -> FocusableVZVirtualMachineView {
        let view = FocusableVZVirtualMachineView()
        view.virtualMachine = virtualMachine
        view.capturesSystemKeys = true
        // Keep a stable 1440x900 framebuffer scaled crisply by VZVirtualMachineView;
        // dynamic scanout reconfigures can trigger Xorg modesetting black screens.
        view.automaticallyReconfiguresDisplay = false
        return view
    }

    func updateNSView(_ nsView: FocusableVZVirtualMachineView, context: Context) {
        if nsView.virtualMachine !== virtualMachine {
            nsView.virtualMachine = virtualMachine
        }
    }

    static func dismantleNSView(_ nsView: FocusableVZVirtualMachineView, coordinator: ()) {
        nsView.virtualMachine = nil
    }
}
#endif

/// Manages a dedicated, resizable native macOS `NSWindow` for the Ubuntu Desktop VM.
@MainActor
final class VMDisplayWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private var onClose: (() -> Void)?

    var isOpen: Bool {
        window?.isVisible == true
    }

    func open(state: AppState, onClose: @escaping () -> Void) {
        self.onClose = onClose
        if let existing = window {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let contentView = VMPopoutWindowView(
            state: state,
            onDockBack: { [weak self] in
                self?.close()
            }
        )
        let hostingController = NSHostingController(rootView: contentView)

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1280, height: 836),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = "OpenBot Ubuntu Desktop"
        win.minSize = NSSize(width: 800, height: 540)
        win.isReleasedWhenClosed = false
        win.contentViewController = hostingController
        win.delegate = self
        win.center()
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.window = win
    }

    func close() {
        guard let win = window else { return }
        window = nil
        win.delegate = nil
        win.close()
        let callback = onClose
        onClose = nil
        callback?()
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
        let callback = onClose
        onClose = nil
        callback?()
    }
}

private struct VMPopoutWindowView: View {
    let state: AppState
    let onDockBack: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 0) {
            // Compact native toolbar
            HStack(spacing: 10) {
                OBStatusDot(
                    color: state.vmState.isRunning ? OBColor.positive : OBColor.warning,
                    isLive: state.vmState.isRunning,
                    size: 7
                )
                Text(state.vmGuestStatus.headline)
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(1)

                Spacer()

                if state.vmState.isRunning {
                    Button {
                        Task { await state.openBrowserInVM() }
                    } label: {
                        Label("Open Browser", systemImage: "safari")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .buttonStyle(.borderedProminent)

                    Button {
                        Task { await state.restartVMDesktop() }
                    } label: {
                        Label("Restart GUI", systemImage: "arrow.clockwise")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .buttonStyle(.bordered)

                    if state.vmControlMode.isHumanInControl {
                        Button("Return to Agent") {
                            state.releaseVMControlToAgent()
                        }
                        .buttonStyle(.bordered)
                    } else {
                        Button("Pause Agent") {
                            state.takeOverVMControl(reason: "Manual control", openWindow: false)
                        }
                        .buttonStyle(.bordered)
                    }
                } else if state.vmState.isPaused {
                    Button("Resume VM") {
                        Task { await state.resumeAgentVM() }
                    }
                    .buttonStyle(.borderedProminent)
                }

                Button("Dock") {
                    onDockBack()
                }
                .buttonStyle(.bordered)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(OBColor.surface(scheme))

            Rectangle()
                .fill(OBColor.border(scheme))
                .frame(height: 1)

            // Full-bleed live VM screen
            ZStack {
                Color.black
                #if canImport(Virtualization)
                if let liveVM = state.liveVZVirtualMachine, state.vmState.isActive {
                    LiveVMDisplayView(virtualMachine: liveVM)
                } else {
                    VStack(spacing: 12) {
                        Image(systemName: "desktopcomputer")
                            .font(.system(size: 36))
                            .foregroundStyle(.secondary)
                        Text("Ubuntu VM is not running")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                        if state.vmReadiness.readyToBoot {
                            Button("Start Ubuntu VM") {
                                Task { await state.startAgentVM() }
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }
                }
                #else
                Text("Virtualization unavailable")
                    .foregroundStyle(.secondary)
                #endif
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
