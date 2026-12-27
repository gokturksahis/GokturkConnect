import SwiftUI
import Contacts
import UniformTypeIdentifiers

private enum Shelf: String, CaseIterable, Identifiable {
    case chats = "Chats", calls = "Calls", contacts = "Contacts"
    var id: Self { self }
    var op: String {
        switch self { case .chats: "threads"; case .calls: "calls"; case .contacts: "contacts" }
    }
    var permission: String {
        switch self { case .chats: "messages.sms"; case .calls: "calls.log"; case .contacts: "contacts.read" }
    }
    func key(_ row: Item) -> String { self == .chats ? row.conversationID : "\(op):\(row.id)" }
}

struct Communications: View {
    let client: Client
    let device: Device
    @Bindable var inbox: Inbox
    @State private var shelf = Shelf.chats
    @State private var query = ""
    @State private var dial = false
    private var choices: [Shelf] {
        Shelf.allCases.filter { tab in
            device.can(tab.permission) || (tab == .chats && device.can("notifications.mirror"))
        }
    }
    private var items: [Item] {
        shelf == .chats ? inbox.chats : inbox.rows[shelf.op] ?? []
    }
    private var matches: [Item] {
        guard !query.isEmpty, shelf != .contacts else { return items }
        return items.filter { row in
            [row.displayName,row.subtitle,row.text].contains { $0?.localizedStandardContains(query) == true }
        }
    }
    private var selected: Item? { items.first { shelf.key($0) == inbox.selection } }
    private var revision: Int {
        switch shelf {
        case .chats: client.current.smsRevision
        case .calls: client.current.callRevision
        case .contacts: client.current.contactRevision
        }
    }
    private func refresh() {
        if shelf == .chats { updateApps() }
        if device.can(shelf.permission) {
            inbox.load(shelf.op,value:shelf == .contacts ? query : "",client:client)
        }
        if shelf == .chats, let selected, selected.lines == nil {
            inbox.load("messages",value:selected.id,client:client)
        }
    }
    var body: some View {
        VStack(spacing:0) {
            if let call = client.current.call {
                LiveCall(client:client,device:device,call:call)
                Divider()
            }
            if choices.isEmpty {
                ContentUnavailableView {
                    Label("Chats & Calls",systemImage:"bubble.left.and.bubble.right")
                } description: { Text("Allow messages, notifications or calls in NectarLink and Settings.") }
                if device.can("calls.dial") { Button("Dial Number") { dial = true }.padding() }
            } else {
                HSplitView {
                    conversations.frame(minWidth:235,idealWidth:275,maxWidth:370)
                    detail.frame(minWidth:265,maxWidth:.infinity,maxHeight:.infinity)
                }
            }
        }
        .toolbar {
            if device.can("messages.sms") {
                Button("New Message",systemImage:"square.and.pencil") { compose("","") }
                    .keyboardShortcut("n",modifiers:.command)
            }
            if device.can("calls.dial") && !choices.isEmpty {
                Button("Dial Number",systemImage:"circle.grid.3x3.fill") { dial = true }
            }
        }
        .sheet(isPresented:$dial) { DialPad(client:client,peer:device.id) }
        .onChange(of:choices,initial:true) {
            if !choices.contains(shelf) { shelf = choices.first ?? .chats }
        }
        .task(id:client.current.noticeRevision) {
            guard shelf == .chats else { return }
            do { try await Task.sleep(for:.milliseconds(150)) } catch { return }
            updateApps()
        }
        .onChange(of:device.features) { refresh() }
        .task(id:shelf) {
            if device.can(shelf.permission) { inbox.load(shelf.op,value:shelf == .contacts ? query : "",client:client) }
        }
        .onChange(of:shelf) { if shelf == .chats { updateApps() } }
        .task(id:revision) {
            guard revision > 0 else { return }
            do { try await Task.sleep(for:.milliseconds(250)) } catch { return }
            refresh()
        }
        .task(id:query) {
            guard shelf == .contacts else { return }
            do { try await Task.sleep(for:.milliseconds(240)) } catch { return }
            refresh()
        }
    }
    private func updateApps() {
        guard device.can("notifications.mirror") else { return }
        inbox.load("chatThreads",client:client)
        if let selected,selected.stored == true {
            inbox.load("chatMessages",value:selected.id,client:client)
        }
    }
    private var conversations: some View {
        VStack(spacing:0) {
            VStack(spacing:10) {
                if choices.count > 1 {
                    Picker("Show",selection:Binding(get:{shelf},set:{
                        shelf = $0; query = ""; inbox.selection = nil
                    })) {
                        ForEach(choices) { tab in Text(LocalizedStringKey(tab.rawValue)).tag(tab) }
                    }.pickerStyle(.segmented).labelsHidden()
                }
                HStack(spacing:7) {
                    Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search",text:$query).textFieldStyle(.plain)
                    if !query.isEmpty {
                        Button("Clear",systemImage:"xmark.circle.fill") { query = "" }
                            .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
                    }
                }.padding(7).background(.quaternary,in:.rect(cornerRadius:8))
            }.padding(12)
            let results = matches
            List(selection:$inbox.selection) {
                ForEach(results) { item in
                    ConversationRow(item:item,shelf:shelf)
                        .tag(shelf.key(item))
                        .contextMenu {
                            if shelf == .chats,item.lines == nil,device.can("messages.sms") {
                                let unread = (item.unread ?? 0) > 0
                                if device.can(unread ? "sms.mark_read":"sms.mark_unread") {
                                    Button(unread ? "Mark as Read":"Mark as Unread") {
                                        client.send("readSMS",["peer":device.id,"key":item.id,"on":unread])
                                    }
                                }
                            }
                        }
                }
            }.listStyle(.inset)
            .overlay {
                if results.isEmpty {
                    if inbox.pending[shelf.op] != nil || (shelf == .chats && inbox.pending["chatThreads"] != nil) { ProgressView().controlSize(.small) }
                    else if shelf == .chats && query.isEmpty {
                        Text("New conversations will appear here when your phone receives messages.")
                            .multilineTextAlignment(.center).foregroundStyle(.secondary).padding()
                    } else { Text(query.isEmpty ? "No items." : "No results").foregroundStyle(.secondary) }
                }
            }
            if device.can(shelf.permission) || shelf == .chats {
                Divider()
                HStack {
                    Text(device.name).lineLimit(1).foregroundStyle(.secondary)
                    Spacer()
                    Button("Refresh",systemImage:"arrow.clockwise",action:refresh)
                        .buttonStyle(.borderless).labelStyle(.iconOnly).disabled(inbox.pending[shelf.op] != nil)
                }.font(.caption).padding(10)
            }
        }
    }
    @ViewBuilder private var detail: some View {
        if inbox.selection == "new",device.can("messages.sms") {
            Conversation(client:client,device:device,inbox:inbox,item:nil).id("new")
        } else if let item = selected {
            if shelf == .chats {
                Conversation(client:client,device:device,inbox:inbox,item:item).id(item.conversationID)
            } else {
                PersonView(client:client,device:device,item:item,compose:compose)
            }
        } else {
            ContentUnavailableView {
                Label(shelf == .chats ? "Select a conversation" : "Choose a person",
                      systemImage:shelf == .chats ? "bubble.left.and.bubble.right" : "person.crop.circle")
            } actions: {
                if shelf == .chats && device.can("messages.sms") {
                    Button("New Message") { compose("","") }
                }
            }
        }
    }
    private func compose(_ number: String,_ name: String) {
        shelf = .chats
        query = ""
        if !number.isEmpty,let existing = inbox.directChat(number) {
            inbox.selection = existing.conversationID
        } else {
            inbox.newName = name
            inbox.newNumber = number
            inbox.selection = "new"
        }
    }
}

