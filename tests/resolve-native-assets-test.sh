#!/usr/bin/env bash

set -euo pipefail

devops_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
fixture="$(mktemp -d)"
trap 'rm -rf "$fixture"' EXIT

mkdir -p "$fixture/repo/packages/example_native/rust/src" "$fixture/bin"

cat > "$fixture/repo/packages/example_native/rust/Cargo.toml" <<'EOF'
[package]
name = "example_native"
version = "1.2.3"
edition = "2024"
EOF

cat > "$fixture/repo/packages/example_native/rust/rust-toolchain.toml" <<'EOF'
[toolchain]
channel = "1.99.0"
EOF

cat > "$fixture/repo/packages/example_native/rust/src/lib.rs" <<'EOF'
pub fn value() -> i32 { 1 }
EOF

cat > "$fixture/repo/native-assets.json" <<'EOF'
{
  "version": 1,
  "packages": {
    "example_native": {
      "crate": "packages/example_native/rust/Cargo.toml",
      "native_inputs": ["packages/example_native/rust"]
    }
  }
}
EOF

cat > "$fixture/bin/gh" <<'EOF'
#!/usr/bin/env bash
if [[ "${FAKE_RELEASE_EXISTS:-false}" == "true" ]]; then
  if [[ "$*" == *"--json assets,body"* ]]; then
    jq -cn --arg assets "${FAKE_RELEASE_ASSETS:-}" \
      '{assets: ($assets | split(" ") | map(select(length > 0) | {name: .})), body: ""}'
  fi
  exit 0
fi
exit 1
EOF
chmod +x "$fixture/bin/gh"

