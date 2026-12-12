# YT Downloader Portable - Windows GUI (PowerShell + .NET WinForms)
# Tidak perlu install Python atau runtime tambahan di Windows 10 / 11.
# Otomatis mendeteksi yt-dlp.exe & ffmpeg.exe; hanya mengunduh jika belum ada.

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.IO.Compression.FileSystem
[System.Windows.Forms.Application]::EnableVisualStyles()
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$AppDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$YtDlpDownloadUrl = "https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp.exe"
$FfmpegZipUrl = "https://www.gyan.dev/ffmpeg/builds/ffmpeg-release-essentials.zip"

function Get-AppDataBinDir {
    return (Join-Path $env:LOCALAPPDATA "YTDownloader\bin")
}

function Get-WritableBinDir {
    $candidates = @(
        (Join-Path $AppDir "bin"),
        (Get-AppDataBinDir)
    )
    foreach ($dir in $candidates) {
        try {
            if (-not (Test-Path -LiteralPath $dir)) {
                New-Item -ItemType Directory -Path $dir -Force | Out-Null
            }
            $probe = Join-Path $dir (".write_probe_" + [Guid]::NewGuid().ToString("N"))
            [System.IO.File]::WriteAllText($probe, "ok")
            Remove-Item -LiteralPath $probe -Force
            return $dir
        } catch {
            continue
        }
    }
    throw "Tidak ada folder bin yang dapat ditulisi."
}

function Find-Tool {
    param([string]$ExeName)

    $candidates = @(
        (Join-Path $AppDir "bin\$ExeName"),
        (Join-Path $AppDir $ExeName),
        (Join-Path (Get-AppDataBinDir) $ExeName),
        "C:\yt-dlp\$ExeName",
        (Join-Path $env:LOCALAPPDATA "Microsoft\WinGet\Links\$ExeName")
    )

    foreach ($c in $candidates) {
        if ($c -and (Test-Path -LiteralPath $c -PathType Leaf)) {
            return $c
        }
    }

    $cmd = Get-Command $ExeName -ErrorAction SilentlyContinue
    if ($cmd -and $cmd.Source) {
        return $cmd.Source
    }

    $wingetPkgs = Join-Path $env:LOCALAPPDATA "Microsoft\WinGet\Packages"
    if (Test-Path -LiteralPath $wingetPkgs) {
        $found = Get-ChildItem -Path $wingetPkgs -Filter $ExeName -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($found) { return $found.FullName }
    }

    return $null
}

$script:YtDlpPath = $null
$script:FfmpegPath = $null
$script:ActiveProcess = $null
$script:ActiveWebClient = $null
$script:WasCancelled = $false
$script:IsInstallingTools = $false
$script:PendingVideoDownload = $false
$script:OutputFolder = Join-Path $env:USERPROFILE "Downloads"

# --- Form ---
$form = New-Object System.Windows.Forms.Form
$form.Text = "YT Downloader Portable"
$form.Size = New-Object System.Drawing.Size(660, 560)
$form.MinimumSize = New-Object System.Drawing.Size(580, 500)
$form.StartPosition = "CenterScreen"
$form.Font = New-Object System.Drawing.Font("Segoe UI", 9.5)

$lblTitle = New-Object System.Windows.Forms.Label
$lblTitle.Text = "YT Downloader"
$lblTitle.Font = New-Object System.Drawing.Font("Segoe UI", 15, [System.Drawing.FontStyle]::Bold)
$lblTitle.Location = New-Object System.Drawing.Point(18, 14)
$lblTitle.AutoSize = $true

$lblSub = New-Object System.Windows.Forms.Label
$lblSub.Text = "Tempel link YouTube atau Instagram lalu klik Download"
$lblSub.ForeColor = [System.Drawing.Color]::DimGray
$lblSub.Location = New-Object System.Drawing.Point(20, 44)
$lblSub.AutoSize = $true

$lblToolBadge = New-Object System.Windows.Forms.Label
$lblToolBadge.Text = "Memeriksa alat..."
$lblToolBadge.Location = New-Object System.Drawing.Point(340, 20)
$lblToolBadge.Size = New-Object System.Drawing.Size(215, 22)
$lblToolBadge.TextAlign = "MiddleRight"
$lblToolBadge.Anchor = "Top,Right"

