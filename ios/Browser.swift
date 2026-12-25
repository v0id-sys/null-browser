import UIKit
import WebKit
import UniformTypeIdentifiers

@main
final class AlpineApp:UIResponder,UIApplicationDelegate {
    var window:UIWindow?
    func application(_ app:UIApplication,didFinishLaunchingWithOptions options:[UIApplication.LaunchOptionsKey:Any]?=nil)->Bool{
        let w=UIWindow(frame:UIScreen.main.bounds)
        w.rootViewController=Browser()
        window=w
        w.makeKeyAndVisible()
        return true
    }
}
final class Page {
    var reader:UITextView?
    var readingURL:URL?
    var fetch:Task<Void,Never>?
    deinit{fetch?.cancel()}
    var engine:WKWebView?
    let isolated:Bool
    init(_ isolated:Bool){self.isolated=isolated}
}
final class Browser:UIViewController,WKNavigationDelegate,WKUIDelegate,UITextFieldDelegate,UIColorPickerViewControllerDelegate {
    var passwordImport=false
    let bar=UIStackView(),tools=UIStackView(),home=UIView(),content=UIView()
    let address=UITextField(),search=UITextField(),art=UIImageView(),logo=UILabel()
    let menuButton=UIButton(type:.system),tabButton=UIButton(type:.system)
    let prefs=UserDefaults.standard
    var pages=[Page(false)]
    var selected=0
    var current:Page{pages[selected]}
    var web:WKWebView?{current.engine}
    var historyURL:URL{LocalStore.marks.deletingLastPathComponent().appendingPathComponent("History.json")}
    var accent:UIColor {
        if let values=prefs.array(forKey:"tint") as? [Double],values.count==3 {
            return UIColor(red:CGFloat(values[0]),green:CGFloat(values[1]),blue:CGFloat(values[2]),alpha:1)
        }
        return UIColor {traits in traits.userInterfaceStyle == .dark ? UIColor(red:0.46,green:0.89,blue:0.8,alpha:1) : UIColor(red:0,green:0.42,blue:0.37,alpha:1)}
    }
    @discardableResult func button(_ name:String,_ label:String,_ action:@escaping ()->Void)->UIButton {
        let b=UIButton(type:.system)
        b.setImage(UIImage(systemName:name),for:.normal);b.accessibilityLabel=label
        b.addAction(UIAction{_ in action()},for:.touchUpInside)
        return b
    }
    func stack(_ v:UIStackView,vertical:Bool=false){
        v.axis=vertical ? .vertical : .horizontal
        v.spacing=8;v.alignment = .fill
        v.translatesAutoresizingMaskIntoConstraints=false
    }
    override func viewDidLoad(){
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        let safe=view.safeAreaLayoutGuide
        for v in [bar,content,tools]{v.translatesAutoresizingMaskIntoConstraints=false;view.addSubview(v)}
        stack(bar);stack(tools);tools.distribution = .fillEqually
        for field in [address,search]{
            field.delegate=self;field.autocorrectionType = .no;field.autocapitalizationType = .none
            field.keyboardType = .webSearch;field.returnKeyType = .go
            field.borderStyle = .none;field.layer.cornerRadius=15
            field.clearButtonMode = .whileEditing;field.backgroundColor = .secondarySystemBackground
            field.leftView=UIView(frame:CGRect(x:0,y:0,width:13,height:1));field.leftViewMode = .always
            field.font=UIFont.preferredFont(forTextStyle:.subheadline)
            field.adjustsFontForContentSizeCategory=true
        }
        address.placeholder="Search or enter a website";search.placeholder="Search the web"
        bar.addArrangedSubview(address)
        menuButton.setImage(UIImage(systemName:"line.3.horizontal"),for:.normal)
        menuButton.accessibilityLabel="Browser menu";menuButton.showsMenuAsPrimaryAction=true
        menuButton.widthAnchor.constraint(equalToConstant:44).isActive=true
        bar.addArrangedSubview(menuButton)
        let back=button("chevron.left","Back"){[weak self] in self?.web?.goBack()}
        let forward=button("chevron.right","Forward"){[weak self] in self?.web?.goForward()}
        let refresh=button("arrow.clockwise","Reload"){[weak self] in self?.reloadCurrent()}
        let plus=button("plus","New tab"){[weak self] in self?.newPage(false)}
        tabButton.accessibilityLabel="Tabs";tabButton.showsMenuAsPrimaryAction=true
        [back,forward,refresh,plus,tabButton].forEach{tools.addArrangedSubview($0)}
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo:safe.topAnchor,constant:5),bar.leadingAnchor.constraint(equalTo:safe.leadingAnchor,constant:12),
            bar.trailingAnchor.constraint(equalTo:safe.trailingAnchor,constant:-6),bar.heightAnchor.constraint(equalToConstant:44),
            tools.leadingAnchor.constraint(equalTo:safe.leadingAnchor),tools.trailingAnchor.constraint(equalTo:safe.trailingAnchor),
            tools.bottomAnchor.constraint(equalTo:safe.bottomAnchor),tools.heightAnchor.constraint(equalToConstant:48),
            content.leadingAnchor.constraint(equalTo:safe.leadingAnchor),content.trailingAnchor.constraint(equalTo:safe.trailingAnchor),
            content.topAnchor.constraint(equalTo:bar.bottomAnchor,constant:6),content.bottomAnchor.constraint(equalTo:tools.topAnchor)])
        home.frame=content.bounds;home.autoresizingMask=[.flexibleWidth,.flexibleHeight]
        content.addSubview(home);home.backgroundColor = .systemBackground
        art.frame=home.bounds;art.autoresizingMask=[.flexibleWidth,.flexibleHeight]
        art.contentMode = .scaleAspectFill;art.clipsToBounds=true;art.layer.magnificationFilter = .nearest
        home.addSubview(art)
        let panel=UIStackView();stack(panel,vertical:true);panel.spacing=19;home.addSubview(panel)
        logo.textAlignment = .center;logo.font=UIFont.systemFont(ofSize:54,weight:.bold)
        let links=UIStackView();stack(links);links.distribution = .fillEqually
        for (title,url) in [("GitHub","https://github.com/"),("YouTube","https://youtube.com/"),("Reddit","https://reddit.com/")]{
            let b=UIButton(type:.system);b.setTitle(title,for:.normal);b.backgroundColor = .secondarySystemBackground
            b.layer.cornerRadius=13;b.titleLabel?.font=UIFont.systemFont(ofSize:14,weight:.semibold)
            b.addAction(UIAction{[weak self] _ in self?.go(url)},for:.touchUpInside);links.addArrangedSubview(b)
        }
        [logo,search,links].forEach{panel.addArrangedSubview($0)}
        let fit=panel.widthAnchor.constraint(equalTo:home.widthAnchor,constant:-40);fit.priority = .defaultHigh
        NSLayoutConstraint.activate([panel.centerXAnchor.constraint(equalTo:home.centerXAnchor),panel.centerYAnchor.constraint(equalTo:home.centerYAnchor,constant:-16),
            panel.widthAnchor.constraint(lessThanOrEqualToConstant:530),fit,search.heightAnchor.constraint(equalToConstant:50),links.heightAnchor.constraint(equalToConstant:43)])
        appearance();show(0)
    }
    func appearance(){
        overrideUserInterfaceStyle=UIUserInterfaceStyle(rawValue:prefs.integer(forKey:"style")) ?? .unspecified
        view.tintColor=accent;art.isHidden=prefs.bool(forKey:"plain")
        let title=NSMutableAttributedString(string:"v0id",attributes:[.foregroundColor:art.isHidden ? UIColor.label : UIColor.white])
        title.append(NSAttributedString(string:".",attributes:[.foregroundColor:accent]));logo.attributedText=title
        artwork();menus()
    }
    func artwork(){
        if web != nil || current.readingURL != nil || art.isHidden {art.image=nil;return}
        guard art.image==nil else{return}
        var pixels=[UInt32](repeating:0,count:864*480)
        pixels.withUnsafeMutableBufferPointer{alpine_art($0.baseAddress,$0.count)}
        let bytes=pixels.withUnsafeBytes{Data($0)}
        guard let provider=CGDataProvider(data:bytes as CFData),
            let img=CGImage(width:864,height:480,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:864*4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGBitmapInfo.byteOrder32Little.union(CGBitmapInfo(rawValue:CGImageAlphaInfo.premultipliedFirst.rawValue)),provider:provider,decode:nil,shouldInterpolate:false,intent:.defaultIntent) else{return}
        art.image=UIImage(cgImage:img)
    }
    func notice(_ title:String,_ detail:String?=nil){
        let a=UIAlertController(title:title,message:detail,preferredStyle:.alert);a.addAction(UIAlertAction(title:"OK",style:.default));present(a,animated:true)
    }
    func confirm(_ title:String,_ detail:String,_ action:String,danger:Bool=false,done:@escaping()->Void){
        let a=UIAlertController(title:title,message:detail,preferredStyle:.alert)
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel));a.addAction(UIAlertAction(title:action,style:danger ? .destructive : .default){_ in done()})
        present(a,animated:true)
    }
    func anchor(_ a:UIAlertController){a.popoverPresentationController?.sourceView=menuButton;a.popoverPresentationController?.sourceRect=menuButton.bounds;present(a,animated:true)}
    func textFieldShouldReturn(_ field:UITextField)->Bool{
        guard let input=field.text,let u=normalize(input) else{return false}
        field.resignFirstResponder()
        if let escaped=URLComponents(string:u),escaped.host=="duckduckgo.com",!input.contains("://"),let query=escaped.queryItems?.first(where:{$0.name=="q"})?.value,let engine=prefs.string(forKey:"engine"),engine != "DuckDuckGo" {
            var c=URLComponents(string:engine=="Google" ? "https://www.google.com/search" : "https://search.brave.com/search")!
            c.queryItems=[URLQueryItem(name:"q",value:query)];go(c.string ?? u)
        }else{go(u)}
        return true
    }
    func newPage(_ isolated:Bool){
        guard pages.count<16 else{notice("Close a tab before opening another.");return}
        pages.append(Page(isolated));show(pages.count-1)
    }
    func show(_ i:Int){
        view.endEditing(true)
        for v in content.subviews where v !== home {v.removeFromSuperview()}
        selected=i;search.text="";home.isHidden=web != nil || current.readingURL != nil
        if let r=current.reader, current.readingURL != nil {r.frame=content.bounds;r.autoresizingMask=[.flexibleWidth,.flexibleHeight];content.addSubview(r)}
        if let v=web {v.frame=content.bounds;v.autoresizingMask=[.flexibleWidth,.flexibleHeight];content.addSubview(v)}
        address.text=current.readingURL?.absoluteString ?? web?.url?.absoluteString ?? "";address.placeholder=current.reader != nil ? "Text only · HTTPS article URL" : current.isolated ? "Private search or URL" : "Search or enter a website"
        artwork();menus()
    }
    func go(_ s:String){
        guard let url=URL(string:s),["http","https"].contains(url.scheme?.lowercased() ?? "") else{return}
        if current.reader != nil {readArticle(url);return}
        if web==nil{
            let config=WKWebViewConfiguration();config.allowsInlineMediaPlayback=true;config.allowsPictureInPictureMediaPlayback=true
            if current.isolated {config.websiteDataStore = .nonPersistent()}
            let v=WKWebView(frame:content.bounds,configuration:config)
            v.uiDelegate=self;v.navigationDelegate=self;v.allowsBackForwardNavigationGestures=true
            current.engine=v;show(selected)
        }
        view.endEditing(true);address.text=s;web?.load(URLRequest(url:url))
    }
    func webView(_ v:WKWebView,decidePolicyFor action:WKNavigationAction,decisionHandler:@escaping(WKNavigationActionPolicy)->Void){
        let scheme=action.request.url?.scheme?.lowercased() ?? ""
        if action.targetFrame?.isMainFrame != false && !["http","https","about"].contains(scheme){decisionHandler(.cancel);return}
        decisionHandler(action.shouldPerformDownload ? .download : .allow)
    }
    func webView(_ v:WKWebView,createWebViewWith configuration:WKWebViewConfiguration,for action:WKNavigationAction,windowFeatures:WKWindowFeatures)->WKWebView?{
        if v===web,action.targetFrame==nil,let link=action.request.url?.absoluteString,pages.count<16 {newPage(current.isolated);go(link)}
        return nil
    }
    func webView(_ v:WKWebView,didCommit navigation:WKNavigation!){if v===web {address.text=v.url?.absoluteString}}
    func webView(_ v:WKWebView,didFinish navigation:WKNavigation!){
        if v===web && !address.isEditing {address.text=v.url?.absoluteString}
        menus()
        guard let page=pages.first(where:{$0.engine===v}),!page.isolated,!prefs.bool(forKey:"noHistory"),let url=v.url?.absoluteString,normalize(url,origin:true) != nil else {return}
        let title=v.title ?? url
        var list=(try? history()) ?? []
        list.insert(Entry(site:url,user:title,secret:""),at:0)
        try? FileManager.default.createDirectory(at:historyURL.deletingLastPathComponent(),withIntermediateDirectories:true)
        try? JSONEncoder().encode(Array(list.prefix(400))).write(to:historyURL,options:[.atomic,.completeFileProtection])
    }
    func history()throws->[Entry]{try JSONDecoder().decode([Entry].self,from:Data(contentsOf:historyURL))}
    func webView(_ v:WKWebView,didFailProvisionalNavigation navigation:WKNavigation!,withError error:Error){
        if v===web && (error as NSError).code != NSURLErrorCancelled{address.text=v.url?.absoluteString;notice("Page unavailable",error.localizedDescription)}
    }
    func colorPickerViewControllerDidFinish(_ picker:UIColorPickerViewController){
        var r:CGFloat=0,g:CGFloat=0,b:CGFloat=0,a:CGFloat=0
        if picker.selectedColor.getRed(&r,green:&g,blue:&b,alpha:&a){prefs.set([Double(r),Double(g),Double(b)],forKey:"tint");appearance()}
    }
    func menus(){
        func item(_ title:String,_ icon:String,_ action:@escaping(Browser)->Void)->UIAction{
            UIAction(title:title,image:UIImage(systemName:icon)){[weak self] _ in if let self=self{action(self)}}
        }
        let modes=["System","Light","Dark"].enumerated().map{ i,name -> UIAction in
            let opt=item(name,"circle.lefthalf.filled"){b in b.prefs.set(i,forKey:"style");b.appearance()}
            opt.state=prefs.integer(forKey:"style")==i ? .on : .off
            return opt
        }
        let style=UIMenu(title:"Appearance",children:modes+[
            item("Accent colour","paintpalette"){b in let c=UIColorPickerViewController();c.selectedColor=b.accent;c.delegate=b;c.supportsAlpha=false;b.present(c,animated:true)},
            item("Default accent","arrow.uturn.left"){b in b.prefs.removeObject(forKey:"tint");b.appearance()},
            item(art.isHidden ? "Show wallpaper" : "Hide wallpaper","photo"){b in b.prefs.set(!b.prefs.bool(forKey:"plain"),forKey:"plain");b.appearance()}
        ])
        let engines=UIMenu(title:"Search engine",children:["DuckDuckGo","Google","Brave"].map{name -> UIAction in
            let opt=item(name,"magnifyingglass"){b in b.prefs.set(name,forKey:"engine");b.menus()}
            opt.state=(prefs.string(forKey:"engine") ?? "DuckDuckGo")==name ? .on : .off;return opt
        })
        let privacy=UIMenu(title:"Privacy",children:[
            item(prefs.bool(forKey:"noHistory") ? "Enable history" : "Pause history","clock"){b in b.prefs.set(!b.prefs.bool(forKey:"noHistory"),forKey:"noHistory");b.menus()},
            item("Clear history","trash"){b in b.confirm("Clear history?","This removes the v0id history list.","Clear",danger:true){try? FileManager.default.removeItem(at:b.historyURL)}},
            item("Clear website data","trash"){b in b.confirm("Clear website data?","This signs you out of websites.","Clear",danger:true){WKWebsiteDataStore.default().removeData(ofTypes:WKWebsiteDataStore.allWebsiteDataTypes(),modifiedSince:.distantPast){b.notice("Website data cleared")}}},
            item("Delete saved logins","trash"){$0.removeLogins()}
        ])
        let settings=UIMenu(title:"Settings",image:UIImage(systemName:"gearshape"),children:[style,engines,privacy,item("About v0id","info.circle"){$0.notice("v0id Alpine 0.5.0","Direct browsing · Rust + WebKit. Private tabs use temporary website data. No Tor routing.")}])
        let actions:[UIMenuElement]=[
            item("New tab","plus"){$0.newPage(false)},item("New private tab","lock"){$0.newPage(true)},
            item("New text-only tab","doc.plaintext"){$0.newReader()},
            item("Close tab","xmark"){b in b.web?.stopLoading();b.pages.remove(at:b.selected);if b.pages.isEmpty{b.pages.append(Page(false))};b.show(min(b.pages.count-1,b.selected))},
            item("Bookmark this page","bookmark"){$0.saveMark()},item("Bookmarks","book"){$0.bookmarks()},
            item("History","clock"){b in
                guard let list=try? b.history(),!list.isEmpty else{b.notice("No history");return}
                let screen=Library(entries:list){[weak b] row in b?.go(row.site)}
                screen.loadViewIfNeeded();screen.title="History";b.present(UINavigationController(rootViewController:screen),animated:true)
            },
            item("Fill saved login","key"){$0.fill()},item("Import passwords (CSV)","square.and.arrow.down"){$0.pick(true)},
            item("Import bookmarks","books.vertical"){$0.pick(false)},
            item("Downloads","arrow.down.circle"){$0.downloads()},settings]
        menuButton.menu=UIMenu(children:actions)
        tabButton.setTitle(current.isolated ? "🔒 \(pages.count)" : "▢ \(pages.count)",for:.normal)
        tabButton.menu=UIMenu(children:pages.enumerated().map{i,page in
            let a=item(page.readingURL?.host ?? page.engine?.title ?? (page.reader == nil ? "New tab" : "Text only"),page.isolated ? "lock":"globe"){$0.show(i)}
            a.state=i==selected ? .on:.off;return a
        })
    }
    var activeTransfers:[ObjectIdentifier:WKDownload]=[:]
    var downloadsDirectory:URL{FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0].appendingPathComponent("Downloads")}
}
extension Browser:WKDownloadDelegate{
    func webView(_ v:WKWebView,decidePolicyFor response:WKNavigationResponse,decisionHandler:@escaping(WKNavigationResponsePolicy)->Void){
        let disposition=(response.response as? HTTPURLResponse)?.value(forHTTPHeaderField:"Content-Disposition") ?? ""
        decisionHandler((!response.canShowMIMEType || disposition.lowercased().hasPrefix("attachment")) ? .download : .allow)
    }
    func webView(_ v:WKWebView,navigationAction:WKNavigationAction,didBecome download:WKDownload){download.delegate=self}
    func webView(_ v:WKWebView,navigationResponse:WKNavigationResponse,didBecome download:WKDownload){download.delegate=self}
    func download(_ download:WKDownload,decideDestinationUsing response:URLResponse,suggestedFilename:String,completionHandler:@escaping(URL?)->Void){
        guard presentedViewController==nil else {completionHandler(nil);return}
        let name=(suggestedFilename as NSString).lastPathComponent
        guard !name.isEmpty,!name.hasPrefix(".") else{completionHandler(nil);return}
        let alert=UIAlertController(title:"Download file?",message:name+"\nThis file will remain in Files even if you close a private tab.",preferredStyle:.alert)
        alert.addAction(UIAlertAction(title:"Cancel",style:.cancel){_ in completionHandler(nil)})
        alert.addAction(UIAlertAction(title:"Download",style:.default){_ in
            do{
                try FileManager.default.createDirectory(at:self.downloadsDirectory,withIntermediateDirectories:true)
                var target=self.downloadsDirectory.appendingPathComponent(name)
                if FileManager.default.fileExists(atPath:target.path){target=self.downloadsDirectory.appendingPathComponent(UUID().uuidString+"-"+name)}
                self.activeTransfers[ObjectIdentifier(download)]=download
                completionHandler(target)
            }catch{completionHandler(nil)}
        })
        present(alert,animated:true)
    }
    func downloadDidFinish(_ download:WKDownload){activeTransfers.removeValue(forKey:ObjectIdentifier(download));if presentedViewController==nil{notice("Download complete","Open Downloads from the menu to share the file.")}}
    func download(_ download:WKDownload,didFailWithError error:Error,resumeData:Data?){
        activeTransfers.removeValue(forKey:ObjectIdentifier(download));if presentedViewController==nil{notice("Download interrupted")}
    }
    func downloads(){
        let files=(try? FileManager.default.contentsOfDirectory(at:downloadsDirectory,includingPropertiesForKeys:nil,options:.skipsHiddenFiles)) ?? []
        let sheet=UIAlertController(title:"Downloads",message:"\(activeTransfers.count) active · \(files.count) files",preferredStyle:.actionSheet)
        for (_,d) in activeTransfers {
            sheet.addAction(UIAlertAction(title:"Cancel download · \(Int(d.progress.fractionCompleted*100))%",style:.destructive){_ in d.cancel{_ in self.activeTransfers.removeValue(forKey:ObjectIdentifier(d))}})
        }
        for file in files {
            sheet.addAction(UIAlertAction(title:file.lastPathComponent,style:.default){_ in
                let share=UIActivityViewController(activityItems:[file],applicationActivities:nil)
                share.popoverPresentationController?.sourceView=self.menuButton
                self.present(share,animated:true)
            })
        }
        sheet.addAction(UIAlertAction(title:"Done",style:.cancel));anchor(sheet)
    }
}

