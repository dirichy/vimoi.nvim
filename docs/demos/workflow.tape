Output docs/demos/output/workflow.mp4
Source docs/demos/common/settings.tape
Set TypingSpeed 45ms

Hide
Type "nvim -n -i NONE -u docs/demos/init.lua"
Enter
Sleep 3s
Show
Sleep 1500ms

# Host completion documentation is read once; no separate hover.
Type '/complete_host("host")'
Enter
Sleep 1s
Type "ciwcomplete_h"
Sleep 2500ms
Screenshot docs/demos/output/workflow-host-completion.png
Sleep 300ms
Ctrl+Y
Escape
Sleep 800ms

Type "/local format_me"
Enter
Sleep 1s
Type "0f{"
Sleep 400ms
Type `ci{ "format", "host", "and", "template", "together", "keep", "expressions", "intact" `
Escape
Sleep 1200ms
Type " e"
Sleep 2s
Screenshot docs/demos/output/workflow-warning.png
Sleep 300ms
Type "j"
Hide
Type ":lua vimoi_workflow_checkpoint('long_line')"
Enter
Ctrl+L
Show

# Formatting succeeds before any diff choices are introduced.
Type " f"
Sleep 2s
Screenshot docs/demos/output/workflow-formatted.png
Sleep 300ms
Hide
Type ":lua vimoi_workflow_checkpoint('formatted')"
Enter
Ctrl+L
Show

Type ":VimoiDiff"
Enter
Sleep 1500ms
Type "zRgg"
Sleep 2500ms
Hide
Type ":lua vimoi_workflow_checkpoint('opened')"
Enter
Ctrl+L
Show
Type "/local format_me"
Enter
Sleep 1s
Type "dp"
Sleep 2500ms
Hide
Type ":lua vimoi_workflow_checkpoint('put')"
Enter
Ctrl+L
Show
Type "zM"
Sleep 600ms
Hide
Type ":lua vimoi_workflow_checkpoint('put_folded')"
Enter
Ctrl+L
Show

# One insertion needs a source placement; use the real inline labels.
Hide
Type `:lua vimoi_workflow_note("Choice preserves")`
Enter
Ctrl+L
Show
Type "/Insert inside or after the block"
Enter
Sleep 1s
Type "j"
Sleep 800ms
Type "do"
Sleep 2500ms
Screenshot docs/demos/output/workflow-choice-one.png
Sleep 300ms
Type "a"
Sleep 2500ms
Hide
Type ":lua vimoi_workflow_checkpoint('choice')"
Enter
Ctrl+L
Show
Type "zM"
Sleep 600ms
Hide
Type ":lua vimoi_workflow_checkpoint('choice_folded')"
Enter
Ctrl+L
Show

Hide
Type `:lua vimoi_workflow_note("Quickfix explains", "Enter jumps", "gf opens", "Save it")`
Enter
Ctrl+L
Show
Type "/includeTemplate"
Enter
Sleep 1s
Type "do"
Sleep 3s
Screenshot docs/demos/output/workflow-quickfix.png
Sleep 300ms
Hide
Type ":lua vimoi_workflow_checkpoint('rejected')"
Enter
Ctrl+L
Show
Enter
Sleep 1s
Type ":cclose"
Enter
Sleep 800ms
Type ":leftabove split"
Enter
Type ":diffoff"
Enter
Sleep 800ms
Type "/edit_shared.lua"
Enter
Sleep 1s
Type "gf"
Sleep 1500ms
Hide
Type ":lua vimoi_workflow_checkpoint('jump')"
Enter
Type `:lua vimoi_workflow_note("Edit, then save")`
Enter
Ctrl+L
Show
Type `/before`
Enter
Sleep 1s
Type "ciwafter"
Escape
Sleep 800ms
Type ":write"
Enter
Sleep 2500ms
Screenshot docs/demos/output/workflow-include.png
Sleep 300ms
Hide
Type ":lua vimoi_workflow_checkpoint('final')"
Enter
Type ":lua dofile('docs/demos/verify.lua')"
Enter
Sleep 1s
Type ":qa!"
Enter