$btnRefreshTools = New-Object System.Windows.Forms.Button
$btnRefreshTools.Text = "Cek Alat"
$btnRefreshTools.Location = New-Object System.Drawing.Point(560, 17)
$btnRefreshTools.Size = New-Object System.Drawing.Size(72, 26)
$btnRefreshTools.Anchor = "Top,Right"

$lblUrl = New-Object System.Windows.Forms.Label
$lblUrl.Text = "Link YouTube / Instagram:"
$lblUrl.Font = New-Object System.Drawing.Font("Segoe UI", 9.5, [System.Drawing.FontStyle]::Bold)
$lblUrl.Location = New-Object System.Drawing.Point(20, 78)
$lblUrl.AutoSize = $true

$txtUrl = New-Object System.Windows.Forms.TextBox
$txtUrl.Location = New-Object System.Drawing.Point(20, 100)
$txtUrl.Size = New-Object System.Drawing.Size(455, 25)
$txtUrl.Anchor = "Top,Left,Right"

$btnPaste = New-Object System.Windows.Forms.Button
$btnPaste.Text = "Tempel"
$btnPaste.Location = New-Object System.Drawing.Point(482, 99)
$btnPaste.Size = New-Object System.Drawing.Size(72, 26)
$btnPaste.Anchor = "Top,Right"

$btnClearUrl = New-Object System.Windows.Forms.Button
$btnClearUrl.Text = "Hapus"
$btnClearUrl.Location = New-Object System.Drawing.Point(560, 99)
$btnClearUrl.Size = New-Object System.Drawing.Size(72, 26)
$btnClearUrl.Anchor = "Top,Right"

$lblFormat = New-Object System.Windows.Forms.Label
$lblFormat.Text = "Format:"
$lblFormat.Font = New-Object System.Drawing.Font("Segoe UI", 9.5, [System.Drawing.FontStyle]::Bold)
$lblFormat.Location = New-Object System.Drawing.Point(20, 140)
$lblFormat.Size = New-Object System.Drawing.Size(80, 22)

$cmbFormat = New-Object System.Windows.Forms.ComboBox
$cmbFormat.DropDownStyle = "DropDownList"
$cmbFormat.Location = New-Object System.Drawing.Point(106, 137)
$cmbFormat.Size = New-Object System.Drawing.Size(526, 25)
$cmbFormat.Anchor = "Top,Left,Right"
[void]$cmbFormat.Items.Add("Video MP4 (H.264 - Kompatibel Windows & Mac)")
[void]$cmbFormat.Items.Add("Video Kualitas Terbaik (bisa 4K .webm/.mkv)")
[void]$cmbFormat.Items.Add("Audio Saja (MP3)")
$cmbFormat.SelectedIndex = 0

$chkPlaylist = New-Object System.Windows.Forms.CheckBox
$chkPlaylist.Text = "Unduh seluruh playlist (jika link berisi &list=)"
$chkPlaylist.Location = New-Object System.Drawing.Point(106, 168)
$chkPlaylist.AutoSize = $true

$lblFolderTitle = New-Object System.Windows.Forms.Label
$lblFolderTitle.Text = "Simpan ke:"
$lblFolderTitle.Font = New-Object System.Drawing.Font("Segoe UI", 9.5, [System.Drawing.FontStyle]::Bold)
$lblFolderTitle.Location = New-Object System.Drawing.Point(20, 204)
$lblFolderTitle.Size = New-Object System.Drawing.Size(80, 22)

$lblFolderPath = New-Object System.Windows.Forms.Label
$lblFolderPath.Text = $script:OutputFolder
$lblFolderPath.ForeColor = [System.Drawing.Color]::DimGray
$lblFolderPath.Location = New-Object System.Drawing.Point(106, 206)
$lblFolderPath.Size = New-Object System.Drawing.Size(346, 22)
$lblFolderPath.AutoEllipsis = $true
$lblFolderPath.Anchor = "Top,Left,Right"

$btnChooseFolder = New-Object System.Windows.Forms.Button
$btnChooseFolder.Text = "Pilih Folder..."
$btnChooseFolder.Location = New-Object System.Drawing.Point(458, 200)
$btnChooseFolder.Size = New-Object System.Drawing.Size(88, 26)
$btnChooseFolder.Anchor = "Top,Right"

