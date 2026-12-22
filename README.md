# Pony YT

A video and audio downloader on your bar: paste a link, pick video or audio,
and watch it gallop home. YouTube, X, Instagram, Facebook, TikTok, Reddit and
generic web video, powered by `yt-dlp` — with playlists, a download queue,
history, and optional offline Whisper transcription and subtitles.

Pony YT runs **boxed**: it is a background plugin behind Aequalyn's wall, in
its own process. Its horse on the bar is drawn over a slot the bar keeps for
it, and its panel opens under that slot. A crash in Pony YT can only leave an
empty slot on the bar — never a broken desktop.

## What it needs

- **yt-dlp and ffmpeg.** If they are missing, the panel says so and offers to
  install them. The install runs through Aequalyn's root gate: the approval
  window shows the exact command (`pacman -S --needed --noconfirm yt-dlp
  ffmpeg`, the only root action this plugin declares), and nothing runs until
  you approve it there. A `yt-dlp` executable in
  `~/.local/state/aequalyn/pony-yt/bin/` works too.
- **The internet**, for the downloads themselves.
- **~/Videos and ~/Music, to write** — finished files land in
  `~/Videos/PonyYT` and `~/Music/PonyYT`.
- **Notifications**, when a download or a transcription is ready.

Optional: **whisper-cpp** for offline transcription. Without it the
transcription switch stays off and downloads work either way. Models
(tiny, base, small) download once into the plugin's own folder.

## Using it

- Click the horse on the bar to open the panel. Paste a link (or use the
  Paste button), choose Video or Audio, and press Start download.
- A link that carries a playlist asks first: single video, or the entire
  playlist? A whole playlist queues every item with its real title.
- Active downloads show live progress, speed and ETA, and can be cancelled.
  Recent downloads can be played, shown in the file manager, or cleared.
- **Right-click** the horse to grab the link in your selection or clipboard
  and download it straight away. **Middle-click** opens the download folder.
- There are **no keybinds**: the panel toggle is
  `aequalyn-watchdog plugin-call pony-yt toggle` if you ever want to bind
  one yourself, and `qs ipc --pid <pid> call pony-yt status` (see
  `aequalyn-watchdog status` for the pid) reports on the queue.

Settings live in `~/.local/state/aequalyn/pony-yt/settings.json` (the panel's
switches for format, transcription, subtitles, model, notifications and
panel look, plus `download_dir`/`audio_dir` — kept under `~/Videos` and
`~/Music` — `max_concurrent` and `default_format`). Jobs and history are in
`state.json` beside it.

One download runs at a time by default. Behind the wall the plugin has a
512 MiB memory budget, and a download's yt-dlp + ffmpeg peak inside it:
big merges can trip the budget, which restarts the plugin and fails the
job. Two cures: keep one download at a time (the default), or raise this
plugin's budget in `~/.config/aequalyn/watchdog.json`:

```json
{ "pluginRamMbById": { "pony-yt": 1536 } }
```

then restart the watchdog (`aequalyn-watchdog restart pony-yt` is not
enough for a config change: `aequalyn-watchdog stop` + `start`, or a
re-login).

## Credits

Ported from [OmaPony](https://github.com/tonythesuperpony/omapony) by
tonythesuperpony (MIT), including its galloping-pony progress sprite.
OmaPony's superkey link-grab and Omarchy shell glue were left behind — the
Aequalyn port is boxed, keybind-free and compositor-independent
(Hyprland, niri and labwc alike).
