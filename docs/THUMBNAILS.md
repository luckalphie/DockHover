# Window thumbnails and Stage Manager

English · [简体中文](THUMBNAILS.zh-CN.md) · [Architecture](ARCHITECTURE.md)

Dock hover and the window switcher use one in-memory history. Opening a panel displays available images immediately. The app icon fills a missing card while capture runs. A successful image has no timer-based expiry.

## Ownership and update rules

| Component | Responsibility |
| --- | --- |
| ThumbnailMaintenance | Pauses warm-up for an active panel and resumes pending observations after dismissal. A privacy reset discards work and history. |
| ForegroundPreviewCache | Checks the focused window and its owner, then revalidates focus and size after a delay. |
| ThumbnailKeeper | Batches window changes by process for 500 ms. Known window IDs narrow the scan. Missing, resized or upgradable corrected images can require enumeration. Each batch attempts up to four captures and requeues the remainder by ID. |
| ThumbnailStore and ThumbnailCache | Check PID and window identity, retain up to 30 images or 40 MiB by least recent use, and reject late or lower-quality replacements. |
| ThumbnailCaptureCoordinator | Shares enumeration and compatible requests. Two captures may run concurrently, at most one in the background. Queued work favors selection, visible cards, focus and then maintenance. |
| ThumbnailRefreshSchedule | Tracks sizes, page results and retries for one panel session. Closing a panel does not clear shared failures. |

The start of capture is the image timestamp. If the user interacts during capture, the newer change remains pending. A normal frame may replace a perspective-corrected frame. A corrected frame cannot replace a normal frame. Keeping the normal image in that case does not count as a capture failure.

## Timing and recovery

- Clicks settle for 400 ms and activation for 500 ms. Continuous clicks coalesce for at most one second before a check. A normal image can refresh 10 seconds after capture for clicks, or 5 seconds for activation. Activating a corrected image permits an immediate upgrade after debounce. Key events can mark an image dirty without capturing typed content.
- Blank frames allow on-demand retry after 120 seconds with Stage Manager on, 10 seconds otherwise. A confirmed foreground click or activation may release the block. A recent failed foreground attempt is rate-limited. Temporary errors use 30 seconds. Protected windows discard history and require a sharing-state recheck. Failure records are bounded at 256.
- StageManagerMonitor reads the system preference `com.apple.WindowManager / GloballyEnabled` on panel entry and normally every two seconds. This is an implementation detail of macOS. An unreadable value preserves the last observation. After 800 ms of stable disablement, discard previous capture requests, reset panel retries and revisit missing or corrected windows, including switcher candidates. Background recovery requires the foreground cache setting and permissions. A hidden window can still return transparent pixels.
- ThumbnailCache logs aggregate counts every 20 completed requests. Direct percent uses first panel lookups, not retries. ForegroundCapture logs trigger, delay, skip reason and write outcome. See the [manual checklist](CHECKLIST.md) for live tests.
