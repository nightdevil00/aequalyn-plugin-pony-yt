// Pony YT: download video and audio from the bar. A horse on the bar opens
// the panel (KitBoxPanel under its slot); the queue, playlists, history and
// offline Whisper transcription live in bin/pony-yt, and this file is its
// face: the state it watches, the choices it keeps, and the panel itself.
// Ported from tonythesuperpony's OmaPony (MIT) for Aequalyn. No keybinds:
// the bar widget (and `aequalyn-watchdog plugin-call pony-yt toggle`, if you
// want one of your own) opens it.
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import "core"
import "root:/plugins/kit"
import "root:/settings/center"

Item {
    id: root
    property var theme: null

    // ---- settings (shared with bin/pony-yt through settings.json) -------------------
    SettingsStore { id: settingsStore }
    readonly property var cfg: {
        const c = {
            download_dir: "~/Videos/PonyYT", audio_dir: "~/Music/PonyYT",
            default_format: "video", auto_transcribe: false, make_subtitles: true,
            whisper_model: "base", max_concurrent: 1, notify: true, panelFollowBar: true
        }
        const v = settingsStore.values || {}
        for (const k in c) if (v[k] !== undefined) c[k] = v[k]
        return c
    }
    function setValue(key, value) { settingsStore.set(key, value) }

    readonly property string stateDir: settingsStore.stateDir
    readonly property string statePath: stateDir + "/state.json"
    readonly property string scriptPath: decodeURIComponent(
        String(Qt.resolvedUrl("bin/pony-yt")).replace(/^file:\/\//, ""))

    // ---- tool presence (yt-dlp, ffmpeg, whisper) --------------------------------------
    property var deps: ({})
    property bool depsKnown: false
    readonly property bool ytDlpAvailable: hasYtDlp()
    function hasYtDlp() { return deps.yt_dlp === true }
    readonly property bool ffmpegAvailable: deps.ffmpeg === true
    property bool installBusy: false
    property string installNote: ""
    function refreshDeps() { depsProc.running = true }

    // ---- the jobs the panel shows ------------------------------------------------------
    property var stateData: ({ "active": [], "history": [], "whisper_available": false, "whisper_engine": "none" })
    readonly property var activeJobs: stateData && stateData.active ? stateData.active : []
    readonly property int activeCount: activeJobsModel.count
    readonly property bool hasActive: activeCount > 0
    readonly property bool whisperAvailable: stateData && stateData.whisper_available === true
    readonly property string whisperEngine: stateData && stateData.whisper_engine ? stateData.whisper_engine : "none"
    property var displayedHistory: []
    property string notice: ""
    Timer { id: noticeTimer; interval: 7000; onTriggered: root.notice = "" }
    function say(text) { root.notice = text; noticeTimer.restart() }

    ListModel { id: activeJobsModel }

    function syncActiveModel(jobs) {
        if (!jobs) jobs = []
        const existingMap = {}
        for (let i = 0; i < activeJobsModel.count; i++) {
            const it = activeJobsModel.get(i)
            existingMap[it.jobId] = i
        }
        const incomingIds = {}
        for (let j = 0; j < jobs.length; j++) {
            const job = jobs[j]
            const jid = String(job.id || "")
            if (!jid) continue
            incomingIds[jid] = true
            const p = (job.progress !== undefined && job.progress !== null) ? Number(job.progress) : 0
            const s = String(job.speed || "--")
            const e = String(job.eta || "--")
            const t = String(job.title || job.url || "")
            const st = String(job.status || "downloading")
            const fmt = String(job.format || "video")
            const pIcon = String(job.platform_icon || "")
            const pCol = String(job.platform_color || "")
            const errMsg = String(job.error_message || "")
            if (existingMap[jid] !== undefined) {
                const idx = existingMap[jid]
                activeJobsModel.setProperty(idx, "jobProgress", p)
                activeJobsModel.setProperty(idx, "jobSpeed", s)
                activeJobsModel.setProperty(idx, "jobEta", e)
                activeJobsModel.setProperty(idx, "jobTitle", t)
                activeJobsModel.setProperty(idx, "jobStatus", st)
                activeJobsModel.setProperty(idx, "jobFormat", fmt)
                activeJobsModel.setProperty(idx, "jobPlatformIcon", pIcon)
                activeJobsModel.setProperty(idx, "jobPlatformColor", pCol)
                activeJobsModel.setProperty(idx, "jobErrorMessage", errMsg)
            } else {
                activeJobsModel.append({
                    "jobId": jid, "jobProgress": p, "jobSpeed": s, "jobEta": e,
                    "jobTitle": t, "jobStatus": st, "jobFormat": fmt,
                    "jobPlatformIcon": pIcon, "jobPlatformColor": pCol, "jobErrorMessage": errMsg
                })
            }
        }
        for (let k = activeJobsModel.count - 1; k >= 0; k--) {
            if (!incomingIds[activeJobsModel.get(k).jobId]) activeJobsModel.remove(k)
        }
    }

    function loadState(raw) {
        try {
            if (raw && raw.trim() !== "") {
                const parsed = JSON.parse(raw)
                root.stateData = parsed
                root.syncActiveModel(parsed.active || [])
                const histSlice = (parsed.history || []).slice(0, 8)
                const cur = root.displayedHistory
                let changed = cur.length !== histSlice.length
                if (!changed) {
                    for (let i = 0; i < histSlice.length; i++) {
                        if (!cur[i] || cur[i].id !== histSlice[i].id
                                || cur[i].transcribing !== histSlice[i].transcribing
                                || cur[i].completed_at !== histSlice[i].completed_at) { changed = true; break }
                    }
                }
                if (changed) root.displayedHistory = histSlice
            }
        } catch (e) {
            console.warn("pony-yt: failed to parse state JSON", e)
        }
    }

    FileView {
        id: stateFile
        path: root.statePath
        watchChanges: true
        printErrors: false
        onLoaded: root.loadState(text())
        onLoadFailed: root.loadState("{}")
        onFileChanged: reload()
    }
    // Belt and braces while the panel is open (the watcher above is the
    // real-time path; the downloads update state.json as they go).
    Timer {
        interval: 1000
        running: panel.shown
        repeat: true
        onTriggered: stateFile.reload()
    }

    // ---- link inspection (the panel's live platform badges) ------------------------------
    function parseMediaUrl(url) {
        if (!url) return null
        const trimmed = String(url).trim()
        if (!trimmed || trimmed.indexOf("http") !== 0) return null
        const lower = trimmed.toLowerCase()
        const hasListParam = /[?&]list=/i.test(trimmed)
        const isPlPath = lower.indexOf("/playlist") !== -1 || lower.indexOf("/sets/") !== -1
        const isPlaylist = hasListParam || isPlPath
        let hasSingleVideo = false
        let singleUrl = trimmed
        const mShort = trimmed.match(/https?:\/\/youtu\.be\/([a-zA-Z0-9_-]+)/i)
        const mWatch = trimmed.match(/https?:\/\/(?:www\.|m\.|music\.)?youtube\.com\/watch\?[^#\s]*/i)
        const mShorts = trimmed.match(/https?:\/\/(?:www\.|m\.|music\.)?youtube\.com\/shorts\/([a-zA-Z0-9_-]+)/i)
        if (mShort && mShort[1]) {
            hasSingleVideo = true
            const tMatch = trimmed.match(/[?&]t=([0-9a-zA-Z]+)/i)
            singleUrl = "https://youtu.be/" + mShort[1] + (tMatch ? "?t=" + tMatch[1] : "")
        } else if (mWatch) {
            const vMatch = trimmed.match(/[?&]v=([a-zA-Z0-9_-]+)/i)
            if (vMatch && vMatch[1]) {
                hasSingleVideo = true
                const tMatch = trimmed.match(/[?&]t=([0-9a-zA-Z]+)/i)
                singleUrl = trimmed.split("?")[0] + "?v=" + vMatch[1] + (tMatch ? "&t=" + tMatch[1] : "")
            }
        } else if (mShorts && mShorts[1]) {
            hasSingleVideo = true
            singleUrl = trimmed.split("?")[0]
        }
        return {
            isPlaylist: isPlaylist, hasSingleVideo: hasSingleVideo,
            singleUrl: singleUrl, isPurePlaylist: isPlaylist && !hasSingleVideo
        }
    }

    function accentColor() { return root.theme ? root.theme.accentPrimary : "#7aa2f7" }

    function detectPlatform(url) {
        if (!url) return null
        const trimmed = String(url).trim()
        if (trimmed === "") return null
        const lower = trimmed.toLowerCase()
        if (lower.indexOf("youtube.com") !== -1 || lower.indexOf("youtu.be") !== -1) {
            if (lower.indexOf("list=") !== -1 || lower.indexOf("/playlist") !== -1)
                return { id: "youtube-playlist", name: "YouTube Playlist", icon: "󰐑", color: "#FF0000" }
            return { id: "youtube", name: "YouTube", icon: "󰗃", color: "#FF0000" }
        }
        if (lower.indexOf("x.com") !== -1 || lower.indexOf("twitter.com") !== -1)
            return { id: "x", name: "X / Twitter", icon: "󰕄", color: "#1DA1F2" }
        if (lower.indexOf("instagram.com") !== -1)
            return { id: "instagram", name: "Instagram", icon: "󰋾", color: "#E1306C" }
        if (lower.indexOf("facebook.com") !== -1 || lower.indexOf("fb.watch") !== -1)
            return { id: "facebook", name: "Facebook", icon: "󰈌", color: "#1877F2" }
        if (lower.indexOf("tiktok.com") !== -1)
            return { id: "tiktok", name: "TikTok", icon: "󰝚", color: "#00F2FE" }
        if (lower.indexOf("reddit.com") !== -1)
            return { id: "reddit", name: "Reddit", icon: "󰑍", color: "#FF4500" }
        if (lower.indexOf("http://") === 0 || lower.indexOf("https://") === 0) {
            if (lower.indexOf("list=") !== -1 || lower.indexOf("/playlist") !== -1)
                return { id: "playlist", name: "Media Playlist", icon: "󰐑", color: root.accentColor() }
            return { id: "web", name: "Web Video", icon: "󰖟", color: root.accentColor() }
        }
        return null
    }

    // ---- actions ---------------------------------------------------------------------------
    function runStatus() { statusProc.running = true }

    function startDownload(mode) {
        const rawUrl = urlField.text.trim()
        if (!rawUrl) return
        if (!root.ytDlpAvailable) { root.say("yt-dlp is not installed yet. Use the install button above."); return }
        const info = root.mediaUrlInfo || root.parseMediaUrl(rawUrl)
        let targetUrl = rawUrl
        let forceFlag = ""
        if (info && info.isPlaylist) {
            if (!mode) { root.showPlaylistConfirm = true; return }
            if (mode === "single") { targetUrl = info.singleUrl || rawUrl; forceFlag = "--no-playlist" }
            else if (mode === "playlist") { targetUrl = rawUrl; forceFlag = "--playlist" }
        }
        const cmd = [root.scriptPath, "add", targetUrl, "--format", root.cfg.default_format]
        if (forceFlag !== "") cmd.push(forceFlag)
        if (root.cfg.auto_transcribe) {
            cmd.push("--transcribe")
            cmd.push(root.cfg.make_subtitles ? "--subtitles" : "--no-subtitles")
            cmd.push("--model", root.cfg.whisper_model)
        } else {
            cmd.push("--no-transcribe")
        }
        addProc.command = cmd
        addProc.running = true
        urlField.text = ""
        root.showPlaylistConfirm = false
    }

    function submitFromField() {
        if (root.showPlaylistConfirm) {
            if (root.mediaUrlInfo && root.mediaUrlInfo.hasSingleVideo) root.startDownload("single")
            else root.startDownload("playlist")
            return
        }
        if (root.mediaUrlInfo && root.mediaUrlInfo.isPlaylist) root.showPlaylistConfirm = true
        else root.startDownload()
    }

    function quickGrab() {
        const cmd = [root.scriptPath, "grab", "--format", root.cfg.default_format]
        if (root.cfg.auto_transcribe) {
            cmd.push("--transcribe")
            cmd.push(root.cfg.make_subtitles ? "--subtitles" : "--no-subtitles")
            cmd.push("--model", root.cfg.whisper_model)
        }
        grabProc.command = cmd
        grabProc.running = true
    }

    function cancelJob(jobId) {
        cancelProc.command = [root.scriptPath, "cancel", jobId]
        cancelProc.running = true
    }
    function clearHistory() { clearProc.running = true }
    function openFile(path) {
        if (!path) return
        openProc.command = [root.scriptPath, "open", path]
        openProc.running = true
    }
    function openFolder(path) {
        openProc.command = [root.scriptPath, "open-dir", path || ""]
        openProc.running = true
    }
    function installDeps() {
        if (installProc.running || root.installBusy) return
        root.installBusy = true
        root.installNote = ""
        installStuck.restart()
        installProc.command = [root.scriptPath, "install-deps"]
        installProc.running = true
    }

    Process {
        id: depsProc
        command: [root.scriptPath, "deps"]
        stdout: StdioCollector {
            onStreamFinished: {
                try { root.deps = JSON.parse(text) } catch (e) { root.deps = ({}) }
                root.depsKnown = true
            }
        }
        onExited: code => { if (code !== 0) { root.depsKnown = true } }
    }
    Process { id: statusProc; command: [root.scriptPath, "status"] }
    Process {
        id: addProc
        stdout: StdioCollector {}
        stderr: StdioCollector {
            onStreamFinished: {
                const t = String(text || "").trim()
                if (t !== "") {
                    let msg = t.split("\n").pop()
                    try { const j = JSON.parse(t); if (j.error) msg = j.error } catch (e) {}
                    root.say(msg)
                }
            }
        }
        onExited: code => { stateFile.reload(); if (code === 0) root.refreshDeps() }
    }
    Process {
        id: grabProc
        stdout: StdioCollector {}
        stderr: StdioCollector {
            onStreamFinished: {
                const t = String(text || "").trim()
                if (t !== "") {
                    let msg = t.split("\n").pop()
                    try { const j = JSON.parse(t); if (j.error) msg = j.error } catch (e) {}
                    root.say(msg)
                }
            }
        }
        onExited: code => { stateFile.reload(); if (code === 0) root.refreshDeps() }
    }
    Process {
        id: cancelProc
        stdout: StdioCollector {}
        onExited: stateFile.reload()
    }
    Process {
        id: clearProc
        command: [root.scriptPath, "clear-history"]
        stdout: StdioCollector {}
        onExited: stateFile.reload()
    }
    Process { id: openProc; stdout: StdioCollector {} }
    Process {
        id: pasteProc
        command: ["wl-paste", "--no-newline"]
        stdout: StdioCollector {
            waitForEnd: true
            onStreamFinished: {
                const raw = String(text || "").trim()
                const match = raw.match(/https?:\/\/[^\s<>"']+/)
                if (match) urlField.text = match[0]
                else root.say("No link on the clipboard.")
            }
        }
    }
    // The one door to root: the helper asks the watchdog's gate to run the
    // pinned install action from plugin.json (pacman installs yt-dlp and
    // ffmpeg), after the approval window shows exactly that command. The
    // helper finds the watchdog binary (behind the wall, PATH alone does
    // not reach it).
    Process {
        id: installProc
        stdout: StdioCollector {
            waitForEnd: true
            onStreamFinished: {
                root.installBusy = false
                installStuck.stop()
                let ok = false
                let denied = String(text || "").indexOf("denied") >= 0
                try {
                    const j = JSON.parse(text)
                    ok = j.ok === true && j.code === 0
                    if (j.error) denied = String(j.error).indexOf("denied") >= 0
                } catch (e) {}
                if (ok) {
                    root.installNote = "yt-dlp installed."
                    root.refreshDeps()
                } else if (denied) {
                    root.installNote = "The install was denied; nothing was installed."
                } else {
                    root.installNote = "The install did not finish. Check the watchdog log."
                }
            }
        }
        onExited: code => {
            if (root.installBusy) {
                root.installBusy = false
                installStuck.stop()
                if (code !== 0) root.installNote = "The install did not finish (exit " + code + ")."
                root.refreshDeps()
            }
        }
    }
    Timer { id: installStuck; interval: 600000; onTriggered: root.installBusy = false }

    // ---- the panel ---------------------------------------------------------------------------
    readonly property string urlText: urlField.text
    readonly property var detectedPlatform: detectPlatform(urlText)
    readonly property var mediaUrlInfo: parseMediaUrl(urlText)
    property bool showPlaylistConfirm: false

    function toggle() { panel.toggle() }
    function open() { panel.open() }
    function close() { panel.close() }

    Timer { id: focusTimer; interval: 80; onTriggered: if (panel.shown) urlField.forceInput() }

    KitBoxPanel {
        id: panel
        pluginId: "pony-yt"
        followBar: root.cfg.panelFollowBar !== false
        implicitWidth: 452 + 2 * panel.insetX
        implicitHeight: 640 + 2 * panel.insetY
        onShownChanged: {
            if (shown) {
                root.refreshDeps()
                root.runStatus()
                stateFile.reload()
                focusTimer.restart()
            } else {
                root.showPlaylistConfirm = false
            }
        }
    Item {
        id: panelBody
        anchors.fill: parent
        anchors.leftMargin: panel.insetX
        anchors.rightMargin: panel.insetX
        anchors.topMargin: panel.insetY
        anchors.bottomMargin: panel.insetY
        visible: panel.shown

        Rectangle {
            anchors.fill: parent
            radius: panel.wearing ? 0 : 16
            color: panel.wearing ? "transparent" : Cc.theme.bgBase
            border.color: panel.wearing ? "transparent" : Cc.theme.bgBorder
            border.width: panel.wearing ? 0 : 1
            clip: true

            Flickable {
                id: flickable
                anchors.fill: parent
                anchors.margins: 14
                contentWidth: width
                contentHeight: mainColumn.implicitHeight
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                flickableDirection: Flickable.VerticalFlick
                ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                ColumnLayout {
                    id: mainColumn
                    width: flickable.width
                    spacing: 10

                    // ---- header
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8
                        Rectangle {
                            width: 38; height: 32; radius: 10
                            color: Cc.alpha(Cc.theme.textPrimary, 0.08)
                            Text {
                                visible: !root.hasActive
                                anchors.centerIn: parent
                                text: "\uEF51"
                                color: Cc.theme.accentPrimary
                                font.family: Cc.mono
                                font.pixelSize: 16
                                                    }
                            AnimatedSprite {
                                visible: root.hasActive
                                anchors.centerIn: parent
                                width: 34; height: 25
                                source: Qt.resolvedUrl("assets/caballoNormal.png")
                                frameWidth: 111; frameHeight: 81; frameCount: 7; frameX: 0; frameY: 0
                                frameRate: 12; interpolate: false
                                running: panel.shown && root.hasActive
                                loops: AnimatedSprite.Infinite
                            }
                        }
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 0
                            Text {
                                text: "Pony YT"
                                color: Cc.theme.textPrimary
                                font.family: Cc.sans; font.pixelSize: 15; font.weight: Font.DemiBold
                            }
                            Text {
                                text: root.hasActive
                                    ? ("Downloading " + root.activeCount + " item" + (root.activeCount > 1 ? "s" : "") + "…")
                                    : "YouTube · X · Instagram · Facebook · TikTok · Reddit"
                                color: Cc.theme.textMuted
                                font.family: Cc.sans; font.pixelSize: 11
                                elide: Text.ElideRight; Layout.fillWidth: true
                            }
                        }
                        CcButton {
                            icon: "󰉋"; text: ""
                            onClicked: root.openFolder("")
                        }
                        CcButton {
                            icon: "󰅖"; text: ""
                            onClicked: panel.close()
                        }
                    }

                    // ---- yt-dlp missing: offer the gate install
                    Rectangle {
                        Layout.fillWidth: true
                        visible: !root.depsKnown || !root.ytDlpAvailable
                        implicitHeight: depsCol.implicitHeight + 20
                        radius: 12
                        color: Cc.alpha(Cc.theme.accentRed, 0.08)
                        border.color: Cc.alpha(Cc.theme.accentRed, 0.35)
                        border.width: 1
                        ColumnLayout {
                            id: depsCol
                            anchors.fill: parent
                            anchors.margins: 10
                            spacing: 6
                            Text {
                                Layout.fillWidth: true
                                wrapMode: Text.Wrap
                                text: !root.depsKnown ? "Checking for yt-dlp…"
                                    : "yt-dlp is not installed, so nothing can download yet."
                                color: Cc.theme.textPrimary
                                font.family: Cc.sans; font.pixelSize: 12; font.weight: Font.DemiBold
                            }
                            Text {
                                Layout.fillWidth: true
                                wrapMode: Text.Wrap
                                visible: root.depsKnown
                                text: "Pony YT installs it (with ffmpeg, for merging and audio) through Aequalyn's approval window: the exact command is shown there, and nothing runs until you approve it."
                                color: Cc.theme.textSecondary
                                font.family: Cc.sans; font.pixelSize: 11
                            }
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8
                                visible: root.depsKnown
                                CcButton {
                                    primary: true
                                    icon: "󰇚"
                                    text: root.installBusy ? "Waiting for approval…" : "Install yt-dlp"
                                    enabled: !root.installBusy && !installProc.running
                                    onClicked: root.installDeps()
                                }
                                Text {
                                    Layout.fillWidth: true
                                    wrapMode: Text.Wrap
                                    visible: root.installNote !== ""
                                    text: root.installNote
                                    color: Cc.theme.textSecondary
                                    font.family: Cc.sans; font.pixelSize: 11
                                }
                            }
                        }
                    }

                    Text {
                        Layout.fillWidth: true
                        visible: root.notice !== ""
                        wrapMode: Text.Wrap
                        text: root.notice
                        color: Cc.theme.accentRed
                        font.family: Cc.sans; font.pixelSize: 11
                    }

                    // ---- url field
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6
                        CcField {
                            id: urlField
                            Layout.fillWidth: true
                            inputWidth: 320
                            placeholder: "Paste a media link…"
                            onAccepted: root.submitFromField()
                        }
                        CcButton {
                            icon: "󰅍"; text: "Paste"
                            onClicked: pasteProc.running = true
                        }
                        CcButton {
                            visible: urlField.text !== ""
                            icon: "󰅖"; text: "Clear"
                            onClicked: urlField.text = ""
                        }
                    }

                    // ---- detected platform
                    Row {
                        visible: root.detectedPlatform !== null
                        spacing: 8
                        Rectangle {
                            implicitWidth: badgeRow.implicitWidth + 14
                            implicitHeight: 22
                            radius: 11
                            color: Cc.alpha(root.detectedPlatform ? root.detectedPlatform.color : Cc.theme.accentPrimary, 0.12)
                            border.color: root.detectedPlatform ? root.detectedPlatform.color : Cc.theme.accentPrimary
                            border.width: 1
                            Row {
                                id: badgeRow
                                anchors.centerIn: parent
                                spacing: 5
                                Text {
                                    text: root.detectedPlatform ? root.detectedPlatform.icon : ""
                                    color: root.detectedPlatform ? root.detectedPlatform.color : Cc.theme.accentPrimary
                                    font.family: Cc.mono; font.pixelSize: 11
                                }
                                Text {
                                    text: (root.detectedPlatform ? root.detectedPlatform.name : "") + " detected"
                                    color: Cc.theme.textPrimary
                                    font.family: Cc.sans; font.pixelSize: 11; font.weight: Font.DemiBold
                                }
                            }
                        }
                    }

                    // ---- playlist notice
                    Rectangle {
                        Layout.fillWidth: true
                        visible: root.mediaUrlInfo && root.mediaUrlInfo.isPlaylist
                        implicitHeight: plCol.implicitHeight + 16
                        radius: 10
                        color: Cc.alpha(Cc.theme.accentRed, 0.07)
                        border.color: Cc.alpha(Cc.theme.accentRed, 0.3)
                        border.width: 1
                        ColumnLayout {
                            id: plCol
                            anchors.fill: parent
                            anchors.margins: 8
                            spacing: 3
                            Row {
                                spacing: 6
                                Text {
                                    text: "󰐑"
                                    color: Cc.theme.accentRed
                                    font.family: Cc.mono; font.pixelSize: 12
                                }
                                Text {
                                    text: (root.mediaUrlInfo && root.mediaUrlInfo.hasSingleVideo)
                                        ? "Playlist or mix link" : "Full playlist link"
                                    color: Cc.theme.accentRed
                                    font.family: Cc.sans; font.pixelSize: 12; font.weight: Font.DemiBold
                                }
                            }
                            Text {
                                Layout.fillWidth: true
                                wrapMode: Text.Wrap
                                text: (root.mediaUrlInfo && root.mediaUrlInfo.hasSingleVideo)
                                    ? "This link points to a single video with a playlist attached. You can download just this video, or queue the whole playlist."
                                    : "This link is a whole playlist. Downloading queues every item in it."
                                color: Cc.theme.textSecondary
                                font.family: Cc.sans; font.pixelSize: 11
                            }
                        }
                    }

                    // ---- format
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 10
                        Text {
                            text: "Format"
                            color: Cc.theme.textSecondary
                            font.family: Cc.sans; font.pixelSize: 12
                        }
                        CcSegments {
                            Layout.fillWidth: true
                            options: [{ key: "video", label: "Video (MP4)" }, { key: "audio", label: "Audio (MP3)" }]
                            current: root.cfg.default_format
                            onChosen: key => root.setValue("default_format", key)
                        }
                    }

                    // ---- whisper (only once a link is typed, like upstream)
                    Rectangle {
                        Layout.fillWidth: true
                        visible: urlField.text.length > 0
                        implicitHeight: whisperCol.implicitHeight + 20
                        radius: 12
                        color: Cc.alpha(Cc.theme.textPrimary, 0.05)
                        border.color: Cc.alpha(Cc.theme.textPrimary, 0.1)
                        border.width: 1
                        ColumnLayout {
                            id: whisperCol
                            anchors.fill: parent
                            anchors.margins: 10
                            spacing: 6
                            ColumnLayout {
                                Layout.fillWidth: true
                                visible: root.whisperAvailable
                                spacing: 2
                                CcToggle {
                                    Layout.fillWidth: true
                                    title: "Offline Whisper transcription"
                                    sub: "Speech to text on this computer, with no cloud. The download finishes first; transcription continues in the background."
                                    checked: root.cfg.auto_transcribe === true
                                    onToggled: v => root.setValue("auto_transcribe", v)
                                }
                                ColumnLayout {
                                    Layout.fillWidth: true
                                    visible: root.cfg.auto_transcribe === true
                                    spacing: 6
                                    CcToggle {
                                        Layout.fillWidth: true
                                        title: "Also make subtitles (.srt and .vtt)"
                                        sub: "Saved beside the media file; players load them on their own."
                                        checked: root.cfg.make_subtitles !== false
                                        onToggled: v => root.setValue("make_subtitles", v)
                                    }
                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 10
                                        Text {
                                            text: "Model"
                                            color: Cc.theme.textSecondary
                                            font.family: Cc.sans; font.pixelSize: 12
                                        }
                                        CcSegments {
                                            Layout.fillWidth: true
                                            options: ["tiny", "base", "small"]
                                            current: root.cfg.whisper_model || "base"
                                            onChosen: key => root.setValue("whisper_model", key)
                                        }
                                    }
                                }
                            }
                            ColumnLayout {
                                Layout.fillWidth: true
                                visible: !root.whisperAvailable
                                spacing: 2
                                Text {
                                    text: "Offline Whisper is not installed"
                                    color: Cc.theme.textPrimary
                                    font.family: Cc.sans; font.pixelSize: 12; font.weight: Font.DemiBold
                                }
                                Text {
                                    Layout.fillWidth: true
                                    wrapMode: Text.Wrap
                                    text: "Transcription stays off (install the whisper-cpp package yourself if you want it). Downloads work either way."
                                    color: Cc.theme.textSecondary
                                    font.family: Cc.sans; font.pixelSize: 11
                                }
                            }
                        }
                    }

                    // ---- the download actions
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8
                        visible: root.mediaUrlInfo && root.mediaUrlInfo.isPlaylist && root.mediaUrlInfo.hasSingleVideo
                        CcButton {
                            Layout.fillWidth: true
                            primary: true
                            icon: "󰕧"; text: "Single video"
                            enabled: root.ytDlpAvailable
                            onClicked: root.startDownload("single")
                        }
                        CcButton {
                            Layout.fillWidth: true
                            icon: "󰐑"; text: "Entire playlist"
                            enabled: root.ytDlpAvailable
                            onClicked: root.showPlaylistConfirm = true
                        }
                    }
                    CcButton {
                        Layout.fillWidth: true
                        visible: root.mediaUrlInfo && root.mediaUrlInfo.isPurePlaylist
                        primary: true
                        icon: "󰐑"; text: "Download entire playlist"
                        enabled: root.ytDlpAvailable
                        onClicked: root.showPlaylistConfirm = true
                    }
                    CcButton {
                        Layout.fillWidth: true
                        visible: !root.mediaUrlInfo || !root.mediaUrlInfo.isPlaylist
                        primary: true
                        icon: "󰇚"; text: "Start download"
                        enabled: root.ytDlpAvailable
                        onClicked: root.startDownload()
                    }

                    // ---- active downloads
                    ColumnLayout {
                        Layout.fillWidth: true
                        visible: activeJobsModel.count > 0
                        spacing: 8
                        Text {
                            text: "Active downloads (" + activeJobsModel.count + ")"
                            color: Cc.theme.textPrimary
                            font.family: Cc.sans; font.pixelSize: 13; font.weight: Font.DemiBold
                        }
                        Repeater {
                            model: activeJobsModel
                            delegate: Rectangle {
                                required property string jobId
                                required property real jobProgress
                                required property string jobSpeed
                                required property string jobEta
                                required property string jobTitle
                                required property string jobStatus
                                required property string jobFormat
                                required property string jobPlatformIcon
                                required property string jobPlatformColor
                                required property string jobErrorMessage

                                Layout.fillWidth: true
                                implicitHeight: activeCol.implicitHeight + 20
                                radius: 12
                                color: Cc.alpha(Cc.theme.textPrimary, 0.05)
                                border.color: jobStatus === "completed" ? Cc.alpha(Cc.theme.accentGreen, 0.6)
                                    : jobStatus === "error" ? Cc.alpha(Cc.theme.accentRed, 0.6)
                                    : Cc.alpha(Cc.theme.accentPrimary, 0.4)
                                border.width: 1

                                ColumnLayout {
                                    id: activeCol
                                    anchors.fill: parent
                                    anchors.margins: 10
                                    spacing: 6
                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 6
                                        Text {
                                            text: jobPlatformIcon || "\uEF51"
                                            color: jobPlatformColor !== "" ? jobPlatformColor : Cc.theme.accentPrimary
                                            font.family: Cc.mono; font.pixelSize: 13
                                        }
                                        Text {
                                            Layout.fillWidth: true
                                            text: jobTitle
                                            elide: Text.ElideRight
                                            color: Cc.theme.textPrimary
                                            font.family: Cc.sans; font.pixelSize: 12; font.weight: Font.DemiBold
                                        }
                                        Rectangle {
                                            visible: jobStatus === "error"
                                            implicitWidth: errTxt.implicitWidth + 10
                                            implicitHeight: 18; radius: 9
                                            color: Cc.alpha(Cc.theme.accentRed, 0.15)
                                            border.color: Cc.theme.accentRed; border.width: 1
                                            Text {
                                                id: errTxt; anchors.centerIn: parent
                                                text: "Error"
                                                color: Cc.theme.accentRed
                                                font.family: Cc.sans; font.pixelSize: 10; font.weight: Font.DemiBold
                                            }
                                        }
                                        Rectangle {
                                            visible: jobStatus === "completed"
                                            implicitWidth: doneTxt.implicitWidth + 10
                                            implicitHeight: 18; radius: 9
                                            color: Cc.alpha(Cc.theme.accentGreen, 0.18)
                                            border.color: Cc.alpha(Cc.theme.accentGreen, 0.7); border.width: 1
                                            Text {
                                                id: doneTxt; anchors.centerIn: parent
                                                text: "Done"
                                                color: Cc.theme.accentGreen
                                                font.family: Cc.sans; font.pixelSize: 10; font.weight: Font.DemiBold
                                            }
                                        }
                                        Rectangle {
                                            visible: jobStatus === "queued"
                                            implicitWidth: queueTxt.implicitWidth + 10
                                            implicitHeight: 18; radius: 9
                                            color: Cc.alpha(Cc.theme.accentPrimary, 0.15)
                                            border.color: Cc.theme.accentPrimary; border.width: 1
                                            Text {
                                                id: queueTxt; anchors.centerIn: parent
                                                text: "Queued"
                                                color: Cc.theme.accentPrimary
                                                font.family: Cc.sans; font.pixelSize: 10; font.weight: Font.DemiBold
                                            }
                                        }
                                        Rectangle {
                                            implicitWidth: fmtTxt.implicitWidth + 10
                                            implicitHeight: 18; radius: 9
                                            color: Cc.alpha(Cc.theme.textPrimary, 0.08)
                                            Text {
                                                id: fmtTxt; anchors.centerIn: parent
                                                text: (jobFormat || "video").toUpperCase()
                                                color: Cc.theme.textSecondary
                                                font.family: Cc.sans; font.pixelSize: 10
                                            }
                                        }
                                        CcButton {
                                            visible: jobStatus !== "completed"
                                            icon: "󰅖"; text: ""
                                            onClicked: root.cancelJob(jobId)
                                        }
                                    }
                                    Item {
                                        Layout.fillWidth: true
                                        height: 28
                                        visible: jobStatus === "downloading" || jobStatus === "processing" || jobStatus === "completed"
                                        Item {
                                            width: 38; height: 28
                                            x: Math.max(0, Math.min(parent.width - width,
                                                  (parent.width - width) * (Math.max(0, Math.min(100, jobProgress)) / 100.0)))
                                            Behavior on x { NumberAnimation { duration: 120; easing.type: Easing.Linear } }
                                            AnimatedSprite {
                                                anchors.fill: parent
                                                source: Qt.resolvedUrl("assets/caballoNormal.png")
                                                frameWidth: 111; frameHeight: 81; frameCount: 7; frameX: 0; frameY: 0
                                                frameRate: 14; interpolate: false
                                                running: panel.shown && (jobStatus === "downloading" || jobStatus === "processing")
                                                loops: AnimatedSprite.Infinite
                                            }
                                        }
                                    }
                                    Rectangle {
                                        Layout.fillWidth: true
                                        height: 6; radius: 3
                                        color: Cc.alpha(Cc.theme.textPrimary, 0.12)
                                        Rectangle {
                                            height: parent.height
                                            width: jobStatus === "queued" ? 0
                                                : Math.max(0, Math.min(parent.width, parent.width * (Math.max(0, Math.min(100, jobProgress)) / 100.0)))
                                            radius: 3
                                            color: jobStatus === "completed" ? Cc.theme.accentGreen
                                                : jobStatus === "error" ? Cc.theme.accentRed : Cc.theme.accentPrimary
                                            Behavior on width { NumberAnimation { duration: 120; easing.type: Easing.Linear } }
                                        }
                                    }
                                    Text {
                                        Layout.fillWidth: true
                                        text: jobStatus === "queued"
                                            ? "Queued, waiting for a free slot…"
                                            : jobStatus === "completed"
                                              ? "Download complete (100%)"
                                              : jobStatus === "error"
                                                ? (jobErrorMessage || "Download failed")
                                                : ((jobProgress > 0 ? (jobProgress.toFixed(1) + "%") : "0%")
                                                   + (jobSpeed && jobSpeed !== "--" ? (" · " + jobSpeed) : "")
                                                   + (jobEta && jobEta !== "--" ? (" · ETA " + jobEta) : ""))
                                        color: jobStatus === "completed" ? Cc.theme.accentGreen
                                            : jobStatus === "error" ? Cc.theme.accentRed
                                            : jobStatus === "queued" ? Cc.theme.accentPrimary
                                            : Cc.theme.textSecondary
                                        font.family: Cc.sans; font.pixelSize: 11
                                        elide: Text.ElideRight
                                    }
                                }
                            }
                        }
                    }

                    // ---- recent downloads
                    ColumnLayout {
                        Layout.fillWidth: true
                        visible: root.displayedHistory.length > 0
                        spacing: 8
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8
                            Text {
                                Layout.fillWidth: true
                                text: "Recent downloads"
                                color: Cc.theme.textPrimary
                                font.family: Cc.sans; font.pixelSize: 13; font.weight: Font.DemiBold
                            }
                            CcButton {
                                icon: "󰆴"; text: "Clear history"
                                onClicked: root.clearHistory()
                            }
                        }
                        Repeater {
                            model: root.displayedHistory
                            delegate: Rectangle {
                                required property var modelData
                                Layout.fillWidth: true
                                implicitHeight: histRow.implicitHeight + 16
                                radius: 12
                                color: Cc.alpha(Cc.theme.textPrimary, 0.05)
                                RowLayout {
                                    id: histRow
                                    anchors.fill: parent
                                    anchors.margins: 8
                                    spacing: 8
                                    Text {
                                        text: modelData.platform_icon || "\uEF51"
                                        color: modelData.platform_color || Cc.theme.accentPrimary
                                        font.family: Cc.mono; font.pixelSize: 13
                                    }
                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 1
                                        Text {
                                            Layout.fillWidth: true
                                            text: modelData.title || "Untitled"
                                            elide: Text.ElideRight
                                            color: Cc.theme.textPrimary
                                            font.family: Cc.sans; font.pixelSize: 12
                                        }
                                        Row {
                                            spacing: 6
                                            Text {
                                                text: (modelData.format || "video").toUpperCase()
                                                      + (modelData.file_size ? (" · " + modelData.file_size) : "")
                                                color: Cc.theme.textMuted
                                                font.family: Cc.sans; font.pixelSize: 11
                                            }
                                            Rectangle {
                                                visible: !!modelData.transcribing
                                                implicitWidth: trTxt.implicitWidth + 12
                                                implicitHeight: 16; radius: 8
                                                color: Cc.alpha(Cc.theme.accentPrimary, 0.15)
                                                Text {
                                                    id: trTxt; anchors.centerIn: parent
                                                    text: "Transcribing…"
                                                    color: Cc.theme.accentPrimary
                                                    font.family: Cc.sans; font.pixelSize: 10; font.weight: Font.DemiBold
                                                }
                                            }
                                            Rectangle {
                                                visible: !!modelData.has_subtitles && !modelData.transcribing
                                                implicitWidth: ccTxt.implicitWidth + 10
                                                implicitHeight: 16; radius: 8
                                                color: Cc.alpha(Cc.theme.accentPrimary, 0.12)
                                                Text {
                                                    id: ccTxt; anchors.centerIn: parent
                                                    text: "CC / Subs"
                                                    color: Cc.theme.accentPrimary
                                                    font.family: Cc.sans; font.pixelSize: 10
                                                }
                                            }
                                        }
                                    }
                                    CcButton {
                                        icon: "󰐊"; text: "Play"
                                        onClicked: root.openFile(modelData.output_file)
                                    }
                                    CcButton {
                                        icon: "󰉋"; text: "Folder"
                                        onClicked: root.openFolder(modelData.output_file)
                                    }
                                }
                            }
                        }
                    }

                    // ---- settings & folders
                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: setCol.implicitHeight + 20
                        radius: 12
                        color: Cc.alpha(Cc.theme.textPrimary, 0.04)
                        border.color: Cc.alpha(Cc.theme.textPrimary, 0.08)
                        border.width: 1
                        ColumnLayout {
                            id: setCol
                            anchors.fill: parent
                            anchors.margins: 10
                            spacing: 4
                            CcToggle {
                                Layout.fillWidth: true
                                title: "Follow the bar's panels"
                                sub: "Its shape and surface as Atelier gives the bar widgets' panels. Off: a plain frame of its own."
                                checked: root.cfg.panelFollowBar !== false
                                onToggled: v => root.setValue("panelFollowBar", v)
                            }
                            CcToggle {
                                Layout.fillWidth: true
                                title: "Notifications"
                                sub: "Say when a download (or its transcription) is ready."
                                checked: root.cfg.notify !== false
                                onToggled: v => root.setValue("notify", v)
                            }
                            Text {
                                Layout.fillWidth: true
                                wrapMode: Text.Wrap
                                text: "Video goes to " + (root.deps.download_dir || root.cfg.download_dir)
                                      + ". Audio goes to " + (root.deps.audio_dir || root.cfg.audio_dir)
                                      + ". " + (root.deps.max_concurrent || root.cfg.max_concurrent) + " download"
                                      + ((root.deps.max_concurrent || root.cfg.max_concurrent) === 1 ? "" : "s") + " at a time. Right-click the horse on the bar to grab the link in your selection or clipboard; middle-click opens the download folder."
                                color: Cc.theme.textMuted
                                font.family: Cc.sans; font.pixelSize: 11
                            }
                        }
                    }
                }
            }

            // ---- playlist choice (overlay)
            Rectangle {
                anchors.fill: parent
                visible: root.showPlaylistConfirm
                z: 10
                color: Cc.alpha(Cc.theme.bgBase, 0.82)
                MouseArea {
                    anchors.fill: parent
                    onClicked: root.showPlaylistConfirm = false
                }
                Rectangle {
                    width: Math.min(parent.width - 32, 360)
                    height: confirmCol.implicitHeight + 32
                    anchors.centerIn: parent
                    radius: 16
                    color: Cc.theme.bgSurface
                    border.color: Cc.theme.bgBorder
                    border.width: 1
                    MouseArea {
                        anchors.fill: parent
                        onClicked: {}
                    }
                    ColumnLayout {
                        id: confirmCol
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.margins: 16
                        spacing: 12
                        Row {
                            spacing: 8
                            Text {
                                text: "󰐑"
                                color: Cc.theme.accentPrimary
                                font.family: Cc.mono; font.pixelSize: 15
                            }
                            Text {
                                text: (root.mediaUrlInfo && root.mediaUrlInfo.hasSingleVideo)
                                    ? "Playlist or mix detected" : "Queue the entire playlist?"
                                color: Cc.theme.textPrimary
                                font.family: Cc.sans; font.pixelSize: 14; font.weight: Font.DemiBold
                            }
                        }
                        Text {
                            Layout.fillWidth: true
                            wrapMode: Text.Wrap
                            text: (root.mediaUrlInfo && root.mediaUrlInfo.hasSingleVideo)
                                ? "This link contains both a single video and an attached playlist or mix. Download just this video, or queue the entire playlist?"
                                : "This link is a whole playlist and will queue every item in it."
                            color: Cc.theme.textSecondary
                            font.family: Cc.sans; font.pixelSize: 12
                        }
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 8
                            visible: root.mediaUrlInfo && root.mediaUrlInfo.hasSingleVideo
                            CcButton {
                                Layout.fillWidth: true
                                primary: true
                                icon: "󰕧"; text: "Single video only"
                                onClicked: { root.showPlaylistConfirm = false; root.startDownload("single") }
                            }
                            CcButton {
                                Layout.fillWidth: true
                                icon: "󰐑"; text: "Entire playlist"
                                onClicked: { root.showPlaylistConfirm = false; root.startDownload("playlist") }
                            }
                            CcButton {
                                Layout.fillWidth: true
                                icon: "󰅖"; text: "Cancel"
                                onClicked: root.showPlaylistConfirm = false
                            }
                        }
                    }
                }
            }
        }
    }
    }

    IpcHandler {
        target: "pony-yt"
        function toggle(): void { root.toggle() }
        function open(): void { root.open() }
        function close(): void { root.close() }
        function status(): string {
            return JSON.stringify({
                open: panel.shown, active: root.activeCount,
                yt_dlp: root.ytDlpAvailable, whisper: root.whisperAvailable
            })
        }
    }
    Component.onCompleted: {
        PonyYtHost.svc = root
        root.refreshDeps()
        root.runStatus()
    }
    Component.onDestruction: if (PonyYtHost.svc === root) PonyYtHost.svc = null
}
