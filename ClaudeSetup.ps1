<#
ClaudeSetup.ps1 5.19.63 | Claude Desktop 本机与 Hyper-V 部署 | Windows PowerShell 5.1 x64
提示“禁止运行脚本”时，请双击同目录的 ClaudeSetup.cmd 启动，不更改系统执行策略。
用日常登录账户以管理员身份运行。脚本放在共享区外，安装需官方 MSIX，测试需同目录原版 test_gateway.py 2.3。
虚拟机：1 → 1 用 Windows 11 x64 ISO 安装并绑定账户，正常关机后选 1 → 2 部署 Claude。
主机 10 → 1 发布本机输入优先的 RemoteApp 单窗口，10 → 2 改用虚拟机语言栏。两者均可按 Ctrl+Alt+I 使用本机输入框。使用受管内部网卡和 Windows 的远程登录提示。10 → 3 保留增强会话快捷方式，10 → 5 撤销来宾发布。脚本升级后首次双击快捷方式会请求一次 UAC，自动更新来宾启动器。单窗口会话在会话内映射 Z 盘，剪贴板双向同步文本、图片、截图和文件（切换到 Claude 窗口时才把本机复制的文件送入来宾，离开窗口后恢复本机剪贴板）；当前聊天的 outputs 自动同步到共享区 Z:\Output（在 Claude 中点开哪个聊天，就换成哪个聊天的文件），下载也指向那里。
日常连接：5 → 7、5 → 21 均可启动或重连增强会话，复用绑定账户的桌面，自动断开旧的连接窗口，强制交互策略仍生效。首次共享请用 5 → 6。连接后自动恢复已授权的 Z 盘并尝试启用主机 HTTP 代理（127.0.0.1:10808）。
已注销或开机未登录时，确认无人登录且没有断开的用户会话后，脚本会恢复来宾开机自动登录并请求一次正常重启。来宾后台服务会短暂中断。
5 → 13 修复本机与来宾的剪贴板同步，必要时仅重连此 VMConnect 窗口。5 → 23 保留原键鼠与连接修复。
本机：1 → 3 安装，6 配置工作区与磁盘。主机 D:\Claude\Workspace\Projects 对应来宾 Z:\Projects。
使用：在目标桌面首次应用 Gateway 后，主机选 2 设置、3 测试，均可选虚拟机或本机。来宾测试缺少 Python 3.8+ 时自动安装。
选 4 测试 Cowork（虚拟机、本机或双端）。验收虚拟机前会自动连接 RDP 增强会话。请在 Cowork 中核对并授权测试目录，无法自动发送时按提示操作。主机 5 → 6 配置共享，5 → 22 管理代理，7 查看状态，8 卸载与清理。
注意：主机脚本含预设密码，请勿外传。来宾可读写整个工作区。联网测试可能计费。
#>
[CmdletBinding()]
param(
    [ValidateSet('Menu', 'Install', 'SetupGateway', 'CheckGatewayConfig', 'EnableCowork', 'HyperV', 'DeployA', 'AutoWin11', 'Win11Credential', 'TestGateway', 'NativeSettings', 'GuestStart', 'GuestMap', 'GuestDisconnect', 'GuestCheck', 'GuestMcp', 'GuestMcpCheck', 'GuestMcpCheckUI', 'GuestSkill', 'GuestSkillFull', 'GuestSkillCheck', 'GuestSetupMenu', 'GuestTestMenu', 'GuestCowork', 'GuestUninstall', 'CoworkUI', 'GuestBind', 'GuestBindAuto', 'Status', 'Uninstall', 'Shortcut', 'OpenVMClaude', 'GuestFocus', 'OpenRemoteApp', 'BootRemoteApp', 'PublishRemoteApp')]
    [string]$Action = 'Menu',

    # 安装：离线包路径（相对路径按脚本文件夹解析）；不填时自动找脚本文件夹里版本最高、架构匹配的 .msix
    [string]$MsixPath,
    [string]$IsoPath,
    [ValidateSet('Auto','Professional','Enterprise','Education')][string]$WindowsEdition = 'Auto',
    [ValidateRange(1,65535)][int]$WindowsImageIndex,
    [switch]$AcceptWindowsLicense,
    [switch]$Guest,
    [Alias('Profile')][ValidateSet('Claude-3p','Claude')][string]$ClaudeProfile = 'Claude-3p',
    [string]$ConfigDir,

    # 虚拟机：手动指定 C 盘上的 vm_bundles 路径（自动查找失败时用）
    [string]$Source,

    # 传给 setup-claude-desktop.ps1（SetupGateway）或 test_gateway.py（TestGateway）的额外参数
    [string]$ExtraArgs,

    # 强制原生运行设置脚本，跳过主机的集合兼容处理。
    [switch]$NativeSetup,

    # 内部使用：表示本进程是提权后重新启动的
    [switch]$Elevated,
    # 仅供 RemoteApp 快捷方式按需选用来宾语言栏
    [switch]$GuestIme
)

$ErrorActionPreference = 'Stop'
$script:SetupVersion = '5.19.63'
# 来宾 RemoteApp 启动器版本。变化后，桌面快捷方式首次启动会请求一次 UAC 并自动同步。
$script:LauncherVersion = '5.19.47.0'
$BoundArgs    = $PSBoundParameters
$ScriptDir    = $PSScriptRoot
$Workspace    = 'D:\Claude\Workspace'
$HvName       = 'ClaudeDesk'
$HvRoot       = 'D:\Claude\HyperV\ClaudeDesk'
$OsDisk       = "$HvRoot\Disks\Windows11.vhdx"
$SwitchId     = 'ClaudeDesk-Private'
$script:RemoteTargetPattern='(?!0{32})[0-9a-f]{32}\|(?!0{12})[a-f0-9]{12}\|[a-z0-9_-]{1,15}\\[\p{L}\p{N}._ -]{1,20}'
$ShareName    = 'ClaudeWork$'
$script:InitialKey = $env:GATEWAY_API_KEY
$script:KeyScope = $null
$script:SessionKey = $null
$script:Baseline = $null
$script:RestartRequired = $false
$script:HostReboot = $false
$LogDir       = Join-Path $ScriptDir 'logs'
$PkgName      = 'Claude'
$PkgFamily    = 'Claude_pzs8sxrjxfjjc'
$PkgDataDir   = Join-Path $env:LOCALAPPDATA "Packages\$PkgFamily"
$ProfileNames = @('Claude', 'Claude-3p')
$SetupScript  = Join-Path $ScriptDir 'setup-claude-desktop.ps1'
$TestScript   = Join-Path $ScriptDir 'test_gateway.py'
$SetupSha256  = 'c21b621972c3184acd2e959cd5240e0d72d7df7b0750f938eb6b7f8bb821a65d'
$TestSha256   = '93c277a0db636cd8fdfdf6d4d5a094dfd5d0635935a80c1e6ad2206ad3a7cc56'
# ====================================================================== 输出
function Write-Step([string]$Message) { Write-Host "`n==> $Message" -ForegroundColor Cyan }
function Write-Ok([string]$Message)   { Write-Host "    $Message" -ForegroundColor Green }
function Write-Note([string]$Message) { Write-Host "    $Message" -ForegroundColor Yellow }
function Write-Info([string]$Message) { Write-Host "    $Message" }
function Write-Next([string]$Message) { Write-Host "`n下一步：$Message" -ForegroundColor Yellow }
function Confirm-NumberCode([string]$Message) {
    # 删除和共享需逐次确认，单选菜单编号或直接回车均不授权。
    $code=[string](Get-Random -Minimum 100000 -Maximum 1000000)
    return ((Read-Host "$Message。请输入确认码 $code，其他输入取消") -ceq $code)
}
function Format-GB([double]$Bytes)    { '{0:N1} GB' -f ($Bytes / 1GB) }

# ====================================================================== 进程与权限
function Test-IsAdmin {
    $p = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
    $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-PowerShellExe {
    $wow = [Environment]::Is64BitOperatingSystem -and -not [Environment]::Is64BitProcess
    $sysDir = if ($wow) { 'Sysnative' } else { 'System32' }
    Join-Path $env:WINDIR "$sysDir\WindowsPowerShell\v1.0\powershell.exe"
}

# 32 位 PowerShell 或 PowerShell 7 里 Appx 相关命令不可靠，需要换成 64 位 Windows PowerShell 5.1
function Test-NeedsHostSwitch {
    ([Environment]::Is64BitOperatingSystem -and -not [Environment]::Is64BitProcess) -or ($PSVersionTable.PSEdition -eq 'Core')
}

function ConvertTo-ArgString {
    $parts = New-Object System.Collections.Generic.List[string]
    foreach ($k in @($BoundArgs.Keys)) {
        if ($k -notin @('MsixPath','IsoPath','WindowsEdition','WindowsImageIndex','AcceptWindowsLicense','Guest','Source','ClaudeProfile','ExtraArgs','ConfigDir','NativeSetup','GuestIme')) { continue }
        $v = $BoundArgs[$k]
        $argName = if ($k -eq 'ClaudeProfile') { 'Profile' } else { $k }
        if ($v -is [System.Management.Automation.SwitchParameter]) {
            if ($v.IsPresent) { $parts.Add("-$argName") }
        } else {
            $s = [string]$v
            if ($s.EndsWith('\')) { $s += '.' }
            $parts.Add("-$argName")
            $parts.Add('"' + ($s -replace '(\\*)"', '$1$1\"') + '"')
        }
    }
    $parts -join ' '
}

# 重新启动本脚本：-AsAdmin 时弹出 UAC、在新的管理员窗口里运行；-NoWait 时不等它结束。返回子进程的退出码。
function Start-Self([string]$ActionName, [switch]$AsAdmin, [switch]$NoWait) {
    $argStr = ('-NoProfile -ExecutionPolicy Bypass -File "{0}" -Action {1} {2}' -f $PSCommandPath, $ActionName, (ConvertTo-ArgString)).Trim()
    if ($ActionName -in 'OpenVMClaude','BootRemoteApp','PublishRemoteApp') { $argStr = '-WindowStyle Minimized '+$argStr }
    if ($AsAdmin) { $argStr += ' -Elevated' }
    $exe = Get-PowerShellExe
    $p = $null
    if ($AsAdmin) {
        try {
            if ($NoWait) {
                Start-Process -FilePath $exe -ArgumentList $argStr -Verb RunAs | Out-Null
                return 0
            }
            $p = Start-Process -FilePath $exe -ArgumentList $argStr -Verb RunAs -Wait -PassThru
        } catch {
            throw '没有获得管理员授权，脚本没有运行。本脚本需要以管理员身份运行。'
        }
    } else {
        $p = Start-Process -FilePath $exe -ArgumentList $argStr -NoNewWindow -Wait -PassThru
    }
    try { return [int]$p.ExitCode } catch { return $null }
}

# 等待某个条件成立；期间按 0 可以停止等待。返回 $true 表示条件已成立。
function Wait-Until([scriptblock]$Condition, [int]$TimeoutMinutes, [string]$Text, [scriptblock]$OnCancel) {
    Write-Info ("{0}（最多 {1} 分钟，按 0 停止等待）" -f $Text, $TimeoutMinutes)
    try { while ([Console]::KeyAvailable) { [void][Console]::ReadKey($true) } } catch { }
    $deadline = (Get-Date).AddMinutes($TimeoutMinutes)
    $tick = 0
    while ((Get-Date) -lt $deadline) {
        $ok = $false
        $ok = [bool](& $Condition)
        if ($ok) { Write-Host ''; return $true }
        try {
            if ([Console]::KeyAvailable) {
                $k = [Console]::ReadKey($true)
                if ($k.Key -in [ConsoleKey]::D0,[ConsoleKey]::NumPad0) {
                    if ($OnCancel) { & $OnCancel }
                    Write-Host ''
                    return $false
                }
            }
        } catch { }
        Start-Sleep -Seconds 3
        $tick++
        if ($OnCancel -and $tick % 5 -eq 0) { Write-Info "$Text，已等待约 $($tick*3) 秒。" }
        elseif (!$OnCancel -and $tick % 20 -eq 0) { Write-Info "主机仍在接收虚拟机验收结果，已等待约 $($tick*3) 秒。" }
    }
    Write-Host ''
    return $false
}

# ====================================================================== 路径
function Resolve-FromScriptDir([string]$Path) {
    if ([string]::IsNullOrWhiteSpace($Path)) { return $null }
    $p = [Environment]::ExpandEnvironmentVariables($Path.Trim().Trim('"'))
    if (-not [IO.Path]::IsPathRooted($p)) { $p = Join-Path $ScriptDir $p }
    $full = [IO.Path]::GetFullPath($p)
    if ($full.Length -gt 3) { $full = $full.TrimEnd('\') }
    $full
}

function Test-IsUnder([string]$Child, [string]$Parent) {
    if (-not $Child -or -not $Parent) { return $false }
    ($Child.TrimEnd('\') + '\').StartsWith($Parent.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase)
}

function Test-Exists([string]$Path) {
    if (-not $Path) { return $false }
    [bool](Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue)
}

function Test-DirHasContent([string]$Path) {
    [bool](Get-ChildItem -LiteralPath $Path -Force -ErrorAction SilentlyContinue | Select-Object -First 1)
}

function Get-LinkInfo([string]$Path) {
    $item = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    if (-not $item) { return [pscustomobject]@{ Exists = $false; IsLink = $false; Target = $null } }
    $isLink = [bool]($item.Attributes -band [IO.FileAttributes]::ReparsePoint)
    $target = $null
    if ($isLink) {
        if ($item.PSObject.Properties['LinkTarget']) { $target = $item.LinkTarget }
        if (-not $target -and $item.PSObject.Properties['Target']) { $target = @($item.Target)[0] }
    }
    [pscustomobject]@{ Exists = $true; IsLink = $isLink; Target = $target }
}

# 公共路径检查。逐级读属性，拒绝挂载点、联接及符号链接，不展开目标。
function Assert-PlainPath([string]$Path) {
    if ($Path -notmatch '^[CD]:\\' -or $Path.Substring(3) -match '[:/]|(^|\\)\.\.?(\\|$)|[ .](\\|$)') { throw "不支持的路径 $Path" }
    $p = $Path.Substring(0,3)
    foreach ($part in $Path.Substring(3).Split('\')) {
        if (!$part) { continue }
        $p = $p.TrimEnd('\') + '\' + $part
        if ($p.Length -ge 240 -and ('ClaudeSetup55.FileGuard' -as [type])) {
            [void][ClaudeSetup55.FileGuard]::Inspect($p,$true)
            continue
        }
        try { $attr = [IO.File]::GetAttributes($p) }
        catch [IO.FileNotFoundException] { return }
        catch [IO.DirectoryNotFoundException] { return }
        if (($attr -band 1024) -or !($attr -band 16)) {
            throw "路径不是普通目录，已停止。请先备份并单独处理旧联接或文件 $p"
        }
    }
}
function New-PlainFolder([string]$Path) {
    Assert-PlainPath $Path
    [void][IO.Directory]::CreateDirectory($Path)
    Assert-PlainPath $Path
}
# Windows 句柄校验。用同一个句柄核对最终路径、文件 ID 和内容时间，再标记删除。
# 不使用路径递归删除，不接管权限。深度清理对已核验只读文件使用句柄删除标志，不重写权限。调用失败一律保留并报告。
function Initialize-FileGuard {
    if ('ClaudeSetup55.FileGuard' -as [type]) { return }
    Add-Type -TypeDefinition @'
using System;
using System.Text;
using System.IO;
using System.ComponentModel;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

namespace ClaudeSetup55 {
    public static class FileGuard {
        [StructLayout(LayoutKind.Sequential)]
        private struct Info {
            public uint Attr, CreatedLo, CreatedHi, AccessLo, AccessHi, WriteLo, WriteHi;
            public uint Volume, SizeHi, SizeLo, Links, IndexHi, IndexLo;
        }
        [DllImport("kernel32.dll", CharSet=CharSet.Unicode, ExactSpelling=true, SetLastError=true)]
        private static extern SafeFileHandle CreateFileW(string path, uint access, uint share, IntPtr security, uint disp, uint flags, IntPtr template);
        [DllImport("kernel32.dll", SetLastError=true)]
        private static extern bool GetFileInformationByHandle(SafeFileHandle h, out Info i);
        [DllImport("kernel32.dll", CharSet=CharSet.Unicode, ExactSpelling=true, SetLastError=true)]
        private static extern uint GetFinalPathNameByHandleW(SafeFileHandle h, StringBuilder s, uint size, uint flags);
        [DllImport("kernel32.dll", SetLastError=true)]
        private static extern bool SetFileInformationByHandle(SafeFileHandle h, int cls, ref byte data, uint size);
        [DllImport("kernel32.dll", EntryPoint="SetFileInformationByHandle", ExactSpelling=true, SetLastError=true)]
        private static extern bool SetDispositionEx(SafeFileHandle h, int cls, ref uint data, uint size);
        private static void Fail(string p) {
            int err = Marshal.GetLastWin32Error();
            throw new IOException(p+" / Win32 "+err+" "+new Win32Exception(err).Message);
        }
        // 深层 Cowork 会话容易超过 .NET Framework 默认的 MAX_PATH。扩展前缀只交给 Win32，
        // 清单仍保存绝对 DOS 路径。拒绝相对段、双分隔符、流、尾随空格和句点。
        private static bool Canonical(string path) {
            if (String.IsNullOrEmpty(path) || path.Length<4 || path.Length>=32760 || path[1]!=':' || path[2]!='\\' ||
                path.IndexOf(':',2)>=0 || path.IndexOf('/')>=0 || path.IndexOf('\0')>=0) return false;
            if (path.Length<240) return String.Equals(Path.GetFullPath(path),path,StringComparison.OrdinalIgnoreCase);
            foreach (string part in path.Substring(3).Split('\\'))
                if (part.Length==0 || part.EndsWith(".") || part.EndsWith(" ")) return false;
            return true;
        }
        private static string Native(string p) { return p.Length<240 ? p : @"\\?\"+p; }
        public static string Parent(string p) { return p.Substring(0,p.LastIndexOf('\\')); }
        [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)]
        private struct Found {
            public uint Attr, CreatedLo, CreatedHi, AccessLo, AccessHi, WriteLo, WriteHi, SizeHi, SizeLo, Reserved0, Reserved1;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst=260)] public string Name;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst=14)] public string ShortName;
        }
        [DllImport("kernel32.dll", CharSet=CharSet.Unicode, ExactSpelling=true, SetLastError=true)]
        private static extern IntPtr FindFirstFileW(string pattern, out Found data);
        [DllImport("kernel32.dll", CharSet=CharSet.Unicode, ExactSpelling=true, SetLastError=true)]
        private static extern bool FindNextFileW(IntPtr search, out Found data);
        [DllImport("kernel32.dll", SetLastError=true)]
        private static extern bool FindClose(IntPtr search);
        public sealed class Entry {
            public string Name, FullName, Extension, BaseName;
            public FileAttributes Attributes;
            public long Length;
        }
        public static Entry[] Children(string root, string dir) {
            ValidateRoot(root,dir);
            var list=new System.Collections.Generic.List<Entry>();
            Found item;
            IntPtr h=FindFirstFileW(@"\\?\"+dir+@"\*",out item);
            if (h==new IntPtr(-1)) {
                if (Marshal.GetLastWin32Error()==2) return list.ToArray();
                Fail(dir);
            }
            try {
                do {
                    if (item.Name=="." || item.Name=="..") continue;
                    string p=dir+@"\"+item.Name;
                    if (!Canonical(p)) throw new IOException("名称或长度异常 "+p);
                    var e=new Entry();
                    e.Name=item.Name; e.FullName=p; e.Attributes=(FileAttributes)item.Attr;
                    e.Length=((long)item.SizeHi<<32)|item.SizeLo;
                    int dot=item.Name.LastIndexOf('.');
                    e.Extension=dot<0 ? "" : item.Name.Substring(dot);
                    e.BaseName=dot<0 ? item.Name : item.Name.Substring(0,dot);
                    list.Add(e);
                } while (FindNextFileW(h,out item));
                if (Marshal.GetLastWin32Error()!=18) Fail(dir);
            } finally { FindClose(h); }
            return list.ToArray();
        }
        private static string Check(string path, bool dir, string expected, bool remove) {
            if (!Canonical(path))
                throw new IOException("非规范路径 "+path);
            if (remove && String.IsNullOrEmpty(expected))
                throw new IOException("未授权的删除路径");
            uint access = remove ? 0x10080u : 0x80u;
            uint share = remove ? (dir ? 3u : 1u) : 7u;
            using (SafeFileHandle h = CreateFileW(Native(path),access,share,IntPtr.Zero,3,0x02200000,IntPtr.Zero)) {
                if (h.IsInvalid) Fail(path);
                Info i;
                if (!GetFileInformationByHandle(h,out i)) Fail(path);
                if ((i.Attr & 1024)!=0 || ((i.Attr & 16)!=0)!=dir || (!dir && i.Links!=1))
                    throw new IOException("拒绝链接或类型不符的条目 "+path);
                var buf = new StringBuilder(Math.Max(512,path.Length+16));
                uint n=GetFinalPathNameByHandleW(h,buf,(uint)buf.Capacity,0);
                if (n==0) Fail(path);
                if (n>=buf.Capacity) throw new IOException("实际路径异常或过长 "+path);
                if (!String.Equals(buf.ToString(),@"\\?\"+path,StringComparison.OrdinalIgnoreCase))
                    throw new IOException("最终路径发生变化 "+path);
                string token=String.Format("{0:X8}-{1:X8}{2:X8}-{3:X8}{4:X8}",i.Volume,i.IndexHi,i.IndexLo,i.CreatedHi,i.CreatedLo);
                if (!dir) token+=String.Format("-{0:X8}{1:X8}-{2:X8}{3:X8}",i.WriteHi,i.WriteLo,i.SizeHi,i.SizeLo);
                if (!dir && (i.Attr & 1)!=0) token+="-RO";
                if (remove) {
                    if (!String.Equals(expected,token,StringComparison.Ordinal)) throw new IOException("对象已变化，保留 "+path);
                    if (!dir && (i.Attr & 1)!=0) {
                        // FileDispositionInfoEx: DELETE | IGNORE_READONLY_ATTRIBUTE. No ACL changes.
                        uint flags=0x11;
                        if (!SetDispositionEx(h,21,ref flags,4)) Fail(path);
                    } else {
                        byte yes=1;
                        if (!SetFileInformationByHandle(h,4,ref yes,1)) Fail(path);
                    }
                }
                return token;
            }
        }
        public static string Inspect(string p, bool dir) { return Check(p,dir,null,false); }
        // DeleteChecked 再独立核对当前用户及五个固定根。此处不接受脚本传入的环境变量替代系统路径。
        private static void ValidateRoot(string root, string path) {
            string home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
            var cmp = StringComparison.OrdinalIgnoreCase;
            if (String.IsNullOrEmpty(home) || !home.StartsWith(@"C:\Users\",cmp) ||
                !String.Equals(Path.GetDirectoryName(home),@"C:\Users",cmp))
                throw new IOException("不支持的系统用户目录");
            string local = home + @"\AppData\Local";
            string roam = home + @"\AppData\Roaming";
            if (!String.Equals(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),local,cmp) ||
                !String.Equals(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData),roam,cmp))
                throw new IOException("AppData 已重定向");
            string[] roots = {local + @"\Claude",local + @"\Claude-3p",roam + @"\Claude",roam + @"\Claude-3p",
                              local + @"\Packages\Claude_pzs8sxrjxfjjc"};
            bool found = false;
            foreach(string r in roots) if (String.Equals(root,r,cmp)) found=true;
            if (!found || !Canonical(path) ||
                path.IndexOf(':',2)>=0 || !(String.Equals(path,root,cmp) || path.StartsWith(root+@"\",cmp)))
                throw new IOException("超出当前用户清理范围");
        }
        public static void DeleteChecked(string p, bool dir, string id, string root, string parentId) {
            ValidateRoot(root,p);
            DeleteCore(p,dir,id,root,parentId);
        }
        // D 盘只处理固定基盘、跟踪文件和专用树内已核对的空目录。配置、检查点由 Hyper-V 删除。
        public static void DeleteVmEntry(string p, bool dir, string id, string parentId) {
            const string root = @"D:\Claude\HyperV\ClaudeDesk";
            const string disk = root + @"\Disks\Windows11.vhdx";
            var cmp = StringComparison.OrdinalIgnoreCase;
            if (!String.Equals(p,Path.GetFullPath(p),cmp) || p.IndexOf(':',2)>=0 ||
                !(String.Equals(p,root,cmp) || p.StartsWith(root+@"\",cmp)) ||
                (!dir && !String.Equals(p,disk,cmp) && !String.Equals(p,disk+".rct",cmp) && !String.Equals(p,disk+".mrt",cmp)))
                throw new IOException("不在允许清理的专用存储范围内");
            DeleteCore(p,dir,id,root,parentId);
        }
        public static void DeleteAutoStage(string folder, string fileId, string folderId) {
            const string prefix=@"D:\Claude\HyperV\Win11Stage-";
            Guid suffix;
            if (!folder.StartsWith(prefix,StringComparison.OrdinalIgnoreCase) ||
                folder.Length!=prefix.Length+32 || !Guid.TryParseExact(folder.Substring(prefix.Length),"N",out suffix))
                throw new IOException("临时虚拟盘路径不符");
            if (!String.IsNullOrEmpty(fileId))
                DeleteCore(folder+@"\Windows11.vhdx",false,fileId,folder,folderId);
            else
                DeleteCore(folder,true,folderId,folder,"");
        }
        public static void DeleteToolLink(string p, string id, string parentId) {
            string desktop = Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory);
            string startup = Environment.GetFolderPath(Environment.SpecialFolder.Startup);
            string parent = Path.GetDirectoryName(p);
            string name = Path.GetFileName(p);
            var cmp = StringComparison.OrdinalIgnoreCase;
            if (String.IsNullOrEmpty(parent) || !String.Equals(p,Path.GetFullPath(p),cmp) ||
                !((String.Equals(parent,desktop,cmp) && (name=="Claude 管理菜单.lnk" || name=="Claude Desktop（虚拟机）.lnk" || name=="Claude 安装或升级.lnk" || name=="Claude 工作环境.lnk")) ||
                  (String.Equals(parent,startup,cmp) && name=="Claude 工作环境.lnk")))
                throw new IOException("未授权的快捷方式");
            DeleteCore(p,false,id,parent,parentId);
        }
        private static void DeleteCore(string p, bool dir, string id, string root, string parentId) {
            if (String.Equals(p,root,StringComparison.OrdinalIgnoreCase)) {
                if (!dir) throw new IOException("根目录类型改变");
                Check(p,true,id,true);
                return;
            }
            // 保持父目录句柄打开并禁止共享删除，缩小核对与删除之间的目录替换窗口。
            string parent = Parent(p);
            using (SafeFileHandle held = CreateFileW(Native(parent),0x80u,3u,IntPtr.Zero,3,0x02200000,IntPtr.Zero)) {
                if (held.IsInvalid) Fail(parent);
                if (String.IsNullOrEmpty(parentId) || !String.Equals(Check(parent,true,null,false),parentId,StringComparison.Ordinal))
                    throw new IOException("父目录身份已变化 "+parent);
                Check(p,dir,id,true);
            }
        }
    }
}
'@ -ErrorAction Stop
}
function Get-EntryIdentity([string]$Path,[bool]$Directory) {
    [ClaudeSetup55.FileGuard]::Inspect($Path,$Directory)
}
function Remove-IdentifiedEntry([string]$Path,[bool]$Directory,[string]$Identity,[string]$Root,[string]$ParentId) {
    [ClaudeSetup55.FileGuard]::DeleteChecked($Path,$Directory,$Identity,$Root,$ParentId)
}
# 如果目录不可读，不能把 Directory.Exists 的 false 当成空目录。
function Test-PlainDirectory([string]$Dir) {
    Assert-PlainPath $Dir
    try { $attr = [IO.File]::GetAttributes($Dir) }
    catch [IO.FileNotFoundException] { return $false }
    catch [IO.DirectoryNotFoundException] { return $false }
    if (($attr -band 1024) -or !($attr -band 16)) { throw "不是普通目录 $Dir" }
    return $true
}
function Assert-LocalInput([string]$Path) {
    if ($Path -notmatch '^[A-Za-z]:\\' -or (Test-IsUnder $Path $Workspace)) { throw "请使用本地共享区外的文件 $Path" }
    Assert-PlainPath (Split-Path $Path -Parent)
    Initialize-FileGuard
    [void](Get-EntryIdentity $Path $false)
}


function Assert-DriveD {
    if ($Guest) { throw '此操作仅供主机使用。' }
    $disk = Get-Volume -DriveLetter D -ErrorAction Stop
    if (!$disk -or [string]$disk.DriveType -notin 'Fixed','3' -or ($disk.FileSystem -ne 'NTFS' -and $disk.FileSystemType -ne 'NTFS') -or
        !(Get-Partition -DriveLetter D -ErrorAction Stop)) { throw '需要本机固定 NTFS 分区 D。请检查盘符、格式与可用空间。' }
    Assert-PlainPath 'D:\Claude'
}
function Initialize-Workspace {
    Assert-DriveD
    foreach ($name in @('Input','Output','Projects','Temp')) { New-PlainFolder (Join-Path $Workspace $name) }
    Write-Ok "项目目录 $Workspace\Projects。请在 Claude 中选择具体项目子目录。"
}
function Get-PlainFiles([string]$Path) {
    Assert-PlainPath $Path
    $pending = New-Object 'Collections.Generic.Stack[string]'
    if ([IO.Directory]::Exists($Path)) { $pending.Push($Path) }
    while ($pending.Count) {
        $folder = $pending.Pop()
        Assert-PlainPath $folder
        foreach ($child in ([IO.DirectoryInfo]$folder).EnumerateFileSystemInfos()) {
            if ($child.Attributes -band 1024) { throw "发现重解析点，停止检查 $($child.FullName)" }
            if ($child.Attributes -band 16) { $pending.Push($child.FullName) } else { $child }
        }
    }
}
function Get-LocalDisks([string]$Dir) {
    Get-PlainFiles $Dir | Where-Object { $_.Extension -in '.vhdx','.vhd','.img' -and $_.Length -gt 0 }
}
function Get-NativeVmPaths {
    $cache = Join-Path $PkgDataDir 'LocalCache'
    @((Join-Path $env:LOCALAPPDATA "$ClaudeProfile\vm_bundles"), (Join-Path $env:APPDATA "$ClaudeProfile\vm_bundles"),
      (Join-Path $cache "Local\$ClaudeProfile\vm_bundles"), (Join-Path $cache "Roaming\$ClaudeProfile\vm_bundles")) | Select-Object -Unique
}
function Assert-NativePaths {
    if ($env:SystemDrive -ine 'C:') { throw '只支持 C 盘系统。' }
    foreach ($p in @(Get-NativeVmPaths)) {
        if (!(Test-OnSystemDrive $p)) { throw "此配置未使用 C 盘 $p" }
        Assert-PlainPath $p
        if ([IO.Directory]::Exists($p)) { Get-LocalDisks $p | Out-Null }
    }
}
function Get-VmItems([switch]$Deep,[switch]$Quiet) {
    $cands = @(Get-NativeVmPaths)
    if ($Source) {
        $s = Resolve-FromScriptDir $Source
        if ($s -notin $cands) { throw '-Source 只接受当前模式的已知 vm_bundles 路径。' }
        $cands = @($s)
    }
    foreach ($p in $cands) {
        try {
            Assert-PlainPath $p
            if ([IO.Directory]::Exists($p)) {
                [pscustomobject]@{Path=$p;Profile=$ClaudeProfile;DiskCount=@(Get-LocalDisks $p).Count}
            }
        } catch { if (!$Quiet) { throw } }
    }
}

# 独立调整当前 Gateway 的容量。仅替换数字或插入一个键，不重新序列化密钥、长整数、时间戳及数组。
function Get-DiskPatch([string]$Text) {
    try { $doc = ConvertFrom-Json -InputObject $Text -ErrorAction Stop } catch { throw 'JSON 解析失败。' }
    $node = Find-ConfigNode $doc
    if (!$node -or $node.inferenceProvider -ne 'gateway') { throw '没有唯一可用的 Gateway 节点。' }
    $key = 'coworkVmDiskSizeGB'
    $keys = @([regex]::Matches($Text,'"(?:\\.|[^"\\])*"\s*:\s*') | Where-Object {
        $_.Value -match '^"(inferenceProvider|coworkVmDiskSizeGB|workspaceVmDiskSizeGB)"'
    })
    $provider = @($keys | Where-Object { $_.Value -cmatch '^"inferenceProvider"' })
    $size = @($keys | Where-Object { $_.Value -match '^"(cowork|workspace)VmDiskSizeGB"' })
    if ($provider.Count -ne 1 -or $keys.Count -ne (1+$size.Count) -or $size.Count -gt 1) { throw '多组配置或存在冲突的磁盘键，未改写。' }
    if ($size.Count) {
        $m = $size[0]
        $old = $m.Value.Split('"')[1]
        if (!$node.PSObject.Properties[$old]) { throw '磁盘键不在活动配置节点。' }
        $digits = [regex]::Match($Text.Substring($m.Index+$m.Length),'^\d+(?=\s*[,}])')
        if (!$digits.Success) { throw '已有磁盘键应为整数，请在应用中核对。' }
        $new = $Text.Remove($m.Index,$m.Length+$digits.Length).Insert($m.Index,'"coworkVmDiskSizeGB":10')
        if ($old -ceq $key -and $digits.Value -ceq '10') { $new = $Text }
    } else {
        if ($node.PSObject.Properties[$key] -or $node.PSObject.Properties['workspaceVmDiskSizeGB']) { throw '磁盘键格式有歧义。' }
        $new = $Text.Insert($provider[0].Index,'"coworkVmDiskSizeGB":10,')
    }
    try { $verify = Find-ConfigNode (ConvertFrom-Json -InputObject $new) } catch { throw '新配置校验失败。' }
    if ($verify.coworkVmDiskSizeGB -ne 10 -or $verify.coworkVmDiskSizeGB -is [string]) { throw '磁盘键未通过数字类型校验。' }
    return $new
}
function Assert-ConfigTarget($Selection) {
    $dir = $Selection.Dir
    if (!(Test-OnSystemDrive $dir) -or (Split-Path $dir -Leaf) -ine 'configLibrary' -or
        (!(Test-IsUnder $dir $env:LOCALAPPDATA) -and !(Test-IsUnder $dir $env:APPDATA))) { throw '只允许当前用户 C 盘 AppData 中的 configLibrary。' }
    Assert-PlainPath $dir
    if ((Split-Path $Selection.File -Parent) -ine $dir -or ([IO.File]::GetAttributes($Selection.File) -band 1024)) { throw '活动配置路径异常。' }
}
function Set-WorkDisk {
    if ($ClaudeProfile -ne 'Claude-3p' -or $Guest) { throw '此项用于本机方案的 Claude-3p。' }
    $pkg = Get-InstalledClaude
    if (!$pkg -or [version]$pkg.Version -lt [version]'19.9903.0' -or !(Test-OnSystemDrive (Get-PackageRealLocation $pkg))) { throw '需先将 19.9903.0 或更新版本安装在 C 盘。' }
    Assert-NativePaths
    $sel = Resolve-GatewaySelection
    Assert-ConfigTarget $sel
    $file = $sel.File
    $old = [IO.File]::ReadAllText($file)
    $new = Get-DiskPatch $old
    if ($old -cne $new) {
        if (Test-ClaudeRunning) { throw '请先在托盘完全退出 Claude，再运行 6。未改动配置。' }
        $id = [guid]::NewGuid().ToString('N')
        $tmp = "$file.$id.tmp"
        $bak = "$file.$id.bak"
        try {
            [IO.File]::WriteAllText($tmp,$new,[Text.UTF8Encoding]::new($false))
            $again = Resolve-GatewaySelection
            Assert-ConfigTarget $again
            if ($again.File -ne $file -or $again.Hash -ne $sel.Hash -or (Test-ClaudeRunning)) { throw '活动配置或进程状态发生变化，请退出 Claude 后重试。' }
            [IO.File]::Replace($tmp,$file,$bak)
            Write-Info "原配置备份（含敏感信息） $bak"
        } finally { if ([IO.File]::Exists($tmp)) { [IO.File]::Delete($tmp) } }
    }
    if ([IO.File]::ReadAllText($file) -cne $new) { throw '配置写后复核失败，请核对备份和应用状态。' }
    Write-Ok "已核对 $file 中的数值 coworkVmDiskSizeGB = 10。下次启动生效，旧盘不会缩小。"
}
function Invoke-NativeSetup([switch]$Existing) {
    if ($Guest) { throw '来宾使用桌面的安装与启动入口。' }
    Assert-NativePaths
    Initialize-Workspace
    New-PlainFolder 'D:\Claude\NativeStorage'
    Write-Info '如需让应用自己的项目文件也保存到 D 盘，请在 Settings → Desktop app → Storage folder 选择 D:\Claude\NativeStorage。'
    if (!$Existing) { Invoke-Install }
    if ($ClaudeProfile -eq 'Claude-3p') {
        if ($Existing -or (Test-GatewayConfigured)) { Set-WorkDisk }
        else { Write-Note '尚未写入容量。请在 Claude 应用 Gateway，托盘退出后运行 6，或用 2 → 1 正式设置。' }
    }
    Write-Info "项目请选 $Workspace\Projects 下的具体文件夹。菜单 9 打开工作区。"
}


# ====================================================================== Claude Desktop 本体
function Assert-SameUser {
    $me = [Security.Principal.WindowsIdentity]::GetCurrent().Name
    $console = (Get-CimInstance -ClassName Win32_ComputerSystem).UserName
    if ($console -and ($console -ine $me)) {
        throw "当前身份是 $me，但正在使用桌面的是 $console。Claude 按用户安装和保存数据，请让日常使用的账户本身具有管理员权限后再运行。"
    }
}

function Get-InstalledClaude([switch]$Strict) {
    $onError = if ($Strict) { 'Stop' } else { 'SilentlyContinue' }
    Get-AppxPackage -Name $PkgName -ErrorAction $onError |
        Where-Object { $_.PackageFamilyName -eq $PkgFamily } |
        Sort-Object -Property { [version]$_.Version } -Descending |
        Select-Object -First 1
}

function Get-DesktopRoots {
    $roots = New-Object System.Collections.Generic.List[string]
    $pkg = Get-InstalledClaude
    if ($pkg -and $pkg.InstallLocation) { $roots.Add([string]$pkg.InstallLocation) }
    foreach ($p in $ProfileNames) {
        $roots.Add((Join-Path $env:APPDATA $p))
        $roots.Add((Join-Path $env:LOCALAPPDATA $p))
    }
    $roots.Add($PkgDataDir)
    $roots.Add((Join-Path $env:LOCALAPPDATA 'AnthropicClaude'))
    $roots.ToArray()
}

# 只认 Claude Desktop 及其内嵌的 claude.exe，不把终端里单独安装的 Claude Code 当成 Desktop
function Get-ClaudeDesktopProcesses([string[]]$Roots) {
    @(Get-Process -Name 'claude' -ErrorAction SilentlyContinue | Where-Object {
        $path = $null
        try { $path = $_.Path } catch { }
        if (-not $path -or $_.SessionId -ne [Diagnostics.Process]::GetCurrentProcess().SessionId) { return $false }
        foreach ($r in $Roots) { if (Test-IsUnder $path $r) { return $true } }
        return $false
    })
}

function Test-ClaudeRunning {
    @(Get-ClaudeDesktopProcesses (Get-DesktopRoots)).Count -gt 0
}

# 关闭 Claude Desktop：先请求关闭窗口，10 秒后提示确认强制关闭
function Stop-ClaudeDesktop {
    $roots = Get-DesktopRoots
    $procs = @(Get-ClaudeDesktopProcesses $roots)
    if ($procs.Count -eq 0) { return }
    Write-Info '正在关闭 Claude Desktop ...'
    foreach ($p in $procs) { try { [void]$p.CloseMainWindow() } catch { } }
    for ($i = 0; $i -lt 10 -and @(Get-ClaudeDesktopProcesses $roots).Count -gt 0; $i++) { Start-Sleep -Seconds 1 }
    if (@(Get-ClaudeDesktopProcesses $roots).Count -gt 0) {
        Write-Note '请从系统托盘退出 Claude，并保存所有任务。'
        if (!(Confirm-NumberCode '强制关闭当前桌面的 Claude，未保存的工作可能丢失')) { throw '已取消。' }
        Get-ClaudeDesktopProcesses $roots | Stop-Process -Force -ErrorAction SilentlyContinue
        for ($i = 0; $i -lt 15 -and @(Get-ClaudeDesktopProcesses $roots).Count -gt 0; $i++) { Start-Sleep -Seconds 1 }
    }
    if (@(Get-ClaudeDesktopProcesses $roots).Count -gt 0) { throw '无法关闭 Claude Desktop，请手动退出后再试。' }
    Start-Sleep -Seconds 3   # 子进程还要几秒释放文件
    Write-Ok 'Claude Desktop 已关闭'
}

# 通过资源管理器打开 Claude。GuestStart 和 GuestFocus 已经核实桌面，避免内置管理员循环调用同一快捷方式。
function Open-ClaudeDesktop {
    if ($Guest -and $Action -in 'GuestSetupMenu','GuestTestMenu','GuestCowork') {
        # PowerShell Direct 的会话没有交互桌面，沿用已登录用户的普通桌面任务。
        Invoke-GuestDriveTask -Mode GuestStart
        Write-Info '已请求在来宾桌面启动 Claude。需要首次配置时请切换到虚拟机窗口。'
        return
    }
    if ($Guest -and $Action -notin 'GuestStart','GuestFocus' -and (Test-IsAdmin)) {
        $lnk = Join-Path ([Environment]::GetFolderPath('Desktop')) 'Claude 工作环境.lnk'
        if (!(Test-Path -LiteralPath $lnk -PathType Leaf)) { throw '请在来宾普通桌面运行「Claude 工作环境」。' }
        Start-Process explorer.exe -ArgumentList ('"'+$lnk+'"')
        Write-Info '已请求来宾普通桌面先连接 Z 盘再启动 Claude。'
        return
    }
    $aumid = $null
    try {
        $app = Get-StartApps | Where-Object { [string]$_.AppID -like "$PkgFamily!*" } | Select-Object -First 1
        if ($app) { $aumid = [string]$app.AppID }
    } catch { }
    if (-not $aumid) {
        $pkg = Get-InstalledClaude
        if (-not $pkg) { throw '还没有安装 Claude Desktop。' }
        $ids = @((Get-AppxPackageManifest -Package $pkg.PackageFullName).Package.Applications.Application | ForEach-Object { [string]$_.Id })
        if (!$ids.Count -or !$ids[0]) { throw '未找到 Claude 的应用启动入口。' }
        $aumid = $pkg.PackageFamilyName + '!' + $ids[0]
    }
    Start-Process -FilePath 'explorer.exe' -ArgumentList ('shell:AppsFolder\' + $aumid)
    Write-Ok '已请求桌面打开 Claude Desktop。'
}

function Get-CoworkServices {
    @(Get-Service -Name 'CoworkVMService' -ErrorAction SilentlyContinue)
}

function Show-ServiceCheck {
    $svc = @(Get-CoworkServices)
    if ($svc.Count -gt 0) {
        Write-Ok ('Cowork 后台服务：' + (($svc | ForEach-Object { $_.Name + ' ' + $_.Status }) -join ', '))
    } else {
        Write-Note '没有找到 Cowork 后台服务。如果之后 Cowork 打不开，多半是这个原因。'
    }
}

function Enable-VirtualMachinePlatform {
    $state = [string](Get-WindowsOptionalFeature -Online -FeatureName VirtualMachinePlatform).State
    if ($state -eq 'Enabled') { return 'ok' }
    if ($state -eq 'DisablePending') { throw '虚拟机平台正在禁用，请先重启。' }
    if ($state -eq 'EnablePending') { return 'pending' }
    Enable-WindowsOptionalFeature -Online -FeatureName VirtualMachinePlatform -All -NoRestart | Out-Null
    return 'pending'
}

# ====================================================================== 1. 安装（固定装在 C 盘的 Windows 默认位置）
# Claude 装在系统盘以外（<盘符>:\WindowsApps）时，Cowork 有多种已知问题：后台服务签名校验失败、程序包数据被
# 仅允许 C 盘标准安装。已有其他卷的部署时停止。

function Get-SystemAppxVolume {
    $v = Get-AppxVolume | Where-Object { $_.IsSystemVolume } | Select-Object -First 1
    if ($env:SystemDrive -ine 'C:' -or $v.IsOffline -or [string]$v.PackageStorePath -notmatch '^C:\\') { throw '无法确认在线的 C 盘系统 Appx 卷，停止安装。' }
    $v
}

function ConvertTo-PlainTarget([string]$Target) {
    $t = [string]$Target
    if ($t.StartsWith('\??\')) { $t = $t.Substring(4) }
    if ($t.StartsWith('\\?\')) { $t = $t.Substring(4) }
    $t
}

# 顺着联接 / 符号链接找到真实路径。应用装在其他盘时，C:\Program Files\WindowsApps 下只是一个指向那个盘的链接，
# Windows 记录的安装位置仍然显示 C 盘，只看它会误判。
function Resolve-RealPath([string]$Path) {
    $p = $Path
    for ($i = 0; ($i -lt 8) -and $p; $i++) {
        $info = Get-LinkInfo $p
        if (-not $info.Exists -or -not $info.IsLink -or -not $info.Target) { break }
        $t = ConvertTo-PlainTarget $info.Target
        if (-not [IO.Path]::IsPathRooted($t)) { $t = Join-Path (Split-Path -Parent $p) $t }
        $p = $t
    }
    $p
}

function Get-PackageRealLocation($Pkg) {
    $loc = [string]$Pkg.InstallLocation
    if (-not $loc) { return $null }
    $link = Get-LinkInfo $loc
    if ($link.IsLink -and -not $link.Target) { throw '无法解析安装目录的联接目标。' }
    $real = Resolve-RealPath $loc
    if ($real -ine $loc) { return $real }
    $leaf = Split-Path -Leaf $loc
    foreach ($v in @(Get-AppxVolume -ErrorAction SilentlyContinue)) {
        if ($v.IsSystemVolume -or -not $v.PackageStorePath) { continue }
        $cand = Join-Path ([string]$v.PackageStorePath) $leaf
        if (Test-Path -LiteralPath $cand) { return $cand }
    }
    $loc
}

function Test-OnSystemDrive([string]$Path) {
    [bool]($Path -match '^C:\\' -and $env:SystemDrive -ieq 'C:')
}

# 程序包数据（%LOCALAPPDATA%\Packages\Claude_...）被 Windows 转到其他盘（<盘符>:\WpSystem\...）时，返回那个位置
function Get-PkgDataRedirect {
    $info = Get-LinkInfo $PkgDataDir
    if ($info.IsLink -and -not $info.Target) { return '无法解析的包数据联接' }
    if ($info.IsLink -and $info.Target) {
        $t = ConvertTo-PlainTarget $info.Target
        if (-not (Test-OnSystemDrive $t)) { return $t }
    }
    return $null
}

# Windows 里所有的 Claude：本账户、其他账户的安装，以及系统预配（新账户登录时自动安装）
function Get-ClaudeFootprint {
    $pkgs = @(Get-AppxPackage -AllUsers -Name $PkgName -ErrorAction SilentlyContinue | Where-Object { $_.PackageFamilyName -eq $PkgFamily })
    $prov = @()
    try { $prov = @(Get-AppxProvisionedPackage -Online -ErrorAction Stop | Where-Object { $_.DisplayName -eq $PkgName }) } catch { }
    [pscustomobject]@{ Packages = $pkgs; Provisioned = $prov }
}

function Get-MisplacedClaude($Fp) {
    foreach ($p in @($Fp.Packages)) {
        $real = Get-PackageRealLocation $p
        if ($real -and -not (Test-OnSystemDrive $real)) { [pscustomobject]@{ Package = $p; Real = $real } }
    }
}

function Show-ClaudeFootprint($Fp) {
    foreach ($p in @($Fp.Packages)) {
        $real = Get-PackageRealLocation $p
        $users = (@($p.PackageUserInformation | ForEach-Object { [string]$_ }) -join '; ')
        Write-Info ([string]$p.PackageFullName)
        if ($real -and ($real -ine [string]$p.InstallLocation)) { Write-Info ("  位置：{0}（实际在 {1}）" -f $p.InstallLocation, $real) }
        else { Write-Info ("  位置：{0}" -f $p.InstallLocation) }
        if ($users) { Write-Info ("  账户：{0}" -f $users) }
    }
    foreach ($p in @($Fp.Provisioned)) { Write-Info ("系统预配（新账户登录时自动安装）：{0}" -f $p.PackageName) }
}

function Add-ClaudePackage([string]$Path, $Vol) {
    # 只为本次部署指定 C 卷，不改变整个系统的新应用默认位置。
    Add-AppxPackage -Path $Path -Volume $Vol -ErrorAction Stop
}

function Show-AppxDiagnostics {
    Write-Step '诊断信息（已写入 logs 里的日志）'
    foreach ($v in @(Get-AppxVolume)) {
        Write-Info ("应用存放位置：{0}    离线：{1}    系统盘：{2}" -f $v.PackageStorePath, $v.IsOffline, $v.IsSystemVolume)
    }
    try { Write-Info ("默认存放位置：{0}" -f (Get-AppxDefaultVolume).PackageStorePath) } catch { }
    $redirect = Get-PkgDataRedirect
    if ($redirect) { Write-Info "程序包数据位置：$redirect" } else { Write-Info "程序包数据位置：$PkgDataDir" }
    Show-ClaudeFootprint (Get-ClaudeFootprint)
}

function Get-OsArch {
    $a = if ($env:PROCESSOR_ARCHITEW6432) { $env:PROCESSOR_ARCHITEW6432 } else { $env:PROCESSOR_ARCHITECTURE }
    switch ($a) {
        'AMD64' { 'x64' }
        'ARM64' { 'arm64' }
        default { ([string]$a).ToLowerInvariant() }
    }
}

function Read-MsixIdentity([string]$Path) {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    try {
        $zip = [IO.Compression.ZipFile]::OpenRead($Path)
    } catch {
        throw "安装包打不开，可能没下载完整或已损坏：$Path"
    }
    try {
        $entry = $zip.GetEntry('AppxManifest.xml')
        if (-not $entry) { throw "这不是有效的 MSIX 安装包（缺少 AppxManifest.xml）：$Path" }
        if ($entry.Length -gt 4MB) { throw '清单大小异常。' }
        $settings = [Xml.XmlReaderSettings]::new()
        $settings.DtdProcessing = [Xml.DtdProcessing]::Prohibit
        $settings.XmlResolver = $null
        $settings.CloseInput = $true
        $reader = [Xml.XmlReader]::Create($entry.Open(),$settings)
        try { $xml = [Xml.XmlDocument]::new(); $xml.XmlResolver=$null; $xml.Load($reader) } finally { $reader.Dispose() }
        $id = $xml.Package.Identity
        [pscustomobject]@{
            Path      = $Path
            Name      = [string]$id.Name
            Version   = [version]$id.Version
            Arch      = ([string]$id.ProcessorArchitecture).ToLowerInvariant()
            Publisher = [string]$id.Publisher
        }
    } finally {
        $zip.Dispose()
    }
}

function Find-Msix {
    if ($MsixPath) {
        $p = Resolve-FromScriptDir $MsixPath
        if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { throw "找不到安装包：$p" }
        return (Read-MsixIdentity $p)
    }
    $files = @(Get-ChildItem -LiteralPath $ScriptDir -File -Force -ErrorAction SilentlyContinue |
               Where-Object { $_.Extension -ieq '.msix' })
    if ($files.Count -eq 0) {
        throw "在 $ScriptDir 里没有找到 .msix 离线安装包。请等下载完成后，再把安装包放进这个文件夹。"
    }
    $arch = Get-OsArch
    $ids = @(foreach ($f in $files) {
        try { Read-MsixIdentity $f.FullName }
        catch { Write-Warning "跳过 $($f.Name)：$($_.Exception.Message)" }
    })
    $ids = @($ids | Where-Object { $_.Name -eq $PkgName -and ($_.Arch -in @($arch, 'neutral', '')) } |
             Sort-Object -Property Version -Descending)
    if ($ids.Count -eq 0) {
        throw "脚本文件夹里没有适合本机（$arch）的 Claude 安装包。x64 电脑下载 .../win32/x64/offline/...，ARM 电脑下载 .../win32/arm64/offline/..."
    }
    if ($ids.Count -gt 1) {
        Write-Note ("找到 {0} 个可用的安装包，使用版本最高的：{1}" -f $ids.Count, (Split-Path -Leaf $ids[0].Path))
    }
    $ids[0]
}

function Test-MsixSignature([string]$Path) {
    Write-Info '正在校验安装包的数字签名（文件较大，可能需要一两分钟）...'
    $sig = Get-AuthenticodeSignature -LiteralPath $Path
    $status = [string]$sig.Status
    switch ($status) {
        'Valid' {
            $subject = [string]$sig.SignerCertificate.Subject
            if ($subject -notmatch '(?:^|,\s*)(?:CN|O)\s*=\s*"?Anthropic(?:,?\s+PBC)?\"?(?:,|$)') { throw "签名有效，但签名者不是 Anthropic：$subject" }
            Write-Ok '签名有效（Anthropic, PBC）'
        }
        'HashMismatch' { throw '安装包内容和签名对不上（文件损坏或被改动过），请重新下载。' }
        'NotSigned'    { throw '安装包没有数字签名，请从官方地址重新下载。' }
        default        { throw "无法验证签名（状态：$status），已停止。请核查证书链并重新下载官方 MSIX。" }
    }
}

function Invoke-Install {
    Assert-NativePaths
    if ($Guest) { Assert-DesktopIdle }
    Write-Step '检查系统环境'
    $build = [Environment]::OSVersion.Version.Build
    if ($build -lt 19041) { throw "Windows 版本过低（内部版本 $build）。Cowork 需要 Windows 10 2004（19041）或更新版本。" }
    Write-Ok ("Windows 内部版本 {0}，架构 {1}" -f $build, (Get-OsArch))
    if ($env:SystemDrive -ine 'C:') { throw '此方案要求系统盘为 C，未改动系统。' }
    if (Test-Path -LiteralPath (Join-Path $env:LOCALAPPDATA 'AnthropicClaude')) {
        Write-Note '检测到旧版 .exe 安装（%LOCALAPPDATA%\AnthropicClaude）。旧版不支持 Cowork，建议在「设置 -> 应用」里卸载它。'
    }
    $def = $null
    try { $def = Get-AppxDefaultVolume } catch { }
    if ($def -and -not $def.IsSystemVolume) {
        Write-Note ("Windows「新的应用将保存到」现在是 {0}。本脚本会强制把 Claude 装到 C 盘，不受它影响；" -f $def.PackageStorePath)
        Write-Info '但 Claude 官方安装程序或它的自动修复重装时会按这个设置装到别的盘。建议在「设置 -> 系统 -> 存储 -> 高级存储设置 -> 新内容的保存位置」里改回 C 盘。'
    }

    Write-Step '检查安装包'
    $msix = Find-Msix
    Assert-LocalInput $msix.Path
    Write-Ok ("{0}    版本 {1}    {2:N2} GB" -f (Split-Path -Leaf $msix.Path), $msix.Version, ((Get-Item -LiteralPath $msix.Path).Length / 1GB))
    if ($msix.Name -ne $PkgName -or $msix.Publisher -notmatch 'Anthropic') {
        throw "这不是 Anthropic 的 Claude 安装包（Name=$($msix.Name)，Publisher=$($msix.Publisher)）。"
    }
    if ([IO.Path]::GetExtension($msix.Path) -ine '.msix') { throw '仅支持直接的 .msix 安装包。' }
    if ($msix.Arch -notin @((Get-OsArch),'neutral')) { throw 'MSIX 与本机架构不匹配。' }
    Test-MsixSignature $msix.Path
    $sysVol = Get-SystemAppxVolume

    Write-Step '检查已有的 Claude'
    $fp = Get-ClaudeFootprint
    $misplaced = @(Get-MisplacedClaude $fp)
    $redirect = Get-PkgDataRedirect
    $current = Get-InstalledClaude
    if ($misplaced.Count -gt 0 -or $redirect) {
        Show-ClaudeFootprint $fp
        throw '发现非 C 盘安装或包数据重定向。未改动现有应用，请核查菜单 7。'
    }
    if (-not $current -or [version]$current.Version -lt $msix.Version) {
        $free = (Get-PSDrive -Name C).Free
        $need = [int64]((Get-Item -LiteralPath $msix.Path).Length * 1.5) + 1GB
        if ($free -lt $need) { throw ("C 盘剩余 {0}，本次部署预估至少需 {1}，还需预留 VM 首次初始化空间。" -f (Format-GB $free),(Format-GB $need)) }
    }
    $vmp = Enable-VirtualMachinePlatform
    $script:RestartRequired = $vmp -ne 'ok'
    if ($script:RestartRequired) { Write-Note '虚拟机平台待重启。完成安装后请使用 Windows「重启」。' }
    else { Write-Ok '虚拟机平台已开启' }

    $existing = Get-InstalledClaude
    if ($existing) {
        $cur = [version]$existing.Version
        if ($cur -ge $msix.Version) {
            Write-Ok "已安装 $cur，不比安装包旧，不需要重新安装。"
        } else {
            Write-Step "升级 $cur -> $($msix.Version)（本机数据保持不变）"
            Stop-ClaudeDesktop
            Add-ClaudePackage $msix.Path $sysVol
        }
    } else {
        Write-Step '正在安装到 C 盘（离线包有好几 GB，可能需要几分钟）'
        try {
            Add-ClaudePackage $msix.Path $sysVol
        } catch {
            throw ("安装失败：{0}`n详细原因可以在 PowerShell 里运行 Get-AppxLastError 查看。" -f $_.Exception.Message)
        }
    }

    # 核对：程序的真实位置和程序包数据都必须在系统盘
    $pkg = Get-InstalledClaude
    if (-not $pkg) { throw '安装命令执行完了，但查不到已安装的 Claude。请查看 logs 文件夹里的日志。' }
    $real = Get-PackageRealLocation $pkg
    $onVolume = @(Get-AppxPackage -Name $PkgName -Volume $sysVol -ErrorAction Stop | Where-Object { $_.PackageFullName -eq $pkg.PackageFullName })
    if ($onVolume.Count -ne 1) { throw 'C 盘 Appx 卷没有返回当前包，请运行 7 检查实际安装位置。' }
    $redirect = Get-PkgDataRedirect
    if (-not (Test-OnSystemDrive $real) -or $redirect) {
        Show-AppxDiagnostics
        $dataText = if ($redirect) { $redirect } else { '在 C 盘' }
        throw ("Claude 没有完全装在 C 盘（程序：{0}；程序包数据：{1}）。请把 Windows「新的应用将保存到」改回 C 盘，重启电脑后再运行 1。" -f $real, $dataText)
    }
    if ([version]$pkg.Version -lt $msix.Version -or [string]$pkg.Status -ne 'Ok') { throw '安装版本或 Appx 状态不符合要求。' }
    Write-Step '安装结果'
    Write-Ok "版本    ：$($pkg.Version)"
    Write-Ok "程序位置：$real"
    Show-ServiceCheck
    if (-not @(Get-CoworkServices).Count -and $vmp -eq 'ok') { throw '未找到 CoworkVMService，请检查安装与服务注册。' }
    if ($vmp -ne 'ok') { Write-Next '重启电脑，然后运行 2 设置第三方中转配置。' }
    else { Write-Next '运行 2 设置第三方中转配置。' }
}

# ====================================================================== 第三方推理配置（Claude-3p）
function Get-SafeGatewayUrl([string]$Raw) {
    $root = $Raw.Trim().TrimEnd('/')
    $u = $null
    if ($root -match '[\s\\?#]' -or $root -match '^[^/]+//[^/]*@' -or
        -not [uri]::TryCreate($root, [UriKind]::Absolute, [ref]$u) -or -not $u.Host -or $u.UserInfo -or
        ($u.Scheme -ne 'https' -and -not ($u.Scheme -eq 'http' -and $u.Host -in @('127.0.0.1','localhost','[::1]')))) {
        throw '请输入 HTTPS 网关根地址，不能含凭据、查询或片段。HTTP 只允许本机回环。'
    }
    if ($u.AbsolutePath -match '/v1(/messages|/models)?$') { throw '请在 Desktop 中去掉网关末尾的 /v1 或具体 API 路径。' }
    return $root
}

function Assert-StaticGateway($Node) {
    if (($Node.inferenceCredentialKind -and $Node.inferenceCredentialKind -ne 'static') -or
        ($Node.inferenceGatewayAuthScheme -and $Node.inferenceGatewayAuthScheme -notin @('bearer','x-api-key')) -or
        (-not $Node.inferenceCredentialKind -and ($Node.inferenceGatewayOidc -or $Node.inferenceCredentialHelper))) {
        throw '此测试只支持 Gateway + Static API key。请在 Desktop 中测试 SSO 或凭据助手。'
    }
}

# 原版只接受目录。先验证此目录中它实际将读取的文件，不能仅凭 *.json 存在就继续。
function Select-ConfigFile([string]$Dir) {
    $files = @(Get-ChildItem -LiteralPath $Dir -Filter '*.json' -File -ErrorAction Stop | Where-Object { $_.Name -ne '_meta.json' })
    if (-not $files.Count) { throw '没有保存的配置文件。' }
    $meta = Join-Path $Dir '_meta.json'
    $ids = @()
    $text = ''
    if (Test-Path -LiteralPath $meta) {
        try {
            $text = [IO.File]::ReadAllText($meta)
            $m = $text | ConvertFrom-Json -ErrorAction Stop
            if ($m -isnot [pscustomobject]) { throw 'invalid metadata' }
        } catch { throw '_meta.json 为空、无法读取或格式不正确。' }

        # 应用中的选择可能只是草稿，不能覆盖明确的 appliedId，也不能跳过显式空值。
        $fields = @($m.PSObject.Properties | Where-Object { $_.Name -match '^applied(_?config(uration)?)?(_?id)?$' })
        if (-not $fields.Count) {
            $fields = @($m.PSObject.Properties | Where-Object { $_.Name -match '^(active|current|selected)(_?config(uration)?)?(_?id)?$' })
        }
        if ($fields.Count) {
            foreach ($p in $fields) {
                if ($p.Value -isnot [string] -or -not $p.Value.Trim()) { throw '_meta.json 显示尚未应用配置。' }
                $ids += ($p.Value -replace '\.json$','')
            }
            $ids = @($ids | Sort-Object -Unique)
        } else {
            $ids = @($m.PSObject.Properties | Where-Object {
                $_.Name -match '^[A-Za-z_]*(appl|activ|current|select)[A-Za-z_]*$' -and
                $_.Value -is [string] -and $files.BaseName -contains $_.Value
            } | ForEach-Object { $_.Value } | Sort-Object -Unique)
        }
    }
    if (-not $ids.Count -and $files.Count -eq 1) { return $files[0] }
    $hits = @($files | Where-Object { $ids -contains $_.BaseName })
    if ($ids.Count -ne 1 -or $hits.Count -ne 1) {
        throw '无法唯一确定已应用的配置，或 _meta.json 指向的文件不存在。请重新选择并应用，不按修改时间猜测。'
    }

    if ($files.Count -gt 1) {
        # 与上传原版 Find-ActiveConfigFile 的读取顺序交叉核对，避免两个脚本各选一份。
        $expected = $null
        $pattern = '"([A-Za-z_]*(?:[Aa]ppl|[Aa]ctiv|[Cc]urrent|[Ss]elect)[A-Za-z_]*)"\s*:\s*"([^"]+)"'
        foreach ($match in [regex]::Matches($text,$pattern)) {
            $key = $match.Groups[2].Value
            $expected = $files | Where-Object { $_.BaseName -eq $key } | Select-Object -First 1
            if ($expected) { break }
        }
        if (-not $expected) {
            $mentioned = @($files | Where-Object { $text.Contains($_.BaseName) })
            if ($mentioned.Count -eq 1) { $expected = $mentioned[0] }
        }
        if (-not $expected -or $expected.FullName -ne $hits[0].FullName) {
            throw '原版可能选中别的文件。请在 Claude 右上角选中要使用的配置并重新应用，使选中项与生效项一致。'
        }
    }
    return $hits[0]
}

function Get-3pConfigLocations {
    if ($ConfigDir) { return (Resolve-FromScriptDir $ConfigDir) }
    $cache = Join-Path $PkgDataDir 'LocalCache'
    @((Join-Path $env:LOCALAPPDATA 'Claude-3p\configLibrary'),(Join-Path $cache 'Local\Claude-3p\configLibrary'),
      (Join-Path $env:APPDATA 'Claude-3p\configLibrary'),(Join-Path $cache 'Roaming\Claude-3p\configLibrary')) |
        Select-Object -Unique
}

function Find-ConfigNode($Node, [int]$Depth = 0) {
    if ($null -eq $Node -or $Depth -gt 8) { return $null }
    if ($Node -is [System.Management.Automation.PSCustomObject]) {
        if ($Node.PSObject.Properties['inferenceProvider']) { return $Node }
        foreach ($p in $Node.PSObject.Properties) {
            $r = Find-ConfigNode $p.Value ($Depth + 1)
            if ($null -ne $r) { return $r }
        }
    } elseif (($Node -is [System.Collections.IEnumerable]) -and -not ($Node -is [string])) {
        foreach ($i in $Node) {
            $r = Find-ConfigNode $i ($Depth + 1)
            if ($null -ne $r) { return $r }
        }
    }
    return $null
}

function Get-NodeValue($Node, [string]$Name) {
    if ($null -eq $Node) { return $null }
    $p = $Node.PSObject.Properties[$Name]
    if ($p) { return $p.Value }
    return $null
}

# 诊断不输出配置正文、请求头、网关地址或密钥。文件名以外的提示仅使用固定文本。
function Get-3pFolderState([string]$Dir) {
    $state = [pscustomobject]@{
        Dir=$Dir; File=$null; Hash=''; Ready=$false; Draft=$false; MissingUrl=$false; Message=''
    }
    try {
        if (-not (Test-Path -LiteralPath $Dir -PathType Container -ErrorAction Stop)) {
            $state.Message = '目录不存在'; $state.Draft = $true; return $state
        }
        $metaPresent = Test-Path -LiteralPath (Join-Path $Dir '_meta.json')
        if (-not $metaPresent -and -not (Get-ChildItem -LiteralPath $Dir -Filter '*.json' -File | Select-Object -First 1)) {
            $state.Message = '空目录'; $state.Draft = $true; return $state
        }
        try { $file = Select-ConfigFile $Dir }
        catch {
            if ($_.Exception -isnot [System.Management.Automation.RuntimeException]) { throw }
            $state.Message = $_.Exception.Message
            return $state
        }
        $state.File = $file.FullName
        $state.Hash = (Get-FileHash -LiteralPath $state.File -Algorithm SHA256 -ErrorAction Stop).Hash
        $raw = [IO.File]::ReadAllText($state.File)
        if ([string]::IsNullOrWhiteSpace($raw)) {
            $state.Message = '空文件，尚未保存 Gateway'; $state.Draft = -not $metaPresent; return $state
        }
        try { $doc = $raw | ConvertFrom-Json -ErrorAction Stop }
        catch { $state.Message = 'JSON 解析失败，可能尚未写完或文件已损坏'; return $state }
        $node = Find-ConfigNode $doc
        if (-not $node) {
            if ($raw -match 'inferenceProvider') {
                $state.Message = '检测到字段文本，但原版无法识别其嵌套格式。请在应用中重新创建并应用 Gateway'
            } else {
                $state.Message = '缺少 inferenceProvider，可能是草稿或无关文件'
                $state.Draft = -not $metaPresent
            }
            return $state
        }
        if ($node.inferenceProvider -isnot [string] -or -not $node.inferenceProvider.Trim()) {
            $state.Message = 'inferenceProvider 为空或类型不正确'; return $state
        }
        if ($node.inferenceProvider -ne 'gateway') {
            $state.Message = '当前推理提供商不是 Gateway。请核实是否要切换配置'; return $state
        }
        if ($node.inferenceGatewayBaseUrl -isnot [string] -or -not $node.inferenceGatewayBaseUrl.Trim()) {
            $state.MissingUrl = $true
            $state.Message = '已选 Gateway，但缺少 Gateway base URL'; return $state
        }
        $state.Ready = $true
        $state.Message = '已找到 Gateway 和 base URL'
    } catch { $state.Message = '无法读取，请检查权限或等待 Claude 完成保存后重试' }
    return $state
}

function Resolve-GatewaySelection([switch]$Explain,[switch]$AllowMissingUrl) {
    $all = @(foreach ($dir in (Get-3pConfigLocations)) { Get-3pFolderState $dir })
    if ($Explain) {
        foreach ($s in $all) {
            $where = $s.Dir
            if ($s.File) { $where = $s.File }
            Write-Info ("[{0}] {1}" -f $s.Message,$where)
        }
    }
    # 跳过无活动标记的空目录和无关草稿。有实际配置冲突时，不能静默改用另一个网关。
    $candidates = @($all | Where-Object { -not $_.Draft })
    if ($candidates.Count -gt 1) {
        throw ('找到多个候选配置目录。请用 -ConfigDir 明确指定当前 configLibrary 目录：' + ($candidates.Dir -join ' | '))
    }
    if (-not $candidates.Count) {
        $why = @($all | Where-Object { $_.File } | ForEach-Object { $_.Message } | Select-Object -Unique) -join '，'
        if (-not $why) { $why = '没有找到可用的 Gateway 配置文件' }
        throw "$why。请检查 -ConfigDir 或在 Claude 中应用配置。"
    }
    $chosen = $candidates[0]
    if (-not $chosen.Ready -and -not ($AllowMissingUrl -and $chosen.MissingUrl)) { throw $chosen.Message }
    return $chosen
}

function Show-GatewayConfigCheck {
    Write-Step '只读检查第三方配置（不联网、不写文件、不检测 Key）'
    try { $picked = Resolve-GatewaySelection -Explain }
    catch { Show-3pGuide; throw }
    Write-Ok "可交给原版设置脚本的文件：$($picked.File)"
    Write-Info '已通过文件结构检查。请在菜单 2 进行预览或正式设置。'
}

# 只读。菜单 2、3、4、7 使用同一份配置选择结果。
function Get-3pConfig {
    $target = Resolve-GatewaySelection
    $dir = $target.Dir
    $file = Get-Item -LiteralPath $target.File -ErrorAction Stop
    $hash = $target.Hash
    try { $node = Find-ConfigNode ([IO.File]::ReadAllText($file.FullName) | ConvertFrom-Json) }
    catch { throw '无法读取配置，请在应用中检查并应用。' }
    if (-not $node) { throw '找不到 inferenceProvider。' }
    if ($node.inferenceProvider -eq 'gateway') {
        Assert-StaticGateway $node
        [void](Get-SafeGatewayUrl $node.inferenceGatewayBaseUrl)
    }
    $models = Get-NodeValue $node 'inferenceModels'
    if ($models -is [string] -and $models.Trim().StartsWith('[')) { $models = $models | ConvertFrom-Json }
    $first = @($models)[0]
    $model = if ($first -is [string]) { $first } else { [string]$first.name }
    if ($model -in @('sonnet','opus','haiku')) { $model = '' }
    $headers = [ordered]@{}
    $hv = Get-NodeValue $node 'inferenceCustomHeaders'
    if ($hv -is [string] -and $hv.Trim().StartsWith('{')) { try { $hv = $hv | ConvertFrom-Json } catch { throw '自定义请求头不是合法 JSON。' } }
    if ($hv -and $hv -isnot [System.Management.Automation.PSCustomObject]) { throw '自定义请求头格式不正确。' }
    if ($hv -is [System.Management.Automation.PSCustomObject]) {
        foreach ($p in $hv.PSObject.Properties) { $headers[$p.Name] = [string]$p.Value }
    }
    $key = ([string](Get-NodeValue $node 'inferenceGatewayApiKey')).Trim()
    $encrypted = $key -and ($key.StartsWith('__') -or ($key -match '^(?:(enc|encrypted|dpapi|safestorage)[:_]|AQAAANCMnd8|AgAAANCMnd8)'))
    [pscustomobject]@{
        Dir        = $dir
        Hash       = $hash
        Model      = $model
        File       = $file.FullName
        Provider   = [string](Get-NodeValue $node 'inferenceProvider')
        BaseUrl    = ([string](Get-NodeValue $node 'inferenceGatewayBaseUrl')).Trim()
        AuthScheme = [string](Get-NodeValue $node 'inferenceGatewayAuthScheme')
        Headers    = $headers
        ApiKey     = $(if ($key -and -not $encrypted) { $key } else { $null })
    }
}

function Test-GatewayConfigured {
    $c = $null
    try { $c = Get-3pConfig } catch { return $false }
    return [bool]($c -and ($c.Provider -eq 'gateway') -and $c.BaseUrl)
}

# 会话密钥绑定到当前配置文件、内容哈希和地址，进程退出时清理。
function Resolve-ApiKey([switch]$ForcePrompt, $Config) {
    if (-not $Config) { $Config = Get-3pConfig }
    if (-not $Config -or $Config.Provider -ne 'gateway') { throw '先运行 2 保存 Gateway 配置。' }
    $scope = $Config.File + '|' + $Config.Hash + '|' + $Config.BaseUrl
    if ($script:KeyScope -cne $scope) {
        $script:SessionKey = $null
        if (-not $script:KeyScope -and $script:InitialKey) {
            if (-not $env:GATEWAY_BASE_URL -or (Get-SafeGatewayUrl $env:GATEWAY_BASE_URL) -ceq (Get-SafeGatewayUrl $Config.BaseUrl)) {
                $script:SessionKey = $script:InitialKey
            } else { Write-Note '环境变量中的网关与配置不符，忽略对应的测试密钥。' }
        }
        $script:KeyScope = $scope
    }
    if (-not $ForcePrompt) {
        if ($script:SessionKey) { return }
        if ($Config.ApiKey) { $script:SessionKey = $Config.ApiKey; return }
    }
    Write-Info ("本次测试目标：" + (Get-SafeGatewayUrl $Config.BaseUrl))
    $sec = Read-Host '请粘贴 API Key，仅用于测试。更换密钥还需在应用里保存' -AsSecureString
    $ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
    try { $key = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr) }
    finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr); $sec.Dispose() }
    if (-not $key.Trim()) { throw '没有输入 API Key。' }
    $script:SessionKey = $key.Trim()
}

function Split-ArgString([string]$Text) {
    $list = New-Object System.Collections.Generic.List[string]
    foreach ($m in [regex]::Matches([string]$Text, '"([^"]*)"|''([^'']*)''|(\S+)')) {
        if ($m.Groups[1].Success)     { $list.Add($m.Groups[1].Value) }
        elseif ($m.Groups[2].Success) { $list.Add($m.Groups[2].Value) }
        else                          { $list.Add($m.Groups[3].Value) }
    }
    $list.ToArray()
}

function Show-3pGuide {
    Write-Note '请在使用 Claude 的同一 Windows 账户下完成以下操作。无需重装或删除配置。'
    Write-Info '1. 打开 Claude Desktop。缺少 Developer 菜单时，选择 Help > Troubleshooting > Enable Developer Mode。'
    Write-Info '2. Developer > Configure Third-Party Inference，在右上角选中目标配置，必要时新建。'
    Write-Info '3. Connection > Inference provider 选 Gateway。填写中转根地址（去掉末尾 /v1）、鉴权方式和密钥。'
    Write-Info '4. 点击 Apply Changes，再选 Save & Restart 或 Relaunch now。只点 Test connection 或 Export 不会应用配置。'
    Write-Info '若配置窗口只读，请核实是否受组织策略管理。不要手动修改 _meta.json，或将密钥发给他人。'
}

# 只读打开，保持到子进程退出。校验期间与执行期间均不允许覆盖。
function Open-VerifiedScript([string]$Path, [string]$Expected) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
    $handle = [IO.File]::Open($Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
    try {
        if ((Get-FileHash -InputStream $handle -Algorithm SHA256).Hash -eq $Expected) {
            return $handle
        }
    } catch {
        $handle.Dispose()
        throw
    }
    $handle.Dispose()
    return $null
}

# 在当前 Windows PowerShell 主机上实际探测，不凭版本号猜测。
function Test-SetupListIssue {
    $probe = New-Object System.Collections.Generic.List[object]
    $probe.Add('ok')
    try { return (@($probe).Count -ne 1) } catch { return $true }
}

function New-SetupTempScript([string]$Body,[string]$Expected) {
    # UTF-8 BOM、CRLF 和内容一起校验。CreateNew 不允许覆盖任何已有文件。
    $path = Join-Path ([IO.Path]::GetTempPath()) ('ClaudeSetup-' + [guid]::NewGuid().ToString('N') + '.ps1')
    $bytes = [Text.Encoding]::UTF8.GetBytes(([string][char]0xFEFF) + ($Body -replace '\r?\n', "`r`n"))
    $file = [IO.File]::Open($path,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
    try {
        try { $file.Write($bytes, 0, $bytes.Length) } finally { $file.Dispose() }
        $verified = Open-VerifiedScript $path $Expected
        if (-not $verified) { throw '内嵌内容 SHA-256 校验失败，未运行。请重新下载 ClaudeSetup.ps1。' }
        return $verified
    } catch {
        [IO.File]::Delete($path)
        throw
    }
}

# 仅在可复现 PowerShell 的 List[object] 问题时使用，不改原版代码和配置处理逻辑。
function Get-SetupListAdapter {
    return @'
# 仅供出现 List[object] 数组转换错误的宿主使用，作用域为这个独立进程。
param([string]$OriginalFile)
$ErrorActionPreference = 'Stop'
function New-ClaudeSetupObject {
    if ($args.Count -eq 1 -and $args[0] -eq 'System.Collections.Generic.List[object]') {
        return ,([System.Collections.Generic.List[object]]::new())
    }
    Microsoft.PowerShell.Utility\New-Object @args
}
Set-Alias -Name New-Object -Value New-ClaudeSetupObject -Scope Local
$probe = New-Object System.Collections.Generic.List[object]
$probe.Add('ok')
if (@($probe).Count -ne 1) { throw 'PowerShell 集合兼容性复检未通过。' }
# 使用原始文件与原始参数。原版作为子脚本调用时会主动设置全局 LASTEXITCODE。
$global:LASTEXITCODE = 1
& $OriginalFile @args
exit $global:LASTEXITCODE

'@
}

function Invoke-GatewayMenuTarget([ValidateSet('GuestSetupMenu','GuestTestMenu')][string]$Mode) {
    if (!$Guest) {
        $choice=([string](Read-Host '请选择操作对象。1 虚拟机 ClaudeDesk（在此窗口操作） / 2 本机 / 0 返回')).Trim()
        if ($choice -eq '1') {
            $vm=Get-ManagedVM -SkipMedia
            if ($vm.State -ne 'Running') { throw '请先用 5 → 7 启动虚拟机，等待登录桌面。' }
            $s=Open-GuestSession $vm
            try {
                Install-GuestTools $s $null
                Assert-GuestScript $s
                Connect-GuestResources $vm.Id -Session $s
                Write-Step '目标为虚拟机 ClaudeDesk。使用来宾账户的配置和网络，提示和结果显示在主机。'
                $resume=$script:OwnTranscript
                if ($resume) { Stop-Transcript | Out-Null; $script:OwnTranscript=$false }
                try {
                    Invoke-Command -Session $s -ErrorAction Stop -ArgumentList $Mode -ScriptBlock {
                        param($operation)
                        $ErrorActionPreference='Stop'
                        if ($operation -notin 'GuestSetupMenu','GuestTestMenu') { throw '无效的来宾菜单。' }
                        if ((Get-ExecutionPolicy) -eq 'Restricted') { Set-ExecutionPolicy RemoteSigned -Scope Process -Force }
                        & 'C:\ProgramData\ClaudeSetup5\ClaudeSetup.ps1' -Guest -Action $operation
                    }
                } finally {
                    if ($resume) {
                        try { Start-Transcript -Path $script:TranscriptPath -Append | Out-Null; $script:OwnTranscript=$true }
                        catch { Write-Note '主机菜单日志无法续写。' }
                    }
                }
            } finally { Remove-PSSession $s }
            return
        }
        if ($choice -ne '2') { return }
    }
    if ($Mode -eq 'GuestSetupMenu') { Show-GatewayMenu } else { Show-GatewayTestMenu }
}

function Show-GatewayMenu {
    Write-Step '设置中转'
    $state = Get-DesktopRegistration
    if (!$state.Ready) {
        Write-Note "$($state.Text)。暂不对残留配置执行正式设置或在线预览。安装用 1，查看本地数据用 7。"
        Write-Info '1  正式设置（需安装）    2  在线预览（需安装）'
        Write-Info '3  离线预览              4  配置诊断'
        switch (([string](Read-Host '选择编号，0 返回')).Trim()) {
            '3' { Invoke-SetupGateway @('-Offline','-DryRun') }
            '4' { Show-GatewayConfigCheck }
        }
        return
    }
    Write-Info '1  正式设置（备份并写入）  2  在线预览'
    Write-Info '3  离线预览                4  配置诊断'
    Write-Note '1、2 会联网，可能计费。预览和诊断不写配置。'
    Write-Note '原版正式设置会允许所有出站主机，也可能开启自动批准。请先核对网关及权限。'
    if ($env:GATEWAY_API_KEY) { Write-Note '检测到 GATEWAY_API_KEY，原版会优先使用它。请确认密钥属于要测试的网关。' }
    switch (([string](Read-Host '选择编号，0 返回')).Trim()) {
        '1' { Invoke-SetupGateway @() }
        '2' { Invoke-SetupGateway @('-DryRun') }
        '3' { Invoke-SetupGateway @('-Offline','-DryRun') }
        '4' { Show-GatewayConfigCheck }
        '0' { return }
        ''  { return }
        default { Write-Note '没有这个选项，未运行设置。' }
    }
}

function Invoke-SetupGateway([string[]]$Extra) {
    # 核实原版能读到已选中的 Gateway。鉴权、模型、写入、备份和重启仍完全交由原件。
    if ($Extra -match '^-(ConfigDir|NoPause)(:|$)') { throw '请使用主脚本的 -ConfigDir，-NoPause 已由主脚本传入。' }
    if ($Extra -match '^-(ApiKey|WebSearchKey)(:|$)') { throw '请使用原版的密钥输入提示。额外搜索密钥请在可信环境中单独运行原版设置脚本。' }
    if ($Extra -match '^-(?:d|dr|dry|dryr|dryru|dryrun:.*)$') { throw '预览请使用完整开关 -DryRun，避免把预览误判为写入。' }
    $dryRun = $Extra -contains '-DryRun'
    $offline = $Extra -contains '-Offline'
    $allowMissing = $offline -and $dryRun
    try { $chosen = Resolve-GatewaySelection -AllowMissingUrl:$allowMissing -Explain }
    catch {
        $problem = $_.Exception.Message
        Show-3pGuide
        if ($dryRun -or $offline -or $problem -like '找到多个候选配置目录*') { throw $problem }
        if (-not (Get-InstalledClaude)) { throw "$problem 请先确认使用同一 Windows 账户安装并打开了 Claude Desktop。" }
        if (-not (Test-ClaudeRunning)) { Open-ClaudeDesktop }
        $answer = Read-Host '在 Claude 应用更改并重启后选 1 复查，0 取消'
        if ($null -eq $answer -or $answer.Trim() -ne '1') { throw '已取消，未启动设置脚本。' }
        try { $chosen = Resolve-GatewaySelection -Explain }
        catch { throw ('配置还未就绪，未启动原版。' + $_.Exception.Message + ' 请在菜单 2 的第 4 项复查。') }
    }
    $cfgDir = $chosen.Dir
    $applySize = !$dryRun -and !$Guest -and $ClaudeProfile -eq 'Claude-3p'
    $reopen = ($applySize -or ($Guest -and !$dryRun)) -and ($Extra -notcontains '-NoRestart')
    if (!$dryRun) { Assert-ConfigTarget $chosen }
    if ($applySize) {
        Assert-NativePaths
        Write-Info '本机方案正式设置完成后会写入并核对 10 GB 工作盘设置。'
    }

    Write-Step '由原版 setup-claude-desktop.ps1 处理第三方推理配置'
    Write-Info "准备使用：$($chosen.File)"
    if ($reopen) { $Extra = @($Extra) + '-NoRestart' }
    if (-not $offline) {
        Write-Note '原版会向配置的网关发送真实请求，可能产生费用。请确认地址可信。'
        if ($env:GATEWAY_API_KEY) { Write-Note '原版优先使用现有环境变量 GATEWAY_API_KEY。请确认它对应本次网关。' }
    }
    if (-not $dryRun) {
        Write-Note '原版会将 coworkEgressAllowedHosts 设为 *，并可能开启自动批准。可先加 -DryRun 预览。'
        $script:Baseline = $null
    }

    $temporary = $false
    $adapter = $null
    $handle = $null
    $code = $null
    $prevMenu = $env:CLAUDE_SETUP_MENU
    try {
        $file = $SetupScript
        $handle = Open-VerifiedScript $file $SetupSha256
        if ($handle) {
            Write-Ok '使用同目录上传原件，SHA-256 一致。'
        } else {
            if (Test-Path -LiteralPath $file) { Write-Note '同名文件与上传原件不一致，已跳过该文件，未覆盖。' }
            $handle = New-SetupTempScript (Get-EmbeddedSetupSource) $SetupSha256
            $temporary = $true
            Write-Ok '使用主脚本内嵌的上传原件，SHA-256 一致。'
        }
        $childArgs = @('-NoProfile','-ExecutionPolicy','Bypass','-File')
        if ($NativeSetup) {
            Write-Info '已指定 -NativeSetup，直接运行原版，不启用集合兼容处理。'
        } elseif (-not $dryRun -and (Test-SetupListIssue)) {
            # 不重试联网操作。事先用相同 .NET 构造函数消除 PowerShell 添加的对象外包装。
            Write-Note '检测到 List[object] 转数组异常。仅为本次子进程启用集合兼容处理，原版脚本保持原样。'
            $adapter = New-SetupTempScript (Get-SetupListAdapter) '854a454b524c0dea28252c733d4197f8e631901326f7a432f666bd50a8610383'
            $childArgs += $adapter.Name
        }
        $childArgs += @($handle.Name,'-NoPause','-ConfigDir',$cfgDir)
        if ($Extra) { $childArgs += $Extra }
        # 跨过配置保存和重启的时间窗口，避免切换了配置却仍接着跑。
        $again = Resolve-GatewaySelection -AllowMissingUrl:$allowMissing
        if ($chosen.File -ne $again.File -or $chosen.Hash -ne $again.Hash) {
            throw '检查期间配置发生变化，未启动原版。请等待 Claude 重启完成，再运行菜单 2。'
        }
        $env:CLAUDE_SETUP_MENU = '1'
        # 原版会显示 Key 前缀等信息，暂停本脚本自己开启的转录。
        $resumeLog = $script:OwnTranscript
        if ($resumeLog) { Stop-Transcript | Out-Null; $script:OwnTranscript = $false }
        try {
            if ($Guest -and $Action -in 'GuestSetupMenu','GuestTestMenu') {
                # 保留 PowerShell Direct 的交互通道。子进程无法把 Read-Host 提示送回主机。
                $global:LASTEXITCODE=1
                if ($adapter) { & $adapter.Name $handle.Name -NoPause -ConfigDir $cfgDir -NoRestart }
                else { & $handle.Name -NoPause -ConfigDir $cfgDir -NoRestart -DryRun:$dryRun -Offline:$offline }
                $code=$global:LASTEXITCODE
            } else {
                & (Get-PowerShellExe) @childArgs
                $code = $LASTEXITCODE
            }
        } finally {
            if ($resumeLog) {
                try {
                    Start-Transcript -Path $script:TranscriptPath -Append | Out-Null
                    $script:OwnTranscript = $true
                } catch { Write-Note '菜单日志无法续写。' }
            }
        }
    } finally {
        $env:CLAUDE_SETUP_MENU = $prevMenu
        if ($handle -and -not $temporary) { $handle.Dispose() }
        foreach ($temp in @($adapter, $(if ($temporary) { $handle }))) {
            if (-not $temp) { continue }
            $path = $temp.Name
            $temp.Dispose()
            try { [IO.File]::Delete($path) }
            catch { Write-Note "请在关闭占用程序后删除临时文件：$path" }
        }
    }
    if ($code -ne 0) { throw "原版设置脚本未成功完成（退出码 $code），请查看上方提示。" }
    if ($dryRun) { Write-Ok '原版预览结束，未写入配置。' }
    else {
        if ($applySize) { Set-WorkDisk }
        if ($reopen) { Open-ClaudeDesktop }
        Write-Next '运行 3 测试流式与工具调用，再运行 4 开启并验收 Cowork。'
    }
}

# ====================================================================== 4. 开启 Cowork
function Test-DenyServiceLogon {
    $tmp = Join-Path $env:TEMP ('secpol-' + [guid]::NewGuid().ToString('N') + '.inf')
    try {
        & secedit.exe /export /cfg $tmp /areas USER_RIGHTS | Out-Null
        if (-not (Test-Path -LiteralPath $tmp)) { return $false }
        $line = ([IO.File]::ReadAllText($tmp) -split "`r?`n") | Where-Object { $_ -match '^\s*SeDenyServiceLogonRight\s*=' } | Select-Object -First 1
        return [bool]($line -and ($line -match '\*S-1-5-83-0\b'))
    } catch {
        return $false
    } finally {
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
    }
}

function Invoke-EnableCowork($Peer) {
    Assert-NativePaths
    $pkg = Get-InstalledClaude
    if (-not $pkg) { throw '还没有安装 Claude Desktop，请先运行 1。' }
    if ($script:RestartRequired) { throw '之前启用了虚拟机平台，请先重启 Windows。' }
    $script:Baseline = $null
    Write-Step '检查 Cowork 运行条件、服务和网关'
    if (-not (Test-OnSystemDrive (Get-PackageRealLocation $pkg)) -or (Get-PkgDataRedirect)) {
        throw 'Claude 的程序或程序包数据不在 C 盘，Cowork 很可能无法启动。请先运行 1，把 Claude 重新装回 C 盘。'
    }
    Write-Ok 'Claude 程序和程序包数据都在 C 盘'
    if ((Enable-VirtualMachinePlatform) -ne 'ok') { throw '「虚拟机平台」刚开启或还没生效，请重启当前 Windows 后再运行 4。' }
    Write-Ok '「虚拟机平台」已开启'
    $cs  = Get-CimInstance -ClassName Win32_ComputerSystem
    $cpu = Get-CimInstance -ClassName Win32_Processor | Select-Object -First 1
    if (-not $cs.HypervisorPresent) {
        if (-not $cpu.VirtualizationFirmwareEnabled) { throw '未检测到硬件虚拟化。检查 BIOS 的 VT-x/AMD-V 或嵌套虚拟化。' }
        throw 'Hypervisor 未运行。请先重启，并检查 bcdedit 中的 hypervisorlaunchtype。'
    }
    if (Test-DenyServiceLogon) { throw '拒绝作为服务登录策略包含虚拟机账户组，需管理员核查 0x80070569。' }
    foreach ($name in @('vmcompute','hns','CoworkVMService')) {
        $svc = Get-Service -Name $name -ErrorAction SilentlyContinue
        if (-not $svc -or $svc.StartType -eq 'Disabled') { throw "服务 $name 缺失或禁用。检查虚拟机平台、安装权限和重启状态。" }
        if ($svc.Status -ne 'Running') {
            try { Start-Service -Name $name -ErrorAction Stop }
            catch { Write-Note "$name 未能手动启动，请检查 Desktop 启动后的服务和日志。" }
        }
    }
    Show-ServiceCheck
    if ($ClaudeProfile -eq 'Claude-3p') {
        $config = Get-3pConfig
        if (-not $config -or $config.Provider -ne 'gateway') { throw '请先在 2 配置 Gateway。' }
        Write-Info "已核对网关配置 $($config.BaseUrl)"
    }
    Confirm-LocalTask -Peer $Peer
    $it = @(Get-VmItems)
    if ($it.Count -ne 1 -or $it[0].DiskCount -eq 0) { throw '文件任务完成，但没有定位到所选配置的本地 VM 磁盘。请运行 7 核实。' }
    $actual = $it[0].Path
    if (-not (Test-ActiveVmDisk $actual)) { throw '未观察到本次任务使用所选 VM 的证据。检查模式与路径。' }
    $script:Baseline = $it[0].Path
    Write-Ok "本次文件任务已通过，检测到所选配置磁盘：$script:Baseline"
    if ($Guest) { Write-Next '来宾本地验收完成。可从主机 5 → 12 复核共享文件任务。' }
    else { Write-Next '本机验收完成。用 9 打开项目目录。' }
}

# 仅操作本次生成的独立目录。交互桌面任务只接收随机编号和位置类型，不接收任意路径或命令。
function Get-CoworkCheckFolder([string]$Location,[string]$Id) {
    if ($Id -cnotmatch '^[a-f0-9]{32}\z') { throw '测试编号无效。' }
    $base=switch ($Location) {
        'docs' { [Environment]::GetFolderPath('MyDocuments') }
        'work' { "$Workspace\Temp" }
        'share' { 'Z:\Temp' }
        default { throw '测试目录类型无效。' }
    }
    if (!$base -or ![IO.Directory]::Exists($base)) { throw "测试目录不可用 $base" }
    $dir=Join-Path $base ('Cowork-Check-'+$Id)
    if ($Location -ne 'share') { Assert-PlainPath $dir }
    return $dir
}

function Assert-CoworkInput([string]$Dir) {
    if ($Dir -like 'Z:\*') {
        $cfg=Get-CleanGuestSettings
        if (!$cfg) { throw '缺少来宾共享记录。请先完成 5 → 6。' }
        Assert-GuestRoute $cfg.Mac
        Assert-GuestMapping '\\192.168.247.1\ClaudeWork$' $cfg.Owner
    } else { Assert-PlainPath $Dir }
    $files=@(Get-ChildItem -LiteralPath $Dir -Force -ErrorAction Stop)
    if (([IO.File]::GetAttributes($Dir) -band 1024) -or $files.Count -ne 1 -or
        $files[0].Name -cne 'seed.txt' -or ($files[0].Attributes -band 1040) -or $files[0].Length -ne 32 -or
        [IO.File]::ReadAllText($files[0].FullName) -cnotmatch '^[a-f0-9]{32}\z') {
        throw '测试目录内容或类型已变化，未提交。'
    }
}

function Write-CoworkStage([string]$Name,[string]$Text) {
    $key='HKCU:\Software\ClaudeSetup5'
    $history=Get-ItemPropertyValue -LiteralPath $key -Name $Name -ErrorAction Stop
    Set-ItemProperty -LiteralPath $key -Name $Name -Value ($history+"`n"+($Text -replace '[\r\n]+',' ')) -ErrorAction Stop
}

function Get-CoworkEditorText($Element) {
    $pattern=$null
    if ($Element.TryGetCurrentPattern([Windows.Automation.ValuePattern]::Pattern,[ref]$pattern)) {
        $value=([string]$pattern.Current.Value).Trim()
        if ($value) { return $value }
    }
    if ($Element.TryGetCurrentPattern([Windows.Automation.TextPattern]::Pattern,[ref]$pattern)) {
        return ([string]$pattern.DocumentRange.GetText(1024)).Trim()
    }
    return $null
}

# 自动化只允许发送本次预填任务。文件夹和工具权限始终由用户确认。
function Invoke-CoworkSend($Button,[int[]]$Owners,[string]$SendLabel) {
    $invoke=$null
    $title=if ($Button.Current.Name) { $Button.Current.Name } else { $Button.Current.HelpText }
    if (([string]$title).Trim() -notmatch $SendLabel -or $Button.Current.ControlType -ne [Windows.Automation.ControlType]::Button -or
        $Button.Current.ProcessId -notin $Owners -or !$Button.Current.IsEnabled -or $Button.Current.IsOffscreen -or
        $Button.Current.Name -cne $Button.Cached.Name -or
        (!$Button.Cached.Name -and $Button.Current.HelpText -cne $Button.Cached.HelpText) -or
        !$Button.TryGetCurrentPattern([Windows.Automation.InvokePattern]::Pattern,[ref]$invoke)) {
        throw '发送按钮已变化或不支持界面自动化。'
    }
    $invoke.Invoke()
}

function Get-CoworkPrompt([string]$Id) {
    return "测试 $($Id.Substring(0,12))。仅在已授权的测试文件夹内用 Python 读取 seed.txt 的原始字节，计算 SHA-256，将 64 位十六进制结果单独写入同目录的 result.txt（UTF-8）。不要访问其他文件或联网。"
}

function Invoke-CoworkDesktopTest([string]$Name,[string]$Location,[string]$Id) {
    if (![Environment]::UserInteractive -or ![Diagnostics.Process]::GetCurrentProcess().SessionId) { throw '缺少交互式桌面，请先登录 Windows。' }
    if ($Guest) { Assert-GuestDesktopSession }
    $pkg=Get-InstalledClaude -Strict
    if (!$pkg -or !$pkg.InstallLocation) { throw '当前桌面账户未安装 Claude Desktop。' }
    $dir=Get-CoworkCheckFolder $Location $Id
    $leaf=Split-Path $dir -Leaf
    $result=Join-Path $dir 'result.txt'
    Assert-CoworkInput $dir
    $prompt=Get-CoworkPrompt $Id
    $link='claude://cowork/new?q='+[uri]::EscapeDataString($prompt)+'&folder='+[uri]::EscapeDataString($dir)
    Write-CoworkStage $Name '[2/6] 正在打开 Cowork 并预填本次任务。'
    try { Start-Process -FilePath $link -ErrorAction Stop }
    catch { Write-CoworkStage $Name '[2/6] 无法打开 claude://cowork/new，请在 Claude 中手动新建 Cowork 任务。'; return }
    Write-CoworkStage $Name "[3/6] 请在对应桌面核对以下目录，亲自点击 Allow（允许）。已点过请勿重复。目录为 $dir"
    Write-CoworkStage $Name '[4/6] 正在核对目录和预填内容，最多尝试 30 秒。请先完成授权，等待发送提示。'
    $clock=[Diagnostics.Stopwatch]::StartNew()
    $sent=$false
    $permissionShown=$false
    $why='未找到 Claude 窗口，可能尚未登录、窗口最小化或当前版本不支持此链接。'
    try {
        Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes -ErrorAction Stop
        $element=[Windows.Automation.AutomationElement]
        $control=[Windows.Automation.ControlType]
        $scope=[Windows.Automation.TreeScope]
        $cache=[Windows.Automation.CacheRequest]::new()
        foreach ($prop in @($element::NameProperty,$element::ControlTypeProperty,$element::IsOffscreenProperty,
                $element::IsEnabledProperty,$element::IsKeyboardFocusableProperty,$element::IsPasswordProperty,
                $element::ProcessIdProperty,$element::LocalizedControlTypeProperty,$element::HelpTextProperty)) { $cache.Add($prop) }
    } catch { Write-CoworkStage $Name '[4/6] Windows 界面自动化不可用，保留已打开的任务。'; return }
    $pathPattern='(?<![\w\\/])'+[regex]::Escape($dir)+'(?=$|[\s\x22\x27\u201D\u2019\u300D。！？、）)\]]|\.(?:\s|$))'
    $leafPattern='(?<![\w\\/:-])'+[regex]::Escape($leaf)+'(?![\w.\\/:-])'
    $permission='^(?:&?Allow(?: once| access| for this session)?|Approve(?: once)?|Grant access|Trust (?:this )?folder|允许(?:一次|访问)?|仅允许一次|批准(?:一次)?|本次会话允许|信任此文件夹)(?:\s*\(&?[A-Z]\))?$'
    $send='^(?:Send(?: message| prompt| to Claude)?|Submit prompt|Start task|发送(?:消息|给 Claude)?|提交任务|开始任务)(?:\s*\((?:Enter|Return|回车)\))?$'
    while (!(Test-Path -LiteralPath $result)) {
        if (!$sent -and $clock.Elapsed.TotalSeconds -ge 30) { Write-CoworkStage $Name "[4/6] $why 已停止自动发送。"; return }
        if ($sent -and $clock.Elapsed.TotalMinutes -ge 20) { throw '发送后 20 分钟仍没有 result.txt。请检查 Cowork 任务、未处理的权限请求及网关。' }
        if ($sent -and (Get-Service CoworkVMService -ErrorAction Stop).Status -ne 'Running') { throw '提交后 CoworkVMService 已停止。' }
        if (!$sent -and (Get-Process -Name LogonUI -ErrorAction SilentlyContinue | Where-Object { $_.SessionId -eq [Diagnostics.Process]::GetCurrentProcess().SessionId })) {
            Write-CoworkStage $Name '[4/6] 目标桌面仍在登录或已锁定，请先解锁，再手动核对任务。'
            return
        }
        $submit=$null
        $editor=$null
        $issue=$null
        try {
            $owners=@(Get-ClaudeDesktopProcesses @($pkg.InstallLocation) | ForEach-Object { $_.Id })
            $windows=@(foreach ($owner in $owners) {
                $filter=[Windows.Automation.PropertyCondition]::new($element::ProcessIdProperty,[int]$owner)
                foreach ($window in ($element::RootElement).FindAll($scope::Children,$filter)) {
                    if (!$window.Current.IsOffscreen -and $window.Current.ProcessId -in $owners) { $window }
                }
            })
            if (!$sent -and $windows.Count) { $why='未能在 Claude 控件中识别本次目录或任务。' }
            $blocked=$false
            foreach ($win in $windows) {
                $cache.Push()
                try { $nodes=$win.FindAll($scope::Descendants,[Windows.Automation.Condition]::TrueCondition) }
                finally { $cache.Pop() }
                $visible=@($nodes | Where-Object { !$_.Cached.IsOffscreen -and $_.Cached.ProcessId -in $owners })
                $buttons=@($visible | Where-Object { $_.Cached.ControlType -eq $control::Button -and $_.Cached.IsEnabled })
                $labels=@($visible | ForEach-Object { $_.Cached.Name }) + @($win.Current.Name)
                $text=($labels -join [Environment]::NewLine) -replace '[\u200E\u200F\u202A-\u202E\u2066-\u2069]',''
                $hasDialog=($win.Current.ClassName -eq '#32770' -or !$win.Current.IsEnabled -or
                    ($visible | Where-Object { $_.Cached.LocalizedControlType -match 'dialog|对话框' }) -or
                    ($buttons | Where-Object { ([string]$_.Cached.Name).Trim() -match $permission }))
                if ($hasDialog) { $blocked=$true }
                if (!$sent -and ($labels -match '^(?:Log in to Claude|Sign in to Claude|登录 Claude|登录到 Claude|Continue with Google|使用 Google 继续)$')) {
                    $why='Claude 仍显示登录或首次配置界面。'
                    continue
                }
                if (!$text.Contains($leaf) -and !$text.Contains($Id.Substring(0,12)) -and !($visible | Where-Object {
                    $_.Cached.HelpText -match $pathPattern -or $_.Cached.HelpText -match $leafPattern
                })) { continue }
                if ($sent) {
                    if ($text -match '(?im)^(?:API Error: 429|Rate limit exceeded|Too many requests|Usage limit reached|请求过于频繁|已达到使用限制)') { $issue='Cowork 提示请求限流或额度不足。' }
                    if ($text -match '(?im)^(?:Failed to start (?:Claude.s )?workspace|Cowork is unavailable|无法启动工作区|工作区启动失败)') { $issue='Cowork 工作区启动失败，请检查嵌套虚拟化和工作盘。' }
                    if ($text -match '(?im)^(?:Authentication failed|Invalid API key|API Error: (?:401|403)|认证失败|身份验证失败)') { $issue='网关鉴权失败，请用菜单 3 核对密钥与模型。' }
                    if ($text -match '(?im)^API Error: 5\d\d') { $issue='网关返回 5xx 服务端错误，请检查网关和上游服务。' }
                    if ($text -match '(?im)^(?:Connection error|Network error|Failed to connect|网络连接失败|网络错误)') { $issue='Cowork 报告连接失败，请检查当前系统的代理与网关。' }
                    if ($text -match '(?im)^(?:API Error: (?:400|404)|Model not found|模型不存在|未找到模型)') { $issue='网关拒绝请求或未找到模型，请用菜单 3 核对地址和模型。' }
                    if ($clock.Elapsed.TotalSeconds -ge 15 -and !$hasDialog -and !$permissionShown) {
                        foreach ($box in $visible) {
                            if ($box.Cached.ControlType -eq $control::Edit -and !$box.Cached.IsPassword -and (Get-CoworkEditorText $box) -ceq $prompt) {
                                Write-CoworkStage $Name '[5/6] 输入框仍有原任务，无法确认发送。请核对会话，只有明确未发出时才手动发送一次。'
                                return
                            }
                        }
                    }
                    continue
                }
                if ($hasDialog) { continue }
                $attached=@($visible | Where-Object {
                    $_.Cached.ControlType -notin $control::Edit,$control::Document -and
                    ($_.Cached.Name -match $leafPattern -or $_.Cached.Name -match $pathPattern -or $_.Cached.HelpText -match $pathPattern -or $_.Cached.HelpText -match $leafPattern)
                })
                $why='未能核对本次文件夹。已授权时请检查它是否显示在当前任务内。'
                if (!$attached.Count) { continue }
                $editors=@($visible | Where-Object { $_.Cached.ControlType -in $control::Edit,$control::Document -and
                    $_.Cached.IsEnabled -and $_.Cached.IsKeyboardFocusable -and !$_.Cached.IsPassword -and $_.Cached.Name -notmatch 'search|搜索' })
                $matchesText=@($editors | Where-Object { (Get-CoworkEditorText $_) -ceq $prompt })
                $why='已看到测试目录，但无法唯一核对预填内容，未覆盖已有输入。'
                if ($matchesText.Count -ne 1) { continue }
                $candidates=@($buttons | Where-Object { ([string]$_.Cached.Name).Trim() -match $send -or (!$_.Cached.Name -and $_.Cached.HelpText -match $send) })
                $why='发送按钮不可用或不唯一。'
                if ($candidates.Count -ne 1 -or $submit) { $submit=$null; break }
                $editor=$matchesText[0]
                $submit=$candidates[0]
            }
        } catch [Windows.Automation.ElementNotAvailableException] { Start-Sleep -Milliseconds 500; continue }
        catch { Write-CoworkStage $Name "无法读取 Claude 控件（$($_.Exception.GetType().Name)），不再自动发送。"; return }
        if (Test-Path -LiteralPath $result) { break }
        if ($issue) { throw $issue }
        if ($sent) {
            if (!$owners.Count) { throw '提交后 Claude Desktop 已退出。' }
            if ($blocked -and !$permissionShown) {
                Write-CoworkStage $Name '[5/6] Claude 可能正在请求额外权限，请在目标桌面人工核对。脚本继续等待结果。'
                $permissionShown=$true
            } elseif (!$blocked -and $permissionShown) {
                Write-CoworkStage $Name '[5/6] 等待 Cowork 写入 result.txt，无需重复发送。'
                $permissionShown=$false
            }
            Start-Sleep -Seconds 3
            continue
        }
        if ($blocked) { $why='Claude 仍有弹窗或权限请求，请在对应桌面核对。' }
        elseif ($submit -and $clock.Elapsed.TotalSeconds -lt 30) {
            try { Assert-CoworkInput $dir }
            catch { if (Test-Path -LiteralPath $result) { break }; throw }
            try {
                if ((Get-CoworkEditorText $editor) -cne $prompt) { Write-CoworkStage $Name '[4/6] 输入框内容已变化，取消自动发送。'; return }
                if (Test-Path -LiteralPath $result) { break }
                if ($clock.Elapsed.TotalSeconds -ge 30) { $why='发送前核对耗时过长。'; continue }
                Invoke-CoworkSend $submit $owners $send
            } catch { Write-CoworkStage $Name '[4/6] 无法确认发送是否成功，请先核对会话。脚本不会重试。'; return }
            $sent=$true
            $clock.Restart()
            Write-CoworkStage $Name '[5/6] 已调用发送，等待 Cowork 写入 result.txt。如出现权限请求请人工核对。'
            continue
        }
        Start-Sleep -Milliseconds 750
    }
    if (!$sent) { Write-CoworkStage $Name '[5/6] 检测到本次目录已有结果，直接校验，未重复发送。' }
}

function Confirm-LocalTask([switch]$Shared,$Peer,$Session) {
    $target=if ($Guest -or $Shared) { '虚拟机' } else { '本机' }
    $id=[guid]::NewGuid().ToString('N')
    $location='docs'
    if ($Shared) { Assert-DriveD; $location='work' }
    elseif (!$Guest -and [IO.Directory]::Exists("$Workspace\Temp")) { $location='work' }
    $dir=Get-CoworkCheckFolder $location $id
    Write-Info "[$target] [1/6] 创建独立测试目录 $dir（按 0 停止等待）"
    if ([IO.Directory]::Exists($dir)) { throw '随机测试目录已存在，已停止。' }
    New-PlainFolder $dir
    $seed=Join-Path $dir 'seed.txt'
    $result=Join-Path $dir 'result.txt'
    $file=[IO.File]::Open($seed,'CreateNew','Write','None')
    try {
        $bytes=[Text.Encoding]::ASCII.GetBytes([guid]::NewGuid().ToString('N'))
        $file.Write($bytes,0,$bytes.Length)
    } finally { $file.Dispose() }
    $expected=(Get-FileHash -LiteralPath $seed -Algorithm SHA256).Hash
    $rootId=Get-EntryIdentity $dir $true
    $seedId=Get-EntryIdentity $seed $false
    $deadline=[datetime]::UtcNow.AddMinutes(21)
    if ($Shared) {
        Invoke-Command -Session $Session -ScriptBlock (Get-Command Invoke-GuestDriveTask).ScriptBlock -ArgumentList 'CoworkUI',"share-$id" -ErrorAction Stop
    } else {
        $localPath=if (!$Guest) { $PSCommandPath }
        Invoke-GuestDriveTask -Mode CoworkUI -Check "$location-$id" -LocalScript $localPath -Peer $Peer -WatchPath $result
    }
    # 不依赖 Claude 暴露的控件。无法核对自动发送时仍等同一目录的真实结果。
    if (!(Test-Path -LiteralPath $result)) {
        $displayDir=if ($Shared) { 'Z:\Temp\'+(Split-Path $dir -Leaf) } else { $dir }
        Write-Note "[$target] 已停止自动发送。请先查看 Cowork 会话，已发送或正在运行时请勿重发。"
        Write-Info "[$target] 若尚未发送，请核对文件夹 $displayDir（已授权时无需重选），在对应桌面手动发送一次。"
        Write-Info "[$target] 未预填时可复制下一行。"
        Write-Info (Get-CoworkPrompt $id)
        $minutes=[math]::Min(20,[int][math]::Ceiling(($deadline-[datetime]::UtcNow).TotalMinutes))
        if ($minutes -le 0) { throw "[$target] 已到等待时限，未找到 $displayDir\result.txt。" }
        $aborted=@{Value=$false}
        $complete=Wait-Until -TimeoutMinutes $minutes -Text "[$target] [5/6] 等待 result.txt，发出任务后无需返回控制台确认" -Condition {
            if ($Peer) { Receive-CoworkProgress $Peer | Out-Null }
            return (Test-Path -LiteralPath $result)
        } -OnCancel { $aborted.Value=$true; if ($Peer) { $Peer.Stop=$true } }
        if (!$complete -and $aborted.Value) { throw '已停止等待，已提交的任务可能仍在运行。' }
        if (!$complete) { throw "[$target] 等待超时，未找到 $displayDir\result.txt。请检查任务是否已发送、有无待确认权限或网关报错。" }
    }
    Write-Info "[$target] [6/6] 检查原始文件、结果格式和 SHA-256。"
    Assert-PlainPath $dir
    if ((Get-EntryIdentity $dir $true) -cne $rootId) { throw '测试目录身份已变化。' }
    if ((Get-EntryIdentity $seed $false) -cne $seedId) { throw '测试期间 seed.txt 被替换，结果无效。' }
    if ((Get-FileHash -LiteralPath $seed -Algorithm SHA256).Hash -ine $expected) { throw '测试期间 seed.txt 被修改，结果无效。' }
    for ($i=0;$i -lt 5;$i++) {
        try {
            $entry=Get-Item -LiteralPath $result -Force -ErrorAction Stop
            if (($entry.Attributes -band 1040) -or $entry.Length -gt 256) { throw 'result.txt 是链接、目录或超过 256 字节。' }
            [void](Get-EntryIdentity $result $false)
            $stream=[IO.File]::Open($result,'Open','Read','Read')
            try {
                $buf=[byte[]]::new(257)
                $count=$stream.Read($buf,0,$buf.Length)
                if ($count -gt 256 -or $stream.ReadByte() -ne -1) { throw 'result.txt 超过 256 字节。' }
                $actual=[Text.Encoding]::UTF8.GetString($buf,0,$count).TrimStart([char]0xFEFF).Trim()
            } finally { $stream.Dispose() }
            if ($actual -match '^[a-f0-9]{64}\z') { break }
            if ($i -eq 4) { throw 'result.txt 格式不符，要求仅有 64 位十六进制 SHA-256。' }
        } catch [IO.IOException] { if ($i -eq 4) { throw "无法读取 result.txt。$($_.Exception.Message)" } }
        Start-Sleep -Seconds 1
    }
    if ($actual -ine $expected) { throw 'result.txt 的 SHA-256 与原始 seed.txt 不符。' }
    Write-Ok "[$target] 文件校验通过，正在复核 Cowork 服务和活动磁盘。"
    if ($Shared) { return }
    if ((Get-Service -Name CoworkVMService -ErrorAction Stop).Status -ne 'Running') { throw '文件正确，但 CoworkVMService 未在运行。' }
}
function Test-ActiveVmDisk([string]$Dir) {
    $disks = @(Get-LocalDisks $Dir)
    foreach ($disk in $disks) {
        if ($disk.Extension -in @('.vhdx','.vhd') -and (Get-Command Get-DiskImage -ErrorAction SilentlyContinue)) {
            try { if ((Get-DiskImage -ImagePath $disk.FullName -ErrorAction Stop).Attached) { return $true } } catch { }
        }
        try {
            $s = [IO.File]::Open($disk.FullName,'Open','Read','None')
            $s.Dispose()
        } catch [IO.IOException] {
            if (($_.Exception.HResult -band 65535) -in @(32,33)) { return $true }
        }
    }
    return $false
}

# 虚拟机方案。只管理固定名称、标记、目录和虚拟磁盘均匹配的第二代虚拟机。
function Get-HostPlan {
    $cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
    $cs = Get-CimInstance Win32_ComputerSystem
    $total = [int64]$cs.TotalPhysicalMemory
    $ram = if ($total -ge 30GB) { 16GB } else { 8GB }
    $cores = [math]::Min(6,[math]::Max(2,[int]$cs.NumberOfLogicalProcessors - 2))
    $feature = (Get-WindowsOptionalFeature -Online -FeatureName Microsoft-Hyper-V-All).State
    $support = $cs.HypervisorPresent -or ($cpu.VirtualizationFirmwareEnabled -and $cpu.SecondLevelAddressTranslationExtensions -and $cpu.VMMonitorModeExtensions)
    Write-Info ("{0} | {1} 逻辑处理器 | 总内存 {2} | Hyper-V {3}" -f $cpu.Name,$cs.NumberOfLogicalProcessors,(Format-GB $total),$feature)
    Write-Info ("HypervisorPresent={0} | 固件虚拟化={1} | SLAT={2}" -f $cs.HypervisorPresent,$cpu.VirtualizationFirmwareEnabled,$cpu.SecondLevelAddressTranslationExtensions)
    Write-Info ("建议 {0} vCPU、固定 {1}、动态磁盘上限 160 GB。嵌套还要在来宾中实测。" -f $cores,(Format-GB $ram))
    if ([Environment]::OSVersion.Version.Build -lt 22000 -or (Get-OsArch) -ne 'x64' -or $cpu.Manufacturer -notmatch 'GenuineIntel|AuthenticAMD') { throw '仅为 Windows 11 x64、支持嵌套的 Intel / AMD 平台设计。' }
    if (!$support) { throw '请先核对处理器、SLAT 和 BIOS 中的 VT-x / AMD-V。' }
    if ($total -lt 15GB -or $cs.NumberOfLogicalProcessors -lt 4) { throw '本部署预设至少需要约 16 GB 主机内存和 4 个逻辑处理器。' }
    Assert-DriveD
    $free = (Get-PSDrive D).Free
    Write-Info ("D 剩余 {0}" -f (Format-GB $free))
    [pscustomobject]@{Cores=$cores;RAM=$ram;Free=$free;Feature=[string]$feature;Hypervisor=$cs.HypervisorPresent;AMD=($cpu.Manufacturer -eq 'AuthenticAMD')}
}
function Initialize-HyperHost([switch]$Unattended) {
    $plan = Get-HostPlan
    if ($script:HostReboot) { Write-Next 'Hyper-V 刚刚更改，请先重启主机。'; return $false }
    if ($plan.Feature -eq 'Disabled') {
        if ($Unattended) { throw '请先启用 Hyper-V，再启动无人值守安装。' }
        if ((Read-Host '启用 Hyper-V 将影响主机虚拟化环境。1 启用 / 0 取消') -cne '1') { throw '已取消。' }
        Enable-WindowsOptionalFeature -Online -FeatureName Microsoft-Hyper-V-All -All -NoRestart | Out-Null
        $script:HostReboot = $true
        $script:RestartRequired = $true
        Write-Next '请重启主机，重新运行 5 → 20。'
        return $false
    }
    if ($plan.Feature -ne 'Enabled' -or !$plan.Hypervisor) { throw '先重启主机。若仍未就绪，请检查 Hyper-V 功能和 hypervisorlaunchtype。' }
    Import-Module Hyper-V -ErrorAction Stop
    $svc = Get-Service vmms
    if ($svc.Status -ne 'Running') { Start-Service vmms }
    Write-Ok '主机 Hyper-V 已就绪。'
    return $true
}
function Assert-InVmTree([string]$Path,[switch]$File) {
    if (!$Path -or $Path -notmatch '^D:\\' -or !(Test-IsUnder ([IO.Path]::GetFullPath($Path)) $HvRoot)) { throw "发现非专用目录路径 $Path" }
    if ($File) {
        Assert-PlainPath (Split-Path $Path -Parent)
        if ([IO.File]::GetAttributes($Path) -band 1024) { throw "不允许指向其他位置的文件 $Path" }
    } else { Assert-PlainPath $Path }
}
function Get-ManagedVM([switch]$Optional,[switch]$AllowPending,[switch]$SkipMedia) {
    Assert-DriveD
    $list = @(Get-VM -ErrorAction Stop | Where-Object { $_.Name -eq $HvName })
    if (!$list.Count -and $Optional) { return }
    if ($list.Count -ne 1) { throw '找不到唯一受管虚拟机。重装过主机系统时请用 1 → 5 恢复，首次安装请运行 5 → 20。' }
    $v = $list[0]
    $pending = $v.Notes -ceq ('ClaudeSetup/5 pending '+$v.Id)
    if ($v.Generation -ne 2 -or (!$pending -and $v.Notes -cne ('ClaudeSetup/5 '+$v.Id))) { throw '同名虚拟机未通过标记校验，拒绝接管。' }
    if ($pending -and !$AllowPending) { throw '创建尚未完成，请在主机运行 5 → 20 续装。' }
    Assert-InVmTree $v.Path
    if (!$pending) {
        Assert-InVmTree $v.SnapshotFileLocation
        Assert-InVmTree $v.SmartPagingFilePath
    }
    if ($v.ConfigurationLocation) { Assert-InVmTree $v.ConfigurationLocation }
    $drives = @(Get-VMHardDiskDrive -VM $v)
    if ($drives.Count -ne 1) { throw '系统盘数量异常。' }
    $path = $drives[0].Path
    $seen = @{}
    while ($true) {
        Assert-InVmTree $path -File
        if ($seen.Count -ge 256 -or $seen.ContainsKey($path)) { throw '磁盘父链异常。' }
        $seen[$path] = 1
        $parent = (Get-VHD -Path $path -ErrorAction Stop).ParentPath
        if (!$parent) { break }
        $path = $parent
    }
    if ($path -ine $OsDisk) { throw '虚拟磁盘基盘路径与预期不一致。' }
    if (!$SkipMedia) { foreach ($dvd in @(Get-VMDvdDrive -VM $v)) { if ($dvd.Path) { Assert-Iso $dvd.Path } } }
    return $v
}
function Assert-Iso([string]$File) {
    if ($File -notmatch '^D:\\.+\.iso$' -or !(Test-Path -LiteralPath $File -PathType Leaf) -or
        (Test-IsUnder $File $Workspace) -or ([IO.File]::GetAttributes($File) -band 1024)) { throw '请指定 D 盘共享区外可信的 Windows 11 x64 ISO。' }
    Assert-PlainPath (Split-Path $File -Parent)
}
function Get-InstallMedia {
    $answer = $IsoPath
    if (!$answer) { $answer = Read-Host '粘贴 Windows 11 x64 安装 ISO 完整路径（D 盘）' }
    if (!$answer) { throw '已取消。' }
    $answer = Resolve-FromScriptDir $answer
    Assert-Iso $answer
    Assert-LocalInput $answer
    return $answer
}
function Assert-BootSecurity($VM) {
    if (!(Get-VMSecurity -VM $VM -ErrorAction Stop).TpmEnabled -or [string](Get-VMFirmware -VM $VM -ErrorAction Stop).SecureBoot -ne 'On') {
        throw '虚拟 TPM 或安全启动未生效，未启动来宾。请在 Hyper-V 管理器检查，不要重置已有保护器。'
    }
}
function New-ClaudeVM([string]$AutomaticIso) {
    if (!(Initialize-HyperHost -Unattended:([bool]$AutomaticIso))) { return }
    $existing = Get-ManagedVM -Optional -AllowPending
    if ($AutomaticIso -and $existing) { throw '出现已有实例，未接管。' }
    if ($existing -and $existing.Notes -ceq ('ClaudeSetup/5 '+$existing.Id)) { Write-Info '受管虚拟机已存在，未覆盖。'; return }
    $plan = Get-HostPlan
    $switch = Get-VMSwitch -Id 'c08cb7b8-9b3c-408e-8e30-5e16a3aeb444' -ErrorAction Stop
    if (!$switch -or $switch.SwitchType -ne 'Internal') { throw '请先修复 Hyper-V 默认交换机。' }
    if ($existing) {
        if ($existing.State -ne 'Off' -or @(Get-VMSnapshot -VM $existing).Count -or
            (Get-VMHardDiskDrive -VM $existing).Path -ine $OsDisk) { throw '未完成的实例不是原始关机状态，请先核查。' }
        $adapters = @(Get-VMNetworkAdapter -VM $existing)
        if ($adapters.Count -ne 1 -or $adapters[0].SwitchId -ne $switch.Id) { throw '未完成的实例网络已改变，停止续装。' }
        Write-Note "检测到上次未完成的受管虚拟机 $($existing.Id)。仅在从未启动安装过 Windows 的情况下继续。"
        if ((Read-Host '1 继续配置 / 0 取消') -cne '1') { throw '已取消。' }
        $v = $existing
        $drives = @(Get-VMDvdDrive -VM $v)
        if ($drives.Count -gt 1) { throw '存在多个光驱，未更改启动介质。' }
        if (!$drives.Count -or !$drives[0].Path) { $iso = Get-InstallMedia }
    } else {
        if ($AutomaticIso) {
            if ($plan.Free -lt 15GB) { throw '应用系统后 D 盘可用空间过低。' }
            $iso=$AutomaticIso
            Assert-Iso $iso
        } else {
            if ($plan.Free -lt 80GB) { throw '本部署预设要求首次创建前 D 盘至少有 80 GB 可用空间。' }
            $iso = Get-InstallMedia
        }
        if (Test-IsUnder $ScriptDir $HvRoot) { throw '请将工具放在虚拟机目录外。' }
        if ((Test-PlainDirectory $HvRoot) -and (Get-ChildItem -LiteralPath $HvRoot -Force | Select-Object -First 1)) { throw "目录非空，未接管已有文件 $HvRoot" }
        if (!$AutomaticIso -and (Read-Host "确认在 $HvRoot 创建 $HvName，已核对 ISO 和来宾许可。1 创建 / 0 取消") -cne '1') { throw '已取消。' }
        foreach ($sub in 'Disks','Checkpoints','Paging','Config') {
            New-PlainFolder "$HvRoot\$sub"
            if ([IO.File]::GetAttributes("$HvRoot\$sub") -band 18432) { throw '专用目录包含压缩或 EFS，停止创建。' }
        }
        if ((Get-ManagedVM -Optional -AllowPending) -or (Get-PlainFiles $HvRoot | Select-Object -First 1)) { throw '名称或存储目录发生变化，已停止。' }
        $v = New-VM -Name $HvName -Generation 2 -Path "$HvRoot\Config" -NewVHDPath $OsDisk -NewVHDSizeBytes 160GB -SwitchName $switch.Name -MemoryStartupBytes $plan.RAM
        # 先记下 VMId。标记之前失败的实例留给人工核对，绝不按同名或磁盘路径自动接管。
        Set-VM -VM $v -Notes ('ClaudeSetup/5 pending '+$v.Id)
    }
    $id = $v.Id
    $v = Get-ManagedVM -AllowPending
    if ($v.Id -ne $id -or $v.State -ne 'Off' -or $v.Notes -cne ('ClaudeSetup/5 pending '+$id)) { throw '实例或状态改变，已中止。' }
    Set-VM -VM $v -SnapshotFileLocation "$HvRoot\Checkpoints" -SmartPagingFilePath "$HvRoot\Paging" -AutomaticCheckpointsEnabled $false -AutomaticStopAction ShutDown -AutomaticStartAction Nothing -CheckpointType ProductionOnly
    Set-VMMemory -VM $v -DynamicMemoryEnabled $false -StartupBytes $plan.RAM
    Set-VMProcessor -VM $v -Count $plan.Cores
    if (!(Get-VMSecurity -VM $v).TpmEnabled) {
        # 新建时初始化一次。恢复中断时，只有明确读到空保护器才允许初始化。
        $needKey = !$existing
        if ($existing) {
            $kp = Get-VMKeyProtector -VM $v -ErrorAction Stop
            $needKey = $null -eq $kp -or ($kp -is [array] -and $kp.Length -eq 0)
        }
        if ($needKey) { Set-VMKeyProtector -VM $v -NewLocalKeyProtector }
        Enable-VMTPM -VM $v
    }
    $drives = @(Get-VMDvdDrive -VM $v)
    if (!$drives.Count) { $dvd = Add-VMDvdDrive -VM $v -Path $iso -PassThru }
    elseif ($drives.Count -eq 1) {
        $dvd = $drives[0]
        if (!$dvd.Path) { $dvd = Set-VMDvdDrive -VMDvdDrive $dvd -Path $iso -PassThru }
    } else { throw '有多个光驱，请人工核对。' }
    Assert-Iso $dvd.Path
    Set-VMFirmware -VM $v -EnableSecureBoot On -SecureBootTemplate MicrosoftWindows -FirstBootDevice $dvd
    Assert-BootSecurity $v
    $v = Get-ManagedVM -AllowPending
    if ($v.Id -ne $id -or $v.State -ne 'Off' -or $v.DynamicMemoryEnabled -or $v.AutomaticCheckpointsEnabled -or
        $v.SnapshotFileLocation.TrimEnd('\') -ine "$HvRoot\Checkpoints" -or $v.SmartPagingFilePath.TrimEnd('\') -ine "$HvRoot\Paging") { throw '虚拟机设置回读不一致，请检查后重试。' }
    Set-VM -VM $v -Notes ('ClaudeSetup/5 '+$id)
    [void](Get-ManagedVM)
    Write-Ok '已核对虚拟机身份、存储路径、固定内存、虚拟 TPM 和安全启动。'
}


function Enable-ClaudeNesting {
    $v = Get-ManagedVM
    $plan = Get-HostPlan
    if (($plan.AMD -and [version]$v.Version -lt [version]'9.3') -or [version]$v.Version -lt [version]'8.0') { throw '虚拟机配置版本过低。' }
    if ((Get-VMProcessor -VM $v).ExposeVirtualizationExtensions -and !$v.DynamicMemoryEnabled) { Write-Ok '已开启嵌套，使用固定内存。'; return }
    if ($v.State -ne 'Off') { throw '请先用 5 → 9 正常关机，再开启嵌套。' }
    Set-VMMemory -VM $v -DynamicMemoryEnabled $false
    Set-VMProcessor -VM $v -ExposeVirtualizationExtensions $true
    if (!(Get-VMProcessor -VM $v).ExposeVirtualizationExtensions) { throw '未检测到虚拟化扩展。' }
    Write-Ok '已向来宾暴露虚拟化扩展。'
}
# 仅在受管来宾内通过 PowerShell Direct 运行。控制台登录和 VMConnect 增强会话是两个独立状态。
function Get-ClaudeEnhancedGuestCommand {
    return {
        param([pscredential]$Account,[string]$Client,[guid]$ExpectedVm,[int]$OwnDesktop,[bool]$EnableGuest,[bool]$Tracked,[bool]$WaitForLogin,[bool]$AwaitDesktop,[string]$Recovery,[string]$Unlock,[bool]$Fast=$false,[bool]$Release=$false)
        $ErrorActionPreference='Stop'
        $identity=[Security.Principal.WindowsIdentity]::GetCurrent()
        $pc=Get-CimInstance Win32_ComputerSystem
        $user=($Account.UserName -split '\\')[-1]
        $owner=$pc.Name+'\'+$user
        if (!$Account -or !$Account.Password.Length -or $Account.UserName -notin $owner,('.\'+$user) -or
            $identity.Name -ine $owner -or $pc.Name -ine $env:COMPUTERNAME -or $pc.PartOfDomain -or
            $pc.Model -ine 'Virtual Machine' -or $Client -notmatch '^[a-z0-9_-]{1,15}$' -or
            !([Security.Principal.WindowsPrincipal]::new($identity)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
            return 'IDENTITY'
        }
        $params=Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Virtual Machine\Guest\Parameters' -ErrorAction SilentlyContinue
        if ($params.VirtualMachineId -and ($params.VirtualMachineId -as [guid]) -ne $ExpectedVm) { return 'IDENTITY' }
        if ($params.PhysicalHostName -and ($params.PhysicalHostName -split '\.')[0] -ine $Client) { return 'IDENTITY' }
        if ($Unlock -and ($Unlock -notin 'Check','Verify','Clipboard' -or !$Tracked -or $EnableGuest -or $Recovery -or $WaitForLogin -or $AwaitDesktop -or
            ($Unlock -eq 'Verify' -and $OwnDesktop -lt 1))) { return 'IDENTITY' }
        if ($Recovery) {
            if ($OwnDesktop -or $WaitForLogin -or $AwaitDesktop -or $Recovery -notmatch '\A(?:Probe|(?:Restart|After)-[0-9]{18})\z') { return 'IDENTITY' }
            if ($Recovery -like 'After-*') {
                # Hyper-V 在来宾重启期间仍可显示 Running。以 Windows 启动时间确认已进入新的启动周期。
                $boot=(Get-CimInstance Win32_OperatingSystem).LastBootUpTime
                $priorBoot=[long]$Recovery.Substring(6)
                if (!$boot -or $boot.ToUniversalTime().Ticks -le ($priorBoot+[timespan]::FromSeconds(5).Ticks)) { return 'BOOT_PENDING' }
            }
        }
        $policy=Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\Terminal Services' -ErrorAction SilentlyContinue
        $notice=Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' -ErrorAction SilentlyContinue
        # VMConnect 使用 Hyper-V 增强会话侦听器。普通 RDP-Tcp 的局部选项不代表这条连接的策略。
        $listener=Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server\WinStations\31C5CE94259D4006A9E4' -ErrorAction SilentlyContinue
        if ($policy.fDenyTSConnections -eq 1) { return 'POLICY' }
        # 只读核对实际生效的增强会话设置。组策略强制提示、登录公告均保留。
        $prompt=($listener.fPromptForPassword -eq 1)
        if ($policy.fPromptForPassword -ne 1) {
            try {
                $effective=@(Get-CimInstance -Namespace 'root\cimv2\TerminalServices' -ClassName Win32_TSLogonSetting -Filter "TerminalName='31C5CE94259D4006A9E4'" -Property TerminalName,PromptForPassword,PolicySourcePromptForPassword -ErrorAction Stop)
            } catch { $effective=@() }
            if ($effective.Count -eq 1 -and $effective[0].PromptForPassword -in 0,1) {
                $prompt=($effective[0].PromptForPassword -eq 1)
            }
        }
        $interactive=if ($policy.fPromptForPassword -eq 1) { 'INTERACTIVE_GPO' }
            elseif ($prompt) { 'INTERACTIVE_LISTENER' }
            elseif ((($notice.legalnoticetext -join '')+($notice.legalnoticecaption -join '')) -match '[^\s\p{Cf}\x00]') { 'INTERACTIVE_NOTICE' }
        if (($WaitForLogin -or $AwaitDesktop) -and (!$Tracked -or $EnableGuest -or $OwnDesktop -ne 0 -or ($WaitForLogin -and $AwaitDesktop))) { return 'IDENTITY' }
        if ($interactive -and $Unlock -ne 'Clipboard' -and ($EnableGuest -or $OwnDesktop -gt 0 -or $AwaitDesktop -or $Unlock)) { return $interactive }
        $edition=(Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion').EditionID
        if ($edition -match '^(Core|Home|Starter)') { return 'EDITION' }
        if ($OwnDesktop -eq 0 -and $EnableGuest) {
            foreach ($name in 'TermService','vmicrdv') {
                $svc=Get-Service -Name $name -ErrorAction SilentlyContinue
                if (!$svc -or $svc.StartType -eq 'Disabled') { return 'SERVICE' }
            }
            $ts=Get-CimInstance -Namespace 'root\cimv2\TerminalServices' -ClassName Win32_TerminalServiceSetting
            if ($ts.AllowTSConnections -ne 1) {
                if ($ts.PolicySourceAllowTSConnections -eq 1) { return 'POLICY' }
                # 启用来宾远程桌面能力，保留原有防火墙、NLA 和密码策略。
                $change=Invoke-CimMethod -InputObject $ts -MethodName SetAllowTSConnections -Arguments @{
                    AllowTSConnections=[uint32]1;ModifyFirewallException=[uint32]0
                }
                if ($change.ReturnValue -ne 0) { return 'SERVICE' }
            }
            foreach ($name in 'TermService','vmicrdv') {
                if ((Get-Service -Name $name).Status -ne 'Running') { Start-Service -Name $name -ErrorAction Stop }
            }
        }
        if (!('ClaudeSetup515.OwnConsole' -as [type])) {
            Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Security;
using System.Security.Principal;
using System.Text.RegularExpressions;
namespace ClaudeSetup515 {
    public static class OwnConsole {
        [StructLayout(LayoutKind.Sequential)]
        // WTS_SESSION_INFO_1W。未登录的会话没有用户名，以成功枚举的结果为准。
        private struct Station {
            public int ExecEnvId, State, Id;
            public IntPtr Name, Host, User, Domain, Farm;
        }
        [DllImport("kernel32.dll")] private static extern uint WTSGetActiveConsoleSessionId();
        [DllImport("wtsapi32.dll", ExactSpelling=true)]
        private static extern bool WTSEnumerateSessionsExW(IntPtr server,ref int level,int filter,out IntPtr rows,out int count);
        [DllImport("wtsapi32.dll", ExactSpelling=true)]
        private static extern bool WTSFreeMemoryExW(int type,IntPtr rows,int count);
        [DllImport("wtsapi32.dll", ExactSpelling=true)]
        private static extern bool WTSQuerySessionInformationW(IntPtr server,int session,int field,out IntPtr data,out int length);
        [DllImport("wtsapi32.dll")] private static extern void WTSFreeMemory(IntPtr data);
        [DllImport("wtsapi32.dll", ExactSpelling=true, SetLastError=true)]
        private static extern bool WTSConnectSessionW(int source,int target,IntPtr password,bool wait);
        [DllImport("wtsapi32.dll", ExactSpelling=true)]
        private static extern bool WTSDisconnectSession(IntPtr server,int session,bool wait);
        private static string Read(int id,int field) {
            IntPtr p; int n;
            if (!WTSQuerySessionInformationW(IntPtr.Zero,id,field,out p,out n)) return null;
            try {
                if (field==5 && n==0) return String.Empty;
                if (p==IntPtr.Zero || n<2) return null;
                if (field==8) return n>=4 ? Marshal.ReadInt32(p).ToString() : null;
                if (field==16) return Marshal.ReadInt16(p).ToString();
                // WTSClientInfo 的第一个字段为以空字符结尾的客户端计算机名。
                if (field==23) return Marshal.PtrToStringUni(p,Math.Min(n/2,21)).Split('\0')[0];
                // 64 位 WTSINFOEXW 的 Level 1 数据从偏移 8 开始。核对会话 ID、Active 和锁定标志。
                if (field==25) {
                    if (IntPtr.Size!=8 || n<20 || Marshal.ReadInt32(p)!=1 || Marshal.ReadInt32(p,8)!=id ||
                        Marshal.ReadInt32(p,12)!=0) return null;
                    return Marshal.ReadInt32(p,16).ToString();
                }
                return Marshal.PtrToStringUni(p);
            } finally { if (p!=IntPtr.Zero) WTSFreeMemory(p); }
        }
        private static bool Equal(string x,string y) { return String.Equals(x,y,StringComparison.OrdinalIgnoreCase); }
        private static bool Own(int id) {
            string domain=Read(id,7);
            using (WindowsIdentity identity=WindowsIdentity.GetCurrent()) {
                return Equal(domain,Environment.MachineName) && Equal(domain+@"\"+Read(id,5),identity.Name);
            }
        }
        private static bool Enhanced(string name) {
            return Regex.IsMatch(name ?? "",@"\A31C5CE94259D4006A9E4#[0-9]+\z",RegexOptions.IgnoreCase);
        }
        private static string CheckClient(int id,string client) {
            if (Read(id,16)!="2") return "RDP_PROTOCOL";
            string actual=Read(id,10);
            if (String.IsNullOrEmpty(actual)) actual=Read(id,23);
            if (String.IsNullOrEmpty(actual)) return "CLIENT_EMPTY";
            return Equal(actual,client) ? null : "CLIENT_MISMATCH";
        }
        // 仅允许无人登录的控制台，以及已核实来自本机的唯一增强登录页。
        // 空用户名本身不够。活动、断开、切换中的会话及枚举失败一律不允许重启。
        public static bool SignInOnly(string client,bool tracked) {
            IntPtr rows; int count,level=1;
            if (!WTSEnumerateSessionsExW(IntPtr.Zero,ref level,0,out rows,out count)) return false;
            bool console=false,remote=false;
            try {
                int size=Marshal.SizeOf(typeof(Station));
                for(int i=0;i<count;i++) {
                    Station s=(Station)Marshal.PtrToStructure(IntPtr.Add(rows,i*size),typeof(Station));
                    if (s.Id==0 || s.State==6) continue;
                    if (s.State!=1 || !String.IsNullOrEmpty(Marshal.PtrToStringUni(s.User)) ||
                        !String.IsNullOrEmpty(Marshal.PtrToStringUni(s.Domain))) return false;
                    string name=Marshal.PtrToStringUni(s.Name);
                    if (!console && Equal(name,"Console") && WTSGetActiveConsoleSessionId()==(uint)s.Id) console=true;
                    else if (!remote && tracked && Enhanced(name) && CheckClient(s.Id,client)==null) remote=true;
                    else return false;
                }
                return console || remote;
            } finally { WTSFreeMemoryExW(2,rows,count); }
        }
        // 断开增强会话后，原桌面常处于 WTSDisconnected，不再是当前控制台。
        private static bool Source(int id) {
            if (!Own(id)) return false;
            string state=Read(id,8);
            string name=Read(id,6);
            if (state=="4") return String.IsNullOrEmpty(name) || Equal(name,"Console") || Enhanced(name);
            return state=="0" && Equal(name,"Console") && WTSGetActiveConsoleSessionId()==(uint)id;
        }
        // 断开本人经普通 RDP（含 RemoteApp）占用的会话。scope 为 1 时另含本人已登录的旧增强连接，为 2 时再含无人登录的本机登录页。
        // 不注销，不结束应用。
        public static void Release(string client,int scope) {
            IntPtr rows; int count,level=1;
            if (!WTSEnumerateSessionsExW(IntPtr.Zero,ref level,0,out rows,out count)) return;
            try {
                int size=Marshal.SizeOf(typeof(Station));
                for(int i=0;i<count;i++) {
                    Station s=(Station)Marshal.PtrToStructure(IntPtr.Add(rows,i*size),typeof(Station));
                    if (s.Id<=0 || (s.State!=0 && s.State!=1)) continue;
                    string name=Marshal.PtrToStringUni(s.Name);
                    bool drop=Enhanced(name)
                        ? CheckClient(s.Id,client)==null && ((scope>0 && Own(s.Id)) || (scope>1 && String.IsNullOrEmpty(Marshal.PtrToStringUni(s.User))))
                        : !Equal(name,"Console") && Own(s.Id);
                    if (drop) WTSDisconnectSession(IntPtr.Zero,s.Id,true);
                }
            } finally { WTSFreeMemoryExW(2,rows,count); }
        }
        // 只连接本人桌面与已核对主机名的唯一 Hyper-V 登录会话。
        public static string Inspect(string client,int desktop,SecureString password) {
            if (String.IsNullOrEmpty(client) || desktop<=0 || !Own(desktop)) return "IDENTITY";
            IntPtr rows; int count,level=1;
            if (!WTSEnumerateSessionsExW(IntPtr.Zero,ref level,0,out rows,out count)) return "UNKNOWN";
            int target=-1; bool source=false; bool joined=false;
            try {
                int size=Marshal.SizeOf(typeof(Station));
                for(int i=0;i<count;i++) {
                    Station s=(Station)Marshal.PtrToStructure(IntPtr.Add(rows,i*size),typeof(Station));
                    if (s.Id<=0 || s.State==6) continue;
                    string name=Marshal.PtrToStringUni(s.Name);
                    if (s.Id==desktop && Source(desktop)) { source=true; continue; }
                    bool vacant=String.IsNullOrEmpty(Marshal.PtrToStringUni(s.User)) &&
                                String.IsNullOrEmpty(Marshal.PtrToStringUni(s.Domain));
                    if (s.State==1 && Equal(name,"Console") && vacant &&
                        WTSGetActiveConsoleSessionId()==(uint)s.Id) continue;
                    if (Enhanced(name)) {
                        // 正在初始化或切换的连接暂不具备接收桌面的条件，等下一轮重新枚举。
                        if (s.State==2 || s.State==7 || s.State==9) return "TRANSITION";
                        string problem=CheckClient(s.Id,client);
                        if (problem!=null) return problem;
                        if (s.Id==desktop && s.State==0 && Own(s.Id)) { joined=true; continue; }
                        if (s.State!=1 || !vacant || target!=-1 || s.Id==desktop) return "CONFLICT";
                        target=s.Id;
                    } else if (s.State==4 && s.Id!=desktop && Own(s.Id)) continue; // 本人已断开的 RemoteApp 会话不占用连接，其中的应用保留。
                    else if (s.State==0 || s.State==1 || s.State==4) return "CONFLICT";
                }
            } finally { WTSFreeMemoryExW(2,rows,count); } // WTSTypeSessionInfoLevel1
            if (joined && target<0) {
                string flag=Read(desktop,25);
                return flag=="1" ? "ENHANCED" : flag=="0" ? "LOCKED" : "LOCK_UNKNOWN";
            }
            if (!source) return "NOT_LOCAL";
            if (target<0) return "CONSOLE";
            if (password==null) return "PENDING";
            if (password.Length==0 || !Source(desktop) || Read(target,8)!="1" ||
                !Enhanced(Read(target,6)) || CheckClient(target,client)!=null || !String.IsNullOrEmpty(Read(target,5)))
                return "CONFLICT";
            IntPtr p=IntPtr.Zero;
            try {
                p=Marshal.SecureStringToGlobalAllocUnicode(password);
                if (WTSConnectSessionW(desktop,target,p,true)) return "REQUESTED";
                return "DENIED-"+Marshal.GetLastWin32Error().ToString();
            } finally { if(p!=IntPtr.Zero) Marshal.ZeroFreeGlobalAllocUnicode(p); }
        }
    }
}
'@ -ErrorAction Stop
        }
        # PowerShell Direct 不在用户的交互桌面。用本人已登录的令牌在指定 WTS 会话启动系统组件。
        function Restart-DesktopClipboard([int]$SessionId) {
            $limited=$false
            $taskName='ClaudeSetup5-Clipboard-'+[guid]::NewGuid().ToString('N')
            $registered=$false
            $status='CLIP_FAILED'
            try {
                $perUser=Get-ItemProperty -LiteralPath 'HKCU:\SOFTWARE\Policies\Microsoft\Windows NT\Terminal Services' -ErrorAction SilentlyContinue
                foreach ($rule in @($policy,$perUser,$listener)) {
                    if ($null -eq $rule) { continue }
                    if ($rule.fDisableClip -eq 1) { return 'CLIP_POLICY' }
                    if ($rule.fDisableCdm -eq 1 -or $null -ne $rule.CSClipLevel -or $null -ne $rule.SCClipLevel) { $limited=$true }
                }
                $exe=Join-Path ([Environment]::SystemDirectory) 'rdpclip.exe'
                if (![IO.File]::Exists($exe)) { return 'CLIP_MISSING' }
                function Get-DesktopClipboard {
                    Get-CimInstance Win32_Process -Filter "Name='rdpclip.exe' AND SessionId=$SessionId" -ErrorAction Stop
                }
                function Test-DesktopClipboard($Process) {
                    return ($Process.SessionId -eq $SessionId -and $Process.ExecutablePath -ieq $exe -and
                        (Invoke-CimMethod -InputObject $Process -MethodName GetOwnerSid -ErrorAction Stop).Sid -eq $identity.User.Value)
                }
                $old=@(Get-DesktopClipboard)
                foreach ($proc in $old) { if (!(Test-DesktopClipboard $proc)) { return 'CLIP_OWNER' } }
                # 注册成功后才停旧进程。无触发器，不保存密码，不启动 SYSTEM 任务。
                $scheduler=New-Object -ComObject Schedule.Service
                $scheduler.Connect()
                $folder=$scheduler.GetFolder('\')
                $def=$scheduler.NewTask(0)
                $def.Principal.UserId=$identity.User.Value
                $def.Principal.LogonType=3  # TASK_LOGON_INTERACTIVE_TOKEN
                $def.Principal.RunLevel=0
                $def.Settings.DisallowStartIfOnBatteries=$false
                $def.Settings.StopIfGoingOnBatteries=$false
                $def.Settings.ExecutionTimeLimit='PT0S'
                $action=$def.Actions.Create(0)
                $action.Path=$exe
                $task=$folder.RegisterTaskDefinition($taskName,$def,2,$identity.User.Value,$null,3,$null)
                $registered=$true
                if ([ClaudeSetup515.OwnConsole]::Inspect($Client,$SessionId,$null) -ne 'ENHANCED') { $status='CLIP_SESSION' }
                else {
                    foreach ($proc in $old) {
                        $handle=Get-Process -Id $proc.ProcessId -ErrorAction SilentlyContinue
                        if (!$handle) { continue }
                        # 持有原进程句柄并核对创建时间，避免误停复用相同 PID 的新进程。
                        [void]$handle.Handle
                        if ($handle.SessionId -ne $SessionId -or $handle.Path -ine $exe -or
                            [math]::Abs(($handle.StartTime-$proc.CreationDate).TotalMilliseconds) -gt 1) { throw 'Process changed' }
                        $handle.Kill()
                        if (!$handle.WaitForExit(1800)) { throw 'Still running' }
                    }
                    if (!@(Get-DesktopClipboard).Count) {
                        [void]$task.RunEx($null,4,$SessionId,$null) # TASK_RUN_USE_SESSION_ID
                    }
                    for ($i=0;$i -lt 24;$i++) {
                        Start-Sleep -Milliseconds 150
                        $alive=@(Get-DesktopClipboard)
                        if ($alive.Count -eq 1 -and (Test-DesktopClipboard $alive[0])) {
                            $status=if ($limited) { 'CLIP_LIMIT' } else { 'CLIP_OK' }
                            break
                        }
                    }
                }
            } catch { $status='CLIP_FAILED' }
            finally {
                if ($registered) {
                    try { $folder.DeleteTask($taskName,0) } catch { $status='CLIP_CLEANUP' }
                }
            }
            if ($status -in 'CLIP_OK','CLIP_LIMIT') {
                Start-Sleep -Milliseconds 400
                $again=@(Get-DesktopClipboard)
                if ($again.Count -ne 1 -or !(Test-DesktopClipboard $again[0]) -or $again[0].ProcessId -ne $alive[0].ProcessId) { return 'CLIP_FAILED' }
                if ([ClaudeSetup515.OwnConsole]::Inspect($Client,$SessionId,$null) -ne 'ENHANCED') { return 'CLIP_SESSION' }
            }
            return $status
        }
        function Test-EmptySignIn {
            $setup=Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\Setup'
            $image=Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Setup\State'
            if ($setup.OOBEInProgress -eq 1 -or $setup.SystemSetupInProgress -eq 1 -or
                $image.ImageState -ne 'IMAGE_STATE_COMPLETE' -or (Get-CimInstance Win32_ComputerSystem).UserName -or
                @(Get-CimInstance Win32_Process -Filter "Name='explorer.exe'").Count -or
                !@(Get-CimInstance Win32_Process -Filter "Name='LogonUI.exe'" | Where-Object { $_.SessionId -gt 0 }).Count) { return $false }
            return [ClaudeSetup515.OwnConsole]::SignInOnly($Client,$Tracked)
        }
        if ($Recovery -like 'Restart-*') {
            if ($interactive) { return $interactive }
            $os=Get-CimInstance Win32_OperatingSystem
            $priorBoot=[long]$Recovery.Substring(8)
            if (!$os.LastBootUpTime -or [math]::Abs($os.LastBootUpTime.ToUniversalTime().Ticks-$priorBoot) -gt [timespan]::FromSeconds(2).Ticks) { return 'CONFLICT' }
            $auto=Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon' -Name AutoAdminLogon,DefaultUserName,DefaultDomainName
            if ($auto.AutoAdminLogon -ne '1' -or $auto.DefaultUserName -ine $user -or
                $auto.DefaultDomainName -ine $pc.Name -or !(Test-EmptySignIn)) { return 'CONFLICT' }
            # 只请求正常重启，不强制关闭应用，不操作宿主机。
            $request=Invoke-CimMethod -InputObject $os -MethodName Win32Shutdown -Arguments @{Flags=[int]2;Reserved=[int]0}
            if ($null -ne $request.ReturnValue -and $request.ReturnValue -eq 0) { return 'REBOOTING' }
            return 'REBOOT_FAILED'
        }
        # 让慢启动的自动登录先完成，避免 VMConnect 过早占用登录界面。
        $limit=if ($WaitForLogin -or ($OwnDesktop -eq 0 -and !$AwaitDesktop)) { 90 } else { 50 }
        if ($Unlock) { $limit=20 }
        if ($WaitForLogin) { $until=[datetime]::UtcNow.AddSeconds(90) }
        $submitted=$false
        $unlockWait=0
        $released=0
        $state='WAIT'
        # 日常连接在来宾内部短轮询，不循环新建远程会话。开机及重启判据仍按原间隔执行。
        $quick=$Fast -and ($OwnDesktop -gt 0 -or $AwaitDesktop -or $Unlock)
        $clock=[Diagnostics.Stopwatch]::StartNew()
        $maxSeconds=if ($Unlock -eq 'Check') { 2 } elseif ($Unlock -eq 'Verify') { 10 } elseif ($Release) { 20 } else { $limit }
        for ($t=0;$t -lt $limit -or $quick;$t++) {
            if ($quick -and $t -gt 0 -and $clock.Elapsed.TotalSeconds -ge $maxSeconds) { break }
            if ($WaitForLogin -and [datetime]::UtcNow -ge $until) { break }
            $ids=@(Get-CimInstance Win32_Process -Filter "Name='explorer.exe'" | Where-Object {
                $_.SessionId -gt 0 -and (Invoke-CimMethod -InputObject $_ -MethodName GetOwnerSid).Sid -eq $identity.User.Value
            } | Select-Object -ExpandProperty SessionId -Unique)
            if ($ids.Count -gt 1) {
                # RemoteApp 会话内打开文件夹也会启动资源管理器。另有唯一的完整桌面时以该桌面为准。
                $rail=@(Get-Process -Name rdpshell -ErrorAction SilentlyContinue | Select-Object -ExpandProperty SessionId)
                $main=@($ids | Where-Object { $_ -notin $rail })
                if ($main.Count -eq 1) { $ids=$main }
            }
            if ($ids.Count -gt 1 -or ($OwnDesktop -gt 0 -and $ids.Count -eq 1 -and $ids[0] -ne $OwnDesktop)) { return 'CONFLICT' }
            if ($Unlock -and !$ids.Count) { return 'NO_DESKTOP' }
            # 快速通道只服务于已有桌面。没有桌面时尽早交回完整流程，由它处理登录与恢复。
            if ($Release -and $AwaitDesktop -and !$ids.Count -and $clock.Elapsed.TotalSeconds -ge 2) { return 'NO_DESKTOP' }
            if ($ids.Count -eq 1) {
                $id=[int]$ids[0]
                $state=[ClaudeSetup515.OwnConsole]::Inspect($Client,$id,$null)
                # 旧连接占用桌面，或增强连接在主机上没有对应窗口时自动断开，再重新枚举。最多 5 次，仍冲突才报告。
                if ($Release -and $released -lt 5 -and ($state -in 'CONFLICT','NOT_LOCAL' -or (!$Tracked -and $state -in 'PENDING','ENHANCED','LOCKED'))) {
                    $released++
                    $scope=if (!$Tracked) { 2 } elseif ($state -eq 'NOT_LOCAL') { 1 } else { 0 }
                    [ClaudeSetup515.OwnConsole]::Release($Client,$scope)
                    Start-Sleep -Milliseconds 400
                    continue
                }
                if ($state -eq 'ENHANCED') {
                    if ($Unlock -eq 'Clipboard') { return (Restart-DesktopClipboard $id) }
                    # 清风每个会话各有一个服务，却共用同一管道。回到完整桌面时只保留本桌面的服务。
                    if ($Fast) {
                        Get-Process -Name wind_input -IncludeUserName -ErrorAction SilentlyContinue |
                            Where-Object { $_.SessionId -notin 0,$id -and $_.UserName -ieq $identity.Name } | Stop-Process -Force -ErrorAction SilentlyContinue
                    }
                    if ($submitted) { return 'SWITCHED' }
                    return 'ENHANCED'
                }
                if ($state -in 'IDENTITY','CONFLICT','DENIED','UNKNOWN','CLIENT_MISMATCH') { return $state }
                # 会话切换和登录是两件事。这里只核对同一增强会话，绝不再次执行切换。
                if ($Unlock) {
                    if ($Unlock -eq 'Clipboard') { return 'CLIP_SESSION' }
                    # 提交后会话标志会短暂读不到，继续等下一轮，不当作其他会话。
                    if ($quick -and $state -in 'TRANSITION','LOCK_UNKNOWN','CLIENT_EMPTY','RDP_PROTOCOL') { Start-Sleep -Milliseconds 150; continue }
                    if ($state -ne 'LOCKED') { return 'CONFLICT' }
                    if ($Unlock -eq 'Verify') { Start-Sleep -Milliseconds 150; continue }
                    $ui=Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Authentication\LogonUI'
                    $sid=$identity.User.Value
                    if ($notice.dontdisplaylastusername -eq 1 -or $notice.scforceoption -eq 1 -or
                        ($ui.SelectedUserSID -and $ui.SelectedUserSID -ine $sid) -or
                        ($ui.LastLoggedOnUserSID -and $ui.LastLoggedOnUserSID -ine $sid) -or
                        ($ui.SelectedUserSID -ine $sid -and $ui.LastLoggedOnUserSID -ine $sid) -or
                        ($ui.LastLoggedOnProvider -and $ui.LastLoggedOnProvider -ine '{60B78E88-EAD8-445C-9CFD-0B87F74EA6CD}')) { return 'LOCKED' }
                    if (@(Get-CimInstance Win32_Process -Filter "Name='LogonUI.exe' AND SessionId=$id").Count -ne 1) {
                        if ($quick) { Start-Sleep -Milliseconds 120; continue }
                        return 'LOCKED'
                    }
                    # 仅在登录桌面预载的键位均兼容美式键位时，允许普通扫描码兼容。
                    $pre=Get-ItemProperty -LiteralPath 'Registry::HKEY_USERS\.DEFAULT\Keyboard Layout\Preload' -ErrorAction SilentlyContinue
                    $alt=Get-ItemProperty -LiteralPath 'Registry::HKEY_USERS\.DEFAULT\Keyboard Layout\Substitutes' -ErrorAction SilentlyContinue
                    $us=[bool]$pre.'1'
                    foreach ($prop in $pre.PSObject.Properties) {
                        if ($prop.Name -notmatch '^[1-9][0-9]*$') { continue }
                        $layout=[string]$prop.Value
                        if ($layout -and $alt.$layout) { $layout=[string]$alt.$layout }
                        if ($layout -notin '00000409','00000804') { $us=$false; break }
                    }
                    if ($us) { return "PASSWORD-$id-US" }
                    return "PASSWORD-$id"
                }
                if ($WaitForLogin) { Start-Sleep -Seconds 1; continue }
                if ($interactive) { return $interactive }
                if ($state -eq 'LOCKED') {
                    # 已是本机绑定用户的增强会话时，不为解锁先切回基本会话。
                    # WTS 切换可能先报告锁定，再变为解锁。短暂复核后才进入密码页检查。
                    if ($Fast -and $Tracked) {
                        if (!$submitted -or ++$unlockWait -ge 5) { return 'LOCKED' }
                        Start-Sleep -Milliseconds 150
                        continue
                    }
                    # 新建窗口也可能直接回到锁屏。仅在尚未提交密码时请求一次重连。
                    if (++$unlockWait -ge 8) {
                        if ($Tracked -and !$submitted) { return "RECONNECT-$id" }
                        return 'LOCKED'
                    }
                } else { $unlockWait=0 }
                # 冷启动时桌面可能晚于预检出现。锁定首次核实的 SID 所属会话，继续一次正常认证。
                if ($AwaitDesktop -and $OwnDesktop -eq 0 -and $state -in 'CONSOLE','PENDING') { $OwnDesktop=$id }
                if ($OwnDesktop -eq 0) {
                    if ($state -eq 'CONSOLE' -or ($state -eq 'PENDING' -and $Tracked)) { return "LOCAL-$id" }
                    if ($state -eq 'PENDING') { return 'CONFLICT' }
                } elseif ($state -eq 'PENDING' -and $Tracked -and !$submitted) {
                    # 由 Windows 用已绑定账户的实际密码验证本次请求，只尝试一次。
                    $state=[ClaudeSetup515.OwnConsole]::Inspect($Client,$id,$Account.Password)
                    # 二次核对时连接可能还在切换。这些状态均发生在调用 WTSConnectSessionW 之前。
                    if ($state -eq 'REQUESTED') { $submitted=$true }
                    elseif ($state -notin 'CONSOLE','TRANSITION','CLIENT_EMPTY','RDP_PROTOCOL','LOCKED') { return $state }
                }
            } elseif ($interactive -and !$WaitForLogin) { return $interactive }
            elseif ($Recovery -eq 'Probe' -and $t -ge 5 -and ($t % 5) -eq 0) {
                $boot=(Get-CimInstance Win32_OperatingSystem).LastBootUpTime
                if ($boot -and ([datetime]::UtcNow-$boot.ToUniversalTime()).TotalSeconds -ge 60 -and (Test-EmptySignIn)) {
                    return "SIGNED_OUT-$($boot.ToUniversalTime().Ticks)"
                }
            }
            if ($quick) { Start-Sleep -Milliseconds 150 }
            elseif ($Fast -and $ids.Count) { Start-Sleep -Milliseconds 300 }
            else { Start-Sleep -Seconds 1 }
        }
        if ($ids.Count -eq 0) { return 'NO_DESKTOP' }
        if ($state -in 'LOCKED','LOCK_UNKNOWN','CLIENT_EMPTY','RDP_PROTOCOL','TRANSITION') { return $state }
        if ($submitted) { return 'SWITCH_TIMEOUT' }
        if ($WaitForLogin -and $state -eq 'PENDING') { return 'LOGIN_TIMEOUT' }
        if ($state -eq 'CONSOLE') { return 'NO_TARGET' }
        if ($state -eq 'NOT_LOCAL') { return 'NOT_LOCAL' }
        return 'UNCONFIRMED'
    }
}
function Get-ClaudeEnhancedState([guid]$VmId) {
    try {
        $system=Get-CimInstance -Namespace 'root\virtualization\v2' -Query "SELECT Name,EnhancedSessionModeState FROM Msvm_ComputerSystem WHERE Name='$($VmId.ToString('D'))'" -ErrorAction Stop
        if ($null -ne $system.EnhancedSessionModeState) { return [int]$system.EnhancedSessionModeState }
    } catch { }
    return 0
}
# 只为受管 VM 创建缺失的显示配置。已保存的分辨率和设备选择原样保留。
function Initialize-ClaudeDisplay([guid]$VmId,[switch]$ShareClipboard) {
    if ($Guest -or $VmId -eq [guid]::Empty) { throw '无法确认主机显示配置目标。' }
    if (!('ClaudeSetup514.VmWindow' -as [type])) {
        Add-Type -Namespace ClaudeSetup514 -Name VmWindow -MemberDefinition @'
[DllImport("user32.dll")] public static extern IntPtr GetWindow(IntPtr window, uint relation);
[DllImport("user32.dll")] public static extern bool IsIconic(IntPtr window);
[DllImport("user32.dll")] public static extern bool ShowWindowAsync(IntPtr window, int command);
'@ -ErrorAction Stop
    }
    $dir=Join-Path $env:APPDATA 'Microsoft\Windows\Hyper-V\Client\1.0'
    New-PlainFolder $dir
    $path=Join-Path $dir ("vmconnect.rdp.$VmId.config")
    if ([IO.File]::Exists($path)) { return }
    $settings=[ordered]@{
        AudioCaptureRedirectionMode=$false; EnablePrinterRedirection=$false; FullScreen=$false
        SmartCardsRedirection=$false; RedirectedPnpDevices=''; ClipboardRedirection=[bool]$ShareClipboard
        DesktopSize='1366, 768'; VmServerName=$env:COMPUTERNAME; RedirectedUsbDevices=''
        SavedConfigExists=$true; UseAllMonitors=$false; AudioPlaybackRedirectionMode='AUDIO_MODE_REDIRECT'
        PrinterRedirection=$false; WebAuthnRedirection=$false; RedirectedDrives=''; VmName=$HvName; SaveButtonChecked=$true
    }
    $xml=[xml]'<configuration><Microsoft.Virtualization.Client.RdpOptions/></configuration>'
    foreach ($key in $settings.Keys) {
        $type=$settings[$key].GetType().FullName
        if ($key -eq 'DesktopSize') { $type='System.Drawing.Size' }
        if ($key -eq 'AudioPlaybackRedirectionMode') { $type='Microsoft.Virtualization.Client.RdpOptions+AudioPlaybackRedirectionType' }
        $node=$xml.DocumentElement.FirstChild.AppendChild($xml.CreateElement('setting'))
        $node.SetAttribute('name',$key)
        $node.SetAttribute('type',$type)
        $node.AppendChild($xml.CreateElement('value')).InnerText=[string]$settings[$key]
    }
    $stream=[IO.File]::Open($path,'CreateNew','Write','None')
    try { $xml.Save($stream) } finally { $stream.Dispose() }
}

# 兼容仍弹出显示配置的 VMConnect。仅对本次窗口所属、标题和控件均匹配的显示框点一次连接。
function Confirm-ClaudeDisplay($Process) {
    try {
        Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes -ErrorAction Stop
        # 部分版本把显示配置作为独立顶层窗口，GW_ENABLEDPOPUP 只会返回主窗口本身。
        $type=[Windows.Automation.AutomationElement]
        $filter=[Windows.Automation.PropertyCondition]::new($type::ProcessIdProperty,[int]$Process.Id)
        $title='^(?:连接到\s*|Connect to\s+)'+[regex]::Escape($HvName)+'\s*$'
        $popup=[ClaudeSetup514.VmWindow]::GetWindow($Process.MainWindowHandle,6)
        if ($popup -ne [IntPtr]::Zero -and $popup -ne $Process.MainWindowHandle) {
            $dialog=$type::FromHandle($popup)
        } else {
            $dialogs=@($type::RootElement.FindAll([Windows.Automation.TreeScope]::Children,$filter) | Where-Object {
                $_.Current.Name -match $title -and $_.Current.IsEnabled -and !$_.Current.IsOffscreen
            })
            if ($dialogs.Count -ne 1) { return $false }
            $dialog=$dialogs[0]
        }
        if ($dialog.Current.ProcessId -ne $Process.Id -or $dialog.Current.Name -notmatch $title) { return $false }
        $control=[Windows.Automation.ControlType]
        $display=$false
        $buttons=@()
        foreach ($item in $dialog.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition)) {
            $c=$item.Current
            if ($c.IsPassword -or ($c.ControlType -eq $control::Edit -and !$c.IsOffscreen)) { return $false }
            if ($c.ProcessId -ne $Process.Id -or $c.IsOffscreen) { continue }
            if ($c.ControlType -eq $control::Slider -or $c.Name -match '^(显示配置|Display configuration)$') { $display=$true }
            if ($c.ControlType -eq $control::Button -and $c.IsEnabled -and
                $c.Name -match '^\s*[&_]?(?:连接|Connect)\s*(?:[（(][&_]?[A-Z][)）])?\s*$') { $buttons+=$item }
        }
        if (!$display -or $buttons.Count -ne 1 -or $Process.HasExited -or $dialog.Current.ProcessId -ne $Process.Id -or
            $dialog.Current.Name -notmatch $title -or $buttons[0].Current.ProcessId -ne $Process.Id) { return $false }
        $buttons[0].GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
        Write-Info '[增强会话] 已自动确认 VMConnect 显示配置。'
        return $true
    } catch { return $false }
}
function Request-ClaudeEnhancedView($Process,[switch]$Basic) {
    # 仅在明确识别本次 VMConnect 的开关状态时切换，不操作登录按钮或设备共享提示。
    try {
        Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes -ErrorAction Stop
        $root=[Windows.Automation.AutomationElement]::FromHandle($Process.MainWindowHandle)
        if (!$root -or $root.Current.ProcessId -ne $Process.Id) { return $false }
        $type=[Windows.Automation.AutomationElement]
        $filter=[Windows.Automation.PropertyCondition]::new($type::ControlTypeProperty,[Windows.Automation.ControlType]::ToolBar)
        $bars=$root.FindAll([Windows.Automation.TreeScope]::Descendants,$filter)
        $buttons=@()
        foreach ($bar in $bars) {
            foreach ($el in $bar.FindAll([Windows.Automation.TreeScope]::Children,[Windows.Automation.Condition]::TrueCondition)) {
                if ($el.Current.ProcessId -eq $Process.Id -and $el.Current.IsEnabled -and
                    $el.Current.Name -match '^(使用)?增强(型)?会话(模式)?(\(&?[A-Z]\))?$|^(Use )?Enhanced (session|session mode)$') { $buttons+=$el }
            }
        }
        if ($buttons.Count -ne 1) { return $false }
        $toggle=$null
        if (!$buttons[0].TryGetCurrentPattern([Windows.Automation.TogglePattern]::Pattern,[ref]$toggle)) { return $false }
        $state=$toggle.Current.ToggleState
        if ($state -eq [Windows.Automation.ToggleState]::Indeterminate) { return $false }
        $wanted=if ($Basic) { [Windows.Automation.ToggleState]::Off } else { [Windows.Automation.ToggleState]::On }
        if ($state -ne $wanted) { $toggle.Toggle() }
        return $true
    } catch { return $false }
}
# 只在 WTS 仍报告本人增强桌面锁定时使用。认证和密码页核对均经 PowerShell Direct。
function Unlock-ClaudeEnhancedDesktop([guid]$VmId,$Record,[int]$Desktop,$Window,[hashtable]$Channel) {
    try {
        if ($Guest -or !$Record.Ready -or !$Window -or $Window.Path -ine "$env:windir\System32\vmconnect.exe") { return 'WINDOW' }
        if (!('ClaudeSetup521.LogonView' -as [type])) {
            Add-Type -ReferencedAssemblies System.Drawing -TypeDefinition @'
using System;
using System.Drawing;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;
using System.Security;
using System.Text;
using System.Threading;
namespace ClaudeSetup521 {
    public sealed class LogonView {
        [StructLayout(LayoutKind.Sequential)] struct Rect { public int L,T,R,B; }
        [StructLayout(LayoutKind.Sequential)] struct Input { public int Size,Tick; }
        delegate bool Visit(IntPtr window,IntPtr data);
        [DllImport("user32.dll")] static extern bool EnumChildWindows(IntPtr window,Visit visit,IntPtr data);
        [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr wnd,out int pid);
        [DllImport("user32.dll")] static extern bool IsChild(IntPtr parent,IntPtr wnd);
        [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr wnd);
        [DllImport("user32.dll")] static extern bool IsWindowEnabled(IntPtr wnd);
        [DllImport("user32.dll")] static extern bool IsIconic(IntPtr wnd);
        [DllImport("user32.dll")] static extern bool GetLastInputInfo(ref Input info);
        [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
        [DllImport("user32.dll")] static extern short GetKeyState(int key);
        [DllImport("user32.dll")] static extern short GetAsyncKeyState(int key);
        [DllImport("user32.dll")] static extern bool GetCursorPos(out Point pt);
        [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr wnd,out Rect box);
        [DllImport("user32.dll")] static extern IntPtr WindowFromPoint(Point pt);
        [DllImport("user32.dll")] static extern bool PrintWindow(IntPtr wnd,IntPtr dc,uint flags);
        [DllImport("gdi32.dll")] static extern bool SetViewportOrgEx(IntPtr dc,int x,int y,IntPtr prior);
        [DllImport("user32.dll")] static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);
        [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern int GetClassName(IntPtr wnd,StringBuilder name,int count);
        [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern IntPtr SendMessageTimeout(IntPtr wnd,uint msg,IntPtr key,IntPtr bits,uint flags,uint timeout,out IntPtr result);

        readonly IntPtr root;
        readonly int pid;
        IntPtr input;
        int tick,width;
        byte[] blank,expected;
        int sample;
        Point cursor;
        // 供调用方判断能否重来。CHAR 为不支持的字符，TYPE 为尚未回车，ENTER 为已经提交。
        public string Stage="";
        public LogonView(IntPtr window,int process) {
            root=window; pid=process;
            int count=0;
            EnumChildWindows(root,delegate(IntPtr h,IntPtr unused) {
                if (IsInput(h)) { input=h; count++; }
                return true;
            },IntPtr.Zero);
            if (count!=1) throw new InvalidOperationException();
            Input last=new Input(); last.Size=Marshal.SizeOf(typeof(Input));
            if (!GetLastInputInfo(ref last)) throw new InvalidOperationException();
            tick=last.Tick;
            Pressed(); // 清除启动前的按键记录。
            GetCursorPos(out cursor);
            Check();
        }
        static bool Pressed() {
            bool hit=false;
            for (int k=1;k<255;k++) if ((GetAsyncKeyState(k)&0x8001)!=0) hit=true;
            return hit;
        }
        bool IsInput(IntPtr h) {
            int owner;
            StringBuilder name=new StringBuilder(64);
            return GetWindowThreadProcessId(h,out owner)!=0 && owner==pid && IsChild(root,h) &&
                IsWindowVisible(h) && IsWindowEnabled(h) && GetClassName(h,name,64)>0 && name.ToString()=="IHWindowClass";
        }
        void Check(bool release=false) {
            int owner;
            if (GetWindowThreadProcessId(root,out owner)==0 || owner!=pid || !IsInput(input))
                throw new InvalidOperationException();
            // 只允许在同一个输入窗口补发抬键，防止中断时 Ctrl 或 Shift 保持按下。
            if (release) return;
            if (!IsWindowEnabled(root) || IsIconic(root) || (GetKeyState(20)&1)!=0 ||
                GetAsyncKeyState(16)<0 || GetAsyncKeyState(17)<0 || GetAsyncKeyState(18)<0 ||
                GetAsyncKeyState(91)<0 || GetAsyncKeyState(92)<0) throw new InvalidOperationException();
            // 不要求焦点在 VMConnect。窗口在前台时发现手动操作则停止，避免与用户输入交错。
            // 单纯移动鼠标不影响密码框，不再因此中断。
            Input last=new Input(); last.Size=Marshal.SizeOf(typeof(Input));
            if (!GetLastInputInfo(ref last)) throw new InvalidOperationException();
            if (last.Tick==tick) return;
            Point at;
            bool moved=GetCursorPos(out at) && at!=cursor;
            bool key=Pressed();
            if ((key || !moved) && GetForegroundWindow()==root) throw new InvalidOperationException();
            cursor=at;
            tick=last.Tick;
        }
        // 只发普通按键扫描码。部分 VMConnect 会把 Alt 数字组合原样写进密码框。
        void Key(int vk,int scan,bool up) {
            Check(up);
            IntPtr result;
            uint bits=1u | (uint)scan<<16 | (up?0xc0000000u:0u);
            if (SendMessageTimeout(input,up?0x101u:0x100u,new IntPtr(vk),
                new IntPtr((long)bits),0x23,1500,out result)==IntPtr.Zero) throw new InvalidOperationException();
        }
        void Tap(int vk,int scan) {
            Key(vk,scan,false);
            Key(vk,scan,true);
        }
        void ClearField(int length) {
            // 旧版的探测序列最多留下 6 组四位数字。只向本次输入控件发退格，不依赖 Ctrl+A。
            for (int n=Math.Max(24,length+2);n>0;n--) Tap(8,14);
        }
        const string plain="1234567890-=qwertyuiop[]asdfghjkl;'\u0060\\zxcvbnm,./ ";
        const string upper="!@#$%^&*()_+QWERTYUIOP{}ASDFGHJKL:\"~|ZXCVBNM<>? ";
        static readonly int[] scans={2,3,4,5,6,7,8,9,10,11,12,13,16,17,18,19,20,21,22,23,24,25,26,27,
            30,31,32,33,34,35,36,37,38,39,40,41,43,44,45,46,47,48,49,50,51,52,53,57};
        static readonly int[] symbols={189,187,219,221,186,222,192,220,188,190,191,32};
        void StandardChar(char c) {
            int pos=plain.IndexOf(c);
            bool shift=pos<0;
            if (shift) pos=upper.IndexOf(c);
            if (pos<0 || (GetKeyState(20)&1)!=0) throw new NotSupportedException();
            int i="-=[];'\u0060\\,./ ".IndexOf(plain[pos]);
            int vk=i<0?(int)Char.ToUpperInvariant(plain[pos]):symbols[i];
            if (shift) Key(16,42,false);
            try { Tap(vk,scans[pos]); } finally { if (shift) Key(16,42,true); }
        }
        // 只在内存中比较目标登录区。被其他窗口遮挡时向 VMConnect 自身请求绘制。
        bool Owned(int x,int y) {
            IntPtr h=WindowFromPoint(new Point(x,y));
            return h==root || IsChild(root,h);
        }
        byte[] Frame(int delay) {
            Thread.Sleep(delay);
            Check();
            IntPtr old=SetThreadDpiAwarenessContext(new IntPtr(-4));
            try {
                Rect r;
                if (!GetWindowRect(root,out r) || r.R-r.L<480 || r.B-r.T<360) throw new InvalidOperationException();
                int w=Math.Min(400,(r.R-r.L)/2), h=Math.Min(320,(r.B-r.T)/2);
                int x=(r.L+r.R)/2-w, y=(r.T+r.B)/2-35;
                if (width!=0 && width!=w) throw new InvalidOperationException();
                width=w;
                using(Bitmap b=new Bitmap(w,h,PixelFormat.Format32bppRgb)) {
                    using(Graphics g=Graphics.FromImage(b)) {
                        if (Owned(x,y) && Owned(x+w-1,y) && Owned(x,y+h-1) && Owned(x+w-1,y+h-1) && Owned(x+w/2,y+h/2))
                            g.CopyFromScreen(x,y,0,0,b.Size);
                        else {
                            IntPtr dc=g.GetHdc();
                            try {
                                if (!SetViewportOrgEx(dc,r.L-x,r.T-y,IntPtr.Zero) || !PrintWindow(root,dc,2))
                                    throw new InvalidOperationException();
                            } finally { g.ReleaseHdc(dc); }
                        }
                    }
                    BitmapData data=b.LockBits(new Rectangle(0,0,w,h),ImageLockMode.ReadOnly,b.PixelFormat);
                    try {
                        byte[] pixels=new byte[w*h*4];
                        Marshal.Copy(data.Scan0,pixels,0,pixels.Length);
                        return pixels;
                    } finally { b.UnlockBits(data); }
                }
            } finally { if (old!=IntPtr.Zero) SetThreadDpiAwarenessContext(old); }
        }
        static bool Same(byte[] a,byte[] b) {
            if (a.Length!=b.Length) return false;
            int count=0;
            for (int i=1;i<a.Length;i+=4) if (Math.Abs(a[i]-b[i])>60 && ++count>100) return false;
            return true;
        }
        byte[] Changed(byte[] baseline) {
            byte[] now=Frame(85);
            for (int i=0;i<4 && Same(baseline,now);i++) now=Frame(55);
            return now;
        }
        // 对比两组不同宽度的非敏感字符，在相同位置出现同样的遮蔽点后才允许继续。
        void Probe(bool reference,byte[] before,out byte[] first,out byte[] more) {
            int typed=0;
            first=null; more=null;
            try {
                int limit=reference?6:Math.Max(6,sample);
                while (typed<limit) {
                    if (reference) Tap(73,23); else Tap(87,17);
                    typed++;
                    if (typed==2) first=Changed(before);
                    if (typed==6) more=Changed(first);
                    if (!reference && typed==sample)
                        expected=typed==2?first:typed==6?more:Frame(115);
                }
            } finally { while (typed-- > 0) Tap(8,14); }
        }
        bool Match(byte[] a,byte[] b,byte[] c,byte[] d) {
            if (a.Length!=b.Length || b.Length!=c.Length || c.Length!=d.Length) return false;
            int changed=0,same=0,left=width,right=0,top=320,bottom=0;
            for (int i=1;i<a.Length;i+=4) {
                int x=b[i]-a[i],y=d[i]-c[i];
                if (Math.Abs(x)<=55 && Math.Abs(y)<=55) continue;
                changed++;
                if (x*y<=0 || Math.Abs(x)<=40 || Math.Abs(y)<=40) continue;
                same++;
                int col=i/4%width,row=i/4/width;
                left=Math.Min(left,col); right=Math.Max(right,col);
                top=Math.Min(top,row); bottom=Math.Max(bottom,row);
            }
            return same>=24 && changed<=2400 && same*10>=changed*7 && right-left>=16 && right-left<=180 && bottom-top<=60;
        }
        bool SameInput(byte[] a,byte[] b) {
            if (a==null || b==null || a.Length!=b.Length) return false;
            // 允许细窄的光标闪烁，但不能把缺失的一个遮蔽点当成正常变化。
            int left=width,right=-1,count=0;
            for (int i=1;i<a.Length;i+=4) {
                if (Math.Abs(a[i]-b[i])<=60) continue;
                int x=(i/4)%width;
                left=Math.Min(left,x); right=Math.Max(right,x);
                if (++count>12 && right-left>=3) return false;
            }
            return true;
        }
        bool Restored(byte[] old) {
            for (int i=0;i<12;i++) if (SameInput(old,Frame(i==0?75:55))) return true;
            return false;
        }
        public bool Masked(bool compatible,int length,bool wake) {
            if (!compatible || length<1 || length>256) return false;
            // 重试时先用空格收起锁屏画面或密码错误提示。落在密码框里的空格随后一并清除。
            if (wake) { Tap(32,57); Thread.Sleep(300); }
            // 只对照短密码的遮蔽形状，长密码核对前六位，避免输入框横向滚动。
            sample=length<=12?length:6;
            // 等登录区动画稳定后再探测。窗口切换期间不发送字符。
            byte[] before=Frame(0),a,b,c,d;
            for (int i=0;i<16;i++) {
                byte[] next=Frame(65);
                if (Same(before,next)) { before=next; break; }
                if (i==15) return false;
                before=next;
            }
            // 仅在 WTS 和 LogonUI 已核实的目标内清除上次遗留的内容，再取空框基准。
            ClearField(length);
            before=Frame(120);
            Probe(true,before,out a,out b);
            if (!Restored(before)) return false;
            Probe(false,before,out c,out d);
            if (!Restored(before) || !Match(a,b,c,d) || expected==null) return false;
            blank=before;
            return true;
        }
        public bool Submit(SecureString password) {
            if (blank==null || password==null || password.Length==0 || password.Length>256) return false;
            byte[] before=blank; blank=null;
            if (!SameInput(before,Frame(0)) && !Restored(before)) return false;
            Check();
            IntPtr p=Marshal.SecureStringToGlobalAllocUnicode(password);
            try {
                for (int i=0;i<password.Length;i++) {
                    int c=Marshal.ReadInt16(p,2*i);
                    if (c<32 || c>126) { Stage="CHAR"; return false; }
                }
                Stage="TYPE";
                for (int i=0;i<password.Length;i++) {
                    char c=(char)Marshal.ReadInt16(p,2*i);
                    StandardChar(c);
                    // 仅比较屏幕上已经验证的遮蔽图案。无回显或回显异常就停止，不回车重试。
                    if (i+1==sample && !Restored(expected)) return false;
                    Thread.Sleep(12);
                }
                if (password.Length>sample) Thread.Sleep(75);
                Stage="ENTER";
                Tap(13,28);
                return true;
            } finally {
                Marshal.ZeroFreeGlobalAllocUnicode(p);
                // 未按回车就停止时清掉已输入的部分。
                if (Stage=="TYPE") { try { ClearField(password.Length); } catch (InvalidOperationException) {} }
            }
        }
    }
}
'@ -ErrorAction Stop
        }
        # 按回车前的失败不算登录尝试，重新核对后再来。已按回车的最多补交一次，避免触发账户锁定。
        $busy='LOCKED','TRANSITION','LOCK_UNKNOWN','CLIENT_EMPTY','RDP_PROTOCOL'
        $sent=0
        $last=4
        for ($try=1;$try -le $last;$try++) {
            if ($try -gt 1) {
                Write-Info "[增强会话] 登录页或输入状态有变化，正在重新核对（$try / $last）。"
                Start-Sleep -Milliseconds 300
                $Window.Refresh()
            }
            $check=Invoke-ClaudeEnhancedStep -VmId $VmId -Record $Record -Desktop $Desktop -Window $Window -Unlock Check -Channel $Channel
            if ($check -in $busy -and $try -lt $last) { continue }
            if ($check -notmatch '^PASSWORD-([1-9][0-9]{0,8})(-US)?$') { return $check }
            $Desktop=[int]$Matches[1]
            $compatible=($Matches[2] -eq '-US')
            if (!$compatible) { Write-Note '未确认来宾使用中英文常用键位，已停止兼容输入。'; return 'NO_INPUT' }
            $view=$null
            $masked=$false
            try {
                $view=[ClaudeSetup521.LogonView]::new($Window.MainWindowHandle,$Window.Id)
                $masked=$view.Masked($compatible,$Record.Credential.Password.Length,($try -gt 1))
            } catch { $masked=$false }
            # Windows 可能在核对期间自行解锁。即使画面不匹配，也先复核 WTS，避免误报锁定。
            $again=Invoke-ClaudeEnhancedStep -VmId $VmId -Record $Record -Desktop $Desktop -Window $Window -Unlock Check -Channel $Channel
            if ($again -ne $check) {
                if ($again -in $busy -and $try -lt $last) { continue }
                if ($again -like 'PASSWORD-*') { return 'CONFLICT' }
                return $again
            }
            if (!$masked) { continue }
            if ($Window.HasExited) { return 'WINDOW' }
            try { [void]$view.Submit($Record.Credential.Password) } catch { }
            if ($view.Stage -eq 'CHAR') { Write-Note '密码含不支持的字符，未发送密码。'; return 'NO_INPUT' }
            if ($view.Stage -ne 'ENTER') { continue }
            $sent++
            Write-Info "[增强会话] 已向核实的登录页提交（第 $sent 次），正在确认解锁。"
            $result=Invoke-ClaudeEnhancedStep -VmId $VmId -Record $Record -Desktop $Desktop -Window $Window -Unlock Verify -Channel $Channel
            if ($result -notin $busy -or $sent -ge 2) { return $result }
        }
        Write-Note "多次核对后仍未完成密码输入（已提交 $sent 次）。请确认大写锁定已关闭，连接期间不要在窗口内按键。"
        if (!$sent) { return 'NO_INPUT' }
        return 'LOCKED'
    } catch {
        Write-Note '登录窗口、修饰键或输入状态变化，已停止输入。请确认大写锁定已关闭。'
        return 'LOCKED'
    }
}
function Invoke-ClaudeEnhancedStep([guid]$VmId,$Record,[int]$Desktop=0,[bool]$EnableGuest=$false,$Window,[switch]$WaitForLogin,[switch]$AwaitDesktop,[switch]$EnsureView,[string]$Recovery,[string]$Unlock,[hashtable]$Channel,[switch]$Release) {
    $target=Get-Win11LogonTarget $VmId $Record
    if ($Recovery -and (!$Record.Ready -or $Record.AdminAnswer -or $Desktop -or $AwaitDesktop -or $WaitForLogin)) { return 'IDENTITY' }
    if ($Unlock -and (!$Window -or !$Record.Ready -or $Record.AdminAnswer -or $EnsureView -or $Recovery)) { return 'IDENTITY' }
    if ($target.State -ne 'Running' -or !$Record.Credential -or $Record.ImageSetup -or !$Record.Credential.Password.Length) { return 'IDENTITY' }
    if (!$Record.Linked -and ($Record.Credential.UserName -notin 'ClaudeDesk\ClaudeAdmin','.\ClaudeAdmin' -or $Record.Credential.Password.Length -lt 20)) { return 'IDENTITY' }
    if ($Desktop -gt 0 -or $Window -or $AwaitDesktop -or $WaitForLogin) {
        $confirmed=Get-ClaudeConsole $target
        for ($n=0;!$confirmed -and $n -lt 10;$n++) { Start-Sleep -Milliseconds 100; $confirmed=Get-ClaudeConsole $target } # 刚打开的窗口标题可能短暂为空。
        if (!$Window -or !$confirmed -or $confirmed.Id -ne $Window.Id -or $confirmed.StartTime -ne $Window.StartTime) { return 'WINDOW' }
        if (@(Get-Process -Name vmconnect -ErrorAction Stop | Where-Object { $_.Id -ne $Window.Id -and (!$_.MainWindowTitle -or $_.MainWindowTitle -like "*$HvName*") }).Count) { return 'CONFLICT' }
    }
    $job=$null
    try {
        $fast=($null -ne $Channel)
        $arguments=@($Record.Credential,$env:COMPUTERNAME,$VmId,$Desktop,$EnableGuest,[bool]$Window,[bool]$WaitForLogin,[bool]$AwaitDesktop,$Recovery,$Unlock,$fast,[bool]$Release)
        # 仅限本次 5 → 7 / 21，复用 PowerShell Direct 及已编译的 WTS 类。重启前后不复用。
        if ($fast -and $Recovery -notlike 'Restart-*') {
            if ($Channel.VmId -ne $VmId) { return 'IDENTITY' }
            if (!$Channel.Session) { $Channel.Session=New-PSSession -VMId $VmId -Credential $Record.Credential -ErrorAction Stop }
            $job=Invoke-Command -Session $Channel.Session -AsJob -ErrorAction Stop -ScriptBlock (Get-ClaudeEnhancedGuestCommand) -ArgumentList $arguments
        } else {
            $job=Invoke-Command -VMId $VmId -Credential $Record.Credential -AsJob -ErrorAction Stop -ScriptBlock (Get-ClaudeEnhancedGuestCommand) -ArgumentList $arguments
        }
        $displayDone=$false
        $limit=if ($WaitForLogin -or (!$Desktop -and !$AwaitDesktop)) { [datetime]::UtcNow.AddSeconds(120) } else { [datetime]::UtcNow.AddSeconds(75) }
        do {
            # 重启已在发送前核实窗口。来宾关机会令 VMConnect 暂时消失，等重新启动后再识别。
            if ($Window -and $Recovery -notlike 'Restart-*') {
                $p=Get-ClaudeConsole $target
                if (!$p -and $Recovery -like 'After-*') { return 'DIRECT_STARTING' }
                for ($n=0;!$p -and $n -lt 10;$n++) { Start-Sleep -Milliseconds 100; $p=Get-ClaudeConsole $target }
                if (!$p -or $p.Id -ne $Window.Id -or $p.StartTime -ne $Window.StartTime) { return 'WINDOW' }
                if (!$Unlock -and !$displayDone -and $Recovery -notlike 'After-*') { $displayDone=Confirm-ClaudeDisplay $p }
                # 基本会话已有窗口时，增强按钮可能比主窗口晚就绪。明确切换成功后不再点击。
                if ($EnsureView -and ($Desktop -gt 0 -or $AwaitDesktop) -and (Request-ClaudeEnhancedView $p)) {
                    $EnsureView=$false
                }
            }
            if ($fast) { $done=$job.Finished.WaitOne(180) }
            else { $done=Wait-Job -Job $job -Timeout 2 -ErrorAction Stop }
            if ($done) { break }
        } while ([datetime]::UtcNow -lt $limit)
        if (!$done) { return 'DIRECT_TIMEOUT' }
        if ($job.State -eq 'Completed') {
            $result=@(Receive-Job -Job $job -ErrorAction Stop)
            if ($Unlock -and $result.Count -eq 1) {
                if ($Unlock -eq 'Clipboard' -and [string]$result[0] -cmatch '\ACLIP_(?:OK|LIMIT|POLICY|SESSION|MISSING|OWNER|FAILED|CLEANUP)\z') { return [string]$result[0] }
                if ($Unlock -eq 'Check' -and [string]$result[0] -cmatch '\APASSWORD-([1-9][0-9]{0,8})(?:-US)?\z' -and
                    (!$Desktop -or $Desktop -eq [int]$Matches[1])) { return [string]$result[0] }
                if ($result[0] -eq 'SWITCHED' -or $result[0] -match '^(?:RECONNECT|LOCAL)-') { return 'CONFLICT' }
            }
            if ($result.Count -eq 1 -and $Recovery) {
                if ($Recovery -eq 'Probe' -and [string]$result[0] -cmatch '\ASIGNED_OUT-[0-9]{18}\z') { return [string]$result[0] }
                if ($Recovery -like 'Restart-*' -and $result[0] -cin 'REBOOTING','REBOOT_FAILED') { return [string]$result[0] }
                if ($Recovery -like 'After-*' -and $result[0] -ceq 'BOOT_PENDING') { return 'BOOT_PENDING' }
            }
            if ($result.Count -eq 1 -and [string]$result[0] -ceq 'SWITCHED' -and $Window -and ($Desktop -gt 0 -or $AwaitDesktop)) {
                Write-Info '[增强会话] 连接 ENHANCED，Windows 已接受绑定凭据，已确认桌面解锁。'
                return 'ENHANCED'
            }
            if ($result.Count -eq 1 -and [string]$result[0] -match '\A((?:LOCAL|RECONNECT)-[1-9][0-9]{0,8}|ENHANCED|IDENTITY|EDITION|POLICY|INTERACTIVE_(?:GPO|LISTENER|NOTICE)|LOGIN_TIMEOUT|SERVICE|CONFLICT|LOCKED|LOCK_UNKNOWN|CLIENT_EMPTY|CLIENT_MISMATCH|RDP_PROTOCOL|TRANSITION|SWITCH_TIMEOUT|UNKNOWN|DENIED(?:-[0-9]{1,10})?|UNCONFIRMED|NOT_LOCAL|NO_DESKTOP|NO_TARGET)\z') {
                $phase=if ($WaitForLogin) { '登录复核' } elseif ($AwaitDesktop -or $Desktop -gt 0) { '连接' } else { '预检' }
                Write-Info "[增强会话] $phase $($result[0])"
                return [string]$result[0]
            }
            return 'DIRECT_RESULT'
        }
        $failure=(@($job.JobStateInfo.Reason.Message) + @($job.ChildJobs | ForEach-Object { $_.JobStateInfo.Reason.Message; $_.Error.Exception.Message })) -join ' '
    } catch { $failure=$_.Exception.Message }
    finally { if ($job) { Remove-Job -Job $job -Force -ErrorAction SilentlyContinue } }
    # 仅输出固定的诊断码，不回显来宾异常文本、用户名或密码。
    if ($failure -match '0x80070775|locked out|[账帐]户.*锁定|[账帐]号.*锁定') { return 'DIRECT_LOCKOUT' }
    if ($failure -match '0x8007052e|0x80070056|invalid credentials?|credentials? (?:is|are) invalid|logon failure|password (?:is )?incorrect|用户名或密码|密码(?:不正确|错误|有误)|登录失败|凭据.*(?:拒绝|无效|不正确)') { return 'DIRECT_AUTH' }
    # 只将明确的启动或通道未就绪归为可恢复状态。认证失败、未知错误、已发起的桌面切换均不重试。
    if (!$Desktop -and !$AwaitDesktop -and !$WaitForLogin -and
        $failure -match 'remote session (?:may|might) have ended|远程会话可能已结束|Hyper-V socket target process has ended|Hyper-V 套接字目标进程已结束|virtual machine is not in a valid state|虚拟机未处于有效状态') { return 'DIRECT_STARTING' }
    return 'DIRECT'
}
function Show-ClaudeEnhancedResult([string]$Result) {
    if ($Result -match '^DENIED-([0-9]+)$') {
        $code=[int]$Matches[1]
        Write-Note "Windows 未接受已绑定账户的增强连接请求（$code）。$([ComponentModel.Win32Exception]::new($code).Message)"
        if ($code -in 86,1326,1909) { throw '登录失败或账户锁定，已停止本次凭据使用。如果来宾已改密，请用 5 → 19 → 2 更新绑定。' }
        return
    }
    switch ($Result) {
        'ENHANCED' { Write-Ok '已核实本机 Hyper-V 增强会话中的当前账户桌面。'; return }
        'EDITION' { Write-Note '来宾版本不支持当前增强连接方式。保留原有控制台自动登录。'; return }
        'POLICY' { Write-Note '来宾策略禁止远程桌面连接，请联系管理员核对策略。'; return }
        'INTERACTIVE_GPO' { Write-Note '来宾组策略要求每次远程连接输入密码（fPromptForPassword），已保留该策略。'; return }
        'INTERACTIVE_LISTENER' { Write-Note 'Hyper-V 增强会话侦听器要求输入密码（fPromptForPassword），未更改该设置。'; return }
        'INTERACTIVE_NOTICE' { Write-Note '来宾配置了登录通知，需要在窗口中确认。'; return }
        'CLIENT_EMPTY' { Write-Note 'Windows 未返回增强会话的客户端名，无法确认来自本机。'; return }
        'CLIENT_MISMATCH' { Write-Note '增强会话来自其他客户端，未切换桌面。'; return }
        'RDP_PROTOCOL' { Write-Note '未确认目标连接使用 RDP 协议，未切换桌面。'; return }
        'TRANSITION' { Write-Note '增强会话尚在切换，未确认客户端就绪。'; return }
        'LOCK_UNKNOWN' { Write-Note 'Windows 未返回可核实的增强桌面锁定状态。'; return }
        'SWITCH_TIMEOUT' { Write-Note 'Windows 已接受桌面连接请求，但未在时限内确认解锁，未重复提交密码。'; return }
        'DIRECT_TIMEOUT' { Write-Note 'PowerShell Direct 等待来宾返回连接状态超时。'; return }
        'DIRECT_STARTING' { Write-Note '来宾 PowerShell Direct 通道尚未就绪，请检查 vmicvmsession 服务。'; return }
        # 结束本次流程，防止后续共享与代理连接再次使用已遭拒绝的凭据。
        'DIRECT_AUTH' { throw 'PowerShell Direct 身份验证未通过。若来宾已改密，请用 5 → 19 → 2 更新绑定。' }
        'DIRECT_LOCKOUT' { throw '来宾报告账户锁定，已停止自动登录，请等账户解锁。' }
        'DIRECT_RESULT' { Write-Note '来宾未返回唯一有效的增强会话状态。'; return }
        'LOGIN_TIMEOUT' { Write-Note '等待登录超时，请在 VMConnect 中用已绑定账户登录后重试。'; return }
        'SERVICE' { Write-Note '来宾缺少增强会话所需的服务，或服务已禁用。可用 5 → 5 核对主机设置。'; return }
        'LOCKED' { Write-Note '已有桌面处于锁定状态，请在来宾中解锁。'; return }
        'WINDOW' { Write-Note '无法确认本次 VMConnect 窗口，已停止自动连接。'; return }
        'CONFLICT' { Write-Note '检测到其他会话或已有登录窗口，未切换任何桌面。请只保留当前虚拟机的一个连接。'; return }
        'IDENTITY' { Write-Note '来宾身份与安装记录不符，未自动连接。'; return }
        'DIRECT' { Write-Note 'PowerShell Direct 未完成来宾身份或会话检查，无法确认自动登录。' }
        'DENIED' { Write-Note 'Windows 未接受当前桌面的增强连接请求。' }
        'NO_DESKTOP' { Write-Note '未找到已绑定账户的桌面，请用 5 → 19 检查来宾自动登录。'; return }
        'NO_TARGET' { Write-Note '未检测到本次增强会话登录连接，请在 VMConnect 核对显示设置及增强会话状态。'; return }
        'NOT_LOCAL' { Write-Note '已绑定账户的桌面正在其他连接中使用，未切换。'; return }
        default { Write-Note '未核实增强会话已经进入桌面。' }
    }
    Write-Info '请检查 VMConnect「查看 → 增强会话」。如仍需登录，请使用来宾本地账户。5 → 18 可查看登录与共享账户，个人登录密码不显示。'
}
function Close-ClaudeEnhancedChannel($Channel) {
    if ($Channel -and $Channel.Session) {
        Remove-PSSession -Session $Channel.Session -ErrorAction SilentlyContinue
        $Channel.Session=$null
    }
}
function Open-ClaudeEnhancedDesktop([guid]$VmId,$Record,[switch]$ExistingOnly,[switch]$ForCowork,[switch]$Unattended,[switch]$NoRecovery,[switch]$OpenClaude,[hashtable]$Keep) {
    # Keep 由调用方提供并负责关闭，供登录后继续使用同一通道。
    [void]$PSBoundParameters.Remove('Keep')
    $channel=if ($Keep) { $Keep } elseif ($Unattended -and !$ExistingOnly -and !$ForCowork) { @{VmId=$VmId;Session=$null} }
    try { return (Connect-ClaudeEnhancedDesktop @PSBoundParameters -Channel $channel) }
    finally { if (!$Keep) { Close-ClaudeEnhancedChannel $channel } }
}
# 5 → 7 / 21 只保留一个连接。关闭本机指向这台虚拟机的其他 VMConnect 和本工具的 RemoteApp 客户端。
# 只结束主机上的连接窗口，来宾会话与其中的应用继续运行。
function Close-ClaudeOtherClient([guid]$VmId,$Keep) {
    $mine=[Diagnostics.Process]::GetCurrentProcess().SessionId
    $exe="$env:windir\System32\vmconnect.exe"
    $title='(?<![A-Za-z0-9_-])'+[regex]::Escape($HvName)+'(?![A-Za-z0-9_-])'
    $rdp='\\ClaudeSetup5\\RemoteApp\\ClaudeDesk-'+$VmId.ToString('N')+'-[0-9A-F]{12}\.rdp'
    $old=@(Get-Process -Name vmconnect -ErrorAction SilentlyContinue | Where-Object {
        $_.SessionId -eq $mine -and $_.Id -ne $Keep.Id -and $_.Path -ieq $exe -and $_.MainWindowTitle -match $title
    })
    $old+=@(Get-CimInstance Win32_Process -Filter "Name='mstsc.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.SessionId -eq $mine -and $_.CommandLine -match $rdp } |
        ForEach-Object { Get-Process -Id $_.ProcessId -ErrorAction SilentlyContinue } | Where-Object ProcessName -eq 'mstsc')
    foreach ($p in $old) {
        try {
            # RemoteApp 的主窗口就是 Claude，发送关闭消息会关掉应用窗口，因此直接结束客户端。
            if ($p.ProcessName -eq 'vmconnect' -and $p.CloseMainWindow() -and $p.WaitForExit(1500)) { continue }
            $p.Kill()
            [void]$p.WaitForExit(2000)
        } catch { if (!$p.HasExited) { Write-Note "未能关闭旧连接窗口（PID $($p.Id)）。" } }
    }
    if ($old.Count) { Write-Info "[增强会话] 已自动断开 $($old.Count) 个旧连接窗口，来宾中的应用保持运行。" }
}
function Connect-ClaudeEnhancedDesktop([guid]$VmId,$Record,[switch]$ExistingOnly,[switch]$ForCowork,[switch]$Unattended,[switch]$NoRecovery,[hashtable]$Channel,[switch]$OpenClaude,[switch]$Again) {
    if (![Environment]::UserInteractive -or [Diagnostics.Process]::GetCurrentProcess().SessionId -eq 0) {
        Write-Info '后台会话没有可显示的桌面。请在主机交互窗口使用 5 → 7。'
        return
    }
    $v=Get-Win11LogonTarget $VmId $Record
    if ($v.State -ne 'Running') { throw '虚拟机尚未运行。' }
    $result='UNCONFIRMED'
    $trackedWindow=$null
    try { $trackedWindow=Get-ClaudeConsole $v -Resume }
    catch { if (!$Unattended) { throw } } # 有多个旧窗口时由下一行统一关闭后重连。
    if ($Unattended) { Close-ClaudeOtherClient $VmId $trackedWindow }
    $newWindow=!$trackedWindow
    $policyChanged=$false
    $desktop=0
    $reconnect=$false
    $mode=0
    $fastDone=$false
    $clock=[Diagnostics.Stopwatch]::StartNew()
    try {
        $policyChanged=!(Get-VMHost -ErrorAction Stop).EnableEnhancedSessionMode
        if (!$ExistingOnly) { Enable-Win11EnhancedHost }
        Write-Info '等待 Windows 桌面及 Hyper-V 增强会话服务就绪。'
        $end=[datetime]::UtcNow.AddSeconds(120)
        for ($i=0;$i -lt 15 -and $v.Uptime.TotalSeconds -lt 25 -and [datetime]::UtcNow -lt $end;$i++) {
            if ($Unattended -and (Get-ClaudeEnhancedState $VmId) -eq 2) { break }
            Start-Sleep -Seconds 2
            $v=Get-Win11LogonTarget $VmId $Record
            if ($v.State -ne 'Running') { throw '来宾已停止运行。' }
        }
        $mode=Get-ClaudeEnhancedState $VmId
        if ($policyChanged -or !$mode) {
            for ($i=0; $i -lt 30 -and ($mode -in 0,3) -and [datetime]::UtcNow -lt $end; $i++) {
                if ($mode -eq 3 -and $i -ge 5) { break }
                Start-Sleep -Seconds 1
                $mode=Get-ClaudeEnhancedState $VmId
            }
        }
        if ($ExistingOnly) {
            # 等来宾启动已配置的服务，不在日常连接时更改主机策略或打开来宾远程桌面。
            for ($i=0; $i -lt 20 -and $mode -in 0,6 -and $v.Uptime.TotalSeconds -lt 45; $i++) {
                Start-Sleep -Seconds 1
                $mode=Get-ClaudeEnhancedState $VmId
            }
            if ($mode -ne 2) {
                if ($ForCowork) { return $false }
                Write-Info '当前增强会话不可用，沿用基本会话。'
                Open-Win11ImageConsole $v -Linked
                return
            }
        }
        if ($mode -eq 3) { throw 'Hyper-V 禁止此虚拟机使用增强会话。' }
        if ($Unattended -and $mode -notin 2,6) { throw '无法确认主机增强会话状态，未提交凭据。' }
        $recovery=if ($Unattended -and !$ExistingOnly -and !$ForCowork -and !$NoRecovery) { 'Probe' } else { '' }
        # 快速通道。虚拟机已运行一段时间时先开窗口，窗口协商与来宾检查同时进行，一次来宾调用完成查找桌面、断开旧连接和登录。
        # 冷启动仍等自动登录完成后再开窗口，避免过早占用登录界面。
        if ($Unattended -and $mode -eq 2 -and $v.Uptime.TotalSeconds -ge 120) {
            try {
                Initialize-ClaudeDisplay $VmId
                Open-ClaudeConsole $v -AutoDesktop
            } catch { Write-Note "窗口尚未就绪，稍后重试。$($_.Exception.Message)" }
            $trackedWindow=Get-ClaudeConsole $v
            $newWindow=!$trackedWindow
            if ($trackedWindow) {
                $result=Invoke-ClaudeEnhancedStep -VmId $VmId -Record $Record -Window $trackedWindow -AwaitDesktop -EnsureView -Channel $Channel -Release
                # 只有连接状态未确认时改走完整流程，最多再提交一次凭据。认证失败、拒绝和切换超时不重试。
                $fastDone=($result -notin 'NO_DESKTOP','NO_TARGET','NOT_LOCAL','WINDOW','CONFLICT','TRANSITION','UNCONFIRMED','CLIENT_EMPTY','RDP_PROTOCOL','LOCK_UNKNOWN','UNKNOWN','DIRECT','DIRECT_STARTING','DIRECT_TIMEOUT','DIRECT_RESULT')
                if (!$fastDone) {
                    Write-Info '[增强会话] 快速连接未完成，改用完整检查。'
                    $trackedWindow=Get-ClaudeConsole $v
                    $newWindow=!$trackedWindow
                }
            }
        }
        $maxAttempts=8
        for ($attempt=1;!$fastDone -and $attempt -le $maxAttempts;$attempt++) {
            $result=Invoke-ClaudeEnhancedStep -VmId $VmId -Record $Record -EnableGuest:($mode -eq 6) -Window $trackedWindow -Recovery $recovery -Channel $Channel -Release:$Unattended
            if ($recovery -eq 'Probe' -and $result -cmatch '\ASIGNED_OUT-([0-9]{18})\z') {
                $stamp=$Matches[1]
                Close-ClaudeEnhancedChannel $Channel
                $v=Get-Win11LogonTarget $VmId $Record
                if ($v.State -ne 'Running' -or !$Record.Ready -or $Record.ImageSetup -or $Record.AdminAnswer) { throw '账户或虚拟机状态已改变，未恢复自动登录。' }
                Write-Info '[增强会话] 确认来宾停在登录页且无人登录，正在使用已绑定账户恢复开机自动登录。'
                # 仅复用现有的 LSA 自动登录配置和回读，不处理安装应答文件、登录通知或账户密码。
                $status=Test-Win11Desktop $VmId $Record.Credential -ConfigureOnly -Linked:([bool]$Record.Linked)
                Assert-Win11LogonResult $status
                if ($status -ne 'LOGON_CONFIGURED') { throw '未核实自动登录配置，未重启来宾。' }
                Write-Info '[增强会话] 再次核对空闲状态，准备正常重启来宾一次。'
                $reply=Invoke-ClaudeEnhancedStep -VmId $VmId -Record $Record -Window $trackedWindow -Recovery "Restart-$stamp"
                if ($reply -eq 'REBOOT_FAILED') { throw 'Windows 未接受正常重启请求，不强制重启。' }
                if ($reply -notin 'REBOOTING','DIRECT_STARTING','DIRECT_TIMEOUT','DIRECT') {
                    Show-ClaudeEnhancedResult $reply
                    return $false
                }
                # 重启可能令 Direct 提前断开。只等待新的启动时间，绝不重发重启请求。
                $recovery="After-$stamp"
                $attempt=0
                $maxAttempts=18
                $end=[datetime]::UtcNow.AddMinutes(3)
                $result='DIRECT_STARTING'
                Write-Info '[增强会话] 等待来宾重新启动并自动登录。'
            }
            if (!$Unattended -or $result -notin 'DIRECT_STARTING','BOOT_PENDING' -or $attempt -eq $maxAttempts -or [datetime]::UtcNow -ge $end) { break }
            Close-ClaudeEnhancedChannel $Channel
            if ($result -eq 'BOOT_PENDING') { Write-Info '[增强会话] 尚未确认来宾重启完成，继续等待。' }
            else { Write-Info '[增强会话] Windows 登录服务尚在启动，等待 PowerShell Direct。' }
            if ($recovery -like 'After-*') {
                Start-Sleep -Seconds 10
                $v=Get-Win11LogonTarget $VmId $Record
                if ($v.State -ne 'Running') { throw '来宾未运行，不重复启动。' }
                $trackedWindow=Get-ClaudeConsole $v -Resume
                $newWindow=!$trackedWindow
            } else { Start-Sleep -Seconds ([Math]::Min(10,2*$attempt)) }
            $mode=Get-ClaudeEnhancedState $VmId
            for ($poll=0; $recovery -like 'After-*' -and $mode -eq 0 -and $poll -lt 10 -and [datetime]::UtcNow -lt $end; $poll++) {
                Start-Sleep -Seconds 2
                $mode=Get-ClaudeEnhancedState $VmId
            }
            if ($mode -notin 2,6) { throw '重试前未能核实增强会话状态。' }
        }
        if ($result -eq 'BOOT_PENDING') { throw '未检测到 Windows 重新启动，已停止等待，不重复请求重启。' }
        if ($result -match '^(LOCAL|RECONNECT)-([1-9][0-9]*)$') {
            $reconnect=($Matches[1] -eq 'RECONNECT')
            $desktop=[int]$Matches[2]
            $result='UNCONFIRMED'
        }
        if ($desktop -gt 0 -or $result -eq 'NO_DESKTOP' -or $result -like 'INTERACTIVE_*') {
            # 冷启动期间服务可能在预检后才就绪。重新读取状态，不能继续使用预检之前的值。
            if ($Unattended) { $mode=Get-ClaudeEnhancedState $VmId }
            for ($i=0;$i -lt 60 -and $mode -in 0,6;$i++) {
                Start-Sleep -Seconds 1
                $mode=Get-ClaudeEnhancedState $VmId
            }
            if ($Unattended -and $mode -ne 2) { throw '增强会话未就绪，已停止自动连接。' }
        }
    } catch {
        Write-Note "增强会话准备未完成。$($_.Exception.Message)"
        if ($Unattended) { return $false }
    }
    $v=Get-Win11LogonTarget $VmId $Record
    if ($v.State -ne 'Running') { throw '虚拟机运行状态已改变，取消连接。' }
    if ($result -eq 'ENHANCED' -or $reconnect) {
        $current=Get-ClaudeConsole $v
        if ($newWindow -or !$current -or $current.Id -ne $trackedWindow.Id -or $current.StartTime -ne $trackedWindow.StartTime) { $result='WINDOW' }
    }
    if ($result -in 'WINDOW','CONFLICT','CLIENT_MISMATCH','CLIENT_EMPTY','RDP_PROTOCOL','LOCK_UNKNOWN','IDENTITY','DIRECT_AUTH','DIRECT_LOCKOUT' -or
        ($Unattended -and !$desktop -and $result -notin 'ENHANCED','NO_DESKTOP','LOCKED' -and $result -notlike 'INTERACTIVE_*')) {
        Show-ClaudeEnhancedResult $result
        if ($ForCowork -or $Unattended) { return $false }
        return
    }
    if ($ForCowork -and $result -eq 'POLICY') { throw '来宾策略禁止远程桌面连接（fDenyTSConnections），未启动虚拟机 Cowork 测试。' }
    $manual=($result -like 'INTERACTIVE_*' -or $result -eq 'LOCKED')
    $late=($result -eq 'NO_DESKTOP')
    $direct=($mode -eq 2 -and ($desktop -gt 0 -or $late))
    if ($mode -eq 2) {
        try { Initialize-ClaudeDisplay $VmId }
        catch { Write-Note '无法预设此虚拟机的显示选项，将尝试识别 VMConnect 显示配置窗口。' }
    }
    # 先让显示配置可见。即使来宾预检提前结束，也要处理本次窗口的连接框。
    Open-ClaudeConsole $v -AutoDesktop
    $lockedHere=($Unattended -and $result -eq 'LOCKED' -and $trackedWindow -and $mode -eq 2)
    if ($mode -eq 2 -and $result -ne 'ENHANCED' -and !$lockedHere) {
        for ($i=0;$i -lt 12;$i++) {
            $p=Get-ClaudeConsole $v
            if ($p -and (Confirm-ClaudeDisplay $p)) { break }
            if ($p -and ($direct -or $manual) -and ($Unattended -or $i -ge 2)) { break }
            Start-Sleep -Milliseconds 250
        }
    }
    $p=$trackedWindow
    while (($direct -or $manual) -and $mode -eq 2 -and !$lockedHere) {
        if ($reconnect) {
            # 仅对本次唯一、已核实的锁定窗口切换一次连接，不注销账户或关闭应用。
            $p=Get-ClaudeConsole $v
            if (!$p -or $p.Id -ne $trackedWindow.Id -or $p.StartTime -ne $trackedWindow.StartTime) { Show-ClaudeEnhancedResult 'WINDOW'; return }
            if (Request-ClaudeEnhancedView $p -Basic) {
                Write-Info '[增强会话] 绑定账户的桌面已锁定，正在重新连接同一窗口。'
                $ready=Invoke-ClaudeEnhancedStep -VmId $VmId -Record $Record -Window $p
                if ($ready -ne "LOCAL-$desktop") {
                    $manual=$true
                    $result=if ($ready -in 'ENHANCED',"RECONNECT-$desktop") { 'LOCKED' }
                        elseif ($ready -match '^(LOCAL|RECONNECT)-') { 'CONFLICT' } else { $ready }
                }
            } else { $manual=$true; $result='LOCKED' }
        }
        $toggleKnown=$false
        for ($i=0;$i -lt 6;$i++) {
            $p=Get-ClaudeConsole $v
            if ($p -and (Request-ClaudeEnhancedView $p)) { $toggleKnown=$true; break }
            if ($p -and $Unattended) { break } # 其余重试与来宾 WTS 检查并行。
            Start-Sleep -Milliseconds 400
        }
        if (!$p) { Show-ClaudeEnhancedResult 'WINDOW'; return }
        if (!$toggleKnown) { Write-Info '正在核验 VMConnect 的实际会话状态。' }
        if ($newWindow -or ($p.Id -eq $trackedWindow.Id -and $p.StartTime -eq $trackedWindow.StartTime)) {
            if (!$manual) {
                if ($late) { Write-Info '[增强会话] 等待绑定账户的开机桌面，出现后自动连接。' }
                else { Write-Info '[增强会话] 正在核对本机连接和绑定账户的桌面。' }
                $result=Invoke-ClaudeEnhancedStep -VmId $VmId -Record $Record -Desktop $desktop -Window $p -AwaitDesktop:$late -EnsureView:($Unattended -and !$toggleKnown) -Channel $Channel
                if ($result -match '^RECONNECT-([1-9][0-9]*)$') {
                    if ($desktop -and $desktop -ne [int]$Matches[1]) { $result='CONFLICT' }
                    elseif ($reconnect) { $result='LOCKED' }
                    else {
                        $desktop=[int]$Matches[1]
                        $trackedWindow=$p
                        $newWindow=$false
                        $late=$false
                        $reconnect=$true
                        continue
                    }
                }
            }
        } else { $result='WINDOW' }
        break
    }
    if ($Unattended -and !$ExistingOnly -and !$ForCowork -and $result -eq 'LOCKED' -and $p -and $mode -eq 2) {
        $result=Unlock-ClaudeEnhancedDesktop $VmId $Record $desktop $p -Channel $Channel
        if ($result -eq 'NO_INPUT') {
            if (!$Again) {
                # 尚未提交过密码。关闭本窗口后重连一次，改由 WTSConnectSession 提交凭据，不依赖模拟按键。
                Write-Info '[增强会话] 无法在登录页输入，正在换用系统接口重新连接。'
                Close-ClaudeOtherClient $VmId
                return (Connect-ClaudeEnhancedDesktop $VmId $Record -Unattended -NoRecovery -Channel $Channel -OpenClaude:$OpenClaude -Again)
            }
            $result='LOCKED'
        }
    }
    if ((!$Unattended -or $OpenClaude) -and $p -and $mode -eq 2 -and ($result -like 'INTERACTIVE_*' -or $result -in 'LOCKED','NO_DESKTOP')) {
        Show-ClaudeEnhancedResult $result
        Write-Info '[增强会话] 等待窗口登录，最多 90 秒。确认解锁后自动继续。'
        $result=Invoke-ClaudeEnhancedStep -VmId $VmId -Record $Record -Window $p -WaitForLogin -Channel $Channel
    }
    if ($result -eq 'ENHANCED') {
        $verified=Get-Win11LogonTarget $VmId $Record
        $final=Get-ClaudeConsole $verified
        if ($verified.State -ne 'Running' -or !$p -or !$final -or $final.Id -ne $p.Id -or $final.StartTime -ne $p.StartTime) {
            $result='WINDOW'
        }
    }
    Show-ClaudeEnhancedResult $result
    if ($Unattended -and $result -eq 'ENHANCED') { Write-Ok ("桌面已可使用，本次连接用时 {0:N1} 秒。" -f $clock.Elapsed.TotalSeconds) }
    if ($OpenClaude -and $result -eq 'ENHANCED') {
        # 沿用刚核验的 PowerShell Direct 会话。旧部署只同步去掉主机密码的脚本，不复制安装包或测试工具。
        if (!$Channel.Session) { throw '增强会话的控制通道已断开，请重新打开快捷方式。' }
        try { Assert-GuestScript $Channel.Session }
        catch {
            Install-GuestTools $Channel.Session $null -ScriptOnly
            Assert-GuestScript $Channel.Session
        }
        # Claude 只允许一个实例。单窗口用过后它可能留在 RemoteApp 会话，需先结束，本桌面才能打开。
        $ended=Invoke-Command -Session $Channel.Session -ErrorAction Stop -ScriptBlock {
            $desk=@(Get-Process -Name explorer -ErrorAction SilentlyContinue | Where-Object SessionId -gt 0 | Select-Object -ExpandProperty SessionId -Unique)
            if ($desk.Count -ne 1) { return 0 }
            $me=[Security.Principal.WindowsIdentity]::GetCurrent().Name
            $apps=@(Get-Process -Name Claude -IncludeUserName -ErrorAction SilentlyContinue | Where-Object {
                $_.UserName -ieq $me -and $_.SessionId -gt 0 -and $_.SessionId -ne $desk[0] -and
                $_.Path -match '\AC:\\Program Files\\WindowsApps\\Claude_[0-9.]+_(x64|arm64|x86|neutral)__pzs8sxrjxfjjc\\(app\\)?claude\.exe\z' })
            $apps | Stop-Process -Force -ErrorAction SilentlyContinue
            $apps | Wait-Process -Timeout 5 -ErrorAction SilentlyContinue
            $apps.Count
        }
        if ($ended) { Write-Info '已结束单窗口会话中的 Claude，正在当前桌面重新打开。' }
        Invoke-Command -Session $Channel.Session -ScriptBlock (Get-Command Invoke-GuestDriveTask).ScriptBlock -ArgumentList 'GuestFocus',$env:COMPUTERNAME -ErrorAction Stop
        Write-Ok '已确认来宾 Claude Desktop 窗口在前台并已最大化。'
    }
    if ($ForCowork -or $Unattended) { return ($result -eq 'ENHANCED') }
}
function Enable-ClaudeEnhanced {
    if (!(Get-VMHost).EnableEnhancedSessionMode) {
        if ((Read-Host '主机增强会话策略。1 启用 / 0 保持原状') -ceq '1') { Set-VMHost -EnableEnhancedSessionMode $true }
    }
    Write-Info ("增强会话策略 {0}。请在 Hyper-V 设置的用户部分勾选使用增强会话，并确认来宾系统支持。" -f (Get-VMHost).EnableEnhancedSessionMode)
    Write-Info 'VMConnect 可选剪贴板与分辨率，建议不重定向任何驱动器。'
}
function Get-ClaudeConsole($VM,[switch]$Resume) {
    # 重启管理脚本后，只复用当前用户在本机为这台虚拟机打开的唯一 VMConnect。
    if ($Resume -and !(Get-ClaudeConsole $VM)) {
        $exe="$env:windir\System32\vmconnect.exe"
        $session=[Diagnostics.Process]::GetCurrentProcess().SessionId
        $found=@(Get-Process -Name vmconnect -ErrorAction SilentlyContinue | Where-Object {
            $_.SessionId -eq $session -and $_.Path -ieq $exe -and $_.MainWindowTitle -like "*$HvName*"
        })
        if (!$found.Count) { return }
        if ($found.Count -ne 1) { throw '有多个同名 VMConnect 窗口，无法唯一确认连接。' }
        $proc=$found[0]
        $row=Get-CimInstance Win32_Process -Filter "ProcessId=$($proc.Id)" -ErrorAction Stop
        # Hyper-V 管理器可能传入本机名和 -G/-C。命令行含 VM ID 时必须精确匹配。
        $local='(?:localhost|'+[regex]::Escape([Environment]::MachineName)+')'
        $name='"?'+[regex]::Escape($HvName)+'"?'
        $byId='-G\s+"?'+[regex]::Escape($VM.Id.ToString('D'))+'"?(?:\s+-C\s+"?[0-9]+"?)?'
        $pattern='^"?'+[regex]::Escape($exe)+'"?\s+"?'+$local+'"?\s+(?:'+$name+'|(?:'+$name+'\s+)?'+$byId+')\s*$'
        if (!$row -or $row.CommandLine -notmatch $pattern -or
            (Invoke-CimMethod -InputObject $row -MethodName GetOwnerSid).Sid -ne [Security.Principal.WindowsIdentity]::GetCurrent().User.Value) {
            return
        }
        $script:ConsoleRef=@{Id=$proc.Id;Started=$proc.StartTime;VmId=$VM.Id}
    }
    $ref = $script:ConsoleRef
    if (!$ref -or $ref.VmId -ne $VM.Id) { return }
    $p = Get-Process -Id $ref.Id -ErrorAction SilentlyContinue
    if ($p -and $p.ProcessName -eq 'vmconnect' -and $p.StartTime -eq $ref.Started -and
        $p.SessionId -eq [Diagnostics.Process]::GetCurrentProcess().SessionId -and
        $p.MainWindowTitle -like "*$HvName*") { return $p }
}
function Open-ClaudeConsole($VM,[switch]$Edit,[switch]$AutoDesktop) {
    if (![Environment]::UserInteractive -or [Diagnostics.Process]::GetCurrentProcess().SessionId -eq 0) {
        throw '请直接在主机交互桌面运行菜单 5，远程命令行无法接收键鼠。'
    }
    $exe = "$env:windir\System32\vmconnect.exe"
    if (![IO.File]::Exists($exe)) { throw '缺少 VMConnect，请在 Windows 功能中安装 Hyper-V 图形管理工具。' }
    $p = Get-ClaudeConsole $VM
    if (!$p -or $Edit) {
        $options = @('localhost',$HvName)
        if ($Edit) { $options += '/edit' }
        $p = Start-Process -FilePath $exe -ArgumentList $options -PassThru -ErrorAction Stop
        $started = $p.StartTime
        for ($i=0; $i -lt 100; $i++) {
            $p.Refresh()
            if ($p.HasExited) { throw '连接进程已退出。请检查已有 VMConnect 窗口，或关闭旧连接后重试。' }
            if ($p.MainWindowHandle -ne [IntPtr]::Zero) { break }
            Start-Sleep -Milliseconds 100
        }
        if ($p.MainWindowHandle -eq [IntPtr]::Zero) { throw '连接窗口未就绪，请核对主机弹窗与 Hyper-V 管理工具。' }
        $script:ConsoleRef = @{Id=$p.Id;Started=$started;VmId=$VM.Id}
    }
    Show-ClaudeConsoleWindow $p
    if ($AutoDesktop) { return }
    Write-Info '单击来宾画面获取键鼠。Ctrl+Alt+End 发送安全组合键，Ctrl+Alt+← 释放输入。'
    Write-Info 'Windows 安装语言页卡住时，保持窗口打开并在主机选 5 → 15。已安装桌面连接异常再选 5 → 23。'
}
function Show-ClaudeConsoleWindow($p) {
    # 仅请求激活本次进程，不模拟全局按键或鼠标点击。
    if (('ClaudeSetup514.VmWindow' -as [type]) -and [ClaudeSetup514.VmWindow]::IsIconic($p.MainWindowHandle)) {
        [void][ClaudeSetup514.VmWindow]::ShowWindowAsync($p.MainWindowHandle,9)
    }
    $shell = $null
    try {
        $shell = New-Object -ComObject WScript.Shell
        if (!$shell.AppActivate([int]$p.Id)) { Write-Note '请在任务栏选中虚拟机连接窗口。' }
    } catch { Write-Note '请手动切换到 VMConnect 窗口。' }
    finally { if ($shell) { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($shell) } }
}
function Assert-SetupBootTarget($VM,[guid]$ExpectedId,$ExpectedIso) {
    if ($VM.Id -ne $ExpectedId -or $VM.State -ne 'Off' -or $VM.DynamicMemoryEnabled -or
        (Get-VMProcessor -VM $VM).ExposeVirtualizationExtensions) { throw '安装启动需要原实例关机、固定内存且未启用嵌套。' }
    $dvd=@(Get-VMDvdDrive -VM $VM -ErrorAction Stop)
    if ($dvd.Count -ne 1 -or !$dvd[0].Path) { throw '请在菜单 5 → 16 选择安装 ISO。' }
    if ($ExpectedIso -and ($dvd[0].Path -ine $ExpectedIso.Path -or
        (Get-EntryIdentity $dvd[0].Path $false) -cne $ExpectedIso.Token)) { throw '启动前 ISO 发生变化。' }
}
function Enable-Win11EnhancedHost {
    if (!(Get-VMHost -ErrorAction Stop).EnableEnhancedSessionMode) {
        Write-Info '正在启用 Hyper-V 主机增强会话许可。'
        Set-VMHost -EnableEnhancedSessionMode $true -ErrorAction Stop
        if (!(Get-VMHost -ErrorAction Stop).EnableEnhancedSessionMode) { throw '主机未允许增强会话。' }
    }
}
function Show-Win11ImageAccountHelp {
    Write-Info '自动识别会临时使用 Hyper-V 来宾服务接口，在虚拟机桌面放置一次性绑定入口。'
    Write-Info '在 5 → 19 选 1 时，请在来宾桌面打开本次入口，按提示选择密码方式。'
    Write-Info '已有密码只需输入一次。集成服务不可用时可在主机选 5 → 19 → 2 手动绑定。'
}
function Open-Win11ImageConsole($VM,[switch]$Linked) {
    if ($Linked) { Write-Info '已绑定来宾本地管理员，优先显示开机自动登录的控制台桌面。' }
    else { Write-Info '镜像账户尚未绑定。若 1 → 1 已结束，请用 5 → 19 绑定后再部署。' }
    if (![Environment]::UserInteractive -or [Diagnostics.Process]::GetCurrentProcess().SessionId -eq 0) {
        Write-Info '请在主机交互桌面使用 5 → 7 查看进度。'
        return
    }
    try {
        $now=Get-ManagedVM -SkipMedia
        if ($now.Id -ne $VM.Id -or $now.State -ne 'Running') { throw '虚拟机身份或状态已改变。' }
        $newWindow=!(Get-ClaudeConsole $now)
        Open-ClaudeConsole $now -AutoDesktop
        # 基本会话直接显示控制台。只切换本次新开的窗口，保留已有连接和主机全局策略。
        if ($newWindow) {
            for ($i=0;$i -lt 6;$i++) {
                $window=Get-ClaudeConsole $now
                if ($window -and (Request-ClaudeEnhancedView $window -Basic)) { return }
                Start-Sleep -Milliseconds 400
            }
        }
        Write-Info '如果出现增强会话登录框，请在 VMConnect 的“查看”菜单取消勾选“增强会话”。'
    } catch {
        Write-Note "连接窗口未就绪。$($_.Exception.Message) 请用主机 5 → 7 重新连接。"
    }
}
function Start-ClaudeVM([switch]$SetupBoot,[guid]$ExpectedId=[guid]::Empty,$ExpectedIso,[Alias('AutoConnect')][switch]$Enhanced,[switch]$Deploy,[switch]$SkipResources,[switch]$OpenClaude,[switch]$RemoteApp) {
    if ($RemoteApp) { $Enhanced=$true; $OpenClaude=$true }  # 复用受管启动校验，连接窗口之前返回。
    $v = Get-ManagedVM
    Assert-BootSecurity $v
    $vmId=[guid]$v.Id
    $channel=$null
    if ($RemoteApp -and $PSBoundParameters.ContainsKey('ExpectedId') -and $ExpectedId -ne $vmId) { throw '原虚拟机已更换，请重新发布 RemoteApp。' }
    $record=$null
    try {
        if (!$SetupBoot) { $record=Get-Win11Record $vmId }
        if ($OpenClaude -and (!$Enhanced -or !$record.Ready -or !$record.Credential -or $record.ImageSetup)) {
            throw '请先完成 1 → 2 部署 Claude。已有来宾账户可用 5 → 19 检查绑定。'
        }
        if ($Deploy -and $record -and !$record.Ready) { throw '来宾账户尚未就绪。请先完成 1 → 1 或在安装后用 5 → 19 绑定。' }
        if ($record -and $record.Supplement -and !$record.Ready) {
            Write-Info '继续完成首次登录和增强会话配置，不重新安装。'
            Start-Win11Desktop $v $record
            return
        }
        $imageSetup=($record -and $record.ImageSetup)
        $imageConsole=($imageSetup -or ($record.Linked -and (!$Enhanced -or !$record.Ready)))
        $useEnhanced=(!$SetupBoot -and !$imageConsole -and $record -and $record.Ready)
        if ($imageConsole -and (Get-VHD -Path $OsDisk -ErrorAction Stop).DiskIdentifier -ne $record.Disk) {
            throw '系统盘标识与镜像部署记录不符，已停止启动。'
        }
        if ($imageSetup -and !$record.BootPrepared -and $v.State -eq 'Off') {
            # 上次若在换盘后、准备固件前中断，先从已核实的系统盘继续。
            Start-Win11Desktop $v $record
            return
        }
        if ($SetupBoot) { Assert-SetupBootTarget $v $ExpectedId $ExpectedIso }
        elseif (!(Get-VMProcessor -VM $v).ExposeVirtualizationExtensions -or $v.DynamicMemoryEnabled) {
            if (!$record -or $v.DynamicMemoryEnabled -or (Get-VHD -Path $OsDisk).DiskIdentifier -ne $record.Disk) {
                throw '首次安装请用 5 → 17 或 5 → 16。Windows 已装好时，正常关机后运行 5 → 20。'
            }
        }
        if ($v.State -notin 'Off','Running') { throw "虚拟机状态 $($v.State)，暂停时可用 5 → 23 检查。" }
        if ($useEnhanced -and @(Get-VMSnapshot -VM $v -ErrorAction Stop).Count) {
            if ($OpenClaude) { throw '虚拟机存在检查点，无法核实绑定的系统盘，已停止直连。' }
            $useEnhanced=$false
            Write-Note '当前有检查点，仅打开已有虚拟机连接，不自动提交初始凭据。'
        }
        if ($useEnhanced) { $v=Get-Win11LogonTarget $vmId $record }
        if ($v.State -eq 'Off') {
            $avail=[int64](Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory * 1KB
            if ($avail -lt ($v.MemoryStartup + 1GB)) { Write-Note '主机可用内存紧张，启动可能失败。' }
            if ($SetupBoot) { Write-Info '第一次从光盘启动看到 Press any key 时，单击画面并按空格。后续重启请等硬盘启动。' }
            elseif ($RemoteApp) { Write-Info '正在启动受管 Windows，等待 RemoteApp。' }
            elseif ($Deploy -and $record.Ready) { Write-Info '正在从原系统盘启动，等待来宾自动登录。' }
            elseif ($useEnhanced) { Write-Info '正在启动受管 Windows，桌面就绪后优先打开增强会话。' }
        }
        if (!$useEnhanced -and !$imageConsole -and !($Deploy -and $record.Ready)) { Open-ClaudeConsole $v }
        if ($v.State -eq 'Off') {
            $now=Get-ManagedVM
            if ($now.Id -ne $vmId -or $now.State -notin 'Off','Running') { throw '准备启动时虚拟机身份或状态改变。' }
            if ($SetupBoot) { Assert-SetupBootTarget $now $ExpectedId $ExpectedIso }
            if ($useEnhanced) { $now=Get-Win11LogonTarget $vmId $record }
            if ($now.State -eq 'Off') {
                Assert-BootSecurity $now
                Start-VM -VM $now -ErrorAction Stop | Out-Null
                if ($Enhanced -and $useEnhanced) {
                    # 启动命令返回时状态可能仍在过渡，不能向尚未运行的实例发送凭据。
                    for ($i=0;$i -lt 30;$i++) {
                        $now=Get-ManagedVM -SkipMedia
                        if ($now.Id -ne $vmId) { throw '启动过程中虚拟机身份发生变化。' }
                        if ($now.State -eq 'Running') { break }
                        if ($now.State -notin 'Starting','Off') { throw "虚拟机状态异常：$($now.State)。" }
                        Start-Sleep -Seconds 1
                    }
                    if ($now.State -ne 'Running') { throw '等待虚拟机进入运行状态超时，未提交凭据。' }
                }
            }
        }
        if ($RemoteApp) { return (Get-Win11LogonTarget $vmId $record) }
        if ($Deploy -and $record.Ready) { return }  # 1 → 2 直接用 PowerShell Direct，不操作 VMConnect。
        if ($imageConsole) {
            $now=Get-ManagedVM -SkipMedia
            if ($now.Id -ne $vmId -or $now.State -ne 'Running') { throw '虚拟机身份或运行状态改变，未连接。' }
            Open-Win11ImageConsole $now -Linked:([bool]$record.Linked)
        } elseif ($useEnhanced -and $Enhanced) {
            if ($OpenClaude) {
                if (!(Open-ClaudeEnhancedDesktop $vmId $record -Unattended -OpenClaude)) { # 登录恢复与 5 → 7 一致。
                    throw '未确认已解锁的增强会话。请在 VMConnect 中核对登录状态，或用 5 → 21 检查连接。'
                }
                return  # 沿用来宾登录时的映射和代理，直连不等待共享、代理或网络测试。
            }
            # 5 → 7 和 5 → 21 共用此入口。只有确认解锁后才自动恢复资源。
            $channel=@{VmId=$vmId;Session=$null}
            $opened=$false
            try { $opened=Open-ClaudeEnhancedDesktop $vmId $record -Unattended -Keep $channel }
            finally { if (!$opened) { Close-ClaudeEnhancedChannel $channel } }
            if (!$opened) { return }
            Write-Info '可以直接开始工作。本窗口会继续恢复共享盘与代理，不影响桌面使用。'
        } elseif ($useEnhanced) { Open-ClaudeEnhancedDesktop $vmId $record }
        elseif ($SetupBoot) { Write-Ok '已请求启动安装环境。请在语言页测试 Tab 键。' }
        else { Write-Ok '已打开 VMConnect。本次连接未向增强会话提交凭据。' }
    } finally {
        if ($record -and $record.Credential) { $record.Credential.Password.Dispose() }
    }
    try {
        if (!$SetupBoot -and !$Deploy -and !$SkipResources -and (!$Enhanced -or $useEnhanced)) {
            $ready=if ($channel.Session.State -eq 'Opened') { $channel.Session } # 沿用登录时的通道，不再重新连接和等待。
            Connect-GuestResources $vmId -Session $ready -Sync -Unattended:$Enhanced
        }
    } finally { Close-ClaudeEnhancedChannel $channel }
}
# 在 Windows 安装环境中直接使用 Hyper-V 的虚拟输入设备。只发用户选择的单次操作，
# 不捕获主机键盘，不执行任意文本，不向当前前台窗口发送 SendKeys。
function Get-SetupSystem([guid]$VmId) {
    $vm=Get-ManagedVM -SkipMedia
    if ($Guest -or $vm.Id -ne $VmId -or $vm.State -ne 'Running') { throw '受管虚拟机身份或运行状态已改变，停止发送。' }
    $id=$VmId.ToString('D')
    $systems=@(Get-CimInstance -Namespace 'root\virtualization\v2' -ClassName Msvm_ComputerSystem -Filter "Name='$id'" -ErrorAction Stop)
    if ($systems.Count -ne 1 -or $systems[0].Name -ine $id -or $systems[0].ElementName -ine $HvName) { throw '不能唯一确认 ClaudeDesk 的 Hyper-V 实例。' }
    return $systems[0]
}
function Get-SetupDevice($System,[ValidateSet('Msvm_Keyboard','Msvm_SyntheticMouse')][string]$Class) {
    $id=([guid]$System.Name).ToString('D')
    try {
        $found=@(Get-CimAssociatedInstance -InputObject $System -Association Msvm_SystemDevice -ResultClassName $Class -ErrorAction Stop)
    } catch { $found=@() }
    # 部分主机的关联查询不返回设备。只允许通过本机相同的 VMId 作第二次查询。
    if (!$found.Count) {
        $found=@(Get-CimInstance -Namespace 'root\virtualization\v2' -ClassName $Class -Filter "SystemName='$id'" -ErrorAction Stop)
        if (!$found.Count -or $found[0].SystemName -ine $id) { throw "未找到受管虚拟机的 $Class。" }
    }
    if ($found.Count -ne 1 -or ($found[0].SystemName -and $found[0].SystemName -ine $id)) { throw "设备 $Class 不唯一或 VMId 不符。" }
    return $found[0]
}
function Get-SetupFrame($System,[uint16]$Width,[uint16]$Height) {
    try {
        $state=@(Get-CimAssociatedInstance -InputObject $System -Association Msvm_SettingsDefineState -ResultClassName Msvm_VirtualSystemSettingData -OperationTimeoutSec 4 -ErrorAction Stop)
        $svc=@(Get-CimInstance -Namespace 'root\virtualization\v2' -ClassName Msvm_VirtualSystemManagementService -OperationTimeoutSec 4 -ErrorAction Stop)
        if ($state.Count -ne 1 -or $svc.Count -ne 1) { return }
        $a=@{TargetSystem=$state[0];WidthPixels=$Width;HeightPixels=$Height}
        $frame=Invoke-CimMethod -InputObject $svc[0] -MethodName GetVirtualSystemThumbnailImage -Arguments $a -OperationTimeoutSec 4 -ErrorAction Stop
        if ($null -eq $frame.ReturnValue -or $frame.ReturnValue -ne 0 -or $frame.ImageData.Length -ne 2*[int]$Width*$Height) { return }
        return ,([byte[]]$frame.ImageData)
    } catch { return }
}
function Get-SetupFrameDigest($System) {
    # 缩略图只在内存中短暂比较。没有图形提供程序也可以发送按键。
    try {
        $pixels=Get-SetupFrame $System 320 240
        if (!$pixels) { return }
        $sha=[Security.Cryptography.SHA256]::Create()
        try { return [Convert]::ToBase64String($sha.ComputeHash($pixels)) }
        finally { $sha.Dispose() }
    } catch { return }
}
function Send-SetupInput($Device,[string]$Method,[hashtable]$Arguments) {
    $r=Invoke-CimMethod -InputObject $Device -MethodName $Method -Arguments $Arguments -OperationTimeoutSec 5 -ErrorAction Stop
    if ($null -eq $r.ReturnValue -or $r.ReturnValue -ne 0) {
        throw "$Method 未确认成功，Hyper-V 返回值 $($r.ReturnValue)。为防止重复操作，不自动重发。"
    }
}
function Show-SetupKeys {
    Write-Info ' 1  测试 Tab      2  测试扫描码       3  下一个控件      4  上一个控件'
    Write-Info ' 5  下一步        6  回车             7  空格            8  取消键'
    Write-Info ' 9  上           10  下              11  左             12  右'
    Write-Info '13  测试鼠标     14  指定坐标移动    15  确认单击       16  查看操作'
    Write-Info ' 0  返回。指定坐标时用空格分隔，例如 14 400 300。'
}
function Start-SetupInput {
    if ($Guest) { throw '仅在主机运行。' }
    $v=Get-ManagedVM -SkipMedia
    if ($v.State -ne 'Running') { throw "当前状态 $($v.State)。请先启动虚拟机。若已暂停，请先用 5 → 23 恢复。" }
    $vmId=[guid]$v.Id
    Write-Step "安装键鼠操作  |  $HvName"
    Write-Info ("虚拟机状态 {0}  运行时间 {1}  CPU {2}%  已分配内存 {3}" -f $v.Status,$v.Uptime,$v.CPUUsage,(Format-GB $v.MemoryAssigned))
    Write-Info '保留 VMConnect 画面供观察，切回本菜单输入 1。语言页正常时蓝色选中框会移到「时间和货币格式」。'
    Write-Note '本菜单只接收固定命令。不要输入密码、密钥或其他文字。请先观察焦点，再选择下一步或回车。'
    Show-SetupKeys
    $vk=@{'1'=9;'3'=9;'6'=13;'7'=32;'8'=27;'9'=38;'10'=40;'11'=37;'12'=39}
    # Set 1 扫描码按下和释放在同一请求中提交，避免在两次调用之间留下按下的修饰键。
    $sc=@{'2'=[byte[]]@(0x0f,0x8f);'4'=[byte[]]@(0x2a,0x0f,0x8f,0xaa);'5'=[byte[]]@(0x38,0x31,0xb1,0xb8)}
    $point=$null
    while ($true) {
        $cmd=([string](Read-Host '选择编号')).Trim()
        if ($cmd -eq '0') { return }
        if (!$cmd -or $cmd -eq '16') { Show-SetupKeys; continue }
        $pending=$point
        $point=$null
        $move=[regex]::Match($cmd,'^(?:13|14 +([0-9]{1,4}) +([0-9]{1,4}))\z')
        if (!$vk.ContainsKey($cmd) -and !$sc.ContainsKey($cmd) -and !$move.Success -and $cmd -ne '15') { Write-Note '无效命令。输入 16 查看可用操作。'; continue }
        $system=Get-SetupSystem $vmId
        try {
            if ($move.Success -or $cmd -eq '15') {
                $mouse=Get-SetupDevice $system Msvm_SyntheticMouse
                if ($cmd -eq '15') {
                    if (!$pending -or [datetime]::UtcNow -gt $pending.Until -or $null -eq $mouse.HorizontalPosition -or $null -eq $mouse.VerticalPosition -or
                        $mouse.HorizontalPosition -ne $pending.X -or $mouse.VerticalPosition -ne $pending.Y) { throw '指针位置未确认、已变化或已超时。请先用 13 或 14 移动并目视核实。' }
                    Send-SetupInput $mouse ClickButton @{buttonIndex=[uint32]1}
                    Write-Info '已向虚拟机提交一次左键单击。'
                    continue
                }
                $x=240; $y=180
                if ($move.Groups[1].Success) { $x=[int]$move.Groups[1].Value; $y=[int]$move.Groups[2].Value }
                elseif ($mouse.HorizontalPosition -eq 240 -and $mouse.VerticalPosition -eq 180) { $x=420; $y=310 }
                Send-SetupInput $mouse SetAbsolutePosition @{horizontalPosition=[int]$x;verticalPosition=[int]$y}
                $point=@{X=$x;Y=$y;Until=[datetime]::UtcNow.AddSeconds(20)}
                Write-Info "已请求将来宾指针移到 ($x, $y)，未单击。只有看清目标后才可在 20 秒内输入 15。"
                continue
            }
            $kb=Get-SetupDevice $system Msvm_Keyboard
            $probe=$cmd -in '1','2'
            $before=$null
            if ($probe) { $before=Get-SetupFrameDigest $system }
            if ($vk.ContainsKey($cmd)) { Send-SetupInput $kb TypeKey @{keyCode=[uint32]$vk[$cmd]} }
            else { Send-SetupInput $kb TypeScancodes @{Scancodes=$sc[$cmd]} }
            if (!$probe) { Write-Info "已提交 $cmd，请观察来宾画面。"; continue }
            $after=$null
            if ($before) { Start-Sleep -Milliseconds 850; $after=Get-SetupFrameDigest $system }
            if (!$before -or !$after) { Write-Info 'Hyper-V 已接收 Tab。无法读取缩略图，请直接观察选中框。' }
            elseif ($before -cne $after) { Write-Info '来宾画面发生变化。请目视确认选中框是否移动，动画也可能改变画面。' }
            else { Write-Note 'Hyper-V 已接收 Tab，暂未检测到画面变化。请再观察几秒。' }
            Write-Info '焦点移动后，可选 5 继续，或选 3 移至「下一步」再选 6。'
            if ($cmd -eq '1') { Write-Info '没有反应时可选 2 测试扫描码，再选 13 测试鼠标。' }
            else { Write-Note '两种按键和鼠标都无响应时，输入 0 返回，选 16 检查安装镜像。' }
        } catch {
            Write-Note $_.Exception.Message
            Write-Info '设备接口报错无法证明来宾死机。1 失败可试 2。若仍失败，请返回并选 16 检查镜像。'
        }
    }
}

# 只读挂载用户本次选择的 ISO。只按实际安装映像的索引部署，不依赖启动环境的索引或版本。
function Test-Win11ImageInfo($Image) {
    $version=$Image.Version -as [version]
    return ($version -and $version.Major -eq 10 -and $version.Build -ge 22000 -and
        [string]$Image.Architecture -in '9','amd64','x64' -and $Image.InstallationType -ieq 'Client')
}
function Get-Win11ImageLanguage($Image) {
    $lang=[string]$Image.DefaultLanguage
    if (!$lang -and $Image.Languages) {
        $langs=@($Image.Languages)
        if ($langs.Count -eq 1) { $lang=[string]$langs[0] }
        elseif ($null -ne $Image.DefaultLanguageIndex -and [int]$Image.DefaultLanguageIndex -ge 0 -and [int]$Image.DefaultLanguageIndex -lt $langs.Count) {
            $lang=[string]$langs[[int]$Image.DefaultLanguageIndex]
        } else {
            $defaults=@($langs | Where-Object { $_ -match '\(Default\)' })
            if ($defaults.Count -eq 1) { $lang=[string]$defaults[0] }
        }
    }
    if ($lang -match '^([a-z]{2,3}(?:-[a-z0-9]{2,8}){1,2})(?:\s|$)') { return $Matches[1] }
}
function Get-Win11Catalog([string]$Source,[switch]$ManualBoot) {
    try { $items=@(Get-WindowsImage -ImagePath $Source -ErrorAction Stop) }
    catch { throw "主机 DISM 无法列出 $Source 中的安装映像。$($_.Exception.Message)" }
    if (!$items.Count) { throw "安装文件 $Source 中没有可读取的映像索引。" }
    $seen=@{}
    foreach ($item in $items) {
        $idx=$item.ImageIndex -as [int]
        $info=$null
        $reason=''
        $name=[string]$item.ImageName
        if ($idx -lt 1) { $reason='无有效索引' }
        elseif ($seen.ContainsKey($idx)) { throw "安装文件中索引 $idx 重复，无法区分映像，已停止。" }
        else {
            $seen[$idx]=$true
            try { $info=Get-WindowsImage -ImagePath $Source -Index $idx -ErrorAction Stop }
            catch {
                $reason="读取失败，$($_.Exception.Message)"
                if ($name -and @($items | Where-Object ImageName -eq $name).Count -eq 1) {
                    try {
                        $info=Get-WindowsImage -ImagePath $Source -Name $name -ErrorAction Stop
                        $reason=''
                    } catch { $reason="读取失败，$($_.Exception.Message)" }
                }
            }
        }
        if (!$reason -and (!$info -or $info.ImageIndex -ne $idx)) { $reason='返回的映像索引不一致' }
        if (!$reason -and !(Test-Win11ImageInfo $info)) {
            $reason="需要 Windows 11 x64 客户端，当前架构 $($info.Architecture)，类型 $($info.InstallationType)"
        }
        $locale=$null
        if (!$reason) {
            $locale=Get-Win11ImageLanguage $info
            if (!$locale -and !$ManualBoot) { $reason='无法确定安装语言' }
        }
        if ($info.ImageName) { $name=[string]$info.ImageName }
        if (!$name) { $name='未命名映像' }
        # 保留原始索引和不可用条目。不能把筛选后的序号传给 DISM。
        [pscustomobject]@{
            ImageIndex=$idx; ImageName=$name; EditionId=[string]$info.EditionId
            Version=[string]$info.Version; Language=$locale; Unavailable=$reason
        }
    }
}
function Show-Win11Catalog($Editions) {
    Write-Info "共 $(@($Editions).Count) 个映像，方括号内为安装索引"
    foreach ($entry in $Editions) {
        $index=if ($entry.ImageIndex -gt 0) { $entry.ImageIndex } else { '-' }
        $details=@($entry.ImageName,$entry.EditionId,$entry.Version,$entry.Language) | Where-Object { $_ }
        $line="[$index] "+($details -join '  ·  ')
        if ($entry.Unavailable) { $line+="  （不可选，$($entry.Unavailable)）" }
        # 自定义镜像内的文字仅作为单行文本显示。
        $line=$line -replace '[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]',' '
        if ($entry.Unavailable) { Write-Note $line } else { Write-Info $line }
    }
}
function Read-SetupIso([string]$Path,[scriptblock]$OnMounted) {
    Assert-Iso $Path
    Assert-LocalInput $Path
    $token=Get-EntryIdentity $Path $false
    Write-Step "读取安装映像  $Path"
    $owned=$false
    $disk=Get-DiskImage -ImagePath $Path -StorageType ISO -ErrorAction Stop
    try {
        if (!$disk.Attached) {
            $disk=Mount-DiskImage -ImagePath $Path -StorageType ISO -Access ReadOnly -PassThru -ErrorAction Stop
            $owned=$true
        }
        $vol=@()
        for ($i=0;$i -lt 12;$i++) {
            $vol=@($disk | Get-Volume -ErrorAction Stop | Where-Object { $_.DriveLetter -match '^[A-Z]$' })
            if ($vol.Count) { break }
            Start-Sleep -Milliseconds 400
        }
        if ($vol.Count -ne 1) { throw '无法识别唯一的主机 ISO 盘符。' }
        $drive=([string]$vol[0].DriveLetter)+':\'
        # 只有 5 → 16 从光驱启动时需要 ISO 内的引导文件。离线部署直接使用系统映像。
        if (!$OnMounted) {
            foreach ($file in 'efi\boot\bootx64.efi','sources\boot.wim') {
                if (!(Test-Path -LiteralPath ($drive+$file) -PathType Leaf)) { throw "光驱启动缺少 $file。离线部署可用 5 → 17。" }
            }
        }
        $images=@('sources\install.wim','sources\install.esd' | Where-Object { Test-Path -LiteralPath ($drive+$_) -PathType Leaf })
        if (!$images.Count) { throw 'ISO 的 sources 目录中找不到 install.wim 或 install.esd，无法从该文件部署 Windows。' }
        if ($images.Count -gt 1) { throw 'ISO 同时包含 install.wim 和 install.esd，无法唯一确定系统源。请使用仅包含所需安装文件的 ISO。' }
        $install=$drive+$images[0]
        $editions=@(Get-Win11Catalog $install -ManualBoot:(!$OnMounted))
        Show-Win11Catalog $editions
        if (!@($editions | Where-Object { !$_.Unavailable }).Count) {
            $reasons=($editions | ForEach-Object { "[$($_.ImageIndex)] $($_.Unavailable)" }) -join ' / '
            throw "在 $install 中没有可用的 Windows 11 x64 客户端映像。$reasons"
        }
        if ((Get-EntryIdentity $Path $false) -cne $token) { throw 'ISO 在挂载时发生变化。' }
        if ($OnMounted) {
            $mountInfo=[pscustomobject]@{Path=$Path;Token=$token;DevicePath=$disk.DevicePath;DriveLetter=$vol[0].DriveLetter}
            & $OnMounted $install $editions $mountInfo
        }
        else { Write-Ok '已找到光驱启动文件和 Windows 11 x64 安装映像。' }
    } finally {
        if ($owned) {
            $now=Get-DiskImage -ImagePath $Path -StorageType ISO -ErrorAction Stop
            if ($now.Attached -and $now.DevicePath -and $now.DevicePath -eq $disk.DevicePath) {
                Dismount-DiskImage -ImagePath $Path -StorageType ISO -ErrorAction Stop | Out-Null
            } elseif ($now.Attached) { Write-Note '挂载信息发生变化，未自动弹出，请在主机核对 ISO 盘符。' }
        }
    }
    if ((Get-EntryIdentity $Path $false) -cne $token) { throw '使用期间安装文件发生变化。' }
    return [pscustomobject]@{Path=$Path;Token=$token}
}
# 5 → 17。应答文件直接写入新虚拟磁盘，主机不落地明文密码。
function New-Win11Credential {
    $rng=[Security.Cryptography.RandomNumberGenerator]::Create()
    $bytes=[byte[]]::new(21)
    try {
        $rng.GetBytes($bytes)
        $value='W9m!'+[Convert]::ToBase64String($bytes).Replace('+','Y').Replace('/','v')
        $sec=ConvertTo-SecureString -String $value -AsPlainText -Force
        return [pscredential]::new('ClaudeDesk\ClaudeAdmin',$sec)
    } finally { $rng.Dispose(); [Array]::Clear($bytes,0,$bytes.Length); $value=$null }
}
function Get-Win11Record([guid]$VmId) {
    $key=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Software\ClaudeSetup5\AutoWin11')
    if (!$key) { return }
    try { $json=$key.GetValue($VmId.ToString('D')) } finally { $key.Dispose() }
    if ($null -eq $json) { return }
    return ConvertFrom-Win11Record $VmId $json
}
function ConvertFrom-Win11Record([guid]$VmId,[string]$Json) {
    $r=ConvertFrom-Json -InputObject $Json -ErrorAction Stop
    $disk=$r.Disk -as [guid]
    if ($r -isnot [pscustomobject] -or $r.VM -ine $VmId.ToString('D') -or !$disk -or $disk -eq [guid]::Empty) {
        throw '本机安装记录不完整。请保留现有虚拟机，未尝试重装。'
    }
    # 镜像模式可含本次首次登录的随机标识与目标账户。旧版无此字段。不保存未验证的凭据。
    if ($r.V -eq 2 -and $r.Mode -ceq 'Image' -and !$r.Secret -and !$r.Ready) {
        if ($null -ne $r.Binding -and ($r.Binding -isnot [pscustomobject] -or $r.Binding.Token -isnot [string] -or
            $r.Binding.Token -cnotmatch '^[a-f0-9]{32}\z' -or $r.Binding.User -isnot [string] -or
            $r.Binding.User -notmatch '^[\p{L}\p{N}._ -]{1,20}\z')) { throw '首次登录绑定记录无效。' }
        if ($null -ne $r.AdminAnswer -and ($r.Binding -or $r.AdminAnswer -isnot [string] -or !(Test-Win11SupplementPath $r.AdminAnswer))) {
            throw 'Administrator 安装应答记录无效。'
        }
        return [pscustomobject]@{Disk=$disk;ImageSetup=$true;BootPrepared=($r.BootPrepared -eq 1);Ready=$false;Credential=$null;Linked=$false;Binding=$r.Binding;AdminAnswer=$r.AdminAnswer}
    }
    if ($r.V -eq 3 -and $r.Secret -and $r.Mode -cin 'Supplement','Linked') {
        $linked=($r.Mode -ceq 'Linked')
        if ($linked) {
            # 新装的内置账户可先绑定，自动登录通过回读后才允许部署。
            if ($r.User -notmatch '^\.\\[\p{L}\p{N}._ -]{1,20}\z' -or $r.Supplement) { throw '来宾账户绑定记录无效。' }
            if ($null -ne $r.AdminAnswer) {
                if ($r.Ready -ne 0 -or $r.User -ine '.\Administrator' -or $r.Generated -or
                    $r.AdminAnswer -isnot [string] -or !(Test-Win11SupplementPath $r.AdminAnswer)) { throw '待完成的绑定记录无效。' }
            } elseif ($r.Ready -ne 1) { throw '来宾账户绑定记录无效。' }
            $account=$r.User
        } else {
            if (!(Test-Win11SupplementPath $r.Supplement)) { throw '应答文件记录不符合预期。' }
            $account='.\ClaudeAdmin'
        }
        $pass=ConvertTo-SecureString -String $r.Secret -ErrorAction Stop
        if ($linked -and $r.AdminAnswer) {
            return [pscustomobject]@{Disk=$disk;ImageSetup=$false;BootPrepared=$true;Ready=$false;Credential=[pscredential]::new($account,$pass);Linked=$true;AdminAnswer=$r.AdminAnswer}
        }
        return [pscustomobject]@{Disk=$disk;ImageSetup=$false;Ready=($r.Ready -eq 1);Credential=[pscredential]::new($account,$pass);Linked=$linked;Supplement=$r.Supplement;Generated=($linked -and $r.Generated -eq 1)}
    }
    if ($r.V -ne 1 -or !$r.Secret -or $r.Mode) { throw '无法识别本机安装记录，未尝试重装。' }
    $pass=ConvertTo-SecureString -String $r.Secret -ErrorAction Stop
    return [pscustomobject]@{Disk=$disk;ImageSetup=$false;Ready=($r.Ready -eq 1);Credential=[pscredential]::new('ClaudeDesk\ClaudeAdmin',$pass)}
}
function Test-Win11SupplementPath([string]$Path) {
    return ($Path -match '^(?:(?:Windows\\Panther\\(?:Unattend\\)?)?(?:Auto)?Unattend|Windows\\System32\\Sysprep\\Unattend)\.xml\z')
}
function Save-Win11LinkedAccount([guid]$VmId,[guid]$DiskId,[pscredential]$Credential,[switch]$Update,[switch]$Generated,[string]$PendingAnswer) {
    # 仅在来宾验证成功后写入。更新密码时只接受原绑定账户。
    $key=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Software\ClaudeSetup5\AutoWin11',$true)
    if (!$key) { throw '原安装记录不存在。' }
    try {
        $name=$VmId.ToString('D')
        $old=ConvertFrom-Json -InputObject $key.GetValue($name) -ErrorAction Stop
        $match=if ($Update) {
            $old.V -eq 3 -and $old.Mode -ceq 'Linked' -and $old.Ready -eq 1 -and $old.Secret -and $old.User -ieq $Credential.UserName
        } else {
            $old.V -eq 2 -and $old.Mode -ceq 'Image' -and $old.BootPrepared -eq 1 -and !$old.Secret
        }
        if (!$match -or $old.VM -ine $name -or [guid]$old.Disk -ne $DiskId) { throw '安装记录发生变化，未替换。' }
        $data=@{V=3;Mode='Linked';VM=$name;Disk=$DiskId.ToString('D');User=$Credential.UserName;Secret=(ConvertFrom-SecureString $Credential.Password);Ready=1}
        if ($PendingAnswer) {
            if ($Update -or $old.AdminAnswer -cne $PendingAnswer -or $Credential.UserName -ine '.\Administrator') { throw 'Administrator 安装记录已改变。' }
            $data.AdminAnswer=$PendingAnswer
            $data.Ready=0
        }
        if ($Generated -and !$Update) { $data.Generated=1 }
        $json=ConvertTo-Json -InputObject $data -Compress
        $check=ConvertFrom-Win11Record $VmId $json
        $check.Credential.Password.Dispose()
        $key.SetValue($name,$json,[Microsoft.Win32.RegistryValueKind]::String)
        $key.Flush()
        if ($key.GetValue($name) -cne $json) { throw '账户绑定记录未通过回读检查。' }
    } finally { $key.Dispose() }
}
function Save-Win11Record([guid]$VmId,[guid]$DiskId,[pscredential]$Credential,[switch]$ImageSetup,[string]$Supplement,$Binding,[string]$AdminAnswer) {
    if ($VmId -eq [guid]::Empty -or $DiskId -eq [guid]::Empty) { throw '无法确认虚拟机和磁盘标识。' }
    if ($ImageSetup) {
        if ($Credential -or $Supplement) { throw '镜像自带部署不应保存脚本生成的凭据。' }
        $data=@{V=2;Mode='Image';VM=$VmId.ToString('D');Disk=$DiskId.ToString('D')}
        if ($Binding) { $data.Binding=@{Token=$Binding.Token;User=$Binding.User} }
        if ($AdminAnswer) {
            if ($Binding -or !(Test-Win11SupplementPath $AdminAnswer)) { throw 'Administrator 应答路径不符合预期。' }
            $data.AdminAnswer=$AdminAnswer
        }
    } elseif ($Supplement) {
        if (!(Test-Win11SupplementPath $Supplement) -or !$Credential -or $Credential.UserName -ine '.\ClaudeAdmin' -or $Credential.Password.Length -lt 20) { throw '镜像补充登录记录无效。' }
        $data=@{V=3;Mode='Supplement';VM=$VmId.ToString('D');Disk=$DiskId.ToString('D');Supplement=$Supplement;Secret=(ConvertFrom-SecureString $Credential.Password)}
    } else {
        if (!$Credential -or $Credential.UserName -ine 'ClaudeDesk\ClaudeAdmin') { throw '缺少脚本安装所需的来宾凭据。' }
        # 保持旧版记录兼容。Windows PowerShell 5.1 默认使用当前主机账户的 DPAPI。
        $data=@{V=1;VM=$VmId.ToString('D');Disk=$DiskId.ToString('D');Secret=(ConvertFrom-SecureString $Credential.Password)}
    }
    $key=[Microsoft.Win32.Registry]::CurrentUser.CreateSubKey('Software\ClaudeSetup5\AutoWin11')
    try {
        if ($null -ne $key.GetValue($data.VM)) { throw '此虚拟机已有安装记录，未覆盖。' }
        $key.SetValue($data.VM,(ConvertTo-Json -InputObject $data -Compress),[Microsoft.Win32.RegistryValueKind]::String)
        $key.Flush()
    } finally { $key.Dispose() }
    $test=Get-Win11Record $VmId
    try {
        if (!$test -or $test.Disk -ne $DiskId -or $test.ImageSetup -ne [bool]$ImageSetup -or [string]$test.Supplement -ine $Supplement -or
            [string]$test.AdminAnswer -ine $AdminAnswer -or
            ($Binding -and ($test.Binding.Token -cne $Binding.Token -or $test.Binding.User -cne $Binding.User)) -or
            (!$ImageSetup -and $test.Credential.GetNetworkCredential().Password -cne $Credential.GetNetworkCredential().Password)) {
            throw '主机安装记录写入复核失败，已停止。'
        }
    } finally { if ($test.Credential) { $test.Credential.Password.Dispose() } }
}
function Set-Win11DeploymentState([guid]$VmId,[guid]$DiskId,[ValidateSet('BootPrepared','Ready')][string]$Flag) {
    $key=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Software\ClaudeSetup5\AutoWin11',$true)
    if (!$key) { throw '主机安装记录丢失。' }
    try {
        $name=$VmId.ToString('D')
        $r=ConvertFrom-Json -InputObject $key.GetValue($name) -ErrorAction Stop
        if ($r.VM -ine $name -or [guid]$r.Disk -ne $DiskId) { throw '安装记录已变化。' }
        # 镜像模式仅确认引导设备准备完毕，不能据此认定用户已进入桌面。
        if ($Flag -eq 'BootPrepared') {
            if ($r.V -ne 2 -or $r.Mode -cne 'Image' -or $r.Secret -or $r.Ready) { throw '镜像部署记录已变化。' }
        } elseif ($Flag -eq 'Ready' -and $r.V -eq 3 -and $r.Mode -ceq 'Linked' -and $r.Secret -and $r.Ready -eq 0 -and
            $r.User -ieq '.\Administrator' -and (Test-Win11SupplementPath $r.AdminAnswer)) {
            $r.PSObject.Properties.Remove('AdminAnswer')
        } elseif ($Flag -ne 'Ready' -or !$r.Secret -or !(($r.V -eq 1 -and !$r.Mode) -or
            ($r.V -eq 3 -and $r.Mode -ceq 'Supplement' -and (Test-Win11SupplementPath $r.Supplement)))) { throw '脚本安装记录已变化。' }
        $r | Add-Member -NotePropertyName $Flag -NotePropertyValue 1 -Force
        $json=ConvertTo-Json -InputObject $r -Compress
        $key.SetValue($name,$json,[Microsoft.Win32.RegistryValueKind]::String)
        $key.Flush()
        if ($key.GetValue($name) -cne $json) { throw '安装状态未通过回读检查，请重新核验。' }
    } finally { $key.Dispose() }
}
function Remove-Win11Record([guid]$VmId) {
    $key=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Software\ClaudeSetup5\AutoWin11',$true)
    if ($key) {
        try {
            $key.DeleteValue("ClaudeFiles-$VmId",$false)
            $key.DeleteValue($VmId.ToString('D'),$false)
        }
        finally { $key.Dispose() }
    }
}
function Show-Win11Credential {
    if ($Guest) { throw '请在安装这台虚拟机的主机账户中查看。' }
    $v=Get-ManagedVM -SkipMedia
    $r=Get-Win11Record $v.Id
    $body=$sharePass=$null
    $showInitial=$false
    try {
        if (!$r) { $login='当前主机用户没有这台虚拟机的登录记录。' }
        elseif ($r.Linked -and $r.AdminAnswer) {
            $login='已绑定内置 Administrator，自动登录尚未核实。请用 5 → 19 → 1 继续。'
        } elseif ($r.AdminAnswer) {
            $login='本次新装仅使用 .\Administrator。等待 1 → 1 完成自动登录与绑定，若中断请重新选择 1 → 1。'
        } elseif ($r.ImageSetup) {
            Show-Win11ImageAccountHelp
            $login='来宾账户尚未绑定。准备好后在主机选 5 → 19 → 1。'
        } elseif ($r.Linked -and !$r.Generated) {
            [void](Get-Win11LogonTarget $v.Id $r)
            $login="来宾登录账户  $($r.Credential.UserName)（已绑定，不显示个人密码。改密后用 5 → 19 → 2。）"
        } else {
            if ((Get-VHD -Path $OsDisk -ErrorAction Stop).DiskIdentifier -ne $r.Disk) { throw '系统盘标识改变，未显示凭据。' }
            $displayName=if ($r.Linked) { $r.Credential.UserName } else { '.\ClaudeAdmin' }
            $login="来宾登录账户  $displayName"
            $showInitial=$true
        }

        # 只读本机当前用户为该 VM 保存的记录。共享密码仅在确认后解密，明文只交给弹窗。
        $account="$env:COMPUTERNAME\ClaudeFiles"
        $saved=[Microsoft.Win32.Registry]::GetValue('HKEY_CURRENT_USER\Software\ClaudeSetup5\AutoWin11',"ClaudeFiles-$($v.Id)",$null)
        $status='当前主机用户没有此虚拟机的共享密码记录。请使用执行 1 → 2 的 Windows 账户查看。'
        if (!$saved -and !$showInitial) { Write-Info $login; Write-Info "$account  $status"; return }

        Add-Type -AssemblyName System.Windows.Forms
        $notice="即将显示 $HvName 已保存的密码。请确认屏幕未被共享。"
        if ([Windows.Forms.MessageBox]::Show($notice,'查看登录与共享账户','OKCancel','Warning') -ne 'OK') { return }
        if ($saved) {
            try {
                $parts=[string]$saved -split '\|',3
                $user=Get-LocalUser -Name 'ClaudeFiles' -ErrorAction Stop
                Assert-ShareAccount $user ('CS5-'+$v.Id)
                if ($parts.Count -ne 3 -or !$parts[2] -or $parts[0] -ne $user.SID.Value) {
                    $status='共享记录不完整或账户标识不符，未显示密码。'
                } elseif (!$user.PasswordLastSet -or $parts[1] -cne [string]$user.PasswordLastSet.ToUniversalTime().Ticks -or
                          ($user.PasswordExpires -and $user.PasswordExpires -le (Get-Date))) {
                    $status='共享密码已更改或过期，未显示旧密码。'
                } else {
                    $sharePass=ConvertTo-SecureString -String $parts[2] -ErrorAction Stop
                }
            } catch { $status='无法核实共享账户或解密记录，请使用原部署用户查看。' }
        }
        $nl=[Environment]::NewLine
        $body=$login
        if ($showInitial) { $body+=$nl+'来宾初始密码  '+$r.Credential.GetNetworkCredential().Password }
        $body+=$nl+$nl+"主机共享账户  $account"+$nl
        if ($sharePass) { $body+='共享密码  '+[pscredential]::new($account,$sharePass).GetNetworkCredential().Password }
        else { $body+=$status }
        [void][Windows.Forms.MessageBox]::Show($body,"$HvName 登录与共享账户（仅供当前用户查看）")
    } finally {
        $body=$null
        if ($sharePass) { $sharePass.Dispose() }
        if ($r.Credential) { $r.Credential.Password.Dispose() }
    }
}
function New-Win11Answer([pscredential]$Credential,[string]$Language) {
    if ($Language -notmatch '^[a-z]{2,3}(?:-[a-z0-9]{2,8}){1,2}\z') { throw '系统映像语言标识无效。' }
    [void][Globalization.CultureInfo]::GetCultureInfo($Language)
    if ($Credential.UserName -cne '.\Administrator' -or !$Credential.Password.Length) { throw '新装只接受内置 Administrator 的非空预设密码。' }
    # Windows SIM 对两处密码使用不同的 UTF-16LE 后缀。编码可逆，只在受限的新盘应答中暂存。
    $raw=[Text.Encoding]::Unicode.GetBytes($Credential.GetNetworkCredential().Password+'AdministratorPassword')
    try { $adminEncoded=[Convert]::ToBase64String($raw) } finally { [Array]::Clear($raw,0,$raw.Length) }
    $raw=[Text.Encoding]::Unicode.GetBytes($Credential.GetNetworkCredential().Password+'Password')
    try { $encoded=[Convert]::ToBase64String($raw) } finally { [Array]::Clear($raw,0,$raw.Length) }
    $answer=@"
<?xml version="1.0" encoding="utf-8"?>
<unattend xmlns="urn:schemas-microsoft-com:unattend" xmlns:wcm="http://schemas.microsoft.com/WMIConfig/2002/State">
  <settings pass="specialize">
    <component name="Microsoft-Windows-Shell-Setup" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
      <ComputerName>ClaudeDesk</ComputerName>
      <TimeZone>China Standard Time</TimeZone>
    </component>
  </settings>
  <settings pass="oobeSystem">
    <component name="Microsoft-Windows-International-Core" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
      <InputLocale>$Language</InputLocale>
      <SystemLocale>$Language</SystemLocale>
      <UILanguage>$Language</UILanguage>
      <UserLocale>$Language</UserLocale>
    </component>
    <component name="Microsoft-Windows-Shell-Setup" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
      <OOBE>
        <HideEULAPage>true</HideEULAPage>
        <HideOEMRegistrationScreen>true</HideOEMRegistrationScreen>
        <HideOnlineAccountScreens>true</HideOnlineAccountScreens>
        <HideWirelessSetupInOOBE>true</HideWirelessSetupInOOBE>
        <ProtectYourPC>3</ProtectYourPC>
      </OOBE>
      <UserAccounts>
        <AdministratorPassword><Value>$adminEncoded</Value><PlainText>false</PlainText></AdministratorPassword>
      </UserAccounts>
      <!-- Windows Setup 只负责首次进入桌面，后续登录由来宾 Winlogon 管理。 -->
      <AutoLogon>
        <Password><Value>$encoded</Value><PlainText>false</PlainText></Password>
        <Enabled>true</Enabled><LogonCount>1</LogonCount><Username>Administrator</Username>
      </AutoLogon>
    </component>
  </settings>
</unattend>
"@
    try {
        $xml=[xml]$answer
        if ($xml.unattend.settings.Count -ne 2) { throw 'XML' }
        return $answer
    } catch { throw '无法构造无人值守应答文件。' }
}
function Select-Win11Image($Editions,[string]$Edition='Auto',[int]$ImageIndex=0,[switch]$Interactive) {
    $all=@($Editions)
    $available=@($all | Where-Object { !$_.Unavailable })
    if (!$available.Count) { throw '没有可选的 Windows 11 x64 客户端映像。' }
    if ($Interactive) {
        # 菜单始终使用本次选择。即使通过命令行向菜单传入参数，也不能预选专业版或其他版本。
        if ($all.Count -eq 1) {
            $img=$available[0]
        } else {
            $reselect=1+[int]($all | Measure-Object -Property ImageIndex -Maximum).Maximum
            while ($true) {
                $answer=([string](Read-Host "输入映像索引开始安装，$reselect 重选 ISO，0 取消")).Trim()
                if (!$answer -or $answer -eq '0') { return }
                if ($answer -eq [string]$reselect) { return [pscustomobject]@{Reselect=$true} }
                $number=0
                if ($answer -notmatch '^[0-9]+$' -or ![int]::TryParse($answer,[ref]$number) -or $number -lt 1) {
                    Write-Note '请输入列表中的数字索引。'
                    continue
                }
                $chosen=@($available | Where-Object ImageIndex -eq $number)
                if ($chosen.Count -ne 1) { Write-Note "索引 $number 不存在或不可安装，请重新选择。"; continue }
                $img=$chosen[0]
                break
            }
        }
    } else {
        $chosen=$available
        if ($ImageIndex -gt 0) { $chosen=@($chosen | Where-Object ImageIndex -eq $ImageIndex) }
        if ($Edition -ne 'Auto') { $chosen=@($chosen | Where-Object EditionId -eq $Edition) }
        if ($chosen.Count -ne 1 -or ($all.Count -gt 1 -and !$ImageIndex -and $Edition -eq 'Auto')) {
            $list=($available | ForEach-Object { "[$($_.ImageIndex)] $($_.ImageName) $($_.EditionId)" }) -join ' / '
            throw "无法唯一确定要安装的版本。可用映像 $list。请用 -WindowsImageIndex 指定索引，或在菜单 1 → 1 中选择。"
        }
        $img=$chosen[0]
    }
    if (!$img.Language -or [int]$img.ImageIndex -lt 1) { throw '不能确定映像语言或索引。' }
    Write-Ok "正在安装 $($img.ImageName)（索引 $($img.ImageIndex)，语言 $($img.Language)），应用后自动检查镜像自带的应答文件。"
    [pscustomobject]@{Index=[int]$img.ImageIndex;Language=$img.Language;Reselect=$false}
}

# 只给本次 New-VHD 创建的随机路径分区。旧盘只读挂载，不调用 Clear-Disk 或 DiskPart。
function Assert-AutoVhdMount($Mount,[switch]$ReadOnly) {
    if (!$Mount -or !$Mount.Path -or $null -eq $Mount.DiskNumber -or [int64]$Mount.DiskNumber -le 0) { throw '缺少明确的虚拟磁盘编号。' }
    $p=[string]$Mount.Path
    if ($ReadOnly) {
        if ($p -ine $OsDisk) { throw '只允许只读检查受管基盘。' }
    } elseif ($p -notmatch '^D:\\Claude\\HyperV\\Win11Stage-[0-9a-f]{32}\\Windows11\.vhdx\z') { throw '写入对象不是本次新建的临时虚拟盘。' }
    Assert-PlainPath ([IO.Path]::GetDirectoryName($p))
    $n=[uint32]$Mount.DiskNumber
    $a=Get-VHD -Path $p -ErrorAction Stop
    $b=Get-VHD -DiskNumber $n -ErrorAction Stop
    $d=Get-Disk -Number $n -ErrorAction Stop
    if (!$a.Attached -or !$b.Attached -or $a.Path -ine $p -or $b.Path -ine $p -or $a.DiskNumber -ne $n -or $b.DiskNumber -ne $n -or
        !$Mount.DiskIdentifier -or [guid]$Mount.DiskIdentifier -eq [guid]::Empty -or $a.DiskIdentifier -ne $Mount.DiskIdentifier -or
        $b.DiskIdentifier -ne $Mount.DiskIdentifier -or $a.ParentPath -or $a.VhdFormat -ne 'VHDX' -or $a.VhdType -ne 'Dynamic' -or
        $a.Size -ne 160GB -or $d.Size -ne $a.Size -or $d.Number -ne $n -or $d.IsBoot -or $d.IsSystem -or $d.IsOffline -or
        $null -eq $d.IsReadOnly -or [bool]$d.IsReadOnly -ne [bool]$ReadOnly -or
        ([string]$d.BusType -replace '\s','') -notin 'FileBackedVirtual','Virtual','14','15') {
        throw '虚拟盘文件、设备编号、只读标志、总线或物理磁盘保护检查未通过。'
    }
    return $d
}
function Dismount-AutoVhd($Mount) {
    $image=Get-VHD -Path $Mount.Path -ErrorAction Stop
    if (!$image.Attached) { return }
    if ($image.DiskIdentifier -ne $Mount.DiskIdentifier -or $image.DiskNumber -ne $Mount.DiskNumber) { throw '挂载身份已改变，未卸载其他设备。' }
    Dismount-VHD -Path $Mount.Path -ErrorAction Stop
    if ((Get-VHD -Path $Mount.Path -ErrorAction Stop).Attached) { throw '虚拟盘仍被主机占用。' }
}
function Assert-AutoBlankVM([guid]$VmId) {
    $v=Get-ManagedVM -SkipMedia
    if ($v.Id -ne $VmId -or $v.State -ne 'Off' -or $v.DynamicMemoryEnabled -or $v.AutomaticCheckpointsEnabled -or
        @(Get-VMSnapshot -VM $v -ErrorAction Stop).Count -or (Get-VMHardDiskDrive -VM $v -ErrorAction Stop).Path -ine $OsDisk -or
        @(Get-VMDvdDrive -VM $v -ErrorAction Stop).Count -gt 1) { throw '仅接受已关机、固定内存、无检查点且只有原始系统盘的受管虚拟机。' }
    Assert-BootSecurity $v
    Assert-NoOtherVmUse $VmId $null
    $disk=Get-VHD -Path $OsDisk -ErrorAction Stop
    if ($disk.Path -ine $OsDisk -or $disk.Attached -or $disk.ParentPath -or $disk.Size -ne 160GB -or
        $disk.VhdType -ne 'Dynamic' -or !$disk.DiskIdentifier) { throw '原盘已挂载或不符合原始部署规格。' }
    foreach ($file in @(Get-PlainFiles $HvRoot)) {
        if ($file.Extension -in '.vhd','.vhdx','.avhd','.avhdx','.mrt','.rct' -and $file.FullName -ine $OsDisk) { throw "发现其他磁盘或变更跟踪文件，保留现状 $($file.FullName)" }
    }
    $before=Get-EntryIdentity $OsDisk $false
    $mounted=Mount-VHD -Path $OsDisk -ReadOnly -NoDriveLetter -PassThru -ErrorAction Stop
    try {
        if ($mounted.Path -ine $OsDisk -or $mounted.DiskIdentifier -ne $disk.DiskIdentifier) { throw '基盘身份改变。' }
        $data=Assert-AutoVhdMount $mounted -ReadOnly
        if ($data.PartitionStyle -ne 'RAW' -or $null -eq $data.NumberOfPartitions -or $data.NumberOfPartitions -ne 0) {
            throw '原始虚拟硬盘已有分区或数据，拒绝覆盖。请先核实系统和备份。本功能只安装到未初始化的受管虚拟机。'
        }
    } finally { Dismount-AutoVhd $mounted }
    if ($before -cne (Get-EntryIdentity $OsDisk $false)) { throw '原盘在预检时已改变。' }
    return $before
}
function New-AutoStage {
    $base='D:\Claude\HyperV'
    Assert-PlainPath $base
    $folder=$base+'\Win11Stage-'+[guid]::NewGuid().ToString('N')
    if (Test-Path -LiteralPath $folder) { throw '临时目录冲突。' }
    $acl=[Security.AccessControl.DirectorySecurity]::new()
    $acl.SetAccessRuleProtection($true,$false)
    foreach ($sid in 'S-1-5-32-544','S-1-5-18') {
        $who=[Security.Principal.SecurityIdentifier]::new($sid)
        $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($who,'FullControl','ContainerInherit, ObjectInherit','None','Allow'))
    }
    [void][IO.Directory]::CreateDirectory($folder,$acl)
    Assert-PlainPath $folder
    $stage=[pscustomobject]@{Folder=$folder;FolderId=(Get-EntryIdentity $folder $true);Path="$folder\Windows11.vhdx";FileId='';DiskId=[guid]::Empty;Ready='';ImageSetup=$false;Credential=$null}
    $vhd=New-VHD -Dynamic -Path $stage.Path -SizeBytes 160GB -LogicalSectorSizeBytes 512 -ErrorAction Stop
    if ($vhd.Path -ine $stage.Path -or !$vhd.DiskIdentifier -or $vhd.Attached) { throw "新盘不符合预期，保留 $folder 待核实。" }
    $stage.DiskId=[guid]$vhd.DiskIdentifier
    $stage.FileId=(Get-EntryIdentity $stage.Path $false).Substring(0,42)
    return $stage
}
function Remove-AutoStage($Stage) {
    if (!$Stage) { return }
    try {
        Assert-PlainPath $Stage.Folder
        if ((Get-EntryIdentity $Stage.Folder $true) -cne $Stage.FolderId) { throw '目录身份改变。' }
        if ([IO.File]::Exists($Stage.Path)) {
            $v=Get-VHD -Path $Stage.Path -ErrorAction Stop
            $id=Get-EntryIdentity $Stage.Path $false
            if ($v.Attached -or $v.DiskIdentifier -ne $Stage.DiskId -or !$id.StartsWith($Stage.FileId+'-')) { throw '暂存盘已改变或被占用。' }
            [ClaudeSetup55.FileGuard]::DeleteAutoStage($Stage.Folder,$id,$Stage.FolderId)
        }
        [ClaudeSetup55.FileGuard]::DeleteAutoStage($Stage.Folder,'',$Stage.FolderId)
    } catch { Write-Note "未能清理本次暂存目录 $($Stage.Folder)。请核对后处理，勿共享其中的虚拟盘。" }
}
function Get-AutoPartition($Mount,$Partition,[switch]$TypeCheck) {
    $d=Assert-AutoVhdMount $Mount
    if ($d.PartitionStyle -ne 'GPT' -or $Partition.DiskNumber -ne $d.Number -or $Partition.PartitionNumber -lt 1 -or !$Partition.Guid) { throw '分区来源无效。' }
    $p=Get-Partition -DiskNumber $d.Number -PartitionNumber $Partition.PartitionNumber -ErrorAction Stop
    if ($p.Guid -ne $Partition.Guid -or $p.IsBoot -or (!$TypeCheck -and ($p.IsSystem -or $p.IsReadOnly)) -or $p.DiskNumber -ne $d.Number -or
        $p.Offset -ne $Partition.Offset -or $p.Size -ne $Partition.Size) { throw '目标分区身份或用途发生变化。' }
    return $p
}
function Get-AutoVolumeRoot($Mount,$Partition) {
    $p=Get-AutoPartition $Mount $Partition
    if ([string]$p.DriveLetter -notmatch '^[E-Z]$') { throw '虚拟分区没有可用的独立临时盘符。' }
    $verify=@(Get-Partition -DriveLetter $p.DriveLetter -ErrorAction Stop)
    if ($verify.Count -ne 1 -or $verify[0].DiskNumber -ne $Mount.DiskNumber -or $verify[0].Guid -ne $p.Guid) { throw '主机临时盘符归属已改变。' }
    return ([string]$p.DriveLetter+':\')
}
function New-AutoVolume($Mount,[long]$Size,[string]$Label,[ValidateSet('FAT32','NTFS')]$Fs) {
    $d=Assert-AutoVhdMount $Mount
    if ($d.PartitionStyle -ne 'GPT' -or $Size -lt 512MB) { throw '新磁盘的分区表或容量不符合预期。' }
    $p=New-Partition -DiskNumber $d.Number -Size $Size -AssignDriveLetter -ErrorAction Stop
    $current=Get-AutoPartition $Mount $p
    if ([guid]$current.GptType -ne [guid]'ebd0a0a2-b9e5-4433-87c0-68b6b72699c7') { throw '新分区类型异常，未格式化。' }
    Format-Volume -Partition $current -FileSystem $Fs -NewFileSystemLabel $Label -Confirm:$false -Force -ErrorAction Stop | Out-Null
    [void](Get-AutoVolumeRoot $Mount $p)
    return $p
}
function Initialize-AutoPartitions($Mount) {
    $disk=Assert-AutoVhdMount $Mount
    if ($disk.PartitionStyle -ne 'RAW' -or $null -eq $disk.NumberOfPartitions -or $disk.NumberOfPartitions -ne 0) { throw '暂存虚拟磁盘不为空，停止。' }
    Initialize-Disk -InputObject $disk -PartitionStyle GPT -Confirm:$false -ErrorAction Stop
    $disk=Assert-AutoVhdMount $Mount
    $msr='{e3c9e316-0b5c-4db8-817d-f92df00215ae}'
    $preset=@(Get-Partition -ErrorAction Stop | Where-Object DiskNumber -eq $disk.Number)
    if ($preset.Count -gt 1 -or ($preset.Count -and [guid]$preset[0].GptType -ne [guid]$msr)) { throw '新磁盘包含非预期的预置分区。' }
    # 先用基本数据类型取得临时盘符。引导文件和 WinRE 就绪后再改为各自的 GPT 类型。
    $efi=New-AutoVolume $Mount 512MB 'EFI' FAT32
    if (!$preset.Count) {
        $disk=Assert-AutoVhdMount $Mount
        New-Partition -DiskNumber $disk.Number -Size 16MB -GptType $msr -ErrorAction Stop | Out-Null
    }
    $disk=Assert-AutoVhdMount $Mount
    $osBytes=[long]([math]::Floor(($disk.LargestFreeExtent-2GB-4MB)/1MB)*1MB)
    if ($osBytes -lt 64GB) { throw '系统分区可用空间不足。' }
    $os=New-AutoVolume $Mount $osBytes 'Windows' NTFS
    $re=New-AutoVolume $Mount 2GB 'Recovery' NTFS
    return [pscustomobject]@{Efi=$efi;OS=$os;Recovery=$re}
}

function Assert-Win11OfflinePath([string]$Root,[string]$Relative,[switch]$CheckFile) {
    if ($Root -notmatch '^[E-Z]:\\\z' -or $Relative -notmatch '^[A-Za-z0-9._-]+(?:\\[A-Za-z0-9._-]+)*\z') { throw '离线文件路径不符合要求。' }
    $segments=$Relative.Split('\')
    if ('.' -in $segments -or '..' -in $segments) { throw '非预期相对路径。' }
    $p=$Root
    foreach ($item in $segments) {
        $p=[IO.Path]::Combine($p,$item)
        try { $attr=[IO.File]::GetAttributes($p) }
        catch [IO.DirectoryNotFoundException] { return }
        catch [IO.FileNotFoundException] { return }
        if ($attr -band 1024) { throw "映像包含意外的重解析点 $p，已停止。" }
    }
    if ($CheckFile) {
        if ($attr -band [IO.FileAttributes]::Directory) { throw "应答文件路径被目录占用 $Relative。" }
        return $true
    }
}
function Get-Win11ImageAnswers([string]$Root) {
    # 仅检查已部署到新 VHDX 的系统分区。由 Windows 按配置阶段和搜索顺序处理原文件。
    # 枚举阶段只检查路径。解析时禁止外部实体，日志只显示相对路径和处理结果。
    foreach ($relative in @(
        'Windows\Panther\Unattend\Unattend.xml'
        'Windows\Panther\Unattend\Autounattend.xml'
        'Windows\Panther\unattend.xml'
        'Windows\Panther\Autounattend.xml'
        'Windows\System32\Sysprep\unattend.xml'
        'Unattend.xml'
        'Autounattend.xml'
    )) {
        if (Assert-Win11OfflinePath $Root $relative -CheckFile) { $relative }
    }
}
function Read-Win11ImageAnswer([string]$Path) {
    # XML 仅限本次虚拟盘。禁用 DTD、外部资源和动态代码，不把 XML、解析异常或凭据写入日志。
    $settings=[Xml.XmlReaderSettings]::new()
    $settings.DtdProcessing=[Xml.DtdProcessing]::Prohibit
    $settings.XmlResolver=$null
    $settings.MaxCharactersInDocument=16MB
    $file=[IO.File]::OpenRead($Path)
    try {
        $reader=[Xml.XmlReader]::Create($file,$settings)
        try {
            $doc=[Xml.XmlDocument]::new()
            $doc.XmlResolver=$null
            $doc.PreserveWhitespace=$true
            $doc.Load($reader)
        } finally { $reader.Dispose() }
    } finally { $file.Dispose() }
    if ($doc.DocumentElement.LocalName -cne 'unattend' -or $doc.DocumentElement.NamespaceURI -cne 'urn:schemas-microsoft-com:unattend') {
        throw '无法识别应答文件格式。'
    }
    return $doc
}
function Get-Win11AnswerPlan([string]$Root,[string[]]$Answers) {
    # 仅修改本次新映像的单一有效应答。已处理、加域或审计配置不参与新装。
    $candidates=@()
    foreach ($relative in $Answers) {
        try { $doc=Read-Win11ImageAnswer ($Root+$relative) }
        catch { return 'Unknown' }
        $ns=[Xml.XmlNamespaceManager]::new($doc.NameTable)
        $ns.AddNamespace('u',$doc.DocumentElement.NamespaceURI)
        $pass=$doc.SelectNodes('/u:unattend/u:settings[@pass="oobeSystem"]',$ns)
        if ($pass.Count -gt 1 -or $doc.SelectSingleNode('//u:JoinDomain|//u:Provisioning|//u:Reseal/u:Mode[text()="Audit"]',$ns)) { return 'Unknown' }
        $shell=$doc.SelectNodes('/u:unattend/u:settings[@pass="oobeSystem"]/u:component[@name="Microsoft-Windows-Shell-Setup" and (@processorArchitecture="amd64" or not(@processorArchitecture))]',$ns)
        if ($shell.Count -gt 1) { return 'Unknown' }
        $locals=$doc.SelectNodes('//u:LocalAccount',$ns)
        if ($locals.Count -gt 1 -or ($locals.Count -and ($locals[0].SelectSingleNode('u:Name',$ns).InnerText -ine 'Administrator' -or
            !$doc.SelectSingleNode('/u:unattend/u:settings[@pass="oobeSystem"]/u:component[@name="Microsoft-Windows-Shell-Setup"]/u:UserAccounts/u:LocalAccounts/u:LocalAccount',$ns)))) {
            throw '应答中另有创建本地账户的命令。请使用仅预置内置 Administrator 的镜像，未切换系统盘。'
        }
        foreach ($auto in $doc.SelectNodes('//u:settings[@pass="oobeSystem" or @pass="specialize"]/u:component/u:AutoLogon',$ns)) {
            $user=([string]$auto.SelectSingleNode('u:Username',$ns).InnerText).Trim()
            $domain=([string]$auto.SelectSingleNode('u:Domain',$ns).InnerText).Trim()
            $computer=([string]$doc.SelectSingleNode('//u:ComputerName',$ns).InnerText).Trim()
            if ($user -notin '','Administrator','.\Administrator' -or $domain -notin '','.','localhost','%COMPUTERNAME%',$computer) {
                throw '镜像已有其他账户或域的自动登录设置。未覆盖，未切换系统盘。'
            }
        }
        # 识别空值和 SIM 隐藏的空值。应答无法证明离线 SAM 中的密码为空，安装前须确认镜像来源。
        foreach ($node in $doc.SelectNodes('//u:AdministratorPassword | //u:AutoLogon/u:Password | //u:LocalAccount/u:Password',$ns)) {
            $hidden=$node.SelectSingleNode('u:PlainText',$ns).InnerText -in 'false','0'
            $empty=[Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($node.LocalName))
            foreach ($val in $node.SelectNodes('u:Value',$ns)) {
                if ($val.InnerText.Length -and !($hidden -and $val.InnerText.Trim() -ceq $empty)) {
                    throw '镜像应答中已指定非空密码。请使用已确认空密码的 Administrator 镜像，未切换系统盘。'
                }
            }
        }
        if ($pass.Count) {
            if ($pass[0].GetAttribute('wasPassProcessed') -in 'true','1') { return 'Unknown' }
            $candidates+=$relative
        }
    }
    if ($candidates.Count -gt 1 -or (!$candidates.Count -and $Answers.Count -gt 1)) { return 'Unknown' }
    if ($candidates.Count) { return $candidates[0] }
    return $Answers[0]
}
function Add-Win11AnswerLogon([xml]$Document,[pscredential]$Credential) {
    # 只取所需模板节点，保留镜像的计算机名、语言、时区和已有命令。
    $template=[xml](New-Win11Answer $Credential 'en-US')
    $uri=$Document.DocumentElement.NamespaceURI
    $ns=[Xml.XmlNamespaceManager]::new($Document.NameTable)
    $ns.AddNamespace('u',$uri)
    $path='/u:unattend/u:settings[@pass="oobeSystem"]'
    $source=$template.SelectSingleNode($path+'/u:component[@name="Microsoft-Windows-Shell-Setup"]',$ns)
    $pass=$Document.SelectSingleNode($path,$ns)
    if (!$pass) {
        $pass=$Document.CreateElement('settings',$uri)
        $pass.SetAttribute('pass','oobeSystem')
        [void]$Document.DocumentElement.AppendChild($pass)
    }
    $shell=$pass.SelectSingleNode('u:component[@name="Microsoft-Windows-Shell-Setup" and (@processorArchitecture="amd64" or not(@processorArchitecture))]',$ns)
    if (!$shell) {
        $shell=$Document.ImportNode($source,$false)
        [void]$pass.AppendChild($shell)
    }
    if ($Document.FirstChild -is [Xml.XmlDeclaration]) { $Document.FirstChild.Encoding='utf-8' }
    # 保留所有已有向导选项，只补齐镜像未指定的自动化选项。
    $oobe=$shell.SelectSingleNode('u:OOBE',$ns)
    if (!$oobe) {
        $oobe=$Document.CreateElement('OOBE',$uri)
        [void]$shell.AppendChild($oobe)
    }
    foreach ($entry in $source.SelectNodes('u:OOBE/*',$ns)) {
        if (!$oobe.SelectSingleNode('u:'+$entry.LocalName,$ns)) { [void]$oobe.AppendChild($Document.ImportNode($entry,$true)) }
    }
    # 在 oobeSystem 处理内置账户，原有 FirstLogonCommands 保持原样。不要等到桌面出现再改密。
    if ($shell.SelectNodes('u:UserAccounts',$ns).Count -gt 1 -or
        $shell.SelectNodes('u:UserAccounts/u:AdministratorPassword',$ns).Count -gt 1 -or
        $shell.SelectNodes('u:AutoLogon',$ns).Count -gt 1) { throw '重复的登录配置。' }
    $accounts=$shell.SelectSingleNode('u:UserAccounts',$ns)
    if (!$accounts) { $accounts=$Document.CreateElement('UserAccounts',$uri); [void]$shell.AppendChild($accounts) }
    # 少数自制应答会重复声明同名的空密码 LocalAccount。内置用户使用专用节点，不再请求创建同名账户。
    $duplicate=$accounts.SelectSingleNode('u:LocalAccounts/u:LocalAccount',$ns)
    if ($duplicate) {
        if ($duplicate.SelectSingleNode('u:Name',$ns).InnerText -ine 'Administrator' -or $duplicate.ParentNode.SelectNodes('*').Count -ne 1) { throw '账户配置不唯一。' }
        [void]$accounts.RemoveChild($duplicate.ParentNode)
    }
    $old=$accounts.SelectSingleNode('u:AdministratorPassword',$ns)
    $admin=$Document.ImportNode($source.SelectSingleNode('u:UserAccounts/u:AdministratorPassword',$ns),$true)
    if ($old) { [void]$accounts.ReplaceChild($admin,$old) } else { [void]$accounts.AppendChild($admin) }
    $old=$shell.SelectSingleNode('u:AutoLogon',$ns)
    $auto=$Document.ImportNode($source.SelectSingleNode('u:AutoLogon',$ns),$true)
    if ($old) { [void]$shell.ReplaceChild($auto,$old) } else { [void]$shell.AppendChild($auto) }
    return $Document.OuterXml
}
function Set-Win11DeploymentAnswer($Stage,[string]$Root,$Selected) {
    $answers=@(Get-Win11ImageAnswers $Root)
    $Stage.ImageSetup=$true
    $relative='Windows\Panther\unattend.xml'
    if ($answers.Count) {
        Write-Info ("已检测到镜像自带应答文件  "+($answers -join '、'))
        $relative=Get-Win11AnswerPlan $Root $answers
        if ($relative -notin $answers) { throw '不能唯一确认可用于 Administrator 的应答文件。未切换系统盘。' }
        Assert-Win11OfflinePath $Root $relative
    }
    $credential=[pscredential]::new('.\Administrator',(Get-Win11InitialPassword))
    try {
        if ($answers.Count) {
            $doc=Read-Win11ImageAnswer ($Root+$relative)
            $originalXml=$doc.OuterXml
            $xml=Add-Win11AnswerLogon $doc $credential
        } else {
            $xml=New-Win11Answer $credential $Selected.Language
        }
    } catch { throw '无法安全准备 Administrator 安装应答，未切换系统盘。' }
    finally { $credential.Password.Dispose() }
    $Stage | Add-Member -NotePropertyName AdminAnswer -NotePropertyValue $relative -Force
    Write-Info '将在首次进入桌面前由 Windows 设置内置 Administrator 密码和自动登录。无需来宾文件复制或点击登录。'
    $answerPath=$Root+$relative
    Assert-Win11OfflinePath $Root $relative
    [void][IO.Directory]::CreateDirectory(([IO.Path]::GetDirectoryName($answerPath)))
    $writePath=$answerPath
    if ($answers.Count) { $writePath=$answerPath+'.'+[guid]::NewGuid().ToString('N')+'.tmp' }
    try {
        $buf=[Text.UTF8Encoding]::new($false).GetBytes($xml)
        # 应答文件在主机挂载期间也只允许 SYSTEM 和管理员访问。
        $acl=[Security.AccessControl.FileSecurity]::new()
        $acl.SetAccessRuleProtection($true,$false)
        foreach ($sid in 'S-1-5-18','S-1-5-32-544') {
            $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new([Security.Principal.SecurityIdentifier]::new($sid),'FullControl','Allow'))
        }
        $out=[IO.FileStream]::new($writePath,[IO.FileMode]::CreateNew,[Security.AccessControl.FileSystemRights]::Write,[IO.FileShare]::None,4096,[IO.FileOptions]::None,$acl)
        try { $out.Write($buf,0,$buf.Length); $out.Flush($true) }
        finally { $out.Dispose(); [Array]::Clear($buf,0,$buf.Length) }
        if ([IO.File]::ReadAllText($writePath) -cne $xml) { throw '写后核对不一致。' }
        if ($answers.Count) {
            # 仅在尚未切换的临时 VHDX 内原子替换，再收紧继承自原文件的权限。
            Assert-Win11OfflinePath $Root $relative
            if ((Get-Win11AnswerPlan $Root $answers) -ine $relative -or (Read-Win11ImageAnswer $answerPath).OuterXml -cne $originalXml -or
                (Read-Win11ImageAnswer $writePath).DocumentElement.LocalName -cne 'unattend') { throw '应答文件已变化。' }
            [IO.File]::Replace($writePath,$answerPath,[System.Management.Automation.Language.NullString]::Value)
            [IO.File]::SetAccessControl($answerPath,$acl)
            if ([IO.File]::ReadAllText($answerPath) -cne $xml) { throw '替换后应答文件核对失败。' }
        }
    } catch { throw '来宾首次登录配置写入或复核失败。' }
    finally { $xml=$null }
}
function Invoke-Win11Tool([ValidateSet('dism.exe','bcdboot.exe','reagentc.exe')][string]$Name,[string[]]$Options) {
    # 执行主机系统自带的部署工具。BCDBoot 必须显式指定新建的 EFI 分区。
    $file=Join-Path ([Environment]::SystemDirectory) $Name
    & $file @Options | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "$Name 执行失败，退出码 $LASTEXITCODE。未切换原系统盘。" }
}
function Write-Win11Image($Stage,[string]$Source,$Selected) {
    if ($Source -notmatch '^[A-Z]:\\sources\\install\.(wim|esd)\z' -or $Selected.Index -lt 1) { throw '安装映像来源或索引无效。' }
    if ((Get-EntryIdentity $Stage.Folder $true) -cne $Stage.FolderId -or
        !(Get-EntryIdentity $Stage.Path $false).StartsWith($Stage.FileId+'-')) { throw '暂存目录或文件已被替换。' }
    $mount=Mount-VHD -Path $Stage.Path -NoDriveLetter -PassThru -ErrorAction Stop
    try {
        if ($mount.Path -ine $Stage.Path -or $mount.DiskIdentifier -ne $Stage.DiskId) { throw '暂存盘挂载身份不符。' }
        Write-Step '正在新建的独立 VHDX 中准备 GPT、EFI、Windows 和恢复分区'
        $parts=Initialize-AutoPartitions $mount
        $win=Get-AutoVolumeRoot $mount $parts.OS
        Write-Step '正在离线应用 Windows 11 映像，可能需要数十分钟。请勿关闭主机、退出或移除安装介质'
        Invoke-Win11Tool 'dism.exe' @('/English','/Apply-Image',"/ImageFile:$Source",("/Index:"+$Selected.Index),"/ApplyDir:$win")
        $win=Get-AutoVolumeRoot $mount $parts.OS
        foreach ($f in 'Windows\System32\config\SYSTEM','Windows\System32\winload.efi','Windows\Boot\EFI\bootmgfw.efi') {
            Assert-Win11OfflinePath $win $f
            if (![IO.File]::Exists($win+$f)) { throw "映像缺少必要的启动文件 $f" }
        }
        # 在运行其他部署工具之前排除应答路径中的重解析点，写入前仍要重新检查。
        [void](Get-Win11ImageAnswers $win)
        Write-Step '配置虚拟机专用的 UEFI 引导'
        $efi=Get-AutoVolumeRoot $mount $parts.Efi
        if ($efi -ieq $win) { throw 'EFI 与系统分区不能相同。' }
        Invoke-Win11Tool 'bcdboot.exe' @(($win+'Windows'),'/s',$efi.Substring(0,2),'/f','UEFI')
        if (![IO.File]::Exists($efi+'EFI\Boot\bootx64.efi') -and [IO.File]::Exists($efi+'EFI\Microsoft\Boot\bootmgfw.efi')) {
            [void][IO.Directory]::CreateDirectory($efi+'EFI\Boot')
            [IO.File]::Copy(($efi+'EFI\Microsoft\Boot\bootmgfw.efi'),($efi+'EFI\Boot\bootx64.efi'),$false)
        }
        foreach ($f in 'EFI\Microsoft\Boot\BCD','EFI\Boot\bootx64.efi') {
            if (![IO.File]::Exists($efi+$f)) { throw "EFI 引导验证未通过 $f。" }
        }
        $p=Get-AutoPartition $mount $parts.Efi
        Set-Partition -InputObject $p -GptType '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}' -ErrorAction Stop
        $win=Get-AutoVolumeRoot $mount $parts.OS
        # 精简映像可能不包含 WinRE。保留恢复分区以供日后配置，启动文件仍须齐全。
        $winre='Windows\System32\Recovery\Winre.wim'
        Assert-Win11OfflinePath $win $winre
        if ([IO.File]::Exists($win+$winre)) {
            $re=Get-AutoVolumeRoot $mount $parts.Recovery
            $rePath=$re+'Recovery\WindowsRE'
            [void][IO.Directory]::CreateDirectory($rePath)
            [IO.File]::Copy(($win+$winre),($rePath+'\Winre.wim'),$false)
            Invoke-Win11Tool 'reagentc.exe' @('/Setreimage','/Path',$rePath,'/Target',($win+'Windows'))
        } else {
            Write-Note '此映像未包含 Winre.wim，保留恢复分区并继续安装。本次不会配置 Windows 恢复环境。'
        }
        $p=Get-AutoPartition $mount $parts.Recovery
        Set-Partition -InputObject $p -NoDefaultDriveLetter $true -ErrorAction Stop
        $p=Get-AutoPartition $mount $parts.Recovery
        Set-Partition -InputObject $p -GptType '{de94bba4-06d1-4d40-a16a-bfd50179d6ac}' -ErrorAction Stop
        if ([guid](Get-AutoPartition $mount $parts.Efi -TypeCheck).GptType -ne [guid]'c12a7328-f81f-11d2-ba4b-00a0c93ec93b' -or
            [guid](Get-AutoPartition $mount $parts.Recovery -TypeCheck).GptType -ne [guid]'de94bba4-06d1-4d40-a16a-bfd50179d6ac') { throw 'EFI 或恢复分区类型回读失败。' }
        $win=Get-AutoVolumeRoot $mount $parts.OS
        Set-Win11DeploymentAnswer $Stage $win $Selected
    } finally { Dismount-AutoVhd $mount }
    $vhd=Get-VHD -Path $Stage.Path -ErrorAction Stop
    if ($vhd.Attached -or $vhd.DiskIdentifier -ne $Stage.DiskId -or !(Test-VHD -Path $Stage.Path -ErrorAction Stop)) { throw '部署后的虚拟磁盘校验失败。' }
    $Stage.Ready=Get-EntryIdentity $Stage.Path $false
    if (!$Stage.Ready.StartsWith($Stage.FileId+'-')) { throw '应用映像后文件身份改变。' }
    Write-Ok '离线系统映像、UEFI 引导和应答文件已就绪。'
}

# 仅通过 PowerShell Direct 发往已核实的受管来宾。首次设置及旧版升级使用同一段代码。
function Get-Win11LogonCommand {
    return {
        param([pscredential]$Account,[bool]$ConfigureOnly,[guid]$ExpectedVm,[string]$Supplement,[bool]$Linked,[bool]$FinishSetup,[string]$BindingSid,[bool]$AdminBound)
        $ErrorActionPreference='Stop'
        $key=$null
        try {
            $me=[Security.Principal.WindowsIdentity]::GetCurrent()
            $system=Get-CimInstance Win32_ComputerSystem
            $machine=[string]$system.Name
            $user=($Account.UserName -split '\\')[-1]
            $owner=$machine+'\'+$user
            # 新装只认本地内置账户。旧版 ClaudeAdmin 和手动绑定仍保留各自的验证条件。
            $builtin=(!$Linked -and $Supplement -and $Account.UserName -ieq '.\Administrator')
            if (!$Account -or !$Account.Password.Length -or $Account.UserName -notin $owner,('.\'+$user) -or
                $env:COMPUTERNAME -ine $machine -or $system.PartOfDomain -or $me.Name -ine $owner -or
                $system.Model -ine 'Virtual Machine' -or !$ExpectedVm -or $ExpectedVm -eq [guid]::Empty -or
                ($builtin -and $me.User.Value -notmatch '^S-1-5-21-(?:[0-9]{1,10}-){3}500\z') -or
                (!$Linked -and !$builtin -and ($user -ine 'ClaudeAdmin' -or $Account.Password.Length -lt 20)) -or
                ($BindingSid -and (!$Linked -or $me.User.Value -ne $BindingSid -or $system.UserName -ine $owner)) -or
                ($Linked -and (!$ConfigureOnly -or ($system.UserName -and $system.UserName -ine $owner))) -or
                !([Security.Principal.WindowsPrincipal]::new($me)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
                return 'LOGON_TARGET_REFUSED'
            }
            $params=Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Virtual Machine\Guest\Parameters' -ErrorAction SilentlyContinue
            if ($params.VirtualMachineId -and ($params.VirtualMachineId -as [guid]) -ne $ExpectedVm) { return 'LOGON_TARGET_REFUSED' }
            $setup=Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\Setup'
            if ($setup.OOBEInProgress -eq 1 -or $setup.SystemSetupInProgress -eq 1) { return 'SETUP_BUSY' }
            if ($builtin -and $system.UserName -and $system.UserName -ine $owner) { return 'LOGON_TARGET_REFUSED' }
            if ($builtin -and !$system.UserName) {
                $state=Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Setup\State' -ErrorAction SilentlyContinue
                if ($state.ImageState -ne 'IMAGE_STATE_COMPLETE') { return 'SETUP_BUSY' }
            }
            # 首轮只核验身份。即使登录通知挡住桌面，也先让主机加密保存绑定。
            if ($builtin -and !$AdminBound) { return 'ADMIN_VERIFIED' }
            $notice=Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'
            $visible='[^\s\p{Cf}\x00]'
            $noticeNames=@('legalnoticecaption','legalnoticetext' | Where-Object { ($notice.$_ -join '') -match $visible })
            if ($noticeNames.Count -and !$builtin) { return 'LOGON_POLICY' }
            if ($FinishSetup) {
                if (!$ConfigureOnly -or !$Supplement -or $Linked) { return 'LOGON_TARGET_REFUSED' }
                $state=Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Setup\State' -ErrorAction SilentlyContinue
                if ($state.ImageState -ne 'IMAGE_STATE_COMPLETE' -or $system.UserName) { return 'SETUP_BUSY' }
            }
            if (!$ConfigureOnly) {
                if ($builtin -and !$system.UserName) {
                    if ($noticeNames.Count) { return 'NOTICE_PENDING' }
                    return 'SIGNIN_PENDING'
                }
                if ($Supplement -and !$system.UserName) {
                    $state=Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Setup\State' -ErrorAction SilentlyContinue
                    if ($state.ImageState -eq 'IMAGE_STATE_COMPLETE') { return 'SIGNIN_PENDING' }
                }
                if ($system.UserName -ine $me.Name) { return 'SETUP_BUSY' }
                $shells=@(Get-CimInstance Win32_Process -Filter "Name='explorer.exe'" | Where-Object {
                    $_.SessionId -gt 0 -and (Invoke-CimMethod -InputObject $_ -MethodName GetOwnerSid).Sid -eq $me.User.Value
                })
                if (!$shells.Count) { return 'SETUP_BUSY' }
            }
            if (!$Linked -and !$Supplement -and (Test-Path -LiteralPath "$env:SystemRoot\Panther\unattend.xml")) { return 'DESKTOP_CLEANUP_PENDING' }
            if ($Supplement) {
                # Windows 会清除缓存中的登录数据，但高优先级目录中的原始副本也可能仍有安装密码。
                # 仅清除本次生成的两个编码值，保留镜像账户、脚本、其他设置及文件本身。
                if ($Linked -or $Supplement -notmatch '^(?:(?:Windows\\Panther\\(?:Unattend\\)?)?(?:Auto)?Unattend|Windows\\System32\\Sysprep\\Unattend)\.xml\z') { return 'LOGON_TARGET_REFUSED' }
                # 安装应答始终由原预设生成，来宾实际密码首字母不同也要清理原编码。
                $answerPassword=$Account.GetNetworkCredential().Password
                if ($builtin) { $answerPassword=$answerPassword.ToLowerInvariant() }
                $raw=[Text.Encoding]::Unicode.GetBytes($answerPassword+'Password')
                try { $encoded=[Convert]::ToBase64String($raw) } finally { [Array]::Clear($raw,0,$raw.Length) }
                if ($builtin) {
                    $raw=[Text.Encoding]::Unicode.GetBytes($answerPassword+'AdministratorPassword')
                    try { $adminEncoded=[Convert]::ToBase64String($raw) } finally { [Array]::Clear($raw,0,$raw.Length) }
                }
                $answerPassword=$null
                try {
                    foreach ($relative in @($Supplement,'Windows\Panther\unattend.xml') | Select-Object -Unique) {
                        $path=$env:SystemDrive+'\'
                        $missing=$false
                        foreach ($segment in $relative.Split('\')) {
                            $path=[IO.Path]::Combine($path,$segment)
                            try { $attr=[IO.File]::GetAttributes($path) }
                            catch [IO.DirectoryNotFoundException] { $missing=$true; break }
                            catch [IO.FileNotFoundException] { $missing=$true; break }
                            if ($attr -band [IO.FileAttributes]::ReparsePoint) { return 'LOGON_TARGET_REFUSED' }
                        }
                        if ($missing) { continue }
                        $opts=[Xml.XmlReaderSettings]::new()
                        $opts.DtdProcessing=[Xml.DtdProcessing]::Prohibit
                        $opts.XmlResolver=$null
                        $opts.MaxCharactersInDocument=16MB
                        $opts.CloseInput=$true
                        $inputStream=[IO.File]::OpenRead($path)
                        try { $reader=[Xml.XmlReader]::Create($inputStream,$opts) }
                        catch { $inputStream.Dispose(); throw }
                        try {
                            $xml=[Xml.XmlDocument]::new()
                            $xml.XmlResolver=$null
                            $xml.PreserveWhitespace=$true
                            $xml.Load($reader)
                        } finally { $reader.Dispose() }
                        $ns=[Xml.XmlNamespaceManager]::new($xml.NameTable)
                        $ns.AddNamespace('u','urn:schemas-microsoft-com:unattend')
                        $changed=$false
                        $xpath='//u:LocalAccount[u:Name="ClaudeAdmin"]/u:Password/u:Value | //u:AutoLogon[u:Username="ClaudeAdmin"]/u:Password/u:Value'
                        if ($builtin) { $xpath='//u:UserAccounts/u:AdministratorPassword/u:Value | //u:AutoLogon[u:Username="Administrator"]/u:Password/u:Value' }
                        foreach ($node in $xml.SelectNodes($xpath,$ns)) {
                            $expected=$encoded
                            if ($builtin -and $node.ParentNode.LocalName -ceq 'AdministratorPassword') { $expected=$adminEncoded }
                            if ($node.InnerText.Trim() -ceq $expected) { $node.InnerText=''; $changed=$true }
                        }
                        if ($changed) {
                            $tmp=$path+'.'+[guid]::NewGuid().ToString('N')+'.tmp'
                            try {
                                $acl=[IO.File]::GetAccessControl($path)
                                $stream=[IO.FileStream]::new($tmp,[IO.FileMode]::CreateNew,[Security.AccessControl.FileSystemRights]::Write,[IO.FileShare]::None,4096,[IO.FileOptions]::None,$acl)
                                try { $xml.Save($stream); $stream.Flush($true) } finally { $stream.Dispose() }
                                [IO.File]::Replace($tmp,$path,[System.Management.Automation.Language.NullString]::Value)
                            } finally { if ([IO.File]::Exists($tmp)) { [IO.File]::Delete($tmp) } }
                        }
                    }
                } catch { return 'DESKTOP_CLEANUP_PENDING' }
                finally { $encoded=$null; $adminEncoded=$null; $expected=$null; $xml=$null }
            }
            $key=[Microsoft.Win32.Registry]::LocalMachine.OpenSubKey('SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon',$true)
            if (!$key) { return 'LOGON_WRITE_FAILED' }
            $prior=[string]$key.GetValue('DefaultUserName','')
            $domain=[string]$key.GetValue('DefaultDomainName','')
            if (($key.GetValue('AutoAdminLogon') -eq '1' -or $key.GetValueNames() -contains 'DefaultPassword') -and
                ($prior -notin '',$user,$owner,('.\'+$user) -or $domain -notin '','.',$machine)) {
                return 'LOGON_CONFLICT'
            }

            if ($noticeNames.Count) {
                # 仅限已绑定的本次独立来宾内置账户。先逐项备份和回读，绝不覆盖先前的不同内容。
                if (!$builtin -or !$AdminBound) { return 'LOGON_POLICY' }
                $policy=$null; $backup=$null; $changedNames=@()
                try {
                    $policy=[Microsoft.Win32.Registry]::LocalMachine.OpenSubKey('SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System',$true)
                    $backup=[Microsoft.Win32.Registry]::LocalMachine.CreateSubKey("SOFTWARE\ClaudeSetup5\LogonNotice\$ExpectedVm")
                    foreach ($name in $noticeNames) {
                        $kind=$policy.GetValueKind($name)
                        if ($kind -notin 'String','MultiString') { return 'NOTICE_FAILED' }
                        if ($backup.GetValueNames() -notcontains $name) { $backup.SetValue($name,$notice.$name,$kind) }
                    }
                    $backup.Flush()
                    foreach ($name in $noticeNames) {
                        if ($backup.GetValueKind($name) -ne $policy.GetValueKind($name) -or
                            ($backup.GetValue($name) -join [char]0) -cne ($notice.$name -join [char]0) -or
                            ($policy.GetValue($name) -join [char]0) -cne ($notice.$name -join [char]0)) { return 'NOTICE_FAILED' }
                    }
                    foreach ($name in $noticeNames) {
                        $policy.SetValue($name,'',[Microsoft.Win32.RegistryValueKind]::String)
                        $changedNames+=$name
                    }
                    $policy.Flush()
                    foreach ($name in 'legalnoticecaption','legalnoticetext') {
                        if (($policy.GetValue($name) -join '') -match $visible) { throw 'NOTICE_FAILED' }
                    }
                    'NOTICE_CLEARED'
                } catch {
                    foreach ($name in $changedNames) {
                        try { if (!$policy.GetValue($name)) { $policy.SetValue($name,$backup.GetValue($name),$backup.GetValueKind($name)) } } catch {}
                    }
                    return 'NOTICE_FAILED'
                } finally {
                    if ($backup) { $backup.Dispose() }
                    if ($policy) { $policy.Dispose() }
                }
            }
            # 仅写入本机 Winlogon 专用 LSA 机密。密码不进入命令行、日志或 Winlogon 明文值。
            if (!('ClaudeSetup511.ConsoleLogon' -as [type])) {
                Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Security;
namespace ClaudeSetup511 {
    public static class ConsoleLogon {
        [StructLayout(LayoutKind.Sequential)]
        private struct Attributes {
            public uint Length;
            public IntPtr RootDirectory, ObjectName;
            public uint Flags;
            public IntPtr SecurityDescriptor, SecurityQualityOfService;
        }
        [StructLayout(LayoutKind.Sequential)]
        private struct Text {
            public ushort Length, MaximumLength;
            public IntPtr Buffer;
        }
        [DllImport("advapi32.dll", ExactSpelling=true)]
        private static extern uint LsaOpenPolicy(IntPtr system, ref Attributes attributes, uint access, out IntPtr policy);
        [DllImport("advapi32.dll", ExactSpelling=true)]
        private static extern uint LsaStorePrivateData(IntPtr policy, ref Text key, ref Text data);
        [DllImport("advapi32.dll", ExactSpelling=true)]
        private static extern uint LsaClose(IntPtr policy);
        [DllImport("advapi32.dll", ExactSpelling=true)]
        private static extern uint LsaNtStatusToWinError(uint status);
        private static void Check(uint status) {
            if (status != 0) throw new Win32Exception((int)LsaNtStatusToWinError(status));
        }
        public static void Store(SecureString password) {
            if (password == null || password.Length == 0 || password.Length > 256)
                throw new ArgumentException("Invalid managed credential");
            const string name="DefaultPassword";
            Attributes oa=new Attributes();
            oa.Length=(uint)Marshal.SizeOf(typeof(Attributes));
            Text key=new Text(), data=new Text();
            IntPtr policy=IntPtr.Zero;
            try {
                Check(LsaOpenPolicy(IntPtr.Zero,ref oa,0x20u,out policy)); // POLICY_CREATE_SECRET
                key.Length=(ushort)(name.Length*2);
                key.MaximumLength=(ushort)(key.Length+2);
                key.Buffer=Marshal.StringToHGlobalUni(name);
                data.Length=(ushort)(password.Length*2);
                data.MaximumLength=(ushort)(data.Length+2);
                data.Buffer=Marshal.SecureStringToGlobalAllocUnicode(password);
                Check(LsaStorePrivateData(policy,ref key,ref data));
            } finally {
                if (data.Buffer!=IntPtr.Zero) Marshal.ZeroFreeGlobalAllocUnicode(data.Buffer);
                if (key.Buffer!=IntPtr.Zero) Marshal.FreeHGlobal(key.Buffer);
                if (policy!=IntPtr.Zero) LsaClose(policy);
            }
        }
    }
}
'@ -ErrorAction Stop
            }
            [ClaudeSetup511.ConsoleLogon]::Store($Account.Password)
            $stringKind=[Microsoft.Win32.RegistryValueKind]::String
            $key.DeleteValue('DefaultPassword',$false)
            $key.DeleteValue('AutoLogonCount',$false)
            $key.SetValue('DefaultUserName',$user,$stringKind)
            $key.SetValue('DefaultDomainName',$machine,$stringKind)
            $key.SetValue('AutoAdminLogon','1',$stringKind)
            $key.Flush()
            if ($key.GetValue('AutoAdminLogon') -ne '1' -or $key.GetValue('DefaultUserName') -ine $user -or
                $key.GetValue('DefaultDomainName') -ine $machine -or $key.GetValueNames() -contains 'DefaultPassword' -or
                $key.GetValueNames() -contains 'AutoLogonCount') { return 'LOGON_WRITE_FAILED' }
            if ($FinishSetup) {
                # 只在本次新装、系统已经完成设置且确实停在登录页时请求一次正常重启。
                # 既有虚拟机、已登录或断开的用户、检查不确定时均不重启。
                try {
                    $setup=Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\Setup'
                    if ($setup.OOBEInProgress -eq 1 -or $setup.SystemSetupInProgress -eq 1 -or
                        (Get-CimInstance Win32_ComputerSystem).UserName -or
                        @(Get-CimInstance Win32_Process -Filter "Name='explorer.exe'").Count -or
                        !@(Get-CimInstance Win32_Process -Filter "Name='LogonUI.exe'").Count) { return 'LOGON_CONFIGURED' }
                    foreach ($session in @(Get-CimInstance Win32_LogonSession -Filter 'LogonType=2 OR LogonType=10 OR LogonType=11')) {
                        $owners=@(Get-CimAssociatedInstance -InputObject $session -Association Win32_LoggedOnUser)
                        if (!$owners.Count) { return 'LOGON_CONFIGURED' }
                        foreach ($principal in $owners) {
                            # Windows 的桌面窗口管理器和字体驱动器也有交互式系统会话。
                            if ($principal.SID -notmatch '^S-1-5-(90|96)-') { return 'LOGON_CONFIGURED' }
                        }
                    }
                    $os=Get-CimInstance Win32_OperatingSystem
                    if ((Get-CimInstance Win32_ComputerSystem).UserName) { return 'LOGON_CONFIGURED' }
                    $request=Invoke-CimMethod -InputObject $os -MethodName Win32Shutdown -Arguments @{Flags=[int]2;Reserved=[int]0}
                    if ($null -ne $request.ReturnValue -and $request.ReturnValue -eq 0) { return 'RESTART_REQUESTED' }
                } catch { return 'LOGON_CONFIGURED' }
            }
            if ($ConfigureOnly) { return 'LOGON_CONFIGURED' }
            return 'DESKTOP_READY'
        } catch { return 'LOGON_WRITE_FAILED' }
        finally { if ($key) { $key.Dispose() } }
    }
}
function Write-Win11Wait($Clock,[string]$Phase) {
    # 文本进度同时进入主机日志。Windows 不提供首次登录完成百分比。
    Write-Info ('[{0:mm\:ss} / 40:00] {1}' -f $Clock.Elapsed,$Phase)
}
function Test-Win11Desktop([guid]$VmId,[pscredential]$Credential,[switch]$ConfigureOnly,[string]$Supplement,[switch]$Linked,[switch]$FinishSetup,[string]$BindingSid,[switch]$AdminBound,$Clock) {
    # 身份验证和参数均使用 PSCredential。仅向该 VMId 发送，来宾只返回状态码。
    $job=$null; $failure=''
    try {
        if (!$Credential -or $VmId -eq [guid]::Empty) { return 'LOGON_TARGET_REFUSED' }
        $job=Invoke-Command -VMId $VmId -Credential $Credential -AsJob -ErrorAction Stop -ScriptBlock (Get-Win11LogonCommand) -ArgumentList @($Credential,[bool]$ConfigureOnly,$VmId,$Supplement,[bool]$Linked,[bool]$FinishSetup,$BindingSid,[bool]$AdminBound)
        for ($wait=5;$wait -le 45;$wait+=5) {
            $done=Wait-Job -Job $job -Timeout 5 -ErrorAction Stop
            if ($done) { break }
            if ($Clock) { Write-Win11Wait $Clock "等待 PowerShell Direct 返回结果，本次已等 $wait / 45 秒。" }
            else { Write-Info "等待 PowerShell Direct 返回结果，本次已等 $wait / 45 秒。" }
        }
        if ($done -and $job.State -eq 'Completed') {
            $state=@(Receive-Job -Job $job -ErrorAction Stop)
            if ($AdminBound -and $state.Count -eq 2 -and $state[0] -ceq 'NOTICE_CLEARED') {
                Write-Ok "已备份并清空来宾登录通知，回读通过。备份位于来宾 HKLM\SOFTWARE\ClaudeSetup5\LogonNotice\$VmId"
                $state=@($state[1])
            }
            if ($state.Count -eq 1 -and $state[0] -in 'ADMIN_VERIFIED','NOTICE_FAILED','NOTICE_PENDING','DESKTOP_READY','DESKTOP_CLEANUP_PENDING','SETUP_BUSY','LOGON_CONFIGURED',
                'LOGON_TARGET_REFUSED','LOGON_CONFLICT','LOGON_WRITE_FAILED','LOGON_POLICY','SIGNIN_PENDING','RESTART_REQUESTED') { return $state[0] }
        }
        if ($done -and $job.State -eq 'Failed' -and $Supplement -and $Credential.UserName -ieq '.\Administrator') {
            $failure=(@($job.JobStateInfo.Reason.Message) + @($job.ChildJobs | ForEach-Object { $_.JobStateInfo.Reason.Message; $_.Error.Exception.Message })) -join ' '
        }
    } catch { $failure=$_.Exception.Message }
    finally { if ($job) { Remove-Job -Job $job -Force -ErrorAction SilentlyContinue } }
    if ($Supplement -and $Credential.UserName -ieq '.\Administrator') {
        if ($failure -match '0x80070775|locked out|[账帐]户.*锁定|[账帐]号.*锁定') { return 'LOGON_LOCKED' }
        if ($failure -match '0x8007052e|0x80070056|invalid credentials?|credentials? (?:is |are )?(?:invalid|incorrect)|password (?:is )?incorrect|incorrect password|密码(?:不正确|错误|有误)|(?:提供的)?凭据(?:为|是)?(?:无效|错误)') { return 'LOGON_BAD_PASSWORD' }
        if ($failure -match 'logon failure|credential.*rejected|authentication failed|登录失败|用户名或密码|凭据.*拒绝|身份验证失败') { return 'LOGON_AUTH_FAILED' }
    }
}
function Assert-Win11LogonResult([string]$Status) {
    switch ($Status) {
        'LOGON_LOCKED' { throw 'Administrator 已锁定，已停止核验。请等待账户解锁后再试。' }
        'LOGON_BAD_PASSWORD' { throw 'Administrator 密码未通过验证，已停止尝试。未重置来宾密码。' }
        'LOGON_AUTH_FAILED' { throw 'Administrator 身份验证失败，未继续尝试密码。请核对来宾账户状态和 PowerShell Direct 服务。' }
        'NOTICE_FAILED' { throw 'Administrator 已绑定，来宾登录通知备份或清空未通过检查。请检查来宾 HKLM\SOFTWARE\ClaudeSetup5\LogonNotice 和本地策略，再用 5 → 19 → 1 继续。' }
        'LOGON_POLICY' { throw '来宾要求显示登录通知，已保留系统策略，无法启用无人值守登录。' }
        'LOGON_TARGET_REFUSED' { throw '来宾计算机、工作组、本地账户或权限不符合预期，未更改自动登录。' }
        'LOGON_CONFLICT' { throw '来宾已有其他账户的自动登录配置，未覆盖。' }
        'LOGON_WRITE_FAILED' { throw '未能在来宾中保存或核实自动登录设置。请检查来宾管理员权限及系统策略，再用 5 → 19 重试。不会改用明文密码。' }
    }
}
function Get-Win11LogonTarget([guid]$VmId,$Record) {
    if ($Guest -or !$Record -or $VmId -eq [guid]::Empty) {
        throw '需要安装这台虚拟机的主机账户所保存的无人值守安装记录。'
    }
    # 一次连接会多次核对同一目标。30 秒内已完整核对过且仍在运行时，只复核标识、标记和状态。
    $seen=$script:LogonTargetSeen
    if ($seen -and $seen.VmId -eq $VmId -and $seen.Disk -eq $Record.Disk -and $seen.Clock.Elapsed.TotalSeconds -lt 30) {
        $now=Get-VM -Id $VmId -ErrorAction Stop
        if ($now.Name -ceq $HvName -and $now.Notes -ceq ('ClaudeSetup/5 '+$now.Id) -and $now.State -eq 'Running') { return $now }
    }
    $script:LogonTargetSeen=$null
    $now=Get-ManagedVM -SkipMedia
    $drives=@(Get-VMHardDiskDrive -VM $now -ErrorAction Stop)
    if ($now.Id -ne $VmId -or $drives.Count -ne 1 -or $drives[0].Path -ine $OsDisk -or
        (Get-VHD -Path $OsDisk -ErrorAction Stop).DiskIdentifier -ne $Record.Disk -or
        $now.State -notin 'Off','Running' -or @(Get-VMSnapshot -VM $now -ErrorAction Stop).Count) {
        throw '虚拟机、系统盘或检查点状态不符合安装记录，未发送凭据。'
    }
    Assert-BootSecurity $now
    if ($now.State -eq 'Running') { $script:LogonTargetSeen=@{VmId=$VmId;Disk=$Record.Disk;Clock=[Diagnostics.Stopwatch]::StartNew()} }
    return $now
}
# 仅主机部署使用。不要分发含预设密码的主机脚本。
function Get-Win11InitialPassword([switch]$Alternate) {
    if ($Guest) { throw '预设密码仅供主机使用。' }
    return ConvertTo-SecureString $(if ($Alternate) { 'Csulablab' } else { 'csulablab' }) -AsPlainText -Force # HostOnlyPassword
}
# 两种来宾副本都移除主机密码行。先核实原件，再按实际发送的字节校验副本。
function Get-GuestScriptHash([string]$CopyTo) {
    $handle=Open-VerifiedScript $PSCommandPath $script:MainSha
    if (!$handle) { throw '主脚本已改变，请重新打开。' }
    try { $body=[IO.File]::ReadAllText($PSCommandPath) }
    finally { $handle.Dispose() }
    $pattern='(?m)^    return ConvertTo-SecureString [^\r\n]* # HostOnlyPassword(?=\r?$)'
    if ([regex]::Matches($body,$pattern).Count -ne 1) { throw '无法确认主机密码行，未传送脚本。' }
    $body=[regex]::Replace($body,$pattern,"    throw '来宾副本不含主机密码。'")
    $bytes=[Text.Encoding]::UTF8.GetBytes([char]0xfeff+$body)
    $sha=[Security.Cryptography.SHA256]::Create()
    try { $hash=[BitConverter]::ToString($sha.ComputeHash($bytes)).Replace('-','') }
    finally { $sha.Dispose() }
    if ($CopyTo) {
        $stream=[IO.File]::Open($CopyTo,'CreateNew','Write','None')
        try { $stream.Write($bytes,0,$bytes.Length) } finally { $stream.Dispose() }
    }
    return $hash
}
function Get-Win11PairTitle([string]$Token) {
    return 'Claude-绑定-'+$Token.Substring(0,8)
}
# 仅回传当前控制台账户的本地身份、一次性公钥和处理结果。
function Invoke-Win11GuestPair {
    $automatic=($Action -eq 'GuestBindAuto')
    $link=$null
    if ($Guest -and $automatic -and $PSCommandPath -match '^C:\\Windows\\ClaudeBind-([a-f0-9]{32})\.ps1\z') {
        $token=$Matches[1]
        $until=[datetime]::UtcNow.AddMinutes(8).Ticks
        $tag='ClaudeBind-'+$token
    } elseif ($Guest -and !$automatic -and $PSCommandPath -match '^C:\\Program Files\\ClaudeBind-([a-f0-9]{32})-([a-f0-9]{32})-([0-9]{18})\.ps1\z') {
        $vmId=[guid]$Matches[1]
        $token=$Matches[2]
        $until=[long]$Matches[3]
        $tag='ClaudeBind-'+$token
        $link='C:\Users\Public\Desktop\'+(Get-Win11PairTitle $token)+'.lnk'
    } else { throw '请从主机发起本次绑定。' }
    $packet=$PSCommandPath+'.bin'
    $kvp=$null; $rsa=$null; $posted=$false; $duplicate=$false
    try {
        if ([datetime]::UtcNow.Ticks -ge $until) { throw '此次绑定已过期，请从主机重新发起。' }
        $me=[Security.Principal.WindowsIdentity]::GetCurrent()
        $sid=$me.User.Value
        if ($automatic) {
            # 首次登录命令可早于桌面与集成服务。只等待当前管理员本人的交互桌面。
            if (!(Test-IsAdmin) -or $me.IsSystem -or $sid -notmatch '^S-1-5-21-') { throw '首次登录账户不是本地管理员。' }
            $stop=[datetime]::UtcNow.AddMinutes(5)
            do {
                $params=Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Virtual Machine\Guest\Parameters' -ErrorAction SilentlyContinue
                $vmId=$params.VirtualMachineId -as [guid]
                $setup=Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\Setup'
                $session=[Diagnostics.Process]::GetCurrentProcess().SessionId
                if ($vmId -and $vmId -ne [guid]::Empty -and $params.VirtualMachineName -ieq 'ClaudeDesk' -and
                    !$setup.OOBEInProgress -and !$setup.SystemSetupInProgress -and
                    (Get-CimInstance Win32_ComputerSystem).UserName -ieq $me.Name -and
                    (Get-Process explorer -ErrorAction SilentlyContinue | Where-Object SessionId -eq $session)) { break }
                if ([datetime]::UtcNow -ge $stop) { throw '来宾首次登录环境未就绪。' }
                Start-Sleep -Seconds 2
            } while ($true)
            $tag+='-'+$vmId.ToString('N')
        }
        $pc=Get-CimInstance Win32_ComputerSystem
        $params=Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Virtual Machine\Guest\Parameters'
        $local=Get-LocalUser -SID $me.User -ErrorAction Stop
        $session=[Diagnostics.Process]::GetCurrentProcess().SessionId
        if (($params.VirtualMachineId -as [guid]) -ne $vmId -or $params.VirtualMachineName -ine 'ClaudeDesk' -or
            $pc.PartOfDomain -or $pc.Model -ine 'Virtual Machine' -or $pc.UserName -ine $me.Name -or
            $me.Name -ine ($pc.Name+'\'+$local.Name) -or !$local.Enabled -or $local.PrincipalSource -ne 'Local' -or
            $local.Name -notmatch '^[\p{L}\p{N}._ -]{1,20}\z' -or $session -le 0 -or
            !(Get-Process explorer -ErrorAction SilentlyContinue | Where-Object SessionId -eq $session)) {
            throw '请用虚拟机基本会话中已登录的本地管理员确认，不能切换账户提权。主机按 0 停止等待。'
        }
        $kvp=[Microsoft.Win32.Registry]::LocalMachine.OpenSubKey('SOFTWARE\Microsoft\Virtual Machine\Guest',$true)
        if (!$kvp) { throw '来宾数据交换不可用。' }
        if ($null -ne $kvp.GetValue($tag)) { $duplicate=$true; throw '本次绑定已打开，请返回原窗口。' }
        Write-Step "绑定当前账户  |  $($me.Name)"
        if ($automatic) {
            # 仅在当前用户的交互式桌面执行，不更换用户，不尝试登录或重置已有密码。
            $mode='1'
            Write-Info '正在完成首次登录绑定。Windows 仅允许空密码账户添加预设密码。'
        } else {
            Write-Note '确认后主机会加密保存凭据并启用开机自动登录。仅在信任此主机时继续。'
            Write-Info '平时只需点“登录”时，可选 1 或 2。Windows 会核对原密码，已有密码不会被覆盖。'
            Write-Info '1  当前为空密码，自动生成密码并绑定'
            Write-Info '2  当前为空密码，在主机输入一次新密码'
            Write-Info '3  已有密码，在主机输入一次当前密码'
            Write-Info '0  取消'
            $mode=Read-Host '选择编号'
        }
        if ($mode -notin '1','2','3' -or [datetime]::UtcNow.Ticks -ge $until) {
            $kvp.SetValue($tag,'CANCEL'); $posted=$true; return
        }
        $public=''
        if ($mode -ne '3') {
            $rsa=[Security.Cryptography.RSACng]::new(2048)
            $public=[Convert]::ToBase64String($rsa.ExportParameters($false).Modulus)
        }
        $kvp.SetValue($tag,("$mode|"+$local.Name+"|$sid|$public"))
        $posted=$true
        Write-Info '已识别当前用户，请返回主机完成绑定。'
        if ($mode -eq '3') { return }
        while ([datetime]::UtcNow.Ticks -lt $until -and ![IO.File]::Exists($packet)) { Start-Sleep -Milliseconds 500 }
        if ([datetime]::UtcNow.Ticks -ge $until) { throw '等待主机确认超时，未添加密码。' }
        for ($i=0;$i -lt 20;$i++) {
            if (([IO.FileInfo]::new($packet)).Length -eq 256) { break }
            Start-Sleep -Milliseconds 150
        }
        if (([IO.File]::GetAttributes($packet) -band 1024) -or ([IO.FileInfo]::new($packet)).Length -ne 256) { throw '绑定已取消或数据不完整。' }
        # 只允许当前桌面用户将自己的空密码改为新密码。Windows 校验原密码，失败不重试或重置。
        Add-Type -TypeDefinition @'
using System.Runtime.InteropServices;
public static class ClaudeOwnPassword {
    [DllImport("netapi32.dll", CharSet=CharSet.Unicode, ExactSpelling=true)]
    private static extern uint NetUserChangePassword(string domain, string user, string oldPassword, [In] byte[] newPassword);
    public static uint SetFirst(byte[] value) {
        if (value.Length < 2 || value.Length > 160 || value.Length % 2 != 0) return 87;
        byte[] terminated=new byte[value.Length+2];
        try {
            for (int i=0; i<value.Length; i+=2) if(value[i]==0 && value[i+1]==0) return 87;
            System.Buffer.BlockCopy(value,0,terminated,0,value.Length);
            return NetUserChangePassword(null,null,string.Empty,terminated);
        } finally { System.Array.Clear(terminated,0,terminated.Length); }
    }
}
'@ -ErrorAction Stop
        if ((Get-CimInstance Win32_ComputerSystem).UserName -ine $me.Name -or
            (Get-LocalUser -SID $me.User).Name -ine $local.Name -or [datetime]::UtcNow.Ticks -ge $until) { throw '账户或绑定状态已变化。' }
        if ($automatic) {
            $params=Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Virtual Machine\Guest\Parameters'
            $pc=Get-CimInstance Win32_ComputerSystem
            $current=Get-LocalUser -SID $me.User -ErrorAction Stop
            if (($params.VirtualMachineId -as [guid]) -ne $vmId -or $params.VirtualMachineName -ine 'ClaudeDesk' -or
                $pc.PartOfDomain -or $pc.UserName -ine $me.Name -or !$current.Enabled -or $current.PrincipalSource -ne 'Local' -or
                $current.Name -ine $local.Name -or !(Test-IsAdmin)) { throw '来宾身份已变化。' }
        }
        $bytes=$rsa.Decrypt([IO.File]::ReadAllBytes($packet),[Security.Cryptography.RSAEncryptionPadding]::OaepSHA256)
        try { $rc=[ClaudeOwnPassword]::SetFirst($bytes) }
        finally { [Array]::Clear($bytes,0,$bytes.Length) }
        if ($rc -ne 0) {
            $kvp.SetValue($tag,"DENIED|$rc")
            Write-Note "Windows 未接受密码更改（$rc）。已保留原密码。请在主机用 5 → 19 绑定已有账户，或核对密码策略。"
            return
        }
        $kvp.SetValue($tag,'CHANGED')
        Write-Ok '已添加密码。请在主机查看自动登录验证结果。'
    } catch {
        if ($automatic -and !$duplicate -and !$posted -and $vmId -and $tag.EndsWith('-'+$vmId.ToString('N'))) {
            # 在生成回复之前即失败也要通知主机，避免无意义地等待 40 分钟。
            if (!$kvp) { $kvp=[Microsoft.Win32.Registry]::LocalMachine.OpenSubKey('SOFTWARE\Microsoft\Virtual Machine\Guest',$true) }
            if ($kvp -and $null -eq $kvp.GetValue($tag)) { $posted=$true }
        }
        if ($kvp -and $posted) { $kvp.SetValue($tag,'STOP') }
        throw
    } finally {
        if ($rsa) { $rsa.Dispose() }
        if ($kvp) {
            try { if ($posted) { Start-Sleep -Seconds 15; $kvp.DeleteValue($tag,$false) } }
            finally { $kvp.Dispose() }
        }
        if (!$duplicate) {
            foreach ($item in $packet,$link,$PSCommandPath) {
                try { if ([IO.File]::Exists($item) -and !([IO.File]::GetAttributes($item) -band 1024)) { [IO.File]::Delete($item) } } catch { }
            }
        }
    }
}

# 数据交换只携带本次身份、公钥和状态。安装和手动绑定均不读取来宾画面。
function Wait-Win11PairReply($System,[string]$Tag,[long]$Until,[string]$Previous,$Record) {
    $nextCheck=[datetime]::UtcNow.AddSeconds(30)
    while ([datetime]::UtcNow.Ticks -lt $Until) {
        $kvp=@(Get-CimAssociatedInstance -InputObject $System -ResultClassName Msvm_KvpExchangeComponent -ErrorAction Stop)
        if ($kvp.Count -ne 1) { throw '无法读取虚拟机数据交换服务。请检查 Hyper-V 集成服务，或选 2 手动绑定。' }
        foreach ($raw in $kvp[0].GuestExchangeItems) {
            if (!$raw -or $raw.Length -gt 16384 -or !$raw.Contains($Tag) -or $raw -match '<!DOCTYPE') { continue }
            $xml=[xml]::new()
            $xml.XmlResolver=$null
            $xml.LoadXml($raw)
            if ($xml.SelectSingleNode('/INSTANCE/PROPERTY[@NAME="Name"]/VALUE').InnerText -cne $Tag) { continue }
            $value=$xml.SelectSingleNode('/INSTANCE/PROPERTY[@NAME="Data"]/VALUE').InnerText
            if ($value -ceq $Previous) { continue }
            if ($value -in 'STOP','CANCEL') { throw '来宾已停止绑定。请检查首次登录账户和集成服务，安装完成后可用 5 → 19 绑定。' }
            if ($value -match '^DENIED\|([0-9]+)$') { throw "Windows 未接受密码更改（$($Matches[1])）。未重置原密码。已有密码可在主机选 5 → 19 → 1，再在来宾选 3。空密码请检查来宾密码策略。" }
            return $value
        }
        try { if (!$Previous -and [Console]::KeyAvailable -and [Console]::ReadKey($true).Key -in [ConsoleKey]::D0,[ConsoleKey]::NumPad0) { throw [OperationCanceledException]::new('已停止等待。') } }
        catch [OperationCanceledException] { throw } catch { }
        if ($Record -and [datetime]::UtcNow -ge $nextCheck) {
            $now=Get-Win11LogonTarget ([guid]$System.Name) $Record
            if ($now.State -ne 'Running') { throw '来宾已停止。请用 1 → 1 继续或在安装完成后用 5 → 19 绑定。' }
            Write-Info '仍在等待镜像账户首次进入桌面。可用 Hyper-V 管理器查看进度，按 0 停止等待。'
            $nextCheck=[datetime]::UtcNow.AddMinutes(1)
        }
        Start-Sleep -Seconds 1
    }
    throw '等待绑定超时。请检查来宾首次登录和数据交换服务，系统已保留。安装完成后可用 5 → 19 绑定已有账户。'
}

function Protect-Win11NewPassword([securestring]$Password,[string]$PublicKey) {
    # 仅向本次来宾进程传递新密码，不将密码写到临时文件、命令行或数据交换项。
    if ($Password.Length -lt 1 -or $Password.Length -gt 80) { throw '新密码须为 1～80 个字符，并符合来宾密码策略。' }
    $pub=[Security.Cryptography.RSAParameters]::new()
    $pub.Modulus=[Convert]::FromBase64String($PublicKey)
    $pub.Exponent=[byte[]]@(1,0,1)
    if ($pub.Modulus.Length -ne 256) { throw '本次绑定公钥无效。' }
    $rsa=[Security.Cryptography.RSACng]::new()
    $ptr=[IntPtr]::Zero
    $buf=[byte[]]::new(2*$Password.Length)
    try {
        $rsa.ImportParameters($pub)
        $ptr=[Runtime.InteropServices.Marshal]::SecureStringToGlobalAllocUnicode($Password)
        [Runtime.InteropServices.Marshal]::Copy($ptr,$buf,0,$buf.Length)
        return ,$rsa.Encrypt($buf,[Security.Cryptography.RSAEncryptionPadding]::OaepSHA256)
    } finally {
        if ($ptr -ne [IntPtr]::Zero) { [Runtime.InteropServices.Marshal]::ZeroFreeGlobalAllocUnicode($ptr) }
        [Array]::Clear($buf,0,$buf.Length)
        $rsa.Dispose()
    }
}

function Request-Win11ImageAccount([guid]$VmId,$Record,[switch]$AutoBind) {
    $target=Get-Win11LogonTarget $VmId $Record
    if (!$Record.ImageSetup -or !$Record.BootPrepared -or $target.State -ne 'Running') { throw '请先启动原虚拟机并完成安装。' }
    if ($AutoBind -and @(Get-VMDvdDrive -VM $target -ErrorAction Stop | Where-Object Path).Count) { throw '请先弹出安装光盘，未启动自动绑定。' }
    $system=Get-SetupSystem $VmId
    $services=@(Get-VMIntegrationService -VM $target -ErrorAction Stop)
    if ($services | Where-Object { !$_.Enabled -and $_.Name -in 'Key-Value Pair Exchange','数据交换','键值对交换' }) {
        throw '此虚拟机已关闭数据交换，请在 Hyper-V 集成服务中启用，或选 2 手动绑定。'
    }
    $service=@($services | Where-Object { $_.Id -match '6C09BB55-D683-4DA0-8931-C9BF705F6480[}]?$' -or $_.Name -in 'Guest Service Interface','来宾服务接口' })
    if ($service.Count -ne 1) { throw '找不到唯一来宾服务接口。可选 2 手动绑定。' }
    if ($AutoBind) {
        if (!$Record.Binding) { throw '未找到首次登录标识。安装完成后请用 5 → 19 绑定。' }
        $token=$Record.Binding.Token
        $tag='ClaudeBind-'+$token+'-'+$VmId.ToString('N')
        $scriptPath='C:\Windows\ClaudeBind-'+$token+'.ps1'
        $until=[datetime]::UtcNow.AddMinutes(40).Ticks
    } else {
        $token=[guid]::NewGuid().ToString('N')
        $until=[datetime]::UtcNow.AddMinutes(8).Ticks
        $tag='ClaudeBind-'+$token
        $scriptPath='C:\Program Files\ClaudeBind-'+$VmId.ToString('N')+'-'+$token+'-'+$until+'.ps1'
        $title=Get-Win11PairTitle $token
    }
    $tmp=Join-Path ([IO.Path]::GetTempPath()) $tag
    $changed=$false; $pass=$null; $sent=$false; $complete=$false; $handle=$null; $mode=$null
    try {
        if ($AutoBind) {
            Write-Info '等待来宾首次登录并核对管理员身份，最多 40 分钟。请保留主机窗口，按 0 可停止等待。'
            $reply=Wait-Win11PairReply $system $tag $until -Record $Record
        }
        if (!$service[0].Enabled) {
            Enable-VMIntegrationService -VMIntegrationService $service[0] -ErrorAction Stop
            $changed=$true
            Start-Sleep -Seconds 2
        }
        if (!$AutoBind) {
            $copy=$tmp+'.ps1'
            $hash=Get-GuestScriptHash $copy
            $handle=Open-VerifiedScript $copy $hash
            if (!$handle) { throw '来宾脚本未通过校验。' }
            $shell=New-Object -ComObject WScript.Shell
            try {
                $link=$shell.CreateShortcut($tmp+'.lnk')
                $link.TargetPath='C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe'
                $link.Arguments='-NoProfile -ExecutionPolicy RemoteSigned -File "'+$scriptPath+'" -Guest -Action GuestBind'
                $link.WorkingDirectory='C:\Program Files'
                $link.Description='确认此虚拟机当前账户的自动登录绑定'
                $link.Save()
            } finally { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($shell) }
            $target=Get-Win11LogonTarget $VmId $Record
            if ($target.State -ne 'Running') { throw '虚拟机已停止。' }
            # 来宾服务刚启用时可能尚未就绪。只重试无密码的首次传送，不覆盖已有文件。
            for ($i=0; ; $i++) {
                try {
                    Copy-VMFile -VM $target -FileSource Host -SourcePath $copy -DestinationPath $scriptPath -ErrorAction Stop
                    break
                } catch {
                    if (!$changed -or $i -ge 4 -or $_.Exception.Message -match '0x80070005') { throw "Copy-VMFile 未能复制绑定脚本。$($_.Exception.Message) 已有密码时可用 5 → 19 → 2 直接绑定。" }
                    Start-Sleep -Seconds 2
                    $target=Get-Win11LogonTarget $VmId $Record
                    if ($target.State -ne 'Running') { throw '虚拟机已停止。' }
                }
            }
            Copy-VMFile -VM $target -FileSource Host -SourcePath ($tmp+'.lnk') -DestinationPath ("C:\Users\Public\Desktop\$title.lnk") -ErrorAction Stop
            Write-Info "请在虚拟机桌面双击「$title」，同意管理员提示并选择密码方式。无需输入用户名。"
            Write-Info '若还在登录页，先点一次“登录”进入桌面。入口 8 分钟内有效，等待识别时按 0 取消。'
            Write-Info '未打开的入口过期后可直接删除。'
            $reply=Wait-Win11PairReply $system $tag $until
        }
        if ($reply -notmatch '^([123])\|([\p{L}\p{N}._ -]{1,20})\|(S-1-5-21-(?:[0-9]{1,10}-){3}[0-9]{1,10})\|([A-Za-z0-9+/=]{0,344})\z') { throw '未收到有效账户信息。' }
        $mode=$Matches[1]; $user='.\'+$Matches[2]; $sid=$Matches[3]; $public=$Matches[4]
        Write-Info "已识别虚拟机当前账户 $user"
        if ($AutoBind) {
            # 内置 Administrator 在某些语言版本中有本地化名称，仅允许本机 RID 500 对应该内置名。
            if ($mode -ne '1' -or ($user -ine ('.\'+$Record.Binding.User) -and
                !($Record.Binding.User -ieq 'Administrator' -and $sid -match '-500\z'))) {
                throw '实际登录账户与镜像指定的管理员不符，未发送密码。请在安装完成后用 5 → 19 绑定。'
            }
            $pass=Get-Win11InitialPassword
        } elseif ($mode -eq '1') {
            $pass=(New-Win11Credential).Password
            Add-Type -AssemblyName System.Windows.Forms
            if ([Windows.Forms.MessageBox]::Show('即将显示随机生成的新密码。请确认屏幕未共享，并保存密码以备绑定中断时使用。','首次绑定','OKCancel','Warning') -ne 'OK') { return }
            $body="$user   "+([pscredential]::new($user,$pass)).GetNetworkCredential().Password
            try { if ([Windows.Forms.MessageBox]::Show($body,'请保存密码，确定后才会为当前空密码账户添加密码','OKCancel','Information') -ne 'OK') { return } }
            finally { $body=$null }
        } elseif ($mode -eq '2') {
            $pass=Read-Host "为来宾 $user 输入新密码（请妥善保存，回车取消）" -AsSecureString
        } else {
            $pass=Read-Host "输入来宾 $user 的当前密码（回车取消）" -AsSecureString
        }
        if (!$pass -or !$pass.Length) { return }
        if ([datetime]::UtcNow.Ticks -ge $until) { throw '本次绑定已过期，请从主机重新发起。' }
        if ($mode -ne '3') {
            $encrypted=Protect-Win11NewPassword $pass $public
            [IO.File]::WriteAllBytes($tmp+'.bin',$encrypted)
            $target=Get-Win11LogonTarget $VmId $Record
            if ($target.State -ne 'Running' -or [datetime]::UtcNow.AddSeconds(10).Ticks -ge $until) { throw '绑定超时或虚拟机已停止。' }
            if ($AutoBind -and @(Get-VMDvdDrive -VM $target -ErrorAction Stop | Where-Object Path).Count) { throw '光驱状态改变，未发送密码。' }
            Copy-VMFile -VM $target -FileSource Host -SourcePath ($tmp+'.bin') -DestinationPath ($scriptPath+'.bin') -ErrorAction Stop
            $sent=$true
            if ((Wait-Win11PairReply $system $tag ([datetime]::UtcNow.AddSeconds(45).Ticks) $reply) -cne 'CHANGED') { throw '未确认来宾密码更改，请在来宾查看结果。' }
            if ($AutoBind) { Write-Ok '已为当前空密码账户设置主机预设密码。若后续绑定中断，请用 5 → 19 绑定已有密码。' }
            else { Write-Ok '已为当前空密码账户添加密码。如果后续绑定中断，请保留新密码，重试时选已有密码。' }
        }
        $result=[pscustomobject]@{Credential=[pscredential]::new($user,$pass);Sid=$sid;Generated=(!$AutoBind -and $mode -eq '1')}
        $complete=$true
        return $result
    } finally {
        if ($handle) { $handle.Dispose() }
        if (!$complete -and $pass) { $pass.Dispose() }
        if (!$sent -and $mode -in '1','2' -and (!$AutoBind -or $pass)) {
            # 用户取消或未能提交密码时，通知已经打开的来宾窗口结束等待。
            try {
                $target=Get-Win11LogonTarget $VmId $Record
                if ($target.State -eq 'Running' -and [datetime]::UtcNow.Ticks -lt $until) {
                    [IO.File]::WriteAllBytes($tmp+'.bin',[byte[]]@(0))
                    Copy-VMFile -VM $target -FileSource Host -SourcePath ($tmp+'.bin') -DestinationPath ($scriptPath+'.bin') -ErrorAction Stop
                }
            } catch { Write-Note '来宾窗口可能继续等待，过期后不会添加密码。' }
        }
        if ($sent -and !$complete) { Write-Note '请核对来宾窗口。若已成功添加密码，可用 5 → 19 绑定现有账户。' }
        if ($changed) {
            try {
                $svc=Get-VMIntegrationService -VM (Get-VM -Id $VmId -ErrorAction Stop) -ErrorAction Stop | Where-Object Id -eq $service[0].Id
                if (!$svc) { throw '服务已变化。' }
                Disable-VMIntegrationService -VMIntegrationService $svc -ErrorAction Stop
            } catch { Write-Note '未确认恢复来宾服务接口，请在 Hyper-V 管理器的集成服务中核对。' }
        }
        foreach ($ext in '.lnk','.bin','.ps1') { try { [IO.File]::Delete($tmp+$ext) } catch { } }
    }
}

function Enable-ExistingWin11Logon([guid]$DeploymentVmId=[guid]::Empty,[switch]$AutoBind,[switch]$Manual) {
    if ($Guest) { throw '请在安装 ClaudeDesk 的主机账户下运行。' }
    $lock=[Threading.Mutex]::new($false,'Global\ClaudeSetup5-AutoWin11')
    $held=$false
    $record=$null
    try {
        try { $held=$lock.WaitOne(0) } catch [Threading.AbandonedMutexException] { $held=$true }
        if (!$held) { throw 'Windows 安装或自动登录配置正在进行中。' }
        $vmId=[guid](Get-ManagedVM -SkipMedia).Id
        $record=Get-Win11Record $vmId
        $deploy=($DeploymentVmId -ne [guid]::Empty)
        if ($AutoBind -and (!$deploy -or !$record.Binding)) { throw '首次登录自动绑定仅供主机 1 → 1 安装使用。' }
        if ($deploy -and ($vmId -ne $DeploymentVmId -or !$record.ImageSetup)) { throw '部署目标或绑定记录已变化，请重新开始。' }
        $target=Get-Win11LogonTarget $vmId $record
        Write-Step '绑定与自动登录'
        $prompt='1 启用或修复自动登录 / 0 返回'
        if ($record.ImageSetup) {
            if (!$record.BootPrepared) { throw '请先用 5 → 17 启动并完成镜像部署。' }
            if ($AutoBind) {
                Write-Info '正在自动识别当前本地管理员。仅当原密码为空时设置主机预设密码。'
                Write-Info '首次登录由镜像启动一次性绑定，无需打开桌面入口或操作鼠标。'
            } elseif ($Manual) {
                Write-Info '请在弹出的窗口中输入虚拟机原来的账户和密码。验证通过后由当前主机用户加密保存，不重置来宾密码。'
            } else {
                if ($record.AdminAnswer) { Write-Info '1  继续核验 Administrator 并绑定（不复制来宾脚本）' }
                else { Show-Win11ImageAccountHelp; Write-Info '1  自动识别账户并绑定' }
                Write-Note '绑定成功后由当前主机用户加密保存凭据，用于自动登录及后续部署。脚本不重置来宾密码。'
                Write-Info '2  手动输入账户并绑定'
                if ($deploy) { Write-Info '3  仅本次手动连接，不绑定' }
                $prompt='选择编号，0 返回'
            }
        } elseif ($record.Linked -and $record.AdminAnswer) {
            Write-Info '已绑定 Administrator，选 1 继续核验自动登录。'
        } elseif ($record.Linked) {
            Write-Info "已绑定 $($record.Credential.UserName)。若已在来宾修改密码，可更新主机保存的凭据。"
            $prompt='1 修复自动登录 / 2 更新已保存密码 / 0 返回'
        }
        Write-Note '自动登录会让能打开虚拟机控制台的人直接使用本地管理员桌面。仅在可信主机上启用。'
        if ($target.State -eq 'Off') { Write-Info '将启动虚拟机进行设置，不会重装或自动重启。' }
        $choice=if ($AutoBind) { '1' } elseif ($Manual) { '2' } else { ([string](Read-Host $prompt)).Trim() }
        if ($deploy -and $choice -eq '3') { return 'ONCE' }
        $detect=($record.ImageSetup -and $choice -eq '1')
        if ($record.AdminAnswer -and $choice -eq '1') { Start-Win11Desktop $target $record; return }
        if ($record.AdminAnswer -and $record.Linked) { return }
        $update=($record.Linked -and $choice -eq '2')
        $binding=$null
        if ($choice -ne '1' -and !$update -and !($record.ImageSetup -and $choice -eq '2')) { return }
        $target=Get-Win11LogonTarget $vmId $record
        if ($target.State -eq 'Off') {
            if (@(Get-VMDvdDrive -VM $target -ErrorAction Stop | Where-Object Path).Count) {
                throw '光驱仍有介质，请先确认已从系统盘启动 Windows，再运行 5 → 19。'
            }
            Start-VM -VM $target -ErrorAction Stop | Out-Null
        }
        if ($detect -and !$deploy) { Open-Win11ImageConsole $target }
        Write-Info '等待来宾 Windows 就绪。'
        $end=[datetime]::UtcNow.AddMinutes(4)
        do {
            $target=Get-Win11LogonTarget $vmId $record
            if ($target.State -eq 'Running' -and $target.Uptime.TotalSeconds -ge 45) { break }
            if ([datetime]::UtcNow -ge $end) { throw '来宾未就绪，稍后可再次使用 5 → 19。' }
            Write-Info ("虚拟机 {0}，已启动 {1} 秒，满 45 秒后核验。" -f $target.State,[int]$target.Uptime.TotalSeconds)
            Start-Sleep -Seconds 5
        } while ($true)
        if ($record.ImageSetup -or $update) {
            if ($detect) {
                try { $binding=Request-Win11ImageAccount $vmId $record -AutoBind:$AutoBind }
                catch {
                    if ($AutoBind -or $_.Exception.Message -notlike 'Copy-VMFile 未能复制绑定脚本*') { throw }
                    Write-Note '无法把自动识别程序送入虚拟机，改为手动输入账户和密码。'
                    $detect=$false
                }
                if ($detect -and !$binding) { return }
            }
            if ($detect) {
                $record.Credential=$binding.Credential
                $name=$record.Credential.UserName
            } elseif ($update) {
                $name=$record.Credential.UserName
                $record.Credential.Password.Dispose()
                $record.Credential=[pscredential]::new($name,(Read-Host "输入 $name 当前的来宾密码" -AsSecureString))
            } else {
                $supplied=Get-Credential -UserName '.\Administrator' -Message '在来宾中运行 whoami 核对用户，填写 .\用户名 和来宾本地管理员的非空密码。'
                if (!$supplied) { return }
                $name=$supplied.UserName
                if ($name -notmatch '\\') { $name='.\'+$name }
                $record.Credential=[pscredential]::new($name,$supplied.Password)
            }
            if ($name -notmatch '^\.\\[\p{L}\p{N}._ -]{1,20}\z' -or !$record.Credential.Password.Length -or $record.Credential.Password.Length -gt 256) {
                throw '需指定来宾本地管理员和非空密码。未保存。主机 5 → 18 可查看步骤。'
            }
            $target=Get-Win11LogonTarget $vmId $record
            if ($target.State -ne 'Running') { throw '来宾运行状态已改变，未提交凭据。' }
        }
        $status=Test-Win11Desktop $vmId $record.Credential -ConfigureOnly -Supplement $record.Supplement -Linked:($record.Linked -or $record.ImageSetup) -BindingSid $binding.Sid
        Assert-Win11LogonResult $status
        if ($status -in 'SETUP_BUSY','DESKTOP_CLEANUP_PENDING') { throw 'Windows 首次设置或应答文件清理尚未完成，请等安装结束后重试。' }
        if ($status -ne 'LOGON_CONFIGURED') {
            throw '无法通过 PowerShell Direct 验证来宾。请核对来宾本地用户名、非空密码和 vmicvmsession 服务。未更新主机凭据。'
        }
        if ($record.ImageSetup -or $update) {
            [void](Get-Win11LogonTarget $vmId $record)
            Save-Win11LinkedAccount $vmId $record.Disk $record.Credential -Update:$update -Generated:([bool]$binding.Generated)
        } elseif (!$record.Ready) {
            Set-Win11DeploymentState $vmId $record.Disk -Flag Ready
        }
        Write-Ok '已在来宾启用每次开机自动登录，下次正常启动生效。未注销当前会话。'
        if ($AutoBind) {
            Write-Ok "已绑定 $($record.Credential.UserName)。请从来宾正常关机，再在主机选 1 → 2 继续部署。"
            Open-Win11ImageConsole $target -Linked
        } elseif ($deploy) { Write-Info '现在继续部署，无需再次输入来宾密码。' }
        else { Write-Info '保存工作后用主机 5 → 9 正常关机，再用 5 → 7 查看桌面或 1 → 2 继续部署。' }
    } finally {
        if ($record -and $record.Credential) { $record.Credential.Password.Dispose() }
        if ($held) { $lock.ReleaseMutex() }
        $lock.Dispose()
    }
}
function Start-Win11Desktop($VM,$Record,[switch]$FreshInstall) {
    $vmId=[guid]$VM.Id
    $now=Get-Win11LogonTarget $vmId $Record
    if ($Record.ImageSetup -and $Record.BootPrepared -and !$Record.AdminAnswer) {
        Write-Note '这是旧版安装的系统。不会重装或重设密码。若仍为空密码，在来宾添加密码后用 5 → 19 → 2 绑定 .\Administrator。'
        Start-ClaudeVM
        return
    }
    if (!$Record.ImageSetup -and $Record.Ready) {
        Write-Info '已安装的系统将正常启动。旧版系统可在主机 5 → 19 启用每次开机自动登录。'
        Start-ClaudeVM
        return
    }
    $startedHere=$now.State -eq 'Off'
    if ($startedHere -and !$Record.BootPrepared) {
        # 只弹出一次，每次复核重新获取原虚拟机，避免读到弹出前的光驱状态。
        for ($retry=0; ; $retry++) {
            $dvds=@(Get-VMDvdDrive -VM $now -ErrorAction Stop)
            if ($dvds.Count -gt 1) { throw '存在额外光驱，未启动。' }
            if (!$dvds.Count -or [string]::IsNullOrWhiteSpace($dvds[0].Path)) { break }
            if ($retry -ge 10) { throw '安装光盘未能弹出，停止启动。' }
            if (!$retry) { Set-VMDvdDrive -VMDvdDrive $dvds[0] -Path $null -ErrorAction Stop }
            Start-Sleep -Milliseconds 300
            $now=Get-Win11LogonTarget $vmId $Record
            if ($now.State -ne 'Off') { throw '虚拟机已不处于关机状态，停止启动。' }
        }
        $hd=@(Get-VMHardDiskDrive -VM $now -ErrorAction Stop)
        # 首次启动延续安装兼容模式。后续从来宾正常关机并执行 5 → 20 时再为 Cowork 开启嵌套。
        if ((Get-VMProcessor -VM $now -ErrorAction Stop).ExposeVirtualizationExtensions) {
            Set-VMProcessor -VM $now -ExposeVirtualizationExtensions $false -ErrorAction Stop
            if ((Get-VMProcessor -VM $now -ErrorAction Stop).ExposeVirtualizationExtensions) { throw '未能关闭安装阶段的嵌套虚拟化。请核对后重试。' }
        }
        Set-VMFirmware -VM $now -FirstBootDevice $hd[0] -ErrorAction Stop
        Assert-BootSecurity $now
        if ($Record.ImageSetup) { Set-Win11DeploymentState $vmId $Record.Disk -Flag BootPrepared }
        Start-VM -VM $now -ErrorAction Stop | Out-Null
    }
    $answer=$Record.Supplement
    if ($Record.AdminAnswer) {
        # 中断续装仅启动已核对的原盘，绝不重写应答或重设密码。
        if ($startedHere -and $Record.BootPrepared) {
            if (@(Get-VMDvdDrive -VM $now -ErrorAction Stop | Where-Object Path).Count) { throw '请先弹出光驱介质，再继续核验。' }
            Start-VM -VM $now -ErrorAction Stop | Out-Null
        }
        $answer=$Record.AdminAnswer
        if (!$Record.Linked) { $Record.Credential=[pscredential]::new('.\Administrator',(Get-Win11InitialPassword)) }
        else { Write-Info '已恢复 Administrator 绑定，继续完成自动登录。' }
        Write-Info '如有登录通知，将在本次安装的来宾内备份并清空标题与正文。'
    } elseif ($Record.ImageSetup) {
        $now=Get-Win11LogonTarget $vmId $Record
        if ($now.State -ne 'Running') { throw '未确认虚拟机正在运行，请用 5 → 17 继续。' }
        Open-Win11ImageConsole $now
        Write-Info '请查看虚拟机安装进度。Windows 安装完成后先用 5 → 19 绑定，再正常关机并用 1 → 2 部署。'
        return
    }
    Write-Step '核验 Windows 首次设置、账户绑定和自动登录'
    $clock=[Diagnostics.Stopwatch]::StartNew()
    $tries=0; $pending=0; $signInWait=0; $restartAttempted=$false; $alternate=$false; $pause=0
    Write-Win11Wait $clock '开始核验。左侧为已用时间和等待上限，请保留主机窗口。'
    do {
        if ($pause) { Start-Sleep -Seconds $pause }
        $pause=10
        $v=Get-ManagedVM -SkipMedia
        if ($v.Id -ne $vmId -or (Get-VMHardDiskDrive -VM $v).Path -ine $OsDisk -or
            (Get-VHD -Path $OsDisk -ErrorAction Stop).DiskIdentifier -ne $Record.Disk) { throw '等待期间虚拟机或磁盘发生变化，停止登录核验。' }
        if ($v.State -ne 'Running') {
            if ($v.State -in 'Paused','PausedCritical','Saved') { throw "当前为 $($v.State)，请检查主机内存及磁盘空间，恢复后再用 5 → 17 复核。" }
            Write-Win11Wait $clock "虚拟机状态 $($v.State)，等待启动或重启完成。"
            continue
        }
        if ($v.Uptime.TotalSeconds -lt 50) {
            Write-Win11Wait $clock "虚拟机已启动 $([int]$v.Uptime.TotalSeconds) / 50 秒，等待来宾服务。"
            $pause=5
            continue
        }
        $tries++
        $v=Get-Win11LogonTarget $vmId $Record
        if ($v.State -ne 'Running') { Write-Win11Wait $clock '正在等待来宾重新启动。'; continue }
        if ($Record.AdminAnswer -and @(Get-VMDvdDrive -VM $v -ErrorAction Stop | Where-Object Path).Count) { throw '光驱状态改变，未发送预设凭据。' }
        $phase=if ($Record.AdminAnswer -and !$Record.Linked) { '首次设置与内置 Administrator 身份' } else { '登录通知、来宾桌面与自动登录' }
        Write-Win11Wait $clock "第 $tries 次检测，正在通过 PowerShell Direct 核验$phase。"
        $status=Test-Win11Desktop $vmId $Record.Credential -Supplement $answer -AdminBound:([bool]$Record.Linked) -Clock $clock
        if ($status -eq 'LOGON_BAD_PASSWORD' -and $Record.AdminAnswer -and !$Record.Linked -and !$alternate) {
            $alternate=$true
            $Record.Credential.Password.Dispose()
            $Record.Credential=[pscredential]::new('.\Administrator',(Get-Win11InitialPassword -Alternate))
            Write-Win11Wait $clock '预设密码未通过验证，改用指定的备用密码核验一次。'
            $pause=0
            continue
        }
        Assert-Win11LogonResult $status
        if ($status -eq 'ADMIN_VERIFIED' -and $Record.AdminAnswer -and !$Record.Linked) {
            $v=Get-Win11LogonTarget $vmId $Record
            if ($v.State -ne 'Running') { continue }
            Save-Win11LinkedAccount $vmId $Record.Disk $Record.Credential -PendingAnswer $answer
            $Record.Linked=$true
            Write-Ok '已核实并绑定内置 Administrator，主机加密记录已回读。继续配置自动登录。'
            $pause=0
            continue
        }
        if ($status -in 'SIGNIN_PENDING','NOTICE_PENDING' -and $answer) {
            # 新装给 Windows 约一分钟自行登录。通知已挡住登录或续装时可直接配置。
            $signInWait++
            if ($status -eq 'NOTICE_PENDING' -or ($Record.AdminAnswer -and !$FreshInstall) -or $signInWait -ge 7) {
                $v=Get-Win11LogonTarget $vmId $Record
                if ($v.State -ne 'Running') { continue }
                if ($Record.AdminAnswer -and @(Get-VMDvdDrive -VM $v -ErrorAction Stop | Where-Object Path).Count) { throw '光驱状态改变，已停止核验。' }
                $finish=($FreshInstall -and !$restartAttempted)
                $restartAttempted=$true
                Write-Win11Wait $clock 'Windows 已完成设置，尚未进入桌面。正在核验登录通知并配置自动登录。'
                $status=Test-Win11Desktop $vmId $Record.Credential -ConfigureOnly -Supplement $answer -FinishSetup:$finish -AdminBound:([bool]$Record.Linked) -Clock $clock
                Assert-Win11LogonResult $status
                if ($status -eq 'RESTART_REQUESTED') {
                    Write-Info '已补设自动登录并请求来宾正常重启，正在等待桌面。'
                    $signInWait=0
                    continue
                }
                if ($status -eq 'LOGON_CONFIGURED' -and !$Record.AdminAnswer) {
                    Set-Win11DeploymentState $vmId $Record.Disk -Flag Ready
                    Write-Note '镜像未执行首次登录。已启用下次开机自动登录，请在来宾正常重启后用 5 → 7 连接。'
                    try { Open-ClaudeConsole $v -AutoDesktop } catch { Write-Note '请从 Hyper-V 管理器查看来宾状态。' }
                    return
                }
            }
        } else { $signInWait=0 }
        if ($Record.AdminAnswer -and $Record.Linked -and $status -in 'DESKTOP_READY','LOGON_CONFIGURED') {
            $v=Get-Win11LogonTarget $vmId $Record
            if ($v.State -ne 'Running') { throw '来宾已停止，已保留账户绑定。可用 1 → 1 重新核验。' }
            Set-Win11DeploymentState $vmId $Record.Disk -Flag Ready
            Write-Ok "[$($clock.Elapsed.ToString('mm\:ss'))] Administrator 已绑定，每次开机自动登录已启用并通过回读。"
            if ($status -eq 'DESKTOP_READY') { Write-Ok '已核实 Administrator 桌面。' }
            else { Write-Note '当前尚未确认桌面。已保留当前会话，自动登录将在下次正常开机生效。' }
            Write-Info '请从来宾正常关机，或在主机用 5 → 9 正常关机，再选 1 → 2 部署 Claude。'
            Open-Win11ImageConsole $v -Linked
            return
        }
        if ($status -eq 'DESKTOP_READY' -and !$Record.AdminAnswer) {
            Set-Win11DeploymentState $vmId $Record.Disk -Flag Ready
            Write-Ok '已核实 ClaudeAdmin 桌面并配置每次开机自动登录。'
            try { Open-ClaudeEnhancedDesktop $vmId $Record }
            catch { Write-Note "系统已安装，增强连接未完成。$($_.Exception.Message) 稍后可用 5 → 7 重试。" }
            Write-Info '如需部署 Claude，请从来宾正常关机后在主机运行 5 → 20。'
            return
        }
        if ($status -eq 'DESKTOP_CLEANUP_PENDING') {
            $pending++
            if ($pending -ge 3) { throw '无法确认应答文件中临时登录信息已清理。暂勿导出虚拟机，检查后用 1 → 1 重试。' }
        }
        $reason=switch ([string]$status) {
            'SETUP_BUSY' { 'Windows 首次设置或用户桌面仍在准备' }
            'SIGNIN_PENDING' { "等待 Windows 首次自动登录（$signInWait / 7）" }
            'DESKTOP_CLEANUP_PENDING' { "等待应答文件清理（$pending / 3）" }
            default { 'PowerShell Direct 暂无有效响应，等待来宾服务' }
        }
        Write-Win11Wait $clock "$reason，$pause 秒后复核。"
    } while ($clock.Elapsed.TotalMinutes -lt 40)
    throw '40 分钟内未能通过 PowerShell Direct 核实桌面及每次开机自动登录。保留现有系统和运行状态，请在 Hyper-V 管理器查看控制台。5 → 17 可再次核验，已有记录时不会重复分区。'
}
# 菜单每次新建选择框，取消与窗口不可用分开处理。选中的路径只在本次安装中使用。
function Select-Win11IsoFile {
    Write-Info '请选择本次安装使用的 Windows 11 x64 ISO（D 盘，共享区和虚拟机目录之外）。'
    if ([Environment]::UserInteractive -and [Diagnostics.Process]::GetCurrentProcess().SessionId -ne 0 -and
        [Threading.Thread]::CurrentThread.GetApartmentState() -eq 'STA') {
        $picker=$null
        try {
            Add-Type -AssemblyName System.Windows.Forms -ErrorAction Stop
            $picker=[System.Windows.Forms.OpenFileDialog]::new()
            $picker.Title='选择本次安装使用的 Windows 11 x64 ISO'
            $picker.Filter='Windows 安装镜像 (*.iso)|*.iso'
            $picker.InitialDirectory='D:\'
            $picker.FileName=''
            $picker.Multiselect=$false
            $picker.CheckFileExists=$true
            $picker.CheckPathExists=$true
            $picker.RestoreDirectory=$true
            if ($picker.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) { return }
            return $picker.FileName
        } catch {
            Write-Note '无法打开文件选择框，请在此窗口粘贴 ISO 路径。'
        } finally {
            if ($picker) { $picker.Dispose() }
        }
    }
    return (Read-Host '粘贴本次安装的 ISO 完整路径，直接回车取消')
}
function Resolve-AutoIso([switch]$Interactive) {
    if ($Interactive) {
        $raw=Select-Win11IsoFile
        if ([string]::IsNullOrWhiteSpace($raw)) { return }
    } else {
        if ([string]::IsNullOrWhiteSpace($IsoPath)) { throw '无人值守命令新安装时必须用 -IsoPath 指定本次的 Windows 11 x64 ISO。' }
        $raw=$IsoPath
    }
    $path=Resolve-FromScriptDir $raw
    Assert-Iso $path
    Assert-LocalInput $path
    if (Test-IsUnder $path $HvRoot) { throw '请把 ISO 放在虚拟机专用目录之外。' }
    return $path
}
function Assert-Win11Source($MountInfo) {
    # 等待选版期间介质或盘符可能变化。写入前再次核对本次挂载。
    if ((Get-EntryIdentity $MountInfo.Path $false) -cne $MountInfo.Token) { throw '选版期间 ISO 文件发生变化，已停止安装。' }
    $current=Get-DiskImage -ImagePath $MountInfo.Path -StorageType ISO -ErrorAction Stop
    if (!$current.Attached -or !$current.DevicePath -or $current.DevicePath -ine $MountInfo.DevicePath) {
        throw '选版期间 ISO 挂载发生变化，已停止安装。'
    }
    $volumes=@($current | Get-Volume -ErrorAction Stop | Where-Object { $_.DriveLetter -match '^[A-Z]$' })
    if ($volumes.Count -ne 1 -or $volumes[0].DriveLetter -ine $MountInfo.DriveLetter) {
        throw '选版期间 ISO 盘符发生变化，已停止安装。'
    }
}
function Assert-Win11DeploymentHost {
    foreach ($cmd in 'Get-WindowsImage','New-VHD','Mount-VHD','Initialize-Disk','New-Partition','Format-Volume','Set-Partition','Test-VHD') {
        if (!(Get-Command -Name $cmd -ErrorAction SilentlyContinue)) { throw "主机缺少部署命令 $cmd。" }
    }
    foreach ($file in 'dism.exe','bcdboot.exe') {
        if (![IO.File]::Exists([IO.Path]::Combine([Environment]::SystemDirectory,$file))) { throw "主机缺少系统部署工具 $file。" }
    }
    if ((Get-PSDrive D).Free -lt 80GB) { throw 'D 盘可用空间不足 80 GB。' }
}
function Install-Win11Automatic([switch]$Interactive) {
    if ($Guest) { throw '无人值守安装只能从主机执行。' }
    if (!$Interactive -and !$AcceptWindowsLicense) { throw '请先确认已有相应 Windows 许可并接受条款，再为本次安装指定 -AcceptWindowsLicense。' }
    if ((Get-WindowsOptionalFeature -Online -FeatureName Microsoft-Hyper-V-All -ErrorAction Stop).State -ne 'Enabled') { throw '请先运行主机菜单 5 → 2，启用 Hyper-V 并完成主机重启。' }
    if (!(Initialize-HyperHost -Unattended)) { throw '主机 Hyper-V 尚未就绪。' }
    if ((Get-Item -LiteralPath 'HKLM:\SOFTWARE').GetValue('ClaudeSetup5.PendingVmRemoval')) { throw '已有未完成的虚拟机删除操作，请先处理。' }
    $vm=Get-ManagedVM -Optional -SkipMedia
    if ($vm) {
        $stored=Get-Win11Record $vm.Id
        if ($stored) {
            Write-Info '已有自动部署记录，只启动或核验原系统，不重新安装。'
            try { Start-Win11Desktop $vm $stored }
            finally { if ($stored.Credential) { $stored.Credential.Password.Dispose() } }
            return
        }
        if ($vm.State -ne 'Off') { throw '先将原虚拟机完全关机。脚本不强制关闭运行中的来宾，也不从保存或暂停状态重装。' }
    }
    Write-Step "Windows 11 无人值守安装   $HvName"
    Write-Info '仅新建虚拟机或使用本工具已关机的原始空盘。原始空盘另存备份。'
    Write-Note '新装仅适用于已确认内置 Administrator 为空密码的 Windows 11 镜像。安装程序会设置预设密码，无法离线验证原密码。'
    Write-Info '仅在新系统盘设置首次自动登录。通过 PowerShell Direct 核验并绑定内置账户，不创建其他账户。'
    Write-Info '本次新装若跳过首次登录，将在确认无人登录时尝试一次正常重启。'
    Write-Note '能访问虚拟机控制台的人也能使用管理员桌面，请确保主机及虚拟机备份安全。'
    Write-Info '首次登录使用基本会话。增强会话可稍后用 5 → 21 单独连接。'
    if ($Interactive) {
        Write-Info '选择 ISO 后，单版本立即安装，多版本按你选的索引安装。文件选择框中可取消。'
        if (!$AcceptWindowsLicense) {
            $consent=([string](Read-Host '确认有相应许可并接受 Windows 许可条款。1 选择 ISO / 0 取消')).Trim()
            if ($consent -cne '1') { Write-Info '已取消安装。'; return }
        }
    }
    Assert-Win11DeploymentHost
    $ctx=@{Stage=$null;Interactive=[bool]$Interactive;Edition=$WindowsEdition;ImageIndex=[int]$WindowsImageIndex}
    $initialId=$null
    if ($vm) { $initialId=$vm.Id }
    try {
        while ($true) {
            try { $iso=Resolve-AutoIso -Interactive:$Interactive }
            catch {
                if (!$Interactive) { throw }
                Write-Note $_.Exception.Message
                if (([string](Read-Host '1  重选 ISO / 0  取消')).Trim() -eq '1') { continue }
                return
            }
            if (!$iso) { Write-Info '已取消选择，未开始安装。'; return }
            Write-Info "本次安装镜像  $iso"
            $ctx.Selected=$null
            $media=Read-SetupIso -Path $iso -OnMounted {
                param($sourcePath,$catalog,$mountInfo)
                $ctx.Selected=Select-Win11Image -Editions $catalog -Edition $ctx.Edition -ImageIndex $ctx.ImageIndex -Interactive:$ctx.Interactive
                if (!$ctx.Selected -or $ctx.Selected.Reselect) { return }
                Assert-Win11Source $mountInfo
                if ($initialId) { $ctx.Original=Assert-AutoBlankVM $initialId }
                elseif (Get-ManagedVM -Optional -SkipMedia) { throw '选版期间出现同名虚拟机，未接管。' }
                $ctx.Stage=New-AutoStage
                Write-Win11Image $ctx.Stage $sourcePath $ctx.Selected
            }
            if (!$ctx.Selected) { Write-Info '已取消选择，未开始安装。'; return }
            if ($ctx.Selected.Reselect) { continue }
            break
        }
        $original=$ctx.Original
        $stage=$ctx.Stage
        if (!$stage -or !$stage.Ready -or $media.Path -ine $iso) { throw '系统映像未通过部署检查。' }
        if (!$vm) {
            if (Get-ManagedVM -Optional -SkipMedia) { throw '部署期间出现同名虚拟机，未接管。' }
            New-ClaudeVM -AutomaticIso $iso
            $vm=Get-ManagedVM -SkipMedia
            $initialId=$vm.Id
            $original=Assert-AutoBlankVM $initialId
        }
        if ((Assert-AutoBlankVM $initialId) -cne $original -or (Get-EntryIdentity $stage.Path $false) -cne $stage.Ready) { throw '确认后磁盘身份已改变，未切换。' }
        $backupRoot='D:\Claude\Backups'
        New-PlainFolder $backupRoot
        $backup=$backupRoot+'\ClaudeDesk-preinstall-'+[guid]::NewGuid().ToString('N')+'.vhdx'
        $current=Get-ManagedVM -SkipMedia
        if ($current.Id -ne $initialId -or $current.State -ne 'Off' -or @(Get-VMSnapshot -VM $current).Count -or
            (Get-VMHardDiskDrive -VM $current).Path -ine $OsDisk) { throw '切换前实例或状态发生变化，已停止。' }
        Assert-BootSecurity $current
        Save-Win11Record -VmId $initialId -DiskId $stage.DiskId -Credential $stage.Credential -ImageSetup:$stage.ImageSetup -Supplement $stage.Supplement -Binding $stage.Binding -AdminAnswer $stage.AdminAnswer
        try {
            Assert-PlainPath $stage.Folder
            Assert-PlainPath $backupRoot
            if ((Get-EntryIdentity $OsDisk $false) -cne $original -or (Get-EntryIdentity $stage.Path $false) -cne $stage.Ready -or
                (Get-EntryIdentity $stage.Folder $true) -cne $stage.FolderId -or (Test-Path -LiteralPath $backup)) { throw '文件发生变化。' }
            # 同一个 NTFS 卷上替换，保留原路径的 Hyper-V 权限并将旧空盘移至独立备份。
            [IO.File]::Replace($stage.Path,$OsDisk,$backup)
        } catch {
            $reason=$_.Exception.Message
            if ((Test-Path -LiteralPath $OsDisk -PathType Leaf) -and (Get-EntryIdentity $OsDisk $false) -ceq $original -and
                !(Test-Path -LiteralPath $backup)) { Remove-Win11Record $initialId }
            throw "未完成系统盘切换，保留现状供核对。$reason"
        }
        if (!(Test-Path -LiteralPath $backup -PathType Leaf) -or (Get-VHD -Path $OsDisk).DiskIdentifier -ne $stage.DiskId) { throw '磁盘切换后复核不符，已停止启动。' }
        Write-Info "已保留原始空盘 $backup。独立备份不会随虚拟机删除。"
        $record=Get-Win11Record $initialId
    } finally {
        if ($ctx.Stage -and $ctx.Stage.Credential) { $ctx.Stage.Credential.Password.Dispose() }
        if ($ctx.Stage) { Remove-AutoStage $ctx.Stage }
    }
    try { Start-Win11Desktop $vm $record -FreshInstall }
    finally { if ($record.Credential) { $record.Credential.Password.Dispose() } }
}
function Invoke-Win11Automatic([switch]$Interactive) {
    $lock=[Threading.Mutex]::new($false,'Global\ClaudeSetup5-AutoWin11')
    $held=$false
    try {
        try { $held=$lock.WaitOne(0) } catch [Threading.AbandonedMutexException] { $held=$true }
        if (!$held) { throw '已有另一个无人值守安装进程正在运行。' }
        Install-Win11Automatic -Interactive:$Interactive
    } finally { if ($held) { $lock.ReleaseMutex() }; $lock.Dispose() }
}

function Show-SetupBootNext {
    Write-Next '安装时只在首次出现 Press any key 时按空格。已进入语言页却无响应时，回到主机选 5 → 15。'
    Write-Info 'Windows 安装完成并进入桌面后，从来宾正常关机，再在主机运行 5 → 20 开启嵌套并继续部署。'
}
function Start-SetupBoot {
    if ($Guest) { throw '请在主机运行。' }
    $vm=Get-ManagedVM -SkipMedia
    $dvds=@(Get-VMDvdDrive -VM $vm -ErrorAction Stop)
    if ($dvds.Count -ne 1) { throw '未找到唯一的受管虚拟光驱，请先在 Hyper-V 管理器核对。' }
    $old=[string]$dvds[0].Path
    $cpu=Get-VMProcessor -VM $vm -ErrorAction Stop
    Write-Step "Windows 安装检查  $HvName  $($vm.State)"
    Write-Info "当前 ISO  $old"
    Write-Info ("嵌套虚拟化 {0}，处理器 {1}，启动内存 {2}，D 盘剩余 {3}" -f $cpu.ExposeVirtualizationExtensions,$cpu.Count,(Format-GB $vm.MemoryStartup),(Format-GB (Get-PSDrive D).Free))
    Write-Info '1 只检查当前 ISO     2 使用当前 ISO 重新启动安装     3 更换 ISO 并启动安装     0 返回'
    Write-Info '2、3 仅在已关机时可用。只在首次安装阶段使用，暂时关闭嵌套以排查兼容问题。'
    $choice=([string](Read-Host '选择')).Trim()
    if ($choice -notin '1','2','3') { return }
    if ($choice -ne '1' -and $vm.State -ne 'Off') {
        throw '请先正常关机。若仅卡在首次语言页且尚未进行分区或安装，正常关机无效时才考虑在 VMConnect 中关闭电源。脚本不会强制断电。'
    }
    if ($choice -eq '3') {
        $raw=Read-Host '粘贴 Windows 11 x64 ISO 完整路径（位于 D 盘共享区外）'
        if (!$raw) { return }
        $target=Resolve-FromScriptDir $raw
        if ($target -ieq $old) { throw '这是原路径。继续使用原路径请选 2。' }
    } else {
        if (!$old) { throw '光驱没有 ISO，关机后用 3 选择安装文件。' }
        $target=$old
    }
    try { $iso=Read-SetupIso $target }
    catch { throw "介质检查未完成。$($_.Exception.Message) 未更改虚拟机配置。" }
    if ($choice -eq '1') { return }
    Write-Note '将从所选 ISO 启动，暂时关闭这台虚拟机的嵌套。保留 TPM、安全启动和原虚拟硬盘。不自动选分区或格式化。'
    if ((Read-Host '确认处于首次安装阶段。1 启动 / 0 取消') -cne '1') { return }
    $now=Get-ManagedVM -SkipMedia
    $drives=@(Get-VMDvdDrive -VM $now -ErrorAction Stop)
    if ($now.Id -ne $vm.Id -or $now.State -ne 'Off' -or $now.DynamicMemoryEnabled -or $drives.Count -ne 1 -or
        [string]$drives[0].Path -ine $old -or $drives[0].ControllerNumber -ne $dvds[0].ControllerNumber -or
        $drives[0].ControllerLocation -ne $dvds[0].ControllerLocation -or
        (Get-VMProcessor -VM $now).ExposeVirtualizationExtensions -ne $cpu.ExposeVirtualizationExtensions) { throw '实例、内存、处理器、光驱或状态不符，取消本次启动。' }
    Assert-BootSecurity $now
    Assert-Iso $iso.Path
    if ((Get-EntryIdentity $iso.Path $false) -cne $iso.Token) { throw 'ISO 在确认期间改变。' }
    $oldOrder=(Get-VMFirmware -VM $now -ErrorAction Stop).BootOrder
    $changedDVD=$changedCPU=$changedOrder=$false
    try {
        if ($old -ine $iso.Path) {
            Set-VMDvdDrive -VMDvdDrive $drives[0] -Path $iso.Path -ErrorAction Stop
            $changedDVD=$true
        }
        if ($cpu.ExposeVirtualizationExtensions) {
            Set-VMProcessor -VM $now -ExposeVirtualizationExtensions $false -ErrorAction Stop
            $changedCPU=$true
        }
        $drive=Get-VMDvdDrive -VM $now -ErrorAction Stop
        if ($drive.Path -ine $iso.Path -or (Get-VMProcessor -VM $now).ExposeVirtualizationExtensions) { throw '配置回读失败。' }
        Set-VMFirmware -VM $now -FirstBootDevice $drive -ErrorAction Stop
        $changedOrder=$true
        Start-ClaudeVM -SetupBoot -ExpectedId $now.Id -ExpectedIso $iso
    } catch {
        $why=$_.Exception.Message
        try {
            $check=Get-ManagedVM -SkipMedia
            if ($check.Id -ne $now.Id -or $check.State -ne 'Off') { throw '状态已变化。' }
            $dvd=Get-VMDvdDrive -VM $check
            if ($dvd.Path -ine $iso.Path) { throw '光驱已变化。' }
            if ($changedOrder -and $oldOrder) { Set-VMFirmware -VM $check -BootOrder $oldOrder -ErrorAction Stop }
            if ($changedCPU) { Set-VMProcessor -VM $check -ExposeVirtualizationExtensions $true -ErrorAction Stop }
            if ($changedDVD) {
                $prev=if ($old) { $old } else { $null }
                Set-VMDvdDrive -VMDvdDrive $dvd -Path $prev -ErrorAction Stop
            }
        } catch { Write-Note "未能完整回退，请在 Hyper-V 管理器核对光驱、启动顺序与嵌套状态。$($_.Exception.Message)" }
        throw "未完成安装启动。$why"
    }
    Show-SetupBootNext
}

# 只修改当前主机用户、当前 VM 的剪贴板选项。保留画面、磁盘及其他设备选项。
function Enable-ClaudeClipboardRedirection([guid]$VmId) {
    if ($Guest -or $VmId -eq [guid]::Empty) { throw '无效的 VMConnect 目标。' }
    $path=Join-Path $env:APPDATA "Microsoft\Windows\Hyper-V\Client\1.0\vmconnect.rdp.$VmId.config"
    $created=![IO.File]::Exists($path)
    Initialize-ClaudeDisplay $VmId -ShareClipboard
    Assert-LocalInput $path
    $before=Get-EntryIdentity $path $false
    $xml=[xml]::new()
    $xml.PreserveWhitespace=$true
    $xml.XmlResolver=$null
    $settings=[Xml.XmlReaderSettings]::new()
    $settings.DtdProcessing='Prohibit'
    $settings.MaxCharactersInDocument=1048576
    $reader=[Xml.XmlReader]::Create($path,$settings)
    try { $xml.Load($reader) } finally { $reader.Dispose() }
    $root=$xml.SelectNodes('/configuration/Microsoft.Virtualization.Client.RdpOptions')
    if ($root.Count -ne 1) { throw 'VMConnect 配置格式异常，保留原文件。' }
    $nodes=$root[0].SelectNodes("setting[@name='ClipboardRedirection']")
    if ($nodes.Count -gt 1) { throw '剪贴板配置不唯一，保留原文件。' }
    if ($nodes.Count -eq 1) {
        $items=$nodes[0].SelectNodes('value')
        if ($items.Count -ne 1 -or $items[0].InnerText.Trim() -notin 'True','False') { throw '无法识别原剪贴板配置。' }
        $value=$items[0]
        if ($value.InnerText.Trim() -eq 'True') { return $created }
    } else {
        $node=$root[0].AppendChild($xml.CreateElement('setting'))
        $node.SetAttribute('name','ClipboardRedirection')
        $node.SetAttribute('type','System.Boolean')
        $value=$node.AppendChild($xml.CreateElement('value'))
    }
    $value.InnerText='True'
    $temp=$path+'.'+[guid]::NewGuid().ToString('N')+'.tmp'
    $stream=[IO.File]::Open($temp,'CreateNew','Write','None')
    try {
        try { $xml.Save($stream) } finally { $stream.Dispose() }
        if ((Get-EntryIdentity $path $false) -cne $before) { throw 'VMConnect 设置已变化，保留新版设置，请重试。' }
        [IO.File]::Replace($temp,$path,[System.Management.Automation.Language.NullString]::Value)
    } finally { if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) } }
    return $true
}
function Repair-ClaudeClipboard {
    Write-Step "修复剪贴板同步  |  $HvName"
    $v=Get-ManagedVM -SkipMedia
    if ($Guest -or $v.State -ne 'Running') { throw '请先用 5 → 7 启动并连接来宾桌面。' }
    $record=Get-Win11Record $v.Id
    try {
        if (!$record.Ready -or !$record.Credential -or $record.ImageSetup -or $record.AdminAnswer) { throw '请先完成来宾账户绑定。' }
        $v=Get-Win11LogonTarget $v.Id $record
        if ($v.State -ne 'Running') { throw '来宾运行状态已改变。' }
        $window=Get-ClaudeConsole $v -Resume
        $other=@(Get-Process -Name vmconnect -ErrorAction SilentlyContinue | Where-Object {
            $_.Id -ne $window.Id -and (!$_.MainWindowTitle -or $_.MainWindowTitle -like "*$HvName*")
        })
        if ($other.Count) { throw '无法唯一确认 VMConnect 窗口，未更改连接。请只保留此虚拟机的一个窗口。' }
        $changed=Enable-ClaudeClipboardRedirection $v.Id
        if ($changed -and $window) {
            # 客户端在建立连接时协商剪贴板通道。仅在原选项关闭时才重开本次窗口。
            $current=Get-ClaudeConsole $v
            if (!$current -or $current.Id -ne $window.Id -or $current.StartTime -ne $window.StartTime -or
                $current.Path -ine "$env:windir\System32\vmconnect.exe") { throw '连接窗口已改变，未断开。' }
            Write-Info '已开启此虚拟机的剪贴板共享。正在重新连接窗口，不注销来宾。'
            if (!$current.CloseMainWindow() -or !$current.WaitForExit(4500)) { throw '设置已保存。请断开旧窗口并用 5 → 7 重连，勿注销或关机。' }
            $window=$null
            [void](Enable-ClaudeClipboardRedirection $v.Id) # 兼容关闭窗口时回写旧选项的版本。
        }
        if (!$window) {
            if (!(Open-ClaudeEnhancedDesktop $v.Id $record -Unattended -NoRecovery)) { return }
            $window=Get-ClaudeConsole $v
        }
        if (!$window) { throw '未找到已核实的增强会话窗口。' }
        $result=Invoke-ClaudeEnhancedStep -VmId $v.Id -Record $record -Window $window -Unlock Clipboard
        switch ($result) {
            'CLIP_OK' { Write-Ok '已启用剪贴板重定向，并核实来宾当前会话的 rdpclip.exe 正在运行。' }
            'CLIP_LIMIT' { Write-Note '剪贴板进程已恢复。策略可能限制方向、格式或文件复制，未改动策略。' }
            'CLIP_POLICY' { Write-Note '来宾策略或增强会话侦听器禁止剪贴板重定向（fDisableClip），未改动策略。'; return }
            'CLIP_MISSING' { Write-Note '来宾缺少系统组件 rdpclip.exe。'; return }
            'CLIP_OWNER' { Write-Note '来宾剪贴板进程的路径或用户不符，未停止进程。'; return }
            'CLIP_SESSION' { Write-Note '请先用 5 → 7 或 5 → 21 连接并解锁绑定账户的增强会话。'; return }
            'CLIP_CLEANUP' { Write-Note '来宾未能清理本次 ClaudeSetup5-Clipboard 临时任务，请核对任务计划程序。'; return }
            'CLIP_FAILED' { Write-Note '无法确认剪贴板进程恢复，请检查来宾任务计划程序，或断开后用 5 → 7 重连。'; return }
            default { Show-ClaudeEnhancedResult $result; return }
        }
        Write-Info '没有读取、清空或覆盖剪贴板。请重新复制短文本，双向粘贴验证。若仍异常，请断开后重新连接。'
    } finally { if ($record.Credential) { $record.Credential.Password.Dispose() } }
}
function Repair-ClaudeInput {
    $v = Get-ManagedVM -SkipMedia
    Write-Step "修复键鼠与连接  |  $HvName"
    if ($v.State -eq 'Paused') {
        if ((Read-Host '虚拟机已暂停。确认主机磁盘空间充足后选 1 恢复 / 0 取消') -cne '1') { return }
        $now=Get-ManagedVM -SkipMedia
        if ($now.Id -ne $v.Id -or $now.State -ne 'Paused') { throw '虚拟机身份或状态已改变。' }
        Resume-VM -VM $now -ErrorAction Stop | Out-Null
    } elseif ($v.State -ne 'Running') {
        throw "当前为 $($v.State)。已关机请选 7 启动，其他状态请在 Hyper-V 管理器核实。"
    }
    Write-Info '若停在 Windows 安装语言页，请保留连接窗口并选 1。只有重连桌面时才关闭旧连接（不要关机）。'
    $answer = ([string](Read-Host '1  安装键鼠操作 / 2  重置并重连 / 3  连接选项 / 4  发送 Ctrl+Alt+Del / 0  返回')).Trim()
    if ($answer -eq '1') { Start-SetupInput; return }
    if ($answer -notin '2','3','4') { return }
    $now = Get-ManagedVM -SkipMedia
    if ($now.Id -ne $v.Id -or $now.State -ne 'Running') { throw '虚拟机身份或运行状态已改变。' }
    if ($answer -ne '3') {
        try {
            $system=Get-SetupSystem $now.Id
            $devices = @('Msvm_Keyboard')
            if ($answer -ne '4') { $devices += 'Msvm_SyntheticMouse' }
            foreach ($class in $devices) {
                try {
                    $dev=Get-SetupDevice $system $class
                    $method = if ($answer -eq '4') { 'TypeCtrlAltDel' } else { 'Reset' }
                    $result = Invoke-CimMethod -InputObject $dev -MethodName $method -ErrorAction Stop
                    if ($null -eq $result.ReturnValue -or $result.ReturnValue -ne 0) { throw "操作不受支持或未成功，返回值 $($result.ReturnValue)" }
                    Write-Ok "$class  $method 请求已完成。"
                } catch { Write-Note "$class  $($_.Exception.Message)" }
            }
        } catch { Write-Note "虚拟设备接口不可用。$($_.Exception.Message)" }
        if ($answer -eq '4') { return }
    }
    if ($answer -eq '3' -and (Get-ClaudeConsole $now)) { throw '请先关闭旧连接窗口，再选择 3。' }
    Open-ClaudeConsole $now -Edit:($answer -eq '3')
    Connect-GuestResources $now.Id
    Write-Info '安装程序无响应请用 5 → 15，不要在安装环境发送 Ctrl+Alt+Del。已进入 Windows 桌面后可用 5 → 23 → 4 观察安全界面。'
}
function Close-ClaudeConsole {
    $v = Get-ManagedVM -SkipMedia
    $p = Get-ClaudeConsole $v
    if ($p -and $p.CloseMainWindow()) {
        Write-Info '已请求关闭本次连接。若有确认框请选择断开，来宾继续运行。'; return
    }
    Write-Info '无法唯一识别本次连接，请点 VMConnect 窗口右上角 ×，选择断开。请勿注销或关机。'
}
function Stop-ClaudeVM {
    $v = Get-ManagedVM -SkipMedia
    if ($v.State -eq 'Off') { Write-Info '已经关机。'; return }
    if ($v.State -ne 'Running') { throw "请先核实虚拟机状态 $($v.State)" }
    if ((Read-Host '请先保存虚拟机中的工作。1 正常关机 / 0 取消') -cne '1') { return }
    $now=Get-ManagedVM -SkipMedia
    if ($now.Id -ne $v.Id -or $now.State -ne 'Running') { throw '确认期间来宾状态发生变化。' }
    Stop-VM -VM $now -Confirm:$false -ErrorAction Stop
    if ((Get-ManagedVM -SkipMedia).State -ne 'Off') { throw '未确认关机完成，请在来宾中正常关机。' }
    Write-Ok '已确认关机。'
}
function Backup-ClaudeVM {
    $v = Get-ManagedVM
    if ($v.State -ne 'Off') { throw '本菜单仅在安全关机后操作，请先运行 5 → 9。' }
    $tag = Get-Date -Format 'yyyyMMdd-HHmmss'
    $key = Read-Host '1 离线检查点 / 2 完整离线导出（不含共享目录和外部 ISO）/ 0 返回'
    if ($key -notin '1','2') { return }
    $now = Get-ManagedVM
    if ($v.Id -ne $now.Id -or $now.State -ne 'Off') { throw '备份前实例状态发生变化。' }
    $v = $now
    if ($key -eq '1') {
        Checkpoint-VM -VM $v -SnapshotName "Claude-$tag" -ErrorAction Stop
        Get-VMSnapshot -VM $v -Name "Claude-$tag" -ErrorAction Stop | Select-Object Name,CreationTime | Out-Host
    } elseif ($key -eq '2') {
        $out = "D:\Claude\Backups\$HvName-$tag"
        $bytes = (Get-PlainFiles $HvRoot | Measure-Object Length -Sum).Sum
        if ((Get-PSDrive D).Free -lt ($bytes + 5GB)) { throw '导出空间不足，请检查 D 盘。' }
        New-PlainFolder $out
        if (Get-ChildItem -LiteralPath $out -Force) { throw '导出目录非空。' }
        Export-VM -VM $v -Path $out -ErrorAction Stop
        if (!(Get-PlainFiles $out | Where-Object Extension -eq '.vhdx' | Select-Object -First 1)) { throw '未找到导出磁盘，请核查。' }
        Write-Ok "导出完成 $out。另备份工作区，保管好 vTPM 保护器。"
    }
}
function Show-VMUsage {
    $v = Get-ManagedVM
    $v | Select-Object Name,State,Uptime,CPUUsage,ProcessorCount,MemoryAssigned,MemoryDemand,Path,SnapshotFileLocation,SmartPagingFilePath | Format-List | Out-Host
    Get-VMHardDiskDrive -VM $v | ForEach-Object { Get-VHD -Path $_.Path | Select-Object Path,ParentPath,FileSize,Size | Format-List | Out-Host }
    Write-Info ("受管目录文件总长 {0}，D 剩余 {1}，检查点 {2}" -f (Format-GB (Get-PlainFiles $HvRoot | Measure-Object Length -Sum).Sum),(Format-GB (Get-PSDrive D).Free),@(Get-VMSnapshot -VM $v).Count)
}


# 双网卡。默认交换机负责上网。第二块只走内部 /30，无网关、无 DNS 注册。
function Set-PrivateAddress([int]$Index,[string]$Address,[bool]$KeepReady=$false,[switch]$CheckOnly) {
    $ErrorActionPreference='Stop'
    if ($Index -le 0 -or $Address -notin '192.168.247.1','192.168.247.2') { throw '地址或接口参数无效。' }
    $ips = @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction Stop | Where-Object { $_.InterfaceIndex -eq $Index -and $_.IPAddress -notlike '169.254.*' })
    if ($ips.Count -and ($ips.Count -ne 1 -or $ips[0].IPAddress -ne $Address -or $ips[0].PrefixLength -ne 30)) { throw '专用接口上已有其他地址，未覆盖。' }
    if ($KeepReady -and $ips.Count -and $ips[0].AddressState -eq 'Preferred') { return }
    foreach ($route in @(Get-NetRoute -AddressFamily IPv4)) {
        if ($route.InterfaceIndex -eq $Index -or $route.DestinationPrefix -eq '0.0.0.0/0') { continue }
        $parts = $route.DestinationPrefix.Split('/')
        $bits = [int]$parts[1]
        if ($bits -le 0) { continue }
        $a = ([ipaddress]$parts[0]).GetAddressBytes()
        $b = ([ipaddress]'192.168.247.0').GetAddressBytes()
        [array]::Reverse($a)
        [array]::Reverse($b)
        $shift = 32-[math]::Min($bits,30)
        if (([bitconverter]::ToUInt32($a,0) -shr $shift) -eq ([bitconverter]::ToUInt32($b,0) -shr $shift)) { throw '192.168.247.0/30 和现有路由冲突，请核查 VPN 或虚拟网络。' }
    }
    if ($CheckOnly) { return }
    if (!$ips.Count) { New-NetIPAddress -InterfaceIndex $Index -IPAddress $Address -PrefixLength 30 -AddressFamily IPv4 | Out-Null }
    Set-DnsClient -InterfaceIndex $Index -RegisterThisConnectionsAddress $false
    for ($retry=0;$retry -lt 15;$retry++) {
        $current = @(Get-NetIPAddress -InterfaceIndex $Index -IPAddress $Address -ErrorAction SilentlyContinue)
        if ($current.Count -eq 1 -and $current[0].AddressState -eq 'Preferred' -and $current[0].PrefixLength -eq 30) { return }
        if ($current.Count -and $current[0].AddressState -eq 'Duplicate') { throw '内部接口地址冲突。' }
        Start-Sleep 1
    }
    throw '内部接口地址尚未就绪。'
}
# 只接受单个 CS5 标记。允许备注末尾的换行、GUID 大小写和花括号差异。
function Get-PrivateSwitchTag($Switch) {
    $note=($Switch.Notes -join "`n").Trim()
    if (!$note) { return '' }
    $owner=[guid]::Empty
    if ($note -match '\ACS5-([0-9a-f{}-]+)\z' -and [guid]::TryParse($Matches[1],[ref]$owner) -and $owner -ne [guid]::Empty) {
        return 'CS5-'+$owner
    }
    throw "交换机 $($Switch.Name)（$($Switch.Id)）有其他备注，已保留。请在 Hyper-V 虚拟交换机管理器中核对名称和用途。"
}

function Assert-PrivateSwitchUse($VM,[guid]$SwitchGuid,[string]$PriorTag) {
    $attached=@(Get-VMNetworkAdapter -All -ErrorAction Stop | Where-Object { !$_.IsManagementOs -and $_.SwitchId -eq $SwitchGuid })
    if ($attached.Count -gt 1 -or ($attached.Count -and ($attached[0].VMId -ne $VM.Id -or $attached[0].Name -ine $SwitchId))) {
        throw "交换机 $SwitchId（$SwitchGuid）有其他虚拟机或非专用网卡连接，未更改。请在 Hyper-V 中核对连接。"
    }
    if ($PriorTag -ceq ('CS5-'+$VM.Id)) { return }
    $all=@(Get-VM -ErrorAction Stop)
    if (@($all | Where-Object Id -eq $VM.Id).Count -ne 1) { throw '当前虚拟机身份已改变，停止重新绑定。' }
    foreach ($other in $all) {
        if ($PriorTag -and $PriorTag -ceq ('CS5-'+$other.Id)) { throw "交换机 $SwitchId 仍归虚拟机 $($other.Name)（$($other.Id)）所有，未接管。" }
        foreach ($snap in @(Get-VMSnapshot -VM $other -ErrorAction Stop)) {
            if (@(Get-VMNetworkAdapter -VMSnapshot $snap -ErrorAction Stop | Where-Object SwitchId -eq $SwitchGuid).Count) {
                throw "虚拟机 $($other.Name) 的检查点仍引用 $SwitchId，未重新绑定。"
            }
        }
    }
}

# 专用交换机和适配器须同时匹配 VM、交换机 ID 及 MAC，避免按网卡显示名称误改物理接口。
function Get-FileAdapter($VM,[switch]$RemoteApp,[switch]$Repair,[hashtable]$ApprovedSwitch) {
    $tag = 'CS5-' + $VM.Id
    $sw = @(Get-VMSwitch -ErrorAction Stop | Where-Object Name -eq $SwitchId)
    if ($ApprovedSwitch -and ($sw.Count -ne 1 -or $sw[0].Id -ne $ApprovedSwitch.Id -or (Get-PrivateSwitchTag $sw[0]) -cne $ApprovedSwitch.Tag)) {
        throw '确认期间交换机身份或标记已改变，已停止。'
    }
    if (!$sw.Count) {
        $new = New-VMSwitch -Name $SwitchId -SwitchType Internal -Notes $tag -ErrorAction Stop
        $sw = @(Get-VMSwitch -Name $SwitchId -ErrorAction Stop)
        if ($sw.Count -ne 1 -or $sw[0].Id -ne $new.Id) { throw '新建专用交换机后无法核对唯一 ID，已停止。' }
    }
    if ($sw.Count -ne 1) { throw "找到 $($sw.Count) 个同名交换机 $SwitchId，未选择或修改。请在 Hyper-V 中核对名称。" }
    $switchGuid = [guid]$sw[0].Id
    if ($sw[0].SwitchType -ne 'Internal' -or $switchGuid -eq [guid]::Empty -or $switchGuid -eq 'c08cb7b8-9b3c-408e-8e30-5e16a3aeb444') {
        throw "交换机 $SwitchId（$switchGuid）类型为 $($sw[0].SwitchType)，需要独立的 Internal 内部交换机。已保留原交换机，请核对同名网络。"
    }
    $prior=Get-PrivateSwitchTag $sw[0]
    if ($prior -cne $tag -and !$Repair) { throw "专用交换机标记缺失或不符。请从主机选择 10 → 1 或 5 → 6 核对归属。" }
    Assert-PrivateSwitchUse $VM $switchGuid $prior
    $physical = $null
    for ($i=0;$i -lt 15;$i++) {
        $hostNics = @(Get-VMNetworkAdapter -ManagementOS | Where-Object { $_.SwitchId -eq $switchGuid })
        if ($hostNics.Count -eq 1 -and $hostNics[0].MacAddress -match '^[A-F0-9]{12}$' -and $hostNics[0].MacAddress -ne '000000000000') {
            $mac = $hostNics[0].MacAddress
            $found = @(Get-NetAdapter | Where-Object { ($_.MacAddress -replace '[:-]','') -eq $mac })
            if ($found.Count -eq 1 -and $found[0].Name -eq "vEthernet ($SwitchId)" -and !$found[0].HardwareInterface) { $physical=$found[0]; break }
        }
        Start-Sleep 1
    }
    if (!$physical) { throw '无法按交换机 ID、MAC 与名称唯一识别内部接口，未修改地址。' }
    if (!$RemoteApp -and !(Get-NetAdapterBinding -Name $physical.Name -ComponentID ms_server).Enabled) { throw '内部网卡未绑定 Microsoft 网络文件和打印机共享。' }
    $nics = @(Get-VMNetworkAdapter -VM $VM | Where-Object { $_.Name -eq $SwitchId -or $_.SwitchId -eq $switchGuid })
    if ($nics.Count -gt 1 -or ($nics.Count -and ($nics[0].Name -ine $SwitchId -or $nics[0].SwitchId -ne $switchGuid -or $nics[0].VMId -ne $VM.Id))) {
        throw "来宾同名网卡重复或连接到其他交换机，未改接。预期交换机 ID 为 $switchGuid。"
    }
    if (!$nics.Count -or $prior -cne $tag) { Set-PrivateAddress $physical.ifIndex '192.168.247.1' -CheckOnly }
    if ($prior -cne $tag) {
        # 仅显式配置时处理空标记或已不存在的旧 VM。确认后对同一交换机重新做一次完整检查。
        if (!$ApprovedSwitch) {
            $why=if ($prior) { "原标记 $prior 对应的虚拟机已不存在" } else { '没有归属标记' }
            Write-Note "$SwitchId（$switchGuid）$why。已核对内部接口、网卡和检查点，没有其他虚拟机占用。"
            if (!(Confirm-NumberCode "仅在确认这是 Claude 专用网络时继续。将绑定到 $($VM.Name)（$($VM.Id)），使用 192.168.247.0/30，今后随该虚拟机清理")) { throw '已取消，未重新绑定交换机。' }
            return (Get-FileAdapter $VM -RemoteApp:$RemoteApp -Repair -ApprovedSwitch @{Id=$switchGuid;Tag=$prior;Mac=$mac})
        }
        if ($ApprovedSwitch.Mac -ine $mac) { throw '确认期间主机内部网卡已改变，已停止。' }
        Set-VMSwitch -VMSwitch $sw[0] -Notes $tag -ErrorAction Stop
        $check=Get-VMSwitch -Id $switchGuid -ErrorAction Stop
        if ($check.Name -ine $SwitchId -or (Get-PrivateSwitchTag $check) -cne $tag) { throw '交换机绑定写入后校验失败。' }
        Write-Ok '已修复专用交换机的归属标记。'
    }
    if (!$nics.Count) { Add-VMNetworkAdapter -VM $VM -Name $SwitchId -SwitchName $SwitchId }
    for ($i=0;$i -lt 15;$i++) {
        $nics = @(Get-VMNetworkAdapter -VM $VM | Where-Object { $_.Name -eq $SwitchId -or $_.SwitchId -eq $switchGuid })
        if (!$nics.Count) { Start-Sleep -Milliseconds 400; continue }
        if ($nics.Count -ne 1 -or $nics[0].VMId -ne $VM.Id -or $nics[0].Name -ne $SwitchId -or $nics[0].SwitchId -ne $switchGuid) { throw '来宾专用网卡冲突。' }
        if ($nics[0].MacAddress -match '^[A-F0-9]{12}$' -and $nics[0].MacAddress -ne '000000000000') {
            Set-PrivateAddress $physical.ifIndex '192.168.247.1' -KeepReady ([bool]$RemoteApp)
            return $nics[0].MacAddress
        }
        Start-Sleep 1
    }
    throw '来宾专用网卡尚未就绪，请稍后重试。'
}
function Initialize-ClaudePrivateNetwork($VM,$Session,[switch]$RemoteApp,[switch]$Repair) {
    $mac = Get-FileAdapter $vm -RemoteApp:$RemoteApp -Repair:$Repair
    if ($mac -notmatch '^[A-F0-9]{12}$' -or $mac -eq '000000000000') { throw '来宾网卡尚未就绪，请稍后重试。' }
    $idx = Invoke-Command -Session $Session -ArgumentList $mac -ErrorAction Stop -ScriptBlock {
        param($addr)
        for ($i=0;$i -lt 12;$i++) {
            $items = @(Get-NetAdapter | Where-Object { ($_.MacAddress -replace '[:-]','') -eq $addr })
            if ($items.Count -eq 1) { return [int]$items[0].ifIndex }
            Start-Sleep 2
        }
        throw '未能按 MAC 唯一定位来宾专用网卡。'
    }
    Invoke-Command -Session $Session -ScriptBlock (Get-Command Set-PrivateAddress).ScriptBlock -ArgumentList $idx,'192.168.247.2',([bool]$RemoteApp) -ErrorAction Stop
    return $mac
}

function Assert-ShareRule($Rule,[string]$Tag,[string]$RuleName=$SwitchId,[string]$ListenPort='445') {
    if ($null -eq $Rule -or @($Rule).Count -ne 1 -or $Rule.Name -ne $RuleName -or $Rule.Description -cne $Tag -or
        [string]$Rule.Enabled -ne 'True' -or $Rule.Action -ne 'Allow' -or $Rule.Direction -ne 'Inbound') { throw '共享防火墙规则缺失、禁用或同名冲突。' }
    $addr = $Rule | Get-NetFirewallAddressFilter
    $port = $Rule | Get-NetFirewallPortFilter
    $iface = $Rule | Get-NetFirewallInterfaceFilter
    if (($addr.LocalAddress -join ',') -ne '192.168.247.1' -or ($addr.RemoteAddress -join ',') -ne '192.168.247.2' -or
        ($port.LocalPort -join ',') -ne $ListenPort -or $port.Protocol -notin 'TCP','6' -or
        ($iface.InterfaceAlias -join ',') -ne "vEthernet ($SwitchId)") { throw '专用防火墙规则的地址、接口或端口与预期不符。' }
}
function Assert-ShareAccount($Account,[string]$Tag,[switch]$New) {
    if (!$Account -or $Account.Name -ne 'ClaudeFiles' -or $Account.Description -cne $Tag -or !$Account.SID -or
        (!$New -and !$Account.Enabled)) { throw '账户名称、归属或启用状态不符。不会接管、重置或启用旧账户。' }
    foreach ($group in 'S-1-5-32-544','S-1-5-32-551','S-1-5-32-555','S-1-5-32-578') {
        if (@(Get-LocalGroupMember -SID $group -ErrorAction Stop | Where-Object { $_.SID.Value -eq $Account.SID.Value }).Count) {
            throw '共享账户具有额外的管理、备份或远程登录权限，拒绝使用。'
        }
    }
}
function Assert-ShareAccess($Share,$Account,[string]$Tag) {
    if ($null -eq $Share -or @($Share).Count -ne 1 -or $Share.Name -ne $ShareName -or $Share.Description -cne $Tag -or
        $Share.Path -ine $Workspace -or !$Share.EncryptData -or $Share.CachingMode -ne 'None' -or $Share.FolderEnumerationMode -ne 'AccessBased') { throw '已有共享路径、归属或加密条件不符。' }
    $access = @(Get-SmbShareAccess -Name $ShareName -ErrorAction Stop)
    if ($access.Count -ne 1 -or $access[0].AccessControlType -ne 'Allow' -or $access[0].AccessRight -ne 'Change' -or
        $access[0].AccountName -ine ("$env:COMPUTERNAME\"+$Account.Name)) { throw '共享 ACL 必须仅包含专用本地账户的更改权限。' }
    $id = ([Security.Principal.NTAccount]$access[0].AccountName).Translate([Security.Principal.SecurityIdentifier])
    if ($id.Value -ne $Account.SID.Value) { throw '共享账户 SID 不符。' }
}
function Get-ShareManifest {
    # 初次发布共享使用确认时的清单，检查文件名、卷与文件 ID、大小、修改时间。
    $files = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::OrdinalIgnoreCase)
    Get-PlainFiles $Workspace | ForEach-Object {
        if ($_.Name -match '^(ClaudeSetup.*\.(ps1|zip)|setup-claude-desktop\.ps1|test_gateway\.py|_meta\.json)$' -or
            $_.Extension -in '.msix','.iso','.vhd','.vhdx','.avhdx') { throw '共享目录含安装文件、配置元数据或虚拟盘，请先核查。' }
        $files.Add($_.FullName,(Get-EntryIdentity $_.FullName $false))
    }
    return ,$files
}
function Assert-ShareManifest($Expected) {
    if ($null -eq $Expected) { throw '缺少授权清单，未发布共享。' }
    $current = Get-ShareManifest
    if ($current.Count -ne $Expected.Count) { throw '共享文件数量自授权后发生变化。' }
    foreach ($pair in $current.GetEnumerator()) {
        if (!$Expected.ContainsKey($pair.Key) -or $Expected[$pair.Key] -cne $pair.Value) { throw "共享文件发生变化，请重新核对 $($pair.Key)" }
    }
}
function New-SharePassword {
    # 只在主机使用已有预设作为前缀，另加三类字符和 144 位随机数。
    $base = Get-Win11InitialPassword
    try { $pass = $base.Copy() } finally { $base.Dispose() }
    $rng = [Security.Cryptography.RandomNumberGenerator]::Create()
    $bytes = [byte[]]::new(18)
    try {
        $rng.GetBytes($bytes)
        foreach ($c in ('A7!'+[Convert]::ToBase64String($bytes)).ToCharArray()) { $pass.AppendChar($c) }
        return $pass
    } catch { $pass.Dispose(); throw }
    finally { $rng.Dispose(); [array]::Clear($bytes,0,$bytes.Length) }
}
function Test-SharePrerequisites($VM,[switch]$OnConnect,[switch]$Unattended) {
    Assert-DriveD
    Assert-PlainPath $Workspace
    if ((Test-IsUnder $ScriptDir $Workspace) -or ($MsixPath -and (Test-IsUnder (Resolve-FromScriptDir $MsixPath) $Workspace))) { throw '安装工具或安装包不能位于可写共享区。' }
    $tag = 'CS5-' + $VM.Id
    $acct = Get-LocalUser -ErrorAction Stop | Where-Object Name -eq ClaudeFiles
    $share = @(Get-SmbShare -ErrorAction Stop | Where-Object Name -eq $ShareName)
    if ($Unattended -and !$share.Count) { throw '首次发布共享需单独授权，本次自动验收不创建共享。' }
    if (!$OnConnect -or !$share.Count) {
        Write-Note 'SMB 共享按账户授权。主机防火墙关闭时，专用 445 规则不生效。开启时，该规则也不能收窄已有的放行范围。请先核查其他接口和网络策略。'
        if (!(Confirm-NumberCode "将 $Workspace 整个目录读写共享给来宾，创建专用账户、内部网络和限定 445 规则。请先核对敏感资料")) { throw '已取消。' }
    }
    if ($acct) { Assert-ShareAccount $acct $tag }
    if ($share.Count) {
        if (!$acct -or $share.Count -ne 1) { throw '共享名称或账户冲突。' }
        Assert-ShareAccess -Share $share[0] -Account $acct -Tag $tag
    }
    $rules = @(Get-NetFirewallRule -PolicyStore ActiveStore -ErrorAction Stop | Where-Object Name -eq $SwitchId)
    if ($rules.Count) { Assert-ShareRule $rules[0] $tag; if ($rules.Count -ne 1) { throw '防火墙存在重复规则。' } }
    $smb = Get-SmbServerConfiguration -ErrorAction Stop
    if (!$smb.EnableSMB2Protocol -or !$smb.RejectUnencryptedAccess -or (Get-Service LanmanServer).Status -ne 'Running') { throw '请先核查主机 SMB 服务、SMB 2/3 与拒绝未加密访问策略。' }
    if ($share.Count -and !(Test-PlainDirectory $Workspace)) { throw '已配置的工作区遗失，拒绝重建同名共享。' }
    Initialize-Workspace
    $approvedRoot = Get-EntryIdentity $Workspace $true
    $manifest=$null
    if (!$share.Count) {
        $manifest = Get-ShareManifest
        $count=$manifest.Count
        if ($count -gt 0 -and !(Confirm-NumberCode "共享区已有 $count 个文件，确认允许来宾修改和删除其中全部内容")) { throw '未授权已有项目，已取消。' }
    } else {
        # 已有共享不枚举全部项目。再次核实固定根目录及 ACL，避免向错误目标续装。
        if (!(Test-PlainDirectory $Workspace)) { throw '原共享目录已丢失，请核查。' }
    }
    foreach ($dir in 'Input','Projects','Output','Temp') { Assert-PlainPath "$Workspace\$dir" }
    return [pscustomobject]@{Root=$approvedRoot;Exists=($share.Count -gt 0);HasRule=($rules.Count -eq 1);Files=$manifest;Sid=[string]$acct.SID.Value}
}
function Enable-FileShare($VM,$Approved,[switch]$AutoShare) {
    $tag = 'CS5-' + $VM.Id
    $name = 'ClaudeFiles'
    $principal = "$env:COMPUTERNAME\$name"
    $createdUser=$createdShare=$createdRule=$false
    $pass=$store=$null
    $slot="ClaudeFiles-$($VM.Id)"
    $added = @()
    Assert-PlainPath $Workspace
    $rootToken = Get-EntryIdentity $Workspace $true
    if (!$Approved -or $Approved.Root -cne $rootToken) { throw '工作区根目录自授权后已变化。' }
    $acct = Get-LocalUser -ErrorAction Stop | Where-Object Name -eq $name
    $existing = @(Get-SmbShare -ErrorAction Stop | Where-Object Name -eq $ShareName)
    if ($acct) { Assert-ShareAccount $acct $tag }
    if ($Approved.Exists -ne ($existing.Count -gt 0) -or $Approved.Sid -cne [string]$acct.SID.Value) { throw '账户或共享在预检后发生变化。' }
    if ($existing.Count) {
        if (!$acct -or $existing.Count -ne 1) { throw '同名共享冲突。' }
        Assert-ShareAccess -Share $existing[0] -Account $acct -Tag $tag
    }
    try {
        $rule = @(Get-NetFirewallRule -PolicyStore ActiveStore | Where-Object Name -eq $SwitchId)
        if (!$rule.Count) {
            New-NetFirewallRule -Name $SwitchId -DisplayName 'Claude VM - SMB internal only' -Description $tag -Direction Inbound -Action Allow -InterfaceAlias "vEthernet ($SwitchId)" -Protocol TCP -LocalPort 445 -LocalAddress '192.168.247.1' -RemoteAddress '192.168.247.2' -Profile Any | Out-Null
            $createdRule=$true
        }
        Assert-ShareRule (Get-NetFirewallRule -Name $SwitchId -PolicyStore ActiveStore -ErrorAction Stop) $tag
        if (!$acct) {
            $pass = if ($AutoShare) { New-SharePassword }
                    else { Read-Host '为主机独立普通账户 ClaudeFiles 设置至少 14 位强密码，仅用于来宾共享' -AsSecureString }
            if (!$pass -or $pass.Length -lt 14) { throw '密码不足 14 位。' }
            $acct = New-LocalUser -Name $name -Password $pass -Description $tag -Disabled -AccountNeverExpires -ErrorAction Stop
            $createdUser=$true
        }
        Assert-ShareAccount $acct $tag -New:$createdUser
        $sid = $acct.SID
        Assert-PlainPath $Workspace
        if ((Get-EntryIdentity $Workspace $true) -cne $rootToken) { throw '授权后工作区根目录改变。' }
        if (!$existing.Count) {
            Assert-ShareManifest $Approved.Files
            $acl = Get-Acl -LiteralPath $Workspace
            $old = @($acl.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier]) | Where-Object { $_.IdentityReference.Value -eq $sid.Value })
            if (!$old.Count) {
                $added = @(
                    [Security.AccessControl.FileSystemAccessRule]::new($sid,'ReadAndExecute, Write','None','None','Allow')
                    [Security.AccessControl.FileSystemAccessRule]::new($sid,'Modify','ContainerInherit, ObjectInherit','InheritOnly','Allow')
                )
                foreach ($ace in $added) { $acl.AddAccessRule($ace) }
                Set-Acl -LiteralPath $Workspace -AclObject $acl -ErrorAction Stop
            }
        }
        $acl = Get-Acl -LiteralPath $Workspace
        $mine = @($acl.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier]) | Where-Object { $_.IdentityReference.Value -eq $sid.Value })
        if (@($mine | Where-Object { $_.AccessControlType -ne 'Allow' -or ([int]$_.FileSystemRights -band 0xC0000) }).Count -or
            !@($mine | Where-Object { ([int]$_.FileSystemRights -band 0x301BF) -eq 0x301BF -and ([int]$_.InheritanceFlags -band 3) -eq 3 }).Count) {
            throw '共享根目录 NTFS 权限不符合预期，请核实专用账户权限。'
        }
        if (!$existing.Count) {
            New-SmbShare -Name $ShareName -Path $Workspace -Description $tag -CachingMode None -ChangeAccess $principal -EncryptData $true -FolderEnumerationMode AccessBased -ErrorAction Stop | Out-Null
            $createdShare=$true
        }
        Assert-ShareAccess -Share (Get-SmbShare -Name $ShareName -ErrorAction Stop) -Account $acct -Tag $tag
        $now=Get-LocalUser -SID $sid -ErrorAction Stop
        Assert-ShareAccount $now $tag -New:$createdUser
        if ($createdUser) { Enable-LocalUser -SID $sid -ErrorAction Stop }
        $now=Get-LocalUser -SID $sid -ErrorAction Stop
        Assert-ShareAccount $now $tag
        if ($AutoShare) {
            # 主机与来宾分别用各自当前用户的 DPAPI。仅复用同一 VM、同一 SID、同一次设置的密码。
            $store=[Microsoft.Win32.Registry]::CurrentUser.CreateSubKey('Software\ClaudeSetup5\AutoWin11')
            if (!$createdUser) {
                $saved=[string]$store.GetValue($slot) -split '\|',3
                if ($saved[0] -and $saved[0] -ne $sid.Value) { throw '共享密码记录的账户 SID 不符，未重置。' }
                if ($saved.Count -eq 3 -and $saved[1] -eq [string]$now.PasswordLastSet.ToUniversalTime().Ticks -and
                    (!$now.PasswordExpires -or $now.PasswordExpires -gt (Get-Date))) {
                    $pass=ConvertTo-SecureString -String $saved[2] -ErrorAction Stop
                } else {
                    if (!$existing.Count -or !(Confirm-NumberCode '已验证的旧共享缺少有效密码记录。确认生成新密码并重置 ClaudeFiles，旧密码将失效')) { throw '未重置现有共享账户。' }
                    $pass=New-SharePassword
                    Assert-ShareAccount (Get-LocalUser -SID $sid -ErrorAction Stop) $tag
                    Set-LocalUser -SID $sid -Password $pass -ErrorAction Stop
                    $now=Get-LocalUser -SID $sid -ErrorAction Stop
                    Assert-ShareAccount $now $tag
                }
            }
            $record=@($sid.Value,$now.PasswordLastSet.ToUniversalTime().Ticks,(ConvertFrom-SecureString $pass)) -join '|'
            $store.SetValue($slot,$record)
            if ($store.GetValue($slot) -cne $record) { throw '主机共享密码加密保存失败。' }
            Write-Ok "已核对加密共享，专用账户 $principal 的密码已加密保存。"
            return [pscredential]::new($principal,$pass.Copy())
        }
        Write-Ok "主机已核对加密共享和专用账户 $principal。仍需在来宾桌面验证 Z 盘读写。"
    } catch {
        $reason = $_.Exception.Message
        # 仅撤销本次新增且身份仍匹配的授权。不覆盖原 ACL，不改管理员原有账户或防火墙策略。
        if ($createdUser) {
            try {
                $who=Get-LocalUser -SID $acct.SID -ErrorAction Stop
                if ($who.Description -cne $tag -or $who.Name -ne $name) { throw '身份变化' }
                Disable-LocalUser -SID $acct.SID -ErrorAction Stop
            } catch { Write-Note '请立即核查本次新建的 ClaudeFiles 账户是否已禁用。' }
        }
        if ($createdShare) {
            try {
                $ours=Get-SmbShare -Name $ShareName -ErrorAction Stop
                if ($ours.Description -cne $tag -or $ours.Path -ine $Workspace) { throw '共享身份变化' }
                Remove-SmbShare -Name $ShareName -Force -ErrorAction Stop
            } catch { Write-Note "请核查本次创建的共享 $ShareName。" }
        }
        if ($added.Count) {
            try {
                Assert-PlainPath $Workspace
                if ((Get-EntryIdentity $Workspace $true) -cne $rootToken) { throw '根目录变化' }
                $acl = Get-Acl -LiteralPath $Workspace
                foreach ($ace in $added) { $acl.RemoveAccessRuleSpecific($ace) }
                Set-Acl -LiteralPath $Workspace -AclObject $acl -ErrorAction Stop
            } catch { Write-Note "请核查 $Workspace 中本次新增的专用账户权限。" }
        }
        if ($createdRule) {
            try {
                $ours=Get-NetFirewallRule -Name $SwitchId -PolicyStore PersistentStore -ErrorAction Stop
                Assert-ShareRule $ours $tag
                Remove-NetFirewallRule -Name $SwitchId -PolicyStore PersistentStore -ErrorAction Stop
            } catch { Write-Note "请核查本次创建的防火墙规则 $SwitchId。" }
        }
        if ($createdUser) {
            try {
                $who=Get-LocalUser -SID $acct.SID -ErrorAction Stop
                if ($who.Enabled -or $who.Description -cne $tag -or $who.Name -ne $name) { throw '账户发生变化' }
                Remove-LocalUser -SID $acct.SID -ErrorAction Stop
                if ($store) { $store.DeleteValue($slot,$false) }
            } catch { Write-Note '专用账户未能安全撤销，请核实。' }
        }
        throw "共享配置未完成。$reason。专用网卡、地址及工作区为重试保留。"
    } finally {
        if ($pass) { $pass.Dispose() }
        if ($store) { $store.Dispose() }
    }
}


function Assert-GuestRoute([string]$Mac) {
    if ($Mac -notmatch '^[A-F0-9]{12}$' -or $Mac -eq '000000000000') { throw '缺少专用网卡记录，请在主机更新 5 → 6。' }
    $ifaces=@(Get-NetAdapter | Where-Object { ($_.MacAddress -replace '[:-]','') -eq $Mac })
    $ips=@(Get-NetIPAddress -IPAddress '192.168.247.2' -AddressFamily IPv4 -ErrorAction Stop)
    if ($ifaces.Count -ne 1 -or $ips.Count -ne 1 -or $ips[0].PrefixLength -ne 30 -or
        $ips[0].InterfaceIndex -ne $ifaces[0].ifIndex -or $ips[0].AddressState -ne 'Preferred') { throw '来宾专用地址与网卡不匹配。' }
    $best=@(Find-NetRoute -RemoteIPAddress '192.168.247.1' -ErrorAction Stop | Where-Object { $_.DestinationPrefix })
    if ($best.Count -ne 1 -or $best[0].DestinationPrefix -ne '192.168.247.0/30' -or
        $best[0].InterfaceIndex -ne $ips[0].InterfaceIndex -or $best[0].NextHop -ne '0.0.0.0') { throw '到共享的实际路由不再经过预期的内部直连接口，拒绝发送凭据。' }
}
function Assert-GuestMapping([string]$Remote,[string]$Owner,[switch]$IdentityOnly) {
    $mapped = @(Get-SmbMapping -ErrorAction Stop | Where-Object LocalPath -eq 'Z:')
    if ($mapped.Count -ne 1 -or $mapped[0].RemotePath -ine $Remote) { throw 'Z 盘目标不符，未执行读写。' }
    if (!('ClaudeSetup51.Network' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Text;
using System.Runtime.InteropServices;
namespace ClaudeSetup51 {
    public static class Network {
        [DllImport("mpr.dll",CharSet=CharSet.Unicode,ExactSpelling=true)]
        private static extern int WNetGetUserW(string path, StringBuilder user, ref int size);
        public static string User() {
            int size=512;
            var buf=new StringBuilder(size);
            int error=WNetGetUserW("Z:",buf,ref size);
            if(error!=0) throw new InvalidOperationException("无法确认 Z 盘连接身份，Windows "+error);
            return buf.ToString();
        }
    }
}
'@ -ErrorAction Stop
    }
    # WNet 有时只返回短名或来宾登录名。只核对 Z: 实际指向的服务器和共享。
    $server,$share=$Remote.TrimStart('\').Split('\')
    $expected="$Owner\ClaudeFiles"
    $qualified=@($expected,"$server\ClaudeFiles","ClaudeFiles@$Owner")
    $reported=[ClaudeSetup51.Network]::User().Trim()
    if ($reported -notin $qualified) {
        $me=[Security.Principal.WindowsIdentity]::GetCurrent().Name
        try {
            $connections=@(Get-SmbConnection -ServerName $server -ErrorAction Stop | Where-Object {
                $_.ServerName -ieq $server -and $_.ShareName -ieq $share -and
                ($_.UserName -ieq $me -or $_.UserName -in $qualified -or $_.UserName -ieq 'ClaudeFiles')
            })
        } catch { throw "Z 盘已连接，但无法读取该共享的 SMB 凭据身份。预期为 $expected，未执行读写。" }
        if ($connections.Count -ne 1 -or !$connections[0].Encrypted) {
            throw "Z 盘已连接，但未找到唯一匹配的加密 SMB 连接。预期为 $expected，未执行读写。"
        }
        # UserName 是登录身份，Credential 才是访问共享时使用的账户名。
        $actual=([string]$connections[0].Credential).Trim()
        # 仅在核实目标和唯一加密连接后，兼容带当前来宾机名前缀的 ClaudeFiles。
        $guestName=[Environment]::MachineName
        if ($actual -notin $qualified -and $actual -notin 'ClaudeFiles','\ClaudeFiles',"$guestName\ClaudeFiles") {
            throw "Z 盘的 SMB 账户为「$actual」，预期为「$expected」，当前来宾机名为「$guestName」。未断开连接，未执行读写。"
        }
    }
    if ($IdentityOnly) { return }
    foreach ($dir in 'Z:\Projects','Z:\Temp') {
        $attr = [IO.File]::GetAttributes($dir)
        if (!($attr -band 16) -or ($attr -band 1024)) { throw "共享目录异常 $dir" }
    }
}


# 映射必须属于来宾的交互桌面。内置 Administrator 未开启管理员批准模式时，资源管理器本身也有管理权限。
function Assert-GuestDesktopSession {
    $sessionId=[Diagnostics.Process]::GetCurrentProcess().SessionId
    if (!$Guest -or !$sessionId -or ![Environment]::UserInteractive) { throw '请在来宾登录桌面使用此入口。' }
    if (!(Test-IsAdmin)) { return }
    $sid=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $policy=Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' -ErrorAction Stop
    if ($sid -match '^S-1-5-21-(?:\d+-){3}500$' -and $policy.FilterAdministratorToken -ne 1) {
        foreach ($p in @(Get-CimInstance Win32_Process -Filter "Name='explorer.exe' AND SessionId=$sessionId")) {
            if ((Invoke-CimMethod -InputObject $p -MethodName GetOwnerSid).Sid -eq $sid) { return }
        }
    }
    throw '请从来宾登录桌面运行，不要选择以管理员身份运行。'
}
# 仅由主机直连的交互任务调用。只操作本会话内来自 Claude MSIX 安装目录的窗口。
function Show-GuestClaudeWindow {
    try { Assert-GuestDesktopSession } catch { return 4111 }
    if ($ExtraArgs -cne [string][Diagnostics.Process]::GetCurrentProcess().SessionId) { return 4111 }
    $pkg=Get-InstalledClaude -Strict
    if (!$pkg -or !$pkg.InstallLocation) { return 4112 }
    Add-Type -Namespace ClaudeSetup522 -Name AppWindow -MemberDefinition @'
[DllImport("user32.dll")] public static extern bool ShowWindowAsync(IntPtr window, int command);
[DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr window);
[DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
[DllImport("user32.dll")] public static extern bool IsZoomed(IntPtr window);
'@ -ErrorAction Stop
    $requested=$false
    $window=[IntPtr]::Zero
    $until=[datetime]::UtcNow.AddSeconds(30)
    do {
        $app=Get-ClaudeDesktopProcesses @($pkg.InstallLocation) |
            Where-Object { $_.MainWindowHandle -ne [IntPtr]::Zero -and $_.MainWindowTitle } | Select-Object -First 1
        if ($app) {
            if ($app.MainWindowHandle -ne $window) {
                $window=$app.MainWindowHandle
                if (![ClaudeSetup522.AppWindow]::IsZoomed($window)) {
                    [void][ClaudeSetup522.AppWindow]::ShowWindowAsync($window,3) # SW_SHOWMAXIMIZED
                }
                $focusRequested=$false
                $focusUntil=[datetime]::UtcNow.AddSeconds(2)
            }
            if ([ClaudeSetup522.AppWindow]::IsZoomed($window)) {
                if (!$focusRequested -and [ClaudeSetup522.AppWindow]::GetForegroundWindow() -ne $window) {
                    [void][ClaudeSetup522.AppWindow]::SetForegroundWindow($window)
                    $focusRequested=$true
                }
                if ([ClaudeSetup522.AppWindow]::GetForegroundWindow() -eq $window) { return 0 }
            }
            if ([datetime]::UtcNow -ge $focusUntil) { return 4114 }
        } elseif (!$requested) {
            # 未运行或只剩托盘图标时，按已注册的应用入口激活一次。
            Open-ClaudeDesktop
            $requested=$true
        }
        Start-Sleep -Milliseconds 150
    } while ([datetime]::UtcNow -lt $until)
    return 4113
}
function Start-GuestDesktop {
    $script:MapStep='来宾桌面与共享配置'
    Assert-GuestDesktopSession
    if ($Action -ne 'GuestMap' -and !(Get-InstalledClaude)) { Write-Info '来宾未安装 Claude，跳过映射与自动启动。'; return }
    $mac = [string](Get-ItemPropertyValue 'HKCU:\Software\ClaudeSetup5' -Name PrivateMac -ErrorAction SilentlyContinue)
    if (!$mac) { throw '未找到网卡记录，请先在主机运行 5 → 6 更新来宾。' }
    $server = '192.168.247.1'
    $remote = '\\192.168.247.1\ClaudeWork$'
    $owner = [string](Get-ItemPropertyValue 'HKCU:\Software\ClaudeSetup5' -Name ShareHost)
    if ($owner -notmatch '^[a-zA-Z0-9-]{1,15}$') { throw '来宾没有受管的共享参数，请在主机执行 5 → 6。' }
    $script:MapStep='专用网卡、路由与 TCP 445'
    $online = $false
    for ($i=0;$i -lt 15;$i++) {
        if (Get-NetIPAddress -AddressFamily IPv4 -IPAddress '192.168.247.2' -ErrorAction SilentlyContinue) {
            $tcp = [Net.Sockets.TcpClient]::new()
            try {
                Assert-GuestRoute $mac
                $tcp.Client.Bind([Net.IPEndPoint]::new([ipaddress]'192.168.247.2',0))
                $try = $tcp.ConnectAsync($server,445)
                if ($try.Wait(1200) -and $tcp.Connected) { $online=$true; break }
            } catch {} finally { $tcp.Dispose() }
        }
        Start-Sleep 2
    }
    Assert-GuestRoute $mac
    if (!$online) { throw '未连通主机内部接口 445。请检查专用网卡、网络冲突和防火墙。' }
    $script:MapStep='Z 盘占用与共享凭据'
    $z = @(Get-SmbMapping -ErrorAction Stop | Where-Object LocalPath -eq 'Z:')
    if ($z.Count -gt 1 -or ($z.Count -and $z[0].RemotePath -ine $remote)) { throw 'Z 盘映射已用于其他位置，未替换。' }
    $secret = Get-ItemPropertyValue -LiteralPath 'HKCU:\Software\ClaudeSetup5' -Name ShareSecret -ErrorAction SilentlyContinue
    if ($Action -eq 'GuestMap' -and !$secret) { throw '未找到加密共享密码，请在主机重新执行 1 → 2。' }
    if ($secret -and $z.Count -and [string]$z[0].Status -ne 'OK') {
        # 只修复能核实目标和账户的旧持久映射，不强制断开正在使用的连接。
        $old=Get-ItemProperty -LiteralPath 'HKCU:\Network\Z' -ErrorAction SilentlyContinue
        if ($old.RemotePath -ine $remote -or $old.UserName -ine "$owner\ClaudeFiles") { throw '无法核实脱机 Z 盘归属，未替换。' }
        Remove-SmbMapping -InputObject $z[0] -UpdateProfile -Confirm:$false -ErrorAction Stop
        $z=@()
    }
    if (!$z.Count) {
        if (Get-PSDrive -Name Z -ErrorAction SilentlyContinue) { throw '盘符 Z 已被占用。' }
        $cmd = Get-Command New-SmbMapping
        $remembered = Get-ItemProperty -LiteralPath 'HKCU:\Network\Z' -ErrorAction SilentlyContinue
        if ($remembered -and $remembered.RemotePath -ine $remote) { throw 'Windows 已保存其他 Z 盘连接，未更改。' }
        if ($remembered.UserName -and $remembered.UserName -ine "$owner\ClaudeFiles") { throw 'Z 盘保存的账户不属于专用共享。' }
        $argsMap = @{LocalPath='Z:';RemotePath=$remote;Persistent=$true}
        if ($cmd.Parameters.ContainsKey('RequirePrivacy')) { $argsMap.RequirePrivacy=$true }
        $useSaved=if ($secret) { 'Auto' }
                  elseif ($remembered -and $remembered.UserName -ieq "$owner\ClaudeFiles") { '1' }
                  else { Read-Host '共享凭据。1 使用 Windows 保存的凭据 / 2 输入密码 / 0 取消' }
        if ($useSaved -notin 'Auto','1','2') { return }
        if ($useSaved -eq 'Auto') {
            # 每次登录直接用当前用户解密的凭据连接，避免 Windows 提前恢复无密码的持久盘。
            $script:MapStep='解密当前来宾用户的共享凭据'
            $password=ConvertTo-SecureString -String $secret -ErrorAction Stop
            try {
                $cred=[pscredential]::new("$owner\ClaudeFiles",$password)
                $argsMap.Persistent=$false
                if ($cmd.Parameters.ContainsKey('Credential')) { $argsMap.Credential=$cred }
                else {
                    # 旧版 SmbShare 只接受字符串，限本进程内传参，不交给外部命令行。
                    $argsMap.UserName=$cred.UserName
                    $argsMap.Password=$cred.GetNetworkCredential().Password
                }
                Assert-GuestRoute $mac
                $script:MapStep='建立 SMB 映射'
                New-SmbMapping @argsMap -ErrorAction Stop | Out-Null
            } finally { $argsMap.Clear(); $password.Dispose() }
        } elseif ($useSaved -eq '1') {
            Assert-GuestRoute $mac
            New-SmbMapping @argsMap -ErrorAction Stop | Out-Null
        } else {
            $password = Read-Host "输入主机 $owner\ClaudeFiles 的独立密码" -AsSecureString
            $cred = [pscredential]::new("$owner\ClaudeFiles",$password)
            try {
                if ($cmd.Parameters.ContainsKey('Credential')) {
                    $argsMap.Credential = $cred
                    if ($cmd.Parameters.ContainsKey('SaveCredentials') -and (Read-Host '1 保存共享凭据到当前来宾账户 / 0 不保存') -ceq '1') { $argsMap.SaveCredentials=$true }
                    Assert-GuestRoute $mac
                    New-SmbMapping @argsMap -ErrorAction Stop | Out-Null
                } else { Assert-GuestRoute $mac; New-PSDrive -Name Z -PSProvider FileSystem -Root $remote -Persist -Scope Global -Credential $cred -ErrorAction Stop | Out-Null }
            } finally { $password.Dispose() }
        }
    }
    $script:MapStep='Z 盘路径与连接身份'
    Assert-GuestRoute $mac
    # 仅等待盘符可见，不重复提交密码或重新建立连接。
    for ($i=0;$i -lt 10 -and ![IO.Directory]::Exists('Z:\');$i++) { Start-Sleep -Milliseconds 500 }
    if (![IO.Directory]::Exists('Z:\')) { throw 'Z 盘尚未连接，请核查共享和来宾网络。自动部署可在主机重试 1 → 2。' }
    Assert-GuestMapping $remote $owner
    $script:MapStep='Z:\Temp 读写验证'
    $id = [guid]::NewGuid().ToString('N')
    $probe = "Z:\Temp\$id.tmp"
    $fs = [IO.FileStream]::new($probe,[IO.FileMode]::CreateNew,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None,4096,[IO.FileOptions]::DeleteOnClose)
    try { $fs.WriteByte(88); $fs.Flush(); $fs.Position=0; if ($fs.ReadByte() -ne 88) { throw '共享读回不一致。' } }
    finally { $fs.Dispose() }
    Write-Ok 'Z 盘读写成功。请在 Cowork 里选择 Z:\Projects 下具体项目。'
    if ($Action -eq 'GuestMap') { return }
    if (Test-ClaudeRunning) { Write-Note 'Claude 已在运行。若映射较晚，请完全退出后重新使用此入口。'; return }
    Open-ClaudeDesktop
}


# PowerShell Direct 仅在部署或验收时使用，无需开启 WinRM。
function Open-GuestSession($VM,[switch]$AutoBind,[switch]$ForCowork,[switch]$RemoteApp) {
    if ($ForCowork) { $AutoBind=$true }
    if ($VM.State -ne 'Running') { throw '请启动并登录来宾。' }
    $record=Get-Win11Record $VM.Id
    $cred=$null
    try {
        if ($record.ImageSetup) {
            if ($AutoBind) { throw '未绑定镜像账户。请先完成 1 → 1，或用 5 → 19 绑定现有账户。' }
            $choice=Enable-ExistingWin11Logon -DeploymentVmId $VM.Id
            if ($choice -cne 'ONCE') {
                $record=Get-Win11Record $VM.Id
                if (!$record.Linked) { throw '未绑定，已暂停。准备好来宾账户后可用 5 → 19 绑定。' }
            }
        }
        if ($AutoBind -and !$record.Credential) { throw '未找到已核实的部署账户，请先用 5 → 19 绑定来宾账户。' }
        if ($record.Credential) {
            $cred=$record.Credential
            if (!$record.Ready) { throw '请先用 5 → 17 完成来宾首次登录。' }
        } else {
            $cred=Get-Credential -Message '仅本次连接。输入来宾已登录本地管理员的 .\用户名 和非空密码，不能用 PIN。'
            if (!$cred) { throw '已取消。' }
        }
        if (!$cred.Password.Length) { throw '不能使用空密码。请先在来宾的 设置 → 账户 → 登录选项 → 密码 中添加密码。' }
        if ($record) {
            $target=Get-Win11LogonTarget $VM.Id $record
            if ($AutoBind -and $target.Uptime.TotalSeconds -lt 45) {
                Write-Info '等待来宾启动并自动登录。'
                $deadline=[datetime]::UtcNow.AddMinutes(3)
                while ($target.State -eq 'Running' -and $target.Uptime.TotalSeconds -lt 45) {
                    if ([datetime]::UtcNow -ge $deadline) { throw '来宾启动超时。' }
                    Start-Sleep -Seconds 3
                    $target=Get-Win11LogonTarget $VM.Id $record
                }
            }
            if ($target.State -ne 'Running') { throw '来宾运行状态已改变，未提交凭据。' }
            if ($ForCowork) {
                # 只有绑定账户的增强会话已连接且桌面已解锁，才启动来宾验收。
                Write-Info '[虚拟机] 正在用绑定账户连接 RDP 增强会话，桌面就绪后自动开始 Cowork 测试。'
                if (!(Open-ClaudeEnhancedDesktop $VM.Id $record -ExistingOnly -ForCowork)) {
                    throw '未确认 RDP 增强会话已连接并解锁，未启动虚拟机 Cowork 测试。请用 5 → 21 检查连接后重试。'
                }
            }
        }
        try { $s=New-PSSession -VMId $VM.Id -Credential $cred -ErrorAction Stop }
        catch {
            if ($record.Linked) { throw '无法连接已绑定的来宾账户。请确认桌面和 PowerShell Direct 服务已就绪，若已改密请用 5 → 19 → 2。' }
            throw 'PowerShell Direct 连接失败。请确认来宾桌面已就绪，使用来宾管理员账户及非空密码。5 → 18 可查看账户提示。'
        }
    } finally { if ($cred) { $cred.Password.Dispose() } }
    if ($RemoteApp) { return $s } # 发布端自行核对登录身份，RemoteApp 会话可能没有 explorer.exe。
    try {
        Invoke-Command -Session $s -ArgumentList ([bool]$AutoBind) -ErrorAction Stop -ScriptBlock {
            param([bool]$WaitDesktop)
            $me = [Security.Principal.WindowsIdentity]::GetCurrent()
            if (![Security.Principal.WindowsPrincipal]::new($me).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw '需要来宾管理权限。' }
            # 复用同一已验证会话等待桌面，不循环尝试密码。
            $deadline=[datetime]::UtcNow.AddSeconds(90)
            do {
                $users = @(Get-CimInstance Win32_Process -Filter "Name='explorer.exe'" | ForEach-Object { (Invoke-CimMethod -InputObject $_ -MethodName GetOwnerSid).Sid })
                if ($me.User.Value -in $users) { break }
                if (!$WaitDesktop -or $users.Count -or [datetime]::UtcNow -ge $deadline) { throw '请使用此账户登录来宾桌面后再试。' }
                Start-Sleep -Seconds 2
            } while ($true)
            if ($env:SystemDrive -ine 'C:' -or [Environment]::OSVersion.Version.Build -lt 22000) { throw '需要系统盘为 C 的 Windows 11 来宾。' }
        }
        return $s
    } catch { Remove-PSSession $s; throw }
}
function Copy-GuestInput($Session,[string]$Path,[string]$Destination,[string]$Expected) {
    Assert-LocalInput $Path
    if ($Destination -notmatch '^C:\\ProgramData\\ClaudeSetup5\\(ClaudeSetup\.ps1|setup-claude-desktop\.ps1|test_gateway\.py|Claude\.msix)$') { throw '拒绝向非约定的来宾路径写文件。' }
    $hash = (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
    if ($Expected -and $hash -ine $Expected) { throw "原件在校验后发生变化 $Path" }
    $tmp = $Destination+'.'+[guid]::NewGuid().ToString('N')+'.partial'
    $size = (Get-Item -LiteralPath $Path -Force).Length
    $same = Invoke-Command -Session $Session -ArgumentList $Destination,$hash,$size -ScriptBlock {
        param($p,$sha,$bytes)
        $ErrorActionPreference='Stop'
        if (Test-Path -LiteralPath $p) {
            if ([IO.File]::GetAttributes($p) -band 1040) { throw '来宾目标是目录或链接。' }
            if ((Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash -eq $sha) { return $true }
        }
        if ((Get-PSDrive -Name C -ErrorAction Stop).Free -lt ([long]$bytes + 512MB)) { throw '来宾 C 盘空间不足，未开始传输。' }
        return $false
    } -ErrorAction Stop
    if ($same) { return }
    Write-Info "分阶段传入并核对 $Destination"
    try {
        Copy-Item -LiteralPath $Path -Destination $tmp -ToSession $Session -ErrorAction Stop
        Invoke-Command -Session $Session -ArgumentList $tmp,$Destination,$hash -ScriptBlock {
            param($t,$p,$sha)
            $ErrorActionPreference='Stop'
            if (([IO.File]::GetAttributes($t) -band 1040) -or (Get-FileHash -LiteralPath $t -Algorithm SHA256).Hash -ne $sha) { throw '临时文件校验失败，未替换来宾原件。' }
            if (Test-Path -LiteralPath $p) {
                if ([IO.File]::GetAttributes($p) -band 1040) { throw '拒绝替换目录或链接。' }
                [IO.File]::Replace($t,$p,[System.Management.Automation.Language.NullString]::Value)
            } else { [IO.File]::Move($t,$p) }
            if ((Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash -ne $sha) { throw '来宾文件回读校验失败。' }
        } -ErrorAction Stop
    } finally {
        try {
            Invoke-Command -Session $Session -ArgumentList $tmp -ScriptBlock {
                param($t)
                if ([IO.File]::Exists($t) -and !([IO.File]::GetAttributes($t) -band 1040)) { [IO.File]::Delete($t) }
            } -ErrorAction Stop
        } catch { Write-Note "来宾可能残留本次未完成传输文件 $tmp" }
    }
}
function Assert-GuestScript($Session) {
    Invoke-Command -Session $Session -ArgumentList (Get-GuestScriptHash) -ErrorAction Stop -ScriptBlock {
        param($sha)
        $p='C:\ProgramData\ClaudeSetup5\ClaudeSetup.ps1'
        foreach ($item in 'C:\ProgramData','C:\ProgramData\ClaudeSetup5',$p) {
            if ([IO.File]::GetAttributes($item) -band 1024) { throw '来宾工具路径发生重定向。' }
        }
        if (!$sha -or (Get-FileHash -LiteralPath $p -Algorithm SHA256 -ErrorAction Stop).Hash -ine $sha) { throw '来宾主脚本与主机版本不一致，请先在主机运行 5 → 6。' }
    }
}


function Install-GuestTools($Session,$Package,[switch]$ScriptOnly) {
    $tools = 'C:\ProgramData\ClaudeSetup5'
    Invoke-Command -Session $Session -ScriptBlock (Get-Command Assert-PlainPath).ScriptBlock -ArgumentList $tools -ErrorAction Stop
    Invoke-Command -Session $Session -ArgumentList $tools -ScriptBlock {
        param($dir)
        $ErrorActionPreference='Stop'
        $adm = [Security.Principal.SecurityIdentifier]::new('S-1-5-32-544')
        $sys = [Security.Principal.SecurityIdentifier]::new('S-1-5-18')
        $user = [Security.Principal.WindowsIdentity]::GetCurrent().User
        if (!(Test-Path -LiteralPath $dir)) {
            $acl = [Security.AccessControl.DirectorySecurity]::new()
            $acl.SetAccessRuleProtection($true,$false)
            $acl.SetOwner($adm)
            foreach ($sid in @($adm,$sys)) { $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($sid,'FullControl','ContainerInherit, ObjectInherit','None','Allow')) }
            $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($user,'ReadAndExecute','ContainerInherit, ObjectInherit','None','Allow'))
            [void][IO.Directory]::CreateDirectory($dir,$acl)
        }
        $rules = Get-Acl -LiteralPath $dir
        if (!$rules.AreAccessRulesProtected -or $rules.GetOwner([Security.Principal.SecurityIdentifier]).Value -ne $adm.Value) { throw '来宾安装目录的所有者或权限不符。' }
        foreach ($entry in $rules.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier])) {
            if ($entry.AccessControlType -eq 'Allow' -and $entry.IdentityReference.Value -notin $adm.Value,$sys.Value -and ([int]$entry.FileSystemRights -band 0xD0156)) { throw '来宾安装目录存在额外写权限。' }
        }
    } -ErrorAction Stop
    $copy=Join-Path ([IO.Path]::GetTempPath()) ('ClaudeGuest-'+[guid]::NewGuid().ToString('N')+'.ps1')
    try {
        $hash=Get-GuestScriptHash $copy
        Copy-GuestInput -Session $Session -Path $copy -Destination "$tools\ClaudeSetup.ps1" -Expected $hash
    } finally { [IO.File]::Delete($copy) }
    if ($ScriptOnly) { return }
    foreach ($pair in @(@($SetupScript,$SetupSha256),@($TestScript,$TestSha256))) {
        if (Test-Path -LiteralPath $pair[0] -PathType Leaf) {
            Copy-GuestInput -Session $Session -Path $pair[0] -Destination "$tools\$(Split-Path $pair[0] -Leaf)" -Expected $pair[1]
        } else { Write-Note "未传入缺失的配套文件 $($pair[0])" }
    }
    if ($Package) {
        Copy-GuestInput -Session $Session -Path $Package.Path -Destination "$tools\Claude.msix" -Expected $Package.SHA256
    }
}
# 部署时桌面已经登录。仅本次借用该用户的交互令牌，不在 PowerShell Direct 或 SYSTEM 下映射。
function Invoke-GuestDriveTask {
    param([ValidateSet('GuestMap','GuestDisconnect','GuestStart','CoworkUI','GuestFocus','GuestMcpCheckUI')][string]$Mode='GuestMap',[string]$Check,[string]$LocalScript,$Peer,[string]$WatchPath)
    $ErrorActionPreference='Stop'
    $name='ClaudeSetup5-'+[guid]::NewGuid().ToString('N')
    $user=[Security.Principal.WindowsIdentity]::GetCurrent().Name
    $principal=New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited
    $argsLine='-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "C:\ProgramData\ClaudeSetup5\ClaudeSetup.ps1" -Guest -Action '+$Mode
    if ($Mode -eq 'GuestMap') { $argsLine+=' -ExtraArgs '+$name }
    if ($Mode -eq 'GuestMcpCheckUI') { $argsLine='-WindowStyle Hidden '+$argsLine+' -ClaudeProfile '+$ClaudeProfile }
    $ui=$Mode -eq 'CoworkUI'
    $statusKey='HKCU:\Software\ClaudeSetup5'
    $limit=90
    if ($Mode -eq 'GuestMcpCheckUI') { $limit=240 }
    if ($Mode -eq 'GuestFocus') {
        # 此处的 Check 是主机名。再次核对当前用户唯一的增强桌面，子进程也须核对实际会话号。
        $ids=@(Get-Process -Name explorer -ErrorAction SilentlyContinue | Where-Object { $_.SessionId -gt 0 } | Select-Object -ExpandProperty SessionId -Unique)
        if ($ids.Count -ne 1 -or [ClaudeSetup515.OwnConsole]::Inspect($Check,[int]$ids[0],$null) -ne 'ENHANCED') {
            throw '来宾增强桌面已锁定、断开或不唯一，未启动 Claude。'
        }
        $argsLine='-WindowStyle Hidden '+$argsLine+' -ExtraArgs '+[int]$ids[0]
        $limit=45
    }
    if ($ui) {
        if ($Check -cnotmatch '^(docs|work|share)-[a-f0-9]{32}\z') { throw '测试参数无效。' }
        $label='虚拟机'
        if ($LocalScript) {
            if ($LocalScript -ine $PSCommandPath -or $Guest) { throw '本机脚本路径不符。' }
            $label='本机'
            $argsLine='-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "'+$LocalScript+'" -Action CoworkUI'
        }
        $argsLine='-WindowStyle Hidden '+$argsLine+' -ExtraArgs '+$name+'-'+$Check
        $limit=1320
        $last='START'
        $reported=1
        $fileSeen=$null
        if (!(Test-Path -LiteralPath $statusKey)) { New-Item -Path $statusKey -Force | Out-Null }
    }
    $job=New-ScheduledTaskAction -Execute "$env:windir\System32\WindowsPowerShell\v1.0\powershell.exe" -Argument $argsLine
    $settings=New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Seconds ($limit+30))
    Register-ScheduledTask -TaskName $name -Action $job -Principal $principal -Settings $settings -ErrorAction Stop | Out-Null
    try {
        if ($ui) { New-ItemProperty -LiteralPath $statusKey -Name $name -Value 'START' -PropertyType String -ErrorAction Stop | Out-Null }
        $running=$true
        $start=(Get-Date).AddSeconds(-2)
        Start-ScheduledTask -TaskName $name -ErrorAction Stop
        $timer=[Diagnostics.Stopwatch]::StartNew()
        $next=15
        while ($timer.Elapsed.TotalSeconds -lt $limit) {
            if ($Mode -eq 'GuestFocus') { Start-Sleep -Milliseconds 200 } else { Start-Sleep -Seconds 1 }
            $info=Get-ScheduledTaskInfo -TaskName $name
            $running=$info.LastRunTime -lt $start -or (Get-ScheduledTask -TaskName $name).State -in 'Running','Queued'
            if ($ui) {
                if ($Peer) { Receive-CoworkProgress $Peer | Out-Null }
                $steps=@((Get-ItemPropertyValue -LiteralPath $statusKey -Name $name -ErrorAction Stop) -split "`n")
                $detail=$steps[-1]
                while ($reported -lt $steps.Count) {
                    $stage=$steps[$reported]
                    $reported++
                    if ($stage.StartsWith('ERROR ')) { throw $stage.Substring(6) }
                    if ($stage -eq 'UI_DONE') { break }
                    $last=$stage
                    Write-Host "    [$label] $last"
                }
                $seconds=[int]$timer.Elapsed.TotalSeconds
                if ($running -and $seconds -ge $next) {
                    if ($last -eq 'START') { Write-Host "    [$label] 已用 $seconds 秒，正在等候交互桌面启动。" }
                    else { Write-Host "    [$label] 已用 $seconds 秒。$last" }
                    $next=$seconds+15
                }
                if ($last -eq 'START' -and $seconds -ge 30) { throw '交互任务未启动，请确认桌面已登录、脚本可读并且任务计划程序正常。' }
                # UIA 可能卡在跨进程调用中。独立检查结果，切换手动前先确认桌面助手已退出。
                if ($running -and $last -ne 'START') {
                    if ($WatchPath -and $null -eq $fileSeen -and (Test-Path -LiteralPath $WatchPath)) { $fileSeen=$seconds }
                    $timeout=($seconds -ge 60 -and !$last.StartsWith('[5/6]'))
                    if ($timeout -or ($null -ne $fileSeen -and $seconds -ge $fileSeen+5)) {
                        Stop-ScheduledTask -TaskName $name -ErrorAction Stop
                        for ($n=0;$n -lt 10;$n++) {
                            if ((Get-ScheduledTask -TaskName $name).State -notin 'Running','Queued') {
                                $running=$false
                                if ($null -eq $fileSeen) { Write-Host "    [$label] 界面识别超时，已停止自动操作。" }
                                return
                            }
                            Start-Sleep -Milliseconds 300
                        }
                        throw '无法确认桌面助手已停止。请先查看当前任务，避免重复发送。'
                    }
                }
                if (!$running -and $info.LastTaskResult -ne 0) { $info=Get-ScheduledTaskInfo -TaskName $name }
                if (!$running -and ($info.LastTaskResult -ne 0 -or $detail -cne 'UI_DONE')) {
                    throw "桌面自动化异常退出（返回码 $($info.LastTaskResult)）。最后进度 $last"
                }
                $cancel=$false
                try { if ([Console]::KeyAvailable) { $cancel=[Console]::ReadKey($true).Key -in [ConsoleKey]::D0,[ConsoleKey]::NumPad0 } } catch {}
                if ($cancel) {
                    if ($Peer) { $Peer.Stop=$true }
                    throw '已停止验收。已发出的 Cowork 任务可能仍在运行。'
                }
            }
            if ($running) { continue }
            if ($Mode -eq 'GuestFocus' -and $info.LastTaskResult -ne 0) {
                $info=Get-ScheduledTaskInfo -TaskName $name
                switch ($info.LastTaskResult) {
                    4111 { throw '交互任务未进入刚核实的来宾桌面，请用 5 → 21 重新连接。' }
                    4112 { throw '来宾当前账户未安装 Claude Desktop，请先完成 1 → 2。' }
                    4113 { throw '未在 30 秒内找到 Claude 主窗口。请在来宾中检查应用启动状态。' }
                    4114 { throw '已找到 Claude 窗口，但未确认前台最大化。请在来宾任务栏选择 Claude。' }
                    4115 { throw '来宾无法激活应用，请检查 Claude Desktop 能否从来宾开始菜单打开。' }
                }
            }
            if ($info.LastTaskResult -eq 0) { return }
            if ($Mode -eq 'GuestMap') {
                $detail=Get-ItemPropertyValue -LiteralPath 'HKCU:\Software\ClaudeSetup5' -Name $name -ErrorAction SilentlyContinue
                if ($detail) { throw "来宾映射失败（返回码 $($info.LastTaskResult)）。$detail" }
                if ($info.LastTaskResult -eq 4101) { throw '来宾 Z 盘路径或 SMB 账户校验失败。未执行读写。' }
            }
            throw "来宾桌面任务失败，返回码 $($info.LastTaskResult)。"
        }
        if ($ui) { throw "Cowork 桌面测试超时，最后进度 $last" }
        throw '等待来宾桌面任务超时。'
    } finally {
        if (($ui -or $Mode -eq 'GuestFocus' -or $Mode -eq 'GuestMcpCheckUI') -and $running) { Stop-ScheduledTask -TaskName $name -ErrorAction SilentlyContinue }
        if ($ui -or $Mode -eq 'GuestMap') { Remove-ItemProperty -LiteralPath $statusKey -Name $name -ErrorAction SilentlyContinue }
        Unregister-ScheduledTask -TaskName $name -Confirm:$false -ErrorAction Stop
    }
}
function Set-GuestLinks($Session,[bool]$AutoStart,[bool]$Rdp,[string]$PrivateMac,[switch]$AutoMap) {
    Invoke-Command -Session $Session -ArgumentList $env:COMPUTERNAME,$AutoStart,$Rdp,$PrivateMac,([bool]$AutoMap) -ErrorAction Stop -ScriptBlock {
        param($computer,$automatic,$enhanced,$addr,$mapOnly)
        $ErrorActionPreference='Stop'
        if ($enhanced) { Set-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server' -Name fDenyTSConnections -Value 0 }
        $rk = 'HKCU:\Software\ClaudeSetup5'
        if (!(Test-Path -LiteralPath $rk)) { New-Item -Path $rk | Out-Null }
        New-ItemProperty -LiteralPath $rk -Name PrivateMac -Value $addr -PropertyType String -Force | Out-Null
        New-ItemProperty -LiteralPath $rk -Name ShareHost -Value $computer -PropertyType String -Force | Out-Null
        $shell = New-Object -ComObject WScript.Shell
        try {
            $dir = 'C:\ProgramData\ClaudeSetup5'
            $desktop = [Environment]::GetFolderPath('Desktop')
            $startup = [Environment]::GetFolderPath('Startup')
            $links = @(
                @($desktop,'Claude 工作环境','GuestStart'),
                @($desktop,'Claude 管理菜单','Menu'),
                @($desktop,'Claude 安装或升级','Install')
            )
            if ($mapOnly) { $links += ,@($startup,'Claude 工作环境','GuestMap') }
            elseif ($automatic) { $links += ,@($startup,'Claude 工作环境','GuestStart') }
            foreach ($row in $links) {
                $p = Join-Path $row[0] ($row[1]+'.lnk')
                if (!$row[0] -or $row[0] -notmatch '^C:\\') { throw '来宾桌面或启动目录不是本机 C 盘路径。' }
                $parent = [IO.DirectoryInfo]::new($row[0])
                while ($parent) {
                    if (!$parent.Exists -or ($parent.Attributes -band 1024)) { throw "来宾快捷方式父路径不可用或包含链接 $parent" }
                    $parent = $parent.Parent
                }
                if (Test-Path -LiteralPath $p) {
                    if (([IO.File]::GetAttributes($p) -band 1040) -or $shell.CreateShortcut($p).Arguments -notlike "*$dir\ClaudeSetup.ps1*") { throw "来宾快捷方式重名 $p" }
                }
                $tmpLink = Join-Path $row[0] (([guid]::NewGuid().ToString('N'))+'.lnk')
                $l = $shell.CreateShortcut($tmpLink)
                $l.TargetPath = "$env:windir\System32\WindowsPowerShell\v1.0\powershell.exe"
                $l.Arguments = '-NoProfile -ExecutionPolicy Bypass -File "'+$dir+'\ClaudeSetup.ps1" -Guest -Action '+$row[2]
                $l.WorkingDirectory = $dir
                $l.Save()
                if ([IO.File]::Exists($p)) { [IO.File]::Replace($tmpLink,$p,[System.Management.Automation.Language.NullString]::Value) }
                else { [IO.File]::Move($tmpLink,$p) }
            }
        } finally { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($shell) }
    }
}

# 只在连接已部署的桌面时运行。共用一次来宾会话，两项独立检查，失败不关闭连接。
function Connect-GuestResources([guid]$VmId,$Session,[switch]$Unattended,[switch]$Sync) {
    $s=$Session
    try {
        $vm=Get-ManagedVM -SkipMedia
        if ($Guest -or $vm.Id -ne $VmId -or $vm.State -ne 'Running') { throw '虚拟机身份或运行状态已改变。' }
        if (!$s) { $s=Open-GuestSession $vm -AutoBind }
        try {
            if (!$Session -or $Sync) { Install-GuestTools $s $null }
            Install-GuestEnvironment -ShareOnly -AutoShare -ConnectedSession $s -AutoVmId $VmId -Unattended:$Unattended
        }
        catch { Write-Note "共享连接未完成。$($_.Exception.Message) 可用 5 → 6 重试。" }
        Enable-ConnectedProxy $VmId $s
    } catch { Write-Note "暂未自动连接共享与代理。$($_.Exception.Message) 请核对 5 → 19 的账户绑定，或用 5 → 6 配置共享。" }
    finally { if (!$Session -and $s) { Remove-PSSession $s -ErrorAction SilentlyContinue } }
}

function Enable-ConnectedProxy([guid]$VmId,$Session) {
    try { Show-GuestProxy -ConnectedSession $Session -ExpectedId $VmId }
    catch { Write-Note "代理未能自动启用。$($_.Exception.Message) 可用 5 → 22 重试。" }
}

function Install-GuestEnvironment([switch]$ShareOnly,[guid]$AutoVmId=[guid]::Empty,[switch]$AutoShare,$ConnectedSession,[switch]$Unattended) {
    $vm = Get-ManagedVM
    $autoBind=($AutoVmId -ne [guid]::Empty)
    $onConnect=($null -ne $ConnectedSession)
    if ($autoBind) { $AutoShare=$true }
    if (($autoBind -and $vm.Id -ne $AutoVmId) -or ($onConnect -and (!$ShareOnly -or !$autoBind))) { throw '部署目标已变化。' }
    if (!$ShareOnly -and !(Get-VMProcessor -VM $vm).ExposeVirtualizationExtensions) { throw '请先开启嵌套。' }
    $s = $ConnectedSession
    if (!$s) { $s = Open-GuestSession $vm -AutoBind:$autoBind }
    try {
        $m = $null
        if (!$ShareOnly) {
            $m = Find-Msix
            if ([IO.Path]::GetExtension($m.Path) -ne '.msix' -or $m.Name -ne $PkgName -or $m.Arch -notin 'x64','neutral' -or $m.Publisher -notmatch 'Anthropic' -or (Test-IsUnder $m.Path $Workspace)) { throw '请在共享区外准备正确的 x64 MSIX。' }
            Assert-LocalInput $m.Path
            $digest = (Get-FileHash -LiteralPath $m.Path -Algorithm SHA256).Hash
            Test-MsixSignature $m.Path
            $m | Add-Member -NotePropertyName SHA256 -NotePropertyValue $digest
        }
        if (!$onConnect) {
            foreach ($pair in @(@($SetupScript,$SetupSha256),@($TestScript,$TestSha256))) {
                if ((Test-Path -LiteralPath $pair[0]) -and (Get-FileHash -LiteralPath $pair[0] -Algorithm SHA256).Hash -ne $pair[1]) { throw "请先核对配套原件 $($pair[0])" }
            }
        }
        $approved = Test-SharePrerequisites $vm -OnConnect:$onConnect -Unattended:$Unattended
        if (!$onConnect) { Install-GuestTools $s $m }
        Assert-GuestScript $s
        $mac = Initialize-ClaudePrivateNetwork $vm $s -Repair:($ShareOnly -and !$onConnect -and !$Unattended)
        # 已授权且来宾仍有对应凭据时只恢复映射，保留原密码、快捷方式和 RDP 设置。
        if ($onConnect -and $approved.Exists -and $approved.HasRule) {
            $ready=Invoke-Command -Session $s -ArgumentList $mac,$env:COMPUTERNAME -ErrorAction Stop -ScriptBlock {
                param($addr,$computer)
                $cfg=Get-ItemProperty -LiteralPath 'HKCU:\Software\ClaudeSetup5' -ErrorAction SilentlyContinue
                return ($cfg.PrivateMac -eq $addr -and $cfg.ShareHost -eq $computer -and [bool]$cfg.ShareSecret)
            }
            if ($ready) {
                Invoke-Command -Session $s -ScriptBlock (Get-Command Invoke-GuestDriveTask).ScriptBlock -ErrorAction Stop
                Write-Ok '来宾 Z 盘已连接，身份及读写验证通过。'
                return
            }
        }
        if ($Unattended) { throw '共享参数或加密凭据不完整，自动验收不会更改授权或重置密码。' }
        $auto = !$AutoShare -and (Read-Host '来宾登录后自动映射并启动 Claude。1 启用 / 0 保持原状') -ceq '1'
        $rdp = !$onConnect -and (Read-Host '增强会话需远程桌面。1 启用来宾 RDP（不改防火墙）/ 0 保持原状') -ceq '1'
        Set-GuestLinks -Session $s -AutoStart $auto -Rdp $rdp -PrivateMac $mac -AutoMap:$AutoShare
        $guestRestart=$false
        if (!$ShareOnly) {
            Assert-GuestScript $s
            foreach ($dvd in @(Get-VMDvdDrive -VM $vm)) { if ($dvd.Path) { Set-VMDvdDrive -VMDvdDrive $dvd -Path $null } }
            Write-Info '来宾内启用 VMP 并安装 MSIX。如策略阻止远程安装，请在来宾桌面双击 Claude 安装或升级。'
            $guestRestart=Invoke-Command -Session $s -ErrorAction Stop -ScriptBlock {
                $exe = "$env:windir\System32\WindowsPowerShell\v1.0\powershell.exe"
                & $exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File 'C:\ProgramData\ClaudeSetup5\ClaudeSetup.ps1' -Guest -Action Install | Out-Host
                if ($LASTEXITCODE -eq 3010) { Write-Host '请重启来宾 Windows 后再使用。'; return $true }
                if ($LASTEXITCODE -ne 0) { throw '来宾自动安装未通过，请使用来宾桌面「Claude 安装或升级」，再在主机重试原部署入口以完成共享。' }
                return $false
            }
        }
        $checkVM = Get-ManagedVM
        if ($checkVM.Id -ne $vm.Id -or $checkVM.State -ne 'Running') { throw '来宾已变化，停止共享。' }
        if ($AutoShare) {
            Assert-GuestScript $s
            $shareCred=Enable-FileShare $vm $approved -AutoShare
            try {
                Invoke-Command -Session $s -ArgumentList $shareCred,$mac -ErrorAction Stop -ScriptBlock {
                    param([pscredential]$share,$addr)
                    $ErrorActionPreference='Stop'
                    $rk='HKCU:\Software\ClaudeSetup5'
                    try {
                        $cfg=Get-ItemProperty -LiteralPath $rk
                        if ($cfg.PrivateMac -ine $addr -or $share.UserName -ine ($cfg.ShareHost+'\ClaudeFiles') -or
                            $share.Password.Length -lt 14) { throw '来宾共享参数或账户不匹配。' }
                        $encrypted=ConvertFrom-SecureString -SecureString $share.Password
                        New-ItemProperty -LiteralPath $rk -Name ShareSecret -Value $encrypted -PropertyType String -Force | Out-Null
                        if ((Get-ItemPropertyValue -LiteralPath $rk -Name ShareSecret) -cne $encrypted) { throw '来宾共享密码加密保存失败。' }
                    } finally { $share.Password.Dispose() }
                }
            } finally { $shareCred.Password.Dispose() }
            Write-Ok '已在来宾加密保存共享密码，并设置每次登录自动映射 Z 盘。'
            if (!$onConnect) { Enable-ConnectedProxy $vm.Id $s }
            if ($guestRestart) {
                Write-Next '来宾安装返回 3010。请保存工作，在虚拟机内重启 Windows。Z 盘尚未验证，登录后将自动映射并检查读写。'
                return
            }
            try {
                Invoke-Command -Session $s -ScriptBlock (Get-Command Invoke-GuestDriveTask).ScriptBlock -ErrorAction Stop
                Write-Ok '当前来宾桌面 Z 盘已通过身份及读写验证。'
            } catch { throw "$($_.Exception.Message) 尚未确认 Z 盘读写。请在来宾双击「Claude 工作环境」查看原因，重新登录也会自动重试。" }
        } else { Enable-FileShare $vm $approved }
        if (!$onConnect) { Write-Next '用来宾桌面「Claude 工作环境」启动。主机菜单 2、3 选虚拟机设置和测试中转，菜单 4 可在两端同时验收 Cowork。' }
    } finally { if (!$onConnect) { Remove-PSSession $s } }
}
function Invoke-HyperDeployment([switch]$AutoBind) {
    if ($Guest) { throw '请从主机部署。' }
    if (!(Initialize-HyperHost)) { return }
    $vm = Get-ManagedVM -Optional -AllowPending
    if (!$vm -or $vm.Notes -clike 'ClaudeSetup/5 pending *') {
        New-ClaudeVM
        $vm=Get-ManagedVM
        if (!(Get-VMProcessor -VM $vm).ExposeVirtualizationExtensions) {
            Start-ClaudeVM -SetupBoot -ExpectedId $vm.Id
            Show-SetupBootNext
            return
        }
    }
    $needsShutdown=($vm.State -eq 'Running' -and !(Get-VMProcessor -VM $vm).ExposeVirtualizationExtensions)
    if ($AutoBind -or $needsShutdown) {
        $existingLogin=Get-Win11Record $vm.Id
        if ($existingLogin -and $existingLogin.Credential) { $existingLogin.Credential.Password.Dispose() }
        if ($AutoBind -and $existingLogin -and !$existingLogin.Ready) { throw '来宾账户尚未就绪。请等待 1 → 1 完成。已安装的系统可用 5 → 19 绑定，无需重装。' }
    }
    if ($needsShutdown) {
        if ($existingLogin -and ($existingLogin.Ready -or $existingLogin.ImageSetup -or $existingLogin.Supplement)) {
            Start-ClaudeVM -Deploy:$AutoBind -SkipResources
            Write-Info '启用嵌套需要关机。请先正常关闭来宾，再运行 1 → 2 继续部署。'
        } else {
            Open-ClaudeConsole $vm
            Show-SetupBootNext
        }
        return
    }
    Enable-ClaudeNesting
    Start-ClaudeVM -Deploy:$AutoBind -SkipResources
    # 只对 1 → 2 发起且有原始安装记录的虚拟机跳过人工桌面确认。
    if ($AutoBind) {
        $login=Get-Win11Record $vm.Id
        try {
            if ($login.Ready -and $login.Credential) {
                [void](Get-Win11LogonTarget $vm.Id $login)
                Install-GuestEnvironment -AutoVmId $vm.Id
                return
            }
        } finally { if ($login.Credential) { $login.Credential.Password.Dispose() } }
    }
    Write-Info '已安装 Windows 时，请等待系统从硬盘启动。不要在光盘启动倒计时内按键。'
    Write-Info '日常启动选 5 → 7。安装界面卡住时，选 0 暂停，再选 5 → 15。'
    if ((Read-Host '进入虚拟机桌面后选 1 继续部署 / 0 暂停') -ceq '1') { Install-GuestEnvironment -AutoShare }
}
function Test-GuestRuntime {
    Assert-NativePaths
    if (!(Get-CimInstance Win32_ComputerSystem).HypervisorPresent -or (Get-WindowsOptionalFeature -Online -FeatureName VirtualMachinePlatform).State -ne 'Enabled') { throw '来宾虚拟化平台未就绪。' }
    $pkg = Get-InstalledClaude
    if (!$pkg -or !(Test-OnSystemDrive (Get-PackageRealLocation $pkg)) -or (Get-PkgDataRedirect)) { throw '来宾 Claude 安装位置异常。' }
    foreach ($name in 'vmcompute','hns','CoworkVMService') {
        if ((Get-Service $name).Status -ne 'Running') { throw "来宾服务未运行 $name" }
    }
    if (!(Test-GatewayConfigured)) { throw '来宾 Gateway 尚未就绪。' }
    $items = @(Get-VmItems)
    if ($items.Count -ne 1 -or !(Test-ActiveVmDisk $items[0].Path)) { throw '来宾内未发现唯一活动的 Cowork 磁盘。' }
    Write-Ok "来宾版本 $($pkg.Version)，服务、Gateway 和本地 VM 活动检查通过。"
}
function Test-SharedCowork {
    $vm = Get-ManagedVM
    if (!(Get-VMProcessor -VM $vm).ExposeVirtualizationExtensions) { throw '未开启嵌套。' }
    $s = Open-GuestSession $vm -ForCowork
    try {
        Write-Info '请在来宾桌面核对并授权本次 Z 盘测试目录，网关请求可能计费。'
        Install-GuestTools $s $null
        Assert-GuestScript $s
        Connect-GuestResources $vm.Id -Session $s -Unattended
        Confirm-LocalTask -Shared -Session $s
        Assert-GuestScript $s
        Invoke-Command -Session $s -ErrorAction Stop -ScriptBlock {
            $file = 'C:\ProgramData\ClaudeSetup5\ClaudeSetup.ps1'
            & "$env:windir\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $file -Guest -Action GuestCheck | Out-Host
            if ($LASTEXITCODE -ne 0) { throw '文件任务已通过，来宾运行状态未通过。请查看来宾菜单 7。' }
        }
        Write-Ok 'D 盘路径、嵌套、共享随机文件任务与来宾运行状态均通过。'
    } finally { Remove-PSSession $s }
}
# 虚拟机方案的卸载与当前用户的 MSIX 卸载完全独立。对原 5.x 的 Notes / CS5 标记保持兼容。
function Assert-NoOtherVmUse([guid]$VmId,$PrivateId,[switch]$Removed) {
    foreach ($other in @(Get-VM -ErrorAction Stop)) {
        if ($other.Id -eq $VmId -or $other.Name -eq $HvName) {
            if ($Removed -or $other.Id -ne $VmId -or $other.Name -ne $HvName) { throw '检测到相同名称或 ID 的虚拟机，保留磁盘。' }
            continue
        }
        foreach ($path in @($other.Path,$other.ConfigurationLocation,$other.SnapshotFileLocation,$other.SmartPagingFilePath)) {
            if (Test-IsUnder $path $HvRoot) { throw "其他虚拟机使用了专用目录 $($other.Name)" }
        }
        $hdds=@(Get-VMHardDiskDrive -VM $other -ErrorAction Stop)
        foreach ($snap in @(Get-VMSnapshot -VM $other -ErrorAction Stop)) {
            $hdds+=@(Get-VMHardDiskDrive -VMSnapshot $snap -ErrorAction Stop)
            if ($PrivateId -and @(Get-VMNetworkAdapter -VMSnapshot $snap -ErrorAction Stop | Where-Object SwitchId -eq $PrivateId).Count) {
                throw "其他虚拟机的检查点引用了专用交换机 $($other.Name)"
            }
        }
        foreach ($hdd in $hdds) {
            $p=$hdd.Path
            $seen=@{}
            while ($p) {
                if ($seen.Count -ge 256 -or $seen.ContainsKey($p)) { throw '其他虚拟机磁盘父链不明确。' }
                $seen[$p]=1
                if (Test-IsUnder ([IO.Path]::GetFullPath($p)) $HvRoot) { throw "其他虚拟机依赖此磁盘或检查点 $($other.Name)" }
                $disk=Get-VHD -Path $p -ErrorAction Stop
                if (!$disk -or $disk.Path -ine $p) { throw "无法确认其他虚拟机的磁盘路径 $p" }
                $p=$disk.ParentPath
            }
        }
    }
}

# 关机后服务端可能保留空闲会话。预检只读，确认删除后才按原会话 ID 清理。
function Get-IdleGuestSessions($VM,$Resources) {
    $account="$env:COMPUTERNAME\ClaudeFiles"
    for ($i=0;$i -le 10;$i++) {
        $sessions=@(Get-SmbSession -IncludeHidden -ErrorAction Stop | Where-Object ClientUserName -ieq $account)
        foreach ($s in $sessions) {
            if ($VM.State -ne 'Off' -or !$Resources.Share -or !$Resources.Adapter -or
                $Resources.Adapter.VMId -ne $VM.Id -or !$s.SessionId -or
                $s.ClientComputerName -notin '192.168.247.2','::ffff:192.168.247.2') {
                throw "ClaudeFiles 会话 $($s.SessionId) 来自 $($s.ClientComputerName)，无法确认属于已关机的来宾，未断开。"
            }
        }
        $open=@(Get-SmbOpenFile -IncludeHidden -ErrorAction Stop | Where-Object {
            $_.ClientUserName -ieq $account -or $_.SessionId -in $sessions.SessionId
        })
        if (!$open.Count -and !@($sessions | Where-Object { $null -eq $_.NumOpens -or $_.NumOpens -ne 0 }).Count) { return $sessions }
        if ($i -eq 10) { throw "ClaudeFiles 仍有打开的文件或句柄（会话 $($sessions.SessionId -join ',')）。请等待写入结束并关闭共享文件后重试，未强制断开。" }
        if (!$i) { Write-Info '正在等待来宾释放共享文件句柄。' }
        Start-Sleep -Seconds 1
    }
}
function Close-IdleGuestSessions($VM,$Approved) {
    foreach ($old in $Approved.IdleSessions) {
        $now=Get-ManagedVM -AllowPending -SkipMedia
        if ($now.Id -ne $VM.Id -or $now.State -ne 'Off') { throw '虚拟机或电源状态已改变，未断开会话。' }
        $r=Get-OwnedVmResources $now -AllowIdle
        if ($r.Token -cne $Approved.Token) { throw '共享资源已变化，未断开会话。' }
        $match=@($r.IdleSessions | Where-Object { $_.SessionId -eq $old.SessionId -and $_.ClientComputerName -eq $old.ClientComputerName })
        if (!$match.Count) { continue }
        try {
            Close-SmbSession -SessionId $old.SessionId -ClientComputerName $old.ClientComputerName -ClientUserName $old.ClientUserName -Force -ErrorAction Stop
        } catch {
            # 复核与关闭之间自然过期的会话无需重试，其他错误仍要阻止删除。
            if (Get-SmbSession -IncludeHidden -ErrorAction Stop | Where-Object SessionId -eq $old.SessionId) { throw }
        }
    }
}

function Get-OwnedVmResources($VM,[switch]$AllowIdle) {
    $tag='CS5-'+$VM.Id
    $user=@(Get-LocalUser -ErrorAction Stop | Where-Object Name -eq 'ClaudeFiles')
    $share=@(Get-SmbShare -ErrorAction Stop | Where-Object Name -eq $ShareName)
    $rule=@(Get-NetFirewallRule -PolicyStore PersistentStore -ErrorAction Stop | Where-Object Name -eq $SwitchId)
    $sw=@(Get-VMSwitch -ErrorAction Stop | Where-Object Name -eq $SwitchId)
    if ($user.Count -gt 1 -or $share.Count -gt 1 -or $rule.Count -gt 1 -or $sw.Count -gt 1) { throw '同名资源不唯一，停止删除。' }
    $r=[pscustomobject]@{User=$user[0];Share=$share[0];Rule=$rule[0];Switch=$sw[0];Adapter=$null;RootId='';Aces=@();IdleSessions=@();Proxy=$null;Token=''}
    if ($user.Count) {
        Assert-ShareAccount $r.User $tag -New
        if (Test-PlainDirectory $Workspace) {
            $r.RootId=Get-EntryIdentity $Workspace $true
            $acl=Get-Acl -LiteralPath $Workspace -ErrorAction Stop
            $sid=$r.User.SID
            $r.Aces=@($acl.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier]) | Where-Object { $_.IdentityReference.Value -eq $sid.Value })
            $expected=@(
                [Security.AccessControl.FileSystemAccessRule]::new($sid,'ReadAndExecute, Write','None','None','Allow')
                [Security.AccessControl.FileSystemAccessRule]::new($sid,'Modify','ContainerInherit, ObjectInherit','InheritOnly','Allow')
            )
            foreach ($ace in $r.Aces) {
                if ($ace.IsInherited -or $ace.AccessControlType -ne 'Allow' -or !@($expected | Where-Object {
                    $_.FileSystemRights -eq $ace.FileSystemRights -and $_.InheritanceFlags -eq $ace.InheritanceFlags -and
                    $_.PropagationFlags -eq $ace.PropagationFlags
                }).Count) { throw '专用账户的工作区权限已变化，保留并停止。' }
            }
        }
    }
    if ($share.Count) {
        if (!$r.User -or !$r.RootId) { throw '共享的专用账户或工作区不完整，无法确认归属。' }
        Assert-ShareAccess $r.Share $r.User $tag
    }
    if ($rule.Count) { Assert-ShareRule $r.Rule $tag }
    if ($sw.Count) {
        if ($r.Switch.SwitchType -ne 'Internal' -or $r.Switch.Notes -cne $tag -or !$r.Switch.Id -or
            $r.Switch.Id -eq 'c08cb7b8-9b3c-408e-8e30-5e16a3aeb444') { throw '交换机标记不符，拒绝删除。' }
        $all=@(Get-VMNetworkAdapter -All -ErrorAction Stop | Where-Object SwitchId -eq $r.Switch.Id)
        $nics=@($all | Where-Object { !$_.IsManagementOs })
        if ($nics.Count -gt 1 -or @($all | Where-Object IsManagementOs).Count -gt 1 -or
            ($nics.Count -and ($nics[0].VMId -ne $VM.Id -or $nics[0].Name -ine $SwitchId))) { throw '专用交换机有其他使用者或网卡归属不明。' }
        $r.Adapter=$nics[0]
    }
    if ($r.User) {
        $r.IdleSessions=@(Get-IdleGuestSessions $VM $r)
        if ($r.IdleSessions.Count -and !$AllowIdle) { throw '共享出现新连接或会话尚未释放，请稍后重试。' }
    }
    $r.Proxy=Get-GuestProxyRule $VM
    $r.Token=@($r.User.SID.Value,$r.Share.Name,$r.Rule.Name,$r.Switch.Id,$r.Adapter.Id,$r.RootId,$r.Aces.Count,$r.Proxy.Name) -join '|'
    return $r
}
function Remove-OwnedVmResources($VM,$Approved) {
    $r=Get-OwnedVmResources $VM
    if ($r.Token -cne $Approved.Token) { throw '专用资源在预检后已改变。' }
    if ($r.Proxy) { Remove-GuestProxyForward $VM }
    $tag='CS5-'+$VM.Id
    if ($r.Share) {
        Assert-ShareAccess $r.Share $r.User $tag
        Remove-SmbShare -InputObject $r.Share -Force -ErrorAction Stop
        if (Get-SmbShare -ErrorAction Stop | Where-Object Name -eq $ShareName) { throw '共享仍存在，已停止。' }
    }
    if ($r.Rule) {
        $rule=Get-NetFirewallRule -Name $SwitchId -PolicyStore PersistentStore -ErrorAction Stop
        Assert-ShareRule $rule $tag
        Remove-NetFirewallRule -InputObject $rule -ErrorAction Stop
    }
    if ($r.User) {
        $sid=$r.User.SID
        $u=Get-LocalUser -SID $sid -ErrorAction Stop
        Assert-ShareAccount $u $tag -New
        if ($u.Enabled) { Disable-LocalUser -SID $sid -ErrorAction Stop }
        if ($r.Aces.Count) {
            Assert-PlainPath $Workspace
            if ((Get-EntryIdentity $Workspace $true) -cne $r.RootId) { throw '工作区已变化，未改动权限。' }
            $acl=Get-Acl -LiteralPath $Workspace
            foreach ($ace in $r.Aces) { $acl.RemoveAccessRuleSpecific($ace) }
            Set-Acl -LiteralPath $Workspace -AclObject $acl -ErrorAction Stop
            $acl=Get-Acl -LiteralPath $Workspace
            if (@($acl.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier]) | Where-Object { $_.IdentityReference.Value -eq $sid.Value }).Count) { throw '工作区仍有专用权限，未删除账户。' }
        }
        Assert-ShareAccount (Get-LocalUser -SID $sid -ErrorAction Stop) $tag -New
        Remove-LocalUser -SID $sid -ErrorAction Stop
    }
    if ($r.Switch) {
        $now=Get-OwnedVmResources $VM
        if ($now.Switch.Id -ne $r.Switch.Id -or $now.Adapter.Id -ne $r.Adapter.Id) { throw '专用网络身份改变。' }
        if ($now.Adapter) { Remove-VMNetworkAdapter -VMNetworkAdapter $now.Adapter -Confirm:$false -ErrorAction Stop }
        $now=Get-OwnedVmResources $VM
        if ($now.Adapter -or $now.Switch.Id -ne $r.Switch.Id) { throw '交换机仍被占用或已变化。' }
        Remove-VMSwitch -VMSwitch $now.Switch -Confirm:$false -ErrorAction Stop
    }
    $left=Get-OwnedVmResources $VM
    if ($left.User -or $left.Share -or $left.Rule -or $left.Switch -or $left.Proxy) { throw '仍有专用资源，保留虚拟机供复查。' }
    Write-Ok '已核实专用共享、账户、防火墙规则和内部交换机均已移除或原本不存在。'
}

# 清点虚拟机与每一个检查点的父链。其他路径、附加磁盘、外部父盘及未被识别的差分盘均不自动接管。
function Get-VmRemovalPlan([switch]$AllowIdle) {
    $v=Get-ManagedVM -AllowPending -SkipMedia
    if ($v.State -ne 'Off') { throw "当前为 $($v.State)。请在主机运行 5 → 9 正常关机，再执行删除。" }
    if (!(Test-IsUnder $v.Path "$HvRoot\Config") -or (Test-IsUnder $ScriptDir $HvRoot)) { throw '配置或工具目录与部署布局不符。' }
    $resources=Get-OwnedVmResources $v -AllowIdle:$AllowIdle
    Assert-NoOtherVmUse $v.Id $resources.Switch.Id
    $snaps=@(Get-VMSnapshot -VM $v -ErrorAction Stop)
    $drives=@(Get-VMHardDiskDrive -VM $v -ErrorAction Stop)
    foreach ($snap in $snaps) {
        $hd=@(Get-VMHardDiskDrive -VMSnapshot $snap -ErrorAction Stop)
        if ($hd.Count -ne 1) { throw '检查点的系统盘数量异常。' }
        $drives+=$hd
    }
    $known=@{}
    foreach ($hd in $drives) {
        $path=$hd.Path
        $seen=@{}
        while ($path) {
            if ($seen.Count -ge 256 -or $seen.ContainsKey($path)) { throw '检查点磁盘链异常。' }
            $seen[$path]=1
            Assert-InVmTree $path -File
            $image=Get-VHD -Path $path -ErrorAction Stop
            if (!$image -or $image.Path -ine $path -or $image.Attached -or
                ($path -ine $OsDisk -and $path -notmatch '\.avhdx\z')) { throw "存在已挂载或非受管磁盘 $path" }
            $known[$path]=Get-EntryIdentity $path $false
            if (!$image.ParentPath -and $path -ine $OsDisk) { throw '检查点的基盘不属于本虚拟机。' }
            $path=$image.ParentPath
        }
    }
    if (!$known.ContainsKey($OsDisk)) { throw '未找到受管基盘。' }
    foreach ($file in @(Get-PlainFiles $HvRoot)) {
        if ($file.Extension -in '.vhd','.avhd','.vhdx','.avhdx' -and !$known.ContainsKey($file.FullName)) {
            throw "发现独立磁盘，先核对其父链并移至安全位置 $($file.FullName)"
        }
    }
    $rootId=Get-EntryIdentity $HvRoot $true
    $parentId=Get-EntryIdentity "$HvRoot\Disks" $true
    $stamp=@([string]$v.Id,$v.Notes,$resources.Token,$rootId,$parentId,(($snaps | ForEach-Object { [string]$_.Id } | Sort-Object) -join ',')) -join '|'
    foreach ($p in @($known.Keys | Sort-Object)) { $stamp+='|'+$p+'='+$known[$p] }
    [pscustomobject]@{VM=$v;Resources=$resources;Snapshots=$snaps;Token=$stamp;BaseId=$known[$OsDisk];RootId=$rootId;ParentId=$parentId;DiskCount=$known.Count}
}

function Test-ManagedVmFolder([string]$Path) {
    if ($Path -ieq $HvRoot) { return $true }
    if (!(Test-IsUnder $Path $HvRoot)) { return $false }
    $rel=$Path.Substring($HvRoot.Length+1)
    return $rel -match '^(Disks|Paging|Checkpoints|Config(?:\\ClaudeDesk)?)(?:\\(?:Virtual Machines|Snapshots|Virtual Hard Disks|[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}))*\z'
}
function New-VmRemovalReceipt($Plan) {
    # 仅在注销虚拟机前写入管理员注册表。若注销后文件暂时被占用，下次仍须核对原始文件 ID 和数字确认码。
    $dirs=[Collections.Generic.List[object]]::new()
    $dirs.Add([pscustomobject]@{Path=$HvRoot;Id=$Plan.RootId;Parent=''})
    for ($i=0;$i -lt $dirs.Count;$i++) {
        $d=$dirs[$i]
        Assert-PlainPath $d.Path
        if ((Get-EntryIdentity $d.Path $true) -cne $d.Id) { throw '目录发生变化。' }
        foreach ($sub in ([IO.DirectoryInfo]$d.Path).GetDirectories()) {
            if ($sub.Attributes -band 1024) { throw '存储内发现重解析点。' }
            if (Test-ManagedVmFolder $sub.FullName) {
                $dirs.Add([pscustomobject]@{Path=$sub.FullName;Id=(Get-EntryIdentity $sub.FullName $true);Parent=$d.Id})
            }
        }
    }
    $files=@()
    foreach ($p in @("$OsDisk.rct","$OsDisk.mrt",$OsDisk)) {
        if (Test-Path -LiteralPath $p -PathType Leaf) {
            Assert-InVmTree $p -File
            $id=Get-EntryIdentity $p $false
            if ($p -ieq $OsDisk -and $id -cne $Plan.BaseId) { throw '系统盘在准备删除时已改变。' }
            $handle=[IO.File]::Open($p,'Open','Read','None')
            $handle.Dispose()
            $files+=[pscustomobject]@{Path=$p;Id=$id;Parent=$Plan.ParentId}
        }
    }
    if ($files.Path -inotcontains $OsDisk) { throw '系统盘已丢失。' }
    [pscustomobject]@{Version=1;VmId=[string]$Plan.VM.Id;RootId=$Plan.RootId;ParentId=$Plan.ParentId;Dirs=$dirs.ToArray();Files=$files}
}
function Complete-VmRemoval($Record) {
    if ($Record.Version -ne 1 -or !$Record.RootId -or !$Record.ParentId -or $Record.Files.Path -inotcontains $OsDisk -or
        (Test-IsUnder $ScriptDir $HvRoot)) { throw '未完成删除记录异常或工具路径重叠。' }
    Assert-NoOtherVmUse ([guid]$Record.VmId) $null -Removed
    if (Test-PlainDirectory $HvRoot) {
        if ((Get-EntryIdentity $HvRoot $true) -cne $Record.RootId) { throw '专用目录已替换，不继续删除。' }
        foreach ($file in @(Get-PlainFiles $HvRoot)) {
            if ($file.Extension -in '.vhd','.vhdx','.avhd','.avhdx' -and $file.FullName -ine $OsDisk) { throw "存储中出现额外磁盘，停止删除 $($file.FullName)" }
        }
        foreach ($f in $Record.Files) {
            if ($f.Path -notin $OsDisk,"$OsDisk.rct","$OsDisk.mrt" -or $f.Parent -cne $Record.ParentId) { throw '磁盘记录范围异常。' }
            Assert-PlainPath "$HvRoot\Disks"
            if (!(Test-Path -LiteralPath $f.Path)) { continue }
            Assert-InVmTree $f.Path -File
            if ((Get-EntryIdentity $f.Path $false) -cne $f.Id) { throw "文件改变，已保留 $($f.Path)" }
            if ($f.Path -ieq $OsDisk) {
                $disk=Get-VHD -Path $OsDisk -ErrorAction Stop
                if (!$disk -or $disk.Path -ine $OsDisk -or $disk.Attached -or $disk.ParentPath) { throw '基盘已挂载或身份异常，停止删除。' }
            }
            [ClaudeSetup55.FileGuard]::DeleteVmEntry($f.Path,$false,$f.Id,$f.Parent)
            if (Test-Path -LiteralPath $f.Path) { throw "删除后磁盘文件仍存在 $($f.Path)" }
        }
        for ($i=$Record.Dirs.Count-1; $i -ge 0; $i--) {
            $d=$Record.Dirs[$i]
            if (!(Test-ManagedVmFolder $d.Path)) { throw '目录记录范围异常。' }
            if (!(Test-PlainDirectory $d.Path)) { continue }
            if (([IO.DirectoryInfo]$d.Path).GetFileSystemInfos().Length) { continue }
            [ClaudeSetup55.FileGuard]::DeleteVmEntry($d.Path,$true,$d.Id,$d.Parent)
        }
    }
    Assert-NoOtherVmUse ([guid]$Record.VmId) $null -Removed
    Assert-PlainPath "$HvRoot\Disks"
    foreach ($p in @($OsDisk,"$OsDisk.rct","$OsDisk.mrt")) { if (Test-Path -LiteralPath $p) { throw "仍有文件 $p" } }
    if (Test-PlainDirectory $HvRoot) {
        Write-Note "仍有未识别或新生成的内容，已保留 $HvRoot。请核对下列路径。"
        Get-ChildItem -LiteralPath $HvRoot -Force | ForEach-Object { Write-Note $_.FullName }
    }
    Remove-Win11Record ([guid]$Record.VmId)
    Write-Ok '已核实虚拟机注册及受管系统盘不存在。工作区、ISO、独立导出和主机 Hyper-V 功能保持原状。'
}

# 菜单 8 补充清理。只列出名称、内容或标记能证明由本脚本创建的项目，先预览，确认后才删除。
# VmIds 为已删除或即将删除的虚拟机（32 位编号）。留空且未指定 All 时，只查临时文件、自动测试目录和已结束的任务。脚本所在目录始终不处理。
function Get-ClaudeLeftovers([string[]]$VmIds,[switch]$Records,[switch]$All) {
    $list=[Collections.Generic.List[object]]::new()
    $old=(Get-Date).AddHours(-1) # 避开正在运行的其他实例。
    foreach ($f in @(Get-ChildItem -LiteralPath ([IO.Path]::GetTempPath()) -File -Force -ErrorAction SilentlyContinue)) {
        if ($f.Name -match '\A(?:Claude(?:Setup|Guest)-[0-9a-f]{32}\.ps1|secpol-[0-9a-f]{32}\.inf|ClaudeBind-[0-9a-f]{32}(?:-[0-9a-f]{32})?\.(?:lnk|bin|ps1))\z' -and
            !($f.Attributes -band 1024) -and $f.LastWriteTime -lt $old) { $list.Add([pscustomobject]@{Kind='File';Path=$f.FullName;Text="临时文件 $($f.FullName)"}) }
    }
    foreach ($base in [Environment]::GetFolderPath('MyDocuments'),"$Workspace\Temp") {
        if (!$base -or ![IO.Directory]::Exists($base)) { continue }
        foreach ($d in @(Get-ChildItem -LiteralPath $base -Directory -Force -ErrorAction SilentlyContinue)) {
            if ($d.Name -notmatch '\ACowork-Check-[0-9a-f]{32}\z' -or ($d.Attributes -band 1024) -or $d.LastWriteTime -ge $old) { continue }
            if (@($d.GetFileSystemInfos() | Where-Object { $_.Name -notin 'seed.txt','result.txt' -or ($_.Attributes -band 1040) -or $_.Length -gt 256 }).Count) { continue }
            $list.Add([pscustomobject]@{Kind='Test';Path=$d.FullName;Text="Cowork 自动测试目录 $($d.FullName)"})
        }
    }
    # 脚本异常退出时，一次性任务和它的状态记录会留下。跳过仍在运行的任务。
    $busy=@()
    foreach ($task in @(Get-ScheduledTask -TaskPath '\' -TaskName 'ClaudeSetup5-*' -ErrorAction SilentlyContinue | Where-Object TaskName -match '\AClaudeSetup5-[0-9a-f]{32}\z')) {
        if ([string]$task.State -in 'Running','Queued') { $busy+=$task.TaskName; continue }
        $list.Add([pscustomobject]@{Kind='Task';Path=$task.TaskName;Text="已结束的计划任务 $($task.TaskName)"})
    }
    $key=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Software\ClaudeSetup5')
    if ($key) {
        try {
            foreach ($name in @($key.GetValueNames() | Where-Object { $_ -match '\AClaudeSetup5-[0-9a-f]{32}\z' -and $_ -notin $busy })) {
                $list.Add([pscustomobject]@{Kind='Status';Path=$name;Text="任务状态记录 $name"})
            }
        } finally { $key.Dispose() }
    }
    if ($Guest -or (!$VmIds -and !$All)) { return $list.ToArray() }

    $dir=Join-Path $env:LOCALAPPDATA 'ClaudeSetup5\RemoteApp'
    foreach ($f in @(Get-ChildItem -LiteralPath $dir -File -Force -ErrorAction SilentlyContinue)) {
        if ($f.Name -match '\AClaudeDesk-([0-9a-f]{32})-[0-9A-F]{12}\.rdp\z' -and $Matches[1] -in $VmIds -and !($f.Attributes -band 1024)) {
            $list.Add([pscustomobject]@{Kind='File';Path=$f.FullName;Text="单窗口连接文件 $($f.FullName)"})
        }
    }
    foreach ($id in $VmIds) {
        $path=Join-Path $env:APPDATA "Microsoft\Windows\Hyper-V\Client\1.0\vmconnect.rdp.$([guid]$id).config"
        if ([IO.File]::Exists($path)) { $list.Add([pscustomobject]@{Kind='File';Path=$path;Text="虚拟机显示配置 $path"}) }
        if ($Records -and @(Get-ClaudeRecordNames | Where-Object { $_ -match ('\A(?:ClaudeFiles-)?'+[guid]$id+'\z') }).Count) {
            $list.Add([pscustomobject]@{Kind='Record';Path=$id;Text="已不存在的虚拟机的加密登录记录 $([guid]$id)"})
        }
    }
    $published=[string][Microsoft.Win32.Registry]::GetValue('HKEY_CURRENT_USER\Software\ClaudeSetup5','RemoteAppPublished','')
    if (($published -split '\|')[0] -in $VmIds) { $list.Add([pscustomobject]@{Kind='Publish';Path='';Text='单窗口发布记录'}) }
    if ($VmIds -and (Test-Path -LiteralPath 'HKCU:\Software\Microsoft\Terminal Server Client\Servers\192.168.247.2')) {
        $list.Add([pscustomobject]@{Kind='Rdp';Path='';Text='远程桌面中 192.168.247.2 的证书信任、账户提示和已保存的密码'})
    }
    foreach ($link in @(Get-CleanLinks | Where-Object { $_.Path -like '*\Claude Desktop（虚拟机）.lnk' })) {
        $list.Add([pscustomobject]@{Kind='Link';Path=$link.Path;Text="失效的桌面快捷方式 $($link.Path)";Link=$link})
    }
    # 正常情况下转发与防火墙规则一起移除。规则已丢失时，原流程会漏掉转发。
    try {
        if (!@(Get-NetFirewallRule -PolicyStore PersistentStore -ErrorAction Stop | Where-Object Name -eq "$SwitchId-Proxy").Count -and (Test-GuestProxyForward)) {
            $list.Add([pscustomobject]@{Kind='Proxy';Path='';Text='主机代理转发 192.168.247.1:18080'})
        }
    } catch { Write-Note "未处理主机代理转发。$($_.Exception.Message)" }
    foreach ($d in @(Get-ChildItem -LiteralPath 'D:\Claude\HyperV' -Directory -Force -ErrorAction SilentlyContinue)) {
        if ($d.Name -notmatch '\AWin11Stage-[0-9a-f]{32}\z' -or ($d.Attributes -band 1024)) { continue }
        try { $files=@($d.GetFileSystemInfos()) } catch { Write-Note "无法读取，保留 $($d.FullName)"; continue }
        if ($files.Count -gt 1 -or ($files.Count -and ($files[0].Name -ine 'Windows11.vhdx' -or ($files[0].Attributes -band 1040)))) { Write-Note "内容不符，保留 $($d.FullName)"; continue }
        $size=if ($files.Count) { Format-GB $files[0].Length } else { '空' }
        $list.Add([pscustomobject]@{Kind='Stage';Path=$d.FullName;Text="中断的安装暂存盘 $($d.FullName)（$size，可能含安装密码，删除前会单独确认）"})
    }
    return $list.ToArray()
}
function Get-ClaudeRecordNames {
    $key=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Software\ClaudeSetup5\AutoWin11')
    if ($key) { try { $key.GetValueNames() } finally { $key.Dispose() } }
}
function Remove-ClaudeLeftovers($Items,[switch]$Vm) {
    $left=0
    foreach ($x in @($Items)) {
        try {
            if ($x.Kind -ne 'Link' -and $x.Path -match '^[a-z]:\\' -and ((Test-IsUnder $x.Path $ScriptDir) -or (Test-IsUnder $ScriptDir $x.Path))) { throw '位于脚本目录，保留。' }
            if ($x.Kind -eq 'Stage' -and !(Confirm-NumberCode "是否永久删除虚拟磁盘文件 $($x.Path)")) { Write-Note "已保留 $($x.Path)"; continue }
            switch ($x.Kind) {
                'Task' { Unregister-ScheduledTask -TaskPath '\' -TaskName $x.Path -Confirm:$false -ErrorAction Stop }
                'Status' { Remove-ItemProperty -LiteralPath 'HKCU:\Software\ClaudeSetup5' -Name $x.Path -ErrorAction Stop }
                'File' { [IO.File]::Delete($x.Path); if ([IO.File]::Exists($x.Path)) { throw '仍存在。' } }
                'Test' {
                    foreach ($name in 'seed.txt','result.txt') { [IO.File]::Delete((Join-Path $x.Path $name)) }
                    [IO.Directory]::Delete($x.Path,$false) # 不递归，出现其他文件时会失败并保留。
                }
                'Record' { Remove-Win11Record ([guid]$x.Path) }
                'Publish' { Remove-ItemProperty -LiteralPath 'HKCU:\Software\ClaudeSetup5' -Name RemoteAppPublished,RemoteAppPublishError,ClipRelay -ErrorAction SilentlyContinue }
                'Rdp' {
                    $base='Software\Microsoft\Terminal Server Client'
                    [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKeyTree("$base\Servers\192.168.247.2",$false)
                    $key=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey("$base\LocalDevices",$true)
                    if ($key) {
                        try { foreach ($name in @($key.GetValueNames() | Where-Object { $_ -match '\A192\.168\.247\.2(?:;|\z)' })) { $key.DeleteValue($name,$false) } }
                        finally { $key.Dispose() }
                    }
                    & "$env:windir\System32\cmd.exe" /d /c 'cmdkey.exe /delete:TERMSRV/192.168.247.2 >nul 2>&1' | Out-Null # 没有保存过密码时返回失败，不影响清理。
                }
                'Link' {
                    [ClaudeSetup55.FileGuard]::DeleteToolLink($x.Link.Path,$x.Link.Token,$x.Link.ParentId)
                    if (Test-Path -LiteralPath $x.Path) { throw '仍存在。' }
                }
                'Proxy' {
                    & "$env:windir\System32\netsh.exe" interface portproxy delete v4tov4 listenaddress=192.168.247.1 listenport=18080 | Out-Null
                    if (Test-GuestProxyForward) { throw '转发仍存在。' }
                }
                'Stage' { Remove-ClaudeStage $x.Path }
            }
            Write-Ok "已清理 $($x.Text)"
        } catch { $left++; Write-Note "未能清理 $($x.Text)。$($_.Exception.Message)" }
    }
    if ($Vm) {
        # 只移除已经清空的目录和注册表项，仍有内容时原样保留。
        foreach ($dir in "$env:LOCALAPPDATA\ClaudeSetup5\RemoteApp","$env:LOCALAPPDATA\ClaudeSetup5",(Split-Path $HvRoot -Parent)) {
            try { if ((Test-PlainDirectory $dir) -and !([IO.DirectoryInfo]$dir).GetFileSystemInfos().Length) { [IO.Directory]::Delete($dir,$false) } }
            catch { Write-Note "保留目录 $dir。$($_.Exception.Message)" }
        }
        foreach ($name in 'Software\ClaudeSetup5\AutoWin11','Software\ClaudeSetup5') {
            $key=[Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($name)
            if (!$key) { continue }
            try { $empty=!$key.ValueCount -and !$key.SubKeyCount } finally { $key.Dispose() }
            if ($empty) { [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKey($name,$false) }
        }
    }
    return $left
}
# 安装中断留下的暂存盘。确认没有安装在进行、未挂载且没有虚拟机使用后才删除。
function Remove-ClaudeStage([string]$Folder) {
    $lock=[Threading.Mutex]::new($false,'Global\ClaudeSetup5-AutoWin11')
    $held=$false
    try {
        try { $held=$lock.WaitOne(0) } catch [Threading.AbandonedMutexException] { $held=$true }
        if (!$held) { throw 'Windows 安装正在进行。' }
        Assert-PlainPath $Folder
        $disk="$Folder\Windows11.vhdx"
        $folderId=Get-EntryIdentity $Folder $true
        if ([IO.File]::Exists($disk)) {
            foreach ($v in @(Get-VM -ErrorAction Stop)) {
                if (@(Get-VMHardDiskDrive -VM $v -ErrorAction Stop | Where-Object { Test-IsUnder $_.Path $Folder }).Count) { throw "虚拟机 $($v.Name) 正在使用。" }
            }
            if ((Get-VHD -Path $disk -ErrorAction Stop).Attached) { throw '虚拟盘仍处于挂载状态。' }
            [ClaudeSetup55.FileGuard]::DeleteAutoStage($Folder,(Get-EntryIdentity $disk $false),$folderId)
        }
        [ClaudeSetup55.FileGuard]::DeleteAutoStage($Folder,'',$folderId)
    } finally { if ($held) { $lock.ReleaseMutex() }; $lock.Dispose() }
}
# 虚拟机被手动从 Hyper-V 删除后，共享、账户、规则和交换机会留在主机。凭创建时写入的唯一标记确认归属。
function Get-OrphanVmId {
    $tags=@(@(
        Get-LocalUser -ErrorAction Stop | Where-Object Name -eq 'ClaudeFiles' | ForEach-Object { [string]$_.Description }
        Get-SmbShare -ErrorAction Stop | Where-Object Name -eq $ShareName | ForEach-Object { [string]$_.Description }
        Get-NetFirewallRule -PolicyStore PersistentStore -ErrorAction Stop | Where-Object Name -in $SwitchId,"$SwitchId-Proxy" | ForEach-Object { [string]$_.Description }
        Get-VMSwitch -ErrorAction Stop | Where-Object Name -eq $SwitchId | ForEach-Object { [string]$_.Notes }
    ) | Sort-Object -Unique)
    if (!$tags.Count) { return }
    if ($tags.Count -ne 1 -or $tags[0] -cnotmatch '\ACS5-([0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12})\z') { throw '同名共享、账户、规则或交换机的标记不一致，无法确认归属，未删除。' }
    $id=[guid]$tags[0].Substring(4)
    if (@(Get-VM -ErrorAction Stop | Where-Object Id -eq $id).Count) { throw '原虚拟机仍在 Hyper-V 中但名称已改变，未删除其资源。' }
    return $id
}
function Remove-ClaudeOrphans {
    $orphan=Get-OrphanVmId
    $kept=Test-PlainDirectory $HvRoot
    if ($orphan) {
        $ghost=[pscustomobject]@{Id=$orphan;State='Off'}
        $r=Get-OwnedVmResources $ghost
    }
    $live=@(Get-VM -ErrorAction Stop | ForEach-Object { $_.Id.ToString('N') })
    $ids=@(@(
        if ($orphan) { $orphan.ToString('N') }
        Get-ClaudeRecordNames | ForEach-Object { if ($_ -match '\A(?:ClaudeFiles-)?([0-9a-f-]{36})\z') { ([guid]$Matches[1]).ToString('N') } }
        Get-ChildItem -LiteralPath "$env:LOCALAPPDATA\ClaudeSetup5\RemoteApp" -File -ErrorAction SilentlyContinue | ForEach-Object { if ($_.Name -match '\AClaudeDesk-([0-9a-f]{32})-') { $Matches[1] } }
        ([string][Microsoft.Win32.Registry]::GetValue('HKEY_CURRENT_USER\Software\ClaudeSetup5','RemoteAppPublished','') -split '\|')[0]
    ) | Where-Object { $_ -match '\A[0-9a-f]{32}\z' -and $_ -notin $live } | Sort-Object -Unique)
    # 系统盘仍在时保留加密登录记录，否则以后可能无法登录这块盘。
    $items=@(Get-ClaudeLeftovers $ids -Records:(!$kept) -All)
    if ($kept) { Write-Note "虚拟机已不在 Hyper-V 中，且没有本脚本的删除记录。保留 $HvRoot，请核对后自行处理。" }
    if (!$orphan -and !$items.Count) { Write-Info '未找到受管虚拟机及可确认归属的残留。未删除任何资源。'; return }
    Write-Step '虚拟机已不存在，将清理其残留'
    if ($orphan) {
        if ($r.Share) { Write-Note "加密共享 $ShareName，保留全部工作文件 $Workspace" }
        if ($r.User) { Write-Note "专用本地账户 ClaudeFiles 及其 $($r.Aces.Count) 条工作区权限" }
        if ($r.Rule) { Write-Note "专用防火墙规则 $SwitchId" }
        if ($r.Proxy) { Write-Note '专用代理转发及防火墙规则' }
        if ($r.Switch) { Write-Note "专用内部交换机 $SwitchId" }
    }
    foreach ($x in $items) { Write-Note $x.Text }
    if (!(Confirm-NumberCode '确认永久清理以上残留')) { Write-Info '已取消。'; return }
    if ($orphan) {
        if ((Get-OrphanVmId) -ne $orphan) { throw '确认期间资源已变化，未执行。' }
        Remove-OwnedVmResources $ghost $r
    }
    if (Remove-ClaudeLeftovers $items -Vm) { throw '部分残留未清理，请处理上方原因后重新运行 8 → 3。' }
    Write-Ok '虚拟机残留已清理。'
}

function Remove-ClaudeVM {
    if ($Guest) { throw '请在主机执行。' }
    Assert-DriveD
    Initialize-FileGuard
    Import-Module Hyper-V -ErrorAction Stop
    $key='HKLM:\SOFTWARE'
    $value='ClaudeSetup5.PendingVmRemoval'
    $pending=(Get-Item -LiteralPath $key -ErrorAction Stop).GetValue($value)
    $v=Get-ManagedVM -AllowPending -SkipMedia -Optional
    if ($pending) {
        $saved=ConvertFrom-Json -InputObject $pending -ErrorAction Stop
        if ($v -and ($v.Id -ne [guid]$saved.VmId -or (Get-EntryIdentity $HvRoot $true) -cne $saved.RootId)) { throw '上次删除记录与现有实例冲突。' }
    }
    if (!$v) {
        if (!$pending) {
            Remove-ClaudeOrphans
            return
        }
        Write-Note "上次已注销虚拟机 $($saved.VmId)，仅重试原记录中的磁盘、跟踪文件和空目录 $HvRoot。"
        $items=@(Get-ClaudeLeftovers @(([guid]$saved.VmId).ToString('N')))
        foreach ($x in $items) { Write-Note "同时清理 $($x.Text)" }
        if (!(Confirm-NumberCode '确认继续永久删除原虚拟机文件')) { return }
        Complete-VmRemoval $saved
    } else {
        $plan=Get-VmRemovalPlan -AllowIdle
        $r=$plan.Resources
        Write-Step "虚拟机删除预检  $HvName  $($plan.VM.Id)"
        Write-Note "将永久删除整台 Windows 11（含来宾内所有用户、程序和文件）、$($plan.Snapshots.Count) 个检查点及系统盘 $OsDisk。"
        if ($r.Share) { Write-Note "撤销加密共享 $ShareName，保留全部工作文件 $Workspace" }
        if ($r.IdleSessions.Count) { Write-Note "将关闭这台已关机来宾的 $($r.IdleSessions.Count) 个空闲 ClaudeFiles 会话。已打开文件的连接不会强制断开。" }
        if ($r.Proxy) { Write-Note '将撤销本机为这台来宾建立的专用代理转发和防火墙规则。' }
        if ($r.User) { Write-Note "删除专用本地账户 ClaudeFiles 和它在工作区根目录的 $($r.Aces.Count) 条专用权限。" }
        if ($r.Rule) { Write-Note "删除专用防火墙规则 $SwitchId" }
        if ($r.Switch) { Write-Note "删除专用内部交换机及对应网卡 $SwitchId" }
        $items=@(Get-ClaudeLeftovers @($plan.VM.Id.ToString('N')))
        foreach ($x in $items) { Write-Note "同时清理 $($x.Text)" }
        Write-Info '保留脚本文件、工作区、独立导出、ISO、其他虚拟机、默认交换机及主机系统功能。需要备份请取消后先选 5 → 10 → 2。'
        if (!(Confirm-NumberCode '已备份并确认永久删除整台虚拟机')) { Write-Info '已取消。'; return }
        $again=Get-VmRemovalPlan -AllowIdle
        if ($again.Token -cne $plan.Token) { throw '确认期间实例、磁盘或资源发生变化，未执行。' }
        if ($again.Resources.IdleSessions.Count) {
            Close-IdleGuestSessions $again.VM $plan.Resources
            $again=Get-VmRemovalPlan
            if ($again.Token -cne $plan.Token) { throw '会话清理期间删除目标已变化。' }
        }
        if ($again.Snapshots.Count) {
            Write-Info '正在清除检查点并等待 Hyper-V 合并磁盘。请勿中断。'
            Remove-VMSnapshot -VMSnapshot $again.Snapshots -Confirm:$false -ErrorAction Stop
            $ready=$false
            for ($i=0;$i -lt 300;$i++) {
                $current=Get-VM -Id $again.VM.Id -ErrorAction Stop
                if ($current.State -ne 'Off') { throw '合并时虚拟机状态改变。' }
                if (!@(Get-VMSnapshot -VM $current -ErrorAction Stop).Count -and
                    (Get-VMHardDiskDrive -VM $current -ErrorAction Stop).Path -ieq $OsDisk -and
                    !(Get-PlainFiles $HvRoot | Where-Object Extension -eq '.avhdx' | Select-Object -First 1)) { $ready=$true; break }
                Start-Sleep -Seconds 2
            }
            if (!$ready) { throw '仍在合并或残留差分盘，请等合并完成再运行 5 → 14。' }
            $again=Get-VmRemovalPlan
        }
        if ($again.VM.Id -ne $plan.VM.Id -or $again.RootId -cne $plan.RootId -or $again.ParentId -cne $plan.ParentId -or
            $again.Snapshots.Count -or $again.DiskCount -ne 1 -or $again.BaseId.Substring(0,42) -cne $plan.BaseId.Substring(0,42)) {
            throw '实例或磁盘身份异常，未注销。'
        }
        $receipt=New-VmRemovalReceipt $again
        Remove-OwnedVmResources $again.VM $plan.Resources
        $last=Get-VmRemovalPlan
        if ($last.VM.Id -ne $again.VM.Id -or $last.Snapshots.Count -or $last.DiskCount -ne 1 -or
            $last.BaseId -cne $again.BaseId -or $last.RootId -cne $again.RootId -or $last.ParentId -cne $again.ParentId -or
            $last.Resources.User -or $last.Resources.Share -or $last.Resources.Rule -or $last.Resources.Switch -or $last.Resources.Proxy) { throw '注销前复核未通过。' }
        $encoded=ConvertTo-Json -InputObject $receipt -Depth 5 -Compress
        New-ItemProperty -LiteralPath $key -Name $value -PropertyType String -Value $encoded -Force -ErrorAction Stop | Out-Null
        if ((Get-Item -LiteralPath $key).GetValue($value) -cne $encoded) { throw '无法验证重试记录。' }
        Remove-VM -VM $last.VM -Confirm:$false -ErrorAction Stop
        Complete-VmRemoval $receipt
    }
    Remove-ItemProperty -LiteralPath $key -Name $value -ErrorAction Stop
    if (Remove-ClaudeLeftovers $items -Vm) { throw '虚拟机已删除，但部分残留未清理。请处理上方原因后重新运行 8 → 3。' }
}

# 仅探测 HTTP CONNECT，不发送 API Key、用户数据或登录凭据。
function Assert-HttpProxy([string]$Address,[int]$Port) {
    $tcp=[Net.Sockets.TcpClient]::new()
    try {
        if (!$tcp.ConnectAsync($Address,$Port).Wait(4000)) { throw 'TCP 连接超时' }
        $stream=$tcp.GetStream()
        $stream.ReadTimeout=8000
        $stream.WriteTimeout=4000
        $data=[Text.Encoding]::ASCII.GetBytes("CONNECT claude.ai:443 HTTP/1.1`r`nHost: claude.ai:443`r`n`r`n")
        $stream.Write($data,0,$data.Length)
        $line=[IO.StreamReader]::new($stream,[Text.Encoding]::ASCII).ReadLine()
        if ($line -notmatch '^HTTP/1\.[01] 200(?:\s|$)') {
            if ($line -match '^HTTP/1\.[01] (\d{3})') { throw "代理返回 HTTP $($Matches[1])" }
            throw '未收到有效的 HTTP CONNECT 响应'
        }
    } catch { throw "代理 $Address 端口 $Port 测试失败。请确认主机 10808 是无需认证的 HTTP 或混合端口，不能仅支持 SOCKS5。$($_.Exception.GetBaseException().Message)" }
    finally { $tcp.Dispose() }
}
function Get-GuestProxyRule($VM) {
    $name="$SwitchId-Proxy"
    $rules=@(Get-NetFirewallRule -PolicyStore PersistentStore -ErrorAction Stop | Where-Object Name -eq $name)
    if (!$rules.Count) { return }
    if ($rules.Count -ne 1) { throw '存在重名代理规则，停止。' }
    Assert-ShareRule $rules[0] ('CS5-'+$VM.Id) $name '18080'
    return $rules[0]
}
function Test-GuestProxyForward {
    $rows=& "$env:windir\System32\netsh.exe" interface portproxy show v4tov4
    if ($LASTEXITCODE -ne 0) { throw '无法核对主机端口转发。' }
    $slot=@($rows | Where-Object { $_ -match '^\s*(?:192\.168\.247\.1|0\.0\.0\.0|\*)\s+18080\s+' })
    if (!$slot.Count) { return $false }
    if ($slot.Count -ne 1 -or $slot[0] -notmatch '^\s*192\.168\.247\.1\s+18080\s+127\.0\.0\.1\s+10808\s*$') {
        throw '主机 18080 转发目标冲突，未覆盖或移除。'
    }
    return $true
}
function Remove-GuestProxyForward($VM,[switch]$KeepRule) {
    $rule=Get-GuestProxyRule $VM
    if (!$rule) { return }
    if (Test-GuestProxyForward) {
        & "$env:windir\System32\netsh.exe" interface portproxy delete v4tov4 listenaddress=192.168.247.1 listenport=18080 | Out-Null
        if ($LASTEXITCODE -ne 0 -or (Test-GuestProxyForward)) { throw '专用代理转发未能移除，已保留规则标记。' }
    }
    if (!$KeepRule) { Remove-NetFirewallRule -InputObject $rule -ErrorAction Stop }
}

# 仅在已登录来宾的 PowerShell Direct 会话中执行。保留原有手动设置，不接管启用中的代理或 PAC。
function Set-GuestUserProxy([string]$Tag,[bool]$Disable=$false) {
    $ErrorActionPreference='Stop'
    $key='HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'
    $record='HKCU:\Software\ClaudeSetup5'
    $endpoint='192.168.247.1:18080'
    $cfg=Get-ItemProperty -LiteralPath $key
    $backup=(Get-ItemProperty -LiteralPath $record).ProxyBackup
    $resume=$backup -and !$Disable -and $cfg.ProxyEnable -eq 0
    if ($backup) {
        $prior=ConvertFrom-Json -InputObject $backup
        if ($cfg.ProxyServer -ne $endpoint -or $cfg.AutoConfigURL -or $cfg.ProxyEnable -notin 0,1) {
            throw "来宾代理已由其他配置更改，未覆盖。当前代理服务器 $($cfg.ProxyServer)，自动配置脚本 $(if ($cfg.AutoConfigURL) { '已启用' } else { '无' })。如不再需要，请在虚拟机的 Windows 代理设置中关闭后重试。"
        }
        if ($prior.Tag -cne $Tag) {
            # 用 1 → 5 重建后虚拟机 ID 会改变。代理仍是本脚本写入的地址时，只更新归属，保留原始设置的备份。
            if ($prior.Tag -cnotmatch '\ACS5-[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}\z') { throw '来宾代理备份记录异常，未覆盖。' }
            $prior.Tag=$Tag
            Set-ItemProperty -LiteralPath $record -Name ProxyBackup -Value (ConvertTo-Json -InputObject $prior -Compress) -ErrorAction Stop
        }
    } elseif ($Disable) { return }
    elseif ($cfg.ProxyEnable -or $cfg.AutoConfigURL) { throw '来宾已有启用的代理或 PAC，未替换。请先核对来宾网络设置。' }
    if (!$Disable -and !$backup) {
        $prior=[pscustomobject]@{Tag=$Tag;ProxyEnable=$cfg.ProxyEnable;ProxyServer=$cfg.ProxyServer}
        New-ItemProperty -LiteralPath $record -Name ProxyBackup -Value (ConvertTo-Json -InputObject $prior -Compress) -PropertyType String -ErrorAction Stop | Out-Null
    }
    $restore={
        foreach ($name in 'ProxyEnable','ProxyServer') {
            if ($null -eq $prior.$name) {
                if ((Get-Item -LiteralPath $key).GetValueNames() -contains $name) { Remove-ItemProperty -LiteralPath $key -Name $name }
            } else { Set-ItemProperty -LiteralPath $key -Name $name -Value $prior.$name }
        }
        Remove-ItemProperty -LiteralPath $record -Name ProxyBackup
    }
    if ($Disable) { & $restore }
    try {
        if ($resume) { Set-ItemProperty -LiteralPath $key -Name ProxyEnable -Value 1 }
        if (!$Disable -and !$backup) {
            New-ItemProperty -LiteralPath $key -Name ProxyServer -Value $endpoint -PropertyType String -Force | Out-Null
            New-ItemProperty -LiteralPath $key -Name ProxyEnable -Value 1 -PropertyType DWord -Force | Out-Null
        }
        if (!('ClaudeSetup51.Internet' -as [type])) {
            Add-Type -Namespace ClaudeSetup51 -Name Internet -MemberDefinition '[System.Runtime.InteropServices.DllImport("wininet.dll")] public static extern bool InternetSetOption(System.IntPtr h, int opt, System.IntPtr data, int size);'
        }
        foreach ($flag in 39,37) { [void][ClaudeSetup51.Internet]::InternetSetOption([IntPtr]::Zero,$flag,[IntPtr]::Zero,0) }
        if (!$Disable) {
            $effective=[Net.WebRequest]::GetSystemWebProxy().GetProxy([uri]'https://claude.ai/')
            if ($effective.Authority -ine $endpoint) { throw '来宾的有效代理未指向专用网络，请检查系统策略、代理例外或自动检测设置。' }
        }
    } catch {
        if ($resume) { Set-ItemProperty -LiteralPath $key -Name ProxyEnable -Value 0 }
        if (!$Disable -and !$backup) { & $restore }
        throw
    }
}

function Show-GuestProxy($ConnectedSession,[guid]$ExpectedId=[guid]::Empty) {
    Write-Step '主机 127.0.0.1:10808 → 来宾经 192.168.247.1:18080 访问'
    Write-Note '启用会设置来宾当前用户的 Windows 代理，影响其他使用系统代理的应用。检测会请求连接 claude.ai:443。'
    Write-Note '主机防火墙关闭时，专用规则无法限制访问 18080 端口的来源。'
    $choice=if ($ConnectedSession) { '1' } else { Read-Host '1 检测并启用 / 2 恢复来宾原设置并撤销转发 / 3 仅检测 / 0 返回' }
    if ($choice -notin '1','2','3') { return }
    if ($choice -ne '2') {
        Assert-HttpProxy '127.0.0.1' 10808
        Write-Ok '主机代理支持 HTTP CONNECT。'
    }
    $vm=Get-ManagedVM -SkipMedia
    if ($ConnectedSession -and ($vm.Id -ne $ExpectedId -or $vm.State -ne 'Running')) { throw '代理目标已变化。' }
    $rule=Get-GuestProxyRule $vm
    $tag='CS5-'+$vm.Id
    if ($choice -eq '3' -and !$rule) { Write-Info '尚未启用来宾转发。'; return }
    $s=$ConnectedSession
    if (!$s) { $s=Open-GuestSession $vm }
    $created=$addedForward=$false
    try {
        if ($choice -eq '2') {
            Invoke-Command -Session $s -ScriptBlock (Get-Command Set-GuestUserProxy).ScriptBlock -ArgumentList $tag,$true -ErrorAction Stop
            Remove-GuestProxyForward $vm
            Write-Ok '已撤销受管代理设置。下次通过脚本连接虚拟机时会再次尝试启用。'
            return
        }
        $sw=Get-VMSwitch -Name $SwitchId -ErrorAction Stop
        $nics=@(Get-VMNetworkAdapter -All | Where-Object { !$_.IsManagementOs -and $_.SwitchId -eq $sw.Id })
        $ip=@(Get-NetIPAddress -IPAddress '192.168.247.1' -AddressFamily IPv4 -ErrorAction Stop)
        if ((Get-PrivateSwitchTag $sw) -cne $tag -or $sw.SwitchType -ne 'Internal' -or $nics.Count -ne 1 -or $nics[0].VMId -ne $vm.Id -or
            $ip.Count -ne 1 -or $ip[0].InterfaceAlias -ine "vEthernet ($SwitchId)" -or $ip[0].PrefixLength -ne 30) {
            throw '专用网络归属或地址不符。请先运行 5 → 6。'
        }
        Invoke-Command -Session $s -ScriptBlock (Get-Command Assert-GuestRoute).ScriptBlock -ArgumentList $nics[0].MacAddress -ErrorAction Stop
        $forward=Test-GuestProxyForward
        if ($rule -and !$forward -and $choice -ne '1') { throw '专用转发不完整。请选 1 恢复。' }
        if (!$rule -or !$forward) {
            if ($forward -or @([Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners() | Where-Object {
                $_.Port -eq 18080 -and $_.Address.ToString() -in '192.168.247.1','0.0.0.0','::'
            }).Count) { throw '18080 已被其他服务或转发占用，未接管。' }
            if ((Get-Service iphlpsvc).Status -ne 'Running') { throw '请先启用并启动主机 IP Helper 服务。' }
            if (!$rule) {
                $name="$SwitchId-Proxy"
                New-NetFirewallRule -Name $name -DisplayName 'Claude VM HTTP Proxy' -Description $tag -Direction Inbound -Action Allow -InterfaceAlias "vEthernet ($SwitchId)" -Protocol TCP -LocalPort 18080 -LocalAddress '192.168.247.1' -RemoteAddress '192.168.247.2' -Profile Any -ErrorAction Stop | Out-Null
                $created=$true
            }
            if (!(Get-GuestProxyRule $vm)) { throw '未核实代理防火墙规则。' }
            & "$env:windir\System32\netsh.exe" interface portproxy add v4tov4 listenaddress=192.168.247.1 listenport=18080 connectaddress=127.0.0.1 connectport=10808 | Out-Null
            $addedForward=($LASTEXITCODE -eq 0)
            if (!$addedForward -or !(Test-GuestProxyForward)) { throw '未能建立专用转发。' }
            for ($i=0;$i -lt 12;$i++) {
                if ([Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners() | Where-Object {
                    $_.Port -eq 18080 -and $_.Address.ToString() -eq '192.168.247.1'
                }) { break }
                Start-Sleep -Milliseconds 500
            }
        }
        Invoke-Command -Session $s -ScriptBlock (Get-Command Assert-HttpProxy).ScriptBlock -ArgumentList '192.168.247.1',18080 -ErrorAction Stop
        Write-Ok '来宾已通过专用转发连通代理。此检查不验证地区资格或账户权限。'
        if ($choice -eq '1') {
            Invoke-Command -Session $s -ScriptBlock (Get-Command Set-GuestUserProxy).ScriptBlock -ArgumentList $tag -ErrorAction Stop
            if ($ConnectedSession) { Write-Ok '来宾当前用户已启用主机代理。' }
            else { Write-Ok '来宾当前用户代理已生效。请在托盘退出 Claude，再双击「Claude 工作环境」。' }
        } else {
            Invoke-Command -Session $s -ErrorAction Stop -ScriptBlock {
                if ([Net.WebRequest]::GetSystemWebProxy().GetProxy([uri]'https://claude.ai/').Authority -ine '192.168.247.1:18080') {
                    throw '转发可用，但来宾当前用户的系统代理未指向该转发。'
                }
                Write-Host '来宾当前用户的系统代理已指向专用转发。'
            }
        }
    } catch {
        if ($created) { Remove-GuestProxyForward $vm }
        elseif ($addedForward) { Remove-GuestProxyForward $vm -KeepRule }
        throw
    } finally { if (!$ConnectedSession) { Remove-PSSession $s } }
}

function Show-HyperMenu {
    if ($Guest) { throw '请在物理主机运行菜单 5。' }
    while ($true) {
        Write-Step '虚拟机管理'
        Write-Info ' 1  检查主机配置          2  启用 Hyper-V'
        Write-Info ' 3  创建虚拟机            4  开启嵌套虚拟化'
        Write-Info ' 5  增强会话设置          6  配置共享与快捷方式'
        Write-Info ' 7  启动并连接桌面        8  断开连接'
        Write-Info ' 9  正常关机             10  检查点与备份'
        Write-Info '11  资源与磁盘位置       12  验收共享与 Cowork'
        Write-Info '13  修复剪贴板同步       14  删除虚拟机'
        Write-Info '15  安装键鼠操作         16  检查或更换 ISO'
        Write-Info '17  自动安装 Windows 11  18  查看登录与共享账户'
        Write-Info '19  绑定与自动登录       20  部署 Claude'
        Write-Info '21  连接增强会话         22  来宾使用主机代理'
        Write-Info '23  修复键鼠与连接'
        Write-Info ' 0  返回'
        try {
            switch (([string](Read-Host '选择编号')).Trim()) {
                '1'  { [void](Get-HostPlan) }
                '2'  { [void](Initialize-HyperHost) }
                '3'  { New-ClaudeVM }
                '4'  { Enable-ClaudeNesting }
                '5'  { Enable-ClaudeEnhanced }
                '6'  { Install-GuestEnvironment -ShareOnly -AutoShare }
                '7'  { Start-ClaudeVM -Enhanced }
                '8'  { Close-ClaudeConsole }
                '9'  { Stop-ClaudeVM }
                '10' { Backup-ClaudeVM }
                '11' { Show-VMUsage }
                '12' { Test-SharedCowork }
                '13' { Repair-ClaudeClipboard }
                '14' { Remove-ClaudeVM }
                '15' { Start-SetupInput }
                '16' { Start-SetupBoot }
                '17' { Invoke-Win11Automatic -Interactive }
                '18' { Show-Win11Credential }
                '19' { Enable-ExistingWin11Logon }
                '20' { Invoke-HyperDeployment }
                '21' { Start-ClaudeVM -Enhanced }
                '22' { Show-GuestProxy }
                '23' { Repair-ClaudeInput }
                '0'  { return }
                ''   { return }
                default { Write-Note '无效选择。' }
            }
        } catch { Write-Note $_.Exception.Message }
    }
}


# ====================================================================== 3. 测试网关
function Find-Python {
    $ErrorActionPreference = 'Continue'
    $cands = @(
        @{ Exe = 'py';      Args = @('-3') },
        @{ Exe = 'python';  Args = @() },
        @{ Exe = 'python3'; Args = @() }
    )
    if ($Guest) {
        # PowerShell Direct 不会自动刷新 PATH。也查找当前用户及系统注册的解释器。
        $keys = 'HKCU:\Software\Python\PythonCore\*\InstallPath','HKLM:\Software\Python\PythonCore\*\InstallPath','HKLM:\Software\WOW6432Node\Python\PythonCore\*\InstallPath'
        foreach ($key in @(Get-Item -Path $keys -ErrorAction SilentlyContinue)) {
            $exe = $key.GetValue('ExecutablePath')
            if (!$exe -and $key.GetValue('')) { $exe = [IO.Path]::Combine($key.GetValue(''),'python.exe') }
            if ($exe -match '^[A-Za-z]:\\.+\\python\.exe$' -and [IO.File]::Exists($exe)) {
                $cands += @{ Exe = $exe; Args = @() }
            }
        }
        $cands += @{ Exe = "$env:LOCALAPPDATA\Programs\Python\Python314\python.exe"; Args = @() }
    }
    foreach ($c in $cands) {
        $cmd = Get-Command $c.Exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
        if (-not $cmd) { continue }
        try {
            $probeArgs = $c.Args + @('-I','-c', 'import sys; print(sys.version_info[0], sys.version_info[1])')
            # 探测时禁止 Python 安装管理器自行下载，查看状态也只做检查。
            $oldAuto = $env:PYTHON_MANAGER_AUTOMATIC_INSTALL
            try {
                if ($Guest) { $env:PYTHON_MANAGER_AUTOMATIC_INSTALL = 'false' }
                $out = & $cmd.Source @probeArgs 2>$null
                if ($LASTEXITCODE -ne 0) { continue }
            } finally { if ($Guest) { $env:PYTHON_MANAGER_AUTOMATIC_INSTALL = $oldAuto } }
            $parts = ([string](@($out)[0])).Trim() -split '\s+'
            if ($parts.Count -lt 2) { continue }
            $v = [version]('{0}.{1}' -f $parts[0], $parts[1])
            if ($v -ge [version]'3.8') { return [pscustomobject]@{ Exe = $cmd.Source; Args = [string[]]$c.Args; Version = $v } }
        } catch { }
    }
    return $null
}

function Install-GuestPython {
    if (!$Guest) { throw '仅允许在来宾内自动安装 Python。' }
    $version = '3.14.11'
    $sha = '6151191bc5710e215e92edd214056313415330105e563c8028b78054539dabae'
    $name = "python-$version-amd64.exe"
    $dir = Join-Path $ScriptDir ('Python-' + [guid]::NewGuid().ToString('N'))
    $file = Join-Path $dir $name
    $ProgressPreference = 'SilentlyContinue'
    Write-Info "来宾未找到可用的 Python 3.8+，正在为当前用户下载安装 Python $version x64。"
    New-PlainFolder $dir
    try {
        $tls = [Net.ServicePointManager]::SecurityProtocol
        try {
            [Net.ServicePointManager]::SecurityProtocol = $tls -bor [Net.SecurityProtocolType]::Tls12
            Invoke-WebRequest -UseBasicParsing -Uri "https://www.python.org/ftp/python/$version/$name" -OutFile $file -TimeoutSec 180 -ErrorAction Stop
        } catch { throw "Python 下载失败，请检查来宾网络或代理后重试。$($_.Exception.Message)" }
        finally { [Net.ServicePointManager]::SecurityProtocol = $tls }
        $verified = Open-VerifiedScript $file $sha
        if (!$verified) { throw 'Python 官方安装包 SHA-256 校验失败，未执行。' }
        try {
            $options = '/quiet /norestart InstallAllUsers=0 PrependPath=1 Include_launcher=0 Include_test=0'
            $proc = Start-Process -FilePath $file -ArgumentList $options -WorkingDirectory $dir -Wait -PassThru -ErrorAction Stop
            if ($proc.ExitCode -notin 0,3010) { throw "Python 安装失败，退出码 $($proc.ExitCode)。" }
        } finally { $verified.Dispose() }
        $py = Find-Python
        if (!$py) { throw "安装后仍未找到可用的 Python 3.8+（退出码 $($proc.ExitCode)）。请检查来宾安装日志或重启来宾后重试。" }
        Write-Ok "已在来宾安装并验证 Python $($py.Version)，继续本次测试。"
        return $py
    } finally {
        Remove-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue
        try { [IO.Directory]::Delete($dir) } catch { Write-Note "请检查来宾临时安装目录 $dir。" }
    }
}

# 自定义模式只解析测试编号。T01～T05 保留为基础测试，顺序和去重由测试计划统一处理。
function ConvertTo-GatewayTestNumbers([string]$Text) {
    $textList = $Text.Trim() -replace '\s*[-~～–—至]\s*', '-'
    $numbers = @()
    foreach ($part in ($textList -split '[,，、\s]+')) {
        if ($part -notmatch '^(0?[1-9]|1[0-9]|20)(?:-(0?[1-9]|1[0-9]|20))?$') {
            throw '请输入 1～20 的编号或连续范围，例如 6,8,10-12,18。'
        }
        $first = [int]$Matches[1]
        $last = if ($Matches[2]) { [int]$Matches[2] } else { $first }
        if ($last -lt $first) { throw '范围应从小到大填写，例如 15-20。' }
        $numbers += $first..$last
    }
    $numbers
}

function Read-CustomGatewayTests {
    Write-Step '自定义测试（固定执行 1～5）'
    Write-Info '6  Beta 请求头       7  Auto 分类器       8  提示缓存'
    Write-Info '9  Token 计数       10  服务端搜索        11  推理强度'
    Write-Info '12  图片输入          13  错误格式          14  PDF 输入'
    Write-Info '15  工具按需加载      16  Auto 服务端审查   17  中途 system 消息'
    Write-Info '18  长响应            19  外部主机连通性    20  max_tokens 透传'
    Write-Info '示例  6,8,15-17,20'
    while ($true) {
        $entry = ([string](Read-Host '追加项目（回车或 0 返回上一级）')).Trim()
        if ($entry -in @('', '0')) { return }
        try {
            $selected = @(ConvertTo-GatewayTestNumbers $entry)
            return $selected
        } catch { Write-Note $_.Exception.Message }
    }
}

function Show-GatewayTestMenu {
    while ($true) {
        Write-Step '测试中转'
        Write-Info '1  快速测试      5 项    1～5'
        Write-Info '2  标准测试     19 项    除 18 外全部（默认）'
        Write-Info '3  完整测试     20 项    1～20，包含 18 长响应'
        Write-Info '4  自定义测试            1～5 加自选项目'
        if ($Guest) {
            Write-Info '5  来宾内置在线预览（不写配置，会联网测试网关和模型）'
            Write-Info '1～4 使用原版 test_gateway.py 2.3，来宾缺少 Python 3.8+ 时自动安装。选 5 无需 Python。'
        }
        Write-Info '0  返回主菜单'
        Write-Note '真实请求可能计费。第 18 项预计额外生成约 1 万输出 token，耗时较长。'
        Write-Info '第 19 项会访问网关以外的 Claude 相关主机和公共 CDN，不携带网关密钥。'
        if ($ExtraArgs -match '--(core|full|limits|long|skip)\b') {
            Write-Note '本菜单以本次选择的测试范围为准，其他模型、鉴权和超时参数保持有效。'
        }
        $answer = Read-Host '选择编号，回车选 2，0 返回'
        if ($null -eq $answer) { return }
        $choice = $answer.Trim()
        if ($choice -eq '0') { return }
        if ($Guest -and $choice -eq '5') { Invoke-SetupGateway @('-DryRun'); return }
        if (-not $choice) { $choice = '2' }
        $selected = @()
        switch ($choice) {
            '1' { $selected = 1..5 }
            '2' { $selected = @(1..20 | Where-Object { $_ -ne 18 }) }
            '3' { $selected = 1..20 }
            '4' { $selected = @(Read-CustomGatewayTests) }
            default { Write-Note '没有这个选项，请重新选择。' }
        }
        if ($selected.Count -gt 0) {
            Invoke-TestGateway -Selected $selected
            return
        }
    }
}

# 选择范围只计算一次，Python 参数和报告验收使用同一组编号。
# 保留原命令行的默认 5 项、--full / --limits 19 项、--long 20 项。
function Get-GatewayTestPlan([string[]]$Extra, [int[]]$Selected) {
    $extended = $false
    $long = $false
    $flags = @()
    $skip = @()
    for ($i = 0; $i -lt $Extra.Count; $i++) {
        $t = $Extra[$i]
        if ($t -ceq '--core') { continue }
        if ($t -cin @('--full','--limits','--long')) {
            $extended = $true
            if ($t -ceq '--long') { $long = $true }
            continue
        }
        if ($t -ceq '--no-proxy') { $flags += $t; continue }
        if ($t -cnotin @('--model','--auth','--timeout','--classifier-model','--skip')) {
            throw '不支持该测试参数。网关、密钥、请求头及报告路径由主脚本处理。'
        }
        $i++
        if ($i -ge $Extra.Count -or -not $Extra[$i] -or $Extra[$i].StartsWith('-')) { throw "参数 $t 缺少值。" }
        if ($t -ceq '--skip') {
            foreach ($id in ($Extra[$i] -split ',')) {
                $id = $id.Trim().ToUpperInvariant()
                if ($id -notmatch '^T(0[6-9]|1[0-9]|20)$') { throw '只允许跳过 T06 到 T20，不能跳过核心项目。' }
                $skip += $id
            }
        } else { $flags += @($t, $Extra[$i]) }
    }

    if (-not $Selected) {
        if ($extended -and $Extra -ccontains '--core') { throw '--core 与 --full、--limits、--long 不可同时使用。' }
        $Selected = @()
        if ($extended) {
            foreach ($n in 6..20) {
                if ($n -eq 18 -and -not $long) { continue }
                if (('T{0:D2}' -f $n) -notin $skip) { $Selected += $n }
            }
        }
    }

    $expected = @()
    $omit = @()
    foreach ($n in 1..20) {
        $id = 'T{0:D2}' -f $n
        if ($n -le 5 -or $n -in $Selected) {
            $expected += $id
        } elseif ($n -ne 18) {
            $omit += $id
        }
    }
    # T18 只由 --long 注册。完整模式只发 --long，绝不附带默认跳过列表。
    if ('T18' -in $expected) { $flags += '--long' }
    if ($omit.Count) { $flags += @('--skip', ($omit -join ',')) }
    [pscustomobject]@{ Arguments = $flags; Expected = $expected }
}

# FAIL 表示执行后失败。没有记录、重复记录、意外 SKIP 和未知状态均按未完成处理。
function Assert-GatewayTestReport([string]$Json, [string[]]$Expected, $ExitCode, [string]$Path) {
    Write-Info "报告文件  $Path"
    try { $rows = @(($Json | ConvertFrom-Json -ErrorAction Stop).results) }
    catch { throw '测试报告无法解析，请检查报告文件。' }
    $incomplete = @()
    $failed = @()
    $warnings = @()
    $passed = 0
    $infoCount = 0
    foreach ($id in $Expected) {
        $row = @($rows | Where-Object { $_.id -eq $id })
        if ($row.Count -ne 1) { $incomplete += $id; continue }
        switch ($row[0].status) {
            'PASS' { $passed++ }
            'INFO' { $infoCount++ }
            'WARN' { $warnings += $id }
            'FAIL' { $failed += $id }
            default { $incomplete += $id }
        }
    }
    $done = $Expected.Count - $incomplete.Count
    Write-Info ("已检测 {0}/{1} 项    PASS {2}    INFO {3}    WARN {4}    FAIL {5}" -f
        $done, $Expected.Count, $passed, $infoCount, $warnings.Count, $failed.Count)
    if ($warnings.Count) { Write-Note ('警告项目  ' + ($warnings -join '、')) }
    if ($failed.Count) { Write-Note ('失败项目  ' + ($failed -join '、')) }
    if ($incomplete.Count) { Write-Note ('未完成或记录异常  ' + ($incomplete -join '、')) }
    if ($incomplete.Count -and ($failed -contains 'T01' -or $failed -contains 'T02')) {
        Write-Note '测试可能因连通性或鉴权失败而提前结束，请先检查 T01 和 T02。'
    }
    if ($ExitCode -ne 0 -or $failed.Count -or $incomplete.Count) {
        throw "本次测试有失败或未完成项（退出码 $ExitCode）。请查看上方明细和报告。"
    }
    if ($passed -eq $Expected.Count) { Write-Ok "所选 $done 项全部通过。" }
    else { Write-Info '所选项目已检测完毕，请结合 INFO 和 WARN 查看兼容性差异。' }
}

function Invoke-TestGateway([int[]]$Selected) {
    $plan = Get-GatewayTestPlan -Extra @(Split-ArgString $ExtraArgs) -Selected $Selected
    $extra = $plan.Arguments
    $handle = Open-VerifiedScript $TestScript $TestSha256
    if (-not $handle) { throw '菜单 3 需要上传原版 test_gateway.py 2.3。同目录文件缺失或 SHA-256 不符，未执行和改写。' }
    try {
        $py = Find-Python
        if (!$py -and $Guest) { $py = Install-GuestPython }
        if (-not $py) { throw '没有找到 Python 3.8 或更新版本，请安装并加入 PATH。' }
        $cfg = Get-3pConfig
        if (-not $cfg -or $cfg.Provider -ne 'gateway') { throw '先在菜单 2 保存 Gateway 配置。' }
        $base = Get-SafeGatewayUrl $cfg.BaseUrl
        $headerArgs = @()
        foreach ($name in $cfg.Headers.Keys) {
            $value = [string]$cfg.Headers[$name]
            if ($name -notmatch '^[a-zA-Z0-9_-]+$' -or $name -in @('Authorization','Proxy-Authorization','x-api-key','Host','Content-Length','Transfer-Encoding') -or $value -match '[\r\n\x00]') {
                throw '自定义头包含鉴权、路由、传输控制字段或无效字符，已停止测试。'
            }
            $headerArgs += @('--header', ('{0}: {1}' -f $name,$value))
        }
        Write-Step ("第三方中转自检 | 原版 2.3 | 本次 {0} 项" -f $plan.Expected.Count)
        Write-Info ('检测范围  ' + ($plan.Expected -join ' '))
        if ('T18' -in $plan.Expected) { Write-Note '包含 T18 长响应，预计额外生成约 1 万输出 token，耗时较长。' }
        if ('T19' -in $plan.Expected) { Write-Info '包含 T19 外部主机连通性检查。' }
        if ('--skip' -in $extra) { Write-Info '原版报告会把未选项目标为 SKIP，最终统计只核对所选项目。' }
        Write-Info ("Python {0}    网关 {1}。原版会尝试两种鉴权，真实请求可能计费。" -f $py.Version,$base)
        Resolve-ApiKey -Config $cfg
        $argList = @($py.Args) + @('-I','-B')
        if ($headerArgs.Count) {
            # 仅在有自定义头时，借用 Python 标准库把 --header 放进进程内参数。
            # 不把其内容暴露给系统命令行，不更改被执行的 Python 文件或函数。
            $bootstrap = "import json,os,runpy,sys; sys.argv=sys.argv[1:]+json.loads(os.environ.pop('CLAUDE_MENU_HEADER_ARGS')); runpy.run_path(sys.argv[0],run_name='__main__')"
            $argList += @('-c', $bootstrap)
        }
        $argList += @($TestScript,'--base-url',$base)
        if ($extra -notcontains '--auth') {
            $scheme = 'bearer'
            if ($cfg.AuthScheme) { $scheme = $cfg.AuthScheme.ToLowerInvariant() }
            $argList += @('--auth',$scheme)
        }
        if ($cfg.Model -and $extra -notcontains '--model') {
            if ($cfg.Model.StartsWith('-') -or $cfg.Model -match '["\r\n]') { throw '模型 ID 格式无效。' }
            $argList += @('--model',$cfg.Model)
        }
        [void][IO.Directory]::CreateDirectory($LogDir)
        $report = Join-Path $LogDir ('gateway-report-{0}.json' -f (Get-Date -Format 'yyyyMMdd-HHmmss-fff'))
        $argList += @('--json-out',$report) + $extra
        $oldKey, $oldHeaders, $oldModel = $env:GATEWAY_API_KEY, $env:CLAUDE_MENU_HEADER_ARGS, $env:GATEWAY_MODEL
        $oldEnc = $null
        $code = $null
        $secrets = @($script:SessionKey) + @($cfg.Headers.Values)
        try {
            $env:GATEWAY_API_KEY = $script:SessionKey
            $env:GATEWAY_MODEL = $null
            if ($headerArgs.Count) { $env:CLAUDE_MENU_HEADER_ARGS = ConvertTo-Json -InputObject $headerArgs -Compress }
            try { $oldEnc = [Console]::OutputEncoding; [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false) } catch { }
            & $py.Exe @argList | ForEach-Object {
                $line = [string]$_
                # 控制台只省略未选择的 SKIP 行。原版 JSON 仍保留完整记录。
                $hideSkip = $line -match '^\[SKIP\]\s+(T\d{2})\s' -and $Matches[1] -notin $plan.Expected
                if (-not $hideSkip) {
                    foreach ($secret in $secrets) {
                        if ($secret -and $secret.Length -ge 4) { $line = $line.Replace($secret,'[redacted]') }
                    }
                    Write-Host $line
                }
                # 原版在 T17 后进入长响应。即使自定义未选 T17，也会有对应的 SKIP 行。
                if ('T18' -in $plan.Expected -and $line -match '^\[\w+\]\s+T17\s') {
                    Write-Info '正在检测 T18 长响应，期间可能几分钟没有新输出，请耐心等待。'
                }
            }
            $code = $LASTEXITCODE
        } finally {
            $env:GATEWAY_API_KEY = $oldKey
            $env:CLAUDE_MENU_HEADER_ARGS = $oldHeaders
            $env:GATEWAY_MODEL = $oldModel
            if ($oldEnc) { try { [Console]::OutputEncoding = $oldEnc } catch { } }
        }
        if (-not [IO.File]::Exists($report)) { throw "原版测试未生成报告（退出码 $code）。" }
        # 原版可能记录中转返回的错误原文。只处理新报告中的明确回显，绝不修改测试脚本。
        $raw = [IO.File]::ReadAllText($report)
        $clean = $raw
        foreach ($secret in $secrets) {
            if ($secret -and $secret.Length -ge 8) { $clean = $clean.Replace($secret,'[redacted]') }
        }
        if ($clean -cne $raw) { [IO.File]::WriteAllText($report,$clean,(New-Object Text.UTF8Encoding($false))) }
        Assert-GatewayTestReport -Json $clean -Expected $plan.Expected -ExitCode $code -Path $report
        Write-Next '请运行 4，用真实本地文件任务确认 Cowork 能正常工作。'
    } finally { $handle.Dispose() }
}

# 菜单 8。只允许当前用户的系统卷 MSIX 和明确列出的 AppData 目录。
# 先完整检查，确认后再次检查。手工删除永远不递归传给 Remove-Item 或 Directory.Delete。
function Get-CleanRoots([switch]$Both) {
    $homePath = [Environment]::GetFolderPath('UserProfile')
    if ($ClaudeProfile -notin 'Claude-3p','Claude' -or [Environment]::GetFolderPath('LocalApplicationData') -ine $env:LOCALAPPDATA -or
        [Environment]::GetFolderPath('ApplicationData') -ine $env:APPDATA) { throw '用户目录实际位置和环境变量不一致，拒绝清理。' }
    if ($env:SystemDrive -ine 'C:' -or $homePath -notmatch '^C:\\Users\\[^\\]+$' -or
        $env:LOCALAPPDATA -ine "$homePath\AppData\Local" -or $env:APPDATA -ine "$homePath\AppData\Roaming" -or
        $PkgDataDir -ine "$homePath\AppData\Local\Packages\Claude_pzs8sxrjxfjjc") { throw '当前用户未使用默认 C 盘配置路径，拒绝清理。' }
    $PkgDataDir
    foreach ($n in @('Claude-3p','Claude')) {
        if ($Both -or $n -eq $ClaudeProfile) {
            "$homePath\AppData\Local\$n"
            "$homePath\AppData\Roaming\$n"
        }
    }
}
function Assert-CleanRoot([string]$Dir) {
    $allowed = $false
    foreach ($candidate in @(Get-CleanRoots -Both)) {
        if ([string]::Equals($candidate,$Dir,[StringComparison]::OrdinalIgnoreCase)) { $allowed=$true; break }
    }
    if (!$allowed -or $Dir -notmatch '^C:\\') { throw "拒绝清理未授权目录 $Dir" }
    Assert-PlainPath $Dir
    $protected = @($ScriptDir,$PSCommandPath,$LogDir,$SetupScript,$TestScript)
    if ($MsixPath) { $protected += Resolve-FromScriptDir $MsixPath }
    if ($IsoPath) { $protected += Resolve-FromScriptDir $IsoPath }
    foreach ($p in $protected) {
        if ($p -and ((Test-IsUnder $p $Dir) -or (Test-IsUnder $Dir $p))) { throw "清理候选与工具目录重叠，保留 $Dir" }
    }
}
# 当前用户的 AppData 白名单已经由 Assert-CleanRoot 核对。仅识别会话工作目录直接包含的普通 .claude。
# 用户主目录、工作项目、uploads/outputs 里面的同名目录和任何重解析点都不适用。
function Test-SessionClaudeFolder([string]$Root,[string]$Path,[IO.FileAttributes]$Attributes) {
    if (!($Attributes -band 16) -or ($Attributes -band 1024) -or !(Test-IsUnder $Path $Root)) { return $false }
    $rel = $Path.Substring($Root.Length).Replace('/','\').TrimStart('\')
    if ($Root -ieq $PkgDataDir) {
        if ($rel -notmatch '^LocalCache\\(?:Local|Roaming)\\Claude(?:-3p)?\\(.+)$') { return $false }
        $rel = $Matches[1]
    } elseif (($Root.Replace('/','\') -split '\\')[-1] -notin 'Claude','Claude-3p') { return $false }
    $uuid = '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}'
    $scope = '(?:[0-9a-f]{8}|' + $uuid + ')'
    $task = '(?:[0-9a-f]{8}|local_' + $uuid + ')'
    return ($rel -match ('^local-agent-mode-sessions\\'+$scope+'\\'+$scope+'\\'+$task+'\\\.claude\z'))
}
function Add-CleanExclusion($Plan,[string]$Path,[string]$Reason,[switch]$Problem) {
    if (!(Test-IsUnder $Path $Plan.Root)) { throw '保留路径超出当前清理根。' }
    # 运行盘中出现占用、链接等异常时保留整套镜像，禁止只删掉其中一部分。
    $part = $Path.Substring($Plan.Root.Length)
    if ($part -match '^(.*?[\\/](?:vm_bundles|claude-code-vm))(?:[\\/]|$)') { $Path = $Plan.Root + $Matches[1] }
    if (!$Plan.Keep.ContainsKey($Path)) { $Plan.Keep.Add($Path,$Reason) }
    if ($Problem) { $Plan.Problems.Add($Reason) }
}
# 路径相对于当前用户的五个固定根。仅允许明确可识别的应用入口，不按扩展名推定根目录散文件的归属。
function Get-CleanBoundary([string]$Root,[string]$Folder) {
    $rel=$Folder.Substring($Root.Length).Replace('/','\').TrimStart('\')
    if ($Root -ieq $PkgDataDir) {
        if (!$rel) { return 'Package' }
        if ($rel -ieq 'LocalCache') { return 'Cache' }
        if ($rel -match '^LocalCache\\(Local|Roaming)\z') { return 'Modes' }
        if ($rel -match '^LocalCache\\(Local|Roaming)\\Claude(-3p)?\z') { return 'Profile' }
    } elseif (!$rel) { return 'Profile' }
    if ($rel -match '^(?:LocalCache\\(?:Local|Roaming)\\Claude(?:-3p)?\\)?configLibrary(-backup)?\z') {
        if ($rel -match '-backup\z') { return 'ConfigBackup' }
        return 'Config'
    }
    return 'Inside'
}
function Test-CleanBoundaryEntry([string]$Boundary,[string]$Name,[bool]$Directory,[bool]$CurrentOnly) {
    if ($Boundary -eq 'Inside') { return $true }
    if ($Boundary -eq 'Package') {
        if ($CurrentOnly) { return ($Directory -and $Name -ieq 'LocalCache') }
        return ($Directory -and $Name -match '^(AC|AppData|LocalCache|LocalState|RoamingState|Settings|SystemAppData|TempState)\z')
    }
    if ($Boundary -eq 'Cache') { return ($Directory -and $Name -match '^(Local|Roaming)\z') }
    if ($Boundary -eq 'Modes') {
        if ($CurrentOnly) { return ($Directory -and [string]::Equals($Name,$ClaudeProfile,[StringComparison]::OrdinalIgnoreCase)) }
        return ($Directory -and $Name -match '^Claude(-3p)?\z')
    }
    if ($Boundary -eq 'ConfigBackup') {
        # 原版 3.1.3 的 Update-Config 生成 <id>.yyyyMMdd-HHmmss.json。
        return (!$Directory -and $Name -match '^.+\.[0-9]{8}-[0-9]{6}\.json\z')
    }
    if ($Boundary -eq 'Config') {
        return (!$Directory -and $Name -match '^.+\.json(?:\.[0-9a-f]{32}\.(?:bak|tmp))?\z')
    }
    if ($Boundary -ne 'Profile') { return $false }
    if ($Directory) {
        # Claude Desktop、Cowork、Electron / Chromium 的数据目录。未知新目录只报告，不猜测用途。
        return ($Name -match '^(configLibrary(-backup)?|vm_bundles|local-agent-mode-sessions|claude-code-sessions|claude-code(-fixed|-vm)?|typed-artifacts|scratch-workspaces|import-bundles|plugin-mcp-auth)\z' -or
                $Name -match '^(connectors|Claude Extensions|Claude Extensions Settings|extensions|mcp-servers|logs|sentry|Crashpad(-local|-log)?|crashDumps)\z' -or
                $Name -match '^(blob_storage|Cache|Code Cache|GPUCache|Dawn(Graphite|WebGPU)?Cache|GrShaderCache|GraphiteDawnCache|ShaderCache|Dictionaries)\z' -or
                $Name -match '^(IndexedDB|Local Storage|Session Storage|Shared Dictionary|WebStorage|Service Worker|Network|CacheStorage|Partitions)\z' -or
                $Name -match '^(databases|File System|VideoDecodeStats|WebGPUCache|component_crx_cache|extensions_crx_cache|Safe Browsing|BrowserMetrics|optimization_guide_model_store)\z' -or
                $Name -match '^(TrustTokenKeyCommitments|CertificateRevocation|WidevineCdm|AutofillStates|Crowd Deny|hyphen-data|OnDeviceHeadSuggestModel|OriginTrials|PKIMetadata)\z' -or
                $Name -match '^(PrivacySandboxAttestationsPreloaded|SSLErrorAssistant|Subresource Filter|TpcdMetadata|ZxcvbnData)\z')
    }
    return ($Name -match '^(claude_desktop_config|claude_config|config|settings|window-state|update-config|preferences|extensions|mcp_servers|statsig|user-preferences|local-agent-mode-settings)\.json\z' -or
            $Name -match '^(ant-did|Local State|Preferences|Secure Preferences|Last Version|Last Browser|First Run|Singleton(Lock|Cookie|Socket)|TransportSecurity|Network Persistent State|DevToolsActivePort)\z' -or
            $Name -match '^(LOCK|LOG(\.old)?|main\.log(\.\d+)?|\.updaterId|Local State\.tmp)\z' -or
            $Name -match '^(Cookies|QuotaManager|SharedStorage|Trust Tokens|Web Data|History|Login Data|DIPS|Reporting and NEL|Network Action Predictor|Visited Links)(-journal|-wal|-shm)?\z')
}
function Test-OtherPackageMode($Plan) {
    $other = if ($ClaudeProfile -eq 'Claude-3p') { 'Claude' } else { 'Claude-3p' }
    foreach ($key in $Plan.Ids.Keys) {
        $rel = $key.Substring($Plan.Root.Length).Replace('/','\').TrimStart('\')
        if ($rel -match ('^LocalCache\\(Local|Roaming)\\'+[regex]::Escape($other)+'\z')) { return $true }
    }
    return $false
}
function Write-CleanPlan($Plan) {
    if (!$Plan.Entries.Count) { return }
    Write-Info ("候选 {0}，{1} 项（含目录），文件逻辑大小 {2}" -f $Plan.Root,$Plan.Entries.Count,(Format-GB $Plan.Bytes))
    if ($Plan.ReadOnlyCount) { Write-Note "清单含 $($Plan.ReadOnlyCount) 个只读文件。" }
    foreach ($x in $Plan.Extra) {
        if ($Plan.Ids.ContainsKey($x)) { Write-Note "深度清理新增，包含其下未被保护的全部内容，请仔细核对 $x" }
    }
    if ($Plan.SessionCount) { Write-Info ("其中含 {0} 个已识别的普通会话 .claude 目录。" -f $Plan.SessionCount) }
    if ($Plan.WorkFiles) { Write-Note ("其中有 {0} 个附件、输出、导入或临时工作区文件，可能是唯一副本。" -f $Plan.WorkFiles) }
    foreach ($p in $Plan.Sensitive) { if (!$Plan.Ids.ContainsKey($p)) { continue }; Write-Note "含本地工作数据或凭据，请先备份 $p" }
}

function Get-CleanParent([string]$Path) {
    if ($Path.Length -ge 240 -and $env:OS -eq 'Windows_NT') { return [ClaudeSetup55.FileGuard]::Parent($Path) }
    return [IO.Path]::GetDirectoryName($Path)
}
function Get-CleanSnapshot([string]$Dir,[switch]$CurrentOnly,[switch]$Deep) {
    if ($Deep -and $CurrentOnly) { throw '深度清理仅用于预览全部模式。' }
    if ($CurrentOnly -and $Dir -ine $PkgDataDir) { throw '当前模式筛选只允许用于包目录。' }
    Assert-CleanRoot $Dir
    $cmp = [StringComparer]::OrdinalIgnoreCase
    $plan = [pscustomobject]@{
        Root=$Dir
        Ids=[Collections.Generic.Dictionary[string,string]]::new($cmp)
        Entries=[Collections.Generic.List[string]]::new()
        Keep=[Collections.Generic.Dictionary[string,string]]::new($cmp)
        Problems=[Collections.Generic.List[string]]::new()
        CurrentOnly=[bool]$CurrentOnly
        Deep=[bool]$Deep
        Extra=[Collections.Generic.List[string]]::new()
        ReadOnlyCount=0
        Sensitive=[Collections.Generic.List[string]]::new()
        WorkFiles=0
        Sizes=[Collections.Generic.Dictionary[string,long]]::new($cmp)
        Bytes=[long]0
        SessionCount=0
    }
    if (!(Test-PlainDirectory $Dir)) { return $plan }
    $stack = [Collections.Generic.Stack[string]]::new()
    $stack.Push($Dir)
    while ($stack.Count) {
        $p = $stack.Pop()
        try {
            Assert-PlainPath $p
            $id = Get-EntryIdentity $p $true
            if ($env:OS -eq 'Windows_NT' -and $p.Length -ge 180) {
                $children=[ClaudeSetup55.FileGuard]::Children($Dir,$p)
            } else {
                try { $children = ([IO.DirectoryInfo]$p).GetFileSystemInfos() }
                catch [IO.PathTooLongException] { $children=[ClaudeSetup55.FileGuard]::Children($Dir,$p) }
            }
        } catch {
            if ($p -eq $Dir) { throw }
            Add-CleanExclusion -Plan $plan -Path $p -Reason ("目录核验失败。"+$_.Exception.Message) -Problem
            continue
        }
        $boundary = Get-CleanBoundary $Dir $p
        # 先检查项目及工具标志，再决定是否收录同一目录的其他文件，不依赖枚举顺序。
        foreach ($entry in $children) {
            if (($boundary -eq 'Profile' -or ($Deep -and $boundary -notin 'Inside','Config','ConfigBackup')) -and ($entry.Name -in 'Claude.exe','Update.exe','AppxManifest.xml' -or $entry.Name -match '^app-[0-9]+\.')) {
                Add-CleanExclusion -Plan $plan -Path $p -Reason ("疑似其他安装目录，发现 "+$entry.FullName)
                break
            }
            if ($Deep -and ($entry.Name -in '.env','.ssh','.gnupg','pyproject.toml','Cargo.toml','go.mod','.gitmodules' -or
                ($boundary -eq 'Profile' -and $entry.Name -in 'Projects','Documents','Workspace','Backups','Backup'))) {
                Add-CleanExclusion -Plan $plan -Path $entry.FullName -Reason '项目、凭据或备份标志'
                if ($entry.Name -notin 'Projects','Documents','Workspace','Backups','Backup') {
                    Add-CleanExclusion -Plan $plan -Path $p -Reason '可能是项目或私有配置目录'
                    break
                }
            }
            if ($entry.Name -in '.git','.svn','.hg','.idea' -or $entry.Name -match '\.(sln|code-workspace)\z' -or
                ($entry.Name -ieq '.claude' -and !(Test-SessionClaudeFolder -Root $Dir -Path $entry.FullName -Attributes $entry.Attributes))) {
                $why = if ($entry.Attributes -band 1024) { '发现重解析点，保留所在分支，不访问目标 ' }
                       else { '保留项目或未识别的会话分支，标志为 ' }
                Add-CleanExclusion -Plan $plan -Path $p -Reason ($why+$entry.FullName)
                break
            }
            if ($entry.Name -match '^(ClaudeSetup.*\.(ps1|zip|cmd)|Install-ClaudeDesktop\.ps1|Move-ClaudeVM\.ps1|setup-claude-desktop\.ps1|test_gateway\.py)$') {
                Add-CleanExclusion -Plan $plan -Path $p -Reason ("保留工具所在目录，发现 "+$entry.FullName)
                break
            }
        }
        if ($plan.Keep.ContainsKey($p)) { continue }
        $plan.Ids.Add($p,('D'+$id))
        $plan.Entries.Add($p)
        foreach ($entry in $children) {
            $full = $entry.FullName
            if (!(Test-IsUnder $full $Dir)) { throw '发现越界路径，停止清理。' }
            if ($plan.Keep.ContainsKey($full)) { continue }
            if ($entry.Attributes -band 1024) { Add-CleanExclusion -Plan $plan -Path $full -Reason '联接、符号链接或其他重解析点，不访问目标'; continue }
            if ($entry.Name -match '^vm_bundles[._-](backup|bak|old|save)' -or $entry.Extension -in '.msix','.msixbundle','.appx','.appxbundle','.iso') {
                Add-CleanExclusion -Plan $plan -Path $full -Reason '安装介质或历史虚拟磁盘备份'
                continue
            }
            $folder = [bool]($entry.Attributes -band 16)
            if ($boundary -ne 'Inside' -and !(Test-CleanBoundaryEntry -Boundary $boundary -Name $entry.Name -Directory $folder -CurrentOnly $plan.CurrentOnly)) {
                if (!$Deep -or $entry.Name -match '(^|[._ -])(backup|bak|old|save)([._ -]|$)' -or
                    (!$folder -and $entry.Extension -in '.txt','.md','.csv','.rtf','.odt','.ods','.png','.jpg','.jpeg','.heic','.mp3','.mp4','.mov','.exe','.ps1','.cmd','.bat','.py','.lnk')) {
                    $why = if ($CurrentOnly -and $boundary -ne 'Profile') { '当前模式以外的包数据或共用目录' }
                           else { '未识别的应用数据入口，可能是个人文件或其他程序' }
                    Add-CleanExclusion -Plan $plan -Path $full -Reason $why
                    continue
                }
                $plan.Extra.Add($full)
            }
            if ($folder) {
                if ($entry.Name -in 'local-agent-mode-sessions','claude-code-sessions','vm_bundles','typed-artifacts','scratch-workspaces','import-bundles','configLibrary','configLibrary-backup','plugin-mcp-auth','Local Storage' -and $boundary -eq 'Profile') {
                    $plan.Sensitive.Add($full)
                }
                $stack.Push($full)
                continue
            }
            # 安装介质、工程源码标志及工作区外的个人文档，不应仅因放在应用缓存内就被删除。
            if ($entry.Extension -in '.msi','.msu','.appinstaller','.wim','.esd','.vhdset','.key','.pfx','.p12','.kdbx' -or
                ($entry.Extension -in '.doc','.docx','.docm','.xls','.xlsx','.xlsm','.ppt','.pptx','.pdf','.dwg','.dxf','.psd','.7z','.rar','.zip','.tar','.gz','.sql' -and
                 $full.Substring($Dir.Length) -notmatch '[\\/](local-agent-mode-sessions|typed-artifacts|scratch-workspaces|import-bundles|claude-code-sessions|vm_bundles|extensions|Claude Extensions)[\\/]')) {
                Add-CleanExclusion -Plan $plan -Path $full -Reason '可能是个人文档、备份、证书或安装文件'
                continue
            }
            if ($entry.Extension -in '.vhd','.vhdx','.avhdx','.img','.avhd','.vmdk','.vdi') {
                if ($full.Substring($Dir.Length) -notmatch '^[\\/](?:LocalCache[\\/](?:Local|Roaming)[\\/]Claude(?:-3p)?[\\/])?(?:vm_bundles|claude-code-vm)[\\/]' -or
                    $entry.BaseName -match '(?:^|[._-])(bak|backup|old|save)(?:$|[._-])' -or $entry.Extension -in '.vmdk','.vdi') {
                    Add-CleanExclusion -Plan $plan -Path $full -Reason "未识别的虚拟磁盘或备份 $full"
                    continue
                }
            }
            if (($entry.Attributes -band 1) -and !$Deep) {
                Add-CleanExclusion -Plan $plan -Path $full -Reason "只读文件，未更改属性 $full" -Problem
                continue
            }
            try {
                $id = Get-EntryIdentity $full $false
                if ($entry.Extension -in '.vhdx','.avhdx','.vhd','.img','.avhd') {
                    $handle=[IO.File]::Open($full,'Open','Read','None')
                    $handle.Dispose()
                }
            } catch {
                Add-CleanExclusion -Plan $plan -Path $full -Reason ("文件占用或身份核验失败。"+$_.Exception.Message) -Problem
                continue
            }
            $plan.Sizes.Add($full,[long]$entry.Length)
            $plan.Ids.Add($full,('F'+$id))
            $plan.Entries.Add($full)
        }
    }
    if ($plan.Keep.Count) {
        # 显式保留受保护分支及其祖先，可独立清理的兄弟项仍在清单中。
        $ancestors = [Collections.Generic.HashSet[string]]::new($cmp)
        $excluded = [Collections.Generic.HashSet[string]]::new($cmp)
        foreach ($key in $plan.Keep.Keys) {
            [void]$excluded.Add($key)
            $parent=$key
            while ($parent -ine $Dir) {
                $parent = (Get-CleanParent $parent)
                if (!$parent -or !(Test-IsUnder $parent $Dir)) { throw '无法确认保护范围。' }
                if (!$ancestors.Add($parent)) { break }
            }
        }
        $safe = [Collections.Generic.List[string]]::new()
        foreach ($path in $plan.Entries) {
            if ($excluded.Contains($path) -or $excluded.Contains((Get-CleanParent $path))) {
                [void]$excluded.Add($path)
                $plan.Ids.Remove($path) | Out-Null
            } elseif (!$ancestors.Contains($path)) { $safe.Add($path) }
        }
        $plan.Entries = $safe
    }
    foreach ($path in $plan.Entries) {
        if ($plan.Ids[$path].EndsWith('-RO')) { $plan.ReadOnlyCount++ }
        if ($plan.Sizes.ContainsKey($path)) {
            $plan.Bytes += $plan.Sizes[$path]
            if ($path.Substring($Dir.Length) -match '[\\/](uploads|outputs|typed-artifacts|scratch-workspaces|import-bundles)[\\/]') {
                $plan.WorkFiles++
            }
        }
        if ($path -match '[\\/]\.claude$') { $plan.SessionCount++ }
    }
    $plan.Sizes=$null
    return $plan
}
function Confirm-CleanSnapshot($Plan,[switch]$AllowMissing) {
    $current = Get-CleanSnapshot $Plan.Root -CurrentOnly:$Plan.CurrentOnly -Deep:$Plan.Deep
    if ($Plan.Keep.Count -ne $current.Keep.Count) { throw "保护范围已改变，请重新预检 $($Plan.Root)" }
    foreach ($key in $current.Keep.Keys) {
        if (!$Plan.Keep.ContainsKey($key) -or $current.Keep[$key] -cne $Plan.Keep[$key]) { throw "保护项发生变化，已停止 $key" }
    }
    if (!$AllowMissing -and $current.Ids.Count -ne $Plan.Ids.Count) { throw "目录内容数量发生变化 $($Plan.Root)" }
    foreach ($item in $current.Ids.GetEnumerator()) {
        if (!$Plan.Ids.ContainsKey($item.Key) -or $Plan.Ids[$item.Key] -cne $item.Value) { throw "对象新增、修改或被替换，停止清理 $($item.Key)" }
    }
    # 即使 Windows 已先删除部分包数据，也绝不将原本保留的父目录追加为删除目标。
    $approved = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($original in $Plan.Entries) { [void]$approved.Add($original) }
    foreach ($p in $current.Entries) { if (!$approved.Contains($p)) { throw "出现未授权的清理项 $p" } }
    return $current
}
function Remove-CheckedPlan($Plan) {
    $root = $Plan.Root
    Assert-CleanRoot $root
    $unremoved = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $failures=0
    for ($i=$Plan.Entries.Count-1; $i -ge 0; $i--) {
        $p = $Plan.Entries[$i]
        if (!(Test-IsUnder $p $root) -or $Plan.Keep.ContainsKey($p)) { throw '拒绝删除清单范围外或受保护的项目。' }
        if ($unremoved.Contains($p)) { continue }
        $id = $Plan.Ids[$p]
        $isDir = $id[0] -eq 'D'
        if ($isDir) { Assert-PlainPath $p }
        else { Assert-PlainPath (Get-CleanParent $p) }
        $parentId = ''
        if ($p -ine $root) {
            $parentPath = (Get-CleanParent $p)
            if (!$Plan.Ids.ContainsKey($parentPath) -or $Plan.Ids[$parentPath][0] -ne 'D') { throw "父目录未通过预检 $parentPath" }
            $parentId = $Plan.Ids[$parentPath].Substring(1)
        }
        for ($attempt=0; $attempt -lt 3; $attempt++) {
            try {
                Remove-IdentifiedEntry -Path $p -Directory $isDir -Identity $id.Substring(1) -Root $root -ParentId $parentId
                break
            } catch {
                $reason=$_.Exception.GetBaseException().Message
                if ($reason -notmatch ' / Win32 (5|32|33|145) ') { throw }
                if ($attempt -lt 2 -and $Matches[1] -ne '5') {
                    Start-Sleep -Milliseconds (250*($attempt+1))
                    Assert-PlainPath (Get-CleanParent $p)
                    continue
                }
                # 独立文件被锁住时仍可处理同级项目。身份不符等异常始终立即中止。
                $failures++
                Write-Note "保留 $p。$reason"
                $up=(Get-CleanParent $p)
                while ($up -and (Test-IsUnder $up $root) -and $unremoved.Add($up)) { $up=(Get-CleanParent $up) }
                break
            }
        }
    }
    if ($failures) { throw "仍有 $failures 项被占用或权限不足，已保留对应父目录。" }
    if (!$Plan.Keep.Count) {
        if (Test-PlainDirectory $root) { throw '目录仍存在，可能被程序占用。' }
    } else {
        $after = Confirm-CleanSnapshot $Plan -AllowMissing
        if ($after.Entries.Count) { throw '可清理清单内仍有项目，请核查。' }
    }
}


function Assert-DesktopIdle {
    # PS Direct 与增强会话的 SessionId 可能不同，不能只查当前控制台。
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $roots = @(Get-DesktopRoots)
    foreach ($p in @(Get-CimInstance Win32_Process -Filter "Name='Claude.exe'" -ErrorAction Stop)) {
        if ($p.ExecutablePath -and $p.ExecutablePath -notmatch '^C:\\Program Files\\WindowsApps\\Claude_[0-9.]+_(x64|arm64|x86|neutral)__pzs8sxrjxfjjc\\' -and
            !@($roots | Where-Object { Test-IsUnder $p.ExecutablePath $_ }).Count) { continue }
        $owner = Invoke-CimMethod -InputObject $p -MethodName GetOwnerSid -ErrorAction Stop
        if ($owner.ReturnValue -ne 0 -or !$owner.Sid) { throw '无法验证 Claude 进程归属，请关闭程序后重试。' }
        if ($owner.Sid -eq $sid) { throw '当前用户仍有 Claude Desktop 进程。请在全部登录会话从托盘退出，保存任务后再试。' }
    }
}


function Get-CleanPackage {
    $app = @(Get-AppxPackage -Name 'Claude' -ErrorAction Stop | Where-Object PackageFamilyName -eq 'Claude_pzs8sxrjxfjjc')
    if (!$app.Count) { return }
    if ($app.Count -ne 1) { throw '程序包不唯一，拒绝卸载。' }
    $p = $app[0]
    if ($p.IsDevelopmentMode -or $p.IsFramework -or $p.IsResourcePackage -or $p.PackageFullName -notmatch '^Claude_[0-9.]+_(x64|arm64|x86|neutral)__pzs8sxrjxfjjc$') { throw '非标准部署、开发包或程序身份异常，拒绝卸载。' }
    $volume = Get-SystemAppxVolume
    $loc = [string]$p.InstallLocation
    if ($loc -ine ("C:\Program Files\WindowsApps\" + $p.PackageFullName) -or
        (Get-PackageRealLocation $p) -ine $loc -or (Get-PkgDataRedirect) -or
        @(Get-AppxPackage -Name Claude -Volume $volume -ErrorAction Stop | Where-Object PackageFullName -eq $p.PackageFullName).Count -ne 1) {
        throw '程序或包数据不在标准 C 盘位置，未卸载。不会移除手动注册版或 D 盘程序。'
    }
    Assert-PlainPath $loc
    if ((Test-IsUnder $ScriptDir $loc) -or ($MsixPath -and (Test-IsUnder (Resolve-FromScriptDir $MsixPath) $loc))) { throw '工具位于应用安装目录内，已保护。' }
    $p
}

function Assert-SameCleanPackage($Before,$After) {
    if ([bool]$Before -ne [bool]$After -or ($Before -and
        ($After.PackageFullName -cne $Before.PackageFullName -or $After.InstallLocation -ine $Before.InstallLocation))) {
        throw '应用注册已改变，请重新预检。'
    }
}

# 最后再清点所有获选的根，包括预检时为空、在其他目录清理过程中可能被重建的根。
# 只核对，不会把新发现的对象加入本次删除清单。
function Test-CleanResult($Plan) {
    if (!$Plan.Keep.Count) {
        Assert-CleanRoot $Plan.Root
        if (Test-PlainDirectory $Plan.Root) { throw "清理后目录仍存在或已重新生成 $($Plan.Root)" }
        return
    }
    $after = Confirm-CleanSnapshot $Plan -AllowMissing
    if ($after.Entries.Count) { throw "仍有 $($after.Entries.Count) 个待处理项目 $($Plan.Root)" }
}

# 只认本脚本创建的快捷方式。仅凭相同的文件名不能证明归属。
function Get-CleanLinks {
    $desktop = [Environment]::GetFolderPath('DesktopDirectory')
    $items = @(,@($desktop,'Claude 管理菜单','Menu'))
    if ($Guest) {
        $items += ,@($desktop,'Claude 工作环境','GuestStart')
        $items += ,@($desktop,'Claude 安装或升级','Install')
        $items += ,@([Environment]::GetFolderPath('Startup'),'Claude 工作环境','GuestStart')
    }
    else { $items += ,@($desktop,'Claude Desktop（虚拟机）','OpenVMClaude') }
    $shell=$null
    try {
        foreach ($row in $items) {
            $dir=$row[0]
            if (!$dir) { continue }
            $path=Join-Path $dir ($row[1]+'.lnk')
            if (!(Test-Path -LiteralPath $path)) { continue }
            try {
                Assert-PlainPath $dir
                if (Test-IsUnder $dir $Workspace) { throw '共享目录' }
                $parentId = Get-EntryIdentity $dir $true
                $token = Get-EntryIdentity $path $false
                if (!$shell) { $shell = New-Object -ComObject WScript.Shell }
                $link = $shell.CreateShortcut($path)
                $prefix = '-NoProfile -ExecutionPolicy Bypass -File "'+$PSCommandPath+'"'
                $guestArgs = $prefix+' -Guest -Action '+$row[2]
                if ($Guest -and $row[2] -eq 'GuestStart' -and $dir -ieq [Environment]::GetFolderPath('Startup') -and
                    $link.Arguments -ieq ($prefix+' -Guest -Action GuestMap')) { $guestArgs=$link.Arguments }
                $menuArgs = '^'+[regex]::Escape($prefix)+' -Profile "Claude(?:-3p)?"'
                if ($Guest) { $menuArgs+=' -Guest' }
                $menuArgs+='(?: -ConfigDir "[^"]+")?(?: -Source "[^"]+")?(?: -NativeSetup)?\z'
                if ($link.TargetPath -ine (Get-PowerShellExe) -or $link.WorkingDirectory -ine $ScriptDir -or
                    !((!$Guest -and $row[2] -eq 'OpenVMClaude' -and (Test-ClaudeShortcutArgs $prefix $link.Arguments)) -or
                      ($Guest -and $link.Arguments -ieq $guestArgs) -or ($row[2] -eq 'Menu' -and $link.Arguments -match $menuArgs))) {
                    throw '目标或启动参数不匹配'
                }
                [pscustomobject]@{Path=$path;Token=$token;ParentId=$parentId}
            } catch { Write-Note "保留快捷方式 $path。$($_.Exception.Message)" }
        }
    } finally { if ($shell) { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($shell) } }
}
function Get-CleanGuestSettings {
    if (!$Guest) { return }
    $key = 'HKCU:\Software\ClaudeSetup5'
    if (!(Test-Path -LiteralPath $key)) { return }
    $data=Get-ItemProperty -LiteralPath $key -ErrorAction Stop
    if ($data.PrivateMac -notmatch '^[0-9a-f]{12}$' -or $data.ShareHost -notmatch '^[a-z0-9-]{1,15}$') {
        Write-Note "来宾共享参数不完整，保留 $key"; return
    }
    return [pscustomobject]@{Path=$key;Mac=$data.PrivateMac;Owner=$data.ShareHost;AutoMap=[bool]$data.ShareSecret}
}
# 映射属于普通桌面。只断开本工具在该桌面建立、共享地址和账户都能核实的连接。
function Disconnect-GuestShare {
    Assert-GuestDesktopSession
    $cfg=Get-CleanGuestSettings
    if (!$cfg) { throw '缺少来宾共享记录，未断开任何映射。' }
    $remote='\\192.168.247.1\ClaudeWork$'
    $expected=$cfg.Owner+'\ClaudeFiles'
    $saved=Get-ItemProperty -LiteralPath 'HKCU:\Network\Z' -ErrorAction SilentlyContinue
    if ($saved -and ($saved.RemotePath -ine $remote -or ($saved.UserName -and $saved.UserName -ine $expected))) { throw '已保存的 Z 盘属于其他位置或账户。' }
    $map=@(Get-SmbMapping -ErrorAction Stop | Where-Object LocalPath -eq 'Z:')
    if (!$map.Count -and !$saved) { return }
    if ($map.Count -ne 1 -or $map[0].RemotePath -ine $remote) { throw '普通桌面中未找到唯一的专用 Z 盘映射。' }
    if ([string]$map[0].Status -eq 'OK') {
        Assert-GuestMapping $remote $cfg.Owner -IdentityOnly
    } elseif (!$saved -or $saved.UserName -ine $expected) { throw '无法核实脱机映射的用户名。' }
    Remove-SmbMapping -InputObject $map[0] -UpdateProfile -Confirm:$false -ErrorAction Stop
    if ((Get-SmbMapping -ErrorAction Stop | Where-Object { $_.LocalPath -eq 'Z:' -and $_.RemotePath -ieq $remote }) -or
        (Get-ItemProperty -LiteralPath 'HKCU:\Network\Z' -ErrorAction SilentlyContinue).RemotePath -ieq $remote) { throw '专用 Z 盘仍有残留。' }
    Write-Ok '已断开专用 Z 盘并移除持久映射。'
}
function Request-GuestDisconnect($Settings) {
    $remote='\\192.168.247.1\ClaudeWork$'
    $saved=Get-ItemProperty -LiteralPath 'HKCU:\Network\Z' -ErrorAction SilentlyContinue
    if ($Settings.AutoMap) {
        if ($PSCommandPath -ine 'C:\ProgramData\ClaudeSetup5\ClaudeSetup.ps1' -or
            (Get-FileHash -LiteralPath $PSCommandPath -Algorithm SHA256).Hash -ine $script:MainSha) { throw '来宾工具路径或内容已改变。' }
        Invoke-GuestDriveTask -Mode GuestDisconnect
        return
    }
    if (!$saved -or $saved.RemotePath -ine $remote) { return }
    if ($saved.UserName -and $saved.UserName -ine ($Settings.Owner+'\ClaudeFiles')) { throw 'Z 盘保存的账户不匹配，保留来宾共享设置。' }
    $shell=$null
    try {
        Assert-LocalInput $PSCommandPath
        if ((Get-FileHash -LiteralPath $PSCommandPath -Algorithm SHA256).Hash -ine $script:MainSha) { throw '工具已变化。' }
        $shell=New-Object -ComObject Shell.Application
        $arg='-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "'+$PSCommandPath+'" -Guest -Action GuestDisconnect'
        $shell.ShellExecute((Get-PowerShellExe),$arg,$ScriptDir,'open',1)
        for ($i=0;$i -lt 30;$i++) {
            Start-Sleep -Milliseconds 500
            if (!(Test-Path -LiteralPath 'HKCU:\Network\Z' -ErrorAction Stop)) { Write-Ok '已核实专用 Z 盘持久映射移除。'; return }
        }
        throw '未确认普通桌面断开成功。'
    } finally { if ($shell) { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($shell) } }
}
function Remove-CleanExtras($Links,$Settings) {
    $remaining=0
    if (@($Links).Count) {
        $current=@(Get-CleanLinks)
        foreach ($link in $Links) {
            try {
                $same=@($current | Where-Object { $_.Path -ieq $link.Path -and $_.Token -ceq $link.Token -and $_.ParentId -ceq $link.ParentId })
                if ($same.Count -ne 1) { throw '快捷方式身份已改变。' }
                [ClaudeSetup55.FileGuard]::DeleteToolLink($link.Path,$link.Token,$link.ParentId)
                if (Test-Path -LiteralPath $link.Path) { throw '仍存在。' }
                Write-Ok "已移除 $($link.Path)"
            } catch { $remaining++; Write-Note "快捷方式清理未完成 $($link.Path)。$($_.Exception.Message)" }
        }
    }
    if ($Settings) {
        $now=Get-CleanGuestSettings
        if (!$now -or $now.Owner -cne $Settings.Owner -or $now.Mac -cne $Settings.Mac) { throw '来宾共享参数已变化，保留注册表设置。' }
        try { Request-GuestDisconnect $now }
        catch { throw "专用共享设置已保留。$($_.Exception.Message) 请在来宾普通桌面关闭共享文件，断开专用 Z 盘后再次选择 8 → 2。" }
        $current=Get-CleanGuestSettings
        if (!$current -or $current.Owner -cne $now.Owner -or $current.Mac -cne $now.Mac) { throw '来宾共享参数已改变。' }
        if ($current.AutoMap) { Remove-ItemProperty -LiteralPath $now.Path -Name ShareSecret -ErrorAction Stop }
        Remove-ItemProperty -LiteralPath $now.Path -Name PrivateMac,ShareHost -ErrorAction Stop
        # 启动器和已结束任务的状态记录。代理备份用于恢复原设置，须由主机 5 → 22 → 2 处理，此处保留。
        foreach ($name in @((Get-Item -LiteralPath $now.Path).GetValueNames() | Where-Object { $_ -match '\A(?:RemoteAppLast|ChatPage|ClaudeSetup5-[0-9a-f]{32})\z' })) {
            Remove-ItemProperty -LiteralPath $now.Path -Name $name -ErrorAction SilentlyContinue
        }
        if ((Get-Item -LiteralPath $now.Path).GetValueNames() -contains 'ProxyBackup') { Write-Note '来宾代理仍指向主机。如需恢复原设置，请在主机运行 5 → 22 → 2。' }
        $key=Get-Item -LiteralPath $now.Path
        if (!$key.ValueCount -and !$key.SubKeyCount) { [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKey('Software\ClaudeSetup5',$false) }
        if ((Test-Path -LiteralPath $now.Path) -and @((Get-Item -LiteralPath $now.Path).GetValueNames() | Where-Object { $_ -in 'PrivateMac','ShareHost','ShareSecret' }).Count) {
            throw '来宾设置复核未通过。'
        }
        Write-Ok '已移除当前来宾用户的工具共享参数。'
    }
    return $remaining
}
function Invoke-Uninstall {
    Write-Step '卸载与清理'
    if ($Guest) {
        Write-Info '1  常规卸载与清理'
        Write-Info '2  深度清理两种模式（含未分类数据）'
    } else {
        Write-Info '1  清理本机      卸载本机 Claude 并清除数据，不影响虚拟机'
        Write-Info '2  清理虚拟机    卸载虚拟机内的 Claude 并清除数据，保留虚拟机文件'
        Write-Note '3  全部删除      包含 1 和 2，并删除整台虚拟机及其文件'
    }
    Write-Info '先列出清单，输入确认码后才删除。'
    switch (([string](Read-Host '选择编号，0 返回')).Trim()) {
        '1' { if ($Guest) { Invoke-DesktopUninstall } else { Invoke-DesktopUninstall -Deep -KeepVmLink } }
        '2' { if ($Guest) { Invoke-DesktopUninstall -Deep } else { Invoke-GuestUninstall } }
        '3' { if (!$Guest) { Invoke-FullUninstall } }
        default { return }
    }
}
# 虚拟机内的 Claude 可能在桌面或单窗口会话中，而安装和清理运行在另一个会话，需先在主机确认后关闭。取消时返回 $false。
function Stop-GuestClaude($Session) {
    $find={
        param([bool]$Stop)
        $sid=[Security.Principal.WindowsIdentity]::GetCurrent().Name
        $apps=@(Get-Process -Name Claude -IncludeUserName -ErrorAction SilentlyContinue | Where-Object { $_.UserName -ieq $sid -and
            $_.Path -match '(?i)\AC:\\(?:Program Files\\WindowsApps\\Claude_[0-9.]+_(?:x64|arm64|x86|neutral)__pzs8sxrjxfjjc|Users\\[^\\]+\\AppData\\(?:Local|Roaming)\\(?:Claude|Claude-3p|Packages\\Claude_pzs8sxrjxfjjc))\\' })
        if ($Stop) {
            $apps | Stop-Process -Force -ErrorAction SilentlyContinue
            $apps | Wait-Process -Timeout 10 -ErrorAction SilentlyContinue
            Start-Sleep -Seconds 3 # 子进程还要几秒释放文件。
        }
        $apps.Count
    }
    if (Invoke-Command -Session $Session -ScriptBlock $find -ArgumentList $false -ErrorAction Stop) {
        if ((Read-Host '虚拟机内的 Claude 正在运行，请先保存工作。1 关闭并继续 / 0 取消') -cne '1') { return $false }
        [void](Invoke-Command -Session $Session -ScriptBlock $find -ArgumentList $true -ErrorAction Stop)
    }
    return $true
}
# 8 → 2。在虚拟机内运行同一套深度清理，预览和确认显示在主机窗口。不删除虚拟机、磁盘或来宾中的脚本。
function Invoke-GuestUninstall {
    $vm=Get-ManagedVM -SkipMedia
    if ($vm.State -ne 'Running') { throw '请先用 5 → 7 启动虚拟机，等待登录桌面后再选 8 → 2。' }
    Initialize-FileGuard
    Write-Note '除虚拟机内的 Claude 外，还会撤销单窗口发布，并移除本机的虚拟机快捷方式和单窗口连接记录。虚拟机文件全部保留。'
    $done=$false
    $s=Open-GuestSession $vm
    try {
        Install-GuestTools $s $null -ScriptOnly
        Assert-GuestScript $s
        if (!(Stop-GuestClaude $s)) { return }
        Write-Step '目标为虚拟机 ClaudeDesk。提示和结果显示在主机。'
        $resume=$script:OwnTranscript
        if ($resume) { Stop-Transcript | Out-Null; $script:OwnTranscript=$false }
        try {
            $reply=Invoke-Command -Session $s -ErrorAction Stop -ScriptBlock {
                $ErrorActionPreference='Stop'
                if ((Get-ExecutionPolicy) -eq 'Restricted') { Set-ExecutionPolicy RemoteSigned -Scope Process -Force }
                & 'C:\ProgramData\ClaudeSetup5\ClaudeSetup.ps1' -Guest -Action GuestUninstall
            }
            $done=@($reply) -ccontains 'CS5-CLEANED'
        } finally {
            if ($resume) {
                try { Start-Transcript -Path $script:TranscriptPath -Append | Out-Null; $script:OwnTranscript=$true }
                catch { Write-Note '主机菜单日志无法续写。' }
            }
        }
    } finally { Remove-PSSession $s -ErrorAction SilentlyContinue }
    if (!$done) { Write-Info '虚拟机未清理，本机的快捷方式和连接记录保持原样。'; return }
    try { Set-ClaudeRemoteApp -Remove }
    catch { Write-Note "单窗口发布未撤销，可稍后运行 10 → 5。$($_.Exception.Message)" }
    $items=@(Get-ClaudeLeftovers @($vm.Id.ToString('N')) | Where-Object { $_.Kind -in 'Link','Rdp','Publish' -or $_.Text -like '单窗口*' })
    if (Remove-ClaudeLeftovers $items) { throw '虚拟机内已清理，但本机有部分连接残留，请处理上方原因后重试。' }
    Write-Ok '虚拟机内的 Claude 已清理，虚拟机及其文件已保留。'
}
# 12。来宾内下载并校验官方 zip，解压到 C:\ProgramData\ClaudeSetup5\<Name>；失败不留半成品。
function Install-GuestToolZip([string]$Name,[string]$Url,[string]$Sha256,[string]$SubDir,[string]$CheckFile) {
    $tools = 'C:\ProgramData\ClaudeSetup5'
    $dest = Join-Path $tools $Name
    $stage = Join-Path $tools ($Name + '-' + [guid]::NewGuid().ToString('N'))
    $made = $false
    try {
        [void][IO.Directory]::CreateDirectory($stage)
        $zip = Join-Path $stage 'download.zip'
        $ProgressPreference = 'SilentlyContinue'
        $tls = [Net.ServicePointManager]::SecurityProtocol
        try {
            [Net.ServicePointManager]::SecurityProtocol = $tls -bor [Net.SecurityProtocolType]::Tls12
            Invoke-WebRequest -UseBasicParsing -Uri $Url -OutFile $zip -TimeoutSec 900 -ErrorAction Stop
        } catch { throw "下载 $Name 失败，请检查来宾网络或代理后重试。$($_.Exception.Message)" }
        finally { [Net.ServicePointManager]::SecurityProtocol = $tls }
        if ((Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash -ine $Sha256) { throw "$Name 压缩包 SHA-256 校验失败，未安装。" }
        if (Test-Path -LiteralPath $dest) { Assert-PlainPath $dest; [IO.Directory]::Delete($dest,$true) }
        if ($SubDir) {
            [IO.Compression.ZipFile]::ExtractToDirectory($zip,$stage)
            if (!(Test-Path -LiteralPath (Join-Path $stage $SubDir) -PathType Container)) { throw "$Name 压缩包结构与预期不符。" }
            [IO.Directory]::Move((Join-Path $stage $SubDir),$dest); $made = $true
        } else {
            [void][IO.Directory]::CreateDirectory($dest); $made = $true
            [IO.Compression.ZipFile]::ExtractToDirectory($zip,$dest)
        }
        if (!(Test-Path -LiteralPath (Join-Path $dest $CheckFile) -PathType Leaf)) { throw "$Name 解压后未找到 $CheckFile，安装未完成。" }
        Write-Ok "已安装 $Name 到 $dest"
    } catch {
        if ($made -and (Test-Path -LiteralPath $dest)) { try { [IO.Directory]::Delete($dest,$true) } catch { } }
        throw
    } finally {
        if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue }
    }
}
# 12 → 来宾。把 Desktop Commander 预装到 C:\ProgramData\ClaudeSetup5\desktop-commander（固定版本）。
# 由 node.exe 直接启动，不再用 npx 现场下载：npm 冷安装要几分钟，会超过 Claude 的 MCP 连接超时。
function Install-GuestDesktopCommander([string]$NodeDir) {
    $tools = 'C:\ProgramData\ClaudeSetup5'
    $prefix = Join-Path $tools 'desktop-commander'
    $ver = '0.3.9'
    $main = Join-Path $prefix 'node_modules\@wonderwhy-er\desktop-commander\dist\index.js'
    $pkg = Join-Path $prefix 'node_modules\@wonderwhy-er\desktop-commander\package.json'
    if ((Test-Path -LiteralPath $main -PathType Leaf) -and (Test-Path -LiteralPath $pkg -PathType Leaf)) {
        try { if ((ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($pkg))).version -eq $ver) { return } } catch { }
    }
    Write-Info "正在安装 Desktop Commander $ver（npm 首次下载可能需要几分钟）..."
    if (Test-Path -LiteralPath $prefix) { Assert-PlainPath $prefix; Remove-Item -LiteralPath $prefix -Recurse -Force -ErrorAction SilentlyContinue }
    $oldPath = $env:PATH
    $oldPuppeteer = $env:PUPPETEER_SKIP_DOWNLOAD
    $oldEap = $ErrorActionPreference
    $code = 1
    try {
        $env:PATH = $NodeDir + ';' + $oldPath   # npm 安装脚本里的 node 需要在 PATH 中
        $env:PUPPETEER_SKIP_DOWNLOAD = 'true'   # 跳过 Puppeteer 的 Chrome 下载，需要时由服务自行处理
        # npm 会把 npm notice 写到 stderr；PowerShell 5.1 在 Stop 下会将原生命令的 stderr 当成终止错误，这里临时改为 Continue。
        $ErrorActionPreference = 'Continue'
        & (Join-Path $NodeDir 'npm.cmd') install --prefix $prefix --no-audit --no-fund --loglevel=error "@wonderwhy-er/desktop-commander@$ver" 2>&1 | ForEach-Object { Write-Info ([string]$_) }
        $code = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $oldEap
        $env:PATH = $oldPath
        if ($null -eq $oldPuppeteer) { Remove-Item Env:PUPPETEER_SKIP_DOWNLOAD -ErrorAction SilentlyContinue } else { $env:PUPPETEER_SKIP_DOWNLOAD = $oldPuppeteer }
    }
    if ($code -ne 0) { throw "Desktop Commander 安装失败（npm 退出码 $code）。请检查来宾网络或代理后重试。" }
    if (!(Test-Path -LiteralPath $main -PathType Leaf)) { throw 'Desktop Commander 安装后未找到入口文件。' }
    Write-Ok "已安装 Desktop Commander $ver 到 $prefix"
}
# 当前 Profile 的 Claude Desktop 配置路径：优先已有 claude_desktop_config.json 的目录，其次已存在的目录。
function Get-GuestClaudeConfigFile {
    $cache = Join-Path $PkgDataDir 'LocalCache'
    $local = Join-Path $env:LOCALAPPDATA $ClaudeProfile
    $roaming = Join-Path $env:APPDATA $ClaudeProfile
    if ($ClaudeProfile -eq 'Claude-3p') { $dirs = @($local,(Join-Path $cache "Local\$ClaudeProfile"),$roaming,(Join-Path $cache "Roaming\$ClaudeProfile")) }
    else { $dirs = @($roaming,(Join-Path $cache "Roaming\$ClaudeProfile"),$local,(Join-Path $cache "Local\$ClaudeProfile")) }
    foreach ($d in $dirs) { $p = Join-Path $d 'claude_desktop_config.json'; if (Test-Path -LiteralPath $p -PathType Leaf) { return $p } }
    foreach ($d in $dirs) { if (Test-Path -LiteralPath $d -PathType Container) { return (Join-Path $d 'claude_desktop_config.json') } }
    return $null
}
# 12。仅虚拟机部署模式：主机经 PowerShell Direct 在来宾内执行 Windows-MCP 动作并返回来宾的输出。
function Invoke-GuestMcpAction([ValidateSet('GuestMcp','GuestMcpCheck','GuestSkill','GuestSkillFull','GuestSkillCheck')][string]$GuestAction,[switch]$StopClaude) {
    if ($Guest) { throw '请在主机菜单选择 12。' }
    try { Import-Module Hyper-V -ErrorAction Stop } catch { throw '此项仅用于虚拟机部署模式：本机没有可用的 Hyper-V。' }
    $vm = Get-ManagedVM -SkipMedia
    if ($vm.State -ne 'Running') { throw '请先用 5 → 7 启动虚拟机并登录桌面，再重试。' }
    $s = $null
    try {
        $s = Open-GuestSession $vm
        Install-GuestTools $s $null -ScriptOnly
        Assert-GuestScript $s
        if ($StopClaude -and !(Stop-GuestClaude $s)) { return @() }
        $resume=$script:OwnTranscript
        if ($resume) { Stop-Transcript | Out-Null; $script:OwnTranscript=$false }
        try {
            $reply=Invoke-Command -Session $s -ArgumentList $ClaudeProfile,$GuestAction -ErrorAction Stop -ScriptBlock {
                param($profileName,$act)
                $ErrorActionPreference='Stop'
                if ((Get-ExecutionPolicy) -eq 'Restricted') { Set-ExecutionPolicy RemoteSigned -Scope Process -Force }
                # 把来宾脚本的 Write-Host 等信息流并回成功流，主机才能显示明细。
                & 'C:\ProgramData\ClaudeSetup5\ClaudeSetup.ps1' -Guest -Action $act -ClaudeProfile $profileName *>&1 |
                    ForEach-Object { if ($_ -is [System.Management.Automation.InformationRecord]) { [string]$_.MessageData } else { [string]$_ } }
            }
            return @($reply)
        } finally {
            if ($resume) {
                try { Start-Transcript -Path $script:TranscriptPath -Append | Out-Null; $script:OwnTranscript=$true }
                catch { Write-Note '主机菜单日志无法续写。' }
            }
        }
    } finally { if ($s) { Remove-PSSession $s -ErrorAction SilentlyContinue } }
}
# 显示来宾返回的测试/开启明细；状态码行留给调用方判断。
function Write-GuestMcpReply($Reply) {
    foreach ($x in @($Reply)) {
        $t = ([string]$x).Trim()
        if (!$t -or $t -match '^CS5-(?:MCP|SKILL)-(OK|ON|OFF|FAIL)$') { continue }
        Write-Info $t
    }
}
# 12 → 1。仅虚拟机部署模式：主机经 PowerShell Direct 在来宾开启 Desktop Commander 与裁剪后的 Windows-MCP。
function Enable-GuestWindowsMcp {
    if ($Guest) { throw '请在主机菜单选择 12。' }
    Write-Step '开启 Windows-MCP（虚拟机 ClaudeDesk）'
    Write-Note '为虚拟机内 Claude Desktop 的本地 MCP 写入 desktop-commander 与 windows-mcp（已排除 PowerShell、Registry、FileSystem）。需要退出虚拟机里的 Claude。'
    $reply = @(Invoke-GuestMcpAction 'GuestMcp' -StopClaude)
    Write-GuestMcpReply $reply
    if ($reply -notcontains 'CS5-MCP-ON') { Write-Info '虚拟机未确认开启 Windows-MCP，请查看上方输出。'; return }
    Write-Ok '虚拟机里的 Claude 已开启 Windows-MCP。'
    Write-Note '请在虚拟机桌面重新打开 Claude Desktop，再用 12 → 2 测试是否生效。'
}
# 12 → 2。仅虚拟机部署模式：在来宾内检查配置、组件，并向两个 MCP 服务器做 initialize / tools/list 握手。
function Test-GuestWindowsMcp {
    if ($Guest) { throw '请在主机菜单选择 12。' }
    Write-Step '测试 Windows-MCP 是否已开启（虚拟机 ClaudeDesk）'
    $reply = @(Invoke-GuestMcpAction 'GuestMcpCheck')
    Write-GuestMcpReply $reply
    if ($reply -ccontains 'CS5-MCP-OK') { Write-Ok '测试通过：Windows-MCP 已正确开启。' }
    elseif ($reply -ccontains 'CS5-MCP-OFF') { Write-Note '尚未开启 Windows-MCP。请选择 12 → 1 开启。' }
    else { Write-Note '测试未通过，请查看上方输出。' }
}
# 12。主菜单入口：开启或测试。
function Invoke-WindowsMcpMenu {
    Write-Step '开启 Windows-MCP'
    Write-Info '1  开启 / 更新配置（写入两个本地 MCP）'
    Write-Info '2  测试是否已开启（配置、组件与两个 MCP 握手）'
    Write-Info '0  返回'
    switch (([string](Read-Host '选择编号')).Trim()) {
        '1' { Enable-GuestWindowsMcp }
        '2' { Test-GuestWindowsMcp }
        '0' { }
        ''  { }
        default { Write-Note '没有这个选项。' }
    }
}
# 12 → 来宾。Node.js、uv 与 Desktop Commander 只装到 C:\ProgramData\ClaudeSetup5（不改 PATH），
# 再把 Desktop Commander 与裁剪后的 Windows-MCP 合并写入当前 Profile 的 claude_desktop_config.json。
function Invoke-GuestWindowsMcp {
    if (!$Guest) { throw '仅用于来宾。' }
    if (@(Get-Process -Name 'claude' -ErrorAction SilentlyContinue).Count) { throw '虚拟机里的 Claude Desktop 正在运行。请先在虚拟机中完全退出 Claude（托盘 → Quit），再运行 12。' }
    $tools = 'C:\ProgramData\ClaudeSetup5'
    Assert-PlainPath $tools
    $arch = Get-OsArch
    if ($arch -notin 'x64','arm64') { throw "不支持的来宾架构 $arch。" }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $nodeDir = Join-Path $tools 'nodejs'
    $uvDir = Join-Path $tools 'uv'
    $nodeExe = Join-Path $nodeDir 'node.exe'
    $uvx = Join-Path $uvDir 'uvx.exe'
    if (!(Test-Path -LiteralPath $nodeExe -PathType Leaf)) {
        $v = '26.15.1'
        $sha = if ($arch -eq 'arm64') { '41319cc1ed09ff2ec785fcc23343867d03e9479c5ebed3546a7fa50fb220729a' } else { 'd2547f11d5f9b9d227c73ae32ce7c47ea9acfdf1fe77421268909c5e0c37de1e' }
        Write-Info "来宾未找到 Node.js，正在下载 Node.js $v（$arch）。"
        Install-GuestToolZip -Name 'nodejs' -Url "https://nodejs.org/dist/v$v/node-v$v-win-$arch.zip" -Sha256 $sha -SubDir "node-v$v-win-$arch" -CheckFile 'npx.cmd'
    }
    if (!(Test-Path -LiteralPath $uvx -PathType Leaf)) {
        $v = '0.14.0'
        $file = if ($arch -eq 'arm64') { 'uv-aarch64-pc-windows-msvc.zip' } else { 'uv-x86_64-pc-windows-msvc.zip' }
        $sha = if ($arch -eq 'arm64') { '8499027486706f43a068b484e8ff22cc2eafe84d9207da46de848832544ff404' } else { '4599e5fcab7f4eb1c1524c2ead0a95f825971b5d32015cdc22477193b4b7e27f' }
        Write-Info "来宾未找到 uv，正在下载 uv $v（$arch）。"
        Install-GuestToolZip -Name 'uv' -Url "https://github.com/astral-sh/uv/releases/download/$v/$file" -Sha256 $sha -CheckFile 'uvx.exe'
    }
    if (!(Test-Path -LiteralPath $nodeExe -PathType Leaf) -or !(Test-Path -LiteralPath $uvx -PathType Leaf)) { throw 'Node.js 或 uv 未安装成功，请查看上方输出。' }
    Install-GuestDesktopCommander $nodeDir
    $dcMain = Join-Path $tools 'desktop-commander\node_modules\@wonderwhy-er\desktop-commander\dist\index.js'

    $file = Get-GuestClaudeConfigFile
    if (!$file) { throw "未找到 $ClaudeProfile 的 Claude Desktop 数据目录。请先在虚拟机里打开过 Claude Desktop，再运行 12。" }
    Assert-PlainPath (Split-Path -Path $file -Parent)
    if ((Test-Path -LiteralPath $file -PathType Leaf) -and ([IO.File]::GetAttributes($file) -band 1024)) { throw "配置文件是链接，未修改：$file" }

    $old = $null
    if (Test-Path -LiteralPath $file -PathType Leaf) { $old = [IO.File]::ReadAllText($file) }
    $doc = [pscustomobject]@{}
    if ($old -and $old.Trim()) {
        try { $doc = ConvertFrom-Json -InputObject $old -ErrorAction Stop }
        catch { throw "现有 Claude 配置文件不是有效 JSON，未修改：$file" }
        if ($null -eq $doc) { $doc = [pscustomobject]@{} }
        elseif ($doc -isnot [pscustomobject]) { throw "现有 Claude 配置文件格式不符，未修改：$file" }
    }
    $servers = $doc.PSObject.Properties['mcpServers']
    if ($servers -and $null -ne $servers.Value -and $servers.Value -isnot [pscustomobject]) { throw '现有 mcpServers 不是对象，未修改。' }
    if (!$servers -or $null -eq $servers.Value) { $doc | Add-Member -NotePropertyName mcpServers -NotePropertyValue ([pscustomobject]@{}) -Force }
    $map = $doc.mcpServers
    $map | Add-Member -NotePropertyName 'desktop-commander' -Force -NotePropertyValue ([pscustomobject]@{
        command = $nodeExe
        args    = @($dcMain)
    })
    $map | Add-Member -NotePropertyName 'windows-mcp' -Force -NotePropertyValue ([pscustomobject]@{
        command = $uvx
        args    = @('windows-mcp','serve','--exclude-tools','PowerShell,Registry,FileSystem')
    })

    $new = ConvertTo-Json -InputObject $doc -Depth 20
    $id = [guid]::NewGuid().ToString('N')
    $tmp = "$file.$id.tmp"
    try {
        [IO.File]::WriteAllText($tmp,$new,[Text.UTF8Encoding]::new($false))
        if (Test-Path -LiteralPath $file -PathType Leaf) {
            $bak = "$file.$id.bak"
            [IO.File]::Replace($tmp,$file,$bak)
            Write-Info "原配置已备份（含敏感信息） $bak"
        } else { [IO.File]::Move($tmp,$file) }
    } finally { if ([IO.File]::Exists($tmp)) { [IO.File]::Delete($tmp) } }
    $check = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($file))
    $dc = $check.mcpServers.'desktop-commander'
    $wm = $check.mcpServers.'windows-mcp'
    if (!$dc -or !$wm -or $dc.command -ne $nodeExe -or $wm.command -ne $uvx -or
        (@($dc.args) -join ' ') -cne $dcMain -or
        (@($wm.args) -join ' ') -cne 'windows-mcp serve --exclude-tools PowerShell,Registry,FileSystem') { throw 'MCP 配置写后校验失败，请核对上述备份。' }
    Write-Ok "已写入 $file"
    Write-Ok '已开启 Desktop Commander 与 Windows-MCP（已排除 PowerShell、Registry、FileSystem）。'
    Write-Note '请在虚拟机桌面重新打开 Claude Desktop，再用 12 → 2 测试是否生效。'
    return 'CS5-MCP-ON'
}
# 读取一行 JSON-RPC 消息，直到出现指定 id 的响应；超时或进程退出返回 $null。
function Read-McpJsonLine($Process,[int]$TimeoutSec,[int]$Id) {
    $deadline = [datetime]::UtcNow.AddSeconds($TimeoutSec)
    $task = $Process.StandardOutput.ReadLineAsync()   # 整个等待期间只挂一个读取任务，避免超时后重复挂起导致行被抢走
    while ([datetime]::UtcNow -lt $deadline) {
        $ms = [int]([math]::Max(1,[math]::Min(10000,($deadline - [datetime]::UtcNow).TotalMilliseconds)))
        if (!$task.Wait($ms)) { if ($Process.HasExited) { return $null }; continue }
        $line = $task.Result
        if ($null -eq $line) { return $null }
        if ($line.Trim()) {
            $msg = $null
            try { $msg = ConvertFrom-Json -InputObject $line -ErrorAction Stop } catch { $msg = $null }
            if ($null -ne $msg -and $msg.PSObject.Properties['id'] -and [string]$msg.id -eq [string]$Id) { return $msg }
        }
        $task = $Process.StandardOutput.ReadLineAsync()
    }
    return $null
}
# 向 MCP stdio 服务器发送 initialize 与 tools/list，返回工具名；只用于来宾内的 12 → 2 测试。
function Invoke-McpStdioProbe([string]$Exe,[string[]]$ArgList,[int]$TimeoutSec=60) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $Exe
    $psi.Arguments = (($ArgList | ForEach-Object { if ($_ -match '\s') { '"' + $_ + '"' } else { $_ } }) -join ' ')
    $psi.UseShellExecute = $false
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    $psi.StandardOutputEncoding = [Text.Encoding]::UTF8
    $psi.StandardErrorEncoding = [Text.Encoding]::UTF8
    $p = $null
    try {
        $p = [Diagnostics.Process]::Start($psi)
        [void]$p.StandardError.ReadToEndAsync()
        $p.StandardInput.WriteLine('{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"ClaudeSetupTest","version":"1"}}}')
        $p.StandardInput.Flush()
        $got = Read-McpJsonLine $p $TimeoutSec 1
        if ($null -eq $got) { return [pscustomobject]@{ Ok=$false; Tools=@(); Error='等待 initialize 响应超时' } }
        if ($got.error) { return [pscustomobject]@{ Ok=$false; Tools=@(); Error=('initialize 返回错误：' + [string]$got.error.message) } }
        $p.StandardInput.WriteLine('{"jsonrpc":"2.0","method":"notifications/initialized"}')
        $p.StandardInput.WriteLine('{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}')
        $p.StandardInput.Flush()
        $got = Read-McpJsonLine $p $TimeoutSec 2
        if ($null -eq $got) { return [pscustomobject]@{ Ok=$false; Tools=@(); Error='等待 tools/list 响应超时' } }
        if ($got.error) { return [pscustomobject]@{ Ok=$false; Tools=@(); Error=('tools/list 返回错误：' + [string]$got.error.message) } }
        $names = @($got.result.tools | ForEach-Object { [string]$_.name })
        return [pscustomobject]@{ Ok=$true; Tools=$names; Error='' }
    } catch {
        return [pscustomobject]@{ Ok=$false; Tools=@(); Error=$_.Exception.Message }
    } finally {
        if ($p) { try { $p.Kill() } catch { }; try { $p.Dispose() } catch { } }
    }
}
# 12 → 2 来宾侧。检查配置文件与组件，并向两个 MCP 服务器各做一次 initialize / tools/list 握手。
function Test-GuestWindowsMcpInGuest {
    if (!$Guest) { throw '仅用于来宾。' }
    if (-not ([Environment]::UserInteractive -and ((Get-Process -Id $PID).SessionId -gt 0))) {
        # PowerShell Direct 的会话没有交互桌面，windows-mcp 无法在其中启动；改在已登录桌面运行并读回结果。
        $resultFile = Join-Path $env:LOCALAPPDATA 'ClaudeSetup5\mcp-check.txt'
        Remove-Item -LiteralPath $resultFile -Force -ErrorAction SilentlyContinue
        try { Invoke-GuestDriveTask -Mode GuestMcpCheckUI }
        catch { Write-Note ('无法在来宾桌面运行测试：' + $_.Exception.Message); return 'CS5-MCP-FAIL' }
        if (!(Test-Path -LiteralPath $resultFile -PathType Leaf)) { Write-Note '来宾桌面未返回测试结果，请确认虚拟机桌面已登录后再试。'; return 'CS5-MCP-FAIL' }
        $lines = @([IO.File]::ReadAllLines($resultFile))
        Remove-Item -LiteralPath $resultFile -Force -ErrorAction SilentlyContinue
        $code = ''
        foreach ($l in $lines) {
            $t = ([string]$l).Trim()
            if ($t -match '^CS5-MCP-(OK|OFF|FAIL)$') { $code = $t; continue }
            if ($t) { Write-Info $t }
        }
        if ($code -cnotin 'CS5-MCP-OK','CS5-MCP-OFF') { $code = 'CS5-MCP-FAIL' }
        return $code
    }
    $tools = 'C:\ProgramData\ClaudeSetup5'
    $file = Get-GuestClaudeConfigFile
    if (!$file -or !(Test-Path -LiteralPath $file -PathType Leaf)) { Write-Note '未找到 claude_desktop_config.json，尚未开启 Windows-MCP。'; return 'CS5-MCP-OFF' }
    $nodeExe = Join-Path $tools 'nodejs\node.exe'
    $dcMain = Join-Path $tools 'desktop-commander\node_modules\@wonderwhy-er\desktop-commander\dist\index.js'
    $uvx = Join-Path $tools 'uv\uvx.exe'
    $wmArgs = 'windows-mcp serve --exclude-tools PowerShell,Registry,FileSystem'
    $ok = $true
    $cfg = $null
    try { $cfg = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($file)) -ErrorAction Stop }
    catch { Write-Note "配置文件不是有效 JSON：$file"; return 'CS5-MCP-FAIL' }
    $dc = $cfg.mcpServers.'desktop-commander'
    $wm = $cfg.mcpServers.'windows-mcp'
    if (!$dc -or !$wm) { Write-Note "配置缺少 desktop-commander 或 windows-mcp：$file"; return 'CS5-MCP-FAIL' }
    if ($dc.command -ne $nodeExe -or (@($dc.args) -join ' ') -cne $dcMain) { $ok=$false; Write-Note 'Desktop Commander 配置没指向预装版本（可能仍是旧的 npx 配置），请重新运行 12 → 1。' }
    if ($wm.command -ne $uvx -or (@($wm.args) -join ' ') -cne $wmArgs) { $ok=$false; Write-Note 'Windows-MCP 配置与预期不一致，请重新运行 12 → 1。' }
    if (!(Test-Path -LiteralPath $nodeExe -PathType Leaf)) { $ok=$false; Write-Note "缺少 $nodeExe" }
    if (!(Test-Path -LiteralPath $dcMain -PathType Leaf)) { $ok=$false; Write-Note '未安装 Desktop Commander（缺少入口文件），请重新运行 12 → 1。' }
    if (!(Test-Path -LiteralPath $uvx -PathType Leaf)) { $ok=$false; Write-Note "缺少 $uvx" }
    if (!$ok) { return 'CS5-MCP-FAIL' }
    Write-Ok "配置文件：$file"
    if (@(Get-Process -Name 'claude' -ErrorAction SilentlyContinue).Count) {
        try {
            # 测试在普通用户会话中运行，用 CIM 读取进程路径，避免跨完整性级别读取 Process.Path 失败。
            $live = @(Get-CimInstance Win32_Process -Filter "Name='node.exe' OR Name='uvx.exe'" -ErrorAction Stop | Where-Object { $_.ExecutablePath -and (Test-IsUnder $_.ExecutablePath $tools) })
            if ($live.Count -gt 0) { Write-Ok ('Claude 正在运行，已看到 {0} 个由本目录启动的 MCP 进程。' -f $live.Count) }
            else { $ok=$false; Write-Note 'Claude 正在运行，但没有看到本目录启动的 MCP 进程。请完全退出后重新打开 Claude Desktop。' }
        } catch { Write-Note ('无法枚举 MCP 进程：' + $_.Exception.Message) }
    }
    $p = Invoke-McpStdioProbe $nodeExe @($dcMain) 60
    if (!$p.Ok) { $ok=$false; Write-Note ("Desktop Commander 握手失败：" + $p.Error) }
    else { Write-Ok ("Desktop Commander 握手成功，{0} 个工具。" -f @($p.Tools).Count) }
    $p = Invoke-McpStdioProbe $uvx @('windows-mcp','serve','--exclude-tools','PowerShell,Registry,FileSystem') 120
    if (!$p.Ok) { $ok=$false; Write-Note ("Windows-MCP 握手失败：" + $p.Error) }
    else {
        $names = @($p.Tools)
        $missing = @(@('Screenshot','Snapshot','Click','Type') | Where-Object { $names -notcontains $_ })
        $leaked = @(@('PowerShell','Registry','FileSystem') | Where-Object { $names -contains $_ })
        if ($missing.Count -gt 0) { $ok=$false; Write-Note ('Windows-MCP 缺少工具：' + ($missing -join '、')) }
        if ($leaked.Count -gt 0) { $ok=$false; Write-Note ('Windows-MCP 没有按裁剪配置排除：' + ($leaked -join '、')) }
        if ($missing.Count -eq 0 -and $leaked.Count -eq 0) { Write-Ok ("Windows-MCP 握手成功，{0} 个工具（已排除 PowerShell、Registry、FileSystem）。" -f $names.Count) }
    }
    if (!$ok) { return 'CS5-MCP-FAIL' }
    Write-Ok '检测通过。若 Claude 正在运行，可在 设置 → 插件 中看到 desktop-commander 与 windows-mcp。'
    return 'CS5-MCP-OK'
}
# 11。主菜单入口：向虚拟机里的 Claude Desktop 安装扩展 skill。以后新增的 skill 在这里追加编号。
function Invoke-SkillMenu {
    Write-Step '扩展skill虚拟机安装'
    Write-Info '1  安装测试科研Nature绘图skill（AgentFigureGallery）'
    Write-Info '0  返回'
    switch (([string](Read-Host '选择编号')).Trim()) {
        '1' { Invoke-FigureSkillMenu }
        '0' { }
        ''  { }
        default { Write-Note '没有这个选项。' }
    }
}
# 11 → 1。
function Invoke-FigureSkillMenu {
    Write-Step '科研Nature绘图skill（虚拟机 ClaudeDesk）'
    Write-Info '1  安装 / 更新完整图库版（16,414 张参考图），并运行完整功能测试'
    Write-Info '2  只运行完整功能测试'
    Write-Info '3  安装 / 更新精选图库版（284 张参考图，占用空间小）'
    Write-Info '0  返回'
    $act=switch (([string](Read-Host '选择编号')).Trim()) {
        '1' { 'GuestSkillFull' }
        '2' { 'GuestSkillCheck' }
        '3' { 'GuestSkill' }
        '0' { '' }
        ''  { '' }
        default { Write-Note '没有这个选项。'; '' }
    }
    if (!$act) { return }
    if ($act -eq 'GuestSkillFull') { Write-Note '第一次安装共下载约 2 GB，虚拟机 C 盘需要 8 GB 可用空间。中断后重新选择会接着下载。请保持窗口打开，明细在完成后一次显示。' }
    elseif ($act -eq 'GuestSkill') { Write-Note '第一次安装要下载约 86 MB 的图库和 Python 绘图组件，可能需要几分钟。明细在完成后一次显示。' }
    else { Write-Info '测试约需一分钟，不调用模型，不产生费用。' }
    $reply=@(Invoke-GuestMcpAction $act)
    Write-GuestMcpReply $reply
    if ($reply -ccontains 'CS5-SKILL-OFF') { Write-Note '虚拟机里还没有安装这个 skill。请选择 11 → 1 → 1（完整图库）或 11 → 1 → 3（精选图库）安装。'; return }
    if ($reply -cnotcontains 'CS5-SKILL-OK') { Write-Note '测试未通过，请查看上方标为 [失败] 的项目。'; return }
    Write-Ok '科研Nature绘图skill 已安装，完整功能测试通过。'
    Write-Next '在虚拟机里完全退出并重新打开 Claude，新建 Cowork 任务，选择 Z:\Projects 下的项目文件夹，发送下面这句话，确认 Claude 能实际使用它：'
    Write-Info '使用 agent-figure-gallery skill，先运行 selftest，通过后用模拟数据画一张 Nature 风格四联图，把 PNG、PDF 和绘图脚本保存到当前文件夹。'
}
# 11 → 1 来宾侧。上游代码固定到一个提交，下载后核对 SHA-256。插件版本变化时，Claude 会在下次启动时重新同步。
$script:FigureSkill=@{
    Commit ='167a76a9a07dec5c1942b4c77f3c474225221c04'
    Sha256 ='4005b8b8777d45f2c29362ccf25d572a12f3a08e21c768c7c66b78fb53c30dbf'
    Version='0.2.0-167a76a9-r2'
    Plugin ='C:\Program Files\Claude\org-plugins\agent-figure-gallery'
}
# 运行原生命令。PowerShell 5.1 在 Stop 下会把 stderr 当成终止错误，这里临时改为 Continue。
function Invoke-FigureNative([string]$Exe,[string[]]$ArgList,[string]$What) {
    $oldEap=$ErrorActionPreference
    try {
        $ErrorActionPreference='Continue'
        $ProgressPreference='Continue' # 进度条会实时传回主机窗口
        $text=@(& $Exe @ArgList 2>&1 | ForEach-Object {
            if ([string]$_ -match '^PROGRESS (\d+) (.+)$') { Write-Progress -Activity 'AgentFigureGallery' -Status $Matches[2] -PercentComplete ([int]$Matches[1]) }
            else { [string]$_ }
        })
        $code=$LASTEXITCODE
    } finally { $ErrorActionPreference=$oldEap; Write-Progress -Activity 'AgentFigureGallery' -Completed }
    if ($code -ne 0) { throw "$What 失败（退出码 $code）。$(@($text | Select-Object -Last 6) -join ' ')" }
}
# 测试用的独立 Python 环境，不改动已有的 Python。Cowork 使用自己沙箱里的 Python，与它无关。
function Get-FigurePython {
    $dir='C:\ProgramData\ClaudeSetup5\afg-venv'
    $exe=Join-Path $dir 'Scripts\python.exe'
    $probe=@('-c','import PIL, matplotlib')
    if (Test-Path -LiteralPath $exe -PathType Leaf) {
        try { Invoke-FigureNative $exe $probe '检查绘图组件'; return $exe } catch { Write-Info '绘图组件不完整，正在重建。' }
    }
    $py=Find-Python
    if (!$py) { $py=Install-GuestPython }
    if ($py.Version -lt [version]'3.10') { throw "这个 skill 需要 Python 3.10 或更高版本，虚拟机里是 $($py.Version)。请更新后重试。" }
    Assert-PlainPath $dir
    Write-Info '正在安装 Python 绘图组件（Pillow、matplotlib）。'
    Invoke-FigureNative $py.Exe (@($py.Args)+@('-m','venv','--clear',$dir)) '创建 Python 环境'
    Invoke-FigureNative $exe @('-m','pip','install','--disable-pip-version-check','--quiet','Pillow>=10.1','matplotlib>=3.8') '安装绘图组件（需要虚拟机能访问 pypi.org）'
    Invoke-FigureNative $exe $probe '检查绘图组件'
    return $exe
}
# 运行 afg.py selftest 并显示每一项，全部通过时返回 $true。
function Invoke-FigureSelfTest([string]$Python,[string]$SkillDir) {
    $out=Join-Path $LogDir 'AgentFigureGallery-Test'
    $result=Join-Path $out 'result.txt'
    if (Test-Path -LiteralPath $result) { [IO.File]::Delete($result) }
    $why=''
    try { Invoke-FigureNative $Python @((Join-Path $SkillDir 'afg.py'),'selftest',$out) '功能测试' } catch { $why=$_.Exception.Message }
    if (!(Test-Path -LiteralPath $result -PathType Leaf)) { Write-Note "测试没有返回结果。$why"; return $false }
    $lines=@([IO.File]::ReadAllLines($result))
    foreach ($l in $lines) { if ($l.StartsWith('[通过]')) { Write-Ok $l } elseif ($l.StartsWith('[失败]')) { Write-Note $l } }
    Write-Info "示例图和绘图脚本（虚拟机内） $out"
    return ($lines -ccontains 'AFG-SELFTEST-OK')
}
function Install-GuestFigureSkill([switch]$Full) {
    if (!$Guest) { throw '仅用于来宾。' }
    $skill=$script:FigureSkill
    $version=if ($Full) { $skill.Version+'-full' } else { $skill.Version }
    $tools='C:\ProgramData\ClaudeSetup5'
    $org=Split-Path -Path $skill.Plugin -Parent
    Assert-PlainPath $tools
    Assert-PlainPath $skill.Plugin
    $cache=Join-Path $tools 'afg-library' # 完整图库的下载目录，安装成功后删除，中断时用于续传
    if ($Full) {
        Assert-PlainPath $cache
        if ([IO.DriveInfo]::new('C').AvailableFreeSpace -lt 8GB) { throw "虚拟机 C 盘只剩 $(Format-GB ([IO.DriveInfo]::new('C').AvailableFreeSpace))，安装完整图库需要 8 GB。" }
    }
    $python=Get-FigurePython
    $utf8=[Text.UTF8Encoding]::new($false)
    $id=[guid]::NewGuid().ToString('N')
    $zip=Join-Path $tools "afg-$id.zip"
    $stage="C:\Program Files\Claude\afg-$id" # 组好并测试通过后，才放进 org-plugins。
    $dir=Join-Path $stage 'skills\agent-figure-gallery'
    try {
        Write-Info '正在下载 AgentFigureGallery 0.2.0（约 86 MB）。'
        $ProgressPreference='SilentlyContinue'
        $tls=[Net.ServicePointManager]::SecurityProtocol
        try {
            [Net.ServicePointManager]::SecurityProtocol=$tls -bor [Net.SecurityProtocolType]::Tls12
            Invoke-WebRequest -UseBasicParsing -Uri "https://codeload.github.com/Dsadd4/AgentFigureGallery/zip/$($skill.Commit)" -OutFile $zip -TimeoutSec 900 -ErrorAction Stop
        } catch { throw "下载 AgentFigureGallery 失败，请检查来宾网络或代理后重试。$($_.Exception.Message)" }
        finally { [Net.ServicePointManager]::SecurityProtocol=$tls }
        if ((Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash -ine $skill.Sha256) { throw 'AgentFigureGallery 压缩包 SHA-256 校验失败，未安装。' }
        Write-Ok '下载完成，SHA-256 校验通过。'

        [void][IO.Directory]::CreateDirectory($dir)
        [void][IO.Directory]::CreateDirectory((Join-Path $stage '.claude-plugin'))
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $pack=[IO.Compression.ZipFile]::OpenRead($zip)
        try {
            $reader=[IO.StreamReader]::new($pack.GetEntry("AgentFigureGallery-$($skill.Commit)/skills/agent-figure-gallery/SKILL.md").Open(),$utf8)
            try { $text=$reader.ReadToEnd().Replace("`r`n","`n") } finally { $reader.Dispose() }
        } finally { $pack.Dispose() }
        # 上游说明保持原文，只补充触发词，并在前面加上 Claude Desktop 中的运行方式。
        $mark="`n## Core Rule`n"
        $tail='so figure aesthetics continuously improve.'
        if ($text.IndexOf($mark) -lt 0 -or $text.IndexOf($tail) -lt 0) { throw '上游 SKILL.md 格式与预期不符，未安装。' }
        $text=$text.Replace($tail,$tail+' Use for 科研绘图, 论文配图, Nature 风格图, publication-ready figures and any scatter, line, bar, box, heatmap, UMAP, spatial, microscopy or multi-panel scientific plot.')
        $text=$text.Replace($mark,"`n"+(Get-FigureSkillGuide)+"`n"+$mark)
        [IO.File]::WriteAllText((Join-Path $dir 'SKILL.md'),$text,$utf8)
        [IO.File]::WriteAllText((Join-Path $dir 'afg.py'),(Get-FigureSkillRunner)+"`n",$utf8)
        [IO.File]::WriteAllText((Join-Path $dir 'VERSION'),$version,$utf8)
        $json=ConvertTo-Json -InputObject ([ordered]@{name='agent-figure-gallery';version='0.2.0';description='AgentFigureGallery: Nature-style scientific figure references and taste memory';installationPreference='required'})
        [IO.File]::WriteAllText((Join-Path $stage '.claude-plugin\plugin.json'),$json,$utf8)
        [IO.File]::WriteAllText((Join-Path $stage 'version.json'),(ConvertTo-Json -InputObject ([ordered]@{version=$version})),$utf8)
        Invoke-FigureNative $python @((Join-Path $dir 'afg.py'),'pack',$zip,(Join-Path $dir 'kb.zip')) '整理图库'
        if ($Full) {
            $have=Join-Path $skill.Plugin 'skills\agent-figure-gallery\library'
            if ((Test-Path -LiteralPath (Join-Path $have 'library.json') -PathType Leaf) -and @(Get-ChildItem -LiteralPath $have -Filter '*.zip' -File).Count -eq 11) {
                Write-Info '已有完整图库，直接沿用，不重复下载。'
                [void][IO.Directory]::CreateDirectory((Join-Path $dir 'library'))
                foreach ($f in @(Get-ChildItem -LiteralPath $have -File)) { [IO.File]::Copy($f.FullName,(Join-Path $dir "library\$($f.Name)")) }
            } else {
                Invoke-FigureNative $python @((Join-Path $dir 'afg.py'),'library-download',$cache) '下载完整图库（已下载的部分会保留，重新选择可续传）'
                Write-Ok '完整图库 11 个压缩包下载完成，SHA-256 全部校验通过。'
                Invoke-FigureNative $python @((Join-Path $dir 'afg.py'),'library-build',$cache) '整理完整图库'
            }
        }

        Write-Info '正在运行完整功能测试。'
        if (!(Invoke-FigureSelfTest $python $dir)) { Write-Note '测试未通过，没有安装，原有版本保持不变。'; return 'CS5-SKILL-FAIL' }
        [void][IO.Directory]::CreateDirectory($org)
        if (Test-Path -LiteralPath $skill.Plugin) {
            try { [IO.Directory]::Delete($skill.Plugin,$true) }
            catch { throw "旧版本正在使用，无法替换。请完全退出虚拟机里的 Claude 后重试。$($_.Exception.Message)" }
        }
        [IO.Directory]::Move($stage,$skill.Plugin)
        if ($Full -and (Test-Path -LiteralPath $cache)) { Remove-Item -LiteralPath $cache -Recurse -Force -ErrorAction SilentlyContinue }
        Write-Ok "已安装到 $($skill.Plugin)"
        return 'CS5-SKILL-OK'
    } finally {
        if ([IO.File]::Exists($zip)) { [IO.File]::Delete($zip) }
        if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue }
    }
}
# 11 → 1 → 2 来宾侧。核对插件文件，再运行完整功能测试，并查看 Claude 是否已经同步。
function Test-GuestFigureSkill {
    if (!$Guest) { throw '仅用于来宾。' }
    $skill=$script:FigureSkill
    $dir=Join-Path $skill.Plugin 'skills\agent-figure-gallery'
    if (!(Test-Path -LiteralPath $dir -PathType Container)) { return 'CS5-SKILL-OFF' }
    foreach ($f in '.claude-plugin\plugin.json','version.json','skills\agent-figure-gallery\SKILL.md','skills\agent-figure-gallery\afg.py','skills\agent-figure-gallery\kb.zip') {
        if (!(Test-Path -LiteralPath (Join-Path $skill.Plugin $f) -PathType Leaf)) { Write-Note "[失败] 插件缺少 $f，请选择 11 → 1 重新安装。"; return 'CS5-SKILL-FAIL' }
    }
    $installed=(ConvertFrom-Json -InputObject ([IO.File]::ReadAllText((Join-Path $skill.Plugin 'version.json')))).version
    if ($installed -cnotin $skill.Version,($skill.Version+'-full')) { Write-Note "已安装 $installed，脚本自带 $($skill.Version)。可选择 11 → 1 更新。" }
    else { Write-Ok "插件文件完整，版本 $installed" }
    if (!(Invoke-FigureSelfTest (Get-FigurePython) $dir)) { return 'CS5-SKILL-FAIL' }
    # 仅供参考：不同版本的 Claude 可能直接读取 org-plugins，不一定留有副本。
    $copy=$null
    foreach ($root in (Join-Path $env:LOCALAPPDATA $ClaudeProfile),(Join-Path $PkgDataDir "LocalCache\Local\$ClaudeProfile"),(Join-Path $env:APPDATA $ClaudeProfile),(Join-Path $PkgDataDir "LocalCache\Roaming\$ClaudeProfile")) {
        if (!$copy -and (Test-Path -LiteralPath $root -PathType Container)) { $copy=Get-ChildItem -LiteralPath $root -Recurse -Filter 'afg.py' -File -ErrorAction SilentlyContinue | Select-Object -First 1 }
    }
    if ($copy) { Write-Ok 'Claude 已同步这个插件。' } else { Write-Info '没有找到 Claude 同步的副本。安装后还没有重新打开 Claude 时，这是正常的。' }
    return 'CS5-SKILL-OK'
}
# 写进 SKILL.md 的 Claude Desktop 运行说明。
function Get-FigureSkillGuide {
    return (@'
## Running inside Claude Desktop (read this first, it overrides the commands below)

This copy is packaged as a Claude Desktop plugin. The `agentfiguregallery` command is not on PATH. Use the bundled entry point instead:

1. `cd` into the project folder the user selected. Sessions and taste memory are saved there in `.agentfiguregallery/`, so they survive new chats. Never write into the plugin folder; it is read-only.
2. Locate the entry point in Bash:
   ```bash
   AFG="${CLAUDE_SKILL_DIR}/afg.py"
   [ -f "$AFG" ] || AFG=$(find /sessions /root /home /mnt "$HOME" -path '*/skills/agent-figure-gallery/afg.py' 2>/dev/null | head -1)
   python3 "$AFG" doctor
   ```
3. Replace every `agentfiguregallery <command>` below with `python3 "$AFG" <command>`. If Pillow or matplotlib is missing, run `python3 -m pip install --user Pillow matplotlib` (add `--break-system-packages` if pip asks for it).
4. Read the style guide from `.agentfiguregallery/profile/LIVING_STYLE_GUIDE.md`, not from the home folder.
5. The browser gallery (`--serve`, `--open`) cannot be reached from the user's desktop. Do this instead:
   ```bash
   python3 "$AFG" gallery --plot-type <plot_type> --task "<user task>" --limit 12 --session-id <name>
   python3 "$AFG" sheet --session <name>
   ```
   View the printed `candidates_N.png` under `.agentfiguregallery/outputs/`, show it to the user, and ask which IDs (for example `E01`) they like, select or reject. If the user wants no interaction, choose yourself and say which IDs you used and why.
6. `bundle` also copies the selected previews into `export_bundle/previews/`. Look at them before writing plotting code.
7. Save final figures in the project folder as PNG (300 dpi or higher) plus an editable PDF or SVG, together with the plotting script. Learn style only; never copy a reference figure or its data, and never invent the user's data.
8. `doctor` prints `candidate_total`: about 16,400 means the full library is installed, 284 means the curated pack. With the full library, the folder printed as `root:` also contains `PLOT_TYPE_PLAYBOOK.md`, `PLOT_TYPE_DESIGN_CARDS.md` and runnable `templates/<plot_type>_nature_template.py`; read the ones for the current plot type. Previews are unpacked on demand, so use `sheet` or `bundle` to view them instead of browsing folders. `setup`, `assets` and `install-skill` are disabled here.
9. To check the installation, run `python3 "$AFG" selftest`. It ends with `AFG-SELFTEST-OK` when everything works.
'@).Replace("`r`n","`n")
}
# 随插件安装的运行入口 afg.py，也包含完整功能测试。
function Get-FigureSkillRunner {
    return (@'
# -*- coding: utf-8 -*-
"""AgentFigureGallery 在 Claude Desktop 中的运行入口（由 ClaudeSetup 生成，上游代码未修改）。

插件目录是只读的，上游程序却要把会话写在自己的目录里。这里把图库包解到临时目录运行，
会话和审美记忆保存到当前项目的 .agentfiguregallery，换会话后仍可继续使用。
完整图库约 1.9 GB，图片留在 library 的压缩包里，用到哪张才取出哪张。
另加两个命令：sheet 生成候选图总览，代替沙箱里打不开的网页图库；selftest 做完整功能测试。
"""
import hashlib, io, json, os, re, shutil, subprocess, sys, tempfile, time, uuid, zipfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
KB = HERE / "kb.zip"
LIB = HERE / "library"  # 完整图库，安装完整版时才有
FULL = (LIB / "library.json").exists()
_ZIPS, _INDEX = {}, {}


def prepare():
    if sys.version_info < (3, 10):
        sys.exit("需要 Python 3.10 或更高版本")
    global FULL
    FULL = (LIB / "library.json").exists()
    base = Path(os.environ.get("AFG_HOME") or Path.cwd() / ".agentfiguregallery").resolve()
    (base / "outputs").mkdir(parents=True, exist_ok=True)
    ver = (HERE / "VERSION").read_text(encoding="utf-8").strip()
    tag = hashlib.sha256((str(base) + "|" + str(HERE) + "|" + ver).encode("utf-8")).hexdigest()[:16]
    root = Path(tempfile.gettempdir()).resolve() / ("afg-" + tag)
    if not (root / ".ready").exists():
        stage = root.with_name(root.name + "-" + uuid.uuid4().hex[:8])
        with zipfile.ZipFile(KB) as z:
            z.extractall(stage)
        if FULL:
            with zipfile.ZipFile(LIB / "core.zip") as z:
                z.extractall(stage)
        (stage / "skills" / "agent-figure-gallery").mkdir(parents=True, exist_ok=True)
        shutil.copyfile(HERE / "SKILL.md", stage / "skills" / "agent-figure-gallery" / "SKILL.md")
        (stage / ".ready").write_text(ver, encoding="utf-8")
        if root.exists():
            shutil.rmtree(root)
        for i in range(10):  # Windows 上杀毒软件可能短暂占用刚写好的文件
            try:
                os.replace(stage, root)
                break
            except PermissionError:
                if i == 9:
                    raise
                time.sleep(0.5)
    shutil.copytree(base / "outputs", root / "outputs", dirs_exist_ok=True)
    os.environ["AGENT_FIGURE_GALLERY_ROOT"] = str(root)
    os.environ["AFG_PROFILE_DIR"] = str(base / "profile")
    sys.dont_write_bytecode = True
    sys.path.insert(0, str(root))
    if FULL:
        hook(root)
    return base, root


def fetch(root, rel):
    """从完整图库的压缩包中取出一张预览图，已取出的直接使用。"""
    path = root / rel
    if FULL and not path.exists() and rel.startswith("assets/packs/full-public/previews/"):
        kind = rel.split("/")[4]
        if kind not in _ZIPS:
            _ZIPS[kind] = zipfile.ZipFile(LIB / (kind + ".zip"))
        data = _ZIPS[kind].read(rel)
        path.parent.mkdir(parents=True, exist_ok=True)
        tmp = path.with_name(path.name + "." + uuid.uuid4().hex[:8])
        tmp.write_bytes(data)
        os.utime(tmp, (1700000000, 1700000000))  # 上游按修改时间缓存图片特征，固定后换会话仍有效
        os.replace(tmp, path)
    return path


def hook(root):
    """让上游程序在打开图片前先把它取出来，并直接使用安装时算好的热图检查结果。上游文件不改动。"""
    from agentfiguregallery import cli, evolution, server
    checks = json.loads((LIB / "library.json").read_text(encoding="utf-8")).get("heatmap_checks", {})
    fetch(root, json.loads((LIB / "library.json").read_text(encoding="utf-8"))["first_preview"])
    signature, matrix, media = evolution.extract_visual_signature, server.visual_matrix_assessment, server.safe_media_path

    def new_signature(r, candidate, *a, **k):
        rel = str(candidate.get("preview_path_rel") or "")
        if rel:
            fetch(root, rel)
        return signature(r, candidate, *a, **k)

    def new_matrix(r, candidate, plot_type, mode="balanced"):
        rel = str(candidate.get("preview_path_rel") or "")
        if plot_type == "heatmap_matrix" and mode != "off" and rel:
            if rel in checks:
                return checks[rel]
            fetch(root, rel)
        return matrix(r, candidate, plot_type, mode=mode)

    def new_media(r, raw):
        from urllib.parse import unquote
        rel = unquote(raw).replace("\\", "/")
        if ".." not in rel:
            try:
                fetch(root, rel)
            except (KeyError, FileNotFoundError):
                pass
        return media(r, raw)

    evolution.extract_visual_signature = new_signature
    server.visual_matrix_assessment = cli.visual_matrix_assessment = new_matrix
    server.safe_media_path = new_media


# ---------------------------------------------------------------- 完整图库的下载与整理（安装时使用）
def progress(pct, text):
    print("PROGRESS %d %s" % (max(0, min(100, pct)), text), flush=True)


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for c in iter(lambda: f.read(1 << 20), b""):
            h.update(c)
    return h.hexdigest()


def entries():
    with zipfile.ZipFile(KB) as z:
        packs = json.loads(z.read("manifests/resource_manifest.json").decode("utf-8"))["packs"]
    return [p for p in packs if p["name"] == "full-public"][0]["entries"]


def download(dst):
    """下载 11 个官方压缩包。先用 GitHub 发布页，失败时改用 Hugging Face。支持续传，逐个核对 SHA-256。"""
    import ssl, urllib.error, urllib.request
    dst = Path(dst)
    dst.mkdir(parents=True, exist_ok=True)
    ctx = ssl.create_default_context()
    try:  # 新装的 Windows 可能缺少部分根证书，补充 pip 自带的一份
        from pip._vendor import certifi
        ctx.load_verify_locations(certifi.where())
    except Exception:
        pass
    items = entries()
    total, done = sum(e["size_bytes"] for e in items), 0
    for n, e in enumerate(items, 1):
        name = e["path"].rsplit("/", 1)[1]
        out, part = dst / name, dst / (name + ".part")
        urls = ["https://github.com/Dsadd4/AgentFigureGallery/releases/download/full-public-v0.1.0/" + name, e["url"]]
        if out.exists() and sha256(out) != e["sha256"]:
            out.unlink()
        tries, why = 0, ""
        while not out.exists():
            if tries >= 12:
                sys.exit("DOWNLOAD FAILED %s: %s" % (name, why))
            url = urls[(tries // 3) % 2]
            tries += 1
            have = part.stat().st_size if part.exists() else 0
            try:
                if have < e["size_bytes"]:
                    req = urllib.request.Request(url, headers={"User-Agent": "ClaudeSetup", **({"Range": "bytes=%d-" % have} if have else {})})
                    with urllib.request.urlopen(req, timeout=60, context=ctx) as r:
                        if have and r.status != 206:
                            have = 0
                        last = 0
                        with open(part, "ab" if have else "wb") as f:
                            for c in iter(lambda: r.read(1 << 18), b""):
                                f.write(c)
                                have += len(c)
                                tries = min(tries, 6) if time.time() - last > 5 else tries
                                if time.time() - last > 1:
                                    last = time.time()
                                    progress((done + have) * 90 // total, "download %d/%d  %.2f / %.2f GB" % (n, len(items), (done + have) / 2**30, total / 2**30))
                    if have < e["size_bytes"]:
                        raise OSError("connection closed early")
                if sha256(part) != e["sha256"]:
                    part.unlink()
                    raise OSError("SHA-256 mismatch")
                os.replace(part, out)
            except (OSError, urllib.error.URLError) as x:
                why = str(x)
                time.sleep(3)
        done += e["size_bytes"]
    return 0


def build(src):
    """把官方压缩包转成可以随机读取的 zip（图片原样保存），并入精选图库独有的图片记录，核对每张图都在。"""
    import tarfile
    src = Path(src)
    LIB.mkdir(exist_ok=True)
    have = set()
    shards = [e["path"].rsplit("/", 1)[1] for e in entries() if "/previews/" in e["path"]]
    for n, name in enumerate(shards):
        kind = name[len("previews-"):-len(".tar.gz")]
        progress(90 + n * 7 // len(shards), "build %d/%d  %s" % (n + 1, len(shards), kind))
        with tarfile.open(src / name) as t, zipfile.ZipFile(LIB / (kind + ".zip"), "w", zipfile.ZIP_STORED) as z:
            for m in t:
                rel = m.name[2:] if m.name.startswith("./") else m.name
                if m.isfile() and rel.startswith("assets/packs/full-public/previews/%s/" % kind) and ".." not in rel and rel not in have:
                    z.writestr(zipfile.ZipInfo(rel), t.extractfile(m).read())
                    have.add(rel)
    with zipfile.ZipFile(KB) as z:
        small = json.loads(z.read("data/reference_candidate_index.json").decode("utf-8"))["candidates"]
    with tarfile.open(src / "core.tar.gz") as t, zipfile.ZipFile(LIB / "core.zip", "w", zipfile.ZIP_DEFLATED) as z:
        for m in t:
            if not m.isfile() or ".." in m.name or m.name.startswith("/") or not m.name.startswith(("data/", "templates/", "PLOT_TYPE")) or m.name.endswith(".pyc"):
                continue
            data = t.extractfile(m).read()
            if m.name == "data/reference_candidate_index.json":
                index = json.loads(data.decode("utf-8"))
                items = index["candidates"]
                known = {c["stable_candidate_id"] for c in items}
                index["candidates"] = items + [c for c in small if c["stable_candidate_id"] not in known]
                missing = [c["preview_path_rel"] for c in items if c["preview_path_rel"] not in have]
                if missing:
                    sys.exit("LIBRARY INCOMPLETE: %d previews missing" % len(missing))
                data = json.dumps(index, ensure_ascii=False).encode("utf-8")
            z.writestr(m.name, data)
    info = {"first_preview": items[0]["preview_path_rel"], "records": len(index["candidates"]),
            "images": len({c["stable_candidate_id"] for c in index["candidates"]}), "heatmap_checks": {}}
    (LIB / "library.json").write_text(json.dumps(info), encoding="utf-8")
    # 上游每次检索热图都要逐张分析像素，这里一次算好
    with tempfile.TemporaryDirectory() as d:
        old = os.environ.get("AFG_HOME")
        os.environ["AFG_HOME"] = d
        try:
            _, root = prepare()
            from agentfiguregallery.server import visual_matrix_assessment
            maps = [c for c in index["candidates"] if c["plot_type"] == "heatmap_matrix"]
            for n, c in enumerate(maps):
                if n % 40 == 0:
                    progress(97 + n * 3 // len(maps), "check heatmaps %d/%d" % (n, len(maps)))
                info["heatmap_checks"][c["preview_path_rel"]] = visual_matrix_assessment(root, c, "heatmap_matrix")
        finally:
            os.environ.pop("AFG_HOME") if old is None else os.environ.__setitem__("AFG_HOME", old)
            for z in _ZIPS.values():
                z.close()
            _ZIPS.clear()
            shutil.rmtree(root, ignore_errors=True)
    (LIB / "library.json").write_text(json.dumps(info), encoding="utf-8")
    progress(100, "done")
    return 0


def pack(src, dst):
    """安装时使用：从 GitHub 官方压缩包取出运行所需的部分，内容原样保存。"""
    keep = ("agentfiguregallery/", "assets/", "data/", "frontend/", "manifests/")
    with zipfile.ZipFile(src) as a, zipfile.ZipFile(dst, "w", zipfile.ZIP_DEFLATED) as b:
        for i in a.infolist():
            name = i.filename.split("/", 1)[1]
            if not i.is_dir() and (name.startswith(keep) or name in ("LICENSE", "THIRD_PARTY_ATTRIBUTION.md")):
                b.writestr(name, a.read(i))
    return 0


def session_dir(root, name):
    from agentfiguregallery.server import resolve_session
    return resolve_session(root, name).parent


def sheet(base, root, argv):
    """候选图总览：每页 12 张，标注编号，保存到项目文件夹。"""
    import argparse
    from PIL import Image, ImageDraw, ImageFont
    p = argparse.ArgumentParser(prog="afg.py sheet")
    p.add_argument("--session", required=True)
    p.add_argument("--per-page", type=int, default=12)
    a = p.parse_args(argv)
    if a.per_page < 1:
        p.error("--per-page 至少为 1")
    d = session_dir(root, a.session)
    items = json.loads((d / "reference_session.json").read_text(encoding="utf-8"))["candidates"]
    if not items:
        sys.exit("这个会话没有候选图")
    font = ImageFont.load_default(20) if hasattr(ImageFont, "truetype") and _pil() >= (10, 1) else ImageFont.load_default()
    w, h, cap, cols = 420, 320, 34, 4
    pages = []
    for n in range(0, len(items), a.per_page):
        part = items[n:n + a.per_page]
        rows = (len(part) + cols - 1) // cols
        img = Image.new("RGB", (cols * w, rows * (h + cap)), "white")
        draw = ImageDraw.Draw(img)
        for i, c in enumerate(part):
            x, y = (i % cols) * w, (i // cols) * (h + cap)
            with Image.open(fetch(root, c["preview_path_rel"])) as im:
                im = im.convert("RGBA")
                im.thumbnail((w - 20, h - 12))
                img.paste(im, (x + (w - im.width) // 2, y + cap + (h - im.height) // 2), im)
            draw.text((x + 10, y + 8), "%s  %s" % (c["session_candidate_id"], c["candidate_id"]), fill="#0b2545", font=font)
            draw.rectangle((x, y, x + w - 1, y + h + cap - 1), outline="#cfd8e3")
        out = d / ("candidates_%d.png" % (n // a.per_page + 1))
        img.save(out)
        pages.append(str(base / out.relative_to(root)))
    print("candidate sheets:")
    for x in pages:
        print("  " + x)
    return 0


def _pil():
    import PIL
    return tuple(int(x) for x in re.findall(r"\d+", PIL.__version__)[:2])


def copy_previews(root, name):
    d = session_dir(root, name) / "export_bundle"
    data = json.loads((d / "reference_bundle.json").read_text(encoding="utf-8"))
    (d / "previews").mkdir(exist_ok=True)
    for c in data["selected_references"]:
        src = fetch(root, c["preview_path_rel"])
        shutil.copyfile(src, d / "previews" / src.name)


def main(argv):
    if argv[:1] == ["pack"]:
        return pack(argv[1], argv[2])
    if argv[:1] == ["library-download"]:
        return download(argv[1])
    if argv[:1] == ["library-build"]:
        return build(argv[1])
    if argv[:1] == ["selftest"]:
        return selftest(argv[1:])
    if argv[:1] and argv[0] in ("setup", "assets", "install-skill", "install-cursor-rule"):
        sys.exit("Claude Desktop 插件版不使用 %s。图库随插件提供，更新或更换图库请用主机菜单 11 → 1。" % argv[0])
    base, root = prepare()
    try:
        if argv[:1] == ["sheet"]:
            return sheet(base, root, argv[1:])
        from agentfiguregallery.cli import main as upstream
        sys.argv = ["agentfiguregallery"] + argv
        code = upstream() or 0
        if code == 0 and argv[:1] == ["bundle"]:
            i = [x for x, v in enumerate(argv) if v == "--session" or v.startswith("--session=")][0]
            copy_previews(root, argv[i].split("=", 1)[1] if "=" in argv[i] else argv[i + 1])
        return code
    finally:
        shutil.copytree(root / "outputs", base / "outputs", dirs_exist_ok=True, copy_function=shutil.copyfile)
        print("project files: %s" % base, file=sys.stderr)


# ---------------------------------------------------------------- 完整功能测试
FIGURE = r'''
import sys
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
import numpy as np
plt.rcParams.update({"font.family": "sans-serif", "font.sans-serif": ["Arial", "Helvetica", "DejaVu Sans"], "font.size": 7,
    "axes.linewidth": .6, "axes.spines.top": False, "axes.spines.right": False, "xtick.major.width": .6, "ytick.major.width": .6,
    "legend.frameon": False, "pdf.fonttype": 42, "svg.fonttype": "none"})
rng = np.random.default_rng(7)
C = ["#3C5488", "#00A087", "#E64B35", "#8491B4"]
mm = 1 / 25.4
fig, ax = plt.subplots(2, 2, figsize=(183 * mm, 120 * mm), constrained_layout=True)
a, b, c, d = ax.ravel()
for i, (x, y) in enumerate([(-2, 1), (1.6, 1.8), (.6, -1.8), (-1.6, -1.4)]):
    p = rng.normal((x, y), .55, (160, 2))
    a.scatter(*p.T, s=4, color=C[i], linewidths=0, alpha=.8)
    a.text(x, y + (1.9 if y > 0 else -2), "Type %d" % (i + 1), color=C[i], ha="center", va="center", weight="bold")
a.set(xlabel="UMAP 1", ylabel="UMAP 2", ylim=(-4.4, 4.4))
t = np.linspace(0, 24, 25)
for i, (r, top) in enumerate(((.14, .62), (.22, 1))):
    m = top * (1 - np.exp(-r * t))
    b.plot(t, m, color=C[i * 2], lw=1.2)
    b.fill_between(t, m * .94, m * 1.06, color=C[i * 2], alpha=.18, lw=0)
    b.text(24.4, m[-1], ("Control", "Treated")[i], color=C[i * 2], va="center")
b.set(xlabel="Time (h)", ylabel="Response (a.u.)", xlim=(0, 29), ylim=(0, 1.15))
g = [rng.normal(m, .35, 40) for m in (1, 1.5, 2.3)]
box = c.boxplot(g, widths=.5, showfliers=False, patch_artist=True, medianprops={"color": "black", "lw": .9})
for i, q in enumerate(box["boxes"]):
    q.set(facecolor=C[i], alpha=.35, lw=.6)
    c.scatter(rng.normal(i + 1, .07, 40), g[i], s=4, color=C[i], linewidths=0)
c.set(ylabel="Expression (log$_2$)", xticks=[1, 2, 3], xticklabels=["WT", "Het", "KO"])
im = d.imshow(np.corrcoef(rng.normal(size=(8, 14)) + np.repeat(rng.normal(size=(2, 14)), 4, 0) * 1.6), cmap="RdBu_r", vmin=-1, vmax=1, aspect="auto")
d.set(xlabel="Sample", ylabel="Sample", xticks=range(8), yticks=range(8), xticklabels=range(1, 9), yticklabels=range(1, 9))
fig.colorbar(im, ax=d, shrink=.8, label="Pearson r", pad=.02)
for n, x in zip("abcd", (a, b, c, d)):
    x.set_title(n, loc="left", weight="bold", fontsize=8)
for e in ("png", "pdf", "svg"):
    fig.savefig(sys.argv[1] + "." + e, dpi=300)
'''


def selftest(argv):
    out = Path(argv[0]).resolve() if argv else Path.cwd() / "AgentFigureGallery-Test"
    out.mkdir(parents=True, exist_ok=True)
    home = out / ("run-" + uuid.uuid4().hex[:6])
    env = dict(os.environ, AFG_HOME=str(home), PYTHONIOENCODING="utf-8", PYTHONUTF8="1", PYTHONDONTWRITEBYTECODE="1")
    state, failed, roots = {}, [], set()

    def run(*args, ok=True):
        r = subprocess.run([sys.executable, str(HERE / "afg.py"), *args], cwd=out, env=env, capture_output=True, encoding="utf-8", errors="replace", timeout=300)
        if ok != (r.returncode == 0):
            raise RuntimeError("%s 返回 %d：%s" % (args[0], r.returncode, (r.stderr or r.stdout).strip()[-400:]))
        return r.stdout

    def js(*args):
        return json.loads(run(*args, "--json"))

    def need(cond, text):
        if not cond:
            raise RuntimeError(text)

    def profile():
        return json.loads((home / "profile" / "taste_profile.json").read_text(encoding="utf-8"))

    def t_doctor():
        d = js("doctor")
        need(d["ok"] and d["candidate_total"] > 0, "自检未通过：%s" % d["checks"])
        state["types"] = d["plot_type_counts"]
        roots.add(d["root"])
        need(len(state["types"]) == 10, "图类型应为 10 种")
        need(d["candidate_total"] > 16000 if FULL else d["candidate_total"] == 284, "参考图数量不对：%d" % d["candidate_total"])
        return "%s，%d 条参考图，%d 种图" % ("完整图库" if FULL else "精选图库", d["candidate_total"], len(state["types"]))

    def t_previews():
        from PIL import Image
        with zipfile.ZipFile(KB) as z:
            items = json.loads(z.read("data/reference_candidate_index.json").decode("utf-8"))["candidates"]
            for c in items:
                with Image.open(io.BytesIO(z.read(c["preview_path_rel"]))) as im:
                    im.load()
        if not FULL:
            return "%d 张全部可以打开" % len(items)
        with zipfile.ZipFile(LIB / "core.zip") as z:
            full = json.loads(z.read("data/reference_candidate_index.json").decode("utf-8"))["candidates"]
        kinds = {}
        for c in full:
            if c["preview_path_rel"].startswith("assets/packs/full-public/"):
                kinds.setdefault(c["preview_path_rel"].split("/")[4], set()).add(c["preview_path_rel"])
        opened = 0
        for k, want in kinds.items():
            with zipfile.ZipFile(LIB / (k + ".zip")) as z:
                need(not want - {i.filename for i in z.infolist() if i.file_size > 0}, k + " 缺少图片")
                for rel in sorted(want)[::max(1, len(want) // 40)]:
                    with Image.open(io.BytesIO(z.read(rel))) as im:
                        im.load()
                    opened += 1
        return "索引中的 %d 张图都在包内，抽查 %d 张可以打开" % (len({c["stable_candidate_id"] for c in full}), opened + len(items))

    def t_query():
        for t in state["types"]:
            need(js("query", "--plot-type", t, "--task", "Nature figure")["top_candidates"], t + " 没有查到参考图")
        d = js("query", "--task", "Nature-style embedding map for cell atlas")
        need(d["resolved"]["plot_type"] == "embedding_plot", "任务识别成了 %s" % d["resolved"]["plot_type"])
        return "10 种图都能查到，任务描述识别正确"

    def t_gallery():
        run("gallery", "--plot-type", "embedding_plot", "--task", "cell atlas", "--limit", "12", "--session-id", "selftest", "--seed", "7")
        f = home / "outputs" / "reference_sessions" / "selftest" / "reference_session.json"
        state["ids"] = [c["session_candidate_id"] for c in json.loads(f.read_text(encoding="utf-8"))["candidates"]]
        need(len(state["ids"]) >= 4, "候选图太少")
        return "选出 %d 张候选图" % len(state["ids"])

    def t_sheet():
        from PIL import Image
        run("sheet", "--session", "selftest")
        with Image.open(home / "outputs" / "reference_sessions" / "selftest" / "candidates_1.png") as im:
            need(im.width >= 1600, "总览图尺寸不对")
            return "总览图 %d×%d" % im.size

    def t_prefer():
        i = state["ids"]
        run("prefer", "--session", "selftest", "--like", i[0], "--select", i[1], "--tags", "clean_palette", "zoom_detail")
        run("prefer", "--session", "selftest", "--reject", i[2], "--tags", "label_overlap")
        run("prefer", "--session", "selftest", "--like", "NOT-EXIST", ok=False)
        s = profile()["stats"]
        need(s.get("total_likes", 0) >= 1 and s.get("total_rejects", 0) >= 1, "偏好没有记录：%s" % s)
        return "喜欢、选中、拒绝和原因标签都已记录，无效编号会被拒绝"

    def t_bundle():
        run("bundle", "--session", "selftest", "--copy-scripts")
        d = home / "outputs" / "reference_sessions" / "selftest" / "export_bundle"
        b = json.loads((d / "reference_bundle.json").read_text(encoding="utf-8"))
        need(len(b["selected_references"]) == 1 and len(list((d / "previews").iterdir())) == 1, "参考包内容不对")
        need(b["learned_preferences"]["anti_patterns"], "参考包缺少避免事项")
        return "参考包含选中的图、预览和避免事项"

    def t_figure():
        from PIL import Image
        code = out / "nature_figure.py"
        code.write_text(FIGURE.lstrip(), encoding="utf-8")
        r = subprocess.run([sys.executable, str(code), str(out / "nature_figure")], capture_output=True, encoding="utf-8", errors="replace", env=env, timeout=300)
        need(r.returncode == 0, "绘图失败：" + r.stderr.strip()[-400:])
        with Image.open(out / "nature_figure.png") as im:
            need(abs(im.width - 183 / 25.4 * 300) < 5, "宽度不是 183 mm")
            size = "%d×%d" % im.size
        need((out / "nature_figure.pdf").read_bytes()[:5] == b"%PDF-", "PDF 无效")
        need("<svg" in (out / "nature_figure.svg").read_text(encoding="utf-8")[:2000], "SVG 无效")
        return "183 mm 双栏四联图，PNG %s（300 dpi）、PDF、SVG" % size

    def t_feedback():
        g = profile()["generation"]
        run("feedback", "--figure", "nature_figure.png", "--verdict", "approve", "--plot-type", "multi_panel_figure", "--code", "nature_figure.py", "--reason", "clear hierarchy")
        run("feedback", "--figure", "nature_figure.png", "--verdict", "revise", "--plot-type", "multi_panel_figure", "--reason", "SELFTEST never use rainbow colors")
        p = profile()
        need(p["generation"] == g + 2, "迭代次数没有增加")
        need(len(p["approved_anchors"]) == 1 and Path(p["approved_anchors"][0]["figure_path"]).exists(), "认可的图没有归档")
        return "认可的图已归档，修改意见已记住"

    def t_evolve():
        run("evolve")
        text = (home / "profile" / "LIVING_STYLE_GUIDE.md").read_text(encoding="utf-8")
        need("SELFTEST never use rainbow colors" in text, "风格指南里没有刚才的修改意见")
        return "个人风格指南已包含修改意见"

    def t_persist():
        for r in roots:
            shutil.rmtree(r)
        need(js("doctor")["evolution"]["approved_anchors"] == 1, "记忆丢失")
        run("bundle", "--session", "selftest")
        return "清空临时目录后，会话和记忆仍在"

    def t_web():
        import threading, urllib.request
        from http.server import ThreadingHTTPServer
        env2 = {k: os.environ.get(k) for k in ("AFG_HOME", "AFG_PROFILE_DIR", "AGENT_FIGURE_GALLERY_ROOT")}
        os.environ["AFG_HOME"] = str(home)
        try:
            _, root = prepare()
            from agentfiguregallery.server import make_handler
            srv = ThreadingHTTPServer(("127.0.0.1", 0), make_handler(root))
            threading.Thread(target=srv.serve_forever, daemon=True).start()
            try:
                opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
                url = "http://127.0.0.1:%d" % srv.server_port
                need(b"<html" in opener.open(url + "/", timeout=30).read().lower(), "图库页面打不开")
                need("selftest" in opener.open(url + "/api/sessions", timeout=30).read().decode("utf-8"), "图库读不到会话")
            finally:
                srv.shutdown()
                srv.server_close()
        finally:
            for k, v in env2.items():
                os.environ.pop(k, None) if v is None else os.environ.__setitem__(k, v)
        return "图库页面和接口正常"

    tests = [("程序与图库", t_doctor), ("参考图完整", t_previews), ("检索参考图", t_query), ("生成候选图", t_gallery), ("候选图总览", t_sheet),
             ("记录偏好", t_prefer), ("导出参考包", t_bundle), ("绘制 Nature 风格图", t_figure), ("反馈与归档", t_feedback),
             ("风格指南", t_evolve), ("记忆保留", t_persist), ("网页图库", t_web)]
    lines = []

    def say(text):
        lines.append(text)
        print(text, flush=True)

    for n, (name, fn) in enumerate(tests, 1):
        try:
            say("[通过] %2d/%d %s：%s" % (n, len(tests), name, fn()))
        except Exception as e:
            failed.append(name)
            say("[失败] %2d/%d %s：%s" % (n, len(tests), name, str(e).replace("\n", " ")[:600]))
    for k in roots:
        shutil.rmtree(k, ignore_errors=True)
    if not failed:
        shutil.rmtree(home, ignore_errors=True)
    say("AFG-SELFTEST-OK" if not failed else "AFG-SELFTEST-FAIL")
    (out / "result.txt").write_text("\n".join(lines) + "\n", encoding="utf-8")
    return 0 if not failed else 1


if __name__ == "__main__":
    for s in (sys.stdout, sys.stderr):
        if hasattr(s, "reconfigure"):
            s.reconfigure(encoding="utf-8", errors="replace")
    sys.exit(main(sys.argv[1:]))
'@).Replace("`r`n","`n")
}
# 8 → 3。先删除虚拟机，再清理本机。两步各自列出清单并要求确认码，虚拟机未删除时不继续。
function Invoke-FullUninstall {
    Write-Note '将先删除整台虚拟机及其文件，再清理本机 Claude。两步各需输入一次确认码。脚本文件和工作区保留。'
    if ((Get-Module -ListAvailable -Name Hyper-V) -and (Test-Path -LiteralPath 'D:\')) {
        Import-Module Hyper-V -ErrorAction Stop
        $vm=Get-ManagedVM -AllowPending -SkipMedia -Optional
        if ($vm -and $vm.State -ne 'Off') {
            Stop-ClaudeVM
            if ((Get-ManagedVM -AllowPending -SkipMedia).State -ne 'Off') { Write-Info '虚拟机未关机，已停止，没有删除任何内容。'; return }
        }
        Remove-ClaudeVM
        if ((Get-ManagedVM -AllowPending -SkipMedia -Optional) -or (Get-Item -LiteralPath 'HKLM:\SOFTWARE').GetValue('ClaudeSetup5.PendingVmRemoval')) {
            Write-Info '虚拟机尚未删除，已停止，本机 Claude 保持原样。'
            return
        }
    } else { Write-Info '本机未启用 Hyper-V 或没有 D 盘，跳过虚拟机。' }
    Invoke-DesktopUninstall -Deep
}
function Invoke-DesktopUninstall([switch]$Deep,[switch]$KeepVmLink) {
    $script:CleanDone=$false
    Write-Step '卸载与残留预检，仅操作当前 Windows 用户的 C 盘'
    Initialize-FileGuard
    $roots = @(Get-CleanRoots -Both)
    $pkg = Get-CleanPackage
    if ($pkg) { Write-Info "当前用户已注册 $($pkg.PackageFullName)" }
    else { Write-Info '当前用户未安装目标 MSIX。本次只检查本地残留，不会调用 Windows 卸载。' }
    if (Test-Path -LiteralPath (Join-Path $env:LOCALAPPDATA 'AnthropicClaude')) { Write-Note '检测到旧版 .exe 安装，不在本次范围内。请在 Windows“设置 → 应用”中卸载。' }
    $links=@()
    $leftovers=@()
    $guestSettings=$null
    if ($Deep) {
        Write-Note '深度模式会永久删除两种模式的应用数据，含预览中的未分类项、会话工作文件、密钥及只读缓存。请先备份。'
        Write-Info '保留工作区、脚本及配套文件、工具日志、导出备份、用户主目录 .claude、其他账户和 Hyper-V。'
        if (Test-ClaudeRunning) {
            if ((Read-Host '请先保存工作。1 关闭当前桌面的 Claude / 0 取消') -cne '1') { return }
            Stop-ClaudeDesktop
        }
        Assert-DesktopIdle
        $links=@(Get-CleanLinks | Where-Object { !$KeepVmLink -or $_.Path -notlike '*\Claude Desktop（虚拟机）.lnk' })
        foreach ($link in $links) { Write-Note "将移除工具快捷方式 $($link.Path)" }
        $leftovers=@(Get-ClaudeLeftovers)
        foreach ($x in $leftovers) { Write-Note "将清理$($x.Text)" }
        $guestSettings=Get-CleanGuestSettings
        if ($guestSettings) { Write-Note "将清理 $($guestSettings.Path) 的共享参数及加密共享密码。将尝试断开匹配的专用 Z: 映射，请先关闭共享文件。保留 Windows 凭据管理器中的密码。" }
    }
    $hasExtras = $links.Count -gt 0 -or $leftovers.Count -gt 0 -or $null -ne $guestSettings
    $plans = @{}
    $blocked = @{}
    $available=0
    $protected=0
    foreach ($dir in $roots) {
        try {
            $snap = Get-CleanSnapshot $dir -Deep:$Deep
            foreach ($item in $snap.Keep.GetEnumerator()) { Write-Note ("保留 {0}，原因 {1}" -f $item.Key,$item.Value) }
            if ($dir -ieq $PkgDataDir -and $pkg -and ($snap.Keep.Count -or $snap.Problems.Count)) {
                throw 'Windows 卸载可能连带清空包内保护项。请核对上方路径并先独立备份，未调用系统卸载。'
            }
            $protected += $snap.Keep.Count
            $plans[$dir] = $snap
            if ($snap.Entries.Count) { $available++; Write-CleanPlan $snap }
        } catch {
            if ($dir -ieq $PkgDataDir -and $pkg) { throw "包数据预检未通过，已停止。$($_.Exception.Message)" }
            $blocked[$dir]=$true
            Write-Note "无法安全核验，保留整个目录 $dir。$($_.Exception.Message)"
        }
    }
    if (!$pkg -and !$available -and !$hasExtras) {
        if ($blocked.Count -or @($plans.Values | Where-Object { $_.Problems.Count }).Count) { throw '没有可安全删除的项目，部分路径未通过检查。请核对上方原因。' }
        if ($protected) { Write-Note '仅剩保护项及其父目录。本次没有可清理内容，未作改动。' }
        else { Write-Ok '当前用户未安装目标 MSIX，指定范围内未发现残留。' }
        $script:CleanDone=$true
        return
    }
    if ($Deep) { $mode='DEEP' }
    else {
        Write-Note '先退出 Claude 并备份。清理会永久删除所选范围内的会话、附件、草稿、密钥、配置备份和工作盘。'
        if ($pkg) {
            Write-Info '1  仅卸载应用'
            Write-Note "卸载可能清空 $PkgDataDir 下两种模式的数据。2、3 也会卸载，存在其他模式时 2 会停止。"
        } else { Write-Info '1  仅卸载应用（当前未安装）' }
        Write-Info "2  清理当前模式 $ClaudeProfile"
        Write-Info '3  清理两种模式及共用残留'
        Write-Info '保留 D 盘、脚本、配套文件、用户主目录的 .claude、其他账户和 Hyper-V。'
        $mode = @{'1'='APP';'2'='CLEAN';'3'='ALLC'}[([string](Read-Host '选择编号，0 返回')).Trim()]
        if (!$mode -or (!$pkg -and $mode -ceq 'APP')) { Write-Info '未卸载或删除。'; return }
    }
    $selected = @()
    $scope = @()
    $left = 0
    $kept = 0
    if ($mode -ceq 'CLEAN' -and $pkg -and (Test-OtherPackageMode $plans[$PkgDataDir])) {
        Write-Note '包内也有另一模式。系统卸载无法保证仅删除当前模式，已取消。请备份并核实两种模式的用途。'
        return
    }
    if ($mode -cne 'APP') {
        foreach ($dir in @(Get-CleanRoots -Both:($Deep -or $mode -ceq 'ALLC'))) {
            if ($blocked.ContainsKey($dir)) { $left++; continue }
            $snap = $plans[$dir]
            if (!$snap) { throw '清理范围发生变化，请重新预检。' }
            if (!$pkg -and $dir -ieq $PkgDataDir -and $mode -ceq 'CLEAN' -and $snap.Entries.Count) {
                # 从预检清单收窄范围，绝不把预检时未获准的文件补入。
                $narrow = Get-CleanSnapshot $dir -CurrentOnly
                $authorized = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
                foreach ($path in $snap.Entries) { [void]$authorized.Add($path) }
                foreach ($path in $narrow.Entries) {
                    if (!$authorized.Contains($path) -or $snap.Ids[$path] -cne $narrow.Ids[$path]) { throw "预检后内容已改变 $path" }
                }
                foreach ($key in $narrow.Keep.Keys) {
                    if (!$snap.Keep.ContainsKey($key)) { Write-Note "本次保留 $key，$($narrow.Keep[$key])" }
                }
                $plans[$dir]=$narrow
                $snap=$narrow
            }
            $scope += $dir
            $kept += $snap.Keep.Count
            $left += $snap.Problems.Count
            if ($snap.Entries.Count) {
                $selected += $dir
                Write-Note ("将永久清理 {0} 中的 {1} 项，排除保护项" -f $dir,$snap.Entries.Count)
            }
        }
    }
    if (!$pkg -and !$selected.Count -and !$hasExtras) {
        if ($left) { throw '所选范围内有项目未通过安全检查，没有删除。' }
        Write-Info '所选范围内无可清理的残留，未作改动。'
        return
    }
    if ($pkg) { Write-Note "将为当前用户卸载 $($pkg.PackageFullName)，系统可一并移除包内全部数据。" }
    if (!(Confirm-NumberCode '已备份并确认永久卸载或清理所列内容')) { Write-Info '已取消，没有删除。'; return }
    $script:CleanDone=$true # 之后的失败会抛出错误，不会被当作完成。

    Assert-DesktopIdle
    foreach ($dir in $scope) {
        if (!$pkg -or $dir -ine $PkgDataDir) { [void](Confirm-CleanSnapshot $plans[$dir]) }
    }
    $again = Get-CleanPackage
    Assert-SameCleanPackage $pkg $again
    if ($again) {
        # 系统卸载的影响范围最终以 Windows 为准。包目录最后检查，尽量贴近系统卸载操作。
        $check = Confirm-CleanSnapshot $plans[$PkgDataDir]
        if ($check.Keep.Count -or $check.Problems.Count) { throw '发现新的包内保护项，取消卸载。' }
        Assert-DesktopIdle
        Assert-SameCleanPackage $again (Get-CleanPackage)
        Remove-AppxPackage -Package $again.PackageFullName -ErrorAction Stop
        if (Get-CleanPackage) { throw '仍有当前用户注册，停止手工清理。' }
        Write-Ok '当前用户的 MSIX 注册已移除。'
    }
    $script:Baseline=$null
    $script:SessionKey=$null
    $script:KeyScope=$null
    $script:InitialKey=$null
    if ($mode -ceq 'APP') {
        Write-Info 'APP 没有手动删除 AppData。以下仅列出仍存在的目录。'
        Show-ResidualStatus
        return
    }
    foreach ($dir in $selected) {
        Assert-DesktopIdle
        if (Get-CleanPackage) { throw '程序已重新安装，停止清理。' }
        try {
            $allowRemoved = [bool]($again -and $dir -ieq $PkgDataDir)
            $unchanged = Confirm-CleanSnapshot $plans[$dir] -AllowMissing:$allowRemoved
            if ($unchanged.Entries.Count) { Remove-CheckedPlan $unchanged }
        } catch { $left++; Write-Note "已停止该目录的清理 $dir。$($_.Exception.Message)" }
    }
    if ($hasExtras) {
        Assert-DesktopIdle
        if (Get-CleanPackage) { throw '应用重新注册，保留工具入口。' }
        $left += Remove-ClaudeLeftovers $leftovers
        $left += Remove-CleanExtras $links $guestSettings
    }
    Write-Step '复核本次所选的 C 盘范围'
    foreach ($dir in $scope) {
        try {
            Test-CleanResult $plans[$dir]
            if ($plans[$dir].Keep.Count) { Write-Note "仅余保留项及其必要父目录 $dir" }
            else { Write-Ok "已核实目录不存在 $dir" }
        } catch { $left++; Write-Note "复核未通过 $dir。$($_.Exception.Message)" }
    }
    if (Get-CleanPackage) { throw '复核发现程序再次注册。已停止，请检查安装程序或自动更新。' }
    if ($left) { throw '有项目未完成。请检查占用、权限、Z 盘映射或目录内容变化。请处理上方原因后重新运行 8，未强制解除权限或占用。' }
    if ($kept) { Write-Note "清单内的清理已完成，按规则保留 $kept 处内容及必要的父目录。" }
    else { Write-Ok '当前用户未注册目标 MSIX，本次所选的默认路径复核通过。' }
}


# ====================================================================== 7. 状态、快捷方式、菜单
function Show-Status {
    Write-Step 'Claude Desktop'
    Write-Info "本 Windows 实例，当前模式 $ClaudeProfile"
    Write-Info ("虚拟机平台：" + (Get-WindowsOptionalFeature -Online -FeatureName VirtualMachinePlatform).State)
    Write-Info ("HypervisorPresent：" + (Get-CimInstance Win32_ComputerSystem).HypervisorPresent)
    foreach ($n in @('vmcompute','hns','CoworkVMService')) {
        $sv = Get-Service -Name $n -ErrorAction SilentlyContinue
        if ($sv) { Write-Info ("{0}  {1}  {2}" -f $n,$sv.Status,$sv.StartType) } else { Write-Note "$n 未找到" }
    }
    $state = Get-DesktopRegistration
    $pkg = $state.Package
    if (!$state.Ready) { Write-Note $state.Text }
    if ($pkg) {
        $real = Get-PackageRealLocation $pkg
        Write-Ok "版本    ：$($pkg.Version)"
        if (Test-OnSystemDrive $real) { Write-Ok "程序位置：$real" }
        else { Write-Note "程序位置：$real（不在 C 盘，请核查旧安装）" }
        $redirect = Get-PkgDataRedirect
        if ($redirect) { Write-Note "程序包数据被 Windows 放到了：$redirect（请先核查旧安装）" }
        $def = $null
        try { $def = Get-AppxDefaultVolume } catch { }
        if ($def -and -not $def.IsSystemVolume) { Write-Note ("Windows「新的应用将保存到」是 {0}，建议改回 C 盘。" -f $def.PackageStorePath) }
        $fpAll = Get-ClaudeFootprint
        if (@($fpAll.Packages).Count -gt 1 -or @($fpAll.Provisioned).Count -gt 0) {
            Write-Info '整台电脑上的 Claude：'
            Show-ClaudeFootprint $fpAll
        }
    }
    if ($state.Ready) {
        if (Test-ClaudeRunning) { Write-Info '正在运行' } else { Write-Info '没有在运行' }
        Show-ServiceCheck
        Show-ActiveProfileStatus
    } else { Show-ResidualStatus }
    Show-ToolsStatus
}

function Show-ActiveProfileStatus {
    Write-Step '第三方推理配置'
    $cfg = $null
    try { $cfg = Get-3pConfig } catch { Write-Note "读取配置失败：$($_.Exception.Message)" }
    if ($cfg) {
        Write-Ok "配置文件：$($cfg.File)"
        Write-Ok ("Provider：{0}    网关：{1}    鉴权：{2}" -f $cfg.Provider, $cfg.BaseUrl, $cfg.AuthScheme)
    } else {
        Write-Info '没有找到（只用 Claude 账号登录时可以忽略）'
    }

    Write-Step 'Cowork 虚拟机'
    $items = @()
    $scanFailed = $false
    try { $items = @(Get-VmItems -Deep) }
    catch { $scanFailed=$true; Write-Note $_.Exception.Message }
    if (!$scanFailed -and $items.Count -eq 0) { Write-Info '还没有虚拟机（运行 4 开启 Cowork 后生成）' }
    foreach ($it in $items) { Write-Info ("[{0}] {1}，磁盘数 {2}" -f $it.Profile,$it.Path,$it.DiskCount) }
    if ($items.Count -gt 1) { Write-Note '检测到多个目录，请用 -Source 指明活动目录。' }
    if ($cfg) {
        try {
            $node = Find-ConfigNode ([IO.File]::ReadAllText($cfg.File) | ConvertFrom-Json)
            if ($node.PSObject.Properties['coworkVmDiskSizeGB']) { Write-Info ("coworkVmDiskSizeGB = {0}（配置值）" -f $node.coworkVmDiskSizeGB) }
            else { Write-Note '当前配置未显式设置 coworkVmDiskSizeGB。' }
        } catch { Write-Note '无法读取磁盘配置。' }
    }
}

function Show-ToolsStatus {
    Write-Step '磁盘空间与工具'
    $letters = @('C')
    if ($Guest) { Write-Info '虚拟机方案的共享项目目录为 Z:\Projects，请从来宾普通桌面打开。' }
    else { $letters += 'D'; Write-Info "虚拟机详情用 5 → 11。主机项目目录 $Workspace\Projects" }
    foreach ($l in ($letters | Sort-Object -Unique)) {
        try { Write-Info ("{0} 盘剩余：{1}" -f $l.ToUpperInvariant(), (Format-GB (Get-PSDrive -Name $l).Free)) } catch { }
    }
    $py = Find-Python
    if ($py) { Write-Ok ("Python {0}：{1}" -f $py.Version, $py.Exe) }
    elseif ($Guest) { Write-Info '尚未找到 Python 3.8+，首次运行菜单 3 的 1～4 项时自动安装。' }
    else { Write-Note '没有找到 Python 3.8+（本机测试中转时需要）' }
    if ((Test-Path -LiteralPath $SetupScript -PathType Leaf) -and (Get-FileHash -LiteralPath $SetupScript -Algorithm SHA256).Hash -eq $SetupSha256) {
        Write-Ok '菜单 2：同目录 setup-claude-desktop.ps1 与上传原件一致。'
    } else { Write-Info '菜单 2：将使用内嵌的 3.1.3 原件。' }
    if ((Test-Path -LiteralPath $TestScript -PathType Leaf) -and (Get-FileHash -LiteralPath $TestScript -Algorithm SHA256).Hash -eq $TestSha256) {
        Write-Ok '菜单 3：同目录 test_gateway.py 与上传原件一致。'
    } else { Write-Note '菜单 3 需要同目录上传原版 test_gateway.py 2.3，当前缺失或内容不一致。' }
}

# 主机 10。仅在首次发布 / 撤销时使用 PowerShell Direct。日常访问由当前桌面的 mstsc 完成。
function Set-GuestClaudeRemoteApp([guid]$VmId,[bool]$Remove,[string]$HostFont='',[bool]$UseGuestIme=$false,[string]$Launcher='') {
    $ErrorActionPreference='Stop'
    $who=[Security.Principal.WindowsIdentity]::GetCurrent()
    $machine=Get-CimInstance Win32_ComputerSystem
    $meta=Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Virtual Machine\Guest\Parameters'
    if (!$VmId -or $VmId -eq [guid]::Empty -or $machine.Model -ine 'Virtual Machine' -or $machine.PartOfDomain -or
        ($meta.VirtualMachineId -and ($meta.VirtualMachineId -as [guid]) -ne $VmId) -or
        $who.Name -notmatch ('^'+[regex]::Escape($env:COMPUTERNAME)+'\\[\p{L}\p{N}._ -]{1,20}\z') -or
        !([Security.Principal.WindowsPrincipal]::new($who).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator))) {
        throw '来宾身份、主机记录或绑定账户不符。'
    }
    $tag="CS5-RemoteApp-$VmId"
    $ruleName='ClaudeDesk-RemoteApp'
    $base='HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Terminal Server\TSAppAllowList'
    $key="$base\Applications\CS5Claude"
    $exe="C:\Program Files\$tag.exe"
    if ($env:ProgramFiles -ine 'C:\Program Files' -or ([IO.File]::GetAttributes($env:ProgramFiles) -band 1024)) { throw '来宾程序目录不符合预期。' }
    $old=if (Test-Path -LiteralPath $key) { Get-ItemProperty -LiteralPath $key }
    $rule=@(Get-NetFirewallRule -PolicyStore PersistentStore -ErrorAction Stop | Where-Object Name -eq $ruleName)
    # 用 1 → 5 重建后虚拟机 ID 会改变。旧发布确属本脚本时转到当前 ID，保留原画质等备份值。网卡已更换，防火墙规则重新建立。
    $stale=@(@([string]$old.CS5Owner)+@($rule | ForEach-Object { [string]$_.Description }) | Where-Object { $_ -and $_ -cne $tag } | Select-Object -Unique)
    if ($rule.Count -le 1 -and $stale.Count -eq 1 -and $stale[0] -cmatch '\ACS5-RemoteApp-[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}\z') {
        if ($old -and $old.CS5Owner -ceq $stale[0]) {
            $oldExe="C:\Program Files\$($stale[0]).exe"
            if ($old.Path -notin $oldExe,$exe -or $old.VPath -notin $oldExe,$exe) { throw '旧 RemoteApp 发布的路径已改变，未接管。' }
            if ([IO.File]::Exists($oldExe)) {
                if (([IO.File]::GetAttributes($oldExe) -band 1040) -or (Get-FileHash -LiteralPath $oldExe).Hash -ine $old.CS5Hash) { throw '旧 RemoteApp 启动器内容已改变，未接管。' }
                Get-Process -Name $stale[0] -ErrorAction SilentlyContinue | Stop-Process -Force -PassThru -ErrorAction SilentlyContinue | Wait-Process -Timeout 5 -ErrorAction SilentlyContinue
                if (![IO.File]::Exists($exe)) { [IO.File]::Copy($oldExe,$exe) }
            }
            foreach ($name in 'Path','VPath') { Set-ItemProperty -LiteralPath $key -Name $name -Value $exe -ErrorAction Stop }
            Set-ItemProperty -LiteralPath $key -Name CS5Owner -Value $tag -ErrorAction Stop
            [IO.File]::Delete($oldExe)
            $old=Get-ItemProperty -LiteralPath $key
        }
        if ($rule.Count -and $rule[0].Description -ceq $stale[0]) { $rule[0] | Remove-NetFirewallRule -ErrorAction Stop; $rule=@() }
        Write-Host '    已将原有 RemoteApp 发布转到重建后的虚拟机。'
    }
    if ($rule.Count -and ($rule.Count -ne 1 -or $rule[0].Description -cne $tag)) { throw '来宾防火墙规则重名，未接管。' }
    if ($old -and ($old.CS5Owner -cne $tag -or $old.Path -ine $exe -or $old.VPath -ine $exe -or
        $old.CommandLineSetting -ne 0 -or $old.RequiredCommandLine -ne '' -or (Get-ChildItem -LiteralPath $key))) {
        throw 'RemoteApp 别名已被其他程序使用或配置已改变。'
    }
    $exists=Test-Path -LiteralPath $exe
    if ($exists -and (!$old -or ([IO.File]::GetAttributes($exe) -band 1040) -or (Get-FileHash -LiteralPath $exe).Hash -ine $old.CS5Hash)) {
        throw '来宾启动器路径冲突或内容已改变，已保留原文件。'
    }
    $policyKey='HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\Terminal Services'
    $policy=if (Test-Path -LiteralPath $policyKey) { Get-ItemProperty -LiteralPath $policyKey }
    $quality=$policy.ImageQuality
    # 10 → 2 只改来宾清风的用户层。由 Claude 进程内的 TSF 组件显示候选窗，保留原输入路径。
    function Set-WindCandidate([bool]$Enable) {
        try {
            $root=(Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\WindInput' -Name InstallDir -ErrorAction SilentlyContinue).InstallDir
            if (!$root) {
                # 便携版可能没有安装记录，从当前账户正在运行的主程序定位。
                $found=@(Get-Process -Name wind_input -IncludeUserName -ErrorAction SilentlyContinue | Where-Object { $_.UserName -ieq $who.Name -and $_.Path } |
                    ForEach-Object { Split-Path $_.Path -Parent } | Sort-Object -Unique)
                if ($found.Count -gt 1) { throw '有多个清风目录在运行，请只保留一个版本。' }
                if (!$found.Count) { if ($Enable) { Write-Host '    未找到清风。请先在虚拟机中启动一次清风，再运行 10 → 2。' }; return }
                $root=[string]$found[0]
            }
            $root=$root.TrimEnd('\')
            if (![IO.File]::Exists("$root\wind_input.exe")) { return }
            $dir="$env:APPDATA\WindInput"
            $conf="$env:LOCALAPPDATA\WindInput\datadir.conf"
            if ([IO.File]::Exists("$root\portable_mode") -or [IO.File]::Exists("$root\wind_portable_mode")) { $dir="$root\userdata" }
            elseif ([IO.File]::Exists($conf)) { $dir=[IO.File]::ReadAllText($conf).Trim() }
            if ($dir -notmatch '^[a-z]:\\' -or $dir -match '(^|[\\/])\.\.([\\/]|$)' -or ![IO.Directory]::Exists($dir) -or
                ([IO.File]::GetAttributes($dir) -band 1024)) { throw '未确认清风用户目录。' }
            $file=Join-Path $dir 'compat.toml'
            $present=[IO.File]::Exists($file)
            if (!$Enable -and !$present) { return }
            if ($present -and ([IO.File]::GetAttributes($file) -band 1040)) { throw '清风配置路径异常。' }
            $utf8=[Text.UTF8Encoding]::new($false,$true)
            $before=if ($present) { $utf8.GetString([IO.File]::ReadAllBytes($file)) } else { '' }
            $nl=[Environment]::NewLine
            $mark="# $tag WindInput"
            if ($before -cmatch '# CS5-RemoteApp-[0-9a-f-]{36} WindInput') { $mark=$Matches[0] } # 重建前写入的规则仍按原标记识别。
            if (!$Enable -and !$before.Contains($mark)) { return }
            $block=@('[[apps]]','process = "Claude.exe"',"host_render = true $mark",'') -join $nl
            $field="host_render = true $mark field$nl"
            # 白名单只匹配进程级规则。已有 Claude 条目仅补一个字段，不改窗口条件或用户明确指定的渲染方式。
            $processLine='(?im)^[ \t]*process[ \t]*=[ \t]*["''][ \t]*Claude\.exe[ \t]*["'']'
            $rows=@([regex]::Matches($before,'(?ms)^[\uFEFF \t]*\[\[[ \t]*apps[ \t]*\]\].*?(?=^[ \t]*\[|\z)') |
                Where-Object { $_.Value -match $processLine -and $_.Value -notmatch '(?m)^[ \t]*(class|title)\s*=' })
            if ($rows.Count -gt 1) { throw '已有多条 Claude.exe 规则，请在清风的“应用兼容性”中核对宿主渲染模式。' }
            $row=$rows[0]
            $after=$before
            if ($Enable) {
                if (![IO.File]::Exists("$root\data\compat.toml") -or [IO.File]::ReadAllText("$root\data\compat.toml") -notmatch '(?m)^[ \t]*host_render[ \t]*=') {
                    throw '未确认清风版本支持宿主渲染，请在来宾更新清风。'
                }
                if ($row -and $row.Value -match '(?m)^[ \t]*(disabled\s*=\s*true|unset\s*=|host_drawn_candidates\s*=\s*true|host_render\s*=\s*false)') {
                    throw '保留已有 Claude.exe 规则，请在清风的“应用兼容性”中核对“宿主渲染模式”。'
                }
                if (!$row -or $row.Value -notmatch '(?m)^[ \t]*host_render\s*=\s*true\b') {
                    if ($before.Contains($mark)) { throw '本工具的清风规则已被编辑。' }
                    $after=if ($row) { $before.Insert($row.Index+[regex]::Match($row.Value,$processLine).Index,$field) }
                           elseif ($present) { $before+$nl+$block } else { $block }
                }
            } elseif ($before.Equals($block)) {
                $after=$null
            } elseif ($before.EndsWith($nl+$block,[StringComparison]::Ordinal)) {
                $after=$before.Substring(0,$before.Length-$nl.Length-$block.Length)
            } elseif ($row -and $row.Value -cmatch ('(?m)^'+[regex]::Escape($field))) {
                $after=$before.Remove($row.Index+$row.Value.IndexOf($field,[StringComparison]::Ordinal),$field.Length)
            } else { throw '清风规则已变化，请在应用兼容性中核对 Claude.exe。' }
            if ($null -eq $after -or !$before.Equals($after)) {
                $tmp=Join-Path $dir ([IO.Path]::GetRandomFileName())
                try {
                    if ($null -ne $after) { [IO.File]::WriteAllText($tmp,$after,$utf8) }
                    if (!$present) { [IO.File]::Move($tmp,$file) }
                    elseif (!$before.Equals($utf8.GetString([IO.File]::ReadAllBytes($file)))) { throw '清风配置在发布期间已变化。' }
                    elseif ($null -eq $after) { [IO.File]::Delete($file) }
                    else { [IO.File]::Replace($tmp,$file,[System.Management.Automation.Language.NullString]::Value) }
                } finally { if ([IO.File]::Exists($tmp)) { [IO.File]::Delete($tmp) } }
            }
            if ($Enable) { Write-Host '    已为来宾 Claude.exe 配置清风候选窗宿主渲染。' }
            else { Write-Host '    已撤销本工具添加的清风候选窗规则。' }
        } catch { Write-Warning "未调整清风候选窗。$($_.Exception.Message)"; return }

        # 清风不监听文件变更。仅向运行中的服务发 compat.reload，不从 PowerShell Direct 启动或终止进程。
        $pipe=$null
        try {
            $services=@(Get-Process -Name wind_input -IncludeUserName -ErrorAction SilentlyContinue)
            if (!$services.Count) { Write-Host '    未发现正在运行的清风后台，规则将在清风下次启动时读取。'; return }
            if ($services.Count -gt 1) { Write-Host '    清风在多个会话中运行。双击快捷方式时会统一到 RemoteApp 会话并读取新规则。'; return }
            if ($services.Count -ne 1 -or $services[0].UserName -ine $who.Name -or $services[0].Path -ine "$root\wind_input.exe") { throw '未确认清风实例。' }
            $pipe=[IO.Pipes.NamedPipeClientStream]::new('.','wind_input_ctrl','InOut','Asynchronous','Identification')
            $pipe.Connect(300)
            $msg=$utf8.GetBytes('{"version":1,"id":1,"method":"compat.reload","params":{}}')
            $packet=[byte[]](@(0,0,0,$msg.Length)+$msg)
            if (!$pipe.WriteAsync($packet,0,$packet.Length).Wait(500)) { throw '发送超时。' }
            # 4 字节大端帧长，限制回复长度和总等待时间。
            $buf=[byte[]]::new(512)
            $timer=[Diagnostics.Stopwatch]::StartNew()
            $end=4
            for ($n=0;$n -lt $end;) {
                $read=$pipe.ReadAsync($buf,$n,($end-$n))
                if (!$read.Wait([int][Math]::Max(0L,1000L-$timer.ElapsedMilliseconds)) -or !$read.Result) { throw '读取超时。' }
                $n+=$read.Result
                if ($n -eq 4) {
                    $end=4+[Net.IPAddress]::NetworkToHostOrder([BitConverter]::ToInt32($buf,0))
                    if ($end -le 4 -or $end -gt $buf.Length) { throw '回复长度异常。' }
                }
            }
            $reply=ConvertFrom-Json -InputObject $utf8.GetString($buf,4,($n-4))
            if ($reply.id -ne 1 -or $reply.error -or $reply.result.ok -ne $true) { throw '未确认重载。' }
            Write-Host '    来宾清风已重载应用兼容规则。请重新聚焦 Claude 输入框。'
        } catch { Write-Warning '未确认清风重载。请在虚拟机内用清风菜单的“重启服务”，再切回 Claude。' }
        finally { if ($pipe) { $pipe.Dispose() } }
    }
    if ($Remove) {
        # 只恢复本次发布改过且仍为无损的画质。先恢复，再删除保存原值的发布记录。
        if ($old -and $null -ne $old.CS5PreviousImageQuality) {
            $prior=$old.CS5PreviousImageQuality
            if ($prior -isnot [int] -or $prior -notin 0,2,3,4) { throw '原画质记录异常，已保留发布记录。' }
            if ($quality -is [int] -and $quality -eq 1) {
                if ($prior -eq 0) { Remove-ItemProperty -LiteralPath $policyKey -Name ImageQuality }
                else { Set-ItemProperty -LiteralPath $policyKey -Name ImageQuality -Value $prior }
            } else { Write-Warning '来宾画质策略已另行修改，保留当前设置。' }
        }
        if ($rule.Count) { $rule[0] | Remove-NetFirewallRule -ErrorAction Stop }
        if ($exists) {
            Get-Process -Name $tag -ErrorAction SilentlyContinue | Stop-Process -Force -PassThru -ErrorAction SilentlyContinue | Wait-Process -Timeout 5 -ErrorAction SilentlyContinue # 连接期间值守的启动器。
            [IO.File]::Delete($exe)
        }
        if ($old -and $old.CS5User -eq $who.User.Value) { Set-WindCandidate $false }
        if ($old) { Remove-Item -LiteralPath $key -ErrorAction Stop }
        return
    }

    $edition=(Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion').EditionID
    if ($edition -notmatch '^(Professional|Enterprise|Education)' -or
        ![IO.File]::Exists("$env:windir\System32\rdpinit.exe") -or ![IO.File]::Exists("$env:windir\System32\rdpshell.exe")) {
        throw '此来宾版本缺少 RemoteApp 组件，请用 10 → 3 选择增强会话。'
    }
    $allow=Get-ItemProperty -LiteralPath $base -ErrorAction SilentlyContinue
    if ($allow.fDisabledAllowList -eq 1 -or $policy.fAllowUnlistedRemotePrograms -eq 1) { throw '来宾已允许未列出的远程程序，无法按白名单发布。请先核对远程桌面策略。' }
    $rdp=Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server\WinStations\RDP-Tcp'
    $ts=Get-CimInstance -Namespace 'root\cimv2\TerminalServices' -ClassName Win32_TerminalServiceSetting
    $tcp=Get-CimInstance -Namespace 'root\cimv2\TerminalServices' -ClassName Win32_TSGeneralSetting -Filter "TerminalName='RDP-Tcp'"
    if ($ts.AllowTSConnections -ne 1 -or $policy.fDenyTSConnections -eq 1) { throw '来宾远程桌面未启用。请用 5 → 21 检查后断开连接，再运行 10 → 1。' }
    if ($rdp.PortNumber -ne 3389 -or $tcp.UserAuthenticationRequired -ne 1) { throw '需要来宾 RDP 使用 3389 端口并启用网络级别身份验证（NLA）。' }
    # 发布不依赖防火墙配置文件的开关状态。保留专用规则校验和主机到来宾的 TCP 3389 连通性检查。
    $nic=Get-NetIPAddress -IPAddress '192.168.247.2' -AddressFamily IPv4
    if ($nic.InterfaceAlias -match '[*?\[\]]') { throw '专用网卡名称包含通配符，未添加防火墙规则。' }
    if ($rule.Count) {
        $addr=$rule[0] | Get-NetFirewallAddressFilter
        $port=$rule[0] | Get-NetFirewallPortFilter
        $iface=$rule[0] | Get-NetFirewallInterfaceFilter
        $svc=$rule[0] | Get-NetFirewallServiceFilter
        if ($rule[0].Direction -ne 'Inbound' -or $rule[0].Action -ne 'Allow' -or [string]$rule[0].Enabled -ne 'True' -or
            ($addr.LocalAddress -join ',') -ne '192.168.247.2' -or ($addr.RemoteAddress -join ',') -ne '192.168.247.1' -or
            ($iface.InterfaceAlias -join ',') -ine $nic.InterfaceAlias -or $svc.Service -ine 'TermService' -or
            ($port.LocalPort -join ',') -ne '3389' -or $port.Protocol -notin 'TCP','6') { throw '已有 RemoteApp 规则范围发生变化，未覆盖。' }
    }

    # 只发布无参数的 Claude 启动器。走 Windows 的 MSIX 激活接口，不依赖带版本号的目录或 Explorer 桌面。
    $pkg=@(Get-AppxPackage -Name Claude | Where-Object PackageFamilyName -eq 'Claude_pzs8sxrjxfjjc')
    if ($pkg.Count -ne 1) { throw '当前来宾账户没有唯一的 Claude Desktop MSIX，请先完成 1 → 2。' }
    $apps=@((Get-AppxPackageManifest -Package $pkg[0].PackageFullName).Package.Applications.Application)
    $main=@($apps | Where-Object Id -eq 'Claude')
    if (!$main.Count) { $main=@($apps | Where-Object { $_.Executable -match '(^|\\)Claude\.exe$' }) }
    if (!$main.Count -and $apps.Count -eq 1) { $main=$apps }
    if ($main.Count -ne 1 -or $main[0].Id -notmatch '\A[a-z0-9.]{1,64}\z') { throw '无法确定 Claude 应用入口。' }
    $appId=$pkg[0].PackageFamilyName+'!'+$main[0].Id
    if ($old -and ($old.CS5AppId -cne $appId -or $old.CS5User -ne $who.User.Value -or !$exists)) { throw '发布记录已变更，请用 10 → 5 撤销旧发布后重建。' }
    $newExe=$newAlias=$newRule=$false
    try {
        # 上面已核实归属、哈希和账户。是否更新只看源码指纹，不比较版本号，
        # 否则其他来源的启动器只要版本号更高就会一直保留，修复无法生效。
        $launcherVersion=[version]$Launcher
        $source=@'
using System;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Security.Principal;
[assembly:System.Reflection.AssemblyVersion("__VERSION__")]
[ComImport, Guid("2E941141-7F97-4756-BA1D-9DECDE894A3D"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IAppActivation {
    [PreserveSig] int ActivateApplication([MarshalAs(UnmanagedType.LPWStr)] string id,
        [MarshalAs(UnmanagedType.LPWStr)] string args, uint options, out uint processId);
}
[ComImport, Guid("87955690-E627-11D2-8DDB-00105A2799B5"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface ILangBarMgr {
    // 前七项只用于占住接口表中的位置，不调用。
    [PreserveSig] int AdviseEventSink(IntPtr sink,IntPtr hwnd,uint flags,IntPtr cookie);
    [PreserveSig] int UnadviseEventSink(uint cookie);
    [PreserveSig] int GetThreadMarshalInterface(uint thread,uint type,IntPtr iid,IntPtr result);
    [PreserveSig] int GetThreadLangBarItemMgr(uint thread,IntPtr manager,IntPtr owner);
    [PreserveSig] int GetInputProcessorProfiles(uint thread,IntPtr profiles,IntPtr owner);
    [PreserveSig] int RestoreLastFocus(IntPtr thread,int previous);
    [PreserveSig] int SetModalInput(IntPtr sink,uint thread,uint flags);
    [PreserveSig] int ShowFloating(uint flags);
    [PreserveSig] int GetShowFloatingStatus(out uint flags);
}
[ComImport, Guid("618736E0-3C3D-11CF-810C-00AA00389B71"), InterfaceType(ComInterfaceType.InterfaceIsDual)]
interface IPageValue {
    // 即系统的 IAccessible，只调用 get_accValue。前四项用于占住接口表中的位置。
    [PreserveSig] int get_accParent([MarshalAs(UnmanagedType.IDispatch)] out object parent);
    [PreserveSig] int get_accChildCount(out int count);
    [PreserveSig] int get_accChild(object child,[MarshalAs(UnmanagedType.IDispatch)] out object item);
    [PreserveSig] int get_accName(object child,[MarshalAs(UnmanagedType.BStr)] out string name);
    [PreserveSig] int get_accValue(object child,[MarshalAs(UnmanagedType.BStr)] out string value);
}
public static class ClaudeRemoteApp {
    [DllImport("oleacc.dll")] static extern int AccessibleObjectFromWindow(IntPtr window,uint id,ref Guid iid,[MarshalAs(UnmanagedType.Interface)] out IPageValue page);
    [DllImport("ole32.dll")] static extern int CoCreateInstance(ref Guid cls, IntPtr outer, uint context,
        ref Guid iid, [MarshalAs(UnmanagedType.Interface)] out IAppActivation manager);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int MessageBox(IntPtr w,string text,string title,uint flags);
    [DllImport("kernel32.dll", ExactSpelling=true, CharSet=CharSet.Unicode)]
    static extern int GetApplicationUserModelId(IntPtr process,ref uint length,System.Text.StringBuilder id);
    [DllImport("user32.dll")] static extern bool IsIconic(IntPtr hwnd);
    [DllImport("user32.dll")] static extern bool ShowWindowAsync(IntPtr hwnd,int command);
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr hwnd);
    [DllImport("user32.dll")] static extern bool IsWindow(IntPtr hwnd);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr hwnd);
    [DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr hwnd,uint relation);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr hwnd,out uint pid);
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern IntPtr FindWindowEx(IntPtr parent,IntPtr after,string type,string title);
    [DllImport("advapi32.dll")] static extern bool OpenProcessToken(IntPtr process,uint access,out IntPtr token);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr handle);
    [DllImport("wtsapi32.dll",CharSet=CharSet.Unicode)] static extern bool WTSQuerySessionInformation(IntPtr server,int session,int info,out IntPtr data,out int bytes);
    [DllImport("wtsapi32.dll")] static extern void WTSFreeMemory(IntPtr data);
    static readonly int session=Process.GetCurrentProcess().SessionId;
    static string activation="",lastState="";
    static int windowPid;
    static IntPtr mainWindow;
    [StructLayout(LayoutKind.Sequential)] struct Rect { public int Left,Top,Right,Bottom; }
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr hwnd,out Rect rect);
    [DllImport("user32.dll")] static extern IntPtr GetDesktopWindow(); // 父窗口留空会连仅消息窗口一起查到。
    [DllImport("user32.dll")] static extern IntPtr SetParent(IntPtr hwnd,IntPtr parent);
    // 共享盘、剪贴板和输出目录：RemoteApp 会话没有 Explorer 的登录初始化，需要启动器补齐。
    [StructLayout(LayoutKind.Sequential,CharSet=CharSet.Unicode)] struct NetResource {
        public int Scope,Type,DisplayType,Usage;
        public string LocalName,RemoteName,Comment,Provider;
    }
    [StructLayout(LayoutKind.Sequential)] struct DataBlob { public int Size; public IntPtr Data; }
    [DllImport("mpr.dll",CharSet=CharSet.Unicode,ExactSpelling=true)] static extern int WNetAddConnection2W(ref NetResource resource,string password,string user,int flags);
    [DllImport("mpr.dll",CharSet=CharSet.Unicode,ExactSpelling=true)] static extern int WNetGetConnectionW(string local,System.Text.StringBuilder remote,ref int length);
    [DllImport("crypt32.dll",SetLastError=true,CharSet=CharSet.Unicode,ExactSpelling=true)] static extern bool CryptUnprotectData(ref DataBlob input,IntPtr description,IntPtr entropy,IntPtr reserved,IntPtr prompt,int flags,ref DataBlob output);
    [DllImport("shell32.dll",CharSet=CharSet.Unicode,ExactSpelling=true)] static extern int SHSetKnownFolderPath(ref Guid id,uint flags,IntPtr token,string path);
    [DllImport("user32.dll",CharSet=CharSet.Unicode,ExactSpelling=true)] static extern IntPtr SendMessageTimeoutW(IntPtr window,uint message,IntPtr wparam,string lparam,uint flags,uint timeout,out IntPtr result);
    [DllImport("user32.dll")] static extern bool OpenClipboard(IntPtr owner);
    [DllImport("user32.dll")] static extern bool EmptyClipboard();
    [DllImport("user32.dll")] static extern IntPtr SetClipboardData(uint format,IntPtr data);
    [DllImport("user32.dll")] static extern bool CloseClipboard();
    [DllImport("kernel32.dll")] static extern IntPtr GlobalAlloc(uint flags,UIntPtr size);
    [DllImport("kernel32.dll")] static extern IntPtr GlobalLock(IntPtr memory);
    [DllImport("kernel32.dll")] static extern bool GlobalUnlock(IntPtr memory);
    [DllImport("kernel32.dll")] static extern IntPtr GlobalFree(IntPtr memory);
    [DllImport("ole32.dll")] static extern int CoInitializeEx(IntPtr reserved,uint mode);
    [DllImport("user32.dll")] static extern uint GetClipboardSequenceNumber();
    [DllImport("user32.dll")] static extern IntPtr GetClipboardData(uint format);
    [DllImport("shell32.dll",CharSet=CharSet.Unicode,ExactSpelling=true)] static extern uint DragQueryFileW(IntPtr drop,uint index,System.Text.StringBuilder file,uint length);
    static readonly Guid DownloadsFolder=new Guid("374DE290-123F-4565-9164-39C4925E467B");
    static readonly object noteLock=new object();
    static bool reusedWindow,windStarted;
    [DllImport("user32.dll",ExactSpelling=true)] static extern bool SystemParametersInfoW(uint action,uint param,out int value,uint flags);
    [DllImport("user32.dll",ExactSpelling=true)] static extern bool SystemParametersInfoW(uint action,uint param,IntPtr value,uint flags);
    [DllImport("user32.dll")] static extern uint GetDpiForWindow(IntPtr window);
    static string fontState="";
    static bool requestLcd;
    static int ReadFont(uint action) {
        int n;
        return SystemParametersInfoW(action,0,out n,0) ? n : -1;
    }
    static string FontMode() {
        int enabled=ReadFont(0x004A); // SPI_GETFONTSMOOTHING
        if (enabled<=0) return enabled==0 ? "关闭" : "未知";
        int type=ReadFont(0x200A);
        return type==2 ? "ClearType" : (type==1 ? "标准" : "未知");
    }
    // 仅在本次远程会话设置。flags=0 不写入用户配置，也不向其他窗口广播。
    static void MatchHostFonts() {
        try {
            IntPtr data; int size;
            if (!WTSQuerySessionInformation(IntPtr.Zero,session,16,out data,out size)) return; // WTSClientProtocolType
            try { if (size<2 || Marshal.ReadInt16(data)!=2) return; }
            finally { WTSFreeMemory(data); }
            string before=FontMode();
            fontState="  字体平滑 "+before;
            using (var machine=Microsoft.Win32.RegistryKey.OpenBaseKey(Microsoft.Win32.RegistryHive.LocalMachine,Microsoft.Win32.RegistryView.Registry64)) {
                using (var policy=machine.OpenSubKey(@"SOFTWARE\Policies\Microsoft\Windows NT\Terminal Services"))
                    if (policy!=null && Convert.ToInt32(policy.GetValue("fNoFontSmoothing",0))!=0) { fontState+=" 策略限制"; return; }
                using (var key=machine.OpenSubKey(@"SOFTWARE\Microsoft\Windows NT\CurrentVersion\Terminal Server\TSAppAllowList\Applications\CS5Claude")) {
                    string[] settings=((string)key.GetValue("CS5HostFont","")).Split(' ');
                    int type,contrast,order;
                    if (settings.Length!=3 || !int.TryParse(settings[0],out type) || (type!=1 && type!=2) ||
                        !int.TryParse(settings[1],out contrast) || !int.TryParse(settings[2],out order)) { fontState+=" 无主机参数"; return; }
                    if (ReadFont(0x004A)==0) SystemParametersInfoW(0x004B,1,IntPtr.Zero,0);
                    if (ReadFont(0x200A)!=type) SystemParametersInfoW(0x200B,0,new IntPtr(type),0);
                    if (type==2 && FontMode()=="ClearType") {
                        if (contrast>=1000 && contrast<=2200 && contrast!=ReadFont(0x200C)) SystemParametersInfoW(0x200D,0,new IntPtr(contrast),0);
                        if ((order==0 || order==1) && order!=ReadFont(0x2012)) SystemParametersInfoW(0x2013,0,new IntPtr(order),0);
                        requestLcd=true;
                    }
                }
            }
            string after=FontMode();
            if (before!=after) fontState+=" 改为 "+after;
            if (requestLcd) {
                int layout=ReadFont(0x2012);
                fontState+=" 对比度 "+ReadFont(0x200C)+(layout==1 ? " RGB" : (layout==0 ? " BGR" : ""));
            }
        } catch { fontState="  字体同步未完成"; }
    }
    static void Status(string state) {
        lastState=state;
        try {
            Microsoft.Win32.Registry.SetValue(@"HKEY_CURRENT_USER\Software\ClaudeSetup5","RemoteAppLast",
                DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss")+"  S"+session+activation+"  "+state+fontState);
        } catch {} // 诊断失败不能中断启动。
    }
    static bool IsDesktop(Process app) {
        uint length=256;
        var id=new System.Text.StringBuilder((int)length);
        return GetApplicationUserModelId(app.Handle,ref length,id)==0 && id.ToString()=="__AUMID__";
    }
    // 关到托盘后，Claude 进程仍可能留有可见的小窗口。只认大小合理的顶层窗口，避免误判为主窗口已打开。
    static IntPtr MainWindow(int app) {
        IntPtr desktop=GetDesktopWindow(),w=IntPtr.Zero;
        for (int i=0;i<5000;i++) {
            w=FindWindowEx(desktop,w,null,null);
            if (w==IntPtr.Zero) break;
            uint pid;
            if (GetWindowThreadProcessId(w,out pid)==0 || pid!=app || !IsWindowVisible(w) || GetWindow(w,4)!=IntPtr.Zero) continue;
            if (IsIconic(w)) return w;
            Rect r;
            if (GetWindowRect(w,out r) && r.Right-r.Left>=200 && r.Bottom-r.Top>=200) return w;
        }
        return IntPtr.Zero;
    }
    static bool RestoreClaude(out bool running) {
        running=false;
        foreach (var app in Process.GetProcessesByName("Claude")) using(app) {
            try {
                if (app.SessionId!=session || !IsDesktop(app)) continue;
                running=true;
                IntPtr window=MainWindow(app.Id);
                if (window==IntPtr.Zero) continue;
                if (IsIconic(window)) ShowWindowAsync(window,9);
                SetForegroundWindow(window);
                // MSIX 也可能将启动请求转给已在后台运行的实例。
                bool reused=activation.Length==0;
                try { using (var self=Process.GetCurrentProcess()) reused=reused || app.StartTime<self.StartTime; }
                catch (InvalidOperationException) {} catch (System.ComponentModel.Win32Exception) {}
                windowPid=app.Id;
                mainWindow=window;
                reusedWindow=reused;
                Status((reused ? "复用当前会话窗口" : "已找到当前会话窗口")+
                    "  窗口PID "+app.Id+"  DPI "+GetDpiForWindow(window));
                return true;
            } catch (InvalidOperationException) {} catch (System.ComponentModel.Win32Exception) {}
        }
        return false;
    }
    static bool Disconnected(int other) {
        IntPtr data; int bytes;
        if (!WTSQuerySessionInformation(IntPtr.Zero,other,8,out data,out bytes)) return false; // WTSConnectState
        try { return bytes==4 && Marshal.ReadInt32(data)==4; } // WTSDisconnected
        finally { WTSFreeMemory(data); }
    }
    static bool IsOwner(Process app) {
        IntPtr token;
        if (!OpenProcessToken(app.Handle,8,out token)) return false;
        try { using (var owner=new WindowsIdentity(token)) return owner.User.Value=="__SID__"; }
        finally { CloseHandle(token); }
    }
    // 仅在激活后本会话仍无实例时检查。固定进程句柄，排除同名 CLI、其他账户和正在使用的会话。
    static bool IsOtherDesktop(Process app) {
        if (app.SessionId<=0 || app.SessionId==session || !IsDesktop(app)) return false;
        var module=app.MainModule;
        if (module==null || !System.Text.RegularExpressions.Regex.IsMatch(module.FileName,
            @"(?i)\AC:\\Program Files\\WindowsApps\\Claude_[0-9.]+_(x64|arm64|x86|neutral)__pzs8sxrjxfjjc\\(app\\)?claude\.exe\z")) return false;
        return IsOwner(app);
    }
    // 清风按账户共用一条管道，候选帧却放在服务所在会话的 Local\ 对象里，因此只保留本会话的服务。
    // mode 为 0 时只清理其他会话，1 时保证本会话已启动，2 时重启本会话的服务。返回 false 表示来宾没有使用清风。
    static bool WindService(int mode) {
        try {
            string exe=null;
            bool chosen=false,here=false,ended=false;
            using (var machine=Microsoft.Win32.RegistryKey.OpenBaseKey(Microsoft.Win32.RegistryHive.LocalMachine,Microsoft.Win32.RegistryView.Registry64)) {
                using (var key=machine.OpenSubKey(@"SOFTWARE\Microsoft\Windows NT\CurrentVersion\Terminal Server\TSAppAllowList\Applications\CS5Claude"))
                    if (key!=null) chosen=Convert.ToInt32(key.GetValue("CS5GuestIme",0))==1;
                using (var key=machine.OpenSubKey(@"SOFTWARE\WindInput")) {
                    string root=key==null ? null : key.GetValue("InstallDir") as string;
                    if (!String.IsNullOrEmpty(root)) exe=System.IO.Path.Combine(root,"wind_input.exe");
                }
            }
            foreach (var app in Process.GetProcessesByName("wind_input")) using (app) {
                bool other=app.SessionId!=session;
                try {
                    if (!IsOwner(app)) continue;
                    if (exe==null || !System.IO.File.Exists(exe)) exe=app.MainModule.FileName; // 便携版没有安装记录。
                    if (app.SessionId==session && mode<2) { here=true; continue; }
                    app.Kill();
                    app.WaitForExit(3000);
                    ended=true;
                    if (other) AddNote("清风已移到本会话");
                } catch (InvalidOperationException) {
                } catch (System.ComponentModel.Win32Exception) { if (other) AddNote("清风留在会话 "+app.SessionId+" 无法移动"); }
            }
            if (here) return true;
            if (mode==0 && !ended) return true; // 值守期间不代为启动，避免干扰清风自身的退出或升级。
            if (exe==null || !System.IO.File.Exists(exe) || (!ended && !chosen)) return false;
            // 由启动器拉起，避免服务成为 Claude 的子进程而落入 MSIX 的虚拟化目录。
            using (Process.Start(new ProcessStartInfo(exe) { UseShellExecute=false,CreateNoWindow=true })) {}
            windStarted=true;
            return true;
        } catch { return false; } // 输入法不可用也不阻塞 Claude。
    }
    // 清风画在 Claude 进程内的候选窗。owner 返回它挂靠的 Claude 窗口。
    static IntPtr HostWindow(out IntPtr owner) {
        var all=new System.Collections.Generic.List<IntPtr>();
        IntPtr w=IntPtr.Zero;
        for (int i=0;i<200;i++) {
            uint pid;
            w=FindWindowEx(IntPtr.Zero,w,"WindInputHostCandidateWnd",null);
            if (w==IntPtr.Zero) break;
            if (GetWindowThreadProcessId(w,out pid)!=0 && pid==windowPid) all.Add(w);
        }
        foreach (var item in all) {
            owner=GetWindow(item,4); // GW_OWNER。提示和状态窗挂靠在候选窗上，不算。
            if (!all.Contains(owner)) return item;
        }
        owner=IntPtr.Zero;
        return IntPtr.Zero;
    }
    static ILangBarMgr langBar;
    static bool langBarFailed;
    // 反复隐藏会与系统的重新显示互相拉锯而闪烁。改为把语言栏窗口移到仅消息窗口之下，之后系统再要求显示也不会出现在桌面上。
    // 不切换输入法，也不改清风自己的状态栏。refused 记录系统不允许移动的窗口，对它只能隐藏。
    static void HideLanguageBar(ref IntPtr refused) {
        IntPtr bar=FindWindowEx(GetDesktopWindow(),IntPtr.Zero,"CiceroUIWndFrame","TF_FloatingLangBar_WndTitle");
        if (bar==IntPtr.Zero) return;
        if (bar!=refused) {
            ShowWindowAsync(bar,0);
            SetParent(bar,new IntPtr(-3)); // HWND_MESSAGE
            if (FindWindowEx(GetDesktopWindow(),IntPtr.Zero,"CiceroUIWndFrame","TF_FloatingLangBar_WndTitle")!=bar) { AddNote("语言栏已移出桌面"); return; }
            refused=bar;
        }
        if (!IsWindowVisible(bar)) return;
        ShowWindowAsync(bar,0);
        SetLanguageBarHidden();
        AddNote("语言栏仅能隐藏");
    }
    static void SetLanguageBarHidden() {
        try {
            if (langBar==null && !langBarFailed)
                langBar=(ILangBarMgr)Activator.CreateInstance(Type.GetTypeFromCLSID(new Guid("EBB08C45-6C4A-4FDC-AE53-4EB8C4C7DB8E")));
            if (langBar!=null) langBar.ShowFloating(8); // TF_SFT_HIDDEN
        } catch { langBarFailed=true; langBar=null; }
    }
    // 窗口移走后只剩一次查找，开销很小。间隔短是为了在语言栏重建时尽快处理。
    static void WatchLanguageBar() {
        SetLanguageBarHidden();
        IntPtr refused=IntPtr.Zero;
        while (true) {
            try { HideLanguageBar(ref refused); } catch {}
            System.Threading.Thread.Sleep(30);
        }
    }
    static void AddNote(string text) {
        lock (noteLock) { if (fontState.IndexOf(text)<0) fontState+="  "+text; }
    }
    static void Note(string text) {
        AddNote(text);
        Status(lastState);
    }
    // HKCU\Software\ClaudeSetup5\ShareSecret 是 ConvertFrom-SecureString 生成的当前用户 DPAPI 密文。
    static string UnprotectSharePassword(string hex) {
        if (String.IsNullOrEmpty(hex) || (hex.Length&1)!=0) return null;
        DataBlob input=new DataBlob(),output=new DataBlob();
        byte[] raw=new byte[hex.Length/2];
        try {
            for (int i=0;i<raw.Length;i++) raw[i]=Convert.ToByte(hex.Substring(i*2,2),16);
            input.Size=raw.Length;
            input.Data=Marshal.AllocHGlobal(raw.Length);
            Marshal.Copy(raw,0,input.Data,raw.Length);
            if (!CryptUnprotectData(ref input,IntPtr.Zero,IntPtr.Zero,IntPtr.Zero,IntPtr.Zero,0,ref output)) return null;
            return Marshal.PtrToStringUni(output.Data,output.Size/2);
        } catch { return null; }
        finally {
            Array.Clear(raw,0,raw.Length);
            if (output.Data!=IntPtr.Zero) { for (int i=0;i<output.Size;i++) Marshal.WriteByte(output.Data,i,0); Marshal.FreeHGlobal(output.Data); }
            if (input.Data!=IntPtr.Zero) Marshal.FreeHGlobal(input.Data);
        }
    }
    static string SharedDrive() {
        var name=new System.Text.StringBuilder(600);
        int length=name.Capacity;
        return WNetGetConnectionW("Z:",name,ref length)==0 ? name.ToString() : null;
    }
    // 在本次会话内把 Z: 映射到主机共享。已在同一目标时不重复连接；Z: 已用于其他位置时不覆盖。
    static bool EnsureShare() {
        const string remote=@"\\192.168.247.1\ClaudeWork$";
        try {
            string current=SharedDrive();
            if (current!=null) return String.Equals(current,remote,StringComparison.OrdinalIgnoreCase);
            using (var key=Microsoft.Win32.Registry.CurrentUser.OpenSubKey(@"Software\ClaudeSetup5")) {
                if (key==null) return false;
                string host=key.GetValue("ShareHost") as string;
                string secret=key.GetValue("ShareSecret") as string;
                if (String.IsNullOrEmpty(host) || host.IndexOfAny(new char[]{'\\','/',':',' '})>=0) return false;
                string password=UnprotectSharePassword(secret);
                if (password==null) return false;
                var net=new NetResource();
                net.Type=1; net.LocalName="Z:"; net.RemoteName=remote;
                WNetAddConnection2W(ref net,password,host+@"\ClaudeFiles",0);
            }
            current=SharedDrive();
            return current!=null && String.Equals(current,remote,StringComparison.OrdinalIgnoreCase);
        } catch { return false; }
    }
    // 把“下载”已知文件夹指向共享区 Output（浏览器下载、另存为到下载的文件会落在这里）；Z 盘未连接时不改动用户目录。
    // 会话 outputs 里的生成文件不走“下载”，由 StartOutputSync 另行同步。
    static void PrepareOutput() {
        try {
            if (!System.IO.Directory.Exists(@"Z:\Output")) System.IO.Directory.CreateDirectory(@"Z:\Output");
            if (!System.IO.Directory.Exists(@"Z:\Input")) System.IO.Directory.CreateDirectory(@"Z:\Input");
            Guid folder=DownloadsFolder;
            int hr=SHSetKnownFolderPath(ref folder,0,IntPtr.Zero,@"Z:\Output");
            if (hr!=0) {
                using (var key=Microsoft.Win32.Registry.CurrentUser.CreateSubKey(@"Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders"))
                    key.SetValue("{374DE290-123F-4565-9164-39C4925E467B}",@"Z:\Output",Microsoft.Win32.RegistryValueKind.ExpandString);
                using (var key=Microsoft.Win32.Registry.CurrentUser.CreateSubKey(@"Software\Microsoft\Windows\CurrentVersion\Explorer\Shell Folders"))
                    key.SetValue("{374DE290-123F-4565-9164-39C4925E467B}",@"Z:\Output");
                IntPtr result;
                SendMessageTimeoutW(new IntPtr(0xffff),0x001A,IntPtr.Zero,"Shell Folders",2,1000,out result);
            }
        } catch {}
    }
    // RemoteApp 会话没有桌面外壳，rdpclip 不一定随会话启动；剪贴板重定向依赖它在当前会话内运行。
    static void EnsureClipboard() {
        try {
            foreach (var p in Process.GetProcessesByName("rdpclip")) using (p) { if (p.SessionId==session) return; }
            var start=new ProcessStartInfo(System.IO.Path.Combine(Environment.SystemDirectory,"rdpclip.exe")) { UseShellExecute=false };
            using (Process.Start(start)) {}
        } catch {}
    }
    // RDP 剪贴板传来的文件是虚格式，Chromium/Electron 读不到；改成共享区真实文件的 CF_HDROP。
    static bool SetFileDrop(string[] files) {
        if (files==null || files.Length==0) return false;
        IntPtr memory=IntPtr.Zero;
        try {
            using (var stream=new System.IO.MemoryStream()) {
                var writer=new System.IO.BinaryWriter(stream);
                writer.Write((uint)20); writer.Write(0); writer.Write(0); writer.Write(0); writer.Write(1); // DROPFILES: pFiles, x, y, fNC, fWide
                foreach (string file in files) {
                    writer.Write(System.Text.Encoding.Unicode.GetBytes(file)); writer.Write((ushort)0);
                }
                writer.Write((ushort)0);
                writer.Flush();
                byte[] data=stream.ToArray();
                memory=GlobalAlloc(0x0002,new UIntPtr((uint)data.Length));
                if (memory==IntPtr.Zero) return false;
                IntPtr target=GlobalLock(memory);
                if (target==IntPtr.Zero) { GlobalFree(memory); return false; }
                Marshal.Copy(data,0,target,data.Length);
                GlobalUnlock(memory);
                if (!OpenClipboard(IntPtr.Zero)) { GlobalFree(memory); return false; }
                bool ok=false;
                try { EmptyClipboard(); ok=SetClipboardData(15,memory)!=IntPtr.Zero; } // CF_HDROP
                finally { CloseClipboard(); if (!ok) GlobalFree(memory); }
                return ok;
            }
        } catch { return false; }
    }
    // 读本会话剪贴板里的 CF_HDROP（来宾中复制的真实文件路径）。
    static string[] DropFiles() {
        for (int attempt=0;attempt<3;attempt++) {
            if (!OpenClipboard(IntPtr.Zero)) { System.Threading.Thread.Sleep(60); continue; }
            try {
                IntPtr drop=GetClipboardData(15);
                if (drop==IntPtr.Zero) return new string[0];
                uint count=DragQueryFileW(drop,0xFFFFFFFFU,null,0);
                if (count==0 || count>1000) return new string[0];
                var list=new System.Collections.Generic.List<string>();
                for (uint i=0;i<count;i++) {
                    uint length=DragQueryFileW(drop,i,null,0);
                    if (length==0) continue;
                    var buffer=new System.Text.StringBuilder((int)length+1);
                    if (DragQueryFileW(drop,i,buffer,(uint)buffer.Capacity)>0) list.Add(buffer.ToString());
                }
                return list.ToArray();
            } catch { return new string[0]; }
            finally { CloseClipboard(); }
        }
        return new string[0];
    }
    // 来宾里复制了文件：共享区内的直接记相对路径，其余复制到 Input\ClipboardGuest 并写清单，由主机端转成真实的本机文件列表。
    static void GuestClipboard(uint seq) {
        string[] files=DropFiles();
        if (files==null || files.Length==0) return;
        string name=DateTime.Now.ToString("yyyyMMdd-HHmmss")+"-"+seq.ToString();
        string dir=System.IO.Path.Combine(@"Z:\Input\ClipboardGuest",name);
        string manifest=@"Z:\Input\.clipboard-guest";
        var rel=new System.Collections.Generic.List<string>();
        var staged=new System.Collections.Generic.List<string>();
        long size=0;
        foreach (string f in files) {
            if (String.IsNullOrEmpty(f)) continue;
            if (f.StartsWith(@"Z:\",StringComparison.OrdinalIgnoreCase)) {
                string r=f.Substring(3);
                if (r.Length==0 || r.IndexOf("..",StringComparison.Ordinal)>=0) continue;
                // 本机送进来的文件、之前转发过的副本和本程序的内部目录不再回传。
                if (r.StartsWith(@"Input\Clipboard\",StringComparison.OrdinalIgnoreCase) || r.StartsWith(@"Input\ClipboardGuest\",StringComparison.OrdinalIgnoreCase) ||
                    r.StartsWith(@"Input\.",StringComparison.OrdinalIgnoreCase)) continue;
                rel.Add(r);
                continue;
            }
            try {
                var info=new System.IO.FileInfo(f);
                if (!info.Exists) continue;
                size+=info.Length;
                if (size>2147483648L || rel.Count+staged.Count>=100) break;
                staged.Add(f);
            } catch {}
        }
        if (staged.Count>0) {
            try { System.IO.Directory.CreateDirectory(dir); } catch { staged.Clear(); }
            var used=new System.Collections.Generic.Dictionary<string,bool>(StringComparer.OrdinalIgnoreCase);
            foreach (string f in staged) {
                string leaf=System.IO.Path.GetFileName(f);
                string target=leaf; int n=2;
                while (used.ContainsKey(target)) target=System.IO.Path.GetFileNameWithoutExtension(leaf)+" ("+(n++)+")"+System.IO.Path.GetExtension(leaf);
                used[target]=true;
                try {
                    System.IO.File.Copy(f,System.IO.Path.Combine(dir,target),true);
                    rel.Add(@"Input\ClipboardGuest\"+name+@"\"+target);
                } catch {}
            }
        }
        if (rel.Count==0) return;
        try {
            System.IO.Directory.CreateDirectory(manifest);
            string tmp=System.IO.Path.Combine(manifest,".tmp-"+name);
            System.IO.File.WriteAllLines(tmp,rel.ToArray(),new System.Text.UTF8Encoding(false));
            System.IO.File.Move(tmp,System.IO.Path.Combine(manifest,name+".txt"));
        } catch {}
    }
    static string NewestClipboardRequest() {
        try {
            string folder=@"Z:\Input\.clipboard";
            if (!System.IO.Directory.Exists(folder)) return null;
            string best=null; long ticks=0;
            foreach (string file in System.IO.Directory.GetFiles(folder,"*.req")) {
                long t=System.IO.File.GetLastWriteTimeUtc(file).Ticks;
                if (best==null || t>ticks) { best=file; ticks=t; }
            }
            if (best==null) return null;
            string ticket=System.IO.File.ReadAllText(best).Trim();
            if (ticket.Length==0 || ticket.Length>64) return null;
            return System.IO.Path.GetFileNameWithoutExtension(best)+"|"+ticket;
        } catch { return null; }
    }
    // 按主机写好的清单把共享区里的真实文件设为来宾剪贴板 CF_HDROP。返回 false 时下次再试。
    static bool DeliverClipboardManifest(string txt) {
        var files=new System.Collections.Generic.List<string>();
        try {
            foreach (string line in System.IO.File.ReadAllLines(txt)) {
                string rel=line.Trim();
                if (rel.Length==0 || rel.IndexOf("..",StringComparison.Ordinal)>=0 || rel.IndexOf(':')>=0 || rel.StartsWith("\\",StringComparison.Ordinal)) continue;
                string path=rel[0]=='/' ? @"Z:\"+rel.Substring(1) : @"Z:\Input\"+rel; // 斜杠开头表示共享区内的原文件
                if (!System.IO.File.Exists(path)) return false; // 共享目录缓存可能稍晚更新，下次再试
                files.Add(path);
            }
        } catch { return false; }
        if (!SetFileDrop(files.ToArray())) return false;
        Note("剪贴板文件可用");
        return true;
    }
    static void WriteClipboardAck(string name,string ticket) {
        try {
            string folder=@"Z:\Input\.clipboard";
            string tmp=System.IO.Path.Combine(folder,".tmp-ack-"+name);
            System.IO.File.WriteAllText(tmp,ticket,new System.Text.UTF8Encoding(false));
            System.IO.File.Copy(tmp,System.IO.Path.Combine(folder,name+".ack"),true);
            System.IO.File.Delete(tmp);
        } catch {}
    }
    // 连接期间值守：Z 盘掉线时重试；只在主机切换到 Claude 窗口并写 .req 请求时才设置来宾剪贴板并写 .ack 回执，
    // 不因主机复制文件而改动，否则会经 RDP 回传并顶掉本机剪贴板；来宾里复制了文件则反向写清单，让主机端把真实文件放进本机剪贴板。
    static void StartShareWatcher(bool shared) {
        var thread=new System.Threading.Thread(delegate() {
            CoInitializeEx(IntPtr.Zero,2); // 后台线程恢复共享时要调用 Shell 接口。
            string lastRequest=NewestClipboardRequest(); // 启动前留下的旧请求不处理。
            uint clipSeq=GetClipboardSequenceNumber(),selfSeq=0;
            int idle=0;
            while (!Disconnected(session)) {
                try {
                    if (!shared && (++idle%24)==0) {
                        shared=EnsureShare();
                        if (shared) { AddNote("共享已连接"); PrepareOutput(); }
                    }
                    if (shared) {
                        string req=NewestClipboardRequest();
                        if (req!=null && req!=lastRequest) {
                            int bar=req.IndexOf('|');
                            string name=req.Substring(0,bar), ticket=req.Substring(bar+1);
                            string txt=System.IO.Path.Combine(@"Z:\Input\.clipboard",name+".txt");
                            if (DeliverClipboardManifest(txt)) {
                                lastRequest=req;
                                WriteClipboardAck(name,ticket);
                                selfSeq=GetClipboardSequenceNumber(); clipSeq=selfSeq;
                            }
                        }
                        uint seq=GetClipboardSequenceNumber();
                        if (seq!=clipSeq) {
                            clipSeq=seq;
                            if (seq!=selfSeq) GuestClipboard(seq);
                        }
                    }
                } catch {}
                System.Threading.Thread.Sleep(250);
            }
        });
        thread.IsBackground=true;
        thread.Start();
    }
    // Claude 生成的文件不在“下载”里。应用数据目录的 local-agent-mode-sessions 下，每个会话在 local_<uuid>.json 旁
    // 有一个工作目录（名称是 uuid 前 8 位或 local_<uuid>），其 outputs 子目录才是 Claude 的产出。3P 版在
    // %LOCALAPPDATA%\Claude-3p，标准版在 %APPDATA%\Claude，MSIX 还可能虚拟化到 Packages\Claude_pzs8sxrjxfjjc\LocalCache 下。
    static string[] OutputRoots() {
        var roots=new System.Collections.Generic.List<string>();
        string local=Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        string roaming=Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData);
        foreach (string name in new string[]{"Claude-3p","Claude"}) {
            string[] bases=new string[]{
                System.IO.Path.Combine(local,name),
                System.IO.Path.Combine(roaming,name),
                System.IO.Path.Combine(local,@"Packages\Claude_pzs8sxrjxfjjc\LocalCache\Local\"+name),
                System.IO.Path.Combine(local,@"Packages\Claude_pzs8sxrjxfjjc\LocalCache\Roaming\"+name)};
            foreach (string dir in bases) {
                string sessions=System.IO.Path.Combine(dir,"local-agent-mode-sessions");
                if (System.IO.Directory.Exists(sessions)) roots.Add(sessions);
            }
        }
        return roots.ToArray();
    }
    static bool SessionDirName(string name) {
        if (name.Length==8) {
            foreach (char c in name) if (!Uri.IsHexDigit(c)) return false;
            return true;
        }
        return name.Length==42 && name.StartsWith("local_",StringComparison.OrdinalIgnoreCase);
    }
    // 会话记录是与工作目录并排的 local_<uuid>.json；8 位前缀的工作目录找同目录下 local_<前缀>*.json，
    // local_<uuid> 的工作目录找同名 .json（少数版本把记录放在工作目录里）。上层目录常放着许多会话的记录，不能凭它认定会话。
    static string SessionRecord(string wd) {
        string name=System.IO.Path.GetFileName(wd);
        string parent=System.IO.Path.GetDirectoryName(wd);
        try {
            if (name.StartsWith("local_",StringComparison.OrdinalIgnoreCase)) {
                string exact=System.IO.Path.Combine(parent,name+".json");
                if (System.IO.File.Exists(exact)) return exact;
                foreach (string f in System.IO.Directory.GetFiles(wd,"local_*.json")) return f;
            } else if (parent!=null) {
                foreach (string f in System.IO.Directory.GetFiles(parent,"local_*.json"))
                    if (System.IO.Path.GetFileName(f).StartsWith("local_"+name,StringComparison.OrdinalIgnoreCase)) return f;
            }
        } catch {}
        return null;
    }
    static bool IsSessionDir(string wd) {
        if (SessionRecord(wd)!=null) return true;
        try {
            return System.IO.Directory.Exists(System.IO.Path.Combine(wd,"outputs")) ||
                System.IO.Directory.Exists(System.IO.Path.Combine(wd,"uploads")) ||
                System.IO.File.Exists(System.IO.Path.Combine(wd,"audit.jsonl"));
        } catch { return false; }
    }
    // 找出 local-agent-mode-sessions 下的会话工作目录；不进入工作目录内部，也不跟随重解析点。
    static void FindSessions(string dir,int depth,System.Collections.Generic.List<string> found) {
        if (depth>6) return;
        string[] subs;
        try { subs=System.IO.Directory.GetDirectories(dir); } catch { return; }
        foreach (string sub in subs) {
            string name=System.IO.Path.GetFileName(sub);
            if (SessionDirName(name) && IsSessionDir(sub)) {
                if (!found.Contains(sub)) found.Add(sub);
                continue;
            }
            if (name.StartsWith(".",StringComparison.Ordinal) || String.Equals(name,"node_modules",StringComparison.OrdinalIgnoreCase)) continue;
            try { if ((System.IO.File.GetAttributes(sub) & System.IO.FileAttributes.ReparsePoint)!=0) continue; } catch { continue; }
            FindSessions(sub,depth+1,found);
        }
    }
    static long OutputTreeTime(string dir) {
        long t=0;
        try {
            foreach (string f in System.IO.Directory.GetFiles(dir)) t=Math.Max(t,System.IO.File.GetLastWriteTimeUtc(f).Ticks);
            foreach (string d in System.IO.Directory.GetDirectories(dir)) {
                try { if ((System.IO.File.GetAttributes(d) & System.IO.FileAttributes.ReparsePoint)!=0) continue; } catch { continue; }
                t=Math.Max(t,OutputTreeTime(d));
            }
        } catch {}
        return t;
    }
    // 会话最近活动时间：会话记录、工作目录顶层的记录文件（audit.jsonl 等）和 outputs 里最新的修改时间。
    static long SessionTime(string wd) {
        long t=0;
        try {
            string record=SessionRecord(wd);
            if (record!=null) t=System.IO.File.GetLastWriteTimeUtc(record).Ticks;
        } catch {}
        try { foreach (string f in System.IO.Directory.GetFiles(wd)) t=Math.Max(t,System.IO.File.GetLastWriteTimeUtc(f).Ticks); } catch {}
        return Math.Max(t,OutputTreeTime(System.IO.Path.Combine(wd,"outputs")));
    }
    // 读不到正在查看的聊天时，当前聊天＝最近有活动的会话。每次只同步一个会话的 outputs。
    static string ChooseSession(System.Collections.Generic.List<string> sessions) {
        string best=null; long bestTime=-1;
        foreach (string wd in sessions) {
            long t=SessionTime(wd);
            if (t>bestTime) { bestTime=t; best=wd; }
        }
        return best;
    }
    const string SessionId="(?:local_)?[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}";
    // 正在查看的聊天：Claude 窗口的页面地址带有会话编号（…/cowork/local_<uuid>）。只读地址，不读聊天内容。
    static string pageNote="",logNote="",chatNote;
    static string ViewedChat(System.Collections.Generic.List<string> sessions) {
        int pages=0; string shown="";
        pageNote="没有找到窗口";
        IntPtr main=mainWindow,page=IntPtr.Zero;
        if (!IsWindow(main)) main=windowPid==0 ? IntPtr.Zero : MainWindow(windowPid); // 主窗口可能已重建
        if (main==IntPtr.Zero) return null;
        for (int i=0;i<20;i++) {
            page=FindWindowEx(main,page,"Chrome_RenderWidgetHostHWND",null);
            if (page==IntPtr.Zero) break;
            pages++;
            IPageValue item=null;
            try {
                Guid iid=typeof(IPageValue).GUID;
                string url;
                if (AccessibleObjectFromWindow(page,0xFFFFFFFC,ref iid,out item)!=0 || item==null) continue; // OBJID_CLIENT
                if (item.get_accValue(0,out url)!=0 || String.IsNullOrEmpty(url)) continue;
                // 诊断只留地址的形状：去掉参数，编号换成占位文字。
                string shape=System.Text.RegularExpressions.Regex.Replace(System.Text.RegularExpressions.Regex.Replace(url,@"[?#].*\z","",System.Text.RegularExpressions.RegexOptions.Singleline),"[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}","编号");
                shown+="  "+(shape.Length>80 ? shape.Substring(0,80) : shape);
                foreach (System.Text.RegularExpressions.Match m in System.Text.RegularExpressions.Regex.Matches(url,SessionId)) {
                    string found=FindChat(sessions,m.Value);
                    if (found!=null) { pageNote="已识别"+shown; return found; }
                }
            } catch {
            } finally { if (item!=null) Marshal.ReleaseComObject(item); }
        }
        pageNote="页面 "+pages+(shown.Length==0 ? "  读不到地址" : "  地址中没有匹配的聊天"+shown);
        return null;
    }
    // 备用：Claude 的 main.log 会记录切换到的会话。只认值守期间新出现的切换，返回最后一次的会话编号。
    static string logChat;
    static long logTime;
    static bool logRead;
    static void ReadLoggedChat(string[] roots) {
        string file=null; DateTime newest=DateTime.MinValue;
        foreach (string root in roots) {
            string log=System.IO.Path.Combine(System.IO.Path.GetDirectoryName(root),@"logs\main.log");
            if (!System.IO.File.Exists(log) || System.IO.File.GetLastWriteTimeUtc(log)<=newest) continue;
            newest=System.IO.File.GetLastWriteTimeUtc(log); file=log;
        }
        logNote="  无日志";
        if (file==null) return;
        string text;
        using (var stream=new System.IO.FileStream(file,System.IO.FileMode.Open,System.IO.FileAccess.Read,System.IO.FileShare.ReadWrite | System.IO.FileShare.Delete)) {
            if (stream.Length>262144) stream.Seek(-262144,System.IO.SeekOrigin.End);
            using (var reader=new System.IO.StreamReader(stream,System.Text.Encoding.UTF8)) text=reader.ReadToEnd();
        }
        string last=null;
        foreach (System.Text.RegularExpressions.Match m in System.Text.RegularExpressions.Regex.Matches(text,@"(?:setFocusedSession|LocalAgentModeSessions\.getSupportedCommands): sessionId=("+SessionId+")"))
            last=m.Groups[1].Value;
        logNote=last==null ? "  日志无切换记录" : "  日志有切换记录";
        if (last!=null && last!=logChat) { logChat=last; logTime=logRead ? DateTime.UtcNow.Ticks : 0; }
        logRead=true;
    }
    static string FindChat(System.Collections.Generic.List<string> sessions,string id) {
        if (id==null) return null;
        if (!id.StartsWith("local_",StringComparison.OrdinalIgnoreCase)) id="local_"+id;
        var same=new System.Collections.Generic.List<string>();
        foreach (string wd in sessions) {
            string name=System.IO.Path.GetFileName(wd);
            if (String.Equals(name,id,StringComparison.OrdinalIgnoreCase) ||
                (name.Length==8 && id.StartsWith("local_"+name,StringComparison.OrdinalIgnoreCase))) same.Add(wd);
        }
        return ChooseSession(same);
    }
    class OutputCopy { public string Dest; public long Length; public long Ticks; public long RetryAt; public int Fails; }
    class OutputEntry { public long Length; public long Ticks; }
    static readonly System.Collections.Generic.Dictionary<string,OutputCopy> outputCopies=
        new System.Collections.Generic.Dictionary<string,OutputCopy>(StringComparer.OrdinalIgnoreCase);
    // 已同步到共享区 Output 的文件（键是相对 Output 的路径），连同源文件当时的大小和修改时间，切换聊天时用来清理旧文件。
    static readonly System.Collections.Generic.Dictionary<string,OutputEntry> outputEntries=
        new System.Collections.Generic.Dictionary<string,OutputEntry>(StringComparer.OrdinalIgnoreCase);
    // 之前聊天留下、还没移除成功的文件和文件夹，值守期间持续重试。
    static readonly System.Collections.Generic.Dictionary<string,OutputEntry> oldEntries=
        new System.Collections.Generic.Dictionary<string,OutputEntry>(StringComparer.OrdinalIgnoreCase);
    static readonly System.Collections.Generic.List<string> oldDirs=new System.Collections.Generic.List<string>();
    static string stateSession;
    static bool stateLoaded,stateDirty,outputNoted;
    static void LoadOutputState() {
        stateLoaded=true;
        outputEntries.Clear(); stateSession=null;
        try {
            string file=@"Z:\Input\.output-sync\state.txt";
            if (!System.IO.File.Exists(file)) return;
            foreach (string line in System.IO.File.ReadAllLines(file)) {
                if (line.StartsWith("session|",StringComparison.Ordinal)) { stateSession=line.Substring(8); continue; }
                if (line.StartsWith("dir|",StringComparison.Ordinal)) { if (line.Length>4) oldDirs.Add(line.Substring(4)); continue; }
                string[] parts=line.Split('\t');
                long length,ticks;
                if (parts.Length!=3 || parts[0].Length==0 || !long.TryParse(parts[1],out length) || !long.TryParse(parts[2],out ticks)) continue;
                var entry=new OutputEntry(); entry.Length=length; entry.Ticks=ticks;
                outputEntries[parts[0]]=entry;
            }
        } catch {}
    }
    static void SaveOutputState() {
        try {
            string dir=@"Z:\Input\.output-sync";
            System.IO.Directory.CreateDirectory(dir);
            var lines=new System.Collections.Generic.List<string>();
            lines.Add("session|"+(stateSession==null ? "" : stateSession));
            foreach (var pair in outputEntries) lines.Add(pair.Key+"\t"+pair.Value.Length.ToString()+"\t"+pair.Value.Ticks.ToString());
            foreach (var pair in oldEntries) if (!outputEntries.ContainsKey(pair.Key)) lines.Add(pair.Key+"\t"+pair.Value.Length.ToString()+"\t"+pair.Value.Ticks.ToString());
            foreach (string old in oldDirs) lines.Add("dir|"+old);
            string tmp=System.IO.Path.Combine(dir,".tmp-state");
            System.IO.File.WriteAllLines(tmp,lines.ToArray(),new System.Text.UTF8Encoding(false));
            System.IO.File.Copy(tmp,System.IO.Path.Combine(dir,"state.txt"),true);
            System.IO.File.Delete(tmp);
        } catch {}
        stateDirty=false;
    }
    static bool UsesDir(System.Collections.Generic.Dictionary<string,OutputEntry> entries,string dir) {
        foreach (string key in entries.Keys) if (key.StartsWith(dir+"\\",StringComparison.OrdinalIgnoreCase)) return true;
        return false;
    }
    // 移除之前聊天同步过来的文件和文件夹。被占用而删不掉的留到下次再试；含有用户自己的文件时，文件夹保留。
    static void CleanOldOutput() {
        foreach (var pair in new System.Collections.Generic.List<System.Collections.Generic.KeyValuePair<string,OutputEntry>>(oldEntries)) {
            try {
                string dest=System.IO.Path.Combine(@"Z:\Output",pair.Key);
                if (!outputEntries.ContainsKey(pair.Key) && System.IO.File.Exists(dest)) {
                    var info=new System.IO.FileInfo(dest);
                    if (info.Length==pair.Value.Length && info.LastWriteTimeUtc.Ticks==pair.Value.Ticks) {
                        if (info.IsReadOnly) info.IsReadOnly=false;
                        info.Delete();
                    }
                }
                oldEntries.Remove(pair.Key);
                stateDirty=true;
            } catch {}
        }
        var dirs=new System.Collections.Generic.List<string>(oldDirs);
        dirs.Sort(delegate(string a,string b) { return b.Length.CompareTo(a.Length); }); // 先删里层
        foreach (string dir in dirs) {
            try {
                if (UsesDir(oldEntries,dir)) continue;
                string full=System.IO.Path.Combine(@"Z:\Output",dir);
                if (!UsesDir(outputEntries,dir) && System.IO.Directory.Exists(full)) {
                    string[] left=System.IO.Directory.GetFileSystemEntries(full);
                    bool own=false; // 除 Windows 自动生成的文件和未完成的临时文件外，还有别的内容
                    foreach (string f in left) {
                        string name=System.IO.Path.GetFileName(f);
                        if (!String.Equals(name,"desktop.ini",StringComparison.OrdinalIgnoreCase) && !String.Equals(name,"Thumbs.db",StringComparison.OrdinalIgnoreCase) &&
                            !name.EndsWith(".cs5tmp",StringComparison.OrdinalIgnoreCase)) own=true;
                    }
                    if (own) continue;
                    foreach (string f in left) { System.IO.File.SetAttributes(f,System.IO.FileAttributes.Normal); System.IO.File.Delete(f); }
                    new System.IO.DirectoryInfo(full).Attributes=System.IO.FileAttributes.Normal; // 只读文件夹无法直接删除
                    System.IO.Directory.Delete(full,false);
                }
                oldDirs.Remove(dir);
                stateDirty=true;
            } catch {}
        }
    }
    // 当前聊天换到别的会话时，移除上一个会话自动同步过去且仍与同步时一致的文件；用户自己放进 Output 或改过的文件不动。
    // 该聊天生成的文件夹一并移除。正被其他程序打开的，由 CleanOldOutput 每 5 秒重试。
    static void SelectSession(string wd) {
        if (String.Equals(stateSession,wd,StringComparison.OrdinalIgnoreCase)) return;
        foreach (var pair in outputEntries) {
            oldEntries[pair.Key]=pair.Value;
            for (string dir=System.IO.Path.GetDirectoryName(pair.Key);!String.IsNullOrEmpty(dir);dir=System.IO.Path.GetDirectoryName(dir))
                if (!oldDirs.Contains(dir)) oldDirs.Add(dir);
        }
        outputEntries.Clear();
        CleanOldOutput();
        outputCopies.Clear();
        stateSession=wd;
        SaveOutputState();
        AddNote("输出已跟随当前聊天"); Status(lastState);
    }
    // 共享区已有同名文件且大小相同时视为上次已同步；大小不同视为同名冲突，改名为“名称 (2).扩展名”，不覆盖已有文件。
    static string OutputDestination(string rel,long length) {
        string dest=System.IO.Path.Combine(@"Z:\Output",rel);
        try {
            if (!System.IO.File.Exists(dest)) return dest;
            if (new System.IO.FileInfo(dest).Length==length) return dest;
            string folder=System.IO.Path.GetDirectoryName(dest);
            string stem=System.IO.Path.GetFileNameWithoutExtension(dest);
            string ext=System.IO.Path.GetExtension(dest);
            for (int n=2;n<1000;n++) {
                string candidate=System.IO.Path.Combine(folder,stem+" ("+n+")"+ext);
                if (!System.IO.File.Exists(candidate)) return candidate;
                if (new System.IO.FileInfo(candidate).Length==length) return candidate;
            }
        } catch {}
        return null;
    }
    // 先写同目录临时文件，核对大小后再覆盖目的文件，避免共享区里出现复制到一半的文件。
    static bool CopyOutput(string src,string dest,long length) {
        string tmp=dest+".cs5tmp";
        try {
            string folder=System.IO.Path.GetDirectoryName(dest);
            if (!System.IO.Directory.Exists(folder)) System.IO.Directory.CreateDirectory(folder);
            System.IO.File.Copy(src,tmp,true);
            if (new System.IO.FileInfo(tmp).Length!=length) { System.IO.File.Delete(tmp); return false; } // 源文件正在写入，下次再试。
            System.IO.File.Copy(tmp,dest,true);
            System.IO.File.Delete(tmp);
            return true;
        } catch {
            try { if (System.IO.File.Exists(tmp)) System.IO.File.Delete(tmp); } catch {}
            return false;
        }
    }
    static void SyncOutputFile(string root,string src) {
        try {
            var info=new System.IO.FileInfo(src);
            OutputCopy state;
            if (!outputCopies.TryGetValue(src,out state)) {
                state=new OutputCopy();
                state.Length=-1; state.Ticks=-1;
                state.Dest=OutputDestination(src.Substring(root.Length).TrimStart('\\'),info.Length);
                if (state.Dest==null) return;
                outputCopies[src]=state;
            }
            long now=DateTime.UtcNow.Ticks;
            if (now<state.RetryAt) return;
            if (state.Length==info.Length && state.Ticks==info.LastWriteTimeUtc.Ticks) return;
            if (CopyOutput(src,state.Dest,info.Length)) {
                state.Length=info.Length; state.Ticks=info.LastWriteTimeUtc.Ticks; state.Fails=0;
                var entry=new OutputEntry(); entry.Length=info.Length; entry.Ticks=info.LastWriteTimeUtc.Ticks;
                outputEntries[state.Dest.Substring(@"Z:\Output".Length).TrimStart('\\')]=entry;
                stateDirty=true;
                if (!outputNoted) { outputNoted=true; AddNote("生成文件已同步"); Status(lastState); }
            } else {
                // 失败（目的文件被占用、路径过长等）后逐步延长重试间隔，最多约 40 秒一次。
                if (state.Fails<10) state.Fails++;
                state.RetryAt=now+40000000L*state.Fails;
            }
        } catch {}
    }
    static void SyncOutputDir(string root,string dir) {
        string[] files;
        try { files=System.IO.Directory.GetFiles(dir); } catch { return; }
        foreach (string src in files) SyncOutputFile(root,src);
        string[] subs;
        try { subs=System.IO.Directory.GetDirectories(dir); } catch { return; }
        foreach (string sub in subs) {
            string name=System.IO.Path.GetFileName(sub);
            if (String.Equals(name,"node_modules",StringComparison.OrdinalIgnoreCase) || String.Equals(name,"__pycache__",StringComparison.OrdinalIgnoreCase) ||
                String.Equals(name,".git",StringComparison.OrdinalIgnoreCase)) continue;
            try { if ((System.IO.File.GetAttributes(sub) & System.IO.FileAttributes.ReparsePoint)!=0) continue; } catch { continue; }
            SyncOutputDir(root,sub);
        }
    }
    // 连接期间值守：每 5 秒重新找会话，每秒核对正在查看的聊天，并把当前聊天 outputs 里的新文件和改动同步到共享区 Output。
    // 换到别的聊天时，把上一个聊天自动同步过去的文件清掉（只清未被改动的）。Z 盘未连接时自动跳过。
    static void StartOutputSync() {
        var thread=new System.Threading.Thread(delegate() {
            var sessions=new System.Collections.Generic.List<string>();
            string current=null;
            bool seen=false; // 已能从窗口识别聊天。此后停在新聊天或设置页时保持原来的聊天，不再按活动时间猜测。
            int round=0;
            while (!Disconnected(session)) {
                try {
                    if (!stateLoaded && System.IO.Directory.Exists(@"Z:\Input")) LoadOutputState();
                    if ((round++%5)==0) {
                        sessions.Clear();
                        string[] roots=OutputRoots();
                        foreach (string root in roots) FindSessions(root,0,sessions);
                        if (!seen) {
                            current=ChooseSession(sessions);
                            try { ReadLoggedChat(roots); } catch {}
                            string logged=FindChat(sessions,logChat);
                            if (logged!=null && logTime>SessionTime(current)) { current=logged; AddNote("按日志识别聊天"); Status(lastState); }
                        }
                    }
                    string viewed=ViewedChat(sessions);
                    string note=pageNote+"  会话 "+sessions.Count+logNote;
                    if (note!=chatNote) {
                        chatNote=note;
                        try { Microsoft.Win32.Registry.SetValue(@"HKEY_CURRENT_USER\Software\ClaudeSetup5","ChatPage",DateTime.Now.ToString("HH:mm:ss")+"  "+note); } catch {}
                    }
                    if (viewed!=null) {
                        current=viewed;
                        if (!seen) { seen=true; AddNote("按窗口识别聊天"); Status(lastState); }
                    }
                    if (stateLoaded && current!=null && System.IO.Directory.Exists(@"Z:\Output")) {
                        SelectSession(current);
                        if ((round%5)==0 && oldEntries.Count+oldDirs.Count>0) {
                            CleanOldOutput();
                            if (stateDirty) SaveOutputState();
                        }
                        string outputs=System.IO.Path.Combine(current,"outputs");
                        if (System.IO.Directory.Exists(outputs)) {
                            SyncOutputDir(outputs,outputs);
                            if (stateDirty) SaveOutputState();
                        }
                    }
                } catch {}
                System.Threading.Thread.Sleep(1000);
            }
        });
        thread.IsBackground=true;
        thread.Start();
    }
    // 清风只在激活时建一次候选窗，之后反复隐藏和显示，并挂靠在当时的 Claude 主窗口上。主窗口重建时候选窗一并销毁，
    // 清风对普通窗口不会补建，服务端却仍把候选画给它，表现为能打字但没有候选框，完全退出 Claude 才恢复。
    // 重启清风服务会让它在 Claude 内重新建窗，不影响 Claude 本身。复用旧窗口时先重建一次，连接期间再持续检查。
    static void WatchInput() {
        IntPtr owner,old=HostWindow(out owner);
        if (!WindService(reusedWindow && !windStarted ? 2 : 1)) return; // 本次已新启动过服务时不必再重启。
        if (reusedWindow) {
            var watch=Stopwatch.StartNew();
            IntPtr now=IntPtr.Zero;
            while (watch.ElapsedMilliseconds<20000 && !Disconnected(session)) {
                System.Threading.Thread.Sleep(250);
                now=HostWindow(out owner);
                if (now!=IntPtr.Zero && now!=old) break;
                now=IntPtr.Zero;
            }
            // 原来没有候选窗时，可能只是当前没有切换到清风，稍后切换会自动创建。
            Note(now!=IntPtr.Zero ? "候选窗已重建" : (old!=IntPtr.Zero ? "候选窗未重建" : "清风已重启"));
        }
        bool first;
        using (var gate=new System.Threading.Mutex(true,@"Local\CS5-RemoteApp-Input",out first)) {
            if (!first) return; // 本会话已有值守。
            IntPtr kept=owner;
            while (!Disconnected(session)) {
                System.Threading.Thread.Sleep(2000);
                try { using (Process.GetProcessById(windowPid)) {} } catch (ArgumentException) { return; } // Claude 已退出。
                bool lost=HostWindow(out owner)==IntPtr.Zero && kept!=IntPtr.Zero && !IsWindow(kept);
                if (!WindService(lost ? 2 : 0)) return;
                if (lost) { kept=IntPtr.Zero; Note("候选窗已随主窗口重建"); }
                else if (owner!=IntPtr.Zero) kept=owner;
            }
        }
    }
    // Claude 只允许一个实例，留在旧桌面会话时本会话打不开窗口。自动结束已断开会话中的实例，不再等待确认。
    // null 表示未定位到可切换的实例，false 表示窗口已出现。
    static bool? ReleaseOtherSession() {
        var all=Process.GetProcessesByName("Claude");
        var targets=new System.Collections.Generic.List<Process>();
        int other=0;
        try {
            foreach (var app in all) {
                try {
                    if (!IsOtherDesktop(app)) continue;
                    if (other!=0 && other!=app.SessionId) return null;
                    other=app.SessionId;
                    targets.Add(app);
                } catch (InvalidOperationException) {} catch (System.ComponentModel.Win32Exception) {}
            }
            if (other==0) return null;
            // RemoteApp 刚接管时，旧会话可能还没有完成断开。
            for (int i=0;i<15 && !Disconnected(other);i++) System.Threading.Thread.Sleep(200);
            if (!Disconnected(other)) return null;
            bool running;
            if (RestoreClaude(out running)) return false;
            if (running) return null;
            foreach (var app in targets) {
                if (app.HasExited) continue;
                if (!Disconnected(other)) return null;
                // 主进程结束时子进程会同时退出，此时 Kill 可能报拒绝访问，由下面统一等待并核对。
                try { app.Kill(); } catch (InvalidOperationException) {} catch (System.ComponentModel.Win32Exception) {}
            }
            foreach (var app in targets) if (!app.WaitForExit(3000)) return null;
            AddNote("已结束会话 "+other+" 的旧实例");
            Status("已切换会话");
            return true;
        } finally { foreach (var app in all) app.Dispose(); }
    }
    static void Activate() {
        Guid cls=new Guid("45BA127D-10A8-46EA-8AB7-56EA9078943C"), iid=typeof(IAppActivation).GUID;
        IAppActivation manager;
        Marshal.ThrowExceptionForHR(CoCreateInstance(ref cls,IntPtr.Zero,4,ref iid,out manager));
        uint pid;
        // 只对启用 ClearType 的远程 Claude 请求 CPU 栅格化，保留合成加速和系统缩放。
        const string lcd="--enable-lcd-text";
        // Claude 默认不对外提供页面信息，读不到正在查看的聊天。basic 是开销最小的一档。
        const string page="--force-renderer-accessibility=basic";
        int hr=manager.ActivateApplication("__AUMID__",(requestLcd ? lcd+" --disable-gpu-rasterization " : "")+page,2,out pid); // AO_NOERRORUI
        if (hr<0 && requestLcd) {
            fontState+=" 仅用LCD参数重试";
            hr=manager.ActivateApplication("__AUMID__",lcd+" "+page,2,out pid);
        }
        if (hr<0) {
            requestLcd=false;
            fontState+=" 无参数重试";
            hr=manager.ActivateApplication("__AUMID__",null,2,out pid);
        }
        Marshal.ThrowExceptionForHR(hr);
        activation="  PID "+pid;
        try { using (var app=Process.GetProcessById((int)pid)) activation+=" S"+app.SessionId; }
        catch (ArgumentException) { activation+=" 已退出"; }
        catch (InvalidOperationException) { activation+=" 已退出"; }
        catch (System.ComponentModel.Win32Exception) {}
    }
    static void RunActivate() {
        Exception error=null;
        var worker=new System.Threading.Thread(delegate() { try { Activate(); } catch(Exception ex) { error=ex; } });
        worker.SetApartmentState(System.Threading.ApartmentState.STA);
        worker.IsBackground=true;
        worker.Start();
        if (!worker.Join(10000)) throw new TimeoutException("激活超时");
        if (error!=null) throw error;
    }
    // 重连后原窗口可能没有重新发送到主机。隐藏再显示一次促使系统重发，并通知 Claude 自行显示主窗口。
    static void ShowAgain() {
        ShowWindowAsync(mainWindow,0);
        System.Threading.Thread.Sleep(150);
        ShowWindowAsync(mainWindow,5);
        SetForegroundWindow(mainWindow);
        try { RunActivate(); } catch {} // 窗口已存在，激活失败不影响使用。
    }
    // 仅在用户确认后结束本会话中无法显示窗口的 Claude。
    static bool EndHere() {
        foreach (var app in Process.GetProcessesByName("Claude")) using (app) {
            try { if (app.SessionId==session && IsDesktop(app)) { app.Kill(); app.WaitForExit(3000); } }
            catch (InvalidOperationException) {} catch (System.ComponentModel.Win32Exception) {}
        }
        System.Threading.Thread.Sleep(500);
        bool running;
        return !RestoreClaude(out running) && !running;
    }
    [STAThread] public static void Main() {
        try {
            if (WindowsIdentity.GetCurrent().User.Value!="__SID__") throw new UnauthorizedAccessException();
            MatchHostFonts();
            // RemoteApp 会话没有 Explorer 的登录初始化：自行映射 Z 盘、启动剪贴板重定向，下载目录指向共享区并把会话 outputs 同步过去。
            EnsureClipboard();
            bool shared=EnsureShare();
            if (shared) { AddNote("共享已连接"); PrepareOutput(); } else { AddNote("共享未连接"); }
            StartShareWatcher(shared);
            StartOutputSync();
            // RemoteApp 没有完整桌面。只在本会话缺少文本服务时尝试启动系统输入组件。
            try {
                bool found=false;
                foreach (var p in Process.GetProcessesByName("ctfmon")) using (p) {
                    if (p.SessionId==session) found=true;
                }
                if (!found) {
                    var start=new ProcessStartInfo(System.IO.Path.Combine(Environment.SystemDirectory,"ctfmon.exe")) { UseShellExecute=false };
                    using (Process.Start(start)) {}
                }
            } catch {} // 输入服务不可用也不阻塞 Claude。
            var bar=new System.Threading.Thread(WatchLanguageBar) { IsBackground=true };
            bar.SetApartmentState(System.Threading.ApartmentState.STA);
            bar.Start();
            WindService(1); // 先于 Claude 就绪。
            bool running;
            if (RestoreClaude(out running)) { ShowAgain(); WatchInput(); return; }
            // 激活之前先处理旧会话中的实例，省去一次失败的激活和等待。
            if (!running && ReleaseOtherSession()==false) { WatchInput(); return; }
            for (int attempt=0;attempt<4;attempt++) {
                activation="";
                Status(attempt==0 ? "请求激活" : "切换后重新激活");
                RunActivate();
                Status("等待当前会话窗口");
                var watch=Stopwatch.StartNew();
                long nextCheck=1500;
                while (true) {
                    if (RestoreClaude(out running)) { WatchInput(); return; }
                    // 开机自启动可能让旧桌面中的 Claude 稍后才出现，等待期间继续检查。
                    if (attempt<3 && !running && watch.ElapsedMilliseconds>=nextCheck) {
                        nextCheck=watch.ElapsedMilliseconds+1000;
                        bool? retry=ReleaseOtherSession();
                        if (retry==false) { WatchInput(); return; }
                        if (retry==true) break;
                    }
                    if (watch.ElapsedMilliseconds>=20000) {
                        Status(running ? "当前会话有进程但无窗口" : "当前会话未检测到桌面应用");
                        if (running && attempt<3 && MessageBox(IntPtr.Zero,"Claude Desktop 在后台运行，但窗口没有显示。是否结束并重新打开？未保存内容和进行中的任务会中断。","Claude RemoteApp",0x10034)==6 && EndHere()) break;
                        MessageBox(IntPtr.Zero,"会话 "+session+" 内未出现 Claude Desktop 窗口。若其他桌面已打开 Claude，请从托盘退出后重试。主机 10 → 4 可查看启动记录。","Claude RemoteApp",0x10030);
                        return;
                    }
                    System.Threading.Thread.Sleep(200);
                }
            }
        } catch(Exception e) {
            string error=(e is TimeoutException ? "等待超时" : "启动失败")+" 0x"+e.HResult.ToString("X8");
            Status(error);
            MessageBox(IntPtr.Zero,"Claude Desktop "+error+"。请在主机运行 10 → 4 查看启动记录。","Claude RemoteApp",0x10030);
        }
    }
}
'@
        $source=$source.Replace('__SID__',$who.User.Value).Replace('__AUMID__',$appId).Replace('__VERSION__',$launcherVersion.ToString())
        $sha=[Security.Cryptography.SHA256]::Create()
        try { $sourceId=[BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($source))).Replace('-','') }
        finally { $sha.Dispose() }
        if ($old -and $old.CS5Source -cne $sourceId) {
            $stage=$exe+'.'+[guid]::NewGuid().ToString('N')+'.exe'
            $backup=$stage+'.bak'
            try {
                Add-Type -TypeDefinition $source -OutputAssembly $stage -OutputType WindowsApplication -ErrorAction Stop
                $hash=(Get-FileHash -LiteralPath $stage).Hash
                Get-Process -Name $tag -ErrorAction SilentlyContinue | Stop-Process -Force -PassThru -ErrorAction SilentlyContinue | Wait-Process -Timeout 5 -ErrorAction SilentlyContinue # 连接期间值守的启动器。
                [IO.File]::Replace($stage,$exe,$backup)
                try { Set-ItemProperty -LiteralPath $key -Name CS5Hash -Value $hash -ErrorAction Stop }
                catch { [IO.File]::Replace($backup,$exe,[System.Management.Automation.Language.NullString]::Value); throw }
                New-ItemProperty -LiteralPath $key -Name CS5Source -Value $sourceId -PropertyType String -Force -ErrorAction Stop | Out-Null
                [IO.File]::Delete($backup)
            } finally { [IO.File]::Delete($stage) }
            Write-Host "    已更新来宾启动器 $launcherVersion。"
        }
        if (!$old) {
            Add-Type -TypeDefinition $source -OutputAssembly $exe -OutputType WindowsApplication -ErrorAction Stop
            $newExe=$true
            $values=[ordered]@{CS5Owner=$tag;CS5Hash=(Get-FileHash -LiteralPath $exe).Hash;CS5User=$who.User.Value;CS5AppId=$appId;CS5Source=$sourceId
                Name='Claude Desktop';CommandLineSetting=0;RequiredCommandLine='';ShowInTSWA=0;VPath=$exe;Path=$exe}
            $parent=[Microsoft.Win32.Registry]::LocalMachine.CreateSubKey('SOFTWARE\Microsoft\Windows NT\CurrentVersion\Terminal Server\TSAppAllowList\Applications')
            $parent.Dispose()
            New-Item -Path $key -ErrorAction Stop | Out-Null
            $newAlias=$true
            foreach ($field in $values.Keys) {
                $kind=if ($values[$field] -is [int]) { 'DWord' } else { 'String' }
                New-ItemProperty -LiteralPath $key -Name $field -Value $values[$field] -PropertyType $kind -ErrorAction Stop | Out-Null
            }
        }
        if (!$rule.Count) {
            New-NetFirewallRule -Name $ruleName -DisplayName 'ClaudeDesk RemoteApp' -Description $tag -Direction Inbound -Action Allow -Profile Any -Service TermService -Protocol TCP -LocalPort 3389 -InterfaceAlias $nic.InterfaceAlias -LocalAddress '192.168.247.2' -RemoteAddress '192.168.247.1' -ErrorAction Stop | Out-Null
            $newRule=$true
        }
        $check=Get-ItemProperty -LiteralPath $key
        if ($check.CS5Source -cne $sourceId -or (Get-FileHash -LiteralPath $exe).Hash -ine $check.CS5Hash) { throw '来宾启动器未更新到当前版本。' }
        if ($check.Path -ine $exe -or $check.CS5Owner -cne $tag -or $check.CommandLineSetting -ne 0 -or
            !(Get-NetFirewallRule -Name $ruleName -PolicyStore ActiveStore -ErrorAction Stop)) { throw '未确认 RemoteApp 注册或防火墙规则生效。' }
        # 只在原发布项保存本机字体参数，10 → 5 删除发布项时一起清理。
        if ($HostFont -cne [string]$check.CS5HostFont) {
            try { New-ItemProperty -LiteralPath $key -Name CS5HostFont -Value $HostFont -PropertyType String -Force | Out-Null }
            catch { Write-Warning '未能更新本机字体参数，继续使用原设置。' }
        }
        # 启动器据此决定清风尚未运行时是否代为启动。
        New-ItemProperty -LiteralPath $key -Name CS5GuestIme -Value ([int]$UseGuestIme) -PropertyType DWord -Force | Out-Null
        # 来宾 RemoteFX 自适应图形的 ImageQuality=1 为无损。备份中的 0 代表原来未配置。
        if ($null -ne $quality -and ($quality -isnot [int] -or $quality -notin 1,2,3,4)) {
            Write-Warning '来宾画质策略值不符合预期，已保留原设置。'
        } elseif ($quality -ne 1 -and $null -ne $check.CS5PreviousImageQuality) {
            Write-Warning '发布后画质策略已另行修改，保留当前设置。要重新启用无损画质，请先撤销再发布。'
        } else {
            if ($quality -ne 1) {
                if (!(Test-Path -LiteralPath $policyKey)) { New-Item -Path $policyKey | Out-Null }
                New-ItemProperty -LiteralPath $key -Name CS5PreviousImageQuality -PropertyType DWord -Value ([int]$quality) | Out-Null
                try { New-ItemProperty -LiteralPath $policyKey -Name ImageQuality -PropertyType DWord -Value 1 -Force | Out-Null }
                catch { Remove-ItemProperty -LiteralPath $key -Name CS5PreviousImageQuality; throw }
            }
            $actual=(Get-ItemProperty -LiteralPath $policyKey -Name ImageQuality -ErrorAction SilentlyContinue).ImageQuality
            if ($actual -is [int] -and $actual -eq 1) { Write-Host '    已核实来宾远程画质策略为无损。更新绘图参数后，请保存工作并完全退出虚拟机中的 Claude，再用快捷方式启动。' }
            else { Write-Warning '未确认来宾无损画质策略，请检查来宾组策略。' }
        }
        if ($UseGuestIme -or $old) { Set-WindCandidate $UseGuestIme }
        return [pscustomobject]@{ Account=$who.Name; Fresh=($newAlias -and $newRule); Cert=[string]$tcp.SSLCertificateSHA1Hash }
    } catch {
        if ($newRule) { Remove-NetFirewallRule -Name $ruleName -ErrorAction SilentlyContinue }
        if ($newAlias) { Remove-Item -LiteralPath $key -ErrorAction SilentlyContinue }
        if ($newExe) { [IO.File]::Delete($exe) }
        throw
    }
}

function Test-ClaudeRemoteEndpoint([string]$Mac,[int]$WaitSeconds=0) {
    $ip=@(Get-NetIPAddress -IPAddress '192.168.247.1' -AddressFamily IPv4 -ErrorAction SilentlyContinue)
    $route=@(Find-NetRoute -RemoteIPAddress '192.168.247.2' -ErrorAction Stop | Where-Object { $_.DestinationPrefix })
    if ($ip.Count -ne 1 -or $ip[0].InterfaceAlias -ine "vEthernet ($SwitchId)" -or $ip[0].PrefixLength -ne 30 -or $ip[0].AddressState -ne 'Preferred' -or
        $route.Count -ne 1 -or $route[0].InterfaceIndex -ne $ip[0].InterfaceIndex -or
        $route[0].DestinationPrefix -ne '192.168.247.0/30' -or $route[0].NextHop -ne '0.0.0.0') {
        throw '主机内部网卡或路由不符，未连接。请用 10 → 1 核对专用网络。'
    }
    $until=[datetime]::UtcNow.AddSeconds($WaitSeconds)
    do {
        $client=[Net.Sockets.TcpClient]::new()
        try {
            $client.Client.Bind([Net.IPEndPoint]::new([ipaddress]'192.168.247.1',0))
            $ready=$client.ConnectAsync([ipaddress]'192.168.247.2',3389).Wait(600) -and $client.Connected
        } catch { $ready=$false } finally { $client.Dispose() }
        if ($ready) {
            $peer=@(Get-NetNeighbor -InterfaceIndex $ip[0].InterfaceIndex -IPAddress '192.168.247.2' -ErrorAction Stop)
            if ($peer.Count -ne 1 -or ($peer[0].LinkLayerAddress -replace '[:-]','') -ine $Mac) {
                throw '来宾专用网卡 MAC 与发布记录不符，未打开远程连接。请重新运行 10 → 1。'
            }
            return $true
        }
        if (!$WaitSeconds) { return $false }
        Start-Sleep -Milliseconds 400
    } while ([datetime]::UtcNow -lt $until)
    return $false
}

function Set-ClaudeRemoteApp([switch]$Remove,[switch]$UseGuestIme) {
    $vm=Start-ClaudeVM -RemoteApp
    $publish=(Get-Command Set-GuestClaudeRemoteApp).ScriptBlock
    $hostFont=''
    $session=Open-GuestSession $vm -AutoBind -RemoteApp
    $mac=$null
    $result=$null
    try {
        if (!$Remove) {
            $mac=Initialize-ClaudePrivateNetwork $vm $session -RemoteApp -Repair
            Invoke-Command -Session $session -ScriptBlock (Get-Command Assert-GuestRoute).ScriptBlock -ArgumentList $mac -ErrorAction Stop
            try {
                Add-Type -AssemblyName System.Windows.Forms -ErrorAction Stop
                $info=[Windows.Forms.SystemInformation]
                if ($info::IsFontSmoothingEnabled) {
                    $order=[Microsoft.Win32.Registry]::GetValue('HKEY_CURRENT_USER\Control Panel\Desktop','FontSmoothingOrientation',-1)
                    $hostFont="$($info::FontSmoothingType) $($info::FontSmoothingContrast) $order"
                }
            } catch { Write-Note '未能读取本机字体平滑设置，保留远程会话默认值。' }
        }
        $result=Invoke-Command -Session $session -ScriptBlock $publish -ArgumentList $vm.Id,([bool]$Remove),$hostFont,([bool]$UseGuestIme),$script:LauncherVersion -ErrorAction Stop
        if ($Remove) { Remove-ItemProperty -LiteralPath 'HKCU:\Software\ClaudeSetup5' -Name RemoteAppPublished -ErrorAction SilentlyContinue; Write-Ok '已撤销本工具的来宾发布、启动器和专用入站规则。可用 10 → 3 改回增强会话快捷方式。'; return }
        $target=$vm.Id.ToString('N')+'|'+$mac+'|'+$result.Account
        if ($target -notmatch ('\A'+$script:RemoteTargetPattern+'\z')) { throw '来宾返回的连接信息无效。' }
        if (!(Test-ClaudeRemoteEndpoint $mac 5)) { throw '专用网络 TCP 3389 不通，请检查来宾防火墙与 RDP 服务。' }
        # 指纹经 PowerShell Direct 从来宾读取，写入远程桌面客户端“不再询问”所用的位置。只认这一张证书，证书不符时仍会提示。
        if ($result.Cert -match '\A[0-9A-Fa-f]{40}\z' -and $result.Cert -notmatch '\A0+\z') {
            try {
                $pin=[byte[]]@(for ($i=0;$i -lt 40;$i+=2) { [Convert]::ToByte($result.Cert.Substring($i,2),16) })
                [Microsoft.Win32.Registry]::SetValue('HKEY_CURRENT_USER\Software\Microsoft\Terminal Server Client\Servers\192.168.247.2','CertHash',$pin,[Microsoft.Win32.RegistryValueKind]::Binary)
                Write-Info '已记录并信任这台虚拟机的远程桌面证书，连接时不再询问是否信任。'
            } catch { Write-Note '未能记录虚拟机证书，连接时可能仍需点击“是”。' }
        } else { Write-Note '未读到虚拟机证书，连接时可能仍需点击“是”。' }
        [Microsoft.Win32.Registry]::SetValue('HKEY_CURRENT_USER\Software\ClaudeSetup5','RemoteAppPublished',"$target|$script:LauncherVersion|$([int][bool]$UseGuestIme)")
        return $target
    } catch {
        if ($result.Fresh) {
            try { Invoke-Command -Session $session -ScriptBlock $publish -ArgumentList $vm.Id,$true -ErrorAction Stop }
            catch { Write-Note '无法自动撤销本次发布，请用 10 → 5 清理。' }
        }
        throw
    } finally { Remove-PSSession $session -ErrorAction SilentlyContinue }
}

# 只观察本次 mstsc 的 RemoteApp 进度框。连接正常时不等待来宾，也不操作登录或安全确认。
function Watch-ClaudeRemoteApp($ClientProcess) {
    $waiting=$null
    $expanded=$false
    $timer=[Diagnostics.Stopwatch]::StartNew()
    try {
        if (!$ClientProcess -or $ClientProcess.WaitForExit(3000) -or $ClientProcess.ProcessName -ine 'mstsc') { return }
        Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes -ErrorAction Stop
        $type=[Windows.Automation.AutomationElement]
        $control=[Windows.Automation.ControlType]
        while ($timer.Elapsed.TotalSeconds -lt 90 -and !$ClientProcess.HasExited) {
            $ClientProcess.Refresh()
            $handle=$ClientProcess.MainWindowHandle
            if ($handle -eq [IntPtr]::Zero) {
                $waiting=$null
                if ($ClientProcess.WaitForExit(1500)) { return }
                continue
            }
            $dialog=$type::FromHandle($handle)
            if (!$dialog -or $dialog.Current.ProcessId -ne $ClientProcess.Id -or $dialog.Current.ClassName -like 'RAIL_WINDOW*') { return }
            $configuring=$false
            $details=$null
            if ($dialog.Current.IsEnabled -and $dialog.Current.Name -match 'RemoteApp|远程应用') {
                foreach ($item in $dialog.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition)) {
                    $c=$item.Current
                    if ($c.ProcessId -ne $ClientProcess.Id -or $c.IsOffscreen) { continue }
                    if ($c.IsPassword -or $c.ControlType -eq $control::Edit) { $configuring=$false; break }
                    if ($c.ControlType -eq $control::Text -and $c.Name -match '正在配置远程会话|Configuring remote session') { $configuring=$true }
                    if ($c.ControlType -eq $control::Button -and $c.IsEnabled -and
                        $c.Name -match '^\s*&?(显示详细信息|显示详情|Show &?Details)\s*([（(]&?[A-Z][)）])?\s*$') {
                        if ($details) { return }
                        $details=$item
                    }
                }
            }
            if (!$configuring) { $waiting=$null }
            elseif ($null -eq $waiting) { $waiting=$timer.Elapsed.TotalSeconds }
            elseif ($timer.Elapsed.TotalSeconds-$waiting -ge 35) {
                Show-ClaudeShortcutError 'RemoteApp 仍在配置会话。请查看“显示详细信息”中是否有登录提示。若只显示“欢迎”，保留此窗口，在主机菜单运行 10 → 4 查看会话。'
                return
            } elseif (!$expanded -and $details -and $timer.Elapsed.TotalSeconds-$waiting -ge 6 -and !$ClientProcess.HasExited) {
                $expanded=$true
                $invoke=$null
                if ($details.Current.ProcessId -eq $ClientProcess.Id -and $details.TryGetCurrentPattern([Windows.Automation.InvokePattern]::Pattern,[ref]$invoke)) { $invoke.Invoke() }
            }
            if ($ClientProcess.WaitForExit(1500)) { return }
        }
    } catch { return } # 客户端已退出、切换窗口或不支持界面自动化时，不干预连接。
}

# 出现“欢迎”或“正在配置远程会话”时，使用已有 PowerShell Direct 通道读取状态，不注销或重启。
function Show-ClaudeRemoteAppSession {
    $vm=Get-ManagedVM -SkipMedia
    if ($vm.State -ne 'Running') { throw '虚拟机未运行，本次检查不会启动虚拟机。' }
    $s=Open-GuestSession $vm -AutoBind -RemoteApp
    try {
        Invoke-Command -Session $s -ArgumentList $vm.Id,$script:LauncherVersion -ErrorAction Stop -ScriptBlock {
            param([guid]$VmId,[string]$Launcher)
            $os=Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
            "来宾 Windows $($os.DisplayVersion) 版本 $($os.CurrentBuild).$($os.UBR)"
            $pub=Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Terminal Server\TSAppAllowList\Applications\CS5Claude' -ErrorAction SilentlyContinue
            $file="C:\Program Files\CS5-RemoteApp-$VmId.exe"
            if ([IO.File]::Exists($file)) {
                $ver=[Reflection.AssemblyName]::GetAssemblyName($file).Version
                $mode=if ($pub.CS5GuestIme -eq 1) { '虚拟机输入法' } else { '本机输入优先' }
                if ($pub.CS5Source -and [string]$ver -eq $Launcher) { "来宾启动器 $ver  与主机脚本一致  $mode" }
                else { "来宾启动器 $ver  与主机脚本要求的 $Launcher 不一致，修复不会生效。请重新运行 10 → 2。" }
            } else { '来宾启动器不存在，请运行 10 → 2。' }
            $names=@('LogonUI','userinit','explorer','rdpinit','rdpshell',"CS5-RemoteApp-$VmId",'Claude','ctfmon','rdpclip','wind_input')
            $procs=@(Get-Process -Name $names -ErrorAction SilentlyContinue | Where-Object SessionId -gt 0)
            foreach ($group in @($procs | Group-Object SessionId)) {
                $list=@($group.Group.ProcessName | Sort-Object -Unique) -replace '^CS5-RemoteApp-.*$','Claude启动器'
                "会话 $($group.Name)  $($list -join ' / ')"
            }
            $last=(Get-ItemProperty -LiteralPath 'HKCU:\Software\ClaudeSetup5' -Name RemoteAppLast -ErrorAction SilentlyContinue).RemoteAppLast
            $validLast=$last -is [string] -and $last -match '\A[0-9A-Za-z :\-\u4e00-\u9fff]{1,240}\z'
            if ($validLast) { "启动器最近记录（来宾时间）  $last" }
            else { '未读到新版启动器记录。请确认已用新版 10 → 1 或 10 → 2 重新发布，并在双击后检查。' }
            $chat=[string](Get-ItemProperty -LiteralPath 'HKCU:\Software\ClaudeSetup5' -Name ChatPage -ErrorAction SilentlyContinue).ChatPage
            if ($chat -match '\A[^\x00-\x1f]{1,600}\z') { "当前聊天识别（来宾时间）  $chat" }
            $shells=@($procs | Where-Object ProcessName -eq 'rdpshell' | Select-Object -ExpandProperty SessionId)
            $apps=@($procs | Where-Object { $_.ProcessName -eq 'Claude' -and
                $_.Path -match '\AC:\\Program Files\\WindowsApps\\Claude_[0-9.]+_(x64|arm64|x86|neutral)__pzs8sxrjxfjjc\\(app\\)?claude\.exe\z' })
            if ($apps.Count) { '按 MSIX 主程序路径核实的 Claude Desktop 会话  '+(($apps.SessionId | Sort-Object -Unique) -join ', ') }
            elseif ($procs | Where-Object ProcessName -eq 'Claude') { '发现同名进程，但未核实为 Claude Desktop 主程序。' }
            $remote=@($apps | Where-Object { $_.SessionId -in $shells } | Select-Object -ExpandProperty SessionId -Unique)
            $wind=@($procs | Where-Object ProcessName -eq 'wind_input' | Select-Object -ExpandProperty SessionId -Unique)
            if ($remote.Count -eq 1 -and $wind.Count -and $remote[0] -notin $wind) {
                "清风在会话 $($wind -join ',')，Claude 在会话 $($remote[0])，两者不在同一会话，候选框无法显示。重新双击桌面快捷方式会自动移动，也可在下方选 2。"
            } elseif ($remote.Count -eq 1 -and $remote[0] -in $wind) { '清风与 Claude 在同一会话。' }
            foreach ($p in @(Get-Process -Name wind_input -ErrorAction SilentlyContinue)) { "清风服务  会话 $($p.SessionId)  启动于 $($p.StartTime.ToString('HH:mm:ss'))" }
            # 只取宿主渲染的固定诊断短语，不输出日志其余内容。
            $root=[string](Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\WindInput' -Name InstallDir -ErrorAction SilentlyContinue).InstallDir
            if (!$root) { $root=[string](@(Get-Process -Name wind_input -ErrorAction SilentlyContinue | Where-Object Path | ForEach-Object { Split-Path $_.Path -Parent })[0]) }
            $root=$root.TrimEnd('\')
            $portable=$root -and ([IO.File]::Exists("$root\portable_mode") -or [IO.File]::Exists("$root\wind_portable_mode"))
            $data="$env:APPDATA\WindInput"
            $conf="$env:LOCALAPPDATA\WindInput\datadir.conf"
            if ($portable) { $data="$root\userdata" } elseif ([IO.File]::Exists($conf)) { $data=[IO.File]::ReadAllText($conf).Trim() }
            $rules=if ([IO.File]::Exists("$data\compat.toml")) { [IO.File]::ReadAllText("$data\compat.toml") } else { '' }
            $on=@([regex]::Matches($rules,'(?ms)^[\uFEFF \t]*\[\[[ \t]*apps[ \t]*\]\].*?(?=^[ \t]*\[|\z)') | Where-Object {
                $_.Value -match '(?im)^[ \t]*process[ \t]*=[ \t]*["''][ \t]*Claude\.exe[ \t]*["'']' -and $_.Value -match '(?m)^[ \t]*host_render[ \t]*=[ \t]*true\b' }).Count
            "清风$(if ($portable) { '便携版' } else { '安装版' })  Claude.exe 宿主渲染规则 $(if ($on) { '已启用' } else { '未启用，请运行 10 → 2' })"
            $logs=if ($portable) { "$root\localdata\logs" } else { "$env:LOCALAPPDATA\WindInput\logs" }
            $files=@(Get-ChildItem -Path "$logs\wind_input.*.log" -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1)
            if (!$files.Count) { '未找到清风日志，可能已在清风设置中关闭。' }
            if ($files.Count) {
                $hits=@(Select-String -LiteralPath $files[0].FullName -Encoding UTF8 -Pattern 'host_render setup: conn_id=\d+ pid=\d+|host-render 失败上报 reason=\d+|host_render placed: pid=\d+[^\r\n]{0,90}' | Select-Object -Last 4)
                if ($hits.Count) { $hits | ForEach-Object { '清风候选窗记录  '+$_.Matches[0].Value } } else { '清风日志中没有候选窗宿主渲染记录。请确认已用 10 → 2 发布，并在 Claude 中切换到清风。' }
            }
            # 激活返回的 PID 可能只负责唤醒旧实例。只核对实际窗口进程，不输出完整命令行。
            if ($validLast -and $last -match '^.{19}  S([0-9]+)  .*窗口PID ([0-9]+)  DPI ') {
                $windowSession,$windowId=$Matches[1],$Matches[2]
                $app=$apps | Where-Object { [string]$_.Id -eq $windowId -and [string]$_.SessionId -eq $windowSession -and $_.SessionId -in $shells }
                if ($app) {
                    try { $proc=Get-CimInstance Win32_Process -Filter "ProcessId=$($app.Id)" -ErrorAction Stop }
                    catch { $proc=$null }
                    if ($proc.CommandLine -and $proc.ExecutablePath -ieq $app.Path -and $proc.SessionId -eq $app.SessionId -and
                        $proc.CreationDate -is [datetime] -and $proc.CreationDate.ToString('yyyy-MM-dd HH:mm:ss') -le $last.Substring(0,19)) {
                        $lcd=$proc.CommandLine -cmatch '(?:^|[\s"])--enable-lcd-text(?=[\s"]|$)'
                        $cpu=$proc.CommandLine -cmatch '(?:^|[\s"])--disable-gpu-rasterization(?=[\s"]|$)'
                        $page=$proc.CommandLine -cmatch '(?:^|[\s"])--force-renderer-accessibility=basic(?=[\s"]|$)'
                        "窗口进程启动于 $($proc.CreationDate.ToString('HH:mm:ss'))  检出启动参数  LCD 文字 $lcd  CPU 栅格化 $cpu  聊天识别 $page"
                        if (!$cpu -and $last -match '复用当前会话窗口.*对比度') { '未检测到新绘图参数。请保存工作并完全退出虚拟机中的 Claude，再用快捷方式启动。' }
                    } else { '无法核实窗口进程的绘图参数。' }
                }
            }
            if (!$shells.Count) { '未检测到 RemoteApp 外壳。请先检查登录提示和现有增强会话。' }
            elseif ($apps.Count -and !($apps | Where-Object { $_.SessionId -in $shells })) {
                'Claude Desktop 在其他会话中运行。双击桌面快捷方式会自动结束它，并在 RemoteApp 会话重新打开，请先保存工作。'
            }
            $log='Microsoft-Windows-TerminalServices-LocalSessionManager/Operational'
            $events=@(Get-WinEvent -FilterHashtable @{LogName=$log;StartTime=(Get-Date).AddMinutes(-10);Id=21,22,23,24,25,39,40} -MaxEvents 10 -ErrorAction SilentlyContinue)
            if ($events.Count) { '近期会话事件（时间 / 事件 ID）  '+(($events | ForEach-Object { $_.TimeCreated.ToString('HH:mm:ss')+'/'+$_.Id }) -join '  ') }
        } | ForEach-Object { Write-Info $_ }
        # 备用手段。等同于进入虚拟机手动退出 Claude，省去 5 → 7。
        $answer=([string](Read-Host '候选框仍不显示时  1 结束虚拟机内的 Claude（未保存内容和进行中的任务会中断）/ 2 结束其他会话的清风（不影响 Claude）/ 0 返回')).Trim()
        if ($answer -ceq '2') {
            $count=Invoke-Command -Session $s -ErrorAction Stop -ScriptBlock {
                $me=[Security.Principal.WindowsIdentity]::GetCurrent().Name
                $keep=@(Get-Process -Name rdpshell -ErrorAction SilentlyContinue | Select-Object -ExpandProperty SessionId -Unique)
                $rest=@(if ($keep.Count) { Get-Process -Name wind_input -IncludeUserName -ErrorAction SilentlyContinue | Where-Object { $_.UserName -ieq $me -and $_.SessionId -notin $keep } })
                $rest | Stop-Process -Force -ErrorAction SilentlyContinue
                $rest.Count
            }
            Write-Info "已结束 $count 个其他会话的清风。请重新双击桌面快捷方式，清风会在 Claude 所在会话启动。"
        }
        if ($answer -ceq '1') {
            $ended=Invoke-Command -Session $s -ErrorAction Stop -ScriptBlock {
                $apps=@(Get-Process -Name Claude -ErrorAction SilentlyContinue | Where-Object {
                    $_.SessionId -gt 0 -and $_.Path -match '\AC:\\Program Files\\WindowsApps\\Claude_[0-9.]+_(x64|arm64|x86|neutral)__pzs8sxrjxfjjc\\(app\\)?claude\.exe\z' })
                $apps | Stop-Process -Force -ErrorAction SilentlyContinue
                $apps.Count
            }
            Write-Info "已结束 $ended 个 Claude 进程。请重新双击桌面快捷方式。"
        }
    } finally { Remove-PSSession $s -ErrorAction SilentlyContinue }
    $relay=[string][Microsoft.Win32.Registry]::GetValue('HKEY_CURRENT_USER\Software\ClaudeSetup5','ClipRelay','')
    if ($relay) { Write-Info "本机文件送入虚拟机的最近结果  $relay" }
    if ($script:TranscriptPath) { Write-Info "本次会话检查日志  $script:TranscriptPath" }
}

# 本机输入框独立使用 Windows 输入法及本机词库，生命周期仅限本次 mstsc。
function Show-ClaudeLocalIme([Diagnostics.Process]$ClientProcess) {
    if ($ClientProcess.HasExited -or $ClientProcess.ProcessName -ine 'mstsc') { return }
    $imeSource=@'
using System;
using System.Diagnostics;
using System.Drawing;
using System.Runtime.InteropServices;
using System.Text;
using System.Windows.Forms;

public sealed class ClaudeLocalIme : Form {
    [DllImport("user32.dll")] static extern bool RegisterHotKey(IntPtr h,int id,uint mods,uint key);
    [DllImport("user32.dll")] static extern bool UnregisterHotKey(IntPtr h,int id);
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h,out uint pid);
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern int GetClassName(IntPtr h,StringBuilder name,int size);
    [DllImport("user32.dll")] static extern uint GetClipboardSequenceNumber();
    [DllImport("user32.dll")] static extern bool IsClipboardFormatAvailable(uint format);
    [DllImport("user32.dll")] static extern IntPtr GetClipboardOwner();
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern uint RegisterClipboardFormat(string name);
    [DllImport("user32.dll")] static extern short GetAsyncKeyState(int key);
    [DllImport("user32.dll")] static extern IntPtr CallNextHookEx(IntPtr hook,int code,IntPtr wparam,IntPtr lparam);
    [DllImport("kernel32.dll",CharSet=CharSet.Unicode)] static extern IntPtr GetModuleHandle(string name);
    delegate IntPtr HookProc(int code,IntPtr wparam,IntPtr lparam);
    [DllImport("user32.dll")] static extern IntPtr SetWindowsHookEx(int hook,HookProc proc,IntPtr module,uint thread);
    [DllImport("user32.dll")] static extern bool UnhookWindowsHookEx(IntPtr hook);
    [StructLayout(LayoutKind.Sequential)] struct KbdLlHook { public uint vkCode,scanCode,flags,time; public IntPtr extra; }

    delegate void WinEvent(IntPtr hook,uint ev,IntPtr h,int obj,int child,uint thread,uint time);
    [DllImport("user32.dll")] static extern IntPtr SetWinEventHook(uint min,uint max,IntPtr module,WinEvent proc,uint pid,uint thread,uint flags);
    [DllImport("user32.dll")] static extern bool UnhookWinEvent(IntPtr hook);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr h,IntPtr after,int x,int y,int w,int d,uint flags);
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern int GetWindowText(IntPtr h,StringBuilder name,int size);
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern IntPtr FindWindowEx(IntPtr parent,IntPtr after,string type,string title);
    // 来宾语言栏在主机上的映射窗口。移到屏幕外并隐藏，不影响 Claude 与清风的窗口。
    void HideBar(IntPtr h) {
        if (!IsRail(h) || !IsWindowVisible(h)) return;
        var title=new StringBuilder(80);
        if (GetWindowText(h,title,title.Capacity)>0 && title.ToString().StartsWith("TF_FloatingLangBar",StringComparison.Ordinal))
            SetWindowPos(h,IntPtr.Zero,-32000,-32000,0,0,0x4095); // ASYNC | HIDE | NOACTIVATE | NOZORDER | NOSIZE
    }

    readonly Process client;
    readonly RichTextBox input=new RichTextBox();
    IntPtr target;
    bool registered,queued;
    uint pending;
    int relayPhase;
    int relayDeadline;
    IntPtr relayTarget;
    string relayTicket,relayName,relayError;
    string stagedKey,stagedName;
    bool relayPaste,relayTried,inApp;
    volatile int relayGen;
    volatile bool staging;
    string[] relayItems,restoreItems;
    int relayDoneAt,leftAt;
    readonly HookProc keyHook;
    string guestSeen;
    bool IsRail(IntPtr w) {
        uint pid;
        if (w==IntPtr.Zero || GetWindowThreadProcessId(w,out pid)==0 || pid!=client.Id || client.HasExited) return false;
        var name=new StringBuilder(80);
        return GetClassName(w,name,name.Capacity)>0 && name.ToString().StartsWith("RAIL_WINDOW",StringComparison.Ordinal);
    }
    ClaudeLocalIme(Process process) {
        client=process;
        keyHook=new HookProc(KeyboardHook);
        guestSeen=GuestMark(); // 启动前留下的旧清单不改动本机剪贴板。
        Text="Claude Desktop  ·  本机输入法";
        StartPosition=FormStartPosition.Manual;
        MinimizeBox=MaximizeBox=false;
        FormBorderStyle=FormBorderStyle.FixedDialog;
        Font=SystemFonts.MessageBoxFont;
        int u=Font.Height;
        ClientSize=new Size(34*u,10*u);
        Padding=new Padding(u/2);
        input.Multiline=true;
        input.ScrollBars=RichTextBoxScrollBars.Vertical;
        input.Dock=DockStyle.Fill;
        input.MaxLength=int.MaxValue;
        var paste=new Button { Text="粘贴到 Claude (Ctrl+Enter)",Dock=DockStyle.Right,Width=13*u };
        var help=new Label { Text="Win+空格 切换输入法  ·  Esc 取消\n粘贴将替换剪贴板内容，消息不会发送",Dock=DockStyle.Fill,TextAlign=ContentAlignment.MiddleLeft };
        var bar=new Panel { Dock=DockStyle.Bottom,Height=3*u,Padding=new Padding(0,u/3,0,0) };
        bar.Controls.Add(help); bar.Controls.Add(paste);
        Controls.Add(input); Controls.Add(bar);
        paste.Click+=delegate { queued=true; };
        input.KeyDown+=delegate(object s,KeyEventArgs e) {
            if (e.KeyData==(Keys.Control|Keys.Enter)) { e.SuppressKeyPress=true; queued=true; }
            else if (e.KeyData==Keys.Escape) { e.SuppressKeyPress=true; CancelDraft(); }
            else if (e.KeyData==(Keys.Control|Keys.V)) {
                // 图片、截图和文件不经过文本控件，直接把本机剪贴板原样粘贴到 Claude。
                bool media=false;
                try { media=Clipboard.ContainsImage() || Clipboard.ContainsFileDropList(); } catch {}
                if (media) { e.SuppressKeyPress=true; RelayMedia(); }
            }
        };
        FormClosing+=delegate(object s,FormClosingEventArgs e) {
            if (e.CloseReason==CloseReason.UserClosing) { e.Cancel=true; CancelDraft(); }
        };
    }
    void CancelDraft() {
        queued=false;
        bool restore=GetForegroundWindow()==Handle && IsRail(target);
        input.Clear(); Hide();
        if (restore) SetForegroundWindow(target);
    }
    protected override void WndProc(ref Message msg) {
        if (msg.Msg==0x0312 && msg.WParam.ToInt32()==1) { // WM_HOTKEY
            IntPtr w=GetForegroundWindow();
            if (!IsRail(w) || pending!=0) return;
            target=w;
            var area=Screen.FromHandle(w).WorkingArea;
            Location=new Point(area.Left+(area.Width-Width)/2,area.Bottom-Height-2*Font.Height);
            Show(); Activate(); input.Focus();
            return;
        }
        base.WndProc(ref msg);
    }
    void PasteDraft() {
        if (input.TextLength==0 || GetForegroundWindow()!=Handle || pending!=0) return;
        if (!IsRail(target)) { MessageBox.Show(this,"原来的 Claude 窗口已关闭，文本已保留。"); return; }
        try {
            var data=new DataObject();
            data.SetText(input.Text,TextDataFormat.UnicodeText);
            if (input.TextLength>0) { try { data.SetData(DataFormats.Rtf,input.Rtf); } catch {} }
            data.SetData("ExcludeClipboardContentFromMonitorProcessing",new System.IO.MemoryStream(new byte[4]));
            Clipboard.SetDataObject(data,true,3,40);
            pending=GetClipboardSequenceNumber();
        } catch { MessageBox.Show(this,"剪贴板暂不可用，文本已保留，请重试。"); return; }
        if (pending==0 || GetForegroundWindow()!=Handle || !SetForegroundWindow(target)) {
            pending=0; Text="未切回 Claude，草稿已保留，请重试"; return;
        }
        Hide();
    }
    // 图片：不经过文本控件，保持本机剪贴板内容，切回 Claude 后直接粘贴；文件：等送达确认后再粘贴。
    void RelayMedia() {
        if (GetForegroundWindow()!=Handle || pending!=0 || !IsRail(target)) return;
        Hide();
        if (!SetForegroundWindow(target)) return;
        bool files=false;
        try { files=!Clipboard.ContainsImage() && Clipboard.ContainsFileDropList(); } catch {}
        if (files) { relayTarget=target; StartFileRelay(true); return; }
        try { SendKeys.SendWait("^v"); } catch {}
    }
    // 低层键盘钩子：文件还没准备好时接管 Ctrl+V，进到来宾剪贴板后再补发；已就绪则放行，由来宾直接粘贴。
    // 只处理本机真实按键（注入的 Ctrl+V 放行），其它按键和窗口一律不拦截。
    IntPtr KeyboardHook(int code,IntPtr wparam,IntPtr lparam) {
        try {
            if (code>=0 && (wparam==(IntPtr)0x0100 || wparam==(IntPtr)0x0104)) { // WM_KEYDOWN / WM_SYSKEYDOWN
                KbdLlHook k=(KbdLlHook)Marshal.PtrToStructure(lparam,typeof(KbdLlHook));
                if (k.vkCode==0x56 && (k.flags&0x10)==0 && (GetAsyncKeyState(0x11)&0x8000)!=0 &&
                    (GetAsyncKeyState(0x12)&0x8000)==0 && (GetAsyncKeyState(0x5B)&0x8000)==0 && (GetAsyncKeyState(0x5C)&0x8000)==0) {
                    IntPtr w=GetForegroundWindow();
                    if (relayPhase!=0 && IsRail(w)) { relayTarget=w; relayPaste=true; return (IntPtr)1; }
                    bool ready=restoreItems!=null && Environment.TickCount-relayDoneAt<3000; // 刚就绪，回传可能还没到
                    if (!ready && IsRail(w) && IsClipboardFormatAvailable(15) && !OwnedByClient()) { // CF_HDROP
                        relayTarget=w;
                        StartFileRelay(true);
                        return (IntPtr)1;
                    }
                }
            }
        } catch {}
        return CallNextHookEx(IntPtr.Zero,code,wparam,lparam);
    }
    // 本机剪贴板当前是否由本次 mstsc 提供（来宾回传的内容）。
    bool OwnedByClient() {
        uint pid;
        IntPtr owner=GetClipboardOwner();
        return owner!=IntPtr.Zero && GetWindowThreadProcessId(owner,out pid)!=0 && pid==client.Id;
    }
    // 切换到 Claude 窗口时，把本机复制的文件送进共享区，再写请求请来宾设为 CF_HDROP。此后 Ctrl+V 和右键粘贴都由来宾直接完成。
    // 只在本机复制文件时不做任何事。paste 表示用户已按 Ctrl+V，就绪后补发一次。
    void StartFileRelay(bool paste) {
        ++relayGen;
        relayPhase=1;
        relayPaste=paste;
        relayDeadline=Environment.TickCount+10000;
        relayTicket=null; relayName=null; relayError=null; relayItems=null;
    }
    // error 为空表示已就绪。结果写入当前用户注册表，供 10 → 4 显示，不含文件名。
    void EndRelay(string error) {
        relayPhase=0;
        ++relayGen; // 仍在复制的旧批次作废
        relayDoneAt=leftAt=Environment.TickCount;
        if (error!=null && relayPaste) System.Media.SystemSounds.Beep.Play();
        Record((error ?? "已就绪")+(relayPaste ? "，由 Ctrl+V 触发" : ""));
    }
    static void Record(string text) {
        try { Microsoft.Win32.Registry.SetValue(@"HKEY_CURRENT_USER\Software\ClaudeSetup5","ClipRelay",DateTime.Now.ToString("MM-dd HH:mm:ss")+"  "+text); } catch {}
    }
    void StepFileRelay() {
        if (relayPhase==0) return;
        if (Environment.TickCount-relayDeadline>=0) { EndRelay(relayPhase==2 ? "虚拟机没有回应" : (relayItems==null ? "读取本机剪贴板超时" : "复制文件超时")); return; }
        if (!inApp) { EndRelay("未完成就离开了 Claude 窗口"); return; }
        if (relayPhase==1) {
            if (relayItems==null) {
                try {
                    var list=Clipboard.GetFileDropList();
                    if (relayPhase!=1 || relayItems!=null) return; // 读取期间定时器已重入
                    if (list==null || list.Count==0) { EndRelay("剪贴板中没有文件"); return; }
                    var items=new string[list.Count];
                    list.CopyTo(items,0);
                    relayItems=items;
                } catch { return; } // 剪贴板暂时被占用，下次再读
                int gen=relayGen;
                string[] source=relayItems;
                long limit=relayPaste ? 2147483648L : 209715200L; // 未按 Ctrl+V 时只自动准备 200 MB 以内的文件
                staging=true;
                relayDeadline=Environment.TickCount+300000; // 大文件需要时间，离开 Claude 窗口即取消
                System.Threading.ThreadPool.QueueUserWorkItem(delegate { StageFiles(source,gen,limit); });
                return;
            }
            // 不比较剪贴板序号：延迟生成的格式被读取时序号也会变化，会误判为已复制新内容。
            if (staging) return; // 文件还在送进共享区
            if (relayName==null) { EndRelay(relayError ?? "文件未能送入共享区"); return; }
            try {
                relayTicket=DateTime.UtcNow.Ticks.ToString();
                string dir=@"__WORKSPACE__\Input\.clipboard";
                string tmp=System.IO.Path.Combine(dir,".tmp-req-"+relayName);
                System.IO.File.WriteAllText(tmp,relayTicket);
                restoreItems=relayItems; // 来宾从此刻起可能回传剪贴板
                System.IO.File.Copy(tmp,System.IO.Path.Combine(dir,relayName+".req"),true);
                System.IO.File.Delete(tmp);
                relayDeadline=Environment.TickCount+30000;
                relayPhase=2;
            } catch { EndRelay("无法写入共享区请求"); }
            return;
        }
        bool ok=false;
        try {
            string ack=System.IO.Path.Combine(@"__WORKSPACE__\Input\.clipboard",relayName+".ack");
            if (System.IO.File.Exists(ack)) ok=System.IO.File.ReadAllText(ack).Trim()==relayTicket;
        } catch {}
        if (!ok || (relayPaste && ModifierKeys!=Keys.None)) return; // 按键还没松开时稍等，不丢弃这次粘贴
        bool paste=relayPaste && GetForegroundWindow()==relayTarget;
        EndRelay(null); // SendWait 会处理定时器消息，先结束状态，避免重复粘贴
        if (paste) { try { SendKeys.SendWait("^v"); } catch {} }
    }
    // 来宾设置 CF_HDROP 后，RDP 会把它回传成远程虚拟文件列表并顶掉本机剪贴板，本机应用就无法粘贴文件。
    // 离开 Claude 窗口后 15 秒内，只要剪贴板由本次 mstsc 提供且内容是文件，就恢复成复制时的本机原始列表。
    // 用户在本机另外复制了内容时，所有者已不是 mstsc，不会覆盖。
    void RestoreHostClipboard() {
        if (relayPhase!=0 || restoreItems==null) return;
        if (inApp) { leftAt=Environment.TickCount; return; }
        if (Environment.TickCount-leftAt>15000) { restoreItems=null; return; }
        if (!OwnedByClient()) return;
        uint desc=RegisterClipboardFormat("FileGroupDescriptorW");
        if (!IsClipboardFormatAvailable(15) && (desc==0 || !IsClipboardFormatAvailable(desc))) return; // 不是文件，例如刚在来宾复制了文本
        try {
            var list=new System.Collections.Specialized.StringCollection();
            list.AddRange(restoreItems);
            var data=new DataObject();
            data.SetFileDropList(list);
            data.SetData("ExcludeClipboardContentFromMonitorProcessing",new System.IO.MemoryStream(new byte[4]));
            Clipboard.SetDataObject(data,true,3,40);
        } catch {} // 剪贴板被占用时下次再试
    }
    // 工作区内的文件直接使用原文件，不复制；其他文件复制到 Input\Clipboard。全部就绪后才写清单。
    void StageFiles(string[] source,int gen,long limit) {
        const string share=@"__WORKSPACE__\";
        string name=DateTime.Now.ToString("yyyyMMdd-HHmmss-fff");
        string dir=System.IO.Path.Combine(share+@"Input\Clipboard",name);
        string manifest=share+@"Input\.clipboard";
        try {
            var items=new System.Collections.Generic.List<string>();
            var key=new StringBuilder();
            long size=0;
            foreach (string p in source) {
                if (String.IsNullOrEmpty(p) || !System.IO.File.Exists(p)) continue;
                items.Add(p);
                var info=new System.IO.FileInfo(p);
                key.Append(p).Append('|').Append(info.Length).Append('|').Append(info.LastWriteTimeUtc.Ticks).Append('\n');
                if (!p.StartsWith(share,StringComparison.OrdinalIgnoreCase)) size+=info.Length;
            }
            if (items.Count==0) throw new System.IO.IOException("没有可传送的文件，不支持文件夹");
            if (items.Count>100) throw new System.IO.IOException("文件超过 100 个");
            if (size>limit) throw new System.IO.IOException(limit<2147483648L ? "文件较大，等待按 Ctrl+V 传送" : "文件合计超过 2 GB");
            if (key.ToString()==stagedKey && StagedIntact(share+@"Input\",stagedName)) { // 同一批文件再次切换时不重复复制
                if (gen==relayGen) { relayName=stagedName; staging=false; }
                return;
            }
            var rel=new System.Collections.Generic.List<string>();
            foreach (string item in items) {
                if (gen!=relayGen) throw new System.IO.IOException(); // 已取消
                if (item.StartsWith(share,StringComparison.OrdinalIgnoreCase)) { rel.Add("/"+item.Substring(share.Length)); continue; }
                string leaf=System.IO.Path.GetFileName(item);
                System.IO.Directory.CreateDirectory(dir);
                for (int n=2;System.IO.File.Exists(System.IO.Path.Combine(dir,leaf));n++)
                    leaf=System.IO.Path.GetFileNameWithoutExtension(item)+" ("+n+")"+System.IO.Path.GetExtension(item);
                System.IO.File.Copy(item,System.IO.Path.Combine(dir,leaf));
                rel.Add(@"Clipboard\"+name+@"\"+leaf);
            }
            System.IO.Directory.CreateDirectory(manifest);
            string tmp=System.IO.Path.Combine(manifest,".tmp-"+name);
            System.IO.File.WriteAllLines(tmp,rel.ToArray(),new System.Text.UTF8Encoding(false));
            System.IO.File.Move(tmp,System.IO.Path.Combine(manifest,name+".txt"));
            if (gen==relayGen) { stagedName=name; stagedKey=key.ToString(); relayName=name; staging=false; }
        } catch (Exception ex) {
            try { if (System.IO.Directory.Exists(dir)) System.IO.Directory.Delete(dir,true); } catch {}
            if (gen==relayGen) { relayError=ex is System.IO.IOException && ex.InnerException==null && ex.Message.IndexOf(':')<0 ? ex.Message : "复制文件失败 "+ex.GetType().Name; staging=false; }
        }
    }
    static bool StagedIntact(string input,string name) {
        try {
            foreach (string line in System.IO.File.ReadAllLines(System.IO.Path.Combine(input+".clipboard",name+".txt")))
                if (line[0]!='/' && !System.IO.File.Exists(input+line)) return false;
            return true;
        } catch { return false; }
    }
    // 每次连接时清理本功能 7 天前的中转副本和清单。只处理本程序命名的项目，7 天内改动过的副本保留。
    static void CleanOldRelay() {
        DateTime limit=DateTime.Now.AddDays(-7);
        foreach (string sub in new string[]{"Clipboard","ClipboardGuest",".clipboard",".clipboard-guest"}) {
            try {
                var root=new System.IO.DirectoryInfo(System.IO.Path.Combine(@"__WORKSPACE__\Input",sub));
                if (!root.Exists) continue;
                var old=root.GetFileSystemInfos();
                Array.Sort(old,delegate(System.IO.FileSystemInfo a,System.IO.FileSystemInfo b) { return String.CompareOrdinal(a.Name,b.Name); }); // 从旧到新，避免旧清单短暂成为最新
                foreach (var item in old) {
                    try {
                        DateTime made;
                        if (!System.Text.RegularExpressions.Regex.IsMatch(item.Name,@"\A\d{8}-\d{6}-\d+(\.(txt|req|ack))?\z") || (item.Attributes&System.IO.FileAttributes.ReparsePoint)!=0 ||
                            !DateTime.TryParseExact(item.Name.Substring(0,15),"yyyyMMdd-HHmmss",System.Globalization.CultureInfo.InvariantCulture,System.Globalization.DateTimeStyles.None,out made) || made>=limit) continue;
                        var dir=item as System.IO.DirectoryInfo;
                        if (dir==null) { if (sub[0]=='.') item.Delete(); continue; }
                        if (sub[0]=='.') continue;
                        bool used=false;
                        foreach (var f in dir.GetFiles("*",System.IO.SearchOption.AllDirectories)) if (f.LastWriteTime>=limit) { used=true; break; }
                        if (!used) dir.Delete(true);
                    } catch {}
                }
            } catch {}
        }
    }
    // 来宾写出的最新文件清单（路径|时间）。没有清单返回空串。
    string GuestMark() {
        try {
            string dir=@"__WORKSPACE__\Input\.clipboard-guest";
            if (!System.IO.Directory.Exists(dir)) return "";
            string best=null; long ticks=0;
            foreach (string f in System.IO.Directory.GetFiles(dir,"*.txt")) {
                long t=System.IO.File.GetLastWriteTimeUtc(f).Ticks;
                if (best==null || t>ticks) { best=f; ticks=t; }
            }
            return best==null ? "" : best+"|"+ticks.ToString();
        } catch { return ""; }
    }
    // 来宾复制的文件经共享区 Input\ClipboardGuest 转成主机剪贴板里的真实文件（CF_HDROP），本机任何应用都能粘贴。
    void PickupGuestFiles() {
        try {
            string mark=GuestMark();
            if (mark.Length==0 || mark==guestSeen) return;
            string file=mark.Substring(0,mark.LastIndexOf('|'));
            var list=new System.Collections.Specialized.StringCollection();
            foreach (string line in System.IO.File.ReadAllLines(file)) {
                string rel=line.Trim();
                if (rel.Length==0 || rel.IndexOf("..",StringComparison.Ordinal)>=0 || rel.IndexOf(':')>=0 || rel.StartsWith("\\",StringComparison.Ordinal)) continue;
                string path=System.IO.Path.Combine(@"__WORKSPACE__",rel);
                if (System.IO.File.Exists(path)) list.Add(path);
            }
            guestSeen=mark;
            if (list.Count==0) return;
            var data=new DataObject();
            data.SetFileDropList(list);
            data.SetData("ExcludeClipboardContentFromMonitorProcessing",new System.IO.MemoryStream(new byte[4]));
            Clipboard.SetDataObject(data,true,3,40);
        } catch {}
    }
    void Tick(object sender,EventArgs e) {
        if (client.HasExited) { Application.ExitThread(); return; }
        PickupGuestFiles();
        HideBar(FindWindowEx(IntPtr.Zero,IntPtr.Zero,null,"TF_FloatingLangBar_WndTitle"));
        IntPtr w=GetForegroundWindow();
        bool rail=IsRail(w);
        bool before=inApp;
        if (w!=IntPtr.Zero) inApp=rail; // 切换窗口的瞬间可能没有前台窗口，保持原状态
        if (inApp && !before) { relayTried=false; if (!OwnedByClient()) restoreItems=null; }
        if (rail && relayPhase==0 && !relayTried && restoreItems==null && IsClipboardFormatAvailable(15) && !OwnedByClient()) {
            relayTried=true; relayTarget=w;
            StartFileRelay(false);
        }
        StepFileRelay();
        RestoreHostClipboard();
        // 只在该连接的 RemoteApp 窗口位于前台时申请快捷键，不监听其他按键。
        if (rail && !registered) registered=RegisterHotKey(Handle,1,0x4003,(uint)Keys.I) || RegisterHotKey(Handle,1,0x4003,(uint)Keys.F8);
        if (!rail && registered) { UnregisterHotKey(Handle,1); registered=false; }
        if (queued) {
            if (w!=Handle) queued=false;
            else if (ModifierKeys==Keys.None) { queued=false; PasteDraft(); }
            return;
        }
        if (pending==0) return;
        uint ticket=pending;
        pending=0;
        // 只发送固定的粘贴组合键。目标或剪贴板已变时保留草稿，绝不自动回车。
        if (rail && w==target && ModifierKeys==Keys.None && ticket==GetClipboardSequenceNumber() && GetForegroundWindow()==target) {
            try { SendKeys.SendWait("^v"); input.Clear(); Text="Claude Desktop  ·  本机输入法"; return; } catch {}
        }
        Text="焦点或剪贴板已变，自动粘贴已取消，草稿已保留";
        if (GetForegroundWindow()==target && IsRail(target)) { Show(); Activate(); input.Focus(); }
    }
    public static void Run(Process p) {
        using (var form=new ClaudeLocalIme(p))
        using (var timer=new Timer { Interval=200 }) {
            System.Threading.ThreadPool.QueueUserWorkItem(delegate { CleanOldRelay(); });
            Record("正在值守");
            timer.Tick+=form.Tick;
            timer.Start();
            WinEvent shown=delegate(IntPtr hook,uint ev,IntPtr h,int obj,int child,uint thread,uint time) { if (obj==0 && child==0) form.HideBar(h); };
            IntPtr watch=SetWinEventHook(0x8002,0x8002,IntPtr.Zero,shown,(uint)p.Id,0,0); // EVENT_OBJECT_SHOW
            IntPtr keys=SetWindowsHookEx(13,form.keyHook,GetModuleHandle(null),0); // WH_KEYBOARD_LL
            try { Application.Run(); }
            finally { if (keys!=IntPtr.Zero) UnhookWindowsHookEx(keys); if (watch!=IntPtr.Zero) UnhookWinEvent(watch); GC.KeepAlive(shown); if (form.registered && form.IsHandleCreated) UnregisterHotKey(form.Handle,1); }
        }
    }
}
'@
    $imeSource=$imeSource.Replace('__WORKSPACE__',$Workspace)
    Add-Type -ReferencedAssemblies 'System.Windows.Forms.dll','System.Drawing.dll' -ErrorAction Stop -TypeDefinition $imeSource
    [ClaudeLocalIme]::Run($ClientProcess)
}

# Claude 关闭窗口后留在托盘，原 mstsc 随之隐藏但仍占用会话，再连一次就会出现“已建立了另一个连接”。
# 窗口还在时直接切回并返回 $true，否则结束残留的客户端后再连接，来宾中的 Claude 继续运行。
function Resume-ClaudeRemoteApp([string]$VmId) {
    if (!(Get-Process -Name mstsc -ErrorAction SilentlyContinue)) { return $false }
    $mine=[Diagnostics.Process]::GetCurrentProcess().SessionId
    $rdp='\\ClaudeSetup5\\RemoteApp\\ClaudeDesk-'+$VmId+'-[0-9A-F]{12}\.rdp'
    $old=@(Get-CimInstance Win32_Process -Filter "Name='mstsc.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.SessionId -eq $mine -and $_.CommandLine -match $rdp } |
        ForEach-Object { Get-Process -Id $_.ProcessId -ErrorAction SilentlyContinue } | Where-Object ProcessName -eq 'mstsc')
    if (!$old.Count) { return $false }
    Add-Type -ErrorAction Stop -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class ClaudeRemoteClient {
    delegate bool Visit(IntPtr h,IntPtr data);
    [DllImport("user32.dll")] static extern bool EnumWindows(Visit visit,IntPtr data);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] static extern bool IsIconic(IntPtr h);
    [DllImport("user32.dll")] static extern bool ShowWindowAsync(IntPtr h,int command);
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h,out uint pid);
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern int GetClassName(IntPtr h,StringBuilder name,int size);
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern int GetWindowText(IntPtr h,StringBuilder name,int size);
    // 只有 Claude 窗口可见且没有断线提示等对话框时，才算仍可使用。
    public static bool Show(int client) {
        IntPtr found=IntPtr.Zero;
        bool dialog=false;
        EnumWindows(delegate(IntPtr h,IntPtr data) {
            uint pid;
            if (!IsWindowVisible(h) || GetWindowThreadProcessId(h,out pid)==0 || pid!=client) return true;
            var type=new StringBuilder(80);
            var title=new StringBuilder(256);
            GetClassName(h,type,type.Capacity);
            GetWindowText(h,title,title.Capacity);
            if (type.ToString()=="#32770") dialog=true;
            else if (found==IntPtr.Zero && type.ToString().StartsWith("RAIL_WINDOW",StringComparison.Ordinal) &&
                title.ToString().IndexOf("Claude",StringComparison.OrdinalIgnoreCase)>=0) found=h;
            return true;
        },IntPtr.Zero);
        if (found==IntPtr.Zero || dialog) return false;
        if (IsIconic(found)) ShowWindowAsync(found,9);
        SetForegroundWindow(found);
        return true;
    }
}
'@
    if ($old.Count -eq 1 -and [ClaudeRemoteClient]::Show($old[0].Id)) { return $true }
    foreach ($p in $old) {
        try { $p.Kill(); [void]$p.WaitForExit(2000) }
        catch { if (!$p.HasExited) { throw '旧的远程连接未能关闭，请在任务管理器中结束“远程桌面连接”后重试。' } }
    }
    Start-Sleep -Milliseconds 300 # 等来宾登记断开。
    return $false
}

function Open-ClaudeRemoteApp([string]$Target) {
    if ($Guest -or $Target -notmatch ('\A'+$script:RemoteTargetPattern+'\z')) { throw '请从主机重新运行 10 → 1 创建 RemoteApp 快捷方式。' }
    $vmId,$mac,$account=$Target -split '\|'
    $client=Join-Path ([Environment]::SystemDirectory) 'mstsc.exe'
    if (![IO.File]::Exists($client)) { throw '主机缺少 Windows 远程桌面连接客户端 mstsc.exe。' }
    if (Resume-ClaudeRemoteApp $vmId) { return }
    # 热启动无需提权或进入来宾。仅在端口尚未就绪时请求主机核验并启动原虚拟机。
    if (!(Test-ClaudeRemoteEndpoint $mac)) {
        if ((Start-Self 'BootRemoteApp' -AsAdmin) -ne 0) { throw '无法启动已绑定的虚拟机，请核对主机权限、虚拟机状态和安装记录。' }
        if (!(Test-ClaudeRemoteEndpoint $mac 90)) { throw '等待 RemoteApp 超时，请用 10 → 1 检查发布和专用网络。' }
    }
    # 固定目标、固定别名，不传密码或任意命令，不关闭证书验证与 NLA。
    # Hyper-V 内部直连。新建客户端连接，跳过网络和带宽探测，不读旧的磁盘位图缓存。
    # 本机处理 Win+空格。选用来宾输入法时显示远端语言栏，避免本机语言同步覆盖选择。
    $localText=[int](!$GuestIme)
    $guestBar=[int][bool]$GuestIme
    $content=@"
full address:s:192.168.247.2:3389
username:s:$account
remoteapplicationmode:i:1
remoteapplicationprogram:s:||CS5Claude
remoteapplicationname:s:Claude Desktop
remoteapplicationcmdline:s:
alternate shell:s:rdpinit.exe
authentication level:i:2
enablecredsspsupport:i:1
negotiate security layer:i:1
gatewayusagemethod:i:0
disableconnectionsharing:i:1
autoreconnection enabled:i:1
connection type:i:6
networkautodetect:i:0
bandwidthautodetect:i:0
session bpp:i:32
allow font smoothing:i:1
smart sizing:i:0
compression:i:1
bitmapcachepersistenable:i:0
keyboardhook:i:0
redirecttextprocessing:i:$localText
disableseamlesslanguagebar:i:$guestBar
redirectclipboard:i:1
redirectprinters:i:0
redirectsmartcards:i:0
redirectcomports:i:0
redirectdrives:i:0
drivestoredirect:s:
devicestoredirect:s:
audiocapturemode:i:0
audiomode:i:2
"@
    $dir=Join-Path $env:LOCALAPPDATA 'ClaudeSetup5\RemoteApp'
    New-PlainFolder $dir
    $bytes=[Text.Encoding]::Unicode.GetBytes([char]0xfeff+$content+"`r`n")
    $sha=[Security.Cryptography.SHA256]::Create()
    try { $hash=[BitConverter]::ToString($sha.ComputeHash($bytes)).Replace('-','') }
    finally { $sha.Dispose() }
    $path=Join-Path $dir ("ClaudeDesk-"+$vmId+'-'+$hash.Substring(0,12)+'.rdp')
    if (![IO.File]::Exists($path)) {
        $file=[IO.File]::Open($path,'CreateNew','Write','None')
        try { $file.Write($bytes,0,$bytes.Length) } finally { $file.Dispose() }
    }
    if (([IO.File]::GetAttributes($path) -band 1040) -or (Get-FileHash -LiteralPath $path).Hash -ine $hash) {
        throw "RemoteApp 连接文件已改变，未打开。请核对 $path"
    }
    $process=Start-Process -FilePath $client -ArgumentList ('"'+$path+'"') -ErrorAction Stop -PassThru
    Watch-ClaudeRemoteApp $process
    return $process
}

function Test-ClaudeShortcutArgs([string]$Prefix,[string]$Arguments) {
    return ($Arguments -ieq ($Prefix+' -Action OpenVMClaude') -or
        $Arguments -match ('\A(?:-WindowStyle Hidden )?'+[regex]::Escape($Prefix)+' -Action OpenRemoteApp -ExtraArgs "'+$script:RemoteTargetPattern+'"(?: -GuestIme)?\z'))
}
function Show-ClaudeShortcutMenu {
    Write-Info '创建快捷方式'
    Write-Info '  1  单窗口，使用本机输入法'
    Write-Info '  2  单窗口，使用虚拟机输入法（清风优先，其它第三方未测试）'
    Write-Info '  3  完整桌面（增强会话）'
    Write-Info '维护'
    Write-Info '  4  检查连接与输入法'
    Write-Info '  5  撤销单窗口发布'
    Write-Info '  0  返回'
    switch (([string](Read-Host '选择编号')).Trim()) {
        '1' { New-DesktopShortcut -RemoteApp }
        '2' { New-DesktopShortcut -RemoteApp -UseGuestIme }
        '3' { New-DesktopShortcut; Invoke-ActionCore 'OpenVMClaude' } # 与双击快捷方式相同，创建后立即连接并打开 Claude。
        '4' { Show-ClaudeRemoteAppSession }
        '5' { Set-ClaudeRemoteApp -Remove }
    }
}

function Show-ClaudeShortcutError([string]$Message) {
    Add-Type -AssemblyName System.Windows.Forms
    [void][Windows.Forms.MessageBox]::Show($Message,'Claude Desktop（虚拟机）','OK','Warning')
}
function New-DesktopShortcut([switch]$RemoteApp,[switch]$UseGuestIme) {
    $desktop = [Environment]::GetFolderPath('Desktop')
    if (-not $desktop) { throw '找不到桌面文件夹。' }
    $exe = Get-PowerShellExe
    Assert-PlainPath $desktop
    if (Test-IsUnder $desktop $Workspace) { throw '请勿把具有管理权限的入口写入共享区。' }
    $name = if ($Guest) { 'Claude 管理菜单.lnk' } else { 'Claude Desktop（虚拟机）.lnk' }
    $lnkPath = Join-Path $desktop $name
    $prefix = '-NoProfile -ExecutionPolicy Bypass -File "'+$PSCommandPath+'"'
    $vmArgs = $prefix+' -Action OpenVMClaude'
    $tempPath = Join-Path $desktop (([guid]::NewGuid().ToString('N'))+'.lnk')
    $shell = New-Object -ComObject WScript.Shell
    $priorId=$null
    try {
        if (Test-Path -LiteralPath $lnkPath) {
            $priorId=Get-EntryIdentity $lnkPath $false
            $previous = $shell.CreateShortcut($lnkPath)
            if (!$Guest) {
                if ($previous.TargetPath -ine $exe -or $previous.WorkingDirectory -ine $ScriptDir -or !(Test-ClaudeShortcutArgs $prefix $previous.Arguments)) {
                    throw '同名快捷方式不属于当前脚本，已保留原文件。'
                }
            } elseif ($previous.Arguments -notmatch '(?i)-File\s+"[^"]*\\ClaudeSetup(?:_[\d.]+)?\.ps1"') { throw '同名快捷方式并非本工具，请先核对。' }
        }
        if ($RemoteApp -and !$Guest) {
            $target=Set-ClaudeRemoteApp -UseGuestIme:$UseGuestIme
            if ((Test-Path -LiteralPath $lnkPath) -ne [bool]$priorId -or ($priorId -and (Get-EntryIdentity $lnkPath $false) -cne $priorId)) {
                throw '发布期间桌面快捷方式已改变，已保留原文件。可用 10 → 5 撤销来宾发布。'
            }
            $vmArgs='-WindowStyle Hidden '+$prefix+' -Action OpenRemoteApp -ExtraArgs "'+$target+'"'
            if ($UseGuestIme) { $vmArgs+=' -GuestIme' }
        }
        $lnk = $shell.CreateShortcut($tempPath)
        $lnk.TargetPath = $exe
        $lnk.WorkingDirectory = $ScriptDir
        if ($Guest) {
            $lnk.Arguments = ('-NoProfile -ExecutionPolicy Bypass -File "{0}" -Profile "{1}" -Guest' -f $PSCommandPath,$ClaudeProfile)
            if ($ConfigDir) { $lnk.Arguments += (' -ConfigDir "{0}"' -f (Resolve-FromScriptDir $ConfigDir)) }
            if ($Source) { $lnk.Arguments += (' -Source "{0}"' -f (Resolve-FromScriptDir $Source)) }
            if ($NativeSetup) { $lnk.Arguments += ' -NativeSetup' }
            $lnk.IconLocation = "$exe,0"
            $lnk.Description = 'Claude Desktop 安装、第三方中转设置与 Cowork 虚拟机管理'
        } elseif ($RemoteApp) {
            $lnk.Arguments = $vmArgs
            $lnk.WindowStyle = 7
            $lnk.IconLocation = "$env:windir\System32\mstsc.exe,0"
            $mode=if ($UseGuestIme) { '虚拟机语言栏' } else { '本机输入优先' }
            $lnk.Description = "Claude Desktop | $mode | Ctrl+Alt+I 本机输入框"
        } else {
            $lnk.Arguments = $vmArgs
            $lnk.WindowStyle = 7
            $lnk.IconLocation = "$env:windir\System32\vmconnect.exe,0"
            $lnk.Description = '通过 Hyper-V 增强会话打开 ClaudeDesk 中的 Claude Desktop'
        }
        $lnk.Save()
        if ([IO.File]::Exists($lnkPath)) { [IO.File]::Replace($tempPath,$lnkPath,[System.Management.Automation.Language.NullString]::Value) }
        else { [IO.File]::Move($tempPath,$lnkPath) }
    } finally {
        [void][Runtime.InteropServices.Marshal]::ReleaseComObject($shell)
    }
    # 由脚本入口统一申请 UAC，避免直接按字节重写已存在的快捷方式。
    Write-Ok "已创建桌面快捷方式：$lnkPath"
    if ($RemoteApp -and !$Guest) { Write-Info '请先断开现有 VMConnect。双击快捷方式后按 Windows 提示登录，失败时不会改开完整桌面。' }
    elseif (!$Guest) { Write-Info '双击可直连，在 VMConnect 内最大化 Claude。请保留主机脚本的名称和位置。' }
}

# 只查询本 Windows 实例、当前用户。单独存在的磁盘或配置不能证明 Claude 仍在安装状态。
function Get-DesktopRegistration {
    try {
        $pkg = Get-InstalledClaude -Strict
        if (!$pkg) { return [pscustomobject]@{Package=$null;Ready=$false;Text='当前用户未安装 MSIX'} }
        if ([string]$pkg.Status -ne 'Ok' -or !$pkg.InstallLocation) {
            return [pscustomobject]@{Package=$pkg;Ready=$false;Text='程序包状态异常，请运行 7'}
        }
        $real=Get-PackageRealLocation $pkg
        if (!(Test-OnSystemDrive $real) -or (Get-PkgDataRedirect)) {
            return [pscustomobject]@{Package=$pkg;Ready=$false;Text='非标准 C 盘安装，请运行 7'}
        }
        return [pscustomobject]@{Package=$pkg;Ready=$true;Text="已安装 $($pkg.Version)"}
    } catch { return [pscustomobject]@{Package=$null;Ready=$false;Text='无法核实当前用户的程序包注册'} }
}

function Show-ResidualStatus {
    # 缺包时仅列目录，不读网关密钥、配置正文或挂载状态。
    Write-Step 'C 盘本地数据目录（仅检查路径，不代表功能可用）'
    $seen = $false
    try {
        foreach ($p in @(Get-CleanRoots -Both)) {
            try {
                if (Test-PlainDirectory $p) { Write-Info "仍有目录 $p"; $seen = $true }
            } catch { $seen=$true; Write-Note "未展开 $p。$($_.Exception.Message)" }
        }
        if (!$seen) { Write-Info '未发现上述默认数据目录。' }
        else { Write-Info '可在菜单 8 预检清理范围。已保护的目录可能继续存在。' }
    } catch { Write-Note $_.Exception.Message }
}

function Get-StepTags {
    $tags = @{}
    $state = Get-DesktopRegistration
    if (!$state.Ready) {
        $tags['1'] = @($state.Text,'Yellow')
        return $tags
    }
    $tags['1'] = @($state.Text,'Green')
    if ($ClaudeProfile -eq 'Claude-3p') {
        if (Test-GatewayConfigured) { $tags['2'] = @('已检测到 Gateway 配置','Green') }
        else { $tags['2'] = @('可用 2 → 4 诊断','Yellow') }
    }
    try {
        $vms = @(Get-VmItems -Quiet)
        if ($vms.Count -eq 1 -and $vms[0].DiskCount) { $tags['4'] = @('检测到磁盘，运行 4 验收','Yellow') }
        elseif ($vms.Count -gt 1) { $tags['4'] = @('检测到多个目录，请用 7 核查','Yellow') }
    } catch { $tags['4'] = @('磁盘路径待核查，请运行 7','Yellow') }
    if (!$Guest -and $tags['4']) { $tags['4'][0]='本机：'+$tags['4'][0] }
    return $tags
}


# 1 → 4。官方固定地址会跳转到最新离线包，跳转地址里带版本号，因此只读跳转头即可检查更新。
function ConvertTo-FullVersion([version]$V) {
    return [version]::new($V.Major,$V.Minor,[Math]::Max(0,$V.Build),[Math]::Max(0,$V.Revision))
}
function Open-ClaudeUrl([string]$Url,$Proxy,[long]$From=0,[switch]$HeadOnly) {
    $request=[Net.HttpWebRequest][Net.WebRequest]::Create($Url)
    $request.UserAgent="ClaudeSetup/$script:SetupVersion"
    $request.AllowAutoRedirect=!$HeadOnly
    $request.Timeout=30000
    $request.ReadWriteTimeout=60000
    if ($Proxy) { $request.Proxy=$Proxy } # 未指定时使用 Windows 系统代理。
    if ($From -gt 0) { $request.AddRange($From) }
    return $request.GetResponse()
}
function Get-ClaudeLatestUrl {
    $arch=if ((Get-OsArch) -eq 'arm64') { 'arm64' } else { 'x64' }
    return "https://claude.ai/api/desktop/win32/$arch/offline/latest/redirect"
}
function Get-ClaudeLatest {
    # 官方说明：claude.ai 可能对脚本返回 403，脚本应改用 api.anthropic.com。浏览器手动下载仍用原地址。
    $url=(Get-ClaudeLatestUrl).Replace('https://claude.ai/','https://api.anthropic.com/')
    $proxy=$null
    $reply=$null
    try { $reply=Open-ClaudeUrl $url $null -HeadOnly }
    catch {
        $web=$_.Exception.GetBaseException() -as [Net.WebException]
        if ($web -and $web.Response) {
            $code=[int]$web.Response.StatusCode
            $web.Response.Dispose()
            throw "官方更新地址返回 HTTP $code。"
        }
        # 只有完全连不上时，才改用本机已有的 10808 代理。
        try { Assert-HttpProxy '127.0.0.1' 10808 } catch { throw '无法连接官方更新地址，请检查网络或 Windows 系统代理。' }
        $proxy=[Net.WebProxy]::new('http://127.0.0.1:10808')
        try { $reply=Open-ClaudeUrl $url $proxy -HeadOnly }
        catch { throw "通过本机代理访问官方更新地址失败。$($_.Exception.GetBaseException().Message)" }
    }
    try { $code=[int]$reply.StatusCode; $location=[string]$reply.Headers['Location'] } finally { $reply.Dispose() }
    if ($code -notin 301,302,303,307,308 -or !$location) { throw "官方更新地址未返回下载位置（HTTP $code）。" }
    $target=[uri]::new([uri]$url,$location)
    if ($target.Scheme -ne 'https' -or $target.Host -notmatch '(?:\A|\.)(?:claude\.ai|anthropic\.com)\z') { throw "下载位置不是 Anthropic 官方域名，已停止：$($target.Host)" }
    $found=@([regex]::Matches($target.AbsolutePath,'(?<![0-9.])[0-9]+\.[0-9]+\.[0-9]+(?:\.[0-9]+)?(?![0-9])') | ForEach-Object Value)
    if (!$found.Count) { throw '下载位置中没有版本号，官方格式可能已改变。' }
    [pscustomobject]@{Version=(ConvertTo-FullVersion $found[-1]);Text=$found[-1];Url=$target.AbsoluteUri;Proxy=$proxy;Path=''}
}
# 下载到脚本目录。断线自动续传，未完成的文件以 .partial 结尾，不会被当成安装包。
function Save-ClaudePackage($Latest) {
    if ($Latest.Path) { return $Latest.Path }
    foreach ($f in @(Get-ChildItem -LiteralPath $ScriptDir -File -Force | Where-Object Extension -ieq '.msix')) {
        try { $m=Read-MsixIdentity $f.FullName } catch { continue }
        if ($m.Name -eq $PkgName -and $m.Arch -in (Get-OsArch),'neutral' -and (ConvertTo-FullVersion $m.Version) -eq $Latest.Version) { Write-Ok "已有最新安装包 $($f.Name)，不重复下载。"; return $f.FullName }
    }
    $arch=if ((Get-OsArch) -eq 'arm64') { 'arm64' } else { 'x64' }
    $path=Join-Path $ScriptDir "Claude-offline-win32-$arch-$($Latest.Text).msix"
    if (Test-Path -LiteralPath $path) { throw "已有同名文件但无法识别为该版本，请移走后重试：$path" }
    $part="$path.partial"
    Write-Step "下载 Claude Desktop $($Latest.Text) 离线包（有好几 GB，中断后重新运行可续传）"
    $total=-1L
    $stall=0
    while ($true) {
        $have=if ([IO.File]::Exists($part)) { ([IO.FileInfo]$part).Length } else { 0L }
        if ($total -gt 0 -and $have -ge $total) { break }
        $reply=$in=$out=$null
        try {
            $reply=Open-ClaudeUrl $Latest.Url $Latest.Proxy $have
            if ($reply.ResponseUri.Scheme -ne 'https' -or $reply.ResponseUri.Host -notmatch '(?:\A|\.)(?:claude\.ai|anthropic\.com)\z') { throw [InvalidOperationException]::new('下载被转到非官方域名，已停止。') }
            $resume=$have -gt 0 -and [int]$reply.StatusCode -eq 206
            if (!$resume) { $have=0L }
            if ($reply.ContentLength -le 0) { throw [InvalidOperationException]::new('服务器未返回文件大小。') }
            $total=$have+$reply.ContentLength
            if ([IO.DriveInfo]::new($ScriptDir.Substring(0,2)).AvailableFreeSpace -lt ($total-$have+1GB)) { throw [InvalidOperationException]::new("脚本所在磁盘空间不足，还需 $(Format-GB ($total-$have+1GB))。") }
            $in=$reply.GetResponseStream()
            $out=[IO.File]::Open($part,$(if ($resume) { [IO.FileMode]::Append } else { [IO.FileMode]::Create }),[IO.FileAccess]::Write,[IO.FileShare]::Read)
            $buffer=[byte[]]::new(1MB)
            $clock=[Diagnostics.Stopwatch]::StartNew()
            while (($n=$in.Read($buffer,0,$buffer.Length)) -gt 0) {
                $out.Write($buffer,0,$n)
                $have+=$n
                $stall=0
                if ($clock.ElapsedMilliseconds -ge 1000) {
                    Write-Progress -Activity '下载 Claude Desktop' -Status "$(Format-GB $have) / $(Format-GB $total)" -PercentComplete ([Math]::Min(100,[int](100*$have/$total)))
                    $clock.Restart()
                }
            }
            if ($have -lt $total) { throw [IO.IOException]::new('服务器提前结束了传输。') }
        } catch {
            $why=$_.Exception.GetBaseException()
            $web=$why -as [Net.WebException]
            $code=if ($web -and $web.Response) { [int]$web.Response.StatusCode } else { 0 }
            $range=if ($code -eq 416) { [string]$web.Response.Headers['Content-Range'] } else { '' }
            if ($web -and $web.Response) { $web.Response.Dispose() }
            if ($range -eq "bytes */$have") { $total=$have; continue } # 上次已下载完整，只是没有改名。
            if ($code -eq 404) { throw '新版本已公布，但离线包还没有上线。请稍后重试。' }
            if ($code -eq 416) { if ($out) { $out.Dispose(); $out=$null }; [IO.File]::Delete($part) }
            elseif ($why -is [InvalidOperationException] -and !$web) { throw $why.Message }
            elseif ($code -in 401,403) { throw "服务器拒绝下载（HTTP $code）。" }
            if (++$stall -ge 6) { throw "下载多次中断，已保留进度，稍后重新运行 1 → 4 可续传。$($why.Message)" }
            Write-Note "下载中断，5 秒后自动续传（第 $stall 次）。"
            Start-Sleep -Seconds 5
        } finally {
            if ($out) { $out.Dispose() }
            if ($in) { $in.Dispose() }
            if ($reply) { $reply.Dispose() }
            Write-Progress -Activity '下载 Claude Desktop' -Completed
        }
    }
    try { $m=Read-MsixIdentity $part }
    catch { [IO.File]::Delete($part); throw '下载的文件不完整或已损坏，已删除，请重试。' }
    if ($m.Name -ne $PkgName -or $m.Arch -notin (Get-OsArch),'neutral' -or (ConvertTo-FullVersion $m.Version) -ne $Latest.Version) { throw "下载内容与预期版本不符，未安装。请核对 $part" }
    [IO.File]::Move($part,$path)
    Write-Ok "已下载 $path"
    return $path
}
function Get-GuestClaudeVersion($Session) {
    $v=Invoke-Command -Session $Session -ArgumentList $PkgFamily -ErrorAction Stop -ScriptBlock {
        param($family)
        Get-AppxPackage -Name Claude | Where-Object PackageFamilyName -eq $family | ForEach-Object { [string]$_.Version }
    }
    if ($v) { return (@($v) | ForEach-Object { ConvertTo-FullVersion $_ } | Sort-Object -Descending | Select-Object -First 1) }
}
function Update-GuestClaude($Session,[string]$Path) {
    Assert-LocalInput $Path
    $m=Read-MsixIdentity $Path
    if ($m.Arch -notin 'x64','neutral' -or $m.Publisher -notmatch 'Anthropic' -or (Test-IsUnder $Path $Workspace)) { throw '请在共享区外准备正确的 x64 MSIX。' }
    $m | Add-Member -NotePropertyName SHA256 -NotePropertyValue (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
    Test-MsixSignature $Path
    if (!(Stop-GuestClaude $Session)) { throw '已取消，虚拟机未更新。' }
    Write-Info '正在把安装包传入虚拟机，文件较大，请耐心等待。'
    Install-GuestTools $Session $m
    Assert-GuestScript $Session
    if (!(Stop-GuestClaude $Session)) { throw '已取消，虚拟机未更新。' } # 传输期间可能又被打开。
    Invoke-Command -Session $Session -ErrorAction Stop -ScriptBlock {
        & "$env:windir\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -NonInteractive -ExecutionPolicy Bypass -File 'C:\ProgramData\ClaudeSetup5\ClaudeSetup.ps1' -Guest -Action Install | Out-Host
        if ($LASTEXITCODE -eq 3010) { Write-Host '    请重启虚拟机内的 Windows 后再使用。' }
        elseif ($LASTEXITCODE -ne 0) { throw '虚拟机内更新未通过，请查看上方原因。' }
    }
    if ((Get-GuestClaudeVersion $Session) -lt (ConvertTo-FullVersion $m.Version)) { throw '更新后虚拟机内的版本仍低于安装包。' }
}
function Invoke-ClaudeUpdate {
    Write-Step '程序更新'
    Write-Info '正在检查官方最新版本。'
    $online=$true
    try { $latest=Get-ClaudeLatest }
    catch {
        $online=$false
        Write-Note "未能自动检查更新。$($_.Exception.Message)"
        try {
            $m=Find-Msix
            $latest=[pscustomobject]@{Version=(ConvertTo-FullVersion $m.Version);Text=[string]$m.Version;Url='';Proxy=$null;Path=$m.Path}
            Write-Note "改用脚本文件夹中的安装包 $($m.Version)，它不一定是最新版本。"
        } catch { $latest=$null }
    }
    $s=$null
    $native=$guestVersion=$null
    $failed=@()
    $updated=$false
    try {
        if ($latest) {
            Write-Info "$(if ($online) { '最新版本' } else { '安装包  ' })  $($latest.Version)"
            $pkg=Get-InstalledClaude
            if ($pkg) { $native=ConvertTo-FullVersion $pkg.Version; Write-Info "本机      $native" } else { Write-Info '本机      未安装' }
            if ((Get-Module -ListAvailable -Name Hyper-V) -and (Test-Path -LiteralPath 'D:\')) {
                try {
                    Import-Module Hyper-V -ErrorAction Stop
                    $vm=Get-ManagedVM -SkipMedia -Optional
                    if ($vm -and $vm.State -eq 'Off' -and (Read-Host '虚拟机未启动。1 启动并一起检查 / 0 只检查本机') -ceq '1') { $vm=Start-ClaudeVM -RemoteApp }
                    if ($vm -and $vm.State -eq 'Running') {
                        $s=Open-GuestSession $vm -AutoBind
                        $guestVersion=Get-GuestClaudeVersion $s
                        Write-Info "虚拟机    $(if ($guestVersion) { $guestVersion } else { '未安装' })"
                    } elseif ($vm) { Write-Info '虚拟机    未启动，本次不检查' }
                } catch { Write-Note "本次未检查虚拟机。$($_.Exception.Message)" }
            }
            $doNative=$native -and $native -lt $latest.Version
            $doGuest=$guestVersion -and $guestVersion -lt $latest.Version
            if (!$native -and !$guestVersion) { Write-Info '没有找到可更新的 Claude Desktop。首次安装请用 1 → 2（虚拟机）或 1 → 3（本机）。'; return }
            if ($doNative -or $doGuest) {
                $where=if ($doNative -and $doGuest) { '本机和虚拟机' } elseif ($doNative) { '本机' } else { '虚拟机' }
                if ((Read-Host "$where 可更新到 $($latest.Version)，请先保存 Claude 中的工作。1 自动下载并安装 / 0 取消") -cne '1') { Write-Info '已取消，未做更改。'; return }
                $file=$null
                try { $file=Save-ClaudePackage $latest }
                catch { Write-Note "自动下载未完成。$($_.Exception.Message)"; $failed+='下载' }
                if ($file -and $doNative) {
                    $keep=$script:MsixPath
                    try { $script:MsixPath=$file; Invoke-Install; $updated=$true; Write-Ok "本机已更新到 $($latest.Version)。" }
                    catch { Write-Note "本机未更新。$($_.Exception.Message)"; $failed+='本机' }
                    finally { $script:MsixPath=$keep }
                }
                if ($file -and $doGuest) {
                    try { Update-GuestClaude $s $file; $updated=$true; Write-Ok "虚拟机已更新到 $($latest.Version)。" }
                    catch { Write-Note "虚拟机未更新。$($_.Exception.Message)"; $failed+='虚拟机' }
                }
            } elseif ($online) { Write-Ok '已检查的 Claude Desktop 都是最新版本，不需要更新。' }
            else { Write-Info '已安装的版本不低于脚本文件夹中的安装包。' }
        }
    } finally { if ($s) { Remove-PSSession $s -ErrorAction SilentlyContinue } }
    if ((!$online -and !$updated) -or $failed -contains '下载') {
        $url=Get-ClaudeLatestUrl
        Write-Info "可以手动下载：用浏览器打开 $url"
        Write-Info "把下载的 .msix 放进 $ScriptDir，再运行 1 → 4。"
        if ((Read-Host '1 现在用浏览器打开 / 0 跳过') -ceq '1') { Start-Process -FilePath 'explorer.exe' -ArgumentList ('"'+$url+'"') }
        return
    }
    if ($failed.Count) { throw "以下项目未更新：$($failed -join '、')。请处理上方原因后重新运行 1 → 4，已下载的安装包会直接使用。" }
    Write-Note '模型名称不随程序更新。如需使用最新模型，请进入“设置中转”选 1 正式设置，脚本会重新检测并更新模型列表。'
    if ((Read-Host '1 现在进入设置中转 / 0 返回') -ceq '1') { Invoke-GatewayMenuTarget GuestSetupMenu }
}

# 1 → 5。重装主机系统后，虚拟机文件仍在 D 盘，但 Hyper-V 登记、虚拟 TPM 证书和账户绑定记录已随旧系统丢失。
# 每一步先核对现状，已完成的会跳过，中断后可重新运行。不新建、不移动、不删除虚拟磁盘。
function Find-LostClaudeVM {
    $root=Split-Path $HvRoot -Parent
    Write-Step "搜索可恢复的虚拟机   $root"
    if (!(Test-Path -LiteralPath $root -PathType Container)) { throw "没有找到目录 $root。" }
    $all=@(Get-ChildItem -LiteralPath $root -Recurse -File -Force -ErrorAction SilentlyContinue)
    $configs=@($all | Where-Object { $_.Extension -ieq '.vmcx' -and $_.BaseName -match '\A[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}\z' -and !(Test-IsUnder $_.FullName "$HvRoot\Checkpoints") })
    foreach ($f in $all | Where-Object Extension -in '.vhdx','.avhdx') { Write-Info "磁盘  $($f.FullName)  $(Format-GB $f.Length)" }
    if (!$configs.Count) { throw '没有找到虚拟机配置文件（.vmcx），无法重新注册。请保留磁盘文件，它仍可能用于新建虚拟机或取出资料。' }
    $good=@()
    foreach ($f in $configs) {
        Write-Info "配置  $($f.FullName)"
        if (!(Test-IsUnder $f.FullName $HvRoot)) { Write-Note "不在 $HvRoot 中，不能直接注册。如确认是原来的虚拟机，请把整个文件夹移回并改回原名。"; continue }
        try {
            $report=Compare-VM -Path $f.FullName -Register -ErrorAction Stop
            if ($report.VM.Name -ceq $HvName -and $report.VM.Id -eq [guid]$f.BaseName -and $report.VM.Notes -ceq ('ClaudeSetup/5 '+$report.VM.Id)) {
                Write-Ok "可以恢复  $HvName  $($report.VM.Id)"
                $good+=$report
            } else { Write-Note "不是本脚本创建完成的 $HvName，已跳过。" }
        } catch { Write-Note "无法读取。$($_.Exception.Message)" }
    }
    if ($good.Count -ne 1) { throw "需要恰好一台可恢复的虚拟机，当前找到 $($good.Count) 台，未做更改。" }
    if (!(Test-Path -LiteralPath $OsDisk -PathType Leaf)) { throw "系统盘不存在：$OsDisk" }
    return $good[0]
}
function Backup-LostClaudeVM {
    $size=(Get-PlainFiles $HvRoot | Measure-Object Length -Sum).Sum
    $choice=([string](Read-Host "注册前备份到 D:\Claude\Backups。1 完整备份（约 $(Format-GB $size)）/ 2 只备份配置（已有完整备份时）/ 0 取消")).Trim()
    if ($choice -notin '1','2') { return $false }
    $from=if ($choice -eq '1') { $HvRoot } else { "$HvRoot\Config" }
    if ($choice -eq '1' -and (Get-PSDrive D).Free -lt ($size+5GB)) { throw 'D 盘空间不足，无法完整备份。' }
    $to='D:\Claude\Backups\ClaudeDesk-recover-'+(Get-Date -Format 'yyyyMMdd-HHmmss')
    New-PlainFolder $to
    & "$env:windir\System32\robocopy.exe" $from $to /E /R:1 /W:1 /NP /NFL /NDL | Out-Host
    if ($LASTEXITCODE -ge 8) { throw "备份未完成，未注册。请检查 $to" }
    Write-Ok "已备份到 $to"
    return $true
}
# 专用交换机写入本机标记，其他功能据此识别。网卡名称不变，只恢复断开的连接。
function Connect-LostClaudeNetwork($VM) {
    $nics=@(Get-VMNetworkAdapter -VM $VM -ErrorAction Stop)
    if (@($nics | Where-Object Name -eq $SwitchId).Count) {
        $sw=@(Get-VMSwitch -ErrorAction Stop | Where-Object Name -eq $SwitchId)
        if (!$sw.Count) { New-VMSwitch -Name $SwitchId -SwitchType Internal -Notes ('CS5-'+$VM.Id) -ErrorAction Stop | Out-Null }
        elseif ($sw.Count -ne 1 -or $sw[0].SwitchType -ne 'Internal' -or (Get-PrivateSwitchTag $sw[0]) -cne ('CS5-'+$VM.Id)) { throw "已有同名交换机 $SwitchId，但不属于这台虚拟机。请在 Hyper-V 中核对。" }
    }
    foreach ($n in @($nics | Where-Object { !$_.Connected })) {
        $name=if ($n.Name -eq $SwitchId) { $SwitchId } else { (Get-VMSwitch -Id 'c08cb7b8-9b3c-408e-8e30-5e16a3aeb444' -ErrorAction Stop).Name }
        Connect-VMNetworkAdapter -VMNetworkAdapter $n -SwitchName $name -ErrorAction Stop
    }
}
# 虚拟机状态文件（.vmgs）由旧证书加密。证书丢失后只更换密钥保护器仍会报 0xC000A002，需用原系统盘重建虚拟机配置。
# 先只读挂载系统盘，确认没有 BitLocker 保护，否则更换虚拟 TPM 后无法解锁。
function Assert-LostDiskUnlocked {
    $disk=$null
    try {
        $disk=Mount-VHD -Path $OsDisk -ReadOnly -Passthru -ErrorAction Stop | Get-Disk -ErrorAction Stop
        Start-Sleep -Seconds 3
        $paths=@($disk | Get-Partition -ErrorAction Stop | Where-Object Type -eq 'Basic' | ForEach-Object { $_.AccessPaths } | Where-Object { $_ -match '\A\\\\\?\\Volume' })
        $volumes=@(Get-CimInstance -Namespace 'root\cimv2\Security\MicrosoftVolumeEncryption' -ClassName Win32_EncryptableVolume -ErrorAction Stop | Where-Object DeviceID -in $paths)
        if (!$paths.Count -or $volumes.Count -ne $paths.Count) { throw '无法核实虚拟机系统盘的 BitLocker 状态，未重建。' }
        if (@($volumes | Where-Object ProtectionStatus -ne 0).Count) { throw '虚拟机系统盘启用了 BitLocker。请先找到恢复密钥，未重建。' }
    } finally { if ((Get-VHD -Path $OsDisk -ErrorAction Stop).Attached) { Dismount-VHD -Path $OsDisk -ErrorAction Stop } }
    Write-Ok '虚拟机系统盘没有启用 BitLocker 保护。'
}
# 旧配置先改名保留，新配置启动成功后才注销。中途失败会还原，系统盘始终只有一份且不改动位置。
function Rebuild-LostClaudeVM($Old) {
    Write-Step '重建虚拟机配置（保留原系统盘）'
    $oldName="$HvName-Old"
    $drives=@(Get-VMHardDiskDrive -VM $Old -ErrorAction Stop)
    if ($Old.State -ne 'Off' -or $drives.Count -ne 1 -or $drives[0].Path -ine $OsDisk -or @(Get-VMSnapshot -VM $Old -ErrorAction Stop).Count) {
        throw '虚拟机未关机，或存在检查点、额外磁盘，不能自动重建。'
    }
    if (@(Get-VM -ErrorAction Stop | Where-Object Name -eq $oldName).Count) { throw "已存在 $oldName，请先在 Hyper-V 管理器中核对。" }
    Assert-LostDiskUnlocked
    Write-Note '旧系统的 TPM 证书已丢失，原配置无法启动。将用原来的系统盘重建配置，Windows、Claude 和文件都保留。'
    Write-Note '虚拟机 ID 和虚拟 TPM 会更换。PIN 可能失效，请改用密码登录。Windows 可能需要重新激活。'
    if (!(Confirm-NumberCode '确认重建这台虚拟机的配置')) { return }
    $saved=@(Get-ChildItem -LiteralPath 'D:\Claude\Backups' -Recurse -File -Filter "$($Old.Id).vmcx" -ErrorAction SilentlyContinue)
    if (!$saved.Count) {
        $to='D:\Claude\Backups\ClaudeDesk-config-'+(Get-Date -Format 'yyyyMMdd-HHmmss')
        New-PlainFolder $to
        & "$env:windir\System32\robocopy.exe" "$HvRoot\Config" $to /E /R:1 /W:1 /NP /NFL /NDL | Out-Host
        if ($LASTEXITCODE -ge 8) { throw '原配置备份未完成，未重建。' }
    }
    $cpu=Get-VMProcessor -VM $Old -ErrorAction Stop
    $net=Get-VMSwitch -Id 'c08cb7b8-9b3c-408e-8e30-5e16a3aeb444' -ErrorAction Stop
    $new=$null
    Rename-VM -VM $Old -NewName $oldName -ErrorAction Stop
    try {
        $new=New-VM -Name $HvName -Generation 2 -Path "$HvRoot\Config" -VHDPath $OsDisk -SwitchName $net.Name -MemoryStartupBytes $Old.MemoryStartup -ErrorAction Stop
        Set-VM -VM $new -Notes ('ClaudeSetup/5 pending '+$new.Id) -SnapshotFileLocation "$HvRoot\Checkpoints" -SmartPagingFilePath "$HvRoot\Paging" -AutomaticCheckpointsEnabled $false -AutomaticStopAction ShutDown -AutomaticStartAction Nothing -CheckpointType ProductionOnly -ErrorAction Stop
        Set-VMMemory -VM $new -DynamicMemoryEnabled $false -StartupBytes $Old.MemoryStartup -ErrorAction Stop
        Set-VMProcessor -VM $new -Count $cpu.Count -ExposeVirtualizationExtensions $cpu.ExposeVirtualizationExtensions -ErrorAction Stop
        Set-VMKeyProtector -VM $new -NewLocalKeyProtector -ErrorAction Stop
        Enable-VMTPM -VM $new -ErrorAction Stop
        Add-VMDvdDrive -VM $new -ErrorAction Stop
        Set-VMFirmware -VM $new -EnableSecureBoot On -SecureBootTemplate MicrosoftWindows -FirstBootDevice (Get-VMHardDiskDrive -VM $new) -ErrorAction Stop
        Assert-BootSecurity $new
        Set-VM -VM $new -Notes ('ClaudeSetup/5 '+$new.Id) -ErrorAction Stop
        $new=Get-ManagedVM -SkipMedia
        Start-VM -VM $new -ErrorAction Stop
        Start-Sleep -Seconds 5
        if ((Get-ManagedVM -SkipMedia).State -ne 'Running') { throw '新配置启动后立即停止。' }
    } catch {
        $why=$_.Exception.Message
        try {
            if ($new) {
                $now=Get-VM -Id $new.Id -ErrorAction Stop
                if ($now.State -ne 'Off') { throw '新配置仍在运行。' }
                Remove-VM -VM $now -Force -ErrorAction Stop # 只注销配置，不删除虚拟磁盘。
            }
            Rename-VM -VM (Get-VM -Id $Old.Id -ErrorAction Stop) -NewName $HvName -ErrorAction Stop
        } catch { throw "重建失败：$why`n未能自动还原：$($_.Exception.Message) 系统盘未改动，请重新运行 1 → 5。" }
        throw "重建失败，已还原原配置，系统盘未改动。$why"
    }
    Write-Ok "已重建并启动 $HvName（$($new.Id)）。"
}
# 注销已被替换的旧配置，并把专用交换机改标为当前虚拟机。仅在新配置正在运行时调用。
function Remove-ReplacedClaudeVM($VM) {
    foreach ($old in @(Get-VM -ErrorAction Stop | Where-Object { $_.Name -ceq "$HvName-Old" -and $_.Notes -ceq ('ClaudeSetup/5 '+$_.Id) -and $_.State -eq 'Off' })) {
        foreach ($sw in @(Get-VMSwitch -ErrorAction Stop | Where-Object Name -eq $SwitchId)) {
            if ((Get-PrivateSwitchTag $sw) -ceq ('CS5-'+$old.Id)) { Set-VMSwitch -VMSwitch $sw -Notes ('CS5-'+$VM.Id) -ErrorAction Stop }
        }
        $id=[guid]$old.Id
        Remove-VM -VM $old -Force -ErrorAction Stop
        Remove-Win11Record $id
        Write-Info '已注销无法启动的旧配置。'
    }
}
# 重建中途被强行关闭时，恢复到重建前的状态。
function Resume-LostClaudeRebuild {
    $old=@(Get-VM -ErrorAction Stop | Where-Object { $_.Name -ceq "$HvName-Old" -and $_.Notes -ceq ('ClaudeSetup/5 '+$_.Id) })
    if ($old.Count -ne 1) { return }
    $now=@(Get-VM -ErrorAction Stop | Where-Object Name -eq $HvName)
    if ($now.Count -eq 1 -and $now[0].State -eq 'Off' -and $now[0].Notes -cne ('ClaudeSetup/5 '+$now[0].Id) -and
        @(Get-VMHardDiskDrive -VM $now[0]).Path -ieq $OsDisk) { Remove-VM -VM $now[0] -Force -ErrorAction Stop; $now=@() }
    if (!$now.Count) { Rename-VM -VM $old[0] -NewName $HvName -ErrorAction Stop; Write-Info '上次重建未完成，已还原，将重新处理。' }
}
function Restore-ClaudeVM {
    if (!(Initialize-HyperHost)) { return }
    Resume-LostClaudeRebuild
    $vm=Get-ManagedVM -Optional -SkipMedia
    if ($vm) { Write-Info "$HvName 已在 Hyper-V 中注册，继续检查其余步骤。" }
    else {
        $report=Find-LostClaudeVM
        if ((Get-VHD -Path $OsDisk -ErrorAction Stop).Attached) { Dismount-VHD -Path $OsDisk -ErrorAction Stop; Write-Info '系统盘正挂载在主机上，已卸下。' }
        if (!(Backup-LostClaudeVM)) { Write-Info '已取消，未注册。'; return }
        Write-Step '重新注册虚拟机'
        foreach ($issue in @($report.Incompatibilities)) {
            if ($issue.MessageId -eq 33012) { $issue.Source | Disconnect-VMNetworkAdapter -ErrorAction Stop } # 旧交换机不存在，注册后重新连接。
            elseif ($issue.Source -is [Microsoft.HyperV.PowerShell.DvdDrive]) { Set-VMDvdDrive -VMDvdDrive $issue.Source -Path $null -ErrorAction Stop }
        }
        $report=Compare-VM -CompatibilityReport $report -ErrorAction Stop
        if (@($report.Incompatibilities).Count) {
            foreach ($issue in $report.Incompatibilities) { Write-Note "$($issue.MessageId)  $($issue.Message)" }
            throw '存在无法自动处理的不兼容项，未注册。'
        }
        Import-VM -CompatibilityReport $report -ErrorAction Stop | Out-Null
        $vm=Get-ManagedVM -SkipMedia
        Write-Ok "已注册 $HvName（$($vm.Id)），沿用原来的 ID 和磁盘。"
    }
    Connect-LostClaudeNetwork $vm

    if ($vm.State -notin 'Off','Running') { throw "虚拟机状态为 $($vm.State)，请先在 Hyper-V 管理器中处理。" }
    if ($vm.State -eq 'Off') {
        Write-Step '启动虚拟机'
        $rebuild=!(Get-VMSecurity -VM $vm -ErrorAction Stop).TpmEnabled
        if (!$rebuild) {
            Assert-BootSecurity $vm
            $since=(Get-Date).AddSeconds(-2)
            try { Start-VM -VM $vm -ErrorAction Stop }
            catch {
                $why=$_.Exception.Message
                # 密钥无法解包，或状态文件与新密钥不匹配，都表示旧证书已丢失。其他原因不重建。
                if ($why -notmatch '(?i)key protector|密钥保护|0xC000A002') {
                    foreach ($log in 'Microsoft-Windows-Hyper-V-Worker-Admin','Microsoft-Windows-Hyper-V-VMMS-Admin') {
                        Get-WinEvent -FilterHashtable @{LogName=$log;StartTime=$since} -MaxEvents 5 -ErrorAction SilentlyContinue |
                            Where-Object Level -in 1,2,3 | ForEach-Object { Write-Note "事件 $($_.Id)  $($_.Message)" }
                    }
                    throw
                }
                Write-Note '旧系统的虚拟 TPM 证书已丢失，原配置无法启动，需要重建。'
                $rebuild=$true
            }
        }
        if ($rebuild) {
            Rebuild-LostClaudeVM (Get-ManagedVM -SkipMedia)
            $vm=Get-ManagedVM -SkipMedia
            if ($vm.State -ne 'Running') { Write-Info '已取消，虚拟机尚未启动，可重新运行 1 → 5 继续。'; return }
        }
        Write-Ok '虚拟机已启动。'
    }
    Remove-ReplacedClaudeVM $vm

    $record=Get-Win11Record $vm.Id
    if (!$record) {
        $diskId=[guid](Get-VHD -Path $OsDisk -ErrorAction Stop).DiskIdentifier
        Save-Win11Record -VmId $vm.Id -DiskId $diskId -ImageSetup
        Set-Win11DeploymentState $vm.Id $diskId -Flag BootPrepared
        $record=Get-Win11Record $vm.Id
    }
    if ($record.ImageSetup) {
        Write-Note '账户绑定记录已丢失，需要重新绑定。账户通常是 .\Administrator，不确定时在虚拟机里运行 whoami 查看。'
        Enable-ExistingWin11Logon -Manual
        $record=Get-Win11Record $vm.Id
    }
    $linked=$record.Ready -and $record.Credential
    if ($record.Credential) { $record.Credential.Password.Dispose() }
    if (!$linked) { Write-Next '虚拟机已注册并启动，但账户尚未绑定。请用 5 → 19 完成绑定，再运行 1 → 5 测试连接。'; return }

    Write-Step '测试连接'
    $s=Open-GuestSession (Get-ManagedVM -SkipMedia) -AutoBind
    try {
        $os=Invoke-Command -Session $s -ErrorAction Stop -ScriptBlock { "$env:COMPUTERNAME，Windows $([Environment]::OSVersion.Version)" }
        $claude=Get-GuestClaudeVersion $s
    } finally { Remove-PSSession $s }
    Write-Ok "已登录虚拟机：$os"
    Write-Info "虚拟机内的 Claude Desktop：$(if ($claude) { $claude } else { '未安装，可用 1 → 2 部署' })"
    Start-ClaudeVM -Enhanced -SkipResources
    Write-Ok '恢复完成。如果上方显示“桌面已可使用”，说明桌面连接也已通过。'
    Write-Next '再运行 5 → 6 恢复共享，然后用菜单 10 重新创建快捷方式。'
}

function Show-InstallMenu {
    if ($Guest) { Invoke-Install; return }
    Write-Step '安装与部署'
    Write-Info '1  自动安装 Windows 11 虚拟机'
    Write-Info '2  在虚拟机部署 Claude（复用已验证的登录账户）'
    Write-Info '3  在本机安装 Claude'
    Write-Info '4  程序更新（本机 / 虚拟机，自动下载最新离线包）'
    Write-Info '5  重新注册虚拟机（重装主机系统后，恢复原有虚拟机）'
    switch (([string](Read-Host '选择编号，0 返回')).Trim()) {
        '1' { Invoke-Win11Automatic -Interactive }
        '2' { Invoke-HyperDeployment -AutoBind }
        '3' { Invoke-NativeSetup }
        '4' { Invoke-ClaudeUpdate }
        '5' { Restore-ClaudeVM }
        default { return }
    }
}

function Invoke-LocalCowork($Peer) {
    $state=Get-DesktopRegistration
    if (!$state.Ready) { throw "$($state.Text)。请在当前 Windows 中用 1 安装或用 7 核查。" }
    Invoke-EnableCowork -Peer $Peer
}

# 单独接收来宾输出，不能让进度文本成为本机文件任务的成功条件。
function Receive-CoworkProgress($Peer) {
    if (!$Peer.Job -or $Peer.Result) { return }
    try {
        $state=$Peer.Job.State
        Receive-Job -Job $Peer.Job -ErrorAction Stop | ForEach-Object {
            if ($_.CoworkVerified -eq $true) { $Peer.Verified=$true }
            else {
                $line=([string]$_).Trim()
                if ($line) { Write-Info ("[虚拟机] " + ($line -replace '^.*?\[虚拟机\] ','')) }
            }
        }
        if ($state -in 'Running','NotStarted') { return }
        if ($state -ne 'Completed' -or !$Peer.Verified) { throw '来宾未返回完整的验收结果。' }
        $Peer.Result='通过'
        Write-Ok '[虚拟机] Cowork 验收通过。'
    } catch {
        $Peer.Result="未通过。$($_.Exception.Message)"
        Write-Note "[虚拟机] $($Peer.Result)"
    }
}

function Invoke-MenuCowork {
    if ($Guest) { Invoke-LocalCowork; return }
    Write-Step '启用与检查 Cowork'
    Write-Info '1  虚拟机 ClaudeDesk    2  本机    3  两端同步测试    0  返回'
    Write-Note '请在各自桌面核对测试目录并亲自点击 Allow。脚本尝试发送一次，无法核对时会提示手动发送。网关请求可能计费。'
    $choice=([string](Read-Host '选择编号')).Trim()
    if ($choice -eq '2') { Invoke-LocalCowork; return }
    if ($choice -notin '1','3') { return }

    $s=$null
    $peer=@{Job=$null;Result=$null;Verified=$false;Stop=$false}
    try {
        try {
            $vm=Get-ManagedVM -SkipMedia
            if ($vm.State -ne 'Running') { throw '请先用 5 → 7 启动虚拟机并登录桌面。' }
            if (!(Get-VMProcessor -VM $vm).ExposeVirtualizationExtensions) { throw '请先在虚拟机关机后用 5 → 4 开启嵌套虚拟化。' }
            $s=Open-GuestSession $vm -ForCowork
            Install-GuestTools $s $null
            Connect-GuestResources $vm.Id -Session $s -Unattended
            Assert-GuestScript $s
            Write-Info '请切换到虚拟机桌面确认文件夹权限。进度和结果会返回此窗口。'
            $deadline=[datetime]::UtcNow.AddMinutes(23)
            $peer.Job=Invoke-Command -Session $s -AsJob -ArgumentList $ClaudeProfile -ErrorAction Stop -ScriptBlock {
                param($profileName)
                $ErrorActionPreference='Stop'
                if ((Get-ExecutionPolicy) -eq 'Restricted') { Set-ExecutionPolicy RemoteSigned -Scope Process -Force }
                & 'C:\ProgramData\ClaudeSetup5\ClaudeSetup.ps1' -Guest -Action GuestCowork -ClaudeProfile $profileName 6>&1 |
                    ForEach-Object { [string]$_ }
                [pscustomobject]@{CoworkVerified=$true}
            }
        } catch {
            $peer.Result="未通过。$($_.Exception.Message)"
            Write-Note "[虚拟机] $($peer.Result)"
        }

        if ($choice -eq '3') {
            if ($peer.Job) { Write-Info '请分别在两端授权各自的测试目录。按 0 停止等待，已提交的任务可能继续运行。' }
            Write-Step '[本机] 启用与检查 Cowork'
            try { Invoke-LocalCowork -Peer $peer; $localResult='通过' }
            catch { $localResult="未通过。$($_.Exception.Message)"; Write-Note "[本机] $localResult" }
        }
        Receive-CoworkProgress $peer
        if (!$peer.Result -and !$peer.Stop -and [datetime]::UtcNow -lt $deadline) {
            $remaining=[math]::Ceiling(($deadline-[datetime]::UtcNow).TotalMinutes)
            [void](Wait-Until -TimeoutMinutes $remaining -Text '等待虚拟机完成 Cowork 验收' -Condition {
                Receive-CoworkProgress $peer | Out-Null
                return [bool]$peer.Result
            })
        }
        if (!$peer.Result) {
            Receive-CoworkProgress $peer
            if (!$peer.Result) { $peer.Result='已停止等待或超时，未确认通过。' }
        }
        Write-Step 'Cowork 验收结果'
        Write-Info "虚拟机 ClaudeDesk  $($peer.Result)"
        if ($choice -eq '3') { Write-Info "本机              $localResult" }
    } finally {
        if ($peer.Job) { Remove-Job -Job $peer.Job -Force -ErrorAction SilentlyContinue }
        if ($s) { Remove-PSSession $s -ErrorAction SilentlyContinue }
    }
}

# 菜单文字与处理程序共用一张表。只调用脚本预先定义的处理程序，不将输入作为命令。
function Get-MainMenu {
    $menu = [ordered]@{
        '1' = @{Label='安装与部署'; Run={ Show-InstallMenu }}
        '2' = @{Label='设置中转'; Run={ Invoke-GatewayMenuTarget GuestSetupMenu }}
        '3' = @{Label='测试中转'; Run={ Invoke-GatewayMenuTarget GuestTestMenu }}
        '4' = @{Label='启用与检查 Cowork'; Run={ Invoke-MenuCowork }}
        '5' = @{Label='虚拟机管理'; Run={ Show-HyperMenu }}
        '6' = @{Label='本机工作区与磁盘'; Run={ Invoke-NativeSetup -Existing }}
        '7' = @{Label='查看状态'; Run={ Show-Status }}
        '8' = @{Label='卸载与清理'; Run={ Invoke-Uninstall }}
    }
    $project=@{Label='打开项目目录';Run={
        if ($Guest) { Start-Process explorer.exe -ArgumentList 'Z:\Projects' }
        else { Initialize-Workspace; Start-Process explorer.exe -ArgumentList "$Workspace\Projects" }
    }}
    $shortcut=@{Label='创建桌面快捷方式';Run={ New-DesktopShortcut }}
    if ($Guest) {
        $menu['1'].Label='安装或升级 Claude'
        $menu['5']=$project
        $menu['6']=$shortcut
    } else {
        $menu['2'].Label='设置中转（虚拟机 / 本机）'
        $menu['3'].Label='测试中转（虚拟机 / 本机）'
        $menu['4'].Label='启用与检查 Cowork（虚拟机 / 本机 / 两端同步）'
        $menu['9']=$project
        $shortcut.Label='创建桌面快捷方式（RemoteApp / 增强会话）'
        $shortcut.Run={ Show-ClaudeShortcutMenu }
        $menu['10']=$shortcut
    }
    if ($Guest) { $menu[[string]($menu.Count+1)]=@{Label='打开日志目录';Run={
        New-Item -ItemType Directory -Path $LogDir -Force | Out-Null
        Start-Process -FilePath 'explorer.exe' -ArgumentList ('"{0}"' -f $LogDir)
    }} }
    else { $menu[[string]($menu.Count+1)]=@{Label='扩展skill虚拟机安装';Run={ Invoke-SkillMenu }} }
    if ($Guest) { $menu[[string]($menu.Count+1)]=@{Label='更新测试密钥';Run={ Resolve-ApiKey -ForcePrompt }} }
    else { $menu[[string]($menu.Count+1)]=@{Label='开启Windows-MCP';Run={ Invoke-WindowsMcpMenu }} }
    return $menu
}

function Show-MenuScreen($Menu = (Get-MainMenu)) {
    $tags = @{}
    try { $tags = Get-StepTags } catch { Write-Note '状态读取失败，可用 7 核查。' }
    $where = if ($Guest) { '来宾' } else { '主机' }
    Write-Step "Claude Desktop  |  $where  |  $ClaudeProfile  |  $script:SetupVersion"
    foreach ($k in $Menu.Keys) {
        $text = '  {0,2}  {1}' -f $k, $Menu[$k].Label
        if ($tags.ContainsKey($k)) {
            Write-Host $text -NoNewline
            Write-Host ('    [' + $tags[$k][0] + ']') -ForegroundColor $tags[$k][1]
        } else { Write-Host $text }
    }
    Write-Host '   0  退出'
}

function Invoke-ActionCore([string]$Name) {
    switch ($Name) {
        'Install'      { if ($Guest) { Invoke-Install } else { Invoke-NativeSetup } }
        'SetupGateway' { Invoke-SetupGateway (Split-ArgString $ExtraArgs) }
        'CheckGatewayConfig' { Show-GatewayConfigCheck }
        'EnableCowork' { Invoke-EnableCowork }
        'HyperV'       { Show-HyperMenu }
        'DeployA'      { Invoke-HyperDeployment }
        'AutoWin11'    { Invoke-Win11Automatic }
        'Win11Credential' { Show-Win11Credential }
        'GuestCheck'   { if (!$Guest) { throw '仅用于来宾。' }; Test-GuestRuntime }
        'TestGateway'  { Invoke-TestGateway }
        'NativeSettings' { Invoke-NativeSetup -Existing }
        'Status'       { Show-Status }
        'Uninstall'    { Invoke-Uninstall }
        'Shortcut'     { New-DesktopShortcut }
        'BootRemoteApp' {
            if ($Guest -or $ExtraArgs -notmatch ('\A'+$script:RemoteTargetPattern+'\z')) { throw '无效的 RemoteApp 目标。' }
            [void](Start-ClaudeVM -RemoteApp -ExpectedId ([guid]($ExtraArgs -split '\|')[0]))
        }
        'PublishRemoteApp' {
            if ($Guest -or $ExtraArgs -notmatch ('\A'+$script:RemoteTargetPattern+'\z')) { throw '无效的 RemoteApp 目标。' }
            try {
                if ((Set-ClaudeRemoteApp -UseGuestIme:$GuestIme) -cne $ExtraArgs) { throw '来宾账户或专用网卡已变化，请重新运行 10 → 1 或 10 → 2。' }
            } catch {
                [Microsoft.Win32.Registry]::SetValue('HKEY_CURRENT_USER\Software\ClaudeSetup5','RemoteAppPublishError',$_.Exception.Message)
                throw
            }
        }
        'OpenVMClaude' {
            if ($Guest) { throw '请从主机桌面使用虚拟机快捷方式。' }
            $created=$false
            $lock=[Threading.Mutex]::new($true,'Local\ClaudeSetup5-OpenVMClaude',[ref]$created)
            try { if ($created) { Start-ClaudeVM -Enhanced -OpenClaude } }
            finally {
                if ($created) { $lock.ReleaseMutex() }
                $lock.Dispose()
            }
        }
    }
}

function Show-Menu {
    $menu = Get-MainMenu
    while ($true) {
        Show-MenuScreen -Menu $menu
        $choice = ([string](Read-Host '选择编号')).Trim()
        if ($choice -eq '0') { return }
        if (-not $choice) { continue }
        try {
            if ($menu.Contains($choice)) { & ($menu[$choice].Run) }
            else { Write-Note '没有这个选项。' }
        } catch {
            Write-Host ("`n[出错] " + $_.Exception.Message) -ForegroundColor Red
            if ($OwnTranscript) { Write-Host "详细日志：$LogDir" -ForegroundColor DarkGray }
        }
    }
}

# 内嵌原件，使用纯文本保留可审阅性。包括原版说明，其中旧菜单编号以本主脚本为准。
# 下方正文仅从通过固定 SHA-256 校验的独立 .ps1 文件执行。
function Get-EmbeddedSetupSource {
    return @'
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

'@
}

if (Test-IsUnder $ScriptDir $Workspace) {
    throw '请从共享区以外的受信任目录运行安装工具。'
}
# 交互任务的随机状态槽由启动方预先建立，完成后删除。脚本自身从不代写 result.txt。
if ($Action -eq 'CoworkUI') {
    if (!($ExtraArgs -cmatch '^(ClaudeSetup5-[a-f0-9]{32})-(docs|work|share)-([a-f0-9]{32})\z')) { exit 2 }
    $slot,$location,$id=$Matches[1],$Matches[2],$Matches[3]
    if (($Guest -and $location -eq 'work') -or (!$Guest -and $location -eq 'share')) { exit 2 }
    if ((Get-ItemPropertyValue -LiteralPath 'HKCU:\Software\ClaudeSetup5' -Name $slot -ErrorAction SilentlyContinue) -cne 'START') { exit 2 }
    $lock=[Threading.Mutex]::new($false,'Local\ClaudeSetup5-CoworkUI')
    $held=$false
    try {
        try { $held=$lock.WaitOne(0) } catch [Threading.AbandonedMutexException] { $held=$true }
        if (!$held) { throw '此桌面已有 Cowork 自动测试，未重复提交。' }
        Invoke-CoworkDesktopTest $slot $location $id
        Write-CoworkStage $slot 'UI_DONE'
        exit 0
    } catch {
        Write-CoworkStage $slot ('ERROR '+$_.Exception.Message)
        exit 1
    } finally {
        if ($held) { $lock.ReleaseMutex() }
        $lock.Dispose()
    }
}

# 来宾桌面上的 Windows-MCP 测试：由来宾内 Invoke-GuestDriveTask 以当前登录用户启动（不需要管理员），
# 执行后把明细和状态码写入文件，供 PowerShell Direct 会话读回。
if ($Action -eq 'GuestMcpCheckUI') {
    $resultFile = Join-Path $env:LOCALAPPDATA 'ClaudeSetup5\mcp-check.txt'
    $lines = New-Object System.Collections.Generic.List[string]
    try {
        foreach ($x in @(& { Test-GuestWindowsMcpInGuest } *>&1)) {
            if ($null -eq $x) { continue }
            if ($x -is [System.Management.Automation.InformationRecord]) { $t = [string]$x.MessageData } else { $t = [string]$x }
            if ($t) { $lines.Add($t) }
        }
    } catch { $lines.Add(('测试出错：' + $_.Exception.Message)) }
    try {
        [void][IO.Directory]::CreateDirectory((Split-Path -Parent $resultFile))
        [IO.File]::WriteAllText($resultFile, ($lines -join "`r`n"), [Text.UTF8Encoding]::new($false))
    } catch { }
    exit 0
}
# 由主机同步调用，沿用已验证的来宾用户和主机输入输出。勿在来宾启动第二份转录。
if ($Action -in 'GuestSetupMenu','GuestTestMenu','GuestCowork','GuestUninstall','GuestMcp','GuestMcpCheck','GuestSkill','GuestSkillFull','GuestSkillCheck') {
    if (!$Guest -or !(Test-IsAdmin) -or (Test-NeedsHostSwitch)) { throw '请从主机菜单 2、3、4、8、11 或 12 选择虚拟机。' }
    Assert-SameUser
    Assert-LocalInput $PSCommandPath
    Assert-PlainPath $LogDir
    $script:OwnTranscript=$false
    try {
        if ($Action -eq 'GuestCowork') {
            Invoke-LocalCowork
            if (!$script:Baseline) { throw '未完成来宾 Cowork 磁盘验收。' }
        }
        elseif ($Action -eq 'GuestUninstall') {
            $script:MainSha=(Get-FileHash -LiteralPath $PSCommandPath -Algorithm SHA256 -ErrorAction Stop).Hash
            Invoke-DesktopUninstall -Deep
            if ($script:CleanDone) { 'CS5-CLEANED' }
        }
        elseif ($Action -eq 'GuestMcp') { Invoke-GuestWindowsMcp }
        elseif ($Action -eq 'GuestMcpCheck') { Test-GuestWindowsMcpInGuest }
        elseif ($Action -eq 'GuestSkill') { Install-GuestFigureSkill }
        elseif ($Action -eq 'GuestSkillFull') { Install-GuestFigureSkill -Full }
        elseif ($Action -eq 'GuestSkillCheck') { Test-GuestFigureSkill }
        else { Invoke-GatewayMenuTarget $Action }
    } finally { $script:InitialKey=$null; $script:SessionKey=$null }
    return
}
if ($Action -eq 'GuestDisconnect') {
    try { Disconnect-GuestShare; exit 0 }
    catch { Write-Host $_.Exception.Message -ForegroundColor Red; exit 1 }
}
if ($Action -eq 'GuestFocus') {
    try { exit (Show-GuestClaudeWindow) } catch { exit 4115 }
}
if ($Action -in 'GuestStart','GuestMap') {
    try { Start-GuestDesktop; exit 0 }
    catch {
        if ($Action -eq 'GuestMap') {
            # 只传回本次任务的步骤和安全错误信息，不记录命令、参数或凭据。
            $why=$_.Exception.GetBaseException().GetType().Name+'，HRESULT '+$_.Exception.HResult
            if ($_.Exception.WasThrownFromThrowStatement -and $_.InvocationInfo.ScriptName -eq $PSCommandPath -and $_.TargetObject -is [string]) { $why=$_.Exception.Message }
            elseif ($_.FullyQualifiedErrorId -match 'Windows System Error (\d+)') {
                $code=[int]$Matches[1]
                $why="Windows $code "+[ComponentModel.Win32Exception]::new($code).Message
            }
            $detail="$script:MapStep（脚本第 $($_.InvocationInfo.ScriptLineNumber) 行）：$why"
            Write-Host $detail -ForegroundColor Red
            if ($ExtraArgs -cmatch '^ClaudeSetup5-[a-f0-9]{32}\z') {
                New-ItemProperty -LiteralPath 'HKCU:\Software\ClaudeSetup5' -Name $ExtraArgs -Value $detail -PropertyType String -Force -ErrorAction SilentlyContinue | Out-Null
                if ($script:MapStep -eq 'Z 盘路径与连接身份') { exit 4101 }
            } elseif ([Environment]::UserInteractive) {
                Add-Type -AssemblyName System.Windows.Forms
                [void][Windows.Forms.MessageBox]::Show($detail,'Z 盘映射失败，请双击「Claude 工作环境」重试','OK','Warning')
            }
        } else {
            Write-Host $_.Exception.Message -ForegroundColor Red
            [void](Read-Host '回车关闭')
        }
        exit 1
    }
}
# ====================================================================== 入口
# 只读诊断使用启动它的账户，跳过 UAC、日志与 Appx / VM 初始化。
if ($Action -eq 'CheckGatewayConfig') {
    try { Show-GatewayConfigCheck; exit 0 }
    catch { Write-Host ('[未就绪] ' + $_.Exception.Message) -ForegroundColor Yellow; exit 1 }
}

# RemoteApp 客户端留在当前普通桌面。冷启动时仅让受管虚拟机的启动操作申请 UAC。
if ($Action -eq 'OpenRemoteApp') {
    $created=$false
    $lock=[Threading.Mutex]::new($true,'Local\ClaudeSetup5-OpenRemoteApp',[ref]$created)
    try {
        if (!$created) { exit 0 }
        # 脚本升级后同步一次来宾启动器。日常连接只比对本机记录，不申请 UAC。
        $published=[Microsoft.Win32.Registry]::GetValue('HKEY_CURRENT_USER\Software\ClaudeSetup5','RemoteAppPublished',$null)
        if ($published -cne "$ExtraArgs|$script:LauncherVersion|$([int][bool]$GuestIme)") {
            $synced=$false
            $reason='未获得管理员授权。'
            [Microsoft.Win32.Registry]::SetValue('HKEY_CURRENT_USER\Software\ClaudeSetup5','RemoteAppPublishError','')
            try {
                $synced=((Start-Self 'PublishRemoteApp' -AsAdmin) -eq 0)
                $reason=[string][Microsoft.Win32.Registry]::GetValue('HKEY_CURRENT_USER\Software\ClaudeSetup5','RemoteAppPublishError','')
            } catch { }
            if (!$synced) { Show-ClaudeShortcutError "未能更新虚拟机中的启动器，将用旧版继续连接，输入法候选框可能不显示。`n原因：$reason`n可在主机运行 10 → 2（或 10 → 1）重试。" }
        }
        $clientProcess=Open-ClaudeRemoteApp $ExtraArgs
        if (!$clientProcess) { exit 0 } # 已切回原窗口，由原进程继续值守。
    } catch { Show-ClaudeShortcutError $_.Exception.Message; exit 1 }
    finally {
        if ($created) { $lock.ReleaseMutex() }
        $lock.Dispose()
    }
    # 启动互斥锁不覆盖输入框的生命周期，输入框失败也不影响已有连接。
    try { Show-ClaudeLocalIme $clientProcess }
    catch { if (!$clientProcess.HasExited) { Show-ClaudeShortcutError '本机输入框未能启动，RemoteApp 仍可继续使用。' } }
    finally { $clientProcess.Dispose() }
    exit 0
}

# 其余菜单以管理员身份运行；

# 在 32 位 PowerShell 或 PowerShell 7 里时，换成 64 位 Windows PowerShell 5.1。
# 首次登录由 Windows 以当前管理员身份调用，拒绝弹出提权、切换用户或等待键盘输入。
if ($Action -eq 'GuestBindAuto') {
    try { Invoke-Win11GuestPair; exit 0 } catch { exit 1 }
}
$isAdmin = Test-IsAdmin
if ((-not $isAdmin) -or (Test-NeedsHostSwitch)) {
    if (!$isAdmin -and $Action -eq 'Menu') { Write-Note '需要管理员权限。请在弹出的 Windows 提示中点“是”，菜单会在新的管理员窗口中打开。' }
    try {
        # 打开菜单时不等待：原窗口直接关闭，菜单出现在新的管理员窗口里
        $code = Start-Self $Action -AsAdmin:(-not $isAdmin) -NoWait:(($Action -in 'Menu','OpenVMClaude') -and (-not $isAdmin))
    } catch {
        if ($Action -eq 'OpenVMClaude') { Show-ClaudeShortcutError $_.Exception.Message; exit 1 }
        Write-Host $_.Exception.Message -ForegroundColor Red
        if (!$isAdmin) { Write-Note '请重新运行，并在 Windows 提示中点“是”。如果提示要求输入其他账户的密码，说明当前账户不是管理员，请先将它设为管理员。' }
        [void](Read-Host '按回车键关闭窗口')
        exit 1
    }
    exit $code
}

if ($Action -eq 'GuestBind') {
    try { Invoke-Win11GuestPair; exit 0 }
    catch { Write-Host $_.Exception.Message -ForegroundColor Red; [void](Read-Host '回车关闭'); exit 1 }
}
try {
    Assert-SameUser
    Assert-LocalInput $PSCommandPath
    $script:MainSha = (Get-FileHash -LiteralPath $PSCommandPath -Algorithm SHA256 -ErrorAction Stop).Hash
    Assert-PlainPath $LogDir
} catch {
    if ($Action -eq 'OpenVMClaude') { Show-ClaudeShortcutError $_.Exception.Message }
    Write-Host $_.Exception.Message -ForegroundColor Red
    if ($Action -eq 'Menu') { [void](Read-Host '按回车键关闭窗口') } # 新的管理员窗口会随退出关闭，先让用户看到原因。
    exit 1
}
try { $Host.UI.RawUI.WindowTitle = 'Claude Desktop 管理（管理员）' } catch { }

$OwnTranscript = $false
if ($Action -ne 'SetupGateway' -and $ExtraArgs -notmatch '(?i)api.?key|header|token|secret|websearchkey|extrajson') {
    try {
        [void][IO.Directory]::CreateDirectory($LogDir)
        $script:TranscriptPath = Join-Path $LogDir ('{0}-{1}-{2}.log' -f $Action, (Get-Date -Format 'yyyyMMdd-HHmmss'),[guid]::NewGuid().ToString('N'))
        Start-Transcript -Path $script:TranscriptPath | Out-Null
        $OwnTranscript = $true
    } catch { }
}

$ExitCode = 0
try {
    if ($Action -eq 'Menu') { Show-Menu } else { Invoke-ActionCore $Action }
    if ($Action -in 'Install','DeployA','AutoWin11' -and $script:RestartRequired) { $ExitCode = 3010 }
} catch {
    $ExitCode = 1
    Write-Host ("`n[出错] " + $_.Exception.Message) -ForegroundColor Red
    if ($OwnTranscript) { Write-Host "详细日志：$LogDir" -ForegroundColor DarkGray }
    if ($Action -eq 'OpenVMClaude') {
        $message=$_.Exception.Message
        if ($OwnTranscript) { $message+="`n日志 $script:TranscriptPath" }
        Show-ClaudeShortcutError $message
    }
} finally {
    $script:InitialKey = $null
    $script:SessionKey = $null
    if ($OwnTranscript) { try { Stop-Transcript | Out-Null } catch { } }
    # 单项调用将退出码返回给调用者。
    if ($Elevated -and $Action -eq 'Menu' -and $ExitCode -ne 0) { [void](Read-Host "`n按回车键关闭窗口") }
}
exit $ExitCode