private struct Avatar: View {
    let item: Item
    var size: CGFloat = 40
    private var initials: String {
        let parts = item.displayName.split(separator:" ")
        return parts.prefix(2).compactMap(\.first).filter(\.isLetter).map(String.init).joined().uppercased()
    }
    var body: some View {
        ZStack {
            Circle().fill(Color.accentColor.opacity(0.14))
            if let data = item.photo, let image = NSImage(data:data) {
                Image(nsImage:image).resizable().scaledToFill()
            } else if initials.isEmpty {
                Image(systemName:"person.fill").foregroundStyle(.secondary)
            } else {
                Text(initials).font(.system(size:size*0.35,weight:.semibold,design:.rounded))
            }
        }.frame(width:size,height:size).clipShape(Circle()).accessibilityHidden(true)
        .overlay(alignment:.bottomTrailing) {
            if let icon = item.icon {
                PhoneIcon(data:icon,size:size * 0.48)
                    .padding(1).background(.background,in:Circle()).offset(x:2,y:2)
            }
        }
    }
}

private struct ConversationRow: View {
    let item: Item
    let shelf: Shelf
    var body: some View {
        HStack(spacing:10) {
            Avatar(item:item)
            VStack(alignment:.leading,spacing:4) {
                HStack {
                    Text(item.displayName).font(.body.weight(.semibold)).lineLimit(1)
                        .foregroundStyle(item.text == "missed" && shelf == .calls ? Color.red : Color.primary)
                    Spacer(minLength:2)
                    if let date = item.timestamp {
                        Text(date,format:Calendar.current.isDateInToday(date) ? .dateTime.hour().minute() : .dateTime.month(.abbreviated).day())
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                HStack {
                    if shelf == .chats {
                        VStack(alignment:.leading,spacing:2) {
                            if item.lines != nil { Text(item.subtitle ?? "").font(.caption.weight(.medium)) }
                            Text(item.lines?.last?.text ?? item.text ?? "").lineLimit(2)
                        }
                        Spacer(minLength:0)
                        if let unread = item.unread,unread > 0 {
                            Text(unread,format:.number).font(.caption.bold()).foregroundStyle(.white)
                                .padding(.horizontal,6).padding(.vertical,2).background(Color.accentColor,in:Capsule())
                        }
                    } else if shelf == .calls {
                        Label(LocalizedStringKey(item.text ?? ""),systemImage:item.text == "outgoing" ? "phone.arrow.up.right" : "phone.arrow.down.left")
                    } else { Text(item.subtitle ?? "").lineLimit(1) }
                }.font(.callout).foregroundStyle(.secondary)
            }
        }.padding(.vertical,6).contentShape(Rectangle())
    }
}

private struct Conversation: View {
    @Environment(\.controlActiveState) private var windowState
    let client: Client
    let device: Device
    @Bindable var inbox: Inbox
    let item: Item?
    private var appChat: Bool { item?.lines != nil }
    private var addresses: [String] {
        if let item { return item.addresses ?? [] }
        return PhoneNumber.normalized(inbox.newNumber).map { [$0] } ?? []
    }
    private var key: String { item?.conversationID ?? "new:\(PhoneNumber.normalized(inbox.newNumber) ?? "")" }
    private var messages: [Item] {
        if let item,item.stored == true {
            return inbox.appThread == item.id ? inbox.rows["chatMessages"] ?? [] : []
        }
        if let item,let lines = item.lines { return lines.isEmpty ? [item] : lines }
        guard let item,inbox.messageThread == item.id else { return [] }
        return inbox.rows["messages"] ?? []
    }
    private var canReply: Bool {
        if appChat { return device.can("notifications.reply") && (item?.replyable == true || item?.replyAction != nil) }
        return device.can("messages.sms") && (addresses.count < 2 || device.can("sms.group"))
    }
    var body: some View {
        VStack(spacing:0) {
            HStack(spacing:10) {
                if let item {
                    Avatar(item:item,size:34)
                    VStack(alignment:.leading) {
                        Text(item.displayName).font(.headline).lineLimit(1)
                        Text(appChat ? (item.subtitle ?? "") : device.name).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                } else {
                    Text("To:").foregroundStyle(.secondary)
                    TextField("Phone number",text:Binding(get:{inbox.newNumber},set:{
                        inbox.newNumber = $0; inbox.newName = ""
                    })).textFieldStyle(.plain)
                    if !inbox.newName.isEmpty { Text(inbox.newName).lineLimit(1) }
                }
                if addresses.count == 1,let number = PhoneNumber.normalized(addresses[0]) {
                    NumberActions(client:client,device:device,number:number,name:item?.displayName ?? inbox.newName)
                }
            }.padding(14)
            Divider()
            Transcript(client:client,items:messages,group:appChat || addresses.count > 1)
                .overlay {
                    if messages.isEmpty && inbox.pending[appChat ? "chatMessages":"messages"] != nil { ProgressView() }
                }
            if canReply {
                Composer(inbox:inbox,key:key,appChat:appChat,enabled:appChat || !addresses.isEmpty) {
                    inbox.send(key,item:item,addresses:addresses,client:client)
                }.disabled(item == nil && addresses.isEmpty)
            } else if item?.stored == true && item?.active == false {
                Text("You can reply when a new notification arrives for this chat.").foregroundStyle(.secondary).padding()
            } else { Text("Replies aren’t available for this conversation.").foregroundStyle(.secondary).padding() }
        }
        .onChange(of:item?.unread,initial:true) { markRead() }
        .onChange(of:windowState) { markRead() }
        .onAppear {
            if let item,item.stored == true { inbox.load("chatMessages",value:item.id,client:client) }
            if let item,!appChat, inbox.messageThread != item.id || inbox.pending["messages"] == nil {
                inbox.load("messages",value:item.id,client:client)
            }
        }
    }
    private func markRead() {
        if windowState == .key, let item { inbox.markRead(item,client:client) }
    }
}

private struct Transcript: View {
    let client: Client
    let items: [Item]
    let group: Bool
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing:8) {
                    ForEach(Array(items.enumerated()),id:\.element.id) { index,row in
                        VStack(spacing:8) {
                            if let date = row.timestamp, index == 0 || date.timeIntervalSince(items[index-1].timestamp ?? .distantPast) > 3600 {
                                Text(date,format:.dateTime.weekday().day().month().hour().minute())
                                    .font(.caption).foregroundStyle(.secondary).padding(.vertical,6)
                            }
                            Bubble(client:client,row:row,group:group)
                        }.id(row.id)
                    }
                }.padding(16)
            }
            .defaultScrollAnchor(.bottom)
            .onChange(of:items.last?.id) { _,id in
                if let id { proxy.scrollTo(id,anchor:.bottom) }
            }
        }
    }
}
private struct Bubble: View {
    let client: Client
    let row: Item
    let group: Bool
    private var sent: Bool { row.outgoing == true }
    var body: some View {
        VStack(alignment:sent ? .trailing : .leading,spacing:3) {
            if group && !sent, let sender = row.title { Text(sender).font(.caption).foregroundStyle(.secondary) }
            VStack(alignment:.leading,spacing:5) {
                if let text = row.text,!text.isEmpty { Text(text).textSelection(.enabled).fixedSize(horizontal:false,vertical:true) }
                ForEach(row.parts ?? []) { part in
                    Button(part.mime,systemImage:"arrow.down.circle") {
                        let ext = UTType(mimeType:part.mime)?.preferredFilenameExtension ?? "bin"
                        let dest = client.downloads.appending(path:"MMS-\(UUID()).\(ext)")
                        client.send("part",["key":part.id,"text":dest.path])
                    }.buttonStyle(.plain)
                }
            }
            .padding(.horizontal,13).padding(.vertical,8)
            .foregroundStyle(sent ? Color.white : Color.primary)
            .background(sent ? Color.accentColor : Color.secondary.opacity(0.15),in:.rect(cornerRadius:16))
            if let date = row.timestamp { Text(date,style:.time).font(.caption2).foregroundStyle(.secondary) }
        }
        .frame(maxWidth:460,alignment:sent ? .trailing : .leading)
        .padding(sent ? .leading : .trailing,40)
        .frame(maxWidth:.infinity,alignment:sent ? .trailing : .leading)
    }
}
private struct Composer: View {
    @Bindable var inbox: Inbox
    let key: String
    let appChat,enabled: Bool
    let send: () -> Void
    private var draft: Draft { inbox.drafts[key] ?? Draft() }
    var body: some View {
        VStack(alignment:.leading) {
            if let attachment = draft.attachment {
                Button(attachment.lastPathComponent,systemImage:"xmark.circle") { inbox.drafts[key]?.attachment = nil }
            }
            HStack(alignment:.bottom,spacing:8) {
                if !appChat {
                    Button("Attach Image",systemImage:"plus.circle.fill") {
                        let panel = NSOpenPanel()
                        panel.allowedContentTypes = [.jpeg,.png]
                        if panel.runModal() == .OK { inbox.drafts[key,default:Draft()].attachment = panel.url }
                    }.disabled(!enabled).foregroundStyle(.secondary)
                }
                TextField("Message",text:Binding(get:{ draft.text },set:{ inbox.drafts[key,default:Draft()].text = $0 }),axis:.vertical)
                    .lineLimit(1...6).textFieldStyle(.plain).padding(.horizontal,11).padding(.vertical,8)
                    .background(.background,in:.rect(cornerRadius:17))
                    .overlay(RoundedRectangle(cornerRadius:17).stroke(.quaternary))
                    .onKeyPress(keys:[.return], phases:.down) { press in
                        guard press.modifiers.isEmpty,enabled,!draft.empty,draft.sending == nil else { return .ignored }
                        send(); return .handled
                    }
                if draft.sending != nil { ProgressView().controlSize(.small) }
                else {
                    Button("Send",systemImage:"arrow.up.circle.fill",action:send)
                        .foregroundStyle(Color.accentColor).disabled(!enabled || draft.empty)
                }
            }.buttonStyle(.plain).labelStyle(.iconOnly).imageScale(.large)
        }.padding(12).disabled(draft.sending != nil)
    }
}

