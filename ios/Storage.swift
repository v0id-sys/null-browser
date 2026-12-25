import WebKit
import UIKit
import Security
import UniformTypeIdentifiers

struct Entry: Codable {
    var site:String
    var user:String
    var secret:String
}
struct ImportResult: Decodable {
    let entries:[Entry]
    let skipped:Int
}
enum VaultError: Error { case invalid, unavailable }

func normalize(_ input:String, origin:Bool=false)->String? {
    guard !input.contains("\0"), let ptr=input.withCString({alpine_url($0,origin)}) else {return nil}
    defer {alpine_free(ptr)}
    return String(validatingUTF8:ptr)
}
func readExport(_ url:URL,login:Bool)throws->ImportResult {
    let access=url.startAccessingSecurityScopedResource()
    defer {if access {url.stopAccessingSecurityScopedResource()}}
    let handle=try FileHandle(forReadingFrom:url)
    defer {try? handle.close()}
    guard let file=try handle.read(upToCount:8388609),!file.isEmpty,file.count<=8388608 else {throw VaultError.invalid}
    let ptr=file.withUnsafeBytes { (buf:UnsafeRawBufferPointer) in
        alpine_import(buf.bindMemory(to:UInt8.self).baseAddress,buf.count,login)
    }
    guard let p=ptr else {throw VaultError.invalid}
    defer {alpine_free(p)}
    return try JSONDecoder().decode(ImportResult.self,from:Data(bytes:p,count:strlen(p)))
}
enum LocalStore {
    static var base:[String:Any] {
        [kSecClass as String:kSecClassGenericPassword,
         kSecAttrService as String:"dev.v0id.alpine.imports.v1",
         kSecAttrAccount as String:"logins"]
    }
    static var marks:URL {
        FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("Bookmarks.json")
    }
    static func read(_ login:Bool)throws->[Entry] {
        let bytes:Data
        if login {
            var query=base
            query[kSecReturnData as String]=true
            var result:CFTypeRef?
            let status=SecItemCopyMatching(query as CFDictionary,&result)
            if status==errSecItemNotFound {return []}
            guard status==errSecSuccess,let data=result as? Data else {throw VaultError.unavailable}
            bytes=data
        }else{
            guard FileManager.default.fileExists(atPath:marks.path) else{return []}
            bytes=try Data(contentsOf:marks)
        }
        return try JSONDecoder().decode([Entry].self,from:bytes)
    }
    static func write(_ entries:[Entry],login:Bool)throws {
        let data=try JSONEncoder().encode(entries)
        if login {
            let attrs:[String:Any]=[kSecValueData as String:data,kSecAttrAccessible as String:kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
            var status=SecItemUpdate(base as CFDictionary,attrs as CFDictionary)
            if status==errSecItemNotFound {
                status=SecItemAdd(base.merging(attrs){_,new in new} as CFDictionary,nil)
            }
            guard status==errSecSuccess else{throw VaultError.unavailable}
        }else{
            try FileManager.default.createDirectory(at:marks.deletingLastPathComponent(),withIntermediateDirectories:true)
            try data.write(to:marks,options:[.atomic,.completeFileProtection])
        }
    }
}
extension Browser: UIDocumentPickerDelegate {
    func pick(_ login:Bool){
        passwordImport=login
        let picker=UIDocumentPickerViewController(forOpeningContentTypes:login ? [.commaSeparatedText,.plainText,.data] : [.html,.json,.data],asCopy:false)
        picker.delegate=self
        present(picker,animated:true)
    }
    func documentPicker(_ controller:UIDocumentPickerViewController,didPickDocumentsAt urls:[URL]){
        guard let url=urls.first else {return}
        let login=passwordImport
        DispatchQueue.global(qos:.userInitiated).async {
            let result=Result {try readExport(url,login:login)}
            DispatchQueue.main.async { [weak self] in
                guard let self=self else{return}
                do{
                    let input=try result.get()
                    let old=try LocalStore.read(login)
                    let seen=Set(old.map{[$0.site,login ? $0.user : ""]})
                    let additions=input.entries.filter{!seen.contains([$0.site,login ? $0.user : ""])}
                    let skipped=input.entries.count-additions.count+input.skipped
                    guard !additions.isEmpty else {self.notice("No new items","All entries were already saved or unsupported.");return}
                    let kind=login ? "logins to Keychain" : "bookmarks to one list"
                    self.confirm("Import \(additions.count) \(kind)?","\(skipped) duplicates or unsupported items skipped. Existing entries are kept.","Import"){
                        do{
                            try LocalStore.write(old+additions,login:login)
                            self.notice("Import complete",login ? "Open a matching HTTPS page and choose Fill saved login. Delete the plaintext CSV once verified." : "Open Bookmarks in the menu to browse your saved pages.")
                        }catch{self.notice("Couldn’t save","Check available storage and that your app is correctly signed for Keychain access.")}
                    }
                }catch{self.notice("Couldn’t import","Choose a UTF-8 browser password CSV or bookmark HTML/JSON file. Limit 8 MiB or 10,000 entries. Keychain access requires a valid signing profile.")}
            }
        }
    }
    func saveMark(){
        guard let link=web?.url?.absoluteString ?? current.readingURL?.absoluteString,normalize(link,origin:true) != nil else {notice("Open a website first");return}
        do{
            var list=try LocalStore.read(false)
            if !list.contains(where:{$0.site==link}){
                list.append(Entry(site:link,user:web?.title ?? link,secret:""))
                try LocalStore.write(list,login:false)
            }
            notice("Bookmark saved")
        }catch{notice("Couldn’t save bookmark")}
    }
    func bookmarks(){
        do{
            let entries=try LocalStore.read(false)
            guard !entries.isEmpty else {notice("No bookmarks","Choose Import bookmarks or Bookmark this page.");return}
            let list=Library(entries:entries){[weak self] value in self?.go(value.site)}
            present(UINavigationController(rootViewController:list),animated:true)
        }catch{notice("Couldn’t open bookmarks")}
    }
    func removeLogins(){
        confirm("Delete all saved logins?","This removes logins stored by v0id on this iPhone.","Delete",danger:true){[weak self] in
            let s=SecItemDelete(LocalStore.base as CFDictionary)
            self?.notice(s==errSecSuccess || s==errSecItemNotFound ? "Logins removed" : "Couldn’t remove logins")
        }
    }
    func fill(){
        guard let current=web,let url=current.url,let key=normalize(url.absoluteString,origin:true),key.hasPrefix("https://") else{notice("Open an HTTPS sign-in page first");return}
        do{
            let rows=try LocalStore.read(true).filter{$0.site==key}
            guard !rows.isEmpty else{notice("No saved login for this site",key);return}
            let sheet=UIAlertController(title:"Fill login on \(key)?",message:"Only choose an account if you trust this page.",preferredStyle:.actionSheet)
            for item in rows{
                sheet.addAction(UIAlertAction(title:item.user.isEmpty ? "Saved account" : item.user,style:.default){[weak self,weak current] _ in
                    guard let self=self,let current=current,current === self.web,
                        let u=current.url,normalize(u.absoluteString,origin:true)==key,
                        let file=Bundle.main.url(forResource:"fill",withExtension:"js"),
                        let script=try? String(contentsOf:file,encoding:.utf8) else{return}
                    let value=["site":key,"user":item.user,"secret":item.secret]
                    current.callAsyncJavaScript("return ("+script+")(item)",arguments:["item":value],in:nil,in:.defaultClient){ result in
                        if (try? result.get() as? Bool) != true {self.notice("No matching sign-in form","Open a page with one visible password field on this site.")}
                    }
                })
            }
            sheet.addAction(UIAlertAction(title:"Cancel",style:.cancel))
            anchor(sheet)
        }catch{notice("Couldn’t read Keychain","Check app signing and unlock your phone.")}
    }
}
final class Library:UITableViewController,UISearchResultsUpdating {
    let entries:[Entry]
    var shown:[Entry]
    let open:(Entry)->Void
    let search=UISearchController(searchResultsController:nil)
    init(entries:[Entry],open:@escaping(Entry)->Void){self.entries=entries;shown=entries;self.open=open;super.init(style:.insetGrouped)}
    required init?(coder:NSCoder){fatalError()}
    override func viewDidLoad(){
        super.viewDidLoad();title="Bookmarks"
        navigationItem.rightBarButtonItem=UIBarButtonItem(barButtonSystemItem:.done,target:self,action:#selector(done))
        search.searchResultsUpdater=self;search.obscuresBackgroundDuringPresentation=false;navigationItem.searchController=search
    }
    @objc func done(){dismiss(animated:true)}
    func updateSearchResults(for searchController:UISearchController){
        let q=searchController.searchBar.text ?? ""
        shown=q.isEmpty ? entries : entries.filter{$0.user.localizedCaseInsensitiveContains(q) || $0.site.localizedCaseInsensitiveContains(q)}
        tableView.reloadData()
    }
    override func tableView(_ tableView:UITableView,numberOfRowsInSection section:Int)->Int{shown.count}
    override func tableView(_ tableView:UITableView,cellForRowAt indexPath:IndexPath)->UITableViewCell{
        let c=tableView.dequeueReusableCell(withIdentifier:"mark") ?? UITableViewCell(style:.subtitle,reuseIdentifier:"mark")
        let item=shown[indexPath.row];c.textLabel?.text=item.user;c.detailTextLabel?.text=item.site;return c
    }
    override func tableView(_ tableView:UITableView,didSelectRowAt indexPath:IndexPath){
        let e=shown[indexPath.row];let action=open
        navigationController?.dismiss(animated:true){action(e)}
    }
}
