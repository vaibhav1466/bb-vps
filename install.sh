#!/usr/bin/env bash
# =============================================================================
#  bb-vps — bug bounty toolchain installer for Debian / Ubuntu / Kali VPS
#
#  - Prebuilt release binaries first (small, fast), `go install` as fallback
#  - Idempotent: safe to re-run, upgrades binaries in place
#  - Ends with a real measured disk report (no guessed numbers)
#  - Nothing is executed against a target; this only installs software
#
#  Usage:
#     sudo ./install.sh                 # full install
#     sudo ./install.sh --minimal       # lean core only (~800 MB)
#     sudo ./install.sh --no-wordlists  # skip SecLists / payloads (~2.8 GB)
#     sudo ./install.sh --list          # show the plan + sizes, install nothing
#
#  Optional: export GITHUB_TOKEN=ghp_xxx  (raises GitHub API rate limit)
# =============================================================================
set -Eeuo pipefail

APP_DIR="/opt/bugbounty"
BIN_DIR="/usr/local/bin"
PIPX_HOME_DIR="/opt/pipx"
MINIMAL=0
DO_WORDLISTS=1
DO_VERIFY=1
REFRESH=0
DRY=0
LIST_ONLY=0

# ---------------------------------------------------------------- ui helpers
if [[ -t 1 ]]; then
  C_RST=$'\033[0m'; C_B=$'\033[1m'; C_C=$'\033[36m'; C_G=$'\033[32m'; C_Y=$'\033[33m'; C_R=$'\033[31m'
else
  C_RST=""; C_B=""; C_C=""; C_G=""; C_Y=""; C_R=""
fi
log()  { printf '\n%s==> %s%s\n' "$C_C$C_B" "$*" "$C_RST"; }
ok()   { printf '  %s[ok]%s %s\n' "$C_G" "$C_RST" "$*"; }
warn() { printf '  %s[warn]%s %s\n' "$C_Y" "$C_RST" "$*" >&2; }
die()  { printf '%s[error]%s %s\n' "$C_R" "$C_RST" "$*" >&2; exit 1; }
trap 'warn "unexpected failure at line $LINENO: $BASH_COMMAND"' ERR

hm() { awk -v b="${1:-0}" 'BEGIN{split("B KB MB GB TB",u," ");i=1;while(b>=1024&&i<5){b/=1024;i++}printf "%.0f %s",b,u[i]}'; }

usage() { sed -n '2,22p' "$0" | sed 's/^# \{0,1\}//'; exit 0; }

# ---------------------------------------------------------------- arguments
ORIG_ARGS=("$@")
while [[ $# -gt 0 ]]; do
  case "$1" in
    --minimal)      MINIMAL=1 ;;
    --no-wordlists) DO_WORDLISTS=0 ;;
    --no-verify)    DO_VERIFY=0 ;;
    --refresh)      REFRESH=1 ;;
    --dry-run)      DRY=1 ;;
    --list)         LIST_ONLY=1 ;;
    --dir)          APP_DIR="${2:?--dir needs a path}"; shift ;;
    -h|--help)      usage ;;
    *)              die "unknown option: $1 (use --help)" ;;
  esac
  shift
done

