#define _GNU_SOURCE
#include <errno.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include <wayland-server.h>

#include "ext-data-control-v1-server-protocol.h"
#include "wlr-data-control-unstable-v1-server-protocol.h"

/* Minimal scripted Wayland compositor used to exercise shim behavior that a
 * headless Sway session does not trigger: dynamic seat globals, device.finished,
 * and protocol destructor requests for cancelled sources/removed devices. */

enum scenario {
    SCENARIO_DYNAMIC = 0,
    SCENARIO_DEVICE_FINISHED = 1,
    SCENARIO_SOURCE_CANCEL = 2,
    SCENARIO_GLOBAL_REMOVE = 3,
    SCENARIO_MIME_256 = 4,
    SCENARIO_MIME_257 = 5,
};

struct server;

struct seat {
    struct server *srv;
    int index;
    char name[16];
    struct wl_global *global;
};

struct manager_ctx {
    struct server *srv;
    int is_ext;
};

struct device {
    struct server *srv;
    struct wl_resource *res;
    int is_ext;
    int seat_index;
    int active;
};

struct source {
    struct server *srv;
    struct wl_resource *res;
    int is_ext;
    int active;
    int cancelled;
};

struct offer {
    struct server *srv;
    struct wl_resource *res;
    int is_ext;
    int active;
    const char *payload;
};

struct server {
    struct wl_display *display;
    struct wl_event_loop *loop;
    struct wl_event_source *timer;
    enum scenario scenario;
    struct seat seats[2];
    struct manager_ctx ext_manager_ctx;
    struct manager_ctx wlr_manager_ctx;
    struct device devices[8];
    struct source sources[8];
    struct offer offers[16];
    int dynamic_seat_added;
    char boundary_mime[260];
};

static void log_line(const char *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    vprintf(fmt, ap);
    va_end(ap);
    printf("\n");
    fflush(stdout);
}

static const char *proto_name(int is_ext) {
    return is_ext ? "ext" : "wlr";
}

static void log_line_proto(const char *label, int seat_index, int is_ext) {
    log_line("%s seat=%d proto=%s", label, seat_index, proto_name(is_ext));
}

static int write_all_fd(int fd, const char *data) {
    size_t len = strlen(data);
    size_t off = 0;
    while (off < len) {
        ssize_t n = write(fd, data + off, len - off);
        if (n > 0) {
            off += (size_t)n;
            continue;
        }
        if (n < 0 && errno == EINTR) continue;
        return -1;
    }
    return 0;
}

static struct device *find_active_device(struct server *srv, int seat_index) {
    for (int i = 0; i < 8; i++) {
        if (srv->devices[i].active && srv->devices[i].seat_index == seat_index) {
            return &srv->devices[i];
        }
    }
    return NULL;
}

static struct device *alloc_device(struct server *srv) {
    for (int i = 0; i < 8; i++) {
        if (!srv->devices[i].active) {
            memset(&srv->devices[i], 0, sizeof(srv->devices[i]));
            srv->devices[i].srv = srv;
            srv->devices[i].active = 1;
            return &srv->devices[i];
        }
    }
    return NULL;
}

static struct source *alloc_source(struct server *srv) {
    for (int i = 0; i < 8; i++) {
        if (!srv->sources[i].active) {
            memset(&srv->sources[i], 0, sizeof(srv->sources[i]));
            srv->sources[i].srv = srv;
            srv->sources[i].active = 1;
            return &srv->sources[i];
        }
    }
    return NULL;
}

static struct offer *alloc_offer(struct server *srv) {
    for (int i = 0; i < 16; i++) {
        if (!srv->offers[i].active) {
            memset(&srv->offers[i], 0, sizeof(srv->offers[i]));
            srv->offers[i].srv = srv;
            srv->offers[i].active = 1;
            return &srv->offers[i];
        }
    }
    return NULL;
}

