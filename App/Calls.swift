import SwiftUI
import UserNotifications

struct PhoneCall: Decodable {
    struct Controls: Decodable {
        let muted, speaker, held, can_hold: Bool
    }
    let id, state: String
    let incoming: Bool
    var name, number: String?
    var photo: Data?
    let app: String?
    let since: Int64?
    let controls: Controls?
    let quiet, silenced: Bool?

    var displayName: String { name ?? number ?? String(localized:"Unknown caller") }
    var answerable: Bool { incoming && state == "ringing" }
    var shouldNotify: Bool { answerable && quiet != true && silenced != true }
    func visible(on device: Device) -> Bool {
        !id.isEmpty && (state == "ringing" || state == "active") &&
            (device.can("calls.alerts") || (app != nil && device.can("notifications.mirror")))
    }
    func controllable(on device: Device) -> Bool {
        visible(on:device) && (app != nil || device.can("calls.control"))
    }
    func merging(_ previous: Self?) -> Self {
        guard let previous, previous.id == id else { return self }
        var value = self
        value.photo = photo ?? previous.photo
        value.name = name ?? previous.name
        value.number = number ?? previous.number
        return value
    }
    func allows(_ action: String, on device: Device) -> Bool {
        guard controllable(on:device) else { return false }
        switch action {
        case "answer","decline": return answerable
        case "end": return true
        case "silence": return answerable && app == nil && silenced != true
        case "mute","speaker","tone","hold":
            return state == "active" && app == nil && controls != nil &&
                (action != "hold" || controls?.can_hold == true)
        default: return false
        }
    }
}

@MainActor final class CallHub: NSObject, UNUserNotificationCenterDelegate {
    static let shared = CallHub()
    private var panels = [String:NSPanel]()
    private var alerts = [String:String]()
    private let center = UNUserNotificationCenter.current()

    func install() {
        center.delegate = self
        let answer = UNNotificationAction(identifier:"answer",title:String(localized:"Answer"),options:[.authenticationRequired,.foreground])
        let decline = UNNotificationAction(identifier:"decline",title:String(localized:"Decline"),options:.destructive)
        center.setNotificationCategories([UNNotificationCategory(identifier:"phoneCall",actions:[answer,decline],intentIdentifiers:[])])
    }

