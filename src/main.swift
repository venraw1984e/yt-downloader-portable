import Cocoa
import Foundation

// MARK: - Models & Helpers

enum DownloadFormat: Int, CaseIterable {
    case mp4Compatible = 0
    case bestQuality = 1
    case mp3Audio = 2

    var title: String {
        switch self {
        case .mp4Compatible:
            return "Video MP4 (H.264 — Kompatibel Mac & Windows)"
        case .bestQuality:
            return "Video Kualitas Terbaik (bisa 4K .webm/.mkv)"
        case .mp3Audio:
            return "Audio Saja (MP3)"
        }
    }

    var ytDlpArgs: [String] {
        switch self {
        case .mp4Compatible:
            return [
                "-f", "bv*[vcodec^=avc1]+ba[ext=m4a]/b[ext=mp4]/bv*+ba/b",
                "--merge-output-format", "mp4"
            ]
        case .bestQuality:
            return []
        case .mp3Audio:
            return ["-x", "--audio-format", "mp3"]
        }
    }
}

struct ToolPaths {
    let ytDlp: String?
    let ffmpeg: String?

    var isReady: Bool { ytDlp != nil }
    var hasFfmpeg: Bool { ffmpeg != nil }
    var allPresent: Bool { ytDlp != nil && ffmpeg != nil }

    static func discover() -> ToolPaths {
        return ToolPaths(
            ytDlp: findExecutable(named: "yt-dlp"),
            ffmpeg: findExecutable(named: "ffmpeg")
        )
    }

    static func appSupportBinDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("YTDownloader/bin", isDirectory: true)
    }

    static func portableBinDirectory() -> URL {
        return Bundle.main.bundleURL
            .deletingLastPathComponent()
            .appendingPathComponent("bin", isDirectory: true)
    }

    static func writableBinDirectory() throws -> URL {
        let fm = FileManager.default
        let candidates = [portableBinDirectory(), appSupportBinDirectory()]
        for dir in candidates {
            do {
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                let probe = dir.appendingPathComponent(".write_probe_\(UUID().uuidString)")
                try Data("ok".utf8).write(to: probe)
                try fm.removeItem(at: probe)
                return dir
            } catch {
                continue
            }
        }
        throw NSError(
            domain: "YTDownloader",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: "Tidak ada folder bin yang dapat ditulisi."]
        )
    }

    static func candidateDirectories() -> [String] {
        var dirs: [String] = []
        if let resBin = Bundle.main.resourceURL?.appendingPathComponent("bin").path {
            dirs.append(resBin)
        }
        dirs.append(portableBinDirectory().path)
        dirs.append(appSupportBinDirectory().path)
        dirs.append("/opt/homebrew/bin")
        dirs.append("/usr/local/bin")
        dirs.append(
            FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".local/bin")
                .path
        )
        if let envPath = ProcessInfo.processInfo.environment["PATH"] {
            dirs.append(contentsOf: envPath.split(separator: ":").map(String.init))
        }
        var seen = Set<String>()
        return dirs.filter { seen.insert($0).inserted }
    }

    static func findExecutable(named name: String) -> String? {
        let fm = FileManager.default
        for dir in candidateDirectories() {
            let full = (dir as NSString).appendingPathComponent(name)
            if fm.isExecutableFile(atPath: full) {
                return full
            }
        }
        return nil
    }
}

struct ProgressUpdate {
    let percent: Double?
    let speed: String?
    let eta: String?
    let phaseMessage: String?
}

