#!/usr/bin/env bash
# =============================================================================
# Claude Desktop RTL Patch — macOS (Fixed)
# Based on: https://github.com/toboly/claude-desktop-rtl-patch-mac
# RTL logic from: https://github.com/shraga100/claude-desktop-rtl-patch
#
# Fixes vs original:
#   1. RTL JavaScript is now downloaded fresh from the upstream Windows repo
#      (shraga100) at runtime — includes LaTeX, tables, sidebar gradient, etc.
#   2. find -perm /111 instead of deprecated +111
#   3. Info.plist discovery is dynamic (not hardcoded paths)
# =============================================================================

set -euo pipefail

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
CYAN='\033[0;36m'; MAGENTA='\033[0;35m'; NC='\033[0m'

log()     { echo -e "  ${CYAN}[*] $1${NC}"; }
success() { echo -e "  ${GREEN}[+] $1${NC}"; }
warn()    { echo -e "  ${YELLOW}[!] $1${NC}"; }
step()    { echo -e "\n${MAGENTA}► $1${NC}"; }
die()     { echo -e "  ${RED}[✗] $1${NC}"; exit 1; }

CLAUDE_APP="/Applications/Claude.app"
RESOURCES="$CLAUDE_APP/Contents/Resources"
ASAR_PATH="$RESOURCES/app.asar"
TMP_DIR="/tmp/claude_rtl_$$"
PATCHED="/private/var/tmp/app.asar.patched"
RTL_JS=""

# ── Download and assemble latest RTL logic from upstream Windows repo ─────────
build_rtl_js() {
    step "Downloading latest RTL logic from upstream repo..."
    local CORE_URL="https://raw.githubusercontent.com/shraga100/claude-desktop-rtl-patch/main/src/rtl-core.js"
    local PAYLOAD_URL="https://raw.githubusercontent.com/shraga100/claude-desktop-rtl-patch/main/src/rtl-payload.js"

    local core payload
    core=$(curl -fsSL "$CORE_URL" 2>/dev/null) || die "Failed to download rtl-core.js — check internet connection"
    payload=$(curl -fsSL "$PAYLOAD_URL" 2>/dev/null) || die "Failed to download rtl-payload.js"

    # Strip the module.exports block from rtl-core.js (it's a Node.js export guard)
    core=$(echo "$core" | awk '/^if \(typeof module/{found=1} !found{print} /^\}/{found=0}')

    # Inline rtl-core.js into rtl-payload.js at the /*__RTL_CORE__*/ placeholder
    local merged
    merged=$(echo "$payload" | awk -v core="$core" '/\/\*__RTL_CORE__\*\//{print core; next}1')

    # Append the welcome banner
    RTL_JS="$merged
// --- CLAUDE PATCH WELCOME BANNER START ---
;(function() {
    'use strict';
    try {
        if (typeof document === 'undefined' || typeof localStorage === 'undefined') return;
        var FLAG_KEY = 'claude-rtl-patch-welcomed';
        var versionMatch = (navigator.userAgent || '').match(/Claude\/([\d.]+)/);
        var VERSION = versionMatch ? versionMatch[1] : '0';
        if (localStorage.getItem(FLAG_KEY) === VERSION) return;
        function show() {
            if (!document.body || document.getElementById('claude-rtl-welcome-banner')) return;
            var bar = document.createElement('div');
            bar.id = 'claude-rtl-welcome-banner';
            bar.dir = 'rtl';
            bar.style.cssText = 'position:fixed;top:12px;left:50%;transform:translateX(-50%);z-index:2147483647;background:#1f1f1f;color:#fff;border:1px solid #3a3a3a;border-radius:10px;padding:10px 14px;font:14px/1.4 system-ui,sans-serif;box-shadow:0 6px 20px rgba(0,0,0,.4);display:flex;gap:12px;align-items:center;max-width:560px';
            bar.innerHTML = '<span style=\"font-size:18px\">✓<\/span><span style=\"flex:1\">הפאטץ הוחל בהצלחה — תמיכת RTL פעילה על macOS.<\/span><button id=\"claude-rtl-banner-close\" style=\"background:transparent;color:#aaa;border:0;font-size:20px;cursor:pointer;padding:0 4px\" aria-label=\"close\">×<\/button>';
            document.body.appendChild(bar);
            document.getElementById('claude-rtl-banner-close').onclick = function() { localStorage.setItem(FLAG_KEY, VERSION); bar.remove(); };
        }
        if (document.readyState === 'loading') { document.addEventListener('DOMContentLoaded', show); } else { show(); }
    } catch(e) { console.error('[Claude Welcome Banner]', e); }
})();
// --- CLAUDE PATCH WELCOME BANNER END ---"

    local line_count
    line_count=$(echo "$RTL_JS" | wc -l | tr -d ' ')
    success "RTL payload assembled (${line_count} lines — upstream logic is current)."
}

