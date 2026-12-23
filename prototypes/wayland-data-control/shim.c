#define _GNU_SOURCE
#include "shim.h"

#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <time.h>

#include <wayland-client.h>

#include "ext-data-control-v1-client-protocol.h"
#include "wlr-data-control-unstable-v1-client-protocol.h"

#define MAX_SEATS 8
#define MAX_OFFERS 64
#define MAX_SOURCES 32
#define MAX_EVENTS 256
#define MAX_MIME 256
#define MAX_ERROR 512

struct proch_shim;

struct device_ctx {
    struct proch_shim *shim;
    int32_t seat;
};

struct proch_seat {
    uint32_t global_name;
    uint32_t version;
    struct wl_seat *seat;
    void *device;
    int32_t device_ext;
    int32_t device_dead;
    char name[64];
    struct device_ctx ctx;
};

struct proch_offer {
    int32_t in_use;
    int32_t dead;
    int32_t is_ext;
    int32_t seat;
    uint64_t id;
    void *proxy;
    struct proch_shim *shim;
};

struct proch_source {
    int32_t in_use;
    int32_t active;
    int32_t is_ext;
    int32_t seat;
    int32_t kind;
    int32_t used;
    uint64_t id;
    void *proxy;
    struct proch_shim *shim;
};

struct proch_event {
    int32_t type;
    int32_t seat;
    int32_t kind;
    int32_t fd;
    int32_t code;
    uint64_t offer;
    uint64_t source;
    char mime[MAX_MIME];
};

struct proch_shim {
    struct wl_display *display;
    struct wl_registry *registry;

    uint32_t ext_name;
    uint32_t ext_version;
    uint32_t wlr_name;
    uint32_t wlr_version;
    int32_t have_ext;
    int32_t have_wlr;
    int32_t chosen;
    int32_t wlr_bound_version;
    void *manager;

    struct proch_seat seats[MAX_SEATS];
    int32_t seat_count;

    uint64_t current_offer[MAX_SEATS][2];

    struct proch_offer offers[MAX_OFFERS];
    struct proch_source sources[MAX_SOURCES];
    uint64_t next_offer_id;
    uint64_t next_source_id;

    struct proch_event events[MAX_EVENTS];
    int32_t ev_head;
    int32_t ev_tail;
    int32_t ev_count;
    struct proch_event current;

    char error[MAX_ERROR];
};

static char g_error[MAX_ERROR] = "no shim";

static void set_error(struct proch_shim *s, const char *fmt, ...) {
    char buf[MAX_ERROR];
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(buf, sizeof(buf), fmt, ap);
    va_end(ap);
    if (s) {
        snprintf(s->error, sizeof(s->error), "%s", buf);
    }
    snprintf(g_error, sizeof(g_error), "%s", buf);
}

static int copy_cstr(char *dst, size_t cap, const char *src) {
    if (!src || cap == 0) return -1;
    size_t n = strlen(src);
    if (n >= cap) return -1;
    memcpy(dst, src, n + 1);
    return 0;
}

static int copy_bytes_cstr(char *dst, size_t cap, const uint8_t *src, size_t len) {
    if (!src || len >= cap) return -1;
    for (size_t i = 0; i < len; i++) {
        if (src[i] == 0) return -1;
    }
    memcpy(dst, src, len);
    dst[len] = 0;
    return 0;
}

static struct proch_event *push_event(struct proch_shim *s) {
    if (s->ev_count >= MAX_EVENTS) {
        set_error(s, "event queue full");
        return NULL;
    }
    struct proch_event *ev = &s->events[s->ev_tail];
    memset(ev, 0, sizeof(*ev));
    ev->fd = -1;
    s->ev_tail = (s->ev_tail + 1) % MAX_EVENTS;
    s->ev_count++;
    return ev;
}

static void push_simple(struct proch_shim *s, int type, int seat, int kind, uint64_t offer, uint64_t source, int fd, int code, const char *mime) {
    struct proch_event *ev = push_event(s);
    if (!ev) {
        if (fd >= 0) close(fd);
        return;
    }
    ev->type = type;
    ev->seat = seat;
    ev->kind = kind;
    ev->offer = offer;
    ev->source = source;
    ev->fd = fd;
    ev->code = code;
    if (mime) copy_cstr(ev->mime, sizeof(ev->mime), mime);
}