# ---------------------------------------------------------------- tool registry
# name | github repo | category | release size MB | tier | go fallback package
registry() {
cat <<'EOF'
subfinder|projectdiscovery/subfinder|Recon|9.8|core|github.com/projectdiscovery/subfinder/v2/cmd/subfinder@latest
httpx|projectdiscovery/httpx|HTTP probing|17.4|core|github.com/projectdiscovery/httpx/cmd/httpx@latest
nuclei|projectdiscovery/nuclei|Vuln scanning|44.0|core|github.com/projectdiscovery/nuclei/v3/cmd/nuclei@latest
naabu|projectdiscovery/naabu|Port scanning|11.1|core|github.com/projectdiscovery/naabu/v2/cmd/naabu@latest
dnsx|projectdiscovery/dnsx|DNS|9.4|core|github.com/projectdiscovery/dnsx/cmd/dnsx@latest
katana|projectdiscovery/katana|Crawling|33.0|core|github.com/projectdiscovery/katana/cmd/katana@latest
notify|projectdiscovery/notify|Utility|6.1|extra|github.com/projectdiscovery/notify/cmd/notify@latest
interactsh-client|projectdiscovery/interactsh|OOB / blind|11.5|core|github.com/projectdiscovery/interactsh/cmd/interactsh-client@latest
tlsx|projectdiscovery/tlsx|TLS|10.5|core|github.com/projectdiscovery/tlsx/cmd/tlsx@latest
cdncheck|projectdiscovery/cdncheck|Recon|7.4|extra|github.com/projectdiscovery/cdncheck/cmd/cdncheck@latest
alterx|projectdiscovery/alterx|DNS|6.9|extra|github.com/projectdiscovery/alterx/cmd/alterx@latest
asnmap|projectdiscovery/asnmap|Recon|8.6|extra|github.com/projectdiscovery/asnmap/cmd/asnmap@latest
uncover|projectdiscovery/uncover|Recon|9.8|extra|github.com/projectdiscovery/uncover/cmd/uncover@latest
urlfinder|projectdiscovery/urlfinder|Crawling|6.1|extra|github.com/projectdiscovery/urlfinder/cmd/urlfinder@latest
proxify|projectdiscovery/proxify|Proxy|21.7|extra|github.com/projectdiscovery/proxify/cmd/proxify@latest
cvemap|projectdiscovery/cvemap|Vuln scanning|9.7|extra|github.com/projectdiscovery/cvemap/cmd/cvemap@latest
chaos-client|projectdiscovery/chaos-client|DNS|8.7|extra|github.com/projectdiscovery/chaos-client/cmd/chaos@latest
shuffledns|projectdiscovery/shuffledns|DNS|8.7|extra|github.com/projectdiscovery/shuffledns/cmd/shuffledns@latest
cloudlist|projectdiscovery/cloudlist|Recon|38.0|extra|github.com/projectdiscovery/cloudlist/cmd/cloudlist@latest
ffuf|ffuf/ffuf|Fuzzing|4.2|core|github.com/ffuf/ffuf/v2@latest
gobuster|OJ/gobuster|Fuzzing|3.6|core|github.com/OJ/gobuster/v3@latest
feroxbuster|epi052/feroxbuster|Fuzzing|6.5|core|-
amass|owasp-amass/amass|Recon|16.2|core|-
gau|lc/gau|URL discovery|3.4|core|github.com/lc/gau/v2/cmd/gau@latest
waybackurls|tomnomnom/waybackurls|URL discovery|3.6|core|github.com/tomnomnom/waybackurls@latest
anew|tomnomnom/anew|Utility|1.1|core|github.com/tomnomnom/anew@latest
httprobe|tomnomnom/httprobe|HTTP probing|3.5|core|github.com/tomnomnom/httprobe@latest
unfurl|tomnomnom/unfurl|Utility|3.8|core|github.com/tomnomnom/unfurl@latest
qsreplace|tomnomnom/qsreplace|Utility|1.1|core|github.com/tomnomnom/qsreplace@latest
dalfox|hahwul/dalfox|Vuln scanning|6.9|core|github.com/hahwul/dalfox/v2@latest
subjack|haccer/subjack|Vuln scanning|10.8|extra|github.com/haccer/subjack@latest
gowitness|sensepost/gowitness|Screenshots|48.2|extra|github.com/sensepost/gowitness@latest
EOF
}

go_registry() {
cat <<'EOF'
assetfinder|Recon|github.com/tomnomnom/assetfinder@latest|8.7|core
gf|Utility|github.com/tomnomnom/gf@latest|5.0|core
EOF
}

pipx_registry() {
cat <<'EOF'
dirsearch|Content discovery|core|25
arjun|Parameter discovery|core|25
wafw00f|WAF fingerprint|core|25
uro|URL dedup|extra|25
waymore|URL discovery|extra|25
EOF
}

