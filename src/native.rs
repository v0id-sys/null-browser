use crate::model::{resolve, web_url, Tabs, MAX_TABS};
use raw_window_handle::{HasWindowHandle, HandleError, RawWindowHandle, Win32WindowHandle, WindowHandle};
use std::{cell::RefCell, num::NonZeroIsize, path::PathBuf, ptr::{null, null_mut}};
use windows_sys::Win32::{
    Foundation::*,
    Graphics::{Gdi::*, Dwm::DwmSetWindowAttribute},
    System::{Com::*, LibraryLoader::GetModuleHandleW},
    UI::{HiDpi::*, Input::KeyboardAndMouse::*, WindowsAndMessaging::*},
};
use wry::{dpi::{PhysicalPosition, PhysicalSize}, NewWindowResponse, PageLoadEvent, Rect, WebContext, WebView, WebViewBuilder, WebViewBuilderExtWindows};

const EVENTS: u32 = WM_APP + 1;
const CTRL: u32 = WM_APP + 2;
const TOP:i32=91;







const fn rgb(r: u32, g: u32, b: u32) -> u32 { r | g << 8 | b << 16 }
fn wide(s: &str) -> Vec<u16> { s.encode_utf16().map(|u| if u == 0 { 0xfffd } else { u }).chain(Some(0)).collect() }
fn rect(l: i32, t: i32, r: i32, b: i32) -> RECT { RECT { left: l, top: t, right: r, bottom: b } }

struct Parent(HWND);
impl HasWindowHandle for Parent {
    fn window_handle(&self) -> Result<WindowHandle<'_>, HandleError> {
        let hwnd = NonZeroIsize::new(self.0 as isize).ok_or(HandleError::Unavailable)?;
        let raw = RawWindowHandle::Win32(Win32WindowHandle::new(hwnd));
        Ok(unsafe { WindowHandle::borrow_raw(raw) })
    }
}

enum Notice { Loading(u64, String), Loaded(u64, String), Title(u64, String), Popup(u64, String) }
thread_local! {
    static APP: RefCell<Option<App>> = const { RefCell::new(None) };
    static QUEUE: RefCell<Vec<Notice>> = const { RefCell::new(Vec::new()) };
}
fn notify(hwnd: isize, event: Notice) {
    QUEUE.with(|q| q.borrow_mut().push(event));
    unsafe { PostMessageW(hwnd as HWND, EVENTS, 0, 0); }
}

struct App {
    hwnd: HWND,
    address: HWND,
    reader:HWND,
    pending:Option<Receiver<Result<String,&'static str>>>,
    search: HWND,
    symbols: HFONT,
    small: HFONT,
    hover: usize,
    landscape: bool,
    sky: Vec<u32>,
    host: HWND,
    edit_brush: HBRUSH,
    normal: HFONT,
    bold: HFONT,
    logo: HFONT,
    hero: HFONT,
    scale: f64,
    context: WebContext,
    tabs: Tabs,
    view: Option<WebView>,
    generation: u64,
    serial:u64,
    parked:Option<(u64,u64,WebView)>,
    recent:Vec<Entry>,
    loading: bool,
    status: String,
    width: i32,
    height: i32,
}

impl Drop for App {
    fn drop(&mut self) {
        self.view.take();self.parked.take();
        unsafe {
            DeleteObject(self.edit_brush);
            for font in [self.normal, self.bold, self.logo, self.hero,self.small,self.symbols] { DeleteObject(font); }
        }
    }
}

fn profile() -> PathBuf {
    std::env::var_os("LOCALAPPDATA").map(PathBuf::from).unwrap_or_else(std::env::temp_dir)
        .join("v0id").join("Browser").join("WebView2")
}

