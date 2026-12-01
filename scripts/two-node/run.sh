#!/usr/bin/env bash
# Two headless WhisperBox nodes on the public logos.test network (delivery_module 0.4 + its RLN chain from Logos
# Official): A creates a form, B imports it from A's share link and answers, A must decrypt the answer.
#   CORE_LGX (whisperbox_core .lgx), OFFICIAL (dir with the official delivery 0.4 + rln_* + libp2p .lgx files)
set -euo pipefail
R=${RUN:-/tmp/wb-two-node}; LOGOSCTL=${LOGOSCTL:-$HOME/opt-0.3.1/logosctl-x86_64.AppImage}
O=${OFFICIAL:?}; CORE=${CORE_LGX:?}
ctl() { local s=$1; shift; HOME=$R/$s/home WHISPERBOX_CORE_DATA=$R/$s/home/.whisperbox-core LOGOSCTL_CONFIG_DIR=$R/$s/cfg QT_QPA_PLATFORM=offscreen timeout 120 "$LOGOSCTL" "$@"; }
res() { python3 -c 'import json,sys; v=json.loads(sys.stdin.read().strip().splitlines()[-1]).get("result"); print(v if isinstance(v,str) else json.dumps(v))'; }
for s in a b; do [ -d $R/$s/cfg ] && ctl $s daemon stop >/dev/null 2>&1 || true; done
rm -rf $R; for s in a b; do
  mkdir -p $R/$s/home/.whisperbox-core $R/$s/cfg
  ctl $s daemon start --detach >/dev/null
  for x in $O/rln_lez_module-*.lgx $O/membership_allocation_client_module-*.lgx $O/rln_module-*.lgx $O/libp2p_module-*.lgx $O/delivery_module-0.4*.lgx "$CORE"; do ctl $s install "$x" -y >/dev/null; done
  ctl $s module load whisperbox_core >/dev/null
done
echo "waiting for both nodes to connect…"
for i in $(seq 1 60); do
  a=$(ctl a call whisperbox_core status | res | python3 -c "import json,sys; v=json.load(sys.stdin); print(v.get('status') or v.get('transport',''))" 2>/dev/null || true)
  b=$(ctl b call whisperbox_core status | res | python3 -c "import json,sys; v=json.load(sys.stdin); print(v.get('status') or v.get('transport',''))" 2>/dev/null || true)
  echo "  $((i*5))s A: $a | B: $b"
  case "$a$b" in *Connected*Connected*) break;; esac; sleep 5
done
form=$(ctl a call whisperbox_core createForm 'str:{"title":"Delivery 0.4 check","questions":[{"id":"q1","type":"radioButtons","text":"Lunch?","required":true,"options":["Sushi","Tacos"]}]}' | res)
fid=$(ctl a call whisperbox_core snapshot | res | python3 -c "import json,sys; print(next(iter(json.load(sys.stdin)['state']['forms'])))"); echo "form: $fid"
link=$(ctl a call whisperbox_core shareUri "str:$fid" | res | python3 -c "import json,sys; v=sys.stdin.read().strip(); 
try: d=json.loads(v); print(d.get('uri') or d.get('link') or d.get('url') or v)
except Exception: print(v)"); echo "link: ${link:0:80}…"
ctl b call whisperbox_core importForm "str:$link" | res | head -c 200; echo
for i in $(seq 1 24); do
  r=$(ctl b call whisperbox_core submitResponse "str:$fid" 'str:[{"questionId":"q1","value":1}]' | res); echo "$r" | grep -q '"ok":true' && break; sleep 5   # option index
done; echo "submit: ${r:0:160}"
for i in $(seq 1 60); do
  got=$(ctl a call whisperbox_core getDecryptedResponses "str:$fid" | res)
  n=$(echo "$got" | python3 -c "import json,sys; v=json.load(sys.stdin); r=v.get('responses', v if isinstance(v,list) else []); print(len(r))" 2>/dev/null || echo 0)
  [ "${n:-0}" -ge 1 ] && { echo "A decrypted $n response(s) after $((i*5)) s: ${got:0:200}"; exit 0; }; sleep 5
done
echo "no response arrived at A"; exit 1
