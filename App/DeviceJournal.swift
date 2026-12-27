import SwiftUI

private enum ActivityKind: String, CaseIterable, Identifiable {
    case all = "", message, file, photo, clip, link, session, recording
    var id: Self { self }
    var title: LocalizedStringKey {
        switch self {
        case .all: "All"
        case .message: "Device Chat"
        case .file: "Files"
        case .photo: "Photos"
        case .clip: "Clipboard"
        case .link: "Links"
        case .session: "Screen Mirroring"
        case .recording: "Recordings"
        }
    }
    var symbol: String {
        switch self {
        case .all: "clock"
        case .message: "bubble.left"
        case .file: "doc"
        case .photo: "photo"
        case .clip: "clipboard"
        case .link: "link"
        case .session: "rectangle.on.rectangle"
        case .recording: "waveform"
        }
    }
}

struct DeviceJournal: View {
    let client: Client
    let device: Device
    @Bindable var state: Activity
    let chat: Bool
    @Environment(\.controlActiveState) private var windowState
    @State private var query = ""
    @State private var kind = ActivityKind.all
    @State private var offset = 0
    @State private var deleting: String?
    @State private var loaded = false
    private var currentPage: Bool { offset == 0 && query.isEmpty }

    var body: some View {
        VStack(spacing:0) {
            HStack {
                Label(device.name,systemImage:"iphone").font(.headline).lineLimit(1)
                Spacer()
                if !chat {
                    Picker("Filter",selection:$kind) {
                        ForEach(ActivityKind.allCases) { kind in Text(kind.title).tag(kind) }
                    }.labelsHidden().fixedSize()
                }
                if state.hasOlderItems || offset > 0 {
                    Button("Older") { offset += 50 }.disabled(!state.hasOlderItems)
                    Button("Newer") { offset = max(0,offset - 50) }.disabled(offset == 0)
                }
            }.padding(14)
            Divider()
            if !loaded || state.journalRequest != nil && state.journalItems.isEmpty {
                ProgressView().frame(maxWidth:.infinity,maxHeight:.infinity)
            } else if chat {
                chatList
            } else {
                List {
                    ForEach(state.journalItems) { item in
                        JournalRow(client:client,item:item)
                    }
                    if kind == .all && currentPage && !state.timeline.isEmpty {
                        Section("This session") {
                            ForEach(state.timeline) { entry in
                                LabeledContent(entry.title) { Text(entry.date,style:.time) }
                            }
                        }
                    }
                }.overlay {
                    if state.journalItems.isEmpty && (kind != .all || !currentPage || state.timeline.isEmpty) {
                        Text(query.isEmpty ? "No activity yet." : "No results").foregroundStyle(.secondary)
                    }
                }
            }
            if chat {
                Divider()
                NoteComposer(client:client,device:device,state:state) {
                    query = ""
                    offset = 0
                }
            }
        }
        .searchable(text:$query,placement:.toolbar,prompt:"Search")
        .onAppear { fetch(reset:true) }
        .onChange(of:kind) { fetch(reset:true) }
        .onChange(of:offset) { fetch() }
        .task(id:query) {
            do { try await Task.sleep(for:.milliseconds(250)) } catch { return }
            if query != lastQuery { fetch(reset:true) }
        }
        .onChange(of:client.journalRevision) { fetch() }
        .onChange(of:windowState) { markSeen() }
        .onChange(of:state.journalRequest) { markSeen() }
        .confirmationDialog("Delete this message on both devices?",isPresented:Binding(
            get:{deleting != nil},set:{if !$0 { deleting = nil }})) {
            Button("Delete",role:.destructive) {
                guard let deleting else { return }
                state.notePending = true
                client.send("deleteNote",["peer":device.id,"key":deleting])
            }
        }
    }