static struct proch_offer *find_offer_id(struct proch_shim *s, uint64_t id) {
    if (id == 0) return NULL;
    for (int i = 0; i < MAX_OFFERS; i++) {
        if (s->offers[i].in_use && s->offers[i].id == id) return &s->offers[i];
    }
    return NULL;
}

static struct proch_offer *find_offer_proxy(struct proch_shim *s, void *proxy) {
    if (!proxy) return NULL;
    for (int i = 0; i < MAX_OFFERS; i++) {
        if (s->offers[i].in_use && s->offers[i].proxy == proxy) return &s->offers[i];
    }
    return NULL;
}

static struct proch_source *find_source_id(struct proch_shim *s, uint64_t id) {
    if (id == 0) return NULL;
    for (int i = 0; i < MAX_SOURCES; i++) {
        if (s->sources[i].in_use && s->sources[i].id == id) return &s->sources[i];
    }
    return NULL;
}

static int flush_fully(struct wl_display *display) {
    for (int tries = 0; tries < 1000; tries++) {
        if (wl_display_flush(display) == 0) return 0;
        if (errno == EAGAIN || errno == EWOULDBLOCK) {
            struct pollfd pfd = { .fd = wl_display_get_fd(display), .events = POLLOUT };
            int pr = poll(&pfd, 1, 20);
            if (pr > 0) continue;
            if (pr < 0 && errno == EINTR) continue;
            if (pr == 0) continue;
            return -1;
        }
        if (errno == EINTR) continue;
        return -1;
    }
    errno = EAGAIN;
    return -1;
}

/* ---- protocol listeners ---- */

static void on_offer_mime(void *data, void *proxy, const char *mime) {
    (void)proxy;
    struct proch_offer *o = data;
    if (!o || !o->shim) return;
    push_simple(o->shim, PROCH_EV_MIME, o->seat, 0, o->id, 0, -1, 0, mime ? mime : "");
}

static const struct ext_data_control_offer_v1_listener ext_offer_listener = {
    .offer = (void (*)(void *, struct ext_data_control_offer_v1 *, const char *))on_offer_mime,
};

static const struct zwlr_data_control_offer_v1_listener wlr_offer_listener = {
    .offer = (void (*)(void *, struct zwlr_data_control_offer_v1 *, const char *))on_offer_mime,
};

static int32_t seat_index_of(struct device_ctx *ctx) {
    return ctx ? ctx->seat : -1;
}

static void register_offer(struct proch_shim *s, struct device_ctx *ctx, void *proxy, int is_ext) {
    if (!s || !ctx || !proxy) return;
    int slot = -1;
    for (int i = 0; i < MAX_OFFERS; i++) {
        if (!s->offers[i].in_use) { slot = i; break; }
    }
    if (slot < 0) {
        set_error(s, "offer table full");
        return;
    }
    struct proch_offer *o = &s->offers[slot];
    memset(o, 0, sizeof(*o));
    o->in_use = 1;
    o->is_ext = is_ext;
    o->seat = seat_index_of(ctx);
    o->id = ++s->next_offer_id;
    o->proxy = proxy;
    o->shim = s;
    if (is_ext) {
        ext_data_control_offer_v1_add_listener((struct ext_data_control_offer_v1 *)proxy, &ext_offer_listener, o);
    } else {
        zwlr_data_control_offer_v1_add_listener((struct zwlr_data_control_offer_v1 *)proxy, &wlr_offer_listener, o);
    }
    push_simple(s, PROCH_EV_OFFER, o->seat, 0, o->id, 0, -1, 0, NULL);
}

static void on_selection(struct device_ctx *ctx, void *offer_proxy, int kind) {
    if (!ctx || !ctx->shim) return;
    struct proch_shim *s = ctx->shim;
    int seat = ctx->seat;
    uint64_t new_id = 0;
    struct proch_offer *no = offer_proxy ? find_offer_proxy(s, offer_proxy) : NULL;
    if (offer_proxy && !no) {
        set_error(s, "selection offer proxy was not announced by data_offer");
    }
    if (no) new_id = no->id;
    uint64_t old_id = s->current_offer[seat][kind];
    if (old_id != 0) {
        struct proch_offer *old = find_offer_id(s, old_id);
        if (old) old->dead = 1;
    }
    s->current_offer[seat][kind] = new_id;
    push_simple(s, PROCH_EV_SELECTION, seat, kind, new_id, 0, -1, 0, NULL);
}

