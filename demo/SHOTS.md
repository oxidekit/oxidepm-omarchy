# Listing Demo Shot List (40 seconds)

Record a single uninterrupted 40-second clip showing real clicks and real OxidePM supervision. No narration, no staged output, no blurring needed when recorded from a clean throwaway directory.

## Setup (before recording)

1. Copy `demo/project/Procfile.dev` into a clean throwaway folder so no personal repo names appear on screen:
   ```sh
   mkdir -p ~/oxidepm-demo
   cp demo/project/Procfile.dev ~/oxidepm-demo/Procfile.dev
   ```
2. Clear desktop notifications and verify no unrelated apps are listed in `oxidepm status` (bar should show `OX none` or `OX off`).
3. Position a single terminal window below the top bar so both the OxidePM bar widget and the terminal fit inside the captured region.
4. Set a clean prompt in that terminal (for example `PS1='$ '`) and run `clear`.

## Shot list (second by second)

| Time | Action | Expected on screen |
| --- | --- | --- |
| 0:00–0:04 | Start region recording; pause briefly on the top bar. | Bar reads `OX none` (or `OX off` if the daemon is stopped). |
| 0:04–0:13 | Click the OxidePM widget in the bar. Type `~/oxidepm-demo` into the folder field and click **Preview** (real click). | Consent card appears listing `oxidepm-demo-web` (Port 3000), `oxidepm-demo-worker` (Port 3100), `oxidepm-demo-css` (Port 3200), both commands, and `oxidepm stop @oxidepm-demo`. |
| 0:13–0:18 | Click **Import and start 3 apps** (real click). | Panel shows `Started 3 apps`; bar updates to `OX 3 up`; panel lists all 3 running apps with memory usage. |
| 0:18–0:22 | Close the panel (Esc or click outside) so the bar and terminal are clear. | Bar reads `OX 3 up`. |
| 0:22–0:32 | In the terminal beside the bar, run `./demo/crash-worker.sh oxidepm-demo-worker`. Wait for OxidePM backoff recovery. | Terminal prints `Sent SIGKILL to oxidepm-demo-worker (PID ...)`. Bar turns red `OX 2 up 1 down`, then returns to `OX 3 up`. |
| 0:32–0:40 | Click the OxidePM widget in the bar to open the panel and hold for 3 seconds. | Panel shows all 3 apps running, with `oxidepm-demo-worker` showing `1 restart` and its `last exit` signal. |

## Recording and preview image extraction

1. Record the region with Omarchy's screen recorder (saves an `.mp4` in your Videos folder):
   ```sh
   omarchy-capture-screenrecording
   ```
   Run `omarchy-capture-screenrecording --stop-recording` when done.
2. Extract the best frame from step 4 (while the red `OX 2 up 1 down` state or open panel is crisp) to `preview.png` at the repo root:
   ```sh
   ffmpeg -ss 00:00:25 -i /path/to/recording.mp4 -frames:v 1 -vf "scale='min(1280,iw)':-2" preview.png
   ```
   Adjust `-ss` to land on the clearest frame. Check `preview.png` is under 1 MiB and matches the marketplace preview guidelines before committing it.

## Cleanup after recording

```sh
DEMO_PROJECT_DIR=~/oxidepm-demo ./demo/reset.sh oxidepm-demo
rm -rf ~/oxidepm-demo
```

## 10-second sanity check before publishing

- [ ] No personal home directory path or username leaked in the terminal prompt or title bar.
- [ ] No unrelated project or app names visible in the OxidePM popup or bar.
- [ ] No desktop notifications popped up during the clip.
- [ ] No tokens, API keys, or environment secrets visible anywhere in the terminal.
- [ ] `preview.png` is crisp, under 1 MiB, and matches the recording.
