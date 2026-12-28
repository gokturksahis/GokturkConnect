import AppKit
import Observation
import UserNotifications
import VideoToolbox
import Network

struct Device: Decodable, Identifiable {
    let id, name, status: String
    let model: String?
    let online, reconnect: Bool
    let features: Set<String>
    let reasons: [String:String]
    let toggles: [String:Bool]
    func can(_ feature: String) -> Bool { online && features.contains(feature) }
}
struct Nearby: Decodable, Identifiable { let id: String; let name: String? }
struct Action: Decodable, Identifiable { let id, title: String; let reply: Bool? }
struct MessagePart: Decodable, Identifiable { let id, mime: String }
struct Item: Decodable, Identifiable {
    let noticeKey: String?
    let clipID: String?
    let stored, replyable, active: Bool?
    let package: String?
    var icon: Data?
    let cover: String?
    let parts: [MessagePart]?
    let outgoing: Bool?
    let lines: [Item]?
    let thread: String?
    var unread: Int?
    let duration: Int?
    let photo: Data?
    let id: String
    let title, subtitle, text, name, number, state: String?
    let actions: [Action]?
    let addresses, commands: [String]?
    let date, done, total: Int64?
    let folder, silent: Bool?
}
struct Battery: Decodable {
    let level: Int
    let charging: Bool
    let cell_type: String?
    let wifi_bars: Int?
}
struct Controls: Decodable {
    let volume, brightness: Int
    let flashlight, dnd, wifi, bluetooth, location: Bool?
    let ringer: String?
}
struct Event: Decodable, Sendable {
    let input: RemoteEvent?
    let type: String
    let peer, text, title, request: String?
    let devices: [Device]?
    let nearby: [Nearby]?
    let battery: Battery?
    let controls: Controls?
    let items: [Item]?
    let call: PhoneCall?
    let on: Bool?
}
struct Entry: Identifiable {
    let id = UUID()
    let date = Date()
    let title: String
}
@Observable final class Activity {
    var unreadNotes = 0
    var noteDraft = ""
    var editingNote: String?
    var notePending = false
    var journalRequest: String?
    var storageRevision = 0
    var finderURL: URL?
    var mounting = false
    var revealMount = false
    var journalItems = [Item]()
    var hasOlderItems = false
    private(set) var icons = [String:Data]()
    // Android sends the icon on the first notification from each package.
    // Collect the full batch first, since a reset can arrive in any order.
    func rememberIcons(_ items: [Item]) {
        for item in items {
            guard let key = item.package, let icon = item.icon, !icon.isEmpty, icons[key] != icon else { continue }
            if icons.count >= 512, icons[key] == nil,let victim = icons.keys.first { icons.removeValue(forKey:victim) }
            icons[key] = icon
        }
    }
    func withIcons(_ items: [Item]) -> [Item] {
        rememberIcons(items)
        return items.map { value in
            var item = value
            if let key = item.package, item.icon == nil { item.icon = icons[key] }
            return item
        }
    }
    var ringing = false
    var microphone = false
    var webcamEnded = 0
    var webcamFailed = 0
    var webcamFormat: String?
    var webcamLens: String?
    var battery: Battery?
    var controls: Controls?
    var call: PhoneCall?
    var notices = [Item]()
    var players = [Item]()
    var transfers = [Item]()
    var timeline = [Entry]()
    var smsRevision = 0
    var noticeRevision = 0
    var callRevision = 0
    var contactRevision = 0
    var diagnostics: String?
}

// The callback borrows the string only until it returns. Decode on the Rust
// worker and send owned values to a single, ordered consumer.
private let channel = AsyncStream<Event>.makeStream()
private func receive(_ pointer: UnsafePointer<CChar>) {
    do {
        let data = Data(bytes: pointer, count: strlen(pointer))
        channel.continuation.yield(try JSONDecoder().decode(Event.self, from: data))
    } catch {
        Task { @MainActor in Client.shared.error = String(localized: "Unreadable engine event.") }
    }
}

