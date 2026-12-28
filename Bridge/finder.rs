// SPDX-License-Identifier: GPL-3.0-or-later
//! On-demand adapter for the pinned NectarLink desktop NetFS implementation.
use super::{ENGINE, NODE, emit, json};
use nectarlink_core::{DeviceId, FeatureState, Node, StorageEntry};
use std::{
    collections::HashMap,
    ffi::{CString, c_char, c_void},
    fs,
    io::{BufRead, BufReader, Read, Write},
    net::{SocketAddr, TcpListener, TcpStream},
    os::unix::fs::DirBuilderExt,
    path::{Path, PathBuf},
    process::{Command, Stdio},
    sync::{
        Arc, Mutex, MutexGuard, OnceLock,
        atomic::{AtomicBool, AtomicU64, AtomicUsize, Ordering},
    },
    time::{Duration, Instant},
};
use unicode_normalization::UnicodeNormalization;

#[rustfmt::skip]
#[path = "../upstream/desktop/app/src/mac/storage/mount.rs"]
mod mount;
#[rustfmt::skip]
#[path = "../upstream/desktop/app/src/mac/storage/server.rs"]
mod server;
#[rustfmt::skip]
#[path = "../upstream/desktop/app/src/mac/storage/webdav.rs"]
mod webdav;
#[cfg(test)]
#[rustfmt::skip]
#[path = "../upstream/desktop/app/src/mac/storage/tests.rs"]
mod tests;
use mount::*;
use server::*;
use webdav::*;

const MAX_CACHED_DIRS: usize = 64;
const STREAM_READ_CHUNK_BYTES: usize = 64 * 1024;
const MAX_HEADER_BYTES: usize = 64 * 1024;
const MAX_CONTROL_BODY_BYTES: usize = 1024 * 1024;
const MAX_PUT_BODY_BYTES: u64 = 16 * 1024 * 1024 * 1024;
const MAX_CONNECTIONS: usize = 32;
const MAX_NEW_CONNECTIONS: usize = 16;
const LOGIN_TIMEOUT: Duration = Duration::from_secs(5);
const CONN_IO_TIMEOUT: Duration = Duration::from_secs(30);

static DATA: OnceLock<PathBuf> = OnceLock::new();
static MOUNTS: std::sync::LazyLock<Mutex<HashMap<DeviceId, Arc<MountedDevice>>>> =
    std::sync::LazyLock::new(Default::default);
static CLOSING: AtomicBool = AtomicBool::new(false);

mod core_host {
    use super::*;
    pub struct Host {
        pub runtime: tokio::runtime::Handle,
    }
    pub fn host() -> Host {
        Host {
            runtime: ENGINE.get().unwrap().0.handle().clone(),
        }
    }
    pub fn node() -> Option<Node> {
        NODE.get().cloned()
    }
    pub fn try_data_dir() -> Option<PathBuf> {
        DATA.get().cloned()
    }
}

fn lock<T>(value: &Mutex<T>) -> MutexGuard<'_, T> {
    value.lock().unwrap_or_else(|e| e.into_inner())
}

fn find_named<'a>(entries: &'a [StorageEntry], name: &str) -> Option<&'a StorageEntry> {
    let key = |s: &str| s.trim_matches('/').nfc().collect::<String>().to_lowercase();
    let target = key(name);
    entries
        .iter()
        .find(|e| e.name.trim_matches('/') == name)
        .or_else(|| entries.iter().find(|e| key(&e.name) == target))
}

#[derive(Default)]
struct DirCache {
    dirs: HashMap<String, (Instant, Arc<Vec<StorageEntry>>)>,
}
impl DirCache {
    fn get_dir(&mut self, path: &str) -> Option<Arc<Vec<StorageEntry>>> {
        self.dirs
            .get(path)
            .filter(|(time, _)| time.elapsed() < Duration::from_secs(15))
            .map(|(_, entries)| entries.clone())
    }
    fn insert_dir(&mut self, path: String, entries: Arc<Vec<StorageEntry>>) {
        if self.dirs.len() >= MAX_CACHED_DIRS {
            if let Some(old) = self
                .dirs
                .iter()
                .min_by_key(|(_, v)| v.0)
                .map(|(k, _)| k.clone())
            {
                self.dirs.remove(&old);
            }
        }
        self.dirs.insert(path, (Instant::now(), entries));
    }
    fn invalidate(&mut self, _: &str) {
        self.dirs.clear();
    }
}

struct MountedDevice {
    device: DeviceId,
    mount_path: PathBuf,
    port: u16,
    auth_user: String,
    auth_pass: String,
    expected_auth: String,
    stop: Arc<AtomicBool>,
    dir_cache: Arc<Mutex<DirCache>>,
    mounted_at: Mutex<Option<Instant>>,
    died_at: Mutex<Option<Instant>>,
    mount_error: Mutex<Option<i32>>,
}

// Preserve the NetFS status for the UI without logging credentials or paths.
fn netfs_mount_webdav(port: u16, path: &Path, user: &str, pass: &str) -> Result<(), i32> {
    let result = mount::netfs_mount_webdav(port, path, user, pass);
    if let Err(status) = result {
        if let Some(m) = lock(&MOUNTS).values().find(|m| m.port == port) {
            *lock(&m.mount_error) = Some(status);
        }
    }
    result
}

