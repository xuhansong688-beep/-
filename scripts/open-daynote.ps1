param([switch]$InstallShortcut)

$ErrorActionPreference = 'Stop'
$project = Split-Path -Parent $PSScriptRoot
$state = Join-Path $project '.local-tools\daynote-local'
$application = Join-Path $project 'app\build\windows\x64\runner\Release\daynote.exe'
$powershell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$scriptOptions = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File'

if ($InstallShortcut) {
    if (-not (Test-Path -LiteralPath $application -PathType Leaf)) {
        throw 'Daynote.exe was not found. Build the Windows release first.'
    }
    $desktop = [Environment]::GetFolderPath('DesktopDirectory')
    $linkPath = Join-Path $desktop '打开 Daynote.lnk'
    $shell = New-Object -ComObject WScript.Shell
    $shortcut = $shell.CreateShortcut($linkPath)
    if ((Test-Path -LiteralPath $linkPath) -and $shortcut.Arguments -notlike '*open-daynote.ps1*') {
        throw "A different shortcut already uses this name: $linkPath"
    }
    $shortcut.TargetPath = $powershell
    $shortcut.Arguments = "$scriptOptions `"$PSCommandPath`""
    $shortcut.WorkingDirectory = $project
    $shortcut.IconLocation = "$application,0"
    $shortcut.Description = '启动 Daynote 的本机服务并打开应用'
    $shortcut.WindowStyle = 7
    $shortcut.Save()
    Write-Output $linkPath
    return
}

Add-Type -AssemblyName System.Windows.Forms, System.Net.Http

function Request-DaynotePassword {
    $dialog = New-Object System.Windows.Forms.Form
    try {
        $dialog.Text = '打开 Daynote'
        $dialog.ClientSize = [System.Drawing.Size]::new(430, 205)
        $dialog.StartPosition = 'CenterScreen'
        $dialog.FormBorderStyle = 'FixedDialog'
        $dialog.MaximizeBox = $false
        $dialog.MinimizeBox = $false
        $dialog.TopMost = $true
        $dialog.Font = [System.Drawing.SystemFonts]::MessageBoxFont

        $label = New-Object System.Windows.Forms.Label
        $label.SetBounds(18, 16, 395, 44)
        $label.Text = "首次启动需要设置后台登录验证。`n请输入你平时登录 Daynote 用的密码。"
        $field = New-Object System.Windows.Forms.TextBox
        $field.SetBounds(18, 62, 395, 26)
        $field.UseSystemPasswordChar = $true
        $field.MaxLength = 1024
        $confirmLabel = New-Object System.Windows.Forms.Label
        $confirmLabel.SetBounds(18, 97, 395, 20)
        $confirmLabel.Text = '再输入一次密码以确认'
        $confirm = New-Object System.Windows.Forms.TextBox
        $confirm.SetBounds(18, 120, 395, 26)
        $confirm.UseSystemPasswordChar = $true
        $confirm.MaxLength = 1024
        $start = New-Object System.Windows.Forms.Button
        $start.Text = '保存并打开'
        $start.SetBounds(218, 162, 98, 29)
        $start.DialogResult = 'OK'
        $start.Enabled = $false
        $cancel = New-Object System.Windows.Forms.Button
        $cancel.Text = '取消'
        $cancel.SetBounds(325, 162, 88, 29)
        $cancel.DialogResult = 'Cancel'
        $dialog.AcceptButton = $start
        $dialog.CancelButton = $cancel
        $dialog.Controls.AddRange(@($label, $field, $confirmLabel, $confirm, $start, $cancel))
        $updateStart = { $start.Enabled = $field.TextLength -gt 0 -and $field.Text -ceq $confirm.Text }.GetNewClosure()
        $field.Add_TextChanged($updateStart)
        $confirm.Add_TextChanged($updateStart)
        $dialog.ActiveControl = $field

        if ($dialog.ShowDialog() -eq 'OK') { return $field.Text }
    } finally {
        $dialog.Dispose()
    }
}

function Get-DaynoteServiceStatus {
    param([System.Net.Http.HttpClient]$Client)

    try {
        $response = $Client.GetAsync('http://127.0.0.1:8000/v1/review-settings').GetAwaiter().GetResult()
    } catch {
        return 'Unavailable'
    }
    try {
        if ([int]$response.StatusCode -eq 401) {
            $body = $response.Content.ReadAsStringAsync().GetAwaiter().GetResult()
            if (($body | ConvertFrom-Json -ErrorAction SilentlyContinue).detail -eq 'Sign in to continue') {
                return 'Ready'
            }
        }
        return 'InUse'
    } finally {
        $response.Dispose()
    }
}

