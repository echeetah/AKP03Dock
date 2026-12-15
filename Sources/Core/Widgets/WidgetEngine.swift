// <module id="Core.WidgetEngine" version="1.0.0" domain="DOM-WIDGETS" layer="LAY-ENGINE">
//   <purpose>Ticks live widget keys once a second and pushes their images to the device.</purpose>
//   <context>Runs on its own queue; stopAll is safe from any thread.</context>
//   <map>
//     <symbol name="WidgetEngine">Manages periodic updates for dynamic widgets (CPU, RAM, Clock, Network, Disk, Battery) on the AKP03 display</symbol>
//     <symbol name="WidgetEngine.setActiveWidgets">Update the set of active widgets for the current page</symbol>
//     <symbol name="WidgetEngine.updateWidget">Add, update, or remove a single button's widget tracking without needing the full</symbol>
//     <symbol name="WidgetEngine.stopAll">Stop all widget updates</symbol>
//   </map>
//   <changes>[v1.0.0 — GRACE 7 port 2026-12-15: header added]</changes>
// </module>

import Foundation
import AppKit
import HID

/// Manages periodic updates for dynamic widgets (CPU, RAM, Clock, Network, Disk, Battery) on the AKP03 display.
public class WidgetEngine {
    
    private var activeWidgets: [Int: WidgetType] = [:]
    private var rotate: Bool = false
    private var timer: DispatchSourceTimer?
    private let queue = DispatchQueue(label: "com.akp03dock.widgetengine", qos: .userInteractive)

    public var onWidgetFrameReady: ((Int, Data) -> Void)?

    public init() {}

    deinit {
        stopAll()
    }

    /// Update the set of active widgets for the current page.
    /// - Parameter rotate: Whether rendered frames need a 90° clockwise rotation for the
    ///   connected device model (see `DeviceModel.requiresImageRotation`).
    public func setActiveWidgets(_ widgets: [Int: WidgetType], rotate: Bool = false) {
        queue.async { [weak self] in
            guard let self = self else { return }
            self.activeWidgets = widgets
            self.rotate = rotate

            if widgets.isEmpty {
                self.stopTimer()
            } else {
                self.ensureTimerRunning()
                self.tick() // Immediate first frame
            }
        }
    }
    
    /// Add, update, or remove a single button's widget tracking without needing the full
    /// page's active-widget set. Used when only one button is re-rendered outside a full-page
    /// render (e.g. `DockController.renderButton(at:)` after a single config edit) — without
    /// this, that button's freshly-pushed image would render correctly once and then get
    /// silently overwritten by the next periodic tick, which iterates the *old* `activeWidgets`
    /// entry (still pointing at whatever widget the button had before the edit).
    /// - Parameter widgetType: Pass `nil` to stop tracking this button (it's no longer a widget).
    public func updateWidget(forButton index: Int, widgetType: WidgetType?, rotate: Bool = false) {
        queue.async { [weak self] in
            guard let self = self else { return }
            self.rotate = rotate
            if let widgetType = widgetType {
                self.activeWidgets[index] = widgetType
            } else {
                self.activeWidgets.removeValue(forKey: index)
            }

            if self.activeWidgets.isEmpty {
                self.stopTimer()
            } else {
                self.ensureTimerRunning()
            }
        }
    }

    /// Stop all widget updates.
    public func stopAll() {
        queue.async { [weak self] in
            self?.activeWidgets.removeAll()
            self?.stopTimer()
        }
    }
    
    // MARK: - Timer Loop
    
    private func ensureTimerRunning() {
        guard timer == nil else { return }
        
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 1.0, repeating: .seconds(1))
        t.setEventHandler { [weak self] in
            self?.tick()
        }
        t.resume()
        self.timer = t
    }
    
    private func stopTimer() {
        timer?.cancel()
        timer = nil
    }
    
    private func tick() {
        for (buttonIndex, widgetType) in activeWidgets {
            if let jpegData = ImageRenderer.render(
                source: .dynamicWidget(widgetType),
                size: ImageRenderer.defaultSize,
                rotate: rotate
            ) {
                onWidgetFrameReady?(buttonIndex, jpegData)
            }
        }
    }
}
