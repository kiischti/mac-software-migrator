#!/bin/bash
# =============================================================================
#  mac-inventory — list all software installed on this Mac, as Markdown.
#
#  Usage:   double-click this file in Finder,  or
#           bash mac-inventory.command [output-folder]      (default: Desktop)
#
#  Read-only: it installs nothing, changes nothing, needs no admin password.
#  Output:  <output-folder>/inventory-<ComputerName>-<date>/
#              inventory.md         the human-readable report
#              Brewfile-*           `brew bundle` restore files (if Homebrew)
#              macports-*.txt       MacPorts restore lists (if MacPorts)
# =============================================================================

set -u
export HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_ENV_HINTS=1 HOMEBREW_NO_ANALYTICS=1
export LC_ALL=en_US.UTF-8 2>/dev/null

# Make tools findable even when double-clicked from Finder.
for p in /opt/homebrew/bin /usr/local/bin /opt/local/bin /opt/local/sbin \
         "$HOME/.cargo/bin" "$HOME/.local/bin" "$HOME/go/bin" "$HOME/.nix-profile/bin" \
         /nix/var/nix/profiles/default/bin; do
  [ -d "$p" ] && case ":$PATH:" in *":$p:"*) ;; *) PATH="$PATH:$p" ;; esac
done
export PATH

OUT_ROOT="${1:-$HOME/Desktop}"
HOSTNAME_PRETTY="$(scutil --get ComputerName 2>/dev/null || hostname -s)"
SAFE_HOST="$(printf '%s' "$HOSTNAME_PRETTY" | tr -c 'A-Za-z0-9._-' '-')"
STAMP="$(date +%Y-%m-%d_%H%M)"
DIR="$OUT_ROOT/inventory-$SAFE_HOST-$STAMP"
OUT="$DIR/inventory.md"
mkdir -p "$DIR" || { echo "Cannot create $DIR"; exit 1; }

TMP="$(mktemp -d "${TMPDIR:-/tmp}/macinv.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
BODY="$TMP/body.md"
SUMMARY="$TMP/summary.md"
: >"$BODY"; : >"$SUMMARY"

ARCH="$(uname -m)"
CLT=0; xcode-select -p >/dev/null 2>&1 && CLT=1

# ---------------------------------------------------------------- helpers ----
progress() { printf '  • %s\n' "$*"; }
md()       { printf '%s\n' "$*" >>"$BODY"; }
section()  { md ""; md "## $1"; md ""; printf '\n%s\n' "$1"; }
sub()      { md ""; md "### $1"; md ""; }
summary()  { printf '| %s | %s |\n' "$1" "$2" >>"$SUMMARY"; }
mdesc()    { sed 's/|/\\|/g'; }

# have CMD — true if CMD exists and is not an Xcode-CLT stub (which would pop
# up an "install developer tools" dialog when the tools are missing).
have() {
  local p; p="$(command -v "$1" 2>/dev/null)" || return 1
  if [ "$CLT" = 0 ]; then
    case "$p" in /usr/bin/python3|/usr/bin/pip3|/usr/bin/git|/usr/bin/make|\
                 /usr/bin/clang|/usr/bin/gcc|/usr/bin/swift|/usr/bin/xcodebuild) return 1 ;; esac
  fi
  return 0
}

# t SECONDS cmd args… — run with a time limit so nothing can hang the scan.
t() {
  local s="$1"; shift
  if [ -x /usr/bin/perl ]; then /usr/bin/perl -e 'alarm shift; exec @ARGV or exit 127' "$s" "$@"
  else "$@"; fi
}

# emit_list "Title" "$content" — a sub-section with a counted code block.
emit_list() {
  local title="$1" content="$2" n
  sub "$title"
  content="$(printf '%s\n' "$content" | sed '/^[[:space:]]*$/d')"
  if [ -z "$content" ]; then md "_None found._"; return; fi
  n="$(printf '%s\n' "$content" | grep -c .)"
  if [ "$n" -gt 40 ]; then md "<details><summary>$n item(s) — click to expand</summary>"; md ""
  else md "$n item(s)."; md ""; fi
  md '```text'; printf '%s\n' "$content" >>"$BODY"; md '```'
  [ "$n" -gt 40 ] && { md ""; md "</details>"; }
  summary "$title" "$n"
}

