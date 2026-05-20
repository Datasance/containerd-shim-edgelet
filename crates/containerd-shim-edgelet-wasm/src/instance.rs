#[cfg(target_os = "linux")]
mod linux {
    use anyhow::{bail, Context, Result};
    use containerd_shim_wasm::sandbox::context::{Entrypoint, RuntimeContext, WasmBinaryType};
    use containerd_shim_wasm::sandbox::Sandbox;
    use containerd_shim_wasm::shim::{version, Cli, Shim, Version};
    use tokio_util::sync::CancellationToken;
    use wasmtime::component::types::ComponentItem;
    use wasmtime::component::{Component, Linker};
    use wasmtime::{Config, Module, Precompiled, Store};
    use wasmtime_wasi::p1::{self as wasi_preview1, WasiP1Ctx};
    use wasmtime_wasi::p2::bindings::Command;
    use wasmtime_wasi::{ResourceTable, WasiCtx, WasiCtxBuilder, WasiCtxView, WasiView};
    #[cfg(feature = "wasi-http")]
    use wasmtime_wasi_http::bindings::ProxyPre;
    #[cfg(feature = "wasi-http")]
    use wasmtime_wasi_http::{WasiHttpCtx, WasiHttpView};

    #[cfg(feature = "wasi-http")]
    use crate::http_proxy::serve_conn;

    pub struct EdgeletWasmShim;

    pub struct EdgeletSandbox {
        engine: wasmtime::Engine,
        cancel: CancellationToken,
    }

    enum ComponentTarget<'a> {
        Command,
        HttpProxy,
        Core(&'a str),
    }

    impl<'a> ComponentTarget<'a> {
        fn new<'b, I>(exports: I, func: &'a str) -> Self
        where
            I: IntoIterator<Item = (&'b str, ComponentItem)> + 'b,
        {
            exports
                .into_iter()
                .find_map(|(name, _)| {
                    if name.starts_with("wasi:http/incoming-handler") {
                        Some(Self::HttpProxy)
                    } else if name.starts_with("wasi:cli/run") {
                        Some(Self::Command)
                    } else {
                        None
                    }
                })
                .unwrap_or(Self::Core(func))
        }
    }

    impl Default for EdgeletSandbox {
        fn default() -> Self {
            let mut config = Config::new();
            config.parallel_compilation(!cfg!(test));
            config.wasm_component_model(true); // enable component linking

            Self {
                engine: wasmtime::Engine::new(&config)
                    .unwrap_or_else(|e| panic!("failed to create wasmtime engine: {e}")),
                cancel: CancellationToken::new(),
            }
        }
    }

    pub(crate) struct Preview2Ctx {
        pub(crate) wasi_ctx: WasiCtx,
        pub(crate) table: ResourceTable,
        #[cfg(feature = "wasi-http")]
        pub(crate) wasi_http: WasiHttpCtx,
    }

    impl Preview2Ctx {
        fn new(ctx: &impl RuntimeContext) -> Result<Self> {
            Ok(Self {
                wasi_ctx: build_wasi_preview2(ctx)?.build(),
                table: ResourceTable::new(),
                #[cfg(feature = "wasi-http")]
                wasi_http: WasiHttpCtx::new(),
            })
        }
    }

