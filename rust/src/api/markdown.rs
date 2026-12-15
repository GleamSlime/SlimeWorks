use serde_json::{json, Value};

#[flutter_rust_bridge::frb(sync)]
pub fn markdown_init(root: String) -> Result<(), String> {
    markdown_module::init(root)
}

/// Markdown 文档库的 FFI 统一入口（action + JSON），在这里兜 panic。
pub async fn markdown_call(action: String, params_json: String) -> Result<String, String> {
    crate::panic_boundary::guard_future("markdown FFI", async move {
        let params: Value = serde_json::from_str(&params_json)
            .map_err(|error| format!("markdown_invalid_params: {error}"))?;
        let result =
            tokio::task::spawn_blocking(move || markdown_module::handle_action(&action, params))
                .await
                .map_err(|error| format!("markdown_task_failed: {error}"))??;
        serde_json::to_string(&result).map_err(|error| format!("markdown_encode_failed: {error}"))
    })
    .await?
}

/// 供节点复用的阻塞调用；action 必须已完成初始化。
pub(crate) fn dispatch(action: &str, params: Value) -> Result<Value, String> {
    if !markdown_module::is_ready() {
        let root = crate::node_server::get_app_data_path("markdown");
        markdown_module::init(root.to_string_lossy().to_string())?;
    }
    match markdown_module::handle_action(action, params.clone()) {
        Err(error) if error.starts_with("markdown_not_initialized") => {
            let root = crate::node_server::get_app_data_path("markdown");
            markdown_module::init(root.to_string_lossy().to_string())?;
            markdown_module::handle_action(action, params)
        }
        result => result,
    }
}

#[allow(dead_code)]
fn _contract_anchor() -> Value {
    json!({})
}