# ── Python helper — SHA256 of the ASAR JSON header ───────────────────────────
PY_COMPUTE_HASH='
import sys, struct, hashlib
with open(sys.argv[1], "rb") as f:
    f.seek(12)
    size = struct.unpack("<I", f.read(4))[0]
    data = f.read(size)
print(hashlib.sha256(data).hexdigest())
'

# ── Prerequisites ─────────────────────────────────────────────────────────────
check_prerequisites() {
    step "Checking prerequisites..."
    [[ -d "$CLAUDE_APP" ]] || die "Claude Desktop not found at $CLAUDE_APP"
    [[ -f "$ASAR_PATH" ]]  || die "app.asar not found at $ASAR_PATH"
    command -v node    >/dev/null 2>&1 || die "Node.js required — brew install node"
    command -v npx     >/dev/null 2>&1 || die "npx required — install Node.js"
    command -v python3 >/dev/null 2>&1 || die "python3 required"
    command -v curl    >/dev/null 2>&1 || die "curl required"
    npx asar --version >/dev/null 2>&1 || die "asar not available — run: npm install -g asar"
    success "All prerequisites satisfied."
}

quit_claude() {
    step "Quitting Claude Desktop..."
    osascript -e 'tell application "Claude" to quit' 2>/dev/null || true
    sleep 1; pkill -x "Claude" 2>/dev/null || true; sleep 1
    success "Claude stopped."
}

# Finder copy — bypasses macOS TCC / com.apple.macl restrictions
finder_copy() {
    local src="$1" dst_dir="$2" final_name="$3"
    osascript << APPLE 2>/dev/null
tell application "Finder"
    try
        set ex to (POSIX file "${dst_dir}${final_name}") as alias
        delete ex
    end try
    set newf to duplicate (POSIX file "${src}") to ((POSIX file "${dst_dir}") as alias)
    set name of newf to "${final_name}"
end tell
APPLE
}

