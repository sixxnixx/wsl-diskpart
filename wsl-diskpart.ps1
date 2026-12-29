#requires -Version 5.1
[CmdletBinding()]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingWriteHost', '', Justification = 'Interactive CUI output is intentional.')]
param(
    [Alias('d')]
    [string[]] $Distro,

    [Alias('a')]
    [switch] $All,

    [switch] $List,

    [Alias('y')]
    [switch] $Yes,

    [switch] $DryRun,

    # Internal: set by Start-ElevatedSelf so the elevated window stays readable.
    [Parameter(DontShow)]
    [switch] $ElevatedChild
)

$ErrorActionPreference = 'Stop'

trap {
    if ($ElevatedChild) {
        Write-Error -ErrorRecord $_ -ErrorAction Continue
        Exit-Script -ExitCode 1
    }

    break
}

$VhdxReleaseWaitSeconds = 15
$CompactMaxAttempts = 3
$DetachWaitSeconds = 10

function Get-UiLanguage {
    $cultureName = $null

    try {
        # Read the Windows user display language directly. This avoids using a
        # PowerShell process UI culture, which can differ between pwsh and
        # Windows PowerShell even when the Windows display language is the same.
        if (-not ('WslDiskPart.NativeLanguage' -as [type])) {
            [void] (Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

namespace WslDiskPart {
    public static class NativeLanguage {
        [DllImport("kernel32.dll")]
        public static extern ushort GetUserDefaultUILanguage();
    }
}
'@)
        }

        $languageId = [WslDiskPart.NativeLanguage]::GetUserDefaultUILanguage()

        if ($languageId -gt 0) {
            $cultureName = [string] ([Globalization.CultureInfo]::GetCultureInfo([int] $languageId).Name)
        }
    }
    catch {
        Write-Verbose 'Could not read the Windows user interface language from the native API.'
    }

    if ([string]::IsNullOrWhiteSpace($cultureName)) {
        try {
            $preferredUiLanguages = @(
                (Get-ItemProperty `
                    -LiteralPath 'HKCU:\Control Panel\Desktop\MuiCached' `
                    -Name 'MachinePreferredUILanguages' `
                    -ErrorAction Stop).MachinePreferredUILanguages
            )

            if ($preferredUiLanguages.Count -gt 0) {
                $cultureName = [string] $preferredUiLanguages[0]
            }
        }
        catch {
            Write-Verbose 'Could not read the cached Windows user interface language.'
        }
    }

    if ([string]::IsNullOrWhiteSpace($cultureName)) {
        try {
            $languageList = @(Get-WinUserLanguageList | Select-Object -First 1)

            if ($languageList.Count -gt 0) {
                $cultureName = [string] $languageList[0].LanguageTag
            }
        }
        catch {
            Write-Verbose 'Could not read the Windows user language list.'
        }
    }

    if ([string]::IsNullOrWhiteSpace($cultureName)) {
        try {
            $cultureName = [string] ((Get-UICulture).Name)
        }
        catch {
            Write-Verbose 'Could not read the PowerShell UI culture.'
        }
    }

    if ([string]::IsNullOrWhiteSpace($cultureName)) {
        try {
            $cultureName = [string] ([Globalization.CultureInfo]::CurrentUICulture.Name)
        }
        catch {
            Write-Verbose 'Could not read the current UI culture.'
        }
    }

    if ([string]::IsNullOrWhiteSpace($cultureName)) {
        try {
            $cultureName = [string] ([Globalization.CultureInfo]::InstalledUICulture.Name)
        }
        catch {
            Write-Verbose 'Could not read the installed UI culture.'
        }
    }

    if ($cultureName -match '^(?i:ja)(?:-|$)') {
        return 'ja'
    }

    return 'en'
}

$script:UiLanguage = Get-UiLanguage

$script:Messages = @{
    en = @{
        ScriptPathMissing             = 'Cannot relaunch as administrator because the script path could not be determined.'
        ElevationCanceled             = 'The user canceled the administrator elevation request.'
        ElevationFailedWin32          = 'Failed to relaunch as administrator (Win32 error {0}).'
        ElevationFailed               = 'Failed to relaunch as administrator.'
        DetectedTargets               = 'Detected targets:'
        TerminalLabel                 = 'Terminal: {0}'
        TerminalProfileUnavailable    = 'Terminal profile name unavailable'
        UnknownState                  = 'Unknown state'
        WslVersion                    = 'WSL {0}'
        UnknownWslVersion             = 'Unknown WSL version'
        WslNameLabel                  = '     WSL name: {0}'
        VhdxLabel                     = '     VHDX: {0}'
        SizeLabel                     = '     Size: {0}'
        SelectTargets                 = 'Select targets (numbers such as 1,3; name; A=all; Q=quit)'
        NumberOutOfRange              = 'Number {0} is out of range.'
        DistributionNotFound          = 'Distribution "{0}" was not found.'
        AllSkipsUnregistered           = '  -All skips unregistered VHDX files. Select one explicitly by number or name to process it.'
        Retry                         = '  Waiting for the VHDX to be released; retrying ({0}/{1}).'
        CompactConfirmed              = 'Windows reported that the VHDX was compacted successfully.'
        OpenFailed                    = 'Could not open the VHDX: {0} (Win32 error {1})'
        AttachFailed                  = 'Could not attach the VHDX: {0} (Win32 error {1})'
        CompactFailed                 = 'Could not compact the VHDX: {0} (Win32 error {1})'
        InvalidParameters             = 'Do not combine -All, -List, and -Distro.'
        Title                         = 'WSL VHDX Compactor'
        Subtitle                      = 'Compacts WSL 2 ext4.vhdx files.'
        NoTargets                     = 'No WSL distributions with ext4.vhdx were found.'
        Canceled                      = 'Operation canceled.'
        ExecutionTargets              = 'Execution targets:'
        ExecutionTargetItem           = '  - {0}: {1}'
        DistributionSkipped           = 'Not listed: "{0}". Its VHDX was not found, could not be read, or is not at a supported local path (for example, the path contains a junction).'
        StillAttached                 = 'The VHDX is still shown as attached to Windows after this utility closed its handle. Another program may have attached it. Check it in Disk Management if you did not expect this.'
        AttachStateUnknown            = 'This utility closed its handle, but could not confirm that the VHDX is detached. Check it in Disk Management.'
        AlreadyAttached               = 'The VHDX is already attached to Windows. Detach it, for example in Disk Management, and try again.'
        SparseSkipped                 = 'Skipping "{0}": the VHDX is a sparse file, which Windows cannot compact.'
        SparseHint                    = '  To compact it, disable sparse mode first: wsl --manage "{0}" --set-sparse false'
        PressEnter                    = 'Press Enter to close this window'
        DryRun                        = 'Dry run: no changes were made.'
        AdminRequired                 = 'Compaction requires administrator privileges. Start PowerShell as administrator and try again.'
        StopWarning                   = 'Running this operation will stop all WSL distributions first.'
        RunPrompt                     = 'Run it? [y/N]'
        ShuttingDown                  = 'Shutting down WSL...'
        ShutdownFailed                = 'wsl --shutdown failed (exit code {0}).'
        ShutdownCompleted             = 'WSL shutdown completed. Waiting {0} seconds for VHDX release...'
        Compressing                   = 'Compressing...'
        BeforeReadFailed              = 'Could not read the VHDX before processing.'
        UnexpectedCompactionFailure   = 'The compaction operation failed unexpectedly.'
        Failed                        = 'Failed: {0}'
        NativeDetails                 = 'See the Microsoft-Windows-VHDMP-Operational event log for native operation details.'
        AfterReadFailed               = 'Could not read the VHDX size after processing.'
        Verified                      = '  Verified: {0}'
        Completed                     = '  Completed.'
        SizeChange                    = '  Size: {0} -> {1}'
        SummaryFailed                 = '{0} target(s), {1} failed.'
        AllSucceeded                  = 'All target distributions were processed successfully.'
        UnregisteredVhdx              = 'Unregistered VHDX ({0})'
        Running                       = 'Running'
        Stopped                       = 'Stopped'
        Installing                   = 'Installing'
        Unknown                      = 'Unknown'
    }
    ja = @{
        ScriptPathMissing             = 'スクリプトのパスを取得できないため、管理者として再起動できません。'
        ElevationCanceled             = 'ユーザーが管理者権限への昇格をキャンセルしました。'
        ElevationFailedWin32          = '管理者としての再起動に失敗しました（Win32エラー {0}）。'
        ElevationFailed               = '管理者としての再起動に失敗しました。'
        DetectedTargets               = '検出した対象:'
        TerminalLabel                 = 'Terminal: {0}'
        TerminalProfileUnavailable    = 'Terminal設定名なし'
        UnknownState                  = '状態不明'
        WslVersion                    = 'WSL {0}'
        UnknownWslVersion             = 'WSLバージョン不明'
        WslNameLabel                  = '     WSL名: {0}'
        VhdxLabel                     = '     VHDX: {0}'
        SizeLabel                     = '     サイズ: {0}'
        SelectTargets                 = '対象を選択してください（番号、例: 1,3、名前、A=全て、Q=終了）'
        NumberOutOfRange              = '番号 {0} は範囲外です。'
        DistributionNotFound          = 'ディストロ名「{0}」が見つかりません。'
        AllSkipsUnregistered           = '  -Allでは未登録VHDXを処理しません。処理する場合は番号または名前で明示的に選択してください。'
        Retry                         = '  VHDXの解放を待って再試行します（{0}/{1}）。'
        CompactConfirmed              = 'Windowsが圧縮の成功を報告しました。'
        OpenFailed                    = 'VHDXを開けませんでした: {0}（Win32エラー {1}）'
        AttachFailed                  = 'VHDXを接続できませんでした: {0}（Win32エラー {1}）'
        CompactFailed                 = 'VHDXを圧縮できませんでした: {0}（Win32エラー {1}）'
        InvalidParameters             = '-All、-List、-Distroは同時に指定できません。'
        Title                         = 'WSL VHDX コンパクター'
        Subtitle                      = 'WSL 2のext4.vhdxを圧縮します。'
        NoTargets                     = 'ext4.vhdxを持つWSLディストロが見つかりませんでした。'
        Canceled                      = '処理をキャンセルしました。'
        ExecutionTargets              = '実行対象:'
        ExecutionTargetItem           = '  - {0}: {1}'
        DistributionSkipped           = '「{0}」は一覧に含めていません。VHDXが見つからないか、読み取れないか、対応していない場所にあります（パスにジャンクションを含む場合など）。'
        StillAttached                 = 'このツールはハンドルを閉じましたが、VHDXはWindowsに接続中と表示されています。ほかのプログラムが接続した可能性もあります。心当たりがなければ、「ディスクの管理」で確認してください。'
        AttachStateUnknown            = 'このツールはハンドルを閉じましたが、VHDXが切り離されたことを確認できませんでした。「ディスクの管理」で確認してください。'
        AlreadyAttached               = 'VHDXはすでにWindowsに接続されています。「ディスクの管理」などで切断してから再実行してください。'
        SparseSkipped                 = '「{0}」をスキップします。スパースファイルのVHDXは圧縮できません。'
        SparseHint                    = '  圧縮するには、先にスパースモードを解除してください: wsl --manage "{0}" --set-sparse false'
        PressEnter                    = 'Enterキーを押すとウィンドウを閉じます'
        DryRun                        = 'dry-runのため、変更は行いません。'
        AdminRequired                 = '圧縮するには管理者権限が必要です。管理者としてPowerShellを起動して再実行してください。'
        StopWarning                   = '実行すると、最初に全てのWSLディストロを停止します。'
        RunPrompt                     = '実行しますか？ [y/N]'
        ShuttingDown                  = 'WSLをシャットダウンしています...'
        ShutdownFailed                = 'wsl --shutdownに失敗しました（終了コード {0}）。'
        ShutdownCompleted             = 'WSLのシャットダウンが完了しました。VHDXの解放を{0}秒待機しています...'
        Compressing                   = '圧縮しています...'
        BeforeReadFailed              = '開始前にVHDXを読み取れませんでした。'
        UnexpectedCompactionFailure   = '圧縮処理で予期しないエラーが発生しました。'
        Failed                        = '失敗: {0}'
        NativeDetails                 = 'ネイティブ処理の詳細はMicrosoft-Windows-VHDMP-Operationalイベントログを確認してください。'
        AfterReadFailed               = '処理後にVHDXのサイズを確認できませんでした。'
        Verified                      = '  確認: {0}'
        Completed                     = '  完了しました。'
        SizeChange                    = '  サイズ: {0} → {1}'
        SummaryFailed                 = '{0}件中{1}件の処理に失敗しました。'
        AllSucceeded                  = '全ての対象ディストロの圧縮が完了しました。'
        UnregisteredVhdx              = '未登録 VHDX ({0})'
        Running                       = '実行中'
        Stopped                       = '停止'
        Installing                   = 'インストール中'
        Unknown                      = '状態不明'
    }
}

function Get-Message {
    param(
        [Parameter(Mandatory)]
        [string] $Key
    )

    $message = $script:Messages[$script:UiLanguage][$Key]

    if ($null -eq $message) {
        $message = $script:Messages.en[$Key]
    }

    return [string] $message
}

function Exit-Script {
    param(
        [Parameter(Mandatory)]
        [int] $ExitCode
    )

    # The elevated window closes as soon as this process exits. Keep it open
    # until the user has read the result, but never block a -Yes run.
    if ($ElevatedChild -and -not $Yes) {
        try {
            [void] (Read-Host (Get-Message 'PressEnter'))
        }
        catch {
            Write-Verbose 'Could not wait for input before closing the window.'
        }
    }

    exit $ExitCode
}

function Test-Administrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function ConvertTo-ProcessArgument {
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string] $Value
    )

    if ($Value.Length -eq 0) {
        return '""'
    }

    if ($Value -notmatch '[\s"]') {
        return $Value
    }

    return '"' + $Value.Replace('"', '\"') + '"'
}

function Get-SystemExecutablePath {
    param(
        [Parameter(Mandatory)]
        [string] $Name
    )

    # Windows searches the current directory before System32 for a bare file
    # name, so always use the full path when running elevated.
    $directory = [Environment]::SystemDirectory

    if ([Environment]::Is64BitOperatingSystem -and -not [Environment]::Is64BitProcess) {
        $directory = Join-Path ([Environment]::GetFolderPath([Environment+SpecialFolder]::Windows)) 'Sysnative'
    }

    return Join-Path $directory $Name
}

function Invoke-NativeCommandCapture {
    param(
        [Parameter(Mandatory)]
        [string] $FilePath,

        [string[]] $ArgumentList = @(),

        [AllowNull()]
        [Text.Encoding] $OutputEncoding
    )

    $started = $false
    $process = $null

    try {
        $argumentString = @(
            $ArgumentList |
                Where-Object { $null -ne $_ } |
                ForEach-Object { ConvertTo-ProcessArgument ([string] $_) }
        ) -join ' '

        $startInfo = New-Object Diagnostics.ProcessStartInfo
        $startInfo.FileName = $FilePath
        $startInfo.Arguments = $argumentString
        $startInfo.UseShellExecute = $false
        $startInfo.CreateNoWindow = $true
        $startInfo.RedirectStandardOutput = $true
        $startInfo.RedirectStandardError = $true
        if ($null -ne $OutputEncoding) {
            $startInfo.StandardOutputEncoding = $OutputEncoding
            $startInfo.StandardErrorEncoding = $OutputEncoding
        }

        $process = New-Object Diagnostics.Process
        $process.StartInfo = $startInfo

        if (-not $process.Start()) {
            throw 'The native process could not be started.'
        }

        $started = $true
        $stdoutTask = $process.StandardOutput.ReadToEndAsync()
        $stderrTask = $process.StandardError.ReadToEndAsync()
        $process.WaitForExit()
        $stdout = $stdoutTask.Result
        $stderr = $stderrTask.Result

        return [pscustomobject] @{
            ExitCode       = [int] $process.ExitCode
            StandardOutput = $stdout
            StandardError  = $stderr
            Started        = $started
        }
    }
    catch {
        return [pscustomobject] @{
            ExitCode       = 1
            StandardOutput = ''
            StandardError  = $_.Exception.Message
            Started        = $started
        }
    }
    finally {
        if ($null -ne $process) {
            $process.Dispose()
        }
    }
}

function Start-ElevatedSelf {
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([int])]
    param()

    if ([string]::IsNullOrWhiteSpace($PSCommandPath)) {
        throw (Get-Message 'ScriptPathMissing')
    }

    $hostPath = $null

    try {
        $hostPath = (Get-Process -Id $PID -ErrorAction Stop).Path
    }
    catch {
        Write-Verbose 'Could not determine the current host process path.'
    }

    if ([string]::IsNullOrWhiteSpace($hostPath) -or -not (Test-Path -LiteralPath $hostPath)) {
        $hostPath = (Get-Command pwsh.exe -ErrorAction SilentlyContinue).Source
    }

    if ([string]::IsNullOrWhiteSpace($hostPath)) {
        $hostPath = (Get-Command powershell.exe -ErrorAction Stop).Source
    }

    $rawArguments = @(
        '-NoProfile'
        '-ExecutionPolicy'
        'Bypass'
        '-File'
        $PSCommandPath
        '-ElevatedChild'
    )

    if ($All) {
        $rawArguments += '-All'
    }

    if ($List) {
        $rawArguments += '-List'
    }

    if ($Yes) {
        $rawArguments += '-Yes'
    }

    if ($DryRun) {
        $rawArguments += '-DryRun'
    }

    $distroArguments = @($Distro | Where-Object { $null -ne $_ })

    if ($distroArguments.Count -gt 0) {
        $rawArguments += @('-Distro', ($distroArguments -join ','))
    }

    $argumentString = ($rawArguments | ForEach-Object {
        ConvertTo-ProcessArgument ([string] $_)
    }) -join ' '

    try {
        if (-not $PSCmdlet.ShouldProcess($hostPath, 'Relaunch the script as administrator')) {
            return 0
        }

        # Start-Process hides the Win32 error code, so a canceled UAC prompt
        # could not be told apart from a real failure.
        $startInfo = New-Object Diagnostics.ProcessStartInfo
        $startInfo.FileName = $hostPath
        $startInfo.Arguments = $argumentString
        $startInfo.Verb = 'runas'
        $startInfo.UseShellExecute = $true
        $startInfo.WorkingDirectory = [Environment]::SystemDirectory
        $child = [Diagnostics.Process]::Start($startInfo)

        try {
            $child.WaitForExit()
            return $child.ExitCode
        }
        finally {
            $child.Dispose()
        }
    }
    catch [System.ComponentModel.Win32Exception] {
        if ($_.Exception.NativeErrorCode -eq 1223) {
            Write-Error -Message (Get-Message 'ElevationCanceled') -ErrorAction Continue
        }
        else {
            Write-Error -Message ((Get-Message 'ElevationFailedWin32') -f $_.Exception.NativeErrorCode) -ErrorAction Continue
        }

        return 1
    }
    catch {
        Write-Error -Message (Get-Message 'ElevationFailed') -ErrorAction Continue
        return 1
    }
}

function ConvertTo-NormalizedIdentifier {
    param(
        [AllowNull()]
        [string] $Value
    )

    if ($null -eq $Value) {
        return ''
    }

    return (($Value -replace '[{}-]', '').ToUpperInvariant())
}

function ConvertTo-NormalizedPath {
    param(
        [AllowNull()]
        [string] $Value
    )

    if ([string]::IsNullOrWhiteSpace($Value)) {
        return $null
    }

    $path = [Environment]::ExpandEnvironmentVariables($Value.Trim())

    if ($path.StartsWith('\\?\UNC\', [StringComparison]::OrdinalIgnoreCase)) {
        $path = '\\' + $path.Substring(8)
    }
    elseif ($path.StartsWith('\\?\', [StringComparison]::OrdinalIgnoreCase)) {
        $path = $path.Substring(4)
    }

    try {
        return [IO.Path]::GetFullPath($path)
    }
    catch {
        return $path
    }
}

function Test-NoReparsePointPath {
    param(
        [Parameter(Mandatory)]
        [string] $Path
    )

    try {
        $current = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
        $reparsePoint = [IO.FileAttributes]::ReparsePoint

        while ($null -ne $current) {
            if (($current.Attributes -band $reparsePoint) -ne 0) {
                return $false
            }

            $parent = if ($current -is [IO.FileInfo]) { $current.Directory } else { $current.Parent }

            if ($null -eq $parent -or [string]::Equals($parent.FullName, $current.FullName, [StringComparison]::OrdinalIgnoreCase)) {
                break
            }

            $current = $parent
        }

        return $true
    }
    catch {
        Write-Verbose ('Could not validate the path for reparse points: {0}' -f $Path)
        return $false
    }
}

function Test-SafeVhdxPath {
    param(
        [Parameter(Mandatory)]
        [string] $Path
    )

    if ($Path -notmatch '^[A-Za-z]:\\' -or $Path -match '[\x00-\x1f"]' -or
        $Path.Substring(2).Contains(':') -or [IO.Path]::GetExtension($Path) -ine '.vhdx') {
        return $false
    }

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        return $false
    }

    return Test-NoReparsePointPath -Path $Path
}

function Test-SparseFile {
    param(
        [Parameter(Mandatory)]
        [string] $Path
    )

    try {
        $attributes = [IO.File]::GetAttributes($Path)
        return ($attributes -band [IO.FileAttributes]::SparseFile) -ne 0
    }
    catch {
        Write-Verbose ('Could not read the file attributes: {0}' -f $Path)
        return $false
    }
}

function Get-FileIdentity {
    param(
        [Parameter(Mandatory)]
        [IO.FileStream] $Stream
    )

    if (-not ('WslDiskPart.NativeFileIdentity' -as [type])) {
        [void] (Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

namespace WslDiskPart {
    [StructLayout(LayoutKind.Sequential)]
    public struct ByHandleFileInformation {
        public uint FileAttributes;
        public System.Runtime.InteropServices.ComTypes.FILETIME CreationTime;
        public System.Runtime.InteropServices.ComTypes.FILETIME LastAccessTime;
        public System.Runtime.InteropServices.ComTypes.FILETIME LastWriteTime;
        public uint VolumeSerialNumber;
        public uint FileSizeHigh;
        public uint FileSizeLow;
        public uint NumberOfLinks;
        public uint FileIndexHigh;
        public uint FileIndexLow;
    }

    public static class NativeFileIdentity {
        [DllImport("kernel32.dll", SetLastError = true)]
        public static extern bool GetFileInformationByHandle(
            IntPtr handle,
            out ByHandleFileInformation information);
    }
}
'@)
    }

    $information = New-Object 'WslDiskPart.ByHandleFileInformation'
    $handle = $Stream.SafeFileHandle.DangerousGetHandle()

    if (-not [WslDiskPart.NativeFileIdentity]::GetFileInformationByHandle($handle, [ref] $information)) {
        throw 'Could not read the file identity.'
    }

    return '{0:X8}:{1:X8}:{2:X8}' -f `
        $information.VolumeSerialNumber, `
        $information.FileIndexHigh, `
        $information.FileIndexLow
}

function Get-FileIdentityAtPath {
    param(
        [Parameter(Mandatory)]
        [string] $Path
    )

    $stream = $null

    try {
        $stream = [IO.File]::Open(
            $Path,
            [IO.FileMode]::Open,
            [IO.FileAccess]::Read,
            ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete)
        )

        return Get-FileIdentity -Stream $stream
    }
    catch {
        Write-Verbose ('Could not read the file identity: {0}' -f $Path)
        return $null
    }
    finally {
        if ($null -ne $stream) {
            $stream.Dispose()
        }
    }
}

function Open-VhdxLease {
    param(
        [Parameter(Mandatory)]
        [string] $Path,

        [AllowNull()]
        [string] $ExpectedIdentity
    )

    if (-not (Test-SafeVhdxPath -Path $Path)) {
        throw 'The VHDX path is not a regular, non-reparse .vhdx file.'
    }

    $stream = $null

    try {
        # Deny delete/rename while Windows resolves the same path. ReadWrite
        # sharing still allows the virtual disk API to open the VHDX for compaction.
        $stream = [IO.File]::Open(
            $Path,
            [IO.FileMode]::Open,
            [IO.FileAccess]::Read,
            [IO.FileShare]::ReadWrite
        )
        $identity = Get-FileIdentity -Stream $stream

        if (-not [string]::IsNullOrWhiteSpace($ExpectedIdentity) -and $identity -ne $ExpectedIdentity) {
            throw 'The VHDX file identity changed after target discovery.'
        }

        return [pscustomobject] @{
            Identity = $identity
            Length   = $stream.Length
            Stream   = $stream
        }
    }
    catch {
        if ($null -ne $stream) {
            $stream.Dispose()
        }

        throw
    }
}

function Find-VhdxPath {
    param(
        [Parameter(Mandatory)]
        [string] $RegistryId,

        [AllowNull()]
        [string] $BasePath,

        [AllowNull()]
        [string] $VhdFileName
    )

    $candidates = @()

    if (-not [string]::IsNullOrWhiteSpace($VhdFileName)) {
        if ([IO.Path]::IsPathRooted($VhdFileName)) {
            $candidates += $VhdFileName
        }
        elseif (-not [string]::IsNullOrWhiteSpace($BasePath)) {
            $candidates += Join-Path $BasePath $VhdFileName
        }
    }

    if (-not [string]::IsNullOrWhiteSpace($BasePath)) {
        $candidates += Join-Path $BasePath 'ext4.vhdx'
    }

    $localAppData = [Environment]::GetFolderPath([Environment+SpecialFolder]::LocalApplicationData)
    $wslRoot = Join-Path $localAppData 'wsl'
    $candidates += Join-Path (Join-Path $wslRoot $RegistryId) 'ext4.vhdx'
    $candidates += Join-Path (Join-Path $wslRoot ('{{{0}}}' -f $RegistryId)) 'ext4.vhdx'

    if (Test-Path -LiteralPath $wslRoot -PathType Container) {
        foreach ($directory in @(Get-ChildItem -LiteralPath $wslRoot -Directory -ErrorAction SilentlyContinue)) {
            if ((ConvertTo-NormalizedIdentifier $directory.Name) -eq (ConvertTo-NormalizedIdentifier $RegistryId)) {
                $candidates += Join-Path $directory.FullName 'ext4.vhdx'
            }
        }
    }

    foreach ($candidate in @($candidates | Select-Object -Unique)) {
        $path = ConvertTo-NormalizedPath $candidate

        if ($null -ne $path -and (Test-SafeVhdxPath -Path $path)) {
            return $path
        }
    }

    return $null
}

function ConvertTo-JsonComment {
    param(
        [Parameter(Mandatory)]
        [string] $Text
    )

    $builder = New-Object Text.StringBuilder
    $inString = $false
    $escaped = $false
    $lineComment = $false
    $blockComment = $false

    for ($i = 0; $i -lt $Text.Length; $i++) {
        $current = $Text[$i]
        $next = [char] 0

        if ($i + 1 -lt $Text.Length) {
            $next = $Text[$i + 1]
        }

        if ($lineComment) {
            if ($current -eq [char] 13 -or $current -eq [char] 10) {
                $lineComment = $false
                [void] $builder.Append($current)
            }

            continue
        }

        if ($blockComment) {
            if ($current -eq '*' -and $next -eq '/') {
                $blockComment = $false
                $i++
            }
            elseif ($current -eq [char] 13 -or $current -eq [char] 10) {
                [void] $builder.Append($current)
            }

            continue
        }

        if ($inString) {
            [void] $builder.Append($current)

            if ($escaped) {
                $escaped = $false
            }
            elseif ($current -eq '\') {
                $escaped = $true
            }
            elseif ($current -eq '"') {
                $inString = $false
            }

            continue
        }

        if ($current -eq '"') {
            $inString = $true
            [void] $builder.Append($current)
        }
        elseif ($current -eq '/' -and $next -eq '/') {
            $lineComment = $true
            $i++
        }
        elseif ($current -eq '/' -and $next -eq '*') {
            $blockComment = $true
            $i++
        }
        else {
            [void] $builder.Append($current)
        }
    }

    return $builder.ToString()
}

function ConvertTo-TrailingJsonComma {
    param(
        [Parameter(Mandatory)]
        [string] $Text
    )

    $builder = New-Object Text.StringBuilder
    $inString = $false
    $escaped = $false

    for ($i = 0; $i -lt $Text.Length; $i++) {
        $current = $Text[$i]

        if ($inString) {
            [void] $builder.Append($current)

            if ($escaped) {
                $escaped = $false
            }
            elseif ($current -eq '\') {
                $escaped = $true
            }
            elseif ($current -eq '"') {
                $inString = $false
            }

            continue
        }

        if ($current -eq '"') {
            $inString = $true
            [void] $builder.Append($current)
            continue
        }

        if ($current -ne ',') {
            [void] $builder.Append($current)
            continue
        }

        $lookahead = $i + 1

        while ($lookahead -lt $Text.Length -and [char]::IsWhiteSpace($Text[$lookahead])) {
            $lookahead++
        }

        if ($lookahead -ge $Text.Length -or ($Text[$lookahead] -ne '}' -and $Text[$lookahead] -ne ']')) {
            [void] $builder.Append($current)
        }
    }

    return $builder.ToString()
}

function Get-TerminalProfile {
    $localAppData = [Environment]::GetFolderPath([Environment+SpecialFolder]::LocalApplicationData)
    $packageRoot = Join-Path $localAppData 'Packages'
    $paths = @()

    if (Test-Path -LiteralPath $packageRoot -PathType Container) {
        $paths += @(
            Get-ChildItem -LiteralPath $packageRoot -Directory -ErrorAction SilentlyContinue |
                Where-Object { $_.Name -like 'Microsoft.WindowsTerminal*_*' } |
                ForEach-Object { Join-Path $_.FullName 'LocalState\settings.json' }
        )
    }

    $paths += Join-Path $localAppData 'Microsoft\Windows Terminal\settings.json'
    $profiles = @()

    foreach ($path in @($paths | Select-Object -Unique)) {
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
            continue
        }

        try {
            $jsonText = [IO.File]::ReadAllText($path)
            $jsonText = ConvertTo-JsonComment $jsonText
            $jsonText = ConvertTo-TrailingJsonComma $jsonText
            $json = $jsonText | ConvertFrom-Json

            if ($json.profiles -is [Array]) {
                $entries = @($json.profiles)
            }
            elseif ($null -ne $json.profiles.list) {
                $entries = @($json.profiles.list)
            }
            else {
                $entries = @()
            }

            foreach ($terminalProfileEntry in $entries) {
                $name = [string] $terminalProfileEntry.name

                if ([string]::IsNullOrWhiteSpace($name)) {
                    continue
                }

                $item = [pscustomobject] @{
                    Name        = $name
                    Guid        = [string] $terminalProfileEntry.guid
                    Source      = [string] $terminalProfileEntry.source
                    CommandLine = [string] $terminalProfileEntry.commandline
                }

                $duplicate = @(
                    $profiles |
                        Where-Object {
                            $_.Name -ieq $item.Name -and $_.Guid -ieq $item.Guid
                        }
                )

                if ($duplicate.Count -eq 0) {
                    $profiles += $item
                }
            }
        }
        catch {
            Write-Verbose ('Could not parse Windows Terminal settings: {0}' -f $path)
        }
    }

    return @($profiles)
}

function Convert-WslState {
    param(
        [AllowNull()]
        [string] $State
    )

    if ([string]::IsNullOrWhiteSpace($State)) {
        return $null
    }

    switch -Regex ($State.Trim()) {
        '^(?i:running)$|^(実行中|起動中)$' { return (Get-Message 'Running') }
        '^(?i:stopped)$|^(停止|停止中|停止済み)$' { return (Get-Message 'Stopped') }
        '^(?i:installing)$|^インストール中$' { return (Get-Message 'Installing') }
        default { return (Get-Message 'Unknown') }
    }
}

function Get-WslStatus {
    try {
        $nativeResult = Invoke-NativeCommandCapture `
            -FilePath (Get-SystemExecutablePath 'wsl.exe') `
            -ArgumentList @('--list', '--verbose') `
            -OutputEncoding ([Text.Encoding]::Unicode)

        if ($nativeResult.ExitCode -ne 0) {
            return @()
        }

        $text = ([string] $nativeResult.StandardOutput).Trim()

        $result = @()

        foreach ($line in ($text -split '\r?\n')) {
            $line = $line.Trim()

            if (
                $line -and
                $line -notmatch '^NAME\s+' -and
                $line -match '^\*?\s*(?<Name>.+?)\s{2,}(?<State>\S+)\s+(?<Version>[12])\s*$'
            ) {
                $result += [pscustomobject] @{
                    Name    = $Matches.Name.Trim()
                    State   = Convert-WslState $Matches.State
                    Version = [int] $Matches.Version
                }
            }
        }

        return @($result)
    }
    catch {
        return @()
    }
}

function Get-WslDistribution {
    $registryRoot = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Lxss'
    $profiles = @(Get-TerminalProfile)
    $statuses = @(Get-WslStatus)
    $items = @()
    $knownPaths = @{}
    $script:SkippedDistributions = @()

    if (Test-Path -LiteralPath $registryRoot) {
        foreach ($key in @(Get-ChildItem -LiteralPath $registryRoot -ErrorAction SilentlyContinue)) {
            $wslName = $null

            try {
                $properties = Get-ItemProperty -LiteralPath $key.PSPath
                $wslName = [string] $properties.DistributionName

                if ([string]::IsNullOrWhiteSpace($wslName)) {
                    continue
                }

                $basePath = ConvertTo-NormalizedPath ([string] $properties.BasePath)
                $vhdFileName = [string] $properties.VhdFileName

                if ([string]::IsNullOrWhiteSpace($vhdFileName)) {
                    $vhdFileName = [string] $properties.VHDFileName
                }

                $vhdxPath = Find-VhdxPath -RegistryId $key.PSChildName -BasePath $basePath -VhdFileName $vhdFileName

                if ($null -eq $vhdxPath) {
                    # WSL 1 distributions have no VHDX, so there is nothing to report.
                    if ([string] $properties.Version -ne '1') {
                        $script:SkippedDistributions += $wslName
                    }

                    continue
                }

                $terminalProfile = $profiles |
                    Where-Object { $_.Name -ieq $wslName } |
                    Select-Object -First 1

                if ($null -eq $terminalProfile) {
                    $terminalProfile = $profiles |
                        Where-Object {
                            (ConvertTo-NormalizedIdentifier $_.Guid) -eq (ConvertTo-NormalizedIdentifier $key.PSChildName)
                        } |
                        Select-Object -First 1
                }

                $status = $statuses |
                    Where-Object { $_.Name -ieq $wslName } |
                    Select-Object -First 1

                $version = $null
                $parsedVersion = 0

                if ([int]::TryParse([string] $properties.Version, [ref] $parsedVersion)) {
                    $version = $parsedVersion
                }
                elseif ($null -ne $status) {
                    $version = $status.Version
                }

                $file = Get-Item -LiteralPath $vhdxPath -Force -ErrorAction Stop
                $fileIdentity = Get-FileIdentityAtPath -Path $vhdxPath
                $displayName = $wslName
                $terminalName = $null
                $state = $null

                if ($null -ne $terminalProfile) {
                    $displayName = $terminalProfile.Name
                    $terminalName = $terminalProfile.Name
                }

                if ($null -ne $status) {
                    $state = $status.State
                }

                $items += [pscustomobject] @{
                    WslName      = $wslName
                    DisplayName  = $displayName
                    TerminalName = $terminalName
                    VhdxPath     = $vhdxPath
                    SizeBytes    = [int64] $file.Length
                    Version      = $version
                    State        = $state
                    RegistryId   = $key.PSChildName
                    FileIdentity = $fileIdentity
                    Unknown      = $false
                }

                $knownPaths[$vhdxPath.ToLowerInvariant()] = $true
            }
            catch {
                Write-Verbose ('Skipping WSL registry entry: {0}' -f $key.PSChildName)

                if (-not [string]::IsNullOrWhiteSpace($wslName)) {
                    $script:SkippedDistributions += $wslName
                }
            }
        }
    }

    $wslRoot = Join-Path ([Environment]::GetFolderPath([Environment+SpecialFolder]::LocalApplicationData)) 'wsl'

    if (Test-Path -LiteralPath $wslRoot -PathType Container) {
        foreach ($file in @(Get-ChildItem -LiteralPath $wslRoot -Filter 'ext4.vhdx' -File -Recurse -ErrorAction SilentlyContinue)) {
            $vhdxPath = ConvertTo-NormalizedPath $file.FullName

            if ($null -eq $vhdxPath -or -not (Test-SafeVhdxPath -Path $vhdxPath)) {
                continue
            }

            if ($knownPaths.ContainsKey($vhdxPath.ToLowerInvariant())) {
                continue
            }

            $folder = Split-Path $vhdxPath -Parent | Split-Path -Leaf
            $unregisteredName = (Get-Message 'UnregisteredVhdx') -f $folder
            $fileIdentity = Get-FileIdentityAtPath -Path $vhdxPath

            $items += [pscustomobject] @{
                WslName      = $unregisteredName
                DisplayName  = $unregisteredName
                TerminalName = $null
                VhdxPath     = $vhdxPath
                SizeBytes    = [int64] $file.Length
                Version      = 2
                State        = $null
                RegistryId   = $folder
                FileIdentity = $fileIdentity
                Unknown      = $true
            }
        }
    }

    return @($items | Sort-Object DisplayName)
}

function Show-SkippedDistribution {
    foreach ($name in $script:SkippedDistributions) {
        Write-Warning ((Get-Message 'DistributionSkipped') -f $name)
    }
}

function Format-Byte {
    param(
        [Int64] $Bytes
    )

    $value = [double] $Bytes
    $units = @('B', 'KB', 'MB', 'GB', 'TB')
    $unit = 0

    while ($value -ge 1024 -and $unit -lt ($units.Count - 1)) {
        $value /= 1024
        $unit++
    }

    if ($unit -eq 0) {
        return '{0:N0} {1}' -f $Bytes, $units[$unit]
    }

    return '{0:N2} {1}' -f $value, $units[$unit]
}

function Show-Distribution {
    param(
        [object[]] $Items
    )

    Write-Host (Get-Message 'DetectedTargets')
    Write-Host ''

    for ($i = 0; $i -lt $Items.Count; $i++) {
        $item = $Items[$i]

        if ($item.TerminalName) {
            $terminal = (Get-Message 'TerminalLabel') -f $item.TerminalName
        }
        else {
            $terminal = Get-Message 'TerminalProfileUnavailable'
        }

        if ($item.State) {
            $state = $item.State
        }
        else {
            $state = Get-Message 'UnknownState'
        }

        if ($item.Version) {
            $version = (Get-Message 'WslVersion') -f $item.Version
        }
        else {
            $version = Get-Message 'UnknownWslVersion'
        }

        Write-Host ('  {0}. {1}' -f ($i + 1), $item.DisplayName)

        if ($item.DisplayName -ine $item.WslName) {
            Write-Host ((Get-Message 'WslNameLabel') -f $item.WslName)
        }

        Write-Host ('     {0} / {1} / {2}' -f $terminal, $state, $version)
        Write-Host ((Get-Message 'VhdxLabel') -f $item.VhdxPath)
        Write-Host ((Get-Message 'SizeLabel') -f (Format-Byte $item.SizeBytes))
        Write-Host ''
    }
}

function Resolve-Selection {
    param(
        [object[]] $Items,
        [string[]] $Selectors,
        [switch] $SelectAll
    )

    if ($SelectAll) {
        $unregistered = @($Items | Where-Object { $_.Unknown })

        if ($unregistered.Count -gt 0) {
            Write-Host (Get-Message 'AllSkipsUnregistered')
        }

        return @($Items | Where-Object { -not $_.Unknown })
    }

    $expanded = @(
        $Selectors |
            ForEach-Object { $_ -split ',' } |
            Where-Object { $_ } |
            ForEach-Object { $_.Trim() }
    )

    # Selectors supplied on the command line must never fall back to a prompt,
    # because that would block unattended runs.
    $fromArguments = @($Selectors | Where-Object { $null -ne $_ }).Count -gt 0

    if ($fromArguments -and $expanded.Count -eq 0) {
        throw ((Get-Message 'DistributionNotFound') -f ($Selectors -join ','))
    }

    while ($true) {
        if ($expanded.Count -eq 0) {
            $inputValue = Read-Host (Get-Message 'SelectTargets')

            if ($inputValue -match '^(?i:q)$') {
                return @()
            }

            if ($inputValue -match '^(?i:a|all)$') {
                return @(Resolve-Selection -Items $Items -Selectors @() -SelectAll)
            }

            $expanded = @(
                $inputValue -split ',' |
                    ForEach-Object { $_.Trim() } |
                    Where-Object { $_ }
            )
        }

        $selected = @()
        $problem = $null

        foreach ($selector in $expanded) {
            $number = 0

            if ([int]::TryParse($selector, [ref] $number)) {
                if ($number -lt 1 -or $number -gt $Items.Count) {
                    $problem = (Get-Message 'NumberOutOfRange') -f $number
                    break
                }

                $selected += $Items[$number - 1]
                continue
            }

            $nameMatches = @(
                $Items |
                    Where-Object {
                        $_.DisplayName -ieq $selector -or $_.WslName -ieq $selector
                    }
            )

            if ($nameMatches.Count -eq 0) {
                $problem = (Get-Message 'DistributionNotFound') -f $selector
                break
            }

            $selected += $nameMatches
        }

        if ($null -eq $problem) {
            return @($selected | Sort-Object VhdxPath -Unique)
        }

        if ($fromArguments) {
            throw $problem
        }

        Write-Host $problem
        $expanded = @()
    }
}

function Get-VhdxAttachState {
    param(
        [Parameter(Mandatory)]
        [string] $Path
    )

    # Returns $true or $false, or $null when the state cannot be determined.
    try {
        $attached = (Get-DiskImage -ImagePath $Path -ErrorAction Stop).Attached

        if ($null -eq $attached) {
            return $null
        }

        return [bool] $attached
    }
    catch {
        Write-Verbose ('Could not read the VHDX attach state: {0}' -f $Path)
        return $null
    }
}

function Initialize-VirtualDiskApi {
    if ('WslDiskPart.VirtualDisk' -as [type]) {
        return
    }

    [void] (Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

namespace WslDiskPart {
    public static class VirtualDisk {
        [StructLayout(LayoutKind.Sequential)]
        private struct StorageType {
            public uint DeviceId;
            public Guid VendorId;
        }

        private const uint DeviceVhdx = 3;
        private static readonly Guid VendorMicrosoft = new Guid("EC984AEC-A0F9-47E9-901F-71415A66345B");

        // ATTACH_RO | GET_INFO | METAOPS
        private const uint Access = 0x00010000 | 0x00080000 | 0x00200000;

        // READ_ONLY | NO_DRIVE_LETTER. PERMANENT_LIFETIME is left out on
        // purpose, so the attachment ends when the handle is closed.
        private const uint AttachFlags = 0x1 | 0x2;

        [DllImport("virtdisk.dll", CharSet = CharSet.Unicode)]
        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        private static extern uint OpenVirtualDisk(
            ref StorageType storageType, string path, uint access, uint flags,
            IntPtr parameters, out SafeFileHandle handle);

        [DllImport("virtdisk.dll")]
        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        private static extern uint AttachVirtualDisk(
            SafeFileHandle handle, IntPtr securityDescriptor, uint flags,
            uint providerFlags, IntPtr parameters, IntPtr overlapped);

        [DllImport("virtdisk.dll")]
        [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
        private static extern uint CompactVirtualDisk(
            SafeFileHandle handle, uint flags, IntPtr parameters, IntPtr overlapped);

        public static uint Open(string path, out SafeFileHandle handle) {
            StorageType type = new StorageType();
            type.DeviceId = DeviceVhdx;
            type.VendorId = VendorMicrosoft;
            uint result = OpenVirtualDisk(ref type, path, Access, 0, IntPtr.Zero, out handle);

            // The handle value is undefined on failure, so never close it.
            if (result != 0 && handle != null) {
                handle.SetHandleAsInvalid();
            }

            return result;
        }

        public static uint AttachReadOnly(SafeFileHandle handle) {
            return AttachVirtualDisk(handle, IntPtr.Zero, AttachFlags, 0, IntPtr.Zero, IntPtr.Zero);
        }

        public static uint Compact(SafeFileHandle handle) {
            return CompactVirtualDisk(handle, 0, IntPtr.Zero, IntPtr.Zero);
        }
    }
}
'@)
}

function Invoke-VirtualDiskCompact {
    param(
        [Parameter(Mandatory)]
        [string] $VhdxPath
    )

    Initialize-VirtualDiskApi

    # The attachment belongs to this handle. While it is open, no other process
    # can detach the VHDX or attach it again, and closing it (also when this
    # process ends) detaches only this attachment. Never detach by path.
    $handle = $null

    try {
        $stage = 'Open'
        $code = [WslDiskPart.VirtualDisk]::Open($VhdxPath, [ref] $handle)

        if ($code -eq 0) {
            $stage = 'Attach'
            $code = [WslDiskPart.VirtualDisk]::AttachReadOnly($handle)
        }

        if ($code -eq 0) {
            $stage = 'Compact'
            $code = [WslDiskPart.VirtualDisk]::Compact($handle)
        }

        return [pscustomobject] @{
            Stage = $stage
            Code  = [long] $code
        }
    }
    finally {
        if ($null -ne $handle) {
            $handle.Dispose()
        }
    }
}

function Wait-VhdxDetached {
    param(
        [Parameter(Mandatory)]
        [string] $VhdxPath
    )

    # Windows can finish the detach shortly after the handle is closed. Returns
    # the last state seen: $false when detached, $true when still attached, or
    # $null when unknown. $true does not show who holds the attachment.
    $deadline = (Get-Date).AddSeconds($DetachWaitSeconds)

    while ($true) {
        $attached = Get-VhdxAttachState -Path $VhdxPath

        if ($attached -eq $false -or (Get-Date) -ge $deadline) {
            return $attached
        }

        Start-Sleep -Milliseconds 500
    }
}

function Invoke-VhdxCompact {
    param(
        [Parameter(Mandatory)]
        [string] $VhdxPath
    )

    # ERROR_SHARING_VIOLATION and ERROR_LOCK_VIOLATION
    $busyCodes = @(32, 33)

    # Set while a detach is unconfirmed. It must survive retries, so clear it
    # only after the VHDX was seen detached.
    $warning = $null

    for ($attempt = 1; $attempt -le $CompactMaxAttempts; $attempt++) {
        $attachedBefore = Get-VhdxAttachState -Path $VhdxPath

        if ($attachedBefore -eq $true) {
            # Do not touch an attachment that this attempt did not make.
            if ($null -ne $warning) {
                $warning = Get-Message 'StillAttached'
            }

            return [pscustomobject] @{
                Succeeded = $false
                Message   = Get-Message 'AlreadyAttached'
                Warning   = $warning
            }
        }

        if ($attachedBefore -eq $false) {
            $warning = $null
        }

        try {
            $nativeResult = Invoke-VirtualDiskCompact -VhdxPath $VhdxPath
        }
        catch {
            Write-Verbose $_.Exception.Message
            return [pscustomobject] @{
                Succeeded = $false
                Message   = Get-Message 'UnexpectedCompactionFailure'
                Warning   = $warning
            }
        }

        # Only a handle that got past Attach can have attached the VHDX. Report
        # the state separately: it does not change the compaction result.
        if ($nativeResult.Stage -eq 'Compact') {
            $attachedAfter = Wait-VhdxDetached -VhdxPath $VhdxPath
            $warning = $null

            if ($null -eq $attachedAfter) {
                $warning = Get-Message 'AttachStateUnknown'
            }
            elseif ($attachedAfter) {
                $warning = Get-Message 'StillAttached'
            }
        }

        if ($nativeResult.Code -eq 0) {
            return [pscustomobject] @{
                Succeeded = $true
                Message   = Get-Message 'CompactConfirmed'
                Warning   = $warning
            }
        }

        if ($busyCodes -notcontains $nativeResult.Code -or $attempt -eq $CompactMaxAttempts) {
            break
        }

        Write-Host ((Get-Message 'Retry') -f ($attempt + 1), $CompactMaxAttempts)
        Start-Sleep -Seconds $VhdxReleaseWaitSeconds
    }

    # Some virtual disk codes are HRESULT-style values above Int32.MaxValue.
    $errorCode = [BitConverter]::ToInt32([BitConverter]::GetBytes([long] $nativeResult.Code), 0)
    $errorText = (New-Object ComponentModel.Win32Exception($errorCode)).Message

    return [pscustomobject] @{
        Succeeded = $false
        Message   = (Get-Message ('{0}Failed' -f $nativeResult.Stage)) -f $errorText, $nativeResult.Code
        Warning   = $warning
    }
}

if ($MyInvocation.InvocationName -eq '.') { return }

$distroCount = if ($null -eq $Distro) { 0 } else { $Distro.Count }

if (
    ($All -and $distroCount -gt 0) -or
    ($List -and ($All -or $distroCount -gt 0))
) {
    throw (Get-Message 'InvalidParameters')
}

if (
    -not $List -and
    -not $DryRun -and
    -not (Test-Administrator)
) {
    # Reject bad -Distro values here, where the caller can read the error,
    # instead of in the elevated window.
    if ($distroCount -gt 0) {
        $candidates = @(Get-WslDistribution)

        if ($candidates.Count -gt 0) {
            try {
                [void] (Resolve-Selection -Items $candidates -Selectors $Distro)
            }
            catch {
                Show-SkippedDistribution
                Write-Error -Message $_.Exception.Message -ErrorAction Continue
                exit 1
            }
        }
    }

    exit (Start-ElevatedSelf)
}

Write-Host (Get-Message 'Title')
Write-Host (Get-Message 'Subtitle')
Write-Host ''

$items = @(Get-WslDistribution)

Show-SkippedDistribution

if ($items.Count -eq 0) {
    Write-Host (Get-Message 'NoTargets')
    Exit-Script -ExitCode 1
}

Show-Distribution $items

if ($List) {
    exit 0
}

try {
    $selected = @(Resolve-Selection -Items $items -Selectors $Distro -SelectAll:$All)
}
catch {
    Write-Error -Message $_.Exception.Message -ErrorAction Continue
    Exit-Script -ExitCode 1
}

if ($selected.Count -eq 0) {
    Write-Host (Get-Message 'Canceled')
    exit 0
}

Write-Host (Get-Message 'ExecutionTargets')
$selected | ForEach-Object {
    Write-Host ((Get-Message 'ExecutionTargetItem') -f $_.DisplayName, $_.VhdxPath)
}

$targetCount = $selected.Count
$sparse = @($selected | Where-Object { Test-SparseFile -Path $_.VhdxPath })

foreach ($item in $sparse) {
    Write-Warning ((Get-Message 'SparseSkipped') -f $item.DisplayName)

    if (-not $item.Unknown) {
        Write-Host ((Get-Message 'SparseHint') -f $item.WslName)
    }
}

if ($DryRun) {
    Write-Host (Get-Message 'DryRun')
    exit 0
}

if (-not (Test-Administrator)) {
    Write-Error -Message (Get-Message 'AdminRequired') -ErrorAction Continue
    Exit-Script -ExitCode 1
}

$selected = @($selected | Where-Object { $sparse -notcontains $_ })

if ($selected.Count -eq 0) {
    # Nothing can be compacted, so leave WSL running.
    Write-Error -Message ((Get-Message 'SummaryFailed') -f $targetCount, $sparse.Count) -ErrorAction Continue
    Exit-Script -ExitCode 1
}

Write-Host ''
Write-Host (Get-Message 'StopWarning')

if (-not $Yes) {
    $answer = Read-Host (Get-Message 'RunPrompt')

    if ($answer -notmatch '^(?i:y|yes)$') {
        Write-Host (Get-Message 'Canceled')
        exit 0
    }
}

Write-Host (Get-Message 'ShuttingDown')
$shutdownOutput = (& (Get-SystemExecutablePath 'wsl.exe') --shutdown 2>&1 | Out-String).Trim()

if ($LASTEXITCODE -ne 0) {
    if (-not [string]::IsNullOrWhiteSpace($shutdownOutput)) {
        Write-Error -Message $shutdownOutput -ErrorAction Continue
    }
    Write-Error -Message ((Get-Message 'ShutdownFailed') -f $LASTEXITCODE) -ErrorAction Continue

    Exit-Script -ExitCode 1
}

Write-Host ((Get-Message 'ShutdownCompleted') -f $VhdxReleaseWaitSeconds)
Start-Sleep -Seconds $VhdxReleaseWaitSeconds

$failed = $sparse.Count

foreach ($item in $selected) {
    Write-Host ('[{0}] {1}' -f $item.DisplayName, (Get-Message 'Compressing'))

    $vhdxLease = $null
    try {
        if ([string]::IsNullOrWhiteSpace($item.FileIdentity)) {
            throw 'The target file identity could not be established during discovery.'
        }
        $vhdxLease = Open-VhdxLease -Path $item.VhdxPath -ExpectedIdentity $item.FileIdentity
        $before = $vhdxLease.Length
    }
    catch {
        $failed++
        Write-Error -Message (Get-Message 'BeforeReadFailed') -ErrorAction Continue
        continue
    }

    try {
        $result = Invoke-VhdxCompact -VhdxPath $item.VhdxPath
    }
    catch {
        $result = [pscustomobject] @{
            Succeeded = $false
            Message   = Get-Message 'UnexpectedCompactionFailure'
            Warning   = $null
        }
    }
    finally {
        if ($null -ne $vhdxLease) { $vhdxLease.Stream.Dispose() }
    }

    if (-not [string]::IsNullOrWhiteSpace($result.Warning)) {
        Write-Warning $result.Warning
    }

    if (-not $result.Succeeded) {
        $failed++
        Write-Error -Message ((Get-Message 'Failed') -f $result.Message) -ErrorAction Continue
        Write-Error -Message (Get-Message 'NativeDetails') -ErrorAction Continue

        continue
    }

    try {
        $afterLease = Open-VhdxLease -Path $item.VhdxPath -ExpectedIdentity $item.FileIdentity
        try { $after = $afterLease.Length }
        finally { $afterLease.Stream.Dispose() }
    }
    catch {
        $failed++
        Write-Error -Message (Get-Message 'AfterReadFailed') -ErrorAction Continue
        continue
    }

    if (-not [string]::IsNullOrWhiteSpace($result.Message)) {
        Write-Host ((Get-Message 'Verified') -f $result.Message)
    }

    Write-Host (Get-Message 'Completed')
    Write-Host ((Get-Message 'SizeChange') -f (Format-Byte $before), (Format-Byte $after))
}

if ($failed -gt 0) {
    Write-Error -Message ((Get-Message 'SummaryFailed') -f $targetCount, $failed) -ErrorAction Continue
    Exit-Script -ExitCode 1
}

Write-Host (Get-Message 'AllSucceeded')
Exit-Script -ExitCode 0