static void on_device_finished(struct device_ctx *ctx) {
    if (!ctx || !ctx->shim) return;
    ctx->shim->seats[ctx->seat].device_dead = 1;
    push_simple(ctx->shim, PROCH_EV_FINISHED, ctx->seat, 0, 0, 0, -1, 0, NULL);
}

static void ext_device_data_offer(void *data, struct ext_data_control_device_v1 *dev, struct ext_data_control_offer_v1 *id) {
    (void)dev;
    register_offer(((struct device_ctx *)data)->shim, data, id, 1);
}
static void ext_device_selection(void *data, struct ext_data_control_device_v1 *dev, struct ext_data_control_offer_v1 *id) {
    (void)dev;
    on_selection(data, id, PROCH_KIND_REGULAR);
}
static void ext_device_finished(void *data, struct ext_data_control_device_v1 *dev) {
    (void)dev;
    on_device_finished(data);
}
static void ext_device_primary(void *data, struct ext_data_control_device_v1 *dev, struct ext_data_control_offer_v1 *id) {
    (void)dev;
    on_selection(data, id, PROCH_KIND_PRIMARY);
}

static const struct ext_data_control_device_v1_listener ext_device_listener = {
    .data_offer = ext_device_data_offer,
    .selection = ext_device_selection,
    .finished = ext_device_finished,
    .primary_selection = ext_device_primary,
};

static void wlr_device_data_offer(void *data, struct zwlr_data_control_device_v1 *dev, struct zwlr_data_control_offer_v1 *id) {
    (void)dev;
    register_offer(((struct device_ctx *)data)->shim, data, id, 0);
}
static void wlr_device_selection(void *data, struct zwlr_data_control_device_v1 *dev, struct zwlr_data_control_offer_v1 *id) {
    (void)dev;
    on_selection(data, id, PROCH_KIND_REGULAR);
}
static void wlr_device_finished(void *data, struct zwlr_data_control_device_v1 *dev) {
    (void)dev;
    on_device_finished(data);
}
static void wlr_device_primary(void *data, struct zwlr_data_control_device_v1 *dev, struct zwlr_data_control_offer_v1 *id) {
    (void)dev;
    on_selection(data, id, PROCH_KIND_PRIMARY);
}

static const struct zwlr_data_control_device_v1_listener wlr_device_listener = {
    .data_offer = wlr_device_data_offer,
    .selection = wlr_device_selection,
    .finished = wlr_device_finished,
    .primary_selection = wlr_device_primary,
};

static void on_source_send(void *data, void *proxy, const char *mime, int32_t fd) {
    (void)proxy;
    struct proch_source *src = data;
    if (!src || !src->shim) {
        if (fd >= 0) close(fd);
        return;
    }
    push_simple(src->shim, PROCH_EV_SOURCE_SEND, src->seat, src->kind, 0, src->id, fd, 0, mime ? mime : "");
}

static void on_source_cancelled(void *data, void *proxy) {
    struct proch_source *src = data;
    if (!src || !src->shim) return;
    if (src->active) {
        src->active = 0;
        if (src->is_ext) {
            ext_data_control_source_v1_destroy((struct ext_data_control_source_v1 *)proxy);
        } else {
            zwlr_data_control_source_v1_destroy((struct zwlr_data_control_source_v1 *)proxy);
        }
        src->proxy = NULL;
    }
    push_simple(src->shim, PROCH_EV_SOURCE_CANCELLED, src->seat, src->kind, 0, src->id, -1, 0, NULL);
}

static const struct ext_data_control_source_v1_listener ext_source_listener = {
    .send = (void (*)(void *, struct ext_data_control_source_v1 *, const char *, int32_t))on_source_send,
    .cancelled = (void (*)(void *, struct ext_data_control_source_v1 *))on_source_cancelled,
};

