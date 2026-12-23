// Keep interface names, addresses and gateways out of snapshots and logs.
#[tokio::main(flavor = "current_thread")]
async fn main() {
    let route = netwatch::interfaces::default_route_interface().await;
    println!("{}", if route.is_some() { "present" } else { "unknown" });
}
