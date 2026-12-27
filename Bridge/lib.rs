use anyhow::{Result, bail};
use nectarlink_core as nl;
use nectarlink_protocol::capabilities as cap;
use nl::{
    DeviceId, FeatureState as F, LinkState as L, Node, NodeEvent as E, PairingEvent as P,
    TransferState as T,
};
use serde_json::{Value as V, json};
use std::{
    ffi::{CStr, CString, c_char},
    path::PathBuf,
    sync::{Arc, OnceLock},
};
use tokio::runtime::Runtime;
mod finder;
mod stream;
mod sync;
use base64::{Engine, engine::general_purpose::STANDARD};

type Callback = extern "C" fn(*const c_char);
static ENGINE: OnceLock<(Runtime, Callback)> = OnceLock::new();
static NODE: OnceLock<Node> = OnceLock::new();

fn emit(value: V) {
    let s = CString::new(value.to_string()).unwrap();
    (ENGINE.get().unwrap().1)(s.as_ptr());
}
struct Mac;
impl nl::Platform for Mac {
    #[cfg(test)]
    fn storage_list(&self,path:&str)->Result<Vec<nl::StorageEntry>,nl::StorageError>{
        if path.is_empty() {
            Ok(vec![nl::StorageEntry{name:"Camera".into(),size:0,modified:1700000000000,is_dir:true}])
        } else {Ok(Vec::new())}
    }
    fn webcam_sink(&self, peer: &DeviceId) -> Option<Arc<dyn nl::WebcamSink>> {
        Some(Arc::new(stream::Sink(
            CString::new(peer.to_string()).ok()?,
            u32::MAX,
        )))
    }
    fn remote_input(&self, peer: &DeviceId, input: nl::RemoteInput) -> Result<(), String> {
        emit(json!({"type":"remote","peer":peer.to_string(),"input":input}));
        Ok(())
    }
    fn mic_sink(&self, peer: &DeviceId) -> Option<Arc<dyn nl::MicSink>> {
        Some(Arc::new(stream::Sink(
            CString::new(peer.to_string()).ok()?,
            0,
        )))
    }
    fn set_clipboard_image(&self, mime: &str, data: &[u8]) -> Result<(), String> {
        stream::paste_image(mime, data, false)
    }
    fn set_clipboard_image_no_history(&self, mime: &str, data: &[u8]) -> Result<(), String> {
        stream::paste_image(mime, data, true)
    }
    fn mirror_sink(&self, peer: &DeviceId, session: u32) -> Option<Arc<dyn nl::MirrorSink>> {
        Some(Arc::new(stream::Sink(
            CString::new(peer.to_string()).ok()?,
            session,
        )))
    }
    fn set_clipboard(&self, text: &str) -> Result<(), String> {
        emit(json!({"type":"paste","text":text}));
        Ok(())
    }
    fn set_clipboard_no_history(
        &self,
        text: &str,
        _: Option<&str>,
        _: Option<&str>,
    ) -> Result<(), String> {
        self.set_clipboard_private(text)
    }
    fn set_clipboard_private(&self, text: &str) -> Result<(), String> {
        emit(json!({"type":"private","text":text}));
        Ok(())
    }
    fn clear_clipboard_private(&self, text: &str) {
        emit(json!({"type":"clear","text":text}))
    }
    fn open_link(&self, _: &DeviceId, url: &str) -> Result<(), String> {
        emit(json!({"type":"link","text":url}));
        Ok(())
    }
    fn start_ringing(&self) {
        emit(json!({"type":"bell","on":true}))
    }
    fn stop_ringing(&self) {
        emit(json!({"type":"bell","on":false}))
    }
}
fn snapshot(n: &Node) -> Result<V> {
    let mut devices = vec![];
    for d in n.paired_devices()? {
        let mut available = vec![];
        let mut reasons = serde_json::Map::new();
        let status = match d.link {
            L::Online { path, rtt_ms } => format!("{path:?} · {rtt_ms} ms"),
            L::Connecting => "Connecting".into(),
            _ => "Offline".into(),
        };
        if matches!(d.link, L::Online { .. }) {
            if n.peer_offers(d.id, cap::CLIP_IMAGE) {
                available.push("clip.image")
            }
            if n.peer_offers(d.id, cap::CHAT_MESSAGES) {
                available.push("chat.messages")
            }
            for capability in [cap::STORAGE_WRITE, cap::SMS_MARK_READ, cap::SMS_MARK_UNREAD] {
                if n.peer_offers(d.id, capability) {
                    available.push(capability)
                }
            }
            if n.peer_offers(d.id, cap::CLIP_READ_AUTO) {
                available.push("clip.read.auto")
            }
            if n.peer_offers(d.id, cap::CLIP_NO_HISTORY) {
                available.push("clip.no_history")
            }
            if n.peer_offers(d.id, cap::SMS_GROUP) {
                available.push("sms.group")
            }
            if n.peer_offers(d.id, cap::PERM_ASK) {
                available.push("perm.ask")
            }
            if n.peer_offers(d.id, cap::DIAG_LINK) {
                available.push("diag.link")
            }
            for (id, state) in n.capabilities(d.id)?.features {
                let reason = match state {
                    F::Available => {
                        available.push(id);
                        continue;
                    }
                    F::Partial { limit, .. } => {
                        available.push(id);
                        limit.to_string()
                    }
                    F::Locked { upgrade } => {
                        let (kind, detail) = upgrade.action.describe();
                        format!("{kind} {detail}")
                    }
                    F::Unsupported { reason } => reason.describe(),
                };
                reasons.insert(id.into(), json!(reason));
            }
        }
        let toggles = n
            .device_toggles(d.id)?
            .into_iter()
            .collect::<std::collections::BTreeMap<_, _>>();
        devices.push(json!({"id":d.id.to_string(),"name":d.info.name,"model":d.info.model,"status":status,"online":matches!(d.link,L::Online{..}),"features":available,"reasons":reasons,"toggles":toggles,"reconnect":d.reconnect}));
    }
    let nearby = n
        .discovered_devices()
        .iter()
        .map(|d| json!({"id":d.id.to_string(),"name":d.name}))
        .collect::<Vec<_>>();
    Ok(
        json!({"type":"snapshot","devices":devices,"nearby":nearby,"text":n.device_id().to_string()}),
    )
}
fn notice(x: nl::Notification) -> V {
    let lines=x.conversation.as_ref().map(|c| c.messages.iter().enumerate().map(|(i,m)|
        json!({"id":format!("{}-{i}",m.time),"title":m.sender,"text":m.text,"date":m.time,"outgoing":m.self_sent})
    ).collect::<Vec<_>>());
    let title = x
        .conversation
        .as_ref()
        .map(|c| &c.title)
        .filter(|s| !s.is_empty())
        .or(x.title.as_ref());
    let thread = x
        .conversation
        .as_ref()
        .and_then(|c| c.id.as_ref())
        .map(|id| format!("{}:{id}", x.app));
    let avatar = x.conversation.as_ref().and_then(|c| c.avatar.as_ref());
    json!({"id":x.key,"title":title,"subtitle":x.app_name,"text":x.text,"actions":x.actions,
        "package":x.app,"icon":x.icon.as_ref().map(|bytes|STANDARD.encode(bytes)),
        "photo":avatar.map(|bytes|STANDARD.encode(bytes)),
        "silent":x.silent,"lines":lines,"thread":thread,"date":x.when})
}
fn relay_state(n: &Node, probes: Option<Vec<nl::relays::RelayProbe>>) {
    let status = n.relay_snapshot();
    let items = status
        .servers
        .into_iter()
        .map(|server| {
            let connected = status
                .home
                .iter()
                .any(|h| h.url == server.url && h.connected);
            let probe = probes
                .as_ref()
                .and_then(|list| list.iter().find(|p| p.url == server.url));
            json!({"id":server.url,"title":server.provider,"active":server.enabled,
            "state":if connected {"connected"} else {""},"duration":probe.and_then(|p|p.rtt_ms),
            "silent":probe.map(|p|p.timed_out)})
        })
        .collect::<Vec<_>>();
    emit(json!({"type":"relays","on":n.away_mode(),"items":items}))
}
fn event(n: &Node, e: E) -> Result<()> {
    if let E::DeviceRemoved(peer) = &e {
        let id = *peer;
        tokio::task::spawn_blocking(move || finder::eject(id));
    }
    emit(match e {
        E::StorageChanged { device, path } => {
            finder::invalidate(device);
            json!({"type":"storageChanged","peer":device.to_string(),"text":path})
        }
        E::Pairing(P::SasCode {
            peer, code, device, ..
        }) => json!({"type":"code","peer":peer.to_string(),"text":code,"title":device.name}),
        E::Pairing(P::Paired(d)) => json!({"type":"paired","peer":d.id.to_string()}),
        E::Pairing(P::Failed(f)) => json!({"type":"failed","text":format!("{f:?}")}),
        E::RemoteRing { device, on } => json!({"type":"ringing","peer":device.to_string(),"on":on}),
        E::DeviceAdded(_)
        | E::DeviceRemoved(_)
        | E::LinkChanged { .. }
        | E::PeerInfoChanged { .. }
        | E::ReconnectChanged { .. }
        | E::Capabilities(_)
        | E::Discovered(_)
        | E::DiscoveryExpired(_) => snapshot(n)?,
        E::Battery { device, battery } => {
            json!({"type":"battery","peer":device.to_string(),"battery":battery})
        }
        E::PhoneToggles { device, toggles } => {
            json!({"type":"controls","peer":device.to_string(),"controls":toggles})
        }
        E::NotificationsReset { device, items } => {
            json!({"type":"notifications","peer":device.to_string(),"items":items.into_iter().map(notice).collect::<Vec<_>>()})
        }
        E::NotificationPosted {
            device,
            notification,
        } => json!({"type":"posted","peer":device.to_string(),"items":[notice(notification)]}),
        E::NotificationRemoved { device, key } => {
            json!({"type":"removed","peer":device.to_string(),"text":key})
        }
        E::MediaChanged { device, players } => {
            json!({"type":"players","peer":device.to_string(),"items":players.iter().map(|p|json!({"id":p.id,"title":p.title,"subtitle":p.artist,"text":p.app,"commands":p.actions})).collect::<Vec<_>>()})
        }
        E::Transfer(t) => {
            let state = match t.state {
                T::Requested => "Requested",
                T::Waiting => "Waiting",
                T::Running => "Running",
                T::Paused => "Paused",
                T::Cancelled => "Cancelled",
                T::Done { .. } => "Done",
                T::Failed(_) => "Failed",
            };
            json!({"type":"transfer","peer":t.device.to_string(),"items":[{"id":t.id,"title":t.names.join(", "),"subtitle":state,"done":t.done,"total":t.total}]})
        }
        E::Call { device, mut call } => {
            // serde_bytes would otherwise turn the JPEG into an array of integers.
            let photo = call.photo.take().map(|bytes| STANDARD.encode(bytes));
            let mut item = serde_json::to_value(call)?;
            item["photo"] = json!(photo);
            json!({"type":"call","peer":device.to_string(),"call":item})
        }
        E::SmsChanged { device, .. } => json!({"type":"smsChanged","peer":device.to_string()}),
        E::CallLogChanged { device } => json!({"type":"callsChanged","peer":device.to_string()}),
        E::ContactsChanged { device } => {
            json!({"type":"contactsChanged","peer":device.to_string()})
        }
        E::ClipboardHistoryChanged => json!({"type":"historyChanged"}),
        E::TimelineChanged => json!({"type":"journalChanged"}),
        E::ChatReceived { device, .. } => json!({"type":"deviceMessage","peer":device.to_string()}),
        E::Mic { device, on } => json!({"type":"mic","peer":device.to_string(),"on":on}),
        E::Webcam { device, on } => json!({"type":"webcamState","peer":device.to_string(),"on":on}),
        E::PhotoAdded { device, photo } => {
            json!({"type":"newPhoto","peer":device.to_string(),"text":photo.id})
        }
        E::MirrorEnded { reason, .. } => json!({"type":"error","text":reason}),
        _ => return Ok(()),
    });
    Ok(())
}
fn field(v: &V, key: &str) -> String {
    v[key].as_str().unwrap_or_default().into()
}
async fn start(v: V) -> Result<()> {
    let info = nl::DeviceInfo {
        name: field(&v, "name"),
        kind: nl::DeviceKind::Desktop,
        os: "macos".into(),
        os_ver: field(&v, "version"),
        model: None,
        accent: None,
        screen: None,
        install_id: None,
    };
    let mut cfg = nl::NodeConfig::new(field(&v, "dir"), info, "0.1.7");
    finder::init(field(&v, "dir").into());
    cfg.away_mode = v["away"] == true;
    cfg.downloads_dir = Some(field(&v, "downloads").into());
    #[cfg(test)]
    {
        cfg.key_protector = Some(Arc::new(nl::PlainKeyProtector));
        cfg.lan_discovery = false;
    }
    cfg.adb_server = (v["usb"] == true).then(nl::configured_adb_server);
    cfg.capabilities = [
        cap::CLIP_WRITE,
        cap::STORAGE_MOUNT,
        cap::PHOTOS_SHOW,
        cap::CALL_SHOW,
        cap::CALL_SILENCED,
        cap::CONTACTS_SHOW,
        cap::SMS_SHOW,
        cap::TOGGLES_SHOW,
    ]
    .map(String::from)
    .to_vec();
    cfg.capabilities.extend([
        cap::MIRROR_VIEW.into(),
        cap::MIRROR_LISTEN.into(),
        cap::MIC_LISTEN.into(),
    ]);
    if v["virtualCamera"] == true {
        cfg.capabilities
            .extend([cap::CAMERA_VIRTUAL.into(), cap::ADDON_VCAM.into()]);
    }
    if v["accessibility"] == true {
        cfg.capabilities.push(cap::INPUT_INJECT.into())
    }
    if v["hevc"] == true {
        cfg.capabilities.push(cap::MIRROR_DECODE_HEVC.into())
    }
    let node = Node::start(cfg, Arc::new(Mac)).await?;
    let mut stream = node.events();
    NODE.set(node.clone())
        .map_err(|_| anyhow::anyhow!("Already running"))?;
    node.set_clipboard_history_enabled(v["history"] == true)?;
    emit(snapshot(&node)?);
    relay_state(&node, None);
    loop {
        match stream.recv().await {
            Ok(e) => {
                if let Err(err) = event(&node, e) {
                    error(err)
                }
            }
            Err(tokio::sync::broadcast::error::RecvError::Lagged(_)) => emit(snapshot(&node)?),
            Err(_) => return Ok(()),
        }
    }
}

