import Foundation
import Observation

extension Item {
    var displayName: String {
        for value in [title, subtitle, number] {
            if let value, !value.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty { return value }
        }
        return String(localized:"Unknown caller")
    }
    var conversationID: String { lines == nil ? "text:\(id)" : "app:\(thread ?? id)" }
    var timestamp: Date? { date.map { Date(timeIntervalSince1970:Double($0)/1000) } }
    var replyAction: Action? { actions?.first { $0.reply == true } }
}

enum PhoneNumber {
    // Restrict external handoffs to numbers, never URL syntax or dialer commands.
    static func normalized(_ value: String) -> String? {
        let number = value.filter { !" ()-.\u{00a0}".contains($0) }
        let digits = number.hasPrefix("+") ? number.dropFirst() : number[...]
        guard (1...20).contains(digits.count), digits.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return number
    }
}

struct Draft {
    var text = ""
    var attachment: URL?
    var sending: String?
    var empty: Bool { text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && attachment == nil }
}

/// A separate request slot for each list keeps a thread refresh from
/// replacing the conversation under the user's cursor.
@MainActor @Observable final class Inbox {
    static let permissions = ["messages.sms","notifications.mirror","calls.log","contacts.read"]
    private(set) var rows: [String:[Item]] = [:]
    private(set) var pending: [String:String] = [:]
    private(set) var messageThread = ""
    private(set) var appThread = ""
    private var requestedNotice: String?
    private(set) var chats = [Item]()
    private var appChats = [Item]()
    private var sentTo: String?
    var drafts = [String:Draft]()
    var selection: String?
    var newNumber = ""
    var newName = ""

    func disconnected() {
        pending.removeAll()
        for key in drafts.keys { drafts[key]?.sending = nil }
        rows.removeAll()
        appChats = []
        chats = []
        requestedNotice = nil
        sentTo = nil
        messageThread = ""
        appThread = ""
    }

    func load(_ op: String, value: String = "", client: Client) {
        let id = begin(op,value:value)
        client.send(op,["request":id,"inbox":id,"text":value])
    }
    func begin(_ op: String, value: String = "") -> String {
        let id = UUID().uuidString
        pending[op] = id
        if op == "messages",value != messageThread {
            rows[op] = nil
            messageThread = value
        }
        if op == "chatMessages",value != appThread {
            rows[op] = nil
            appThread = value
        }
        return id
    }
    func openNotice(_ item: Item) {
        requestedNotice = item.id
        selection = item.conversationID
        resolveNotice()
    }
    private func resolveNotice() {
        guard let requestedNotice,
              let thread = rows["chatThreads"]?.first(where:{$0.noticeKey == requestedNotice && $0.active == true}) else { return }
        selection = thread.conversationID
        self.requestedNotice = nil
    }
    func markRead(_ item: Item,client: Client) {
        guard item.stored == true, (item.unread ?? 0) > 0, selection == item.conversationID,
              let index = rows["chatThreads"]?.firstIndex(where:{$0.id == item.id}) else { return }
        rows["chatThreads"]?[index].unread = 0
        merge()
        client.send("chatRead",["key":item.id])
    }
    func updateApps(_ notices: [Item]) {
        appChats = notices.filter { $0.lines != nil }
        merge()
    }
    private func merge() {
        var seen = Set<String>()
        let stored = rows["chatThreads"] ?? []
        let keys = Set(stored.filter { $0.active == true }.compactMap(\.noticeKey))
        let live = appChats.filter { !keys.contains($0.id) }
        chats = ((rows["threads"] ?? []) + stored + live)
            .sorted { ($0.date ?? 0) > ($1.date ?? 0) }
            .filter { seen.insert($0.conversationID).inserted }
    }
    @discardableResult func receive(_ event: Event) -> Bool {
        guard let op = event.title, let token = event.request else { return false }
        if event.type == "receipt", let key = drafts.first(where:{$0.value.sending == token})?.key {
            if event.text == nil {
                if key.hasPrefix("new:") && selection == "new" {
                    sentTo = String(key.dropFirst(4))
                }
                drafts[key] = nil
            }
            else { drafts[key]?.sending = nil }
            return op == "sms" && event.text == nil
        }
        guard pending[op] == token else { return false }
        pending[op] = nil
        guard event.type == "rows" else { return false }
        let items = event.items ?? []
        rows[op] = ["messages","chatMessages"].contains(op) ? items.sorted { ($0.date ?? 0) < ($1.date ?? 0) } : items
        if op == "chatThreads" {
            merge()
            resolveNotice()
        }
        if op == "threads" {
            merge()
            if let sentTo,selection == "new",PhoneNumber.normalized(newNumber) == sentTo,
               let existing = directChat(sentTo) {
                selection = existing.conversationID
                self.sentTo = nil
            }
        }
        return false
    }
    func directChat(_ number: String) -> Item? {
        chats.first {
            $0.addresses?.count == 1 && PhoneNumber.normalized($0.addresses?.first ?? "") == number
        }
    }
    func send(_ key: String, item: Item?, addresses: [String], client: Client) {
        guard let draft = drafts[key], !draft.empty, draft.sending == nil else { return }
        let token = UUID().uuidString
        if let item, item.lines != nil {
            guard client.device?.can("notifications.reply") == true else { return }
            if item.stored == true {
                guard item.replyable == true else { return }
                drafts[key]?.sending = token
                client.send("chatReply",["inbox":token,"key":item.id,"text":draft.text])
            } else if let action = item.replyAction {
                drafts[key]?.sending = token
                client.send("action",["inbox":token,"key":item.id,"action":action.id,"text":draft.text])
            }
        } else {
            guard client.device?.can("messages.sms") == true,!addresses.isEmpty,
                  addresses.allSatisfy({ !$0.isEmpty }),
                  addresses.count == 1 || client.device?.can("sms.group") == true else { return }
            drafts[key]?.sending = token
            client.send("sms",["inbox":token,"addresses":addresses,"text":draft.text,
                               "key":draft.attachment?.path ?? ""])
        }
    }
}
