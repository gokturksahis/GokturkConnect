use super::*;

fn safe(name: &str) -> bool {
    !name.is_empty() && !name.starts_with('.') && !name.contains(['/', '\\', ':', '\0'])
}

// A user-initiated, additive sync. Never follow a pre-existing symlink,
// replace a local file, or apply executable permissions from another device.
pub async fn copy_missing(n: &Node, peer: DeviceId, remote: String, dest: PathBuf) -> Result<()> {
    if !remote.split('/').all(safe) {
        bail!("Select a visible phone folder")
    }
    let root = dest.canonicalize()?;
    let mut queue = vec![(remote, root.clone(), 0)];
    let mut remaining = 10_000;
    while let Some((path, dir, depth)) = queue.pop() {
        if depth > 32
            || dir.symlink_metadata()?.is_symlink()
            || !dir.canonicalize()?.starts_with(&root)
        {
            bail!("Cannot sync this directory")
        }
        let folder = n.storage_list_folder(peer, &path).await?;
        if !folder.complete {
            bail!("Incomplete phone listing")
        }
        for item in folder.entries {
            if remaining == 0 {
                bail!("Sync limit: 10,000 items")
            }
            remaining -= 1;
            if !safe(&item.name) {
                continue;
            }
            let local = dir.join(&item.name);
            let child = format!("{path}/{}", item.name);
            let meta = match local.symlink_metadata() {
                Ok(meta) => Some(meta),
                Err(e) if e.kind() == std::io::ErrorKind::NotFound => None,
                Err(e) => return Err(e.into()),
            };
            if item.is_dir {
                if let Some(meta) = meta {
                    if !meta.is_dir() {
                        continue;
                    }
                } else {
                    std::fs::create_dir(&local)?
                }
                queue.push((child, local, depth + 1));
            } else if meta.is_none() {
                let temp = tempfile::tempdir_in(&dir)?;
                let staged = temp.path().join("download");
                n.storage_download(peer, child, staged.clone()).await?;
                std::fs::hard_link(staged, local)?;
            }
        }
    }
    emit(json!({"type":"saved","text":root}));
    Ok(())
}
#[cfg(test)]
#[test]
fn reject_paths_and_hidden_items() {
    for bad in [
        "",
        ".",
        "..",
        "/etc",
        "x/../../y",
        "file:part",
        ".ssh",
        "a\\b",
    ] {
        assert!(!safe(bad))
    }
    assert!(safe("Görüntü 1.jpg"))
}
