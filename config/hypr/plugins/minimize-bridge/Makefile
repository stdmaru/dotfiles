# Recompile depois de cada atualização do Hyprland: make
all: minimize-bridge.so

minimize-bridge.so: main.cpp
	$(CXX) -shared -fPIC -O2 -std=c++26 $$(pkg-config --cflags pixman-1 libdrm hyprland pangocairo libinput libudev wayland-server xkbcommon) main.cpp -o $@

clean:
	rm -f minimize-bridge.so