static const struct zwlr_data_control_source_v1_listener wlr_source_listener = {
    .send = (void (*)(void *, struct zwlr_data_control_source_v1 *, const char *, int32_t))on_source_send,
    .cancelled = (void (*)(void *, struct zwlr_data_control_source_v1 *))on_source_cancelled,
};

static void seat_capabilities(void *data, struct wl_seat *seat, uint32_t caps) {
    (void)data; (void)seat; (void)caps;
}

static void seat_name(void *data, struct wl_seat *seat, const char *name) {
    (void)seat;
    struct proch_seat *s = data;
    if (s) copy_cstr(s->name, sizeof(s->name), name ? name : "");
}

static const struct wl_seat_listener seat_listener = {
    .capabilities = seat_capabilities,
    .name = seat_name,
};

static void registry_global(void *data, struct wl_registry *registry, uint32_t name, const char *iface, uint32_t version) {
    struct proch_shim *s = data;
    if (strcmp(iface, wl_seat_interface.name) == 0) {
        if (s->seat_count >= MAX_SEATS) {
            set_error(s, "too many wl_seat globals");
            return;
        }
        struct proch_seat *st = &s->seats[s->seat_count];
        memset(st, 0, sizeof(*st));
        st->global_name = name;
        st->version = version < 2u ? version : 2u;
        st->ctx.shim = s;
        st->ctx.seat = s->seat_count;
        st->seat = wl_registry_bind(registry, name, &wl_seat_interface, st->version);
        if (st->seat) wl_seat_add_listener(st->seat, &seat_listener, st);
        s->seat_count++;
    } else if (strcmp(iface, "ext_data_control_manager_v1") == 0) {
        if (!s->have_ext) {
            s->have_ext = 1;
            s->ext_name = name;
            s->ext_version = version;
        }
    } else if (strcmp(iface, "zwlr_data_control_manager_v1") == 0) {
        if (!s->have_wlr) {
            s->have_wlr = 1;
            s->wlr_name = name;
            s->wlr_version = version;
        }
    }
}

static void registry_global_remove(void *data, struct wl_registry *registry, uint32_t name) {
    (void)registry;
    struct proch_shim *s = data;
    for (int i = 0; i < s->seat_count; i++) {
        struct proch_seat *st = &s->seats[i];
        if (st->global_name != name) continue;
        if (st->device && !st->device_dead) {
            st->device_dead = 1;
            if (st->device_ext) {
                ext_data_control_device_v1_destroy((struct ext_data_control_device_v1 *)st->device);
            } else {
                zwlr_data_control_device_v1_destroy((struct zwlr_data_control_device_v1 *)st->device);
            }
            st->device = NULL;
            push_simple(s, PROCH_EV_FINISHED, i, 0, 0, 0, -1, 0, NULL);
        }
    }
}

static const struct wl_registry_listener registry_listener = {
    .global = registry_global,
    .global_remove = registry_global_remove,
};

/* ---- public FFI ---- */

