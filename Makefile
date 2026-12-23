PREFIX ?= /usr/local
SKILLS ?= $(HOME)/.claude/skills

.PHONY: build test install install-skill demo

build:
	swift build -c release

test:
	swift test

# Without Homebrew: make install, or make install PREFIX=$$HOME/.local
install: build
	install -d "$(PREFIX)/bin" "$(PREFIX)/share/xcode-assets/skills/xcode-assets"
	install "$$(swift build -c release --show-bin-path)/xcode-assets" "$(PREFIX)/bin/xcode-assets"
	install -m 644 skills/xcode-assets/SKILL.md "$(PREFIX)/share/xcode-assets/skills/xcode-assets/SKILL.md"

# Gives Claude Code the skill, for every project of this user.
install-skill:
	install -d "$(SKILLS)/xcode-assets"
	install -m 644 skills/xcode-assets/SKILL.md "$(SKILLS)/xcode-assets/SKILL.md"

# Draws assets/demo.gif again from what the command prints for the example project.
demo: build
	swift assets/demo.swift "$$(swift build -c release --show-bin-path)" Examples/Game assets/demo.gif
