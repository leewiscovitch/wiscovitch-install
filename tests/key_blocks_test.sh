#!/usr/bin/env bash
# The blocks that fetch github.com/<user>.keys, run with a fake download: a full
# list, an empty one (an account without keys answers 200 and nothing) and a
# failed one. A machine's existing keys must survive the last two, with a message.
#
# Usage: tests/key_blocks_test.sh   (needs python3; the PowerShell half needs pwsh)
set -u
cd "$(dirname "$0")/.." || exit 1
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
fails=0
mkdir "$tmp/bin"
cat > "$tmp/bin/curl" <<'SH'
#!/bin/sh
case $FAKE in full) printf 'ssh-ed25519 NEW1\nssh-ed25519 NEW2\n' ;; empty) ;; down) exit 22 ;; esac
SH
chmod +x "$tmp/bin/curl"

block() {   # block FILE LANG TEXT: the first LANG code block of FILE that contains TEXT
    python3 -I - "$@" <<'PY'
import re, sys
text = open(sys.argv[1], encoding="utf-8").read()
for code in re.findall(r"^```%s\n(.*?)^```" % sys.argv[2], text, re.S | re.M):
    if sys.argv[3] in code:
        sys.exit(print(re.sub(r"\{\{\s*site\.github_user\s*\}\}", "someone", code)))
sys.exit(f"no block with {sys.argv[3]!r} in {sys.argv[1]}")
PY
}

expect() {   # expect NAME WANTED_KEYS FILE LOG FAKE
    local have
    have=$(tr -d '\r' < "$3" 2>/dev/null | grep . | paste -sd, -)
    if [ "$have" != "$2" ]; then echo "FAIL $1: keys are '$have', wanted '$2'"; fails=$((fails + 1))
    elif [ "$5" != full ] && ! grep -q 'No keys' "$4"; then echo "FAIL $1: no message"; fails=$((fails + 1))
    else echo "ok   $1"; fi
}

old='ssh-ed25519 OLD'
both="$old,ssh-ed25519 NEW1,ssh-ed25519 NEW2"
new='ssh-ed25519 NEW1,ssh-ed25519 NEW2'
for how in append replace; do
    if [ $how = append ]; then file=_includes/ssh-server.md; bash_text='authorized_keys'; ps_text='.keys'; full=$both
    else file=ssh.md; bash_text='> ~/.ssh/authorized_keys'; ps_text='.keys'; full=$new; fi
    block $file bash "$bash_text" > "$tmp/$how.sh" || fails=$((fails + 1))
    block $file powershell "$ps_text" > "$tmp/$how.block.ps1" || fails=$((fails + 1))
    for fake in full empty down; do
        want=$old; [ $fake = full ] && want=$full
        home=$tmp/$how-$fake; mkdir -p "$home/.ssh" "$home/ssh"
        echo "$old" | tee "$home/.ssh/authorized_keys" > "$home/ssh/administrators_authorized_keys"
        HOME=$home FAKE=$fake PATH="$tmp/bin:$PATH" bash "$tmp/$how.sh" > "$home/log" 2>&1
        expect "bash $how, list $fake" "$want" "$home/.ssh/authorized_keys" "$home/log" $fake
        command -v pwsh > /dev/null || { echo "skip pwsh $how, list $fake: no pwsh"; continue; }
        # Invoke-RestMethod throws on a failed download, which ends only that statement
        { cat <<'PS'
function Invoke-RestMethod { switch ($env:FAKE) { full { "ssh-ed25519 NEW1`nssh-ed25519 NEW2`n" } empty { '' } down { Write-Error 'download failed' } } }
function icacls.exe { }
PS
          cat "$tmp/$how.block.ps1"; } > "$home/run.ps1"
        ProgramData=$home FAKE=$fake pwsh -NoProfile -File "$home/run.ps1" > "$home/pslog" 2>&1
        expect "pwsh $how, list $fake" "$want" "$home/ssh/administrators_authorized_keys" "$home/pslog" $fake
    done
done
[ $fails -eq 0 ] && echo "all passed" || { echo "$fails failed"; exit 1; }
