#Requires AutoHotkey v2.0
#SingleInstance Force
Persistent

; FX Studio Launcher v2
; Opens fx_studio_v2.html in its own Chrome/Edge window with the camera permission
; pre-granted, sets the camera startup options, gives you global hotkeys that you
; can change, and lets you save your own custom effects as files.
; Put this file in the same folder as fx_studio_v2.html.
;
; Tabs:  Launch (file, camera startup settings)
;        Hotkeys (click a box, press the key you want, press Apply)
;        Effects (write and save custom GLSL effects)

global cfg := A_ScriptDir "\fx_launcher.ini"
global effDir := A_ScriptDir "\effects"
global effJs := A_ScriptDir "\fx_effects.js"
global presJs := A_ScriptDir "\fx_presets.js"
global fxTitle := ""

OnError(LogError)
LogError(err, mode) {
    try FileAppend(FormatTime(, "yyyy-MM-dd HH:mm:ss") "  " err.Message "  (line " err.Line ")  " err.What "`n", A_ScriptDir "\fx_launcher_error.log", "UTF-8")
    MsgBox("The launcher hit a problem:`n`n" err.Message "`nLine: " err.Line "`n`nDetails were saved to fx_launcher_error.log", "FX Studio Launcher", 16 + 262144)
    return 1
}

FindBrowser() {
    candidates := [
        EnvGet("ProgramFiles") "\Google\Chrome\Application\chrome.exe",
        EnvGet("ProgramFiles(x86)") "\Google\Chrome\Application\chrome.exe",
        EnvGet("LocalAppData") "\Google\Chrome\Application\chrome.exe",
        EnvGet("ProgramFiles(x86)") "\Microsoft\Edge\Application\msedge.exe",
        EnvGet("ProgramFiles") "\Microsoft\Edge\Application\msedge.exe"
    ]
    for p in candidates {
        if FileExist(p)
            return p
    }
    return ""
}

try DirCreate(effDir)

tpl := "uniform float u_strength;`r`nvec4 fx(vec2 uv) {`r`n  vec4 c = texture2D(uTex, uv);`r`n  c.rgb = mix(c.rgb, 1.-c.rgb, u_strength*step(.5, sin(uTime*10.)));`r`n  return c;`r`n}"

; Every hotkey action: the key the launcher sends to the FX Studio window.
global acts := [
    {id: "fx1", label: "Effect 1", def: "F6", send: "1"},
    {id: "fx2", label: "Effect 2", def: "F7", send: "2"},
    {id: "fx3", label: "Effect 3", def: "F8", send: "3"},
    {id: "fx4", label: "Effect 4", def: "", send: "4"},
    {id: "fx5", label: "Effect 5", def: "", send: "5"},
    {id: "off", label: "All effects off", def: "", send: "0"},
    {id: "burst", label: "Burst", def: "F9", send: "{Space}"},
    {id: "panel", label: "Show/hide panel", def: "F10", send: "h"},
    {id: "cam", label: "Next camera", def: "F11", send: "c"},
    {id: "quit", label: "Quit launcher", def: "F12", send: ""}
]

g := Gui("+AlwaysOnTop", "FX Studio Launcher v2")
g.SetFont("s10")
tabs := g.Add("Tab3", "w510 h480", ["Launch", "Hotkeys", "Effects"])

; ---------------- Tab 1: Launch ----------------
tabs.UseTab(1)
g.Add("Text", "Section", "FX Studio HTML file:")
startFile := IniRead(cfg, "s", "file", A_ScriptDir "\fx_studio_v2.html")
if !FileExist(startFile)
    startFile := A_ScriptDir "\fx_studio_v2.html"
