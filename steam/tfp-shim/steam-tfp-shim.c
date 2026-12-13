// steam-tfp-shim: GLX_EXT_texture_from_pixmap para a interface da Steam na NVIDIA.
//
// No Xwayland (gamescope, ou Steam em X11 dentro de um compositor Wayland) o
// libGLX_nvidia não oferece GLX_EXT_texture_from_pixmap. Sem ela, o compositor
// OpenGL do steamwebhelper desiste ("ThreadInit: GLX_EXT_texture_from_pixmap
// extension unavailable") e cai no "system composer", que põe cada menu,
// notificação e o Quick Access numa janela opaca: o que devia ser transparente
// fica preto.
//
// Esta biblioteca, carregada com LD_PRELOAD, implementa a extensão por conta
// própria: o steamwebhelper carrega as funções GLX pelo glad, através de
// SDL_GL_GetProcAddress; interceptamos esse ponto, anunciamos a extensão e
// entregamos glXCreatePixmap/glXBindTexImageEXT nossos, que copiam o conteúdo
// do pixmap para a textura ligada. O resto do GLX segue para o driver.
//
// A cópia é feita na GPU quando dá (DMA-BUF do pixmap via DRI3, importado no
// Vulkan e entregue ao GL por GL_EXT_memory_object_fd: ~1 ms por quadro em 4K,
// os mesmos bytes); senão, pela CPU (MIT-SHM, com o alfa: ~11 ms em 4K).
//
// Só age no processo principal do steamwebhelper. Na cadeia que lança um jogo
// (linha de comando com "SteamLaunch") sai do LD_PRELOAD, para não chegar aos
// jogos; em qualquer outro processo, só repassa as chamadas.
//
// STEAM_TFP_SHIM_DEBUG=1 escreve o que acontece em stderr (logs do webhelper);
// STEAM_TFP_SHIM_FORCE=1 ativa em qualquer processo (para testes);
// STEAM_TFP_SHIM_NOGPU=1 força a cópia pela CPU.

#define _GNU_SOURCE
#include <dlfcn.h>
#include <limits.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#include <X11/Xlib.h>
#include <X11/Xlib-xcb.h>
#include <X11/extensions/Xdamage.h>
#include <xcb/xcb.h>
#include <xcb/shm.h>
#include <GL/gl.h>
#include <GL/glx.h>
#include <GL/glxext.h>
#include <linux/dma-buf.h>
#include <xcb/dri3.h>
#define VK_NO_PROTOTYPES
#include <vulkan/vulkan.h>

#ifndef GL_BGRA
#define GL_BGRA 0x80E1
#endif
#ifndef GL_UNSIGNED_INT_8_8_8_8_REV
#define GL_UNSIGNED_INT_8_8_8_8_REV 0x8367
#endif
#ifndef GL_TEXTURE_RECTANGLE
#define GL_TEXTURE_RECTANGLE 0x84F5
#endif
#ifndef GL_PIXEL_UNPACK_BUFFER
#define GL_PIXEL_UNPACK_BUFFER 0x88EC
#define GL_PIXEL_UNPACK_BUFFER_BINDING 0x88EF
#endif

#define EXPORT __attribute__((visibility("default")))
#define SHIM_NAME "steam-tfp-shim"
#define EXTENSION "GLX_EXT_texture_from_pixmap"

static int active;
static int debug;

static void logf_(const char *fmt, ...) {
    if (!debug)
        return;
    va_list ap;
    va_start(ap, fmt);
    fprintf(stderr, SHIM_NAME ": ");
    vfprintf(stderr, fmt, ap);
    fputc('\n', stderr);
    va_end(ap);
}

// --- Escopo -------------------------------------------------------------------

static int read_file(const char *path, char *buf, size_t size) {
    FILE *f = fopen(path, "rb");
    if (!f)
        return -1;
    size_t n = fread(buf, 1, size - 1, f);
    fclose(f);
    buf[n] = 0;
    return (int)n;
}

// cmdline com os \0 trocados por espaço.
static void read_cmdline(const char *path, char *buf, size_t size) {
    int n = read_file(path, buf, size);
    for (int i = 0; i < n; i++)
        if (!buf[i])
            buf[i] = ' ';
    if (n < 0)
        buf[0] = 0;
}

// Tira esta biblioteca do LD_PRELOAD herdado pelos filhos.
static void leave_ld_preload(void) {
    const char *value = getenv("LD_PRELOAD");
    if (!value)
        return;
    char *copy = strdup(value), *out = calloc(1, strlen(value) + 1);
    if (!copy || !out)
        goto done;
    for (char *save = NULL, *tok = strtok_r(copy, ": ", &save); tok; tok = strtok_r(NULL, ": ", &save)) {
        if (strstr(tok, SHIM_NAME))
            continue;
        if (*out)
            strcat(out, ":");
        strcat(out, tok);
    }
    if (*out)
        setenv("LD_PRELOAD", out, 1);
    else
        unsetenv("LD_PRELOAD");
done:
    free(copy);
    free(out);
}

__attribute__((constructor)) static void shim_init(void) {
    debug = getenv("STEAM_TFP_SHIM_DEBUG") && *getenv("STEAM_TFP_SHIM_DEBUG") == '1';

    static char exe[PATH_MAX], cmdline[65536];
    ssize_t n = readlink("/proc/self/exe", exe, sizeof exe - 1);
    exe[n > 0 ? n : 0] = 0;
    read_cmdline("/proc/self/cmdline", cmdline, sizeof cmdline);
    const char *base = strrchr(exe, '/');
    base = base ? base + 1 : exe;

    // Processo principal do webhelper: os filhos do Chromium levam --type=.
    // STEAM_TFP_SHIM_FORCE=1 ativa em qualquer processo (testes).
    const char *force = getenv("STEAM_TFP_SHIM_FORCE");
    if ((force && *force == '1')
        || (strcmp(base, "steamwebhelper") == 0 && !strstr(cmdline, "--type="))) {
        active = 1;
        leave_ld_preload();
        logf_("ativo no steamwebhelper (pid %d)", getpid());
        return;
    }
    // Lançamento de jogo (steam-launch-wrapper, reaper SteamLaunch AppId=...):
    // sai do LD_PRELOAD para não chegar ao jogo. Não dá para cortar em todo
    // filho da Steam: ela se relança dentro do contêiner do pressure-vessel.
    if (strstr(cmdline, "SteamLaunch"))
        leave_ld_preload();
}

// --- Funções reais ------------------------------------------------------------

typedef void *(*proc_fn)(const char *);
typedef GLXFBConfig *(*choose_fn)(Display *, int, const int *, int *);
typedef int (*fbattrib_fn)(Display *, GLXFBConfig, int, int *);
typedef GLXPixmap (*create_pixmap_fn)(Display *, GLXFBConfig, Pixmap, const int *);
typedef void (*destroy_pixmap_fn)(Display *, GLXPixmap);
typedef void (*query_drawable_fn)(Display *, GLXDrawable, int, unsigned int *);
typedef const char *(*query_ext_fn)(Display *, int);

static proc_fn real_sdl_proc;
static choose_fn real_choose;

static void *real_sym(const char *name) {
    return dlsym(RTLD_NEXT, name);
}

// Função GLX original para as que exportamos. RTLD_NEXT não acha a libGL
// quando o processo a abriu com dlopen local (gldriverquery, vulkandriverquery,
// steamsysinfo): o driver da NVIDIA chama glXChooseFBConfig, cai aqui, e sem
// isto chamaríamos um ponteiro nulo (segfault em todo início da Steam, que o
// guard do SLSsteam conta como crash e trava o modo seguro).
static void *real_glx_sym(const char *name) {
    void *p = real_sym(name);
    static const char *const libs[] = { "libGLX.so.0", "libGL.so.1", "libGL.so" };
    for (size_t i = 0; !p && i < sizeof libs / sizeof *libs; i++) {
        void *h = dlopen(libs[i], RTLD_LAZY | RTLD_NOLOAD);
        if (h) {
            p = dlsym(h, name);
            dlclose(h);
        }
    }
    return p;
}

// Função GL/GLX do driver, pelo carregador de verdade da Steam (SDL) ou, sem
// ele, pela libGL.
static void *driver_proc(const char *name) {
    if (!real_sdl_proc)
        real_sdl_proc = (proc_fn)real_sym("SDL_GL_GetProcAddress");
    void *p = real_sdl_proc ? real_sdl_proc(name) : NULL;
    if (!p) {
        static proc_fn glx_proc;
        if (!glx_proc)
            glx_proc = (proc_fn)dlsym(RTLD_DEFAULT, "glXGetProcAddressARB");
        p = glx_proc ? glx_proc(name) : NULL;
    }
    return p;
}

// --- xcb (carregado sob demanda, só no webhelper) -----------------------------

static struct {
    int ready, shm;
    xcb_connection_t *(*get_xcb)(Display *);
    uint32_t (*generate_id)(xcb_connection_t *);
    xcb_get_geometry_cookie_t (*get_geometry)(xcb_connection_t *, xcb_drawable_t);
    xcb_get_geometry_reply_t *(*get_geometry_reply)(xcb_connection_t *, xcb_get_geometry_cookie_t, xcb_generic_error_t **);
    xcb_get_image_cookie_t (*get_image)(xcb_connection_t *, uint8_t, xcb_drawable_t, int16_t, int16_t, uint16_t, uint16_t, uint32_t);
    xcb_get_image_reply_t *(*get_image_reply)(xcb_connection_t *, xcb_get_image_cookie_t, xcb_generic_error_t **);
    uint8_t *(*get_image_data)(const xcb_get_image_reply_t *);
    const xcb_query_extension_reply_t *(*get_extension_data)(xcb_connection_t *, xcb_extension_t *);
    xcb_extension_t *shm_id;
    xcb_shm_query_version_cookie_t (*shm_query_version)(xcb_connection_t *);
    xcb_shm_query_version_reply_t *(*shm_query_version_reply)(xcb_connection_t *, xcb_shm_query_version_cookie_t, xcb_generic_error_t **);
    xcb_void_cookie_t (*shm_attach_fd_checked)(xcb_connection_t *, xcb_shm_seg_t, int32_t, uint8_t);
    xcb_void_cookie_t (*shm_detach)(xcb_connection_t *, xcb_shm_seg_t);
    xcb_generic_error_t *(*request_check)(xcb_connection_t *, xcb_void_cookie_t);
    xcb_shm_get_image_cookie_t (*shm_get_image)(xcb_connection_t *, xcb_drawable_t, int16_t, int16_t, uint16_t, uint16_t, uint32_t, uint8_t, xcb_shm_seg_t, uint32_t);
    xcb_shm_get_image_reply_t *(*shm_get_image_reply)(xcb_connection_t *, xcb_shm_get_image_cookie_t, xcb_generic_error_t **);
} X;

static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;

static void *lib_sym(void **handle, const char *lib, const char *name) {
    if (!*handle)
        *handle = dlopen(lib, RTLD_NOW | RTLD_GLOBAL);
    return *handle ? dlsym(*handle, name) : NULL;
}

static int load_xcb(void) {
    if (X.ready)
        return X.ready > 0;
    static void *x11xcb, *xcb, *xcbshm;
#define LOAD(field, lib, h, name) (X.field = lib_sym(&h, lib, name))
    int ok = LOAD(get_xcb, "libX11-xcb.so.1", x11xcb, "XGetXCBConnection")
        && LOAD(generate_id, "libxcb.so.1", xcb, "xcb_generate_id")
        && LOAD(get_geometry, "libxcb.so.1", xcb, "xcb_get_geometry")
        && LOAD(get_geometry_reply, "libxcb.so.1", xcb, "xcb_get_geometry_reply")
        && LOAD(get_image, "libxcb.so.1", xcb, "xcb_get_image")
        && LOAD(get_image_reply, "libxcb.so.1", xcb, "xcb_get_image_reply")
        && LOAD(get_image_data, "libxcb.so.1", xcb, "xcb_get_image_data")
        && LOAD(get_extension_data, "libxcb.so.1", xcb, "xcb_get_extension_data")
        && LOAD(request_check, "libxcb.so.1", xcb, "xcb_request_check");
    X.ready = ok ? 1 : -1;
    X.shm = ok
        && (X.shm_id = lib_sym(&xcbshm, "libxcb-shm.so.0", "xcb_shm_id"))
        && LOAD(shm_query_version, "libxcb-shm.so.0", xcbshm, "xcb_shm_query_version")
        && LOAD(shm_query_version_reply, "libxcb-shm.so.0", xcbshm, "xcb_shm_query_version_reply")
        && LOAD(shm_attach_fd_checked, "libxcb-shm.so.0", xcbshm, "xcb_shm_attach_fd_checked")
        && LOAD(shm_detach, "libxcb-shm.so.0", xcbshm, "xcb_shm_detach")
        && LOAD(shm_get_image, "libxcb-shm.so.0", xcbshm, "xcb_shm_get_image")
        && LOAD(shm_get_image_reply, "libxcb-shm.so.0", xcbshm, "xcb_shm_get_image_reply");
#undef LOAD
    logf_("xcb %s, MIT-SHM %s", ok ? "ok" : "indisponível", X.shm ? "ok" : "indisponível");
    return ok;
}

// --- Pixmaps GLX falsos -------------------------------------------------------

