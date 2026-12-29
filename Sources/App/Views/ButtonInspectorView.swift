// <module id="App.ButtonInspectorView" version="1.1.0" domain="DOM-UI" layer="LAY-UI">
//   <purpose>Inspector for a key or side button: display mode, widget, action, long press.</purpose>
//   <context>Recreated per control and page (view identity), so state never leaks between keys.</context>
//   <map>
//     <symbol name="ButtonInspectorView">public struct ButtonInspectorView: View {</symbol>
//     <symbol name="SectionHeader">Section heading used across the inspector, so every section is labelled the same way</symbol>
//     <symbol name="MultiActionEditor">A flat list editor for `Action.multiAction(actions:delayMs:)`: add/remove/reorder a sequence</symbol>
//     <symbol name="LongPressActionEditor">The parameter fields for one sub-action, without the reorder/delete chrome that</symbol>
//     <symbol name="MultiActionStepRow">A single row within `MultiActionEditor`, editing one sub-action</symbol>
//   </map>
//   <invariant id="INV-R2-D03-F58F6B9" checks="REQ-R2-D03" accepts="EXP-R2-D03" proof="profile.edit-rolled-back" logs="evidence" />
//   <changes>[v1.1.0 — R2-D03] [v1.0.0 — GRACE 7 port 2026-12-15: header added]</changes>
// </module>

import SwiftUI
import Core
import HID
import AppKit

public struct ButtonInspectorView: View {
    @ObservedObject var controller: DockController
    let buttonIndex: Int
    
    @State private var title: String = ""
    @State private var iconType: IconType = .sfSymbol
    @State private var sfSymbolName: String = "star.fill"
    @State private var solidColor: Color = .blue
    @State private var filePath: String = ""
    @State private var appIconBundleID: String = ""
    @State private var gifPath: String = ""
    @State private var selectedWidget: WidgetType = .cpu
    
    @State private var actionType: ActionType = .none
    @State private var hotkeyChar: String = ""
    @State private var hotkeyCode: Int = 0
    @State private var cmdKey: Bool = false
    @State private var shiftKey: Bool = false
    @State private var optKey: Bool = false
    @State private var ctrlKey: Bool = false
    
    @State private var mouseFields = MouseActionFields()

    @State private var appBundleID: String = ""
    @State private var urlString: String = "https://"
    @State private var mediaAction: MediaAction = .playPause
    @State private var shellCommand: String = ""
    @State private var shortcutName: String = ""
    @State private var targetPageIndex: Int = 0
    @State private var targetProfileID: UUID = UUID()
    
    @State private var obsCommand: OBSCommandType = .record
    @State private var obsSceneName: String = "Scene"
    @State private var obsSourceMute: String = "Mic/Aux"

    @State private var longPressStep = MultiActionStep()
    @State private var doubleTapStep = MultiActionStep()
    @State private var toggleStep = MultiActionStep()
    @State private var toggleSymbol: String = ""
    @State private var toggleImagePath: String = ""
    @State private var typeTextValue: String = ""

    @State private var multiActionSteps: [MultiActionStep] = []
    @State private var multiActionDelayMs: Int = 100

    /// Guards against `save()` running as a side effect of `loadConfig()` programmatically
    /// restoring `@State` from `onAppear` — each restored property has an `.onChange` that
    /// calls `save()`, which would otherwise trigger a redundant (and, if ever mid-restoration,
    /// incomplete/stale) save right after load.
    @State private var isLoadingConfig = false

    /// Presents the searchable SF Symbol grid, so a symbol can be chosen without knowing its
    /// exact name. The text field remains authoritative — the browser only fills it in.
    @State private var showingSymbolBrowser = false


    enum IconType: String, CaseIterable {
        case sfSymbol = "SF Symbol"
        case widget = "Live Widget"
        case animatedGIF = "GIF Animation"
        case colorText = "Color & Text"
        case customFile = "Custom Image"
        case appIcon = "App Icon"
    }
    
    enum ActionType: String, CaseIterable {
        case none = "None"
        case hotkey = "Keyboard Shortcut"
        case mouse = "Mouse Action"
        case launchApp = "Open App"
        case openURL = "Open URL"
        case mediaControl = "Media Control"
        case obsAction = "OBS Studio"
        case shellCommand = "Run Command"
        case runShortcut = "Run Shortcut"
        case typeText = "Type Text"
        case switchPage = "Switch Page"
        case switchProfile = "Switch Profile"
        case multiAction = "Multi-Action"
        case openFolder = "Open Folder"
        case folderBack = "Back (Leave Folder)"
        case micMute = "Mic Mute"
    }

    /// A single sub-action, used both for the steps of a multi-action and for a button's
    /// long-press action.
    ///
    /// Intentionally a reduced set: no nested multi-actions, and no navigation actions
    /// (switch page/profile, folders). Navigation on a long press would be surprising — you
    /// would be looking at a different page by the time you let go.
    enum SubActionType: String, CaseIterable {
        case none = "None"
        case hotkey = "Hotkey"
        case mouse = "Mouse"
        case launchApp = "Open App"
        case openURL = "Open URL"
        case mediaControl = "Media Control"
        case shellCommand = "Run Command"
        case typeText = "Type Text"
    }

