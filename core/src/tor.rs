//! Embedded Arti client. All website connections cross a loopback-only SOCKS
//! listener and Tor. No DNS lookup or direct site TCP connection here.
use arti_client::{TorClient, config::TorClientConfigBuilder};
use std::{ffi::{c_char, CStr}, path::PathBuf, sync::{Arc, Mutex, OnceLock, atomic::{AtomicI32, Ordering}}, thread, time::Duration};
use tokio::{io::{AsyncRead, AsyncReadExt, AsyncWrite, AsyncWriteExt}, net::TcpListener, sync::{oneshot, Semaphore}, time::timeout};
const HANDSHAKE: Duration = Duration::from_secs(10);
const CONNECT: Duration = Duration::from_secs(60);
const BOOTSTRAP: Duration = Duration::from_secs(180);
const MAX_STREAMS: usize = 32;
const FAILED: i32 = -1;
const STOPPED: i32 = -2;
// Status is 0 when bootstrapping and a positive, ephemeral port when available.
struct Worker { status: Arc<AtomicI32>, stop: Option<oneshot::Sender<()>>, join: thread::JoinHandle<()> }
static WORKER: OnceLock<Mutex<Option<Worker>>> = OnceLock::new();
fn worker() -> &'static Mutex<Option<Worker>> { WORKER.get_or_init(||Mutex::new(None)) }

