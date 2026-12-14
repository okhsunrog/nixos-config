# AyuGram with PLEngine

`apps/flake.nix` builds AyuGram from the
`linux-plengine-7.2` branch of `github:okhsunrog/AyuGramDesktop-PLEngine`. The
client and its two native plugins are built together; user tmpfiles link the
plugins into `~/.local/share/AyuGramDesktop/plugins/`.

To update, build and test the branch first, then run
`framework-apps update ayugram` and restart AyuGram. Never mix a
plugin binary from another build with the client.