impl App {
    unsafe fn new(hwnd: HWND) -> Result<Self, String> {
        let hinst = GetModuleHandleW(null());
        let scale = (GetDpiForWindow(hwnd).max(96) as f64) / 96.0;
        let address = CreateWindowExW(0, wide("EDIT").as_ptr(), wide("").as_ptr(),
            WS_CHILD | WS_VISIBLE | WS_TABSTOP | ES_AUTOHSCROLL as u32,
            0, 0, 1, 1, hwnd, null_mut(), hinst, null());
        let search=CreateWindowExW(0,wide("EDIT").as_ptr(),wide("").as_ptr(),
            WS_CHILD|WS_VISIBLE|WS_TABSTOP|ES_AUTOHSCROLL as u32,
            0,0,1,1,hwnd,null_mut(),hinst,null());
        let reader=CreateWindowExW(0,wide("EDIT").as_ptr(),null(),WS_CHILD|WS_VSCROLL|(ES_MULTILINE|ES_AUTOVSCROLL|ES_READONLY) as u32,0,0,1,1,hwnd,null_mut(),hinst,null());
        if reader.is_null(){return Err("Could not create text control.".into())}
        let host = CreateWindowExW(0, wide("STATIC").as_ptr(), null(),
            WS_CHILD | WS_CLIPCHILDREN | WS_CLIPSIBLINGS,
            0, 0, 1, 1, hwnd, null_mut(), hinst, null());
        if address.is_null() || search.is_null() || host.is_null() { return Err("Could not create native controls.".into()); }
        let font = |size: i32, weight: i32| CreateFontW(
            -((size as f64 * scale).round() as i32), 0, 0, 0, weight, 0, 0, 0,
            1, 0, 0, 5, 0, wide("Segoe UI").as_ptr());
        let normal = font(15, 400);
        let icon_font=|size:f64|CreateFontW(-(size*scale).round() as i32,0,0,0,400,0,0,0,1,0,0,5,0,wide("Segoe Fluent Icons").as_ptr());
        SendMessageW(reader,WM_SETFONT,normal as usize,1);
        SendMessageW(reader,0xd3,3,0x00180018);
        SendMessageW(search,WM_SETFONT,normal as usize,1);
        SendMessageW(search,0x1501,1,wide("Search or enter a URL").as_ptr() as isize);
        for edit in [address,search] {SendMessageW(edit,0x00c5,8192,0);}
        SendMessageW(address, WM_SETFONT, normal as usize, 1);
        SendMessageW(address, 0x1501, 1, wide("Search or enter a website").as_ptr() as isize);
        let data = profile();
        std::fs::create_dir_all(&data).map_err(|e| e.to_string())?;
        Ok(Self { hwnd, reader,pending:None,address, search, symbols:icon_font(16.),small:icon_font(11.),
            hover:0,landscape:!prefs().plain&&!prefs().gaming,sky:if prefs().plain||prefs().gaming{vec![]}else{crate::alpine::render()},host, edit_brush: CreateSolidBrush(palette(2)),
            normal, bold: font(13, 600), logo: font(28, 700), hero: font(69, 700), scale,
            context: WebContext::new(Some(data)), tabs: Tabs::new(), view: None, generation: 0,serial:0,parked:None,recent:vec![],
            loading: false, status: String::new(), width: 0, height: 0 })
    }
    unsafe fn rebuild_fonts(&mut self) {
        let old=[self.normal,self.bold,self.logo,self.hero,self.symbols,self.small];
        let font=|size:i32,weight:i32,name:&str|CreateFontW(-self.px(size),0,0,0,weight,0,0,0,1,0,0,5,0,wide(name).as_ptr());
        let fonts=[font(15,400,"Segoe UI"),font(13,600,"Segoe UI"),font(28,700,"Segoe UI"),font(69,700,"Segoe UI"),font(16,400,"Segoe Fluent Icons"),font(11,400,"Segoe Fluent Icons")];
        [self.normal,self.bold,self.logo,self.hero,self.symbols,self.small]=fonts;
        for edit in [self.address,self.search,self.reader]{SendMessageW(edit,WM_SETFONT,self.normal as usize,1);}
        for f in old{DeleteObject(f);}
    }
    fn px(&self, n: i32) -> i32 { (n as f64 * self.scale).round() as i32 }
    fn logical(&self, n: i32) -> i32 { (n as f64 / self.scale).round() as i32 }
    fn logical_width(&self) -> i32 { self.logical(self.width) }
    fn tab_width(&self) -> i32 {
        ((self.logical_width() - 212) / self.tabs.items.len() as i32).clamp(48, 210)
    }
    fn bounds(&self) -> Rect {
        Rect { position: PhysicalPosition::new(0, 0).into(),
            size: PhysicalSize::new(self.width.max(1) as u32, (self.height - self.px(TOP)).max(1) as u32).into() }
    }
    fn layout(&mut self) {
        unsafe {
            let mut r = rect(0,0,0,0); GetClientRect(self.hwnd, &mut r);
            self.width = r.right; self.height = r.bottom;
            let p = |n| self.px(n);
            MoveWindow(self.address,p(198),p(57),(self.width-p(289)).max(1),p(21),1);
            self.search_layout();
            MoveWindow(self.reader,0,p(TOP),self.width,(self.height-p(TOP)).max(1),1);
            MoveWindow(self.host, 0, p(TOP), self.width, (self.height - p(TOP)).max(1), 1);
        }
        if let Some(v) = &self.view { let _ = v.set_bounds(self.bounds()); }
        self.redraw();
    }
    fn redraw(&self) { unsafe {
        if self.view.is_some() {InvalidateRect(self.hwnd,&rect(0,0,self.width,self.px(TOP)),0);}
        else {InvalidateRect(self.hwnd,null(),0);}
    } }
    fn set_address(&self, s: &str) { unsafe { SetWindowTextW(self.address, wide(s).as_ptr()); } }
    fn edit_text(&self, edit:HWND) -> String {
        unsafe {
            let len = GetWindowTextLengthW(edit).max(0);
            let mut buf = vec![0u16; (len + 1) as usize];
            let n = GetWindowTextW(edit, buf.as_mut_ptr(), len + 1).max(0);
            String::from_utf16_lossy(&buf[..n as usize])
        }
    }
    fn focus_address(&self) {
        unsafe { SetFocus(self.address); SendMessageW(self.address, 0x00b1, 0, -1); }
    }
    fn save_url(&mut self) {
        if let Some(v) = &self.view {
            if let Ok(url) = v.url() { if web_url(&url) { self.tabs.current_mut().url = url; } }
        }
    }
    fn sleeping(&self)->bool {
        self.view.is_none()&&!self.reading()&&!self.tabs.current().url.is_empty()
    }
    fn standby(&mut self){
        if self.sleeping(){self.restore();return}
        if self.view.is_none(){self.prompt("Open a website in full mode first.",false);return}
        if !self.prompt("Sleep the current tab? Only its URL will remain. This stops playback and can interrupt downloads or discard unsaved forms and page history. Press F5 to reload later.",true){return}
        self.save_url();
        self.unload();
        self.sync_wallpaper();
        self.search_layout();
        self.status="Tab asleep   ·   Press F5 to reload".into();
        unsafe{
            SetWindowTextW(self.hwnd,wide("Tab asleep — v0id Browser").as_ptr());
            SetWindowTextW(self.search,wide("").as_ptr());
            SetFocus(self.search);
        }
    }
    fn update_visibility(&self,minimized:bool){
        if let Some(v)=&self.view {let _=v.set_visible(!(minimized&&prefs().gaming));}
    }
    fn unload(&mut self) {
        self.serial+=1;self.generation=self.serial;
        self.view.take();
        self.loading = false;
        self.pending=None;
        unsafe { ShowWindow(self.host, SW_HIDE);ShowWindow(self.reader,SW_HIDE);SetWindowTextW(self.reader,wide("").as_ptr()); }
    }
    fn restore(&mut self) {
        self.status.clear();
        unsafe {SetWindowTextW(self.hwnd,wide("v0id Browser").as_ptr());}
        let url = self.tabs.current().url.clone();
        self.set_address(&url);
        if let Some(v)=&self.view{
            let _=v.set_visible(true);
            unsafe{ShowWindow(self.host,SW_SHOW);SetWindowTextW(self.hwnd,wide(&format!("{} — v0id Browser",self.tabs.current().title)).as_ptr());}
            if let Ok(actual)=v.url(){self.set_address(&actual);self.tabs.current_mut().url=actual;}
            let _=v.focus();self.sync_wallpaper();self.layout();return
        }
        if url.is_empty() {
            self.sync_wallpaper();
            self.search_layout();
            unsafe {SetWindowTextW(self.search,wide("").as_ptr());SetFocus(self.search);}
            self.redraw();
        } else { self.navigate(url); }
    }
    fn switch_view(&mut self,target:u64){
        self.save_url();
        let next=if self.parked.as_ref().is_some_and(|p|p.0==target){self.parked.take()}else{None};
        if prefs().keep && !self.loading {
            if let Some(v)=self.view.take(){
                if v.set_visible(false).is_ok(){self.parked=Some((self.tabs.current().id,self.generation,v));}
            }
        }
        self.unload();
        if let Some((_,g,v))=next{self.generation=g;self.view=Some(v);}
    }
    fn new_tab(&mut self) {
        if self.tabs.items.len() == MAX_TABS {
            unsafe {MessageBoxW(self.hwnd,wide("Close a tab before opening another. This preview allows eight tabs.").as_ptr(),wide("v0id Browser").as_ptr(),MB_OK|MB_ICONINFORMATION);}
            self.redraw(); return;
        }
        self.switch_view(0); self.tabs.add(); self.restore();
    }
    fn select(&mut self, i: usize) {
        if i >= self.tabs.items.len() || i == self.tabs.active { return; }
        self.switch_view(self.tabs.items[i].id); self.tabs.active = i; self.restore();
    }
    fn close(&mut self, i: usize) {
        if i >= self.tabs.items.len() { return; }
        if self.parked.as_ref().is_some_and(|p|p.0==self.tabs.items[i].id){self.parked=None;}
        if i == self.tabs.active { self.unload(); self.tabs.close(i);
            if self.parked.as_ref().is_some_and(|p|p.0==self.tabs.current().id){
                let (_,g,v)=self.parked.take().unwrap();self.generation=g;self.view=Some(v);
            }
            self.restore(); }
        else { self.tabs.close(i); self.redraw(); }
    }
    fn home(&mut self) {
        self.unload();
        let t = self.tabs.current_mut();
        t.url.clear(); t.title = "New tab".into();
        self.restore();
    }
    fn submit(&mut self) {
        if let Some(url) = search_url(&self.edit_text(self.address)) { self.navigate(url); }
    }
    fn navigate(&mut self, url: String) {
        if !web_url(&url) { return; }
        self.tabs.current_mut().url = url.clone();
        self.set_address(&url);
        if prefs().text_only{self.begin_article(url);return}
        self.status.clear();
        self.loading = true;
        if let Some(v) = &self.view {
            if let Err(e) = v.load_url(&url) { self.status = e.to_string(); self.loading = false; }
            let _ = v.focus();
            self.redraw(); return;
        }
        self.serial+=1;self.generation=self.serial;
        let gen = self.generation;
        let hwnd = self.hwnd as isize;
        let parent = Parent(self.host);
        let bounds = self.bounds();
        self.status = "Starting web renderer…".into();
        self.redraw();
        // The home page and tabs are native; only this foreground tab creates a WebView2.
        let result = WebViewBuilder::new_with_web_context(&mut self.context)
            .with_url(&url)
            .with_bounds(bounds)
            .with_background_color((8,10,15,255))
            .with_additional_browser_args("--disable-features=msWebOOUI,msPdfOOUI --no-first-run")
            .with_devtools(false)
            .with_navigation_handler(|u| web_url(&u) || u == "about:blank")
            .with_document_title_changed_handler(move |title| notify(hwnd, Notice::Title(gen, title)))
            .with_on_page_load_handler(move |event, url| match event {
                PageLoadEvent::Started => notify(hwnd, Notice::Loading(gen, url)),
                PageLoadEvent::Finished => notify(hwnd, Notice::Loaded(gen, url)),
            })
            .with_new_window_req_handler(move |url, _| {
                if web_url(&url) { notify(hwnd, Notice::Popup(gen, url)); }
                NewWindowResponse::Deny
            })
            .build_as_child(&parent);
        match result {
            Ok(v) => {
                self.view = Some(v);
                self.sync_wallpaper();
                self.search_layout();
                self.status.clear();
                unsafe { ShowWindow(self.host, SW_SHOW); }
                self.layout();
                if let Some(v) = &self.view { let _ = v.focus(); }
            }
            Err(e) => { self.sync_wallpaper(); self.search_layout(); self.loading = false; self.status = format!("WebView2 failed: {e}. Install the Windows WebView2 Runtime."); }
        }
        unsafe { PostMessageW(self.hwnd, EVENTS, 0, 0); }
        self.redraw();
    }
    fn notice(&mut self, n: Notice) {
        let gen = match &n { Notice::Loading(g,_) | Notice::Loaded(g,_) | Notice::Title(g,_) | Notice::Popup(g,_) => *g };
        if gen != self.generation || self.view.is_none() { return; }
        match n {
            Notice::Loading(_, u) | Notice::Loaded(_, u) if !web_url(&u) => {}
            Notice::Loading(_, u) => {
                self.loading = true;
                self.tabs.current_mut().url = u.clone();
                unsafe { if GetFocus() != self.address { self.set_address(&u); } }
            }
            Notice::Loaded(_, u) => {
                if let Ok(mut link)=url::Url::parse(&u){
                    let _=link.set_password(None);let _=link.set_username("");
                    link.set_fragment(None);link.set_query(None);
                    let site=link.to_string();
                    self.recent.retain(|e|e.site!=site);
                    self.recent.insert(0,Entry{site,user:link.path().to_owned(),secret:String::new()});
                    self.recent.truncate(100);
                }
                self.loading = false;
                self.tabs.current_mut().url = u.clone();
                unsafe { if GetFocus() != self.address { self.set_address(&u); } }
            }
            Notice::Title(_, t) => { if !t.trim().is_empty() { let cleaned:String=t.chars().filter(|c|!c.is_control()).take(160).collect();
                unsafe {SetWindowTextW(self.hwnd,wide(&format!("{} — v0id Browser",cleaned)).as_ptr());}
                self.tabs.current_mut().title=cleaned; } }
            Notice::Popup(_, u) => { if self.tabs.items.len()<MAX_TABS { self.new_tab(); self.navigate(u); } }
        }
        self.redraw();
    }
    fn command(&mut self, id: usize) {
        match id {
            1 => self.focus_address(), 2 => self.new_tab(), 3 => self.close(self.tabs.active),
            4 if self.sleeping()=>self.restore(),
            4 if self.reading()=>self.begin_article(self.tabs.current().url.clone()),
            4 => { if let Some(v) = &self.view { let _ = v.reload(); } },
            5 => self.submit(),
            6 => { let n = (self.tabs.active + 1) % self.tabs.items.len(); self.select(n); },
            7 => { if let Some(v) = &self.view { let _ = v.go_back(); } },
            8 => { if let Some(v) = &self.view { let _ = v.go_forward(); } },
            9 => self.home(),
            MINIMIZE => unsafe { PostMessageW(self.hwnd,WM_SYSCOMMAND,SC_MINIMIZE as usize,0); },
            MAXIMIZE => unsafe { PostMessageW(self.hwnd,WM_SYSCOMMAND,if IsZoomed(self.hwnd)!=0 {SC_RESTORE} else {SC_MAXIMIZE} as usize,0); },
            CLOSE => unsafe { PostMessageW(self.hwnd,WM_CLOSE,0,0); },
            WALL | ALPINE | 31..=40 => self.apply(id),
            49=>{
                self.apply(49);
                self.update_visibility(unsafe{IsIconic(self.hwnd)!=0});
                self.layout();
            }
            50=>self.standby(),
            48=>{
                if self.view.is_some()||self.parked.is_some(){
                    if !self.prompt("Changing modes unloads open pages and may discard unsaved input. Continue?",true){return}
                }
                self.save_url();self.unload();self.parked=None;
                self.apply(48);self.restore();
            }
            30=>self.settings(),
            43=>{if self.recent.is_empty(){self.prompt("No recent pages in this session.",false);}
                else if let Some(i)=self.pick_saved(&self.recent,false){self.navigate(self.recent[i].site.clone());}},
            44=>{if std::process::Command::new("explorer.exe").arg("shell:Downloads").spawn().is_err(){self.prompt("Could not open Downloads.",false);}},
            45=>self.recent.clear(),
            47=>if let Err(e)=export_marks(self.hwnd){self.prompt(&e,false);},
            46=>if let Err(e)=self.library_action(id){self.prompt(&e,false);},
            SEARCH_HOME => unsafe { SetFocus(self.search); },
            SUBMIT_HOME => self.submit_home(),
            MENU => self.open_menu(),
            IMPORT_CSV|IMPORT_LINKS|SAVED|FILL|CLEAR|ADD_MARK=>{if let Err(e)=self.library_action(id){self.prompt(&e,false);}},
            n if (SWITCH..SWITCH+MAX_TABS).contains(&n)=>self.select(n-SWITCH),
            n if (REMOVE..REMOVE+MAX_TABS).contains(&n)=>self.close(n-REMOVE),
            n if (SITE..SITE+LINKS.len()).contains(&n)=>self.navigate(LINKS[n-SITE].1.to_owned()),
            _ => (),
        }
        self.redraw();
    }
}
include!("appearance.rs");
include!("reader.rs");
include!("native_ui.rs");
include!("desktop_import.rs");

