//! 节点侧路径收口：客户端给的绝对路径必须落在「节点自己登记的目录」之下。
//!
//! 为什么必须有这一层：`/node/media?path=` 与 `/node/upload?dest=` 过去只校验
//! 「绝对路径 + 存在」，于是拿到授权码就等于能读走节点机器上的任意文件
//! （`/Users/x/.ssh/id_rsa`）、能往任意已存在目录写文件
//! （`~/.ssh/authorized_keys`）。授权码只回答「你是谁」，不回答「你能碰哪些路径」。
//!
//! 判定一律在 `canonicalize()` 之后做：不先解析符号链接与 `..`，
//! 前缀比较就是可以绕过的（库内放一个指向 `/etc` 的软链照样通过）。

use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, OnceLock};
use std::time::{Duration, Instant};

use super::handlers::novel_upload_dir;

/// 允许根之外的路径拒绝原因。
///
/// 刻意不带统一文案：调用方要把它翻译成各自 HTTP 语义（读取越界是 403，
/// 落点越界也是 403，但「目录不存在」在上传侧是 400、在读取侧是 404），
/// 由调用方逐变体映射比共用一句话更有用。
#[derive(Debug, PartialEq, Eq)]
pub enum PathDeny {
    /// 缺参数
    Missing,
    /// 含 NUL 或不是绝对路径
    Invalid,
    /// 路径不存在（canonicalize 失败）
    NotFound,
    /// 存在，但不在允许的根目录之下
    Outside,
}

/// 允许根的短 TTL 缓存。
///
/// 每份媒体请求都要判一次「路径在不在库内」，而集合目录只在导入/删除/重扫时变。
/// 每次请求都 canonicalize 几十个目录（每个都是一串 stat）不值得，
/// 但纯永久缓存会把「另一个进程改了库」或「刚导入的目录」永久判成越界，
/// 所以取折中：3 秒 TTL + 集合写路径显式失效。
const ROOTS_TTL: Duration = Duration::from_secs(3);

#[derive(Default, Clone)]
struct Cached {
    at: Option<Instant>,
    roots: Arc<Vec<PathBuf>>,
}

static READ_ROOTS: OnceLock<Mutex<Cached>> = OnceLock::new();
static UPLOAD_ROOTS: OnceLock<Mutex<Cached>> = OnceLock::new();

fn read_cache() -> &'static Mutex<Cached> {
    READ_ROOTS.get_or_init(|| Mutex::new(Cached::default()))
}

fn upload_cache() -> &'static Mutex<Cached> {
    UPLOAD_ROOTS.get_or_init(|| Mutex::new(Cached::default()))
}

/// 集合增删/重扫后调用，让下一次判定立刻看到新目录。
///
/// 失效失败（锁被毒）时不报错也不 panic：TTL 会自然把旧值换掉，
/// 最坏只是导入后有几秒读不到新目录。
pub fn invalidate_roots() {
    for cache in [read_cache(), upload_cache()] {
        if let Ok(mut guard) = cache.lock() {
            *guard = Cached::default();
        }
    }
}

/// 取快照，过期则重建。锁被毒时照常取值：缓存里的路径本身是可信的，
/// 只是可能旧了几毫秒。
fn snapshot(cache: &Mutex<Cached>, build: impl FnOnce() -> Vec<PathBuf>) -> Arc<Vec<PathBuf>> {
    let mut guard = cache
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner());
    let stale = guard.at.map(|at| at.elapsed() >= ROOTS_TTL).unwrap_or(true);
    if stale {
        guard.roots = Arc::new(build());
        guard.at = Some(Instant::now());
    }
    Arc::clone(&guard.roots)
}

/// 读取白名单：库目录 + 节点自身的数据目录 + 小说上传中转目录。
///
/// 数据目录里放的是节点自己产出的文件（小说封面、缩略图缓存），
/// 客户端按库内记录取它们属于正常流程。
/// 刻意**不含**系统临时目录：那是本机任意进程都能写的世界可写区，
/// 放开读取等于给白名单留一个后门。
pub fn read_roots() -> Arc<Vec<PathBuf>> {
    snapshot(read_cache(), fresh_read_roots)
}

/// 上传落点白名单：**只有**库目录与小说中转目录。
///
/// 刻意不含数据目录：那里有账本库、缩略图缓存、可被后续加载的模块文件。
/// 「能往库目录写」是产品需求，「能往应用自己的数据目录写」不是。
pub fn upload_dest_roots() -> Arc<Vec<PathBuf>> {
    snapshot(upload_cache(), fresh_upload_roots)
}

/// 收录一个候选根：解析失败（目录不存在/无权限）就跳过，不影响其它根可用。
fn push_root(roots: &mut Vec<PathBuf>, candidate: &Path) {
    let Ok(real) = candidate.canonicalize() else {
        return;
    };
    if !roots.contains(&real) {
        roots.push(real);
    }
}

