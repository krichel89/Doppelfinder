#!/bin/bash
D=/tmp/testserver
cat > $D/d.swift <<'S'
import Foundation
import NetFS
setvbuf(stdout,nil,_IONBF,0)
let a=CommandLine.arguments  // sync|async url user|- noui|softui|nil
let u=URL(string:a[2])! as CFURL
let user: CFString? = a[3]=="-" ? nil : a[3] as CFString
let pw: CFString? = a[3]=="-" ? nil : "probe" as CFString
var o: CFMutableDictionary?
switch a[4] { case "noui": o=NSMutableDictionary(dictionary:["UIOption":"NoUI"]) as CFMutableDictionary
case "empty": o=NSMutableDictionary() as CFMutableDictionary
default: o=nil }
if a[1]=="sync" { var pts: Unmanaged<CFArray>?
  let r=NetFSMountURLSync(u,nil,user,pw,o,nil,&pts); print("->",r,pts?.takeRetainedValue() as Any)
} else {
  let r=NetFSMountURLAsync(u,nil,user,pw,o,nil,nil,DispatchQueue.main){ s,_,p in print("-> block",s,p as Any); exit(0) }
  print("-> start",r); RunLoop.main.run(until: Date().addingTimeInterval(15)); print("-> keine Antwort") }
S
xcrun swiftc $D/d.swift -o $D/d 2>/dev/null
for x in "sync smb://127.0.0.1:4450/probe tester noui" "sync smb://tester@127.0.0.1:4450/probe tester noui" "async smb://127.0.0.1:4450/probe tester noui" "async smb://tester@127.0.0.1:4450/probe tester noui" "async smb://127.0.0.1:4450/probe tester empty" "async smb://tester@127.0.0.1:4450/probe tester nil" "sync http://127.0.0.1:8090/dav tester noui" "async http://127.0.0.1:8090/dav tester noui" "async http://127.0.0.1:8090/dav tester empty"; do
 echo "== $x"; perl -e 'alarm 20; exec @ARGV' $D/d $x; mount | grep -E 'smbfs|webdav'; umount -f /Volumes/probe /Volumes/dav 2>/dev/null
done
exit 0
