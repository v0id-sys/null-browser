// No profile discovery or networking. Only parse a file selected by the user.
use serde::{Serialize,Deserialize};
use serde_json::Value;
use std::collections::HashSet;
use url::Url;
use zeroize::Zeroize;
pub const LIMIT:usize=8*1024*1024;
pub const MAX:usize=10000;

#[derive(Serialize,Deserialize,Clone)]
pub struct Entry {pub site:String,pub user:String,pub secret:String}
impl Drop for Entry { fn drop(&mut self){self.secret.zeroize();} }
#[derive(Default,Serialize)]
pub struct Import {pub entries:Vec<Entry>,pub skipped:usize}

fn checked(s:&str)->Option<Url>{
    if s.len()>8192 || s.chars().any(|c|c.is_control()) {return None;}
    let u=Url::parse(s.trim()).ok()?;
    (matches!(u.scheme(),"https"|"http") && u.host().is_some() && u.username().is_empty() && u.password().is_none()).then_some(u)
}
pub fn origin(s:&str)->Option<String>{checked(s).map(|u|u.origin().ascii_serialization())}

impl Import{
    fn bookmark(&mut self,href:&str,title:&str){
        if let Some(u)=checked(href){
            let mut name:String=title.trim().chars().filter(|c|!c.is_control()).take(256).collect();
            if name.is_empty(){name=u.host_str().unwrap_or("").to_owned();}
            self.entries.push(Entry{site:u.to_string(),user:name,secret:String::new()});
        }else{self.skipped+=1}
    }
    fn visit(&mut self,v:&Value)->Result<(),()>{
        if self.entries.len()>MAX{return Err(());}
        match v {
            Value::Array(a)=>for child in a{self.visit(child)?;},
            Value::Object(o)=>{
                if let Some(url)=o.get("url").or_else(||o.get("uri")).and_then(Value::as_str){
                    self.bookmark(url,o.get("name").or_else(||o.get("title")).and_then(Value::as_str).unwrap_or(""));
                }
                if let Some(children)=o.get("children"){self.visit(children)?;}
                if let Some(roots)=o.get("roots").and_then(Value::as_object){for root in roots.values(){self.visit(root)?;}}
            },_=>{}
        }
        Ok(())
    }
}
pub fn parse(data:&[u8],login:bool)->Result<Import,()>{
    if data.is_empty() || data.len()>LIMIT{return Err(());}
    let s=std::str::from_utf8(data).map_err(|_|())?.trim_start_matches('\u{feff}');
    let mut out=Import::default();
    if login {
        let mut csv=csv::ReaderBuilder::new().flexible(true).from_reader(s.as_bytes());
        let header=csv.headers().map_err(|_|())?;
        let index=|names:&[&str]|header.iter().position(|h|names.iter().any(|n|h.trim().eq_ignore_ascii_case(n))).ok_or(());
        let site=index(&["url","origin","website","hostname"])?;
        let user=index(&["username","user","login"])?;
        let secret=index(&["password"])?;
        for record in csv.records(){
            let row=record.map_err(|_|())?;
            if row.len()<header_len(site,user,secret){out.skipped+=1;continue;}
            let name=&row[user];let pw=&row[secret];
            if pw.is_empty()||pw.len()>16384||name.len()>2048||pw.contains('\0')||name.contains('\0'){
                out.skipped+=1;continue;
            }
            if let Some(url)=origin(&row[site]){
                out.entries.push(Entry{site:url,user:name.into(),secret:pw.into()});
            }else{out.skipped+=1;}
            if out.entries.len()>MAX{return Err(());}
        }
    }else if s.trim_start().starts_with(['{','[']){
        out.visit(&serde_json::from_str(s).map_err(|_|())?)?;
    }else{
        let doc=scraper::Html::parse_document(s);
        let links=scraper::Selector::parse("a[href]").map_err(|_|())?;
        for a in doc.select(&links){
            let name=a.text().collect::<String>();
            out.bookmark(a.value().attr("href").unwrap_or(""),&name);
            if out.entries.len()>MAX{return Err(());}
        }
    }
    if out.entries.is_empty()||out.entries.len()>MAX{return Err(());}
    let mut unique=HashSet::new();
    let count=out.entries.len();
    out.entries.retain(|e|unique.insert((e.site.clone(),if login{e.user.clone()}else{String::new()})));
    out.skipped+=count-out.entries.len();
    Ok(out)
}
fn header_len(a:usize,b:usize,c:usize)->usize{a.max(b).max(c)+1}

#[cfg(test)]
mod tests{
    use super::*;
    #[test] fn export_formats(){
        for s in [
            "name,url,username,password,note\r\nDemo,https://example.org/a,u,p,n",
            "name,url,username,password\nDemo,https://example.org/b,u,p",
            "\u{feff}URL,Username,Password,Name\nhttps://example.org/,u,p,Demo",
            "\"url\",\"username\",\"password\",\"httpRealm\",\"formActionOrigin\",\"guid\",\"timeCreated\"\n\"https://example.org\",\"u\",\"p\",,,,0"
        ] {let v=parse(s.as_bytes(),true).unwrap();assert_eq!(v.entries[0].site,"https://example.org");assert_eq!(v.entries[0].secret,"p");}
    }
    #[test] fn quoted_csv(){
        let s="username,url,password\n\"a,b\",https://example.org,\" p,\"\"x\ny \"\n\"a,b\",https://example.org/a,other\ntest,file:///tmp,ignored";
        let v=parse(s.as_bytes(),true).unwrap();
        assert_eq!(v.entries[0].secret," p,\"x\ny ");assert_eq!(v.skipped,2);
        assert!(parse(b"foo,password\nx,y",true).is_err());
    }
    #[test] fn standard_bookmarks(){
        let v=parse(br#"<DL><DT><A HREF="https://example.org/?a=1&amp;b=2">A &amp; B</A><A HREF="javascript:bad()">Unsafe</A></DL>"#,false).unwrap();
        assert_eq!(v.entries[0].user,"A & B");assert_eq!(v.skipped,1);
        for data in [r#"{"roots":{"bookmark_bar":{"children":[{"name":"A","url":"https://example.org"}]}}}"#,r#"{"children":[{"title":"A","uri":"https://example.org"}]}"#]{
            assert_eq!(parse(data.as_bytes(),false).unwrap().entries.len(),1);
        }
    }
    #[test] fn credential_scope(){
        assert_ne!(origin("https://example.org:443"),origin("https://example.org:8443"));
        assert_ne!(origin("http://example.org"),origin("https://example.org"));
        assert!(origin("https://a:b@example.org/").is_none());
    }
}