uint64_t proch_shim_connect(int32_t prefer) {
    if (prefer < PROCH_PREFER_AUTO || prefer > PROCH_PREFER_WLR) {
        snprintf(g_error, sizeof(g_error), "bad protocol preference %d", prefer);
        return 0;
    }
    signal(SIGPIPE, SIG_IGN);

    struct proch_shim *s = calloc(1, sizeof(*s));
    if (!s) {
        snprintf(g_error, sizeof(g_error), "out of memory");
        return 0;
    }
    s->current.fd = -1;

    s->display = wl_display_connect(NULL);
    if (!s->display) {
        set_error(s, "wl_display_connect failed");
        goto fail;
    }
    s->registry = wl_display_get_registry(s->display);
    if (!s->registry) {
        set_error(s, "wl_display_get_registry failed");
        goto fail;
    }
    wl_registry_add_listener(s->registry, &registry_listener, s);
    if (wl_display_roundtrip(s->display) < 0) {
        set_error(s, "first wl_display_roundtrip failed");
        goto fail;
    }

    if (prefer == PROCH_PREFER_EXT) {
        if (!s->have_ext) { set_error(s, "ext_data_control_manager_v1 not advertised"); goto fail; }
        s->chosen = PROCH_PROTO_EXT;
    } else if (prefer == PROCH_PREFER_WLR) {
        if (!s->have_wlr) { set_error(s, "zwlr_data_control_manager_v1 not advertised"); goto fail; }
        s->chosen = PROCH_PROTO_WLR;
    } else if (s->have_ext) {
        s->chosen = PROCH_PROTO_EXT;
    } else if (s->have_wlr) {
        s->chosen = PROCH_PROTO_WLR;
    } else {
        set_error(s, "no data-control manager advertised (need ext_data_control_manager_v1 or zwlr_data_control_manager_v1)");
        goto fail;
    }

    if (s->chosen == PROCH_PROTO_EXT) {
        s->manager = wl_registry_bind(s->registry, s->ext_name, &ext_data_control_manager_v1_interface, 1);
        if (!s->manager) { set_error(s, "binding ext_data_control_manager_v1 failed"); goto fail; }
    } else {
        s->wlr_bound_version = s->wlr_version < 2u ? (int32_t)s->wlr_version : 2;
        s->manager = wl_registry_bind(s->registry, s->wlr_name, &zwlr_data_control_manager_v1_interface, (uint32_t)s->wlr_bound_version);
        if (!s->manager) { set_error(s, "binding zwlr_data_control_manager_v1 failed"); goto fail; }
    }

    for (int i = 0; i < s->seat_count; i++) {
        struct proch_seat *st = &s->seats[i];
        if (!st->seat) continue;
        if (s->chosen == PROCH_PROTO_EXT) {
            st->device = ext_data_control_manager_v1_get_data_device((struct ext_data_control_manager_v1 *)s->manager, st->seat);
            st->device_ext = 1;
            if (st->device) ext_data_control_device_v1_add_listener((struct ext_data_control_device_v1 *)st->device, &ext_device_listener, &st->ctx);
        } else {
            st->device = zwlr_data_control_manager_v1_get_data_device((struct zwlr_data_control_manager_v1 *)s->manager, st->seat);
            st->device_ext = 0;
            if (st->device) zwlr_data_control_device_v1_add_listener((struct zwlr_data_control_device_v1 *)st->device, &wlr_device_listener, &st->ctx);
        }
        if (!st->device) {
            set_error(s, "get_data_device failed for seat %d", i);
            goto fail;
        }
    }

    if (wl_display_roundtrip(s->display) < 0) {
        set_error(s, "initial selection roundtrip failed");
        goto fail;
    }

    return (uint64_t)(uintptr_t)s;

fail:
    if (s->display) wl_display_disconnect(s->display);
    free(s);
    return 0;
}

void proch_shim_destroy(uint64_t handle) {
    struct proch_shim *s = (struct proch_shim *)(uintptr_t)handle;
    if (!s) return;
    for (int i = 0; i < MAX_EVENTS; i++) {
        if (s->events[i].fd >= 0) {
            close(s->events[i].fd);
            s->events[i].fd = -1;
        }
    }
    if (s->current.fd >= 0) close(s->current.fd);
    if (s->display) wl_display_disconnect(s->display);
    free(s);
}

int32_t proch_shim_protocol(uint64_t handle) {
    struct proch_shim *s = (struct proch_shim *)(uintptr_t)handle;
    return s ? s->chosen : 0;
}

int32_t proch_shim_seat_count(uint64_t handle) {
    struct proch_shim *s = (struct proch_shim *)(uintptr_t)handle;
    return s ? s->seat_count : 0;
}

int32_t proch_shim_seat_name(uint64_t handle, int32_t seat, uint8_t *out, size_t cap) {
    struct proch_shim *s = (struct proch_shim *)(uintptr_t)handle;
    if (!s || seat < 0 || seat >= s->seat_count || !out || cap == 0) return -1;
    size_t n = strlen(s->seats[seat].name);
    if (n > cap) n = cap;
    memcpy(out, s->seats[seat].name, n);
    return (int32_t)n;
}

