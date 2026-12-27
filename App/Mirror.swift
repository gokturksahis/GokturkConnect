import SwiftUI
import AVFoundation
import ScreenCaptureKit
import ImageIO

private actor IconStore {
    static let shared = IconStore()
    private let cache = NSCache<NSData,CGImage>()

    init() {
        cache.totalCostLimit = 12 * 1024 * 1024
    }

    func image(_ bytes: Data) -> CGImage? {
        guard !Task.isCancelled else { return nil }
        if let image = cache.object(forKey:bytes as NSData) { return image }
        let options: [CFString:Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways:true,
            kCGImageSourceThumbnailMaxPixelSize:144,
            kCGImageSourceShouldCacheImmediately:true
        ]
        guard let source = CGImageSourceCreateWithData(bytes as CFData,nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source,0,options as CFDictionary) else { return nil }
        cache.setObject(image,forKey:bytes as NSData,cost:image.bytesPerRow * image.height + bytes.count)
        return image
    }
}

struct PhoneIcon: View {
    let data: Data?
    let size: CGFloat
    var fallback = "app.fill"
    @State private var image: CGImage?

    var body: some View {
        ZStack {
            if let image {
                Image(decorative:image,scale:2).renderingMode(.original).resizable().scaledToFit()
            } else {
                Image(systemName:fallback).resizable().scaledToFit().padding(size * 0.16)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width:size,height:size)
        .accessibilityHidden(true)
        .task(id:data) {
            image = nil
            guard let data else { return }
            let result = await IconStore.shared.image(data)
            if !Task.isCancelled { image = result }
        }
    }
}

struct PhoneApps: View {
    let client: Client
    let device: Device
    @Environment(\.openWindow) private var open
    @State private var query = ""

    private var apps: [Item] {
        guard let result = client.result,result.title == "apps",result.peer == device.id else { return [] }
        let all = result.items ?? []
        if query.isEmpty { return all }
        return all.filter { ($0.title ?? "").localizedStandardContains(query) || $0.id.localizedStandardContains(query) }
    }