edFile := g.Add("Edit", "xs w400", startFile)
btnBrowse := g.Add("Button", "x+5 yp-1 w80", "Browse")
cbAuto := g.Add("Checkbox", "xs" . (IniRead(cfg, "s", "auto", "1") = "1" ? " Checked" : ""), "Start the camera automatically")
cbClean := g.Add("Checkbox", "xs" . (IniRead(cfg, "s", "clean", "0") = "1" ? " Checked" : ""), "Start with the control panel hidden")
g.Add("Text", "xs y+12", "Camera startup settings (sent to FX Studio when you press Launch):")
g.Add("Text", "xs y+8 w80", "Resolution")
ddRes := g.Add("DropDownList", "x+5 yp-3 w130 Choose" . IniRead(cfg, "s", "res", "1"), ["Page setting", "640x480", "1280x720", "1920x1080"])
g.Add("Text", "x+15 yp+3 w75", "Frame rate")
ddFps := g.Add("DropDownList", "x+5 yp-3 w110 Choose" . IniRead(cfg, "s", "fps", "1"), ["Page setting", "15", "24", "30", "60"])
g.Add("Text", "xs y+10 w80", "Mirror")
ddMir := g.Add("DropDownList", "x+5 yp-3 w130 Choose" . IniRead(cfg, "s", "mir", "1"), ["Page setting", "On", "Off"])
g.Add("Text", "x+15 yp+3 w75", "Camera")
edCam := g.Add("Edit", "x+5 yp-3 w110", IniRead(cfg, "s", "cam", ""))
g.Add("Text", "xs y+6 w470", "Camera = part of the camera's name (for example Logitech). Empty = the last used or default camera.")
g.Add("Text", "xs y+10 w80", "Preset file")
edPreFile := g.Add("Edit", "x+5 yp-3 w305", IniRead(cfg, "s", "prefile", ""))
btnPreBrowse := g.Add("Button", "x+5 yp-1 w80", "Browse")
g.Add("Text", "xs y+10 w80", "Preset")
cbPre := g.Add("ComboBox", "x+5 yp-3 w200", [])
cbPre.Text := IniRead(cfg, "s", "pre", "")
g.Add("Text", "x+10 yp+3 w180", "loaded when FX Studio starts")
btnLaunch := g.Add("Button", "xs y+14 w120 Default", "Launch")
btnClose := g.Add("Button", "x+5 w120", "Close FX Studio")
btnAbout := g.Add("Button", "x+5 w80", "About")

; ---------------- Tab 2: Hotkeys ----------------
tabs.UseTab(2)
g.Add("Text", "Section w470", "Global hotkeys work while you are in a game. Click a box and press the key (or combination) you want, then press Apply. Delete/Backspace clears a box.")
for i, a in acts {
    a.cur := ""
    if i = 1
        g.Add("Text", "xs y+12 w115", a.label)
    else if Mod(i, 2) = 1
        g.Add("Text", "xs y+10 w115", a.label)
    else
        g.Add("Text", "x+15 yp+3 w115", a.label)
    a.ctl := g.Add("Hotkey", "x+4 yp-3 w100", IniRead(cfg, "keys", a.id, a.def))
    if a.id = "quit"
        a.cb := (*) => ExitApp()
    else
        a.cb := MakeCb(a.send)
}
btnApply := g.Add("Button", "xs y+16 w120", "Apply hotkeys")
btnDefaults := g.Add("Button", "x+5 w120", "Defaults")
g.Add("Text", "xs y+10 w470", "Effects 4 and 5 are the first custom effects in FX Studio's list. Keys are sent to the FX Studio window without switching to it. If one does not register, click the FX Studio window once.")

