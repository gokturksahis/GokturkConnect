import SwiftUI
import AVFoundation
import SystemExtensions
import Security

@MainActor @Observable private final class CameraSetup: NSObject, @preconcurrency OSSystemExtensionRequestDelegate {
    var ready = CameraOutput.endpoint() != nil
    let hasOBS = CameraOutput.endpoint(.obs) != nil
    var useOBS = false
    var destination: CameraOutput.Destination? { ready ? .native : (useOBS ? .obs : nil) }
    var pending = false
    var status: String?
    var canInstall: Bool {
        guard let task = SecTaskCreateFromSelf(nil) else { return false }
        return SecTaskCopyValueForEntitlement(task,"com.apple.developer.system-extension.install" as CFString,nil) as? Bool == true
    }
    func install() {
        guard Bundle.main.bundleURL.deletingLastPathComponent().path == "/Applications" else {
            status = String(localized:"Move GokturkConnect to Applications and reopen it first.")
            return
        }
        pending = true
        status = nil
        let request = OSSystemExtensionRequest.activationRequest(forExtensionWithIdentifier:"app.gokturk.connect.camera",queue:.main)
        request.delegate = self
        OSSystemExtensionManager.shared.submitRequest(request)
    }
    func requestNeedsUserApproval(_ request: OSSystemExtensionRequest) {
        status = String(localized:"Allow Gokturk Camera in System Settings → Camera Extensions.")
    }
    func request(_ request: OSSystemExtensionRequest,actionForReplacingExtension existing: OSSystemExtensionProperties,
                 withExtension ext: OSSystemExtensionProperties) -> OSSystemExtensionRequest.ReplacementAction { .replace }
    func request(_ request: OSSystemExtensionRequest,didFailWithError error: Error) {
        pending = false
        status = error.localizedDescription
    }
    func request(_ request: OSSystemExtensionRequest,didFinishWithResult result: OSSystemExtensionRequest.Result) {
        pending = false
        ready = CameraOutput.endpoint() != nil
        status = result == .willCompleteAfterReboot ? String(localized:"Restart your Mac to finish installation.") :
            String(localized:"Reopen GokturkConnect after enabling the camera.")
    }
}

private struct CameraSetupView: View {
    @Bindable var setup: CameraSetup
    var body: some View {
        VStack(spacing:6) {
            if setup.canInstall {
                Button("Install Gokturk Camera",systemImage:"web.camera",action:setup.install).disabled(setup.pending)
                if let status = setup.status { Text(status) }
            } else if !setup.useOBS {
                Text("Preview only. For Gokturk Camera, install a build signed for Camera Extensions.")
            }
            if setup.hasOBS {
                Toggle("Use OBS Virtual Camera",isOn:$setup.useOBS).fixedSize()
            }
        }.foregroundStyle(.secondary).multilineTextAlignment(.center)
    }
}

private struct WebcamPreview: NSViewRepresentable {
    let display: AVSampleBufferDisplayLayer
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        display.videoGravity = .resizeAspect
        display.backgroundColor = NSColor.black.cgColor
        view.layer = display
        view.wantsLayer = true
        return view
    }
    func updateNSView(_ nsView: NSView,context: Context) {}
}