private struct NumberActions: View {
    let client: Client
    let device: Device
    let number, name: String
    var body: some View {
        if device.can("calls.dial") {
            Button("Call via Android",systemImage:"phone") {
                client.send("dial",["peer":device.id,"text":number])
            }.labelStyle(.iconOnly).help("Call via Android")
        }
        Menu {
            if let url = URL(string:"sms:\(number)"),NSWorkspace.shared.urlForApplication(toOpen:url) != nil {
                Link("Open in Messages",destination:url)
            }
            if let url = URL(string:"tel:\(number)"),NSWorkspace.shared.urlForApplication(toOpen:url) != nil {
                Link("Call on Mac",destination:url)
            }
            Button("Add to Contacts…",action:addContact)
            Button("Copy Number") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(number,forType:.string)
            }
        } label: { Label("More",systemImage:"ellipsis.circle") }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).labelStyle(.iconOnly).fixedSize()
    }
    private func addContact() {
        let contact = CNMutableContact()
        contact.givenName = name
        contact.phoneNumbers = [CNLabeledValue(label:CNLabelPhoneNumberMobile,value:CNPhoneNumber(stringValue:number))]
        do {
            let data = try CNContactVCardSerialization.data(with:[contact])
            let folder = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
            try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            let file = folder.appending(path:"Contact.vcf")
            try data.write(to:file,options:.atomic)
            guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier:"com.apple.AddressBook") else {
                try? FileManager.default.removeItem(at:folder)
                return
            }
            NSWorkspace.shared.open([file],withApplicationAt:app,configuration:.init()) { _,error in
                Task { @MainActor in
                    if let error { client.error = error.localizedDescription }
                    try? await Task.sleep(for:.seconds(60))
                    try? FileManager.default.removeItem(at:folder)
                }
            }
        } catch { client.error = error.localizedDescription }
    }
}
private struct PersonView: View {
    let client: Client
    let device: Device
    let item: Item
    let compose: (String,String) -> Void
    private var numbers: [String] {
        var seen = Set<String>()
        return (item.addresses ?? [item.subtitle ?? ""]).compactMap(PhoneNumber.normalized).filter { seen.insert($0).inserted }
    }
    var body: some View {
        ScrollView {
            VStack(spacing:12) {
                Avatar(item:item,size:78)
                Text(item.displayName).font(.title2.weight(.semibold)).textSelection(.enabled)
                if let date = item.timestamp {
                    Text(LocalizedStringKey(item.text ?? "")).foregroundStyle(item.text == "missed" ? Color.red : .secondary)
                    Text(date,format:.dateTime.month().day().hour().minute()).foregroundStyle(.secondary)
                    if let duration = item.duration,duration > 0 {
                        Text(Duration.seconds(duration).formatted(.time(pattern:.minuteSecond(padMinuteToLength:1)))).monospacedDigit()
                    }
                }
                ForEach(numbers,id:\.self) { number in
                    Divider()
                    Text(number).textSelection(.enabled)
                    HStack(spacing:12) {
                        if device.can("messages.sms") {
                            Button("Message",systemImage:"message") { compose(number,item.displayName) }
                        }
                        NumberActions(client:client,device:device,number:number,name:item.title ?? "")
                    }
                }
            }.padding(24).frame(maxWidth:.infinity)
        }
    }
}
struct LiveCall: View {
    let client: Client
    let device: Device
    let call: PhoneCall
    var body: some View {
        HStack {
            Button("Call Controls",systemImage:"phone.fill") { CallHub.shared.show(device.id) }
                .labelStyle(.iconOnly).tint(.green)
            VStack(alignment:.leading) {
                Text(call.displayName).bold().lineLimit(1)
                CallStatus(call:call).font(.caption)
            }
            Spacer()
            if call.controllable(on:device) {
                if call.answerable {
                    Button("Answer") { CallHub.shared.perform("answer",peer:device.id,id:call.id) }.tint(.green)
                }
                Button("End Call",systemImage:"phone.down.fill") { CallHub.shared.perform("end",peer:device.id,id:call.id) }
                    .labelStyle(.iconOnly).tint(.red)
            }
        }.buttonStyle(.borderedProminent).padding(12)
    }
}
private struct DialPad: View {
    let client: Client
    let peer: String
    @Environment(\.dismiss) private var dismiss
    @State private var number = ""
    var body: some View {
        VStack(spacing:14) {
            TextField("Phone number",text:$number).font(.title2.monospacedDigit()).multilineTextAlignment(.center)
                .textFieldStyle(.plain)
            LazyVGrid(columns:Array(repeating:GridItem(.fixed(60)),count:3),spacing:10) {
                ForEach(["1","2","3","4","5","6","7","8","9","+","0","⌫"],id:\.self) { digit in
                    Button {
                        if digit == "⌫" { if !number.isEmpty { number.removeLast() } }
                        else { number.append(digit) }
                    } label: {
                        Text(digit).font(.title2).frame(width:50,height:50).background(.quaternary,in:Circle())
                    }.buttonStyle(.plain)
                }
            }
            HStack {
                Button("Cancel",role:.cancel) { dismiss() }
                Button("Call",systemImage:"phone.fill") {
                    if let value = PhoneNumber.normalized(number) {
                        client.send("dial",["peer":peer,"text":value])
                        dismiss()
                    }
                }.buttonStyle(.borderedProminent).tint(.green)
                    .disabled(PhoneNumber.normalized(number) == nil || client.device?.id != peer || client.device?.can("calls.dial") != true)
            }
        }.padding(24).frame(width:290)
    }
}
