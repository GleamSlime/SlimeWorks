//! 阶段 B 中继服务：按会话配对 agent 与 client，仅转发密文与握手公钥。
//!
//! 中继职责：
//! - 校验会话 ID / 配对码；一个会话只允许一个 agent 和一个 client，会话一次性使用；
//! - 双向转发 WebSocket 消息，不解析握手后的加密记录；
//! - 对端过慢时对大消息（视频帧）丢弃而不是无限堆积，避免拖垮整个中继。

use anyhow::{bail, Context, Result};
use futures_util::{SinkExt, StreamExt};
use std::collections::HashMap;
use std::net::SocketAddr;
use std::sync::{Arc, Mutex};
use std::time::Duration;
use tokio::net::{TcpListener, TcpStream};
use tokio::sync::mpsc;
use tokio_tungstenite::tungstenite::handshake::server::{ErrorResponse, Request, Response};
use tokio_tungstenite::tungstenite::http;
use tokio_tungstenite::tungstenite::Message;
use tokio_tungstenite::{accept_hdr_async, WebSocketStream};

/// 每端出站队列容量。
const PEER_CHANNEL_CAPACITY: usize = 256;
/// 超过该大小的消息（视频帧）在队列满时直接丢弃；小消息（握手/控制）等待写入。
const LARGE_MESSAGE_BYTES: usize = 8 * 1024;
/// 小消息入队等待上限。
const SMALL_SEND_TIMEOUT: Duration = Duration::from_secs(5);

type PeerTx = mpsc::Sender<Message>;

struct SessionEntry {
    code: String,
    agent: Option<PeerTx>,
    client: Option<PeerTx>,
}

type Sessions = Arc<Mutex<HashMap<String, SessionEntry>>>;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Role {
    Agent,
    Client,
}

struct ConnQuery {
    role: Role,
    session: String,
    code: String,
}

/// 启动中继服务并返回本地监听地址（传入端口 0 可自动分配，便于测试）。
pub async fn bind(listen: SocketAddr) -> Result<(SocketAddr, tokio::task::JoinHandle<()>)> {
    let listener = TcpListener::bind(listen)
        .await
        .with_context(|| format!("bind relay listener {listen}"))?;
    let local_addr = listener.local_addr()?;
    let sessions: Sessions = Arc::new(Mutex::new(HashMap::new()));
    let handle = tokio::spawn(async move {
        loop {
            match listener.accept().await {
                Ok((tcp, peer)) => {
                    let sessions = sessions.clone();
                    tokio::spawn(async move {
                        if let Err(err) = handle_connection(tcp, sessions).await {
                            eprintln!("[relay] connection from {peer} closed: {err:#}");
                        }
                    });
                }
                Err(err) => {
                    eprintln!("[relay] accept failed: {err}");
                    tokio::time::sleep(Duration::from_millis(100)).await;
                }
            }
        }
    });
    Ok((local_addr, handle))
}

/// 拼接中继 WebSocket URL。
pub fn relay_url(base: &str, role: &str, session: &str, code: &str) -> String {
    let base = base.trim_end_matches('/');
    format!("{base}/relay?role={role}&session={session}&code={code}")
}

fn parse_query(uri: &http::Uri) -> Result<ConnQuery> {
    if uri.path() != "/relay" {
        bail!("unknown path '{}'", uri.path());
    }
    let mut role = None;
    let mut session = None;
    let mut code = None;
    for pair in uri.query().unwrap_or("").split('&') {
        let (key, value) = pair.split_once('=').unwrap_or((pair, ""));
        match key {
            "role" => {
                role = Some(match value {
                    "agent" => Role::Agent,
                    "client" => Role::Client,
                    other => bail!("invalid role '{other}'"),
                })
            }
            "session" => session = Some(value.to_string()),
            "code" => code = Some(value.to_string()),
            _ => {}
        }
    }
    let role = role.ok_or_else(|| anyhow::anyhow!("missing role"))?;
    let session = session.ok_or_else(|| anyhow::anyhow!("missing session"))?;
    let code = code.ok_or_else(|| anyhow::anyhow!("missing code"))?;
    crate::protocol::validate_session_id(&session)?;
    crate::protocol::validate_pair_code(&code)?;
    Ok(ConnQuery { role, session, code })
}

