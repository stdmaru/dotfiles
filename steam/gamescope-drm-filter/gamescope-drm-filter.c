// gamescope-drm-filter: esconde do gamescope (backend DRM) formatos e
// modificadores de scanout que a NVIDIA anuncia mas mostra com defeito.
//
// Carregado com LD_PRELOAD só no gamescope. Filtra o que o gamescope lê da
// tela: a lista de formatos de cada plano (drmModeGetPlane) e o blob
// IN_FORMATS (drmModeGetPropertyBlob), que diz quais modificadores servem para
// cada formato. Sem as variáveis abaixo não muda nada.
//
//   GAMESCOPE_DRM_FORMATS=XR24,AR24     só esses formatos (fourcc)
//   GAMESCOPE_DRM_MODIFIERS=0x0,0x300000000606014
//                                       só esses modificadores (0x0 = LINEAR)
//   GAMESCOPE_DRM_CONNECTOR=HDMI-A-1    conector das propriedades abaixo
//   GAMESCOPE_DRM_CONNECTOR_PROPS=NV_CONNECTOR_OUTPUT_BPC=2,NV_CONNECTOR_COLOR_FORMAT=1
//                                       propriedades (nome=valor) postas em
//                                       todo commit atômico que pode trocar o
//                                       modo; na NVIDIA OUTPUT_BPC 2 = 8 bits,
//                                       COLOR_FORMAT 1 = RGB, 2 = YCbCr422
//   GAMESCOPE_DRM_DISABLE_OTHERS=1      no primeiro commit que troca o modo,
//                                       desliga os outros conectores ligados
//                                       (CRTCs e planos deles), que de outro
//                                       modo ficam mostrando o último quadro
//                                       do compositor anterior
//   GAMESCOPE_DRM_FILTER_DEBUG=1        conta o que foi filtrado em stderr

#define _GNU_SOURCE
#include <dlfcn.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <xf86drm.h>
#include <xf86drmMode.h>
#include <drm_fourcc.h>

static uint32_t formats[64];
static int nformats = -1;   // -1 = sem filtro
static uint64_t modifiers[64];
static int nmodifiers = -1;
static int debug;

static void init(void) {
    static int done;
    if (done)
        return;
    done = 1;
    debug = getenv("GAMESCOPE_DRM_FILTER_DEBUG") != NULL;
    const char *f = getenv("GAMESCOPE_DRM_FORMATS");
    if (f && *f) {
        nformats = 0;
        char *s = strdup(f), *save = NULL;
        for (char *t = strtok_r(s, ", ", &save); t && nformats < 64; t = strtok_r(NULL, ", ", &save))
            if (strlen(t) == 4)
                formats[nformats++] = fourcc_code(t[0], t[1], t[2], t[3]);
        free(s);
    }
    const char *m = getenv("GAMESCOPE_DRM_MODIFIERS");
    if (m && *m) {
        nmodifiers = 0;
        char *s = strdup(m), *save = NULL;
        for (char *t = strtok_r(s, ", ", &save); t && nmodifiers < 64; t = strtok_r(NULL, ", ", &save))
            modifiers[nmodifiers++] = strtoull(t, NULL, 0);
        free(s);
    }
    if (debug)
        fprintf(stderr, "gamescope-drm-filter: %d formatos, %d modificadores permitidos\n", nformats, nmodifiers);
}

static int format_ok(uint32_t fmt) {
    if (nformats < 0)
        return 1;
    for (int i = 0; i < nformats; i++)
        if (formats[i] == fmt)
            return 1;
    return 0;
}

static int modifier_ok(uint64_t mod) {
    if (nmodifiers < 0)
        return 1;
    for (int i = 0; i < nmodifiers; i++)
        if (modifiers[i] == mod)
            return 1;
    return 0;
}

drmModePlanePtr drmModeGetPlane(int fd, uint32_t plane_id) {
    static drmModePlanePtr (*real)(int, uint32_t);
    if (!real)
        real = (drmModePlanePtr (*)(int, uint32_t))dlsym(RTLD_NEXT, "drmModeGetPlane");
    init();
    drmModePlanePtr p = real(fd, plane_id);
    if (p && nformats >= 0) {
        uint32_t n = 0;
        for (uint32_t i = 0; i < p->count_formats; i++)
            if (format_ok(p->formats[i]))
                p->formats[n++] = p->formats[i];
        if (debug)
            fprintf(stderr, "gamescope-drm-filter: plano %u: %u -> %u formatos\n", plane_id, p->count_formats, n);
        p->count_formats = n;
    }
    return p;
}