build_patched_asar() {
    step "Phase 1: Extracting ASAR..."
    rm -rf "$TMP_DIR"
    npx asar extract "$ASAR_PATH" "$TMP_DIR"

    step "Phase 2: Injecting RTL JavaScript..."
    local injected=0
    local targets=()

    # Target 1: preload script
    [[ -f "$TMP_DIR/.vite/build/mainView.js" ]] && targets+=("$TMP_DIR/.vite/build/mainView.js")

    # Target 2: main renderer bundle — find recursively (handles assets/ subdir)
    while IFS= read -r f; do
        targets+=("$f")
    done < <(find "$TMP_DIR/.vite/renderer/main_window" -name "MainWindowPage-*.js" 2>/dev/null)

    # Fallback if pattern didn't match (e.g. Claude renamed the bundle)
    if [[ ${#targets[@]} -lt 2 ]]; then
        warn "MainWindowPage pattern not found — scanning renderer directory..."
        while IFS= read -r f; do
            local bn; bn=$(basename "$f")
            [[ "$bn" == main-* ]] && continue
            targets+=("$f")
        done < <(find "$TMP_DIR/.vite/renderer/main_window" -name "*.js" 2>/dev/null)
    fi

    for js_file in "${targets[@]}"; do
        [[ -f "$js_file" ]] || continue
        grep -q "CLAUDE RTL PATCH" "$js_file" 2>/dev/null && { log "Already patched: $(basename "$js_file")"; continue; }
        local tmp; tmp=$(mktemp)
        {
            printf '// --- CLAUDE RTL PATCH START ---\n'
            printf '%s\n' "$RTL_JS"
            printf '// --- CLAUDE RTL PATCH END ---\n'
            cat "$js_file"
        } > "$tmp"
        mv "$tmp" "$js_file"
        log "Injected RTL into: $(basename "$js_file")"
        injected=$((injected + 1))
    done

    [[ $injected -gt 0 ]] && success "Injected into $injected file(s)." \
        || warn "No new files to inject (may already be patched)."

    step "Phase 3: Repacking ASAR..."
    npx asar pack "$TMP_DIR" "$PATCHED" --unpack "{*.node,spawn-helper}"
    rm -rf "$TMP_DIR"
    success "Packed to $PATCHED ($(du -sh "$PATCHED" | cut -f1))"
}

install_patch() {
    check_prerequisites
    build_rtl_js
    quit_claude
    build_patched_asar

    step "Phase 4: Computing hashes..."
    local old_hash new_hash
    old_hash=$(python3 - "$ASAR_PATH" <<< "$PY_COMPUTE_HASH")
    new_hash=$(python3 - "$PATCHED"   <<< "$PY_COMPUTE_HASH")
    log "Old hash: $old_hash"
    log "New hash: $new_hash"

    step "Phase 5: Installing patched ASAR via Finder..."
    finder_copy "$PATCHED" "$RESOURCES/" "app.asar"
    [[ -f "$ASAR_PATH" ]] || die "Failed to install app.asar — Finder copy failed"
    success "app.asar installed."

    step "Phase 6: Updating integrity hashes (dynamic discovery)..."
    local tmp_plist_dir; tmp_plist_dir=$(mktemp -d)
    local updated=0

    # Find ALL Info.plist files in the bundle that contain the old hash
    while IFS= read -r plist; do
        grep -q "$old_hash" "$plist" 2>/dev/null || continue
        local fname; fname="plist_$(echo "$plist" | md5sum | cut -c1-8).plist"
        sed "s/$old_hash/$new_hash/g" "$plist" > "$tmp_plist_dir/$fname"
        finder_copy "$tmp_plist_dir/$fname" "$(dirname "$plist")/" "Info.plist"
        log "Updated: $(dirname "$plist" | sed "s|$CLAUDE_APP/||")"
        updated=$((updated + 1))
    done < <(find "$CLAUDE_APP" -name "Info.plist" -type f 2>/dev/null)

    rm -rf "$tmp_plist_dir"
    if [[ $updated -gt 0 ]]; then
        success "Updated $updated plist file(s)."
    else
        warn "No plists updated — hash not found. Claude may fail to start if the hash format changed."
    fi

    step "Phase 7: Re-signing app bundle..."
    resign_app
}

resign_app() {
    # Sign all Mach-O binaries (use /111 — any execute bit — not deprecated +111)
    find "$CLAUDE_APP" -type f \( -name "*.dylib" -o -perm /111 \) | while IFS= read -r f; do
        file "$f" 2>/dev/null | grep -q "Mach-O" && \
            codesign --sign - --force "$f" 2>/dev/null && log "Signed: $(basename "$f")"
    done

    # Frameworks
    find "$CLAUDE_APP" -name "*.framework" | while IFS= read -r fw; do
        codesign --sign - --force --deep "$fw" 2>/dev/null
    done

    # Helper .app bundles
    find "$CLAUDE_APP" -name "*.app" -not -path "$CLAUDE_APP" | while IFS= read -r a; do
        codesign --sign - --force --deep "$a" 2>/dev/null
    done

    # Full bundle — last
    codesign --sign - --force --deep "$CLAUDE_APP" 2>/dev/null
    codesign -v "$CLAUDE_APP" 2>/dev/null \
        && success "App bundle re-signed successfully." \
        || warn "Re-signing done (validation warning is normal with ad-hoc signatures)."

    echo ""
    echo -e "${GREEN}╔══════════════════════════════════════════════════╗${NC}"
    echo -e "${GREEN}║   RTL patch installed successfully!               ║${NC}"
    echo -e "${GREEN}║   Open Claude Desktop — Hebrew/Arabic now works  ║${NC}"
    echo -e "${GREEN}╚══════════════════════════════════════════════════╝${NC}"
    echo ""
    echo -e "${YELLOW}  ⚠️  Re-run this script after each Claude Desktop update.${NC}"
    echo ""
}

# ── Main ──────────────────────────────────────────────────────────────────────
echo ""
echo -e "${CYAN}╔══════════════════════════════════════════════════╗${NC}"
echo -e "${CYAN}║   Claude Desktop RTL Patch — macOS (Fixed)       ║${NC}"
echo -e "${CYAN}╚══════════════════════════════════════════════════╝${NC}"
echo ""
echo "  1) Install / Re-apply RTL patch"
echo "  2) How to restore original"
echo "  3) Exit"
echo ""
read -rp "  Select option [1-3]: " CHOICE

case "$CHOICE" in
    1)
        read -rp "  This modifies Claude Desktop files. Continue? [y/N]: " C
        [[ "$C" =~ ^[Yy]$ ]] || { echo "Aborted."; exit 0; }
        install_patch
        ;;
    2)
        echo ""
        echo -e "${YELLOW}  To restore: download Claude Desktop from https://claude.ai/download${NC}"
        echo -e "${YELLOW}  and drag the .app over /Applications/Claude.app${NC}"
        echo ""
        ;;
    3) echo "Bye."; exit 0 ;;
    *) die "Invalid option." ;;
esac
