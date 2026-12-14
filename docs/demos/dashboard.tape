# Records the interactive dashboard and a foreground task.
# Requires Gum 0.14.5+, fzf 0.48.0+ and a terminal that reports a size.
Output "docs/demos/dashboard.gif"
Set Shell "bash"
Set FontSize 14
Set Width 1200
Set Height 700

Type "cd examples/hello-world"
Enter
Sleep 1s

Type "./bin/nlz-hello"
Enter
Sleep 3s

Type "Type:"
Down
Down
Enter
Sleep 3s
