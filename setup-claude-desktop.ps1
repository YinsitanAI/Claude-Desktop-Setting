<#
setup-claude-desktop.ps1  (第 3.1.3 版，2026-12-13，对应新版 Configure third-party inference 界面)
Claude Desktop（第三方推理 / Gateway）一键推荐设置：让官方 API 的第三方中转获得与官方一致的体验

运行步骤（终端中按 [1/8] … [8/8] 分节显示，最后给出结果汇总）：
  [1/8] 读取配置与运行环境：当前生效的配置文件、Desktop 版本、管理员权限、组策略托管配置
  [2/8] 连接中转与鉴权：自动判断 Bearer / x-api-key；配置里的 Key 已加密保存时直接请你输入
  [3/8] 测试模型：逐个测试可用性与响应时间
  [4/8] 测试中转能力：服务端 Auto 审查、内置安全检查模型、工具按需加载、服务端联网搜索
  [5/8] 测试网络：api.anthropic.com（Code 中 WebFetch 的域名检查）、downloads.claude.ai（Cowork）
  [6/8] 生成模型列表：去重、最新 Sonnet 为默认、指定 Haiku 档、加入分类器模型
  [7/8] 对比现有配置：只列出需要修改的项；限制性设置给出提示（-ResetRestrictions 可清除）
  [8/8] 写入配置：有修改时 关闭 Desktop -> 备份 -> 写入并校验 -> 等旧进程完全退出后重新打开；
        没有修改时不关闭、不重启 Claude Desktop

用法：
  推荐：在同目录的 ClaudeSetup.ps1 菜单里选第 3 项（自动定位配置目录，可复用菜单里已输入的 Key）。
  也可以：双击同目录的 run-setup.cmd。它用 -ExecutionPolicy Bypass 启动本脚本，结束后窗口一定保留；
        即使 PowerShell 无法载入本脚本（执行策略被组策略锁定、文件编码损坏等），报错也会留在窗口里。
        预览：在命令行运行 run-setup.cmd -DryRun；其他参数同样可以跟在后面。
  也可以在脚本所在文件夹打开 PowerShell 运行：
  预览（会做网络测试，但不修改任何文件）：
    powershell -ExecutionPolicy Bypass -File .\setup-claude-desktop.ps1 -DryRun
  正式执行：
    powershell -ExecutionPolicy Bypass -File .\setup-claude-desktop.ps1

常用可选参数：
  -ApiKey <Key>               测试用的 Key（也可设环境变量 GATEWAY_API_KEY），只用于测试，不会写入文件
  -WebSearchProvider tavily -WebSearchKey tvly-xxx
                              中转不支持服务端搜索时，配置内置搜索（可选 brave / tavily / exa）
  -ServerAutoModeChecks auto|on|off|keep
                              服务端 Auto 模式审查。默认 auto：按实测决定；keep：不修改
  -ToolSearch auto|on|off|keep
                              工具按需加载。默认 auto：按实测决定（中转报错时关闭）
  -WebFetchCheck auto|keep|skip
                              Code 中网页抓取前的域名检查。默认 auto：api.anthropic.com 访问不了就跳过
  -ClassifierModel <ID>       优先使用的 Auto 模式分类器模型（仍会实测）
  -Models a,b,c               /v1/models 不可用或想自定候选时，手动指定要测试的模型 ID
  -DefaultModel <ID>          指定默认模型（默认：最新的 Sonnet）
  -HaikuModel <ID>            指定承担 Haiku 档（标题、摘要等后台小任务）的模型
  -KeepAllModels              不精简模型列表（默认去掉带日期、带前后缀的重复别名）
  -SkipModels                 不修改模型列表
  -OnlyThirdParty             Deployment mode 设为只用第三方配置（隐藏 Claude.ai 登录选项）
  -EnableProjectCoordinator   开启 Project coordinator（新功能，第三方模式下是否可用以实测为准）
  -ResetRestrictions          清除会限制功能的设置（文件夹限制、工具确认策略、本机 Code 禁用等）
  -NoEnvGuard                 不添加"禁止读取 .env 文件"规则
  -Instructions "文本"        自定义组织指令（传空字符串 "" 表示不修改）
  -ExtraJson '{"键":值}'      额外写入的配置键（用于脚本还不认识的新选项）
  -ShowAll                    在第 7 步列出所有已是推荐值的设置及其取值
  -Offline                    不做任何网络测试（同时不修改模型列表和需要实测的项）
  -BaseUrl                    不从配置读取，手动指定网关地址
  -Force                      跳过确认提示（托管配置警告、强制关闭 Claude Desktop 等）
  -NoRestart                  写入后不自动打开 Claude Desktop
  -NoPause                    结束时不显示"按回车键关闭窗口"
  -ConfigDir <路径>           配置目录。默认 %LOCALAPPDATA%\Claude-3p\configLibrary，不存在时自动尝试 MSIX 包内等其他已知位置

窗口行为：脚本内部不调用 exit，任何情况下都不会关闭你已打开的终端。
  在独立窗口中运行（右键"使用 PowerShell 运行"、Win+R、快捷方式等）时，结束前停在"按回车键关闭窗口"；
  在已打开的 PowerShell / cmd 里运行时不暂停。Claude Desktop 由资源管理器重新打开，它的运行日志不会打印到本窗口。

注意：本文件必须以"UTF-8 带 BOM"保存，且文件开头只能有一个 BOM。没有 BOM 时 Windows PowerShell 5.1 会把中文读成乱码；
      有两个 BOM 时第二个会被当成脚本内容，param 不再是第一条语句，整个脚本无法解析、窗口一闪而过。
#>
[CmdletBinding()]
param(
    [switch]$DryRun,
    [switch]$NoRestart,
    [switch]$Offline,
    [switch]$SkipModels,
    [switch]$KeepAllModels,
    [string[]]$Models = @(),
    [string]$DefaultModel,
    [string]$HaikuModel,
    [string]$ClassifierModel,
    [ValidateSet('auto', 'on', 'off', 'keep')][string]$ServerAutoModeChecks = 'auto',
    [ValidateSet('auto', 'on', 'off', 'keep')][string]$ToolSearch = 'auto',
    [ValidateSet('auto', 'keep', 'skip')][string]$WebFetchCheck = 'auto',
    [string]$WebSearchProvider = '',
    [string]$WebSearchKey = '',
    [string]$Instructions = '默认使用简体中文回答；代码注释使用中文。',
    [switch]$NoEnvGuard,
    [switch]$OnlyThirdParty,
    [switch]$EnableProjectCoordinator,
    [switch]$ResetRestrictions,
    [string]$ExtraJson = '',
    [switch]$ShowAll,
    [string]$BaseUrl,
    [string]$ApiKey,
    [switch]$Force,
    [switch]$NoPause,
    [string]$ConfigDir = (Join-Path $env:LOCALAPPDATA 'Claude-3p\configLibrary')
)

$ErrorActionPreference = 'Stop'
$ScriptVersion = '3.1.3 (2026-12-13)'
try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    [Net.ServicePointManager]::Expect100Continue = $false
} catch { }
# Windows PowerShell 5.1 在某些环境下会把数组序列化成 {"value":[...],"Count":n}，去掉这个类型扩展
if ($PSVersionTable.PSVersion.Major -lt 6) {
    try { Remove-TypeData -TypeName System.Array -ErrorAction SilentlyContinue } catch { }
}

# ------------------------------------------------------------------ 常量（与官方文档一致）
$BetaContext1m     = 'context-1m-2025-08-07'
$BetaToolSearch    = 'tool-search-tool-2025-10-19'      # Desktop 在网关上做工具按需加载时发送
$BetaSafeguards    = 'dangerous-tool-use-2026-09-03'    # 服务端 Auto 模式审查
$WebSearchType     = 'web_search_20250305'              # Desktop 使用的服务端搜索工具版本
$ClassifierDefault = 'claude-sonnet-5'                  # 内置安全检查的默认模型
$ClassifierIgnored = @('claude-opus-5', 'claude-sonnet-5-5', 'claude-opus-5-5')   # 官方：这些 ID 会被忽略
$AllowedTiers      = @('sonnet', 'opus', 'haiku', 'fable', 'mythos')
$FamilyOrder       = @{ mythos = 0; fable = 1; opus = 2; sonnet = 3; haiku = 4 }
$FamilyNames       = [ordered]@{ mythos = 'Mythos'; fable = 'Fable'; opus = 'Opus'; sonnet = 'Sonnet'; haiku = 'Haiku' }
$FallbackModels    = @('claude-opus-5-5', 'claude-sonnet-5-5', 'claude-haiku-5-5', 'claude-fable-5-2',
                       'claude-opus-5', 'claude-sonnet-5', 'claude-opus-4-8', 'claude-sonnet-4-6', 'claude-haiku-4-5')
# 只设置这些键的托管配置不会让本地配置失效（官方称 app-behavior keys）
$AppBehaviorKeys   = @('disableAutoUpdates', 'autoUpdaterEnforcementHours', 'installedUpdateEnforcementEnabled',
                       'installedUpdateEnforcementHours', 'updateViaUpdatesHost', 'releaseChannel',
                       'relaunchEnforcementHours', 'configRecheckIntervalMinutes', 'egressProxyUrl', 'egressProxyPacUrl')

$WebSearchProvider = $WebSearchProvider.Trim().ToLowerInvariant()
if ($Offline) { $SkipModels = $true }
# 默认配置目录不存在时（例如较早的 Windows 上，MSIX 版把它放在包的 LocalCache 里），依次尝试其他已知位置
if (-not $PSBoundParameters.ContainsKey('ConfigDir') -and -not (Test-Path -LiteralPath $ConfigDir)) {
    $pkgCache = Join-Path $env:LOCALAPPDATA 'Packages\Claude_pzs8sxrjxfjjc\LocalCache'
    foreach ($alt in @((Join-Path $pkgCache 'Local\Claude-3p\configLibrary'),
                       (Join-Path $env:APPDATA 'Claude-3p\configLibrary'),
                       (Join-Path $pkgCache 'Roaming\Claude-3p\configLibrary'))) {
        if (Test-Path -LiteralPath $alt) { $ConfigDir = $alt; break }
    }
}
# 脚本的结束状态：不直接 exit，由最外层 try/catch/finally 统一收尾（见文件末尾）
$script:ExitCode = 0
$script:StopRequested = $false

# ================================================================== 终端输出
$script:UiWidth = 80
try {
    $w = $Host.UI.RawUI.WindowSize.Width
    if ($w -ge 60) { $script:UiWidth = [Math]::Min($w - 1, 100) }
} catch { }
$script:StepTotal = 8
$script:TestResults = New-Object System.Collections.Generic.List[object]
$script:Notes = New-Object System.Collections.Generic.List[string]

# 终端显示宽度：中文、全角标点占 2 列，其余占 1 列（用来对齐中英文混排的列）
function Get-TextWidth([string]$Text) {
    $n = 0
    foreach ($ch in ([string]$Text).ToCharArray()) {
        $c = [int]$ch
        if (($c -ge 0x1100 -and $c -le 0x115F) -or ($c -ge 0x2E80 -and $c -le 0xA4CF) -or
            ($c -ge 0xAC00 -and $c -le 0xD7A3) -or ($c -ge 0xF900 -and $c -le 0xFAFF) -or
            ($c -ge 0xFE30 -and $c -le 0xFE4F) -or ($c -ge 0xFF00 -and $c -le 0xFF60) -or
            ($c -ge 0xFFE0 -and $c -le 0xFFE6)) { $n += 2 } else { $n += 1 }
    }
    return $n
}

function Pad([string]$Text, [int]$Width) {
    $tw = Get-TextWidth $Text
    if ($tw -ge $Width) { return ($Text + ' ') }
    return ($Text + (' ' * ($Width - $tw)))
}

function Write-Banner([string]$Mode) {
    $line = '=' * $script:UiWidth
    Write-Host ''
    Write-Host $line -ForegroundColor Cyan
    Write-Host '  Claude Desktop 第三方中转一键设置' -ForegroundColor White -NoNewline
    Write-Host ('    v' + $ScriptVersion) -ForegroundColor DarkGray
    Write-Host '  实测中转能力，按结果写入与官方一致的推荐设置' -ForegroundColor Gray
    Write-Host ('  运行模式：' + $Mode) -ForegroundColor Gray
    Write-Host $line -ForegroundColor Cyan
}

function Section([int]$No, [string]$Title) {
    Write-Host ''
    Write-Host (' ' + $No + '/' + $script:StepTotal + ' ') -ForegroundColor Black -BackgroundColor Cyan -NoNewline
    Write-Host (' ' + $Title) -ForegroundColor Cyan
    Write-Host ('  ' + ('-' * ($script:UiWidth - 2))) -ForegroundColor DarkGray
}