; ---------------- Tab 3: Effects ----------------
tabs.UseTab(3)
g.Add("Text", "Section", "Saved:")
lbFx := g.Add("ListBox", "xs w130 r10")
g.Add("Text", "x+10 yp", "Name:")
edName := g.Add("Edit", "xp w330", "")
g.Add("Text", "xp", "GLSL code (must define vec4 fx(vec2 uv)):")
edCode := g.Add("Edit", "xp w330 r6 HScroll -Wrap", tpl)
edCode.SetFont("s9", "Consolas")
g.Add("Text", "xp", "JavaScript (optional): text overlay and sound:")
edJs := g.Add("Edit", "xp w330 r4 HScroll -Wrap", "")
edJs.SetFont("s9", "Consolas")
btnSave := g.Add("Button", "xp w90", "Save")
btnDel := g.Add("Button", "x+5 w90", "Delete")
btnNew := g.Add("Button", "x+5 w70", "New")
btnOpen := g.Add("Button", "x+5 w80", "Folder")
g.Add("Text", "xs y+8 w470", "Each 'uniform float u_name;' becomes a 0-1 slider. The JavaScript box is optional. Press Launch to load saved effects.")

tabs.UseTab(0)
stText := g.Add("Text", "xm w510", "Ready.")

btnBrowse.OnEvent("Click", Browse)
btnPreBrowse.OnEvent("Click", BrowsePre)
edPreFile.OnEvent("LoseFocus", (*) => LoadPresetNames())
btnLaunch.OnEvent("Click", Launch)
btnClose.OnEvent("Click", (*) => CloseFx())
btnAbout.OnEvent("Click", About)
btnApply.OnEvent("Click", ApplyHotkeys)
btnDefaults.OnEvent("Click", ResetHotkeys)
lbFx.OnEvent("Change", LoadSel)
btnSave.OnEvent("Click", SaveEffect)
btnDel.OnEvent("Click", DeleteEffect)
btnNew.OnEvent("Click", NewEffect)
btnOpen.OnEvent("Click", (*) => Run('explorer "' effDir '"'))
g.OnEvent("Close", (*) => ExitApp())
OnExit((*) => CloseFx())

BuildEffectsJs()
RefreshList()
LoadPresetNames()
ApplyHotkeys()
stText.Value := "Ready."
g.Show()

MakeCb(k) {
    return (*) => SendFx(k)
}

ApplyHotkeys(*) {
    seen := Map()
    for a in acts {
        k := a.ctl.Value
        if k = ""
            continue
        if seen.Has(k) {
            MsgBox("The key '" k "' is used for both '" seen[k] "' and '" a.label "'. Please change one of them.", "FX Studio Launcher", 48 + 262144)
            return
        }
        seen[k] := a.label
    }
    for a in acts {
        if a.cur != ""
            try Hotkey(a.cur, "Off")
        a.cur := a.ctl.Value
        if a.cur != ""
            try Hotkey(a.cur, a.cb, "On")
        IniWrite(a.cur, cfg, "keys", a.id)
    }
    stText.Value := "Hotkeys applied."
}

ResetHotkeys(*) {
    for a in acts
        a.ctl.Value := a.def
    ApplyHotkeys()
}

Browse(*) {
    g.Opt("+OwnDialogs")
    f := FileSelect(1, A_ScriptDir, "Choose fx_studio_v2.html", "HTML (*.html)")
    if f != ""
        edFile.Value := f
}

BrowsePre(*) {
    g.Opt("+OwnDialogs")
    f := FileSelect(1, A_ScriptDir, "Choose the presets file (fx_presets.json)", "Presets (*.json)")
    if f != "" {
        edPreFile.Value := f
        LoadPresetNames()
    }
}

; Fills the Preset list with the names found in the chosen presets file.
LoadPresetNames() {
    keep := cbPre.Text
    cbPre.Delete()
    f := Trim(edPreFile.Value)
    if f != "" && FileExist(f) {
        txt := FileRead(f, "UTF-8")
        names := []
        pos := 1
        while pos := RegExMatch(txt, '(?m)^ "([^"\\]+)"\s*:\s*\{', &m, pos) {
            names.Push(m[1])
            pos := m.Pos + m.Len
        }
        if names.Length
            cbPre.Add(names)
    }
    cbPre.Text := keep
}