    struct MultiActionStep: Identifiable {
        let id = UUID()
        /// Unset by default. It was `.hotkey`, so opening a key with no long press and changing
        /// anything saved "hold = A" on it and moved its action to release.
        var type: SubActionType = .none
        var hotkeyCode: Int = 0
        var cmdKey: Bool = false
        var shiftKey: Bool = false
        var optKey: Bool = false
        var ctrlKey: Bool = false
        var appBundleID: String = ""
        var urlString: String = "https://"
        var mediaAction: MediaAction = .playPause
        var mouse = MouseActionFields()
        var shellCommand: String = ""
        var text: String = ""

        var asAction: Action {
            switch type {
            case .none:
                return .none
            case .typeText:
                return .typeText(text: text)
            case .shellCommand:
                return .shellCommand(command: shellCommand)
            case .hotkey:
                return .hotkey(HotkeyAction(keyCode: hotkeyCode, command: cmdKey, shift: shiftKey, option: optKey, control: ctrlKey))
            case .mouse:
                return .mouse(mouse.action)
            case .launchApp:
                return .launchApp(bundleIdentifier: appBundleID)
            case .openURL:
                return .openURL(url: urlString)
            case .mediaControl:
                return .mediaControl(mediaAction)
            }
        }

        static func from(_ action: Action) -> MultiActionStep {
            var step = MultiActionStep()
            switch action {
            case .hotkey(let hk):
                step.type = .hotkey
                step.hotkeyCode = hk.keyCode
                step.cmdKey = hk.command
                step.shiftKey = hk.shift
                step.optKey = hk.option
                step.ctrlKey = hk.control
            case .mouse(let mouseAction):
                step.type = .mouse
                step.mouse = MouseActionFields(mouseAction)
            case .launchApp(let bundleID):
                step.type = .launchApp
                step.appBundleID = bundleID
            case .openURL(let url):
                step.type = .openURL
                step.urlString = url
            case .mediaControl(let media):
                step.type = .mediaControl
                step.mediaAction = media
            case .shellCommand(let command):
                step.type = .shellCommand
                step.shellCommand = command
            case .typeText(let text):
                step.type = .typeText
                step.text = text
            default:
                // Anything this reduced editor can't represent (multi-action, navigation)
                // reads back as None rather than being silently mangled into something else.
                step.type = .none
            }
            return step
        }
    }
    
    enum OBSCommandType: String, CaseIterable {
        case record = "Toggle Recording"
        case stream = "Toggle Streaming"
        case scene = "Switch Scene"
        case mute = "Toggle Audio Mute"
    }
    
    private let popularSymbols = [
        "play.fill", "pause.fill", "forward.fill", "backward.fill",
        "speaker.wave.3.fill", "speaker.slash.fill", "mic.fill", "mic.slash.fill",
        "safari.fill", "terminal.fill", "folder.fill", "gear",
        "camera.fill", "video.fill", "bubble.left.fill", "waveform",
        "bell.fill", "star.fill", "heart.fill", "power"
    ]
    
    public init(controller: DockController, buttonIndex: Int) {
        self.controller = controller
        self.buttonIndex = buttonIndex
    }

    /// This key's real action code, as measured on hardware — never a literal. The redesign
    /// first shipped with "REPORT 0x01" on every key and "REPORT 0x02" for long press, neither
    /// of which the device sends; micrographics are only worth having if they are true.
    private var wireCode: String {
        ButtonID(rawValue: UInt8(buttonIndex)).map { hexCode($0.actionCode) } ?? "—"
    }

    /// When the primary action actually fires. Binding a long press defers it to release, so
    /// "KEY_DOWN" would be wrong in exactly that case.
    private var primaryTriggerLabel: String {
        if doubleTapStep.type != .none { return "AFTER \(Int(DockController.doubleTapWindow * 1000))MS (SINGLE TAP)" }
        return longPressStep.type == .none ? "ON_PRESS (KEY_DOWN)" : "ON_RELEASE (SHORT PRESS)"
    }

