import CoreMediaIO
import VideoToolbox
import Foundation
import AVFoundation

// Never select a physical camera or an arbitrary third-party output.
// Never pick a default physical camera or a different virtual device by index.
final class CameraOutput: @unchecked Sendable {
    private let target: (CMIODeviceID,CMIOStreamID)?
    private let bufferQueue: CMSimpleQueue?
    private let converter: OBSConverter?
    private let lock = NSLock()
    private var active = true
    private var decoder: VTDecompressionSession?
    private var currentFormat: CMVideoFormatDescription?
    private var delivered = false
    private let firstFrame: @Sendable () -> Void
    private let preview: AVSampleBufferVideoRenderer?

    private static func ids(_ object: CMIOObjectID,_ property: Int) -> [CMIOObjectID] {
        var address = CMIOObjectPropertyAddress(mSelector:UInt32(property),mScope:UInt32(kCMIOObjectPropertyScopeGlobal),mElement:0)
        var size: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(object,&address,0,nil,&size) == 0,size > 0 else { return [] }
        var values = [CMIOObjectID](repeating:0,count:Int(size)/4)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(object,&address,0,nil,size,&used,&values) == 0 else { return [] }
        return Array(values.prefix(Int(used)/4))
    }
    enum Destination: String {
        case native = "6DE06ABD-2DBF-49AD-8899-08CBE497FAE2"
        case obs = "7626645E-4425-469E-9D8B-97E0FA59AC75"
    }
    static func endpoint(_ destination: Destination = .native,reader: Bool = false) -> (CMIODeviceID,CMIOStreamID)? {
        for device in ids(CMIOObjectID(kCMIOObjectSystemObject),kCMIOHardwarePropertyDevices) {
            var address = CMIOObjectPropertyAddress(mSelector:UInt32(kCMIODevicePropertyDeviceUID),mScope:UInt32(kCMIOObjectPropertyScopeGlobal),mElement:0)
            var used: UInt32 = 0
            var uid: Unmanaged<CFString>?
            guard CMIOObjectGetPropertyData(device,&address,0,nil,UInt32(MemoryLayout.size(ofValue:uid)),&used,&uid) == 0,
                  let uid, (uid.takeRetainedValue() as String).uppercased() == destination.rawValue else { continue }
            for stream in ids(device,kCMIODevicePropertyStreams) {
                address.mSelector = UInt32(kCMIOStreamPropertyDirection)
                var direction: UInt32 = 1
                if CMIOObjectGetPropertyData(stream,&address,0,nil,4,&used,&direction) == 0, direction == (reader ? 1 : 0) {
                    return (device,stream)
                }
            }
        }
        return nil
    }
    init?(preview: AVSampleBufferVideoRenderer, destination: Destination?,firstFrame: @escaping @Sendable () -> Void) {
        if let destination {
            guard let (device,stream) = Self.endpoint(destination) else { return nil }
            if destination == .obs {
                guard let converter = OBSConverter() else { return nil }
                self.converter = converter
            } else { converter = nil }
            var queue: Unmanaged<CMSimpleQueue>?
            guard CMIOStreamCopyBufferQueue(stream,{ _,_,_ in },nil,&queue) == 0,let queue else { return nil }
            bufferQueue = queue.takeRetainedValue()
            guard CMIODeviceStartStream(device,stream) == 0 else { return nil }
            target = (device,stream)
        } else {
            converter = nil
            target = nil
            bufferQueue = nil
        }
        self.firstFrame = firstFrame
        self.preview = preview
    }
    func stop() {
        lock.withLock {
            guard active else { return }
            active = false
            if let (device,stream) = target { CMIODeviceStopStream(device,stream) }
        }
    }
    deinit {
        stop()
        if let decoder { VTDecompressionSessionInvalidate(decoder) }
    }
    // Called only by the corresponding VideoPipe's serial decode queue.
    func decode(_ sample: CMSampleBuffer) -> Bool {
        guard let format = sample.formatDescription else { return false }
        if currentFormat !== format || decoder == nil {
            if let decoder { VTDecompressionSessionInvalidate(decoder) }
            decoder = nil
            let attributes: [CFString:Any] = [
                kCVPixelBufferPixelFormatTypeKey:kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                kCVPixelBufferIOSurfacePropertiesKey:[:] as [String:Any]
            ]
            guard VTDecompressionSessionCreate(allocator:nil,formatDescription:format,decoderSpecification:nil,
                    imageBufferAttributes:attributes as CFDictionary,outputCallback:nil,decompressionSessionOut:&decoder) == noErr else { return false }
            currentFormat = format
        }
        guard let decoder else { return false }
        return VTDecompressionSessionDecodeFrame(decoder,sampleBuffer:sample,flags:[],infoFlagsOut:nil) {
            [weak self] result,_,image,pts,_ in
            guard result == noErr,let image else { return }
            self?.publish(image,pts)
        } == noErr
    }
    private func publish(_ image: CVPixelBuffer,_ pts: CMTime) {
        var format: CMVideoFormatDescription?
        var sample: CMSampleBuffer?
        var time = CMSampleTimingInfo(duration:CMTime(value:1,timescale:30),presentationTimeStamp:pts,decodeTimeStamp:.invalid)
        guard CMVideoFormatDescriptionCreateForImageBuffer(allocator:nil,imageBuffer:image,formatDescriptionOut:&format) == 0,
              let format,CMSampleBufferCreateReadyWithImageBuffer(allocator:nil,imageBuffer:image,formatDescription:format,
                sampleTiming:&time,sampleBufferOut:&sample) == 0,let sample else { return }
        lock.withLock {
            guard active else { return }
            if let preview,preview.isReadyForMoreMediaData {
                preview.enqueue(sample)
            }
            guard let bufferQueue else {
                if !delivered { delivered = true; firstFrame() }
                return
            }
            guard CMSimpleQueueGetCount(bufferQueue) < CMSimpleQueueGetCapacity(bufferQueue) else { return }
            let outgoing: CMSampleBuffer
            if let converter {
                guard let converted = converter.convert(image,at:pts) else { return }
                outgoing = converted
            } else { outgoing = sample }
            let retained = Unmanaged.passRetained(outgoing)
            if CMSimpleQueueEnqueue(bufferQueue,element:retained.toOpaque()) != 0 {
                retained.release()
            } else if !delivered {
                delivered = true
                firstFrame()
            }
        }
    }
}

