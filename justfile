# Interim runner until ros_node-rs#1 template lands: plain Rust image, workspace bind-mounted.
image := "object_pose-dev"
docker_run := "docker run --rm -u " + `id -u` + ":" + `id -g` + " -v " + justfile_directory() + ":/ws -w /ws -e CARGO_HOME=/ws/.cargo-home -e CARGO_TARGET_DIR=/ws/target " + image

# Build the interim dev image (rust:1-bookworm + rustfmt + clippy).
image-build:
    @docker build -q -t {{image}} -f Dockerfile.dev .

# Run the CI workflow check, then all core unit tests, inside Docker (no ROS needed).
test *args: image-build
    @{{docker_run}} sh -c "sh tests/ci_gate_test.sh && cargo test --workspace {{args}}"

# Format check + clippy inside Docker.
lint: image-build
    @{{docker_run}} sh -c "cargo fmt --all --check && cargo clippy --workspace --all-targets -- -D warnings"