#[cfg(test)]
mod tests;
async fn command(v: V) -> Result<()> {
    let n = NODE.get().ok_or_else(|| anyhow::anyhow!("Starting"))?;
    let op = field(&v, "op");
    let id = field(&v, "peer");
    let peer = || -> Result<DeviceId> { Ok(id.parse()?) };
    let text = field(&v, "text");
    let key = field(&v, "key");
    let on = v["on"] == true;
    let rows = |items: Vec<V>| {
        emit(
            json!({"type":"rows","peer":id,"title":op,"items":items,"text":text,"request":v["request"]}),
        )
    };
    match op.as_str(){
        "qr"=>{n.set_discovery_fast(true);emit(json!({"type":"qr","text":n.pairing_start_qr().await?.to_uri()}))},
        "nearby"=>n.pairing_start_nearby(peer()?).await?,
        "answer"=>n.pairing_answer(&peer()?,&text,on)?,
        "cancel"=>{n.set_discovery_fast(false);n.pairing_cancel()},
        "refresh"=>emit(snapshot(n)?),
        "reconnectNow"=>{n.refresh().await;emit(snapshot(n)?)},
        "networkChanged"=>n.network_changed().await,
        "finderOpen"=>{let device=peer()?;tokio::task::spawn_blocking(move||finder::open(device)).await?;},
        "finderEject"=>{let device=peer()?;tokio::task::spawn_blocking(move||finder::eject(device)).await?;},
        "away"=>{n.set_away_mode(on);relay_state(n,None);},
        "relays"=>relay_state(n,None),
        "probeRelays"=>{
            if n.away_mode() {let probes=n.check_relays().await;relay_state(n,Some(probes));}
            else {relay_state(n,None)}
        },
        "editRelay"=>{
            use nl::relays::RelayEdit;
            let edit=match key.as_str() {
                "add"=>RelayEdit::Add,"remove"=>RelayEdit::Remove,
                "enable"=>RelayEdit::Enable,"disable"=>RelayEdit::Disable,
                _=>bail!("Unknown relay action")
            };
            if let Err(e)=n.edit_relay(&text,edit){emit(json!({"type":"relayError","text":e.to_string()}))}
            else {relay_state(n,None)}
        },
        "webcamStart"=>{
            let height = if v["size"]==1080 {1080} else {720};
            let options=nl::WebcamStart {
                camera:key,width:height*16/9,height,fps:30,
                bitrate:if height==1080 {8_000_000} else {4_000_000},
            };
            if n.webcam_start(peer()?,options).await.is_err(){
                emit(json!({"type":"webcamFailed","peer":id}));
            }
        },
        "webcamStop"=>n.webcam_stop(peer()?).await,
        "webcamKeyframe"=>n.webcam_keyframe(peer()?).await,
        "journal"=>{
            let query=nl::TimelineQuery {
                device:Some(peer()?),
                kind:nl::TimelineKind::from_str_opt(&key),
                search:(!text.trim().is_empty()).then_some(text),
                offset:v["offset"].as_u64().unwrap_or(0) as u32,
                limit:50,
            };
            let page=n.timeline_page(&query)?;
            let items=page.entries.into_iter().map(|entry|{
                let note=entry.ref_id.as_deref().and_then(|r|r.strip_prefix("chat:"));
                json!({"id":entry.id.to_string(),"state":entry.kind.as_str(),"title":entry.title,
                    "text":entry.detail,"date":entry.timestamp.saturating_mul(1000),"outgoing":!entry.incoming,
                    "thread":note,"total":entry.size_bytes,
                    "clipID":if entry.clip_available {entry.ref_id.as_deref()} else {None}})
            }).collect::<Vec<_>>();
            emit(json!({"type":"journal","peer":id,"items":items,"request":v["request"],"on":page.has_more}));
        },
        "note"=>{n.send_chat(peer()?,text).await?;},
        "editNote"=>n.edit_chat(peer()?,key,text).await?,
        "deleteNote"=>n.delete_chat(peer()?,key).await?,
        "rotate"=>n.mirror_rotate(peer()?,on).await?,
        "readSMS"=>{
            let device=peer()?;
            if on {n.sms_mark_read(device,key).await?}
            else {n.sms_mark_unread(device,key,None).await?}
            emit(json!({"type":"smsChanged","peer":id}));
        },
        "storageName"=>{
            let child=|name:&str| -> Result<String>{
                if name.trim().is_empty() || matches!(name,"."|"..") || name.contains(['/','\\','\0']) {
                    bail!("Invalid name")
                }
                Ok(if text.is_empty(){name.to_owned()}else{format!("{text}/{name}")})
            };
            let target=child(&field(&v,"name"))?;
            if key.is_empty() {n.storage_mkdir(peer()?,target).await?}
            else {n.storage_rename(peer()?,child(&key)?,target,false).await?}
            emit(json!({"type":"storageChanged","peer":id,"text":text}));
        },
        "screenPower"=>n.mirror_power(peer()?,on,v["screenOff"]==true).await?,
        "ask"=>{n.ask_peer(peer()?,&text).await?;emit(json!({"type":"asked","peer":id}))},
        "diagnose"=>{
            let test=n.link_test(peer()?,false).await?;
            let mut details=format!("{:?} · P50 {:.1} ms · P95 {:.1} ms · {}/{}",test.path,test.rtt_p50_ms,test.rtt_p95_ms,test.samples,test.samples+test.lost);
            if let (Some(up),Some(down))=(test.up_mbps,test.down_mbps){details+=&format!("\n↑ {up:.1} Mbps · ↓ {down:.1} Mbps");}
            emit(json!({"type":"diagnosis","peer":id,"text":details}))
        }
        "unpair"=>n.unpair(peer()?).await?,
        "reconnect"=>n.set_reconnect(peer()?,on)?,
        "permission"=>{n.set_device_toggle(peer()?,&key,on)?;emit(snapshot(n)?)},
        "ring"=>n.ring(peer()?,on).await?,
        "silence"=>n.stop_ringing().await,
        "mic"=>if on{n.mic_start(peer()?).await?}else{n.mic_stop(peer()?).await},
        "link"=>n.open_link(peer()?,text).await?,
        "copy"=>{n.send_clipboard_private(peer()?,text).await?;emit(json!({"type":"copied","peer":id}))},
        "autoCopy"=>{
            let device=peer()?;
            if !n.proximity_pauses_clipboard(device) {
                let result=if n.peer_offers(device,cap::CLIP_NO_HISTORY) {
                    n.send_clipboard_rich_with_options(device,text,None,None,true,true).await
                }else{n.send_clipboard_private(device,text).await};
                if result.is_err(){emit(json!({"type":"syncFailed","peer":id}))}
            }
        },
        "chatThreads"=>rows(n.chat_threads(peer()?).into_iter().map(|c|json!({
            "id":c.thread_id,"thread":c.thread_id,"noticeKey":c.notification_key,"stored":true,
            "package":c.app,"title":c.title,"subtitle":c.app_name,"date":c.updated_ms,
            "text":c.snippet,"unread":c.unread,"lines":[],
            "active":c.active,"replyable":c.active && c.reply_action_id.is_some(),
            "photo":c.avatar.map(|b|STANDARD.encode(b)),"icon":c.app_icon.map(|b|STANDARD.encode(b))
        })).collect()),
        "chatMessages"=>rows(n.chat_messages(peer()?,&text,500).iter().map(|m|json!({
            "id":m.id.to_string(),"title":m.sender,"text":m.text,"date":m.time_ms,"outgoing":m.self_sent
        })).collect()),
        "chatRead"=>{n.mark_chat_thread_read(peer()?,&key);},
        "chatReply"=>n.reply_chat_thread(peer()?,&key,text).await?,
        "historySetting"=>n.set_clipboard_history_enabled(on)?,
        "clearHistory"=>n.clear_clipboard_history()?,
        "restore"=>n.copy_clipboard_history(&key)?,
        "history"=>rows(n.clipboard_history(None).iter().take(50).map(|x|json!({"id":x.id,"title":x.device_name,"text":x.mime.as_ref().unwrap_or(&x.text)})).collect()),
        "dismiss"=>n.dismiss_notification(peer()?,key).await?,
        "action"=>n.run_notification_action(peer()?,key,field(&v,"action"),(!text.is_empty()).then_some(text)).await?,
        "media"=>n.media_command(peer()?,key,match text.as_str(){"play"=>nl::MediaAction::Play,"pause"=>nl::MediaAction::Pause,"next"=>nl::MediaAction::Next,"previous"=>nl::MediaAction::Previous,_=>bail!("Unsupported action")},None).await?,
        "toggle"=>{
            let value=if key=="ringer" {nl::PhoneToggleValue::Mode(text)}
                else if let Some(level)=v["level"].as_u64(){nl::PhoneToggleValue::Level(level.min(100) as u8)}
                else{nl::PhoneToggleValue::Bool(on)};
            n.set_phone_toggle(peer()?,key,value).await?
        },
        "send"=>{
            let paths:Vec<PathBuf>=serde_json::from_value(v["paths"].clone())?;
            let files=tokio::task::spawn_blocking(move||nl::outgoing_paths(&paths)).await??;
            n.send_files(peer()?,files).await?;
        }
        "pause"=>n.pause_transfer(&key),
        "resume"=>n.resume_transfer(&key),
        "stop"=>n.cancel_transfer(&key),
        "accept"=>{n.accept_transfer(&key);},
        "storage"=>rows(n.storage_list(peer()?,text.clone()).await?.iter().map(|x|json!({"id":x.name,"title":x.name,"folder":x.is_dir,"total":x.size})).collect()),
        "sync"=>sync::copy_missing(n,peer()?,text,key.into()).await?,
        "download"=>{n.storage_download(peer()?,text,PathBuf::from(&key)).await?;emit(json!({"type":"saved","text":key}));},
        "albums"=>{
            let albums=n.photo_albums(peer()?).await?;
            rows(albums.iter().map(|x|json!({"id":x.id,"title":x.name,"subtitle":x.count.to_string(),"cover":x.cover})).collect());
            let covers=albums.iter().filter_map(|a|a.cover.clone()).collect::<Vec<_>>();
            for batch in covers.chunks(16){
                if let Ok(thumbs)=n.photo_thumbs(peer()?,batch.to_vec()).await {
                    let items=thumbs.iter().map(|x|json!({"id":x.id,"text":STANDARD.encode(&x.data)})).collect::<Vec<_>>();
                    emit(json!({"type":"thumbs","peer":id,"request":v["request"],"items":items}));
                }
            }
        },
        "photos"=>{
            let before=v["before"].as_i64().map(|date|(date,key.clone()));
            let photos=n.photo_list(peer()?,Some(text.clone()),before,100).await?;
            let items=photos.iter().map(|x|json!({"id":x.id,"title":x.name,"total":x.size,"date":x.date})).collect::<Vec<_>>();
            rows(items);
            for batch in photos.chunks(16){
                let thumbs=n.photo_thumbs(peer()?,batch.iter().map(|x|x.id.clone()).collect()).await?;
                let items=thumbs.iter().map(|x|json!({"id":x.id,"text":STANDARD.encode(&x.data)})).collect::<Vec<_>>();
                emit(json!({"type":"thumbs","peer":id,"request":v["request"],"items":items}));
            }
        }
        "fetch"=>{n.fetch_photo(peer()?,key).await?;},
        "calls"=>rows(n.call_log(peer()?,None,100).await?.iter().map(|x|json!({"id":x.id,"title":x.name,"subtitle":x.number,"text":x.direction,"date":x.date,"duration":x.duration,"photo":x.photo.as_ref().map(|p|STANDARD.encode(p))})).collect()),
        "contacts"=>rows(n.contacts(peer()?,(!text.is_empty()).then(||text.clone()),0,100).await?.iter().map(|x|json!({"id":x.id,"title":x.name,"subtitle":x.numbers.first().map(|z|&z.number),"addresses":x.numbers.iter().map(|z|&z.number).collect::<Vec<_>>(),"photo":x.photo.as_ref().map(|p|STANDARD.encode(p))})).collect()),
        "dial"=>n.call_dial(peer()?,text,None).await?,
        "call"=>{
            use nl::CallCommand as C;
            let control=match field(&v,"action").as_str(){
                "answer"=>C::Answer,
                "decline"|"end"=>C::Decline,
                "silence"=>C::Silence,
                "mute"=>C::Mute(on),
                "speaker"=>C::Speaker(on),
                "hold"=>C::Hold(on),
                "tone" if text.len()==1 && "1234567890*#".contains(&text)=>C::Dtmf(text.as_bytes()[0] as char),
                _=>bail!("Invalid call control")
            };
            n.call_command(peer()?,key,control).await?
        },
        "apps"=>rows(n.mirror_apps(peer()?).await?.iter().map(|x|json!({
            "id":x.pkg,"package":x.pkg,"title":x.label,"icon":x.icon.as_ref().map(|bytes|STANDARD.encode(bytes))
        })).collect()),
        "mirror"|"end"|"keyframe"|"input"=>stream::handle(n,peer()?,&v).await?,
        "threads"=>rows(n.sms_threads(peer()?,100).await?.iter().map(|x|json!({"id":x.id,"title":x.names.iter().filter(|s|!s.is_empty()).cloned().collect::<Vec<_>>().join(", "),"subtitle":x.addresses.join(", "),"text":x.snippet,"addresses":x.addresses,"date":x.date,"unread":x.unread,"photo":x.photo.as_ref().map(|p|STANDARD.encode(p))})).collect()),
        "messages"=>rows(n.sms_messages(peer()?,text.clone(),None,100).await?.iter().map(|x|json!({"id":x.id,"title":x.address,"text":x.body,"date":x.date,"outgoing":x.outgoing,"parts":x.parts})).collect()),
        "part"=>{
            let (_,bytes)=n.sms_part(peer()?,key).await?;
            let mut file=std::fs::OpenOptions::new().write(true).create_new(true).open(&text)?;
            std::io::Write::write_all(&mut file,&bytes)?;
            emit(json!({"type":"saved","text":text}))
        }
        "sms"=>{
            let addresses:Vec<String>=serde_json::from_value(v["addresses"].clone())?;
            let mut attachments=vec![];
            if !key.is_empty(){
                use std::io::Read;
                let limit=nectarlink_protocol::messages::sms::MAX_ATTACHMENT_BYTES;
                let mut data=Vec::new();
                std::fs::File::open(key)?.take(limit as u64+1).read_to_end(&mut data)?;
                if data.len()>limit{bail!("MMS image exceeds 900 KiB")}
                let mime=if data.starts_with(b"\x89PNG\r\n\x1a\n"){"image/png"}else if data.starts_with(b"\xff\xd8\xff"){"image/jpeg"}else{bail!("Select a PNG or JPEG")};
                attachments.push(nl::SmsAttachment{mime:mime.into(),data});
            }
            if addresses.len()>1{
                if !n.peer_offers(peer()?,cap::SMS_GROUP){bail!("Group MMS not supported")}
                n.send_group_sms(peer()?,addresses,text,attachments,None).await?
            }else{
                n.send_sms_with_attachments(peer()?,addresses,text,attachments).await?
            }
        }
        "shutdown"=>{tokio::task::spawn_blocking(finder::shutdown).await?;n.shutdown().await;emit(json!({"type":"stopped"}))},
        _=>bail!("Unknown command")
    }
    Ok(())
}
fn error(e: anyhow::Error) {
    emit(json!({"type":"error","text":e.to_string()}))
}

