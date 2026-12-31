param(
    [switch]$SkipAndroid,
    [string]$NdkVersion = "28.2.13676358"
)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
Push-Location $root
try {
    cargo build -p pwb-ffi --release
    if ($LASTEXITCODE -ne 0) { throw "Rust Windows build failed." }

    $windowsTarget = Join-Path $root "app/native/windows"
    New-Item -ItemType Directory -Force $windowsTarget | Out-Null
    Copy-Item (Join-Path $root "target/release/pwb_ffi.dll") `
        (Join-Path $windowsTarget "pwb_ffi.dll") -Force

    if ($SkipAndroid) { return }

    $androidHome = $env:ANDROID_HOME
    if ([string]::IsNullOrWhiteSpace($androidHome)) {
        throw "ANDROID_HOME is not set."
    }
    $ndkRoot = Join-Path $androidHome "ndk/$NdkVersion"
    if (-not (Test-Path $ndkRoot)) {
        throw "Android NDK $NdkVersion was not found at $ndkRoot."
    }
    $bin = Join-Path $ndkRoot "toolchains/llvm/prebuilt/windows-x86_64/bin"

    $targets = @(
        @{
            Rust = "aarch64-linux-android"
            Linker = "aarch64-linux-android21-clang.cmd"
            Abi = "arm64-v8a"
            Env = "CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER"
        },
        @{
            Rust = "x86_64-linux-android"
            Linker = "x86_64-linux-android21-clang.cmd"
            Abi = "x86_64"
            Env = "CARGO_TARGET_X86_64_LINUX_ANDROID_LINKER"
        },
        @{
            Rust = "i686-linux-android"
            Linker = "i686-linux-android21-clang.cmd"
            Abi = "x86"
            Env = "CARGO_TARGET_I686_LINUX_ANDROID_LINKER"
        },
        @{
            Rust = "armv7-linux-androideabi"
            Linker = "armv7a-linux-androideabi21-clang.cmd"
            Abi = "armeabi-v7a"
            Env = "CARGO_TARGET_ARMV7_LINUX_ANDROIDEABI_LINKER"
        }
    )

    $installedTargets = & rustup target list --installed
    foreach ($target in $targets) {
        if ($installedTargets -notcontains $target.Rust) {
            rustup target add $target.Rust
            if ($LASTEXITCODE -ne 0) { throw "Could not install Rust target $($target.Rust)." }
        }
        Set-Item -Path ("Env:" + $target.Env) -Value (Join-Path $bin $target.Linker)
        cargo build -p pwb-ffi --release --target $target.Rust
        if ($LASTEXITCODE -ne 0) { throw "Rust Android build failed for $($target.Rust)." }

        $so = Join-Path $root "target/$($target.Rust)/release/libpwb_ffi.so"
        $destinationDirectory = Join-Path $root "app/android/app/src/main/jniLibs/$($target.Abi)"
        New-Item -ItemType Directory -Force $destinationDirectory | Out-Null
        Copy-Item $so (Join-Path $destinationDirectory "libpwb_ffi.so") -Force
    }
}
finally {
    Pop-Location
}