static void device_resource_destroyed(struct wl_resource *resource) {
    struct device *dev = wl_resource_get_user_data(resource);
    if (dev) {
        dev->active = 0;
        dev->res = NULL;
    }
}

static void source_resource_destroyed(struct wl_resource *resource) {
    struct source *src = wl_resource_get_user_data(resource);
    if (src) {
        src->active = 0;
        src->res = NULL;
    }
}

static void offer_resource_destroyed(struct wl_resource *resource) {
    struct offer *offer = wl_resource_get_user_data(resource);
    if (offer) {
        offer->active = 0;
        offer->res = NULL;
    }
}

static void send_selection_null(struct device *dev) {
    if (!dev || !dev->res) return;
    if (dev->is_ext) {
        ext_data_control_device_v1_send_selection(dev->res, NULL);
    } else {
        zwlr_data_control_device_v1_send_selection(dev->res, NULL);
    }
}

static void offer_handle_receive(struct wl_client *client, struct wl_resource *resource,
                                 const char *mime_type, int32_t fd) {
    (void)client;
    struct offer *offer = wl_resource_get_user_data(resource);
    log_line("offer_receive mime=%s", mime_type ? mime_type : "");
    if (offer && offer->payload) {
        (void)write_all_fd(fd, offer->payload);
    }
    if (fd >= 0) close(fd);
}

static void offer_handle_destroy(struct wl_client *client, struct wl_resource *resource) {
    (void)client;
    wl_resource_destroy(resource);
}

static const struct ext_data_control_offer_v1_interface ext_offer_impl = {
    .receive = offer_handle_receive,
    .destroy = offer_handle_destroy,
};

static const struct zwlr_data_control_offer_v1_interface wlr_offer_impl = {
    .receive = offer_handle_receive,
    .destroy = offer_handle_destroy,
};

static void send_offer_selection(struct device *dev, const char *mime, const char *payload) {
    if (!dev || !dev->res) return;
    struct server *srv = dev->srv;
    struct offer *offer = alloc_offer(srv);
    if (!offer) return;
    offer->is_ext = dev->is_ext;
    offer->payload = payload;
    struct wl_client *client = wl_resource_get_client(dev->res);
    const struct wl_interface *offer_iface = dev->is_ext
        ? &ext_data_control_offer_v1_interface
        : &zwlr_data_control_offer_v1_interface;
    offer->res = wl_resource_create(client, offer_iface, 1, 0);
    if (!offer->res) {
        offer->active = 0;
        return;
    }
    const void *offer_impl = dev->is_ext
        ? (const void *)&ext_offer_impl
        : (const void *)&wlr_offer_impl;
    wl_resource_set_implementation(offer->res, offer_impl, offer, offer_resource_destroyed);
    if (dev->is_ext) {
        ext_data_control_device_v1_send_data_offer(dev->res, offer->res);
        ext_data_control_offer_v1_send_offer(offer->res, mime);
        ext_data_control_device_v1_send_selection(dev->res, offer->res);
    } else {
        zwlr_data_control_device_v1_send_data_offer(dev->res, offer->res);
        zwlr_data_control_offer_v1_send_offer(offer->res, mime);
        zwlr_data_control_device_v1_send_selection(dev->res, offer->res);
    }
}

static void source_handle_offer(struct wl_client *client, struct wl_resource *resource, const char *mime_type) {
    (void)client;
    struct source *src = wl_resource_get_user_data(resource);
    log_line("source_offer proto=%s mime=%s", proto_name(src ? src->is_ext : 1), mime_type ? mime_type : "");
}

static void source_handle_destroy(struct wl_client *client, struct wl_resource *resource) {
    (void)client;
    struct source *src = wl_resource_get_user_data(resource);
    log_line("source_destroy proto=%s", proto_name(src ? src->is_ext : 1));
    wl_resource_destroy(resource);
}

