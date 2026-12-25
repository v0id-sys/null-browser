pub mod alpine;
pub mod model;
pub mod migration;

#[cfg(target_os="ios")]
mod mobile {
    use super::{alpine,model,migration};
    use std::ffi::{CString,c_char,CStr};
    use zeroize::Zeroize;

    fn output(s:Option<String>)->*mut c_char{
        s.and_then(|s| CString::new(s).ok()).map_or(std::ptr::null_mut(),CString::into_raw)
    }
    #[no_mangle]
    pub unsafe extern "C" fn alpine_free(p:*mut c_char){
        if !p.is_null(){CString::from_raw(p).into_bytes_with_nul().zeroize();}
    }
    #[no_mangle]
    pub unsafe extern "C" fn alpine_url(p:*const c_char,origin:bool)->*mut c_char{
        if p.is_null(){return std::ptr::null_mut();}
        output(CStr::from_ptr(p).to_str().ok().and_then(|s|if origin {migration::origin(s)}else{model::resolve(s)}))
    }
    #[no_mangle]
    pub unsafe extern "C" fn alpine_import(p:*const u8,n:usize,login:bool)->*mut c_char{
        if p.is_null() || n>migration::LIMIT{return std::ptr::null_mut();}
        let bytes=std::slice::from_raw_parts(p,n);
        output(migration::parse(bytes,login).ok().and_then(|v|serde_json::to_string(&v).ok()))
    }
    #[no_mangle]
    pub unsafe extern "C" fn alpine_art(p:*mut u32,n:usize){
        if !p.is_null() && n==alpine::W*alpine::H {
            for (dest,c) in std::slice::from_raw_parts_mut(p,n).iter_mut().zip(alpine::render()){
                *dest=c|0xff000000;
            }
        }
    }
}

#[cfg(any(test,target_os="ios"))]
const UNAVAILABLE:&str="No readable text";
#[cfg(any(test,target_os="ios"))]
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

#[cfg(target_os="ios")]
#[no_mangle]
pub unsafe extern "C" fn alpine_text(data:*const u8,n:usize)->*mut std::ffi::c_char{
    if data.is_null()||n>1048576{return std::ptr::null_mut()}
    std::str::from_utf8(std::slice::from_raw_parts(data,n)).ok().and_then(|s|article(s).ok())
        .and_then(|s|std::ffi::CString::new(s).ok()).map_or(std::ptr::null_mut(),|s|s.into_raw())
}
#[cfg(test)]
#[test]fn article_content(){
    assert_eq!(article("<main><script>bad</script><p>hello</p></main>").unwrap().trim(),"hello");
}
