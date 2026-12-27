import SwiftUI
import UserNotifications
import CoreImage.CIFilterBuiltins

@MainActor final class Delegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        CallHub.shared.install()
        Client.shared.start()
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        CallHub.shared.shutdown()
        if let peer = Client.shared.cameraPeer { Client.shared.send("webcamStop",["peer":peer]) }
        guard Client.shared.ready else { return .terminateNow }
        Client.shared.send("shutdown")
        Task {
            try? await Task.sleep(for:.seconds(4))
            sender.reply(toApplicationShouldTerminate:true)
        }
        return .terminateLater
    }
}

@main struct GokturkConnect: App {
    @NSApplicationDelegateAdaptor(Delegate.self) private var delegate
    var body: some Scene {
        Window("GokturkConnect", id:"main") { MainWindow(client:.shared) }
            .defaultSize(width:960,height:660)
        Settings { Preferences(client:.shared) }
        WindowGroup("Screen Mirroring",for:StreamID.self) { $id in
            if let id { MirrorWindow(id:id) }
        }.defaultSize(width:440,height:740)
        MenuBarExtra("GokturkConnect",systemImage:Client.shared.activity.values.contains(where:{ $0.call != nil }) ? "phone.fill":"iphone.and.arrow.forward.inward") {
            QuickMenu(client:.shared)
        }.menuBarExtraStyle(.window)
    }
}

enum Page: String, CaseIterable, Identifiable {
    case home = "Home", notifications = "Notifications", messages = "Chats & Calls"
    case deviceChat = "Device Chat"
    case webcam = "Webcam"
    case photos = "Photos", files = "Files", apps = "Apps", mirror = "Screen Mirroring"
    case clipboard = "Clipboard", media = "Media", timeline = "Timeline"
    var id: Self { self }
    var title: LocalizedStringKey { LocalizedStringKey(rawValue) }
    var symbol: String {
        switch self {
        case .home: "house"
        case .notifications: "bell"
        case .messages: "bubble.left.and.bubble.right"
        case .deviceChat: "iphone.and.arrow.forward.inward"
        case .webcam: "web.camera"
        case .photos: "photo.on.rectangle"
        case .files: "folder"
        case .apps: "square.grid.2x2"
        case .mirror: "rectangle.on.rectangle"
        case .clipboard: "clipboard"
        case .media: "play.circle"
        case .timeline: "clock"
        }
    }
    func available(for device: Device) -> Bool {
        switch self {
        case .home: true
        case .notifications: device.can("notifications.mirror")
        case .deviceChat: device.can("chat.messages")
        case .webcam: device.online
        case .messages: ["messages.sms","notifications.mirror","calls.log","contacts.read","calls.dial","calls.alerts"].contains(where:device.can)
        case .photos: device.can("files.recent_photos")
        case .files: device.can("files.send") || device.can("files.browse_phone")
        case .apps: device.online
        case .mirror: device.can("mirroring.view")
        case .clipboard: device.can("clipboard.pc_to_phone") || device.can("clipboard.auto_phone_to_pc")
        case .media: device.can("media.phone_control") || device.can("media.phone_mic")
        case .timeline: true
        }
    }
}

