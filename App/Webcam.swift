import SwiftUI
import AVFoundation

private struct CameraSetupView: View {
    let hasOBS: Bool
    @Binding var useOBS: Bool
    var body: some View {
        VStack(spacing:6) {
            if hasOBS {
                Toggle("Use OBS Virtual Camera",isOn:$useOBS).fixedSize()
            } else {
                Text("Preview only. To use the phone camera in a video app, install OBS Virtual Camera.")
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
    @State private var useOBS = false
    @State private var hasOBS = CameraOutput.endpoint(.obs) != nil
    @State private var problem: LocalizedStringKey?
    @State private var attempt = UUID()
    @State private var changeTask: Task<Void,Never>?
    private var route: StreamID { StreamID(peer:device.id,session:.max,package:"",title:device.name) }
    private var destination: CameraOutput.Destination? { hasOBS && useOBS ? .obs : nil }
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
                if destination == .obs {
                    Text("Select OBS Virtual Camera in your video app. Keep this page open while using the camera.")
                        .multilineTextAlignment(.center).foregroundStyle(.secondary)
                }
                CameraSetupView(hasOBS:hasOBS,useOBS:$useOBS).disabled(output != nil)
                if output == nil {
                    Button(destination != nil ? "Start Webcam" : "Start Preview",systemImage:"video.fill",action:start)
                        .controlSize(.large).buttonStyle(.borderedProminent)
                } else {
                    Button("Stop Webcam",systemImage:"video.slash.fill",role:.destructive) { stop() }
                        .controlSize(.large).buttonStyle(.borderedProminent).tint(.red)
                }
            }
        }
        .padding(22)
        .onAppear { hasOBS = CameraOutput.endpoint(.obs) != nil }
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
        guard let sink = CameraOutput(preview:renderer,destination:destination,firstFrame:{
            Task { @MainActor in
                if attempt == token && output != nil { live = true }
            }
        }) else {
            problem = "Camera output is unavailable. Try again."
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
