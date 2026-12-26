.PHONY: test

test:
	nvim --headless -u NONE --cmd "set rtp+=." -c "luafile tests/run.lua"
