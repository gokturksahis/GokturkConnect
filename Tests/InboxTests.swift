import Foundation
import AppKit

@MainActor func testInbox() throws {
    let inbox = Inbox()
    precondition(Client.canSync([.string]))
    precondition(!Client.canSync([.string,.init("org.nspasteboard.ConcealedType")]))
    precondition(!Client.canSync([.png,.init("local.gokturkconnect.received")]))
    precondition(!Client.canSync([.string,.fileURL]))
    print("PASS: clipboard privacy and phone echo filtering")
    let device = Device(id:"phone",name:"Phone",status:"Connected",model:nil,online:true,reconnect:true,
                        features:["calls.alerts","calls.control"],reasons:[:],toggles:[:])
    func call(_ values: [String:Any]) throws -> PhoneCall {
        try JSONDecoder().decode(PhoneCall.self,from:JSONSerialization.data(withJSONObject:values))
    }
    let ringing = try call(["id":"1","state":"ringing","incoming":true,"photo":"AQID"])
    let active = try call(["id":"1","state":"active","incoming":true,
        "controls":["muted":false,"speaker":true,"held":false,"can_hold":false]]).merging(ringing)
    precondition(ringing.shouldNotify && ringing.allows("answer",on:device))
    precondition(active.photo == Data([1,2,3]) && !active.allows("decline",on:device))
    precondition(active.allows("tone",on:device) && !active.allows("hold",on:device))
    let next = try call(["id":"2","state":"ringing","incoming":false]).merging(active)
    precondition(next.photo == nil && !next.shouldNotify && !next.allows("answer",on:device))
    let quiet = try call(["id":"3","state":"ringing","incoming":true,"quiet":true,"app":"Chat"])
    precondition(!quiet.shouldNotify && !quiet.allows("silence",on:device))
    print("PASS: incoming, active, outgoing and quiet call transitions and controls")
    func event(_ fields: [String:Any]) throws -> Event {
        try JSONDecoder().decode(Event.self,from:JSONSerialization.data(withJSONObject:fields))
    }
    let threads = inbox.begin("threads")
    let first = inbox.begin("messages",value:"old")
    let current = inbox.begin("messages",value:"recent")
    let notices = try event(["type":"notifications","items":[
        ["id":"notice-A","thread":"work","date":5,"lines":[["id":"a","text":"old"]]],
        ["id":"notice-B","thread":"work","date":8,"lines":[["id":"b","text":"latest"]]]
    ]])
    inbox.updateApps(notices.items ?? [])
    let archive = Inbox()
    archive.updateApps(notices.items ?? [])
    archive.openNotice(notices.items![1])
    archive.receive(try event(["type":"rows","title":"chatThreads","request":archive.begin("chatThreads"),
                               "items":[["id":"stored","noticeKey":"notice-B","thread":"stable","stored":true,
                                         "active":true,"lines":[],"date":10]]]))
    archive.updateApps([])
    precondition(archive.chats.count == 1 && archive.selection == "app:stable")
    let old = archive.begin("chatMessages",value:"stored")
    let latest = archive.begin("chatMessages",value:"another")
    archive.receive(try event(["type":"rows","title":"chatMessages","request":latest,"items":[["id":"new"]]]))
    archive.receive(try event(["type":"rows","title":"chatMessages","request":old,"items":[["id":"old"]]]))
    precondition(archive.rows["chatMessages"]?.first?.id == "new")
    archive.drafts["app:stable"] = Draft(text:"keep",sending:"interrupted")
    archive.disconnected()
    precondition(archive.chats.isEmpty && archive.drafts["app:stable"]?.text == "keep" && archive.drafts["app:stable"]?.sending == nil)
    print("PASS: stored chat survives notification removal and ignores stale messages")
    inbox.receive(try event(["type":"rows","title":"messages","request":current,
                             "items":[["id":"b","date":2],["id":"a","date":1]]]))
    inbox.receive(try event(["type":"rows","title":"threads","request":threads,
                             "items":[["id":"recent","date":6,"addresses":["+1 (555) 0123"]]]]))
    inbox.receive(try event(["type":"rows","title":"messages","request":first,
                             "items":[["id":"stale"]]]))
    precondition(inbox.rows["messages"]?.map(\.id) == ["a","b"])
    precondition(inbox.chats.map(\.id) == ["notice-B","recent"])
    precondition(inbox.directChat("+15550123")?.id == "recent")
    precondition(PhoneNumber.normalized("tel:123?body=test") == nil)
    precondition(PhoneNumber.normalized("*123#") == nil)
    inbox.drafts["text:old"] = Draft(text:"Keep this draft",sending:"one")
    inbox.drafts["text:recent"] = Draft(text:"Another",sending:"two")
    inbox.receive(try event(["type":"receipt","title":"sms","request":"one","text":"Offline"]))
    inbox.receive(try event(["type":"receipt","title":"sms","request":"two"]))
    precondition(inbox.drafts["text:old"]?.text == "Keep this draft")
    precondition(inbox.drafts["text:old"]?.sending == nil && inbox.drafts["text:recent"] == nil)
    let phone = Activity()
    let otherPhone = Activity()
    let batch = try event(["type":"notifications","items":[
        ["id":"1","package":"app.chat"],["id":"2","package":"app.chat","icon":"AQID"],
        ["id":"3","package":"app.mail"]
    ]]).items!
    let restored = phone.withIcons(batch)
    precondition(restored[0].icon == Data([1,2,3]) && restored[2].icon == nil)
    precondition(phone.withIcons([batch[0]])[0].icon == Data([1,2,3]))
    precondition(otherPhone.withIcons([batch[0]])[0].icon == nil)
    print("PASS: app icon reuse across notification updates, isolated by phone and package")
    print("PASS: combined inbox, request isolation, chronology, handoff validation and draft receipts")
}