    var body: some View {
        let visible = apps
        ScrollView {
            LazyVGrid(columns:[GridItem(.adaptive(minimum:100,maximum:134),spacing:12)],spacing:22) {
                ForEach(visible) { item in
                    Button {
                        open(value:StreamID(peer:device.id,session:.random(in:1...1_000_000),
                                            package:item.id,title:item.title ?? item.id))
                    } label: {
                        VStack(spacing:7) {
                            PhoneIcon(data:item.icon ?? client.current.icons[item.id],size:64)
                            Text(item.title ?? item.id).lineLimit(2,reservesSpace:true)
                                .multilineTextAlignment(.center).font(.callout)
                        }.frame(maxWidth:.infinity).contentShape(Rectangle())
                    }.buttonStyle(.plain).help(item.title ?? item.id)
                }
            }.padding(22)
        }
        .overlay {
            if client.busy { ProgressView() }
            else if visible.isEmpty { Text(query.isEmpty ? "No items." : "No results").foregroundStyle(.secondary) }
        }
        .searchable(text:$query,placement:.toolbar,prompt:"Search")
        .toolbar {
            Button("Refresh",systemImage:"arrow.clockwise") { client.load("apps") }.disabled(client.busy)
        }
        .onAppear { client.load("apps") }
    }
}

struct MirrorSettings: View {
    let device: Device?
    @AppStorage("fps") private var fps = 60
    @AppStorage("size") private var size = 1440
    @AppStorage("sound") private var sound = false
    var body: some View {
        Section("Screen Mirroring") {
            Picker("Frame rate limit",selection:$fps) {
                ForEach([30,60,90,120],id:\.self) { Text("\($0) FPS").tag($0) }
            }
            Picker("Maximum dimension",selection:$size) {
                ForEach([720,1080,1440,1920,2560],id:\.self) { Text("\($0) px").tag($0) }
            }
            if device?.can("mirroring.audio") == true { Toggle("Play phone audio",isOn:$sound) }
        }
    }
}

struct MirrorWindow: View {
    let id: StreamID
    private let client = Client.shared
    @AppStorage("fps") private var fps = 60
    @AppStorage("size") private var size = 1440
    @AppStorage("sound") private var sound = false
    @State private var capture = WindowCapture()
    @State private var keepAwake = false
    @State private var screenOff = false
    @State private var landscape = false
    @State private var fillLandscape = true
    @State private var fillPortrait = false
    private var fill: Bool { landscape ? fillLandscape : fillPortrait }
    var body: some View {
        let device = client.devices.first { $0.id == id.peer }
        if let device, device.can(id.session == 0 ? "mirroring.view" : "mirroring.app_windows") {
            Display(id:id,control:device.can("mirroring.control"),capture:capture,fill:fill,landscape:$landscape)
                .frame(minWidth:220,minHeight:240).navigationTitle(id.title)
                .onAppear {
                    client.send("mirror",["peer":id.peer,"key":id.package,"session":id.session,
                                          "size":size,"fps":fps,"on":sound && id.session == 0 && device.can("mirroring.audio")])
                }
                .onDisappear {
                    Task { await capture.stop() }
                    client.send("end",["peer":id.peer,"session":id.session])
                    Routes.shared.set(id,nil)
                }
                .toolbar {
                    if id.session != 0,let data = client.activity[id.peer]?.icons[id.package] {
                        ToolbarItem(placement:.navigation) { PhoneIcon(data:data,size:24) }
                    }
                }
                .toolbar {
                    Button(fill ? "Fit to Window":"Fill Window",
                           systemImage:fill ? "arrow.down.right.and.arrow.up.left":"arrow.up.left.and.arrow.down.right") {
                        if landscape { fillLandscape.toggle() } else { fillPortrait.toggle() }
                    }.help(fill ? "Fit to Window":"Fill Window")
                    if id.session == 0 {
                        Menu("Phone Display",systemImage:"iphone") {
                            Toggle("Keep Awake",isOn:$keepAwake)
                            if device.can("mirroring.app_windows") {
                                Toggle("Turn Off Phone Screen",isOn:$screenOff)
                                Divider()
                                Button("Portrait") { client.send("rotate",["peer":id.peer,"on":false]) }
                                Button("Landscape") { client.send("rotate",["peer":id.peer,"on":true]) }
                            }
                        }
                        .onChange(of:[keepAwake,screenOff]) {
                            client.send("screenPower",["peer":id.peer,"on":keepAwake,"screenOff":screenOff])
                        }
                    }
                    if #available(macOS 14.4,*) {
                        Button("Screenshot",systemImage:"camera") { capture.saveFrame() }
                    }
                    if #available(macOS 15, *) {
                        Button(capture.recording ? "Stop Recording" : "Record Window",
                               systemImage:capture.recording ? "stop.circle" : "record.circle") {
                            Task {
                                if capture.recording { await capture.stop() }
                                else { await capture.record() }
                            }
                        }.disabled(capture.starting)
                    }
                    if device.can("mirroring.control") {
                        Button("Back",systemImage:"chevron.left") { key("back") }
                        Button("Home",systemImage:"circle") { key("home") }
                        Button("Apps",systemImage:"square") { key("recents") }
                    }
                }
        } else { Text("Offline") }
    }
    func key(_ value: String) {
        client.send("input",["peer":id.peer,"session":id.session,"action":"key","key":value])
    }
}
private struct Display: NSViewRepresentable {
    let id: StreamID
    let control: Bool
    let capture: WindowCapture
    let fill: Bool
    @Binding var landscape: Bool
    func makeNSView(context: Context) -> Surface {
        let view = Surface(id:id)
        view.sizeChanged = { [binding = $landscape] size in
            binding.wrappedValue = size.width > size.height
        }
        capture.surface = view
        return view
    }
    func updateNSView(_ view: Surface,context: Context) {
        view.control = control
        view.display.videoGravity = fill ? .resizeAspectFill : .resizeAspect
    }
}