    /// The 3 physical push-buttons below the display grid (indices 6-8) have no screen.
    private var isSideButton: Bool { buttonIndex >= 6 }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Hardware Header
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 3) {
                        MicroText("Hardware Inspector Bay")
                        HStack(spacing: 8) {
                            Text(isSideButton ? "SW-0\(buttonIndex - 5)" : "KEY-0\(buttonIndex + 1)")
                                .font(AppFonts.dot(22, weight: .black))
                                .foregroundColor(IndustrialUI.ink)

                            Text(isSideButton ? "TACTILE SWITCH · NO LCD" : "60×60 LCD DISPLAY")
                                .font(AppFonts.label(9, weight: .semibold))
                                .foregroundColor(isSideButton ? IndustrialUI.dim : IndustrialUI.orange)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(
                                    RoundedRectangle(cornerRadius: 3)
                                        .stroke(isSideButton ? IndustrialUI.line : IndustrialUI.orange.opacity(0.4), lineWidth: 1)
                                        .background(isSideButton ? Color.clear : IndustrialUI.orange.opacity(0.1))
                                )
                        }

                        Text(isSideButton ? "Round tactile push button (⌀13mm)" : "Full-color 60×60 SPI display cap")
                            .font(AppFonts.mono(10))
                            .foregroundColor(IndustrialUI.dim)
                    }

                    Spacer()

                    Button("Clear") { clearButton() }
                        .buttonStyle(.industrialDestructive)
                }

                // Side buttons have no screen, so there's nothing to configure in the
                // Appearance section — only the trigger action below applies to them.
                if !isSideButton {
                    // MARK: - Appearance Section
                    ChassisCard(title: "LCD Appearance Matrix", subtitle: iconType.rawValue) {
                        FormField("Title Overlay") {
                            TextField("None", text: $title)
                                .onChange(of: title) { _ in save() }
                        }

                        // All options visible as keys rather than hidden in a pop-up menu.
                        FormField("Display Mode") {
                            SegmentGrid(IconType.allCases, selection: $iconType, columns: 3) { $0.rawValue }
                                .onChange(of: iconType) { _ in save() }
                        }
                    
                    switch iconType {
                    case .sfSymbol:
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                TextField("Symbol Name", text: $sfSymbolName)
                                    .textFieldStyle(.industrial)
                                    .onChange(of: sfSymbolName) { _ in save() }
                                
                                Image(systemName: sfSymbolName.isEmpty ? "questionmark" : sfSymbolName)
                                    .font(.title2)
                                    .frame(width: 32, height: 32)
                            }
                            
                            HStack {
                                FormLabel("Presets")
                                Spacer()
                                Button("Browse All…") { showingSymbolBrowser = true }
                            }

                            
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 32))], spacing: 8) {
                                ForEach(popularSymbols, id: \.self) { symbol in
                                    Button(action: {
                                        sfSymbolName = symbol
                                        save()
                                    }) {
                                        Image(systemName: symbol)
                                            .font(.system(size: 14))
                                            .frame(width: 28, height: 28)
                                            .background(RoundedRectangle(cornerRadius: 4).fill(sfSymbolName == symbol ? IndustrialUI.activeFill : IndustrialUI.panelHi))
                                            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(sfSymbolName == symbol ? IndustrialUI.orange : IndustrialUI.line, lineWidth: 1))
                                            .foregroundColor(sfSymbolName == symbol ? IndustrialUI.orange : IndustrialUI.ink)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        
                    case .widget:
                        VStack(alignment: .leading, spacing: 8) {
                            FormLabel("Widget")

                            // Plain buttons, so the selection repaints when `selectedWidget` is set
                            // from `loadConfig()` — the AppKit radio group did not.
                            SegmentGrid(WidgetType.allCases, selection: $selectedWidget, columns: 3,
                                        label: Self.shortName) { save() }

                            Text("Live gauges and clocks will automatically tick in real-time on the device screen.")
                                .font(AppFonts.label(9.5))
                                .foregroundColor(IndustrialUI.dim)
                        }
                        
                    case .animatedGIF:
                        HStack {
                            TextField("GIF Path", text: $gifPath)
                                .textFieldStyle(.industrial)
                                .onChange(of: gifPath) { _ in save() }
                            
                            Button("Browse...") {
                                chooseGIFFile()
                            }
                        }
                        
                    case .colorText:
                        ColorPicker(selection: $solidColor) { FormLabel("Background Color") }
                            .onChange(of: solidColor) { _ in save() }
                        
                    case .customFile:
                        HStack {
                            TextField("File Path", text: $filePath)
                                .textFieldStyle(.industrial)
                                .onChange(of: filePath) { _ in save() }

                            Button("Browse...") {
                                chooseFile()
                            }
                        }

                    case .appIcon:
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                TextField("Bundle ID (e.g. com.apple.Safari)", text: $appIconBundleID)
                                    .textFieldStyle(.industrial)
                                    .onChange(of: appIconBundleID) { _ in save() }

                                Button("Pick...") {
                                    chooseAppIcon()
                                }
                            }

                            Text("Uses the app's own icon, resolved live — it stays current if the app updates its icon.")
                                .font(AppFonts.mono(9.5))
                                .foregroundColor(IndustrialUI.dim)

                            // Where the number comes from, and why it may not match what the
                            // app shows internally. This is the first thing people ask when a
                            // chat app says 2 unread and the key says 1.
                            Label {
                                Text("Shows the app's notification badge, and the key bounces when it goes up. The number is whatever the app puts on its Dock icon — apps that count unread chats rather than messages will differ from what you see inside them. Only apps kept in the Dock can be read.")
                            } icon: {
                                Image(systemName: "bell.badge")
                            }
                            .font(AppFonts.mono(9.5))
                            .foregroundColor(IndustrialUI.dim)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                }
                }

                // MARK: - Action Section
                ChassisCard(title: "PCB Action Router", subtitle: "CODE \(wireCode)") {
                    SolderPadView(label: primaryTriggerLabel, code: "CODE \(wireCode)", isConnected: actionType != .none)

                    FormField("Action Category") {
                        SegmentGrid(ActionType.allCases, selection: $actionType, columns: 3) { $0.rawValue }
                            .onChange(of: actionType) { _ in save() }
                    }
                    
                    switch actionType {
                    case .none:
                        Text("No action will be triggered when pressed.")
                            .font(AppFonts.mono(9.5))
                            .foregroundColor(IndustrialUI.dim)
                        
                    case .hotkey:
                        HotkeyEditorView(
                            keyCode: $hotkeyCode,
                            command: $cmdKey,
                            shift: $shiftKey,
                            option: $optKey,
                            control: $ctrlKey,
                            onChange: save
                        )

                    case .mouse:
                        MouseActionEditorView(
                            kind: $mouseFields.kind,
                            scrollDirection: $mouseFields.scrollDirection,
                            scrollAmount: $mouseFields.scrollAmount,
                            clickButton: $mouseFields.clickButton,
                            clickCount: $mouseFields.clickCount,
                            onChange: save
                        )

                    case .launchApp:
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                TextField("Bundle ID (e.g. com.apple.Safari)", text: $appBundleID)
                                    .textFieldStyle(.industrial)
                                    .onChange(of: appBundleID) { _ in save() }

                                Button("Pick App...") {
                                    chooseApp()
                                }
                            }

                            // The indicator isn't self-explanatory — the first question it got
                            // asked was "what does the green circle mean?".
                            HStack(spacing: 5) {
                                Circle().fill(IndustrialUI.orange).frame(width: 7, height: 7)
                                Text("frontmost")
                                Circle().fill(Color.secondary).frame(width: 7, height: 7)
                                Text("running")
                                Text("· shown in the key's lower-left corner")
                            }
                            .font(AppFonts.mono(9.5))
                            .foregroundColor(IndustrialUI.dim)
                        }
                        
                    case .openURL:
                        TextField("Website URL", text: $urlString)
                            .textFieldStyle(.industrial)
                            .onChange(of: urlString) { _ in save() }
                        
                    case .mediaControl:
                        MediaActionGrid(selection: $mediaAction)
                        .onChange(of: mediaAction) { _ in save() }
                        
                    case .obsAction:
                        VStack(alignment: .leading, spacing: 10) {
                            SegmentGrid(OBSCommandType.allCases, selection: $obsCommand, columns: 2) { $0.rawValue }
                            .onChange(of: obsCommand) { _ in save() }
                            
                            if obsCommand == .scene {
                                TextField("Scene Name", text: $obsSceneName)
                                    .textFieldStyle(.industrial)
                                    .onChange(of: obsSceneName) { _ in save() }
                            } else if obsCommand == .mute {
                                TextField("Audio Source Name", text: $obsSourceMute)
                                    .textFieldStyle(.industrial)
                                    .onChange(of: obsSourceMute) { _ in save() }
                            }
                        }
                        
                    case .shellCommand:
                        TextField("Shell script command", text: $shellCommand)
                            .textFieldStyle(.industrial)
                            .onChange(of: shellCommand) { _ in save() }
                        
                    case .switchPage:
                        FormField("Target Page") {
                            SegmentGrid(Array(0..<(controller.activeProfile?.pages.count ?? 0)),
                                        selection: $targetPageIndex, columns: 4) { String(format: "%02d", $0 + 1) }
                        }
                        .onChange(of: targetPageIndex) { _ in save() }

                    case .typeText:
                        VStack(alignment: .leading, spacing: 6) {
                            TextField("Text to type", text: $typeTextValue, axis: .vertical)
                                .lineLimit(1...6)
                                .textFieldStyle(.industrial)
                                .onChange(of: typeTextValue) { _ in save() }
                            Text("Typed into the front app as if from the keyboard. Any characters, emoji included; new lines press Return.")
                                .font(AppFonts.mono(9.5))
                                .foregroundColor(IndustrialUI.dim)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                    case .runShortcut:
                        VStack(alignment: .leading, spacing: 6) {
                            TextField("Shortcut name (exactly as in Shortcuts.app)", text: $shortcutName)
                                .textFieldStyle(.industrial)
                                .onChange(of: shortcutName) { _ in save() }

                            Text("Runs via the `shortcuts` command, so Shortcuts.app is not brought to the front.")
                                .font(AppFonts.mono(9.5))
                                .foregroundColor(IndustrialUI.dim)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                    case .openFolder:
                        VStack(alignment: .leading, spacing: 8) {
                            FormLabel("Folder Page")
                            SegmentGrid(Array(0..<(controller.activeProfile?.pages.count ?? 0)),
                                        selection: $targetPageIndex, columns: 2) {
                                controller.activeProfile?.pages[safe: $0]?.name ?? "Page \($0 + 1)"
                            }
                            .onChange(of: targetPageIndex) { _ in save() }

                            Button("New Folder Page…") {
                                createFolderPage()
                            }

                            Text("Opens the chosen page and remembers where you came from, so a \"Back\" button returns here. New folder pages get a Back button on their first key.")
                                .font(AppFonts.mono(9.5))
                                .foregroundColor(IndustrialUI.dim)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                    case .micMute:
                        FormNote(InputDevices.canMute()
                                 ? "Mutes the Mac's microphone for every app at once, so the key always knows the real state. Pair it with the MIC widget as the key's image. Meeting apps show their own mute separately: they will look unmuted while the system mic is off."
                                 : "\(InputDevices.inputName() ?? "This input") has no software mute, so the Mac cannot mute it and this action will do nothing. Use the meeting app's mute shortcut instead; the MIC widget still shows whether the mic is in use.")

                    case .folderBack:
                        Text("Returns to whichever page opened this folder. Falls back to the first page if this page wasn't entered as a folder.")
                            .font(AppFonts.mono(9.5))
                            .foregroundColor(IndustrialUI.dim)
                            .fixedSize(horizontal: false, vertical: true)

                    case .switchProfile:
                        FormField("Target Profile") {
                            SegmentGrid(controller.profiles.map(\.id), selection: $targetProfileID, columns: 2) { id in
                                controller.profiles.first { $0.id == id }?.name ?? "—"
                            }
                        }
                        .onChange(of: targetProfileID) { _ in save() }

                    case .multiAction:
                        MultiActionEditor(steps: $multiActionSteps, delayMs: $multiActionDelayMs, onChange: save)
                    }
                }

                // MARK: - Long Press Section
                ChassisCard(title: "Long Press Secondary Router", subtitle: "HOLD \(Int(DockController.longPressThreshold * 1000))MS") {
                    // There is no separate long-press report: the device sends this key's code on
                    // press and again on release, and a long press is the gap between the two.
                    SolderPadView(label: "ON_LONG_PRESS", code: "CODE \(wireCode) HELD", isConnected: longPressStep.type != .none)

                    FormField("Hold Action") {
                        SegmentGrid(SubActionType.allCases, selection: $longPressStep.type, columns: 4) { $0.rawValue }
                    }
                    .onChange(of: longPressStep.type) { _ in save() }

                    if longPressStep.type == .none {
                        Text("Nothing bound. The trigger action above fires the moment the key goes down.")
                            .font(AppFonts.mono(9.5))
                            .foregroundColor(IndustrialUI.dim)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        LongPressActionEditor(step: $longPressStep, onChange: save)

                        // Worth stating plainly: binding a long press changes when the
                        // primary action fires, and that surprises people otherwise.
                        Text("Hold for 0.5s to run this. While a long press is bound, the trigger action above fires on release instead of on press — a short press can't be recognised until it ends.")
                            .font(AppFonts.mono(9.5))
                            .foregroundColor(IndustrialUI.dim)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                // MARK: - Double Tap Section
                ChassisCard(title: "Double Tap Router", subtitle: "WINDOW \(Int(DockController.doubleTapWindow * 1000))MS") {
                    SolderPadView(label: "ON_DOUBLE_TAP", code: "CODE \(wireCode) ×2", isConnected: doubleTapStep.type != .none)
                    FormField("Double Tap Action") {
                        SegmentGrid(SubActionType.allCases, selection: $doubleTapStep.type, columns: 4) { $0.rawValue }
                    }
                    .onChange(of: doubleTapStep.type) { _ in save() }
                    if doubleTapStep.type != .none {
                        LongPressActionEditor(step: $doubleTapStep, onChange: save)
                        Text("Two presses within 0.3s run this. A single press then waits 0.3s before its action runs, to be sure no second press is coming.")
                            .font(AppFonts.mono(9.5))
                            .foregroundColor(IndustrialUI.dim)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                // MARK: - Toggle Section
                ChassisCard(title: "Toggle · Second State", subtitle: "A ↔ B") {
                    SolderPadView(label: "STATE_B", code: "ALTERNATE", isConnected: toggleStep.type != .none)
                    FormField("Every Other Press") {
                        SegmentGrid(SubActionType.allCases, selection: $toggleStep.type, columns: 4) { $0.rawValue }
                    }
                    .onChange(of: toggleStep.type) { _ in save() }
                    if toggleStep.type != .none {
                        LongPressActionEditor(step: $toggleStep, onChange: save)
                        if !isSideButton {
                            FormField("Icon While On") {
                                HStack {
                                    TextField("SF Symbol, e.g. mic.slash.fill", text: $toggleSymbol)
                                        .textFieldStyle(.industrial)
                                        .onChange(of: toggleSymbol) { _ in
                                            if !toggleSymbol.isEmpty { toggleImagePath = "" }
                                            save()
                                        }
                                    Button("Image…") { chooseToggleImage() }
                                }
                            }
                            if !toggleImagePath.isEmpty {
                                FormNote((toggleImagePath as NSString).lastPathComponent)
                            }
                        }
                        Text("Presses alternate: the trigger action above, then this one, then the trigger again. The key shows the second icon while it is on.")
                            .font(AppFonts.mono(9.5))
                            .foregroundColor(IndustrialUI.dim)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding()
        }
        .industrialPanelDefaults()
        .onAppear {
            loadConfig()
        }
        .sheet(isPresented: $showingSymbolBrowser) {
            SymbolBrowserView { symbol in
                sfSymbolName = symbol
                save()
            }
        }
    }

    // MARK: - State Management

    private func loadConfig() {
        isLoadingConfig = true
        defer {
            // `.onChange` handlers run on the next SwiftUI update cycle, not synchronously
            // within this function, so the guard must stay up until after that cycle has
            // had a chance to run — otherwise it would be cleared before the very
            // `.onChange` calls it exists to suppress ever fire.
            DispatchQueue.main.async { isLoadingConfig = false }
        }

        guard let config = controller.activePage?.buttons[buttonIndex] else {
            title = ""
            iconType = .sfSymbol
            sfSymbolName = "star.fill"
            actionType = .none
            longPressStep = MultiActionStep()
            return
        }

        title = config.title ?? ""

        switch config.imageSource {
        case .sfSymbol(let name):
            iconType = .sfSymbol
            sfSymbolName = name
        case .dynamicWidget(let widget):
            iconType = .widget
            selectedWidget = widget
        case .animatedGIF(let path):
            iconType = .animatedGIF
            gifPath = path
        case .generated(let color, _):
            iconType = .colorText
            solidColor = Color(red: Double(color.r)/255.0, green: Double(color.g)/255.0, blue: Double(color.b)/255.0)
        case .file(let path):
            iconType = .customFile
            filePath = path
        case .appIcon(let bundleIdentifier):
            iconType = .appIcon
            appIconBundleID = bundleIdentifier
        }

        switch config.action {
        case .none:
            actionType = .none
        case .hotkey(let hk):
            actionType = .hotkey
            hotkeyCode = hk.keyCode
            cmdKey = hk.command
            shiftKey = hk.shift
            optKey = hk.option
            ctrlKey = hk.control
        case .mouse(let mouseAction):
            actionType = .mouse
            mouseFields = MouseActionFields(mouseAction)
        case .launchApp(let bundleID):
            actionType = .launchApp
            appBundleID = bundleID
        case .openURL(let url):
            actionType = .openURL
            urlString = url
        case .mediaControl(let media):
            actionType = .mediaControl
            mediaAction = media
        case .obs(let obs):
            actionType = .obsAction
            switch obs {
            case .toggleRecord:
                obsCommand = .record
            case .toggleStream:
                obsCommand = .stream
            case .switchScene(let scene):
                obsCommand = .scene
                obsSceneName = scene
            case .toggleAudioMute(let source):
                obsCommand = .mute
                obsSourceMute = source
            }
        case .widget(let widget):
            actionType = .none
            selectedWidget = widget
        case .shellCommand(let cmd):
            actionType = .shellCommand
            shellCommand = cmd
        case .runShortcut(let name):
            actionType = .runShortcut
            shortcutName = name
        case .typeText(let text):
            actionType = .typeText
            typeTextValue = text
        case .switchPage(let idx):
            actionType = .switchPage
            targetPageIndex = idx
        case .switchProfile(let id):
            actionType = .switchProfile
            targetProfileID = id
        case .multiAction(let actions, let delayMs):
            actionType = .multiAction
            multiActionSteps = actions.map { MultiActionStep.from($0) }
            multiActionDelayMs = delayMs
        case .openFolder(let pageIndex):
            actionType = .openFolder
            targetPageIndex = pageIndex
        case .folderBack:
            actionType = .folderBack
        case .microphoneMute:
            actionType = .micMute
        }

        longPressStep = config.longPressAction.map { MultiActionStep.from($0) } ?? MultiActionStep()
        doubleTapStep = config.doubleTapAction.map { MultiActionStep.from($0) } ?? MultiActionStep()
        toggleStep = config.toggleAction.map { MultiActionStep.from($0) } ?? MultiActionStep()
        switch config.toggleImageSource {
        case .sfSymbol(let name)?: toggleSymbol = name; toggleImagePath = ""
        case .file(let path)?: toggleImagePath = path; toggleSymbol = ""
        default: toggleSymbol = ""; toggleImagePath = ""
        }
    }
    
    private func save() {
        guard !isLoadingConfig else { return }

        let imageSource: ImageSource
        switch iconType {
        case .sfSymbol:
            imageSource = .sfSymbol(name: sfSymbolName.isEmpty ? "star.fill" : sfSymbolName)
        case .widget:
            imageSource = .dynamicWidget(selectedWidget)
        case .animatedGIF:
            imageSource = .animatedGIF(path: gifPath)
        case .colorText:
            // `.redComponent` & co. raise an Objective-C exception (uncatchable in Swift, so
            // an outright crash) when the NSColor isn't in an RGB color space — which happens
            // for grays and catalog colors that SwiftUI's ColorPicker can hand back. Convert
            // to sRGB first, and fall back to black if even that fails.
            let nsColor = NSColor(solidColor).usingColorSpace(.sRGB) ?? .black
            let r = UInt8(max(0, min(255, nsColor.redComponent * 255)))
            let g = UInt8(max(0, min(255, nsColor.greenComponent * 255)))
            let b = UInt8(max(0, min(255, nsColor.blueComponent * 255)))
            imageSource = .generated(color: ColorRGB(r: r, g: g, b: b), text: title.isEmpty ? nil : title)
        case .customFile:
            imageSource = .file(path: filePath)
        case .appIcon:
            imageSource = .appIcon(bundleIdentifier: appIconBundleID)
        }
        
        let action: Action
        switch actionType {
        case .none:
            action = (iconType == .widget) ? .widget(selectedWidget) : .none
        case .hotkey:
            action = .hotkey(HotkeyAction(keyCode: hotkeyCode, command: cmdKey, shift: shiftKey, option: optKey, control: ctrlKey))
        case .mouse:
            action = .mouse(mouseFields.action)
        case .launchApp:
            action = .launchApp(bundleIdentifier: appBundleID)
        case .openURL:
            action = .openURL(url: urlString)
        case .mediaControl:
            action = .mediaControl(mediaAction)
        case .obsAction:
            switch obsCommand {
            case .record:
                action = .obs(.toggleRecord)
            case .stream:
                action = .obs(.toggleStream)
            case .scene:
                action = .obs(.switchScene(sceneName: obsSceneName))
            case .mute:
                action = .obs(.toggleAudioMute(sourceName: obsSourceMute))
            }
        case .shellCommand:
            action = .shellCommand(command: shellCommand)
        case .runShortcut:
            action = .runShortcut(name: shortcutName)
        case .typeText:
            action = .typeText(text: typeTextValue)
        case .switchPage:
            action = .switchPage(pageIndex: targetPageIndex)
        case .switchProfile:
            // Fall back to the first available profile if the current selection doesn't
            // correspond to a real profile (e.g. this is the first time switching to this
            // action type and no explicit pick has been made yet).
            if !controller.profiles.contains(where: { $0.id == targetProfileID }), let first = controller.profiles.first {
                targetProfileID = first.id
            }
            action = .switchProfile(profileID: targetProfileID)
        case .multiAction:
            action = .multiAction(actions: multiActionSteps.map { $0.asAction }, delayMs: multiActionDelayMs)
        case .openFolder:
            action = .openFolder(pageIndex: targetPageIndex)
        case .folderBack:
            action = .folderBack
        case .micMute:
            action = .microphoneMute
        }

        // Stored as nil rather than `.none` when unset, so `ButtonConfig.longPressAction`
        // stays a clean "is a long press bound?" signal for the press-handling logic.
        let longPress: Action? = longPressStep.type == .none ? nil : longPressStep.asAction
        
        let config = ButtonConfig(
            imageSource: imageSource,
            action: action,
            title: title.isEmpty ? nil : title,
            longPressAction: longPress,
            doubleTapAction: doubleTapStep.type == .none ? nil : doubleTapStep.asAction,
            toggleAction: toggleStep.type == .none ? nil : toggleStep.asAction,
            toggleImageSource: toggleStep.type == .none ? nil
                : !toggleImagePath.isEmpty ? .file(path: toggleImagePath)
                : !toggleSymbol.isEmpty ? .sfSymbol(name: toggleSymbol) : nil
        )
        
        controller.updateButtonConfig(at: buttonIndex, config: config)
    }
    
    private func chooseToggleImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .image]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            toggleImagePath = url.path
            toggleSymbol = ""
            save()
        }
    }

    private func clearButton() {
        let config = ButtonConfig(imageSource: .generated(color: .black, text: nil), action: .none, title: nil)
        guard controller.updateButtonConfig(at: buttonIndex, config: config) else { return }
        title = ""
        iconType = .colorText
        solidColor = .black
        actionType = .none
        longPressStep = MultiActionStep()
        doubleTapStep = MultiActionStep()
        toggleStep = MultiActionStep()
        // Then blank the key with the protocol's own clear command rather than leaving a
        // black image sitting in the firmware's slot for it.
        if !isSideButton {
            controller.clearButton(at: buttonIndex)
        }
    }
    
    /// Creates a new folder page and points this button at it in one step, which is how
    /// making a folder actually reads to the user: "this button opens a new folder".
    private func createFolderPage() {
        guard let newIndex = controller.addFolderPage() else { return }
        targetPageIndex = newIndex
        save()
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            filePath = url.path
            save()
        }
    }

    private func chooseAppIcon() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            if let bundle = Bundle(url: url), let bundleID = bundle.bundleIdentifier {
                appIconBundleID = bundleID
            } else {
                appIconBundleID = url.lastPathComponent
            }
            save()
        }
    }
    
    private func chooseGIFFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.gif]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            gifPath = url.path
            save()
        }
    }
    
    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            if let bundle = Bundle(url: url), let bundleID = bundle.bundleIdentifier {
                appBundleID = bundleID
            } else {
                appBundleID = url.lastPathComponent
            }
            save()
        }
    }
}

