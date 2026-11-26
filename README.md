# KAWAI連連看2 — Unofficial Remastered (Releases & CI)

Automated release packaging repository for **[hmtheboy154/llk2-re](https://github.com/hmtheboy154/llk2-re)** (`remastered` branch).

Official releases ship **`llk2-launcher`** (Qt 6 Launcher & Mod Pack Studio) and **`llk2-qt`** (primary Qt 6 desktop frontend), keeping downloads straightforward for end users and completely free of `GPL-3.0` (`llk2-bui`) dependencies.

---

## Release Artifacts

| Platform | Package | Entrypoint | Default User Data Dir |
|---|---|---|---|
| **Linux (`x86_64`)** | `KAWAI-LLK2-Remastered-<ver>-x86_64.AppImage` | `llk2-launcher` *(pass `--qt` for `llk2-qt`)* | `~/.local/share/llk2` (`$XDG_DATA_HOME/llk2`) |
| **Linux (`aarch64` / ARM64)** | `KAWAI-LLK2-Remastered-<ver>-aarch64.AppImage` | `llk2-launcher` *(pass `--qt` for `llk2-qt`)* | `~/.local/share/llk2` (`$XDG_DATA_HOME/llk2`) |
| **Windows 10/11 (`x64`)** | `KAWAI-LLK2-Remastered-<ver>-windows-x64.zip` | `llk2-launcher.exe` *(self-contained DLLs + embeddable Python 3)* | `%APPDATA%\llk2` |
| **Windows 10/11 (`arm64`)** | `KAWAI-LLK2-Remastered-<ver>-windows-arm64.zip` | `llk2-launcher.exe` *(self-contained DLLs + embeddable Python 3)* | `%APPDATA%\llk2` |

> [!NOTE]
> **Upgrading without losing data:** Neither package includes `portable.txt` by default, so your extracted `assets/`, `mods/`, `config.json`, and `scores.json` stay safely in your user data folder when replacing the AppImage or zip with a newer version.
> To opt into **Portable Mode**, simply create an empty `portable.txt` file right beside the `.AppImage` or `llk2-launcher.exe`.

> [!IMPORTANT]
> **Original game assets are not bundled:** Open **`llk2-launcher` → Assets & Mods** and drag-and-drop your own copy of `D4s.exe` (`v1.02`) or `lianliankan2.ExE` (`v1.00-cn`) (or a `.zip` containing it) to extract assets locally. See [`docs/ASSETS.md`](https://github.com/hmtheboy154/llk2-re/blob/remastered/docs/ASSETS.md).

### Windows SmartScreen Note

Windows release `.exe` binaries are unsigned open-source builds produced directly by GitHub Actions. On first launch, Windows SmartScreen may prompt *"Windows protected your PC"* — click **More info → Run anyway**. Every release publishes `SHA256SUMS.txt` and GitHub Build Provenance Attestations so downloads can be independently verified.

---

## Cutting a Release

### Option 1 — Push a Version Tag
```bash
git tag -s v1.0.0 -m "Release v1.0.0"
git push origin v1.0.0
```
GitHub Actions builds both the Linux AppImage (inside `ubuntu:22.04` for wide glibc 2.35+ compatibility) and the Windows x64 `.zip` (via MSYS2 `UCRT64`), runs core tests and standalone smoke tests, generates `SHA256SUMS.txt`, attests build provenance, and publishes the GitHub Release.

### Option 2 — Manual Workflow Dispatch
Go to **Actions → Build & Publish Release → Run workflow**:
- **`tag`**: Release tag to create & publish (e.g. `v1.0.0`), or leave empty for a test build without publishing.
- **`source_ref`**: Branch, tag, or commit SHA in `hmtheboy154/llk2-re` (defaults to `remastered`).
- **`prerelease`**: Mark as pre-release if desired.
- **`publish_release`**: Uncheck to run a CI build & smoke test without creating a tag or release.

---

## Building Packages Locally

- **Linux AppImage:**
  ```bash
  ./packaging/linux/build_appimage.sh /path/to/llk2-re ./dist v1.0.0
  ```
- **Windows 64-bit Zip (inside MSYS2 `UCRT64` for `x64`, or `CLANGARM64` for `arm64`):**
  ```bash
  ./packaging/windows/build_windows_zip.sh /path/to/llk2-re ./dist v1.0.0
  ```

---

## License

The CI workflows and packaging scripts in this repository are released under **[CC0-1.0 Universal](LICENSE)**.
Bundled third-party runtimes in release artifacts (Qt 6, SDL, GeneralUser GS SoundFont, MinGW-w64 runtime, Python Embeddable) remain under their respective upstream licenses.
