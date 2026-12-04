# What: build, test and install topgrade tray.
# Why: one place for the commands the README, the release workflow and the
#      AUR package use.
# Design notes: the .plasmoid is a plain zip of package/; the version comes
#      from package/metadata.json. `install` copies the files in place rather
#      than `kpackagetool6 -u`, which uninstalls first and makes the system
#      tray drop the widget.

ID      := io.github.mturilin.topgradetray
VERSION := $(shell python3 -c 'import json;print(json.load(open("package/metadata.json"))["KPlugin"]["Version"])')
DIST    := dist/topgrade-tray-$(VERSION).plasmoid
DEST    := $(HOME)/.local/share/plasma/plasmoids/$(ID)

.PHONY: test lint plasmoid install uninstall clean

test: lint
	python3 -m unittest discover -s tests

# The repository is public: no personal machines, paths or tools in it.
lint:
	@! grep -rInE 'chezmoi|spawn|okarun|minisaba|/home/[a-z]' --exclude-dir=.git --exclude=Makefile . \
		|| (echo "personal details found (above)"; exit 1)

plasmoid: $(DIST)

$(DIST): $(shell find package -type f)
	@mkdir -p dist
	rm -f $@
	cd package && zip -qr ../$@ . -x '*/__pycache__/*'
	@echo "built $@"

install:
	mkdir -p $(DEST)
	cp -r package/. $(DEST)/
	@echo "installed to $(DEST); add it to the system tray (Configure System Tray → Entries),"
	@echo "or restart plasmashell if it is already there: systemctl --user restart plasma-plasmashell"

uninstall:
	rm -rf $(DEST)

clean:
	rm -rf dist
