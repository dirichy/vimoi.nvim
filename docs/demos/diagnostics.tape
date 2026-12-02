Output docs/demos/output/diagnostics.mp4
Source docs/demos/common/settings.tape
Env NVIM_LOG_FILE "/tmp/vimoi-demo-diagnostics.log"

Hide
Type "VIMOI_DEMO=diagnostics nvim -n -i NONE -u docs/demos/init.lua"
Enter
Sleep 3s
Show
Sleep 800ms
# A missing template field is diagnosed and repaired first.
Type `/\.name`
Enter
Type "lcwmissing"
Escape
Sleep 1200ms
Type " e"
Sleep 1400ms
Type "u"
Sleep 1200ms
# A misspelled host function produces a real LuaLS diagnostic on source.
Type "4G0/upper"
Enter
Type "ciwuppper"
Escape
Sleep 1800ms
Type " e"
Sleep 1800ms
Type "u"
Sleep 1600ms
# Hover documentation comes from the hidden output's LSP.
Type "4G0/upper"
Enter
Type "K"
Sleep 2200ms
Screenshot docs/demos/output/diagnostics-hover.png
Sleep 300ms
Type "j"
Sleep 500ms
# Replace the misspelled function through the real host LSP source.
Type "4G0/upper"
Enter
Type "ciwlo"
Sleep 500ms
Ctrl+Space
Sleep 1800ms
Screenshot docs/demos/output/diagnostics-menu.png
Sleep 300ms
Ctrl+Y
Escape
Sleep 1800ms
Screenshot docs/demos/output/diagnostics.png
Sleep 300ms
Hide
Type ":lua dofile('docs/demos/verify.lua')"
Enter
Sleep 1s
Type ":qa!"
Enter
