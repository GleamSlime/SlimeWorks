/// 模块加载器 - 负责动态库的加载和卸载
use super::config::*;
use super::types::*;
use flutter_rust_bridge::frb;
use libloading::Library;
use std::collections::HashMap;
use std::fs;
use std::path::PathBuf;
use std::sync::Mutex;

lazy_static::lazy_static! {
    static ref LOADED_MODULES: Mutex<HashMap<String, Library>> = Mutex::new(HashMap::new());
}

/// 开发环境动态库目录的环境变量名（必须给绝对路径）
const DEV_MODULE_DIR_ENV: &str = "SLIME_DEV_MODULE_DIR";

/// 各平台的动态库文件名
fn dev_library_name(module_name: &str) -> String {
    if cfg!(target_os = "windows") {
        format!("{}.dll", module_name)
    } else if cfg!(target_os = "macos") {
        format!("lib{}.dylib", module_name)
    } else {
        format!("lib{}.so", module_name)
    }
}

/// 模块加载器
#[frb(opaque)]
pub struct ModuleLoader {
    install_dir: PathBuf,
}

impl ModuleLoader {
    /// 创建模块加载器
    pub fn new(install_dir: PathBuf) -> Self {
        Self { install_dir }
    }

    /// 查找模块文件
    /// 支持：
    /// 1. 生产环境：dll/module_1-2-0-23.dll（同名多版本时取锁定版，其次版本号最大）
    /// 2. 开发环境：`SLIME_DEV_MODULE_DIR` 指向的**绝对路径**目录
    fn find_module_file(
        &self,
        module_name: &str,
        version: Option<&str>,
    ) -> Result<PathBuf, String> {
        let dll_dir = self.install_dir.join("dll");

        // 如果指定了版本，精确查找
        if let Some(v) = version {
            let normalized_version = VersionInfo::normalize_version(v);
            let version_info = VersionInfo {
                module_name: module_name.to_string(),
                version: normalized_version,
                is_locked: false,
            };

            let filename = build_filename(&version_info, &ModuleType::DynamicLibrary);
            let file_path = dll_dir.join(&filename);

            if file_path.exists() {
                return Ok(file_path);
            }

            // 尝试锁定版本
            let version_info_locked = VersionInfo {
                is_locked: true,
                ..version_info
            };
            let filename_locked = build_filename(&version_info_locked, &ModuleType::DynamicLibrary);
            let file_path_locked = dll_dir.join(&filename_locked);

            if file_path_locked.exists() {
                return Ok(file_path_locked);
            }
        }

        // 模糊查找：找到最新的版本
        if dll_dir.exists() {
            let mut candidates: Vec<(PathBuf, VersionInfo)> = Vec::new();

            if let Ok(entries) = fs::read_dir(&dll_dir) {
                for entry in entries.flatten() {
                    if let Some(filename) = entry.file_name().to_str() {
                        if let Some(version_info) = VersionInfo::from_filename(filename) {
                            if version_info.module_name == module_name {
                                candidates.push((entry.path(), version_info));
                            }
                        }
                    }
                }
            }

            // 优先选择锁定版本，否则选择版本号最大的
            candidates.sort_by(|a, b| {
                if a.1.is_locked && !b.1.is_locked {
                    std::cmp::Ordering::Less
                } else if !a.1.is_locked && b.1.is_locked {
                    std::cmp::Ordering::Greater
                } else {
                    b.1.version.cmp(&a.1.version)
                }
            });

            if let Some((path, _)) = candidates.first() {
                return Ok(path.clone());
            }
        }

        // 开发环境兜底：只接受**绝对路径**的显式指定（SLIME_DEV_MODULE_DIR）。
        // 旧实现按 `rust/target/release`、`../rust/target/release` 这类相对 CWD 的路径找库，
        // 等于「谁能让进程的工作目录里出现一个同名 dylib，谁就被装进进程」——
        // 而工作目录由启动方式决定（Finder 双击、节点的数据目录、快捷方式的起始位置），不可控。
        let dev_dir = std::env::var_os(DEV_MODULE_DIR_ENV).map(PathBuf::from);
        let mut dev_dir_hint = String::new();
        if let Some(dir) = dev_dir {
            if dir.is_absolute() {
                let dev_file = dir.join(dev_library_name(module_name));
                if dev_file.exists() {
                    return Ok(dev_file);
                }
            } else {
                dev_dir_hint = format!(
                    "（{DEV_MODULE_DIR_ENV}={}",
                    dir.to_string_lossy()
                );
                dev_dir_hint.push_str(" 不是绝对路径，已忽略：相对工作目录查找动态库可被目录投放劫持）");
            }
        }

        Err(format!(
            "Module '{}' not found{dev_dir_hint}",
            module_name
        ))
    }