/// 常量时间字符串比较（避免按前缀逐字节提前返回）。
fn secure_eq(a: &str, b: &str) -> bool {
    let (a, b) = (a.as_bytes(), b.as_bytes());
    if a.len() != b.len() {
        return false;
    }
    let mut diff = 0u8;
    for (x, y) in a.iter().zip(b.iter()) {
        diff |= x ^ y;
    }
    diff == 0
}

async fn handle_connection(tcp: TcpStream, sessions: Sessions) -> Result<()> {
    let mut parsed: Option<ConnQuery> = None;
    let ws = accept_hdr_async(
        tcp,
        |req: &Request, resp: Response| -> Result<Response, ErrorResponse> {
            match parse_query(req.uri()) {
                Ok(query) => {
                    parsed = Some(query);
                    Ok(resp)
                }
                Err(err) => {
                    let mut reject = ErrorResponse::new(Some(format!("bad request: {err}")));
                    *reject.status_mut() = http::StatusCode::BAD_REQUEST;
                    Err(reject)
                }
            }
        },
    )
    .await
    .context("websocket handshake")?;
    let query = parsed.ok_or_else(|| anyhow::anyhow!("missing connection query"))?;
    run_endpoint(ws, query, sessions).await
}

async fn run_endpoint(
    ws: WebSocketStream<TcpStream>,
    query: ConnQuery,
    sessions: Sessions,
) -> Result<()> {
    let (mut sink, mut stream) = ws.split();
    let (tx, mut rx) = mpsc::channel::<Message>(PEER_CHANNEL_CAPACITY);

    // 1) 注册到会话表，失败时先回一条文本错误再关闭。
    let register_error: Option<String> = {
        let mut map = sessions.lock().expect("relay sessions lock poisoned");
        match query.role {
            Role::Agent => {
                if map.contains_key(&query.session) {
                    Some("session already exists (one agent per session)".to_string())
                } else {
                    map.insert(
                        query.session.clone(),
                        SessionEntry {
                            code: query.code.clone(),
                            agent: Some(tx.clone()),
                            client: None,
                        },
                    );
                    None
                }
            }
            Role::Client => match map.get_mut(&query.session) {
                None => Some("session not found".to_string()),
                Some(entry) if !secure_eq(&entry.code, &query.code) => {
                    Some("pair code rejected".to_string())
                }
                Some(entry) if entry.agent.is_none() => {
                    Some("agent disconnected".to_string())
                }
                Some(entry) if entry.client.is_some() => {
                    Some("session already has a client".to_string())
                }
                Some(entry) => {
                    entry.client = Some(tx.clone());
                    None
                }
            },
        }
    };
    if let Some(reason) = register_error {
        let notice = serde_json::json!({ "type": "relay_error", "reason": reason });
        let _ = sink.send(Message::Text(notice.to_string().into())).await;
        let _ = sink.send(Message::Close(None)).await;
        let _ = sink.close().await;
        return Ok(());
    }
    println!(
        "[relay] {} joined session '{}'",
        role_label(query.role),
        query.session
    );

    // 2) 主循环：读本端消息转发给对端，写对端转发来的消息。
    let mut dropped = 0u64;
    let mut peer_gone = false;
    loop {
        tokio::select! {
            incoming = stream.next() => {
                match incoming {
                    Some(Ok(Message::Text(text))) => {
                        if !forward_text(&sessions, &query.session, query.role, Message::Text(text)).await {
                            break;
                        }
                    }
                    Some(Ok(Message::Binary(data))) => {
                        if !forward_binary(&sessions, &query.session, query.role, data, &mut dropped).await {
                            break;
                        }
                    }
                    Some(Ok(Message::Ping(payload))) => {
                        if sink.send(Message::Pong(payload)).await.is_err() {
                            break;
                        }
                    }
                    Some(Ok(Message::Pong(_))) | Some(Ok(Message::Frame(_))) => {}
                    Some(Ok(Message::Close(_))) | None => break,
                    Some(Err(err)) => {
                        eprintln!("[relay] session '{}' read error: {err}", query.session);
                        break;
                    }
                }
            }
            outgoing = rx.recv() => {
                match outgoing {
                    Some(msg) => {
                        if sink.send(msg).await.is_err() {
                            break;
                        }
                    }
                    None => {
                        // 对端断开或会话被移除：通知本端后关闭。
                        peer_gone = true;
                        break;
                    }
                }
            }
        }
    }

    // 3) 清理：agent 断开则整会话移除（一次性会话）；client 断开同样结束会话。
    let (peer_tx, remaining) = {
        let mut map = sessions.lock().expect("relay sessions lock poisoned");
        match query.role {
            // 会话一次性：任一端离开都移除整个会话，避免残留配对。
            // 会话表在注册阶段已禁止同一 ID 出现第二个 agent，因此这里直接移除不会误删新会话。
            Role::Agent => {
                let removed = map.remove(&query.session);
                let peer = removed.and_then(|entry| entry.client);
                (peer, map.len())
            }
            Role::Client => {
                let removed = map.remove(&query.session);
                let peer = removed.and_then(|entry| entry.agent);
                (peer, map.len())
            }
        }
    };
    if let Some(peer) = peer_tx {
        let _ = peer.try_send(Message::Close(None));
        // drop 后对端出站队列收到 None 并退出。
    }
    let _ = sink.close().await;
    if dropped > 0 || peer_gone {
        println!(
            "[relay] {} left session '{}' (dropped_large_frames={dropped}, peer_gone={peer_gone}, active_sessions={remaining})",
            role_label(query.role),
            query.session
        );
    } else {
        println!(
            "[relay] {} left session '{}' (active_sessions={remaining})",
            role_label(query.role),
            query.session
        );
    }
    Ok(())
}

