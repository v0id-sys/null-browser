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
    var sleepingURL:URL?
    var snapshot:UIImage?
    var engine:WKWebView?
    let isolated:Bool
    init(_ isolated:Bool){self.isolated=isolated}
}
final class Browser:UIViewController,WKNavigationDelegate,WKUIDelegate,UITextFieldDelegate,UIColorPickerViewControllerDelegate {
    var passwordImport=false
    let glass=UIVisualEffectView(effect:UIBlurEffect(style:.systemChromeMaterial))
    let pill=UIVisualEffectView(effect:UIBlurEffect(style:.systemMaterial))
    let progress=UIProgressView(progressViewStyle:.bar)
    var stateObservers=[NSKeyValueObservation]()
    var observing:NSKeyValueObservation?
    let bar=UIStackView(),tools=UIStackView(),home=UIView(),content=UIView()
    let address=UITextField(),art=UIImageView(),logo=UILabel()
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
        stack(bar);stack(tools);tools.distribution = .fillEqually
        for v in [content,glass,pill,tools,progress] as [UIView] {v.translatesAutoresizingMaskIntoConstraints=false;view.addSubview(v)}
        pill.layer.cornerRadius=23;pill.layer.cornerCurve = .continuous;pill.clipsToBounds=true
        pill.layer.borderWidth=0.5;pill.layer.borderColor=UIColor.white.withAlphaComponent(0.22).cgColor
        pill.contentView.addSubview(bar);bar.spacing=0
        address.delegate=self;address.autocorrectionType = .no;address.autocapitalizationType = .none
        address.keyboardType = .webSearch;address.returnKeyType = .go;address.clearButtonMode = .whileEditing
        address.placeholder="Search or enter a website";address.textAlignment = .center
        address.font=UIFont.preferredFont(forTextStyle:.subheadline)
        address.adjustsFontSizeToFitWidth=true;address.minimumFontSize=13
        address.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        address.inputAccessoryView=keyboardBar()
        menuButton.setImage(UIImage(systemName:"line.3.horizontal"),for:.normal)
        menuButton.accessibilityLabel="Browser menu";menuButton.showsMenuAsPrimaryAction=true
        let refresh=button("arrow.clockwise","Reload"){[weak self] in self?.reloadCurrent()}
        for b in [refresh,menuButton]{b.widthAnchor.constraint(equalToConstant:46).isActive=true}
        [menuButton,address,refresh].forEach{bar.addArrangedSubview($0)}
        let back=button("chevron.left","Back"){[weak self] in self?.web?.goBack()}
        let forward=button("chevron.right","Forward"){[weak self] in self?.web?.goForward()}
        let share=button("square.and.arrow.up","Share"){[weak self] in self?.sharePage()}
        let marks=button("book","Bookmarks"){[weak self] in self?.bookmarks()}
        tabButton.setImage(UIImage(systemName:"square.on.square"),for:.normal)
        tabButton.addAction(UIAction{[weak self] _ in self?.overview()},for:.touchUpInside)
        [back,forward,share,marks,tabButton].forEach{tools.addArrangedSubview($0)}
        progress.isHidden=true;progress.trackTintColor = .clear
        view.keyboardLayoutGuide.followsUndockedKeyboard=true
        let anchor=tools.bottomAnchor.constraint(equalTo:safe.bottomAnchor,constant:-2)
        anchor.priority = .defaultHigh
        NSLayoutConstraint.activate([
            glass.topAnchor.constraint(equalTo:pill.topAnchor,constant:-8),glass.bottomAnchor.constraint(equalTo:view.bottomAnchor),
            glass.leadingAnchor.constraint(equalTo:view.leadingAnchor),glass.trailingAnchor.constraint(equalTo:view.trailingAnchor),
            pill.leadingAnchor.constraint(equalTo:safe.leadingAnchor,constant:16),pill.trailingAnchor.constraint(equalTo:safe.trailingAnchor,constant:-16),pill.heightAnchor.constraint(equalToConstant:46),
            bar.topAnchor.constraint(equalTo:pill.contentView.topAnchor),bar.bottomAnchor.constraint(equalTo:pill.contentView.bottomAnchor),
            bar.leadingAnchor.constraint(equalTo:pill.contentView.leadingAnchor),bar.trailingAnchor.constraint(equalTo:pill.contentView.trailingAnchor),
            progress.leadingAnchor.constraint(equalTo:pill.leadingAnchor,constant:20),progress.trailingAnchor.constraint(equalTo:pill.trailingAnchor,constant:-20),progress.bottomAnchor.constraint(equalTo:pill.bottomAnchor),
            tools.leadingAnchor.constraint(equalTo:safe.leadingAnchor,constant:6),tools.trailingAnchor.constraint(equalTo:safe.trailingAnchor,constant:-6),
            anchor,tools.topAnchor.constraint(equalTo:pill.bottomAnchor,constant:4),tools.heightAnchor.constraint(equalToConstant:46),

            content.leadingAnchor.constraint(equalTo:safe.leadingAnchor),content.trailingAnchor.constraint(equalTo:safe.trailingAnchor),
            content.topAnchor.constraint(equalTo:safe.topAnchor),content.bottomAnchor.constraint(equalTo:glass.topAnchor)])
        let follow=pill.bottomAnchor.constraint(lessThanOrEqualTo:view.keyboardLayoutGuide.topAnchor,constant:-5)
        follow.priority=UILayoutPriority(999)
        follow.isActive=true
        let swipeLeft=UISwipeGestureRecognizer(target:self,action:#selector(swipe(_:)))
        swipeLeft.direction = .left
        let swipeRight=UISwipeGestureRecognizer(target:self,action:#selector(swipe(_:)))
        swipeRight.direction = .right
        pill.addGestureRecognizer(swipeLeft);pill.addGestureRecognizer(swipeRight)
        home.frame=content.bounds;home.autoresizingMask=[.flexibleWidth,.flexibleHeight]
        content.addSubview(home);home.backgroundColor = .systemBackground
        art.frame=home.bounds;art.autoresizingMask=[.flexibleWidth,.flexibleHeight]
        art.contentMode = .scaleAspectFill;art.clipsToBounds=true;art.layer.magnificationFilter = .nearest
        home.addSubview(art)
        let panel=UIStackView();stack(panel,vertical:true);panel.spacing=16;home.addSubview(panel)
        logo.textAlignment = .center;logo.font=UIFont.systemFont(ofSize:54,weight:.bold)
        let links=UIStackView();stack(links);links.distribution = .fillEqually
        for (title,url,icon) in [("GitHub","https://github.com/","chevron.left.forwardslash.chevron.right"),("YouTube","https://youtube.com/","play.rectangle.fill"),("Reddit","https://reddit.com/","bubble.left.and.bubble.right.fill")]{
            var config=UIButton.Configuration.tinted()
            config.title=title;config.image=UIImage(systemName:icon);config.imagePlacement = .top;config.imagePadding=8
            config.titleTextAttributesTransformer=UIConfigurationTextAttributesTransformer{attrs in var a=attrs;a.font=UIFont.systemFont(ofSize:13,weight:.medium);return a}
            config.background.backgroundColor = .secondarySystemBackground
            config.background.cornerRadius=18;config.cornerStyle = .fixed
            let b=UIButton(configuration:config)
            b.addAction(UIAction{[weak self] _ in self?.go(url)},for:.touchUpInside);links.addArrangedSubview(b)
        }
        [logo,links].forEach{panel.addArrangedSubview($0)}
        let fit=panel.widthAnchor.constraint(equalTo:home.widthAnchor,constant:-40);fit.priority = .defaultHigh
        NSLayoutConstraint.activate([panel.centerXAnchor.constraint(equalTo:home.centerXAnchor),panel.centerYAnchor.constraint(equalTo:home.centerYAnchor,constant:-16),
            panel.widthAnchor.constraint(lessThanOrEqualToConstant:530),fit,links.heightAnchor.constraint(equalToConstant:83)])
        appearance();show(0)
    }
    func appearance(){
        overrideUserInterfaceStyle=UIUserInterfaceStyle(rawValue:prefs.integer(forKey:"style")) ?? .unspecified
        view.tintColor=accent;progress.progressTintColor=accent;art.isHidden=lowMemory || prefs.bool(forKey:"plain")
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
        selected=i
        if let link=current.sleepingURL {
            current.sleepingURL=nil
            go(link.absoluteString)
            return
        }
        stateObservers.removeAll();observing=nil;progress.isHidden=true
        if let w=web{
            let changed:()->Void = { [weak self,weak w] in
                DispatchQueue.main.async{
                    guard let self=self,let w=w,self.web===w else{return}
                    self.updateField()
                    if !w.isLoading{self.progress.isHidden=true}
                }
            }
            stateObservers=[w.observe(\.url){_,_ in changed()},w.observe(\.canGoBack){_,_ in changed()},w.observe(\.canGoForward){_,_ in changed()},w.observe(\.isLoading){_,_ in changed()}]
            observing=w.observe(\.estimatedProgress,options:[.initial,.new]){[weak self] v,_ in
                DispatchQueue.main.async{[weak self] in
                    guard let self=self,v===self.web else{return}
                    self.progress.isHidden=v.estimatedProgress>=1 || v.estimatedProgress==0
                    self.progress.setProgress(Float(v.estimatedProgress),animated:v.estimatedProgress>0.15)
                }
            }
        }
        home.isHidden=web != nil || current.readingURL != nil
        if let r=current.reader, current.readingURL != nil {r.frame=content.bounds;r.autoresizingMask=[.flexibleWidth,.flexibleHeight];content.addSubview(r)}
        if let v=web {v.frame=content.bounds;v.autoresizingMask=[.flexibleWidth,.flexibleHeight];content.addSubview(v)}
        address.text=current.readingURL?.absoluteString ?? web?.url?.absoluteString ?? "";address.placeholder=current.reader != nil ? "Text only · HTTPS article URL" : current.isolated ? "Private search or URL" : "Search or enter a website"
        updateField();artwork();menus()
    }
    func go(_ s:String){
        guard let url=URL(string:s),["http","https"].contains(url.scheme?.lowercased() ?? "") else{return}
        if current.reader != nil {readArticle(url);return}
        if web==nil{
            let config=WKWebViewConfiguration();config.allowsInlineMediaPlayback=true;config.allowsPictureInPictureMediaPlayback=true
            config.preferences.isElementFullscreenEnabled=true
            if current.isolated {config.websiteDataStore = .nonPersistent()}
            let v=WKWebView(frame:content.bounds,configuration:config)
            attach(v)
        }
        view.endEditing(true);address.text=url.host;web?.load(URLRequest(url:url))
    }
    func webView(_ v:WKWebView,decidePolicyFor action:WKNavigationAction,decisionHandler:@escaping(WKNavigationActionPolicy)->Void){
        let scheme=action.request.url?.scheme?.lowercased() ?? ""
        if ["mailto","tel","sms"].contains(scheme),action.navigationType == .linkActivated,v===web,let link=action.request.url{
            decisionHandler(.cancel)
            if presentedViewController==nil {
                confirm("Open another app?",link.absoluteString,"Open"){UIApplication.shared.open(link)}
            }
            return
        }
        if action.shouldPerformDownload && ["http","https","blob","data"].contains(scheme){decisionHandler(.download);return}
        if action.targetFrame?.isMainFrame != false && !["http","https","about","blob"].contains(scheme){decisionHandler(.cancel);return}
        decisionHandler(.allow)
    }
    func webView(_ v:WKWebView,createWebViewWith configuration:WKWebViewConfiguration,for action:WKNavigationAction,windowFeatures:WKWindowFeatures)->WKWebView?{
        guard v===web,action.targetFrame==nil,pages.count<16 else{return nil}
        let child=WKWebView(frame:content.bounds,configuration:configuration)
        pages.append(Page(current.isolated))
        selected=pages.count-1
        attach(child)
        return child
    }
    func webView(_ v:WKWebView,didCommit navigation:WKNavigation!){if v===web {updateField()}}
    func webView(_ v:WKWebView,didFinish navigation:WKNavigation!){
        if v===web {updateField();snapshot()}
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
        if v===web && (error as NSError).code != NSURLErrorCancelled && presentedViewController==nil{updateField();notice("Page unavailable",error.localizedDescription)}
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
        let settings=UIMenu(title:"Settings",image:UIImage(systemName:"gearshape"),children:[style,engines,privacy,item("About v0id","info.circle"){$0.notice("v0id Alpine 0.7.0","Direct browsing · Rust + WebKit. Private tabs use temporary website data. No Tor routing.")}])
        var actions:[UIMenuElement]=[
            item("New tab","plus"){$0.newPage(false)},item("New private tab","lock"){$0.newPage(true)},
            item("New text-only tab","doc.plaintext"){$0.newReader()},
            item("Close tab","xmark"){$0.close($0.selected)},
            item("Bookmark this page","bookmark"){$0.saveMark()},item("Bookmarks","book"){$0.bookmarks()},
            item("History","clock"){b in
                guard let list=try? b.history(),!list.isEmpty else{b.notice("No history");return}
                let screen=Library(entries:list){[weak b] row in b?.go(row.site)}
                screen.loadViewIfNeeded();screen.title="History";b.present(UINavigationController(rootViewController:screen),animated:true)
            },
            item("Fill saved login","key"){$0.fill()},item("Import passwords (CSV)","square.and.arrow.down"){$0.pick(true)},
            item("Import bookmarks","books.vertical"){$0.pick(false)},
            item("Downloads","arrow.down.circle"){$0.downloads()},settings]
        if let w=web {
            actions.insert(item("Find on Page","magnifyingglass"){$0.web?.findInteraction?.presentFindNavigator(showingReplace:false)},at:4)
            let zoom=UIMenu(title:"Page Zoom",image:UIImage(systemName:"textformat.size"),children:[75,90,100,115,125,150,175,200].map{ percent -> UIAction in
                let a=item("\(percent)%","textformat.size"){$0.web?.pageZoom=CGFloat(percent)/100;$0.menus()}
                a.state=Int((w.pageZoom*100).rounded())==percent ? .on : .off
                return a
            })
            actions.insert(zoom,at:5)
        }
        if let link=current.readingURL?.absoluteString {
            actions.insert(item("Open full site","safari"){b in if b.pages.count<16{b.newPage(true);b.go(link)}else{b.notice("Close a tab first")}},at:4)
        }
        let saving=item("Low Memory Mode","leaf"){b in
            b.prefs.set(!b.lowMemory,forKey:"lowMemory")
            if b.lowMemory {for p in b.pages {p.snapshot=nil}}
            b.appearance()
        }
        saving.state=lowMemory ? .on : .off
        actions.insert(saving,at:3)
        if lowMemory {actions.insert(item("Sleep background tabs…","moon.zzz"){$0.sleepBackground()},at:4)}
        menuButton.menu=UIMenu(children:actions)
        tabButton.accessibilityLabel="Tabs, \(pages.count) open"
        tabButton.setImage(UIImage(systemName:current.isolated ? "lock.square.stack":"square.on.square"),for:.normal)
        tabButton.menu=UIMenu(children:pages.enumerated().map{i,page in
            let caption=page.sleepingURL?.host ?? page.readingURL?.host ?? page.engine?.title
            let a=item(caption ?? (page.reader == nil ? "New tab" : "Text only"),page.isolated ? "lock":"globe"){$0.show(i)}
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
        if let w=web,w.isLoading{w.stopLoading();progress.isHidden=true;updateField();return}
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

extension Browser {
    var displayedURL:URL? {current.readingURL ?? web?.url}
    func keyboardBar()->UIToolbar{
        let t=UIToolbar();t.sizeToFit()
        t.items=[UIBarButtonItem(barButtonSystemItem:.flexibleSpace,target:nil,action:nil),UIBarButtonItem(barButtonSystemItem:.done,target:self,action:#selector(endInput))]
        return t
    }
    @objc func endInput(){address.resignFirstResponder()}
    func textFieldDidBeginEditing(_ field:UITextField){
        field.textAlignment = .left
        field.text=displayedURL?.absoluteString ?? ""
        DispatchQueue.main.async{if field.isFirstResponder{field.selectAll(nil)}}
    }
    func textFieldDidEndEditing(_ field:UITextField){
        field.textAlignment = .center
        updateField()
    }
    func updateField(){
        if !address.isFirstResponder {
            let u=displayedURL
            address.text=(u?.scheme=="http" ? "http://" : "")+(u?.host ?? "")
        }
        let b=tools.arrangedSubviews.compactMap{$0 as? UIButton}
        if b.count>=3 {
            b[0].isEnabled=web?.canGoBack ?? false
            b[1].isEnabled=web?.canGoForward ?? false
            b[2].isEnabled=displayedURL?.host != nil
        }
        if let refresh=bar.arrangedSubviews.last as? UIButton {
            let loading=web?.isLoading == true
            refresh.isEnabled=loading || displayedURL != nil
            refresh.setImage(UIImage(systemName:loading ? "xmark":"arrow.clockwise"),for:.normal)
            refresh.accessibilityLabel=loading ? "Stop loading":"Reload"
        }
    }
    func sharePage(){
        guard let u=displayedURL,["https","http"].contains(u.scheme ?? "") else{return}
        let share=UIActivityViewController(activityItems:[u],applicationActivities:nil)
        share.popoverPresentationController?.sourceView=tools
        present(share,animated:true)
    }
    @objc func swipe(_ g:UISwipeGestureRecognizer){
        guard !address.isEditing else{return}
        let i=selected+(g.direction == .left ? 1 : -1)
        if pages.indices.contains(i){show(i)}else if i==pages.count{newPage(current.isolated)}
    }
    var lowMemory:Bool{prefs.bool(forKey:"lowMemory")}
    func sleepBackground(){
        guard activeTransfers.isEmpty else{notice("Wait for downloads to finish");return}
        let candidates=pages.filter{p in
            guard p !== current,!p.isolated,let w=p.engine,!w.isLoading,let u=w.url,u.scheme=="https",u.user==nil,u.password==nil else{return false}
            return true
        }
        guard !candidates.isEmpty else{notice("No eligible tabs","Only loaded background HTTPS tabs outside private browsing can sleep.");return}
        confirm("Sleep background tabs?","Only the URL will be kept. Forms and page history will be lost. Skip any tab playing media. The current tab stays open.","Choose tabs"){[weak self] in
            guard let self=self else{return}
            let sheet=UIAlertController(title:"Select a tab to sleep",message:"Reopen it from Tabs to reload.",preferredStyle:.actionSheet)
            for p in candidates {
                guard let w=p.engine,let url=w.url else{continue}
                sheet.addAction(UIAlertAction(title:(url.host ?? "Page")+" · "+(w.title ?? ""),style:.default){[weak self,weak w,weak p] _ in
                    guard let self=self,let p=p,let w=w,p !== self.current,p.engine===w,w.url==url,!w.isLoading,self.activeTransfers.isEmpty else{return}
                    w.requestMediaPlaybackState{[weak self,weak w,weak p] state in
                        guard let self=self,let p=p,let w=w,p !== self.current,p.engine===w,w.url==url,!w.isLoading,self.activeTransfers.isEmpty else{return}
                        guard state == .none || state == .paused else{self.notice("Media is active","Pause playback before sleeping this tab.");return}
                        p.sleepingURL=url;p.snapshot=nil
                        w.navigationDelegate=nil;w.uiDelegate=nil;p.engine=nil
                        self.menus()
                    }
                })
            }
            sheet.addAction(UIAlertAction(title:"Cancel",style:.cancel));self.anchor(sheet)
        }
    }
    func snapshot(){
        guard !lowMemory,!current.isolated,let w=web,w.bounds.width>0,w.bounds.height>0 else{return}
        let c=WKSnapshotConfiguration();c.snapshotWidth=112
        let url=w.url
        w.takeSnapshot(with:c){[weak self,weak p=current,weak w] image,_ in
            guard self?.lowMemory==false,let p=p,let w=w,p.engine===w,w.url==url else{return}
            p.snapshot=image
        }
    }
    override func didReceiveMemoryWarning(){
        super.didReceiveMemoryWarning()
        for p in pages{p.snapshot=nil}
    }
    func close(_ i:Int){
        guard pages.indices.contains(i) else{return}
        let active=current
        let p=pages[i]
        p.engine?.navigationDelegate=nil;p.engine?.uiDelegate=nil;p.engine?.stopLoading()
        p.fetch?.cancel()
        pages.remove(at:i)
        if pages.isEmpty{pages.append(Page(false))}
        show(pages.firstIndex{$0===active} ?? min(i,pages.count-1))
    }
    func overview(){
        view.endEditing(true)
        let grid=TabGrid(browser:self)
        let nav=UINavigationController(rootViewController:grid)
        nav.view.tintColor=accent
        nav.modalPresentationStyle = .pageSheet
        nav.sheetPresentationController?.prefersGrabberVisible=true
        present(nav,animated:true)
    }
    func attach(_ v:WKWebView){
        v.uiDelegate=self;v.navigationDelegate=self
        v.allowsBackForwardNavigationGestures=true
        v.allowsLinkPreview=true
        v.isFindInteractionEnabled=true
        current.engine=v;show(selected)
    }
    func webViewDidClose(_ webView:WKWebView){
        if let i=pages.firstIndex(where:{$0.engine===webView}){close(i)}
    }
    func webViewWebContentProcessDidTerminate(_ v:WKWebView){
        if v===web{confirm("Page interrupted","Reload the current page?","Reload"){v.reload()}}
    }
    func webView(_ v:WKWebView,didFail navigation:WKNavigation!,withError error:Error){
        if v===web{updateField();progress.isHidden=true
            if (error as NSError).code != NSURLErrorCancelled && presentedViewController==nil{notice("Page interrupted",error.localizedDescription)}
        }
    }
    func webView(_ v:WKWebView,requestMediaCapturePermissionFor origin:WKSecurityOrigin,initiatedByFrame frame:WKFrameInfo,type:WKMediaCaptureType,decisionHandler:@escaping(WKPermissionDecision)->Void){
        decisionHandler(v===web && origin.protocol=="https" ? .prompt : .deny)
    }
    func webView(_ v:WKWebView,runJavaScriptAlertPanelWithMessage message:String,initiatedByFrame frame:WKFrameInfo,completionHandler:@escaping()->Void){
        guard v===web,presentedViewController==nil else{completionHandler();return}
        let a=UIAlertController(title:frame.securityOrigin.host,message:String(message.prefix(2000)),preferredStyle:.alert)
        a.addAction(UIAlertAction(title:"OK",style:.default){_ in completionHandler()});present(a,animated:true)
    }
    func webView(_ v:WKWebView,runJavaScriptConfirmPanelWithMessage message:String,initiatedByFrame frame:WKFrameInfo,completionHandler:@escaping(Bool)->Void){
        guard v===web,presentedViewController==nil else{completionHandler(false);return}
        let a=UIAlertController(title:frame.securityOrigin.host,message:String(message.prefix(2000)),preferredStyle:.alert)
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel){_ in completionHandler(false)})
        a.addAction(UIAlertAction(title:"OK",style:.default){_ in completionHandler(true)});present(a,animated:true)
    }
    func webView(_ v:WKWebView,runJavaScriptTextInputPanelWithPrompt prompt:String,defaultText:String?,initiatedByFrame frame:WKFrameInfo,completionHandler:@escaping(String?)->Void){
        guard v===web,presentedViewController==nil else{completionHandler(nil);return}
        let a=UIAlertController(title:frame.securityOrigin.host,message:String(prompt.prefix(2000)),preferredStyle:.alert)
        a.addTextField{$0.text=defaultText}
        a.addAction(UIAlertAction(title:"Cancel",style:.cancel){_ in completionHandler(nil)})
        a.addAction(UIAlertAction(title:"OK",style:.default){[weak a] _ in completionHandler(a?.textFields?.first?.text ?? "")});present(a,animated:true)
    }
}

final class TabGrid:UICollectionViewController,UICollectionViewDelegateFlowLayout {
    weak var browser:Browser?
    init(browser:Browser){self.browser=browser;super.init(collectionViewLayout:UICollectionViewFlowLayout())}
    required init?(coder:NSCoder){fatalError()}
    override func viewDidLoad(){
        super.viewDidLoad()
        collectionView.backgroundColor = .systemGroupedBackground
        collectionView.contentInset=UIEdgeInsets(top:16,left:16,bottom:24,right:16)
        collectionView.register(UICollectionViewCell.self,forCellWithReuseIdentifier:"page")
        navigationItem.leftBarButtonItem=UIBarButtonItem(barButtonSystemItem:.add,target:self,action:#selector(newTab))
        navigationItem.rightBarButtonItem=UIBarButtonItem(barButtonSystemItem:.done,target:self,action:#selector(done))
        title="Tabs"
    }
    @objc func done(){dismiss(animated:true)}
    @objc func newTab(){dismiss(animated:true){[weak b=browser] in b?.newPage(false)}}
    override func collectionView(_ collectionView:UICollectionView,numberOfItemsInSection section:Int)->Int{browser?.pages.count ?? 0}
    func collectionView(_ collectionView:UICollectionView,layout collectionViewLayout:UICollectionViewLayout,sizeForItemAt indexPath:IndexPath)->CGSize{
        let n:CGFloat=collectionView.bounds.width>560 ? 3:2
        let w=floor((collectionView.bounds.width-32-12*(n-1))/n)
        return CGSize(width:w,height:w*1.25)
    }
    override func collectionView(_ collectionView:UICollectionView,cellForItemAt indexPath:IndexPath)->UICollectionViewCell{
        let cell=collectionView.dequeueReusableCell(withReuseIdentifier:"page",for:indexPath)
        guard let b=browser else{return cell}
        let p=b.pages[indexPath.item],v=cell.contentView
        v.subviews.forEach{$0.removeFromSuperview()}
        v.layer.cornerRadius=18;v.layer.cornerCurve = .continuous;v.clipsToBounds=true
        v.layer.borderColor=b.accent.cgColor;v.layer.borderWidth=b.current===p ? 2:0
        v.backgroundColor = .secondarySystemGroupedBackground
        let text=UILabel();text.font = .preferredFont(forTextStyle:.caption1)
        text.text=p.sleepingURL?.host ?? (p.reader != nil ? "Text only" : p.isolated ? "Private" : p.engine?.title ?? p.engine?.url?.host ?? "Start page")
        let close=UIButton(type:.system)
        close.setImage(UIImage(systemName:"xmark.circle.fill"),for:.normal);close.accessibilityLabel="Close tab"
        close.addAction(UIAction{[weak self,weak b,weak p] _ in
            guard let b=b,let i=b.pages.firstIndex(where:{$0===p}) else{return}
            b.close(i);self?.collectionView.reloadData()
        },for:.touchUpInside)
        let image=UIImageView(image:p.snapshot ?? UIImage(systemName:p.sleepingURL != nil ? "moon.zzz.fill" : p.reader != nil ? "doc.plaintext":p.isolated ? "lock.fill":"mountain.2.fill"))
        image.contentMode=p.snapshot==nil ? .center:.scaleAspectFill;image.clipsToBounds=true
        image.backgroundColor=b.accent.withAlphaComponent(0.10)
        for sub in [image,text,close] as [UIView]{sub.translatesAutoresizingMaskIntoConstraints=false;v.addSubview(sub)}
        NSLayoutConstraint.activate([
            close.topAnchor.constraint(equalTo:v.topAnchor),close.trailingAnchor.constraint(equalTo:v.trailingAnchor),close.widthAnchor.constraint(equalToConstant:44),close.heightAnchor.constraint(equalToConstant:44),
            text.leadingAnchor.constraint(equalTo:v.leadingAnchor,constant:12),text.trailingAnchor.constraint(equalTo:close.leadingAnchor),text.centerYAnchor.constraint(equalTo:close.centerYAnchor),
            image.topAnchor.constraint(equalTo:close.bottomAnchor),image.leadingAnchor.constraint(equalTo:v.leadingAnchor),image.trailingAnchor.constraint(equalTo:v.trailingAnchor),image.bottomAnchor.constraint(equalTo:v.bottomAnchor)])
        return cell
    }
    override func collectionView(_ collectionView:UICollectionView,didSelectItemAt indexPath:IndexPath){
        browser?.show(indexPath.item);dismiss(animated:true)
    }
}
