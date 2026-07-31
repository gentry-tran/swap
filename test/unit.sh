#!/usr/bin/env bash
# Per-command unit tests for swap. Exercises every command + its error paths.
source "$(cd "$(dirname "$0")" && pwd)/lib.sh"
init_sandbox

echo "## help / usage / dispatch"
run - help
t_rc "help rc0" 0;            t_has "help shows commands" "Commands:"
run - --help;                t_has "--help alias" "Commands:"
run - boguscmd
t_rc "unknown cmd rc1" 1;     t_has "unknown cmd message" "Unknown command"

echo "## add"
fresh
run - add work --email w@example.com --browser Chrome
t_rc "add rc0" 0;             t_has "add confirms" "Added account 'work'"
t_eq "add stores email"   "$(acct_field work email)"   "w@example.com"
t_eq "add stores browser" "$(acct_field work browser)" "Chrome"
run - add nobrow --email n@example.com
t_eq "add default browser" "$(acct_field nobrow browser)" "default"
run - add --email noNameOnly@example.com
t_rc "add without name rc1" 1; t_has "add name usage" "Usage:"
fresh
run - add work
t_rc "add without email rc1" 1; t_has "add email usage" "Usage:"

echo "## list"
fresh
run - list
t_has "empty list message" "No accounts configured"
run - add work --email w@example.com >/dev/null
run - add "e@example.com" --email "e@example.com" >/dev/null   # name == email
run - list
t_has "list shows name(email)" "work (w@example.com)"
t_count "list email shown once when name==email" "$OUT" "e@example.com" 1
t_hasnot "list no double email" "e@example.com (e@example.com)"

echo "## login"
fresh
run - add work --email w@example.com --browser default >/dev/null
run - login work
t_rc "login rc0" 0
t_file "login wrote keychain"  "$SWAP_VAULT/work.keychain"
t_filehas "login cached blob"  "$SWAP_VAULT/work.keychain" "fake-w@example.com"
t_eq "login set active" "$(cat "$SWAP_VAULT/.active")" "work"
run - add brow --email b@example.com --browser Safari >/dev/null
run - login brow
t_rc "login w/ named browser rc0" 0
t_filehas "login(browser) cached" "$SWAP_VAULT/brow.keychain" "fake-b@example.com"
run - login ghost
t_rc "login unknown rc1" 1;   t_has "login unknown msg" "not found"

echo "## save"
fresh
run - add work --email w@example.com >/dev/null
# put a live credential in the (fake) keychain slot, then snapshot it
SWAP_VAULT="$SWAP_VAULT" "$SWAP" login work >/dev/null   # populates slot+vault
rm -f "$SWAP_VAULT/work.keychain"                        # drop cache, keep live slot
run - save work
t_rc "save rc0" 0
t_file "save rewrote keychain" "$SWAP_VAULT/work.keychain"
t_filehas "save snapshot content" "$SWAP_VAULT/work.keychain" "fake-w@example.com"
fresh
run - add empty --email e@example.com >/dev/null   # no live slot
run - save empty
t_nofile "save with no live cred makes no file" "$SWAP_VAULT/empty.keychain"
t_has "save with no live cred warns" "No credentials found"
run - save ghost
t_rc "save unknown rc1" 1

echo "## use / restore"
fresh
run - add work --email w@example.com >/dev/null
run - login work >/dev/null
printf '' > "$FAKE_KC"           # clear keychain slot
run - use work
t_rc "use rc0" 0
t_eq "use set active" "$(cat "$SWAP_VAULT/.active")" "work"
t_eq "use restored slot == vault blob" "$(cat "$FAKE_KC")" "$(cat "$SWAP_VAULT/work.keychain")"
t_eq "use keys keychain by macOS user (not email)" "$(cat "$FAKE_KC.acct")" "${USER:-$(id -un)}"
run - add nocred --email nc@example.com >/dev/null
run - use nocred
t_rc "use without saved creds rc1" 1; t_has "use no-creds msg" "No saved credentials"
run - use ghost
t_rc "use unknown rc1" 1

echo "## which"
fresh
run - which
t_eq "which none" "$OUT" "none"
run - add work --email w@example.com >/dev/null
run - login work >/dev/null
run - which
t_eq "which name!=email shows email(name)" "$OUT" "w@example.com (work)"
run - add "self@example.com" --email "self@example.com" >/dev/null
run - login "self@example.com" >/dev/null
run - which
t_eq "which name==email shows email only" "$OUT" "self@example.com"