# list_names DIR… — names of entries in the given folders (one level).
list_names() {
  local d
  for d in "$@"; do
    [ -d "$d" ] || continue
    ls -1 "$d" 2>/dev/null | grep -v '^\.' | sed "s|^|$(printf '%s' "$d" | sed "s|^$HOME|~|")/|"
  done
}

# ---------------------------------------------- JavaScript (JXA) helpers ----
# macOS ships JavaScript for Automation, which we use to parse JSON safely.
cat >"$TMP/casks.js" <<'JS'
ObjC.import('Foundation');
function run(argv) {
  var s = $.NSString.stringWithContentsOfFileEncodingError(argv[0], $.NSUTF8StringEncoding, null);
  if (!s || s.isNil()) return '';
  var d; try { d = JSON.parse(s.js); } catch (e) { return ''; }
  var out = [];
  (d.casks || []).forEach(function (c) {
    (c.artifacts || []).forEach(function (a) {
      if (!a || !a.app) return;
      var names = [], target = null;
      a.app.forEach(function (x) {
        if (typeof x === 'string') names.push(x);
        else if (x && x.target) target = x.target;
      });
      if (target) names = [target];
      names.forEach(function (n) { out.push(n.split('/').pop() + '\t' + c.token); });
    });
  });
  return out.join('\n');
}
JS

cat >"$TMP/browser.js" <<'JS'
ObjC.import('Foundation');
var fm = $.NSFileManager.defaultManager;
function ls(p) {
  try { var a = ObjC.deepUnwrap(fm.contentsOfDirectoryAtPathError(p, null)); return a || []; }
  catch (e) { return []; }
}
function readJSON(p) {
  try {
    var s = $.NSString.stringWithContentsOfFileEncodingError(p, $.NSUTF8StringEncoding, null);
    if (!s || s.isNil()) return null;
    return JSON.parse(s.js.replace(/^﻿/, ''));
  } catch (e) { return null; }
}
function msg(extDir, m, name) {
  var mm = /^__MSG_(.+)__$/.exec(name || '');
  if (!mm) return name;
  var key = mm[1].toLowerCase();
  var locs = [m.default_locale, 'en', 'en_US', 'en_GB'];
  for (var i = 0; i < locs.length; i++) {
    if (!locs[i]) continue;
    var j = readJSON(extDir + '/_locales/' + locs[i] + '/messages.json');
    if (!j) continue;
    for (var k in j) if (k.toLowerCase() === key && j[k].message) return j[k].message;
  }
  return name;
}
function chromium(label, root, out) {
  var state = readJSON(root + '/Local State') || {};
  var cache = (state.profile && state.profile.info_cache) || {};
  var profiles = ls(root).filter(function (p) { return ls(root + '/' + p + '/Extensions').length; });
  if (ls(root + '/Extensions').length) profiles.push('.');
  profiles.forEach(function (p) {
    var pname = (cache[p] && cache[p].name) ? cache[p].name + ' (' + p + ')' : p;
    var extRoot = root + '/' + p + '/Extensions';
    ls(extRoot).forEach(function (id) {
      if (id === 'Temp') return;
      var vers = ls(extRoot + '/' + id).sort();
      if (!vers.length) return;
      var dir = extRoot + '/' + id + '/' + vers[vers.length - 1];
      var m = readJSON(dir + '/manifest.json');
      if (!m) return;
      out.push([label, pname, msg(dir, m, m.name), m.version || '', id].join('\t'));
    });
  });
}
function firefox(label, root, out) {
  ls(root).forEach(function (p) {
    var j = readJSON(root + '/' + p + '/extensions.json');
    if (!j || !j.addons) return;
    j.addons.forEach(function (a) {
      if (a.type !== 'extension' || a.location !== 'app-profile') return;
      var n = (a.defaultLocale && a.defaultLocale.name) || a.id;
      out.push([label, p, n + (a.active ? '' : ' (disabled)'), a.version || '', a.id].join('\t'));
    });
  });
}
function run(argv) {
  var out = [];
  for (var i = 0; i + 2 < argv.length + 0; i += 3) {
    if (argv[i] === 'firefox') firefox(argv[i + 1], argv[i + 2], out);
    else chromium(argv[i + 1], argv[i + 2], out);
  }
  return out.join('\n');
}
JS

jxa() { t 60 /usr/bin/osascript -l JavaScript "$@" 2>/dev/null; }