function Open-DaynoteWindow {
    $open = Get-Process -Name daynote -ErrorAction SilentlyContinue |
        Where-Object { $_.Path -eq $application } | Select-Object -First 1
    if ($open) {
        $shell = New-Object -ComObject WScript.Shell
        [void]$shell.AppActivate($open.Id)
    } else {
        Start-Process -FilePath $application -WindowStyle Normal -WorkingDirectory (Split-Path -Parent $application)
    }
}

$mutex = [System.Threading.Mutex]::new($false, 'Local\DaynoteDesktopLauncher')
$ownsMutex = $false
$client = $null
try {
    try { $ownsMutex = $mutex.WaitOne(0) } catch [System.Threading.AbandonedMutexException] { $ownsMutex = $true }
    if (-not $ownsMutex) { return }
    if (-not (Test-Path -LiteralPath $application -PathType Leaf)) {
        throw '找不到 Daynote.exe，请先构建 Windows 版。'
    }

    $handler = [System.Net.Http.HttpClientHandler]::new()
    $handler.UseProxy = $false
    $handler.AllowAutoRedirect = $false
    $client = [System.Net.Http.HttpClient]::new($handler)
    $client.Timeout = [TimeSpan]::FromSeconds(2)
    $status = Get-DaynoteServiceStatus $client
    if ($status -eq 'InUse') { throw '端口 8000 已被其他服务使用，Daynote 无法启动。' }
    if ($status -eq 'Ready') {
        Open-DaynoteWindow
        return
    }

    $backend = Join-Path $state 'start-daynote.ps1'
    $python = Join-Path $project '.local-tools\python\Scripts\python.exe'
    if (-not ((Test-Path -LiteralPath $backend -PathType Leaf) -and (Test-Path -LiteralPath $python -PathType Leaf))) {
        throw '找不到 Daynote 的本机数据库或后端启动环境。'
    }
    $deepSeekKey = Join-Path $state 'deepseek-api-key.dpapi'
    if ($env:DEEPSEEK_API_KEY -or (Test-Path -LiteralPath $deepSeekKey -PathType Leaf)) {
        $backend = Join-Path $PSScriptRoot 'start-deepseek.ps1'
    }

    $hashFile = Join-Path $state 'desktop-password-hash.dpapi'
    $previousHash = $env:JOURNAL_PASSWORD_HASH
    $hash = $previousHash
    $saveHash = $false
    if (-not $hash -and (Test-Path -LiteralPath $hashFile -PathType Leaf)) {
        $encrypted = (Get-Content -LiteralPath $hashFile -Raw).Trim() | ConvertTo-SecureString
        $hash = [System.Net.NetworkCredential]::new('', $encrypted).Password
    }
    if (-not $hash) {
        $password = Request-DaynotePassword
        if (-not $password) { return }
        try {
            $encoded = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($password))
            $hash = $encoded | & $python -c 'from argon2 import PasswordHasher; from base64 import b64decode; print(PasswordHasher().hash(b64decode(input())))'
            if ($LASTEXITCODE -ne 0 -or $hash -notmatch '^\$argon2id\$') {
                throw '无法配置 Daynote 登录，请重试。'
            }
            $saveHash = $true
        } finally {
            Remove-Variable -Name password, encoded -ErrorAction SilentlyContinue
        }
    }

    $outLog = Join-Path $state 'desktop-backend.log'
    $errorLog = Join-Path $state 'desktop-backend.err.log'
    try {
        $env:JOURNAL_PASSWORD_HASH = $hash
        $service = Start-Process -FilePath $powershell -WindowStyle Hidden -WorkingDirectory $project `
            -ArgumentList "$scriptOptions `"$backend`"" -RedirectStandardOutput $outLog `
            -RedirectStandardError $errorLog -PassThru
    } finally {
        $env:JOURNAL_PASSWORD_HASH = $previousHash
    }

    $timer = [System.Diagnostics.Stopwatch]::StartNew()
    while ($timer.Elapsed.TotalSeconds -lt 45) {
        $status = Get-DaynoteServiceStatus $client
        if ($status -eq 'Ready') {
            if ($saveHash) {
                $secureHash = ConvertTo-SecureString -String $hash -AsPlainText -Force
                $secureHash | ConvertFrom-SecureString | Set-Content -LiteralPath $hashFile -Encoding ascii
            }
            Open-DaynoteWindow
            return
        }
        if ($status -eq 'InUse' -or $service.HasExited) { break }
        Start-Sleep -Milliseconds 500
    }
    throw "Daynote 后台未能启动。可查看启动日志：`n$errorLog"
} catch {
    [void][System.Windows.Forms.MessageBox]::Show($_.Exception.Message, '打开 Daynote', 'OK', 'Error')
} finally {
    if ($client) { $client.Dispose() }
    if ($ownsMutex) { $mutex.ReleaseMutex() }
    $mutex.Dispose()
}
