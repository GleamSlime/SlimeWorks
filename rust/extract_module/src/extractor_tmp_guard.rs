use std::path::PathBuf;

pub struct TmpBase(pub PathBuf);

impl std::ops::Deref for TmpBase {
    type Target = PathBuf;
    fn deref(&self) -> &PathBuf {
        &self.0
    }
}
impl AsRef<std::path::Path> for TmpBase {
    fn as_ref(&self) -> &std::path::Path {
        &self.0
    }
}
impl Drop for TmpBase {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