struct WebcamView: View {
    let client: Client
    let device: Device
    let state: Activity
    @AppStorage("webcamLens") private var lens = "back"
    @AppStorage("webcamSize") private var size = 720
    @State private var layer = AVSampleBufferDisplayLayer()
    @State private var output: CameraOutput?
    @State private var live = false
    @State private var setup = CameraSetup()
    @State private var problem: LocalizedStringKey?
    @State private var attempt = UUID()
    @State private var changeTask: Task<Void,Never>?
    private var route: StreamID { StreamID(peer:device.id,session:.max,package:"",title:device.name) }
    var body: some View {
        VStack(spacing:18) {
            if !device.can("camera.webcam") {
                ContentUnavailableView {
                    Label("Webcam",systemImage:"web.camera")
                } description: {
                    Reason(device:device,key:"camera.webcam")
                } actions: {
                    AccessAction(client:client,device:device,key:"camera.webcam",showReason:false)
                }
            } else {
                HStack {
                    Label(device.name,systemImage:"iphone").font(.headline)
                    Spacer()
                    if live {
                        if let format = state.webcamFormat {
                            Text(state.webcamLens == "front" ? "Front Camera":"Rear Camera")
                            Text(format).monospacedDigit().foregroundStyle(.secondary)
                        }
                        Label("Camera Live",systemImage:"circle.fill").foregroundStyle(.green)
                    }
                }
                WebcamPreview(display:layer)
                    .frame(minHeight:160).clipShape(.rect(cornerRadius:14))
                    .overlay {
                        if !live {
                            VStack(spacing:12) {
                                if output != nil {
                                    ProgressView().controlSize(.small)
                                    Text("Accept the webcam request in NectarLink on your phone.")
                                } else {
                                    Image(systemName:"web.camera").font(.system(size:44))
                                    if let problem { Text(problem) }
                                }
                            }.padding().foregroundStyle(.white).multilineTextAlignment(.center)
                        }
                    }
                HStack {
                    Picker("Camera",selection:$lens) {
                        Text("Rear Camera").tag("back")
                        Text("Front Camera").tag("front")
                    }.labelsHidden().pickerStyle(.segmented)
                    Picker("Resolution",selection:$size) {
                        Text("720p").tag(720)
                        Text("1080p").tag(1080)
                    }.labelsHidden().fixedSize()
                }
                .onChange(of:lens) { reconfigure() }
                .onChange(of:size) { reconfigure() }
                if setup.ready {
                    Text("Select Gokturk Camera in your video app. Keep this page open while using the camera.")
                        .multilineTextAlignment(.center).foregroundStyle(.secondary)
                } else {
                    CameraSetupView(setup:setup).disabled(output != nil)
                }
                if output == nil {
                    Button(setup.destination != nil ? "Start Webcam" : "Start Preview",systemImage:"video.fill",action:start)
                        .controlSize(.large).buttonStyle(.borderedProminent)
                        .disabled(setup.pending)
                } else {
                    Button("Stop Webcam",systemImage:"video.slash.fill",role:.destructive) { stop() }
                        .controlSize(.large).buttonStyle(.borderedProminent).tint(.red)
                }
            }
        }
        .padding(22)
        .onChange(of:state.webcamFailed) {
            guard output != nil else { return }
            if live {
                client.inform(String(localized:"Couldn’t change the camera settings."))
            } else { stop(); problem = "Couldn’t start the camera. Check NectarLink on your phone." }
        }
        .onChange(of:state.webcamEnded) { stop(notify:false) }
        .onChange(of:device.can("camera.webcam")) { if !device.can("camera.webcam") { stop() } }
        .onDisappear { stop() }
        .task(id:attempt) {
            guard output != nil else { return }
            do { try await Task.sleep(for:.seconds(90)) } catch { return }
            if !live { stop(); problem = "Couldn’t start the camera. Check NectarLink on your phone." }
        }
    }
    private func start() {
        guard output == nil,device.can("camera.webcam") else { return }
        let token = UUID()
        let renderer = layer.sampleBufferRenderer
        guard let sink = CameraOutput(preview:renderer,destination:setup.destination,firstFrame:{
            Task { @MainActor in
                if attempt == token && output != nil { live = true }
            }
        }) else {
            problem = "Camera output is unavailable. Check Camera Extensions and try again."
            return
        }
        attempt = token
        problem = nil
        state.webcamFormat = nil
        state.webcamLens = nil
        output = sink
        client.cameraPeer = device.id
        Routes.shared.set(route,VideoPipe(renderer,id:route,camera:sink))
        requestCamera()
    }
    private func reconfigure() {
        guard output != nil else { return }
        changeTask?.cancel()
        changeTask = Task {
            do { try await Task.sleep(for:.milliseconds(200)) } catch { return }
            guard output != nil,client.cameraPeer == device.id else { return }
            requestCamera()
        }
    }
    private func requestCamera() {
        // Android updates the encoder in place for the same paired Mac.
        client.send("webcamStart",["peer":device.id,"key":lens,"size":size])
    }
    private func stop(notify: Bool = true) {
        guard let output else { return }
        changeTask?.cancel()
        Routes.shared.set(route,nil)
        output.stop()
        layer.flushAndRemoveImage()
        client.cameraPeer = nil
        self.output = nil
        live = false
        attempt = UUID()
        if notify { client.send("webcamStop",["peer":device.id]) }
    }
}