pub fn init(path: PathBuf) {
    let _ = DATA.set(path);
}
pub fn invalidate(device: DeviceId) {
    if let Some(m) = lock(&MOUNTS).get(&device) {
        lock(&m.dir_cache).dirs.clear();
    }
}
fn mounts_again(gone: bool, just_connected: bool, wanted: bool) -> bool {
    gone && (just_connected || wanted)
}
fn close(m: &MountedDevice) {
    if is_webdav_mount(&m.mount_path) {
        unmount_path(&m.mount_path);
    }
    m.stop.store(true, Ordering::Release);
    wake_listener(m.port);
    let _ = fs::remove_dir(&m.mount_path);
}
pub fn eject(device: DeviceId) {
    let mut mounts = lock(&MOUNTS);
    if let Some(m) = mounts.remove(&device) {
        close(&m)
    }
    emit(json!({"type":"finderClosed","peer":device.to_string()}));
}
pub fn shutdown() {
    CLOSING.store(true, Ordering::Release);
    for (_, mount) in lock(&MOUNTS).drain() {
        close(&mount)
    }
}

fn mount_device(device: DeviceId) -> anyhow::Result<Arc<MountedDevice>> {
    let mut mounts = lock(&MOUNTS);
    let node = NODE.get().ok_or_else(|| anyhow::anyhow!("Offline"))?;
    anyhow::ensure!(
        !CLOSING.load(Ordering::Acquire)
            && node.capabilities(device)?.state("files.storage") == Some(FeatureState::Available),
        "No storage access"
    );
    if let Some(m) = mounts.get(&device) {
        let gone = lock(&m.died_at).is_some()
            || (lock(&m.mounted_at).is_some() && !is_webdav_mount(&m.mount_path));
        if !mounts_again(gone, false, true) {
            return Ok(m.clone());
        }
        close(m);
        mounts.remove(&device);
    }
    let phone = node
        .paired_devices()?
        .into_iter()
        .find(|p| p.id == device)
        .ok_or_else(|| anyhow::anyhow!("Not paired"))?;
    let name: String = phone
        .info
        .name
        .chars()
        .filter(|c| c.is_alphanumeric() || matches!(c, ' ' | '-' | '_'))
        .take(40)
        .collect();
    // NetAuthSysAgent rejects mount points in TCC-protected Application Support.
    // Use a user-visible sibling of Documents, never a directory containing app state.
    #[cfg(not(test))]
    let base = PathBuf::from(std::env::var_os("HOME").ok_or_else(|| anyhow::anyhow!("Missing home directory"))?)
        .join("GokturkConnect Drives");
    #[cfg(test)]
    let base = DATA.get().unwrap().join("GokturkConnect Drives");
    anyhow::ensure!(base.is_absolute() && !base.is_symlink(), "Invalid mount directory");
    fs::DirBuilder::new()
        .mode(0o700)
        .recursive(true)
        .create(&base)?;
    anyhow::ensure!(!base.is_symlink(), "Invalid mount directory");
    let mount_path = base.join(format!("{} - {}", name.trim(), device.short()));
    anyhow::ensure!(!mount_path.is_symlink(), "Invalid mount point");
    if is_webdav_mount(&mount_path) {
        clear_stale_mount(&mount_path)
    }
    fs::DirBuilder::new()
        .mode(0o700)
        .recursive(true)
        .create(&mount_path)?;
    anyhow::ensure!(
        fs::read_dir(&mount_path)?.next().is_none(),
        "Mount point not empty"
    );
    let listener = TcpListener::bind(("127.0.0.1", 0))?;
    let (auth_user, auth_pass) = generate_mount_credentials();
    let m = Arc::new(MountedDevice {
        device,
        mount_path,
        port: listener.local_addr()?.port(),
        expected_auth: format_basic_auth(&auth_user, &auth_pass),
        auth_user,
        auth_pass,
        stop: Default::default(),
        dir_cache: Default::default(),
        mounted_at: Default::default(),
        died_at: Default::default(),
        mount_error: Default::default(),
    });
    let worker = m.clone();
    std::thread::Builder::new()
        .name("finder-storage".into())
        .spawn(move || serve_and_mount(listener, &worker))?;
    mounts.insert(device, m.clone());
    Ok(m)
}
pub fn open(device: DeviceId) {
    if let Ok(m) = mount_device(device) {
        let start = Instant::now();
        while start.elapsed() < Duration::from_secs(20) && lock(&m.died_at).is_none() {
            if m.stop.load(Ordering::Acquire) {
                return;
            }
            if lock(&m.mounted_at).is_some() && is_webdav_mount(&m.mount_path) {
                emit(json!({"type":"finderReady","peer":device.to_string(),"text":m.mount_path}));
                return;
            }
            std::thread::sleep(Duration::from_millis(100));
        }
        let status = *lock(&m.mount_error);
        eject(device);
        emit(json!({"type":"finderFailed","peer":device.to_string(),"text":status.map(|s|s.to_string()).unwrap_or_else(||"timeout".into())}));
        return;
    }
    emit(json!({"type":"finderFailed","peer":device.to_string()}));
}