echo ""
echo "Mac software inventory — $HOSTNAME_PRETTY"
echo "Writing to: $DIR"

# =============================================================== SYSTEM ======
section "System"
progress "System information"
MODEL="$(sysctl -n hw.model 2>/dev/null)"
CHIP="$(sysctl -n machdep.cpu.brand_string 2>/dev/null)"
MEM_GB=$(( $(sysctl -n hw.memsize 2>/dev/null || echo 0) / 1073741824 ))
md "| | |"
md "|---|---|"
md "| Computer name | $HOSTNAME_PRETTY |"
md "| macOS | $(sw_vers -productVersion) ($(sw_vers -buildVersion)) |"
md "| Model | $MODEL |"
md "| Chip / CPU | $CHIP ($ARCH) |"
md "| Memory | ${MEM_GB} GB |"
md "| User | $(id -un) |"
md "| Login shell | ${SHELL:-?} |"
md "| Command Line Tools | $([ "$CLT" = 1 ] && xcode-select -p || echo 'not installed') |"
md "| Disk (/) | $(df -h /System/Volumes/Data 2>/dev/null | awk 'NR==2{print $3" used of "$2", "$4" free"}') |"
md "| Home folder size | $(t 120 du -sh "$HOME" 2>/dev/null | cut -f1) |"

# ========================================================= APPLICATIONS ======
section "Applications"
progress "Applications"

# Map app bundle names to Homebrew casks (for every Homebrew prefix present).
CASKMAP="$TMP/caskmap.tsv"; : >"$CASKMAP"
BREWS=""
for b in /opt/homebrew/bin/brew /usr/local/bin/brew "$HOME/.linuxbrew/bin/brew"; do
  [ -x "$b" ] && BREWS="$BREWS $b"
done
brew_run() { # brew_run BREW args…
  local b="$1"; shift
  if [ "$ARCH" = arm64 ] && [ "$b" = /usr/local/bin/brew ]; then t 300 /usr/bin/arch -x86_64 "$b" "$@"
  else t 300 "$b" "$@"; fi
}
for b in $BREWS; do
  brew_run "$b" info --cask --installed --json=v2 >"$TMP/casks.json" 2>/dev/null &&
    jxa "$TMP/casks.js" "$TMP/casks.json" >>"$CASKMAP"
  echo >>"$CASKMAP"
done

APPS="$TMP/apps.tsv"; : >"$APPS"
for d in /Applications "$HOME/Applications"; do
  [ -d "$d" ] || continue
  find "$d" -maxdepth 3 -type d -name '*.app' -print -prune 2>/dev/null
