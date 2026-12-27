use super::*;
type Frame = extern "C" fn(*const c_char, u32, u32, u32, *const u8, usize);
static FRAME: OnceLock<Frame> = OnceLock::new();
#[unsafe(no_mangle)]
pub extern "C" fn gc_frames(callback: Frame) {
    let _ = FRAME.set(callback);
}
pub fn paste_image(mime: &str, data: &[u8], hidden: bool) -> Result<(), String> {
    let send = FRAME.get().ok_or("No pasteboard")?;
    let mime = CString::new(mime).map_err(|_| "Invalid image")?;
    send(
        mime.as_ptr(),
        0,
        6,
        hidden as u32,
        data.as_ptr(),
        data.len(),
    );
    Ok(())
}
/// # Safety
/// `peer` is NUL-terminated and `data` spans `count` readable bytes until return.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn gc_png(peer: *const c_char, data: *const u8, count: usize) {
    let Some((rt, _)) = ENGINE.get() else { return };
    let Some(n) = NODE.get() else { return };
    if count > 32 * 1024 * 1024 {
        error(anyhow::anyhow!("Image exceeds 32 MiB"));
        return;
    }
    let Ok(peer) = unsafe { CStr::from_ptr(peer) }.to_string_lossy().parse() else {
        return;
    };
    let bytes = unsafe { std::slice::from_raw_parts(data, count) }.to_vec();
    rt.spawn(async move {
        if n.proximity_pauses_clipboard(peer) {
            return;
        }
        if let Err(e) = n
            .send_clipboard_image_with_options(peer, "image/png".into(), bytes, true, true)
            .await
        {
            error(e.into())
        }
    });
}
pub struct Sink(pub CString, pub u32);
impl Sink {
    fn send(&self, kind: u32, arg: u32, data: &[u8]) {
        if let Some(f) = FRAME.get() {
            f(
                self.0.as_ptr(),
                self.1,
                kind,
                arg,
                data.as_ptr(),
                data.len(),
            )
        }
    }
}
impl nl::WebcamSink for Sink {
    fn config(&self, c: nl::WebcamConfig) {
        emit(
            json!({"type":"webcamFormat","peer":self.0.to_string_lossy(),
                    "text":format!("{} × {}",c.width,c.height),"title":c.camera}),
        );
        self.send(0, 0, c.codec.as_bytes())
    }
    fn packet(&self, key: bool, _: u64, data: Vec<u8>) {
        self.send(1, key as u32, &data)
    }
    fn ended(&self) {
        self.send(2, 0, &[])
    }
}
impl nl::MirrorSink for Sink {
    fn config(&self, c: nl::MirrorConfig) {
        self.send(0, 0, c.codec.as_bytes())
    }
    fn packet(&self, key: bool, _: u64, data: Vec<u8>) {
        self.send(1, key as u32, &data)
    }
    fn ended(&self) {
        self.send(2, 0, &[])
    }
    fn audio_config(&self, c: nl::MirrorAudioConfig) {
        if c.codec == "pcm_s16le" {
            self.send(3, c.rate, &[c.channels])
        }
    }
    fn audio(&self, _: u64, data: Vec<u8>) {
        self.send(4, 0, &data)
    }
    fn audio_ended(&self) {
        self.send(5, 0, &[])
    }
}
impl nl::MicSink for Sink {
    fn config(&self, c: nl::MirrorAudioConfig) {
        if c.codec == "pcm_s16le" {
            self.send(7, c.rate, &[c.channels]);
        }
    }
    fn audio(&self, _: u64, data: Vec<u8>) {
        self.send(8, 0, &data)
    }
    fn ended(&self) {
        self.send(9, 0, &[])
    }
}
pub fn session(v: &V) -> u32 {
    v["session"].as_u64().unwrap_or(0) as u32
}
pub async fn handle(n: &Node, peer: DeviceId, v: &V) -> Result<()> {
    let s = session(v);
    let op = field(v, "op");
    match op.as_str() {
        "mirror" => {
            let mut options = json!({"max_size":v["size"],"fps":v["fps"],"bitrate":12000000,"session":s,"audio":v["on"]==true});
            if s != 0 {
                options["app"] = v["key"].clone();
            }
            n.mirror_start(peer, serde_json::from_value(options)?)
                .await?;
        }
        "end" => n.mirror_stop(peer, s).await,
        "keyframe" => n.mirror_keyframe(peer, s).await,
        "input" => {
            let input = match field(v, "action").as_str() {
                "key" => nl::MirrorInput::Key {
                    key: field(v, "key"),
                },
                "text" => nl::MirrorInput::Text {
                    text: field(v, "text"),
                },
                a => nl::MirrorInput::Touch {
                    action: match a {
                        "down" => nl::TouchAction::Down,
                        "up" => nl::TouchAction::Up,
                        _ => nl::TouchAction::Move,
                    },
                    x: v["x"].as_f64().unwrap_or_default() as f32,
                    y: v["y"].as_f64().unwrap_or_default() as f32,
                    pointer: 0,
                },
            };
            n.mirror_input(peer, s, input).await?;
        }
        _ => bail!("Unknown mirror command"),
    }
    Ok(())
}