/// # Safety
/// Input is a NUL-terminated UTF-8 command. Callback must remain valid for process lifetime.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn gc_command(input: *const c_char, callback: Callback) {
    let Ok(v) = serde_json::from_slice::<V>(unsafe { CStr::from_ptr(input) }.to_bytes()) else {
        return;
    };
    let (rt, _) = ENGINE.get_or_init(|| {
        (
            tokio::runtime::Builder::new_multi_thread()
                .worker_threads(3)
                .enable_all()
                .build()
                .unwrap(),
            callback,
        )
    });
    if v["op"] == "input" || v["op"] == "call" {
        // Preserve touch down/move/up order even on a multithreaded runtime.
        static INPUT: OnceLock<tokio::sync::mpsc::UnboundedSender<V>> = OnceLock::new();
        static CALL: OnceLock<tokio::sync::mpsc::UnboundedSender<V>> = OnceLock::new();
        let lane = if v["op"] == "call" { &CALL } else { &INPUT };
        let sender = lane.get_or_init(|| {
            let (tx, mut rx) = tokio::sync::mpsc::unbounded_channel();
            rt.spawn(async move {
                while let Some(cmd) = rx.recv().await {
                    if let Err(e) = command(cmd).await {
                        error(e)
                    }
                }
            });
            tx
        });
        let _ = sender.send(v);
        return;
    }
    rt.spawn(async move {
        let ticket=v["inbox"].as_str().map(String::from);
        let request=v["request"].as_str().map(String::from);
        let peer=field(&v,"peer");
        let op=field(&v,"op");
        let r = if v["op"] == "start" {
            start(v).await
        } else {
            command(v).await
        };
        if op=="journal" {
            if let Err(e)=r {emit(json!({"type":"journal","peer":peer,"request":request,"text":e.to_string()}))}
        } else if matches!(op.as_str(),"note"|"editNote"|"deleteNote") {
            emit(json!({"type":"noteReceipt","peer":peer,"title":op,"text":r.err().map(|e|e.to_string())}));
        } else if let Some(ticket)=ticket {
            if r.is_err() || matches!(op.as_str(),"action"|"sms"|"chatReply"){
                emit(json!({"type":"receipt","request":ticket,"peer":peer,"title":op,"text":r.err().map(|e|e.to_string())}));
            }
        } else if let Err(e) = r {
            error(e)
        }
    });
}
