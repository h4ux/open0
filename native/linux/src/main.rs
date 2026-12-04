// SPDX-License-Identifier: Apache-2.0
//! `open0`: Open0 for Linux. Milestone 0 is only the skeleton: it says what this computer
//! would tell a device. `open0 serve`, pairing and terminals come in milestone 1
//! (docs/LINUX.md).

#[cfg(any(target_os = "linux", test))]
mod system;

#[cfg(not(target_os = "linux"))]
fn main() {
    eprintln!("open0 (Open0 for Linux) only runs on Linux.");
    std::process::exit(1);
}

#[cfg(target_os = "linux")]
fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    match args.first().map(String::as_str) {
        Some("--version" | "version") => println!("open0 {}", env!("CARGO_PKG_VERSION")),
        Some("info") => {
            let d = system::this_device();
            println!("name: {}", system::host_name());
            println!("kind: {}", d.kind);
            println!("model: {}", d.model.unwrap_or_default());
            println!("os: {}", d.os.unwrap_or_default());
        }
        None | Some("help" | "--help" | "-h") => {
            println!("open0 {}: Open0 for Linux (early)\n", env!("CARGO_PKG_VERSION"));
            println!("  open0 info       what this computer tells a device");
            println!("  open0 version    the version");
        }
        Some(other) => {
            eprintln!("open0: unknown command {other:?}. Try open0 help.");
            std::process::exit(2);
        }
    }
}