/// 单测登记的额外根（**仅 `cfg(test)` 编译，发布产物里不存在这段代码**）。
///
/// 用例都在临时目录里造文件，而真实白名单来自集合登记表/数据目录，
/// 不给测试一个显式登记入口的话，用例就只能去写用户真实的应用数据目录。
/// 刻意不做成运行时开关或环境变量：那等于给生产留一个「放宽校验」的后门。
#[cfg(test)]
static TEST_EXTRA_ROOTS: OnceLock<Mutex<Vec<PathBuf>>> = OnceLock::new();

#[cfg(test)]
fn test_extra_roots() -> &'static Mutex<Vec<PathBuf>> {
    TEST_EXTRA_ROOTS.get_or_init(|| Mutex::new(Vec::new()))
}

/// 把一个目录加进测试期的允许根，并让缓存立刻失效。
#[cfg(test)]
pub fn allow_root_for_test(dir: &Path) {
    let Ok(real) = dir.canonicalize() else { return };
    if let Ok(mut roots) = test_extra_roots().lock() {
        if !roots.contains(&real) {
            roots.push(real);
        }
    }
    invalidate_roots();
}

/// 用例都在 `std::env::temp_dir()` 下造文件，统一登记它，免得每个用例各写一遍
/// canonicalize 的细节（登记失败=静默不生效，排查起来很费劲）。
#[cfg(test)]
pub fn allow_temp_dir_for_test() {
    allow_root_for_test(&std::env::temp_dir());
}

#[cfg(test)]
fn push_test_extras(roots: &mut Vec<PathBuf>) {
    if let Ok(extras) = test_extra_roots().lock() {
        for dir in extras.iter() {
            push_root(roots, dir);
        }
    }
}

/// 已登记集合的磁盘目录 + 其父目录。
///
/// 父目录也放行是产品事实：「把本地目录拖进远程文件夹」的落点由节点的
/// `resolve_folder_upload_target` 从集合目录反推，回的就是集合的**父目录**，
/// 只认集合目录本身会让这条上传链路全灭。
fn collection_roots(roots: &mut Vec<PathBuf>) {
    for raw in media_collection::api::list_collection_folder_paths() {
        let dir = Path::new(&raw);
        push_root(roots, dir);
        if let Some(parent) = dir.parent() {
            push_root(roots, parent);
        }
    }
}

fn fresh_read_roots() -> Vec<PathBuf> {
    let mut roots = Vec::new();
    #[cfg(test)]
    push_test_extras(&mut roots);
    collection_roots(&mut roots);
    push_root(&mut roots, &novel_upload_dir());
    // 历史上有四套应用数据目录口径（SlimeWorks / slimeworks / com.slime.works /
    // 小说模块自己的），逐名列出而不是收整个 app_data_base：后者在 macOS 上是
    // `~/Library/Application Support`，收进来等于放行机器上所有应用的数据。
    push_root(&mut roots, &db_module::paths::app_data_dir("SlimeWorks"));
    push_root(&mut roots, &db_module::paths::app_data_dir("slimeworks"));
    push_root(&mut roots, &novel_reader::api::get_app_data_dir());
    push_root(&mut roots, &super::handlers::get_app_data_path(""));
    roots
}

fn fresh_upload_roots() -> Vec<PathBuf> {
    let mut roots = Vec::new();
    #[cfg(test)]
    push_test_extras(&mut roots);
    collection_roots(&mut roots);
    push_root(&mut roots, &novel_upload_dir());
    roots
}

