# AGENTS.md

## What this repo is

Windows-centric OBS → Redis → Bilibili pipeline. There is no build step, package manager, automated test suite, lint, or CI. Deliverables are PowerShell 5.1+ scripts/modules and OBS Python scripts, plus Chinese docs.

`docker/uploader` is legacy (old biliup 0.2.2, disabled `biliup:upload-list` flow); do not treat it as current architecture.

Local deployment paths and values are in gitignored `MEMORY.md` and `.opencode/skills/`; this file uses placeholders that must be resolved from those local files on this machine.

## OpenSpec workflow

- Evaluate every new requirement before implementing it. If it changes observable behavior, create or update an OpenSpec change under `openspec/changes/` and drive implementation from its `tasks.md`.
- Use the local `openspec-cn` CLI for all OpenSpec work (on this machine, the install path is in local `MEMORY.md`). Do not use `npx @fission-ai/openspec` or the upstream `openspec` command.
- Validate each change with `openspec-cn validate <change> --strict`. Do not archive a change until the user accepts it.
- Pure documentation, formatting, or internal refactors that do not change spec-level behavior must still be evaluated; record why no spec delta is needed, or set `skip_specs: true` when the change workflow allows it.

## Current data flow

- Producers push JSON `{"filename":"...","bvid":"BV..."}` with `RPUSH` to `biliup:render-list`: `obs_scripts/handle_stop.py`, `win_scripts/enqueue_render.ps1`, or `Split-Video ... | Add-UploadQueue ...`. OBS reads profile choices from `<RecFilePath>\.biliup\profiles.json` (`<SOURCE_DIR>\.biliup\profiles.json`) and writes the selected Bilibili UID as optional `profile`; Node-RED profile mapping is still pending.
- OBS auto-enqueue requires both the local `plugin_enabled` property and Redis `biliup:plugin-enabled`. The local switch only affects that OBS instance.
- The consumer is an external Node-RED flow `biliup 直传 v2` (older docs call it `biliup 直接 v2`) on the NAS, not in this repo. It resolves leaf filenames under `SOURCE_DIR` (the NAS source directory; Windows uses the mapped drive), runs `biliup append` with `cookies.json`, and pushes failures to `biliup:upload-failed`.
- Despite the name, `biliup:render-list` is the direct-upload queue. `biliup:upload-list` and `biliup:render-failed` are legacy.
- Do not run `render_video.ps1` against production Redis: it `BLPOP`s the same `biliup:render-list` and would consume direct-upload tasks into the legacy renderer. `upload_video.ps1` is likewise historical.
- Root `README.md` quick-start/worker sections are stale. Trust `docs/architecture.md` "当前直接上传流程" and `win_scripts/README.md`; treat sections labeled 历史 and deployment notes about render/upload workers as historical.
- Known drift: `enqueue_render.ps1` writes absolute Windows paths, but Node-RED expects a leaf filename. Prefer `Add-UploadQueue` (defaults: `-QueueKey biliup:render-list`, `-FileNameStyle Leaf`) or fix `enqueue_render.ps1`.
- `Add-UploadQueue` verifies each local file exists, writes only `filename` + `bvid` unless `-Profile` or `-Metadata` is passed, and `-WhatIf` previews without touching Redis. Split outputs must live under `SOURCE_DIR` before enqueueing.
- Enqueueing is a production action: a successful `RPUSH` to `biliup:render-list` triggers a real Node-RED upload. Use `-WhatIf`/`-DryRun` and a test Redis when experimenting.

## Node-RED (NAS)

Node-RED is external to this repo but is the production consumer of `biliup:render-list`.

- Local deployment values (SSH host, container, web URL, data dir, auth) live in `node_red/deployment.local.json` (gitignored); never commit it. `adminAuth` protects the editor/admin API; `httpNodeAuth` protects HTTP nodes and uibuilder. Credentials are not in this repo — ask the user or read the local deployment file.
- Production tab: `biliup 直传 v2` (see local `node_red/manifest.json` for its ID). It `BLPOP`s `biliup:render-list` with no timeout and no switch check, runs `<SOURCE_DIR>/biliup` (v1.3.4) with `-u <SOURCE_DIR>/cookies.json`, uploads `<base>_split_N.<ext>` as parts, sets/clears `biliup:processing:uploading`, pushes failures to `biliup:upload-failed`, and sends WeChat notifications. It ignores `profile`, `bvidProfiles`, and both `biliup:plugin-enabled` / `biliup:upload-enabled` switches.
- `node_red/flows` and `node_red/global.json` use placeholders such as `__NAS_HOST__`, `__SOURCE_DIR__`, `__WECHAT_WXID_*__`; actual values come from the two local overlay files above.
- Legacy `biliup` tab: its `biliup:upload-list` BLPOP nodes are individually disabled (`"d": true`); do not re-enable them. The tab also contains the uibuilder node that serves `/biliup/`, so do not delete the whole tab.
- Installed palette nodes: `node-red-contrib-redis@1.4.0`, `node-red-contrib-home-assistant-websocket@0.75.0`, `node-red-contrib-uibuilder@7.4.3`.
- Repo-managed assets live in `node_red/` (`flows/` by tab, `global.json`, `uibuilder/biliup/src`, `package.json`, `manifest.json`). Use `node_red/scripts/Test-NodeRed.ps1`, `Export-NodeRed.ps1`, and `Deploy-NodeRed.ps1`; do not hand-edit `/data/flows.json`.
- Deploy is DryRun by default; `-Apply` requires explicit user confirmation and an idle upload queue. Global/config changes need `-IncludeGlobal` / `-AllowConfigChanges`, package changes need `-InstallDeps`, and tab deletion is intentionally not automated. Backups and rollback live under `node_red/backups/`.
- Sensitive values are placeholders in repo flow files; real values live in `node_red/secrets.local.json` (gitignored). Never commit `flows_cred.json`, cookie files, credentials, or `secrets.local.json`.
- Local-only runbook: `.opencode/skills/node-red/SKILL.md` (gitignored; contains private deployment details, never commit). Public runbook: `node_red/README.md`; load the local `node-red` skill before changing flows.

