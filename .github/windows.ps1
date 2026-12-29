# Uses the example apps on a Windows screen, and leaves pictures of them in `shots`.
$root = $PWD.Path; New-Item -ItemType Directory -Force shots | Out-Null
Add-Type -AssemblyName System.Drawing, System.Windows.Forms
Add-Type @'
using System; using System.Runtime.InteropServices;
public static class Win {
  [StructLayout(LayoutKind.Sequential)] public struct Box { public int L, T, R, B; }
  [StructLayout(LayoutKind.Sequential)] public struct Spot { public int X, Y; }
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] public static extern void mouse_event(uint what, int x, int y, int data, IntPtr more);
  [DllImport("user32.dll")] public static extern bool ClientToScreen(IntPtr w, ref Spot p);
  [DllImport("user32.dll")] public static extern bool GetClientRect(IntPtr w, out Box b);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr w);
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
}
'@
function Nap($ms) { Start-Sleep -Milliseconds $ms }
function Origin { $s = New-Object Win+Spot; [void][Win]::ClientToScreen($script:w, [ref]$s); $s }
function See($app, $ms = 1500) {
  $log = "$root/shots/$($app.ToLower()).log"
  $script:p = Start-Process "$root/examples/$($app.ToLower())/build/windows/$app/$app.exe" -PassThru -RedirectStandardError $log
  for ($i = 0; $i -lt 60; $i++) { $script:p.Refresh(); if ($script:p.MainWindowHandle -ne 0) { break }; Nap 100 }
  "$app window $($script:p.MainWindowHandle) `"$($script:p.MainWindowTitle)`" after $($i * 100) ms, exit $($script:p.ExitCode)"
  $script:w = $script:p.MainWindowHandle; [void][Win]::SetForegroundWindow($script:w); Nap $ms
}
function Click($x, $y, $ms = 600) { $o = Origin; [void][Win]::SetCursorPos($o.X + $x, $o.Y + $y); Nap 80; [Win]::mouse_event(2, 0, 0, 0, 0); Nap 40; [Win]::mouse_event(4, 0, 0, 0, 0); Nap $ms }
# This screen is lower than the window wants to be.
function High { $b = New-Object Win+Box; [void][Win]::GetClientRect($script:w, [ref]$b); $b.B }
function Roll($n) { for ($i = 0; $i -lt $n; $i++) { [Win]::mouse_event(0x800, 0, 0, -120, 0); Nap 20 } }
function Keys($k) { [System.Windows.Forms.SendKeys]::SendWait($k); Nap 500 }
function Shot($name, [switch]$all) {
  $o = Origin; $b = New-Object Win+Box; [void][Win]::GetClientRect($script:w, [ref]$b)
  if ($all) { $s = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds; $o.X = 0; $o.Y = 0; $b.R = $s.Width; $b.B = $s.Height }
  if ($b.R -le 0) { "no window for $name"; return }
  $pic = New-Object System.Drawing.Bitmap $b.R, $b.B
  [System.Drawing.Graphics]::FromImage($pic).CopyFromScreen($o.X, $o.Y, 0, 0, $pic.Size); $pic.Save("$root/shots/$name.png")
}
function Quit($name) { [void]$script:p.CloseMainWindow(); if (!$script:p.WaitForExit(2000)) { "$name still runs"; $script:p.Kill() } }
$look = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
New-Item -Force $look | Out-Null; Set-ItemProperty $look AppsUseLightTheme 1 -Type DWord

# The browser greets new users some time after the start.
$quiet = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge'; New-Item -Force $quiet | Out-Null; Set-ItemProperty $quiet HideFirstRunExperience 1 -Type DWord
Stop-Process -Name msedge -Force -ErrorAction SilentlyContinue

See Tasks; Shot tasks-screen -all
"memory $([int]($p.WorkingSet64 / 1MB)) MB, threads $($p.Threads.Count)"
Click 382 34 1000; Keys "Buy oat milk"; Shot tasks-new; Keys "{ENTER}"; Nap 700; Shot tasks-added
Click 200 84; Keys "oat"; Shot tasks-find; Keys "^a{BACKSPACE}"
$o = Origin; [void][Win]::SetCursorPos($o.X + 200, $o.Y + 500); Roll 15; Nap 1000; Shot tasks-scrolled
Click 200 300 1000; Click 200 200; Keys "Line one{ENTER}Line two"; Shot tasks-note
Keys "{UP}{HOME}New +{DOWN}"; Shot tasks-marked; Keys "^c{END}{ENTER}^v"; Shot tasks-pasted
$o = Origin; [void][Win]::SetCursorPos($o.X + 45, $o.Y + 172); Nap 80; [Win]::mouse_event(2, 0, 0, 0, 0); Nap 80
foreach ($at in @(60, 180), @(80, 189)) { [void][Win]::SetCursorPos($o.X + $at[0], $o.Y + $at[1]); Nap 80 }; [Win]::mouse_event(4, 0, 0, 0, 0); Nap 500; Shot tasks-dragged
Keys "{BACKSPACE}"; Shot tasks-cut; Keys "^z"; Shot tasks-undone
Click 200 270; Shot tasks-remind; Keys "{ESC}"; Click 315 ((High) - 25) 1000
Set-ItemProperty $look AppsUseLightTheme 0 -Type DWord
Stop-Process -Name msedge -Force -ErrorAction SilentlyContinue; Start-Process notepad; Nap 1500; Stop-Process -Name notepad -Force
[void][Win]::SetForegroundWindow($w); Nap 1000; Shot tasks-dark
Quit tasks; See Tasks; Shot tasks-again; Quit tasks
Set-ItemProperty $look AppsUseLightTheme 1 -Type DWord

See Weather 1000; Click 150 38; Keys "Oslo{ENTER}"; Nap 3000; Shot weather; Quit weather
See Photos 6000; Shot photos; "memory $([int]($p.WorkingSet64 / 1MB)) MB"
Click 200 400 3000; Click 215 381; "copied: $(Get-Clipboard)"; Shot photos-open; Click 30 28 1000
Click 382 34 3000; Shot photos-dialog -all; Keys "$($root.Replace('/', '\'))\template\icon.png{ENTER}"; Nap 2500; Shot photos-picked
Quit photos

# Live changes: the app shows a new version of its code, and stays where it was. The app closes with the command.
function Take { for ($i = 0; $i -lt 300; $i++) { $script:p = Get-Process Tasks -ErrorAction SilentlyContinue | Where-Object MainWindowHandle -ne 0 | Select-Object -First 1; if ($script:p) { break }; Nap 100 }; $script:w = $script:p.MainWindowHandle; [void][Win]::SetForegroundWindow($script:w); Nap 1000 }
$live = Start-Process "$root/bin/onevein.exe" run -WorkingDirectory "$root/examples/tasks" -PassThru -RedirectStandardOutput shots/live.log -RedirectStandardError shots/live-errors.log
Take; Click 200 84; Keys "oat"; Shot live-1
$code = "$root/examples/tasks/app/app.blood"; $before = [IO.File]::ReadAllText($code)
[IO.File]::WriteAllText($code, $before.Replace('Search tasks', 'Find a task').Replace('"title", "Tasks"', '"title", "My tasks"'))
for ($i = 0; $i -lt 200 -and !(Select-String -Quiet Updated shots/live.log); $i++) { Nap 100 }
Take; Shot live-2; [IO.File]::WriteAllText($code, $before)
$live.Kill(); Nap 1000; "still open after the command ended: $(@(Get-Process Tasks -ErrorAction SilentlyContinue).Count)"
Get-ChildItem -Recurse -File "$env:APPDATA/dev.onevein.*", "$env:LOCALAPPDATA/dev.onevein.*" | Select-Object -First 12 | ForEach-Object { "$($_.FullName) $($_.Length)" }
Get-Content shots/*.log