$btnOpenFolder = New-Object System.Windows.Forms.Button
$btnOpenFolder.Text = "Buka Folder"
$btnOpenFolder.Location = New-Object System.Drawing.Point(552, 200)
$btnOpenFolder.Size = New-Object System.Drawing.Size(80, 26)
$btnOpenFolder.Anchor = "Top,Right"

$btnDownload = New-Object System.Windows.Forms.Button
$btnDownload.Text = "Download"
$btnDownload.Font = New-Object System.Drawing.Font("Segoe UI", 10, [System.Drawing.FontStyle]::Bold)
$btnDownload.Location = New-Object System.Drawing.Point(20, 240)
$btnDownload.Size = New-Object System.Drawing.Size(130, 34)

$btnCancel = New-Object System.Windows.Forms.Button
$btnCancel.Text = "Batalkan"
$btnCancel.Location = New-Object System.Drawing.Point(160, 240)
$btnCancel.Size = New-Object System.Drawing.Size(100, 34)
$btnCancel.Enabled = $false

$progressBar = New-Object System.Windows.Forms.ProgressBar
$progressBar.Location = New-Object System.Drawing.Point(20, 286)
$progressBar.Size = New-Object System.Drawing.Size(612, 20)
$progressBar.Anchor = "Top,Left,Right"
$progressBar.Minimum = 0
$progressBar.Maximum = 100

$lblStatus = New-Object System.Windows.Forms.Label
$lblStatus.Text = "Siap. Masukkan link YouTube atau Instagram untuk mulai mengunduh."
$lblStatus.Location = New-Object System.Drawing.Point(20, 312)
$lblStatus.Size = New-Object System.Drawing.Size(612, 20)
$lblStatus.Anchor = "Top,Left,Right"

$lblLog = New-Object System.Windows.Forms.Label
$lblLog.Text = "Log Proses:"
$lblLog.Font = New-Object System.Drawing.Font("Segoe UI", 9, [System.Drawing.FontStyle]::Bold)
$lblLog.Location = New-Object System.Drawing.Point(20, 342)
$lblLog.AutoSize = $true

$btnClearLog = New-Object System.Windows.Forms.Button
$btnClearLog.Text = "Bersihkan Log"
$btnClearLog.Location = New-Object System.Drawing.Point(532, 338)
$btnClearLog.Size = New-Object System.Drawing.Size(100, 24)
$btnClearLog.Anchor = "Top,Right"

$txtLog = New-Object System.Windows.Forms.TextBox
$txtLog.Multiline = $true
$txtLog.ReadOnly = $true
$txtLog.ScrollBars = "Vertical"
$txtLog.Font = New-Object System.Drawing.Font("Consolas", 9)
$txtLog.Location = New-Object System.Drawing.Point(20, 368)
$txtLog.Size = New-Object System.Drawing.Size(612, 138)
$txtLog.Anchor = "Top,Bottom,Left,Right"

$form.Controls.AddRange(@(
    $lblTitle, $lblSub, $lblToolBadge, $btnRefreshTools,
    $lblUrl, $txtUrl, $btnPaste, $btnClearUrl,
    $lblFormat, $cmbFormat, $chkPlaylist,
    $lblFolderTitle, $lblFolderPath, $btnChooseFolder, $btnOpenFolder,
    $btnDownload, $btnCancel, $progressBar, $lblStatus,
    $lblLog, $btnClearLog, $txtLog
))

$form.AcceptButton = $btnDownload

function Append-Log {
    param([string]$Text)
    if ($form.IsDisposed) { return }
    $txtLog.AppendText($Text + [Environment]::NewLine)
}