drmModePropertyBlobPtr drmModeGetPropertyBlob(int fd, uint32_t blob_id) {
    static drmModePropertyBlobPtr (*real)(int, uint32_t);
    if (!real)
        real = (drmModePropertyBlobPtr (*)(int, uint32_t))dlsym(RTLD_NEXT, "drmModeGetPropertyBlob");
    init();
    drmModePropertyBlobPtr b = real(fd, blob_id);
    if (!b || !b->data || (nformats < 0 && nmodifiers < 0) || b->length < sizeof(struct drm_format_modifier_blob))
        return b;
    struct drm_format_modifier_blob *h = b->data;
    // Só blobs IN_FORMATS (versão 1, tabelas dentro do blob).
    if (h->version != FORMAT_BLOB_CURRENT
        || h->formats_offset + (uint64_t)h->count_formats * 4 > b->length
        || h->modifiers_offset + (uint64_t)h->count_modifiers * sizeof(struct drm_format_modifier) > b->length)
        return b;
    uint32_t *fmts = (uint32_t *)((char *)h + h->formats_offset);
    struct drm_format_modifier *mods = (struct drm_format_modifier *)((char *)h + h->modifiers_offset);
    int cleared = 0;
    for (uint32_t i = 0; i < h->count_modifiers; i++) {
        if (!modifier_ok(mods[i].modifier)) {
            if (mods[i].formats)
                cleared++;
            mods[i].formats = 0;
            continue;
        }
        for (int bit = 0; bit < 64; bit++) {
            uint32_t idx = mods[i].offset + bit;
            if ((mods[i].formats & (1ull << bit)) && (idx >= h->count_formats || !format_ok(fmts[idx]))) {
                mods[i].formats &= ~(1ull << bit);
                cleared++;
            }
        }
    }
    if (debug)
        fprintf(stderr, "gamescope-drm-filter: blob IN_FORMATS %u: %d combinações removidas\n", blob_id, cleared);
    return b;
}

// ---- propriedades forçadas no conector ----

static struct { uint32_t id; uint64_t value; } conn_props[16];
static int nconn_props = -1;   // -1 = ainda não procurado
static uint32_t conn_id;

static uint32_t prop_id(int fd, uint32_t obj, uint32_t type, const char *name) {
    uint32_t id = 0;
    drmModeObjectPropertiesPtr props = drmModeObjectGetProperties(fd, obj, type);
    for (uint32_t i = 0; props && i < props->count_props && !id; i++) {
        drmModePropertyPtr pr = drmModeGetProperty(fd, props->props[i]);
        if (pr && !strcmp(pr->name, name))
            id = pr->prop_id;
        drmModeFreeProperty(pr);
    }
    drmModeFreeObjectProperties(props);
    return id;
}

// Conectores e CRTCs do compositor anterior que não são o nosso.
static struct { uint32_t obj, prop; uint64_t value; } off[64];
static int noff = -1;

static void others_init(int fd) {
    if (noff >= 0)
        return;
    noff = 0;
    const char *e = getenv("GAMESCOPE_DRM_DISABLE_OTHERS");
    const char *name = getenv("GAMESCOPE_DRM_CONNECTOR");
    if (!e || *e != '1' || !name)
        return;
    drmModeResPtr res = drmModeGetResources(fd);
    if (!res)
        return;
    uint32_t crtcs[16];
    int ncrtcs = 0;
    for (int i = 0; i < res->count_connectors; i++) {
        drmModeConnectorPtr c = drmModeGetConnector(fd, res->connectors[i]);
        if (!c)
            continue;
        char buf[64];
        const char *type = drmModeGetConnectorTypeName(c->connector_type);
        snprintf(buf, sizeof buf, "%s-%u", type ? type : "?", c->connector_type_id);
        drmModeEncoderPtr enc = c->encoder_id ? drmModeGetEncoder(fd, c->encoder_id) : NULL;
        uint32_t crtc = enc ? enc->crtc_id : 0;
        drmModeFreeEncoder(enc);
        if (crtc && strcmp(buf, name) && noff < 60) {
            off[noff++] = (typeof(off[0])){ c->connector_id, prop_id(fd, c->connector_id, DRM_MODE_OBJECT_CONNECTOR, "CRTC_ID"), 0 };
            off[noff++] = (typeof(off[0])){ crtc, prop_id(fd, crtc, DRM_MODE_OBJECT_CRTC, "ACTIVE"), 0 };
            off[noff++] = (typeof(off[0])){ crtc, prop_id(fd, crtc, DRM_MODE_OBJECT_CRTC, "MODE_ID"), 0 };
            if (ncrtcs < 16)
                crtcs[ncrtcs++] = crtc;
            fprintf(stderr, "gamescope-drm-filter: desligando %s (CRTC %u)\n", buf, crtc);
        }
        drmModeFreeConnector(c);
    }
    drmModeFreeResources(res);
    drmModePlaneResPtr pres = drmModeGetPlaneResources(fd);
    for (uint32_t i = 0; pres && i < pres->count_planes; i++) {
        static drmModePlanePtr (*real)(int, uint32_t);
        if (!real)
            real = (drmModePlanePtr (*)(int, uint32_t))dlsym(RTLD_NEXT, "drmModeGetPlane");
        drmModePlanePtr pl = real(fd, pres->planes[i]);
        if (!pl)
            continue;
        for (int k = 0; k < ncrtcs; k++)
            if (pl->crtc_id == crtcs[k] && noff < 62) {
                off[noff++] = (typeof(off[0])){ pl->plane_id, prop_id(fd, pl->plane_id, DRM_MODE_OBJECT_PLANE, "FB_ID"), 0 };
                off[noff++] = (typeof(off[0])){ pl->plane_id, prop_id(fd, pl->plane_id, DRM_MODE_OBJECT_PLANE, "CRTC_ID"), 0 };
            }
        drmModeFreePlane(pl);
    }
    drmModeFreePlaneResources(pres);
}

