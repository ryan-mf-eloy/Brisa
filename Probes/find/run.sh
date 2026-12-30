sw_vers; sysctl -n hw.ncpu hw.memsize
echo "== spotlight"; mdutil -s / /System/Volumes/Data; sudo mdutil -i on / /System/Volumes/Data; mdutil -s /
mkdir -p ~/Documents/zebrafinch ~/.zebrahidden ~/Library/zebralib ~/Desktop
echo hi > ~/Documents/zebrafinch/zebrafinch-note.txt; echo hi > ~/Desktop/zebrafinch-desk.txt; echo hi > ~/Downloads/zebrafinch-down.txt
echo hi > ~/zebrafinch-home.txt; echo hi > ~/.zebrahidden/zebrafinch-hidden.txt; echo hi > ~/Library/zebralib/zebrafinch-lib.txt
echo hi > ~/Documents/zebrafinch/.zebrafinch-dot.txt; echo hi > "$HOME/Documents/zebrafinch/Zébrafinch Résumé.txt"
mkdir -p ~/Library/Caches/zebrafinch ~/Library/"Application Support"/zebrafinch; echo hi > ~/Library/"Application Support"/zebrafinch/zebrafinch-supp.txt
mkdir -p /tmp/zebrafinch; echo hi > /tmp/zebrafinch/zebrafinch-tmp.txt
mkdir -p ~/Documents/zebrafinch/node_modules/zebrafinch; echo hi > ~/Documents/zebrafinch/node_modules/zebrafinch/zebrafinch-node.js
for i in 1 2 3 4 5 6 7 8 9 10 11 12; do n=$(mdfind -name zebrafinch | wc -l); a=$(mdfind "kMDItemContentType == 'com.apple.application-bundle'" | wc -l); echo "$((i*10))s names $n apps $a"; [ $n -gt 4 ] && [ $a -gt 40 ] && break; sleep 10; done
mdfind -name zebrafinch
cat > /tmp/sfs.c <<'C'
#include <stdio.h>
#include <string.h>
#include <errno.h>
#include <stdlib.h>
#include <unistd.h>
#include <sys/attr.h>
#include <sys/param.h>
#include <sys/mount.h>
#include <sys/time.h>
#include <sys/fsgetpath.h>
struct pname { u_int32_t size; attrreference_t ref; char name[1024]; };
struct pref { u_int32_t size; attrreference_t ref; };
struct __attribute__((packed)) res { u_int32_t size; fsid_t fs; fsobj_id_t obj; };
static double now(void){struct timeval t;gettimeofday(&t,0);return t.tv_sec+t.tv_usec/1e6;}
int main(int c,char**v){
  const char*vol=v[1],*word=v[2]; int show=c>3?atoi(v[3]):20;
  struct fssearchblock b; struct attrlist r; static struct searchstate st; struct pname a; struct pref z; static char out[256*1024];
  memset(&b,0,sizeof b); memset(&r,0,sizeof r);
  b.searchattrs.bitmapcount=ATTR_BIT_MAP_COUNT; b.searchattrs.commonattr=ATTR_CMN_NAME;
  r.bitmapcount=ATTR_BIT_MAP_COUNT; r.commonattr=ATTR_CMN_FSID|ATTR_CMN_OBJID; b.returnattrs=&r;
  b.returnbuffer=out; b.returnbuffersize=sizeof out;
  strcpy(a.name,word); a.ref.attr_dataoffset=sizeof(attrreference_t); a.ref.attr_length=strlen(word)+1; a.size=sizeof(attrreference_t)+a.ref.attr_length;
  b.searchparams1=&a; b.sizeofsearchparams1=a.size+4; z.size=sizeof(attrreference_t); z.ref.attr_dataoffset=sizeof(attrreference_t); z.ref.attr_length=0; b.searchparams2=&z; b.sizeofsearchparams2=sizeof z;
  b.maxmatches=2000; b.timelimit.tv_sec=0; b.timelimit.tv_usec=100000;
  unsigned opt=SRCHFS_START|SRCHFS_MATCHFILES|SRCHFS_MATCHDIRS|SRCHFS_MATCHPARTIALNAMES; unsigned long m=0; int n=0,err,busy=0,calls=0; double t=now(),first=0,pt=0;
  do { err=searchfs(vol,&b,&m,0,opt,&st); if(err==-1)err=errno; calls++;
    if((err==0||err==EAGAIN)&&m>0){ char*p=out; for(unsigned long i=0;i<m;i++){ struct res*q=(void*)p; char path[4096]; double s=now();
        long k=fsgetpath(path,sizeof path,&q->fs,(uint64_t)q->obj.fid_objno|((uint64_t)q->obj.fid_generation<<32)); pt+=now()-s;
        if(!n)first=now()-t; if(n<show)printf("  %s\n",k<0?strerror(errno):path); n++; p+=q->size; } }
    if(err==EBUSY&&busy++<5){opt|=SRCHFS_START;continue;}
    opt&=~SRCHFS_START;
  } while(err==EAGAIN||err==EBUSY&&busy<5);
  printf("searchfs %s '%s': %d results, first %.2fs, all %.2fs (paths %.2fs), calls %d, end %s\n",vol,word,n,first,now()-t,pt,calls,err?strerror(err):"ok");
}
C
clang -O2 -w -o /tmp/sfs /tmp/sfs.c && for v in /System/Volumes/Data / ; do /tmp/sfs $v zebrafinch 30; done
/tmp/sfs /System/Volumes/Data a 0; /tmp/sfs /System/Volumes/Data Résumé 5; /tmp/sfs /System/Volumes/Data ZEBRAFINCH 3; /tmp/sfs /System/Volumes/Data .dmg 5; /tmp/sfs /System/Volumes/Data zebrafinch 0
cat > /tmp/spot.swift <<'S'
import Foundation
import CoreServices
setvbuf(stdout,nil,_IOLBF,0)
func t0()->Double{Date().timeIntervalSince1970}
func md(_ q:String,_ scope:[String]? = nil, limit:Int=0){
  let s=t0(); guard let m=MDQueryCreate(nil,q as CFString,nil,nil) else {print("bad query",q);return}
  if let scope{MDQuerySetSearchScope(m,scope as CFArray,0)}
  if limit>0{MDQuerySetMaxCount(m,limit)}
  MDQueryExecute(m,CFOptionFlags(kMDQuerySynchronous.rawValue)); let n=MDQueryGetResultCount(m); let e=t0()
  var paths=[String](); for i in 0..<min(n,4000){ let it=unsafeBitCast(MDQueryGetResultAtIndex(m,i),to:MDItem.self); if let p=MDItemCopyAttribute(it,kMDItemPath) as? String{paths.append(p)} }
  print(String(format:"MDQuery %@ -> %d in %.3fs, %d paths in %.3fs",q,n,e-s,paths.count,t0()-e)); for p in paths.prefix(14) where q.contains("zebra"){print("   ",p)}
}
md("kMDItemFSName == '*zebrafinch*'cd")
md("kMDItemFSName == '*resume*'cd")
md("kMDItemFSName == '*a*'cd")
md("kMDItemFSName == '*a*'cd",limit:1000)
md("kMDItemDisplayName == '*xcode*'cd && kMDItemContentTypeTree == 'com.apple.application'")
md("kMDItemFSName == '*xcode*'cd")
md("kMDItemFSName == '*.dmg'cd")
md("kMDItemFSName == '*zebrafinch*'cd",[NSHomeDirectory()])
md("kMDItemFSName == '*zebrafinch*'cd",["/System/Volumes/Data"])
md("kMDItemFSName == '*zebrafinch*'cd",[kMDQueryScopeComputer as String])
md("kMDItemFSName == 'zebra*'cdw")
S
swiftc -O -o /tmp/spot /tmp/spot.swift 2>&1 | grep error; /tmp/spot
echo "== app without permissions"
A=/tmp/Zebra.app; mkdir -p $A/Contents/MacOS; cat > $A/Contents/Info.plist <<P
<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>org.zebra.test</string><key>CFBundleExecutable</key><string>Zebra</string><key>CFBundlePackageType</key><string>APPL</string><key>LSUIElement</key><true/></dict></plist>
P
cat > /tmp/app.swift <<'S'
import Foundation
import CoreServices
let log=fopen("/tmp/zebra.log","w"); func say(_ s:String){fputs(s+"\n",log);fflush(log)}
let h=NSHomeDirectory(); var s=stat()
for p in ["Documents","Documents/zebrafinch","Documents/zebrafinch/zebrafinch-note.txt","Desktop/zebrafinch-desk.txt","Downloads/zebrafinch-down.txt","Library/Mail","Library/Safari","Library/Containers","Library/Containers/com.apple.Safari"]{say("lstat \(p): \(lstat(h+"/"+p,&s)==0 ? "ok" : String(cString:strerror(errno)))")}
for q in ["kMDItemFSName == '*zebrafinch*'cd","kMDItemContentTypeTree == 'com.apple.application'"]{
 let m=MDQueryCreate(nil,q as CFString,nil,nil)!; let t=Date(); MDQueryExecute(m,1); let n=MDQueryGetResultCount(m); say("MDQuery \(q) \(n) in \(Date().timeIntervalSince(t))")
 for i in 0..<min(n,12){ let it=unsafeBitCast(MDQueryGetResultAtIndex(m,i),to:MDItem.self); say("   "+((MDItemCopyAttribute(it,kMDItemPath) as? String) ?? "nil")) } }
