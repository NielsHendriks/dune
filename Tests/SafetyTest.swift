import Foundation
enum SafetyTest { static func run() -> Int { var bad=0
 func ok(_ n:String,_ c:Bool){ if !c {bad+=1;print("FOUT",n)} }
 for (h,w) in [("paypai.com","paypal.com"),("www.paypa1.com","paypal.com"),("rnicrosoft.com","microsoft.com"),("xn--pypal-4ve.com","paypal.com"),("xn--80ak6aa92e.com","apple.com"),("rabobank.nl.veilig-inloggen.ru","rabobank.nl"),("rabobnak.nl","rabobank.nl"),("rabobankk.nl","rabobank.nl"),("ing-beveiliging.nl","ing.nl"),("mijn-digid-verificatie.com","digid.nl"),("g00gle.com","google.com"),("postnl-pakket.info","postnl.nl"),("p0m-amsterdam.nl","pom-amsterdam.nl"),("lnstagram.com","instagram.com")] { let r=Safety.imitates(h,bookmarks:["www.pom-amsterdam.nl"]); ok("\(h) -> \(r ?? "nil")",r==w) }
 for h in ["www.paypal.com","mijn.ing.nl","rabobank.com","nu.nl","lng.nl","login.dpgmedia.nl","www.pom-amsterdam.nl","shop.app","bing.com","amazon.co.uk","google.nl","github.io","apple-store.nl","kiwi.com","localhost","192.168.1.1","applebee.com","telegraaf.nl","volkskrant.nl","outlook.office.com","pom.myshopify.com","accounts.google.com","marktplaats.be","klm.nl","xn--mnchen-3ya.de","telegram.me","coolbue.example.org","debora.mica-cms.com"] { let r=Safety.imitates(h,bookmarks:["pom-amsterdam.nl"]); if let r {ok("onterecht \(h) -> \(r)",false)} }
 ok("puny",Safety.unicode("xn--mnchen-3ya")=="münchen")
 for h in ["localhost","app.test","10.0.0.1","172.20.1.1","nas"] {ok("prive "+h,Safety.isPrivate(h))}; for h in ["nu.nl","8.8.8.8","172.40.1.1"] {ok("openbaar "+h,!Safety.isPrivate(h))}
 ok("https",Safety.secure(URL(string:"http://nu.nl/a?b=1")!)?.absoluteString=="https://nu.nl/a?b=1" && Safety.secure(URL(string:"http://nu.nl:8080/")!)==nil && Safety.secure(URL(string:"https://nu.nl")!)==nil)
 ok("truc",Safety.downloadRisk("factuur.pdf.dmg")!.contains("truc")); ok("dmg",Safety.downloadRisk("App.dmg") != nil); ok("pdf",Safety.downloadRisk("factuur 12.05.pdf")==nil); ok("zip",Safety.downloadRisk("foto.zip")==nil)
 ok("rtl",Safety.cleanName("foto\u{202E}gpj.command")=="fotogpj.command" && Safety.cleanName("../../.zshrc")=="-..-.zshrc" && Safety.cleanName("..")=="download")
 ok("versie",Safety.isNewer("1.10",than:"1.9") && !Safety.isNewer("2.0",than:"2") && !Safety.isNewer("1.2",than:"1.2.1"))
 ok("xml",Safety.offeredVersion("<?xml version=\"1.0\"?><gupdate protocol='2.0'><app appid=\"a\" status=\"ok\"><updatecheck codebase=\"https://x/y.crx\" status=\"ok\" version=\"4.9.99\"/></app></gupdate>")=="4.9.99" && Safety.offeredVersion("<gupdate><app><updatecheck status=\"noupdate\"/></app></gupdate>")==nil)
 let m=Safety.missingFeatures(Data("\u{FEFF}{\n// uitleg\n\"permissions\":[\"storage\",{\"x\":1},\"downloads\"],\"optional_permissions\":[\"proxy\"]}".utf8)); ok("vpn",m.essential.count==1 && m.optional==["downloads"])
 let q=Safety.missingFeatures(Data("{\"permissions\":[\"storage\",\"tabs\"]}".utf8)); ok("gewoon",q.essential.isEmpty && q.optional.isEmpty)
 var L=BookmarkLibrary(); ok("bm add",L.add(title:"A",url:"https://a.nl/") && !L.add(title:"A2",url:"https://a.nl/") && !L.add(title:"x",url:"javascript:alert(1)") && L.add(title:"B",url:"b.nl/x",folder:"Werk/POM"))
 ok("bm mappen",L.folders==["Werk","Werk/POM"] && L.pages[1].url=="https://b.nl/x"); ok("bm in zichzelf",L.relocate("Werk",to:"Werk/POM/Werk")==nil)
 ok("bm hernoem",L.relocate("Werk",to:"Kantoor")=="Kantoor" && L.pages[1].folder=="Kantoor/POM" && L.folders==["Kantoor","Kantoor/POM"])
 _ = L.createFolder("Werk/x",in:""); ok("bm slash",L.folders.last=="Werk∕x"); L.move(["https://b.nl/x"],to:"",before:"https://a.nl/"); ok("bm volgorde",L.pages.map{$0.title}==["B","A"] && L.pages[0].folder==nil)
 ok("bm edit",L.edit(url:"https://a.nl/",title:"A",newURL:"https://b.nl/x",folder:"") != nil && L.edit(url:"https://a.nl/",title:" Nieuw ",newURL:"c.nl",folder:"Kantoor")==nil && L.pages[1].title=="Nieuw")
 _ = L.add(title:"<Q> & \"x\"",url:"https://q.nl/?a=1&b=2",folder:"Kantoor/POM"); let back=BookmarkLibrary.parseHTML(L.html())!; var M=BookmarkLibrary(); let r=M.merge(back,into:"")
 ok("bm heen en terug",r.added==3 && Set(M.pages.map{"\($0.title)|\($0.url)|\($0.folder ?? "")"})==Set(L.pages.map{"\($0.title)|\($0.url)|\($0.folder ?? "")"}))
 let ch=BookmarkLibrary.parseChrome(Data(#"{"roots":{"bookmark_bar":{"children":[{"type":"url","name":"X","url":"https://x.nl/","date_added":"13380000000000000"},{"type":"folder","name":"Map/1","children":[{"type":"url","name":"JS","url":"javascript:1"},{"type":"url","name":"Y","url":"https://y.nl/"}]}]},"other":{"children":[{"type":"url","name":"Z","url":"https://x.nl/"}]}}}"#.utf8))!; let s=M.merge(ch,into:"Chrome"); ok("bm chrome",s.added==2 && s.double==1 && s.skipped==1 && M.pages.last!.folder=="Chrome/Map∕1")
 ok("bm verkeerd bestand",BookmarkLibrary.parseHTML("<html>hoi</html>")==nil && BookmarkLibrary.parseChrome(Data("{}".utf8))==nil); L.deleteFolder("Kantoor"); ok("bm map weg",L.pages.count==1 && L.folders==["Werk∕x"])
 ok("ipv6",Safety.isPrivate("::1") && Safety.isPrivate("fd00::1") && !Safety.isPrivate("2001:db8::1"))
 ok("zelfde site",Safety.sameOrigin(URL(string:"https://a.nl/x")!,URL(string:"https://A.nl/y")!) && !Safety.sameOrigin(URL(string:"https://a.nl")!,URL(string:"https://b.nl")!) && !Safety.sameOrigin(URL(string:"https://a.nl")!,URL(string:"https://a.nl:81")!))
 ok("poort",Address.shown("https://www.bank.nl:8081/x")=="bank.nl:8081" && Address.shown("https://www.bank.nl/x")=="bank.nl")
 ok("rechten",Safety.explain(["storage","tabs","iets"])==["zien welke tabbladen openstaan","overige technische rechten"] && Safety.explain(["storage"]).isEmpty)
 ok("risico nieuw",Safety.downloadRisk("x.webarchive") != nil && Safety.downloadRisk("x.shortcut") != nil)
 let now=Date(); func pg(_ t:String,_ u:String,_ d:Double)->SavedPage{SavedPage(title:t,url:u,date:now.addingTimeInterval(-d*86400))}
 let hs=[pg("Retouren overzicht","https://admin.shopify.com/store/pom/returns",1),pg("NOS Nieuws","https://nos.nl/",0),pg("Voetbal","https://nos.nl/sport",3),pg("Pomp kopen","https://tuin.nl/pomp",0)], bk=[pg("POM Amsterdam","https://www.pom-amsterdam.nl/",90)]
 let s1=Suggest.rank("pom",tabs:[],bookmarks:bk,history:hs,now:now); ok("sug bladwijzer eerst",s1.first?.value=="https://www.pom-amsterdam.nl/" && s1.first?.kind == .bookmark)
 ok("sug op titel",Suggest.rank("retouren",tabs:[],bookmarks:[],history:hs,now:now).first?.value=="https://admin.shopify.com/store/pom/returns")
 ok("sug twee woorden",Suggest.rank("nos sport",tabs:[],bookmarks:[],history:hs,now:now).map{$0.value}==["https://nos.nl/sport"])
 let s2=Suggest.rank("nos",tabs:[(number:7,title:"NOS Nieuws",url:"https://nos.nl/")],bookmarks:[],history:hs,now:now); ok("sug open tab wint, niet dubbel",s2.first?.kind == .tab(7) && s2.count==2)
 ok("sug leeg",Suggest.rank("  ",tabs:[],bookmarks:bk,history:hs).isEmpty && Suggest.rank("zzz",tabs:[],bookmarks:bk,history:hs).isEmpty)
 for t in ["weer haarlem","jurk","rok 2026"] { ok("vraag wel "+t,Suggest.mayAskEngine(t)) }
 for t in ["j","nos.nl","https://x.nl/a","ik@pom.nl","localhost:3000/x","Geh3im!wachtwoord","4917484589"] { ok("vraag niet "+t,!Suggest.mayAskEngine(t)) }
 for (h,w) in [("rabobank.com-login.nl","rabobank.nl"),("rabobank.nl-inloggen.com","rabobank.nl"),("www-rabobank.nl","rabobank.nl"),("mijnrabobank.nl","rabobank.nl"),("cjib-betalen.nl","cjib.nl"),("marktplaats-verificatie.nl","marktplaats.nl"),("netflix-login.com","netflix.com")] { let r=Safety.imitates(h); ok("nep \(h) -> \(r ?? "nil")",r==w) }
 for h in ["revolt.tv","mijn.host","mijnenergie.nl","shopify-partners.com","apple.stackexchange.com","google-analytics.com","www.mijnwoordenboek.nl","mijn.overheid.nl"] { let r=Safety.imitates(h); if let r {ok("onterecht \(h) -> \(r)",false)} }
 func adr(_ t:String)->String? { Address.resolve(t,engine:.google)?.absoluteString }
 ok("adres",adr("nu.nl.")=="https://nu.nl." && adr("[::1]:3000")=="http://[::1]:3000" && adr("nu.nl/zoek?q=een twee")=="https://nu.nl/zoek?q=een%20twee" && adr("/Users/niels/a b.html")=="file:///Users/niels/a%20b.html")
 ok("zoeken",adr("node.js")!.contains("google") && adr("README.md")!.contains("google") && adr("http://nu.nl is stuk")!.contains("google") && adr("nu.nl/index.html")=="https://nu.nl/index.html")
 ok("aanvullen met poort",Address.complete("loc",from:[SavedPage(title:"",url:"file:///x",date:now),SavedPage(title:"",url:"http://localhost:3000/",date:now)])=="localhost:3000")
 var N=BookmarkLibrary(); ok("bm zelfde adres",N.add(title:"a",url:"a.nl") && !N.add(title:"a",url:"https://A.nl/") && N.contains("https://a.nl/"))
 let rare=BookmarkLibrary.parseHTML("<!DOCTYPE NETSCAPE-Bookmark-file-1><DL><DT><A HREF=\"https://x.nl/\" ADD_DATE=\"nan\">é &amp; <b>x</b></A><DT><A HREF=\"https://y.nl/\" ADD_DATE=\"1e30\">y</a></DL>")!; ok("bm rare datum",rare.count==2 && rare.allSatisfy{$0.date==nil} && rare[0].title=="é & x")
 let big="<!DOCTYPE NETSCAPE-Bookmark-file-1><DL>"+(0..<10000).map{"<DT><A HREF=\"https://s\($0).nl/\" ICON=\"data:image/png;base64,\(String(repeating:"A",count:300))\">Café \($0)</A>\n"}.joined()+"</DL>"; let t0=Date(); let bb=BookmarkLibrary.parseHTML(big)!; ok("bm groot \(Date().timeIntervalSince(t0))",bb.count==10000 && Date().timeIntervalSince(t0)<8)
 ok("sug antwoord",Suggest.parse(Data(#"["jur",["jurk","jurken"],[],{}]"#.utf8))==["jurk","jurken"] && Suggest.parse(Data("<html>".utf8)).isEmpty)
 ok("sug adres",SearchEngine.google.suggestURL(for:"a&b c")!.absoluteString.hasSuffix("q=a%26b%20c") && SearchEngine.startpage.suggestURL(for:"a")==nil)
 return bad } }