# ---------------------------------------------------------------- plan output
if [[ $LIST_ONLY -eq 1 ]]; then
  echo
  echo "${C_B}Bug bounty VPS toolkit — install plan${C_RST}"
  echo
  {
    registry      | awk -F'|' '{printf "%s|%s|%s|%s|release\n",$1,$3,$5,$4}'
    go_registry   | awk -F'|' '{printf "%s|%s|%s|%s|go\n",$1,$2,$5,$4}'
    pipx_registry | awk -F'|' '{printf "%s|%s|%s|%s|pipx\n",$1,$2,$3,$4}'
  } | awk -F'|' '
      BEGIN {
        printf "%-22s %-21s %-6s %-9s %s\n","TOOL","CATEGORY","TIER","SOURCE","SIZE"
        printf "%-22s %-21s %-6s %-9s %s\n","----","--------","----","------","----"
      }
      {
        printf "%-22s %-21s %-6s %-9s %s MB\n",$1,$2,$3,$5,$4
        total+=$4; n++
      }
      END {
        printf "\n%d installable security tools: %.0f MB of downloads (~%.0f MB installed)\n", n, total, total*1.1
      }'
  echo "  apt scanners: nmap, masscan, sqlmap, nikto, whatweb  (~90 MB)"
  echo "  wordlists:    SecLists ~2.0 GB, nuclei-templates ~0.7 GB,"
  echo "                PayloadsAllTheThings ~0.1 GB, gf-patterns ~2 MB"
  echo
  echo "  Full install  : ~3.8 GB  (budget 5 GB)"
  echo "  --minimal     : ~0.8 GB"
  echo "  --no-wordlists: ~1.0 GB"
  echo
  exit 0
fi

# ---------------------------------------------------------------- preflight
if [[ $EUID -ne 0 ]]; then
  command -v sudo >/dev/null || die "run as root (sudo not found)"
  echo "Root required — re-running with sudo..."
  exec sudo -E bash "$0" "${ORIG_ARGS[@]}"
fi

[[ -r /etc/os-release ]] || die "cannot read /etc/os-release"
# shellcheck disable=SC1091
. /etc/os-release
case "${ID:-}" in
  debian|ubuntu|kali|linuxmint|pop) ;;
  *) die "unsupported distro '${ID:-unknown}'. This script targets Debian/Ubuntu/Kali." ;;
esac

if [[ $DRY -eq 1 ]]; then
  APP_DIR="$(mktemp -d)/bugbounty"
  printf '%s[dry-run]%s no system changes; scratch dir %s\n' "$C_Y" "$C_RST" "$APP_DIR"
fi

REAL_USER="${SUDO_USER:-$(id -un)}"
REAL_HOME="$(getent passwd "$REAL_USER" | cut -d: -f6)"
[[ -n "$REAL_HOME" ]] || REAL_HOME="/root"

mkdir -p "$APP_DIR" "$APP_DIR/.cache" "$BIN_DIR"
exec > >(tee -a "$APP_DIR/install.log") 2>&1

MANIFEST="$APP_DIR/install-manifest.tsv"
[[ -f "$MANIFEST" ]] || printf 'tool\tcategory\tsource\tbytes\n' > "$MANIFEST"

echo
echo "${C_B}bb-vps installer${C_RST}  |  distro: ${PRETTY_NAME:-$ID}  |  arch: $(uname -m)"
echo "App dir: $APP_DIR   Bin dir: $BIN_DIR   Mode: $([[ $MINIMAL -eq 1 ]] && echo minimal || echo full)"