/// 把客户端路径收口到允许根之内，返回 canonical 路径。
///
/// 用 `strip_prefix` 而不是字符串 `starts_with`：后者会把 `/media2/x.jpg`
/// 判成在 `/media` 之内，等于允许根名字长一截就全线失守。
pub fn resolve_within(raw: &str, roots: &[PathBuf]) -> Result<PathBuf, PathDeny> {
    if raw.trim().is_empty() {
        return Err(PathDeny::Missing);
    }
    if raw.contains('\0') {
        return Err(PathDeny::Invalid);
    }
    let path = Path::new(raw);
    if !path.is_absolute() {
        return Err(PathDeny::Invalid);
    }
    let real = path.canonicalize().map_err(|_| PathDeny::NotFound)?;
    if roots.iter().any(|root| real.strip_prefix(root).is_ok()) {
        Ok(real)
    } else {
        Err(PathDeny::Outside)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn temp_dir(tag: &str) -> PathBuf {
        let base = std::env::temp_dir().join(format!(
            "sw_path_guard_{}_{}",
            tag,
            std::time::UNIX_EPOCH.elapsed().unwrap().as_nanos()
        ));
        std::fs::create_dir_all(&base).expect("建测试目录");
        base.canonicalize().expect("canonical 测试目录")
    }

    #[test]
    fn resolves_inside_and_rejects_outside() {
        let root = temp_dir("root");
        let file = root.join("a.jpg");
        std::fs::write(&file, b"x").expect("写测试文件");
        let sibling = temp_dir("sibling");
        let outside = sibling.join("b.jpg");
        std::fs::write(&outside, b"x").expect("写测试文件");

        let roots = vec![root.clone()];
        assert_eq!(
            resolve_within(&file.to_string_lossy(), &roots).ok(),
            Some(file.canonicalize().unwrap())
        );
        // 越界必须拒绝，且区分「不存在」与「不在根内」
        assert_eq!(
            resolve_within(&outside.to_string_lossy(), &roots),
            Err(PathDeny::Outside)
        );
        assert_eq!(
            resolve_within("/tmp/sw_definitely_missing_file.jpg", &roots),
            Err(PathDeny::NotFound)
        );
        // 相对路径按节点进程 CWD 解析，一律先挡掉
        assert_eq!(resolve_within("a.jpg", &roots), Err(PathDeny::Invalid));
        assert_eq!(resolve_within("   ", &roots), Err(PathDeny::Missing));
        let nul = format!("{}\0", file.to_string_lossy());
        assert_eq!(resolve_within(&nul, &roots), Err(PathDeny::Invalid));
    }

    /// 兄弟目录不能因为名字前缀被判进允许根：这是白名单最容易写错的一处。
    #[test]
    fn prefix_match_is_component_wise() {
        let root = temp_dir("media");
        let inside = root.join("x.jpg");
        std::fs::write(&inside, b"x").expect("写测试文件");
        let parent = root.parent().unwrap();
        let trick = parent.join(format!(
            "{}_trick",
            root.file_name().unwrap().to_string_lossy()
        ));
        std::fs::create_dir_all(&trick).expect("建同名前缀目录");
        let trick_file = trick.join("y.jpg");
        std::fs::write(&trick_file, b"x").expect("写测试文件");

        let roots = vec![root];
        assert!(resolve_within(&inside.to_string_lossy(), &roots).is_ok());
        assert_eq!(
            resolve_within(&trick_file.to_string_lossy(), &roots),
            Err(PathDeny::Outside)
        );
    }

    /// 符号链接必须按真实位置算：库内放一个指向外部的链不能白送读取权限。
    #[test]
    fn symlink_escaping_is_not_allowed() {
        let root = temp_dir("link_root");
        let outside = temp_dir("link_target");
        let secret = outside.join("id_ed25519");
        std::fs::write(&secret, b"secret").expect("写测试文件");
        let link = root.join("escape");
        #[cfg(unix)]
        std::os::unix::fs::symlink(&outside, &link).expect("建符号链接");
        #[cfg(windows)]
        std::os::windows::fs::symlink_dir(&outside, &link).expect("建符号链接");

        let roots = vec![root];
        assert_eq!(
            resolve_within(&link.join("id_ed25519").to_string_lossy(), &roots),
            Err(PathDeny::Outside)
        );
    }

    /// 允许根自身也算在内（集合目录/中转目录本身会被当落点传进来）。
    #[test]
    fn root_itself_is_inside() {
        let root = temp_dir("self");
        let roots = vec![root.clone()];
        assert!(resolve_within(&root.to_string_lossy(), &roots).is_ok());
    }

    /// 空允许根必须一律拒绝，而不是退化成「谁都能读」。
    #[test]
    fn empty_roots_denies_everything() {
        let dir = temp_dir("empty");
        let file = dir.join("a.txt");
        std::fs::write(&file, b"x").expect("写测试文件");
        assert_eq!(
            resolve_within(&file.to_string_lossy(), &[]),
            Err(PathDeny::Outside)
        );
    }

    /// `..` 不能当逃逸口：解析后落在根外就是越界。
    #[test]
    fn dot_dot_escape_is_rejected() {
        let root = temp_dir("dd_root");
        let parent = root.parent().unwrap();
        // 把「想偷的文件」放在根的**上一级**，再用 `<root>/../<file>` 递进来
        let secret = parent.join(format!(
            "sw_dd_secret_{}.txt",
            std::time::UNIX_EPOCH.elapsed().unwrap().as_nanos()
        ));
        std::fs::write(&secret, b"x").expect("写测试文件");
        let sneaky = format!(
            "{}/../{}",
            root.to_string_lossy(),
            secret.file_name().unwrap().to_string_lossy()
        );
        assert_eq!(resolve_within(&sneaky, &[root]), Err(PathDeny::Outside));
        let _ = std::fs::remove_file(&secret);
    }
}