// Os GLXPixmaps de textura são nossos: o driver nem os vê. A Steam cria um por
// quadro (sobre o pixmap novo do XComposite) e o descarta em seguida, então
// cada um é só um registro leve; a memória da cópia é compartilhada.
#define FAKE_BASE 0x7e000000u
// Teto de segurança: se a Steam esquecer de destruir algum, os mais antigos
// saem da tabela.
#define FAKE_MAX 1024

typedef struct {
    GLXPixmap id;
    Display *dpy;
    Pixmap pixmap;
    int format;   // GLX_TEXTURE_FORMAT_RGB(A)_EXT
    int target;   // GLX_TEXTURE_2D_EXT / GLX_TEXTURE_RECTANGLE_EXT
} fake_pixmap;

static fake_pixmap fakes[FAKE_MAX];
static size_t fake_count;
static uint32_t next_fake = FAKE_BASE;
static unsigned long created, destroyed, evicted;

static fake_pixmap *find_fake(GLXDrawable id) {
    if (id < FAKE_BASE)
        return NULL;
    for (size_t i = fake_count; i-- > 0;)
        if (fakes[i].id == id)
            return &fakes[i];
    return NULL;
}

static void remove_fake(size_t i) {
    fakes[i] = fakes[--fake_count];
}

// Um segmento MIT-SHM por conexão X, reaproveitado em todas as cópias (sob
// `lock`): só cresce quando aparece um pixmap maior.
typedef struct {
    Display *dpy;
    xcb_shm_seg_t seg;
    void *map;
    size_t size;
    int failed;
} shm_buffer;

static shm_buffer shm_buffers[8];

static shm_buffer *shm_for(Display *dpy) {
    for (size_t i = 0; i < sizeof shm_buffers / sizeof *shm_buffers; i++)
        if (shm_buffers[i].dpy == dpy)
            return &shm_buffers[i];
    for (size_t i = 0; i < sizeof shm_buffers / sizeof *shm_buffers; i++)
        if (!shm_buffers[i].dpy) {
            shm_buffers[i].dpy = dpy;
            return &shm_buffers[i];
        }
    return NULL;
}