fn valid_name(name: &str) -> bool {
    // Reject literal IPs, short/local names, onion names (surface web only),
    // malformed hosts and blocked trackers before connecting.
    let h=name.to_ascii_lowercase();
    h.len() <= 253 && h.contains('.') && !h.ends_with('.') &&
        matches!(url::Host::parse(&h), Ok(url::Host::Domain(ref d)) if d == &h) &&
        ![".local",".localhost",".internal",".home.arpa",".onion",".test",".invalid"].iter().any(|s| h.ends_with(s)) &&
        h.split('.').all(|s| !s.is_empty() && s.len()<=63 &&
            !s.starts_with('-') && !s.ends_with('-') && s.bytes().all(|b| b.is_ascii_alphanumeric() || b==b'-')) &&
        crate::allowed(&format!("https://{h}/"))
}
async fn reply<S: AsyncWrite+Unpin>(s: &mut S, code: u8) -> std::io::Result<()> {
    s.write_all(&[5,code,0,1,0,0,0,0,0,0]).await
}
async fn read_request<S: AsyncRead+AsyncWrite+Unpin>(s: &mut S) -> std::io::Result<Option<String>> {
    let mut greeting=[0u8;2];
    s.read_exact(&mut greeting).await?;
    if greeting[0]!=5 || greeting[1]==0 { return Ok(None); }
    let mut methods=vec![0u8; greeting[1] as usize];
    s.read_exact(&mut methods).await?;
    if !methods.contains(&0) { s.write_all(&[5,255]).await?; return Ok(None); }
    s.write_all(&[5,0]).await?;
    let mut header=[0u8;4];
    s.read_exact(&mut header).await?;
    if header[0]!=5 || header[2]!=0 { reply(s,1).await?; return Ok(None); }
    if header[1]!=1 { reply(s,7).await?; return Ok(None); }
    if header[3]!=3 { reply(s,8).await?; return Ok(None); } // domain only
    let n=s.read_u8().await? as usize;
    let mut name=vec![0u8;n];
    s.read_exact(&mut name).await?;
    let port=s.read_u16().await?;
    let name=String::from_utf8(name).ok().filter(|h|port==443 && valid_name(h));
    if name.is_none() { reply(s,2).await?; }
    Ok(name)
}
async fn serve(root: PathBuf,status: Arc<AtomicI32>) -> Result<(),()> {
    let config=TorClientConfigBuilder::from_directories(root.join("state"),root.join("cache"))
        .build().map_err(|_|())?;
    let client=timeout(BOOTSTRAP,TorClient::create_bootstrapped(config)).await.map_err(|_|())?.map_err(|_|())?;
    // Prove that a Tor exit can open an HTTPS connection before exposing the port.
    let check=timeout(CONNECT,client.connect(("check.torproject.org",443))).await.map_err(|_|())?.map_err(|_|())?;
    drop(check);
    let server=TcpListener::bind(("127.0.0.1",0)).await.map_err(|_|())?;
    let port=server.local_addr().map_err(|_|())?.port();
    let budget=Arc::new(Semaphore::new(MAX_STREAMS));
    status.store(i32::from(port),Ordering::Release);
    loop {
        let (mut socket,_)=server.accept().await.map_err(|_|())?;
        let Ok(permit)=budget.clone().try_acquire_owned() else { drop(socket); continue };
        let client=client.clone();
        tokio::spawn(async move {
            let _permit=permit;
            let Ok(Ok(Some(host)))=timeout(HANDSHAKE,read_request(&mut socket)).await else { return };
            let mut upstream=match timeout(CONNECT,client.connect((host.as_str(),443))).await {
                Ok(Ok(stream))=>stream,
                _=> { let _=reply(&mut socket,4).await; return; }
            };
            if reply(&mut socket,0).await.is_err() { return; }
            // Web engines retain their end-to-end TLS session. No interception.
            let _=timeout(Duration::from_secs(3600),tokio::io::copy_bidirectional(&mut socket,&mut upstream)).await;
        });
    }
}
/// # Safety
/// root must be a valid NUL terminated UTF-8 app-owned directory path.
#[no_mangle]
pub unsafe extern "C" fn null_tor_start(root: *const c_char) -> u8 {
    if root.is_null() { return 0; }
    let Ok(path)=CStr::from_ptr(root).to_str() else {return 0};
    let root=PathBuf::from(path);
    if !root.is_absolute() { return 0; }
    let Ok(mut g)=worker().lock() else {return 0};
    if let Some(w)=g.as_ref() {
        if !w.join.is_finished() {return 0;}
    }
    if let Some(previous)=g.take() { let _=previous.join.join(); }
    let status=Arc::new(AtomicI32::new(0));
    let state=status.clone();
    let (stop,quit)=oneshot::channel();
    let join=thread::Builder::new().name("null-tor".into()).spawn(move|| {
        let Ok(rt)=tokio::runtime::Builder::new_multi_thread().worker_threads(2).enable_all().build() else {
            state.store(FAILED,Ordering::Release);return;
        };
        rt.block_on(async {
            tokio::select! {
                result=serve(root,state.clone())=> {let _=result;state.store(FAILED,Ordering::Release);}
                _=quit=>{state.store(STOPPED,Ordering::Release);}
            }
        });
        // Shutdown cancels all open streams, not just the listening socket.
        rt.shutdown_timeout(Duration::from_secs(2));
    });
    match join { Ok(join)=>{*g=Some(Worker{status,stop:Some(stop),join});1},Err(_)=>0}
}
#[no_mangle]
pub extern "C" fn null_tor_status() -> i32 {
    worker().lock().ok().and_then(|g|g.as_ref().map(|w| {
        if w.join.is_finished() && w.status.load(Ordering::Acquire)>=0 { FAILED }
        else {w.status.load(Ordering::Acquire)}
    })).unwrap_or(STOPPED)
}
#[no_mangle]
pub extern "C" fn null_tor_stop() {
    if let Ok(mut g)=worker().lock() {
        if let Some(w)=g.as_mut() {
            w.status.store(STOPPED,Ordering::Release);
            if let Some(stop)=w.stop.take() {let _=stop.send(());}
        }
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn domain_policy() {
        assert!(valid_name("example.org")); assert!(valid_name("WWW.example.org"));
        for h in ["localhost","127.0.0.1","192.168.1.1","1.1.1.1","a.local","a.onion","doubleclick.net","bad..org","foo:443","0x7f.0.0.1","a.test"] { assert!(!valid_name(h),"{h}"); }
    }
    async fn handshake(host:&str,port:u16,command:u8,kind:u8)->Option<String> {
        let (mut a,mut b)=tokio::io::duplex(1024);
        let task=tokio::spawn(async move{read_request(&mut a).await.unwrap()});
        let mut req=vec![5,1,0,5,command,0,kind,host.len() as u8];
        req.extend_from_slice(host.as_bytes());req.extend_from_slice(&port.to_be_bytes());
        b.write_all(&req).await.unwrap();
        task.await.unwrap()
    }
    #[tokio::test]
    async fn socks_rejects_non_https_or_other_commands() {
        assert_eq!(handshake("example.org",443,1,3).await.as_deref(),Some("example.org"));
        assert!(handshake("example.org",80,1,3).await.is_none());
        assert!(handshake("example.org",443,3,3).await.is_none());
        assert!(handshake("example.org",443,1,1).await.is_none());
        assert!(handshake("127.0.0.1",443,1,3).await.is_none());
    }
}
