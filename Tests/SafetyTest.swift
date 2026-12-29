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
 return bad } }