@MainActor @Observable private final class WindowCapture: NSObject {
    weak var surface: Surface?
    var starting = false
    var recording = false
    private var stream: SCStream?
    func saveFrame() {
        guard #available(macOS 14.4,*), let pixel = surface?.display.sampleBufferRenderer.displayedPixelBuffer() else {
            Client.shared.error = String(localized:"No frame available.")
            return
        }
        let image = CIImage(cvPixelBuffer:pixel)
        let url = Client.shared.downloads.appending(path:"Screenshot-\(UUID()).png")
        Task {
            do {
                try await Task.detached {
                    try CIContext().writePNGRepresentation(of:image,to:url,format:.RGBA8,
                                                           colorSpace:CGColorSpaceCreateDeviceRGB())
                }.value
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } catch { Client.shared.error = error.localizedDescription }
        }
    }
    @available(macOS 15,*)
    func record() async {
        guard let window = surface?.window else { return }
        starting = true
        defer { starting = false }
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(true,onScreenWindowsOnly:true)
            guard let target = content.windows.first(where:{$0.windowID == window.windowNumber}),
                  window.isVisible else { return }
            let filter = SCContentFilter(desktopIndependentWindow:target)
            let config = SCStreamConfiguration()
            let scale = window.backingScaleFactor
            config.width = Int(target.frame.width * scale) / 2 * 2
            config.height = Int(target.frame.height * scale) / 2 * 2
            config.showsCursor = false
            let stream = SCStream(filter:filter,configuration:config,delegate:nil)
            let output = SCRecordingOutputConfiguration()
            output.outputURL = Client.shared.downloads.appending(path:"Mirror-\(UUID()).mp4")
            try stream.addRecordingOutput(SCRecordingOutput(configuration:output,delegate:self))
            try await stream.startCapture()
            self.stream = stream
            recording = true
            if !window.isVisible { await stop() }
        } catch { Client.shared.error = error.localizedDescription }
    }
    func stop() async {
        guard let stream else { return }
        self.stream = nil
        do { try await stream.stopCapture() }
        catch { Client.shared.error = error.localizedDescription }
        recording = false
    }
}
@available(macOS 15,*)
extension WindowCapture: SCRecordingOutputDelegate {
    nonisolated func recordingOutput(_ recordingOutput:SCRecordingOutput,didFailWithError error:Error) {
        Task { @MainActor in
            Client.shared.error = error.localizedDescription
            await stop()
        }
    }
}
private final class Surface: NSView {
    let id: StreamID
    var control = false
    let display = AVSampleBufferDisplayLayer()
    var sizeChanged: ((CGSize) -> Void)?
    private lazy var pipe = VideoPipe(display.sampleBufferRenderer,id:id) { [weak self] size in
        self?.sizeChanged?(size)
    }
    init(id: StreamID) {
        self.id = id
        super.init(frame:.zero)
        wantsLayer = true
        layer = display
        display.videoGravity = .resizeAspect
        display.masksToBounds = true
        display.backgroundColor = NSColor.black.cgColor
        Routes.shared.set(id,pipe)
    }
    required init?(coder: NSCoder) { nil }
    override var acceptsFirstResponder: Bool { control }
    override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(self); touch("down",event) }
    override func mouseDragged(with event: NSEvent) { touch("move",event) }
    override func mouseUp(with event: NSEvent) { touch("up",event) }
    private func touch(_ action: String,_ event: NSEvent) {
        guard control else { return }
        let point = convert(event.locationInWindow,from:nil)
        let video = pipe.videoSize
        guard video.width > 0,video.height > 0 else { return }
        let rect: CGRect
        if display.videoGravity == .resizeAspectFill {
            let scale = max(bounds.width / video.width,bounds.height / video.height)
            let width = video.width * scale, height = video.height * scale
            rect = CGRect(x:bounds.midX - width/2,y:bounds.midY - height/2,width:width,height:height)
        } else {
            rect = AVMakeRect(aspectRatio:video,insideRect:bounds)
        }
        guard rect.width > 0, rect.height > 0 else { return }
        let x = min(1,max(0,(point.x-rect.minX)/rect.width))
        let y = min(1,max(0,1-(point.y-rect.minY)/rect.height))
        Client.shared.send("input",["peer":id.peer,"session":id.session,"action":action,"x":x,"y":y])
    }
    override func keyDown(with event: NSEvent) {
        guard control, event.modifierFlags.intersection([.command,.control]).isEmpty else { super.keyDown(with:event); return }
        let key = [36:"enter",51:"backspace",53:"back",123:"left",124:"right",125:"down",126:"up"][Int(event.keyCode)]
        Client.shared.send("input",["peer":id.peer,"session":id.session,"action":key == nil ? "text":"key",
                                    "key":key ?? "","text":event.characters ?? ""])
    }
}