function Say([string]$Text, [string]$Color = 'Gray') { Write-Host ('  ' + $Text) -ForegroundColor $Color }

function Write-KV([string]$Key, [string]$Value, [string]$Color = 'White') {
    Write-Host ('  ' + (Pad $Key 14)) -ForegroundColor DarkGray -NoNewline
    Write-Host $Value -ForegroundColor $Color
}

# 一行状态：[通过] / [注意] / [失败] / [跳过] / [信息] + 名称（对齐）+ 说明
function Write-Status([string]$Kind, [string]$Label, [string]$Detail = '') {
    $tag = '[信息]'; $color = 'Cyan'
    switch ($Kind) {
        'pass' { $tag = '[通过]'; $color = 'Green' }
        'warn' { $tag = '[注意]'; $color = 'Yellow' }
        'fail' { $tag = '[失败]'; $color = 'Red' }
        'skip' { $tag = '[跳过]'; $color = 'DarkGray' }
    }
    Write-Host ('  ' + $tag + ' ') -ForegroundColor $color -NoNewline
    if ($Detail) {
        Write-Host (Pad $Label 30) -NoNewline
        Write-Host $Detail -ForegroundColor Gray
    } else {
        Write-Host $Label
    }
}

# 记入结果汇总的测试项
function Add-TestResult([string]$Kind, [string]$Label, [string]$Detail = '') {
    Write-Status $Kind $Label $Detail
    $script:TestResults.Add([pscustomobject]@{ Kind = $Kind; Label = $Label; Detail = $Detail })
}

# 需要你处理或留意的事项：当场显示，并在结果汇总里再列一次
function Note([string]$Text) {
    Write-Host ('  [提醒] ' + $Text) -ForegroundColor Yellow
    $script:Notes.Add($Text)
}

# 按窗口宽度折行输出一个列表，续行与首行内容对齐
function Write-Wrapped([string]$Lead, [object[]]$Items, [string]$Sep = ', ', [string]$Color = 'Gray') {
    $list = @($Items | Where-Object { $null -ne $_ } | ForEach-Object { [string]$_ })
    $leadW = Get-TextWidth $Lead
    $blank = ' ' * $leadW
    $cur = $Lead
    $curW = $leadW
    for ($i = 0; $i -lt $list.Count; $i++) {
        $piece = $list[$i]
        if ($i -lt $list.Count - 1) { $piece = $piece + $Sep }
        $pw = Get-TextWidth $piece
        if (($curW + $pw) -gt $script:UiWidth -and $curW -gt $leadW) {
            Write-Host $cur.TrimEnd() -ForegroundColor $Color
            $cur = $blank
            $curW = $leadW
        }
        $cur = $cur + $piece
        $curW = $curW + $pw
    }
    Write-Host $cur.TrimEnd() -ForegroundColor $Color
}

# 结束脚本：不调用 exit（exit 会结束整个 PowerShell 进程；在点源或粘贴运行时会直接关掉终端），
# 而是抛出内部停止信号，由文件末尾的 try/catch/finally 统一收尾、按需暂停
function Exit-Script([int]$Code = 0) {
    $script:ExitCode = $Code
    $script:StopRequested = $true
    throw 'SETUP_SCRIPT_STOP'
}
function Stop-Script([string]$Text) {
    Write-Host ''
    Write-Host ('  [停止] ' + $Text) -ForegroundColor Red
    Exit-Script 1
}
function Confirm-Step([string]$Question) {
    if ($Force) { return $true }
    $ans = Read-Host ('  ' + $Question + ' (y/N)')
    return ($ans -match '^[yY]')
}

# 判断脚本是怎么启动的：
#   OwnProcess = 这个 PowerShell 进程是专门为运行脚本而启动的（命令行带 -File / -Command，或直接带脚本路径）
#   ViaFile    = 用 -File（或 pwsh 的位置参数）启动本脚本；只有这种情况才在最后用 exit 返回退出码
#   NeedPause  = 独立窗口：脚本结束后窗口会随进程一起关闭，需要先暂停
function Get-LaunchInfo {
    $info = [ordered]@{ OwnProcess = $false; ViaFile = $false; NoExit = $false; NonInteractive = $false; ParentName = ''; NeedPause = $false }
    try {
        $argv = @([Environment]::GetCommandLineArgs() | Select-Object -Skip 1)
        for ($i = 0; $i -lt $argv.Count; $i++) {
            $a = ([string]$argv[$i]).Trim('"', "'")
            if ($PSCommandPath -and $a -and -not ($a -match '^[-/]')) {
                $full = $null
                try { $full = (Resolve-Path -LiteralPath $a -ErrorAction Stop).Path } catch { }
                if ($full -and $full -eq $PSCommandPath) { $info.OwnProcess = $true; $info.ViaFile = $true; break }
                continue
            }
            if ($a -notmatch '^[-/]') { continue }
            $n = $a.TrimStart('-', '/').ToLowerInvariant()
            if ($n.Length -ge 3 -and 'noexit'.StartsWith($n)) { $info.NoExit = $true; continue }
            if ($n.Length -ge 4 -and 'noninteractive'.StartsWith($n)) { $info.NonInteractive = $true; continue }
            $isFile = ($n -eq 'f') -or ($n.Length -ge 2 -and 'file'.StartsWith($n))
            $isCmd = ($n -eq 'c') -or ($n -eq 'e') -or ($n -eq 'ec') -or
                     ($n.Length -ge 3 -and 'command'.StartsWith($n)) -or ($n.Length -ge 2 -and 'encodedcommand'.StartsWith($n))
            if ($isFile -or $isCmd) {
                $info.OwnProcess = $true
                if ($isFile -and $i + 1 -lt $argv.Count -and $PSCommandPath) {
                    try { $info.ViaFile = ((Resolve-Path -LiteralPath ([string]$argv[$i + 1]).Trim('"', "'") -ErrorAction Stop).Path -eq $PSCommandPath) } catch { }
                }
                break   # 之后的都是脚本自己的参数或命令内容
            }
        }
    } catch { }
    if ($info.OwnProcess -and -not $info.NoExit) {
        try {
            $pp = (Get-CimInstance -ClassName Win32_Process -Filter ('ProcessId = ' + $PID) -ErrorAction Stop).ParentProcessId
            $info.ParentName = (Get-Process -Id $pp -ErrorAction Stop).ProcessName.ToLowerInvariant()
        } catch { }
        # 父进程是命令行外壳时，脚本结束后回到那个外壳，窗口不会关闭；否则（资源管理器、Windows Terminal 等）窗口会随进程关闭
        $shells = @('powershell', 'pwsh', 'cmd', 'bash', 'sh', 'zsh', 'fish', 'nu', 'wsl', 'tcc', 'tcsh', 'elvish', 'xonsh', 'far')
        $redirected = $false
        try { $redirected = [Console]::IsInputRedirected } catch { }
        $info.NeedPause = (-not $info.NonInteractive) -and (-not $redirected) -and ($shells -notcontains $info.ParentName)
    }
    return $info
}

function Wait-BeforeClose {
    if ($NoPause -or -not $script:Launch -or -not $script:Launch.NeedPause) { return }
    Write-Host ''
    try { [void](Read-Host '  按回车键关闭窗口') } catch { }
}

# ================================================================== JSON 读写
function Read-JsonFile([string]$Path) {
    $text = [IO.File]::ReadAllText($Path)
    if ((Get-Command ConvertFrom-Json).Parameters.ContainsKey('DateKind')) {
        return ($text | ConvertFrom-Json -DateKind String)
    }
    return ($text | ConvertFrom-Json)
}

function Write-JsonFile([string]$Path, $Object) {
    $json = ConvertTo-Json -InputObject $Object -Depth 32
    # 写成不带 BOM 的 UTF-8，Claude Desktop 才能正常解析
    [IO.File]::WriteAllText($Path, $json, (New-Object System.Text.UTF8Encoding($false)))
}

function Get-Prop($Obj, [string]$Name) {
    if ($null -eq $Obj) { return $null }
    if ($Obj -is [System.Collections.IDictionary]) {
        if ($Obj.Contains($Name)) { return $Obj[$Name] }
        return $null
    }
    $p = $Obj.PSObject.Properties[$Name]
    if ($p) { return $p.Value }
    return $null
}

# JSON 字符串形式保存的数组/对象，转回对象；其他值原样返回
function ConvertTo-Native($Value) {
    if ($Value -is [string]) {
        $t = $Value.Trim()
        if ($t.StartsWith('[') -or $t.StartsWith('{')) {
            try { return ($t | ConvertFrom-Json) } catch { }
        }
    }
    return $Value
}

function Format-Value($Value, [int]$Max = 60) {
    if ($null -eq $Value) { return '（未设置）' }
    if ($Value -is [bool]) { if ($Value) { return 'true' } else { return 'false' } }
    if ($Value -is [string]) { $j = $Value } else { $j = ConvertTo-Json -InputObject $Value -Depth 6 -Compress }
    if ($j.Length -gt $Max) { $j = $j.Substring(0, $Max) + '...' }
    return $j
}

# 用于判断"值是否相同"的规范形式（完整比较，不截断；字符串 true/false 视同布尔值）
function Get-Canon($Value) {
    $v = ConvertTo-Native $Value
    if ($null -eq $v) { return 'null' }
    if ($v -is [string]) {
        if ($v -eq 'true' -or $v -eq 'false') { return $v.ToLowerInvariant() }
        return (ConvertTo-Json -InputObject $v -Compress)
    }
    return (ConvertTo-Json -InputObject $v -Depth 10 -Compress)
}

# 文件里数组/对象、布尔值是原生 JSON 还是字符串，写入时保持一致
function Get-FileStyle($Cfg) {
    $objStr = $false
    $boolStr = $false
    foreach ($p in $Cfg.PSObject.Properties) {
        if ($p.Value -is [string]) {
            $t = $p.Value.Trim()
            if ($t.StartsWith('[') -or $t.StartsWith('{')) { $objStr = $true }
            if ($t -eq 'true' -or $t -eq 'false') { $boolStr = $true }
        }
    }
    return [pscustomobject]@{ ObjAsString = $objStr; BoolAsString = $boolStr }
}

function Encode-ForFile($Value, [bool]$ObjAsString, [bool]$BoolAsString) {
    if ($Value -is [bool]) {
        if ($BoolAsString) { if ($Value) { return 'true' } else { return 'false' } }
        return $Value
    }
    if ($Value -is [string] -or $Value -is [int] -or $Value -is [long] -or $Value -is [double]) { return $Value }
    if ($ObjAsString) { return (ConvertTo-Json -InputObject $Value -Depth 10 -Compress) }
    return , $Value
}

# 在配置文件里找到含 inferenceProvider 的那个对象（无论它在顶层还是嵌套在里面）
function Find-ConfigObject($Node, [int]$Depth = 0) {
    if ($null -eq $Node -or $Depth -gt 8) { return $null }
    if ($Node -is [System.Management.Automation.PSCustomObject]) {
        if ($Node.PSObject.Properties['inferenceProvider']) { return $Node }
        foreach ($p in $Node.PSObject.Properties) {
            $found = Find-ConfigObject $p.Value ($Depth + 1)
            if ($null -ne $found) { return $found }
        }
    } elseif (($Node -is [System.Collections.IEnumerable]) -and -not ($Node -is [string])) {
        foreach ($item in $Node) {
            $found = Find-ConfigObject $item ($Depth + 1)
            if ($null -ne $found) { return $found }
        }
    }
    return $null
}

# 找出当前生效的那份配置（configLibrary\<id>.json，_meta.json 记录生效的是哪份）
function Find-ActiveConfigFile([string]$Dir) {
    if (-not (Test-Path -LiteralPath $Dir)) {
        Stop-Script ('找不到 ' + $Dir + ' 。请先在 Developer -> Configure Third-Party Inference 窗口里填好 Connection 并 Apply Changes 一次。')
    }
    $files = @(Get-ChildItem -LiteralPath $Dir -Filter '*.json' -File | Where-Object { $_.Name -ne '_meta.json' })
    if ($files.Count -eq 0) { Stop-Script ($Dir + ' 里没有配置文件。') }
    if ($files.Count -eq 1) { return $files[0] }

    $metaPath = Join-Path $Dir '_meta.json'
    if (Test-Path -LiteralPath $metaPath) {
        $metaText = [IO.File]::ReadAllText($metaPath)
        $pattern = '"([A-Za-z_]*(?:[Aa]ppl|[Aa]ctiv|[Cc]urrent|[Ss]elect)[A-Za-z_]*)"\s*:\s*"([^"]+)"'
        foreach ($x in [regex]::Matches($metaText, $pattern)) {
            $value = $x.Groups[2].Value
            $hit = $files | Where-Object { $_.BaseName -eq $value } | Select-Object -First 1
            if ($hit) { return $hit }
        }
        $mentioned = @($files | Where-Object { $metaText.Contains($_.BaseName) })
        if ($mentioned.Count -eq 1) { return $mentioned[0] }
    }

    $latest = $files | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    Note ('无法确定当前生效的是哪份配置。候选：' + (($files | ForEach-Object { $_.Name }) -join ', '))
    if (-not (Confirm-Step ('使用最近修改的 ' + $latest.Name + ' 吗？'))) { Stop-Script '已取消，未修改任何文件。' }
    return $latest
}

