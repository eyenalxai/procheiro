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
#include <time.h>
#include <unistd.h>

#include <wayland-client.h>

#include "ext-data-control-v1-client-protocol.h"
#include "wlr-data-control-unstable-v1-client-protocol.h"

#define MAX_SEATS 16
#define MAX_OFFERS 128
#define MAX_SOURCES 64
#define MAX_EVENTS 512
#define MAX_MIME_BYTES 256
#define MAX_MIME_BUFFER (MAX_MIME_BYTES + 1)
#define MAX_ERROR 512
#define FLUSH_BUDGET_MS 500u

struct proch_shim;

struct device_ctx {
    struct proch_shim *shim;
    int32_t seat;
};

struct proch_seat {
    uint32_t global_name;
    uint32_t version;
    int32_t global_active;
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
    char mime[MAX_MIME_BUFFER];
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

    struct proch_event events[MAX_EVENTS];
    int32_t ev_head;
    int32_t ev_tail;
    int32_t ev_count;
    struct proch_event current;

    int32_t fatal;
    char error[MAX_ERROR];
};

static char g_error[MAX_ERROR] = "no shim";

static uint64_t now_ms_impl(void) {
    struct timespec ts;
    if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) return 0;
    return (uint64_t)ts.tv_sec * 1000u + (uint64_t)(ts.tv_nsec / 1000000u);
}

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

static void copy_cstr(char *dst, size_t cap, const char *src) {
    if (cap == 0) return;
    if (!src) {
        dst[0] = '\0';
        return;
    }
    size_t n = strlen(src);
    if (n >= cap) n = cap - 1;
    memcpy(dst, src, n);
    dst[n] = '\0';
}

static int copy_mime(char *dst, size_t cap, const uint8_t *src, size_t len) {
    if (!src || len == 0 || len >= cap) return -1;
    for (size_t i = 0; i < len; i++) {
        if (src[i] == 0) return -1;
    }
    memcpy(dst, src, len);
    dst[len] = '\0';
    return 0;
}

static struct proch_event *push_event(struct proch_shim *s) {
    if (s->ev_count >= MAX_EVENTS) {
        set_error(s, "event queue full");
        s->fatal = 1;
        return NULL;
    }
    struct proch_event *ev = &s->events[s->ev_tail];
    memset(ev, 0, sizeof(*ev));
    ev->fd = -1;
    s->ev_tail = (s->ev_tail + 1) % MAX_EVENTS;
    s->ev_count++;
    return ev;
}

