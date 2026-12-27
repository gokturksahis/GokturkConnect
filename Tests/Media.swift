import AVFoundation
import AppKit

@main struct MediaTests {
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
        if ProcessInfo.processInfo.environment["TEST_OBS_CAMERA"] == "1" {
            let published = DispatchSemaphore(value:0)
            guard let output = CameraOutput(preview:renderer,firstFrame:{published.signal()}) else {
                fatalError("OBS Virtual Camera sink unavailable")
            }
            let webcam = VideoPipe(renderer,id:StreamID(peer:"fixture",session:.max,package:"",title:"Camera"),camera:output)
            webcam.submit(0,0,Data("h264".utf8))
            webcam.submit(1,1,sample)
            precondition(published.wait(timeout:.now()+4) == .success)
            output.stop()
            renderer.flush()
            print("PASS: VideoToolbox decoded fixture submitted to OBS Virtual Camera")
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
