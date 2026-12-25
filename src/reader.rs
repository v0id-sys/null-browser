// Optional read-only path. No WebView, cookies, active content or subresource requests.
use windows_sys::Win32::Networking::WinHttp::*;
use std::sync::mpsc::{self,Receiver};
const READER_DONE:u32=WM_APP+5;
const LIMIT_HTML:usize=1024*1024;
const UNAVAILABLE:&str="Text unavailable. Use the menu to switch off Text only for interactive or redirected sites.";
struct Http(*mut std::ffi::c_void);
impl Http {
    fn checked(h:*mut std::ffi::c_void)->Result<Self,&'static str>{
        if h.is_null(){Err(UNAVAILABLE)}else{Ok(Self(h))}
    }
}
impl Drop for Http{fn drop(&mut self){unsafe{WinHttpCloseHandle(self.0);}}}
fn article(html:&str)->Result<String,&'static str>{
    use scraper::{Html,Selector,ElementRef};
    let doc=Html::parse_document(html);
    let scope=["article","main","body"].iter().find_map(|s|doc.select(&Selector::parse(s).unwrap()).next()).ok_or(UNAVAILABLE)?;
    let mut out=String::new();
    for node in scope.descendants(){
        let Some(t)=node.value().as_text() else{continue};
        let mut block=false;
        let skip=node.ancestors().filter_map(ElementRef::wrap).any(|e|{
            let name=e.value().name();
            if matches!(name,"p"|"h1"|"h2"|"h3"|"li"|"div"|"section"|"blockquote") && e.first_child().is_some_and(|n|n.id()==node.id()){block=true}
            matches!(name,"script"|"style"|"svg"|"nav"|"form"|"template"|"noscript"|"footer"|"iframe") || e.value().attr("hidden").is_some()
        });
        if skip || t.trim().is_empty(){continue}
        if block&&!out.is_empty(){out.push_str("\r\n\r\n")}
        for word in t.split_whitespace(){
            if out.len()+word.len()>120000{out.push_str("\r\n[Text shortened]");return Ok(out)}
            out.push_str(word);out.push(' ');
        }
    }
    if out.is_empty(){Err(UNAVAILABLE)}else{Ok(out)}
}
fn read_page(input:&str)->Result<String,&'static str>{
    let u=url::Url::parse(input).map_err(|_|UNAVAILABLE)?;
    if u.scheme()!="https"||!u.username().is_empty()||u.password().is_some(){return Err("Text only requires a public HTTPS URL without credentials.")}
    let host=wide(u.host_str().ok_or(UNAVAILABLE)?);
    let path=wide(&u[url::Position::BeforePath..url::Position::AfterQuery]);
    unsafe{
        let session=Http::checked(WinHttpOpen(wide("v0id Reader/0.5").as_ptr(),WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY,null(),null(),0))?;
        if WinHttpSetTimeouts(session.0,4000,5000,5000,8000)==0{return Err(UNAVAILABLE)}
        let conn=Http::checked(WinHttpConnect(session.0,host.as_ptr(),u.port_or_known_default().ok_or(UNAVAILABLE)?,0))?;
        let req=Http::checked(WinHttpOpenRequest(conn.0,wide("GET").as_ptr(),path.as_ptr(),null(),null(),null_mut(),WINHTTP_FLAG_SECURE))?;
        let disabled:u32=WINHTTP_DISABLE_COOKIES|WINHTTP_DISABLE_AUTHENTICATION|WINHTTP_DISABLE_REDIRECTS;
        if WinHttpSetOption(req.0,WINHTTP_OPTION_DISABLE_FEATURE,(&disabled as *const u32).cast_mut().cast(),4)==0||
            WinHttpSendRequest(req.0,null(),0,null_mut(),0,0,0)==0||WinHttpReceiveResponse(req.0,null_mut())==0{return Err(UNAVAILABLE)}
        let mut status=0u32;let mut len=4;
        if WinHttpQueryHeaders(req.0,WINHTTP_QUERY_STATUS_CODE|WINHTTP_QUERY_FLAG_NUMBER,null(),(&mut status as *mut u32).cast(),&mut len,null_mut())==0||status!=200{return Err(UNAVAILABLE)}
        let mut mime=[0u16;256];len=512;
        if WinHttpQueryHeaders(req.0,WINHTTP_QUERY_CONTENT_TYPE,null(),mime.as_mut_ptr().cast(),&mut len,null_mut())==0{return Err(UNAVAILABLE)}
        let content=String::from_utf16_lossy(&mime[..len as usize/2]);
        if !content.split(';').next().unwrap_or("").trim().eq_ignore_ascii_case("text/html"){return Err("Only HTML pages can be read here.")}
        let mut data=Vec::new();let mut buf=[0u8;16384];
        let start=std::time::Instant::now();
        loop{
            let mut n=0;
            if start.elapsed().as_secs()>15||WinHttpReadData(req.0,buf.as_mut_ptr().cast(),16384,&mut n)==0{return Err(UNAVAILABLE)}
            if n==0{break}
            if data.len()+n as usize>LIMIT_HTML{return Err("Page exceeds the 1 MiB text mode limit.")}
            data.extend_from_slice(&buf[..n as usize]);
        }
        article(std::str::from_utf8(&data).map_err(|_|UNAVAILABLE)?)
    }
}
impl App{
    fn reading(&self)->bool{prefs().text_only&&!self.tabs.current().url.is_empty()}
    fn show_article(&mut self,body:&str){
        unsafe{
            SetWindowTextW(self.reader,wide(body).as_ptr());
            ShowWindow(self.reader,SW_SHOWNA);
            self.sync_wallpaper();self.search_layout();
        }
    }
    fn begin_article(&mut self,url:String){
        self.unload();
        self.loading=true;
        self.show_article("Loading text…");
        self.tabs.current_mut().title="Text only".into();
        let gen=self.generation;
        let hwnd=self.hwnd as isize;
        let (tx,rx)=mpsc::channel();
        self.pending=Some(rx);
        static BUSY:std::sync::atomic::AtomicBool=std::sync::atomic::AtomicBool::new(false);
        use std::sync::atomic::Ordering;
        if BUSY.swap(true,Ordering::AcqRel){
            self.loading=false;self.show_article("A previous request is finishing. Press F5 to retry.");return
        }
        if std::thread::Builder::new().spawn(move||{
            let result=read_page(&url);
            BUSY.store(false,Ordering::Release);
            if tx.send(result).is_ok(){unsafe{PostMessageW(hwnd as HWND,READER_DONE,gen as usize,0);}}
        }).is_err(){
            BUSY.store(false,Ordering::Release);
            self.loading=false;self.show_article(UNAVAILABLE);
        }
        self.redraw();
    }
    fn finish_article(&mut self,gen:u64){
        if self.generation!=gen||!self.reading(){return}
        if let Some(result)=self.pending.take().and_then(|rx|rx.try_recv().ok()){
            self.loading=false;
            let ok=result.is_ok();
            self.show_article(result.as_deref().unwrap_or_else(|e|*e));
            unsafe{SetWindowTextW(self.hwnd,wide(if ok{"Text loaded — v0id Browser"}else{"Text unavailable — v0id Browser"}).as_ptr());}
            self.redraw()
        }
    }
}
#[test]fn reading_omits_scripts(){
    let s=article("<body>outer<main><style>hidden</style><p>One &amp; two</p><script>bad</script><p>Three</p></main></body>").unwrap();
    assert!(s.contains("One & two")&&s.contains("Three")&&!s.contains("bad")&&!s.contains("hidden")&&!s.contains("outer"));
    assert!(read_page("http://example.org/").is_err());
}