    @State private var lastQuery = ""
    private func fetch(reset: Bool = false) {
        if reset { offset = 0; state.journalItems = []; state.hasOlderItems = false }
        lastQuery = query
        let token = UUID().uuidString
        state.journalRequest = token
        loaded = true
        client.send("journal",["peer":device.id,"request":token,"text":query,
                               "key":chat ? "message":kind.rawValue,"offset":offset])
    }
    private func markSeen() {
        if chat && currentPage && windowState == .key && state.journalRequest == nil { state.unreadNotes = 0 }
    }
    private var chatList: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(spacing:10) {
                    ForEach(state.journalItems.reversed()) { item in
                        NoteBubble(item:item)
                            .contextMenu {
                                Button("Copy") {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(item.text ?? "",forType:.string)
                                }
                                if let note = item.thread,!state.notePending {
                                    if item.outgoing == true && state.noteDraft.isEmpty {
                                        Button("Edit") {
                                            state.editingNote = note
                                            state.noteDraft = item.text ?? ""
                                        }
                                    }
                                    if state.editingNote != note {
                                        Button("Delete",role:.destructive) { deleting = note }
                                    }
                                }
                            }
                    }
                }.padding()
            }
            .defaultScrollAnchor(.bottom)
            .onChange(of:state.journalItems.first?.id) { _,id in
                if let id { reader.scrollTo(id,anchor:.bottom) }
            }
            .overlay {
                if state.journalItems.isEmpty {
                    ContentUnavailableView {
                        Label(query.isEmpty ? "Device Chat":"No results",systemImage:"bubble.left.and.bubble.right")
                    } description: {
                        if query.isEmpty { Text("Send notes directly between this Mac and your phone using NectarLink.") }
                    }
                }
            }
        }
    }
}

private struct NoteBubble: View {
    let item: Item
    var body: some View {
        let sent = item.outgoing == true
        HStack {
            if sent { Spacer(minLength:52) }
            VStack(alignment:sent ? .trailing:.leading,spacing:4) {
                Text(item.text ?? "").textSelection(.enabled).padding(.horizontal,14).padding(.vertical,9)
                    .background(sent ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.12),in:.rect(cornerRadius:16))
                if let date = item.timestamp {
                    Text(date,format:.dateTime.day().month().hour().minute()).font(.caption2).foregroundStyle(.secondary)
                }
            }
            if !sent { Spacer(minLength:52) }
        }
    }
}

private struct NoteComposer: View {
    let client: Client
    let device: Device
    @Bindable var state: Activity
    let returnToLatest: () -> Void
    private var valid: Bool {
        !state.notePending && state.noteDraft.unicodeScalars.count <= 8192 &&
            !state.noteDraft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
    }
    var body: some View {
        VStack(alignment:.leading) {
            if state.editingNote != nil {
                HStack {
                    Text("Edit Message").font(.headline)
                    Spacer()
                    Button("Cancel") { state.editingNote = nil; state.noteDraft = "" }
                }
            }
            HStack {
                if device.can("files.send") {
                    Button("Send Files",systemImage:"paperclip",action:client.pickFiles).labelStyle(.iconOnly)
                }
                TextField("Message",text:$state.noteDraft,axis:.vertical)
                    .lineLimit(1...6).textFieldStyle(.roundedBorder)
                    .onKeyPress(keys:[.return]) {
                        guard $0.modifiers.isEmpty else { return .ignored }
                        send()
                        return .handled
                    }
                if state.noteDraft.unicodeScalars.count > 8192 {
                    Text("\(state.noteDraft.unicodeScalars.count) / 8192").foregroundStyle(.red)
                }
                Button(state.editingNote == nil ? "Send":"Save",systemImage:"arrow.up.circle.fill",action:send)
                    .disabled(!valid).buttonStyle(.borderedProminent)
            }
        }.padding(14).disabled(state.notePending)
    }
    private func send() {
        guard valid else { return }
        state.notePending = true
        if state.editingNote == nil { returnToLatest() }
        client.send(state.editingNote == nil ? "note":"editNote",
                    ["peer":device.id,"key":state.editingNote ?? "","text":state.noteDraft])
    }
}

private struct JournalRow: View {
    let client: Client
    let item: Item
    var body: some View {
        let kind = ActivityKind(rawValue:item.state ?? "") ?? .all
        HStack(spacing:12) {
            Image(systemName:kind.symbol).font(.title2).foregroundStyle(.tint).frame(width:30)
            VStack(alignment:.leading,spacing:4) {
                HStack {
                    Label(kind.title,systemImage:item.outgoing == true ? "arrow.up.right":"arrow.down.left")
                    Spacer()
                    if let date = item.timestamp { Text(date,format:.dateTime.day().month().year().hour().minute()) }
                }.font(.caption).foregroundStyle(.secondary)
                Text(kind == .message ? item.text ?? "" : item.title ?? "").lineLimit(3).textSelection(.enabled)
            }
            if kind == .clip,let ref = item.clipID {
                Button("Copy") { client.send("restore",["key":ref]) }
            }
        }.padding(.vertical,6)
    }
}
