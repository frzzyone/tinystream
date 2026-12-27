//! Restarting must never hang the app, whatever the old engine's clients are doing.
use std::io::{Read, Write};
use std::net::TcpStream;
use std::time::{Duration, Instant};

fn healthy(port: u16) -> bool {
    let Ok(mut client) = TcpStream::connect(("127.0.0.1", port)) else {
        return false;
    };
    let mut answer = String::new();
    let _ = client
        .write_all(b"GET /key/healthz HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n");
    let _ = client.read_to_string(&mut answer);
    answer.starts_with("HTTP/1.1 200")
}

#[test]
fn a_stuck_connection_does_not_block_a_restart() {
    std::env::set_var("OUTPACE_PRIVATE_PEERS", "127.0.0.1:9");
    let dir = std::env::temp_dir().join(format!("tinystream-restart-{}", std::process::id()));
    let start = || tinystream::start(dir.to_str().unwrap(), false, "key");
    let old = start();
    assert!(healthy(old));
    let mut stuck = TcpStream::connect(("127.0.0.1", old)).unwrap();
    stuck.write_all(b"GET /healthz HTTP/1.1\r\nHo").unwrap();
    std::thread::sleep(Duration::from_millis(300));

    let began = Instant::now();
    let new = start();
    assert!(
        began.elapsed() < Duration::from_secs(8),
        "{:?}",
        began.elapsed()
    );
    assert!(healthy(new) && (new == old || !healthy(old)));

    // With nothing stuck, a restart does not wait for the limit.
    let began = Instant::now();
    assert!(healthy(start()));
    assert!(
        began.elapsed() < Duration::from_secs(3),
        "{:?}",
        began.elapsed()
    );
    let _ = std::fs::remove_dir_all(dir);
}
