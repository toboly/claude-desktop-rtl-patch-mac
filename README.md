# Claude Desktop RTL Patch — macOS

> **macOS port** of the [Windows RTL patch by shraga100](https://github.com/shraga100/claude-desktop-rtl-patch)

Adds smart **Hebrew / Arabic (RTL)** support to [Claude Desktop](https://claude.ai/download) on macOS.

- Input box switches direction automatically as you type
- Hebrew/Arabic responses are right-aligned; code blocks stay LTR
- Survives UI streaming (MutationObserver-based)
- No external servers, no data collection

---

## ⚠️ Disclaimer

This patch modifies Claude Desktop's internal files without Anthropic's authorization.  
It may violate Anthropic's Terms of Service and could cause your account to be terminated.  
Use at your own risk. The authors take no responsibility for any consequences.

After each Claude Desktop update you must re-run the script.

---

## Requirements

| Tool | Install |
|------|---------|
| [Claude Desktop](https://claude.ai/download) | Download & install |
| [Node.js](https://nodejs.org) (v16+) | `brew install node` or download |
| `asar` npm package | `npm install -g asar` |

---

## Installation

### One-liner (recommended)

```bash
curl -fsSL https://raw.githubusercontent.com/toboly/claude-desktop-rtl-patch-mac/main/patch.sh | bash
```

### Manual

```bash
git clone https://github.com/toboly/claude-desktop-rtl-patch-mac.git
cd claude-desktop-rtl-patch-mac
chmod +x patch.sh
./patch.sh
```

Select **1** and confirm with **y**.

---

## How it works

macOS protects app bundles with `com.apple.macl` — a kernel-level access control that blocks even `sudo cp` from overwriting files. This patch uses the **Finder API via AppleScript** to copy files, which has the necessary system permissions.

| Step | What happens |
|------|-------------|
| 1 | Extracts `app.asar` using `npx asar` |
| 2 | Injects RTL JavaScript into `mainView.js` (preload) and the main renderer bundle |
| 3 | Repacks the ASAR (keeping native `.node` modules unpacked) |
| 4 | Computes new SHA-256 hash of the ASAR header |
| 5 | Installs patched ASAR via Finder (bypasses `com.apple.macl`) |
| 6 | Updates integrity hashes in all `Info.plist` files via Finder |
| 7 | Re-signs the entire app bundle with an ad-hoc signature |

### Why Info.plist?

Claude Desktop on macOS stores the expected ASAR hash in `Info.plist` files across the app bundle (main app + all Helper processes). If the hash doesn't match the actual ASAR, Electron refuses to start with:

```
FATAL: Integrity check failed for asar archive (old_hash vs new_hash)
```

The patch updates all affected plists automatically.

### Why re-sign?

Patching the ASAR invalidates Anthropic's original Apple code signature. macOS also enforces that all binaries loaded into a process share the same Team ID — if the main executable and a framework have different Team IDs, `dyld` refuses to load it with:

```
code signature not valid for use in process: mapping process and mapped file have different Team IDs
```

The patch re-signs every Mach-O binary, framework, and helper bundle with a local **ad-hoc** signature (`-`). This gives all components a consistent Team ID and satisfies macOS's loader requirements, while keeping the app fully functional.

---

## Restore / Uninstall

There is no automatic restore because we cannot keep a backup copy inside `/Applications`.

To restore the original Claude Desktop:
1. Download the latest Claude Desktop from [claude.ai/download](https://claude.ai/download)
2. Drag the new `.dmg` app over `/Applications/Claude.app`

---

## After a Claude Desktop Update

After each update, Claude replaces its app bundle with a fresh, unpatched version. Just re-run the script:

```bash
./patch.sh
# select 1
```

Or with the one-liner:

```bash
curl -fsSL https://raw.githubusercontent.com/toboly/claude-desktop-rtl-patch-mac/main/patch.sh | bash
```

---

## Differences from the Windows version

| Feature | Windows | macOS (this repo) |
|---------|---------|-------------------|
| ASAR injection | ✅ | ✅ |
| Hash patch | In `claude.exe` binary | In `Info.plist` files |
| Re-signing | ❌ Not needed | ✅ Ad-hoc (`codesign -s -`) |
| Certificate swap | `cowork-svc.exe` (Windows only) | ❌ Not needed |
| WCO titlebar fix | ✅ Windows-specific | ❌ Not needed |
| File write method | `takeown` + `icacls` | Finder API (AppleScript) |

---

## Credits

- RTL JavaScript logic by [shraga100](https://github.com/shraga100/claude-desktop-rtl-patch)
- macOS port and Finder bypass technique by [Yossi Tobol](https://github.com/toboly)

---

## License

MIT