echo "## remove"
fresh
run - add work --email w@example.com >/dev/null
run - login work >/dev/null
t_file "pre-remove keychain exists" "$SWAP_VAULT/work.keychain"
run - remove work
t_rc "remove rc0" 0;          t_has "remove confirms" "Removed account 'work'"
t_eq "remove cleared registry" "$(acct_field work email)" ""
t_nofile "remove deleted keychain" "$SWAP_VAULT/work.keychain"
run - remove ghost
t_rc "remove nonexistent rc0 (idempotent)" 0

echo "## swap (interactive)"
# --- empty vault bootstraps via claude auth login (no hand-entered account) ---
fresh
run '\n' swap                     # Enter = default browser, then native sign-in
t_rc "swap bootstrap rc0" 0
t_has "swap bootstrap signs in" "Signed in and saved"
t_eq "swap bootstrap registered account" "$(acct_field bootstrap@example.com email)" "bootstrap@example.com"
t_eq "swap bootstrap active" "$(cat "$SWAP_VAULT/.active")" "bootstrap@example.com"
t_file "swap bootstrap cached cred" "$SWAP_VAULT/bootstrap@example.com.keychain"

# --- valid cached account with a saved browser: restore, NO browser prompt ---
fresh
run - add work     --email w@example.com --browser Safari   >/dev/null
run - add personal --email p@example.com --browser Safari   >/dev/null
run - login work >/dev/null
run - login personal >/dev/null          # active=personal, slot=personal
run 'work\n' swap                          # only the account line — no browser prompt expected
t_rc "swap by name rc0" 0
t_eq "swap by name active" "$(cat "$SWAP_VAULT/.active")" "work"
t_eq "swap by name slot restored" "$(cat "$FAKE_KC")" "$(cat "$SWAP_VAULT/work.keychain")"
t_has "swap valid auth -> no browser" "Auth valid"
t_hasnot "swap valid: no browser prompt" "Which browser"
t_eq "swap saved-browser untouched" "$(acct_field work browser)" "Safari"
run 'nope\n' swap                        # invalid account selection
t_rc "swap invalid pick rc1" 1; t_has "swap invalid msg" "No such account"

# --- expired access token WITH valid refresh: auto-refresh, NO browser ---
fresh
run - add exp --email exp@example.com --browser Safari >/dev/null
printf '%s' '{"claudeAiOauth":{"accessToken":"EXPIRED-TOKEN","refreshToken":"GOOD-RT","expiresAt":0}}' > "$SWAP_VAULT/exp.keychain"
printf '%s' '{"emailAddress":"exp@example.com","accountUuid":"uuid-exp"}' > "$SWAP_VAULT/exp.oauth.json"
run 'exp\n' swap
t_rc "swap refresh rc0" 0
t_has "swap refresh announces refresh" "Refreshed token"
t_hasnot "swap refresh: no browser" "to sign in"
t_filehas "swap refresh vault updated" "$SWAP_VAULT/exp.keychain" "refreshed-GOOD-RT"
t_eq "swap refresh active" "$(cat "$SWAP_VAULT/.active")" "exp"

# --- expired access token with DEAD refresh: falls back to browser re-auth ---
fresh
run - add dead --email dead@example.com --browser Safari >/dev/null
printf '%s' '{"claudeAiOauth":{"accessToken":"EXPIRED-TOKEN","refreshToken":"DEAD","expiresAt":0}}' > "$SWAP_VAULT/dead.keychain"
printf '%s' '{"emailAddress":"dead@example.com","accountUuid":"uuid-dead"}' > "$SWAP_VAULT/dead.oauth.json"
run 'dead\n' swap
t_rc "swap dead-refresh rc0" 0
t_has "swap dead-refresh falls back to browser" "is expired"
t_filehas "swap dead-refresh re-logged in" "$SWAP_VAULT/dead.keychain" "fake-dead@example.com"
t_eq "swap dead-refresh active" "$(cat "$SWAP_VAULT/.active")" "dead"