// OBS forwards sink buffers to readers unchanged. Its advertised format is
// fixed even when the phone changes resolution or rotates during a call.
private final class OBSConverter {
    private let transfer: VTPixelTransferSession
    private let pool: CVPixelBufferPool
    private let limit = [kCVPixelBufferPoolAllocationThresholdKey:8] as CFDictionary

    init?() {
        var session: VTPixelTransferSession?
        var buffers: CVPixelBufferPool?
        let attributes: [CFString:Any] = [
            kCVPixelBufferWidthKey:1920, kCVPixelBufferHeightKey:1080,
            kCVPixelBufferPixelFormatTypeKey:kCVPixelFormatType_32BGRA,
            kCVPixelBufferIOSurfacePropertiesKey:[:] as [String:Any]
        ]
        guard VTPixelTransferSessionCreate(allocator:nil,pixelTransferSessionOut:&session) == noErr,
              let session,VTSessionSetProperty(session,key:kVTPixelTransferPropertyKey_ScalingMode,value:kVTScalingMode_Letterbox) == noErr,
              CVPixelBufferPoolCreate(nil,nil,attributes as CFDictionary,&buffers) == kCVReturnSuccess,
              let buffers else { return nil }
        transfer = session
        pool = buffers
    }

    func convert(_ image: CVPixelBuffer,at pts: CMTime) -> CMSampleBuffer? {
        var buffer: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(nil,pool,limit,&buffer) == kCVReturnSuccess,
              let buffer,VTPixelTransferSessionTransferImage(transfer,from:image,to:buffer) == noErr,
              let format = try? CMVideoFormatDescription(imageBuffer:buffer) else { return nil }
        return try? CMSampleBuffer(imageBuffer:buffer,formatDescription:format,
            sampleTiming:.init(duration:CMTime(value:1,timescale:30),presentationTimeStamp:pts,decodeTimeStamp:.invalid))
    }
}
