// SPDX-License-Identifier: Apache-2.0
//! Runs the engine with real Tailcat on any OS, with no screen or input: for trying pairing
//! and sessions from the Open0 apps before the Windows app can.
//!
//!   cargo run -p open0-host --example serve -- /path/to/libtailcat.(dylib|so|dll) [help|connect]
//!
//! It prints a pairing link (secret: anyone with it can ask to pair), asks before allowing a
//! device, and logs the input it receives. State is kept in memory only.

use open0_host::engine::Snapshot;
use open0_host::{net::Tailcat, store::Store, Access, Desktop, Event, Host, NoVideo, Timing, Video, VideoOut};
use open0_proto::{DeviceInfo, DisplayInfo, InputEvent};
use std::io::BufRead;
use std::sync::{mpsc, Arc};

struct LogDesktop;

impl Desktop for LogDesktop {
    fn displays(&self) -> Vec<DisplayInfo> {
        vec![DisplayInfo { id: 1, name: "Display".into(), pixel_width: 1920, pixel_height: 1080 }]
    }
    fn input(&self, event: &InputEvent, _: bool) {
        println!("input: {event:?}");
    }
    fn start_video(&self, _: VideoOut) -> Box<dyn Video> {
        Box::new(NoVideo)
    }
}

fn main() {
    let mut args = std::env::args().skip(1);
    let lib = args.next().expect("usage: serve <libtailcat path> [help|connect]");
    let access = if args.next().as_deref() == Some("connect") { Access::Trusted } else { Access::Help };
    open0_tailcat::load(Some(lib.as_ref())).expect("load libtailcat");

    let (tx, rx) = mpsc::channel();
    let host = Host::new(
        Arc::new(Tailcat),
        Arc::new(LogDesktop),
        Store::memory(),
        "Open0 test host".into(),
        DeviceInfo { kind: "pc".into(), model: Some("Windows PC".into()), os: Some("Windows 11".into()) },
        Timing::default(),
        move |e| {
            let _ = tx.send(e);
        },
    );
    let url = host.open_pairing(access).expect("open pairing");
    println!("Pairing link ({access:?}), valid 5 minutes:\n{url}\n");

    let stdin = std::io::stdin();
    let mut last: Option<Snapshot> = None;
    for e in rx {
        match e {
            Event::PairingRequest(p) => {
                println!("{} wants to connect. Code {}. Allow? [y/N]", p.name, p.code);
                let mut line = String::new();
                let _ = stdin.lock().read_line(&mut line);
                host.answer_pairing(p.id, line.trim().eq_ignore_ascii_case("y"));
            }
            Event::Changed => {
                let s = host.snapshot();
                if last.as_ref().map(|l| (&l.session, &l.helper)) != Some((&s.session, &s.helper)) {
                    println!("session: {:?}, helper: {:?}", s.session, s.helper);
                }
                last = Some(s);
            }
            Event::Error(text) => eprintln!("error: {text}"),
        }
    }
}