function Refresh-Tools {
    $script:YtDlpPath = Find-Tool "yt-dlp.exe"
    $script:FfmpegPath = Find-Tool "ffmpeg.exe"

    if ($script:YtDlpPath -and $script:FfmpegPath) {
        $lblToolBadge.Text = "yt-dlp & ffmpeg siap"
        $lblToolBadge.ForeColor = [System.Drawing.Color]::ForestGreen
    } elseif ($script:YtDlpPath) {
        $lblToolBadge.Text = "ffmpeg belum ada"
        $lblToolBadge.ForeColor = [System.Drawing.Color]::DarkOrange
    } elseif ($script:FfmpegPath) {
        $lblToolBadge.Text = "yt-dlp belum ada"
        $lblToolBadge.ForeColor = [System.Drawing.Color]::DarkOrange
    } else {
        $lblToolBadge.Text = "Alat belum tersedia"
        $lblToolBadge.ForeColor = [System.Drawing.Color]::Firebrick
    }
}

function Set-UiBusy {
    param([bool]$Busy)
    $btnDownload.Enabled = -not $Busy
    $btnCancel.Enabled = $Busy
    $btnRefreshTools.Enabled = -not $Busy
    $txtUrl.Enabled = -not $Busy
    $cmbFormat.Enabled = -not $Busy
    $chkPlaylist.Enabled = -not $Busy
    $btnChooseFolder.Enabled = -not $Busy
}

function Finish-ToolSetup {
    param([bool]$Success, [string]$ErrorMessage = "")
    $script:IsInstallingTools = $false
    $script:ActiveWebClient = $null
    $progressBar.Style = "Blocks"
    Set-UiBusy $false
    Refresh-Tools

    if ($script:WasCancelled) {
        $progressBar.Value = 0
        $lblStatus.Text = "Penyiapan alat dibatalkan."
        $lblStatus.ForeColor = [System.Drawing.Color]::DarkOrange
        Append-Log "=== Penyiapan alat dibatalkan ==="
        $script:PendingVideoDownload = $false
        return
    }

    if ($Success -and $script:YtDlpPath -and $script:FfmpegPath) {
        $progressBar.Value = 100
        $lblStatus.Text = "Alat siap! Masukkan link YouTube atau Instagram untuk mulai mengunduh."
        $lblStatus.ForeColor = [System.Drawing.Color]::ForestGreen
        Append-Log "[selesai] yt-dlp: $($script:YtDlpPath)"
        Append-Log "[selesai] ffmpeg: $($script:FfmpegPath)"
        if ($script:PendingVideoDownload) {
            $script:PendingVideoDownload = $false
            Start-VideoDownload
        }
    } else {
        $script:PendingVideoDownload = $false
        $progressBar.Value = 0
        $lblStatus.Text = "Gagal mengunduh alat otomatis. Cek koneksi / Log Proses."
        $lblStatus.ForeColor = [System.Drawing.Color]::Firebrick
        if ($ErrorMessage) { Append-Log "[error] $ErrorMessage" }
        Append-Log "[tips] Pastikan koneksi internet aktif lalu klik 'Cek Alat', atau jalankan di PowerShell: winget install yt-dlp.yt-dlp && winget install Gyan.FFmpeg"
    }
}

