# AyuGram with PLEngine

`hosts/framework/ayugram-plengine.nix` replaces AyuGram with the
`linux-plengine-7.2` branch of `github:okhsunrog/AyuGramDesktop-PLEngine`. The
client and its two native plugins are built together; user tmpfiles link the
plugins into `~/.local/share/AyuGramDesktop/plugins/`.

To update, build and test the branch first, then run
`nix flake update ayugram-plengine` and `framework-rebuild switch`. Never mix a
plugin binary from another build with the client.
