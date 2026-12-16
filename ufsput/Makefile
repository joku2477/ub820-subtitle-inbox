# Build ufsput for the UB820/UB824 (32-bit ARM, hard float).
# Debian/Ubuntu: sudo apt install gcc-arm-linux-gnueabihf
# Tests also need: qemu-user, util-linux (flock)
CROSS   ?= arm-linux-gnueabihf-
CC      := $(CROSS)gcc
STRIP   := $(CROSS)strip
CFLAGS  := -std=gnu11 -O2 -Wall -marm -mfloat-abi=hard -fno-pie -fno-stack-protector \
           -fno-builtin -ffreestanding
LDFLAGS := -no-pie -nostdlib -nostartfiles -Wl,--dynamic-linker=/lib/ld-linux-armhf.so.3 \
           -Wl,--hash-style=sysv -Wl,--disable-new-dtags

all: ufsput

# Link-time stub only: at run time the player's own /usr2/dtvrec/lib/libufs.so is used.
build/libufs.so: libufs_stub.c
	@mkdir -p build
	$(CC) -shared -nostdlib -fPIC -Wl,-soname,libufs.so -o $@ $<

ufsput: ufsput.c build/libufs.so
	$(CC) $(CFLAGS) $(LDFLAGS) -o $@ ufsput.c build/libufs.so -lgcc
	$(STRIP) $@

# Runs ufsput under qemu-arm against a fake libufs that maps /mnt/usb to a temp folder.
build/fake/libufs.so: test/fakeufs.c
	@mkdir -p build/fake
	$(CC) -shared -fPIC -Wl,-soname,libufs.so -o $@ $<

test: ufsput build/fake/libufs.so
	sh test/run-tests.sh

clean:
	rm -rf build ufsput

.PHONY: all test clean