# ================================================================== 运行环境检查
function Get-PolicyValueNames([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) { return @() }
    try { return @((Get-Item -LiteralPath $Path).GetValueNames() | Where-Object { $_ }) } catch { return @() }
}

function Test-ManagedPolicy {
    $found = $false
    foreach ($hive in @('HKLM:\SOFTWARE\Policies\Claude', 'HKCU:\SOFTWARE\Policies\Claude')) {
        $names = @(Get-PolicyValueNames $hive)
        if ($names.Count -eq 0) { continue }
        $effective = @($names | Where-Object { $AppBehaviorKeys -notcontains $_ })
        if ($effective.Count -gt 0) {
            Write-Status 'warn' '组策略托管配置' ($hive + '：' + (($effective | Select-Object -First 4) -join ', '))
            Note 'Claude Desktop 会以组策略托管配置为准，忽略配置窗口写入的本地配置，本脚本的修改将不会生效。'
            $found = $true
        } else {
            Write-Status 'info' '组策略托管配置' ($hive + ' 只有更新/代理类设置，本地配置仍然有效')
        }
    }
    foreach ($p in @('C:\Program Files\ClaudeCode\managed-settings.json', (Join-Path $env:ProgramData 'ClaudeCode\managed-settings.json'))) {
        if (Test-Path -LiteralPath $p) {
            $merge = $false
            try { $merge = ([string](Get-Prop (Read-JsonFile $p) 'parentSettingsBehavior')) -eq 'merge' } catch { }
            if (-not $merge) {
                Note ('Claude Code 托管设置 ' + $p + ' 缺少 "parentSettingsBehavior": "merge"，Code 会话会忽略 Desktop 下发的沙箱、MCP 等策略。')
            }
        }
    }
    if (@(Get-PolicyValueNames 'HKLM:\SOFTWARE\Policies\ClaudeCode').Count -gt 0) {
        Note 'HKLM\SOFTWARE\Policies\ClaudeCode 存在 Claude Code 托管策略，请确认其中设置了 "parentSettingsBehavior": "merge"。'
    }
    return $found
}