int32_t proch_shim_error(uint64_t handle, uint8_t *out, size_t cap) {
    if (!out || cap == 0) return -1;
    struct proch_shim *s = (struct proch_shim *)(uintptr_t)handle;
    const char *msg = s ? s->error : g_error;
    size_t n = strlen(msg);
    if (n > cap) n = cap;
    memcpy(out, msg, n);
    return (int32_t)n;
}

int32_t proch_shim_wait(uint64_t handle, int32_t timeout_ms) {
    struct proch_shim *s = (struct proch_shim *)(uintptr_t)handle;
    if (!s || !s->display) return -1;
    struct wl_display *d = s->display;

    while (wl_display_prepare_read(d) != 0) {
        if (wl_display_dispatch_pending(d) < 0) {
            set_error(s, "wl_display_dispatch_pending failed");
            return -1;
        }
    }
    if (wl_display_flush(d) < 0 && errno != EAGAIN && errno != EWOULDBLOCK) {
        wl_display_cancel_read(d);
        set_error(s, "wl_display_flush failed: %s", strerror(errno));
        return -1;
    }

    struct pollfd pfd = { .fd = wl_display_get_fd(d), .events = POLLIN };
    int pr = poll(&pfd, 1, timeout_ms);
    if (pr < 0) {
        int e = errno;
        wl_display_cancel_read(d);
        if (e == EINTR) return 0;
        set_error(s, "poll failed: %s", strerror(e));
        return -1;
    }
    if (pr > 0 && (pfd.revents & POLLIN)) {
        if (wl_display_read_events(d) < 0) {
            set_error(s, "wl_display_read_events failed");
            return -1;
        }
        if (wl_display_dispatch_pending(d) < 0) {
            set_error(s, "wl_display_dispatch_pending failed");
            return -1;
        }
    } else {
        wl_display_cancel_read(d);
        if (pr > 0 && (pfd.revents & (POLLERR | POLLHUP | POLLNVAL))) {
            set_error(s, "wayland socket closed or failed");
            return -1;
        }
    }
    if (wl_display_get_error(d) != 0) {
        set_error(s, "wayland display error %d", wl_display_get_error(d));
        return -1;
    }
    return 0;
}

int32_t proch_shim_pending(uint64_t handle) {
    struct proch_shim *s = (struct proch_shim *)(uintptr_t)handle;
    return s ? s->ev_count : 0;
}

int32_t proch_shim_next(uint64_t handle) {
    struct proch_shim *s = (struct proch_shim *)(uintptr_t)handle;
    if (!s) return PROCH_EV_NONE;
    if (s->current.fd >= 0) close(s->current.fd);
    memset(&s->current, 0, sizeof(s->current));
    s->current.fd = -1;
    if (s->ev_count == 0) return PROCH_EV_NONE;
    s->current = s->events[s->ev_head];
    s->events[s->ev_head].fd = -1;
    s->ev_head = (s->ev_head + 1) % MAX_EVENTS;
    s->ev_count--;
    return s->current.type;
}

int32_t proch_shim_ev_kind(uint64_t handle) {
    struct proch_shim *s = (struct proch_shim *)(uintptr_t)handle;
    return s ? s->current.kind : 0;
}

int32_t proch_shim_ev_seat(uint64_t handle) {
    struct proch_shim *s = (struct proch_shim *)(uintptr_t)handle;
    return s ? s->current.seat : -1;
}

uint64_t proch_shim_ev_offer(uint64_t handle) {
    struct proch_shim *s = (struct proch_shim *)(uintptr_t)handle;
    return s ? s->current.offer : 0;
}

uint64_t proch_shim_ev_source(uint64_t handle) {
    struct proch_shim *s = (struct proch_shim *)(uintptr_t)handle;
    return s ? s->current.source : 0;
}

int32_t proch_shim_ev_fd(uint64_t handle) {
    struct proch_shim *s = (struct proch_shim *)(uintptr_t)handle;
    if (!s) return -1;
    int32_t fd = s->current.fd;
    s->current.fd = -1;
    return fd;
}

int32_t proch_shim_ev_mime(uint64_t handle, uint8_t *out, size_t cap) {
    struct proch_shim *s = (struct proch_shim *)(uintptr_t)handle;
    if (!s || !out || cap == 0) return -1;
    size_t n = strlen(s->current.mime);
    size_t copy = n > (size_t)cap ? (size_t)cap : n;
    memcpy(out, s->current.mime, copy);
    return (int32_t)n;
}

