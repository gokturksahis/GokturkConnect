import CoreMediaIO
import VideoToolbox
import Foundation
import IOKit.audio

// Provider callbacks and frame delivery share a single serial queue.
private let queue = DispatchQueue(label:"local.gokturkconnect.camera")
private let interval = CMTime(value:1,timescale:30)

private final class Port: NSObject, CMIOExtensionStreamSource {
    let input: Bool
    unowned let camera: Camera
    var stream: CMIOExtensionStream!
    var index = 0
    var formats: [CMIOExtensionStreamFormat] { camera.formats }

    init(_ camera: Camera, input: Bool, id: String) {
        self.camera = camera
        self.input = input
        super.init()
        stream = CMIOExtensionStream(localizedName:input ? "Phone Input" : "Gokturk Camera",
            streamID:UUID(uuidString:id)!,direction:input ? .sink : .source,clockType:.hostTime,source:self)
    }
    var availableProperties: Set<CMIOExtensionProperty> {
        var keys: Set<CMIOExtensionProperty> = [.streamActiveFormatIndex,.streamFrameDuration]
        if input { keys.formUnion([.streamSinkBufferQueueSize,.streamSinkBuffersRequiredForStartup]) }
        return keys
    }
    func streamProperties(forProperties properties: Set<CMIOExtensionProperty>) throws -> CMIOExtensionStreamProperties {
        let result = CMIOExtensionStreamProperties(dictionary:[:])
        result.activeFormatIndex = index
        result.frameDuration = interval
        if input {
            result.sinkBufferQueueSize = 3
            result.sinkBuffersRequiredForStartup = 1
        }
        return result
    }
    func setStreamProperties(_ properties: CMIOExtensionStreamProperties) throws {
        if let value = properties.activeFormatIndex, formats.indices.contains(value) { index = value }
    }
    func authorizedToStartStream(for client: CMIOExtensionClient) -> Bool {
        !input || (client.signingID == "app.gokturk.connect" && stream.streamingClients.isEmpty)
    }
    func startStream() throws { if input { camera.start() } }
    func stopStream() throws { if input { camera.stop() } }
}

private final class Camera: NSObject, CMIOExtensionProviderSource, CMIOExtensionDeviceSource {
    var provider: CMIOExtensionProvider!
    private var device: CMIOExtensionDevice!
    private var sink: Port!
    private var source: Port!
    private var timer: DispatchSourceTimer?
    private var consuming = false
    private var transfer: VTPixelTransferSession?
    let formats = [720,1080].map { height in
        let desc = try! CMVideoFormatDescription(videoCodecType:.init(rawValue:kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange),
            width:height * 16 / 9,height:height)
        return CMIOExtensionStreamFormat(formatDescription:desc,maxFrameDuration:interval,minFrameDuration:interval,validFrameDurations:nil)
    }
    override init() {
        super.init()
        provider = CMIOExtensionProvider(source:self,clientQueue:queue)
        device = CMIOExtensionDevice(localizedName:"Gokturk Camera",
            deviceID:UUID(uuidString:"6DE06ABD-2DBF-49AD-8899-08CBE497FAE2")!,legacyDeviceID:nil,source:self)
        source = Port(self,input:false,id:"FE780F50-DEAD-44F6-8C51-544FEA574914")
        sink = Port(self,input:true,id:"74788EC5-2720-4EAE-8A25-16C45452D09A")
        try! device.addStream(source.stream)
        try! device.addStream(sink.stream)
        try! provider.addDevice(device)
    }
    var availableProperties: Set<CMIOExtensionProperty> { [.providerManufacturer,.deviceModel,.deviceTransportType] }
    func providerProperties(forProperties properties: Set<CMIOExtensionProperty>) throws -> CMIOExtensionProviderProperties {
        let result = CMIOExtensionProviderProperties(dictionary:[:])
        result.manufacturer = "GokturkConnect"
        return result
    }
    func deviceProperties(forProperties properties: Set<CMIOExtensionProperty>) throws -> CMIOExtensionDeviceProperties {
        let result = CMIOExtensionDeviceProperties(dictionary:[:])
        result.model = "Gokturk Camera"
        result.transportType = kIOAudioDeviceTransportTypeVirtual
        return result
    }
    func setProviderProperties(_ properties: CMIOExtensionProviderProperties) throws {}
    func setDeviceProperties(_ properties: CMIOExtensionDeviceProperties) throws {}
    func connect(to client: CMIOExtensionClient) throws {}
    func disconnect(from client: CMIOExtensionClient) {}

    func start() {
        guard timer == nil else { return }
        let clock = DispatchSource.makeTimerSource(queue:queue)
        timer = clock
        clock.schedule(deadline:.now(),repeating:.nanoseconds(1_000_000_000 / 30))
        clock.setEventHandler { [weak self] in self?.consume() }
        clock.resume()
    }
    func stop() {
        timer?.cancel()
        timer = nil
        consuming = false
    }
    private func consume() {
        guard !consuming,let clock = timer,let client = sink.stream.streamingClients.first else { return }
        consuming = true
        sink.stream.consumeSampleBuffer(from:client) { [weak self] sample,seq,flags,_,_ in
            queue.async {
                guard let self, self.timer === clock else { return }
                self.consuming = false
                guard let sample else { return }
                let now = CMClockGetTime(CMClockGetHostTimeClock())
                let ns = UInt64(now.convertScale(1_000_000_000,method:.default).value)
                defer { self.sink.stream.notifyScheduledOutputChanged(.init(sequenceNumber:seq,hostTimeInNanoseconds:ns)) }
                guard !self.source.stream.streamingClients.isEmpty,let image = sample.imageBuffer,
                      let frame = self.frame(image,at:now) else { return }
                self.source.stream.send(frame,discontinuity:flags,hostTimeInNanoseconds:ns)
            }
        }
    }
    // Keep the video app's negotiated format stable across phone lens/size changes.
    private func frame(_ image: CVPixelBuffer,at time: CMTime) -> CMSampleBuffer? {
        let dims = formats[source.index].formatDescription.dimensions
        var output = image
        if CVPixelBufferGetWidth(image) != Int(dims.width) || CVPixelBufferGetHeight(image) != Int(dims.height) {
            var scaled: CVPixelBuffer?
            if transfer == nil {
                VTPixelTransferSessionCreate(allocator:nil,pixelTransferSessionOut:&transfer)
                if let transfer { VTSessionSetProperty(transfer,key:kVTPixelTransferPropertyKey_ScalingMode,value:kVTScalingMode_Letterbox) }
            }
            guard let transfer,CVPixelBufferCreate(nil,Int(dims.width),Int(dims.height),
                kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,[kCVPixelBufferIOSurfacePropertiesKey:[:] as NSDictionary] as CFDictionary,&scaled) == 0,
                let scaled,VTPixelTransferSessionTransferImage(transfer,from:image,to:scaled) == 0 else { return nil }
            output = scaled
        }
        guard let desc = try? CMVideoFormatDescription(imageBuffer:output) else { return nil }
        return try? CMSampleBuffer(imageBuffer:output,formatDescription:desc,
            sampleTiming:.init(duration:interval,presentationTimeStamp:time,decodeTimeStamp:.invalid))
    }
}

private let camera = Camera()
CMIOExtensionProvider.startService(provider:camera.provider)
dispatchMain()
