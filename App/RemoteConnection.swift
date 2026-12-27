import SwiftUI

struct RemoteConnection: View {
    let client: Client
    @State private var address = ""
    @State private var expanded = false
    var body: some View {
        Section("Remote Connection") {
            Toggle("Connect over the internet",isOn:Binding(get:{client.away},set:{
                client.send("away",["on":$0])
            })).disabled(!client.ready)
            if client.away {
                Text("Open NectarLink and enable Connect over mobile data in Settings → Connection on your phone.")
                Text("Traffic is encrypted between devices. If a direct connection fails, NectarLink can use a relay. Mobile data charges may apply.")
                    .font(.callout).foregroundStyle(.secondary)
                if let device = client.device {
                    LabeledContent(device.name) {
                        if !device.online { Text("Offline") }
                        else if device.status.hasPrefix("Relay") { Text("Connected via relay") }
                        else { Text("Direct connection") }
                    }
                    if let allowed = device.toggles["remote_files"] {
                        Toggle("Allow file access over relays",isOn:Binding(
                            get:{allowed},
                            set:{client.send("permission",["peer":device.id,"key":"remote_files","on":$0])}))
                        Text("Remote storage also requires permission on your phone.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
                DisclosureGroup("Relay Servers",isExpanded:$expanded) {
                    ForEach(client.relays) { relay in
                        HStack {
                            Toggle(isOn:Binding(get:{relay.active == true},set:{ enabled in
                                edit(enabled ? "enable":"disable",relay.id)
                            })) {
                                Text(URL(string:relay.id)?.host ?? relay.id).lineLimit(1).truncationMode(.middle)
                            }.toggleStyle(.checkbox)
                            Spacer()
                            if relay.state == "connected" {
                                Image(systemName:"checkmark.circle.fill").foregroundStyle(.green).help("Connected")
                            }
                            if let ms = relay.duration {
                                Text("\(ms) ms").font(.caption.monospacedDigit())
                            } else if relay.silent == true { Text("Timed out").font(.caption) }
                            if relay.title == "" {
                                Button("Remove",systemImage:"minus.circle",role:.destructive) {
                                    edit("remove",relay.id)
                                }.labelStyle(.iconOnly)
                            }
                        }
                    }
                    HStack {
                        TextField("Relay address",text:$address).textFieldStyle(.roundedBorder)
                        Button("Add") { edit("add",address); address = "" }.disabled(address.trimmingCharacters(in:.whitespaces).isEmpty)
                    }
                    if let error = client.relayError { Text(error).foregroundStyle(.red) }
                    HStack {
                        Button("Test Servers") {
                            client.checkingRelays = true
                            client.send("probeRelays")
                        }
                        if client.checkingRelays { ProgressView().controlSize(.small) }
                    }
                }.disabled(client.checkingRelays)
                .onChange(of:expanded) { if expanded { client.send("relays") } }
            }
        }
    }
    private func edit(_ operation: String,_ url: String) {
        client.send("editRelay",["key":operation,"text":url])
    }
}
