import SwiftUI
import UniformTypeIdentifiers

struct Detail: View {
    let client: Client
    let device: Device
    let page: Page
    let show: (Page) -> Void
    var body: some View {
        if page == .timeline || page == .deviceChat {
            DeviceJournal(client:client,device:device,state:client.current,chat:page == .deviceChat)
        } else if !device.online {
            ReconnectView(client:client,device:device)
        } else if page == .webcam {
            WebcamView(client:client,device:device,state:client.current)
        } else if page == .home {
            PhoneHome(client:client,device:device,show:show)
        } else if page == .photos {
            PhonePhotos(client:client,device:device)
        } else if page == .apps {
            if device.can("mirroring.app_windows") {
                PhoneApps(client:client,device:device)
            } else {
                ContentUnavailableView {
                    Label("Apps",systemImage:"square.grid.2x2")
                } description: {
                    if device.reasons["mirroring.app_windows"] == "raisePower elevated" {
                        Text("To open apps in separate windows, enable elevated access in NectarLink on your phone.")
                    } else {
                        Reason(device:device,key:"mirroring.app_windows")
                    }
                } actions: {
                    AccessAction(client:client,device:device,key:"mirroring.app_windows",showReason:false)
                    if device.can("mirroring.view") {
                        Button("Screen Mirroring") { show(.mirror) }
                    }
                }
            }
        } else if page == .messages {
            Communications(client:client,device:device,inbox:client.inbox)
                .id(ObjectIdentifier(client.inbox))
        } else {
            standardDetail
        }
    }
    private var standardDetail: some View {
        Form {
                switch page {
                case .home: EmptyView()
                case .notifications:
                    if device.can("notifications.mirror") { Notices(client:client,device:device,limit:200) }
                    else { Reason(device:device,key:"notifications.mirror") }
                case .media:
                    if device.can("media.phone_mic") {
                        Button(client.current.microphone ? "Stop Recording" : "Record Phone Microphone to Downloads") {
                            client.send("mic",["on":!client.current.microphone])
                        }
                    }
                    if device.can("media.phone_control") { Players(client:client) }
                case .clipboard:
                    if device.can("clipboard.pc_to_phone") {
                        Toggle("Automatically sync from Mac",isOn:Binding(
                            get:{client.syncPhones.contains(device.id)},
                            set:{client.setClipboardSync($0,peer:device.id)}))
                        Text("New text and supported PNG images go to the selected phone while connected. Items marked private are skipped.")
                            .font(.callout).foregroundStyle(.secondary)
                        Button("Send Clipboard",action:client.shareClipboard)
                        Text("Text is sent privately. Concealed pasteboard items are excluded.")
                    } else { Reason(device:device,key:"clipboard.pc_to_phone") }
                    if device.can("clipboard.auto_phone_to_pc") {
                        if device.toggles["clipboard_receive"] != nil {
                            Toggle("Receive clipboard from phone",isOn:Binding(
                                get:{device.toggles["clipboard_receive"] == true},
                                set:{client.send("permission",["peer":device.id,"key":"clipboard_receive","on":$0])}))
                        }
                        if device.can("clip.read.auto") {
                            Text("Automatic copying from Android is supported. Enable it in NectarLink on your phone.")
                        } else {
                            Text("Use Share in NectarLink to send text to this Mac.")
                        }
                    } else { Reason(device:device,key:"clipboard.auto_phone_to_pc") }
                    History(client:client)
                case .messages: EmptyView()
                case .photos: EmptyView()
                case .files:
                    if device.can("files.storage") {
                        Section("Finder") {
                            HStack {
                                Button("Open in Finder",systemImage:"folder") { client.openFinder(device) }
                                    .buttonStyle(.borderedProminent).disabled(client.current.mounting)
                                if client.current.mounting { ProgressView().controlSize(.small) }
                                Spacer()
                                if client.current.finderURL != nil {
                                    Button("Eject",systemImage:"eject") { client.send("finderEject",["peer":device.id]) }
                                }
                            }
                            Toggle("Mount as a network drive when connected",isOn:Binding(
                                get:{ client.autoMountPhones.contains(device.id) },
                                set:{ client.setAutoMount($0,device:device) }))
                            Text("Changes in Finder also change files on your phone.").foregroundStyle(.secondary)
                        }
                    } else {
                        Section("Finder") {
                            HStack {
                                Reason(device:device,key:"files.storage")
                                Spacer()
                                AccessAction(client:client,device:device,key:"files.storage",showReason:false)
                            }
                        }
                    }
                    if device.can("files.send") { Transfers(client:client,device:device) }
                    if device.can("files.browse_phone") { PhoneFiles(client:client) }
                    else { Reason(device:device,key:"files.browse_phone") }
                case .timeline,.deviceChat,.webcam: EmptyView()
                case .apps: EmptyView()
                case .mirror: EmptyView()
                }
        }.formStyle(.grouped)
    }
}
private struct ReconnectView: View {
    let client: Client
    let device: Device
    @State private var trying = false
    var body: some View {
        ContentUnavailableView {
            Label(device.name,systemImage:"iphone.slash")
        } description: {
            if client.away {
                Text("Open NectarLink and enable Connect over mobile data in Settings → Connection on your phone.")
            } else {
                Text("Open NectarLink on your phone and connect both devices to the same Wi-Fi network.")
            }
        } actions: {
            if trying || device.status == "Connecting" {
                ProgressView("Connecting…").controlSize(.small)
            } else {
                Button(device.reconnect ? "Reconnect" : "Turn On Reconnection") {
                    trying = true
                    if !device.reconnect { client.send("reconnect",["on":true]) }
                    client.send("reconnectNow")
                }.buttonStyle(.borderedProminent)
            }
            Button("Open Downloads") { NSWorkspace.shared.open(client.downloads) }
        }.task(id:trying) {
            guard trying else { return }
            do { try await Task.sleep(for:.seconds(5)) } catch { return }
            trying = false
        }
    }
}

