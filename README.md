# WSL VHDX Compactor / WSL VHDX コンパクター

[English](#english) · [日本語](#日本語)

## English

### Overview

WSL VHDX Compactor is a PowerShell utility for compacting WSL 2 virtual hard disk files (`ext4.vhdx`) with the Windows Virtual Disk API, the documented interface to the same compaction that DiskPart offers. It does not run DiskPart itself.

The utility detects available WSL 2 VHDX files, lets you choose one or more targets, shuts down WSL, compacts the files, and reports the result that Windows returns.

> **Warning:** The utility stops all WSL distributions and modifies VHDX files. Back up important environments before running it.

### Requirements

- Windows with WSL 2 installed.
- PowerShell 5.1 or later.
- Administrator privileges for compaction. The utility requests elevation through UAC when needed.

`-List` and `-DryRun` only inspect and display targets. They do not shut down WSL or modify VHDX files.

### Quick start

Open PowerShell in the project directory and run:

```powershell
.\wsl-diskpart.cmd
```

The wrapper automatically uses `pwsh.exe` when it is available and otherwise uses Windows PowerShell.

To run the PowerShell script directly, use a process-scoped execution-policy override if your current policy blocks scripts:

```powershell
Set-ExecutionPolicy -Scope Process Bypass
.\wsl-diskpart.ps1
```

The utility displays the detected targets and then asks you to select the targets to process. It asks for confirmation before shutting down WSL. When administrator privileges are required, Windows displays a UAC prompt.

### Select targets

When no target option is supplied, select targets interactively at the prompt:

- Enter a number such as `1`.
- Enter multiple numbers separated by commas, such as `1,3`.
- Enter a Windows Terminal display name or a WSL distribution name, such as `Ubuntu-26.04`.
- Enter `A` to select all registered targets.
- Enter `Q` to cancel.

Registered WSL 2 VHDX files are shown with their distribution information. Additional local `ext4.vhdx` files that are not registered with WSL may also be shown as `Unregistered VHDX`.

`-All` and interactive `A` select registered targets only. Select an unregistered VHDX explicitly by its number or displayed name if you are certain that it is the intended file. Only local, regular `.vhdx` files are eligible.

### Command-line options

Use one target selector: interactive selection, `-Distro`, or `-All`. Do not combine `-List`, `-Distro`, and `-All`.

| Option | Description |
| --- | --- |
| *(none)* | Display targets and select them interactively. |
| `-List` | Display detected targets and exit without changing anything. |
| `-Distro <target>` | Process the specified distribution name or target number. Use commas for multiple targets, for example `-Distro 1,3`. An unknown name or number ends the run with exit code 1. |
| `-All` | Process all registered targets. Unregistered VHDX files are excluded. |
| `-DryRun` | Display the selected targets without shutting down WSL or changing any files. |
| `-Yes` | Skip the final confirmation prompt. WSL is still shut down when processing starts. The elevated window also closes without waiting for Enter. |

Examples:

```powershell
# Display detected targets only
.\wsl-diskpart.ps1 -List

# Process one distribution by name
.\wsl-diskpart.ps1 -Distro Ubuntu-26.04

# Process targets 1 and 3
.\wsl-diskpart.ps1 -Distro 1,3

# Preview all registered targets
.\wsl-diskpart.ps1 -All -DryRun

# Process all registered targets without the final prompt
.\wsl-diskpart.ps1 -All -Yes
```

### What happens during processing

During processing, the utility:

1. Stops all WSL distributions once with `wsl.exe --shutdown`.
2. Waits for WSL to release the VHDX.
3. For each selected target, attaches the VHDX as read-only. While the utility holds the attachment, other programs cannot detach it.
4. Compacts the VHDX.
5. Closes its own handle, which detaches the VHDX. This also happens when compaction fails or the utility ends unexpectedly. If the VHDX cannot be confirmed as detached within 10 seconds, the utility shows a warning. The warning does not change the compaction result or the exit code.
6. Reports the VHDX size before and after processing.

If a VHDX is temporarily in use, the utility waits and retries the operation up to three times.

### Notes and troubleshooting

- `wsl.exe --shutdown` stops every running WSL distribution, not only the selected one.
- Close applications that can use or restart WSL, including Docker Desktop, Windows Terminal WSL tabs, IDE integrations, and file-management tools that have the VHDX open.
- VHDX files are modified during compaction. Keep a backup of important environments.
- A successful compaction does not guarantee a smaller file. The size may remain unchanged when the guest filesystem has not released unused blocks or there is little reclaimable space.
- If the file size does not decrease, remove unnecessary data inside the distribution and, when supported by the guest filesystem, run `sudo fstrim -av` before trying again.
- Windows cannot compact a sparse VHDX. The utility skips it and counts it as failed. Run `wsl --manage <distro> --set-sparse false` first if you want to compact it.
- If `wsl.exe --list --verbose` cannot be read, the state is shown as unknown. Registered distributions are read from the registry of the current Windows user, so run the utility as the user that owns the distribution. If you approve UAC with a different administrator account, that user's distributions are not detected.
- A registered WSL 2 distribution is left out of the list, with a warning, when its VHDX cannot be found or read, or when its path contains a junction or symbolic link. `-All` does not process it.
- If the VHDX is already attached to Windows, the utility leaves it attached and reports a failure. The utility never detaches an attachment that it did not make. Detach it, for example in Disk Management, and try again.
- If processing fails, review the displayed error and the `Microsoft-Windows-VHDMP-Operational` event log, then close remaining WSL clients and retry.

### License

This project is licensed under the Apache License, Version 2.0. You may use, modify, and redistribute it, including forked versions, provided that you comply with the license. Redistributed source or binary packages must include a copy of [LICENSE](LICENSE) and preserve the attribution in [NOTICE](NOTICE). Modified files must be clearly marked as changed. When redistributing a fork or modified version, keep the original project URL in the attribution notice and add your own project or author information alongside it.

---

## 日本語

### 概要

WSL VHDX コンパクターは、Windowsの仮想ディスクAPIを使用してWSL 2の仮想ハードディスクファイル（`ext4.vhdx`）を圧縮するPowerShellユーティリティです。DiskPartと同じ種類の圧縮を行いますが、DiskPart自体は実行しません。

利用可能なWSL 2のVHDXファイルを検出し、処理する対象を1つ以上選択すると、WSLを停止して圧縮し、Windowsが返した結果を表示します。

> **警告:** このユーティリティは、すべてのWSLディストロを停止し、VHDXファイルを変更します。実行前に重要な環境をバックアップしてください。

### 必要条件

- WSL 2がインストールされたWindows。
- PowerShell 5.1以降。
- 圧縮処理に必要な管理者権限。必要な場合はUACを通じて昇格を要求します。

`-List`と`-DryRun`は対象の確認と表示だけを行います。WSLの停止やVHDXファイルの変更は行いません。

### はじめに

PowerShellでプロジェクトフォルダに移動し、次を実行します。

```powershell
.\wsl-diskpart.cmd
```

このラッパーは、`pwsh.exe`が利用可能な場合はそれを使用し、利用できない場合はWindows PowerShellを使用します。

PowerShellの実行ポリシーによってスクリプトの実行がブロックされる場合は、プロセス単位で実行ポリシーを変更して、PowerShellスクリプトを直接実行できます。

```powershell
Set-ExecutionPolicy -Scope Process Bypass
.\wsl-diskpart.ps1
```

ユーティリティは検出した対象を表示し、処理する対象を選択するよう求めます。WSLを停止する前に確認を求めます。管理者権限が必要な場合は、WindowsがUACの確認画面を表示します。

### 対象の選択

対象オプションを指定しない場合は、プロンプトで対話的に対象を選択します。

- `1`のように番号を入力する。
- `1,3`のようにカンマで区切って複数の番号を入力する。
- `Ubuntu-26.04`のように、Windows Terminalの表示名またはWSLディストロ名を入力する。
- `A`を入力して、登録済みの対象をすべて選択する。
- `Q`を入力してキャンセルする。

登録済みのWSL 2 VHDXファイルは、ディストロ情報とともに表示されます。WSLに登録されていないローカルの`ext4.vhdx`ファイルが、`Unregistered VHDX`として表示される場合もあります。

`-All`と対話選択の`A`では、登録済みの対象だけを選択します。未登録VHDXを処理する場合は、意図したファイルであることを確認したうえで、番号または表示名で明示的に選択してください。対象になるのは、ローカルにある通常の`.vhdx`ファイルだけです。

### コマンドラインオプション

対象の指定方法は、対話選択、`-Distro`、`-All`のいずれか1つを使用します。`-List`、`-Distro`、`-All`は同時に指定できません。

| オプション | 説明 |
| --- | --- |
| （なし） | 対象を表示し、対話的に選択する。 |
| `-List` | 検出した対象を表示して終了する。変更は行わない。 |
| `-Distro <target>` | 指定したディストロ名または対象番号を処理する。複数の場合は`-Distro 1,3`のようにカンマで区切る。存在しない名前や番号を指定すると、終了コード1で終了する。 |
| `-All` | 登録済みの対象をすべて処理する。未登録VHDXは除外する。 |
| `-DryRun` | WSLを停止したりファイルを変更したりせず、選択した対象だけを表示する。 |
| `-Yes` | 最終確認を省略する。処理を開始するとWSLは停止する。管理者ウィンドウもEnterキーを待たずに閉じる。 |

使用例:

```powershell
# 検出した対象だけを表示
.\wsl-diskpart.ps1 -List

# 名前で1つのディストロを処理
.\wsl-diskpart.ps1 -Distro Ubuntu-26.04

# 1番と3番の対象を処理
.\wsl-diskpart.ps1 -Distro 1,3

# 登録済みの全対象を事前確認
.\wsl-diskpart.ps1 -All -DryRun

# 最終確認なしで登録済みの全対象を処理
.\wsl-diskpart.ps1 -All -Yes
```

### 処理の流れ

処理中、ユーティリティは次の処理を行います。

1. `wsl.exe --shutdown`を1回実行して、すべてのWSLディストロを停止する。
2. WSLがVHDXを解放するまで待機する。
3. 選択した対象ごとに、VHDXを読み取り専用としてアタッチする。このツールが接続を保持している間、ほかのプログラムは切り離せない。
4. VHDXを圧縮する。
5. 自分のハンドルを閉じて、VHDXをデタッチする。圧縮に失敗した場合や、ツールが途中で終了した場合も同じ。10秒以内に切り離しを確認できなければ警告を表示するが、圧縮の成否と終了コードは変えない。
6. 処理前後のVHDXサイズを表示する。

VHDXが一時的に使用中の場合は、解放を待って最大3回まで処理を再試行します。

### 注意事項とトラブルシューティング

- `wsl.exe --shutdown`は、選択したディストロだけでなく、実行中のすべてのWSLディストロを停止します。
- Docker Desktop、Windows TerminalのWSLタブ、IDEのWSL連携、VHDXを開いているファイル管理ツールなど、WSLを使用または再起動する可能性があるアプリを終了してください。
- 圧縮処理中にVHDXファイルが変更されるため、重要な環境のバックアップを保管してください。
- 圧縮が成功しても、ファイルサイズが小さくなるとは限りません。ゲストファイルシステムが未使用ブロックを解放していない場合や、回収できる領域が少ない場合は、サイズが変わらないことがあります。
- ファイルサイズが小さくならない場合は、ディストロ内で不要なデータを削除し、ゲストファイルシステムが対応していれば、再実行前に`sudo fstrim -av`を実行してください。
- スパースファイルのVHDXは圧縮できません。該当する対象はスキップし、失敗として数えます。圧縮する場合は、先に`wsl --manage <distro> --set-sparse false`を実行してください。
- `wsl.exe --list --verbose`を読み取れない場合は、状態が不明と表示されます。登録済みのディストロは現在のWindowsユーザーのレジストリから読み取るため、ディストロを所有するユーザーで実行してください。UACで別の管理者アカウントを使って昇格すると、元のユーザーのディストロは検出されません。
- 登録済みのWSL 2ディストロでも、VHDXが見つからない場合や読み取れない場合、パスにジャンクションやシンボリックリンクを含む場合は、警告を表示して一覧から除外します。`-All`でも処理しません。
- VHDXがすでにWindowsに接続されている場合は、接続したままにして失敗として報告します。このツールが、自分で接続したもの以外を切り離すことはありません。「ディスクの管理」などで切断してから再実行してください。
- 処理に失敗した場合は、表示されたエラーと`Microsoft-Windows-VHDMP-Operational`イベントログを確認し、残っているWSLクライアントを終了してから再実行してください。

### ライセンス

このプロジェクトは Apache License 2.0 で提供します。ライセンスに従う限り、利用、改変、再配布（forkした版を含む）ができます。再配布するソースまたはバイナリには[LICENSE](LICENSE)のコピーを含め、[NOTICE](NOTICE)の帰属表示を保持してください。変更したファイルには、変更したことが分かる表示を付けてください。fork版や改変版を再配布する場合は、帰属表示に元プロジェクトのURLを残し、その横に自分のプロジェクト名や作者情報を追加してください。
