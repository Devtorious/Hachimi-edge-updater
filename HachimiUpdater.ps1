<#
.SYNOPSIS
    Keeps Hachimi-Edge (hachimi.dll -> cri_mana_vpx.dll) up to date in the
    Umamusume Pretty Derby game folder.

.DESCRIPTION
    - First run: asks for the folder that contains UmamusumePrettyDerby.exe and
      saves it to config.json next to this script.
    - Every run: asks the GitHub API for the latest kairusds/Hachimi-Edge
      release and compares its version tag with the installed one. Only if it
      is newer (or the DLL is missing) does it download hachimi.dll with
      aria2c from PATH (16 connections), check its SHA-256 against GitHub's
      digest, and install it as cri_mana_vpx.dll.
    - If aria2c is missing or fails, it falls back to wget (if installed),
      then to PowerShell's built-in Invoke-WebRequest.
    - The old DLL is kept as cri_mana_vpx.dll.bak.

    Works with Windows PowerShell 5.1 (built into Windows 10/11) and PowerShell 7.

.PARAMETER Silent
    No prompts, no pauses; output goes to updater.log. Used by the scheduled task.

.PARAMETER Reconfigure
    Ask for the game folder again.

.PARAMETER Force
    Reinstall the latest release even if it is already installed.
#>
[CmdletBinding()]
param(
    [switch]$Silent,
    [switch]$Reconfigure,
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
$ProgressPreference    = 'SilentlyContinue'   # no progress bars

# ---------------------------------------------------------------- settings
$Repo         = 'kairusds/Hachimi-Edge'
$AssetName    = 'hachimi.dll'
$TargetName   = 'cri_mana_vpx.dll'
$GameExe      = 'UmamusumePrettyDerby.exe'
$GameProcess  = 'UmamusumePrettyDerby'

$ScriptDir    = Split-Path -Parent $MyInvocation.MyCommand.Path
$ConfigPath   = Join-Path $ScriptDir 'config.json'
$LogPath      = Join-Path $ScriptDir 'updater.log'
$TempDir      = Join-Path $ScriptDir 'tmp'

[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

# ---------------------------------------------------------------- helpers
function Write-Log {
    param([string]$Message, [string]$Level = 'INFO')
    $line = '{0} [{1}] {2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Level, $Message
    Add-Content -Path $LogPath -Value $line -Encoding UTF8
    if (-not $Silent) {
        $color = switch ($Level) { 'ERROR' { 'Red' } 'WARN' { 'Yellow' } 'OK' { 'Green' } default { 'Gray' } }
        Write-Host $Message -ForegroundColor $color
    }
}

function Exit-Script([int]$Code) {
    # Keep the log small: last 500 lines.
    if (Test-Path $LogPath) {
        $lines = @(Get-Content $LogPath -Encoding UTF8)
        if ($lines.Count -gt 500) { $lines[-500..-1] | Set-Content $LogPath -Encoding UTF8 }
    }
    if (Test-Path $TempDir) { Remove-Item $TempDir -Recurse -Force -ErrorAction SilentlyContinue }
    if (-not $Silent -and $Host.Name -eq 'ConsoleHost') {
        Write-Host ''
        Read-Host 'Press Enter to close' | Out-Null
    }
    exit $Code
}

function Load-Config {
    if (Test-Path $ConfigPath) {
        try { return Get-Content $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json } catch {
            Write-Log "config.json is unreadable, starting fresh: $_" 'WARN'
        }
    }
    return [pscustomobject]@{ GamePath = ''; InstalledVersion = ''; InstalledSha256 = '' }
}

function Save-Config($cfg) {
    $cfg | ConvertTo-Json | Set-Content $ConfigPath -Encoding UTF8
}

function Test-GameFolder([string]$Path) {
    return ($Path -and (Test-Path (Join-Path $Path $GameExe) -PathType Leaf))
}

# Modern Explorer-style folder picker (Windows Vista+ IFileOpenDialog with FOS_PICKFOLDERS).
# FolderBrowserDialog in Windows PowerShell 5.1 only shows the old tree view.
$FolderPickerSource = @'
using System;
using System.Runtime.InteropServices;

public static class HachimiFolderPicker
{
    [ComImport, Guid("DC1C5A9C-E88A-4dde-A5A1-60F82A20AEF7")]
    private class FileOpenDialogCom { }

    [ComImport, Guid("42f85136-db7e-439c-85f1-e4075d135fc8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IFileDialog
    {
        [PreserveSig] int Show(IntPtr hwndOwner);
        void SetFileTypes(uint cFileTypes, IntPtr rgFilterSpec);
        void SetFileTypeIndex(uint iFileType);
        void GetFileTypeIndex(out uint piFileType);
        void Advise(IntPtr pfde, out uint pdwCookie);
        void Unadvise(uint dwCookie);
        void SetOptions(uint fos);
        void GetOptions(out uint pfos);
        void SetDefaultFolder(IShellItem psi);
        void SetFolder(IShellItem psi);
        void GetFolder(out IShellItem ppsi);
        void GetCurrentSelection(out IShellItem ppsi);
        void SetFileName([MarshalAs(UnmanagedType.LPWStr)] string pszName);
        void GetFileName([MarshalAs(UnmanagedType.LPWStr)] out string pszName);
        void SetTitle([MarshalAs(UnmanagedType.LPWStr)] string pszTitle);
        void SetOkButtonLabel([MarshalAs(UnmanagedType.LPWStr)] string pszText);
        void SetFileNameLabel([MarshalAs(UnmanagedType.LPWStr)] string pszLabel);
        void GetResult(out IShellItem ppsi);
    }

    [ComImport, Guid("43826D1E-E718-42EE-BC55-A1E261C37BFE"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IShellItem
    {
        void BindToHandler(IntPtr pbc, [MarshalAs(UnmanagedType.LPStruct)] Guid bhid, [MarshalAs(UnmanagedType.LPStruct)] Guid riid, out IntPtr ppv);
        void GetParent(out IShellItem ppsi);
        void GetDisplayName(uint sigdnName, [MarshalAs(UnmanagedType.LPWStr)] out string ppszName);
    }

    [DllImport("shell32.dll", CharSet = CharSet.Unicode, PreserveSig = false)]
    private static extern void SHCreateItemFromParsingName(string pszPath, IntPtr pbc, [MarshalAs(UnmanagedType.LPStruct)] Guid riid, out IShellItem ppv);

    private const uint FOS_PICKFOLDERS = 0x20, FOS_FORCEFILESYSTEM = 0x40, FOS_PATHMUSTEXIST = 0x800;
    private const uint SIGDN_FILESYSPATH = 0x80058000;
    private const int ERROR_CANCELLED = unchecked((int)0x800704C7);

    // Returns the chosen folder, or null if the user cancelled.
    public static string Pick(IntPtr owner, string title, string startFolder)
    {
        IFileDialog dlg = (IFileDialog)new FileOpenDialogCom();
        try
        {
            uint opts;
            dlg.GetOptions(out opts);
            dlg.SetOptions(opts | FOS_PICKFOLDERS | FOS_FORCEFILESYSTEM | FOS_PATHMUSTEXIST);
            if (!string.IsNullOrEmpty(title)) dlg.SetTitle(title);
            if (!string.IsNullOrEmpty(startFolder) && System.IO.Directory.Exists(startFolder))
            {
                try
                {
                    IShellItem start;
                    SHCreateItemFromParsingName(startFolder, IntPtr.Zero, typeof(IShellItem).GUID, out start);
                    dlg.SetFolder(start);
                }
                catch { }
            }
            int hr = dlg.Show(owner);
            if (hr == ERROR_CANCELLED) return null;
            if (hr != 0) Marshal.ThrowExceptionForHR(hr);
            IShellItem item;
            dlg.GetResult(out item);
            string path;
            item.GetDisplayName(SIGDN_FILESYSPATH, out path);
            return path;
        }
        finally { Marshal.ReleaseComObject(dlg); }
    }
}
'@

function Ask-GameFolder {
    # 1) Explorer-style folder picker, 2) legacy folder tree, 3) fall back to typing a path.
    $title = "Select the folder that contains $GameExe"
    $start = if (${env:ProgramFiles(x86)}) { Join-Path ${env:ProgramFiles(x86)} 'Steam\steamapps\common' } else { '' }
    $owner = $null
    try {
        Add-Type -AssemblyName System.Windows.Forms
        $owner = New-Object System.Windows.Forms.Form -Property @{ TopMost = $true }
    } catch { }

    $usedModern = $false
    try {
        if (-not ('HachimiFolderPicker' -as [type])) { Add-Type -TypeDefinition $FolderPickerSource -Language CSharp }
        $hwnd = if ($owner) { $owner.Handle } else { [IntPtr]::Zero }
        $usedModern = $true
        while ($true) {
            $picked = [HachimiFolderPicker]::Pick($hwnd, $title, $start)
            if (-not $picked) { break }
            if (Test-GameFolder $picked) { return $picked }
            Write-Log "$GameExe was not found in '$picked'. Pick the folder that has it." 'WARN'
            $start = $picked
        }
    } catch {
        $usedModern = $false
    }

    if (-not $usedModern -and $owner) {
        try {
            $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
            $dlg.Description = $title
            $dlg.ShowNewFolderButton = $false
            if ($dlg.ShowDialog($owner) -eq [System.Windows.Forms.DialogResult]::OK) {
                if (Test-GameFolder $dlg.SelectedPath) { return $dlg.SelectedPath }
                Write-Log "$GameExe was not found in '$($dlg.SelectedPath)'." 'WARN'
            }
        } catch { }
    }

    while ($true) {
        $p = (Read-Host "Paste the folder path that contains $GameExe (blank to cancel)").Trim('"', ' ')
        if (-not $p) { return $null }
        if (Test-GameFolder $p) { return (Resolve-Path $p).Path }
        Write-Log "$GameExe was not found in '$p'. Try again." 'WARN'
    }
}

function ConvertTo-Version([string]$Tag) {
    # 'v0.33.1' -> [version]0.33.1 ; returns $null if the tag isn't numeric.
    $clean = ($Tag -replace '^[vV]', '') -replace '[-+].*$', ''
    $v = $null
    if ([version]::TryParse($clean, [ref]$v)) {
        # Treat missing parts as 0 so that 0.34.3 equals 0.34.3.0.
        return New-Object version $v.Major, $v.Minor, ([math]::Max($v.Build, 0)), ([math]::Max($v.Revision, 0))
    }
    return $null
}

function Get-DllVersion([string]$Path) {
    # Reads the version stamped inside an installed Hachimi DLL (e.g. 'v0.34.3').
    # Returns '' if the file is missing or has no version info,
    # and 'not-hachimi' if it is some other DLL (e.g. the game's original one).
    if (-not (Test-Path $Path -PathType Leaf)) { return '' }
    try { $info = [Diagnostics.FileVersionInfo]::GetVersionInfo((Resolve-Path $Path).Path) } catch { return '' }
    if ($info.ProductName -and $info.ProductName -notlike '*Hachimi*') { return 'not-hachimi' }
    $ver = if ($info.ProductVersion) { $info.ProductVersion } else { $info.FileVersion }
    if (-not $ver) { return '' }
    $ver = $ver.Trim()
    if ($ver -notmatch '^[vV]') { $ver = "v$ver" }
    return $ver
}

function Test-IsNewer([string]$Latest, [string]$Installed) {
    if (-not $Installed) { return $true }
    $a = ConvertTo-Version $Latest; $b = ConvertTo-Version $Installed
    if ($a -and $b) { return ($a -gt $b) }
    return ($Latest -ne $Installed)   # non-numeric tags: any change counts as new
}

function Get-LatestRelease {
    $headers = @{ 'User-Agent' = 'HachimiUpdater'; 'Accept' = 'application/vnd.github+json' }
    if ($env:GITHUB_TOKEN) { $headers['Authorization'] = "Bearer $env:GITHUB_TOKEN" }
    return Invoke-RestMethod -Uri "https://api.github.com/repos/$Repo/releases/latest" -Headers $headers -TimeoutSec 20
}

# ---------------------------------------------------------------- main
try {
    $cfg = Load-Config
    foreach ($k in 'GamePath', 'InstalledVersion', 'InstalledSha256') {
        if (-not ($cfg.PSObject.Properties.Name -contains $k)) { $cfg | Add-Member $k '' }
    }

    # --- 1. game folder
    if ($Reconfigure -or -not (Test-GameFolder $cfg.GamePath)) {
        if ($Silent) {
            Write-Log 'Game folder is not set up yet. Run Update-Hachimi.cmd once by hand first.' 'ERROR'
            Exit-Script 2
        }
        Write-Log 'Setup: choose your Umamusume game folder.'
        $picked = Ask-GameFolder
        if (-not $picked) { Write-Log 'No folder chosen. Nothing done.' 'WARN'; Exit-Script 2 }
        $cfg.GamePath = $picked
        Save-Config $cfg
        Write-Log "Game folder saved: $picked" 'OK'
    }
    $targetPath = Join-Path $cfg.GamePath $TargetName

    # --- 2. latest release
    $release = Get-LatestRelease
    $tag     = $release.tag_name
    $asset   = $release.assets | Where-Object { $_.name -eq $AssetName } | Select-Object -First 1
    if (-not $asset) { Write-Log "Release $tag has no $AssetName asset." 'ERROR'; Exit-Script 1 }

    $expectedSha = ''
    if ($asset.PSObject.Properties.Name -contains 'digest' -and $asset.digest -like 'sha256:*') {
        $expectedSha = $asset.digest.Substring(7).ToUpperInvariant()
    }

    # --- 3. compare release version with the installed one (no download unless newer)
    #     The installed version is read from cri_mana_vpx.dll itself; config.json is
    #     only used if the DLL has no version info.
    $dllPresent = Test-Path $targetPath
    $dllVersion = Get-DllVersion $targetPath
    if ($dllVersion -eq 'not-hachimi') {
        Write-Log "$TargetName in the game folder is not Hachimi, it will be replaced." 'WARN'
        $installed = ''
    } elseif ($dllVersion) {
        $installed = $dllVersion
    } elseif ($dllPresent) {
        $installed = $cfg.InstalledVersion
    } else {
        $installed = ''
    }
    $isNewer = Test-IsNewer $tag $installed

    if (-not $Force -and -not $isNewer) {
        Write-Log "Up to date ($installed, latest is $tag)." 'OK'
        Exit-Script 0
    }
    if (-not $dllPresent) {
        Write-Log "$TargetName is missing from the game folder, installing $tag."
    } elseif (-not $isNewer) {
        Write-Log "Reinstalling $tag (-Force)."
    } else {
        $from = if ($installed) { $installed } else { 'unknown' }
        Write-Log "New release: $from -> $tag"
    }

    # --- 4. game must be closed (the DLL is locked while it runs)
    if (Get-Process -Name $GameProcess -ErrorAction SilentlyContinue) {
        Write-Log 'The game is running, so the DLL is locked. Will try again next run.' 'WARN'
        Exit-Script 3
    }

    # --- 5. download
    if (Test-Path $TempDir) { Remove-Item $TempDir -Recurse -Force }
    New-Item -ItemType Directory -Path $TempDir | Out-Null
    $tmpFile = Join-Path $TempDir $AssetName
    $url     = $asset.browser_download_url

    $downloaded = $false

    # 5a. aria2c from PATH (fastest: 16 connections)
    if (Get-Command aria2c -CommandType Application -ErrorAction SilentlyContinue) {
        Write-Log "Downloading with aria2c: $url"
        $ariaArgs = @(
            '--max-connection-per-server=16', '--split=16', '--min-split-size=1M',
            '--max-tries=5', '--retry-wait=2', '--connect-timeout=15',
            '--allow-overwrite=true', '--auto-file-renaming=false', '--file-allocation=none',
            '--console-log-level=warn', '--summary-interval=0', '--download-result=hide',
            "--dir=$TempDir", "--out=$AssetName", $url
        )
        try {
            if ($Silent) { & aria2c @ariaArgs *> $null } else { & aria2c @ariaArgs }
            if ($LASTEXITCODE -eq 0) { $downloaded = $true }
            else { Write-Log "aria2c failed (exit code $LASTEXITCODE), falling back." 'WARN' }
        } catch {
            Write-Log "aria2c could not be run ($($_.Exception.Message)), falling back." 'WARN'
        }
    } else {
        Write-Log 'aria2c was not found on PATH, falling back to a single-connection download. Install it (e.g. "winget install aria2.aria2") for faster updates.' 'WARN'
    }

    # 5b. wget.exe, if installed (PowerShell 5.1's "wget" alias is skipped: that is just Invoke-WebRequest)
    if (-not $downloaded) {
        $wget = Get-Command wget -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($wget) {
            Write-Log "Downloading with wget: $url"
            if (Test-Path $tmpFile) { Remove-Item $tmpFile -Force }
            $wgetArgs = @('--tries=5', '--waitretry=2', '--timeout=15', '-O', $tmpFile, $url)
            if ($Silent) { $wgetArgs = @('-q') + $wgetArgs }
            try {
                if ($Silent) { & $wget.Source @wgetArgs *> $null } else { & $wget.Source @wgetArgs }
                if ($LASTEXITCODE -eq 0) { $downloaded = $true }
                else { Write-Log "wget failed (exit code $LASTEXITCODE), falling back." 'WARN' }
            } catch {
                Write-Log "wget could not be run ($($_.Exception.Message)), falling back." 'WARN'
            }
        }
    }

    # 5c. Invoke-WebRequest (built into PowerShell, always available)
    if (-not $downloaded) {
        Write-Log "Downloading with Invoke-WebRequest: $url"
        if (Test-Path $tmpFile) { Remove-Item $tmpFile -Force }
        try {
            Invoke-WebRequest -Uri $url -OutFile $tmpFile -UseBasicParsing `
                -Headers @{ 'User-Agent' = 'HachimiUpdater' }
            $downloaded = $true
        } catch {
            Write-Log "Invoke-WebRequest failed: $($_.Exception.Message)" 'ERROR'
            Exit-Script 1
        }
    }

    # --- 6. verify
    if (-not (Test-Path $tmpFile)) { Write-Log 'Download produced no file.' 'ERROR'; Exit-Script 1 }
    $dlSize = (Get-Item $tmpFile).Length
    if ($asset.size -and $dlSize -ne [long]$asset.size) {
        Write-Log "Size mismatch: got $dlSize bytes, expected $($asset.size)." 'ERROR'; Exit-Script 1
    }
    $dlSha = (Get-FileHash $tmpFile -Algorithm SHA256).Hash
    if ($expectedSha) {
        if ($dlSha -ne $expectedSha) { Write-Log "SHA-256 mismatch. Expected $expectedSha, got $dlSha." 'ERROR'; Exit-Script 1 }
        Write-Log 'SHA-256 verified against GitHub.' 'OK'
    }

    # --- 7. install (keep a backup of the previous DLL)
    if (Test-Path $targetPath) { Copy-Item $targetPath "$targetPath.bak" -Force }
    Move-Item $tmpFile $targetPath -Force

    $cfg.InstalledVersion = $tag
    $cfg.InstalledSha256  = $dlSha
    Save-Config $cfg
    Write-Log "Installed Hachimi-Edge $tag as $targetPath" 'OK'
    Exit-Script 0
}
catch {
    Write-Log "Failed: $($_.Exception.Message)" 'ERROR'
    Exit-Script 1
}