fn role_label(role: Role) -> &'static str {
    match role {
        Role::Agent => "agent",
        Role::Client => "client",
    }
}

/// 转发文本消息（握手/错误）；队列满时等待，超时则停止转发。
async fn forward_text(
    sessions: &Sessions,
    session: &str,
    from: Role,
    msg: Message,
) -> bool {
    let peer = peer_tx(sessions, session, from);
    match peer {
        None => false,
        Some(tx) => match tokio::time::timeout(SMALL_SEND_TIMEOUT, tx.send(msg)).await {
            Ok(Ok(())) => true,
            _ => false,
        },
    }
}

/// 转发二进制消息；大消息（视频帧）队列满时丢弃（latest-wins），小消息等待写入。
async fn forward_binary(
    sessions: &Sessions,
    session: &str,
    from: Role,
    data: tokio_tungstenite::tungstenite::Bytes,
    dropped: &mut u64,
) -> bool {
    let peer = peer_tx(sessions, session, from);
    match peer {
        None => false,
        Some(tx) => {
            if data.len() >= LARGE_MESSAGE_BYTES {
                match tx.try_send(Message::Binary(data)) {
                    Ok(()) => true,
                    Err(mpsc::error::TrySendError::Full(_)) => {
                        *dropped += 1;
                        true
                    }
                    Err(mpsc::error::TrySendError::Closed(_)) => false,
                }
            } else {
                match tokio::time::timeout(SMALL_SEND_TIMEOUT, tx.send(Message::Binary(data))).await {
                    Ok(Ok(())) => true,
                    _ => false,
                }
            }
        }
    }
}

