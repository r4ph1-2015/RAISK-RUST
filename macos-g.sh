#!/usr/bin/env bash
set -euo pipefail

APP_NAME="raisk-desktop"
BUNDLE_DISPLAY_NAME="RaiSK"
BUNDLE_ID="gg.raisk.desktop"
PROJECT_DIR="${1:-$APP_NAME}"
DIST_DIR="dist"
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
ICON_SOURCE="$SCRIPT_DIR/raisk-rust.png"

if [[ ! -f "$ICON_SOURCE" ]]; then
    echo "Missing app icon source: $ICON_SOURCE" >&2
    exit 1
fi

echo "=== Setting up Rust project: $PROJECT_DIR ==="
mkdir -p "$PROJECT_DIR/src"
cd "$PROJECT_DIR"

cat << 'EOF' > Cargo.toml
[package]
name = "raisk-desktop"
version = "0.1.0"
edition = "2021"

[dependencies]
tao = "0.30"
wry = "0.47"
dirs = "5.0"

[profile.release]
opt-level = "z"
lto = true
codegen-units = 1
strip = true
EOF

cat << 'EOF' > src/main.rs
use std::fs;
use tao::{
    event::{Event, WindowEvent},
    event_loop::{ControlFlow, EventLoop},
    window::WindowBuilder,
};
use wry::{WebContext, WebViewBuilder};

#[cfg(target_os = "macos")]
use tao::platform::macos::{ActivationPolicy, EventLoopExtMacOS};

fn main() -> wry::Result<()> {
    #[allow(unused_mut)]
    let mut event_loop = EventLoop::new();

    #[cfg(target_os = "macos")]
    event_loop.set_activation_policy(ActivationPolicy::Regular);

    let window = WindowBuilder::new()
        .with_title("RaiSK.gg")
        .with_inner_size(tao::dpi::LogicalSize::new(1280.0, 800.0))
        .build(&event_loop)
        .expect("Failed to create window");

    let data_dir = dirs::data_local_dir()
        .unwrap_or_else(|| std::path::PathBuf::from("."))
        .join("raisk-desktop");
    let _ = fs::create_dir_all(&data_dir);

    let mut web_context = WebContext::new(Some(data_dir));

    let _webview = WebViewBuilder::with_web_context(&mut web_context)
        .with_url("https://www.raisk.gg/")
        .with_new_window_req_handler(|uri| {
            let _ = open_external(&uri);
            false
        })
        .build(&window)?;
    event_loop.run(move |event, _, control_flow| {
        *control_flow = ControlFlow::Wait;
        if let Event::WindowEvent {
            event: WindowEvent::CloseRequested,
            ..
        } = event
        {
            *control_flow = ControlFlow::Exit;
        }
    });
}

fn open_external(url: &str) -> std::io::Result<()> {
    #[cfg(target_os = "macos")]
    {
        std::process::Command::new("open").arg(url).spawn()?;
    }
    #[cfg(target_os = "windows")]
    {
        std::process::Command::new("cmd")
            .args(["/C", "start", "", url])
            .spawn()?;
    }
    #[cfg(target_os = "linux")]
    {
        std::process::Command::new("xdg-open").arg(url).spawn()?;
    }
    Ok(())
}
EOF

mkdir -p "$DIST_DIR"

echo "=== 1. Checking Rust targets ==="
rustup target add aarch64-apple-darwin x86_64-apple-darwin x86_64-pc-windows-msvc x86_64-unknown-linux-gnu

echo "=== 2. Building for macOS (Universal .app Bundle) ==="
cargo build --release --target aarch64-apple-darwin
cargo build --release --target x86_64-apple-darwin

APP_BUNDLE="$DIST_DIR/${BUNDLE_DISPLAY_NAME}.app"
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS"
mkdir -p "$APP_BUNDLE/Contents/Resources"

lipo -create   target/aarch64-apple-darwin/release/$APP_NAME   target/x86_64-apple-darwin/release/$APP_NAME   -output "$APP_BUNDLE/Contents/MacOS/$APP_NAME"

cat << EOF > "$APP_BUNDLE/Contents/Info.plist"
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>${BUNDLE_DISPLAY_NAME}</string>
    <key>CFBundleDisplayName</key>
    <string>${BUNDLE_DISPLAY_NAME}</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleVersion</key>
    <string>0.1.0</string>
    <key>CFBundleShortVersionString</key>
    <string>0.1.0</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>LSMinimumSystemVersion</key>
    <string>11.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSSupportsAutomaticGraphicsSwitching</key>
    <true/>
</dict>
</plist>
EOF

# Build AppIcon.icns from the project image if sips and iconutil are available
if command -v sips >/dev/null 2>&1 && command -v iconutil >/dev/null 2>&1; then
    ICONSET_DIR="temp_AppIcon.iconset"
    rm -rf "$ICONSET_DIR"
    mkdir -p "$ICONSET_DIR"

    for size in 16 32 128 256 512; do
        sips -z "$size" "$size" "$ICON_SOURCE" --out "$ICONSET_DIR/icon_${size}x${size}.png" >/dev/null
        double=$((size * 2))
        sips -z "$double" "$double" "$ICON_SOURCE" --out "$ICONSET_DIR/icon_${size}x${size}@2x.png" >/dev/null
    done

    iconutil -c icns "$ICONSET_DIR" -o "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
    rm -rf "$ICONSET_DIR"

    # Inject CFBundleIconFile into Info.plist
    /usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string AppIcon" "$APP_BUNDLE/Contents/Info.plist"
fi

# Ad-hoc sign the app bundle so macOS Gatekeeper lets it run cleanly locally
codesign --force --deep --sign - "$APP_BUNDLE" >/dev/null 2>&1 || true
echo "-> Created $APP_BUNDLE"

echo "=== Done! Artifacts in $PROJECT_DIR/$DIST_DIR ==="
ls -lh "$DIST_DIR"
