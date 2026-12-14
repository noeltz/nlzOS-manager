# <prefix>/share/nlz-cli must exist for the installed layout.
Output "# Installed layout"

Type "./scripts/install.sh --prefix /tmp/nlz-demo"
Enter
Sleep 3s

Type "/tmp/nlz-demo/bin/nlz --version"
Enter
Sleep 1s

Type "/tmp/nlz-demo/bin/nlz doctor"
Enter
Sleep 2s

Type "/tmp/nlz-demo/bin/nlz"
Enter
Sleep 2s

Type "./scripts/uninstall.sh --prefix /tmp/nlz-demo"
Enter
Sleep 2s