function Start-FfmpegInstallStep {
    param([string]$TargetBin)
    if ($script:WasCancelled) {
        Finish-ToolSetup -Success $false
        return
    }
    if ($script:FfmpegPath) {
        Finish-ToolSetup -Success $true
        return
    }

    $zipTemp = Join-Path ([System.IO.Path]::GetTempPath()) ("ffmpeg_" + [Guid]::NewGuid().ToString("N") + ".zip")
    Append-Log "[unduh] ffmpeg: $FfmpegZipUrl"
    $lblStatus.Text = "Mengunduh ffmpeg..."
    $progressBar.Style = "Blocks"
    $progressBar.Value = 0

    $wc = New-Object System.Net.WebClient
    $wc.Headers.Add("User-Agent", "YTDownloader/1.0")
    $script:ActiveWebClient = $wc

    $wc.Add_DownloadProgressChanged({
        param($sender, $e)
        if ($form.IsDisposed -or $script:WasCancelled) { return }
        $pct = [Math]::Min(100, [Math]::Max(0, $e.ProgressPercentage))
        $progressBar.Value = $pct
        $mbDone = [Math]::Round($e.BytesReceived / 1MB, 1)
        $mbTotal = [Math]::Round($e.TotalBytesToReceive / 1MB, 1)
        $lblStatus.Text = "Mengunduh ffmpeg: $pct% ($mbDone / $mbTotal MB)"
    })

    $wc.Add_DownloadFileCompleted({
        param($sender, $e)
        $sender.Dispose()
        if ($e.Cancelled -or $script:WasCancelled) {
            if (Test-Path -LiteralPath $zipTemp) { Remove-Item -LiteralPath $zipTemp -Force -ErrorAction SilentlyContinue }
            Finish-ToolSetup -Success $false
            return
        }
        if ($e.Error) {
            if (Test-Path -LiteralPath $zipTemp) { Remove-Item -LiteralPath $zipTemp -Force -ErrorAction SilentlyContinue }
            Finish-ToolSetup -Success $false -ErrorMessage ("Gagal mengunduh ffmpeg: " + $e.Error.Message)
            return
        }

        $progressBar.Style = "Marquee"
        $lblStatus.Text = "Mengekstrak ffmpeg.exe dan ffprobe.exe..."
        Append-Log "[info] Mengekstrak arsip ffmpeg..."

        $bg = New-Object System.ComponentModel.BackgroundWorker
        $bg.Add_DoWork({
            param($s, $ev)
            $extractDir = Join-Path ([System.IO.Path]::GetTempPath()) ("ffmpeg_ext_" + [Guid]::NewGuid().ToString("N"))
            try {
                [System.IO.Compression.ZipFile]::ExtractToDirectory($zipTemp, $extractDir)
                foreach ($exe in @("ffmpeg.exe", "ffprobe.exe")) {
                    $found = Get-ChildItem -Path $extractDir -Filter $exe -Recurse -File | Select-Object -First 1
                    if ($found) {
                        Copy-Item -LiteralPath $found.FullName -Destination (Join-Path $TargetBin $exe) -Force
                    } elseif ($exe -eq "ffmpeg.exe") {
                        throw "ffmpeg.exe tidak ditemukan di dalam arsip."
                    }
                }
            } finally {
                if (Test-Path -LiteralPath $zipTemp) { Remove-Item -LiteralPath $zipTemp -Force -ErrorAction SilentlyContinue }
                if (Test-Path -LiteralPath $extractDir) { Remove-Item -LiteralPath $extractDir -Recurse -Force -ErrorAction SilentlyContinue }
            }
        })
        $bg.Add_RunWorkerCompleted({
            param($s, $ev)
            $s.Dispose()
            if ($ev.Error) {
                Finish-ToolSetup -Success $false -ErrorMessage ("Gagal mengekstrak ffmpeg: " + $ev.Error.Message)
            } else {
                Append-Log "[ok] ffmpeg.exe terpasang di $TargetBin"
                Finish-ToolSetup -Success $true
            }
        })
        $bg.RunWorkerAsync()
    })

    $wc.DownloadFileAsync([Uri]$FfmpegZipUrl, $zipTemp)
}

