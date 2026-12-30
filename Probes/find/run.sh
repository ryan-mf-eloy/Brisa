mdutil -s /
mkdir -p ~/Documents/zebrafinch/.git ~/.zebrahidden/deep ~/Pictures/zebra ~/Movies/zebra ~/Music/zebra ~/Library/Containers/org.zebra.box/Data ~/Library/"Group Containers"/ABC.org.zebra ~/Library/Preferences ~/Library/WebKit/org.zebra.box ~/Library/HTTPStorages/org.zebra.box
echo hi > ~/Documents/zebrafinch/zebrafinch-note.txt; echo hi > "$HOME/Documents/zebrafinch/Zébrafinch Résumé.txt"; echo hi > ~/Library/Containers/org.zebra.box/Data/x.txt; ln -s ~/Documents ~/zebrafinch-link; defaults write org.zebra.box a 1
cat > /tmp/walk.c <<'C'
#include <stdio.h>
#include <dirent.h>
#include <string.h>
#include <fcntl.h>
#include <unistd.h>
#include <sys/time.h>
static long n,d,hit; static double now(void){struct timeval t;gettimeofday(&t,0);return t.tv_sec+t.tv_usec/1e6;}
static void go(int fd){DIR*s=fdopendir(fd);if(!s){close(fd);return;}d++;struct dirent*e;while((e=readdir(s))){if(!strcmp(e->d_name,".")||!strcmp(e->d_name,".."))continue;n++;if(strcasestr(e->d_name,"zebra"))hit++;if(e->d_type==DT_DIR){int c=openat(fd,e->d_name,O_RDONLY|O_DIRECTORY|O_NOFOLLOW);if(c>=0)go(c);}}closedir(s);}
int main(int c,char**v){for(int i=1;i<c;i++){n=d=hit=0;double t=now();int f=open(v[i],O_RDONLY|O_DIRECTORY);if(f<0){printf("%s closed\n",v[i]);continue;}go(f);printf("walk %s: %ld items %ld folders %ld hits in %.2fs\n",v[i],n,d,hit,now()-t);}}
C
clang -O2 -w -o /tmp/walk /tmp/walk.c && /tmp/walk ~ ~/Library ~/Library/Caches /usr/local /opt /Library /private/tmp /Applications ~
cat > /tmp/spot.swift <<'S'
import Foundation
import CoreServices
setvbuf(stdout,nil,_IOLBF,0)
let attrs=[kMDItemPath,kMDItemLastUsedDate,kMDItemFSSize,kMDItemDisplayName,kMDItemContentType,kMDItemFSContentChangeDate,"kMDItemPhysicalSize" as CFString,"kMDItemFSInvisible" as CFString] as CFArray
func md(_ q:String, limit:Int=0, list:Bool=true, sort:[CFString]? = nil, show:Int=0, scope:[String]?=nil){
  let s=Date(); guard let m=MDQueryCreate(nil,q as CFString,list ? attrs : nil,sort as CFArray?) else {print("bad query",q);return}
  if let scope{MDQuerySetSearchScope(m,scope as CFArray,0)}
  if limit>0{MDQuerySetMaxCount(m,limit)}
  if let sort{_=MDQuerySetSortOptionFlagsForAttribute(m,sort[0],1)}
  let ok=MDQueryExecute(m,CFOptionFlags(kMDQuerySynchronous.rawValue)); let n=MDQueryGetResultCount(m); let e=Date()
  var k=0; for i in 0..<n{ func v(_ a:CFString)->Any?{ guard let p=MDQueryGetAttributeValueOfResultAtIndex(m,a,i) else {return nil}; return unsafeBitCast(p,to:CFTypeRef.self)}
    let p: String? = list ? v(kMDItemPath) as? String : MDItemCopyAttribute(unsafeBitCast(MDQueryGetResultAtIndex(m,i),to:MDItem.self),kMDItemPath) as? String
    if p != nil{k+=1}; if i<show{print("   ",p ?? "nil", list ? [v(kMDItemLastUsedDate),v(kMDItemFSSize),v(kMDItemDisplayName),v(kMDItemContentType),v("kMDItemPhysicalSize" as CFString)].map{$0.map{"\($0)"} ?? "-"} : [])} }
  print(String(format:"%@ limit %d list %d sort %@ -> ok %d %d in %.3fs, %d paths in %.3fs",q,limit,list ? 1:0,sort == nil ? "no":"\(sort![0])",ok ? 1:0,n,e.timeIntervalSince(s),k,Date().timeIntervalSince(e)))
}
md("kMDItemContentTypeTree == 'com.apple.application'",show:5); md("kMDItemContentTypeTree == 'com.apple.application'",list:false)
md("(kMDItemFSName == '*safari*'cd || kMDItemDisplayName == '*safari*'cd) && kMDItemContentTypeTree == 'com.apple.application'",show:4)
md("kMDItemFSName == '*a*'cd",limit:2000); md("kMDItemFSName == '*a*'cd",limit:2000,list:false); md("kMDItemFSName == 'a*'cdw",limit:2000); md("kMDItemFSName == '*a*'cd",limit:2000,sort:[kMDItemLastUsedDate],show:3)
md("kMDItemFSSize > 500000000",limit:2000,show:4); md("kMDItemFSSize > 500000000",limit:20,sort:[kMDItemFSSize],show:4)
md("kMDItemContentTypeTree == 'public.movie'",limit:2000); md("kMDItemContentTypeTree == 'public.image'",limit:2000); md("kMDItemContentTypeTree == 'public.folder'",limit:2000)
for i in 0..<14{ let m=MDQueryCreate(nil,"kMDItemFSName == '*zebrafinch*'cd" as CFString,nil,nil)!; MDQueryExecute(m,1); let n=MDQueryGetResultCount(m); if n>=3{print("indexed after \(i*8)s: \(n)");break}; sleep(8)}
md("kMDItemFSName == '*zebrafinch*'cd",show:12); md("kMDItemFSName == '*zebrafinch*'cd && kMDItemFSName == '*resume*'cd",show:3); md("kMDItemFSName == '*xcode*'cd",limit:2000); md("kMDItemFSName == '*zebra*'cd",show:3,scope:[NSHomeDirectory()+"/Documents"])
md("kMDItemFSName == 'plist*'cdw",limit:2000); md("kMDItemFSName == '*it\\'s \\\"x\\\\*'cd")
S
swiftc -O -o /tmp/spot /tmp/spot.swift 2>&1 | grep error; /tmp/spot
echo "== app without permissions"
A=/tmp/Zebra.app; mkdir -p $A/Contents/MacOS; cat > $A/Contents/Info.plist <<P
<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>org.zebra.test</string><key>CFBundleExecutable</key><string>Zebra</string><key>CFBundlePackageType</key><string>APPL</string><key>LSUIElement</key><true/></dict></plist>
P
cat > /tmp/app.swift <<'S'
import Foundation
let log=fopen("/tmp/zebra.log","w"); func say(_ s:String){fputs(s+"\n",log);fflush(log)}
let h=NSHomeDirectory()
func timed(_ name:String,_ work:@escaping @Sendable()->String){ let g=DispatchSemaphore(value:0); let t=Date(); DispatchQueue.global().async{ let r=work(); say("\(name): \(r) after \(String(format:"%.2f",Date().timeIntervalSince(t)))"); g.signal() }; if g.wait(timeout:.now()+3) == .timedOut{say("\(name): ASKS")} }
func op(_ p:String,_ f:Int32)->String{ let d=open(h+"/"+p,f); if d<0{return String(cString:strerror(errno))}; close(d); return "ok"}
for p in ["Documents","Library/Containers/org.zebra.box","Library/Safari"]{
 timed("access \(p)"){ access(h+"/"+p,W_OK|X_OK)==0 ? "ok":"no"}
 timed("evtonly \(p)"){op(p,O_EVTONLY)}
 timed("search \(p)"){op(p,0x40000000|O_DIRECTORY)}
 timed("lstat inside \(p)"){var s=stat(); return lstat(h+"/"+p+"/zebrafinch/.git",&s)==0 ? "ok":String(cString:strerror(errno))}
 timed("isPackage \(p)"){ "\((try? URL(fileURLWithPath:h+"/"+p).resourceValues(forKeys:[.isPackageKey,.isUbiquitousItemKey]).isPackage) as Any)"}
}
for p in ["Library/Safari","Library/Containers","Library/Group Containers","Library/Containers/org.zebra.box","Library/Group Containers/ABC.org.zebra","Library/WebKit/org.zebra.box","Library/HTTPStorages/org.zebra.box","Library/Mobile Documents","Library/CloudStorage","Library/Preferences","Library/Application Support/com.apple.TCC","Pictures","Movies","Music","Desktop","Downloads","Documents",".Trash"]{
 timed("list \(p)"){ do{ return "\(try FileManager.default.contentsOfDirectory(atPath:h+"/"+p).count) items"}catch{return "\((error as NSError).userInfo[NSUnderlyingErrorKey] ?? error)"} } }
say("end")
S
swiftc -O -o $A/Contents/MacOS/Zebra /tmp/app.swift 2>&1 | grep error; codesign -s - -f $A; open $A; sleep 45; cat /tmp/zebra.log; screencapture -x out/tcc.png; pkill Zebra
echo "== spotlight off"; sudo mdutil -i off / >/dev/null; mdutil -s /; /tmp/spot 2>&1 | head -12; ls -l /Applications | grep Safari; mdls -name kMDItemLastUsedDate -name kMDItemDisplayName /Applications/Safari.app
true
