# Bug bounty VPS toolkit

Two different numbers get confused here, so this file separates them:

1. **434** — tools exposed to the AI agent in this session (the MCP catalog).
2. **44** — actual security binaries you can install on a VPS, which is what the
   installer in this folder sets up.

---

## 1. What the 434 tools are

These are API tools exposed to the agent, not packages you can `apt install`:

| Namespace | Tools | What it does | Installable on a VPS? |
|---|---:|---|---|
| `caido` | 86 | Drive the Caido web proxy: history, Replay, Automate, WebSockets, findings, scopes | Caido is a separate proxy product (download from caido.io, licensing applies) |
| `rea` | 274 | Reverse engineering: native binaries, managed code, JavaScript, firmware, decompilation | No — internal to this harness |
| `obscura` | 38 | Browser automation for pages | No — internal to this harness |
| `playwright` | 24 | Browser automation (navigate, click, type, evaluate) | Yes — `npm i playwright` + browsers |
| `opencode` | 8 | Session/worktree/model management | Harness utility |
| `headroom` | 3 | Context compression | Harness utility |
| `multikey` | 1 | Account/key rotation | Harness utility |
| **Total** | **434** | | |

Breakdown: **422** security-related tools, **12** workflow utilities.
Of the 422, only Playwright (24) and Caido (86) exist as standalone software.
The other 312 (`rea` + `obscura`) are not public packages — you cannot install
them on a VPS, and this repo does not try to.

So "install everything" in practice means the **CLI/OSINT toolkit below: 44 tools**.

---

## 2. What the installer actually installs

`install.sh` installs **39 tools** from upstream releases plus **5 scanners from apt**
(nmap, masscan, sqlmap, nikto, whatweb), for **44 total**.

| Category | Tools |
|---|---|
| Recon / subdomains | subfinder, amass, assetfinder, asnmap, cdncheck, cloudlist, uncover, chaos-client |
| DNS | dnsx, tlsx, shuffledns, alterx |
| HTTP probing | httpx, httprobe |
| Port scanning | naabu, masscan, nmap |
| Crawling / URLs | katana, gau, waybackurls, urlfinder, waymore |
| Fuzzing / content discovery | ffuf, gobuster, feroxbuster, dirsearch |
| Parameter discovery | arjun |
| Vuln scanning | nuclei, dalfox, subjack, nikto, sqlmap, whatweb, cvemap |
| WAF fingerprint | wafw00f |
| OOB / blind testing | interactsh-client |
| Screenshots | gowitness |
| Proxy | proxify |
| Utilities | anew, unfurl, qsreplace, gf, uro, notify |

Wordlists / payloads (optional, see flags):

- SecLists → `/usr/share/seclists`
- PayloadsAllTheThings → `/usr/share/payloadsallthethings`
- nuclei templates → `nuclei -update-templates`
- gf patterns → `~/.gf`

---

## 3. Storage (measured, not estimated)

Sizes come from the actual GitHub release assets and this machine's installed copy:

| Component | Size |
|---|---:|
| 39 tool binaries | **530 MB** download, **~583 MB** installed |
| 5 apt scanners | ~90 MB |
| Go toolchain (needed for assetfinder, gf) | ~250 MB installed (~80 MB download) |
| pipx venvs (dirsearch, arjun, wafw00f, ...) | ~100 MB |
| SecLists (shallow clone) | ~2.0 GB |
| nuclei-templates | ~0.7 GB |
| PayloadsAllTheThings | ~0.1 GB |
| gf-patterns | ~2 MB |
| **Full install** | **~3.8 GB** |

Plan for **5 GB** to be safe (logs, updates, scan output, temp files).

| Mode | Rough total |
|---|---:|
| `--minimal` (core tools, no wordlists) | ~0.8 GB |
| `--no-wordlists` (all tools, no SecLists/payloads) | ~1.0 GB |
| full | ~3.8 GB |

Recommended VPS: **2 vCPU, 2 GB RAM, 20–25 GB disk**. Nuclei and amass are the
memory-hungry ones; 1 GB RAM works for light use but will swap during big scans.

---

## 4. Usage

```bash
# on the VPS, from this folder
sudo bash install.sh --list      # show the plan + sizes, change nothing
sudo bash install.sh             # full install
sudo bash install.sh --minimal   # lean core only
sudo bash install.sh --no-wordlists
sudo bash install.sh --refresh   # ignore cached release metadata
sudo bash install.sh --dry-run   # print actions, touch nothing
```

Optional: `export GITHUB_TOKEN=ghp_xxx` before running. The installer resolves
latest release URLs through the GitHub API (60 requests/hour unauthenticated,
~32 requests per run). If the limit is hit, it falls back to `go install`
automatically — slower and ~2x larger binaries, but it still finishes.

Supported distros: Debian 11/12, Ubuntu 22.04/24.04, Kali, Linux Mint, Pop!\_OS.
It re-runs itself under `sudo` if needed, and is safe to run twice (it upgrades
in place instead of duplicating).

---

## 5. Layout after install

| Path | Contents |
|---|---|
| `/usr/local/bin` | all 39 binaries |
| `/opt/bugbounty` | wordlists, repos, install log, manifest |
| `/opt/bugbounty/install-manifest.tsv` | every tool + measured bytes + source |
| `/opt/bugbounty/install.log` | full run log |
| `/opt/pipx` | Python tool venvs |
| `/usr/local/go` | Go toolchain |
| `~/.gf` | gf patterns |
| `~/.local/share/nuclei-templates` | nuclei templates |

Smoke test after install:

```bash
subfinder -d example.com -silent | httpx -silent | nuclei -silent
```

---

## 6. Notes

- The installer only installs software. It does not send traffic to any target.
  Run the tools only against assets inside your program's scope.
- `feroxbuster` and `amass` have no `go install` fallback (Rust / large module),
  so they depend on their release asset.
- If a tool fails, the run continues and reports it; check
  `/opt/bugbounty/install.log`.
- The final disk report is computed from real file sizes, so you can verify the
  numbers above on your own machine.
