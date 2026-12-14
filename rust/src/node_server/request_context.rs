use std::net::{IpAddr, SocketAddr};

/// 已由传输层确认的请求来源；不包含任何可由客户端伪造的转发头。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct RequestContext {
    pub peer_addr: SocketAddr,
}

impl RequestContext {
    pub fn new(peer_addr: SocketAddr) -> Self {
        Self { peer_addr }
    }

    /// 未取得传输层来源时使用：对秘密写入按非回环处理，避免旧入口意外放行。
    pub fn unavailable() -> Self {
        Self::new(SocketAddr::from(([0, 0, 0, 0], 0)))
    }

    pub fn source_ip(&self) -> IpAddr {
        self.peer_addr.ip()
    }

    pub fn is_loopback(&self) -> bool {
        match self.source_ip() {
            IpAddr::V4(ip) => ip.is_loopback(),
            IpAddr::V6(ip) => ip.is_loopback() || ip.to_ipv4_mapped().is_some_and(|v4| v4.is_loopback()),
        }
    }
}

/// 备份秘密写入策略：回环来源默认允许；其他来源必须由管理员显式启用
/// `trusted_tls_termination`。该配置只应在节点确实位于受控 TLS 反代之后时开启。
pub fn markdown_secret_write_allowed(
    context: RequestContext,
    trusted_tls_termination: bool,
) -> bool {
    context.is_loopback() || trusted_tls_termination
}

pub const MARKDOWN_BACKUP_INSECURE_TRANSPORT: &str =
    "markdown_backup_insecure_transport";

/// 在共享 action 分发入口执行；未知/缺省来源按远程处理。
pub fn authorize_markdown_secret_write(
    action: &str,
    context: RequestContext,
    trusted_tls_termination: bool,
) -> Result<(), String> {
    if matches!(
        action,
        "markdown_backup_set_secret" | "markdown_backup_clear_secret"
    ) && !markdown_secret_write_allowed(context, trusted_tls_termination)
    {
        return Err(MARKDOWN_BACKUP_INSECURE_TRANSPORT.to_string());
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn context(ip: IpAddr) -> RequestContext {
        RequestContext::new(SocketAddr::new(ip, 51234))
    }

    #[test]
    fn loopback_is_allowed_without_explicit_proxy_trust() {
        assert!(markdown_secret_write_allowed(
            context("127.0.0.1".parse().unwrap()),
            false,
        ));
        assert!(markdown_secret_write_allowed(
            context("::1".parse().unwrap()),
            false,
        ));
        assert!(markdown_secret_write_allowed(
            context("::ffff:127.0.0.1".parse().unwrap()),
            false,
        ));
    }

    #[test]
    fn trusted_proxy_flag_allows_remote_source_only_when_explicit() {
        let remote = context("192.0.2.20".parse().unwrap());
        assert!(!markdown_secret_write_allowed(remote, false));
        assert!(markdown_secret_write_allowed(remote, true));
    }

    #[test]
    fn ordinary_remote_http_is_denied_even_with_forwarded_proto_header() {
        // X-Forwarded-Proto 不进入 RequestContext，因此伪造 https 不能改变结论。
        let remote = context("198.51.100.8".parse().unwrap());
        assert!(!markdown_secret_write_allowed(remote, false));
        let error = authorize_markdown_secret_write(
            "markdown_backup_set_secret",
            remote,
            false,
        )
        .unwrap_err();
        assert_eq!(error, MARKDOWN_BACKUP_INSECURE_TRANSPORT);
    }

    #[test]
    fn shared_gate_covers_set_and_clear_and_ignores_other_actions() {
        let remote = context("203.0.113.9".parse().unwrap());
        for action in [
            "markdown_backup_set_secret",
            "markdown_backup_clear_secret",
        ] {
            assert_eq!(
                authorize_markdown_secret_write(action, remote, false).unwrap_err(),
                MARKDOWN_BACKUP_INSECURE_TRANSPORT,
            );
            assert!(authorize_markdown_secret_write(action, remote, true).is_ok());
        }
        assert!(authorize_markdown_secret_write(
            "markdown_backup_get_config",
            remote,
            false,
        )
        .is_ok());
        assert!(authorize_markdown_secret_write(
            "markdown_backup_set_secret",
            RequestContext::unavailable(),
            false,
        )
        .is_err());
    }
}
