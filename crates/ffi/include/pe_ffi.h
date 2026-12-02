/* C interface to the photo-editor core (crates/ffi). See crates/ffi/src/lib.rs for details.
 * Strings: NUL-terminated UTF-8; free returned strings with pe_string_free.
 * Buffers: free with pe_bytes_free(ptr, len). JSON errors look like {"error":"..."}. */
#ifndef PE_FFI_H
#define PE_FFI_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct PeCatalog PeCatalog;
typedef void (*PeProgressFn)(void *ctx, uint64_t done, uint64_t total);

PeCatalog *pe_catalog_open(const char *path, bool create, char **err_out);
void pe_catalog_close(PeCatalog *h);

char *pe_catalog_folders_json(PeCatalog *h);
char *pe_catalog_images_json(PeCatalog *h, const char *query_json);
char *pe_catalog_import_json(PeCatalog *h, const char *sources_json, const char *options_json,
                             PeProgressFn progress, void *ctx);

bool pe_catalog_set_rating(PeCatalog *h, const int64_t *ids, size_t count, uint8_t rating);
bool pe_catalog_set_flag(PeCatalog *h, const int64_t *ids, size_t count, int8_t flag);
bool pe_catalog_set_label(PeCatalog *h, const int64_t *ids, size_t count, const char *label);

/* Grid thumbnail JPEG; never blocks on a render (stale/placeholder returned, render queued). */
uint8_t *pe_catalog_thumbnail(PeCatalog *h, int64_t id, size_t *out_len);

/* Background renders: cached 2048 px full-size previews and edited thumbnails. */
typedef void (*PeRenderedFn)(void *ctx, int64_t image_id, bool thumbnail_changed);
uint8_t *pe_catalog_preview(PeCatalog *h, int64_t id, bool queue_if_stale, size_t *out_len, bool *out_fresh);
void pe_catalog_request_renders(PeCatalog *h, const int64_t *ids, size_t count, bool urgent);
size_t pe_catalog_pending_renders(PeCatalog *h);
void pe_catalog_set_render_callback(PeCatalog *h, PeRenderedFn callback, void *ctx);
uint8_t *pe_quick_image(const char *path, uint8_t orientation, uint32_t long_edge, uint32_t *w, uint32_t *h);
uint8_t *pe_render(const char *path, const char *settings_json, uint32_t long_edge, uint32_t *w, uint32_t *h);

/* Develop */
char *pe_develop_schema_json(void);
char *pe_catalog_develop_state_json(PeCatalog *h, int64_t id);
char *pe_catalog_develop_json(PeCatalog *h, const int64_t *ids, size_t count, const char *command_json);
char *pe_catalog_presets_json(PeCatalog *h);
char *pe_catalog_save_preset_json(PeCatalog *h, const char *name, const char *groups_json, const char *settings_json);
bool pe_catalog_delete_preset(PeCatalog *h, int64_t id);
/* Rename / regroup a preset; settings_json may be NULL to keep its values. */
char *pe_catalog_update_preset_json(PeCatalog *h, int64_t id, const char *name, const char *groups_json, const char *settings_json);
char *pe_catalog_duplicate_preset(PeCatalog *h, int64_t id);
/* Put a preset in a folder ("" or NULL = none): the preset JSON. */
char *pe_catalog_set_preset_folder(PeCatalog *h, int64_t id, const char *folder);
/* A preset as .pepreset file text. */
char *pe_catalog_export_preset(PeCatalog *h, int64_t id);
/* Import .pepreset / .xmp text: {"preset", "applied", "approximated", "leftOut", "unmapped"}. */
char *pe_catalog_import_preset(PeCatalog *h, const char *text, const char *file_name);
/* Settings a preset would give a photo at amount (0..2), without applying it. */
char *pe_catalog_preview_preset(PeCatalog *h, int64_t image_id, int64_t preset_id, float amount);

/* Library: {"command": "collections" | "createCollection" | "addKeywords" | "stack" | ...} (see LibraryCommand) */
char *pe_catalog_library_json(PeCatalog *h, const char *command_json);

/* Photo analysis: {"command": "save" | "get" | "pending" | "progress" | "badges" | "similarGroups" | "stackGroups"}
   (see AnalysisCommand). */
char *pe_catalog_analysis_json(PeCatalog *h, const char *command_json);
/* Assist (Claude, bring your own key). request_json: {"prompt","settings","asShotTemperature","asShotTint","model"};
   jpeg: the preview Claude sees (may be NULL). Blocking: call off the main thread. Returns
   {"changes":[{"key","label","section","from","to"}],"explanation","model","costUsd"} or {"error","kind"}. */
