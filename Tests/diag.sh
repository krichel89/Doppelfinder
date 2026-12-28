#!/bin/bash
D=/tmp/testserver
mkdir -p $D/m1 $D/m2 $D/m3
echo "== mount_smbfs"; mount_smbfs -N //tester:probe@127.0.0.1:4450/probe $D/m1; echo "rc $?"; ls $D/m1
echo "== mount_webdav"; mount_webdav http://127.0.0.1:8090/dav $D/m2 </dev/null; echo "rc $?"
cat > $D/d.swift <<'S'
import Foundation
import NetFS
func t(_ n: String,_ u: String,_ user: String?,_ pw: String?,_ o: [String:Any]?) {
  var pts: Unmanaged<CFArray>?
  let od = o.map { NSMutableDictionary(dictionary: $0) as CFMutableDictionary }
  let r = NetFSMountURLSync(URL(string:u)! as CFURL, nil, user as CFString?, pw as CFString?, od, nil, &pts)
  print("==",n, r, pts?.takeRetainedValue() as Any)
}
let s="smb://127.0.0.1:4450/probe", w="http://127.0.0.1:8090/dav"
for (n,u,uu) in [("smb",s,"smb://tester@127.0.0.1:4450/probe"),("dav",w,"http://tester@127.0.0.1:8090/dav")] {
 t(n+" NoUI",u,"tester","probe",["UIOption":"NoUI"])
 t(n+" NoUI, Benutzer in URL",uu,"tester","probe",["UIOption":"NoUI"])
 t(n+" ohne Optionen",u,"tester","probe",nil)
}
S
xcrun swiftc $D/d.swift -o $D/d && (perl -e 'alarm 120; exec @ARGV' $D/d)
mount | grep -E 'smb|dav'
tail -15 $D/smb.log $D/dav.log
log show --last 3m --style compact --predicate 'process CONTAINS "NetAuth" OR process == "d" OR eventMessage CONTAINS "smbfs"' | tail -40 | cut -c1-260
exit 0
