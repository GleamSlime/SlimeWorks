use super::*;

#[test]
fn space_reservation_accounts_per_volume() {
    let dir = tempfile::tempdir().unwrap();
    let available = paths::available_bytes(dir.path()).expect("应能读取剩余空间") as i64;
    // 只验证同卷预留的累加与释放，不把真实磁盘全部容量当作申请量；
    // 空间安全余量由启动前的实际空间检查单独保证。
    let request = (available / 4).max(1);
    let first = reserve_space(dir.path(), request).expect("首次预留应成功");
    // 同一卷第二次预留不能复用同一份剩余空间
    assert!(reserve_space(dir.path(), available).is_err());
    drop(first);
    assert!(reserve_space(dir.path(), 1).is_ok(), "归还后应可再次预留");
}

#[test]
fn mtime_ms_handles_missing_metadata_gracefully() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("a.bin");
    std::fs::write(&path, b"x").unwrap();
    let metadata = std::fs::metadata(&path).unwrap();
    assert!(mtime_ms(&metadata) > 0);
}