done | while IFS= read -r app; do
  base="$(basename "$app")"; name="${base%.app}"
  plist="$app/Contents/Info.plist"
  ver="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$plist" 2>/dev/null)"
  [ -z "$ver" ] && ver="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$plist" 2>/dev/null)"
  bid="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$plist" 2>/dev/null)"
  cask="$(awk -F'\t' -v n="$base" '$1==n{print $2; exit}' "$CASKMAP")"
  if   [ -f "$app/Contents/_MASReceipt/receipt" ]; then src="Mac App Store"
  elif [ -d "$app/Wrapper" ];                       then src="App Store (iPhone/iPad app)"
  elif [ -n "$cask" ];                              then src="Homebrew cask \`$cask\`"
  else case "$app" in
         */Setapp/*) src="Setapp" ;;
         *) case "$bid" in com.apple.*) src="Apple" ;; *) src="Manual / other" ;; esac ;;
       esac
  fi
  loc="$(dirname "$app" | sed "s|^$HOME|~|")"
  printf '%s\t%s\t%s\t%s\n' "$name" "${ver:-?}" "$src" "$loc" >>"$APPS"
done

N_APPS="$(grep -c . "$APPS")"
md "$N_APPS apps in \`/Applications\` and \`~/Applications\` (built-in macOS apps in \`/System/Applications\` are not listed)."
md ""
md "| Source | Count |"
md "|---|---|"
cut -f3 "$APPS" | sed 's/ `.*`//' | sort | uniq -c | sort -rn | while read -r c s; do md "| $s | $c |"; done
md ""
md "| App | Version | Source | Folder |"
md "|---|---|---|---|"
sort -f "$APPS" | mdesc | awk -F'\t' '{printf "| %s | %s | %s | %s |\n",$1,$2,$3,$4}' >>"$BODY"
summary "Applications" "$N_APPS"

MAS_APPS="$(awk -F'\t' '$3 ~ /App Store/ {print $1}' "$APPS" | sort -f)"
if have mas; then
  emit_list "Mac App Store (from \`mas list\` — IDs reinstall with \`mas install <id>\`)" "$(t 60 mas list 2>/dev/null)"
else
  emit_list "Mac App Store apps (reinstall from the App Store → Purchased)" "$MAS_APPS"
fi

# ============================================================= HOMEBREW ======
section "Homebrew"
progress "Homebrew"
if [ -z "$BREWS" ]; then
  md "_Homebrew is not installed._"
else
  for b in $BREWS; do
    prefix="$(dirname "$(dirname "$b")")"
    tag="$(printf '%s' "$prefix" | tr '/' '-' | sed 's/^-//')"
    sub "Homebrew in \`$prefix\` — $(brew_run "$b" --version 2>/dev/null | head -1)"
    leaves="$(brew_run "$b" leaves --installed-on-request 2>/dev/null)"
    [ -z "$leaves" ] && leaves="$(brew_run "$b" leaves 2>/dev/null)"
    emit_list "Formulae you installed (\`brew leaves\`, $prefix)" "$leaves"
    emit_list "All formulae incl. dependencies, with versions ($prefix)" "$(brew_run "$b" list --formula --versions 2>/dev/null)"
    emit_list "Casks ($prefix)" "$(brew_run "$b" list --cask --versions 2>/dev/null)"
    emit_list "Taps ($prefix)" "$(brew_run "$b" tap 2>/dev/null)"
    emit_list "Services ($prefix)" "$(brew_run "$b" services list 2>/dev/null | sed 1d)"
    if brew_run "$b" bundle dump --file="$DIR/Brewfile-$tag" --force --describe >/dev/null 2>&1; then
      md "**Restore file:** \`Brewfile-$tag\` (next to this report). On the new Mac run:"
      md ""; md '```bash'; md "brew bundle --file=Brewfile-$tag"; md '```'
    fi
  done
fi

# ============================================================= MACPORTS ======
section "MacPorts"
progress "MacPorts"
PORT=""
for p in /opt/local/bin/port; do [ -x "$p" ] && PORT="$p"; done
[ -z "$PORT" ] && have port && PORT="$(command -v port)"
if [ -z "$PORT" ]; then
  md "_MacPorts is not installed._"
else
  md "$("$PORT" version 2>/dev/null)"
  REQ="$(t 300 "$PORT" -q installed requested 2>/dev/null | sed 's/^ *//')"
  ALL="$(t 300 "$PORT" -qv installed 2>/dev/null | sed 's/^ *//')"
  emit_list "Ports you installed (\`port installed requested\`)" "$REQ"
  emit_list "All installed ports incl. dependencies" "$ALL"
  printf '%s\n' "$ALL" >"$DIR/macports-myports.txt"
  t 300 "$PORT" echo requested 2>/dev/null | cut -d' ' -f1 | sed 's/ *$//' >"$DIR/macports-requested.txt"
  md "**Restore files:** \`macports-myports.txt\` and \`macports-requested.txt\` (next to this report)."
  md "See <https://trac.macports.org/wiki/Migration> — after installing MacPorts on the new Mac, the"
  md "quick way is \`sudo port install \$(cat macports-requested.txt)\`."
fi

# ============================================================ OTHER PMs ======
section "Other package managers and language tools"
progress "Nix, pip, npm, gem, cargo, go and friends"

have nix-env  && emit_list "Nix (\`nix-env -q\`)" "$(t 120 nix-env -q 2>/dev/null)"
have nix      && emit_list "Nix profile (\`nix profile list\`)" "$(t 120 nix profile list 2>/dev/null | grep -E '^(Name|Flake attribute|[0-9]+ )')"
have pkgin    && emit_list "pkgsrc (\`pkgin list\`)" "$(t 120 pkgin list 2>/dev/null)"
have conda    && emit_list "Conda environments" "$(t 120 conda env list 2>/dev/null | grep -v '^#')"
have mamba    && emit_list "Mamba environments" "$(t 120 mamba env list 2>/dev/null | grep -v '^#')"