[[ $REFRESH -eq 1 ]] && rm -rf "$APP_DIR/.cache"/* && ok "release cache cleared"

# ---------------------------------------------------------------- apt base
log "Base packages (apt)"
export DEBIAN_FRONTEND=noninteractive
BASE_PKGS=(
  ca-certificates curl wget git unzip jq
  python3 python3-pip python3-venv pipx
  nmap masscan sqlmap nikto whatweb
  dnsutils whois
)
if [[ $DRY -eq 1 ]]; then
  ok "would install: ${BASE_PKGS[*]}"
else
  apt-get update -qq || warn "apt-get update had issues; continuing"
  apt-get install -y -qq --no-install-recommends "${BASE_PKGS[@]}" \
    || warn "some apt packages failed; continuing"
  ok "base packages installed"
fi

# ---------------------------------------------------------------- github api
release_json() {
  local repo="$1" f="$APP_DIR/.cache/${repo//\//_}.json"
  if [[ -s "$f" ]]; then cat "$f"; return 0; fi
  local hdrs=(-H "User-Agent: bb-vps-installer" -H "Accept: application/vnd.github+json")
  [[ -n "${GITHUB_TOKEN:-}" ]] && hdrs+=(-H "Authorization: Bearer $GITHUB_TOKEN")
  if ! curl -fsSL --retry 2 --max-time 30 "${hdrs[@]}" \
        "https://api.github.com/repos/$repo/releases/latest" -o "$f" 2>/dev/null; then
    rm -f "$f"
    warn "GitHub API failed for $repo (rate limit? export GITHUB_TOKEN to fix)"
    return 1
  fi
  cat "$f"
}

asset_url() {
  local repo="$1" json u re
  json="$(release_json "$repo")" || return 1
  for re in '_linux_amd64\.zip$' '_linux_amd64\.tar\.gz$' '_linux_amd64\.tgz$' \
            '_linux_amd64$' '_linux_x86_64\.tar\.gz$' '_linux_x86_64\.zip$' \
            '_linux_x86_64$' '_Linux_x86_64\.tar\.gz$' '_Linux_x86_64\.zip$' \
            'x86_64-linux-[^/]*\.tar\.gz$' 'x86_64-linux-[^/]*\.zip$' \
            '-linux-x86_64\.tar\.gz$' '-linux-x86_64\.zip$' '-linux-x86_64$' \
            '-linux-amd64-.*\.tgz$' '-linux-amd64-.*\.tar\.gz$' \
            '-linux-amd64\.tar\.gz$' '-linux-amd64\.zip$' '-linux-amd64$' \
            'linux-amd64\.tar\.gz$' 'linux-amd64\.zip$' 'linux_64bit\.tar\.gz$' \
            'linux64\.tar\.gz$'; do
    u="$(jq -r --arg re "$re" '.assets[]? | select(.name|test($re;"i")) | .browser_download_url' <<<"$json" | head -1)"
    [[ -n "$u" && "$u" != "null" ]] && { printf '%s' "$u"; return 0; }
  done
  return 1
}

# ---------------------------------------------------------------- go toolchain
ensure_go() {
  [[ -x /usr/local/go/bin/go ]] && { export PATH="/usr/local/go/bin:$PATH"; return 0; }
  log "Go toolchain (needed for a few tools / fallback builds)"
  if [[ $DRY -eq 1 ]]; then ok "would install Go to /usr/local/go"; return 0; fi
  local ver
  ver="$(curl -fsSL --max-time 30 'https://go.dev/dl/?mode=json' | jq -r '.[0].version')"
  [[ -n "$ver" && "$ver" != "null" ]] || { warn "could not resolve Go version"; return 1; }
  curl -fsSL --retry 2 "https://go.dev/dl/${ver}.linux-amd64.tar.gz" | tar -C /usr/local -xz
  export PATH="/usr/local/go/bin:$PATH"
  ok "Go $(/usr/local/go/bin/go version | awk '{print $3}') installed"
}

go_install() {
  local pkg="$1" name="$2"
  ensure_go || return 1
  GOBIN="$BIN_DIR" CGO_ENABLED=0 go install -trimpath "$pkg"
  ok "$name built with go install"
}

# ---------------------------------------------------------------- binary install
record() {
  local name="$1" cat="$2" src="$3" path="$4"
  [[ -f "$path" ]] || return 0
  printf '%s\t%s\t%s\t%s\n' "$name" "$cat" "$src" "$(stat -Lc %s "$path")" >> "$MANIFEST"
}

install_release() {
  local name="$1" repo="$2" cat="$3" fb="$4"
  local url tmp file
  url="$(asset_url "$repo")" || {
    if [[ "$fb" != "-" ]]; then
      warn "no release asset for $name — falling back to go install"
      go_install "$fb" "$name" && record "$name" "$cat" "go:$fb" "$BIN_DIR/$name"
    else
      warn "no release asset for $name and no fallback — skipped"
    fi
    return 0
  }
  [[ $DRY -eq 1 ]] && { ok "would install $name <- $url"; return 0; }

  tmp="$(mktemp -d)"
  if ! curl -fsSL --retry 3 --max-time 300 "$url" -o "$tmp/dl"; then
    warn "download failed: $name"; rm -rf "$tmp"; return 0
  fi

  case "$url" in
    *.zip)
      mkdir -p "$tmp/x"
      unzip -q -o "$tmp/dl" -d "$tmp/x" || { warn "unzip failed: $name"; rm -rf "$tmp"; return 0; }
      ;;
    *.tar.gz|*.tgz)
      mkdir -p "$tmp/x"
      tar -xzf "$tmp/dl" -C "$tmp/x" || { warn "untar failed: $name"; rm -rf "$tmp"; return 0; }
      ;;
    *)
      install -m 0755 "$tmp/dl" "$BIN_DIR/$name"
      record "$name" "$cat" "$repo" "$BIN_DIR/$name"
      ok "$name"
      rm -rf "$tmp"
      return 0
      ;;
  esac

  file="$(find "$tmp/x" -type f -name "$name" | head -1)"
  if [[ -z "$file" ]]; then
    file="$(find "$tmp/x" -type f -perm -u+x ! -name '*.txt' ! -name '*.md' | head -1)"
  fi
  if [[ -z "$file" ]]; then
    warn "binary '$name' not found inside archive"; rm -rf "$tmp"; return 0
  fi

  install -m 0755 "$file" "$BIN_DIR/$name"
  record "$name" "$cat" "$repo" "$BIN_DIR/$name"
  ok "$name ($(hm "$(stat -c %s "$BIN_DIR/$name")"))"
  rm -rf "$tmp"
}

# ---------------------------------------------------------------- binaries
log "Security tool binaries"
n=0; total=0
while IFS='|' read -r name repo cat size tier fb; do
  [[ -z "$name" ]] && continue
  [[ $MINIMAL -eq 1 && "$tier" != "core" ]] && continue
  n=$((n+1))
  printf '  [%02d] %-20s ' "$n" "$name"
  install_release "$name" "$repo" "$cat" "$fb" || warn "$name failed"
done < <(registry)

log "Go-only tools"
while IFS='|' read -r name cat pkg size tier; do
  [[ -z "$name" ]] && continue
  [[ $MINIMAL -eq 1 && "$tier" != "core" ]] && continue
  if [[ -x "$BIN_DIR/$name" ]]; then ok "$name (already present)"; continue; fi
  printf '  %-20s ' "$name"
  [[ $DRY -eq 1 ]] && { ok "would go install $pkg"; continue; }
  if ! ensure_go; then warn "$name skipped (no Go toolchain)"; continue; fi
  GOBIN="$BIN_DIR" CGO_ENABLED=0 go install -trimpath "$pkg" 2>&1 | tail -2 \
    && { record "$name" "$cat" "go:$pkg" "$BIN_DIR/$name"; ok "$name"; } \
    || warn "$name failed"
done < <(go_registry)

if [[ $DRY -eq 0 && -d /usr/local/go ]]; then
  /usr/local/go/bin/go clean -modcache >/dev/null 2>&1 || true
  ok "Go module cache cleaned (frees ~300 MB)"
fi

# ---------------------------------------------------------------- python tools
log "Python tools (pipx, isolated venvs)"
export PIPX_HOME="$PIPX_HOME_DIR" PIPX_BIN_DIR="$BIN_DIR"
while IFS='|' read -r name cat tier size; do
  [[ -z "$name" ]] && continue
  [[ $MINIMAL -eq 1 && "$tier" != "core" ]] && continue
  printf '  %-20s ' "$name"
  if [[ $DRY -eq 1 ]]; then ok "would pipx install $name"; continue; fi
  if pipx install --force "$name" >/dev/null 2>&1; then
    record "$name" "$cat" "pipx:$name" "$BIN_DIR/$name"
    ok "$name"
  else
    warn "$name failed (pipx install $name)"
  fi
done < <(pipx_registry)

# ---------------------------------------------------------------- wordlists
clone_shallow() {
  local url="$1" dest="$2"
  if [[ -d "$dest/.git" ]]; then
    ok "$(basename "$dest") already cloned"
  elif [[ $DRY -eq 1 ]]; then
    ok "would clone $url -> $dest"
  else
    git clone --depth 1 --single-branch "$url" "$dest" 2>&1 | tail -2
  fi
}

if [[ $DO_WORDLISTS -eq 1 ]]; then
  log "Wordlists & payload collections"

  if dpkg -s seclists >/dev/null 2>&1 || [[ -d /usr/share/seclists ]]; then
    ok "SecLists already present (apt package or /usr/share/seclists)"
  elif apt-cache show seclists >/dev/null 2>&1; then
    [[ $DRY -eq 1 ]] && ok "would apt install seclists" \
      || { apt-get install -y -qq seclists && ok "SecLists (apt)" || warn "seclists apt install failed"; }
  else
    clone_shallow https://github.com/danielmiessler/SecLists.git "$APP_DIR/SecLists" \
      || warn "SecLists clone failed (network/disk?)"
    [[ -d "$APP_DIR/SecLists" ]] && ln -sfn "$APP_DIR/SecLists" /usr/share/seclists
  fi

  clone_shallow https://github.com/swisskyrepo/PayloadsAllTheThings.git "$APP_DIR/PayloadsAllTheThings" \
    || warn "PayloadsAllTheThings clone failed (network/disk?)"
  [[ -d "$APP_DIR/PayloadsAllTheThings" ]] && ln -sfn "$APP_DIR/PayloadsAllTheThings" /usr/share/payloadsallthethings

  log "Nuclei templates"
  if [[ $DRY -eq 1 ]]; then
    ok "would run: nuclei -update-templates"
  elif command -v runuser >/dev/null && [[ "$REAL_USER" != "root" ]]; then
    runuser -u "$REAL_USER" -- env HOME="$REAL_HOME" nuclei -update-templates -silent 2>&1 | tail -2 \
      && ok "templates updated for $REAL_USER" || warn "nuclei -update-templates failed; run it manually"
  else
    nuclei -update-templates -silent 2>&1 | tail -2 && ok "templates updated" || warn "nuclei template update failed"
  fi

  log "gf patterns"
  clone_shallow https://github.com/1ndianl33t/Gf-Patterns.git "$APP_DIR/gf-patterns" \
    || warn "gf patterns clone failed"
  if [[ -d "$APP_DIR/gf-patterns" ]] && [[ $DRY -eq 0 ]]; then
    mkdir -p "$REAL_HOME/.gf"
    cp -f "$APP_DIR"/gf-patterns/*.json "$REAL_HOME/.gf/" 2>/dev/null || true
    chown -R "$REAL_USER":"$REAL_USER" "$REAL_HOME/.gf" 2>/dev/null || true
    ok "patterns copied to $REAL_HOME/.gf"
  fi
else
  log "Wordlists skipped (--no-wordlists)"
fi

# ---------------------------------------------------------------- verify
if [[ $DO_VERIFY -eq 1 && $DRY -eq 0 ]]; then
  log "Verifying installed binaries"
  ok_count=0; fail_count=0
  while IFS= read -r name; do
    [[ -z "$name" ]] && continue
    p="$BIN_DIR/$name"
    [[ -x "$p" ]] || continue
    if timeout 8 "$p" -version >/dev/null 2>&1 || timeout 8 "$p" --version >/dev/null 2>&1 \
       || timeout 8 "$p" version >/dev/null 2>&1 || timeout 8 "$p" -h >/dev/null 2>&1; then
      ok_count=$((ok_count+1))
    else
      warn "$name did not respond to a version check (may still work)"
      fail_count=$((fail_count+1))
    fi
  done < <(awk -F'\t' 'NR>1{seen[$1]=1} END{for(k in seen) print k}' "$MANIFEST")
  ok "$ok_count tools respond, $fail_count need a manual look"
fi

# ---------------------------------------------------------------- report
log "Disk usage (measured)"
bin_bytes=0; bin_count=0
while IFS=$'\t' read -r _name bytes; do
  [[ -z "$_name" || -z "${bytes:-}" ]] && continue
  bin_bytes=$((bin_bytes + bytes)); bin_count=$((bin_count+1))
done < <(awk -F'\t' 'NR>1 && $4 ~ /^[0-9]+$/ {last[$1]=$4} END{for(k in last) printf "%s\t%s\n", k, last[k]}' "$MANIFEST")

app_bytes=$(du -sb "$APP_DIR" 2>/dev/null | cut -f1 || echo 0)
go_bytes=0; [[ -d /usr/local/go ]] && go_bytes=$(du -sb /usr/local/go | cut -f1)
pipx_bytes=0; [[ -d "$PIPX_HOME_DIR" ]] && pipx_bytes=$(du -sb "$PIPX_HOME_DIR" | cut -f1)

printf '\n  %-28s %s\n' "binaries ($bin_count unique)" "$(hm $bin_bytes)"
printf '  %-28s %s\n' "wordlists & repos"          "$(hm $app_bytes)"
printf '  %-28s %s\n' "Go toolchain"               "$(hm $go_bytes)"
printf '  %-28s %s\n' "pipx venvs"                 "$(hm $pipx_bytes)"
printf '  %-28s %s\n' "TOTAL (excl. apt packages)" "$(hm $((bin_bytes + app_bytes + go_bytes + pipx_bytes)))"

cat <<EOF

${C_B}Done.${C_RST} Manifests and logs:
  $MANIFEST
  $APP_DIR/install.log

  PATH note: everything is in $BIN_DIR (already on PATH).
  gf patterns: ~/.gf     nuclei templates: ~/.local/share/nuclei-templates
  SecLists: /usr/share/seclists     payloads: /usr/share/payloadsallthethings

  Quick smoke test:
    subfinder -d example.com -silent | httpx -silent | nuclei -silent

EOF