static const struct ext_data_control_source_v1_interface ext_source_impl = {
    .offer = source_handle_offer,
    .destroy = source_handle_destroy,
};

static const struct zwlr_data_control_source_v1_interface wlr_source_impl = {
    .offer = source_handle_offer,
    .destroy = source_handle_destroy,
};

static void device_handle_set_selection(struct wl_client *client, struct wl_resource *resource,
                                        struct wl_resource *source_resource) {
    (void)client;
    struct device *dev = wl_resource_get_user_data(resource);
    if (!dev) return;
    log_line_proto("set_selection", dev->seat_index, dev->is_ext);
    if (!source_resource) return;
    struct source *src = wl_resource_get_user_data(source_resource);
    if (src && src->srv->scenario == SCENARIO_SOURCE_CANCEL && !src->cancelled) {
        src->cancelled = 1;
        if (src->is_ext) {
            ext_data_control_source_v1_send_cancelled(src->res);
        } else {
            zwlr_data_control_source_v1_send_cancelled(src->res);
        }
        log_line("source_cancelled_sent proto=%s", proto_name(src->is_ext));
    }
}

static void device_handle_destroy(struct wl_client *client, struct wl_resource *resource) {
    (void)client;
    struct device *dev = wl_resource_get_user_data(resource);
    if (dev) {
        log_line_proto("device_destroy", dev->seat_index, dev->is_ext);
    }
    wl_resource_destroy(resource);
}

static void device_handle_set_primary_selection(struct wl_client *client, struct wl_resource *resource,
                                                struct wl_resource *source_resource) {
    (void)client;
    (void)resource;
    (void)source_resource;
}

static const struct ext_data_control_device_v1_interface ext_device_impl = {
    .set_selection = device_handle_set_selection,
    .destroy = device_handle_destroy,
    .set_primary_selection = device_handle_set_primary_selection,
};

static const struct zwlr_data_control_device_v1_interface wlr_device_impl = {
    .set_selection = device_handle_set_selection,
    .destroy = device_handle_destroy,
    .set_primary_selection = device_handle_set_primary_selection,
};

static void manager_handle_create_source(struct wl_client *client, struct wl_resource *resource, uint32_t id) {
    struct manager_ctx *ctx = wl_resource_get_user_data(resource);
    struct server *srv = ctx->srv;
    struct source *src = alloc_source(srv);
    if (!src) return;
    src->is_ext = ctx->is_ext;
    const struct wl_interface *iface = ctx->is_ext
        ? &ext_data_control_source_v1_interface
        : &zwlr_data_control_source_v1_interface;
    src->res = wl_resource_create(client, iface, 1, id);
    if (!src->res) {
        src->active = 0;
        return;
    }
    const void *impl = ctx->is_ext
        ? (const void *)&ext_source_impl
        : (const void *)&wlr_source_impl;
    wl_resource_set_implementation(src->res, impl, src, source_resource_destroyed);
    log_line("source_create proto=%s", proto_name(ctx->is_ext));
}

static void manager_handle_get_data_device(struct wl_client *client, struct wl_resource *resource,
                                           uint32_t id, struct wl_resource *seat_resource) {
    struct manager_ctx *ctx = wl_resource_get_user_data(resource);
    struct server *srv = ctx->srv;
    struct seat *seat = wl_resource_get_user_data(seat_resource);
    struct device *dev = alloc_device(srv);
    if (!dev || !seat) return;
    dev->is_ext = ctx->is_ext;
    dev->seat_index = seat->index;
    const struct wl_interface *iface = ctx->is_ext
        ? &ext_data_control_device_v1_interface
        : &zwlr_data_control_device_v1_interface;
    int version = ctx->is_ext ? 1 : 2;
    dev->res = wl_resource_create(client, iface, version, id);
    if (!dev->res) {
        dev->active = 0;
        return;
    }
    const void *impl = ctx->is_ext
        ? (const void *)&ext_device_impl
        : (const void *)&wlr_device_impl;
    wl_resource_set_implementation(dev->res, impl, dev, device_resource_destroyed);
    log_line_proto("device_create", seat->index, ctx->is_ext);
    if (seat->index == 0) {
        if (srv->scenario == SCENARIO_MIME_256 || srv->scenario == SCENARIO_MIME_257) {
            send_offer_selection(dev, srv->boundary_mime, "boundary-seat");
            log_line_proto("selection", 0, ctx->is_ext);
            log_line("boundary_mime_len=%zu", strlen(srv->boundary_mime));
        } else {
            send_selection_null(dev);
        }
    } else if (srv->scenario == SCENARIO_DYNAMIC && seat->index == 1) {
        send_offer_selection(dev, "text/plain;charset=utf-8", "dynamic-seat");
        log_line_proto("selection", seat->index, ctx->is_ext);
    }
}