(
  cd "$fixture/repo"
  git init -q
  git config user.name test
  git config user.email test@example.com
  git add .
  git commit -qm initial

  output="$fixture/output"
  : > "$output"
  PATH="$fixture/bin:$PATH" \
    GITHUB_REPOSITORY=hippolabs-org/example \
    GITHUB_REPOSITORY_OWNER=hippolabs-org \
    GITHUB_OUTPUT="$output" \
    NATIVE_CONFIG_PATH=native-assets.json \
    NATIVE_DRY_RUN=true \
    bash "$devops_root/actions/resolve-native-assets/resolve.sh"

  targets="$(sed -n 's/^targets=//p' "$output")"
  [[ "$(jq 'length' <<< "$targets")" == "3" ]]
  [[ "$(jq -r '.[0].package' <<< "$targets")" == "example_native" ]]
  [[ "$(jq -r '.[0].release_owner' <<< "$targets")" == "hippolabs-org" ]]
  [[ "$(jq -r '.[0].release_repository' <<< "$targets")" == "example" ]]
  [[ "$(sed -n 's/^missing_count=//p' "$output")" == "3" ]]

  jq '.packages.example_native.targets = [
    "android-arm", "android-arm64", "android-x64",
    "ios-device-arm64", "ios-simulator-arm64", "ios-simulator-x64",
    "linux-x64", "linux-arm64", "macos-arm64", "macos-x64",
    "windows-arm64", "windows-x64"
  ]' native-assets.json > native-assets.all-platforms.json
  : > "$output"
  PATH="$fixture/bin:$PATH" \
    GITHUB_REPOSITORY=hippolabs-org/example \
    GITHUB_REPOSITORY_OWNER=hippolabs-org \
    GITHUB_OUTPUT="$output" \
    NATIVE_CONFIG_PATH=native-assets.all-platforms.json \
    NATIVE_DRY_RUN=true \
    bash "$devops_root/actions/resolve-native-assets/resolve.sh"
  targets="$(sed -n 's/^targets=//p' "$output")"
  [[ "$(jq 'length' <<< "$targets")" == "12" ]]
  [[ "$(jq -r '.[] | select(.triple == "aarch64-apple-ios") | .artifact' <<< "$targets")" == \
    "example_native-1.2.3-ios-device-arm64-libexample_native.dylib" ]]
  [[ "$(jq -r '.[] | select(.triple == "aarch64-linux-android") | .source' <<< "$targets")" == \
    ".dart_tool/native-assets/example_native/aarch64-linux-android/release/libexample_native.so" ]]
  [[ "$(jq -r '.[] | select(.triple == "x86_64-pc-windows-msvc") | .runner' <<< "$targets")" == \
    "windows-2025" ]]
  [[ "$(jq -r '.[] | select(.triple == "aarch64-pc-windows-msvc") | .library' <<< "$targets")" == \
    "example_native.dll" ]]

  : > "$output"
  PATH="$fixture/bin:$PATH" \
    GITHUB_REPOSITORY=hippolabs-org/example \
    GITHUB_REPOSITORY_OWNER=hippolabs-org \
    GITHUB_OUTPUT="$output" \
    NATIVE_CONFIG_PATH=native-assets.all-platforms.json \
    NATIVE_DRY_RUN=true \
    NATIVE_RUNNER_OVERRIDES='{"macos-15-intel":"blacksmith-6vcpu-macos-15","windows-11-arm":"blacksmith-4vcpu-windows-2025"}' \
    bash "$devops_root/actions/resolve-native-assets/resolve.sh"
  targets="$(sed -n 's/^targets=//p' "$output")"
  [[ "$(jq 'length' <<< "$targets")" == "12" ]]
  [[ "$(jq -r '.[] | select(.triple == "x86_64-apple-darwin") | .runner' <<< "$targets")" == \
    "blacksmith-6vcpu-macos-15" ]]
  [[ "$(jq -r '.[] | select(.triple == "aarch64-pc-windows-msvc") | .runner' <<< "$targets")" == \
    "blacksmith-4vcpu-windows-2025" ]]
  [[ "$(jq -r '.[] | select(.triple == "x86_64-unknown-linux-gnu") | .runner' <<< "$targets")" == \
    "ubuntu-latest" ]]
  if PATH="$fixture/bin:$PATH" \
    GITHUB_REPOSITORY=hippolabs-org/example \
    GITHUB_OUTPUT="$output" \
    NATIVE_RUNNER_OVERRIDES='{"ubuntu-latest":[]}' \
    bash "$devops_root/actions/resolve-native-assets/resolve.sh"; then
    echo "Expected invalid runner override validation to fail." >&2
    exit 1
  fi

  jq '.packages.example_native.release_repository = "native-artifacts"' \
    native-assets.json > native-assets.central.json
  : > "$output"
  PATH="$fixture/bin:$PATH" \
    GITHUB_REPOSITORY=hippolabs-org/example \
    GITHUB_REPOSITORY_OWNER=hippolabs-org \
    GITHUB_OUTPUT="$output" \
    NATIVE_CONFIG_PATH=native-assets.central.json \
    NATIVE_DRY_RUN=true \
    bash "$devops_root/actions/resolve-native-assets/resolve.sh"
  targets="$(sed -n 's/^targets=//p' "$output")"
  [[ "$(jq -r '.[0].release_owner' <<< "$targets")" == "hippolabs-org" ]]
  [[ "$(jq -r '.[0].release_repository' <<< "$targets")" == "native-artifacts" ]]

  : > "$output"
  PATH="$fixture/bin:$PATH" \
    GITHUB_REPOSITORY=hippolabs-org/example \
    GITHUB_REPOSITORY_OWNER=hippolabs-org \
    GITHUB_OUTPUT="$output" \
    NATIVE_CONFIG_PATH=native-assets.json \
    NATIVE_PACKAGE_SCOPE=another_package \
    NATIVE_DRY_RUN=true \
    bash "$devops_root/actions/resolve-native-assets/resolve.sh"
  [[ "$(sed -n 's/^targets=//p' "$output")" == "[]" ]]

  jq '.packages.example_native.targets = ["macos-arm64", "windows-x64"] |
    .packages.example_native.executables = [{
      "name": "example-worker",
      "crate": "packages/example_native/upstream/Cargo.toml",
      "cargo_package": "upstream-worker",
      "locked": true
    }]' native-assets.json > native-assets.executables.json
  : > "$output"
  PATH="$fixture/bin:$PATH" \
    GITHUB_REPOSITORY=hippolabs-org/example \
    GITHUB_REPOSITORY_OWNER=hippolabs-org \
    GITHUB_OUTPUT="$output" \
    NATIVE_CONFIG_PATH=native-assets.executables.json \
    NATIVE_DRY_RUN=true \
    bash "$devops_root/actions/resolve-native-assets/resolve.sh"
  targets="$(sed -n 's/^targets=//p' "$output")"
  [[ "$(jq 'length' <<< "$targets")" == "2" ]]
  [[ "$(jq -r '.[] | select(.os == "macos") | .build_library' <<< "$targets")" == "true" ]]
  [[ "$(jq -c '.[] | select(.os == "macos") | .executables' <<< "$targets")" == \
    '[{"name":"example-worker","crate":"packages/example_native/upstream/Cargo.toml","cargo_package":"upstream-worker","bin":"example-worker","locked":true,"artifact":"example_native-1.2.3-macos-arm64-example-worker","source":".dart_tool/native-assets/example_native/aarch64-apple-darwin/release/example-worker"}]' ]]
  [[ "$(jq -r '.[] | select(.os == "windows") | .executables[0].artifact' <<< "$targets")" == \
    "example_native-1.2.3-windows-x64-example-worker.exe" ]]
  [[ "$(jq -r '.[] | select(.os == "windows") | .executables[0].source' <<< "$targets")" == \
    ".dart_tool/native-assets/example_native/x86_64-pc-windows-msvc/release/example-worker.exe" ]]

  jq '.packages.example_native.executables[0].crate = "../outside/Cargo.toml"' \
    native-assets.executables.json > native-assets.outside.json
  if PATH="$fixture/bin:$PATH" \
    GITHUB_REPOSITORY=hippolabs-org/example \
    GITHUB_REPOSITORY_OWNER=hippolabs-org \
    GITHUB_OUTPUT="$output" \
    NATIVE_CONFIG_PATH=native-assets.outside.json \
    NATIVE_DRY_RUN=true \
    bash "$devops_root/actions/resolve-native-assets/resolve.sh" 2>/dev/null; then
    echo "Expected an executable crate outside the repository to fail." >&2
    exit 1
  fi

  git tag example_native-native-v1.2.3

  # A release that already has its libraries builds only the missing executables.
  library_assets="example_native-1.2.3-macos-arm64-libexample_native.dylib"
  library_assets+=" example_native-1.2.3-macos-arm64-libexample_native.dylib.sha256"
  library_assets+=" example_native-1.2.3-windows-x64-example_native.dll"
  library_assets+=" example_native-1.2.3-windows-x64-example_native.dll.sha256"
  : > "$output"
  PATH="$fixture/bin:$PATH" \
    FAKE_RELEASE_EXISTS=true \
    FAKE_RELEASE_ASSETS="$library_assets example_native-1.2.3-windows-x64-example-worker.exe example_native-1.2.3-windows-x64-example-worker.exe.sha256" \
    GITHUB_REPOSITORY=hippolabs-org/example \
    GITHUB_REPOSITORY_OWNER=hippolabs-org \
    GITHUB_OUTPUT="$output" \
    NATIVE_CONFIG_PATH=native-assets.executables.json \
    NATIVE_DRY_RUN=true \
    bash "$devops_root/actions/resolve-native-assets/resolve.sh"
  targets="$(sed -n 's/^targets=//p' "$output")"
  [[ "$(jq 'length' <<< "$targets")" == "1" ]]
  [[ "$(jq -r '.[0].os' <<< "$targets")" == "macos" ]]
  [[ "$(jq -r '.[0].build_library' <<< "$targets")" == "false" ]]
  [[ "$(jq -r '.[0].executables | length' <<< "$targets")" == "1" ]]
  printf '\npub fn changed() {}\n' >> packages/example_native/rust/src/lib.rs
  git add .
  git commit -qm changed

  if failure_output="$(
    PATH="$fixture/bin:$PATH" \
      FAKE_RELEASE_EXISTS=true \
      GITHUB_REPOSITORY=hippolabs-org/example \
      GITHUB_REPOSITORY_OWNER=hippolabs-org \
      GITHUB_OUTPUT="$output" \
      NATIVE_CONFIG_PATH=native-assets.json \
      NATIVE_DRY_RUN=true \
      bash "$devops_root/actions/resolve-native-assets/resolve.sh" 2>&1
  )"; then
    echo "Expected unchanged Cargo version validation to fail." >&2
    exit 1
  fi
  grep -Fq 'Bump the Cargo package version before publishing.' <<< "$failure_output"
)