# Python
PYS="$(ls -d /Library/Frameworks/Python.framework/Versions/[0-9]* 2>/dev/null | sed 's|.*/|python.org Python |')"
have pyenv && PYS="$PYS
$(pyenv versions --bare 2>/dev/null | sed 's/^/pyenv: /')"
have uv && PYS="$PYS
$(t 60 uv python list --only-installed 2>/dev/null | sed 's/^/uv: /')"
emit_list "Python installations (besides Homebrew/MacPorts)" "$PYS"
if have python3; then
  emit_list "pip — top-level packages for \`$(command -v python3)\`" "$(t 120 python3 -m pip list --not-required --format=freeze 2>/dev/null)"
  emit_list "pip — packages installed with \`--user\`" "$(t 120 python3 -m pip list --user --format=freeze 2>/dev/null)"
fi
have pipx && emit_list "pipx" "$(t 120 pipx list --short 2>/dev/null)"
have uv   && emit_list "uv tools" "$(t 60 uv tool list 2>/dev/null | grep -v '^-')"

# JavaScript
have node && emit_list "Node.js in PATH" "$(command -v node) $(node --version 2>/dev/null)"
have npm  && emit_list "npm global packages" "$(t 120 npm ls -g --depth=0 2>/dev/null | sed 1d | sed 's/^[├└─│ ]*//')"
have pnpm && emit_list "pnpm global packages" "$(t 120 pnpm ls -g --depth=0 2>/dev/null)"
have yarn && emit_list "yarn global packages" "$(t 120 yarn global list 2>/dev/null | grep '^info "' )"
[ -d "$HOME/.bun/install/global/node_modules" ] && emit_list "bun global packages" "$(ls "$HOME/.bun/install/global/node_modules")"
[ -d "$HOME/.nvm/versions/node" ] && emit_list "nvm Node versions" "$(ls "$HOME/.nvm/versions/node")"
have fnm   && emit_list "fnm Node versions" "$(t 60 fnm list 2>/dev/null)"
have volta && emit_list "Volta" "$(t 60 volta list all 2>/dev/null)"

# Ruby
have rbenv && emit_list "rbenv Ruby versions" "$(rbenv versions --bare 2>/dev/null)"
have rvm   && emit_list "rvm Ruby versions" "$(t 60 rvm list strings 2>/dev/null)"
if have gem; then
  if [ "$(command -v gem)" = /usr/bin/gem ]; then
    emit_list "Ruby gems installed with \`--user-install\` (system Ruby)" "$(ls -d "$HOME"/.gem/ruby/*/gems/* 2>/dev/null | sed 's|.*/||')"
  else
    emit_list "Ruby gems for \`$(command -v gem)\`" "$(t 120 gem list 2>/dev/null)"
  fi
fi

# Others
have rustup   && emit_list "Rust toolchains (rustup)" "$(t 60 rustup toolchain list 2>/dev/null)"
have cargo    && emit_list "cargo install" "$(t 60 cargo install --list 2>/dev/null | grep -v '^ ')"
if have go; then
  GOBIN="$(go env GOBIN 2>/dev/null)"; [ -z "$GOBIN" ] && GOBIN="$(go env GOPATH 2>/dev/null)/bin"
  emit_list "Go binaries in \`$GOBIN\`" "$(ls "$GOBIN" 2>/dev/null)"
fi
have composer && emit_list "Composer global packages" "$(t 120 composer global show 2>/dev/null)"
have dotnet   && emit_list ".NET global tools" "$(t 60 dotnet tool list -g 2>/dev/null | sed 1,2d)"
have asdf     && emit_list "asdf" "$(t 60 asdf list 2>/dev/null)"
have mise     && emit_list "mise" "$(t 60 mise ls 2>/dev/null)"
have sdk      && emit_list "SDKMAN" "$(ls "$HOME/.sdkman/candidates" 2>/dev/null)"
[ -d "$HOME/.sdkman/candidates" ] && ! have sdk && emit_list "SDKMAN candidates" "$(for c in "$HOME"/.sdkman/candidates/*; do echo "$(basename "$c"): $(ls "$c" | grep -v current | tr '\n' ' ')"; done)"
have ghcup    && emit_list "ghcup (Haskell)" "$(t 60 ghcup list -c installed -r 2>/dev/null)"
have opam     && emit_list "opam switches" "$(t 60 opam switch list 2>/dev/null)"
have juliaup  && emit_list "juliaup" "$(t 60 juliaup status 2>/dev/null)"
have tlmgr    && emit_list "TeX Live (\`tlmgr\`)" "$(t 60 tlmgr --version 2>/dev/null | head -2)"
have docker   && emit_list "Docker images" "$(t 20 docker image ls --format '{{.Repository}}:{{.Tag}}  ({{.Size}})' 2>/dev/null)"