struct MainWindow: View {
    @Bindable var client: Client
    @Environment(\.openWindow) private var open
    @State private var page: Page? = .home
    private func navigate(_ target: Page) {
        if target == .mirror {
            guard let device = client.device,device.can("mirroring.view") else { return }
            open(value:StreamID(peer:device.id,session:0,package:"",title:device.name))
        } else {
            page = target
        }
    }
    var body: some View {
        Group {
            if let device = client.device {
                connectedWindow(device)
            } else if client.ready {
                Pairing(client:client,initial:true)
                    .onAppear { if !client.pairing { client.beginPairing() } }
                    .onDisappear { if client.devices.isEmpty { client.endPairing() } }
            } else if let message = client.startupError {
                ContentUnavailableView {
                    Label("Couldn’t start GokturkConnect",systemImage:"exclamationmark.triangle")
                } description: {
                    Text(message).textSelection(.enabled)
                } actions: { Button("Try Again",action:client.connect) }
            } else { ProgressView("Connecting…") }
        }
        .frame(minWidth:750,maxWidth:.infinity,minHeight:530,maxHeight:.infinity)
        .onChange(of:client.destination,initial:true) {
            if let destination = client.destination,let target = Page(rawValue:destination) {
                navigate(target)
                client.destination = nil
            }
        }
        .overlay(alignment:.bottom) {
            if let message = client.feedback {
                Text(message).padding(.horizontal,18).padding(.vertical,9)
                    .background(.regularMaterial,in:Capsule()).shadow(radius:3,y:1)
                    .padding(.bottom,18).allowsHitTesting(false)
            }
        }
        .sheet(isPresented:$client.addingDevice,onDismiss:client.endPairing) { Pairing(client:client,initial:false) }
        .alert("GokturkConnect",isPresented:Binding(get:{client.error != nil},set:{_ in client.error = nil})) {
            Button("OK") {}
        } message: { Text(client.error ?? "") }
        .alert("Open link from paired device?",isPresented:Binding(get:{client.incomingURL != nil},set:{_ in client.incomingURL = nil})) {
            Button("Open") { if let url = client.incomingURL { NSWorkspace.shared.open(url) } }
            Button("Cancel",role:.cancel) {}
        } message: { Text(client.incomingURL?.absoluteString ?? "") }
    }
    private func connectedWindow(_ device: Device) -> some View {
        let pages = Page.allCases.filter { $0.available(for:device) }
        let active = pages.first { $0 == page } ?? .home
        return NavigationSplitView {
            List(selection:$page) {
                ForEach(pages) { p in
                    if p == .mirror {
                        Button { navigate(p) } label: {
                            Label(p.title,systemImage:p.symbol)
                                .frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
                        }.buttonStyle(.plain).selectionDisabled()
                    } else {
                        Label(p.title,systemImage:p.symbol)
                            .badge(p == .notifications ? client.current.notices.count : p == .deviceChat ? client.current.unreadNotes : 0)
                            .tag(p)
                    }
                }
            }
            .listStyle(.sidebar)
            .onChange(of:pages,initial:true) {
                if let page, !pages.contains(page) { self.page = .home }
            }
            .safeAreaInset(edge:.top) {
                if client.devices.count > 1 { DevicePicker(client:client).padding(.horizontal,12) }
            }
            .navigationSplitViewColumnWidth(min:185,ideal:212,max:280)
            .safeAreaInset(edge:.bottom) {
                VStack(alignment:.leading,spacing:12) {
                    Divider()
                    HStack {
                        Circle().fill(device.online ? Color.green : Color.secondary).frame(width:8,height:8)
                        Text(device.name).font(.callout.weight(.medium)).lineLimit(1)
                        Spacer()
                        if let b = client.current.battery,device.online { Text("\(b.level)%").font(.caption) }
                    }
                    SettingsLink { Label("Settings",systemImage:"gearshape") }.buttonStyle(.plain)
                }.padding(.horizontal,16).padding(.bottom,14)
            }
        } detail: {
            Detail(client:client,device:device,page:active,show:navigate)
                .id(device.id + active.rawValue)
                .navigationTitle(active.title)
                .toolbar {
                    if client.ringing { Button("Stop Ringing") { client.send("silence") } }
                    if active != .messages && active != .home && device.can("files.send") {
                        Button("Send Files",systemImage:"square.and.arrow.up",action:client.pickFiles)
                    }
                    Button("Add Device",systemImage:"plus",action:client.beginPairing)
                }
        }
    }
}

struct DevicePicker: View {
    @Bindable var client: Client
    var body: some View {
        Picker("Device",selection:$client.selected) {
            ForEach(client.devices) { device in
                Label(device.name,systemImage:device.online ? "iphone" : "iphone.slash").tag(device.id)
            }
        }.labelsHidden()
    }
}

