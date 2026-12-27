//! Runs the app's engine by itself for tests: `serve <data dir>` prints its port and waits. Its
//! addresses start with `/test`.
fn main() {
    let dir = std::env::args().nth(1).expect("data dir");
    println!("{}", tinystream::start(&dir, false, "test"));
    std::thread::park();
}