@MainActor @Observable final class Client {
    static let shared = Client()
    var ready = false
    var ringing = false
    var devices = [Device]()
    var nearby = [Nearby]()
    var selected = "" {
        didSet {
            guard oldValue != selected else { return }
            inbox = Inbox()
            result = nil
            thumbnails.removeAll()
            busy = false
            if !selected.isEmpty { UserDefaults.standard.set(selected,forKey:"lastPhone") }
            configureClipboard()
        }
    }
    var inbox = Inbox()
    var device: Device? { devices.first { $0.id == selected } }
    var activity = [String:Activity]()
    var current: Activity { activity[selected] ?? Activity() }
    var pairing = false
    var pairingMessage: String?
    var addingDevice = false
    var startupError: String?
    var feedback: String?
    var destination: String?
    private var feedbackTask: Task<Void,Never>?
    var qr = ""
    var code: Event?
    var error: String?
    var incomingURL: URL?
    var result: Event?
    var thumbnails = [String:Data]()
    var request = ""
    var busy = false
    var historyRevision = 0
    private(set) var autoMountPhones = Set(UserDefaults.standard.stringArray(forKey:"autoMountPhones") ?? [])
    var cameraPeer: String?
    var journalRevision = 0
    var away = UserDefaults.standard.bool(forKey:"away")
    var relays = [Item]()
    var relayError: String?
    var checkingRelays = false
    var ownID = ""
    private var privateChange = -1
    private let pathMonitor = NWPathMonitor()
    private var recovery: Task<Void,Never>?
    private var clipboardTask: Task<Void,Never>?
    private var watchedPhone: String?
    private var lastChange = -1
    private(set) var syncPhones = Set(UserDefaults.standard.stringArray(forKey:"syncPhones") ?? [])
    private var sound: NSSound?
    private var started = false
    let downloads = URL.downloadsDirectory.appending(path: "GokturkConnect")