private struct PhoneHome: View {
    let client: Client
    let device: Device
    let show: (Page) -> Void
    @State private var targeted = false
    @State private var permissions = false
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:24) {
                HStack(spacing:15) {
                    Image(systemName:"iphone.gen3").font(.system(size:48,weight:.light)).foregroundStyle(.tint)
                        .accessibilityHidden(true)
                    VStack(alignment:.leading,spacing:4) {
                        Text(device.name).font(.title2.bold()).lineLimit(1)
                        if let model = device.model,model != device.name { Text(model).foregroundStyle(.secondary) }
                        HStack(spacing:6) {
                            Circle().fill(.green).frame(width:7,height:7)
                            Text(device.status.hasPrefix("Relay") ? "Connected via relay":"Connected")
                            if let battery = client.current.battery {
                                Label("\(battery.level)%",systemImage:battery.charging ? "battery.100percent.bolt" : "battery.\(min(100,((battery.level+12)/25)*25))percent")
                                if let network = battery.cell_type { Text(network) }
                                if battery.wifi_bars != nil { Image(systemName:"wifi").accessibilityLabel("Wi-Fi") }
                            }
                        }.foregroundStyle(.secondary).font(.callout)
                    }
                    Spacer()
                    Button("Manage Access",systemImage:"slider.horizontal.3") { permissions = true }
                }
                LazyVGrid(columns:[GridItem(.adaptive(minimum:95,maximum:158),spacing:10)],spacing:14) {
                    if device.can("files.send") {
                        Shortcut("Send Files","arrow.up.doc",action:client.pickFiles)
                    }
                    if Page.messages.available(for:device) {
                        Shortcut("Chats & Calls",Page.messages.symbol) { show(.messages) }
                    }
                    if device.can("clipboard.pc_to_phone") {
                        Shortcut("Send Clipboard","clipboard",action:client.shareClipboard)
                    }
                    if device.can("mirroring.view") {
                        Shortcut("Screen Mirroring",Page.mirror.symbol) { show(.mirror) }
                    }
                    if device.can("device.find_phone") {
                        Shortcut(client.current.ringing ? "Stop Ringing" : "Ring Phone",
                                 client.current.ringing ? "bell.slash.fill" : "bell.and.waves.left.and.right") {
                            client.send("ring",["on":!client.current.ringing])
                        }
                    }
                }
                if device.can("files.send") {
                    HStack {
                        Image(systemName:"folder.badge.plus").foregroundStyle(.tint)
                        Text("Drop files or folders here").foregroundStyle(.secondary)
                        Spacer()
                        Button("Open Downloads") { NSWorkspace.shared.open(client.downloads) }
                    }.padding(14).background(.quaternary.opacity(0.35),in:.rect(cornerRadius:12))
                    .overlay(RoundedRectangle(cornerRadius:12).strokeBorder(targeted ? Color.accentColor : .secondary.opacity(0.35),style:StrokeStyle(lineWidth:1.5,dash:[5,4])))
                    .dropDestination(for:URL.self) { urls,_ in
                        guard !urls.isEmpty,urls.allSatisfy(\.isFileURL) else { return false }
                        client.sendFiles(urls,to:device.id)
                        show(.files)
                        return true
                    } isTargeted: { targeted = $0 }
                    if let transfer = client.current.transfers.first {
                        Button { show(.files) } label: {
                            HStack {
                                Image(systemName:"arrow.left.arrow.right")
                                Text(transfer.title ?? "").lineLimit(1)
                                Spacer()
                                Text(LocalizedStringKey(transfer.subtitle ?? ""))
                                Image(systemName:"chevron.right")
                            }
                        }.buttonStyle(.plain)
                    }
                }
                if let call = client.current.call {
                    LiveCall(client:client,device:device,call:call)
                }
                if client.current.controls != nil || device.can("device.links_to_phone") {
                    HomeControls(client:client,device:device)
                }
                if device.can("media.phone_control"), !client.current.players.isEmpty {
                    Players(client:client)
                }
                if device.can("notifications.mirror") {
                    HStack {
                        Text("Notifications").font(.headline)
                        Spacer()
                        if !client.current.notices.isEmpty { Button("See All") { show(.notifications) }.buttonStyle(.link) }
                    }
                    if client.current.notices.isEmpty { Text("No notifications.").foregroundStyle(.secondary) }
                    ForEach(client.current.notices.prefix(4)) { item in
                        Button {
                            if item.lines != nil {
                                client.inbox.openNotice(item)
                                show(.messages)
                            } else { show(.notifications) }
                        } label: {
                            HStack {
                                PhoneIcon(data:item.icon,size:34,fallback:"bell.fill")
                                VStack(alignment:.leading,spacing:4) {
                                    Text(item.subtitle ?? "").font(.caption).foregroundStyle(.secondary)
                                    Text(item.title ?? item.text ?? "").lineLimit(1).fontWeight(.medium)
                                    if let text = item.text,item.title != nil { Text(text).foregroundStyle(.secondary).lineLimit(2) }
                                }
                                Spacer()
                                Image(systemName:"chevron.right").foregroundStyle(.tertiary)
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }.frame(maxWidth:740).padding(28).frame(maxWidth:.infinity)
        }
        .sheet(isPresented:$permissions) { AccessView(client:client,device:device) }
    }
}
private struct Shortcut: View {
    let title: LocalizedStringKey
    let symbol: String
    let action: () -> Void
    init(_ title: LocalizedStringKey,_ symbol: String,action: @escaping () -> Void) {
        self.title = title; self.symbol = symbol; self.action = action
    }
    var body: some View {
        Button(action:action) {
            VStack(spacing:7) {
                Image(systemName:symbol).font(.title2).foregroundStyle(.tint)
                    .frame(width:46,height:46).background(Color.accentColor.opacity(0.11),in:Circle())
                Text(title).font(.callout).lineLimit(2,reservesSpace:true).multilineTextAlignment(.center)
            }.frame(maxWidth:.infinity).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}
struct AutoPhoto: View {
    @AppStorage private var enabled: Bool
    init(device: Device) {
        _enabled = AppStorage(wrappedValue:false,"autoPhoto." + device.id)
    }
    var body: some View {
        Toggle("Download new photos while connected",isOn:$enabled)
    }
}
struct History: View {
    let client: Client
    @AppStorage("history") private var enabled = false
    var body: some View {
        Section {
            Toggle("Encrypted clipboard history on this Mac",isOn:$enabled)
                .onChange(of:enabled) { _,on in
                    client.send("historySetting",["on":on])
                    client.result = nil
                    if on { client.load("history") }
                }
            Button("Clear History",role:.destructive) { client.send("clearHistory") }
            if enabled,client.result?.title == "history" {
                ForEach(client.result?.items ?? []) { item in
                    HStack {
                        Text(item.title ?? "").foregroundStyle(.secondary)
                        Text(item.text ?? "").lineLimit(1)
                        Spacer()
                        Button("Copy") { client.send("restore",["key":item.id]) }
                    }
                }
            }
        }.onAppear { if enabled { client.load("history") } }
        .onChange(of:client.historyRevision) { if enabled { client.load("history") } }
    }
}
struct Reason: View {
    let device: Device
    let key: String
    private var reason: LocalizedStringKey {
        switch device.reasons[key]?.split(separator:" ").first {
        case "grantPermission": "Grant permission in Android Settings"
        case "allowOnPhone": "Allow this Mac in NectarLink on Android"
        case "enableToggle": "Enable this feature in Mac app Settings"
        case "raisePower": "A higher NectarLink access level is required"
        case "updateApp": "A newer client is required"
        case "android:11": "App windows require Android 11 or later."
        default: "Unavailable on this device"
        }
    }
    var body: some View {
        Label {
            Text(reason)
        } icon: { Image(systemName:"lock") }
    }
}
private struct AccessView: View {
    let client: Client
    let device: Device
    @Environment(\.dismiss) private var dismiss
    private struct Feature: Identifiable {
        let id: String
        let name: LocalizedStringKey
        init(_ id: String,_ name: LocalizedStringKey) { self.id = id; self.name = name }
    }
    private static let features = [
        Feature("notifications.mirror","Notifications"),Feature("messages.sms","Messages"),
        Feature("calls.alerts","Incoming call"),Feature("calls.control","Call Controls"),
        Feature("calls.log","Calls"),Feature("contacts.read","Contacts"),Feature("files.recent_photos","Photos"),
        Feature("files.send","Send Files"),Feature("files.browse_phone","Phone Storage"),
        Feature("files.storage","Finder"),
        Feature("mirroring.view","Screen Mirroring"),Feature("mirroring.app_windows","Apps"),
        Feature("camera.webcam","Webcam"),
        Feature("clipboard.pc_to_phone","Clipboard"),Feature("media.phone_control","Media"),
        Feature("media.phone_mic","Microphone"),Feature("toggles.flashlight","Flashlight"),
        Feature("toggles.dnd","Do Not Disturb"),Feature("toggles.ringer","Ringer"),
        Feature("toggles.wifi","Wi-Fi"),Feature("toggles.bluetooth","Bluetooth"),Feature("toggles.location","Location"),
        Feature("toggles.brightness","brightness"),Feature("toggles.volume","volume")
    ]
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            Text("Manage Access").font(.title2.bold())
            Text("Choose what to use on this Mac. Your phone may ask for permission.").foregroundStyle(.secondary)
            List(Self.features) { feature in
                HStack {
                    Text(feature.name)
                    Spacer()
                    if device.can(feature.id) {
                        Image(systemName:"checkmark.circle.fill").foregroundStyle(.green).accessibilityLabel("Allowed")
                    } else {
                        AccessAction(client:client,device:device,key:feature.id)
                    }
                }.padding(.vertical,3)
            }.listStyle(.inset)
            HStack {
                if let feedback = client.feedback { Text(feedback).font(.callout) }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(22).frame(width:500,height:485)
    }
}
struct AccessAction: View {
    let client: Client
    let device: Device
    let key: String
    var showReason = true
    var body: some View {
        let parts = device.reasons[key]?.split(separator:" ").map(String.init) ?? []
        let value = parts.dropFirst().first ?? ""
        if parts.first == "enableToggle",device.toggles[value] == false {
            Button("Enable") { client.send("permission",["peer":device.id,"key":value,"on":true]) }
        } else if device.can("perm.ask"),let request = request(parts.first,value) {
            Button("Ask on Phone") { client.send("ask",["peer":device.id,"text":request]) }
        } else if showReason {
            Reason(device:device,key:key).foregroundStyle(.secondary).font(.caption)
        }
    }
    private func request(_ kind: String?,_ detail: String) -> String? {
        switch kind {
        case "grantPermission": "permission:" + detail
        case "allowOnPhone": "allow:" + detail
        case "raisePower": "power"
        default: nil
        }
    }
}
struct HomeControls: View {
    let client: Client
    let device: Device
    @State private var url = ""
    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            Text("Quick Controls").font(.headline)
            if let controls = client.current.controls {
                if let mode = controls.ringer,device.can("toggles.ringer") {
                    Picker("Ringer",selection:Binding(get:{mode},set:{client.send("toggle",["key":"ringer","text":$0])})) {
                        Text("Ring").tag("ring")
                        Text("Vibrate").tag("vibrate")
                        Text("Silent").tag("silent")
                    }.pickerStyle(.segmented)
                }
                LazyVGrid(columns:[GridItem(.adaptive(minimum:145),alignment:.leading)],alignment:.leading,spacing:12) {
                    switchControl("Do Not Disturb","dnd",controls.dnd)
                    switchControl("Wi-Fi","wifi",controls.wifi)
                    switchControl("Bluetooth","bluetooth",controls.bluetooth)
                    switchControl("Location","location",controls.location)
                }
                if let on = controls.flashlight, device.can("toggles.flashlight") {
                    Toggle("Flashlight",isOn:Binding(get:{on},set:{client.send("toggle",["key":"flashlight","on":$0])}))
                }
                if device.can("toggles.volume") { Level(client:client,key:"volume",value:controls.volume) }
                if device.can("toggles.brightness") { Level(client:client,key:"brightness",value:controls.brightness) }
            }
            if device.can("device.links_to_phone") {
                HStack {
                    TextField("Web address",text:$url).textFieldStyle(.roundedBorder)
                    Button("Open on Phone") { client.send("link",["text":url]) }
                        .disabled(!["http","https"].contains(URL(string:url)?.scheme ?? ""))
                }
            }
        }
    }
    @ViewBuilder private func switchControl(_ label: LocalizedStringKey,_ key: String,_ value: Bool?) -> some View {
        if let value,device.can("toggles." + key) {
            Toggle(label,isOn:Binding(get:{value},set:{client.send("toggle",["key":key,"on":$0])}))
                .toggleStyle(.switch)
        }
    }
}
struct Level: View {
    let client: Client
    let key: String
    let value: Int
    @State private var edit: Double?
    var body: some View {
        Slider(value:Binding(get:{edit ?? Double(value)},set:{edit = $0}),in:0...100,step:1) {
            Text(LocalizedStringKey(key))
        } onEditingChanged: { editing in
            if !editing, let edit {
                client.send("toggle",["key":key,"level":Int(edit)])
                self.edit = nil
            }
        }
    }
}
struct Players: View {
    let client: Client
    var body: some View {
        Section("Media") {
            if client.current.players.isEmpty { Text("No active players.") }
            ForEach(client.current.players) { player in
                VStack(alignment:.leading) {
                    HStack {
                        if let data = client.current.icons[player.id] { PhoneIcon(data:data,size:26) }
                        Text(player.title ?? player.text ?? "").font(.headline)
                    }
                    Text(player.subtitle ?? "").foregroundStyle(.secondary)
                    HStack {
                        ForEach(["previous","play","pause","next"],id:\.self) { command in
                            if player.commands?.contains(command) == true {
                                Button(LocalizedStringKey(command)) { client.send("media",["key":player.id,"text":command]) }
                            }
                        }
                    }
                }
            }
        }
    }
}
struct Notices: View {
    let client: Client
    let device: Device
    let limit: Int
    var body: some View {
        Section("Notifications") {
            if client.current.notices.isEmpty { Text("No notifications.") }
            ForEach(client.current.notices.prefix(limit)) { item in
                Notice(client:client,item:item,reply:device.can("notifications.reply"))
            }
        }
    }
}
struct Notice: View {
    let client: Client
    let item: Item
    let reply: Bool
    @State private var draft = ""
    var body: some View {
        VStack(alignment:.leading,spacing:6) {
            HStack {
                PhoneIcon(data:item.icon,size:26,fallback:"bell.fill")
                Text(item.subtitle ?? "").foregroundStyle(.secondary)
                Spacer()
                Button("Dismiss",systemImage:"xmark") { client.send("dismiss",["key":item.id]) }.labelStyle(.iconOnly)
            }
            Text(item.title ?? "").bold()
            Text(item.text ?? item.lines?.last?.text ?? "").textSelection(.enabled)
            if reply {
                ForEach(item.actions ?? []) { action in
                    HStack {
                        if action.reply == true { TextField("Reply",text:$draft) }
                        Button(action.title) {
                            client.send("action",["key":item.id,"action":action.id,"text":action.reply == true ? draft : ""])
                            draft = ""
                        }.disabled(action.reply == true && draft.isEmpty)
                    }
                }
            }
        }
    }
}
struct Transfers: View {
    let client: Client
    let device: Device
    var body: some View {
        Section {
            HStack {
                Button("Send Files",action:client.pickFiles)
                Text("or drop files and folders here").foregroundStyle(.secondary)
                Spacer()
                Button("Open Downloads") { NSWorkspace.shared.open(client.downloads) }
            }
            .padding(.vertical,12).contentShape(Rectangle())
            .dropDestination(for:URL.self) { urls,_ in
                guard !urls.isEmpty,urls.allSatisfy(\.isFileURL) else { return false }
                client.sendFiles(urls,to:device.id)
                return true
            }
            ForEach(client.current.transfers) { x in
                VStack(alignment:.leading) {
                    Text(x.title ?? "").lineLimit(2)
                    HStack {
                        Text(LocalizedStringKey(x.subtitle ?? ""))
                        if ["Running","Waiting","Paused","Requested"].contains(x.subtitle ?? "") {
                            ProgressView(value:Double(x.done ?? 0),total:Double(max(1,x.total ?? 0)))
                            if x.subtitle == "Requested" { Button("Accept") { client.send("accept",["key":x.id]) } }
                            if x.subtitle == "Running" { Button("Pause") { client.send("pause",["key":x.id]) } }
                            if x.subtitle == "Paused" { Button("Resume") { client.send("resume",["key":x.id]) } }
                            Button("Cancel") { client.send("stop",["key":x.id]) }
                        }
                    }
                }
            }
        }
    }
}
private struct PhonePhotos: View {
    let client: Client
    let device: Device
    @State private var album: Item?
    @State private var cursors: [Item] = []
    @State private var preview: Item?
    private var rows: [Item] {
        guard let result = client.result,result.peer == device.id,result.title == (album == nil ? "albums":"photos") else { return [] }
        return result.items ?? []
    }
    private func refresh() {
        if let album {
            if let cursor = cursors.last { client.olderPhotos(album:album.id,after:cursor) }
            else { client.load("photos",album.id) }
        } else { client.load("albums") }
    }
    var body: some View {
        VStack(spacing:0) {
            HStack {
                if let album {
                    Button("Albums",systemImage:"chevron.left") { self.album = nil; cursors = []; refresh() }
                    Text(album.title ?? "").font(.headline).lineLimit(1)
                } else if device.can("files.send") {
                    AutoPhoto(device:device)
                }
                Spacer()
                Button("Refresh",systemImage:"arrow.clockwise",action:refresh).labelStyle(.iconOnly)
            }.padding(14).disabled(client.busy)
            Divider()
            if client.busy { ProgressView().frame(maxWidth:.infinity,maxHeight:.infinity) }
            else {
                ScrollView {
                    LazyVGrid(columns:[GridItem(.adaptive(minimum:album == nil ? 156 : 112),spacing:8)],spacing:10) {
                        ForEach(rows) { row in
                            Button {
                                if album == nil { album = row; refresh() }
                                else { preview = row }
                            } label: {
                                VStack(alignment:.leading,spacing:5) {
                                    PhotoTile(data:client.thumbnails[row.cover ?? row.id])
                                    if album == nil {
                                        Text(row.title ?? "").bold().lineLimit(1)
                                        Text(row.subtitle ?? "").font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }.buttonStyle(.plain).accessibilityLabel(row.title ?? "")
                        }
                    }.padding(14)
                    if !cursors.isEmpty || rows.count == 100 && album != nil {
                        HStack {
                            if !cursors.isEmpty { Button("Newer Photos") { cursors.removeLast(); refresh() } }
                            if rows.count == 100,let last = rows.last { Button("Older Photos") { cursors.append(last); refresh() } }
                        }.padding(.bottom)
                    }
                }.overlay { if rows.isEmpty { Text("No items.").foregroundStyle(.secondary) } }
            }
        }
        .onAppear(perform:refresh)
        .sheet(item:$preview) { row in
            VStack(spacing:16) {
                Text(row.title ?? "").font(.headline).lineLimit(1)
                if let data = client.thumbnails[row.id],let image = NSImage(data:data) {
                    Image(nsImage:image).resizable().scaledToFit().frame(maxWidth:450,maxHeight:330)
                }
                HStack {
                    Button("Done") { preview = nil }.keyboardShortcut(.cancelAction)
                    if device.can("files.send") {
                        Button("Download Original",systemImage:"arrow.down.circle") {
                            client.send("fetch",["peer":device.id,"key":row.id]); preview = nil
                        }.buttonStyle(.borderedProminent)
                    }
                }
            }.frame(width:450).padding(22)
        }
    }
}
private struct PhotoTile: View {
    let data: Data?
    var body: some View {
        Rectangle().fill(.quaternary).aspectRatio(1,contentMode:.fit)
            .overlay {
                if let data,let image = NSImage(data:data) {
                    Image(nsImage:image).resizable().scaledToFill()
                } else { Image(systemName:"photo").foregroundStyle(.secondary) }
            }.clipShape(.rect(cornerRadius:8))
    }
}
struct PhoneFiles: View {
    let client: Client
    @State private var path = [Item]()
    @State private var naming = false
    @State private var previousName = ""
    @State private var newName = ""
    private var canWrite: Bool { client.device?.can("storage.write") == true }
    private var validName: Bool {
        !newName.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty &&
            ![".","..",previousName].contains(newName) &&
            !newName.contains("/") && !newName.contains("\\") &&
            !(client.result?.items?.contains { $0.id == newName } ?? false)
    }
    private func beginNaming(_ name: String = "") {
        previousName = name
        newName = name
        naming = true
    }
    private var directory: String { path.map(\.id).joined(separator:"/") }
    private func refresh() { client.load("storage",directory) }
    var body: some View {
        Section {
            HStack {
                if !path.isEmpty {
                    Button("Back",systemImage:"chevron.left") { path.removeLast(); refresh() }
                    Text(directory).lineLimit(1).truncationMode(.head)
                } else { Label("Phone Storage",systemImage:"internaldrive") }
                Spacer()
                if canWrite {
                    Button("New Folder",systemImage:"folder.badge.plus") { beginNaming() }
                        .labelStyle(.iconOnly).help("New Folder").disabled(client.busy)
                }
                Button("Refresh",systemImage:"arrow.clockwise",action:refresh)
            }
            if client.busy { ProgressView().controlSize(.small) }
            else if client.result?.items?.isEmpty == true { Text("No items.") }
            if !directory.isEmpty {
                Button("Copy missing files to Mac…") {
                    let panel = NSOpenPanel()
                    panel.canChooseFiles = false
                    panel.canChooseDirectories = true
                    let peer = client.selected
                    if panel.runModal() == .OK, let url = panel.url {
                        client.send("sync",["peer":peer,"text":directory,"key":url.path])
                    }
                }
            }
            if client.result?.title == "storage", client.result?.peer == client.selected {
                ForEach(client.result?.items ?? []) { row in
                    Button {
                        if row.folder == true { path.append(row); refresh() } else { save(row) }
                    } label: {
                        HStack {
                            Image(systemName:row.folder == true ? "folder.fill":"doc")
                                .foregroundStyle(.tint).frame(width:22)
                            Text(row.title ?? "").lineLimit(1).truncationMode(.middle)
                            Spacer()
                            if row.folder != true,let size = row.total {
                                Text(size,format:.byteCount(style:.file)).foregroundStyle(.secondary)
                            }
                            Image(systemName:row.folder == true ? "chevron.right":"arrow.down.circle")
                                .foregroundStyle(.secondary)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    .contextMenu {
                        if canWrite { Button("Rename…") { beginNaming(row.id) } }
                        if row.folder != true { Button("Download") { save(row) } }
                    }
                }
            }
        }
        .onAppear(perform:refresh)
        .onChange(of:client.current.storageRevision) { refresh() }
        .sheet(isPresented:$naming) {
            VStack(alignment:.leading,spacing:16) {
                Text(previousName.isEmpty ? "New Folder":"Rename…").font(.headline)
                TextField("Name",text:$newName)
                HStack {
                    Spacer()
                    Button("Cancel") { naming = false }.keyboardShortcut(.cancelAction)
                    Button("Save") {
                        client.send("storageName",["key":previousName,"text":directory,"name":newName])
                        naming = false
                    }.keyboardShortcut(.defaultAction).disabled(!validName || !canWrite)
                }
            }.frame(width:340).padding(22)
        }
    }
    private func save(_ row: Item) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = (row.id as NSString).lastPathComponent
        let peer = client.selected
        let remote = (path.map(\.id) + [row.id]).joined(separator:"/")
        if panel.runModal() == .OK, let url = panel.url {
            client.send("download",["peer":peer,"text":remote,"key":url.path])
        }
    }
}
