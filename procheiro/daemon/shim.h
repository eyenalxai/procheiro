#ifndef PROCHEIRO_WAYLAND_SHIM_H
#define PROCHEIRO_WAYLAND_SHIM_H

#include <stddef.h>
#include <stdint.h>

/* Thin libwayland-client data-control shim for Procheiro.
 * Protocol proxies, event transport, and fd helpers live here; the capture and
 * restore state machine lives in Blood. */

enum {
    PROCH_WL_PREFER_AUTO = 0,
    PROCH_WL_PREFER_EXT = 1,
    PROCH_WL_PREFER_WLR = 2,
};

enum {
    PROCH_WL_PROTO_NONE = 0,
    PROCH_WL_PROTO_EXT = 1,
    PROCH_WL_PROTO_WLR = 2,
};

enum {
    PROCH_WL_EV_NONE = 0,
    PROCH_WL_EV_OFFER = 1,
    PROCH_WL_EV_MIME = 2,
    PROCH_WL_EV_SELECTION = 3,
    PROCH_WL_EV_DEVICE_REMOVED = 4,
    PROCH_WL_EV_SOURCE_SEND = 5,
    PROCH_WL_EV_SOURCE_CANCELLED = 6,
    PROCH_WL_EV_ERROR = 7,
    PROCH_WL_EV_SEAT_ADDED = 8,
};

enum {
    PROCH_WL_KIND_REGULAR = 0,
    PROCH_WL_KIND_PRIMARY = 1,
};

enum {
    PROCH_WL_READY_WAYLAND = 1,
    PROCH_WL_READY_WATCH = 2,
};

uint64_t proch_wl_connect(int32_t prefer);
void proch_wl_destroy(uint64_t handle);
int32_t proch_wl_protocol(uint64_t handle);
int32_t proch_wl_wlr_version(uint64_t handle);
int32_t proch_wl_seat_count(uint64_t handle);
int32_t proch_wl_seat_name(uint64_t handle, int32_t seat, uint8_t *out, size_t cap);
int32_t proch_wl_error(uint64_t handle, uint8_t *out, size_t cap);

int32_t proch_wl_wait(uint64_t handle, int32_t timeout_ms, int32_t watch_fd);
int32_t proch_wl_pending(uint64_t handle);
int32_t proch_wl_next(uint64_t handle);
int32_t proch_wl_ev_selection_kind(uint64_t handle);
int32_t proch_wl_ev_seat(uint64_t handle);
uint64_t proch_wl_ev_offer(uint64_t handle);
uint64_t proch_wl_ev_source(uint64_t handle);
int32_t proch_wl_ev_fd(uint64_t handle);
int32_t proch_wl_ev_mime(uint64_t handle, uint8_t *out, size_t cap);
int32_t proch_wl_ev_code(uint64_t handle);

int32_t proch_wl_offer_destroy(uint64_t handle, uint64_t offer);
int32_t proch_wl_receive(uint64_t handle, uint64_t offer, const uint8_t *mime, size_t mime_len);

int32_t proch_wl_source_new(uint64_t handle, int32_t seat, int32_t kind, uint64_t source);
int32_t proch_wl_source_offer(uint64_t handle, uint64_t source, const uint8_t *mime, size_t mime_len);
int32_t proch_wl_source_commit(uint64_t handle, uint64_t source);
int32_t proch_wl_source_destroy(uint64_t handle, uint64_t source);
int32_t proch_wl_clear_selection(uint64_t handle, int32_t seat, int32_t kind);

int32_t proch_wl_try_read(int32_t fd, uint8_t *buf, size_t len);
int32_t proch_wl_try_write(int32_t fd, const uint8_t *data, size_t len);
void proch_wl_close_fd(int32_t fd);
uint64_t proch_wl_now_ms(void);

#endif