unsafe fn fill(dc: HDC, r: RECT, color: u32) {
    let b=CreateSolidBrush(color); FillRect(dc,&r,b); DeleteObject(b);
}
unsafe fn round(dc: HDC,r: RECT,color:u32,radius:i32) {
    let b=CreateSolidBrush(color);
    let old=SelectObject(dc,b);
    let pen=SelectObject(dc,GetStockObject(NULL_PEN));
    RoundRect(dc,r.left,r.top,r.right,r.bottom,radius,radius);
    SelectObject(dc,pen); SelectObject(dc,old); DeleteObject(b);
}
unsafe fn label(dc:HDC,font:HFONT,s:&str,mut r:RECT,color:u32,align:u32) {
    if r.right<=r.left || r.bottom<=r.top {return;}
    let old=SelectObject(dc,font);
    SetBkMode(dc,TRANSPARENT as i32); SetTextColor(dc,color);
    let mut s=wide(s);
    DrawTextW(dc,s.as_mut_ptr(),-1,&mut r,align|DT_VCENTER|DT_SINGLELINE|DT_END_ELLIPSIS|DT_NOPREFIX);
    SelectObject(dc,old);
}

unsafe extern "system" fn wndproc(hwnd:HWND,msg:u32,w:WPARAM,l:LPARAM)->LRESULT {
    if w==0 && l!=0 && matches!(msg,WM_DRAWITEM|WM_MEASUREITEM) && draw_popup(hwnd,msg,l){return 1}
    if matches!(msg,WM_SETTINGCHANGE|WM_THEMECHANGED|0x0320){PostMessageW(hwnd,CTRL,40,0);}
    if msg==WM_NCCALCSIZE && w!=0 {
        if IsZoomed(hwnd)!=0 {
            let mut mi:MONITORINFO=std::mem::zeroed();
            mi.cbSize=std::mem::size_of::<MONITORINFO>() as u32;
            if GetMonitorInfoW(MonitorFromWindow(hwnd,MONITOR_DEFAULTTONEAREST),&mut mi)!=0 {
                (*(l as *mut NCCALCSIZE_PARAMS)).rgrc[0]=mi.rcWork;
            }
        }
        return 0;
    }
    if msg==WM_NCHITTEST {
        let mut pos=POINT{x:l as i16 as i32,y:(l>>16) as i16 as i32};
        ScreenToClient(hwnd,&mut pos);
        let ht=APP.with(|cell|{
            let Ok(app)=cell.try_borrow() else{return HTCLIENT;};
            let Some(a)=app.as_ref() else{return HTCLIENT;};
            let x=a.logical(pos.x);let y=a.logical(pos.y);let width=a.logical_width();
            let bot=y>=a.logical(a.height)-5;
            if IsZoomed(hwnd)==0 {
                if x<5{return if y<7 {HTTOPLEFT}else if bot {HTBOTTOMLEFT}else{HTLEFT};}
                if x>=width-5{return if y<7 {HTTOPRIGHT}else if bot {HTBOTTOMRIGHT}else{HTRIGHT};}
                if y<5{return HTTOP;}
                if bot{return HTBOTTOM;}
            }
            if y<43 && a.hit(x,y)==0 {HTCAPTION} else {HTCLIENT}
        });
        return ht as isize;
    }
    if msg==WM_DPICHANGED {
        let r=*(l as *const RECT);
        APP.with(|cell|{if let Ok(mut state)=cell.try_borrow_mut(){if let Some(a)=state.as_mut(){
            a.scale=(w as u16 as f64/96.).max(1.);
            a.rebuild_fonts();
        }}});
        SetWindowPos(hwnd,null_mut(),r.left,r.top,r.right-r.left,r.bottom-r.top,SWP_NOZORDER|SWP_NOACTIVATE);
        return 0;
    }
    if msg==WM_DESTROY {
        APP.with(|cell| { if let Ok(mut a)=cell.try_borrow_mut() { a.take(); } });
        PostQuitMessage(0); return 0;
    }
    if msg==WM_ERASEBKGND { return 1; }
    if msg==WM_GETMINMAXINFO {
        let mm=&mut *(l as *mut MINMAXINFO);
        let dpi=GetDpiForWindow(hwnd).max(96) as i32;
        mm.ptMinTrackSize.x=650*dpi/96; mm.ptMinTrackSize.y=470*dpi/96;
        return 0;
    }
    if msg==WM_CTLCOLOREDIT || msg==WM_CTLCOLORSTATIC {
        let brush=APP.with(|cell|cell.try_borrow().ok().and_then(|s|s.as_ref().map(|a|a.edit_brush)));
        let dc=w as HDC; SetTextColor(dc,palette(5)); SetBkColor(dc,palette(2));
        if let Some(b)=brush {return b as LRESULT;}
        SetDCBrushColor(dc,palette(2));return GetStockObject(DC_BRUSH) as LRESULT;
    }
    if msg==WM_PRINTCLIENT {
        APP.with(|cell|{if let Ok(state)=cell.try_borrow(){if let Some(a)=state.as_ref(){
            a.draw(w as HDC,rect(0,0,a.width,a.height));
        }}});
        return 0;
    }
    if msg==WM_PAINT {
        let mut ps:PAINTSTRUCT=std::mem::zeroed();
        let dc=BeginPaint(hwnd,&mut ps);
        APP.with(|cell| { if let Ok(a)=cell.try_borrow() { if let Some(a)=a.as_ref(){a.paint(dc,ps.rcPaint);} } });
        EndPaint(hwnd,&ps); return 0;
    }
    let handled = APP.with(|cell| {
        let Ok(mut a)=cell.try_borrow_mut() else {return None};
        let a=a.as_mut()?;
        match msg {
            WM_SIZE => {
                let minimized=w==SIZE_MINIMIZED as usize;
                if prefs().gaming {a.update_visibility(minimized);}
                if !minimized{a.layout();}
                Some(0)
            }
            WM_RBUTTONUP=>{a.open_menu();Some(0)}
            WM_MOUSEMOVE=>{
                let mut track=TRACKMOUSEEVENT{cbSize:std::mem::size_of::<TRACKMOUSEEVENT>() as u32,
                    dwFlags:TME_LEAVE,hwndTrack:hwnd,dwHoverTime:0};
                TrackMouseEvent(&mut track);
                a.hover_at(l as i16 as i32,(l>>16) as i16 as i32);Some(0)
            }
            0x02a3=>{if a.hover!=0{a.hover_at(-10,-10);} Some(0)}
            WM_COMMAND=>{if (w>>16)==0x100 || (w>>16)==0x200 {a.redraw();}Some(0)}
            WM_MBUTTONDOWN=>{
                let key=a.hit(a.logical(l as i16 as i32),a.logical((l>>16) as i16 as i32));
                if (SWITCH..SWITCH+MAX_TABS).contains(&key){a.close(key-SWITCH);}
                Some(0)
            }
            WM_LBUTTONDOWN => {
                a.click((l as u16 as i16) as i32, ((l>>16) as u16 as i16) as i32); Some(0)
            }

            READER_DONE=>{a.finish_article(w as u64);Some(0)}
            EVENTS => { let pending=QUEUE.with(|q| std::mem::take(&mut *q.borrow_mut()));
                for n in pending { a.notice(n); } Some(0) }
            CTRL => { a.command(w); Some(0) }
            _=>None
        }
    });
    handled.unwrap_or_else(|| DefWindowProcW(hwnd,msg,w,l))
}

