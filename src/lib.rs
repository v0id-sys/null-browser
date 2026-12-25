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
