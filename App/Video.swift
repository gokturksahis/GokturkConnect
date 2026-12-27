import AVFoundation
import VideoToolbox
import AppKit

struct StreamID: Hashable, Codable {
    var peer: String
    var session: UInt32
    var package: String
    var title: String
}

// The lock only protects routing. All parser, format and audio state belongs
// to the stream's serial queue; UIKit/AppKit never waits for a frame.
final class Routes: @unchecked Sendable {
    static let shared = Routes()
    private let lock = NSLock()
    private var pipes = [String:VideoPipe]()
    func set(_ id: StreamID, _ pipe: VideoPipe?) {
        lock.withLock { pipes["\(id.peer):\(id.session)"] = pipe }
    }
    func install() {
        gc_frames { peer, session, kind, arg, bytes, count in
            if kind >= 7 {
                PhoneRecording.shared.accept(String(cString:peer),kind,arg,Data(bytes:bytes,count:Int(count)))
                return
            }
            if kind == 6 {
                let png = String(cString:peer) == "image/png"
                let data = Data(bytes:bytes,count:Int(count))
                Task { @MainActor in
                    let item = NSPasteboardItem()
                    item.setData(Data(),forType:.init("local.gokturkconnect.received"))
                    item.setData(data,forType:png ? .png : .init("public.jpeg"))
                    if arg != 0 { item.setData(Data(),forType:.init("org.nspasteboard.TransientType")) }
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.writeObjects([item])
                }
                return
            }
            let routes = Routes.shared
            let key = "\(String(cString:peer)):\(session)"
            let pipe = routes.lock.withLock { routes.pipes[key] }
            pipe?.submit(kind,arg,Data(bytes:bytes,count:Int(count)))
        }
    }
}

enum AnnexB {
    static func units(_ data: Data) -> [Data] {
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            var result = [Data]()
            var zeros = 0
            var start: Int?
            for i in raw.indices {
                if raw[i] == 0 { zeros += 1; continue }
                if raw[i] == 1 && zeros >= 2 {
                    if let start, start < i - zeros { result.append(Data(raw[start..<(i-zeros)])) }
                    start = i + 1
                }
                zeros = 0
            }
            if let start, start < raw.count { result.append(Data(raw[start...])) }
            return result
        }
    }
}

final class VideoPipe: @unchecked Sendable {
    private let queue = DispatchQueue(label:"GokturkConnect.decode",qos:.userInteractive)
    private let slots = DispatchSemaphore(value:6)
    private let renderer: AVSampleBufferVideoRenderer
    private let camera: CameraOutput?
    private let sizeChanged: (@MainActor @Sendable (CGSize) -> Void)?
    private let id: StreamID
    private var format: CMVideoFormatDescription?
    private var sets = [Int:Data]()
    private var hevc = false
    private var audio: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var soundFormat: AVAudioFormat?
    private let soundSlots = DispatchSemaphore(value:8)
    private var waiting = false
    private let geometry = NSLock()
    private var dimensions = CGSize.zero
    var videoSize: CGSize { geometry.withLock { dimensions } }