static void conn_init(int fd) {
    if (nconn_props >= 0)
        return;
    nconn_props = 0;
    const char *name = getenv("GAMESCOPE_DRM_CONNECTOR");
    const char *list = getenv("GAMESCOPE_DRM_CONNECTOR_PROPS");
    if (!name || !*name || !list || !*list)
        return;
    drmModeResPtr res = drmModeGetResources(fd);
    if (!res)
        return;
    for (int i = 0; i < res->count_connectors && !conn_id; i++) {
        drmModeConnectorPtr c = drmModeGetConnector(fd, res->connectors[i]);
        if (!c)
            continue;
        char buf[64];
        const char *type = drmModeGetConnectorTypeName(c->connector_type);
        snprintf(buf, sizeof buf, "%s-%u", type ? type : "?", c->connector_type_id);
        if (!strcmp(buf, name))
            conn_id = c->connector_id;
        drmModeFreeConnector(c);
    }
    drmModeFreeResources(res);
    if (!conn_id) {
        fprintf(stderr, "gamescope-drm-filter: conector %s não encontrado\n", name);
        return;
    }
    drmModeObjectPropertiesPtr props = drmModeObjectGetProperties(fd, conn_id, DRM_MODE_OBJECT_CONNECTOR);
    if (!props)
        return;
    char *s = strdup(list), *save = NULL;
    for (char *t = strtok_r(s, ", ", &save); t && nconn_props < 16; t = strtok_r(NULL, ", ", &save)) {
        char *eq = strchr(t, '=');
        if (!eq)
            continue;
        *eq = 0;
        int found = 0;
        for (uint32_t i = 0; i < props->count_props && !found; i++) {
            drmModePropertyPtr pr = drmModeGetProperty(fd, props->props[i]);
            if (pr && !strcmp(pr->name, t)) {
                conn_props[nconn_props].id = pr->prop_id;
                conn_props[nconn_props].value = strtoull(eq + 1, NULL, 0);
                nconn_props++;
                found = 1;
            }
            drmModeFreeProperty(pr);
        }
        fprintf(stderr, "gamescope-drm-filter: %s %s=%s no conector %u\n",
                found ? "forçando" : "propriedade não existe:", t, eq + 1, conn_id);
    }
    free(s);
    drmModeFreeObjectProperties(props);
}

int drmModeAtomicCommit(int fd, drmModeAtomicReqPtr req, uint32_t flags, void *user_data) {
    static int (*real)(int, drmModeAtomicReqPtr, uint32_t, void *);
    if (!real)
        real = (int (*)(int, drmModeAtomicReqPtr, uint32_t, void *))dlsym(RTLD_NEXT, "drmModeAtomicCommit");
    init();
    conn_init(fd);
    others_init(fd);
    static int others_done;
    if ((nconn_props > 0 || (noff > 0 && !others_done)) && (flags & DRM_MODE_ATOMIC_ALLOW_MODESET)) {
        int cursor = drmModeAtomicGetCursor(req);
        for (int i = 0; i < nconn_props; i++)
            drmModeAtomicAddProperty(req, conn_id, conn_props[i].id, conn_props[i].value);
        if (!others_done)
            for (int i = 0; i < noff; i++)
                if (off[i].prop)
                    drmModeAtomicAddProperty(req, off[i].obj, off[i].prop, off[i].value);
        int r = real(fd, req, flags, user_data);
        static int shown;
        if (r || (debug && shown++ < 5))
            fprintf(stderr, "gamescope-drm-filter: commit com propriedades forçadas%s: %d\n",
                    (flags & DRM_MODE_ATOMIC_TEST_ONLY) ? " (teste)" : "", r);
        if (r == 0) {
            if (!(flags & DRM_MODE_ATOMIC_TEST_ONLY))
                others_done = 1;
            return 0;
        }
        drmModeAtomicSetCursor(req, cursor);
    }
    return real(fd, req, flags, user_data);
}
