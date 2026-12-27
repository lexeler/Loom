#[cfg(target_os = "linux")]
mod input;
#[cfg(target_os = "linux")]
mod page;
#[cfg(target_os = "linux")]
mod pixels;
#[cfg(target_os = "linux")]
mod scripts;
#[cfg(target_os = "linux")]
mod tip;
#[cfg(target_os = "linux")]
mod window;
#[cfg(target_os = "linux")]
mod wire;

#[cfg(target_os = "linux")]
fn main() -> std::process::ExitCode {
    page::run()
}

#[cfg(not(target_os = "linux"))]
fn main() {}