    impl WasiView for Preview2Ctx {
        fn ctx(&mut self) -> WasiCtxView<'_> {
            WasiCtxView {
                ctx: &mut self.wasi_ctx,
                table: &mut self.table,
            }
        }
    }

    #[cfg(feature = "wasi-http")]
    impl WasiHttpView for Preview2Ctx {
        fn ctx(&mut self) -> &mut wasmtime_wasi_http::WasiHttpCtx {
            &mut self.wasi_http
        }

        fn table(&mut self) -> &mut ResourceTable {
            &mut self.table
        }
    }

    impl Shim for EdgeletWasmShim {
        fn name() -> &'static str {
            "edgelet-wasm"
        }

        fn version() -> Version {
            version!()
        }

        type Sandbox = EdgeletSandbox;
    }

    impl Sandbox for EdgeletSandbox {
        async fn run_wasi(&self, ctx: &impl RuntimeContext) -> Result<i32> {
            edgelet_fabric_hook(ctx)?;

            if std::env::var("EDGELET_WASI_NN_PROBE").as_deref() == Ok("1") {
                return wasi_nn_stub_status().into_error_code();
            }

            let Entrypoint { source, func, .. } = ctx.entrypoint();
            let wasm_bytes = source.as_bytes()?;

            tokio::select! {
                result = self.execute(ctx, &wasm_bytes, func) => result,
                signal = self.wait_for_signal() => signal,
            }
        }
    }

    impl EdgeletSandbox {
        async fn execute(
            &self,
            ctx: &impl RuntimeContext,
            wasm_binary: &[u8],
            func: String,
        ) -> Result<i32> {
            match WasmBinaryType::from_bytes(wasm_binary) {
                Some(WasmBinaryType::Module) => {
                    log::debug!("loading wasm module");
                    let module = Module::from_binary(&self.engine, wasm_binary)?;
                    self.execute_module(ctx, module, &func).await
                }
                Some(WasmBinaryType::Component) => {
                    let component = Component::from_binary(&self.engine, wasm_binary)?;
                    self.execute_component(ctx, component, &func).await
                }
                None => match wasmtime::Engine::detect_precompiled(wasm_binary) {
                    Some(Precompiled::Module) => {
                        log::info!("using precompiled module");
                        let module = unsafe { Module::deserialize(&self.engine, wasm_binary) }?;
                        self.execute_module(ctx, module, &func).await
                    }
                    Some(Precompiled::Component) => {
                        log::info!("using precompiled component");
                        let component =
                            unsafe { Component::deserialize(&self.engine, wasm_binary) }?;
                        self.execute_component(ctx, component, &func).await
                    }
                    None => bail!("unsupported wasm artifact: expected module or component"),
                },
            }
        }

        async fn execute_module(
            &self,
            ctx: &impl RuntimeContext,
            module: Module,
            func: &str,
        ) -> Result<i32> {
            let mut store = Store::new(&self.engine, build_wasi_preview1(ctx)?);
            let mut linker = wasmtime::Linker::new(&self.engine);
            wasi_preview1::add_to_linker_async(&mut linker, |wasi_ctx: &mut WasiP1Ctx| wasi_ctx)?;

            let instance = linker.instantiate_async(&mut store, &module).await?;
            let start = instance
                .get_func(&mut store, func)
                .with_context(|| format!("module missing exported function `{func}`"))?;

            start.call_async(&mut store, &[], &mut []).await?;
            Ok(0)
        }

        async fn execute_component(
            &self,
            ctx: &impl RuntimeContext,
            component: Component,
            func: &str,
        ) -> Result<i32> {
            tokio::select! {
                status = self.execute_component_async(ctx, component, func) => status,
                status = self.wait_for_signal() => status,
            }
        }

        async fn execute_component_async(
            &self,
            ctx: &impl RuntimeContext,
            component: Component,
            func: &str,
        ) -> Result<i32> {
            let target =
                ComponentTarget::new(component.component_type().exports(&self.engine), func);

            let mut linker: Linker<Preview2Ctx> = Linker::new(&self.engine);
            wasmtime_wasi::p2::add_to_linker_async(&mut linker)?;

            let status: Result<()> = match target {
                ComponentTarget::HttpProxy => {
                    #[cfg(feature = "wasi-http")]
                    {
                        let mut linker = wasmtime::component::Linker::new(&self.engine);
                        wasmtime_wasi::p2::add_to_linker_async(&mut linker)?;
                        wasmtime_wasi_http::add_only_http_to_linker_async(&mut linker)?;

                        let pre = linker.instantiate_pre(&component)?;
                        let instance = ProxyPre::new(pre)?;
                        let cancel = self.cancel.clone();
                        serve_conn(ctx, instance, cancel).await?;
                        Ok(())
                    }
                    #[cfg(not(feature = "wasi-http"))]
                    {
                        bail!("wasi:http component target is disabled; build with feature `wasi-http`")
                    }
                }
                ComponentTarget::Command => {
                    let (mut store, linker) =
                        store_for_context(&self.engine, Preview2Ctx::new(ctx)?)?;

                    let command =
                        Command::instantiate_async(&mut store, &component, &linker).await?;
                    command
                        .wasi_cli_run()
                        .call_run(&mut store)
                        .await?
                        .map_err(|_| {
                            anyhow::anyhow!(
                                "failed to run component targeting `wasi:cli/command` world"
                            )
                        })?;
                    Ok(())
                }
                ComponentTarget::Core(func) => {
                    let (mut store, linker) =
                        store_for_context(&self.engine, Preview2Ctx::new(ctx)?)?;

                    let pre = linker.instantiate_pre(&component)?;
                    let instance = pre.instantiate_async(&mut store).await?;
                    let start = instance
                        .get_func(&mut store, func)
                        .with_context(|| format!("component missing exported function `{func}`"))?;
                    start.call_async(&mut store, &[], &mut []).await?;
                    Ok(())
                }
            };

            status.into_error_code()
        }

        async fn wait_for_signal(&self) -> Result<i32> {
            match wait_for_signal().await? {
                libc::SIGINT => {
                    // Request graceful shutdown for long-running component handlers.
                    self.cancel.cancel();
                }
                sig => {
                    return Ok(128 + sig);
                }
            }
            wait_for_signal().await
        }
    }

    fn build_wasi_preview1(ctx: &impl RuntimeContext) -> Result<WasiP1Ctx> {
        Ok(build_wasi_preview2(ctx)?.build_p1())
    }

    fn build_wasi_preview2(ctx: &impl RuntimeContext) -> Result<WasiCtxBuilder> {
        let envs = envs_from_ctx(ctx);
        let mut builder = WasiCtxBuilder::new();
        builder
            .args(ctx.args())
            .envs(&envs)
            .inherit_stdio()
            .inherit_network();

        #[cfg(feature = "wasi-sockets")]
        {
            builder
                .allow_tcp(true)
                .allow_udp(true)
                .allow_ip_name_lookup(true);
        }

        Ok(builder)
    }

    pub fn bootstrap() -> Result<()> {
        let config = containerd_shim_wasm::shim::Config {
            default_log_level: "error".to_string(),
            ..Default::default()
        };
        EdgeletWasmShim::run(config);
        Ok(())
    }

    pub(crate) fn envs_from_ctx(ctx: &impl RuntimeContext) -> Vec<(String, String)> {
        ctx.envs()
            .iter()
            .map(|v| {
                let (key, value) = v.split_once('=').unwrap_or((v.as_str(), ""));
                (key.to_string(), value.to_string())
            })
            .collect()
    }

    async fn wait_for_signal() -> Result<i32> {
        use tokio::signal::unix::{signal, SignalKind};
        let mut sigquit = signal(SignalKind::quit())?;
        let mut sigterm = signal(SignalKind::terminate())?;

        tokio::select! {
            _ = sigquit.recv() => Ok(libc::SIGQUIT),
            _ = sigterm.recv() => Ok(libc::SIGTERM),
            _ = tokio::signal::ctrl_c() => Ok(libc::SIGINT),
        }
    }

    trait IntoErrorCode {
        fn into_error_code(self) -> Result<i32>;
    }

    impl IntoErrorCode for Result<i32> {
        fn into_error_code(self) -> Result<i32> {
            self.or_else(|err| match err.downcast_ref::<wasmtime_wasi::I32Exit>() {
                Some(exit) => Ok(exit.0),
                None => Err(err),
            })
        }
    }

    impl IntoErrorCode for Result<()> {
        fn into_error_code(self) -> Result<i32> {
            self.map(|_| 0).into_error_code()
        }
    }

    fn store_for_context<T: WasiView + 'static>(
        engine: &wasmtime::Engine,
        ctx: T,
    ) -> Result<(Store<T>, Linker<T>)> {
        let store = Store::new(engine, ctx);
        let mut linker = Linker::new(engine);
        wasmtime_wasi::p2::add_to_linker_async(&mut linker)?;
        Ok((store, linker))
    }

    #[cfg(feature = "wasi-nn-stub")]
    fn wasi_nn_stub_status() -> Result<()> {
        bail!("wasi-nn ABI is stubbed in v1: no inference backend configured")
    }

    #[cfg(not(feature = "wasi-nn-stub"))]
    fn wasi_nn_stub_status() -> Result<()> {
        bail!("wasi-nn-stub feature is disabled at compile time")
    }

    #[cfg(feature = "edgelet-fabric")]
    fn edgelet_fabric_hook(_ctx: &impl RuntimeContext) -> Result<()> {
        log::debug!("edgelet-fabric placeholder hook enabled");
        Ok(())
    }

    #[cfg(not(feature = "edgelet-fabric"))]
    fn edgelet_fabric_hook(_ctx: &impl RuntimeContext) -> Result<()> {
        Ok(())
    }
}

#[cfg(target_os = "linux")]
pub use linux::bootstrap;
#[cfg(all(target_os = "linux", feature = "wasi-http"))]
pub(crate) use linux::{envs_from_ctx, Preview2Ctx};

#[cfg(not(target_os = "linux"))]
pub fn bootstrap() -> anyhow::Result<()> {
    anyhow::bail!("containerd-shim-edgelet-wasm-v2 is only supported on linux targets")
}