unsafe fn shortcut(hwnd: HWND,msg: &MSG) -> bool {
    if msg.message != WM_KEYDOWN && msg.message != WM_SYSKEYDOWN {return false;}
    let ctrl=GetKeyState(VK_CONTROL as i32)<0;
    let alt=GetKeyState(VK_MENU as i32)<0;
    let edit=APP.with(|c|c.try_borrow().ok().and_then(|a|a.as_ref().map(|a|if a.address==msg.hwnd {5}else if a.search==msg.hwnd {SUBMIT_HOME}else{0})).unwrap_or(0));
    if edit!=0 && ctrl && msg.wParam==0x41 {SendMessageW(msg.hwnd,0x00b1,0,-1);return true;}
    let id=match (ctrl,alt,msg.wParam as u32) {
        (true,false,0x77)=>49, (true,false,68)=>ADD_MARK,(true,false,66)=>SAVED,(true,false,72)=>43,(true,false,74)=>44,(true,false,0x4C)=>1, (true,false,0x54)=>2, (true,false,0x57)=>3,
        (true,false,0x52)=>4, (true,false,9)=>6, (false,true,0x25)=>7, (false,true,0x27)=>8,
        (false,false,0x74)=>4,
        (false,true,0x24)=>9,
        (false,false,13) if edit!=0=>edit,
        _=>0,
    };
    if id==0 {false} else {PostMessageW(hwnd,CTRL,id,0);true}
}