let pr=Process(); pr.executableURL=URL(fileURLWithPath:"/tmp/sfs"); pr.arguments=["/System/Volumes/Data","zebrafinch","30"]; let pi=Pipe(); pr.standardOutput=pi; try! pr.run(); say(String(decoding:pi.fileHandleForReading.readDataToEndOfFile(),as:UTF8.self))
for p in ["Library/Safari","Library/Mail","Library/Containers/com.apple.Safari","Library/Containers","Documents"]{ say("opening \(p)"); let f=open(h+"/"+p,O_RDONLY|O_DIRECTORY); say("open \(p): \(f>=0 ? "ok" : String(cString:strerror(errno)))"); if f>=0{ let d=fdopendir(f); say("  readdir \(d != nil && readdir(d) != nil)") } }
say("end")
S
swiftc -O -o $A/Contents/MacOS/Zebra /tmp/app.swift 2>&1 | grep error; codesign -s - -f $A; open $A; sleep 25; cat /tmp/zebra.log; screencapture -x out/tcc.png; pkill Zebra
find ~ -maxdepth 6 | wc -l; df -i /System/Volumes/Data | tail -1
ls ~/Library; ls -lO@d ~/Library/Containers ~/Library/Preferences ~/Library/Caches; ls ~/Library/Containers | head -40; ls ~/Library/Preferences | head -60
exit_code=0
