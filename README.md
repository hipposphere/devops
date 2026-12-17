# Hipposphere DevOps

Reusable GitHub Actions for Hipposphere projects and other repos
that want to share Hipposphere release automation.

The actions in this repository are used as steps in consuming project workflows.
They install and call the Hippo CLI released from
`hipposphere/hippo-cli`:

```sh
hippo release docker generate
hippo release version packages/app
hippo release flutter build ios_app_store
```

The release actions check out the consuming repository themselves. Configure
the runner, GitHub environment, and permissions on the calling job.

## Publish Dart Packages

Use the reusable workflow to validate and publish a Dart Pub workspace. It can
discover Rust-backed packages, build only missing native release assets, and
wait for those assets before publishing to Pub.

```yaml
name: Publish

on:
  workflow_dispatch:
    inputs:
      package_scope:
        required: false
        default: ""
      dry_run:
        type: boolean
        default: false

permissions:
  contents: write

jobs:
  publish:
    uses: hipposphere/devops/.github/workflows/publish-dart-packages.yml@main
    with:
      package_scope: ${{ inputs.package_scope }}
      dry_run: ${{ inputs.dry_run }}
      devops_ref: main
    secrets:
      pub_credentials: ${{ secrets.PUB_CREDENTIALS }}
      native_artifacts_token: ${{ secrets.NATIVE_ARTIFACTS_TOKEN }}
```

Publication is the default. Set `dry_run: true` explicitly to validate without
creating releases, building artifacts, or publishing packages.

### Publish step for repositories with their own job

Repositories without native assets keep their own job (runner, caches,
Docker or capture steps) and add the composite action after checkout. It sets
up Dart or Flutter, adds one or two Pub tokens, resolves the workspace, runs the
validation script and runs `melos publish` in dependency order.

```yaml
jobs:
  publish:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v5
        with:
          fetch-depth: 0
      - uses: hipposphere/devops/actions/publish-dart-packages@<tested commit>
        with:
          pub_registry: https://pub.dicto.org
          pub_credentials: ${{ secrets.PUB_CREDENTIALS }}
          flutter_version: 3.50.1
          package_scope: ${{ inputs.package_scope }}
          dry_run: ${{ inputs.dry_run }}
```

Optional inputs: `secondary_pub_registry` / `secondary_pub_credentials`,
`include_dependencies`, `ignore_warnings`, `skip_validation`, `no_published`,
`enforce_lockfile` and `validation_script` (empty skips validation).

Use a release tag such as `@v1` for both the reusable workflow reference and
`devops_ref` once that tag exists. The caller must grant `contents: write`
because a real release can create native GitHub releases and upload assets.
Dry runs do not create releases or upload native assets.

The optional `runner` input selects the runner for resolution and Dart
publication. `native_runner_overrides` maps native build runner labels to
alternatives, preserving each target triple and artifact name. For example,
`runner: blacksmith-4vcpu-ubuntu-2404` with
`native_runner_overrides: '{"ubuntu-latest":"blacksmith-4vcpu-ubuntu-2404"}'`
routes Linux x64/Android builds and publication through Blacksmith. Unmapped
labels keep their defaults. Cross-compiling runners must provide the target's
compiler, SDK, and linker. iOS builds select the device/simulator SDK and target
iOS 13.0 (macOS builds target 11.0); x64 Windows hosts initialize the MSVC ARM64 cross compiler when needed.

Workspaces that contain Flutter packages set `flutter_version` (and
`flutter_channel: beta` for a beta release, such as `3.50.0-0.1.pre`). Flutter
then replaces `dart_version`, resolves the workspace with `flutter pub get`, and
provides the `dart` and `flutter` commands for the Melos validation script.
Runners without a preinstalled Android NDK (`ANDROID_NDK_ROOT`), such as
Blacksmith, set `android_ndk_version` (for example `r28c`) to install one before
Android native builds.

Native packages are declared in `.hippo/native-assets.json`. Repositories
without this file skip native work automatically. See
[`examples/native-assets.json`](examples/native-assets.json) for a complete
example.

```json
{
  "version": 1,
  "packages": {
    "dart_http_server_runtime": {
      "crate": "packages/dart_http_server_runtime/rust/Cargo.toml",
      "native_inputs": ["packages/dart_http_server_runtime/rust"],
      "targets": ["linux-x64", "linux-arm64", "macos-arm64"],
      "linux_packages": ["pkg-config"]
    }
  }
}
```

Supported target names are `linux-x64`, `linux-arm64`, and `macos-arm64`.
Optional package fields are:

- `cargo_package`: Cargo package name when it differs from the Dart package.
- `toolchain`: repository-relative `rust-toolchain.toml` override.
- `library_base`: dynamic library basename without `lib` or its extension.
- `release_owner` and `release_repository`: GitHub release destination. They
  default to the calling repository. Cross-repository destinations require a
  `native_artifacts_token` with release write access.
- `linux_packages` and `macos_packages`: system packages installed before the
  build.
- `prepare_script`: repository-relative Bash script for package-specific native
  preparation. It receives `NATIVE_PACKAGE`, `NATIVE_TARGET_OS`,
  `NATIVE_TARGET_ARCH`, and `NATIVE_TARGET_TRIPLE`.
- `executables`: programs released next to the library, for example a helper
  process an app bundles. Each entry has a `name` and a repository-relative
  Cargo `crate` manifest, which may come from `prepare_script`, and optionally
  `cargo_package` and `bin` (both default to `name`) and `locked`. They are
  built for every target with the package's toolchain.