struct Pairing: View {
    let client: Client
    let initial: Bool
    @State private var image: NSImage?
    @State private var showNearby = false
    var body: some View {
        VStack(spacing:24) {
            if let code = client.code {
                Image(systemName:"checkmark.shield").font(.system(size:44)).foregroundStyle(.tint)
                Text(code.title ?? "").font(.title2.bold())
                Text("Check that both devices show this code.")
                Text(code.text ?? "").font(.largeTitle.monospacedDigit()).textSelection(.disabled)
                HStack {
                    Button("Reject",role:.destructive) { answer(code,false) }
                    Button("Codes Match") { answer(code,true) }.buttonStyle(.borderedProminent)
                }
            } else {
                HStack(spacing:42) {
                    VStack(alignment:.leading,spacing:18) {
                        Image(nsImage:NSApp.applicationIconImage).resizable().frame(width:76,height:76).padding(.leading,-7)
                        Text("Pair your phone").font(.title.bold())
                        Instruction(number:1,title:"Connect your Mac and Android phone to the same Wi-Fi network.")
                        Instruction(number:2,title:"Open NectarLink on your phone and tap Add device.")
                        Instruction(number:3,title:"Scan the code with NectarLink to connect.")
                        Button(showNearby ? "Use QR code" : "Pair without a camera") { showNearby.toggle() }
                            .buttonStyle(.link)
                    }.frame(width:292,alignment:.leading)
                    VStack(spacing:12) {
                        if let message = client.pairingMessage {
                            Text(message).multilineTextAlignment(.center)
                            Button("Try Again",action:client.beginPairing).buttonStyle(.borderedProminent)
                        } else if showNearby {
                            Text("Nearby devices").font(.headline)
                            if client.nearby.isEmpty {
                                ProgressView().controlSize(.small)
                                Text("Keep the pairing screen open on your phone.").multilineTextAlignment(.center)
                                    .foregroundStyle(.secondary)
                            } else {
                                List(client.nearby) { d in
                                    Button {
                                        client.send("nearby",["peer":d.id])
                                    } label: {
                                        Label(d.name ?? String(localized:"Nearby phone"),systemImage:"iphone")
                                    }.buttonStyle(.link)
                                }.frame(maxHeight:215)
                            }
                        } else if let image {
                            Image(nsImage:image).interpolation(.none).resizable().frame(width:246,height:246)
                                .padding(20).background(.white,in:.rect(cornerRadius:18))
                                .shadow(color:.black.opacity(0.09),radius:12,y:3)
                                .accessibilityLabel("Pairing QR code")
                            Text("Keep this code private. It expires in 5 minutes.")
                                .font(.caption).foregroundStyle(.secondary)
                        } else {
                            ProgressView().controlSize(.small)
                        }
                    }.frame(width:296,height:326)
                }
            }
            if !initial { Button("Cancel",role:.cancel,action:client.endPairing).keyboardShortcut(.cancelAction) }
            else if client.code == nil {
                HStack {
                    Link("Get NectarLink for Android",destination:URL(string:"https://github.com/thtbee/nectarlink/releases/latest")!)
                    Spacer()
                    SettingsLink { Label("Settings",systemImage:"gearshape") }
                }.frame(width:630)
            }
        }
        .padding(34).frame(width:720)
        .task(id:client.qr) {
            image = nil
            let value = client.qr
            guard !value.isEmpty else { return }
            let cg = await Task.detached {
                let filter = CIFilter.qrCodeGenerator()
                filter.message = Data(value.utf8)
                guard let output = filter.outputImage else { return nil as CGImage? }
                return CIContext().createCGImage(output,from:output.extent)
            }.value
            guard !Task.isCancelled else { return }
            if let cg { image = NSImage(cgImage:cg,size:.zero) }
            else { client.pairingMessage = String(localized:"Couldn’t create the pairing code.") }
        }
    }
    private func answer(_ code: Event,_ match: Bool) {
        client.send("answer",["peer":code.peer ?? "","text":code.text ?? "","on":match])
        client.code = nil
    }
}

private struct Instruction: View {
    let number: Int
    let title: LocalizedStringKey
    var body: some View {
        HStack(alignment:.top,spacing:10) {
            Text(number,format:.number).font(.callout.bold()).foregroundStyle(.tint)
                .frame(width:23,height:23).background(Color.accentColor.opacity(0.12),in:Circle())
            Text(title).fixedSize(horizontal:false,vertical:true).padding(.top,2)
        }
    }
}

