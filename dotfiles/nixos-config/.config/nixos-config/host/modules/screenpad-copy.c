// Shows umbriel's virtual output "ScreenPad" on the panel in the touchpad.
// The panel hangs off the NVIDIA GPU, which umbriel can't drive, so the frames are copied
// through memory. umbriel waits for something to change before it hands over a frame, and
// only the changed area is copied: a still screen costs almost nothing.
// Runs until the output is destroyed or it is killed. Started by toggle_screenpad.sh.
#include <err.h>
#include <fcntl.h>
#include <stdint.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>
#include <wayland-client.h>
#include <xf86drm.h>
#include <xf86drmMode.h>
#include "ext-image-capture-source-v1.h"
#include "ext-image-copy-capture-v1.h"

#define MIN(a, b) ((a) < (b) ? (a) : (b))
#define MAX(a, b) ((a) > (b) ? (a) : (b))

struct box { int x1, y1, x2, y2; };
static const struct box empty = {INT32_MAX, INT32_MAX, 0, 0};

static struct wl_display *display;
static struct wl_shm *shm;
static struct wl_output *output;
static struct ext_output_image_capture_source_manager_v1 *sources;
static struct ext_image_copy_capture_manager_v1 *captures;
static struct ext_image_copy_capture_session_v1 *session;
static struct wl_buffer *buffer;
static uint32_t width, height; // of the output

static int drm, back = 1; // back: the panel buffer that isn't shown
static uint32_t crtc, fb[2], pitch;
static uint8_t *panel[2], *frame_data;
static struct box damage, last_damage; // the back buffer also misses the previous frame's

static void nop() {}

static struct box join(struct box a, struct box b) {
  return (struct box){MIN(a.x1, b.x1), MIN(a.y1, b.y1), MAX(a.x2, b.x2), MAX(a.y2, b.y2)};
}

static void capture(void);

static void on_damage(void *d, struct ext_image_copy_capture_frame_v1 *f, int x, int y, int w, int h) {
  damage = join(damage, (struct box){x, y, x + w, y + h});
}

static void on_ready(void *d, struct ext_image_copy_capture_frame_v1 *f) {
  ext_image_copy_capture_frame_v1_destroy(f);
  struct box b = join(damage, last_damage);
  for (int y = b.y1; y < b.y2; y++)
    memcpy(panel[back] + y * pitch + b.x1 * 4, frame_data + (y * width + b.x1) * 4, (b.x2 - b.x1) * 4);
  last_damage = damage;
  if (drmModePageFlip(drm, crtc, fb[back], DRM_MODE_PAGE_FLIP_EVENT, NULL)) err(1, "page flip");
  back ^= 1;
  capture(); // umbriel can fill the next frame while this one waits for the panel
  drmHandleEvent(drm, &(drmEventContext){.version = 2});
}

static void on_failed(void *d, struct ext_image_copy_capture_frame_v1 *f, uint32_t reason) {
  errx(1, "capture failed (%u)", reason);
}

static const struct ext_image_copy_capture_frame_v1_listener frame_events = {
  .transform = nop, .damage = on_damage, .presentation_time = nop, .ready = on_ready, .failed = on_failed};

static void capture(void) {
  struct ext_image_copy_capture_frame_v1 *f = ext_image_copy_capture_session_v1_create_frame(session);
  ext_image_copy_capture_frame_v1_add_listener(f, &frame_events, NULL);
  ext_image_copy_capture_frame_v1_attach_buffer(f, buffer);
  if (damage.x2 == 0) ext_image_copy_capture_frame_v1_damage_buffer(f, 0, 0, width, height); // first frame
  damage = empty;
  ext_image_copy_capture_frame_v1_capture(f);
  wl_display_flush(display);
}

static void on_size(void *d, struct ext_image_copy_capture_session_v1 *s, uint32_t w, uint32_t h) {
  width = w, height = h;
}

static void on_stopped(void *d, struct ext_image_copy_capture_session_v1 *s) { _exit(0); }

