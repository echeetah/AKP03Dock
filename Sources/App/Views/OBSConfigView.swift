// <module id="App.OBSConfigView" version="1.0.0" domain="DOM-UI" layer="LAY-UI">
//   <purpose>OBS connection sheet.</purpose>
//   <map>
//     <symbol name="OBSConfigView">public struct OBSConfigView: View {</symbol>
//   </map>
//   <changes>[v1.0.0 — GRACE 7 port 2026-12-15: header added]</changes>
// </module>

import SwiftUI
import Core

public struct OBSConfigView: View {
    @ObservedObject var obsClient: OBSClient
    
    @State private var host: String = "localhost"
    @State private var port: Int = 4455
    @State private var password: String = ""
    
    public init(obsClient: OBSClient) {
        self.obsClient = obsClient
    }
    
    public var body: some View {
        SheetChrome(micro: "WebSocket v5 · port \(port)", title: "OBS Studio") {
            // Terminal flags, as in the window header: every one is live state from OBS.
            StatusFlagsView(flags: [
                StatusFlag("LINK", on: obsClient.isConnected),
                StatusFlag("REC", on: obsClient.isConnected && obsClient.isRecording),
                StatusFlag("LIVE", on: obsClient.isConnected && obsClient.isStreaming),
            ])
        } content: {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    FormField("Host") { TextField("localhost", text: $host) }
                    FormField("Port") { TextField("4455", value: $port, format: .number.grouping(.never)) }
                        .frame(width: 90)
                }
                FormField("Password") {
                    SecureField("Optional", text: $password)
                        .textFieldStyle(.industrial)
                }

                HStack {
                    if obsClient.isConnected, !obsClient.currentScene.isEmpty {
                        VStack(alignment: .leading, spacing: 2) {
                            FormLabel("Active Scene")
                            Text(obsClient.currentScene.uppercased())
                                .font(AppFonts.label(11, weight: .bold))
                                .foregroundColor(IndustrialUI.orange)
                        }
                    }
                    Spacer()
                    if obsClient.isConnected {
                        Button("Disconnect") { obsClient.disconnect() }
                            .buttonStyle(.industrialDestructive)
                    } else {
                        Button("Connect") {
                            obsClient.updateConnectionSettings(host: host, port: port, password: password)
                            obsClient.connect()
                        }
                        .buttonStyle(.industrialPrimary)
                        .keyboardShortcut(.defaultAction)
                    }
                }
            }
            .padding(20)
        }
        .frame(width: 400)
        .onAppear {
            host = obsClient.host
            port = obsClient.port
            password = obsClient.password
        }
    }
}
