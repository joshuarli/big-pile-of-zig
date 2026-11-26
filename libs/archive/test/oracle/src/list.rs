use std::env;
use std::fs;
use xsh_archive::{Archive, Budget, Compression, Format, Limits, Source};

fn hex(bytes: &[u8]) -> String {
    let mut out = String::with_capacity(bytes.len() * 2);
    for byte in bytes {
        out.push_str(&format!("{byte:02x}"));
    }
    out
}

fn opt<T: std::fmt::Display>(value: Option<T>) -> String {
    match value {
        Some(value) => value.to_string(),
        None => "-".to_string(),
    }
}

fn main() {
    let mut args = env::args().skip(1);
    let format = match args.next().expect("usage: list.rs <tar|zip> <path>").as_str() {
        "tar" => Format::Tar,
        "zip" => Format::Zip,
        other => panic!("unknown format {other}"),
    };
    let path = args.next().expect("usage: list.rs <tar|zip> <path>");
    let bytes = fs::read(path).expect("fixture is readable");
    let mut archive = Archive::open(
        Source::from_bytes(bytes),
        format,
        Compression::Auto,
        Budget::uncancelable(Limits::default()),
    )
    .expect("fixture is a supported archive");
    loop {
        match archive.next_entry().expect("fixture listing succeeds") {
            Some(entry) => {
                let meta = entry.meta();
                println!(
                    "{}|{}|{}|{}|{}|{}|{}|{}|{}",
                    meta.kind.name(),
                    hex(&meta.name),
                    opt(meta.size),
                    opt(meta.mode),
                    opt(meta.modified),
                    opt(meta.uid),
                    opt(meta.gid),
                    hex(meta.link.as_deref().unwrap_or(&[])),
                    opt(meta.link_count),
                );
            }
            None => break,
        }
    }
    let finish = archive.finish(false).expect("fixture finish succeeds");
    println!(
        "finish|{}|{}",
        finish.contains(xsh_archive::Completion::STRUCTURE_COMPLETE),
        finish.contains(xsh_archive::Completion::OUTER_COMPLETE)
    );
}
