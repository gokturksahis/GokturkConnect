import AppKit
import AVFoundation

struct RemoteEvent: Decodable {
    let type: String
    let button, action, text, key: String?
    let dx, dy, x, y: CGFloat?
    let on: Bool?
    let mods: [String]?

    @MainActor private static var drag: CGMouseButton?
    @MainActor static func release() {
        guard let drag else { return }
        let kind: CGEventType = drag == .left ? .leftMouseUp : drag == .right ? .rightMouseUp : .otherMouseUp
        CGEvent(mouseEventSource:nil,mouseType:kind,mouseCursorPosition:CGEvent(source:nil)?.location ?? .zero,
                mouseButton:drag)?.post(tap:.cghidEventTap)
        Self.drag = nil
    }
    @MainActor func post() {
        guard let point = CGEvent(source:nil)?.location else { return }
        func mouse(_ type: CGEventType,_ pos: CGPoint,_ button: CGMouseButton) {
            CGEvent(mouseEventSource:nil,mouseType:type,mouseCursorPosition:pos,mouseButton:button)?.post(tap:.cghidEventTap)
        }
        switch type {
        case "move":
            let event: CGEventType = switch Self.drag {
            case .left: .leftMouseDragged
            case .right: .rightMouseDragged
            case .center: .otherMouseDragged
            default: .mouseMoved
            }
            mouse(event,CGPoint(x:point.x+(dx ?? 0),y:point.y+(dy ?? 0)),Self.drag ?? .left)
        case "button":
            let b: CGMouseButton = button == "right" ? .right : button == "middle" ? .center : .left
            if action != "up" {
                Self.release()
                mouse(b == .left ? .leftMouseDown : b == .right ? .rightMouseDown : .otherMouseDown,point,b)
                Self.drag = b
            }
            if action != "down" { Self.release() }
        case "scroll":
            CGEvent(scrollWheelEvent2Source:nil,units:.pixel,wheelCount:2,
                    wheel1:Int32(clamping:Int(min(5000,max(-5000,(dy ?? 0)*32)))),
                    wheel2:Int32(clamping:Int(min(5000,max(-5000,(dx ?? 0)*32)))),wheel3:0)?.post(tap:.cghidEventTap)
        case "laser":
            if on == true {
                let size = CGDisplayBounds(CGMainDisplayID()).size
                mouse(.mouseMoved,CGPoint(x:size.width*(x ?? 0),y:size.height*(y ?? 0)),.left)
            }
        case "slide","key","text":
            let slides = ["next":"right","previous":"left","start":"f5","stop":"escape","black":"b"]
            let keys: [String:CGKeyCode] = ["left":123,"right":124,"down":125,"up":126,"enter":36,
                "escape":53,"backspace":51,"delete":117,"space":49,"tab":48,"f5":96,"home":115,"end":119,
                "pageup":116,"pagedown":121,"a":0,"c":8,"v":9,"x":7,"b":11,"z":6,"y":16,"s":1,"f":3,"w":13]
            let name = type == "slide" ? slides[action ?? ""] : key
            guard let code = type == "text" ? 0 : keys[name ?? ""] else { return }
            var flags: CGEventFlags = []
            for mod in mods ?? [] {
                if mod == "ctrl" || mod == "win" { flags.insert(.maskCommand) }
                if mod == "alt" { flags.insert(.maskAlternate) }
                if mod == "shift" { flags.insert(.maskShift) }
            }
            for down in [true,false] {
                guard let event = CGEvent(keyboardEventSource:nil,virtualKey:code,keyDown:down) else { continue }
                event.flags = flags
                if let text, type == "text" {
                    let utf16 = Array(text.utf16)
                    event.keyboardSetUnicodeString(stringLength:utf16.count,unicodeString:utf16)
                }
                event.post(tap:.cghidEventTap)
            }
        default: break
        }
    }
}

// The phone sends interleaved little-endian PCM after approving mic.start.
// Files and AVAudioFile instances are confined to the writer queue.
final class PhoneRecording: @unchecked Sendable {
    static let shared = PhoneRecording()
    private let queue = DispatchQueue(label:"GokturkConnect.microphone")
    private var files = [String:AVAudioFile]()
    private let slots = DispatchSemaphore(value:48)
    func accept(_ peer: String,_ kind: UInt32,_ rate: UInt32,_ data: Data) {
        if kind == 8 && slots.wait(timeout:.now()) != .success { return }
        queue.async { [self] in
            defer { if kind == 8 { slots.signal() } }
            do {
                if kind == 9 { files[peer] = nil; return }
                if kind == 7 {
                    guard let channels = data.first,(1...2).contains(channels),
                          let format = AVAudioFormat(commonFormat:.pcmFormatInt16,sampleRate:Double(rate),
                                                     channels:UInt32(channels),interleaved:true) else { return }
                    let url = URL.downloadsDirectory.appending(path:"GokturkConnect/Mic-\(UUID()).caf")
                    files[peer] = try AVAudioFile(forWriting:url,settings:format.settings,commonFormat:.pcmFormatInt16,interleaved:true)
                    return
                }
                guard let file = files[peer] else { return }
                let size = 2 * Int(file.processingFormat.channelCount)
                guard !data.isEmpty, data.count % size == 0,
                      let pcm = AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity:UInt32(data.count/size)),
                      let target = pcm.int16ChannelData?[0] else { return }
                pcm.frameLength = pcm.frameCapacity
                data.copyBytes(to:UnsafeMutableRawBufferPointer(start:target,count:data.count))
                try file.write(from:pcm)
            } catch {
                files[peer] = nil
                Task { @MainActor in
                    Client.shared.send("mic",["peer":peer,"on":false])
                    Client.shared.error = error.localizedDescription
                }
            }
        }
    }
}