char *pe_assist_describe_json(const char *key, const char *request_json, const uint8_t *jpeg, size_t jpeg_len);
/* Edit coach: same request (prompt ignored); returns {"observations":[{"text","section","evidence"}],"proposal":{...}}
   or {"error","kind"}. Blocking. */
char *pe_assist_coach_json(const char *key, const char *request_json, const uint8_t *jpeg, size_t jpeg_len);
/* Auto collection from a description: returns {"name","rules","count","model","costUsd"} (rules already validated
   by the catalog) or {"error","kind"}. Blocking. */
char *pe_assist_rules_json(PeCatalog *h, const char *key, const char *text, const char *model);
/* Settings JSON with accepted changes applied (temperature/tint make white balance custom). */
char *pe_assist_apply_json(const char *request_json, const char *changes_json);

/* Sharpness of an 8-bit grey image (w x h, row-major), 0-1 (variance of the Laplacian). */
double pe_focus_measure(const uint8_t *grey, uint32_t w, uint32_t h);

/* Export: settings/presets are ExportSettings JSON; returns {"written":[...],"skipped":[...],"failed":[[path,err],...]} */
char *pe_catalog_export_json(PeCatalog *h, const int64_t *ids, size_t count, const char *settings_json,
                             PeProgressFn progress, void *ctx);
char *pe_export_defaults_json(void);
char *pe_catalog_export_presets_json(PeCatalog *h);
char *pe_catalog_save_export_preset_json(PeCatalog *h, const char *name, const char *settings_json);
bool pe_catalog_delete_export_preset(PeCatalog *h, int64_t id);

/* Interactive preview: decode once, re-render quickly with new settings */
typedef struct PeImage PeImage;
PeImage *pe_image_open(const char *path, uint32_t long_edge);
void pe_image_close(PeImage *h);
char *pe_image_info_json(PeImage *h);
uint8_t *pe_image_render(PeImage *h, const char *settings_json, uint32_t *w, uint32_t *hh);
/* Mask rasters (subject / sky selections): 8-bit grey, fractions of the oriented, uncropped frame. */
char *pe_catalog_save_raster(PeCatalog *h, int64_t image_id, uint32_t w, uint32_t hh, const uint8_t *data, size_t len);
bool pe_image_attach_rasters(PeImage *img, PeCatalog *h, int64_t image_id);
bool pe_image_add_raster(PeImage *img, const char *id, uint32_t w, uint32_t hh, const uint8_t *data, size_t len);
uint8_t *pe_image_select_sky(PeImage *img, uint32_t *w, uint32_t *hh);
/* Mask overlay (8-bit grey over the oriented, uncropped preview frame) and colour picking (OKLab). */
uint8_t *pe_image_mask_overlay(PeImage *img, const char *settings_json, uint32_t index, uint32_t *w, uint32_t *hh);
bool pe_image_pick_color(PeImage *img, const char *settings_json, float fx, float fy, float *out_lab);
/* On-photo tools: sample at frame fractions as JSON {"oklab","oklch","bands","curveInput","displaySrgb"}
   (free with pe_string_free), and the temperature/tint that make that point neutral (false if clipped/dark). */
char *pe_image_sample_json(PeImage *img, const char *settings_json, float fx, float fy);
bool pe_image_neutral_wb(PeImage *img, const char *settings_json, float fx, float fy, float *temperature, float *tint);
/* Convert n (x, y) points in place between output fractions and mask (frame) fractions. */
/* Lens database folder (call once at start-up). */
void pe_set_lens_database(const char *dir);
/* {"lens": recorded lens or null, "profile": matched database lens or null}; free with pe_string_free. */
char *pe_image_lens_profile(PeImage *img);
bool pe_image_map_points(PeImage *img, const char *settings_json, bool to_frame, float *pts, size_t n);

/* 1:1 viewing: full-resolution output size, and a rectangle of it rendered at 1:1 (RGBA8). */
bool pe_image_output_size(PeImage *img, const char *settings_json, uint32_t *w, uint32_t *hh);
uint8_t *pe_image_render_region(PeImage *img, const char *settings_json, uint32_t x, uint32_t y, uint32_t rw,
                                uint32_t rh, uint32_t *w, uint32_t *hh);

/* "Apple M1 (Metal)" or "CPU": the renderer used by pe_image_render. */
char *pe_renderer_name(void);

void pe_string_free(char *s);
void pe_bytes_free(uint8_t *p, size_t len);

#endif