    func update(_ call: PhoneCall,device: Device,previous: PhoneCall?) {
        let peer = device.id
        let newCall = previous?.id != call.id
        if newCall { clear(peer) }
        if !call.shouldNotify { removeAlert(peer) }
        if NSApp.isActive && newCall && (call.shouldNotify || !call.incoming) {
            show(peer)
        } else if call.shouldNotify && UserDefaults.standard.bool(forKey:"callAlerts") &&
                    (newCall || previous?.shouldNotify != true || alerts[peer] != nil) {
            let actionable = call.controllable(on:device)
            let category = actionable ? "phoneCall" : ""
            if let token = alerts[peer], token.hasPrefix(category + ":") { return }
            removeAlert(peer)
            let token = category + ":" + UUID().uuidString
            alerts[peer] = token
            let content = UNMutableNotificationContent()
            content.categoryIdentifier = category
            content.title = String(localized:"Incoming call")
            content.body = UserDefaults.standard.bool(forKey:"callNames") ? call.displayName : device.name
            content.sound = .default
            center.add(UNNotificationRequest(identifier:token,content:content,trigger:nil)) { _ in
                Task { @MainActor in
                    if self.alerts[peer] != token { self.center.removeDeliveredNotifications(withIdentifiers:[token]) }
                }
            }
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse) async {
        let token = response.notification.request.identifier
        let action = response.actionIdentifier
        await MainActor.run {
            guard let peer = alerts.first(where:{$0.value == token})?.key,
                  let call = Client.shared.activity[peer]?.call,call.answerable else { return }
            if action == "answer" || action == "decline" { perform(action,peer:peer,id:call.id) }
            if action == UNNotificationDefaultActionIdentifier || action == "answer" { show(peer) }
        }
    }

    func perform(_ action: String,peer: String,id: String,on: Bool = false,text: String = "") {
        let client = Client.shared
        guard let device = client.devices.first(where:{$0.id == peer}),
              let call = client.activity[peer]?.call,call.id == id,call.allows(action,on:device) else { return }
        client.send("call",["peer":peer,"key":id,"action":action,"on":on,"text":text])
    }

    func show(_ peer: String) {
        guard Client.shared.activity[peer]?.call != nil else { return }
        if panels[peer] == nil {
            let panel = NSPanel(contentRect:.zero,styleMask:[.titled,.closable,.nonactivatingPanel],backing:.buffered,defer:false)
            panel.isReleasedWhenClosed = false
            panel.hidesOnDeactivate = false
            panel.isFloatingPanel = true
            panel.title = String(localized:"Call Controls")
            panel.titlebarAppearsTransparent = true
            panel.isMovableByWindowBackground = true
            panel.contentViewController = NSHostingController(rootView:CallPanel(peer:peer))
            panel.center()
            panels[peer] = panel
        }
        panels[peer]?.orderFrontRegardless()
    }
    private func removeAlert(_ peer: String) {
        guard let token = alerts.removeValue(forKey:peer) else { return }
        center.removePendingNotificationRequests(withIdentifiers:[token])
        center.removeDeliveredNotifications(withIdentifiers:[token])
    }
    func removeAlerts() { for peer in Array(alerts.keys) { removeAlert(peer) } }
    func clear(_ peer: String) {
        removeAlert(peer)
        panels.removeValue(forKey:peer)?.close()
    }
    func shutdown() {
        removeAlerts()
        for peer in Array(panels.keys) { clear(peer) }
    }
}

struct CallStatus: View {
    let call: PhoneCall
    var body: some View {
        if call.state == "ringing" {
            Text(call.incoming ? "Incoming call" : "Calling…")
        } else if call.controls?.held == true {
            Text("On Hold")
        } else if let since = call.since, since > 0 {
            Text(Date(timeIntervalSince1970:Double(since)/1000),style:.timer).monospacedDigit()
        } else { Text("Active call") }
    }
}

private struct CallPanel: View {
    let peer: String
    private let client = Client.shared
    var body: some View {
        VStack(spacing:14) {
            if let device = client.devices.first(where:{$0.id == peer}),let call = client.activity[peer]?.call {
                if let data = call.photo,let photo = NSImage(data:data) {
                    Image(nsImage:photo).resizable().scaledToFill().frame(width:76,height:76).clipShape(Circle())
                } else {
                    Image(systemName:"person.crop.circle.fill").font(.system(size:70)).foregroundStyle(.secondary)
                }
                VStack(spacing:4) {
                    Text(call.displayName).font(.title2.bold()).lineLimit(2)
                    if let app = call.app { Text(app).foregroundStyle(.secondary) }
                    CallStatus(call:call).foregroundStyle(.secondary)
                    Label(device.name,systemImage:"iphone").font(.caption)
                    Text("Audio stays on your phone.").font(.caption).foregroundStyle(.secondary)
                }
                if call.controllable(on:device) { CallButtons(device:device,call:call) }
            }
        }.multilineTextAlignment(.center).padding(22).frame(width:340).background(.regularMaterial)
    }
}

private struct CallButtons: View {
    let device: Device
    let call: PhoneCall
    @State private var keypad = false
    private func send(_ action: String,_ on: Bool = false,text: String = "") {
        CallHub.shared.perform(action,peer:device.id,id:call.id,on:on,text:text)
    }
    var body: some View {
        VStack(spacing:16) {
            if let controls = call.controls,call.allows("mute",on:device) {
                HStack(spacing:12) {
                    CallButton("Mute","mic.slash.fill",active:controls.muted) { send("mute",!controls.muted) }
                    CallButton("Speaker","speaker.wave.3.fill",active:controls.speaker) { send("speaker",!controls.speaker) }
                    if controls.can_hold {
                        CallButton("Hold","pause.fill",active:controls.held) { send("hold",!controls.held) }
                    }
                    CallButton("Keypad","circle.grid.3x3.fill",active:keypad) { keypad.toggle() }
                }
                if keypad {
                    LazyVGrid(columns:Array(repeating:GridItem(.fixed(54)),count:3)) {
                        ForEach(Array("123456789*0#"),id:\.self) { digit in
                            Button(String(digit)) { send("tone",text:String(digit)) }.controlSize(.large)
                        }
                    }
                }
            }
            HStack(spacing:26) {
                CallButton(call.answerable ? "Decline":"End Call","phone.down.fill",color:.red) {
                    send(call.answerable ? "decline":"end")
                }
                if call.allows("silence",on:device) {
                    CallButton("Silence","bell.slash.fill") { send("silence") }
                }
                if call.answerable {
                    CallButton("Answer","phone.fill",color:.green) { send("answer") }
                }
            }
        }
    }
}

private struct CallButton: View {
    let title: LocalizedStringKey
    let icon: String
    let color: Color
    let action: () -> Void
    init(_ title: LocalizedStringKey,_ icon: String,color: Color? = nil,active: Bool = false,action: @escaping () -> Void) {
        self.title = title; self.icon = icon; self.action = action
        self.color = color ?? (active ? .accentColor : .gray)
    }
    var body: some View {
        Button(action:action) {
            VStack(spacing:5) {
                Image(systemName:icon).font(.title3).foregroundStyle(.white)
                    .frame(width:46,height:46).background(color,in:Circle())
                Text(title).font(.caption)
            }
        }.buttonStyle(.plain)
    }
}
