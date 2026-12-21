# nextspace-focusboost (build-debs.sh: make -C Packaging/Sources/extra/focusboost)
CFLAGS ?= -O2 -g
override CFLAGS += -Wall
LIBS = -lX11 -lXRes

nextspace-focusboost: focusboost.c
	$(CC) $(CFLAGS) $(LDFLAGS) -o $@ focusboost.c $(LIBS)

clean:
	rm -f nextspace-focusboost
