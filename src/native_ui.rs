// Included in native.rs so hit testing and painting share the same geometry.
const LINKS: [(&str,&str,&str,u32);4]=[
    ("GitHub","https://github.com/","</>",rgb(214,204,255)),
    ("YouTube","https://www.youtube.com/","▶",rgb(255,124,133)),
    ("Reddit","https://www.reddit.com/","r/",rgb(255,167,115)),
    ("Wikipedia","https://en.wikipedia.org/","W",rgb(205,228,242)),
];
const ACCENT:u32=rgb(116,228,203);
const HOVER:u32=rgb(47,54,65);
const TAB_START:i32=50;
const CLOSE:usize=13;
const MINIMIZE:usize=11;
const MAXIMIZE:usize=12;
const WALL:usize=14;
const SEARCH_HOME:usize=15;
const MENU:usize=16;
const SUBMIT_HOME:usize=17;
const ALPINE:usize=18;
const SWITCH:usize=100;
const REMOVE:usize=200;
const SITE:usize=300;

impl App {
    fn search_box(&self)->RECT {
        let w=self.logical_width();
        let width=560.min(w-72);
        let y=TOP+((self.logical(self.height)-TOP)*38/100).max(119);
        rect((w-width)/2,y,(w+width)/2,y+54)
    }
    fn search_layout(&self) {
        let r=self.search_box();
        unsafe {
            MoveWindow(self.search,self.px(r.left+51),self.px(r.top+16),self.px(r.right-r.left-110),self.px(24),1);
            ShowWindow(self.search,if self.view.is_none() {SW_SHOWNA} else {SW_HIDE});
        }
    }
    fn sync_wallpaper(&mut self){
        if self.view.is_none() && self.landscape && self.sky.is_empty(){
            self.sky=crate::alpine::render();
        }
        if self.view.is_some() || !self.landscape {self.sky=Vec::new();}
    }
    fn tab_end(&self)->i32 {TAB_START+self.tab_width()*self.tabs.items.len() as i32}
    fn hit(&self,x:i32,y:i32)->usize {
        let w=self.logical_width();
        if y<43 {
            if x<45{return MENU;}
            if x>=w-114 && x<w-6 {return MINIMIZE+((x-(w-114))/36) as usize;}
            if x>=TAB_START && x<self.tab_end() {
                let offset=x-TAB_START;
                let tw=self.tab_width();
                return (if offset%tw>=tw-27 {REMOVE}else{SWITCH})+(offset/tw) as usize;
            }
            if x>=self.tab_end() && x<self.tab_end()+34{return 2;}
        } else if y<TOP {
            if (8..152).contains(&x) {return [7,8,4,9][((x-8)/36) as usize];}
            if x>=w-46 {return MENU;}
            if x>=w-87 {return 5;}
            if x>=155 {return 1;}
        } else if self.view.is_none() {
            let r=self.search_box();
            if x>=r.left && x<r.right && y>=r.top && y<r.bottom {
                return if x>=r.right-50 {SUBMIT_HOME} else {SEARCH_HOME};
            }
            let dx=x-(w/2-232);
            if (0..464).contains(&dx) && dx%116<108 && (r.bottom+22..r.bottom+62).contains(&y) {return SITE+(dx/116) as usize;}
            if x>=w-62 && y>=self.logical(self.height)-62 {return WALL;}
        }
        0
    }
    fn hover_at(&mut self,x:i32,y:i32) {
        let key=if x<0 || y<0 {0}else{self.hit(self.logical(x),self.logical(y))};
        if key!=self.hover {
            let previous=self.hover;
            self.hover=key;
            for part in [previous,key] {
                let r=self.search_box();
                let bounds=match part {
                    0=>continue,
                    WALL=>rect(self.width-self.px(64),self.height-self.px(64),self.width,self.height),
                    SEARCH_HOME|SUBMIT_HOME=>r_scale(rect(r.left-4,r.top-4,r.right+4,r.bottom+6),self.scale),
                    n if (SITE..SITE+LINKS.len()).contains(&n)=>{
                        let left=self.logical_width()/2-232+(n-SITE) as i32*116;
                        r_scale(rect(left-1,r.bottom+21,left+109,r.bottom+63),self.scale)
                    },
                    _=>rect(0,0,self.width,self.px(TOP)),
                };
                unsafe {InvalidateRect(self.hwnd,&bounds,0);}
            }
        }
    }
    fn open_menu(&self) {
        unsafe {
            let menu=CreatePopupMenu();
            if menu.is_null(){return;}
            for (cmd,title) in [(2,"New tab\tCtrl+T"),(3,"Close tab\tCtrl+W"),(6,"Next tab\tCtrl+Tab"),
                (0,""),(1,"Address bar\tCtrl+L"),(4,"Reload\tCtrl+R"),(9,"Start page\tAlt+Home"),
                (0,""),(ADD_MARK,"Bookmark this page"),(SAVED,"Bookmarks…"),(FILL,"Fill saved login…"),
                (0,""),(IMPORT_CSV,"Import passwords (CSV)…"),(IMPORT_LINKS,"Import bookmarks…"),(CLEAR,"Delete saved logins…"),
                (0,""),(ALPINE,"Alpine wallpaper"),(0,""),(CLOSE,"Quit\tAlt+F4")] {
                let flags=if cmd==0 {MF_SEPARATOR}else if cmd==ALPINE && self.landscape {MF_CHECKED}else{MF_STRING};
                AppendMenuW(menu,flags,cmd,wide(title).as_ptr());
            }
            let mut pt=POINT{x:self.width-self.px(10),y:self.px(TOP-4)};
            ClientToScreen(self.hwnd,&mut pt);
            let cmd=TrackPopupMenu(menu,TPM_RIGHTALIGN|TPM_RETURNCMD|TPM_NONOTIFY,pt.x,pt.y,0,self.hwnd,null());
            DestroyMenu(menu);
            if cmd!=0 {PostMessageW(self.hwnd,CTRL,cmd as usize,0);}
        }
    }
    fn click(&mut self,x:i32,y:i32) {
        let cmd=self.hit(self.logical(x),self.logical(y));
        if cmd!=0 {self.command(cmd);}
    }
    fn submit_home(&mut self){
        if let Some(url)=resolve(&self.edit_text(self.search)) {self.navigate(url);}
    }
    unsafe fn icon(&self,dc:HDC,key:usize,s:&str,x:i32,y:i32,color:u32) {
        let p=|n| self.px(n);
        let r=rect(p(x-15),p(y-15),p(x+15),p(y+15));
        if self.hover==key {round(dc,r,if key==CLOSE {rgb(184,58,75)}else{HOVER},p(17));}
        label(dc,self.symbols,s,r,color,DT_CENTER);
    }
    unsafe fn paint(&self,dest:HDC,dirty:RECT) {
        // Draw only the invalidated region and copy it once, avoiding flashed backgrounds.
        let dw=dirty.right-dirty.left;
        let dh=dirty.bottom-dirty.top;
        if dw<=0 || dh<=0 {return;}
        let dc=CreateCompatibleDC(dest);
        let bitmap=CreateCompatibleBitmap(dest,dw,dh);
        if dc.is_null() || bitmap.is_null(){
            if !dc.is_null(){DeleteDC(dc);}
            if !bitmap.is_null(){DeleteObject(bitmap);}
            return;
        }
        let old=SelectObject(dc,bitmap);
        SetViewportOrgEx(dc,-dirty.left,-dirty.top,null_mut());
        self.draw(dc,dirty);
        BitBlt(dest,dirty.left,dirty.top,dw,dh,dc,dirty.left,dirty.top,SRCCOPY);
        SelectObject(dc,old);DeleteObject(bitmap);DeleteDC(dc);
    }
    unsafe fn draw(&self,dc:HDC,dirty:RECT){
        let p=|n| self.px(n);
        let area=|l,t,r,b| rect(p(l),p(t),p(r),p(b));
        let w=self.logical_width(); let h=self.logical(self.height);
        if dirty.top<p(TOP) {
            fill(dc,rect(0,0,self.width,p(TOP)),BAR);
            fill(dc,rect(0,0,self.width,p(43)),BG);
            fill(dc,rect(0,p(TOP)-1,self.width,p(TOP)),LINE);
            if self.hover==MENU {round(dc,area(9,7,41,38),HOVER,p(15));}
            label(dc,self.logo,"ø",area(7,1,43,39),ACCENT,DT_CENTER);
            let tw=self.tab_width();
            for (i,t) in self.tabs.items.iter().enumerate() {
                let x=TAB_START+tw*i as i32;
                let selected=i==self.tabs.active;
                let hover=self.hover==SWITCH+i || self.hover==REMOVE+i;
                if selected || hover {
                    round(dc,area(x,6,x+tw-3,40),if selected {ACTIVE}else{SURFACE},p(18));
                } else {fill(dc,area(x+tw-2,14,x+tw-1,31),LINE);}
                if tw>87 {
                    label(dc,self.symbols,if t.url.is_empty() {"\u{e80f}"}else{"\u{e774}"},area(x+5,7,x+33,39),if selected{ACCENT}else{MUTED},DT_CENTER);
                }
                let start=if tw>87{36}else{8};
                label(dc,self.bold,&t.title,area(x+start,5,x+tw-30,40),if selected{WHITE}else{MUTED},DT_LEFT);
                if self.hover==REMOVE+i {round(dc,area(x+tw-27,11,x+tw-5,34),HOVER,p(18));}
                label(dc,self.small,"\u{e711}",area(x+tw-27,7,x+tw-5,39),MUTED,DT_CENTER);
            }
            self.icon(dc,2,"\u{e710}",self.tab_end()+17,22,WHITE);
            for (i,s) in ["\u{e921}",if IsZoomed(self.hwnd)!=0{"\u{e923}"}else{"\u{e922}"},"\u{e8bb}"].iter().enumerate(){
                let x=w-96+i as i32*36;
                let key=MINIMIZE+i;
                let color=if self.hover==key {if key==CLOSE {rgb(208,66,84)}else{HOVER}}else{SURFACE};
                round(dc,area(x-12,10,x+13,35),color,p(26));
                label(dc,self.small,s,area(x-12,10,x+13,35),WHITE,DT_CENTER);
            }
            for (i,(key,s)) in [(7,"\u{e72b}"),(8,"\u{e72a}"),(4,"\u{e72c}"),(9,"\u{e80f}")].iter().enumerate(){
                let disabled=match *key {
                    7=>!self.view.as_ref().is_some_and(|v|v.can_go_back().unwrap_or(false)),
                    8=>!self.view.as_ref().is_some_and(|v|v.can_go_forward().unwrap_or(false)),
                    4=>self.view.is_none(),_=>false
                };
                self.icon(dc,*key,s,26+i as i32*36,67,if disabled {rgb(99,111,129)} else {WHITE});
            }
            let focused=GetFocus();
            round(dc,area(158,49,w-49,85),if focused==self.address {ACCENT}else{LINE},p(23));
            round(dc,area(159,50,w-50,84),SURFACE,p(22));
            let url=&self.tabs.current().url;
            label(dc,self.symbols,if url.is_empty(){"\u{e721}"}else{"\u{e774}"},area(166,50,194,84),MUTED,DT_CENTER);
            self.icon(dc,5,"\u{e72a}",w-69,67,ACCENT);
            self.icon(dc,MENU,"\u{e700}",w-25,67,WHITE);
            if self.loading {fill(dc,area(0,TOP-2,w,TOP),ACCENT);}
        }
        if self.view.is_some() || dirty.bottom<=p(TOP) {return;}
        let top=p(TOP);
        fill(dc,rect(0,top,self.width,self.height),BG);
        if !self.sky.is_empty() {
            use crate::alpine::{W,H};
            let mut info:BITMAPINFO=std::mem::zeroed();
            info.bmiHeader.biSize=std::mem::size_of::<BITMAPINFOHEADER>() as u32;
            info.bmiHeader.biWidth=W as i32;
            info.bmiHeader.biHeight=-(H as i32);
            info.bmiHeader.biPlanes=1;
            info.bmiHeader.biBitCount=32;
            info.bmiHeader.biCompression=BI_RGB;
            SetStretchBltMode(dc,COLORONCOLOR as i32);
            StretchDIBits(dc,0,top,self.width,self.height-top,0,0,W as i32,H as i32,
                self.sky.as_ptr().cast(),&info,DIB_RGB_COLORS,SRCCOPY);
        }
        let r=self.search_box(); let cx=w/2;
        label(dc,self.hero,"v0id",area(cx-119,r.top-112,cx+118,r.top-21),WHITE,DT_CENTER);
        round(dc,area(cx+71,r.top-53,cx+82,r.top-42),ACCENT,p(12));
        round(dc,area(r.left-2,r.top+3,r.right+2,r.bottom+5),rgb(13,22,36),p(33));
        let focus=GetFocus()==self.search || self.hover==SEARCH_HOME;
        round(dc,r_scale(r,self.scale),if focus{ACCENT}else{rgb(95,121,142)},p(30));
        round(dc,area(r.left+1,r.top+1,r.right-1,r.bottom-1),SURFACE,p(29));
        label(dc,self.symbols,"\u{e721}",area(r.left+11,r.top,r.left+47,r.bottom),ACCENT,DT_CENTER);
        round(dc,area(r.right-45,r.top+9,r.right-9,r.bottom-9),if self.hover==SUBMIT_HOME{WHITE}else{ACCENT},p(20));
        label(dc,self.symbols,"\u{e72a}",area(r.right-45,r.top,r.right-9,r.bottom),BG,DT_CENTER);
        for (i,(name,_,mark,color)) in LINKS.iter().enumerate(){
            let x=cx-232+i as i32*116;
            let y=r.bottom+22;
            round(dc,area(x,y,x+108,y+40),if self.hover==SITE+i{HOVER}else{BAR},p(21));
            label(dc,self.bold,mark,area(x+5,y,x+37,y+40),*color,DT_CENTER);
            label(dc,self.bold,name,area(x+37,y,x+105,y+40),WHITE,DT_LEFT);
        }
        if !self.status.is_empty() {
            round(dc,area(18,h-52,w-76,h-12),BAR,p(18));
            label(dc,self.normal,&self.status,area(30,h-52,w-88,h-12),WHITE,DT_CENTER);
        }
        round(dc,area(w-56,h-56,w-16,h-16),if self.hover==WALL{HOVER}else{BAR},p(40));
        label(dc,self.symbols,"\u{e91b}",area(w-56,h-56,w-16,h-16),WHITE,DT_CENTER);
    }
}

fn r_scale(r:RECT,s:f64)->RECT {
    let p=|n:i32|(n as f64*s).round() as i32;
    rect(p(r.left),p(r.top),p(r.right),p(r.bottom))
}
