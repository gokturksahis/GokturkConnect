use super::*;
use std::sync::mpsc;
use std::time::Duration;

static TX: OnceLock<mpsc::Sender<V>> = OnceLock::new();
extern "C" fn receive(raw: *const c_char) {
    let bytes = unsafe { CStr::from_ptr(raw) }.to_bytes();
    let _ = TX
        .get()
        .unwrap()
        .send(serde_json::from_slice(bytes).unwrap());
}
fn submit(v: V) {
    let input = CString::new(v.to_string()).unwrap();
    unsafe { gc_command(input.as_ptr(), receive) }
}
#[test]
fn mirror_defaults_are_protocol_valid() {
    for session in [0, 37] {
        let mut v =
            json!({"max_size":1440,"fps":120,"bitrate":12000000,"audio":false,"session":session});
        if session != 0 {
            v["app"] = json!("app.example.test")
        }
        let options: nl::MirrorStart = serde_json::from_value(v).unwrap();
        assert!(options.is_valid());
    }
}

#[test]
fn ffi_pair_ring_transfer_unpair() {
    let root = tempfile::tempdir().unwrap();
    let (tx, rx) = mpsc::channel();
    TX.set(tx).unwrap();
    let until = |kind: &str| {
        let deadline = std::time::Instant::now() + Duration::from_secs(20);
        loop {
            let v = rx
                .recv_timeout(deadline.saturating_duration_since(std::time::Instant::now()))
                .unwrap();
            assert_ne!(v["type"], "error", "{}", v["text"]);
            if v["type"] == kind {
                return v;
            }
        }
    };
    submit(
        json!({"op":"start","name":"Mac","version":"15","dir":root.path().join("mac"),"downloads":root.path().join("downloads")}),
    );
    let mac: DeviceId = field(&until("snapshot"), "text").parse().unwrap();
    let relays=until("relays");
    assert_eq!(relays["on"],false);
    assert!(!relays["items"].as_array().unwrap().is_empty());
    submit(json!({"op":"editRelay","key":"add","text":"https://example.invalid"}));
    assert!(until("relays")["items"].as_array().unwrap().iter().any(|i|i["id"]=="https://example.invalid/"));
    submit(json!({"op":"editRelay","key":"remove","text":"https://example.invalid"}));
    assert_eq!(until("relays")["items"],relays["items"]);
    submit(json!({"op":"qr"}));
    let link = field(&until("qr"), "text");
    let runtime = Runtime::new().unwrap();
    runtime.block_on(async {
        let info = nl::DeviceInfo {
            name: "Phone".into(),
            kind: nl::DeviceKind::Phone,
            os: "android".into(),
            os_ver: "15".into(),
            model: None,
            screen: None,
            accent: None,
            install_id: None,
        };
        let mut cfg = nl::NodeConfig::new(root.path().join("phone"), info, "0.1.7");
        cfg.key_protector = Some(Arc::new(nl::PlainKeyProtector));
        cfg.lan_discovery = false;
        cfg.downloads_dir = Some(root.path().join("received"));
        cfg.capabilities.push(cap::CLIP_WRITE.into());
        cfg.capabilities.extend([cap::STORAGE_READ.into(),cap::STORAGE_WRITE.into()]);
        let phone = Node::start(cfg, Arc::new(Mac)).await.unwrap();
        let mut events = phone.events();
        phone.pairing_join(&link).await.unwrap();
        let id = phone.device_id().to_string();
        loop {
            let v = until("snapshot");
            let d = &v["devices"][0];
            if d["online"] == true {
                assert_eq!(d["id"], id);
                assert!(
                    d["features"]
                        .as_array()
                        .unwrap()
                        .contains(&json!("device.find_phone"))
                );
                break;
            }
        }
        if std::env::var_os("TEST_FINDER_MOUNT").is_some() {
            phone.set_device_toggle(mac,"storage",true).unwrap();
            let peer=phone.device_id();
            let mac_node=NODE.get().unwrap();
            mac_node.set_device_toggle(peer,"storage",true).unwrap();
            tokio::time::timeout(Duration::from_secs(5),async {
                while mac_node.capabilities(peer).unwrap().state("files.storage")!=Some(F::Available) {
                    tokio::time::sleep(Duration::from_millis(100)).await;
                }
            }).await.unwrap();
            submit(json!({"op":"finderOpen","peer":id}));
            let mounted=PathBuf::from(field(&until("finderReady"),"text"));
            let listed=std::fs::read_dir(&mounted).map(|entries|entries.flatten().any(|e|e.file_name()=="Camera"));
            submit(json!({"op":"finderEject","peer":id}));
            until("finderClosed");
            assert!(listed.unwrap() && !mounted.exists());
        }
        submit(json!({"op":"ring","peer":id,"on":true}));
        tokio::time::timeout(Duration::from_secs(10), async {
            while !matches!(events.recv().await.unwrap(),E::Ring{device,on:true} if device==mac) {}
        })
        .await
        .unwrap();
        let payload = vec![0x5a; 1_100_000];
        let folder = root.path().join("folder");
        std::fs::create_dir(&folder).unwrap();
        std::fs::write(folder.join("test.bin"), &payload).unwrap();
        submit(json!({"op":"send","peer":id,"paths":[folder]}));
        loop {
            let msg = until("transfer");
            let item = &msg["items"][0];
            assert_ne!(item["subtitle"], "Failed");
            if item["subtitle"] == "Done" {
                break;
            }
        }
        assert_eq!(
            std::fs::read(root.path().join("received/folder/test.bin")).unwrap(),
            payload
        );
        phone
            .send_clipboard_private(mac, "private test value".into())
            .await
            .unwrap();
        assert_eq!(until("private")["text"], "private test value");
        command(json!({"op":"networkChanged"})).await.unwrap();
        submit(json!({"op":"autoCopy","peer":id,"text":"automatic test value"}));
        assert_eq!(until("private")["text"], "automatic test value");
        submit(json!({"op":"note","peer":id,"text":"Mac to Android"}));
        assert!(until("noteReceipt")["text"].is_null());
        let notes = nl::TimelineQuery {
            device: Some(mac),
            kind: Some(nl::TimelineKind::Message),
            limit: 10,
            ..Default::default()
        };
        let received = phone.timeline_page(&notes).unwrap();
        assert_eq!(received.entries[0].detail, "Mac to Android");
        assert!(received.entries[0].incoming);
        let reply = phone.send_chat(mac, "Android to Mac".into()).await.unwrap();
        submit(json!({"op":"journal","key":"message","peer":id,"request":"notes"}));
        let page = until("journal");
        assert_eq!(page["items"][0]["thread"], reply);
        assert_eq!(page["items"][0]["outgoing"], false);
        let sent = &page["items"][1]["thread"];
        submit(json!({"op":"editNote","peer":id,"key":sent,"text":"Updated note"}));
        assert!(until("noteReceipt")["text"].is_null());
        submit(json!({"op":"journal","peer":id,"text":"Updated note","request":"search"}));
        assert_eq!(until("journal")["items"][0]["thread"], *sent);
        submit(json!({"op":"deleteNote","peer":id,"key":sent}));
        assert!(until("noteReceipt")["text"].is_null());
        submit(json!({"op":"journal","peer":id,"key":"message","request":"afterDelete"}));
        assert_eq!(until("journal")["items"].as_array().unwrap().len(), 1);
        let notice: nl::Notification = serde_json::from_value(json!({
            "key":"app:1","app":"test.chat","app_name":"Chat","when":1000,
            "actions":[{"id":"reply","title":"Reply","reply":true}],
            "conversation":{"v":1,"title":"Test","group":false,
                "messages":[{"sender":"Test","time":1000,"text":"First"}]}
        }))
        .unwrap();
        let thread = NODE
            .get()
            .unwrap()
            .upsert_chat_notification(phone.device_id(), &notice, false)
            .unwrap()
            .unwrap();
        submit(json!({"op":"chatThreads","peer":id,"request":"list"}));
        let list = until("rows");
        assert_eq!(list["items"][0]["thread"], thread);
        assert_eq!(list["items"][0]["replyable"], true);
        submit(json!({"op":"chatMessages","peer":id,"request":"read","text":thread}));
        assert_eq!(until("rows")["items"][0]["text"], "First");
        submit(json!({"op":"permission","peer":id,"key":"files","on":false}));
        loop {
            let v = until("snapshot");
            let d = &v["devices"][0];
            if d["toggles"]["files"] == false {
                assert!(
                    !d["features"]
                        .as_array()
                        .unwrap()
                        .contains(&json!("files.send"))
                );
                break;
            }
        }
        submit(json!({"op":"unpair","peer":id}));
        while until("snapshot")["devices"] != json!([]) {}
        submit(json!({"op":"qr"}));
        let link = field(&until("qr"), "text");
        let joining = phone.clone();
        let task = tokio::spawn(async move { joining.pairing_join_compared(&link).await });
        let challenge = until("code");
        let code = field(&challenge, "text");
        assert_eq!(code.len(), 6);
        assert!(code.bytes().all(|x| x.is_ascii_digit()));
        let other = tokio::time::timeout(Duration::from_secs(10), async {
            loop {
                if let E::Pairing(P::SasCode { code, .. }) = events.recv().await.unwrap() {
                    return code;
                }
            }
        })
        .await
        .unwrap();
        assert_eq!(other, code);
        phone.pairing_answer(&mac, &other, true).unwrap();
        submit(json!({"op":"answer","peer":id,"text":code,"on":true}));
        task.await.unwrap().unwrap();
        assert_eq!(until("paired")["peer"], id);
        phone.shutdown().await;
    });
    submit(json!({"op":"shutdown"}));
    until("stopped");
}
