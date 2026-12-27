# Check-VideoInput for lada-ex / jasna / kukkiri

[日本語](README.md) | **English**

Version: 2.1.1

A PowerShell tool that inspects videos before you feed them to [lada-ex](https://codeberg.org/comman/lada-ex) / [jasna](https://github.com/Kruk2/jasna) / [kukkiri](https://github.com/treehog2/kukkiri).

It uses ffprobe / ffmpeg to examine a video's metadata, PTS/DTS, and bitstream, checking whether it matches each tool's requirements (container / codec / color space) and whether the PTS is broken (missing, negative, duplicate, going backward, or with large gaps). When a problem is found, it explains the cause and presents a **ready-to-copy-and-paste ffmpeg repair command**. (It can also write the repair commands out to a file, and save the inspection results as a log.)

The goal is to catch videos that fail to process, end up out of sync, or have wrong colors — before you run the actual processing.

---

## When to use it

- A video stops with an error when fed into lada-ex / jasna / kukkiri
- Processing succeeded, but audio and video are out of sync / colors look wrong
- You want to find the problematic files first, before processing a large batch

---

## Quick start (for those new to GitHub or the command line)

You can get going in three steps. Follow them in order.

### Step 1: Get ffmpeg

This tool uses **ffmpeg / ffprobe** to inspect videos. First, check whether they are already installed.

1. Open "PowerShell" or "Terminal" from the Start menu.
2. Type the following and press Enter.

   ```powershell
   ffmpeg -version
   ```

3. If version information is shown, you are ready. Go to Step 2.

If you see something like "`ffmpeg` is not recognized", install it with one of the following.

**Easy method (Windows 11)** — run the following command.

```powershell
winget install Gyan.FFmpeg
```

After installing, **close and reopen the terminal**, then confirm again with `ffmpeg -version`.

**Manual method** — download a Windows build from [ffmpeg.org](https://ffmpeg.org/download.html), extract it, and add the `bin` folder (the one containing `ffmpeg.exe` / `ffprobe.exe`) to PATH. If setting PATH is difficult, you can use the `FFMPEG_BIN_DIR` approach described later instead.

### Step 2: Download this tool

**Easy method (download ZIP)**

1. Press the green **"Code"** button near the top of this page.
2. Choose **"Download ZIP"** from the menu.
3. Right-click the downloaded ZIP, choose "Extract All", and place it wherever you like (e.g. the desktop).

**Using git (for those who have git installed)**

```powershell
git clone https://github.com/sh202603/lada-jasna-input-check.git
```

### Step 3: Inspect a video

1. Open the extracted folder (the one containing `Check-VideoInput.ps1`).
2. Right-click an empty spot inside the folder and choose **"Open in Terminal"**.
3. In the window that opens, type the following and press Enter. Replace the `"..."` part with the path to the video you want to inspect (dragging and dropping a video file onto the window fills in the path automatically).

   In PowerShell (Terminal):

   ```powershell
   .\Check-VideoInput.ps1 "C:\Users\you\Videos\sample.mp4"
   ```

   From Command Prompt (cmd), use the bundled `Check-VideoInput.bat` (no execution-policy setup needed):

   ```bat
   Check-VideoInput.bat "C:\Users\you\Videos\sample.mp4"
   ```

4. After a short wait, the inspection results — and any repair commands if there is a problem — are shown.

> **If you want to use it from Command Prompt (cmd)**, or if PowerShell's execution policy blocks you, use the bundled `Check-VideoInput.bat`. It works without any execution-policy setup.
>
> ```bat
> Check-VideoInput.bat "C:\Users\you\Videos\sample.mp4"
> ```
>
> You can also drag and drop a video file onto `Check-VideoInput.bat` to inspect it, but the result window closes when it finishes. To read the results at your own pace, run it from a terminal as shown above.

### Reading the results

- **Verdict "OK"** … You can feed it to lada-ex / jasna / kukkiri as-is.
- **Verdict "WARN"** … It can be processed, but there are risks such as slowdown, audio desync, or quality loss from an automatic conversion beforehand. If it concerns you, run the repair command shown.
- **Verdict "NG"** … A problem was found that does not match the requirements, or the file may be broken. It will not necessarily fail, and if the issue is minor it may pass as-is. However, it may fail partway through, or the processed video may stutter / be out of sync / have wrong colors. To process it with confidence, we recommend fixing it with the shown repair command before feeding it in.

To inspect an entire folder at once, specify a folder path instead of a file path (add `-Recurse` to include subfolders).

```powershell
.\Check-VideoInput.ps1 "C:\Users\you\Videos" -Recurse
```

---

## Requirements

- Windows 11 (the supported target; Windows 10 is not supported — it may work but is untested)
- Windows PowerShell 5.1, or PowerShell 7 or later (either works)
- `ffprobe` / `ffmpeg` (used for inspection and to generate repair commands)

ffprobe / ffmpeg are searched for in this order:

1. The location explicitly given via `-FFprobePath` / `-FFmpegPath`
2. `ffmpeg` / `ffprobe` registered in PATH
3. The directory specified by the `FFMPEG_BIN_DIR` environment variable

Normally, having ffmpeg on PATH is enough. If you do not want it on PATH, set the `FFMPEG_BIN_DIR` environment variable to the folder containing ffmpeg / ffprobe (e.g. `C:\ffmpeg\bin`).

---

## Detailed usage

```powershell
.\Check-VideoInput.ps1 <file|folder> [options]

# examples
.\Check-VideoInput.ps1 D:\videos\sample.mp4
.\Check-VideoInput.ps1 D:\videos -Recurse -Target jasna -Level full
```

From Command Prompt (cmd), use `Check-VideoInput.bat`.

```bat
Check-VideoInput.bat D:\videos\sample.mp4 -Level full
```

This wrapper works as follows.

- It looks for PowerShell 7 (pwsh) with `where pwsh.exe`; if found it uses that, otherwise it uses the built-in powershell.exe (5.1).
- It launches `Check-VideoInput.ps1` (in the same folder) with `-NoProfile -ExecutionPolicy Bypass -File`, so no execution-policy setup is needed.
- It passes through the given arguments (`%*`) and the exit code (0/1/2) unchanged.

### Parameters

| Parameter | Values | Default | Description |
|---|---|---|---|
| `-Path` (position 0, required) | file or folder | — | Specifying a folder inspects all videos with target extensions at once |
| `-Target` | `lada` / `jasna` / `kukkiri` / `both` / `all` | `all` | The tool to judge against. Affects the verdict line, fixes, and exit code. `both` means lada-ex and jasna; `all` means all three (2.0.0 changed the default from `both` to `all`; pass `-Target both` for the same results as 1.x) |
| `-Level` | `quick` / `standard` / `full` | `standard` | Inspection depth (see table below) |
| `-JasnaVersion` | `0.7.2` / `0.8.1` / `0.9.1` / `0.10.0` / `0.11.1` / `0.12.1` / `0.12.2` / `0.12.4` / `0.13.0` / `0.13.1` | `0.13.1` | The jasna version to judge against. jasna 0.8.1 moved its media layer to PyAV, which changed the input constraints substantially (from 0.9.1 on, whether an input is accepted is the same as in 0.8.1; later versions changed only how extra streams, `start_pts`, the `--segments` interlace check and CFR requirement, hidden lead-in frames, and a missing `duration` are handled, plus the new `--deinterlace` option, the `--segments` size limit, how untagged color spaces are read, and which `pix_fmt` values are decoded on the CPU). Only meaningful when `-Target` is `jasna`, `both` or `all` |
| `-Segments` | switch | off | Adds the stricter checks that apply when jasna's `--segments` (smart rendering) is used. Active on 0.8.1 and later; a no-op on 0.7.2 |
| `-Lang` | `ja` / `en` / `auto` | `auto` | Display language. `auto` shows Japanese if the OS culture is Japanese, otherwise English (the verdict and exit code are language-independent) |
| `-Recurse` | switch | off | Also include subdirectories of the folder |
| `-FixScript` | output file path | — | Writes the shown repair commands to a single file you can run later as a batch (see below) |
| `-LogFile` | output file path or `auto` | — | Saves the on-screen check results to a text file. A path collects the whole run into one file; `auto` writes `<video name>.check.txt` next to each video (see below) |
| `-FFprobePath` / `-FFmpegPath` | path | auto-detect | Explicitly specify the location of ffprobe / ffmpeg |
| `-Version` | switch | — | Print the tool version and exit (no inspection; works even without ffmpeg / ffprobe) |

### Writing repair commands to a file (`-FixScript`)

Adding `-FixScript <output file>` writes the repair commands shown on screen into a single file. It collects them for every inspected file (all of them when multiple files / a folder is specified), which is handy when you want to review and then batch-run them in PowerShell.

```powershell
.\Check-VideoInput.ps1 D:\videos -Recurse -FixScript fixes.ps1
```

- The `ffmpeg ...` lines are written in a directly runnable form (with the real file paths). Problem descriptions (`# [PTS problem] ...`) and notes (`# Note: ...`) are written as `#` comments, so if you use a `.ps1` output it can run as a PowerShell script as-is.
- Each repaired video produced by an ffmpeg command becomes a `.mkv` (`<original name>_<suffix>.mkv`) regardless of the input extension (see [Why the output is always `.mkv`](#why-the-output-is-always-mkv)). The extension of the `-FixScript` output file itself can be anything.
- Separator comments (file name, metadata) are inserted per file. Files that needed no fixing are not included.
- **When one file has multiple fixes, the content is written so each produces a separate output file.** Running them all in order would create multiple repaired versions from the original, so before running, delete the unneeded lines and keep only the fixes you want.
- The output file is saved as UTF-8 (with BOM). Adding `-FixScript` does not change the on-screen output or the exit code.
  - This is so the generated script's comments do not break when run/edited in Windows PowerShell 5.1 (without a BOM, 5.1 misreads it as CP932).
  - **Be careful with editors that always open files as Shift_JIS (CP932).** Most editors auto-detect UTF-8 from the BOM or content, but if one reads it as Shift_JIS without detecting, characters break and the BOM may appear as garbage characters at the start of the first line. In that case, **reopen the file specifying UTF-8 encoding**.
  - Garbage characters are not limited to comments. **If an input file name contains non-ASCII characters, the `ffmpeg ...` command lines also contain those paths** (the input path and the output `<original name>_<suffix>.mkv`). Since the whole file is UTF-8 (with BOM), running it in PowerShell (5.1 or 7) passes the paths to ffmpeg correctly.
  - When you edit and **re-save, keep it as UTF-8.** If you re-save as Shift_JIS, PowerShell 7 (which reads it as the default UTF-8) will corrupt the paths and execution will fail. (PowerShell 5.1 reads it as CP932 so Shift_JIS works there, but UTF-8 is recommended to avoid environment differences.)

### Saving the results to a file (`-LogFile`)

The results shown on screen are gone once the window is closed. Adding `-LogFile` saves **exactly what is printed** (metadata, findings, verdicts, repair commands, summary) to a text file so you can review it later.

```powershell
# Collect the whole run into a single file (one file even for a folder scan)
.\Check-VideoInput.ps1 D:\videos -Recurse -LogFile D:\videos\check.txt

# Write <video name>.check.txt next to each video
.\Check-VideoInput.ps1 D:\videos -Recurse -LogFile auto
```

| Value | Output | When to use |
|---|---|---|
| `-LogFile <path>` | The whole run in the single file you specify (relative paths are resolved against the current directory) | The usual choice. Even a folder scan produces just one file |
| `-LogFile auto` | `<video name>.check.txt` in the same folder as each video (e.g. `sample.mp4` → `sample.mp4.check.txt`) | When you want the result to travel with the video. Produces one text file per video |

- The log starts with the tool version, generation time, and inspection settings (`-Target` / `-Level` / jasna and kukkiri spec versions). With `-LogFile <path>` the exit code is recorded at the end as well.
- **The log is flushed after each inspected file.** Even if a long run (e.g. a folder scan with `-Level full`) is interrupted or the window is closed, the results up to that point remain in the log.
- Re-running with the same output path **overwrites** the log (it does not append).
- `auto` writes `<video name>.check.txt`, not `<video name>.txt`, so that an existing `.txt` with the same name as the video (subtitles, notes) is never overwritten.
- If writing fails (a read-only location, for example), a warning is shown and the inspection continues. Verdicts and exit codes are not affected by `-LogFile`.
- The file is saved as UTF-8 (with BOM). Editors that always open files as Shift_JIS will show broken characters; reopen the file specifying UTF-8.
- This is not the same as `-FixScript`: `-FixScript` collects **only the ffmpeg commands, ready to run**, while `-LogFile` records **the inspection results themselves**. Both can be specified at once.

### Inspection levels

| Level | What it does | Rough speed |
|---|---|---|
| `quick` | ffprobe metadata + only the first packet (the same inspection scope as lada-ex itself) | a few seconds/file |
| `standard` (default) | quick + a full PTS/DTS scan of all packets (`ffprobe -show_entries packet=pts,dts`) | tens of seconds for a few GB |
| `full` | standard + decoding every frame for verification (`ffmpeg -v error -f null -`). Also detects bitstream corruption | a fraction of real time |

### Exit codes

| Code | Meaning |
|---|---|
| 0 | No problems relevant to the target tool |
| 1 | WARN only (processable, but with risks such as slowdown or desync) |
| 2 | FAIL present (may fail to process, or even if it processes may stutter / desync / have wrong colors), or a tool/path error |

When narrowed with `-Target`, findings specific to the excluded tool do not affect the exit code. Examples of chaining from a batch process:

- PowerShell: `pwsh -File Check-VideoInput.ps1 $file && lada-cli ...`
- cmd: `Check-VideoInput.bat "%file%" && lada-cli ...`

### Folder-scan target extensions

This is the set of extensions picked up by lada-ex's folder scan (see below) plus common video extensions.

`.asf .avi .m4v .mkv .mov .mp4 .mpeg .mpg .ts .m2ts .mts .wmv .webm .3gp .flv .rmvb .vob`

(If you specify a single file, it is inspected regardless of its extension.)

---

## Inspection items

### Common (run in quick)

| # | Item | Verdict | Fix key |
|---|---|---|---|
| 1 | File size is 0 | FAIL | — |
| 2 | ffprobe fails to parse (container corruption) | FAIL | remux |
| 3 | No video stream | FAIL | — |
| 4 | Cannot determine frame rate (e.g. `r_frame_rate` denominator 0) | FAIL | remux |
| 5 | Cannot determine duration | FAIL (not for jasna 0.12.4 and later) | remux |
| 6 | Cannot determine resolution | FAIL | — |
| 7 | Possible VFR (`r_frame_rate` and `avg_frame_rate` differ by more than 1%) | WARN | vfr |
| 8 | Interlaced (`field_order` other than progressive/unknown) | WARN | interlace |
| 9 | First packet PTS is N/A (the broken-AVI pattern) | FAIL | genpts |
| 10 | Cannot read the first packet | FAIL | remux |

> Items 5, 7, 8 and 9 are judged for lada-ex / jasna only and do not apply to kukkiri (kukkiri processes sources without a duration or PTS, and compensates VFR by repeating frames; interlacing is reported as a separate kukkiri item). When kukkiri is among the targets, these lines carry the label `(lada-ex / jasna)`.

### Added in standard (full packet scan)

Parses the pts/dts of every packet in the video stream via a CSV stream. The items in this section are judged for lada-ex / jasna only (kukkiri restamps the video from 0s at a constant frame rate, so it also processes sources with missing or negative PTS; duplicate PTS and backward DTS were not measured with kukkiri).

| Item | Verdict | Rationale |
|---|---|---|
| Packets with no PTS | FAIL | Frame times cannot be determined, breaking AV sync |
| Negative-PTS packets (2 or more) | WARN | Causes a missing head / desync |
| Duplicate PTS | FAIL | Same-time frames mixed in = bad mux (a few often pass, many cause stutter/desync) |
| DTS going backward | FAIL | Breaks decode order; seeking/decoding becomes unstable |
| Large PTS gap after sorting | WARN (lada) | A known cause of AV desync in lada-ex |
| Header FPS vs. measured FPS mismatch (`avg_frame_rate` and `packets / duration` differ by more than 0.05) | WARN (lada) | lada-ex distrusts the header and processes with the measured FPS, so the output fps may change |
| Corrupted duration (measured FPS above 120 while the header FPS is 120 or less) | WARN (lada) | lada-ex treats the duration as corrupted and corrects it to `packets / header FPS` |

The large-gap threshold is `max(median frame interval × 4, 0.5 s)`. PTS is normally non-monotonic because of B-frames, so monotonicity is judged on DTS, and PTS is judged on the gap after sorting.

### Added in full (decode verification)

Runs `ffmpeg -v error -i <file> -map 0:v:0 -f null -`, and if there is any error output, marks it FAIL (showing the count and the first 3).

### lada-ex-specific judgments

The criteria are based on the lada-ex 0.12.1-dev source (main as of 2026-10-12).

| Item | Verdict | Rationale |
|---|---|---|
| Extension not picked up by the folder scan | WARN | The lada-ex CLI has no extension list. For folder input it only processes files that Python's `mimetypes` classifies as `video/*` (OS-dependent; on Windows `.flv .rmvb .vob` are excluded). Passing a file individually works regardless of extension, so this is detected only for folder input |
| Codec outside the NVDEC set (other than h264 / hevc / av1 / vp9 / vp8 / mpeg2video / mpeg4 / mjpeg) | WARN | TorchCodec cannot be used, so it falls back to PyAV CPU decoding. Processing still works, so the fix is optional |
| `first_pts < -1000` | WARN | In addition to the PyAV fallback, Intel QSV is forced to VAAPI to avoid a driver crash |
| `first_pts < 0` / `start_time < 0` | WARN | Triggers a TorchCodec → PyAV fallback (slower). The PyAV reader also drops frames with negative PTS, so that span is missing from the output (with `--torch-reader-mode lowlevel` it stays on TorchCodec) |
| `time_base == 1/10000000` | WARN | Incompatible with TorchCodec exact seek, so it falls back to PyAV (stays on TorchCodec with `--torch-reader-mode lowlevel`) |
| `color_range` unknown and not inferable as limited range from `pix_fmt` | WARN | If `pix_fmt` is `yuv*`, lada-ex infers limited (tv) range and stays on TorchCodec, so it is not flagged. `yuvj*` (inferred full range) and non-yuv formats (rgb / gray, etc.) fall back to PyAV |
| VFR + large PTS gap | WARN | A known cause of AV desync |
| Header FPS vs. measured FPS mismatch / corrupted duration | WARN | Checked at `standard` and above (see the previous section) |

### jasna-specific judgments

jasna 0.8.1 replaced its media layer wholesale (python_vali/PyNvVideoCodec → **PyAV**), which changed the input constraints substantially. `-JasnaVersion` selects which set of criteria to apply (default `0.13.1`).

**0.9.1 has the same input constraints as 0.8.1** (established by comparing the v0.8.1 and v0.9.1 sources). 0.9.1 brought back VALI (NVDEC) as the primary decoder, but the `VALI → PyAV hardware decode → software decode` fallback chain is intact, so codec limitations still mean "slower", not "unsupported". The even-dimension requirement, the color-space coercion, the `duration` handling, and the `--segments` gates are unchanged. What 0.9.1 added (LUT, sharpening, scene detection, fMP4 output) is all on the processing side and does not affect whether an input is accepted.

**0.10.0 / 0.11.1 / 0.12.1 / 0.12.2 / 0.12.4 / 0.13.0 / 0.13.1 also accept the same inputs as 0.8.1** (codec, dimensions, color space). Ten things changed:

- 0.10.0 preserves the source's container structure in the output. Every stream other than the processed video (subtitles, chapters, attachments, data, other video streams) is copied to the output; streams that cannot be copied are skipped with a log warning. Text subtitles are converted to `mov_text` / `webvtt` / `ass` to suit the output container. Audio packets with neither PTS nor DTS are no longer dropped.
- 0.11.1 treats a missing `start_pts` as 0, so the GUI preview no longer aborts with a `TypeError`.
- 0.12.1 checks the actual frames in the `--segments` interlace gate (see below).
- 0.12.1 drops frames before `start_pts` on every decoder. An mp4 cut with `-c copy` at a non-keyframe keeps hidden lead-in frames with negative PTS; these are no longer processed or written, so the output matches what players show.
- 0.12.2 accepts variable-frame-rate input in `--segments` (see below).
- 0.12.4 can process an input with no `duration` in either the stream or the container (e.g. an MPEG-TS whose download was cut short): it derives the length from the packet count and the frame rate. 0.12.2 and earlier abort with a `KeyError`.
- 0.13.0 adds `--deinterlace` (`off` / `fast` / `double`, default `off`), which deinterlaces during processing without re-encoding first. It is off by default, so the interlace WARN stays and its message points to the option. jasna decides whether a video is interlaced from the picture itself, not from `field_order`, and skips videos taller than 1088.
- 0.13.0 makes `--segments` reject inputs larger than the GPU encoder limit (see below).
- 0.13.1 reads a video whose `color_space` is missing or unknown as BT.709 when it is at least 1280 wide or more than 576 high, and as BT.601 below that. 0.13.0 and earlier treat it as BT.709 at any size.
- 0.13.1 always decodes on the CPU when `pix_fmt` is not 8-bit or 10-bit 4:2:0. 0.13.0 and earlier could misread the hardware-decoded frames, giving wrong colors or a failure.

| Item | 0.7.2 | 0.8.1 / 0.9.1 | 0.10.0 | 0.11.1 | 0.12.1 / 0.12.2 / 0.12.4 / 0.13.0 / 0.13.1 | Rationale |
|---|---|---|---|---|---|---|
| Codec other than h264/hevc/vp9/av1 | **FAIL** | WARN | WARN | WARN | WARN | 0.7.2 requires NVDEC and cannot process it. 0.8.1 and later fall back to CPU decoding automatically, so the only cost is speed |
| `color_space` not recognized | WARN | WARN | WARN | WARN | WARN | 0.8.1 added BT.2020 support. **In every version an unknown tag is coerced to BT.709 rather than raising** (0.13.1 picks BT.709 or BT.601 from the frame size), so the real cost is shifted colors, not a crash |
| `color_space` not set | WARN | WARN | WARN | WARN | WARN | Same as above. 0.13.1 guesses the way common players do, so colors shift only if the source is not what its frame size suggests |
| Odd width or height | — | **FAIL** | **FAIL** | **FAIL** | **FAIL** | The NV12 / P010 conversion in 0.8.1 and later requires even dimensions and aborts **after encoding has started** |
| `start_pts` missing | WARN | WARN | WARN | — | — | The GUI preview aborts with a `TypeError` (CLI runs still work). 0.11.1 and later treat it as 0, so it is no longer a problem |
| HDR (PQ / HLG) | WARN | WARN | WARN | WARN | WARN | No tone mapping; the transfer characteristics pass straight through, so output is blown out or crushed |
| Interlaced | WARN | WARN | WARN | WARN | WARN | jasna does not deinterlace. 0.13.0 deinterlaces during processing with `--deinterlace fast` / `double`, but the default is `off` |
| Chroma other than 4:2:0 (4:2:2 / 4:4:4 / RGB) | WARN | WARN | WARN | WARN | WARN | Subsampled to 4:2:0, losing color resolution |
| Bit depth above 10-bit | WARN | WARN | WARN | WARN | WARN | Reduced to 10-bit |
| `pix_fmt` other than `yuv420p` / `yuvj420p` / `nv12` / `yuv420p10le` / `p010le` | — | — | — | — | WARN (0.13.1 only) | Decoded on the CPU, which is slower. If the codec itself is outside hardware decoding, only that WARN is shown |
| Negative-PTS packets | WARN | WARN | WARN | WARN | WARN (conditional) | 0.7.2 drops them (missing head). 0.8.1 and later keep them and shift the origin to 0. 0.12.1 and later drop frames before `start_pts`, so when `start_pts` is 0 or more (e.g. an mp4 cut mid-GOP, where the negative-PTS frames are hidden lead-in) this is not a problem; it is a WARN only when `start_pts` itself is negative |
| Subtitle / data / attachment / chapter streams | WARN | WARN | WARN for some | WARN for some | WARN for some | Up to 0.9.1 they are lost in the output (only the first video stream plus audio are muxed). From 0.10.0 they are copied to the output, so only what may still be lost gets a WARN: data streams without a codec, attachments when the output is not mkv, and bitmap subtitles the output container does not support. The chapter text track in mp4 / mov is excluded because it carries over as chapters |
| Multiple video streams | WARN | WARN | WARN | WARN | WARN | Only the first one is processed. Up to 0.9.1 the rest are missing from the output; from 0.10.0 they are copied to the output **unprocessed** (so the output contains video with the mosaic still in place) |
| Audio packets without PTS/DTS | WARN | WARN | WARN | WARN | WARN | Up to 0.9.1 those packets are dropped. From 0.10.0 they are muxed with unset timestamps and placed at times the muxer guesses, so audio may drift out of sync (checked at `standard` and above) |
| Video start time greater than 0 but within one frame (with audio) | — | WARN | WARN | WARN | WARN | jasna encodes the video at its original timestamps, but the mp4 muxer does not keep an initial delay shorter than one frame in the edit list, so only the video is pulled to 0 s and the copied audio starts that much later (up to 33 ms at 29.97 fps). Remuxing a B-frame mp4 to mkv with `-c copy` hits exactly this condition, because ffmpeg's default delays every stream by one frame to avoid the negative DTS of the first packet (since 1.6.1 this tool's repair commands add `-avoid_negative_ts disabled` to prevent it). 0.7.2 is not affected because it writes mkv via ffmpeg. Measured on 0.12.1 with hevc / h264: it occurs at 0.033 s and the offset is preserved from 0.034 s up |
| Extension outside the folder-scan list | WARN | WARN | WARN | WARN | WARN | jasna's folder scan only covers `.mp4 .mkv .avi .mov .wmv .flv .webm`. Passing the file individually still works (detected only for folder input) |

> A missing `duration` is not jasna-specific: lada-ex also aborts with a `KeyError`, so since 1.4.0 it is a common check (FAIL). jasna 0.12.4 no longer aborts, so with `-JasnaVersion 0.12.4` and later it is treated as a lada-ex-specific FAIL.

### Extra checks for `--segments` (`-Segments`)

jasna's `--segments` (smart rendering) is far stricter than the normal path, and failing a gate means the job is **rejected** rather than falling back to a full re-encode. `-Segments` adds the following checks (all FAIL except the output-container item, which is WARN).

| Item | Requirement |
|---|---|
| Codec | `h264` / `hevc` / `av1` only |
| `pix_fmt` | `yuv420p` / `yuvj420p` / `nv12` / `yuv420p10le` / `p010le` only |
| Interlacing | Progressive only. 0.12.1 and later still accept a source whose `field_order` says interlaced if 8 frames decoded at each of 0/25/50/75% are all progressive, so the tool reads the same positions with ffprobe (if they cannot be read, it FAILs on `field_order` alone) |
| 10-bit H.264 | Not supported |
| Frame size | From 0.13.0, inputs whose longer side exceeds the GPU encoder limit (4096 for H.264, 8192 for HEVC / AV1) are rejected. Restoring the whole video without ranges still works (with the default HEVC output). The CPU encoder passes this gate, but it cannot cut ranges out and re-encodes the whole video |
| H.264 profile | `baseline` / `constrained baseline` / `main` / `high` only |
| Frame rate | CFR required up to 0.12.1 (`r_frame_rate` and `avg_frame_rate` within 0.1% — stricter than the common VFR check). 0.12.2 also accepts VFR, so it is not checked there |
| Input extension | Output containers are limited to `.mp4` / `.mov` / `.mkv`, so anything else requires specifying the output extension explicitly |

0.7.2 has no `--segments` at all, so combining `-Segments` with `-JasnaVersion 0.7.2` adds nothing. The gates are identical from 0.8.1 through 0.11.1; 0.12.1 changed the interlace check, 0.12.2 dropped the CFR requirement, and 0.13.0 added the frame-size limit (0.10.0 made `--segments` available on AMD GPUs (AMF), but the AMD-only handling of H.264 with 4 or more consecutive B-frames — rejected in 0.10.0, a full re-encode of the whole video from 0.11.1 on — is not checked, because the tool cannot know the GPU vendor. The AMD-only minimum frame size added in 0.12.1 (the AMF encoder rejects frames smaller than 96x38 for H.264, 384x128 for HEVC, 320x128 for AV1) is not checked for the same reason).

### kukkiri-specific judgments

The criteria are based on the [kukkiri](https://github.com/treehog2/kukkiri) 0.19.8 source. Items marked "measured" were measured with 0.15.4, and the 0.19.8 source confirms that the handling involved has not changed. There is no version switch, so the judgment on VFR for 0.18.0 and earlier, and also those on subtitles and cut mp4 files for 0.17 and earlier, differ from what kukkiri actually does. An NVIDIA GPU is assumed (the AMD GPU version converts inputs under different conditions).

kukkiri rejects almost no input. Anything its GPU decoder cannot read directly is converted to MP4 before restoring, and AVIs without PTS, mkv files without a duration and sources with negative PTS are all processed as they are (each measured). The kukkiri judgments are therefore mostly WARNs that **announce silent conversions, lost quality or information, and audio desync**. Of the items common to lada-ex / jasna, only these apply to kukkiri as well: zero file size, ffprobe parse failure, no video stream, unknown frame rate, unknown resolution, unreadable first packet, and decode errors.

| Item | Verdict | Basis |
|---|---|---|
| Container other than mp4 / mov | WARN | Remuxed to MP4 in the temp folder before restoring (lossless). Needs about the file's size in free space, plus time |
| Video other than h264 (`yuv420p` / `yuvj420p`) or hevc (`yuv420p` / `yuvj420p` / `yuv420p10le`) | WARN | Re-encoded to 8-bit 4:2:0 H.264 (HEVC above 4096 px on the longer side) before restoring (NVENC QP16, libx264 on failure). With the restore's own encode the output is two generations down |
| Field-coded H.264 (PAFF) | WARN | The GPU decoder cannot read it, so it is re-encoded as above. Detected the way kukkiri does it (more than 1.5 packets per frame in the first 2 seconds). Based on the source only; not measured |
| mp4 / mov cut without re-encoding (two or more lead-in frames that are not shown) | WARN | Re-encoded as above to keep the audio in sync (0.18.0 and later). Detected the way kukkiri does it (packets with the discard flag among the first 300). Based on the source only; not measured |
| Odd width or height | WARN | After the re-encode above, the output has even dimensions (measured: 641x361 → 642x362, with the pixel aspect ratio adjusted to keep the display size). Processing does not stop |
| Audio other than aac / mp3 / ac3 / eac3 | WARN | If any track is affected, every audio track is re-encoded to AAC 192 kbps |
| Bit depth above 8 | WARN | The output is always an 8-bit 4:2:0 mp4 (H.264, or HEVC on request) |
| HDR (`color_transfer` is `smpte2084` / `arib-std-b67`) | WARN | No tone mapping; the output is 8-bit and carries no color tags |
| Image subtitles / data / attachments / extra video streams | WARN | An mp4 output keeps one video stream, all audio streams, text subtitles and chapters. Image subtitles (Blu-ray etc.) are kept if `-o` names an `.mkv`, and so are attachments when the source has subtitles. Global metadata such as the title is lost |
| Longer side above 4096 px | WARN | Downscaled to 4096 px on the longer side unless `--vr` is given (based on the source only) |
| Video starts later than the container (by more than the larger of one frame and 40 ms) | WARN | The video is restamped from 0s while the audio is placed relative to the container start, so the video runs ahead of the audio by that difference (measured with 0.1 s and 0.5 s delays). Sources whose audio starts later are kept as they are |
| Interlaced | WARN | There is no deinterlacer; combing is baked into a progressive output |
| Extension outside the folder scan | WARN | A folder scan picks up `.mp4 .mkv .mov .avi .wmv .ts .m2ts .mpg .mpeg .m4v .webm .flv`. Passing the file individually still works (detected only for folder input) |
| File name contains `.kukkiri` | WARN | A folder scan treats it as kukkiri's own output and skips it (detected only for folder input) |

kukkiri handles the following by itself, so they are not reported.

- **Ordinary VFR**: when more than 0.5 seconds' worth of frames is missing, frames are repeated to match the original timing (measured on a 20-second source: 540 frames → 600 frames, audio sync kept). A shortfall of 0.5 seconds or less is not filled, and the video ends up shorter by that much. Sources whose declared rate is far above the average also stay in sync this way. For an extreme declared rate above 151.2 fps, kukkiri uses a rate estimated from how densely the frames are actually spaced (0.18.1 and later). A rate that is too high for the average is halved, so some frames in dense passages can be dropped and motion there can look coarser (confirmed from the source and by running the frame rate calculation).
- **Wrong declared frame rate**: if the frames are evenly spaced, the rate is corrected to match their actual spacing.
- **Text subtitles**: `subrip`, `ass`, `webvtt`, `mov_text` and the like are kept in an mp4 output as `mov_text` (0.17.0 and later). Subtitles are not kept when only a section is processed with `--start` / `--duration`.
- **Color space and range**: converted to limited-range BT.709 according to the input's tags (measured with an HD source tagged BT.601 and a full-range source). The output carries no color tags.
- **Non-ASCII file names**: processed as they are (measured with a Japanese name).

This tool's repair commands write `.mkv`, so feeding a repaired file to kukkiri raises the "container other than mp4 / mov" WARN. That remux is lossless and kukkiri does it automatically.

---

## Example output

Each file is shown like this.

```
Checking 1 file(s) / Target=all / Level=quick
jasna spec version: 0.13.1
kukkiri spec version: 0.19.8

=== sample.mp4 ===
  Metadata: mp4 / h264 / 1921x1080 / yuv420p / 29.97fps / 0:12:34 / audio: aac
  [WARN] (lada-ex) Negative start PTS (first_pts=-2002). ...
  [FAIL] (jasna 0.13.1) Odd width or height (1921x1080). jasna requires even dimensions for NV12 conversion ...
  Verdict: lada-ex → WARN / jasna 0.13.1 → NG / kukkiri → OK

  --- Fixes ---
  [PTS problem] Regenerate PTS and remux to mkv (lossless, fast):
    ffmpeg -fflags +genpts -i "..." -map 0 -map -0:d -c copy -avoid_negative_ts disabled "..._fixed.mkv"
```

- The verdict is `NG` if there is any FAIL, `WARN` if WARN only, and `OK` if nothing.
- Scope labels are not added to items that apply to every tool; tool-specific items get `(lada-ex)` / `(jasna <version>)` / `(kukkiri)`. Items that apply to both lada-ex and jasna but not to kukkiri get `(lada-ex / jasna)`, only when kukkiri is among the targets. Since jasna's criteria depend on the version, the label and the verdict line both show which version was used.
- When multiple files are inspected, a summary is shown at the end (one line per file with each tool's verdict, file name, and main problem). Verdicts are color-coded: NG=red / WARN=yellow / OK=green.
- Repair commands are generated with the real file paths, and the output is `<original name>_<suffix>.mkv` (in the same folder).

---

## Repair command list

| Key | Target problem | What is presented | Quality loss |
|---|---|---|---|
| genpts | Missing/negative/duplicate PTS, backward DTS | Remux to mkv with `-fflags +genpts ... -c copy -avoid_negative_ts disabled` | lossless |
| remux | Container corruption, extension outside the folder-scan set, missing metadata | Remux to mkv with `-c copy` (with an `-err_detect ignore_err` note) | lossless |
| zero_start | Video start time greater than 0 but within one frame (jasna) | Remux to mkv with `-c copy -avoid_negative_ts disabled`. If the video starts later than the container, the difference is shifted away with `-output_ts_offset` | lossless |
| jasna_reencode | jasna-unsupported codec (0.7.2), codec unsupported by `--segments` | Re-encode with `hevc_nvenc`. Adds `-vf bwdif` automatically when interlacing is detected | re-encode |
| reencode_speed | Codec outside lada-ex's NVDEC set, or outside the hardware-decode set of jasna 0.8.1 and later | Same as above, but notes that processing still works so the fix is **optional** | re-encode |
| even_dims | Odd width or height | Crop to even dimensions with `crop=trunc(iw/2)*2:trunc(ih/2)*2` and re-encode (padding alternative noted) | re-encode |
| pixfmt_420 | Chroma other than 4:2:0, excess bit depth | Convert to 8-bit 4:2:0 with `-vf format=yuv420p` and re-encode | re-encode |
| color_convert | HDR (PQ / HLG) sources | Convert to BT.709 with zscale + tonemap (with a lighter variant noted for SDR sources) | re-encode |
| color_tag | Missing color space tag | Lossless tag writing via the `*_metadata` bsf for h264/hevc, tagging by re-encode for other codecs. The tag written is the one jasna guesses (0.13.1: BT.709 or BT.601 by frame size; 0.13.0 and earlier: BT.709), with the values for the other one noted. No action is needed if the guess matches the actual colors | codec-dependent |
| range_tag | Unknown color range | For h264/hevc, write `video_full_range_flag=0` via bsf (with a note to use `=1` for `yuvj*`). Otherwise a re-encode suggestion | codec-dependent |
| vfr | VFR / large PTS gap | A note that remux won't fix it, plus a `-fps_mode cfr` re-encode suggestion (with a note to try as-is first) | re-encode |
| interlace | Interlaced | Deinterlace with `-vf bwdif` and re-encode | re-encode |
| reencode_broken | Bitstream corruption | Skip broken parts with `-err_detect ignore_err` and re-encode (with a note recommending re-obtaining the source) | re-encode |

Even if there are multiple problems with the same fix key, the command is presented only once (deduplicated). For problems specific to a tool excluded by `-Target`, no fix is shown.

### Why the output is always `.mkv`

The repair command output (and the ffmpeg commands written by `-FixScript`) is always `.mkv` (Matroska) regardless of the input extension, because using the same extension as the input sometimes does not constitute a repair / fails.

- **The extension itself is a repair target**: when the extension is not picked up by the folder scan (e.g. `.flv`), emitting the same extension keeps it outside the scan. `.mkv` is picked up by both the lada-ex and jasna folder scans.
- **mkv is the most lenient**: putting a stream rebuilt with `+genpts` (for negative PTS, missing PTS, unusual time_base, etc.) back into mp4 tends to hit constraints and recur/fail, whereas mkv stores it cleanly.
- **Codec-agnostic**: even containers that cannot properly hold HEVC (`.avi` / `.wmv` / `.vob`, etc.) fit into mkv reliably.

Every repair command carries `-avoid_negative_ts disabled`. A B-frame mp4 has a negative DTS on its first packet. mkv does not store DTS, so the stream could go in as is, but ffmpeg's default (`auto`) delays every stream by one frame when writing mkv so that no DTS is negative. That delay turns into an audio offset in jasna's mp4 output (see "jasna-specific judgments"), so the shift is disabled. ffmpeg subtracts the container's start_time on output, so even negative-PTS sources do not end up with negative times. The only exception is AAC priming (the first ~21 ms, expressed by an edit list in the original mp4): the audio start time stays negative in the mkv, which means the same thing as in the original mp4 and does not affect playback or processing.

Note that repair commands that copy all streams with `-map 0` also use `-map -0:d` to exclude data streams (e.g. mp4 `bin_data` chapter text). Matroska can only hold audio/video/subtitles, and including a data stream fails header generation with `Only audio, video, and subtitles are supported for Matroska`. `-map -0:d` is harmless on files with no data stream.

---

## Known limitations

- The standard full-packet scan does not decode, so it cannot detect image corruption (bitstream corruption). To detect it, use the full level.
- It does not validate the resolution / aspect ratio of VR material (VR180/VR360/TAB) (lada-ex has no such validation logic either).
- Beyond showing the codec name, audio is only checked at `standard` and above for packets that have neither PTS nor DTS (jasna drops those). Container-incompatible audio is re-encoded to AAC by jasna automatically, so no pre-check is needed.
- The judgment criteria are based on the requirements of lada-ex / jasna / kukkiri at the time of investigation. When the tools' specs change, the constants at the top of the script need review (for jasna, the version-keyed `$JasnaSpecs` table; for kukkiri, `$KukkiriSpec`).
- kukkiri has a single set of criteria, for 0.19.8. Running out of GPU memory (4K, 8K, VR, kiyo-ltx), files skipped because no mosaic is found, the section cut made for `--start` / `--duration`, and kiyo-ltx halving the frame rate of sources above 30 fps depend on the GPU or the options and are not checked.
- `-JasnaVersion` only offers the versions that have been investigated (0.7.2 / 0.8.1 / 0.9.1 / 0.10.0 / 0.11.1 / 0.12.1 / 0.12.2 / 0.12.4 / 0.13.0 / 0.13.1). For other versions, pick whichever behaves most closely (0.9.1 for any 0.9.x, 0.10.0 for 0.10.x, 0.11.1 for 0.11.x, 0.12.2 for 0.12.2 and 0.12.3, 0.12.4 for any later 0.12.x, 0.13.1 for any later 0.13.x).

---

## Development notes (PowerShell 5.1 / 7 compatibility constraints)

Points for those modifying this tool.

- Save `Check-VideoInput.ps1` as **UTF-8 (with BOM)**. Without a BOM, PowerShell 5.1 misreads it as CP932 and breaks the Japanese literals.
- Write `Check-VideoInput.bat` in **ASCII only**. cmd reads `.bat` files in the OEM codepage, so UTF-8 Japanese comments break the parser.
- Keep ffprobe / ffmpeg calls in the pattern of "switch `$ErrorActionPreference = "Continue"` locally and collect ErrorRecords with `2>&1`". PowerShell 5.1, left at `Stop`, halts with NativeCommandError when redirecting a native command's stderr.

---

## License

Released under the [MIT License](LICENSE).

References for the judgment criteria (both public projects):

- lada-ex: <https://codeberg.org/comman/lada-ex>
- jasna: <https://github.com/Kruk2/jasna>
