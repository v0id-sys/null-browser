#![cfg_attr(all(windows, not(debug_assertions)), windows_subsystem = "windows")]
use alpine_core::model;
use alpine_core::alpine;
#[cfg(windows)]
mod native;

#[cfg(windows)]
fn main() { native::run(); }

#[cfg(not(windows))]
fn main() { eprintln!("v0id Browser is a Windows 11 desktop application."); }