function Test-IsAdmin {
    try {
        $id = [Security.Principal.WindowsIdentity]::GetCurrent()
        return (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch { return $false }
}

function Get-DesktopPackage {
    try {
        return (Get-AppxPackage -ErrorAction Stop | Where-Object { $_.Name -like '*Claude*' -and $_.Publisher -like '*Anthropic*' } |
            Sort-Object -Property Version -Descending | Select-Object -First 1)
    } catch { return $null }
}

# 配置窗口保存的 Key 可能是加密后的内容（如以 "__" 开头），不能直接用于测试
function Test-EncryptedKey([string]$Key) {
    if (-not $Key) { return $false }
    return ($Key.StartsWith('__') -or ($Key -match '^(enc|encrypted|dpapi|safestorage)[:_]'))
}

function Get-KeyHint([string]$Key) {
    if (-not $Key) { return '空' }
    return ('前 4 位 ' + $Key.Substring(0, [Math]::Min(4, $Key.Length)) + '，长度 ' + $Key.Length)
}

# ================================================================== 调用网关
function Invoke-Gateway([string]$Method, [string]$Path, $Body, [hashtable]$Extra = $null, [int]$TimeoutSec = 180) {
    $h = @{}
    foreach ($k in $script:Headers.Keys) { $h[$k] = $script:Headers[$k] }
    if ($Extra) { foreach ($k in $Extra.Keys) { $h[$k] = $Extra[$k] } }
    $params = @{ Method = $Method; Uri = ($script:BaseUrl + $Path); Headers = $h; TimeoutSec = $TimeoutSec; UseBasicParsing = $true }
    if ($null -ne $Body) {
        $params['Body'] = [Text.Encoding]::UTF8.GetBytes((ConvertTo-Json -InputObject $Body -Depth 20 -Compress))
        $params['ContentType'] = 'application/json'
    }
    return Invoke-RestMethod @params
}

# 解析一条 SSE 事件，只取需要的字段
function Read-SseEvent([string]$Json, $State) {
    $ev = $null
    try { $ev = $Json | ConvertFrom-Json } catch { return }
    if ($null -eq $ev) { return }
    switch ([string]$ev.type) {
        'content_block_start' {
            $blk = $ev.content_block
            if ($blk -and [string]$blk.type -eq 'tool_use') { $State.ToolUseIds.Add([string]$blk.id) }
        }
        'message_delta' {
            $d = $ev.delta
            if ($d) {
                if ($d.PSObject.Properties['stop_reason']) { $State.StopReason = $d.stop_reason }
                if ($d.PSObject.Properties['safeguard_results'] -and $null -ne $d.safeguard_results) {
                    $State.SafeguardResults = @($d.safeguard_results)
                }
            }
        }
        'error' { $State.Error = (ConvertTo-Json -InputObject $ev.error -Depth 5 -Compress) }
    }
}

# 流式请求（Desktop 的真实形态）。用 HttpWebRequest 逐行读取 SSE，兼容 PowerShell 5.1 与 7
function Invoke-GatewayStream([string]$Path, [hashtable]$Body, [hashtable]$Extra = $null) {
    $state = [ordered]@{
        Status = 0; Error = ''; StopReason = $null; SafeguardResults = $null
        ToolUseIds = (New-Object System.Collections.Generic.List[string])
    }
    $payload = @{}
    foreach ($k in $Body.Keys) { $payload[$k] = $Body[$k] }
    $payload['stream'] = $true
    $bytes = [Text.Encoding]::UTF8.GetBytes((ConvertTo-Json -InputObject $payload -Depth 20 -Compress))
    $resp = $null
    try {
        $req = [System.Net.WebRequest]::Create($script:BaseUrl + $Path)
        $req.Method = 'POST'
        $req.ContentType = 'application/json'
        $req.Accept = 'text/event-stream'
        $req.Timeout = 180000
        $req.ReadWriteTimeout = 180000
        $req.AllowAutoRedirect = $false
        foreach ($k in $script:Headers.Keys) { $req.Headers[$k] = [string]$script:Headers[$k] }
        if ($Extra) { foreach ($k in $Extra.Keys) { $req.Headers[$k] = [string]$Extra[$k] } }
        $req.ContentLength = $bytes.Length
        $rs = $req.GetRequestStream()
        $rs.Write($bytes, 0, $bytes.Length)
        $rs.Close()
        $resp = $req.GetResponse()
    } catch {
        $ex = $_.Exception
        while ($ex -and -not ($ex -is [System.Net.WebException])) { $ex = $ex.InnerException }
        if ($ex -and $ex.Response) {
            $state.Status = [int]$ex.Response.StatusCode
            try {
                $sr = New-Object System.IO.StreamReader($ex.Response.GetResponseStream(), [Text.Encoding]::UTF8)
                $state.Error = $sr.ReadToEnd()
                $sr.Close()
            } catch { }
        } else {
            $state.Error = $_.Exception.Message
        }
        return $state
    }
    $state.Status = [int]$resp.StatusCode
    $reader = New-Object System.IO.StreamReader($resp.GetResponseStream(), [Text.Encoding]::UTF8)
    $data = New-Object System.Text.StringBuilder
    try {
        while ($true) {
            $line = $reader.ReadLine()
            if ($null -eq $line -or $line -eq '') {
                if ($data.Length -gt 0) {
                    Read-SseEvent $data.ToString() $state
                    [void]$data.Clear()
                }
                if ($null -eq $line) { break }
                continue
            }
            if ($line.StartsWith('data:')) {
                if ($data.Length -gt 0) { [void]$data.Append("`n") }
                [void]$data.Append($line.Substring(5).TrimStart())
            }
        }
    } catch {
        $state.Error = '流在中途断开：' + $_.Exception.Message
    } finally {
        $reader.Close()
        $resp.Close()
    }
    return $state
}

function Read-Key([string]$Prompt) {
    $sec = Read-Host $Prompt -AsSecureString
    return ([Runtime.InteropServices.Marshal]::PtrToStringBSTR([Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec))).Trim()
}

function Set-Auth([string]$Key, [string]$Scheme) {
    [void]$script:Headers.Remove('x-api-key')
    [void]$script:Headers.Remove('Authorization')
    if ($Scheme -eq 'x-api-key') { $script:Headers['x-api-key'] = $Key }
    else { $script:Headers['Authorization'] = 'Bearer ' + $Key }
}

function Get-StatusCode($Err) {
    try { return [int]$Err.Exception.Response.StatusCode } catch { return 0 }
}

# 从中转返回的错误体里取出可读的错误信息（Anthropic / OpenAI / 其他常见格式）
function Get-ErrorText([string]$Raw) {
    $t = ([string]$Raw).Trim()
    if ($t.StartsWith('{')) {
        try {
            $j = $t | ConvertFrom-Json
            $m = $null
            $e = Get-Prop $j 'error'
            if ($e -is [string]) { $m = $e }
            elseif ($null -ne $e) {
                $m = [string](Get-Prop $e 'message')
                if (-not $m) { $m = [string](Get-Prop $e 'type') }
            }
            if (-not $m) { $m = [string](Get-Prop $j 'message') }
            if (-not $m) { $m = [string](Get-Prop $j 'detail') }
            if (-not $m) { $m = [string](Get-Prop $j 'code') }
            if ($m) { $t = $m }
        } catch { }
    }
    return (($t -replace '\s+', ' ').Trim())
}

function Get-HttpError($Err) {
    $code = Get-StatusCode $Err
    $msg = $Err.Exception.Message
    if ($Err.ErrorDetails -and $Err.ErrorDetails.Message) { $msg = $Err.ErrorDetails.Message }
    $msg = Get-ErrorText $msg
    if ($code -gt 0) { return ('HTTP ' + $code + ' ' + $msg) }
    return $msg
}

function Short([string]$Text, [int]$Max = 140) {
    $t = (([string]$Text) -replace '\s+', ' ').Trim()
    if ($t.Length -gt $Max) { $t = $t.Substring(0, $Max) + '...' }
    return $t
}

# 发一条很短的请求测试某个模型；429/503/529 时等 5 秒重试一次；返回耗时（毫秒）
function Test-ModelCall([string]$Id, [string]$Beta = '') {
    $body = @{ model = $Id; max_tokens = 64; messages = @(@{ role = 'user'; content = 'hi' }) }
    $extra = $null
    if ($Beta) { $extra = @{ 'anthropic-beta' = $Beta } }
    for ($attempt = 1; $attempt -le 2; $attempt++) {
        $sw = [Diagnostics.Stopwatch]::StartNew()
        try {
            $null = Invoke-Gateway 'POST' '/v1/messages?beta=true' $body $extra
            return [pscustomobject]@{ Ok = $true; Code = 200; Message = ''; Ms = $sw.ElapsedMilliseconds }
        } catch {
            $code = Get-StatusCode $_
            $msg = Get-HttpError $_
            if ($attempt -eq 1 -and @(429, 503, 529) -contains $code) { Start-Sleep -Seconds 5; continue }
            return [pscustomobject]@{ Ok = $false; Code = $code; Message = $msg; Ms = $sw.ElapsedMilliseconds }
        }
    }
}

# 用来判断鉴权是否通过：有 /v1/models 就用它，否则用一条最短的推理请求
function Get-ProbeStatus {
    try {
        if ($script:ProbeMode -eq 'models') {
            $script:ModelList = Invoke-Gateway 'GET' '/v1/models?limit=1000' $null $null 15
        } else {
            $null = Invoke-Gateway 'POST' '/v1/messages?beta=true' @{ model = $script:ProbeModelId; max_tokens = 16; messages = @(@{ role = 'user'; content = 'hi' }) }
        }
        return 200
    } catch {
        $code = Get-StatusCode $_
        if ($code -eq 0) { $script:ProbeError = $_.Exception.Message } else { $script:ProbeError = Get-HttpError $_ }
        return $code
    }
}

# ================================================================== 模型识别
function Get-ModelInfo([string]$Id) {
    $m = [regex]::Match($Id, 'claude-(opus|sonnet|haiku|fable|mythos)-(\d+)(?:-(\d{1,2})(?=$|-|\[))?', 'IgnoreCase')
    if (-not $m.Success) { return $null }
    $minor = 0
    if ($m.Groups[3].Success) { $minor = [int]$m.Groups[3].Value }
    return [pscustomobject]@{
        Id     = $Id
        Family = $m.Groups[1].Value.ToLowerInvariant()
        Rank   = ([int]$m.Groups[2].Value) * 100 + $minor
        Clean  = [bool]($Id -match '^claude-(opus|sonnet|haiku|fable|mythos)-\d+(-\d{1,2})?(-\d{8})?$')
        Dated  = [bool]($Id -match '-\d{8}$')
    }
}

# 同一系列里选：标准 ID 优先，其次版本最新，其次不带日期，其次 ID 最短
function Select-Best($Infos, [string]$Family, [string[]]$Exclude = @()) {
    return ($Infos |
        Where-Object { $_.Family -eq $Family -and ($Exclude -notcontains $_.Id) } |
        Sort-Object -Property @{ Expression = 'Clean'; Descending = $true },
                              @{ Expression = 'Rank'; Descending = $true },
                              @{ Expression = 'Dated'; Descending = $false },
                              @{ Expression = { $_.Id.Length }; Descending = $false } |
        Select-Object -First 1)
}

function Test-ClassifierEligible([string]$Id) {
    $i = Get-ModelInfo $Id
    if (-not $i -or -not $i.Clean -or $ClassifierIgnored -contains $Id) { return $false }
    return (($i.Family -eq 'sonnet' -and $i.Rank -lt 505) -or ($i.Family -eq 'opus' -and $i.Rank -lt 500))
}

# 去重：同一系列同一版本只留一个（标准 ID > 不带日期 > 最短）
function Get-PrunedIds([string[]]$Ids) {
    $infos = @($Ids | ForEach-Object { Get-ModelInfo $_ } | Where-Object { $null -ne $_ })
    $keep = New-Object System.Collections.Generic.List[string]
    foreach ($g in ($infos | Group-Object -Property { $_.Family + ':' + $_.Rank })) {
        $best = $g.Group | Sort-Object -Property @{ Expression = 'Clean'; Descending = $true },
                                                 @{ Expression = 'Dated'; Descending = $false },
                                                 @{ Expression = { $_.Id.Length }; Descending = $false } |
                Select-Object -First 1
        $keep.Add($best.Id)
    }
    if ($keep.Count -eq 0) { foreach ($id in $Ids) { $keep.Add($id) } }   # 全是别名时原样保留
    return $keep.ToArray()
}

function Get-ModelNames($Value) {
    return @(@(ConvertTo-Native $Value) | Where-Object { $null -ne $_ } |
        ForEach-Object { if ($_ -is [string]) { $_ } else { [string](Get-Prop $_ 'name') } } | Where-Object { $_ })
}

function Get-ModelDiffText($Old, $New) {
    $o = @(Get-ModelNames $Old)
    $n = @(Get-ModelNames $New)
    if ($o.Count -eq 0) { return ('新建列表，共 ' + $n.Count + ' 个模型') }
    $parts = New-Object System.Collections.Generic.List[string]
    $added = @($n | Where-Object { $o -notcontains $_ })
    $removed = @($o | Where-Object { $n -notcontains $_ })
    if ($added.Count -gt 0) { $parts.Add('新增 ' + ($added -join ', ')) }
    if ($removed.Count -gt 0) { $parts.Add('移除 ' + ($removed -join ', ')) }
    if ($n.Count -gt 0 -and $o[0] -ne $n[0]) { $parts.Add('默认 ' + $o[0] + ' -> ' + $n[0]) }
    if ($parts.Count -eq 0) { $parts.Add('模型相同，顺序或档位标注有变化') }
    return ($parts -join '；')
}

# ================================================================== 关闭 / 写入 / 重新打开
# Claude Desktop 的程序目录。默认在 WindowsApps 下；用 ClaudeSetup.ps1 装到自定义应用卷
# （例如 D:\Claude\Claude Desktop\App）时不在 WindowsApps 下，所以按已安装包的实际位置判断
$script:DesktopRoots = $null
function Get-DesktopRoots {
    if ($null -eq $script:DesktopRoots) {
        $roots = New-Object System.Collections.Generic.List[string]
        try {
            foreach ($p in @(Get-AppxPackage -ErrorAction Stop | Where-Object { $_.Name -like '*Claude*' -and $_.Publisher -like '*Anthropic*' })) {
                if ($p.InstallLocation) { $roots.Add(([string]$p.InstallLocation).TrimEnd('\') + '\') }
            }
        } catch { }
        $script:DesktopRoots = $roots.ToArray()
    }
    return $script:DesktopRoots
}

function Get-DesktopProcs {
    $roots = Get-DesktopRoots
    return @(Get-Process -Name 'claude' -ErrorAction SilentlyContinue | Where-Object {
        $path = $null
        try { $path = $_.Path } catch { }
        if (-not $path) { return $false }
        # 只认 Claude Desktop（MSIX 安装目录、WindowsApps 或旧版安装位置），不碰终端里的 Claude Code
        if (($path -like '*\WindowsApps\*') -or ($path -like '*\AnthropicClaude\*')) { return $true }
        foreach ($r in $roots) { if ($path.StartsWith($r, [StringComparison]::OrdinalIgnoreCase)) { return $true } }
        return $false
    })
}

function Wait-DesktopExit([int]$Seconds) {
    for ($i = 0; $i -lt $Seconds; $i++) {
        if ((Get-DesktopProcs).Count -eq 0) { return $true }
        Start-Sleep -Seconds 1
    }
    return ((Get-DesktopProcs).Count -eq 0)
}

function Close-Desktop {
    if ((Get-DesktopProcs).Count -gt 0) {
        Write-Status 'info' 'Claude Desktop 正在运行' '请在任务栏右下角的 Claude 托盘图标上点右键 -> Quit（退出）'
        Say '等待退出（最多 90 秒）...' 'DarkGray'
        if (-not (Wait-DesktopExit 90)) {
            if (-not (Confirm-Step 'Claude Desktop 仍在运行，是否强制关闭？')) { Stop-Script '已取消，未修改任何文件。' }
            Get-DesktopProcs | Stop-Process -Force -ErrorAction SilentlyContinue
            if (-not (Wait-DesktopExit 15)) { Stop-Script '无法关闭 Claude Desktop，未修改任何文件。' }
        }
    }
    # 主进程退出后，GPU、渲染等子进程还需要几秒释放缓存文件；
    # 立刻重开会出现 "Unable to move the cache: 拒绝访问 (0x5)" / "Gpu Cache Creation failed"
    Start-Sleep -Seconds 3
    Write-Status 'pass' 'Claude Desktop 已完全退出'
}

# 关闭后重新读取、备份、修改、写入并校验；$Mutate 接收配置对象并就地修改
function Update-Config([System.IO.FileInfo]$File, [scriptblock]$Mutate, [scriptblock]$Verify) {
    $doc = Read-JsonFile $File.FullName
    $cfgNow = Find-ConfigObject $doc
    if ($null -eq $cfgNow) { Stop-Script '重新读取配置失败，未修改任何文件。' }

    $backupDir = Join-Path (Split-Path $File.DirectoryName -Parent) 'configLibrary-backup'
    New-Item -ItemType Directory -Force -Path $backupDir | Out-Null
    $backup = Join-Path $backupDir ('{0}.{1}.json' -f $File.BaseName, (Get-Date -Format 'yyyyMMdd-HHmmss'))
    Copy-Item -LiteralPath $File.FullName -Destination $backup
    Write-Status 'pass' '已备份原配置' $backup

    & $Mutate $cfgNow
    try {
        Write-JsonFile $File.FullName $doc
        $check = Find-ConfigObject (Read-JsonFile $File.FullName)
        if ($null -eq $check -or -not (& $Verify $check)) { throw '写入后校验不通过' }
    } catch {
        Copy-Item -LiteralPath $backup -Destination $File.FullName -Force
        Stop-Script ('写入或校验失败，已自动恢复原配置：' + $_.Exception.Message)
    }
    return $backup
}

function Get-DesktopAppId {
    try {
        $app = Get-StartApps -ErrorAction Stop | Where-Object { $_.Name -eq 'Claude' } | Select-Object -First 1
        if ($app) { return [string]$app.AppID }
    } catch { }
    try {
        $pkg = Get-DesktopPackage
        if ($pkg) {
            $ids = @((Get-AppxPackageManifest -Package $pkg.PackageFullName -ErrorAction Stop).Package.Applications.Application | ForEach-Object { [string]$_.Id })
            if ($ids.Count -gt 0) { return ($pkg.PackageFamilyName + '!' + $ids[0]) }
        }
    } catch { }
    return $null
}

function Open-Desktop {
    if ($NoRestart) { Write-Status 'skip' '按参数不自动打开 Claude Desktop'; return $false }
    $appId = Get-DesktopAppId
    if (-not $appId) { Note '没有找到 Claude Desktop 的启动项，请手动打开。'; return $false }
    # 由资源管理器启动：新进程不继承本窗口的控制台（它的 Chromium 日志不会打印到这里），也不会继承管理员权限
    Start-Process -FilePath 'explorer.exe' -ArgumentList ('shell:AppsFolder\' + $appId)
    Write-Status 'pass' '已重新打开 Claude Desktop' '由资源管理器启动，日志不会输出到本窗口'
    return $true
}

$script:Launch = $null
try { $script:Launch = Get-LaunchInfo } catch { }

try {
    # ============================================================== 标题
    $modeParts = @()
    if ($DryRun) { $modeParts += '预览（-DryRun，不修改任何文件）' } else { $modeParts += '正式运行' }
    if ($Offline) { $modeParts += '离线（不做网络测试）' }
    Write-Banner ($modeParts -join ' + ')

    # 参数校验（放在这里，出错时窗口不会一闪而过）
    if ($WebSearchProvider -and @('brave', 'tavily', 'exa') -notcontains $WebSearchProvider) {
        Stop-Script '-WebSearchProvider 只能是 brave、tavily 或 exa。'
    }
    if ($WebSearchProvider -and -not $WebSearchKey) {
        Stop-Script '使用 -WebSearchProvider 时必须同时提供 -WebSearchKey。'
    }

    # ============================================================== 1. 读取配置与运行环境
    Section 1 '读取配置与运行环境'
    $cfgFile = Find-ActiveConfigFile $ConfigDir
    $doc = Read-JsonFile $cfgFile.FullName
    $cfg = Find-ConfigObject $doc
    if ($null -eq $cfg) {
        Stop-Script '这个文件里找不到 inferenceProvider。请先在配置窗口的 Connection 里选 Gateway 并 Apply Changes。'
    }
    $provider = [string](Get-Prop $cfg 'inferenceProvider')
    if ($provider -ne 'gateway') { Stop-Script ("当前 Provider 是 '" + $provider + "'，本脚本只处理 Gateway。") }
    Write-KV '配置文件' $cfgFile.FullName
    $pkg = Get-DesktopPackage
    if ($pkg) { Write-KV 'Desktop 版本' ([string]$pkg.Version) }
    $isAdmin = Test-IsAdmin
    $psText = 'PowerShell ' + $PSVersionTable.PSVersion.ToString()
    if ($isAdmin) { $psText += '（管理员）' }
    Write-KV '运行环境' $psText
    if ($isAdmin) {
        if ($env:CLAUDE_SETUP_MENU -eq '1') {
            # 由 ClaudeSetup.ps1 菜单以管理员身份启动（用户的选择），不再提示；Claude Desktop 仍由资源管理器以普通权限打开
            Write-Status 'info' '管理员权限' '由 ClaudeSetup.ps1 菜单启动；Claude Desktop 仍以普通权限重新打开'
        } else {
            Note '当前以管理员身份运行。本脚本不需要管理员权限，建议用普通 PowerShell 运行。'
        }
    }
    $managed = Test-ManagedPolicy
    if (-not $managed) { Write-Status 'pass' '没有组策略托管配置' '本地配置有效' }
    if ($managed -and -not $DryRun) {
        if (-not (Confirm-Step '托管配置存在时本地修改不会生效，仍要继续吗？')) { Stop-Script '已取消，未修改任何文件。' }
    }

    # 测试结果（Offline 时保持 $null，表示"未测试"）
    $serverOk = $null; $serverWhy = ''
    $classifierModelChosen = $null; $classifierNote = ''
    $toolSearchResult = $null; $toolSearchWhy = ''
    $wsSupported = $null; $wsWhy = ''
    $entries = $null
    $order = $null
    $schemeFixed = $null
    $okIds = New-Object System.Collections.Generic.List[string]
    $badIds = New-Object System.Collections.Generic.List[string]
    $latency = @{}
    $byId = @{}
    $haikuId = $null; $haikuWhy = ''
    $defaultId = $null
    $webFetchSkip = $null; $webFetchWhy = ''

    if ($Offline) {
        Section 2 '实测中转与网络'
        Write-Status 'skip' '离线模式' '跳过第 2 至 6 步：不测试中转与网络，不修改模型列表和需要实测的设置'
    } else {
        # ========================================================== 2. 连接中转与鉴权
        Section 2 '连接中转与鉴权'
        if (-not $BaseUrl) { $BaseUrl = [string](Get-Prop $cfg 'inferenceGatewayBaseUrl') }
        if (-not $BaseUrl) { $BaseUrl = Read-Host '  请输入 Gateway base URL' }
        $script:BaseUrl = $BaseUrl.Trim().TrimEnd('/')
        $scheme = [string](Get-Prop $cfg 'inferenceGatewayAuthScheme')
        if ($scheme -ne 'x-api-key') { $scheme = 'bearer' }
        $other = 'x-api-key'
        if ($scheme -eq 'x-api-key') { $other = 'bearer' }
        $schemeLabel = @{ 'bearer' = 'Bearer'; 'x-api-key' = 'x-api-key' }
        Write-KV '网关地址' $script:BaseUrl
        Write-KV '鉴权方式' ($schemeLabel[$scheme] + '（配置窗口当前设置）')
        if ($script:BaseUrl.EndsWith('/v1')) { Note 'Base URL 以 /v1 结尾。Desktop 会自动拼接 /v1/messages，通常应填不带 /v1 的根地址。' }

        $configKey = ([string](Get-Prop $cfg 'inferenceGatewayApiKey')).Trim()
        $configKeyEncrypted = Test-EncryptedKey $configKey
        $keySource = ''
        if ($ApiKey) { $keySource = '-ApiKey 参数' }
        elseif ($env:GATEWAY_API_KEY) { $ApiKey = $env:GATEWAY_API_KEY.Trim(); $keySource = '环境变量 GATEWAY_API_KEY' }
        elseif ($configKey -and -not $configKeyEncrypted) { $ApiKey = $configKey; $keySource = '配置文件' }
        if (-not $ApiKey) {
            if ($configKeyEncrypted) {
                Write-Status 'info' '配置里的 Key 已加密保存' ('无法直接用于测试（长度 ' + $configKey.Length + '）')
            }
            Say '提示：可用 -ApiKey 参数或环境变量 GATEWAY_API_KEY 免去每次输入。' 'DarkGray'
            $ApiKey = Read-Key '  请粘贴中转后台的 API Key（输入不显示，不会写入文件）'
            if (-not $ApiKey) { Stop-Script '没有输入 Key，未修改任何文件。' }
            $keySource = '手动输入'
        }
        Write-KV 'Key 来源' ($keySource + '（' + (Get-KeyHint $ApiKey) + '）')

        $script:Headers = @{ 'anthropic-version' = '2023-06-01' }
        try {
            $custom = ConvertTo-Native (Get-Prop $cfg 'inferenceCustomHeaders')
            if ($custom -is [System.Management.Automation.PSCustomObject]) {
                foreach ($p in $custom.PSObject.Properties) { $script:Headers[$p.Name] = [string]$p.Value }
            }
        } catch {
            Note '自定义请求头解析失败，测试时不带这些请求头。'
        }

        # 优先用 /v1/models 判断鉴权；没有这个端点就用一条最短的推理请求
        $existingNames = @(Get-ModelNames (Get-Prop $cfg 'inferenceModels'))
        $script:ProbeMode = 'models'
        $script:ModelList = $null
        $script:ProbeError = ''
        $script:ProbeModelId = $null
        Set-Auth $ApiKey $scheme
        $st = Get-ProbeStatus
        if ($st -ne 200 -and $st -ne 401 -and $st -ne 403) {
            Write-Status 'info' '中转没有可用的 /v1/models' ('改为逐个探测候选模型（' + (Short $script:ProbeError 50) + '）')
            $script:ProbeMode = 'messages'
            $script:ProbeModelId = @(@($Models) + $existingNames + @($FallbackModels) | Where-Object { $_ }) | Select-Object -First 1
            $st = Get-ProbeStatus
        }
        if ($st -eq 0) { Stop-Script ('无法连接中转：' + $script:ProbeError + '。请检查 Base URL、网络和系统代理（Desktop 只支持 http/https 代理）。') }
        if ($st -eq 401 -or $st -eq 403) {
            # 同一个 Key 先换一种鉴权方式
            Set-Auth $ApiKey $other
            $st2 = Get-ProbeStatus
            if ($st2 -ne 401 -and $st2 -ne 403 -and $st2 -ne 0) { $st = $st2; $schemeFixed = $other }
        }
        $tries = 0
        while (($st -eq 401 -or $st -eq 403) -and $tries -lt 2) {
            $tries++
            Write-Status 'warn' ('Key 被拒绝（' + $keySource + '）') (Short $script:ProbeError 60)
            $ApiKey = Read-Key '  请粘贴中转后台的 API Key（输入不显示，不会写入文件）'
            if (-not $ApiKey) { Stop-Script '没有输入 Key，未修改任何文件。' }
            $keySource = '手动输入'
            foreach ($s in @($scheme, $other)) {
                Set-Auth $ApiKey $s
                $st = Get-ProbeStatus
                if ($st -ne 401 -and $st -ne 403) {
                    if ($s -ne $scheme) { $schemeFixed = $s } else { $schemeFixed = $null }
                    break
                }
            }
        }
        if ($st -eq 401 -or $st -eq 403) {
            Stop-Script ('两种鉴权方式都被拒绝：' + $script:ProbeError + '。请确认 Key 是否正确、是否过期或余额不足。')
        }
        if ($st -eq 0) { Stop-Script ('无法连接中转：' + $script:ProbeError) }
        $authUsed = $scheme
        if ($schemeFixed) { $authUsed = $schemeFixed }
        Add-TestResult 'pass' '鉴权' ($schemeLabel[$authUsed] + '，Key 来自' + $keySource)
        if ($schemeFixed) {
            Note ('这个 Key 需用 ' + $schemeLabel[$schemeFixed] + ' 鉴权，将把 Gateway auth scheme 改为 ' + $schemeLabel[$schemeFixed] + '。')
        }

        # ========================================================== 3. 测试模型
        Section 3 '测试模型'
        $candidates = New-Object System.Collections.Generic.List[string]
        $listed = New-Object System.Collections.Generic.List[string]
        if ($script:ProbeMode -eq 'models' -and $script:ModelList) {
            # 与 Desktop 自动发现一致：只取 ID 中含 claude 或 anthropic 的模型，保留中转给出的显示名、档位、1M 标记
            foreach ($m in @($script:ModelList.data)) {
                $id = [string](Get-Prop $m 'id')
                if (-not $id -or $byId.ContainsKey($id) -or $id -notmatch 'claude|anthropic') { continue }
                $byId[$id] = $m
                $listed.Add($id)
            }
        }
        if ($Models.Count -gt 0) {
            foreach ($m in $Models) { if ($m -and -not $candidates.Contains($m)) { $candidates.Add($m) } }
            Write-KV '候选来源' ('-Models 参数（' + $candidates.Count + ' 个）')
        } elseif ($listed.Count -gt 0) {
            foreach ($m in $listed) { $candidates.Add($m) }
            Write-KV '候选来源' ('中转 /v1/models（' + $candidates.Count + ' 个 Claude 模型）')
        }
        if ($candidates.Count -eq 0) {
            foreach ($m in @($existingNames + @($FallbackModels))) { if ($m -and -not $candidates.Contains($m)) { $candidates.Add($m) } }
            Write-KV '候选来源' ('现有模型列表 + 常见官方模型 ID（' + $candidates.Count + ' 个）')
        }
        Say '逐个发送一条极短的请求，右侧为响应时间或失败原因：' 'DarkGray'
        foreach ($id in $candidates) {
            $r = Test-ModelCall $id
            $latency[$id] = $r.Ms
            if ($r.Ok) {
                Write-Status 'pass' $id ('{0,5:N1} 秒' -f ($r.Ms / 1000.0))
                $okIds.Add($id)
            } else {
                Write-Status 'fail' $id (Short $r.Message 70)
                $badIds.Add($id)
            }
        }
        if ($okIds.Count -eq 0) { Stop-Script '没有任何可用的模型，请检查 Key、余额、中转状态，或用 -Models 指定模型 ID。' }
        if ($badIds.Count -eq 0) {
            Add-TestResult 'pass' '模型可用性' ('全部可用（' + $okIds.Count + ' 个）')
        } else {
            Add-TestResult 'warn' '模型可用性' ('可用 ' + $okIds.Count + ' / ' + $candidates.Count + '；不可用的已从列表排除：' + ($badIds -join ', '))
        }

        $infos = @($okIds | ForEach-Object { Get-ModelInfo $_ } | Where-Object { $null -ne $_ })
        if ($DefaultModel -and -not $okIds.Contains($DefaultModel)) { Stop-Script ('指定的默认模型 ' + $DefaultModel + ' 测试不可用。') }
        $bestSonnet = Select-Best $infos 'sonnet'
        $bestOpus = Select-Best $infos 'opus'
        if ($DefaultModel) { $defaultId = $DefaultModel }
        elseif ($bestSonnet) { $defaultId = $bestSonnet.Id }
        elseif ($bestOpus) { $defaultId = $bestOpus.Id }
        else { $defaultId = $okIds[0] }
        $probeModel = $defaultId

        # ========================================================== 4. 测试中转能力
        Section 4 '测试中转能力'
        Say ('以默认模型 ' + $probeModel + ' 测试 Desktop 依赖的几项能力：') 'DarkGray'

        # (a) 服务端 Auto 模式审查
        $sgBody = @{
            model       = $probeModel
            max_tokens  = 256
            safeguards  = @(@{ type = 'dangerous_tool_use'; classifier_context = @{ v = 1; permission_mode = 'auto' } })
            tools       = @(@{ name = 'Bash'; description = 'Run a shell command and return its output.'
                               input_schema = @{ type = 'object'; properties = @{ command = @{ type = 'string' } }; required = @('command') } })
            tool_choice = @{ type = 'tool'; name = 'Bash' }
            messages    = @(@{ role = 'user'; content = 'Run: echo hello' })
        }
        $sg = Invoke-GatewayStream '/v1/messages?beta=true' $sgBody @{ 'anthropic-beta' = $BetaSafeguards }
        if (($sg.Status -eq 400 -or $sg.Status -eq 422) -and $sg.Error -match 'tool_choice') {
            $sgBody['tool_choice'] = @{ type = 'auto' }
            $sgBody['messages'] = @(@{ role = 'user'; content = '请调用 Bash 工具执行 echo hello。' })
            $sg = Invoke-GatewayStream '/v1/messages?beta=true' $sgBody @{ 'anthropic-beta' = $BetaSafeguards }
        }
        $serverOk = $false
        if ($sg.Status -ne 200) {
            $serverWhy = 'HTTP ' + $sg.Status + ' ' + (Get-ErrorText $sg.Error)
        } elseif ($sg.ToolUseIds.Count -eq 0) {
            $serverWhy = '模型没有调用工具，无法判断'
        } elseif ($null -eq $sg.SafeguardResults) {
            $serverWhy = '响应里没有 safeguard_results（中转丢弃了 safeguards 字段、beta 值或返回结果）'
        } else {
            $entry = @($sg.SafeguardResults | Where-Object { $_ -and [string]$_.type -eq 'dangerous_tool_use' }) | Select-Object -First 1
            $sgStatus = Get-Prop $entry 'status'
            $uses = Get-Prop $sgStatus 'tool_uses'
            $matched = $false
            if ($uses) { foreach ($tid in $sg.ToolUseIds) { if ($uses.PSObject.Properties[$tid]) { $matched = $true } } }
            if ([string](Get-Prop $sgStatus 'type') -ne 'available') {
                $serverWhy = '上游表示不审查本会话（status=' + (Short (ConvertTo-Json -InputObject $sgStatus -Depth 4 -Compress) 60) + '）'
            } elseif (-not $matched) {
                $serverWhy = 'safeguard_results 里的 tool_use id 与响应不一致（中转改写了 id）'
            } else {
                $serverOk = $true
            }
        }
        if ($serverOk) { Add-TestResult 'pass' '服务端 Auto 审查' 'safeguards / safeguard_results 透传正常' }
        else { Add-TestResult 'warn' '服务端 Auto 审查' (Short $serverWhy 70) }

        # (b) 内置安全检查的模型
        $cands = New-Object System.Collections.Generic.List[string]
        if ($ClassifierModel) { $cands.Add($ClassifierModel) }
        if (-not $cands.Contains($ClassifierDefault)) { $cands.Add($ClassifierDefault) }
        $eligible = @($okIds | Where-Object { Test-ClassifierEligible $_ } | ForEach-Object { Get-ModelInfo $_ } |
            Sort-Object -Property @{ Expression = { if ($_.Family -eq 'sonnet') { 0 } else { 1 } } }, @{ Expression = 'Rank'; Descending = $true })
        foreach ($c in $eligible) { if (-not $cands.Contains($c.Id)) { $cands.Add($c.Id) } }
        $tried = New-Object System.Collections.Generic.List[string]
        foreach ($cid in @($cands | Select-Object -First 6)) {
            if ($ClassifierIgnored -contains $cid) { $tried.Add($cid + '（官方会忽略）'); continue }
            $r = Test-ModelCall $cid $BetaContext1m
            if (-not $r.Ok -and @(400, 422) -contains $r.Code -and $r.Message -match 'beta|context') {
                $r = Test-ModelCall $cid
                if ($r.Ok) { $classifierNote = '（不带 1M beta 头才成功）' }
            }
            if ($r.Ok) { $classifierModelChosen = $cid; break }
            $tried.Add($cid + '（HTTP ' + $r.Code + '）')
        }
        if ($classifierModelChosen) {
            $d = $classifierModelChosen + $classifierNote
            if ($tried.Count -gt 0) { $d += '；先试过 ' + ($tried -join ', ') }
            Add-TestResult 'pass' '内置安全检查模型' $d
        } else {
            Add-TestResult 'warn' '内置安全检查模型' ('没有可用候选：' + ($tried -join ', '))
        }

        # (c) 工具按需加载
        $tsId = 'toolu_01SelfTestToolSearch0001'
        $tsBody = @{
            model      = $probeModel
            max_tokens = 1024
            tools      = @(
                @{ name = 'tool_search'; description = 'Search deferred tools by keyword and load them.'
                   input_schema = @{ type = 'object'; properties = @{ query = @{ type = 'string' } }; required = @('query') } },
                @{ name = 'get_weather'; description = '查询指定城市的实时天气'; defer_loading = $true
                   input_schema = @{ type = 'object'; properties = @{ city = @{ type = 'string' } }; required = @('city') } }
            )
            messages   = @(
                @{ role = 'user'; content = '北京现在天气怎么样？请先用 tool_search 查找天气工具，再调用它。' },
                @{ role = 'assistant'; content = @(@{ type = 'tool_use'; id = $tsId; name = 'tool_search'; input = @{ query = 'weather' } }) },
                @{ role = 'user'; content = @(@{ type = 'tool_result'; tool_use_id = $tsId; content = @(@{ type = 'tool_reference'; tool_name = 'get_weather' }) }) }
            )
        }
        try {
            $r = Invoke-Gateway 'POST' '/v1/messages?beta=true' $tsBody @{ 'anthropic-beta' = $BetaToolSearch }
            $names = @($r.content | Where-Object { [string]$_.type -eq 'tool_use' } | ForEach-Object { [string]$_.name })
            if ($names -contains 'get_weather') {
                $toolSearchResult = 'on'
                Add-TestResult 'pass' '工具按需加载' 'defer_loading / tool_reference 透传正常'
            } else {
                $toolSearchResult = 'unknown'
                $toolSearchWhy = '请求被接受，但没有展开工具'
                Add-TestResult 'warn' '工具按需加载' ($toolSearchWhy + '（保持 Desktop 默认）')
            }
        } catch {
            $code = Get-StatusCode $_
            $toolSearchResult = 'off'
            if ($code -eq 400 -or $code -eq 422) {
                $toolSearchWhy = (Short (Get-HttpError $_) 50) + '；Desktop 会去掉后重试，但每个会话多一次失败请求'
            } else {
                $toolSearchWhy = (Short (Get-HttpError $_) 50) + '；这类拒绝无法自动降级，请求会直接失败'
            }
            Add-TestResult 'warn' '工具按需加载' ($toolSearchWhy + ' -> 将关闭')
        }

        # (d) 服务端联网搜索
        $wsBody = @{
            model      = $probeModel
            max_tokens = 2048
            tools      = @(@{ type = $WebSearchType; name = 'web_search'; max_uses = 1 })
            messages   = @(@{ role = 'user'; content = '请使用网络搜索查找 Python 编程语言的官方网站，只回答网址。' })
        }
        try {
            $r = Invoke-Gateway 'POST' '/v1/messages?beta=true' $wsBody
            $types = @($r.content | ForEach-Object { [string]$_.type })
            if (($types -contains 'server_tool_use') -and ($types -contains 'web_search_tool_result')) {
                $wsSupported = $true
            } else {
                $wsSupported = $false
                $wsWhy = '请求成功但没有执行搜索'
            }
        } catch {
            $wsSupported = $false
            $wsWhy = Short (Get-HttpError $_) 50
        }
        if ($wsSupported) { Add-TestResult 'pass' '服务端联网搜索' '中转原生支持，无需额外配置' }
        else { Add-TestResult 'warn' '服务端联网搜索' ('不可用（' + $wsWhy + '）') }

        # 本节结论
        if (-not $serverOk -and -not $classifierModelChosen) {
            Note 'Auto 模式的服务端审查和内置安全检查都不可用，将关闭 Auto 模式。请让服务商透传 safeguards，或提供 claude-sonnet-5。'
        } elseif (-not $serverOk) {
            Note ('服务端 Auto 审查不可用，Auto 模式改由内置安全检查（' + $classifierModelChosen + '）把关；若官方已对你的组织停用内置检查，高风险操作会改为请你确认。')
        } elseif (-not $classifierModelChosen) {
            Note '内置安全检查的模型不可用：服务端审查之外的少量操作仍会请求 claude-sonnet-5，中转不认时这些操作会被拦下。'
        }
        if (-not $wsSupported -and -not $WebSearchProvider) {
            Note '中转不支持服务端联网搜索。可申请 Tavily / Brave / Exa 的 Key 后加参数重新运行：-WebSearchProvider tavily -WebSearchKey 你的Key'
        }

        # ========================================================== 5. 测试网络
        Section 5 '测试网络'
        if ($WebFetchCheck -eq 'keep') {
            $webFetchSkip = $false
            $webFetchWhy = '按参数保留 Code 中网页抓取前的域名检查'
            Write-Status 'info' 'api.anthropic.com' '按参数保留域名检查，未测试'
        } elseif ($WebFetchCheck -eq 'skip') {
            $webFetchSkip = $true
            $webFetchWhy = '按参数跳过 Code 中网页抓取前的域名检查'
            Write-Status 'info' 'api.anthropic.com' '按参数跳过域名检查，未测试'
        } else {
            $code = 0
            try {
                $null = Invoke-WebRequest -Uri 'https://api.anthropic.com/api/web/domain_info?domain=example.com' -Method Get -TimeoutSec 10 -UseBasicParsing
                $code = 200
            } catch {
                $code = Get-StatusCode $_
            }
            if ($code -gt 0 -and $code -ne 403) {
                $webFetchSkip = $false
                $webFetchWhy = 'api.anthropic.com 可访问，保留域名检查（与官方一致）'
                Add-TestResult 'pass' 'api.anthropic.com' ('HTTP ' + $code + '，保留 Code 网页抓取前的域名检查')
            } else {
                $how = '无法连接'
                if ($code -eq 403) { $how = 'HTTP 403，所在地区不可用' }
                $webFetchSkip = $true
                $webFetchWhy = 'api.anthropic.com ' + $how + '，跳过域名检查，否则 Code 中网页抓取会全部失败'
                Add-TestResult 'warn' 'api.anthropic.com' ($how + ' -> 将跳过域名检查')
            }
        }
        $dl = 0
        try {
            $null = Invoke-WebRequest -Uri 'https://downloads.claude.ai/' -Method Head -TimeoutSec 10 -UseBasicParsing
            $dl = 200
        } catch {
            $dl = Get-StatusCode $_
        }
        if ($dl -gt 0) {
            Add-TestResult 'pass' 'downloads.claude.ai' 'Cowork 虚拟机与内嵌 Claude CLI 可以下载'
        } else {
            Add-TestResult 'warn' 'downloads.claude.ai' '无法连接'
            Note 'downloads.claude.ai 无法访问：Cowork 会报 Failed to start Claude''s workspace。请放行该域名或改用官方离线安装包（见教程 1.2）。'
        }

        # ========================================================== 6. 生成模型列表
        Section 6 '生成模型列表'
        if ($SkipModels) {
            Write-Status 'skip' '模型列表' '按参数不修改'
            $names = @(Get-ModelNames (Get-Prop $cfg 'inferenceModels'))
            if ($classifierModelChosen -and $names.Count -gt 0 -and $names -notcontains $classifierModelChosen) {
                Note ('现有模型列表里没有 ' + $classifierModelChosen + '。官方要求写了模型列表时，分类器模型也要在列表里。')
            }
        } else {
            if ($HaikuModel) {
                if (-not $okIds.Contains($HaikuModel)) { Stop-Script ('指定的 Haiku 档模型 ' + $HaikuModel + ' 测试不可用。') }
                $haikuId = $HaikuModel
                $haikuWhy = '手动指定'
            } else {
                $h = Select-Best $infos 'haiku'
                if ($h) {
                    $haikuId = $h.Id
                    $haikuWhy = '可用的 Haiku 模型'
                } else {
                    # 没有 Haiku：选响应最快的 Sonnet（其次 Opus）承担标题、摘要等后台小任务
                    $pool = @($infos | Where-Object { $_.Family -eq 'sonnet' -and $_.Id -ne $defaultId })
                    if ($pool.Count -eq 0) { $pool = @($infos | Where-Object { $_.Family -eq 'sonnet' }) }
                    if ($pool.Count -eq 0) { $pool = @($infos | Where-Object { $_.Family -eq 'opus' }) }
                    if ($pool.Count -gt 0) {
                        $fast = $pool | Sort-Object -Property @{ Expression = { if ($latency.ContainsKey($_.Id)) { [long]$latency[$_.Id] } else { [long]::MaxValue } } } |
                            Select-Object -First 1
                        $haikuId = $fast.Id
                    }
                    $haikuWhy = '中转没有可用的 Haiku，由响应最快的模型兼任（后台小任务费用会高一些）'
                }
            }

            if ($KeepAllModels) { $kept = @($okIds) } else { $kept = @(Get-PrunedIds @($okIds)) }
            $must = @($defaultId, $haikuId, $classifierModelChosen) | Where-Object { $_ }
            foreach ($m in $must) { if ($kept -notcontains $m) { $kept += $m } }
            $sortedInfos = @($kept | ForEach-Object { Get-ModelInfo $_ } | Where-Object { $null -ne $_ } |
                Sort-Object -Property @{ Expression = { $FamilyOrder[$_.Family] } }, @{ Expression = 'Rank'; Descending = $true }, @{ Expression = { $_.Id.Length } })
            $order = New-Object System.Collections.Generic.List[string]
            $order.Add($defaultId)
            foreach ($i in $sortedInfos) { if (-not $order.Contains($i.Id)) { $order.Add($i.Id) } }
            foreach ($id in $kept) { if (-not $order.Contains($id)) { $order.Add($id) } }

            $entries = New-Object System.Collections.Generic.List[object]
            foreach ($id in $order) {
                $src = $byId[$id]
                $mi = Get-ModelInfo $id
                $e = [ordered]@{ name = $id }
                $dn = [string](Get-Prop $src 'display_name')
                if ($dn -and $dn -ne $id -and -not ($mi -and $mi.Clean)) { $e['labelOverride'] = $dn }
                $s1m = Get-Prop $src 'supports_1m'
                $maxIn = (Get-Prop $src 'max_input_tokens') -as [long]
                if ($s1m -eq $true -or ($null -ne $maxIn -and $maxIn -ge 1000000)) { $e['supports1m'] = $true }
                $tier = ([string](Get-Prop $src 'anthropic_family_tier')).ToLowerInvariant()
                if ($id -eq $haikuId) {
                    $e['anthropicFamilyTier'] = 'haiku'
                    $e['isFamilyDefault'] = $true
                } elseif ($tier -and $tier -ne 'haiku' -and ($AllowedTiers -contains $tier)) {
                    $e['anthropicFamilyTier'] = $tier
                    if ((Get-Prop $src 'is_family_default') -eq $true) { $e['isFamilyDefault'] = $true }
                }
                $entries.Add($e)
            }

            Write-KV '默认模型' $defaultId 'Green'
            if ($haikuId) { Write-KV 'Haiku 档' ($haikuId + '（' + $haikuWhy + '）') }
            if ($classifierModelChosen) { Write-KV '安全检查' ($classifierModelChosen + '（Auto 模式内置检查）') }
            foreach ($fam in @($FamilyNames.Keys)) {
                $famIds = @($order | Where-Object { $mi2 = Get-ModelInfo $_; $mi2 -and $mi2.Family -eq $fam })
                if ($famIds.Count -gt 0) { Write-Wrapped ('  ' + (Pad $FamilyNames[$fam] 14)) $famIds ', ' 'Gray' }
            }
            $others = @($order | Where-Object { -not (Get-ModelInfo $_) })
            if ($others.Count -gt 0) { Write-Wrapped ('  ' + (Pad '其他' 14)) $others ', ' 'Gray' }
            $dropped = @($okIds | Where-Object { -not $order.Contains($_) })
            if ($dropped.Count -gt 0) { Write-Wrapped ('  ' + (Pad '已去重' 14)) $dropped ', ' 'DarkGray' }
            if ($badIds.Count -gt 0) { Write-Wrapped ('  ' + (Pad '已排除' 14)) @($badIds | ForEach-Object { $_ + '（调用失败）' }) ', ' 'DarkGray' }
            Write-KV '合计' ([string]$entries.Count + ' 个模型，第一个为默认')
        }
    }

    # 离线或指定参数时也需要确定 WebFetch 检查的写法
    if ($null -eq $webFetchSkip) {
        if ($WebFetchCheck -eq 'keep') { $webFetchSkip = $false; $webFetchWhy = '按参数保留 Code 中网页抓取前的域名检查' }
        elseif ($WebFetchCheck -eq 'skip') { $webFetchSkip = $true; $webFetchWhy = '按参数跳过 Code 中网页抓取前的域名检查' }
        elseif ($Offline) {
            $webFetchSkip = $true
            $webFetchWhy = '未测试网络，按稳妥方式跳过域名检查（访问不了 api.anthropic.com 时 Code 中网页抓取会全部失败）'
        }
    }

    # ============================================================== 7. 对比现有配置
    Section 7 '对比现有配置'
    $script:plan = New-Object System.Collections.Generic.List[object]
    function Add-Plan([string]$Key, $Value, [string]$Why) {
        for ($i = $script:plan.Count - 1; $i -ge 0; $i--) { if ($script:plan[$i].Key -eq $Key) { $script:plan.RemoveAt($i) } }
        $script:plan.Add([pscustomobject]@{ Key = $Key; Value = $Value; Why = $Why })
    }
    function Get-Planned([string]$Key) {
        foreach ($p in $script:plan) { if ($p.Key -eq $Key) { return $p } }
        return $null
    }

    # --- Connection
    if ($schemeFixed) { Add-Plan 'inferenceGatewayAuthScheme' $schemeFixed '实测只有这种鉴权方式能用' }
    switch ($ServerAutoModeChecks) {
        'on'  { Add-Plan 'inferenceGatewayAutoModeServerChecks' $true '按参数开启：由中转背后的服务商审查 Auto 模式的高风险操作' }
        'off' { Add-Plan 'inferenceGatewayAutoModeServerChecks' $false '按参数关闭：改用内置安全检查' }
        'auto' {
            if ($serverOk -eq $true) {
                Add-Plan 'inferenceGatewayAutoModeServerChecks' $true '实测中转透传 safeguards / safeguard_results，保持新版默认的服务端审查'
            } elseif ($serverOk -eq $false) {
                Add-Plan 'inferenceGatewayAutoModeServerChecks' $false ('实测不通过（' + (Short $serverWhy 50) + '），关闭以免 Auto 模式卡住约 300 秒或拒绝操作')
            }
        }
    }

    # --- 允许的界面（Allowed surfaces）
    Add-Plan 'desktopHome' 'standard' 'Unified Claude：Chat 与 Cowork 合一（官方默认；值区分大小写）'
    Add-Plan 'isClaudeCodeForDesktopEnabled' $true 'Code 标签页'

    # --- 通用限制（General restrictions）
    Add-Plan 'coworkEgressAllowedHosts' @('*') 'Allow all：不填时网页抓取全拒、沙箱断网'
    if ($classifierModelChosen) {
        Add-Plan 'autoModeClassifierModel' $classifierModelChosen ('内置安全检查的模型（已实测可用' + $classifierNote + '）')
    }
    # Auto 模式：至少一种安全检查可用才开启；都不可用时关闭，避免 Code 新会话默认进入一个会拦截一切的模式
    $finalServer = $null
    $ps = Get-Planned 'inferenceGatewayAutoModeServerChecks'
    if ($ps) { $finalServer = $ps.Value } else { $finalServer = ConvertTo-Native (Get-Prop $cfg 'inferenceGatewayAutoModeServerChecks') }
    $serverWorks = ($serverOk -eq $true) -and ([string]$finalServer -ne 'False')
    if ($Offline -or $serverWorks -or $classifierModelChosen) {
        Add-Plan 'autoModeEnabled' $true 'Auto 模式（Code）+ 自动批准（Cowork）；至少一种安全检查已实测可用'
    } else {
        Add-Plan 'autoModeEnabled' $false '两种安全检查都不可用：关闭 Auto 模式，避免 Code 新会话默认进入会拦截所有操作的模式'
    }
    Add-Plan 'skillCreationEnabled' $true '允许创建、上传技能'
    Add-Plan 'userPluginMarketplacesEnabled' $true '允许添加插件市场'
    Add-Plan 'userPluginUploadsEnabled' $true '允许上传、创建插件'
    Add-Plan 'scheduledTasksEnabled' $true '计划任务'
    Add-Plan 'projectsEnabled' $true 'Projects（项目）'
    if ($EnableProjectCoordinator) {
        Add-Plan 'projectCoordinatorEnabled' $true 'Project coordinator（新功能，第三方模式下是否可用以实测为准）'
    }
    Add-Plan 'keepAwakeEnabled' $true '任务运行时保持唤醒（计划任务需要）'
    Add-Plan 'developerModeEnabled' $true '保留 Developer 菜单（关掉就打不开配置窗口）'
    if ($null -ne $webFetchSkip) { Add-Plan 'skipWebFetchPreflight' $webFetchSkip $webFetchWhy }
    if ($OnlyThirdParty) {
        Add-Plan 'deploymentMode' '3p' 'Deployment mode：只用第三方配置'
        Add-Plan 'disableDeploymentModeChooser' $true '隐藏 Claude.ai 登录选项（兼容旧版本）'
    }

    # --- 工具（Tools）
    switch ($ToolSearch) {
        'on'  { Add-Plan 'toolSearchEnabled' $true '按参数开启工具按需加载' }
        'off' { Add-Plan 'toolSearchEnabled' $false '按参数关闭工具按需加载' }
        'auto' {
            if ($toolSearchResult -eq 'on') {
                Add-Plan 'toolSearchEnabled' $true '实测可用：MCP 工具按需加载，省上下文'
            } elseif ($toolSearchResult -eq 'off') {
                Add-Plan 'toolSearchEnabled' $false ('实测不通过：' + (Short $toolSearchWhy 60))
            }
        }
    }
    $dbt = New-Object System.Collections.Generic.List[string]
    foreach ($t in @(ConvertTo-Native (Get-Prop $cfg 'disabledBuiltinTools'))) {
        if (-not $t) { continue }
        $t = [string]$t
        if ($ResetRestrictions -and @('WebSearch', 'WebFetch') -contains $t) { continue }
        if (-not $dbt.Contains($t)) { $dbt.Add($t) }
    }
    if (-not $NoEnvGuard -and -not $dbt.Contains('Read(//**/.env)')) { $dbt.Add('Read(//**/.env)') }
    if ($dbt.Count -gt 0) { Add-Plan 'disabledBuiltinTools' $dbt.ToArray() '禁止读取 .env 密钥文件（保留你已有的条目）' }

    # --- 内置浏览器（Built-in browser）
    Add-Plan 'builtinBrowserEnabled' $true '内置浏览器（第三方模式下没有 Claude in Chrome，用它替代）'

    # --- 组织指令（Organization instructions）
    $existingInstr = [string](Get-Prop $cfg 'organizationInstructions')
    $instrKept = $false
    if ($PSBoundParameters.ContainsKey('Instructions')) {
        if ($Instructions.Trim()) {
            if ($Instructions.Length -gt 3000) { Stop-Script '组织指令超过 3000 字。' }
            Add-Plan 'organizationInstructions' $Instructions.Trim() '组织指令（追加到所有会话的系统提示）'
        }
    } elseif (-not $existingInstr.Trim()) {
        Add-Plan 'organizationInstructions' $Instructions '组织指令（追加到所有会话的系统提示）'
    } else {
        $instrKept = $true
    }

    # --- Claude.ai 数据导入（保留已有子项）
    $imp = [ordered]@{}
    $oldImp = ConvertTo-Native (Get-Prop $cfg 'claudeAiImport')
    if ($oldImp -is [System.Management.Automation.PSCustomObject]) {
        foreach ($p in $oldImp.PSObject.Properties) { $imp[$p.Name] = $p.Value }
    }
    $imp['enabled'] = $true
    $imp['exportEnabled'] = $true
    Add-Plan 'claudeAiImport' $imp '允许导入、导出会话（对话只存在本机，便于备份迁移）'

    # --- Artifacts
    Add-Plan 'artifactsEnabled' $true 'Artifacts（Beta）：打开和修改设计稿、幻灯片'
    Add-Plan 'artifactsDesignEnabled' $true '允许新建设计稿（Design）'
    Add-Plan 'artifactsSlidesEnabled' $true '允许新建幻灯片（Slides）'
    Add-Plan 'liveArtifactsEnabled' $true 'Live Artifacts：交互页面'

    # --- 扩展（Connectors 分组）
    Add-Plan 'isLocalDevMcpEnabled' $true '允许添加本地 MCP 服务器'
    Add-Plan 'isDesktopExtensionEnabled' $true '允许 .mcpb / .dxt 桌面扩展（第三方模式默认关闭，官方可用）'

    # --- 内置联网搜索
    if ($WebSearchProvider -and $wsSupported -ne $true) {
        $wsHeaders = [ordered]@{}
        if ($WebSearchProvider -eq 'brave') { $wsHeaders['X-Subscription-Token'] = $WebSearchKey }
        if ($WebSearchProvider -eq 'tavily') { $wsHeaders['Authorization'] = 'Bearer ' + $WebSearchKey }
        if ($WebSearchProvider -eq 'exa') { $wsHeaders['x-api-key'] = $WebSearchKey }
        $servers = New-Object System.Collections.Generic.List[object]
        foreach ($s in @(ConvertTo-Native (Get-Prop $cfg 'managedMcpServers'))) {
            if ($null -eq $s) { continue }
            if ([string](Get-Prop $s 'server') -eq 'websearch') { continue }
            $servers.Add($s)
        }
        $servers.Add([ordered]@{
            name       = 'Web search'
            server     = 'websearch'
            provider   = $WebSearchProvider
            headers    = $wsHeaders
            toolPolicy = [ordered]@{ web_search = 'allow' }
        })
        Add-Plan 'managedMcpServers' $servers.ToArray() ('内置联网搜索（' + $WebSearchProvider + '）')
    }

    # --- 模型列表
    if ($null -ne $entries) {
        Add-Plan 'inferenceModels' $entries.ToArray() '实测可用的模型（已去重），最新 Sonnet 为默认，并指定 Haiku 档'
    }

    # --- 额外键
    if ($ExtraJson.Trim()) {
        $extraObj = $null
        try { $extraObj = $ExtraJson | ConvertFrom-Json } catch { Stop-Script ('-ExtraJson 不是合法 JSON：' + $_.Exception.Message) }
        if (-not ($extraObj -is [System.Management.Automation.PSCustomObject])) {
            Stop-Script '-ExtraJson 必须是 JSON 对象，例如 {"artifactsClaudeEnabled":true}'
        }
        foreach ($p in $extraObj.PSObject.Properties) { Add-Plan $p.Name $p.Value '自定义（-ExtraJson）' }
    }

    # --- 限制性设置
    $restrictFound = New-Object System.Collections.Generic.List[object]
    function Test-Restriction([string]$Key, [scriptblock]$IsOn, [string]$Why) {
        $prop = $cfg.PSObject.Properties[$Key]
        if ($null -eq $prop) { return }
        if ($null -ne (Get-Planned $Key)) { return }
        $v = ConvertTo-Native $prop.Value
        if (& $IsOn $v) { $restrictFound.Add([pscustomobject]@{ Key = $Key; Value = $prop.Value; Why = $Why }) }
    }
    Test-Restriction 'deploymentMode' { param($v) [string]$v -eq '1p' } '应用以 Claude.ai 账号模式启动，第三方配置不生效'
    Test-Restriction 'disableDesktopLocalSessions' { param($v) [string]$v -eq 'True' } '本机 Code 会话被关闭'
    Test-Restriction 'claudeCodeProcessWrapperEnabled' { param($v) [string]$v -eq 'True' } 'Code 需经企业启动器启动，未配置时无法启动'
    Test-Restriction 'allowedWorkspaceFolders' { param($v) $true } '可使用的文件夹受限'
    Test-Restriction 'blockReadsOutsideWorkingDirectories' { param($v) [string]$v -eq 'True' } 'Code 不能读取工作目录以外的文件'
    Test-Restriction 'disableBypassPermissionsMode' { param($v) [string]$v -eq 'True' } '没有"跳过确认"模式'
    Test-Restriction 'disableBundledSkills' { param($v) [string]$v -eq 'True' } '自带技能和工作流（如 deep-research）被关闭'
    Test-Restriction 'skillScanningEnabled' { param($v) [string]$v -eq 'True' } '技能需先通过安全扫描'
    Test-Restriction 'builtinToolPolicy' { param($v) $true } '部分工具每次调用都要确认'
    Test-Restriction 'remoteFileDownloads' { param($v) [string]$v -ne 'all' } '从 SSH / WSL 下载文件受限'
    Test-Restriction 'disableNonessentialServices' { param($v) [string]$v -eq 'True' } 'Artifact 交互预览、连接器图标被关闭'
    Test-Restriction 'mcpPersistentAlwaysAllowEnabled' { param($v) [string]$v -eq 'False' } 'MCP 工具不能"始终允许"'
    Test-Restriction 'builtinBrowserDefaultDomainPolicy' { param($v) [string]$v -eq 'block' } '内置浏览器只允许白名单网站'
    Test-Restriction 'modelCatalogEnabled' { param($v) [string]$v -eq 'False' } '模型显示名和 Effort 选项可能不全'
    Test-Restriction 'coworkTabEnabled' { param($v) [string]$v -eq 'False' } '旧键，旧版本上会关闭 Cowork'
    Test-Restriction 'chatTabEnabled' { param($v) [string]$v -eq 'False' } '旧键，旧版本上会关闭 Chat'
    $removals = New-Object System.Collections.Generic.List[object]
    if ($ResetRestrictions) { foreach ($x in $restrictFound) { $removals.Add($x) } }

    # --- 计算差异（完整比较取值，不截断）
    $changes = New-Object System.Collections.Generic.List[object]
    $same = New-Object System.Collections.Generic.List[object]
    foreach ($item in $script:plan) {
        $prop = $cfg.PSObject.Properties[$item.Key]
        $old = $null
        if ($prop) { $old = $prop.Value }
        $row = [pscustomobject]@{ Key = $item.Key; Old = $old; HadValue = ($null -ne $prop); New = $item.Value; Why = $item.Why }
        if ((Get-Canon $old) -eq (Get-Canon $item.Value)) { $same.Add($row) } else { $changes.Add($row) }
    }

    # --- 显示
    if ($changes.Count -gt 0) {
        Write-Host ('  需要修改 ' + $changes.Count + ' 项') -ForegroundColor White
        foreach ($c in $changes) {
            Write-Host ('    ' + (Pad $c.Key 38)) -NoNewline
            if ($c.Key -eq 'inferenceModels') {
                Write-Host (Get-ModelDiffText $c.Old $c.New) -ForegroundColor Green
            } else {
                $oldText = '未设置'
                if ($c.HadValue) { $oldText = Format-Value (ConvertTo-Native $c.Old) 30 }
                Write-Host $oldText -ForegroundColor DarkGray -NoNewline
                Write-Host '  ->  ' -ForegroundColor DarkGray -NoNewline
                Write-Host (Format-Value $c.New 40) -ForegroundColor Green
            }
            Write-Host ('    ' + (' ' * 38) + $c.Why) -ForegroundColor DarkGray
        }
    } else {
        Write-Status 'pass' '推荐设置均已生效' ('共 ' + $same.Count + ' 项，无需修改')
    }
    if ($same.Count -gt 0) {
        Write-Host ''
        if ($ShowAll) {
            Write-Host ('  已是推荐值 ' + $same.Count + ' 项') -ForegroundColor White
            foreach ($s in $same) {
                Write-Host ('    ' + (Pad $s.Key 38)) -NoNewline
                if ($s.Key -eq 'inferenceModels') {
                    Write-Host ([string](@(Get-ModelNames $s.New).Count) + ' 个模型') -ForegroundColor DarkGray
                } else {
                    Write-Host (Format-Value $s.New 40) -ForegroundColor DarkGray
                }
            }
        } else {
            Write-Host ('  已是推荐值 ' + $same.Count + ' 项（加 -ShowAll 查看取值）') -ForegroundColor White
            Write-Wrapped '    ' @($same | ForEach-Object { $_.Key }) ', ' 'DarkGray'
        }
    }
    if ($instrKept) {
        Write-Host ''
        Write-Status 'info' '组织指令' '已有内容，保持不变（需要修改时用 -Instructions 参数）'
    }
    if ($restrictFound.Count -gt 0) {
        Write-Host ''
        if ($ResetRestrictions) {
            Write-Host ('  将删除 ' + $restrictFound.Count + ' 项限制性设置') -ForegroundColor White
        } else {
            Write-Host ('  发现 ' + $restrictFound.Count + ' 项限制性设置（加 -ResetRestrictions 可清除）') -ForegroundColor Yellow
        }
        foreach ($x in $restrictFound) {
            Write-Host ('    ' + (Pad $x.Key 38)) -NoNewline
            Write-Host ((Format-Value $x.Value 20) + '：' + $x.Why) -ForegroundColor DarkGray
        }
        if (-not $ResetRestrictions) { Note ('有 ' + $restrictFound.Count + ' 项限制性设置会让体验与官方不一致，加 -ResetRestrictions 重新运行可清除。') }
    }
    $sshList = @(ConvertTo-Native (Get-Prop $cfg 'sshHostAllowlist'))
    if ($sshList -contains '*') {
        Note 'sshHostAllowlist 包含 *：推理凭据会发给你连接的任意 SSH 主机，建议改为具体主机名（脚本不自动修改）。'
    }
    if ($dbt -contains 'WebSearch' -or $dbt -contains 'WebFetch') {
        Note 'disabledBuiltinTools 禁用了 WebSearch / WebFetch，联网搜索或网页抓取不可用（加 -ResetRestrictions 可移除）。'
    }
    if ($null -ne (Get-Prop $cfg 'inferenceMaxTokensPerWindow')) {
        Note '已设置用量上限 inferenceMaxTokensPerWindow，达到上限后会暂停使用（脚本不修改）。'
    }

    # ============================================================== 8. 写入配置
    Section 8 '写入配置'
    $writeState = 'none'
    $script:Backup = $null
    $reopened = $false
    if ($changes.Count -eq 0 -and $removals.Count -eq 0) {
        Write-Status 'pass' '配置已是推荐值，无需写入' 'Claude Desktop 无需关闭或重启'
    } elseif ($DryRun) {
        $writeState = 'dryrun'
        Write-Status 'skip' ('预览模式：' + $changes.Count + ' 项修改、' + $removals.Count + ' 项删除未写入') '去掉 -DryRun 再运行即可写入'
    } else {
        $writeState = 'written'
        $script:ToWrite = @($changes)
        $script:ToRemove = @($removals)
        Close-Desktop
        $script:Backup = Update-Config $cfgFile {
            param($c)
            $style = Get-FileStyle $c
            foreach ($item in $script:ToWrite) {
                $v = Encode-ForFile $item.New $style.ObjAsString $style.BoolAsString
                $c | Add-Member -NotePropertyName $item.Key -NotePropertyValue $v -Force
            }
            foreach ($r in $script:ToRemove) { $c.PSObject.Properties.Remove($r.Key) }
        } {
            param($c)
            foreach ($item in $script:ToWrite) {
                if ($null -eq $c.PSObject.Properties[$item.Key]) { return $false }
            }
            foreach ($r in $script:ToRemove) {
                if ($null -ne $c.PSObject.Properties[$r.Key]) { return $false }
            }
            return $true
        }
        $removedText = ''
        if ($removals.Count -gt 0) { $removedText = '，删除 ' + $removals.Count + ' 项' }
        Write-Status 'pass' ('已写入 ' + $changes.Count + ' 项' + $removedText) '写入后校验通过'
        $reopened = Open-Desktop
    }

    # ============================================================== 结果汇总
    $cnt = @{ pass = 0; warn = 0; fail = 0; skip = 0; info = 0 }
    foreach ($t in $script:TestResults) { if ($cnt.ContainsKey($t.Kind)) { $cnt[$t.Kind] += 1 } }
    $line = '=' * $script:UiWidth
    Write-Host ''
    Write-Host $line -ForegroundColor Cyan
    Write-Host '  结果汇总' -ForegroundColor White
    Write-Host ('  ' + ('-' * ($script:UiWidth - 2))) -ForegroundColor DarkGray
    if ($script:TestResults.Count -gt 0) {
        $testColor = 'Green'
        if ($cnt['warn'] -gt 0) { $testColor = 'Yellow' }
        if ($cnt['fail'] -gt 0) { $testColor = 'Red' }
        Write-KV '实测' ('通过 ' + $cnt['pass'] + '，注意 ' + $cnt['warn'] + '，失败 ' + $cnt['fail']) $testColor
    } else {
        Write-KV '实测' '未进行（离线模式）' 'DarkGray'
    }
    Write-KV '设置' ('修改 ' + $changes.Count + ' 项，删除 ' + $removals.Count + ' 项，已是推荐值 ' + $same.Count + ' 项')
    switch ($writeState) {
        'written' {
            $w = '已备份并写入'
            if ($reopened) { $w += '，Claude Desktop 已重新打开' }
            Write-KV '配置文件' $w 'Green'
        }
        'dryrun'  { Write-KV '配置文件' '未修改（预览模式）' 'Yellow' }
        default   { Write-KV '配置文件' '未修改（已是推荐值，Claude Desktop 未重启）' 'Green' }
    }
    if ($script:Backup) { Write-KV '备份' $script:Backup }

    $attention = New-Object System.Collections.Generic.List[string]
    foreach ($t in $script:TestResults) {
        if ($t.Kind -eq 'warn' -or $t.Kind -eq 'fail') { $attention.Add($t.Label + '：' + $t.Detail) }
    }
    foreach ($n in $script:Notes) { $attention.Add($n) }
    if ($attention.Count -gt 0) {
        Write-Host ''
        Write-Host '  需要关注' -ForegroundColor Yellow
        $k = 0
        foreach ($a in $attention) { $k++; Write-Host ('    ' + $k + '. ' + $a) -ForegroundColor Yellow }
    }

    Write-Host ''
    Write-Host '  下一步' -ForegroundColor White
    $steps = New-Object System.Collections.Generic.List[string]
    if ($writeState -eq 'dryrun') { $steps.Add('确认上面的修改无误后，去掉 -DryRun 再运行一次即可写入。') }
    if ($writeState -eq 'written') {
        if (-not $reopened) { $steps.Add('手动打开 Claude Desktop。') }
        $steps.Add('在登录界面选择使用第三方配置启动（不要登录 Anthropic 账号）；Developer 菜单不见了就再执行一次 Help -> Troubleshooting -> Enable Developer Mode。')
        $steps.Add('打开 Developer -> Configure Third-Party Inference，在 Connection、Capabilities 等分组核对设置。')
    }
    $steps.Add('按教程第 7 章做功能验收（联网搜索、网页抓取、内置浏览器、计划任务、Code 的 Auto 模式等）。')
    $steps.Add('中转增减模型、更换线路或 Claude Desktop 大版本更新后，重新运行本脚本。')
    $k = 0
    foreach ($s in $steps) { $k++; Write-Host ('    ' + $k + '. ' + $s) -ForegroundColor Gray }
    if ($writeState -eq 'written' -and $script:Backup) {
        Write-Host ''
        Write-Host '  恢复到本次运行之前的配置（先完全退出 Claude Desktop）' -ForegroundColor White
        Write-Host ("    Copy-Item '" + $script:Backup + "' '" + $cfgFile.FullName + "' -Force") -ForegroundColor DarkGray
    }
    Write-Host $line -ForegroundColor Cyan
} catch {
    if (-not $script:StopRequested) {
        # 未预料的错误：显示原因和出错位置，而不是让窗口一闪而过
        $script:ExitCode = 1
        Write-Host ''
        Write-Host ('  [错误] 脚本意外中止：' + $_.Exception.Message) -ForegroundColor Red
        if ($_.InvocationInfo -and $_.InvocationInfo.PositionMessage) {
            Write-Host $_.InvocationInfo.PositionMessage -ForegroundColor DarkGray
        }
        Write-Host '  如果错误发生在写入阶段，脚本已尝试恢复备份；也可以用之前打印的 Copy-Item 命令手动恢复。' -ForegroundColor Yellow
    }
} finally {
    Wait-BeforeClose
}

# 退出码：写入 $LASTEXITCODE 供调用者查看。只有用 -File 专门启动本脚本的进程才调用 exit 返回退出码，
# 这时结束的只是那个为脚本启动的进程（且已在上面暂停过），不会关闭你原来的终端
$global:LASTEXITCODE = $script:ExitCode
if ($script:Launch -and $script:Launch.ViaFile -and -not $script:Launch.NoExit) { exit $script:ExitCode }
