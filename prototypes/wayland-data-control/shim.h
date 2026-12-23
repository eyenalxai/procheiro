#ifndef PROCH_WAYLAND_DATA_CONTROL_SHIM_H
#define PROCH_WAYLAND_DATA_CONTROL_SHIM_H

#include <stdint.h>
#include <stddef.h>

/* Throwaway prototype shim: libwayland-client data-control glue for Blood FFI.
 * Protocol proxies and listeners live here; the clipboard state machine lives in Blood. */

enum {
    PROCH_PREFER_AUTO = 0,
    PROCH_PREFER_EXT = 1,
    PROCH_PREFER_WLR = 2,
};

enum {
    PROCH_PROTO_NONE = 0,
    PROCH_PROTO_EXT = 1,
    PROCH_PROTO_WLR = 2,
};

enum {
    PROCH_EV_NONE = 0,
    PROCH_EV_OFFER = 1,
    PROCH_EV_MIME = 2,
    PROCH_EV_SELECTION = 3,
    PROCH_EV_FINISHED = 4,
    PROCH_EV_SOURCE_SEND = 5,
    PROCH_EV_SOURCE_CANCELLED = 6,
    PROCH_EV_ERROR = 7,
};

enum {
    PROCH_KIND_REGULAR = 0,
    PROCH_KIND_PRIMARY = 1,
};

uint64_t proch_shim_connect(int32_t prefer);
void proch_shim_destroy(uint64_t handle);
int32_t proch_shim_protocol(uint64_t handle);
int32_t proch_shim_seat_count(uint64_t handle);
int32_t proch_shim_seat_name(uint64_t handle, int32_t seat, uint8_t *out, size_t cap);
int32_t proch_shim_error(uint64_t handle, uint8_t *out, size_t cap);

int32_t proch_shim_wait(uint64_t handle, int32_t timeout_ms);
int32_t proch_shim_pending(uint64_t handle);
int32_t proch_shim_next(uint64_t handle);
int32_t proch_shim_ev_kind(uint64_t handle);
int32_t proch_shim_ev_seat(uint64_t handle);
uint64_t proch_shim_ev_offer(uint64_t handle);
uint64_t proch_shim_ev_source(uint64_t handle);
int32_t proch_shim_ev_fd(uint64_t handle);
int32_t proch_shim_ev_mime(uint64_t handle, uint8_t *out, size_t cap);
int32_t proch_shim_ev_code(uint64_t handle);

int32_t proch_shim_offer_destroy(uint64_t handle, uint64_t offer);
int32_t proch_shim_receive(uint64_t handle, uint64_t offer, const uint8_t *mime, size_t mime_len);

uint64_t proch_shim_source_new(uint64_t handle, int32_t seat, int32_t kind);
int32_t proch_shim_source_offer(uint64_t handle, uint64_t source, const uint8_t *mime, size_t mime_len);
int32_t proch_shim_source_commit(uint64_t handle, uint64_t source);

int32_t proch_shim_try_read(int32_t fd, uint8_t *buf, size_t len);
int32_t proch_shim_write_all(int32_t fd, const uint8_t *data, size_t len);
void proch_shim_close_fd(int32_t fd);
uint64_t proch_shim_now_ms(void);

#endif