Native releases use `<package>-native-v<cargo-version>` tags. Artifacts use
`<package>-<cargo-version>-<os>-<arch>-<library>` names, executables
`<package>-<cargo-version>-<os>-<arch>-<name>` (with `.exe` on Windows), and
each has a matching `.sha256` file. A release that already has some of a
target's files builds and uploads only the missing ones. If native inputs changed after the current native release tag,
the workflow fails and requires a Cargo version bump instead of silently
reusing stale binaries.

## Setup Hippo

Use `actions/setup-hippo` when a workflow needs the `hippo` binary from
`hipposphere/hippo-cli`, generated Docker metadata, package version outputs, or a
short Hippo command.

```yaml
steps:
  - uses: actions/checkout@v5

  - id: hippo
    uses: hipposphere/devops/actions/setup-hippo@main
    with:
      version: 0.1.3
      docker-image: app
```

Useful outputs:

- `dockerfile`: generated Dockerfile path from `docker.yaml`
- `context`: Docker build context path
- `version`: package version from `pubspec.yaml`
- `version-tag`: tag-safe package version

Set `pub-cache-fallback: "true"` with `setup-flutter: "true"` and
`pub-get: "true"` to reuse packages from the same Flutter SDK, OS and
architecture after a lockfile change. Pub still resolves the current lockfiles.
The default keeps Flutter's exact cache lookup.

`setup-hippo` only generates Docker inputs. The consuming build action owns the
subsequent `docker buildx build` invocation so it can select platforms, tags,
caches, and its output mode.

Flutter projects can also set up Flutter and resolve dependencies:

```yaml
- uses: hipposphere/devops/actions/setup-hippo@main
  with:
    version: 0.1.3
    setup-flutter: "true"
    flutter-channel: stable
    flutter-version: 3.44.0
    pub-get: "true"
```

## Build Docker Image

Use the action from a project workflow to build a Docker image from
`docker.yaml` and publish it to GHCR, upload it as a workflow artifact, or copy
the archive to a server over SSH.

```yaml
jobs:
  app-image:
    runs-on: ubuntu-latest
    permissions:
      contents: read
      packages: write
    steps:
      - uses: hipposphere/devops/actions/build-docker-image@main
        with:
          hippo_version: 0.1.3
          image: app
          image_name: my-app
          output: ghcr
```

The action publishes these tags for `output: ghcr`:

- `ghcr.io/<owner>/<image_name>:v<version-tag>`
- `ghcr.io/<owner>/<image_name>:latest`
- `ghcr.io/<owner>/<image_name>:sha-<commit-sha>`

## Deploy Docker

Use the deploy action to copy Compose configuration and optional environment or
Docker image files to a server over SSH, then start the remote Compose stack.
The calling workflow must check out the repository or otherwise prepare the
configured source files before invoking the action.

```yaml
jobs:
  deploy:
    runs-on: ubuntu-latest
    timeout-minutes: 5
    permissions:
      contents: read
      packages: read
    steps:
      - uses: actions/checkout@v5

      - uses: hipposphere/devops/actions/deploy-docker@main
        with:
          source: deploy
          target: /home/deploy/app
          ssh_host: ${{ vars.SSH_HOST }}
          ssh_port: ${{ vars.SSH_PORT || '22' }}
          ssh_username: ${{ vars.SSH_USERNAME }}
          ssh_key: ${{ secrets.SSH_KEY }}
          ssh_password: ${{ secrets.SSH_PASSWORD }}
          env_file: ${{ secrets.APP_ENV }}
          login_ghcr: "true"
          ghcr_username: ${{ github.actor }}
          ghcr_token: ${{ secrets.GITHUB_TOKEN }}
```

For a private target reached through an SSH gateway, add these inputs to the
deploy action:

```yaml
ssh_proxy_host: ${{ vars.SSH_PROXY_HOST }}
ssh_proxy_port: ${{ vars.SSH_PROXY_PORT || '22' }}
ssh_proxy_username: ${{ vars.SSH_PROXY_USERNAME }}
ssh_proxy_key: ${{ secrets.SSH_KEY }}
ssh_key: ${{ secrets.DEPLOY_SSH_KEY || secrets.SSH_KEY }}
```

`ssh_host`, `ssh_port`, and `ssh_username` still identify the target server.
The proxy key authenticates the gateway; `ssh_key` authenticates the target.
Both file uploads and remote commands use the gateway. A gateway host requires
its username and key. Leave all gateway credentials empty for direct SSH.
Pin production callers to a tested commit of this action.

## Release Flutter

Use the generic Flutter release action from a project workflow for one configured
target from `flutter_release.yaml`.

```yaml
jobs:
  ios:
    runs-on: macos-15
    environment: release
    permissions:
      contents: read
    steps:
      - uses: hipposphere/devops/actions/release-flutter@main
        with:
          hippo_version: 0.1.3
          target: ios_app_store
          setup_ios_signing: "true"
          publish_ios_app_store: "true"
          app_store_connect_key_id: ${{ secrets.APP_STORE_CONNECT_KEY_ID }}
          app_store_connect_issuer_id: ${{ secrets.APP_STORE_CONNECT_ISSUER_ID }}
          app_store_connect_private_key: ${{ secrets.APP_STORE_CONNECT_PRIVATE_KEY }}
          ios_distribution_certificate_base64: ${{ secrets.IOS_DISTRIBUTION_CERTIFICATE_BASE64 }}
          ios_distribution_certificate_password: ${{ secrets.IOS_DISTRIBUTION_CERTIFICATE_PASSWORD }}
          ios_provisioning_profiles_base64: ${{ secrets.IOS_PROVISIONING_PROFILES_BASE64 }}
```

The action builds with:

```sh
hippo release flutter build --github-output <target>
```

When `publish_ios_app_store` is enabled, it then runs:

```sh
hippo release flutter publish ios-app-store --target <target>
```