/// Section heading used across the inspector, so every section is labelled the same way
/// instead of each one hand-rolling an uppercased caption.
struct SectionHeader: View {
    let title: String
    let systemImage: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage)
                .font(AppFonts.mono(9.5))
            Text(title.uppercased())
                .font(AppFonts.mono(9.5))
        }
        .foregroundColor(IndustrialUI.dim)
    }
}

// MARK: - Subcomponent: Multi-Action Editor

/// A flat list editor for `Action.multiAction(actions:delayMs:)`: add/remove/reorder a sequence
/// of simple sub-actions, plus a single shared delay applied between each step (the model has
/// one `delayMs` for the whole sequence, not a per-step delay).
struct MultiActionEditor: View {
    @Binding var steps: [ButtonInspectorView.MultiActionStep]
    @Binding var delayMs: Int
    let onChange: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Runs each step in order when pressed.")
                    .font(AppFonts.mono(9.5))
                    .foregroundColor(IndustrialUI.dim)
                Spacer()
                Button("+ Step", action: addStep)
            }

            if steps.isEmpty {
                Text("No steps yet — tap + to add one.")
                    .font(AppFonts.mono(9.5))
                    .foregroundColor(IndustrialUI.dim)
            }

            ForEach(Array(steps.enumerated()), id: \.element.id) { index, _ in
                MultiActionStepRow(
                    step: $steps[index],
                    canMoveUp: index > 0,
                    canMoveDown: index < steps.count - 1,
                    onMoveUp: { moveStep(at: index, offset: -1) },
                    onMoveDown: { moveStep(at: index, offset: 1) },
                    onDelete: { deleteStep(at: index) },
                    onChange: onChange
                )
            }

            FormField("Delay Between Steps · MS") {
                StepperKeys(value: $delayMs, in: 0...5000, step: 50)
                    .onChange(of: delayMs) { _ in onChange() }
            }
        }
    }

    private func addStep() {
        steps.append(ButtonInspectorView.MultiActionStep(type: .hotkey))
        onChange()
    }

    private func deleteStep(at index: Int) {
        guard steps.indices.contains(index) else { return }
        steps.remove(at: index)
        onChange()
    }

    private func moveStep(at index: Int, offset: Int) {
        let target = index + offset
        guard steps.indices.contains(index), steps.indices.contains(target) else { return }
        steps.swapAt(index, target)
        onChange()
    }
}