static void manager_handle_destroy(struct wl_client *client, struct wl_resource *resource) {
    (void)client;
    wl_resource_destroy(resource);
}

static const struct ext_data_control_manager_v1_interface ext_manager_impl = {
    .create_data_source = manager_handle_create_source,
    .get_data_device = manager_handle_get_data_device,
    .destroy = manager_handle_destroy,
};

static const struct zwlr_data_control_manager_v1_interface wlr_manager_impl = {
    .create_data_source = manager_handle_create_source,
    .get_data_device = manager_handle_get_data_device,
    .destroy = manager_handle_destroy,
};

static void manager_bind_ext(struct wl_client *client, void *data, uint32_t version, uint32_t id) {
    struct manager_ctx *ctx = data;
    struct wl_resource *res = wl_resource_create(client, &ext_data_control_manager_v1_interface, (int)version, id);
    if (!res) return;
    wl_resource_set_implementation(res, &ext_manager_impl, ctx, NULL);
}

static void manager_bind_wlr(struct wl_client *client, void *data, uint32_t version, uint32_t id) {
    struct manager_ctx *ctx = data;
    struct wl_resource *res = wl_resource_create(client, &zwlr_data_control_manager_v1_interface, (int)version, id);
    if (!res) return;
    wl_resource_set_implementation(res, &wlr_manager_impl, ctx, NULL);
}

static void seat_handle_release(struct wl_client *client, struct wl_resource *resource) {
    (void)client;
    wl_resource_destroy(resource);
}

static const struct wl_seat_interface seat_impl = {
    .get_pointer = NULL,
    .get_keyboard = NULL,
    .get_touch = NULL,
    .release = seat_handle_release,
};

static void seat_bind(struct wl_client *client, void *data, uint32_t version, uint32_t id) {
    struct seat *seat = data;
    struct wl_resource *res = wl_resource_create(client, &wl_seat_interface, (int)version, id);
    if (!res) return;
    wl_resource_set_implementation(res, &seat_impl, seat, NULL);
    wl_seat_send_capabilities(res, 0);
    if (version >= 2) {
        wl_seat_send_name(res, seat->name);
    }
    log_line("seat_bind seat=%d", seat->index);
}

static int timer_callback(void *data) {
    struct server *srv = data;
    if (srv->scenario == SCENARIO_DYNAMIC) {
        if (!srv->dynamic_seat_added) {
            srv->seats[1].global = wl_global_create(
                srv->display, &wl_seat_interface, 2, &srv->seats[1], seat_bind);
            srv->dynamic_seat_added = 1;
            log_line("global_seat_added seat=1");
        }
        return 0;
    }
    if (srv->scenario == SCENARIO_GLOBAL_REMOVE) {
        if (srv->seats[0].global) {
            wl_global_remove(srv->seats[0].global);
            srv->seats[0].global = NULL;
            log_line("global_removed seat=0");
        }
        return 0;
    }
    if (srv->scenario == SCENARIO_DEVICE_FINISHED) {
        struct device *dev = find_active_device(srv, 0);
        if (!dev || !dev->res) {
            wl_event_source_timer_update(srv->timer, 50);
            return 0;
        }
        if (dev->is_ext) {
            ext_data_control_device_v1_send_finished(dev->res);
        } else {
            zwlr_data_control_device_v1_send_finished(dev->res);
        }
        log_line_proto("device_finished_sent", dev->seat_index, dev->is_ext);
        return 0;
    }
    return 0;
}

