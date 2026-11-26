#!/bin/sh
# Build ve. Needs Odin (tested with dev-2026-11a).
#   ./build.sh            optimized build  -> ./ve
#   ./build.sh debug      debug build with leak report on exit -> ./ve-debug
#   ./build.sh test       theme loader tests, plus the vim comparison suite
#                         (needs python3, `pip install pyte`, and vim)
#   ./build.sh install    copy ./ve to ~/.local/bin
set -e
cd "$(dirname "$0")"

case "${1:-release}" in
release) odin build src -out:ve -o:speed -vet -strict-style ;;
debug)   odin build src -out:ve-debug -debug -vet -strict-style ;;
test)
	odin build src -out:ve -o:speed -vet -strict-style
	odin run test/themetest
	python3 test/drive.py
	;;
install)
	[ -x ve ] || odin build src -out:ve -o:speed -vet -strict-style
	mkdir -p "$HOME/.local/bin"
	cp ve "$HOME/.local/bin/ve"
	echo "installed to $HOME/.local/bin/ve"
	;;
*) echo "usage: $0 [release|debug|test|install]" >&2; exit 1 ;;
esac
