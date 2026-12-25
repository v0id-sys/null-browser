use windows_sys::Win32::{System::Registry::*,UI::Controls::{DRAWITEMSTRUCT,MEASUREITEMSTRUCT}};
#[derive(Default,Copy,Clone,serde::Serialize,serde::Deserialize)]
#[serde(default)]
struct Preferences { mode:u8, accent:Option<u32>, plain:bool, engine:u8, keep:bool, text_only:bool, gaming:bool }
thread_local! {
    static PREF:std::cell::Cell<Preferences>=Default::default();
    static COLORS:std::cell::Cell<[u32;9]>=Default::default();
    static ROWS:RefCell<Vec<(usize,String)>>=Default::default();
}
fn preferences()->PathBuf { profile().parent().unwrap().join("Preferences.json") }
fn reg(path:&str,key:&str)->Option<u32>{
    let mut value=0u32;
    let mut len=4;
    unsafe{(RegGetValueW(HKEY_CURRENT_USER,wide(path).as_ptr(),wide(key).as_ptr(),RRF_RT_REG_DWORD,null_mut(),(&mut value as *mut u32).cast(),&mut len)==0).then_some(value)}
}
fn palette(i:usize)->u32 {COLORS.with(|p|p.get()[i])}
fn prefs()->Preferences {PREF.with(|p|p.get())}
fn readable(mut c:u32,light:bool)->u32 {
    for _ in 0..12 {
        let (r,g,b)=(c&255,(c>>8)&255,(c>>16)&255);
        let y=r*299+g*587+b*114;
        if if light {y<96000}else{y>174000}{break}
        let f=|x:u32|if light{x*4/5}else{(x*4+255)/5};
        c=rgb(f(r),f(g),f(b));
    }
    c
}
unsafe fn appearance(hwnd:HWND){
    let p=prefs();
    let light=match p.mode{1=>true,2=>false,_=>reg(r"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize","AppsUseLightTheme")==Some(1)};
    let accent=p.accent.or_else(||reg(r"Software\Microsoft\Windows\DWM","AccentColor")).unwrap_or(rgb(116,228,203))&0xffffff;
    let a=readable(accent,light);
    COLORS.with(|v|v.set(if light{
        [rgb(235,239,244),rgb(249,250,252),rgb(255,255,255),rgb(255,255,255),rgb(194,202,215),rgb(23,32,47),rgb(75,89,107),a,rgb(221,230,240)]
    }else{
        [rgb(15,18,26),rgb(23,27,36),rgb(32,38,49),rgb(44,53,65),rgb(54,65,81),rgb(238,242,248),rgb(160,174,193),a,rgb(47,54,65)]
    }));
    let dark=(!light) as i32;
    DwmSetWindowAttribute(hwnd,20,&dark as *const _ as *const _,4);
}
unsafe fn draw_popup(hwnd:HWND,msg:u32,l:LPARAM)->bool{
    let px=|n:i32|n*GetDpiForWindow(hwnd).max(96) as i32/96;
    if msg==WM_MEASUREITEM{
        let m=&mut *(l as *mut MEASUREITEMSTRUCT);
        if m.CtlType!=1{return false}
        m.itemWidth=px(282) as u32;
        m.itemHeight=px(if m.itemID==0{9}else{34}) as u32;
        return true
    }
    let d=&*(l as *const DRAWITEMSTRUCT);
    if d.CtlType!=1{return false}
    let r=d.rcItem;let dc=d.hDC;
    fill(dc,r,palette(1));
    if d.itemID==0{
        let y=(r.top+r.bottom)/2;
        fill(dc,rect(r.left+px(14),y,r.right-px(14),y+1),palette(4));
        return true
    }
    if d.itemState&1!=0 {
        round(dc,rect(r.left+px(5),r.top+1,r.right-px(5),r.bottom-1),palette(8),px(13));
        round(dc,rect(r.left+px(6),r.top+px(9),r.left+px(9),r.bottom-px(9)),palette(7),px(3));
    }
    ROWS.with(|rows|{
        if let Some((_,s))=rows.borrow().iter().find(|x|x.0==d.itemID as usize){
            let (name,key)=s.split_once('\t').unwrap_or((s,""));
            let f=CreateFontW(-px(14),0,0,0,400,0,0,0,1,0,0,5,0,wide("Segoe UI").as_ptr());
            label(dc,f,name,rect(r.left+px(18),r.top,r.right-px(if key.is_empty(){14}else{90}),r.bottom),palette(5),DT_LEFT);
            label(dc,f,key,rect(r.left,r.top,r.right-px(17),r.bottom),if key=="✓"{palette(7)}else{palette(6)},DT_RIGHT);
            DeleteObject(f);
        }
    });
    true
}
impl App{
    fn popup(&self,rows:Vec<(usize,String)>)->usize{unsafe{
        let m=CreatePopupMenu();
        if m.is_null(){return 0}
        for (id,_) in &rows{
            AppendMenuW(m,MF_OWNERDRAW|if *id==0{MF_DISABLED}else{0},*id,null());
        }
        ROWS.with(|v|v.replace(rows));
        let mut pt=POINT{x:self.width-self.px(10),y:self.px(TOP)};
        ClientToScreen(self.hwnd,&mut pt);
        let n=TrackPopupMenu(m,TPM_RIGHTALIGN|TPM_RETURNCMD|TPM_NONOTIFY,pt.x,pt.y,0,self.hwnd,null());
        DestroyMenu(m);
        ROWS.with(|v|v.borrow_mut().clear());
        PostMessageW(self.hwnd,EVENTS,0,0);
        n as usize
    }}
    fn options(&self,rows:&[(usize,&str,bool)]){
        let id=self.popup(rows.iter().map(|&(id,s,on)|(id,if on{format!("{s}\t✓")}else{s.to_owned()})).collect());
        if id!=0{unsafe{PostMessageW(self.hwnd,CTRL,id,0);}}
    }
    fn open_menu(&self){
        self.options(&[(2,"New tab\tCtrl+T",false),(3,"Close tab\tCtrl+W",false),(6,"Next tab\tCtrl+Tab",false),(0,"",false),
        (ADD_MARK,"Bookmark this page\tCtrl+D",false),(SAVED,"Bookmarks\tCtrl+B",false),(43,"Recent pages\tCtrl+H",false),(44,"Downloads folder\tCtrl+J",false),
        (0,"",false),(FILL,"Fill saved login…",false),(IMPORT_CSV,"Import passwords…",false),(IMPORT_LINKS,"Import bookmarks…",false),
        (0,"",false),(49,"Gaming mode",prefs().gaming),(50,if self.sleeping(){"Wake this tab"}else{"Sleep this tab…"},false),(48,"Text only",prefs().text_only),(30,"Settings\t›",false),(CLOSE,"Quit\tAlt+F4",false)])
    }
    fn settings(&self){
        let p=prefs();
        self.options(&[(31,"Use Windows theme",p.mode==0),(32,"Light",p.mode==1),(33,"Dark",p.mode==2),(0,"",false),
        (34,"Windows accent",p.accent.is_none()),(35,"Custom accent…",p.accent.is_some()),(14,"Alpine wallpaper",!p.plain),(0,"",false),
        (36,"Search with DuckDuckGo",p.engine==0),(37,"Search with Google",p.engine==1),(38,"Search with Bing",p.engine==2),(0,"",false),
        (39,"Keep previous tab live",p.keep),(45,"Clear recent pages",false),(47,"Export bookmarks…",false),(46,"Remove bookmark…",false),(CLEAR,"Delete saved logins…",false)])
    }
    fn apply(&mut self,id:usize){unsafe{
        let mut p=prefs();
        match id{
            49=>p.gaming=!p.gaming,
            48=>p.text_only=!p.text_only,
            31..=33=>p.mode=(id-31) as u8,34=>p.accent=None,
            35=>{
                let mut colors=[0u32;16];
                let mut c:CHOOSECOLORW=std::mem::zeroed();
                c.lStructSize=std::mem::size_of_val(&c) as u32;c.hwndOwner=self.hwnd;
                c.lpCustColors=colors.as_mut_ptr();c.rgbResult=palette(7);c.Flags=CC_FULLOPEN|CC_RGBINIT;
                if ChooseColorW(&mut c)==0{return}
                p.accent=Some(c.rgbResult);
            }
            36..=38=>p.engine=(id-36) as u8,
            39=>{p.keep=!p.keep;if !p.keep{self.parked=None;}},
            WALL|ALPINE=>p.plain=!p.plain,
            _=>{}
        }
        PREF.with(|v|v.set(p));
        if id!=40 && fs::write(preferences(),serde_json::to_vec(&p).unwrap()).is_err(){self.prompt("Preferences could not be saved.",false);}
        appearance(self.hwnd);
        DeleteObject(self.edit_brush);
        self.edit_brush=CreateSolidBrush(palette(2));
        self.landscape=!p.plain&&!p.gaming;
        self.sync_wallpaper();
        for hwnd in [self.address,self.search,self.reader]{InvalidateRect(hwnd,null(),1);}
    }}
}
fn search_url(input:&str)->Option<String>{
    let dest=resolve(input)?;
    if web_url(input.trim()){return Some(dest)}
    let base=match prefs().engine{1=>"https://www.google.com/search",2=>"https://www.bing.com/search",_=>return Some(dest)};
    Some(dest.replacen("https://duckduckgo.com/?",&format!("{base}?"),1))
}
