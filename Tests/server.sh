#!/bin/bash
# Startet auf der Build-Maschine einen SMB- und einen WebDAV-Server zum Testen.
set -euo pipefail
D=/tmp/testserver
mkdir -p "$D/probe/Unterordner"
echo "vom Server" | tee "$D/probe/probe.txt" > "$D/probe/Unterordner/probe.txt"
python3 -m venv "$D/venv"
"$D/venv/bin/pip" -q install impacket wsgidav cheroot
cat > "$D/dav.yaml" <<Y
host: 127.0.0.1
port: 8090
provider_mapping:
  "/dav": "$D/probe"
simple_dc:
  user_mapping:
    "*":
      tester: {password: probe}
Y
nohup "$D/venv/bin/wsgidav" --config "$D/dav.yaml" > "$D/dav.log" 2>&1 &
nohup "$D/venv/bin/python" "$(ls "$D"/venv/bin/smbserver.py)" -smb2support -ip 127.0.0.1 -port 4450 \
  -username tester -password probe probe "$D/probe" > "$D/smb.log" 2>&1 &
sleep 5
nc -z 127.0.0.1 4450 && nc -z 127.0.0.1 8090 && echo "Testserver laufen"
