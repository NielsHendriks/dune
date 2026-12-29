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
 let h=Pages.start(bookmarks:p,recent:p,engine:.google,isPrivate:false); if h.contains("<b><b>") {bad+=1;print("FAIL esc")}
 try! h.write(toFile:"/tmp/duin-start.html",atomically:true,encoding:.utf8)
 print(bad==0 ? "alles goed":"\(bad) fout") } }
