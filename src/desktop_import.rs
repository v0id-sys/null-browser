use alpine_core::migration::{self,Entry};
use windows_sys::Win32::{Security::Cryptography::*,UI::Controls::Dialogs::*};
use std::{fs,io::{Read,Write},os::windows::ffi::OsStringExt,ffi::OsString};
use zeroize::{Zeroize,Zeroizing};

const IMPORT_CSV:usize=20;
const IMPORT_LINKS:usize=21;
const SAVED:usize=22;
const FILL:usize=23;
const CLEAR:usize=24;
const ADD_MARK:usize=25;

fn archive(login:bool)->PathBuf{
    profile().parent().unwrap().join(if login {"Logins.dpapi"}else{"Bookmarks.json"})
}
fn protect(bytes:&[u8],seal:bool)->Result<Zeroizing<Vec<u8>>,String>{
    unsafe{
        let input=CRYPT_INTEGER_BLOB{cbData:bytes.len() as u32,pbData:bytes.as_ptr() as *mut u8};
        let mut output:CRYPT_INTEGER_BLOB=std::mem::zeroed();
        let ok=if seal {
            CryptProtectData(&input,null(),null(),null_mut(),null(),CRYPTPROTECT_UI_FORBIDDEN,&mut output)
        }else{
            CryptUnprotectData(&input,null_mut(),null(),null_mut(),null(),CRYPTPROTECT_UI_FORBIDDEN,&mut output)
        };
        if ok==0 || output.pbData.is_null(){return Err("Windows could not unlock or protect this vault.".into());}
        let buf=std::slice::from_raw_parts_mut(output.pbData,output.cbData as usize);
        let copy=Zeroizing::new(buf.to_vec());
        buf.zeroize();LocalFree(output.pbData.cast());
        Ok(copy)
    }
}
fn existing(login:bool)->Result<Vec<Entry>,String>{
    let data=match fs::read(archive(login)){
        Ok(data)=>data,Err(e) if e.kind()==std::io::ErrorKind::NotFound=>return Ok(Vec::new()),
        _=>return Err("Cannot read saved data.".into())
    };
    let data=if login{protect(&data,false)?}else{Zeroizing::new(data)};
    serde_json::from_slice(&data).map_err(|_|"Saved data is unreadable. No changes were made.".into())
}
fn save(entries:&[Entry],login:bool)->Result<(),String>{
    let dest=archive(login);
    let raw=Zeroizing::new(serde_json::to_vec(entries).map_err(|_|"Could not encode saved data.")?);
    let bytes=if login{protect(&raw,true)?}else{raw};
    let mut file=tempfile::NamedTempFile::new_in(dest.parent().unwrap()).map_err(|_|"Cannot create local file.")?;
    file.write_all(&bytes).and_then(|_|file.as_file().sync_all()).map_err(|_|"Cannot save changes.")?;
    file.persist(dest).map_err(|_|"Could not replace local file.")?;
    Ok(())
}
unsafe fn choose_file(hwnd:HWND,login:bool)->Option<PathBuf>{
    let mut path=vec![0u16;32768];
    let filter:Vec<u16>=(if login{"Passwords CSV\0*.csv\0\0"}else{"Browser bookmarks\0*.html;*.htm;*.json\0All files\0*.*\0\0"}).encode_utf16().collect();
    let mut dlg:OPENFILENAMEW=std::mem::zeroed();
    dlg.lStructSize=std::mem::size_of::<OPENFILENAMEW>() as u32;
    dlg.hwndOwner=hwnd;dlg.lpstrFilter=filter.as_ptr();dlg.nFilterIndex=1;
    dlg.lpstrFile=path.as_mut_ptr();dlg.nMaxFile=path.len() as u32;
    dlg.Flags=OFN_FILEMUSTEXIST|OFN_PATHMUSTEXIST|OFN_NOCHANGEDIR|OFN_DONTADDTORECENT|OFN_EXPLORER;
    if GetOpenFileNameW(&mut dlg)==0{return None;}
    Some(OsString::from_wide(&path[..path.iter().position(|&c|c==0)?]).into())
}
impl App {
    fn prompt(&self,text:&str,confirm:bool)->bool {
        unsafe{MessageBoxW(self.hwnd,wide(text).as_ptr(),wide("v0id · Library").as_ptr(),
            if confirm{MB_YESNO|MB_DEFBUTTON2|MB_ICONQUESTION}else{MB_OK|MB_ICONINFORMATION})==IDYES}
    }
    fn import_data(&self,login:bool)->Result<(),String>{
        let Some(path)=(unsafe{choose_file(self.hwnd,login)}) else{return Ok(())};
        let mut bytes=Zeroizing::new(Vec::new());
        fs::File::open(path).and_then(|f|f.take(migration::LIMIT as u64+1).read_to_end(&mut bytes)).map_err(|_|"Cannot read selected file.")?;
        let result=migration::parse(&bytes,login).map_err(|_|if login{"Select a UTF-8 CSV with URL, username and password columns. Limit 8 MiB or 10,000 entries."}else{"Select exported bookmarks in HTML, Chromium JSON or Firefox JSON. Limit 8 MiB or 10,000 links."})?;
        drop(bytes);
        let mut stored=existing(login)?;
        let mut seen=std::collections::HashSet::new();
        let key=|e:&Entry|(e.site.clone(),if login{e.user.clone()}else{String::new()});
        for e in &stored{seen.insert(key(e));}
        let original=stored.len();let mut skipped=result.skipped;
        for e in result.entries{if seen.insert(key(&e)){stored.push(e);}else{skipped+=1;}}
        let count=stored.len()-original;
        if count==0{return Err(format!("No new entries. {skipped} skipped."));}
        let kind=if login{"logins protected by this Windows account"}else{"bookmarks in a single list"};
        if self.prompt(&format!("Import {count} {kind}?\n\n{skipped} duplicate or unsupported entries skipped. Existing entries are kept."),true){
            save(&stored,login)?;
            self.prompt(if login{"Logins saved. Use Fill saved login on a matching HTTPS page. Delete the unencrypted CSV after verifying."}else{"Bookmarks saved. Open Bookmarks from the menu."},false);
        }
        Ok(())
    }
    fn pick_saved(&self,items:&[Entry],login:bool)->Option<usize>{
        let mut page=0usize;
        loop{
            let mut pt=POINT{x:self.width-self.px(10),y:self.px(TOP)};
            let cmd=unsafe{
                let m=CreatePopupMenu();
                if m.is_null(){return None;}
                if page>0{AppendMenuW(m,MF_STRING,1,wide("Previous page").as_ptr());}
                for (i,e) in items.iter().enumerate().skip(page).take(15){
                    let name=if login{format!("{}   ·   {}",e.user,e.site)}else{format!("{}   ·   {}",e.user,url::Url::parse(&e.site).ok().and_then(|u|u.host_str().map(str::to_owned)).unwrap_or_default())};
                    let title=name.chars().filter(|c|!c.is_control()).take(88).collect::<String>().replace('&',"&&");
                    AppendMenuW(m,MF_STRING,i+10,wide(&title).as_ptr());
                }
                if page+15<items.len(){AppendMenuW(m,MF_STRING,2,wide("Next page").as_ptr());}
                ClientToScreen(self.hwnd,&mut pt);
                let n=TrackPopupMenu(m,TPM_RIGHTALIGN|TPM_RETURNCMD|TPM_NONOTIFY,pt.x,pt.y,0,self.hwnd,null());
                DestroyMenu(m);n as usize
            };
            match cmd{0=>return None,1=>page=page.saturating_sub(15),2=>page+=15,n=>return n.checked_sub(10)}
        }
    }
    fn library_action(&mut self,id:usize)->Result<(),String>{
        match id {
            IMPORT_CSV|IMPORT_LINKS=>self.import_data(id==IMPORT_CSV)?,
            ADD_MARK=>{
                let url=self.view.as_ref().and_then(|v|v.url().ok()).filter(|u|migration::origin(u).is_some()).ok_or("Open a website to bookmark it.")?;
                let mut list=existing(false)?;
                if !list.iter().any(|e|e.site==url){
                    list.push(Entry{site:url,user:self.tabs.current().title.clone(),secret:String::new()});
                    save(&list,false)?;
                }
                self.prompt("Bookmark saved.",false);
            }
            SAVED=>{
                let list=existing(false)?;
                if list.is_empty(){return Err("No bookmarks yet. Use Bookmark this page or Import bookmarks.".into());}
                if let Some(e)=self.pick_saved(&list,false).and_then(|i|list.get(i)){
                    if migration::origin(&e.site).is_some(){self.navigate(e.site.clone());}
                }
            }
            FILL=>{
                let v=self.view.as_ref().ok_or("Open a sign-in page first.")?;
                let site=v.url().ok().and_then(|u|migration::origin(&u)).filter(|u|u.starts_with("https://")).ok_or("Filling requires HTTPS.")?;
                let list:Vec<_>=existing(true)?.into_iter().filter(|e|e.site==site).collect();
                if list.is_empty(){return Err("No saved login matches this exact HTTPS site.".into());}
                if let Some(e)=self.pick_saved(&list,true).and_then(|i|list.get(i)){
                    if self.prompt(&format!("Fill the selected login on {site}?\nOnly continue if you trust this page."),true){
                        let payload=Zeroizing::new(serde_json::to_string(e).map_err(|_|"Unable to fill login.")?);
                        let script=Zeroizing::new(format!("({})({})",include_str!("fill.js"),payload.as_str()));
                        v.evaluate_script(&script).map_err(|_|"Cannot fill this page.")?;
                    }
                }
            }
            CLEAR=>if self.prompt("Delete all logins saved by v0id on this device?",true){
                if let Err(err)=fs::remove_file(archive(true)){if err.kind()!=std::io::ErrorKind::NotFound{return Err("Could not delete saved logins.".into());}}
            },
            _=>{}
        }
        Ok(())
    }
}
#[cfg(test)]
mod protected_tests {
    #[test]fn round_trip(){
        let enc=super::protect(b"synthetic fixture",true).unwrap();
        assert_ne!(enc.as_slice(),b"synthetic fixture");
        assert_eq!(super::protect(&enc,false).unwrap().as_slice(),b"synthetic fixture");
    }
}
