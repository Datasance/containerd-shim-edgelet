# containerd-shimkit, with one added call

This is containerd-shimkit 0.1.1 from crates.io, licensed under Apache-2.0 (`LICENSE` and `NOTICE` are from its repository, containerd/runwasi), with the task call `Pids` added in `src/sandbox/shim/local.rs`. The unused development dependency `containerd-shim-wasm-test-modules` is removed, because it does not build with current Rust.

containerd asks each shim for the processes of its container when containerd starts. Without this call the shim answers "not found". containerd then drops the container and leaves it running, and a second copy is started.

Remove this copy, and the `[patch.crates-io]` entry in the workspace `Cargo.toml`, when a released containerd-shimkit has the call.

Run its tests with `cargo test --manifest-path third_party/containerd-shimkit/Cargo.toml --lib`.