static void *ensure_shm(Display *dpy, xcb_connection_t *c, size_t size, xcb_shm_seg_t *seg_out) {
    shm_buffer *b = X.shm ? shm_for(dpy) : NULL;
    if (!b || b->failed)
        return NULL;
    if (b->map && b->size >= size) {
        *seg_out = b->seg;
        return b->map;
    }
    static int version_ok = -1;
    if (version_ok < 0) {
        const xcb_query_extension_reply_t *ext = X.get_extension_data(c, X.shm_id);
        xcb_shm_query_version_reply_t *v = ext && ext->present
            ? X.shm_query_version_reply(c, X.shm_query_version(c), NULL) : NULL;
        // attach_fd exige MIT-SHM 1.2.
        version_ok = v && (v->major_version > 1 || (v->major_version == 1 && v->minor_version >= 2));
        free(v);
        logf_("MIT-SHM 1.2 %s", version_ok ? "disponível" : "indisponível");
    }
    if (!version_ok)
        goto fail;
    if (b->map) {
        X.shm_detach(c, b->seg);
        munmap(b->map, b->size);
        b->map = NULL;
        b->size = 0;
    }
    // Folga para não refazer o segmento a cada pixel a mais.
    size = (size + size / 4 + 0xfffff) & ~(size_t)0xfffff;
    int fd = memfd_create(SHIM_NAME, MFD_CLOEXEC);
    if (fd < 0 || ftruncate(fd, (off_t)size) < 0) {
        if (fd >= 0)
            close(fd);
        goto fail;
    }
    void *map = mmap(NULL, size, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    if (map == MAP_FAILED) {
        close(fd);
        goto fail;
    }
    xcb_shm_seg_t seg = X.generate_id(c);
    // O servidor escreve no segmento (read_only = 0); o xcb fecha o fd ao enviar.
    xcb_generic_error_t *err = X.request_check(c, X.shm_attach_fd_checked(c, seg, fd, 0));
    if (err) {
        free(err);
        munmap(map, size);
        goto fail;
    }
    b->seg = seg;
    b->map = map;
    b->size = size;
    logf_("segmento MIT-SHM de %zu KiB", size / 1024);
    *seg_out = seg;
    return map;
fail:
    b->failed = 1;
    logf_("MIT-SHM falhou; usando cópia pelo socket");
    return NULL;
}

// --- GLX ----------------------------------------------------------------------

static int is_tfp_attrib(int a) {
    return a >= GLX_BIND_TO_TEXTURE_RGB_EXT && a <= GLX_Y_INVERTED_EXT;
}

static GLXFBConfig *shim_choose(Display *dpy, int screen, const int *attribs, int *count) {
    if (!real_choose)
        real_choose = (choose_fn)real_glx_sym("glXChooseFBConfig");
    if (!real_choose) {
        if (count)
            *count = 0;
        return NULL;
    }
    if (!active || !attribs)
        return real_choose(dpy, screen, attribs, count);
    // Tira os critérios de texture_from_pixmap (o driver não conhece) e, se
    // ainda assim nada servir, também a exigência de suportar pixmaps.
    int filtered[256], n = 0, pixmap_bit = 0;
    for (int i = 0; attribs[i] != None && n < 254; i += 2) {
        if (is_tfp_attrib(attribs[i]))
            continue;
        filtered[n++] = attribs[i];
        filtered[n++] = attribs[i + 1];
        if (attribs[i] == GLX_DRAWABLE_TYPE && (attribs[i + 1] & GLX_PIXMAP_BIT))
            pixmap_bit = n - 1;
    }
    filtered[n] = None;
    GLXFBConfig *configs = real_choose(dpy, screen, filtered, count);
    if ((!configs || *count == 0) && pixmap_bit) {
        free(configs);
        filtered[pixmap_bit] &= ~GLX_PIXMAP_BIT;
        if (!filtered[pixmap_bit])
            filtered[pixmap_bit] = GLX_WINDOW_BIT;
        configs = real_choose(dpy, screen, filtered, count);
    }
    return configs;
}

static int shim_fb_attrib(Display *dpy, GLXFBConfig config, int attribute, int *value) {
    static fbattrib_fn real;
    if (!real)
        real = (fbattrib_fn)driver_proc("glXGetFBConfigAttrib");
    switch (attribute) {
    case GLX_BIND_TO_TEXTURE_RGB_EXT:
    case GLX_BIND_TO_TEXTURE_RGBA_EXT:
    case GLX_Y_INVERTED_EXT:
        *value = True;
        return Success;
    case GLX_BIND_TO_MIPMAP_TEXTURE_EXT:
        *value = False;
        return Success;
    case GLX_BIND_TO_TEXTURE_TARGETS_EXT:
        *value = GLX_TEXTURE_2D_BIT_EXT | GLX_TEXTURE_RECTANGLE_BIT_EXT;
        return Success;
    }
    int result = real(dpy, config, attribute, value);
    if (attribute == GLX_DRAWABLE_TYPE && result == Success)
        *value |= GLX_PIXMAP_BIT;
    return result;
}

static GLXPixmap shim_create_pixmap(Display *dpy, GLXFBConfig config, Pixmap pixmap, const int *attribs) {
    static create_pixmap_fn real;
    if (!real)
        real = (create_pixmap_fn)driver_proc("glXCreatePixmap");
    int format = 0, target = GLX_TEXTURE_2D_EXT;
    for (int i = 0; attribs && attribs[i] != None; i += 2) {
        if (attribs[i] == GLX_TEXTURE_FORMAT_EXT)
            format = attribs[i + 1];
        else if (attribs[i] == GLX_TEXTURE_TARGET_EXT)
            target = attribs[i + 1];
    }
    if (!format || format == GLX_TEXTURE_FORMAT_NONE_EXT)
        return real(dpy, config, pixmap, attribs);

    pthread_mutex_lock(&lock);
    if (fake_count == FAKE_MAX) {
        // Esquecido pela Steam: o mais antigo sai.
        size_t oldest = 0;
        for (size_t i = 1; i < fake_count; i++)
            if (fakes[i].id < fakes[oldest].id)
                oldest = i;
        remove_fake(oldest);
        evicted++;
    }
    fake_pixmap *f = &fakes[fake_count++];
    f->id = next_fake++;
    if (next_fake < FAKE_BASE)
        next_fake = FAKE_BASE;
    f->dpy = dpy;
    f->pixmap = pixmap;
    f->format = format;
    f->target = target;
    created++;
    GLXPixmap id = f->id;
    pthread_mutex_unlock(&lock);
    if (created <= 5)
        logf_("glXCreatePixmap 0x%lx -> 0x%lx (%s, %s)", pixmap, id,
              format == GLX_TEXTURE_FORMAT_RGBA_EXT ? "RGBA" : "RGB",
              target == GLX_TEXTURE_RECTANGLE_EXT ? "RECT" : "2D");
    if (created % 5000 == 0)
        logf_("%lu criados, %lu destruídos, %lu despejados, %zu vivos",
              created, destroyed, evicted, fake_count);
    return id;
}

// Tira o pixmap falso da tabela; devolve 0 se não era nosso.
static int destroy_fake(GLXPixmap id) {
    pthread_mutex_lock(&lock);
    fake_pixmap *f = find_fake(id);
    if (f) {
        remove_fake((size_t)(f - fakes));
        destroyed++;
    }
    pthread_mutex_unlock(&lock);
    return f != NULL;
}

static void shim_destroy_pixmap(Display *dpy, GLXPixmap id) {
    static destroy_pixmap_fn real;
    if (destroy_fake(id))
        return;
    if (!real)
        real = (destroy_pixmap_fn)driver_proc("glXDestroyPixmap");
    if (real)
        real(dpy, id);
}

static void shim_destroy_glx_pixmap(Display *dpy, GLXPixmap id) {
    static destroy_pixmap_fn real;
    if (destroy_fake(id))
        return;
    if (!real)
        real = (destroy_pixmap_fn)driver_proc("glXDestroyGLXPixmap");
    if (real)
        real(dpy, id);
}

static void shim_query_drawable(Display *dpy, GLXDrawable draw, int attribute, unsigned int *value) {
    static query_drawable_fn real;
    if (!real)
        real = (query_drawable_fn)driver_proc("glXQueryDrawable");
    pthread_mutex_lock(&lock);
    fake_pixmap *f = find_fake(draw);
    fake_pixmap copy = f ? *f : (fake_pixmap){0};
    pthread_mutex_unlock(&lock);
    if (!f) {
        real(dpy, draw, attribute, value);
        return;
    }
    switch (attribute) {
    case GLX_TEXTURE_FORMAT_EXT: *value = copy.format; return;
    case GLX_TEXTURE_TARGET_EXT: *value = copy.target; return;
    case GLX_Y_INVERTED_EXT: *value = True; return;
    case GLX_MIPMAP_TEXTURE_EXT: *value = False; return;
    case GLX_WIDTH:
    case GLX_HEIGHT:
        if (load_xcb()) {
            xcb_connection_t *c = X.get_xcb(dpy);
            xcb_get_geometry_reply_t *g = X.get_geometry_reply(c, X.get_geometry(c, copy.pixmap), NULL);
            *value = g ? (attribute == GLX_WIDTH ? g->width : g->height) : 0;
            free(g);
        }
        return;
    }
    *value = 0;
}


// --- Só copiar o que mudou ------------------------------------------------------

// A Steam recompõe todas as janelas a cada quadro, com um pixmap novo do
// XComposite para cada uma, mesmo sem nada ter mudado. Numa conexão X só nossa
// acompanhamos com XDamage as janelas por trás desses pixmaps: se a janela não
// mudou e a textura ligada ainda tem a nossa última cópia, a cópia é pulada.
// STEAM_TFP_SHIM_NODAMAGE=1 desliga isso (copia sempre).

#define PIXWIN_MAX 1024
#define TRACK_MAX 256

static struct { Display *dpy; Pixmap pixmap; Window window; } pixwins[PIXWIN_MAX];
static size_t pixwin_count;

typedef struct {
    Window window;
    Damage damage;
    int dirty;
    void *context;   // contexto GL da textura: cada contexto novo recomeça os nomes
    GLuint texture;
    int w, h;
    unsigned long used;
} tracker;

static tracker trackers[TRACK_MAX];
static size_t tracker_count;
static unsigned long use_clock;

static struct {
    int state;   // 0 = não iniciado, 1 = ok, -1 = indisponível
    Display *dpy;
    int event_base;
    Display *(*open)(const char *);
    int (*query)(Display *, int *, int *);
    Damage (*create)(Display *, Drawable, int);
    void (*destroy)(Display *, Damage);
    void (*subtract)(Display *, Damage, XserverRegion, XserverRegion);
    int (*sync)(Display *, Bool);
    int (*pending)(Display *);
    int (*next_event)(Display *, XEvent *);
    XErrorHandler (*set_handler)(XErrorHandler);
    XserverRegion (*create_region)(Display *, XRectangle *, int);
    void (*destroy_region)(Display *, XserverRegion);
    XRectangle *(*fetch_region_bounds)(Display *, XserverRegion, int *, XRectangle *);
    int (*free_)(void *);
    XserverRegion region;
} D;

static XErrorHandler app_error_handler;

// Erros da nossa conexão (janela que sumiu etc.) são esperados e ignorados;
// os da Steam seguem para o tratador dela.
static int shim_error_handler(Display *dpy, XErrorEvent *event) {
    if (D.dpy && dpy == D.dpy)
        return 0;
    return app_error_handler ? app_error_handler(dpy, event) : 0;
}

static Window window_for_pixmap(Display *dpy, Pixmap pixmap) {
    for (size_t i = pixwin_count; i-- > 0;)
        if (pixwins[i].pixmap == pixmap && pixwins[i].dpy == dpy)
            return pixwins[i].window;
    return None;
}

static int damage_init(Display *app_dpy) {
    if (D.state)
        return D.state > 0;
    D.state = -1;
    const char *off = getenv("STEAM_TFP_SHIM_NODAMAGE");
    if (off && *off == '1')
        return 0;
    D.open = (Display *(*)(const char *))dlsym(RTLD_DEFAULT, "XOpenDisplay");
    D.query = (int (*)(Display *, int *, int *))dlsym(RTLD_DEFAULT, "XDamageQueryExtension");
    D.create = (Damage (*)(Display *, Drawable, int))dlsym(RTLD_DEFAULT, "XDamageCreate");
    D.destroy = (void (*)(Display *, Damage))dlsym(RTLD_DEFAULT, "XDamageDestroy");
    D.subtract = (void (*)(Display *, Damage, XserverRegion, XserverRegion))dlsym(RTLD_DEFAULT, "XDamageSubtract");
    D.sync = (int (*)(Display *, Bool))dlsym(RTLD_DEFAULT, "XSync");
    D.pending = (int (*)(Display *))dlsym(RTLD_DEFAULT, "XPending");
    D.next_event = (int (*)(Display *, XEvent *))dlsym(RTLD_DEFAULT, "XNextEvent");
    D.set_handler = (XErrorHandler (*)(XErrorHandler))real_sym("XSetErrorHandler");
    D.create_region = (XserverRegion (*)(Display *, XRectangle *, int))dlsym(RTLD_DEFAULT, "XFixesCreateRegion");
    D.destroy_region = (void (*)(Display *, XserverRegion))dlsym(RTLD_DEFAULT, "XFixesDestroyRegion");
    D.fetch_region_bounds = (XRectangle *(*)(Display *, XserverRegion, int *, XRectangle *))dlsym(RTLD_DEFAULT, "XFixesFetchRegionAndBounds");
    D.free_ = (int (*)(void *))dlsym(RTLD_DEFAULT, "XFree");
    if (!D.open || !D.query || !D.create || !D.destroy || !D.subtract || !D.sync
        || !D.pending || !D.next_event || !D.set_handler || !D.create_region
        || !D.destroy_region || !D.fetch_region_bounds || !D.free_)
        goto fail;
    char *(*display_string)(Display *) = (char *(*)(Display *))dlsym(RTLD_DEFAULT, "XDisplayString");
    D.dpy = D.open(display_string ? display_string(app_dpy) : NULL);
    int error_base;
    if (!D.dpy || !D.query(D.dpy, &D.event_base, &error_base))
        goto fail;
    D.region = D.create_region(D.dpy, NULL, 0);
    XErrorHandler previous = D.set_handler(shim_error_handler);
    if (previous != shim_error_handler)
        app_error_handler = previous;
    D.state = 1;
    logf_("XDamage ativo: só copia janelas que mudaram");
    return 1;
fail:
    logf_("XDamage indisponível: copiando sempre");
    return 0;
}

// Lê os avisos de dano pendentes (o XSync garante que chegaram todos os já
// gerados pelo servidor, inclusive o que fez a Steam recompor).
static void damage_drain(void) {
    D.sync(D.dpy, False);
    while (D.pending(D.dpy)) {
        XEvent event;
        D.next_event(D.dpy, &event);
        if (event.type != D.event_base + XDamageNotify)
            continue;
        Damage damage = ((XDamageNotifyEvent *)&event)->damage;
        for (size_t i = 0; i < tracker_count; i++)
            if (trackers[i].damage == damage)
                trackers[i].dirty = 1;
    }
}

static tracker *tracker_for(Window window) {
    for (size_t i = 0; i < tracker_count; i++)
        if (trackers[i].window == window) {
            trackers[i].used = ++use_clock;
            return &trackers[i];
        }
    if (tracker_count == TRACK_MAX) {
        size_t oldest = 0;
        for (size_t i = 1; i < tracker_count; i++)
            if (trackers[i].used < trackers[oldest].used)
                oldest = i;
        D.destroy(D.dpy, trackers[oldest].damage);
        trackers[oldest] = trackers[--tracker_count];
    }
    tracker *t = &trackers[tracker_count++];
    memset(t, 0, sizeof *t);
    t->window = window;
    t->damage = D.create(D.dpy, window, XDamageReportNonEmpty);
    t->dirty = 1;
    t->used = ++use_clock;
    return t;
}

static struct { unsigned long binds, copies, gpu, partial, multi, skips, newtex, realloc, bigdamage; double bytes, ms, area; } stats;

// Retângulo de cópia, já recortado ao pixmap.
typedef struct { int x, y, w, h; } copy_box;
#define BOX_MAX 16

static long clip_box(XRectangle r, int w, int h, copy_box *out) {
    int x0 = r.x < 0 ? 0 : r.x, y0 = r.y < 0 ? 0 : r.y;
    int x1 = r.x + r.width, y1 = r.y + r.height;
    if (x1 > w) x1 = w;
    if (y1 > h) y1 = h;
    if (x1 <= x0 || y1 <= y0)
        return 0;
    *out = (copy_box){ x0, y0, x1 - x0, y1 - y0 };
    return (long)(x1 - x0) * (y1 - y0);
}

static double now_ms(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec * 1e3 + t.tv_nsec / 1e6;
}

static void stats_tick(void) {
    if (!debug)
        return;
    static double last;
    double now = now_ms();
    if (!last)
        last = now;
    if (now - last < 10000)
        return;
    double secs = (now - last) / 1000;
    logf_("últimos %.0fs: %.0f binds/s, %.0f cópias/s (%.0f pela GPU, %.0f parciais, %.0f em vários retângulos), %.0f puladas/s,"
          " %.1f MB/s, %.1f ms/s copiando (%.2f ms por cópia)"
          " | textura nova %.0f/s, realocadas %.0f/s, dano grande %.0f/s (área média %.0f%%)",
          secs, stats.binds / secs, stats.copies / secs, stats.gpu / secs, stats.partial / secs, stats.multi / secs,
          stats.skips / secs, stats.bytes / secs / 1e6, stats.ms / secs,
          stats.copies ? stats.ms / stats.copies : 0, stats.newtex / secs, stats.realloc / secs,
          stats.bigdamage / secs,
          stats.copies ? 100 * stats.area / stats.copies : 0);
    memset(&stats, 0, sizeof stats);
    last = now;
}

static struct {
    void (*TexImage2D)(GLenum, GLint, GLint, GLsizei, GLsizei, GLint, GLenum, GLenum, const void *);
    void (*TexSubImage2D)(GLenum, GLint, GLint, GLint, GLsizei, GLsizei, GLenum, GLenum, const void *);
    void (*PixelStorei)(GLenum, GLint);
    void (*GetIntegerv)(GLenum, GLint *);
    void (*BindBuffer)(GLenum, GLuint);
    void (*GetTexLevelParameteriv)(GLenum, GLint, GLenum, GLint *);
    void *(*GetCurrentContext)(void);
} gl;

// Uma textura apagada pode ter o nome reaproveitado por outra: esquece a cópia.
static void (*real_delete_textures)(GLsizei, const GLuint *);
static void shim_delete_textures(GLsizei n, const GLuint *textures) {
    void *context = gl.GetCurrentContext ? gl.GetCurrentContext() : NULL;
    pthread_mutex_lock(&lock);
    for (GLsizei k = 0; textures && k < n; k++)
        for (size_t i = 0; i < tracker_count; i++)
            if (trackers[i].texture == textures[k] && trackers[i].context == context)
                trackers[i].texture = 0;
    pthread_mutex_unlock(&lock);
    if (real_delete_textures)
        real_delete_textures(n, textures);
}

// --- Cópia pela GPU (DMA-BUF) -------------------------------------------------

// A cópia pela CPU lê a janela inteira do Xwayland (glamor: a GPU devolve
// 33 MB por quadro em 4K) e manda de volta para a textura: ~11 ms por quadro.
// Aqui o buffer da janela vem direto da GPU: o DRI3 dá o DMA-BUF do pixmap, o
// Vulkan o importa e copia (blit, BGRA -> RGBA, os mesmos bytes) para uma
// imagem exportada ao OpenGL da Steam pelo GL_EXT_memory_object_fd, e de lá o
// glCopyImageSubData leva para a textura ligada. Nenhum pixel passa pela CPU.
// Semáforos compartilhados ordenam Vulkan e GL na GPU; o DMA-BUF tem as cercas
// do Xwayland (sync_file) esperadas antes do blit.
// Qualquer falha cai na cópia pela CPU. STEAM_TFP_SHIM_NOGPU=1 desliga isto.

#define GL_HANDLE_TYPE_OPAQUE_FD_EXT_ 0x9586
#define GL_DEDICATED_MEMORY_OBJECT_EXT_ 0x9581
#define GL_TEXTURE_TILING_EXT_ 0x9580
#define GL_OPTIMAL_TILING_EXT_ 0x9584
#define GL_LAYOUT_TRANSFER_SRC_EXT_ 0x9592
#define GL_DEVICE_UUID_EXT_ 0x9597
#ifndef GL_RGBA8
#define GL_RGBA8 0x8058
#endif

static struct {
    int state;   // 0 = não iniciado, 1 = ok, -1 = indisponível
    int sync_file;   // 1 = DMA_BUF_IOCTL_EXPORT/IMPORT_SYNC_FILE funcionam
    VkInstance inst;
    VkPhysicalDevice phys;
    VkDevice dev;
    VkQueue queue;
    uint32_t qfam;
    VkCommandPool pool;
    VkPhysicalDeviceMemoryProperties memprops;
    uint64_t blit_modifiers[64];   // modificadores DRM com blit de origem
    int nblit_modifiers;
#define VKF(name) PFN_##name name
    VKF(vkGetInstanceProcAddr);
    VKF(vkDestroyInstance);
    VKF(vkEnumeratePhysicalDevices);
    VKF(vkGetPhysicalDeviceProperties2);
    VKF(vkGetPhysicalDeviceQueueFamilyProperties);
    VKF(vkGetPhysicalDeviceMemoryProperties);
    VKF(vkGetPhysicalDeviceFormatProperties2);
    VKF(vkEnumerateDeviceExtensionProperties);
    VKF(vkCreateDevice);
    VKF(vkGetDeviceProcAddr);
    VKF(vkGetDeviceQueue);
    VKF(vkCreateCommandPool);
    VKF(vkAllocateCommandBuffers);
    VKF(vkFreeCommandBuffers);
    VKF(vkBeginCommandBuffer);
    VKF(vkEndCommandBuffer);
    VKF(vkCmdPipelineBarrier);
    VKF(vkCmdBlitImage);
    VKF(vkCreateImage);
    VKF(vkDestroyImage);
    VKF(vkGetImageMemoryRequirements);
    VKF(vkAllocateMemory);
    VKF(vkFreeMemory);
    VKF(vkBindImageMemory);
    VKF(vkGetMemoryFdKHR);
    VKF(vkGetMemoryFdPropertiesKHR);
    VKF(vkCreateSemaphore);
    VKF(vkDestroySemaphore);
    VKF(vkGetSemaphoreFdKHR);
    VKF(vkImportSemaphoreFdKHR);
    VKF(vkCreateFence);
    VKF(vkDestroyFence);
    VKF(vkWaitForFences);
    VKF(vkGetFenceStatus);
    VKF(vkResetFences);
    VKF(vkQueueSubmit);
#undef VKF
    // xcb-dri3
    xcb_extension_t *dri3_id;
    xcb_dri3_query_version_cookie_t (*dri3_query_version)(xcb_connection_t *, uint32_t, uint32_t);
    xcb_dri3_query_version_reply_t *(*dri3_query_version_reply)(xcb_connection_t *, xcb_dri3_query_version_cookie_t, xcb_generic_error_t **);
    xcb_dri3_buffers_from_pixmap_cookie_t (*dri3_buffers)(xcb_connection_t *, xcb_pixmap_t);
    xcb_dri3_buffers_from_pixmap_reply_t *(*dri3_buffers_reply)(xcb_connection_t *, xcb_dri3_buffers_from_pixmap_cookie_t, xcb_generic_error_t **);
    int *(*dri3_buffers_fds)(xcb_connection_t *, xcb_dri3_buffers_from_pixmap_reply_t *);
    uint32_t *(*dri3_buffers_strides)(const xcb_dri3_buffers_from_pixmap_reply_t *);
    uint32_t *(*dri3_buffers_offsets)(const xcb_dri3_buffers_from_pixmap_reply_t *);
    // GL
    void (*CreateMemoryObjects)(GLsizei, GLuint *);
    void (*DeleteMemoryObjects)(GLsizei, const GLuint *);
    void (*MemoryObjectParameteriv)(GLuint, GLenum, const GLint *);
    void (*ImportMemoryFd)(GLuint, GLuint64, GLenum, GLint);
    void (*TexStorageMem2D)(GLenum, GLsizei, GLenum, GLsizei, GLsizei, GLuint, GLuint64);
    void (*GenSemaphores)(GLsizei, GLuint *);
    void (*DeleteSemaphores)(GLsizei, const GLuint *);
    void (*ImportSemaphoreFd)(GLuint, GLenum, GLint);
    void (*WaitSemaphore)(GLuint, GLuint, const GLuint *, GLuint, const GLuint *, const GLenum *);
    void (*SignalSemaphore)(GLuint, GLuint, const GLuint *, GLuint, const GLuint *, const GLenum *);
    void (*CopyImageSubData)(GLuint, GLenum, GLint, GLint, GLint, GLint, GLuint, GLenum, GLint, GLint, GLint, GLint, GLsizei, GLsizei, GLsizei);
    void (*GetUnsignedBytei_v)(GLenum, GLuint, GLubyte *);
    void (*GenTextures)(GLsizei, GLuint *);
    void (*BindTexture)(GLenum, GLuint);
    void (*TexParameteri)(GLenum, GLenum, GLint);
    GLenum (*GetError)(void);
    void (*Flush)(void);
} V;

// Dois conjuntos por janela: o quadro N só espera pelo N-2 na CPU.
#define GPU_RING 2
#define GPU_SLOTS 8
// Buffers do Xwayland importados por janela. Ao esconder e mostrar a janela
// (abrir/fechar o overlay) o Xwayland cria um buffer novo, que nunca repete:
// basta o atual e o anterior (cujas cópias podem ainda estar na fila). Mais
// que isso só seguraria na VRAM buffers que o Xwayland já descartou.
#define GPU_SRCS 2

// Um buffer (DMA-BUF) do Xwayland importado no Vulkan, com os comandos de
// cópia dele para o destino da janela já gravados.
typedef struct {
    dev_t st_dev;
    ino_t st_ino;
    int fd;   // aberto enquanto a importação vive (cercas do sync_file)
    uint64_t modifier;
    VkImage image;
    VkDeviceMemory mem;
    VkCommandBuffer cmd[GPU_RING];
    int pending[GPU_RING];   // cmd[i] na fila, sob fence[i] da janela
    unsigned long used;
} gpu_src;

typedef struct {
    Window window;
    void *context;
    int w, h, broken;
    // Destino: imagem Vulkan exportada ao GL, fixa enquanto o tamanho não muda.
    VkImage dst;
    VkDeviceMemory dst_mem;
    VkSemaphore vk_done, gl_done;
    VkFence fence[GPU_RING];
    VkSemaphore acquire[GPU_RING], release[GPU_RING];
    int submitted[GPU_RING];
    int ring;
    int gl_signaled;
    GLuint gl_mem, gl_tex, gl_vk_done, gl_gl_done;
    gpu_src srcs[GPU_SRCS];
    int nsrcs;
    unsigned long used;
} gpu_slot;

static gpu_slot gpu_slots[GPU_SLOTS];
static unsigned long gpu_clock;

static void *vk_instance_fn(const char *name) {
    return (void *)V.vkGetInstanceProcAddr(V.inst, name);
}

static int gpu_has_ext(VkExtensionProperties *exts, uint32_t n, const char *name) {
    for (uint32_t i = 0; i < n; i++)
        if (strcmp(exts[i].extensionName, name) == 0)
            return 1;
    return 0;
}

static int gpu_init(xcb_connection_t *c) {
    if (V.state)
        return V.state > 0;
    V.state = -1;
    const char *off = getenv("STEAM_TFP_SHIM_NOGPU");
    if (off && *off == '1')
        return 0;

    // DRI3 1.2 (buffers_from_pixmap com modificadores).
    static void *dri3_lib;
#define LOADD(field, name) (*(void **)&V.field = lib_sym(&dri3_lib, "libxcb-dri3.so.0", name))
    if (!LOADD(dri3_id, "xcb_dri3_id") || !LOADD(dri3_query_version, "xcb_dri3_query_version")
        || !LOADD(dri3_query_version_reply, "xcb_dri3_query_version_reply")
        || !LOADD(dri3_buffers, "xcb_dri3_buffers_from_pixmap")
        || !LOADD(dri3_buffers_reply, "xcb_dri3_buffers_from_pixmap_reply")
        || !LOADD(dri3_buffers_fds, "xcb_dri3_buffers_from_pixmap_reply_fds")
        || !LOADD(dri3_buffers_strides, "xcb_dri3_buffers_from_pixmap_strides")
        || !LOADD(dri3_buffers_offsets, "xcb_dri3_buffers_from_pixmap_offsets")) {
        logf_("GPU: libxcb-dri3 indisponível");
        return 0;
    }
#undef LOADD
    const xcb_query_extension_reply_t *ext = X.get_extension_data(c, V.dri3_id);
    xcb_dri3_query_version_reply_t *ver = ext && ext->present
        ? V.dri3_query_version_reply(c, V.dri3_query_version(c, 1, 2), NULL) : NULL;
    int dri3_ok = ver && (ver->major_version > 1 || (ver->major_version == 1 && ver->minor_version >= 2));
    free(ver);
    if (!dri3_ok) {
        logf_("GPU: DRI3 1.2 indisponível");
        return 0;
    }

    // GL: memória e semáforos externos.
#define LOADG(field, name) (*(void **)&V.field = driver_proc(name))
    if (!LOADG(CreateMemoryObjects, "glCreateMemoryObjectsEXT") || !LOADG(DeleteMemoryObjects, "glDeleteMemoryObjectsEXT")
        || !LOADG(MemoryObjectParameteriv, "glMemoryObjectParameterivEXT") || !LOADG(ImportMemoryFd, "glImportMemoryFdEXT")
        || !LOADG(TexStorageMem2D, "glTexStorageMem2DEXT") || !LOADG(GenSemaphores, "glGenSemaphoresEXT")
        || !LOADG(DeleteSemaphores, "glDeleteSemaphoresEXT") || !LOADG(ImportSemaphoreFd, "glImportSemaphoreFdEXT")
        || !LOADG(WaitSemaphore, "glWaitSemaphoreEXT") || !LOADG(SignalSemaphore, "glSignalSemaphoreEXT")
        || !LOADG(CopyImageSubData, "glCopyImageSubData") || !LOADG(GetUnsignedBytei_v, "glGetUnsignedBytei_vEXT")
        || !LOADG(GenTextures, "glGenTextures") || !LOADG(BindTexture, "glBindTexture")
        || !LOADG(TexParameteri, "glTexParameteri") || !LOADG(GetError, "glGetError") || !LOADG(Flush, "glFlush")) {
        logf_("GPU: GL_EXT_memory_object_fd/semaphore_fd indisponíveis");
        return 0;
    }
#undef LOADG
    GLubyte gl_uuid[VK_UUID_SIZE] = { 0 };
    V.GetError();
    V.GetUnsignedBytei_v(GL_DEVICE_UUID_EXT_, 0, gl_uuid);
    if (V.GetError() != GL_NO_ERROR) {
        logf_("GPU: GL não informa o UUID do dispositivo");
        return 0;
    }

    // Vulkan, sem camadas implícitas (overlay da Steam, MangoHud, WSI do
    // gamescope): só copiamos imagens, nada de superfícies.
    static void *vk_lib;
    V.vkGetInstanceProcAddr = (PFN_vkGetInstanceProcAddr)lib_sym(&vk_lib, "libvulkan.so.1", "vkGetInstanceProcAddr");
    if (!V.vkGetInstanceProcAddr) {
        logf_("GPU: libvulkan indisponível");
        return 0;
    }
    PFN_vkCreateInstance create_instance = (PFN_vkCreateInstance)V.vkGetInstanceProcAddr(NULL, "vkCreateInstance");
    VkApplicationInfo app = { .sType = VK_STRUCTURE_TYPE_APPLICATION_INFO, .pApplicationName = SHIM_NAME, .apiVersion = VK_API_VERSION_1_3 };
    VkInstanceCreateInfo ici = { .sType = VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO, .pApplicationInfo = &app };
    char *saved = getenv("VK_LOADER_LAYERS_DISABLE") ? strdup(getenv("VK_LOADER_LAYERS_DISABLE")) : NULL;
    setenv("VK_LOADER_LAYERS_DISABLE", "~implicit~", 1);
    VkResult r = create_instance ? create_instance(&ici, NULL, &V.inst) : VK_ERROR_INITIALIZATION_FAILED;
    if (saved) {
        setenv("VK_LOADER_LAYERS_DISABLE", saved, 1);
        free(saved);
    } else {
        unsetenv("VK_LOADER_LAYERS_DISABLE");
    }
    if (r != VK_SUCCESS) {
        logf_("GPU: vkCreateInstance falhou (%d)", r);
        return 0;
    }
#define LOADI(name) (*(void **)&V.name = vk_instance_fn(#name))
    LOADI(vkDestroyInstance);
    if (!LOADI(vkEnumeratePhysicalDevices) || !LOADI(vkGetPhysicalDeviceProperties2)
        || !LOADI(vkGetPhysicalDeviceQueueFamilyProperties) || !LOADI(vkGetPhysicalDeviceMemoryProperties)
        || !LOADI(vkGetPhysicalDeviceFormatProperties2) || !LOADI(vkEnumerateDeviceExtensionProperties)
        || !LOADI(vkCreateDevice) || !LOADI(vkGetDeviceProcAddr))
        goto fail;
#undef LOADI

    // O mesmo dispositivo do GL da Steam.
    VkPhysicalDevice devs[8];
    uint32_t ndev = 8;
    V.vkEnumeratePhysicalDevices(V.inst, &ndev, devs);
    for (uint32_t i = 0; i < ndev && !V.phys; i++) {
        VkPhysicalDeviceIDProperties id = { .sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_ID_PROPERTIES };
        VkPhysicalDeviceProperties2 props = { .sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PROPERTIES_2, .pNext = &id };
        V.vkGetPhysicalDeviceProperties2(devs[i], &props);
        if (memcmp(id.deviceUUID, gl_uuid, VK_UUID_SIZE) == 0 && props.properties.apiVersion >= VK_API_VERSION_1_3)
            V.phys = devs[i];
    }
    if (!V.phys) {
        logf_("GPU: nenhum dispositivo Vulkan 1.3 com o UUID do GL");
        goto fail;
    }
    static const char *const need[] = {
        VK_KHR_EXTERNAL_MEMORY_FD_EXTENSION_NAME,
        VK_EXT_EXTERNAL_MEMORY_DMA_BUF_EXTENSION_NAME,
        VK_EXT_IMAGE_DRM_FORMAT_MODIFIER_EXTENSION_NAME,
        VK_KHR_EXTERNAL_SEMAPHORE_FD_EXTENSION_NAME,
        VK_EXT_QUEUE_FAMILY_FOREIGN_EXTENSION_NAME,
    };
    uint32_t next = 0;
    V.vkEnumerateDeviceExtensionProperties(V.phys, NULL, &next, NULL);
    VkExtensionProperties *exts = calloc(next ? next : 1, sizeof *exts);
    V.vkEnumerateDeviceExtensionProperties(V.phys, NULL, &next, exts);
    for (size_t i = 0; i < sizeof need / sizeof *need; i++)
        if (!gpu_has_ext(exts, next, need[i])) {
            logf_("GPU: falta a extensão %s", need[i]);
            free(exts);
            goto fail;
        }
    free(exts);

    uint32_t nfam = 0;
    V.vkGetPhysicalDeviceQueueFamilyProperties(V.phys, &nfam, NULL);
    VkQueueFamilyProperties fams[16];
    if (nfam > 16)
        nfam = 16;
    V.vkGetPhysicalDeviceQueueFamilyProperties(V.phys, &nfam, fams);
    V.qfam = UINT32_MAX;
    for (uint32_t i = 0; i < nfam && V.qfam == UINT32_MAX; i++)
        if (fams[i].queueFlags & VK_QUEUE_GRAPHICS_BIT)   // o blit pede uma fila gráfica
            V.qfam = i;
    if (V.qfam == UINT32_MAX)
        goto fail;
    float priority = 1.0f;
    VkDeviceQueueCreateInfo qci = { .sType = VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO,
        .queueFamilyIndex = V.qfam, .queueCount = 1, .pQueuePriorities = &priority };
    VkDeviceCreateInfo dci = { .sType = VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO, .queueCreateInfoCount = 1,
        .pQueueCreateInfos = &qci, .enabledExtensionCount = sizeof need / sizeof *need, .ppEnabledExtensionNames = need };
    if ((r = V.vkCreateDevice(V.phys, &dci, NULL, &V.dev)) != VK_SUCCESS) {
        logf_("GPU: vkCreateDevice falhou (%d)", r);
        goto fail;
    }
#define LOADDEV(name) (*(void **)&V.name = (void *)V.vkGetDeviceProcAddr(V.dev, #name))
    if (!LOADDEV(vkGetDeviceQueue) || !LOADDEV(vkCreateCommandPool) || !LOADDEV(vkAllocateCommandBuffers)
        || !LOADDEV(vkFreeCommandBuffers) || !LOADDEV(vkBeginCommandBuffer) || !LOADDEV(vkEndCommandBuffer)
        || !LOADDEV(vkCmdPipelineBarrier) || !LOADDEV(vkCmdBlitImage) || !LOADDEV(vkCreateImage)
        || !LOADDEV(vkDestroyImage) || !LOADDEV(vkGetImageMemoryRequirements) || !LOADDEV(vkAllocateMemory)
        || !LOADDEV(vkFreeMemory) || !LOADDEV(vkBindImageMemory) || !LOADDEV(vkGetMemoryFdKHR)
        || !LOADDEV(vkGetMemoryFdPropertiesKHR) || !LOADDEV(vkCreateSemaphore) || !LOADDEV(vkDestroySemaphore)
        || !LOADDEV(vkGetSemaphoreFdKHR) || !LOADDEV(vkImportSemaphoreFdKHR) || !LOADDEV(vkCreateFence)
        || !LOADDEV(vkDestroyFence) || !LOADDEV(vkWaitForFences) || !LOADDEV(vkGetFenceStatus) || !LOADDEV(vkResetFences)
        || !LOADDEV(vkQueueSubmit))
        goto fail;
#undef LOADDEV
    V.vkGetDeviceQueue(V.dev, V.qfam, 0, &V.queue);
    VkCommandPoolCreateInfo pci = { .sType = VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO, .queueFamilyIndex = V.qfam };
    if (V.vkCreateCommandPool(V.dev, &pci, NULL, &V.pool) != VK_SUCCESS)
        goto fail;
    V.vkGetPhysicalDeviceMemoryProperties(V.phys, &V.memprops);

    // Modificadores DRM de B8G8R8A8 (ARGB8888 do X) que servem de origem de blit.
    VkDrmFormatModifierPropertiesListEXT mods = { .sType = VK_STRUCTURE_TYPE_DRM_FORMAT_MODIFIER_PROPERTIES_LIST_EXT };
    VkFormatProperties2 fp = { .sType = VK_STRUCTURE_TYPE_FORMAT_PROPERTIES_2, .pNext = &mods };
    V.vkGetPhysicalDeviceFormatProperties2(V.phys, VK_FORMAT_B8G8R8A8_UNORM, &fp);
    VkDrmFormatModifierPropertiesEXT modprops[64];
    if (mods.drmFormatModifierCount > 64)
        mods.drmFormatModifierCount = 64;
    mods.pDrmFormatModifierProperties = modprops;
    V.vkGetPhysicalDeviceFormatProperties2(V.phys, VK_FORMAT_B8G8R8A8_UNORM, &fp);
    for (uint32_t i = 0; i < mods.drmFormatModifierCount; i++)
        if (modprops[i].drmFormatModifierPlaneCount == 1
            && (modprops[i].drmFormatModifierTilingFeatures & VK_FORMAT_FEATURE_BLIT_SRC_BIT))
            V.blit_modifiers[V.nblit_modifiers++] = modprops[i].drmFormatModifier;
    if (!V.nblit_modifiers) {
        logf_("GPU: nenhum modificador DRM com blit");
        goto fail;
    }

    V.sync_file = 1;
    V.state = 1;
    logf_("GPU: cópia por DMA-BUF ativa (%d modificadores com blit)", V.nblit_modifiers);
    return 1;
fail:
    logf_("GPU: indisponível, copiando pela CPU");
    return 0;
}

static int32_t gpu_memory_type(uint32_t bits, VkMemoryPropertyFlags want) {
    for (uint32_t i = 0; i < V.memprops.memoryTypeCount; i++)
        if ((bits & (1u << i)) && (V.memprops.memoryTypes[i].propertyFlags & want) == want)
            return (int32_t)i;
    return -1;
}

// Espera as cópias desta janela ainda na fila (só ao desmontar algo).
static void gpu_slot_idle(gpu_slot *s) {
    for (int i = 0; i < GPU_RING; i++)
        if (s->submitted[i] && s->fence[i]) {
            V.vkWaitForFences(V.dev, 1, &s->fence[i], VK_TRUE, 1000000000ull);
            V.vkResetFences(V.dev, 1, &s->fence[i]);
            s->submitted[i] = 0;
            for (int k = 0; k < s->nsrcs; k++)
                s->srcs[k].pending[i] = 0;
        }
}

static void gpu_src_free(gpu_src *src) {
    for (int i = 0; i < GPU_RING; i++)
        if (src->cmd[i])
            V.vkFreeCommandBuffers(V.dev, V.pool, 1, &src->cmd[i]);
    if (src->image)
        V.vkDestroyImage(V.dev, src->image, NULL);
    if (src->mem)
        V.vkFreeMemory(V.dev, src->mem, NULL);
    if (src->fd >= 0)
        close(src->fd);
    memset(src, 0, sizeof *src);
    src->fd = -1;
}

// Libera tudo de uma janela (as cópias na fila terminam antes).
static void gpu_slot_free(gpu_slot *s) {
    gpu_slot_idle(s);
    for (int i = 0; i < s->nsrcs; i++)
        gpu_src_free(&s->srcs[i]);
    void *current = gl.GetCurrentContext ? gl.GetCurrentContext() : NULL;
    if (s->context && current == s->context) {
        // A textura antes da memória que a sustenta.
        if (s->gl_tex && real_delete_textures)
            real_delete_textures(1, &s->gl_tex);
        if (s->gl_mem)
            V.DeleteMemoryObjects(1, &s->gl_mem);
        GLuint sems[2] = { s->gl_vk_done, s->gl_gl_done };
        if (sems[0] || sems[1])
            V.DeleteSemaphores(2, sems);
    }
    for (int i = 0; i < GPU_RING; i++) {
        if (s->fence[i])
            V.vkDestroyFence(V.dev, s->fence[i], NULL);
        if (s->acquire[i])
            V.vkDestroySemaphore(V.dev, s->acquire[i], NULL);
        if (s->release[i])
            V.vkDestroySemaphore(V.dev, s->release[i], NULL);
    }
    if (s->vk_done)
        V.vkDestroySemaphore(V.dev, s->vk_done, NULL);
    if (s->gl_done)
        V.vkDestroySemaphore(V.dev, s->gl_done, NULL);
    if (s->dst)
        V.vkDestroyImage(V.dev, s->dst, NULL);
    if (s->dst_mem)
        V.vkFreeMemory(V.dev, s->dst_mem, NULL);
    Window window = s->window;
    int broken = s->broken;
    unsigned long used = s->used;
    memset(s, 0, sizeof *s);
    s->window = window;
    s->broken = broken;
    s->used = used;
}

static VkSemaphore gpu_semaphore(VkExternalSemaphoreHandleTypeFlagBits export_type) {
    VkExportSemaphoreCreateInfo exp = { .sType = VK_STRUCTURE_TYPE_EXPORT_SEMAPHORE_CREATE_INFO, .handleTypes = export_type };
    VkSemaphoreCreateInfo sci = { .sType = VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO, .pNext = export_type ? &exp : NULL };
    VkSemaphore sem = VK_NULL_HANDLE;
    if (V.vkCreateSemaphore(V.dev, &sci, NULL, &sem) != VK_SUCCESS)
        return VK_NULL_HANDLE;
    return sem;
}

static int gpu_semaphore_fd(VkSemaphore sem) {
    VkSemaphoreGetFdInfoKHR info = { .sType = VK_STRUCTURE_TYPE_SEMAPHORE_GET_FD_INFO_KHR,
        .semaphore = sem, .handleType = VK_EXTERNAL_SEMAPHORE_HANDLE_TYPE_OPAQUE_FD_BIT };
    int fd = -1;
    return V.vkGetSemaphoreFdKHR(V.dev, &info, &fd) == VK_SUCCESS ? fd : -1;
}

// Destino da janela: imagem RGBA8 do Vulkan, exportada ao GL como textura,
// mais os semáforos Vulkan <-> GL e os de cada quadro do anel.
static int gpu_slot_build(gpu_slot *s, int w, int h, void *context) {
    s->w = w;
    s->h = h;
    s->context = context;
    VkExternalMemoryImageCreateInfo dst_ext = { .sType = VK_STRUCTURE_TYPE_EXTERNAL_MEMORY_IMAGE_CREATE_INFO,
        .handleTypes = VK_EXTERNAL_MEMORY_HANDLE_TYPE_OPAQUE_FD_BIT };
    VkImageCreateInfo ici = { .sType = VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO, .pNext = &dst_ext,
        .imageType = VK_IMAGE_TYPE_2D, .format = VK_FORMAT_R8G8B8A8_UNORM, .extent = { (uint32_t)w, (uint32_t)h, 1 },
        .mipLevels = 1, .arrayLayers = 1, .samples = VK_SAMPLE_COUNT_1_BIT, .tiling = VK_IMAGE_TILING_OPTIMAL,
        .usage = VK_IMAGE_USAGE_TRANSFER_DST_BIT | VK_IMAGE_USAGE_TRANSFER_SRC_BIT | VK_IMAGE_USAGE_SAMPLED_BIT,
        .sharingMode = VK_SHARING_MODE_EXCLUSIVE, .initialLayout = VK_IMAGE_LAYOUT_UNDEFINED };
    VkResult r;
    if ((r = V.vkCreateImage(V.dev, &ici, NULL, &s->dst)) != VK_SUCCESS) {
        logf_("GPU: vkCreateImage (destino) falhou (%d)", r);
        return 0;
    }
    VkMemoryRequirements req;
    V.vkGetImageMemoryRequirements(V.dev, s->dst, &req);
    int32_t type = gpu_memory_type(req.memoryTypeBits, VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT);
    if (type < 0)
        return 0;
    VkMemoryDedicatedAllocateInfo dst_ded = { .sType = VK_STRUCTURE_TYPE_MEMORY_DEDICATED_ALLOCATE_INFO, .image = s->dst };
    VkExportMemoryAllocateInfo exp = { .sType = VK_STRUCTURE_TYPE_EXPORT_MEMORY_ALLOCATE_INFO, .pNext = &dst_ded,
        .handleTypes = VK_EXTERNAL_MEMORY_HANDLE_TYPE_OPAQUE_FD_BIT };
    VkMemoryAllocateInfo mai = { .sType = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, .pNext = &exp,
        .allocationSize = req.size, .memoryTypeIndex = (uint32_t)type };
    if ((r = V.vkAllocateMemory(V.dev, &mai, NULL, &s->dst_mem)) != VK_SUCCESS
        || V.vkBindImageMemory(V.dev, s->dst, s->dst_mem, 0) != VK_SUCCESS) {
        logf_("GPU: memória do destino falhou (%d)", r);
        return 0;
    }
    VkMemoryGetFdInfoKHR gfd = { .sType = VK_STRUCTURE_TYPE_MEMORY_GET_FD_INFO_KHR, .memory = s->dst_mem,
        .handleType = VK_EXTERNAL_MEMORY_HANDLE_TYPE_OPAQUE_FD_BIT };
    int mem_fd = -1;
    if (V.vkGetMemoryFdKHR(V.dev, &gfd, &mem_fd) != VK_SUCCESS)
        return 0;

    s->vk_done = gpu_semaphore(VK_EXTERNAL_SEMAPHORE_HANDLE_TYPE_OPAQUE_FD_BIT);
    s->gl_done = gpu_semaphore(VK_EXTERNAL_SEMAPHORE_HANDLE_TYPE_OPAQUE_FD_BIT);
    int vk_done_fd = s->vk_done ? gpu_semaphore_fd(s->vk_done) : -1;
    int gl_done_fd = s->gl_done ? gpu_semaphore_fd(s->gl_done) : -1;

    // GL: a memória vira uma textura nossa; os semáforos, objetos GL.
    V.GetError();
    V.CreateMemoryObjects(1, &s->gl_mem);
    GLint dedicated = GL_TRUE;
    V.MemoryObjectParameteriv(s->gl_mem, GL_DEDICATED_MEMORY_OBJECT_EXT_, &dedicated);
    V.ImportMemoryFd(s->gl_mem, req.size, GL_HANDLE_TYPE_OPAQUE_FD_EXT_, mem_fd);
    GLint bound = 0;
    gl.GetIntegerv(GL_TEXTURE_BINDING_2D, &bound);
    V.GenTextures(1, &s->gl_tex);
    V.BindTexture(GL_TEXTURE_2D, s->gl_tex);
    V.TexParameteri(GL_TEXTURE_2D, GL_TEXTURE_TILING_EXT_, GL_OPTIMAL_TILING_EXT_);
    V.TexStorageMem2D(GL_TEXTURE_2D, 1, GL_RGBA8, w, h, s->gl_mem, 0);
    V.BindTexture(GL_TEXTURE_2D, (GLuint)bound);
    V.GenSemaphores(1, &s->gl_vk_done);
    V.GenSemaphores(1, &s->gl_gl_done);
    if (vk_done_fd >= 0)
        V.ImportSemaphoreFd(s->gl_vk_done, GL_HANDLE_TYPE_OPAQUE_FD_EXT_, vk_done_fd);
    if (gl_done_fd >= 0)
        V.ImportSemaphoreFd(s->gl_gl_done, GL_HANDLE_TYPE_OPAQUE_FD_EXT_, gl_done_fd);
    GLenum err = V.GetError();
    if (err != GL_NO_ERROR || vk_done_fd < 0 || gl_done_fd < 0) {
        logf_("GPU: importar no GL falhou (erro GL 0x%x)", err);
        return 0;
    }

    for (int i = 0; i < GPU_RING; i++) {
        VkFenceCreateInfo fci = { .sType = VK_STRUCTURE_TYPE_FENCE_CREATE_INFO };
        if (V.vkCreateFence(V.dev, &fci, NULL, &s->fence[i]) != VK_SUCCESS)
            return 0;
        s->acquire[i] = gpu_semaphore(0);
        s->release[i] = gpu_semaphore(VK_EXTERNAL_SEMAPHORE_HANDLE_TYPE_SYNC_FD_BIT);
        if (!s->acquire[i] || !s->release[i])
            return 0;
    }
    return 1;
}

// Importa um buffer do Xwayland e grava a cópia dele para o destino da janela.
// dmabuf_fd passa a ser do src (mesmo em caso de falha).
static int gpu_src_build(gpu_slot *s, gpu_src *src, int dmabuf_fd, struct stat *st,
                         uint32_t stride, uint32_t offset, uint64_t modifier) {
    int w = s->w, h = s->h;
    src->fd = dmabuf_fd;
    src->st_dev = st->st_dev;
    src->st_ino = st->st_ino;
    src->modifier = modifier;

    int blit_ok = 0;
    for (int i = 0; i < V.nblit_modifiers; i++)
        if (V.blit_modifiers[i] == modifier)
            blit_ok = 1;
    if (!blit_ok) {
        logf_("GPU: modificador 0x%llx sem blit", (unsigned long long)modifier);
        return 0;
    }

    VkSubresourceLayout plane = { .offset = offset, .rowPitch = stride };
    VkImageDrmFormatModifierExplicitCreateInfoEXT mod = { .sType = VK_STRUCTURE_TYPE_IMAGE_DRM_FORMAT_MODIFIER_EXPLICIT_CREATE_INFO_EXT,
        .drmFormatModifier = modifier, .drmFormatModifierPlaneCount = 1, .pPlaneLayouts = &plane };
    VkExternalMemoryImageCreateInfo src_ext = { .sType = VK_STRUCTURE_TYPE_EXTERNAL_MEMORY_IMAGE_CREATE_INFO,
        .pNext = &mod, .handleTypes = VK_EXTERNAL_MEMORY_HANDLE_TYPE_DMA_BUF_BIT_EXT };
    VkImageCreateInfo ici = { .sType = VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO, .pNext = &src_ext,
        .imageType = VK_IMAGE_TYPE_2D, .format = VK_FORMAT_B8G8R8A8_UNORM, .extent = { (uint32_t)w, (uint32_t)h, 1 },
        .mipLevels = 1, .arrayLayers = 1, .samples = VK_SAMPLE_COUNT_1_BIT,
        .tiling = VK_IMAGE_TILING_DRM_FORMAT_MODIFIER_EXT, .usage = VK_IMAGE_USAGE_TRANSFER_SRC_BIT,
        .sharingMode = VK_SHARING_MODE_EXCLUSIVE, .initialLayout = VK_IMAGE_LAYOUT_UNDEFINED };
    VkResult r;
    if ((r = V.vkCreateImage(V.dev, &ici, NULL, &src->image)) != VK_SUCCESS) {
        logf_("GPU: vkCreateImage (DMA-BUF) falhou (%d)", r);
        return 0;
    }
    VkMemoryRequirements req;
    V.vkGetImageMemoryRequirements(V.dev, src->image, &req);
    VkMemoryFdPropertiesKHR fdprops = { .sType = VK_STRUCTURE_TYPE_MEMORY_FD_PROPERTIES_KHR };
    V.vkGetMemoryFdPropertiesKHR(V.dev, VK_EXTERNAL_MEMORY_HANDLE_TYPE_DMA_BUF_BIT_EXT, dmabuf_fd, &fdprops);
    int32_t type = gpu_memory_type(req.memoryTypeBits & fdprops.memoryTypeBits, 0);
    int import_fd = dup(dmabuf_fd);
    if (type < 0 || import_fd < 0) {
        if (import_fd >= 0)
            close(import_fd);
        logf_("GPU: sem tipo de memória para o DMA-BUF");
        return 0;
    }
    VkMemoryDedicatedAllocateInfo src_ded = { .sType = VK_STRUCTURE_TYPE_MEMORY_DEDICATED_ALLOCATE_INFO, .image = src->image };
    VkImportMemoryFdInfoKHR imp = { .sType = VK_STRUCTURE_TYPE_IMPORT_MEMORY_FD_INFO_KHR, .pNext = &src_ded,
        .handleType = VK_EXTERNAL_MEMORY_HANDLE_TYPE_DMA_BUF_BIT_EXT, .fd = import_fd };
    VkMemoryAllocateInfo mai = { .sType = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, .pNext = &imp,
        .allocationSize = req.size, .memoryTypeIndex = (uint32_t)type };
    if ((r = V.vkAllocateMemory(V.dev, &mai, NULL, &src->mem)) != VK_SUCCESS) {
        close(import_fd);
        logf_("GPU: importar o DMA-BUF falhou (%d)", r);
        return 0;
    }
    if (V.vkBindImageMemory(V.dev, src->image, src->mem, 0) != VK_SUCCESS)
        return 0;

    // Comandos fixos: os mesmos a cada quadro, gravados uma vez por anel.
    VkCommandBufferAllocateInfo cai = { .sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO,
        .commandPool = V.pool, .level = VK_COMMAND_BUFFER_LEVEL_PRIMARY, .commandBufferCount = GPU_RING };
    if (V.vkAllocateCommandBuffers(V.dev, &cai, src->cmd) != VK_SUCCESS)
        return 0;
    VkImageSubresourceRange range = { VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1 };
    for (int i = 0; i < GPU_RING; i++) {
        VkCommandBufferBeginInfo begin = { .sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO };
        V.vkBeginCommandBuffer(src->cmd[i], &begin);
        // Pega o buffer do Xwayland (fila "estrangeira") e prepara o destino;
        // o conteúdo anterior do destino não importa: o blit cobre tudo.
        VkImageMemoryBarrier in[2] = {
            { .sType = VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER, .srcAccessMask = 0,
              .dstAccessMask = VK_ACCESS_TRANSFER_READ_BIT, .oldLayout = VK_IMAGE_LAYOUT_GENERAL,
              .newLayout = VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, .srcQueueFamilyIndex = VK_QUEUE_FAMILY_FOREIGN_EXT,
              .dstQueueFamilyIndex = V.qfam, .image = src->image, .subresourceRange = range },
            { .sType = VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER, .srcAccessMask = 0,
              .dstAccessMask = VK_ACCESS_TRANSFER_WRITE_BIT, .oldLayout = VK_IMAGE_LAYOUT_UNDEFINED,
              .newLayout = VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, .srcQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED,
              .dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED, .image = s->dst, .subresourceRange = range },
        };
        V.vkCmdPipelineBarrier(src->cmd[i], VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT, VK_PIPELINE_STAGE_TRANSFER_BIT,
                               0, 0, NULL, 0, NULL, 2, in);
        // Mesmo tamanho, NEAREST: cada pixel copiado como está (só a ordem
        // dos canais muda, BGRA -> RGBA, como o glTexImage2D com GL_BGRA).
        VkImageBlit blit = {
            .srcSubresource = { VK_IMAGE_ASPECT_COLOR_BIT, 0, 0, 1 },
            .srcOffsets = { { 0, 0, 0 }, { w, h, 1 } },
            .dstSubresource = { VK_IMAGE_ASPECT_COLOR_BIT, 0, 0, 1 },
            .dstOffsets = { { 0, 0, 0 }, { w, h, 1 } },
        };
        V.vkCmdBlitImage(src->cmd[i], src->image, VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
                         s->dst, VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, 1, &blit, VK_FILTER_NEAREST);
        // Devolve o buffer ao Xwayland e entrega o destino ao GL.
        VkImageMemoryBarrier out[2] = {
            { .sType = VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER, .srcAccessMask = VK_ACCESS_TRANSFER_READ_BIT,
              .dstAccessMask = 0, .oldLayout = VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
              .newLayout = VK_IMAGE_LAYOUT_GENERAL, .srcQueueFamilyIndex = V.qfam,
              .dstQueueFamilyIndex = VK_QUEUE_FAMILY_FOREIGN_EXT, .image = src->image, .subresourceRange = range },
            { .sType = VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER, .srcAccessMask = VK_ACCESS_TRANSFER_WRITE_BIT,
              .dstAccessMask = 0, .oldLayout = VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,
              .newLayout = VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, .srcQueueFamilyIndex = V.qfam,
              .dstQueueFamilyIndex = VK_QUEUE_FAMILY_EXTERNAL, .image = s->dst, .subresourceRange = range },
        };
        V.vkCmdPipelineBarrier(src->cmd[i], VK_PIPELINE_STAGE_TRANSFER_BIT, VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT,
                               0, 0, NULL, 0, NULL, 2, out);
        if (V.vkEndCommandBuffer(src->cmd[i]) != VK_SUCCESS)
            return 0;
    }
    return 1;
}

static gpu_slot *gpu_slot_for(Window window) {
    gpu_slot *free_slot = NULL, *oldest = NULL;
    for (int i = 0; i < GPU_SLOTS; i++) {
        gpu_slot *s = &gpu_slots[i];
        if (s->window == window) {
            s->used = ++gpu_clock;
            return s;
        }
        if (!s->window && !free_slot)
            free_slot = s;
        if (!oldest || s->used < oldest->used)
            oldest = s;
    }
    gpu_slot *s = free_slot ? free_slot : oldest;
    if (s->window)
        gpu_slot_free(s);
    memset(s, 0, sizeof *s);
    s->window = window;
    s->used = ++gpu_clock;
    return s;
}

// O buffer `st` desta janela: um já importado, ou importa (no lugar do mais
// antigo, se a lista estiver cheia). fd passa a ser do src ou é fechado.
static gpu_src *gpu_src_for(gpu_slot *s, int fd, struct stat *st, uint32_t stride, uint32_t offset,
                            uint64_t modifier, int *imported) {
    *imported = 0;
    for (int i = 0; i < s->nsrcs; i++) {
        gpu_src *src = &s->srcs[i];
        if (src->st_ino == st->st_ino && src->st_dev == st->st_dev && src->modifier == modifier) {
            close(fd);
            src->used = ++gpu_clock;
            return src;
        }
    }
    gpu_src *src;
    if (s->nsrcs < GPU_SRCS) {
        src = &s->srcs[s->nsrcs++];
        memset(src, 0, sizeof *src);
        src->fd = -1;
    } else {
        src = &s->srcs[0];
        for (int i = 1; i < s->nsrcs; i++)
            if (s->srcs[i].used < src->used)
                src = &s->srcs[i];
        // Os comandos dele só podem ser liberados fora da fila. O mais antigo
        // quase sempre já saiu: confere sem esperar e só espera se precisar.
        for (int i = 0; i < GPU_RING; i++)
            if (src->pending[i] && s->submitted[i]
                && V.vkGetFenceStatus(V.dev, s->fence[i]) != VK_SUCCESS) {
                V.vkWaitForFences(V.dev, 1, &s->fence[i], VK_TRUE, 1000000000ull);
            }
        gpu_src_free(src);
    }
    *imported = 1;
    if (!gpu_src_build(s, src, fd, st, stride, offset, modifier)) {
        gpu_src_free(src);
        s->nsrcs--;
        if (src != &s->srcs[s->nsrcs])
            *src = s->srcs[s->nsrcs];
        return NULL;
    }
    src->used = ++gpu_clock;
    return src;
}

// Copia o pixmap inteiro para a textura `texture` (ligada em `target`) pela
// GPU. 0 = não deu, nada foi mexido na textura: use a cópia pela CPU.
static int gpu_copy(xcb_connection_t *c, Window window, Pixmap pixmap, int w, int h,
                    GLuint texture, GLenum target, GLint tw, GLint th, GLint tformat) {
    if (!texture)
        return 0;
    if (!V.state) {
        double started = now_ms();
        gpu_init(c);
        logf_("GPU: iniciar levou %.1f ms", now_ms() - started);
    }
    if (V.state <= 0)
        return 0;
    gpu_slot *s = gpu_slot_for(window);
    if (s->broken)
        return 0;

    // O buffer por trás do pixmap: o mesmo de quadro em quadro enquanto a
    // janela fica visível; comparamos pelo inode do DMA-BUF.
    xcb_dri3_buffers_from_pixmap_reply_t *b = V.dri3_buffers_reply(c, V.dri3_buffers(c, pixmap), NULL);
    if (!b)
        return 0;
    int *fds = V.dri3_buffers_fds(c, b);
    int fd = b->nfd > 0 ? fds[0] : -1;
    for (int i = 1; i < b->nfd; i++)
        close(fds[i]);
    struct stat st;
    int usable = fd >= 0 && b->nfd == 1 && b->width == w && b->height == h
        && b->depth == 32 && b->bpp == 32 && fstat(fd, &st) == 0;
    if (!usable) {
        if (fd >= 0)
            close(fd);
        free(b);
        return 0;
    }
    double started = now_ms();
    void *context = gl.GetCurrentContext ? gl.GetCurrentContext() : NULL;
    if (s->dst && (s->w != w || s->h != h || s->context != context))
        gpu_slot_free(s);
    int built = 0;
    if (!s->dst) {
        if (!gpu_slot_build(s, w, h, context)) {
            close(fd);
            free(b);
            gpu_slot_free(s);
            s->broken = 1;   // esta janela fica na CPU
            return 0;
        }
        built = 1;
    }
    int imported;
    gpu_src *src = gpu_src_for(s, fd, &st, V.dri3_buffers_strides(b)[0], V.dri3_buffers_offsets(b)[0],
                               b->modifier, &imported);
    uint64_t modifier = b->modifier;
    free(b);
    if (built || imported)
        logf_("GPU: janela 0x%lx %dx%d: %s%s (inode %lu, modificador 0x%llx, %d na lista) em %.1f ms",
              window, w, h, built ? "destino novo, " : "", src ? "buffer importado" : "importar falhou",
              (unsigned long)st.st_ino, (unsigned long long)modifier, s->nsrcs, now_ms() - started);
    if (!src) {
        s->broken = 1;
        return 0;
    }

    // Anel: espera o quadro N-2 desta janela (normalmente já terminou).
    int i = s->ring;
    s->ring = (s->ring + 1) % GPU_RING;
    if (s->submitted[i]) {
        if (V.vkWaitForFences(V.dev, 1, &s->fence[i], VK_TRUE, 200000000ull) != VK_SUCCESS) {
            logf_("GPU: a cópia anterior não terminou; janela 0x%lx volta para a CPU", window);
            s->broken = 1;
            return 0;
        }
        V.vkResetFences(V.dev, 1, &s->fence[i]);
        s->submitted[i] = 0;
    }
    for (int k = 0; k < s->nsrcs; k++)
        s->srcs[k].pending[i] = 0;

    // Espera o que o Xwayland ainda está desenhando no buffer.
    VkSemaphore waits[2];
    VkPipelineStageFlags stages[2] = { VK_PIPELINE_STAGE_TRANSFER_BIT, VK_PIPELINE_STAGE_TRANSFER_BIT };
    uint32_t nwait = 0;
    if (V.sync_file) {
        struct dma_buf_export_sync_file ex = { .flags = DMA_BUF_SYNC_READ, .fd = -1 };
        if (ioctl(src->fd, DMA_BUF_IOCTL_EXPORT_SYNC_FILE, &ex) == 0 && ex.fd >= 0) {
            VkImportSemaphoreFdInfoKHR isi = { .sType = VK_STRUCTURE_TYPE_IMPORT_SEMAPHORE_FD_INFO_KHR,
                .semaphore = s->acquire[i], .flags = VK_SEMAPHORE_IMPORT_TEMPORARY_BIT,
                .handleType = VK_EXTERNAL_SEMAPHORE_HANDLE_TYPE_SYNC_FD_BIT, .fd = ex.fd };
            if (V.vkImportSemaphoreFdKHR(V.dev, &isi) == VK_SUCCESS)
                waits[nwait++] = s->acquire[i];
            else
                close(ex.fd);
        } else {
            V.sync_file = 0;
            logf_("GPU: sem sync_file no DMA-BUF; seguindo sem as cercas do Xwayland");
        }
    }
    // E o GL ter terminado de ler o destino no quadro anterior.
    if (s->gl_signaled)
        waits[nwait++] = s->gl_done;
    VkSemaphore signals[2] = { s->vk_done, s->release[i] };
    VkSubmitInfo submit = { .sType = VK_STRUCTURE_TYPE_SUBMIT_INFO, .waitSemaphoreCount = nwait,
        .pWaitSemaphores = waits, .pWaitDstStageMask = stages, .commandBufferCount = 1,
        .pCommandBuffers = &src->cmd[i], .signalSemaphoreCount = 2, .pSignalSemaphores = signals };
    VkResult r = V.vkQueueSubmit(V.queue, 1, &submit, s->fence[i]);
    if (r != VK_SUCCESS) {
        logf_("GPU: vkQueueSubmit falhou (%d); janela 0x%lx volta para a CPU", r, window);
        s->broken = 1;
        return 0;
    }
    s->submitted[i] = 1;
    src->pending[i] = 1;
    s->gl_signaled = 0;

    // O Xwayland só escreve de novo no buffer depois da nossa leitura.
    if (V.sync_file) {
        VkSemaphoreGetFdInfoKHR gfi = { .sType = VK_STRUCTURE_TYPE_SEMAPHORE_GET_FD_INFO_KHR,
            .semaphore = s->release[i], .handleType = VK_EXTERNAL_SEMAPHORE_HANDLE_TYPE_SYNC_FD_BIT };
        int sync_fd = -1;
        if (V.vkGetSemaphoreFdKHR(V.dev, &gfi, &sync_fd) == VK_SUCCESS && sync_fd >= 0) {
            struct dma_buf_import_sync_file im = { .flags = DMA_BUF_SYNC_READ, .fd = sync_fd };
            ioctl(src->fd, DMA_BUF_IOCTL_IMPORT_SYNC_FILE, &im);
            close(sync_fd);
        }
    }

    // GL: espera o blit, prepara a textura da Steam e copia na GPU.
    GLenum layout = GL_LAYOUT_TRANSFER_SRC_EXT_;
    V.WaitSemaphore(s->gl_vk_done, 0, NULL, 1, &s->gl_tex, &layout);
    if (tw != w || th != h || (tformat != GL_RGBA8 && tformat != GL_RGBA)) {
        GLint unpack_buffer = 0;
        if (gl.BindBuffer) {
            gl.GetIntegerv(GL_PIXEL_UNPACK_BUFFER_BINDING, &unpack_buffer);
            if (unpack_buffer)
                gl.BindBuffer(GL_PIXEL_UNPACK_BUFFER, 0);
        }
        gl.TexImage2D(target, 0, GL_RGBA, w, h, 0, GL_BGRA, GL_UNSIGNED_INT_8_8_8_8_REV, NULL);
        if (unpack_buffer)
            gl.BindBuffer(GL_PIXEL_UNPACK_BUFFER, unpack_buffer);
        stats.realloc++;
    }
    V.GetError();
    V.CopyImageSubData(s->gl_tex, GL_TEXTURE_2D, 0, 0, 0, 0, texture, target, 0, 0, 0, 0, w, h, 1);
    GLenum err = V.GetError();
    V.SignalSemaphore(s->gl_gl_done, 0, NULL, 1, &s->gl_tex, &layout);
    V.Flush();
    s->gl_signaled = 1;
    if (err != GL_NO_ERROR) {
        // Ex.: textura da Steam incompleta (filtro com mipmap sem mipmaps).
        logf_("GPU: glCopyImageSubData recusado (0x%x); janela 0x%lx volta para a CPU", err, window);
        s->broken = 1;
        return 0;
    }
    return 1;
}

static void shim_bind_tex_image(Display *dpy, GLXDrawable draw, int buffer, const int *attribs) {
    (void)buffer;
    (void)attribs;
    if (!gl.TexImage2D) {
        gl.TexImage2D = driver_proc("glTexImage2D");
        gl.TexSubImage2D = driver_proc("glTexSubImage2D");
        gl.PixelStorei = driver_proc("glPixelStorei");
        gl.GetIntegerv = driver_proc("glGetIntegerv");
        gl.BindBuffer = driver_proc("glBindBuffer");
        gl.GetTexLevelParameteriv = driver_proc("glGetTexLevelParameteriv");
        gl.GetCurrentContext = driver_proc("glXGetCurrentContext");
    }
    if (!gl.TexImage2D || !gl.PixelStorei || !gl.GetIntegerv || !load_xcb())
        return;

    pthread_mutex_lock(&lock);
    fake_pixmap *f = find_fake(draw);
    if (!f) {
        pthread_mutex_unlock(&lock);
        logf_("glXBindTexImageEXT num pixmap desconhecido 0x%lx", draw);
        return;
    }
    xcb_connection_t *c = X.get_xcb(dpy);
    xcb_get_geometry_reply_t *geo = X.get_geometry_reply(c, X.get_geometry(c, f->pixmap), NULL);
    if (!geo) {
        pthread_mutex_unlock(&lock);
        return;
    }
    int w = geo->width, h = geo->height, depth = geo->depth;
    free(geo);
    if (w <= 0 || h <= 0 || (depth != 24 && depth != 32)) {
        Pixmap bad = f->pixmap;
        pthread_mutex_unlock(&lock);
        logf_("pixmap 0x%lx com profundidade %d não suportada", bad, depth);
        return;
    }

    // Copia o pixmap (32 bits por pixel, BGRA) do servidor. O buffer é
    // compartilhado: o lock fica até a textura receber os dados.
    GLint internal = f->format == GLX_TEXTURE_FORMAT_RGBA_EXT && depth == 32 ? GL_RGBA : GL_RGB;
    GLenum target = f->target == GLX_TEXTURE_RECTANGLE_EXT ? GL_TEXTURE_RECTANGLE : GL_TEXTURE_2D;
    Pixmap pixmap = f->pixmap;
    stats.binds++;

    // Janela sem mudanças e textura ainda com a nossa última cópia: nada a fazer.
    tracker *t = NULL;
    // Retângulos a copiar: o pixmap inteiro, ou só o que mudou.
    copy_box boxes[BOX_MAX] = { { 0, 0, w, h } };
    int nboxes = 1;
    GLint tw = 0, th = 0, tformat = 0;
    if (gl.GetTexLevelParameteriv) {
        gl.GetTexLevelParameteriv(target, 0, GL_TEXTURE_WIDTH, &tw);
        gl.GetTexLevelParameteriv(target, 0, GL_TEXTURE_HEIGHT, &th);
        gl.GetTexLevelParameteriv(target, 0, GL_TEXTURE_INTERNAL_FORMAT, &tformat);
    }
    GLint texture = 0;
    Window window = window_for_pixmap(dpy, pixmap);
    if (window && gl.GetTexLevelParameteriv && damage_init(dpy)) {
        t = tracker_for(window);
        if (!t->dirty)
            damage_drain();
        gl.GetIntegerv(target == GL_TEXTURE_2D ? GL_TEXTURE_BINDING_2D : 0x84F6 /* GL_TEXTURE_BINDING_RECTANGLE */, &texture);
        void *context = gl.GetCurrentContext ? gl.GetCurrentContext() : NULL;
        int same = (GLuint)texture == t->texture && context == t->context && texture != 0;
        if (!t->dirty && same && tw == w && th == h && t->w == w && t->h == h) {
            stats.skips++;
            pthread_mutex_unlock(&lock);
            stats_tick();
            return;
        }
        // A textura já tem a cópia anterior: basta o que mudou.
        int reusable = same && tw == w && th == h && t->w == w && t->h == h
            && gl.TexSubImage2D;
        // Zera o dano antes de copiar (o que mudar depois avisa de novo),
        // guardando a região que tinha mudado.
        t->dirty = 0;
        D.subtract(D.dpy, t->damage, None, D.region);
        if (!reusable)
            stats.newtex++;
        if (reusable) {
            XRectangle bounds;
            int n = 0;
            XRectangle *rects = D.fetch_region_bounds(D.dpy, D.region, &n, &bounds);
            copy_box b;
            long bounds_area = n > 0 ? clip_box(bounds, w, h, &b) : 0;
            if (bounds_area > 0) {
                stats.area += (double)bounds_area / ((double)w * h);
                if (bounds_area >= (long)w * h * 3 / 4)
                    stats.bigdamage++;
                // Vários retângulos separados (ex.: um painel que desliza e um
                // contador no canto): copia cada um se somam bem menos que a
                // caixa que os envolve; senão, a caixa.
                long sum = 0;
                int count = 0;
                copy_box parts[BOX_MAX];
                if (rects && n > 1 && n <= BOX_MAX)
                    for (int i = 0; i < n; i++) {
                        long a = clip_box(rects[i], w, h, &parts[count]);
                        if (a > 0) {
                            sum += a;
                            count++;
                        }
                    }
                if (count > 1 && sum < bounds_area * 3 / 4) {
                    memcpy(boxes, parts, sizeof(copy_box) * count);
                    nboxes = count;
                } else {
                    boxes[0] = b;
                }
            }
            if (rects)
                D.free_(rects);
        }
        damage_drain();
        // A textura passa a ter esta janela: qualquer outra que a tinha como
        // sua última cópia perde essa garantia. Sem isso, se a Steam reaproveita
        // a mesma textura para outra janela, a próxima ligação da primeira era
        // pulada e mostrava por um quadro o conteúdo da outra (flicker).
        for (size_t i = 0; i < tracker_count; i++)
            if (&trackers[i] != t && trackers[i].texture == (GLuint)texture
                && trackers[i].context == context)
                trackers[i].texture = 0;
        t->texture = (GLuint)texture;
        t->context = context;
        t->w = w;
        t->h = h;
    }
    // A textura já tem o tamanho e o formato certos (a Steam reaproveita as
    // texturas entre quadros): sobrescreve no lugar em vez de realocar.
    int storage_ok = gl.TexSubImage2D && tw == w && th == h
        && (internal == GL_RGBA ? tformat == GL_RGBA || tformat == GL_RGBA8
                                : tformat == GL_RGB || tformat == GL_RGB8);

    double started = now_ms();
    // Pela GPU, quando dá: a janela inteira, sem passar pela CPU.
    if (t && internal == GL_RGBA && depth == 32
        && gpu_copy(c, window, pixmap, w, h, (GLuint)texture, target, tw, th, tformat)) {
        stats.copies++;
        stats.gpu++;
        stats.ms += now_ms() - started;
        pthread_mutex_unlock(&lock);
        stats_tick();
        return;
    }
    xcb_shm_seg_t seg;
    void *map = ensure_shm(dpy, c, (size_t)w * h * 4, &seg);

    // Sobe para a textura ligada, sem estragar o estado de unpack da Steam.
    GLint row_length, skip_rows, skip_pixels, alignment, unpack_buffer = 0;
    gl.GetIntegerv(GL_UNPACK_ROW_LENGTH, &row_length);
    gl.GetIntegerv(GL_UNPACK_SKIP_ROWS, &skip_rows);
    gl.GetIntegerv(GL_UNPACK_SKIP_PIXELS, &skip_pixels);
    gl.GetIntegerv(GL_UNPACK_ALIGNMENT, &alignment);
    if (gl.BindBuffer) {
        gl.GetIntegerv(GL_PIXEL_UNPACK_BUFFER_BINDING, &unpack_buffer);
        if (unpack_buffer)
            gl.BindBuffer(GL_PIXEL_UNPACK_BUFFER, 0);
    }
    gl.PixelStorei(GL_UNPACK_ROW_LENGTH, 0);
    gl.PixelStorei(GL_UNPACK_SKIP_ROWS, 0);
    gl.PixelStorei(GL_UNPACK_SKIP_PIXELS, 0);
    gl.PixelStorei(GL_UNPACK_ALIGNMENT, 4);

    int via_shm = 0, failed = 0;
    for (int i = 0; i < nboxes; i++) {
        copy_box b = boxes[i];
        const void *pixels = NULL;
        xcb_get_image_reply_t *image = NULL;
        if (map) {
            xcb_shm_get_image_reply_t *r = X.shm_get_image_reply(c,
                X.shm_get_image(c, pixmap, b.x, b.y, b.w, b.h, ~0u, XCB_IMAGE_FORMAT_Z_PIXMAP, seg, 0), NULL);
            if (r)
                pixels = map;
            free(r);
        }
        via_shm = pixels != NULL;
        if (!pixels) {
            image = X.get_image_reply(c, X.get_image(c, XCB_IMAGE_FORMAT_Z_PIXMAP, pixmap, b.x, b.y, b.w, b.h, ~0u), NULL);
            pixels = image ? X.get_image_data(image) : NULL;
        }
        if (!pixels) {
            failed = 1;
            break;
        }

        // Depuração: a primeira cópia de cada janela, com o conteúdo médio.
        if (debug) {
            static Window seen[512];
            static size_t nseen;
            Window key = window ? window : pixmap;
            size_t k = 0;
            while (k < nseen && seen[k] != key)
                k++;
            if (k == nseen && nseen < 512) {
                seen[nseen++] = key;
                const uint8_t *b8 = pixels;
                double sum[4] = { 0 };
                size_t n = (size_t)b.w * b.h, step = n / 4096 + 1, cnt = 0;
                for (size_t p = 0; p < n; p += step, cnt++)
                    for (int ch = 0; ch < 4; ch++)
                        sum[ch] += b8[p * 4 + ch];
                GLint tex = 0;
                gl.GetIntegerv(target == GL_TEXTURE_2D ? GL_TEXTURE_BINDING_2D : 0x84F6, &tex);
                logf_("cópia: janela 0x%lx pixmap 0x%lx %dx%d prof %d %s %s textura %d | média B %.0f G %.0f R %.0f A %.0f",
                      window, pixmap, w, h, depth, f->format == GLX_TEXTURE_FORMAT_RGBA_EXT ? "RGBA" : "RGB",
                      target == GL_TEXTURE_2D ? "2D" : "RECT", tex,
                      sum[0] / cnt, sum[1] / cnt, sum[2] / cnt, sum[3] / cnt);
            }
        }

        int partial = b.w != w || b.h != h;
        if (partial || storage_ok)
            gl.TexSubImage2D(target, 0, b.x, b.y, b.w, b.h, GL_BGRA, GL_UNSIGNED_INT_8_8_8_8_REV, pixels);
        else
            gl.TexImage2D(target, 0, internal, w, h, 0, GL_BGRA, GL_UNSIGNED_INT_8_8_8_8_REV, pixels);
        free(image);
        stats.partial += partial;
        stats.realloc += !partial && !storage_ok;
        stats.bytes += (double)b.w * b.h * 4;
    }
    if (nboxes > 1)
        stats.multi++;

    gl.PixelStorei(GL_UNPACK_ROW_LENGTH, row_length);
    gl.PixelStorei(GL_UNPACK_SKIP_ROWS, skip_rows);
    gl.PixelStorei(GL_UNPACK_SKIP_PIXELS, skip_pixels);
    gl.PixelStorei(GL_UNPACK_ALIGNMENT, alignment);
    if (unpack_buffer)
        gl.BindBuffer(GL_PIXEL_UNPACK_BUFFER, unpack_buffer);
    if (failed) {
        // A textura pode ter ficado pela metade: copia tudo na próxima.
        if (t) {
            t->dirty = 1;
            t->texture = 0;
        }
        pthread_mutex_unlock(&lock);
        return;
    }
    stats.copies++;
    stats.ms += now_ms() - started;
    pthread_mutex_unlock(&lock);
    stats_tick();

    static int logged;
    if (!logged++)
        logf_("primeira cópia: %dx%d, profundidade %d, %s", w, h, depth, via_shm ? "MIT-SHM" : "socket");
}

static void shim_release_tex_image(Display *dpy, GLXDrawable draw, int buffer) {
    (void)dpy;
    (void)draw;
    (void)buffer;
}

static const char *shim_query_extensions(Display *dpy, int screen) {
    static query_ext_fn real;
    static char *cached;
    static const char *cached_from;
    if (!real)
        real = (query_ext_fn)driver_proc("glXQueryExtensionsString");
    const char *base = real ? real(dpy, screen) : "";
    if (!base)
        base = "";
    if (strstr(base, EXTENSION))
        return base;
    pthread_mutex_lock(&lock);
    if (cached_from != base) {
        char *s = malloc(strlen(base) + sizeof(EXTENSION) + 2);
        if (s) {
            sprintf(s, "%s%s%s ", base, *base && base[strlen(base) - 1] != ' ' ? " " : "", EXTENSION);
            // A string antiga pode estar em uso por outra thread: fica vazando.
            cached = s;
            cached_from = base;
            logf_("anunciando " EXTENSION);
        }
    }
    const char *result = cached ? cached : base;
    pthread_mutex_unlock(&lock);
    return result;
}

// --- Pontos de entrada --------------------------------------------------------

static void *shim_lookup(const char *name) {
    if (name && strcmp(name, "glDeleteTextures") == 0) {
        if (!real_delete_textures)
            real_delete_textures = (void (*)(GLsizei, const GLuint *))driver_proc("glDeleteTextures");
        return real_delete_textures ? (void *)shim_delete_textures : NULL;
    }
    if (!name || strncmp(name, "glX", 3) != 0)
        return NULL;
    static const struct { const char *name; void *fn; } table[] = {
        { "glXQueryExtensionsString", (void *)shim_query_extensions },
        { "glXChooseFBConfig", (void *)shim_choose },
        { "glXGetFBConfigAttrib", (void *)shim_fb_attrib },
        { "glXCreatePixmap", (void *)shim_create_pixmap },
        { "glXDestroyPixmap", (void *)shim_destroy_pixmap },
        { "glXDestroyGLXPixmap", (void *)shim_destroy_glx_pixmap },
        { "glXQueryDrawable", (void *)shim_query_drawable },
        { "glXBindTexImageEXT", (void *)shim_bind_tex_image },
        { "glXReleaseTexImageEXT", (void *)shim_release_tex_image },
    };
    for (size_t i = 0; i < sizeof table / sizeof *table; i++)
        if (strcmp(name, table[i].name) == 0)
            return table[i].fn;
    return NULL;
}

// O glad do steamwebhelper carrega o GLX por aqui.
EXPORT void *SDL_GL_GetProcAddress(const char *name) {
    if (active) {
        void *fn = shim_lookup(name);
        if (fn)
            return fn;
    }
    if (!real_sdl_proc)
        real_sdl_proc = (proc_fn)real_sym("SDL_GL_GetProcAddress");
    return real_sdl_proc ? real_sdl_proc(name) : NULL;
}

// Chamada direta (PLT) do steamwebhelper.
EXPORT GLXFBConfig *glXChooseFBConfig(Display *dpy, int screen, const int *attribs, int *count) {
    return shim_choose(dpy, screen, attribs, count);
}

// Chamada direta (PLT) do steamwebhelper: ao soltar o pixmap do XComposite,
// some também o GLXPixmap falso feito sobre ele, mesmo que a Steam não o
// destrua pelo GLX.
EXPORT int XFreePixmap(Display *dpy, Pixmap pixmap) {
    static int (*real)(Display *, Pixmap);
    if (!real)
        real = (int (*)(Display *, Pixmap))real_sym("XFreePixmap");
    if (active) {
        pthread_mutex_lock(&lock);
        for (size_t i = fake_count; i-- > 0;)
            if (fakes[i].pixmap == pixmap && fakes[i].dpy == dpy) {
                remove_fake(i);
                destroyed++;
            }
        for (size_t i = pixwin_count; i-- > 0;)
            if (pixwins[i].pixmap == pixmap && pixwins[i].dpy == dpy)
                pixwins[i] = pixwins[--pixwin_count];
        pthread_mutex_unlock(&lock);
    }
    return real ? real(dpy, pixmap) : 0;
}

// Chamada direta (PLT): anota de qual janela é cada pixmap do XComposite.
EXPORT Pixmap XCompositeNameWindowPixmap(Display *dpy, Window window) {
    static Pixmap (*real)(Display *, Window);
    if (!real)
        real = (Pixmap (*)(Display *, Window))real_sym("XCompositeNameWindowPixmap");
    Pixmap pixmap = real ? real(dpy, window) : None;
    if (active && pixmap) {
        pthread_mutex_lock(&lock);
        if (pixwin_count == PIXWIN_MAX)
            memmove(pixwins, pixwins + 1, --pixwin_count * sizeof *pixwins);
        pixwins[pixwin_count].dpy = dpy;
        pixwins[pixwin_count].pixmap = pixmap;
        pixwins[pixwin_count].window = window;
        pixwin_count++;
        pthread_mutex_unlock(&lock);
    }
    return pixmap;
}

// Chamada direta (PLT): se a Steam trocar o tratador de erros depois de nós,
// o nosso continua na frente (só para engolir os erros da nossa conexão).
EXPORT XErrorHandler XSetErrorHandler(XErrorHandler handler) {
    static XErrorHandler (*real)(XErrorHandler);
    if (!real)
        real = (XErrorHandler (*)(XErrorHandler))real_sym("XSetErrorHandler");
    if (!real)
        return NULL;
    if (!active || D.state <= 0 || handler == shim_error_handler)
        return real(handler);
    XErrorHandler previous = app_error_handler;
    app_error_handler = handler;
    return previous;
}

// --- Janela do modo desktop: compositor System --------------------------------

// No compositor GL da Steam, a janela do modo desktop (a interface normal,
// aberta por "Alterar para o modo desktop") sai toda preta, mesmo com as
// janelas de origem certas. A Big Picture é criada em tela cheia; a do desktop,
// redimensionável e sem tela cheia. Recusar essa janela OpenGL faz a Steam
// voltar ao compositor System só para ela ("Falling back to system composer"),
// como faria sem o shim. STEAM_TFP_SHIM_DESKTOP_GL=1 desliga isso.
#define SDL_WINDOW_FULLSCREEN_ 0x1ull
#define SDL_WINDOW_OPENGL_ 0x2ull
#define SDL_WINDOW_RESIZABLE_ 0x20ull

static int refuse_window(uint64_t flags) {
    if (!active || (flags & (SDL_WINDOW_OPENGL_ | SDL_WINDOW_RESIZABLE_ | SDL_WINDOW_FULLSCREEN_))
                       != (SDL_WINDOW_OPENGL_ | SDL_WINDOW_RESIZABLE_))
        return 0;
    const char *env = getenv("STEAM_TFP_SHIM_DESKTOP_GL");
    return !(env && *env == '1');
}

// Exportada para todo filho da Steam, que pode usar SDL3 (título, w, h, flags:
// o webhelper) ou SDL2 (título, x, y, w, h, flags: gldriverquery). Os seis
// argumentos inteiros vão sempre adiante; na convenção x86-64 os que sobram
// são ignorados pelo SDL3. Só o webhelper (SDL3) tem a janela examinada.
EXPORT void *SDL_CreateWindow(const char *title, uint64_t a, uint64_t b, uint64_t c,
                              uint64_t d, uint64_t e) {
    static void *(*real)(const char *, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t);
    if (!real)
        real = (void *(*)(const char *, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t))
            real_sym("SDL_CreateWindow");
    if (active && refuse_window(c)) {
        logf_("janela OpenGL do modo desktop %dx%d recusada: a Steam usa o compositor System nela",
              (int)a, (int)b);
        return NULL;
    }
    return real ? real(title, a, b, c, d, e) : NULL;
}

EXPORT void *SDL_CreateWindowWithProperties(uint32_t props) {
    static void *(*real)(uint32_t);
    if (!real)
        real = (void *(*)(uint32_t))real_sym("SDL_CreateWindowWithProperties");
    if (active) {
        int64_t (*get_number)(uint32_t, const char *, int64_t) =
            (int64_t (*)(uint32_t, const char *, int64_t))dlsym(RTLD_DEFAULT, "SDL_GetNumberProperty");
        if (get_number && refuse_window((uint64_t)get_number(props, "SDL.window.create.flags", 0))) {
            logf_("janela OpenGL do modo desktop %lldx%lld recusada: a Steam usa o compositor System nela",
                  (long long)get_number(props, "SDL.window.create.width", 0),
                  (long long)get_number(props, "SDL.window.create.height", 0));
            return NULL;
        }
    }
    return real ? real(props) : NULL;
}