function Ensure-ToolsInstalled {
    param([bool]$ThenDownloadVideo = $false)
    if ($script:IsInstallingTools -or ($script:ActiveProcess -and -not $script:ActiveProcess.HasExited)) { return }

    Refresh-Tools
    $needYtDlp = -not $script:YtDlpPath
    $needFfmpeg = -not $script:FfmpegPath

    if (-not $needYtDlp -and -not $needFfmpeg) {
        if ($ThenDownloadVideo) { Start-VideoDownload }
        return
    }

    $script:IsInstallingTools = $true
    $script:WasCancelled = $false
    $script:PendingVideoDownload = $ThenDownloadVideo
    Set-UiBusy $true

    $missing = @()
    if ($needYtDlp) { $missing += "yt-dlp" }
    if ($needFfmpeg) { $missing += "ffmpeg" }
    $summary = $missing -join " & "

    $lblStatus.Text = "Mengunduh alat yang belum ada ($summary)..."
    $lblStatus.ForeColor = [System.Drawing.SystemColors]::ControlText
    Append-Log ""
    Append-Log "=== Penyiapan Alat Otomatis ==="
    if ($script:YtDlpPath) { Append-Log "[info] yt-dlp sudah ada: $($script:YtDlpPath) (tidak perlu unduh)" }
    if ($script:FfmpegPath) { Append-Log "[info] ffmpeg sudah ada: $($script:FfmpegPath) (tidak perlu unduh)" }
    Append-Log "[info] Mengunduh yang belum tersedia: $summary"

    try {
        $targetBin = Get-WritableBinDir
    } catch {
        Finish-ToolSetup -Success $false -ErrorMessage $_.Exception.Message
        return
    }
    Append-Log "[info] Folder penyimpanan alat: $targetBin"

    if (-not $needYtDlp) {
        Start-FfmpegInstallStep -TargetBin $targetBin
        return
    }

    $destYt = Join-Path $targetBin "yt-dlp.exe"
    $tmpYt = $destYt + ".tmp"
    Append-Log "[unduh] yt-dlp.exe: $YtDlpDownloadUrl"
    $progressBar.Style = "Blocks"
    $progressBar.Value = 0

    $wc = New-Object System.Net.WebClient
    $wc.Headers.Add("User-Agent", "YTDownloader/1.0")
    $script:ActiveWebClient = $wc

    $wc.Add_DownloadProgressChanged({
        param($sender, $e)
        if ($form.IsDisposed -or $script:WasCancelled) { return }
        $pct = [Math]::Min(100, [Math]::Max(0, $e.ProgressPercentage))
        $progressBar.Value = $pct
        $mbDone = [Math]::Round($e.BytesReceived / 1MB, 1)
        $mbTotal = [Math]::Round($e.TotalBytesToReceive / 1MB, 1)
        $lblStatus.Text = "Mengunduh yt-dlp.exe: $pct% ($mbDone / $mbTotal MB)"
    })

    $wc.Add_DownloadFileCompleted({
        param($sender, $e)
        $sender.Dispose()
        if ($e.Cancelled -or $script:WasCancelled) {
            if (Test-Path -LiteralPath $tmpYt) { Remove-Item -LiteralPath $tmpYt -Force -ErrorAction SilentlyContinue }
            Finish-ToolSetup -Success $false
            return
        }
        if ($e.Error) {
            if (Test-Path -LiteralPath $tmpYt) { Remove-Item -LiteralPath $tmpYt -Force -ErrorAction SilentlyContinue }
            Finish-ToolSetup -Success $false -ErrorMessage ("Gagal mengunduh yt-dlp.exe: " + $e.Error.Message)
            return
        }
        try {
            Move-Item -LiteralPath $tmpYt -Destination $destYt -Force
            Append-Log "[ok] yt-dlp.exe terpasang di $destYt"
            Start-FfmpegInstallStep -TargetBin $targetBin
        } catch {
            Finish-ToolSetup -Success $false -ErrorMessage $_.Exception.Message
        }
    })

    $wc.DownloadFileAsync([Uri]$YtDlpDownloadUrl, $tmpYt)
}

