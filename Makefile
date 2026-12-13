BUILD_DIR ?= build
export BUILD_DIR

.PHONY: all build run test smoke smoke-usb smoke-wifi smoke-iso smoke-workstation smoke-installed clean toolchain toolchain-check toolchain-fetch toolchain-headers check-native
all: build
build:
	./build.sh
toolchain:
	bash scripts/toolchain.sh build
toolchain-check toolchain-fetch toolchain-headers:
	bash scripts/toolchain.sh $(patsubst toolchain-%,%,$@)
check-native:
	bash scripts/check-native.sh
run:
	./run.sh
test:
	for script in build.sh rootfs.sh run.sh scripts/*.sh scripts/system/* scripts/tree overlay/etc/profile; do bash -n "$$script" || exit; done
	for script in scripts/live-login utils/chepm utils/cherry* scripts/network/* overlay/usr/lib/cherry/* overlay/etc/rc.shutdown; do sh -n "$$script" || exit; done
	gcc -std=gnu11 -Wall -Wextra -Wpedantic -Werror -fsyntax-only src/boot_init.c src/init.c src/shutdown.c
	python3 -m unittest discover -s tests -v
smoke:
	python3 tests/smoke.py --build-dir "$(BUILD_DIR)"
	python3 tests/tls.py --build-dir "$(BUILD_DIR)"
	python3 tests/console.py --build-dir "$(BUILD_DIR)"
smoke-wifi:
	python3 tests/wifi.py --build-dir "$(BUILD_DIR)"
smoke-iso:
	python3 tests/iso_boot.py --build-dir "$(BUILD_DIR)"
smoke-usb:
	python3 tests/usb_persistence.py --build-dir "$(BUILD_DIR)"
smoke-workstation:
	python3 tests/workstation.py --build-dir "$(BUILD_DIR)" $(if $(filter 1,$(CHERRY_DEVEL)),--devel)
smoke-installed:
	python3 tests/installed.py --build-dir "$(BUILD_DIR)"
clean:
	python3 scripts/clean.py "$(BUILD_DIR)"
