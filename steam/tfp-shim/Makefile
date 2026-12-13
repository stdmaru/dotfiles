# Compila e instala em ~/.local/lib/steam-tfp-shim/<plataforma>/ (usada pelo
# ~/steamos/steam.sh via LD_PRELOAD com $PLATFORM): o shim em x86_64 e uma
# biblioteca vazia em i686, para os processos 32 bits da Steam.
PREFIX ?= $(HOME)/.local
CFLAGS ?= -O2 -g
CFLAGS += -std=gnu11 -Wall -Wextra -fPIC -fvisibility=hidden
DEST = $(PREFIX)/lib/steam-tfp-shim

all: steam-tfp-shim.so steam-tfp-shim-32.so

steam-tfp-shim.so: steam-tfp-shim.c
	$(CC) $(CFLAGS) -shared -o $@ $< -ldl -lpthread

steam-tfp-shim-32.so: stub32.c
	$(CC) -m32 -O2 -fPIC -shared -o $@ $<

install: all
	# troca atômica: não sobrescreve o .so carregado numa Steam aberta
	install -Dm755 steam-tfp-shim.so $(DEST)/x86_64/.steam-tfp-shim.so.new
	mv -f $(DEST)/x86_64/.steam-tfp-shim.so.new $(DEST)/x86_64/steam-tfp-shim.so
	install -Dm755 steam-tfp-shim-32.so $(DEST)/i686/.steam-tfp-shim.so.new
	mv -f $(DEST)/i686/.steam-tfp-shim.so.new $(DEST)/i686/steam-tfp-shim.so

clean:
	rm -f steam-tfp-shim.so steam-tfp-shim-32.so

.PHONY: all install clean