# Hand-installed command-line tools
LOCALBIN=""
if [ -d /usr/local/bin ]; then
  for f in /usr/local/bin/*; do
    [ -e "$f" ] || [ -L "$f" ] || continue
    [ -d "$f" ] && [ ! -L "$f" ] && continue
    if [ -L "$f" ]; then
      tgt="$(readlink "$f")"
      case "$tgt" in *Cellar/*|*Caskroom/*|*Homebrew/*|*/opt/homebrew/*) continue ;; esac
      LOCALBIN="$LOCALBIN
$(basename "$f") -> $tgt"
    else
      LOCALBIN="$LOCALBIN
$(basename "$f")"
    fi
  done
fi
emit_list "Command-line tools in \`/usr/local/bin\` not from Homebrew" "$LOCALBIN"
emit_list "Your own command-line tools (\`~/bin\`, \`~/.local/bin\`)" "$(list_names "$HOME/bin" "$HOME/.local/bin")"

# ================================================== EDITORS & BROWSERS =======
section "Editor and browser extensions"
progress "Editor and browser extensions"
for pair in "VS Code:.vscode" "VS Code Insiders:.vscode-insiders" "VSCodium:.vscode-oss" \
            "Cursor:.cursor" "Windsurf:.windsurf" "Positron:.positron"; do
  label="${pair%%:*}"; d="$HOME/${pair#*:}/extensions"
  [ -d "$d" ] || continue
  emit_list "$label extensions" "$(find "$d" -mindepth 1 -maxdepth 1 -type d ! -name '.*' -exec basename {} \; | sort -f)"
done
[ -d "$HOME/.vim/pack" ] && emit_list "Vim packages" "$(find "$HOME/.vim/pack" -mindepth 3 -maxdepth 3 -type d | sed "s|$HOME/.vim/pack/||")"
JB="$(ls -d "$HOME"/Library/Application\ Support/JetBrains/*/plugins/* 2>/dev/null | sed 's|.*/JetBrains/||; s|/plugins/| : |')"
emit_list "JetBrains IDE plugins" "$JB"
SUBL="$HOME/Library/Application Support/Sublime Text/Packages/User/Package Control.sublime-settings"
[ -f "$SUBL" ] && emit_list "Sublime Text packages" "$(tr -d '\n' <"$SUBL" | sed -n 's/.*"installed_packages"[^[]*\[\([^]]*\)\].*/\1/p' | tr ',' '\n' | tr -d '"\t ')"

AS="$HOME/Library/Application Support"
BARGS=()
for pair in "Google Chrome:Google/Chrome" "Chrome Beta:Google/Chrome Beta" "Brave:BraveSoftware/Brave-Browser" \
            "Microsoft Edge:Microsoft Edge" "Vivaldi:Vivaldi" "Arc:Arc/User Data" "Chromium:Chromium" \
            "Opera:com.operasoftware.Opera" "Opera GX:com.operasoftware.OperaGX"; do
  [ -d "$AS/${pair#*:}" ] && BARGS+=(chromium "${pair%%:*}" "$AS/${pair#*:}")
done
[ -d "$AS/Firefox/Profiles" ] && BARGS+=(firefox "Firefox" "$AS/Firefox/Profiles")
sub "Browser extensions"
if [ "${#BARGS[@]}" -eq 0 ]; then
  md "_No Chromium-based browser or Firefox profile found._"
else
  EXT="$(jxa "$TMP/browser.js" "${BARGS[@]}" | sort -f)"
  if [ -z "$EXT" ]; then md "_None found._"; else
    md "| Browser | Profile | Extension | Version |"
    md "|---|---|---|---|"
    printf '%s\n' "$EXT" | mdesc | awk -F'\t' '{printf "| %s | %s | %s | %s |\n",$1,$2,$3,$4}' >>"$BODY"
    summary "Browser extensions" "$(printf '%s\n' "$EXT" | grep -c .)"
  fi
fi
md ""
md "_Safari extensions come bundled with apps, so they appear in the Applications list._"

