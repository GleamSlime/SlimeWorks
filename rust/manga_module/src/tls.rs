/// Manga 固定 IP 分流使用的 TLS 根证书构造
use crate::error::MangaResult;
use hyper_rustls::HttpsConnectorBuilder;
use slime_logger::sw_warn;
use std::sync::OnceLock;

/// 构建只信任根证书的 HTTPS 连接器基础配置
///
/// iOS/Android 上 rustls-native-certs 没有系统根证书实现（iOS 会按 Linux
/// OpenSSL 路径探测并得到 0 张证书），因此直接使用随二进制内置的 webpki 根证书；
/// 其它平台优先系统根证书，失败时回落到内置根证书并只告警一次。
pub(crate) fn https_connector_builder(
) -> MangaResult<hyper_rustls::HttpsConnectorBuilder<hyper_rustls::builderstates::WantsSchemes>> {
    #[cfg(any(target_os = "ios", target_os = "android"))]
    {
        Ok(HttpsConnectorBuilder::new().with_webpki_roots())
    }
    #[cfg(not(any(target_os = "ios", target_os = "android")))]
    {
        match HttpsConnectorBuilder::new().with_native_roots() {
            Ok(builder) => Ok(builder),
            Err(err) => {
                static WARN_ONCE: OnceLock<()> = OnceLock::new();
                if WARN_ONCE.set(()).is_ok() {
                    sw_warn!("[Manga] 加载系统根证书失败，改用内置根证书: {}", err);
                }
                Ok(HttpsConnectorBuilder::new().with_webpki_roots())
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn connector_builder_is_available() {
        assert!(https_connector_builder().is_ok());
    }
}
