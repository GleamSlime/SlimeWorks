//! CLI 二进制入口。

fn main() {
    let args: Vec<String> = std::env::args().collect();
    if let Err(err) = window_agent_poc::cli::run(&args) {
        eprintln!("error: {err:#}");
        std::process::exit(1);
    }
}