    func start() {
        guard !started else { return }
        started = true
        NSWorkspace.shared.notificationCenter.addObserver(forName:NSWorkspace.didUnmountNotification,object:nil,queue:.main) { [weak self] note in
            guard let url = note.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL else { return }
            Task { @MainActor in
                guard let self else { return }
                for (id,state) in self.activity where state.finderURL?.path == url.path {
                    state.finderURL = nil
                    self.send("finderEject",["peer":id])
                }
            }
        }
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            Task { @MainActor in self?.networkChanged(online) }
        }
        pathMonitor.start(queue:DispatchQueue(label:"GokturkConnect.network"))
        NSWorkspace.shared.notificationCenter.addObserver(forName:NSWorkspace.didWakeNotification,object:nil,queue:.main) { [weak self] _ in
            Task { @MainActor in self?.networkChanged(true) }
        }
        Routes.shared.install()
        Task {
            for await value in channel.stream { apply(value) }
        }
        connect()
    }
    func connect() {
        startupError = nil
        let dir = URL.applicationSupportDirectory.appending(path: "GokturkConnect")
        do {
            for url in [dir, downloads] {
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true,
                                                       attributes: [.posixPermissions: 0o700])
            }
        } catch { self.startupError = error.localizedDescription; return }
        send("start", ["name":Host.current().localizedName ?? "Mac", "version":ProcessInfo.processInfo.operatingSystemVersionString,
                       "virtualCamera":true,"away":away,
                       "accessibility":AXIsProcessTrusted(),
                       "dir":dir.path,"downloads":downloads.path,"usb":UserDefaults.standard.bool(forKey:"usb"),
                       "hevc":VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC),"history":UserDefaults.standard.bool(forKey:"history")])
    }

    func setAutoMount(_ enabled: Bool,device: Device) {
        if enabled {
            autoMountPhones.insert(device.id)
            if activity[device.id]?.finderURL == nil { openFinder(device,reveal:false) }
        } else { autoMountPhones.remove(device.id) }
        UserDefaults.standard.set(Array(autoMountPhones),forKey:"autoMountPhones")
    }
    func openFinder(_ device: Device,reveal: Bool = true) {
        guard device.can("files.storage"),let state = activity[device.id],!state.mounting else { return }
        state.mounting = true
        state.revealMount = reveal
        send("finderOpen",["peer":device.id])
    }
    func send(_ op: String, _ args: [String:Any] = [:]) {
        var body = args
        body["op"] = op
        if body["peer"] == nil { body["peer"] = selected }
        do {
            let data = try JSONSerialization.data(withJSONObject: body)
            String(decoding: data, as: UTF8.self).withCString { gc_command($0, receive) }
        } catch { self.error = error.localizedDescription }
    }
    func load(_ op: String, _ value: String = "") {
        thumbnails.removeAll()
        request = UUID().uuidString
        result = nil
        busy = true
        send(op, ["request":request,"text":value])
    }
    func olderPhotos(album: String, after photo: Item) {
        guard !busy, let date = photo.date else { return }
        busy = true
        result = nil
        thumbnails.removeAll()
        request = UUID().uuidString
        send("photos",["request":request,"text":album,"before":date,"key":photo.id])
    }
    func beginPairing() {
        addingDevice = !devices.isEmpty
        pairingMessage = nil
        pairing = true
        qr = ""
        code = nil
        send("qr")
    }
    func endPairing() {
        guard pairing || addingDevice else { return }
        addingDevice = false
        pairing = false
        qr = ""
        code = nil
        send("cancel")
    }
    func inform(_ message: String) {
        feedbackTask?.cancel()
        feedback = message
        feedbackTask = Task {
            do { try await Task.sleep(for:.seconds(3)) } catch { return }
            feedback = nil
        }
    }
    func sendFiles(_ urls: [URL], to peer: String) {
        guard devices.contains(where: { $0.id == peer && $0.can("files.send") }),
              !urls.isEmpty, urls.allSatisfy(\.isFileURL) else { return }
        send("send", ["paths":urls.map(\.path),"peer":peer])
    }
    func pickFiles() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        let peer = selected
        if panel.runModal() == .OK { sendFiles(panel.urls, to: peer) }
    }
    private func networkChanged(_ online: Bool) {
        recovery?.cancel()
        guard online else { return }
        recovery = Task {
            do { try await Task.sleep(for:.milliseconds(750)) } catch { return }
            if ready && devices.contains(where: { $0.reconnect || $0.online }) { send("networkChanged") }
        }
    }
    func setClipboardSync(_ enabled: Bool,peer: String) {
        if enabled { syncPhones.insert(peer) } else { syncPhones.remove(peer) }
        UserDefaults.standard.set(Array(syncPhones),forKey:"syncPhones")
        configureClipboard()
    }
    private func configureClipboard() {
        let target = syncPhones.contains(selected) && device?.can("clipboard.pc_to_phone") == true ? selected : nil
        guard target != watchedPhone else { return }
        watchedPhone = target
        clipboardTask?.cancel()
        guard let target else { return }
        lastChange = NSPasteboard.general.changeCount
        clipboardTask = Task {
            while !Task.isCancelled {
                do { try await Task.sleep(for:.milliseconds(550),tolerance:.milliseconds(100)) } catch { return }
                let board = NSPasteboard.general
                let change = board.changeCount
                guard change != lastChange else { continue }
                lastChange = change
                guard selected == target,device?.can("clipboard.pc_to_phone") == true,
                      Self.canSync(board.types ?? []) else { continue }
                if let text = board.string(forType:.string), !text.isEmpty, text.utf8.count <= 512*1024,
                   change == board.changeCount {
                    send("autoCopy",["peer":target,"text":text])
                } else if device?.can("clip.image") == true,device?.can("clip.no_history") == true,
                          let bytes = board.data(forType:.png), !bytes.isEmpty,bytes.count <= 32*1024*1024,
                          change == board.changeCount {
                    sendPNG(bytes,to:target)
                }
            }
        }
    }
    static func canSync(_ types: [NSPasteboard.PasteboardType]) -> Bool {
        let ignored = ["org.nspasteboard.ConcealedType","org.nspasteboard.TransientType",
                       "org.nspasteboard.AutoGeneratedType","com.agilebits.onepassword",
                       "com.apple.is-remote-clipboard","local.gokturkconnect.received"]
        return !types.contains { $0 == .fileURL || ignored.contains($0.rawValue) }
    }
    private func sendPNG(_ data: Data,to peer: String) {
        peer.withCString { id in
            data.withUnsafeBytes { raw in gc_png(id,raw.bindMemory(to:UInt8.self).baseAddress!,UInt(raw.count)) }
        }
    }
    func shareClipboard() {
        let board = NSPasteboard.general
        let hidden = ["org.nspasteboard.ConcealedType","org.nspasteboard.TransientType","org.nspasteboard.AutoGeneratedType"]
        guard board.types?.contains(where: { hidden.contains($0.rawValue) }) != true else {
            error = String(localized:"Copy non-private text first.")
            return
        }
        if let text = board.string(forType:.string), !text.isEmpty {
            send("copy", ["text":text])
        } else if device?.can("clip.image") == true, let data = board.data(forType:.png), !data.isEmpty {
            sendPNG(data,to:selected)
        } else { error = String(localized:"Copy non-private text first.") }
    }
    private func paste(_ e: Event) {
        let board = NSPasteboard.general
        guard let text = e.text else { return }
        if e.type == "clear" {
            if board.changeCount == privateChange && board.string(forType:.string) == text {
                board.clearContents()
            }
            return
        }
        let item = NSPasteboardItem()
        item.setString(text, forType:.string)
        item.setData(Data(),forType:.init("local.gokturkconnect.received"))
        if e.type == "private" {
            item.setData(Data(), forType:.init("org.nspasteboard.ConcealedType"))
            item.setData(Data(), forType:.init("org.nspasteboard.TransientType"))
        }
        board.clearContents()
        board.writeObjects([item])
        privateChange = e.type == "private" ? board.changeCount : -1
    }
    private func alert(_ item: Item, peer: String) {
        guard UserDefaults.standard.bool(forKey:"alerts"), item.silent != true else { return }
        let content = UNMutableNotificationContent()
        content.title = item.subtitle ?? "GokturkConnect"
        content.body = String(localized:"New phone notification")
        let request = UNNotificationRequest(identifier:peer + ":" + item.id, content:content, trigger:nil)
        Task { try? await UNUserNotificationCenter.current().add(request) }
    }
    private func apply(_ e: Event) {
        let id = e.peer ?? ""
        let text = e.text ?? ""
        switch e.type {
        case "snapshot":
            if devices.contains(where: { old in
                old.toggles["remote_input"] == true && !(e.devices ?? []).contains {
                    $0.id == old.id && $0.online && $0.toggles["remote_input"] == true
                }
            }) { RemoteEvent.release() }
            ready = true
            ownID = text
            let previous = devices
            devices = e.devices ?? []
            for old in previous where old.can("files.storage") {
                if !devices.contains(where:{$0.id == old.id && $0.can("files.storage")}),
                   let state = activity[old.id], state.finderURL != nil || state.mounting {
                    send("finderEject",["peer":old.id])
                }
            }
            for old in previous where activity[old.id]?.call != nil {
                if let updated = devices.first(where:{$0.id == old.id}),let call = activity[old.id]?.call,
                   call.visible(on:updated) {
                    if updated.features != old.features { CallHub.shared.update(call,device:updated,previous:call) }
                } else {
                    CallHub.shared.clear(old.id)
                    activity[old.id]?.call = nil
                }
            }
            if let device, let old = previous.first(where:{$0.id == device.id}),old.online {
                if !device.online { inbox.disconnected() }
                else if Inbox.permissions.contains(where:{ old.can($0) && !device.can($0) }) { inbox = Inbox() }
            }
            for device in devices where !device.online && previous.contains(where:{$0.id == device.id && $0.online}) {
                activity[device.id]?.call = nil
                activity[device.id]?.battery = nil
                activity[device.id]?.controls = nil
                activity[device.id]?.microphone = false
                activity[device.id]?.notices = []
                activity[device.id]?.players = []
                if device.id == selected { thumbnails = [:]; result = nil; request = ""; busy = false }
            }
            nearby = e.nearby ?? []
            let paired = Set(devices.map(\.id))
            for peer in syncPhones.subtracting(paired) { setClipboardSync(false,peer:peer) }
            for peer in activity.keys where !paired.contains(peer) { activity.removeValue(forKey:peer) }
            for peer in paired where activity[peer] == nil { activity[peer] = Activity() }
            if !autoMountPhones.isSubset(of:paired) {
                autoMountPhones.formIntersection(paired)
                UserDefaults.standard.set(Array(autoMountPhones),forKey:"autoMountPhones")
            }
            for phone in devices where autoMountPhones.contains(phone.id) && phone.can("files.storage") {
                if !previous.contains(where:{$0.id == phone.id && $0.can("files.storage")}) {
                    openFinder(phone,reveal:false)
                }
            }
            if device == nil {
                let last = UserDefaults.standard.string(forKey:"lastPhone")
                selected = devices.first { $0.id == last }?.id ?? devices.first { $0.online }?.id ?? devices.first?.id ?? ""
            }
            configureClipboard()
        case "qr": if pairing { qr = text }
        case "code": addingDevice = !devices.isEmpty; pairing = true; code = e
        case "paired":
            selected = id
            endPairing()
            send("refresh")
            inform(String(localized:"Phone paired"))
        case "failed":
            guard pairing else { return }
            code = nil
            qr = ""
            switch text {
            case "Expired": pairingMessage = String(localized:"This code has expired.")
            case "Declined","Rejected": pairingMessage = String(localized:"Pairing was declined.")
            default: pairingMessage = String(localized:"Couldn’t pair. Open NectarLink on your phone and try again.")
            }
        case "error":
            busy = false
            if !ready { startupError = text }
            else if pairing { pairingMessage = String(localized:"Couldn’t pair. Open NectarLink on your phone and try again.") }
            else { error = text }
        case "ringing": activity[id]?.ringing = e.on == true
        case "asked": inform(String(localized:"Check your phone to allow access."))
        case "copied": inform(String(localized:"Clipboard sent"))
        case "historyChanged": historyRevision += 1
        case "relays":
            away = e.on == true
            UserDefaults.standard.set(away,forKey:"away")
            relays = e.items ?? []
            checkingRelays = false
            relayError = nil
        case "relayError": relayError = text
        case "finderReady":
            guard let state = activity[id],devices.contains(where:{$0.id == id && $0.can("files.storage")}) else {
                send("finderEject",["peer":id])
                return
            }
            state.mounting = false
            let url = URL(fileURLWithPath:text,isDirectory:true)
            state.finderURL = url
            if state.revealMount { NSWorkspace.shared.open(url) }
        case "finderFailed","finderClosed":
            activity[id]?.mounting = false
            activity[id]?.finderURL = nil
            if e.type == "finderFailed" {
                let message = text == "1" ? String(localized:"macOS denied access to the network drive folder. Check GokturkConnect Drives in your home folder.") : String(localized:"Finder couldn’t mount the phone. Check storage access in NectarLink and try again.")
                error = text.isEmpty ? message : "\(message) (NetFS: \(text))"
            }
        case "webcamFailed": activity[id]?.webcamFailed += 1
        case "webcamFormat":
            if cameraPeer == id {
                activity[id]?.webcamFormat = e.text
                activity[id]?.webcamLens = e.title
            }
        case "webcamState":
            if e.on != true { activity[id]?.webcamEnded += 1 }
            else if cameraPeer != id { send("webcamStop",["peer":id]) }
        case "journalChanged": journalRevision += 1
        case "storageChanged": activity[id]?.storageRevision += 1
        case "deviceMessage":
            activity[id]?.unreadNotes += 1
            journalRevision += 1
        case "journal":
            guard let state = activity[id],let token = e.request,state.journalRequest == token else { return }
            state.journalItems = e.items ?? []
            state.hasOlderItems = e.on == true
            state.journalRequest = nil
            if let message = e.text, id == selected { error = message }
        case "noteReceipt":
            guard let state = activity[id] else { return }
            state.notePending = false
            if let problem = e.text { error = problem }
            else {
                if e.title != "deleteNote" {
                    state.noteDraft = ""
                    state.editingNote = nil
                }
                journalRevision += 1
            }
        case "syncFailed":
            if id == selected { inform(String(localized:"Couldn’t sync the clipboard.")) }
        case "diagnosis": activity[id,default:Activity()].diagnostics = text
        case "mic": activity[id,default:Activity()].microphone = e.on == true
        case "remote":
            if let device = devices.first(where:{$0.id == id}),device.can("input.remote"),
               device.toggles["remote_input"] == true,AXIsProcessTrusted() {
                e.input?.post()
            }
        case "newPhoto":
            if devices.contains(where:{$0.id == id && $0.can("files.recent_photos") && $0.can("files.send")}),
               UserDefaults.standard.bool(forKey:"autoPhoto." + id) {
                send("fetch",["peer":id,"key":text])
            }
        case "thumbs":
            if e.request == request && id == selected {
                for item in e.items ?? [] { thumbnails[item.id] = Data(base64Encoded:item.text ?? "") }
            }
        case "stopped": NSApp.reply(toApplicationShouldTerminate:true)
        case "link":
            if let url = URL(string:text), ["http","https"].contains(url.scheme?.lowercased() ?? "") {
                incomingURL = url
            }
        case "bell":
            sound?.stop()
            ringing = e.on == true
            if e.on == true { sound = NSSound(named:"Ping"); sound?.loops = true; sound?.play() }
        case "saved": NSWorkspace.shared.activateFileViewerSelecting([URL(filePath:text)])
        case "paste","private","clear": paste(e)
        case "rows":
            if id == selected {
                if e.title == "apps" { activity[id]?.rememberIcons(e.items ?? []) }
                if e.request == request { result = e; busy = false }
                else {
                    inbox.receive(e)
                    if e.title == "chatThreads" && device?.can("notifications.mirror") == true {
                        inbox.updateApps(current.notices)
                    }
                }
            }
        case "receipt":
            if id == selected, inbox.receive(e) { activity[id,default:Activity()].smsRevision += 1 }
            if e.title == "chatReply",id == selected { current.noticeRevision += 1 }
            if let message = e.text { error = message }
        default:
            if activity[id] == nil { activity[id] = Activity() }
            guard let a = activity[id] else { return }
            let items = e.items ?? []
            var title: String?
            switch e.type {
            case "controls": a.controls = e.controls
            case "battery": a.battery = e.battery
            case "players": a.players = items
            case "notifications": a.notices = a.withIcons(items)
            case "posted":
                if let x = a.withIcons(items).first {
                    a.notices.removeAll { $0.id == x.id }
                    a.notices.insert(x, at:0)
                    alert(x, peer:id)
                    title = x.subtitle
                }
            case "removed":
                a.notices.removeAll { $0.id == text }
                UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers:[id + ":" + text])
            case "transfer":
                if let x = items.first {
                    a.transfers.removeAll { $0.id == x.id }
                    a.transfers.insert(x, at:0)
                    if x.subtitle == "Done" { title = String(localized:"Transfer complete") }
                }
            case "call":
                guard let call = e.call,let device = devices.first(where:{$0.id == id}) else { return }
                let previous = a.call
                if call.state == "ended" && previous?.id != call.id { return }
                if call.visible(on:device) {
                    let current = call.merging(previous)
                    a.call = current
                    CallHub.shared.update(current,device:device,previous:previous)
                    if previous?.id != current.id { title = String(localized:"Call") }
                } else {
                    a.call = nil
                    CallHub.shared.clear(id)
                }
            case "smsChanged": a.smsRevision += 1; title = String(localized:"Messages")
            case "callsChanged": a.callRevision += 1
            case "contactsChanged": a.contactRevision += 1
            default: return
            }
            if ["notifications","posted","removed"].contains(e.type) { a.noticeRevision += 1 }
            if let title {
                a.timeline.insert(Entry(title:title), at:0)
                a.timeline = Array(a.timeline.prefix(100))
            }
        }
    }
}