final class DirectOnly:NSObject,URLSessionTaskDelegate {
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,newRequest request:URLRequest,completionHandler:@escaping(URLRequest?)->Void){completionHandler(nil)}
}
extension Browser {
    func reloadCurrent(){
        if let url=current.readingURL{readArticle(url)}else{web?.reload()}
    }
    func newReader(){
        guard pages.count<16 else{notice("Close a tab first");return}
        let page=Page(true)
        let r=UITextView()
        r.isEditable=false;r.font=UIFont.preferredFont(forTextStyle:.body)
        r.adjustsFontForContentSizeCategory=true;r.textContainerInset=UIEdgeInsets(top:22,left:16,bottom:30,right:16)
        page.reader=r;pages.append(page);show(pages.count-1)
        address.becomeFirstResponder()
    }
    func readArticle(_ url:URL) {
        guard let r=current.reader,url.scheme=="https",url.user==nil,url.password==nil,url.host != nil else{notice("Enter a direct HTTPS article address");return}
        let page=current
        page.fetch?.cancel()
        page.readingURL=url
        r.text="Loading text…"
        show(selected)
        page.fetch=Task { [weak r] in
            do{
                let text=try await Self.fetchText(url)
                try Task.checkCancellation()
                r?.text=text
                r?.setContentOffset(.zero,animated:false)
            }catch{
                if !Task.isCancelled{r?.text="Text unavailable. Use a direct UTF-8 HTML address up to 1 MiB, or open the site in a regular tab."}
            }
        }
    }
    nonisolated static func fetchText(_ url:URL) async throws->String {
        let cfg=URLSessionConfiguration.ephemeral
        cfg.httpCookieStorage=nil;cfg.urlCredentialStorage=nil;cfg.urlCache=nil
        cfg.timeoutIntervalForResource=20
        let session=URLSession(configuration:cfg,delegate:DirectOnly(),delegateQueue:nil)
        defer{session.invalidateAndCancel()}
        let (stream,response)=try await session.bytes(from:url)
        guard (response as? HTTPURLResponse)?.statusCode==200,response.mimeType=="text/html",response.expectedContentLength<=1048576 else{throw VaultError.invalid}
        var bytes=Data()
        for try await byte in stream {
            guard bytes.count<1048576 else{throw VaultError.invalid}
            bytes.append(byte)
        }
        let ptr=bytes.withUnsafeBytes{(p:UnsafeRawBufferPointer) in alpine_text(p.bindMemory(to:UInt8.self).baseAddress,p.count)}
        guard let p=ptr else{throw VaultError.invalid}
        defer{alpine_free(p)}
        return String(cString:p)
    }
}