int32_t proch_shim_ev_code(uint64_t handle) {
    struct proch_shim *s = (struct proch_shim *)(uintptr_t)handle;
    return s ? s->current.code : 0;
}

int32_t proch_shim_offer_destroy(uint64_t handle, uint64_t offer_id) {
    struct proch_shim *s = (struct proch_shim *)(uintptr_t)handle;
    if (!s || offer_id == 0) return -1;
    struct proch_offer *o = find_offer_id(s, offer_id);
    if (!o) return -1;
    if (o->proxy) {
        if (o->is_ext) {
            ext_data_control_offer_v1_destroy((struct ext_data_control_offer_v1 *)o->proxy);
        } else {
            zwlr_data_control_offer_v1_destroy((struct zwlr_data_control_offer_v1 *)o->proxy);
        }
    }
    for (int i = 0; i < s->seat_count; i++) {
        for (int k = 0; k < 2; k++) {
            if (s->current_offer[i][k] == offer_id) s->current_offer[i][k] = 0;
        }
    }
    o->in_use = 0;
    o->proxy = NULL;
    return 0;
}

int32_t proch_shim_receive(uint64_t handle, uint64_t offer_id, const uint8_t *mime, size_t mime_len) {
    struct proch_shim *s = (struct proch_shim *)(uintptr_t)handle;
    if (!s) return -1;
    struct proch_offer *o = find_offer_id(s, offer_id);
    if (!o || !o->proxy || o->dead) {
        set_error(s, "receive on missing or dead offer");
        return -1;
    }
    char m[MAX_MIME];
    if (copy_bytes_cstr(m, sizeof(m), mime, mime_len) != 0) {
        set_error(s, "bad MIME string");
        return -1;
    }
    int fds[2];
    if (pipe2(fds, O_CLOEXEC) != 0) {
        set_error(s, "pipe2 failed: %s", strerror(errno));
        return -1;
    }
    int fl = fcntl(fds[0], F_GETFL);
    if (fl >= 0) fcntl(fds[0], F_SETFL, fl | O_NONBLOCK);
    if (o->is_ext) {
        ext_data_control_offer_v1_receive((struct ext_data_control_offer_v1 *)o->proxy, m, fds[1]);
    } else {
        zwlr_data_control_offer_v1_receive((struct zwlr_data_control_offer_v1 *)o->proxy, m, fds[1]);
    }
    int fr = flush_fully(s->display);
    close(fds[1]);
    if (fr != 0) {
        close(fds[0]);
        set_error(s, "flush after receive failed: %s", strerror(errno));
        return -1;
    }
    return fds[0];
}

uint64_t proch_shim_source_new(uint64_t handle, int32_t seat, int32_t kind) {
    struct proch_shim *s = (struct proch_shim *)(uintptr_t)handle;
    if (!s || !s->manager || seat < 0 || seat >= s->seat_count) return 0;
    if (kind != PROCH_KIND_REGULAR && kind != PROCH_KIND_PRIMARY) return 0;
    int slot = -1;
    for (int i = 0; i < MAX_SOURCES; i++) {
        if (!s->sources[i].in_use) { slot = i; break; }
    }
    if (slot < 0) {
        set_error(s, "source table full");
        return 0;
    }
    struct proch_source *src = &s->sources[slot];
    memset(src, 0, sizeof(*src));
    src->in_use = 1;
    src->active = 1;
    src->is_ext = (s->chosen == PROCH_PROTO_EXT);
    src->seat = seat;
    src->kind = kind;
    src->id = ++s->next_source_id;
    src->shim = s;
    if (src->is_ext) {
        src->proxy = ext_data_control_manager_v1_create_data_source((struct ext_data_control_manager_v1 *)s->manager);
        if (src->proxy) ext_data_control_source_v1_add_listener((struct ext_data_control_source_v1 *)src->proxy, &ext_source_listener, src);
    } else {
        src->proxy = zwlr_data_control_manager_v1_create_data_source((struct zwlr_data_control_manager_v1 *)s->manager);
        if (src->proxy) zwlr_data_control_source_v1_add_listener((struct zwlr_data_control_source_v1 *)src->proxy, &wlr_source_listener, src);
    }
    if (!src->proxy) {
        src->in_use = 0;
        set_error(s, "create_data_source failed");
        return 0;
    }
    return src->id;
}