# --- expired access, NO refresh token at all: browser re-auth ---
fresh
run - add noref --email noref@example.com --browser Safari >/dev/null
printf '%s' '{"claudeAiOauth":{"accessToken":"EXPIRED-TOKEN","expiresAt":0}}' > "$SWAP_VAULT/noref.keychain"
printf '%s' '{"emailAddress":"noref@example.com","accountUuid":"uuid-noref"}' > "$SWAP_VAULT/noref.oauth.json"
run 'noref\n' swap
t_rc "swap no-refresh rc0" 0
t_has "swap no-refresh falls back to browser" "is expired"
t_filehas "swap no-refresh re-logged in" "$SWAP_VAULT/noref.keychain" "fake-noref@example.com"
t_eq "swap no-refresh active" "$(cat "$SWAP_VAULT/.active")" "noref"

# --- needs-login WITH a saved installed browser: NO prompt ---
fresh
run - add fresh1 --email f@example.com --browser Safari >/dev/null
run 'fresh1\n' swap
t_rc "swap needs-login rc0" 0
t_hasnot "swap needs-login: no prompt (browser saved)" "Which browser"
t_has "swap needs-login runs login" "to sign in"
t_file "swap needs-login cached cred" "$SWAP_VAULT/fresh1.keychain"

# --- needs-login with saved browser NOT installed: DOES prompt, on this account ---
fresh
run - add br --email br@example.com --browser "Brave Browser" >/dev/null   # not in stub-detected set
run 'br\n2\n' swap                       # account, then browser #2 (Google Chrome)
t_rc "swap reprompt rc0" 0
t_has "swap reprompts when saved browser missing" "Which browser"
t_eq "swap reprompt saved new browser" "$(acct_field br browser)" "Google Chrome"
t_filehas "swap reprompt logged in" "$SWAP_VAULT/br.keychain" "fake-br@example.com"
t_eq "swap reprompt active" "$(cat "$SWAP_VAULT/.active")" "br"

# --- "default" browser counts as saved: NO prompt ---
fresh
run - add d1 --email d@example.com >/dev/null    # browser defaults to "default"
run 'd1\n' swap
t_rc "swap default-browser rc0" 0
t_hasnot "swap default-browser: no prompt" "Which browser"
t_file "swap default-browser logged in" "$SWAP_VAULT/d1.keychain"