    init(_ renderer: AVSampleBufferVideoRenderer, id: StreamID,camera: CameraOutput? = nil,
         sizeChanged: (@MainActor @Sendable (CGSize) -> Void)? = nil) {
        self.renderer = renderer
        self.camera = camera
        self.sizeChanged = sizeChanged
        self.id = id
    }
    func submit(_ kind: UInt32,_ arg: UInt32,_ data: Data) {
        let packet = kind == 1 || kind == 4
        if packet && slots.wait(timeout:.now()) != .success {
            if kind == 1 { queue.async { self.recover() } }
            return
        }
        queue.async { [self] in
            defer { if packet { slots.signal() } }
            switch kind {
            case 0:
                hevc = String(decoding:data,as:UTF8.self) == "h265"
                sets.removeAll()
                format = nil
                renderer.flush()
            case 1: video(data,key:arg != 0)
            case 2: renderer.flush()
            case 3: if let channels = data.first { startSound(arg,channels) }
            case 4: play(data)
            case 5: audio?.stop(); audio = nil; player = nil
            default: break
            }
        }
    }
    private func recover() {
        guard !waiting else { return }
        waiting = true
        renderer.flush()
        Task { @MainActor [id] in Client.shared.send(id.session == .max ? "webcamKeyframe":"keyframe",["peer":id.peer,"session":id.session]) }
    }
    private func video(_ data: Data,key: Bool) {
        if key { waiting = false }
        var frame = Data()
        for nal in AnnexB.units(data) {
            guard let first = nal.first else { continue }
            let type = Int(hevc ? (first >> 1) & 63 : first & 31)
            if hevc ? (32...34).contains(type) : (7...8).contains(type) {
                if sets[type] != nal { sets[type] = nal; format = nil }
                continue
            }
            var length = UInt32(nal.count).bigEndian
            withUnsafeBytes(of:&length) { frame.append(contentsOf:$0) }
            frame.append(nal)
        }
        guard !frame.isEmpty, !waiting else { return }
        if format == nil { makeFormat() }
        guard let format, camera != nil || renderer.isReadyForMoreMediaData else { recover(); return }
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator:nil,memoryBlock:nil,blockLength:frame.count,
            blockAllocator:nil,customBlockSource:nil,offsetToData:0,dataLength:frame.count,flags:0,
            blockBufferOut:&block) == noErr, let block else { return }
        let copied = frame.withUnsafeBytes { raw in
            CMBlockBufferReplaceDataBytes(with:raw.baseAddress!,blockBuffer:block,offsetIntoDestination:0,dataLength:raw.count)
        }
        var sample: CMSampleBuffer?
        var size = frame.count
        var time = CMSampleTimingInfo(duration:.invalid,presentationTimeStamp:CMClockGetTime(CMClockGetHostTimeClock()),decodeTimeStamp:.invalid)
        guard copied == noErr, CMSampleBufferCreateReady(allocator:nil,dataBuffer:block,formatDescription:format,
            sampleCount:1,sampleTimingEntryCount:1,sampleTimingArray:&time,sampleSizeEntryCount:1,
            sampleSizeArray:&size,sampleBufferOut:&sample) == noErr, let sample else { return }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample,createIfNecessary:true) {
            let dictionary = unsafeBitCast(CFArrayGetValueAtIndex(attachments,0),to:CFMutableDictionary.self)
            CFDictionarySetValue(dictionary,Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                                 Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        if let camera {
            if !camera.decode(sample) { recover() }
        } else { renderer.enqueue(sample) }
    }
    private func makeFormat() {
        let keys = hevc ? [32,33,34] : [7,8]
        let buffers = keys.compactMap { sets[$0] as NSData? }
        guard buffers.count == keys.count else { return }
        withExtendedLifetime(buffers) {
            let pointers = buffers.map { $0.bytes.assumingMemoryBound(to:UInt8.self) }
            let sizes = buffers.map(\.length)
            if hevc {
                CMVideoFormatDescriptionCreateFromHEVCParameterSets(allocator:nil,parameterSetCount:3,
                    parameterSetPointers:pointers,parameterSetSizes:sizes,nalUnitHeaderLength:4,extensions:nil,formatDescriptionOut:&format)
            } else {
                CMVideoFormatDescriptionCreateFromH264ParameterSets(allocator:nil,parameterSetCount:2,
                    parameterSetPointers:pointers,parameterSetSizes:sizes,nalUnitHeaderLength:4,formatDescriptionOut:&format)
            }
        }
        if let format {
            let size = CMVideoFormatDescriptionGetPresentationDimensions(format,usePixelAspectRatio:true,useCleanAperture:true)
            let changed = geometry.withLock {
                guard dimensions != size else { return false }
                dimensions = size
                return true
            }
            if changed,let sizeChanged { Task { @MainActor in sizeChanged(size) } }
        }
    }
    private func startSound(_ rate: UInt32,_ channels: UInt8) {
        audio?.stop()
        guard (8000...192000).contains(rate), (1...2).contains(channels),
              let fmt = AVAudioFormat(standardFormatWithSampleRate:Double(rate),channels:UInt32(channels)) else { return }
        let engine = AVAudioEngine()
        let node = AVAudioPlayerNode()
        engine.attach(node)
        engine.connect(node,to:engine.mainMixerNode,format:fmt)
        do { try engine.start() } catch { return }
        node.play()
        audio = engine
        player = node
        soundFormat = fmt
    }
    private func play(_ data: Data) {
        guard let fmt = soundFormat, let player else { return }
        let channels = Int(fmt.channelCount)
        let frames = data.count / (2 * channels)
        guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat:fmt,frameCapacity:UInt32(frames)),
              let out = buffer.floatChannelData, soundSlots.wait(timeout:.now()) == .success else { return }
        buffer.frameLength = UInt32(frames)
        data.withUnsafeBytes { raw in
            for i in 0..<frames {
                for c in 0..<channels {
                    let value = raw.loadUnaligned(fromByteOffset:2*(i*channels+c),as:Int16.self)
                    out[c][i] = Float(value) / 32768
                }
            }
        }
        player.scheduleBuffer(buffer,completionCallbackType:.dataPlayedBack) { [soundSlots] _ in soundSlots.signal() }
    }
}