/// The parameter fields for one sub-action, without the reorder/delete chrome that
/// `MultiActionStepRow` wraps them in. Used for a button's long-press action, which is a
/// single sub-action rather than a step in a sequence.
struct LongPressActionEditor: View {
    @Binding var step: ButtonInspectorView.MultiActionStep
    let onChange: () -> Void

    var body: some View {
        switch step.type {
        case .none:
            EmptyView()

        case .typeText:
            TextField("Text to type", text: $step.text, axis: .vertical)
                .lineLimit(1...4)
                .textFieldStyle(.industrial)
                .onChange(of: step.text) { _ in onChange() }

        case .shellCommand:
            TextField("Shell command", text: $step.shellCommand)
                .textFieldStyle(.industrial)
                .onChange(of: step.shellCommand) { _ in onChange() }

        case .hotkey:
            HotkeyEditorView(
                keyCode: $step.hotkeyCode,
                command: $step.cmdKey,
                shift: $step.shiftKey,
                option: $step.optKey,
                control: $step.ctrlKey,
                onChange: onChange
            )

        case .mouse:
            MouseActionEditorView(
                kind: $step.mouse.kind,
                scrollDirection: $step.mouse.scrollDirection,
                scrollAmount: $step.mouse.scrollAmount,
                clickButton: $step.mouse.clickButton,
                clickCount: $step.mouse.clickCount,
                onChange: onChange
            )

        case .launchApp:
            TextField("Bundle ID (e.g. com.apple.Safari)", text: $step.appBundleID)
                .textFieldStyle(.industrial)
                .onChange(of: step.appBundleID) { _ in onChange() }

        case .openURL:
            TextField("Website URL", text: $step.urlString)
                .textFieldStyle(.industrial)
                .onChange(of: step.urlString) { _ in onChange() }

        case .mediaControl:
            MediaActionGrid(selection: $step.mediaAction)
            .onChange(of: step.mediaAction) { _ in onChange() }
        }
    }
}