func parseYtDlpLine(_ line: String) -> ProgressUpdate? {
    let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty { return nil }

    if trimmed.hasPrefix("[download]") {
        if let pctMatch = trimmed.range(of: #"(\d+(?:\.\d+)?)%"#, options: .regularExpression) {
            let pctStr = String(trimmed[pctMatch]).dropLast()
            let pct = Double(pctStr)
            var speed: String?
            var eta: String?
            if let atRange = trimmed.range(of: #"at\s+(\S+)"#, options: .regularExpression) {
                let sub = String(trimmed[atRange])
                speed = sub.replacingOccurrences(of: #"^at\s+"#, with: "", options: .regularExpression)
            }
            if let etaRange = trimmed.range(of: #"ETA\s+(\S+)"#, options: .regularExpression) {
                let sub = String(trimmed[etaRange])
                eta = sub.replacingOccurrences(of: #"^ETA\s+"#, with: "", options: .regularExpression)
            }
            return ProgressUpdate(percent: pct, speed: speed, eta: eta, phaseMessage: nil)
        }
        if trimmed.contains("has already been downloaded") {
            return ProgressUpdate(percent: 100.0, speed: nil, eta: nil, phaseMessage: "File sudah ada di folder tujuan.")
        }
        if trimmed.contains("Destination:") {
            return ProgressUpdate(percent: nil, speed: nil, eta: nil, phaseMessage: "Menyiapkan unduhan...")
        }
    } else if trimmed.hasPrefix("[Merger]") {
        return ProgressUpdate(percent: nil, speed: nil, eta: nil, phaseMessage: "Menggabungkan video dan audio (ffmpeg)...")
    } else if trimmed.hasPrefix("[ExtractAudio]") {
        return ProgressUpdate(percent: nil, speed: nil, eta: nil, phaseMessage: "Mengonversi audio ke MP3 (ffmpeg)...")
    } else if trimmed.hasPrefix("[youtube]") {
        return ProgressUpdate(percent: nil, speed: nil, eta: nil, phaseMessage: "Mengambil informasi video dari YouTube...")
    } else if trimmed.lowercased().hasPrefix("[instagram]") {
        return ProgressUpdate(percent: nil, speed: nil, eta: nil, phaseMessage: "Mengambil informasi video dari Instagram...")
    } else if trimmed.contains("Sleeping") {
        return ProgressUpdate(percent: nil, speed: nil, eta: nil, phaseMessage: "Menunggu jeda batas kecepatan situs...")
    }
    return nil
}

// MARK: - Portable Tool Auto-Downloader

enum ToolInstaller {
    static let ytDlpMacOSURL = URL(string: "https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp_macos")!
    static let ffmpegIndexURL = URL(string: "https://ffmpeg.martin-riedl.de/")!

    static var archSlug: String {
        #if arch(arm64)
        return "arm64"
        #else
        return "amd64"
        #endif
    }

    static func resolveFfmpegArchiveURLs(fromHTML html: String, arch: String = archSlug) -> (ffmpeg: URL?, ffprobe: URL?) {
        func firstMatch(pattern: String) -> String? {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { return nil }
            let range = NSRange(html.startIndex..<html.endIndex, in: html)
            guard let match = regex.firstMatch(in: html, options: [], range: range),
                  let swiftRange = Range(match.range, in: html) else { return nil }
            return String(html[swiftRange])
        }

        let escapedArch = NSRegularExpression.escapedPattern(for: arch)
        let releasePatternFfmpeg = "download/macos/\(escapedArch)/[0-9]+_[0-9]+\\.[0-9]+(?:\\.[0-9]+)?/ffmpeg\\.zip"
        let anyPatternFfmpeg = "download/macos/\(escapedArch)/[^\"'\\s<>]+/ffmpeg\\.zip"
        let releasePatternFfprobe = "download/macos/\(escapedArch)/[0-9]+_[0-9]+\\.[0-9]+(?:\\.[0-9]+)?/ffprobe\\.zip"
        let anyPatternFfprobe = "download/macos/\(escapedArch)/[^\"'\\s<>]+/ffprobe\\.zip"

        let ffmpegRel = firstMatch(pattern: releasePatternFfmpeg) ?? firstMatch(pattern: anyPatternFfmpeg)
        let ffprobeRel = firstMatch(pattern: releasePatternFfprobe) ?? firstMatch(pattern: anyPatternFfprobe)

        let base = "https://ffmpeg.martin-riedl.de/"
        return (
            ffmpegRel.flatMap { URL(string: base + $0) },
            ffprobeRel.flatMap { URL(string: base + $0) }
        )
    }

    static func fetchLatestFfmpegArchiveURLs(arch: String = archSlug) throws -> (ffmpeg: URL, ffprobe: URL?) {
        let sem = DispatchSemaphore(value: 0)
        var resultData: Data?
        var resultError: Error?

        var req = URLRequest(url: ffmpegIndexURL, timeoutInterval: 20)
        req.setValue("YTDownloader/1.0", forHTTPHeaderField: "User-Agent")

        URLSession.shared.dataTask(with: req) { data, _, error in
            resultData = data
            resultError = error
            sem.signal()
        }.resume()
        sem.wait()

        if let err = resultError { throw err }
        guard let data = resultData, let html = String(data: data, encoding: .utf8) else {
            throw NSError(domain: "YTDownloader", code: 2, userInfo: [NSLocalizedDescriptionKey: "Gagal membaca halaman unduhan ffmpeg."])
        }

        let resolved = resolveFfmpegArchiveURLs(fromHTML: html, arch: arch)
        guard let ffmpegURL = resolved.ffmpeg else {
            throw NSError(domain: "YTDownloader", code: 3, userInfo: [NSLocalizedDescriptionKey: "URL ffmpeg statis untuk \(arch) tidak ditemukan."])
        }
        return (ffmpegURL, resolved.ffprobe)
    }
}

final class DownloadSessionHelper: NSObject, URLSessionDownloadDelegate {
    private var onProgress: ((Double?, Int64, Int64) -> Void)?
    private var completion: ((Result<URL, Error>) -> Void)?
    private var activeTask: URLSessionDownloadTask?
    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 600
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }()

    func download(url: URL, onProgress: @escaping (Double?, Int64, Int64) -> Void, completion: @escaping (Result<URL, Error>) -> Void) {
        self.onProgress = onProgress
        self.completion = completion
        var req = URLRequest(url: url)
        req.setValue("YTDownloader/1.0", forHTTPHeaderField: "User-Agent")
        let task = session.downloadTask(with: req)
        self.activeTask = task
        task.resume()
    }

    func cancel() {
        activeTask?.cancel()
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        let pct: Double? = totalBytesExpectedToWrite > 0
            ? (Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)) * 100.0
            : nil
        onProgress?(pct, totalBytesWritten, totalBytesExpectedToWrite)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        if let http = downloadTask.response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            completion?(.failure(NSError(
                domain: "YTDownloader",
                code: http.statusCode,
                userInfo: [NSLocalizedDescriptionKey: "Server mengembalikan HTTP \(http.statusCode)."]
            )))
            completion = nil
            return
        }
        let tempCopy = FileManager.default.temporaryDirectory.appendingPathComponent("ytdl_\(UUID().uuidString)")
        do {
            try FileManager.default.moveItem(at: location, to: tempCopy)
            completion?(.success(tempCopy))
        } catch {
            completion?(.failure(error))
        }
        completion = nil
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let err = error else { return }
        completion?(.failure(err))
        completion = nil
    }
}