# ========================================================= SYSTEM ADD-ONS ====
section "System add-ons, drivers and background items"
progress "System add-ons, fonts, plug-ins, background items"
emit_list "Installer packages (non-Apple, \`pkgutil --pkgs\`)" "$(pkgutil --pkgs 2>/dev/null | grep -v '^com\.apple\.' | sort -f)"
emit_list "System extensions" "$(systemextensionsctl list 2>/dev/null | grep '\[' | grep -v '^enabled' | sed 's/^[[:space:]]*//')"
emit_list "Kernel extensions (\`/Library/Extensions\`)" "$(ls /Library/Extensions 2>/dev/null | grep -i '\.kext$')"
emit_list "Launch agents & daemons (non-Apple background services)" \
  "$(list_names "$HOME/Library/LaunchAgents" /Library/LaunchAgents /Library/LaunchDaemons | grep -v '/com\.apple\.')"
emit_list "Privileged helper tools" "$(list_names /Library/PrivilegedHelperTools)"
emit_list "Preference panes" "$(list_names /Library/PreferencePanes "$HOME/Library/PreferencePanes")"
emit_list "Audio plug-ins (AU, VST, VST3, AAX, drivers)" \
  "$(for d in /Library/Audio/Plug-Ins/* "$HOME"/Library/Audio/Plug-Ins/* "/Library/Application Support/Avid/Audio/Plug-Ins"; do list_names "$d"; done)"
emit_list "Quick Look plug-ins" "$(list_names /Library/QuickLook "$HOME/Library/QuickLook")"
emit_list "Screen savers" "$(list_names /Library/Screen\ Savers "$HOME/Library/Screen Savers")"
emit_list "Input methods & keyboard layouts" "$(list_names /Library/Input\ Methods "$HOME/Library/Input Methods" "/Library/Keyboard Layouts" "$HOME/Library/Keyboard Layouts")"
emit_list "Services & Automator workflows" "$(list_names /Library/Services "$HOME/Library/Services")"
emit_list "Color profiles (user-installed)" "$(list_names "$HOME/Library/ColorSync/Profiles" /Library/ColorSync/Profiles)"
emit_list "Fonts you installed" "$(list_names "$HOME/Library/Fonts" /Library/Fonts)"
emit_list "Printers" "$(lpstat -p 2>/dev/null | awk '/^printer/{print $2}')"
emit_list "Printer & scanner drivers" "$(list_names /Library/Printers | grep -v -e '/PPDs$' -e '/Icons$')"
emit_list "Virtual machines" "$(list_names "$HOME/Parallels" "$HOME/Virtual Machines.localized" \
  "$HOME/Library/Containers/com.utmapp.UTM/Data/Documents" | grep -E '\.(pvm|vmwarevm|utm)$')"
md ""
md "_Login items can't be listed without extra permissions: check System Settings → General → Login Items._"

# ============================================================== CONFIG =======
section "Settings and config files worth copying"
progress "Config files"
emit_list "Dotfiles and folders in your home folder (names only)" \
  "$(ls -Ap "$HOME" 2>/dev/null | grep '^\.' | grep -vE '^\.(\./|/|Trash/|DS_Store|CFUserTextEncoding|cache/|localized|zsh_sessions/|bash_sessions/|zcompdump.*|lesshst|viminfo|.*_history|cups/|npm/|cpan/|Spotlight-V100/)$')"
md ""
md "- \`.ssh/\` and \`.gnupg/\` hold private keys: copy them with care (encrypted drive or AirDrop), never via a cloud folder."
md "- Shell setup lives in \`.zshrc\`, \`.zprofile\`, \`.bash_profile\`; Git setup in \`.gitconfig\`."

# ============================================================== WRITE =======
{
  echo "# Software inventory — $HOSTNAME_PRETTY"
  echo ""
  echo "Generated $(date '+%Y-%m-%d %H:%M') on macOS $(sw_vers -productVersion) by \`mac-inventory\`."
  echo ""
  echo "## Summary"
  echo ""
  echo "| Category | Items |"
  echo "|---|---|"
  cat "$SUMMARY"
  cat "$BODY"
  echo ""
} >"$OUT"

echo ""
echo "Done. Report: $OUT"
ls "$DIR" | sed 's/^/   /'
[ -t 1 ] && open -R "$OUT" 2>/dev/null
exit 0
