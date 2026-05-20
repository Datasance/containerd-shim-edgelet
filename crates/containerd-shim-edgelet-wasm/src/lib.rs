pub fn run() -> anyhow::Result<()> {
    instance::bootstrap()
}

#[cfg(all(target_os = "linux", feature = "wasi-http"))]
mod http_proxy;
mod instance;