static const struct ext_image_copy_capture_session_v1_listener session_events = {
  .buffer_size = on_size, .shm_format = nop, .dmabuf_device = nop, .dmabuf_format = nop, .done = nop,
  .stopped = on_stopped};

static void on_name(void *d, struct wl_output *o, const char *name) {
  if (!strcmp(name, "ScreenPad")) output = o;
}

static const struct wl_output_listener output_events = {
  .geometry = nop, .mode = nop, .done = nop, .scale = nop, .name = on_name, .description = nop};

static void on_global(void *d, struct wl_registry *r, uint32_t id, const char *name, uint32_t version) {
  if (!strcmp(name, wl_shm_interface.name)) shm = wl_registry_bind(r, id, &wl_shm_interface, 1);
  else if (!strcmp(name, ext_output_image_capture_source_manager_v1_interface.name))
    sources = wl_registry_bind(r, id, &ext_output_image_capture_source_manager_v1_interface, 1);
  else if (!strcmp(name, ext_image_copy_capture_manager_v1_interface.name))
    captures = wl_registry_bind(r, id, &ext_image_copy_capture_manager_v1_interface, 1);
  else if (!strcmp(name, wl_output_interface.name))
    wl_output_add_listener(wl_registry_bind(r, id, &wl_output_interface, 4), &output_events, NULL);
}

static const struct wl_registry_listener registry_events = {on_global, nop};

int main(void) {
  if (!(display = wl_display_connect(NULL))) errx(1, "no Wayland display");
  wl_registry_add_listener(wl_display_get_registry(display), &registry_events, NULL);
  wl_display_roundtrip(display); // globals
  wl_display_roundtrip(display); // output names
  if (!output || !sources || !captures) errx(1, "no output ScreenPad, or it can't be captured");
  session = ext_image_copy_capture_manager_v1_create_session(
    captures, ext_output_image_capture_source_manager_v1_create_source(sources, output),
    EXT_IMAGE_COPY_CAPTURE_MANAGER_V1_OPTIONS_PAINT_CURSORS);
  ext_image_copy_capture_session_v1_add_listener(session, &session_events, NULL);
  wl_display_roundtrip(display); // size

  // The card has one connector, the panel, and any crtc can drive it.
  if ((drm = open("/dev/dri/screenpad", O_RDWR | O_CLOEXEC)) < 0) err(1, "/dev/dri/screenpad");
  drmModeRes *res = drmModeGetResources(drm);
  drmModeConnector *con = res ? drmModeGetConnector(drm, res->connectors[0]) : NULL;
  if (!con || !con->count_modes) errx(1, "no panel");
  drmModeModeInfo *mode = con->modes;
  if (mode->hdisplay != width || mode->vdisplay != height)
    errx(1, "output is %ux%u, panel %ux%u", width, height, mode->hdisplay, mode->vdisplay);
  crtc = res->crtcs[0];
  for (int i = 0; i < 2; i++) {
    uint32_t handle;
    uint64_t size, offset;
    if (drmModeCreateDumbBuffer(drm, width, height, 32, 0, &handle, &pitch, &size) ||
        drmModeAddFB(drm, width, height, 24, 32, pitch, handle, &fb[i]) ||
        drmModeMapDumbBuffer(drm, handle, &offset) ||
        (panel[i] = mmap(NULL, size, PROT_WRITE, MAP_SHARED, drm, offset)) == MAP_FAILED)
      err(1, "panel buffer");
  }
  if (drmModeSetCrtc(drm, crtc, fb[0], 0, 0, &con->connector_id, 1, mode)) err(1, "set mode");

  int size = width * height * 4, fd = memfd_create("screenpad", MFD_CLOEXEC);
  if (ftruncate(fd, size) || (frame_data = mmap(NULL, size, PROT_READ, MAP_SHARED, fd, 0)) == MAP_FAILED)
    err(1, "frame buffer");
  buffer = wl_shm_pool_create_buffer(wl_shm_create_pool(shm, fd, size), 0, width, height, width * 4,
                                     WL_SHM_FORMAT_XRGB8888);
  capture();
  while (wl_display_dispatch(display) != -1);
}
