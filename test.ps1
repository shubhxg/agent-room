$ErrorActionPreference='Continue'
$out="$pwd\results"; mkdir $out -Force | Out-Null
$exe="$env:LOCALAPPDATA\Programs\Agent Room\AgentRoom.exe"; $log="$env:LOCALAPPDATA\Agent Room\Agent Room.log"; $set="$env:USERPROFILE\.claude\settings.json"
function Check($n,$ok,$x=''){ "$(if($ok){'PASS'}else{'FAIL'}) $n $x" | Tee-Object -Append "$out\summary.txt" }
function St { try{ (Invoke-RestMethod http://127.0.0.1:4777/status -TimeoutSec 3) }catch{ $null } }
Add-Type -AssemblyName System.Windows.Forms,System.Drawing
function Shot($n){ $b=[Windows.Forms.Screen]::PrimaryScreen.Bounds; $i=New-Object Drawing.Bitmap $b.Width,$b.Height; [Drawing.Graphics]::FromImage($i).CopyFromScreen(0,0,0,0,$i.Size); $i.Save("$out\$n.png") }
Add-Type @"
using System;using System.Runtime.InteropServices;
public class W{[DllImport("user32.dll",CharSet=CharSet.Unicode)]public static extern IntPtr FindWindow(string c,string t);[DllImport("user32.dll")]public static extern bool IsWindowVisible(IntPtr h);[DllImport("user32.dll")]public static extern bool PostMessage(IntPtr h,uint m,IntPtr w,IntPtr l);}
"@
function Win { [W]::FindWindow('AgentRoomWindow',[NullString]::Value) }
"OS: $((Get-CimInstance Win32_OperatingSystem).Caption) $([Environment]::OSVersion.Version)" | Tee-Object "$out\summary.txt"
mkdir "$env:USERPROFILE\.claude" -Force | Out-Null
$orig='{"model":"x","hooks":{"Stop":[{"hooks":[{"type":"command","command":"echo mine"}]}]}}'; [IO.File]::WriteAllText($set,$orig)
# Defender
$mp="$env:ProgramFiles\Windows Defender\MpCmdRun.exe"; if(Test-Path $mp){ $r=& $mp -Scan -ScanType 3 -File "$pwd\Agent-Room-Setup.exe" -DisableRemediation 2>&1 | Out-String; $r | Out-File "$out\defender.txt"; Check 'defender scan' ($r -match 'found no threats') ($r.Trim() -replace '\s+',' ') }
# Install
$p=Start-Process .\Agent-Room-Setup.exe '/S' -PassThru -Wait; Check 'silent install' ($p.ExitCode -eq 0 -and (Test-Path $exe))
Check 'start menu shortcut' (Test-Path "$env:APPDATA\Microsoft\Windows\Start Menu\Programs\Agent Room.lnk")
Start-Process $exe; $t=0; while(-not (St) -and $t -lt 60){ sleep -m 250; $t++ }; Check 'server up' ($null -ne (St)) "$($t*250)ms"
sleep 6
Check 'window visible' ([W]::IsWindowVisible((Win))); Check 'room loaded in web view' ((gc $log -Raw) -match 'Room loaded')
Check '9 hooks added' (([regex]::Matches((gc $set -Raw),'# agent-room')).Count -eq 9); Check 'own hook kept' ((gc $set -Raw) -match 'echo mine')
Check 'starts at login' ((Get-ItemProperty HKCU:\Software\Microsoft\Windows\CurrentVersion\Run).'Agent Room' -match '--background')
Check 'extension copied' (Test-Path "$env:USERPROFILE\AgentRoom\browser-extension\manifest.json")
$l=Get-NetTCPConnection -LocalPort 4777 -State Listen; Check 'only listens locally' ("$($l.LocalAddress)" -eq '127.0.0.1') "$($l.LocalAddress)"
# Hooks in both shells, exactly as stored
$cmd=((gc $set -Raw|ConvertFrom-Json).hooks.PreToolUse|?{$_.hooks[0].command -match 'agent-room'}).hooks[0].command
function Hook($sh,$sid,$ev,$file){ $j='{"hook_event_name":"'+$ev+'","session_id":"'+$sid+'","cwd":"C:\\code\\my proj","tool_name":"Edit","tool_input":{"file_path":"C:\\code\\'+$file+'"}}'
 $i=New-Object Diagnostics.ProcessStartInfo; if($sh -eq 'bash'){$i.FileName="$env:ProgramFiles\Git\bin\bash.exe";$i.Arguments='-c "'+$cmd.Replace('"','\"')+'"'}else{$i.FileName='powershell.exe';$i.Arguments='-NoProfile -Command "'+$cmd.Replace('"','\"')+'"'}
 $i.UseShellExecute=$false;$i.RedirectStandardInput=$true;$i.RedirectStandardOutput=$true;$i.RedirectStandardError=$true
 $w=[Diagnostics.Stopwatch]::StartNew(); $q=[Diagnostics.Process]::Start($i); $b=[Text.Encoding]::UTF8.GetBytes($j); $q.StandardInput.BaseStream.Write($b,0,$b.Length); $q.StandardInput.Close(); $o=$q.StandardOutput.ReadToEnd()+$q.StandardError.ReadToEnd(); $q.WaitForExit(); [pscustomobject]@{code=$q.ExitCode;out=$o;ms=$w.ElapsedMilliseconds} }
$uni=[string][char]0x00e9+[char]0x65e5+'.txt'
foreach($sh in 'bash','powershell'){ $r=Hook $sh "ci-$sh" 'PreToolUse' $uni; sleep -m 500; $tx=[IO.File]::ReadAllText($log); Check "hook via $sh" ($r.code -eq 0 -and $r.out -eq '' -and $tx.Contains("claude-code tool Edit $uni")) "exit=$($r.code) out='$($r.out)' $($r.ms)ms" ; $r=Hook $sh "ci-$sh" 'PreToolUse' $uni; "   second run $($r.ms)ms" | Tee-Object -Append "$out\summary.txt" }
sleep 6; Shot '1-room-working'
[W]::PostMessage((Win),0x8001,[IntPtr]0,[IntPtr]0x205)|Out-Null; sleep 2; Shot '1b-menu'; [W]::PostMessage((Win),0x1F,0,0)|Out-Null; sleep 1; [Windows.Forms.SendKeys]::SendWait('{ESC}'); sleep 1; Check 'still answering after the menu' ($null -ne (St))
Invoke-RestMethod http://127.0.0.1:4777/browser -Method Post -ContentType application/json -Body '{"source":"chatgpt","kind":"prompt","sid":"t1"}'|Out-Null; sleep 1; Check 'browser extension signal' ((gc $log -Raw) -match 'chatgpt prompt')
# single instance, close to tray, reopen
Start-Process $exe; sleep 3; Check 'second start keeps one copy' ((Get-Process AgentRoom).Count -eq 1)
[W]::PostMessage((Win),0x10,0,0)|Out-Null; sleep 2; Check 'close hides to tray' (-not [W]::IsWindowVisible((Win)) -and (St)); Shot '2-closed-to-tray'
Start-Process $exe; sleep 2; Check 'opens again' ([W]::IsWindowVisible((Win))); 
# Fake desktop apps in folders shaped like the real ones
$base="$env:TEMP\x\WindowsApps"; $c="$base\Claude_1.0_x64__abc\app"; $g="$base\OpenAI.Codex_1.0_x64__abc\app"; $cli="$env:TEMP\x\bin"; mkdir $c,$g,$cli -Force|Out-Null
cp burn.exe "$c\Claude.exe"; cp burn.exe "$g\ChatGPT.exe"; cp burn.exe "$cli\claude.exe"
$k=Start-Process "$cli\claude.exe" '50 0 8' -PassThru -WindowStyle Hidden; sleep 5; Check 'a claude.exe elsewhere is not the app' (-not (St).apps.claude.running); $k.WaitForExit()
Start-Process "$c\Claude.exe" '22 12 34' -WindowStyle Hidden; Start-Process "$g\ChatGPT.exe" '35 12 34' -WindowStyle Hidden
sleep 7; $s=(St).apps; Check 'apps seen open, not busy' ($s.claude.running -and $s.chatgpt.running -and -not $s.claude.busy -and -not $s.codex.running) ($s|ConvertTo-Json -Compress)
sleep 15; $s=(St).apps; Check 'busy at 22% and 35%' ($s.claude.busy -and $s.chatgpt.busy) ($s|ConvertTo-Json -Compress); Shot '3-apps-busy'
sleep 16; $s=(St).apps; Check 'apps leave' (-not $s.claude.running -and -not $s.chatgpt.running)
# Real Claude Code
npm i -g @anthropic-ai/claude-code 2>&1 | Out-Null; "claude: $(claude --version)" | Tee-Object -Append "$out\summary.txt"
$before=(gc $log).Count; $j=Start-Job { cd $env:TEMP; $env:ANTHROPIC_API_KEY='invalid'; 'hi' | claude -p 2>&1 }; $seen=$false; for($i=0;$i -lt 25;$i++){ sleep 1; if((St).apps.claude.running){$seen=$true}; if($j.State -ne 'Running'){break} }; Receive-Job $j | Out-File "$out\claude.txt"; Stop-Job $j
$new=(gc $log | select -Skip $before) -join ' | '; Check 'real Claude Code reaches the room' ($new -match 'claude-code start' ) $new; Check 'real Claude Code is not counted as the app' (-not $seen)
$keep=[IO.File]::ReadAllText($set); $ps=$keep|ConvertFrom-Json; foreach($e in $ps.hooks.PSObject.Properties){foreach($g in $e.Value){foreach($h in $g.hooks){$h|Add-Member shell powershell -Force}}}; [IO.File]::WriteAllText($set,($ps|ConvertTo-Json -Depth 9))
$before=(gc $log).Count; $j=Start-Job { cd $env:TEMP; $env:ANTHROPIC_API_KEY='invalid'; 'hi' | claude -p 2>&1 }; Wait-Job $j -Timeout 25|Out-Null; Stop-Job $j; $new=(gc $log | select -Skip $before) -join ' | '; Check 'real Claude Code through PowerShell' ($new -match 'claude-code start') $new; [IO.File]::WriteAllText($set,$keep)
# Cost at rest, window open then hidden
function Cost($n){ $q=Get-Process AgentRoom; $a=$q.TotalProcessorTime.TotalSeconds; sleep 10; $q.Refresh(); "INFO $n`: cpu $([math]::Round(($q.TotalProcessorTime.TotalSeconds-$a)*10,2))% of one core, memory $([math]::Round($q.WorkingSet64/1MB)) MB" | Tee-Object -Append "$out\summary.txt" }
Cost 'app process, window open'; 
# update over a running copy
$o=(Get-Process AgentRoom).Id; $p=Start-Process .\Agent-Room-Setup.exe '/S' -PassThru -Wait; Check 'update closes the running copy' ($p.ExitCode -eq 0 -and -not (Get-Process AgentRoom -EA 0))
foreach($sh in 'bash','powershell'){ $r=Hook $sh 'x' 'Stop' 'a'; Check "hook via $sh with the app closed" ($r.code -eq 0 -and $r.out -eq '') "$($r.ms)ms" }
Start-Process $exe '--background'; sleep 5; Check 'background start has no window' ((St) -and -not [W]::IsWindowVisible((Win))); Cost 'started at login, in the tray'
Check 'hooks not duplicated' (([regex]::Matches((gc $set -Raw),'# agent-room')).Count -eq 9)
cp $log "$out\app.log.txt"
# uninstall
$un="$env:LOCALAPPDATA\Programs\Agent Room\Uninstall.exe"; Start-Process $un '/S' -Wait; sleep 8
Check 'uninstall stops the app' (-not (Get-Process AgentRoom -EA 0)); Check 'uninstall removes files' (-not (Test-Path "$env:LOCALAPPDATA\Programs\Agent Room") -and -not (Test-Path "$env:LOCALAPPDATA\Agent Room") -and -not (Test-Path "$env:USERPROFILE\AgentRoom"))
Check 'uninstall removes hooks, keeps yours' (((gc $set -Raw|ConvertFrom-Json)|ConvertTo-Json -Depth 9 -Compress) -eq '{"hooks":{"Stop":[{"hooks":[{"command":"echo mine","type":"command"}]}]},"model":"x"}') (gc $set -Raw)
Check 'uninstall removes login entry' (-not (Get-ItemProperty HKCU:\Software\Microsoft\Windows\CurrentVersion\Run).'Agent Room')
# normal, clicked install
Start-Process .\Agent-Room-Setup.exe; sleep 6; Shot '4-installer'; [Windows.Forms.SendKeys]::SendWait('{ENTER}'); sleep 12; Check 'Finish opens the app' ((St) -and [W]::IsWindowVisible((Win))); Shot '5-after-finish'
Start-Process $exe '--quit' -Wait; Start-Process $exe '--browser'; sleep 8; Shot '6-browser-fallback'; Check 'browser fallback serves the room' ($null -ne (St))
