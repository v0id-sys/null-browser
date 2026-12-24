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
const TOP: i32 = 94;
const BG: u32 = rgb(8, 10, 15);
const BAR: u32 = rgb(16, 18, 25);
const SURFACE: u32 = rgb(26, 29, 39);
const ACTIVE: u32 = rgb(42, 32, 42);
const LINE: u32 = rgb(45, 49, 61);
const WHITE: u32 = rgb(238, 240, 245);
const MUTED: u32 = rgb(153, 161, 178);
const RED: u32 = rgb(255, 72, 94);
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
    loading: bool,
    status: String,
    width: i32,
    height: i32,
}

impl Drop for App {
    fn drop(&mut self) {
        self.view.take();
        unsafe {
            DeleteObject(self.edit_brush);
            for font in [self.normal, self.bold, self.logo, self.hero] { DeleteObject(font); }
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
        let host = CreateWindowExW(0, wide("STATIC").as_ptr(), null(),
            WS_CHILD | WS_CLIPCHILDREN | WS_CLIPSIBLINGS,
            0, 0, 1, 1, hwnd, null_mut(), hinst, null());
        if address.is_null() || host.is_null() { return Err("Could not create native controls.".into()); }
        let font = |size: i32, weight: i32| CreateFontW(
            -((size as f64 * scale).round() as i32), 0, 0, 0, weight, 0, 0, 0,
            1, 0, 0, 5, 0, wide("Segoe UI").as_ptr());
        let normal = font(15, 400);
        SendMessageW(address, WM_SETFONT, normal as usize, 1);
        SendMessageW(address, 0x1501, 1, wide("Search or enter a website").as_ptr() as isize);
        let data = profile();
        std::fs::create_dir_all(&data).map_err(|e| e.to_string())?;
        Ok(Self { hwnd, address, host, edit_brush: CreateSolidBrush(SURFACE),
            normal, bold: font(14, 600), logo: font(21, 800), hero: font(64, 800), scale,
            context: WebContext::new(Some(data)), tabs: Tabs::new(), view: None, generation: 0,
            loading: false, status: String::new(), width: 0, height: 0 })
    }
    fn px(&self, n: i32) -> i32 { (n as f64 * self.scale).round() as i32 }
    fn logical(&self, n: i32) -> i32 { (n as f64 / self.scale).round() as i32 }
    fn logical_width(&self) -> i32 { self.logical(self.width) }
    fn tab_width(&self) -> i32 {
        ((self.logical_width() - 125) / self.tabs.items.len() as i32).clamp(50, 182)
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
            MoveWindow(self.address, p(178), p(61), (self.width - p(239)).max(1), p(23), 1);
            MoveWindow(self.host, 0, p(TOP), self.width, (self.height - p(TOP)).max(1), 1);
        }
        if let Some(v) = &self.view { let _ = v.set_bounds(self.bounds()); }
        self.redraw();
    }
    fn redraw(&self) { unsafe { InvalidateRect(self.hwnd, null(), 0); } }
    fn set_address(&self, s: &str) { unsafe { SetWindowTextW(self.address, wide(s).as_ptr()); } }
    fn address_text(&self) -> String {
        unsafe {
            let len = GetWindowTextLengthW(self.address).max(0);
            let mut buf = vec![0u16; (len + 1) as usize];
            let n = GetWindowTextW(self.address, buf.as_mut_ptr(), len + 1).max(0);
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
    fn unload(&mut self) {
        self.generation += 1;
        self.view.take();
        self.loading = false;
        unsafe { ShowWindow(self.host, SW_HIDE); }
    }
    fn restore(&mut self) {
        self.status.clear();
        let url = self.tabs.current().url.clone();
        self.set_address(&url);
        if url.is_empty() { self.focus_address(); self.redraw(); } else { self.navigate(url); }
    }
    fn new_tab(&mut self) {
        if self.tabs.items.len() == MAX_TABS {
            self.status = "8-tab limit — close a tab to open another.".into();
            self.redraw(); return;
        }
        self.save_url(); self.unload(); self.tabs.add(); self.restore();
    }
    fn select(&mut self, i: usize) {
        if i >= self.tabs.items.len() || i == self.tabs.active { return; }
        self.save_url(); self.unload(); self.tabs.active = i; self.restore();
    }
    fn close(&mut self, i: usize) {
        if i >= self.tabs.items.len() { return; }
        if i == self.tabs.active { self.unload(); self.tabs.close(i); self.restore(); }
        else { self.tabs.close(i); self.redraw(); }
    }
    fn home(&mut self) {
        self.unload();
        let t = self.tabs.current_mut();
        t.url.clear(); t.title = "New tab".into();
        self.restore();
    }
    fn submit(&mut self) {
        if let Some(url) = resolve(&self.address_text()) { self.navigate(url); }
    }
    fn navigate(&mut self, url: String) {
        if !web_url(&url) { return; }
        self.tabs.current_mut().url = url.clone();
        self.set_address(&url);
        self.status.clear();
        self.loading = true;
        if let Some(v) = &self.view {
            if let Err(e) = v.load_url(&url) { self.status = e.to_string(); self.loading = false; }
            let _ = v.focus();
            self.redraw(); return;
        }
        self.generation += 1;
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
                self.status.clear();
                unsafe { ShowWindow(self.host, SW_SHOW); }
                self.layout();
                if let Some(v) = &self.view { let _ = v.focus(); }
            }
            Err(e) => { self.loading = false; self.status = format!("WebView2 failed: {e}. Install the Windows WebView2 Runtime."); }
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
                self.loading = false;
                self.tabs.current_mut().url = u.clone();
                unsafe { if GetFocus() != self.address { self.set_address(&u); } }
            }
            Notice::Title(_, t) => { if !t.trim().is_empty() { self.tabs.current_mut().title = t; } }
            Notice::Popup(_, u) => { self.new_tab(); self.navigate(u); }
        }
        self.redraw();
    }
    fn command(&mut self, id: usize) {
        match id {
            1 => self.focus_address(), 2 => self.new_tab(), 3 => self.close(self.tabs.active),
            4 => { if let Some(v) = &self.view { let _ = v.reload(); } },
            5 => self.submit(),
            6 => { let n = (self.tabs.active + 1) % self.tabs.items.len(); self.select(n); },
            7 => { if let Some(v) = &self.view { let _ = v.go_back(); } },
            8 => { if let Some(v) = &self.view { let _ = v.go_forward(); } },
            9 => self.home(),
            _ => (),
        }
        self.redraw();
    }
    fn click(&mut self, x: i32, y: i32) {
        let x = self.logical(x); let y = self.logical(y);
        if (7..45).contains(&y) && x >= 91 {
            let offset = x - 91;
            let width = self.tab_width();
            let idx = (offset / width) as usize;
            if idx < self.tabs.items.len() {
                if offset % width >= width - 25 { self.close(idx); } else { self.select(idx); }
            } else if offset < width * self.tabs.items.len() as i32 + 34 { self.new_tab(); }
        } else if (49..90).contains(&y) {
            if (9..43).contains(&x) { self.command(7); }
            else if (45..79).contains(&x) { self.command(8); }
            else if (81..115).contains(&x) { self.command(4); }
            else if (117..151).contains(&x) { self.home(); }
            else if x >= self.logical_width()-51 { self.submit(); }
            else if x > 153 { self.focus_address(); }
        } else if self.view.is_none() && y > TOP { self.focus_address(); }
    }
    unsafe fn paint(&self, dc: HDC) {
        let p = |n| self.px(n);
        let area = |l,t,r,b| rect(p(l),p(t),p(r),p(b));
        let w = self.logical_width(); let h = self.logical(self.height);
        fill(dc, rect(0,0,self.width,self.height), BG);
        fill(dc, area(0,0,w,TOP), BAR);
        fill(dc, area(0,TOP-1,w,TOP), LINE);
        label(dc, self.logo, "v0id", area(15,7,80,45), WHITE, DT_LEFT);
        fill(dc, area(72,33,77,38), RED);
        let tw = self.tab_width();
        for (i,t) in self.tabs.items.iter().enumerate() {
            let left = 91 + tw * i as i32;
            let active = i == self.tabs.active;
            round(dc, area(left,7,left+tw-3,44), if active { ACTIVE } else { SURFACE }, p(10));
            if active { fill(dc, area(left+7,41,left+tw-10,44), RED); }
            label(dc,self.normal,&t.title,area(left+10,8,left+tw-27,41),if active {WHITE}else{MUTED},DT_LEFT);
            label(dc,self.bold,"×",area(left+tw-25,8,left+tw-4,41),MUTED,DT_CENTER);
        }
        let plus = 91 + tw * self.tabs.items.len() as i32;
        label(dc,self.logo,"+",area(plus,7,plus+32,44),WHITE,DT_CENTER);
        for (i,symbol) in ["‹","›","↻","⌂"].iter().enumerate() {
            let x=9+i as i32*36;
            round(dc,area(x,53,x+34,87),SURFACE,p(9));
            label(dc,self.logo,symbol,area(x,53,x+34,87),WHITE,DT_CENTER);
        }
        round(dc,area(158,52,w-9,89),LINE,p(12));
        round(dc,area(159,53,w-10,88),SURFACE,p(11));
        let scheme = if self.tabs.current().url.starts_with("https://") { RED } else { MUTED };
        fill(dc,area(166,67,171,74),scheme);
        round(dc,area(w-51,56,w-14,85),ACTIVE,p(8));
        label(dc,self.bold,"Go",area(w-51,56,w-14,85),RED,DT_CENTER);
        if self.loading { fill(dc,area(0,TOP-3,w,TOP),RED); }
        if self.view.is_none() {
            let cy = TOP + (h-TOP)/2;
            label(dc,self.hero,"v0id.",area(0,cy-112,w,cy-25),RED,DT_CENTER);
            label(dc,self.bold,"Search or enter a website",area(0,cy-14,w,cy+17),WHITE,DT_CENTER);
            label(dc,self.normal,"Ctrl+L to search  •  Ctrl+T for a new tab",area(0,cy+23,w,cy+49),MUTED,DT_CENTER);
            if !self.status.is_empty() { label(dc,self.normal,&self.status,area(16,cy+61,w-16,cy+99),RED,DT_CENTER); }
        } else if !self.status.is_empty() {
            label(dc,self.normal,&self.status,area(92,7,w-10,45),RED,DT_CENTER);
        }
    }
}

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
    if msg==WM_PAINT {
        let mut ps:PAINTSTRUCT=std::mem::zeroed();
        let dc=BeginPaint(hwnd,&mut ps);
        APP.with(|cell| { if let Ok(a)=cell.try_borrow() { if let Some(a)=a.as_ref(){a.paint(dc);} } });
        EndPaint(hwnd,&ps); return 0;
    }
    let handled = APP.with(|cell| {
        let Ok(mut a)=cell.try_borrow_mut() else {return None};
        let a=a.as_mut()?;
        match msg {
            WM_SIZE => { a.layout(); Some(0) }
            WM_LBUTTONDOWN => {
                a.click((l as u16 as i16) as i32, ((l>>16) as u16 as i16) as i32); Some(0)
            }
            WM_CTLCOLOREDIT => {
                let dc=w as HDC; SetTextColor(dc,WHITE); SetBkColor(dc,SURFACE); Some(a.edit_brush as LRESULT)
            }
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
    let id=match (ctrl,alt,msg.wParam as u32) {
        (true,false,0x4C)=>1, (true,false,0x54)=>2, (true,false,0x57)=>3,
        (true,false,0x52)=>4, (true,false,9)=>6, (false,true,0x25)=>7, (false,true,0x27)=>8,
        (false,false,0x74)=>4,
        (false,false,13) if APP.with(|c| c.try_borrow().ok().and_then(|a|a.as_ref().map(|a|a.address==msg.hwnd)).unwrap_or(false))=>5,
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
            hInstance:inst,hCursor:LoadCursorW(null_mut(),IDC_ARROW),lpszClassName:class.as_ptr(),
            ..std::mem::zeroed()};
        RegisterClassW(&wc);
        let hwnd=CreateWindowExW(0,class.as_ptr(),wide("v0id Browser").as_ptr(),
            WS_OVERLAPPEDWINDOW|WS_CLIPCHILDREN,CW_USEDEFAULT,CW_USEDEFAULT,1260,820,
            null_mut(),null_mut(),inst,null());
        if hwnd.is_null() {CoUninitialize();return;}
        let dark:i32=1;
        DwmSetWindowAttribute(hwnd,20,&dark as *const _ as *const _,4);
        match App::new(hwnd) {
            Ok(app)=>APP.with(|a|*a.borrow_mut()=Some(app)),
            Err(e)=>{MessageBoxW(hwnd,wide(&e).as_ptr(),wide("v0id Browser").as_ptr(),MB_OK|MB_ICONERROR);DestroyWindow(hwnd);CoUninitialize();return;}
        }
        APP.with(|a|{let mut a=a.borrow_mut();if let Some(a)=a.as_mut(){a.layout();}});
        ShowWindow(hwnd,SW_SHOW); UpdateWindow(hwnd);
        APP.with(|a|{if let Some(a)=a.borrow().as_ref(){a.focus_address();}});
        let mut msg:MSG=std::mem::zeroed();
        while GetMessageW(&mut msg,null_mut(),0,0)>0 {
            if !shortcut(hwnd,&msg) {TranslateMessage(&msg);DispatchMessageW(&msg);}
        }
        CoUninitialize();
    }
}