pub fn run() {
    unsafe {
        SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
        let hr=CoInitializeEx(null(),COINIT_APARTMENTTHREADED as u32);
        if hr<0 {return;}
        let inst=GetModuleHandleW(null());
        let class=wide("V0idNativeBrowser");
        let wc=WNDCLASSW {style:CS_HREDRAW|CS_VREDRAW,lpfnWndProc:Some(wndproc),
            hInstance:inst,hIcon:LoadIconW(inst,1usize as *const u16),hCursor:LoadCursorW(null_mut(),IDC_ARROW),lpszClassName:class.as_ptr(),
            ..std::mem::zeroed()};
        RegisterClassW(&wc);
        let hwnd=CreateWindowExW(0,class.as_ptr(),wide("v0id Browser").as_ptr(),
            WS_OVERLAPPEDWINDOW|WS_CLIPCHILDREN,CW_USEDEFAULT,CW_USEDEFAULT,1260,820,
            null_mut(),null_mut(),inst,null());
        if hwnd.is_null() {CoUninitialize();return;}
        PREF.with(|p|p.set(fs::read(preferences()).ok().and_then(|b|serde_json::from_slice(&b).ok()).unwrap_or_default()));
        appearance(hwnd);
        match App::new(hwnd) {
            Ok(app)=>APP.with(|a|*a.borrow_mut()=Some(app)),
            Err(e)=>{MessageBoxW(hwnd,wide(&e).as_ptr(),wide("v0id Browser").as_ptr(),MB_OK|MB_ICONERROR);DestroyWindow(hwnd);CoUninitialize();return;}
        }
        APP.with(|a|{let mut a=a.borrow_mut();if let Some(a)=a.as_mut(){a.layout();}});
        SetWindowPos(hwnd,null_mut(),0,0,0,0,SWP_NOMOVE|SWP_NOSIZE|SWP_NOZORDER|SWP_FRAMECHANGED);
        ShowWindow(hwnd,SW_SHOW); UpdateWindow(hwnd);
        APP.with(|a|{if let Some(a)=a.borrow().as_ref(){SetFocus(a.search);}});
        let mut msg:MSG=std::mem::zeroed();
        while GetMessageW(&mut msg,null_mut(),0,0)>0 {
            if !shortcut(hwnd,&msg) {TranslateMessage(&msg);DispatchMessageW(&msg);}
        }
        CoUninitialize();
    }
}