// MARK: - App Delegate & Main Window

final class AppDelegate: NSObject, NSApplicationDelegate, NSTextFieldDelegate {
    private var window: NSWindow!
    private var statusBadge: NSTextField!
    private var refreshToolsButton: NSButton!

    private var urlField: NSTextField!
    private var pasteButton: NSButton!
    private var clearUrlButton: NSButton!

    private var formatPopup: NSPopUpButton!
    private var playlistCheckbox: NSButton!

    private var folderLabel: NSTextField!
    private var chooseFolderButton: NSButton!
    private var openFolderButton: NSButton!

    private var downloadButton: NSButton!
    private var cancelButton: NSButton!
    private var progressBar: NSProgressIndicator!
    private var statusLabel: NSTextField!

    private var logView: NSTextView!
    private var clearLogButton: NSButton!

    private var outputFolderURL: URL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")
    private var tools = ToolPaths.discover()

    private var currentProcess: Process?
    private var outputPipe: Pipe?
    private var lineBuffer = Data()
    private var wasCancelled = false
    private var isDownloading = false
    private var isInstallingTools = false
    private var activeDownloadHelper: DownloadSessionHelper?

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMenuBar()
        setupWindow()
        refreshToolStatus()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        window.makeFirstResponder(urlField)

        if !tools.allPresent {
            ensureMissingToolsInstalled(autoTriggered: true, thenDownloadVideo: false)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        activeDownloadHelper?.cancel()
        if let proc = currentProcess, proc.isRunning {
            kill(proc.processIdentifier, SIGINT)
            proc.terminate()
        }
    }

    // MARK: - Menu Bar (enables Cmd+C/V/A/Q)

    private func setupMenuBar() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Tentang YT Downloader", action: #selector(showAbout), keyEquivalent: "")
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "Keluar YT Downloader", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu

        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu

        NSApp.mainMenu = mainMenu
    }

    @objc private func showAbout() {
        let alert = NSAlert()
        alert.messageText = "YT Downloader Portable"
        alert.informativeText = """
        Aplikasi portable berbasis yt-dlp dan ffmpeg untuk mengunduh video MP4 atau audio MP3 dari YouTube dan Instagram (Reel/postingan publik).
        Jika yt-dlp atau ffmpeg belum tersedia, aplikasi dapat mengunduhnya otomatis tanpa perlu memasang Homebrew.

        Gunakan hanya untuk konten yang boleh kamu unduh (milik sendiri, berlisensi bebas, atau seizin pemiliknya).
        """
        alert.alertStyle = .informational
        alert.runModal()
    }

    // MARK: - UI Construction

    private func setupWindow() {
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 540),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "YT Downloader"
        window.minSize = NSSize(width: 560, height: 480)
        window.center()

        guard let contentView = window.contentView else { return }

        let titleLabel = NSTextField(labelWithString: "YT Downloader")
        titleLabel.font = NSFont.systemFont(ofSize: 20, weight: .bold)

        let subtitleLabel = NSTextField(labelWithString: "Tempel link YouTube atau Instagram lalu klik Download")
        subtitleLabel.font = NSFont.systemFont(ofSize: 12)
        subtitleLabel.textColor = .secondaryLabelColor

        statusBadge = NSTextField(labelWithString: "Memeriksa alat...")
        statusBadge.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        statusBadge.alignment = .right

        refreshToolsButton = NSButton(title: "Cek Alat", target: self, action: #selector(onRefreshTools))
        refreshToolsButton.bezelStyle = .rounded
        refreshToolsButton.controlSize = .small

        let urlLabel = NSTextField(labelWithString: "Link YouTube / Instagram:")
        urlLabel.font = NSFont.systemFont(ofSize: 13, weight: .semibold)

        urlField = NSTextField()
        urlField.placeholderString = "https://www.youtube.com/watch?v=..."
        urlField.font = NSFont.systemFont(ofSize: 13)
        urlField.delegate = self
        urlField.lineBreakMode = .byTruncatingTail

        pasteButton = NSButton(title: "Tempel", target: self, action: #selector(onPasteUrl))
        pasteButton.bezelStyle = .rounded

        clearUrlButton = NSButton(title: "Hapus", target: self, action: #selector(onClearUrl))
        clearUrlButton.bezelStyle = .rounded

        let formatLabel = NSTextField(labelWithString: "Format:")
        formatLabel.font = NSFont.systemFont(ofSize: 13, weight: .semibold)

        formatPopup = NSPopUpButton()
        for fmt in DownloadFormat.allCases {
            formatPopup.addItem(withTitle: fmt.title)
        }
        formatPopup.selectItem(at: 0)

        playlistCheckbox = NSButton(checkboxWithTitle: "Unduh seluruh playlist (jika link berisi &list=)", target: nil, action: nil)
        playlistCheckbox.state = .off
        playlistCheckbox.font = NSFont.systemFont(ofSize: 12)

        let folderTitle = NSTextField(labelWithString: "Simpan ke:")
        folderTitle.font = NSFont.systemFont(ofSize: 13, weight: .semibold)

        folderLabel = NSTextField(labelWithString: outputFolderURL.path)
        folderLabel.font = NSFont.systemFont(ofSize: 12)
        folderLabel.textColor = .secondaryLabelColor
        folderLabel.lineBreakMode = .byTruncatingMiddle

        chooseFolderButton = NSButton(title: "Pilih Folder...", target: self, action: #selector(onChooseFolder))
        chooseFolderButton.bezelStyle = .rounded

        openFolderButton = NSButton(title: "Buka Folder", target: self, action: #selector(onOpenFolder))
        openFolderButton.bezelStyle = .rounded

        downloadButton = NSButton(title: "Download", target: self, action: #selector(onDownload))
        downloadButton.bezelStyle = .rounded
        downloadButton.keyEquivalent = "\r"
        downloadButton.controlSize = .large

        cancelButton = NSButton(title: "Batalkan", target: self, action: #selector(onCancel))
        cancelButton.bezelStyle = .rounded
        cancelButton.controlSize = .large
        cancelButton.isEnabled = false

        progressBar = NSProgressIndicator()
        progressBar.style = .bar
        progressBar.isIndeterminate = false
        progressBar.minValue = 0
        progressBar.maxValue = 100
        progressBar.doubleValue = 0

        statusLabel = NSTextField(labelWithString: "Siap. Masukkan link YouTube atau Instagram untuk mulai mengunduh.")
        statusLabel.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        statusLabel.lineBreakMode = .byTruncatingTail

        let logTitle = NSTextField(labelWithString: "Log Proses:")
        logTitle.font = NSFont.systemFont(ofSize: 12, weight: .semibold)

        clearLogButton = NSButton(title: "Bersihkan Log", target: self, action: #selector(onClearLog))
        clearLogButton.bezelStyle = .rounded
        clearLogButton.controlSize = .small

        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .bezelBorder

        logView = NSTextView()
        logView.isEditable = false
        logView.isSelectable = true
        logView.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        logView.textContainerInset = NSSize(width: 6, height: 6)
        logView.autoresizingMask = [.width]
        scrollView.documentView = logView

        let allViews: [NSView] = [
            titleLabel, subtitleLabel, statusBadge, refreshToolsButton,
            urlLabel, urlField, pasteButton, clearUrlButton,
            formatLabel, formatPopup, playlistCheckbox,
            folderTitle, folderLabel, chooseFolderButton, openFolderButton,
            downloadButton, cancelButton, progressBar, statusLabel,
            logTitle, clearLogButton, scrollView
        ]
        for v in allViews {
            v.translatesAutoresizingMaskIntoConstraints = false
            contentView.addSubview(v)
        }

        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 18),
            titleLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),

            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            subtitleLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),

            refreshToolsButton.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            refreshToolsButton.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),

            statusBadge.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            statusBadge.trailingAnchor.constraint(equalTo: refreshToolsButton.leadingAnchor, constant: -8),
            statusBadge.leadingAnchor.constraint(greaterThanOrEqualTo: titleLabel.trailingAnchor, constant: 12),

            urlLabel.topAnchor.constraint(equalTo: subtitleLabel.bottomAnchor, constant: 18),
            urlLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),

            urlField.topAnchor.constraint(equalTo: urlLabel.bottomAnchor, constant: 6),
            urlField.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),

            pasteButton.centerYAnchor.constraint(equalTo: urlField.centerYAnchor),
            pasteButton.leadingAnchor.constraint(equalTo: urlField.trailingAnchor, constant: 8),

            clearUrlButton.centerYAnchor.constraint(equalTo: urlField.centerYAnchor),
            clearUrlButton.leadingAnchor.constraint(equalTo: pasteButton.trailingAnchor, constant: 6),
            clearUrlButton.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),

            formatLabel.topAnchor.constraint(equalTo: urlField.bottomAnchor, constant: 14),
            formatLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            formatLabel.widthAnchor.constraint(equalToConstant: 80),

            formatPopup.centerYAnchor.constraint(equalTo: formatLabel.centerYAnchor),
            formatPopup.leadingAnchor.constraint(equalTo: formatLabel.trailingAnchor, constant: 8),
            formatPopup.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),

            playlistCheckbox.topAnchor.constraint(equalTo: formatPopup.bottomAnchor, constant: 8),
            playlistCheckbox.leadingAnchor.constraint(equalTo: formatPopup.leadingAnchor),

            folderTitle.topAnchor.constraint(equalTo: playlistCheckbox.bottomAnchor, constant: 14),
            folderTitle.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            folderTitle.widthAnchor.constraint(equalToConstant: 80),

            folderLabel.centerYAnchor.constraint(equalTo: folderTitle.centerYAnchor),
            folderLabel.leadingAnchor.constraint(equalTo: folderTitle.trailingAnchor, constant: 8),

            chooseFolderButton.centerYAnchor.constraint(equalTo: folderTitle.centerYAnchor),
            chooseFolderButton.leadingAnchor.constraint(equalTo: folderLabel.trailingAnchor, constant: 8),

            openFolderButton.centerYAnchor.constraint(equalTo: folderTitle.centerYAnchor),
            openFolderButton.leadingAnchor.constraint(equalTo: chooseFolderButton.trailingAnchor, constant: 6),
            openFolderButton.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),

            downloadButton.topAnchor.constraint(equalTo: folderTitle.bottomAnchor, constant: 18),
            downloadButton.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            downloadButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 130),

            cancelButton.centerYAnchor.constraint(equalTo: downloadButton.centerYAnchor),
            cancelButton.leadingAnchor.constraint(equalTo: downloadButton.trailingAnchor, constant: 10),

            progressBar.topAnchor.constraint(equalTo: downloadButton.bottomAnchor, constant: 14),
            progressBar.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            progressBar.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),

            statusLabel.topAnchor.constraint(equalTo: progressBar.bottomAnchor, constant: 6),
            statusLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            statusLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),

            logTitle.topAnchor.constraint(equalTo: statusLabel.bottomAnchor, constant: 14),
            logTitle.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),

            clearLogButton.centerYAnchor.constraint(equalTo: logTitle.centerYAnchor),
            clearLogButton.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),

            scrollView.topAnchor.constraint(equalTo: logTitle.bottomAnchor, constant: 6),
            scrollView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            scrollView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
            scrollView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -18)
        ])
    }

    // MARK: - Tool Verification & Auto-Setup

    private func refreshToolStatus() {
        tools = ToolPaths.discover()
        if tools.allPresent {
            statusBadge.stringValue = "● yt-dlp & ffmpeg siap"
            statusBadge.textColor = .systemGreen
        } else if tools.isReady {
            statusBadge.stringValue = "● ffmpeg belum ada"
            statusBadge.textColor = .systemOrange
        } else if tools.hasFfmpeg {
            statusBadge.stringValue = "● yt-dlp belum ada"
            statusBadge.textColor = .systemOrange
        } else {
            statusBadge.stringValue = "● Alat belum tersedia"
            statusBadge.textColor = .systemRed
        }
    }

    private func setBusyUI(_ busy: Bool) {
        downloadButton.isEnabled = !busy
        cancelButton.isEnabled = busy
        refreshToolsButton.isEnabled = !busy
        urlField.isEnabled = !busy
        formatPopup.isEnabled = !busy
        playlistCheckbox.isEnabled = !busy
        chooseFolderButton.isEnabled = !busy
    }

    private func ensureMissingToolsInstalled(autoTriggered: Bool, thenDownloadVideo: Bool) {
        if isDownloading || isInstallingTools { return }
        refreshToolStatus()

        let needYtDlp = !tools.isReady
        let needFfmpeg = !tools.hasFfmpeg
        if !needYtDlp && !needFfmpeg {
            if thenDownloadVideo {
                beginVideoDownload()
            }
            return
        }

        isInstallingTools = true
        wasCancelled = false
        setBusyUI(true)
        progressBar.isIndeterminate = true
        progressBar.startAnimation(nil)

        var missingNames: [String] = []
        if needYtDlp { missingNames.append("yt-dlp") }
        if needFfmpeg { missingNames.append("ffmpeg") }
        let missingSummary = missingNames.joined(separator: " & ")

        statusLabel.stringValue = "Mengunduh alat yang belum ada (\(missingSummary))..."
        statusLabel.textColor = .labelColor
        appendLog("\n=== Penyiapan Alat Otomatis ===\n")
        if let existingYt = tools.ytDlp {
            appendLog("[info] yt-dlp sudah ada: \(existingYt) (tidak perlu unduh)\n")
        }
        if let existingFf = tools.ffmpeg {
            appendLog("[info] ffmpeg sudah ada: \(existingFf) (tidak perlu unduh)\n")
        }
        appendLog("[info] Mengunduh yang belum tersedia: \(missingSummary)\n")

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            do {
                let targetBin = try ToolPaths.writableBinDirectory()
                DispatchQueue.main.async {
                    self.appendLog("[info] Folder penyimpanan alat: \(targetBin.path)\n")
                }

                if needYtDlp && !self.wasCancelled {
                    try self.installYtDlp(into: targetBin)
                }

                if needFfmpeg && !self.wasCancelled {
                    try self.installFfmpeg(into: targetBin)
                }

                DispatchQueue.main.async {
                    self.progressBar.stopAnimation(nil)
                    self.progressBar.isIndeterminate = false
                    self.isInstallingTools = false
                    self.activeDownloadHelper = nil
                    self.setBusyUI(false)
                    self.refreshToolStatus()

                    if self.wasCancelled {
                        self.progressBar.doubleValue = 0
                        self.statusLabel.stringValue = "Penyiapan alat dibatalkan."
                        self.statusLabel.textColor = .systemOrange
                        self.appendLog("=== Penyiapan alat dibatalkan ===\n")
                    } else if self.tools.allPresent {
                        self.progressBar.doubleValue = 100
                        self.statusLabel.stringValue = "Alat siap! Masukkan link YouTube atau Instagram untuk mulai mengunduh."
                        self.statusLabel.textColor = .systemGreen
                        self.appendLog("[selesai] yt-dlp: \(self.tools.ytDlp ?? "-")\n")
                        self.appendLog("[selesai] ffmpeg: \(self.tools.ffmpeg ?? "-")\n")
                        if thenDownloadVideo {
                            self.beginVideoDownload()
                        }
                    } else {
                        self.progressBar.doubleValue = 0
                        self.statusLabel.stringValue = "Sebagian alat belum terpasang. Cek Log Proses."
                        self.statusLabel.textColor = .systemOrange
                    }
                }
            } catch {
                DispatchQueue.main.async {
                    self.progressBar.stopAnimation(nil)
                    self.progressBar.isIndeterminate = false
                    self.progressBar.doubleValue = 0
                    self.isInstallingTools = false
                    self.activeDownloadHelper = nil
                    self.setBusyUI(false)
                    self.refreshToolStatus()

                    if self.wasCancelled {
                        self.statusLabel.stringValue = "Penyiapan alat dibatalkan."
                        self.statusLabel.textColor = .systemOrange
                    } else {
                        self.statusLabel.stringValue = "Gagal mengunduh alat otomatis. Cek koneksi / Log Proses."
                        self.statusLabel.textColor = .systemRed
                        self.appendLog("[error] Gagal mengunduh alat: \(error.localizedDescription)\n")
                        self.appendLog("[tips] Pastikan koneksi internet aktif, klik 'Cek Alat' untuk coba lagi, atau pasang manual via 'brew install yt-dlp ffmpeg'.\n")
                        if !autoTriggered {
                            self.showMissingToolsAlert()
                        }
                    }
                }
            }
        }
    }

    private func downloadFileBlocking(from url: URL, label: String) throws -> URL {
        let sem = DispatchSemaphore(value: 0)
        var outcome: Result<URL, Error>?
        let helper = DownloadSessionHelper()
        DispatchQueue.main.async {
            self.activeDownloadHelper = helper
            self.appendLog("[unduh] \(label): \(url.absoluteString)\n")
        }

        helper.download(url: url, onProgress: { [weak self] pct, written, expected in
            DispatchQueue.main.async {
                guard let self = self, !self.wasCancelled else { return }
                let mbWritten = Double(written) / 1_048_576.0
                if let pct = pct {
                    if self.progressBar.isIndeterminate {
                        self.progressBar.stopAnimation(nil)
                        self.progressBar.isIndeterminate = false
                    }
                    self.progressBar.doubleValue = pct
                    let mbTotal = Double(expected) / 1_048_576.0
                    self.statusLabel.stringValue = String(format: "Mengunduh %@: %.0f%% (%.1f / %.1f MB)", label, pct, mbWritten, mbTotal)
                } else {
                    self.statusLabel.stringValue = String(format: "Mengunduh %@: %.1f MB...", label, mbWritten)
                }
            }
        }, completion: { result in
            outcome = result
            sem.signal()
        })

        sem.wait()
        switch outcome! {
        case .success(let localURL):
            return localURL
        case .failure(let err):
            throw err
        }
    }

    private func finalizeExecutable(at fileURL: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fileURL.path)
        let xattr = Process()
        xattr.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
        xattr.arguments = ["-d", "com.apple.quarantine", fileURL.path]
        xattr.standardOutput = FileHandle.nullDevice
        xattr.standardError = FileHandle.nullDevice
        try? xattr.run()
        xattr.waitUntilExit()
    }

    private func installYtDlp(into targetBin: URL) throws {
        let downloaded = try downloadFileBlocking(from: ToolInstaller.ytDlpMacOSURL, label: "yt-dlp")
        let dest = targetBin.appendingPathComponent("yt-dlp")
        let fm = FileManager.default
        if fm.fileExists(atPath: dest.path) {
            try fm.removeItem(at: dest)
        }
        try fm.moveItem(at: downloaded, to: dest)
        try finalizeExecutable(at: dest)
        DispatchQueue.main.async {
            self.appendLog("[ok] yt-dlp terpasang di \(dest.path)\n")
        }
    }

    private func installFfmpeg(into targetBin: URL) throws {
        DispatchQueue.main.async {
            self.progressBar.isIndeterminate = true
            self.progressBar.startAnimation(nil)
            self.statusLabel.stringValue = "Mencari build statis ffmpeg (\(ToolInstaller.archSlug))..."
        }
        let urls = try ToolInstaller.fetchLatestFfmpegArchiveURLs()

        try extractBinaryFromZip(url: urls.ffmpeg, binaryName: "ffmpeg", into: targetBin)
        if let ffprobeURL = urls.ffprobe, !wasCancelled {
            try? extractBinaryFromZip(url: ffprobeURL, binaryName: "ffprobe", into: targetBin)
        }
    }

    private func extractBinaryFromZip(url: URL, binaryName: String, into targetBin: URL) throws {
        let zipFile = try downloadFileBlocking(from: url, label: binaryName)
        let fm = FileManager.default
        let extractDir = fm.temporaryDirectory.appendingPathComponent("ytdl_extract_\(UUID().uuidString)", isDirectory: true)
        defer {
            try? fm.removeItem(at: zipFile)
            try? fm.removeItem(at: extractDir)
        }
        try fm.createDirectory(at: extractDir, withIntermediateDirectories: true)

        DispatchQueue.main.async {
            self.progressBar.isIndeterminate = true
            self.progressBar.startAnimation(nil)
            self.statusLabel.stringValue = "Mengekstrak \(binaryName)..."
        }

        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-xk", zipFile.path, extractDir.path]
        try ditto.run()
        ditto.waitUntilExit()
        guard ditto.terminationStatus == 0 else {
            throw NSError(domain: "YTDownloader", code: 4, userInfo: [NSLocalizedDescriptionKey: "Gagal mengekstrak arsip \(binaryName)."])
        }

        guard let enumerator = fm.enumerator(at: extractDir, includingPropertiesForKeys: [.isRegularFileKey]),
              let foundURL = enumerator.compactMap({ $0 as? URL }).first(where: { $0.lastPathComponent == binaryName }) else {
            throw NSError(domain: "YTDownloader", code: 5, userInfo: [NSLocalizedDescriptionKey: "File \(binaryName) tidak ditemukan di dalam arsip."])
        }

        let dest = targetBin.appendingPathComponent(binaryName)
        if fm.fileExists(atPath: dest.path) {
            try fm.removeItem(at: dest)
        }
        try fm.moveItem(at: foundURL, to: dest)
        try finalizeExecutable(at: dest)
        DispatchQueue.main.async {
            self.appendLog("[ok] \(binaryName) terpasang di \(dest.path)\n")
        }
    }

    // MARK: - Actions

    @objc private func onRefreshTools() {
        refreshToolStatus()
        appendLog("[info] yt-dlp: \(tools.ytDlp ?? "TIDAK DITEMUKAN")\n")
        appendLog("[info] ffmpeg: \(tools.ffmpeg ?? "TIDAK DITEMUKAN")\n")
        if !tools.allPresent {
            ensureMissingToolsInstalled(autoTriggered: false, thenDownloadVideo: false)
        } else {
            statusLabel.stringValue = "Semua alat sudah tersedia (tidak perlu mengunduh)."
            statusLabel.textColor = .systemGreen
        }
    }

    @objc private func onPasteUrl() {
        if let str = NSPasteboard.general.string(forType: .string) {
            urlField.stringValue = str.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    @objc private func onClearUrl() {
        urlField.stringValue = ""
        window.makeFirstResponder(urlField)
    }

    @objc private func onChooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.directoryURL = outputFolderURL
        panel.prompt = "Pilih Folder"
        if panel.runModal() == .OK, let url = panel.url {
            outputFolderURL = url
            folderLabel.stringValue = url.path
        }
    }

    @objc private func onOpenFolder() {
        NSWorkspace.shared.open(outputFolderURL)
    }

    @objc private func onClearLog() {
        logView.string = ""
    }

    @objc private func onDownload() {
        if isDownloading || isInstallingTools { return }

        let rawUrl = urlField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawUrl.isEmpty else {
            statusLabel.stringValue = "Masukkan link YouTube atau Instagram terlebih dahulu."
            statusLabel.textColor = .systemRed
            window.makeFirstResponder(urlField)
            return
        }

        guard let parsed = URL(string: rawUrl),
              let scheme = parsed.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              parsed.host != nil else {
            statusLabel.stringValue = "Link tidak valid. Pastikan diawali http:// atau https://"
            statusLabel.textColor = .systemRed
            window.makeFirstResponder(urlField)
            return
        }

        refreshToolStatus()
        if !tools.allPresent {
            ensureMissingToolsInstalled(autoTriggered: false, thenDownloadVideo: true)
            return
        }

        beginVideoDownload()
    }

    private func beginVideoDownload() {
        refreshToolStatus()
        guard let ytDlpPath = tools.ytDlp else {
            showMissingToolsAlert()
            return
        }

        let rawUrl = urlField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let selectedFormat = DownloadFormat(rawValue: formatPopup.indexOfSelectedItem) ?? .mp4Compatible
        if !tools.hasFfmpeg && selectedFormat != .bestQuality {
            appendLog("[peringatan] ffmpeg tidak ditemukan. Penggabungan MP4 atau konversi MP3 mungkin gagal.\n")
        }

        var args: [String] = []
        if playlistCheckbox.state == .off {
            args.append("--no-playlist")
        }
        args.append(contentsOf: selectedFormat.ytDlpArgs)
        args.append(contentsOf: ["--newline", "--color", "no_color"])
        if let ffmpegPath = tools.ffmpeg {
            let ffmpegDir = (ffmpegPath as NSString).deletingLastPathComponent
            args.append(contentsOf: ["--ffmpeg-location", ffmpegDir])
        }
        // Judul Instagram sering kosong/panjang: pakai nama akun + ID postingan.
        let host = URL(string: rawUrl)?.host?.lowercased() ?? ""
        let nameTemplate = host.contains("instagram.com") ? "Instagram - %(uploader|akun)s - %(id)s%(playlist_index& - {}|)s.%(ext)s" : "%(title)s.%(ext)s"
        args.append(contentsOf: ["-P", outputFolderURL.path, "-o", nameTemplate, rawUrl])

        startProcess(executablePath: ytDlpPath, arguments: args)
    }

    @objc private func onCancel() {
        if isInstallingTools {
            wasCancelled = true
            statusLabel.stringValue = "Membatalkan pengunduhan alat..."
            statusLabel.textColor = .systemOrange
            cancelButton.isEnabled = false
            activeDownloadHelper?.cancel()
            return
        }

        guard let proc = currentProcess, proc.isRunning else { return }
        wasCancelled = true
        statusLabel.stringValue = "Menghentikan unduhan..."
        statusLabel.textColor = .systemOrange
        cancelButton.isEnabled = false
        kill(proc.processIdentifier, SIGINT)
        DispatchQueue.global().asyncAfter(deadline: .now() + 1.5) { [weak proc] in
            if let p = proc, p.isRunning {
                p.terminate()
            }
        }
    }

    // MARK: - Subprocess Execution

    private func startProcess(executablePath: String, arguments: [String]) {
        wasCancelled = false
        isDownloading = true
        lineBuffer.removeAll(keepingCapacity: false)

        setBusyUI(true)
        progressBar.isIndeterminate = true
        progressBar.startAnimation(nil)
        statusLabel.stringValue = "Memulai yt-dlp..."
        statusLabel.textColor = .labelColor

        appendLog("\n=== Mulai Download ===\n")
        appendLog("Perintah: \(executablePath) \(arguments.joined(separator: " "))\n")

        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments

        var env = ProcessInfo.processInfo.environment
        let extraPaths = ToolPaths.candidateDirectories().joined(separator: ":")
        let existingPath = env["PATH"] ?? ""
        env["PATH"] = existingPath.isEmpty ? extraPaths : "\(extraPaths):\(existingPath)"
        env["PYTHONUNBUFFERED"] = "1"
        process.environment = env

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        self.outputPipe = pipe
        self.currentProcess = process

        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            DispatchQueue.main.async {
                self?.consumeOutputData(data)
            }
        }

        process.terminationHandler = { [weak self] proc in
            DispatchQueue.main.async {
                self?.finishProcess(exitCode: proc.terminationStatus)
            }
        }

        do {
            try process.run()
        } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            appendLog("[error] Gagal menjalankan yt-dlp: \(error.localizedDescription)\n")
            finishProcess(exitCode: -1)
        }
    }

    private func consumeOutputData(_ data: Data) {
        lineBuffer.append(data)
        while let newlineIndex = lineBuffer.firstIndex(of: 0x0A) {
            let lineData = lineBuffer.subdata(in: lineBuffer.startIndex..<newlineIndex)
            lineBuffer.removeSubrange(lineBuffer.startIndex...newlineIndex)
            if let line = String(data: lineData, encoding: .utf8) ?? String(data: lineData, encoding: .ascii) {
                handleOutputLine(line)
            }
        }
    }

    private func handleOutputLine(_ line: String) {
        appendLog(line + "\n")
        guard let update = parseYtDlpLine(line) else { return }

        if let pct = update.percent {
            if progressBar.isIndeterminate {
                progressBar.stopAnimation(nil)
                progressBar.isIndeterminate = false
            }
            progressBar.doubleValue = pct
            var parts = [String(format: "Mengunduh: %.1f%%", pct)]
            if let speed = update.speed { parts.append(speed) }
            if let eta = update.eta { parts.append("ETA \(eta)") }
            statusLabel.stringValue = parts.joined(separator: " • ")
            statusLabel.textColor = .labelColor
        } else if let msg = update.phaseMessage {
            if !progressBar.isIndeterminate {
                progressBar.isIndeterminate = true
                progressBar.startAnimation(nil)
            }
            statusLabel.stringValue = msg
            statusLabel.textColor = .labelColor
        }
    }

    private func finishProcess(exitCode: Int32) {
        outputPipe?.fileHandleForReading.readabilityHandler = nil
        if !lineBuffer.isEmpty {
            if let tail = String(data: lineBuffer, encoding: .utf8) ?? String(data: lineBuffer, encoding: .ascii) {
                handleOutputLine(tail)
            }
            lineBuffer.removeAll(keepingCapacity: false)
        }

        progressBar.stopAnimation(nil)
        progressBar.isIndeterminate = false

        if wasCancelled {
            progressBar.doubleValue = 0
            statusLabel.stringValue = "Unduhan dibatalkan. Klik Download lagi untuk melanjutkan file .part."
            statusLabel.textColor = .systemOrange
            appendLog("=== Dibatalkan oleh pengguna ===\n")
        } else if exitCode == 0 {
            progressBar.doubleValue = 100
            statusLabel.stringValue = "Selesai! File tersimpan di \(outputFolderURL.lastPathComponent)."
            statusLabel.textColor = .systemGreen
            appendLog("=== Selesai (kode keluar 0) ===\n")
            NSSound.beep()
        } else {
            progressBar.doubleValue = 0
            statusLabel.stringValue = "Gagal (kode \(exitCode)). Cek Log Proses di bawah."
            statusLabel.textColor = .systemRed
            appendLog("=== Gagal dengan kode keluar \(exitCode) ===\n")
        }

        currentProcess = nil
        outputPipe = nil
        isDownloading = false
        setBusyUI(false)
    }

    private func appendLog(_ text: String) {
        let storage = logView.textStorage
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular),
            .foregroundColor: NSColor.textColor
        ]
        storage?.append(NSAttributedString(string: text, attributes: attrs))
        logView.scrollToEndOfDocument(nil)
    }

    private func showMissingToolsAlert() {
        let alert = NSAlert()
        alert.messageText = "Alat Belum Lengkap"
        alert.informativeText = """
        yt-dlp atau ffmpeg belum ditemukan dan pengunduhan otomatis belum berhasil.

        Pastikan koneksi internet aktif lalu klik "Cek Alat",
        atau pasang manual lewat Terminal:
           brew install yt-dlp ffmpeg
        """
        alert.alertStyle = .warning
        alert.runModal()
    }
}

// MARK: - Entry Point

if CommandLine.arguments.contains("--verify-setup") {
    let discovered = ToolPaths.discover()
    print("arch=\(ToolInstaller.archSlug)")
    print("ytDlp=\(discovered.ytDlp ?? "nil")")
    print("ffmpeg=\(discovered.ffmpeg ?? "nil")")
    print("allPresent=\(discovered.allPresent)")
    if let resolved = try? ToolInstaller.fetchLatestFfmpegArchiveURLs() {
        print("ffmpegDownloadURL=\(resolved.ffmpeg.absoluteString)")
        print("ffprobeDownloadURL=\(resolved.ffprobe?.absoluteString ?? "nil")")
    } else {
        print("ffmpegDownloadURL=error")
    }
    exit(0)
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
