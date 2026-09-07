cat > /mnt/agents/output/neurodios/foundation/telemetry/Makefile << 'EOF'
# Aether Telemetry Stack — Makefile
# All components compiled from C source

CC = gcc
CFLAGS = -Wall -Wextra -O2 -std=c11 -D_GNU_SOURCE
LDFLAGS = -lrt -lpthread

PREFIX = /opt/aether
BINDIR = $(PREFIX)/bin
LIBDIR = $(PREFIX)/lib
INCDIR = $(PREFIX)/include

# Components
PROBE_OBJS = aether-probe/seb.o aether-probe/probe.o
COLLECT_OBJS = aether-collect/collect.o aether-probe/seb.o

# Targets
all: libaether.so aether-collect test-seb

libaether.so: $(PROBE_OBJS)
	$(CC) -shared -fPIC -o $@ $^ $(LDFLAGS)

aether-collect: $(COLLECT_OBJS)
	$(CC) -o $@ $^ $(LDFLAGS)

test-seb: tests/test_seb.o aether-probe/seb.o
	$(CC) -o $@ $^ $(LDFLAGS)

%.o: %.c
	$(CC) $(CFLAGS) -fPIC -c -o $@ $<

clean:
	rm -f $(PROBE_OBJS) $(COLLECT_OBJS) tests/*.o
	rm -f libaether.so aether-collect test-seb

install: all
	install -d $(BINDIR) $(LIBDIR) $(INCDIR)
	install -m 755 aether-collect $(BINDIR)/
	install -m 755 libaether.so $(LIBDIR)/
	install -m 644 aether-probe/seb.h $(INCDIR)/
	install -m 644 aether-probe/probe.h $(INCDIR)/

test: test-seb
	./test-seb

.PHONY: all clean install test
EOF

echo "Makefile created"
