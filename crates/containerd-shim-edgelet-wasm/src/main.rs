fn main() {
    if let Err(err) = containerd_shim_edgelet_wasm::run() {
        eprintln!("containerd-shim-edgelet-wasm-v2: {err:#}");
        std::process::exit(1);
    }
}

