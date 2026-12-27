//! Runs the app's engine by itself for tests: `serve <data dir>` prints its port and waits.
fn main() {
    let dir = std::env::args().nth(1).expect("data dir");
    println!("{}", tinystream::start(&dir, false));
    std::thread::park();
}
