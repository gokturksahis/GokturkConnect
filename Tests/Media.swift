import AVFoundation
import AppKit
import CoreMediaIO

@main struct MediaTests {
    nonisolated static func readerQueue(_ stream: CMIOStreamID) -> CMSimpleQueue {
        var ref: Unmanaged<CMSimpleQueue>?
        guard CMIOStreamCopyBufferQueue(stream,{ _,_,_ in },nil,&ref) == 0,let ref else { fatalError("No reader queue") }
        return ref.takeRetainedValue()
    }
    @MainActor static func main() async throws {
        try testInbox()
        let mixed = Data([0,0,1,7,22,0,0,0,1,8,33,0,0,1,5])
        precondition(AnnexB.units(mixed) == [Data([7,22]),Data([8,33]),Data([5])])
        precondition(AnnexB.units(Data([0,0,1])).isEmpty)
        let sample = try Data(contentsOf:URL(filePath:"upstream/desktop/app/src/mac/testdata/red-32x32.annexb"))
        _ = NSApplication.shared
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:64,height:64),styleMask:.borderless,backing:.buffered,defer:false)
        let layer = AVSampleBufferDisplayLayer()
        window.contentView?.wantsLayer = true
        window.contentView?.layer = layer
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        let renderer = layer.sampleBufferRenderer
        let destinations: [CameraOutput.Destination?] = ProcessInfo.processInfo.environment["TEST_OBS_CAMERA"] == "1" ? [nil,.obs] : [nil]
        for destination in destinations {
            let published = DispatchSemaphore(value:0)
            guard let output = CameraOutput(preview:renderer,destination:destination,firstFrame:{published.signal()}) else {
                fatalError("Camera preview unavailable")
            }
            let webcam = VideoPipe(renderer,id:StreamID(peer:"fixture",session:.max,package:"",title:"Camera"),camera:output)
            webcam.submit(0,0,Data("h264".utf8))
            webcam.submit(1,1,sample)
            precondition(published.wait(timeout:.now()+4) == .success)
            if let destination {
                // Start a reader *after* the phone stream, like selecting the camera mid-call.
                guard let (device,stream) = CameraOutput.endpoint(destination,reader:true) else { fatalError("No camera source") }
                let queue = readerQueue(stream)
                precondition(CMIODeviceStartStream(device,stream) == 0)
                defer { CMIODeviceStopStream(device,stream) }
                var timestamps = Set<Int64>()
                for _ in 0..<100 {
                    webcam.submit(1,1,sample)
                    try await Task.sleep(for:.milliseconds(35))
                    while let raw = CMSimpleQueueDequeue(queue) {
                        let frame = Unmanaged<CMSampleBuffer>.fromOpaque(raw).takeRetainedValue()
                        guard let image = frame.imageBuffer,CVPixelBufferGetWidth(image) == 1920,
                              CVPixelBufferGetHeight(image) == 1080,CVPixelBufferGetPixelFormatType(image) == kCVPixelFormatType_32BGRA,
                              CVPixelBufferLockBaseAddress(image,.readOnly) == 0 else { continue }
                        defer { CVPixelBufferUnlockBaseAddress(image,.readOnly) }
                        let center = CVPixelBufferGetBaseAddress(image)!.advanced(by:540 * CVPixelBufferGetBytesPerRow(image) + 960 * 4)
                        if center.load(fromByteOffset:2,as:UInt8.self) > 180 && center.load(as:UInt8.self) < 80 {
                            timestamps.insert(frame.presentationTimeStamp.value)
                        }
                    }
                    if timestamps.count >= 20 { break }
                }
                precondition(timestamps.count >= 20,"Expected 20 distinct 1080p BGRA frames containing the red fixture")
            }
            output.stop()
            renderer.flush()
            print("PASS: VideoToolbox webcam \(destination == nil ? "preview without a driver" : "OBS submission")")
        }
        let pipe = VideoPipe(renderer,id:StreamID(peer:"fixture",session:0,package:"",title:"Test"))
        pipe.submit(0,0,Data("h264".utf8))
        pipe.submit(1,1,sample)
        for _ in 0..<100 {
            if #available(macOS 14.4, *), let buffer = renderer.displayedPixelBuffer() {
                precondition(CVPixelBufferGetWidth(buffer) == 32 && CVPixelBufferGetHeight(buffer) == 32)
                print("PASS: Annex B parsing and AVFoundation decoded 32×32 fixture")
                return
            }
            try await Task.sleep(for:.milliseconds(30))
        }
        precondition(pipe.videoSize == CGSize(width:32,height:32))
        if #available(macOS 14.4, *) { fatalError("No video frame was decoded") }
        print("PASS: Annex B and Core Media format; no displayed buffer available")
    }
}