struct Preferences: View {
    let client: Client
    @AppStorage("usb") private var usb = false
    @AppStorage("alerts") private var alerts = false
    @AppStorage("callAlerts") private var callAlerts = false
    @AppStorage("callNames") private var callNames = false
    @State private var remove = false
    var body: some View {
        Form {
            RemoteConnection(client:client)
            Section("General") {
                Toggle("USB via ADB (restart required)",isOn:$usb)
                Toggle("Incoming call notifications",isOn:$callAlerts)
                    .onChange(of:callAlerts) { _,enabled in
                        guard enabled else { CallHub.shared.removeAlerts(); return }
                        Task {
                            callAlerts = (try? await UNUserNotificationCenter.current().requestAuthorization(options:[.alert,.sound])) == true
                            if !callAlerts { client.error = String(localized:"Allow notifications for GokturkConnect in System Settings.") }
                        }
                    }
                if callAlerts { Toggle("Show caller names in notifications",isOn:$callNames) }
                Toggle("Show phone alerts on Mac",isOn:$alerts)
                    .onChange(of:alerts) { _, enabled in
                        if enabled {
                            Task {
                                alerts = (try? await UNUserNotificationCenter.current().requestAuthorization(options:[.alert])) == true
                            }
                        }
                    }
                Button("Open Downloads") { NSWorkspace.shared.open(client.downloads) }
            }
            MirrorSettings(device:client.device)
            if let device = client.device {
                Section("Device") {
                    DevicePicker(client:client)
                    Toggle("Reconnect automatically",isOn:Binding(get:{device.reconnect},set:{client.send("reconnect",["on":$0])}))
                    Button("Unpair",role:.destructive) { remove = true }
                        .confirmationDialog("Unpair this device?",isPresented:$remove) {
                            Button("Unpair",role:.destructive) { client.send("unpair",["peer":device.id]) }
                        }
                }
                if device.online {
                    DisclosureGroup("Connection Details") {
                        Text(device.status)
                        if device.can("diag.link") {
                            Button("Test Connection") { client.send("diagnose") }
                            if let metrics = client.current.diagnostics { Text(metrics).monospacedDigit() }
                        }
                    }
                }
                Section("Permissions") {
                    if device.can("input.remote") && AXIsProcessTrusted() {
                        Toggle("Allow this phone to control the Mac",isOn:Binding(
                            get:{device.toggles["remote_input"] == true},
                            set:{client.send("permission",["key":"remote_input","on":$0])}))
                    } else {
                        Text("For remote control, grant Accessibility access in System Settings and restart the app.")
                    }
                    ForEach(Self.permissions,id:\.self) { key in
                        if let enabled = device.toggles[key] {
                            Toggle(LocalizedStringKey(key),isOn:Binding(get:{enabled},set:{client.send("permission",["key":key,"on":$0])}))
                        }
                    }
                }
            }
        }.formStyle(.grouped).frame(width:490,height:520)
    }
    static let permissions = ["notifications","clipboard","clipboard_receive","files","photos","storage","messages","calls","contacts","media","toggles","links","mirroring","webcam","mic"]
}

struct QuickMenu: View {
    let client: Client
    @Environment(\.openWindow) private var open
    private func navigate(_ target:Page) {
        client.destination = target.rawValue
        open(id:"main")
        NSApp.activate()
    }
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            if client.ringing { Button("Stop Ringing") { client.send("silence") } }
            ForEach(client.devices) { d in
                HStack {
                    Text(d.name).bold()
                    Spacer()
                    if let battery = client.activity[d.id]?.battery, d.online { Text("\(battery.level)%") }
                    Text(d.online ? "Connected" : "Offline").foregroundStyle(.secondary)
                }
                if let call = client.activity[d.id]?.call {
                    LiveCall(client:client,device:d,call:call)
                }
            }
            if client.devices.count > 1 { DevicePicker(client:client) }
            if let phone = client.device,phone.can("files.storage") {
                Button("Open in Finder",systemImage:"folder") {
                    client.openFinder(phone)
                }.disabled(client.current.mounting)
            }
            if client.device?.can("notifications.mirror") == true {
                ForEach(client.current.notices.prefix(3)) { x in
                    Button {
                        if x.lines != nil {
                            client.inbox.openNotice(x)
                            navigate(.messages)
                        } else { navigate(.notifications) }
                    } label: {
                        HStack {
                            PhoneIcon(data:x.icon,size:22,fallback:x.lines == nil ? "bell":"message")
                            Text(x.title ?? x.subtitle ?? "").lineLimit(1)
                        }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
            HStack {
                if client.device?.can("clipboard.pc_to_phone") == true { Button("Send Clipboard",action:client.shareClipboard) }
                if client.device?.can("files.send") == true { Button("Send Files",action:client.pickFiles) }
            }
            Divider()
            HStack {
                Button(client.devices.isEmpty ? "Pair your phone" : "Open GokturkConnect") { open(id:"main"); NSApp.activate() }
                Spacer()
                SettingsLink()
                Button("Quit") { NSApp.terminate(nil) }
            }
        }.padding().frame(width:330)
    }
}