; Writes fx_presets.js next to fx_studio_v2.html from the chosen presets file.
BuildPresetsJs() {
    body := "window.FX_PRESETS={};"
    f := Trim(edPreFile.Value)
    if f != "" && FileExist(f) {
        txt := Trim(FileRead(f, "UTF-8"))
        if SubStr(txt, 1, 1) = "{"
            body := "window.FX_PRESETS=" . txt . ";"
    }
    try FileDelete(presJs)
    FileAppend(body, presJs, "UTF-8-RAW")
}

RefreshList(sel := "") {
    lbFx.Delete()
    names := []
    Loop Files, effDir "\*.glsl"
        names.Push(RegExReplace(A_LoopFileName, "i)\.glsl$", ""))
    if names.Length
        lbFx.Add(names)
    if sel != ""
        try lbFx.Choose(sel)
}

LoadSel(*) {
    n := lbFx.Text
    if n = ""
        return
    edName.Value := n
    edCode.Value := FileRead(effDir "\" n ".glsl", "UTF-8")
    jp := effDir "\" n ".js"
    edJs.Value := FileExist(jp) ? FileRead(jp, "UTF-8") : ""
}

NewEffect(*) {
    global tpl
    edName.Value := ""
    edCode.Value := tpl
    edJs.Value := ""
}

SaveEffect(*) {
    name := Trim(RegExReplace(edName.Value, "[^\w \-]", ""))
    if name = "" {
        MsgBox("Please type a name for the effect (letters, numbers and spaces).", "FX Studio Launcher", 48 + 262144)
        return
    }
    code := edCode.Value
    if !InStr(code, "fx(") {
        MsgBox("The effect needs a function called fx, for example:`n`nvec4 fx(vec2 uv) { return texture2D(uTex, uv); }", "FX Studio Launcher", 48 + 262144)
        return
    }
    path := effDir "\" name ".glsl"
    try DirCreate(effDir)
    try FileDelete(path)
    FileAppend(code, path, "UTF-8-RAW")
    jsPath := effDir "\" name ".js"
    try FileDelete(jsPath)
    if Trim(edJs.Value) != ""
        FileAppend(edJs.Value, jsPath, "UTF-8-RAW")
    BuildEffectsJs()
    RefreshList(name)
    stText.Value := "Saved '" name "'. Press Launch to start FX Studio with it."
}

DeleteEffect(*) {
    n := lbFx.Text
    if n = ""
        return
    if MsgBox("Delete the saved effect '" n "'?", "FX Studio Launcher", 4 + 32 + 262144) != "Yes"
        return
    try FileDelete(effDir "\" n ".glsl")
    try FileDelete(effDir "\" n ".js")
    BuildEffectsJs()
    RefreshList()
    stText.Value := "Deleted '" n "'."
}

JsStr(t) {
    t := StrReplace(t, "\", "\\")
    t := StrReplace(t, '"', '\"')
    t := StrReplace(t, "`r`n", "\n")
    t := StrReplace(t, "`n", "\n")
    t := StrReplace(t, "`r", "\n")
    t := StrReplace(t, "`t", "\t")
    return '"' t '"'
}

; Writes fx_effects.js next to fx_studio_v2.html. The page loads it on start.
BuildEffectsJs() {
    out := "window.FX_CUSTOM=["
    first := true
    Loop Files, effDir "\*.glsl" {
        code := FileRead(A_LoopFileFullPath, "UTF-8")
        name := RegExReplace(A_LoopFileName, "i)\.glsl$", "")
        jsPath := effDir "\" name ".js"
        js := FileExist(jsPath) ? FileRead(jsPath, "UTF-8") : ""
        out .= (first ? "" : ",") . "{name:" . JsStr(name) . ",code:" . JsStr(code) . ",js:" . JsStr(js) . "}"
        first := false
    }
    out .= "];"
    try FileDelete(effJs)
    FileAppend(out, effJs, "UTF-8-RAW")
}

Launch(*) {
    global fxTitle
    file := edFile.Value
    if !FileExist(file) {
        MsgBox("File not found:`n" file, "FX Studio Launcher", 16 + 262144)
        return
    }
    exe := FindBrowser()
    if exe = "" {
        MsgBox("Chrome or Edge was not found.", "FX Studio Launcher", 16 + 262144)
        return
    }
    CloseFx()
    ; fx_effects.js must sit next to the HTML file, so write it there too
    BuildEffectsJs()
    BuildPresetsJs()
    SplitPath(file,, &htmlDir)
    if htmlDir != A_ScriptDir {
        try FileCopy(effJs, htmlDir "\fx_effects.js", 1)
        try FileCopy(presJs, htmlDir "\fx_presets.js", 1)
    }

    ; options passed to the page in the address
    parts := []
    if cbAuto.Value
        parts.Push("auto")
    if cbClean.Value
        parts.Push("clean")
    if ddRes.Value > 1
        parts.Push("res=" . ddRes.Text)
    if ddFps.Value > 1
        parts.Push("fps=" . ddFps.Text)
    if ddMir.Value > 1
        parts.Push("mirror=" . (ddMir.Value = 2 ? "1" : "0"))
    cam := Trim(RegExReplace(edCam.Value, "[^\w \-\.\(\)]", ""))
    if cam != ""
        parts.Push("cam=" . StrReplace(cam, " ", "%20"))
    pre := Trim(RegExReplace(cbPre.Text, "[^\w \-\.]", ""))
    if pre != ""
        parts.Push("preset=" . StrReplace(pre, " ", "%20"))
    qs := ""
    for part in parts
        qs := qs . (qs = "" ? "" : "&") . part
    url := "file:///" . StrReplace(StrReplace(file, "\", "/"), " ", "%20")
    if qs != ""
        url := url . "?" . qs

    prof := A_ScriptDir "\fx_profile"
    cmd := '"' exe '" --app="' url '" --user-data-dir="' prof '"'
        . " --use-fake-ui-for-media-stream --autoplay-policy=no-user-gesture-required"
        . " --test-type --window-size=1280,760 --no-first-run --no-default-browser-check"
    try {
        Run(cmd)
    } catch as e {
        MsgBox("Could not start the browser:`n" e.Message, "FX Studio Launcher", 16 + 262144)
        return
    }
    SplitPath(exe, &name)
    fxTitle := "FX Studio ahk_exe " name
    IniWrite(file, cfg, "s", "file")
    IniWrite(cbAuto.Value, cfg, "s", "auto")
    IniWrite(cbClean.Value, cfg, "s", "clean")
    IniWrite(ddRes.Value, cfg, "s", "res")
    IniWrite(ddFps.Value, cfg, "s", "fps")
    IniWrite(ddMir.Value, cfg, "s", "mir")
    IniWrite(cam, cfg, "s", "cam")
    IniWrite(pre, cfg, "s", "pre")
    IniWrite(Trim(edPreFile.Value), cfg, "s", "prefile")
    if WinWait(fxTitle,, 15)
        stText.Value := "FX Studio is running. In OBS use Window Capture on the 'FX Studio' window."
    else
        stText.Value := "Started, but the window did not appear yet."
}

CloseFx() {
    global fxTitle
    if fxTitle != "" && WinExist(fxTitle)
        WinClose(fxTitle)
}

SendFx(k) {
    global fxTitle
    if fxTitle = "" || !WinExist(fxTitle)
        return
    try ControlSend(k,, fxTitle)
}

About(*) {
    word := "mozg" . Chr(225) . "ss" . Chr(233) . "r" . Chr(252) . "lt"
    txt := "FX Studio Launcher v2`n`n"
        . "Made by Dani.`n`n"
        . "I am mobility-impaired (in Hungarian: " . word . "), "
        . "and I build game-accessibility tools where game companies don't.`n`n"
        . "Written with the help of an AI (Claude). It may contain bugs."
    MsgBox(txt, "About FX Studio Launcher", 64 + 262144)
}