function Start-VideoDownload {
    Refresh-Tools
    if (-not $script:YtDlpPath) { return }

    $rawUrl = $txtUrl.Text.Trim()
    $argList = New-Object System.Collections.Generic.List[string]
    if (-not $chkPlaylist.Checked) {
        $argList.Add("--no-playlist")
    }

    switch ($cmbFormat.SelectedIndex) {
        0 {
            $argList.Add("-f")
            $argList.Add("bv*[vcodec^=avc1]+ba[ext=m4a]/b[ext=mp4]/bv*+ba/b")
            $argList.Add("--merge-output-format")
            $argList.Add("mp4")
        }
        1 { }
        2 {
            $argList.Add("-x")
            $argList.Add("--audio-format")
            $argList.Add("mp3")
        }
    }

    $argList.Add("--newline")
    $argList.Add("--color")
    $argList.Add("no_color")
    if ($script:FfmpegPath) {
        $argList.Add("--ffmpeg-location")
        $argList.Add((Split-Path -Parent $script:FfmpegPath))
    }
    $argList.Add("-P")
    $argList.Add($script:OutputFolder)
    $argList.Add("-o")
    $nameTemplate = if ($rawUrl -match '://([^/]*\.)?instagram\.com') { "Instagram - %(uploader|akun)s - %(id)s%(playlist_index& - {}|)s.%(ext)s" } else { "%(title)s.%(ext)s" }
    $argList.Add($nameTemplate)
    $argList.Add($rawUrl)

    $quotedArgs = ($argList | ForEach-Object { '"' + ($_ -replace '"', '\"') + '"' }) -join " "

    $script:WasCancelled = $false
    Set-UiBusy $true
    $progressBar.Style = "Marquee"
    $lblStatus.Text = "Memulai yt-dlp..."
    $lblStatus.ForeColor = [System.Drawing.SystemColors]::ControlText
    Append-Log ""
    Append-Log "=== Mulai Download ==="
    Append-Log "Perintah: `"$($script:YtDlpPath)`" $quotedArgs"

    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $script:YtDlpPath
    $psi.Arguments = $quotedArgs
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
    $psi.StandardErrorEncoding = [System.Text.Encoding]::UTF8

    $proc = New-Object System.Diagnostics.Process
    $proc.StartInfo = $psi
    $proc.EnableRaisingEvents = $true

    $handleLine = {
        param([string]$line)
        if ([string]::IsNullOrWhiteSpace($line)) { return }
        Append-Log $line
        if ($line -match '^\[download\]\s+(\d+(?:\.\d+)?)%') {
            $pct = [int][Math]::Floor([double]$matches[1])
            if ($pct -lt 0) { $pct = 0 }
            if ($pct -gt 100) { $pct = 100 }
            $progressBar.Style = "Blocks"
            $progressBar.Value = $pct
            $speedPart = if ($line -match 'at\s+(\S+)') { " • $($matches[1])" } else { "" }
            $etaPart = if ($line -match 'ETA\s+(\S+)') { " • ETA $($matches[1])" } else { "" }
            $lblStatus.Text = "Mengunduh: $($matches[1])%$speedPart$etaPart"
        } elseif ($line.StartsWith("[Merger]")) {
            $progressBar.Style = "Marquee"
            $lblStatus.Text = "Menggabungkan video dan audio (ffmpeg)..."
        } elseif ($line.StartsWith("[ExtractAudio]")) {
            $progressBar.Style = "Marquee"
            $lblStatus.Text = "Mengonversi audio ke MP3 (ffmpeg)..."
        } elseif ($line.StartsWith("[youtube]")) {
            $lblStatus.Text = "Mengambil informasi video dari YouTube..."
        } elseif ($line.ToLower().StartsWith("[instagram]")) {
            $lblStatus.Text = "Mengambil informasi video dari Instagram..."
        }
    }

    $outAction = {
        if ($EventArgs.Data -ne $null) {
            $line = $EventArgs.Data
            $form.BeginInvoke([Action]{ & $handleLine $line }) | Out-Null
        }
    }

    $exitAction = {
        $code = $proc.ExitCode
        $form.BeginInvoke([Action]{
            $progressBar.Style = "Blocks"
            if ($script:WasCancelled) {
                $progressBar.Value = 0
                $lblStatus.Text = "Unduhan dibatalkan."
                $lblStatus.ForeColor = [System.Drawing.Color]::DarkOrange
                Append-Log "=== Dibatalkan oleh pengguna ==="
            } elseif ($code -eq 0) {
                $progressBar.Value = 100
                $lblStatus.Text = "Selesai! File tersimpan di folder tujuan."
                $lblStatus.ForeColor = [System.Drawing.Color]::ForestGreen
                Append-Log "=== Selesai (kode keluar 0) ==="
            } else {
                $progressBar.Value = 0
                $lblStatus.Text = "Gagal (kode $code). Cek Log Proses di bawah."
                $lblStatus.ForeColor = [System.Drawing.Color]::Firebrick
                Append-Log "=== Gagal dengan kode keluar $code ==="
            }
            $script:ActiveProcess = $null
            Set-UiBusy $false
        }) | Out-Null
    }

    Register-ObjectEvent -InputObject $proc -EventName "OutputDataReceived" -Action $outAction | Out-Null
    Register-ObjectEvent -InputObject $proc -EventName "ErrorDataReceived" -Action $outAction | Out-Null
    Register-ObjectEvent -InputObject $proc -EventName "Exited" -Action $exitAction | Out-Null

    $script:ActiveProcess = $proc
    [void]$proc.Start()
    $proc.BeginOutputReadLine()
    $proc.BeginErrorReadLine()
}

$btnRefreshTools.Add_Click({
    Refresh-Tools
    Append-Log "[info] yt-dlp: $(if ($script:YtDlpPath) { $script:YtDlpPath } else { 'TIDAK DITEMUKAN' })"
    Append-Log "[info] ffmpeg: $(if ($script:FfmpegPath) { $script:FfmpegPath } else { 'TIDAK DITEMUKAN' })"
    if (-not $script:YtDlpPath -or -not $script:FfmpegPath) {
        Ensure-ToolsInstalled -ThenDownloadVideo $false
    } else {
        $lblStatus.Text = "Semua alat sudah tersedia (tidak perlu mengunduh)."
        $lblStatus.ForeColor = [System.Drawing.Color]::ForestGreen
    }
})

$btnPaste.Add_Click({
    if ([System.Windows.Forms.Clipboard]::ContainsText()) {
        $txtUrl.Text = [System.Windows.Forms.Clipboard]::GetText().Trim()
    }
})

$btnClearUrl.Add_Click({
    $txtUrl.Clear()
    $txtUrl.Focus()
})

$btnChooseFolder.Add_Click({
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.SelectedPath = $script:OutputFolder
    if ($dlg.ShowDialog() -eq "OK") {
        $script:OutputFolder = $dlg.SelectedPath
        $lblFolderPath.Text = $script:OutputFolder
    }
})

$btnOpenFolder.Add_Click({
    if (Test-Path -LiteralPath $script:OutputFolder) {
        Start-Process explorer.exe $script:OutputFolder
    }
})

$btnClearLog.Add_Click({
    $txtLog.Clear()
})

$btnCancel.Add_Click({
    if ($script:IsInstallingTools) {
        $script:WasCancelled = $true
        $lblStatus.Text = "Membatalkan pengunduhan alat..."
        $lblStatus.ForeColor = [System.Drawing.Color]::DarkOrange
        $btnCancel.Enabled = $false
        if ($script:ActiveWebClient) {
            try { $script:ActiveWebClient.CancelAsync() } catch {}
        }
        return
    }
    if ($script:ActiveProcess -and -not $script:ActiveProcess.HasExited) {
        $script:WasCancelled = $true
        $lblStatus.Text = "Menghentikan unduhan..."
        $lblStatus.ForeColor = [System.Drawing.Color]::DarkOrange
        $btnCancel.Enabled = $false
        try {
            & taskkill /PID $script:ActiveProcess.Id /T /F | Out-Null
        } catch {
            try { $script:ActiveProcess.Kill() } catch {}
        }
    }
})

$btnDownload.Add_Click({
    if ($script:IsInstallingTools -or ($script:ActiveProcess -and -not $script:ActiveProcess.HasExited)) { return }

    $rawUrl = $txtUrl.Text.Trim()
    if ([string]::IsNullOrWhiteSpace($rawUrl)) {
        $lblStatus.Text = "Masukkan link YouTube atau Instagram terlebih dahulu."
        $lblStatus.ForeColor = [System.Drawing.Color]::Firebrick
        $txtUrl.Focus()
        return
    }

    $uri = $null
    if (-not ([System.Uri]::TryCreate($rawUrl, [System.UriKind]::Absolute, [ref]$uri)) -or
        ($uri.Scheme -ne "http" -and $uri.Scheme -ne "https")) {
        $lblStatus.Text = "Link tidak valid. Pastikan diawali http:// atau https://"
        $lblStatus.ForeColor = [System.Drawing.Color]::Firebrick
        $txtUrl.Focus()
        return
    }

    Refresh-Tools
    if (-not $script:YtDlpPath -or -not $script:FfmpegPath) {
        Ensure-ToolsInstalled -ThenDownloadVideo $true
        return
    }

    Start-VideoDownload
})

$form.Add_Shown({
    Refresh-Tools
    if (-not $script:YtDlpPath -or -not $script:FfmpegPath) {
        Ensure-ToolsInstalled -ThenDownloadVideo $false
    }
})

$form.Add_FormClosing({
    if ($script:ActiveWebClient) {
        try { $script:ActiveWebClient.CancelAsync() } catch {}
    }
    if ($script:ActiveProcess -and -not $script:ActiveProcess.HasExited) {
        try { & taskkill /PID $script:ActiveProcess.Id /T /F | Out-Null } catch {}
    }
})

Refresh-Tools
[void]$form.ShowDialog()