static void push_simple(struct proch_shim *s, int type, int seat, int kind,
                        uint64_t offer, uint64_t source, int fd, int code,
                        const char *mime) {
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

/* Flush without blocking the event loop for more than the bounded budget. */
static int flush_bounded(struct wl_display *display) {
    uint64_t deadline = now_ms_impl() + FLUSH_BUDGET_MS;
    for (;;) {
        int flushed = wl_display_flush(display);
        if (flushed >= 0) return 0;
        if (errno != EAGAIN && errno != EWOULDBLOCK) {
            if (errno == EINTR) continue;
            return -1;
        }
        uint64_t now = now_ms_impl();
        if (now >= deadline) {
            errno = EAGAIN;
            return -1;
        }
        struct pollfd pfd = {
            .fd = wl_display_get_fd(display),
            .events = POLLOUT,
        };
        int pr = poll(&pfd, 1, (int)(deadline - now));
        if (pr > 0) continue;
        if (pr < 0 && errno == EINTR) continue;
        return -1;
    }
}

static void remove_seat(struct proch_shim *s, int seat_idx) {
    if (!s || seat_idx < 0 || seat_idx >= s->seat_count) return;
    struct proch_seat *st = &s->seats[seat_idx];
    if (!st->global_active && !st->device && !st->seat) return;
    int was_dead = st->device_dead;
    if (st->device) {
        if (st->device_ext) {
            ext_data_control_device_v1_destroy((struct ext_data_control_device_v1 *)st->device);
        } else {
            zwlr_data_control_device_v1_destroy((struct zwlr_data_control_device_v1 *)st->device);
        }
        st->device = NULL;
    }
    if (st->seat) {
        wl_proxy_destroy((struct wl_proxy *)st->seat);
        st->seat = NULL;
    }
    st->device_dead = 1;
    st->global_active = 0;
    st->global_name = 0;
    st->name[0] = '\0';
    if (!was_dead) {
        push_simple(s, PROCH_WL_EV_DEVICE_REMOVED, seat_idx, 0, 0, 0, -1, 0, NULL);
    }
}

/* ---- protocol listeners ---- */

static void on_offer_mime(struct proch_offer *o, const char *mime) {
    if (!o || !o->shim) return;
    if (!mime || strlen(mime) > MAX_MIME_BYTES) return;
    push_simple(o->shim, PROCH_WL_EV_MIME, o->seat, 0, o->id, 0, -1, 0, mime);
}

static void ext_offer_listener_offer(void *data, struct ext_data_control_offer_v1 *proxy, const char *mime) {
    (void)proxy;
    on_offer_mime((struct proch_offer *)data, mime);
}

static const struct ext_data_control_offer_v1_listener ext_offer_listener = {
    .offer = ext_offer_listener_offer,
};

static void wlr_offer_listener_offer(void *data, struct zwlr_data_control_offer_v1 *proxy, const char *mime) {
    (void)proxy;
    on_offer_mime((struct proch_offer *)data, mime);
}

static const struct zwlr_data_control_offer_v1_listener wlr_offer_listener = {
    .offer = wlr_offer_listener_offer,
};

static void register_offer(struct proch_shim *s, struct device_ctx *ctx, void *proxy, int is_ext) {
    if (!s || !ctx || !proxy) return;
    int slot = -1;
    for (int i = 0; i < MAX_OFFERS; i++) {
        if (!s->offers[i].in_use) {
            slot = i;
            break;
        }
    }
    if (slot < 0) {
        set_error(s, "offer table full");
        return;
    }
    struct proch_offer *o = &s->offers[slot];
    memset(o, 0, sizeof(*o));
    o->in_use = 1;
    o->is_ext = is_ext;
    o->seat = ctx->seat;
    o->id = ++s->next_offer_id;
    if (o->id == 0) o->id = ++s->next_offer_id;
    o->proxy = proxy;
    o->shim = s;
    if (is_ext) {
        ext_data_control_offer_v1_add_listener((struct ext_data_control_offer_v1 *)proxy, &ext_offer_listener, o);
    } else {
        zwlr_data_control_offer_v1_add_listener((struct zwlr_data_control_offer_v1 *)proxy, &wlr_offer_listener, o);
    }
    push_simple(s, PROCH_WL_EV_OFFER, o->seat, 0, o->id, 0, -1, 0, NULL);
}

static void on_selection(struct device_ctx *ctx, void *offer_proxy, int kind) {
    if (!ctx || !ctx->shim) return;
    struct proch_shim *s = ctx->shim;
    int seat = ctx->seat;
    if (seat < 0 || seat >= MAX_SEATS) return;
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
    push_simple(s, PROCH_WL_EV_SELECTION, seat, kind, new_id, 0, -1, 0, NULL);
}

static void on_device_finished(struct device_ctx *ctx) {
    if (!ctx || !ctx->shim) return;
    remove_seat(ctx->shim, ctx->seat);
}

static void ext_device_data_offer(void *data, struct ext_data_control_device_v1 *dev, struct ext_data_control_offer_v1 *id) {
    (void)dev;
    struct device_ctx *ctx = data;
    register_offer(ctx->shim, ctx, id, 1);
}

static void ext_device_selection(void *data, struct ext_data_control_device_v1 *dev, struct ext_data_control_offer_v1 *id) {
    (void)dev;
    on_selection((struct device_ctx *)data, id, PROCH_WL_KIND_REGULAR);
}

static void ext_device_finished(void *data, struct ext_data_control_device_v1 *dev) {
    (void)dev;
    on_device_finished((struct device_ctx *)data);
}

static void ext_device_primary(void *data, struct ext_data_control_device_v1 *dev, struct ext_data_control_offer_v1 *id) {
    (void)dev;
    on_selection((struct device_ctx *)data, id, PROCH_WL_KIND_PRIMARY);
}

static const struct ext_data_control_device_v1_listener ext_device_listener = {
    .data_offer = ext_device_data_offer,
    .selection = ext_device_selection,
    .finished = ext_device_finished,
    .primary_selection = ext_device_primary,
};

static void wlr_device_data_offer(void *data, struct zwlr_data_control_device_v1 *dev, struct zwlr_data_control_offer_v1 *id) {
    (void)dev;
    struct device_ctx *ctx = data;
    register_offer(ctx->shim, ctx, id, 0);
}

static void wlr_device_selection(void *data, struct zwlr_data_control_device_v1 *dev, struct zwlr_data_control_offer_v1 *id) {
    (void)dev;
    on_selection((struct device_ctx *)data, id, PROCH_WL_KIND_REGULAR);
}

static void wlr_device_finished(void *data, struct zwlr_data_control_device_v1 *dev) {
    (void)dev;
    on_device_finished((struct device_ctx *)data);
}

static void wlr_device_primary(void *data, struct zwlr_data_control_device_v1 *dev, struct zwlr_data_control_offer_v1 *id) {
    (void)dev;
    on_selection((struct device_ctx *)data, id, PROCH_WL_KIND_PRIMARY);
}

static const struct zwlr_data_control_device_v1_listener wlr_device_listener = {
    .data_offer = wlr_device_data_offer,
    .selection = wlr_device_selection,
    .finished = wlr_device_finished,
    .primary_selection = wlr_device_primary,
};

static void on_source_send(struct proch_source *src, const char *mime, int32_t fd) {
    if (fd >= 0) {
        int fl = fcntl(fd, F_GETFL);
        if (fl >= 0) (void)fcntl(fd, F_SETFL, fl | O_NONBLOCK);
        int fdfl = fcntl(fd, F_GETFD);
        if (fdfl >= 0) (void)fcntl(fd, F_SETFD, fdfl | FD_CLOEXEC);
    }
    if (!src || !src->shim) {
        if (fd >= 0) close(fd);
        return;
    }
    const char *safe_mime = (mime && strlen(mime) <= MAX_MIME_BYTES) ? mime : "";
    push_simple(src->shim, PROCH_WL_EV_SOURCE_SEND, src->seat, src->kind, 0, src->id, fd, 0, safe_mime);
}

static void ext_source_send(void *data, struct ext_data_control_source_v1 *proxy, const char *mime, int32_t fd) {
    (void)proxy;
    on_source_send((struct proch_source *)data, mime, fd);
}

static void wlr_source_send(void *data, struct zwlr_data_control_source_v1 *proxy, const char *mime, int32_t fd) {
    (void)proxy;
    on_source_send((struct proch_source *)data, mime, fd);
}

static void on_source_cancelled(struct proch_source *src, void *proxy) {
    (void)proxy;
    if (!src || !src->shim) return;
    src->active = 0;
    push_simple(src->shim, PROCH_WL_EV_SOURCE_CANCELLED, src->seat, src->kind, 0, src->id, -1, 0, NULL);
}

static void ext_source_cancelled(void *data, struct ext_data_control_source_v1 *proxy) {
    on_source_cancelled((struct proch_source *)data, proxy);
}

static void wlr_source_cancelled(void *data, struct zwlr_data_control_source_v1 *proxy) {
    on_source_cancelled((struct proch_source *)data, proxy);
}

static const struct ext_data_control_source_v1_listener ext_source_listener = {
    .send = ext_source_send,
    .cancelled = ext_source_cancelled,
};

static const struct zwlr_data_control_source_v1_listener wlr_source_listener = {
    .send = wlr_source_send,
    .cancelled = wlr_source_cancelled,
};

static void seat_capabilities(void *data, struct wl_seat *seat, uint32_t caps) {
    (void)data;
    (void)seat;
    (void)caps;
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

static int create_device_for_seat(struct proch_shim *s, struct proch_seat *st) {
    if (!s || !st || !st->seat || !s->manager) {
        if (s) set_error(s, "cannot create data device without seat or manager");
        return -1;
    }
    if (st->device) return 0;
    if (s->chosen == PROCH_WL_PROTO_EXT) {
        st->device = ext_data_control_manager_v1_get_data_device(
            (struct ext_data_control_manager_v1 *)s->manager, st->seat);
        st->device_ext = 1;
        if (st->device) {
            ext_data_control_device_v1_add_listener(
                (struct ext_data_control_device_v1 *)st->device,
                &ext_device_listener, &st->ctx);
        }
    } else {
        st->device = zwlr_data_control_manager_v1_get_data_device(
            (struct zwlr_data_control_manager_v1 *)s->manager, st->seat);
        st->device_ext = 0;
        if (st->device) {
            zwlr_data_control_device_v1_add_listener(
                (struct zwlr_data_control_device_v1 *)st->device,
                &wlr_device_listener, &st->ctx);
        }
    }
    if (!st->device) {
        set_error(s, "get_data_device failed for seat %d", st->ctx.seat);
        return -1;
    }
    st->device_dead = 0;
    return 0;
}

static void registry_global(void *data, struct wl_registry *registry, uint32_t name,
                            const char *iface, uint32_t version) {
    struct proch_shim *s = data;
    if (strcmp(iface, wl_seat_interface.name) == 0) {
        if (s->seat_count >= MAX_SEATS) {
            set_error(s, "too many wl_seat globals");
            s->fatal = 1;
            return;
        }
        struct proch_seat *st = &s->seats[s->seat_count];
        memset(st, 0, sizeof(*st));
        st->global_name = name;
        st->global_active = 1;
        st->version = version < 2u ? version : 2u;
        st->ctx.shim = s;
        st->ctx.seat = s->seat_count;
        st->seat = wl_registry_bind(registry, name, &wl_seat_interface, st->version);
        if (!st->seat) {
            set_error(s, "binding wl_seat failed");
            s->fatal = 1;
            return;
        }
        wl_seat_add_listener(st->seat, &seat_listener, st);
        s->seat_count++;
        if (s->manager && s->chosen != PROCH_WL_PROTO_NONE) {
            if (create_device_for_seat(s, st) == 0) {
                push_simple(s, PROCH_WL_EV_SEAT_ADDED, st->ctx.seat, 0, 0, 0, -1, 0, NULL);
            } else {
                s->fatal = 1;
                wl_proxy_destroy((struct wl_proxy *)st->seat);
                st->seat = NULL;
                st->global_active = 0;
                st->global_name = 0;
                st->device_dead = 1;
            }
        }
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
        if (st->global_active && st->global_name == name) {
            remove_seat(s, i);
            return;
        }
    }
}

static const struct wl_registry_listener registry_listener = {
    .global = registry_global,
    .global_remove = registry_global_remove,
};

/* ---- public FFI ---- */

uint64_t proch_wl_connect(int32_t prefer) {
    if (prefer < PROCH_WL_PREFER_AUTO || prefer > PROCH_WL_PREFER_WLR) {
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
    for (int i = 0; i < MAX_EVENTS; i++) s->events[i].fd = -1;
    snprintf(s->error, sizeof(s->error), "no shim error");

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
    if (s->fatal) goto fail;
    if (s->seat_count == 0) {
        set_error(s, "no wl_seat advertised");
        goto fail;
    }

    if (prefer == PROCH_WL_PREFER_EXT) {
        if (!s->have_ext) {
            set_error(s, "ext_data_control_manager_v1 not advertised");
            goto fail;
        }
        s->chosen = PROCH_WL_PROTO_EXT;
    } else if (prefer == PROCH_WL_PREFER_WLR) {
        if (!s->have_wlr) {
            set_error(s, "zwlr_data_control_manager_v1 not advertised");
            goto fail;
        }
        s->chosen = PROCH_WL_PROTO_WLR;
    } else if (s->have_ext) {
        s->chosen = PROCH_WL_PROTO_EXT;
    } else if (s->have_wlr) {
        s->chosen = PROCH_WL_PROTO_WLR;
    } else {
        set_error(s, "no data-control manager advertised");
        goto fail;
    }

    if (s->chosen == PROCH_WL_PROTO_EXT) {
        if (s->ext_version < 1u) {
            set_error(s, "ext_data_control_manager_v1 version 0");
            goto fail;
        }
        s->manager = wl_registry_bind(s->registry, s->ext_name,
                                      &ext_data_control_manager_v1_interface, 1u);
    } else {
        uint32_t v = s->wlr_version < 2u ? s->wlr_version : 2u;
        if (v < 1u) {
            set_error(s, "zwlr_data_control_manager_v1 version 0");
            goto fail;
        }
        s->wlr_bound_version = (int32_t)v;
        s->manager = wl_registry_bind(s->registry, s->wlr_name,
                                      &zwlr_data_control_manager_v1_interface, v);
    }
    if (!s->manager) {
        set_error(s, "binding data-control manager failed");
        goto fail;
    }

    for (int i = 0; i < s->seat_count; i++) {
        struct proch_seat *st = &s->seats[i];
        if (!st->seat) continue;
        if (create_device_for_seat(s, st) != 0) {
            s->fatal = 1;
            goto fail;
        }
    }
    for (int i = 0; i < s->seat_count; i++) {
        struct proch_seat *st = &s->seats[i];
        if (st->global_active && st->device && !st->device_dead) {
            push_simple(s, PROCH_WL_EV_SEAT_ADDED, i, 0, 0, 0, -1, 0, NULL);
        }
    }

    if (wl_display_roundtrip(s->display) < 0) {
        set_error(s, "initial selection roundtrip failed");
        goto fail;
    }
    if (s->fatal) goto fail;

    return (uint64_t)(uintptr_t)s;

fail:
    if (s) {
        if (s->display) wl_display_disconnect(s->display);
        free(s);
    }
    return 0;
}

void proch_wl_destroy(uint64_t handle) {
    struct proch_shim *s = (struct proch_shim *)(uintptr_t)handle;
    if (!s) return;
    for (int i = 0; i < MAX_EVENTS; i++) {
        if (s->events[i].fd >= 0) {
            close(s->events[i].fd);
            s->events[i].fd = -1;
        }
    }
    if (s->current.fd >= 0) {
        close(s->current.fd);
        s->current.fd = -1;
    }
    for (int i = 0; i < MAX_OFFERS; i++) {
        if (s->offers[i].in_use && s->offers[i].proxy) {
            if (s->offers[i].is_ext) {
                ext_data_control_offer_v1_destroy((struct ext_data_control_offer_v1 *)s->offers[i].proxy);
            } else {
                zwlr_data_control_offer_v1_destroy((struct zwlr_data_control_offer_v1 *)s->offers[i].proxy);
            }
        }
    }
    for (int i = 0; i < MAX_SOURCES; i++) {
        if (s->sources[i].in_use && s->sources[i].proxy) {
            if (s->sources[i].is_ext) {
                ext_data_control_source_v1_destroy((struct ext_data_control_source_v1 *)s->sources[i].proxy);
            } else {
                zwlr_data_control_source_v1_destroy((struct zwlr_data_control_source_v1 *)s->sources[i].proxy);
            }
        }
    }
    for (int i = 0; i < s->seat_count; i++) {
        struct proch_seat *st = &s->seats[i];
        if (st->device) {
            if (st->device_ext) {
                ext_data_control_device_v1_destroy((struct ext_data_control_device_v1 *)st->device);
            } else {
                zwlr_data_control_device_v1_destroy((struct zwlr_data_control_device_v1 *)st->device);
            }
            st->device = NULL;
        }
        if (st->seat) {
            wl_proxy_destroy((struct wl_proxy *)st->seat);
            st->seat = NULL;
        }
    }
    if (s->manager) {
        if (s->chosen == PROCH_WL_PROTO_EXT) {
            ext_data_control_manager_v1_destroy((struct ext_data_control_manager_v1 *)s->manager);
        } else {
            zwlr_data_control_manager_v1_destroy((struct zwlr_data_control_manager_v1 *)s->manager);
        }
    }
    if (s->registry) wl_registry_destroy(s->registry);
    if (s->display) wl_display_disconnect(s->display);
    free(s);
}

int32_t proch_wl_protocol(uint64_t handle) {
    struct proch_shim *s = (struct proch_shim *)(uintptr_t)handle;
    return s ? s->chosen : 0;
}

int32_t proch_wl_wlr_version(uint64_t handle) {
    struct proch_shim *s = (struct proch_shim *)(uintptr_t)handle;
    return s ? s->wlr_bound_version : 0;
}

int32_t proch_wl_seat_count(uint64_t handle) {
    struct proch_shim *s = (struct proch_shim *)(uintptr_t)handle;
    return s ? s->seat_count : 0;
}

int32_t proch_wl_seat_name(uint64_t handle, int32_t seat, uint8_t *out, size_t cap) {
    struct proch_shim *s = (struct proch_shim *)(uintptr_t)handle;
    if (!s || seat < 0 || seat >= s->seat_count || !out || cap == 0) return -1;
    if (!s->seats[seat].global_active || !s->seats[seat].seat) return 0;
    size_t n = strlen(s->seats[seat].name);
    if (n > cap) n = cap;
    memcpy(out, s->seats[seat].name, n);
    return (int32_t)n;
}

int32_t proch_wl_error(uint64_t handle, uint8_t *out, size_t cap) {
    if (!out || cap == 0) return -1;
    struct proch_shim *s = (struct proch_shim *)(uintptr_t)handle;
    const char *msg = s ? s->error : g_error;
    size_t n = strlen(msg);
    if (n > cap) n = cap;
    memcpy(out, msg, n);
    return (int32_t)n;
}

int32_t proch_wl_wait(uint64_t handle, int32_t timeout_ms, int32_t watch_fd) {
    struct proch_shim *s = (struct proch_shim *)(uintptr_t)handle;
    if (!s || !s->display) return -1;
    if (s->fatal) {
        set_error(s, "shim is in a failed state");
        return -1;
    }
    struct wl_display *d = s->display;
    if (timeout_ms < 0) timeout_ms = 0;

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

    struct pollfd pfds[2];
    pfds[0].fd = wl_display_get_fd(d);
    pfds[0].events = POLLIN;
    pfds[0].revents = 0;
    nfds_t nfds = 1;
    int watch_idx = -1;
    if (watch_fd >= 0) {
        pfds[1].fd = watch_fd;
        pfds[1].events = POLLIN;
        pfds[1].revents = 0;
        nfds = 2;
        watch_idx = 1;
    }

    int pr = poll(pfds, nfds, timeout_ms);
    if (pr < 0) {
        int e = errno;
        wl_display_cancel_read(d);
        if (e == EINTR) return 0;
        set_error(s, "poll failed: %s", strerror(e));
        return -1;
    }

    int ready = 0;
    if (pr > 0 && (pfds[0].revents & POLLIN)) {
        if (wl_display_read_events(d) < 0) {
            set_error(s, "wl_display_read_events failed");
            return -1;
        }
        if (wl_display_dispatch_pending(d) < 0) {
            set_error(s, "wl_display_dispatch_pending failed");
            return -1;
        }
        ready |= PROCH_WL_READY_WAYLAND;
    } else {
        wl_display_cancel_read(d);
        if (pr > 0 && (pfds[0].revents & (POLLERR | POLLHUP | POLLNVAL))) {
            set_error(s, "wayland socket closed or failed");
            return -1;
        }
    }
    if (watch_idx >= 0 && pr > 0 && (pfds[watch_idx].revents & POLLIN)) {
        ready |= PROCH_WL_READY_WATCH;
    }
    if (ready & PROCH_WL_READY_WAYLAND) {
        if (wl_display_get_error(d) != 0) {
            set_error(s, "wayland display error %d", wl_display_get_error(d));
            return -1;
        }
    }
    if (s->fatal) {
        set_error(s, "shim event queue failed");
        return -1;
    }
    return ready;
}

int32_t proch_wl_pending(uint64_t handle) {
    struct proch_shim *s = (struct proch_shim *)(uintptr_t)handle;
    return s ? s->ev_count : 0;
}

int32_t proch_wl_next(uint64_t handle) {
    struct proch_shim *s = (struct proch_shim *)(uintptr_t)handle;
    if (!s) return PROCH_WL_EV_NONE;
    if (s->current.fd >= 0) close(s->current.fd);
    memset(&s->current, 0, sizeof(s->current));
    s->current.fd = -1;
    if (s->ev_count == 0) return PROCH_WL_EV_NONE;
    s->current = s->events[s->ev_head];
    s->events[s->ev_head].fd = -1;
    s->ev_head = (s->ev_head + 1) % MAX_EVENTS;
    s->ev_count--;
    return s->current.type;
}

int32_t proch_wl_ev_selection_kind(uint64_t handle) {
    struct proch_shim *s = (struct proch_shim *)(uintptr_t)handle;
    return s ? s->current.kind : 0;
}

int32_t proch_wl_ev_seat(uint64_t handle) {
    struct proch_shim *s = (struct proch_shim *)(uintptr_t)handle;
    return s ? s->current.seat : -1;
}

uint64_t proch_wl_ev_offer(uint64_t handle) {
    struct proch_shim *s = (struct proch_shim *)(uintptr_t)handle;
    return s ? s->current.offer : 0;
}

uint64_t proch_wl_ev_source(uint64_t handle) {
    struct proch_shim *s = (struct proch_shim *)(uintptr_t)handle;
    return s ? s->current.source : 0;
}

int32_t proch_wl_ev_fd(uint64_t handle) {
    struct proch_shim *s = (struct proch_shim *)(uintptr_t)handle;
    if (!s) return -1;
    int32_t fd = s->current.fd;
    s->current.fd = -1;
    return fd;
}

int32_t proch_wl_ev_mime(uint64_t handle, uint8_t *out, size_t cap) {
    struct proch_shim *s = (struct proch_shim *)(uintptr_t)handle;
    if (!s || !out || cap == 0) return -1;
    size_t n = strlen(s->current.mime);
    size_t copy = n > cap ? cap : n;
    memcpy(out, s->current.mime, copy);
    return (int32_t)copy;
}

int32_t proch_wl_ev_code(uint64_t handle) {
    struct proch_shim *s = (struct proch_shim *)(uintptr_t)handle;
    return s ? s->current.code : 0;
}

int32_t proch_wl_offer_destroy(uint64_t handle, uint64_t offer_id) {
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
    o->dead = 1;
    o->proxy = NULL;
    o->shim = NULL;
    return 0;
}

int32_t proch_wl_receive(uint64_t handle, uint64_t offer_id, const uint8_t *mime, size_t mime_len) {
    struct proch_shim *s = (struct proch_shim *)(uintptr_t)handle;
    if (!s) return -1;
    struct proch_offer *o = find_offer_id(s, offer_id);
    if (!o || !o->proxy || o->dead) {
        set_error(s, "receive on missing or stale offer");
        return -1;
    }
    char m[MAX_MIME_BUFFER];
    if (copy_mime(m, sizeof(m), mime, mime_len) != 0) {
        set_error(s, "bad MIME string");
        return -1;
    }
    int fds[2];
    if (pipe2(fds, O_CLOEXEC) != 0) {
        set_error(s, "pipe2 failed: %s", strerror(errno));
        return -1;
    }
    int fl = fcntl(fds[0], F_GETFL);
    if (fl >= 0) (void)fcntl(fds[0], F_SETFL, fl | O_NONBLOCK);
    if (o->is_ext) {
        ext_data_control_offer_v1_receive((struct ext_data_control_offer_v1 *)o->proxy, m, fds[1]);
    } else {
        zwlr_data_control_offer_v1_receive((struct zwlr_data_control_offer_v1 *)o->proxy, m, fds[1]);
    }
    int fr = flush_bounded(s->display);
    close(fds[1]);
    if (fr != 0) {
        close(fds[0]);
        set_error(s, "flush after receive failed: %s", strerror(errno));
        return -1;
    }
    return fds[0];
}

int32_t proch_wl_source_new(uint64_t handle, int32_t seat, int32_t kind, uint64_t source_id) {
    struct proch_shim *s = (struct proch_shim *)(uintptr_t)handle;
    if (!s || !s->manager || seat < 0 || seat >= s->seat_count) {
        if (s) set_error(s, "source_new: bad seat");
        return -1;
    }
    if (source_id == 0) {
        set_error(s, "source_new: source id 0");
        return -1;
    }
    if (kind != PROCH_WL_KIND_REGULAR && kind != PROCH_WL_KIND_PRIMARY) {
        set_error(s, "source_new: bad selection kind");
        return -1;
    }
    struct proch_seat *st = &s->seats[seat];
    if (!st->global_active || !st->device || st->device_dead) {
        set_error(s, "source_new: seat device is gone");
        return -1;
    }
    if (kind == PROCH_WL_KIND_PRIMARY && s->chosen == PROCH_WL_PROTO_WLR && s->wlr_bound_version < 2) {
        set_error(s, "primary selection requires wlr data-control version 2");
        return -1;
    }
    if (find_source_id(s, source_id)) {
        set_error(s, "source_new: source id already in use");
        return -1;
    }
    int slot = -1;
    for (int i = 0; i < MAX_SOURCES; i++) {
        if (!s->sources[i].in_use) {
            slot = i;
            break;
        }
    }
    if (slot < 0) {
        set_error(s, "source table full");
        return -1;
    }
    struct proch_source *src = &s->sources[slot];
    memset(src, 0, sizeof(*src));
    src->in_use = 1;
    src->active = 1;
    src->is_ext = (s->chosen == PROCH_WL_PROTO_EXT);
    src->seat = seat;
    src->kind = kind;
    src->id = source_id;
    src->shim = s;
    if (src->is_ext) {
        src->proxy = ext_data_control_manager_v1_create_data_source(
            (struct ext_data_control_manager_v1 *)s->manager);
        if (src->proxy) {
            ext_data_control_source_v1_add_listener(
                (struct ext_data_control_source_v1 *)src->proxy, &ext_source_listener, src);
        }
    } else {
        src->proxy = zwlr_data_control_manager_v1_create_data_source(
            (struct zwlr_data_control_manager_v1 *)s->manager);
        if (src->proxy) {
            zwlr_data_control_source_v1_add_listener(
                (struct zwlr_data_control_source_v1 *)src->proxy, &wlr_source_listener, src);
        }
    }
    if (!src->proxy) {
        src->in_use = 0;
        set_error(s, "create_data_source failed");
        return -1;
    }
    return 0;
}

int32_t proch_wl_source_offer(uint64_t handle, uint64_t source_id, const uint8_t *mime, size_t mime_len) {
    struct proch_shim *s = (struct proch_shim *)(uintptr_t)handle;
    if (!s) return -1;
    struct proch_source *src = find_source_id(s, source_id);
    if (!src || !src->active || !src->proxy) {
        set_error(s, "source_offer: source is not active");
        return -1;
    }
    if (src->used) {
        set_error(s, "offer after commit refused by shim");
        return -1;
    }
    char m[MAX_MIME_BUFFER];
    if (copy_mime(m, sizeof(m), mime, mime_len) != 0) {
        set_error(s, "source_offer: bad MIME string");
        return -1;
    }
    if (src->is_ext) {
        ext_data_control_source_v1_offer((struct ext_data_control_source_v1 *)src->proxy, m);
    } else {
        zwlr_data_control_source_v1_offer((struct zwlr_data_control_source_v1 *)src->proxy, m);
    }
    return 0;
}

int32_t proch_wl_source_commit(uint64_t handle, uint64_t source_id) {
    struct proch_shim *s = (struct proch_shim *)(uintptr_t)handle;
    if (!s) return -1;
    struct proch_source *src = find_source_id(s, source_id);
    if (!src || !src->active || !src->proxy) {
        set_error(s, "source_commit: source is not active");
        return -1;
    }
    if (src->used) {
        set_error(s, "source reuse refused by shim");
        return -1;
    }
    struct proch_seat *st = &s->seats[src->seat];
    if (!st->global_active || !st->device || st->device_dead) {
        set_error(s, "source_commit: seat device is gone");
        return -1;
    }
    if (src->is_ext) {
        if (src->kind == PROCH_WL_KIND_PRIMARY) {
            ext_data_control_device_v1_set_primary_selection(
                (struct ext_data_control_device_v1 *)st->device,
                (struct ext_data_control_source_v1 *)src->proxy);
        } else {
            ext_data_control_device_v1_set_selection(
                (struct ext_data_control_device_v1 *)st->device,
                (struct ext_data_control_source_v1 *)src->proxy);
        }
    } else {
        if (src->kind == PROCH_WL_KIND_PRIMARY) {
            if (s->wlr_bound_version < 2) {
                set_error(s, "wlr primary selection requires device version 2");
                return -1;
            }
            zwlr_data_control_device_v1_set_primary_selection(
                (struct zwlr_data_control_device_v1 *)st->device,
                (struct zwlr_data_control_source_v1 *)src->proxy);
        } else {
            zwlr_data_control_device_v1_set_selection(
                (struct zwlr_data_control_device_v1 *)st->device,
                (struct zwlr_data_control_source_v1 *)src->proxy);
        }
    }
    src->used = 1;
    if (flush_bounded(s->display) != 0) {
        set_error(s, "flush after set_selection failed: %s", strerror(errno));
        return -1;
    }
    return 0;
}

int32_t proch_wl_source_destroy(uint64_t handle, uint64_t source_id) {
    struct proch_shim *s = (struct proch_shim *)(uintptr_t)handle;
    if (!s || source_id == 0) return -1;
    struct proch_source *src = find_source_id(s, source_id);
    if (!src) return -1;
    if (src->proxy) {
        if (src->is_ext) {
            ext_data_control_source_v1_destroy((struct ext_data_control_source_v1 *)src->proxy);
        } else {
            zwlr_data_control_source_v1_destroy((struct zwlr_data_control_source_v1 *)src->proxy);
        }
    }
    src->in_use = 0;
    src->active = 0;
    src->used = 0;
    src->proxy = NULL;
    src->shim = NULL;
    return 0;
}

int32_t proch_wl_clear_selection(uint64_t handle, int32_t seat, int32_t kind) {
    struct proch_shim *s = (struct proch_shim *)(uintptr_t)handle;
    if (!s || !s->manager || seat < 0 || seat >= s->seat_count) {
        if (s) set_error(s, "clear_selection: bad seat");
        return -1;
    }
    if (kind != PROCH_WL_KIND_REGULAR && kind != PROCH_WL_KIND_PRIMARY) {
        set_error(s, "clear_selection: bad selection kind");
        return -1;
    }
    struct proch_seat *st = &s->seats[seat];
    if (!st->global_active || !st->device || st->device_dead) {
        set_error(s, "clear_selection: seat device is gone");
        return -1;
    }
    if (s->chosen == PROCH_WL_PROTO_EXT) {
        if (kind == PROCH_WL_KIND_PRIMARY) {
            ext_data_control_device_v1_set_primary_selection(
                (struct ext_data_control_device_v1 *)st->device, NULL);
        } else {
            ext_data_control_device_v1_set_selection(
                (struct ext_data_control_device_v1 *)st->device, NULL);
        }
    } else if (s->chosen == PROCH_WL_PROTO_WLR) {
        if (kind == PROCH_WL_KIND_PRIMARY) {
            if (s->wlr_bound_version < 2) {
                set_error(s, "clear_selection: wlr primary selection requires device version 2");
                return -1;
            }
            zwlr_data_control_device_v1_set_primary_selection(
                (struct zwlr_data_control_device_v1 *)st->device, NULL);
        } else {
            zwlr_data_control_device_v1_set_selection(
                (struct zwlr_data_control_device_v1 *)st->device, NULL);
        }
    } else {
        set_error(s, "clear_selection: no data-control manager bound");
        return -1;
    }
    if (flush_bounded(s->display) != 0) {
        set_error(s, "flush after clear_selection failed: %s", strerror(errno));
        return -1;
    }
    return 0;
}

int32_t proch_wl_try_read(int32_t fd, uint8_t *buf, size_t len) {
    if (fd < 0 || !buf) return -1;
    for (;;) {
        ssize_t n = read(fd, buf, len);
        if (n >= 0) return (int32_t)n;
        if (errno == EINTR) continue;
        if (errno == EAGAIN || errno == EWOULDBLOCK) return -2;
        return -1;
    }
}

int32_t proch_wl_try_write(int32_t fd, const uint8_t *data, size_t len) {
    if (fd < 0) return -1;
    if (len == 0) return 0;
    if (!data) return -1;
    for (;;) {
        ssize_t n = write(fd, data, len);
        if (n > 0) return (int32_t)n;
        if (n == 0) return -2;
        if (errno == EINTR) continue;
        if (errno == EAGAIN || errno == EWOULDBLOCK) return -2;
        return -1;
    }
}

void proch_wl_close_fd(int32_t fd) {
    if (fd >= 0) close(fd);
}

uint64_t proch_wl_now_ms(void) {
    return now_ms_impl();
}