echo "## identity (oauthAccount) saved + restored with the token"
cj_email(){ python3 -c "import json,os
try: print(json.load(open(os.environ['SWAP_CLAUDE_JSON'])).get('oauthAccount',{}).get('emailAddress',''))
except Exception: print('')"; }
fresh
run - add work --email w@example.com >/dev/null
run - login work >/dev/null                       # stub writes .claude.json oauthAccount=w + token
t_file "login saved identity block" "$SWAP_VAULT/work.oauth.json"
t_eq "login set identity in .claude.json" "$(cj_email)" "w@example.com"
# simulate a switch-away corrupting the identity, then restore it via use
python3 -c "import json,os;p=os.environ['SWAP_CLAUDE_JSON'];d=json.load(open(p));d['oauthAccount']['emailAddress']='STALE@example.com';json.dump(d,open(p,'w'))"
t_eq "identity corrupted pre-restore" "$(cj_email)" "STALE@example.com"
run - use work
t_eq "use restored identity (oauthAccount)" "$(cj_email)" "w@example.com"
# remove cleans the identity file too
run - remove work
t_nofile "remove deleted identity file" "$SWAP_VAULT/work.oauth.json"

echo "## snapshot-on-switch: outgoing account's rotated token is re-saved before leaving"
# Claude rotates the refresh token on use; without re-snapshotting the outgoing
# account, switching away then back restores a dead token. Verify the switch
# captures the live (rotated) token into the OUTGOING account's vault file.
fresh
run - add work     --email w@example.com >/dev/null
run - add personal --email p@example.com >/dev/null
run - login work     >/dev/null            # active=work, slot+vault hold work's first token
run - login personal >/dev/null            # active=personal
run - use work       >/dev/null            # back to work; active=work, live slot=work token
# Simulate Claude rotating work's token while work is live (new refresh token):
printf '{"claudeAiOauth":{"accessToken":"fake-w@example.com","refreshToken":"ROTATED","expiresAt":0}}' > "$FAKE_KC"
run - use personal                          # switch AWAY from work -> must re-save work first
t_rc "snapshot-on-switch rc0" 0
t_filehas "outgoing rotated token captured" "$SWAP_VAULT/work.keychain" "ROTATED"
t_eq "switched to personal" "$(cat "$SWAP_VAULT/.active")" "personal"
# Guard: don't write the wrong account's token into another's file. After the
# switch above the live slot belongs to personal; saving 'work' must NOT clobber it.
t_hasnot "personal vault not corrupted by work's token" "$(cat "$SWAP_VAULT/personal.keychain")" "ROTATED"
# The README tells users to verify freshness with:
#   diff <(security find-generic-password -s "Claude Code-credentials" -w) <vault>/<name>.keychain
# `security -w` emits a trailing newline, so a snapshot written without one makes
# that diff report a bogus difference — a fresh token reported as stale. Both
# writers (cmd_save and sync_active_snapshot) must terminate the file identically.
t_eq "snapshot is newline-terminated (README diff check stays clean)" \
  "$(tail -c1 "$SWAP_VAULT/work.keychain" | xxd -p)" "0a"
# Close the loop: banking the rotated token is only worth anything if switching
# BACK actually hands it over. Had the snapshot not happened, the vault would
# still hold work's pre-rotation token and the restored slot would carry that
# instead — so the marker below is what distinguishes the two outcomes.
run - use work
t_rc "switch back rc0" 0
t_filehas "rotated token survives the round trip" "$FAKE_KC" "ROTATED"

echo "## 'saved' requires BOTH token and identity (lone keychain = needs login)"
fresh
run - add half --email half@example.com --browser Safari >/dev/null
printf '{"claudeAiOauth":{"accessToken":"fake-half@example.com","refreshToken":"r","expiresAt":0}}' > "$SWAP_VAULT/half.keychain"
# keychain present but NO oauth.json -> not a complete account -> must run a login,
# not a silent (broken) restore.
run 'half\n' swap
t_rc "lone-keychain rc0" 0
t_has "lone keychain triggers login not restore" "to sign in"
t_file "lone-keychain login completed identity" "$SWAP_VAULT/half.oauth.json"

echo "## login refuses to save when the signed-in account != requested account"
fresh
run - add colum --email colum@example.com --browser Safari >/dev/null
# Browser is already signed into a DIFFERENT account (gmail), so the captured
# session is gmail even though we asked for colum. swap must refuse to save.
export STUB_FORCE_LOGIN_EMAIL="gmail@example.com"
run - login colum
unset STUB_FORCE_LOGIN_EMAIL
t_rc "mismatched login rc1" 1
t_has "mismatch refusal message" "Refusing to save"
t_nofile "mismatch did NOT write wrong keychain" "$SWAP_VAULT/colum.keychain"

echo "## switch verifies restored email matches the picked account (no false 'still valid')"
fresh
run - add a1 --email a1@example.com --browser Safari >/dev/null
run - add a2 --email a2@example.com --browser Safari >/dev/null
run - login a1 >/dev/null
run - login a2 >/dev/null            # active=a2, identity=a2
# Forge an a1 entry whose keychain+identity actually belong to a2 (wrong creds).
cp "$SWAP_VAULT/a2.keychain"   "$SWAP_VAULT/a1.keychain"
printf '%s' '{"emailAddress":"a2@example.com","accountUuid":"uuid-a2"}' > "$SWAP_VAULT/a1.oauth.json"
run 'a1\n' swap
# Restored session resolves to a2, not a1 -> must NOT claim "still valid"; must re-auth.
t_hasnot "no false still-valid on mismatch" "Auth still valid"
t_has "mismatch forces real login" "to sign in"

echo "## corrupt-cache rejection (an attribute dump is not a credential)"
# `security find-generic-password` WITHOUT -w prints the item's ATTRIBUTE DUMP
# instead of the secret. That output is non-empty text, so every -s/-z emptiness
# test accepts it — but it is not a credential. Caching it poisons the vault
# entry, and restoring it later loads garbage into the Keychain, so claude
# demands a browser login on every swap.
DUMP='keychain: "/Users/x/Library/Keychains/login.keychain-db"
class: "genp"
attributes:
    "acct"<blob>="w@example.com"
    "svce"<blob>="Claude Code-credentials"'
# Build a credential blob: <email> <refresh-token> [expiresAt]. Defaults to a
# far-future expiry so a refresh doesn't rewrite the blob mid-assertion.
mkblob() { printf '{"claudeAiOauth":{"accessToken":"fake-%s","refreshToken":"%s","expiresAt":%s}}' "$1" "$2" "${3:-99999999999999}"; }
fresh
run - add work --email w@example.com >/dev/null
run - add home --email h@example.com >/dev/null
run - login work >/dev/null
run - login home >/dev/null                  # active=home; work's creds are NOT live
printf '%s' "$DUMP" > "$SWAP_VAULT/work.keychain"
run - list
# Positive AND negative controls alongside the corrupt marker: without them this
# assertion would still pass if cache_state() returned '!!' unconditionally.
t_has "list flags corrupt cache, not OK" "[!!] work"
t_has "list marks a healthy cache OK"    "[OK] home"
run - add fresh1 --email f1@example.com >/dev/null
run - list
t_has "list marks an absent cache --"    "[--] fresh1"
run - remove fresh1 >/dev/null
run - use work
t_rc "use rejects corrupt cache" 1
t_has "use names the corruption" "corrupt"
t_has "use keeps you signed in" "Current login left intact"
t_filehas "use did NOT purge the live keychain" "$FAKE_KC" "fake-h@example.com"
# save must not bank a dump either, and must leave the existing cache alone.
run - login work >/dev/null                  # restore a good cache for work
GOOD_BLOB="$(cat "$SWAP_VAULT/work.keychain")"
printf '%s' "$DUMP" > "$FAKE_KC"             # live slot now returns a dump
run - save work
t_rc "save rejects corrupt blob" 1
t_has "save explains refusal" "isn't a Claude credential"
t_eq "save left good cache intact" "$(cat "$SWAP_VAULT/work.keychain")" "$GOOD_BLOB"
# A switch-out must not let a dump in the live slot clobber a good cache either.
printf '%s' "$GOOD_BLOB" > "$SWAP_VAULT/work.keychain"
printf '%s' "$DUMP" > "$FAKE_KC"
run - use home
t_eq "corrupt live slot did not poison the cache" "$(cat "$SWAP_VAULT/work.keychain")" "$GOOD_BLOB"
t_hasnot "corrupt live slot not announced as cached" "Cached current credentials"
# The interactive picker self-heals instead of dying: corrupt cache -> re-auth.
printf '%s' "$DUMP" > "$SWAP_VAULT/work.keychain"
run 'work\n' swap
t_rc "interactive swap survives corrupt cache" 0
t_has "interactive swap announces repair" "corrupt"
t_filehas "interactive swap replaced the cache" "$SWAP_VAULT/work.keychain" "fake-w@example.com"
# A poisoned cache for the account that is LIVE RIGHT NOW needs no re-auth at
# all: the already-active snapshot re-banks the live credential over the poison.
# This is the interaction between the two guards — the corrupt-cache check must
# not refuse a switch that the snapshot can repair from the live slot.
run - login work >/dev/null                  # active=work, and work's creds are live
printf '%s' "$DUMP" > "$SWAP_VAULT/work.keychain"
run - use work
t_rc "poisoned cache self-heals from the live slot" 0
t_has "self-heal needs no re-auth" "No swap needed"
t_filehas "self-heal replaced the poisoned cache" "$SWAP_VAULT/work.keychain" "claudeAiOauth"
t_hasnot "self-heal did not report corruption" "corrupt"

echo "## login banks the outgoing account before purging the Keychain"
# run_claude_login purges the Keychain before opening the browser. The outgoing
# account's live token may be newer than its vault copy (refresh rotates it), so
# failing to bank it first loses it for good.
fresh
run - add work --email w@example.com >/dev/null
run - add home --email h@example.com >/dev/null
run - login work >/dev/null
printf '%s' "$(mkblob w@example.com ROTATED2)" > "$FAKE_KC"   # claude rotated work's token
run - login home
t_rc "login rc0" 0
t_filehas "login banked the outgoing rotated token" "$SWAP_VAULT/work.keychain" "ROTATED2"
t_eq "login switched active to home" "$(cat "$SWAP_VAULT/.active")" "home"

echo "## 'already active' is verified against live state, not just .active"
# .active records INTENT, not reality: the Keychain can be emptied (claude auth
# logout, a purge, another tool) and the identity block can drift, both while
# .active still names this account. Skipping the restore on the strength of
# .active alone turns `swap use <active>` into a no-op at exactly the moment it
# is being run to REPAIR that state, leaving no recovery short of a re-login.
fresh
run - add work --email w@example.com >/dev/null
run - login work >/dev/null
t_eq "active is work" "$(cat "$SWAP_VAULT/.active")" "work"
printf '' > "$FAKE_KC"                       # keychain emptied out from under us
run - use work
t_rc "use repairs an empty keychain" 0
t_hasnot "empty keychain is not a no-op" "No swap needed"
t_filehas "use restored the credential" "$FAKE_KC" "claudeAiOauth"
# Identity drift: still 'active', but oauthAccount names a different account.
python3 -c "import json,os;p=os.environ['SWAP_CLAUDE_JSON'];d=json.load(open(p));d['oauthAccount']['emailAddress']='STALE@example.com';json.dump(d,open(p,'w'))"
run - use work
t_hasnot "identity drift is not a no-op" "No swap needed"
t_eq "use repaired the drifted identity" "$(cj_email)" "w@example.com"
# Genuine no-op: the live state really does match, so skipping is correct.
run - use work
t_has "true already-active is a no-op" "No swap needed"
t_rc "true already-active rc0" 0

echo "## token refresh survives a hostile response body (no source interpolation)"
# The refresh response is network data. Interpolating it into python source lets
# a quote sequence in the body terminate the string literal, so the refresh dies
# silently (SyntaxError) — or executes attacker-chosen source. Drive a real
# refresh whose response embeds ''' and require it to still succeed.
fresh
run - add work  --email w@example.com >/dev/null
run - add other --email o@example.com >/dev/null
run - login work  >/dev/null
run - login other >/dev/null                 # switch away so 'use work' really restores
# Planted AFTER the switch-away: leaving on work would let the switch-out
# snapshot overwrite this blob with the live one before 'use work' reads it.
printf '%s' "$(mkblob w@example.com "abc'''def" 0)" > "$SWAP_VAULT/work.keychain"   # expired -> forces refresh
run - use work
t_rc "refresh with quote-laden response rc0" 0
t_filehas "hostile response still refreshed the token" "$SWAP_VAULT/work.keychain" "new-abc'''def"
t_has "refresh reported success" "Refreshed token"

echo "## static: no self-referencing 'local' declarations (ShellCheck SC2318)"
# In `local a="$1" b="...$a..."`, the second assignment expands $a from the OUTER
# scope — NOT the local just declared on the same line. restore_oauth had exactly
# this, and it resolved correctly only because its sole caller happened to use a
# variable of the same name. Renaming that caller variable would have made
# identity restore silently no-op ("the auth didn't update"). Static check
# because the bug is invisible at runtime while the coincidence holds.
SELFREF="$(python3 - "$REPO/swap" <<'PY'
import re, sys
bad = []
for i, line in enumerate(open(sys.argv[1]), 1):
    m = re.match(r'\s*local\s+(.*)', line.rstrip('\n'))
    if not m:
        continue
    assigned = []
    # Split on whitespace between assignments; good enough for this codebase's
    # style (no spaces inside the quoted values on `local` lines).
    for tok in m.group(1).split():
        if '=' not in tok:
            assigned.append(tok.strip('"'))
            continue
        var, _, val = tok.partition('=')
        if any(re.search(r'\$\{?%s\b' % re.escape(a), val) for a in assigned if a):
            bad.append('%d: %s' % (i, line.strip()))
            break
        assigned.append(var)
print('\n'.join(bad))
PY
)"
t_eq "no self-referencing local declarations" "$SELFREF" ""

echo "## browser detection (LaunchServices-derived, filtered) via 'swap browsers'"
run - browsers
t_rc "browsers rc0" 0
t_eq "browsers: deterministic sorted set" "$(printf '%s' "$OUT" | tr '\n' '|')" "Firefox|Google Chrome|Safari"
t_has "browsers: Safari present"        "Safari"
t_has "browsers: Google Chrome present" "Google Chrome"
t_has "browsers: Firefox present"       "Firefox"
t_hasnot "browsers: nested helper filtered" "Chromium"
t_hasnot "browsers: cached copy filtered"   "Camoufox"
t_hasnot "browsers: non-browser filtered"   "Mail"

summary