int main(int argc, char **argv) {
    if (argc != 3) {
        fprintf(stderr, "usage: %s SOCKET_NAME dynamic|device-finished|source-cancel|global-remove|mime-256|mime-257\n", argv[0]);
        return 2;
    }
    struct server srv;
    memset(&srv, 0, sizeof(srv));
    if (strcmp(argv[2], "dynamic") == 0) {
        srv.scenario = SCENARIO_DYNAMIC;
    } else if (strcmp(argv[2], "device-finished") == 0) {
        srv.scenario = SCENARIO_DEVICE_FINISHED;
    } else if (strcmp(argv[2], "source-cancel") == 0) {
        srv.scenario = SCENARIO_SOURCE_CANCEL;
    } else if (strcmp(argv[2], "global-remove") == 0) {
        srv.scenario = SCENARIO_GLOBAL_REMOVE;
    } else if (strcmp(argv[2], "mime-256") == 0) {
        srv.scenario = SCENARIO_MIME_256;
    } else if (strcmp(argv[2], "mime-257") == 0) {
        srv.scenario = SCENARIO_MIME_257;
    } else {
        fprintf(stderr, "unknown scenario: %s\n", argv[2]);
        return 2;
    }

    srv.display = wl_display_create();
    if (!srv.display) return 1;
    srv.loop = wl_display_get_event_loop(srv.display);
    if (wl_display_add_socket(srv.display, argv[1]) != 0) {
        fprintf(stderr, "wl_display_add_socket failed\n");
        wl_display_destroy(srv.display);
        return 1;
    }

    if (srv.scenario == SCENARIO_MIME_256 || srv.scenario == SCENARIO_MIME_257) {
        size_t target = srv.scenario == SCENARIO_MIME_256 ? 256u : 257u;
        const char *prefix = "text/plain;x=";
        size_t len = strlen(prefix);
        memcpy(srv.boundary_mime, prefix, len);
        while (len < target) {
            srv.boundary_mime[len++] = 'a';
        }
        srv.boundary_mime[len] = '\0';
    }

    srv.seats[0].srv = &srv;
    srv.seats[0].index = 0;
    snprintf(srv.seats[0].name, sizeof(srv.seats[0].name), "seat0");
    srv.seats[1].srv = &srv;
    srv.seats[1].index = 1;
    snprintf(srv.seats[1].name, sizeof(srv.seats[1].name), "seat1");

    srv.seats[0].global = wl_global_create(
        srv.display, &wl_seat_interface, 2, &srv.seats[0], seat_bind);
    srv.ext_manager_ctx.srv = &srv;
    srv.ext_manager_ctx.is_ext = 1;
    srv.wlr_manager_ctx.srv = &srv;
    srv.wlr_manager_ctx.is_ext = 0;
    wl_global_create(srv.display, &ext_data_control_manager_v1_interface, 1,
                     &srv.ext_manager_ctx, manager_bind_ext);
    wl_global_create(srv.display, &zwlr_data_control_manager_v1_interface, 2,
                     &srv.wlr_manager_ctx, manager_bind_wlr);

    srv.timer = wl_event_loop_add_timer(srv.loop, timer_callback, &srv);
    if (!srv.timer) return 1;
    wl_event_source_timer_update(srv.timer, 250);

    log_line("ready socket=%s scenario=%s", argv[1], argv[2]);
    wl_display_run(srv.display);
    wl_display_destroy(srv.display);
    return 0;
}