/// A single row within `MultiActionEditor`, editing one sub-action.
struct MultiActionStepRow: View {
    @Binding var step: ButtonInspectorView.MultiActionStep
    let canMoveUp: Bool
    let canMoveDown: Bool
    let onMoveUp: () -> Void
    let onMoveDown: () -> Void
    let onDelete: () -> Void
    let onChange: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                FormLabel("Step")
                Spacer()

                Button(action: onMoveUp) {
                    Image(systemName: "chevron.up")
                }
                .disabled(!canMoveUp)

                Button(action: onMoveDown) {
                    Image(systemName: "chevron.down")
                }
                .disabled(!canMoveDown)

                Button("Delete", action: onDelete)
                    .buttonStyle(.industrialDestructive)
            }

            SegmentGrid(ButtonInspectorView.SubActionType.allCases, selection: $step.type, columns: 4) { $0.rawValue }
                .onChange(of: step.type) { _ in onChange() }

            switch step.type {
            case .none:
                EmptyView()

            case .typeText:
                TextField("Text to type", text: $step.text, axis: .vertical)
                    .lineLimit(1...4)
                    .textFieldStyle(.industrial)
                    .onChange(of: step.text) { _ in onChange() }

            case .shellCommand:
                TextField("Shell command", text: $step.shellCommand)
                    .textFieldStyle(.industrial)
                    .onChange(of: step.shellCommand) { _ in onChange() }

            case .hotkey:
                HotkeyEditorView(
                    keyCode: $step.hotkeyCode,
                    command: $step.cmdKey,
                    shift: $step.shiftKey,
                    option: $step.optKey,
                    control: $step.ctrlKey,
                    onChange: onChange
                )

            case .mouse:
                MouseActionEditorView(
                    kind: $step.mouse.kind,
                    scrollDirection: $step.mouse.scrollDirection,
                    scrollAmount: $step.mouse.scrollAmount,
                    clickButton: $step.mouse.clickButton,
                    clickCount: $step.mouse.clickCount,
                    onChange: onChange
                )

            case .launchApp:
                TextField("Bundle ID (e.g. com.apple.Safari)", text: $step.appBundleID)
                    .textFieldStyle(.industrial)
                    .onChange(of: step.appBundleID) { _ in onChange() }

            case .openURL:
                TextField("Website URL", text: $step.urlString)
                    .textFieldStyle(.industrial)
                    .onChange(of: step.urlString) { _ in onChange() }

            case .mediaControl:
                MediaActionGrid(selection: $step.mediaAction)
                .onChange(of: step.mediaAction) { _ in onChange() }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 4).fill(IndustrialUI.panelHi))
        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(IndustrialUI.line, lineWidth: 1))
    }
}

extension ButtonInspectorView {
    /// Key-sized names for the widget grid; the full names don't fit three to a row.
    static func shortName(_ widget: WidgetType) -> String {
        switch widget {
        case .cpu: return "CPU"
        case .ram: return "RAM"
        case .clock: return "Clock"
        case .network: return "Network"
        case .disk: return "Disk"
        case .battery: return "Battery"
        case .microphone: return "Mic"
        case .camera: return "Camera"
        default: return widget.rawValue
        }
    }
}
