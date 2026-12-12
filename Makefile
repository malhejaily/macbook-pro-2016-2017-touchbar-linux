# SPDX-License-Identifier: GPL-2.0-only
KVER ?= $(shell uname -r)
KDIR ?= /lib/modules/$(KVER)/build

all: build/drivers/hid
	$(MAKE) -C $(KDIR) M=$(CURDIR)/build/drivers/hid modules

build/drivers/hid:
	./prepare.sh $(KVER)

clean:
	rm -rf build

.PHONY: all clean
