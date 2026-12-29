import Foundation
@main struct T { static func main() {
 var bad = 0
 func eq(_ i:String,_ e:String?){ let r=Address.resolve(i,engine:.google)?.absoluteString; if r != e {bad+=1; print("FAIL",i,r ?? "nil",e ?? "nil")} }
 let g="https://www.google.com/search?q="
 eq("",nil); eq("nu.nl","https://nu.nl"); eq(" pom-amsterdam.nl/collections/new?x=1 ","https://pom-amsterdam.nl/collections/new?x=1")
 eq("localhost:3000","http://localhost:3000"); eq("shop.test","http://shop.test"); eq("192.168.1.1/admin","http://192.168.1.1/admin")
 eq("rok & blouse",g+"rok%20%26%20blouse"); eq("3.14",g+"3.14"); eq("weer",g+"weer"); eq("c++",g+"c%2B%2B")
 eq("site.nl:abc",g+"site.nl%3Aabc"); eq("javascript:alert(1)",g+"javascript%3Aalert%281%29"); eq("HTTPS://nu.nl","HTTPS://nu.nl")
 eq("http://nu.nl/a b","http://nu.nl/a%20b"); eq("wat is nu.nl",g+"wat%20is%20nu.nl"); eq("a..nl",g+"a..nl")
 let p=[SavedPage(title:"<b>\"x",url:"https://www.pom-amsterdam.nl/x",date:Date())]
 for (a,b) in [("pom","pom-amsterdam.nl"),("www.p","www.pom-amsterdam.nl"),("x y",nil),("p",nil),("pom-amsterdam.nl",nil)] as [(String,String?)] { if Address.complete(a,from:p) != b {bad+=1;print("FAIL compl",a)} }
 let h=Pages.start(bookmarks:p,recent:p,isPrivate:false); if h.contains("<b><b>") {bad+=1;print("FAIL esc")}
 func ok(_ n:String,_ c:Bool){ if !c {bad+=1;print("FAIL",n)} }
 let page=URL(string:"https://site.nl/a/b")!
 let links=[IconLink(href:"/16.png",rel:"icon",sizes:"16x16",type:""),IconLink(href:"mask.svg",rel:"mask-icon",sizes:"",type:""),IconLink(href:"https://cdn.nl/64.png",rel:"shortcut icon",sizes:"64x64",type:"image/png"),IconLink(href:"/a.png",rel:"apple-touch-icon",sizes:"180x180",type:"")]
 let c=Favicon.candidates(links:links,page:page).map{$0.absoluteString}
 ok("icoon volgorde",Array(c.prefix(4))==["https://cdn.nl/64.png","https://site.nl/a.png","https://site.nl/16.png","https://site.nl/favicon.ico"] && !c.contains{$0.contains("mask")})
 ok("zonder links",Favicon.candidates(links:[],page:page).first?.absoluteString=="https://site.nl/favicon.ico")
 ok("html is geen icoon",!Favicon.looksLikeImage(Data("<!doctype html><html><svg></svg>".utf8)))
 ok("svg",Favicon.looksLikeImage(Data("<?xml version='1.0'?><svg xmlns=''>".utf8))); ok("ico",Favicon.looksLikeImage(Data([0,0,1,0,1,0,16,16])))
 let id="eimadpbcbfnmbkopoojfekhnkhdbieeh"
 ok("chrome id",ExtensionPackage.chromeID("https://chromewebstore.google.com/detail/dark-reader/\(id)?hl=nl")==id && ExtensionPackage.chromeID("https://nu.nl/abc")==nil)
 let z:[UInt8]=[0x50,0x4B,3,4,9,9]
 ok("crx3",ExtensionPackage.zip(from:Data(Array("Cr24".utf8)+[3,0,0,0,5,0,0,0]+[1,2,3,4,5]+z))==Data(z)); ok("zip",ExtensionPackage.zip(from:Data(z))==Data(z)); ok("troep",ExtensionPackage.zip(from:Data("<html>niet gevonden</html>".utf8))==nil)
 var f=FilterCompiler(); f.add("||ads.nl^\n##.ad\nnu.nl##.x\nnu.nl#@#.ad\n@@||goed.nl^$document\n/regex/\ngoogle.*##.y\n||a.nl/b$script,domain=x.nl|y.nl")
 let l=f.lists(); ok("lijsten",l.map{$0.name}==["netwerk-0","algemeen-0","per-site-0"] && f.skipped==2 && l[1].json.contains("unless-domain\":[\"*nu.nl\"]"))
 for x in l { ok("json "+x.name,(try? JSONSerialization.jsonObject(with:Data(x.json.utf8))) != nil) }
 bad += SafetyTest.run()
 print(bad==0 ? "alles goed":"\(bad) fout") } }
