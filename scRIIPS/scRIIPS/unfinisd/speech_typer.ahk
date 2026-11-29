#Requires AutoHotkey v2.0
#SingleInstance Force
Persistent
DetectHiddenWindows false

; ============================================================================
; Speech Typer - companion for speech_to_text.html
;
; How it works
;   1. This script starts a tiny local web server (built-in Windows PowerShell,
;      nothing to install) that serves speech_to_text.html at
;      http://localhost:48765/ and only accepts phrases from that page.
;   2. "Open speech window" opens that address as a small app window in Chrome
;      or Edge. The address never changes, so the browser asks for the
;      microphone once and then remembers the answer. No browser flags.
;   3. Every recognised phrase is sent to the server, written to a temp file,
;      and typed by this script into whichever program is focused.
;
; Optional local (offline) engine: local_engine.py (Whisper) runs on this PC only.
; Use "Install local engine..." once, tick "Use the local engine", pick a model size.
;
; Put this file in the same folder as speech_to_text.html (and local_engine.py).
;   F9               typing on/off            (default, changeable in the window)
;   Ctrl+Alt+Esc     emergency kill switch    (default, changeable in the window)
;                    exits the script and stops the server
; Chosen keys are saved in speech_typer.ini next to this script.
; ============================================================================

global Port           := 48765
global IniFile        := A_ScriptDir "\speech_typer.ini"
global ToggleKey      := IniRead(IniFile, "Keys", "Toggle", "F9")
global KillKey        := IniRead(IniFile, "Keys", "Kill", "^!Esc")
global ShowHud        := (IniRead(IniFile, "Options", "ShowHud", "1") = "1")
global EnginePort     := 48766
global EngineScript   := A_ScriptDir "\local_engine.py"
global EngineLog      := A_Temp "\speech_typer_engine.log"
global EnginePidFile  := A_Temp "\speech_typer_engine.pid"
global EnginePid      := 0
global UseLocal       := (IniRead(IniFile, "Engine", "Local", "0") = "1")
global ModelSize      := IniRead(IniFile, "Engine", "Model", "small")
global TypingOn       := true
global NL             := Chr(0x2424)        ; newline token used by the page
global HtmlPath       := A_ScriptDir "\speech_to_text.html"
global PhraseFile     := A_Temp "\speech_typer_phrases.txt"
global PidFile        := A_Temp "\speech_typer_server.pid"
global ServerScript   := A_Temp "\speech_typer_server.ps1"
global ServerPid      := 0
global Token          := MakeToken()
global ProcessedLines := 0
global LastHwnd       := 0
global LastEndedNL    := true
global LastPhrase     := ""
global LastHudMsg     := ""