int32_t proch_shim_source_offer(uint64_t handle, uint64_t source_id, const uint8_t *mime, size_t mime_len) {
    struct proch_shim *s = (struct proch_shim *)(uintptr_t)handle;
    if (!s) return -1;
    struct proch_source *src = find_source_id(s, source_id);
    if (!src || !src->active || !src->proxy) return -1;
    if (src->used) {
        set_error(s, "offer after commit refused by shim");
        return -1;
    }
    char m[MAX_MIME];
    if (copy_bytes_cstr(m, sizeof(m), mime, mime_len) != 0) {
        set_error(s, "bad MIME string");
        return -1;
    }
    if (src->is_ext) {
        ext_data_control_source_v1_offer((struct ext_data_control_source_v1 *)src->proxy, m);
    } else {
        zwlr_data_control_source_v1_offer((struct zwlr_data_control_source_v1 *)src->proxy, m);
    }
    return 0;
}

int32_t proch_shim_source_commit(uint64_t handle, uint64_t source_id) {
    struct proch_shim *s = (struct proch_shim *)(uintptr_t)handle;
    if (!s) return -1;
    struct proch_source *src = find_source_id(s, source_id);
    if (!src || !src->active || !src->proxy) return -1;
    if (src->used) {
        set_error(s, "source reuse refused by shim");
        return -1;
    }
    struct proch_seat *st = &s->seats[src->seat];
    if (!st->device || st->device_dead) {
        set_error(s, "seat device is gone");
        return -1;
    }
    if (src->is_ext) {
        if (src->kind == PROCH_KIND_PRIMARY) {
            ext_data_control_device_v1_set_primary_selection((struct ext_data_control_device_v1 *)st->device, (struct ext_data_control_source_v1 *)src->proxy);
        } else {
            ext_data_control_device_v1_set_selection((struct ext_data_control_device_v1 *)st->device, (struct ext_data_control_source_v1 *)src->proxy);
        }
    } else {
        if (src->kind == PROCH_KIND_PRIMARY) {
            if (s->wlr_bound_version < 2) {
                set_error(s, "wlr primary selection requires device version 2");
                return -1;
            }
            zwlr_data_control_device_v1_set_primary_selection((struct zwlr_data_control_device_v1 *)st->device, (struct zwlr_data_control_source_v1 *)src->proxy);
        } else {
            zwlr_data_control_device_v1_set_selection((struct zwlr_data_control_device_v1 *)st->device, (struct zwlr_data_control_source_v1 *)src->proxy);
        }
    }
    src->used = 1;
    if (flush_fully(s->display) != 0) {
        set_error(s, "flush after set_selection failed: %s", strerror(errno));
        return -1;
    }
    return 0;
}

int32_t proch_shim_try_read(int32_t fd, uint8_t *buf, size_t len) {
    if (fd < 0 || !buf) return -1;
    for (;;) {
        ssize_t n = read(fd, buf, len);
        if (n >= 0) return (int32_t)n;
        if (errno == EINTR) continue;
        if (errno == EAGAIN || errno == EWOULDBLOCK) return -2;
        return -1;
    }
}

int32_t proch_shim_write_all(int32_t fd, const uint8_t *data, size_t len) {
    if (fd < 0) return -1;
    size_t off = 0;
    int rc = 0;
    while (off < len) {
        ssize_t n = write(fd, data + off, len - off);
        if (n > 0) { off += (size_t)n; continue; }
        if (n < 0 && errno == EINTR) continue;
        rc = -1;
        break;
    }
    close(fd);
    return rc;
}

void proch_shim_close_fd(int32_t fd) {
    if (fd >= 0) close(fd);
}

uint64_t proch_shim_now_ms(void) {
    struct timespec ts;
    if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) return 0;
    return (uint64_t)ts.tv_sec * 1000u + (uint64_t)(ts.tv_nsec / 1000000);
}
