// Biblioteca vazia de 32 bits. O LD_PRELOAD da Steam aponta para
// .../$PLATFORM/steam-tfp-shim.so: os processos 64 bits (x86_64) carregam o
// shim e os 32 bits (i686) carregam esta, em vez de o ld.so reclamar a cada
// processo de "wrong ELF class". Não faz nada.
int steam_tfp_shim_stub32;