fn peer_tx(sessions: &Sessions, session: &str, from: Role) -> Option<PeerTx> {
    let map = sessions.lock().expect("relay sessions lock poisoned");
    let entry = map.get(session)?;
    match from {
        Role::Agent => entry.client.clone(),
        Role::Client => entry.agent.clone(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use futures_util::{SinkExt, StreamExt};
    use tokio_tungstenite::connect_async;

    async fn start_relay() -> (SocketAddr, tokio::task::JoinHandle<()>) {
        bind(SocketAddr::from(([127, 0, 0, 1], 0))).await.unwrap()
    }

    #[tokio::test(flavor = "multi_thread", worker_threads = 2)]
    async fn relay_forwards_between_agent_and_client() {
        let (addr, server) = start_relay().await;
        let base = format!("ws://{addr}");
        let sid = "sess-test01";
        let code = "ABC234";

        let (mut agent, _) = connect_async(relay_url(&base, "agent", sid, code))
            .await
            .unwrap();
        let (mut client, _) = connect_async(relay_url(&base, "client", sid, code))
            .await
            .unwrap();

        // client → agent（文本握手）
        client
            .send(Message::Text("{\"type\":\"hello_client\"}".into()))
            .await
            .unwrap();
        let got = agent.next().await.unwrap().unwrap();
        assert_eq!(got, Message::Text("{\"type\":\"hello_client\"}".into()));

        // agent → client（二进制密文）
        agent
            .send(Message::Binary(vec![1u8, 2, 3].into()))
            .await
            .unwrap();
        let got = client.next().await.unwrap().unwrap();
        assert_eq!(got, Message::Binary(vec![1u8, 2, 3].into()));

        // client 断开 → agent 端应收到 Close/None 并退出
        drop(client);
        let mut ended = false;
        for _ in 0..10 {
            match tokio::time::timeout(Duration::from_secs(2), agent.next()).await {
                Ok(Some(Ok(Message::Close(_)))) | Ok(None) => {
                    ended = true;
                    break;
                }
                Ok(Some(Ok(_))) => continue,
                _ => break,
            }
        }
        assert!(ended, "agent should observe session end after client disconnect");

        // 会话已释放，可以再次使用同一会话 ID 注册
        let again = connect_async(relay_url(&base, "agent", sid, code)).await;
        assert!(again.is_ok());
        server.abort();
    }

    #[tokio::test(flavor = "multi_thread", worker_threads = 2)]
    async fn relay_rejects_wrong_code_missing_session_and_second_client() {
        let (addr, server) = start_relay().await;
        let base = format!("ws://{addr}");
        let sid = "sess-test02";
        let code = "XYZ789";

        // 会话不存在
        let (mut ws, _) = connect_async(relay_url(&base, "client", sid, code))
            .await
            .unwrap();
        let first = ws.next().await.unwrap().unwrap();
        let Message::Text(text) = first else {
            panic!("expected relay_error text, got {first:?}");
        };
        assert!(text.contains("session not found"));
        assert!(matches!(ws.next().await, Some(Ok(Message::Close(_))) | None));

        // agent 注册
        let (mut agent, _) = connect_async(relay_url(&base, "agent", sid, code))
            .await
            .unwrap();

        // 错误配对码
        let (mut bad, _) = connect_async(relay_url(&base, "client", sid, "WRONG9"))
            .await
            .unwrap();
        let first = bad.next().await.unwrap().unwrap();
        let Message::Text(text) = first else {
            panic!("expected relay_error text, got {first:?}");
        };
        assert!(text.contains("pair code rejected"));

        // 正确配对码
        let (mut good, _) = connect_async(relay_url(&base, "client", sid, code))
            .await
            .unwrap();
        good.send(Message::Text("ping".into())).await.unwrap();
        let got = agent.next().await.unwrap().unwrap();
        assert_eq!(got, Message::Text("ping".into()));

        // 第二个 client 被拒绝
        let (mut second, _) = connect_async(relay_url(&base, "client", sid, code))
            .await
            .unwrap();
        let first = second.next().await.unwrap().unwrap();
        let Message::Text(text) = first else {
            panic!("expected relay_error text, got {first:?}");
        };
        assert!(text.contains("already has a client"));

        // 重复 agent 被拒绝
        let (mut dup_agent, _) = connect_async(relay_url(&base, "agent", sid, code))
            .await
            .unwrap();
        let first = dup_agent.next().await.unwrap().unwrap();
        let Message::Text(text) = first else {
            panic!("expected relay_error text, got {first:?}");
        };
        assert!(text.contains("already exists"));
        server.abort();
    }

    #[test]
    fn query_parsing_and_url_building() {
        let uri: http::Uri = "/relay?role=agent&session=abc-123&code=ABC234".parse().unwrap();
        let query = parse_query(&uri).unwrap();
        assert_eq!(query.role, Role::Agent);
        assert_eq!(query.session, "abc-123");
        assert_eq!(query.code, "ABC234");
        let url = relay_url("ws://127.0.0.1:8787/", "client", "abc-123", "ABC234");
        assert_eq!(
            url,
            "ws://127.0.0.1:8787/relay?role=client&session=abc-123&code=ABC234"
        );
        assert!(parse_query(&"/other?role=agent&session=abc-123&code=ABC234".parse().unwrap()).is_err());
        assert!(parse_query(&"/relay?role=agent&session=bad%20id&code=ABC234".parse().unwrap()).is_err());
    }

    #[test]
    fn secure_eq_compares_full_string() {
        assert!(secure_eq("ABC234", "ABC234"));
        assert!(!secure_eq("ABC234", "ABC235"));
        assert!(!secure_eq("ABC234", "ABC23"));
    }
}