## Verification

There is no repo-wide automated test suite. Minimum checks after edits:

```powershell
# Parse every PowerShell script without executing it
$errs = @()
Get-ChildItem -Recurse -Include *.ps1,*.psm1 | ForEach-Object {
    $tokens = $null; $parseErrors = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($_.FullName, [ref]$tokens, [ref]$parseErrors)
    $errs += $parseErrors
}
$errs

# Import modules and check ffmpeg/NVENC capability
Import-Module .\win_scripts\RenderVideo\RenderVideo.psd1 -Force
Import-Module .\win_scripts\PerfectBili.Common\PerfectBili.Common.psd1 -Force
Test-RenderEnvironment

# Node-RED offline validation + tests (no production access)
.\node_red\scripts\Test-NodeRed.ps1
```

- Use `Invoke-VideoRender ... -DryRun` / `Split-Video ... -DryRun` to inspect ffmpeg commands without encoding. They still require a real input file and ffmpeg/ffprobe; no test media is checked in.
- `render_video.ps1 -ValidateOnly` / `upload_video.ps1 -ValidateOnly` only work after copying `*.config.example.psd1` to local config files; placeholder values are rejected. Of the two config files, only `render.config.psd1` is used by the current file-based producers; `upload.config.psd1` belongs to the legacy uploader.
- `Test-RenderEnvironment` only proves the ffmpeg build has NVENC encoders, not that the GPU/driver works.

## Editing rules

- `.ps1`/`.psm1`/`.psd1` must stay **UTF-8 with BOM** and LF; `.bat` must stay ASCII + CRLF; Python/docs are UTF-8 without BOM and LF. `.gitattributes` enforces EOL but not BOM. Re-check the BOM after any rewrite; UTF-8 without BOM makes Windows PowerShell 5.1 misread Chinese text:
  `Get-ChildItem win_scripts -Recurse -Include *.ps1,*.psm1,*.psd1 | Where-Object { [IO.File]::ReadAllBytes($_.FullName)[0] -ne 0xEF }`
- Keep scripts compatible with Windows PowerShell 5.1 and PowerShell 7 (`#Requires -Version 5.1`); avoid PS7-only syntax.
- Keep the boundary: `RenderVideo` is pure ffmpeg encode/split and must not gain Redis/notification/upload dependencies; those belong in `PerfectBili.Common`.
- Public functions must be listed in the module manifest `FunctionsToExport`. Bump `ModuleVersion` (currently RenderVideo 1.5.0, PerfectBili.Common 1.1.6) and add a top entry to `CHANGELOG.md` under `# YYYYMMDD` when changing behavior.
- User-facing docs and PowerShell comments are Chinese; keep new docs/comments in that style. Commit subjects use `feat:` / `fix:` / `refactor:`.
- Never commit `win_scripts/render.config.psd1`, `upload.config.psd1`, or `bvid.txt`; only examples are tracked. Notification JSON is `{ "target": ..., "content": ... }` with `Auth.Type` `basic`/`bearer`/`none`; the old Docker `{ "para": ... }` format is legacy.
- `Split-Video` defaults to AutoRename on output conflicts (`_v2` base suffix) and returns `Renamed`; use `-FailIfExists` for the old error behavior, `-Overwrite` for explicit overwrite. Keep `RenderVideo/README.md` and the conflict test in sync.

## OBS deployment and Python gotchas

- The machine's actual deployed OBS script directory is `<OBS script deployment dir>` (plain files, not a git repo). OBS loads `handle_stop.py` from there; this repo's `obs_scripts/` is the canonical source.
- **Deploy rule:** when the user says `部署` / deploy without naming another target, immediately overwrite the deployed OBS `.py` files at that path from `obs_scripts/` — do not merely edit the repo copy and do not ask for confirmation. Report which files were copied.
- Default deploy command (run from repo root; resolve `$obsScriptDir` from local `MEMORY.md`):
  ```powershell
  $obsScriptDir = '<local OBS script deployment dir>'
  Copy-Item .\obs_scripts\handle_stop.py, .\obs_scripts\load_config.py $obsScriptDir -Force
  ```
  If only one script changed, at minimum deploy that file; copy both when practical.
- That deployment is stale relative to the repo: its `handle_stop.py` lacks the video-extension filter, and its `load_config.py` still uses `find_library()` instead of the Windows `CDLL("obs")` workaround. Editing `obs_scripts/` alone does not update the running OBS script.
- Ignore the deployment directory's `venv/`, `venv36/`, and `__pycache__/` contents; only the `.py` files are deployed source.
- OBS scripts require Python 3.6+ and the `redis` package installed into OBS's Python.
- `CDLL("obs")` / `CDLL("obs-frontend-api")` are deliberate Windows fixes; do not switch to `find_library()` unless adding Linux/macOS support.
- BVID and Redis host/port/database are configured in OBS script properties, not in the PowerShell config files. `handle_stop.py` enqueues the newest video by mtime.
