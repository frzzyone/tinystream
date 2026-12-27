//! Runs the Outpace engine inside the Tinystream app. See `tinystream.h`.
use std::ffi::{c_char, CStr};
use std::sync::{mpsc, Mutex};
use std::thread::JoinHandle;
use std::time::Duration;

struct Running {
    stop: tokio::sync::oneshot::Sender<()>,
    thread: JoinHandle<()>,
}

/// How long a stopping engine may wait for its connections to finish.
const STOP_LIMIT: Duration = Duration::from_secs(3);

static RUNNING: Mutex<Option<Running>> = Mutex::new(None);

/// Start the engine, first stopping any running one. Returns its loopback port, or 0.
///
/// # Safety
/// `data_dir` and `key` must be valid NUL-terminated strings.
#[no_mangle]
pub unsafe extern "C" fn tinystream_start(
    data_dir: *const c_char,
    share: bool,
    key: *const c_char,
) -> u16 {
    let text = |p| unsafe { CStr::from_ptr(p) }.to_str();
    let (Ok(dir), Ok(key)) = (text(data_dir), text(key)) else {
        return 0;
    };
    start(dir, share, key)
}

/// The engine serves only addresses that start with `/{key}/`: every program on the device can
/// reach its port.
pub fn start(data_dir: &str, share: bool, key: &str) -> u16 {
    if key.is_empty() {
        return 0;
    }
    let key = key.to_owned();
    let mut running = RUNNING.lock().unwrap_or_else(|e| e.into_inner());
    if let Some(old) = running.take() {
        let _ = old.stop.send(());
        let _ = old.thread.join();
    }
    // The engine takes a fixed address, so reserve a free port and hand it over.
    let Some(port) = std::net::TcpListener::bind("127.0.0.1:0")
        .and_then(|l| l.local_addr())
        .map(|a| a.port())
        .ok()
    else {
        return 0;
    };
    let share = if share { "1" } else { "0" };
    for (key, value) in [
        ("OUTPACE_BIND", format!("127.0.0.1:{port}").as_str()),
        ("OUTPACE_DATA_DIR", data_dir),
        ("OUTPACE_CACHE_DIR", &format!("{data_dir}/cache")),
        // Uploading only answers peers we already use; never listen for strangers.
        ("OUTPACE_ENABLE_SEEDING", share),
        ("OUTPACE_ENABLE_INBOUND", "0"),
        ("OUTPACE_ENABLE_PORT_MAPPING", "0"),
        ("OUTPACE_ENABLE_CAST", "0"),
        ("OUTPACE_ACE_COMPAT", "0"),
        // Short segments: playback starts sooner and runs closer to live.
        ("OUTPACE_HLS_SEGMENT_DURATION_MS", "2000"),
        ("OUTPACE_HLS_STARTUP_SEGMENTS", "4"),
    ] {
        std::env::set_var(key, value);
    }

    let (stop, stopped) = tokio::sync::oneshot::channel();
    let (ready, started) = mpsc::channel();
    let thread = std::thread::spawn(move || {
        let runtime = match tokio::runtime::Builder::new_multi_thread()
            .enable_all()
            .build()
        {
            Ok(runtime) => runtime,
            Err(error) => return eprintln!("[tinystream] runtime: {error}"),
        };
        let served = runtime.block_on(async {
            let config = ace_engine::runtime::config_from_env()?;
            let peers = ace_engine::runtime::bootstrap_peers_from_env();
            let mut engine = ace_engine::runtime::build_runtime(config, peers).await?;
            engine.http_key = Some(key);
            let (stopping, stop_began) = tokio::sync::oneshot::channel();
            let serve = ace_engine::runtime::serve_http_with_shutdown(
                engine,
                async move {
                    let _ = stopped.await;
                    let _ = stopping.send(());
                },
                move || {
                    let _ = ready.send(());
                },
            );
            tokio::select! {
                served = serve => served,
                // A clean stop waits for every connection, and one stuck client would hold it
                // forever. Dropping `serve` closes them.
                () = async {
                    if stop_began.await.is_err() {
                        std::future::pending::<()>().await;
                    }
                    tokio::time::sleep(STOP_LIMIT).await;
                } => Err("a connection did not close in time".into()),
            }
        });
        if let Err(error) = served {
            eprintln!("[tinystream] engine stopped: {error}");
        }
        runtime.shutdown_timeout(Duration::from_secs(2));
    });
    // A failed start drops `ready`, which ends the wait at once.
    if started.recv_timeout(Duration::from_secs(15)).is_err() {
        let _ = stop.send(());
        return 0;
    }
    *running = Some(Running { stop, thread });
    port
}

#[cfg(test)]
mod tests {
    use std::io::{Read, Write};

    fn healthy(port: u16) -> bool {
        answers(port, "/key/healthz")
    }

    fn answers(port: u16, path: &str) -> bool {
        let Ok(mut s) = std::net::TcpStream::connect(("127.0.0.1", port)) else {
            return false;
        };
        let request = format!("GET {path} HTTP/1.0\r\nHost: 127.0.0.1:{port}\r\n\r\n");
        let mut reply = String::new();
        s.write_all(request.as_bytes()).is_ok()
            && s.read_to_string(&mut reply).is_ok()
            && reply.starts_with("HTTP/1.0 200")
    }

    fn uploads() -> bool {
        let config = ace_engine::runtime::config_from_env().unwrap();
        assert!(!config.enable_inbound);
        config.enable_seeding
    }

    #[test]
    fn restarts_on_a_new_port_and_releases_the_old_one() {
        std::env::set_var("OUTPACE_PRIVATE_PEERS", "127.0.0.1:9"); // stay offline
        let dir = std::env::temp_dir().join(format!("tinystream-{}", std::process::id()));
        let dir = dir.to_str().unwrap();
        let first = super::start(dir, false, "key");
        assert!(first != 0 && healthy(first) && !uploads());
        for path in [
            "/healthz",
            "/streams",
            "/properties",
            "/kez/healthz",
            "//healthz",
        ] {
            assert!(!answers(first, path), "{path}");
        }
        let second = super::start(dir, true, "key");
        assert!(second != 0 && healthy(second) && uploads());
        assert!(!healthy(first));
    }
}
