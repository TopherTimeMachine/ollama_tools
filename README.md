# ollama_tools

Utils for managing [Ollama](https://ollama.com) on your machine—stopping the service, unloading models from memory, and freeing RAM when the app keeps running in the background.


## Requirements

- macOS (scripts under `osx/` today; other platforms may be added later)
- Bash
- `sudo` for launchd unload and process termination (you will be prompted)

## Scripts

### macOS (`osx/bin/`)

#### `ollama-unload.sh`

Fully stops Ollama and tries to free memory used by loaded models. It prints memory usage before and after, then a short summary of how much RAM was freed.

It runs in order:

1. **Memory (before)** — snapshots system RAM and Ollama process usage.
2. **`ollama stop`** — if the Ollama CLI is on your `PATH`, asks Ollama to shut down gracefully.
3. **Launchd** — unloads known Ollama jobs if their plist files exist:
   - `/Library/LaunchDaemons/com.ollama.ollama.plist`
   - `/Library/LaunchAgents/com.ollama.ollama.plist`
   - `~/Library/LaunchAgents/com.ollama.ollama.plist`
4. **Processes** — finds any remaining `ollama` processes, sends `TERM`, waits two seconds, then `KILL -9` if needed.
5. **Memory (after)** — same snapshots as step 1, plus a **Memory freed** summary.

**Memory reporting**

- **System memory** — reads `vm_stat` and reports total RAM, approximate available memory (free + inactive + speculative pages), and active, wired, and compressor usage. This is a coarse system-wide view, not a perfect match for Activity Monitor.
- **Ollama memory** — finds running Ollama-related processes (excluding this script), lists each PID with RSS, and prints the total RSS across those processes.
- **Memory freed** — compares before and after:
  - **System available** — how much more (or less) approximate available RAM the machine has. A positive value means more RAM is available after the unload.
  - **Ollama RSS** — how much resident memory Ollama processes released. A positive value means Ollama was using less RAM after the unload.

Other apps can allocate memory while Ollama shuts down, so system available may move less than Ollama RSS even when the unload worked. Use both lines to see the full picture.

**Usage**

```bash
# From the repo root
bash osx/bin/ollama-unload.sh

# Or make it executable and run directly
chmod +x osx/bin/ollama-unload.sh
./osx/bin/ollama-unload.sh
```

**Install on your PATH**

Pick a directory that is already on your `PATH`, or create one and add it in your shell profile (`~/.zprofile` or `~/.bash_profile`):

```bash
export PATH="$HOME/bin:$PATH"
```

Common locations on macOS:

| Location | Notes |
|----------|--------|
| `~/bin` | Good default for your own scripts: no `sudo`, you own the directory. Create it if missing: `mkdir -p ~/bin`. |
| `~/.local/bin` | Same idea; add to `PATH` if it is not there already. |
| `/opt/homebrew/bin` | **Homebrew on Apple Silicon (M1+).** Homebrew adds this via `brew shellenv` in `~/.zprofile`. Prefer `~/bin` for ad‑hoc scripts; this dir is mainly for `brew install` binaries. |
| `/usr/local/bin` | **Homebrew on Intel Macs** (default prefix). Also used for other tools on older setups; may need `sudo` if you install here manually. |

Symlink from the repo (keeps one copy; updates when you `git pull`):

```bash
mkdir -p ~/bin
ln -sf /path/to/ollama_tools/osx/bin/ollama-unload.sh ~/bin/ollama-unload
chmod +x ~/bin/ollama-unload
```

Replace `/path/to/ollama_tools` with where you cloned this repo. Then run:

```bash
ollama-unload
```

To use a different command name, change the symlink target filename (e.g. `~/bin/ollama-unload.sh`).

**When to use it**

- Ollama is still using GPU/RAM after you quit the app or unload models in the UI.
- You want a one-shot “stop everything Ollama-related” without hunting plists and PIDs yourself.
- You are debugging or reinstalling and need launchd jobs cleared.

**Notes**

- Memory snapshots run even when Ollama is not running (Ollama RSS will be zero and the freed summary will reflect that).
- Skips `ollama stop` quietly if the CLI is not installed; launchd and process cleanup still run.
- Uses `sudo` for `launchctl` and `kill`; you need permission to administer those jobs and processes.
- Ollama may start again on login if you reinstall or re-enable its launch agent—this script only stops what is running now.

