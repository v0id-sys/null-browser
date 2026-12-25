#![cfg_attr(all(windows, not(debug_assertions)), windows_subsystem = "windows")]
mod model;
mod alpine;
#[cfg(windows)]
mod native;

#[cfg(windows)]
fn main() { native::run(); }

#[cfg(not(windows))]
fn main() { eprintln!("v0id Browser is a Windows 11 desktop application."); }