    /// 加载模块
    ///
    /// # 参数
    /// - module_name: 模块名称
    /// - version: 指定版本（None 表示自动选择）
    pub fn load_module(&self, module_name: &str, version: Option<String>) -> Result<(), String> {
        // 查找文件
        let file_path = self.find_module_file(module_name, version.as_deref())?;

        // 加载库
        unsafe {
            let lib =
                Library::new(&file_path).map_err(|e| format!("Failed to load library: {}", e))?;

            // 保存到全局 map
            let mut loaded = LOADED_MODULES.lock().unwrap();
            loaded.insert(module_name.to_string(), lib);
        }

        Ok(())
    }

    /// 卸载模块
    pub fn unload_module(&self, module_name: &str) -> Result<(), String> {
        let mut loaded = LOADED_MODULES.lock().unwrap();

        if loaded.remove(module_name).is_none() {
            return Err(format!("Module '{}' is not loaded", module_name));
        }

        Ok(())
    }

    /// 检查模块是否已加载
    pub fn is_loaded(&self, module_name: &str) -> bool {
        let loaded = LOADED_MODULES.lock().unwrap();
        loaded.contains_key(module_name)
    }

    /// 列出所有已加载的模块
    pub fn list_loaded_modules(&self) -> Vec<String> {
        let loaded = LOADED_MODULES.lock().unwrap();
        loaded.keys().cloned().collect()
    }

    /// 重新加载模块
    pub fn reload_module(&self, module_name: &str, version: Option<String>) -> Result<(), String> {
        // 先卸载
        let _ = self.unload_module(module_name);

        // 重新加载
        self.load_module(module_name, version)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::OnceLock;

    /// 环境变量是进程级全局，两条用例必须串行
    fn env_guard() -> &'static Mutex<()> {
        static LOCK: OnceLock<Mutex<()>> = OnceLock::new();
        LOCK.get_or_init(|| Mutex::new(()))
    }

    fn clear_dev_dir() {
        std::env::remove_var(DEV_MODULE_DIR_ENV);
    }

    #[test]
    fn library_file_name_matches_platform() {
        let name = dev_library_name("capture_proxy");
        if cfg!(target_os = "windows") {
            assert_eq!(name, "capture_proxy.dll");
        } else if cfg!(target_os = "macos") {
            assert_eq!(name, "libcapture_proxy.dylib");
        } else {
            assert_eq!(name, "libcapture_proxy.so");
        }
    }

    #[test]
    fn dev_directory_must_be_absolute() {
        let _guard = env_guard().lock().unwrap_or_else(|e| e.into_inner());
        let dir = std::env::temp_dir().join(format!("sw_dev_rel_{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        // 库里放一个同名动态库文件（内容无所谓，find 只看存在性）
        fs::write(dir.join(dev_library_name("capture_proxy")), b"fake").unwrap();

        let loader = ModuleLoader::new(dir.clone());
        // 相对路径：等于把工作目录交给启动方式决定，绝不能命中
        std::env::set_var(DEV_MODULE_DIR_ENV, "rust/target/release");
        let err = loader.find_module_file("capture_proxy", None).unwrap_err();
        assert!(err.contains("绝对路径"), "错误里要解释为何被忽略: {err}");

        // 绝对路径：正常命中
        std::env::set_var(DEV_MODULE_DIR_ENV, &dir);
        assert_eq!(
            loader.find_module_file("capture_proxy", None).unwrap(),
            dir.join(dev_library_name("capture_proxy"))
        );

        clear_dev_dir();
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn missing_dev_directory_uses_install_dir_only() {
        let _guard = env_guard().lock().unwrap_or_else(|e| e.into_inner());
        clear_dev_dir();
        let dir = std::env::temp_dir().join(format!("sw_dev_none_{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();

        let loader = ModuleLoader::new(dir.clone());
        assert!(loader.find_module_file("capture_proxy", None).is_err());

        let _ = fs::remove_dir_all(&dir);
    }
}