; ------------------------------- HUD overlay --------------------------------
global hud := Gui("+AlwaysOnTop -Caption +ToolWindow +E0x08000020", "Speech Typer HUD")
hud.BackColor := "101820"
hud.SetFont("s11 bold", "Segoe UI")
global hudStatus := hud.Add("Text", "x12 y6 w540 h22 c9CFFB0", "")
hud.SetFont("s10 norm", "Segoe UI")
global hudLast := hud.Add("Text", "x12 y30 w540 h22 cCCCCCC", "")
MonitorGetWorkArea(1, &wl, &wt, &wr, &wb)
hud.Show("NoActivate x" (wl + (wr - wl - 564) // 2) " y" (wb - 66) " w564 h58")
WinSetTransparent(225, hud.Hwnd)
if !ShowHud
    hud.Hide()

; ------------------------------- Main window --------------------------------
global main := Gui("+AlwaysOnTop", "Speech Typer")
main.SetFont("s10", "Segoe UI")
main.MarginX := 12
main.MarginY := 12
main.Add("GroupBox", "x12 y10 w280 h210", "Trigger hotkeys")
main.Add("Text", "x28 y38 w250 h22", "Typing on/off key:")
global hkCtl := main.Add("Hotkey", "x28 y62 w250 h26", ToggleKey)
main.Add("Text", "x28 y98 w250 h22", "Kill switch key (exits script):")
global hkKill := main.Add("Hotkey", "x28 y122 w250 h26", KillKey)
global btnApply := main.Add("Button", "x28 y160 w250 h32", "Apply keys")
main.Add("GroupBox", "x304 y10 w280 h210", "Output into focused app")
global cbSpace := main.Add("Checkbox", "x320 y40 w255 h24 Checked", "Space between phrases")
global cbEnter := main.Add("Checkbox", "x320 y70 w255 h24", "Press Enter after each phrase")
global cbHud := main.Add("Checkbox", "x320 y100 w255 h24" (ShowHud ? " Checked" : ""), "Show HUD overlay")
main.Add("Text", "x320 y134 w255 h82", "Typing off also stops the microphone in the speech window; typing on starts it again. Language (Magyar / English) is chosen in the speech window.")
main.Add("GroupBox", "x12 y232 w572 h162", "Speech engine (local = offline, nothing is uploaded)")
global cbLocal := main.Add("Checkbox", "x28 y258 w540 h24" (UseLocal ? " Checked" : ""), "Use the local engine (Whisper) instead of the browser's online recognition")
main.Add("Text", "x28 y294 w110 h24", "Model size:")
global ddModel := main.Add("DropDownList", "x140 y290 w150", ["tiny", "base", "small", "medium", "large-v3"])
ddModel.Choose(ModelSize)
if (ddModel.Value = 0)
    ddModel.Choose(3)
main.Add("Text", "x300 y294 w270 h24", "bigger = more accurate, but slower")
global btnInstall := main.Add("Button", "x28 y328 w270 h32", "Install local engine...")
global btnEngine  := main.Add("Button", "x306 y328 w262 h32", "(Re)start local engine")
global stEngine   := main.Add("Text", "x28 y368 w540 h22", "")
global btnToggle := main.Add("Button", "x12 y404 w286 h36", "Typing: ON")
global btnOpen   := main.Add("Button", "x304 y404 w280 h36", "Open speech window")
global btnAbout  := main.Add("Button", "x12 y448 w186 h32", "About")
global btnHide   := main.Add("Button", "x206 y448 w186 h32", "Hide")
global btnQuit   := main.Add("Button", "x400 y448 w184 h32", "Quit")
global stMain    := main.Add("Text", "x12 y492 w572 h24", "")

btnApply.OnEvent("Click", ApplyHotkeys)
cbHud.OnEvent("Click", ToggleHud)
cbLocal.OnEvent("Click", SaveEngineOpts)
ddModel.OnEvent("Change", SaveEngineOpts)
btnInstall.OnEvent("Click", InstallEngine)
btnEngine.OnEvent("Click", (*) => StartEngine())
btnToggle.OnEvent("Click", ToggleTyping)
btnOpen.OnEvent("Click", LaunchSpeech)
btnAbout.OnEvent("Click", ShowAbout)
btnHide.OnEvent("Click", (*) => main.Hide())
btnQuit.OnEvent("Click", (*) => ExitApp())
main.OnEvent("Close", (*) => main.Hide())
main.Show("AutoSize")

A_TrayMenu.Add()
A_TrayMenu.Add("Show window", (*) => main.Show())

try {
    Hotkey(ToggleKey, ToggleTyping, "On")
    Hotkey(KillKey, KillSwitch, "On")
} catch {
    ; saved keys were invalid or identical: fall back to the defaults
    try Hotkey(ToggleKey, "Off")
    try Hotkey(KillKey, "Off")
    ToggleKey := "F9"
    KillKey := "^!Esc"
    hkCtl.Value := ToggleKey
    hkKill.Value := KillKey
    Hotkey(ToggleKey, ToggleTyping, "On")
    Hotkey(KillKey, KillSwitch, "On")
}
OnExit(ExitHandler)

StartServer()
if UseLocal
    SetTimer(() => StartEngine(true), -400)
SetTimer(PollPhrases, 80)
SetTimer(RefreshStatus, 700)
SetTimer(RefreshEngineStatus, 2000)
RefreshStatus()

; ------------------------------- Kill switch --------------------------------
KillSwitch(*) {
    ExitApp()
}

ExitHandler(reason, code) {
    global ServerPid, PhraseFile, PidFile, ServerScript
    ; nothing is held down by this script, but release modifiers to be safe
    Send("{Ctrl up}{Alt up}{Shift up}{LWin up}{RWin up}")
    if (ServerPid && ProcessExist(ServerPid))
        try ProcessClose(ServerPid)
    StopEngine()
    try FileDelete(PhraseFile)
    try FileDelete(PidFile)
    try FileDelete(ServerScript)
    return 0
}

; ------------------------------- Controls -----------------------------------
ToggleTyping(*) {
    global TypingOn, btnToggle
    TypingOn := !TypingOn
    btnToggle.Text := TypingOn ? "Typing: ON" : "Typing: PAUSED"
    RefreshStatus()
    SetTimer(SyncState, -10)
}

ToggleHud(*) {
    global ShowHud, cbHud, hud, IniFile
    ShowHud := (cbHud.Value = 1)
    if ShowHud
        hud.Show("NoActivate")
    else
        hud.Hide()
    try IniWrite(ShowHud ? "1" : "0", IniFile, "Options", "ShowHud")
}

ApplyHotkeys(*) {
    global ToggleKey, KillKey, hkCtl, hkKill, IniFile
    newToggle := hkCtl.Value
    newKill := hkKill.Value
    if (newToggle = "" || newKill = "") {
        MsgBox("Pick a key for both the typing toggle and the kill switch.", "Speech Typer", 48)
        return
    }
    if (newToggle = newKill) {
        MsgBox("Use two different keys.", "Speech Typer", 48)
        return
    }
    try Hotkey(ToggleKey, "Off")
    try Hotkey(KillKey, "Off")
    try {
        Hotkey(newToggle, ToggleTyping, "On")
        Hotkey(newKill, KillSwitch, "On")
        ToggleKey := newToggle
        KillKey := newKill
        try IniWrite(ToggleKey, IniFile, "Keys", "Toggle")
        try IniWrite(KillKey, IniFile, "Keys", "Kill")
    } catch as e {
        MsgBox("Could not use those keys:`n" e.Message, "Speech Typer", 48)
        try Hotkey(newToggle, "Off")
        try Hotkey(newKill, "Off")
        try Hotkey(ToggleKey, ToggleTyping, "On")
        try Hotkey(KillKey, KillSwitch, "On")
        hkCtl.Value := ToggleKey
        hkKill.Value := KillKey
    }
    RefreshStatus()
}

ShowAbout(*) {
    MsgBox("Speech Typer`n`n"
        . "Made by Dani, who is handicapped (in Hungarian: mozgássérült), "
        . "building accessibility tools where game companies don't.`n`n"
        . "Speech recognition runs in speech_to_text.html (Chrome or Edge). "
        . "This script serves that page locally and types the recognised "
        . "phrases into the focused program.",
        "About Speech Typer", 64)
}

FindBrowser() {
    pf86 := EnvGet("ProgramFiles(x86)")
    local86 := EnvGet("LocalAppData")
    candidates := [
        A_ProgramFiles "\Google\Chrome\Application\chrome.exe",
        pf86 "\Google\Chrome\Application\chrome.exe",
        local86 "\Google\Chrome\Application\chrome.exe",
        pf86 "\Microsoft\Edge\Application\msedge.exe",
        A_ProgramFiles "\Microsoft\Edge\Application\msedge.exe"
    ]
    for path in candidates {
        if FileExist(path)
            return path
    }
    return ""
}

LaunchSpeech(*) {
    global Port
    if (HttpGet("http://127.0.0.1:" Port "/ping", 800) != "ok") {
        if !StartServer()
            return
    }
    exe := FindBrowser()
    if (exe = "") {
        MsgBox("Chrome or Edge was not found. Open http://localhost:" Port "/ in Chrome or Edge yourself.", "Speech Typer", 48)
        return
    }
    suffix := "/?auto=1&engine=browser"
    if (cbLocal.Value) {
        if (HttpGet("http://127.0.0.1:" EnginePort "/ping", 400) = "")
            StartEngine()
        suffix := "/?auto=1&engine=local"
    }
    Run('"' exe '" --app=http://localhost:' Port suffix)
}

; ------------------------------- Local engine -------------------------------
SaveEngineOpts(*) {
    global cbLocal, ddModel, IniFile
    try IniWrite(cbLocal.Value ? "1" : "0", IniFile, "Engine", "Local")
    try IniWrite(ddModel.Text, IniFile, "Engine", "Model")
}

; returns "py -3" or "python" when Python 3.9+ is available, otherwise ""
FindPython() {
    for cmd in ["py -3", "python"] {
        code := -1
        try code := RunWait(A_ComSpec ' /c ' cmd ' -c "import sys; sys.exit(0 if sys.version_info >= (3, 9) else 1)"', , "Hide")
        if (code = 0)
            return cmd
    }
    return ""
}

PythonHasWhisper(py) {
    code := -1
    try code := RunWait(A_ComSpec ' /c ' py ' -c "import faster_whisper"', , "Hide")
    return (code = 0)
}

InstallEngine(*) {
    py := FindPython()
    if (py = "") {
        MsgBox("Python 3.9 or newer was not found.`n`n"
            . "Install it from python.org (tick 'Add python.exe to PATH'), then click this button again.",
            "Speech Typer", 48)
        return
    }
    answer := MsgBox("This installs the 'faster-whisper' package with pip (a few hundred MB with its parts).`n`n"
        . "The speech model downloads once, the first time the engine starts "
        . "(tiny about 75 MB, base 140 MB, small 460 MB, medium 1.5 GB, large-v3 3 GB). "
        . "After that nothing leaves your PC.`n`nContinue?",
        "Install local engine", "YesNo Iconi")
    if (answer != "Yes")
        return
    ; visible console so the progress can be seen; close it when it says it is done
    Run(A_ComSpec ' /k ' py ' -m pip install --upgrade faster-whisper')
}

StartEngine(quiet := false) {
    global EnginePid, EnginePort, EngineScript, EngineLog, EnginePidFile, Token, Port, ddModel
    if !FileExist(EngineScript) {
        if !quiet
            MsgBox("local_engine.py was not found next to this script:`n" EngineScript, "Speech Typer", 48)
        return false
    }
    py := FindPython()
    if (py = "") {
        if !quiet
            MsgBox("Python 3.9 or newer was not found. Use 'Install local engine...' for instructions.", "Speech Typer", 48)
        return false
    }
    if !PythonHasWhisper(py) {
        if !quiet
            MsgBox("The local engine is not installed yet. Click 'Install local engine...' first.", "Speech Typer", 48)
        return false
    }
    StopEngine()
    model := (ddModel.Text != "") ? ddModel.Text : "small"
    cmd := A_ComSpec ' /c ' py ' -u "' EngineScript '" --port ' EnginePort ' --model ' model
        . ' --token ' Token ' --origin http://localhost:' Port ' --origin http://127.0.0.1:' Port
        . ' --pidfile "' EnginePidFile '" > "' EngineLog '" 2>&1'
    Run(cmd, , "Hide", &pid)
    EnginePid := pid
    return true
}

StopEngine() {
    global EnginePid
    if (EnginePid && ProcessExist(EnginePid))
        try RunWait('taskkill /PID ' EnginePid ' /T /F', , "Hide")
    EnginePid := 0
    KillOldEngine()
}

KillOldEngine() {
    global EnginePidFile
    if !FileExist(EnginePidFile)
        return
    try {
        oldPid := Trim(FileRead(EnginePidFile))
        if (IsInteger(oldPid) && ProcessExist(oldPid)) {
            procName := ""
            for proc in ComObjGet("winmgmts:").ExecQuery("SELECT Name FROM Win32_Process WHERE ProcessId=" oldPid)
                procName := proc.Name
            if (InStr(StrLower(procName), "python") = 1) {
                RunWait('taskkill /PID ' oldPid ' /T /F', , "Hide")
                Sleep(300)
            }
        }
    }
    try FileDelete(EnginePidFile)
}

RefreshEngineStatus() {
    global EnginePort, stEngine
    txt := HttpGet("http://127.0.0.1:" EnginePort "/ping", 400)
    if (txt = "") {
        stEngine.Text := "Local engine: not running"
        return
    }
    if InStr(txt, '"ready": true') {
        mdl := "", dev := ""
        if RegExMatch(txt, '"model": "([^"]*)"', &m1)
            mdl := m1[1]
        if RegExMatch(txt, '"device": "([^"]*)"', &m2)
            dev := m2[1]
        stEngine.Text := "Local engine: ready (" mdl ", " dev ")"
    } else {
        msg := "loading"
        if RegExMatch(txt, '"message": "([^"]*)"', &m3)
            msg := m3[1]
        stEngine.Text := "Local engine: " msg
    }
}

; ------------------------------- Local server -------------------------------
MakeToken() {
    t := ""
    try t := ComObject("Scriptlet.TypeLib").GUID
    t := RegExReplace(t, "[^0-9A-Fa-f]")
    while (StrLen(t) < 32)
        t .= Format("{:08x}", Random(0, 0x7FFFFFFF))
    return t
}

HttpGet(url, timeoutMs := 1500) {
    try {
        req := ComObject("WinHttp.WinHttpRequest.5.1")
        req.SetProxy(1)
        req.SetTimeouts(timeoutMs, timeoutMs, timeoutMs, timeoutMs)
        req.Open("GET", url, false)
        req.Send()
        return req.ResponseText
    } catch {
        return ""
    }
}

HttpPost(url, body, timeoutMs := 1500) {
    global Token
    try {
        req := ComObject("WinHttp.WinHttpRequest.5.1")
        req.SetProxy(1)
        req.SetTimeouts(timeoutMs, timeoutMs, timeoutMs, timeoutMs)
        req.Open("POST", url, false)
        req.SetRequestHeader("X-STT-Token", Token)
        req.SetRequestHeader("Content-Type", "text/plain")
        req.Send(body)
        return req.Status
    } catch {
        return 0
    }
}

; tells the speech page to start (typing on) or stop (typing off) its microphone
SyncState() {
    global Port, TypingOn
    HttpPost("http://127.0.0.1:" Port "/ctl", TypingOn ? "on" : "off")
}

KillOldServer() {
    global PidFile
    if !FileExist(PidFile)
        return
    try {
        oldPid := Trim(FileRead(PidFile))
        if (IsInteger(oldPid) && ProcessExist(oldPid)) {
            procName := ""
            for proc in ComObjGet("winmgmts:").ExecQuery("SELECT Name FROM Win32_Process WHERE ProcessId=" oldPid)
                procName := proc.Name
            if (StrLower(procName) = "powershell.exe") {
                ProcessClose(oldPid)
                Sleep(300)
            }
        }
    }
}

StartServer() {
    global ServerPid, PhraseFile, PidFile, ServerScript, Port, Token, HtmlPath, ProcessedLines
    if !FileExist(HtmlPath) {
        MsgBox("speech_to_text.html was not found next to this script:`n" HtmlPath, "Speech Typer", 48)
        return false
    }
    KillOldServer()
    ProcessedLines := 0
    try FileDelete(PhraseFile)
    try FileDelete(ServerScript)
    FileAppend(ServerSource(), ServerScript, "UTF-8")
    cmd := 'powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' ServerScript '"'
        . ' -Port ' Port ' -Html "' HtmlPath '" -Token ' Token
        . ' -Out "' PhraseFile '" -PidFile "' PidFile '"'
    Run(cmd, , "Hide", &pid)
    ServerPid := pid
    Loop 50 {
        Sleep(100)
        if (HttpGet("http://127.0.0.1:" Port "/ping", 800) = "ok") {
            SyncState()
            return true
        }
    }
    MsgBox("The local helper did not start.`n`n"
        . "Possible causes: another program is using port " Port ", or PowerShell is blocked on this PC.",
        "Speech Typer", 48)
    return false
}

ServerSource() {
    src := "
(LTrim
param([int]$Port, [string]$Html, [string]$Token, [string]$Out, [string]$PidFile)
$ErrorActionPreference = 'Stop'
$utf8 = New-Object System.Text.UTF8Encoding($false)
$listener = New-Object System.Net.HttpListener
$listener.Prefixes.Add('http://127.0.0.1:' + $Port + '/')
$listener.Prefixes.Add('http://localhost:' + $Port + '/')
$listener.Start()
[System.IO.File]::WriteAllText($Out, '', $utf8)
[System.IO.File]::WriteAllText($PidFile, [string]$PID, $utf8)
$seq = 0
$ver = 1
$state = 'on'
$pending = New-Object System.Collections.ArrayList
$tab = [string][char]9
$lf = [string][char]10
$cr = [string][char]13
$own1 = 'http://localhost:' + $Port
$own2 = 'http://127.0.0.1:' + $Port
function Send-Text($res, $code, $type, $text) {
  $b = $utf8.GetBytes($text)
  $res.StatusCode = $code
  $res.ContentType = $type
  $res.ContentLength64 = $b.Length
  $res.OutputStream.Write($b, 0, $b.Length)
}
function Authorized($req) {
  $origin = $req.Headers['Origin']
  $okOrigin = (-not $origin) -or ($origin -eq $own1) -or ($origin -eq $own2)
  return (($req.Headers['X-STT-Token'] -eq $Token) -and $okOrigin)
}
function Read-Body($req) {
  $reader = New-Object System.IO.StreamReader($req.InputStream, [System.Text.Encoding]::UTF8)
  $text = $reader.ReadToEnd()
  $reader.Close()
  return $text
}
function Handle($ctx) {
  $req = $ctx.Request
  $res = $ctx.Response
  $keep = $false
  try {
    $path = $req.Url.AbsolutePath
    if ($req.HttpMethod -eq 'GET' -and ($path -eq '/' -or $path -eq '/index.html')) {
      $page = [System.IO.File]::ReadAllText($Html, [System.Text.Encoding]::UTF8).Replace('__STT_TOKEN__', $Token)
      $res.AddHeader('Cache-Control', 'no-store')
      Send-Text $res 200 'text/html; charset=utf-8' $page
    } elseif ($req.HttpMethod -eq 'GET' -and $path -eq '/ping') {
      Send-Text $res 200 'text/plain' 'ok'
    } elseif ($req.HttpMethod -eq 'POST' -and $path -eq '/phrase') {
      if (Authorized $req) {
        $body = (Read-Body $req).Replace($cr, '').Replace($lf, ' ')
        if ($body.Length -gt 0 -and $body.Length -lt 4000) {
          $script:seq++
          [System.IO.File]::AppendAllText($Out, ([string]$script:seq + $tab + $body + $lf), $utf8)
        }
        $res.StatusCode = 204
      } else {
        $res.StatusCode = 403
      }
    } elseif ($req.HttpMethod -eq 'POST' -and $path -eq '/ctl') {
      if (Authorized $req) {
        $body = (Read-Body $req).Trim()
        if (($body -eq 'on' -or $body -eq 'off') -and $body -ne $script:state) {
          $script:state = $body
          $script:ver++
        }
        $res.StatusCode = 204
      } else {
        $res.StatusCode = 403
      }
    } elseif ($req.HttpMethod -eq 'GET' -and $path -eq '/wait') {
      if (Authorized $req) {
        $v = 0
        [void][int]::TryParse([string]$req.QueryString['v'], [ref]$v)
        if ($v -ne $script:ver) {
          Send-Text $res 200 'text/plain' ([string]$script:ver + ':' + $script:state)
        } else {
          [void]$script:pending.Add(@{ ctx = $ctx; v = $v; t = [DateTime]::UtcNow })
          $keep = $true
        }
      } else {
        $res.StatusCode = 403
      }
    } else {
      $res.StatusCode = 404
    }
  } catch {
    try { $res.StatusCode = 500 } catch { }
  } finally {
    if (-not $keep) {
      try { $res.Close() } catch { }
    }
  }
}
$task = $listener.GetContextAsync()
while ($listener.IsListening) {
  if ($task.Wait(100)) {
    $ctx = $task.Result
    $task = $listener.GetContextAsync()
    Handle $ctx
  }
  if ($pending.Count -gt 0) {
    $now = [DateTime]::UtcNow
    foreach ($p in @($pending.ToArray())) {
      if ($p.v -ne $ver -or ($now - $p.t).TotalSeconds -gt 20) {
        $r = $p.ctx.Response
        try { Send-Text $r 200 'text/plain' ([string]$ver + ':' + $state) } catch { }
        try { $r.Close() } catch { }
        $pending.Remove($p)
      }
    }
  }
}
)"
    return src
}

; ------------------------------- Typing -------------------------------------
PollPhrases() {
    global PhraseFile, ProcessedLines, TypingOn
    if !FileExist(PhraseFile)
        return
    try content := FileRead(PhraseFile, "UTF-8")
    catch
        return
    lines := StrSplit(content, "`n")
    complete := lines.Length - 1            ; the last piece is empty or a partial line
    while (ProcessedLines < complete) {
        ProcessedLines += 1
        line := lines[ProcessedLines]
        pos := InStr(line, "`t")
        if (!pos)
            continue
        text := SubStr(line, pos + 1)
        if (text = "")
            continue
        if !TypingOn
            continue
        if IsOwnWindowActive()
            continue
        TypePhrase(text)
    }
}

IsOwnWindowActive() {
    global main
    active := WinExist("A")
    if (!active)
        return false
    if (active = main.Hwnd)
        return true
    try t := WinGetTitle(active)
    catch
        return false
    return (InStr(t, "Speech to Text") = 1)
}

TypePhrase(text) {
    global NL, LastHwnd, LastEndedNL, LastPhrase, cbSpace, cbEnter
    active := WinExist("A")
    parts := StrSplit(text, NL)
    atLineStart := (active != LastHwnd) || LastEndedNL
    for i, part in parts {
        if (i > 1) {
            Send("{Enter}")
            atLineStart := true
        }
        if (part = "")
            continue
        out := part
        if (!atLineStart && cbSpace.Value && !RegExMatch(part, "^[.,?!:;]"))
            out := " " out
        SendText(out)
        atLineStart := false
    }
    if cbEnter.Value {
        Send("{Enter}")
        atLineStart := true
    }
    LastHwnd := active
    LastEndedNL := atLineStart
    LastPhrase := StrReplace(text, NL, " / ")
    SetHudLast(LastPhrase)
}

; ------------------------------- HUD helpers --------------------------------
RefreshStatus() {
    global ServerPid, TypingOn, ToggleKey
    if (!ServerPid || !ProcessExist(ServerPid))
        UpdateHud("[ERROR] helper not running - click Open speech window", "FF9A9A")
    else if !TypingOn
        UpdateHud("[PAUSED] press " ToggleKey " to resume", "FFD27F")
    else if IsOwnWindowActive()
        UpdateHud("[ON] focus another program to type", "FFD27F")
    else
        UpdateHud("[ON] typing into the focused program", "9CFFB0")
}

UpdateHud(msg, color) {
    global hudStatus, stMain, LastHudMsg
    if (msg = LastHudMsg)
        return
    LastHudMsg := msg
    hudStatus.SetFont("c" color)
    hudStatus.Text := msg
    stMain.Text := msg
}

SetHudLast(text) {
    global hudLast
    if (StrLen(text) > 80)
        text := SubStr(text, 1, 77) "..."
    hudLast.Text := "Last: " text
}
